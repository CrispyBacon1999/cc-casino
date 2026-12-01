-- Runs the game tables on this computer. This part is shared by every game:
-- seats, cards, balances, drawing, sound and the link to the bank. Each game's
-- rounds are in casino/play/<game>.lua.
local W = require("casino.table.widgets")
local Anim = require("casino.table.anim")
local Sound = require("casino.table.sound")
local Money = require("casino.table.client")
local Card = require("casino.lib.card")
local Net = require("casino.lib.net")
local Rng = require("casino.lib.rng")
local Sched = require("casino.lib.sched")
local Conf = require("casino.lib.conf")
local Updater = require("casino.lib.updater")

local Runtime = {}

local Table = {}
Table.__index = Table

function Runtime.newTable(def, ctx)
  local game = require("casino.play." .. def.game)
  -- slot machines have their own colors and sounds, so theirs are functions
  local function own(v) return type(v) == "function" and v(def) or v end
  local self = setmetatable({ def = def, name = def.name, title = def.name, cfg = ctx.cfg, client = ctx.client, rng = ctx.rng,
    anim = Anim.new(), seats = {} }, Table)
  self.sound = Sound.new({ name = def.speaker, groups = ctx.cfg.sounds, sounds = own(game.sounds) })
  -- a game with bets that stay up brings its own money code (casino/table/book.lua)
  self.money = (game.money or Money).open({ path = ("/casino_data/table_%d.dat"):format(def.id), client = ctx.client,
    tbl = def.name, id = def.id, confirm_s = ctx.cfg.confirmTime })
  for i, s in ipairs(def.seats) do
    self.seats[i] = { i = i, drive = s.drive, monitor = s.monitor, screen = W.screen(s.monitor, own(game.seatScreen)),
      gen = 0, dirty = true }
  end
  if def.display then self.display = W.screen(def.display, game.displayScreen) end
  self.displayDirty = "all"
  self.play = game.new(self)
  for _, seat in ipairs(self.seats) do self:readCard(seat, true) end
  return self
end

---------------------------------------------------------------- drawing

function Table:poke()
  if not self.poked then
    self.poked = true
    os.queueEvent("casino_draw")
  end
end

-- what needs drawing again: one seat, or with no argument every screen
function Table:dirty(seat)
  if seat then
    seat.dirty = true
  else
    for _, s in ipairs(self.seats) do s.dirty = true end
    self.displayDirty = "all"
  end
  self:poke()
end

function Table:dirtyPanel()
  self.displayDirty = self.displayDirty or "panel"
  self:poke()
end

function Table:say(seat, text, seconds)
  seat.toast, seat.toastEnd = text, os.clock() + (seconds or 2.5)
  self:dirty(seat)
end

function Table:render()
  local lastFrame, frames = nil, 0
  while true do
    self.poked = false
    local fps = self.play:fps()
    if fps > 0 and self.anim.cap > 0 then fps = math.min(fps, self.anim.cap) end
    local now = os.clock()
    local due = fps > 0 and (not lastFrame or now - lastFrame >= 1 / fps - 0.01)
    local work = due or self.displayDirty ~= nil
    for _, s in ipairs(self.seats) do work = work or s.dirty end
    if work then
      self.anim:frame(function()
        self.play:draw(due)
        for _, s in ipairs(self.seats) do s.screen:flush() end
        if self.display then self.display:flush() end
      end)
    end
    if due then
      if lastFrame and fps == frames then self.anim:missed(now - lastFrame, fps) end
      lastFrame, frames = now, fps
    elseif fps == 0 then
      lastFrame = nil
    end
    if not self.poked then
      if fps > 0 then
        local timer = os.startTimer(math.max(0.05, (lastFrame or now) + 1 / fps - os.clock()))
        while true do
          local ev, id = os.pullEvent()
          if ev == "casino_draw" or ev == "timer" and id == timer then break end
        end
        os.cancelTimer(timer)
      else
        os.pullEvent("casino_draw")
      end
    else
      os.pullEvent("casino_draw") -- always yield between frames
    end
  end
end

---------------------------------------------------------------- cards and touches

-- Check which card is in a seat's drive. Returns true if it changed.
function Table:readCard(seat, quiet)
  local card, err = Card.read(seat.drive)
  local was, now = seat.card and seat.card.id, card and card.id
  seat.cardErr = err
  if was == now then
    self:dirty(seat)
    return false
  end
  seat.card, seat.acct = card, nil
  seat.gen = seat.gen + 1 -- ignore balance replies for the previous card
  self.play:cardChanged(seat)
  if not quiet then self.sound:play(card and "card_in" or "card_out") end
  os.queueEvent("casino_card")
  self:dirty(seat)
  self:dirtyPanel()
  return true
