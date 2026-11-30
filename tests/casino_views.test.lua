-- Touch areas, animation, sound and frame pacing. Needs no monitors.
package.path = "/?.lua;/?/init.lua;" .. package.path
local V = require("casino.views.roulette")
local R = require("casino.games.roulette")
local Theme = require("casino.themes.roulette")
local W = require("casino.table.widgets")
local Anim = require("casino.table.anim")
local Sound = require("casino.table.sound")
local Pix = require("casino.lib.pix")
local RS = require("casino.sounds.roulette")
local T = ccunit

T.test("every bet on both layouts has its own touch area, and its chip is inside it", function()
  for _, double in ipairs({ false, true }) do
    local zones, used = V.zones(double), {}
    for id in pairs(R.bets(double)) do
      local z = zones[id]
      T.truthy(z, "no area for " .. id)
      for y = z.y, z.y + z.h - 1 do
        for x = z.x, z.x + z.w - 1 do
          T.eq(used[y * 100 + x], nil, id .. " overlaps " .. tostring(used[y * 100 + x]))
          used[y * 100 + x] = id
          T.eq(V.betAt(x, y, double), id)
          T.truthy(x >= 1 and x <= V.SEAT_W and y >= 4 and y <= 16, id)
        end
      end
      T.eq(V.betAt(z.cx, z.cy, double), id, "chip of " .. id)
      T.eq(V.betAt(z.cx + z.cw - 1, z.cy, double), id, "chip of " .. id)
    end
    for id in pairs(zones) do T.truthy(R.bets(double)[id], "area for unknown bet " .. id) end
  end
end)

T.test("split, street, corner and six-line areas touch exactly the numbers they cover", function()
  local zones = V.zones(false)
  for id, b in pairs(R.bets(false)) do
    if id:find("^n%d") and b.size > 1 and not b.covers[0] and b.size ~= 3 and b.size ~= 6 then
      local z, near = zones[id], {}
      for dy = -1, z.h do
        for dx = -1, z.w do
          local at = V.betAt(z.x + dx, z.y + dy, false)
          if at and R.bets(false)[at].size == 1 then near[at] = true end
        end
      end
      for n in pairs(b.covers) do T.truthy(near["n" .. n], id .. " isn't next to " .. n) end
    end
  end
  T.eq(V.betAt(20, 12, false):sub(1, 1), "n")
  T.eq(V.betAt(52, 5, false), nil)
end)

T.test("the ball always lands in the result's pocket, moves smoothly and stays there", function()
  for _, double in ipairs({ false, true }) do
    for n = 0, double and 37 or 36 do
      local turn, ball = Theme.motion(7, 7, n, double, 0.3)
      T.near(ball.angle, Theme.angleOf(n, double, turn), 1e-9)
      T.eq(ball.out, 0)
    end
  end
  local land = Theme.landAt(7)
  local _, a = Theme.motion(land - 0.001, 7, 17, false, 0)
  local _, b = Theme.motion(land + 0.001, 7, 17, false, 0)
  T.near(a.angle, b.angle, 0.01); T.near(a.out, b.out, 0.02)
  local _, late = Theme.motion(99, 7, 17, false, 0) -- a late frame shows the end
  local _, done = Theme.motion(7, 7, 17, false, 0)
  T.eq(late, done)
end)

