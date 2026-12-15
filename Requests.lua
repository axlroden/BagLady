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

-- The same list for Classify, which runs for every chat line heard: the parse
-- is kept until the setting changes. Read only.
local keywordText, keywordList
local function KeywordList()
	local text = ns.Get("requests.keywords")
	if not keywordList or text ~= keywordText then keywordText, keywordList = text, M.Keywords() end
	return keywordList
end

-- The station in a message that is nothing but a number: "3", "step 3", "#3";
-- "start" is station 0.
local function StepOnly(msg)
	if msg == "start" then return 0 end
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

-- The stop named in the text: a digit 1-4 standing on its own ("to 3 please",
-- not "123"), or the word "start" (0).
local function NamedStop(text)
	local n = text:match("%f[%d]([1-4])%f[%D]")
	if n then return tonumber(n) end
	return FindWord(text, "start") and 0 or nil
end

-- What a chat line asks for: "request" (with the station when a lone digit 1-4
-- or "start" comes with the keyword), "step" and the station when the message
-- is just that, "leave" for "-keyword", nil for everything else.
function M.Classify(text)
	if not ns.Readable(text) or type(text) ~= "string" then return nil end
	local msg = ns.Trim(text):lower()
	if msg == "" then return nil end
	local exact, numbers = ns.Get("requests.exact"), ns.Get("requests.stepNumbers")
	local keywords = KeywordList()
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
			if not n then
				rest = msg:match("^start%s+(.+)$") or msg:match("^(.-)%s+start$")
				n = rest and 0
			end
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
				return "request", NamedStop(msg:sub(1, from - 1) .. " " .. msg:sub(to + 1))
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
	-- Say, yell and channel lines come many a second in a city: unless they
	-- are served, they are dropped before any name work. A whisper goes on,
	-- since it marks its sender as contacted even while stopped.
	if channel ~= "WHISPER" and not (ns.Running() and ns.Get("requests.enabled") and ns.Get("requests.listen." .. channel)) then
		return nil
	end
	local name = ns.FullName(sender)
	if not name or ns.IsMe(name) then return nil end
	local key = ns.NameKey(name)
	-- Only a whisper opens the door for automatic whispers back; a request in
	-- say, yell, the group or the guild is served without one.
	if channel == "WHISPER" then contacted[key] = true end
	if not ns.Running() then return nil end   -- stopped: no replies, no invites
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
		ns.Print(format("%s wants a summon%s.", entry.name, fields.station and (fields.station == 0 and " to the start" or " to stop " .. fields.station) or ""))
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

--==========================================================================
--  ADDING BY HAND  (a name, a unit, the whole group, the unit menus)
--==========================================================================

local ADD_ERRORS = {
	self = "that is you.", invalid = "that is not a player name.",
	blacklisted = "is on the blacklist (Options, Customers).",
	clicker = "is one of your helpers, not a customer.",
}

-- Adds a customer by name. With a station it is your word (source manual);
-- without one the stop you serve is a guess that quest tracking may correct.
-- Returns entry, created - or nil and the reason.
function M.Add(name, station, quiet)
	local C = Customers()
	if not (C and C.Upsert) then return nil, "unavailable" end
	if type(name) ~= "string" or not ns.Readable(name) then return nil, "invalid" end
	name = ns.FullName(ns.Trim(name))
	if not name or name == "" then return nil, "invalid" end
	local entry, why
	if ns.IsMe(name) then why = "self"
	elseif M.IsClicker(name) then why = "clicker"
	else
		local fields, unit = {}, ns.UnitFor(name)
		station = tonumber(station)
		local existing = C.Get and C.Get(ns.NameKey(name))
		if station then fields.station = station
		elseif not existing then fields.station = ns.MyStation() end
		if unit then fields.faction, fields.class = ns.Faction(unit), ns.UnitClass(unit) end
		entry, why = C.Upsert(name, fields, station and "manual" or "whisper")
	end
	if type(entry) ~= "table" then
		if not quiet then
			local text = ADD_ERRORS[why]
			ns.Print(text and (why == "self" or why == "invalid") and text or format("%s %s", name, text or "could not be added."))
		end
		return nil, why
	end
	if not quiet then ns.Print(format("%s %s.", entry.name, why and "added" or "is on the list already")) end
	return entry, why
