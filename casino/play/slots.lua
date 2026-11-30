-- Slot machine rounds: betting -> confirm -> play -> betting.
-- A machine is a table with one seat. def.machine says which one it is.
local S = require("casino.games.slots")
local V = require("casino.views.slots")
local Theme = require("casino.themes.slots")
local Sounds = require("casino.sounds.slots")
local Card = require("casino.lib.card")

local Play = {}
Play.__index = Play

function Play.seatScreen(def)
  return { palette = Theme.palette(S.load(def.machine)), minW = V.SEAT_W, minH = V.SEAT_H, border = Theme.C.panel }
end
function Play.sounds(def) return Sounds.forMachine(S.load(def.machine)) end

-- How long things stay on screen, in seconds.
local CHANGE, SAY, AWARD = 0.5, 1.5, 1.5
local WIN, BIG, NEXT = 0.9, 2.5, 0.3
local QUICK = 0.8 -- each spin, for reduced motion or slow drawing
local PULSE = 5 -- winning cells pulse for this long once a round is over
local PICK, PICK_AUTO, PICK_DONE = 20, 0.6, 2.5 -- PICK: for each box, before one is opened for them

function Play.new(t)
  local m = S.load(t.def.machine)
  local self = setmetatable({ t = t, m = m, seat = t.seats[1], phase = "starting", win = 0 }, Play)
  local stops, grid = {}, {}
  for reel = 1, m.reels do
    stops[reel] = reel * 3
    grid[reel] = S.window(m.strips[reel], reel * 3, m.rows)
  end
  self.rest = { kind = "spin", mode = "base", stops = stops, grid = grid, wins = {} }
  self:clearShow()
  self:resetSeat(self.seat)
  return self
end

function Play:resetSeat(seat)
  seat.page, self.want, self.level = nil, nil, nil
end

-- back to still reels with no win, keeping the symbols they stopped on
function Play:clearShow()
  self.step, self.plan, self.start = self.rest, { stops = {}, tease = {}, length = 0 }, nil
  self.glow, self.before, self.banner, self.pick, self.win, self.pulseEnd = nil, nil, nil, nil, 0, nil
  for reel = 1, self.m.reels do self.plan.stops[reel] = 0 end
end

function Play:canLookup() return self.phase == "betting" end

-- A spin that isn't confirmed yet belongs to the card, so it goes with it.
function Play:cardChanged(seat)
  self:resetSeat(seat)
  if self.phase == "betting" then self:clearShow() end
  self:wake()
end

function Play:wake() os.queueEvent("casino_bets") end

-- this round's bet, if its card is still here
function Play:entry(seat)
  local b = self.round and self.round.bets[1]
  if b and seat.card and seat.card.id == b.acct then return b end
end

-- a confirmed bet from a card that's no longer here
function Play:taken(seat)
  return self.round ~= nil and self:entry(seat) == nil
end

---------------------------------------------------------------- touches

function Play:levels()
  local set = self.t.set
  return set and S.levels(self.m, set.min, set.max) or {}
end

-- The chosen bet level, or the closest allowed one below it (or the lowest).
-- Also returns its place in the list of levels, and how many there are.
function Play:betLevel()
  local levels = self:levels()
  local at = 1
  for i, level in ipairs(levels) do
    if self.level and level <= self.level then at = i end
  end
  return levels[at], at, #levels
end

-- why nobody can spin now, or nil
function Play:blocked(seat)
  local t = self.t
  if not t.set then return "Waiting for the bank" end
  if t.client.fault then return "Out of service. See an admin" end
  if not t.client:online() then return "Bank offline. Please wait" end
  if not t.set.open then return "This machine is closed" end
  if seat.card and t.money:isLate(seat.card.id) then return "Waiting for the bank to return your last bet" end
  if t.draining then return t.draining end
  if #self:levels() == 0 then return "No bets fit the limits. See an admin" end
end

