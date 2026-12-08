local ADDON, ns, T = ...
local S = WoW.state
local P = ns.modules.Payments
local dir = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$")
local C = loadstring(WoW.ReadFile(dir .. "/customers_stub.lua"), "@customers_stub.lua")(ns)

local theirs, mine = 0, 0
function GetTargetTradeMoney() return theirs end
function GetPlayerTradeMoney() return mine end
ERR_TRADE_CANCELLED = "Trade cancelled."

local function Reset()
	C.entries, C.calls = {}, {}
	WoW.sent, WoW.printed = {}, {}
	theirs, mine = 0, 0
	S.units.NPC = nil
	ns.Set("service.priceMode", "SUMMON")
	ns.Set("service.priceSummon", 50000)
	ns.Set("service.priceChain", 150000)
	ns.Set("service.unpaidWarning", true)
	P.ResetSession()
	local e = ns.db.global.earnings
	e.total, e.payments, e.summons, e.customers = 0, 0, 0, 0
end

local function OpenTrade(name, surname)
	S.units.NPC = { name = name, surname = surname, class = "MAGE", faction = "Alliance", level = 20 }
	WoW.Fire("TRADE_SHOW")
end

local function Complete()
	WoW.Fire("TRADE_ACCEPT_UPDATE", 1, 1)
	WoW.Fire("TRADE_CLOSED")
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
end

