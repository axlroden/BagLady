-- Bag Lady - the Cozy Sleeping Bag chain: quests, the four summoning stations
-- per faction, Attune's step keys, and the rules that turn quest data into
-- "which station does this customer need next". No game calls in here.
local _, ns = ...
local D = {}
ns.Data = D

D.ITEM = 211527          -- Cozy Sleeping Bag
D.LEVEL = 14             -- level needed to start the chain
D.STATIONS = 4
D.FIRST = 0              -- the start stop, where step 1 is picked up (before stop 1)
D.DONE = 5               -- "station" of a customer who has finished the chain

-- Step 1 differs per faction: Alliance starts in Westfall and ends in the
-- Barrens, Horde the other way round. Everything after is shared.
D.STEP1 = { Alliance = 79008, Horde = 79007 }
D.QUEST_NAMES = {
	[79008] = "...and that note you found", [79007] = "...and that note you found",
	[79192] = "Stepping Stones", [79980] = "Scramble", [79974] = "Wet Job",
	[79975] = "Eagle's Fist", [79976] = "This Must Be The Place",
}
D.OPTIONAL = { quest = 80001, name = "Rekindle", object = "Firepit", uiMapID = 1442, x = 40.6, y = 52.4 }

-- The quests in order after step 1, with the station where each is turned in.
local SHARED = {
	{ quest = 79192, station = 2 },   -- Stepping Stones: step-1 end -> Pocket Litter
	{ quest = 79980, station = 2 },   -- Scramble: Pocket Litter -> Mound of Dirt
	{ quest = 79974, station = 3 },   -- Wet Job: Mound of Dirt -> Carved Figurine
	{ quest = 79975, station = 4 },   -- Eagle's Fist: Carved Figurine -> Messenger Bag
	{ quest = 79976, station = 4 },   -- This Must Be The Place: Messenger Bag -> Satchel
}

local BARRENS = {
	name = "Barrens", zone = "The Barrens", uiMapID = 1413, x = 46.4, y = 73.9,
	place = "the burnt tower south of Camp Taurajo",
	objects = { { name = "Burned-Out Remains", uiMapID = 1413, x = 46.4, y = 73.9 } },
	objectText = "Burned-Out Remains",
	instructions = "It's at the burnt tower south of Camp Taurajo.",
}
local WESTFALL = {
	name = "Westfall", zone = "Westfall", uiMapID = 1436, x = 37.5, y = 50.7,
	place = "Alexston Farmstead",
	objects = { { name = "Burned-Out Remains", uiMapID = 1436, x = 37.5, y = 50.7 } },
	objectText = "Burned-Out Remains",
	instructions = "It's the cart wreckage in the rubble of Alexston Farmstead.",
}
local STONETALON = {
	name = "Stonetalon", zone = "Stonetalon Mountains", uiMapID = 1442, x = 40.8, y = 52.6,
	place = "the abandoned camp northeast of Sun Rock Retreat",
	objects = {
		{ name = "Pocket Litter", uiMapID = 1442, x = 40.8, y = 52.6 },
		{ name = "Mound of Dirt", uiMapID = 1442, x = 39.6, y = 49.9 },
	},
	objectText = "Pocket Litter, then the Mound of Dirt",
	instructions = "The litter lies on a box in the camp; the mound is on the ledge just north (jump across).",
}
local LOCH_MODAN = {
	name = "Loch Modan", zone = "Loch Modan", uiMapID = 1432, x = 49.5, y = 12.8,
	place = "the Stonewrought Dam",
	objects = { { name = "Carved Figurine", uiMapID = 1432, x = 49.5, y = 12.8 } },
	objectText = "Carved Figurine",
	instructions = "Jump onto the carved heads facing the Wetlands.",
}
local ARATHI = {
	name = "Arathi", zone = "Arathi Highlands", uiMapID = 1417, x = 22.5, y = 24.2,
	place = "inside Thoradin's Wall",
	objects = {
		{ name = "Messenger Bag", uiMapID = 1417, x = 22.5, y = 24.2 },
		{ name = "Hastily Rolled-Up Satchel", uiMapID = 1417, x = 22.5, y = 24.2 },
	},
	objectText = "Messenger Bag, then the Satchel below it",
	instructions = "The bag hangs outside the wall; the satchel right below it holds your Sleeping Bag.",
	-- Thoradin's Wall is the zone border, so the warlock may stand on either side.
	altZones = { ["Hillsbrad Foothills"] = true, [1424] = true },
}

