-- Bag Lady - customers: the list of people being served (who needs which
-- station next, what they paid and owe), the blacklist and the history. All of
-- it lives in ns.db.global, is changed only through this API and is merged
-- with the other warlocks' lists by Sync (the newest change wins; money is
-- kept per warlock so two of them recording payments never lose one).
local ADDON, ns = ...
local M = ns.Module("Customers")
local D = ns.Data

local floor, max, min = math.floor, math.max, math.min

M.STATUSES = { "waiting", "invited", "summoning", "delivered", "finished" }
M.SOURCE_RANK = { manual = 5, summon = 4, unitquest = 3, addon = 2, whisper = 1 }

local STATUS_ORDER = { summoning = 1, invited = 2, waiting = 3, delivered = 4, finished = 5 }
local QUEUED = { waiting = true, invited = true }
local HOUSEKEEPING = 60                 -- seconds between clean-ups
local TOMBSTONE_TTL = 7 * 86400         -- how long a removal is remembered
local BLACKLIST_TTL = 30 * 86400        -- how long an un-blacklisting is remembered
local KEEPALIVE = 600                   -- a grouped customer is re-announced this often at most
local CLOCK_SLACK = 600                 -- synced entries may be this far "in the future"
local MAX_BUCKETS = 16                  -- warlocks whose amounts one entry keeps apart

local function Store() return ns.db.global end
local function Rank(source) return M.SOURCE_RANK[source] or 0 end

-- A name as the key customers are stored under; nil for unreadable input.
local function KeyFor(name)
	if not ns.Readable(name) or type(name) ~= "string" then return nil end
	local full = ns.FullName(name) or name
	local key = ns.NameKey(full)
	if key == "" then return nil end
	return key, ns.DisplayName(full)
end

-- A whole station number 0-5 (0 = the start, 5 = done), or nil.
local function StationNumber(station)
	station = tonumber(station)
	if not station or station ~= floor(station) or station < D.FIRST or station > D.DONE then return nil end
	return station
end

local function Copper(v)
	v = tonumber(v)
	if not v or v ~= v then return 0 end
	return max(0, floor(v + 0.5))
end

-- A whole amount that may be negative (a refund recorded by another warlock).
local function Whole(v)
	v = tonumber(v)
	if not v or v ~= v then return 0 end
	return floor(v + 0.5)
end

local function Owed(entry) return max(0, (entry.charged or 0) - (entry.paid or 0)) end

-- entry.money: what each warlock recorded for this customer, by the name key
-- of the recording character: { paid, charged, at }. Every warlock only ever
-- writes its own record, so merging them one by one loses nothing. An entry
-- that only has totals gets them filed under "?" (nobody in particular).
local function Buckets(entry)
	if type(entry.money) ~= "table" then
		entry.money = {}
		local paid, charged = Copper(entry.paid), Copper(entry.charged)
		if paid > 0 or charged > 0 then
			entry.money["?"] = { paid = paid, charged = charged, at = tonumber(entry.updated) or 0 }
		end
	end
	return entry.money
end

-- paid, charged and owed are the sums over all warlocks.
local function Totals(entry)
	local paid, charged = 0, 0
	for _, m in pairs(Buckets(entry)) do
		paid, charged = paid + (m.paid or 0), charged + (m.charged or 0)
	end
	entry.paid, entry.charged = max(0, paid), max(0, charged)
	entry.owed = Owed(entry)
end

-- Takes another list's records into an entry: per warlock the newer one
-- wins. Returns true when something changed.
local function MergeBuckets(entry, theirs)
	local money, changed = Buckets(entry), false
	for who, m in pairs(theirs) do
		local mine = money[who]
		if not mine or (m.at or 0) > (mine.at or 0) then money[who], changed = m, true end
	end
	if changed then Totals(entry) end
	return changed
end

