-- Bag Lady - sync: keeps the customer list, the blacklist and "who stands at
-- which station" the same on all your warlocks. Messages go by whisper to
-- peers that answered this session, or once over the group channel when a
-- peer is in the group. Only trusted senders are listened to: the names in
-- sync.peers (the sender's name comes from the server, so it can't be faked),
-- and - optionally - anyone whose HELLO proves the shared pass phrase. That
-- proof is a keyed fingerprint over the sender's name and the time, good for
-- a few minutes; it is no cryptography, so a short phrase can be guessed by
-- someone who has seen a HELLO. Everybody else is ignored without a reply.
local ADDON, ns = ...
local M = ns.Module("Sync")

local VERSION = 1
local ONLINE = 600          -- a peer is online when heard from in the last 10 minutes
local BEAT = 180            -- seconds between presence messages
local BATCH = 1             -- customer changes are collected this long
local RETRY = 5             -- wait when messaging is restricted
local LOGIN_DELAY = 5       -- the first HELLO after login
local FULL_EVERY = 3        -- at most one full sync per peer in this many seconds
local HUSH = 10             -- seconds a "no such player" line is expected after a whisper
local KEYED_TTL = 30 * 86400
local PROOF_WINDOW = 300    -- seconds a pass phrase proof stays good

local heard = {}            -- peer key -> GetTime() of its last message this session
local authed = {}           -- peer key -> true: proved the pass phrase this session
local proofAt = {}          -- peer key -> time stamp of the newest proof taken from it
local address = {}          -- peer key -> the sender name to whisper back to
local lastFull = {}         -- peer key -> GetTime() of the last full sync sent
local hushed = {}           -- name key -> GetTime() until which "no such player" is ours
local hailed = {}           -- name key -> true: was in the group at the last group HELLO
local dirty = {}            -- customer key -> true: changed, not sent yet
local flushQueued, presenceQueued, fullQueued, helloQueued = false, false, false, false
local shardCount
local seenPeers, seenKey

local function Customers() return ns.modules.Customers end
local function Enabled() return ns.db ~= nil and ns.Get("sync.enabled") and true or false end
local function Phrase() return ns.Get("sync.key") or "" end