end

-- Why this seat's card can't be used (a title and details), or nil if it can.
function Table:problem(seat)
  if not seat.card then
    if seat.cardErr then return seat.cardErr, "Use your casino card" end
    return "Insert your card", "Get one at the ATM"
  end
  local a = seat.acct
  if not a then return self.client:online() and "Reading your card..." or "Waiting for the bank..." end
  if a.err then return "This card isn't active", "Activate it at an ATM first" end
  if a.frozen then return "This card is blocked", "Please see an admin" end
end

-- Could a player with no bet still join this round? Blackjack and roulette wait
-- for them, but never past the betting timer, so someone who just sits there
-- can't stop the game.
function Table:mayBet(seat)
  if not seat.card or self.draining or not self.set or not self.set.open or not seat.screen:ready() then return false end
  local a = seat.acct
  if not a then return true end -- still reading the card
  return not self:problem(seat) and (a.bal or 0) >= self.set.min
end

function Table:ui()
  while true do
    local ev, a, b, c = os.pullEvent()
    if ev == "monitor_touch" then
      for _, seat in ipairs(self.seats) do
        if seat.monitor == a and seat.screen:ready() then
          -- check the card again: it may have been swapped a moment ago
          if not self:readCard(seat) then
            local x, y = seat.screen:point(b, c)
            self.play:touch(seat, x, y)
          end
        end
      end
    elseif ev == "disk" or ev == "disk_eject" or ev == "peripheral" or ev == "peripheral_detach" or ev == "monitor_resize" then
      for _, seat in ipairs(self.seats) do
        if a == seat.drive and ev ~= "monitor_resize" then self:readCard(seat) end
        if seat.screen:event(ev, a) then self:dirty(seat) end
      end
      if self.display and self.display:event(ev, a) then
        self.displayDirty = "all"
        self:poke()
      end
    end
  end
end

-- Balance lookups. Replies are ignored if the card or the round changed
-- meanwhile, so an old balance never replaces a newer one.
function Table:lookups()
  while true do
    for _, seat in ipairs(self.seats) do
      local stale = not seat.acct or os.clock() - (seat.looked or 0) > 10
      if seat.card and stale and self.play:canLookup() then
        local gen = seat.gen
        local r = self.client:call({ op = "balance", acct = seat.card.id })
        if r and gen == seat.gen and self.play:canLookup() and (r.ok or r.err == "unknown card") then
          seat.looked = os.clock()
          if not seat.acct or seat.acct.bal ~= r.bal or seat.acct.frozen ~= r.frozen or seat.acct.err ~= r.err then
            seat.acct = r
            self:dirty(seat)
          end
        end
      end
    end
    local timer = os.startTimer(1)
    while true do
      local ev, id = os.pullEvent()
      if ev == "casino_card" or ev == "timer" and id == timer then break end
    end
    os.cancelTimer(timer)
  end
end

-- refund wagers the bank approved too late for their round
function Table:refunds()
  while true do
    local found, l = self.money:refundOne()
    if found then
      for _, seat in ipairs(self.seats) do
        if seat.card and seat.card.id == l.acct then
          seat.gen, seat.looked = seat.gen + 1, nil
          self:dirty(seat)
        end
      end
    else
      os.pullEvent("casino_late")
    end
  end
end

-- clear old messages, and redraw when the bank link goes up or down
function Table:ticker()
  local online
  while true do
    local now = os.clock()
    for _, seat in ipairs(self.seats) do
      if seat.toast and now >= seat.toastEnd then
        seat.toast = nil
        self:dirty(seat)
      end
    end
    if self.client:online() ~= online then
      online = self.client:online()
      self:dirty()
    end
    sleep(0.5)
  end
end

-- settings from the bank; the game starts using them between rounds
function Table:newSettings(set)
  if type(set) ~= "table" or type(set.min) ~= "number" or type(set.max) ~= "number" then return end
  -- the name people see; self.name never changes, because the bank's records use it
  if type(set.title) == "string" then self.title = set.title end
  self.nextSet = set
  self.sound.muted = set.muted == true
  self.sound.volume = type(set.volume) == "number" and set.volume or 1
  if not self.set then
    self.set = set
    self:dirty()
  end
