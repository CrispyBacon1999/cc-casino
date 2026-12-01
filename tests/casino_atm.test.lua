-- ATM money handling against fake inventories and a real bank ledger, with a
-- simulated crash before and after every save, item move and bank request.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Store = require("casino.lib.store")
local Ledger = require("casino.bank.ledger")
local Net = require("casino.lib.net")
local Cashier = require("casino.atm.cashier")
local T = ccunit

local CUR = {
  { item = "m:iron", value = 1, payout = true }, { item = "m:gold", value = 5, payout = true },
  { item = "m:dia", value = 25, payout = true }, { item = "m:star", value = 500, payout = false },
}
local VALUE = { ["m:iron"] = 1, ["m:gold"] = 5, ["m:dia"] = 25, ["m:star"] = 500 }

-- Nothing reads screen events here. Left queued, they'd fill the 256-event
-- queue, and timer events would be dropped.
local realQueue = os.queueEvent
os.queueEvent = function(name, ...)
  if not tostring(name):find("^casino_") then return realQueue(name, ...) end
end

-- world: fake inventories (peripheral.call is replaced while it's in use)
local W
local realCall = peripheral.call
local CRASH = "simulated crash"

-- A place where the computer could die. A crash can't be caught, so this isn't
-- an error (pcall would hide it): the whole coroutine is abandoned instead.
local function point()
  W.points = W.points + 1
  if W.points == W.crashAt then coroutine.yield(CRASH) end
end

-- run fn until it returns (true, result), errors (false, error) or crashes (nil)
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

local function push(from, to, slot, limit)
  local src, dst = W.inv[from], W.inv[to]
  local item = src[slot]
  if not item then return 0 end
  local n = math.min(item.count, limit or 64)
  for s = 1, W.size[to] or 27 do
    if not dst[s] then
      dst[s] = { name = item.name, count = n, nbt = item.nbt }
      item.count = item.count - n
      if item.count == 0 then src[slot] = nil end
      return n
    end
  end
  return 0
end

local function fakeCall(name, method, ...)
  if not W or not W.inv[name] then return realCall(name, method, ...) end
  if W.down[name] then error("detached", 0) end
  if method == "list" then
    local out = {}
    for s, i in pairs(W.inv[name]) do out[s] = { name = i.name, count = i.count, nbt = i.nbt } end
    return out
  elseif method == "pushItems" then
    local to, slot, limit = ...
    point()
    local n = push(name, to, slot, limit)
    point()
    return n
  end
end

local KEY = ("K"):rep(24)
local function world(tray, vault)
  fs.delete("/a"); fs.makeDir("/a")
  W = { inv = { tray = tray, staging = {}, vault = vault }, down = {}, size = {}, points = 0 }
  W.bank = Ledger.open("/a/bank")
  W.bank:admin({ op = "enroll", node = "6", role = "atm", name = "ATM", key = KEY })
  W.bank:request("6", 1, { op = "openAccount", acct = "d1" }, "x")
  W.start = { seq = 1 }
end

local realSave = Store.save
local function boot()
  local client = Net.client({ bank = 1, key = KEY, path = "/a/outbox" })
  if client.box.seq < 1 then client.box.seq = 1; client:save() end
  -- stand-in for the network: deliver the queue to the real ledger right away
  client.wait = function(self, tag)
    while not self.box.done[tag] do
      local head = self.box.queue[1]
      point()
      local reply = W.bank:request("6", self.box.seq + 1, textutils.unserializeJSON(head.body), head.body)
      point() -- the bank applied it, but the reply was lost
      assert(reply.final, reply.err)
      self.box.seq = self.box.seq + 1
      self.box.done[head.tag] = reply
      table.remove(self.box.queue, 1)
      self:save()
    end
    return self.box.done[tag]
  end
  return Cashier.new({ path = "/a/atm", tray = "tray", staging = "staging", vault = "vault", currency = CUR, client = client })
end

local function worth(inv)
  local v = 0
  for _, i in pairs(inv) do if not i.nbt then v = v + (VALUE[i.name] or 0) * i.count end end
  return v
end

-- run fn(cashier); after each crash, restart and finish the saved transaction
local function run(fn)
  peripheral.call = fakeCall
  Store.save = function(p, t)
    local mine = p == "/a/atm" or p == "/a/outbox"
    if mine then point() end
    realSave(p, t)
    if mine then point() end
  end
  local ok, res = untilCrash(function() return fn(boot()) end)
  local crashed = ok == nil
  if crashed then
    W.crashAt = nil
    ok, res = untilCrash(function() return boot():resume() end)
  end
  Store.save = realSave
  peripheral.call = realCall
  if not ok then error(res, 0) end
  return res, crashed
end

local function bal() return W.bank.s.accounts.d1.bal end
local function tidy()
  T.eq(next(W.inv.staging), nil, "staging is empty")
  T.eq(W.bank.s.holds["6"], nil, "no hold left")
  T.eq(Store.load("/a/atm") and Store.load("/a/atm").tx, nil)
  T.truthy(Ledger.totals(W.bank.s).ok)
end
local function it(name, count, nbt) return { name = name, count = count, nbt = nbt } end

T.test("deposit: accepts plain currency, leaves everything else", function()
  world({ it("m:iron", 10), it("m:dirt", 5), it("m:dia", 2, "abc"), it("m:star", 1) }, {})
  local r = run(function(c) return c:deposit("d1") end)
  T.eq(r, { ok = true, msg = "Added 510 credits" })
  T.eq(bal(), 510); T.eq(worth(W.inv.vault), 510)
  T.eq(W.inv.tray[2].name, "m:dirt"); T.eq(W.inv.tray[3].nbt, "abc")
  tidy()
end)

T.test("deposit: nothing accepted, and an unknown card gets its items back", function()
  world({ it("m:dirt", 5) }, {})
  T.eq(run(function(c) return c:deposit("d1") end).ok, false)
  world({ it("m:dia", 5) }, {})
  T.contains(run(function(c) return c:deposit("d77") end).msg, "unknown card")
  T.eq(worth(W.inv.tray), 125); T.eq(worth(W.inv.vault), 0)
  tidy()
end)

T.test("deposit: items swapped between counting and moving are never credited", function()
  world({ it("m:dia", 5) }, {})
  local r = run(function(c)
    local list = c.list
    c.list = function(self, name, what)
      local l = list(self, name, what)
      if name == "tray" then W.inv.tray[1] = it("m:dirt", 5) end
      return l
    end
    return c:deposit("d1")
  end)
  T.eq(r.ok, false); T.eq(bal(), 0)
  T.eq(W.inv.tray[1].name, "m:dirt")
  tidy()
end)

T.test("deposit: crash at every point credits exactly what left the tray", function()
  local at, crashes = 0, 0
  while true do
    at = at + 1
    world({ it("m:iron", 10), it("m:gold", 4), it("m:dia", 2) }, {})
    W.crashAt = at
    local _, crashed = run(function(c) return c:deposit("d1") end)
    if not crashed then break end
    crashes = crashes + 1
    T.eq(worth(W.inv.tray) + bal(), 80, "crash point " .. at)
    T.eq(worth(W.inv.vault), bal(), "crash point " .. at)
    tidy()
  end
  T.truthy(crashes > 15, crashes .. " crash points")
end, { timeout = 60 })

local function funded(vault)
  world({ it("m:dia", 40) }, {})
  run(function(c) return c:deposit("d1") end)
  W.inv.vault, W.inv.tray, W.points = vault, {}, 0
end

T.test("cash-out: crash at every point pays exactly what is charged", function()
  local at, crashes = 0, 0
  while true do
    at = at + 1
    funded({ it("m:dia", 3), it("m:gold", 10), it("m:iron", 20) })
    local before = worth(W.inv.vault)
    W.crashAt = at
    local _, crashed = run(function(c)
      local n, pick = c:plan(93, c:stock())
      T.eq(n, 93)
      return c:cashout("d1", n, pick)
    end)
    local paid = worth(W.inv.tray)
    T.eq(1000 - bal(), paid, "crash point " .. at)
    T.eq(worth(W.inv.vault), before - paid, "crash point " .. at)
    tidy()
    if not crashed then T.eq(paid, 93) break end
    crashes = crashes + 1
  end
  T.truthy(crashes > 15, crashes .. " crash points")
end, { timeout = 60 })

T.test("cash-out: refused by the bank moves nothing", function()
  funded({ it("m:dia", 99) })
  local r = run(function(c) return c:cashout("d1", 1025, { ["m:dia"] = 41 }) end)
  T.contains(r.msg, "not enough credits")
  T.eq(worth(W.inv.vault), 99 * 25); T.eq(bal(), 1000)
  tidy()
end)

T.test("cash-out: pays only what the vault still has", function()
  funded({ it("m:dia", 4) })
  local r = run(function(c) return c:cashout("d1", 250, { ["m:dia"] = 10 }) end)
  T.contains(r.msg, "Paid 100")
  T.eq(bal(), 900)
  funded({})
  T.eq(run(function(c) return c:cashout("d1", 250, { ["m:dia"] = 10 }) end).ok, false)
  T.eq(bal(), 1000)
  tidy()
end)

T.test("a full tray or a missing chest waits instead of losing anything", function()
  funded({ it("m:dia", 4) })
  W.size.tray = 1
  W.inv.tray = { it("m:dirt", 1) }
  local waited
  local realSleep = sleep
  sleep = function(...) -- the player empties the tray while the ATM waits
    waited = true
    T.eq(worth(W.inv.staging), 100)
    W.inv.tray = {}
    return realSleep(0)
  end
  local ok, err = pcall(run, function(c) return c:cashout("d1", 100, { ["m:dia"] = 4 }) end)
  T.truthy(ok, tostring(err)); T.truthy(waited)
  T.eq(worth(W.inv.tray), 100); T.eq(bal(), 900)
  tidy()

  funded({})
  W.inv.tray = { it("m:gold", 2) }
  W.down.staging = true
  waited = false
  sleep = function() waited = true; W.down.staging = nil; return realSleep(0) end
  ok, err = pcall(run, function(c) return c:deposit("d1") end)
  sleep = realSleep
  T.truthy(ok, tostring(err)); T.truthy(waited)
  T.eq(worth(W.inv.tray) + bal(), 1010)
  tidy()
end, { timeout = 10 })

T.test("choosing items: largest first, other combinations, and closest below", function()
  world({}, {})
  local c = boot()
  local function plan(n, stock) local total, pick = c:plan(n, stock) return { total, pick } end
  T.eq(plan(93, { ["m:dia"] = 9, ["m:gold"] = 9, ["m:iron"] = 9 }), { 93, { ["m:dia"] = 3, ["m:gold"] = 3, ["m:iron"] = 3 } })
  T.eq(plan(12, { ["m:gold"] = 9 }), { 10, { ["m:gold"] = 2 } })
  T.eq(plan(500, { ["m:star"] = 5 }), { 0, {} }) -- deposits only
  T.eq(plan(4, { ["m:dia"] = 5 }), { 0, {} })
  -- largest first (25 + nothing) would miss an exact 30 made of tens
  local odd = Cashier.new({ path = "/a/odd", client = {}, currency = {
    { item = "a:a", value = 25, payout = true }, { item = "a:b", value = 10, payout = true } } })
  local total, pick = odd:plan(30, { ["a:a"] = 5, ["a:b"] = 5 })
  T.eq({ total, pick }, { 30, { ["a:b"] = 3 } })
  -- amounts go up in fives, but less than 10 can't be paid
  T.eq({ odd.unit, odd.minimum, odd:whole(34), odd:whole(4) }, { 5, 10, 30, 0 })
  T.eq({ c.unit, c.minimum, c:whole(93) }, { 1, 1, 93 })
  local dia = Cashier.new({ path = "/a/dia", client = {}, currency = {
    { item = "a:a", value = 100, payout = true }, { item = "a:b", value = 7, payout = false } } })
  T.eq({ dia.unit, dia.minimum, dia:whole(550) }, { 100, 100, 500 }, "deposit-only items don't count")
  local none = Cashier.new({ path = "/a/none", client = {}, currency = { { item = "a:a", value = 9, payout = false } } })
  T.eq({ none.unit, none.minimum, none:whole(12) }, { 1, 0, 12 })
  local t0 = os.clock()
  odd:plan(999999, { ["a:a"] = 100000, ["a:b"] = 100000 })
  T.truthy(os.clock() - t0 < 2)
end)

os.queueEvent = realQueue
