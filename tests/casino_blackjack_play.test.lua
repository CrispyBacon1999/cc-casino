-- The real table and blackjack rounds, with stand-in cards and bank.
-- Needs monitors "seat1" and "seat2" (3x2 blocks).
package.path = "/?.lua;/?/init.lua;" .. package.path
local Runtime = require("casino.table.runtime")
local Rng = require("casino.lib.rng")
local B21 = require("casino.games.blackjack")
local Theme = require("casino.themes.blackjack")
local Sounds = require("casino.sounds.blackjack")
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
        if B.refuse and (not B.refuseExtra or p.stake > 0) then ok, err = false, B.refuse else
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

local t
local CFG = { chips = { 1, 5, 25, 100, 500 }, bettingTime = 20, confirmTime = 5, sounds = {} }
local function newTable(keep, o)
  o = o or {}
  if not keep then
    fs.delete("/casino_data"); fs.makeDir("/casino_data")
    cards, sounds, speakerBroken, monitorGone = {}, {}, false, nil
    newBank()
  end
  local tbl = Runtime.newTable({ id = o.id or 1, name = "T" .. (o.id or 1), game = "blackjack", speaker = "spk" .. (o.id or 1),
    seats = { { monitor = "seat1", drive = "drv1" }, { monitor = "seat2", drive = "drv2" } }, display = o.display },
    { cfg = CFG, client = B.client, rng = o.rng or Rng.fromSecret("play") })
  tbl:newSettings({ open = true, min = 5, max = 100, volume = 1, muted = false, reduced = false })
  return tbl
end