end

function Table:applySettings()
  local n, s = self.nextSet, self.set
  if n and n ~= s then
    local changed = not s or n.min ~= s.min or n.max ~= s.max or n.open ~= s.open or n.reduced ~= s.reduced
    self.set = n
    if changed then self:dirty() end
  end
end

-- Stop new bets before an update, or allow them again. This isn't the table's
-- open/closed setting, so a table that was closed on purpose stays closed.
function Table:drain(on)
  self.draining = on and "Updating. Back in a minute." or nil
  self:dirty()
  self.play:wake()
end

function Table:spawn()
  Sched.spawn(self.name .. " screens", function() self:render() end)
  Sched.spawn(self.name .. " touches", function() self:ui() end)
  Sched.spawn(self.name .. " balances", function() self:lookups() end)
  if self.money.run then
    Sched.spawn(self.name .. " payments", function() self.money:run() end)
  else
    Sched.spawn(self.name .. " refunds", function() self:refunds() end)
  end
  Sched.spawn(self.name .. " ticker", function() self:ticker() end)
  Sched.spawn(self.name .. " sound", function() self.sound:run() end)
  Sched.spawn(self.name .. " game", function() self.play:run() end)
end

---------------------------------------------------------------- whole computer

local function hello(client, tables, updater)
  local version = dofile("/casino/version.lua")
  while true do
    local list, note = {}, client.fault
    for i, t in ipairs(tables) do
      list[i] = { name = t.name, game = t.def.game }
      if not note and t.display and not t.display:ready() then note = t.title .. ": shared display is missing or too small" end
      for _, s in ipairs(t.seats) do
        if not note and not s.screen:ready() then note = ("%s: seat %d's screen is missing or too small"):format(t.title, s.i) end
      end
    end
    local r = client:call({ op = "hello", tables = list, version = version, note = note,
      update = updater:report() })
    if r then updater:reply(r) end
    if r and type(r.settings) == "table" then
      for _, t in ipairs(tables) do t:newSettings(r.settings[t.name]) end
    end
    sleep(5)
  end
end

local function menu(client, tables, cfg)
  while true do
    term.setBackgroundColor(colors.black)
    term.setTextColor(colors.white)
    term.clear()
    term.setCursorPos(1, 1)
    print("Casino tables  (computer " .. os.getComputerID() .. ")")
    print("Bank: " .. (client.fault or (client:online() and "online" or "offline")))
    for _, t in ipairs(tables) do
      print(("\n%s (%s): %s"):format(t.title, t.def.game, t.play:status()))
      if cfg.showTimings then
        local s = t.anim:stats()
        print((" drawing: %.1f ms average, %d ms for 95%%, %d ms worst"):format(s.avg, s.p95, s.worst))
        print((" %d frames, %d skipped, limit %d fps"):format(s.frames, s.skipped, s.cap))
      end
    end
    print("\nPress Q to stop. Rounds in progress are saved.")
    local timer = os.startTimer(2)
    local ev, v
    repeat ev, v = os.pullEvent() until ev == "char" or ev == "timer" and v == timer
    os.cancelTimer(timer)
    if ev == "char" and v:lower() == "q" then Sched.stop() return end
  end
end

function Runtime.run(node)
  local cfg = Conf.load()
  local client = Net.client({ bank = node.bank, key = node.key, path = "/casino_data/outbox.dat" })
  local ctx = { cfg = cfg, client = client, rng = Rng.open("/casino_data/rng.dat", node.key) }
  local tables = {}
  for i, def in ipairs(node.tables) do tables[i] = Runtime.newTable(def, ctx) end
  local updater = Updater.new({
    drain = function(on) for _, t in ipairs(tables) do t:drain(on) end end,
    safe = function()
      for _, t in ipairs(tables) do
        local ok, why = t.play:idle()
        if not ok then return false, t.title .. ": " .. why end
      end
      return client:idle()
    end })
  Net.openModem()
  Sched.spawn("receiver", function() client:receiver() end)
  Sched.spawn("sender", function() client:sender() end)
  Sched.spawn("hello", function() hello(client, tables, updater) end)
  Sched.spawn("updater", function() updater:run() end)
  for _, t in ipairs(tables) do t:spawn() end
  Sched.spawn("menu", function() menu(client, tables, cfg) end)
  Sched.run()
end

return Runtime
