-- Slot machine screens, for a monitor 1 block wide and 2 tall. Each function
-- draws a whole screen from a state table and changes nothing else.
local W = require("casino.table.widgets")
local Theme = require("casino.themes.slots")

local V = {}
local C = Theme.C

V.SEAT_W, V.SEAT_H = 15, 24
local REELS_Y = 4

local LIGHT = { [C.cream] = true, [C.gold] = true, [C.green] = true, [C.dim] = true, [C.glow] = true }
local function button(screen, id, x, y, w, h, label, bg, off)
  screen:button({ id = id, x = x, y = y, w = w, h = h, label = label, off = off, bg = off and C.reelA or bg,
    fg = off and C.dim or LIGHT[bg] and C.black or C.cream })
end

-- split text into lines that fit, up to `max` of them
function V.wrap(text, max)
  local out, line = {}, ""
  for word in text:gmatch("%S+") do
    if line ~= "" and #line + 1 + #word > V.SEAT_W then
      out[#out + 1], line = line, word
    else
      line = line == "" and word or line .. " " .. word
    end
  end
  out[#out + 1] = line
  while #out > max do table.remove(out) end
  return out
end

-- coins -> credits at this bet level, kept short enough to fit
local function credits(s, coins, w) return W.fit(coins * s.level, w) end

-- Row 1 is always plain text. Block letters on the edge would spill into the
-- monitor's border, because it copies the background color next to it.
local function top(screen, s)
  local c = screen.canvas
  screen:clear(C.panel)
  W.title(c, 1, 2, V.SEAT_W, s.m.title, s.free and C.cream or C.gold)
end

local function bottom(screen, s)
  button(screen, "pays", 1, 23, 7, 2, "PAYS", C.reelB, s.busy)
  button(screen, "eject", 9, 23, 7, 2, "EJECT", C.reelB)
end

local function money(c, s)
  c:fill(1, 17, V.SEAT_W, 1, C.black)
  c:text(1, 17, "CR", C.dim)
  if s.balance then
    local text = W.fit(s.balance, 12)
    c:text(V.SEAT_W - #text + 1, 17, text, C.cream)
  end
end

-- The reels. This is all that's drawn for each frame of a spin.
-- s: m, step, plan, t, glow, before
function V.reels(screen, s)
  Theme.reels(s.m, s.step, s.plan, s.t, s.glow, s.before):stamp(screen.canvas, 1, REELS_Y, screen.rgb)
end

-- The main screen. s: m, level, balance, step, plan, t, glow, status (the line
-- above the reels), win (coins so far), hint, free (true during a bonus),
-- busy (what's happening, while nothing but EJECT can be touched), locked (why
-- nobody can spin), toast (a message), lessOff and moreOff (why that button
-- is off), cost (the bet, once it's confirmed)
function V.seat(screen, s)
  local c = screen.canvas
  top(screen, s)
  c:fill(1, 1, V.SEAT_W, 1, s.free and C.red or C.black)
  c:center(1, 1, V.SEAT_W, s.status or ("MAX WIN %dx"):format(s.m.maxWin), s.free and C.cream or C.dim)
  V.reels(screen, s)
  if s.win then
    c:fill(1, 16, V.SEAT_W, 1, C.gold)
    c:center(1, 16, V.SEAT_W, "WIN " .. credits(s, s.win, 11), C.black, C.gold)
  else
    c:center(1, 16, V.SEAT_W, s.hint or "", C.dim)
  end
  money(c, s)
  button(screen, "less", 1, 18, 3, 2, "-", C.reelB, s.busy or s.lessOff)
  button(screen, "more", 13, 18, 3, 2, "+", C.reelB, s.busy or s.moreOff)
  c:center(4, 18, 9, "BET", C.dim)
  c:center(4, 19, 9, W.fit(s.cost or s.m.cost * s.level, 9), C.cream)
  -- messages go on the SPIN button: it's where the player just touched
  local text = s.toast or not s.busy and s.locked
  button(screen, "spin", 1, 20, V.SEAT_W, 3, text and "" or s.busy or "SPIN", C.green, s.busy or s.locked)
  if text then
    local lines = V.wrap(text, 3)
    local bg = s.toast and C.red or C.reelA
    c:fill(1, 20, V.SEAT_W, 3, bg)
    for i, line in ipairs(lines) do c:center(1, 19 + i + (#lines == 1 and 1 or 0), V.SEAT_W, line, C.cream) end
  end
  bottom(screen, s)
end

-- The pick bonus. s: m, level, balance, pick (the step), opened (a list of the
-- box numbers touched, in order), done (shows what was in the other boxes)
function V.pick(screen, s)
  local c = screen.canvas
  top(screen, { m = s.m, free = true })
  c:fill(1, 1, V.SEAT_W, 1, C.red)
  local left = s.pick.count - #s.opened
  c:center(1, 1, V.SEAT_W, left > 0 and ("PICK %d MORE"):format(left) or "BONUS WON", C.cream)
  local prize, won = {}, 0
  for i, box in ipairs(s.opened) do
    prize[box] = s.pick.prizes[i]
    won = won + (s.pick.prizes[i].coins or 0)
  end
  local other = #s.opened
  for box = 1, #s.pick.prizes do
    local x, y = (box - 1) % 3 * 5 + 1, REELS_Y + math.floor((box - 1) / 3) * 4
    local p, mine = prize[box], prize[box] ~= nil
    if not p and s.done then
      other = other + 1
      p = s.pick.prizes[other]
    end
    local bg = mine and C.gold or p and C.panel or ((box % 2 == 1) and C.spare2 or C.spare4)
    button(screen, "box" .. box, x, y, 5, 4, p and (p.text or credits(s, p.coins or 0, 5)) or "?", bg, p and "That one's open")
    if mine then
      c:fill(x, y, 5, 4, C.gold)
      c:center(x, y + 1, 5, p.text or credits(s, p.coins or 0, 5), C.black)
    end
  end
  c:fill(1, 16, V.SEAT_W, 1, C.gold)
  c:center(1, 16, V.SEAT_W, "WIN " .. credits(s, won, 11), C.black)
  money(c, s)
  c:center(1, 19, V.SEAT_W, left > 0 and "Touch a box" or "Well done!", C.cream)
  c:center(1, 21, V.SEAT_W, "Bonus is saved", C.dim)
  button(screen, "eject", 9, 23, 7, 2, "EJECT", C.reelB)
end

local PER_PAGE = 4

-- every symbol worth explaining (blanks aren't)
local function listed(m)
  local out = {}
  for _, key in ipairs(m.order) do
    local def = m.symbols[key]
    if def.pays or def.wild or def.scatter then out[#out + 1] = key end
  end
  return out
end

-- the pages of symbols, then one of rules
function V.payPages(m) return math.ceil(#listed(m) / PER_PAGE) + 1 end

-- What each symbol pays at this bet, a few at a time. s: m, level, page
function V.pays(screen, s)
  local c, m = screen.canvas, s.m
  top(screen, s)
  local pages = V.payPages(m)
  c:center(1, 1, V.SEAT_W, ("PAYS %d of %d"):format(s.page, pages), C.dim)
  if s.page == pages then
    local y = 5
    local rules = { m.ways and (m.rows ^ m.reels .. " ways") or (#m.lines == 1 and "1 line" or #m.lines .. " lines"),
      "left to right" }
    for name, g in pairs(m.groups or {}) do
      rules[#rules + 1] = g.name
      for n, coins in pairs(g.pays) do rules[#rules + 1] = ("%d: %s"):format(n, credits(s, coins, 11)) end
    end
    for _, line in ipairs(m.rules or {}) do rules[#rules + 1] = line end
    rules[#rules + 1] = "Max win:"
    rules[#rules + 1] = credits(s, m.maxWin * m.cost, 15)
    for _, line in ipairs(rules) do
      c:center(1, y, V.SEAT_W, line, C.cream)
      y = y + 1
    end
  else
    local tw, keys = Theme.tileSize(m), listed(m)
    -- keep symbols off the edge, like the reels do: move small ones over by a
    -- cell. There's no room to move big ones, so use their narrow art instead.
    local x, side = 2, nil
    if tw > 3 then x, side = 1, "left" end
    for i = 1, PER_PAGE do
      local key = keys[(s.page - 1) * PER_PAGE + i]
      if key then
        local y, def = 4 + (i - 1) * 5, m.symbols[key]
        Theme.tile(m, key, C.reelA, side):stamp(c, x, y, screen.rgb)
        local rows = {}
        for n = m.reels * m.rows, 1, -1 do
          if def.pays and def.pays[n] then rows[#rows + 1] = ("%d: %s"):format(n, credits(s, def.pays[n], 12 - x - tw)) end
        end
        if def.wild then table.insert(rows, 1, def.mult and "WILD x" .. def.mult or "WILD") end
        if def.scatter and #rows < 4 then table.insert(rows, 1, "BONUS") end
        for j, text in ipairs(rows) do c:text(x + tw + 1, y + j - 1, text, C.cream) end
      end
    end
  end
  button(screen, "back", 1, 23, 7, 2, "BACK", C.reelB)
  button(screen, "next", 9, 23, 7, 2, "NEXT", C.reelB)
end

-- Instead of the controls, such as when there's no card.
-- s: m, step, plan, t, title, detail, card (true if something's in the drive)
function V.message(screen, s)
  local c = screen.canvas
  top(screen, s)
  c:center(1, 1, V.SEAT_W, ("MAX WIN %dx"):format(s.m.maxWin), C.dim)
  V.reels(screen, s)
  local y = 17
  for i, text in ipairs({ s.title, s.detail or "" }) do
    for _, line in ipairs(V.wrap(text, 3)) do
      c:center(1, y, V.SEAT_W, line, i == 1 and C.gold or C.cream)
      y = y + 1
    end
  end
  if s.card then button(screen, "eject", 1, 23, V.SEAT_W, 2, "EJECT", C.reelB) end
end

return V
