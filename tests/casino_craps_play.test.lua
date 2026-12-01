-- The real table and craps rounds, with stand-in cards and bank.
-- Needs monitors "seat1" and "seat2" (3x2 blocks).
package.path = "/?.lua;/?/init.lua;" .. package.path
local Runtime = require("casino.table.runtime")
local Rng = require("casino.lib.rng")
local V = require("casino.views.craps")
local C = require("casino.games.craps")
local Theme = require("casino.themes.craps")
local Sounds = require("casino.sounds.craps")
local T = ccunit

-- a small scheduler: run the table's tasks beside the test body
local call, hasType = peripheral.call, peripheral.hasType
local cards, sounds, speakerBroken, monitorGone, driveGone
peripheral.hasType = function(n, t)
  if tostring(n):find("^drv") then
    if n == driveGone then return nil end
    return t == "drive"
  end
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
  B = { bal = { d1 = 1000, d2 = 1000, d3 = 1000 }, pos = {}, up = true, done = {}, queue = {}, settles = 0, refuse = nil }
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
      local p = B.pos[op.acct] or { stake = 0, risk = 0 }
      if op.op == "wager" then
        if B.refuse then ok, err = false, B.refuse else
          B.bal[op.acct] = B.bal[op.acct] - op.amount
          p.stake, p.risk = p.stake + op.amount, p.risk + op.risk
          B.pos[op.acct] = p
        end
      else
        -- the real bank's rules: a payout can't go over the reserve
        assert(op.stakeAfter <= p.stake and op.credit + op.stakeAfter <= p.stake + p.risk, "the bank would refuse this")
        B.bal[op.acct] = B.bal[op.acct] + op.credit
        B.pos[op.acct] = op.stakeAfter > 0 and { stake = op.stakeAfter, risk = op.riskAfter } or nil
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

-- dice in a fixed order, then 1 + 1
local planned = {}
local function dice()
  return { int = function() return table.remove(planned, 1) or 1 end }
end
local function plan(...) planned = { ... } end

local t
local CFG = { chips = { 1, 5, 25, 100, 500 }, bettingTime = 20, confirmTime = 5, sounds = {} }
local function newTable(keep, o)
  o = o or {}
  if not keep then
    fs.delete("/casino_data"); fs.makeDir("/casino_data")
    cards, sounds, speakerBroken, monitorGone, driveGone = {}, {}, false, nil, nil
    newBank()
  end
  local tbl = Runtime.newTable({ id = o.id or 1, name = "T" .. (o.id or 1), game = "craps", speaker = "spk" .. (o.id or 1),
    seats = { { monitor = "seat1", drive = "drv1" }, { monitor = "seat2", drive = "drv2" } } },
    { cfg = CFG, client = B.client, rng = o.rng or dice() })
  tbl:newSettings({ open = true, min = 5, max = 100, volume = 1, muted = false, reduced = false })
  return tbl
end

