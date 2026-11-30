-- A touch screen: an advanced monitor with a canvas and buttons. It copes with
-- being unplugged, reconnected or resized.
local Pix = require("casino.lib.pix")

local Screen = {}
Screen.__index = Screen

-- o: palette, minW, minH, scale (default 0.5)
function Screen.new(name, o)
  local self = setmetatable({ name = name, o = o, buttons = {}, rgb = Pix.rgb(o.palette) }, Screen)
  self:attach()
  return self
end

-- (Re)connect. Returns true if the layout must be drawn again.
function Screen:attach()
  self.mon, self.canvas = nil, nil
  local ok = pcall(function()
    local m = peripheral.wrap(self.name)
    if not m or not m.setTextScale or not m.isColor() then return end
    m.setTextScale(self.o.scale or 0.5)
    Pix.applyPalette(m, self.o.palette)
    local w, h = m.getSize()
    self.w, self.h = w, h
    self.small = w < self.o.minW or h < self.o.minH
    self.canvas = Pix.canvas(w, h)
    self.mon = m
    if self.small then
      m.setBackgroundColor(colors.black)
      m.setTextColor(colors.white)
      m.clear()
      for i, s in ipairs({ "Screen too small", ("Needs %dx%d"):format(self.o.minW, self.o.minH), ("This is %dx%d"):format(w, h) }) do
        m.setCursorPos(1, i)
        m.write(s)
      end
    end
  end)
  return ok and self:ready()
end

function Screen:ready() return self.mon ~= nil and not self.small end

-- call for every event; returns true if this screen must be redrawn in full
function Screen:event(ev, name)
  if name ~= self.name then return false end
  if ev == "monitor_resize" or ev == "peripheral" then return self:attach() end
  if ev == "peripheral_detach" then self.mon, self.canvas = nil, nil end
  return false
end

function Screen:clear(bg)
  self.buttons = {}
  self.canvas:fill(1, 1, self.w, self.h, bg)
end

-- b: id, x, y, w, h, label, bg, fg, off (shown, but says why when touched), sub (second line)
function Screen:button(b)
  local c = self.canvas
  c:fill(b.x, b.y, b.w, b.h, b.bg)
  local mid = b.y + math.floor((b.h - 1) / 2)
  if b.sub and b.h > 1 then
    if b.h == 2 then mid = b.y end
    c:center(b.x, mid + 1, b.w, b.sub, b.fg, b.bg)
  end
  c:center(b.x, mid, b.w, b.label, b.fg, b.bg)
  self.buttons[#self.buttons + 1] = b
end

-- the button at a touched cell; later buttons are on top
function Screen:hit(x, y)
  for i = #self.buttons, 1, -1 do
    local b = self.buttons[i]
    if x >= b.x and x < b.x + b.w and y >= b.y and y < b.y + b.h then return b end
  end
end

function Screen:flush()
  if not self:ready() then return 0 end
  local ok, n = pcall(self.canvas.flush, self.canvas, self.mon)
  if ok then return n end
  self.mon, self.canvas = nil, nil -- unplugged mid-draw; the "peripheral" event brings it back
  return 0
end

return Screen
