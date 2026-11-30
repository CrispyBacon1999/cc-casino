-- "Velvet Lounge": burgundy velvet, dark wood, champagne gold, cream cards.
local Pix = require("casino.lib.pix")
local B = require("casino.games.blackjack")

local Theme = {}

local C = { cream = "0", gold = "1", bright = "2", light = "3", velvet = "4", green = "5", deep = "6", wood = "7",
  woodDark = "8", rose = "9", teal = "a", dim = "b", glow = "c", panel = "d", red = "e", black = "f" }
Theme.C = C

Theme.palette = {
  [C.cream] = 0xFCF5E3, [C.gold] = 0xC9A15A, [C.bright] = 0xF7E2AC, [C.light] = 0x8E2848,
  [C.velvet] = 0x64162F, [C.green] = 0x4CC38A, [C.deep] = 0x3A0B1C, [C.wood] = 0x4E2A1B,
  [C.woodDark] = 0x26130C, [C.rose] = 0xC9748C, [C.teal] = 0x1D5C70, [C.dim] = 0xC2A3AA,
  -- only winners and the active hand's frame use this, so it can glow alone
  [C.glow] = 0xFFD56A,
  [C.panel] = 0x1B090F, [C.red] = 0xD02840, [C.black] = 0x120A0C,
}
Theme.rgb = Pix.rgb(Theme.palette)
Theme.chips = { C.cream, C.red, C.green, C.black, C.gold } -- smallest to largest

---------------------------------------------------------------- cards

local SMALL = {
  heart = { ".##.##.", "#######", "#######", ".#####.", "..###..", "...#..." },
  diamond = { "...#...", "..###..", ".#####.", "#######", ".#####.", "..###..", "...#..." },
  club = { "..###..", "..###..", "#######", "#######", "##.#.##", "...#...", "..###.." },
  spade = { "...#...", "..###..", ".#####.", "#######", "#######", "...#...", "..###.." },
}
local LARGE = {
  heart = { "..###...###..", ".#####.#####.", "#############", "#############", "#############", ".###########.",
    "..#########..", "...#######...", "....#####....", ".....###.....", "......#......" },
  diamond = { "......#......", ".....###.....", "....#####....", "...#######...", "..#########..", ".###########.",
    "..#########..", "...#######...", "....#####....", ".....###.....", "......#......" },
  club = { ".....###.....", "....#####....", "....#####....", "..#########..", ".###########.", "#############",
    "#############", ".####.#.####.", "......#......", ".....###.....", "....#####...." },
  spade = { "......#......", ".....###.....", "....#####....", "..#########..", ".###########.", "#############",
    "#############", ".####.#.####.", "......#......", ".....###.....", "....#####...." },
}
-- the same suits in CC's font, for the smallest cards
Theme.GLYPH = { heart = "\3", diamond = "\4", club = "\5", spade = "\6" }

function Theme.suitColor(card)
  local s = B.suit(card)
  return (s == "heart" or s == "diamond") and C.red or C.black
end

-- Card sizes, in cells. Both look like real card shapes on a monitor.
Theme.BIG = { w = 8, h = 7 }
Theme.MEDIUM = { w = 6, h = 5 }

local function blank(size, color, edge)
  local w, h = size.w * 2, size.h * 3
  local b = Pix.buffer(w, h)
  b:rect(0, 0, w, h, color)
  if edge then -- an outline, so overlapping cards stay separate
    b:rect(0, 0, 1, h, edge)
  end
  for _, p in ipairs({ { 0, 0 }, { w - 1, 0 }, { 0, h - 1 }, { w - 1, h - 1 } }) do
    b.p[p[2] * w + p[1]] = nil -- rounded corners
  end
  return b
end

-- every card face and the back, for each size, drawn once when first needed
local cache = {}
local function face(card, size)
  local key = size.w .. ":" .. (card and B.suit(card) or "back")
  if cache[key] then return cache[key] end
  local b
  if card then
    b = blank(size, C.cream, C.dim)
    local art = (size == Theme.BIG and LARGE or SMALL)[B.suit(card)]
    local w, h = #art[1], #art
    -- medium cards keep their top row clear for the rank
    local y = size == Theme.BIG and math.floor((b.h - h) / 2) or 6
    b:art(math.floor((b.w - w + 1) / 2), y, art, { ["#"] = Theme.suitColor(card) })
  else
    b = blank(size, C.cream)
    for y = 1, b.h - 2 do
      for x = 1, b.w - 2 do
        local a, d = (x + y) % 6, (x - y) % 6
        b:set(x, y, (a == 0 or d == 0) and C.gold or C.teal)
      end
    end
  end
  cache[key] = b
  return b
