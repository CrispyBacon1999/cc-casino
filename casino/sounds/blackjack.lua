-- Blackjack sounds. Each one plays when its card or message is on screen,
-- never earlier.
local Sounds = {}

local function S(prio, steps) return { group = "game", prio = prio, steps = steps } end

Sounds.card = S(1, { { 0, "hat", 16, 0.6 }, { 0.05, "snare", 20, 0.3 } })
Sounds.flip = S(2, { { 0, "hat", 10, 0.7 }, { 0.15, "hat", 20, 0.7 } })
Sounds.reveal = S(2, { { 0, "pling", 8, 0.6 }, { 0.15, "pling", 11, 0.6 } })
Sounds.turn = S(2, { { 0, "chime", 12, 0.7 }, { 0.15, "chime", 17, 0.7 } })
Sounds.insurance = S(2, { { 0, "chime", 10, 0.7 }, { 0.2, "chime", 10, 0.7 } })
Sounds.blackjack = S(3, { { 0, "bell", 10, 0.9 }, { 0.12, "bell", 14, 0.9 }, { 0.24, "bell", 17, 0.9 },
  { 0.36, "chime", 22, 0.9 } })
Sounds.bust = S(2, { { 0, "bass", 10, 0.7 }, { 0.15, "bass", 5, 0.7 } })
Sounds.shuffle = S(2, {})
for i = 0, 11 do Sounds.shuffle.steps[i + 1] = { i * 0.07, "hat", 8 + i, 0.4 } end

return Sounds