function Play:touch(seat, x, y)
  local t = self.t
  local hit = seat.screen:hit(x, y)
  if not hit then return end
  local function refuse(why)
    t:say(seat, why)
    t.sound:play("refused")
  end
  if hit.id == "eject" then Card.eject(seat.drive) return end

  local box = tonumber(hit.id:match("^box(%d+)$"))
  if box then
    if self.pick and self:entry(seat) and self:openBox(box) then os.queueEvent("casino_pick") end
    return
  end
  if t:problem(seat) or self:taken(seat) then return end
  if self.phase ~= "betting" or self.want then return end
  if hit.id == "pays" then seat.page = 1
  elseif hit.id == "back" then seat.page = nil
  elseif hit.id == "next" then seat.page = seat.page % V.payPages(self.m) + 1
  elseif hit.off then return refuse(hit.off)
  elseif hit.id == "less" or hit.id == "more" then
    local _, at, count = self:betLevel()
    local to = at + (hit.id == "more" and 1 or -1)
    if to < 1 or to > count then return end -- the limits changed a moment ago
    self.level = self:levels()[to]
    self:clearShow() -- an old win would look as if it was for the new bet
    t.sound:play("chip")
  elseif hit.id == "spin" then
    local why = self:blocked(seat)
    local level = self:betLevel()
    if not why and S.bet(self.m, level) > seat.acct.bal then why = "Not enough credits" end
    if why then return refuse(why) end
    self.want = { level = level, acct = seat.card.id }
    seat.toast = nil
    self:wake()
  end
  t:dirty(seat)
end

---------------------------------------------------------------- drawing

function Play:simple()
  return self.t.anim.cap == 0 or self.t.set ~= nil and self.t.set.reduced == true
end

function Play:moving()
  return self.start ~= nil and not self.quick and os.clock() - self.start < self.plan.length
end

function Play:fps()
  if self:simple() then return 0 end
  if self:moving() then return 10 end
  -- a little longer than the pulse, to put the normal color back
  if self.pulseEnd and os.clock() < self.pulseEnd + 0.5 then return 4 end
  return 0
end

function Play:state(seat)
  local t, step = self.t, self.step
  local b = self:entry(seat)
  local level, at, count = self:betLevel()
  level = b and b.stakes.level or self.want and self.want.level or level or 1
  local s = { m = self.m, level = level, balance = seat.acct and seat.acct.bal, step = step, plan = self.plan,
    t = self.start and not self.quick and os.clock() - self.start or math.huge, glow = self.glow,
    before = self.before, win = self.win > 0 and self.win or nil, toast = seat.toast, page = seat.page,
    cost = b and b.total or nil }
  if self.phase == "betting" and not self.want then
    s.locked = self:blocked(seat)
    s.hint = self.played and "SPIN AGAIN?" or "TOUCH SPIN"
    if s.locked then s.hint = "" end
    s.lessOff = at <= 1 and "That's the smallest bet" or nil
    s.moreOff = at >= count and "That's the largest bet" or nil
  else
    s.hint = "GOOD LUCK"
    s.busy = self.phase == "starting" and "STARTING" or self.phase == "play" and "GOOD LUCK" or "CONFIRMING"
    if self.phase == "play" and step.mode ~= "base" then
      s.free = true
      s.busy = step.mode == "free" and "FREE SPINS" or step.kind == "respin" and "RESPINNING" or "BONUS"
      if step.mode == "free" and step.left then
        s.status = step.mult > 1 and ("%d LEFT PAYS x%d"):format(step.left, step.mult) or step.left .. " LEFT"
      end
    end
  end
  if self.banner then s.free, s.status = true, self.banner end
  return s
end

function Play:drawSeat(seat)
  local screen = seat.screen
  if not screen:ready() then return end
  local s = self:state(seat)
  self.showing = nil -- only the reels can be drawn on their own
  local title, detail = self.t:problem(seat)
  if self:taken(seat) then
    title, detail = "MACHINE IN USE", "The last spin is finishing"
  elseif self:entry(seat) then
    title = nil -- a player with a confirmed bet always sees it
  end
  if title then
    s.step, s.plan, s.t, s.glow = self.rest, { stops = {}, tease = {}, length = 0 }, math.huge, nil
    for reel = 1, self.m.reels do s.plan.stops[reel] = 0 end
    s.title, s.detail, s.card = title, self.phase == "betting" and self:blocked(seat) or detail, seat.card or seat.cardErr
    V.message(screen, s)
  elseif self.pick then
    s.pick, s.opened, s.done = self.pick.step, self.pick.opened, self.pick.done
    V.pick(screen, s)
  elseif seat.page then
    V.pays(screen, s)
  else
    V.seat(screen, s)
    self.showing = true
  end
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
  local seat = self.seat
  local base = seat.screen.o.palette[Theme.C.glow]
  local glow = base
  if self.pulseEnd and os.clock() < self.pulseEnd and not self:simple() then
    glow = blend(base, 0xFFFFFF, 0.2 + 0.2 * math.sin(os.clock() * 2 * math.pi))
  end
  seat.screen:color(Theme.C.glow, glow)
  if seat.dirty then
    seat.dirty = false
    self:drawSeat(seat)
  elseif due and self.showing and self:moving() and seat.screen:ready() then
    V.reels(seat.screen, self:state(seat))
  end
