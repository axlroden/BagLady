local ADDON, ns, T = ...
local S = WoW.state
local M = ns.modules.Summon
local UI = ns.UI
local dir = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$")
local C = loadstring(WoW.ReadFile(dir .. "/customers_stub.lua"), "@customers_stub.lua")(ns)

local summonStatus, inRange = {}, {}
C_IncomingSummon.IncomingSummonStatus = function(unit) return summonStatus[unit] or 0 end
function UnitInRange(unit) return inRange[unit] or false, true end

local refreshed = 0
ns.modules.MainWindow = ns.modules.MainWindow or {}
ns.modules.MainWindow.Refresh = function() refreshed = refreshed + 1 end

local function Reset()
	WoW.SetCombat(false)
	for key in pairs(M.Active()) do M.Active()[key] = nil end
	C.entries, C.calls = {}, {}
	WoW.sent, WoW.printed = {}, {}
	summonStatus, inRange = {}, {}
	for unit in pairs(S.units) do if unit ~= "player" then S.units[unit] = nil end end
	S.inGroup, S.inRaid, S.shift = false, false, false
	S.items[6265] = 5
	S.mapID, S.zone = 1442, "Stonetalon Mountains"
	ns.Set("service.station", 2)
	ns.Set("service.priceMode", "SUMMON")
	ns.Set("service.unpaidWarning", true)
	ns.Set("quests.summonAdvance", true)
	WoW.Fire("BAG_UPDATE", 0)
	WoW.Fire("GROUP_ROSTER_UPDATE")
	WoW.Advance(60, 10)
	WoW.sent, WoW.printed = {}, {}
end

local function Join(unit, name, surname)
	S.inGroup = true
	S.units[unit] = { name = name, surname = surname, class = "MAGE", faction = "Alliance", level = 20 }
	WoW.Fire("GROUP_ROSTER_UPDATE")
end

local function Customer(name, station, unit)
	local first, last = name:match("^(%S+) (%S+)$")
	if unit then Join(unit, first, last) end
	return C.Upsert(name, { station = station or 2 }, "manual")
end

local function Row()
	local row = CreateFrame("Button", nil, UIParent, "SecureActionButtonTemplate")
	M.SetupRow(row)
	return row
end

local function Sent(chatType)
	WoW.Advance(1)
	local list = {}
	for _, m in ipairs(WoW.sent) do if m.chatType == chatType then list[#list + 1] = m end end
	return list
end

local function Cast(start)
	if start then WoW.Fire("UNIT_SPELLCAST_START", "player", "cast-1", 698) end
	WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 698)
end

-- The bags change: the shards are counted on the next frame.
local function Bags()
	WoW.Fire("BAG_UPDATE", 0)
	WoW.Advance(0.1)
end

T.test("BindRow: a group member is bound by unit token", function()
	Reset()
	local entry = Customer("Bob Builder", 2, "party1")
	local row = Row()
	T.ok(M.BindRow(row, entry))
	T.eq(row.entry, entry)
	T.eq(row:GetAttribute("type1"), "spell")
	T.eq(row:GetAttribute("spell1"), "Ritual of Summoning")
	T.eq(row:GetAttribute("unit1"), "party1")
	T.eq(row:GetAttribute("type2"), "target")
	T.eq(row:GetAttribute("unit2"), "party1")
	T.eq(row:GetAttribute("macrotext1"), nil)
	T.eq(row:GetAttribute("shift-type1"), "none", "shift + left casts nothing")
end)

T.test("BindRow: outside the group it falls back to a macro, nil clears", function()
	Reset()
	local entry = Customer("Ann Archer", 2)
	local row = Row()
	M.BindRow(row, Customer("Bob Builder", 2, "party1"))
	T.ok(M.BindRow(row, entry))
	T.eq(row:GetAttribute("type1"), "macro")
	T.eq(row:GetAttribute("macrotext1"), "/target Ann Archer\n/cast Ritual of Summoning")
	T.eq(row:GetAttribute("type2"), "macro")
	T.eq(row:GetAttribute("macrotext2"), "/target Ann Archer")
	T.eq(row:GetAttribute("unit1"), nil)
	T.eq(row:GetAttribute("spell1"), nil)
	T.eq(row:GetAttribute("unit2"), nil)
	T.ok(M.BindRow(row, nil))
	T.eq(row.entry, nil)
	for _, a in ipairs({ "type1", "spell1", "unit1", "macrotext1", "type2", "unit2", "macrotext2", "shift-type1" }) do
		T.eq(row:GetAttribute(a), nil, a)
	end
end)

