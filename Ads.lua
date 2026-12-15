-- Bag Lady - advertising: a message per channel on its own interval. Timers
-- only say when a message is due; every line is sent by the operator's click
-- (the Advertise button or /bl ads), one per due channel. A message that
-- doesn't fit a chat line is never sent cut off: it is skipped.
local ADDON, ns = ...
local M = ns.Module("Ads")
local format, max, random = string.format, math.max, math.random

local CHANNELS = {
	{ key = "GENERAL", label = "General", chatType = "CHANNEL", named = true },
	{ key = "TRADE", label = "Trade", chatType = "CHANNEL", named = true },
	{ key = "LFG", label = "LookingForGroup", chatType = "CHANNEL", named = true },
	{ key = "CUSTOM", label = "Custom channel", chatType = "CHANNEL", named = true },
	{ key = "SAY", label = "Say", chatType = "SAY" },
	{ key = "YELL", label = "Yell", chatType = "YELL" },
	{ key = "GUILD", label = "Guild", chatType = "GUILD" },
}
local BY_KEY = {}
for _, ch in ipairs(CHANNELS) do BY_KEY[ch.key] = ch end

local upcoming = {}           -- channel key -> { set, index }: the variant picked for the next send
local warned = {}             -- channel, variant and text -> true: "too long" was printed for it
local lastDue = 0             -- the count ADS_DUE was fired with last
local ticker

-- The channels ads can go to, in display order.
function M.Channels()
	local list = {}
	for i, ch in ipairs(CHANNELS) do
		list[i] = { key = ch.key, label = ch.label, chatType = ch.chatType, named = ch.named }
	end
	return list
end

local function Config(key)
	local cfg = ns.Get("ads.channels." .. key)
	return type(cfg) == "table" and cfg or nil
end