end

-- Draw a card with its top-left at cell (x, y); nil draws the back. `part` is
-- how much is showing, from 0 to 1: a card gets narrower as it turns over.
function Theme.card(canvas, x, y, card, size, part)
  local b = face(card, size)
  if part and part < 1 then
    local w = math.max(2, math.floor(b.w * part / 2 + 0.5) * 2)
    local thin = Pix.buffer(w, b.h)
    for py = 0, b.h - 1 do
      for px = 0, w - 1 do
        thin.p[py * w + px] = b.p[py * b.w + math.floor((px + 0.5) * b.w / w)]
      end
    end
    thin:stamp(canvas, x + math.floor((size.w - w / 2) / 2), y, Theme.rgb)
    return
  end
  b:stamp(canvas, x, y, Theme.rgb)
  if card then
    local rank, color = B.label(card), Theme.suitColor(card)
    canvas:text(x + 1, y, rank, color, C.cream)
    if size == Theme.BIG then
      canvas:text(x + size.w - 1 - #rank, y + size.h - 1, rank, color, C.cream)
    end
  end
end

-- the smallest card: one row, 3 cells wide, with no art
function Theme.tinyCard(canvas, x, y, card)
  canvas:text(x, y, card and (B.label(card) .. Theme.GLYPH[B.suit(card)] .. " "):sub(1, 3) or "\127\127\127",
    card and Theme.suitColor(card) or C.gold, card and C.cream or C.teal)
end

---------------------------------------------------------------- table

-- The table: straight along the dealer's side and curved around the players,
-- with a wood rim and a gold line. w x h pixels, drawn once for each size.
local tables = {}
function Theme.felt(w, h)
  local key = w .. "x" .. h
  if tables[key] then return tables[key] end
  local b = Pix.buffer(w, h)
  local cx = w / 2
  local rx, ry = w * 0.56, h * 1.0
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local ex, ey = math.abs(x + 0.5 - cx) / rx, (y + 0.5) / ry
      local d = (ex ^ 6 + ey ^ 6) ^ (1 / 6) -- square enough to fit the outer seats, with a curved front
      local c
      if d > 0.985 then c = C.panel
      elseif d > 0.97 then c = C.gold
      elseif d > 0.925 then c = d > 0.95 and C.woodDark or C.wood
      elseif d > 0.91 then c = C.gold
      else
        -- velvet: a soft light from above, blended with dots
        local lx, ly = (x + 0.5 - cx) / (w * 0.42), (y + 0.5 - h * 0.28) / (h * 0.5)
        local l = lx * lx + ly * ly
        local dot = (x + y) % 2 == 0
        if l < 0.28 then c = C.light
        elseif l < 0.5 then c = dot and C.light or C.velvet
        elseif l < 1.25 then c = C.velvet
        elseif l < 1.6 then c = dot and C.velvet or C.deep
        else c = C.deep end
      end
      b.p[y * w + x] = c
    end
  end
  tables[key] = b
  return b
end

-- The betting circle on a seat, with a stack of chips that grows with the
-- bet. w x h pixels; chips is how many to show.
function Theme.circle(w, h, chips, color)
  local b = Pix.buffer(w, h)
  local cx, cy = w / 2, h * 0.62
  local rx, ry = w * 0.46, h * 0.34
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local ex, ey = (x + 0.5 - cx) / rx, (y + 0.5 - cy) / ry
      local d = ex * ex + ey * ey
      if d <= 1 then b:set(x, y, d > 0.84 and C.gold or C.light) end
    end
  end
  -- Each chip is one character row high (3 pixels) and lines up with the
  -- rows, so no cell needs more than two colors.
  local half = 10
  local left = math.floor(cx / 2) * 2 - half
  local bottom = math.floor(cy / 3) * 3 + 3
  for i = 1, chips do
    local y = bottom - i * 3
    b:rect(left, y, half * 2, 2, color)
    b:rect(left, y + 2, half * 2, 1, color == C.black and C.gold or C.black)
    for _, x in ipairs({ 2, 8, 16 }) do b:rect(left + x, y, 2, 2, color == C.cream and C.red or C.cream) end
  end
  return b
end

return Theme