-- run body while the table runs; stops the table when body returns
local function play(body)
  local failed
  parallel.waitForAny(
    function() t:render() end, function() t:ui() end, function() t:lookups() end, function() t.money:run() end,
    function() while true do B.client:pump() os.queueEvent("casino_done") sleep(0.1) end end, -- like the real sender task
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


local RANK = { A = 1, J = 11, Q = 12, K = 13 }
-- the next cards dealt. Order: each player, the dealer's up card, each
-- player, the hole card, then whatever is drawn.
local function stack(text)
  local out = {}
  for r in text:gmatch("%w+") do out[#out + 1] = RANK[r] or tonumber(r) end
  while #out < 60 do out[#out + 1] = 10 end
  for _ = 1, 240 do out[#out + 1] = 5 end -- so it isn't time to shuffle
  t.money.st.game.shoe = { cards = out, pos = 1 }
end
local function bet(i, chips)
  press(i, "chip25")
  for _ = 1, chips or 1 do press(i, "bet") end
end
local function agree()
  untilTrue("payments", function() return t.money:settled() end)
  local mine, bank = {}, {}
  for a, p in pairs(t.money.st.players) do
    mine[a] = 0
    for _, n in pairs(p.bets) do mine[a] = mine[a] + n end
  end
  for a, p in pairs(B.pos) do bank[a] = p.stake end
  T.eq(mine, bank)
end
local function start(text, n) -- everyone bets 25 and the hand is dealt
  stack(text)
  for i = 1, n or 1 do bet(i) end
  for i = 1, n or 1 do press(i, "ready") end
end
local function myTurn(i)
  untilTrue("seat " .. i .. "'s turn", function()
    local hand = t.play.data and t.play.data.hand
    return t.play.phase == "turn" and hand.turn and hand.players[hand.turn.player].seat == i
  end, 20)
  sleep(0.1)
end

T.test("a whole round: hit, stand, a dealer draw and exact balances", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    start("5 10 6 6 9 10 4 10", 2) -- 5 6 and 10 9 against 6 and a hidden 10
    myTurn(1); T.eq(B.bal, { d1 = 975, d2 = 975, d3 = 1000 })
    shows(1, "YOUR TURN"); shows(2, "Waiting for seat 1")
    press(1, "hit"); myTurn(1); shows(1, "15")
    press(1, "stand"); myTurn(2); press(2, "stand")
    phase("result"); shows(1, "Dealer busts with 26"); shows(1, "Net +25")
    phase("betting"); agree()
    T.eq(B.bal, { d1 = 1025, d2 = 1025, d3 = 1000 })
    press(1, "again"); T.eq(t.seats[1].bet, 25)
  end)
end, { timeout = 120 })

T.test("a new shoe: the shuffle pause draws every screen, and an old shoe is replaced", function()
  t = newTable() -- no stacked shoe here: this has to be a real shuffle
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    bet(1); bet(2); press(1, "ready"); press(2, "ready")
    phase("deal", 5)
    T.eq(t.play.data.shuffled, true); T.eq(#t.money.st.game.shoe.cards, 312)
    T.eq(t.play.shown.dealer, 0)
    T.eq(t.play:state(t.seats[1]).hands[1].cards, {}) -- no cards seen yet
    shows(1, "Good luck"); T.eq(t.play:displayState().seats[1].status, "DEALING")
    untilTrue("dealt", function() return t.play.shown and t.play.shown.dealer == 2 end, 10)
    phase("result", 90); phase("betting"); agree()
    T.truthy(heard("hat") > 0)
    local first = t.money.st.game.shoe.cards
    t.money.st.game.shoe.pos = 300 -- past the cut
    for i = 1, 2 do press(i, "again"); press(i, "ready") end
    phase("deal", 5)
    T.eq(t.play.data.shuffled, true); T.neq(t.money.st.game.shoe.cards, first)
    untilTrue("dealt", function() return t.play.shown and t.play.shown.dealer == 2 end, 10)
  end)
end, { timeout = 200 })

T.test("betting: circle, undo, clear, limits and help", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    local seat = t.seats[1]
    press(1, "bet"); T.eq(seat.bet, 1)
    press(1, "ready"); T.contains(seat.toast, "minimum"); T.eq(seat.ready, false)
    bet(1, 3); T.eq(seat.bet, 76)
    press(1, "bet"); T.contains(seat.toast, "max"); T.eq(seat.bet, 76)
    press(1, "undo"); T.eq(seat.bet, 51)
    press(1, "clear"); T.eq(seat.bet, 0)
    press(1, "undo"); T.eq(seat.bet, 51)
    press(1, "help"); shows(1, "SPLIT"); tap(1, 28, 13); T.eq(seat.bet, 51)
    press(1, "closehelp")
    press(1, "again"); T.contains(seat.toast, "Clear your bet")
    remove(1); T.eq(seat.bet, 0)
  end)
  T.eq(B.bal.d1, 1000)
end, { timeout = 60 })

T.test("DEAL waits for seated players who haven't bet yet", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    stack("10 10 6 9 9 10 10")
    bet(1); press(1, "ready"); sleep(2)
    T.eq(t.play.phase, "betting"); T.eq(t.seats[1].ready, true)
    shows(1, "Waiting for the other players")
    bet(2); sleep(1); T.eq(t.play.phase, "betting") -- and while they're still choosing
    press(2, "ready"); phase("deal", 5)
    T.eq(#t.play.data.hand.players, 2)
  end)
end, { timeout = 60 })

T.test("DEAL doesn't wait past the timer, or for someone who leaves", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    local t0 = os.clock()
    start("10 6 9 10 10", 1)
    phase("deal", 25) -- nobody else bets: the timer deals
    local waited = os.clock() - t0
    T.truthy(waited > 15 and waited < 24, "waited " .. waited)
    T.eq(#t.play.data.hand.players, 1)
    myTurn(1); press(1, "stand"); phase("result"); phase("betting")
    start("10 6 9 10 10", 1); sleep(1)
    T.eq(t.play.phase, "betting")
    remove(2); phase("deal", 3)
  end)
end, { timeout = 120 })

T.test("DEAL doesn't wait for a card that can't bet", function()
  for _, why in ipairs({ "poor", "inactive", "frozen", "no screen", "update" }) do
    t = newTable()
    if why == "poor" then B.bal.d2 = 4 elseif why == "inactive" then B.bal.d2 = nil end
    play(function()
      phase("betting"); insert(1, 1); insert(2, 2)
      if why == "frozen" then t.seats[2].acct.frozen, t.seats[2].looked = true, os.clock() + 99 end
      if why == "no screen" then monitorGone = "seat2"; os.queueEvent("peripheral_detach", "seat2"); sleep(0.5) end
      stack("10 6 9 10 10"); bet(1)
      if why == "update" then t:drain(true) end
      press(1, "ready")
      local ok = pcall(phase, "deal", 4)
      T.truthy(ok, "waited for seat 2: " .. why)
      T.eq(#t.play.data.hand.players, 1)
    end)
    monitorGone = nil
    os.queueEvent("peripheral", "seat2")
  end
end, { timeout = 120 })

T.test("double and split: the bank approves first, then the cards come", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    start("8 6 8 10 3 10 10 10") -- split 8s into 8 3 and 8 10, then double the 11
    myTurn(1); press(1, "split")
    untilTrue("two hands", function() return #t.play.data.hand.players[1].hands == 2 end)
    myTurn(1); T.eq(B.bal.d1, 950); shows(1, "hand 1 of 2")
    press(1, "double")
    untilTrue("second hand", function() return t.play.phase == "turn" and t.play.data.hand.turn.hand == 2 end)
    T.eq(B.bal.d1, 925); shows(1, "DOUBLED")
    press(1, "stand"); phase("result")
    T.eq(t.play.data.results[1].credit, 150); phase("betting"); agree()
    T.eq(B.bal.d1, 1075)
  end)
end, { timeout = 120 })

T.test("a slow bank on a double: no card until it answers, and the clock can't run out", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    start("5 6 6 10 10 10")
    myTurn(1)
    local pump = B.client.pump
    B.client.pump = function() end
    press(1, "double"); phase("ask", 5)
    sleep(25) -- longer than a turn
    T.eq(t.play.phase, "ask"); T.eq(#t.play.data.hand.players[1].hands[1].cards, 2)
    shows(1, "Asking the bank"); T.eq(t.play:canLookup(), false)
    B.client.pump = pump
    phase("result"); T.eq(#t.play.data.hand.players[1].hands[1].cards, 3)
    phase("betting"); agree(); T.eq(B.bal.d1, 1050)
  end)
end, { timeout = 150 })

T.test("a refused double deals nothing, says why, and can't be used to stall", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    start("5 6 6 10 9 10")
    myTurn(1)
    B.refuse, B.refuseExtra = "over the house limit", true
    sleep(3)
    press(1, "double")
    untilTrue("refusal", function() return t.seats[1].toast and t.seats[1].toast:find("house limit") end)
    myTurn(1); T.eq(#t.play.data.hand.players[1].hands[1].cards, 2); T.eq(B.bal.d1, 975)
    T.truthy(t.play:timeLeft() <= 17, "the clock started over") -- 20, less the 3 already used
    press(1, "double"); T.contains(t.seats[1].toast, "house limit"); T.eq(#t.money:asks(), 0)
    press(1, "hit"); myTurn(1); press(1, "stand")
    phase("betting"); agree()
  end)
end, { timeout = 120 })

T.test("not enough credits: double and split are off", function()
  t = newTable()
  B.bal.d1 = 30
  play(function()
    phase("betting"); insert(1, 1)
    start("8 6 8 10")
    myTurn(1)
    press(1, "double"); T.contains(t.seats[1].toast, "Not enough")
    press(1, "split"); T.contains(t.seats[1].toast, "Not enough")
    T.eq(#t.money:asks(), 0)
  end)
end, { timeout = 60 })

T.test("insurance: each player chooses, and a dealer blackjack pays it", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    start("10 10 A 9 8 K", 2)
    phase("insurance"); shows(1, "Insurance?"); T.eq(t.play.shown.hole, false)
    press(1, "insure")
    untilTrue("insured", function() return t.play.data.hand.players[1].insurance == 12 end)
    T.eq(B.bal.d1, 963); T.eq(t.play.phase, "insurance")
    T.eq(t.play.data.results, nil) -- nothing is decided until everyone answers
    press(2, "decline")
    phase("result"); shows(1, "Dealer has blackjack"); shows(1, "Insurance won 24")
    phase("betting"); agree()
    T.eq(B.bal.d1, 1000 - 37 + 36); T.eq(B.bal.d2, 975)
  end)
end, { timeout = 120 })

T.test("insurance: a timeout, a missing card or a tiny bet means no insurance", function()
  t = newTable()
  t:newSettings({ open = true, min = 1, max = 100, volume = 1, muted = false, reduced = false })
  play(function()
    phase("betting"); sleep(0.6); insert(1, 1); insert(2, 2)
    stack("10 10 A 9 8 7")
    press(1, "chip1"); press(1, "bet"); bet(2)
    press(1, "ready"); press(2, "ready")
    phase("insurance")
    untilTrue("seat 1 skipped", function() return t.play.data.hand.players[1].insurance == 0 end, 3)
    T.eq(t.play.phase, "insurance")
    untilTrue("timeout", function() return t.play.phase ~= "insurance" end, 18)
    T.eq(t.play.data.hand.players[2].insurance, 0)
    myTurn(1); press(1, "stand"); myTurn(2); press(2, "stand"); phase("betting")
    start("10 10 A 9 8 7", 2)
    phase("insurance"); press(1, "decline"); remove(2)
    untilTrue("skipped", function() return t.play.phase ~= "insurance" end, 5)
  end)
end, { timeout = 150 })

T.test("a card pulled mid-hand stands, keeps its seat, and is still paid", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    start("10 10 6 9 8 10 10", 2)
    myTurn(1); remove(1); shows(1, "Seat in use")
    cards[1] = 3; os.queueEvent("disk", "drv1"); sleep(0.2); shows(1, "Seat in use")
    local t0 = os.clock()
    myTurn(2); T.truthy(os.clock() - t0 < 6)
    press(2, "stand"); phase("betting"); agree() -- the dealer busts with 26
    T.eq(B.bal, { d1 = 1025, d2 = 1025, d3 = 1000 })
    untilTrue("seat free", function() return not t.play:taken(t.seats[1]) and t.seats[1].acct end)
    shows(1, "TOUCH TO BET")
  end)
end, { timeout = 120 })

T.test("a card put back before its turn plays its hand; a timeout stands", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1); insert(2, 2)
    start("10 10 6 2 2 10 5 10", 2)
    myTurn(1); remove(2); sleep(0.3)
    cards[2] = 2; os.queueEvent("disk", "drv2"); sleep(0.3)
    press(1, "stand"); myTurn(2); shows(2, "YOUR TURN")
    press(2, "hit"); myTurn(2)
    local t0 = os.clock()
    phase("result", 30)
    T.truthy(os.clock() - t0 > 15, "the turn timer runs its full time")
    T.eq(#t.play.data.hand.players[2].hands[1].cards, 3)
  end)
end, { timeout = 150 })

T.test("results stay hidden until the cards are turned over, and so do balances", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    start("10 10 8 K 5") -- 18 against 20
    myTurn(1); press(1, "stand")
    phase("deal", 3)
    T.truthy(t.play.data.results, "already saved and paid")
    T.eq(t.play.shown.hole, false); T.eq(t.play:canLookup(), false)
    local s, d = t.play:state(t.seats[1]), t.play:displayState()
    T.eq(s.dealer, { 10, false }); T.eq(d.dealer, { 10, false }); T.eq(s.hands[1].outcome, nil)
    T.eq(d.seats[1].hands[1].outcome, nil); T.eq(s.balance, 975); T.eq(d.dealerBJ, false)
    phase("result"); T.eq(t.play:state(t.seats[1]).hands[1].outcome, "lose")
  end)
  -- a bust shows no total or status before its card
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    start("10 6 8 10 K")
    myTurn(1); press(1, "hit")
    untilTrue("card on its way", function() return t.play.move end, 3)
    T.eq(#t.play.data.hand.players[1].hands[1].cards, 3)
    local h = t.play:state(t.seats[1]).hands[1]
    T.eq(h.cards, { 10, 8 }); T.eq(h.done, false); T.eq(heard("bass"), 0)
    phase("result"); T.truthy(heard("bass") >= 2)
  end)
end, { timeout = 120 })

T.test("stopped mid-turn: the same cards and the same turn come back", function()
  t = newTable()
  local before
  play(function()
    phase("betting"); insert(1, 1)
    start("5 6 6 10 2 3 10")
    myTurn(1); press(1, "hit"); myTurn(1)
    before = textutils.serialize(t.money.st.round.data.hand.players[1].hands)
  end)
  sounds = {}
  t = newTable(true, { rng = Rng.fromSecret("different") })
  play(function()
    phase("turn", 5)
    T.eq(textutils.unserialize(textutils.serialize(t.play.data.hand.players[1].hands)), textutils.unserialize(before))
    T.eq(heard("hat"), 0) -- no dealing sounds
    shows(1, "YOUR TURN"); shows(1, "13")
    press(1, "hit"); myTurn(1); shows(1, "16") -- the next card in the saved shoe
    press(1, "stand"); phase("betting"); agree(); T.eq(B.bal.d1, 1025)
  end)
end, { timeout = 120 })

T.test("stopped while the bank decides a double: it's charged once and dealt once", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    start("5 6 6 10 10 10")
    myTurn(1)
    B.pump, B.client.pump = B.client.pump, function() end
    press(1, "double"); phase("ask", 5)
  end)
  B.client.pump = B.pump
  t = newTable(true)
  play(function()
    phase("result"); T.eq(#t.play.data.hand.players[1].hands[1].cards, 3)
    phase("betting"); agree(); T.eq(B.bal.d1, 1050)
  end)
end, { timeout = 120 })

T.test("stopped after the dealer played: the same result, paid once, with no old sounds", function()
  t = newTable()
  local saved
  play(function()
    phase("betting"); insert(1, 1)
    start("10 6 9 10 10")
    myTurn(1); press(1, "stand"); phase("deal", 3)
    saved = textutils.serialize(t.money.st.round.data.hand.dealer)
  end)
  sounds = {}
  t = newTable(true, { rng = Rng.fromSecret("different") })
  play(function()
    phase("result", 5)
    T.eq(textutils.serialize(t.play.data.hand.dealer), saved); T.eq(#sounds, 0)
    phase("betting"); agree(); T.eq(B.bal.d1, 1025); T.eq(B.settles, 1)
  end)
end, { timeout = 120 })

T.test("a slow bank at the start calls the round off; a closed table takes no bets", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    bet(1)
    local pump = B.client.pump
    B.client.pump = function() end
    press(1, "ready"); phase("void", 12); shows(1, "Returning bets")
    B.client.pump = pump
    phase("betting"); T.contains(t.seats[1].toast, "called off")
    agree(); T.eq(B.bal.d1, 1000); T.eq(t.money.st.game.shoe, nil)
    t:newSettings({ open = false, min = 5, max = 100, volume = 1, muted = false, reduced = false })
    sleep(0.6); tap(1, 28, 13); T.eq(t.seats[1].bet, 0); shows(1, "closed")
  end)
end, { timeout = 90 })

T.test("blackjack pays 3:2, and losing the speaker and a monitor changes nothing", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    start("A 9 K 10")
    phase("deal", 5)
    speakerBroken, monitorGone = true, "seat1"
    os.queueEvent("peripheral_detach", "seat1"); sleep(0.5)
    T.eq(t.seats[1].screen:ready(), false)
    phase("result")
    speakerBroken, monitorGone = false, nil
    os.queueEvent("peripheral", "seat1"); sleep(0.5)
    shows(1, "Net +37")
    phase("betting"); agree(); T.eq(B.bal.d1, 1037)
  end)
end, { timeout = 90 })