-- Indexes of the slots of a variant set that hold a message.
local function Variants(set)
	local texts, list = ns.Get("messages.ads." .. tostring(set)), {}
	if type(texts) ~= "table" then return list end
	for i = 1, #texts do
		if type(texts[i]) == "string" and ns.Trim(texts[i]) ~= "" then list[#list + 1] = i end
	end
	return list
end

-- Whether a variant set holds a message. Wait asks it for every channel each
-- second, so it builds no list.
local function HasVariant(set)
	local texts = ns.Get("messages.ads." .. tostring(set))
	if type(texts) ~= "table" then return false end
	for i = 1, #texts do
		if type(texts[i]) == "string" and texts[i]:find("%S") then return true end
	end
	return false
end

-- The variant a channel sends next: random, but not the one it sent last
-- when there is a choice. Stays the same until it was sent, so the preview
-- shows what the click will send.
local function NextVariant(key, cfg)
	local set = cfg.set or "A"
	local list = Variants(set)
	if #list == 0 then return nil end
	local last = ns.db.char.adVariant[key]
	local pick = upcoming[key]
	if pick and pick.set == set then
		for _, i in ipairs(list) do
			if i == pick.index and (i ~= last or #list == 1) then return i, set end
		end
	end
	local choice = {}
	for _, i in ipairs(list) do
		if i ~= last or #list == 1 then choice[#choice + 1] = i end
	end
	local index = choice[random(#choice)]
	upcoming[key] = { set = set, index = index }
	return index, set
end

-- Where a channel's line goes: the channel name for numbered channels.
-- Second value: false when it can't be sent to right now.
local function Target(ch, cfg)
	if ch.named then
		local name = ns.Trim(cfg.name)
		if name == "" or not ns.ChannelId(name) then return nil, false end
		return name, true
	end
	if ch.chatType == "GUILD" and not (IsInGuild and IsInGuild()) then return nil, false end
	return nil, true
end

-- Seconds until a channel's next message (0 = due); nil when it is off,
-- not joined or has no message.
local function Wait(ch)
	if not ns.Get("ads.enabled") then return nil end
	local cfg = Config(ch.key)
	if not cfg or not cfg.enabled then return nil end
	if not HasVariant(cfg.set or "A") then return nil end
	local _, reachable = Target(ch, cfg)
	if not reachable then return nil end
	local last = ns.db.char.adLast[ch.key]
	if not last then return 0 end
	return max(0, (cfg.interval or 300) - (ns.Now() - last))
end

-- How many channels have a message due (none while the service is stopped).
function M.Due()
	if not ns.Running() then return 0 end
	local n = 0
	for _, ch in ipairs(CHANNELS) do
		if Wait(ch) == 0 then n = n + 1 end
	end
	return n
end

-- Seconds until the next channel is due: 0 when one is, nil when none is on.
function M.NextIn()
	if not ns.Running() then return nil end
	local best
	for _, ch in ipairs(CHANNELS) do
		local wait = Wait(ch)
		if wait and (not best or wait < best) then best = wait end
	end
	return best
end

-- Seconds until one channel is due (0 = due, nil = off or unreachable).
function M.WaitFor(channelKey)
	local ch = BY_KEY[channelKey]
	return ch and Wait(ch) or nil
end

-- The expanded message a channel would send next (or a given variant slot):
-- text, whether it fits a chat line, its length in bytes as it is sent (a
-- "|" travels doubled).
function M.Preview(channelKey, variant)
	local ch = BY_KEY[channelKey]
	local cfg = ch and Config(channelKey)
	if not cfg then return "", false, 0 end
	local set = cfg.set or "A"
	local index = variant or NextVariant(channelKey, cfg)
	local template = index and ns.Get("messages.ads." .. set .. "." .. index)
	if type(template) ~= "string" or ns.Trim(template) == "" then return "", false, 0 end
	local text = ns.Format(template, ns.Tokens())
	local ok, bytes = ns.FitsChat(text)
	local _, pipes = text:gsub("|", "")
	bytes = bytes + pipes
	return text, ok and bytes <= ns.CHAT_LIMIT, bytes
end

-- Fires ADS_DUE when the number of due channels changed.
local function Check()
	local count = M.Due()
	if count == lastDue then return end
	local more = count > lastDue
	lastDue = count
	ns.Fire("ADS_DUE", count)
	if more and ns.Get("ads.sound") then ns.Alert("due") end
end

-- Says once per message that it is too long to be sent.
local function WarnLong(ch, set, index, text, bytes)
	local id = ch.key .. set .. index .. text
	if warned[id] then return end
	warned[id] = true
	ns.Print(format("the %s ad (set %s, variant %d) is %d bytes long - a chat line holds %d. It is skipped; shorten it in the options.",
		ch.label, set, index, bytes, ns.CHAT_LIMIT))
end

-- Sends one message for each due channel (at most limit). Chat channels,
-- Say and Yell need a click or key press, so call this only from one.
-- A variant that is too long is skipped for another one of its set; when
-- none fits the channel waits out its interval. Returns the number sent.
function M.SendDue(limit)
	if not ns.Running() then return 0 end
	local sent = 0
	for _, ch in ipairs(CHANNELS) do
		if limit and sent >= limit then break end
		if Wait(ch) == 0 then
			local cfg = Config(ch.key)
			local first, set = NextVariant(ch.key, cfg)
			local order = { first }
			for _, i in ipairs(Variants(set)) do
				if i ~= first then order[#order + 1] = i end
			end
			local done = false
			for _, index in ipairs(order) do
				local text, ok, bytes = M.Preview(ch.key, index)
				if ok then
					local result, reason = ns.Send(text, ch.chatType, (Target(ch, cfg)), true)
					if result then
						ns.db.char.adVariant[ch.key] = index
						sent, done = sent + 1, true
					else
						ns.Print(format("the %s ad was not sent (%s).", ch.label, tostring(reason)))
					end
					break
				elseif bytes > ns.CHAT_LIMIT then
					WarnLong(ch, set, index, text, bytes)
					done = true
				end
			end
			if done then
				ns.db.char.adLast[ch.key] = ns.Now()
				upcoming[ch.key] = nil
			end
		end
	end
	Check()
	return sent
end

-- Makes a channel due now (nil: all of them).
function M.Reset(channelKey)
	if channelKey then
		ns.db.char.adLast[channelKey] = nil
	else
		wipe(ns.db.char.adLast)
	end
	Check()
end

function M:Enable()
	if not ticker then ticker = C_Timer.NewTicker(1, Check) end
end

function M:Apply()
	Check()
end
