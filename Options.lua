-- Bag Lady - settings in its own popup window (not Blizzard's Options), with
-- tabs for General, Service, Requests, Messages, Advertising, Quest tracking,
-- Sync, Customers and Profiles. Open it with the gear button, a right-click on
-- the minimap icon or /bl options.
local _, ns = ...
local UI = ns.UI
local M = ns.Module("Options")

local format, floor, max = string.format, math.floor, math.max

local WIN_W, WIN_H = 880, 660
local LABEL_W, COL_W, ROW, TOGGLE_ROW = 230, 276, 34, 24
local INNER_W = WIN_W - 4 - UI.PAD * 2 - UI.CARD_PAD * 2
local TAB_Y = -UI.HEADER - 8
local CONTENT_TOP = TAB_Y - 26 - 8
local PAGES = {
	{ "General", "General" }, { "Service", "Service" }, { "Requests", "Requests" }, { "Messages", "Messages" },
	{ "Advertising", "Advertising" }, { "Quests", "Quest tracking" }, { "Sync", "Sync" }, { "Customers", "Customers" },
	{ "Profiles", "Profiles" },
}

local win, strip, current
local pages, controls, paths, byPath = {}, {}, {}, {}
M.paths = paths      -- every profile path a control reads or writes
M.byPath = byPath    -- path -> its control
-- Profile values without a control: they are window state, not settings.
M.hidden = {
	optionsTab = "the settings tab shown last (set by clicking a tab)",
	filter = "the customer window's tab (set by clicking it)",
}

-- ns.modules[module][fn](...) when that module is loaded; nil otherwise.
local function Call(module, fn, ...)
	local m = ns.modules[module]
	if m and type(m[fn]) == "function" then return m[fn](...) end
end

local function Has(module, fn)
	local m = ns.modules[module]
	return m ~= nil and type(m[fn]) == "function"
end

local function Get(path) paths[path] = true; return function() return ns.Get(path) end end
local function Put(path) paths[path] = true; return function(v) ns.Set(path, v) end end
local function Track(c) controls[#controls + 1] = c; return c end
local function Same(v) return v end

function M.Refresh()
	if not (win and win:IsShown()) then return end
	for _, c in ipairs(controls) do c:Refresh() end
	local page = pages[current]
	if page then for _, fn in ipairs(page.dynamic) do fn() end end
	win.footRight:SetText("Profile: " .. ns.db:GetCurrentProfile())
end
ns.RefreshOptions = M.Refresh

--==========================================================================
--  PAGE AND ROW HELPERS
--==========================================================================

-- A scrollable page inside the window; sections are cards stacked down it.
local function NewPage(name, subtitle)
	local scroll = CreateFrame("ScrollFrame", nil, win)
	scroll:SetPoint("TOPLEFT", 0, CONTENT_TOP)
	scroll:SetPoint("BOTTOMRIGHT", 0, UI.FOOTER + 6)
	local content = CreateFrame("Frame", nil, scroll)
	content:SetSize(WIN_W - 4, 10)
	scroll:SetScrollChild(content)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local maxY = max(0, content:GetHeight() - self:GetHeight())
		self:SetVerticalScroll(math.min(maxY, max(0, self:GetVerticalScroll() - delta * 40)))
	end)
	scroll:Hide()
	UI.FieldLabel(content, subtitle, UI.PAD + 2, -2)

	local page = { name = name, scroll = scroll, content = content, last = -22, dynamic = {} }
	function page:Section(title, note)
		local card = UI.Card(content, title, self.last, 40)
		card.y = -UI.CARD_TITLE
		if note then card.note:SetText(note) end
		self.last = card
		return card
	end
	-- fn re-reads things that are not settings (lists, status lines) while the page shows.
	function page:Dynamic(fn) self.dynamic[#self.dynamic + 1] = fn end
	function page:Done()
		local h = 22
		for _, card in ipairs({ content:GetChildren() }) do
			if card.y then card:SetHeight(-card.y + UI.CARD_PAD); h = h + card:GetHeight() + UI.CARD_GAP end
		end
		content:SetHeight(h + 16)
	end
	pages[name] = page
	return page
end

-- Rows inside a card: label on the left, control at LABEL_W.
local function Row(card, label, control, height, dy)
	UI.FieldLabel(card, label, UI.CARD_PAD, card.y - 6, 12, "fg")
	control:SetPoint("TOPLEFT", UI.CARD_PAD + LABEL_W, card.y - (dy or 0))
	card.y = card.y - (height or ROW)
	return Track(control)
end

local function TextRow(card, label, path, width)
	local box = UI.Field(card, width or 260, 26, function(b, text) ns.Set(path, text); b:Refresh() end, Get(path))
	byPath[path] = box
	return Row(card, label, box)
end

-- Gold as text ("5g", "2g 50s") in the box, copper in the settings.
local function MoneyRow(card, label, path)
	paths[path] = true
	local box = UI.Field(card, 120, 26, function(b, text)
		local copper = ns.ParseMoney(text)
		if copper then ns.Set(path, copper) end
		b:Refresh()
	end, function() return ns.Money(ns.Get(path)) end)
	byPath[path] = box
	return Row(card, label, box)
end

local function ChoiceRow(card, label, path, list, width)
	byPath[path] = UI.Dropdown(card, width or 240, 26, list, Get(path), Put(path))
	return Row(card, label, byPath[path])
end

-- o = { min, max, step, format, live, toUI, fromUI }: toUI/fromUI convert
-- between the stored value and the one on the slider (percent, minutes).
local function SliderRow(card, label, path, o)
	paths[path] = true
	local toUI, fromUI = o.toUI or Same, o.fromUI or Same
	local s = UI.Slider(card, o.width or 340, {
		min = o.min, max = o.max, step = o.step, format = o.format, live = o.live, boxWidth = o.boxWidth or 70,
		get = function() return toUI(ns.Get(path) or o.min) end,
		set = function(v) ns.Set(path, fromUI(v)) end,
	})
	byPath[path] = s
	return Row(card, label, s, nil, 2)
end

local function Percent(v) return floor(v * 100 + 0.5) end
local function FromPercent(v) return v / 100 end
local function PercentText(v) return v .. "%" end

-- Toggles in columns: items = { { text, path } or { text, get, set, path }, ... }.
local function Toggles(card, items, cols)
	cols = cols or 1
	for i, it in ipairs(items) do
		local get, set = it[2], it[3]
		if type(get) == "string" then get, set = Get(it[2]), Put(it[2]) elseif it[4] then paths[it[4]] = true end
		local t = Track(UI.Toggle(card, it[1], get, set, cols == 1 and INNER_W or COL_W - 10))
		local col, line = (i - 1) % cols, floor((i - 1) / cols)
		t:SetPoint("TOPLEFT", UI.CARD_PAD + col * COL_W, card.y - line * TOGGLE_ROW)
		byPath[it[4] or it[2]] = t
	end
	card.y = card.y - math.ceil(#items / cols) * TOGGLE_ROW - 4
end

-- Muted text across the card; lines = how many it may wrap to.
local function Note(card, text, lines)
	local fs = UI.FieldLabel(card, text, UI.CARD_PAD, card.y - 2)
	fs:SetWidth(INNER_W)
	fs:SetWordWrap((lines or 1) > 1)
	fs:SetJustifyV("TOP")
	card.y = card.y - 6 - 14 * (lines or 1)
	return fs
end

local function Buttons(card, specs, width)
	local out = { UI.ButtonRow(card, UI.CARD_PAD, card.y, width or 440, 24, specs) }
	card.y = card.y - 32
	return out
end

-- A non-secure scroll list filling the card's width.
local function CardList(card, rows, rowHeight, build, emptyText)
	local h = rows * (rowHeight + 1) - 1
	local list = UI.ScrollList(card, rowHeight, { build = build, gap = 1, highlight = true })
	list:SetPoint("TOPLEFT", UI.CARD_PAD, card.y)
	list:SetSize(INNER_W, h)
	list:SetEmptyText(emptyText)
	card.y = card.y - h - 8
	return list
end

local function Cell(row, x, width, colorKey)
	local fs = UI.Text(row, 11, colorKey or "fg", false, "LEFT")
	fs:SetPoint("LEFT", x, 0)
	fs:SetWidth(width)
	fs:SetWordWrap(false)
	return fs
end

local function When(t)
	if not t or t == 0 then return "-" end
	return date("%Y-%m-%d %H:%M", t)
end

local function Ago(t)
	if not t or t == 0 then return "never" end
	return ns.FormatTime(max(0, ns.Now() - t)) .. " ago"
end

--==========================================================================
--  GENERAL
--==========================================================================

local function BuildGeneral()
	local p = NewPage("General", "Settings save to the current profile. Text fields apply on Enter or when you click away.")
	local c = p:Section("Customer window")
	SliderRow(c, "Scale", "scale", { min = 50, max = 200, step = 5, live = false, format = PercentText, toUI = Percent, fromUI = FromPercent })
	SliderRow(c, "Opacity", "opacity", { min = 30, max = 100, step = 1, format = PercentText, toUI = Percent, fromUI = FromPercent })
	SliderRow(c, "Visible customer rows", "rows", { min = 4, max = 25, step = 1 })
	Toggles(c, {
		{ "Lock position (Shift + drag still moves it)", "locked" },
		{ "Compact mode: no summary, rows and buttons only", "compact" },
		{ "Esc closes the window", "escClose" },
		{ "Open on login", "openOnLogin" },
	}, 2)
	Buttons(c, {
		{ "Customer window", function() Call("MainWindow", "Toggle") end },
		{ "Reset positions", function() ns.ResetPositions() end, false, "Put the customer window and this window back in the middle of the screen." },
	}, 360)
	Note(c, "The scale applies when you let go of the slider. In combat the customer window can't be resized, opened or closed.")

	c = p:Section("Settings window")
	SliderRow(c, "Scale", "optionsScale", { min = 50, max = 200, step = 5, live = false, format = PercentText, toUI = Percent, fromUI = FromPercent })

	c = p:Section("Minimap and sounds")
	Toggles(c, {
		{ "Minimap button", function() return not ns.Get("minimap.hide") end, function(v) ns.Set("minimap.hide", not v) end, "minimap.hide" },
		{ "Click sounds", "clickSound" },
		{ "Alert sounds (new request, ad due, payment, no shards)", "sounds" },
		{ "Message in chat on login", "loginMessage" },
	}, 2)
	p:Done()
end

--==========================================================================
--  SERVICE
--==========================================================================

local PRICE_MODES = { { "SUMMON", "Per summon" }, { "CHAIN", "Once for the whole chain" }, { "TIP", "Tips only (no price)" } }
local FACTIONS = { { "MINE", "Only my faction" }, { "ANY", "Both factions" } }

local function StationChoices()
	local list = { { 0, "Auto (the zone you are in)" }, { -1, "Start - " .. ns.Data.Station(0, ns.Faction()).zone } }
	for n = 1, ns.Data.STATIONS do
		list[#list + 1] = { n, format("%d - %s", n, ns.Data.Station(n, ns.Faction()).zone) }
	end
	return list
end

local function BuildService()
	local p = NewPage("Service", "What you offer: the stop you serve, your prices and who you take.")
	local c = p:Section("Your station")
	ChoiceRow(c, "Stop you serve", "service.station", StationChoices, 280)
	local now = Note(c, "")
	p:Dynamic(function()
		local station = ns.MyStation()
		local info = station and ns.Data.Station(station, ns.Faction())
		now:SetText(info and format("Right now: %s - %s, %s. Customers click the %s.", ns.Data.StopLabel(station):lower(), info.zone, info.place, info.objectText)
			or "Right now: none - you are not in a chain zone. Pick a fixed stop or travel to one.")
	end)

	c = p:Section("Prices")
	ChoiceRow(c, "Charge", "service.priceMode", PRICE_MODES)
	MoneyRow(c, "Price per summon", "service.priceSummon")
	MoneyRow(c, "Price for the whole chain", "service.priceChain")
	Toggles(c, { { "Warn before summoning someone who still owes", "service.unpaidWarning" } })
	Note(c, "Type gold as 5g, 2g 50s or just 5. Payments are read from the trade window; {price} and {chain} in messages follow these.")

	c = p:Section("Customers")
	ChoiceRow(c, "Accept", "service.faction", FACTIONS)
	SliderRow(c, "Drop a customer after", "service.expiry", { min = 0, max = 1440, step = 5,
		format = function(v) return v == 0 and "never" or (v .. " min") end })
	Note(c, "Minutes without any activity. People in your group are never dropped. Cross-faction customers need a warlock of their faction.")

	c = p:Section("Soul shards")
	SliderRow(c, "Warn at or below", "service.lowShards", { min = 0, max = 10, step = 1,
		format = function(v) return v == 0 and "off" or (v .. (v == 1 and " shard" or " shards")) end })
	Note(c, "The shard count in the customer window turns yellow at this many, and a chat line says so once. Running out is always announced.")

	c = p:Section("Group")
	Toggles(c, { { "Convert to a raid when the party is full", "service.autoRaid" } })
	TextRow(c, "Portal clickers", "service.clickers", 420)
	Note(c, "Helper names, comma separated: they are invited when they ask but never become customers. Your sync characters count too.")
	p:Done()
end

--==========================================================================
--  REQUESTS
--==========================================================================

local LISTEN = { { "WHISPER", "Whisper" }, { "PARTY", "Party" }, { "RAID", "Raid" }, { "SAY", "Say" }, { "YELL", "Yell" },
	{ "GUILD", "Guild" }, { "CHANNEL", "Channels (General, Trade, ...)" } }
local BLACKLIST_MODES = { { "IGNORE", "Stay silent" }, { "REPLY", "Send the blacklist message" } }

local function BuildRequests()
	local p = NewPage("Requests", "How a chat line becomes a customer: keywords, where to listen and what happens next.")
	local c = p:Section("Keywords")
	Toggles(c, { { "Listen for summon requests", "requests.enabled" } })
	TextRow(c, "Keywords (comma separated)", "requests.keywords", 420)
	Toggles(c, {
		{ "Whole message must be the keyword", "requests.exact" },
		{ "Read the stop number (\"bag 3\", \"3\")", "requests.stepNumbers" },
	}, 2)
	Note(c, "Without \"whole message\" a keyword counts anywhere in the line, as a whole word: \"bag\" matches \"a bag please\", not \"garbage\". The list can't be empty.")

	c = p:Section("Listen in")
	local listen = {}
	for _, ch in ipairs(LISTEN) do listen[#listen + 1] = { ch[2], "requests.listen." .. ch[1] } end
	Toggles(c, listen, 3)

	c = p:Section("Adding without a request")
	Toggles(c, {
		{ "List group members automatically", "requests.autoAddGroup" },
		{ "\"Add as customer\" in right-click menus", "requests.unitMenu" },
	}, 2)
	Note(c, "Everyone who joins your party or raid is listed a few seconds later, at the stop you serve. Players running Bag Lady (your warlocks and helpers) are left out, and so are the portal clickers from the Service tab.", 2)
	Note(c, "By hand: the Add button in the customer window, /bl add <name>, /bl add (your target) or /bl addgroup.")

	c = p:Section("Answering")
	Toggles(c, {
		{ "Invite on request", "requests.autoInvite" },
		{ "Whisper the auto-reply on request", "requests.autoReply" },
	}, 2)
	SliderRow(c, "Seconds between replies to one person", "requests.replyCooldown", { min = 5, max = 3600, step = 5,
		format = function(v) return v .. " s" end })
	ChoiceRow(c, "Blacklisted senders", "requests.blacklist", BLACKLIST_MODES)
	Note(c, "Automatic whispers only go to people who whispered you first. A request in say, yell, group or guild chat is listed and invited without one.", 2)
	Note(c, "One sender gets at most 5 automatic whispers an hour. The texts are on the Messages tab; the blacklist is on the Customers tab.")
	p:Done()
end

--==========================================================================
--  MESSAGES
--==========================================================================

local TOKENS = {
	{ "{name}", "customer's first name" }, { "{fullname}", "customer's full name" }, { "{me}", "your first name" },
	{ "{station}", "your stop number" }, { "{zone}", "your stop's zone" }, { "{place}", "the spot there" },
	{ "{object}", "what to click there" }, { "{instructions}", "how to find it" }, { "{next}", "zone of the next stop" },
	{ "{price}", "price per summon" }, { "{chain}", "price for the chain" }, { "{keyword}", "first request keyword" },
	{ "{queue}", "customers waiting" }, { "{step}", "stop the customer needs" }, { "{stepzone}", "that stop's zone" },
	{ "{pos}", "place in the queue" }, { "{paid}", "paid so far" }, { "{owed}", "still owed" },
}
local WHISPER_TEMPLATES = {
	{ "messages.reply", "Auto-reply", "whispered back when someone asks" },
	{ "messages.invite", "Invite", "after the invite was sent" },
	{ "messages.queue", "Queue position", "from the row menu" },
	{ "messages.incoming", "Summon incoming", "when your Ritual starts" },
	{ "messages.step", "What to click", "after they arrive, and on Shift + click" },
	{ "messages.unpaid", "Payment reminder", "from the row menu" },
	{ "messages.thanks", "Thanks", "after a payment" },
	{ "messages.finished", "Finished", "after the last stop" },
	{ "messages.blacklisted", "Blacklisted", "reply to a blacklisted sender, if enabled on the Requests tab" },
}
local GROUP_TEMPLATES = {
	{ "messages.clickers", "Portal clicks", "to the party or raid when your Ritual starts" },
}

-- A made-up customer so the previews show every token filled in.
local function Sample()
	local price = ns.Get("service.priceSummon") or 0
	return {
		key = "sample customer", name = "Sample Customer", faction = ns.Faction(), class = "MAGE",
		station = ns.MyStation() or 2, status = "waiting", done = {}, paid = price, charged = price * 2, owed = price,
	}
end

-- The template as it would be sent.
local function Expand(text)
	local sample = Sample()
	return ns.Format(text, ns.Tokens(sample, { pos = 1, paid = ns.Money(sample.paid), owed = ns.Money(sample.owed) }))
end
M.Expand = Expand

-- One template: label, wrapping edit box with a byte counter, live preview.
local function Template(card, path, label, hint)
	local T = UI.Theme()
	local head = UI.FieldLabel(card, label, UI.CARD_PAD, card.y - 2, 12, "fg")
	if hint then
		local sub = UI.Text(card, 11, "muted", false, "LEFT")
		sub:SetPoint("LEFT", head, "RIGHT", 8, 0)
		sub:SetText(hint)
	end
	card.y = card.y - 20
	local preview = UI.Text(card, 11, nil, false, "LEFT")
	local function Show(text)
		local out = Expand(text)
		local long = #out > ns.CHAT_LIMIT
		if ns.Trim(out) == "" then
			preview:SetText("Empty: nothing is sent.")
		else
			-- An ad that doesn't fit is skipped; other messages are cut.
			local ad = path:find("^messages%.ads%.") ~= nil
			preview:SetText((long and (ad and "Too long, will not be sent: " or "Too long, will be cut: ") or "Preview: ") .. out)
		end
		UI.SetRGB(preview, long and UI.BAD or UI.Theme().muted)
	end
	local field = UI.MultiLineField(card, INNER_W, 52, function(f, text)
		ns.Set(path, text)
		f:Refresh()
	end, Get(path), { counter = true, count = function(text) return #Expand(text) end, onChange = Show })
	field:SetPoint("TOPLEFT", UI.CARD_PAD, card.y)
	card.y = card.y - 56
	preview:SetPoint("TOPLEFT", UI.CARD_PAD + 2, card.y)
	preview:SetWidth(INNER_W - 4)
	preview:SetHeight(26)
	preview:SetWordWrap(true)
	preview:SetJustifyV("TOP")
	UI.SetRGB(preview, T.muted)
	card.y = card.y - 34
	field.preview, field.path = preview, path
	M.templates[path] = field
	Track({ Refresh = function()
		field:Refresh()
		Show(field:GetText())
	end })
	return field
end

local function BuildMessages()
	M.templates = {}
	local p = NewPage("Messages", "Every text the addon sends. Enter saves, Esc reverts. An empty text sends nothing.")
	local c = p:Section("Tokens", "replaced when the message is sent")
	local cols = 3
	for i, t in ipairs(TOKENS) do
		local col, line = (i - 1) % cols, floor((i - 1) / cols)
		local fs = UI.FieldLabel(c, UI.Hex(UI.Theme().accent) .. t[1] .. "|r  " .. t[2], UI.CARD_PAD + col * COL_W, c.y - 2 - line * 16)
		fs:SetWidth(COL_W - 8)
		fs:SetWordWrap(false)
	end
	c.y = c.y - math.ceil(#TOKENS / cols) * 16 - 6
	Note(c, "The counter shows the bytes of the preview (sample customer); a chat line holds " .. ns.CHAT_LIMIT .. ". Longer whispers are cut; a longer ad is not sent at all.", 2)

	c = p:Section("Whispers to customers")
	for _, t in ipairs(WHISPER_TEMPLATES) do Template(c, t[1], t[2], t[3]) end

	c = p:Section("Group")
	for _, t in ipairs(GROUP_TEMPLATES) do Template(c, t[1], t[2], t[3]) end

	for _, set in ipairs({ "A", "B" }) do
		c = p:Section("Advertising - set " .. set, "one variant is picked at random; empty slots are skipped")
		for i = 1, 3 do Template(c, format("messages.ads.%s.%d", set, i), "Variant " .. i) end
	end
	p:Done()
end

--==========================================================================
--  ADVERTISING
--==========================================================================

local AD_CHANNELS = {
	{ key = "GENERAL", label = "General", named = true }, { key = "TRADE", label = "Trade", named = true },
	{ key = "LFG", label = "LookingForGroup", named = true }, { key = "CUSTOM", label = "Custom channel", named = true },
	{ key = "SAY", label = "Say" }, { key = "YELL", label = "Yell" }, { key = "GUILD", label = "Guild" },
}
local AD_SETS = { { "A", "Set A" }, { "B", "Set B" } }

-- What would be sent next in a channel: text, fits, bytes.
local function AdPreview(key)
	if Has("Ads", "Preview") then return Call("Ads", "Preview", key) end
	local set = ns.Get("messages.ads." .. (ns.Get("ads.channels." .. key .. ".set") or "A")) or {}
	for i = 1, #set do
		if ns.Trim(set[i]) ~= "" then
			local text = ns.Format(set[i], ns.Tokens())
			local ok, bytes = ns.FitsChat(text)
			return text, ok, bytes
		end
	end
	return "", false, 0
end

local function BuildAdvertising()
	local p = NewPage("Advertising", "Timers remind you; every advertising message is sent by your click on Advertise (or /bl ads).")
	local c = p:Section("Reminders")
	Toggles(c, {
		{ "Run the advertising timers", "ads.enabled" },
		{ "Light up the Advertise button when a message is due", "ads.glow" },
		{ "Play a sound when a message becomes due", "ads.sound" },
	})
	Note(c, "Public channels (General, Trade, custom channels, Say and Yell outdoors) only accept messages from a click or key press - that is a game rule, so nothing here can post on its own.", 2)
	Note(c, "Blizzard's addon policy forbids advertising spam: keep intervals long, use the channels meant for services and follow your realm's rules.", 2)

	for _, ch in ipairs(AD_CHANNELS) do
		local base = "ads.channels." .. ch.key .. "."
		c = p:Section(ch.label)
		Toggles(c, { { "Advertise in " .. ch.label, base .. "enabled" } })
		SliderRow(c, "Every", base .. "interval", { min = 0.5, max = 120, step = 0.5,
			toUI = function(v) return v / 60 end, fromUI = function(v) return v * 60 end,
			format = function(v) return v .. " min" end })
		ChoiceRow(c, "Messages", base .. "set", AD_SETS, 140)
		if ch.named then
			TextRow(c, ch.key == "CUSTOM" and "Custom channel name" or "Channel name", base .. "name", 240)
		end
		local line = Note(c, "", 2)
		local key, named = ch.key, ch.named
		p:Dynamic(function()
			local text, ok, bytes = AdPreview(key)
			local name = named and ns.Trim(ns.Get(base .. "name")) or nil
			local prefix = ""
			if named and name == "" then
				prefix = UI.Hex(UI.WARN) .. "No channel name set. |r"
			elseif named and not ns.ChannelId(name) then
				prefix = UI.Hex(UI.WARN) .. "You have not joined \"" .. name .. "\". |r"
			end
			if not text or ns.Trim(text) == "" then
				line:SetText(prefix .. "No message: every variant of this set is empty.")
			else
				local over = ok == false and (bytes or #text) > ns.CHAT_LIMIT
				line:SetText(prefix .. (over and UI.Hex(UI.BAD) .. "Too long, will not be sent: |r" or "Next: ") .. text)
			end
		end)
	end
	p:Done()
end

--==========================================================================
--  QUEST TRACKING
--==========================================================================

local SOURCES = {
	{ "unitQuest", "Quest log of group members", "Asks the game whether a group member holds a chain quest. The most reliable automatic source." },
	{ "naowh", "NaowhForever Discovery", "Reads the quest progress customers share through NaowhForever's \"Share Quest Progress\"." },
	{ "questie", "Questie", "Reads the quest logs Questie users in your group broadcast." },
	{ "attune", "Attune survey", "Silently asks a customer's Attune which chain steps they completed." },
	{ "whisper", "Stop numbers in chat", "\"bag 3\" or a plain \"3\" from a customer sets the stop they ask for." },
	{ "summonAdvance", "Advance on summon", "A finished Ritual at your stop marks that stop delivered and moves the customer on." },
}
local STATE_COLOR = { ok = "GOOD", off = "WARN" }

local function BuildQuests()
	local p = NewPage("Quests", "How the addon learns which stop a customer needs. Stronger sources win: by hand > summon > quest log > addons > chat.")
	local c = p:Section("Sources")
	local notes = {}
	for _, s in ipairs(SOURCES) do
		Toggles(c, { { s[2], "quests." .. s[1] } })
		c.y = c.y + 6
		notes[s[1]] = Note(c, s[3])
		c.y = c.y - 4
	end
	p:Dynamic(function()
		local available = {}
		for _, src in ipairs(Call("Quests", "Sources") or {}) do available[src.key] = src.available end
		for _, s in ipairs(SOURCES) do
			notes[s[1]]:SetText(s[3] .. (available[s[1]] == false and UI.Hex(UI.WARN) .. "  Not available right now.|r" or ""))
		end
	end)
	SliderRow(c, "Seconds between group scans", "quests.interval", { min = 2, max = 120, step = 1, format = function(v) return v .. " s" end })
	Note(c, "The squares on a customer's row always work: click one to set the stop by hand.")

	c = p:Section("Helper addons")
	local lines = {}
	for i = 1, 6 do lines[i] = Note(c, "") end
	Note(c, "RestedXP has no Sleeping Bag guide on Forever, so there is nothing to read from it.")
	p:Dynamic(function()
		local status = Call("Quests", "AddonStatus")
		for i = 1, #lines do
			local s = status and status[i]
			if s then
				local color = UI[STATE_COLOR[s.state] or ""] or UI.Theme().muted
				lines[i]:SetText(format("%s%s|r  %s%s|r", UI.Hex(UI.Theme().fg), tostring(s.name), UI.Hex(color), tostring(s.text or s.state or "")))
			else
				lines[i]:SetText(i == 1 and not status and "Quest tracking is not loaded." or "")
			end
		end
	end)
	p:Done()
end

--==========================================================================
--  SYNC
--==========================================================================

local function PeerNames() return ns.SplitList(ns.Get("sync.peers")) end

local function AddPeer(name)
	name = ns.Trim(name)
	if name == "" then return false end
	if Has("Sync", "AddPeer") then Call("Sync", "AddPeer", name) return true end
	local list, key = PeerNames(), ns.NameKey(name)
	for _, n in ipairs(list) do if ns.NameKey(n) == key then return false end end
	list[#list + 1] = ns.DisplayName(name)
	return ns.Set("sync.peers", table.concat(list, ", "))
end

local function RemovePeer(name)
	if Has("Sync", "RemovePeer") then Call("Sync", "RemovePeer", name) return true end
	local keep, key = {}, ns.NameKey(name)
	for _, n in ipairs(PeerNames()) do if ns.NameKey(n) ~= key then keep[#keep + 1] = n end end
	return ns.Set("sync.peers", table.concat(keep, ", "))
end

local function PeerList()
	local peers = Call("Sync", "Peers")
	if peers then return peers end
	peers = {}
	for _, n in ipairs(PeerNames()) do peers[#peers + 1] = { key = ns.NameKey(n), name = n, trusted = true } end
	return peers
end

local function BuildSync()
	local p = NewPage("Sync", "Share customers, payments, the blacklist and your stops between your own warlocks.")
	local c = p:Section("Sync")
	Toggles(c, {
		{ "Sync with my other warlocks", "sync.enabled" },
		{ "Share which stop each warlock is at", "sync.presence" },
	}, 2)
	TextRow(c, "Pass phrase (optional)", "sync.key", 260)
	Note(c, "The characters listed below are trusted by name, which the game itself vouches for - that is the safe way. A pass phrase also trusts any character that proves it, without listing; the phrase is never sent, only a short fingerprint tied to the sender's name and the time (good for 5 minutes).", 3)
	Note(c, "That fingerprint is not real encryption: someone who sees a hello (anyone in your group running an addon) can try phrases until one fits, so a short phrase can be guessed. Use a long one, or leave it empty. Everyone else is ignored.", 3)
	local syncBtn = Buttons(c, {
		{ "Sync now", function() if Has("Sync", "SyncNow") then Call("Sync", "SyncNow"); ns.Print("syncing with your other warlocks.") else ns.Print("Sync is not available.") end end,
			true, "Says hello to every listed character and exchanges everything with the ones that answer." },
	}, 160)[1]
	local last = UI.Text(c, 11, "muted", false, "LEFT")
	last:SetPoint("LEFT", syncBtn, "RIGHT", 12, 0)
	p:Dynamic(function() last:SetText("Last full sync: " .. Ago(Call("Sync", "LastSync"))) end)

	c = p:Section("Your other warlocks", "trusted characters")
	TextRow(c, "Characters (comma separated)", "sync.peers", 440)
	local newName = UI.Field(c, 260, 26, function() end)
	Row(c, "Add a character", newName)
	local function Add()
		if AddPeer(newName:GetText()) then newName:SetText("") end
		M.Refresh()
	end
	newName:SetScript("OnEnterPressed", function(self) Add(); self:ClearFocus() end)
	local add = UI.Button(c, "Add", 80, 26, Add, true, "First name and surname, as shown in the game.")
	add:SetPoint("LEFT", newName, "RIGHT", 8, 0)
	M.peerName, M.peerAdd = newName, add

	local list = CardList(c, 6, 24, function(row)
		row.name = Cell(row, 6, 190)
		row.where = Cell(row, 200, 190, "muted")
		row.seen = Cell(row, 394, 150, "muted")
		row.sync = Cell(row, 548, 160, "muted")
		row.remove = UI.Button(row, "Remove", 70, 20, function() RemovePeer(row.item.name); M.Refresh() end)
		row.remove:SetPoint("RIGHT", -4, 0)
	end, "No characters listed.")
	M.peerList = list
	p:Dynamic(function()
		list:Update(PeerList(), function(row, peer)
			local T = UI.Theme()
			row.name:SetText((peer.name or peer.key or "?") .. (peer.trusted == false and "  (not trusted)" or ""))
			local where = peer.station and ns.Data.Station(peer.station, ns.Faction())
			row.where:SetText(where and format("stop %d - %s", peer.station, where.zone) or peer.zone or "-")
			row.seen:SetText(peer.online and "online" .. (peer.shards and format(", %d shards", peer.shards) or "")
				or peer.seen and ("seen " .. Ago(peer.seen)) or "not seen yet")
			UI.SetRGB(row.seen, peer.online and UI.GOOD or T.muted)
			row.sync:SetText("synced " .. Ago(peer.lastSync))
		end)
	end)
	Note(c, "List the same characters on every warlock. Sync travels by addon whisper, or through the raid when you share one.")
	p:Done()
end

--==========================================================================
--  CUSTOMERS
--==========================================================================

local function DoneCount(done)
	if type(done) == "number" then return done end
	local n = 0
	if type(done) == "table" then for _ in pairs(done) do n = n + 1 end end
	return n
end

local function Wipe(what, label)
	return function(btn)
		UI.Arm(btn, "Sure?", label, function()
			if Has("Customers", "Wipe") then
				Call("Customers", "Wipe", what)
				ns.Print(label .. ": done.")
			else
				ns.Print("The customer list is not available.")
			end
			M.Refresh()
		end)
	end
end

local function BuildCustomers()
	local p = NewPage("Customers", "Customer data is shared by all your characters and profiles on this account.")
	local c = p:Section("Earnings")
	local session, lifetime = Note(c, ""), Note(c, "")
	p:Dynamic(function()
		local s = Call("Payments", "Session") or ns.db.char.session or {}
		local l = Call("Payments", "Lifetime") or ns.db.global.earnings or {}
		session:SetText(format("This session: %s  from %d payments, %d summons, %d customers (started %s)", ns.MoneyColored(s.earned or 0),
			s.payments or 0, s.summons or 0, s.customers or 0, Ago(s.started)))
		lifetime:SetText(format("Lifetime: %s  from %d payments, %d summons, %d customers", ns.MoneyColored(l.total or 0),
			l.payments or 0, l.summons or 0, l.customers or 0))
	end)
	Buttons(c, {
		{ "Reset session", function(btn)
			UI.Arm(btn, "Sure?", "Reset session", function()
				if Has("Payments", "ResetSession") then Call("Payments", "ResetSession") else ns.Print("Payments are not available.") end
				M.Refresh()
			end)
		end, false, "Start the session earnings at zero again (click twice). Lifetime totals stay." },
	}, 160)

	c = p:Section("Keeping data")
	SliderRow(c, "History entries kept", "customers.historyLimit", { min = 0, max = 5000, step = 50 })
	SliderRow(c, "Finished customers stay listed", "customers.keepFinished", { min = 0, max = 240, step = 1,
		format = function(v) return v .. " min" end })
	Note(c, "How long a waiting customer is kept without activity is on the Service tab.")

	c = p:Section("Blacklist", "never invited, never answered")
	local blName = UI.Field(c, 220, 26, function() end)
	Row(c, "Name", blName)
	local blReason = UI.Field(c, 300, 26, function() end)
	Row(c, "Reason (optional)", blReason)
	local function AddBlack()
		local name = ns.Trim(blName:GetText())
		if name == "" then return end
		if not Has("Customers", "Blacklist") then return ns.Print("The customer list is not available.") end
		Call("Customers", "Blacklist", name, ns.Trim(blReason:GetText()))
		blName:SetText("")
		blReason:SetText("")
		M.Refresh()
	end
	local addBlack = UI.Button(c, "Blacklist", 90, 26, AddBlack, true, "Also removes them from the customer list.")
	addBlack:SetPoint("LEFT", blReason, "RIGHT", 8, 0)
	M.blackName, M.blackReason, M.blackAdd = blName, blReason, addBlack
	local black = CardList(c, 5, 24, function(row)
		row.name = Cell(row, 6, 200)
		row.reason = Cell(row, 210, 330, "muted")
		row.at = Cell(row, 544, 180, "muted")
		row.remove = UI.Button(row, "Remove", 70, 20, function()
			Call("Customers", "Unblacklist", row.item.name or row.item.key)
			M.Refresh()
		end)
		row.remove:SetPoint("RIGHT", -4, 0)
	end, "Nobody is blacklisted.")
	M.blackList = black
	p:Dynamic(function()
		black:Update(Call("Customers", "BlacklistList") or {}, function(row, rec)
			row.name:SetText(rec.name or rec.key or "?")
			row.reason:SetText(rec.reason or "")
			row.at:SetText(When(rec.at) .. (rec.by and rec.by ~= "" and ("  by " .. ns.FirstName(rec.by)) or ""))
		end)
	end)

	c = p:Section("History", "customers removed from the list, newest first")
	local search = UI.Field(c, 260, 26, function() end)
	Row(c, "Search by name", search)
	local history = CardList(c, 8, 22, function(row)
		row.name = Cell(row, 6, 200)
		row.at = Cell(row, 210, 130, "muted")
		row.paid = Cell(row, 344, 130)
		row.done = Cell(row, 478, 120, "muted")
		row.reason = Cell(row, 602, 200, "muted")
	end, "Nothing here.")
	local function FillHistory()
		local text = ns.Trim(search:GetText())
		history:Update(Call("Customers", "History", text ~= "" and text or nil) or {}, function(row, h)
			row.name:SetText(h.name or h.key or "?")
			UI.SetRGB(row.name, ns.ClassColor(h.class))
			row.at:SetText(When(h.at))
			row.paid:SetText(ns.MoneyColored(h.paid or 0))
			row.done:SetText(format("%d of %d stops", DoneCount(h.done), ns.Data.STATIONS + (h.done and h.done[0] and 1 or 0)))
			row.reason:SetText(h.reason or "")
		end)
	end
	search:HookScript("OnTextChanged", function() if win and win:IsShown() then FillHistory() end end)
	M.historySearch, M.historyList = search, history
	p:Dynamic(FillHistory)

	c = p:Section("Wipe data", "click twice - this can't be undone")
	M.wipeButtons = Buttons(c, {
		{ "Wipe customers", Wipe("customers", "Wipe customers"), false, "Remove every customer from the list (click twice)." },
		{ "Wipe history", Wipe("history", "Wipe history"), false, "Empty the history (click twice)." },
		{ "Wipe blacklist", Wipe("blacklist", "Wipe blacklist"), false, "Empty the blacklist (click twice)." },
		{ "Wipe all data", Wipe("all", "Wipe all data"), false, "Customers, history and blacklist (click twice). Settings and earnings stay." },
	}, 640)
	Note(c, "With sync on, wiping customers or the blacklist reaches your other warlocks too. The history is per account and only wiped here.")
	p:Done()
end

--==========================================================================
--  PROFILES
--==========================================================================

local otherProfile   -- picked in the "Other profile" dropdown

local function ProfileList(skipCurrent)
	return function()
		local list, cur = {}, ns.db:GetCurrentProfile()
		for _, name in ipairs(ns.db:GetProfiles()) do
			if not (skipCurrent and name == cur) then list[#list + 1] = { name, name } end
		end
		return list
	end
end

local function BuildProfiles()
	local p = NewPage("Profiles", "A profile is one set of settings (prices, messages, channels). Customers, payments and the blacklist are not part of it.")
	local c = p:Section("Profiles (setups)", "e.g. one per warlock or per price list")
	Row(c, "Current profile", UI.Dropdown(c, 240, 26, ProfileList(false),
		function() return ns.db:GetCurrentProfile() end, function(v) ns.db:SetProfile(v) end))
	local newName = UI.Field(c, 240, 26, function() end)
	Row(c, "New profile", newName)
	local create = UI.Button(c, "Create", 80, 26, function()
		local name = ns.Trim(newName:GetText())
		if name ~= "" then ns.db:SetProfile(name); newName:SetText(""); ns.Print("Profile created: " .. name) end
	end, true, "Creates the profile with default settings and switches to it.")
	create:SetPoint("LEFT", newName, "RIGHT", 8, 0)
	Row(c, "Other profile", UI.Dropdown(c, 240, 26, ProfileList(true),
		function() return otherProfile end, function(v) otherProfile = v end))
	M.profileName, M.profileCreate = newName, create
	M.profileButtons = Buttons(c, {
		{ "Copy into current", function()
			if otherProfile then ns.db:CopyProfile(otherProfile); ns.Print("Copied " .. otherProfile .. " into " .. ns.db:GetCurrentProfile() .. ".") end
		end, false, "Overwrite the current profile with the other profile's settings." },
		{ "Delete other", function(btn)
			if otherProfile then UI.Arm(btn, "Sure?", "Delete other", function()
				ns.db:DeleteProfile(otherProfile); ns.Print("Deleted profile " .. otherProfile .. "."); otherProfile = nil; M.Refresh()
			end) end
		end, false, "Delete the profile picked above (click twice)." },
		{ "Reset current", function(btn)
			UI.Arm(btn, "Sure?", "Reset current", function() ns.db:ResetProfile() end)
		end, false, "Put the current profile back to defaults (click twice)." },
	}, 560)
	Note(c, "Switching profiles changes the settings at once. /bl profile <name> does the same from chat.")
	p:Done()
end

--==========================================================================
--  WINDOW
--==========================================================================

-- The page key for what a user typed ("quests", "Quest tracking"); nil if unknown.
local function Resolve(tab)
	if type(tab) ~= "string" then return nil end
	local want = ns.Trim(tab):lower()
	for _, page in ipairs(PAGES) do
		if page[1]:lower() == want or page[2]:lower() == want then return page[1] end
	end
end

local function Select(name)
	current = pages[name] and name or "General"
	for n, page in pairs(pages) do page.scroll:SetShown(n == current) end
	strip:Select(current, true)
	if ns.Get("optionsTab") ~= current then
		ns.Set("optionsTab", current)   -- ends in M.Refresh through ns.Apply
	else
		M.Refresh()
	end
end

local function Build()
	if win then return end
	win = UI.Window("BagLadyOptions", WIN_W, WIN_H, {
		title = { "Bag", "Lady" },
		getPos = function() return ns.db.profile.optionsPos end,
		setPos = function(p) ns.db.profile.optionsPos = p; M.lastPos = p end,
		place = function(f) f:SetPoint("CENTER") end,
		unlocked = function() return true end,
		escClose = true,
		scale = function() return ns.Get("optionsScale") end,
	})
	M.lastPos = ns.db.profile.optionsPos
	win:SetFrameStrata("DIALOG")
	win.subtitle:SetText("Sleeping Bag summoning service - settings")
	win.footLeft:SetText("v" .. ns.Version() .. "   -   /bl options")
	strip = UI.Tabs(win, PAGES, function(key) Select(key) end, { width = WIN_W - UI.PAD * 2, height = 26 })
	strip:SetPoint("TOPLEFT", UI.PAD, TAB_Y)
	BuildGeneral(); BuildService(); BuildRequests(); BuildMessages(); BuildAdvertising()
	BuildQuests(); BuildSync(); BuildCustomers(); BuildProfiles()
	win:SetScript("OnShow", function() Select(current or Resolve(ns.Get("optionsTab")) or "General") end)
	M.win, M.strip, M.pages, M.controls = win, strip, pages, controls
end
M.Build = Build

--==========================================================================
--  MODULE API
--==========================================================================

function M.IsShown() return win ~= nil and win:IsShown() end
function M.Current() return current end

-- tab: a page key or its label, case-insensitive (optional).
function M.Show(tab)
	Build()
	local key = Resolve(tab)
	if key then current = key end
	if win:IsShown() then Select(current) else win:Show() end
end

function M.Hide()
	if win then win:Hide() end
end

function M.Toggle(tab)
	local key = Resolve(tab)
	if M.IsShown() and (not key or key == current) then return M.Hide() end
	M.Show(tab)
end

function M:Apply()
	if not win then return end
	-- A reset or another profile moved the saved spot.
	if ns.db.profile.optionsPos ~= M.lastPos and not win.moving then
		M.lastPos = ns.db.profile.optionsPos
		win:Place()
	end
end

-- One refresh per frame however many events arrive (a sync brings many).
local refreshQueued = false
local function Queue()
	if refreshQueued or not M.IsShown() then return end
	refreshQueued = true
	C_Timer.After(0, function()
		refreshQueued = false
		M.Refresh()
	end)
end

for _, event in ipairs({ "PEERS_CHANGED", "SYNCED", "BLACKLIST_CHANGED", "CUSTOMER_REMOVED", "PAYMENT", "STATION_CHANGED" }) do
	ns.Listen(event, Queue)
end
