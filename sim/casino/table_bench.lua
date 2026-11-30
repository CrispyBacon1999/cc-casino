-- Speed test: the real table code with 5 seats, a display and a speaker.
--   table_bench <rounds> [normal | slow | nodisplay | update] [roulette | craps | blackjack]
-- Every seat bets in every round. Cards and the bank are stand-ins, and the
-- bank takes 0.3 s to answer. "slow" makes each frame take 130 ms longer.
-- "update" keeps checking, unpacking and saving a whole build the entire time,
-- far more than a real update. It needs /bundle: make_update_worlds.py puts
-- one at sim/casino/out/update/roulette/www/build-102.
-- Monitors: seat1-seat5 (3x2) and display (4x3). Run at normal speed for
-- timings; a higher timeScale is fine for checking many rounds.
package.path = "/?.lua;" .. package.path
local rounds, mode, game = ...
game = game or "roulette"
local craps, blackjack = game == "craps", game == "blackjack"
local slow, noDisplay = mode == "slow", mode == "nodisplay"
rounds = tonumber(rounds) or 3

fs.delete("/casino_data"); fs.makeDir("/casino_data")
local Runtime = require("casino.table.runtime")
local V = require("casino.views." .. game)
local Rng = require("casino.lib.rng")
local Conf = require("casino.lib.conf")
local Sched = require("casino.lib.sched")

-- stand-in card drives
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

-- stand-in bank
local bal, stake = {}, {}
local client = { box = { done = {}, queue = {} } }
function client:online() return true end
function client:call(b)
  sleep(0.3)
  return b.op == "balance" and { ok = true, bal = bal[b.acct] or 1e6 } or { ok = true }
end
local pending = {}
function client:status(tag)
  if self.box.done[tag] then return "done", self.box.done[tag] end
  if pending[tag] then return "queued" end
end
function client:submit(tag, op)
  if not self:status(tag) then pending[tag] = { op, os.clock() + 0.3 }; os.queueEvent("bench_bank") end
end
function client:wait(tag, timeout)
  local stop = timeout and os.clock() + timeout
  while not self.box.done[tag] do
    if stop and os.clock() >= stop then return nil end
    sleep(0.05)
  end
  return self.box.done[tag]
end
function client:ack(tag) self.box.done[tag] = nil end
local function bank()
  while true do
    while next(pending) do
      for tag, p in pairs(pending) do
        if os.clock() >= p[2] then
          local op, a = p[1], p[1].acct
          bal[a] = bal[a] or 1e6
          if op.op == "wager" then
            bal[a] = bal[a] - op.amount
            stake[a] = (stake[a] or 0) + op.amount
          else
            bal[a] = bal[a] + op.credit
            stake[a] = op.stakeAfter > 0 and op.stakeAfter or nil
          end
          client.box.done[tag] = { final = true, ok = true, bal = bal[a] }
          pending[tag] = nil
          os.queueEvent("casino_done", tag)
        end
      end
      sleep(0.05)
    end
    os.pullEvent("bench_bank")
  end
end

local seats = {}
for i = 1, 5 do seats[i] = { monitor = "seat" .. i, drive = "fake" .. i } end
local cfg = Conf.load()
cfg.showTimings = true
local t = Runtime.newTable({ id = 1, name = "Bench", game = game, seats = seats, display = not noDisplay and "display" or nil, speaker = "speaker" },
  { cfg = cfg, client = client, rng = Rng.open("/casino_data/rng.dat", "bench") })
t:newSettings({ open = true, min = 1, max = 500, volume = 1, muted = false, reduced = false })

local now = function() return os.epoch("utc") end
local results = { sent = 0, handled = 0, lat = {}, frames = {}, step = 0 }

-- time each seat's touch from being queued until its screen is sent
local waiting = {}
local touch = t.play.touch
t.play.touch = function(self, seat, x, y)
  results.handled = results.handled + 1
  return touch(self, seat, x, y)
