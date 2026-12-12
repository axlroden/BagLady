local ADDON, ns, T = ...
local UI = ns.UI
local M = ns.modules.Options

-- Only the two UI modules stay real; the logic modules are replaced by fakes
-- that follow CONTRACT.md.
for i = #ns.moduleList, 1, -1 do
	local name = ns.moduleList[i].name
	if name ~= "MainWindow" and name ~= "Options" then table.remove(ns.moduleList, i) end
end

local now = ns.Now()
local calls = {}
local function Log(name, ...) calls[#calls + 1] = { name, ... } end
local function Called(name)
	local out = {}
	for _, c in ipairs(calls) do if c[1] == name then out[#out + 1] = c end end
	return out
end

local blacklist, history = {}, {
	{ key = "carl priest", name = "Carl Priest", class = "PRIEST", paid = 150000, done = { true, true, true, true }, at = now - 100, reason = "finished" },
	{ key = "gone mage", name = "Gone Mage", class = "MAGE", paid = 0, done = {}, at = now - 9000, reason = "expired" },
}
local fakes = {
	Customers = {
		Blacklist = function(name, reason) Log("Blacklist", name, reason); blacklist[#blacklist + 1] = { key = ns.NameKey(name), name = name, reason = reason, at = now, by = "pytte soulreaper" } end,
		Unblacklist = function(name)
			Log("Unblacklist", name)
			for i, r in ipairs(blacklist) do if r.name == name then table.remove(blacklist, i) break end end
		end,
		BlacklistList = function() return blacklist end,
		History = function(search)
			Log("History", search)
			local out = {}
			for _, h in ipairs(history) do
				if not search or h.name:lower():find(search:lower(), 1, true) then out[#out + 1] = h end
			end
			return out
		end,
		Wipe = function(what) Log("Wipe", what) end,
		Count = function() return 3 end,
		Position = function() return nil end,
	},
	Payments = {
		Session = function() return { started = now - 3600, earned = 120000, payments = 3, summons = 4, customers = 2 } end,
		Lifetime = function() return { total = 990000, payments = 30, summons = 40, customers = 20 } end,
		ResetSession = function() Log("ResetSession") end,
		Owed = function() return 0 end,
	},
	Quests = {
		Sources = function()
			return { { key = "unitQuest", label = "Quest log", path = "quests.unitQuest", enabled = true, available = true },
				{ key = "questie", label = "Questie", path = "quests.questie", enabled = true, available = false } }
		end,
		AddonStatus = function()
			return { { name = "Questie", state = "missing", text = "not installed" }, { name = "Attune", state = "ok", text = "loaded" },
				{ name = "RestedXP", state = "na", text = "not available on Forever" } }
		end,
	},
	Sync = {
		Peers = function()
			return { { key = "alt lock", name = "Alt Lock", station = 3, seen = now - 30, online = true, trusted = true, lastSync = now - 120, shards = 7 },
				{ key = "old lock", name = "Old Lock", online = false, trusted = false } }
		end,
		LastSync = function() return now - 120 end,
		SyncNow = function() Log("SyncNow") end,
		AddPeer = function(name) Log("AddPeer", name) end,
		RemovePeer = function(name) Log("RemovePeer", name) end,
	},
	Ads = {
		Preview = function(key) Log("Preview", key); return "Bags! " .. key, true, 10 end,
	},
}
for _, name in ipairs({ "Customers", "Payments", "Quests", "Sync", "Ads", "Summon", "Requests" }) do ns.modules[name] = fakes[name] end

-- A recording stand-in for the context menu behind UI.Dropdown.
local menu
MenuUtil.CreateContextMenu = function(owner, generator)
	menu = { items = {} }
	function menu:CreateRadio(text, selected, fn) self.items[#self.items + 1] = { text = text, selected = selected, fn = fn } end
	generator(owner, menu)
end

local function Type(box, text)
	box:SetFocus()
	box:SetText(text)
	box:ClearFocus()
end

-- Every leaf of a defaults table as a dotted path.
local function Leaves(t, prefix, out)
	for k, v in pairs(t) do
		local path = prefix and (prefix .. "." .. tostring(k)) or tostring(k)
		if type(v) == "table" then Leaves(v, path, out) else out[#out + 1] = path end
	end
	return out
end

T.test("Refresh before the window exists is harmless", function()
	T.ok(ns.RefreshOptions == M.Refresh)
	M.Refresh()
	T.eq(BagLadyOptions, nil)
	T.no(M.IsShown())
end)

T.test("Show builds the window and remembers the tab", function()
	M.Show()
	T.ok(M.IsShown())
	T.ok(M.win == BagLadyOptions)
	T.eq(M.Current(), "General")
	T.ok(tContains(UISpecialFrames, "BagLadyOptions"))
	T.eq(M.strip.order, { "General", "Service", "Requests", "Messages", "Advertising", "Quests", "Sync", "Customers", "Profiles" })
	T.eq(M.strip.buttons.Quests.label:GetText(), "Quest tracking")
	T.ok(M.win.footRight:GetText():find("Profile: ", 1, true))
end)

T.test("every tab shows its own page", function()
	for _, key in ipairs(M.strip.order) do
		M.strip.buttons[key]:Click()
		T.eq(M.Current(), key)
		T.eq(M.strip:Selected(), key)
		T.eq(ns.Get("optionsTab"), key)
		for name, page in pairs(M.pages) do T.eq(page.scroll:IsShown(), name == key, name .. " while on " .. key) end
		local page = M.pages[key]
		T.ok(page.content:GetHeight() > 60, key .. " has content")
		page.scroll:Run("OnMouseWheel", -1)
		page.scroll:Run("OnMouseWheel", 1)
		T.eq(page.scroll:GetVerticalScroll(), 0)
	end
end)

T.test("every default setting has a control", function()
	local leaves = Leaves(ns.defaults.profile, nil, {})
	T.ok(#leaves > 80, "defaults walked")
	local missing = {}
	for _, path in ipairs(leaves) do
		if not (M.paths[path] or M.hidden[path]) then missing[#missing + 1] = path end
	end
	table.sort(missing)
	T.eq(missing, {}, "settings without a control")
	-- window state, not settings: the only paths without a control
	local hidden = {}
	for path in pairs(M.hidden) do hidden[#hidden + 1] = path end
	table.sort(hidden)
	T.eq(hidden, { "filter", "optionsTab" })
	-- and no control points at a path that doesn't exist
	local known, unknown = {}, {}
	for _, path in ipairs(leaves) do known[path] = true end
	for path in pairs(M.paths) do
		if not known[path] then unknown[#unknown + 1] = path end
	end
	T.eq(unknown, {}, "controls for unknown settings")
	for path in pairs(M.hidden) do T.no(M.paths[path], path) end
end)

T.test("General: sliders and toggles write through ns.Set", function()
	M.Show("general")
	Type(M.byPath.optionsScale.box, "150%")
	T.eq(ns.Get("optionsScale"), 1.5)
	T.eq(BagLadyOptions:GetScale(), 1.5)
	Type(M.byPath.optionsScale.box, "999")
	T.eq(ns.Get("optionsScale"), 2)
	ns.Set("optionsScale", 1)
	T.eq(M.byPath.optionsScale.box:GetText(), "100%")
	Type(M.byPath.scale.box, "50")
	T.eq(ns.Get("scale"), 0.5)
	ns.Set("scale", 1)
	Type(M.byPath.opacity.box, "60%")
	T.near(ns.Get("opacity"), 0.6)
	Type(M.byPath.rows.box, "40")
	T.eq(ns.Get("rows"), 25)
	M.byPath["minimap.hide"]:Click()
	T.eq(ns.Get("minimap.hide"), true)
	M.byPath["minimap.hide"]:Click()
	T.eq(ns.Get("minimap.hide"), false)
	for _, path in ipairs({ "locked", "compact", "escClose", "openOnLogin", "clickSound", "sounds", "loginMessage" }) do
		local before = ns.Get(path)
		M.byPath[path]:Click()
		T.eq(ns.Get(path), not before, path)
		M.byPath[path]:Click()
	end
end)

T.test("Service: station, prices as gold text", function()
	M.Show("Service")
	M.byPath["service.station"]:Click()
	T.eq(#menu.items, 6)
	T.eq(menu.items[1].text, "Auto (the zone you are in)")
	T.eq(menu.items[2].text, "Start - Westfall")
	menu.items[2].fn()
	T.eq(ns.Get("service.station"), -1); T.eq(ns.MyStation(), 0)
	T.eq(menu.items[5].text, "3 - Loch Modan")
	menu.items[5].fn()
	T.eq(ns.Get("service.station"), 3)
	T.eq(ns.MyStation(), 3)
	menu.items[1].fn()
	T.eq(ns.Get("service.station"), 0)
	local box = M.byPath["service.priceSummon"]
	T.eq(box:GetText(), "5g")
	Type(box, "7g 50s")
	T.eq(ns.Get("service.priceSummon"), 75000)
	T.eq(box:GetText(), "7g 50s")
	Type(box, "12")
	T.eq(ns.Get("service.priceSummon"), 120000)
	Type(box, "a lot")
	T.eq(ns.Get("service.priceSummon"), 120000)
	T.eq(box:GetText(), "12g")
	Type(M.byPath["service.priceChain"], "20g")
	T.eq(ns.Get("service.priceChain"), 200000)
	Type(M.byPath["service.expiry"].box, "0")
	T.eq(ns.Get("service.expiry"), 0)
	T.eq(M.byPath["service.expiry"].box:GetText(), "never")
	Type(M.byPath["service.clickers"], " Helper One, Helper Two ")
	T.eq(ns.Get("service.clickers"), "Helper One, Helper Two")
	ns.Set("service.priceSummon", 50000)
end)

T.test("Requests: keywords can't be emptied", function()
	M.Show("requests")
	local box = M.byPath["requests.keywords"]
	Type(box, "")
	T.eq(ns.Get("requests.keywords"), "bag, sleeping bag, inv, invite, summon, 123")
	T.eq(box:GetText(), "bag, sleeping bag, inv, invite, summon, 123")
	Type(box, "bag, taxi")
	T.eq(ns.Get("requests.keywords"), "bag, taxi")
	for _, ch in ipairs({ "WHISPER", "SAY", "YELL", "PARTY", "RAID", "GUILD", "CHANNEL" }) do
		local path = "requests.listen." .. ch
		local before = ns.Get(path)
		M.byPath[path]:Click()
		T.eq(ns.Get(path), not before, path)
	end
	Type(M.byPath["requests.replyCooldown"].box, "2")
	T.eq(ns.Get("requests.replyCooldown"), 5)
	M.byPath["requests.blacklist"]:Click()
	menu.items[2].fn()
	T.eq(ns.Get("requests.blacklist"), "REPLY")
end)

T.test("Messages: preview, byte counter, commit", function()
	M.Show("messages")
	local n = 0
	for _ in pairs(M.templates) do n = n + 1 end
	T.eq(n, 16)
	T.eq(M.Expand("{name} / {fullname} / {price} / {pos} / {owed} / {step} / {zone} / {unknown}"),
		"Sample / Sample Customer / 5g / 1 / 5g / 2 / Stonetalon Mountains / {unknown}")
	local field = M.templates["messages.reply"]
	T.ok(field.preview:GetText():find("Preview: Hi Sample!", 1, true), field.preview:GetText())
	local bytes = #M.Expand(ns.Get("messages.reply"))
	T.eq(field.counter:GetText(), bytes .. " / 255")
	-- typing: live preview and a counter that measures the expanded text
	field.edit:SetFocus()
	field.edit.__text = "Hello {name}, {price}"
	field.edit:Run("OnTextChanged", true)
	T.eq(field.preview:GetText(), "Preview: Hello Sample, 5g")
	T.eq(field.counter:GetText(), "16 / 255")
	field.edit.__text = string.rep("x", 250) .. " {fullname}"
	field.edit:Run("OnTextChanged", true)
	T.eq(field.counter:GetText(), "266 / 255")
	T.ok(field.preview:GetText():find("Too long", 1, true))
	field.edit.__text = "Hello {name}\nsecond line"
	field.edit:Run("OnTextChanged", true)
	field.edit:ClearFocus()
	T.eq(ns.Get("messages.reply"), "Hello {name} second line")
	T.eq(field:GetText(), "Hello {name} second line")
	-- Esc reverts
	field.edit:SetFocus()
	field.edit:SetText("discard me")
	field.edit:Run("OnEscapePressed")
	T.eq(ns.Get("messages.reply"), "Hello {name} second line")
	T.eq(field:GetText(), "Hello {name} second line")
	-- an empty template and an ad variant
	local empty = M.templates["messages.blacklisted"]
	T.eq(empty.preview:GetText(), "Empty: nothing is sent.")
	local ad = M.templates["messages.ads.B.2"]
	ad.edit:SetFocus(); ad.edit:SetText("WTS bags {zone}"); ad.edit:ClearFocus()
	T.eq(ns.Get("messages.ads.B.2"), "WTS bags {zone}")
	T.eq(ad.preview:GetText(), "Preview: WTS bags Stonetalon Mountains")
	-- prices feed the previews
	ns.Set("service.priceSummon", 20000)
	T.eq(M.Expand("{price}"), "2g")
	ns.Set("service.priceSummon", 50000)
end)

T.test("Advertising: per channel settings", function()
	M.Show("advertising")
	T.ok(#Called("Preview") >= 7)
	local s = M.byPath["ads.channels.GENERAL.interval"]
	T.eq(s.box:GetText(), "5 min")
	Type(s.box, "10")
	T.eq(ns.Get("ads.channels.GENERAL.interval"), 600)
	Type(s.box, "0.1")
	T.eq(ns.Get("ads.channels.GENERAL.interval"), 30)
	M.byPath["ads.channels.TRADE.enabled"]:Click()
	T.eq(ns.Get("ads.channels.TRADE.enabled"), true)
	M.byPath["ads.channels.SAY.set"]:Click()
	menu.items[2].fn()
	T.eq(ns.Get("ads.channels.SAY.set"), "B")
	Type(M.byPath["ads.channels.CUSTOM.name"], "bagservice")
	T.eq(ns.Get("ads.channels.CUSTOM.name"), "bagservice")
	T.no(M.byPath["ads.channels.SAY.name"])
	for _, path in ipairs({ "ads.enabled", "ads.glow", "ads.sound" }) do
		local before = ns.Get(path)
		M.byPath[path]:Click()
		T.eq(ns.Get(path), not before, path)
	end
	-- without the Ads module the preview comes from the templates
	ns.modules.Ads = nil
	M.Refresh()
	ns.modules.Ads = fakes.Ads
end)

T.test("Quest tracking: one toggle per source", function()
	M.Show("Quest tracking")
	T.eq(M.Current(), "Quests")
	for _, key in ipairs({ "unitQuest", "naowh", "questie", "attune", "whisper", "summonAdvance" }) do
		local path = "quests." .. key
		T.ok(M.byPath[path], path)
		M.byPath[path]:Click()
		T.eq(ns.Get(path), false, path)
		M.byPath[path]:Click()
		T.eq(ns.Get(path), true, path)
	end
	Type(M.byPath["quests.interval"].box, "30")
	T.eq(ns.Get("quests.interval"), 30)
end)

T.test("Sync: peers and sync now", function()
	M.Show("sync")
	T.eq(M.peerList.count, 2)
	local row = M.peerList.rows[1]
	T.eq(row.name:GetText(), "Alt Lock")
	T.eq(row.where:GetText(), "stop 3 - Loch Modan")
	T.eq(row.seen:GetText(), "online, 7 shards")
	T.eq(row.sync:GetText(), "synced 2m ago")
	T.ok(M.peerList.rows[2].name:GetText():find("not trusted", 1, true))
	calls = {}
	M.peerName:SetText("New Lock")
	M.peerAdd:Click()
	T.eq(Called("AddPeer")[1][2], "New Lock")
	T.eq(M.peerName:GetText(), "")
	row.remove:Click()
	T.eq(Called("RemovePeer")[1][2], "Alt Lock")
	Type(M.byPath["sync.key"], " secret words ")
	T.eq(ns.Get("sync.key"), "secret words")
	M.byPath["sync.enabled"]:Click()
	T.eq(ns.Get("sync.enabled"), false)
	M.byPath["sync.presence"]:Click()
	T.eq(ns.Get("sync.presence"), false)
	-- without the Sync module the list is edited in the setting itself
	ns.modules.Sync = nil
	M.peerName:SetText("alt lock")
	M.peerAdd:Click()
	M.peerName:SetText("Third Lock")
	M.peerName:Run("OnEnterPressed")
	M.peerName:SetText("Alt-Lock")
	M.peerAdd:Click()
	T.eq(ns.Get("sync.peers"), "alt lock, Third Lock")
	T.eq(M.byPath["sync.peers"]:GetText(), "alt lock, Third Lock")
	T.eq(M.peerList.count, 2)
	M.peerList.rows[1].remove:Click()
	T.eq(ns.Get("sync.peers"), "Third Lock")
	T.eq(M.peerList.count, 1)
	ns.modules.Sync = fakes.Sync
end)

T.test("Customers: blacklist, history, reset and wipe", function()
	M.Show("customers")
	T.eq(M.blackList.count, 0)
	T.ok(M.blackList.empty:IsShown())
	calls = {}
	M.blackAdd:Click()
	T.eq(#Called("Blacklist"), 0)
	M.blackName:SetText("Evil Rogue")
	M.blackReason:SetText("scammer")
	M.blackAdd:Click()
	T.eq(Called("Blacklist")[1], { "Blacklist", "Evil Rogue", "scammer" })
	T.eq(M.blackName:GetText(), "")
	T.eq(M.blackList.count, 1)
	T.eq(M.blackList.rows[1].name:GetText(), "Evil Rogue")
	T.eq(M.blackList.rows[1].reason:GetText(), "scammer")
	M.blackList.rows[1].remove:Click()
	T.eq(Called("Unblacklist")[1][2], "Evil Rogue")
	T.eq(M.blackList.count, 0)

	T.eq(M.historyList.count, 2)
	T.eq(M.historyList.rows[1].name:GetText(), "Carl Priest")
	T.eq(M.historyList.rows[1].done:GetText(), "4 of 4 stops")
	T.eq(M.historyList.rows[2].reason:GetText(), "expired")
	M.historySearch:SetText("gone")
	T.eq(M.historyList.count, 1)
	T.eq(M.historyList.rows[1].name:GetText(), "Gone Mage")
	M.historySearch:SetText("")
	T.eq(M.historyList.count, 2)

	Type(M.byPath["customers.historyLimit"].box, "1000")
	T.eq(ns.Get("customers.historyLimit"), 1000)
	Type(M.byPath["customers.keepFinished"].box, "30")
	T.eq(ns.Get("customers.keepFinished"), 30)

	-- destructive buttons need a second click
	calls = {}
	local wipes = { "customers", "history", "blacklist", "all" }
	for i, btn in ipairs(M.wipeButtons) do
		btn:Click()
		T.eq(#Called("Wipe"), i - 1)
		T.eq(btn.label:GetText(), "Sure?")
		btn:Click()
		T.eq(Called("Wipe")[i][2], wipes[i])
	end
	M.wipeButtons[4]:Click()
	WoW.Advance(4, 1)
	T.eq(M.wipeButtons[4].label:GetText(), "Wipe all data")
	M.wipeButtons[4]:Click()
	T.eq(#Called("Wipe"), 4)
	WoW.Advance(4, 1)
end)

T.test("Profiles: create, copy, delete, reset", function()
	M.Show("profiles")
	local first = ns.db:GetCurrentProfile()
	ns.Set("service.priceSummon", 70000)
	M.profileName:SetText("Cheap")
	M.profileCreate:Click()
	T.eq(ns.db:GetCurrentProfile(), "Cheap")
	T.eq(ns.Get("service.priceSummon"), 50000)
	T.eq(M.win.footRight:GetText(), "Profile: Cheap")
	T.ok(M.IsShown())
	local copy, delete, reset = M.profileButtons[1], M.profileButtons[2], M.profileButtons[3]
	copy:Click()                       -- nothing picked: nothing happens
	T.eq(ns.Get("service.priceSummon"), 50000)
	ns.Set("service.priceSummon", 10000)
	reset:Click()
	T.eq(ns.Get("service.priceSummon"), 10000)
	reset:Click()
	T.eq(ns.Get("service.priceSummon"), 50000)
	ns.db:SetProfile(first)
	T.eq(ns.Get("service.priceSummon"), 70000)
	T.eq(M.byPath["service.priceSummon"]:GetText(), "7g")
	ns.Set("service.priceSummon", 50000)
	WoW.Advance(4, 1)
end)

T.test("Toggle, tab names and position", function()
	M.Toggle()
	T.no(M.IsShown())
	M.Toggle("SYNC")
	T.ok(M.IsShown())
	T.eq(M.Current(), "Sync")
	M.Toggle("customers")
	T.ok(M.IsShown())
	T.eq(M.Current(), "Customers")
	M.Toggle("customers")
	T.no(M.IsShown())
	M.Show("no such tab")
	T.eq(M.Current(), "Customers")
	T.eq(ns.Get("optionsTab"), "Customers")
	ns.db.profile.optionsPos = { "TOPLEFT", "TOPLEFT", 5, -5 }
	ns.ResetPositions()
	T.eq(ns.db.profile.optionsPos, nil)
	M.Hide()
	T.no(M.IsShown())
end)

T.test("works without the logic modules", function()
	for _, name in ipairs({ "Customers", "Payments", "Quests", "Sync", "Ads", "Summon", "Requests" }) do ns.modules[name] = nil end
	M.Show("General")
	for _, key in ipairs(M.strip.order) do
		M.strip.buttons[key]:Click()
		T.eq(M.Current(), key)
	end
	T.eq(M.historyList.count, 0)
	T.eq(M.blackList.count, 0)
	local printed = #WoW.printed
	M.wipeButtons[1]:Click(); M.wipeButtons[1]:Click()
	T.eq(#WoW.printed, printed + 1)
	for name, m in pairs(fakes) do ns.modules[name] = m end
end)