-- A stop that was delivered stays delivered whichever copy is newer, so the
-- same delivery is never charged a second time. Returns true when ours grew.
local function MergeDone(entry, done)
	local changed = false
	entry.done = entry.done or {}
	for n in pairs(done or {}) do
		if not entry.done[n] then entry.done[n], changed = true, true end
	end
	return changed
end

local function InGroup(entry)
	local unit = ns.Roster()[entry.key] or ns.UnitFor(entry.name)
	return unit ~= nil and unit ~= "player", unit
end

-- Stamps a local change and tells everyone. A local change is always newer
-- than what the entry carried before, so the other warlocks take it.
local function Changed(entry, origin, created)
	origin = origin or "local"
	if origin ~= "sync" then
		local now = ns.Now()
		entry.updated = max(now, (entry.updated or 0) + 1)
		entry.lastSeen = now
		entry.by = ns.PlayerKey()
	end
	if created then ns.Fire("CUSTOMER_ADDED", entry.key, entry, origin) end
	ns.Fire("CUSTOMER_CHANGED", entry.key, entry, origin)
end

-- The station rule: a source at least as trusted as the last one sets the
-- station freely, a weaker one may only move the customer forward.
-- Returns applied, changed.
local function ApplyStation(entry, station, source)
	station = StationNumber(station)
	if not station then return false, false end
	if Rank(source) < Rank(entry.source) and station <= entry.station then return false, false end
	if station == entry.station and source == entry.source then return true, false end
	if station ~= entry.station then
		entry.station = station
		if station == D.DONE then
			entry.status = "finished"
		elseif entry.status == "finished" then
			entry.status = "waiting"
		end
	end
	entry.source = source
	return true, true
end

local function ApplyStatus(entry, status)
	if not STATUS_ORDER[status] or entry.status == status then return false end
	entry.status = status
	if status == "finished" then entry.station = D.DONE end
	return true
end

local function TrimHistory()
	local history, limit = Store().history, ns.Get("customers.historyLimit") or 500
	while #history > limit do table.remove(history, 1) end
end

-- Takes an entry off the list: tombstone, history line, event.
local function Delete(key, reason, origin, at)
	local g = Store()
	local entry = g.customers[key]
	if not entry then return false end
	origin, reason = origin or "local", reason or "manual"
	local now = ns.Now()
	g.customers[key] = nil
	g.removed[key] = at or max(now, (entry.updated or 0) + 1)
	local done = {}
	for n in pairs(entry.done or {}) do done[n] = true end
	g.history[#g.history + 1] = {
		key = key, name = entry.name, faction = entry.faction, class = entry.class, paid = entry.paid or 0,
		done = done, at = now, reason = reason, station = entry.station, summons = entry.summons or 0,
	}
	TrimHistory()
	ns.Fire("CUSTOMER_REMOVED", key, origin, entry, reason)
	return true
end

--==========================================================================
--  LOOKING UP
--==========================================================================

-- The entry stored under a name key.
function M.Get(key)
	if type(key) ~= "string" or not ns.db then return nil end
	return Store().customers[key]
end

-- The entry for a player name as it comes from chat or a unit.
function M.Find(name)
	local key = KeyFor(name)
	return key and M.Get(key) or nil
end

local function Matches(entry, filter)
	if not filter then return true end
	if filter.station and entry.station ~= filter.station then return false end
	local status = filter.status
	if type(status) == "string" then
		if entry.status ~= status then return false end
	elseif type(status) == "table" then
		if not status[entry.status] then return false end
	end
	if filter.inGroup ~= nil and InGroup(entry) ~= (filter.inGroup and true or false) then return false end
	if filter.unpaid ~= nil and ((entry.owed or 0) > 0) ~= (filter.unpaid and true or false) then return false end
	if type(filter.search) == "string" and filter.search ~= "" then
		if not entry.name:lower():find(filter.search:lower(), 1, true) then return false end
	end
	return true
end

