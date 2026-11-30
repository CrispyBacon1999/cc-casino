-- Blackjack screens. Each function draws a whole screen from a state table and
-- changes nothing else. The state only ever holds cards that players have
-- already seen, so nothing here can show a result too early.
local W = require("casino.table.widgets")
local Theme = require("casino.themes.blackjack")
local B = require("casino.games.blackjack")

local V = {}
local C = Theme.C

V.SEAT_W, V.SEAT_H = 57, 24
V.DISPLAY_W, V.DISPLAY_H = 79, 38

local LIGHT = { [C.cream] = true, [C.gold] = true, [C.bright] = true, [C.glow] = true, [C.green] = true, [C.dim] = true }
local function ink(bg) return LIGHT[bg] and C.black or C.cream end

---------------------------------------------------------------- shared parts

local function button(screen, id, x, y, w, h, label, bg, off, sub)
  screen:button({ id = id, x = x, y = y, w = w, h = h, label = label, off = off, sub = sub,
    bg = off and C.panel or bg, fg = off and C.dim or ink(bg) })
end

-- "18", or "7 or 17" while an ace could still be either
local function totalText(cards, final)
  if #cards == 1 and B.rank(cards[1]) == 1 then return "ACE" end
  local v, soft = B.value(cards)
  if soft and v < 21 and not final then return (v - 10) .. " or " .. v end
  return tostring(v)
end

-- Overlapping cards, centered in w cells. Every rank has to stay readable, so
-- at least 3 cells of each card show. If they can't all fit like that,
-- smaller cards are used. cards: numbers, or false for a face-down card.
-- turn: { index, part } makes one card narrower while it turns over.
local function fan(c, x, y, w, cards, size, turn)
  local n = #cards
  if n == 0 then return end
  local step = n > 1 and math.min(size.w + 1, math.floor((w - size.w) / (n - 1))) or 0
  if n == 1 or step >= 3 then
    local left = x + math.floor((w - size.w - step * (n - 1)) / 2)
    for i, card in ipairs(cards) do
      Theme.card(c, left + (i - 1) * step, y, card or nil, size, turn and turn.index == i and turn.part or nil)
    end
    return
  end
  local per = math.floor((w + 1) / 4)
  local gap = math.ceil(n / per) <= 3 and 2 or 1 -- a space between rows if they fit
  for i, card in ipairs(cards) do
    local row, col = math.floor((i - 1) / per), (i - 1) % per
    local count = math.min(per, n - row * per)
    Theme.tinyCard(c, x + math.floor((w - count * 4 + 1) / 2) + col * 4, y + row * gap, card or nil)
  end
end

local OUTCOME = { blackjack = { "BLACKJACK", C.glow }, win = { "WIN", C.glow }, push = { "PUSH", C.dim },
  lose = { "LOSE", C.rose }, bust = { "BUST", C.rose } }

local function handStatus(h)
  if h.outcome then return OUTCOME[h.outcome][1], OUTCOME[h.outcome][2] end
  if B.value(h.cards) > 21 then return "BUST", C.rose end
  if B.isBlackjack(h) then return "BLACKJACK", C.glow end
  if h.active then return "YOUR TURN", C.glow end
  if h.doubled then return "DOUBLED", C.dim end
  return h.done and "STAND" or "", C.dim
end

function V.outcome(won, lost)
  if won > lost then return "YOU WIN" end
  if won < lost then return "YOU LOSE" end
  return won > 0 and "EVEN" or "PUSH"
end

---------------------------------------------------------------- seat