-- run body while the table runs; stops the table when body returns
local function play(body)
  local failed
  parallel.waitForAny(
    function() t:render() end, function() t:ui() end, function() t:lookups() end, function() t.money:run() end,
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


local function bet(i, id) -- open the bet's tab, then touch it
  local area = id:gsub("odds(%d)", "%1")
  for tab, list in pairs(V.areas) do
    for _, a in ipairs(list) do
      if a[1] == area then
        if t.seats[i].tab ~= tab then press(i, "tab_" .. tab) end
        return tap(i, a[2] + 1, a[3] + 1)
      end
    end
  end
  error("nowhere to touch " .. id, 0)
end
local function up(acct) local p = t.money.st.players[acct]; return p and p.bets or {} end
local function nextRound() phase("result"); phase("betting") end
-- the bank and the table must always agree about bets that are up
local function agree()
  untilTrue("payments", function() return t.money:settled() end)
  local mine, bank = {}, {}
  for a, p in pairs(t.money.st.players) do mine[a] = { C.total(p.bets), p.risk } end
  for a, p in pairs(B.pos) do bank[a] = { p.stake, p.risk } end
  T.eq(mine, bank)
end

T.test("a whole hand: point, odds, come and place bets, the point made, then a seven-out", function()
  t = newTable(); plan(2, 4, 4, 4, 3, 3, 4, 5, 3, 4)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); bet(1, "place8")
    T.eq(t.seats[1].new, { pass = 5, place8 = 6 })
    press(1, "ready"); nextRound() -- 6: the point
    T.eq(t.play.point, 6); T.eq(up("d1"), { pass = 5, place8 = 6 }); T.eq(B.bal.d1, 989)
    press(1, "chip25"); bet(1, "passodds"); bet(1, "passodds")
    T.contains(t.seats[1].toast, "Most odds"); T.eq(t.seats[1].new, { passodds = 25 })
    press(1, "chip5"); bet(1, "come"); press(1, "ready"); nextRound() -- 8
    T.eq(up("d1"), { pass = 5, passodds = 25, place8 = 6, come8 = 5 }); T.eq(B.bal.d1, 989 - 30 + 7)
    bet(1, "comeodds8"); T.eq(t.seats[1].new, { comeodds8 = 5 })
    press(1, "ready"); nextRound() -- 6: the point is made
    T.eq(t.play.point, nil); T.eq(up("d1"), { place8 = 6, come8 = 5, comeodds8 = 5 })
    T.eq(B.bal.d1, 966 - 5 + 10 + 25 + 30)
    agree()
    press(1, "ready"); nextRound() -- 9: a new point
    press(1, "ready"); nextRound() -- 7: seven-out
    T.eq(up("d1"), {}); T.eq(B.bal.d1, 1026); T.eq(t.play.history, { 7, 9, 6, 8, 6 })
    agree()
  end)
end, { timeout = 300 })

T.test("betting rules: undo, repeat, limits, ready and help", function()
  t = newTable(); plan(1, 3, 3, 4)
  play(function()
    phase("betting"); insert(1, 1)
    local seat = t.seats[1]
    bet(1, "come"); T.contains(seat.toast, "Try Pass"); T.eq(seat.new, {})
    bet(1, "passodds"); T.contains(seat.toast, "Needs a bet")
    bet(1, "pass"); press(1, "ready"); T.eq(seat.ready, false); T.contains(seat.toast, "minimum")
    press(1, "chip25"); bet(1, "field"); bet(1, "hard6"); T.eq(seat.new, { pass = 1, field = 25, hard6 = 25 })
    press(1, "undo"); T.eq(seat.new, { pass = 1, field = 25 })
    press(1, "chip100"); bet(1, "any7"); T.contains(seat.toast, "max"); T.eq(seat.new.any7, nil)
    press(1, "help"); shows(1, "no house edge"); tap(1, 5, 11); T.eq(seat.new.pass, 1) -- where PASS LINE would be
    press(1, "closehelp"); press(1, "ready")
    phase("roll"); tap(1, 5, 11); T.contains(seat.toast, "closed")
    nextRound() -- 4: field wins, and 4 is the point
    T.eq(B.bal.d1, 1000 - 26 + 50)
    press(1, "again"); T.eq(seat.new, { field = 25 }) -- pass isn't allowed now
    press(1, "again"); T.contains(seat.toast, "Undo")
  end)
end, { timeout = 120 })

T.test("taking bets down: new ones, ones already up, odds first, and locked ones", function()
  t = newTable(); plan(2, 4, 4, 4)
  play(function()
    phase("betting"); insert(1, 1)
    local seat = t.seats[1]
    press(1, "chip5"); bet(1, "dont"); bet(1, "field")
    press(1, "remove"); shows(1, "Touch a bet to take it down"); bet(1, "field")
    T.eq(seat.new, { dont = 5 }); T.eq(seat.taking, false)
    bet(1, "place5"); press(1, "ready"); nextRound() -- point 6
    press(1, "chip25"); bet(1, "dontodds"); press(1, "remove"); bet(1, "place5")
    T.eq(up("d1"), { dont = 5 }); T.eq(seat.acct.bal, 995)
    agree(); T.eq(B.bal.d1, 995)
    bet(1, "come"); press(1, "ready"); nextRound() -- 8: come moves to 8
    T.eq(up("d1"), { dont = 5, dontodds = 25, come8 = 25 })
    press(1, "remove"); bet(1, "come8"); T.contains(seat.toast, "Locked")
    press(1, "remove"); T.eq(seat.taking, false) -- still in take-down mode, so this cancels it
    press(1, "remove"); bet(1, "dont") -- its odds come down with it
    T.eq(up("d1"), { come8 = 25 })
    agree(); T.eq(B.bal.d1, 975)
  end)
end, { timeout = 150 })

