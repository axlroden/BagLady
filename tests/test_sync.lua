local ADDON, ns, T = ...
local S = WoW.state
local C, Sync = ns.modules.Customers, ns.modules.Sync
local g = ns.db.global

ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."

-- Everything the addon sends over the addon channel, decoded.
local out = {}
ns.BL.SendCommMessage = function(_, prefix, text, channel, target, priority)
	local ok, msg = ns.BL:Deserialize(text)
	out[#out + 1] = {
		prefix = prefix, channel = channel, target = target, priority = priority, text = text,
		kind = ok and type(msg) == "table" and msg.kind or nil, data = ok and type(msg) == "table" and msg.data or nil,
		from = ok and type(msg) == "table" and msg.from or nil, v = ok and type(msg) == "table" and msg.v or nil,
	}
end
local function Sent(kind, target)
	local list = {}
	for _, m in ipairs(out) do
		if m.prefix == ns.COMM_PREFIX and (not kind or m.kind == kind) and (not target or m.target == target) then list[#list + 1] = m end
	end
	return list
end

local fired = {}
ns.Listen("PEERS_CHANGED", function() fired[#fired + 1] = "PEERS_CHANGED" end)
ns.Listen("SYNCED", function(key) fired[#fired + 1] = "SYNCED " .. tostring(key) end)
local function Fired(name)
	local n = 0
	for _, f in ipairs(fired) do if f == name then n = n + 1 end end
	return n
end

-- A sync message from another warlock, as AceComm hands it over.
local function Incoming(kind, data, sender, channel, from)
	local text = ns.BL:Serialize({ v = 1, kind = kind, from = from or ns.NameKey(sender), data = data })
	Sync.OnComm(ns.COMM_PREFIX, text, channel or "WHISPER", sender)
end

local function Settle(seconds)
	WoW.Advance(seconds or 3)
end

-- A clean slate with "Lock Two" on the peer list; online = it has said hello.
local function Setup(online)
	wipe(g.customers); wipe(g.removed); wipe(g.blacklist); wipe(g.history); wipe(g.peers); wipe(g.lastSync)
	for unit in pairs(S.units) do if unit ~= "player" then S.units[unit] = nil end end
	S.inGroup, S.inRaid = false, false
	WoW.Fire("GROUP_ROSTER_UPDATE")
	ns.Set("service.priceMode", "TIP")
	ns.Set("quests.attune", false); ns.Set("quests.naowh", false)
	ns.Set("sync.enabled", true); ns.Set("sync.presence", true)
	-- removing a peer also forgets what this session knew about it
	ns.Set("sync.key", ""); ns.Set("sync.peers", "Lock Two, Lock Three, Lock Four, Lock Five")
	for _, name in ipairs({ "Lock Two", "Lock Three", "Lock Four", "Lock Five" }) do Sync.RemovePeer(name) end
	ns.Set("sync.peers", "Lock Two")
	Settle()
	if online then
		Incoming("HELLO", { name = "Lock Two", version = "0.1.0", station = 3, zone = "Loch Modan", shards = 12, reply = false }, "Lock-Two")
		Settle(4)
	end
	wipe(out); wipe(fired)
end

local function Foreign(name, updated, more)
	local e = { name = name, station = 2, status = "waiting", source = "whisper", by = "lock two", updated = updated or ns.Now() }
	for k, v in pairs(more or {}) do e[k] = v end
	return e
end

T.test("messages have the contract's envelope", function()
	Setup(true)
	T.eq(Sync.Broadcast("HERE", { station = 2 }), 1)
	local m = out[1]
	T.eq(m.prefix, "BagLady1"); T.eq(m.channel, "WHISPER"); T.eq(m.target, "Lock-Two")
	T.eq({ ns.BL:Deserialize(m.text) }, { true, { v = 1, kind = "HERE", from = "pytte soulreaper", data = { station = 2 } } })
end)

T.test("login: HELLO to the listed peers, and nothing more until they answer", function()
	Setup(false)
	ns.Set("sync.peers", "Lock Two, Lock Four, Pytte Soulreaper")
	Settle()
	local hellos = Sent("HELLO")
	T.eq(#hellos, 2, "everyone on the list but yourself")
	local targets = { [hellos[1].target] = true, [hellos[2].target] = true }
	T.eq(targets, { ["Lock Two"] = true, ["Lock Four"] = true })
	T.eq(hellos[1].channel, "WHISPER")
	local d = hellos[1].data
	T.eq(d.name, "Pytte Soulreaper"); T.eq(d.version, "0.4.0"); T.eq(d.station, 2); T.eq(d.zone, "Stonetalon Mountains")
	T.eq(d.reply, true); T.eq(d.auth, nil, "no pass phrase, no proof")

	-- a local change now goes nowhere: nobody has answered this session
	wipe(out)
	C.Upsert("Bob Builder", {}, "whisper")
	Settle()
	T.eq(#out, 0)
	T.eq(Sync.Broadcast("HERE", {}), 0)

	-- Lock Two answers: it gets our list, Lock Four still hears nothing
	Incoming("HELLO", { name = "Lock Two", version = "0.1.0", station = 3, zone = "Loch Modan", shards = 12, reply = false }, "Lock-Two")
	T.eq(#Sent("HELLO"), 0, "no HELLO back to an answer")
	local full = Sent("FULL")
	T.eq(#full, 1); T.eq(full[1].target, "Lock-Two"); T.eq(full[1].channel, "WHISPER"); T.eq(full[1].priority, "BULK")
	T.ok(full[1].data.customers["bob builder"]); T.eq(type(full[1].data.removed), "table"); T.eq(type(full[1].data.blacklist), "table")
	wipe(out)
	C.SetStation("bob builder", 3, "manual")
	Settle()
	T.eq(#out, 1); T.eq(out[1].kind, "CUST"); T.eq(out[1].target, "Lock-Two")
end)

T.test("a HELLO that asks for a reply gets a HELLO and the full list", function()
	Setup(false)
	C.Upsert("Bob Builder", {}, "whisper")
	Settle(); wipe(out)
	local text = ns.BL:Serialize({ v = 1, kind = "HELLO", from = "lock two", data = { name = "Lock Two", version = "0.4.0", station = 4, zone = "Arathi Highlands", shards = 7, reply = true, full = true } })
	WoW.Fire("CHAT_MSG_ADDON", ns.COMM_PREFIX, text, "WHISPER", "Lock-Two")   -- through AceComm
	local hello, full = Sent("HELLO"), Sent("FULL")
	T.eq(#hello, 1); T.eq(hello[1].target, "Lock-Two"); T.eq(hello[1].data.reply, false)
	T.eq(#full, 1); T.eq(full[1].target, "Lock-Two")
	T.eq(Fired("PEERS_CHANGED"), 1)
	local peers = Sync.Peers()
	T.eq(#peers, 1)
	local p = peers[1]
	T.eq(p.key, "lock two"); T.eq(p.name, "Lock Two"); T.eq(p.station, 4); T.eq(p.zone, "Arathi Highlands")
	T.eq(p.shards, 7); T.eq(p.version, "0.4.0"); T.eq(p.online, true); T.eq(p.trusted, true); T.eq(p.seen, ns.Now())
	T.eq(g.peers["lock two"].station, 4)
	T.eq(#Sync.PeerAt(4), 1); T.eq(Sync.PeerAt(4)[1].name, "Lock Two"); T.eq(Sync.PeerAt(2), {})
	-- a second HELLO right away doesn't send everything twice
	Incoming("HELLO", { name = "Lock Two", reply = true, full = true }, "Lock-Two")
	T.eq(#Sent("FULL"), 1)
end)

T.test("trust: strangers and impostors are dropped silently", function()
	Setup(false)
	local before = #WoW.printed
	Incoming("HELLO", { name = "Evil Guy", reply = true }, "Evil-Guy")
	Incoming("CUST", Foreign("Bob Builder"), "Evil-Guy")
	Incoming("FULL", { customers = { x = Foreign("Bob Builder") } }, "Evil-Guy")
	-- claiming to be a listed peer in the message doesn't help: the sender is what counts
	Incoming("CUST", Foreign("Bob Builder"), "Evil-Guy", "WHISPER", "lock two")
	Incoming("HELLO", { name = "Lock Two", reply = true }, "Evil-Guy", "WHISPER", "lock two")
	T.eq(C.Count(), 0); T.eq(#out, 0); T.eq(#fired, 0); T.eq(#WoW.printed, before)
	T.eq(next(g.peers), nil)
	T.eq(Sync.IsPeer("Evil Guy"), false); T.eq(Sync.IsPeer("Lock-Two"), true); T.eq(Sync.IsPeer("lock two"), true)
	T.eq(Sync.IsPeer("Pytte Soulreaper"), false); T.eq(Sync.IsPeer(WoW.SECRET), false); T.eq(Sync.IsPeer(""), false)

	-- broken or foreign payloads
	Sync.OnComm(ns.COMM_PREFIX, "not a serialized table", "WHISPER", "Lock-Two")
	Sync.OnComm(ns.COMM_PREFIX, ns.BL:Serialize("text"), "WHISPER", "Lock-Two")
	Sync.OnComm(ns.COMM_PREFIX, ns.BL:Serialize({ v = 2, kind = "CUST", from = "lock two", data = Foreign("Bob Builder") }), "WHISPER", "Lock-Two")
	Sync.OnComm(ns.COMM_PREFIX, ns.BL:Serialize({ v = 1, kind = "CUST", from = "lock two" }), "WHISPER", "Lock-Two")
	Sync.OnComm(ns.COMM_PREFIX, ns.BL:Serialize({ v = 1, kind = "CUST", from = "lock two", data = "x" }), "WHISPER", "Lock-Two")
	Sync.OnComm(ns.COMM_PREFIX, WoW.SECRET, "WHISPER", "Lock-Two")
	Sync.OnComm(ns.COMM_PREFIX, ns.BL:Serialize({ v = 1, kind = "CUST", from = "lock two", data = Foreign("Bob Builder") }), "WHISPER", WoW.SECRET)
	Sync.OnComm("SomethingElse", ns.BL:Serialize({ v = 1, kind = "CUST", from = "lock two", data = Foreign("Bob Builder") }), "WHISPER", "Lock-Two")
	Incoming("CUST", { name = 5, station = "x" }, "Lock-Two")
	Incoming("DEL", {}, "Lock-Two"); Incoming("BL", {}, "Lock-Two"); Incoming("FULL", { customers = "x", removed = 3 }, "Lock-Two")
	Incoming("WHATEVER", {}, "Lock-Two")
	T.eq(C.Count(), 0)
	-- our own group broadcast coming back
	Incoming("CUST", Foreign("Bob Builder"), "Pytte-Soulreaper", "PARTY")
	T.eq(C.Count(), 0)
	-- and the real thing
	Incoming("CUST", Foreign("Bob Builder"), "Lock-Two")
	T.eq(C.Count(), 1)
end)

T.test("HELLO proof: the shared pass phrase makes an unlisted warlock a peer", function()
	Setup(false)
	ns.Set("sync.key", "hunter2")
	Settle(); wipe(out); wipe(fired)
	local at = ns.Now()
	local proof = ns.Seal("hunter2", "lock three:" .. at)
	T.eq(#proof, 16)
	T.ok(proof ~= ns.Seal("hunter3", "lock three:" .. at)); T.ok(proof ~= ns.Seal("hunter2", "lock two:" .. at))
	T.ok(proof ~= ns.Seal("hunter2", "lock three:" .. (at + 1)), "bound to the moment")

	Incoming("HELLO", { name = "Lock Three", reply = true }, "Lock-Three")
	Incoming("HELLO", { name = "Lock Three", reply = true, at = at, auth = ns.Seal("wrong", "lock three:" .. at) }, "Lock-Three")
	Incoming("HELLO", { name = "Lock Three", reply = true, auth = proof }, "Lock-Three")   -- no time stamp
	-- someone replaying Lock Three's proof under their own name
	Incoming("HELLO", { name = "Evil Guy", reply = true, at = at, auth = proof }, "Evil-Guy")
	Incoming("HELLO", { name = "Lock Three", reply = true, at = at, auth = proof }, "Evil-Guy", "WHISPER", "lock three")
	-- a proof from another time: right phrase, but too old (or from the future)
	local old = at - 301
	Incoming("HELLO", { name = "Lock Three", reply = true, at = old, auth = ns.Seal("hunter2", "lock three:" .. old) }, "Lock-Three")
	Incoming("HELLO", { name = "Lock Three", reply = true, at = at + 301, auth = ns.Seal("hunter2", "lock three:" .. (at + 301)) }, "Lock-Three")
	T.eq(#out, 0); T.eq(Sync.IsPeer("Lock Three"), false); T.eq(Sync.IsPeer("Evil Guy"), false)
	T.eq(next(g.peers), nil, "nothing is remembered about any of them")

	Incoming("HELLO", { name = "Lock Three", station = 1, reply = true, at = at, auth = proof }, "Lock-Three")
	T.eq(Sync.IsPeer("Lock Three"), true)
	local hello = Sent("HELLO")
	T.eq(#hello, 1); T.eq(hello[1].target, "Lock-Three")
	T.eq(hello[1].data.at, ns.Now())
	T.eq(hello[1].data.auth, ns.Seal("hunter2", "pytte soulreaper:" .. ns.Now()), "our own proof goes back")
	T.eq(#Sent("FULL", "Lock-Three"), 1)
	local names = {}
	for i, p in ipairs(Sync.Peers()) do names[i] = p.name .. (p.trusted and "+" or "-") .. (p.online and "on" or "off") end
	T.eq(names, { "Lock Three+on", "Lock Two+off" })
	Incoming("CUST", Foreign("Bob Builder"), "Lock-Three")
	T.eq(C.Count(), 1)

	-- a HELLO with an earlier time stamp than the last one is a replay: no answer, trust unchanged
	wipe(out)
	WoW.Advance(10)
	local later = ns.Now()
	Incoming("HELLO", { name = "Lock Three", reply = true, at = later, auth = ns.Seal("hunter2", "lock three:" .. later) }, "Lock-Three")
	T.eq(#Sent("HELLO"), 1)
	wipe(out)
	Incoming("HELLO", { name = "Lock Three", reply = true, full = true, at = at, auth = proof }, "Lock-Three")
	T.eq(#out, 0, "replayed")
	T.eq(Sync.IsPeer("Lock Three"), true)
	-- a wrong proof ends the trust: the other side changed its phrase
	Incoming("HELLO", { name = "Lock Three", reply = true, at = later, auth = ns.Seal("other", "lock three:" .. later) }, "Lock-Three")
	T.eq(Sync.IsPeer("Lock Three"), false); T.eq(#out, 0)
	Incoming("HELLO", { name = "Lock Three", reply = true, at = later, auth = ns.Seal("hunter2", "lock three:" .. later) }, "Lock-Three")
	T.eq(Sync.IsPeer("Lock Three"), true)

	-- changing the pass phrase ends that trust
	ns.Set("sync.key", "something else")
	T.eq(Sync.IsPeer("Lock Three"), false)
	Incoming("CUST", Foreign("Anna Able"), "Lock-Three")
	T.eq(C.Count(), 1)
	-- an empty pass phrase proves nothing
	ns.Set("sync.key", "")
	Incoming("HELLO", { name = "Lock Three", reply = true, at = ns.Now(), auth = ns.Seal("", "lock three:" .. ns.Now()) }, "Lock-Three")
	T.eq(Sync.IsPeer("Lock Three"), false)

	-- a listed peer needs no proof, and a stale one doesn't lock it out
	Incoming("HELLO", { name = "Lock Two", reply = true, at = at - 5000, auth = "whatever" }, "Lock-Two")
	T.eq(Sync.IsPeer("Lock Two"), true); T.eq(Sync.Peers()[1].online, true)
end)

T.test("merge: the newer customer wins, and nothing received is sent back", function()
	Setup(true)
	local now = ns.Now()
	Incoming("CUST", Foreign("Bob Builder", now - 30, { station = 2 }), "Lock-Two")
	T.eq(C.Get("bob builder").station, 2)
	Incoming("CUST", Foreign("Bob Builder", now - 60, { station = 1 }), "Lock-Two")
	T.eq(C.Get("bob builder").station, 2, "older: ignored")
	Incoming("CUST", Foreign("Bob Builder", now - 10, { station = 3, paid = 50000, charged = 50000 }), "Lock-Two")
	T.eq(C.Get("bob builder").station, 3); T.eq(C.Get("bob builder").paid, 50000)
	Settle(5)
	T.eq(#Sent("CUST"), 0, "no echo")

	-- our own change goes out once, however many edits were made in that second
	C.SetStation("bob builder", 4, "manual")
	C.SetNote("bob builder", "vip")
	C.AddPayment("bob builder", 100)
	C.Upsert("Anna Able", {}, "whisper")
	T.eq(#out, 0, "collected first")
	Settle()
	local sent = Sent("CUST")
	T.eq(#sent, 2)
	local byName = {}
	for _, m in ipairs(sent) do byName[m.data.name] = m end
	T.eq(byName["Bob Builder"].data.station, 4); T.eq(byName["Bob Builder"].data.notes, "vip")
	T.eq(byName["Bob Builder"].data.paid, 50100); T.eq(byName["Bob Builder"].target, "Lock-Two")
	T.ok(byName["Bob Builder"].data.updated > now - 10)
	T.ok(byName["Anna Able"])
end)

T.test("removals and their tombstones travel both ways", function()
	Setup(true)
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	Settle(); wipe(out)
	T.eq(C.Remove(entry.key, "manual"), true)
	local del = Sent("DEL")
	T.eq(#del, 1); T.eq(del[1].target, "Lock-Two")
	T.eq(del[1].data, { key = "bob builder", at = g.removed["bob builder"], reason = "manual" })
	T.ok(del[1].data.at > entry.updated - 1)
	Settle()
	T.eq(#Sent("CUST"), 0, "a removed customer isn't sent after all")

	-- the other warlock's stale copy doesn't bring them back, a newer one does
	Incoming("CUST", Foreign("Bob Builder", g.removed["bob builder"] - 5), "Lock-Two")
	T.eq(C.Get("bob builder"), nil)
	Incoming("CUST", Foreign("Bob Builder", g.removed["bob builder"] + 5), "Lock-Two")
	T.ok(C.Get("bob builder"))

	-- a removal from over there
	wipe(out)
	Incoming("DEL", { key = "bob builder", at = C.Get("bob builder").updated - 1 }, "Lock-Two")
	T.ok(C.Get("bob builder"), "changed here after that removal")
	Incoming("DEL", { key = "bob builder", at = C.Get("bob builder").updated + 1, reason = "finished" }, "Lock-Two")
	T.eq(C.Get("bob builder"), nil)
	T.eq(g.history[#g.history].reason, "finished")
	Settle()
	T.eq(#out, 0, "no echo")
end)

T.test("the blacklist travels both ways", function()
	Setup(true)
	C.Blacklist("Bad Guy", "rude")
	local bl = Sent("BL")
	T.eq(#bl, 1); T.eq(bl[1].data.key, "bad guy"); T.eq(bl[1].data.record.reason, "rude"); T.eq(bl[1].data.record.name, "Bad Guy")
	wipe(out)
	C.Unblacklist("Bad Guy")
	T.eq(Sent("BL")[1].data.record.removed, true)

	wipe(out)
	C.Upsert("Other Guy", {}, "whisper")
	Settle(); wipe(out)
	Incoming("BL", { key = "other guy", record = { name = "Other Guy", reason = "scam", at = ns.Now(), by = "lock two" } }, "Lock-Two")
	T.eq((C.IsBlacklisted("Other Guy")), true); T.eq(C.Get("other guy"), nil)
	Incoming("BL", { key = "other guy", record = { name = "Other Guy", removed = true, at = ns.Now() - 100 } }, "Lock-Two")
	T.eq((C.IsBlacklisted("Other Guy")), true, "older")
	Incoming("BL", { key = "other guy", record = { name = "Other Guy", removed = true, at = ns.Now() + 1 } }, "Lock-Two")
	T.eq((C.IsBlacklisted("Other Guy")), false)
	Settle()
	T.eq(#out, 0, "no echo")
end)

T.test("FULL: merged entry by entry", function()
	Setup(true)
	local now = ns.Now()
	local mine = C.Upsert("Mine Newer", { station = 3 }, "manual")
	local old = C.Upsert("Old Here", {}, "whisper")
	local gone = C.Upsert("Gone There", {}, "whisper")
	C.Upsert("Bad Guy", {}, "whisper")
	Settle(); wipe(out); wipe(fired)
	T.eq(Sync.LastSync(), nil)
	Incoming("FULL", {
		customers = {
			["mine newer"] = Foreign("Mine Newer", mine.updated - 50, { station = 1 }),
			["old here"] = Foreign("Old Here", old.updated + 50, { station = 4 }),
			["new one"] = Foreign("New One", now),
			["junk"] = "not an entry",
		},
		removed = { ["gone there"] = gone.updated + 10, ["mine newer"] = mine.updated - 10 },
		blacklist = { ["bad guy"] = { name = "Bad Guy", reason = "rude", at = now + 1, by = "lock two" } },
	}, "Lock-Two")
	T.eq(C.Get("mine newer").station, 3, "ours is newer")
	T.eq(C.Get("old here").station, 4, "theirs is newer")
	T.ok(C.Get("new one"))
	T.eq(C.Get("gone there"), nil)
	T.eq((C.IsBlacklisted("Bad Guy")), true); T.eq(C.Get("bad guy"), nil)
	T.eq(g.lastSync["lock two"], ns.Now()); T.eq(Sync.LastSync(), ns.Now())
	T.eq(Fired("SYNCED lock two"), 1)
	T.eq(Sync.Peers()[1].lastSync, ns.Now())
	Settle(5)
	T.eq(#out, 0, "nothing merged is sent back")
end)

T.test("a peer in the group is reached over the group channel, once", function()
	Setup(true)
	Incoming("HELLO", { name = "Lock Four", reply = false }, "Lock-Four")
	T.eq(#out, 0, "not on the list")
	ns.Set("sync.peers", "Lock Two, Lock Four")
	Incoming("HELLO", { name = "Lock Four", reply = false }, "Lock-Four")
	Settle(5); wipe(out)
	T.eq(Sync.Broadcast("HERE", {}), 2, "two whispers while alone")
	wipe(out)

	S.inGroup = true
	S.units.party1 = { name = "Lock", surname = "Two", class = "WARLOCK", faction = "Alliance" }
	S.units.party2 = { name = "Bob", surname = "Builder", class = "MAGE", faction = "Alliance" }
	WoW.Fire("GROUP_ROSTER_UPDATE")
	Settle(5)
	local hello = Sent("HELLO")
	T.eq(#hello, 1, "the group is greeted once when a peer joins")
	T.eq(hello[1].channel, "PARTY"); T.eq(hello[1].data.reply, true)
	wipe(out)
	C.Upsert("Bob Builder", {}, "whisper")
	Settle()
	local sent = Sent("CUST")
	T.eq(#sent, 2)
	local channels = {}
	for _, m in ipairs(sent) do channels[m.channel] = (m.target or true) end
	T.eq(channels, { PARTY = true, WHISPER = "Lock-Four" })
	S.inRaid = true
	wipe(out)
	T.eq(Sync.Broadcast("HERE", {}), 2)
	T.eq(out[1].channel, "RAID")
	S.inRaid, S.inGroup, S.units.party1, S.units.party2 = false, false, nil, nil
	WoW.Fire("GROUP_ROSTER_UPDATE")
	Settle(5)
end)

T.test("presence: stations are shared, and peers go offline when quiet", function()
	Setup(true)
	T.eq(Sync.PeerAt(3)[1].key, "lock two")
	Incoming("HERE", { station = 1, zone = "The Barrens", shards = 3 }, "Lock-Two")
	T.eq(Fired("PEERS_CHANGED"), 1)
	T.eq(Sync.PeerAt(3), {}); T.eq(Sync.PeerAt(1)[1].zone, "The Barrens"); T.eq(Sync.PeerAt(1)[1].shards, 3)
	Incoming("HERE", { station = 1, zone = "The Barrens", shards = 3 }, "Lock-Two")
	T.eq(Fired("PEERS_CHANGED"), 1, "nothing new, no event")
	Incoming("HERE", { station = "nonsense", zone = 5 }, "Lock-Two")
	T.eq(Sync.Peers()[1].station, nil)

	-- our own station change is announced a moment later
	wipe(out)
	S.zone, S.mapID = "Loch Modan", 1432
	WoW.Fire("ZONE_CHANGED_NEW_AREA")
	Settle()
	local here = Sent("HERE")
	T.eq(#here, 1); T.eq(here[1].data.station, 3); T.eq(here[1].data.zone, "Loch Modan")
	-- with presence off the station stays private, but the peer still hears from us
	ns.Set("sync.presence", false)
	wipe(out)
	ns.Fire("SHARDS_CHANGED", 4)
	Settle()
	T.eq(#Sent("HERE"), 1); T.eq(Sent("HERE")[1].data, {})
	ns.Set("sync.presence", true)
	S.zone, S.mapID = "Stonetalon Mountains", 1442
	WoW.Fire("ZONE_CHANGED_NEW_AREA")

	-- the regular beat keeps going out; a peer that stays quiet drops off
	wipe(out)
	WoW.Advance(200, 5)
	T.ok(#Sent("HERE") >= 1)
	WoW.Advance(450, 5)
	T.eq(Sync.Peers()[1].online, false)
	T.eq(Sync.PeerAt(1), {})
	wipe(out)
	C.Upsert("Bob Builder", {}, "whisper")
	Settle()
	T.eq(#out, 0, "nobody to tell")
end)

T.test("an offline peer: the system line is ours, and the whispers stop", function()
	Setup(true)
	T.eq(Sync.Broadcast("HERE", {}), 1)
	wipe(fired)
	WoW.Fire("CHAT_MSG_SYSTEM", "No player named 'Somebody Else' is currently playing.")
	WoW.Fire("CHAT_MSG_SYSTEM", WoW.SECRET)
	WoW.Fire("CHAT_MSG_SYSTEM", "You are now AFK.")
	T.eq(Sync.Peers()[1].online, true)
	WoW.Fire("CHAT_MSG_SYSTEM", "No player named 'Lock-Two' is currently playing.")
	T.eq(Sync.Peers()[1].online, false)
	T.eq(Fired("PEERS_CHANGED"), 1)
	T.eq(Sync.Broadcast("HERE", {}), 0)
	-- long after the whisper such a line is somebody else's business
	Incoming("HELLO", { name = "Lock Two", reply = false }, "Lock-Two")
	WoW.Advance(30, 1)
	WoW.Fire("CHAT_MSG_SYSTEM", "No player named 'Lock-Two' is currently playing.")
	T.eq(Sync.Peers()[1].online, true)
end)

T.test("sync switched off: nothing in, nothing out", function()
	Setup(true)
	ns.Set("sync.enabled", false)
	Settle(); wipe(out)
	T.eq(Sync.Broadcast("HERE", {}), 0)
	T.eq(Sync.SyncNow(), 0)
	C.Upsert("Bob Builder", {}, "whisper")
	C.Remove("bob builder")
	C.Blacklist("Bad Guy")
	Settle()
	T.eq(#out, 0)
	Incoming("CUST", Foreign("Anna Able"), "Lock-Two")
	T.eq(C.Get("anna able"), nil)
	ns.Set("sync.enabled", true)
end)

T.test("SyncNow, AddPeer and RemovePeer", function()
	Setup(true)
	T.eq(Sync.SyncNow(), 1)
	local hello = Sent("HELLO")
	T.eq(#hello, 1); T.eq(hello[1].target, "Lock-Two", "the name the peer answered from")
	T.eq(hello[1].data.reply, true); T.eq(hello[1].data.full, true)
	wipe(out)
	-- the answer to that brings the full list even though the peer was online already
	WoW.Advance(5)
	Incoming("HELLO", { name = "Lock Two", reply = false, full = true }, "Lock-Two")
	T.eq(#Sent("FULL"), 1)

	wipe(out); wipe(fired)
	T.eq(Sync.AddPeer("lock-five"), true)
	T.eq(ns.Get("sync.peers"), "Lock Two, lock five")
	T.eq(Sync.IsPeer("Lock Five"), true)
	T.ok(Fired("PEERS_CHANGED") >= 1)
	T.eq(Sync.AddPeer("Lock Five"), false, "already there")
	T.eq(Sync.AddPeer("Pytte Soulreaper"), false); T.eq(Sync.AddPeer(""), false); T.eq(Sync.AddPeer(WoW.SECRET), false)
	Settle()
	T.eq(#Sent("HELLO", "lock five"), 1, "the new peer is greeted")
	T.eq(#Sync.Peers(), 2)

	wipe(fired)
	T.eq(Sync.RemovePeer("Lock Two"), true)
	T.eq(ns.Get("sync.peers"), "lock five")
	T.eq(Sync.IsPeer("Lock Two"), false); T.eq(g.peers["lock two"], nil)
	T.ok(Fired("PEERS_CHANGED") >= 1)
	T.eq(Sync.RemovePeer("Lock Two"), false)
	wipe(out)
	Incoming("CUST", Foreign("Bob Builder"), "Lock-Two")
	T.eq(C.Get("bob builder"), nil, "no longer listened to")
	ns.Set("sync.peers", ""); ns.Set("service.priceMode", "SUMMON")
	T.eq(Sync.Peers(), {})
end)

-- The ask: no table and string garbage in hot paths. The peer list is read for
-- every sync message and every second the customer window is open.
T.test("the peer list is parsed once until the setting changes", function()
	Setup(false)
	local parses, SplitList = 0, ns.SplitList
	ns.SplitList = function(text, ...)
		if text == "Lock Two, Lock Three" then parses = parses + 1 end
		return SplitList(text, ...)
	end
	ns.Set("sync.peers", "Lock Two, Lock Three")
	for _ = 1, 10 do Sync.Peers() end
	T.eq(Sync.IsPeer("Lock Three"), true)
	ns.SplitList = SplitList
	T.eq(parses, 1)
	ns.Set("sync.peers", "Lock Two")
	T.eq(Sync.IsPeer("Lock Three"), false, "an edit applies at once")
	T.eq(#Sync.Peers(), 1)
end)

T.test("a wipe is passed on as a full list with its tombstones", function()
	Setup(true)
	C.Upsert("Bob Builder", {}, "whisper")
	Settle(); wipe(out)
	C.Wipe("customers")
	Settle()
	local full = Sent("FULL")
	T.eq(#full, 1)
	T.ok(full[1].data.removed["bob builder"]); T.eq(next(full[1].data.customers), nil)
end)

T.test("two warlocks record different payments for one customer: none is lost", function()
	Setup(true)
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	Settle(); wipe(out)
	local base = entry.updated
	-- we take 2g in a trade; in the same moment the other warlock, who has not heard of it, takes 3g
	C.AddPayment(entry.key, 20000)
	local theirs = Foreign("Bob Builder", base + 1, { money = { ["lock two"] = { paid = 30000, charged = 0, at = ns.Now() } } })
	Incoming("CUST", theirs, "Lock-Two")
	T.eq(C.Get("bob builder").paid, 50000, "their older copy still brings their payment")
	-- and when theirs is the newer one, ours survives
	theirs.updated = entry.updated + 5
	Incoming("CUST", theirs, "Lock-Two")
	T.eq(C.Get("bob builder").paid, 50000)
	T.eq(C.Get("bob builder").by, "lock two")
	Settle()
	local sent = Sent("CUST")
	T.eq(#sent, 1, "only our own change went out")
	T.eq(sent[1].data.money["pytte soulreaper"].paid, 20000)
	-- a full sync carries the records as well
	WoW.Advance(5)
	Incoming("HELLO", { name = "Lock Two", reply = false, full = true }, "Lock-Two")
	local full = Sent("FULL")
	T.eq(full[1].data.customers["bob builder"].money["lock two"].paid, 30000)
end)
