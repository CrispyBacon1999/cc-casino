-- Drawing and timing shared by every slot machine. Each machine's colors and
-- symbol art are in its own file. It only plays back steps that are already
-- worked out and saved (casino/games/slots.lua).
local Pix = require("casino.lib.pix")

local Theme = {}

-- What each palette color is for. Symbol art can use any of them. Machines
-- usually change spare1 to spare6, and can change the others too.
local C = { cream = "0", gold = "1", red = "2", reelA = "3", reelB = "4", green = "5", dim = "6", panel = "7",
  spare1 = "8", spare2 = "9", spare3 = "a", spare4 = "b", spare5 = "c", spare6 = "d",
  glow = "e", black = "f" } -- only winning cells use glow, so it can pulse alone
Theme.C = C

local BASE = { ["0"] = 0xFFF6E0, ["1"] = 0xF2B632, ["2"] = 0xE0303E, ["3"] = 0x2A2140, ["4"] = 0x352A50,
  ["5"] = 0x2FB65D, ["6"] = 0xA79BC2, ["7"] = 0x150F24, ["8"] = 0x4FA8F0, ["9"] = 0xF08A2E, ["a"] = 0x8E5BD6,
  ["b"] = 0x8A5A34, ["c"] = 0x9AD24E, ["d"] = 0xC9CFD8, ["e"] = 0x8A2A8F, ["f"] = 0x08060E }

function Theme.palette(m)
  local out = {}
  for k, v in pairs(BASE) do out[k] = m.palette and m.palette[k] or v end
  return out
end

-- The reels always fill 15 x 12 cells. Returns one symbol's size in cells.
function Theme.tileSize(m) return math.floor(15 / m.reels), math.floor(12 / m.rows) end

---------------------------------------------------------------- timing

Theme.SPEED = 7.3 -- symbols a second; uneven, so it doesn't look still at 10 fps
Theme.TEASE = 1.1 -- how much longer a reel takes in the last case below
local FIRST, EACH, TEASE = 0.7, 0.35, Theme.TEASE

-- When each reel stops, in seconds from the start of a step:
--   { stops = { one time per reel }, tease = { reel = true }, length }
-- If a machine has tease = { symbol, need } and only one more of that symbol
-- is needed, the reels still spinning take longer. That only depends on reels
-- that have already stopped, so it never shows what's coming.
function Theme.plan(m, step)
  local plan = { stops = {}, tease = {}, length = 0 }
  if step.kind ~= "spin" and step.kind ~= "respin" then return plan end
  local held = {}
  for _, cell in ipairs(step.held or {}) do held[cell] = true end
  local at, seen = FIRST, 0
  for reel = 1, m.reels do
    local moves = false
    for row = 1, m.rows do moves = moves or not held[(reel - 1) * m.rows + row] end
    if moves then
      if step.kind == "spin" and m.tease and seen == m.tease.need - 1 then
        at, plan.tease[reel] = at + TEASE, true
      end
      plan.stops[reel], plan.length = at, at
      at = at + EACH
    else
      plan.stops[reel] = 0
    end
    if m.tease then
      local _, n = step.grid[reel]:gsub(m.tease.symbol:gsub("%W", "%%%0"), "")
      seen = seen + n
    end
  end
  return plan
end

---------------------------------------------------------------- symbols

-- 5 x 9 card letters. The shared block letters are too alike at this size.
local LETTERS = {
  A = { "..#..", ".###.", "##.##", "##.##", "#####", "#####", "##.##", "##.##", "##.##" },
  K = { "##.##", "##.##", "####.", "###..", "###..", "####.", "##.##", "##.##", "##.##" },
  Q = { ".###.", "##.##", "##.##", "##.##", "##.##", "##.##", "#####", ".###.", "...##" },
  J = { "...##", "...##", "...##", "...##", "...##", "...##", "##.##", "#####", ".###." },
}
Theme.LETTERS = LETTERS

-- the same letters, 4 wide, for the outer reels
local NARROW = {
  A = { ".##.", "####", "#..#", "#..#", "####", "####", "#..#", "#..#", "#..#" },
  K = { "##.#", "##.#", "###.", "##..", "##..", "###.", "##.#", "##.#", "##.#" },
  Q = { ".##.", "#..#", "#..#", "#..#", "#..#", "#..#", "####", ".##.", "..##" },
  J = { "..##", "..##", "..##", "..##", "..##", "..##", "#.##", "####", ".##." },
}