T.test("bets stay up after a player leaves, keep their seat, and pay their card", function()
  t = newTable(); plan(2, 4, 5, 1, 3, 4)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); nextRound() -- point 6
    remove(1); shows(1, "Seat in use")
    cards[1] = 2; os.queueEvent("disk", "drv1"); sleep(0.5)
    shows(1, "Seat in use"); T.eq(t.seats[1].new, {})
    local t0 = os.clock()
    phase("roll", 13) -- it rolls by itself, after the shorter wait
    T.truthy(os.clock() - t0 < 12)
    nextRound() -- 6: made
    T.eq(B.bal.d1, 1005); T.eq(up("d1"), {})
    untilTrue("seat free", function() return not t.play:taken(t.seats[1]) and t.seats[1].acct end)
    shows(1, "PASS LINE")
  end)
end, { timeout = 120 })

T.test("ejecting returns every bet that isn't locked, and locked ones still play", function()
  t = newTable(); plan(2, 4, 4, 4, 2, 4)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); bet(1, "place5"); bet(1, "hard4"); press(1, "ready"); nextRound() -- point 6
    bet(1, "passodds"); bet(1, "come"); press(1, "ready"); nextRound() -- 8: come moves to 8
    bet(1, "comeodds8") -- not confirmed, so it was never charged
    T.eq(up("d1"), { pass = 5, passodds = 5, come8 = 5, place5 = 5, hard4 = 5 }); T.eq(B.bal.d1, 975)
    press(1, "eject")
    untilTrue("returned", function() return not up("d1").place5 end, 2)
    T.eq(up("d1"), { pass = 5, come8 = 5 })
    agree(); T.eq(B.bal.d1, 990)
    shows(1, "Seat in use")
    nextRound() -- 6: made, so the pass bet pays its card
    agree(); T.eq(up("d1"), { come8 = 5 }); T.eq(B.bal.d1, 1000)
    insert(1, 1); shows(1, "In play 5")
  end)
end, { timeout = 200 })

T.test("ejecting with nothing locked returns everything and frees the seat", function()
  t = newTable(); plan(2, 4)
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    press(1, "chip5"); bet(1, "dont"); bet(1, "place8"); press(2, "chip5"); bet(2, "place8")
    press(1, "ready"); press(2, "ready"); nextRound() -- point 6
    bet(1, "dontodds") -- never confirmed
    remove(1)
    untilTrue("returned", function() return not t.money.st.players.d1 end, 2)
    agree(); T.eq(B.bal.d1, 1000); T.eq(B.settles, 1)
    T.eq(up("d2"), { place8 = 6 }) -- the other player's bets stay
    shows(1, "Insert your card")
    insert(1, 1); untilTrue("balance", function() return t.seats[1].acct.bal == 1000 end)
    remove(1); remove(2); untilTrue("returned", function() return not t.money.st.players.d2 end, 2)
    agree(); T.eq(B.bal.d2, 1000)
    sleep(15); T.eq(t.play.phase, "betting") -- nothing is up, so it stops rolling
  end)
end, { timeout = 150 })

T.test("ejecting mid-roll: that roll counts, then bets that aren't locked return", function()
  t = newTable(); plan(2, 4, 3, 5)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); bet(1, "place8"); press(1, "ready"); nextRound() -- point 6
    press(1, "ready"); phase("roll"); remove(1); sleep(1)
    T.eq(up("d1"), { pass = 5, place8 = 6 })
    phase("betting") -- 8: place 8 wins 7
    untilTrue("returned", function() return not up("d1").place8 end, 2)
    agree(); T.eq(up("d1"), { pass = 5 }); T.eq(B.bal.d1, 1000 - 11 + 7 + 6)
  end)