-- Two name keys for the same player: equal, or one is the other plus a
-- surname or realm.
local function SameName(a, b)
	if a == b then return true end
	return a:sub(1, #b + 1) == b .. " " or b:sub(1, #a + 1) == a .. " "
end

local function Muted()
	local fn = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
	if not fn then return false end
	local ok, locked = pcall(fn)
	return ok and locked and true or false
end

-- The names in sync.peers as { name key = name } (without yourself, so the
-- same list can be pasted on every character). It is read for every sync
-- message and every second the window is open, so the parse is kept until
-- the setting or my name changes. Read only: a caller that changes the set
-- takes ListedCopy().
local cached, cachedText, cachedMe
local function Listed()
	local text, me = ns.Get("sync.peers"), ns.PlayerKey()
	if cached and text == cachedText and me == cachedMe then return cached end
	cached, cachedText, cachedMe = {}, text, me
	for _, name in ipairs(ns.SplitList(text)) do
		local key = ns.NameKey(name)
		if key ~= "" and key ~= me then cached[key] = ns.DisplayName(name) end
	end
	return cached
end
local function ListedCopy()
	local set = {}
	for key, name in pairs(Listed()) do set[key] = name end
	return set
end

local function Trusted(key)
	if not key or key == ns.PlayerKey() then return false end
	return authed[key] == true or Listed()[key] ~= nil
end

local function Online(key)
	return heard[key] ~= nil and GetTime() - heard[key] < ONLINE
end

-- The proof a character sends for the shared pass phrase at a time (nil
-- without one): bound to its name and to that moment.
local function Proof(key, at)
	local phrase = Phrase()
	if phrase == "" then return nil end
	return ns.Seal(phrase, key .. ":" .. tostring(at))
end

-- Checks the proof in a HELLO. true: the sender knows our pass phrase.
-- false: it doesn't (no proof, or a wrong one). nil: the proof is too old or
-- one we have seen before - that HELLO is not to be listened to at all.
local function Proven(from, key, data)
	local at = tonumber(data.at)
	if Phrase() == "" or type(data.auth) ~= "string" or not at then return false end
	if data.auth ~= Proof(from, at) then return false end
	if math.abs(ns.Now() - at) > PROOF_WINDOW or (proofAt[key] and at < proofAt[key]) then return nil end
	proofAt[key] = at
	return true
end

--==========================================================================
--  SENDING
--==========================================================================

-- Whispering an offline character prints "No player named ..." - for a
-- moment after a whisper to name that line is expected and kept out of chat.
function M.Hush(name)
	if not ns.Readable(name) or type(name) ~= "string" then return end
	hushed[ns.NameKey(name)] = GetTime() + HUSH
end

local function Send(kind, payload, channel, target, priority)
	if Muted() then return false end
	local text = ns.BL:Serialize({ v = VERSION, kind = kind, from = ns.PlayerKey(), data = payload })
	if channel == "WHISPER" then M.Hush(target) end
	ns.BL:SendCommMessage(ns.COMM_PREFIX, text, channel, target, priority or "NORMAL")
	return true
end

local function Presence()
	if not ns.Get("sync.presence") then return {} end
	local zone = GetRealZoneText and GetRealZoneText()
	local found, shards = ns.Call("Summon", "Shards")
	if found and type(shards) == "number" then shardCount = shards end
	return { station = ns.MyStation(), zone = ns.Readable(zone) and zone or nil, shards = shardCount }
end

-- reply asks for a HELLO back, full for a full sync as well.
local function Hello(channel, target, reply, full)
	local data = Presence()
	data.name, data.version = ns.PlayerName(), ns.Version()
	data.reply, data.full = reply and true or false, full and true or false
	data.at = ns.Now()
	data.auth = Proof(ns.PlayerKey(), data.at)
	return Send("HELLO", data, channel, target)
end

-- Who to whisper for a peer key.
local function Address(key)
	if address[key] then return address[key] end
	local rec = ns.db.global.peers[key]
	return (rec and rec.name) or Listed()[key] or key
end

local function InMyGroup(key)
	local unit = ns.Roster()[key]
	return unit ~= nil and unit ~= "player"
end

-- Sends one message to every trusted peer that is online: once over the
-- group channel when one of them is in the group, by whisper to the rest.
-- Returns the number of messages sent.
function M.Broadcast(kind, payload)
	if not Enabled() or type(kind) ~= "string" then return 0 end
	local targets, grouped = {}, false
	for key in pairs(heard) do
		if Online(key) and Trusted(key) then
			if InMyGroup(key) then grouped = true else targets[#targets + 1] = key end
		end
	end
	local sent, channel = 0, ns.GroupChannel()
	if grouped and channel then
		if Send(kind, payload, channel) then sent = sent + 1 end
	end
	for _, key in ipairs(targets) do
		if Send(kind, payload, "WHISPER", Address(key), kind == "FULL" and "BULK" or nil) then sent = sent + 1 end
	end
	return sent
end

local function SendFull(key)
	local C = Customers()
	if not C or (lastFull[key] and GetTime() - lastFull[key] < FULL_EVERY) then return false end
	lastFull[key] = GetTime()
	return Send("FULL", C.Export(), "WHISPER", Address(key), "BULK")
end

-- Says hello to the group when someone joined since the last time: that is
-- how a warlock known only by the pass phrase (or not heard yet) is found.
local function HelloGroup(force)
	local channel = ns.GroupChannel()
	if not channel then
		wipe(hailed)
		return false
	end
	local listed, fresh = Listed(), false
	for key, unit in pairs(ns.Roster()) do
		if unit ~= "player" and not hailed[key] and (Phrase() ~= "" or listed[key]) then fresh = true end
	end
	if not (fresh or force) or not Hello(channel, nil, true, force) then return false end
	wipe(hailed)
	for key in pairs(ns.Roster()) do hailed[key] = true end
	return true
end

-- HELLO to every peer on the list (and those known by the pass phrase);
-- the ones that answer get a full sync, and send theirs.
function M.SyncNow()
	if not Enabled() then return 0 end
	local sent, targets = 0, ListedCopy()
	if Phrase() ~= "" then
		for key, rec in pairs(ns.db.global.peers) do
			if rec.keyed and not targets[key] and key ~= ns.PlayerKey() then targets[key] = rec.name or key end
		end
	end
	local grouped = false
	for key, name in pairs(targets) do
		if InMyGroup(key) then
			grouped = true
		elseif Hello("WHISPER", address[key] or name, true, true) then
			sent = sent + 1
		end
	end
	if (grouped or Phrase() ~= "") and HelloGroup(true) then sent = sent + 1 end
	return sent
end

--==========================================================================
--  RECEIVING
--==========================================================================

local function Station(v)
	v = tonumber(v)
	if v and v == math.floor(v) and v >= 0 and v <= 4 then return v end
end

-- Notes that a peer was heard from, with its presence when the message had some.
local function Seen(key, sender, data, hello)
	local peers = ns.db.global.peers
	local rec = peers[key]
	if not rec then
		rec = {}
		peers[key] = rec
	end
	local changed = not Online(key)
	heard[key], address[key] = GetTime(), sender
	rec.seen = ns.Now()
	rec.keyed = (authed[key] and not Listed()[key]) and true or nil
	if data then
		local station = Station(data.station)
		local zone = type(data.zone) == "string" and data.zone:sub(1, 64) or nil
		local shards = tonumber(data.shards)
		if station ~= rec.station or zone ~= rec.zone or shards ~= rec.shards then changed = true end
		rec.station, rec.zone, rec.shards = station, zone, shards
		if hello then
			if type(data.name) == "string" and SameName(ns.NameKey(data.name), key) then rec.name = ns.DisplayName(data.name) end
			rec.version = type(data.version) == "string" and data.version:sub(1, 20) or rec.version
		end
	end
	rec.name = rec.name or Listed()[key] or ns.DisplayName(sender)
	if changed then ns.Fire("PEERS_CHANGED") end
end

local function MergeFull(data)
	local C = Customers()
	if type(data.blacklist) == "table" then
		for key, record in pairs(data.blacklist) do C.MergeBlacklist(key, record) end
	end
	if type(data.removed) == "table" then
		for key, at in pairs(data.removed) do C.MergeRemoved(key, at) end
	end
	if type(data.customers) == "table" then
		for _, entry in pairs(data.customers) do C.Merge(entry) end
	end
end

-- One sync message from the addon channel. Anything that isn't a well-formed
-- message from a trusted sender is dropped without a word.
function M.OnComm(prefix, text, channel, sender)
	if prefix ~= ns.COMM_PREFIX or not Enabled() then return end
	if not ns.Readable(text, channel, sender) or type(text) ~= "string" or type(sender) ~= "string" then return end
	local ok, msg = ns.BL:Deserialize(text)
	if not ok or type(msg) ~= "table" or msg.v ~= VERSION then return end
	local kind, data = msg.kind, msg.data
	if type(kind) ~= "string" or type(data) ~= "table" or type(msg.from) ~= "string" then return end
	-- The sender's name comes from the server; "from" only has to agree with it.
	local from = ns.NameKey(msg.from)
	local key = ns.NameKey(ns.FullName(sender) or sender)
	if from == "" or key == "" or not SameName(from, key) then return end
	if #from > #key then key = from end
	if key == ns.PlayerKey() then return end
	local C = Customers()
	if not C then return end

	if kind == "HELLO" then
		local proven = Proven(from, key, data)
		if proven then
			authed[key] = true
		elseif proven == false then
			authed[key] = nil
		end
		if not Trusted(key) or (proven == nil and not Listed()[key]) then return end
		-- A peer met for the first time this session, or one that asks for it,
		-- gets everything; after that the single changes keep both in step.
		local full = data.full or not Online(key)
		Seen(key, sender, data, true)
		if data.reply then Hello("WHISPER", sender, false, full) end
		if full then SendFull(key) end
		return
	end
	if not Trusted(key) then return end

	if kind == "HERE" then
		Seen(key, sender, data)
		return
	end
	Seen(key, sender)
	if kind == "CUST" then
		C.Merge(data)
	elseif kind == "DEL" then
		C.MergeRemoved(data.key, data.at, data.reason)
	elseif kind == "BL" then
		C.MergeBlacklist(data.key, data.record)
	elseif kind == "FULL" then
		MergeFull(data)
		ns.db.global.lastSync[key] = ns.Now()
		ns.Fire("SYNCED", key)
	end
end

--==========================================================================
--  WHAT GOES OUT WHEN
--==========================================================================

local function Flush()
	flushQueued = false
	if not Enabled() then
		wipe(dirty)
		return
	end
	if Muted() then
		flushQueued = true
		C_Timer.After(RETRY, Flush)
		return
	end
	local C = Customers()
	for key in pairs(dirty) do
		dirty[key] = nil
		local entry = C and C.Get(key)
		if entry then M.Broadcast("CUST", entry) end
	end
end

-- Changes that arrived by sync are never sent on: only local ones are.
ns.Listen("CUSTOMER_CHANGED", function(key, _, origin)
	if origin == "sync" or not key then return end
	dirty[key] = true
	if flushQueued then return end
	flushQueued = true
	C_Timer.After(BATCH, Flush)
end)

-- Everything at once to everyone (after a wipe).
local function FullSoon()
	if fullQueued then return end
	fullQueued = true
	C_Timer.After(BATCH, function()
		fullQueued = false
		local C = Customers()
		if C then M.Broadcast("FULL", C.Export()) end
	end)
end

ns.Listen("CUSTOMER_REMOVED", function(key, origin, _, reason)
	if origin == "sync" then return end
	if not key then return FullSoon() end
	dirty[key] = nil
	local C = Customers()
	local at = C and C.Export().removed[key] or ns.Now()
	M.Broadcast("DEL", { key = key, at = at, reason = reason })
end)

ns.Listen("BLACKLIST_CHANGED", function(key, origin)
	if origin == "sync" then return end
	if not key then return FullSoon() end
	local C = Customers()
	local record = C and C.Export().blacklist[key]
	if record then M.Broadcast("BL", { key = key, record = record }) end
end)

local function PresenceSoon()
	if presenceQueued then return end
	presenceQueued = true
	C_Timer.After(2, function()
		presenceQueued = false
		M.Broadcast("HERE", Presence())
	end)
end

ns.Listen("STATION_CHANGED", PresenceSoon)
ns.Listen("SHARDS_CHANGED", function(count)
	if type(count) == "number" then shardCount = count end
	PresenceSoon()
end)

-- A peer that joins the group is greeted there (a moment later: the roster
-- changes several times while a group forms).
ns.Listen("ROSTER_CHANGED", function()
	if helloQueued or not ns.db then return end
	helloQueued = true
	C_Timer.After(2, function()
		helloQueued = false
		if Enabled() then HelloGroup(false) end
	end)
end)

-- The name in a "No player named '...' is currently playing." line that we
-- caused ourselves; nil for any other system message.
local notFound
local function Expected(msg)
	if not ns.Readable(msg) or type(msg) ~= "string" then return nil end
	if notFound == nil then
		local template = ERR_CHAT_PLAYER_NOT_FOUND_S
		if type(template) == "string" then
			local pattern = template:gsub("[%^%$%(%)%.%[%]%*%+%-%?%%]", "%%%0")
			pattern = pattern:gsub("%%%%s", "(.+)")
			notFound = "^" .. pattern .. "$"
		else
			notFound = false
		end
	end
	local name = notFound and msg:match(notFound)
	if not name then return nil end
	local key = ns.NameKey(name)
	if hushed[key] and hushed[key] >= GetTime() then return key end
end

-- A peer we whispered turned out to be offline: stop whispering it.
ns.On("CHAT_MSG_SYSTEM", function(msg)
	local key = Expected(msg)
	if not key then return end
	for peer in pairs(heard) do
		if SameName(peer, key) then
			heard[peer] = nil
			ns.Fire("PEERS_CHANGED")
		end
	end
end)

--==========================================================================
--  PEERS
--==========================================================================

-- Is this name one of your trusted warlocks?
function M.IsPeer(name)
	if not ns.Readable(name) or type(name) ~= "string" or name == "" or not ns.db then return false end
	return Trusted(ns.NameKey(ns.FullName(name) or name))
end

-- Every peer on the list plus the ones trusted by pass phrase, by name.
function M.Peers()
	local g, listed, list = ns.db.global, Listed(), {}
	local function Add(key, name)
		local rec = g.peers[key] or {}
		list[#list + 1] = {
			key = key, name = rec.name or name, station = rec.station, zone = rec.zone, seen = rec.seen,
			version = rec.version, shards = rec.shards, online = Online(key), trusted = Trusted(key),
			lastSync = g.lastSync[key],
		}
	end
	for key, name in pairs(listed) do Add(key, name) end
	local keyed = Phrase() ~= ""
	for key, rec in pairs(g.peers) do
		if not listed[key] and key ~= ns.PlayerKey() and (authed[key] or (keyed and rec.keyed)) then Add(key, key) end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

-- The online peers standing at a station.
function M.PeerAt(station)
	local list = {}
	for _, peer in ipairs(M.Peers()) do
		if peer.online and peer.station == station then list[#list + 1] = peer end
	end
	return list
end

-- When the last full sync with any peer arrived; nil if never.
function M.LastSync()
	local newest
	for _, at in pairs(ns.db.global.lastSync) do
		if not newest or at > newest then newest = at end
	end
	return newest
end

local function WritePeers(listed)
	local names = {}
	for _, name in pairs(listed) do names[#names + 1] = name end
	table.sort(names)
	return ns.Set("sync.peers", table.concat(names, ", "))
end

-- Puts a character on the peer list and says hello to it.
function M.AddPeer(name)
	if not ns.Readable(name) or type(name) ~= "string" then return false end
	name = ns.DisplayName(name:gsub(",", " "))
	local key = ns.NameKey(name)
	if key == "" or key == ns.PlayerKey() then return false end
	local list = ListedCopy()
	if list[key] then return false end
	list[key] = name
	return WritePeers(list)
end

-- Takes a character off the peer list and forgets what was known about it.
function M.RemovePeer(name)
	if not ns.Readable(name) or type(name) ~= "string" then return false end
	local key = ns.NameKey(name)
	local list = ListedCopy()
	if not list[key] then return false end
	list[key] = nil
	local g = ns.db.global
	g.peers[key], g.lastSync[key] = nil, nil
	heard[key], address[key], authed[key], proofAt[key] = nil, nil, nil, nil
	return WritePeers(list)
end

--==========================================================================
--  LIFECYCLE
--==========================================================================

local function Beat()
	if not Enabled() then return end
	M.Broadcast("HERE", Presence())
	local now, peers = ns.Now(), ns.db.global.peers
	for key, rec in pairs(peers) do
		if rec.keyed and now - (rec.seen or 0) > KEYED_TTL then peers[key] = nil end
	end
	for key, untilTime in pairs(hushed) do
		if untilTime < GetTime() then hushed[key] = nil end
	end
end

function M:Enable()
	ns.BL:RegisterComm(ns.COMM_PREFIX, function(...) M.OnComm(...) end)
	local addFilter = ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
	if addFilter then
		addFilter("CHAT_MSG_SYSTEM", function(_, _, msg)
			return Expected(msg) ~= nil
		end)
	end
	C_Timer.After(LOGIN_DELAY, function() M.SyncNow() end)
	C_Timer.NewTicker(BEAT, Beat)
end

-- A changed peer list or pass phrase: tell the windows, greet the new peers.
function M:Apply()
	local peers, key = ns.Get("sync.peers") or "", Phrase()
	if seenPeers == nil then
		seenPeers, seenKey = peers, key
		return
	end
	if peers == seenPeers and key == seenKey then return end
	if key ~= seenKey then wipe(authed); wipe(proofAt) end
	seenPeers, seenKey = peers, key
	ns.Fire("PEERS_CHANGED")
	C_Timer.After(1, function() M.SyncNow() end)
end