local function WithId(station, id)
	local copy = {}
	for k, v in pairs(station) do copy[k] = v end
	copy.id = id
	return copy
end

-- D.STATION[faction][1..4]. Each: id, name, zone, uiMapID, x, y, place,
-- objects = { { name, uiMapID, x, y }, ... }, objectText, instructions.
D.STATION = {
	Alliance = { WithId(BARRENS, 1), WithId(STONETALON, 2), WithId(LOCH_MODAN, 3), WithId(ARATHI, 4) },
	Horde    = { WithId(WESTFALL, 1), WithId(STONETALON, 2), WithId(LOCH_MODAN, 3), WithId(ARATHI, 4) },
}
-- The start: where a customer picks up step 1. It is stop 0, shown as "start",
-- so stops 1-4 keep their numbers in saved lists, sync and whispers.
D.START = { Alliance = WithId(WESTFALL, D.FIRST), Horde = WithId(BARRENS, D.FIRST) }
D.STATION.Alliance[D.FIRST], D.STATION.Horde[D.FIRST] = D.START.Alliance, D.START.Horde

-- "Alliance" / "Horde" from "Alliance", "horde", "A", "H"; nil otherwise.
function D.Faction(faction)
	if type(faction) ~= "string" then return nil end
	local c = faction:sub(1, 1):upper()
	if c == "A" then return "Alliance" elseif c == "H" then return "Horde" end
end
local Faction = D.Faction

