-- A small Customers module for the Requests / Payments / Summon / Ads tests:
-- the calls those modules make, with the behaviour CONTRACT.md describes, on a
-- private table. It replaces ns.modules.Customers so the tests don't depend on
-- the real list being present. Usage (in a test file):
--   local dir = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$")
--   local C = loadstring(WoW.ReadFile(dir .. "/customers_stub.lua"))(ns)
local ns = ...
local C = { entries = {}, blacklist = {}, calls = {} }
local ORDER = { summoning = 1, invited = 2, waiting = 3, delivered = 4, finished = 5 }
local RANK = { manual = 5, summon = 4, unitquest = 3, addon = 2, whisper = 1 }

local function Log(name, ...) C.calls[#C.calls + 1] = { name, ... } end
local function Owed(e) e.owed = math.max(0, e.charged - e.paid) end

function C.Get(key) return key and C.entries[key] or nil end
function C.Find(name)
	if not ns.Readable(name) then return nil end
	return C.entries[ns.NameKey(ns.FullName(name) or name)]
end
function C.IsBlacklisted(name)
	local record = C.blacklist[ns.NameKey(ns.FullName(name) or name)]
	return record ~= nil, record
end
function C.Blacklist(name, reason)
	local key = ns.NameKey(name)
	C.blacklist[key] = { name = name, reason = reason, at = ns.Now() }
	C.Remove(key, "blacklist")
end

function C.SetStation(key, station, source, origin)
	local e = C.entries[key]
	if not e or not station or station < 1 or station > 5 then return false end
	if (RANK[source] or 0) < (RANK[e.source] or 0) and station <= e.station then return false end
	e.station, e.source = station, source
	if station == 5 then e.status = "finished" elseif e.status == "finished" then e.status = "waiting" end
	ns.Fire("CUSTOMER_CHANGED", key, e, origin or "local")
	return true
end

function C.Upsert(name, fields, source, origin)
	Log("Upsert", name, fields, source)
	fields, origin = fields or {}, origin or "local"
	name = ns.FullName(name) or name
	if ns.IsMe(name) then return nil, "self" end
	if source ~= "manual" and C.IsBlacklisted(name) then return nil, "blacklisted" end
	local key, now = ns.NameKey(name), ns.Now()
	local e, created = C.entries[key], false
	if not e then
		created = true
		e = { key = key, name = name, station = fields.station or 1, status = "waiting", source = source,
			paid = 0, charged = 0, owed = 0, summons = 0, done = {}, firstSeen = now, lastSeen = now,
			requestedAt = now, updated = now }
		C.entries[key] = e
	elseif fields.station then
		if (RANK[source] or 0) >= (RANK[e.source] or 0) or fields.station > e.station then
			e.station, e.source = fields.station, source
		end
	end
	for _, k in ipairs({ "faction", "class", "level", "status", "notes", "quest", "requestedAt" }) do
		if fields[k] ~= nil then e[k] = fields[k] end
	end
	e.updated = now
	if created then ns.Fire("CUSTOMER_ADDED", key, e, origin) end
	ns.Fire("CUSTOMER_CHANGED", key, e, origin)
	return e, created
end

function C.SetStatus(key, status, origin)
	local e = C.entries[key]
	if not e or not ORDER[status] then return false end
	if e.status ~= status then
		e.status = status
		ns.Fire("CUSTOMER_CHANGED", key, e, origin or "local")
	end
	return true
end

function C.MarkDelivered(key, station, origin)
	local e = C.entries[key]
	if not e then return end
	Log("MarkDelivered", key, station)
	local repeated = e.done[station] == true
	e.done[station], e.summons = true, e.summons + 1
	if station + 1 >= e.station then e.station, e.source = station + 1, "summon" end
	e.status = e.station == 5 and "finished" or "delivered"
	ns.Fire("CUSTOMER_DELIVERED", key, station, e, repeated)
	ns.Fire("CUSTOMER_CHANGED", key, e, origin or "local")
end

function C.Touch(key)
	local e = C.entries[key]
	if e then e.lastSeen = ns.Now() end
end

function C.AddPayment(key, copper, origin)
	local e = C.entries[key]
	if not e then return end
	e.paid = e.paid + copper
	Owed(e)
	ns.Fire("CUSTOMER_CHANGED", key, e, origin or "local")
end

function C.AddCharge(key, copper, origin)
	local e = C.entries[key]
	if not e then return end
	e.charged = e.charged + copper
	Owed(e)
	ns.Fire("CUSTOMER_CHANGED", key, e, origin or "local")
end

function C.Remove(key, reason, origin)
	local e = C.entries[key]
	if not e then return false end
	Log("Remove", key, reason)
	C.entries[key] = nil
	ns.Fire("CUSTOMER_REMOVED", key, origin or "local", e)
	return true
end

function C.List(filter)
	filter = filter or {}
	local list = {}
	for _, e in pairs(C.entries) do
		local ok = true
		if filter.station and e.station ~= filter.station then ok = false end
		if type(filter.status) == "string" and e.status ~= filter.status then ok = false end
		if type(filter.status) == "table" and not filter.status[e.status] then ok = false end
		if filter.inGroup ~= nil and (ns.UnitFor(e.name) ~= nil) ~= filter.inGroup then ok = false end
		if ok then list[#list + 1] = e end
	end
	table.sort(list, function(a, b)
		if ORDER[a.status] ~= ORDER[b.status] then return ORDER[a.status] < ORDER[b.status] end
		if a.requestedAt ~= b.requestedAt then return a.requestedAt < b.requestedAt end
		return a.name < b.name
	end)
	return list
end
function C.Count(filter) return #C.List(filter) end

function C.Position(key)
	local e = C.entries[key]
	if not e then return nil end
	for i, other in ipairs(C.List({ station = e.station, status = { waiting = true, invited = true } })) do
		if other.key == key then return i end
	end
end

function C.Next(station)
	for _, e in ipairs(C.List({ station = station })) do
		if ns.UnitFor(e.name) and e.status ~= "summoning" and e.status ~= "finished" then return e end
	end
end

function C.Export() return { customers = C.entries, removed = {}, blacklist = C.blacklist } end

-- Anything else other modules ask for comes from the real list when it is
-- loaded (it works on its own, empty tables).
local real = ns.modules.Customers
if real and real ~= C then setmetatable(C, { __index = real }) end
ns.modules.Customers = C
return C
