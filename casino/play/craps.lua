-- Craps rounds: betting -> confirm -> roll -> result -> betting.
-- If the bank is too slow to approve new bets, confirm -> void -> betting.
-- Bets that stay up belong to their card. If the card leaves, the ones that
-- can be taken down go back to it. Locked ones stay up, and the table keeps
-- rolling until they win or lose.
local C = require("casino.games.craps")
local V = require("casino.views.craps")
local Theme = require("casino.themes.craps")
local Sounds = require("casino.sounds.craps")
local Sound = require("casino.table.sound")
local Book = require("casino.table.book")
local Card = require("casino.lib.card")
local W = require("casino.table.widgets")

local Play = {}
Play.__index = Play

Play.money = Book
Play.seatScreen = { palette = Theme.palette, minW = V.SEAT_W, minH = V.SEAT_H, border = Theme.C.deep }
Play.displayScreen = { palette = Theme.palette, minW = V.DISPLAY_W, minH = V.DISPLAY_H, border = Theme.C.deep }
Play.sounds = { land = Sounds.land, point = Sounds.point, natural = Sounds.natural, made = Sounds.made,
  craps = Sounds.craps, sevenout = Sounds.sevenout }

local ROLL, QUICK = 5, 1.5 -- seconds; QUICK is for reduced motion or slow drawing
local RESULT = 5
local SLIDE = 0.8 -- how long the puck takes to move
local AWAY = 10   -- betting time when only absent players have bets
local UNDO_MAX = 50

local function copy(t)
  local out = {}
  for k, v in pairs(t or {}) do out[k] = v end
  return out
end

local function merge(a, b)
  local out = copy(a)
  for id, s in pairs(b) do out[id] = (out[id] or 0) + s end
  return out
end

-- bet IDs with odds last, since they need their other bet first
local function inOrder(bets)
  local ids = {}
  for id in pairs(bets) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b)
    local x, y = a:find("odds") ~= nil, b:find("odds") ~= nil
    if x ~= y then return y end
    return a < b
  end)
  return ids
end

function Play.new(t)
  local st = t.money.st
  local self = setmetatable({ t = t, phase = "starting", history = copy(st.game.history), dice = st.game.dice,
    point = st.point }, Play)
  if st.round and st.round.phase == "drawn" then self.point = st.round.data.before end
  local d = self.dice or { 3, 4 }
  self.rolling = Theme.rest(d[1], d[2])
  for _, seat in ipairs(t.seats) do
    seat.tab, seat.chip = "line", t.cfg.chips[1]
    self:resetSeat(seat)
  end
  return self
end

function Play:resetSeat(seat)
  seat.new, seat.undo, seat.ready, seat.focus = {}, {}, false, nil
  seat.help, seat.taking, seat.last = false, false, nil
end

function Play:wake() os.queueEvent("casino_bets") end

-- Not while payments are on their way: the bank's balance is still behind.
function Play:canLookup() return self.phase == "betting" and self.t.money:settled() end

---------------------------------------------------------------- whose bets

function Play:player(seat)
  return seat.card and self.t.money.st.players[seat.card.id] or nil
end

-- What the roll did for this seat's card. While a roll is on screen, every
-- view uses this and not the saved bets, which are already past the result.
function Play:result(seat)
  return self.data and seat.card and self.data.results[seat.card.id] or nil
end

function Play:standing(seat)
  if self.data then
    local r = self:result(seat)
    return r and r.bets or {}
  end
  local p = self:player(seat)
  return p and p.bets or {}
end

function Play:bets(seat) return merge(self:standing(seat), seat.new) end

-- true if a card that isn't in this seat has bets placed here
function Play:taken(seat)
  local mine = seat.card and seat.card.id
  local st = self.t.money.st
  if self.data then
    for acct, r in pairs(self.data.results) do
      if r.seat == seat.i and acct ~= mine then return true end
    end
    return false
  end
  for acct, p in pairs(st.players) do
    if p.seat == seat.i and acct ~= mine then return true end
  end
  for _, b in ipairs(st.round and st.round.bets or {}) do
    if b.seat == seat.i and b.acct ~= mine then return true end
  end
  return false
end

