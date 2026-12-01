-- Roulette rounds: betting -> confirm -> spin -> result -> betting.
local R = require("casino.games.roulette")
local V = require("casino.views.roulette")
local Theme = require("casino.themes.roulette")
local Sounds = require("casino.sounds.roulette")
local Card = require("casino.lib.card")
local W = require("casino.table.widgets")

local Play = {}
Play.__index = Play

Play.seatScreen = { palette = Theme.palette, minW = V.SEAT_W, minH = V.SEAT_H, border = Theme.C.deep }
Play.displayScreen = { palette = Theme.palette, minW = V.DISPLAY_W, minH = V.DISPLAY_H, border = Theme.C.deep }
Play.sounds = { land = Sounds.land }

local SPIN, QUICK = 7, 1.5 -- seconds; QUICK is for reduced motion or slow drawing
local RESULT = 6
local UNDO_MAX = 50

function Play.new(t)
  local self = setmetatable({ t = t, phase = "starting", turn = 0, double = t.def.double == true,
    history = {} }, Play)
  for i, n in ipairs(t.money.st.game.history or {}) do self.history[i] = n end
  for _, seat in ipairs(t.seats) do self:resetSeat(seat) end
  return self
end

function Play:resetSeat(seat)
  seat.stakes, seat.undo, seat.ready, seat.focus, seat.help = {}, {}, false, nil, false
  seat.last = nil
  seat.chip = seat.chip or self.t.cfg.chips[1]
end

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

function Play:canLookup() return self.phase == "betting" end

-- Bets that aren't confirmed yet belong to the card, so they go with it.
function Play:cardChanged(seat)
  self:resetSeat(seat)
  self:wake()
end

function Play:wake() os.queueEvent("casino_bets") end

-- this round's bet from the card in this seat
function Play:entry(seat)
  for _, b in ipairs(self.round and self.round.bets or {}) do
    if b.seat == seat.i and seat.card and seat.card.id == b.acct then return b end
  end
end

-- confirmed bets from a card that's no longer in this seat
function Play:taken(seat)
  for _, b in ipairs(self.round and self.round.bets or {}) do
    if b.seat == seat.i and not (seat.card and seat.card.id == b.acct) then return true end
  end
  return false
end

---------------------------------------------------------------- touches