T.test("BindRow does nothing in combat and asks for a refresh afterwards", function()
	Reset()
	local bob, ann = Customer("Bob Builder", 2, "party1"), Customer("Ann Archer", 2, "party2")
	local row = Row()
	M.BindRow(row, bob)
	WoW.SetCombat(true)
	refreshed = 0
	T.eq(M.BindRow(row, ann), false)
	T.eq(M.BindRow(row, nil), false)
	T.eq(row.entry, bob, "still the customer from before combat")
	T.eq(row:GetAttribute("unit1"), "party1")
	T.eq(refreshed, 0)
	WoW.SetCombat(false)
	T.eq(refreshed, 1, "the window is asked to rebind once")
	T.ok(M.BindRow(row, ann))
	T.eq(row:GetAttribute("unit1"), "party2")
end)

T.test("Summon next follows the first customer for my station", function()
	Reset()
	local btn = M.NextButton(UIParent)
	T.ok(M.NextButton(UIParent) == btn, "created once")
	T.ok(BagLadySummonNext == btn)
	T.eq(btn:GetAttribute("type"), nil)
	T.ok(btn.disabled)
	T.eq(M.Next(), nil)
	Customer("Far Away", 2)                       -- not in the group
	Customer("Wrong Stop", 3, "party1")           -- needs another station
	WoW.Advance(0.1)
	T.eq(btn:GetAttribute("type"), nil)
	local bob = Customer("Bob Builder", 2, "party2")
	T.eq(M.Next(), bob)
	T.eq(btn:GetAttribute("type"), nil, "re-pointed once per frame, not per event")
	WoW.Advance(0.1)
	T.eq(btn:GetAttribute("type"), "spell")
	T.eq(btn:GetAttribute("spell"), "Ritual of Summoning")
	T.eq(btn:GetAttribute("unit"), "party2")
	T.eq(btn.entry, bob)
	T.eq(btn.label:GetText(), "Summon Bob")
	T.no(btn.disabled)
	ns.Set("service.station", 3)
	WoW.Advance(0.1)
	T.eq(btn:GetAttribute("unit"), "party1", "the station changed")
	ns.Set("service.station", 2)
	WoW.Advance(0.1)

	WoW.SetCombat(true)
	C.Remove(bob.key)
	WoW.Advance(0.1)
	T.eq(btn:GetAttribute("unit"), "party2", "untouched in combat")
	WoW.SetCombat(false)
	T.eq(btn:GetAttribute("type"), nil, "rebound when combat ended")
	T.eq(btn.entry, nil)
	T.ok(btn.disabled)
end)

