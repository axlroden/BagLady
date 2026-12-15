-- Bag Lady - the customer window: a summary of your station, shards, earnings
-- and the other warlocks, a tab per station, the customer rows (secure: a
-- click summons) and the Advertise / Summon next / Invite all buttons.
-- Open it with /bl or the minimap button.
local _, ns = ...
local UI = ns.UI
local M = ns.Module("MainWindow")

local format, floor, max = string.format, math.floor, math.max

local WIN_W, ROW_H, ROW_GAP = 640, 26, 2
local SUMMARY_H, TAB_H, BTN_H, GAP = 44, 26, 26, 8
local LIST_W = WIN_W - UI.PAD * 2
local FLASH_TIME = 5     -- seconds a footer message stays
local FILTERS = { "ALL", "0", "1", "2", "3", "4", "DONE" }
local COMBAT_HINT = "In combat - the list updates after combat"
local HINT = "Left: summon   Right: target   Middle: remove   Shift + left: whisper the step   Squares: set the stop"

local SOURCE_TAG = { manual = "manual", summon = "summon", unitquest = "quest", addon = "addon", whisper = "whisper" }
local SOURCE_TEXT = {
	manual = "set by hand", summon = "your own summon", unitquest = "their quest log",
	addon = "their addon", whisper = "they whispered it",
}
local STATUS_TEXT = { waiting = "waiting", invited = "invited", summoning = "summoning...", delivered = "delivered", finished = "done" }
local WHISPERS = {
	{ "step", "What to click here" }, { "queue", "Queue position" }, { "invite", "Invite sent" },
	{ "incoming", "Summon incoming" }, { "unpaid", "Payment reminder" }, { "finished", "Finished" },
}

local win, summary, strip, list, prompt, ticker
local buttons = {}
local layoutKey, lastPos, refreshQueued, timerPending, flash

-- ns.modules[module][fn](...) when that module is loaded; nil otherwise.
local function Call(module, fn, ...)
	local m = ns.modules[module]
	if m and type(m[fn]) == "function" then return m[fn](...) end
end

local function Has(module, fn)
	local m = ns.modules[module]
	return m ~= nil and type(m[fn]) == "function"
end

local function Ago(t) return ns.FormatTime(max(0, ns.Now() - t)) .. " ago" end

local function Clock(seconds)
	seconds = max(0, floor(seconds + 0.5))
	return format("%d:%02d", floor(seconds / 60), seconds % 60)
end

-- A short message in the footer (what a button just did).
local function Flash(text)
	flash = { text = text, till = GetTime() + FLASH_TIME }
	if win then win.footRight:SetText(text) end
end

--==========================================================================
--  CUSTOMER FACTS
--==========================================================================

-- Status text and colour of a row: Summon knows the live summon state.
local function StatusOf(entry)
	local text, color = Call("Summon", "StatusText", entry)
	if type(text) == "string" and text ~= "" then
		return text, type(color) == "table" and color.r and color or nil
	end
	local status = entry.status
	local T = UI.Theme()
	if status == "summoning" then return STATUS_TEXT.summoning, T.accent end
	if status == "delivered" or status == "finished" then return STATUS_TEXT[status], UI.GOOD end
	return STATUS_TEXT[status] or tostring(status or "?"), status == "invited" and T.fg or T.muted
end

local function Blacklisted(entry)
	local yes, record = Call("Customers", "IsBlacklisted", entry.name or entry.key)
	return yes and true or false, record
end

local function Unpaid(entry)
	if Has("Payments", "IsUnpaid") then return Call("Payments", "IsUnpaid", entry) and true or false end
	return ns.Get("service.unpaidWarning") and (entry.owed or 0) > 0 or false
end

local function Finished(entry)
	return entry.status == "finished" or entry.station == ns.Data.DONE
end

-- Seconds a customer has been waiting; nil once they are finished.
local function WaitTime(entry)
	if Finished(entry) then return nil end
	local since = entry.requestedAt or entry.firstSeen
	if not since then return nil end
	return max(0, ns.Now() - since)
