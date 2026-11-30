-- A table's money when bets can stay up between rounds (craps).
-- The saved state holds every player's bets and what the bank has reserved for
-- them. It's saved together with the bank requests that each change needs, so
-- after a crash the table and the bank always end up with the same bets.
--
-- Requests reach the bank strictly in order. Payouts and take-downs can't be
-- refused, so they're just queued. New bets can be refused, so a round waits
-- for all of them. If the bank is too slow, the round is called off before
-- anything is drawn, and its new bets are returned.
local Store = require("casino.lib.store")

local Book = {}
Book.__index = Book

local function total(bets)
  local t = 0
  for _, s in pairs(bets) do t = t + s end
  return t
end

-- o: path, client, tbl, id, confirm_s (the same as casino/table/client.lua)
-- st.players: card -> { bets = { id = stake }, risk, seat, num }
function Book.open(o)
  local self = setmetatable(o, Book)
  self.st = Store.load(o.path) or { n = 0, k = 0, players = {}, ops = {}, game = {} }
  -- forget replies that nothing refers to (see client.lua)
  local known = {}
  for _, b in ipairs(self.st.round and self.st.round.bets or {}) do known[b.tag] = true end
  for _, op in ipairs(self.st.ops) do known[op.tag] = true end
  local old = {}
  for tag in pairs(self.client.box.done) do
    if tag:find("^t" .. o.id .. "[rk]%d") and not known[tag] then old[#old + 1] = tag end
  end
  for _, tag in ipairs(old) do self.client:ack(tag) end
  -- Anything saved but never sent comes after everything that was, so sending
  -- it all again keeps the order. Requests already sent aren't repeated.
  self:submitOps()
  return self
end

function Book:save() Store.save(self.path, self.st) end

---------------------------------------------------------------- queued requests

-- Change a player's bets and queue the payment. The caller saves, then calls
-- submitOps(). `risk` can only lower what the bank has reserved.
function Book:settle(acct, credit, left, risk)
  local st = self.st
  local p = st.players[acct]
  local stake = total(left)
  local keep = stake > 0 and math.min(p.risk, risk) or 0
  if credit > 0 or stake ~= total(p.bets) or keep ~= p.risk then
    st.k = st.k + 1
    st.ops[#st.ops + 1] = { tag = ("t%dk%d"):format(self.id, st.k), acct = acct,
      op = { op = "settle", tbl = self.tbl, acct = acct, credit = credit, stakeAfter = stake, riskAfter = keep } }
  end
  p.bets, p.risk = left, keep
  if stake == 0 then st.players[acct] = nil end
end

function Book:submitOps()
  for _, o in ipairs(self.st.ops) do self.client:submit(o.tag, o.op) end
  if #self.st.ops > 0 then os.queueEvent("casino_ops") end
end

-- Finish the oldest queued request. Returns false if there are none.
function Book:finishOne()
  local o = self.st.ops[1]
  if not o then return false end
  local r = self.client:wait(o.tag)
  if not r.ok then
    error("HALT: the bank refused request " .. o.tag .. ": " .. tostring(r.err), 0)
  end
  -- Reserves never go up from a payout, so this shouldn't happen. If it ever
  -- does, the game returns this player's bets before the next round.
  if r.overLimit and self.st.players[o.acct] then self.st.players[o.acct].over = true end
  table.remove(self.st.ops, 1)
  self:save()
  self.client:ack(o.tag)
  os.queueEvent("casino_settled")
  return true
end

-- task: finish queued requests as the bank answers
function Book:run()
  while true do
    if not self:finishOne() then os.pullEvent("casino_ops") end
  end
end

function Book:settled() return #self.st.ops == 0 end

-- Take bets down now and return their stakes. Only between rounds.
-- risk(left) gives the reserve for what's left. Returns the credits returned.
function Book:takeDown(acct, ids, risk)
  assert(not self.st.round, "a round is in progress")
  local p = self.st.players[acct]
  local left, back = {}, 0
  for id, s in pairs(p.bets) do left[id] = s end
  for _, id in ipairs(ids) do
    back = back + (left[id] or 0)
    left[id] = nil
  end
  if back == 0 then return 0 end
  self:settle(acct, back, left, risk(left))
  self:save()
  self:submitOps()
  return back
end

---------------------------------------------------------------- rounds

-- Save a new round, then ask the bank for its new bets.
-- bets: list of { seat, acct, num, add = { id = amount }, total, risk },
-- where risk is how much more to reserve. It can be empty, if only older bets
-- are playing.
function Book:begin(bets)
  local st = self.st
  assert(not st.round, "a round is already in progress")
  st.n = st.n + 1
  for _, b in ipairs(bets) do b.tag = ("t%dr%ds%d"):format(self.id, st.n, b.seat) end
  st.round = { id = st.n, phase = "confirm", bets = bets }
  self:save()
  for _, b in ipairs(bets) do
    self.client:submit(b.tag, { op = "wager", tbl = self.tbl, acct = b.acct, amount = b.total, risk = b.risk })
  end
end

-- Call the round off. Nothing has been drawn, so that's fair to everyone.
function Book:void()
  assert(self.st.round.phase == "confirm", "a drawn round can't be called off")
  self.st.round.phase = "void"
  self:save()
end

-- Wait for every new bet, then play the round and save it all in one step.
-- play(st) draws the result, calls settle() for each player, and returns what
-- to keep as round.data. Returns:
--   "drawn", refused     the round was played
--   "none", refused      there are no bets to play
--   "void"               the bank was too slow; call returnBets() next
-- refused: list of { bet, err }
function Book:confirm(play)
  local st = self.st
  local round = st.round
  local deadline = os.clock() + self.confirm_s
  local replies = {}
  for i, b in ipairs(round.bets) do
    replies[i] = self.client:wait(b.tag, math.max(0.05, deadline - os.clock()))
    if not replies[i] then
      self:void()
      return "void"
    end
  end

  local refused = {}
  for i, b in ipairs(round.bets) do
    local r = replies[i]
    if r.ok then
      local p = st.players[b.acct] or { bets = {}, risk = 0 }
      for id, s in pairs(b.add) do p.bets[id] = (p.bets[id] or 0) + s end
      p.risk, p.seat, p.num = p.risk + b.risk, b.seat, b.num
      st.players[b.acct] = p
      b.bal = r.bal
    else
      refused[#refused + 1] = { bet = b, err = r.err or "refused" }
    end
  end
  local played = next(st.players) ~= nil
  if played then
    round.phase = "drawn"
    round.data = play(st)
  else
    st.round = nil
  end
  self:save()
  for _, b in ipairs(round.bets) do self.client:ack(b.tag) end
  self:submitOps()
  return played and "drawn" or "none", refused
end

-- After void(): wait for the bank to answer, and return any bets it approved.
-- Older bets stay exactly as they were.
function Book:returnBets()
  local st = self.st
  local sent = {}
  for _, b in ipairs(st.round.bets) do
    if self.client:status(b.tag) then -- after a crash, some may never have been sent
      sent[#sent + 1] = { bet = b, reply = self.client:wait(b.tag) }
    end
  end
  for _, s in ipairs(sent) do
    if s.reply.ok then
      local b = s.bet
      local p = st.players[b.acct]
      st.k = st.k + 1
      st.ops[#st.ops + 1] = { tag = ("t%dk%d"):format(self.id, st.k), acct = b.acct,
        op = { op = "settle", tbl = self.tbl, acct = b.acct, credit = b.total,
          stakeAfter = p and total(p.bets) or 0, riskAfter = p and p.risk or 0 } }
    end
  end
  st.round = nil
  self:save()
  for _, s in ipairs(sent) do self.client:ack(s.bet.tag) end
  self:submitOps()
end

-- Close a drawn round once every payment is done.
function Book:finish()
  while not self:settled() do os.pullEvent("casino_settled") end
  self.st.round = nil
  self:save()
end

return Book
