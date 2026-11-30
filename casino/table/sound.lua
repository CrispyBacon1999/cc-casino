-- Speaker playback for one table. Each speaker has its own task and a short
-- queue, so a missing, busy or failing speaker never holds up the game.
local Sound = {}
Sound.__index = Sound

Sound.MAX_QUEUE = 96

-- A sound is { group, prio, steps }. A step is { time, instrument, pitch, volume }
-- for a note, or { time, sound = id, pitch = speed, volume = v }.
-- prio: 1 = may be skipped when late, 2 = normal, 3 = important.
local function S(group, prio, steps) return { group = group, prio = prio, steps = steps } end

Sound.COMMON = {
  card_in = S("buttons", 2, { { 0, "bell", 12, 0.5 }, { 0.1, "bell", 17, 0.5 } }),
  card_out = S("buttons", 2, { { 0, "bell", 17, 0.5 }, { 0.1, "bell", 12, 0.5 } }),
  -- one sound for every chip, so nobody can hear how much was bet
  chip = S("buttons", 1, { { 0, "hat", 18, 0.6 }, { 0.05, "xylophone", 20, 0.3 } }),
  undo = S("buttons", 1, { { 0, "hat", 8, 0.5 } }),
  refused = S("buttons", 2, { { 0, "bass", 6, 0.6 }, { 0.15, "bass", 3, 0.6 } }),
  confirmed = S("game", 2, { { 0, "pling", 12, 0.5 }, { 0.1, "pling", 16, 0.5 } }),
  hurry = S("timer", 1, { { 0, "hat", 14, 0.8 } }),
  closed = S("timer", 2, { { 0, "bell", 15, 0.8 }, { 0.2, "bell", 8, 0.8 } }),
  win = S("results", 3, { { 0, "bell", 8, 0.8 }, { 0.15, "bell", 12, 0.8 }, { 0.3, "bell", 15, 0.8 }, { 0.45, "bell", 20, 0.9 } }),
  bigwin = S("results", 3, { { 0, "bell", 6, 1 }, { 0.1, "bell", 10, 1 }, { 0.2, "bell", 13, 1 }, { 0.3, "bell", 18, 1 },
    { 0.45, "chime", 13, 1 }, { 0.6, "chime", 18, 1 }, { 0.75, "chime", 22, 1 },
    { 1.0, sound = "minecraft:ui.toast.challenge_complete", volume = 0.7 } }),
}

-- o: name (speaker peripheral, or nil), groups (config: group -> false = off),
-- sounds (the game's own sounds)
function Sound.new(o)
  local self = setmetatable({ name = o.name, groups = o.groups or {}, queue = {}, volume = 1, muted = false, lib = {} }, Sound)
  for k, v in pairs(Sound.COMMON) do self.lib[k] = v end
  for k, v in pairs(o.sounds or {}) do self.lib[k] = v end
  return self
end

function Sound:add(def)
  if not self.name or self.muted or self.volume <= 0 or self.groups[def.group] == false then return end
  local now = os.clock()
  local q = self.queue
  for _, step in ipairs(def.steps) do
    if #q >= Sound.MAX_QUEUE then -- full: replace something less important, or skip this
      local worst
      for i, e in ipairs(q) do
        if e.prio < def.prio and (not worst or e.prio < q[worst].prio) then worst = i end
      end
      if not worst then break end
      table.remove(q, worst)
    end
    q[#q + 1] = { at = now + step[1], step = step, prio = def.prio }
  end
  if not self.poked then
    self.poked = true
    os.queueEvent("casino_sound")
  end
end

function Sound:play(id)
  local def = self.lib[id]
  if def then self:add(def) end
end

-- drop everything still waiting (after a delay, old sounds would be wrong)
function Sound:clear() self.queue = {} end

-- Play what's due. The limits per game tick are 8 notes, or one playSound.
function Sound:tick(now)
  local due, keep = {}, {}
  for _, e in ipairs(self.queue) do
    local late = now - e.at
    if late < -0.001 then keep[#keep + 1] = e
    elseif late <= (e.prio == 3 and 1.5 or e.prio == 2 and 0.5 or 0.15) then due[#due + 1] = e end
  end
  self.queue = keep
  if #due == 0 or self.muted or self.volume <= 0 then return end
  table.sort(due, function(a, b)
    if a.prio ~= b.prio then return a.prio > b.prio end
    return a.at < b.at
  end)
  local notes = 0
  local useSound = due[1].step.sound ~= nil
  for i, e in ipairs(due) do
    local s, again = e.step, true
    local vol = math.max(0, math.min(3, self.volume * ((s.sound and s.volume or s[4]) or 1)))
    if s.sound then
      if useSound and i == 1 then
        local ok, played = pcall(peripheral.call, self.name, "playSound", s.sound, vol, s.pitch or 1)
        again = ok and played == false
      end
    elseif not useSound and notes < 8 then
      local ok, played = pcall(peripheral.call, self.name, "playNote", s[2], vol, s[3])
      notes = notes + 1
      again = ok and played == false
    end
    if again then keep[#keep + 1] = e end -- try next tick; dropped once it's too late
  end
end

function Sound:run()
  while true do
    self.poked = false
    self:tick(os.clock())
    local nextAt
    for _, e in ipairs(self.queue) do nextAt = math.min(nextAt or e.at, e.at) end
    if nextAt then
      local timer = os.startTimer(math.max(0.05, nextAt - os.clock()))
      while true do
        local ev, id = os.pullEvent()
        if ev == "casino_sound" or ev == "timer" and id == timer then break end
      end
      os.cancelTimer(timer)
    else
      os.pullEvent("casino_sound")
    end
  end
end

return Sound