local function topBar(c, s)
  c:fill(1, 1, V.SEAT_W, 2, C.panel)
  c:text(2, 1, "BLACKJACK", C.bright)
  c:text(2, 2, "Seat " .. s.seat .. (s.card and "  #" .. s.card or ""), C.dim)
  if s.balance then
    local bal = W.money(s.balance)
    c:text(V.SEAT_W - #bal, 1, bal, C.cream)
    c:text(V.SEAT_W - 7, 2, "credits", C.dim)
  end
  local hurry = s.time and s.time <= 5
  c:center(20, 1, 18, s.time and s.time .. "s" or s.phaseText or "", hurry and C.red or C.bright)
  if s.time then
    c:fill(20, 2, 18, 1, C.panel, "\140", C.woodDark)
    c:fill(20, 2, math.min(18, math.floor(18 * s.time / s.window + 0.5)), 1, C.panel, "\140", hurry and C.red or C.gold)
  end
  c:fill(1, 3, V.SEAT_W, 1, s.toast and C.red or C.gold)
  c:center(1, 3, V.SEAT_W, s.toast or s.hint or "", s.toast and C.cream or C.black)
end

local function dealerRow(c, s)
  c:fill(1, 4, V.SEAT_W, 5, C.velvet)
  if s.dealer then
    c:text(2, 5, "DEALER", C.bright)
    local open = {}
    for _, card in ipairs(s.dealer) do if card then open[#open + 1] = card end end
    local hidden = #open < #s.dealer
    c:text(2, 6, hidden and "shows" or "has", C.dim)
    if #open > 0 then c:text(2, 7, totalText(open, not hidden), C.cream) end
    fan(c, 10, 4, 34, s.dealer, Theme.MEDIUM, s.dealerTurn)
  else
    c:center(10, 5, 34, "Blackjack pays 3:2", C.bright)
    c:center(10, 6, 34, "Dealer stands on all 17s", C.dim)
    c:center(10, 7, 34, "Insurance pays 2:1", C.dim)
  end
  c:fill(1, 9, V.SEAT_W, 1, C.velvet, "\140", C.gold)
end

-- the player's hands, side by side: up to four
local function hands(c, s)
  c:fill(1, 10, V.SEAT_W, 7, C.deep)
  local n = #s.hands
  local w = n == 1 and 40 or math.floor((V.SEAT_W - 2 - (n - 1)) / n)
  local left = math.floor((V.SEAT_W - (w * n + n - 1)) / 2) + 1
  for i, h in ipairs(s.hands) do
    local x = left + (i - 1) * (w + 1)
    local bg = h.active and C.light or C.deep
    c:fill(x, 10, w, 7, bg)
    local all = h.cards
    if h.next ~= nil then -- the next card, turning over
      all = { table.unpack(h.cards) }
      all[#all + 1] = h.next
    end
    fan(c, x, 10, w, all, Theme.MEDIUM, h.turn)
    if h.active then -- spotlight, framed at the sides so color isn't the only cue
      c:fill(x, 10, 1, 7, bg, "\149", C.glow)
      for y = 10, 16 do c:text(x + w - 1, y, "\149", bg, C.glow) end
    end
    local status, col = handStatus(h)
    local total = #h.cards > 0 and totalText(h.cards, h.done or h.outcome) or ""
    if n > 2 then
      c:center(x + 1, 15, w - 2, total, C.cream)
    else -- the total, then its status in its own color
      local both = total .. (status ~= "" and "  " .. status or "")
      local at = x + 1 + math.floor((w - 2 - #both) / 2)
      c:text(at, 15, total, C.cream)
      if status ~= "" then c:text(at + #total + 2, 15, status, col) end
    end
    c:center(x + 1, 16, w - 2, n > 2 and status ~= "" and status or "Bet " .. W.fit(h.bet, w - 6), n > 2 and col or C.cream)
  end
end

-- no usable card, or a message that needs the whole screen
function V.seatMessage(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  W.title(c, 1, 7, V.SEAT_W, "BLACKJACK", C.bright, 2)
  c:center(1, 12, V.SEAT_W, "* VELVET LOUNGE *", C.gold)
  c:center(1, 15, V.SEAT_W, s.title, C.cream)
  c:center(1, 17, V.SEAT_W, s.detail or "", C.dim)
  if s.card then button(screen, "eject", 23, 20, 13, 3, "EJECT", C.wood) end
end

local HELP = {
  "Get closer to 21 than the dealer without going over.",
  "Aces count as 1 or 11. J, Q and K count as 10.",
  "",
  "HIT      take a card       STAND  keep your cards",
  "DOUBLE   on two cards: double the bet, take one card",
  "SPLIT    two cards worth the same: play them as two",
  "         hands, up to 4. Aces get one card each.",
  "",
  "An ace and a 10-value card is BLACKJACK: it pays 3:2.",
  "After a split, it's just 21 and pays 1:1.",
  "INSURANCE costs half your bet. It pays 2:1 if the",
  "dealer has blackjack. Payouts round down.",
  "If your time runs out or your card is out, you stand.",
}
function V.seatHelp(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  for i, line in ipairs(HELP) do c:text(3, 4 + i, line, C.cream) end
  c:center(1, 19, V.SEAT_W, ("Bets %s to %s. Doubles and splits can go over"):format(W.fit(s.min, 6), W.fit(s.max, 7)), C.gold)
  button(screen, "closehelp", 23, 21, 13, 3, "BACK", C.bright)
end

function V.seat(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  dealerRow(c, s)

  if s.mode == "bet" then
    -- a taller stack for a bigger bet, in the color of the largest chip in it
    local stack = s.bet == 0 and 0 or math.min(5, 1 + math.floor(math.log(s.bet) / math.log(4)))
    local color = Theme.chips[1]
    for i, v in ipairs(s.chips) do if s.bet >= v then color = Theme.chips[i] end end
    Theme.circle(44, 24, stack, color):stamp(c, 18, 10, Theme.rgb)
    screen.buttons[#screen.buttons + 1] = { id = "bet", x = 18, y = 10, w = 22, h = 8 }
    c:text(3, 12, "Your bet", C.dim)
    -- the block font has no commas, periods or "k" and "m", so it's only for
    -- bets it can show exactly
    if s.bet < 1000 then
      W.title(c, 2, 13, 15, tostring(s.bet), s.bet > 0 and C.bright or C.dim, 1)
    else
      c:text(3, 14, W.money(s.bet), C.bright)
    end
    c:text(42, 12, "Table limits", C.dim)
    c:text(42, 13, W.fit(s.min, 6) .. " to " .. W.fit(s.max, 7), C.cream)
    if s.locked then -- betting is closed
      c:center(1, 20, V.SEAT_W, s.locked, C.cream)
      return
    end
    if s.bet == 0 then c:center(18, 14, 22, "TOUCH TO BET", C.cream, C.light) end
    local x = 2
    for i, v in ipairs(s.chips) do
      local bg = Theme.chips[i]
      local on = s.chip == v
      screen:button({ id = "chip" .. v, x = x, y = 19, w = 7, h = 2, label = W.fit(v, 5), bg = bg, fg = ink(bg) })
      for y = 19, 20 do
        c:text(x, y, "\149", on and C.bright or C.dim, bg)
        c:text(x + 6, y, "\149", bg, on and C.bright or C.dim)
      end
      if on then c:center(x, 20, 7, "\30", ink(bg), bg) end
      x = x + 8
    end
    c:text(43, 19, "Total", C.dim)
    c:text(49, 19, W.fit(s.bet, 9), C.bright)
    if s.bet > 0 then c:text(43, 20, s.ready and "Ready" or "Pending", s.ready and C.bright or C.dim) end
    local none = s.bet == 0 and "Place a bet first" or nil
    button(screen, "undo", 2, 22, 8, 3, "UNDO", C.light, not s.canUndo and "Nothing to undo" or nil)
    button(screen, "clear", 11, 22, 8, 3, "CLEAR", C.wood, none)
    button(screen, "again", 20, 22, 8, 3, "REPEAT", C.wood, s.noRepeat)
    button(screen, "help", 29, 22, 7, 3, "?", C.wood)
    button(screen, "ready", 37, 22, 11, 3, s.ready and "WAIT" or "DEAL", s.ready and C.green or C.bright, none)
    button(screen, "eject", 49, 22, 8, 3, "EJECT", C.woodDark)
    return
  end

  if not s.hands then -- watching someone else's round
    c:center(1, 13, V.SEAT_W, "You're not in this round", C.cream)
    c:center(1, 15, V.SEAT_W, "Betting opens when it's over", C.dim)
    button(screen, "help", 2, 22, 8, 3, "?", C.wood)
    button(screen, "eject", 49, 22, 8, 3, "EJECT", C.woodDark)
    return
  end
  hands(c, s)
  if s.mode == "result" then
    c:fill(1, 18, V.SEAT_W, 7, C.panel)
    c:fill(1, 18, V.SEAT_W, 1, C.panel, "\140", C.gold)
    local net = s.won - s.lost
    W.title(c, 1, 19, V.SEAT_W, s.banner or V.outcome(s.won, s.lost), net > 0 and C.glow or C.dim, 2)
    local note = s.waiting and "Payout waiting for bank" or s.insured
    if note then c:center(1, 23, V.SEAT_W, note, C.bright) end
    c:text(3, 24, ("Bet %s  Paid %s"):format(W.fit(s.stake, 11), W.fit(s.paid, 11)), C.cream)
    local n = ("Net %s%s"):format(net > 0 and "+" or "", W.fit(net, 12))
    c:text(V.SEAT_W - 1 - #n, 24, n, net > 0 and C.glow or C.dim)
    return
  end

  if s.mode == "insurance" then
    c:center(1, 17, V.SEAT_W, ("Costs %s. Pays 2:1 if the dealer has blackjack"):format(W.fit(s.insurance, 9)), C.cream)
    button(screen, "insure", 2, 18, 27, 3, "INSURANCE", C.gold, s.noInsure)
    button(screen, "decline", 30, 18, 27, 3, "NO THANKS", C.wood, nil)
  elseif s.mode == "play" then
    local o = s.options
    local cost = "+" .. W.fit(o.cost, 9)
    local two = "Only on your first two cards"
    button(screen, "hit", 2, 18, 13, 3, "HIT", C.bright)
    button(screen, "stand", 16, 18, 13, 3, "STAND", C.gold)
    button(screen, "double", 30, 18, 13, 3, "DOUBLE", C.light, s.noDouble or (not o.double and two) or nil, o.double and cost or nil)
    button(screen, "split", 44, 18, 13, 3, "SPLIT", C.light, s.noSplit or (not o.split and "Needs two cards of the same value") or nil,
      o.split and cost or nil)
  else
    c:center(1, 19, V.SEAT_W, s.wait or "", C.bright)
  end
  button(screen, "help", 2, 22, 8, 3, "?", C.wood)
  button(screen, "eject", 49, 22, 8, 3, "EJECT", C.woodDark)
  c:center(11, 23, 37, "In play " .. W.money(s.stake), C.dim)
end

---------------------------------------------------------------- shared display

-- where each seat's cards go: the outer seats sit higher, along the curve

local SEAT_COLS = 15
local function seatSpot(i, count)
  local x = math.floor((V.DISPLAY_W - SEAT_COLS * count) / 2) + 1 + (i - 1) * SEAT_COLS
  return x, 21 - math.floor(2 * math.abs(i - (count + 1) / 2))
end

-- where a dealt card slides to: a seat, or the dealer (seat = nil)
function V.cardSpot(seat, count)
  if not seat then return 37, 4 end
  local x, y = seatSpot(seat, count)
  return x + 4, y + 2
end

local function displaySeat(c, s, i, count)
  local w = SEAT_COLS
  local x, y = seatSpot(i, count)
  local p = s.seats[i]
  local active = false
  for _, h in ipairs(p.hands or {}) do active = active or h.active end
  if active then
    c:fill(x, y, w, 13, C.light)
    c:fill(x, y, w, 1, C.light, "\131", C.glow)
    c:fill(x, y, 1, 13, C.light, "\149", C.glow)
    for row = y, y + 12 do c:text(x + w - 1, row, "\149", C.light, C.glow) end
  end
  c:center(x, y + 1, w, "SEAT " .. i, active and C.glow or C.bright)

  if not p.hands or #p.hands[1].cards == 0 then
    c:center(x, y + 4, w, p.status or "OPEN", p.status and C.cream or C.dim)
    return
  end
  if #p.hands == 1 then
    local h = p.hands[1]
    -- up to four full cards; more than that become small ones inside the frame
    if #h.cards <= 4 then fan(c, x, y + 2, w, h.cards, Theme.MEDIUM, h.turn)
    else fan(c, x + 1, y + 2, w - 2, h.cards, Theme.MEDIUM, h.turn) end
    local status, col = handStatus(h)
    c:center(x + 1, y + 8, w - 2, totalText(h.cards, h.done or h.outcome), C.cream)
    if status == "YOUR TURN" then status = "PLAYING" end
    c:center(x + 1, y + 9, w - 2, status, col)
    c:center(x + 1, y + 10, w - 2, "Bet " .. W.fit(h.bet, 7), C.dim)
  else -- split hands: one row of small cards and one row of text each
    for j, h in ipairs(p.hands) do
      local row = y + 2 + (j - 1) * 2
      local cards = h.cards
      if #cards > 3 then cards = { cards[#cards - 1], cards[#cards] } end
      local left = x + 1
      if #cards < #h.cards then c:text(left, row, "+" .. #h.cards - #cards, C.dim) left = left + 3 end
      for k, card in ipairs(cards) do Theme.tinyCard(c, left + (k - 1) * 4, row, card) end
      local status, col = handStatus(h)
      if status == "YOUR TURN" then status = "PLAYING" end
      c:text(x + 1, row + 1, (B.value(h.cards)) .. " " .. status:sub(1, 8), h.active and C.glow or col)
    end
    local sum = 0
    for _, h in ipairs(p.hands) do sum = sum + h.bet end
    c:center(x + 1, y + 11, w - 2, "Bet " .. W.fit(sum, 7), C.dim)
  end
end

function V.display(screen, s)
  local c = screen.canvas
  screen:clear(C.panel)
  Theme.felt(V.DISPLAY_W * 2, V.DISPLAY_H * 3):stamp(c, 1, 1, Theme.rgb)

  -- left and right of the dealer
  W.title(c, 2, 3, 22, "BLACK", C.bright, 1)
  W.title(c, 2, 5, 22, "JACK", C.bright, 1)
  c:center(2, 8, 22, "* VELVET LOUNGE *", C.gold)
  c:center(2, 10, 22, ("Bets %s to %s"):format(W.fit(s.min, 6), W.fit(s.max, 7)), C.dim)
  Theme.card(c, 69, 3, nil, Theme.BIG) -- the shoe
  Theme.card(c, 68, 4, nil, Theme.BIG)
  if s.time then
    c:center(56, 3, 12, s.timeText or "BETTING", C.cream)
    W.title(c, 56, 5, 12, tostring(s.time), s.time <= 5 and C.red or C.bright, 2)
  end

  -- the dealer
  if s.dealer then
    fan(c, 25, 3, 30, s.dealer, Theme.BIG, s.dealerTurn)
    local open = {}
    for _, card in ipairs(s.dealer) do if card then open[#open + 1] = card end end
    local hidden = #open < #s.dealer
    local v = B.value(open)
    local text = hidden and "DEALER SHOWS " .. totalText(open) or v > 21 and "DEALER BUSTS WITH " .. v
      or s.dealerBJ and "DEALER HAS BLACKJACK" or "DEALER HAS " .. v
    if #open > 0 then c:center(25, 11, 30, text, v > 21 and C.glow or C.cream) end
  else
    W.title(c, 25, 4, 30, s.banner and s.banner[1] or "PLACE", C.bright, 1)
    W.title(c, 25, 6, 30, s.banner and s.banner[2] or "YOUR BETS", C.bright, 1)
  end

  c:center(1, 14, V.DISPLAY_W, "BLACKJACK PAYS 3 TO 2", C.gold)
  c:center(1, 15, V.DISPLAY_W, "Dealer stands on all 17s", C.dim)
  c:center(1, 16, V.DISPLAY_W, "Insurance pays 2 to 1", C.dim)
  for i = 1, #s.seats do displaySeat(c, s, i, #s.seats) end

  if s.slide then -- a card on its way from the shoe: f goes from 0 to 1
    local tx, ty = V.cardSpot(s.slide.seat, #s.seats)
    local f = s.slide.f
    Theme.card(c, math.floor(68 + (tx - 68) * f + 0.5), math.floor(5 + (ty - 5) * f + 0.5), nil, Theme.MEDIUM)
  end
end

return V
