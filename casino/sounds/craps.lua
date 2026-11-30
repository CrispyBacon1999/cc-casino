-- Craps sounds. The rattle is the same whatever the dice show. Sounds for the
-- result only play once the result is on screen.
local Theme = require("casino.themes.craps")

local Sounds = {}

local function S(prio, steps) return { group = "game", prio = prio, steps = steps } end

Sounds.land = S(2, { { 0, "basedrum", 14, 0.6 }, { 0.05, "xylophone", 2, 0.6 }, { 0.15, "xylophone", 4, 0.5 } })

-- what the roll meant for the table (see C.event); other rolls have no sound
Sounds.point = S(2, { { 0, "pling", 10, 0.7 }, { 0.2, "pling", 15, 0.7 } })
Sounds.natural = S(2, { { 0, "pling", 12, 0.7 }, { 0.12, "pling", 16, 0.7 }, { 0.24, "pling", 19, 0.7 } })
Sounds.made = S(2, { { 0, "pling", 10, 0.8 }, { 0.12, "pling", 14, 0.8 }, { 0.24, "pling", 17, 0.8 }, { 0.36, "pling", 22, 0.8 } })
Sounds.craps = S(2, { { 0, "bass", 10, 0.7 }, { 0.2, "bass", 6, 0.7 } })
Sounds.sevenout = S(2, { { 0, "bass", 12, 0.9 }, { 0.2, "bass", 8, 0.9 }, { 0.4, "bass", 3, 0.9 } })

-- dice rattling for a whole roll, timed to match the bounces on screen
function Sounds.rattle(seconds)
  local steps = {}
  for i, t in ipairs(Theme.hits(seconds)) do
    steps[i] = { t, i % 2 == 0 and "hat" or "xylophone", i % 2 == 0 and 12 or 20, 0.45 }
  end
  return S(1, steps)
end

-- the same sound, starting later
function Sounds.delay(def, seconds)
  local steps = {}
  for i, st in ipairs(def.steps) do
    local c = {}
    for k, v in pairs(st) do c[k] = v end
    c[1] = st[1] + seconds
    steps[i] = c
  end
  return { group = def.group, prio = def.prio, steps = steps }
end

return Sounds
