-- Off-screen drawing for monitors. A canvas holds character cells, and flush()
-- sends only what changed. Pixel buffers draw in 2x3 block pixels, then get
-- stamped onto a canvas. Colors are blit digits: "0" to "f".
local Pix = {}

local floor, min, max = math.floor, math.min, math.max

---------------------------------------------------------------- canvas

local Canvas = {}
Canvas.__index = Canvas

function Pix.canvas(w, h)
  local self = setmetatable({ w = w, h = h, ch = {}, fg = {}, bg = {}, dirty = {}, sent = {} }, Canvas)
  for y = 1, h do
    local c, f, b = {}, {}, {}
    for x = 1, w do c[x], f[x], b[x] = " ", "0", "f" end
    self.ch[y], self.fg[y], self.bg[y], self.dirty[y] = c, f, b, true
  end
  return self
end

function Canvas:fill(x, y, w, h, bg, ch, fg)
  ch, fg = ch or " ", fg or "0"
  local x2 = min(self.w, x + w - 1)
  for cy = max(1, y), min(self.h, y + h - 1) do
    local c, f, b = self.ch[cy], self.fg[cy], self.bg[cy]
    for cx = max(1, x), x2 do c[cx], f[cx], b[cx] = ch, fg, bg end
    self.dirty[cy] = true
  end
end

-- leave bg out to keep the background that's already there
function Canvas:text(x, y, s, fg, bg)
  if y < 1 or y > self.h then return end
  local c, f, b = self.ch[y], self.fg[y], self.bg[y]
  for i = 1, #s do
    local cx = x + i - 1
    if cx >= 1 and cx <= self.w then
      c[cx], f[cx] = s:sub(i, i), fg
      if bg then b[cx] = bg end
    end
  end
  self.dirty[y] = true
end

