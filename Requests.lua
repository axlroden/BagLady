-- Bag Lady - requests: people ask for a summon with a keyword in chat. A
-- request makes them a customer and gets an invite; the automatic whispers
-- only ever go to people who whispered us first this session.
local ADDON, ns = ...
local M = ns.Module("Requests")
local format = string.format

local PARTY_SIZE, RAID_SIZE = 5, 40
local RAID_DELAY = 1          -- seconds between converting to a raid and the invite
local STEP_WORDS = { "step", "stop", "station", "stage", "#" }
local REPLY_MAX, REPLY_WINDOW = 5, 3600   -- automatic whispers one sender gets per hour at most

local contacted = {}          -- name key -> true: whispered us this session
local lastReply = {}          -- name key -> GetTime() of the last automatic whisper
local replies = {}            -- name key -> { since, count }: automatic whispers in the running hour

-- The Customers module, or nil while it isn't loaded.
local function Customers() return ns.modules.Customers end

--==========================================================================
--  KEYWORDS
--==========================================================================

-- The request keywords, lower-cased.
function M.Keywords()
	return ns.SplitList(ns.Get("requests.keywords"), true)
end

-- A digit 1-4 standing on its own in the text ("to 3 please", not "123").
local function LoneDigit(text)
	local n = text:match("%f[%d]([1-4])%f[%D]")
	return n and tonumber(n) or nil
end

