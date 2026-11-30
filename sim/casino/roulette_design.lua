-- Roulette screens with sample data:  roulette_design <shot>
-- Shots: spin, big, help, win. Monitors: "seat" (3x2), "display" (4x3 or larger).
package.path = "/?.lua;" .. package.path
local W = require("casino.table.widgets")
local Theme = require("casino.themes.roulette")
local V = require("casino.views.roulette")

local shot = ... or "spin"
local function screen(name, w, h)
  return W.screen(name, { palette = Theme.palette, minW = w, minH = h, border = Theme.C.deep })
end
local seat = screen("seat", V.SEAT_W, V.SEAT_H)
local display = screen("display", V.DISPLAY_W, V.DISPLAY_H)

local s = { seat = 2, card = 7, balance = 12450, chips = { 1, 5, 25, 100, 500 }, chip = 25, min = 1, max = 500,
  window = 30, history = { 17, 0, 32, 8, 21, 34, 5, 26 }, turn = 0, banner = { "NO MORE BETS", "GOOD", "LUCK" },
  seats = { "BETS IN", "BETS IN", "SEATED", "OPEN", "IN USE" },
  stakes = { n17 = 25, ["n17-20"] = 10, ["n25-26-28-29"] = 25, ["n4-5-6"] = 5, red = 100, dozen2 = 50, n0 = 5 } }

if shot == "spin" then
  s.phaseText, s.hint = "NO MORE BETS", "No more bets. Good luck!"
  V.seatSpin(seat, s)
  V.display(display, s)
  for i = 0, 50 do -- many frames, like a real spin
    s.turn, s.ball = Theme.motion(i / 10, 7, 17, false, 0.2)
    V.miniWheel(s); V.seatWheel(seat); V.displayWheel(display, s)
    seat:flush(); display:flush()
  end
elseif shot == "big" then
  s.double, s.balance, s.card, s.seat = true, 999999999999, 123456, 8
  s.chips, s.chip, s.max = { 100, 2500, 25000, 100000, 1000000 }, 100000, 1000000000
  s.stakes = { n37 = 250000, n0 = 1000, ["n0-1-2-3-37"] = 5000, ["n0-37"] = 100, ["n0-2-37"] = 5, n36 = 1000000, red = 999999,
    col1 = 250000, ["n2-3-37"] = 5 }
  s.focus, s.time, s.hint, s.canUndo = "n0-1-2-3-37", 4, "Add more bets, or touch READY", true
  V.seat(seat, s)
  V.display(display, s)
elseif shot == "help" then
  s.double, s.hint, s.toast = true, "", "Table max is 500"
  V.seatHelp(seat, s)
  V.display(display, s)
else
  s.result, s.phaseText, s.hint = 37, "RESULT", "00 GREEN wins"
  s.double, s.bet, s.paid, s.waiting = true, 250000000, 1250000000, true
  s.stakes = { n37 = 25000, ["n0-37"] = 5, red = 5 }
  s.history = { 37, 17, 0, 32 }
  s.ball = { angle = Theme.angleOf(37, true, 0), out = 0 }
  V.seat(seat, s)
  V.display(display, s)
end
seat:flush(); display:flush()