end

-- Adds the player behind a unit token (target, mouseover, raid7 ...).
function M.AddUnit(unit, station, quiet)
	local ok, isPlayer = pcall(UnitIsPlayer, unit)
	if not ok or ns.IsSecret(isPlayer) or not isPlayer then
		if not quiet then ns.Print("that is not a player.") end
		return nil, "invalid"
	end
	local name = ns.UnitFullName(unit)
	if not name then return nil, "invalid" end
	return M.Add(name, station, quiet)
end

-- Group members who are not customers, helpers or you: { name, unit, class }.
function M.GroupCandidates()
	local C, list = Customers(), {}
	for key, unit in pairs(ns.Roster()) do
		local name = ns.UnitFullName(unit)
		if name and not ns.IsMe(name) and not M.IsClicker(name) and not (C and C.Get and C.Get(key)) then
			list[#list + 1] = { name = name, unit = unit, class = ns.UnitClass(unit) }
		end
	end
	table.sort(list, function(a, b) return a.name < b.name end)
	return list
end

-- Adds every group member who is not on the list yet; returns how many.
function M.AddGroup()
	local n = 0
	for _, who in ipairs(M.GroupCandidates()) do
		if M.Add(who.name, nil, true) then n = n + 1 end
	end
	ns.Print(n == 0 and "nobody in the group to add." or format("%d customer%s added from the group.", n, n == 1 and "" or "s"))
	return n
end

-- "Bag Lady: add as customer" in the right-click menus of players (unit
-- frames, raid frames, chat names). Menu.ModifyMenu is the supported hook.
local UNIT_MENUS = {
	"MENU_UNIT_PLAYER", "MENU_UNIT_PARTY", "MENU_UNIT_RAID_PLAYER", "MENU_UNIT_RAID",
	"MENU_UNIT_FRIEND", "MENU_UNIT_ENEMY_PLAYER", "MENU_UNIT_TARGET", "MENU_UNIT_FOCUS",
}
local function ExtendUnitMenu(_, root, context)
	if not ns.Get("requests.unitMenu") or type(context) ~= "table" then return end
	local unit, name = context.unit, context.name
	if unit then
		local ok, isPlayer = pcall(UnitIsPlayer, unit)
		if not ok or ns.IsSecret(isPlayer) or not isPlayer then return end
		name = ns.UnitFullName(unit) or name
	end
	if type(name) ~= "string" or not ns.Readable(name) or name == "" or ns.IsMe(name) then return end
	root:CreateDivider()
	root:CreateButton("Bag Lady: add as customer", function() M.Add(name) end)
end
local hooked
function M.HookUnitMenus()
	if hooked or not (Menu and Menu.ModifyMenu) then return end
	hooked = true
	for _, tag in ipairs(UNIT_MENUS) do pcall(Menu.ModifyMenu, tag, ExtendUnitMenu) end
end
M.ExtendUnitMenu = ExtendUnitMenu
ns.On("PLAYER_LOGIN", M.HookUnitMenus)

--==========================================================================
--  THE GROUP AS CUSTOMERS
--  Everyone in the party or raid who does not run Bag Lady is a customer.
--  Bag Lady users (your warlocks and helpers) say "hi" on a prefix of their
--  own, apart from sync: it needs no trust and no settings.
--==========================================================================

local HI_PREFIX = "BagLadyHi"
local HI_WAIT = 6           -- seconds a new member gets to say hi before being listed
local hasAddon = {}         -- name key -> true: runs Bag Lady (this session)
local joined = {}           -- name key -> time first seen in the current group
local autoAdded = {}        -- name key -> true: listed (or skipped) once for this stay
local lastHi, sweepQueued = 0, false

function M.HasAddon(name)
	if not ns.Readable(name) or type(name) ~= "string" then return false end
	local key = ns.NameKey(ns.FullName(name) or name)
	if hasAddon[key] then return true end
	-- A sender may arrive as the first name alone.
	for k in pairs(hasAddon) do
		if k:sub(1, #key + 1) == key .. " " or key:sub(1, #k + 1) == k .. " " then return true end
	end
	return false
end

local function SayHi()
	if not IsInGroup() then return end
	local now = GetTime()
	if now - lastHi < 3 then return end
	lastHi = now
	local channel = IsInRaid() and "RAID" or "PARTY"
	local CTL = _G.ChatThrottleLib
	if CTL and CTL.SendAddonMessage then
		pcall(CTL.SendAddonMessage, CTL, "BULK", HI_PREFIX, "hi", channel)
	elseif C_ChatInfo and C_ChatInfo.SendAddonMessage then
		pcall(C_ChatInfo.SendAddonMessage, HI_PREFIX, "hi", channel)
	end
end

local function Sweep()
	sweepQueued = false
	if not ns.Running() or not ns.Get("requests.autoAddGroup") then return end
	local C, now, again = Customers(), GetTime(), false
	if not (C and C.Get) then return end
	for key, unit in pairs(ns.Roster()) do
		local since = joined[key]
		if since and not autoAdded[key] and unit ~= "player" then
			if now - since < HI_WAIT then
				again = true
			else
				autoAdded[key] = true
				local name = ns.UnitFullName(unit)
				if name and not M.HasAddon(name) and not C.Get(key) then
					local entry, created = M.Add(name, nil, true)
					if type(entry) == "table" and created then
						autoAdded[key] = "added"
						ns.Print(format("%s added from the group.", entry.name))
					end
				end
			end
		end
	end
	if again and not sweepQueued then
		sweepQueued = true
		C_Timer.After(2, Sweep)
	end
end

local function GroupChanged()
	local roster, now, fresh = ns.Roster(), GetTime(), false
	for key in pairs(joined) do
		if not roster[key] then joined[key], autoAdded[key] = nil, nil end
	end
	for key, unit in pairs(roster) do
		if unit ~= "player" and not joined[key] then joined[key], fresh = now, true end
	end
	if fresh then SayHi() end
	if fresh and not sweepQueued then
		sweepQueued = true
		C_Timer.After(HI_WAIT + 0.5, Sweep)
	end
end
ns.Listen("ROSTER_CHANGED", GroupChanged)

-- Lists the group now (the setting was just switched on, or on request).
function M.SweepGroup()
	for key in pairs(autoAdded) do if autoAdded[key] ~= "added" then autoAdded[key] = nil end end
	Sweep()
end

-- Every addon in the group talks on this event; other prefixes leave at once.
ns.On("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
	if ns.issecret(prefix) or prefix ~= HI_PREFIX then return end
	if not ns.Readable(sender) or type(sender) ~= "string" then return end
	local name = ns.FullName(sender) or sender
	if ns.IsMe(name) then return end
	local key = ns.NameKey(name)
	if hasAddon[key] then return end
	hasAddon[key] = true
	-- Listed before the hi arrived: take them off again, unless money moved.
	local C = Customers()
	local unit = ns.UnitFor(name)
	local rosterKey = unit and ns.NameKey(ns.UnitFullName(unit) or name) or key
	hasAddon[rosterKey] = true
	local entry = C and C.Get and C.Get(rosterKey)
	if entry and autoAdded[rosterKey] == "added" and (entry.paid or 0) == 0 and (entry.summons or 0) == 0 then
		C.Remove(rosterKey, "manual")
	end
end)
ns.On("PLAYER_LOGIN", function()
	if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then pcall(C_ChatInfo.RegisterAddonMessagePrefix, HI_PREFIX) end
end)

-- Switching the setting on (or starting the service) lists the group that is
-- already there.
local wasAuto
function M:Apply()
	local auto = ns.Get("requests.autoAddGroup") and ns.Running() and true or false
	if auto and wasAuto == false then M.SweepGroup() end
	wasAuto = auto
end