end

-- Can this computer restart without interrupting anyone? false and why if not.
function Play:idle()
  if self.phase ~= "betting" or self.want or self.t.money.st.round then return false, "a spin is being played" end
  if #self.t.money.st.late > 0 then return false, "a late bet is being refunded" end
  return true
end

function Play:status()
  return ("%s, %s, %s"):format(self.m.name, self.phase, self.seat.card and "card in" or "no card")
end

---------------------------------------------------------------- rounds

function Play:setPhase(name)
  self.phase = name
  self.t:dirty()
end

-- wait for a spin; returns its bet
function Play:betting()
  local t, seat = self.t, self.seat
  self:setPhase("betting")
  while true do
    t:applySettings()
    local want = self.want
    if want then
      -- check it all again: the card, limits or bank may have just changed
      local bet
      if not t:readCard(seat) and seat.card and seat.card.id == want.acct and seat.acct then
        local why = self:blocked(seat) or S.check(self.m, want.level, t.set.min, t.set.max)
        if why then
          t:say(seat, why, 4)
          t.sound:play("refused")
        else
          bet = { seat = 1, acct = want.acct, num = seat.card.num, total = S.bet(self.m, want.level),
            risk = S.risk(self.m, want.level),
            -- maxCoins matches what the bank reserves, even if this machine's
            -- file changes before the round is drawn
            stakes = { level = want.level, maxCoins = self.m.maxWin * self.m.cost } }
        end
      end
      if bet then
        self.level = want.level
        return bet
      end
      self.want = nil
      t:dirty()
    end
    local timer = os.startTimer(0.5)
    while true do
      local ev, id = os.pullEvent()
      if ev == "casino_bets" or ev == "timer" and id == timer then break end
    end
    os.cancelTimer(timer)
  end
end

function Play:wait(seconds)
  local stop = os.clock() + seconds
  while os.clock() < stop do sleep(math.max(0.05, stop - os.clock())) end
end

