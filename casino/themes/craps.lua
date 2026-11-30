-- "Neon Bubble": dark indigo, cyan and magenta neon, a glass dome, ivory dice.
local Pix = require("casino.lib.pix")

local Theme = {}

local C = { ivory = "0", cyan = "1", pink = "2", cyanDark = "3", indigo = "4", green = "5", deep = "6", purple = "7",
  pinkDark = "8", glass = "9", trim = "a", dim = "b", glow = "c", panel = "d", red = "e", black = "f" }
Theme.C = C

Theme.palette = {
  [C.ivory] = 0xF8F2E2, [C.cyan] = 0x35E0F2, [C.pink] = 0xFF4FC3, [C.cyanDark] = 0x17647D,
  [C.indigo] = 0x241C5E, [C.green] = 0x3DDC84, [C.deep] = 0x0D0A28, [C.purple] = 0x4A3796,
  [C.pinkDark] = 0x7A2263, [C.glass] = 0xBDF3FF,
  -- These two are only used for things that glow, so changing them never
  -- affects anything else. trim: neon edges. glow: the ON puck and winners.
  [C.trim] = 0x35E0F2, [C.glow] = 0xFFD84A,
  [C.dim] = 0x9A96C8, [C.panel] = 0x171238, [C.red] = 0xFF5468, [C.black] = 0x06041A,
}
Theme.rgb = Pix.rgb(Theme.palette)

Theme.chips = { C.ivory, C.red, C.green, C.purple, C.pink } -- smallest to largest

---------------------------------------------------------------- dice

-- pip positions, as fractions of half the die
local PIPS = {
  { { 0, 0 } },
  { { -1, -1 }, { 1, 1 } },
  { { -1, -1 }, { 0, 0 }, { 1, 1 } },
  { { -1, -1 }, { 1, -1 }, { -1, 1 }, { 1, 1 } },
  { { -1, -1 }, { 1, -1 }, { 0, 0 }, { -1, 1 }, { 1, 1 } },
  { { -1, -1 }, { 1, -1 }, { -1, 0 }, { 1, 0 }, { -1, 1 }, { 1, 1 } },
}

Theme.PIPS = PIPS

-- One die, centered on (cx, cy) and turned by `angle` radians. Each pixel is
-- turned back to find which part of the die it's on.
function Theme.die(buf, cx, cy, size, face, angle)
  local h = size / 2
  local corner = size * 0.2
  -- A landed die is lined up with the pixels, so its dots are all the same.
  local flat = (angle or 0) == 0
  if flat then cx, cy = math.floor(cx + 0.5), math.floor(cy + 0.5) end
  local cos, sin = math.cos(angle or 0), math.sin(angle or 0)
  local spread, pip = h * 0.46, math.max(0.75, size * 0.095)
  local edge = math.max(1, size * 0.07)
  local function inside(u, v)
    local x, y = math.abs(u) - (h - corner), math.abs(v) - (h - corner)
    if x <= 0 or y <= 0 then return math.abs(u) <= h and math.abs(v) <= h end
    return x * x + y * y <= corner * corner
  end
  buf:shade(cx, cy, h * 1.45, function(dx, dy)
    local u, v = dx * cos + dy * sin, dy * cos - dx * sin
    if not inside(u, v) then return nil end
    for _, p in ipairs(flat and {} or PIPS[face]) do
      local pu, pv = u - p[1] * spread, v - p[2] * spread
      if pu * pu + pv * pv <= pip * pip then return C.black end
    end
    -- the light is fixed, so the shaded edge stays at the bottom right
    local ox, oy = dx + edge, dy + edge
    if not inside(ox * cos + oy * sin, oy * cos - ox * sin) then return C.dim end
    return C.ivory
  end)
  if flat then
    local dot = math.max(2, math.floor(size * 0.17 + 0.5))
    local step = math.floor(spread + 0.5)
    for _, p in ipairs(PIPS[face]) do
      local x = cx + p[1] * step - math.floor(dot / 2)
      local y = cy + p[2] * step - math.floor(dot / 2)
      buf:rect(x, y, dot, dot, C.black)
    end
  end
end

---------------------------------------------------------------- dome

-- Everything but the dice, drawn once for each size. The dome is w x h
-- pixels; r is the glass radius, and the dice rest on its floor.
local domes = {}
function Theme.domeShape(w, h)
  local r = math.min(w / 2 - 3, h * 0.43)
  local cx, cy = w / 2, r + 2
  return { r = r, cx = cx, cy = cy, floor = cy + r * 0.56 }
end

