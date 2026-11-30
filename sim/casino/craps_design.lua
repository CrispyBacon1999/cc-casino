-- Craps screens with sample data:  craps_design <shot>
-- Shots: line, numbers, props, roll, win, sevenout, help, take, big, slide.
-- Monitors: "seat" (3x2 blocks) and "display" (4x3 blocks).
package.path = "/?.lua;" .. package.path
local W = require("casino.table.widgets")
local Theme = require("casino.themes.craps")
local V = require("casino.views.craps")
local R = require("casino.games.craps")

local shot = ... or "line"
local function screen(name, w, h)
  return W.screen(name, { palette = Theme.palette, minW = w, minH = h, border = Theme.C.deep })
end
local seat = screen("seat", V.SEAT_W, V.SEAT_H)
local display = screen("display", V.DISPLAY_W, V.DISPLAY_H)

local function rest(a, b) -- landed: flat, clear faces
  return { { x = -0.62, y = 0, face = a, angle = 0 }, { x = 0.62, y = 0, face = b, angle = 0 } }
end
local bets = { pass = 25, passodds = 50, come8 = 10, comeodds8 = 50, place6 = 30, place5 = 25, hard6 = 5, field = 10, any7 = 5 }
local s = { seat = 2, card = 7, balance = 12240, chips = { 1, 5, 25, 100, 500 }, chip = 25, min = 1, max = 500,
  window = 30, point = 6, dice = { 2, 4 }, history = { 6, 8, 5, 11, 7, 4, 9, 12 }, bets = bets, tab = "line" }
s.new = 15
s.inPlay = R.total(bets) - s.new
s.seats = { "BETTING", "BETTING", "READY", "SEATED", "OPEN" }
s.rolling = rest(2, 4)
s.banner, s.canUndo, s.canTake = { "NO MORE BETS", "DICE", "ROLLING" }, true, {}

-- play a roll with the real rules, so the sample amounts are right
local function play(a, b)
  local total = R.total(s.bets)
  local r = R.roll(s.bets, s.point, a, b)
  s.event = R.event(s.point, a + b)
  s.winners, s.losers, s.before = {}, {}, s.point
  for _, e in ipairs(r.events) do
    if e.what == "win" then s.winners[e.id] = true elseif e.what == "lose" then s.losers[e.id] = true end
  end
  s.result, s.won, s.lost, s.dice, s.rolling = true, r.won, r.lost, { a, b }, rest(a, b)
  s.point = R.nextPoint(s.point, a + b)
  s.balance = s.balance - s.new + r.credit
  s.phaseText = "RESULT"
  s.hint = ("%d + %d: rolled %d"):format(a, b, a + b)
  table.insert(s.history, 1, a + b)
  s.history[9] = nil
  s.seats = { "NO CHANGE", r.won > r.lost and "WIN" or "LOSE", "NO CHANGE", "SEATED", "OPEN" }
  print(("bets %d, credit %d, left %d, won %d, lost %d"):format(total, r.credit, R.total(r.left), r.won, r.lost))
end

if shot == "line" or shot == "numbers" or shot == "props" then
  s.tab, s.time, s.hint = shot, 18, "Add or change bets, then touch READY"
  s.focus = shot == "line" and "passodds" or shot == "numbers" and "place6" or "hard6"
  if shot == "props" then -- also show a come-out roll
    s.point, s.time, s.bets = nil, 4, { come8 = 10, comeodds8 = 50, place6 = 30, hard6 = 5, any7 = 5, pass = 25 }
    s.new, s.inPlay = 30, R.total(s.bets) - 30
  end
  V.seat(seat, s)
elseif shot == "roll" then
  s.phaseText, s.hint = "NO MORE BETS", "Good luck! The dice are rolling"
  s.balance = s.balance - s.new
  s.seats = { "BETS IN", "BETS IN", "BETS IN", "SEATED", "OPEN" }
  s.rolling = { { x = -0.5, y = 0.72, face = 5, angle = 0.6 }, { x = 0.55, y = 0.28, face = 3, angle = -0.9 } }
  V.seatRoll(seat, s)
  V.miniDome(s)
  V.seatDome(seat)
elseif shot == "help" then
  s.toast = "Most odds here: 125"
  V.seatHelp(seat, s)
elseif shot == "take" then
  s.tab, s.taking, s.time, s.hint = "numbers", true, 12, "Touch a bet to take it down"
  s.focus = "come8"
  for id in pairs(bets) do
    if not R.canRemove(bets, id, s.point) then s.canTake[id] = true end
  end
  V.seat(seat, s)
elseif shot == "big" then
  s.tab, s.time, s.hint, s.balance, s.card, s.seat = "numbers", 9, "Add or change bets, then touch READY", 999999999999, 123456, 8
  s.chips, s.chip, s.max = { 100, 2500, 25000, 100000, 1000000 }, 2500, 1000000000
  s.bets = { come8 = 250000, comeodds8 = 1250000, dc5 = 2500, dcodds5 = 15000, place6 = 1200000, place10 = 999999, pass = 1000000 }
  s.focus, s.new, s.inPlay = "come8", 1234567, 987654321
  s.point = nil
  V.seat(seat, s)
elseif shot == "slide" then
  play(4, 4)
  s.point, s.event, s.puck = 8, "point", 20
  V.seat(seat, s)
else
  if shot == "win" then play(3, 3) else play(3, 4) end
  if shot == "win" then s.tab = "numbers" end
  V.seat(seat, s)
end

local t0 = os.epoch("utc")
V.display(display, s)
local t1 = os.epoch("utc")
seat:flush(); display:flush()
print(("%s: seat %dx%d, display %dx%d, display drawn in %d ms"):format(shot, seat.w, seat.h, display.w, display.h, t1 - t0))
t0 = os.epoch("utc")
for i = 1, 10 do
  Theme.dome(108, 84, { { x = -0.5, y = i / 10, face = 5, angle = i / 3 }, { x = 0.5, y = 0.2, face = 3, angle = -i / 4 } })
end
print(("dome and dice: %.1f ms a frame"):format((os.epoch("utc") - t0) / 10))
