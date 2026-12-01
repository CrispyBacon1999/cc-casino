-- The real table and roulette rounds, with stand-in cards and bank.
-- Needs monitors "seat1" and "seat2" (3x2 blocks).
package.path = "/?.lua;/?/init.lua;" .. package.path
local Runtime = require("casino.table.runtime")
local Rng = require("casino.lib.rng")
local V = require("casino.views.roulette")
local R = require("casino.games.roulette")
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
local function newTable(keep, o)
  o = o or {}
  if not keep then
    fs.delete("/casino_data"); fs.makeDir("/casino_data")
    cards, sounds, speakerBroken, monitorGone = {}, {}, false, nil
    newBank()
  end
  local tbl = Runtime.newTable({ id = o.id or 1, name = "T" .. (o.id or 1), game = "roulette", speaker = "spk" .. (o.id or 1),
    seats = { { monitor = "seat1", drive = "drv1" }, { monitor = "seat2", drive = "drv2" } } },
    { cfg = CFG, client = B.client, rng = o.rng or Rng.fromSecret("play") })
  tbl:newSettings({ open = true, min = 5, max = 100, volume = 1, muted = false, reduced = false })
  return tbl
end

-- run body while the table runs; stops the table when body returns
local function play(body)
  local failed
  parallel.waitForAny(
    function() t:render() end, function() t:ui() end, function() t:lookups() end, function() t:refunds() end,
    function() t:ticker() end, function() t.sound:run() end, function() t.play:run() end,
    function()
      local ok, err = pcall(body)
      if not ok then failed = err end
    end)
  if failed then error(failed, 0) end
end

local function untilTrue(what, fn, seconds)
  local stop = os.clock() + (seconds or 10)
  while not fn() do
    if os.clock() > stop then error("timed out waiting for: " .. what, 0) end
    sleep(0.05)
  end
end
local function phase(p, s) untilTrue("phase " .. p, function() return t.play.phase == p end, s or 30) end
local function insert(i, id)
  cards[i] = id
  os.queueEvent("disk", "drv" .. i)
  untilTrue("balance", function() return t.seats[i].acct ~= nil end)
end
local function remove(i)
  cards[i] = nil
  os.queueEvent("disk_eject", "drv" .. i)
  untilTrue("card removed", function() return t.seats[i].card == nil end)
end
local function tap(i, x, y)
  local s = t.seats[i].screen
  os.queueEvent("monitor_touch", "seat" .. i, x + s.ox, y + s.oy)
  sleep(0.1)
end
local function bet(i, id) local z = V.zones(false)[id]; tap(i, z.x, z.y) end
local function press(i, id) -- waits for the button, as a player would
  local found
  local ok = pcall(untilTrue, "button", function()
    for _, b in ipairs(t.seats[i].screen.buttons or {}) do if b.id == id then found = b end end
    return found
  end, 3)
  if not ok then
    local s, rows = t.seats[i], {}
    for y = 1, s.screen.canvas and s.screen.canvas.h or 0 do rows[#rows + 1] = table.concat(s.screen.canvas.ch[y]) end
    error(("seat %d has no button %s (phase %s, ready screen %s, dirty %s, card %s, acct %s):\n%s"):format(i, id,
      t.play.phase, tostring(s.screen:ready()), tostring(s.dirty), tostring(s.card and s.card.id),
      tostring(s.acct and textutils.serialize(s.acct, { compact = true })), table.concat(rows, "\n")), 2)
  end
  tap(i, found.x + 1, found.y + 1)
end
-- what the seat's canvas shows (casino_views checks it matches the monitor)
local function shows(i, text)
  local seen = ""
  local ok = pcall(untilTrue, text, function()
    local c, rows = t.seats[i].screen.canvas, {}
    for y = 1, c and c.h or 0 do rows[y] = table.concat(c.ch[y]) end
    seen = table.concat(rows, "\n")
    return seen:find(text, 1, true)
  end, 2)
  if not ok then error(("seat %d doesn't show %q:\n%s"):format(i, text, seen), 2) end
end
local function heard(n) -- how many notes of this instrument were played
  local c = 0
  for _, s in ipairs(sounds) do if s[3] == n then c = c + 1 end end
  return c
end

T.test("betting: chips, undo, clear, limits, ready and repeat", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    local seat = t.seats[1]
    bet(1, "red"); T.eq(seat.stakes, { red = 1 })
    press(1, "ready"); T.eq(seat.ready, false); T.contains(seat.toast, "minimum")
    press(1, "chip25"); bet(1, "n17"); bet(1, "n17-20")
    T.eq(seat.stakes, { red = 1, n17 = 25, ["n17-20"] = 25 })
    press(1, "undo"); T.eq(seat.stakes, { red = 1, n17 = 25 })
    press(1, "clear"); T.eq(seat.stakes, {})
    press(1, "undo"); T.eq(seat.stakes, { red = 1, n17 = 25 })
    press(1, "chip100"); bet(1, "black"); T.contains(seat.toast, "max"); T.eq(seat.stakes.black, nil)
    press(1, "help"); shows(1, "35:1"); bet(1, "black"); T.eq(seat.stakes.black, nil)
    press(1, "closehelp")
    press(1, "ready")
    phase("spin"); shows(1, "Your bets")
    bet(1, "black") -- ignored: betting is closed
    phase("result"); phase("betting")
    T.eq(seat.stakes, {})
    press(1, "again"); T.eq(seat.stakes, { red = 1, n17 = 25 })
    press(1, "again"); T.contains(seat.toast, "Clear your bets")
  end)
end, { timeout = 120 })