T.test("row clicks: middle removes, shift + left whispers the step again", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	local row = Row()
	M.BindRow(row, bob)
	S.shift = true
	row:Click("LeftButton", true)
	T.eq(#Sent("WHISPER"), 0, "nothing on the down click")
	row:Click("MiddleButton", true)
	T.ok(C.Get(bob.key), "nor is anyone removed on the press")
	row:Click("LeftButton", false)
	S.shift = false
	local w = Sent("WHISPER")
	T.eq(#w, 1)
	T.eq(w[1].target, "Bob Builder")
	T.ok(w[1].msg:find("stop 2", 1, true) and w[1].msg:find("Pocket Litter", 1, true))
	row:Click("MiddleButton", false)
	T.no(C.Get(bob.key))
end)

T.test("a finished Ritual marks the clicked customer and tells everyone", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	Customer("Ann Archer", 2, "party2")
	S.units.target = S.units.party2      -- the target is someone else
	local row = Row()
	M.BindRow(row, bob)
	local started
	ns.Listen("SUMMON_STARTED", function(key, entry) started = { key, entry.status } end)
	row:Click("LeftButton", false)
	Cast(true)
	T.eq(bob.status, "summoning")
	T.eq(started, { bob.key, "summoning" })
	T.eq(C.Get("ann archer").status, "waiting")
	local w = Sent("WHISPER")
	T.eq(#w, 1)
	T.eq(w[1], { msg = "Summoning you to Stonetalon Mountains now, Bob - accept the summon!", chatType = "WHISPER", target = "Bob Builder" })
	T.eq(Sent("PARTY")[1].msg, "Summoning Bob - need 2 clicks on the portal please!")
	T.ok(M.Active()[bob.key])
	S.units.target = nil
end)

T.test("without a click the target is the customer; other spells and secrets are ignored", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	S.units.target = S.units.party1
	WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 172)
	WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "c", 698)
	WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", WoW.SECRET)
	WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", WoW.SECRET, "c", 698)
	WoW.Fire("UNIT_SPELLCAST_START", "player", "c", WoW.SECRET)
	T.eq(bob.status, "waiting")
	Cast()
	T.eq(bob.status, "summoning")

	-- A helper who is no customer: clicks are asked for, nobody is whispered.
	WoW.sent = {}
	Join("party2", "Helper", "Hank")
	S.units.target = S.units.party2
	Cast()
	T.eq(#Sent("WHISPER"), 0)
	T.eq(Sent("PARTY")[1].msg, "Summoning Helper - need 2 clicks on the portal please!")
	S.units.target = nil
end)

T.test("an interrupted cast forgets the click", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	local row = Row()
	M.BindRow(row, bob)
	row:Click("LeftButton", false)
	WoW.Fire("UNIT_SPELLCAST_START", "player", "c", 698)
	WoW.Fire("UNIT_SPELLCAST_INTERRUPTED", "player", "c", 698)
	Cast()
	T.eq(bob.status, "waiting", "no target and no click: nobody is marked")
end)

T.test("arrival: an accepted summon delivers and whispers the step", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	S.units.target = S.units.party1
	Cast()
	WoW.sent = {}
	summonStatus.party1 = 1
	WoW.Advance(3)
	T.eq(bob.status, "summoning")
	T.eq({ M.StatusText(bob) }, { "pending", UI.WARN })
	summonStatus.party1 = 2
	WoW.Advance(2)
	T.eq(bob.status, "delivered")
	T.eq(bob.station, 3)
	T.ok(bob.done[2])
	T.eq(bob.charged, 50000, "Payments charged the delivery")
	T.no(M.Active()[bob.key])
	local w = Sent("WHISPER")
	T.eq(#w, 1)
	T.ok(w[1].msg:find("You're at stop 2, Bob", 1, true))
	T.ok(w[1].msg:find("Next stop: Loch Modan", 1, true))
	WoW.Advance(5)
	T.eq(bob.summons, 1, "delivered once")
	S.units.target = nil
end)

T.test("arrival by range; the last stop says goodbye; summonAdvance off keeps the station", function()
	Reset()
	ns.Set("service.station", 4)
	local bob = Customer("Bob Builder", 4, "party1")
	S.units.target = S.units.party1
	Cast()
	WoW.sent = {}
	inRange.party1 = true
	WoW.Advance(2)
	T.eq(bob.status, "finished")
	T.eq(bob.station, 5)
	T.ok(Sent("WHISPER")[1].msg:find("last stop", 1, true))
	T.eq({ M.StatusText(bob) }, { "done", UI.GOOD })

	ns.Set("service.station", 2)
	ns.Set("quests.summonAdvance", false)
	local ann = Customer("Ann Archer", 2, "party2")
	S.units.target = S.units.party2
	Cast()
	inRange.party2 = true
	WoW.Advance(2)
	T.eq(ann.station, 2)
	T.eq(ann.status, "invited")
	T.eq(ann.summons, 0)
	S.units.target = nil
end)

T.test("declined and unanswered summons go back to the queue", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	S.units.target = S.units.party1
	Cast()
	summonStatus.party1 = 3
	WoW.Advance(2)
	T.eq(bob.status, "invited")
	T.eq(bob.station, 2)
	T.no(M.Active()[bob.key])
	summonStatus.party1 = 0
	Cast()
	T.eq(bob.status, "summoning")
	WoW.Advance(160, 5)
	T.eq(bob.status, "invited", "timed out")
	S.units.target = nil
end)

T.test("CanSummon", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	local far = Customer("Far Away", 2)
	T.eq({ M.CanSummon(bob) }, { true })
	T.eq({ M.CanSummon(far) }, { false, "nogroup" })
	T.eq({ M.CanSummon(nil) }, { false, "nogroup" })
	C.SetStation(bob.key, 3, "manual")
	T.eq({ M.CanSummon(bob) }, { false, "wrongstation" })
	C.SetStation(bob.key, 2, "manual")
	C.AddCharge(bob.key, 100)
	T.eq({ M.CanSummon(bob) }, { true, "unpaid" })
	S.items[6265] = 0
	T.eq({ M.CanSummon(bob) }, { false, "noshards" })
	S.items[6265] = 5
	ns.Set("service.station", 0)
	S.mapID, S.zone = 1, "Elsewhere"
	ns.UpdateStation()
	T.eq(M.MyStation(), nil)
	T.eq({ M.CanSummon(bob) }, { false, "nostation" })
end)

T.test("clicking someone who owes warns the operator", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	C.AddCharge(bob.key, 50000)
	local row = Row()
	M.BindRow(row, bob)
	WoW.lastSound = nil
	row:Click("LeftButton", false)
	row:Click("LeftButton", false)
	local n = 0
	for _, line in ipairs(WoW.printed) do if line:find("Bob Builder still owes 5g", 1, true) then n = n + 1 end end
	T.eq(n, 1)
	T.eq(WoW.lastSound, SOUNDKIT.RAID_WARNING)
end)

T.test("StatusText", function()
	Reset()
	local T0 = UI.Theme()
	local bob = Customer("Bob Builder", 2, "party1")
	T.eq((M.StatusText(bob)), "waiting 0s")
	WoW.Advance(185, 5)
	T.eq({ M.StatusText(bob) }, { "waiting 3m", T0.muted })
	C.SetStatus(bob.key, "invited")
	T.eq((M.StatusText(bob)), "invited")
	C.SetStatus(bob.key, "summoning")
	T.eq((M.StatusText(bob)), "summoning...")
	summonStatus.party1 = 3
	T.eq({ M.StatusText(bob) }, { "declined", UI.BAD })
	summonStatus.party1 = WoW.SECRET
	T.eq((M.StatusText(bob)), "summoning...")
	C.MarkDelivered(bob.key, 2)
	T.eq({ M.StatusText(bob) }, { "at Stonetalon", UI.GOOD })
	T.eq((M.StatusText(nil)), "")
end)

T.test("soul shards", function()
	Reset()
	local counts = {}
	ns.Listen("SHARDS_CHANGED", function(n) counts[#counts + 1] = n end)
	T.eq(M.Shards(), 5)
	Bags()
	T.eq(#counts, 0, "unchanged: no event")
	S.items[6265] = 2
	Bags()
	T.eq(counts, { 2 })
	T.ok(WoW.printed[#WoW.printed]:find("only 2 soul shards left", 1, true))
	WoW.lastSound = nil
	S.items[6265] = 0
	Bags()
	T.eq(counts, { 2, 0 })
	T.eq(WoW.lastSound, SOUNDKIT.RAID_WARNING)
	T.ok(WoW.printed[#WoW.printed]:find("out of soul shards", 1, true))
	S.items[6265] = 3
	WoW.lastSound = nil
	Bags()
	T.eq(counts, { 2, 0, 3 })
	T.eq(WoW.lastSound, nil)
end)

-- The ask: no FPS drops from unthrottled handlers such as BAG_UPDATE bursts.
-- Looting or sorting fires BAG_UPDATE once per bag in the same frame.
T.test("a burst of BAG_UPDATE counts the shards once, on the next frame", function()
	Reset()
	local counts, reads = {}, 0
	ns.Listen("SHARDS_CHANGED", function(n) counts[#counts + 1] = n end)
	local GetCount = C_Item.GetItemCount
	C_Item.GetItemCount = function(id) reads = reads + 1; return GetCount(id) end
	S.items[6265] = 4
	for bag = 0, 4 do WoW.Fire("BAG_UPDATE", bag) end
	local inBurst = reads
	WoW.Advance(0.1)
	C_Item.GetItemCount = GetCount
	T.eq(inBurst, 0, "nothing read inside the burst")
	T.eq(reads, 1)
	T.eq(counts, { 4 })
end)

-- The ask: no FPS drops from unthrottled handlers. Spell casts fire for every
-- nameplate, party and target unit; the Ritual handlers only want the player.
T.test("spell casts of other units do not wake the addon", function()
	Reset()
	T.eq(WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "nameplate1", "cast-1", 698), 0)
	T.eq(WoW.Fire("UNIT_SPELLCAST_START", "party1", "cast-1", 698), 0)
	T.eq(WoW.Fire("UNIT_SPELLCAST_INTERRUPTED", "target", "cast-1", 698), 0)
	T.eq(WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 1), 1)
end)

T.test("cast on key down: the press already names the customer", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	Customer("Ann Archer", 2, "party2")
	S.units.target = S.units.party2      -- the target is someone else
	local row = Row()
	M.BindRow(row, bob)
	row:Click("LeftButton", true)        -- the secure action ran on the press
	WoW.Fire("UNIT_SPELLCAST_START", "player", "cast-1", 698)
	row:Click("LeftButton", false)
	WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 698)
	T.eq(bob.status, "summoning")
	T.eq(C.Get("ann archer").status, "waiting")
	S.units.target = nil
end)

T.test("a Ritual reported twice whispers once", function()
	Reset()
	local bob = Customer("Bob Builder", 2, "party1")
	S.units.target = S.units.party1
	Cast()
	Cast()
	T.eq(#Sent("WHISPER"), 1)
	T.eq(#Sent("PARTY"), 1)
	S.units.target = nil
end)

T.test("the low-shard line follows service.lowShards", function()
	Reset()
	ns.Set("service.lowShards", 4)
	S.items[6265] = 4
	Bags()
	T.ok(WoW.printed[#WoW.printed]:find("only 4 soul shards left", 1, true))
	WoW.printed = {}
	S.items[6265] = 3
	Bags()
	T.eq(#WoW.printed, 0, "said once when the line is crossed")
	ns.Set("service.lowShards", 0)
	S.items[6265] = 5
	Bags()
	S.items[6265] = 1
	Bags()
	T.eq(#WoW.printed, 0, "0 = no low warning")
	S.items[6265] = 0
	Bags()
	T.ok(WoW.printed[#WoW.printed]:find("out of soul shards", 1, true))
	ns.Set("service.lowShards", 3)
end)
