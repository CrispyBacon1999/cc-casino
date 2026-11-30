-- Keeps animation affordable. It times drawing and lowers the frame rate if
-- drawing gets slow: 10 fps, then 5, then no big animations at all. Positions
-- always come from the clock, so skipped frames never make a round longer.
local Anim = {}
Anim.__index = Anim

Anim.SLOW, Anim.STOP, Anim.GOOD = 50, 100, 30 -- average ms per frame

function Anim.new()
  return setmetatable({ cap = 10, avg = 0, frames = 0, total = 0, worst = 0, skipped = 0, samples = {} }, Anim)
end

-- time one frame's drawing; ms can be passed in by tests
function Anim:frame(fn, ms)
  local t0 = os.epoch("utc")
  fn()
  ms = ms or os.epoch("utc") - t0
  self.avg = self.frames == 0 and ms or self.avg * 0.8 + ms * 0.2
  self.frames, self.total, self.worst = self.frames + 1, self.total + ms, math.max(self.worst, ms)
  self.samples[self.frames % 200 + 1] = ms -- only the latest 200 are kept
  if self.avg > Anim.STOP then self.cap = 0
  elseif self.avg > Anim.SLOW then self.cap = math.min(self.cap, 5) end
end

-- at the start of a round: try full speed again if drawing has recovered
function Anim:newRound()
  if self.cap == 0 then
    self.cap, self.avg = 5, 0 -- nothing was drawn to measure, so try half speed
  elseif self.avg < Anim.GOOD then
    self.cap = 10
  end
end

-- frames missed between two frame times
function Anim:missed(gap, fps)
  local n = math.floor(gap * fps + 0.5) - 1
  if n > 0 then self.skipped = self.skipped + n end
end

function Anim:stats()
  local s = {}
  for _, v in pairs(self.samples) do s[#s + 1] = v end
  table.sort(s)
  return { frames = self.frames, avg = self.frames > 0 and self.total / self.frames or 0,
    p95 = s[math.max(1, math.ceil(#s * 0.95))] or 0, worst = self.worst, skipped = self.skipped, cap = self.cap }
end

return Anim