T.test("READY waits for seated players who haven't bet yet", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    press(1, "chip5"); bet(1, "red"); press(1, "ready"); sleep(2)
    T.eq(t.play.phase, "betting"); T.eq(t.seats[1].ready, true)
    shows(1, "Waiting for the other players")
    press(2, "chip5"); bet(2, "black"); sleep(1)
    T.eq(t.play.phase, "betting") -- and while they're still choosing
    press(2, "ready"); phase("spin", 5)
    T.eq(#t.play.round.bets, 2)
  end)
end, { timeout = 60 })

T.test("READY doesn't wait past the timer, or for someone who leaves", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    local t0 = os.clock()
    press(1, "chip5"); bet(1, "red"); press(1, "ready")
    phase("spin", 25) -- nobody else bets: the timer starts the spin
    local waited = os.clock() - t0
    T.truthy(waited > 15 and waited < 24, "waited " .. waited)
    T.eq(#t.play.round.bets, 1)
    phase("result"); phase("betting")
    bet(1, "red"); press(1, "ready"); sleep(1)
    T.eq(t.play.phase, "betting")
    remove(2); phase("spin", 3)
  end)
end, { timeout = 120 })

T.test("READY doesn't wait for a card that can't bet", function()
  for _, why in ipairs({ "poor", "inactive", "frozen", "late refund", "no screen", "update" }) do
    t = newTable()
    if why == "poor" then B.bal.d2 = 4 elseif why == "inactive" then B.bal.d2 = nil end
    play(function()
      phase("betting"); insert(1, 1); insert(2, 2)
      if why == "frozen" then t.seats[2].acct.frozen, t.seats[2].looked = true, os.clock() + 99 end
      if why == "late refund" then
        local isLate = t.money.isLate
        t.money.isLate = function(m, acct) return acct == "d2" or isLate(m, acct) end
      end
      if why == "no screen" then monitorGone = "seat2"; os.queueEvent("peripheral_detach", "seat2"); sleep(0.5) end
      press(1, "chip5"); bet(1, "red")
      if why == "update" then t:drain(true) end
      press(1, "ready")
      local ok = pcall(phase, "spin", 4)
      T.truthy(ok, "waited for seat 2: " .. why)
      T.eq(#t.play.round.bets, 1)
    end)
    monitorGone = nil
    os.queueEvent("peripheral", "seat2")
  end
end, { timeout = 120 })

T.test("removing a card cancels unconfirmed bets, but confirmed bets still pay it", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "red")
    remove(1); T.eq(t.seats[1].stakes, {})
    insert(1, 2); T.eq(t.seats[1].stakes, {}) -- the next card starts with no bets
    press(1, "chip5"); bet(1, "red"); bet(1, "black"); press(1, "ready")
    phase("spin")
    remove(1); shows(1, "Seat in use")
    cards[1] = 3; os.queueEvent("disk", "drv1")
    sleep(0.3); shows(1, "Seat in use")
    phase("result"); phase("betting")
    T.eq(B.bal.d1, 1000); T.eq(B.bal.d3, 1000)
    T.eq(B.bal.d2, 990 + R.payout({ red = 5, black = 5 }, t.play.history[1]))
    untilTrue("balance", function() return t.seats[1].acct ~= nil end)
    shows(1, "Pick a chip")
  end)
end, { timeout = 120 })

T.test("a swapped card can't use the old card's bets, even without an event", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "red")
    cards[1] = 2 -- swapped; no event has arrived yet
    press(1, "ready")
    T.eq(t.seats[1].card.id, "d2"); T.eq(t.seats[1].stakes, {})
  end)
  T.eq(B.bal, { d1 = 1000, d2 = 1000, d3 = 1000 })
