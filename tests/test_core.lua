local ADDON, ns, T = ...
local S = WoW.state

local function LastSent() return WoW.sent[#WoW.sent] end

T.test("addon object, db and modules", function()
	T.ok(ns.BL and ns.db and ns.UI and ns.Data)
	T.ok(BagLadyDB, "saved variable created")
	T.eq(ns.COMM_PREFIX, "BagLady1")
	T.ok(ns.BL.SendCommMessage and ns.BL.Serialize and ns.BL.RegisterComm, "AceComm and AceSerializer mixed in")
	T.eq(ns.Version(), "0.4.0")
	T.eq(type(ns.db.global.customers), "table")
	T.eq(type(ns.db.global.blacklist), "table")
	T.eq(type(ns.db.global.history), "table")
	T.eq(ns.db.global.earnings.total, 0)
	T.ok(ns.db.char.session.started > 0)
	local m = ns.Module("Probe")
	T.eq(ns.modules.Probe, m)
	T.eq(ns.moduleList[#ns.moduleList], m)
	local applied = 0
	function m:Apply() applied = applied + 1 end
	ns.Apply()
	T.eq(applied, 1)
end)

T.test("Get / Set with validation", function()
	T.eq(ns.Get("scale"), 1)
	T.eq(ns.Get("requests.listen.WHISPER"), true)
	T.eq(ns.Get("ads.channels.GENERAL.interval"), 300)
	T.eq(ns.Get("no.such.path"), nil)
	T.ok(ns.Get("messages.ads.A.1"):find("Sleeping Bag"), "number segments")
	T.ok(ns.Set("scale", 5)); T.eq(ns.Get("scale"), 2)
	T.ok(ns.Set("scale", "0.75")); T.eq(ns.Get("scale"), 0.75)
	T.no(ns.Set("scale", "big")); T.eq(ns.Get("scale"), 0.75)
	T.no(ns.Set("service.priceMode", "FREE")); T.eq(ns.Get("service.priceMode"), "SUMMON")
	T.ok(ns.Set("service.priceSummon", 12345.4)); T.eq(ns.Get("service.priceSummon"), 12345)
	T.no(ns.Set("requests.keywords", "   ")); T.ok(ns.Get("requests.keywords") ~= "")
	T.ok(ns.Set("ads.channels.TRADE.interval", 5)); T.eq(ns.Get("ads.channels.TRADE.interval"), 30)
	T.no(ns.Set("ads.channels.TRADE.set", "C"))
	T.ok(ns.Set("ads.channels.TRADE.enabled", 1)); T.eq(ns.Get("ads.channels.TRADE.enabled"), true)
	T.ok(ns.Set("messages.reply", "  line one\nline two  ")); T.eq(ns.Get("messages.reply"), "line one line two")
	T.ok(ns.Set("messages.ads.B.3", "third")); T.eq(ns.db.profile.messages.ads.B[3], "third")
	T.ok(ns.Set("messages.blacklisted", "")); T.eq(ns.Get("messages.blacklisted"), "")
	T.ok(ns.Set("rows", 99)); T.eq(ns.Get("rows"), 25)
	local seen
	ns.Listen("SETTING_CHANGED", function(path, value) seen = path .. "=" .. tostring(value) end)
	ns.Set("compact", true)
	T.eq(seen, "compact=true")
end)

T.test("callback bus", function()
	local got = {}
	ns.Listen("TEST_EVENT", function(a, b) got[#got + 1] = a .. b end)
	ns.Listen("TEST_EVENT", function() error("listener broke") end)
	ns.Listen("TEST_EVENT", function(a) got[#got + 1] = a end)
	local before = #WoW.errors
	ns.Fire("TEST_EVENT", "x", "y")
	T.eq(got, { "xy", "x" })
	T.eq(#WoW.errors, before + 1)
	WoW.errors[#WoW.errors] = nil
	ns.Fire("NOBODY_LISTENS", 1)
end)

T.test("game events fan out through ns.On", function()
	local n = 0
	ns.On("TRADE_SHOW", function() n = n + 1 end)
	ns.On("TRADE_SHOW", function() n = n + 10 end)
	WoW.Fire("TRADE_SHOW")
	T.eq(n, 11)
end)

T.test("Format", function()
	T.eq(ns.Format("Hi {name}, {price} at {zone}!", { name = "Bob", price = "5g", zone = "Loch Modan" }), "Hi Bob, 5g at Loch Modan!")
	T.eq(ns.Format("{NAME} {Name} {unknown} {}", { name = "Bob" }), "Bob Bob {unknown} {}")
	T.eq(ns.Format("{n} of {n}", { n = 3 }), "3 of 3")
	T.eq(ns.Format("100% {a}", { a = "%1" }), "100% %1")
	T.eq(ns.Format(nil, {}), "")
	T.eq(ns.Format("plain"), "plain")
	T.eq(ns.Format("{flag}", { flag = false }), "false")
end)

T.test("FitsChat and Truncate", function()
	local ok, bytes, reason = ns.FitsChat("hello")
	T.eq(ok, true); T.eq(bytes, 5); T.eq(reason, nil)
	ok, bytes, reason = ns.FitsChat(string.rep("a", 255))
	T.eq(ok, true); T.eq(bytes, 255)
	ok, bytes, reason = ns.FitsChat(string.rep("a", 256))
	T.eq(ok, false); T.eq(bytes, 256); T.eq(reason, "long")
	ok, bytes, reason = ns.FitsChat("  ")
	T.eq(ok, false); T.eq(reason, "empty")
	ok, bytes, reason = ns.FitsChat("a\nb")
	T.eq(ok, false); T.eq(reason, "newline")
	T.eq((ns.FitsChat(nil)), false)
	-- bytes, not characters: 128 two-byte letters are 256 bytes
	T.eq((ns.FitsChat(string.rep("\195\184", 128))), false)
	T.eq(ns.Truncate("hello", 3), "hel")
	T.eq(ns.Truncate("hello", 10), "hello")
	T.eq(#ns.Truncate(string.rep("a", 300)), 255)
	-- never cuts a UTF-8 character in half
	T.eq(ns.Truncate("a\195\184b", 2), "a")
	T.eq(ns.Truncate("a\195\184b", 3), "a\195\184")
	T.eq(#ns.Truncate(string.rep("\195\184", 200)), 254)
end)

T.test("money", function()
	T.eq(ns.Money(0), "0g")
	T.eq(ns.Money(50000), "5g")
	T.eq(ns.Money(125075), "12g 50s 75c")
	T.eq(ns.Money(7500), "75s")
	T.eq(ns.Money(nil), "0g")
	T.eq(ns.Money(-5), "0g")
	T.ok(ns.MoneyColored(125000):find("12g") and ns.MoneyColored(125000):find("50s"))
	T.eq(ns.ParseMoney("5"), 50000)
	T.eq(ns.ParseMoney("12.5"), 125000)
	T.eq(ns.ParseMoney("12g 50s"), 125000)
	T.eq(ns.ParseMoney("12g50s75c"), 125075)
	T.eq(ns.ParseMoney("75 silver"), 7500)
	T.eq(ns.ParseMoney("3 Gold"), 30000)
	T.eq(ns.ParseMoney(""), nil)
	T.eq(ns.ParseMoney("lots"), nil)
	T.eq(ns.ParseMoney("5g please"), nil)
	T.eq(ns.ParseMoney("-3"), nil)
	T.eq(ns.ParseMoney(ns.Money(987654)), 987654)
end)

T.test("small helpers", function()
	T.eq(ns.Trim("  a b  "), "a b")
	T.eq(ns.Trim(nil), "")
	T.eq(ns.SplitList(" Bag, sleeping bag ,,123 ", true), { "bag", "sleeping bag", "123" })
	T.eq(ns.SplitList(""), {})
	T.eq(ns.FormatTime(5), "5s"); T.eq(ns.FormatTime(125), "2m"); T.eq(ns.FormatTime(7300), "2h")
	T.eq(ns.Now(), WoW.wall)
	T.eq(ns.Hash("secret:pytte soulreaper"), ns.Hash("secret:pytte soulreaper"))
	T.ok(ns.Hash("secret:pytte soulreaper") ~= ns.Hash("secret:bob builder"))
	T.eq(#ns.Hash(""), 8); T.eq(ns.Hash(""), "00001505")
end)

T.test("names", function()
	T.eq(ns.NameKey("Pytte Soulreaper"), "pytte soulreaper")
	T.eq(ns.NameKey("Pytte-Soulreaper"), "pytte soulreaper")
	T.eq(ns.NameKey("  Pytte   Soulreaper "), "pytte soulreaper")
	T.eq(ns.DisplayName("Pytte-Soulreaper"), "Pytte Soulreaper")
	T.eq(ns.FirstName("Pytte Soulreaper"), "Pytte")
	T.eq(ns.FirstName("Bob"), "Bob")
	T.eq(ns.UnitFullName("player"), "Pytte Soulreaper")
	T.eq(ns.UnitFullName("party3"), nil)
	T.eq(ns.PlayerName(), "Pytte Soulreaper")
	T.eq(ns.PlayerKey(), "pytte soulreaper")
	T.ok(ns.IsMe("Pytte-Soulreaper")); T.no(ns.IsMe("Bob Builder"))
	T.eq(ns.FullName("Bob-Builder"), "Bob Builder")
	T.eq(ns.FullName("Bob Builder-Realm"), "Bob Builder")
	T.eq(ns.FullName(""), nil)
	T.eq(ns.FullName(WoW.SECRET), nil)
	T.eq(ns.Faction(), "Alliance")
	T.eq(ns.Faction("party1"), nil)
end)

T.test("roster and UnitFor", function()
	S.inGroup = true
	S.units.party1 = { name = "Bob", surname = "Builder", class = "MAGE", faction = "Alliance" }
	S.units.party2 = { name = "Solo", class = "PRIEST", faction = "Alliance" }
	local fired = 0
	ns.Listen("ROSTER_CHANGED", function() fired = fired + 1 end)
	WoW.Fire("GROUP_ROSTER_UPDATE")
	T.eq(fired, 1)
	T.eq(ns.UnitFor("Bob Builder"), "party1")
	T.eq(ns.UnitFor("bob-builder"), "party1")
	T.eq(ns.UnitFor("Bob"), "party1")
	T.eq(ns.UnitFor("Solo"), "party2")
	T.eq(ns.UnitFor("Nobody"), nil)
	T.eq(ns.UnitFor(WoW.SECRET), nil)
	T.eq(ns.FullName("Bob"), "Bob Builder")
	T.eq(ns.UnitClass("party1"), "MAGE")
	T.eq(ns.ClassColor("MAGE"), RAID_CLASS_COLORS.MAGE)
	T.ok(ns.ClassColor(nil).r)
	T.eq(ns.GroupChannel(), "PARTY")
	S.inRaid = true
	T.eq(ns.GroupChannel(), "RAID")
	S.inRaid, S.inGroup, S.units.party1, S.units.party2 = false, false, nil, nil
	WoW.Fire("GROUP_ROSTER_UPDATE")
	T.eq(ns.UnitFor("Bob Builder"), nil)
	T.eq(ns.GroupChannel(), nil)
end)

T.test("secret values", function()
	T.ok(ns.IsSecret(WoW.SECRET)); T.no(ns.IsSecret("text")); T.no(ns.IsSecret(nil))
	T.ok(ns.Readable("a", 1, false)); T.no(ns.Readable("a", nil)); T.no(ns.Readable("a", WoW.SECRET))
	S.units.party1 = { name = "Bob", surname = "Builder" }
	S.unitQuests.party1 = { [79192] = true }
	T.eq(ns.UnitOnQuest("party1", 79192), true)
	T.eq(ns.UnitOnQuest("party1", 79974), false)
	S.unitQuests.party1 = WoW.SECRET
	T.eq(ns.UnitOnQuest("party1", 79192), nil)
	S.unitQuests.party1 = "error"
	T.eq(ns.UnitOnQuest("party1", 79192), nil)
	T.eq(ns.UnitOnQuest(nil, 79192), nil)
	S.units.party1, S.unitQuests.party1 = nil, nil
	T.eq(ns.Send(WoW.SECRET, "PARTY"), nil)
	T.eq(ns.Whisper("Bob", WoW.SECRET), nil)
end)

T.test("my station follows the zone or the setting", function()
	T.eq(ns.MyStation(), 2)   -- the stub starts in Stonetalon
	local seen
	ns.Listen("STATION_CHANGED", function(station, old) seen = { station, old } end)
	S.zone, S.mapID = "Loch Modan", 1432
	WoW.Fire("ZONE_CHANGED_NEW_AREA")
	T.eq(ns.MyStation(), 3); T.eq(seen, { 3, 2 }); T.eq(ns.db.char.station, 3)
	S.zone, S.mapID = "Orgrimmar", 1454
	WoW.Fire("ZONE_CHANGED_NEW_AREA")
	T.eq(ns.MyStation(), nil)
	ns.Set("service.station", 4)
	T.eq(ns.MyStation(), 4)
	ns.Set("service.station", 0)
	T.eq(ns.MyStation(), nil)
	S.zone, S.mapID = "Westfall", 1436
	WoW.Fire("ZONE_CHANGED_NEW_AREA")
	T.eq(ns.MyStation(), 0)   -- Westfall is the Alliance start
	S.units.player.faction = "Horde"
	S.zone, S.mapID = "The Barrens", 1413
	ns.UpdateStation()
	T.eq(ns.MyStation(), 0)   -- and the Barrens the Horde one
	local t = ns.Tokens()
	T.eq(t.station, "Barrens"); T.eq(t.zone, "The Barrens"); T.eq(t.next, "Westfall")
	S.zone, S.mapID = "Westfall", 1436
	S.units.player.faction = "Horde"
	ns.UpdateStation()
	T.eq(ns.MyStation(), 1)
	S.units.player.faction = "Alliance"
	S.zone, S.mapID = "Stonetalon Mountains", 1442
	ns.UpdateStation()
end)

T.test("channel ids", function()
	T.eq((ns.ChannelId("General")), 1)
	T.eq((ns.ChannelId("general")), 1)
	T.eq((ns.ChannelId("Trade")), 2)
	T.eq((ns.ChannelId(2)), 2)
	T.eq((ns.ChannelId("2")), 2)
	T.eq(ns.ChannelId("LookingForGroup"), nil)
	T.eq(ns.ChannelId(""), nil)
	T.eq(ns.ChannelId(0), nil)
	T.eq(ns.ChannelId("Gen"), nil)
end)

T.test("Send: group and whisper go out, public lines wait for a click", function()
	WoW.Advance(5)   -- lets the throttle queue drain (the group "hi" of earlier tests)
	wipe(WoW.sent)
	T.eq(ns.Send("hi", "GROUP"), nil)
	S.inGroup = true
	T.eq(ns.Send("hi all", "GROUP"), "sent")
	WoW.Advance(1)
	T.eq(LastSent(), { msg = "hi all", chatType = "PARTY" })
	T.eq(ns.Whisper("Bob-Builder", "5g |please|"), "sent")
	WoW.Advance(1)
	T.eq(LastSent(), { msg = "5g ||please||", chatType = "WHISPER", target = "Bob Builder" })
	T.eq(ns.Whisper("Bob", ""), nil)
	T.eq(select(2, ns.Whisper("Pytte Soulreaper", "to myself")), "self")
	T.eq(select(2, ns.Send("  \n ", "PARTY")), "empty")
	local n = #WoW.sent

	local counts = {}
	ns.Listen("PENDING_CHANGED", function(c) counts[#counts + 1] = c end)
	T.ok(ns.NeedsClick("CHANNEL")); T.ok(ns.NeedsClick("SAY")); T.ok(ns.NeedsClick("YELL"))
	T.no(ns.NeedsClick("PARTY")); T.no(ns.NeedsClick("WHISPER")); T.no(ns.NeedsClick("GUILD"))
	T.eq(ns.Send("ad one", "CHANNEL", "General"), "queued")
	T.eq(ns.Send("ad two", "SAY"), "queued")
	T.eq(ns.Send("ad three", "CHANNEL", "Trade"), "queued")
	WoW.Advance(2)
	T.eq(#WoW.sent, n, "nothing public leaves without a click")
	T.eq(ns.PendingCount(), 3)
	T.eq(ns.FlushPending(1), 1)
	T.eq(LastSent(), { msg = "ad one", chatType = "CHANNEL", target = 1 })
	T.eq(ns.PendingCount(), 2)
	T.eq(ns.FlushPending(), 2)
	T.eq(WoW.sent[#WoW.sent - 1], { msg = "ad two", chatType = "SAY" })
	T.eq(LastSent(), { msg = "ad three", chatType = "CHANNEL", target = 2 })
	T.eq(ns.PendingCount(), 0)
	T.eq(counts, { 1, 2, 3, 2, 0 })
	T.eq(ns.FlushPending(), 0)

	-- from a click handler: straight out
	T.eq(ns.Send("clicked", "CHANNEL", "General", true), "sent")
	T.eq(LastSent(), { msg = "clicked", chatType = "CHANNEL", target = 1 })
	T.eq(select(2, ns.Send("x", "CHANNEL", "NotJoined", true)), "nochannel")
	T.eq(select(2, ns.Send("x", "CHANNEL")), "notarget")

	-- inside an instance Say needs no click
	S.inInstance = true
	T.no(ns.NeedsClick("SAY"))
	T.eq(ns.Send("in here", "SAY"), "sent")
	S.inInstance = false

	-- long lines are cut to the chat limit
	T.eq(ns.Send(string.rep("x", 400), "PARTY"), "sent")
	WoW.Advance(1)
	T.eq(#LastSent().msg, 255)
	-- doubled pipes are never cut in half
	T.eq(ns.Send(string.rep("x", 254) .. "|tail", "PARTY"), "sent")
	WoW.Advance(1)
	T.eq(LastSent().msg, string.rep("x", 254))
	S.inGroup = false
end)

T.test("Send: queued lines expire and can be cleared", function()
	ns.Send("old ad", "CHANNEL", "General")
	WoW.Advance(400, 50)
	local n = #WoW.sent
	T.eq(ns.FlushPending(), 0)
	T.eq(#WoW.sent, n)
	T.eq(ns.PendingCount(), 0)
	ns.Send("a", "YELL"); ns.Send("b", "YELL")
	ns.ClearPending()
	T.eq(ns.PendingCount(), 0)
	-- a channel left before the click: the line is dropped, not sent elsewhere
	ns.Send("gone", "CHANNEL", "Trade")
	S.channels[2] = nil
	T.eq(ns.FlushPending(), 0)
	T.eq(#WoW.sent, n)
	S.channels[2] = { 2, "Trade - City" }
end)

T.test("Tokens and Message", function()
	local t = ns.Tokens()
	T.eq(t.me, "Pytte"); T.eq(t.station, 2); T.eq(t.zone, "Stonetalon Mountains")
	T.eq(t.next, "Loch Modan"); T.eq(t.keyword, "bag"); T.eq(t.queue, 0)
	T.ok(t.object:find("Pocket Litter")); T.eq(t.price, ns.Money(ns.Get("service.priceSummon")))
	T.eq(t.name, "")
	local entry = { key = "bob builder", name = "Bob Builder", station = 3, faction = "Alliance", paid = 50000, owed = 25000 }
	t = ns.Tokens(entry, { extra = "yes", price = "free" })
	T.eq(t.name, "Bob"); T.eq(t.fullname, "Bob Builder"); T.eq(t.step, 3); T.eq(t.stepzone, "Loch Modan")
	T.eq(t.paid, "5g"); T.eq(t.owed, "2g 50s"); T.eq(t.extra, "yes"); T.eq(t.price, "free")
	ns.Set("service.priceMode", "TIP")
	T.eq(ns.Tokens().price, "tips")
	ns.Set("service.priceMode", "SUMMON")
	ns.Set("service.station", 4)
	T.eq(ns.Tokens().next, "none, you're done")
	ns.Set("service.station", 0)
	ns.Set("messages.thanks", "Thanks {name}, got {paid}!")
	T.eq(ns.Message("thanks", entry), "Thanks Bob, got 5g!")
	T.eq(ns.Message("blacklisted", entry), "")
	T.eq(ns.Message("nosuchmessage", entry), "")
	-- other modules' answers are used when they exist
	local C, P = ns.Module("Customers"), ns.Module("Payments")
	function C.Count() return 7 end
	function C.Position() return 2 end
	function P.Owed() return 10000 end
	t = ns.Tokens(entry)
	T.eq(t.queue, 7); T.eq(t.pos, 2); T.eq(t.owed, "1g")
end)

T.test("slash commands survive missing modules", function()
	local before = #WoW.printed
	for _, input in ipairs({ "", "options", "ads", "sync", "add Bob Builder 3", "remove Bob", "invite", "help", "nonsense" }) do
		ns.BL:SlashCmd(input)
	end
	T.ok(#WoW.printed > before)
	ns.BL:SlashCmd("station 3"); T.eq(ns.Get("service.station"), 3); T.eq(ns.MyStation(), 3)
	ns.BL:SlashCmd("station start"); T.eq(ns.Get("service.station"), -1); T.eq(ns.MyStation(), 0)
	ns.BL:SlashCmd("station auto"); T.eq(ns.Get("service.station"), 0)
	T.eq({ ns.NameAndStop("Bob Builder 3") }, { "Bob Builder", 3 })
	T.eq({ ns.NameAndStop("Bob Builder Start") }, { "Bob Builder", 0 })
	T.eq({ ns.NameAndStop("Upstart") }, { "Upstart" })
	T.eq({ ns.NameAndStop("") }, { "" })
	ns.BL:SlashCmd("lock"); T.eq(ns.Get("locked"), true)
	ns.BL:SlashCmd("unlock"); T.eq(ns.Get("locked"), false)
	ns.db.profile.pos = { "CENTER", "CENTER", 1, 2 }
	ns.BL:SlashCmd("resetpos"); T.eq(ns.db.profile.pos, nil)
end)

T.test("slash commands reach the modules", function()
	local calls = {}
	local function Spy(module, fn, result)
		local m = ns.modules[module] or ns.Module(module)
		m[fn] = function(...) calls[#calls + 1] = { module .. "." .. fn, ... }; return result end
	end
	Spy("MainWindow", "Toggle"); Spy("Options", "Toggle"); Spy("Ads", "SendDue", 1); Spy("Sync", "SyncNow")
	Spy("Customers", "Upsert", { name = "Bob Builder" }); Spy("Customers", "Remove"); Spy("Requests", "InviteAll")
	ns.BL:SlashCmd("")
	ns.BL:SlashCmd("options Sync")
	ns.BL:SlashCmd("ads")
	ns.BL:SlashCmd("sync")
	ns.BL:SlashCmd("add Bob Builder 3")
	ns.BL:SlashCmd("add Solo")
	ns.BL:SlashCmd("remove Bob-Builder")
	ns.BL:SlashCmd("invite")
	T.eq(calls, {
		{ "MainWindow.Toggle" }, { "Options.Toggle", "Sync" }, { "Ads.SendDue" }, { "Sync.SyncNow" },
		{ "Customers.Upsert", "Bob Builder", { station = 3 }, "manual" },
		{ "Customers.Upsert", "Solo", { station = ns.MyStation() }, "whisper" },
		{ "Customers.Remove", "bob builder" }, { "Requests.InviteAll" },
	})
end)

T.test("profiles: switching fires PROFILE_CHANGED and keeps global data", function()
	local fired = 0
	ns.Listen("PROFILE_CHANGED", function() fired = fired + 1 end)
	ns.db.global.customers.bob = { name = "Bob" }
	ns.Set("scale", 1.5)
	ns.BL:SlashCmd("profile Second")
	T.eq(fired, 1)
	T.eq(ns.db:GetCurrentProfile(), "Second")
	T.eq(ns.Get("scale"), 1)
	T.eq(ns.db.global.customers.bob.name, "Bob")
	ns.db.global.customers.bob = nil
end)

T.test("Seal: a keyed fingerprint", function()
	local a = ns.Seal("hunter2", "lock two:1700000000")
	T.eq(#a, 16); T.ok(a:find("^%x+$"))
	T.eq(a, ns.Seal("hunter2", "lock two:1700000000"))
	T.ok(a ~= ns.Seal("hunter3", "lock two:1700000000"))
	T.ok(a ~= ns.Seal("hunter2", "lock two:1700000001"))
	T.ok(a ~= ns.Seal("hunter2", "lock twp:1700000000"))
	T.ok(ns.Seal("ab", "c") ~= ns.Seal("a", "bc"), "the secret and the text don't run into each other")
	T.eq(#ns.Seal(nil, nil), 16)
end)

T.test("service.lowShards: default and range", function()
	T.eq(ns.defaults.profile.service.lowShards, 3)
	T.ok(ns.Set("service.lowShards", 7)); T.eq(ns.Get("service.lowShards"), 7)
	ns.Set("service.lowShards", 99); T.eq(ns.Get("service.lowShards"), 10)
	ns.Set("service.lowShards", -4); T.eq(ns.Get("service.lowShards"), 0)
	ns.Set("service.lowShards", 2.6); T.eq(ns.Get("service.lowShards"), 3)
	T.no(ns.Set("service.lowShards", "many")); T.eq(ns.Get("service.lowShards"), 3)
end)
