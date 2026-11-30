-- Design preview for remote updates (sample data only: it updates nothing).
--   update_design <page>   home, ready, confirm, first, stopped: the bank's screen
--   update_design players  needs monitors atm (2x2), seat (3x2) and show (4x3)
package.path = "/?.lua;/?/init.lua;" .. package.path
local page = ... or "home"

---------------------------------------------------------------- bank

local w, h = term.getSize()
local function at(x, y, text, col)
  term.setCursorPos(x, y)
  term.setTextColor(col or colors.white)
  term.write(text)
end
local function heading(text)
  term.setBackgroundColor(colors.black)
  term.clear()
  at(2, 1, text, colors.yellow)
end
local function keysLine(text) at(2, h, text, colors.yellow) end

-- name, build, what it's doing, color
local function list(y, rows)
  at(2, y, "Computer", colors.lightGray)
  at(22, y, "Build", colors.lightGray)
  at(29, y, "Status", colors.lightGray)
  for i, r in ipairs(rows) do
    at(2, y + i, r[1])
    at(22, y + i, r[2])
    at(29, y + i, r[3], r[4])
  end
end

local PAGES = {}

function PAGES.home() -- the overview, with its new menu
  heading("CASINO BANK  (computer 4)")
  local function line(y, a, b, col)
    at(2, y, a, colors.lightGray)
    at(24, y, b, col)
  end
  line(3, "House funds", "48200", colors.lime)
  line(4, "  covering bets", "0")
  line(5, "On player cards", "12750")
  line(6, "Bets in play", "0")
  line(7, "Cash-outs in progress", "0")
  line(8, "Deposits - cash-outs", "60950")
  line(9, "Books", "balanced", colors.lime)
  line(10, "Computers online", "5 of 5")
  line(11, "Modem", "top")
  line(12, "Dashboard", "monitor_3")
  line(13, "Updates", "build 142 is ready", colors.yellow)
  at(2, h - 2, "[C]ards  [T]ables  c[O]mputers  [L]og", colors.yellow)
  at(2, h - 1, "[D]ashboard  [U]pdates  [Q]uit", colors.yellow)
end

function PAGES.ready()
  heading("UPDATES")
  at(2, 3, "Stable", colors.lightGray)
  at(12, 3, "0.9.1, build 142", colors.lime)
  at(30, 3, "checked 4 min ago", colors.lightGray)
  list(5, {
    { "Bank", "137", "update ready", colors.yellow },
    { "6  Main ATM", "137", "update ready", colors.yellow },
    { "7  Roulette 1", "137", "update ready", colors.yellow },
    { "8  Craps 1", "137", "offline", colors.orange },
    { "9  Blackjack 1", "142", "up to date", colors.lime },
    { "12 Roulette 2", "0.8.0", "needs a visit", colors.red },
  })
  at(2, h - 2, "Players aren't interrupted until you approve it.", colors.lightGray)
  keysLine("[U]pdate  [C]heck now  c[H]annel  [B]ack")
end

function PAGES.confirm()
  heading("UPDATE TO 0.9.1 (BUILD 142)?")
  at(2, 3, "Channel", colors.lightGray) at(16, 3, "stable")
  at(2, 4, "SHA-256", colors.lightGray) at(16, 4, "3f9a 02c7 ... e81b")
  at(2, 5, "Can be undone", colors.lightGray) at(16, 5, "yes", colors.lime)
  at(2, 7, "1. Everyone online downloads it. Play goes on.")
  at(2, 8, "2. Tables and ATMs pause; the bank restarts.")
  at(2, 9, "3. Roulette 1 updates, then waits for you.")
  at(2, 10, "4. The others update, one at a time.")
  at(2, 12, "Offline: Craps 1. It updates when it's back.", colors.orange)
  at(2, 13, "Needs a visit: Roulette 2.", colors.red)
  at(2, 15, "It stops at the first failure.", colors.lightGray)
  keysLine("[Y]es, update  [F]irst table  [N]o")
end

