-- The modules together, with the real customer list (the other test files
-- give Requests, Payments, Summon and Ads a stand-in for it).
local ADDON, ns, T = ...
local S = WoW.state
local C, R, P, Su, Sync = ns.modules.Customers, ns.modules.Requests, ns.modules.Payments, ns.modules.Summon, ns.modules.Sync
local g = ns.db.global

local summonStatus = {}
C_IncomingSummon.IncomingSummonStatus = function(unit) return summonStatus[unit] or 0 end
function UnitInRange() return false, true end
function UnitIsGroupLeader() return true end
local theirs = 0
function GetTargetTradeMoney() return theirs end
function GetPlayerTradeMoney() return 0 end

local out = {}
ns.BL.SendCommMessage = function(_, prefix, text, channel, target)
	local ok, msg = ns.BL:Deserialize(text)
	if prefix == ns.COMM_PREFIX and ok and type(msg) == "table" then
		out[#out + 1] = { kind = msg.kind, data = msg.data, channel = channel, target = target }
	end
end
local function Incoming(kind, data, sender)
	Sync.OnComm(ns.COMM_PREFIX, ns.BL:Serialize({ v = 1, kind = kind, from = ns.NameKey(sender), data = data }), "WHISPER", sender)
end

local function Reset()
	wipe(g.customers); wipe(g.removed); wipe(g.blacklist); wipe(g.history); wipe(g.peers)
	for key in pairs(Su.Active()) do Su.Active()[key] = nil end
	for unit in pairs(S.units) do if unit ~= "player" then S.units[unit] = nil end end
	S.inGroup, S.inRaid, summonStatus, theirs = false, false, {}, 0
	S.items[6265] = 10
	ns.Set("quests.attune", false); ns.Set("quests.naowh", false)
	ns.Set("service.station", 2); ns.Set("service.priceMode", "SUMMON"); ns.Set("service.priceSummon", 50000)
	ns.Set("sync.key", ""); ns.Set("sync.peers", "Lock Two")
	WoW.Fire("GROUP_ROSTER_UPDATE"); WoW.Fire("BAG_UPDATE", 0)
	P.ResetSession()
	local e = g.earnings
	e.total, e.payments, e.summons, e.customers = 0, 0, 0, 0
	WoW.Advance(4000, 500)
	Incoming("HELLO", { name = "Lock Two", station = 3, reply = false }, "Lock-Two")
	WoW.Advance(5)
	WoW.sent, WoW.invited, WoW.printed = {}, {}, {}
	wipe(out)
end

local function Whispers(target)
	WoW.Advance(1)
	local list = {}
	for _, m in ipairs(WoW.sent) do
		if m.chatType == "WHISPER" and m.target == target then list[#list + 1] = m.msg end
	end
	return list
end

local function Join(unit, name, surname)
	S.inGroup = true
	S.units[unit] = { name = name, surname = surname, class = "MAGE", faction = "Alliance", level = 20 }
	WoW.Fire("GROUP_ROSTER_UPDATE")
end

-- Row click, the Ritual, and the customer accepting the summon.
local function SummonRow(entry, unit)
	local row = CreateFrame("Button", nil, UIParent, "SecureActionButtonTemplate")
	Su.SetupRow(row)
	T.ok(Su.BindRow(row, entry))
	row:Click("LeftButton", false)
	WoW.Fire("UNIT_SPELLCAST_START", "player", "c", 698)
	WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 698)
	T.eq(entry.status, "summoning")
	summonStatus[unit] = 2
	WoW.Advance(2)
	summonStatus[unit] = 0
end

T.test("a whole service run: request, invite, summon, one charge, payment, sync", function()
	Reset()
	WoW.Fire("CHAT_MSG_WHISPER", "bag 2 please", "Bob-Builder")
	local entry = C.Get("bob builder")
	T.ok(entry, "the whisper made a customer in the real list")
	T.eq(entry.station, 2); T.eq(entry.source, "whisper"); T.eq(entry.status, "invited")
	T.eq(WoW.invited, { "Bob Builder" })
	T.eq(#Whispers("Bob Builder"), 1)
	T.eq(P.Session().customers, 1)

	Join("party1", "Bob", "Builder")
	T.eq(entry.class, "MAGE"); T.eq(entry.faction, "Alliance")
	T.eq(Su.Next(), entry)
	T.eq({ Su.CanSummon(entry) }, { true })

	SummonRow(entry, "party1")
	T.eq(entry.status, "delivered"); T.eq(entry.station, 3); T.eq(entry.done, { [2] = true })
	T.eq(entry.charged, 50000); T.eq(entry.owed, 50000); T.eq(entry.summons, 1)
	T.eq(P.Owed(entry.key), 50000); T.eq(P.IsUnpaid(entry), true)
	T.eq(P.Session().summons, 1)
	WoW.Advance(10)
	T.eq(entry.charged, 50000, "charged exactly once")
	T.eq({ Su.CanSummon(entry) }, { false, "wrongstation" })

	-- the operator summons them to the same stop again: counted, not charged
	entry.station = 2
	SummonRow(entry, "party1")
	T.eq(entry.summons, 2); T.eq(entry.charged, 50000); T.eq(entry.station, 3)

	-- they pay in a trade
	S.units.NPC = S.units.party1
	WoW.Fire("TRADE_SHOW")
	theirs = 50000
	WoW.Fire("TRADE_MONEY_CHANGED")
	WoW.Fire("TRADE_CLOSED")
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	T.eq(entry.paid, 50000); T.eq(entry.owed, 0)
	T.eq(P.Session().earned, 50000); T.eq(P.Lifetime().total, 50000)
	S.units.NPC = nil

	-- the other warlock hears about it, with the money filed under our name
	WoW.Advance(3)
	local last
	for _, m in ipairs(out) do if m.kind == "CUST" and m.data.key == "bob builder" then last = m end end
	T.ok(last, "the customer was sent to the peer")
	T.eq(last.data.station, 3)
	T.eq(last.data.money["pytte soulreaper"].paid, 50000); T.eq(last.data.money["pytte soulreaper"].charged, 50000)
end)

T.test("Horde in the Barrens: the start is served, then Westfall", function()
	Reset()
	S.units.player.faction = "Horde"
	local zone, map = S.zone, S.mapID
	ns.Set("service.station", 0)
	S.zone, S.mapID = "The Barrens", 1413
	ns.UpdateStation()
	T.eq(ns.MyStation(), 0)

	WoW.Fire("CHAT_MSG_WHISPER", "bag", "Bob-Builder")
	local entry = C.Get("bob builder")
	T.eq(entry.station, 0, "asked at the start without a stop")
	S.inGroup = true
	S.units.party1 = { name = "Bob", surname = "Builder", class = "MAGE", faction = "Horde", level = 20 }
	WoW.Fire("GROUP_ROSTER_UPDATE")
	T.eq(Su.Next(), entry)
	T.eq({ Su.CanSummon(entry) }, { true })
	WoW.sent = {}
	SummonRow(entry, "party1")
	T.eq(entry.status, "delivered"); T.eq(entry.station, 1); T.eq(entry.done, { [0] = true })
	T.eq(entry.charged, 50000); T.eq((Su.StatusText(entry)), "at Barrens")
	local said = table.concat(Whispers("Bob Builder"), " / ")
	T.ok(said:find("Summoning you to The Barrens", 1, true), said)
	T.ok(said:find("You're at stop Barrens, Bob: click the Burned-Out Remains", 1, true), said)
	T.ok(said:find("Next stop: Westfall", 1, true), said)
	local last
	for _, m in ipairs(out) do if m.kind == "CUST" then last = m end end
	T.eq(last.data.station, 1); T.eq(last.data.done, { [0] = true })

	-- a customer waiting for the start arrives by sync, and one who has the quest moves on
	Incoming("CUST", { name = "Ann Archer", station = 0, status = "waiting", source = "whisper", faction = "Horde",
		by = "lock two", updated = ns.Now() }, "Lock-Two")
	T.eq(C.Get("ann archer").station, 0)
	T.ok(C.SetStation("ann archer", ns.Data.StationForQuest(79007, "Horde"), "unitquest"))
	T.eq(C.Get("ann archer").station, 1)
	T.eq(C.Upsert("New Guy", {}, "whisper").station, 0)
	ns.Set("service.station", 1)
	T.eq(C.Upsert("Other Guy", {}, "whisper").station, 1)

	S.units.player.faction = "Alliance"
	S.zone, S.mapID = zone, map
	ns.UpdateStation()
end)

T.test("a delivery that arrives by sync is not charged here", function()
	Reset()
	local now = ns.Now()
	Incoming("CUST", {
		name = "Ann Archer", station = 3, status = "delivered", source = "summon", done = { [2] = true }, summons = 1,
		by = "lock two", updated = now, money = { ["lock two"] = { paid = 0, charged = 50000, at = now } },
	}, "Lock-Two")
	local entry = C.Get("ann archer")
	T.ok(entry)
	T.eq(entry.charged, 50000); T.eq(entry.owed, 50000)
	T.eq(entry.money["pytte soulreaper"], nil, "nothing was charged by this warlock")
	T.eq(P.Session().summons, 0); T.eq(P.Session().customers, 0, "not our customer count either")
	WoW.Advance(5)
	local back = {}
	for _, m in ipairs(out) do
		if m.kind ~= "HERE" then back[#back + 1] = m.kind end   -- the presence beat is no answer
	end
	T.eq(back, {}, "and nothing is sent back")

	-- we deliver the next stop: one more charge, ours, and the totals add up on both sides
	ns.Set("service.station", 3)
	Join("party1", "Ann", "Archer")
	SummonRow(entry, "party1")
	T.eq(entry.station, 4); T.eq(entry.charged, 100000)
	T.eq(entry.money["pytte soulreaper"].charged, 50000); T.eq(entry.money["lock two"].charged, 50000)
	ns.Set("service.station", 2)
end)

T.test("sync peers are never customers and never whispered", function()
	Reset()
	WoW.Fire("CHAT_MSG_WHISPER", "bag", "Lock-Two")
	T.eq(C.Get("lock two"), nil)
	T.eq(#Whispers("Lock Two"), 0)
	T.eq(WoW.invited, { "Lock Two" }, "but they are invited: they click the portal")
	-- nor do we answer ourselves
	WoW.Fire("CHAT_MSG_WHISPER", "bag", "Pytte-Soulreaper")
	T.eq(C.Count(), 0)
end)

T.test("the options window has the low-shard slider on the Service tab", function()
	local O = ns.modules.Options
	O.Show("service")
	local slider = O.byPath["service.lowShards"]
	T.ok(slider and slider.track, "a slider")
	T.eq(slider.min, 0); T.eq(slider.max, 10)
	ns.Set("service.lowShards", 6)
	T.eq(slider.box:GetText(), "6 shards")
	ns.Set("service.lowShards", 3)
	O.Hide()
end)