local function ByQueue(a, b)
	local ra, rb = a.requestedAt or 0, b.requestedAt or 0
	if ra ~= rb then return ra < rb end
	return a.name < b.name
end

local function ByStatus(a, b)
	local sa, sb = STATUS_ORDER[a.status] or 9, STATUS_ORDER[b.status] or 9
	if sa ~= sb then return sa < sb end
	return ByQueue(a, b)
end

-- Customers matching a filter, the ones to deal with first on top:
-- { station = 0-5, status = "waiting" or { waiting = true }, inGroup = bool,
-- search = "text", unpaid = bool }. Every part is optional.
function M.List(filter)
	local list = {}
	if not ns.db then return list end
	for _, entry in pairs(Store().customers) do
		if Matches(entry, filter) then list[#list + 1] = entry end
	end
	table.sort(list, ByStatus)
	return list
end

-- How many customers match a filter (see List).
function M.Count(filter)
	local n = 0
	if not ns.db then return n end
	for _, entry in pairs(Store().customers) do
		if Matches(entry, filter) then n = n + 1 end
	end
	return n
end

-- A customer's place in the queue for their station (those still waiting or
-- invited, in list order); nil when they are not queued.
function M.Position(key)
	local entry = M.Get(key)
	if not entry or not QUEUED[entry.status] then return nil end
	local n = 1
	for _, other in pairs(Store().customers) do
		if other ~= entry and other.station == entry.station and QUEUED[other.status] and ByStatus(other, entry) then
			n = n + 1
		end
	end
	return n
end

-- The customer to summon next at a station: the first one in list order who
-- is in the group, needs that station and isn't already being summoned.
function M.Next(station)
	station = StationNumber(station)
	if not station or station == D.DONE then return nil end
	for _, entry in ipairs(M.List({ station = station })) do
		if entry.status ~= "summoning" and entry.status ~= "finished" and InGroup(entry) then return entry end
	end
end

--==========================================================================
--  CHANGING
--==========================================================================

-- Adds a customer or updates one. fields: faction, class, level, station,
-- status, notes, quest, requestedAt; the station is subject to the source
-- rule. Returns entry, created - or nil and "self", "blacklisted", "invalid".
function M.Upsert(name, fields, source, origin)
	local key, display = KeyFor(name)
	if not key then return nil, "invalid" end
	if key == ns.PlayerKey() then return nil, "self" end
	source = M.SOURCE_RANK[source] and source or "manual"
	if source ~= "manual" and M.IsBlacklisted(key) then return nil, "blacklisted" end
	fields = type(fields) == "table" and fields or {}
	local g, now = Store(), ns.Now()
	local entry, created, changed = g.customers[key], false, false
	if not entry then
		created = true
		-- Nothing known: someone asking at the start needs the start.
		local station = StationNumber(fields.station) or (ns.MyStation() == D.FIRST and D.FIRST) or 1
		entry = {
			key = key, name = display, station = station, done = {}, source = source,
			status = station == D.DONE and "finished" or "waiting",
			paid = 0, charged = 0, owed = 0, money = {}, summons = 0, notes = "",
			firstSeen = now, lastSeen = now, requestedAt = tonumber(fields.requestedAt) or now,
		}
		g.customers[key] = entry
		g.removed[key] = nil
	else
		if fields.station ~= nil then
			local _, moved = ApplyStation(entry, fields.station, source)
			changed = moved
		end
		-- Someone who was delivered and asks again is back in the queue.
		if source == "whisper" and entry.status == "delivered" and fields.status == nil then
			entry.status, entry.requestedAt = "waiting", tonumber(fields.requestedAt) or now
			changed = true
		elseif type(fields.requestedAt) == "number" and fields.requestedAt ~= entry.requestedAt then
			entry.requestedAt, changed = fields.requestedAt, true
		end
	end
	local faction = D.Faction(fields.faction)
	if faction and faction ~= entry.faction then entry.faction, changed = faction, true end
	if type(fields.class) == "string" and fields.class ~= "" and fields.class ~= entry.class then
		entry.class, changed = fields.class, true
	end
	local level = tonumber(fields.level)
	if level and level > 0 and level ~= entry.level then entry.level, changed = level, true end
	local quest = tonumber(fields.quest)
	if quest and quest ~= entry.quest then entry.quest, changed = quest, true end
	if type(fields.notes) == "string" and ns.Trim(fields.notes) ~= entry.notes then
		entry.notes, changed = ns.Trim(fields.notes), true
	end
	if fields.status ~= nil and ApplyStatus(entry, fields.status) then changed = true end
	if created or changed then
		Changed(entry, origin, created)
	else
		entry.lastSeen = now
	end
	return entry, created
