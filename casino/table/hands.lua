-- A table's money for rounds played in steps, with more bets partway through
-- (blackjack). Built on book.lua: the round opens, pays out and gets called
-- off in the same way. This adds what happens in between:
--
--   step(fn)           change the round and save it, before anyone sees it
--   ask(a)             save an extra bet, then send it to the bank
--   answer(a, apply)   wait for the reply, then save what it leads to
--
-- answer() saves the reply together with its result, such as the card dealt
-- by a double. A crash before that save asks the bank again and gets the same
-- reply. A crash after it finds the card already dealt.
local Book = require("casino.table.book")

local Hands = setmetatable({}, { __index = Book })
Hands.__index = Hands

function Hands.open(o)
  local self = setmetatable(Book.open(o), Hands)
  local asks, known = self:asks(), {}
  for _, a in ipairs(asks) do known[a.tag] = true end
  local old = {}
  for tag in pairs(self.client.box.done) do
    if tag:find("^t" .. self.id .. "a%d") and not known[tag] then old[#old + 1] = tag end
  end
  for _, tag in ipairs(old) do self.client:ack(tag) end
  for _, a in ipairs(asks) do self:send(a) end -- does nothing if it was already sent
  return self
end

-- extra bets the bank hasn't answered yet, oldest first
function Hands:asks()
  return self.st.round and self.st.round.asks or {}
end

function Hands:send(a)
  self.client:submit(a.tag, { op = "wager", tbl = self.tbl, acct = a.acct, amount = a.amount, risk = a.risk })
end

-- a: acct, id (a name for this kind of bet), amount, risk, and anything the
-- game needs to act on the answer. Only during a drawn round.
function Hands:ask(a)
  local round = self.st.round
  assert(round and round.phase == "drawn", "no hand in progress")
  assert(self.st.players[a.acct], "that player isn't in this hand")
  self.st.k = self.st.k + 1
  a.tag = ("t%da%d"):format(self.id, self.st.k)
  round.asks = round.asks or {}
  table.insert(round.asks, a)
  self:save()
  self:send(a)
  return a
end

function Hands:answered(a)
  return self.client:status(a.tag) == "done"
end

-- apply(st, ok) makes the change that follows. It must not wait for anything.
-- Returns the bank's reply.
function Hands:answer(a, apply)
  local reply = self.client:wait(a.tag)
  local st = self.st
  if reply.ok then
    local p = st.players[a.acct]
    p.bets[a.id] = (p.bets[a.id] or 0) + a.amount
    p.risk = p.risk + a.risk
  end
  local asks = st.round.asks
  for i, x in ipairs(asks) do
    if x == a then table.remove(asks, i) break end
  end
  apply(st, reply.ok == true)
  self:save()
  self.client:ack(a.tag)
  self:submitOps()
  return reply
end

-- fn(st) changes the round, and can pay players with settle()
function Hands:step(fn)
  fn(self.st)
  self:save()
  self:submitOps()
end

return Hands
