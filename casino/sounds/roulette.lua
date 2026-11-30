-- Roulette's own sounds. The spin sounds the same whatever the result is.
local Theme = require("casino.themes.roulette")

local Sounds = {}

Sounds.land = { group = "game", prio = 2, steps = { { 0, "snare", 10, 0.7 }, { 0.05, "xylophone", 4, 0.6 } } }

-- clicks for a whole spin, timed to match the ball on screen
function Sounds.spin(seconds)
  local steps = {}
  for _, t in ipairs(Theme.clicks(seconds)) do steps[#steps + 1] = { t, "hat", 20, 0.5 } end
  return { group = "game", prio = 1, steps = steps }
end

return Sounds
