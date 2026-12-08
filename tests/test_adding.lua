local ADDON, ns, T = ...
local S = WoW.state
local R = ns.modules.Requests
local C = ns.modules.Customers
local g = ns.db.global

function UnitIsPlayer(unit) return S.units[unit] ~= nil and not S.units[unit].npc end
function UnitIsGroupLeader() return true end
function UnitIsGroupAssistant() return false end

local BOB = { name = "Bob", surname = "Builder", class = "MAGE", faction = "Alliance", level = 20 }
local ANN = { name = "Ann", surname = "Archer", class = "HUNTER", faction = "Alliance", level = 18 }
local LOCK = { name = "Other", surname = "Lock", class = "WARLOCK", faction = "Alliance", level = 60 }

local function Reset(auto)
	wipe(g.customers); wipe(g.removed); wipe(g.blacklist)
	for unit in pairs(S.units) do if unit ~= "player" then S.units[unit] = nil end end
	S.inGroup, S.inRaid = false, false
	WoW.Fire("GROUP_ROSTER_UPDATE")
	WoW.Advance(10)
	ns.Set("requests.autoAddGroup", auto and true or false)
	ns.Set("requests.unitMenu", true)
	ns.Set("service.clickers", "")
	ns.Set("service.station", 3)
	wipe(WoW.addonMessages)
end

local function Join(units)
	S.inGroup = true
	for unit, who in pairs(units) do S.units[unit] = who end
	WoW.Fire("GROUP_ROSTER_UPDATE")
end

T.test("Add by name: guessed stop without a number, your word with one", function()
	Reset()
	local entry, created = R.Add("Bob Builder", nil, true)
	T.ok(entry and created)
	T.eq(entry.station, 3, "the stop you serve"); T.eq(entry.source, "whisper")
	entry = R.Add("Ann-Archer", 2, true)
	T.eq(entry.name, "Ann Archer"); T.eq(entry.station, 2); T.eq(entry.source, "manual")
	-- adding again changes nothing
	local again, made = R.Add("Bob Builder", nil, true)
	T.eq(again.station, 3); T.no(made)
end)

T.test("Add refuses yourself, helpers and the blacklist", function()
	Reset()
	local _, why = R.Add(ns.PlayerName(), nil, true)
	T.eq(why, "self")
	ns.Set("service.clickers", "Ann Archer")
	_, why = R.Add("Ann Archer", nil, true)
	T.eq(why, "clicker")
	C.Blacklist("Bob Builder", "no pay")
	_, why = R.Add("Bob Builder", nil, true)
	T.eq(why, "blacklisted")
	T.eq(C.Count(), 0)
end)

T.test("AddUnit and AddGroup take class and faction from the unit", function()
	Reset()
	Join({ party1 = BOB, party2 = ANN })
	S.units.target = BOB
	local entry = R.AddUnit("target", nil, true)
	T.eq(entry.name, "Bob Builder"); T.eq(entry.class, "MAGE"); T.eq(entry.faction, "Alliance")
	S.units.target = { name = "Boar", npc = true }
	T.eq(R.AddUnit("target", nil, true), nil)
	local list = R.GroupCandidates()
	T.eq(#list, 1); T.eq(list[1].name, "Ann Archer")
	T.eq(R.AddGroup(), 1)
	T.eq(C.Count(), 2)
	S.units.target = nil
end)

T.test("group members are listed automatically, Bag Lady users are not", function()
	Reset(true)
	Join({ party1 = BOB, party2 = LOCK })
	WoW.Advance(1)
	T.eq(#WoW.addonMessages, 1, "says hi to the group")
	T.eq(WoW.addonMessages[1].prefix, "BagLadyHi")
	WoW.Advance(1)
	T.eq(C.Count(), 0, "new members get a moment to say hi first")
	WoW.Fire("CHAT_MSG_ADDON", "BagLadyHi", "hi", "PARTY", "Other-Lock")
	WoW.Advance(8)
	T.ok(C.Get("bob builder")); T.no(C.Get("other lock"))
	T.ok(R.HasAddon("Other Lock"))
	-- removed by hand: not listed again while they stay
	C.Remove("bob builder", "manual")
	Join({ party3 = ANN })
	WoW.Advance(10)
	T.no(C.Get("bob builder")); T.ok(C.Get("ann archer"))
end)

T.test("a late hi takes an automatically listed member off again", function()
	Reset(true)
	Join({ party1 = BOB })
	WoW.Advance(10)
	T.ok(C.Get("bob builder"))
	WoW.Fire("CHAT_MSG_ADDON", "BagLadyHi", "hi", "PARTY", "Bob")
	T.no(C.Get("bob builder"))
end)

T.test("switched off: nobody is listed", function()
	Reset(false)
	Join({ party1 = ANN })
	WoW.Advance(10)
	T.eq(C.Count(), 0)
	ns.Set("requests.autoAddGroup", true)
	T.ok(C.Get("ann archer"), "switching it on lists the group")
end)

T.test("unit menus get an entry for players", function()
	Reset()
	Join({ party1 = BOB })
	local made = {}
	local root = { CreateDivider = function() end, CreateButton = function(_, text, fn) made[#made + 1] = { text, fn } end }
	R.ExtendUnitMenu(nil, root, { unit = "party1" })
	T.eq(#made, 1)
	made[1][2]()
	T.ok(C.Get("bob builder"))
	made = {}
	R.ExtendUnitMenu(nil, root, { unit = "player" })
	R.ExtendUnitMenu(nil, root, { name = "Chat Person" })
	T.eq(#made, 1, "not for yourself; chat names work")
	ns.Set("requests.unitMenu", false)
	R.ExtendUnitMenu(nil, root, { unit = "party1" })
	T.eq(#made, 1)
end)