T.test("reduced motion: cards appear with no animation, and lights stay still", function()
  t = newTable()
  t:newSettings({ open = true, min = 5, max = 100, volume = 1, muted = true, reduced = true })
  play(function()
    phase("betting"); sleep(0.6); insert(1, 1)
    start("10 6 9 10 10")
    myTurn(1); T.eq(t.play:fps(), 0); press(1, "stand")
    while t.play.phase ~= "result" do T.eq(t.play.move, nil); sleep(0.05) end
    T.eq(#sounds, 0); T.eq(t.play:fps(), 0)
    local glow, velvet = t.play:lights(os.clock())
    T.eq({ glow, velvet }, { Theme.palette[Theme.C.glow], Theme.palette[Theme.C.light] })
  end)
end, { timeout = 60 })

T.test("every blackjack sound is a real note", function()
  local ok = { hat = true, snare = true, pling = true, chime = true, bell = true, bass = true }
  for name, d in pairs(Sounds) do
    for _, st in ipairs(d.steps) do
      T.truthy(ok[st[2]] and st[3] >= 0 and st[3] <= 24 and st[3] % 1 == 0, name)
    end
  end
end)

T.test("before an update: no new bets, but a hand can be finished", function()
  t = newTable()
  play(function()
    phase("betting"); insert(1, 1)
    T.eq(t.play:idle(), true)
    start("10 6 9 10 10", 1) -- 19 against 6, a hidden 10 and a 10
    myTurn(1); insert(2, 2)
    t:drain(true)
    T.eq(select(2, t.play:idle()), "a hand is being played")
    press(1, "stand")
    phase("result", 60); phase("betting"); agree()
    T.eq(t.play:idle(), true)
    for i = 1, 2 do shows(i, "Updating. Back in a minute."); shows(i, "Your credits are safe") end
    T.eq(t.play:displayState().banner, { "TABLE", "UPDATE" })
    -- a touch on a button that was on the screen a moment ago
    t.seats[1].screen.buttons = { { id = "again", x = 1, y = 1, w = 99, h = 99 } }
    tap(1, 2, 2); T.contains(t.seats[1].toast, "Updating"); T.eq(t.seats[1].bet, 0)
    t:drain(false)
    press(2, "bet"); T.eq(t.seats[2].bet, 1); T.eq(t.play:idle(), false)
    t:drain(true)
    T.eq(t.play:state(t.seats[2]).locked, nil, "a player with a bet keeps their buttons")
    press(2, "clear"); T.eq(t.play:idle(), true)
    shows(2, "Updating. Back in a minute.")
    t.seats[2].screen.buttons = { { id = "undo", x = 1, y = 1, w = 99, h = 99 } }
    tap(2, 2, 2); T.eq(t.seats[2].bet, 0); T.eq(t.play:idle(), true)
  end)
end, { timeout = 120 })
