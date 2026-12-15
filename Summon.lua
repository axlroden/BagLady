-- Bag Lady - summoning: the secure click actions of the customer rows and of
-- the "Summon next" button, what happens when a Ritual of Summoning goes off
-- (status, whisper, call for clicks), noticing the arrival, and soul shards.
-- Secure attributes can't change in combat, so binding waits for its end.
local ADDON, ns = ...
local UI = ns.UI
local M = ns.Module("Summon")
local format = string.format

local CLICK_WINDOW = 12       -- seconds a row click names the target of the next Ritual
local CAST_WINDOW = 20        -- seconds a started cast is remembered
local SUMMON_TIMEOUT = 150    -- seconds before an unanswered summon is given up
local RECAST_GAP = 8          -- a second "cast succeeded" for the same customer inside this is the same Ritual
local STATUS_PENDING, STATUS_ACCEPTED, STATUS_DECLINED = 1, 2, 3
local ROW_ATTRIBUTES = { "type1", "spell1", "unit1", "macrotext1", "type2", "unit2", "macrotext2", "shift-type1" }

local nextBtn
local clicked                 -- { key, at }: the row or button clicked last
local casting                 -- { key, name, at }: who the Ritual being cast is for
local active = {}             -- name key -> { station, at, pending }: summons under way
local shards                  -- soul shards counted last
local nextQueued = false      -- "Summon next" is re-pointed on the next frame
local warnedUnpaid = {}       -- name key -> GetTime() of the last "owes" line
local ticker

local function Customers() return ns.modules.Customers end
local function RitualName() return ns.SpellName(ns.RITUAL_OF_SUMMONING) or "Ritual of Summoning" end

--==========================================================================
--  STATE
--==========================================================================

function M.MyStation() return ns.MyStation() end

-- Soul shards in the bags.
local SHARD_IDS = { ns.SOUL_SHARD }
function M.Shards() return ns.ItemCount(SHARD_IDS) end

-- The customer the "Summon next" button is for.
function M.Next()
	local C, station = Customers(), ns.MyStation()
	if not (C and C.Next and station) then return nil end
	return C.Next(station)
end

-- Whether a customer can be summoned now. "unpaid" comes with ok = true:
-- it is a warning, not a refusal.
function M.CanSummon(entry)
	if not entry or not ns.UnitFor(entry.name) then return false, "nogroup" end
	local station = ns.MyStation()
	if not station then return false, "nostation" end
	if M.Shards() == 0 then return false, "noshards" end
	if entry.station ~= station then return false, "wrongstation" end
	local found, unpaid = ns.Call("Payments", "IsUnpaid", entry)
	if found and unpaid then return true, "unpaid" end
	return true
end

-- 0 none, 1 pending, 2 accepted, 3 declined.
local function IncomingStatus(unit)
	local fn = C_IncomingSummon and C_IncomingSummon.IncomingSummonStatus
	if not fn or not unit then return 0 end
	local ok, status = pcall(fn, unit)
	if ok and ns.Readable(status) and type(status) == "number" then return status end
	return 0
end

-- The status column of a customer row: text and its colour.
function M.StatusText(entry)
	local T = UI.Theme()
	if not entry then return "", T.muted end
	local status = entry.status
	if status == "finished" or entry.station == ns.Data.DONE then return "done", UI.GOOD end
	if status == "summoning" then
		local s = IncomingStatus(ns.UnitFor(entry.name))
		if s == STATUS_PENDING then return "pending", UI.WARN end
		if s == STATUS_ACCEPTED then return "accepted", UI.GOOD end
		if s == STATUS_DECLINED then return "declined", UI.BAD end
		return "summoning...", T.accent
	end
	if status == "delivered" then
		return "at " .. ns.Data.StationName((entry.station or 1) - 1, entry.faction or ns.Faction()), UI.GOOD
	end
	if status == "invited" then return "invited", T.fg end
	local since = entry.requestedAt or entry.firstSeen
	if not since then return "waiting", T.muted end
	return "waiting " .. ns.FormatTime(ns.Now() - since), T.muted