-- Station n (0-4) for a faction. Stations 2-4 are the same for both, so
-- faction only matters for the start and station 1 (unknown: Alliance's).
function D.Station(n, faction)
	return D.STATION[Faction(faction) or "Alliance"][n]
end

-- "Stonetalon", or "Done" for D.DONE.
function D.StationName(n, faction)
	if n == D.DONE then return "Done" end
	local s = D.Station(n, faction)
	return s and s.name or "?"
end

-- "Start" or "Stop 3", for headers and tooltips.
function D.StopLabel(n)
	return n == D.FIRST and "Start" or "Stop " .. tostring(n)
end

-- The chain's quest ids in order. Without a faction both step-1 quests lead.
function D.QuestIDs(faction)
	local ids = {}
	faction = Faction(faction)
	if faction then ids[1] = D.STEP1[faction] else ids[1], ids[2] = D.STEP1.Alliance, D.STEP1.Horde end
	for _, step in ipairs(SHARED) do ids[#ids + 1] = step.quest end
	return ids
end

-- The chain as { { quest, station }, ... }: station = where it is turned in.
function D.Chain(faction)
	local chain = { { quest = D.STEP1[Faction(faction) or "Alliance"], station = 1 } }
	for _, step in ipairs(SHARED) do chain[#chain + 1] = { quest = step.quest, station = step.station } end
	return chain
end

local function IsStep1(questID, faction)
	faction = Faction(faction)
	if faction then return questID == D.STEP1[faction] end
	return questID == D.STEP1.Alliance or questID == D.STEP1.Horde
end

-- The station a customer holding questID needs next: the place where that
-- quest is turned in. nil for a quest outside the chain (or the other
-- faction's step 1 when a faction is given).
function D.StationForQuest(questID, faction)
	questID = tonumber(questID)
	if not questID then return nil end
	if IsStep1(questID, faction) then return 1 end
	for _, step in ipairs(SHARED) do
		if step.quest == questID then return step.station end
	end
end

-- The station needed next from a set of completed quests ({ [id] = true }):
-- 1 when nothing is done, D.DONE when the last quest is.
function D.StationFromCompleted(completed, faction)
	completed = completed or {}
	local chain, last = D.Chain(faction), 0
	if not Faction(faction) and completed[D.STEP1.Horde] then last = 1 end
	for i, step in ipairs(chain) do
		if completed[step.quest] then last = i end
	end
	if last == 0 then return 1 end
	local nextStep = chain[last + 1]
	return nextStep and nextStep.station or D.DONE
end

-- The same from both the quests held now and the completed ones; the
-- furthest answer wins. nil when neither says anything.
function D.StationFromQuests(active, completed, faction)
	local best
	for questID in pairs(active or {}) do
		local s = D.StationForQuest(questID, faction)
		if s and (not best or s > best) then best = s end
	end
	if completed and next(completed) then
		local s = D.StationFromCompleted(completed, faction)
		if s > 1 and (not best or s > best) then best = s end
	end
	return best
end

-- The station a zone belongs to: a zone name ("Loch Modan") or a uiMapID.
-- The start and station 1 depend on the faction (they are each other's
-- mirror); without one both zones count as station 1.
function D.StationForZone(zone, faction)
	if zone == nil then return nil end
	local id = tonumber(zone)
	local name = not id and tostring(zone):lower() or nil
	local function Matches(s)
		if id then return s.uiMapID == id or (s.altZones and s.altZones[id]) or false end
		if s.zone:lower() == name then return true end
		for alt in pairs(s.altZones or {}) do
			if type(alt) == "string" and alt:lower() == name then return true end
		end
		return false
	end
	faction = Faction(faction)
	for _, f in ipairs(faction and { faction } or { "Alliance", "Horde" }) do
		for n, s in ipairs(D.STATION[f]) do
			if Matches(s) then return n end
		end
	end
	if faction and Matches(D.START[faction]) then return D.FIRST end
end

-- The customer's progress as pip states for UI.Pips: station = the one needed
-- next. The first pip is the start, so pip i stands for stop i - 1.
function D.PipStates(station, done)
	local states = {}
	for n = D.FIRST, D.STATIONS do
		states[n + 1] = ((done and done[n]) or (station and n < station)) and "done"
			or n == station and "current" or "pending"
	end
	return states
end

--==========================================================================
--  ATTUNE  (attunement 90 = Horde, 95 = Alliance; done steps are "90-30")
--==========================================================================

D.ATTUNE = { Horde = "90", Alliance = "95" }
-- Attune step id -> what it means. quest = false stands for the faction's step 1.
D.ATTUNE_STEPS = {
	[10]  = { kind = "level" },
	[20]  = { kind = "accept", quest = false },
	[30]  = { kind = "turnin", quest = false },
	[40]  = { kind = "accept", quest = 79192 },
	[50]  = { kind = "turnin", quest = 79192 },
	[60]  = { kind = "accept", quest = 79980 },
	[70]  = { kind = "turnin", quest = 79980 },
	[80]  = { kind = "accept", quest = 79974 },
	[90]  = { kind = "turnin", quest = 79974 },
	[100] = { kind = "accept", quest = 79975 },
	[110] = { kind = "turnin", quest = 79975 },
	[120] = { kind = "accept", quest = 79976 },
	[130] = { kind = "turnin", quest = 79976 },
	[140] = { kind = "end" },
}

-- "95-50" for (faction, step id).
function D.AttuneKey(faction, step)
	local id = D.ATTUNE[Faction(faction) or ""]
	return id and (id .. "-" .. step) or nil
end

-- faction, step id, step info for an Attune key such as "90-110"; nil for
-- keys of other attunements.
function D.AttuneStep(key)
	local id, step = tostring(key):match("^(%d+)%-(%d+)$")
	local faction = id == D.ATTUNE.Horde and "Horde" or id == D.ATTUNE.Alliance and "Alliance" or nil
	step = tonumber(step)
	if not faction or not D.ATTUNE_STEPS[step] then return nil end
	return faction, step, D.ATTUNE_STEPS[step]
end

-- The station needed next from Attune's done keys ({ ["95-30"] = true, ... }
-- or an array of keys). Returns station, faction, known; nil when no key
-- belongs to the chain. known = false: no quest was picked up yet, so station
-- 1 is a guess and the customer may still need the start.
function D.StationFromAttune(doneKeys, faction)
	local active, completed, found = {}, {}, nil
	faction = Faction(faction)
	local function Take(key)
		local f, _, info = D.AttuneStep(key)
		if not f or (faction and f ~= faction) then return end
		found = found or f
		if f ~= found then return end
		if info.kind == "end" then
			completed[79976] = true
		elseif info.kind == "accept" or info.kind == "turnin" then
			local quest = info.quest or D.STEP1[f]
			if info.kind == "turnin" then completed[quest] = true else active[quest] = true end
		end
	end
	for k, v in pairs(doneKeys or {}) do
		if type(k) == "number" then Take(v) elseif v then Take(k) end
	end
	if not found then return nil end
	for quest in pairs(completed) do active[quest] = nil end
	local station = D.StationFromQuests(active, completed, found)
	return station or 1, found, station ~= nil
end
