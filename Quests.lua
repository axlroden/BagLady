-- Bag Lady - quest tracking: works out which station a customer needs next
-- from whatever can be learned about their quest log. Nothing here is fully
-- reliable, so the sources are layered and each has its own switch:
--   1. the client's "is this unit on that quest" answer for group members
--   2. NaowhForever_Discovery's shared quest progress (addon messages, party only)
--   3. Questie's remote quest logs
--   4. an Attune survey - the only source that knows completed steps
--   5. the zone a grouped customer stands in (a hint only, never applied)
-- Whispered step numbers and finished summons are handled by Requests and Summon.
local ADDON, ns = ...
local M = ns.Module("Quests")
local D = ns.Data

local NAOWH_PREFIX = "NaowhQuests"
local NAOWH_HEAD = "^1 (%S+) (.*)$"          -- "1 <GUID> <quest>:<objectives>;<quest>:-"
local NAOWH_QUEST = "(%d+):([^;]*)"
local NAOWH_GONE = "-"
local NAOWH_ASK = "1 ? %s"
local NAOWH_CHANNELS = { PARTY = true, INSTANCE_CHAT = true, RAID = true }
local NAOWH_MAX_QUESTS = 60
local GUID_PATTERN = "^Player%-%d+%-%x+$"
local ASK_EVERY = 30                          -- seconds between two "send me your quests"

local ATTUNE_PREFIX = "Attune_Channel"
local ATTUNE_SURVEY = "SILENTSURVEY"
local ATTUNE_WAIT = 10                        -- seconds to wait for the closing reply

local shared = {}       -- NaowhQuests: player GUID -> { [chain quest id] = true }
local asked = {}        -- name key -> true: was in the group at the last NaowhQuests ask
local lastAsk = 0
local surveyed = {}     -- name key -> GetTime() of the Attune survey sent this session
local replies = {}      -- name key -> { keys = { [attune key] = true }, class, level }
local answered = {}     -- name key -> true: Attune answered this session
local dirtyUnits = {}   -- unit -> true: quest log changed, scan soon
local unitsQueued, scanQueued = false, false
local ticker, tickerInterval

local CHAIN = {}
for _, id in ipairs(D.QuestIDs()) do CHAIN[id] = true end

local function Customers() return ns.modules.Customers end

