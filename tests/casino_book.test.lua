-- Bets that stay up: the table's saved bets against a real bank ledger, with a
-- crash before and after every save and bank request.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Store = require("casino.lib.store")
local Ledger = require("casino.bank.ledger")
local Net = require("casino.lib.net")
local Book = require("casino.table.book")
local C = require("casino.games.craps")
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
  W = { points = 0, dice = {}, shown = {} }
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
  return Book.open({ path = "/w/table", client = client, tbl = "T1", id = 1, confirm_s = 15 })
end

local function drain(m) while m:finishOne() do end end

-- draw dice from W.dice, or at random
local function roller(m)
  return function(st)
    local d = table.remove(W.dice, 1) or { math.random(6), math.random(6) }
    local before = st.point
    local after = C.nextPoint(before, d[1] + d[2])
    local results, accts = {}, {}
    for a in pairs(st.players) do accts[#accts + 1] = a end
    for _, a in ipairs(accts) do
      local r = C.roll(st.players[a].bets, before, d[1], d[2])
      results[a] = { won = r.won, lost = r.lost }
      m:settle(a, r.credit, r.left, C.risk(r.left, after))
    end
    st.point = after
    return { dice = d, results = results }
  end
end

local function bet(m, seat, acct, add)
  local p = m.st.players[acct]
  local merged = {}
  for id, s in pairs(p and p.bets or {}) do merged[id] = s end
  for id, s in pairs(add) do
    assert(not C.canAdd(merged, id, s, m.st.point), id)
    merged[id] = (merged[id] or 0) + s
  end
  return { seat = seat, acct = acct, num = seat, add = add, total = C.total(add),
    risk = math.max(0, C.risk(merged, m.st.point) - (p and p.risk or 0)) }
end

local function closeRound(m) -- what the game does with a round, new or saved
  local r = m.st.round
  if not r then return end
  if r.phase == "confirm" and m:confirm(roller(m)) == "none" then return end
  r = m.st.round
  if r.phase == "void" then return m:returnBets() end
  W.shown[#W.shown + 1] = { r.id, r.data.dice[1] * 10 + r.data.dice[2] }
  drain(m)
  m:finish()
end

-- run fn(book). After a crash, restart the way the game does, then carry on
-- with after(book) if there is one.
local function run(fn, after)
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
    fs.delete("/wcopy"); fs.copy("/w", "/wcopy")
    local st = Store.load("/wcopy/table")
    local r = st and st.round
    W.saved = r and r.phase == "drawn" and { r.id, r.data.dice[1] * 10 + r.data.dice[2] }
    local before = #W.shown
    ok, res = untilCrash(function()
      local m = boot()
      if m.st.round and m.st.round.phase == "confirm" then m:void() end
      closeRound(m)
      drain(m)
      if after then after(m) end
    end)
    if W.saved then W.sawSaved = W.shown[before + 1] end
  end
  Store.save = realSave
  if not ok then error(res, 0) end
  return crashed
end

-- the table and the bank must agree exactly, and no money may be missing
local function agree(what)
  local m = boot()
  T.eq(#m.st.ops, 0, what); T.eq(m.st.round, nil, what)
  T.eq(#m.client.box.queue, 0, what)
  T.eq(next(m.client.box.done), nil, what)
  local bank = {}
  for _, p in pairs(W.bank.s.pos) do bank[p.acct] = { p.stake, p.risk } end
  local mine = {}
  for a, p in pairs(m.st.players) do mine[a] = { C.total(p.bets), p.risk } end
  T.eq(mine, bank, what)
  T.truthy(Ledger.totals(W.bank.s).ok, what)
  return m
end
local function bal(a) return W.bank.s.accounts[a].bal end

T.test("bets stay up between rolls, and the bank always agrees", function()
  world()
  W.dice = { { 2, 4 }, { 4, 4 }, { 3, 3 } } -- point 6, then 8, then 6 the hard way
  run(function(m)
    m:begin({ bet(m, 1, "d1", { pass = 10, place8 = 12 }), bet(m, 2, "d2", { dont = 20 }) })
    closeRound(m)
    T.eq(m.st.point, 6); T.eq(m.st.players.d1.bets, { pass = 10, place8 = 12 })
    m:begin({ bet(m, 1, "d1", { passodds = 50, hard6 = 5 }) })
    closeRound(m)
    T.eq(bal("d1"), 5000 - 22 - 55 + 14)
    m:begin({}) -- only older bets
    closeRound(m)
    T.eq(m.st.point, nil)
    T.eq(m.st.players.d1.bets, { place8 = 12, hard6 = 5 }); T.eq(m.st.players.d2, nil)
  end)
  T.eq(bal("d1"), 5000 - 22 - 55 + 14 + 20 + 110 + 45); T.eq(bal("d2"), 4980)
  agree()
end)

T.test("taking bets down returns exactly their stakes, in order with a roll", function()
  world()
  W.dice = { { 2, 4 }, { 6, 2 } }
  run(function(m)
    m:begin({ bet(m, 1, "d1", { pass = 10, place8 = 12, place5 = 10 }) })
    closeRound(m)
    local back = m:takeDown("d1", { "place8" }, function(left) return C.risk(left, m.st.point) end)
    T.eq(back, 12)
    m:begin({}) -- starts right away, before the bank has answered
    closeRound(m) -- an 8: the place bet that came down doesn't win
    T.eq(m:takeDown("d1", { "field" }, function() return 0 end), 0)
  end)
  T.eq(bal("d1"), 5000 - 32 + 12)
  local m = agree()
  T.eq(m.st.players.d1.bets, { pass = 10, place5 = 10 })
end)

T.test("a refused bet leaves that player's older bets playing", function()
  world(400)
  W.dice = { { 2, 4 }, { 3, 2 } }
  run(function(m)
    m:begin({ bet(m, 1, "d1", { pass = 10 }) })
    closeRound(m)
    m:begin({ bet(m, 1, "d1", { twelve = 50 }) }) -- could win 1,500
    local what, refused = m:confirm(roller(m))
    T.eq(what, "drawn"); T.eq(refused[1].err, "over the house limit")
    drain(m); m:finish()
    T.eq(m.st.players.d1.bets, { pass = 10 })
    m:begin({ bet(m, 2, "d2", { twelve = 50 }) })
  end)
  T.eq(bal("d1"), 4990)
end)

T.test("if every bet is refused and none are up, nothing is drawn", function()
  world(10)
  run(function(m)
    m:begin({ bet(m, 1, "d1", { twelve = 50 }) })
    T.eq(m:confirm(function() error("drew", 0) end), "none")
  end)
  T.eq(bal("d1"), 5000)
  agree()
end)

T.test("crash at every point of three rolls: bets and balances always match", function()
  local at, crashes, saved = 0, 0, 0
  while true do
    at = at + 1
    world()
    W.dice = { { 2, 4 }, { 4, 4 }, { 3, 4 } }
    W.crashAt = at
    local crashed = run(function(m)
      m:begin({ bet(m, 1, "d1", { pass = 10, place8 = 12 }), bet(m, 2, "d2", { dont = 20, field = 5 }) })
      closeRound(m)
      m:begin({ bet(m, 1, "d1", { passodds = 50, come = 10 }) })
      closeRound(m)
      m:takeDown("d1", { "place8" }, function(left) return C.risk(left, m.st.point) end)
      m:begin({})
      closeRound(m)
    end)
    local m = agree("point " .. at)
    if W.saved then
      saved = saved + 1
      T.eq(W.sawSaved, W.saved, "a saved roll changed, point " .. at)
    end
    -- no roll is ever played twice
    local ids = {}
    for _, s in ipairs(W.shown) do
      T.truthy(ids[s[1]] == nil or ids[s[1]] == s[2], "point " .. at)
      ids[s[1]] = s[2]
    end
    -- credits on cards, in bets and with the house never change in total
    local up = 0
    for _, p in pairs(m.st.players) do up = up + C.total(p.bets) end
    T.eq(bal("d1") + bal("d2") + up + W.bank.s.house, 30000, "point " .. at)
    if not crashed then
      T.eq(bal("d1"), 5000 - 22 - 60 + 14 + 12 ); T.eq(bal("d2"), 4995 + 20)
      break
    end
    crashes = crashes + 1
  end
  T.truthy(crashes > 60 and saved > 10, crashes .. " crash points, " .. saved .. " with a saved roll")
end, { timeout = 120 })

T.test("slow bank: new bets come back and older ones are untouched, at every crash point", function()
  local at, crashes = 0, 0
  while true do
    at = at + 1
    world()
    W.dice = { { 2, 4 } }
    run(function(m) m:begin({ bet(m, 1, "d1", { pass = 10, place8 = 12 }) }); closeRound(m) end)
    W.points, W.crashAt, W.slow = 0, at, true
    local crashed = run(function(m)
      m:begin({ bet(m, 1, "d1", { passodds = 50 }), bet(m, 2, "d2", { come = 30 }) })
      T.eq(m:confirm(function() error("drew", 0) end), "void")
      W.slow = nil
      m:returnBets()
      drain(m)
    end)
    local m = agree("point " .. at)
    T.eq(bal("d1"), 4978, "point " .. at); T.eq(bal("d2"), 5000, "point " .. at)
    T.eq(m.st.players.d1.bets, { pass = 10, place8 = 12 }); T.eq(m.st.players.d2, nil)
    T.eq(m.st.point, 6)
    if not crashed then break end
    crashes = crashes + 1
  end
  T.truthy(crashes > 20, crashes .. " crash points")
end, { timeout = 120 })

T.test("250 random rounds with random crashes and slow spells always match the bank", function()
  world(2000000)
  math.randomseed(11)
  local ids = {}
  for id in pairs(C.bets) do ids[#ids + 1] = id end
  table.sort(ids)
  local crashes, voids = 0, 0
  for round = 1, 250 do
    W.points, W.slow = 0, math.random() < 0.15 or nil
    W.crashAt = math.random() < 0.6 and math.random(1, 45) or nil
    local crashed = run(function(m)
      drain(m)
      if m.st.players.d1 and math.random() < 0.3 then
        local list = {}
        for id in pairs(m.st.players.d1.bets) do
          if not C.canRemove(m.st.players.d1.bets, id, m.st.point) then
            list = C.removeWith(m.st.players.d1.bets, id)
            break
          end
        end
        m:takeDown("d1", list, function(left) return C.risk(left, m.st.point) end)
      end
      local list = {}
      for seat, acct in ipairs({ "d1", "d2" }) do
        local add, merged = {}, {}
        for id, s in pairs(m.st.players[acct] and m.st.players[acct].bets or {}) do merged[id] = s end
        for _ = 1, 3 do
          local id, n = ids[math.random(#ids)], math.random(1, 10)
          if not C.canAdd(merged, id, n, m.st.point) then
            merged[id] = (merged[id] or 0) + n
            add[id] = (add[id] or 0) + n
          end
        end
        if next(add) and C.total(add) <= bal(acct) then
          local p = m.st.players[acct]
          list[#list + 1] = { seat = seat, acct = acct, num = seat, add = add, total = C.total(add),
            risk = math.max(0, C.risk(merged, m.st.point) - (p and p.risk or 0)) }
        end
      end
      m:begin(list)
      local what = m:confirm(roller(m))
      W.slow = nil
      if what == "void" then
        voids = voids + 1
        m:returnBets()
      elseif what == "drawn" then
        closeRound(m)
      end
      drain(m)
    end)
    if crashed then crashes = crashes + 1 end
    agree("round " .. round)
    if round % 10 == 0 then sleep(0) end
  end
  T.truthy(crashes > 60 and voids > 5, crashes .. " crashes, " .. voids .. " called off")
end, { timeout = 200 })

T.test("a payment the bank refuses stops the table, and the round stays saved", function()
  world()
  W.dice = { { 3, 4 } }
  run(function(m)
    m:begin({ bet(m, 1, "d1", { pass = 10 }) })
    m:confirm(function(st) m:settle("d1", 99999, {}, 0) return { dice = { 1, 1 } } end)
    local ok, err = pcall(m.finishOne, m)
    T.eq(ok, false); T.contains(err, "HALT")
    T.truthy(m.st.round)
    T.raises(function() m:void() end, "can't be called off")
  end)
end)

os.queueEvent = realQueue
