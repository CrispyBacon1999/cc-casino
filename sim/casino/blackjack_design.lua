-- Blackjack screens with sample data:  blackjack_design <shot>
-- Shots: bet, play, insurance, split, four, blackjack, lose, long,
-- two animation frames: slide, flip; and help, watch, big.
-- Monitors: "seat" (3x2 blocks) and "display" (4x3 blocks).
package.path = "/?.lua;" .. package.path
local W = require("casino.table.widgets")
local Pix = require("casino.lib.pix")
local Theme = require("casino.themes.blackjack")
local V = require("casino.views.blackjack")
local B = require("casino.games.blackjack")

local shot = ... or "play"
local function screen(name, w, h)
  return W.screen(name, { palette = Theme.palette, minW = w, minH = h, border = Theme.C.panel })
end
local seat = screen("seat", V.SEAT_W, V.SEAT_H)
local display = screen("display", V.DISPLAY_W, V.DISPLAY_H)

local RANK, SUIT = { A = 1, J = 11, Q = 12, K = 13 }, { s = 0, h = 13, c = 26, d = 39 }
local function cards(text)
  local out = {}
  for r, s in text:gmatch("([%dAJQK]+)([shcd])") do out[#out + 1] = (RANK[r] or tonumber(r)) + SUIT[s] end
  return out
end

-- Each shot is dealt and played with the real rules from a set-up shoe. Cards
-- go to seats 1, 2 and 4, the dealer, seats 1, 2 and 4 again, the dealer, and
-- then whatever is drawn. The sample player is in seat 2.
local none = { shuffle = function() error("shuffled") end }
local BETS = { { seat = 1, acct = "d3", bet = 25 }, { seat = 2, acct = "d7", bet = 100 }, { seat = 4, acct = "d9", bet = 10 } }
local SHOTS = {
  play = { "10h 6d 9c Kd 8s 5c 7h 6s 4d", "stand hit" },
  insurance = { "10h Ks 9c Ad 8s 9h 7h 6s", "" },
  split = { "10h 8h 9c 6d 8s 8c 7h Ks 3d 8d 10c Jh 2s Qd 5h", "stand split double split stand" },
  blackjack = { "10h As 9c 9d 8s Kh 7h 10d Kc", "stand hit" },
  lose = { "10h 10c 9c Ah 8s 9d 7h Kd", "", true },
  four = { "10h 8h 9c 6d 8s 8c 7h Ks 8d 8s 3c 10d 2d 3d 5h Kh", "stand split split hit hit stand stand split" },
  watch = { "10h 6d 9c Kd 8s 5c 7h 6s 4d", "stand" },
  help = { "10h 6d 9c Kd 8s 5c 7h 6s 4d", "stand" },
  slide = { "10h 6d 9c Kd 8s 5c 7h 6s 4d", "stand" },
  flip = { "10h 6d 9c Kd 8s 5c 7h 6s 4d 2c", "stand hit stand stand" }, -- the dealer hasn't played yet
  long = { "10h 2s 9c 6d 8s 2h 7h 10s 3c 2c 2d 3h 2c 3d As", "stand hit hit hit hit hit hit hit" }, -- nine cards, total 20
}

local s = { seat = 2, card = 7, balance = 12350, chips = { 1, 5, 25, 100, 500 }, chip = 100, min = 5, max = 500, window = 30 }
s.seats = {}
for i = 1, 5 do s.seats[i] = {} end

if shot == "bet" or shot == "big" then
  s.mode, s.bet, s.time, s.hint, s.noRepeat = "bet", 100, 18, "Pick a chip, then touch the circle", "Clear your bet first"
  s.balance, s.canUndo = 12450, true
  if shot == "big" then
    s.balance, s.card, s.seat = 999999999999, 123456, 5
    s.chips, s.chip, s.bet, s.max = { 100, 2500, 25000, 100000, 1000000 }, 2500, 2502500, 1000000000
  end
  s.seats = { { status = "BETTING" }, { status = "BETTING" }, {}, { status = "READY" }, {} }
else
  local def = SHOTS[shot]
  local shoe = { cards = cards(def[1]), pos = 1 }
  local round = B.deal(shoe, BETS, none)
  if def[3] then -- insured, and the dealer has blackjack
    B.insure(round, 2, true)
    B.closeInsurance(round)
  end
  for a in def[2]:gmatch("%a+") do B.act(round, shoe, none, a) end
  if round.phase == "dealer" and shot ~= "flip" then B.dealerPlay(round, shoe, none) end

  local done = round.phase == "done"
  local results = done and B.results(round)
  s.dealer = {}
  for i, card in ipairs(round.dealer) do s.dealer[i] = (done or i ~= 2) and card end
  s.dealerBJ = round.dealerBJ
  local now, hand = B.current(round)
  for i, p in ipairs(round.players) do
    local view = {}
    for j, h in ipairs(p.hands) do
      view[j] = { cards = h.cards, bet = h.bet, done = h.done, doubled = h.doubled, split = h.split,
        active = h == hand, outcome = results and results[i].hands[j] }
    end
    s.seats[p.seat] = { hands = view }
    if p.seat == 2 then
      s.hands = view
      s.stake = p.insurance or 0
      for _, h in ipairs(p.hands) do s.stake = s.stake + h.bet end
      s.balance = 12450 - s.stake
      if results then
        local r = results[i]
        s.mode, s.phaseText, s.hint = "result", "RESULT", "Dealer has " .. (round.dealerBJ and "blackjack" or B.value(round.dealer))
        s.won, s.lost, s.paid = r.won, r.lost, r.credit
        s.balance = s.balance + r.credit
        if r.hands[1] == "blackjack" then s.banner = "BLACKJACK!" end
        if r.insurance then
          s.insured = r.insurance == "win" and ("Insurance won %d"):format(p.insurance * 2) or ("Insurance lost %d"):format(p.insurance)
        end
      elseif round.phase == "insurance" then
        s.mode, s.time, s.window, s.hint = "insurance", 9, 15, "The dealer shows an ace. Insurance?"
        s.insurance = B.insuranceCost(p)
      elseif p == now then
        s.mode, s.time, s.window, s.hint = "play", 14, 20, "Your turn: choose what to do"
        s.options = B.options(round)
        if #p.hands > 1 then
          s.hint = ("Your turn: hand %d of %d"):format(round.turn.hand, #p.hands)
        end
      elseif not now then
        s.mode, s.wait, s.hint = "wait", "The dealer is playing", "Dealer's turn"
      else
        s.mode, s.wait, s.hint = "wait", "Waiting for seat " .. now.seat, "Seat " .. now.seat .. " is playing"
      end
    end
  end
  if s.time then s.timeText = round.phase == "insurance" and "INSURANCE" or "SEAT " .. now.seat end
  print(("phase %s, dealer %d, used %d of %d cards"):format(round.phase, B.value(round.dealer), shoe.pos - 1, #shoe.cards))
  if results then
    local r = results[2]
    print(("stake %d, paid %d, won %d, lost %d"):format(r.stake, r.credit, r.won, r.lost))
  end
end

if shot == "watch" then s.hands, s.mode, s.hint = nil, "watch", "Round in progress" end
if shot == "help" then V.seatHelp(seat, s) else V.seat(seat, s) end
local t0 = os.epoch("utc")
V.display(display, s)
local first = os.epoch("utc") - t0
t0 = os.epoch("utc")
for _ = 1, 10 do V.display(display, s) end
print(("display: %d ms the first time, then %.1f ms"):format(first, (os.epoch("utc") - t0) / 10))
if shot == "slide" then -- a card on its way from the shoe to seat 2
  Theme.card(display.canvas, 40, 13, nil, Theme.MEDIUM)
elseif shot == "flip" then -- the hidden card, nearly half turned
  local felt = Pix.canvas(V.DISPLAY_W, V.DISPLAY_H)
  Theme.felt(V.DISPLAY_W * 2, V.DISPLAY_H * 3):stamp(felt, 1, 1, Theme.rgb)
  display.canvas:copy(felt, 40, 3, Theme.BIG.w, Theme.BIG.h, 40, 3)
  Theme.card(display.canvas, 40, 3, nil, Theme.BIG, 0.45)
end
seat:flush(); display:flush()
