-- Craps screens. Each function draws from a state table and changes nothing
-- else. Drawing and touches use the same bet areas, so they always match.
local Pix = require("casino.lib.pix")
local W = require("casino.table.widgets")
local Theme = require("casino.themes.craps")
local R = require("casino.games.craps")

local V = {}
local C = Theme.C

V.SEAT_W, V.SEAT_H = 57, 24
V.DISPLAY_W, V.DISPLAY_H = 79, 38
V.TABS = { "line", "numbers", "props" }

local DARK = { [C.indigo] = true, [C.deep] = true, [C.purple] = true, [C.pinkDark] = true, [C.panel] = true,
  [C.black] = true, [C.cyanDark] = true }
local function ink(bg) return DARK[bg] and C.ivory or C.black end

---------------------------------------------------------------- betting areas

-- tab -> list of { id, x, y, w, h, label, color }. The id "come6" also holds
-- comeodds6, and dc6 holds dcodds6: there, a touch adds odds.
V.areas = { line = {}, numbers = {}, props = {} }
do
  local L = V.areas.line
  L[#L + 1] = { "pass", 2, 10, 17, 3, "PASS LINE", C.cyanDark }
  L[#L + 1] = { "passodds", 20, 10, 9, 3, "ODDS", C.cyanDark }
  L[#L + 1] = { "dont", 30, 10, 17, 3, "DON'T PASS", C.pinkDark }
  L[#L + 1] = { "dontodds", 48, 10, 9, 3, "ODDS", C.pinkDark }
  L[#L + 1] = { "come", 2, 14, 17, 3, "COME", C.cyanDark }
  L[#L + 1] = { "field", 20, 14, 18, 3, "FIELD", C.purple }
  L[#L + 1] = { "dontcome", 39, 14, 18, 3, "DON'T COME", C.pinkDark }
  local N = V.areas.numbers
  for i, n in ipairs(R.POINTS) do
    local x = 3 + (i - 1) * 9
    N[#N + 1] = { "place" .. n, x, 10, 8, 2, "PLACE " .. n, C.purple }
    N[#N + 1] = { "come" .. n, x, 13, 8, 2, "COME", C.cyanDark }
    N[#N + 1] = { "dc" .. n, x, 16, 8, 2, "DON'T", C.pinkDark }
  end
  local P = V.areas.props
  for i, n in ipairs({ 4, 6, 8, 10 }) do
    P[#P + 1] = { "hard" .. n, 2 + (i - 1) * 14, 10, 13, 3, "HARD " .. n, C.purple }
  end
  for i, p in ipairs({ { "any7", "ANY 7" }, { "anycraps", "CRAPS" }, { "two", "2" }, { "three", "3" }, { "eleven", "11" }, { "twelve", "12" } }) do
    P[#P + 1] = { p[1], 3 + (i - 1) * 9, 14, 8, 3, p[2], i <= 2 and C.pinkDark or C.cyanDark }
  end
end

-- the area touched on a tab, or nil
function V.betAt(tab, x, y)
  for _, a in ipairs(V.areas[tab]) do
    if x >= a[2] and x < a[2] + a[4] and y >= a[3] and y < a[3] + a[5] then return a[1] end
  end
end

-- the odds bet that shares an area ("come6" -> "comeodds6"), or nil
function V.oddsOf(id)
  local kind, n = id:match("^(%a+)(%d+)$")
  if kind == "come" or kind == "dc" then return kind .. "odds" .. n end
end

-- which tab a bet is on, for the tab totals
local function tabOf(id)
  local k = R.bets[id].kind
  if k == "hard" or k == "oneroll" then return "props" end
  if k == "place" or k == "come" or k == "comeodds" or k == "dc" or k == "dcodds" then return "numbers" end
  return "line"
end
V.tabOf = tabOf

---------------------------------------------------------------- shared parts

-- Two small dice, 5 x 3 cells each. Dots in CC's own font are the clearest
-- at this size, and 5 x 3 cells is close to square.
local function smallDice(c, x, y, a, b)
  if not a then return end
  for i, face in ipairs({ a, b }) do
    local dx = x + (i - 1) * 6
    c:fill(dx, y, 5, 3, C.ivory)
    for _, p in ipairs(Theme.PIPS[face]) do c:text(dx + 2 + p[1], y + 1 + p[2], "\7", C.black, C.ivory) end
  end
end

local function button(screen, id, x, y, w, h, label, bg, off)
  screen:button({ id = id, x = x, y = y, w = w, h = h, label = label, off = off,
    bg = off and C.panel or bg, fg = off and C.dim or ink(bg) })
end

local function rolls(c, x, y, list, count, step)
  for i = 1, math.min(count, #list) do
    local t = list[i]
    local bg = t == 7 and C.red or R.isPoint[t] and C.purple or C.cyanDark
    c:fill(x + (i - 1) * step, y, 4, 1, bg)
    c:center(x + (i - 1) * step, y, 4, tostring(t), ink(bg), bg)
  end
end

local EVENT = { natural = "NATURAL", craps = "CRAPS", made = "POINT MADE", sevenout = "SEVEN OUT" }
local function eventText(s)
  if s.event == "point" then return "POINT IS " .. s.point end
  return EVENT[s.event] or "ROLLED " .. (s.dice[1] + s.dice[2])
end

-- what the roll did to this player's bets, in words
function V.outcome(won, lost)
  if won > lost then return "YOU WIN" end
  if won < lost then return "YOU LOSE" end
  return won > 0 and "EVEN" or "NO CHANGE"
end

---------------------------------------------------------------- seat

local function topBar(c, s)
  c:fill(1, 1, V.SEAT_W, 2, C.panel)
  c:text(2, 1, "BUBBLE CRAPS", C.pink)
  c:text(2, 2, "Seat " .. s.seat .. (s.card and "  #" .. s.card or ""), C.dim)
  if s.balance then
    local bal = W.money(s.balance)
    c:text(V.SEAT_W - #bal, 1, bal, C.ivory)
    c:text(V.SEAT_W - 7, 2, "credits", C.dim)
  end
  local hurry = s.time and s.time <= 5
  c:center(20, 1, 18, s.time and s.time .. "s" or s.phaseText or "", hurry and C.red or C.cyan)
  if s.time then
    c:fill(20, 2, 18, 1, C.panel, "\140", C.indigo)
    c:fill(20, 2, math.min(18, math.floor(18 * s.time / s.window + 0.5)), 1, C.panel, "\140", hurry and C.red or C.cyan)
  end
  c:fill(1, 3, V.SEAT_W, 1, s.toast and C.red or C.trim)
  c:center(1, 3, V.SEAT_W, s.toast or s.hint or "", C.black)
end

-- last roll, then the numbers with the puck beside the point
local function pointRow(c, s)
  c:fill(1, 4, V.SEAT_W, 3, C.deep)
  if s.dice then
    smallDice(c, 2, 4, s.dice[1], s.dice[2])
    c:text(15, 4, "LAST", C.dim)
    c:text(15, 5, "ROLL", C.dim)
    c:text(15, 6, tostring(s.dice[1] + s.dice[2]), C.ivory)
  end
  for i, n in ipairs(R.POINTS) do
    local x = 22 + (i - 1) * 6
    local on = s.point == n
    c:fill(x, 5, 5, 2, on and C.glow or C.indigo)
    c:center(x, 5, 5, tostring(n), on and C.black or C.ivory, on and C.glow or C.indigo)
    if on then c:center(x, 6, 5, "ON", C.black, C.glow) end
  end
  if not s.point then
    c:text(22, 4, "COME-OUT ROLL", C.cyan)
    c:text(37, 4, "Place & hard off", C.dim)
  else
    c:text(22, 4, "Point is " .. s.point, C.glow)
  end
end

-- Results show the bets as they were for that roll, so whether they were on
-- or off depends on the point before it.
local function betPoint(s)
  if s.result then return s.before end
  return s.point
end

local function stakeText(s, id, w)
  local stake = s.bets[id]
  if not stake then return nil end
  if not R.isOff(id, betPoint(s)) then return W.fit(stake, w) end
  -- leave OFF out if there's no room; the row above the tabs says it too
  local t = W.fit(stake, w - 4)
  return #t + 4 <= w and t .. " OFF" or W.fit(stake, w)
end

local function drawArea(c, s, a)
  local id, x, y, w, h, label, bg = table.unpack(a)
  local won = s.winners and s.winners[id]
  local focus = not s.winners and s.focus == id
  local odds = V.oddsOf(id)
  if odds and s.winners then won = won or s.winners[odds] end
  local lost = s.losers and (s.losers[id] or odds and s.losers[odds])
  -- while taking bets down, the ones that can come down stand out
  local can = s.taking and (s.canTake[id] or odds and s.canTake[odds])
  bg = won and C.glow or can and C.red or focus and C.cyan or bg
  local chip = won and C.ivory or lost and C.dim or C.glass -- losing bets are dimmed
  local fg = ink(bg)
  c:fill(x, y, w, h, bg)
  if odds then -- the bet and its odds, or just the name if there's no bet
    local flat, extra = s.bets[id], s.bets[odds]
    c:center(x, y, w, label, flat and fg or C.dim, bg)
    if flat then
      local t = W.short(flat) .. (extra and "+" .. W.short(extra) or "")
      if #t > w then t = W.short(flat + (extra or 0)) end -- the info line shows each amount
      c:fill(x, y + 1, w, 1, chip)
      c:center(x, y + 1, w, t, C.black, chip)
    end
    return
  end
  c:center(x, y, w, label, fg, bg)
  local t = stakeText(s, id, w)
  local pays = R.pays(id, betPoint(s))
  if t and h == 2 then pays = "" -- only room for the bet; the info line has the payout
  elseif id == "field" then pays = "2,12 pay more"
  elseif #pays > w then pays = pays:match("^[%d:]+") or "" end
  c:center(x, y + 1, w, pays == "true odds" and "" or pays, fg, bg)
  if t then
    if #t + 2 <= w then t = " " .. t .. " " end
    c:center(x, y + h - 1, w, t, C.black, chip)
  end
end

local TAB_NAME = { line = "LINE", numbers = "NUMBERS", props = "PROPS" }

local function tabs(screen, s)
  local totals = { line = 0, numbers = 0, props = 0 }
  for id, stake in pairs(s.bets) do totals[tabOf(id)] = totals[tabOf(id)] + stake end
  for i, t in ipairs(V.TABS) do
    local on = s.tab == t
    local x = 2 + (i - 1) * 19
    screen:button({ id = "tab_" .. t, x = x, y = 7, w = 18, h = 2, bg = on and C.pink or C.indigo, fg = on and C.black or C.ivory,
      label = TAB_NAME[t] .. (totals[t] > 0 and "  " .. W.fit(totals[t], 7) or "") })
  end
end

-- no usable card, or a message that needs the whole screen
function V.seatMessage(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  W.title(c, 1, 7, V.SEAT_W, "BUBBLE CRAPS", C.pink, 2)
  c:center(1, 12, V.SEAT_W, "* NEON BUBBLE *", C.cyan)
  c:center(1, 15, V.SEAT_W, s.title, C.ivory)
  c:center(1, 17, V.SEAT_W, s.detail or "", C.dim)
  if s.card then button(screen, "eject", 23, 20, 13, 3, "EJECT", C.purple) end
end

local HELP = {
  "PASS wins on 7 or 11 and loses on 2, 3 or 12. Any other",
  "number is the point: roll it again before a 7 to win.",
  "DON'T PASS is the opposite, but 12 is a push.",
  "COME and DON'T COME work the same way after a point is",
  "set. They move to their own number on the NUMBERS tab.",
  "ODDS have no house edge. Most on the pass side: 3x on",
  "4/10, 4x on 5/9, 5x on 6/8. Don't side: 6x. To add odds",
  "to a moved bet, touch it on the NUMBERS tab.",
  "PLACE wins if its number comes before a 7. HARD needs",
  "doubles before a 7 or any other way to make the number.",
  "FIELD, ANY 7, CRAPS, 2, 3, 11 and 12 last one roll.",
  "OFF: can't win or lose on a come-out roll. Come odds",
  "are off then too. Payouts round down.",
  "TAKE DOWN, then touch a bet, returns it to your card.",
  "EJECT returns them all, but locked bets stay and play.",
}
function V.seatHelp(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  for i, line in ipairs(HELP) do c:text(1, 4 + i, line, C.ivory) end
  c:center(1, 20, V.SEAT_W, ("Bets in play, odds included: %s to %s"):format(W.fit(s.min, 9), W.fit(s.max, 9)), C.cyan)
  button(screen, "closehelp", 23, 22, 13, 3, "BACK", C.cyan)
end

function V.seat(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  pointRow(c, s)
  tabs(screen, s)
  for _, a in ipairs(V.areas[s.tab]) do drawArea(c, s, a) end

  if s.result then -- the result covers the chips and buttons
    c:fill(1, 18, V.SEAT_W, 7, C.panel)
    c:fill(1, 18, V.SEAT_W, 1, C.panel, "\140", C.trim)
    smallDice(c, 2, 20, s.dice[1], s.dice[2])
    W.title(c, 15, 20, 9, tostring(s.dice[1] + s.dice[2]), C.ivory, 1)
    c:text(26, 19, eventText(s), s.event == "sevenout" and C.red or C.cyan)
    if not s.won then
      c:text(26, 21, "You had no bets on this roll", C.dim)
      return
    end
    if s.waiting then c:text(41, 19, "Waiting for bank", C.pink) end
    local net = s.won - s.lost
    W.title(c, 26, 20, 30, V.outcome(s.won, s.lost), net > 0 and C.glow or C.dim, 1)
    c:text(26, 23, ("Won %s  Lost %s"):format(W.fit(s.won, 7), W.fit(s.lost, 7)), C.ivory)
    local n = ("Net %s%s"):format(net > 0 and "+" or "", W.money(net))
    c:text(26, 24, n, net > 0 and C.glow or C.dim)
    return
  end

  -- the last bet touched: its name, payout and stake
  c:fill(1, 18, V.SEAT_W, 1, C.indigo)
  if s.focus then
    local odds = V.oddsOf(s.focus)
    local id = odds and s.bets[odds] and odds or s.focus
    local info
    if odds then
      info = ("bet %s  odds %s pay %s"):format(W.fit(s.bets[s.focus] or 0, 6), W.fit(s.bets[odds] or 0, 6), R.pays(odds, s.point))
    else
      info = ("pays %s  bet %s"):format(R.pays(id, s.point):match("^[^,]+"), W.fit(s.bets[id] or 0, 9))
    end
    if R.isOff(id, s.point) and s.bets[id] then info = info .. " OFF" end
    c:text(2, 18, R.bets[s.focus].name:sub(1, V.SEAT_W - #info - 4), C.cyan)
    c:text(V.SEAT_W - #info, 18, info, C.ivory)
  end
  if s.locked then -- betting is closed
    c:center(1, 20, V.SEAT_W, "In play " .. W.money(R.total(s.bets)), C.cyan)
    c:center(1, 22, V.SEAT_W, s.locked, C.ivory)
    return
  end

  local x = 2
  for i, v in ipairs(s.chips) do
    local bg = Theme.chips[i]
    local on = s.chip == v
    screen:button({ id = "chip" .. v, x = x, y = 19, w = 7, h = 2, label = W.fit(v, 5), bg = bg, fg = ink(bg) })
    for y = 19, 20 do
      c:text(x, y, "\149", on and C.cyan or C.dim, bg)
      c:text(x + 6, y, "\149", bg, on and C.cyan or C.dim)
    end
    if on then c:center(x, 20, 7, "\30", ink(bg), bg) end
    x = x + 8
  end
  c:text(43, 19, "In play", C.dim)
  c:text(51, 19, W.fit(s.inPlay, 6), C.ivory)
  c:text(43, 20, "New", C.dim)
  c:text(51, 20, W.fit(s.new, 6), C.glow)

  local none = next(s.bets) == nil
  button(screen, "undo", 2, 22, 8, 3, "UNDO", C.purple, not s.canUndo and "Nothing to undo" or nil)
  button(screen, "remove", 11, 22, 10, 3, s.taking and "CANCEL" or "TAKE DOWN", s.taking and C.red or C.purple,
    none and "You have no bets to take down" or nil)
  button(screen, "again", 22, 22, 8, 3, "REPEAT", C.purple, s.noRepeat)
  button(screen, "help", 31, 22, 7, 3, "?", C.purple)
  button(screen, "ready", 39, 22, 9, 3, s.ready and "WAIT" or "READY", s.ready and C.green or C.cyan, none and "Place a bet first" or nil)
  button(screen, "eject", 49, 22, 8, 3, "EJECT", C.indigo)
end

-- One small dome is drawn per frame, then copied to every seat.
local mini = Pix.canvas(30, 20)
function V.miniDome(s)
  mini:fill(1, 1, 30, 20, C.deep)
  Theme.dome(60, 60, s.rolling):stamp(mini, 1, 1, Theme.rgb)
end
function V.seatDome(screen) screen.canvas:copy(mini, 1, 1, 30, 20, 2, 4) end

-- A seat during the roll, when the table has no shared display. Only
-- V.seatDome is drawn again for each frame.
function V.seatRoll(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  local x, w = 34, 23
  W.title(c, x, 5, w, "ROLL", C.pink, 2)
  c:center(x, 10, w, s.point and "Point is " .. s.point or "Come-out roll", s.point and C.glow or C.cyan)
  local ids = {}
  for id in pairs(s.bets) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b)
    if s.bets[a] ~= s.bets[b] then return s.bets[a] > s.bets[b] end
    return a < b
  end)
  for i, id in ipairs(ids) do
    if i > 6 and #ids > 7 then
      c:center(x, 18, w, ("+%d more"):format(#ids - 6), C.dim)
      break
    end
    local amount = W.fit(s.bets[id], 7)
    c:text(x, 11 + i, R.bets[id].name:sub(1, w - #amount - 1), C.ivory)
    c:text(x + w - #amount, 11 + i, amount, C.glow)
  end
  c:center(x, 20, w, #ids > 0 and "In play " .. W.money(R.total(s.bets)) or "No bets this roll", C.cyan)
  c:center(x, 22, w, "Last rolls", C.dim)
  rolls(c, x + 2, 23, s.history, 4, 5)
end

---------------------------------------------------------------- shared display

local NUMBER_X = {}
for i, n in ipairs(R.POINTS) do NUMBER_X[n] = 2 + (i - 1) * 9 end

-- where the puck sits for a point (nil = OFF, at the left)
function V.puckX(point) return point and NUMBER_X[point] + 1 or 2 end

function V.displayDome(screen, s)
  -- 54 cells wide and 28 high. Clear it first: the dome's edge takes its
  -- background from the canvas, so the last frame's colors would build up.
  screen.canvas:fill(1, 2, 54, 28, C.deep)
  Theme.dome(108, 84, s.rolling):stamp(screen.canvas, 1, 2, Theme.rgb)
end

-- The numbers, with the puck above them. s.puck is its position while it
-- slides; the number only lights up once it gets there.
function V.displayNumbers(screen, s)
  local c = screen.canvas
  c:fill(1, 31, 54, 1, C.deep)
  for _, n in ipairs(R.POINTS) do
    local x = NUMBER_X[n]
    local on = s.point == n and not s.puck
    local bg = on and C.glow or C.indigo
    c:fill(x, 32, 8, 5, bg)
    W.title(c, x, 33, 8, tostring(n), on and C.black or C.cyan, 1)
    c:center(x, 36, 8, (n == 6 and "SIX") or (n == 9 and "NINE") or "", on and C.black or C.dim, bg)
  end
  local x = math.floor((s.puck or V.puckX(s.point)) + 0.5)
  local bg = s.point and C.glow or C.dim
  c:fill(x, 31, 6, 1, bg)
  c:center(x, 31, 6, s.point and "ON" or "OFF", C.black, bg)
  if not s.point and not s.puck then c:text(10, 31, "COME-OUT ROLL", C.cyan) end
end

-- everything to the right of the dome and numbers
function V.displayPanel(screen, s)
  local c, w, h = screen.canvas, V.DISPLAY_W, V.DISPLAY_H
  local x = 56
  c:fill(x, 2, w - x + 1, h - 2, C.panel)
  c:fill(x, 2, 1, h - 2, C.panel, "\149", C.trim)
  local px, pin = x + 1, w - x - 1
  c:center(px, 3, pin, "* NEON BUBBLE *", C.cyan)
  W.title(c, px, 5, pin, "CRAPS", C.pink, 2)
  c:center(px, 10, pin, ("Bets %s to %s"):format(W.fit(s.min, 6), W.fit(s.max, 7)), C.dim)

  if s.result then
    local col = s.event == "sevenout" and C.red or (s.event == "made" or s.event == "natural") and C.green or C.ivory
    W.title(c, px, 12, pin, tostring(s.dice[1] + s.dice[2]), col, 3)
    c:center(px, 18, pin, eventText(s), col)
    local hard = s.dice[1] == s.dice[2] and R.isPoint[s.dice[1] * 2]
    c:center(px, 19, pin, ("%d + %d%s"):format(s.dice[1], s.dice[2], hard and "  THE HARD WAY" or ""), C.dim)
  elseif s.time then
    c:center(px, 12, pin, "PLACE YOUR BETS", C.ivory)
    W.title(c, px, 14, pin, tostring(s.time), s.time <= 5 and C.red or C.cyan, 3)
  else
    c:center(px, 12, pin, s.banner[1], C.ivory)
    W.title(c, px, 14, pin, s.banner[2], C.cyan, 1)
    W.title(c, px, 17, pin, s.banner[3], C.pink, 1)
  end

  c:center(px, 22, pin, "LAST ROLLS", C.cyan)
  rolls(c, px + 1, 23, s.history, 4, 5)
  local older = {}
  for i = 5, #s.history do older[#older + 1] = s.history[i] end
  rolls(c, px + 1, 25, older, 4, 5)
  c:center(px, 28, pin, "SEATS", C.cyan)
  for i, st in ipairs(s.seats) do
    if i > 8 then break end
    local col = st == "WIN" and C.glow or (st == "READY" or st == "BETS IN") and C.green or C.dim
    c:text(px + 2, 28 + i, "Seat " .. i, C.ivory)
    c:text(px + pin - 1 - #st, 28 + i, st, col)
  end
end

function V.display(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  c:fill(1, 1, V.DISPLAY_W, 1, C.deep, "\140", C.trim)
  c:fill(1, V.DISPLAY_H, V.DISPLAY_W, 1, C.deep, "\140", C.trim)
  V.displayDome(screen, s)
  V.displayNumbers(screen, s)
  V.displayPanel(screen, s)
end

return V