end, { timeout = 120 })

T.test("ejecting while the bank is offline, during an update, or while the computer is off", function()
  t = newTable(); plan(2, 4)
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    press(1, "chip5"); bet(1, "place8"); press(2, "chip5"); bet(2, "place8")
    press(1, "ready"); press(2, "ready"); nextRound()
    B.up = false; remove(1); sleep(1)
    T.eq(up("d1"), { place8 = 6 }) -- waits for the bank
    B.up = true
    untilTrue("returned", function() return not t.money.st.players.d1 end, 2)
    agree(); T.eq(B.bal.d1, 1000)
    t:drain(true)
    sleep(0.5); T.eq(up("d2"), { place8 = 6 })
    -- a drive that disconnects isn't a card leaving
    driveGone = "drv2"; os.queueEvent("peripheral_detach", "drv2"); sleep(1)
    T.eq(t.seats[2].card, nil); T.eq(up("d2"), { place8 = 6 })
    driveGone = nil; os.queueEvent("peripheral", "drv2"); sleep(1)
    T.eq(t.seats[2].card.id, "d2"); T.eq(up("d2"), { place8 = 6 })
    insert(1, 1)
  end)
  -- restarted with the card still in: its bets stay
  t = newTable(true)
  play(function() phase("betting"); sleep(1); T.eq(up("d2"), { place8 = 6 }) end)
  cards[2] = nil
  t = newTable(true); t:drain(true)
  play(function()
    untilTrue("returned", function() return not t.money.st.players.d2 end, 5)
    agree(); T.eq(B.bal.d2, 1000)
    T.eq(t.play:idle(), true)
  end)
end, { timeout = 150 })

T.test("a card takes its bets to a free seat, but not to a seat in use", function()
  t = newTable(); plan(2, 4)
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    press(1, "chip5"); bet(1, "pass"); press(2, "chip5"); bet(2, "pass")
    press(1, "ready"); press(2, "ready"); nextRound()
    remove(1); remove(2)
    cards[2] = 1; os.queueEvent("disk", "drv2"); sleep(0.3)
    shows(2, "Seat in use"); T.eq(t.money.st.players.d1.seat, 1)
    remove(2)
    insert(1, 1); T.eq(t.money.st.players.d1.seat, 1)
    shows(1, "In play 5")
  end)
  t = newTable(); plan(2, 4)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); nextRound()
    remove(1); insert(2, 1)
    T.eq(t.money.st.players.d1.seat, 2); shows(2, "In play 5"); shows(1, "Insert your card")
  end)
end, { timeout = 150 })

T.test("moving a card in and out can't stop the dice", function()
  t = newTable(); plan(2, 4, 5, 4)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); nextRound()
    local t0 = os.clock()
    while t.play.phase == "betting" and os.clock() - t0 < 60 do
      cards[1] = nil; os.queueEvent("disk_eject", "drv1"); sleep(2)
      cards[1] = 1; os.queueEvent("disk", "drv1"); sleep(2)
    end
    T.truthy(os.clock() - t0 < 10 + CFG.bettingTime + 5, "waited " .. os.clock() - t0)
  end)
end, { timeout = 150 })

T.test("removed or swapped cards lose their unconfirmed bets", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); remove(1); T.eq(t.seats[1].new, {})
    insert(1, 1); press(1, "chip5"); bet(1, "pass")
    cards[1] = 2 -- swapped; no event yet
    press(1, "ready")
    T.eq(t.seats[1].card.id, "d2"); T.eq(t.seats[1].new, {})
  end)
  T.eq(B.bal, { d1 = 1000, d2 = 1000, d3 = 1000 })
end, { timeout = 60 })

T.test("closing the table: no new bets, but bets can come down or play out", function()
  t = newTable(); plan(2, 4, 3, 4)
  local closed = { open = false, min = 5, max = 100, volume = 1, muted = false, reduced = false }
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); bet(1, "place8"); press(1, "ready"); nextRound()
    t:newSettings(closed); sleep(0.6)
    bet(1, "field"); T.eq(t.seats[1].new, {}); T.contains(t.seats[1].toast, "no new bets")
    press(1, "remove"); bet(1, "place8"); T.eq(up("d1"), { pass = 5 })
    press(1, "ready"); nextRound() -- 7: seven-out
    T.eq(up("d1"), {}); T.eq(B.bal.d1, 995)
    sleep(25); T.eq(t.play.phase, "betting") -- nothing is up, so it stops rolling
    shows(1, "no new bets")
  end)
