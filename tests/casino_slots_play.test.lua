-- The real table code and slot machine rounds, with stand-in cards and bank.
-- Needs monitors "slot" (1x2 blocks) and "seat1" (any size).
package.path = "/?.lua;/?/init.lua;" .. package.path
local Runtime = require("casino.table.runtime")
local Rng = require("casino.lib.rng")
local S = require("casino.games.slots")
local V = require("casino.views.slots")
local Theme = require("casino.themes.slots")
local T = ccunit

-- a small scheduler: run the table's tasks beside the test body
local call, hasType = peripheral.call, peripheral.hasType
local cards, sounds, speakerBroken, monitorGone
peripheral.hasType = function(n, t)
  if tostring(n):find("^drv") then return t == "drive" end
  return hasType(n, t)
end
peripheral.call = function(n, m, ...)
  n = tostring(n)
  local i = tonumber(n:match("^drv(%d)"))
  if i then
    if m == "isDiskPresent" then return cards[i] ~= nil end
    if m == "getDiskID" then return cards[i] end
    if m == "ejectDisk" then cards[i] = nil; os.queueEvent("disk_eject", n) end
    return nil
  end
  if n:find("^spk") then
    if speakerBroken then error("detached", 0) end
    sounds[#sounds + 1] = { n, m, ... }
    return true
  end
  return call(n, m, ...)
end
local realWrap = peripheral.wrap
peripheral.wrap = function(n)
  if n == monitorGone then return nil end
  return realWrap(n)
end

local B -- stand-in bank
local function newBank()
  B = { bal = { d1 = 1000, d2 = 1000, d3 = 1000 }, up = true, done = {}, queue = {}, settles = 0, refuse = nil }
  local c = { box = B }
  function c:online() return B.up end
  function c:call(b)
    sleep(0)
    if not B.up then return nil end
    if b.op ~= "balance" then return { ok = true } end
    local n = B.bal[b.acct]
    return n and { ok = true, bal = n } or { ok = false, err = "unknown card" }
  end
  function c:status(tag)
    if B.done[tag] then return "done", B.done[tag] end
    for _, q in ipairs(B.queue) do if q.tag == tag then return "queued" end end
  end
  function c:submit(tag, op)
    if not self:status(tag) then table.insert(B.queue, { tag = tag, op = op }) end
  end
  function c:pump()
    while B.up and B.queue[1] do
      local q = table.remove(B.queue, 1)
      local op, ok, err = q.op, true, nil
      if op.op == "wager" then
        if B.refuse then ok, err = false, B.refuse else B.bal[op.acct] = B.bal[op.acct] - op.amount end
      else
        B.bal[op.acct] = B.bal[op.acct] + op.credit
        B.settles = B.settles + 1
      end
      B.done[q.tag] = { final = true, ok = ok, err = err, bal = B.bal[op.acct] }
    end
  end
  function c:wait(tag, timeout)
    local stop = timeout and os.clock() + timeout
    while true do
      self:pump()
      if B.done[tag] then return B.done[tag] end
      if stop and os.clock() >= stop then return nil end
      sleep(0.05)
    end
  end
  function c:ack(tag) B.done[tag] = nil end
  B.client = c
end

local t
local CFG = { chips = { 1, 5, 25, 100, 500 }, bettingTime = 20, confirmTime = 5, sounds = {} }
local OPEN = { open = true, min = 1, max = 100, volume = 1, muted = false, reduced = false }
local realPlay = S.play
local plays -- how many times a result was drawn

-- Every round has this result, or a real one if it's nil.
local function results(r)
  plays = 0
  S.play = function(...)
    plays = plays + 1
    return r and textutils.unserialize(textutils.serialize(r, { allow_repetitions = true })) or realPlay(...)
  end
end

local function newTable(machine, keep, o)
  o = o or {}
  if not keep then
    fs.delete("/casino_data"); fs.makeDir("/casino_data")
    cards, sounds, speakerBroken, monitorGone = {}, {}, false, nil
    newBank()
    results(nil)
  end
  local id = o.id or 1
  local tbl = Runtime.newTable({ id = id, name = "Slots " .. id, game = "slots", machine = machine, speaker = "spk" .. id,
    seats = { { monitor = o.monitor or "slot", drive = "drv" .. id } } },
    { cfg = CFG, client = B.client, rng = Rng.fromSecret("slots") })
  tbl:newSettings(OPEN)
  return tbl
end

-- a real round that does what a test needs
local function findRound(id, want)
  local m = S.load(id)
  local rng = { int = function(_, n) return math.random(1, n) end, shuffle = function(_, list)
    for i = #list, 2, -1 do
      local j = math.random(1, i)
      list[i], list[j] = list[j], list[i]
    end
    return list
  end }
  for i = 1, 20000 do
    local r = realPlay(m, rng)
    if want(r) then return r end
    if i % 200 == 0 then sleep(0) end
  end
  error("no round like that", 0)
end
local function has(r, kind, mode)
  for _, st in ipairs(r.steps) do
    if st.kind == kind and (not mode or st.mode == mode) then return true end
  end
  return false
end

local function tasks(tbl)
  return { function() tbl:render() end, function() tbl:ui() end, function() tbl:lookups() end,
    function() tbl:refunds() end, function() tbl:ticker() end, function() tbl.sound:run() end,
    function() tbl.play:run() end }
end
local function play(body, other)
  local failed
  local all = tasks(t)
  for _, f in ipairs(other and tasks(other) or {}) do all[#all + 1] = f end
  all[#all + 1] = function()
    local ok, err = pcall(body)
    if not ok then failed = err end
  end
  parallel.waitForAny(table.unpack(all))
  if failed then error(failed, 0) end
end

local function untilTrue(what, fn, seconds)
  local stop = os.clock() + (seconds or 10)
  while not fn() do
    if os.clock() > stop then error("timed out waiting for: " .. what .. " (phase " .. t.play.phase .. ")", 0) end
    sleep(0.05)
  end
end
local function phase(p, s) untilTrue("phase " .. p, function() return t.play.phase == p end, s or 30) end
local function done(s) untilTrue("the round to end", function() return t.play:idle() end, s or 30) end
local function insert(id)
  cards[1] = id
  os.queueEvent("disk", "drv1")
  untilTrue("balance", function() return t.seats[1].acct ~= nil end)
end
local function remove()
  cards[1] = nil
  os.queueEvent("disk_eject", "drv1")
  untilTrue("card removed", function() return t.seats[1].card == nil end)
end
local function tap(x, y)
  local s = t.seats[1].screen
  os.queueEvent("monitor_touch", s.name, x + s.ox, y + s.oy)
end
local function button(id)
  local found
  untilTrue("button " .. id, function()
    for _, b in ipairs(t.seats[1].screen.buttons) do if b.id == id then found = b end end
    return found and not t.seats[1].dirty
  end, 3)
  return found
end
local function press(id)
  local b = button(id)
  tap(b.x + 1, b.y + 1)
  sleep(0.15)
end
local function screenText()
  local c, rows = t.seats[1].screen.canvas, {}
  for y = 1, c and c.h or 0 do rows[y] = table.concat(c.ch[y]) end
  return table.concat(rows, "\n")
end
local function shows(text, seconds)
  local ok = pcall(untilTrue, text, function() return screenText():find(text, 1, true) end, seconds or 2)
  if not ok then error(("the screen doesn't show %q:\n%s"):format(text, screenText()), 2) end
end
local function heard(n)
  local c = 0
  for _, s in ipairs(sounds) do if s[3] == n then c = c + 1 end end
  return c
end

T.test("on a 1x2 monitor: bets, pays pages and a real spin", function()
  t = newTable("thunder")
  T.eq({ t.seats[1].screen:ready(), t.seats[1].screen.o.scale }, { true, 0.5 })
  T.eq({ peripheral.call("slot", "getSize") }, { V.SEAT_W, V.SEAT_H })
  play(function()
    phase("betting"); shows("Insert your"); insert(1)
    shows("TOUCH SPIN"); shows("1,000")
    local function bet() return S.bet(t.play.m, (t.play:betLevel())) end
    T.eq(bet(), 10)
    press("less"); T.contains(t.seats[1].toast, "smallest"); shows("That's the"); shows("smallest bet")
    for _ = 1, 4 do press("more") end
    T.eq(bet(), 100)
    press("more"); T.contains(t.seats[1].toast, "largest"); T.eq(bet(), 100)
    press("less"); T.eq(bet(), 50)
    press("pays"); shows("PAYS 1 of 4"); shows("5: 2,500") -- five wilds at this bet
    for i = 2, 4 do press("next"); shows("PAYS " .. i .. " of 4") end
    press("next"); shows("PAYS 1 of 4")
    press("back")
    press("spin")
    phase("play"); shows("950")
    T.eq(t.play:idle(), false)
    local r = t.money.st.round
    T.eq({ r.bets[1].total, r.bets[1].risk }, { 50, 499 * 50 })
    local paid = r.bets[1].paid
    T.eq(paid, r.result.coins * 5)
    done(150)
    T.eq(B.bal.d1, 950 + paid); T.eq(t.seats[1].acct.bal, 950 + paid)
    T.eq({ plays, B.settles }, { 1, 1 })
    shows(paid > 0 and "WIN " .. paid or "SPIN AGAIN?", 3)
    T.eq(bet(), 50) -- the bet stays the same for the next spin
  end)
end, { timeout = 200 })

T.test("touching SPIN several times only makes one bet", function()
  t = newTable("cherry")
  results(findRound("cherry", function(r) return r.coins == 0 end))
  play(function()
    phase("betting"); insert(1)
    local b = button("spin")
    for _ = 1, 6 do tap(b.x + 1, b.y + 1) end
    phase("play")
    for _ = 1, 3 do tap(b.x + 1, b.y + 1); sleep(0.1) end
    tap(2, 18) -- the bet can't change now either
    done(); sleep(1)
    T.eq({ plays, B.settles, B.bal.d1 }, { 1, 1, 999 })
  end)
end, { timeout = 60 })

T.test("free spins: shown one at a time, and the balance only changes at the end", function()
  t = newTable("thunder")
  local r = findRound("thunder", function(r)
    return has(r, "spin", "free") and r.coins > 10 and #r.steps < 12
  end)
  results(r)
  play(function()
    phase("betting"); insert(1)
    press("spin"); phase("play")
    shows("FREE SPINS", 20)
    local seen, lastWin, checked = {}, 0, 0
    untilTrue("the end", function()
      local round = t.money.st.round
      local steps = round and round.phase == "drawn" and round.result.steps
      -- until the very last reels stop
      if steps and (t.play.step ~= steps[#steps] or t.play.start) then
        T.eq(t.seats[1].acct.bal, 990, "the balance gave away the result")
        checked = checked + 1
      end
      if t.play.phase == "play" then
        T.truthy(t.play.win >= lastWin); lastWin = t.play.win
        local left = t.play.step.mode == "free" and t.play.step.left
        if left then seen[left] = true end
      end
      return t.play:idle()
    end, 150)
    T.eq(lastWin, r.coins)
    T.truthy(checked > 50, checked)
    for _, st in ipairs(r.steps) do if st.mode == "free" then T.truthy(seen[st.left], st.left) end end
    T.eq({ B.bal.d1, t.seats[1].acct.bal, B.settles }, { 990 + r.coins, 990 + r.coins, 1 })
  end)
end, { timeout = 250 })

T.test("a bolt changes the reels only after they've landed", function()
  t = newTable("thunder")
  local r = findRound("thunder", function(r) return #r.steps == 1 and r.steps[1].effect == "bolt" end)
  results(r)
  play(function()
    phase("betting"); insert(1); sounds = {}
    press("spin"); phase("play")
    untilTrue("reels to land", function() return t.play.start == nil end)
    T.eq(t.play.before, true)
    T.eq(heard("minecraft:entity.lightning_bolt.thunder"), 0)
    untilTrue("the bolt", function() return t.play.before == nil end)
    sleep(0.3)
    T.eq(heard("minecraft:entity.lightning_bolt.thunder"), 1)
    done()
  end)
end, { timeout = 60 })

T.test("stampede: the banner stays up, and held cells stay lit", function()
  t = newTable("plains")
  local r = findRound("plains", function(r) return has(r, "respin") and not has(r, "pick") end)
  results(r)
  play(function()
    phase("betting"); insert(1); sounds = {}
    press("spin")
    shows("STAMPEDE!", 10)
    untilTrue("a respin", function() return t.play.step.kind == "respin" end)
    T.eq(t.play.banner, "STAMPEDE!"); shows("RESPINNING")
    T.truthy(heard("didgeridoo") > 0)
    done(60)
    T.eq(B.bal.d1, 990 + r.coins)
    T.eq(t.play.banner, nil)
  end)
end, { timeout = 100 })

T.test("pick bonus: each box once, in the saved order, then shows the rest", function()
  t = newTable("plains")
  local r = findRound("plains", function(r) return has(r, "pick") and not has(r, "respin") end)
  results(r)
  local step
  for _, st in ipairs(r.steps) do if st.kind == "pick" then step = st end end
  play(function()
    phase("betting"); insert(1)
    press("spin")
    shows("PICK 3 MORE", 15)
    press("box7"); T.eq(t.play.pick.opened, { 7 }); shows("WIN " .. step.prizes[1].coins)
    press("box7"); T.eq(t.play.pick.opened, { 7 })
    press("box1"); shows("PICK 1 MORE")
    T.eq(t.play.phase, "play")
    press("box9")
    T.eq(t.play.pick.opened, { 7, 1, 9 }); shows("WIN " .. step.pay); shows("BONUS WON")
    untilTrue("the other boxes", function() return t.play.pick and t.play.pick.done end)
    press("box2"); T.eq(#t.play.pick.opened, 3)
    done()
    T.eq({ B.bal.d1, B.settles }, { 990 + r.coins, 1 })
  end)
end, { timeout = 100 })

T.test("pick bonus: boxes open by themselves for a player who waits or leaves", function()
  local r = findRound("plains", function(r) return has(r, "pick") and not has(r, "respin") end)
  for _, leave in ipairs({ false, true }) do
    t = newTable("plains")
    results(r)
    play(function()
      phase("betting"); insert(1)
      press("spin")
      shows("PICK 3 MORE", 15)
      if leave then
        remove()
        shows("MACHINE IN USE")
        cards[1] = 2; os.queueEvent("disk", "drv1")
        tap(2, 5) -- the next player can't touch the boxes
        sleep(0.2)
        shows("MACHINE IN USE")
        done(15) -- no long wait for a player who's gone
      else
        done(100)
      end
      T.eq({ B.bal.d1, B.bal.d2, B.settles }, { 990 + r.coins, 1000, 1 })
      if leave then T.eq({ t.play.win, t.play.glow }, { 0 }) end -- the next player doesn't see that win
    end)
  end
end, { timeout = 250 })

T.test("taking the card out mid-spin: that card is paid, and the next player waits", function()
  t = newTable("cherry")
  local r = findRound("cherry", function(r) return r.coins >= 10 end)
  results(r)
  play(function()
    phase("betting"); insert(1)
    press("spin"); phase("play")
    press("eject"); T.eq(cards[1], nil)
    untilTrue("card removed", function() return t.seats[1].card == nil end)
    shows("MACHINE IN USE")
    cards[1] = 2; os.queueEvent("disk", "drv1")
    untilTrue("the next card", function() return t.seats[1].card and t.seats[1].card.id == "d2" end)
    T.eq(t.play:idle(), false); shows("MACHINE IN USE")
    done()
    T.eq({ B.bal.d1, B.bal.d2 }, { 999 + r.coins, 1000 })
    shows("1,000", 3); T.eq(t.seats[1].acct.bal, 1000); shows("SPIN")
  end)
end, { timeout = 60 })

T.test("a swapped card can't be charged for the old card's spin, even without an event", function()
  t = newTable("cherry")
  play(function()
    phase("betting"); insert(1)
    local b = button("spin")
    cards[1] = 2 -- swapped; no event has arrived yet
    tap(b.x + 1, b.y + 1); sleep(0.5)
    T.eq({ t.seats[1].card.id, t.play.phase, plays }, { "d2", "betting", 0 })
    untilTrue("balance", function() return t.seats[1].acct ~= nil end)
    -- and again, just after the touch is accepted
    local read = t.readCard
    local swapped = false
    t.readCard = function(self, seat, quiet)
      if t.play.want and not swapped then swapped, cards[1] = true, 3 end
      return read(self, seat, quiet)
    end
    press("spin"); sleep(0.5)
    T.eq({ swapped, t.seats[1].card.id, plays }, { true, "d3", 0 })
  end)
  T.eq(B.bal, { d1 = 1000, d2 = 1000, d3 = 1000 })
end, { timeout = 60 })

T.test("refused spins: credits, house funds, closed, limits and unknown cards", function()
  t = newTable("thunder")
  play(function()
    phase("betting")
    cards[1] = 77; os.queueEvent("disk", "drv1")
    shows("This card isn't"); shows("active"); press("eject"); T.eq(cards[1], nil)
    untilTrue("card removed", function() return t.seats[1].card == nil end)
    B.bal.d1 = 9
    insert(1); press("spin"); T.eq(t.seats[1].toast, "Not enough credits"); T.eq(plays, 0)
    remove(); B.bal.d1 = 1000; insert(1)
    B.refuse = "over the house limit"
    press("spin"); untilTrue("refusal", function() return (t.seats[1].toast or ""):find("Too big") end)
    shows("Too big for the"); shows("house. Bet less")
    done(); T.eq({ plays, B.settles, B.bal.d1 }, { 0, 0, 1000 })
    B.refuse = nil
    t:newSettings({ open = false, min = 1, max = 100 }); sleep(0.7)
    t.seats[1].toast = nil; t:dirty(); shows("closed")
    press("spin"); T.eq(plays, 0)
    t:newSettings({ open = true, min = 1, max = 9 }); sleep(0.7)
    t.seats[1].toast = nil; t:dirty(); shows("No bets fit")
    press("spin"); T.eq(plays, 0)
    t:newSettings(OPEN); sleep(0.7)
    B.up = false; sleep(1)
    t.seats[1].toast = nil; t:dirty(); shows("Bank offline")
    press("spin"); T.eq(plays, 0)
    B.up = true
  end)
  T.eq(B.bal.d1, 1000)
end, { timeout = 60 })

T.test("a slow bank: the bet is refunded, and that card waits until it is", function()
  t = newTable("cherry")
  play(function()
    phase("betting"); insert(1)
    local pump = B.client.pump
    B.client.pump = function() end
    press("spin")
    phase("confirm")
    untilTrue("late message", function() return (t.seats[1].toast or ""):find("too slow") end, 15)
    phase("betting")
    T.truthy(t.money:isLate("d1")); T.eq(t.play:idle(), false)
    untilTrue("balance", function() return t.seats[1].acct ~= nil end)
    press("spin"); T.eq(t.play.want, nil)
    B.client.pump = pump
    untilTrue("refund", function() return not t.money:isLate("d1") end)
    T.eq({ B.bal.d1, plays }, { 1000, 0 })
  end)
end, { timeout = 60 })

T.test("the bank goes offline during a spin: the payout waits, and nobody can spin", function()
  t = newTable("cherry")
  local r = findRound("cherry", function(r) return r.coins >= 10 end)
  results(r)
  play(function()
    phase("betting"); insert(1)
    local begin = t.money.submitPayouts
    t.money.submitPayouts = function(self) B.up = false; return begin(self) end
    press("spin"); phase("play"); sleep(10)
    T.eq({ t.play.phase, B.settles }, { "play", 0 })
    B.up = true
    done(); T.eq({ B.bal.d1, B.settles, plays }, { 999 + r.coins, 1, 1 })
  end)
end, { timeout = 60 })

T.test("stopped partway through: pays the saved result once, without drawing again", function()
  for _, case in ipairs({ { "thunder", "free" }, { "plains", "pick" } }) do
    t = newTable(case[1])
    local r = findRound(case[1], function(r)
      return (case[2] == "pick" and has(r, "pick") or case[2] == "free" and has(r, "spin", "free")) and r.coins > 10
    end)
    results(r)
    play(function()
      phase("betting"); insert(1)
      press("spin"); phase("play"); sleep(4)
    end)
    T.eq(plays, 1)
    sounds = {}
    results(findRound(case[1], function(x) return x.coins ~= r.coins end)) -- drawing again would be easy to notice
    t = newTable(case[1], true)
    play(function()
      phase("play"); shows("WIN " .. require("casino.table.widgets").money(r.coins))
      done()
      T.eq({ plays, B.settles, B.bal.d1 }, { 0, 1, 990 + r.coins })
      for _, n in ipairs({ "hat", "basedrum", "chime" }) do T.eq(heard(n), 0, n) end
      T.eq(t.money.st.round, nil)
    end)
  end
end, { timeout = 150 })

T.test("stopped while waiting for the bank: the bet is played, or never made", function()
  t = newTable("cherry")
  local r = findRound("cherry", function(r) return r.coins == 2 end)
  play(function()
    phase("betting"); insert(1)
    B.up = false
    local online = B.client.online
    B.client.online = function() return true end
    press("spin"); phase("confirm")
    B.client.online = online
  end)
  T.eq(#B.queue, 1)
  B.up = true
  t = newTable("cherry", true)
  results(r)
  play(function() phase("play"); done(); T.eq({ plays, B.bal.d1, B.settles }, { 1, 1001, 1 }) end)

  -- saved, but the bank was never asked
  t = newTable("cherry")
  local submit = B.client.submit
  B.client.submit = function() error("stopped here", 0) end
  T.raises(function()
    play(function() phase("betting"); insert(1); press("spin"); sleep(1) end)
  end)
  B.client.submit = submit
  T.eq(t.money.st.round.phase, "confirm")
  t = newTable("cherry", true)
  play(function() phase("betting"); T.eq({ plays, B.bal.d1, B.settles }, { 0, 1000, 0 }) end)
end, { timeout = 100 })

T.test("if a machine's file changes mid-spin: never over the reserve, and no crash", function()
  -- its maximum goes up after the bank approved the old one
  t = newTable("cherry")
  local m = t.play.m
  local max, pays = m.maxWin, m.symbols["7"].pays[3]
  play(function()
    phase("betting"); insert(1)
    local confirm = t.money.confirm
    t.money.confirm = function(self, draw, pay)
      m.maxWin, m.symbols["7"].pays[3] = 1000, 900
      return confirm(self, function()
        local rng = t.rng
        t.rng = { int = function(_, n) -- three sevens in the middle row
          t.sevens = (t.sevens or 0) + 1
          return (m.strips[t.sevens]:find("7") - 2) % n + 1
        end }
        local result = draw()
        t.rng = rng
        return result
      end, pay)
    end
    press("spin"); phase("play")
    local b = t.money.st.round.bets[1]
    T.eq({ b.total, b.risk, b.paid }, { 1, max - 1, max })
    done(); T.eq(B.bal.d1, 999 + max)
  end)
  m.maxWin, m.symbols["7"].pays[3] = max, pays

  -- its reels and symbols are different when the computer starts again
  t = newTable("thunder")
  results(findRound("thunder", function(r) return r.coins > 0 and #r.steps == 1 end))
  local coins
  play(function()
    phase("betting"); insert(1)
    press("spin"); phase("play"); sleep(0.5)
    coins = t.money.st.round.result.coins
  end)
  t = newTable("cherry", true)
  play(function() phase("play"); sleep(1); done(); T.eq(B.bal.d1, 990 + coins) end)
end, { timeout = 100 })

T.test("before an update: no new spins, but one already started finishes", function()
  t = newTable("cherry")
  local r = findRound("cherry", function(r) return r.coins == 0 end)
  results(r)
  play(function()
    phase("betting"); insert(1); T.eq(t.play:idle(), true)
    press("spin"); phase("play")
    t:drain(true); T.eq(t.play:idle(), false)
    done(); T.eq(B.settles, 1)
    shows("Updating. Back"); press("spin"); T.eq({ t.play.want, plays }, { nil, 1 })
    T.eq(t.set.open, true) -- it never changes whether the machine is open
    t:drain(false); t.seats[1].toast = nil
    press("spin"); phase("play"); done(); T.eq(B.settles, 2)
  end)
end, { timeout = 60 })

T.test("sounds: nothing gives away the result, and only real wins are celebrated", function()
  -- the same reels, but one round pays more
  local base = findRound("cherry", function(r) return r.coins == 0 end)
  local before = {}
  for i, coins in ipairs({ 0, 1, 5, 50 }) do
    local r = textutils.unserialize(textutils.serialize(base))
    r.coins, r.steps[1].pay, r.steps[1].total = coins, coins, coins
    t = newTable("cherry", false, { id = 1 })
    results(r)
    play(function()
      phase("betting"); insert(1); sleep(0.5); sounds = {}
      press("spin"); phase("play")
      untilTrue("reels to land", function()
        if t.play.start == nil then return true end
        before[i] = heard("bell") + heard("chime") -- right up to when they land
        for _, sound in ipairs(sounds) do T.eq(sound[1], "spk1") end
      end)
      T.truthy(heard("hat") > 3, "ticks")
      done(); sleep(1.2)
      T.truthy(heard("basedrum") >= 3, "each reel's stop")
      T.eq(heard("bell") > 0, coins > 1, coins .. " coins")
      T.eq(heard("chime") > 0, coins >= 10, coins .. " coins")
    end)
  end
  T.eq(before, { 0, 0, 0, 0 })
end, { timeout = 120 })

T.test("losing the speaker or the monitor mid-spin changes nothing", function()
  t = newTable("cherry")
  local r = findRound("cherry", function(r) return r.coins >= 10 end)
  results(r)
  play(function()
    phase("betting"); insert(1)
    press("spin"); phase("play")
    speakerBroken, monitorGone = true, "slot"
    os.queueEvent("peripheral_detach", "slot")
    sleep(0.5); T.eq(t.seats[1].screen:ready(), false)
    done(); T.eq(B.bal.d1, 999 + r.coins)
    speakerBroken, monitorGone = false, nil
    os.queueEvent("peripheral", "slot")
    sleep(0.5); T.eq(t.seats[1].screen:ready(), true); shows("SPIN")
    sounds = {}
    press("spin"); phase("play"); sleep(1.5); T.truthy(heard("hat") > 0)
    done()
  end)
end, { timeout = 60 })

T.test("reduced motion and mute: quick spins with no frames or sound", function()
  t = newTable("thunder")
  local r = findRound("thunder", function(r) return #r.steps == 1 and not r.steps[1].final and r.coins < 10 end)
  results(r)
  t:newSettings({ open = true, min = 1, max = 100, volume = 1, muted = true, reduced = true })
  play(function()
    phase("betting"); sleep(0.7); insert(1); sounds = {}
    press("spin"); phase("play")
    local t0 = os.clock()
    T.eq(t.play:fps(), 0)
    done(); T.truthy(os.clock() - t0 < 2.5); T.eq(#sounds, 0)
  end)
end, { timeout = 60 })

T.test("two machines on one computer have their own colors, sounds and money", function()
  t = newTable("cherry")
  local other = newTable("plains", true, { id = 2, monitor = "seat1" })
  local r = findRound("cherry", function(r) return r.coins == 2 end)
  results(r)
  for name, tbl in pairs({ slot = t, seat1 = other }) do
    local want = Theme.palette(tbl.play.m)[Theme.C.reelA]
    T.near(colors.packRGB(peripheral.call(name, "getPaletteColor", 2 ^ 3)), want, 0.5)
  end
  T.truthy(other.sound.lib.stampede); T.eq(t.sound.lib.stampede, nil)
  play(function()
    phase("betting"); insert(1); sounds = {}
    press("spin"); phase("play"); done()
    T.eq({ B.bal.d1, other.money.st.n, other.play.phase }, { 1001, 0, "betting" })
    for _, s in ipairs(sounds) do T.eq(s[1], "spk1") end
  end, other)
end, { timeout = 60 })

T.test("working out a round with the casino's real random numbers is quick", function()
  local rng = Rng.fromSecret("speed")
  local worst = 0
  for _, id in ipairs({ "thunder", "plains" }) do
    local m = S.load(id)
    for _ = 1, 150 do
      local t0 = os.epoch("utc")
      realPlay(m, rng)
      worst = math.max(worst, os.epoch("utc") - t0)
      sleep(0)
    end
  end
  print("slowest round: " .. worst .. " ms")
  T.truthy(worst < 4000, worst .. " ms") -- the test clock runs up to 4x faster
end, { timeout = 120 })
