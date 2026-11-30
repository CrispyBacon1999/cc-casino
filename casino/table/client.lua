-- A table's money: wagers and payouts for one round at a time.
-- Everything is saved before it happens. A result is saved, with every payout,
-- before anyone can see it, so a restart pays that result and never redraws.
local Store = require("casino.lib.store")

local Money = {}
Money.__index = Money

-- o: path, client, tbl (the table's name at the bank), id (unique on this
-- computer), confirm (seconds to wait for the bank to approve wagers)
function Money.open(o)
  local self = setmetatable(o, Money)
  self.st = Store.load(o.path) or { n = 0, late = {}, game = {} }
  -- Forget replies that nothing refers to: a crash can come after the state
  -- is saved but before the reply is dropped.
  local known = {}
  for _, b in ipairs(self.st.round and self.st.round.bets or {}) do known[b.tag], known[b.tag .. "p"] = true, true end
  for _, l in ipairs(self.st.late) do known[l.tag], known[l.tag .. "r"] = true, true end
  local old = {}
  for tag in pairs(self.client.box.done) do
    if tag:find("^t" .. o.id .. "r%d") and not known[tag] then old[#old + 1] = tag end
  end
  for _, tag in ipairs(old) do self.client:ack(tag) end
  return self
end

function Money:save() Store.save(self.path, self.st) end

-- Save a new round, then ask the bank for every wager.
-- bets: list of { seat, acct, num, stakes, total, risk }
function Money:begin(bets)
  assert(not self.st.round, "a round is already in progress")
  self.st.n = self.st.n + 1
  for _, b in ipairs(bets) do b.tag = ("t%dr%ds%d"):format(self.id, self.st.n, b.seat) end
  self.st.round = { id = self.st.n, phase = "confirm", bets = bets }
  self:save()
  for _, b in ipairs(bets) do
    self.client:submit(b.tag, { op = "wager", tbl = self.tbl, acct = b.acct, amount = b.total, risk = b.risk })
  end
end

-- After a restart: wagers that were never sent are dropped, since their
-- players may have left.
function Money:dropUnsent()
  local round = self.st.round
  if not round or round.phase ~= "confirm" then return end
  local keep = {}
  for _, b in ipairs(round.bets) do
    if self.client:status(b.tag) then keep[#keep + 1] = b end
  end
  round.bets = keep
  self:save()
end

-- Wait for the wagers, then save the result and every payout in one step.
--   draw() picks the result; pay(stakes, result) returns the total paid back.
-- Returns the drawn round (nil if no wager was approved) and a list of
-- { bet, err } for wagers that aren't in it. Late ones are refunded.
function Money:confirm(draw, pay)
  local round = self.st.round
  local deadline = os.clock() + self.confirm_s
  local out, kept, answered = {}, {}, {}
  for _, b in ipairs(round.bets) do
    local reply = self.client:wait(b.tag, math.max(0.05, deadline - os.clock()))
    if not reply then
      self.st.late[#self.st.late + 1] = { tag = b.tag, acct = b.acct, seat = b.seat, total = b.total }
      out[#out + 1] = { bet = b, err = "Bank too slow: this bet will be refunded", late = true }
    else
      answered[#answered + 1] = b.tag
      if reply.ok then
        b.bal = reply.bal
        kept[#kept + 1] = b
      else
        out[#out + 1] = { bet = b, err = reply.err or "refused" }
      end
    end
  end
  if #kept > 0 then
    round.bets, round.phase, round.result = kept, "drawn", draw()
    for _, b in ipairs(kept) do b.paid = pay(b.stakes, round.result) end
  else
    self.st.round = nil
  end
  self:save()
  for _, tag in ipairs(answered) do self.client:ack(tag) end
  if #out > 0 then os.queueEvent("casino_late") end
  return self.st.round, out
end

-- Send every payout, losing bets included (that releases their stake).
function Money:submitPayouts()
  for _, b in ipairs(self.st.round.bets) do
    self.client:submit(b.tag .. "p", { op = "settle", tbl = self.tbl, acct = b.acct,
      credit = b.paid, stakeAfter = 0, riskAfter = 0 })
  end
end

-- the bank's reply for one payout, or nil if it hasn't answered yet
function Money:payout(b)
  local _, reply = self.client:status(b.tag .. "p")
  if reply and not reply.ok then
    error("HALT: the bank refused payout " .. b.tag .. ": " .. tostring(reply.err), 0)
  end
  return reply
end

-- Wait for every payout, then close the round. record(st.game, round) can add
-- to the table's saved history in the same save.
function Money:finish(record)
  local round = self.st.round
  for _, b in ipairs(round.bets) do
    self.client:wait(b.tag .. "p")
    self:payout(b) -- stops everything if the bank refused it
  end
  if record then record(self.st.game, round) end
  self.st.round = nil
  self:save()
  for _, b in ipairs(round.bets) do self.client:ack(b.tag .. "p") end
end

function Money:isLate(acct)
  for _, l in ipairs(self.st.late) do
    if l.acct == acct then return true end
  end
  return false
end

-- Refund the first late wager if the bank ended up approving it.
-- Returns false if there are none.
function Money:refundOne()
  local l = self.st.late[1]
  if not l then return false end
  local reply = self.client:wait(l.tag)
  if reply.ok then
    self.client:submit(l.tag .. "r", { op = "settle", tbl = self.tbl, acct = l.acct,
      credit = l.total, stakeAfter = 0, riskAfter = 0 })
    local r = self.client:wait(l.tag .. "r")
    if not r.ok then error("HALT: the bank refused refund " .. l.tag .. ": " .. tostring(r.err), 0) end
  end
  table.remove(self.st.late, 1)
  self:save()
  self.client:ack(l.tag)
  self.client:ack(l.tag .. "r")
  return true, l
end

return Money