end

-- The customers of a tab: the ones needing my station first, then the
-- longest wait, finished ones last.
local function Items(filter)
	local D = ns.Data
	local station = tonumber(filter)
	local items = Call("Customers", "List", filter == "DONE" and { station = D.DONE } or station and { station = station } or nil) or {}
	local mine = ns.MyStation()
	local function Rank(e)
		if Finished(e) then return 2 end
		return mine and e.station == mine and 0 or 1
	end
	table.sort(items, function(a, b)
		local ra, rb = Rank(a), Rank(b)
		if ra ~= rb then return ra < rb end
		local ta, tb = a.requestedAt or a.firstSeen or 0, b.requestedAt or b.firstSeen or 0
		if ta ~= tb then return ta < tb end
		return tostring(a.key or a.name) < tostring(b.key or b.name)
	end)
	return items
end
M.Items = Items

-- Everything known about a customer as { left, right } lines for the tooltip.
local function Details(entry)
	local D, lines = ns.Data, {}
	local faction = entry.faction or ns.Faction()
	local function Add(left, right) lines[#lines + 1] = { left, tostring(right) } end
	local info = entry.station and D.Station(entry.station, faction)
	Add("Needs next", Finished(entry) and "nothing - finished" or info and format("%s - %s", D.StopLabel(entry.station):lower(), info.zone) or "?")
	Add("Status", (StatusOf(entry)))
	Add("Step known from", SOURCE_TEXT[entry.source] or entry.source or "?")
	local last
	for n = D.FIRST, D.STATIONS do if entry.done and entry.done[n] then last = n end end
	if last then Add("Last stop", D.Station(last, faction).zone) end
	local _, zone = Call("Quests", "ZoneHint", entry.name)
	if zone then Add("Standing in", zone) end
	if entry.quest then Add("Quest seen", D.QUEST_NAMES[entry.quest] or entry.quest) end
	if entry.level or entry.faction then
		Add("Character", ns.Trim((entry.level and ("level " .. entry.level .. " ") or "") .. (entry.faction or "")))
	end
	Add("Paid", ns.MoneyColored(entry.paid or 0))
	Add("Charged", ns.MoneyColored(entry.charged or 0))
	if (entry.owed or 0) > 0 then Add("Owes", ns.MoneyColored(entry.owed)) end
	Add("Summons", entry.summons or 0)
	if entry.firstSeen then Add("First seen", Ago(entry.firstSeen)) end
	if entry.requestedAt then Add("Asked", Ago(entry.requestedAt)) end
	if entry.lastSeen then Add("Last seen", Ago(entry.lastSeen)) end
	if entry.by and entry.by ~= "" then Add("Changed by", ns.DisplayName(entry.by)) end
	if entry.notes and entry.notes ~= "" then Add("Note", entry.notes) end
	local black, record = Blacklisted(entry)
	if black then Add("Blacklisted", record and record.reason ~= "" and record.reason or "yes") end
	return lines
end
M.Details = Details

--==========================================================================
--  PROMPT  (a one-field question: note, payment, blacklist reason)
--==========================================================================

local function Prompt(question, initial, onAccept)
	if not prompt then
		prompt = UI.Window("BagLadyPrompt", 340, 150, {
			title = { "Bag", "Lady" },
			getPos = function() return nil end, setPos = function() end,
			place = function(f) f:SetPoint("CENTER", 0, 120) end,
			unlocked = function() return true end, escClose = true,
		})
		prompt:SetFrameStrata("DIALOG")
		prompt.field = UI.Field(prompt, 340 - UI.PAD * 2, 26, function() end)
		prompt.field:SetPoint("TOPLEFT", UI.PAD, -UI.HEADER - 10)
		local function Accept()
			local fn, text = prompt.onAccept, prompt.field:GetText() or ""
			prompt.onAccept = nil
			prompt:Hide()
			if fn then fn(text) end
		end
		prompt.Accept = Accept
		prompt.field:SetScript("OnEnterPressed", Accept)
		prompt.field:SetScript("OnEscapePressed", function() prompt:Hide() end)
		prompt.ok, prompt.cancel = UI.ButtonRow(prompt, UI.PAD, -UI.HEADER - 46, 340 - UI.PAD * 2, 24, {
			{ "OK", Accept, true }, { "Cancel", function() prompt:Hide() end },
		})
	end
	prompt.onAccept = onAccept
	prompt.subtitle:SetText(question)
	prompt.field:SetText(initial or "")
	prompt:Show()
	prompt.field:SetFocus()
	return prompt
end

--==========================================================================
--  ROW MENU  (the row's own clicks are secure, so the rest lives here)
--==========================================================================

local function Whisper(key, entry, messageKey)
	entry = Call("Customers", "Get", key) or entry
	local msg = ns.Message(messageKey, entry)
	if msg == "" then return ns.Print("that message is empty (Options, Messages).") end
	ns.Whisper(entry.name, msg)
end

local function AskNote(key, entry)
	Prompt("Note for " .. entry.name, entry.notes or "", function(text)
		Call("Customers", "SetNote", key, ns.Trim(text))
	end)
end

local function AskPaid(key, entry)
	Prompt(entry.name .. " paid (e.g. 5g, 2g 50s)", "", function(text)
		local copper = ns.ParseMoney(text)
		if not copper or copper <= 0 then return ns.Print("that is not an amount: " .. ns.Trim(text)) end
		if Has("Payments", "Credit") then
			Call("Payments", "Credit", entry.name, copper, "manual")
		else
			Call("Customers", "AddPayment", key, copper)
		end
	end)
end

local function AskBlacklist(entry)
	Prompt("Blacklist " .. entry.name .. " - reason", "", function(text)
		Call("Customers", "Blacklist", entry.name, ns.Trim(text))
	end)
end

local function OpenMenu(entry, owner)
	if not entry then return end
	local key = entry.key or ns.NameKey(entry.name)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle(entry.name)
		root:CreateButton("Invite", function() Call("Requests", "Invite", key) end)
		local whisper = root:CreateButton("Whisper")
		for _, w in ipairs(WHISPERS) do
			whisper:CreateButton(w[2], function() Whisper(key, entry, w[1]) end)
		end
		root:CreateButton("Set note...", function() AskNote(key, entry) end)
		root:CreateButton("Mark paid...", function() AskPaid(key, entry) end)
		root:CreateButton("Back to waiting", function() Call("Customers", "SetStatus", key, "waiting") end)
		root:CreateDivider()
		root:CreateButton("Blacklist...", function() AskBlacklist(entry) end)
		root:CreateButton("Remove", function() Call("Customers", "Remove", key) end)
	end)
end

--==========================================================================
--  ROWS
--==========================================================================

-- Left click: this is the stop they need next. Right click: this stop is done.
-- Pip i is stop i - 1 (the first one is the start).
local function PipClick(row, i, button)
	local entry = row.item
	if not entry then return end
	local station = button == "RightButton" and i or i - 1
	Call("Customers", "SetStation", entry.key, station, "manual")
end

local function PipTip(row, i, state)
	local entry = row.item
	local n = i - 1
	local info = ns.Data.Station(n, entry and entry.faction or ns.Faction())
	local what = state == "done" and "done" or state == "current" and "needed next" or "still to come"
	return format("%s - %s (%s)\nClick: needs this stop next.\nRight-click: this stop is done.", ns.Data.StopLabel(n), info and info.zone or "?", what)
end

local function RowEnter(row)
	local entry = row.item
	if not entry then return end
	local c, T = ns.ClassColor(entry.class), UI.Theme()
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:ClearLines()
	GameTooltip:AddLine(entry.name or "?", c.r, c.g, c.b)
	for _, line in ipairs(Details(entry)) do
		GameTooltip:AddDoubleLine(line[1], line[2], T.muted.r, T.muted.g, T.muted.b, 1, 1, 1)
	end
	GameTooltip:Show()
end

local function Column(row, size, x, width, heading)
	local fs = UI.Text(row, size, nil, heading, "LEFT")
	fs:SetPoint("LEFT", x, 0)
	fs:SetWidth(width)
	fs:SetWordWrap(false)
	return fs
end

local function BuildRow(row)
	row.bar = row:CreateTexture(nil, "ARTWORK")
	row.bar:SetPoint("TOPLEFT")
	row.bar:SetPoint("BOTTOMLEFT")
	row.bar:SetWidth(3)
	row.bar:Hide()
	row.name = Column(row, 12, 10, 160, true)
	row.pips = UI.Pips(row, ns.Data.STATIONS + 1, 10, {
		gap = 2,
		onClick = function(i, button) PipClick(row, i, button) end,
		tip = function(i, state) return PipTip(row, i, state) end,
	})
	row.pips:SetPoint("LEFT", 176, 0)
	row.status = Column(row, 11, 240, 128)
	row.wait = Column(row, 11, 372, 44)
	row.money = Column(row, 11, 420, 112)
	row.source = Column(row, 10, 536, 52)
	row.menu = UI.Button(row, "...", 20, 18, function(btn) OpenMenu(row.item, btn) end, false,
		"Whisper, note, payment, blacklist, remove")
	row.menu:SetPoint("RIGHT", -4, 0)
	row:HookScript("OnEnter", RowEnter)
	row:HookScript("OnLeave", function() GameTooltip:Hide() end)
	Call("Summon", "SetupRow", row)
end

-- The cells that change with time alone (the live summon state, the wait):
-- the once-a-second ticker repaints only these.
local function PaintLive(row, entry)
	local T = UI.Theme()
	local text, color = StatusOf(entry)
	row.status:SetText(text)
	UI.SetRGB(row.status, color or T.muted)
	local wait = WaitTime(entry)
	row.wait:SetText(wait and ns.FormatTime(wait) or "")
	UI.SetRGB(row.wait, T.muted)
end

-- Texts and colours only: safe in combat.
local function PaintTexts(row, entry)
	local T = UI.Theme()
	row.name:SetText(entry.name or entry.key or "?")
	UI.SetRGB(row.name, ns.ClassColor(entry.class))
	row.pips:Set(ns.Data.PipStates(entry.station, entry.done))
	PaintLive(row, entry)

	local black, unpaid = Blacklisted(entry), Unpaid(entry)
	local owed = entry.owed or 0
	local money = ns.MoneyColored(entry.paid or 0)
	if owed > 0 then money = money .. UI.Hex(unpaid and UI.WARN or T.muted) .. "  owes " .. ns.Money(owed) .. "|r" end
	row.money:SetText(money)
	UI.SetRGB(row.money, T.fg)
	row.source:SetText(SOURCE_TAG[entry.source] or entry.source or "")
	UI.SetRGB(row.source, entry.source == "manual" and T.fg or T.muted)

	local warn = black and UI.BAD or unpaid and UI.WARN or nil
	row.warning = black and "blacklist" or unpaid and "unpaid" or nil
	if warn then row.bar:SetColorTexture(warn.r, warn.g, warn.b, 1) end
	row.bar:SetShown(warn ~= nil)
end

local function PaintRow(row, entry, _, inCombat)
	if not inCombat then Call("Summon", "BindRow", row, entry) end
	PaintTexts(row, entry)
end

--==========================================================================
--  HEADER, TABS, FOOTER
--==========================================================================

local function Shards()
	local n = Call("Summon", "Shards")
	if type(n) ~= "number" then n = ns.ItemCount({ ns.SOUL_SHARD }) end
	return n
end

-- Red without shards, the warning colour at or below service.lowShards.
local function ShardColor(n)
	return n <= 0 and UI.BAD or n <= (ns.Get("service.lowShards") or 0) and UI.WARN or UI.Theme().fg
end

local function StationText()
	local T = UI.Theme()
	local station = ns.MyStation()
	local info = station and ns.Data.Station(station, ns.Faction())
	local fixed = (ns.Get("service.station") or 0) ~= 0
	if not info then
		return UI.Hex(UI.WARN) .. "No station|r" .. UI.Hex(T.muted) .. " - not in a chain zone|r"
	end
	return format("%s - %s%s (%s)|r", station == 0 and "Start" or "Station " .. station, info.zone, UI.Hex(T.muted), fixed and "fixed" or "auto")
end

local function PeersText()
	local D, parts = ns.Data, {}
	for _, peer in ipairs(Call("Sync", "Peers") or {}) do
		if peer.online then
			local where = peer.station and D.Station(peer.station, ns.Faction())
			parts[#parts + 1] = ns.FirstName(peer.name or peer.key or "?") .. " @ " .. (where and where.name or peer.zone or "?")
		end
	end
	if #parts == 0 then return "no other warlock online" end
	return table.concat(parts, ", ")
end

local WAITING = { status = "waiting" }
local function PaintHeader()
	local T = UI.Theme()
	local shards = Shards()
	local waiting = Call("Customers", "Count", WAITING) or 0
	local session = Call("Payments", "Session") or ns.db.char.session or {}
	local lifetime = Call("Payments", "Lifetime") or ns.db.global.earnings or {}
	local shardText = UI.Hex(ShardColor(shards)) .. shards .. (shards == 1 and " shard|r" or " shards|r")

	summary.station:SetText(StationText())
	summary.shards:SetText(shardText)
	summary.earned:SetText(format("%sSession|r %s   %sLifetime|r %s", UI.Hex(T.muted), ns.MoneyColored(session.earned or 0),
		UI.Hex(T.muted), ns.MoneyColored(lifetime.total or 0)))
	summary.peers:SetText(format("%s%d waiting|r   %s", UI.Hex(waiting > 0 and T.accent or T.muted), waiting, PeersText()))

	if M.dirty then
		win.subtitle:SetText(UI.Hex(UI.WARN) .. COMBAT_HINT .. "|r")
	elseif ns.Get("compact") then
		win.subtitle:SetText(format("%s   %s   %d waiting", StationText(), shardText, waiting))
	else
		win.subtitle:SetText("Cozy Sleeping Bag summons")
	end
end

local function TabLabel(key)
	local n = tonumber(key)
	if key == "ALL" then return "All", "Every customer" end
	if key == "DONE" then return "Done", "Customers who finished the chain" end
	local info = ns.Data.Station(n, ns.Faction())
	return info.name, format("%s - %s: customers who need this stop next", ns.Data.StopLabel(n), info.zone)
end

-- The Customers filter of each tab (false for All), built once.
local TAB_FILTERS = {}
for _, key in ipairs(FILTERS) do
	local n = tonumber(key)
	TAB_FILTERS[key] = key == "DONE" and { station = ns.Data.DONE } or n and { station = n } or false
end

local function PaintTabs()
	for _, key in ipairs(FILTERS) do
		strip:SetText(key, format("%s (%d)", (TabLabel(key)), Call("Customers", "Count", TAB_FILTERS[key] or nil) or 0))
	end
	local filter = ns.Get("filter")
	if strip:Selected() ~= filter then strip:Select(filter, true) end
end

-- The Advertise button counts what a click would send, or down to the next ad.
local function PaintAds()
	local btn = buttons.advertise
	local n = (Call("Ads", "Due") or 0) + ns.PendingCount()
	local text = "Advertise"
	if n > 0 then
		text = format("Advertise (%d)", n)
	else
		local nextIn = Call("Ads", "NextIn")
		if type(nextIn) == "number" and nextIn > 0 then text = "Advertise " .. Clock(nextIn) end
	end
	btn:SetText(text)
	local due = n > 0
	local lit = due and ns.Get("ads.glow") and true or false
	if btn.primary ~= due then
		btn.primary = due
		btn:GetScript("OnLeave")(btn)   -- the kit's way back to the resting look
	end
	if btn.lit ~= lit then
		btn.lit = lit
		if lit then
			btn.glow:Show()
			btn.glow.anim:Play()
		else
			btn.glow.anim:Stop()
			btn.glow:Hide()
		end
	end
end

local function PaintFooter()
	win.footLeft:SetText(M.dirty and COMBAT_HINT or HINT)
	if flash and GetTime() < flash.till then
		win.footRight:SetText(flash.text)
	else
		flash = nil
		win.footRight:SetText("v" .. ns.Version())
	end
end

local function Advertise()
	local sent = (Call("Ads", "SendDue") or 0) + ns.FlushPending()
	Flash(sent > 0 and format("%d message%s sent", sent, sent == 1 and "" or "s") or "no advertising message is due")
	M.Refresh()
end

local function StartStop()
	ns.SetRunning(not ns.Running())
end

-- Start lights up while the service is stopped; Advertise and Invite all
-- wait for it.
local function PaintRunning()
	local btn, on = buttons.start, ns.Running()
	btn:SetText(on and "Stop" or "Start")
	if btn.primary ~= (not on) then
		btn.primary = not on
		btn:GetScript("OnLeave")(btn)
	end
	buttons.advertise:SetDisabled(not on)
	buttons.invite:SetDisabled(not on)
end

local function InviteAll()
	local n = Call("Requests", "InviteAll")
	Flash(n == nil and "inviting is not available" or format("%d invite%s sent", n, n == 1 and "" or "s"))
end

-- Adding by hand: a typed name, your target, the group or one member of it.
local function AddByName()
	Prompt("Add a customer: name, then the stop (start or 1-4) if you know it", "", function(text)
		text = ns.Trim(text)
		if text == "" then return end
		local name, station = ns.NameAndStop(text)
		if name == "" then name, station = text, nil end
		Call("Requests", "Add", name, station)
	end)
end

local function OpenAddMenu(owner)
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Add a customer")
		root:CreateButton("By name...", AddByName)
		local target = ns.UnitFullName("target")
		local okP, isPlayer = pcall(UnitIsPlayer, "target")
		if target and okP and not ns.IsSecret(isPlayer) and isPlayer and not ns.IsMe(target) then
			root:CreateButton("Target: " .. target, function() Call("Requests", "AddUnit", "target") end)
		end
		local group = Call("Requests", "GroupCandidates") or {}
		if #group > 0 then
			root:CreateDivider()
			root:CreateButton(format("Whole group (%d)", #group), function() Call("Requests", "AddGroup") end)
			local members = #group > 8 and root:CreateButton("Group member") or root
			for _, who in ipairs(group) do
				members:CreateButton(who.name, function() Call("Requests", "Add", who.name) end)
			end
		end
	end)
end
M.OpenAddMenu = OpenAddMenu

--==========================================================================
--  LAYOUT  (re-anchors frames holding secure buttons: never in combat)
--==========================================================================

local function Layout()
	local compact, rows = ns.Get("compact") and true or false, ns.Get("rows") or 10
	local key = (compact and "c" or "f") .. rows
	if key == layoutKey then return end
	ns.AfterCombat("BagLadyMainLayout", function()
		compact, rows = ns.Get("compact") and true or false, ns.Get("rows") or 10
		layoutKey = (compact and "c" or "f") .. rows
		local y = -UI.HEADER - GAP
		summary:SetShown(not compact)
		if not compact then y = y - SUMMARY_H - GAP end
		strip:ClearAllPoints()
		strip:SetPoint("TOPLEFT", UI.PAD, y)
		y = y - TAB_H - 6
		local listH = rows * (ROW_H + ROW_GAP) - ROW_GAP
		list:ClearAllPoints()
		list:SetPoint("TOPLEFT", UI.PAD, y)
		list:SetSize(LIST_W, listH)
		y = y - listH - GAP
		local order = { "start", "advertise", "next", "add", "invite", "options" }
		local bw = floor((LIST_W - GAP * (#order - 1)) / #order)
		for i, name in ipairs(order) do
			local btn = buttons[name]
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", UI.PAD + (i - 1) * (bw + GAP), y)
			btn:SetSize(i == #order and LIST_W - (bw + GAP) * (#order - 1) or bw, BTN_H)
		end
		-- Compact mode drops the summary card only: the buttons stay.
		y = y - BTN_H - GAP
		win:SetHeight(-y + UI.FOOTER + 4)
		list:SetCount(list.count)
	end)
end

local function BuildSummary()
	summary = UI.Card(win, "", nil, SUMMARY_H)
	summary:SetPoint("TOPLEFT", UI.PAD, -UI.HEADER - GAP)
	summary:SetWidth(LIST_W)
	local function Cell(point, x, y, justify, heading)
		local fs = UI.Text(summary, 12, "fg", heading, justify)
		fs:SetPoint(point, x, y)
		fs:SetWordWrap(false)
		return fs
	end
	summary.station = Cell("TOPLEFT", UI.CARD_PAD, -7, "LEFT", true)
	summary.shards = Cell("TOPRIGHT", -UI.CARD_PAD, -7, "RIGHT", true)
	summary.earned = Cell("BOTTOMLEFT", UI.CARD_PAD, 7, "LEFT")
	summary.peers = Cell("BOTTOMRIGHT", -UI.CARD_PAD, 7, "RIGHT")
	summary.peers:SetWidth(LIST_W / 2)
end

local function BuildButtons()
	buttons.start = UI.Button(win, "Start", 10, BTN_H, StartStop, true,
		"Start or stop the service. Stopped, Bag Lady says nothing on its own: no replies or invites on keywords, no summon whispers or group lines, no ads, trades not counted.")
	local adv = UI.Button(win, "Advertise", 10, BTN_H, Advertise, false,
		"Sends the advertising messages that are due - one click, because public channels only accept messages from a click.")
	adv.glow = CreateFrame("Frame", nil, adv)
	adv.glow:SetPoint("TOPLEFT", -3, 3)
	adv.glow:SetPoint("BOTTOMRIGHT", 3, -3)
	adv.glow:SetFrameLevel(max(0, (adv:GetFrameLevel() or 1) - 1))
	local tex = adv.glow:CreateTexture(nil, "BACKGROUND")
	tex:SetAllPoints()
	adv.glow.anim = adv.glow:CreateAnimationGroup()
	local pulse = adv.glow.anim:CreateAnimation("Alpha")
	pulse:SetFromAlpha(0.15)
	pulse:SetToAlpha(0.65)
	pulse:SetDuration(0.7)
	adv.glow.anim:SetLooping("BOUNCE")
	adv.glow:Hide()
	UI.Paint(function(T) tex:SetColorTexture(T.accent.r, T.accent.g, T.accent.b, 1) end)
	buttons.advertise = adv

	local nextBtn = Call("Summon", "NextButton", win)
	if not nextBtn then
		nextBtn = UI.Button(win, "Summon next", 10, BTN_H, nil, true, "Summoning is not available.")
		nextBtn:SetDisabled(true)
	end
	buttons.next = nextBtn
	buttons.add = UI.Button(win, "Add", 10, BTN_H, function(self) OpenAddMenu(self) end, false,
		"Add a customer by name, your target, or from your group.")
	buttons.invite = UI.Button(win, "Invite all", 10, BTN_H, InviteAll, false, "Invites every waiting customer who is not in your group.")
	buttons.options = UI.Button(win, "Options", 10, BTN_H, function() Call("Options", "Toggle") end)
end

local function Tick()
	if not (win and win:IsShown()) then return end
	PaintHeader()
	PaintRunning()
	PaintAds()
	PaintFooter()
	for i = 1, list.count do
		local row = list.rows[i]
		if row and row.item then PaintLive(row, row.item) end
	end
end

local function Build()
	if win then return end
	win = UI.Window("BagLadyMain", WIN_W, 400, {
		title = { "Bag", "Lady" },
		icon = UI.ICON,
		getPos = function() return ns.db.profile.pos end,
		setPos = function(p) ns.db.profile.pos = p; lastPos = p end,
		place = function(f) f:SetPoint("CENTER") end,
		unlocked = function() return not ns.Get("locked") end,
		onCog = function() Call("Options", "Toggle") end,
		combatLocked = true,
		scale = function() return ns.Get("scale") end,
		alpha = function() return ns.Get("opacity") end,
		escClose = function() return ns.Get("escClose") end,
	})
	lastPos = ns.db.profile.pos
	BuildSummary()

	local tabs = {}
	for i, key in ipairs(FILTERS) do
		local label, tip = TabLabel(key)
		tabs[i] = { key, label, tip }
	end
	strip = UI.Tabs(win, tabs, function(key) ns.Set("filter", key) end, { width = LIST_W, height = TAB_H })
	strip:Select(ns.Get("filter"), true)

	list = UI.ScrollList(win, ROW_H, {
		template = "SecureActionButtonTemplate",
		build = BuildRow,
		gap = ROW_GAP, stripes = true, highlight = true,
		refresh = function()
			M.dirty = nil
			M.Refresh()
		end,
	})
	list:SetEmptyText("No customers on this tab.")
	BuildButtons()
	Layout()

	win:SetScript("OnShow", function()
		if not ticker then ticker = C_Timer.NewTicker(1, Tick) end
		M.Refresh()
	end)
	win:SetScript("OnHide", function()
		if ticker then ticker:Cancel(); ticker = nil end
	end)
	M.win, M.list, M.strip, M.summary, M.buttons = win, list, strip, summary, buttons
end

--==========================================================================
--  MODULE API
--==========================================================================

-- Repaints header, tabs and rows. Safe in combat: only texts change there
-- and the rows are re-filled when combat ends.
function M.Refresh()
	refreshQueued = nil
	if not (win and win:IsShown()) then return end
	PaintTabs()
	M.dirty = list:Update(Items(ns.Get("filter")), PaintRow) == false or nil
	PaintHeader()
	PaintRunning()
	PaintAds()
	PaintFooter()
end

function M.IsShown() return win ~= nil and win:IsShown() end

function M.Show()
	if M.IsShown() then return true end
	if InCombatLockdown() then
		ns.Print("the customer window can't be opened in combat.")
		return false
	end
	Build()
	win:Show()
	return true
end

function M.Hide()
	if not M.IsShown() then return true end
	if InCombatLockdown() then
		ns.Print("the customer window can't be closed in combat.")
		return false
	end
	win:Hide()
	return true
end

function M.Toggle()
	if M.IsShown() then return M.Hide() end
	return M.Show()
end

function M:Apply()
	if not win then return end
	-- A reset or another profile moved the saved spot.
	if ns.db.profile.pos ~= lastPos and not win.moving then
		ns.AfterCombat("BagLadyMainPlace", function()
			lastPos = ns.db.profile.pos
			win:Place()
		end)
	end
	Layout()
	M.Refresh()
end

-- One refresh per frame however many events arrive.
local function Queue()
	if not M.IsShown() then return end
	refreshQueued = true
	if timerPending then return end
	timerPending = true
	C_Timer.After(0, function()
		timerPending = nil
		if refreshQueued then M.Refresh() end
	end)
end

for _, event in ipairs({ "CUSTOMER_CHANGED", "CUSTOMER_REMOVED", "BLACKLIST_CHANGED", "ROSTER_CHANGED", "STATION_CHANGED",
	"PAYMENT", "ADS_DUE", "PENDING_CHANGED", "SHARDS_CHANGED", "PEERS_CHANGED", "SUMMON_STARTED", "SYNCED", "RUNNING_CHANGED" }) do
	ns.Listen(event, Queue)
end
