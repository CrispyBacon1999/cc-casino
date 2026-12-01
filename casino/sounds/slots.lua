-- Slot machine sounds. Machines can replace any of these, or add sounds for
-- their own bonuses, with `sounds` in their file: a name and a list of steps
-- (casino/table/sound.lua explains steps). Nothing about a result plays until
-- it's on screen. Win sounds come from the table's own sounds.
local Theme = require("casino.themes.slots")

local Sounds = {}

local NORMAL = {
  tick = { { 0, "hat", 16, 0.25 } },
  stop = { { 0, "basedrum", 10, 0.7 }, { 0, "xylophone", 4, 0.4 } },
  tease = { { 0, "pling", 6, 0.5 }, { 0.2, "pling", 8, 0.5 }, { 0.4, "pling", 10, 0.5 }, { 0.6, "pling", 12, 0.6 },
    { 0.8, "pling", 14, 0.6 } },
  strike = { { 0, "snare", 4, 0.9 }, { 0.1, "bell", 20, 0.7 } },
  lock = { { 0, "cow_bell", 10, 0.6 } },
  free = { { 0, "chime", 8, 0.9 }, { 0.15, "chime", 12, 0.9 }, { 0.3, "chime", 15, 0.9 }, { 0.45, "bell", 20, 1 } },
  again = { { 0, "chime", 12, 0.8 }, { 0.15, "chime", 17, 0.8 } },
  bonus = { { 0, "bell", 10, 0.9 }, { 0.15, "bell", 14, 0.9 }, { 0.3, "bell", 17, 0.9 }, { 0.45, "chime", 22, 1 } },
  open = { { 0, "harp", 12, 0.8 }, { 0.1, "bell", 19, 0.7 } },
}
local IMPORTANT = { free = true, again = true, bonus = true }

-- every sound for one machine
function Sounds.forMachine(m)
  local out = {}
  for _, set in ipairs({ NORMAL, m.sounds or {} }) do
    for name, steps in pairs(set) do
      out[name] = { group = "game", prio = name == "tick" and 1 or (IMPORTANT[name] or not NORMAL[name]) and 3 or 2, steps = steps }
    end
  end
  return out
end

-- The reels for one step, to play with sound:add(): a tick for each symbol
-- that goes past, then each reel stopping exactly when it does on screen.
-- Returns a list, so important parts can't be skipped with the ticks.
function Sounds.reels(lib, plan)
  local function copyTo(steps, def, at)
    for _, s in ipairs(def.steps) do
      local c = {}
      for k, v in pairs(s) do c[k] = v end
      c[1] = at + s[1]
      steps[#steps + 1] = c
    end
  end
  local ticks, stops = {}, {}
  local t = 0
  while t < plan.length - 0.1 and #ticks < 40 do
    copyTo(ticks, lib.tick, t)
    t = t + 1 / Theme.SPEED
  end
  for reel, at in ipairs(plan.stops) do
    if at > 0 then
      copyTo(stops, lib.stop, at)
      if plan.tease[reel] then copyTo(stops, lib.tease, at - Theme.TEASE) end
    end
  end
  return { { group = "game", prio = 1, steps = ticks }, { group = "game", prio = 2, steps = stops } }
end

-- The sound for the end of a round: "bigwin", "win", or nothing. A win that's
-- smaller than the bet isn't celebrated, because the player still lost credits.
function Sounds.win(bet, paid)
  if paid >= bet * 10 then return "bigwin" end
  if paid > bet then return "win" end
end

return Sounds