end, { timeout = 150 })

T.test("bank offline: no rolls; a slow bank: new bets return and older ones stay", function()
  t = newTable(); plan(2, 4, 4, 5)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); nextRound()
    B.up = false
    sleep(CFG.bettingTime + 5); T.eq(t.play.phase, "betting")
    shows(1, "Bank offline"); tap(1, 5, 11); T.eq(t.seats[1].new, {})
  end)
  B.up = true
  local pump = B.client.pump
  play(function()
    untilTrue("betting", function() return t.play.phase == "betting" end)
    untilTrue("balance", function() return t.seats[1].acct ~= nil end)
    press(1, "chip25"); bet(1, "passodds")
    B.client.pump = function() end
    press(1, "ready"); phase("void", 12); shows(1, "Returning new bets")
    sleep(5); T.eq(t.play.phase, "void") -- no betting until the bank answers
    B.client.pump = pump
    phase("betting")
    T.contains(t.seats[1].toast, "called off")
    T.eq(up("d1"), { pass = 5 }); T.eq(t.play.history, { 6 }); T.eq(t.seats[1].new, {})
    agree(); T.eq(B.bal.d1, 995)
  end)
end, { timeout = 200 })

T.test("refused bets sit out, and the older ones still roll", function()
  t = newTable(); plan(2, 4, 4, 5)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); nextRound()
    B.refuse = "over the house limit"
    bet(1, "twelve"); press(1, "ready")
    phase("roll"); T.contains(t.seats[1].toast, "house limit")
    nextRound()
    T.eq(up("d1"), { pass = 5 }); T.eq(B.bal.d1, 995)
    agree()
  end)
end, { timeout = 120 })

T.test("stopped mid-roll: the same dice, bets and payout, with no old sounds", function()
  t = newTable(); plan(2, 4, 3, 3)
  local saved
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); bet(1, "place8"); press(1, "ready"); nextRound()
    press(1, "ready"); phase("roll"); sleep(1)
    T.eq(t.play.point, 6) -- saved as made, but not shown yet
    shows(1, "Point is 6")
    saved = t.money.st.round.data.dice
  end)
  T.eq(saved, { 3, 3 })
  sounds = {}
  plan(6, 6)
  t = newTable(true)
  play(function()
    phase("result")
    T.eq(t.play.data.dice, saved); shows(1, "POINT MADE"); T.eq(#sounds, 0)
    phase("betting")
    T.eq(t.play.history, { 6, 6 }); T.eq(up("d1"), { place8 = 6 }); T.eq(t.play.point, nil)
    agree(); T.eq(B.bal.d1, 999)
    untilTrue("balance", function() return t.seats[1].acct and t.seats[1].acct.bal == 999 end)
  end)
end, { timeout = 150 })

T.test("stopped while confirming: the roll is called off and new bets return", function()
  t = newTable(); plan(2, 4)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass")
    B.client.pump, B.pump = function() end, B.client.pump
    press(1, "ready"); phase("confirm"); sleep(0.5)
  end)
  B.client.pump = B.pump
  t = newTable(true)
  play(function()
    phase("betting"); agree()
    T.eq(up("d1"), {}); T.eq(B.bal.d1, 1000); T.eq(t.play.history, {})
  end)
end, { timeout = 60 })

T.test("nothing on screen gives the result away while the dice roll", function()
  t = newTable(); plan(2, 4, 3, 4)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); nextRound()
    press(1, "ready"); phase("roll"); sleep(1)
    -- the seven-out is already saved and paid
    T.eq(t.money.st.point, nil); T.eq(up("d1"), {})
    local s, d = t.play:state(t.seats[1]), t.play:displayState()
    T.eq(s.point, 6); T.eq(s.bets, { pass = 5 }); T.eq(s.inPlay, 5); T.eq(s.history, { 6 }); T.eq(s.dice, { 2, 4 })
    T.eq(s.balance, 995); T.eq(d.point, 6); T.eq(d.seats[1], "BETS IN"); T.eq(d.history, { 6 })
    remove(1); T.eq(t.play:displayState().seats[1], "IN USE"); shows(1, "Seat in use")
  end)