end

-- Sets the station a customer needs next (0-5) if the source may; 5 marks
-- them finished. Returns whether the source was accepted.
function M.SetStation(key, station, source, origin)
	local entry = M.Get(key)
	if not entry then return false end
	source = M.SOURCE_RANK[source] and source or "manual"
	local applied, changed = ApplyStation(entry, station, source)
	if changed then Changed(entry, origin) end
	return applied
end

-- A summon to station n (0-4) arrived: n is done, the next station is n + 1.
-- A second summon to a stop they already passed counts as a summon but
-- doesn't move them back; CUSTOMER_DELIVERED says so with repeated = true.
function M.MarkDelivered(key, station, origin)
	local entry = M.Get(key)
	station = StationNumber(station)
	if not entry or not station or station == D.DONE then return false end
	entry.done = entry.done or {}
	local repeated = entry.done[station] == true
	entry.done[station] = true
	if station + 1 >= (entry.station or 1) then entry.station, entry.source = station + 1, "summon" end
	entry.status = entry.station == D.DONE and "finished" or "delivered"
	entry.summons = (entry.summons or 0) + 1
	origin = origin or "local"
	if origin ~= "sync" then ns.Fire("CUSTOMER_DELIVERED", key, station, entry, repeated) end
	if M.Get(key) == entry then Changed(entry, origin) end
	return true
end

-- false for an unknown customer or status; nothing happens when unchanged.
function M.SetStatus(key, status, origin)
	local entry = M.Get(key)
	if not entry or not STATUS_ORDER[status] then return false end
	if ApplyStatus(entry, status) then Changed(entry, origin) end
	return true
end

-- The operator's note on a customer.
function M.SetNote(key, text)
	local entry = M.Get(key)
	if not entry then return false end
	text = ns.Trim(ns.Readable(text) and text or "")
	if text ~= entry.notes then
		entry.notes = text
		Changed(entry)
	end
	return true
end

-- The customer was seen just now (keeps them from expiring).
function M.Touch(key)
	local entry = M.Get(key)
	if entry then entry.lastSeen = ns.Now() end
end

-- Adds to (or, with a negative amount, takes off) what this warlock recorded.
local function AddMoney(key, field, copper, origin)
	local entry = M.Get(key)
	copper = tonumber(copper)
	if not entry or not copper or copper ~= copper then return false end
	local money, me = Buckets(entry), ns.PlayerKey()
	local mine = money[me]
	if not mine then
		mine = { paid = 0, charged = 0, at = 0 }
		money[me] = mine
	end
	-- The total never goes below zero, whoever recorded the rest of it.
	copper = max(floor(copper + 0.5), -(entry[field] or 0))
	mine[field] = (mine[field] or 0) + copper
	mine.at = max(ns.Now(), (mine.at or 0) + 1)
	Totals(entry)
	Changed(entry, origin)
	return true
end

-- Gold received from a customer.
function M.AddPayment(key, copper, origin) return AddMoney(key, "paid", copper, origin) end

-- Gold a customer was charged for a summon.
function M.AddCharge(key, copper, origin) return AddMoney(key, "charged", copper, origin) end