-- Bets that aren't confirmed yet go with the card. betting() returns the ones
-- that are up and can come down. Any still up follow their card to another
-- seat, unless someone else has bets there.
function Play:cardChanged(seat)
  self:resetSeat(seat)
  local p = self:player(seat)
  if p and p.seat ~= seat.i and not self.data and not self.t.money.st.round and not self:taken(seat) then
    p.seat = seat.i
    self.t.money:save()
    self.t:dirty()
  end
  self:wake()
end

---------------------------------------------------------------- touches

-- why a seat can't use the bank now, or nil
function Play:offline()
  local t = self.t
  if not t.set then return "Waiting for the bank" end
  if t.client.fault then return "Table out of service - see an admin" end
  if not t.client:online() then return "Bank offline - please wait" end
end

-- why a seat can't make new bets now, or nil
function Play:blocked()
  return self:offline() or (not self.t.set.open and "Table closing: no new bets") or nil
end

local function setNew(seat, new)
  seat.undo[#seat.undo + 1] = seat.new
  if #seat.undo > UNDO_MAX then table.remove(seat.undo, 1) end
  seat.new, seat.ready = new, false
end

-- why these new bets are too much, or nil
function Play:tooMuch(seat, new)
  local total = C.total(self:standing(seat)) + C.total(new)
  if total > self.t.set.max then return "Table max in play is " .. W.money(self.t.set.max) end
  if C.total(new) > seat.acct.bal then return "Not enough credits" end
end

-- Try to add to a bet. Returns the reason if it can't.
function Play:add(seat, id, chip)
  local bets = self:bets(seat)
  local amount = C.step(id, chip)
  local max = C.maxOdds(bets, id, self.point)
  if max and max > (bets[id] or 0) then amount = math.min(amount, max - (bets[id] or 0)) end
  local why = C.canAdd(bets, id, amount, self.point)
  if why then return why end
  local new = copy(seat.new)
  new[id] = (new[id] or 0) + amount
  why = self:tooMuch(seat, new)
  if why then return why end
  setNew(seat, new)
end

-- which bet a take-down touch on this area means: odds first, then the bet
function Play:target(bets, id)
  local odds = V.oddsOf(id)
  return odds and bets[odds] and odds or id
end

-- Take a bet down. New bets just go; ones already up are returned by the bank.
function Play:take(seat, area)
  local t = self.t
  local bets = self:bets(seat)
  local id = self:target(bets, area)
  local why = C.canRemove(bets, id, self.point)
  if why then return why end
  local new, up = copy(seat.new), {}
  local standing = self:standing(seat)
  for _, x in ipairs(C.removeWith(bets, id)) do
    new[x] = nil
    if standing[x] then up[#up + 1] = x end
  end
  if #up == 0 then
    setNew(seat, new)
  else
    local point = t.money.st.point
    local back = t.money:takeDown(seat.card.id, up, function(left) return C.risk(left, point) end)
    seat.gen = seat.gen + 1 -- ignore balance replies from before this
    if seat.acct.bal then seat.acct.bal = seat.acct.bal + back end
    -- older undo steps might need a bet that just came down
    seat.new, seat.undo, seat.ready = new, {}, false
    t:say(seat, W.money(back) .. " credits returned")
  end
  seat.taking = false
  t.sound:play("undo")
end

-- REPEAT: the last bets this player made, if they're allowed now
function Play:again(seat)
  local bets, new = self:bets(seat), {}
  for _, id in ipairs(inOrder(seat.last)) do
    if not C.canAdd(bets, id, seat.last[id], self.point) then
      new[id] = seat.last[id]
      bets[id] = (bets[id] or 0) + new[id]
    end
  end
  if not next(new) then return "Those bets can't be made right now" end
  local why = self:tooMuch(seat, new)
  if why then return why end
  setNew(seat, new)
  self.t.sound:play("chip")
end

function Play:noRepeat(seat)
  if next(seat.new) then return "Undo your new bets first" end
  if not seat.last then return "No bets to repeat yet" end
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
  if seat.help or self:taken(seat) or t:problem(seat) then return end
  if hit and hit.id:find("^tab_") then seat.tab, seat.focus = hit.id:sub(5), nil t:dirty(seat) return end
  if hit and hit.id == "help" then seat.help = true t:dirty(seat) return end

  local area = not hit and V.betAt(seat.tab, x, y)
  if not hit and not area then return end
  if self.phase ~= "betting" then return refuse("Betting is closed") end
  local why

  -- Before an update, new bets already placed are still rolled, and bets that
  -- are up can still come down.
  if t.draining and (area and not seat.taking or hit and (hit.id == "again" or hit.id == "undo" and not next(seat.new))) then
    return refuse(t.draining)
  end
  if area and seat.taking then
    why = self:offline() or self:take(seat, area)
    seat.focus = area
  elseif area then
    why = self:blocked() or self:add(seat, V.oddsOf(area) or area, seat.chip)
    seat.focus = area
    if not why then t.sound:play("chip") end
  elseif hit.id:find("^chip") then
    seat.chip, seat.taking = tonumber(hit.id:sub(5)), false
  elseif hit.id == "remove" then
    seat.taking = not seat.taking
  elseif hit.id == "undo" then
    seat.new, seat.ready = table.remove(seat.undo), false
    t.sound:play("undo")
  elseif hit.id == "again" then
    why = self:blocked() or self:again(seat)
  elseif hit.id == "ready" then
    local total = C.total(self:bets(seat))
    if not seat.ready and next(seat.new) and total < t.set.min then
      why = "Table minimum in play is " .. W.money(t.set.min)
    else
      seat.ready, seat.taking = not seat.ready, false
    end
  end
  if why then refuse(why) end
  t:dirty(seat)
  t:dirtyPanel()
  self:wake()
end

---------------------------------------------------------------- drawing

function Play:simple()
  return self.t.anim.cap == 0 or self.t.set ~= nil and self.t.set.reduced == true
end

function Play:fps()
  if self.phase == "roll" then return self.quick and 0 or 10 end
  if self.phase == "result" then
    if self:simple() then return 0 end
    return os.clock() - self.resultAt < SLIDE + 0.3 and 10 or 4
  end
  if self.phase == "betting" and self.t.display and not self.deadline and not self:simple() then return 2 end
  return 0
end

local PHASE = { confirm = "CONFIRMING", void = "RETURNING BETS", roll = "NO MORE BETS", result = "RESULT" }

function Play:timeLeft()
  if self.phase ~= "betting" or not self.deadline then return nil end
  return self.held or math.max(0, math.ceil(self.deadline - os.clock()))
end

function Play:state(seat)
  local t = self.t
  local set = t.set or { min = 0, max = 0 }
  local bets = self:bets(seat)
  local s = { seat = seat.i, card = seat.card and seat.card.num, chips = t.cfg.chips, chip = seat.chip, tab = seat.tab,
    bets = bets, new = C.total(seat.new), inPlay = C.total(self:standing(seat)), focus = seat.focus,
    ready = seat.ready, canUndo = #seat.undo > 0, noRepeat = self:noRepeat(seat), taking = seat.taking, canTake = {},
    balance = seat.acct and seat.acct.bal, toast = seat.toast, min = set.min, max = set.max, history = self.history,
    point = self.point, dice = self.dice, rolling = self.rolling, window = self.window or 1, phaseText = PHASE[self.phase] }
  if self.phase == "betting" then
    s.time = self:timeLeft()
    local off, why = self:offline(), self:blocked()
    if off then s.hint, s.locked = off, off
    elseif why and not next(bets) then s.hint, s.locked = why, why
    elseif seat.taking then
      s.hint = "Touch a bet to take it down"
      for id in pairs(bets) do
        if id == self:target(bets, id) and not C.canRemove(bets, id, self.point) then s.canTake[id] = true end
      end
    elseif t.draining and not next(bets) then s.hint, s.locked = "Your credits are safe", t.draining
    elseif t.draining and not next(seat.new) then s.hint = "Updating. Your bets stay up"
    elseif why then s.hint = why .. ". Your bets keep playing"
    elseif seat.ready then s.hint = "Ready! Waiting for the other players"
    elseif next(bets) then s.hint = "Add or change bets, then touch READY"
    elseif self.point then s.hint = "Point is " .. self.point .. ". Pick a chip, then a bet. Try COME"
    else s.hint = "Pick a chip, then touch a bet. Try PASS LINE" end
  elseif self.phase == "result" then
    local d = self.data
    s.result, s.before, s.event = true, d.before, self.event
    s.hint = ("%d + %d: rolled %d"):format(d.dice[1], d.dice[2], d.dice[1] + d.dice[2])
    local r = self:result(seat)
    if r then
      s.won, s.lost, s.waiting = r.won, r.lost, not t.money:settled()
      s.winners, s.losers = r.win, r.lose
    end
  else
    s.locked = self.phase == "confirm" and "Confirming bets with the bank..."
      or self.phase == "void" and "The bank was too slow. Returning new bets..."
      or self.phase == "starting" and "Starting..." or "No more bets. Good luck!"
    s.hint = s.locked
  end
  return s
end

function Play:drawSeat(seat)
  local screen = seat.screen
  seat.rolling = false
  if not screen:ready() then return end
  local s = self:state(seat)
  local title, detail = self.t:problem(seat)
  if self:taken(seat) then
    title, detail = "Seat in use", "Another player's bets are still in play"
  elseif self:result(seat) then
    title = nil -- a player with bets always sees the roll
  end
  if title then
    s.title, s.detail = title, detail or ""
    s.hint = self:offline() or (self.phase == "betting" and (self.t.draining or "Place your bets") or s.hint)
    V.seatMessage(screen, s)
  elseif seat.help then
    V.seatHelp(screen, s)
  elseif self.phase == "roll" and not self.t.display and not self.quick then
    V.seatRoll(screen, s)
    V.seatDome(screen)
    seat.rolling = true
  else
    V.seat(screen, s)
  end
end

function Play:displayState()
  local t = self.t
  local set = t.set or { min = 0, max = 0 }
  local s = { min = set.min, max = set.max, history = self.history, point = self.point, puck = self.puck,
    dice = self.dice, rolling = self.rolling, seats = {}, time = self:timeLeft(), banner = { "NO MORE BETS", "DICE", "ROLLING" } }
  if self.phase == "betting" then
    if self:offline() then s.time, s.banner = nil, { "PLEASE WAIT", "BANK", "OFFLINE" }
    elseif not set.open and not s.time then s.banner = { "COME BACK SOON", "TABLE", "CLOSED" }
    elseif t.draining then s.banner = { "BACK IN A MINUTE", "TABLE", "UPDATE" }
    else s.banner = { "WELCOME", "PLACE A", "BET" } end
  elseif self.phase == "confirm" or self.phase == "void" then
    s.banner = { "PLEASE WAIT", "ASKING", "BANK" }
  elseif self.phase == "result" then
    s.result, s.event = true, self.event
  end
  for i, seat in ipairs(t.seats) do
    local r = self:result(seat)
    local st = "OPEN"
    if self:taken(seat) then st = "IN USE"
    elseif r and self.phase == "result" then
      st = V.outcome(r.won, r.lost):gsub("^YOU ", "")
    elseif r then st = "BETS IN"
    elseif seat.ready then st = "READY"
    elseif next(self:bets(seat)) then st = "BETTING"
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

-- the two colors that glow: winners and the puck, and the neon trim
function Play:lights(now)
  local glow, trim = Theme.palette[Theme.C.glow], Theme.palette[Theme.C.trim]
  if self:simple() then return glow, trim end
  if self.phase == "result" then
    local age = now - self.resultAt
    glow = blend(glow, 0xFFF6CC, 0.5 + 0.5 * math.sin(age * 2 * math.pi))
    -- a seven-out flashes the trim red once, then fades it back
    if self.event == "sevenout" and age < 1.2 then
      trim = blend(Theme.palette[Theme.C.red], trim, math.max(0, math.min(1, (age - 0.4) / 0.8)))
    end
  elseif self.phase == "betting" and not self.deadline and self.t.display then
    trim = blend(trim, Theme.palette[Theme.C.pink], 0.5 - 0.5 * math.cos(now * 2 * math.pi / 8))
  end
  return glow, trim
end

-- Draw what changed. `due` means the next animation frame is due.
function Play:draw(due)
  local t = self.t
  local now = os.clock()
  local moved, slid = false, false
  if self.phase == "roll" and not self.quick and (due or t.displayDirty) then
    local d = self.data.dice
    self.rolling = Theme.motion(now - self.rollAt, ROLL, d[1], d[2])
    moved = true
  end
  if self.phase == "result" and self.puckFrom and (due or t.displayDirty) then
    local f = (now - self.resultAt) / SLIDE
    if f >= 1 or self:simple() then
      self.puck, self.puckFrom = nil, nil
    else
      f = f * f * (3 - 2 * f)
      self.puck = self.puckFrom + (V.puckX(self.point) - self.puckFrom) * f
    end
    slid = true
  end

  local glow, trim = self:lights(now)
  local G, N = Theme.C.glow, Theme.C.trim
  local mini = false
  for _, seat in ipairs(t.seats) do
    local rolls = self.phase == "roll" and not t.display and not self.quick
    if rolls and not mini and (seat.dirty or moved and seat.rolling) then
      V.miniDome(self)
      mini = true
    end
    if seat.dirty then
      seat.dirty = false
      self:drawSeat(seat)
    elseif moved and rolls and seat.rolling and seat.screen:ready() then
      V.seatDome(seat.screen)
    end
    seat.screen:color(G, glow)
    seat.screen:color(N, trim)
  end

  local d = t.display
  if d and d:ready() then
    if t.displayDirty == "all" then
      V.display(d, self:displayState())
    else
      if moved then V.displayDome(d, self) end
      if slid then V.displayNumbers(d, self) end
      if t.displayDirty == "panel" then V.displayPanel(d, self:displayState()) end
    end
    d:color(G, glow)
    d:color(N, trim)
  end
  t.displayDirty = nil
end

-- Can this computer restart without interrupting anyone? false and why if not.
-- Bets that are up don't matter: they're saved, and carry on afterwards.
function Play:idle()
  if self.phase ~= "betting" or self.t.money.st.round then return false, "the dice are being rolled" end
  for _, seat in ipairs(self.t.seats) do
    if next(seat.new) then return false, "bets are being placed" end
  end
  if not self.t.money:settled() then return false, "payments aren't finished" end
  return true
end

function Play:status()
  local seated, up = 0, 0
  for _, s in ipairs(self.t.seats) do if s.card then seated = seated + 1 end end
  for _ in pairs(self.t.money.st.players) do up = up + 1 end
  return ("%s, %d of %d seats, %d with bets up"):format(self.phase, seated, #self.t.seats, up)
end

---------------------------------------------------------------- rounds

function Play:setPhase(name)
  self.phase = name
  self.t:dirty()
end

-- if the bank couldn't reserve enough for bets left up, return them
function Play:returnOver()
  local money = self.t.money
  local over = {}
  for acct, p in pairs(money.st.players) do if p.over then over[#over + 1] = acct end end
  for _, acct in ipairs(over) do
    local ids = {}
    for id in pairs(money.st.players[acct].bets) do ids[#ids + 1] = id end
    money:takeDown(acct, ids, function() return 0 end)
    for _, seat in ipairs(self.t.seats) do
      if seat.card and seat.card.id == acct then
        seat.gen, seat.looked = seat.gen + 1, nil
        self.t:say(seat, "House limit reached: your bets were returned", 6)
      end
    end
  end
end

-- Cards that aren't in any seat, and which of their bets can come down.
function Play:absent()
  local here, out = {}, {}
  for _, seat in ipairs(self.t.seats) do
    if seat.card then here[seat.card.id] = true end
  end
  for acct, p in pairs(self.t.money.st.players) do
    local ids = {}
    for id in pairs(p.bets) do
      if not here[acct] and not C.canRemove(p.bets, id, self.point) then ids[#ids + 1] = id end
    end
    if #ids > 0 then out[acct] = ids end
  end
  return out
end

-- When a card leaves, return its bets that aren't locked, the same as taking
-- them down. Locked bets can't be returned: leaving once a point is set would
-- be a free way out of them. Cards that leave during a roll, or while the bank
-- is offline, get theirs back afterwards.
function Play:returnAbsent()
  local t = self.t
  if self:offline() or not next(self:absent()) then return end
  -- check the drives again first: a card may have just come back
  for _, seat in ipairs(t.seats) do
    -- a drive that's missing (while chunks load, say) may still hold a card
    if not peripheral.hasType(seat.drive, "drive") then return end
    t:readCard(seat)
  end
  if self:offline() then return end
  local point = t.money.st.point
  for acct, ids in pairs(self:absent()) do
    t.money:takeDown(acct, ids, function(left) return C.risk(left, point) end)
  end
  t:dirty()
end

-- new bets that are still allowed, and why any were dropped
function Play:checkNew(seat)
  local bets, add, dropped = copy(self:standing(seat)), {}, nil
  for _, id in ipairs(inOrder(seat.new)) do
    local why = C.canAdd(bets, id, seat.new[id], self.point)
    if why then dropped = why
    else
      add[id] = seat.new[id]
      bets[id] = (bets[id] or 0) + add[id]
    end
  end
  return add, bets, dropped
end

-- wait for betting to close; returns the new bets to send to the bank
function Play:betting()
  local t = self.t
  self.deadline, self.held = nil, nil
  self:returnOver()
  t:applySettings()
  self:setPhase("betting")
  local shown, here, extended
  while true do
    self:returnAbsent()
    local now = os.clock()
    local anyNew, present, allReady = false, false, true
    for _, seat in ipairs(t.seats) do
      if next(seat.new) then anyNew = true end
      if seat.card and not self:taken(seat) and next(self:bets(seat)) then
        present = true
        allReady = allReady and seat.ready
      end
    end
    -- before an update, bets that are only staying up wait for it
    local active = anyNew or not t.draining and next(t.money.st.players) ~= nil
    if not anyNew then t:applySettings() end

    if not active then
      if self.deadline then
        self.deadline, self.held = nil, nil
        t:dirty()
      end
    elseif not self.deadline or present and not here and not extended then
      -- A player who comes back gets the full time, not what's left of the
      -- short wait used while only absent players have bets. Only once a
      -- roll, so nobody can stop the dice by moving a card in and out.
      extended = self.deadline ~= nil
      self.window = present and t.cfg.bettingTime or math.min(AWAY, t.cfg.bettingTime)
      self.deadline, self.held = now + self.window, nil
      t:dirty()
    elseif here and not present then -- everyone with bets has left
      self.deadline = math.min(self.deadline, now + AWAY)
      t:dirty()
    end
    here = present

    local up = not self:offline()
    if self.deadline and not up then -- stop the clock while the bank is offline
      self.held = self.held or math.max(0, math.ceil(self.deadline - now))
    elseif self.held then
      self.deadline = now + math.max(self.held, 10)
      self.held = nil
    end
    if self.deadline and not self.held then
      local left = math.max(0, math.ceil(self.deadline - now))
      if present and allReady or now >= self.deadline then break end
      if left ~= shown then
        shown = left
        if left <= 5 and present then t.sound:play("hurry") end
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
  local list = {}
  for _, seat in ipairs(t.seats) do
    seat.taking = false
    if next(seat.new) and not t:readCard(seat) and seat.card and seat.acct then
      local add, bets, dropped = self:checkNew(seat)
      local why = self:blocked() or (self:taken(seat) and "Another player's bets are in play here") or nil
      if not why and next(add) then
        why = self:tooMuch(seat, add)
          or (C.total(bets) < t.set.min and "Table minimum in play is " .. W.money(t.set.min)) or nil
      end
      if why or dropped then t:say(seat, why or dropped, 5) end
      if not why and next(add) then
        local p = self:player(seat)
        list[#list + 1] = { seat = seat.i, acct = seat.card.id, num = seat.card.num, add = add, total = C.total(add),
          risk = math.max(0, C.risk(bets, self.point) - (p and p.risk or 0)) }
        seat.last = add
      end
    end
  end
  return list
end

function Play:wait(untilTime)
  while os.clock() < untilTime do sleep(math.max(0.05, untilTime - os.clock())) end
end

-- clear new bets once the bank has dealt with them
function Play:clearNew()
  for _, seat in ipairs(self.t.seats) do
    seat.new, seat.undo, seat.ready = {}, {}, false
    seat.gen = seat.gen + 1
  end
end

-- Draw the dice and settle every player. This runs inside the one save that
-- makes the roll final, so it must not wait for anything.
function Play:drawRoll(st)
  local a, b = C.draw(self.t.rng)
  local before = st.point
  local after = C.nextPoint(before, a + b)
  local results, accts = {}, {}
  for acct in pairs(st.players) do accts[#accts + 1] = acct end
  for _, acct in ipairs(accts) do
    local p = st.players[acct]
    local r = C.roll(p.bets, before, a, b)
    local out = { bets = copy(p.bets), seat = p.seat, won = r.won, lost = r.lost, credit = r.credit, win = {}, lose = {} }
    for _, e in ipairs(r.events) do
      if e.what == "win" then out.win[e.id] = true elseif e.what == "lose" then out.lose[e.id] = true end
    end
    results[acct] = out
    self.t.money:settle(acct, r.credit, r.left, C.risk(r.left, after))
  end
  st.point = after
  local history = copy(st.game.history)
  table.insert(history, 1, a + b)
  history[9] = nil
  st.game.history, st.game.dice = history, { a, b }
  return { dice = { a, b }, before = before, after = after, results = results }
end

-- Play a saved round to the end. restarted: the computer stopped during it.
function Play:finishRound(restarted)
  local t = self.t
  local money = t.money
  local round = money.st.round

  if round.phase == "confirm" and restarted then
    money:void() -- its players may have left, and nothing has been drawn
  elseif round.phase == "confirm" then
    self:setPhase("confirm")
    local what, refused = money:confirm(function(st) return self:drawRoll(st) end)
    for _, r in ipairs(refused or {}) do
      local seat = t.seats[r.bet.seat]
      if seat.card and seat.card.id == r.bet.acct then t:say(seat, "Not in this roll: " .. r.err, 6) end
    end
    if refused and #refused > 0 then t.sound:play("refused") end
    if what == "none" then
      self:clearNew()
      return
    end
  end

  if round.phase == "void" then
    self:setPhase("void")
    local bets = round.bets
    money:returnBets()
    self:clearNew()
    for _, b in ipairs(bets) do
      local seat = t.seats[b.seat]
      if seat and seat.card and seat.card.id == b.acct then
        seat.looked = nil
        if seat.acct then t:say(seat, "Roll called off: your new bets were returned", 6) end
      end
    end
    return
  end

  -- The roll and every payment are saved. The screens catch up from here.
  self.data = round.data
  for _, b in ipairs(round.bets) do
    local seat = t.seats[b.seat]
    -- after a restart, this balance is from before the payout: look it up instead
    if b.bal and not restarted and seat and seat.card and seat.card.id == b.acct then
      seat.acct = seat.acct or { ok = true }
      seat.acct.bal = b.bal
    end
  end
  self:clearNew()

  local d = self.data.dice
  if not restarted then
    t.sound:play("confirmed")
    t.sound:play("closed")
    t.anim:newRound()
    self.quick = self:simple()
    self.rollAt = os.clock()
    self:setPhase("roll")
    if self.quick then
      self:wait(self.rollAt + QUICK)
    else
      t.sound:add(Sounds.rattle(ROLL))
      self:wait(self.rollAt + Theme.landAt(ROLL))
      t.sound:play("land")
      self:wait(self.rollAt + ROLL)
    end
  end

  -- show the result
  self.rolling, self.dice = Theme.rest(d[1], d[2]), d
  self.history = copy(money.st.game.history)
  self.event = C.event(self.data.before, d[1] + d[2])
  if not restarted and self.point ~= self.data.after and not self:simple() then
    self.puckFrom = V.puckX(self.point)
    self.puck = self.puckFrom
  end
  self.point = self.data.after
  self.resultAt = os.clock()
  local win, big = false, false
  for _, seat in ipairs(t.seats) do
    local r = self:result(seat)
    seat.focus, seat.help = nil, false
    if r then
      if not restarted and seat.acct and seat.acct.bal then seat.acct.bal = seat.acct.bal + r.credit end
    end
  end
  for _, r in pairs(self.data.results) do
    win = win or r.won > r.lost
    big = big or r.won - r.lost >= 10 * C.total(r.bets)
  end
  self:setPhase("result")
  if not restarted then
    t.sound:play(self.event)
    if win then -- one win sound, however many won, after the roll's own sound
      t.sound:add(Sounds.delay(Sound.COMMON[big and "bigwin" or "win"], t.sound.lib[self.event] and 0.7 or 0))
    end
  end
  self:wait(self.resultAt + RESULT)

  -- no new round until every payment is confirmed
  t:dirty()
  money:finish()
  for _, seat in ipairs(t.seats) do
    seat.gen, seat.looked = seat.gen + 1, nil -- look the balance up again
  end
  self.data, self.event, self.puck, self.puckFrom = nil, nil, nil, nil
  for _, seat in ipairs(t.seats) do -- bets follow cards that changed seats
    local p = self:player(seat)
    if p and p.seat ~= seat.i and not self:taken(seat) then
      p.seat = seat.i
      money:save()
    end
  end
end

function Play:run()
  if self.t.money.st.round then self:finishRound(true) end
  while true do
    local list = self:betting()
    if #list > 0 or next(self.t.money.st.players) then
      self.t.money:begin(list)
      self:finishRound(false)
    else
      self:clearNew()
    end
  end
end

return Play
