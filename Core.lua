-- Bag Lady - core: saved settings with profiles, one event dispatcher and one
-- callback bus for all modules, settings plumbing, names and group roster,
-- chat sending (with the click-gated queue) and slash commands.
-- CONTRACT.md lists everything modules may rely on.
local ADDON, ns = ...
local BL = LibStub("AceAddon-3.0"):NewAddon("BagLady", "AceConsole-3.0", "AceEvent-3.0", "AceComm-3.0", "AceSerializer-3.0")
local LDB     = LibStub("LibDataBroker-1.1", true)
local LDBIcon = LibStub("LibDBIcon-1.0", true)
ns.BL, ns.ADDON = BL, ADDON

local format, floor, max, min = string.format, math.floor, math.max, math.min
-- Values the client hides from addons (combat, encounters) are "secret";
-- comparing or doing math on them errors, so every reader checks first.
local issecret = issecretvalue or function() return false end
ns.issecret = issecret
function ns.IsSecret(v) return issecret(v) and true or false end
local SendChat = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage

ns.TAG = "|cff9482c9Bag Lady|r"
ns.COMM_PREFIX = "BagLady1"
ns.CHAT_LIMIT = 255
function ns.Print(msg) print(ns.TAG .. ": " .. tostring(msg)) end
function ns.Version() return (C_AddOns and C_AddOns.GetAddOnMetadata or GetAddOnMetadata)(ADDON, "Version") or "" end

-- Wall-clock seconds, the same on every account: all saved and synced
-- timestamps use this. GetTime() is only for timers within one session.
function ns.Now() return (GetServerTime and GetServerTime()) or time() end

--==========================================================================
--  SETTINGS
--==========================================================================

local function AdChannel(enabled, interval, name)
	return { enabled = enabled, interval = interval, set = "A", name = name }
end

ns.defaults = {
	profile = {
		-- General
		scale = 1,                -- main window scale (0.5 - 2)
		optionsScale = 1,         -- options window scale (0.5 - 2)
		locked = false,           -- main window can't be dragged (Shift + drag still moves it)
		compact = false,          -- main window without the summary card
		opacity = 0.97,           -- main window backdrop alpha (0.3 - 1)
		minimap = { hide = false },
		clickSound = true,        -- UI click sounds
		sounds = true,            -- alert sounds (new request, ad due, payment)
		openOnLogin = false,
		rows = 10,                -- visible customer rows in the main window (4 - 25)
		escClose = true,          -- Esc closes the main window (out of combat)
		loginMessage = true,
		pos = nil,                -- main window { point, relPoint, x, y }
		optionsPos = nil,         -- options window { point, relPoint, x, y }
		optionsTab = "General",   -- options tab shown last
		filter = "ALL",           -- main window tab: ALL, 0 (start), 1, 2, 3, 4, DONE
		-- Service
		service = {
			station = 0,          -- 0 = from the zone you are in, -1 = the start, 1-4 = fixed
			priceMode = "SUMMON", -- SUMMON (per summon), CHAIN (once for all four), TIP (no price)
			priceSummon = 50000,  -- copper per summon
			priceChain = 150000,  -- copper for the whole chain
			faction = "MINE",     -- customers accepted: MINE (your faction), ANY
			expiry = 120,         -- minutes without activity before a customer is dropped (0 = never)
			unpaidWarning = true, -- warn before summoning someone who hasn't paid
			autoRaid = true,      -- convert the party to a raid when it fills up
			clickers = "",        -- helper names, comma separated: always invited, never customers
			lowShards = 3,        -- soul shards at or below this count as "running low" (0 = no warning)
		},
		-- Requests
		requests = {
			enabled = true,
			keywords = "bag, sleeping bag, inv, invite, summon, 123",
			exact = false,        -- message must be just the keyword (otherwise: contains it as whole words)
			listen = { WHISPER = true, SAY = false, YELL = false, PARTY = true, RAID = true, GUILD = false, CHANNEL = false },
			stepNumbers = true,   -- "bag 3" / "3" sets the station the customer asks for
			autoInvite = true,
			autoAddGroup = true,  -- group members without Bag Lady are listed as customers
			unitMenu = true,      -- "add as customer" in players' right-click menus
			autoReply = true,
			replyCooldown = 60,   -- seconds between auto-replies to the same sender
			blacklist = "IGNORE", -- IGNORE (stay silent) or REPLY (send messages.blacklisted once)
		},
		-- Messages ({token} templates; an empty text sends nothing)
		messages = {
			ads = {
				A = {
					"Cozy Sleeping Bag summons! Skip the running: {price} per summon, {chain} for the whole chain. Whisper me \"{keyword}\".",
					"Sleeping Bag chain taxi - warlocks at every stop. Whisper \"{keyword}\" for an invite. {price} per summon.",
					"",
				},
				B = {
					"WTS Cozy Sleeping Bag summons, now at {zone}. Whisper \"{keyword}\" + your step.",
					"",
					"",
				},
			},
			reply = "Hi {name}! Sleeping Bag summons: {price} per summon or {chain} for the chain. Inviting you now - {queue} waiting.",
			invite = "Invite sent, {name}. Accept it and tell me which stop you need (start or 1-4).",
			queue = "You are number {pos} in the queue, {name}.",
			incoming = "Summoning you to {zone} now, {name} - accept the summon!",
			step = "You're at stop {station}, {name}: click the {object}. {instructions} Next stop: {next}.",
			clickers = "Summoning {name} - need 2 clicks on the portal please!",
			unpaid = "{name}: {owed} still open for your summons - trade me any time, thanks!",
			thanks = "Thanks {name}, got {paid}!",
			finished = "That was the last stop, {name} - enjoy your Cozy Sleeping Bag!",
			blacklisted = "",
		},
		-- Advertising (every public message is sent by your click)
		ads = {
			enabled = true,
			glow = true,          -- Advertise button lights up when a message is due
			sound = false,        -- play a sound when a message becomes due
			channels = {
				GENERAL = AdChannel(true, 300, "General"),
				TRADE   = AdChannel(false, 300, "Trade"),
				LFG     = AdChannel(false, 300, "LookingForGroup"),
				CUSTOM  = AdChannel(false, 300, ""),
				SAY     = AdChannel(false, 180),
				YELL    = AdChannel(false, 300),
				GUILD   = AdChannel(false, 900),
			},
		},
		-- Quest tracking sources
		quests = {
			unitQuest = true,     -- C_QuestLog.IsUnitOnQuest on group members
			naowh = true,         -- NaowhForever_Discovery "Share Quest Progress" messages
			questie = true,       -- Questie's remote quest logs
			attune = true,        -- Attune silent survey (completed steps)
			whisper = true,       -- step numbers customers whisper
			summonAdvance = true, -- a finished Ritual at station N marks N delivered
			interval = 10,        -- seconds between scans of the group
		},
		-- Sync between your own warlocks
		sync = {
			enabled = true,
			peers = "",           -- your other characters, comma separated
			key = "",             -- optional shared pass phrase: proving it = trusted without being listed (empty = off)
			presence = true,      -- share which station each warlock is at
		},
		-- Customer data handling
		customers = {
			historyLimit = 500,   -- finished customers kept in the history
			keepFinished = 10,    -- minutes a finished customer stays in the list
		},
	},
	global = {
		customers = {},           -- name key -> customer entry (CONTRACT.md, "Customer entry")
		removed = {},             -- name key -> time it was removed (keeps sync from bringing it back)
		blacklist = {},           -- name key -> { name, reason, at, by }
		history = {},             -- array, newest last: { key, name, faction, class, paid, done, at, reason }
		earnings = { total = 0, payments = 0, summons = 0, customers = 0 },
		peers = {},               -- name key -> { name, station, zone, seen, version, shards }
		lastSync = {},            -- name key -> time of the last full sync with that peer
	},
	char = {
		running = false,          -- the service is on (Start / Stop); off again after a fresh login
		session = { started = 0, earned = 0, payments = 0, summons = 0, customers = 0 },
		station = nil,            -- station this character was at last (0-4)
		adLast = {},              -- channel key -> ns.Now() of the last ad sent there
		adVariant = {},           -- channel key -> index of the variant sent last
	},
}

