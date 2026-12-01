-- Blackjack rounds:
--   betting -> confirm -> deal -> (insurance) -> turn ... -> result -> betting
-- "deal" is whenever cards are being shown, and "ask" is waiting for the bank
-- to approve a double or split. If the bank is too slow to approve the opening
-- bets, the round goes to "void" instead, before any card is dealt.
--
-- The saved hand (self.data.hand) can be ahead of the screens. self.shown
-- counts the cards players have seen, and every view is built from those.
local B = require("casino.games.blackjack")
local V = require("casino.views.blackjack")
local Theme = require("casino.themes.blackjack")
local Sounds = require("casino.sounds.blackjack")
local Hands = require("casino.table.hands")
local Card = require("casino.lib.card")
local W = require("casino.table.widgets")

local Play = {}
Play.__index = Play

Play.money = Hands
Play.seatScreen = { palette = Theme.palette, minW = V.SEAT_W, minH = V.SEAT_H, border = Theme.C.deep }
Play.displayScreen = { palette = Theme.palette, minW = V.DISPLAY_W, minH = V.DISPLAY_H, border = Theme.C.panel }
Play.sounds = Sounds

local TURN, INSURE, RESULT = 20, 15, 6 -- seconds
local CARD, FLIP = 0.35, 0.6           -- how long each card takes to show
local GRACE = 2                        -- after a card is removed, before its hand stands
local UNDO_MAX = 50

local function copy(t)
  local out = {}
  for k, v in pairs(t or {}) do out[k] = v end
  return out
end

function Play.new(t)
  local self = setmetatable({ t = t, phase = "starting" }, Play)
  for _, seat in ipairs(t.seats) do
    seat.chip = t.cfg.chips[1]
    self:resetSeat(seat)
  end
  return self
end

function Play:resetSeat(seat)
  seat.bet, seat.undo, seat.ready, seat.help, seat.last, seat.choice = 0, {}, false, false, nil, nil
end

function Play:wake() os.queueEvent("casino_bets") end

-- Never once the round is paid: the balance would give the result away.
function Play:canLookup()
  local money = self.t.money
  if not money:settled() or money:asks()[1] then return false end
  if self.phase == "betting" then return true end
  return (self.phase == "turn" or self.phase == "insurance") and self.data ~= nil and not self.data.results
end

---------------------------------------------------------------- whose hand

-- this seat's player number in the hand, if the same card is still here
function Play:index(seat)
  if not self.data or not seat.card then return nil end
  for i, p in ipairs(self.data.hand.players) do
    if p.seat == seat.i and p.acct == seat.card.id then return i end
  end
end

-- true if a card that's not in this seat has a bet here
function Play:taken(seat)
  local mine = seat.card and seat.card.id
  if self.data then
    for _, p in ipairs(self.data.hand.players) do
      if p.seat == seat.i and p.acct ~= mine then return true end
    end
    return false
  end
  local round = self.t.money.st.round
  for _, b in ipairs(round and round.bets or {}) do
    if b.seat == seat.i and b.acct ~= mine then return true end
  end
  return false
end

-- the seat of a player whose card is still in it, or nil
function Play:here(p)
  local seat = self.t.seats[p.seat]
  return seat and seat.card and seat.card.id == p.acct and seat or nil
end

-- Bets that aren't confirmed go with the card. A hand stays, and stands when
-- its turn comes unless the card is put back first.
function Play:cardChanged(seat)
  self:resetSeat(seat)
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

function Play:blocked()
  return self:offline() or (not self.t.set.open and "This table is closed") or nil
end

function Play:tooMuch(seat, bet)
  if bet > self.t.set.max then return "Table max is " .. W.money(self.t.set.max) end
  if bet > seat.acct.bal then return "Not enough credits" end
end