end, { timeout = 60 })

T.test("a rename changes the name shown, never the one the bank's records use", function()
  t = newTable()
  T.eq({ t.title, t.name }, { "T1", "T1" })
  t:newSettings({ open = true, min = 5, max = 100, title = "Lucky Wheel" })
  T.eq({ t.title, t.name, t.money.tbl }, { "Lucky Wheel", "T1", "T1" })
  t:newSettings({ open = true, min = 5, max = 100 }) -- a bank from before 0.6.0
  T.eq({ t.title, t.money.tbl }, { "Lucky Wheel", "T1" })
end)

T.test("unknown cards, a closed table and a refused wager", function()
  t = newTable()
  play(function()
    phase("betting")
    cards[1] = 77; os.queueEvent("disk", "drv1")
    untilTrue("reply", function() return t.seats[1].acct ~= nil end)
    sleep(0.2); shows(1, "isn't active")
    remove(1); insert(1, 1)
    t:newSettings({ open = false, min = 5, max = 100, volume = 1, muted = false, reduced = false })
    sleep(0.6); bet(1, "red"); T.eq(t.seats[1].stakes, {}); shows(1, "closed")
    t:newSettings({ open = true, min = 5, max = 100, volume = 1, muted = false, reduced = false })
    sleep(0.6)
    B.refuse = "over the house limit"
    press(1, "chip5"); bet(1, "red"); press(1, "ready")
    untilTrue("refusal", function() return t.seats[1].toast and t.seats[1].toast:find("house limit") end)
    phase("betting")
    T.eq(B.bal.d1, 1000); T.eq(B.settles, 0); T.eq(#t.play.history, 0)
  end)
end, { timeout = 60 })

T.test("bank offline: the timer stops, and payouts wait without starting a new round", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "red")
    B.up = false
    sleep(CFG.bettingTime + 5)
    T.eq(t.play.phase, "betting"); T.eq(t.seats[1].stakes, { red = 5 })
    bet(1, "black"); T.eq(t.seats[1].stakes.black, nil)
    B.up = true
    sleep(0.6); press(1, "ready")
    phase("spin")
    if B.settles == 0 then -- the payout hasn't been sent yet
      B.up = false
      phase("result"); sleep(10)
      T.eq(t.play.phase, "result"); shows(1, "waiting for bank")
      B.up = true
    end
    phase("betting")
    T.eq(B.settles, 1)
  end)
end, { timeout = 150 })

T.test("a slow bank: the wager is refunded, and that card waits until it is", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "red")
    local pump = B.client.pump
    B.client.pump = function() end -- online, but not answering money requests
    press(1, "ready")
    untilTrue("late message", function() return t.seats[1].toast and t.seats[1].toast:find("refunded") end, 15)
    phase("betting")
    T.truthy(t.money:isLate("d1"))
    untilTrue("balance", function() return t.seats[1].acct ~= nil end)
    bet(1, "black"); T.eq(t.seats[1].stakes, {})
    B.client.pump = pump
    untilTrue("refund", function() return not t.money:isLate("d1") end)
    T.eq(B.bal.d1, 1000); T.eq(#t.play.history, 0)
  end)
end, { timeout = 60 })

T.test("stopped mid-spin: the same result is shown and paid, with no spin sounds", function()
  t = newTable()
  local result
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "red"); press(1, "ready")
    phase("spin"); sleep(1)
    result = t.money.st.round.result
  end)
  sounds = {}
  t = newTable(true, { rng = Rng.fromSecret("something else") })
  play(function()
    phase("result")
    T.eq(t.play.result, result); T.eq(heard("hat"), 0); T.eq(heard("snare"), 0)
    untilTrue("seat screen", function() return not t.seats[1].dirty end)
    sleep(0.2); shows(1, "Bet 5")
    phase("betting")
    T.eq(B.bal.d1, 995 + R.payout({ red = 5 }, result))
    T.eq(t.play.history[1], result); T.eq(#t.play.history, 1)
    T.eq(B.settles, 1)
  end)
end, { timeout = 120 })

