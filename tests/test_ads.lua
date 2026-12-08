local ADDON, ns, T = ...
local S = WoW.state
local A = ns.modules.Ads
local dir = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$")
local C = loadstring(WoW.ReadFile(dir .. "/customers_stub.lua"), "@customers_stub.lua")(ns)

local inGuild = false
function IsInGuild() return inGuild end

local KEYS = { "GENERAL", "TRADE", "LFG", "CUSTOM", "SAY", "YELL", "GUILD" }

local function Reset()
	for _, key in ipairs(KEYS) do
		ns.Set("ads.channels." .. key .. ".enabled", false)
		ns.Set("ads.channels." .. key .. ".interval", 300)
		ns.Set("ads.channels." .. key .. ".set", "A")
	end
	ns.Set("ads.channels.CUSTOM.name", "")
	ns.Set("ads.enabled", true)
	ns.Set("ads.sound", false)
	for i = 1, 3 do
		ns.Set("messages.ads.A." .. i, i == 1 and "ad one {price} {zone} {station} {queue}" or "")
		ns.Set("messages.ads.B." .. i, i == 1 and "set b" or "")
	end
	S.channels = { { 1, "General - Stonetalon Mountains" }, { 2, "Trade - City" } }
	S.inInstance, inGuild = false, false
	wipe(ns.db.char.adLast); wipe(ns.db.char.adVariant)
	A.Reset()
	WoW.sent, WoW.printed = {}, {}
end

T.test("channel list", function()
	local keys = {}
	for i, ch in ipairs(A.Channels()) do keys[i] = ch.key end
	T.eq(keys, KEYS)
	local list = A.Channels()
	T.eq(list[1], { key = "GENERAL", label = "General", chatType = "CHANNEL", named = true })
	T.eq(list[5].chatType, "SAY")
	T.no(list[7].named)
end)

