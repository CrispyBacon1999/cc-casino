-- Blackjack money: whole hands with insurance, doubles and splits against a
-- real bank ledger, with a crash before and after every save and bank request.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Store = require("casino.lib.store")
local Ledger = require("casino.bank.ledger")
local Net = require("casino.lib.net")
local Hands = require("casino.table.hands")
local B = require("casino.games.blackjack")
local T = ccunit

local KEY = ("K"):rep(24)
local CRASH = "simulated crash"
local W

-- nothing reads these here, and a full queue would drop timer events
local realQueue = os.queueEvent
os.queueEvent = function(name, ...)
  if not tostring(name):find("^casino_") then return realQueue(name, ...) end
end

local function point()
  W.points = W.points + 1
  if W.points == W.crashAt then coroutine.yield(CRASH) end
end

local function untilCrash(fn)
  local co = coroutine.create(fn)
  local ev, filter = { n = 0 }, nil
  while true do
    if filter == nil or ev[1] == filter then
      local ok, r = coroutine.resume(co, table.unpack(ev, 1, ev.n))
      if not ok then return false, r end
      if coroutine.status(co) == "dead" then return true, r end
      if r == CRASH then return nil end
      filter = r
    end
    ev = table.pack(os.pullEvent())
  end
end

local function world(house)
  fs.delete("/w"); fs.makeDir("/w")
  W = { points = 0, saves = {} }
  W.bank = Ledger.open("/w/bank")
  local b = W.bank
  b:admin({ op = "enroll", node = "5", role = "table", name = "T", key = KEY })
  b:admin({ op = "enroll", node = "6", role = "atm", name = "A", key = KEY })
  local seq = 0
  local function atm(op) seq = seq + 1; b:request("6", seq, op, textutils.serializeJSON(op)) end
  for _, a in ipairs({ "d1", "d2", "d9" }) do
    atm({ op = "openAccount", acct = a })
    atm({ op = "deposit", acct = a, amount = a == "d9" and (house or 20000) or 5000 })
  end
  b:admin({ op = "toHouse", acct = "d9", amount = house or 20000 })
end

local realSave = Store.save
local function boot()
  local client = Net.client({ bank = 1, key = KEY, path = "/w/outbox" })
  client.wait = function(self, tag, timeout)
    if timeout and W.slow then return nil end
    while not self.box.done[tag] do
      local head = assert(self.box.queue[1], "nothing queued for " .. tag)
      point()
      local reply = W.bank:request("5", self.box.seq + 1, textutils.unserializeJSON(head.body), head.body)
      point()
      assert(reply.final, reply.err)
      self.box.seq = self.box.seq + 1
      self.box.done[head.tag] = reply
      table.remove(self.box.queue, 1)
      self:save()
    end
    return self.box.done[tag]
  end
  return Hands.open({ path = "/w/table", client = client, tbl = "T1", id = 1, confirm_s = 15 })
end

local function drain(m) while m:finishOne() do end end


