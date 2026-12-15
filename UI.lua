-- Bag Lady - UI kit in the NaowhForever house look. Follows NaowhForever's
-- live theme and fonts when it is loaded, otherwise its "Midnight" palette.
local _, ns = ...
local UI = {}
ns.UI = UI

local format, floor, max, min = string.format, math.floor, math.max, math.min

local FALLBACK_THEME = {
	bg         = { r = 0x0b / 255, g = 0x10 / 255, b = 0x20 / 255 },
	panel      = { r = 0x15 / 255, g = 0x1c / 255, b = 0x30 / 255 },
	line       = { r = 0x2a / 255, g = 0x35 / 255, b = 0x50 / 255 },
	fg         = { r = 0xee / 255, g = 0xf2 / 255, b = 0xff / 255 },
	muted      = { r = 0x9b / 255, g = 0xa7 / 255, b = 0xc8 / 255 },
	accent     = { r = 0x5b / 255, g = 0x8c / 255, b = 0xff / 255 },
	accentSoft = { r = 0x8f / 255, g = 0xb0 / 255, b = 0xff / 255 },
}
UI.GOOD    = { r = 0.30, g = 0.82, b = 0.48 }   -- Naowh "have" green
UI.BAD     = { r = 0.97, g = 0.44, b = 0.44 }   -- Naowh red
UI.WARN    = { r = 0.98, g = 0.80, b = 0.08 }   -- Naowh "time low" amber
UI.SHADOW  = { r = 0.67, g = 0.40, b = 1.00 }   -- warlock purple
local FALLBACK_MEDIA = { chevron = "Interface\\Buttons\\Arrow-Down-Up", cog = "Interface\\Buttons\\UI-OptionsButton" }

UI.HEADER, UI.PAD, UI.FOOTER = 52, 12, 20
UI.CARD_PAD, UI.CARD_GAP, UI.CARD_TITLE = 10, 8, 30
local HEADER, PAD, CARD_PAD, CARD_GAP = UI.HEADER, UI.PAD, UI.CARD_PAD, UI.CARD_GAP
local DISABLED_ALPHA, BACKDROP_ALPHA, CARD_FILL, CARD_EDGE = 0.4, 0.97, 0.035, 0.7
UI.ICON = "Interface\\Icons\\INV_Misc_Bag_10"

local function Naowh()
	local N = _G.NaowhForever
	if type(N) == "table" and type(N.THEME) == "table" then return N end
end

function UI.Theme()
	local T = Naowh() and _G.NaowhForever.THEME
	if T and T.bg and T.fg and T.accent then return T end
	return FALLBACK_THEME
end
local Theme = UI.Theme

function UI.FontPath(heading)
	local N = Naowh()
	local fn = N and (heading and N.HeadingFontPath or N.UIFontPath)
	if fn then
		local ok, path = pcall(fn)
		if ok and type(path) == "string" and path ~= "" then return path end
	end
	return STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
end
local FontPath = UI.FontPath

function UI.Px(region)
	return PixelUtil.GetPixelToUIUnitFactor() / max(region:GetEffectiveScale(), 0.01)
end
local Px = UI.Px

function UI.Hex(c)
	return format("|cff%02x%02x%02x", floor(c.r * 255 + 0.5), floor(c.g * 255 + 0.5), floor(c.b * 255 + 0.5))
end
local Hex = UI.Hex

function UI.SetRGB(fs, c) fs:SetTextColor(c.r, c.g, c.b, 1) end
local SetRGB = UI.SetRGB