local function Whispers()
	WoW.Advance(1)
	local list = {}
	for _, m in ipairs(WoW.sent) do if m.chatType == "WHISPER" then list[#list + 1] = m end end
	return list
end

T.test("price modes", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	T.eq(P.PriceFor(entry), 50000)
	T.eq(P.PriceFor(nil), 50000)
	ns.Set("service.priceMode", "CHAIN")
	T.eq(P.PriceFor(entry), 150000)
	C.AddCharge(entry.key, 150000)
	T.eq(P.PriceFor(entry), 0, "the chain is charged once")
	ns.Set("service.priceMode", "TIP")
	T.eq(P.PriceFor(entry), 0)
	T.eq(P.PriceFor(nil), 0)
end)

T.test("a delivery charges the price taken before the charge", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	C.MarkDelivered(entry.key, 1)
	T.eq(entry.charged, 50000)
	T.eq(entry.owed, 50000)
	T.eq(P.Owed(entry.key), 50000)
	T.eq(P.Owed("nobody"), nil)
	T.eq(ns.Tokens({ key = "sample", name = "Sam Sample", owed = 25000 }).owed, "2g 50s", "previews use the entry given")
	C.MarkDelivered(entry.key, 2)
	T.eq(entry.charged, 100000)
	T.eq(P.Session().summons, 2)
	T.eq(P.Lifetime().summons, 2)

	ns.Set("service.priceMode", "CHAIN")
	local ann = C.Upsert("Ann Archer", {}, "whisper")
	C.MarkDelivered(ann.key, 1)
	C.MarkDelivered(ann.key, 2)
	T.eq(ann.charged, 150000, "the chain price once")

	ns.Set("service.priceMode", "TIP")
	local tim = C.Upsert("Tim Tipper", {}, "whisper")
	C.MarkDelivered(tim.key, 1)
	T.eq(tim.charged, 0)
	T.eq(P.Session().summons, 5)
end)

T.test("new customers are counted, synced ones are not", function()
	Reset()
	C.Upsert("Bob Builder", {}, "whisper")
	C.Upsert("Bob Builder", {}, "whisper")
	C.Upsert("Ann Archer", {}, "manual")
	C.Upsert("From Sync", {}, "whisper", "sync")
	T.eq(P.Session().customers, 2)
	T.eq(P.Lifetime().customers, 2)
end)

T.test("IsUnpaid follows the setting", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	T.no(P.IsUnpaid(entry))
	C.AddCharge(entry.key, 100)
	T.ok(P.IsUnpaid(entry))
	ns.Set("service.unpaidWarning", false)
	T.no(P.IsUnpaid(entry))
	T.no(P.IsUnpaid(nil))
end)

T.test("Credit records the payment everywhere", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	C.AddCharge(entry.key, 50000)
	local fired
	ns.Listen("PAYMENT", function(key, copper, e) fired = { key, copper, e and e.paid } end)
	WoW.lastSound = nil
	T.eq(P.Credit("Bob-Builder", 30000), entry)
	T.eq(entry.paid, 30000)
	T.eq(entry.owed, 20000)
	T.eq(fired, { "bob builder", 30000, 30000 })
	T.eq(P.Session().earned, 30000)
	T.eq(P.Session().payments, 1)
	T.eq(P.Lifetime().total, 30000)
	T.eq(P.Lifetime().payments, 1)
	T.eq(WoW.lastSound, SOUNDKIT.LOOT_WINDOW_COIN_SOUND)
	local w = Whispers()
	T.eq(#w, 1)
	T.eq(w[1].target, "Bob Builder")
	T.eq(w[1].msg, "Thanks Bob, got 3g!")
	T.no(P.Credit("Not Customer", 100))
	T.no(P.Credit("Bob Builder", 0))
	T.no(P.Credit("Bob Builder", -5))
	T.no(P.Credit(WoW.SECRET, 5))
	T.eq(P.Session().earned, 30000)
end)

T.test("trade gold is credited only when the trade completes", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	OpenTrade("Bob", "Builder")
	T.eq(P.Trade().partner, "Bob Builder")
	theirs = 50000
	WoW.Fire("TRADE_MONEY_CHANGED")
	WoW.Fire("TRADE_ACCEPT_UPDATE", 0, 1)
	T.eq(entry.paid, 0, "nothing while the window is open")
	WoW.Fire("TRADE_CLOSED")
	theirs = 0
	WoW.Fire("TRADE_MONEY_CHANGED")
	T.eq(entry.paid, 0, "nothing when it just closes")
	WoW.Fire("UI_INFO_MESSAGE", 1, "Some other message")
	T.eq(entry.paid, 0)
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	T.eq(entry.paid, 50000, "the snapshot from before the close")
	T.eq(P.Session().earned, 50000)
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	T.eq(entry.paid, 50000, "credited once")
end)

T.test("cancelled, stale and foreign trades credit nothing", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	OpenTrade("Bob", "Builder")
	theirs = 50000
	WoW.Fire("TRADE_MONEY_CHANGED")
	WoW.Fire("TRADE_CLOSED")
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_CANCELLED)
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	T.eq(entry.paid, 0, "cancelled")

	OpenTrade("Bob", "Builder")
	WoW.Fire("TRADE_MONEY_CHANGED")
	WoW.Fire("TRADE_CLOSED")
	WoW.Advance(30, 5)
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	T.eq(entry.paid, 0, "a completion long after the close belongs to nothing")

	OpenTrade("Some", "Stranger")
	WoW.Fire("TRADE_MONEY_CHANGED")
	Complete()
	T.eq(P.Session().earned, 0, "not a customer")

	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	WoW.Fire("UI_INFO_MESSAGE", WoW.SECRET, WoW.SECRET)
	T.eq(P.Session().earned, 0)
end)

T.test("secret trade amounts are skipped", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	OpenTrade("Bob", "Builder")
	theirs = 20000
	WoW.Fire("TRADE_MONEY_CHANGED")
	theirs = WoW.SECRET
	WoW.Fire("TRADE_ACCEPT_UPDATE", 1, 1)
	theirs = 0
	WoW.Fire("TRADE_CLOSED")
	WoW.Fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	T.eq(entry.paid, 20000, "the last readable amount")
end)

T.test("gold given back is a refund", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	P.Credit("Bob Builder", 50000)
	WoW.sent = {}
	OpenTrade("Bob", "Builder")
	mine = 20000
	WoW.Fire("TRADE_MONEY_CHANGED")
	Complete()
	T.eq(entry.paid, 30000)
	T.eq(P.Session().earned, 30000)
	T.eq(P.Lifetime().total, 30000)
	T.eq(P.Session().payments, 1)
	T.eq(#Whispers(), 0, "no thank-you for a refund")
	T.ok(P.Refund("Bob Builder", 999999))
	T.eq(entry.paid, 0, "never below what they paid")
	T.no(P.Refund("Bob Builder", 5))
	-- Both sides put gold in: the difference counts.
	OpenTrade("Bob", "Builder")
	theirs, mine = 70000, 20000
	WoW.Fire("TRADE_MONEY_CHANGED")
	Complete()
	T.eq(entry.paid, 50000)
end)

T.test("reminder, session reset", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	T.no(P.Remind(entry.key), "owes nothing")
	C.AddCharge(entry.key, 50000)
	T.ok(P.Remind(entry.key))
	local w = Whispers()
	T.ok(w[1].msg:find("5g still open", 1, true))
	P.Credit("Bob Builder", 50000)
	T.eq(P.Session().earned, 50000)
	WoW.Advance(10)
	P.ResetSession()
	T.eq(P.Session(), { started = ns.Now(), earned = 0, payments = 0, summons = 0, customers = 0 })
	T.eq(P.Lifetime().total, 50000, "lifetime totals stay")
	T.eq(P.Session(), ns.db.char.session)
	T.eq(P.Lifetime(), ns.db.global.earnings)
end)

T.test("a repeated delivery to the same stop is counted but not charged again", function()
	Reset()
	local entry = C.Upsert("Bob Builder", {}, "whisper")
	C.MarkDelivered(entry.key, 1)
	T.eq(entry.charged, 50000)
	entry.station = 1
	C.MarkDelivered(entry.key, 1)
	T.eq(entry.charged, 50000)
	T.eq(P.Session().summons, 2)
	C.MarkDelivered(entry.key, 2)
	T.eq(entry.charged, 100000)
end)
