-- Speed test: four slot machines spinning nonstop on one computer.
--   slots_bench [seconds]
-- Cards and the bank are stand-ins, and the bank takes 0.3 s to answer.
-- Monitors: slot1 to slot4 (1x2). Run at normal speed.
package.path = "/?.lua;" .. package.path
local seconds = tonumber((...)) or 40
fs.delete("/casino_data"); fs.makeDir("/casino_data")
local Runtime = require("casino.table.runtime")
local Rng = require("casino.lib.rng")
local Conf = require("casino.lib.conf")
local Sched = require("casino.lib.sched")

local call, hasType = peripheral.call, peripheral.hasType
peripheral.hasType = function(n, t)
  if tostring(n):find("^fake%d") then return t == "drive" end
  return hasType(n, t)
end
peripheral.call = function(n, m, ...)
  local i = tostring(n):match("^fake(%d)")
  if not i then return call(n, m, ...) end
  if m == "getDiskID" then return 100 + tonumber(i) end
  if m == "isDiskPresent" then return true end
end

-- stand-in bank; it keeps its own record of who should have what
local bal, done, queued, house = {}, {}, {}, 0
local client = { box = { done = done } }
function client:online() return true end
function client:call(b) sleep(0.3); return { ok = true, bal = bal[b.acct] or 1e6 } end
function client:status(tag)
  if done[tag] then return "done", done[tag] end
  if queued[tag] then return "queued" end
end
function client:submit(tag, op)
  if self:status(tag) then return end
  queued[tag] = true
  Sched.spawn("bank", function()
    sleep(0.3)
    local change = op.op == "wager" and -op.amount or op.credit
    bal[op.acct] = (bal[op.acct] or 1e6) + change
    house = house - change
    done[tag], queued[tag] = { ok = true, bal = bal[op.acct] }, nil
  end)
end
function client:wait(tag, timeout)
  local stop = timeout and os.clock() + timeout
  while not done[tag] do
    if stop and os.clock() >= stop then return nil end
    sleep(0.05)
  end
  return done[tag]
end
function client:ack(tag) done[tag] = nil end

local ctx = { cfg = Conf.load(), client = client, rng = Rng.open("/casino_data/rng.dat", "bench") }
local tables, spins, frames = {}, 0, {}
for i, id in ipairs({ "cherry", "sevens", "thunder", "plains" }) do
  local t = Runtime.newTable({ id = i, name = "S" .. i, game = "slots", machine = id,
    seats = { { monitor = "slot" .. i, drive = "fake" .. i } } }, ctx)
  t:newSettings({ open = true, min = 1, max = 500, volume = 1, muted = false, reduced = false })
  assert(t.seats[1].screen:ready(), "slot" .. i .. " isn't ready")
  tables[i] = t
  local frame = t.anim.frame
  t.anim.frame = function(self, fn)
    local t0 = os.epoch("utc")
    frame(self, fn)
    frames[#frames + 1] = os.epoch("utc") - t0
  end
  local begin = t.money.begin
  t.money.begin = function(...) spins = spins + 1; return begin(...) end
  t:spawn()
end
Sched.spawn("players", function()
  local stop = os.clock() + seconds
  while os.clock() < stop do
    for _, t in ipairs(tables) do
      local s = t.seats[1]
      for _, b in ipairs(s.screen.buttons) do
        if b.id == "spin" and not b.off or b.id == "box" .. (t.play.pick and #t.play.pick.opened + 1 or 0) then
          os.queueEvent("monitor_touch", s.monitor, b.x + s.screen.ox, b.y + s.screen.oy)
        end
      end
    end
    sleep(0.25)
  end
  Sched.stop()
end)
Sched.run()

table.sort(frames)
local sum = 0
for _, v in ipairs(frames) do sum = sum + v end
print(("%d spins, %d frames"):format(spins, #frames))
print(("drawing: %.1f ms average, %d ms for 95%%, %d ms worst"):format(sum / #frames,
  frames[math.ceil(#frames * 0.95)], frames[#frames]))
for _, t in ipairs(tables) do print(t.play:status() .. ": limit " .. t.anim.cap .. " fps, skipped " .. t.anim.skipped) end
local total = house
for _, v in pairs(bal) do total = total + v - 1e6 end
print("money adds up: " .. tostring(total == 0))