T.test("Due and NextIn follow the interval", function()
	Reset()
	T.eq(A.Due(), 0)
	T.eq(A.NextIn(), nil, "nothing enabled")
	ns.Set("ads.channels.GENERAL.enabled", true)
	T.eq(A.Due(), 1)
	T.eq(A.NextIn(), 0)
	T.eq(A.SendDue(), 1)
	T.eq(A.Due(), 0)
	T.eq(A.NextIn(), 300)
	T.eq(A.SendDue(), 0, "not due: nothing is sent")
	T.eq(#WoW.sent, 1)
	WoW.Advance(100, 10)
	T.near(A.NextIn(), 200, 1)
	WoW.Advance(201, 10)
	T.eq(A.Due(), 1)
	ns.Set("ads.enabled", false)
	T.eq(A.Due(), 0)
	T.eq(A.NextIn(), nil)
end)

T.test("tokens are expanded and the line goes to the channel", function()
	Reset()
	ns.Set("service.station", 2)
	ns.Set("service.priceSummon", 50000)
	C.entries = {}
	C.Upsert("Bob Builder", {}, "whisper")
	ns.Set("ads.channels.GENERAL.enabled", true)
	local text, ok, bytes = A.Preview("GENERAL")
	T.eq(text, "ad one 5g Stonetalon Mountains 2 1")
	T.ok(ok)
	T.eq(bytes, #text)
	T.eq(A.SendDue(), 1)
	T.eq(WoW.sent[1], { msg = text, chatType = "CHANNEL", target = 1 })
	T.ok(ns.db.char.adLast.GENERAL)
	T.eq(ns.db.char.adVariant.GENERAL, 1)
	T.eq({ A.Preview("NOPE") }, { "", false, 0 })
	T.eq((A.Preview("GENERAL", 2)), "", "an empty slot")
	C.entries = {}
end)

T.test("one message per due channel per click, limit honoured", function()
	Reset()
	ns.Set("ads.channels.GENERAL.enabled", true)
	ns.Set("ads.channels.TRADE.enabled", true)
	ns.Set("ads.channels.SAY.enabled", true)
	T.eq(A.Due(), 3)
	T.eq(A.SendDue(1), 1)
	T.eq(#WoW.sent, 1)
	T.eq(A.Due(), 2)
	T.eq(A.SendDue(), 2)
	T.eq(#WoW.sent, 3)
	T.eq(WoW.sent[2].target, 2)
	T.eq(WoW.sent[3].chatType, "SAY")
	T.eq(A.SendDue(), 0)
	T.eq(#WoW.sent, 3, "each channel got exactly one line")
	T.eq(ns.PendingCount(), 0, "sent from the click, not queued")
end)

T.test("channels you haven't joined, empty sets and the guild", function()
	Reset()
	ns.Set("ads.channels.LFG.enabled", true)
	T.eq(A.Due(), 0, "LookingForGroup is not joined")
	T.eq(A.SendDue(), 0)
	S.channels[3] = { 3, "LookingForGroup" }
	T.eq(A.Due(), 1)
	ns.Set("ads.channels.CUSTOM.enabled", true)
	T.eq(A.Due(), 1, "custom channel without a name")
	ns.Set("ads.channels.CUSTOM.name", "bagtaxi")
	T.eq(A.Due(), 1)
	S.channels[4] = { 4, "bagtaxi" }
	T.eq(A.Due(), 2)
	ns.Set("ads.channels.GUILD.enabled", true)
	T.eq(A.Due(), 2, "not in a guild")
	inGuild = true
	T.eq(A.Due(), 3)
	ns.Set("messages.ads.A.1", "")
	T.eq(A.Due(), 0, "no message to send")
	T.eq(A.NextIn(), nil)
end)

T.test("variants rotate without repeating", function()
	Reset()
	ns.Set("messages.ads.A.1", "one")
	ns.Set("messages.ads.A.2", "two")
	ns.Set("messages.ads.A.3", "three")
	ns.Set("ads.channels.GENERAL.enabled", true)
	local seen, last = {}, nil
	for _ = 1, 40 do
		local preview = A.Preview("GENERAL")
		T.eq(A.Preview("GENERAL"), preview, "the preview is stable until it is sent")
		T.eq(A.SendDue(), 1)
		local msg = WoW.sent[#WoW.sent].msg
		T.eq(msg, preview, "what was previewed is what is sent")
		T.ok(msg ~= last, "never the same twice in a row")
		seen[msg], last = true, msg
		A.Reset("GENERAL")
	end
	T.ok(seen.one and seen.two and seen.three)
	ns.Set("messages.ads.A.2", "")
	ns.Set("messages.ads.A.3", "")
	A.Reset("GENERAL"); A.SendDue(); A.Reset("GENERAL"); A.SendDue()
	T.eq(WoW.sent[#WoW.sent].msg, "one", "a single variant repeats")
	ns.Set("ads.channels.GENERAL.set", "B")
	A.Reset("GENERAL"); A.SendDue()
	T.eq(WoW.sent[#WoW.sent].msg, "set b")
end)

T.test("over 255 bytes: never sent cut off - skipped with one warning", function()
	Reset()
	ns.Set("messages.ads.A.1", string.rep("x", 300))
	ns.Set("ads.channels.GENERAL.enabled", true)
	local text, ok, bytes = A.Preview("GENERAL")
	T.no(ok)
	T.eq(bytes, 300)
	local function Warned()
		local n = 0
		for _, line in ipairs(WoW.printed) do
			if line:find("300 bytes", 1, true) and line:find("General ad (set A, variant 1)", 1, true) then n = n + 1 end
		end
		return n
	end
	T.eq(A.SendDue(), 0)
	T.eq(#WoW.sent, 0, "nothing goes out truncated")
	T.eq(Warned(), 1)
	T.eq(A.Due(), 0, "the channel waits out its interval instead of staying due")
	A.Reset(); A.SendDue()
	T.eq(Warned(), 1, "warned once per message")
	T.eq(#WoW.sent, 0)

	-- another variant of the set that fits is sent instead
	ns.Set("messages.ads.A.2", "short one")
	for _ = 1, 6 do
		A.Reset()
		T.eq(A.SendDue(), 1)
		T.eq(WoW.sent[#WoW.sent].msg, "short one")
	end
	T.eq(Warned(), 1)

	-- a "|" is sent doubled, and that counts
	ns.Set("messages.ads.A.1", "")
	ns.Set("messages.ads.A.2", string.rep("y", 250) .. "||||")
	local _, fits, len = A.Preview("GENERAL", 2)
	T.no(fits); T.eq(len, 258)
	A.Reset()
	local before = #WoW.sent
	T.eq(A.SendDue(), 0)
	T.eq(#WoW.sent, before)

	-- other channels are still served in the same click
	ns.Set("ads.channels.TRADE.enabled", true)
	ns.Set("ads.channels.TRADE.set", "B")
	A.Reset()
	T.eq(A.SendDue(), 1)
	T.eq(WoW.sent[#WoW.sent].msg, "set b")
end)

T.test("the ticker announces due messages but never sends", function()
	Reset()
	local counts = {}
	ns.Listen("ADS_DUE", function(n) counts[#counts + 1] = n end)
	ns.Set("ads.channels.GENERAL.enabled", true)
	ns.Set("ads.channels.GENERAL.interval", 60)
	ns.Set("ads.channels.SAY.enabled", true)
	ns.Set("ads.channels.SAY.interval", 120)
	T.eq(counts[#counts], 2)
	A.SendDue()
	T.eq(counts[#counts], 0)
	local sent = #WoW.sent
	WoW.lastSound = nil
	ns.Set("ads.sound", true)
	WoW.Advance(61, 1)
	T.eq(counts[#counts], 1)
	T.eq(WoW.lastSound, SOUNDKIT.MAP_PING)
	WoW.Advance(600, 5)
	T.eq(counts[#counts], 2)
	T.eq(#WoW.sent, sent, "timers send nothing")
	T.eq(ns.PendingCount(), 0)
	local n = #counts
	WoW.Advance(30, 1)
	T.eq(#counts, n, "only fired when the count changes")
end)

T.test("Reset makes channels due", function()
	Reset()
	ns.Set("ads.channels.GENERAL.enabled", true)
	ns.Set("ads.channels.TRADE.enabled", true)
	A.SendDue()
	T.eq(A.Due(), 0)
	A.Reset("TRADE")
	T.eq(A.Due(), 1)
	T.eq(A.WaitFor("TRADE"), 0)
	T.ok(A.WaitFor("GENERAL") > 0)
	A.Reset()
	T.eq(A.Due(), 2)
end)
