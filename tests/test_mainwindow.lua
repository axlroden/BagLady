local ADDON, ns, T = ...
local UI, D = ns.UI, ns.Data
local M = ns.modules.MainWindow

-- Only the two UI modules stay real; the logic modules are replaced by fakes
-- that follow CONTRACT.md, so this file tests the window and nothing else.
for i = #ns.moduleList, 1, -1 do
	local name = ns.moduleList[i].name
	if name ~= "MainWindow" and name ~= "Options" then table.remove(ns.moduleList, i) end
end

local now = ns.Now()
local customers, calls = {}, {}
local function Log(name, ...) calls[#calls + 1] = { name, ... } end
local function Called(name)
	local out = {}
	for _, c in ipairs(calls) do if c[1] == name then out[#out + 1] = c end end
	return out
end
local function Customer(name, fields)
	local e = { key = ns.NameKey(name), name = name, faction = "Alliance", station = 1, status = "waiting", source = "whisper",
		done = {}, paid = 0, charged = 0, owed = 0, summons = 0, notes = "", firstSeen = now - 1000, lastSeen = now, requestedAt = now }
	for k, v in pairs(fields or {}) do e[k] = v end
	customers[e.key] = e
	return e
end
local anna = Customer("Anna Mage", { class = "MAGE", station = 2, done = { [1] = true }, paid = 50000, charged = 100000,
	owed = 50000, summons = 1, notes = "tips well", requestedAt = now - 300, quest = 79192 })
local bob = Customer("Bob Warrior", { class = "WARRIOR", station = 3, status = "invited", source = "unitquest", requestedAt = now - 900 })
local carl = Customer("Carl Priest", { class = "PRIEST", station = D.DONE, status = "finished", source = "summon",
	done = { true, true, true, true }, paid = 150000, requestedAt = now - 5000 })
local dora = Customer("Dora Lock", { class = "WARLOCK", station = 2, source = "manual", requestedAt = now - 100 })

local function Matches(e, f)
	if not f then return true end
	if f.station and e.station ~= f.station then return false end
	if type(f.status) == "string" and e.status ~= f.status then return false end
	return true
end
local blacklist = {}
ns.modules.Customers = {
	Get = function(key) return customers[key] end,
	List = function(f)
		local out = {}
		for _, e in pairs(customers) do if Matches(e, f) then out[#out + 1] = e end end
		table.sort(out, function(a, b) return a.key < b.key end)
		return out
	end,
	Count = function(f)
		local n = 0
		for _, e in pairs(customers) do if Matches(e, f) then n = n + 1 end end
		return n
	end,
	SetStation = function(key, station, source) Log("SetStation", key, station, source); customers[key].station = station; return true end,
	SetStatus = function(key, status) Log("SetStatus", key, status) end,
	SetNote = function(key, text) Log("SetNote", key, text); customers[key].notes = text end,
	Remove = function(key) Log("Remove", key); customers[key] = nil; return true end,
	Blacklist = function(name, reason) Log("Blacklist", name, reason); blacklist[ns.NameKey(name)] = { name = name, reason = reason } end,
	IsBlacklisted = function(name) local r = blacklist[ns.NameKey(name)]; return r ~= nil, r end,
	Position = function() return 1 end,
}
local shards, due, nextIn = 12, 0, 75
ns.modules.Summon = {
	SetupRow = function(row) Log("SetupRow", row) end,
	BindRow = function(row, entry)
		if InCombatLockdown() then return false end
		Log("BindRow", row, entry)
		row:SetAttribute("unit1", entry and entry.name or nil)
		row.entry = entry
		return true
	end,
	NextButton = function(parent)
		return UI.Button(parent, "Summon next", 10, 10, nil, true, nil, "SecureActionButtonTemplate")
	end,
	Shards = function() return shards end,
	StatusText = function(entry) return entry.status == "waiting" and "waiting " .. ns.FormatTime(ns.Now() - entry.requestedAt) or entry.status, UI.GOOD end,
}
ns.modules.Payments = {
	Session = function() return { started = now - 3600, earned = 120000, payments = 3, summons = 4, customers = 2 } end,
	Lifetime = function() return { total = 990000, payments = 30, summons = 40, customers = 20 } end,
	IsUnpaid = function(entry) return (entry.owed or 0) > 0 end,
	Credit = function(name, copper, note) Log("Credit", name, copper, note) end,
}
ns.modules.Sync = {
	Peers = function()
		return { { key = "alt lock", name = "Alt Lock", station = 3, online = true }, { key = "old lock", name = "Old Lock", online = false } }
	end,
}
ns.modules.Ads = {
	Due = function() return due end,
	NextIn = function() return nextIn end,
	SendDue = function() Log("SendDue"); local n = due; due = 0; return n end,
}
ns.modules.Requests = {
	InviteAll = function() Log("InviteAll"); return 2 end,
	Invite = function(key) Log("Invite", key); return true end,
}
ns.modules.Quests = nil
local opened = 0
local realOptionsToggle = ns.modules.Options and ns.modules.Options.Toggle

-- A recording stand-in for the context menu.
local menu
local function Node()
	local n = { items = {} }
	function n:CreateButton(text, fn)
		local child = Node()
		child.text, child.fn = text, fn
		self.items[#self.items + 1] = child
		return child
	end
	function n:CreateTitle(text) self.title = text end
	function n:CreateDivider() end
	function n:CreateRadio(text, selected, fn) self.items[#self.items + 1] = { text = text, selected = selected, fn = fn } end
	function n:Find(text)
		for _, it in ipairs(self.items) do if it.text == text then return it end end
	end
	return n
end
MenuUtil.CreateContextMenu = function(owner, generator)
	menu = Node()
	generator(owner, menu)
end

local function RowFor(entry)
	for i = 1, M.list.count do
		if M.list.rows[i].item == entry then return M.list.rows[i] end
	end
end

T.test("Refresh before the window exists is harmless", function()
	T.no(M.IsShown())
	M.Refresh()
	T.eq(BagLadyMain, nil)
end)

T.test("Show builds the window and lists the customers", function()
	T.ok(M.Show())
	T.ok(M.IsShown())
	T.ok(M.win == BagLadyMain)
	T.eq(M.list.count, 4)
	T.ok(M.list.secure)
	-- my station (Stonetalon = 2) first, longest wait first; finished last
	T.ok(M.list.rows[1].item == anna)
	T.ok(M.list.rows[2].item == dora)
	T.ok(M.list.rows[3].item == bob)
	T.ok(M.list.rows[4].item == carl)
	T.eq(#Called("SetupRow"), 4)
	T.eq(#Called("BindRow"), 4)
	local row = M.list.rows[1]
	T.ok(row.entry == anna)
	T.eq(row:GetAttribute("unit1"), "Anna Mage")
	T.eq(row.name:GetText(), "Anna Mage")
	T.eq(row.pips.states, { "done", "done", "current", "pending", "pending" })
	T.ok(row.status:GetText():find("waiting 5m", 1, true), row.status:GetText())
	T.eq(row.wait:GetText(), "5m")
	T.ok(row.money:GetText():find("owes 5g", 1, true), row.money:GetText())
	T.eq(row.source:GetText(), "whisper")
	T.eq(row.warning, "unpaid")
	T.ok(row.bar:IsShown())
	T.eq(RowFor(dora).warning, nil)
	T.no(RowFor(dora).bar:IsShown())
	T.eq(RowFor(carl).wait:GetText(), "")
	T.eq(RowFor(carl).pips.states, { "done", "done", "done", "done", "done" })
	T.eq(RowFor(bob).source:GetText(), "quest")
end)

T.test("header, tab counts and footer", function()
	local s = M.summary
	T.ok(s.station:GetText():find("Station 2 - Stonetalon Mountains", 1, true), s.station:GetText())
	T.ok(s.station:GetText():find("(auto)", 1, true))
	T.ok(s.shards:GetText():find("12 shards", 1, true))
	T.ok(s.earned:GetText():find("12g", 1, true))
	T.ok(s.earned:GetText():find("99g", 1, true))
	T.ok(s.peers:GetText():find("2 waiting", 1, true), s.peers:GetText())
	T.ok(s.peers:GetText():find("Alt @ Loch Modan", 1, true), s.peers:GetText())
	T.no(s.peers:GetText():find("Old", 1, true))
	T.eq(M.strip.buttons.ALL.label:GetText(), "All (4)")
	T.eq(M.strip.buttons["1"].label:GetText(), "Barrens (0)")
	T.eq(M.strip.buttons["2"].label:GetText(), "Stonetalon (2)")
	T.eq(M.strip.buttons["3"].label:GetText(), "Loch Modan (1)")
	T.eq(M.strip.buttons["4"].label:GetText(), "Arathi (0)")
	T.eq(M.strip.buttons.DONE.label:GetText(), "Done (1)")
	T.ok(M.win.footLeft:GetText():find("summon", 1, true))
	T.eq(M.buttons.advertise.label:GetText(), "Advertise 1:15")
	T.no(M.buttons.advertise.primary)
	-- a fixed station and low shards
	ns.Set("service.station", 4)
	shards = 2
	M.Refresh()
	T.ok(s.station:GetText():find("Station 4 - Arathi Highlands", 1, true))
	T.ok(s.station:GetText():find("(fixed)", 1, true))
	T.ok(s.shards:GetText():find(UI.Hex(UI.WARN), 1, true), "low shards in the warning colour")
	shards = 0
	M.Refresh()
	T.ok(s.shards:GetText():find(UI.Hex(UI.BAD), 1, true))
	ns.Set("service.station", 0)
	shards = 12
end)

T.test("every tab filters the list", function()
	local want = { ALL = 4, ["0"] = 0, ["1"] = 0, ["2"] = 2, ["3"] = 1, ["4"] = 0, DONE = 1 }
	for _, key in ipairs(M.strip.order) do
		M.strip.buttons[key]:Click()
		T.eq(ns.Get("filter"), key)
		T.eq(M.strip:Selected(), key)
		T.eq(M.list.count, want[key], "tab " .. key)
		T.eq(M.list.empty:IsShown(), want[key] == 0)
	end
	ns.Set("filter", "ALL")
	T.eq(M.strip:Selected(), "ALL")
	T.eq(M.list.count, 4)
end)

T.test("a pip click sets the station by hand", function()
	local row = RowFor(dora)
	calls = {}
	row.pips.pips[4]:Click("LeftButton")
	T.eq(Called("SetStation")[1], { "SetStation", "dora lock", 3, "manual" })
	row.pips.pips[4]:Click("RightButton")
	T.eq(Called("SetStation")[2], { "SetStation", "dora lock", 4, "manual" })
	row.pips.pips[5]:Click("RightButton")
	T.eq(Called("SetStation")[3], { "SetStation", "dora lock", D.DONE, "manual" })
	row.pips.pips[1]:Click("LeftButton")
	T.eq(Called("SetStation")[4], { "SetStation", "dora lock", 0, "manual" })
	T.ok(row.pips.pips[1]:GetScript("OnEnter"))
	row.pips.pips[2]:Run("OnEnter"); row.pips.pips[2]:Run("OnLeave")
	dora.station = 2
	M.Refresh()
end)

T.test("tooltip details", function()
	local lines = {}
	for _, l in ipairs(M.Details(anna)) do lines[l[1]] = l[2] end
	T.eq(lines["Needs next"], "stop 2 - Stonetalon Mountains")
	T.eq(lines["Step known from"], "they whispered it")
	T.eq(lines["Last stop"], "The Barrens")
	T.eq(lines["Quest seen"], "Stepping Stones")
	T.eq(lines["Note"], "tips well")
	T.eq(lines["Summons"], "1")
	T.ok(lines["Owes"])
	T.ok(lines["First seen"]:find("ago", 1, true))
	T.eq(M.Details(carl)[1][2], "nothing - finished")
	RowFor(anna):Run("OnEnter"); RowFor(anna):Run("OnLeave")
end)

T.test("row menu: note, payment, blacklist, remove", function()
	local row = RowFor(anna)
	calls = {}
	row.menu:Click()
	T.eq(menu.title, "Anna Mage")
	for _, text in ipairs({ "Invite", "Whisper", "Set note...", "Mark paid...", "Back to waiting", "Blacklist...", "Remove" }) do
		T.ok(menu:Find(text), text)
	end
	T.eq(#menu:Find("Whisper").items, 6)
	menu:Find("Invite").fn()
	T.eq(Called("Invite")[1][2], "anna mage")

	menu:Find("Set note...").fn()
	T.ok(BagLadyPrompt:IsShown())
	T.eq(BagLadyPrompt.field:GetText(), "tips well")
	BagLadyPrompt.field:SetText("  pays in silver ")
	BagLadyPrompt.ok:Click()
	T.no(BagLadyPrompt:IsShown())
	T.eq(Called("SetNote")[1], { "SetNote", "anna mage", "pays in silver" })

	menu:Find("Mark paid...").fn()
	BagLadyPrompt.field:SetText("2g 50s")
	BagLadyPrompt.field:Run("OnEnterPressed")
	T.eq(Called("Credit")[1], { "Credit", "Anna Mage", 25000, "manual" })
	menu:Find("Mark paid...").fn()
	BagLadyPrompt.field:SetText("lots")
	BagLadyPrompt.ok:Click()
	T.eq(#Called("Credit"), 1)
	menu:Find("Mark paid...").fn()
	BagLadyPrompt.cancel:Click()
	T.eq(#Called("Credit"), 1)

	menu:Find("Back to waiting").fn()
	T.eq(Called("SetStatus")[1], { "SetStatus", "anna mage", "waiting" })

	local tmp = Customer("Evil Rogue", { station = 1 })
	M.Refresh()
	T.eq(M.list.count, 5)
	RowFor(tmp).menu:Click()
	menu:Find("Blacklist...").fn()
	BagLadyPrompt.field:SetText("scammer")
	BagLadyPrompt.ok:Click()
	T.eq(Called("Blacklist")[1], { "Blacklist", "Evil Rogue", "scammer" })
	M.Refresh()
	T.eq(RowFor(tmp).warning, "blacklist")
	menu:Find("Remove").fn()
	T.eq(Called("Remove")[1][2], "evil rogue")
	blacklist = {}
	M.Refresh()
	T.eq(M.list.count, 4)
end)

T.test("Advertise button: count, glow, click", function()
	local btn = M.buttons.advertise
	due = 2
	ns.Fire("ADS_DUE", 2)
	WoW.Advance(0.5)
	T.eq(btn.label:GetText(), "Advertise (2)")
	T.ok(btn.primary)
	T.ok(btn.lit)
	T.ok(btn.glow:IsShown())
	ns.Set("ads.glow", false)
	T.ok(btn.primary)
	T.no(btn.lit)
	T.no(btn.glow:IsShown())
	ns.Set("ads.glow", true)
	calls = {}
	btn:Click()
	T.eq(#Called("SendDue"), 1)
	T.eq(M.win.footRight:GetText(), "2 messages sent")
	T.eq(btn.label:GetText(), "Advertise 1:15")
	T.no(btn.primary)
	T.no(btn.glow:IsShown())
	-- lines queued for a click count too and are flushed by it
	ns.Send("hello General", "CHANNEL", "General")
	WoW.Advance(0.5)
	T.eq(btn.label:GetText(), "Advertise (1)")
	local before = #WoW.sent
	btn:Click()
	T.eq(#WoW.sent, before + 1)
	T.eq(WoW.sent[#WoW.sent].msg, "hello General")
	T.eq(ns.PendingCount(), 0)
	btn:Click()
	T.eq(M.win.footRight:GetText(), "no advertising message is due")
	nextIn = nil
	M.Refresh()
	T.eq(btn.label:GetText(), "Advertise")
	nextIn = 75
	M.buttons.invite:Click()
	T.eq(#Called("InviteAll"), 1)
	T.eq(M.win.footRight:GetText(), "2 invites sent")
end)

T.test("bus events refresh once per frame; the ticker updates wait times", function()
	local updates = 0
	local realUpdate = M.list.Update
	M.list.Update = function(...) updates = updates + 1; return realUpdate(...) end
	shards = 1
	ns.Fire("SHARDS_CHANGED", 1)
	ns.Fire("PEERS_CHANGED")
	ns.Fire("SHARDS_CHANGED", 1)
	T.eq(updates, 0)
	WoW.Advance(0.5)
	T.eq(updates, 1)
	T.ok(M.summary.shards:GetText():find("1 shard|r", 1, true), M.summary.shards:GetText())
	M.list.Update = realUpdate
	shards = 12
	T.eq(RowFor(dora).wait:GetText(), "1m")
	WoW.Advance(65, 1)
	T.eq(RowFor(dora).wait:GetText(), "2m")
	T.eq(M.win.footRight:GetText(), "v" .. ns.Version())
end)

-- The ask: no FPS drops. The once-a-second ticker repaints only the cells that
-- change with time; names, money and warnings repaint on their bus events.
T.test("the ticker repaints the wait and status cells, not whole rows", function()
	local filter = ns.Get("filter")
	ns.Set("filter", "ALL")
	local eve = Customer("Eve Hunter", { class = "HUNTER", station = 2, requestedAt = ns.Now() - 90 })
	M.Refresh()
	local row = RowFor(eve)
	local before = { row.wait:GetText(), row.status:GetText() }
	local checks, IsBlacklisted = 0, ns.modules.Customers.IsBlacklisted
	ns.modules.Customers.IsBlacklisted = function(...) checks = checks + 1; return IsBlacklisted(...) end
	eve.status = "invited"
	WoW.Advance(60, 1)
	ns.modules.Customers.IsBlacklisted = IsBlacklisted
	local after = { row.wait:GetText(), row.status:GetText() }
	customers[eve.key] = nil
	ns.Set("filter", filter)
	T.eq(before, { "1m", "waiting 1m" })
	T.eq(after, { "2m", "invited" })
	T.eq(checks, 0, "no blacklist look-ups on a tick")
end)

T.test("combat: texts only, rows re-filled afterwards", function()
	M.Refresh()
	calls = {}
	WoW.SetCombat(true)
	local late = Customer("Fay Late", { station = 2, requestedAt = now - 50 })
	anna.status = "summoning"
	M.Refresh()
	T.ok(M.dirty)
	T.eq(M.list.count, 4)
	T.eq(#Called("BindRow"), 0)
	T.eq(RowFor(anna).status:GetText(), "summoning")
	T.ok(M.win.subtitle:GetText():find("after combat", 1, true))
	T.ok(M.win.footLeft:GetText():find("after combat", 1, true))
	-- the window can't be closed or re-opened in combat
	local printed = #WoW.printed
	T.eq(M.Toggle(), false)
	T.ok(M.IsShown())
	T.eq(#WoW.printed, printed + 1)
	-- settings that move secure frames wait too
	local h = M.list:GetHeight()
	ns.Set("rows", 6)
	T.eq(M.list:GetHeight(), h)
	-- pips still work (non-secure children)
	RowFor(anna).pips.pips[3]:Click("LeftButton")
	T.eq(#Called("SetStation"), 1)
	anna.station = 2

	WoW.SetCombat(false)
	T.no(M.dirty)
	T.eq(M.list.count, 5)
	T.ok(RowFor(late))
	T.ok(#Called("BindRow") >= 5)
	T.eq(M.list:GetHeight(), 6 * 28 - 2)
	T.no(M.win.subtitle:GetText():find("after combat", 1, true))
	customers[late.key] = nil
	anna.status = "waiting"
	ns.Set("rows", 10)
	T.eq(M.list:GetHeight(), 10 * 28 - 2)
end)

T.test("compact mode hides the summary but keeps the buttons", function()
	local tall = M.win:GetHeight()
	T.ok(M.summary:IsShown())
	ns.Set("compact", true)
	T.no(M.summary:IsShown())
	for _, name in ipairs({ "advertise", "next", "invite", "options" }) do T.ok(M.buttons[name]:IsShown(), name) end
	T.eq(M.win:GetHeight(), tall - 44 - 8, "shorter by the summary card only")
	T.ok(M.win.subtitle:GetText():find("Station 2", 1, true), M.win.subtitle:GetText())
	T.eq(M.list.count, 4)
	ns.Set("compact", false)
	T.ok(M.summary:IsShown())
	T.ok(M.buttons.next:IsShown())
	T.eq(M.win:GetHeight(), tall)
end)

T.test("window settings: scale, lock, Esc, position", function()
	ns.Set("scale", 1.5)
	T.eq(BagLadyMain:GetScale(), 1.5)
	ns.Set("scale", 1)
	T.ok(tContains(UISpecialFrames, "BagLadyMain"))
	ns.Set("escClose", false)
	T.no(tContains(UISpecialFrames, "BagLadyMain"))
	ns.Set("escClose", true)
	ns.db.profile.pos = { "TOPLEFT", "TOPLEFT", 10, -10 }
	ns.ResetPositions()
	T.eq(ns.db.profile.pos, nil)
	T.eq(BagLadyMain:GetNumPoints(), 1)
	T.ok(M.Hide())
	T.no(M.IsShown())
	T.ok(M.Toggle())
	T.ok(M.IsShown())
end)

T.test("works without the logic modules", function()
	local saved = {}
	for _, name in ipairs({ "Customers", "Summon", "Payments", "Sync", "Ads", "Requests", "Quests" }) do
		saved[name] = ns.modules[name]
		ns.modules[name] = nil
	end
	M.Refresh()
	T.eq(M.list.count, 0)
	T.ok(M.list.empty:IsShown())
	T.eq(M.buttons.advertise.label:GetText(), "Advertise")
	M.buttons.advertise:Click()
	M.buttons.invite:Click()
	T.eq(M.win.footRight:GetText(), "inviting is not available")
	WoW.Advance(2, 1)
	for name, m in pairs(saved) do ns.modules[name] = m end
	M.Refresh()
	T.eq(M.list.count, 4)
end)

T.test("the shard warning colour follows service.lowShards", function()
	shards = 5
	ns.Set("service.lowShards", 5)
	T.ok(M.summary.shards:GetText():find(UI.Hex(UI.WARN), 1, true), "at the threshold")
	ns.Set("service.lowShards", 4)
	T.no(M.summary.shards:GetText():find(UI.Hex(UI.WARN), 1, true), "above it")
	ns.Set("service.lowShards", 0)
	shards = 1
	M.Refresh()
	T.no(M.summary.shards:GetText():find(UI.Hex(UI.WARN), 1, true), "0 = no warning colour")
	shards = 0
	M.Refresh()
	T.ok(M.summary.shards:GetText():find(UI.Hex(UI.BAD), 1, true), "none left is always red")
	shards = 12
	ns.Set("service.lowShards", 3)
end)
