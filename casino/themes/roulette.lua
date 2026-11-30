-- "Midnight Gold": green felt, dark wood, brass.
local Pix = require("casino.lib.pix")
local R = require("casino.games.roulette")

local Theme = {}

local C = { ivory = "0", gold = "1", bright = "2", line = "3", felt = "4", zero = "5", deep = "6", wood = "7",
  woodDark = "8", woodLight = "9", blue = "a", dim = "b", glow = "c", panel = "d", red = "e", black = "f" }
Theme.C = C

Theme.palette = {
  [C.ivory] = 0xF7F0DC, [C.gold] = 0xC9962F, [C.bright] = 0xFFDD7A, [C.line] = 0x2C8A5B,
  [C.felt] = 0x0E5237, [C.zero] = 0x1FA95A, [C.deep] = 0x083524, [C.wood] = 0x6A3A1F,
  [C.woodDark] = 0x351B10, [C.woodLight] = 0x9C6234, [C.blue] = 0x3F7FE0, [C.dim] = 0x9DB5A6,
  -- only winning areas use this color, so changing it makes just them glow
  [C.glow] = 0xFFC93C,
  [C.panel] = 0x10201A, [C.red] = 0xC5283A, [C.black] = 0x0B0D10,
}
Theme.rgb = Pix.rgb(Theme.palette)

Theme.chips = { C.ivory, C.red, C.zero, C.black, C.gold } -- smallest to largest
Theme.pocket = { red = C.red, black = C.black, green = C.zero }

local TAU = 2 * math.pi