-- open a box in the pick bonus; returns true if it wasn't open
function Play:openBox(box)
  local p = self.pick
  if not p or p.done or #p.opened >= p.step.count or not p.step.prizes[box] then return false end
  for _, b in ipairs(p.opened) do if b == box then return false end end
  p.opened[#p.opened + 1] = box
  self.t.sound:play("open")
  self.t:dirty(self.seat)
  return true
end

-- If the player takes too long, or has left, boxes are opened for them. Their
-- prizes are already saved, so it makes no difference to what they win.
function Play:playPick(step)
  self.pick = { step = step, opened = {} }
  self.t:dirty()
  while #self.pick.opened < step.count do
    local before = #self.pick.opened
    local shown = os.clock()
    while #self.pick.opened == before do
      local limit = self:entry(self.seat) and PICK or PICK_AUTO
      local left = shown + limit - os.clock()
      if left <= 0 then
        local box = 1
        while not self:openBox(box) do box = box + 1 end
      else
        local timer = os.startTimer(left)
        while true do
          local ev, id = os.pullEvent()
          if ev == "casino_pick" or ev == "casino_card" or ev == "timer" and id == timer then break end
        end
        os.cancelTimer(timer)
      end
    end
  end
  self:wait(0.6)
  self.pick.done = true
  self.t:dirty()
  self:wait(PICK_DONE)
  self.pick = nil
end

local function cellsOf(step)
  local out = {}
  for _, w in ipairs(step.wins or {}) do
    for _, cell in ipairs(w.cells) do out[cell] = true end
  end
  return next(out) and out or nil
end

-- Show one step. Nothing here changes what's paid.
function Play:playStep(step, last)
  local t = self.t
  self.glow, self.pulseEnd = nil, nil
  if step.kind == "pick" then
    self:playPick(step)
  elseif step.kind == "award" then
    self.banner = self.banner or "BONUS"
    t.sound:play("bonus")
  else
    self.quick = self:simple()
    self.plan = Theme.plan(self.m, step)
    self.step, self.before = step, step.final ~= nil
    self.start = os.clock()
    t:dirty()
    if self.quick then
      self:wait(QUICK)
    else
      for _, part in ipairs(Sounds.reels(t.sound.lib, self.plan)) do t.sound:add(part) end
      self:wait(self.plan.length)
    end
    self.start = nil
    if step.final then
      t:dirty()
      self:wait(CHANGE)
      self.before = nil
      t.sound:play(t.sound.lib[step.effect] and step.effect or "strike")
      t:dirty()
      self:wait(CHANGE)
    elseif step.kind == "respin" then
      t.sound:play("lock")
    end
    self.rest = step
    self.glow = cellsOf(step)
  end
  self.win = step.total
  if step.say then
    self.banner = step.say.text
    t.sound:play(t.sound.lib[step.say.name] and step.say.name or "bonus")
  end
  if step.capped then self.banner = "MAX WIN!" end
  t:dirty()
  if step.say then self:wait(SAY)
  elseif step.kind == "award" then self:wait(AWARD)
  elseif not last then self:wait(step.pay > 0 and WIN or NEXT) end
  -- a feature's name stays up for its respins, but free spins show a count
  if not last and not (step.say and not step.say.name:find("^free") and step.say.name ~= "again") and step.kind ~= "respin" then
    self.banner = nil
  end
end

-- Could this saved step be drawn? Not if this machine's reels have changed
-- since it was saved. (What it pays never changes.)
function Play:drawable(step)
  local grid = step.final or step.grid
  if type(grid) ~= "table" or #grid ~= self.m.reels then return false end
  for _, reel in ipairs(grid) do
    if #reel ~= self.m.rows then return false end
  end
  return true
end

-- Play the saved round to the end. restarted: the computer stopped during it,
-- so show only how it ended, without the sounds.
function Play:finishRound(restarted)
  local t, seat, money = self.t, self.seat, self.t.money

  if money.st.round.phase == "confirm" then
    self:setPhase("confirm")
    local bet = money.st.round.bets[1]
    local round, out = money:confirm(function() return S.play(self.m, t.rng, bet.stakes.maxCoins) end,
      function(stakes, result) return S.payout(result, stakes.level) end)
    for _, o in ipairs(out) do
      if seat.card and seat.card.id == o.bet.acct then
        local why = o.err
        if why == "over the house limit" then why = "Too big for the house. Bet less" end
        t:say(seat, why, 6)
        seat.gen, seat.looked = seat.gen + 1, nil
      end
    end
    self.want = nil
    if #out > 0 then t.sound:play("refused") end
    if not round then return end
  end

  -- The result and payout are saved. Pay now; the screen catches up later.
  local round = money.st.round
  local b = round.bets[1]
  money:submitPayouts()
  self:clearShow()
  self.round, self.want, seat.page = round, nil, nil
  seat.gen = seat.gen + 1
  if b.bal and self:entry(seat) then
    seat.acct = seat.acct or { ok = true }
    seat.acct.bal = b.bal
  end

  local steps = round.result.steps
  if restarted then
    for _, step in ipairs(steps) do
      if step.grid and self:drawable(step) then self.rest = step end
    end
    self:clearShow()
    self.glow = cellsOf(self.rest)
    self.win = round.result.coins
    self:setPhase("play")
  else
    t.anim:newRound()
    self:setPhase("play")
    for i, step in ipairs(steps) do self:playStep(step, i == #steps) end
  end

  -- how it ended
  if b.bal and self:entry(seat) then
    seat.acct = seat.acct or { ok = true }
    seat.acct.bal = b.bal + b.paid
  end
  local sound = Sounds.win(b.total, b.paid)
  if b.paid > 0 then self.pulseEnd = os.clock() + PULSE end
  t:dirty()
  if sound and not restarted then t.sound:play(sound) end
  self:wait((restarted or sound == "bigwin") and BIG or sound and WIN or NEXT)

  -- don't start another round until the payout is confirmed
  money:finish()
  if not self:entry(seat) then self:clearShow() end -- it was for the last player
  self.round, self.banner, self.played = nil, nil, true
  seat.gen, seat.looked = seat.gen + 1, nil -- look the balance up again
  os.queueEvent("casino_card")
end

function Play:run()
  self.t.money:dropUnsent()
  if self.t.money.st.round then self:finishRound(true) end
  while true do
    local bet = self:betting()
    self.t.money:begin({ bet })
    self:finishRound(false)
  end
end

return Play