local function dome(w, h)
  local key = w .. "x" .. h
  if domes[key] then return domes[key] end
  local b = Pix.buffer(w, h)
  local s = Theme.domeShape(w, h)
  local r, cx, cy = s.r, s.cx, s.cy
  local line = r > 30 and 1.6 or 1.1

  -- base: a wide stand with neon edges and a row of lights
  local top = math.floor(cy + r * 0.72)
  for y = top, h - 1 do
    local f = (y - top) / math.max(1, h - 1 - top)
    local half = r * (0.82 + 0.26 * f)
    b:rect(cx - half, y, half * 2, 1, f < 0.5 and C.purple or C.indigo)
    b:rect(cx - half, y, line + 0.5, 1, C.trim)
    b:rect(cx + half - line - 0.5, y, line + 0.5, 1, C.trim)
  end
  b:rect(cx - r * 1.08, h - math.ceil(line), r * 2.16, math.ceil(line), C.trim)

  -- inside the glass: lighter at the top, with a dotted blend between shades
  b:shade(cx, cy, r, function(dx, dy, d)
    if d > r - line then return C.trim end
    if r > 30 and d > r - line - 1.4 then return C.cyanDark end
    local shade = dy / r
    if shade < -0.45 then return C.indigo end
    if shade < -0.05 then
      return (math.floor(cx + dx) + math.floor(cy + dy)) % 2 == 0 and C.indigo or C.deep
    end
    return C.deep
  end)

  -- felt floor: a pink oval with a neon rim
  local fy, fx, fh = s.floor, r * 0.76, r * 0.2
  for py = math.floor(fy - fh), math.ceil(fy + fh) do
    for px = math.floor(cx - fx), math.ceil(cx + fx) do
      local ex, ey = (px + 0.5 - cx) / fx, (py + 0.5 - fy) / fh
      local e = ex * ex + ey * ey
      if e <= 1 then b:set(px, py, e > 0.82 and C.pink or C.pinkDark) end
    end
  end

  -- lights along the stand
  local lights = r > 30 and 9 or 7
  local ly = (cy + r + h - 2) / 2
  for i = 0, lights - 1 do
    local x = cx + (i / (lights - 1) - 0.5) * r * 1.6
    b:disc(x, ly, r > 30 and 1.5 or 0.9, i % 2 == 0 and C.pink or C.cyan)
  end
  domes[key] = b
  return b
end

-- Shine on the glass. It's drawn after the dice, so they look like they're
-- inside, but it stays near the edge where it can't hide their faces.
local function shine(b, s)
  local r = s.r
  b:shade(s.cx, s.cy, r * 0.9, function(dx, dy, d)
    if d < r * (r > 30 and 0.84 or 0.8) then return nil end
    local a = math.atan2(dy, dx)
    if a > -2.75 and a < -1.95 then return C.glass end
    if a > -1.85 and a < -1.75 then return C.glass end
    if a > 0.15 and a < 0.5 and d > r * 0.86 then return C.cyanDark end
    return nil
  end)
end

-- dice: two of { x, y, face, angle }. x is -1 to 1 across the dome, and y is
-- height above the floor (0 to 1).
function Theme.dome(w, h, dice)
  local b = Pix.buffer(w, h)
  for i, c in pairs(dome(w, h).p) do b.p[i] = c end
  local s = Theme.domeShape(w, h)
  local size = s.r * 0.56
  for _, d in ipairs(dice) do -- shadows shrink as the dice go up
    local sx, w2 = s.cx + d.x * s.r * 0.5, size * 0.52 * (1 - d.y * 0.5)
    local tall = math.max(1, math.floor(size * 0.13 * (1 - d.y * 0.4) + 0.5))
    for row = -tall, tall do -- a soft oval
      local half = w2 * math.sqrt(1 - (row / (tall + 0.5)) ^ 2)
      b:rect(sx - half, s.floor + size * 0.04 + row, half * 2, 1, C.black)
    end
  end
  for _, d in ipairs(dice) do
    Theme.die(b, s.cx + d.x * s.r * 0.5, s.floor - size * 0.42 - d.y * s.r * 0.95, size, d.face, d.angle)
  end
  shine(b, s)
  return b
end

---------------------------------------------------------------- motion

local LAND = 0.88 -- when both dice have stopped (part of the whole roll)
local SETTLE = 0.72 -- from here each die already shows its result
local BOUNCES = { 7, 6 }
local TURNS = { 3.5, -3 }
Theme.REST = 0.62

-- dice that have landed
function Theme.rest(a, b)
  return { { x = -Theme.REST, y = 0, face = a, angle = 0 }, { x = Theme.REST, y = 0, face = b, angle = 0 } }
end

-- Where the dice are t seconds into a roll. Their path is always the same;
-- only the faces shown near the end depend on the result.
function Theme.motion(t, seconds, a, b)
  local f = t / (seconds * LAND)
  if f >= 1 then return Theme.rest(a, b) end
  f = math.max(0, f)
  local left = 1 - f
  local out = {}
  for i, face in ipairs({ a, b }) do
    local side = i == 1 and -1 or 1
    local shown = face
    if f * LAND < SETTLE then shown = (math.floor(t * 9) * (i == 1 and 5 or 7) + i * 2) % 6 + 1 end
    out[i] = {
      x = side * Theme.REST + 0.3 * left * math.sin(f * math.pi * (3 + i)),
      y = 0.68 * left ^ 0.8 * math.abs(math.sin(BOUNCES[i] * math.pi * f)),
      face = shown,
      angle = TURNS[i] * 2 * math.pi * left ^ 1.6,
    }
  end
  return out
end

function Theme.landAt(seconds) return seconds * LAND end

-- when either die hits the floor, before the final landing
function Theme.hits(seconds)
  local out = {}
  for _, n in ipairs(BOUNCES) do
    for k = 1, n - 1 do out[#out + 1] = seconds * LAND * k / n end
  end
  table.sort(out)
  return out
end

return Theme
