-- Roulette screens. Each function draws from a state table and changes nothing
-- else. Drawing and touches use the same bet areas, so they always match.
local W = require("casino.table.widgets")
local Pix = require("casino.lib.pix")
local Theme = require("casino.themes.roulette")
local R = require("casino.games.roulette")

local V = {}
local C = Theme.C

V.SEAT_W, V.SEAT_H = 57, 24
V.DISPLAY_W, V.DISPLAY_H = 79, 38

local function ink(bg) -- text color that's easy to read on this background
  return (bg == C.ivory or bg == C.gold or bg == C.bright or bg == C.glow or bg == C.zero or bg == C.dim) and C.black or C.ivory
end

---------------------------------------------------------------- betting areas

local GX, GY = 5, 4 -- top-left number cell of the betting layout

local function cellOf(n) -- cell of a number from 1 to 36
  return GX + math.floor((n - 1) / 3) * 4, GY + (2 - (n - 1) % 3) * 3
end
V.cellOf = cellOf

local OUTSIDE = {
  { "dozen1", 5, 13, 15, "1ST 12", C.wood }, { "dozen2", 21, 13, 15, "2ND 12", C.wood },
  { "dozen3", 37, 13, 15, "3RD 12", C.wood },
  { "low", 5, 15, 7, "1-18" }, { "even", 13, 15, 7, "EVEN" }, { "red", 21, 15, 7, "RED", C.red },
  { "black", 29, 15, 7, "BLACK", C.black }, { "odd", 37, 15, 7, "ODD" }, { "high", 45, 15, 7, "19-36" },
  { "col3", 53, 4, 4, "2:1" }, { "col2", 53, 7, 4, "2:1" }, { "col1", 53, 10, 4, "2:1" },
}

-- Every bet's touch area { x, y, w, h } and chip position { cx, cy, cw }.
local function buildZones(double)
  local z = {}
  local function add(list, x, y, w, h, cx, cy, cw)
    local id = type(list) == "table" and R.insideId(list) or list
    z[id] = { id = id, x = x, y = y, w = w, h = h, cx = cx or x, cy = cy or y, cw = cw or 1 }
  end
  for n = 1, 36 do
    local x, y = cellOf(n)
    add({ n }, x, y, 3, 2, x, y + 1, 3)
    if n <= 33 then add({ n, n + 3 }, x + 3, y, 1, 2) end
    if n % 3 ~= 0 then
      add({ n, n + 1 }, x, y - 1, 3, 1, x + 1)
      if n <= 32 then add({ n, n + 1, n + 3, n + 4 }, x + 3, y - 1, 1, 1) end
    end
    if n % 3 == 1 then -- the line under the numbers
      add({ n, n + 1, n + 2 }, x, GY + 8, 3, 1, x + 1)
      if n <= 31 then add({ n, n + 1, n + 2, n + 3, n + 4, n + 5 }, x + 3, GY + 8, 1, 1) end
    end
  end
  local gx = GX - 1 -- the line beside zero
  if double then
    add({ 37 }, 1, GY, 3, 3, 1, GY + 2, 3)
    add({ 0 }, 1, GY + 5, 3, 3, 1, GY + 7, 3)
    add({ 0, 37 }, 1, GY + 3, 2, 2)
    add({ 0, 2, 37 }, 3, GY + 3, 1, 2)
    add({ 3, 37 }, gx, GY, 1, 2)
    add({ 2, 3, 37 }, gx, GY + 2, 1, 1)
    add({ 2, 37 }, gx, GY + 3, 1, 1)
    add({ 0, 2 }, gx, GY + 4, 1, 1)
    add({ 0, 1, 2 }, gx, GY + 5, 1, 1)
    add({ 0, 1 }, gx, GY + 6, 1, 2)
    add({ 0, 1, 2, 3, 37 }, gx, GY + 8, 1, 1)
  else
    add({ 0 }, 1, GY, 3, 8, 1, GY + 4, 3)
    add({ 0, 3 }, gx, GY, 1, 2)
    add({ 0, 2, 3 }, gx, GY + 2, 1, 1)
    add({ 0, 2 }, gx, GY + 3, 1, 2)
    add({ 0, 1, 2 }, gx, GY + 5, 1, 1)
    add({ 0, 1 }, gx, GY + 6, 1, 2)
    add({ 0, 1, 2, 3 }, gx, GY + 8, 1, 1)
  end
  for _, o in ipairs(OUTSIDE) do add(o[1], o[2], o[3], o[4], 2, o[2], o[3] + 1, o[4]) end

  local cells = {}
  for id, a in pairs(z) do
    for y = a.y, a.y + a.h - 1 do
      for x = a.x, a.x + a.w - 1 do cells[y * 100 + x] = id end
    end
  end
  return { zones = z, cells = cells }
