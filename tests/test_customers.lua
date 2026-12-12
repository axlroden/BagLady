local ADDON, ns, T = ...
local S = WoW.state
local C = ns.modules.Customers
local g = ns.db.global

local events = {}
for _, name in ipairs({ "CUSTOMER_ADDED", "CUSTOMER_CHANGED", "CUSTOMER_DELIVERED", "CUSTOMER_REMOVED", "BLACKLIST_CHANGED" }) do
	ns.Listen(name, function(a, b, c, d) events[#events + 1] = { name = name, a, b, c, d } end)
end
local function Names()
	local out = {}
	for i, e in ipairs(events) do out[i] = e.name end
	return out
end

-- An empty list, and a price mode in which nothing is charged automatically.
local function Reset()
	wipe(g.customers); wipe(g.removed); wipe(g.blacklist); wipe(g.history)
	ns.Set("service.priceMode", "TIP")
	wipe(events)
end

local function Group(members)
	for i = 1, 4 do S.units["party" .. i] = nil end
	S.inGroup = members ~= nil
	for i, m in ipairs(members or {}) do S.units["party" .. i] = m end
	WoW.Fire("GROUP_ROSTER_UPDATE")
end

T.test("constants", function()
	T.eq(C.STATUSES, { "waiting", "invited", "summoning", "delivered", "finished" })
	T.eq(C.SOURCE_RANK, { manual = 5, summon = 4, unitquest = 3, addon = 2, whisper = 1 })
end)

T.test("Upsert creates an entry with the contract's defaults", function()
	Reset()
	local entry, created = C.Upsert("Bob-Builder", nil, "whisper")
	T.ok(created)
	T.eq(entry.key, "bob builder"); T.eq(entry.name, "Bob Builder")
	T.eq(entry.station, 1); T.eq(entry.status, "waiting"); T.eq(entry.source, "whisper")
	T.eq(entry.paid, 0); T.eq(entry.charged, 0); T.eq(entry.owed, 0); T.eq(entry.summons, 0)
	T.eq(entry.done, {}); T.eq(entry.notes, "")
	T.eq(entry.firstSeen, ns.Now()); T.eq(entry.lastSeen, ns.Now()); T.eq(entry.requestedAt, ns.Now())
	T.eq(entry.updated, ns.Now()); T.eq(entry.by, "pytte soulreaper")
	T.eq(Names(), { "CUSTOMER_ADDED", "CUSTOMER_CHANGED" })
	T.eq(events[1][1], "bob builder"); T.eq(events[1][2], entry); T.eq(events[1][3], "local")
	T.eq(C.Get("bob builder"), entry)
	T.eq(C.Find("Bob Builder"), entry); T.eq(C.Find("bob-builder"), entry)
	T.eq(C.Find("Nobody"), nil); T.eq(C.Find(WoW.SECRET), nil); T.eq(C.Get(nil), nil)

	wipe(events)
	local again, createdAgain = C.Upsert("Bob Builder", {}, "whisper")
	T.eq(again, entry); T.eq(createdAgain, false)
	T.eq(#events, 0, "nothing changed, nothing fired")

	local second = C.Upsert("Solo", { station = 3, faction = "horde", class = "MAGE", level = 20, notes = " vip " }, "manual")
	T.eq(second.station, 3); T.eq(second.faction, "Horde"); T.eq(second.class, "MAGE")
	T.eq(second.level, 20); T.eq(second.notes, "vip"); T.eq(second.source, "manual")
end)

T.test("Upsert refuses yourself, unreadable names and the blacklist", function()
	Reset()
	T.eq({ C.Upsert("Pytte Soulreaper", {}, "manual") }, { nil, "self" })
	T.eq({ C.Upsert("pytte-soulreaper", {}, "whisper") }, { nil, "self" })
	T.eq(select(2, C.Upsert(WoW.SECRET, {}, "whisper")), "invalid")
	T.eq(select(2, C.Upsert("  ", {}, "whisper")), "invalid")
	T.eq(C.Count(), 0)
end)

T.test("source ranking: a weaker source may advance but never move back", function()
	Reset()
	local entry = C.Upsert("Bob Builder", { station = 2 }, "unitquest")
	local key = entry.key
	T.eq(C.SetStation(key, 1, "whisper"), false); T.eq(entry.station, 2)
	T.eq(C.SetStation(key, 2, "whisper"), false); T.eq(entry.source, "unitquest")
	T.eq(C.SetStation(key, 3, "whisper"), true)
	T.eq(entry.station, 3); T.eq(entry.source, "whisper")
	T.eq(C.SetStation(key, 2, "addon"), true, "at least as trusted as the last source")
	T.eq(entry.station, 2); T.eq(entry.source, "addon")
	T.eq(C.SetStation(key, 1, "addon"), true, "the same source may correct itself")
	T.eq(entry.station, 1)
	T.eq(C.SetStation(key, 4, "manual"), true)
	T.eq(C.SetStation(key, 3, "summon"), false, "manual always wins")
	T.eq(C.SetStation(key, 4, "unitquest"), false)
	T.eq(entry.station, 4); T.eq(entry.source, "manual")
	T.eq(C.SetStation(key, 1, "manual"), true); T.eq(entry.station, 1)
	T.eq(C.SetStation(key, 3, "addon"), true, "forward is always allowed"); T.eq(entry.station, 3)

	for _, bad in ipairs({ -1, 6, 2.5, "x" }) do T.eq(C.SetStation(key, bad, "manual"), false) end
	T.eq(C.SetStation("nobody", 2, "manual"), false)

	-- the same rule through Upsert
	C.SetStation(key, 3, "unitquest")
	C.Upsert("Bob Builder", { station = 1 }, "whisper"); T.eq(entry.station, 3)
	C.Upsert("Bob Builder", { station = 4 }, "whisper"); T.eq(entry.station, 4)

	-- an unchanged station from the same source fires nothing
	wipe(events)
	T.eq(C.SetStation(key, 4, "whisper"), true)
	T.eq(#events, 0)
end)

T.test("station 5 finishes a customer, moving back un-finishes", function()
	Reset()
	local entry = C.Upsert("Bob Builder", { station = 4 }, "manual")
	C.SetStation(entry.key, 5, "manual")
	T.eq(entry.status, "finished"); T.eq(entry.station, 5)
	C.SetStation(entry.key, 3, "manual")
	T.eq(entry.status, "waiting"); T.eq(entry.station, 3)
	T.eq(C.Upsert("Done Already", { station = 5 }, "manual").status, "finished")
end)

T.test("MarkDelivered advances, counts the summon and fires in order", function()
	Reset()
	local entry = C.Upsert("Bob Builder", { station = 2 }, "whisper")
	wipe(events)
	T.eq(C.MarkDelivered(entry.key, 2), true)
	T.eq(entry.done, { [2] = true }); T.eq(entry.station, 3); T.eq(entry.status, "delivered")
	T.eq(entry.summons, 1); T.eq(entry.source, "summon")
	T.eq(events[1].name, "CUSTOMER_DELIVERED")
	T.eq(events[1][1], entry.key); T.eq(events[1][2], 2); T.eq(events[1][3], entry)
	T.eq(events[#events].name, "CUSTOMER_CHANGED")

	-- asking again puts a delivered customer back in the queue
	C.Upsert("Bob Builder", {}, "whisper")
	T.eq(entry.status, "waiting")

	C.MarkDelivered(entry.key, 3)
	C.MarkDelivered(entry.key, 4)
	T.eq(entry.done, { [2] = true, [3] = true, [4] = true })
	T.eq(entry.station, 5); T.eq(entry.status, "finished"); T.eq(entry.summons, 3)
	T.eq(C.MarkDelivered(entry.key, 5), false)
	T.eq(C.MarkDelivered("nobody", 1), false)

	-- a delivery learned by sync doesn't fire the local-only event
	local other = C.Upsert("Solo", {}, "whisper")
	wipe(events)
	C.MarkDelivered(other.key, 1, "sync")
	T.eq(Names(), { "CUSTOMER_CHANGED" }); T.eq(events[1][3], "sync")
end)

T.test("SetStatus, SetNote and Touch", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	wipe(events)
	T.eq(C.SetStatus(entry.key, "dancing"), false)
	T.eq(C.SetStatus("nobody", "invited"), false)
	T.eq(C.SetStatus(entry.key, "waiting"), true); T.eq(#events, 0, "unchanged: no event")
	T.eq(C.SetStatus(entry.key, "summoning"), true); T.eq(entry.status, "summoning")
	T.eq(Names(), { "CUSTOMER_CHANGED" })
	C.SetNote(entry.key, "  tips well "); T.eq(entry.notes, "tips well")

	local updated = entry.updated
	WoW.wall = WoW.wall + 100
	wipe(events)
	C.Touch(entry.key)
	T.eq(entry.lastSeen, ns.Now()); T.eq(entry.updated, updated); T.eq(#events, 0)
end)

T.test("owed = charged - paid, never below zero", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	local key = entry.key
	wipe(events)
	C.AddCharge(key, 50000)
	T.eq(entry.charged, 50000); T.eq(entry.owed, 50000); T.eq(entry.paid, 0)
	C.AddPayment(key, 20000)
	T.eq(entry.paid, 20000); T.eq(entry.owed, 30000)
	C.AddCharge(key, 50000)
	T.eq(entry.charged, 100000); T.eq(entry.owed, 80000)
	C.AddPayment(key, 150000)
	T.eq(entry.paid, 170000); T.eq(entry.owed, 0, "a tip doesn't turn into credit")
	C.AddCharge(key, 50000)
	T.eq(entry.owed, 0); T.eq(entry.charged, 150000)
	C.AddCharge(key, 30000)
	T.eq(entry.owed, 10000)
	T.eq(Names(), { "CUSTOMER_CHANGED", "CUSTOMER_CHANGED", "CUSTOMER_CHANGED", "CUSTOMER_CHANGED", "CUSTOMER_CHANGED", "CUSTOMER_CHANGED" })
	T.eq(C.AddPayment("nobody", 5), false)
	T.eq(C.AddPayment(key, "lots"), false)
	T.eq(C.List({ unpaid = true }), { entry })
	T.eq(C.Count({ unpaid = false }), 0)
end)

T.test("List, Count, Position and Next", function()
	Reset()
	local t0 = ns.Now()
	local a = C.Upsert("Anna Able", { station = 2, requestedAt = t0 + 3 }, "manual")
	local b = C.Upsert("Bob Builder", { station = 2, requestedAt = t0 + 1 }, "manual")
	local c = C.Upsert("Cid Carter", { station = 3, requestedAt = t0 + 2 }, "manual")
	local d = C.Upsert("Dora Dane", { station = 2, requestedAt = t0 + 2 }, "manual")
	local e = C.Upsert("Eve Early", { station = 5, requestedAt = t0 }, "manual")
	T.eq(C.List(), { b, c, d, a, e }, "waiting by request time, finished last")
	T.eq(C.Count(), 5)
	T.eq(C.Count({ status = "waiting" }), 4)
	T.eq(C.Count({ status = { waiting = true, finished = true } }), 5)
	T.eq(C.List({ station = 2 }), { b, d, a })
	T.eq(C.List({ search = "DA" }), { d })
	T.eq(C.Position(b.key), 1); T.eq(C.Position(d.key), 2); T.eq(C.Position(a.key), 3)
	T.eq(C.Position(c.key), 1); T.eq(C.Position(e.key), nil); T.eq(C.Position("nobody"), nil)

	C.SetStatus(a.key, "summoning"); C.SetStatus(d.key, "invited"); C.SetStatus(c.key, "delivered")
	T.eq(C.List(), { a, d, b, c, e }, "summoning, invited, waiting, delivered, finished")
	T.eq(C.Position(d.key), 1); T.eq(C.Position(b.key), 2); T.eq(C.Position(a.key), nil)

	-- nobody is in the group yet
	T.eq(C.Next(2), nil)
	T.eq(C.Count({ inGroup = true }), 0); T.eq(C.Count({ inGroup = false }), 5)
	Group({ { name = "Anna", surname = "Able" }, { name = "Bob", surname = "Builder" }, { name = "Cid", surname = "Carter" } })
	T.eq(C.Count({ inGroup = true }), 3)
	T.eq(C.Next(2), b, "Anna is being summoned already")
	T.eq(C.Next(3), c, "a delivered customer can be picked up at the next station")
	T.eq(C.Next(4), nil); T.eq(C.Next(nil), nil); T.eq(C.Next(5), nil)
	Group(nil)
end)

T.test("customers in the group are marked invited and described", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	Group({ { name = "Bob", surname = "Builder", class = "MAGE", faction = "Alliance", level = 17 } })
	T.eq(entry.status, "invited"); T.eq(entry.class, "MAGE"); T.eq(entry.faction, "Alliance"); T.eq(entry.level, 17)
	T.eq(C.Count(), 1, "other group members don't become customers")
	Group(nil)
end)

T.test("Remove leaves a tombstone and a history line", function()
	Reset()
	local entry = C.Upsert("Bob Builder", { faction = "Alliance", class = "MAGE" }, "whisper")
	C.MarkDelivered(entry.key, 1)
	C.AddPayment(entry.key, 50000)
	wipe(events)
	T.eq(C.Remove(entry.key), true)
	T.eq(C.Get(entry.key), nil)
	T.ok(g.removed[entry.key] > entry.updated - 1)
	T.eq(Names(), { "CUSTOMER_REMOVED" })
	T.eq(events[1][1], "bob builder"); T.eq(events[1][2], "local"); T.eq(events[1][3], entry)
	local h = g.history[#g.history]
	T.eq(h.key, "bob builder"); T.eq(h.name, "Bob Builder"); T.eq(h.faction, "Alliance"); T.eq(h.class, "MAGE")
	T.eq(h.paid, 50000); T.eq(h.done, { [1] = true }); T.eq(h.at, ns.Now()); T.eq(h.reason, "manual")
	T.eq(C.Remove(entry.key), false)
	T.eq(C.Remove(nil), false)

	-- a new request clears the tombstone
	C.Upsert("Bob Builder", {}, "whisper")
	T.eq(g.removed["bob builder"], nil)
	C.Upsert("Solo", {}, "whisper")
	C.Remove("solo", "expired")
	T.eq(C.History()[1].name, "Solo"); T.eq(C.History()[1].reason, "expired")
	T.eq(C.History()[2].name, "Bob Builder")
	T.eq(#C.History("bui"), 1); T.eq(#C.History("zzz"), 0)
end)

T.test("blacklist and its tombstones", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	wipe(events)
	C.Blacklist("Bob-Builder", "scammer")
	T.eq(Names(), { "CUSTOMER_REMOVED", "BLACKLIST_CHANGED" })
	T.eq(events[2][1], "bob builder"); T.eq(events[2][2], "local")
	T.eq(C.Get(entry.key), nil)
	T.eq(g.history[#g.history].reason, "blacklist")
	local listed, record = C.IsBlacklisted("Bob Builder")
	T.eq(listed, true); T.eq(record.reason, "scammer"); T.eq(record.name, "Bob Builder")
	T.eq(record.by, "pytte soulreaper"); T.eq(record.at, ns.Now())
	T.eq(C.BlacklistList(), { { key = "bob builder", name = "Bob Builder", reason = "scammer", at = record.at, by = record.by } })
	T.eq({ C.Upsert("Bob Builder", {}, "whisper") }, { nil, "blacklisted" })
	T.eq({ C.Upsert("Bob Builder", {}, "unitquest") }, { nil, "blacklisted" })
	T.ok(C.Upsert("Bob Builder", {}, "manual"), "the operator can still add them by hand")
	C.Remove("bob builder")

	wipe(events)
	T.eq(C.Unblacklist("Bob Builder"), true)
	T.eq(Names(), { "BLACKLIST_CHANGED" })
	T.eq((C.IsBlacklisted("Bob Builder")), false)
	T.eq(g.blacklist["bob builder"].removed, true, "kept as a tombstone for sync")
	T.ok(g.blacklist["bob builder"].at > record.at - 1)
	T.eq(C.BlacklistList(), {})
	T.eq(C.Unblacklist("Bob Builder"), false)
	T.ok(C.Upsert("Bob Builder", {}, "whisper"))
	T.eq((C.IsBlacklisted(WoW.SECRET)), false)
	C.Blacklist("Anna Able"); C.Blacklist("Zed Zulu")
	T.eq(C.BlacklistList()[1].name, "Anna Able"); T.eq(C.BlacklistList()[2].name, "Zed Zulu")
end)

T.test("housekeeping: expiry, finished customers, tombstones and history", function()
	Reset()
	ns.Set("service.expiry", 120); ns.Set("customers.keepFinished", 10)
	local gone = C.Upsert("Gone Guy", {}, "whisper")
	local here = C.Upsert("Bob Builder", {}, "whisper")
	local fresh = C.Upsert("Fresh Face", {}, "whisper")
	local done = C.Upsert("Done Dan", { station = 5 }, "manual")
	Group({ { name = "Bob", surname = "Builder" } })
	WoW.wall = WoW.wall + 119 * 60
	C.Touch(fresh.key)
	C.Housekeeping()
	T.ok(C.Get(gone.key), "not yet")
	T.eq(C.Get(done.key), nil, "finished customers leave after their grace time")
	T.eq(g.history[#g.history].reason, "finished")
	WoW.wall = WoW.wall + 2 * 60
	wipe(events)
	C.Housekeeping()
	T.eq(C.Get(gone.key), nil)
	T.eq(g.history[#g.history].reason, "expired")
	T.ok(g.removed[gone.key])
	T.ok(C.Get(here.key), "in the group: never expires")
	T.eq(here.lastSeen, ns.Now())
	T.ok(C.Get(fresh.key), "seen recently")
	local removed = 0
	for _, e in ipairs(events) do if e.name == "CUSTOMER_REMOVED" then removed = removed + 1 end end
	T.eq(removed, 1)

	-- expiry 0 = never
	ns.Set("service.expiry", 0)
	WoW.wall = WoW.wall + 86400
	C.Housekeeping()
	T.ok(C.Get(fresh.key))

	-- old tombstones go, young ones stay
	g.removed.old, g.removed.young = ns.Now() - 8 * 86400, ns.Now() - 6 * 86400
	g.blacklist.oldblock = { name = "Old", removed = true, at = ns.Now() - 31 * 86400 }
	g.blacklist.liveblock = { name = "Live", at = ns.Now() - 400 * 86400 }
	C.Housekeeping()
	T.eq(g.removed.old, nil); T.ok(g.removed.young)
	T.eq(g.blacklist.oldblock, nil); T.ok(g.blacklist.liveblock)

	-- history is cut to the limit, oldest first
	wipe(g.history)
	for i = 1, 8 do g.history[i] = { name = "H" .. i } end
	ns.Set("customers.historyLimit", 3)
	C.Housekeeping()
	T.eq(#g.history, 3); T.eq(g.history[1].name, "H6"); T.eq(C.History()[1].name, "H8")
	ns.Set("customers.historyLimit", 500); ns.Set("service.expiry", 120)
	Group(nil)
end)

T.test("the housekeeping ticker runs by itself, but not in combat", function()
	Reset()
	local entry = C.Upsert("Gone Guy", {}, "whisper")
	entry.lastSeen = ns.Now() - 3 * 3600
	WoW.SetCombat(true)
	WoW.Advance(61, 1)
	T.ok(C.Get(entry.key))
	WoW.SetCombat(false)
	WoW.Advance(61, 1)
	T.eq(C.Get(entry.key), nil)
end)

T.test("Merge: the newer entry wins", function()
	Reset()
	local now = ns.Now()
	local foreign = {
		key = "bob builder", name = "Bob Builder", station = 3, status = "delivered", source = "summon",
		done = { [2] = true }, paid = 50000, charged = 100000, summons = 1, faction = "Alliance",
		by = "lock two", updated = now - 10, requestedAt = now - 500,
	}
	T.eq(C.Merge(foreign), true)
	T.eq(Names(), { "CUSTOMER_ADDED", "CUSTOMER_CHANGED" })
	T.eq(events[1][3], "sync"); T.eq(events[2][3], "sync")
	local entry = C.Get("bob builder")
	T.ok(entry ~= foreign, "a copy, not the foreign table")
	T.eq(entry.station, 3); T.eq(entry.status, "delivered"); T.eq(entry.done, { [2] = true })
	T.eq(entry.owed, 50000, "owed is recomputed here")
	T.eq(entry.updated, now - 10); T.eq(entry.by, "lock two", "a merge is not a local change")

	wipe(events)
	foreign.station, foreign.updated = 2, now - 20
	T.eq(C.Merge(foreign), false, "older")
	foreign.updated = now - 10
	T.eq(C.Merge(foreign), false, "same age, same author")
	T.eq(C.Get("bob builder").station, 3); T.eq(#events, 0)

	-- changed in the same second on both sides: the author's name decides, the same way everywhere
	foreign.by = "zz lock"
	T.eq(C.Merge(foreign), true); T.eq(C.Get("bob builder").station, 2)
	foreign.by, foreign.station = "aa lock", 4
	T.eq(C.Merge(foreign), false)

	wipe(events)
	foreign.station, foreign.updated = 4, now - 5
	T.eq(C.Merge(foreign), true)
	T.eq(Names(), { "CUSTOMER_CHANGED" })
	T.eq(C.Get("bob builder").station, 4)

	-- a local change afterwards is newer than anything merged before
	C.SetStatus("bob builder", "summoning")
	T.ok(C.Get("bob builder").updated > now - 5)
	T.eq(C.Get("bob builder").by, "pytte soulreaper")
end)

T.test("Merge: tombstones, the blacklist and bad input", function()
	Reset()
	local now = ns.Now()
	local function Foreign(updated, name)
		return { name = name or "Bob Builder", station = 2, status = "waiting", by = "lock two", updated = updated }
	end
	g.removed["bob builder"] = now - 50
	T.eq(C.Merge(Foreign(now - 60)), false, "removed here after that change")
	T.eq(C.Get("bob builder"), nil)
	T.eq(C.Merge(Foreign(now - 40)), true, "changed after the removal: back again")
	T.eq(g.removed["bob builder"], nil)

	C.Blacklist("Bad Guy", "no")
	T.eq(C.Merge(Foreign(now - 5, "Bad Guy")), false)

	T.eq(C.Merge(nil), false); T.eq(C.Merge("x"), false); T.eq(C.Merge({}), false)
	T.eq(C.Merge({ name = "No Time", station = 1 }), false)
	T.eq(C.Merge({ name = "Bad Station", station = 9, updated = now }), false)
	T.eq(C.Merge(Foreign(now + 86400, "From The Future")), false)
	T.eq(C.Merge(Foreign(now, "Pytte Soulreaper")), false, "never yourself")
	T.eq(C.Merge({ name = "Odd One", station = 5, status = "dancing", source = "magic", paid = -5, done = "x", updated = now }), true)
	local odd = C.Get("odd one")
	T.eq(odd.status, "finished"); T.eq(odd.source, "whisper"); T.eq(odd.paid, 0); T.eq(odd.done, {})
end)

T.test("MergeRemoved: a newer removal wins, an older one doesn't", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	wipe(events)
	T.eq(C.MergeRemoved(entry.key, entry.updated - 1), false)
	T.eq(C.MergeRemoved(entry.key, entry.updated), false)
	T.ok(C.Get(entry.key))
	T.eq(C.MergeRemoved(entry.key, entry.updated + 5, "expired"), true)
	T.eq(C.Get(entry.key), nil)
	T.eq(Names(), { "CUSTOMER_REMOVED" }); T.eq(events[1][2], "sync")
	T.eq(g.removed[entry.key], entry.updated + 5)
	T.eq(g.history[#g.history].reason, "expired")

	-- nobody here by that name: the tombstone is still remembered
	T.eq(C.MergeRemoved("some one", ns.Now() - 5), false)
	T.eq(g.removed["some one"], ns.Now() - 5)
	T.eq(C.MergeRemoved("some one", ns.Now() - 50), false)
	T.eq(g.removed["some one"], ns.Now() - 5)
	T.eq(C.MergeRemoved(nil, 5), false); T.eq(C.MergeRemoved("x", "soon"), false)

	-- someone standing in our group doesn't expire on another warlock's word
	local here = C.Upsert("Anna Able", {}, "whisper")
	Group({ { name = "Anna", surname = "Able" } })
	local at = here.updated + 5
	wipe(events)
	T.eq(C.MergeRemoved(here.key, at, "expired"), false)
	T.ok(C.Get(here.key)); T.ok(here.updated > at)
	T.eq(Names(), { "CUSTOMER_CHANGED" }); T.eq(events[1][3], "local", "announced again")
	T.eq(C.MergeRemoved(here.key, here.updated + 5, "manual"), true, "a deliberate removal still counts")
	Group(nil)
end)

T.test("MergeBlacklist: newer wins, tombstones included", function()
	Reset()
	local now = ns.Now()
	C.Upsert("Bad Guy", {}, "whisper")
	wipe(events)
	T.eq(C.MergeBlacklist("bad guy", { name = "Bad Guy", reason = "rude", at = now - 10, by = "lock two" }), true)
	T.eq(Names(), { "CUSTOMER_REMOVED", "BLACKLIST_CHANGED" })
	T.eq(events[1][2], "sync"); T.eq(events[2][2], "sync")
	T.eq((C.IsBlacklisted("Bad Guy")), true); T.eq(C.Get("bad guy"), nil)
	T.eq(C.MergeBlacklist("bad guy", { name = "Bad Guy", removed = true, at = now - 20 }), false, "older un-blacklisting")
	T.eq((C.IsBlacklisted("Bad Guy")), true)
	T.eq(C.MergeBlacklist("bad guy", { name = "Bad Guy", removed = true, at = now - 5 }), true)
	T.eq((C.IsBlacklisted("Bad Guy")), false)
	T.eq(C.MergeBlacklist("bad guy", { name = "Bad Guy", reason = "rude", at = now - 10 }), false, "the tombstone is newer")
	T.eq(C.MergeBlacklist("bad guy", "x"), false); T.eq(C.MergeBlacklist(nil, {}), false)
	T.eq(C.MergeBlacklist("x", { name = "X" }), false)
end)

T.test("Export and Wipe", function()
	Reset()
	C.Upsert("Bob Builder", {}, "whisper"); C.Upsert("Solo", {}, "whisper")
	C.Remove("solo"); C.Blacklist("Bad Guy")
	local export = C.Export()
	T.eq(export.customers, g.customers); T.eq(export.removed, g.removed); T.eq(export.blacklist, g.blacklist)
	T.ok(export.customers["bob builder"] and export.removed["solo"] and export.blacklist["bad guy"])

	wipe(events)
	C.Wipe("customers")
	T.eq(C.Count(), 0); T.eq(Names(), { "CUSTOMER_REMOVED" }); T.eq(events[1][1], nil)
	T.ok(g.removed["bob builder"], "wiped customers stay gone after a sync")
	T.ok(#g.history > 0)
	C.Wipe("history"); T.eq(#g.history, 0)
	wipe(events)
	C.Wipe("blacklist")
	T.eq(C.BlacklistList(), {}); T.eq(Names(), { "BLACKLIST_CHANGED" })
	C.Upsert("Bob Builder", {}, "whisper"); C.Remove("bob builder")
	C.Upsert("Anna Able", {}, "whisper")
	C.Wipe("all")
	T.eq(C.Count(), 0); T.eq(#g.history, 0)
	ns.Set("service.priceMode", "SUMMON")
end)

T.test("money is kept per warlock; the totals are the sums", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	T.eq(entry.money, {})
	C.AddCharge(entry.key, 50000)
	C.AddPayment(entry.key, 20000)
	local mine = entry.money["pytte soulreaper"]
	T.eq(mine.paid, 20000); T.eq(mine.charged, 50000); T.ok(mine.at >= ns.Now())
	-- what another warlock recorded
	entry.money["lock two"] = { paid = 30000, charged = 50000, at = ns.Now() }
	C.AddPayment(entry.key, 10000)
	T.eq(entry.paid, 60000); T.eq(entry.charged, 100000); T.eq(entry.owed, 40000)
	-- taking off more than there is stops at zero, in the total and in our share
	C.AddPayment(entry.key, -999999)
	T.eq(entry.paid, 0); T.eq(entry.money["pytte soulreaper"].paid, -30000)
	T.eq(entry.money["lock two"].paid, 30000, "the other warlock's record is not ours to change")
	C.AddPayment(entry.key, 5000)
	T.eq(entry.paid, 5000)
end)

T.test("Merge: payments recorded on two warlocks at once are both kept", function()
	Reset()
	local now = ns.Now()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	C.AddPayment(entry.key, 20000)
	local mineAt = entry.money["pytte soulreaper"].at
	-- the other warlock's copy: older than ours, with its own payment and a delivery
	local theirs = {
		name = "Bob Builder", station = 2, status = "delivered", source = "summon", by = "lock two", updated = entry.updated - 30,
		done = { [1] = true }, money = { ["lock two"] = { paid = 50000, charged = 50000, at = now - 30 } },
	}
	wipe(events)
	T.eq(C.Merge(theirs), true, "older entry, but its money is new to us")
	T.eq(Names(), { "CUSTOMER_CHANGED" }); T.eq(events[1][3], "sync")
	T.eq(entry.paid, 70000); T.eq(entry.charged, 50000)
	T.eq(entry.station, 1, "the rest of the older entry is not taken")
	T.eq(entry.done, { [1] = true }, "except that a delivered stop stays delivered")
	T.eq(entry.by, "pytte soulreaper")
	T.eq(C.Merge(theirs), false, "nothing new the second time")

	-- their newer copy replaces ours, but not what we recorded since they last heard from us
	theirs.updated = entry.updated + 30
	theirs.money["pytte soulreaper"] = { paid = 5, charged = 0, at = mineAt - 10 }
	theirs.money["lock two"] = { paid = 80000, charged = 100000, at = now + 5 }
	T.eq(C.Merge(theirs), true)
	T.eq(C.Get("bob builder"), entry, "merged in place")
	T.eq(entry.station, 2); T.eq(entry.by, "lock two")
	T.eq(entry.money["pytte soulreaper"].paid, 20000)
	T.eq(entry.paid, 100000); T.eq(entry.charged, 100000); T.eq(entry.owed, 0)

	-- an entry with plain totals (no per-warlock records) still merges, once
	T.eq(C.Merge({ name = "Old Style", station = 1, by = "lock two", updated = now, paid = 700, charged = 900 }), true)
	local old = C.Get("old style")
	T.eq(old.paid, 700); T.eq(old.owed, 200)
	T.eq(C.Merge({ name = "Old Style", station = 1, by = "zz lock", updated = now, paid = 700, charged = 900 }), true)
	T.eq(old.paid, 700, "not counted twice under another name")
	-- junk in the money table is dropped
	T.eq(C.Merge({ name = "Junk Jim", station = 1, by = "x", updated = now, money = { [5] = {}, a = "x", ok = { paid = "7", charged = 0 / 0 } } }), true)
	T.eq(C.Get("junk jim").money, { ok = { paid = 7, charged = 0, at = 0 } })
end)

T.test("MarkDelivered: a repeated or earlier stop never moves the customer back", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	C.MarkDelivered(entry.key, 1)
	C.MarkDelivered(entry.key, 2)
	T.eq(entry.station, 3)
	wipe(events)
	C.MarkDelivered(entry.key, 1)
	T.eq(entry.station, 3); T.eq(entry.status, "delivered"); T.eq(entry.summons, 3)
	T.eq(events[1].name, "CUSTOMER_DELIVERED"); T.eq(events[1][4], true, "flagged as a repeat")
	wipe(events)
	C.MarkDelivered(entry.key, 3)
	T.eq(events[1][4], false); T.eq(entry.station, 4)
	C.MarkDelivered(entry.key, 4)
	T.eq(entry.status, "finished")
	C.MarkDelivered(entry.key, 2)
	T.eq(entry.station, 5); T.eq(entry.status, "finished")
end)