local function setBet(seat, bet)
  seat.undo[#seat.undo + 1] = seat.bet
  if #seat.undo > UNDO_MAX then table.remove(seat.undo, 1) end
  seat.bet, seat.ready = bet, false
end

function Play:noRepeat(seat)
  if seat.bet > 0 then return "Clear your bet first" end
  if not seat.last then return "No bet to repeat yet" end
end

-- why this seat can't pay for more right now, or nil
function Play:cantPay(seat, cost)
  local off = self:offline()
  if off then return off end
  if not seat.acct or not seat.acct.bal then return "Reading your card..." end
  if seat.acct.bal < cost then return "Not enough credits" end
end

-- Choices during a hand. The touch only records the choice; the game task
-- acts on it, so the hand has only one writer.
function Play:touchHand(seat, i, hit)
  local hand = self.data.hand
  if self.phase == "insurance" then
    local p = hand.players[i]
    if (hit.id == "insure" or hit.id == "decline") and p.insurance == nil and not seat.choice then
      seat.choice = hit.id
    end
  elseif self.phase == "turn" and hand.turn and hand.turn.player == i then
    local o = B.options(hand)
    if o and o[hit.id] and not seat.choice then seat.choice = hit.id end
  end
  self:wake()
end

function Play:touch(seat, x, y)
  local t = self.t
  local hit = seat.screen:hit(x, y)
  if not hit then return end
  local function refuse(why)
    t:say(seat, why)
    t.sound:play("refused")
  end
  if hit.off then return refuse(hit.off) end
  if hit.id == "eject" then Card.eject(seat.drive) return end
  if hit.id == "closehelp" then seat.help = false t:dirty(seat) return end
  if hit.id == "help" then seat.help = true t:dirty(seat) return end
  if seat.help or self:taken(seat) then return end
  local i = self:index(seat)
  if i then
    self:touchHand(seat, i, hit)
    t:dirty(seat)
    return
  end
  if t:problem(seat) then return end
  if self.phase ~= "betting" then return refuse("Betting is closed") end
  local why = self:blocked()
  if why then return refuse(why) end

  -- before an update, bets already placed are still played
  if t.draining and (hit.id == "bet" or hit.id == "again" or hit.id == "undo" and seat.bet == 0) then
    return refuse(t.draining)
  end
  if hit.id == "bet" or hit.id == "again" then
    local bet = hit.id == "again" and seat.last or seat.bet + seat.chip
    why = self:tooMuch(seat, bet)
    if why then return refuse(why) end
    setBet(seat, bet)
    t.sound:play("chip")
  elseif hit.id:find("^chip") then
    seat.chip = tonumber(hit.id:sub(5))
  elseif hit.id == "undo" then
    seat.bet, seat.ready = table.remove(seat.undo), false
    t.sound:play("undo")
  elseif hit.id == "clear" then
    setBet(seat, 0)
    t.sound:play("undo")
  elseif hit.id == "ready" then
    if not seat.ready and seat.bet < t.set.min then
      return refuse("Table minimum is " .. W.money(t.set.min))
    end
    seat.ready = not seat.ready
  end
  t:dirty(seat)
  self:dirtyDisplay()
  self:wake()
end

---------------------------------------------------------------- what players can see

function Play:dirtyDisplay()
  self.t.displayDirty = "all"
  self.t:poke()
end

function Play:simple()
  return self.t.anim.cap == 0 or self.t.set ~= nil and self.t.set.reduced == true
end

-- how far through turning over a card is: its width, and whether its face shows
local function turning(f)
  f = math.max(0, math.min(1, f))
  return math.max(0.15, math.abs(1 - 2 * f)), f >= 0.5
end

-- the dealer's cards as seen so far; the hole card is false until it's turned
function Play:dealerView()
  local sh, out, turn = self.shown, {}, nil
  for k = 1, sh.dealer do
    out[k] = (k ~= 2 or sh.hole) and self.data.hand.dealer[k]
  end
  local m = self.move
  if m and m.kind == "flip" then
    local part, face = turning(m.f or 0)
    turn = { index = 2, part = part }
    if face then out[2] = self.data.hand.dealer[2] end
  end
  return out, turn
end

-- one player's hands as seen so far
function Play:handsView(i)
  local hand, out = self.data.hand, {}
  local now = (self.phase == "turn" or self.phase == "ask") and hand.turn
  for j, h in ipairs(hand.players[i].hands) do
    local n = self.shown.players[i][j] or 0
    local seen = n == #h.cards -- nothing about a hand shows before its cards
    local cards = {}
    for k = 1, n do cards[k] = h.cards[k] end
    out[j] = { cards = cards, bet = h.bet, split = h.split, done = seen and h.done, doubled = seen and h.doubled,
      active = now and now.player == i and now.hand == j or false,
      outcome = self.phase == "result" and self.data.results[i].hands[j] or nil }
    -- with no shared display, the next card turns over here instead
    local m = self.move
    if m and m.kind == "card" and not self.t.display and m.player == i and m.hand == j and n < #h.cards then
      local part, face = turning(m.f or 0)
      out[j].next, out[j].turn = face and h.cards[n + 1], { index = n + 1, part = part }
    end
  end
  return out
end

function Play:timeLeft()
  if not self.deadline then return nil end
  return self.held or math.max(0, math.ceil(self.deadline - os.clock()))
end

local PHASE = { confirm = "CONFIRMING", void = "RETURNING BETS", deal = "DEALING", ask = "ASKING BANK", result = "RESULT" }

local function stakeOf(p)
  local n = p.insurance or 0
  for _, h in ipairs(p.hands) do n = n + h.bet end
  return n
end

-- adds what a player in the hand sees and can do
function Play:handState(seat, i, s)
  local hand = self.data.hand
  local p = hand.players[i]
  s.hands, s.stake, s.mode, s.wait = self:handsView(i), stakeOf(p), "wait", ""
  local cur = hand.turn and hand.players[hand.turn.player]
  if self.phase == "result" then
    local r = self.data.results[i]
    s.mode, s.won, s.lost, s.paid, s.stake = "result", r.won, r.lost, r.credit, r.stake
    s.waiting = not self.t.money:settled()
    if #r.hands == 1 and r.hands[1] == "blackjack" then s.banner = "BLACKJACK!" end
    if r.insurance == "win" then s.insured = "Insurance won " .. W.money(p.insurance * 2)
    elseif r.insurance == "lose" then s.insured = "Insurance lost " .. W.money(p.insurance) end
  elseif self.phase == "insurance" then
    s.hint = "The dealer shows an ace. Insurance?"
    if p.insurance ~= nil then
      s.wait, s.hint = "Waiting for the other players", p.insurance > 0 and "You're insured" or "No insurance"
    elseif seat.choice then
      s.wait = seat.choice == "insure" and "Asking the bank..." or "No insurance"
    elseif B.insuranceCost(p) == 0 then
      s.wait = "Your bet is too small to insure"
    else
      s.mode, s.insurance = "insurance", B.insuranceCost(p)
      s.noInsure = self:cantPay(seat, s.insurance)
    end
  elseif self.phase == "turn" and cur == p then
    s.mode, s.options = "play", B.options(hand)
    s.hint = #p.hands > 1 and ("Your turn: hand %d of %d"):format(hand.turn.hand, #p.hands) or "Your turn: choose what to do"
    local pay = self:cantPay(seat, s.options.cost)
    s.noDouble = s.options.double and (self.refused.double or pay) or nil
    s.noSplit = s.options.split and (self.refused.split or pay) or nil
    if seat.choice then s.mode, s.wait = "wait", "..." end
  elseif self.phase == "ask" then
    s.wait = cur == p and "Asking the bank..." or "Waiting for seat " .. (cur and cur.seat or "?")
    s.hint = s.wait
  elseif self.phase == "turn" then
    s.wait = "Waiting for seat " .. cur.seat
    s.hint = "Seat " .. cur.seat .. " is playing"
  else
    s.hint = self.dealerPlaying and "Dealer's turn" or "Dealing"
    s.wait = self.dealerPlaying and "The dealer is playing" or "Good luck!"
  end
end

function Play:state(seat)
  local t = self.t
  local set = t.set or { min = 0, max = 0 }
  local s = { seat = seat.i, card = seat.card and seat.card.num, chips = t.cfg.chips, chip = seat.chip,
    bet = seat.bet, ready = seat.ready, canUndo = #seat.undo > 0, noRepeat = self:noRepeat(seat),
    balance = seat.acct and seat.acct.bal, toast = seat.toast, min = set.min, max = set.max,
    time = self:timeLeft(), window = self.window or 1, phaseText = PHASE[self.phase], mode = "bet" }
  if self.data then
    s.dealer, s.dealerTurn = self:dealerView()
    s.hint = "Round in progress"
    local i = self:index(seat)
    if i then self:handState(seat, i, s) else s.mode = "watch" end
    if self.phase == "result" then
      s.hint = self.data.hand.dealerBJ and "Dealer has blackjack"
        or B.value(s.dealer) > 21 and "Dealer busts with " .. B.value(s.dealer) or "Dealer has " .. B.value(s.dealer)
    end
  elseif self.phase == "betting" then
    local why = self:blocked()
    if why then s.hint, s.locked = why, why
    elseif t.draining and seat.bet == 0 then s.hint, s.locked = "Your credits are safe", t.draining
    elseif seat.ready then s.hint = "Ready! Waiting for the other players"
    elseif seat.bet > 0 then s.hint = "Add chips, or touch DEAL"
    else s.hint = "Pick a chip, then touch the circle" end
  else
    s.locked = self.phase == "confirm" and "Confirming bets with the bank..."
      or self.phase == "void" and "The bank was too slow. Returning bets..." or "Starting..."
    s.hint = s.locked
  end
  return s
end

function Play:drawSeat(seat)
  local screen = seat.screen
  if not screen:ready() then return end
  local s = self:state(seat)
  local title, detail = self.t:problem(seat)
  if self:taken(seat) then
    title, detail = "Seat in use", "The last player's hand isn't finished. Put that card back to play it"
  elseif self:index(seat) then
    title = nil -- a player in the hand always sees it
  end
  if title then
    s.title, s.detail = title, detail or ""
    s.hint = self:offline() or (self.phase == "betting" and (self.t.draining or "Place your bets") or s.hint)
    V.seatMessage(screen, s)
  elseif seat.help then
    V.seatHelp(screen, s)
  else
    V.seat(screen, s)
  end
end

function Play:displayState()
  local t = self.t
  local set = t.set or { min = 0, max = 0 }
  local s = { min = set.min, max = set.max, seats = {}, time = self:timeLeft() }
  if self.data then
    local hand = self.data.hand
    s.dealer, s.dealerTurn = self:dealerView()
    s.dealerBJ = self.shown.hole and hand.dealerBJ
    s.timeText = self.phase == "insurance" and "INSURANCE" or hand.turn and "SEAT " .. hand.players[hand.turn.player].seat
    if self.move and self.move.kind == "card" then s.slide = { seat = self.move.seat, f = self.move.f or 0 } end
  elseif self.phase == "betting" then
    if self:offline() then s.time, s.banner = nil, { "BANK", "OFFLINE" }
    elseif not set.open then s.time, s.banner = nil, { "TABLE", "CLOSED" }
    elseif t.draining and not s.time then s.banner = { "TABLE", "UPDATE" } end
  elseif self.phase == "void" then
    s.banner = { "RETURNING", "BETS" }
  else
    s.banner = { "NO MORE", "BETS" }
  end
  for i, seat in ipairs(t.seats) do
    s.seats[i] = { status = self:taken(seat) and "IN USE" or seat.ready and "READY" or seat.bet > 0 and "BETTING"
      or seat.card and "SEATED" or nil }
  end
  for i, p in ipairs(self.data and self.data.hand.players or {}) do
    if s.seats[p.seat] then s.seats[p.seat] = { hands = self:handsView(i), status = "DEALING" } end
  end
  return s
end

---------------------------------------------------------------- drawing

function Play:fps()
  if self.move then return 10 end
  if self:simple() then return 0 end
  if self.phase == "result" or self.phase == "turn" then return 4 end
  if self.phase == "betting" and self.t.display and not self.deadline then return 2 end
  return 0
end

local function blend(a, b, f)
  local out = 0
  for _, m in ipairs({ 65536, 256, 1 }) do
    local x, y = math.floor(a / m) % 256, math.floor(b / m) % 256
    out = out + math.floor(x + (y - x) * f + 0.5) * m
  end
  return out
end

-- colors that glow: winners and the active hand, and (shared display only)
-- the velvet's light, which slowly brightens and dims between rounds
function Play:lights(now)
  local glow, velvet = Theme.palette[Theme.C.glow], Theme.palette[Theme.C.light]
  if self:simple() then return glow, velvet end
  if self.phase == "result" then
    glow = blend(glow, 0xFFFFFF, 0.35 + 0.35 * math.sin((now - self.resultAt) * 2 * math.pi))
  elseif self.phase == "turn" then
    glow = blend(glow, Theme.palette[Theme.C.gold], 0.5 - 0.5 * math.cos(now * math.pi))
  elseif self.phase == "betting" and not self.deadline then
    velvet = blend(velvet, 0xA8365A, 0.5 - 0.5 * math.cos(now * 2 * math.pi / 8))
  end
  return glow, velvet
end

-- Draw what changed. `due` means the next animation frame is due.
function Play:draw(due)
  local t = self.t
  local now = os.clock()
  local m = self.move
  if m then
    m.f = math.max(0, math.min(1, (now - m.at) / m.len))
    if due then
      t.displayDirty = "all"
      if m.kind == "flip" and not t.display then
        for _, seat in ipairs(t.seats) do seat.dirty = true end
      elseif not t.display and m.seat and t.seats[m.seat] then
        t.seats[m.seat].dirty = true
      end
    end
  end
  local glow, velvet = self:lights(now)
  for _, seat in ipairs(t.seats) do
    if seat.dirty then
      seat.dirty = false
      self:drawSeat(seat)
    end
    seat.screen:color(Theme.C.glow, glow)
  end
  local d = t.display
  if d and d:ready() then
    if t.displayDirty then V.display(d, self:displayState()) end
    d:color(Theme.C.glow, glow)
    d:color(Theme.C.light, velvet)
  end
  t.displayDirty = nil
end

-- Can this computer restart without interrupting anyone? false and why if not.
function Play:idle()
  if self.phase ~= "betting" or self.t.money.st.round then return false, "a hand is being played" end
  for _, seat in ipairs(self.t.seats) do
    if seat.bet > 0 then return false, "bets are being placed" end
  end
  if not self.t.money:settled() then return false, "payments aren't finished" end
  return true
end

function Play:status()
  local seated = 0
  for _, s in ipairs(self.t.seats) do if s.card then seated = seated + 1 end end
  return ("%s, %d of %d seats"):format(self.phase, seated, #self.t.seats)
end

---------------------------------------------------------------- showing cards

function Play:setPhase(name)
  self.phase = name
  self.t:dirty()
end

function Play:wait(untilTime)
  while os.clock() < untilTime do sleep(math.max(0.05, untilTime - os.clock())) end
end

-- Show one card (or turn over the hole card), then call seen().
function Play:showOne(kind, seat, seen, player, hand)
  local len = kind == "flip" and FLIP or CARD
  if self:simple() then
    self:wait(os.clock() + 0.1)
  else
    self.move = { kind = kind, seat = seat, at = os.clock(), len = len, player = player, hand = hand }
    self.t:poke()
    self:wait(self.move.at + len)
    self.move = nil
  end
  seen()
  self.t.sound:play(kind)
  self.t:dirty()
end

-- Nothing seen yet. Every player needs an entry from the start: the screens
-- can be drawn before the first card, such as during the shuffle.
local function newShown(hand)
  local sh = { dealer = 0, hole = false, players = {} }
  for i in ipairs(hand.players) do sh.players[i] = {} end
  return sh
end

-- everything already dealt, with no animation (after a restart)
function Play:showAll()
  local hand = self.data.hand
  local sh = newShown(hand)
  sh.dealer, sh.hole = #hand.dealer, hand.phase == "done"
  for i, p in ipairs(hand.players) do
    for j, h in ipairs(p.hands) do sh.players[i][j] = #h.cards end
  end
  self.shown = sh
end

-- Show every card that's been dealt but not seen, in the order a dealer would:
-- the deal, then the players' cards, the hole card, and the dealer's draws.
function Play:catchUp()
  local hand, sh = self.data.hand, self.shown
  local t = self.t
  for i, p in ipairs(hand.players) do
    for j = 1, #p.hands do sh.players[i][j] = sh.players[i][j] or 0 end
  end
  local function player(i, j)
    local p, h = hand.players[i], hand.players[i].hands[j]
    self:showOne("card", p.seat, function() sh.players[i][j] = sh.players[i][j] + 1 end, i, j)
    if sh.players[i][j] == #h.cards then
      if B.value(h.cards) > 21 then t.sound:play("bust")
      elseif B.isBlackjack(h) then t.sound:play("blackjack") end
    end
  end
  local function dealer() self:showOne("card", nil, function() sh.dealer = sh.dealer + 1 end) end

  for k = 1, 2 do
    if sh.dealer < k then
      for i in ipairs(hand.players) do
        if sh.players[i][1] < k then player(i, 1) end
      end
      dealer()
    end
  end
  for i, p in ipairs(hand.players) do
    for j, h in ipairs(p.hands) do
      while sh.players[i][j] < #h.cards do player(i, j) end
    end
  end
  if hand.phase == "done" then
    self.dealerPlaying = true
    t:dirty()
    if not sh.hole then
      self:showOne("flip", nil, function() sh.hole = true end)
      t.sound:play("reveal")
    end
    while sh.dealer < #hand.dealer do dealer() end
  end
end

---------------------------------------------------------------- changing the hand

-- The end of every change to a hand, in the same save: once the players are
-- done, the dealer plays and everyone is paid. Nobody has seen any of it yet,
-- so a restart can't change it.
function Play:commit(st, data)
  local hand = data.hand
  if hand.phase == "dealer" then B.dealerPlay(hand, st.game.shoe, self.t.rng) end
  if hand.phase == "done" and not data.results then
    data.results = B.results(hand)
    for _, r in ipairs(data.results) do self.t.money:settle(r.acct, r.credit, {}, 0) end
  end
end

-- deal a new hand, inside the save that opens the round
function Play:dealHand(st)
  local shuffled = false
  if not st.game.shoe or B.needShuffle(st.game.shoe) then
    st.game.shoe = B.newShoe(self.t.rng)
    shuffled = true
  end
  local list = {}
  for acct, p in pairs(st.players) do
    list[#list + 1] = { seat = p.seat, acct = acct, num = p.num, bet = p.bets.main }
  end
  local data = { hand = B.deal(st.game.shoe, list, self.t.rng), shuffled = shuffled }
  self:commit(st, data)
  return data
end

function Play:act(action)
  local hand = self.data.hand
  self.t.money:step(function(st)
    B.act(hand, st.game.shoe, self.t.rng, action)
    self:commit(st, self.data)
  end)
  self.refused = {}
end

-- Finish an extra bet the bank is deciding on: act on it, or say why not.
function Play:finishAsk(a)
  local t = self.t
  local hand = self.data.hand
  local p = hand.players[a.player]
  local reply = t.money:answer(a, function(st, ok)
    if a.kind == "insure" then
      B.insure(hand, a.player, ok)
    elseif ok then
      B.act(hand, st.game.shoe, t.rng, a.kind)
    end
    self:commit(st, self.data)
  end)
  local seat = self:here(p)
  if seat then
    seat.gen, seat.choice = seat.gen + 1, nil
    if reply.ok then
      seat.acct = seat.acct or { ok = true }
      seat.acct.bal = reply.bal
      t.sound:play("confirmed")
    else
      t:say(seat, (a.kind == "insure" and "No insurance: " or "Can't " .. a.kind .. ": ") .. tostring(reply.err), 5)
      t.sound:play("refused")
    end
  end
  if a.kind == "insure" then return end
  if reply.ok then
    self.refused = {}
    if a.kind == "split" then -- the second card becomes a hand of its own
      local counts = self.shown.players[a.player]
      counts[a.hand] = 1
      table.insert(counts, a.hand + 1, 1)
    end
  else
    self.refused[a.kind] = tostring(reply.err) -- so it can't be asked for again and again
  end
end

---------------------------------------------------------------- insurance and turns

-- wait for an event, or a quarter of a second
local function pause()
  local timer = os.startTimer(0.25)
  while true do
    local ev, id = os.pullEvent()
    if ev == "casino_bets" or ev == "casino_done" or ev == "timer" and id == timer then break end
  end
  os.cancelTimer(timer)
end

-- redraw the clock each second; returns what it now shows
function Play:tick(shown, hurry)
  local left = self:timeLeft()
  if left ~= shown then
    if hurry and left and left <= 5 and left > 0 then self.t.sound:play("hurry") end
    self.t:dirty()
  end
  return left
end

function Play:insurance()
  local t = self.t
  local money, hand = t.money, self.data.hand
  for _, seat in ipairs(t.seats) do seat.choice = nil end
  self.window = INSURE
  self.deadline = os.clock() + INSURE
  self:setPhase("insurance")
  t.sound:play("insurance")
  local shown
  while true do
    -- act on answers from the bank
    local open = {}
    for _, a in ipairs(copy(money:asks())) do
      if money:answered(a) then self:finishAsk(a) t:dirty() else open[a.player] = true end
    end
    local over = os.clock() >= self.deadline
    local waiting = false
    for i, p in ipairs(hand.players) do
      if p.insurance == nil and not open[i] then
        local seat = self:here(p)
        local cost = B.insuranceCost(p)
        local choice = seat and seat.choice
        if choice == "insure" and not self:cantPay(seat, cost) then
          seat.gen = seat.gen + 1
          money:ask({ acct = p.acct, id = "insurance", amount = cost, risk = B.risk("insurance", cost),
            kind = "insure", player = i })
          waiting = true
          t:dirty()
        elseif choice or over or not seat or cost == 0 then
          money:step(function() B.insure(hand, i, false) end)
          if seat then seat.choice = nil end
          t:dirty()
        else
          waiting = true
        end
      elseif open[i] then
        waiting = true
      end
    end
    if not waiting and B.insuranceDone(hand) then break end
    shown = self:tick(shown, true)
    pause()
  end
  self.deadline = nil
  money:step(function(st)
    B.closeInsurance(hand)
    self:commit(st, self.data)
  end)
end

-- one decision for the current hand
function Play:turn()
  local t = self.t
  local hand = self.data.hand
  local p = B.current(hand)
  local i, j = hand.turn.player, hand.turn.hand
  local key = i .. "/" .. j .. "/" .. #p.hands[j].cards .. "/" .. #p.hands
  for _, seat in ipairs(t.seats) do seat.choice = nil end
  -- after a refusal, the same decision carries on with the time it had left
  local left = self.turnKey == key and self.turnLeft or TURN
  if self.turnKey ~= key and self:here(p) then t.sound:play("turn") end
  self.turnKey, self.window = key, TURN
  self.deadline = os.clock() + math.max(3, left)
  self:setPhase("turn")
  local shown, gone, choice
  while true do
    local seat = self:here(p)
    local now = os.clock()
    if seat then
      gone = nil
      choice = seat.choice
      seat.choice = nil
      if choice == "double" or choice == "split" then
        local cost = B.options(hand).cost
        local why = self.refused[choice] or self:cantPay(seat, cost)
        if why then
          t:say(seat, why)
          choice = nil
        end
      end
    else
      gone = gone or now
    end
    if choice or now >= self.deadline or gone and now - gone >= GRACE then break end
    shown = self:tick(shown, seat ~= nil)
    pause()
  end
  self.turnLeft = self.deadline - os.clock()
  self.deadline = nil
  choice = choice or "stand"
  if choice == "double" or choice == "split" then
    local cost = B.options(hand).cost
    local seat = self:here(p)
    if seat then seat.gen = seat.gen + 1 end
    t.money:ask({ acct = p.acct, id = "extra", amount = cost, risk = B.risk(choice, cost), kind = choice,
      player = i, hand = j })
  else
    self:act(choice)
  end
end

---------------------------------------------------------------- rounds

-- wait for betting to close; returns the bets to send to the bank
function Play:betting()
  local t = self.t
  self.deadline, self.held = nil, nil
  t:applySettings()
  self:setPhase("betting")
  local shown
  while true do
    local now = os.clock()
    local any, allReady = false, true
    for _, seat in ipairs(t.seats) do
      if seat.bet > 0 then
        any = true
        allReady = allReady and seat.ready
      elseif t:mayBet(seat) then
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
    if self.deadline and self:offline() then -- stop the clock while the bank is offline
      self.held = self.held or math.max(0, math.ceil(self.deadline - now))
    elseif self.held then
      self.deadline = now + math.max(self.held, 10)
      self.held = nil
    end
    if self.deadline and not self.held then
      if allReady or now >= self.deadline then break end
      shown = self:tick(shown, true)
    end
    pause()
  end

  self.deadline = nil
  local list = {}
  for _, seat in ipairs(t.seats) do
    if seat.bet > 0 and not t:readCard(seat) and seat.card and seat.acct then
      local why = self:blocked() or self:tooMuch(seat, seat.bet)
        or (seat.bet < t.set.min and "Table minimum is " .. W.money(t.set.min)) or nil
      if why then
        t:say(seat, why, 5)
      else
        list[#list + 1] = { seat = seat.i, acct = seat.card.id, num = seat.card.num, add = { main = seat.bet },
          total = seat.bet, risk = B.risk("bet", seat.bet) }
        seat.last = seat.bet
      end
    end
  end
  return list
end

function Play:clearBets()
  for _, seat in ipairs(self.t.seats) do
    seat.bet, seat.undo, seat.ready, seat.choice = 0, {}, false, nil
    seat.gen = seat.gen + 1
  end
end

-- Open a saved round: returns true if there's a hand to play.
function Play:open(restarted)
  local t = self.t
  local money = t.money
  local round = money.st.round
  if round.phase == "confirm" and restarted then
    money:void() -- its players may have left, and nothing has been dealt
  elseif round.phase == "confirm" then
    self:setPhase("confirm")
    local what, refused = money:confirm(function(st) return self:dealHand(st) end)
    for _, r in ipairs(refused or {}) do
      local seat = t.seats[r.bet.seat]
      if seat.card and seat.card.id == r.bet.acct then t:say(seat, "Not in this round: " .. r.err, 6) end
    end
    if refused and #refused > 0 then t.sound:play("refused") end
    if what == "none" then
      self:clearBets()
      return false
    end
  end
  if round.phase == "void" then
    self:setPhase("void")
    local bets = round.bets
    money:returnBets()
    self:clearBets()
    for _, b in ipairs(bets) do
      local seat = t.seats[b.seat]
      if seat and seat.card and seat.card.id == b.acct then
        seat.looked = nil
        if seat.acct then t:say(seat, "Round called off: your bet was returned", 6) end
      end
    end
    return false
  end
  return true
end

function Play:finishRound(restarted)
  local t = self.t
  local money = t.money
  local round = money.st.round
  if not self:open(restarted) then return end

  self.data, self.refused, self.turnKey, self.dealerPlaying = round.data, {}, nil, false
  self.shown = newShown(self.data.hand)
  self:clearBets()
  if restarted then
    self:showAll()
  else
    for _, b in ipairs(round.bets) do
      local seat = t.seats[b.seat]
      if b.bal and seat and seat.card and seat.card.id == b.acct then
        seat.acct = seat.acct or { ok = true }
        seat.acct.bal = b.bal
      end
    end
    t.anim:newRound()
    t.sound:play("confirmed")
    t.sound:play("closed")
    self:setPhase("deal")
    if self.data.shuffled then
      t.sound:play("shuffle")
      self:wait(os.clock() + (self:simple() and 0.2 or 1))
    end
  end

  local hand = self.data.hand
  while true do
    local asks = money:asks()
    if asks[1] and hand.phase ~= "insurance" then
      self:setPhase("ask")
      self:finishAsk(asks[1])
    end
    self:setPhase("deal")
    self:catchUp()
    if hand.phase == "insurance" then self:insurance()
    elseif hand.phase == "play" and not money:asks()[1] then self:turn()
    elseif hand.phase == "done" then break end
  end

  -- everything has been shown: the results can be too
  self.resultAt = os.clock()
  local win, big = false, false
  for i, r in ipairs(self.data.results) do
    win = win or r.won > r.lost
    big = big or r.won - r.lost >= 2 * hand.players[i].bet
  end
  for _, seat in ipairs(t.seats) do
    local i = self:index(seat)
    -- after a restart, the balance is looked up once the round is over
    if i and not restarted and seat.acct and seat.acct.bal then
      seat.acct.bal = seat.acct.bal + self.data.results[i].credit
    end
    seat.help = false
  end
  self:setPhase("result")
  if win and not restarted then t.sound:play(big and "bigwin" or "win") end -- one sound, however many won
  self:wait(self.resultAt + RESULT)

  -- no new round until every payment is confirmed
  t:dirty()
  money:finish()
  for _, seat in ipairs(t.seats) do
    seat.gen, seat.looked = seat.gen + 1, nil -- look the balance up again
  end
  self.data, self.shown, self.dealerPlaying = nil, nil, false
end

function Play:run()
  if self.t.money.st.round then self:finishRound(true) end
  while true do
    local list = self:betting()
    if #list > 0 then
      self.t.money:begin(list)
      self:finishRound(false)
    else
      self:clearBets()
    end
  end
end

return Play