-- Two name keys for the same player: equal, or one is the other plus a
-- surname or realm ("bob" / "bob builder" / "bob builder forever").
local function SameName(a, b)
	if a == b then return true end
	return a:sub(1, #b + 1) == b .. " " or b:sub(1, #a + 1) == a .. " "
end

local function Loaded(addon)
	local fn = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
	if not fn then return false end
	local ok, loaded = pcall(fn, addon)
	return ok and loaded and true or false
end

-- Addon messages can't be sent while the client restricts messaging.
local function Muted()
	local fn = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
	if not fn then return false end
	local ok, locked = pcall(fn)
	return ok and locked and true or false
end

local function RegisterPrefixes()
	local fn = C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix
	if not fn then return end
	pcall(fn, NAOWH_PREFIX)
	pcall(fn, ATTUNE_PREFIX)
end

-- The furthest station among the chain quests someone holds, and that quest.
local function Furthest(active, faction)
	local best, quest
	for _, id in ipairs(D.QuestIDs(faction)) do
		if active[id] then
			local station = D.StationForQuest(id, faction)
			if station and (not best or station >= best) then best, quest = station, id end
		end
	end
	return best, quest
end

-- Hands one source's answer to the customer list.
local function Report(entry, station, source, quest)
	local C = Customers()
	if station then C.SetStation(entry.key, station, source) end
	if quest and quest ~= entry.quest then C.Upsert(entry.name, { quest = quest }, source) end
end

local function CustomerForUnit(unit)
	local C, name = Customers(), ns.UnitFullName(unit)
	if not C or not name then return nil end
	return C.Get(ns.NameKey(name))
end

--==========================================================================
--  1. THE CLIENT'S ANSWER FOR A GROUP MEMBER
--==========================================================================

-- Asks the client which chain quests a unit holds. Returns the station they
-- need next and "unitquest", or nil when it can't tell; a customer's entry
-- is updated on the way.
function M.ScanUnit(unit)
	if not ns.Readable(unit) or type(unit) ~= "string" or not ns.db then return nil end
	if not ns.Get("quests.unitQuest") then return nil end
	local faction = ns.Faction(unit)
	local active = {}
	for _, id in ipairs(D.QuestIDs(faction)) do
		if ns.UnitOnQuest(unit, id) then active[id] = true end
	end
	local station, quest = Furthest(active, faction)
	if not station then return nil end
	local entry = CustomerForUnit(unit)
	if entry then Report(entry, station, "unitquest", quest) end
	return station, "unitquest"
end

--==========================================================================
--  2. NAOWHQUESTS  (shared quest progress of party members)
--==========================================================================

-- Reads one NaowhQuests message. Returns the sender's GUID and
-- { [questID] = true (held) | false (gone) }, or nil for anything else.
function M.ParseNaowh(msg)
	if not ns.Readable(msg) or type(msg) ~= "string" then return nil end
	local guid, body = msg:match(NAOWH_HEAD)
	if not guid or not guid:find(GUID_PATTERN) then return nil end
	local quests, count = {}, 0
	for id, text in body:gmatch(NAOWH_QUEST) do
		id = tonumber(id)
		count = count + 1
		if not id or count > NAOWH_MAX_QUESTS then return nil end
		quests[id] = text ~= NAOWH_GONE
	end
	return guid, quests
end

local function UnitForGUID(guid)
	for _, unit in pairs(ns.Roster()) do
		local ok, g = pcall(UnitGUID, unit)
		if ok and ns.Readable(g) and g == guid then return unit end
	end
end

local function GUIDFor(unit)
	local ok, guid = pcall(UnitGUID, unit)
	if ok and ns.Readable(guid) then return guid end
end

-- The station a shared log points to, or nil.
local function SharedStation(guid, faction)
	local log = guid and shared[guid]
	if not log then return nil end
	return Furthest(log, faction)
end

local function OnNaowh(msg, channel, sender)
	if not NAOWH_CHANNELS[channel] or not ns.Get("quests.naowh") then return end
	local guid, quests = M.ParseNaowh(msg)
	if not guid then return end
	-- The GUID must belong to a group member, and that member must be the sender.
	local unit = UnitForGUID(guid)
	if not unit or unit == "player" then return end
	local name = ns.UnitFullName(unit)
	if not name or not SameName(ns.NameKey(name), ns.NameKey(ns.FullName(sender) or sender)) then return end
	local log = shared[guid] or {}
	shared[guid] = log
	for id, held in pairs(quests) do
		if CHAIN[id] then log[id] = held or nil end
	end
	local entry = CustomerForUnit(unit)
	if not entry or entry.status == "finished" then return end
	local station, quest = SharedStation(guid, entry.faction or ns.Faction(unit))
	if station then Report(entry, station, "addon", quest) end
end

-- Asks the party to send their quest logs (NaowhQuests answers "1 ? <GUID>").
local function AskNaowh()
	if IsInRaid() or not IsInGroup() or Muted() then return false end
	if GetTime() - lastAsk < ASK_EVERY then return false end
	local guid = GUIDFor("player")
	if not guid then return false end
	lastAsk = GetTime()
	RegisterPrefixes()
	ns.BL:SendCommMessage(NAOWH_PREFIX, NAOWH_ASK:format(guid), "PARTY")
	return true
end

-- Asks once for every customer who joined the party since the last ask.
local function AskFresh()
	local C, roster, fresh = Customers(), ns.Roster(), false
	for key, unit in pairs(roster) do
		if unit ~= "player" and not asked[key] and C.Get(key) then fresh = true end
	end
	if fresh and AskNaowh() then
		for key in pairs(roster) do asked[key] = true end
	end
end

--==========================================================================
--  3. QUESTIE  (quest logs of group members it has collected)
--==========================================================================

local function QuestieLogs()
	local loader = _G.QuestieLoader
	if type(loader) ~= "table" or type(loader.ImportModule) ~= "function" then return nil end
	local ok, comms = pcall(loader.ImportModule, loader, "QuestieComms")
	if not ok or type(comms) ~= "table" or type(comms.remoteQuestLogs) ~= "table" then return nil end
	return comms.remoteQuestLogs
end

local function QuestieRead(key, faction)
	local logs = QuestieLogs()
	if not logs then return nil end
	local active = {}
	for _, id in ipairs(D.QuestIDs(faction)) do
		local players = logs[id]
		if type(players) == "table" then
			for name in pairs(players) do
				if type(name) == "string" and SameName(ns.NameKey(name), key) then
					active[id] = true
					break
				end
			end
		end
	end
	return Furthest(active, faction)
end

-- The station Questie's remote logs point to for a customer, and the quest.
local function QuestieStation(key, faction)
	local ok, station, quest = pcall(QuestieRead, key, faction)
	if ok then return station, quest end
end

local function QuestieCount()
	local ok, n = pcall(function()
		local logs, count = QuestieLogs(), 0
		if not logs then return nil end
		for _ in pairs(logs) do count = count + 1 end
		return count
	end)
	return ok and n or nil
end

--==========================================================================
--  4. ATTUNE  (a survey whisper; the answer lists the steps done)
--==========================================================================

-- Splits one Attune survey reply: "Name|DONE|95-50", "Name|OVER",
-- "Name|TOON|gender|class|race|level|...". Returns name, tag, rest.
function M.ParseAttune(msg)
	if not ns.Readable(msg) or type(msg) ~= "string" then return nil end
	local name, tag, rest = msg:match("^([^|]+)|(%u+)|?(.*)$")
	if not name then return nil end
	return name, tag, rest
end

-- Turns the collected reply of one customer into a station.
local function FinishSurvey(key)
	local reply = replies[key]
	if not reply then return end
	replies[key] = nil
	answered[key] = true
	local C = Customers()
	local entry = C and C.Get(key)
	if not entry then return end
	-- Without a known faction the side with more steps done is theirs.
	local side = entry.faction
	if not side then
		local unit = ns.UnitFor(entry.name)
		side = unit and ns.Faction(unit) or nil
	end
	if not side then
		local count = { Alliance = 0, Horde = 0 }
		for attuneKey in pairs(reply.keys) do
			local f = D.AttuneStep(attuneKey)
			if f then count[f] = count[f] + 1 end
		end
		if count.Alliance ~= count.Horde then side = count.Alliance > count.Horde and "Alliance" or "Horde" end
	end
	local station, faction, known = D.StationFromAttune(reply.keys, side)
	local fields = {}
	if faction and not entry.faction then fields.faction = faction end
	if reply.class and not entry.class then fields.class = reply.class end
	if reply.level and not entry.level then fields.level = reply.level end
	if next(fields) then C.Upsert(entry.name, fields, "addon") end
	-- No quest picked up yet: whoever waits for the start still needs it.
	if not known and entry.station == D.FIRST then return end
	if station and entry.status ~= "finished" then C.SetStation(key, station, "addon") end
end

local function OnAttune(msg, channel, sender)
	if channel ~= "WHISPER" then return end
	local name, tag, rest = M.ParseAttune(msg)
	if not name or name == ATTUNE_SURVEY then return end
	-- Only answers to a survey of ours count, and only from the one asked.
	local from, key = ns.NameKey(ns.FullName(sender) or sender), nil
	if surveyed[from] then
		key = from
	else
		for k in pairs(surveyed) do
			if SameName(k, from) then key = k; break end
		end
	end
	if not key or not SameName(ns.NameKey(name), key) then return end
	local reply = replies[key]
	if not reply then
		reply = { keys = {} }
		replies[key] = reply
		C_Timer.After(ATTUNE_WAIT, function()
			if replies[key] == reply then FinishSurvey(key) end
		end)
	end
	if tag == "DONE" then
		if D.AttuneStep(rest) then reply.keys[rest] = true end
	elseif tag == "TOON" then
		local class, level = rest:match("^[^|]*|([^|]*)|[^|]*|(%d+)")
		if class and class:find("^%u+$") then reply.class = class end
		reply.level = tonumber(level)
	elseif tag == "OVER" then
		FinishSurvey(key)
	end
end

-- Asks a customer's Attune which steps they have done. The answer arrives
-- over the next moments and moves the customer's station. false when
-- nothing could be sent.
function M.Survey(name)
	if not ns.Readable(name) or type(name) ~= "string" then return false end
	local target = ns.FullName(name)
	if not target or ns.IsMe(target) or Muted() then return false end
	local key = ns.NameKey(target)
	surveyed[key], replies[key] = GetTime(), nil
	RegisterPrefixes()
	-- An offline target answers with a system line; Sync keeps it out of chat.
	ns.Call("Sync", "Hush", target)
	ns.BL:SendCommMessage(ATTUNE_PREFIX, ATTUNE_SURVEY, "WHISPER", target)
	return true
end

--==========================================================================
--  5. ZONE HINT
--==========================================================================

-- The station whose zone a grouped customer is standing in (and the zone),
-- or nil. Only a hint: being in Loch Modan says nothing about someone's
-- quests, so this never changes a customer by itself.
function M.ZoneHint(name)
	if not ns.Readable(name) then return nil end
	local unit = ns.UnitFor(name)
	if not unit or unit == "player" then return nil end
	local C = Customers()
	local entry = C and C.Find(name)
	local faction = (entry and entry.faction) or ns.Faction(unit)
	local index = tonumber(unit:match("^raid(%d+)$"))
	if index and GetRaidRosterInfo then
		local ok, _, _, _, _, _, _, zone = pcall(GetRaidRosterInfo, index)
		if ok and ns.Readable(zone) and type(zone) == "string" then
			local station = D.StationForZone(zone, faction)
			if station then return station, zone end
		end
	end
	local best = C_Map and C_Map.GetBestMapForUnit
	if best then
		local ok, map = pcall(best, unit)
		if ok and ns.Readable(map) and type(map) == "number" then
			local station = D.StationForZone(map, faction)
			if station then return station, D.Station(station, faction).zone end
		end
	end
end

--==========================================================================
--  SCANNING
--==========================================================================

-- Checks every customer in the group with every enabled source. Returns how
-- many stations changed.
function M.Scan()
	local C = Customers()
	if not C or not ns.db then return 0 end
	local unitQuest, naowh = ns.Get("quests.unitQuest"), ns.Get("quests.naowh")
	local questie, attune = ns.Get("quests.questie"), ns.Get("quests.attune")
	local changed, muted = 0, Muted()
	if naowh then AskFresh() end
	for key, unit in pairs(ns.Roster()) do
		local entry = unit ~= "player" and C.Get(key)
		if entry and entry.status ~= "finished" then
			local before = entry.station
			if unitQuest then M.ScanUnit(unit) end
			if naowh then
				local station, quest = SharedStation(GUIDFor(unit), entry.faction)
				if station then Report(entry, station, "addon", quest) end
			end
			if questie then
				local station, quest = QuestieStation(key, entry.faction)
				if station then Report(entry, station, "addon", quest) end
			end
			-- One survey per customer and session; M.Survey asks again on request.
			if attune and not surveyed[key] and not muted then
				local ok, connected = pcall(UnitIsConnected, unit)
				if ok and ns.Readable(connected) and connected then M.Survey(entry.name) end
			end
			if entry.station ~= before then changed = changed + 1 end
		end
	end
	return changed
end

local function ScanSoon()
	if scanQueued then return end
	scanQueued = true
	C_Timer.After(1, function()
		scanQueued = false
		M.Scan()
	end)
end

-- The group changed: forget shared logs of people who left, ask newly joined
-- customers' addons for their quests, and scan.
ns.Listen("ROSTER_CHANGED", function()
	if not ns.db then return end
	local roster, here = ns.Roster(), {}
	for _, unit in pairs(roster) do
		local guid = GUIDFor(unit)
		if guid then here[guid] = true end
	end
	for guid in pairs(shared) do
		if not here[guid] then shared[guid] = nil end
	end
	for key in pairs(asked) do
		if not roster[key] then asked[key] = nil end
	end
	ScanSoon()
end)

-- A group member's quest log changed: look at just that unit, a moment later.
ns.On("UNIT_QUEST_LOG_CHANGED", function(unit)
	if not ns.Readable(unit) or type(unit) ~= "string" then return end
	if not (unit:find("^party%d") or unit:find("^raid%d")) then return end
	dirtyUnits[unit] = true
	if unitsQueued then return end
	unitsQueued = true
	C_Timer.After(0.5, function()
		unitsQueued = false
		for u in pairs(dirtyUnits) do
			dirtyUnits[u] = nil
			local entry = CustomerForUnit(u)
			if entry and entry.status ~= "finished" then M.ScanUnit(u) end
		end
	end)
end)

-- Every addon in the group talks on this event; other prefixes leave at once.
ns.On("CHAT_MSG_ADDON", function(prefix, msg, channel, sender)
	if ns.issecret(prefix) or (prefix ~= NAOWH_PREFIX and prefix ~= ATTUNE_PREFIX) then return end
	if not ns.Readable(msg, channel, sender) or not ns.db then return end
	if type(msg) ~= "string" or type(sender) ~= "string" then return end
	if prefix == NAOWH_PREFIX then
		OnNaowh(msg, channel, sender)
	elseif prefix == ATTUNE_PREFIX then
		OnAttune(msg, channel, sender)
	end
end)

--==========================================================================
--  FOR THE OPTIONS PAGE
--==========================================================================

local SOURCES = {
	{ key = "unitQuest", label = "Group members' quest log (game client)" },
	{ key = "naowh", label = "NaowhForever shared quest progress" },
	{ key = "questie", label = "Questie's group quest logs" },
	{ key = "attune", label = "Attune survey (completed steps)" },
	{ key = "whisper", label = "Step numbers customers whisper" },
	{ key = "summonAdvance", label = "A finished summon advances the customer" },
}

local function HasUnitQuestAPI() return C_QuestLog ~= nil and type(C_QuestLog.IsUnitOnQuest) == "function" end

-- The six sources with their setting and whether they can work here.
function M.Sources()
	local list = {}
	for i, s in ipairs(SOURCES) do
		local path = "quests." .. s.key
		local available = true
		if s.key == "unitQuest" then available = HasUnitQuestAPI()
		elseif s.key == "questie" then available = QuestieLogs() ~= nil end
		list[i] = { key = s.key, label = s.label, path = path, enabled = ns.Get(path) and true or false, available = available }
	end
	return list
end

local function Counted(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- Which helper addons are around: { name, state = "ok"|"missing"|"off"|"na", text }.
function M.AddonStatus()
	local list = {}
	local function Add(name, state, text) list[#list + 1] = { name = name, state = state, text = text } end
	local function State(path, present) return not ns.Get(path) and "off" or present and "ok" or "missing" end

	local hasAPI = HasUnitQuestAPI()
	Add("IsUnitOnQuest", State("quests.unitQuest", hasAPI),
		hasAPI and "available - asks the client about group members" or "not offered by this client")

	local naowh = Loaded("NaowhForever_Discovery")
	Add("NaowhForever_Discovery", State("quests.naowh", naowh),
		format("%s; reads party members who share quest progress (not in raids), %d heard",
			naowh and "loaded" or "not loaded here", Counted(shared)))

	local logs = QuestieCount()
	Add("Questie", State("quests.questie", logs ~= nil),
		logs and format("loaded, %d remote logs", logs) or (Loaded("Questie") and "loaded, but its quest sharing wasn't found" or "not loaded"))

	local attune = Loaded("Attune")
	Add("Attune", State("quests.attune", attune),
		format("%s; customers running Attune are surveyed once: %d asked, %d answered",
			attune and "loaded" or "not loaded here", Counted(surveyed), Counted(answered)))

	Add("RestedXP", "na", "not available on Forever (no Sleeping Bag guide)")
	return list
end

--==========================================================================
--  LIFECYCLE
--==========================================================================

function M:Enable()
	RegisterPrefixes()
end

-- The scan ticker follows the interval setting.
function M:Apply()
	local interval = ns.Get("quests.interval") or 10
	if ticker and interval == tickerInterval then return end
	if ticker then ticker:Cancel() end
	tickerInterval = interval
	ticker = C_Timer.NewTicker(interval, function() M.Scan() end)
end