local function setStakes(seat, stakes)
  seat.undo[#seat.undo + 1] = seat.stakes
  if #seat.undo > UNDO_MAX then table.remove(seat.undo, 1) end
  seat.stakes, seat.ready = stakes, false
end

-- why a seat can't bet now, or nil
function Play:blocked(seat)
  local t = self.t
  if not t.set then return "Waiting for the bank" end
  if t.client.fault then return "Table out of service - see an admin" end
  if not t.client:online() then return "Bank offline - please wait" end
  if not t.set.open then return "This table is closed" end
  if seat.card and t.money:isLate(seat.card.id) then return "Waiting for the bank to return your last bet" end
end

function Play:tooMuch(seat, stakes)
  local total = R.total(stakes)
  if total > self.t.set.max then return "Table max is " .. W.money(self.t.set.max) end
  if total > seat.acct.bal then return "Not enough credits" end
end

function Play:noRepeat(seat)
  if next(seat.stakes) then return "Clear your bets first" end
  if not seat.last then return "No bet to repeat yet" end
end

function Play:touch(seat, x, y)
  local t = self.t
  local hit = seat.screen:hit(x, y)
  local function refuse(why)
    t:say(seat, why)
    t.sound:play("refused")
  end
  if hit and hit.off then return refuse(hit.off) end
  if hit and hit.id == "eject" then Card.eject(seat.drive) return end
  if hit and hit.id == "closehelp" then seat.help = false t:dirty(seat) return end
  if seat.help or t:problem(seat) then return end
  if hit and hit.id == "help" then seat.help = true t:dirty(seat) return end

  local id = not hit and V.betAt(x, y, self.double)
  if not hit and not id then return end
  if self.phase ~= "betting" then return refuse("Betting is closed") end
  local why = self:blocked(seat)
  if why then return refuse(why) end

  -- before an update, bets already placed are still played
  if t.draining and (id or hit.id == "again" or hit.id == "undo" and not next(seat.stakes)) then
    return refuse(t.draining)
  end
  if id or hit.id == "again" then
    local stakes = id and copy(seat.stakes) or copy(seat.last)
    if id then stakes[id] = (stakes[id] or 0) + seat.chip end
    why = self:tooMuch(seat, stakes)
    if why then
      seat.focus = id or seat.focus
      return refuse(why)
    end
    setStakes(seat, stakes)
    seat.focus = id or nil
    t.sound:play("chip")
  elseif hit.id:find("^chip") then
    seat.chip = tonumber(hit.id:sub(5))
  elseif hit.id == "undo" then
    seat.stakes, seat.ready = table.remove(seat.undo), false
    if seat.focus and not seat.stakes[seat.focus] then seat.focus = nil end
    t.sound:play("undo")
  elseif hit.id == "clear" then
    setStakes(seat, {})
    seat.focus = nil
    t.sound:play("undo")
  elseif hit.id == "ready" then
    if not seat.ready and R.total(seat.stakes) < t.set.min then
      return refuse("Table minimum is " .. W.money(t.set.min))
    end
    seat.ready = not seat.ready
  end
  t:dirty(seat)
  t:dirtyPanel()
  self:wake()
end

---------------------------------------------------------------- drawing

function Play:simple()
  return self.t.anim.cap == 0 or self.t.set ~= nil and self.t.set.reduced == true
end

function Play:fps()
  if self.phase == "spin" then return self.quick and 0 or 10 end
  if self.phase == "result" then return self:simple() and 0 or 4 end
  if self.phase == "betting" and self.t.display and not self.deadline and not self:simple() then return 2 end
  return 0
end

local PHASE = { confirm = "CONFIRMING", spin = "NO MORE BETS", result = "RESULT" }

function Play:state(seat)
  local t = self.t
  local set = t.set or { min = 0, max = 0 }
  local s = { double = self.double, seat = seat.i, card = seat.card and seat.card.num, chips = t.cfg.chips,
    chip = seat.chip, stakes = seat.stakes, focus = seat.focus, ready = seat.ready, canUndo = #seat.undo > 0,
    noRepeat = self:noRepeat(seat), balance = seat.acct and seat.acct.bal, toast = seat.toast, min = set.min,
    max = set.max, history = self.history, turn = self.turn, ball = self.ball, window = self.window or 1,
    phaseText = PHASE[self.phase] }
  if self.phase == "betting" then
    s.time = self.deadline and (self.held or math.max(0, math.ceil(self.deadline - os.clock())))
    local why = self:blocked(seat)
    if why then s.hint, s.locked = why, why
    elseif t.draining and not next(seat.stakes) then s.hint, s.locked = "Your credits are safe", t.draining
    elseif seat.ready then s.hint = "Ready! Waiting for the other players"
    elseif next(seat.stakes) then s.hint = "Add more bets, or touch READY"
    else s.hint = "Pick a chip, then touch a number, a line or a box" end
  elseif self.phase == "result" then
    local b = self:entry(seat)
    s.result = self.result
    s.hint = ("%s %s wins"):format(R.label(self.result), R.color(self.result):upper())
    if b then s.bet, s.paid, s.stakes, s.waiting = b.total, b.paid, b.stakes, not t.money:payout(b) end
  else
    local b = self:entry(seat)
    if b then s.stakes = b.stakes end
    s.locked = self.phase == "confirm" and "Confirming bets with the bank..." or "No more bets. Good luck!"
    s.hint = s.locked
    if self.phase == "starting" then s.locked, s.hint = "Starting...", "Starting..." end
  end
  return s
end

function Play:drawSeat(seat)
  local screen = seat.screen
  if not screen:ready() then return end
  local s = self:state(seat)
  seat.spinning = false
  local title, detail = self.t:problem(seat)
  if self:taken(seat) then
    title, detail = "Seat in use", "The last player's bets are still being settled"
  elseif self:entry(seat) then
    title = nil -- a player with a confirmed bet always sees it
  end
  if title then
    s.title, s.detail = title, detail or ""
    s.hint = self:blocked(seat) or (self.phase == "betting" and (self.t.draining or "Place your bets") or s.hint)
    V.seatMessage(screen, s)
  elseif seat.help then
    V.seatHelp(screen, s)
  elseif self.phase == "spin" and not self.t.display and not self.quick then
    V.seatSpin(screen, s)
    seat.spinning = true
    V.seatWheel(screen)
  else
    V.seat(screen, s)
  end
end

function Play:displayState()
  local t = self.t
  local set = t.set or { min = 0, max = 0 }
  local s = { double = self.double, min = set.min, max = set.max, history = self.history, turn = self.turn,
    ball = self.ball, seats = {}, banner = { "NO MORE BETS", "GOOD", "LUCK" } }
  if self.phase == "betting" then
    s.time = self.deadline and (self.held or math.max(0, math.ceil(self.deadline - os.clock())))
    if not t.client:online() or not t.set then s.banner = { "PLEASE WAIT", "BANK", "OFFLINE" }
    elseif not set.open then s.banner = { "COME BACK SOON", "TABLE", "CLOSED" }
    elseif t.draining then s.banner = { "BACK IN A MINUTE", "TABLE", "UPDATE" }
    else s.banner = { "WELCOME", "PLACE A", "BET" } end
    if s.banner[2] == "BANK" or s.banner[2] == "TABLE" then s.time = nil end
  elseif self.phase == "result" then
    s.result = self.result
  end
  for i, seat in ipairs(t.seats) do
    local b = self:entry(seat)
    local st = "OPEN"
    if self:taken(seat) then st = "IN USE"
    elseif b and self.phase == "result" then
      st = V.outcome(b.total, b.paid)
      if st == "YOU WIN" then st = "WIN" end
    elseif b then st = "BETS IN"
    elseif seat.ready then st = "READY"
    elseif next(seat.stakes) then st = "BETTING"
    elseif seat.card then st = "SEATED" end
    s.seats[i] = st
  end
  return s
end

local function blend(a, b, f)
  local out = 0
  for _, m in ipairs({ 65536, 256, 1 }) do
    local x, y = math.floor(a / m) % 256, math.floor(b / m) % 256
    out = out + math.floor(x + (y - x) * f + 0.5) * m
  end
  return out
end

-- Draw what changed. `due` means the next animation frame is due.
function Play:draw(due)
  local t = self.t
  local now = os.clock()
  local moved = false
  if self.phase == "spin" and not self.quick and (due or t.displayDirty) then
    self.turn, self.ball = Theme.motion(now - self.spinAt, SPIN, self.result, self.double, self.turn0)
    moved = true
  elseif due and self.phase == "betting" then -- slow turn while nobody is betting
    self.turn, self.ball = (self.turn + 0.004) % 1, nil
    moved = true
  end

  if self.phase == "result" and due then -- one soft pulse a second
    local f = 0.5 + 0.5 * math.sin((now - self.resultAt) * 2 * math.pi)
    self.glow = blend(Theme.palette[Theme.C.glow], 0xFFF1BF, f)
  elseif self.phase ~= "result" then
    self.glow = Theme.palette[Theme.C.glow]
  end

  local mini = false
  for _, seat in ipairs(t.seats) do
    local spins = self.phase == "spin" and not t.display and not self.quick
    if spins and not mini and (seat.dirty or moved and seat.spinning) then
      V.miniWheel({ double = self.double, turn = self.turn, ball = self.ball })
      mini = true
    end
    if seat.dirty then
      seat.dirty = false
      self:drawSeat(seat)
    elseif moved and spins and seat.spinning and seat.screen:ready() then
      V.seatWheel(seat.screen)
    end
    if self.glow then seat.screen:color(Theme.C.glow, self.glow) end
  end

  local d = t.display
  if d and d:ready() then
    if t.displayDirty == "all" then
      V.display(d, self:displayState())
    else
      if moved then V.displayWheel(d, self) end
      if t.displayDirty == "panel" then V.displayPanel(d, self:displayState()) end
    end
    if self.glow then d:color(Theme.C.glow, self.glow) end
  end
  t.displayDirty = nil
end

-- Can this computer restart without interrupting anyone? false and why if not.
function Play:idle()
  if self.phase ~= "betting" or self.t.money.st.round then return false, "a round is being played" end
  for _, seat in ipairs(self.t.seats) do
    if next(seat.stakes) then return false, "bets are being placed" end
  end
  if #self.t.money.st.late > 0 then return false, "a late bet is being refunded" end
  return true
end

function Play:status()
  local seated = 0
  for _, s in ipairs(self.t.seats) do if s.card then seated = seated + 1 end end
  return ("%s, %d of %d seats"):format(self.phase, seated, #self.t.seats)
end

---------------------------------------------------------------- rounds

function Play:setPhase(name)
  self.phase = name
  self.t:dirty()
end

-- wait for betting to close; returns the bets to send to the bank
function Play:betting()
  local t = self.t
  self.deadline, self.held = nil, nil
  self:setPhase("betting")
  local shown
  while true do
    local now = os.clock()
    local any, allReady = false, true
    for _, seat in ipairs(t.seats) do
      if next(seat.stakes) then
        any = true
        allReady = allReady and seat.ready
      elseif t:mayBet(seat) and not t.money:isLate(seat.card.id) then -- a late refund stops that card betting
        allReady = false
      end
    end
    if not any then
      if self.deadline then
        self.deadline, self.held = nil, nil
        t:dirty()
      end
      t:applySettings()
    elseif not self.deadline then
      self.window = t.cfg.bettingTime
      self.deadline = now + self.window
      t:dirty()
    end

    local up = t.client:online() and not t.client.fault
    if self.deadline and not up then -- stop the clock while the bank is offline
      self.held = self.held or math.max(0, math.ceil(self.deadline - now))
    elseif self.held then
      self.deadline = now + math.max(self.held, 10)
      self.held = nil
    end
    if self.deadline and not self.held then
      local left = math.max(0, math.ceil(self.deadline - now))
      if allReady or now >= self.deadline then break end
      if left ~= shown then
        shown = left
        if left <= 5 then t.sound:play("hurry") end
        for _, seat in ipairs(t.seats) do seat.dirty = true end
        t:dirtyPanel()
      end
    end

    local timer = os.startTimer(0.25)
    while true do
      local ev, id = os.pullEvent()
      if ev == "casino_bets" or ev == "timer" and id == timer then break end
    end
    os.cancelTimer(timer)
  end

  self.deadline = nil
  local bets = {}
  for _, seat in ipairs(t.seats) do
    if next(seat.stakes) and not t:readCard(seat) and seat.card and seat.acct then
      local why = R.check(seat.stakes, t.set.min, t.set.max, self.double) or self:blocked(seat)
      if why then
        t:say(seat, why, 5)
        seat.stakes, seat.undo, seat.ready = {}, {}, false
      else
        bets[#bets + 1] = { seat = seat.i, acct = seat.card.id, num = seat.card.num, stakes = copy(seat.stakes),
          total = R.total(seat.stakes), risk = R.risk(seat.stakes, self.double) }
      end
    end
  end
  return bets
end

function Play:wait(untilTime)
  while os.clock() < untilTime do sleep(math.max(0.05, untilTime - os.clock())) end
end

-- Play the saved round to the end. restarted: the computer stopped during it,
-- so show the result without the spin or its sounds.
function Play:finishRound(restarted)
  local t = self.t
  local money = t.money

  if money.st.round.phase == "confirm" then
    self:setPhase("confirm")
    local round, out = money:confirm(function() return R.draw(t.rng, self.double) end,
      function(stakes, result) return R.payout(stakes, result, self.double) end)
    for _, o in ipairs(out) do
      local seat = t.seats[o.bet.seat]
      if seat and seat.card and seat.card.id == o.bet.acct then
        t:say(seat, "Not in this spin: " .. o.err, 6)
        seat.stakes, seat.undo, seat.ready, seat.focus, seat.last = {}, {}, false, nil, o.bet.stakes
        seat.gen, seat.looked = seat.gen + 1, nil
      end
    end
    if #out > 0 then t.sound:play("refused") end
    if not round then return end
  end

  -- The result and payouts are saved. Pay now; the screens catch up later.
  local round = money.st.round
  money:submitPayouts()
  self.round, self.result = round, round.result
  for _, seat in ipairs(t.seats) do
    local b = self:entry(seat)
    seat.gen = seat.gen + 1
    seat.ready = false
    if b and b.bal then seat.acct = seat.acct or { ok = true }; seat.acct.bal = b.bal end
  end

  if not restarted then
    t.sound:play("confirmed")
    t.sound:play("closed")
    t.anim:newRound()
    self.quick = self:simple()
    self.spinAt, self.turn0, self.ball = os.clock(), self.turn, nil
    self:setPhase("spin")
    if self.quick then
      self:wait(self.spinAt + QUICK)
    else
      t.sound:add(Sounds.spin(SPIN))
      self:wait(self.spinAt + Theme.landAt(SPIN))
      t.sound:play("land")
      self:wait(self.spinAt + SPIN)
      self.turn = Theme.motion(SPIN, SPIN, self.result, self.double, self.turn0)
    end
  end

  -- show the result
  self.ball = { angle = Theme.angleOf(self.result, self.double, self.turn), out = 0 }
  table.insert(self.history, 1, self.result)
  self.history[9] = nil
  self.resultAt = os.clock()
  local win, big = false, false
  for _, seat in ipairs(t.seats) do
    local b = self:entry(seat)
    if b then
      if b.bal then
        seat.acct = seat.acct or { ok = true }
        seat.acct.bal = b.bal + b.paid
      end
      seat.last = b.stakes
      win = win or b.paid > b.total
      big = big or b.paid >= b.total * 10
    end
    seat.stakes, seat.undo, seat.focus, seat.help = {}, {}, nil, false
  end
  self:setPhase("result")
  if win and not restarted then t.sound:play(big and "bigwin" or "win") end -- one sound, however many won
  self:wait(self.resultAt + RESULT)

  -- don't start another round until every payout is confirmed
  t:dirty()
  local history = copy(self.history)
  money:finish(function(game) game.history = history end)
  for _, seat in ipairs(t.seats) do
    seat.gen, seat.looked = seat.gen + 1, nil -- look the balance up again
  end
  self.round, self.result, self.ball = nil, nil, nil
end

function Play:run()
  self.t.money:dropUnsent()
  if self.t.money.st.round then self:finishRound(true) end
  while true do
    local bets = self:betting()
    if #bets > 0 then
      self.t.money:begin(bets)
      self:finishRound(false)
    end
  end
end

return Play