end

--==========================================================================
--  SECURE ROWS
--==========================================================================

-- A click on a row or on "Summon next" names who the next Ritual is for.
local function Clicked(entry)
	clicked = { key = entry.key, at = GetTime() }
	local found, unpaid = ns.Call("Payments", "IsUnpaid", entry)
	if found and unpaid then
		local now = GetTime()
		if not warnedUnpaid[entry.key] or now - warnedUnpaid[entry.key] > 30 then
			warnedUnpaid[entry.key] = now
			ns.Print(format("%s still owes %s.", entry.name, ns.Money(entry.owed or 0)))
			ns.Alert("warn")
		end
	end
end

-- Whispers the "what to click here" line again.
local function WhisperStep(entry)
	ns.Whisper(entry.name, ns.Message("step", entry))
end

-- The secure action runs on the press or on the release, depending on the
-- client's "cast on key down" setting, so a left click is noted on both: the
-- cast may already be under way when the release arrives. Everything else
-- acts on the release only.
local function RowPostClick(self, button, down)
	local entry = self.entry
	if not entry then return end
	if button == "LeftButton" and not IsShiftKeyDown() then return Clicked(entry) end
	if down then return end
	if button == "MiddleButton" then
		ns.Call("Customers", "Remove", entry.key)
	elseif button == "LeftButton" then
		WhisperStep(entry)
	end
end

-- Once per secure row: the non-secure side of its clicks.
function M.SetupRow(button)
	if not button or button.bagLadySummon then return end
	button.bagLadySummon = true
	button:HookScript("PostClick", RowPostClick)
end

-- Points a row at a customer (nil clears it): left = Ritual of Summoning on
-- them, right = target them, shift + left = no cast. Group members go by
-- unit token; anyone else by a macro on their name. Does nothing in combat.
function M.BindRow(button, entry)
	if not button then return false end
	if InCombatLockdown() then
		ns.AfterCombat("BagLadySummonRows", function() ns.Call("MainWindow", "Refresh") end)
		return false
	end
	button.entry = entry
	if not entry then
		for _, attribute in ipairs(ROW_ATTRIBUTES) do button:SetAttribute(attribute, nil) end
		return true
	end
	local unit = ns.UnitFor(entry.name)
	if unit then
		button:SetAttribute("type1", "spell")
		button:SetAttribute("spell1", RitualName())
		button:SetAttribute("unit1", unit)
		button:SetAttribute("macrotext1", nil)
		button:SetAttribute("type2", "target")
		button:SetAttribute("unit2", unit)
		button:SetAttribute("macrotext2", nil)
	else
		button:SetAttribute("type1", "macro")
		button:SetAttribute("macrotext1", "/target " .. entry.name .. "\n/cast " .. RitualName())
		button:SetAttribute("spell1", nil)
		button:SetAttribute("unit1", nil)
		button:SetAttribute("type2", "macro")
		button:SetAttribute("macrotext2", "/target " .. entry.name)
		button:SetAttribute("unit2", nil)
	end
	-- Shift + left only whispers; an action type without a handler does nothing.
	button:SetAttribute("shift-type1", "none")
	return true
end

-- Re-points "Summon next" at whoever is first for this station.
local function BindNext()
	if not nextBtn then return end
	local entry = M.Next()
	local unit = entry and ns.UnitFor(entry.name)
	nextBtn:SetAttribute("type", unit and "spell" or nil)
	nextBtn:SetAttribute("spell", RitualName())
	nextBtn:SetAttribute("unit", unit)
	nextBtn.entry = unit and entry or nil
	nextBtn:SetText(unit and ("Summon " .. ns.FirstName(entry.name)) or "Summon next")
	nextBtn:SetDisabled(not unit)