-- A path split into its keys; kept, since the same few paths are read all the time.
local segments = {}
local function Segments(path)
	local list = segments[path]
	if not list then
		list = {}
		for k in tostring(path):gmatch("[^.]+") do list[#list + 1] = tonumber(k) or k end
		segments[path] = list
	end
	return list
end

-- Setting values are addressed by dotted paths: "requests.keywords". A
-- segment made of digits is a number key: "messages.ads.A.1".
function ns.Get(path)
	local t = ns.db.profile
	for _, k in ipairs(Segments(path)) do
		if type(t) ~= "table" then return nil end
		t = t[k]
	end
	return t
end

local function SetPath(path, value)
	local t, last = ns.db.profile, nil
	for _, k in ipairs(Segments(path)) do
		if last ~= nil then
			if type(t[last]) ~= "table" then t[last] = {} end
			t = t[last]
		end
		last = k
	end
	t[last] = value
end

local function Trim(s) return s and (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) or "" end
ns.Trim = Trim
local function NonEmpty(v) v = Trim(v); if v ~= "" then return v end end
local function Line(v) return Trim((tostring(v or ""):gsub("[\r\n]+", " "))) end
local function Bool(v) return v and true or false end
local function Number(lo, hi, whole)
	return function(v)
		v = tonumber(v)
		if not v then return nil end
		if whole then v = floor(v + 0.5) end
		return min(hi, max(lo, v))
	end
end
local function OneOf(...)
	local set = {}
	for i = 1, select("#", ...) do set[select(i, ...)] = true end
	return function(v) if set[v] then return v end end
end
local function Copper(v) v = tonumber(v); if v and v >= 0 then return floor(v + 0.5) end end

-- Validators return the cleaned value, or nil to refuse the change.
local VALIDATE = {
	scale = Number(0.5, 2), optionsScale = Number(0.5, 2), opacity = Number(0.3, 1), rows = Number(4, 25, true),
	filter = OneOf("ALL", "0", "1", "2", "3", "4", "DONE"),
	["service.station"] = Number(-1, 4, true),
	["service.priceMode"] = OneOf("SUMMON", "CHAIN", "TIP"),
	["service.priceSummon"] = Copper, ["service.priceChain"] = Copper,
	["service.faction"] = OneOf("MINE", "ANY"),
	["service.expiry"] = Number(0, 1440, true),
	["service.clickers"] = Line,
	["service.lowShards"] = Number(0, 10, true),
	["requests.keywords"] = NonEmpty,
	["requests.replyCooldown"] = Number(5, 3600, true),
	["requests.blacklist"] = OneOf("IGNORE", "REPLY"),
	["quests.interval"] = Number(2, 120, true),
	["sync.peers"] = Line, ["sync.key"] = Line,
	["customers.historyLimit"] = Number(0, 5000, true),
	["customers.keepFinished"] = Number(0, 1440, true),
}
-- The same rule for a family of paths (Lua patterns, checked in order).
local VALIDATE_LIKE = {
	{ "^messages%.", Line },
	{ "^ads%.channels%.%u+%.interval$", Number(30, 7200, true) },
	{ "^ads%.channels%.%u+%.set$", OneOf("A", "B") },
	{ "^ads%.channels%.%u+%.name$", Line },
}
ns.VALIDATE, ns.VALIDATE_LIKE = VALIDATE, VALIDATE_LIKE

local function Validator(path)
	if VALIDATE[path] then return VALIDATE[path] end
	for _, rule in ipairs(VALIDATE_LIKE) do
		if path:find(rule[1]) then return rule[2] end
	end
	local current = ns.Get(path)
	if type(current) == "boolean" then return Bool end
end

-- The one place settings change (options pages, windows, slash commands).
-- Returns false when the value was refused.
function ns.Set(path, value)
	local check = Validator(path)
	if check then value = check(value) end
	if value == nil then return false end
	SetPath(path, value)
	ns.Fire("SETTING_CHANGED", path, value)
	ns.Apply()
	return true
end

-- Modules: local M = ns.Module("Customers"). Found again as ns.modules.Customers;
-- M:Init(), M:Enable() and M:Apply() are called by the core when they exist.
ns.modules, ns.moduleList = {}, {}
function ns.Module(name)
	local m = { name = name }
	ns.modules[name] = m
	ns.moduleList[#ns.moduleList + 1] = m
	return m
end

-- Re-applies everything after a setting or profile change.
function ns.Apply()
	if not ns.db then return end
	if LDBIcon then
		if ns.db.profile.minimap.hide then LDBIcon:Hide("BagLady") else LDBIcon:Show("BagLady") end
	end
	ns.UpdateStation()
	ns.UI.RepaintAll()
	for _, m in ipairs(ns.moduleList) do if m.Apply then m:Apply() end end
	if ns.RefreshOptions then ns.RefreshOptions() end
end

function ns.SoundOn() return ns.db and ns.db.profile.clickSound end

local ALERTS = { request = "TELL_MESSAGE", due = "MAP_PING", payment = "LOOT_WINDOW_COIN_SOUND", warn = "RAID_WARNING" }
-- Alert sounds: "request", "due", "payment", "warn".
function ns.Alert(kind)
	if not (ns.db and ns.db.profile.sounds) then return end
	local id = SOUNDKIT and SOUNDKIT[ALERTS[kind] or ""]
	if id then PlaySound(id) end
end

--==========================================================================
--  EVENTS  (modules subscribe with ns.On; one AceEvent registration each)
--==========================================================================

local handlers = {}
function ns.On(event, fn)
	if not handlers[event] then
		handlers[event] = {}
		if BL.registered then BL:RegisterEvent(event, "Dispatch") end
	end
	tinsert(handlers[event], fn)
end

function BL:Dispatch(event, ...)
	for _, fn in ipairs(handlers[event]) do fn(...) end
end

-- ns.OnUnit("UNIT_SPELLCAST_START", "player", fn): a unit event for one unit.
-- The client filters RegisterUnitEvent registrations, so the addon is not
-- woken for the same event on every nameplate, party and target unit.
local unitFrames = {}
local function UnitDispatch(frame, event, ...)
	local list = frame.handlers[event]
	for i = 1, #list do list[i](...) end
end
local function RegisterUnit(frame, event)
	-- Without RegisterUnitEvent the event arrives for every unit; handlers
	-- still check the unit themselves.
	if frame.RegisterUnitEvent then frame:RegisterUnitEvent(event, frame.unit)
	else frame:RegisterEvent(event) end
end
function ns.OnUnit(event, unit, fn)
	local frame = unitFrames[unit]
	if not frame then
		frame = CreateFrame("Frame")
		frame.unit, frame.handlers = unit, {}
		frame:SetScript("OnEvent", UnitDispatch)
		unitFrames[unit] = frame
	end
	if not frame.handlers[event] then
		frame.handlers[event] = {}
		if BL.registered then RegisterUnit(frame, event) end
	end
	tinsert(frame.handlers[event], fn)
end

-- Callback bus between modules: ns.Listen("CUSTOMER_CHANGED", fn) and
-- ns.Fire("CUSTOMER_CHANGED", key, entry, origin). An error in one listener
-- is reported and doesn't stop the others.
local listeners = {}
function ns.Listen(event, fn)
	listeners[event] = listeners[event] or {}
	tinsert(listeners[event], fn)
end

function ns.Fire(event, ...)
	local list = listeners[event]
	if not list then return end
	for i = 1, #list do
		local ok, err = pcall(list[i], ...)
		if not ok then geterrorhandler()(err) end
	end
end

-- Readable(...) is false when any value is nil or secret.
function ns.Readable(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if issecret(v) or v == nil then return false end
	end
	return true
end

-- Runs fn now, or when combat ends if it is running (one job per key).
function ns.AfterCombat(key, fn) return ns.UI.AfterCombat(key, fn) end

--==========================================================================
--  TEXT, TEMPLATES AND MONEY
--==========================================================================

-- {token} placeholders, case-insensitive; unknown tokens stay as written.
function ns.Format(template, tokens)
	if not template then return "" end
	tokens = tokens or {}
	return (tostring(template):gsub("{(%w+)}", function(k)
		local v = tokens[k]
		if v == nil then v = tokens[k:lower()] end
		if v == nil then return nil end
		return tostring(v)
	end))
end

-- Cuts text to at most limit bytes without splitting a UTF-8 character.
function ns.Truncate(msg, limit)
	msg, limit = tostring(msg or ""), limit or ns.CHAT_LIMIT
	if #msg <= limit then return msg end
	local cut = limit
	while cut > 0 do
		local b = msg:byte(cut + 1)
		if not b or b < 128 or b >= 192 then break end   -- next byte starts a character
		cut = cut - 1
	end
	return msg:sub(1, cut)
end

-- ok, bytes, reason: whether a chat line can be sent as it is. reason is
-- "empty", "long" or "newline".
function ns.FitsChat(msg)
	msg = tostring(msg or "")
	local bytes = #msg
	if Trim(msg) == "" then return false, bytes, "empty" end
	if msg:find("[\r\n]") then return false, bytes, "newline" end
	if bytes > ns.CHAT_LIMIT then return false, bytes, "long" end
	return true, bytes
end

-- Copper as plain text for chat: "12g 50s", "75s", "0g".
function ns.Money(copper)
	copper = max(0, floor((tonumber(copper) or 0) + 0.5))
	local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
	local parts = {}
	if g > 0 then parts[#parts + 1] = g .. "g" end
	if s > 0 then parts[#parts + 1] = s .. "s" end
	if c > 0 then parts[#parts + 1] = c .. "c" end
	if #parts == 0 then return "0g" end
	return table.concat(parts, " ")
end

-- The same with coin colours, for windows and tooltips.
function ns.MoneyColored(copper)
	copper = max(0, floor((tonumber(copper) or 0) + 0.5))
	local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
	local parts = {}
	if g > 0 then parts[#parts + 1] = "|cffffd700" .. g .. "g|r" end
	if s > 0 then parts[#parts + 1] = "|cffc7c7cf" .. s .. "s|r" end
	if c > 0 then parts[#parts + 1] = "|cffeda55f" .. c .. "c|r" end
	if #parts == 0 then return "|cffffd7000g|r" end
	return table.concat(parts, " ")
end

-- "12g 50s", "12g50s", "75s" or a bare number of gold ("12.5") -> copper; nil if unreadable.
function ns.ParseMoney(text)
	text = Trim(text):lower()
	if text == "" then return nil end
	local plain = tonumber(text)
	if plain then return plain >= 0 and floor(plain * 10000 + 0.5) or nil end
	local total, found = 0, false
	local rest = text:gsub("([%d%.]+)%s*([gsc])%a*", function(n, unit)
		n = tonumber(n)
		if n then
			found = true
			total = total + n * (unit == "g" and 10000 or unit == "s" and 100 or 1)
		end
		return ""
	end)
	if not found or Trim(rest) ~= "" then return nil end
	return floor(total + 0.5)
end

function ns.FormatTime(s)
	s = max(0, s)
	if s >= 3600 then return format("%dh", floor(s / 3600)) end
	if s >= 60 then return format("%dm", floor(s / 60)) end
	return format("%ds", floor(s))
end

-- A short, stable fingerprint of a text (8 hex digits). Sync uses it so the
-- shared pass phrase itself never travels.
function ns.Hash(text)
	local h = 5381
	text = tostring(text or "")
	for i = 1, #text do h = (h * 33 + text:byte(i)) % 4294967296 end
	return format("%08x", h)
end

-- FNV-1a over the bytes of text, continued from h (32 bits, kept positive).
local bxor = bit.bxor
local function Fnv(text, h)
	for i = 1, #text do
		h = bxor(h, text:byte(i))
		if h < 0 then h = h + 4294967296 end
		-- h * 16777619 mod 2^32, in two halves so the product stays exact
		h = ((h % 65536) * 16777619 + (floor(h / 65536) * 16777619 % 65536) * 65536) % 4294967296
	end
	return h
end

-- A keyed fingerprint of text (16 hex digits): the secret is mixed in before
-- and after the text, so knowing one seal doesn't give the seal of another
-- text. Not cryptography - a short secret can still be guessed by trying.
function ns.Seal(secret, text)
	secret, text = tostring(secret or ""), tostring(text or "")
	local a = Fnv(secret, Fnv(text, Fnv(secret, 2166136261)))
	local b = Fnv(secret, Fnv(format("%08x", a) .. text, Fnv(secret, 84696351)))
	return format("%08x%08x", a, b)
end

-- "a, b ,c" -> { "a", "b", "c" } (trimmed, empty parts dropped; lower = lower-cased).
function ns.SplitList(text, lower)
	local list = {}
	for part in tostring(text or ""):gmatch("[^,]+") do
		part = Trim(part)
		if lower then part = part:lower() end
		if part ~= "" then list[#list + 1] = part end
	end
	return list
end

--==========================================================================
--  NAMES AND GROUP ROSTER
--==========================================================================

-- WoW Forever names contain a space ("Pytte Soulreaper") that chat senders may
-- carry as a hyphen, and cross-realm names add "-Realm". Keys normalize both.
function ns.NameKey(name)
	return (name:gsub("%-", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""):lower())
end
function ns.DisplayName(name)
	return (name:gsub("%-", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end
-- "Pytte" from "Pytte Soulreaper", for message templates.
function ns.FirstName(name)
	return ns.DisplayName(name):match("^(%S+)") or name
end

-- A unit's full name. On WoW Forever UnitName's second value is the surname
-- (retail: the realm); whispers and the customer list need "First Surname".
function ns.UnitFullName(unit)
	local ok, name, second = pcall(UnitName, unit)
	if not ok or not ns.Readable(name) or name == "" then return nil end
	if ns.Readable(second) and second ~= "" then
		local tail = " " .. second
		if name:sub(-#tail) ~= tail then name = name .. tail end
	end
	return name
end

local roster = {}   -- name key -> unit token
local function BuildRoster()
	wipe(roster)
	local prefix, n = IsInRaid() and "raid" or "party", IsInRaid() and 40 or 4
	local function add(unit)
		if not UnitExists(unit) then return end
		local name = ns.UnitFullName(unit)
		if name then roster[ns.NameKey(name)] = unit end
	end
	add("player")
	for i = 1, n do add(prefix .. i) end
	ns.Fire("ROSTER_CHANGED")
end
ns.On("GROUP_ROSTER_UPDATE", BuildRoster)
ns.On("PLAYER_ENTERING_WORLD", BuildRoster)
ns.BuildRoster = BuildRoster

-- Unit token for a player name in the group (exact, then ignoring a realm).
function ns.UnitFor(name)
	if not ns.Readable(name) then return nil end
	local key = ns.NameKey(name)
	if roster[key] then return roster[key] end
	for k, unit in pairs(roster) do
		if k:sub(1, #key + 1) == key .. " " or key:sub(1, #k + 1) == k .. " " then return unit end
	end
end

-- The group as { name key -> unit } (read only).
function ns.Roster() return roster end

-- "First Surname" for a name from chat, a spell target or a unit: group members
-- by their unit, others cleaned up (a "-Realm" dropped, "First-Surname" spaced).
-- Forever has no realms, so this is also the whisper target.
function ns.FullName(name)
	if not ns.Readable(name) or name == "" then return nil end
	local unit = ns.UnitFor(name)
	local full = unit and ns.UnitFullName(unit)
	if full then return full end
	if name:find(" ") then name = name:gsub("%-.*$", "") end
	return ns.DisplayName(name)
end

function ns.PlayerName() return ns.UnitFullName("player") or UnitName("player") or "" end
function ns.PlayerKey() return ns.NameKey(ns.PlayerName()) end
function ns.IsMe(name) return ns.Readable(name) and ns.NameKey(ns.FullName(name) or name) == ns.PlayerKey() end

-- "Alliance" or "Horde" for a unit (default: you); nil when unknown.
function ns.Faction(unit)
	local ok, faction = pcall(UnitFactionGroup, unit or "player")
	if ok and ns.Readable(faction) and (faction == "Alliance" or faction == "Horde") then return faction end
end

-- Class file name ("WARLOCK") of a unit; nil when unknown.
function ns.UnitClass(unit)
	local ok, _, class = pcall(UnitClass, unit)
	if ok and ns.Readable(class) then return class end
end

-- { r, g, b } for a class file name; the theme's text colour when unknown.
function ns.ClassColor(class)
	local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if c then return c end
	return ns.UI.Theme().fg
end

function ns.GroupChannel()
	if IsInRaid() then return "RAID" elseif IsInGroup() then return "PARTY" end
end

--==========================================================================
--  QUESTS, SPELLS AND ITEMS
--==========================================================================

-- true / false when the client answers whether a unit holds a quest, nil
-- when it can't say (no such API, an error, a secret value).
function ns.UnitOnQuest(unit, questID)
	local fn = C_QuestLog and C_QuestLog.IsUnitOnQuest
	if not fn or not unit or not questID then return nil end
	local ok, result = pcall(fn, unit, questID)
	if not ok or issecret(result) or result == nil then return nil end
	return result and true or false
end

-- Localized spell name from an id (nil if the id doesn't exist on this client).
function ns.SpellName(id)
	local ok, name = pcall(C_Spell.GetSpellName, id)
	if ok and ns.Readable(name) then return name end
end

function ns.SpellIcon(id)
	local ok, icon = pcall(C_Spell.GetSpellTexture, id)
	if ok and ns.Readable(icon) then return icon end
	return 134400   -- question mark
end

function ns.ItemCount(ids)
	local n = 0
	for _, id in ipairs(ids) do
		local c = (C_Item and C_Item.GetItemCount or GetItemCount)(id)
		if ns.Readable(c) then n = n + c end
	end
	return n
end

ns.RITUAL_OF_SUMMONING = 698
ns.SOUL_SHARD = 6265

--==========================================================================
--  MY STATION
--==========================================================================

local myStation

-- The station this warlock serves (0 = the start, 1-4): the fixed one from the settings,
-- else the one for the zone you are in; nil when you are nowhere on the chain.
function ns.MyStation()
	return myStation
end

local function ReadStation()
	local fixed = ns.db and ns.db.profile.service.station or 0
	if fixed >= 1 and fixed <= 4 then return fixed end
	if not ns.Data then return nil end
	if fixed == -1 then return ns.Data.FIRST end
	local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local station = ns.Readable(map) and ns.Data.StationForZone(map, ns.Faction()) or nil
	if not station then
		local zone = GetRealZoneText and GetRealZoneText()
		station = ns.Readable(zone) and ns.Data.StationForZone(zone, ns.Faction()) or nil
	end
	return station
end

-- Re-reads the station and fires STATION_CHANGED(station, old) when it moved.
function ns.UpdateStation()
	local station = ReadStation()
	if station == myStation then return end
	local old = myStation
	myStation = station
	if ns.db then ns.db.char.station = station end
	ns.Fire("STATION_CHANGED", station, old)
end
ns.On("ZONE_CHANGED_NEW_AREA", function() ns.UpdateStation() end)
ns.On("PLAYER_ENTERING_WORLD", function() ns.UpdateStation() end)

--==========================================================================
--  CHAT OUT
--==========================================================================

local function Escape(msg) return (tostring(msg):gsub("|", "||")) end

-- Channel number (and full name) for a channel name such as "General" or a
-- custom channel; nil when you haven't joined it.
function ns.ChannelId(name)
	if type(name) == "number" then return name > 0 and name or nil end
	name = Trim(name)
	if name == "" then return nil end
	if tonumber(name) then return ns.ChannelId(tonumber(name)) end
	local id, full = GetChannelName(name)
	if ns.Readable(id) and id > 0 then return id, full end
	-- "General" is listed as "General - Zone Name".
	if GetChannelList then
		local list, want = { GetChannelList() }, name:lower()
		for i = 1, #list, 3 do
			local cid, cname = list[i], list[i + 1]
			if ns.Readable(cid, cname) and type(cname) == "string" then
				local lower = cname:lower()
				if lower == want or lower:sub(1, #want + 1) == want .. " " then return cid, cname end
			end
		end
	end
end

-- Channel, Say and Yell (outside instances) can only be sent from a click or
-- key press, never from an event or a timer.
function ns.NeedsClick(chatType)
	return chatType == "CHANNEL" or ((chatType == "SAY" or chatType == "YELL") and not IsInInstance())
end

local PENDING_MAX, PENDING_TTL = 12, 300
local pending = {}   -- { msg, chatType, target, at }

local function Deliver(msg, chatType, target)
	if chatType == "CHANNEL" then
		local id = ns.ChannelId(target)
		if not id then return false, "nochannel" end
		SendChat(msg, "CHANNEL", nil, id)
	elseif ns.NeedsClick(chatType) then
		SendChat(msg, chatType)
	elseif ChatThrottleLib then
		ChatThrottleLib:SendChatMessage("NORMAL", ns.COMM_PREFIX, msg, chatType, nil, target)
	else
		SendChat(msg, chatType, nil, target)
	end
	return true
end

-- Sends one chat line. chatType: SAY, YELL, PARTY, RAID, GUILD, WHISPER,
-- CHANNEL, or GROUP (raid, else party). target: the whisper name, or the
-- channel name / number. Lines that need a click are queued for
-- ns.FlushPending() unless fromClick is true.
-- Returns "sent", "queued", or nil and a reason ("empty", "secret",
-- "nogroup", "notarget", "self", "nochannel").
function ns.Send(msg, chatType, target, fromClick)
	if not ns.Readable(msg) then return nil, "secret" end
	msg = Trim((tostring(msg):gsub("[\r\n]+", " ")))
	if msg == "" then return nil, "empty" end
	-- A lone "|" starts an escape code, so they are doubled; the cut must not
	-- leave half a pair behind.
	msg = ns.Truncate(Escape(msg), ns.CHAT_LIMIT)
	local pipes = #msg:match("|*$")
	if pipes % 2 == 1 then msg = msg:sub(1, -2) end
	chatType = (chatType or "SAY"):upper()
	if chatType == "GROUP" then
		chatType = ns.GroupChannel()
		if not chatType then return nil, "nogroup" end
	elseif chatType == "WHISPER" then
		target = ns.FullName(target)
		if not target then return nil, "notarget" end
		if ns.IsMe(target) then return nil, "self" end
	elseif chatType == "CHANNEL" then
		if not target or target == "" then return nil, "notarget" end
		if fromClick and not ns.ChannelId(target) then return nil, "nochannel" end
	end
	if ns.NeedsClick(chatType) and not fromClick then
		if #pending >= PENDING_MAX then table.remove(pending, 1) end
		pending[#pending + 1] = { msg = msg, chatType = chatType, target = target, at = GetTime() }
		ns.Fire("PENDING_CHANGED", #pending)
		return "queued"
	end
	local ok, reason = Deliver(msg, chatType, target)
	if not ok then return nil, reason end
	return "sent"
end

-- Sends queued lines; call it only from a click or key press handler.
-- count: how many to send (default all). Returns the number sent.
function ns.FlushPending(count)
	local now, sent, keep = GetTime(), 0, {}
	for _, p in ipairs(pending) do
		if now - p.at > PENDING_TTL then
			-- too old to be worth sending
		elseif count and sent >= count then
			keep[#keep + 1] = p
		elseif Deliver(p.msg, p.chatType, p.target) then
			sent = sent + 1
		end
	end
	local changed = #keep ~= #pending
	pending = keep
	if changed then ns.Fire("PENDING_CHANGED", #pending) end
	return sent
end

function ns.PendingCount() return #pending end
function ns.ClearPending()
	if #pending == 0 then return end
	pending = {}
	ns.Fire("PENDING_CHANGED", 0)
end

-- A whisper; an empty message sends nothing. Never queued.
function ns.Whisper(name, msg)
	if not ns.Readable(name, msg) or Trim(msg) == "" then return nil, "empty" end
	return ns.Send(msg, "WHISPER", name)
end

-- To the raid, else the party; nothing when alone.
function ns.Announce(msg)
	return ns.Send(msg, "GROUP")
end

-- The tokens every message template can use, for the customer entry (may be
-- nil) and your own station. extra: more tokens, overriding these.
function ns.Tokens(entry, extra)
	local D, p = ns.Data, ns.db.profile
	local C, P = ns.modules.Customers, ns.modules.Payments
	local station = ns.MyStation()
	local info = D and station and D.Station(station, ns.Faction())
	local nextInfo = D and station and station < 4 and D.Station(station + 1, ns.Faction())
	local tip = p.service.priceMode == "TIP"
	local t = {
		me = ns.FirstName(ns.PlayerName()),
		station = station == 0 and info and info.name or station or "?",   -- the start has no number: its name
		zone = info and info.zone or (GetRealZoneText and GetRealZoneText()) or "?",
		place = info and info.place or "",
		object = info and info.objectText or "",
		instructions = info and info.instructions or "",
		next = nextInfo and nextInfo.zone or (station == 4 and "none, you're done" or "?"),
		price = tip and "tips" or ns.Money(p.service.priceSummon),
		chain = tip and "tips" or ns.Money(p.service.priceChain),
		keyword = ns.SplitList(p.requests.keywords)[1] or "bag",
		queue = C and C.Count and C.Count({ status = "waiting" }) or 0,
		name = "", fullname = "", step = "", pos = "", paid = ns.Money(0), owed = ns.Money(0),
	}
	if entry then
		local to = entry.station and entry.station <= 4 and D and D.Station(entry.station, entry.faction or ns.Faction())
		t.name = ns.FirstName(entry.name or "")
		t.fullname = entry.name or ""
		t.step = entry.station == 0 and to and to.name or entry.station or ""
		t.stepzone = to and to.zone or ""
		t.pos = C and C.Position and C.Position(entry.key) or ""
		t.paid = ns.Money(entry.paid or 0)
		t.owed = ns.Money(P and P.Owed and P.Owed(entry.key) or entry.owed or 0)
	end
	if extra then for k, v in pairs(extra) do t[k] = v end end
	return t
end

-- messages.<key> expanded for a customer: ns.Message("incoming", entry).
function ns.Message(key, entry, extra)
	local template = ns.Get("messages." .. key)
	if type(template) ~= "string" or Trim(template) == "" then return "" end
	return ns.Format(template, ns.Tokens(entry, extra))
end

--==========================================================================
--  SLASH COMMANDS AND MINIMAP
--==========================================================================

local HELP = {
	"/bl  - show/hide the customer window",
	"/bl start | stop  - start or stop the service (stopped: no replies, invites, summon whispers or ads)",
	"/bl options  - open the settings",
	"/bl ads  - send the advertising messages that are due",
	"/bl sync  - sync customers with your other warlocks now",
	"/bl add [name] [start|1-4]  - add a customer (no name: your target)",
	"/bl addgroup  - add everyone in your group who is not on the list",
	"/bl remove <name>  - remove a customer",
	"/bl invite  - invite everyone who is waiting",
	"/bl station <start|1-4|auto>  - set the stop you serve",
	"/bl lock | unlock  - lock or unlock the window position",
	"/bl profile <name>  - switch to (or create) a profile",
	"/bl resetpos  - put the windows back in their default spots",
}

-- Calls ns.modules[module][fn](...) when it exists; returns found, result.
local function Call(module, fn, ...)
	local m = ns.modules[module]
	if m and type(m[fn]) == "function" then return true, m[fn](...) end
	return false
end
ns.Call = Call

local function Need(found, what)
	if not found then ns.Print(what .. " is not available.") end
	return found
end

-- "Bob Builder 3" -> "Bob Builder", 3; "Bob Builder start" -> "Bob Builder", 0;
-- without a stop the whole text is the name.
function ns.NameAndStop(text)
	text = Trim(text)
	local name, stop = text:match("^(.-)%s*([1-4])$")
	if name then return name, tonumber(stop) end
	if text:lower():find("%S%s+start$") then return Trim(text:sub(1, -6)), 0 end
	return text
end

function BL:SlashCmd(input)
	local cmd, rest = self:GetArgs(input, 2)
	cmd = cmd and cmd:lower() or ""
	rest = Trim(rest and input:match("^%s*%S+%s+(.-)%s*$") or "")
	if cmd == "" or cmd == "toggle" or cmd == "show" then
		Need(Call("MainWindow", "Toggle"), "The customer window")
	elseif cmd == "start" or cmd == "stop" then
		ns.SetRunning(cmd == "start")
	elseif cmd == "options" or cmd == "config" or cmd == "settings" then
		Need(Call("Options", "Toggle", rest ~= "" and rest or nil), "The settings window")
	elseif (cmd == "ads" or cmd == "ad" or cmd == "advertise") and not ns.Running() then
		ns.Print("the service is stopped - press Start (or /bl start) first.")
	elseif cmd == "ads" or cmd == "ad" or cmd == "advertise" then
		-- A slash command is typed, so this runs from a key press.
		local found, sent = Call("Ads", "SendDue")
		local flushed = ns.FlushPending()
		if Need(found, "Advertising") and (sent or 0) + flushed == 0 then ns.Print("no advertising message is due.") end
	elseif cmd == "sync" then
		if Need(Call("Sync", "SyncNow"), "Sync") then ns.Print("syncing with your other warlocks.") end
	elseif cmd == "add" then
		local name, station = ns.NameAndStop(rest)
		if name == "" then
			Need(Call("Requests", "AddUnit", "target", station), "Adding customers")
		else
			Need(Call("Requests", "Add", name, station), "Adding customers")
		end
	elseif cmd == "addgroup" then
		Need(Call("Requests", "AddGroup"), "Adding customers")
	elseif (cmd == "remove" or cmd == "del") and rest ~= "" then
		Need(Call("Customers", "Remove", ns.NameKey(rest)), "The customer list")
	elseif cmd == "invite" then
		Need(Call("Requests", "InviteAll"), "Inviting")
	elseif cmd == "station" then
		local word = rest:lower()
		local n = word == "auto" and 0 or word == "start" and -1 or tonumber(rest)
		if n and ns.Set("service.station", n) then
			local s = ns.MyStation()
			ns.Print("station: " .. (s and ((s == 0 and "start" or s) .. " - " .. ns.Data.Station(s, ns.Faction()).zone) or "none (not in a chain zone)"))
		else
			ns.Print("use /bl station start, /bl station 1-4 or /bl station auto.")
		end
	elseif cmd == "unlock" or cmd == "lock" then
		ns.Set("locked", cmd == "lock")
		ns.Print(cmd == "lock" and "Window locked (Shift + drag still moves it)." or "Window unlocked.")
	elseif cmd == "profile" and rest ~= "" then
		ns.db:SetProfile(rest)
		ns.Print("Profile: " .. ns.db:GetCurrentProfile())
	elseif cmd == "resetpos" then
		ns.ResetPositions()
	else
		ns.Print("commands:")
		for _, line in ipairs(HELP) do print("  " .. line) end
	end
end

function ns.ResetPositions()
	ns.db.profile.pos, ns.db.profile.optionsPos = nil, nil
	ns.Apply()
	ns.Print("Window positions reset.")
end

--==========================================================================
--  RUNNING  (Start / Stop)
--==========================================================================

-- While the service is stopped Bag Lady says nothing on its own: it doesn't
-- answer or invite on keywords, list group members, whisper or announce
-- summons, count trades or call for ads. What you click yourself still works.
-- It stays on through a /reload and is off after a fresh login.
function ns.Running() return ns.db ~= nil and ns.db.char.running == true end

function ns.SetRunning(on)
	on = on and true or false
	if ns.db.char.running == on then return end
	ns.db.char.running = on
	if on then
		ns.Print("service started: answering requests, inviting and whispering customers. |cff59f0dc/bl stop|r stops it.")
	else
		ns.ClearPending()
		ns.Print("service stopped: Bag Lady stays quiet until you press Start.")
	end
	ns.Fire("RUNNING_CHANGED", on)
	ns.Apply()
end

ns.On("PLAYER_ENTERING_WORLD", function(isInitialLogin)
	if isInitialLogin == true and ns.db and ns.db.char.running then
		ns.db.char.running = false
		ns.Fire("RUNNING_CHANGED", false)
	end
end)

--==========================================================================
--  LIFECYCLE
--==========================================================================

function BL:OnInitialize()
	ns.db = LibStub("AceDB-3.0"):New("BagLadyDB", ns.defaults, true)
	for _, cb in ipairs({ "OnProfileChanged", "OnProfileCopied", "OnProfileReset" }) do
		ns.db.RegisterCallback(ns, cb, function()
			ns.Fire("PROFILE_CHANGED")
			ns.Apply()
		end)
	end
	if (ns.db.char.session.started or 0) == 0 then ns.db.char.session.started = ns.Now() end
	for _, m in ipairs(ns.moduleList) do if m.Init then m:Init() end end

	if LDB and LDBIcon then
		LDBIcon:Register("BagLady", LDB:NewDataObject("BagLady", {
			type = "launcher", text = "Bag Lady", icon = ns.UI.ICON,
			OnClick = function(_, button)
				if button == "RightButton" then Call("Options", "Toggle") else Call("MainWindow", "Toggle") end
			end,
			OnTooltipShow = function(tt)
				tt:AddLine("Bag Lady  " .. ns.Version())
				tt:AddLine(ns.Running() and "|cff59f0dcService running|r" or "|cff9ba7c8Service stopped (press Start in the window)|r")
				local station = ns.MyStation()
				local info = station and ns.Data and ns.Data.Station(station, ns.Faction())
				tt:AddLine("|cff9ba7c8Station: " .. (info and ((station == 0 and "start" or station) .. " - " .. info.zone) or "none") .. "|r")
				local found, waiting = Call("Customers", "Count", { status = "waiting" })
				if found then tt:AddLine("|cff9ba7c8Waiting: " .. (waiting or 0) .. "|r") end
				local hasAds, due = Call("Ads", "Due")
				if hasAds and (due or 0) > 0 then tt:AddLine("|cfffacc15" .. due .. " ad message(s) due|r") end
				tt:AddLine("|cffffffffLeft-click:|r customer window")
				tt:AddLine("|cffffffffRight-click:|r settings")
				tt:AddLine("|cff9ba7c8Profile: " .. ns.db:GetCurrentProfile() .. "|r")
			end,
		}), ns.db.profile.minimap)
	end
	for _, name in ipairs({ "baglady", "bl" }) do self:RegisterChatCommand(name, "SlashCmd") end
end

function BL:OnEnable()
	self.registered = true
	for event in pairs(handlers) do self:RegisterEvent(event, "Dispatch") end
	for _, frame in pairs(unitFrames) do
		for event in pairs(frame.handlers) do RegisterUnit(frame, event) end
	end
	for _, m in ipairs(ns.moduleList) do if m.Enable then m:Enable() end end
	ns.Apply()
	if ns.db.profile.loginMessage then
		ns.Print("loaded. |cff59f0dc/bl|r for the customer window, |cff59f0dc/bl options|r for settings.")
	end
	if ns.db.profile.openOnLogin and not InCombatLockdown() then Call("MainWindow", "Show") end
end