-- The station in a message that is nothing but a number: "3", "step 3", "#3".
local function StepOnly(msg)
	local n = msg:match("^([1-4])$")
	if not n then
		for _, word in ipairs(STEP_WORDS) do
			if msg:sub(1, #word) == word then
				n = msg:sub(#word + 1):match("^%s*([1-4])$")
				if n then break end
			end
		end
	end
	return n and tonumber(n) or nil
end

-- Where kw stands in msg as whole words ("bag" in "a bag pls", not in
-- "garbage"): from, to - or nil. Letters, digits and UTF-8 bytes are word
-- characters.
local function FindWord(msg, kw)
	local init = 1
	while true do
		local from, to = msg:find(kw, init, true)
		if not from then return nil end
		local before, after = msg:sub(from - 1, from - 1), msg:sub(to + 1, to + 1)
		if not before:find("[%w\128-\255]") and not after:find("[%w\128-\255]") then return from, to end
		init = from + 1
	end
end

-- What a chat line asks for: "request" (with the station 1-4 when a lone
-- digit comes with the keyword), "step" and the station when the message is
-- just that number, "leave" for "-keyword", nil for everything else.
function M.Classify(text)
	if not ns.Readable(text) or type(text) ~= "string" then return nil end
	local msg = ns.Trim(text):lower()
	if msg == "" then return nil end
	local exact, numbers = ns.Get("requests.exact"), ns.Get("requests.stepNumbers")
	local keywords = M.Keywords()
	for _, kw in ipairs(keywords) do
		if msg == "-" .. kw then return "leave" end
	end
	for _, kw in ipairs(keywords) do
		if msg == kw then return "request" end
	end
	if exact then
		if numbers then
			local n, rest = msg:match("^([1-4])%s+(.+)$")
			if not n then rest, n = msg:match("^(.-)%s+([1-4])$") end
			if n then
				for _, kw in ipairs(keywords) do
					if rest == kw then return "request", tonumber(n) end
				end
			end
		end
	else
		for _, kw in ipairs(keywords) do
			local from, to = FindWord(msg, kw)
			if from then
				if not numbers then return "request" end
				return "request", LoneDigit(msg:sub(1, from - 1) .. " " .. msg:sub(to + 1))
			end
		end
	end
	if numbers then
		local n = StepOnly(msg)
		if n then return "step", n end
	end
end

--==========================================================================
--  CLICKERS, REPLIES
--==========================================================================

-- Helpers who click the portal: listed in the settings (full name, or just
-- the first name) or one of your own synced warlocks. Invited, never customers.
function M.IsClicker(name)
	if not ns.Readable(name) or name == "" then return false end
	local full = ns.FullName(name) or name
	local key, first = ns.NameKey(full), ns.FirstName(full):lower()
	for _, clicker in ipairs(ns.SplitList(ns.Get("service.clickers"), true)) do
		local ck = ns.NameKey(clicker)
		if ck == key or ck == first then return true end
	end
	local found, peer = ns.Call("Sync", "IsPeer", full)
	return found and peer and true or false
end

-- True when key may get an automatic whisper now; starts the cooldown.
-- Besides the cooldown there is a cap per hour: should the other side answer
-- every whisper of ours automatically, the exchange dies out after a few.
local function TakeReplySlot(key)
	if not contacted[key] then return false end
	local now, cooldown = GetTime(), ns.Get("requests.replyCooldown") or 60
	if lastReply[key] and now - lastReply[key] < cooldown then return false end
	local r = replies[key]
	if not r or now - r.since > REPLY_WINDOW then
		r = { since = now, count = 0 }
		replies[key] = r
	end
	if r.count >= REPLY_MAX then return false end
	r.count = r.count + 1
	lastReply[key] = now
	return true
end

-- Whispers messages.<messageKey> to a customer: only to people who whispered
-- us first, and at most one automatic whisper per sender per cooldown.
function M.Reply(key, messageKey)
	local C = Customers()
	local entry = C and key and C.Get(key)
	if not entry or not messageKey then return false end
	local msg = ns.Message(messageKey, entry)
	if msg == "" or not contacted[key] then return false end
	if not TakeReplySlot(key) then return false end
	if ns.Whisper(entry.name, msg) then return true end
	lastReply[key], replies[key].count = nil, replies[key].count - 1
	return false
end

-- Seconds until key can get the next automatic whisper (0 = now).
function M.ReplyWait(key)
	local last = lastReply[key]
	if not last then return 0 end
	return math.max(0, (ns.Get("requests.replyCooldown") or 60) - (GetTime() - last))
end

--==========================================================================
--  INVITES
--==========================================================================

-- Only the leader (or a raid assistant) can invite; alone anyone can.
local function CanInvite()
	if not IsInGroup() then return true end
	if not UnitIsGroupLeader then return true end
	if UnitIsGroupLeader("player") then return true end
	return IsInRaid() and UnitIsGroupAssistant and UnitIsGroupAssistant("player") and true or false
end

local function SendInvite(name)
	local invite = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
	if invite then invite(name) end
end

-- Invites a player by name, converting a full party to a raid first when
-- that is allowed. Returns true when the invite went out (or is on its way).
local function InviteName(name, quiet)
	if ns.UnitFor(name) then return false end
	if not CanInvite() then
		if not quiet then ns.Print(format("can't invite %s: you are not the group leader.", name)) end
		return false
	end
	local members = GetNumGroupMembers and GetNumGroupMembers() or 0
	if IsInRaid() then
		if members >= RAID_SIZE then
			if not quiet then ns.Print(format("can't invite %s: the raid is full.", name)) end
			return false
		end
	elseif IsInGroup() and members >= PARTY_SIZE then
		local convert = (C_PartyInfo and C_PartyInfo.ConvertToRaid) or ConvertToRaid
		local leader = not UnitIsGroupLeader or UnitIsGroupLeader("player")
		if not (ns.Get("service.autoRaid") and convert and leader) then
			if not quiet then ns.Print(format("can't invite %s: the party is full.", name)) end
			return false
		end
		convert()
		C_Timer.After(RAID_DELAY, function()
			if not ns.UnitFor(name) then SendInvite(name) end
		end)
		return true
	end
	SendInvite(name)
	return true
end

-- Invites one customer; false when they are in the group already or the
-- invite can't be sent.
function M.Invite(key)
	local C = Customers()
	local entry = C and key and C.Get(key)
	if not entry then return false end
	if not InviteName(entry.name) then return false end
	if entry.status == "waiting" then C.SetStatus(key, "invited") end
	M.Reply(key, "invite")
	return true
end

-- Invites everyone who is waiting and not in the group; returns how many.
function M.InviteAll()
	local C = Customers()
	if not (C and C.List) then return 0 end
	local n = 0
	for _, entry in ipairs(C.List({ status = "waiting" })) do
		if not ns.UnitFor(entry.name) and M.Invite(entry.key) then n = n + 1 end
	end
	if n == 0 then ns.Print("nobody is waiting for an invite.") end
	return n
end

--==========================================================================
--  ONE CHAT LINE
--==========================================================================

-- The other faction can't be summoned by us; only known for group members
-- and customers seen before.
local function WrongFaction(name, existing)
	if ns.Get("service.faction") ~= "MINE" then return false end
	local unit = ns.UnitFor(name)
	local faction = (unit and ns.Faction(unit)) or (existing and existing.faction)
	local mine = ns.Faction()
	return faction ~= nil and mine ~= nil and faction ~= mine
end

-- The full flow for one chat line; returns the customer entry when the line
-- was a request (or a step number from a customer).
function M.Handle(sender, text, channel)
	if not ns.Readable(sender, text, channel) then return nil end
	if type(sender) ~= "string" or type(text) ~= "string" then return nil end
	local name = ns.FullName(sender)
	if not name or ns.IsMe(name) then return nil end
	local key = ns.NameKey(name)
	-- Only a whisper opens the door for automatic whispers back; a request in
	-- say, yell, the group or the guild is served without one.
	if channel == "WHISPER" then contacted[key] = true end
	if not ns.Get("requests.enabled") or not ns.Get("requests.listen." .. channel) then return nil end
	local C = Customers()
	local kind, station = M.Classify(text)
	if not kind then
		if C and C.Get(key) then C.Touch(key) end
		return nil
	end

	if M.IsClicker(name) then
		if kind == "request" and ns.Get("requests.autoInvite") then InviteName(name, true) end
		return nil
	end
	if not C then return nil end
	if C.IsBlacklisted(name) then
		if ns.Get("requests.blacklist") == "REPLY" and TakeReplySlot(key) then
			ns.Whisper(name, ns.Message("blacklisted", nil, { name = ns.FirstName(name), fullname = name }))
		end
		return nil
	end

	local existing = C.Get(key)
	if kind == "leave" then
		if existing then
			C.Remove(key, "manual")
			ns.Print(format("%s left the queue.", name))
		end
		return nil
	end
	if kind == "step" and not existing then return nil end
	if WrongFaction(name, existing) then return nil end

	local fields = {}
	if station and ns.Get("quests.whisper") then fields.station = station end
	if existing and existing.status == "delivered" then
		fields.status, fields.requestedAt = "waiting", ns.Now()
	end
	local entry, created = C.Upsert(name, fields, "whisper")
	if not entry then return nil end
	C.Touch(key)

	if created then
		ns.Print(format("%s wants a summon%s.", entry.name, fields.station and (" to stop " .. fields.station) or ""))
		ns.Alert("request")
	end
	if ns.Get("requests.autoReply") then
		-- Someone who is in the queue already hears where they stand instead.
		local repeated = existing and (existing.status == "waiting" or existing.status == "invited")
		M.Reply(key, (repeated or kind == "step") and "queue" or "reply")
	end
	if ns.Get("requests.autoInvite") and not ns.UnitFor(entry.name) then M.Invite(key) end
	return C.Get(key) or entry
end

local CHAT_EVENTS = {
	CHAT_MSG_WHISPER = "WHISPER", CHAT_MSG_SAY = "SAY", CHAT_MSG_YELL = "YELL",
	CHAT_MSG_PARTY = "PARTY", CHAT_MSG_PARTY_LEADER = "PARTY",
	CHAT_MSG_RAID = "RAID", CHAT_MSG_RAID_LEADER = "RAID",
	CHAT_MSG_GUILD = "GUILD", CHAT_MSG_CHANNEL = "CHANNEL",
}
for event, channel in pairs(CHAT_EVENTS) do
	ns.On(event, function(text, sender) M.Handle(sender, text, channel) end)
end