-- Widgets register a painter; RepaintAll re-runs them (theme, font, scale).
local painters = {}
function UI.Paint(fn)
	painters[#painters + 1] = fn
	fn(Theme())
end
local Paint = UI.Paint
function UI.RepaintAll()
	UI.repaintPending = nil
	local T = Theme()
	for i = 1, #painters do painters[i](T) end
end

-- Things that must wait for combat to end (secure frames can't be shown,
-- hidden, moved or scaled in combat). One pending job per key; runs at once
-- when not in combat.
local afterCombat, afterOrder = {}, {}
function UI.AfterCombat(key, fn)
	if not InCombatLockdown() then return fn() end
	if not afterCombat[key] then afterOrder[#afterOrder + 1] = key end
	afterCombat[key] = fn
end

local escLocked = {}   -- names of combat-locked windows -> closes on Esc
local function SetEsc(name, on)
	for i = #UISpecialFrames, 1, -1 do
		if UISpecialFrames[i] == name then table.remove(UISpecialFrames, i) end
	end
	if on then tinsert(UISpecialFrames, name) end
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("PLAYER_REGEN_DISABLED")
watcher:RegisterEvent("PLAYER_REGEN_ENABLED")
watcher:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_REGEN_DISABLED" then
		-- Esc would hide a frame holding secure buttons, which is blocked in combat.
		for name in pairs(escLocked) do SetEsc(name, false) end
		return
	end
	for name, on in pairs(escLocked) do SetEsc(name, on) end
	local keys, jobs = afterOrder, afterCombat
	afterOrder, afterCombat = {}, {}
	for _, key in ipairs(keys) do jobs[key]() end
	if UI.repaintPending then UI.RepaintAll() end
end)

function UI.Border(frame, layer)
	local e = {}
	for i = 1, 4 do e[i] = frame:CreateTexture(nil, layer or "BORDER", nil, 7) end
	e[1]:SetPoint("TOPLEFT"); e[1]:SetPoint("TOPRIGHT")
	e[2]:SetPoint("BOTTOMLEFT"); e[2]:SetPoint("BOTTOMRIGHT")
	e[3]:SetPoint("TOPLEFT"); e[3]:SetPoint("BOTTOMLEFT")
	e[4]:SetPoint("TOPRIGHT"); e[4]:SetPoint("BOTTOMRIGHT")
	local border = {}
	function border.SetColor(_, r, g, b, a) for i = 1, 4 do e[i]:SetColorTexture(r, g, b, a or 1) end end
	function border.Fit()
		local p = Px(frame)
		e[1]:SetHeight(p); e[2]:SetHeight(p); e[3]:SetWidth(p); e[4]:SetWidth(p)
	end
	border.Fit()
	return border
end
local Border = UI.Border

-- colorKey: a theme key repainted with the theme, or nil for caller-set color.
function UI.Text(parent, size, colorKey, heading, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY")
	if heading then fs:SetShadowColor(0, 0, 0, 1); fs:SetShadowOffset(1, -1) end
	if justify then fs:SetJustifyH(justify) end
	Paint(function(T)
		fs:SetFont(FontPath(heading), size, "")
		if colorKey then SetRGB(fs, T[colorKey] or T.fg) end
	end)
	return fs
end
local Text = UI.Text

local function Click()
	if ns.SoundOn and ns.SoundOn() and SOUNDKIT and SOUNDKIT.U_CHAT_SCROLL_BUTTON then PlaySound(SOUNDKIT.U_CHAT_SCROLL_BUTTON) end
end
UI.Click = Click

function UI.Icon(parent, name, size)
	local tex, N = parent:CreateTexture(nil, "OVERLAY"), Naowh()
	tex:SetSize(size, size)
	if N and N.MEDIA then tex:SetTexture(N.MEDIA .. name, nil, nil, "TRILINEAR") else tex:SetTexture(FALLBACK_MEDIA[name]) end
	Paint(function(T) tex:SetVertexColor(T.muted.r, T.muted.g, T.muted.b, 1) end)
	return tex, N and N.MEDIA
end
local Icon = UI.Icon

local function ButtonRest(btn)
	local T = Theme()
	if btn.hud then
		-- On a HUD box (chat-colored): dark and see-through like the box itself.
		btn.bg:SetColorTexture(0, 0, 0, 0.35)
		btn.border:SetColor(0, 0, 0, 0.9)
		SetRGB(btn.label, T.fg)
		return
	end
	local fill = btn.primary and T.accent or T.panel
	btn.bg:SetColorTexture(fill.r, fill.g, fill.b, btn.primary and 1 or 0.9)
	local edge = btn.primary and T.accent or T.line
	btn.border:SetColor(edge.r, edge.g, edge.b, 1)
	SetRGB(btn.label, btn.primary and T.bg or T.fg)
end

-- Marks a button as sitting on a HUD box and repaints it.
function UI.HudButton(btn)
	btn.hud = true
	ButtonRest(btn)
	return btn
end

local function ButtonHover(btn)
	if btn.disabled then return end
	local T = Theme()
	if btn.hud then
		btn.bg:SetColorTexture(0, 0, 0, 0.6)
	else
		local fill = btn.primary and (T.accentSoft or T.accent) or T.panel
		btn.bg:SetColorTexture(fill.r, fill.g, fill.b, 1)
	end
	btn.border:SetColor(T.accent.r, T.accent.g, T.accent.b, 1)
	if btn.tip then
		GameTooltip:SetOwner(btn, "ANCHOR_TOP")
		GameTooltip:SetText(btn.tip, 1, 1, 1, 1, true)
		GameTooltip:Show()
	end
end

-- template: optional (e.g. "SecureActionButtonTemplate"); secure buttons keep
-- their own click handling and only get the look plus hover/leave.
function UI.Button(parent, text, w, h, onClick, primary, tip, template)
	local btn = CreateFrame("Button", nil, parent, template)
	btn:SetSize(w, h)
	btn.bg = btn:CreateTexture(nil, "BACKGROUND")
	btn.bg:SetAllPoints()
	btn.border = Border(btn)
	btn.label = Text(btn, 12, nil, true)
	btn.label:SetPoint("CENTER")
	btn.label:SetText(text)
	btn.primary, btn.tip = primary, tip
	btn:HookScript("OnEnter", ButtonHover)
	btn:HookScript("OnLeave", function(self) ButtonRest(self); GameTooltip:Hide() end)
	if not template then
		btn:SetScript("OnClick", function(self, button)
			if self.disabled then return end
			Click()
			if onClick then onClick(self, button) end
		end)
	end
	btn.SetText = function(self, t) self.label:SetText(t) end
	btn.SetDisabled = function(self, disabled)
		self.disabled = disabled and true or false
		self:SetAlpha(self.disabled and DISABLED_ALPHA or 1)
		if self.disabled then ButtonRest(self) end
	end
	Paint(function() ButtonRest(btn); btn.border.Fit() end)
	return btn
end
local Button = UI.Button

-- Buttons side by side across width w; specs = { { text, onClick, primary, tip }, ... }.
function UI.ButtonRow(parent, x, y, w, h, specs)
	local n, out = #specs, {}
	local bw = floor((w - 8 * (n - 1)) / n)
	for i, s in ipairs(specs) do
		out[i] = Button(parent, s[1], i == n and w - (bw + 8) * (n - 1) or bw, h, s[2], s[3], s[4])
		if i == 1 then out[i]:SetPoint("TOPLEFT", x, y) else out[i]:SetPoint("LEFT", out[i - 1], "RIGHT", 8, 0) end
	end
	return unpack(out)
end

-- An edit box that commits on Enter or focus loss; get() feeds :Refresh().
function UI.Field(parent, w, h, onCommit, get)
	local box = CreateFrame("EditBox", nil, parent)
	box:SetSize(w, h)
	box:SetAutoFocus(false)
	box:SetTextInsets(8, 8, 0, 0)
	box.bg = box:CreateTexture(nil, "BACKGROUND")
	box.bg:SetAllPoints()
	box.border = Border(box)
	local function Rest(self)
		local c = self:HasFocus() and Theme().accent or Theme().line
		self.border:SetColor(c.r, c.g, c.b, 1)
	end
	box:SetScript("OnEscapePressed", box.ClearFocus)
	box:SetScript("OnEnterPressed", box.ClearFocus)
	box:SetScript("OnEditFocusGained", Rest)
	box:SetScript("OnEditFocusLost", function(self)
		if not self.committing then
			self.committing = true
			onCommit(self, self:GetText())
			self.committing = nil
		end
		Rest(self)
	end)
	box.SetDisabled = function(self, disabled)
		self:SetEnabled(not disabled)
		self:SetAlpha(disabled and DISABLED_ALPHA or 1)
		if disabled then self:ClearFocus() end
	end
	box.Refresh = function(self) if get and not self:HasFocus() then self:SetText(tostring(get() or "")) end end
	Paint(function(T)
		box:SetFont(FontPath(false), 12, "")
		SetRGB(box, T.fg)
		box.bg:SetColorTexture(T.bg.r, T.bg.g, T.bg.b, 0.9)
		Rest(box)
		box.border.Fit()
	end)
	return box
end

-- options: array of { value, text }, or a function returning one.
function UI.Dropdown(parent, w, h, options, getValue, setValue)
	local function List() return type(options) == "function" and options() or options end
	local dd = Button(parent, "", w, h)
	dd.label:ClearAllPoints()
	dd.label:SetPoint("LEFT", 10, 0)
	dd.label:SetPoint("RIGHT", -24, 0)
	dd.label:SetJustifyH("LEFT")
	dd.label:SetWordWrap(false)
	local arrow, naowh = Icon(dd, "chevron", 12)
	arrow:SetPoint("RIGHT", -8, 0)
	if naowh then arrow:SetRotation(-math.pi / 2) end
	function dd:Refresh()
		local v, text = getValue(), nil
		for _, o in ipairs(List()) do if o[1] == v then text = o[2] end end
		self.label:SetText(text or tostring(v or ""))
	end
	dd:SetScript("OnClick", function(self)
		if self.disabled then return end
		Click()
		MenuUtil.CreateContextMenu(self, function(_, root)
			for _, o in ipairs(List()) do
				root:CreateRadio(o[2], function() return getValue() == o[1] end, function() setValue(o[1]); dd:Refresh() end)
			end
		end)
	end)
	dd:Refresh()
	return dd
end

-- A themed checkbox with a label.
function UI.Toggle(parent, text, get, set, width)
	local btn = CreateFrame("Button", nil, parent)
	btn:SetSize(width or 260, 22)
	local box = CreateFrame("Frame", nil, btn)
	box:SetSize(16, 16)
	box:SetPoint("LEFT")
	local bg, border = box:CreateTexture(nil, "BACKGROUND"), Border(box)
	bg:SetAllPoints()
	local check = box:CreateTexture(nil, "ARTWORK")
	check:SetPoint("TOPLEFT", 4, -4)
	check:SetPoint("BOTTOMRIGHT", -4, 4)
	local label = Text(btn, 12, "fg", false, "LEFT")
	label:SetPoint("LEFT", box, "RIGHT", 8, 0)
	label:SetPoint("RIGHT")
	label:SetText(text)
	function btn:Refresh()
		local T, on = Theme(), get() and true or false
		bg:SetColorTexture(T.bg.r, T.bg.g, T.bg.b, 0.9)
		local edge = on and T.accent or T.line
		border:SetColor(edge.r, edge.g, edge.b, 1)
		border.Fit()
		check:SetColorTexture(T.accent.r, T.accent.g, T.accent.b, 1)
		check:SetShown(on)
	end
	btn:SetScript("OnClick", function(self) Click(); set(not get()); self:Refresh() end)
	Paint(function() btn:Refresh() end)
	return btn
end

-- A titled card. below: a frame to sit under, a y offset from the top, or nil
-- (caller anchors it). Every card gets a right-aligned muted note.
function UI.Card(parent, title, below, height)
	local card = CreateFrame("Frame", nil, parent)
	if type(below) == "table" then
		card:SetPoint("TOPLEFT", below, "BOTTOMLEFT", 0, -CARD_GAP)
		card:SetPoint("RIGHT", parent, "RIGHT", -PAD, 0)
	elseif below then
		card:SetPoint("TOPLEFT", PAD, below)
		card:SetPoint("RIGHT", parent, "RIGHT", -PAD, 0)
	end
	if height then card:SetHeight(height) end
	local fill, border = card:CreateTexture(nil, "BACKGROUND"), Border(card)
	fill:SetAllPoints()
	local head = Text(card, 12, "accent", true, "LEFT")
	head:SetPoint("TOPLEFT", CARD_PAD, -10)
	head:SetText(title)
	card.note = Text(card, 11, "muted", false, "RIGHT")
	card.note:SetPoint("TOPRIGHT", -CARD_PAD, -11)
	Paint(function(T)
		fill:SetColorTexture(T.fg.r, T.fg.g, T.fg.b, CARD_FILL)
		border:SetColor(0, 0, 0, CARD_EDGE)
		border.Fit()
	end)
	return card
end

function UI.FieldLabel(parent, text, x, y, size, color)
	local fs = Text(parent, size or 11, color or "muted", false, "LEFT")
	fs:SetPoint("TOPLEFT", x, y)
	fs:SetText(text)
	return fs
end

-- HUD boxes sit next to the chat window, so they use a dark see-through fill.
UI.HUD_BG = { r = 0.03, g = 0.045, b = 0.05, a = 0.55 }

-- A plain box for HUD frames such as the stats panel.
function UI.Box(parent)
	local f = CreateFrame("Frame", nil, parent or UIParent)
	local bg, border = f:CreateTexture(nil, "BACKGROUND", nil, -8), Border(f, "OVERLAY")
	bg:SetAllPoints()
	Paint(function()
		local c = UI.HUD_BG
		bg:SetColorTexture(c.r, c.g, c.b, c.a)
		border:SetColor(0, 0, 0, 1)
		border.Fit()
	end)
	return f
end

-- Makes a frame draggable and remembers its spot: Shift + drag always moves it,
-- a plain drag while unlocked() is true. Frames holding secure buttons
-- (f.secureKids) can't move in combat. getPos/setPos read and write
-- { point, relPoint, x, y }; place() is the default.
function UI.Movable(f, getPos, setPos, place, unlocked)
	f:SetMovable(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self)
		if not (unlocked() or IsShiftKeyDown()) or (self.secureKids and InCombatLockdown()) then return end
		self.moving = true
		self:StartMoving()
	end)
	f:SetScript("OnDragStop", function(self)
		if not self.moving then return end
		self.moving = nil
		self:StopMovingOrSizing()
		self.dragEnd = GetTime()
		local point, _, relPoint, x, y = self:GetPoint()
		setPos({ point, relPoint, x, y })
	end)
	function f:Place()
		self:ClearAllPoints()
		local pos = getPos()
		if type(pos) == "table" and pos[1] then self:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else place(self) end
	end
	f:Place()
end

-- Lets a drag that starts on a child (a row, an icon) move the frame f.
function UI.DragVia(child, f)
	child:RegisterForDrag("LeftButton")
	child:SetScript("OnDragStart", function() f:GetScript("OnDragStart")(f) end)
	child:SetScript("OnDragStop", function() f:GetScript("OnDragStop")(f) end)
end

-- True right after f was dragged: the mouse-up that ends a drag is not a click.
function UI.JustDragged(f) return f.dragEnd ~= nil and GetTime() - f.dragEnd < 0.3 end

-- A window: backdrop, header with icon, two-word title, subtitle, settings
-- and close buttons, and two footer texts.
-- o = { title = { "Bag", "Lady" }, icon, getPos, setPos, place, unlocked, onCog,
--       escClose (true or a function), combatLocked (holds secure buttons),
--       scale = function() return n end, alpha = function() return 0..1 end }
-- Scale and Esc-closing follow o.scale() / o.escClose() on every repaint; a
-- combat-locked window is only rescaled out of combat (redone afterwards).
function UI.Window(name, w, h, o)
	local f = CreateFrame("Frame", name, UIParent)
	f:Hide()
	f:SetSize(w, h)
	f:SetFrameStrata("HIGH")
	f:SetToplevel(true)
	f:EnableMouse(true)
	f.secureKids = o.combatLocked and true or nil
	UI.Movable(f, o.getPos, o.setPos, o.place, o.unlocked)
	local function EscWanted()
		if type(o.escClose) == "function" then return o.escClose() and true or false end
		return o.escClose and true or false
	end

	local bg, tint, rule = f:CreateTexture(nil, "BACKGROUND", nil, -8), f:CreateTexture(nil, "BACKGROUND", nil, -7), f:CreateTexture(nil, "ARTWORK")
	bg:SetAllPoints()
	tint:SetPoint("TOPLEFT")
	tint:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 0, -HEADER)
	rule:SetPoint("TOPLEFT", 0, -HEADER)
	rule:SetPoint("TOPRIGHT", 0, -HEADER)
	local outer = Border(f, "OVERLAY")
	local title = Text(f, 20, "fg", true, "LEFT")
	Paint(function(T)
		if o.scale then
			if o.combatLocked and InCombatLockdown() then
				UI.repaintPending = true
			else
				f:SetScale(min(3, max(0.3, tonumber(o.scale()) or 1)))
			end
		end
		if name and o.escClose then
			local on = EscWanted()
			if o.combatLocked then
				escLocked[name] = on
				if not InCombatLockdown() then SetEsc(name, on) end
			else
				SetEsc(name, on)
			end
		end
		local alpha = o.alpha and tonumber(o.alpha()) or BACKDROP_ALPHA
		bg:SetColorTexture(T.bg.r, T.bg.g, T.bg.b, min(1, max(0.1, alpha)))
		tint:SetColorTexture(T.panel.r, T.panel.g, T.panel.b, 0.6)
		outer:SetColor(0, 0, 0, 1)
		outer.Fit()
		rule:SetColorTexture(0, 0, 0, 1)
		rule:SetHeight(Px(f))
		title:SetText(o.title[1] .. " " .. Hex(T.accent) .. o.title[2] .. "|r")
	end)

	local logo = f:CreateTexture(nil, "ARTWORK")
	logo:SetSize(32, 32)
	logo:SetPoint("LEFT", f, "TOPLEFT", PAD, -HEADER / 2)
	logo:SetTexture(o.icon or UI.ICON)
	logo:SetTexCoord(0.07, 0.93, 0.07, 0.93)
	title:SetPoint("TOPLEFT", logo, "TOPRIGHT", 10, 1)
	local close = Button(f, "x", 24, 24, function()
		if InCombatLockdown() and o.combatLocked then return ns.Print("can't close this window in combat.") end
		f:Hide()
	end)
	close:SetPoint("RIGHT", f, "TOPRIGHT", -8, -HEADER / 2)
	local anchor = close
	if o.onCog then
		local cog = Button(f, "", 24, 24, o.onCog, false, "Settings")
		cog:SetPoint("RIGHT", close, "LEFT", -6, 0)
		Icon(cog, "cog", 14):SetPoint("CENTER")
		anchor = cog
		f.cog = cog
	end
	f.close, f.title = close, title
	f.subtitle = Text(f, 11, "muted", false, "LEFT")
	f.subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -2)
	f.subtitle:SetPoint("RIGHT", anchor, "LEFT", -10, 0)
	f.subtitle:SetWordWrap(false)
	f.footLeft = Text(f, 10, "muted", false, "LEFT")
	f.footLeft:SetPoint("BOTTOMLEFT", PAD + 2, 6)
	f.footRight = Text(f, 10, "muted", false, "RIGHT")
	f.footRight:SetPoint("BOTTOMRIGHT", -PAD - 2, 6)
	return f