-- Takes a customer off the list. reason: "manual", "expired", "finished", "blacklist".
function M.Remove(key, reason, origin)
	if type(key) ~= "string" or not ns.db then return false end
	if not Store().customers[key] then
		local entry = M.Find(key)
		if not entry then return false end
		key = entry.key
	end
	return Delete(key, reason, origin)
end

--==========================================================================
--  BLACKLIST AND HISTORY
--==========================================================================

-- true and the record when a name is on the blacklist.
function M.IsBlacklisted(name)
	local key = KeyFor(name)
	local record = key and ns.db and Store().blacklist[key]
	if record and not record.removed then return true, record end
	return false
end

-- Blocks a player and drops them from the customer list.
function M.Blacklist(name, reason, origin)
	local key, display = KeyFor(name)
	if not key or key == ns.PlayerKey() then return false end
	local g = Store()
	local old, entry = g.blacklist[key], g.customers[key]
	g.blacklist[key] = {
		name = entry and entry.name or display,
		reason = ns.Trim(ns.Readable(reason) and reason or ""),
		at = max(ns.Now(), (old and old.at or 0) + 1), by = ns.PlayerKey(),
	}
	Delete(key, "blacklist", origin)
	ns.Fire("BLACKLIST_CHANGED", key, origin or "local")
	return true
end

-- Lifts a block. The record stays as a tombstone so sync doesn't bring it back.
function M.Unblacklist(name, origin)
	local key = KeyFor(name)
	local record = key and Store().blacklist[key]
	if not record or record.removed then return false end
	record.removed, record.at, record.by = true, max(ns.Now(), (record.at or 0) + 1), ns.PlayerKey()
	ns.Fire("BLACKLIST_CHANGED", key, origin or "local")
	return true
end