end, { timeout = 90 })

T.test("sounds before the result are the same; result sounds come after it", function()
  local before = {}
  for run = 1, 2 do
    t = newTable(); plan(2, 4, run == 1 and 3 or 5, run == 1 and 3 or 2) -- then made, or seven-out
    play(function()
      phase("betting"); insert(1, 1)
      press(1, "chip5"); bet(1, "pass"); press(1, "ready"); nextRound()
      press(1, "ready"); phase("roll"); sounds = {}
      sleep(4.7); T.eq(t.play.phase, "roll")
      local list = {}
      for i, s in ipairs(sounds) do list[i] = s[3] .. s[5] end
      table.sort(list)
      before[run] = table.concat(list, " ")
      T.truthy(#list > 8)
      T.eq(heard("bass"), 0)
      local bells = heard("bell")
      phase("result"); sleep(2)
      T.eq(heard("bass") > 0, run == 2)
      T.eq(heard("bell") >= bells + 4, run == 1)
    end)
  end
  T.eq(before[1], before[2])
end, { timeout = 150 })

T.test("losing the speaker and a monitor mid-roll changes nothing", function()
  t = newTable(); plan(2, 5)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); phase("roll")
    speakerBroken, monitorGone = true, "seat1"
    os.queueEvent("peripheral_detach", "seat1"); sleep(0.5)
    T.eq(t.seats[1].screen:ready(), false)
    phase("result")
    speakerBroken, monitorGone = false, nil
    os.queueEvent("peripheral", "seat1"); sleep(0.5)
    shows(1, "NATURAL")
    phase("betting"); agree(); T.eq(B.bal.d1, 1005)
  end)
end, { timeout = 90 })

T.test("reduced motion: short rolls with no frames, slides or flashes", function()
  t = newTable(); plan(2, 4)
  t:newSettings({ open = true, min = 5, max = 100, volume = 1, muted = true, reduced = true })
  play(function()
    phase("betting"); sleep(0.5); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); phase("roll")
    local t0 = os.clock()
    T.eq(t.play:fps(), 0)
    phase("result"); T.truthy(os.clock() - t0 < 2.5)
    T.eq(t.play:fps(), 0); T.eq(t.play.puck, nil); T.eq(#sounds, 0)
    local glow, trim = t.play:lights(os.clock())
    T.eq({ glow, trim }, { Theme.palette[Theme.C.glow], Theme.palette[Theme.C.trim] })
  end)
end, { timeout = 60 })

T.test("if the bank can't cover bets left up, they're returned before the next roll", function()
  t = newTable(); plan(2, 4)
  play(function()
    phase("betting"); insert(1, 1)
    press(1, "chip5"); bet(1, "pass"); press(1, "ready"); phase("result")
    t.money.st.players.d1.over = true -- what an "over limit" reply does
    phase("betting")
    agree(); T.eq(up("d1"), {}); T.eq(B.bal.d1, 1000)
  end)
end, { timeout = 60 })

---------------------------------------------------------------- motion and drawing

T.test("dice: always inside the glass, land on the result, and take the same path", function()
  local s = Theme.domeShape(108, 84)
  local size = s.r * 0.56
  for step = 0, 200 do
    local time = step / 200 * 5
    local a, b = Theme.motion(time, 5, 1, 6), Theme.motion(time, 5, 4, 3)
    for i = 1, 2 do
      T.eq({ a[i].x, a[i].y, a[i].angle }, { b[i].x, b[i].y, b[i].angle })
      if time < 5 * 0.7 then T.eq(a[i].face, b[i].face, "face gives away the result at " .. time) end
      local dx = a[i].x * s.r * 0.5
      local dy = s.floor - size * 0.42 - a[i].y * s.r * 0.95 - s.cy
      T.truthy(math.sqrt(dx * dx + dy * dy) + size * 0.64 < s.r, "outside the glass at " .. time)
    end
  end
  for x = 1, 6 do
    for y = 1, 6 do
      local m = Theme.motion(5, 5, x, y)
      T.eq({ m[1].face, m[2].face, m[1].angle, m[2].angle, m[1].y, m[2].y }, { x, y, 0, 0, 0, 0 })
    end
  end
  for _, at in ipairs(Theme.hits(5)) do T.truthy(at > 0 and at < Theme.landAt(5)) end
end)