local R = { A = 1, J = 11, Q = 12, K = 13 }
local function cards(text)
  local out = {}
  for r in text:gmatch("%w+") do out[#out + 1] = R[r] or tonumber(r) end
  return out
end
local none = { shuffle = function() error("shuffled", 0) end }
local realRng = { shuffle = function(_, t)
  for i = #t, 2, -1 do local j = math.random(i); t[i], t[j] = t[j], t[i] end
  return t
end }

-- the same finishing step the game uses: dealer, results and payouts together
local function commit(m, st, data, rng)
  if data.hand.phase == "dealer" then B.dealerPlay(data.hand, st.game.shoe, rng) end
  if data.hand.phase == "done" and not data.results then
    data.results = B.results(data.hand)
    for _, r in ipairs(data.results) do m:settle(r.acct, r.credit, {}, 0) end
  end
end

local function dealer(m, rng)
  return function(st)
    if rng == realRng and (not st.game.shoe or B.needShuffle(st.game.shoe)) then st.game.shoe = B.newShoe(rng) end
    local list = {}
    for acct, p in pairs(st.players) do list[#list + 1] = { seat = p.seat, acct = acct, bet = p.bets.main } end
    local data = { hand = B.deal(st.game.shoe, list, rng) }
    commit(m, st, data, rng)
    return data
  end
end

local function bets(...)
  local out = {}
  for seat, n in ipairs({ ... }) do
    out[seat] = { seat = seat, acct = "d" .. seat, num = seat, add = { main = n }, total = n, risk = B.risk("bet", n) }
  end
  return out
end

-- play whatever is saved to the end. choose(hand) picks each action.
local function playOut(m, rng, choose)
  local st = m.st
  if not st.round then return end
  if st.round.phase == "confirm" and m:confirm(dealer(m, rng)) == "none" then return end
  if st.round.phase == "void" then return m:returnBets() end
  local data = st.round.data
  local function answer(a)
    m:answer(a, function(s, ok)
      if a.kind == "insure" then B.insure(data.hand, a.player, ok)
      elseif ok then B.act(data.hand, s.game.shoe, rng, a.kind)
      else data.no = data.no or {}; data.no[a.kind] = true end
      commit(m, s, data, rng)
    end)
  end
  while true do
    while m:asks()[1] do answer(m:asks()[1]) end
    local hand = data.hand
    if hand.phase == "insurance" then
      for i, p in ipairs(hand.players) do
        if p.insurance == nil then
          if choose(hand, i) == "insure" and B.insuranceCost(p) > 0 then
            m:ask({ acct = p.acct, id = "insurance", amount = B.insuranceCost(p), risk = 0, kind = "insure", player = i })
          else
            m:step(function() B.insure(hand, i, false) end)
          end
        end
      end
      while m:asks()[1] do answer(m:asks()[1]) end
      m:step(function(s) B.closeInsurance(hand); commit(m, s, data, rng) end)
    elseif hand.phase == "play" then
      local o = B.options(hand)
      local a = choose(hand)
      if (a == "double" or a == "split") and (not o[a] or data.no and data.no[a]) then a = "stand" end
      if a == "double" or a == "split" then
        local p = B.current(hand)
        m:ask({ acct = p.acct, id = "extra", amount = o.cost, risk = B.risk(a, o.cost), kind = a, player = hand.turn.player })
      else
        m:step(function(s) B.act(hand, s.game.shoe, rng, a); commit(m, s, data, rng) end)
      end
    else
      break
    end
  end
  W.results = data.results
  drain(m)
  m:finish()
end

-- everything already decided when the table stopped, for comparing later
local function known(data)
  if not data then return nil end
  local out = { dealer = {}, hands = {} }
  for i, c in ipairs(data.hand.dealer) do out.dealer[i] = c end
  for i, p in ipairs(data.hand.players) do
    for _, h in ipairs(p.hands) do
      for _, c in ipairs(h.cards) do out.hands[#out.hands + 1] = { i, c } end
    end
  end
  out.done = data.results ~= nil
  out.credits = {}
  for i, r in ipairs(data.results or {}) do out.credits[i] = r.credit end
  return out
end

-- run fn(table). After a crash, restart and carry on with after(table).
local function run(fn, after)
  Store.save = function(p, t)
    local mine = p == "/w/table" or p == "/w/outbox"
    if mine then point() end
    realSave(p, t)
    if mine then point() end
  end
  local ok, res = untilCrash(function() return fn(boot()) end)
  local crashed = ok == nil
  W.saved = nil
  if crashed then
    W.crashAt, W.slow = nil, nil
    fs.delete("/wcopy"); fs.copy("/w", "/wcopy")
    local st = Store.load("/wcopy/table")
    W.saved = st and st.round and st.round.phase == "drawn" and known(st.round.data) or nil
    W.shoe = st and st.game.shoe and st.game.shoe.cards
    ok, res = untilCrash(function()
      local m = boot()
      W.restart = known(m.st.round and m.st.round.phase == "drawn" and m.st.round.data or nil)
      if m.st.round and m.st.round.phase == "confirm" then m:void() end
      after(m)
      drain(m)
    end)
  end
  Store.save = realSave
  if not ok then error(res, 0) end
  return crashed
end

local function bal(a) return W.bank.s.accounts[a].bal end
local function agree(what)
  local m = boot()
  T.eq(m.st.round, nil, what); T.eq(m.st.players, {}, what); T.eq(#m.st.ops, 0, what)
  T.eq(next(W.bank.s.pos), nil, what .. ": stakes left at the bank")
  T.eq(#m.client.box.queue, 0, what); T.eq(next(m.client.box.done), nil, what)
  T.truthy(Ledger.totals(W.bank.s).ok, what)
  T.eq(bal("d1") + bal("d2") + W.bank.s.house, 30000, what)
  return m
end

-- Choices that depend only on the hand, so a restart makes the same ones:
-- insure in seat 1, split 8s, double 11, and hit below 17.
local function steady(hand, i)
  if hand.phase == "insurance" then return i == 1 and "insure" or "no" end
  local _, h = B.current(hand)
  local v, o = B.value(h.cards), B.options(hand)
  if o.split and B.points(h.cards[1]) == 8 then return "split" end
  if o.double and v == 11 then return "double" end
  return v < 17 and "hit" or "stand"
end

local function newGame(text)
  world()
  local m = boot()
  m.st.game.shoe = { cards = cards(text), pos = 1 }
  m:save()
end

-- seat 1: 8 8 -> split to 8 3 (doubled, 10) and 8 10. seat 2: 10 6, hits 4.
-- The dealer shows an ace, has a 7 and stands on soft 18.
local HAND = "8 10 A 8 6 7 3 10 10 4"

T.test("a full hand: insurance, a split, a double, and exact payouts", function()
  newGame(HAND)
  run(function(m) m:begin(bets(100, 40)); playOut(m, none, steady) end)
  T.eq(W.results[1].hands, { "win", "push" }); T.eq(W.results[1].insurance, "lose")
  T.eq({ W.results[1].stake, W.results[1].credit }, { 350, 500 })
  T.eq(W.results[2].hands, { "win" })
  T.eq(bal("d1"), 5150); T.eq(bal("d2"), 5040)
  agree("full hand")
end)

T.test("crash at every point: the same cards, the same payouts, and nothing charged twice", function()
  local at, crashes, mid, finished = 0, 0, 0, 0
  while true do
    at = at + 1
    newGame(HAND)
    W.crashAt, W.points = at, 0
    local crashed = run(function(m) m:begin(bets(100, 40)); playOut(m, none, steady) end,
      function(m) playOut(m, none, steady) end)
    agree("point " .. at)
    if W.saved then
      mid = mid + 1
      T.eq(W.restart, W.saved, "cards or payouts changed, point " .. at)
      if W.saved.done then finished = finished + 1 end
      -- a hand that was dealt always plays out in full
      T.eq({ bal("d1"), bal("d2") }, { 5150, 5040 }, "point " .. at)
    else
      -- otherwise it never happened, or it had already finished
      T.truthy(bal("d1") == 5000 and bal("d2") == 5000 or bal("d1") == 5150 and bal("d2") == 5040, "point " .. at)
    end
    if not crashed then break end
    crashes = crashes + 1
  end
  T.truthy(crashes > 60 and mid > 30 and finished > 3,
    crashes .. " crash points, " .. mid .. " mid-hand, " .. finished .. " after the result")
end, { timeout = 120 })

T.test("a refused double deals no card and costs nothing", function()
  newGame("6 9 5 8 10 10 2")
  W.bank:admin({ op = "fromHouse", acct = "d9", amount = 19840 }) -- leaves 160 for the house
  run(function(m)
    m:begin(bets(100)) -- reserves 150, so only 10 is free
    m:confirm(dealer(m, none))
    local data = m.st.round.data
    local pos = m.st.game.shoe.pos
    local a = m:ask({ acct = "d1", id = "extra", amount = 100, risk = 100, kind = "double", player = 1 })
    local reply = m:answer(a, function(_, ok) T.eq(ok, false) end)
    T.eq(reply.err, "over the house limit")
    T.eq(m.st.game.shoe.pos, pos); T.eq(#data.hand.players[1].hands[1].cards, 2)
    T.eq(m.st.players.d1.bets, { main = 100 }); T.eq(m:asks(), {})
    T.eq(bal("d1"), 4900)
  end)
end)

T.test("slow bank at the start: the round is called off and nothing is dealt", function()
  newGame(HAND)
  W.slow = true
  run(function(m)
    m:begin(bets(100, 40))
    T.eq(m:confirm(function() error("dealt", 0) end), "void")
    W.slow = nil
    m:returnBets(); drain(m)
  end)
  T.eq({ bal("d1"), bal("d2") }, { 5000, 5000 })
  T.eq(agree("void").st.game.shoe.pos, 1)
end)

T.test("extra bets are only allowed during a hand, from players in it", function()
  newGame(HAND)
  run(function(m)
    T.raises(function() m:ask({ acct = "d1", id = "extra", amount = 1, risk = 1 }) end, "no hand")
    m:begin(bets(100))
    m:confirm(dealer(m, none))
    T.raises(function() m:ask({ acct = "d2", id = "extra", amount = 1, risk = 1 }) end, "isn't in this hand")
  end)
end)

T.test("200 random hands with random crashes always match the bank", function()
  world()
  math.randomseed(31)
  local crashes, mid = 0, 0
  local function wild(hand)
    if hand.phase == "insurance" then return math.random() < 0.5 and "insure" or "no" end
    local o = B.options(hand)
    if o.split and math.random() < 0.8 then return "split" end
    if o.double and math.random() < 0.4 then return "double" end
    return math.random() < 0.5 and "hit" or "stand"
  end
  for n = 1, 200 do
    W.points = 0
    W.crashAt = math.random() < 0.7 and math.random(1, 60) or nil
    local crashed = run(function(m)
      local b1, b2 = math.min(bal("d1"), math.random(1, 60)), math.min(bal("d2"), math.random(1, 60))
      m:begin(bets(b1, b2))
      playOut(m, realRng, wild)
    end, function(m) playOut(m, realRng, wild) end)
    if crashed then
      crashes = crashes + 1
      if W.saved then
        mid = mid + 1
        T.eq(W.restart, W.saved, "hand " .. n)
      end
    end
    agree("hand " .. n)
    if bal("d1") < 300 or bal("d2") < 300 then break end
    if n % 10 == 0 then sleep(0) end
  end
  T.truthy(crashes > 60 and mid > 30, crashes .. " crashes, " .. mid .. " mid-hand")
end, { timeout = 200 })

os.queueEvent = realQueue
