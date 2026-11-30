-- Table money against a real bank ledger, with a crash before and after every
-- save and bank request.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Store = require("casino.lib.store")
local Ledger = require("casino.bank.ledger")
local Net = require("casino.lib.net")
local Money = require("casino.table.client")
local R = require("casino.games.roulette")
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
  W = { points = 0, draws = {}, results = {} }
  W.bank = Ledger.open("/w/bank")
  local b = W.bank
  b:admin({ op = "enroll", node = "5", role = "table", name = "T", key = KEY })
  b:admin({ op = "enroll", node = "6", role = "atm", name = "A", key = KEY })
  local seq = 0
  local function atm(op) seq = seq + 1; b:request("6", seq, op, textutils.serializeJSON(op)) end
  for _, a in ipairs({ "d1", "d2", "d9" }) do
    atm({ op = "openAccount", acct = a })
    atm({ op = "deposit", acct = a, amount = a == "d9" and (house or 5000) or 1000 })
  end
  b:admin({ op = "toHouse", acct = "d9", amount = house or 5000 })
end

local realSave = Store.save
local function boot()
  local client = Net.client({ bank = 1, key = KEY, path = "/w/outbox" })
  local function pump(self, tag)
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
  client.wait = function(self, tag, timeout)
    if timeout and W.slow then return nil end -- the bank doesn't answer in time
    return pump(self, tag)
  end
  return Money.open({ path = "/w/table", client = client, tbl = "T1", id = 1, confirm_s = 15 })
end

local function draw()
  W.draws[#W.draws + 1] = true
  return #W.draws == 1 and 17 or 0 -- a second draw would lose: easy to notice
end

local function bets()
  local list = { { seat = 1, acct = "d1", num = 1, stakes = { n17 = 10, red = 20 } },
    { seat = 2, acct = "d2", num = 2, stakes = { red = 50 } } }
  for _, b in ipairs(list) do b.total, b.risk = R.total(b.stakes), R.risk(b.stakes) end
  return list
end

local function finishRound(m)
  if m.st.round then
    if m.st.round.phase == "confirm" then
      local round = m:confirm(draw, R.payout)
      if not round then return end
    end
    W.results[#W.results + 1] = m.st.round.result
    m:submitPayouts()
    m:finish(function(game, round) game.last = round.result end)
  end
  while m:refundOne() do end
end

local function run(fn)
  Store.save = function(p, t)
    local mine = p == "/w/table" or p == "/w/outbox"
    if mine then point() end
    realSave(p, t)
    if mine then point() end
  end
  local ok, res = untilCrash(function() return fn(boot()) end)
  local crashed = ok == nil
  if crashed then
    W.crashAt, W.slow = nil, nil
    -- what was really on disk when it died (read from copies, so loading
    -- can't tidy up the real files before the restart does)
    fs.delete("/wcopy"); fs.copy("/w", "/wcopy")
    local st = Store.load("/wcopy/table")
    W.savedResult = st and st.round and st.round.result
    W.drawsBefore = #W.draws
    ok, res = untilCrash(function()
      local m = boot()
      m:dropUnsent()
      finishRound(m)
    end)
  end
  Store.save = realSave
  if not ok then error(res, 0) end
  return crashed
end

local function bal(a) return W.bank.s.accounts[a].bal end
local function tidy()
  T.eq(next(W.bank.s.pos), nil, "no stakes left at the bank")
  T.truthy(Ledger.totals(W.bank.s).ok)
  local m = boot()
  T.eq(m.st.round, nil); T.eq(m.st.late, {})
  T.eq(next(m.client.box.done), nil, "no forgotten replies")
  T.eq(#m.client.box.queue, 0)
end

T.test("a round pays winners, takes losing stakes and saves history", function()
  world()
  run(function(m) m:begin(bets()); finishRound(m) end)
  T.eq(bal("d1"), 1000 - 30 + 360); T.eq(bal("d2"), 950)
  T.eq(Store.load("/w/table").game.last, 17)
  tidy()
end)

T.test("crash at every point: one draw, and exact balances", function()
  local at, crashes, full, saved = 0, 0, 0, 0
  while true do
    at = at + 1
    world()
    W.crashAt = at
    local crashed = run(function(m) m:begin(bets()); finishRound(m) end)
    -- A draw that was never saved was never seen, so it may be drawn again.
    -- Once saved, it's never redrawn, shown differently or paid differently.
    if W.savedResult then
      saved = saved + 1
      T.eq(#W.draws, W.drawsBefore, "redrawn after saving, point " .. at)
      for _, r in ipairs(W.results) do T.eq(r, W.savedResult, "result changed, point " .. at) end
    end
    -- each wager either never happened or was settled in full for the result
    local result = W.results[#W.results]
    local win1 = result and 1000 - 30 + R.payout({ n17 = 10, red = 20 }, result)
    local win2 = result and 1000 - 50 + R.payout({ red = 50 }, result)
    T.truthy(bal("d1") == 1000 or bal("d1") == win1, "d1 " .. bal("d1") .. ", point " .. at)
    T.truthy(bal("d2") == 1000 or bal("d2") == win2, "d2 " .. bal("d2") .. ", point " .. at)
    if bal("d1") == win1 and bal("d2") == win2 then full = full + 1 end
    tidy()
    if not crashed then break end
    crashes = crashes + 1
  end
  T.truthy(crashes > 20 and full > 10 and saved > 5,
    crashes .. " crash points, " .. full .. " full rounds, " .. saved .. " with a saved result")
end, { timeout = 60 })

T.test("slow bank: wagers it approves late are refunded, at every crash point", function()
  local at, crashes = 0, 0
  while true do
    at = at + 1
    world()
    W.slow, W.crashAt = true, at
    local crashed = run(function(m)
      m:begin(bets())
      local round, out = m:confirm(draw, R.payout)
      T.eq(round, nil); T.eq(#out, 2); T.eq(out[1].late, true)
      T.truthy(m:isLate("d1"))
      W.slow = nil
      finishRound(m)
    end)
    if not crashed then
      T.eq(#W.draws, 0)
      T.eq(bal("d1"), 1000); T.eq(bal("d2"), 1000)
      tidy()
      break
    end
    -- after a crash, the wagers may be played or refunded, but never lost
    T.truthy(bal("d1") == 1000 or bal("d1") == 1330, "point " .. at)
    T.truthy(bal("d2") == 1000 or bal("d2") == 950, "point " .. at)
    tidy()
    crashes = crashes + 1
  end
  T.truthy(crashes > 20, crashes .. " crash points")
end, { timeout = 60 })

T.test("refused wagers sit out, and everyone else still plays", function()
  world(400) -- enough to cover seat 1's 330 and seat 2's 50, but not a third bet
  run(function(m)
    local list = bets()
    list[3] = { seat = 3, acct = "d1", num = 1, stakes = { n5 = 5 }, total = 5, risk = 175 }
    m:begin(list)
    local round, out = m:confirm(draw, R.payout)
    T.eq(#round.bets, 2)
    T.eq(out[1].bet.seat, 3); T.eq(out[1].err, "over the house limit")
    finishRound(m)
  end)
  tidy()
end)

T.test("a payout the bank refuses stops the table", function()
  world()
  run(function(m)
    m:begin(bets())
    m:confirm(draw, function() return 99999 end)
    m:submitPayouts()
    local ok, err = pcall(m.finish, m)
    T.eq(ok, false)
    T.contains(err, "HALT")
    T.truthy(m.st.round, "the round stays saved")
  end)
end)

os.queueEvent = realQueue