end

-- A button that needs a second click within a few seconds to fire.
function UI.Arm(btn, armedText, restText, onConfirm)
	if btn.armed then
		btn.armed = nil
		btn:SetText(restText)
		return onConfirm()
	end
	btn.armed = true
	btn:SetText(armedText)
	C_Timer.After(3, function()
		if btn.armed then btn.armed = nil; btn:SetText(restText) end
	end)
end

-- A tooltip on any mouse-enabled frame; text is a string or a function
-- returning one (nil = no tooltip).
function UI.Tip(frame, text, anchor)
	frame:HookScript("OnEnter", function(self)
		local t = text
		if type(t) == "function" then t = t(self) end
		if not t or t == "" then return end
		GameTooltip:SetOwner(self, anchor or "ANCHOR_TOP")
		GameTooltip:SetText(t, 1, 1, 1, 1, true)
		GameTooltip:Show()
	end)
	frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

--==========================================================================
--  SLIDER
--==========================================================================

-- A slider with a value box.
-- o = { min, max, step, get, set, format = function(v) return text end,
--       live (default true; false = set() only when the mouse is released,
--       which a scale slider needs because the track moves under the cursor),
--       boxWidth }
-- A live slider being dragged calls set() at most once every LIVE_EVERY
-- seconds and once more on release: a setting change repaints every window,
-- too much to do every frame. The thumb and box follow the cursor every frame.
local LIVE_EVERY = 0.1
function UI.Slider(parent, width, o)
	local BOX_W, RAIL_H, THUMB = o.boxWidth or 54, 4, 14
	local trackW = max(20, width - BOX_W - 10)
	local s = CreateFrame("Frame", nil, parent)
	s:SetSize(width, 22)
	s.min, s.max, s.step = o.min or 0, o.max or 1, o.step or 1

	local track = CreateFrame("Frame", nil, s)
	track:SetSize(trackW, THUMB + 4)
	track:SetPoint("LEFT")
	track:EnableMouse(true)
	local rail = track:CreateTexture(nil, "BACKGROUND")
	rail:SetPoint("LEFT")
	rail:SetPoint("RIGHT")
	rail:SetHeight(RAIL_H)
	local fill = track:CreateTexture(nil, "BORDER")
	fill:SetPoint("LEFT")
	fill:SetHeight(RAIL_H)
	local thumb = track:CreateTexture(nil, "ARTWORK")
	local N = Naowh()
	local knob = N and N.MEDIA and (N.MEDIA .. "toggle_knob.tga") or nil
	if knob then
		thumb:SetSize(THUMB, THUMB)
		thumb:SetTexture(knob, nil, nil, "TRILINEAR")
	else
		thumb:SetSize(8, THUMB)
	end

	local function Clamp(v)
		v = tonumber(v)
		if not v then return nil end
		local lo, hi, step = s.min, s.max, s.step
		if step and step > 0 then v = lo + floor((v - lo) / step + 0.5) * step end
		v = min(hi, max(lo, v))
		return floor(v * 10000 + 0.5) / 10000
	end
	local function Value() return Clamp(o.get()) or s.min end
	local function Label(v) return o.format and o.format(v) or tostring(v) end

	local box
	local function Show(v)
		local lo, hi = s.min, s.max
		local frac = hi > lo and (v - lo) / (hi - lo) or 0
		fill:SetWidth(max(1, frac * trackW))
		thumb:ClearAllPoints()
		thumb:SetPoint("CENTER", track, "LEFT", frac * trackW, 0)
		if not box:HasFocus() then box:SetText(Label(v)) end
	end

	box = UI.Field(s, BOX_W, 22, function(_, text)
		local v = Clamp((tostring(text):gsub("[^%d%.%-]", "")))
		if v ~= nil and v ~= Value() then o.set(v) end
	end)
	box:SetPoint("RIGHT")
	box:SetTextInsets(4, 4, 0, 0)
	box:SetJustifyH("CENTER")
	box:HookScript("OnEditFocusLost", function() s:Refresh() end)

	function s:Refresh() Show(s.preview or Value()) end
	function s:SetRange(lo, hi, step)
		self.min, self.max, self.step = lo, hi, step or self.step
		self:Refresh()
	end
	function s:SetDisabled(disabled)
		self.disabled = disabled and true or false
		self:SetAlpha(self.disabled and DISABLED_ALPHA or 1)
		box:SetDisabled(self.disabled)
	end

	local function FromCursor()
		local left = track:GetLeft()
		if not left then return end
		local cx = GetCursorPosition() / max(track:GetEffectiveScale(), 0.01)
		local frac = min(1, max(0, (cx - left) / trackW))
		local v = Clamp(s.min + frac * (s.max - s.min))
		if v == nil then return end
		if v ~= s.preview then
			s.preview = v
			Show(v)
		end
		if o.live ~= false and GetTime() - s.setAt >= LIVE_EVERY and v ~= Value() then
			s.setAt = GetTime()
			o.set(v)
		end
	end
	local function EndDrag()
		if not s.dragging then return end
		s.dragging = nil
		track:SetScript("OnUpdate", nil)
		local v = s.preview
		s.preview = nil
		if v ~= nil and v ~= Value() then o.set(v) end
		s:Refresh()
	end
	local function Drag()
		if not IsMouseButtonDown("LeftButton") then return EndDrag() end
		FromCursor()
	end
	track:SetScript("OnMouseDown", function()
		if s.disabled then return end
		box:ClearFocus()
		s.dragging, s.setAt = true, -math.huge
		FromCursor()
		track:SetScript("OnUpdate", Drag)
	end)
	track:SetScript("OnMouseUp", EndDrag)
	track:SetScript("OnHide", EndDrag)
	track:EnableMouseWheel(true)
	track:SetScript("OnMouseWheel", function(_, delta)
		if s.disabled or s.dragging then return end
		local v = Clamp(Value() + delta * s.step)
		if v ~= nil and v ~= Value() then o.set(v) end
		s:Refresh()
	end)

	s.track, s.box, s.thumb = track, box, thumb
	Paint(function(T)
		rail:SetColorTexture(T.line.r, T.line.g, T.line.b, 1)
		fill:SetColorTexture(T.accent.r, T.accent.g, T.accent.b, 1)
		if knob then thumb:SetVertexColor(T.fg.r, T.fg.g, T.fg.b, 1) else thumb:SetColorTexture(T.fg.r, T.fg.g, T.fg.b, 1) end
		s:Refresh()
	end)
	return s
