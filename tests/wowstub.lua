-- A small stand-in for the WoW client: enough API to load the addon with the
-- real Ace3 libraries and drive it from tests. Everything a test can steer
-- lives in the global table WoW (state, sent chat, events, timers).
local WoW = { sent = {}, addonMessages = {}, printed = {}, errors = {}, frames = {}, clock = 1000, wall = 1700000000 }
_G.WoW = WoW

WoW.state = {
	combat = false, inInstance = false, inRaid = false, inGroup = false, loggedIn = false,
	zone = "Stonetalon Mountains", mapID = 1442, mouseDown = false, shift = false,
	units = {
		player = { name = "Pytte", surname = "Soulreaper", class = "WARLOCK", faction = "Alliance", level = 60 },
	},
	channels = { { 1, "General - Stonetalon Mountains" }, { 2, "Trade - City" } },
	items = {},          -- item id -> count
	unitQuests = {},     -- unit -> { [questID] = true }
	money = 0,
}
local S = WoW.state

-- A value that behaves like a "secret": any use of it raises an error.
local function Boom() error("attempt to use a secret value", 2) end
WoW.SECRET = setmetatable({}, { __index = Boom, __newindex = Boom, __concat = Boom, __lt = Boom, __le = Boom,
	__add = Boom, __sub = Boom, __len = Boom, __call = Boom, __tostring = function() return "<secret>" end })
function issecretvalue(v) return rawequal(v, WoW.SECRET) end

--==========================================================================
--  Lua globals WoW adds
--==========================================================================

local function noop() end
format, strmatch, strfind, strsub, strlower, strupper, strlen, strrep, gsub, strbyte, strchar, strrev, gmatch =
	string.format, string.match, string.find, string.sub, string.lower, string.upper, string.len, string.rep,
	string.gsub, string.byte, string.char, string.reverse, string.gmatch
tinsert, tremove, tconcat, sort = table.insert, table.remove, table.concat, table.sort
floor, ceil, min, max, abs, random, mod = math.floor, math.ceil, math.min, math.max, math.abs, math.random, math.fmod
function wipe(t) for k in pairs(t) do t[k] = nil end return t end
table.wipe = wipe
function tContains(t, v) for _, x in pairs(t) do if x == v then return true end end return false end
function strtrim(s, chars)
	chars = chars or " \t\r\n"
	local set = "[" .. chars:gsub("[%]%^%-%%]", "%%%0") .. "]"
	return (s:gsub("^" .. set .. "+", ""):gsub(set .. "+$", ""))