-- Which part of the wheel each pixel is in. Worked out once for each size,
-- so a frame only has to look up pocket colors.
local maps = {}
local function map(r, n)
  local key = r .. "/" .. n
  if maps[key] then return maps[key] end
  local m = { fixed = Pix.buffer(2 * r, 2 * r), ring = {} }
  local scale = r / 54
  local rimIn, track, pockIn, bowlIn = r - 5 * scale, r - 13 * scale, r - 27 * scale, r - 36 * scale
  m.ballOut, m.ballIn, m.text = (rimIn + track) / 2, pockIn - 3.5 * scale, (track + pockIn) / 2
  m.fixed:shade(r, r, r, function(dx, dy, d)
    -- light comes from the top left
    local light = (-dx - dy) / (d + 0.01)
    if d > r - 1 then return nil end -- a margin, so the edge stays round
    if d > r - 2.2 then return C.gold end
    if d > rimIn then return light > 1.15 and C.woodLight or light < -1.2 and C.woodDark or C.wood end
    if scale > 0.7 and d > rimIn - 1.2 then -- too thin to show up on small wheels
      return C.gold
    end
    if d > track then return C.woodDark end
    if d > track - 1.2 then return C.gold end
    if d > pockIn and d <= pockIn + 1 then return C.gold end
    if d > bowlIn then -- number ring and ball pockets: colored each frame
      local a = math.atan2(dy, dx) / TAU
      m.ring[#m.ring + 1] = { math.floor(r + dy) * 2 * r + math.floor(r + dx), (a % 1) * n, d }
      return nil
    end
    if d > bowlIn - 1.2 then return C.gold end
    return light > 1 and C.woodLight or light < -1 and C.woodDark or C.wood
  end)
  m.pockIn = pockIn
  m.bowl = bowlIn
  maps[key] = m
  return m
end

-- Draw the wheel into a new buffer, 2r x 2r pixels.
--   turn: how far the wheel has turned (0-1)
--   ball: { angle = 0-1, out = 1 on the track to 0 in a pocket }, or nil
-- Returns the buffer and each number's label position, in pixels.
function Theme.wheel(r, double, turn, ball)
  local order = R.wheel(double)
  local n = #order
  local m = map(r, n)
  local b = Pix.buffer(2 * r, 2 * r)
  for i, c in pairs(m.fixed.p) do b.p[i] = c end

  local colors, shift = {}, turn * n
  for i = 0, n - 1 do colors[i] = Theme.pocket[R.color(order[i + 1])] end
  local edge = n / (TAU * m.pockIn) * 0.55 -- half a divider's width, in pockets
  for _, p in ipairs(m.ring) do
    local at = (p[2] - shift + 0.5) % n
    local f = at % 1
    local e = edge
    b.p[p[1]] = (f < e or f > 1 - e) and p[3] < m.pockIn and C.gold or colors[math.floor(at)]
  end

  -- brass turret with four arms
  local hub = m.bowl
  for arm = 0, 3 do
    local a = (arm / 4 + turn) * TAU
    local x, y = math.cos(a), math.sin(a)
    for w = -0.5, 0.5, 0.5 do
      b:line(r - y * w, r + x * w, r + x * hub * 0.72 - y * w, r + y * hub * 0.72 + x * w, C.gold)
    end
    b:disc(r + x * hub * 0.72, r + y * hub * 0.72, math.max(1.3, hub * 0.12), C.bright)
  end
  b:disc(r, r, hub * 0.36, C.gold)
  b:disc(r - hub * 0.07, r - hub * 0.07, hub * 0.22, C.bright)
  b:disc(r, r, hub * 0.1, C.woodDark)

  if ball then
    local d = m.ballIn + (m.ballOut - m.ballIn) * ball.out
    local a = ball.angle * TAU
    local x, y = r + math.cos(a) * d, r + math.sin(a) * d
    local size = math.max(1.4, 2.6 * r / 54)
    b:disc(x + 0.7, y + 0.9, size, C.woodDark)
    b:disc(x, y, size, C.ivory)
  end

  local labels = {}
  for i = 0, n - 1 do
    local a = (i + shift) / n * TAU
    labels[#labels + 1] = { n = order[i + 1], x = r + math.cos(a) * m.text, y = r + math.sin(a) * m.text }
  end
  return b, labels
end

-- the angle (0-1) of a number's pocket when the wheel has turned this far
function Theme.angleOf(number, double, turn)
  local order = R.wheel(double)
  for i, v in ipairs(order) do
    if v == number then return ((i - 1) / #order + turn) % 1 end
  end
end

---------------------------------------------------------------- motion

local DROP, LAND = 0.6, 0.82 -- when the ball leaves the track and when it lands
local LAPS, CURVE = 7, 1.8
local SPEED = 0.06 -- wheel turns per second

-- Where the wheel and ball are t seconds into a spin. The ball always ends in
-- the result's pocket; only where it starts depends on the result.
function Theme.motion(t, seconds, result, double, turn0)
  t = math.max(0, math.min(t, seconds))
  local land = seconds * LAND
  local turn = turn0 + SPEED * t
  if t >= land then
    return turn % 1, { angle = Theme.angleOf(result, double, turn), out = 0 }
  end
  local left = 1 - t / land
  local angle = Theme.angleOf(result, double, turn0 + SPEED * land) + LAPS * left ^ CURVE
  local out = 1
  local drop = seconds * DROP
  if t > drop then
    local v = (t - drop) / (land - drop)
    out = (1 - v) ^ 2 + math.abs(math.sin(v * 3 * math.pi)) * 0.25 * (1 - v)
  end
  return turn % 1, { angle = angle % 1, out = math.min(1, out) }
end

-- when the ball passes each half turn, then its three bounces
function Theme.clicks(seconds)
  local land = seconds * LAND
  local out = {}
  for half = LAPS * 2 - 1, 1, -1 do
    out[#out + 1] = land * (1 - (half / 2 / LAPS) ^ (1 / CURVE))
  end
  for i = 1, 2 do out[#out + 1] = seconds * (DROP + (LAND - DROP) * i / 3) end
  table.sort(out)
  return out
end
function Theme.landAt(seconds) return seconds * LAND end

return Theme