T.test("dome frames never leave anything behind", function()
  local Pix = require("casino.lib.pix")
  local function blank()
    local c = Pix.canvas(V.DISPLAY_W, V.DISPLAY_H)
    c:fill(1, 1, c.w, c.h, Theme.C.deep)
    return { canvas = c }
  end
  local many, once = blank(), blank()
  for i = 0, 25 do V.displayDome(many, { rolling = Theme.motion(i / 5, 5, 2, 5) }) end
  V.displayDome(once, { rolling = Theme.motion(5, 5, 2, 5) })
  for y = 1, V.DISPLAY_H do
    for _, k in ipairs({ "ch", "fg", "bg" }) do
      T.eq(table.concat(many.canvas[k][y]), table.concat(once.canvas[k][y]), k .. " row " .. y)
    end
  end
end)

T.test("every craps sound is a real note, and touches match the drawn areas", function()
  local ok = { pling = true, bass = true, basedrum = true, xylophone = true, hat = true }
  for _, d in ipairs({ Sounds.land, Sounds.point, Sounds.natural, Sounds.made, Sounds.craps, Sounds.sevenout,
    Sounds.rattle(5), Sounds.delay(Sounds.made, 1) }) do
    for _, st in ipairs(d.steps) do T.truthy(ok[st[2]] and st[3] >= 0 and st[3] <= 24 and st[3] % 1 == 0) end
  end
  T.eq(Sounds.delay(Sounds.made, 1).steps[1][1], 1); T.eq(Sounds.made.steps[1][1], 0)
  for tab, list in pairs(V.areas) do
    for _, a in ipairs(list) do
      T.eq(V.betAt(tab, a[2], a[3]), a[1])
      T.eq(V.betAt(tab, a[2] + a[4] - 1, a[3] + a[5] - 1), a[1])
      T.neq(V.betAt(tab, a[2] + a[4], a[3]), a[1])
    end
  end
  T.eq(V.betAt("line", 1, 1), nil)
end)

T.test("before an update: bets that are up stay up with no rolls, then carry on", function()
  t = newTable(); plan(2, 4, 3, 3)
  play(function()
    phase("betting"); insert(1, 1)
    local seat = t.seats[1]
    press(1, "chip5"); bet(1, "pass"); bet(1, "place8")
    t:drain(true)
    bet(1, "field"); T.contains(seat.toast, "Updating"); T.eq(seat.new, { pass = 5, place8 = 6 })
    T.eq(t.play:idle(), false)
    press(1, "ready"); phase("roll"); T.eq(t.play:idle(), false)
    phase("betting") -- 6: the point
    agree(); T.eq(t.play:idle(), true); T.eq(up("d1"), { pass = 5, place8 = 6 })
    sleep(30); T.eq(t.play.phase, "betting"); T.eq(t.play.point, 6); T.eq(t.play:idle(), true)
    shows(1, "Updating. Your bets stay up")
    T.eq(t.play:displayState().banner, { "BACK IN A MINUTE", "TABLE", "UPDATE" })
    insert(2, 2); shows(2, "Updating. Back in a minute."); shows(2, "Your credits are safe")
    press(1, "remove"); bet(1, "place8"); agree()
    T.eq(up("d1"), { pass = 5 }); T.eq(t.play:idle(), true)
    press(1, "again"); T.eq(seat.new, {})
    t:drain(false)
    phase("result", 40) -- 6: made
    phase("betting"); agree()
    T.eq(up("d1"), {}); T.eq(B.bal.d1, 1005)
  end)
end, { timeout = 200 })