T.test("losing a speaker or a monitor mid-round changes nothing, and they reconnect", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    for i = 1, 2 do press(i, "chip5"); bet(i, "red") end
    for i = 1, 2 do press(i, "ready") end
    phase("spin")
    speakerBroken = true
    monitorGone = "seat1"
    os.queueEvent("peripheral_detach", "seat1")
    sleep(0.5); T.eq(t.seats[1].screen:ready(), false)
    phase("result")
    speakerBroken, monitorGone = false, nil
    os.queueEvent("peripheral", "seat1")
    sleep(0.5); T.eq(t.seats[1].screen:ready(), true); shows(1, "RESULT")
    phase("betting")
    local back = R.payout({ red = 5 }, t.play.history[1])
    T.eq(B.bal.d1, 995 + back); T.eq(B.bal.d2, 995 + back)
    sounds = {}
    press(1, "chip5"); bet(1, "red"); sleep(0.2)
    T.truthy(heard("hat") > 0, "sound is back")
  end)
end, { timeout = 120 })

T.test("sounds before a result are the same whoever wins, and come from the right speaker", function()
  local before = {}
  for run = 1, 2 do
    t = newTable(false, { id = run, rng = { int = function() return run == 1 and 2 or 1 end } }) -- 1 red, then 0
    play(function()
      phase("betting"); insert(1, 1)
      press(1, "chip5"); bet(1, "red"); press(1, "ready")
      phase("spin"); sounds = {}
      sleep(6.5)
      T.eq(t.play.phase, "spin")
      local list = {}
      for i, s in ipairs(sounds) do
        list[i] = s[3] .. s[5]
        T.eq(s[1], "spk" .. run)
      end
      table.sort(list)
      before[run] = table.concat(list, " ")
      T.eq(heard("bell") <= 2, true) -- only "betting closed", no win sound yet
      phase("result"); sleep(1)
      T.eq(heard("bell") >= 4, run == 1) -- only a win plays the win sound
    end)
  end
  T.eq(before[1], before[2])
end, { timeout = 120 })

T.test("reduced motion: a short reveal with no animation frames", function()
  t = newTable()
  t:newSettings({ open = true, min = 5, max = 100, volume = 1, muted = true, reduced = true })
  play(function()
    phase("betting"); sleep(0.5); insert(1, 1)
    press(1, "chip5"); bet(1, "red"); press(1, "ready")
    phase("spin")
    local t0 = os.clock()
    T.eq(t.play:fps(), 0)
    phase("result")
    T.truthy(os.clock() - t0 < 2.5)
    T.eq(#sounds, 0) -- muted
  end)
end, { timeout = 60 })

T.test("before an update: no new chips, but bets already placed still play", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    local seat = t.seats[1]
    T.eq(t.play:idle(), true)
    press(1, "chip5"); bet(1, "red"); bet(1, "red")
    T.eq(t.play:idle(), false)
    t:drain(true)
    bet(1, "black"); T.contains(seat.toast, "Updating"); T.eq(seat.stakes, { red = 10 })
    press(1, "undo"); T.eq(seat.stakes, { red = 5 })
    press(1, "ready"); phase("spin")
    T.eq(select(2, t.play:idle()), "a round is being played")
    phase("result"); T.eq(t.play:idle(), false)
    phase("betting"); T.eq(t.play:idle(), true)
    shows(1, "Updating. Back in a minute."); bet(1, "red"); T.contains(seat.toast, "Updating"); T.eq(seat.stakes, {})
    -- UNDO can't bring back chips after CLEAR
    t:drain(false)
    bet(1, "black"); t:drain(true)
    T.eq(t.play:state(seat).locked, nil, "a player with bets keeps their buttons")
    press(1, "clear")
    T.eq(t.play:idle(), true)
    sleep(3) -- the message from the last refused touch
    shows(1, "Updating. Back in a minute."); shows(1, "Your credits are safe")
    T.eq(t.play:displayState().banner, { "BACK IN A MINUTE", "TABLE", "UPDATE" })
    -- a touch on a button that was on the screen a moment ago
    os.queueEvent("monitor_touch", "seat1", 1, 1)
    seat.screen.buttons = { { id = "undo", x = 1, y = 1, w = 99, h = 99 } }
    sleep(0.2); T.eq(seat.stakes, {}); T.eq(t.play:idle(), true)
    remove(1); shows(1, "Updating. Back in a minute."); insert(1, 1)
    -- a table you closed still shows as closed
    local open = t.set
    t:newSettings({ open = false, min = open.min, max = open.max, volume = 1, muted = false, reduced = false }); sleep(0.5)
    T.eq(t.play:displayState().banner[3], "CLOSED"); shows(1, "This table is closed")
    t:newSettings(open); sleep(0.5)
    t:drain(false)
    bet(1, "red"); T.eq(seat.stakes, { red = 5 })
    -- it never changes whether the table is open
    T.eq(t.set.open, true)
  end)
end, { timeout = 120 })