end

local built = {}
local function areas(double)
  double = double and true or false
  built[double] = built[double] or buildZones(double)
  return built[double]
end
function V.zones(double) return areas(double).zones end
function V.betAt(x, y, double) return areas(double).cells[y * 100 + x] end

---------------------------------------------------------------- shared parts

local function wheel(c, x, y, r, s, labels)
  local buf, at = Theme.wheel(r, s.double, s.turn, s.ball)
  buf:stamp(c, x, y, Theme.rgb)
  if not labels then return end
  for _, l in ipairs(at) do
    local t = R.label(l.n)
    local bg = Theme.pocket[R.color(l.n)]
    c:text(x + math.floor(l.x / 2 - #t / 2 + 0.5), y + math.floor(l.y / 3), t, ink(bg), bg)
  end
end

local function plate(c, x, y, w, h, n, k) -- the result in big digits
  local bg = Theme.pocket[R.color(n)]
  c:fill(x, y, w, h, C.glow)
  c:fill(x + 1, y + 1, w - 2, h - 2, bg)
  W.title(c, x, y + math.floor((h - math.ceil(5 * k / 3)) / 2), w, R.label(n), ink(bg), k)
end

local function history(c, x, y, list, first, last)
  for i = first, math.min(last, #list) do
    local bg = Theme.pocket[R.color(list[i])]
    local cx = x + (i - first) * 5
    c:fill(cx, y, 4, 1, bg)
    c:center(cx, y, 4, R.label(list[i]) .. R.color(list[i]):sub(1, 1):upper(), ink(bg), bg)
  end
end

-- stake text that fits: an amount, or a dot when there's no room
-- (the info line always has the full amount)
local function stakeText(n, w)
  local t = W.fit(n, w)
  return #t <= w and t or "\7"
end

---------------------------------------------------------------- seat

local function drawCell(c, n, s, bg, fg)
  local label = R.label(n) .. (n >= 1 and n <= 36 and R.color(n):sub(1, 1):upper() or "")
  if n >= 1 and n <= 36 then
    local x, y = cellOf(n)
    c:fill(x, y, 3, 2, bg)
    c:center(x, y, 3, label, fg, bg)
  else
    local z = V.zones(s.double)["n" .. n]
    c:fill(z.x, z.y, z.w, z.h, bg)
    c:center(z.x, z.y + (s.double and 1 or 3), z.w, label, fg, bg)
  end
end

local function drawOutside(c, o, bg)
  c:fill(o[2], o[3], o[4], 2, bg)
  c:center(o[2], o[3], o[4], o[5], ink(bg), bg)
end

-- the empty betting layout is drawn once, then copied
local bases = {}
local function base(double)
  local key = double and true or false
  if bases[key] then return bases[key] end
  local c = Pix.canvas(V.SEAT_W, V.SEAT_H)
  c:fill(1, 1, V.SEAT_W, V.SEAT_H, C.felt)
  -- these lines are where splits, corners and streets are touched
  for col = -1, 10 do c:fill(GX + 3 + col * 4, GY, 1, 8, C.felt, "\149", C.line) end
  for row = 1, 2 do
    c:fill(GX, GY + row * 3 - 1, 47, 1, C.felt, "\140", C.line)
    for col = -1, 10 do c:text(GX + 3 + col * 4, GY + row * 3 - 1, "+", C.line) end
  end
  c:fill(GX - 1, GY + 8, 48, 1, C.felt, "\140", C.line)
  if double then c:fill(1, GY + 3, 3, 2, C.felt, "\140", C.line) end
  for n = 0, double and 37 or 36 do
    local bg = Theme.pocket[R.color(n)]
    drawCell(c, n, { double = double }, bg, ink(bg))
  end
  for _, o in ipairs(OUTSIDE) do drawOutside(c, o, o[6] or C.deep) end
  bases[key] = c
  return c
end

local function layout(c, s)
  local bets, zones = R.bets(s.double), V.zones(s.double)
  c:copy(base(s.double), 1, 4, V.SEAT_W, 13, 1, 4)
  if s.result then
    drawCell(c, s.result, s, C.glow, C.black)
  elseif s.focus then
    if s.focus:find("^n%d") then
      for n in pairs(bets[s.focus].covers) do drawCell(c, n, s, C.bright, C.black) end
    end
  end
  for _, o in ipairs(OUTSIDE) do
    if s.result and bets[o[1]].covers[s.result] then drawOutside(c, o, C.glow)
    elseif not s.result and s.focus == o[1] then drawOutside(c, o, C.bright) end
  end
  for id, stake in pairs(s.stakes) do
    local z = zones[id]
    local won = not s.result or bets[id].covers[s.result]
    local bg = not won and C.dim or s.focus == id and not s.result and C.ivory or C.bright
    if z.cw == 1 then
      c:text(z.cx, z.cy, "\7", C.black, bg)
    elseif id:find("^n%d") then
      c:fill(z.cx, z.cy, z.cw, 1, bg)
      c:center(z.cx, z.cy, z.cw, stakeText(stake, z.cw), C.black, bg)
    else
      local t = stakeText(stake, z.cw)
      if #t + 2 <= z.cw then t = " " .. t .. " " end
      c:center(z.cx, z.cy, z.cw, t, C.black, bg)
    end
  end
end

local function topBar(c, s)
  c:fill(1, 1, V.SEAT_W, 2, C.panel)
  c:text(2, 1, "ROULETTE", C.bright)
  c:text(2, 2, "Seat " .. s.seat .. (s.card and "  #" .. s.card or ""), C.dim)
  if s.balance then
    local bal = W.money(s.balance)
    c:text(V.SEAT_W - #bal, 1, bal, C.ivory)
    c:text(V.SEAT_W - 7, 2, "credits", C.dim)
  end
  local hurry = s.time and s.time <= 5
  c:center(20, 1, 18, s.time and s.time .. "s" or s.phaseText or "", hurry and C.red or C.bright)
  if s.time then -- time left
    c:fill(20, 2, 18, 1, C.panel, "\140", C.woodDark)
    c:fill(20, 2, math.min(18, math.floor(18 * s.time / s.window + 0.5)), 1, C.panel, "\140", hurry and C.red or C.gold)
  end
  -- what to do next, or why the last touch was refused
  c:fill(1, 3, V.SEAT_W, 1, s.toast and C.red or C.gold)
  c:center(1, 3, V.SEAT_W, s.toast or s.hint or "", s.toast and C.ivory or C.black)
end

local function button(screen, id, x, y, w, h, label, bg, off)
  screen:button({ id = id, x = x, y = y, w = w, h = h, label = label, off = off,
    bg = off and C.panel or bg, fg = off and C.dim or ink(bg) })
end

-- no usable card, or a message that needs the whole screen
function V.seatMessage(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  W.title(c, 1, 7, V.SEAT_W, "ROULETTE", C.bright, 2)
  c:center(1, 12, V.SEAT_W, "* MIDNIGHT GOLD *", C.gold)
  c:center(1, 15, V.SEAT_W, s.title, C.ivory)
  c:center(1, 17, V.SEAT_W, s.detail or "", C.dim)
  if s.card or s.canEject then button(screen, "eject", 23, 20, 13, 3, "EJECT", C.wood) end
end

local HELP = {
  { "Straight   1 number", "35:1" }, { "Split      2 numbers", "17:1" }, { "Street     3 in a row", "11:1" },
  { "Corner     4 numbers", "8:1" }, { "Six line   6 numbers", "5:1" }, { "Dozen or column", "2:1" },
  { "Red/Black  Odd/Even  1-18/19-36", "1:1" },
}
function V.seatHelp(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  for i, row in ipairs(HELP) do
    c:text(4, 4 + i, row[1], C.ivory)
    c:text(50, 4 + i, row[2], C.bright)
  end
  if s.double then c:text(4, 12, "First five 0-00-1-2-3 (worse odds)", C.ivory) c:text(50, 12, "6:1", C.bright) end
  c:text(4, 14, "Touch a number to bet on it. Touch the line between", C.dim)
  c:text(4, 15, "numbers for a split, or where lines cross for a", C.dim)
  c:text(4, 16, "corner. The line under the numbers is for streets", C.dim)
  c:text(4, 17, "and six lines. " .. (s.double and "0 and 00 lose" or "0 loses") .. " every outside bet.", C.dim)
  c:center(1, 19, V.SEAT_W, ("Table bets: %s to %s a spin"):format(W.money(s.min), W.money(s.max)), C.gold)
  button(screen, "closehelp", 23, 21, 13, 3, "BACK", C.bright)
end

function V.seat(screen, s)
  local c = screen.canvas
  screen:clear(C.felt)
  topBar(c, s)
  layout(c, s)

  if s.result then -- the result covers the chips and buttons
    c:fill(1, 17, V.SEAT_W, 8, C.panel)
    plate(c, 2, 18, 13, 6, s.result, 2)
    c:text(17, 18, R.label(s.result) .. " " .. R.color(s.result):upper(), C.ivory)
    if not s.bet then
      c:center(17, 21, 40, "You had no bet on this spin", C.dim)
      return
    end
    local net = s.paid - s.bet
    W.title(c, 17, 20, 40, V.outcome(s.bet, s.paid), net > 0 and C.bright or C.dim, 1)
    local n = ("Net %s%s"):format(net > 0 and "+" or "", W.money(net))
    local line = ("Bet %s  Paid %s"):format(W.money(s.bet), W.money(s.paid))
    if #line + #n <= 38 then
      c:text(17, 23, line, C.ivory)
      c:text(V.SEAT_W - #n, 23, n, net > 0 and C.bright or C.dim)
    else -- very large amounts need two lines
      c:text(17, 23, line, C.ivory)
      c:text(17, 24, n, net > 0 and C.bright or C.dim)
    end
    if s.waiting then c:text(30, 18, "Payout waiting for bank", C.gold) end
    return
  end

  -- the last bet touched: its name, payout and stake
  c:fill(1, 17, V.SEAT_W, 1, C.deep)
  if s.focus then
    local b = R.bets(s.double)[s.focus]
    c:text(2, 17, b.name, C.bright)
    local info = ("pays %d:1  stake %s"):format(b.pays, W.money(s.stakes[s.focus] or 0))
    c:text(V.SEAT_W - #info, 17, info, C.ivory)
  end
  local total = R.total(s.stakes)
  if s.locked then -- betting is closed for this seat
    c:center(1, 19, V.SEAT_W, total > 0 and "Total bet " .. W.money(total) or "", C.bright)
    c:center(1, 21, V.SEAT_W, s.locked, C.ivory)
    return
  end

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
  c:text(49, 19, W.fit(total, 9), C.bright)
  if total > 0 then c:text(43, 20, s.ready and "Ready" or "Pending", s.ready and C.bright or C.dim) end

  local none = total == 0 and "Place a bet first" or nil
  button(screen, "undo", 2, 22, 8, 3, "UNDO", C.woodLight, not s.canUndo and "Nothing to undo" or nil)
  button(screen, "clear", 11, 22, 8, 3, "CLEAR", C.wood, none)
  button(screen, "again", 20, 22, 8, 3, "REPEAT", C.wood, s.noRepeat)
  button(screen, "help", 29, 22, 7, 3, "?", C.wood)
  button(screen, "ready", 37, 22, 11, 3, s.ready and "WAIT" or "READY", s.ready and C.zero or C.bright, none)
  button(screen, "eject", 49, 22, 8, 3, "EJECT", C.woodDark)
end

function V.outcome(bet, paid)
  if paid > bet then return "YOU WIN" end
  if paid == bet then return "EVEN" end
  return paid > 0 and "SOME BACK" or "NO WIN"
end

-- A seat during the spin, when the table has no shared display. Only
-- V.seatWheel is drawn again for each frame.
function V.seatSpin(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  topBar(c, s)
  local x, w = 34, 23
  W.title(c, x, 5, w, "SPIN", C.bright, 2)
  c:center(x, 10, w, next(s.stakes) and "Your bets" or "No bet this spin", C.dim)
  local ids = {}
  for id in pairs(s.stakes) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b)
    if s.stakes[a] ~= s.stakes[b] then return s.stakes[a] > s.stakes[b] end
    return a < b
  end)
  for i, id in ipairs(ids) do
    if i > 6 and #ids > 7 then
      c:center(x, 17, w, ("+%d more"):format(#ids - 6), C.dim)
      break
    end
    local amount = W.fit(s.stakes[id], 9)
    c:text(x, 10 + i, R.bets(s.double)[id].name:sub(1, w - #amount - 1), C.ivory)
    c:text(x + w - #amount, 10 + i, amount, C.bright)
  end
  if #ids > 0 then c:center(x, 20, w, "Total " .. W.money(R.total(s.stakes)), C.bright) end
  c:center(x, 22, w, "Last results", C.dim)
  history(c, x + 2, 23, s.history, 1, 4)
end

-- One small wheel is drawn per frame, then copied to every seat.
local mini = Pix.canvas(30, 20)
function V.miniWheel(s)
  mini:fill(1, 1, 30, 20, C.deep)
  wheel(mini, 1, 1, 30, s, false)
end
function V.seatWheel(screen) screen.canvas:copy(mini, 1, 1, 30, 20, 2, 4) end

---------------------------------------------------------------- shared display

function V.displayWheel(screen, s)
  -- 51 cells wide and 34 high. Clear it first: the wheel's edge takes its
  -- background from the canvas, so the last frame's colors would build up.
  screen.canvas:fill(3, 3, 51, 34, C.deep)
  wheel(screen.canvas, 3, 3, 51, s, true)
end

-- everything except the wheel
function V.displayPanel(screen, s)
  local c, w, h = screen.canvas, V.DISPLAY_W, V.DISPLAY_H
  local x = 56
  c:fill(x, 2, w - x + 1, h - 2, C.panel)
  c:fill(x, 2, 1, h - 2, C.panel, "\149", C.gold)
  local px, pin = x + 1, w - x - 1
  c:center(px, 3, pin, "* MIDNIGHT GOLD *", C.gold)
  W.title(c, px, 5, pin, "ROULETTE", C.bright, 1)
  c:center(px, 8, pin, ("Bets %s to %s"):format(W.fit(s.min, 6), W.fit(s.max, 7)), C.dim)

  if s.result then
    plate(c, px + 3, 10, pin - 6, 9, s.result, 3)
    c:center(px, 20, pin, R.color(s.result):upper(), C.ivory)
    c:center(px, 21, pin, s.result == 0 and "ZERO" or s.result == 37 and "DOUBLE ZERO"
      or (s.result % 2 == 0 and "EVEN" or "ODD") .. "  " .. (s.result <= 18 and "1-18" or "19-36"), C.dim)
  elseif s.time then
    c:center(px, 11, pin, "PLACE YOUR BETS", C.ivory)
    W.title(c, px, 13, pin, tostring(s.time), s.time <= 5 and C.red or C.bright, 3)
  else
    c:center(px, 11, pin, s.banner[1], C.ivory)
    W.title(c, px, 14, pin, s.banner[2], C.bright, 1)
    W.title(c, px, 17, pin, s.banner[3], C.bright, 1)
  end

  c:center(px, 23, pin, "LAST RESULTS", C.gold)
  history(c, px + 1, 24, s.history, 1, 4)
  history(c, px + 1, 26, s.history, 5, 8)
  c:center(px, 28, pin, "SEATS", C.gold)
  for i, st in ipairs(s.seats) do
    if i > 8 then break end
    local col = st == "WIN" and C.bright or (st == "READY" or st == "BETS IN") and C.zero or C.dim
    c:text(px + 2, 28 + i, "Seat " .. i, C.ivory)
    c:text(px + pin - 1 - #st, 28 + i, st, col)
  end
end

function V.display(screen, s)
  local c = screen.canvas
  screen:clear(C.deep)
  c:fill(1, 1, V.DISPLAY_W, 1, C.woodDark, "\140", C.gold)
  c:fill(1, V.DISPLAY_H, V.DISPLAY_W, 1, C.woodDark, "\140", C.gold)
  V.displayWheel(screen, s)
  V.displayPanel(screen, s)
end

return V