end

-- Once per frame however many customers changed (a full sync changes them all).
local function UpdateNext()
	if not nextBtn or nextQueued then return end
	nextQueued = true
	C_Timer.After(0, function()
		nextQueued = false
		ns.AfterCombat("BagLadySummonNext", BindNext)
	end)
end

-- The secure "Summon next" button; the caller sizes and places it.
function M.NextButton(parent)
	if nextBtn then return nextBtn end
	nextBtn = UI.Button(parent, "Summon next", 120, 24, nil, true,
		"Cast Ritual of Summoning on the next customer for your station.", "SecureActionButtonTemplate")
	nextBtn:RegisterForClicks("AnyUp", "AnyDown")
	nextBtn:HookScript("PostClick", function(self)
		if self.entry and not self.disabled then Clicked(self.entry) end
	end)
	-- A global name so it can be used in a macro: /click BagLadySummonNext
	_G.BagLadySummonNext = nextBtn
	ns.AfterCombat("BagLadySummonNext", BindNext)
	return nextBtn
end

for _, event in ipairs({ "CUSTOMER_CHANGED", "CUSTOMER_REMOVED", "ROSTER_CHANGED", "STATION_CHANGED" }) do
	ns.Listen(event, UpdateNext)
end

--==========================================================================
--  THE RITUAL
--==========================================================================

local function IsRitual(spellID)
	if not ns.Readable(spellID) then return false end
	if spellID == ns.RITUAL_OF_SUMMONING then return true end
	local name = ns.SpellName(spellID)
	return name ~= nil and name == RitualName()
end

-- Who a Ritual cast right now is for: the row clicked a moment ago, else
-- the target. Returns the name key (nil for a non-customer) and the name.
local function CastTarget()
	local C = Customers()
	if clicked and GetTime() - clicked.at <= CLICK_WINDOW then
		local entry = C and C.Get(clicked.key)
		if entry then return entry.key, entry.name end
	end
	local name = ns.UnitFullName("target")
	if not name or ns.IsMe(name) then return nil end
	local entry = C and C.Find(name)
	return entry and entry.key or nil, name
end

ns.OnUnit("UNIT_SPELLCAST_START", "player", function(unit, _, spellID)
	if not ns.Readable(unit, spellID) or unit ~= "player" or not IsRitual(spellID) then return end
	local key, name = CastTarget()
	casting = name and { key = key, name = name, at = GetTime() } or nil
end)

ns.OnUnit("UNIT_SPELLCAST_INTERRUPTED", "player", function(unit, _, spellID)
	if not ns.Readable(unit, spellID) or unit ~= "player" or not IsRitual(spellID) then return end
	casting, clicked = nil, nil
end)

-- The Ritual went off: the customer is being summoned.
ns.OnUnit("UNIT_SPELLCAST_SUCCEEDED", "player", function(unit, _, spellID)
	if not ns.Readable(unit, spellID) or unit ~= "player" or not IsRitual(spellID) then return end
	local key, name
	if casting and GetTime() - casting.at <= CAST_WINDOW then
		key, name = casting.key, casting.name
	else
		key, name = CastTarget()
	end
	casting, clicked = nil, nil
	if not name or not ns.Running() then return end   -- stopped: a Ritual for anyone, said nothing
	local C = Customers()
	local entry = C and key and C.Get(key)
	if not entry then
		-- A helper or friend: ask for clicks, whisper nobody.
		ns.Announce(ns.Message("clickers", nil, { name = ns.FirstName(name), fullname = name }))
		return
	end
	-- Should the client report one Ritual twice (the cast, then its channel),
	-- the customer is told once.
	if active[key] and GetTime() - active[key].at < RECAST_GAP then return end
	active[key] = { station = ns.MyStation(), at = GetTime() }
	C.SetStatus(key, "summoning")
	entry = C.Get(key) or entry
	ns.Fire("SUMMON_STARTED", key, entry)
	ns.Whisper(entry.name, ns.Message("incoming", entry))
	ns.Announce(ns.Message("clickers", entry))
end)