local cache = setmetatable({}, { __mode = "k" }) -- machine -> drawn symbols

-- One symbol on a solid background. Art is rows of palette colors, where "."
-- shows the background. `letter` draws A, K, Q or J instead, in `color`.
--
-- A block character's bottom-right pixel is always its background color, and
-- the monitor stretches the background of its edge cells into its border. So
-- symbols must never touch the screen's first two pixels or its last one, or
-- they smear into the border. side ("left" or "right") draws a symbol for that
-- side of the screen, 2 pixels narrower than its space: from `narrow` art, or
-- the middle of `art` if there isn't any.
function Theme.tile(m, key, bg, side)
  local tw, th = Theme.tileSize(m)
  cache[m] = cache[m] or {}
  local id = key .. bg .. (side or "")
  if cache[m][id] then return cache[m][id] end
  local b = Pix.buffer(tw * 2, th * 3)
  b:rect(0, 0, b.w, b.h, bg)
  local def = m.symbols[key] -- nil if a saved round is from an older version of this machine
  local rows, map
  if def and def.art then
    rows, map = side and def.narrow or def.art, {}
    for i = 0, 15 do map[("%x"):format(i)] = ("%x"):format(i) end
  elseif def and def.letter then
    rows, map = (side and NARROW or LETTERS)[def.letter], { ["#"] = def.color or C.cream }
  end
  if rows then
    local x = math.ceil((b.w - #rows[1]) / 2)
    if side then
      local w, cut = b.w - 2, {}
      local skip = math.max(0, math.floor((#rows[1] - w) / 2))
      for i, row in ipairs(rows) do cut[i] = row:sub(skip + 1, skip + w) end
      rows, x = cut, side == "left" and 2 or 1
    end
    b:art(x, math.floor((b.h - #rows) / 2), rows, map)
  end
  cache[m][id] = b
  return b
end

-- which side of the screen a reel is on, or nil if it's in the middle
function Theme.side(m, reel)
  return reel == 1 and "left" or reel == m.reels and "right" or nil
end

local function paste(to, tile, x, y)
  for py = math.max(0, -y), math.min(tile.h, to.h - y) - 1 do
    for px = 0, tile.w - 1 do to.p[(y + py) * to.w + x + px] = tile.p[py * tile.w + px] end
  end
end

-- Draw the reels at `t` seconds into a step. glow: cell -> true, for cells to
-- light up. before: show the reels as they landed, before a bonus changes them.
-- Nothing here uses randomness, so any frame can be drawn again.
function Theme.reels(m, step, plan, t, glow, before)
  local tw, th = Theme.tileSize(m)
  local w, h = tw * 2, th * 3
  local buf = Pix.buffer(30, 36)
  local strips = step.strips and m.otherStrips and m.otherStrips[step.strips] or m.strips
  local done = t >= plan.length
  local held = {}
  for _, cell in ipairs(step.held or {}) do held[cell] = true end
  for reel = 1, m.reels do
    local x, bg = (reel - 1) * w, reel % 2 == 1 and C.reelA or C.reelB
    local strip, left, side = strips[reel], plan.stops[reel] - t, Theme.side(m, reel)
    if left > 0 and step.kind == "spin" then
      -- the strip slides down until it reaches its stop
      local at = step.stops[reel] + left * Theme.SPEED
      local first = math.floor(at)
      local shift = math.floor((at - first) * h)
      for row = 0, m.rows do
        local i = (first + row - 1) % #strip + 1
        paste(buf, Theme.tile(m, strip:sub(i, i), bg, side), x, row * h - shift)
      end
    else
      local grid = done and not before and step.final or step.grid
      for row = 1, m.rows do
        local cell = (reel - 1) * m.rows + row
        local key, back = grid[reel]:sub(row, row), bg
        if left > 0 and not held[cell] then -- respins flip through the strip one symbol at a time
          local i = (math.floor(left * Theme.SPEED) + cell * 7) % #strip + 1
          key = strip:sub(i, i)
        elseif held[cell] or done and glow and glow[cell] then
          back = C.glow
        end
        paste(buf, Theme.tile(m, key, back, side), x, (row - 1) * h)
      end
    end
  end
  return buf
end

return Theme
