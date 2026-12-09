-- Start / Stop: stopped, Bag Lady says nothing on its own.
local ADDON, ns, T = ...
local S = WoW.state
local dir = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$")
local C = loadstring(WoW.ReadFile(dir .. "/customers_stub.lua"), "@customers_stub.lua")(ns)

local theirs = 0
function GetTargetTradeMoney() return theirs end
function GetPlayerTradeMoney() return 0 end
function UnitIsGroupLeader() return true end

local function Reset(running)
	WoW.SetCombat(false)
	C.entries, C.blacklist, C.calls = {}, {}, {}
	WoW.sent, WoW.invited, WoW.printed = {}, {}, {}
	for unit in pairs(S.units) do if unit ~= "player" then S.units[unit] = nil end end
	S.inGroup, S.inRaid = false, false
	theirs = 0
	ns.Set("requests.keywords", "bag, summon, 123")
	ns.Set("requests.autoReply", true)
	ns.Set("requests.autoInvite", true)
	ns.Set("requests.autoAddGroup", true)
	ns.Set("requests.replyCooldown", 60)
	ns.Set("ads.channels.SAY.enabled", true)
	ns.db.char.adLast = {}
	ns.db.char.running = running and true or false
	WoW.Fire("GROUP_ROSTER_UPDATE")
	WoW.Advance(4000, 500)
	WoW.sent, WoW.invited, WoW.printed = {}, {}, {}
end

local function Sent(chatType)
	WoW.Advance(1)
	local list = {}
	for _, m in ipairs(WoW.sent) do if not chatType or m.chatType == chatType then list[#list + 1] = m end end
	return list
end

local function Join(unit, name, surname)
	S.inGroup = true
	S.units[unit] = { name = name, surname = surname, class = "MAGE", faction = "Alliance", level = 20 }
	WoW.Fire("GROUP_ROSTER_UPDATE")
end

T.test("a fresh login starts stopped, a /reload keeps it running", function()
	Reset(true)
	WoW.Fire("PLAYER_ENTERING_WORLD", false, true)
	T.ok(ns.Running(), "a /reload keeps it running")
	WoW.Fire("PLAYER_ENTERING_WORLD", true, false)
	T.no(ns.Running(), "a fresh login stops it")
end)

T.test("stopped: a whisper with a keyword gets no reply, no invite, no listing", function()
	Reset(false)
	WoW.Fire("CHAT_MSG_WHISPER", "summon pls", "Bob-Builder")
	T.eq(#Sent("WHISPER"), 0)
	T.eq(#WoW.invited, 0)
	T.no(C.Get(ns.NameKey("Bob Builder")))
end)

T.test("stopped: a Ritual of Summoning whispers and announces nothing", function()
	Reset(false)
	Join("party1", "Bob", "Builder")
	C.Upsert("Bob Builder", { station = 2 }, "manual")
	S.units.target = S.units.party1
	WoW.Fire("UNIT_SPELLCAST_START", "player", "c", 698)
	WoW.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 698)
	T.eq(#Sent(), 0)
	T.eq(C.Get(ns.NameKey("Bob Builder")).status ~= "summoning", true)
end)

T.test("stopped: group members are not listed, no ads are due", function()
	Reset(false)
	Join("party1", "Ann", "Other")
	WoW.Advance(10, 1)
	T.no(C.Get(ns.NameKey("Ann Other")))
	T.eq(ns.modules.Ads.Due(), 0)
	T.eq(ns.modules.Ads.SendDue(), 0)
	T.eq(ns.modules.Ads.NextIn(), nil)
end)

T.test("stopped: a trade is not counted or thanked", function()
	Reset(false)
	C.Upsert("Bob Builder", { station = 2 }, "manual")
	S.units.NPC = { name = "Bob", surname = "Builder", class = "MAGE", faction = "Alliance", level = 20 }
	WoW.Fire("TRADE_SHOW")
	theirs = 50000
	WoW.Fire("TRADE_ACCEPT_UPDATE", 1, 1)
	WoW.Fire("TRADE_CLOSED")
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	T.eq(#Sent("WHISPER"), 0)
	T.eq(C.Get(ns.NameKey("Bob Builder")).paid or 0, 0)
end)

T.test("Start: requests are answered again; Stop drops queued lines", function()
	Reset(false)
	ns.SetRunning(true)
	T.ok(ns.Running())
	T.ok(WoW.printed[#WoW.printed]:find("service started"), "says so")
	WoW.Fire("CHAT_MSG_WHISPER", "summon pls", "Bob-Builder")
	T.eq(#Sent("WHISPER"), 1)
	T.eq(#WoW.invited, 1)
	T.ok(C.Get(ns.NameKey("Bob Builder")))
	ns.Send("hello", "SAY")
	T.eq(ns.PendingCount(), 1)
	ns.SetRunning(false)
	T.no(ns.Running())
	T.eq(ns.PendingCount(), 0)
	T.ok(WoW.printed[#WoW.printed]:find("service stopped"), "says so")
end)

T.test("/bl start and /bl stop", function()
	Reset(false)
	ns.BL:SlashCmd("start")
	T.ok(ns.Running())
	ns.BL:SlashCmd("stop")
	T.no(ns.Running())
	ns.BL:SlashCmd("ads")
	T.ok(WoW.printed[#WoW.printed]:find("stopped"), "/bl ads says it is stopped")
end)

T.test("the window's Start button switches it and greys Advertise / Invite all", function()
	Reset(false)
	local MW = ns.modules.MainWindow
	MW.Show()
	local b = MW.buttons
	T.eq(b.start.label:GetText(), "Start")
	T.ok(b.advertise.disabled, "Advertise waits for Start")
	T.ok(b.invite.disabled, "Invite all waits for Start")
	b.start:Run("OnClick", "LeftButton")
	T.ok(ns.Running())
	MW.Refresh()
	T.eq(b.start.label:GetText(), "Stop")
	T.no(b.advertise.disabled)
	b.start:Run("OnClick", "LeftButton")
	T.no(ns.Running())
	MW.Hide()
end)