end

--==========================================================================
--  TABS
--==========================================================================

-- A tab strip. tabs = { { key, text }, ... }; onSelect(key) runs when the
-- selection changes. o = { width (tabs share it evenly), height, tabWidth, gap }.
-- Without o.width each tab is as wide as its text.
function UI.Tabs(parent, tabs, onSelect, o)
	o = o or {}
	local h, gap = o.height or 26, o.gap or 4
	local strip = CreateFrame("Frame", nil, parent)
	strip.buttons, strip.order = {}, {}

	local function Layout()
		local n, x = #strip.order, 0
		local even = o.width and floor((o.width - gap * (n - 1)) / n)
		for i, key in ipairs(strip.order) do
			local b = strip.buttons[key]
			local w = even or o.tabWidth or max(48, floor((b.label:GetStringWidth() or 0) + 0.5) + 22)
			if even and i == n then w = o.width - (even + gap) * (n - 1) end
			b:SetWidth(w)
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", x, 0)
			x = x + w + gap
		end
		strip:SetSize(max(1, x - gap), h)
	end

	for _, t in ipairs(tabs) do
		local key = t[1]
		local b = Button(strip, t[2], 10, h, function() strip:Select(key) end, false, t[3])
		strip.buttons[key] = b
		strip.order[#strip.order + 1] = key
	end

	-- silent: don't call onSelect (used when restoring a saved tab).
	function strip:Select(key, silent)
		if not self.buttons[key] then return false end
		local changed = self.selected ~= key
		self.selected = key
		for k, b in pairs(self.buttons) do
			b.primary = k == key
			ButtonRest(b)
		end
		if changed and not silent and onSelect then onSelect(key) end
		return true
	end
	function strip:Selected() return self.selected end
	function strip:SetText(key, text)
		local b = self.buttons[key]
		if b then b:SetText(text); if not o.width then Layout() end end
	end
	function strip:SetTabDisabled(key, disabled)
		local b = self.buttons[key]
		if b then b:SetDisabled(disabled) end
	end

	Paint(Layout)
	if tabs[1] then strip:Select(tabs[1][1], true) end
	return strip
end

--==========================================================================
--  SCROLL LIST
--==========================================================================

-- A mouse-wheel scroll area with pooled, striped rows.
-- o = { template (e.g. "SecureActionButtonTemplate": rows become Buttons),
--       build = function(row, i) end  (adds the row's own parts, once),
--       gap, stripes (default true), highlight, step (wheel distance),
--       refresh = function(list) end  (re-fill after combat, see below) }
--
-- COMBAT RULE: rows made from a secure template (and the scroll child that
-- holds them) can't be shown, hidden, created, re-anchored or scrolled in
-- combat. In combat list:Row(i) returns only rows that already exist,
-- list:SetCount() does nothing, list:Update() repaints the rows on screen
-- with their old item (inCombat = true) and the list re-fills itself when
-- combat ends. paint() must not touch secure attributes when inCombat.
function UI.ScrollList(parent, rowHeight, o)
	o = o or {}
	local gap = o.gap or 0
	local pitch = rowHeight + gap
	local secure = o.secure
	if secure == nil then secure = type(o.template) == "string" and o.template:find("Secure", 1, true) ~= nil end

	local list = CreateFrame("ScrollFrame", nil, parent)
	local child = CreateFrame("Frame", nil, list)
	child:SetSize(10, 1)
	list:SetScrollChild(child)
	list.child, list.rows, list.count, list.secure, list.rowHeight = child, {}, 0, secure and true or false, rowHeight
	list.empty = Text(list, 12, "muted", false, "CENTER")
	list.empty:SetPoint("CENTER")

	local function Locked() return list.secure and InCombatLockdown() end
	list.Locked = Locked

	local function Stripe(row, T)
		if row.stripe then row.stripe:SetColorTexture(T.fg.r, T.fg.g, T.fg.b, row.index % 2 == 0 and 0.025 or 0) end
	end

	local function MaxScroll() return max(0, (child:GetHeight() or 0) - (list:GetHeight() or 0)) end
	function list:ScrollTo(y)
		if Locked() then return false end
		self:SetVerticalScroll(min(MaxScroll(), max(0, y or 0)))
		return true
	end
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", function(self, delta)
		self:ScrollTo((self:GetVerticalScroll() or 0) - delta * (o.step or pitch * 2))
	end)
	list:SetScript("OnSizeChanged", function(self, w)
		if w and w > 0 and not Locked() then child:SetWidth(w) end
	end)

	-- Row i from the pool, created on first use. nil when it would have to be
	-- created in combat (secure lists only).
	function list:Row(i)
		local row = self.rows[i]
		if row then return row end
		if Locked() then return nil end
		if o.template then
			row = CreateFrame("Button", nil, child, o.template)
			row:RegisterForClicks("AnyUp", "AnyDown")
		else
			row = CreateFrame("Frame", nil, child)
		end
		row.index = i
		row:SetHeight(rowHeight)
		row:SetPoint("TOPLEFT", 0, -(i - 1) * pitch)
		row:SetPoint("RIGHT", child, "RIGHT")
		if o.stripes ~= false then
			row.stripe = row:CreateTexture(nil, "BACKGROUND")
			row.stripe:SetAllPoints()
			Stripe(row, Theme())
		end
		if o.highlight then
			row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
			row.highlight:SetAllPoints()
			local a = Theme().accent
			row.highlight:SetColorTexture(a.r, a.g, a.b, 0.10)
		end
		row:Hide()
		self.rows[i] = row
		if o.build then o.build(row, i) end
		return row
	end

	-- Shows the first n rows and hides the rest. false (and list.dirty) when
	-- it has to wait for combat to end.
	function list:SetCount(n)
		if Locked() then
			self.dirty = true
			return false
		end
		local w = self:GetWidth()
		if w and w > 0 then child:SetWidth(w) end
		for i = 1, #self.rows do self.rows[i]:SetShown(i <= n) end
		child:SetHeight(max(1, n * pitch - gap))
		self.count = n
		self:ScrollTo(self:GetVerticalScroll() or 0)
		self.empty:SetShown(n == 0)
		return true
	end

	local function AfterCombat()
		if not list.dirty then return end
		list.dirty = nil
		if o.refresh then o.refresh(list) elseif list.items then list:Update(list.items, list.paint) end
	end

	-- Fills the list: paint(row, item, i, inCombat) for every item. Returns
	-- false when (part of) it had to wait for combat to end.
	function list:Update(items, paint)
		self.items, self.paint = items, paint
		if Locked() then
			self.dirty = true
			for i = 1, #self.rows do
				local row = self.rows[i]
				if row.item ~= nil and row:IsShown() then paint(row, row.item, i, true) end
			end
			UI.AfterCombat(self, AfterCombat)
			return false
		end
		self.dirty = nil
		for i = 1, #items do
			local row = self:Row(i)
			row.item = items[i]
			paint(row, items[i], i, false)
		end
		for i = #items + 1, #self.rows do self.rows[i].item = nil end
		return self:SetCount(#items)
	end

	function list:SetEmptyText(text) self.empty:SetText(text or "") end

	Paint(function(T)
		for i = 1, #list.rows do
			local row = list.rows[i]
			Stripe(row, T)
			if row.highlight then row.highlight:SetColorTexture(T.accent.r, T.accent.g, T.accent.b, 0.10) end
		end
	end)
	return list
end

--==========================================================================
--  STEP PIPS
--==========================================================================

-- A row of small squares, one per step. States: "done" (green), "current"
-- (accent), "pending" (line), "bad" (red). o = { gap, onClick = function(i,
-- button, pips) end, tip = function(i, state, pips) return text end }.
-- Pips only take the mouse when they have an onClick or a tip, so on a list
-- row without either the clicks fall through to the row.
function UI.Pips(parent, count, size, o)
	o = o or {}
	size = size or 8
	local gap = o.gap or 3
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(count * size + (count - 1) * gap, size)
	f.pips, f.states, f.count = {}, {}, count
	f.onClick, f.tip = o.onClick, o.tip

	local function Colour(state, T)
		if state == "done" then return UI.GOOD, 1 end
		if state == "current" then return T.accent, 1 end
		if state == "bad" then return UI.BAD, 1 end
		return T.line, 0.9
	end
	local function PaintPip(p, T)
		local c, a = Colour(f.states[p.index], T)
		p.fill:SetColorTexture(c.r, c.g, c.b, a)
		if p.hover and f.onClick then p.border:SetColor(T.fg.r, T.fg.g, T.fg.b, 1) else p.border:SetColor(0, 0, 0, 0.9) end
		p.border.Fit()
	end

	for i = 1, count do
		local p = CreateFrame("Button", nil, f)
		p.index = i
		p:SetSize(size, size)
		p:SetPoint("LEFT", (i - 1) * (size + gap), 0)
		p.fill = p:CreateTexture(nil, "ARTWORK")
		p.fill:SetAllPoints()
		p.border = Border(p, "OVERLAY")
		p:RegisterForClicks("AnyUp")
		p:SetScript("OnClick", function(_, button)
			if not f.onClick then return end
			Click()
			f.onClick(i, button, f)
		end)
		p:SetScript("OnEnter", function(self)
			self.hover = true
			PaintPip(self, Theme())
			local text = f.tip
			if type(text) == "function" then text = text(i, f.states[i] or "pending", f) end
			if text and text ~= "" then
				GameTooltip:SetOwner(self, "ANCHOR_TOP")
				GameTooltip:SetText(text, 1, 1, 1, 1, true)
				GameTooltip:Show()
			end
		end)
		p:SetScript("OnLeave", function(self)
			self.hover = nil
			PaintPip(self, Theme())
			GameTooltip:Hide()
		end)
		f.pips[i] = p
	end

	local function Mouse()
		local on = (f.onClick or f.tip) and true or false
		for i = 1, count do f.pips[i]:EnableMouse(on) end
	end

	-- states: an array of state names, or a number n = "the step needed next":
	-- pips before n are done, n is current, the rest pending (n > count: all done).
	function f:Set(states)
		if type(states) == "number" then
			local n = states
			states = {}
			for i = 1, count do states[i] = i < n and "done" or (i == n and "current" or "pending") end
		end
		self.states = states or {}
		local T = Theme()
		for i = 1, count do PaintPip(self.pips[i], T) end
	end
	function f:OnClick(fn) self.onClick = fn; Mouse() end
	function f:SetTip(tip) self.tip = tip; Mouse() end

	Mouse()
	Paint(function(T) for i = 1, count do PaintPip(f.pips[i], T) end end)
	return f
end

--==========================================================================
--  MULTI-LINE FIELD
--==========================================================================

-- A wrapping edit box for message templates. Chat lines can't hold line
-- breaks, so Enter commits (like UI.Field) and pasted breaks become spaces.
-- onCommit(field, text) on Enter or focus loss; Esc reverts to get().
-- o = { counter (show "n / limit"), limit (default 255),
--       count = function(text) return n end (default: bytes of the text),
--       onChange = function(text) end (while typing), maxLetters }
function UI.MultiLineField(parent, w, h, onCommit, get, o)
	o = o or {}
	local limit = o.limit or 255
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(w, h)
	f:EnableMouse(true)
	if f.SetClipsChildren then f:SetClipsChildren(true) end
	f.bg = f:CreateTexture(nil, "BACKGROUND")
	f.bg:SetAllPoints()
	f.border = Border(f)

	local edit = CreateFrame("EditBox", nil, f)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetMaxLetters(o.maxLetters or 500)
	edit:SetPoint("TOPLEFT", 8, -6)
	edit:SetPoint("BOTTOMRIGHT", -8, o.counter and 18 or 6)
	edit:SetJustifyH("LEFT")
	f.edit = edit
	if o.counter then
		f.counter = Text(f, 10, nil, false, "RIGHT")
		f.counter:SetPoint("BOTTOMRIGHT", -6, 4)
	end

	local function Rest()
		local c = edit:HasFocus() and Theme().accent or Theme().line
		f.border:SetColor(c.r, c.g, c.b, 1)
	end
	local function Count()
		if not f.counter then return end
		local text = edit:GetText() or ""
		local n = o.count and o.count(text) or #text
		f.counter:SetText(format("%d / %d", n, limit))
		SetRGB(f.counter, n > limit and UI.BAD or Theme().muted)
	end
	f.UpdateCounter = Count

	f:SetScript("OnMouseDown", function() if not f.disabled then edit:SetFocus() end end)
	edit:SetScript("OnEscapePressed", function(self)
		self.cancel = true
		self:ClearFocus()
	end)
	edit:SetScript("OnEnterPressed", edit.ClearFocus)
	edit:SetScript("OnEditFocusGained", Rest)
	edit:SetScript("OnEditFocusLost", function(self)
		if self.cancel then
			self.cancel = nil
			f:Refresh()
		elseif not self.committing then
			self.committing = true
			onCommit(f, self:GetText() or "")
			self.committing = nil
		end
		Rest()
	end)
	edit:SetScript("OnTextChanged", function(self, user)
		local text = self:GetText() or ""
		if text:find("[\r\n]") then
			self:SetText((text:gsub("[\r\n]+", " ")))
			return
		end
		Count()
		if user and o.onChange then o.onChange(text) end
	end)

	function f:GetText() return edit:GetText() or "" end
	function f:SetText(text) edit:SetText(tostring(text or "")); Count() end
	function f:Refresh()
		if get and not edit:HasFocus() then edit:SetText(tostring(get() or "")) end
		Count()
	end
	function f:SetDisabled(disabled)
		self.disabled = disabled and true or false
		edit:SetEnabled(not self.disabled)
		self:SetAlpha(self.disabled and DISABLED_ALPHA or 1)
		if self.disabled then edit:ClearFocus() end
	end

	Paint(function(T)
		edit:SetFont(FontPath(false), 12, "")
		SetRGB(edit, T.fg)
		f.bg:SetColorTexture(T.bg.r, T.bg.g, T.bg.b, 0.9)
		Rest()
		f.border.Fit()
		Count()
	end)
	f:Refresh()
	return f
end
