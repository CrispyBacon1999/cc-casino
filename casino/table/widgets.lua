-- Parts every table shares: block lettering, chips, buttons and money text.
local Pix = require("casino.lib.pix")
local Screen = require("casino.lib.ui")

local W = {}

-- 3x5 block font: five rows per letter, each digit is a row of 3 bits
local FONT = { A = "25755", B = "65656", C = "34443", D = "65556", E = "74647", F = "74644", G = "34553",
  H = "55755", I = "72227", J = "11152", K = "55655", L = "44447", O = "25552",
  P = "65644", Q = "25563", R = "65655", S = "34216", T = "72222", U = "55557", V = "55552", X = "55255", Y = "55222", Z = "71247", ["0"] = "75557", ["1"] = "26227", ["2"] = "71747", ["3"] = "71717",
  ["4"] = "55711", ["5"] = "74717", ["6"] = "74757", ["7"] = "71111", ["8"] = "75757", ["9"] = "75717",
  ["+"] = "02720", ["-"] = "00700", ["!"] = "22202" }

-- M, N and W can't be read at 3 wide: { width, five rows of bits }
local WIDE = { M = { 5, 17, 27, 21, 17, 17 }, N = { 4, 9, 13, 11, 9, 9 }, W = { 5, 17, 17, 21, 27, 17 } }

local function glyph(ch)
  if WIDE[ch] then return WIDE[ch] end
  local g = { 3 }
  for row = 1, 5 do g[row + 1] = FONT[ch] and tonumber(FONT[ch]:sub(row, row)) or 0 end
  return g
end

function W.bigWidth(s, k)
  local w = -1
  for i = 1, #s do w = w + glyph(s:sub(i, i))[1] + 1 end
  return w * (k or 1)
end

-- draw s into a pixel buffer, each font dot k x k pixels
function W.big(buf, x, y, s, color, k)
  k = k or 1
  for i = 1, #s do
    local g = glyph(s:sub(i, i))
    for row = 0, 4 do
      for col = 0, g[1] - 1 do
        if math.floor(g[row + 2] / 2 ^ (g[1] - 1 - col)) % 2 == 1 then
          buf:rect(x + col * k, y + row * k, k, k, color)
        end
      end
    end
    x = x + (g[1] + 1) * k
  end
end

-- block lettering straight onto a canvas, centered in w cells; returns rows used
function W.title(canvas, x, y, w, s, color, k)
  k = k or 1
  local pw = W.bigWidth(s, k)
  local buf = Pix.buffer(pw + pw % 2, math.ceil(5 * k / 3) * 3)
  W.big(buf, 0, 0, s, color, k)
  buf:stamp(canvas, x + math.floor((w - buf.w / 2) / 2), y)
  return buf.h / 3
end

function W.money(n)
  local s, k = ("%d"):format(n), nil
  repeat s, k = s:gsub("^(%-?%d+)(%d%d%d)", "%1,%2") until k == 0
  return s
end

-- short amount: 950, 1k, 2.5k, 1b. Rounded down to one decimal place.
function W.short(n)
  for _, u in ipairs({ { 1e12, "t" }, { 1e9, "b" }, { 1e6, "m" }, { 1e3, "k" } }) do
    if n >= u[1] then
      local tenths = math.floor(n / (u[1] / 10))
      local whole, part = math.floor(tenths / 10), tenths % 10
      return whole .. (part > 0 and "." .. part or "") .. u[2]
    end
  end
  return ("%d"):format(n)
end

-- the exact amount if it fits in w characters, otherwise the short one
function W.fit(n, w)
  local t = W.money(n)
  return #t <= w and t or W.short(n)
end

---------------------------------------------------------------- fitted screens

-- A screen with a fixed design size, shown as large as the monitor allows and
-- centered. Bigger monitors use bigger text, so they don't need more drawing.
local Fitted = setmetatable({}, { __index = Screen })
Fitted.__index = Fitted

-- o: palette, minW, minH (the design size), border (digit around the design)
function W.screen(name, o)
  local self = setmetatable({ name = name, o = o, buttons = {}, rgb = Pix.rgb(o.palette) }, Fitted)
  self:attach()
  return self
end

-- largest text scale that fits; worked out from the size in blocks, because
-- trying scales one by one would queue a resize event for each
function W.bestScale(scale, w, h, minW, minH)
  local bw = math.floor((w * 6 * scale + 20) / 64 + 0.5)
  local bh = math.floor((h * 9 * scale + 20) / 64 + 0.5)
  for s = 5, 1, -0.5 do
    if math.floor((64 * bw - 20) / (6 * s) + 0.5) >= minW and math.floor((64 * bh - 20) / (9 * s) + 0.5) >= minH then
      return s
    end
  end
  return 0.5
end

function Fitted:attach()
  pcall(function()
    local m = peripheral.wrap(self.name)
    local w, h = m.getSize()
    self.o.scale = W.bestScale(m.getTextScale(), w, h, self.o.minW, self.o.minH)
  end)
  self.lastColor = {} -- attaching resets the palette
  local ok = Screen.attach(self)
  self.real = self.mon
  if not ok then return false end
  local m = self.mon
  self.ox = math.floor((self.w - self.o.minW) / 2)
  self.oy = math.floor((self.h - self.o.minH) / 2)
  self.w, self.h = self.o.minW, self.o.minH
  self.canvas = Pix.canvas(self.w, self.h)
  local ox, oy = self.ox, self.oy
  self.mon = { setCursorPos = function(x, y) m.setCursorPos(x + ox, y + oy) end, blit = m.blit }
  return pcall(function()
    m.setBackgroundColor(2 ^ tonumber(self.o.border, 16))
    m.clear()
  end)
end

-- monitor position -> design position
function Fitted:point(x, y) return x - (self.ox or 0), y - (self.oy or 0) end

-- change one palette color: a cheap way to make something glow
function Fitted:color(digit, rgb)
  if not self:ready() or self.lastColor[digit] == rgb then return end
  self.lastColor[digit] = rgb
  pcall(self.real.setPaletteColor, 2 ^ tonumber(digit, 16), rgb)
end

return W