T.test("spin clicks slow down, match the spin, and don't depend on the result", function()
  local c = Theme.clicks(7)
  T.truthy(#c > 10)
  for i = 2, #c do T.truthy(c[i] >= c[i - 1]) end
  T.truthy(c[#c] < Theme.landAt(7))
  T.truthy(c[2] - c[1] < c[12] - c[11], "early clicks are closer together")
  T.eq(RS.spin(7), RS.spin(7))
end)

T.test("text scale: as large as fits, and settled after one change", function()
  -- 3x2 and 4x3 blocks are the smallest sizes; bigger ones use bigger text
  T.eq(W.bestScale(0.5, 57, 24, 57, 24), 0.5)
  T.eq(W.bestScale(1, 29, 12, 57, 24), 0.5)
  T.eq(W.bestScale(0.5, 79, 38, 79, 38), 0.5)
  T.eq(W.bestScale(0.5, 164, 81, 79, 38), 1)
  T.eq(W.bestScale(1, 82, 40, 79, 38), 1)
  T.eq(W.bestScale(0.5, 121, 52, 57, 24), 1)
end)

T.test("only changes are sent, and the monitor always matches the canvas", function()
  local w, h = 57, 24
  local win = window.create(term.current(), 1, 1, w, h, false)
  local c = Pix.canvas(w, h)
  math.randomseed(3)
  for _ = 1, 60 do
    for _ = 1, math.random(0, 5) do
      c:fill(math.random(-3, w), math.random(-3, h), math.random(1, 9), math.random(1, 4),
        ("%x"):format(math.random(0, 15)), string.char(math.random(33, 126)), ("%x"):format(math.random(0, 15)))
    end
    c:flush(win)
    T.eq(c:flush(win), 0)
    for y = 1, h do
      local t, f, b = win.getLine(y)
      T.eq(t, table.concat(c.ch[y])); T.eq(f, table.concat(c.fg[y])); T.eq(b, table.concat(c.bg[y]))
    end
  end
end)

T.test("wheel frames never leave anything behind", function()
  local function state(i)
    local turn, ball = Theme.motion(i * 0.35, 7, 17, false, 0.1)
    return { double = false, turn = turn, ball = ball }
  end
  local function blank()
    local c = Pix.canvas(V.DISPLAY_W, V.DISPLAY_H)
    c:fill(1, 1, c.w, c.h, Theme.C.deep)
    return { canvas = c }
  end
  local many = blank()
  local seat = { canvas = Pix.canvas(V.SEAT_W, V.SEAT_H) }
  for i = 0, 20 do
    V.displayWheel(many, state(i))
    V.miniWheel(state(i)); V.seatWheel(seat)
  end
  local once = blank()
  V.displayWheel(once, state(20))
  for y = 1, V.DISPLAY_H do
    for _, k in ipairs({ "ch", "fg", "bg" }) do
      T.eq(table.concat(many.canvas[k][y]), table.concat(once.canvas[k][y]), k .. " row " .. y)
    end
  end
  local seat2 = { canvas = Pix.canvas(V.SEAT_W, V.SEAT_H) }
  V.miniWheel(state(3)); V.miniWheel(state(20)); V.seatWheel(seat2)
  for y = 1, V.SEAT_H do T.eq(table.concat(seat.canvas.bg[y]), table.concat(seat2.canvas.bg[y])) end
end)

T.test("slow drawing: 10 fps, then 5, then none, and it recovers", function()
  local a = Anim.new()
  local function frames(n, ms) for _ = 1, n do a:frame(function() end, ms) end end
  frames(20, 8); T.eq(a.cap, 10)
  frames(20, 70); T.eq(a.cap, 5)
  frames(20, 150); T.eq(a.cap, 0)
  a:newRound(); T.eq(a.cap, 5)
  frames(20, 8); a:newRound(); T.eq(a.cap, 10)
  a:missed(0.5, 10); T.eq(a.skipped, 4)
  frames(1000, 1)
  T.eq(#a.samples, 200)
end)

-- fake speaker: records calls
local realCall = peripheral.call
local function withSpeaker(reply, fn)
  local calls = {}
  peripheral.call = function(name, method, ...)
    if name ~= "spk" then return realCall(name, method, ...) end
    calls[#calls + 1] = { method, ... }
    return reply(method, #calls)
  end
  local ok, err = pcall(fn, calls)
  peripheral.call = realCall
  if not ok then error(err, 0) end
end
local function yes() return true end

T.test("sound: at most 8 notes or one playSound each tick, important ones first", function()
  withSpeaker(yes, function(calls)
    local s = Sound.new({ name = "spk" })
    local notes = {}
    for i = 1, 12 do notes[i] = { 0, "hat", i, 1 } end
    s:add({ group = "game", prio = 1, steps = notes })
    s:add({ group = "game", prio = 3, steps = { { 0, "bell", 5, 1 } } })
    local now = os.clock()
    s:tick(now)
    T.eq(#calls, 8); T.eq(calls[1][2], "bell")
    s:tick(now + 0.05)
    T.eq(#calls, 13)
    s:add({ group = "game", prio = 3, steps = { { 0, sound = "a:b" }, { 0, sound = "a:c" } } })
    s:add({ group = "game", prio = 1, steps = { { 0, "hat", 1, 1 } } })
    s:tick(os.clock())
    T.eq(#calls, 14); T.eq(calls[14][1], "playSound")
  end)
end)

T.test("sound: late clicks are dropped, a busy speaker is retried, errors are harmless", function()
  withSpeaker(function(_, n) return n > 1 end, function(calls)
    local s = Sound.new({ name = "spk" })
    s:add({ group = "game", prio = 1, steps = { { 0, "hat", 1, 1 } } })
    s:tick(os.clock() + 1)
    T.eq(#calls, 0); T.eq(#s.queue, 0)
    s:play("win")
    s:tick(os.clock()); T.eq(#calls, 1) -- refused: still queued
    s:tick(os.clock() + 0.05); T.eq(#calls, 2)
  end)
  withSpeaker(function() error("detached", 0) end, function()
    local s = Sound.new({ name = "spk" })
    s:play("bigwin")
    s:tick(os.clock() + 0.1)
  end)
  Sound.new({}):play("win") -- no speaker at all
end)

T.test("sound: mute, volume, config groups and a full queue", function()
  withSpeaker(yes, function(calls)
    local s = Sound.new({ name = "spk", groups = { buttons = false } })
    s:play("chip"); T.eq(#s.queue, 0)
    s.muted = true; s:play("win"); T.eq(#s.queue, 0)
    s.muted, s.volume = false, 3
    s:add({ group = "game", prio = 1, steps = { { 0, "hat", 1, 2 } } })
    s:tick(os.clock())
    T.eq(calls[1][3], 3) -- never above the speaker's limit
    for _ = 1, 100 do s:play("hurry") end
    T.eq(#s.queue, Sound.MAX_QUEUE)
    s:play("win")
    local important = 0
    for _, e in ipairs(s.queue) do if e.prio == 3 then important = important + 1 end end
    T.eq(important, 4); T.eq(#s.queue, Sound.MAX_QUEUE)
  end)
end)

T.test("every sound uses a real instrument and valid ranges", function()
  local ok = {}
  for _, n in ipairs({ "harp", "basedrum", "snare", "hat", "bass", "flute", "bell", "guitar", "chime",
    "xylophone", "iron_xylophone", "cow_bell", "didgeridoo", "bit", "banjo", "pling" }) do ok[n] = true end
  local all = { RS.land, RS.spin(7) }
  for _, d in pairs(Sound.COMMON) do all[#all + 1] = d end
  for _, d in ipairs(all) do
    for _, st in ipairs(d.steps) do
      if st.sound then T.truthy(st.sound:find("^minecraft:"))
      else T.truthy(ok[st[2]] and st[3] >= 0 and st[3] <= 24 and st[3] % 1 == 0, tostring(st[2])) end
    end
  end
end)

T.test("amounts: exact when they fit, never rounded up", function()
  for n, want in pairs({ [0] = "0", [950] = "950", [1000] = "1k", [2500] = "2.5k", [999999] = "999.9k",
    [1000000] = "1m", [2506109] = "2.5m", [1000000000] = "1b" }) do T.eq(W.short(n), want) end
  T.eq(W.fit(2500, 5), "2,500"); T.eq(W.fit(2506109, 9), "2,506,109"); T.eq(W.fit(25000, 5), "25k")
end)

T.test("results: only a real profit counts as a win", function()
  T.eq(V.outcome(100, 101), "YOU WIN"); T.eq(V.outcome(100, 100), "EVEN")
  T.eq(V.outcome(100, 99), "SOME BACK"); T.eq(V.outcome(100, 0), "NO WIN")
end)
