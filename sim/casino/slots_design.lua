-- Slot machine screens with sample data:  slots_design
-- Monitors, each 1x2 blocks: idle, spin, win, free, stampede, pick, pays, card
package.path = "/?.lua;" .. package.path
local W = require("casino.table.widgets")
local Theme = require("casino.themes.slots")
local V = require("casino.views.slots")
local S = require("casino.games.slots")

local function screen(name, m)
  return W.screen(name, { palette = Theme.palette(m), minW = V.SEAT_W, minH = V.SEAT_H, border = Theme.C.panel })
end

-- a spin that stopped at these places, with its real wins
local function spun(m, stops, mult)
  local step = { kind = "spin", mode = "base", mult = mult or 1, stops = stops, grid = {} }
  for reel, stop in ipairs(stops) do step.grid[reel] = S.window(m.strips[reel], stop, m.rows) end
  return step
end
local function state(m, step, o)
  local s = { m = m, level = 1, balance = 12450, step = step, plan = Theme.plan(m, step), t = 99, hint = "GOOD LUCK" }
  for k, v in pairs(o or {}) do s[k] = v end
  return s
end
local function glow(m, step)
  local cells, coins = {}, 0
  for _, w in ipairs(S.wins(m, step.final or step.grid)) do
    coins = coins + w.pay * step.mult
    for _, c in ipairs(w.cells) do cells[c] = true end
  end
  return cells, coins
end

local cherry, sevens, thunder, plains = S.load("cherry"), S.load("sevens"), S.load("thunder"), S.load("plains")

local function show(name, m, draw, s)
  local scr = screen(name, m)
  assert(scr:ready(), name .. " isn't ready")
  draw(scr, s)
  scr:flush()
end

local step = spun(cherry, { 10, 11, 11 })
show("idle", cherry, V.seat, state(cherry, step, { level = 5, hint = "TOUCH SPIN" }))

-- the first spin that wins with a wild, so the sample is a real one
for i = 0, 25 ^ 3 - 1 do
  step = spun(sevens, { i % 25 + 1, math.floor(i / 25) % 25 + 1, math.floor(i / 625) + 1 })
  local cells, coins = glow(sevens, step)
  if coins >= 100 and table.concat(step.grid):find("W") then
    show("win", sevens, V.seat, state(sevens, step, { level = 2, glow = cells, win = coins }))
    break
  end
end

step = spun(thunder, { 3, 4, 7, 20, 11 })
show("spin", thunder, V.seat, state(thunder, step, { t = 1.2, busy = "GOOD LUCK" }))

step = spun(thunder, { 5, 12, 20, 14, 2 }, 2)
step.final = { step.grid[1], "W" .. step.grid[2]:sub(2), step.grid[3]:sub(1, 1) .. "W" .. step.grid[3]:sub(3), step.grid[4], step.grid[5] }
step.changed, step.effect = { 4, 8 }, "bolt"
local cells, coins = glow(thunder, step)
show("free", thunder, V.seat, state(thunder, step, { glow = cells, win = 180 + coins, free = true, status = "5 LEFT PAYS x2",
  busy = "FREE SPINS" }))

step = { kind = "respin", mode = "respin", mult = 1, grid = { "BBB", "BBQ", "KBB", "FOB", "JQR" }, wins = {},
  held = { 1, 2, 3, 4, 5, 8, 9 } }
show("stampede", plains, V.seat, state(plains, step, { t = 1.5, free = true, status = "STAMPEDE!", win = 65,
  busy = "RESPINNING" }))

show("pick", plains, V.pick, state(plains, step, { level = 5, opened = { 5, 3 },
  pick = { count = 3, prizes = { { coins = 80 }, { coins = 250 }, { coins = 20 }, { coins = 30 }, { coins = 50 },
    { coins = 20 }, { coins = 60 }, { coins = 120 }, { coins = 30 } } } }))
show("pays", plains, V.pays, state(plains, step, { page = 1 }))
show("card", thunder, V.message, state(thunder, spun(thunder, { 8, 12, 14, 9, 21 }),
  { title = "Insert your card", detail = "Get one at the ATM" }))