function Canvas:center(x, y, w, s, fg, bg)
  if #s > w then s = s:sub(1, w) end
  self:text(x + floor((w - #s) / 2), y, s, fg, bg)
end

-- copy cells from another canvas (such as a background that's drawn once)
function Canvas:copy(src, sx, sy, w, h, dx, dy)
  for i = 0, h - 1 do
    local y, from = dy + i, sy + i
    if y >= 1 and y <= self.h and from >= 1 and from <= src.h then
      local c, f, b = self.ch[y], self.fg[y], self.bg[y]
      local sc, sf, sb = src.ch[from], src.fg[from], src.bg[from]
      for j = 0, w - 1 do
        local x, fx = dx + j, sx + j
        if x >= 1 and x <= self.w and fx >= 1 and fx <= src.w then c[x], f[x], b[x] = sc[fx], sf[fx], sb[fx] end
      end
      self.dirty[y] = true
    end
  end
end

-- Send changes to a terminal or monitor; returns how many cells were sent.
-- A run of unchanged cells shorter than GAP is sent too: it's cheaper than
-- another cursor move.
local GAP = 6
function Canvas:flush(t)
  local cells = 0
  for y = 1, self.h do
    if self.dirty[y] then
      local c, f, b = self.ch[y], self.fg[y], self.bg[y]
      local s = self.sent[y]
      if not s then
        t.setCursorPos(1, y)
        t.blit(table.concat(c), table.concat(f), table.concat(b))
        s = { {}, {}, {} }
        for x = 1, self.w do s[1][x], s[2][x], s[3][x] = c[x], f[x], b[x] end
        self.sent[y] = s
        cells = cells + self.w
      else
        local sc, sf, sb = s[1], s[2], s[3]
        local from, last
        for x = 1, self.w + 1 do
          if x <= self.w and (c[x] ~= sc[x] or f[x] ~= sf[x] or b[x] ~= sb[x]) then
            from = from or x
            last = x
            sc[x], sf[x], sb[x] = c[x], f[x], b[x]
          elseif from and (x > self.w or x - last >= GAP) then
            t.setCursorPos(from, y)
            t.blit(table.concat(c, "", from, last), table.concat(f, "", from, last), table.concat(b, "", from, last))
            cells = cells + last - from + 1
            from = nil
          end
        end
      end
      self.dirty[y] = false
    end
  end
  return cells
end

-- resend everything next time (after a resize or reconnect)
function Canvas:invalidate()
  self.sent = {}
  for y = 1, self.h do self.dirty[y] = true end
end

---------------------------------------------------------------- pixels

-- Pixel buffer, w x h block pixels (use multiples of 2 and 3). A nil pixel is
-- see-through. Pixel coordinates start at 0.
local Buf = {}
Buf.__index = Buf

function Pix.buffer(w, h)
  return setmetatable({ w = w, h = h, p = {} }, Buf)
end

function Buf:set(x, y, c)
  x, y = floor(x), floor(y)
  if x >= 0 and y >= 0 and x < self.w and y < self.h then self.p[y * self.w + x] = c end
end
function Buf:get(x, y) return self.p[y * self.w + x] end

function Buf:rect(x, y, w, h, c)
  for py = max(0, floor(y)), min(self.h, floor(y + h)) - 1 do
    for px = max(0, floor(x)), min(self.w, floor(x + w)) - 1 do self.p[py * self.w + px] = c end
  end
end

-- fn(dx, dy, distance) returns a color, or nil to leave that pixel alone
function Buf:shade(cx, cy, r, fn)
  for py = max(0, floor(cy - r)), min(self.h - 1, floor(cy + r) + 1) do
    for px = max(0, floor(cx - r)), min(self.w - 1, floor(cx + r) + 1) do
      local dx, dy = px + 0.5 - cx, py + 0.5 - cy
      local d = math.sqrt(dx * dx + dy * dy)
      if d <= r then
        local c = fn(dx, dy, d)
        if c then self.p[py * self.w + px] = c end
      end
    end
  end
end

function Buf:disc(cx, cy, r, c) self:shade(cx, cy, r, function() return c end) end
function Buf:ring(cx, cy, r1, r2, c)
  self:shade(cx, cy, r2, function(_, _, d) return d >= r1 and c or nil end)
end

function Buf:line(x1, y1, x2, y2, c)
  local n = max(math.abs(x2 - x1), math.abs(y2 - y1), 1)
  for i = 0, n do self:set(x1 + (x2 - x1) * i / n + 0.5, y1 + (y2 - y1) * i / n + 0.5, c) end
end

-- draw rows of text as pixels: each character is looked up in `map`
function Buf:art(x, y, rows, map)
  for j, row in ipairs(rows) do
    for i = 1, #row do
      local c = map[row:sub(i, i)]
      if c then self:set(x + i - 1, y + j - 1, c) end
    end
  end
end

-- A cell can show only two colors. Keep the two most common, and give each
-- other pixel whichever of them is closer (using `rgb` if given).
local function closer(c, a, b, rgb)
  if not rgb then return a end
  local function dist(u, v)
    local d = 0
    for i = 1, 3 do d = d + (rgb[u][i] - rgb[v][i]) ^ 2 end
    return d
  end
  return dist(c, a) <= dist(c, b) and a or b
end

-- Stamp onto a canvas with the top-left at cell (cx, cy). See-through pixels
-- use the background color already there; fully see-through cells are skipped.
function Buf:stamp(canvas, cx, cy, rgb)
  local p, w = self.p, self.w
  local px = {}
  for row = 0, floor(self.h / 3) - 1 do
    local y = cy + row
    if y >= 1 and y <= canvas.h then
      local C, F, B = canvas.ch[y], canvas.fg[y], canvas.bg[y]
      for col = 0, floor(w / 2) - 1 do
        local x = cx + col
        if x >= 1 and x <= canvas.w then
          local base = row * 3 * w + col * 2
          px[1], px[2] = p[base], p[base + 1]
          px[3], px[4] = p[base + w], p[base + w + 1]
          px[5], px[6] = p[base + 2 * w], p[base + 2 * w + 1]
          if px[1] or px[2] or px[3] or px[4] or px[5] or px[6] then
            local under = B[x]
            local a, b, mixed = nil, nil, false
            for i = 1, 6 do
              local v = px[i] or under
              px[i] = v
              if a == nil or v == a then a = v
              elseif b == nil or v == b then b = v
              else mixed = true end
            end
            if mixed then
              local n = {}
              for i = 1, 6 do n[px[i]] = (n[px[i]] or 0) + 1 end
              a, b = nil, nil
              for i = 1, 6 do -- pixel order breaks ties, so frames don't flicker
                local v = px[i]
                if v ~= a and v ~= b then
                  if not a or n[v] > n[a] then a, b = v, a
                  elseif not b or n[v] > n[b] then b = v end
                end
              end
              for i = 1, 6 do
                if px[i] ~= a and px[i] ~= b then px[i] = closer(px[i], a, b, rgb) end
              end
            end
            if not b then
              C[x], F[x], B[x] = " ", a, a
            else
              -- the last pixel is always the background in these characters
              local back = px[6]
              local fore = back == a and b or a
              local code = 128
              if px[1] == fore then code = code + 1 end
              if px[2] == fore then code = code + 2 end
              if px[3] == fore then code = code + 4 end
              if px[4] == fore then code = code + 8 end
              if px[5] == fore then code = code + 16 end
              C[x], F[x], B[x] = string.char(code), fore, back
            end
          end
        end
      end
      canvas.dirty[y] = true
    end
  end
end

---------------------------------------------------------------- palette

-- colors: digit -> 0xRRGGBB. Returns digit -> {r, g, b} (0-255) for stamp().
function Pix.rgb(palette)
  local out = {}
  for k, v in pairs(palette) do
    out[k] = { floor(v / 65536) % 256, floor(v / 256) % 256, v % 256 }
  end
  return out
end

function Pix.applyPalette(t, palette)
  for k, v in pairs(palette) do t.setPaletteColor(2 ^ tonumber(k, 16), v) end
end

return Pix