end
for i, seat in ipairs(t.seats) do
  local flush = seat.screen.flush
  seat.screen.flush = function(self)
    local n = flush(self)
    if waiting[i] and waiting[i].handled < results.handled and n > 0 then
      results.lat[#results.lat + 1] = now() - waiting[i].at
      waiting[i] = nil
    end
    return n
  end
end
local draw = t.play.draw
t.play.draw = function(self, due)
  draw(self, due)
  if slow then
    local stop = now() + 130
    while now() < stop do end
  end
end
local frame = t.anim.frame
t.anim.frame = function(self, fn, ms)
  local t0 = now()
  frame(self, fn, ms)
  results.frames[#results.frames + 1] = now() - t0
end

local function tap(i, x, y)
  local s = t.seats[i].screen
  results.sent = results.sent + 1
  waiting[i] = { at = now(), handled = results.handled }
  os.queueEvent("monitor_touch", "seat" .. i, x + s.ox, y + s.oy)
end

-- CC can't report memory use, so count every value the table and bank link
-- still hold. A leak would make this keep growing.
local function held()
  local seen, n = {}, 0
  local function walk(v)
    if type(v) ~= "table" or seen[v] then return end
    seen[v] = true
    for k, x in pairs(v) do
      n = n + 1
      walk(k)
      walk(x)
    end
  end
  walk(t)
  walk(client)
  walk(pending)
  return n
end

-- "update": prepare the same build over and over, like a real update does
local prepared, prepTimes, failed = 0, {}, nil
local function updating()
  local Bundle = require("casino.lib.bundle")
  local Sha = require("casino.lib.sha256")
  local Updater = require("casino.lib.updater")
  local Boot = assert(loadfile("/casino/startup.lua", "t", _ENV))("lib")
  local data = Boot.readAll("/bundle")
  local h = assert(Bundle.parse(data))
  local files = h.packages[game].files
  Boot.replace("/casino_data/installed.dat", textutils.serialize({ role = "table", version = "0.9.0", build = 1,
    packages = { [game] = { version = "0.9.0", build = 1, data = 1, reads = 1, files = files } } }))
  local u = Updater.new({ safe = function() return false end, drain = function() end })
  local w = { build = h.build, size = #data, sha256 = Sha.sha256(data, function() sleep(0) end), try = 1, apply = false, older = false, bank = h.build }
  while true do
    local t0 = os.clock()
    u.want = w
    local s, why = u:stage(w, data)
    if not s then failed = why return end
    prepared = prepared + 1
    prepTimes[#prepTimes + 1] = os.clock() - t0
    sleep(0)
  end
end

local times, mem = {}, {}
local moving = craps and "roll" or blackjack and "deal" or "spin"
-- craps: every seat adds to several bets, so they build up over many rolls
local spots = craps and { { 5, 11 }, { 24, 15 }, { 5, 15 }, { 45, 15 } } or nil
local bets = { "n17", "n17-20", "red", "dozen2", "n25-26-28-29" }
local function player()
  for round = 1, rounds do
    while t.play.phase ~= "betting" or not t.seats[5].acct do sleep(0.05) end
    local start = os.clock()
    for i = 1, 5 do
      for k = 1, 4 do
        if blackjack then
          tap(i, 28, 14)
        elseif craps then
          tap(i, spots[k][1], spots[k][2])
        else
          local z = V.zones(false)[bets[(i + k) % #bets + 1]]
          tap(i, z.x, z.y)
        end
        sleep(0.1)
      end
    end
    for i = 1, 5 do tap(i, craps and 43 or 42, 23); sleep(0.1) end
    while t.play.phase ~= moving do sleep(0.05) end
    local spin = os.clock()
    while t.play.phase ~= "result" do
      if blackjack then -- take each turn: hit below 15, otherwise stand
        local hand = t.play.data and t.play.data.hand
        if t.play.phase == "insurance" then
          for i = 1, 5 do
            if hand.players[i].insurance == nil and not t.seats[i].choice then tap(i, 43, 19) end
          end
          sleep(0.3)
        elseif t.play.phase == "turn" and hand.turn then
          local p = hand.players[hand.turn.player]
          local cards = p.hands[hand.turn.hand].cards
          sleep(0.1) -- so the seat has drawn its buttons
          tap(p.seat, require("casino.games.blackjack").value(cards) < 15 and 8 or 22, 19)
          sleep(0.4)
        end
      end
      sleep(0.05)
    end
    times[#times + 1] = os.clock() - spin
    while t.play.phase ~= "betting" do sleep(0.05) end
    if blackjack and (next(t.money.st.players) or next(stake)) then error("stakes left after a hand", 0) end
    if craps then -- the table's bets and the bank's stakes must always match
      while not t.money:settled() do sleep(0.05) end
      for i = 1, 5 do
        local a = "d" .. (100 + i)
        local p, sum = t.money.st.players[a], 0
        for _, s in pairs(p and p.bets or {}) do sum = sum + s end
        if sum ~= (stake[a] or 0) then error("table has " .. sum .. " up for " .. a .. ", bank has " .. tostring(stake[a]), 0) end
      end
    end
    if round % math.max(1, math.floor(rounds / 4)) == 0 then
      mem[#mem + 1] = tostring(held())
    end
  end
  -- no bets and no animation: nothing should be sent
  if craps then
    local all = {}
    for a, p in pairs(t.money.st.players) do all[a] = p.bets end
    for a, b in pairs(all) do
      local ids = {}
      for id in pairs(b) do ids[#ids + 1] = id end
      t.money:takeDown(a, ids, function() return 0 end)
    end
  end
  t:newSettings({ open = true, min = 1, max = 500, volume = 1, muted = false, reduced = true })
  -- taking bets down changes balances; let every seat look its balance up
  -- (every 10 s) and redraw once before checking that nothing else draws
  sleep((craps or blackjack) and 14 or 1)
  local cells = 0
  for _, s in ipairs({ t.seats[1].screen, t.seats[2].screen, t.display }) do -- a nil display just ends the list
    for y = 1, s.canvas.h do s.canvas.dirty[y] = true end
    cells = cells + s:flush()
  end
  local before = #results.frames
  sleep(3)

  local function pct(list, p)
    table.sort(list)
    return list[math.max(1, math.ceil(#list * p))] or 0
  end
  local sum, worst = 0, 0
  for _, v in ipairs(results.frames) do sum = sum + v; worst = math.max(worst, v) end
  local long = 0
  for _, v in ipairs(times) do long = math.max(long, v) end
  local leftover = 0
  for _ in pairs(client.box.done) do leftover = leftover + 1 end
  if not craps then for _ in pairs(stake) do leftover = leftover + 1 end end -- craps bets stay up
  results.report = {
    ("rounds %d  speed limit now %d fps  skipped %d"):format(rounds, t.anim.cap, t.anim.skipped),
    ("frames %d  avg %.1f ms  95%% %d ms  worst %d ms"):format(#results.frames, sum / #results.frames, pct(results.frames, 0.95), worst),
    ("touches sent %d  handled %d"):format(results.sent, results.handled),
    ("touch to screen: %d timed, 95%% %d ms, worst %d ms"):format(#results.lat, pct(results.lat, 0.95), pct(results.lat, 1)),
    blackjack and ("longest hand %.2f s (depends on the cards)"):format(long)
      or ("longest %s %.2f s (should be %d, or 1.5 if slow)"):format(moving, long, craps and 5 or 7),
    ("unsettled or leftover: %d  sound queue: %d"):format(leftover, #t.sound.queue),
    ("still screen: %d cells sent, %d frames in 3 s"):format(cells, #results.frames - before),
    mode == "update" and (failed and "UPDATE FAILED: " .. failed
      or ("builds prepared %d  slowest %.1f s"):format(prepared, pct(prepTimes, 1))) or "no update",
    ("values held: %s"):format(table.concat(mem, " ")),
  }
  Sched.stop()
end

Sched.spawn("bank", bank)
t:spawn()
if mode == "update" then Sched.spawn("updating", updating) end
Sched.spawn("player", player)
Sched.run()
for _, name in ipairs({ "seat1", "seat2", "seat3", "seat4", "seat5", "display" }) do
  call(name, "setBackgroundColor", colors.black)
  call(name, "clear")
end
term.setBackgroundColor(colors.black)
term.clear()
term.setCursorPos(1, 1)
for _, l in ipairs(results.report or { "no report" }) do print(l) end
