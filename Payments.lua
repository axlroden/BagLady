-- Bag Lady - payments: what a summon costs, who paid what (gold received in
-- trades is credited when the trade completes), and the earnings of this
-- session and of the account.
local ADDON, ns = ...
local M = ns.Module("Payments")
local format, max, min = string.format, math.max, math.min

local CLOSE_GRACE = 5         -- seconds a closed trade still counts for "Trade complete"

local trade                   -- { partner, received, given, closedAt } while a trade is open

local function Customers() return ns.modules.Customers end

--==========================================================================
--  PRICES AND TOTALS
--==========================================================================

-- The price of the next summon for a customer (copper).
function M.PriceFor(entry)
	local mode = ns.Get("service.priceMode")
	if mode == "SUMMON" then return ns.Get("service.priceSummon") or 0 end
	if mode == "CHAIN" then
		if entry and (entry.charged or 0) > 0 then return 0 end
		return ns.Get("service.priceChain") or 0
	end
	return 0
end

-- What a customer still owes (copper). nil for a key that is not on the
-- list, so ns.Tokens falls back to the entry it was given (message previews).
function M.Owed(key)
	local C = Customers()
	local entry = C and key and C.Get(key)
	if not entry then return nil end
	return entry.owed or 0
end

-- True when the unpaid warning is on and the customer owes something.
function M.IsUnpaid(entry)
	return (ns.Get("service.unpaidWarning") and entry and (entry.owed or 0) > 0) and true or false
end

-- This session's totals: { started, earned, payments, summons, customers }.
function M.Session() return ns.db.char.session end

-- Lifetime totals of the account: { total, payments, summons, customers }.
function M.Lifetime() return ns.db.global.earnings end

function M.ResetSession()
	local s = ns.db.char.session
	s.started, s.earned, s.payments, s.summons, s.customers = ns.Now(), 0, 0, 0, 0
end

local function Count(field, sessionField, amount)
	local s, e = ns.db.char.session, ns.db.global.earnings
	s[sessionField or field] = max(0, (s[sessionField or field] or 0) + amount)
	e[field] = max(0, (e[field] or 0) + amount)
end

-- Records a payment from a customer: their paid total, the earnings, the
-- thank-you whisper. Returns the entry, or nil when name is no customer.
function M.Credit(name, copper, note)
	local C = Customers()
	copper = tonumber(copper)
	if not C or not ns.Readable(name) or not copper or copper <= 0 then return nil end
	local entry = C.Find(name)
	if not entry then return nil end
	local key = entry.key
	C.AddPayment(key, copper)
	entry = C.Get(key) or entry
	Count("total", "earned", copper)
	Count("payments", nil, 1)
	ns.Fire("PAYMENT", key, copper, entry)
	ns.Print(format("%s paid %s%s.", entry.name, ns.Money(copper), note and note ~= "" and (" (" .. note .. ")") or ""))
	ns.Whisper(entry.name, ns.Message("thanks", entry, { paid = ns.Money(copper), total = ns.Money(entry.paid or 0) }))
	ns.Alert("payment")
	return entry
end

-- Gold handed back to a customer: taken off their paid total and the
-- earnings (never below what they paid). Returns the entry or nil.
function M.Refund(name, copper)
	local C = Customers()
	copper = tonumber(copper)
	if not C or not ns.Readable(name) or not copper or copper <= 0 then return nil end
	local entry = C.Find(name)
	if not entry then return nil end
	copper = min(copper, entry.paid or 0)
	if copper <= 0 then return nil end
	local key = entry.key
	C.AddPayment(key, -copper)
	entry = C.Get(key) or entry
	Count("total", "earned", -copper)
	ns.Fire("PAYMENT", key, -copper, entry)
	ns.Print(format("refunded %s to %s.", ns.Money(copper), entry.name))
	return entry
end

-- Whispers messages.unpaid to a customer who owes; false when nothing is open.
function M.Remind(key)
	local C = Customers()
	local entry = C and key and C.Get(key)
	if not entry or (entry.owed or 0) <= 0 then return false end
	return ns.Whisper(entry.name, ns.Message("unpaid", entry)) and true or false
end

--==========================================================================
--  CHARGES
--==========================================================================

-- A delivery is charged by the warlock that made it, once: the event is local
-- only (a delivery that arrives by sync was charged over there), and a second
-- summon to a stop the customer already paid for is counted but free.
ns.Listen("CUSTOMER_DELIVERED", function(key, station, entry, repeated)
	local C = Customers()
	if not C or not key then return end
	Count("summons", nil, 1)
	if repeated then return end
	local price = M.PriceFor(entry or C.Get(key))
	if price > 0 then C.AddCharge(key, price) end
end)

ns.Listen("CUSTOMER_ADDED", function(key, entry, origin)
	if origin == "sync" then return end
	Count("customers", nil, 1)
end)

--==========================================================================
--  TRADES
--==========================================================================

-- The other side of the open trade ("NPC" is the trade partner's unit).
local function Partner()
	local name = ns.UnitFullName("NPC")
	if name then return name end
	local label = TradeFrameRecipientNameText
	local text = label and label.GetText and label:GetText()
	if ns.Readable(text) and type(text) == "string" and text ~= "" then return ns.FullName(text) end
end

local function Snapshot()
	if not trade or trade.closedAt then return end
	trade.partner = trade.partner or Partner()
	local received = GetTargetTradeMoney and GetTargetTradeMoney()
	local given = GetPlayerTradeMoney and GetPlayerTradeMoney()
	if ns.Readable(received) then trade.received = tonumber(received) or 0 end
	if ns.Readable(given) then trade.given = tonumber(given) or 0 end
end

ns.On("TRADE_SHOW", function()
	trade = { partner = Partner(), received = 0, given = 0 }
	Snapshot()
end)
ns.On("TRADE_MONEY_CHANGED", Snapshot)
ns.On("TRADE_ACCEPT_UPDATE", Snapshot)
-- The window closes just before "Trade complete" arrives, so the last
-- snapshot is kept for a moment.
ns.On("TRADE_CLOSED", function()
	if trade and not trade.closedAt then trade.closedAt = GetTime() end
end)

-- Gold only counts once the client says the trade went through.
ns.On("UI_INFO_MESSAGE", function(_, message)
	if not ns.Readable(message) or not trade then return end
	if ERR_TRADE_CANCELLED and message == ERR_TRADE_CANCELLED then trade = nil return end
	if not ERR_TRADE_COMPLETE or message ~= ERR_TRADE_COMPLETE then return end
	local done = trade
	trade = nil
	if not ns.Running() then return end   -- stopped: trades are your own business
	if done.closedAt and GetTime() - done.closedAt > CLOSE_GRACE then return end
	if not done.partner then return end
	local net = (done.received or 0) - (done.given or 0)
	if net > 0 then
		M.Credit(done.partner, net)
	elseif net < 0 then
		M.Refund(done.partner, -net)
	end
end)

-- The trade being watched (partner, received, given), for tests and tooltips.
function M.Trade() return trade end