-- The blacklist for the options page, sorted by name.
function M.BlacklistList()
	local list = {}
	for key, record in pairs(Store().blacklist) do
		if not record.removed then
			list[#list + 1] = { key = key, name = record.name or key, reason = record.reason or "", at = record.at, by = record.by }
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

-- Past customers, newest first; search filters by name.
function M.History(search)
	local list, history = {}, Store().history
	search = type(search) == "string" and search ~= "" and search:lower() or nil
	for i = #history, 1, -1 do
		local h = history[i]
		if not search or tostring(h.name or ""):lower():find(search, 1, true) then list[#list + 1] = h end
	end
	return list
end

-- Clears "customers", "history", "blacklist" or "all". Customers and
-- blacklist records leave tombstones so a sync doesn't undo the wipe.
function M.Wipe(what)
	local g, now = Store(), ns.Now()
	local all = what == "all"
	if all or what == "customers" then
		for key, entry in pairs(g.customers) do
			g.removed[key] = max(now, (entry.updated or 0) + 1)
		end
		wipe(g.customers)
		ns.Fire("CUSTOMER_REMOVED", nil, "local", nil, "wipe")
	end
	if all or what == "history" then wipe(g.history) end
	if all or what == "blacklist" then
		for _, record in pairs(g.blacklist) do
			if not record.removed then
				record.removed, record.at, record.by = true, max(now, (record.at or 0) + 1), ns.PlayerKey()
			end
		end
		ns.Fire("BLACKLIST_CHANGED", nil, "local")
	end
end

--==========================================================================
--  SYNC  (called by Sync with data from another warlock)
--==========================================================================

-- A clean copy of a foreign entry; nil when it isn't one.
local function Sanitize(entry)
	if type(entry) ~= "table" or type(entry.name) ~= "string" or type(entry.updated) ~= "number" then return nil end
	local name = ns.DisplayName(entry.name)
	local key = ns.NameKey(name)
	local station = StationNumber(entry.station)
	if key == "" or #name > 64 or not station then return nil end
	local now = ns.Now()
	local copy = {
		key = key, name = name, station = station, done = {},
		faction = D.Faction(entry.faction),
		class = type(entry.class) == "string" and entry.class or nil,
		level = tonumber(entry.level),
		status = STATUS_ORDER[entry.status] and entry.status or "waiting",
		source = M.SOURCE_RANK[entry.source] and entry.source or "whisper",
		quest = tonumber(entry.quest),
		summons = Copper(entry.summons),
		notes = type(entry.notes) == "string" and entry.notes:sub(1, 255) or "",
		firstSeen = tonumber(entry.firstSeen) or now, lastSeen = tonumber(entry.lastSeen) or now,
		requestedAt = tonumber(entry.requestedAt) or now,
		by = type(entry.by) == "string" and entry.by or "",
		updated = entry.updated,
	}
	if type(entry.done) == "table" then
		for n = D.FIRST, D.STATIONS do
			if entry.done[n] then copy.done[n] = true end
		end
	end
	if station == D.DONE then copy.status = "finished" elseif copy.status == "finished" then copy.status = "waiting" end
	if type(entry.money) == "table" then
		local n = 0
		copy.money = {}
		for who, m in pairs(entry.money) do
			if n < MAX_BUCKETS and type(who) == "string" and who ~= "" and #who <= 64 and type(m) == "table" then
				n = n + 1
				copy.money[who] = { paid = Whole(m.paid), charged = Whole(m.charged), at = tonumber(m.at) or 0 }
			end
		end
	else
		copy.paid, copy.charged = Copper(entry.paid), Copper(entry.charged)
	end
	Totals(copy)
	return copy
end

-- Takes another warlock's entry when it is newer than ours and newer than
-- our removal of that customer. Changes made in the same second are settled
-- by the changer's name so both sides end up with the same entry. The money
-- records are merged warlock by warlock either way, so a payment recorded on
-- one warlock survives a newer change made on another.
function M.Merge(entry)
	local copy = Sanitize(entry)
	if not copy or copy.key == ns.PlayerKey() then return false end
	if copy.updated > ns.Now() + CLOCK_SLACK then return false end
	local g, key = Store(), copy.key
	if g.removed[key] and g.removed[key] >= copy.updated then return false end
	local block = g.blacklist[key]
	if block and not block.removed and (block.at or 0) >= copy.updated then return false end
	local ours = g.customers[key]
	if not ours then
		g.customers[key] = copy
		g.removed[key] = nil
		Changed(copy, "sync", true)
		return true
	end
	local mine = ours.updated or 0
	if copy.updated < mine or (copy.updated == mine and copy.by <= (ours.by or "")) then
		local money, done = MergeBuckets(ours, copy.money), MergeDone(ours, copy.done)
		if not (money or done) then return false end
		ns.Fire("CUSTOMER_CHANGED", key, ours, "sync")
		return true
	end
	-- Theirs replaces ours in place, so rows and buttons holding the entry see it.
	local money, done = Buckets(ours), ours.done
	wipe(ours)
	for k, v in pairs(copy) do ours[k] = v end
	MergeBuckets(ours, money)
	MergeDone(ours, done)
	g.removed[key] = nil
	Changed(ours, "sync")
	return true
end

-- Another warlock removed a customer at a time: ours goes too unless it
-- changed after that. A customer standing in our own group doesn't expire
-- on someone else's word - their entry is announced again instead.
function M.MergeRemoved(key, at, reason)
	at = tonumber(at)
	if type(key) ~= "string" or key == "" or not at or at > ns.Now() + CLOCK_SLACK then return false end
	local g = Store()
	local ours = g.customers[key]
	if not ours then
		if at > (g.removed[key] or 0) then g.removed[key] = at end
		return false
	end
	if (ours.updated or 0) >= at then return false end
	if reason == "expired" and InGroup(ours) then
		ours.updated = at
		Changed(ours)
		return false
	end
	return Delete(key, type(reason) == "string" and reason or "manual", "sync", at)
end

-- Another warlock's blacklist record (or its removal): the newer one wins.
function M.MergeBlacklist(key, record)
	if type(key) ~= "string" or key == "" or type(record) ~= "table" or type(record.at) ~= "number" then return false end
	if key == ns.PlayerKey() or record.at > ns.Now() + CLOCK_SLACK then return false end
	local g = Store()
	local ours = g.blacklist[key]
	if ours and (ours.at or 0) >= record.at then return false end
	g.blacklist[key] = {
		name = type(record.name) == "string" and ns.DisplayName(record.name):sub(1, 64) or key,
		reason = type(record.reason) == "string" and record.reason:sub(1, 255) or "",
		at = record.at, by = type(record.by) == "string" and record.by or "",
		removed = record.removed and true or nil,
	}
	if not record.removed then Delete(key, "blacklist", "sync") end
	ns.Fire("BLACKLIST_CHANGED", key, "sync")
	return true
end

-- Everything a full sync sends (the live tables - read only).
function M.Export()
	local g = Store()
	return { customers = g.customers, removed = g.removed, blacklist = g.blacklist }
end

--==========================================================================
--  HOUSEKEEPING
--==========================================================================

-- Drops customers nobody has seen for a while, finished ones after their
-- grace time, old tombstones and surplus history. Runs about once a minute.
function M.Housekeeping()
	if not ns.db then return end
	local g, now = Store(), ns.Now()
	local expiry = (ns.Get("service.expiry") or 0) * 60
	local keep = (ns.Get("customers.keepFinished") or 0) * 60
	local keepalive = expiry > 0 and min(KEEPALIVE, expiry / 2) or KEEPALIVE
	local expired, finished, alive = {}, {}, {}
	for key, entry in pairs(g.customers) do
		if entry.status == "finished" then
			if now - (entry.updated or 0) > keep then finished[#finished + 1] = key end
		elseif InGroup(entry) then
			entry.lastSeen = now
			-- The other warlocks only learn that a customer is still around
			-- from a change, so a quiet one in the group is announced again.
			if now - (entry.updated or 0) > keepalive then alive[#alive + 1] = entry end
		elseif expiry > 0 and now - (entry.lastSeen or 0) > expiry then
			expired[#expired + 1] = key
		end
	end
	for _, key in ipairs(expired) do Delete(key, "expired") end
	for _, key in ipairs(finished) do Delete(key, "finished") end
	for _, entry in ipairs(alive) do Changed(entry) end
	for key, at in pairs(g.removed) do
		if now - at > TOMBSTONE_TTL then g.removed[key] = nil end
	end
	for key, record in pairs(g.blacklist) do
		if record.removed and now - (record.at or 0) > BLACKLIST_TTL then g.blacklist[key] = nil end
	end
	TrimHistory()
end

-- Customers who are in the group: remember class, faction and level, mark
-- the waiting ones as invited (they accepted) and keep them from expiring.
local function OnRoster()
	if not ns.db then return end
	local customers, now = Store().customers, ns.Now()
	for key, unit in pairs(ns.Roster()) do
		local entry = unit ~= "player" and customers[key]
		if entry then
			local changed = false
			local class, faction = ns.UnitClass(unit), ns.Faction(unit)
			if class and class ~= entry.class then entry.class, changed = class, true end
			if faction and faction ~= entry.faction then entry.faction, changed = faction, true end
			local ok, level = pcall(UnitLevel, unit)
			if ok and ns.Readable(level) and type(level) == "number" and level > 0 and level ~= entry.level then
				entry.level, changed = level, true
			end
			if entry.status == "waiting" then entry.status, changed = "invited", true end
			if changed then Changed(entry) else entry.lastSeen = now end
		end
	end
end
ns.Listen("ROSTER_CHANGED", OnRoster)

function M:Enable()
	OnRoster()
	C_Timer.NewTicker(HOUSEKEEPING, function()
		if not InCombatLockdown() then M.Housekeeping() end
	end)
end