end
function strsplit(sep, s, limit)
	local out, pos = {}, 1
	while true do
		local a, b = s:find(sep, pos, true)
		if not a or (limit and #out + 1 >= limit) then out[#out + 1] = s:sub(pos); break end
		out[#out + 1] = s:sub(pos, a - 1)
		pos = b + 1
	end
	return unpack(out)
end
function strjoin(sep, ...) return table.concat({ ... }, sep) end
function tostringall(...)
	local out = {}
	for i = 1, select("#", ...) do out[i] = tostring((select(i, ...))) end
	return unpack(out, 1, select("#", ...))
end
function GetTime() return WoW.clock end
function time() return WoW.wall end
function GetServerTime() return WoW.wall end
function date(fmt, t) return os.date(fmt, t or WoW.wall) end
function debugstack() return debug.traceback() end
function debugprofilestop() return WoW.clock * 1000 end
local errorHandler = function(err)
	WoW.errors[#WoW.errors + 1] = tostring(err)
end
function geterrorhandler() return errorHandler end
function seterrorhandler(fn) errorHandler = fn end
function securecallfunction(fn, ...) return fn(...) end
securecall = securecallfunction
function issecurevariable() return false end
function hooksecurefunc(a, b, c)
	local tbl, name, hook = _G, a, b
	if type(a) == "table" then tbl, name, hook = a, b, c end
	local orig = tbl[name]
	tbl[name] = function(...)
		local r = { orig(...) }
		hook(...)
		return unpack(r)
	end
end
function print(...)
	local parts = {}
	for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
	WoW.printed[#WoW.printed + 1] = table.concat(parts, " ")
end

--==========================================================================
--  Frames
--==========================================================================

local events = {}   -- event -> { frame = true }
local Frame = {}
local frameMeta
frameMeta = {
	__index = function(_, k)
		local v = Frame[k]
		if v ~= nil then return v end
		if type(k) ~= "string" or not k:find("^[A-Z]") then return nil end
		if k:find("^Get") then return function() return 0 end end
		if k:find("^Is") or k:find("^Has") or k:find("^Can") or k:find("^Does") then return function() return false end end
		if k:find("^Set") or k:find("^Clear") or k:find("^Enable") or k:find("^Disable") or k:find("^Register")
			or k:find("^Unregister") or k:find("^Start") or k:find("^Stop") or k:find("^Add") or k:find("^Raise")
			or k:find("^Lower") or k:find("^Lock") or k:find("^Unlock") or k:find("^Play") or k:find("^Finish")
			or k:find("^Pause") or k:find("^Apply") or k:find("^Insert") or k:find("^Highlight") then
			return noop
		end
		return nil
	end,
}

local function NewObject(kind, name, parent)
	local o = setmetatable({ __kind = kind, __name = name, __parent = parent, __shown = true, __scripts = {},
		__attrs = {}, __w = 0, __h = 0, __text = "", __points = {}, __scale = 1, __kids = {} }, frameMeta)
	if parent and rawget(parent, "__kids") then parent.__kids[#parent.__kids + 1] = o end
	return o
end

function Frame:GetObjectType() return self.__kind end
function Frame:IsObjectType(kind) return self.__kind == kind end
function Frame:GetName() return self.__name end
function Frame:GetParent() return self.__parent end
function Frame:SetParent(p) self.__parent = p end
function Frame:GetChildren() return unpack(self.__kids) end
function Frame:GetNumChildren() return #self.__kids end
function Frame:SetScript(kind, fn) self.__scripts[kind] = fn end
function Frame:GetScript(kind) return self.__scripts[kind] end
function Frame:HasScript() return true end
function Frame:HookScript(kind, fn)
	local old = self.__scripts[kind]
	self.__scripts[kind] = old and function(...) old(...); fn(...) end or fn
end
function Frame:Run(kind, ...)
	local fn = self.__scripts[kind]
	if fn then return fn(self, ...) end
end
function Frame:Show()
	local was = self.__shown
	self.__shown = true
	if not was then self:Run("OnShow") end
end
function Frame:Hide()
	local was = self.__shown
	self.__shown = false
	if was then self:Run("OnHide") end
end
function Frame:SetShown(on) if on then self:Show() else self:Hide() end end
function Frame:IsShown() return self.__shown end
function Frame:IsVisible()
	local f = self
	while f do
		if not f.__shown then return false end
		f = f.__parent
	end
	return true
end
function Frame:SetSize(w, h) self.__w, self.__h = w or 0, h or 0 end
function Frame:SetWidth(w) self.__w = w or 0 end
function Frame:SetHeight(h) self.__h = h or 0 end
function Frame:GetWidth() return self.__w end
function Frame:GetHeight() return self.__h end
function Frame:GetSize() return self.__w, self.__h end
function Frame:SetScale(s) self.__scale = s end
function Frame:GetScale() return self.__scale end
function Frame:GetEffectiveScale() return 1 end
function Frame:SetAlpha(a) self.__alpha = a end
function Frame:GetAlpha() return self.__alpha or 1 end
function Frame:SetPoint(...) self.__points[#self.__points + 1] = { ... } end
function Frame:ClearAllPoints() self.__points = {} end
function Frame:GetNumPoints() return #self.__points end
function Frame:GetPoint(i)
	local p = self.__points[i or 1]
	if not p then return nil end
	return p[1], UIParent, p[1], 0, 0
end
function Frame:SetText(t)
	self.__text = t == nil and "" or tostring(t)
	if self.__kind == "EditBox" then self:Run("OnTextChanged", false) end
end
function Frame:GetText() return self.__text end
function Frame:SetFormattedText(fmt, ...) self.__text = string.format(fmt, ...) end
function Frame:GetStringWidth() return #tostring(self.__text) * 6 end
function Frame:SetFocus()
	if self.__focus then return end
	self.__focus = true
	self:Run("OnEditFocusGained")
end
function Frame:ClearFocus()
	if not self.__focus then return end
	self.__focus = false
	self:Run("OnEditFocusLost")
end
function Frame:HasFocus() return self.__focus or false end
function Frame:SetEnabled(on) self.__enabled = on and true or false end
function Frame:IsEnabled() return self.__enabled ~= false end
function Frame:SetAttribute(k, v)
	if WoW.state.combat and self.__secure then error("SetAttribute on a secure frame in combat", 2) end
	self.__attrs[k] = v
end
function Frame:GetAttribute(k) return self.__attrs[k] end
function Frame:SetVerticalScroll(v) self.__scroll = v end
function Frame:GetVerticalScroll() return self.__scroll or 0 end
function Frame:SetScrollChild(c) self.__scrollChild = c end
function Frame:GetScrollChild() return self.__scrollChild end
function Frame:CreateTexture(name) return NewObject("Texture", name, self) end
function Frame:CreateFontString(name) return NewObject("FontString", name, self) end
function Frame:CreateMaskTexture(name) return NewObject("MaskTexture", name, self) end
function Frame:CreateAnimationGroup(name) return NewObject("AnimationGroup", name, self) end
function Frame:CreateAnimation(kind) return NewObject(kind or "Animation", nil, self) end
function Frame:RegisterEvent(event)
	events[event] = events[event] or {}
	events[event][self] = true
	return true
end
-- RegisterUnitEvent(event, unit1, unit2): the client delivers the event only
-- when its first argument is one of those units.
function Frame:RegisterUnitEvent(event, ...)
	local units = {}
	for i = 1, select("#", ...) do units[select(i, ...)] = true end
	events[event] = events[event] or {}
	events[event][self] = units
	return true
end
function Frame:UnregisterEvent(event) if events[event] then events[event][self] = nil end end
function Frame:UnregisterAllEvents() for _, set in pairs(events) do set[self] = nil end end
function Frame:IsEventRegistered(event) return events[event] and events[event][self] or false end
function Frame:Click(button, down)
	self:Run("PreClick", button or "LeftButton", down or false)
	self:Run("OnClick", button or "LeftButton", down or false)
	self:Run("PostClick", button or "LeftButton", down or false)
end

function CreateFrame(kind, name, parent, template)
	local f = NewObject(kind or "Frame", name, parent)
	f.__template = template
	f.__secure = type(template) == "string" and template:find("Secure", 1, true) ~= nil
	if name then _G[name] = f end
	WoW.frames[#WoW.frames + 1] = f
	return f
end

UIParent = CreateFrame("Frame", "UIParent")
UIParent:SetSize(1920, 1080)
WorldFrame = CreateFrame("Frame", "WorldFrame")
Minimap = CreateFrame("Frame", "Minimap")
Minimap:SetSize(140, 140)
GameTooltip = CreateFrame("GameTooltip", "GameTooltip")
ChatFrame1 = CreateFrame("Frame", "ChatFrame1")
DEFAULT_CHAT_FRAME = ChatFrame1
function ChatFrame1:AddMessage(msg) WoW.printed[#WoW.printed + 1] = tostring(msg) end
SELECTED_CHAT_FRAME = ChatFrame1
UISpecialFrames = {}
SlashCmdList = {}
hash_SlashCmdList = {}

-- Sends a game event to every frame registered for it (a unit registration
-- only when the first argument is its unit) and returns how many it woke.
function WoW.Fire(event, ...)
	local set = events[event]
	if not set then return 0 end
	local unit = ...
	local list = {}
	for frame, units in pairs(set) do
		if units == true or units[unit] then list[#list + 1] = frame end
	end
	for _, frame in ipairs(list) do frame:Run("OnEvent", event, ...) end
	return #list
end

function WoW.SetCombat(on)
	if S.combat == on then return end
	S.combat = on
	WoW.Fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
end

--==========================================================================
--  Timers
--==========================================================================

local timers = {}
local function AddTimer(delay, fn, repeats)
	local t = { at = WoW.clock + delay, delay = delay, fn = fn, repeats = repeats }
	function t:Cancel() self.cancelled = true end
	function t:IsCancelled() return self.cancelled or false end
	timers[#timers + 1] = t
	return t
end
C_Timer = {
	After = function(delay, fn) AddTimer(delay, fn) end,
	NewTimer = function(delay, fn) return AddTimer(delay, fn) end,
	NewTicker = function(delay, fn, n) return AddTimer(delay, fn, n or math.huge) end,
}

-- Moves the clock forward, running timers and OnUpdate scripts on the way.
function WoW.Advance(seconds, step)
	step = step or 0.5
	local target = WoW.clock + seconds
	while WoW.clock < target do
		local dt = math.min(step, target - WoW.clock)
		WoW.clock = WoW.clock + dt
		WoW.wall = WoW.wall + dt
		local due = {}
		for _, t in ipairs(timers) do
			if not t.cancelled and t.at <= WoW.clock then due[#due + 1] = t end
		end
		for _, t in ipairs(due) do
			if not t.cancelled then
				if t.repeats and t.repeats > 1 then
					t.repeats = t.repeats - 1
					t.at = t.at + t.delay
				else
					t.cancelled = true
				end
				t.fn(t)
			end
		end
		for i = #timers, 1, -1 do if timers[i].cancelled then table.remove(timers, i) end end
		for i = 1, #WoW.frames do
			local f = WoW.frames[i]
			if f.__scripts.OnUpdate and f:IsVisible() then f.__scripts.OnUpdate(f, dt) end
		end
	end
end

--==========================================================================
--  Game API
--==========================================================================

Enum = {}
WOW_PROJECT_ID, WOW_PROJECT_MAINLINE, WOW_PROJECT_CLASSIC = 2, 1, 2
STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"
SOUNDKIT = { U_CHAT_SCROLL_BUTTON = 1, TELL_MESSAGE = 2, MAP_PING = 3, LOOT_WINDOW_COIN_SOUND = 4, RAID_WARNING = 5 }
RAID_CLASS_COLORS = {
	WARLOCK = { r = 0.53, g = 0.53, b = 0.93 }, MAGE = { r = 0.25, g = 0.78, b = 0.92 },
	WARRIOR = { r = 0.78, g = 0.61, b = 0.43 }, PRIEST = { r = 1, g = 1, b = 1 },
}
ERR_TRADE_COMPLETE = "Trade complete."
function PlaySound(id) WoW.lastSound = id end
function GetLocale() return "enUS" end
function GetRealmName() return "Forever" end
function GetNormalizedRealmName() return "Forever" end
function GetCurrentRegion() return 3 end
function GetCurrentRegionName() return "EU" end
function GetBuildInfo() return "1.16.0", "60001", "Dec 1 2026", 16001 end
function GetFramerate() return 60 end
function IsLoggedIn() return S.loggedIn end
function InCombatLockdown() return S.combat end
function UnitAffectingCombat() return S.combat end
function IsInInstance() return S.inInstance, S.inInstance and "party" or "none" end
function IsInRaid() return S.inRaid end
function IsInGroup() return S.inGroup or S.inRaid end
function IsInGuild() return false end
function IsShiftKeyDown() return S.shift end
function IsControlKeyDown() return false end
function IsAltKeyDown() return false end
function IsMouseButtonDown() return S.mouseDown end
function GetCursorPosition() return S.cursorX or 0, S.cursorY or 0 end
function GetRealZoneText() return S.zone end
function GetZoneText() return S.zone end
function GetMoney() return S.money end
function GetNumGroupMembers()
	local n = 0
	for unit in pairs(S.units) do if unit ~= "player" then n = n + 1 end end
	return (S.inGroup or S.inRaid) and n + 1 or 0
end
function UnitExists(unit) return S.units[unit] ~= nil end
function UnitName(unit)
	local u = S.units[unit]
	if not u then return nil end
	return u.name, u.surname
end
UnitFullName = UnitName
function UnitClass(unit)
	local u = S.units[unit]
	if not u then return nil end
	return u.class, u.class, 1
end
function UnitRace(unit) return "Human", "Human", 1 end
function UnitFactionGroup(unit)
	local u = S.units[unit]
	if not u then return nil end
	return u.faction, u.faction
end
function UnitLevel(unit) local u = S.units[unit]; return u and u.level or 0 end
function UnitGUID(unit) return S.units[unit] and ("Player-1-" .. unit) or nil end
function UnitIsUnit(a, b) return S.units[a] ~= nil and S.units[a] == S.units[b] end
function UnitIsConnected(unit) return S.units[unit] ~= nil end
function UnitInRaid(unit) return S.inRaid and S.units[unit] ~= nil end
function UnitInParty(unit) return S.inGroup and S.units[unit] ~= nil end
function GetChannelName(name)
	for _, c in ipairs(S.channels) do
		if c[1] == name or c[2] == name then return c[1], c[2], 0 end
	end
	return 0, nil, 0
end
function GetChannelList()
	local out = {}
	for _, c in ipairs(S.channels) do
		out[#out + 1] = c[1]; out[#out + 1] = c[2]; out[#out + 1] = false
	end
	return unpack(out)
end
function GetItemCount(id) return S.items[id] or 0 end
function GetAddOnMetadata(_, field) return WoW.toc and WoW.toc[field] or nil end

local function RecordChat(msg, chatType, language, target)
	WoW.sent[#WoW.sent + 1] = { msg = msg, chatType = chatType, target = target }
end
function SendChatMessage(...) return RecordChat(...) end
function SendAddonMessage(prefix, text, chatType, target)
	WoW.addonMessages[#WoW.addonMessages + 1] = { prefix = prefix, text = text, chatType = chatType, target = target }
	return true
end
C_ChatInfo = {
	SendChatMessage = function(...) return RecordChat(...) end,
	SendAddonMessage = function(...) SendAddonMessage(...); return 0 end,
	SendAddonMessageLogged = function(...) SendAddonMessage(...); return 0 end,
	RegisterAddonMessagePrefix = function() return true end,
	IsAddonMessagePrefixRegistered = function() return true end,
	InChatMessagingLockdown = function() return false end,
}
RegisterAddonMessagePrefix = C_ChatInfo.RegisterAddonMessagePrefix
C_AddOns = {
	GetAddOnMetadata = GetAddOnMetadata,
	IsAddOnLoaded = function(name) return WoW.loaded and WoW.loaded[name] or false end,
}
IsAddOnLoaded = C_AddOns.IsAddOnLoaded
C_Map = { GetBestMapForUnit = function() return S.mapID end }
C_QuestLog = {
	IsUnitOnQuest = function(unit, questID)
		local q = S.unitQuests[unit]
		if q == WoW.SECRET then return WoW.SECRET end
		if q == "error" then error("IsUnitOnQuest failed") end
		return q and q[questID] or false
	end,
	IsQuestFlaggedCompleted = function() return false end,
	IsOnQuest = function() return false end,
}
C_Spell = {
	GetSpellName = function(id) return id == 698 and "Ritual of Summoning" or ("Spell " .. tostring(id)) end,
	GetSpellTexture = function() return 136223 end,
}
C_Item = { GetItemCount = GetItemCount }
C_Container = { GetItemCooldown = function() return 0, 0, 1 end }
C_IncomingSummon = { IncomingSummonStatus = function() return 0 end }
C_PartyInfo = {
	InviteUnit = function(name) WoW.invited = WoW.invited or {}; WoW.invited[#WoW.invited + 1] = name end,
	ConvertToRaid = function() S.inRaid = true end,
}
InviteUnit = C_PartyInfo.InviteUnit
PixelUtil = { GetPixelToUIUnitFactor = function() return 1 end }
MenuUtil = { CreateContextMenu = function() end }
function GetCVar() return "1" end
function GetCVarBool() return false end
function GetMinimapShape() return "ROUND" end
function GetScreenWidth() return 1920 end
function GetScreenHeight() return 1080 end
function CreateColor(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function Mixin(obj, ...)
	for i = 1, select("#", ...) do
		for k, v in pairs((select(i, ...))) do obj[k] = v end
	end
	return obj
end
function CreateFromMixins(...) return Mixin({}, ...) end

--==========================================================================
--  Loading the addon
--==========================================================================

local function ReadFile(path)
	local f = assert(io.open(path, "rb"))
	local src = f:read("*a")
	f:close()
	if src:sub(1, 3) == "\239\187\191" then src = src:sub(4) end
	return src
end
WoW.ReadFile = ReadFile

-- Runs the addon's files in order with the shared (name, namespace)
-- arguments, then the login events. Returns the namespace.
function WoW.LoadAddon(name, files, toc)
	local ns = {}
	WoW.ns, WoW.toc = ns, toc or {}
	for i = 1, #files do
		local chunk, err = loadstring(ReadFile(files[i]), "@" .. files[i])
		if not chunk then error("syntax error: " .. tostring(err), 0) end
		chunk(name, ns)
	end
	WoW.loaded = { [name] = true }
	WoW.Fire("ADDON_LOADED", name)
	S.loggedIn = true
	WoW.Fire("PLAYER_LOGIN")
	WoW.Fire("PLAYER_ENTERING_WORLD", true, false)
	-- A fresh login leaves the service stopped; the tests serve customers, so
	-- it is started (test_running.lua covers the stopped side).
	if ns.db and ns.db.char then ns.db.char.running = true end
	return ns
end

--==========================================================================
--  Test helpers
--==========================================================================

local T = { results = {} }
WoW.T = T

local function Show(v)
	if type(v) == "string" then return string.format("%q", v) end
	if type(v) ~= "table" then return tostring(v) end
	local keys, parts = {}, {}
	for k in pairs(v) do keys[#keys + 1] = k end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
	for _, k in ipairs(keys) do parts[#parts + 1] = tostring(k) .. "=" .. Show(v[k]) end
	return "{" .. table.concat(parts, ", ") .. "}"
end
T.show = Show

local function Same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if not Same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

function T.ok(v, msg) if not v then error((msg or "expected a true value") .. ", got " .. Show(v), 2) end end
function T.no(v, msg) if v then error((msg or "expected nil/false") .. ", got " .. Show(v), 2) end end
function T.eq(got, want, msg)
	if not Same(got, want) then error((msg and msg .. ": " or "") .. "expected " .. Show(want) .. ", got " .. Show(got), 2) end
end
function T.near(got, want, eps, msg)
	if type(got) ~= "number" or math.abs(got - want) > (eps or 1e-6) then
		error((msg and msg .. ": " or "") .. "expected about " .. Show(want) .. ", got " .. Show(got), 2)
	end
end
function T.raises(fn, msg)
	if pcall(fn) then error(msg or "expected an error", 2) end
end

-- One test case; failures are collected, not thrown.
function T.test(name, fn)
	local before = #WoW.errors
	local ok, err = xpcall(fn, function(e) return tostring(e) .. "\n" .. debug.traceback("", 2) end)
	if ok and #WoW.errors > before then
		ok, err = false, "error handler called: " .. tostring(WoW.errors[#WoW.errors])
	end
	T.results[#T.results + 1] = { name = name, ok = ok, err = err }
end

function WoW.RunTest(path, name, ns)
	local chunk, err = loadstring(ReadFile(path), "@" .. path)
	if not chunk then error("syntax error: " .. tostring(err), 0) end
	chunk(name, ns, T)
end

-- Names from addon whispers pass through this (AceComm); Forever has no realms to strip.
function Ambiguate(name) return name end