--==========================================================================
--  ARRIVAL
--==========================================================================

local function InRange(unit)
	if not UnitInRange then return false end
	local ok, inRange, checked = pcall(UnitInRange, unit)
	if not ok or not ns.Readable(inRange, checked) then return false end
	return inRange and checked and true or false
end

-- True when a group member's map is the one of this station.
local function AtStation(unit, station, faction)
	local fn = C_Map and C_Map.GetBestMapForUnit
	if not fn or not station then return false end
	local ok, map = pcall(fn, unit)
	if not ok or not ns.Readable(map) then return false end
	return ns.Data.StationForZone(map, faction or ns.Faction()) == station
end

-- The customer stands at the station: count the summon and tell them what
-- to click.
local function Arrived(key, entry, station)
	local C = Customers()
	active[key] = nil
	if station and ns.Get("quests.summonAdvance") then
		C.MarkDelivered(key, station)
	else
		C.SetStatus(key, "invited")
	end
	entry = C.Get(key) or entry
	ns.Whisper(entry.name, ns.Message(station == ns.Data.STATIONS and "finished" or "step", entry))
end

-- The summon came to nothing: back to waiting for the next try.
local function GiveUp(key, entry, why)
	local C = Customers()
	active[key] = nil
	if entry.status == "summoning" then
		C.SetStatus(key, ns.UnitFor(entry.name) and "invited" or "waiting")
	end
	ns.Print(format("%s %s.", entry.name, why))
end

-- Follows the summons under way (once a second).
local function Watch()
	local C = Customers()
	if not C or not next(active) then return end
	local now, keys = GetTime(), {}
	for key in pairs(active) do keys[#keys + 1] = key end
	for _, key in ipairs(keys) do
		local a, entry = active[key], C.Get(key)
		if not entry or entry.status ~= "summoning" then
			active[key] = nil
		else
			local unit = ns.UnitFor(entry.name)
			local status = unit and IncomingStatus(unit) or 0
			if status == STATUS_PENDING then a.pending = true end
			if unit and (status == STATUS_ACCEPTED or InRange(unit)
				or (a.pending and status == 0 and AtStation(unit, a.station, entry.faction))) then
				Arrived(key, entry, a.station)
			elseif status == STATUS_DECLINED then
				GiveUp(key, entry, "declined the summon")
			elseif now - a.at > SUMMON_TIMEOUT then
				GiveUp(key, entry, "did not take the summon")
			end
		end
	end
end
M.Watch = Watch

-- The summons under way: { [name key] = { station, at, pending } } (read only).
function M.Active() return active end

--==========================================================================
--  SOUL SHARDS
--==========================================================================

local function CountShards()
	local count = M.Shards()
	if count == shards then return end
	local before = shards
	shards = count
	ns.Fire("SHARDS_CHANGED", count)
	UpdateNext()
	if not before or count >= before then return end
	local low = ns.Get("service.lowShards") or 0
	if count == 0 then
		ns.Print("you are out of soul shards.")
		ns.Alert("warn")
	elseif count <= low and before > low then
		ns.Print(format("only %d soul shard%s left.", count, count == 1 and "" or "s"))
	end
end
-- BAG_UPDATE fires once per bag, often many times in one frame (looting,
-- sorting, a vendor): the shards are counted once, on the next frame.
local countQueued = false
local function CountQueued()
	countQueued = false
	CountShards()
end
ns.On("BAG_UPDATE", function()
	if countQueued then return end
	countQueued = true
	C_Timer.After(0, CountQueued)
end)

function M:Enable()
	CountShards()
	if not ticker then ticker = C_Timer.NewTicker(1, Watch) end
end

function M:Apply()
	UpdateNext()
end