function PAGES.first()
  heading("UPDATING TO 0.9.1 (BUILD 142)")
  at(2, 3, "Check Roulette 1, then press C to continue.", colors.lime)
  list(5, {
    { "Bank", "142", "updated", colors.lime },
    { "7  Roulette 1", "142", "updated: check it", colors.lime },
    { "6  Main ATM", "137", "ready" },
    { "8  Craps 1", "137", "offline", colors.orange },
    { "9  Blackjack 1", "142", "up to date", colors.lime },
  })
  at(2, h - 2, "Play a round at Roulette 1 before continuing.", colors.lightGray)
  keysLine("[C]ontinue  [P]ause  ca[N]cel  [B]ack")
end

function PAGES.stopped()
  heading("UPDATE STOPPED")
  at(2, 3, "Computer 7: it crashed 3 times.", colors.red)
  at(2, 4, "Its old build is back and running.")
  list(6, {
    { "Bank", "142", "updated", colors.lime },
    { "7  Roulette 1", "137", "undone", colors.red },
    { "6  Main ATM", "137", "ready" },
    { "8  Craps 1", "137", "offline", colors.orange },
  })
  at(2, h - 3, "No other computers will update. Retry tries", colors.lightGray)
  at(2, h - 2, "build 142 again, even if a newer one is out.", colors.lightGray)
  keysLine("[R]etry  ca[N]cel  [B]ack")
end

---------------------------------------------------------------- players

function PAGES.players()
  heading("UPDATE SCREENS: PLAYERS")
  local W = require("casino.table.widgets")
  local V = require("casino.views.roulette")
  local Theme = require("casino.themes.roulette")
  local C = Theme.C

  -- The seat and display use the real roulette drawing, with sample data.
  local seat = W.screen("seat", { palette = Theme.palette, minW = V.SEAT_W, minH = V.SEAT_H, border = C.deep })
  assert(seat:ready(), "seat is too small")
  local s = { double = false, seat = 1, card = "128", chips = { 1, 5, 25, 100, 500 }, chip = 25, stakes = {}, ready = false,
    canUndo = false, noRepeat = "", balance = 1250, min = 5, max = 500, history = { 17, 4, 32, 0, 21 }, turn = 0.1,
    window = 1, locked = "Updating. Back in a minute.", hint = "Your credits are safe" }
  V.seat(seat, s)
  seat:flush()

  local show = W.screen("show", { palette = Theme.palette, minW = V.DISPLAY_W, minH = V.DISPLAY_H, border = C.deep })
  assert(show:ready(), "show is too small")
  V.display(show, { double = false, min = 5, max = 500, history = { 17, 4, 32, 0, 21 }, turn = 0.1,
    seats = { "SEATED", "OPEN", "OPEN" }, banner = { "BACK IN A MINUTE", "TABLE", "UPDATE" } })
  show:flush()

  local Screen = require("casino.lib.ui")
  local atm = Screen.new("atm", { palette = { ["0"] = 0xF4F1E8, ["1"] = 0xD9A441, ["4"] = 0xFFD877, ["5"] = 0x4FC37A,
    ["7"] = 0x2A3550, ["8"] = 0x9AA7C2, ["9"] = 0x3D7BD9, ["e"] = 0xE0564F, ["f"] = 0x0E1526 }, minW = 36, minH = 24 })
  assert(atm:ready(), "atm is too small")
  local c, aw, ah = atm.canvas, atm.w, atm.h
  atm:clear("f")
  c:fill(1, 1, aw, 3, "7")
  c:text(3, 2, "CASINO ATM", "4", "7")
  c:text(aw - 7, 2, "ONLINE", "5", "7")
  c:fill(1, 4, aw, 1, "f", "\140", "1")
  c:center(1, 9, aw, "UPDATING", "4", "f")
  c:center(1, 11, aw, "Back in a minute.", "0", "f")
  c:center(1, 14, aw, "Your credits are safe.", "8", "f")
  c:center(1, 15, aw, "You can take your card out.", "8", "f")
  atm:button({ id = "eject", x = 3, y = ah - 4, w = aw - 4, h = 3, label = "EJECT CARD", bg = "7", fg = "0" })
  atm:flush()
end

assert(PAGES[page], "no page called " .. page)()
if page ~= "players" then at(1, 1, "") end
while true do os.pullEvent("never") end
