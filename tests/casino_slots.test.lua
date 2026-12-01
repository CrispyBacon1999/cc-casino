-- Slot machine rules, bonuses, timing, sounds and art. No table or bank needed.
package.path = "/?.lua;/?/init.lua;" .. package.path
local S = require("casino.games.slots")
local F = require("casino.slots.features")
local Theme = require("casino.themes.slots")
local Sounds = require("casino.sounds.slots")
local Sound = require("casino.table.sound")
local Ledger = require("casino.bank.ledger")
local W = require("casino.table.widgets")
local T = ccunit

-- Test numbers: `list` first, then always 1 (or random ones, if it's true).
-- Shuffling leaves the order alone, so tests can tell what they'll get.
local function numbers(list, random)
  local i = 0
  return { int = function(_, n)
    i = i + 1
    local v = list[i] or random and math.random(1, n) or 1
    assert(v <= n, "test number is too big")
    return v
  end, shuffle = function(_, t) return t end }
end

-- a small machine with one row: stops 1 to 4 show A, B, wild and scatter
local function machine(o)
  local m = { id = "test", name = "Test", title = "TEST", reels = 3, rows = 1, lines = { "111" }, cost = 1,
    maxWin = 100, order = { "A", "B", "W", "S" },
    symbols = { A = { name = "A", pays = { [3] = 10 } }, B = { name = "B", pays = { [3] = 5 } },
      W = { name = "Wild", wild = true, mult = 2 }, S = { name = "Scatter", scatter = true } },
    strips = { "ABWS", "ABWS", "ABWS" } }
  for k, v in pairs(o or {}) do m[k] = v end
  T.eq(S.problem(m), nil)
  return m
end

local function copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = copy(x) end
  return out
end

T.test("every machine file is valid, and its title fits", function()
  local ids = S.installed()
  T.eq(ids, { "cherry", "plains", "sevens", "thunder" })
  for _, id in ipairs(ids) do
    local m = S.load(id)
    T.eq(m.id, id)
    -- it must stay off the sides, where it would spill into the border
    T.truthy(W.bigWidth(m.title) <= 26, id .. "'s title is too wide")
    for _, line in ipairs(m.rules or {}) do T.truthy(#line <= 15, line) end
    T.truthy(#S.levels(m, 1, 500) >= 5, id .. " needs more bets with the usual limits")
  end
end)

T.test("mistakes in a machine file are caught", function()
  local function bad(change, why)
    local m = copy(S.load("cherry"))
    change(m)
    T.contains(tostring(S.problem(m)), why)
  end
  bad(function(m) m.maxWin = nil end, "maxWin")
  bad(function(m) m.strips[2] = m.strips[2] .. "?" end, "unknown symbol")
  bad(function(m) m.strips[3] = nil end, "one strip per reel")
  bad(function(m) m.lines = { "224" } end, "isn't there")
  bad(function(m) m.lines = { "22" } end, "one digit per reel")
  bad(function(m) m.ways = true end, "either lines or ways")
  bad(function(m) m.symbols.C.pays[3] = 1.5 end, "whole numbers")
  bad(function(m) m.symbols.C.group = "fruit" end, "unknown group")
  bad(function(m) m.symbols.X = { name = "X" } end, "doesn't list")
  bad(function(m) m.otherStrips = { free = { "C" } } end, "free:")
  T.raises(function() S.load("../../bank") end)
end)

T.test("standard lines: all different, and on the screen", function()
  for reels, count in pairs({ [3] = 5, [5] = 20 }) do
    local seen = {}
    for _, line in ipairs(S.lines(reels, count)) do
      T.eq(seen[line], nil, line)
      T.eq(#line, reels)
      T.eq(line:find("[^123]"), nil)
      seen[line] = true
    end
  end
  T.raises(function() S.lines(5, 21) end)
end)

T.test("line wins: best win only, wilds, doubling, groups and short wins", function()
  local sevens, cherry, thunder = S.load("sevens"), S.load("cherry"), S.load("thunder")
  local function pays(m, text)
    local syms = {}
    for s in text:gmatch(".") do syms[#syms + 1] = s end
    local w = S.lineWin(m, syms)
    return w and w.pay or 0, w and w.sym
  end
  T.eq({ pays(cherry, "CPL") }, { 2, "C" })
  T.eq({ pays(cherry, "CCL") }, { 4, "C" })
  T.eq(pays(cherry, "PCC"), 0) -- cherries have to start on the left
  T.eq(pays(cherry, "777"), 200)
  T.eq({ pays(sevens, "RUR") }, { 40, "sevens" })
  T.eq({ pays(sevens, "123") }, { 6, "bars" })
  T.eq({ pays(sevens, "333") }, { 50, "3" })
  T.eq({ pays(sevens, "R1R") }, { 0 })
  T.eq({ pays(sevens, "---") }, { 0 })
  T.eq({ pays(sevens, "RWR") }, { 280, "R" })
  T.eq({ pays(sevens, "WLW") }, { 48, "L" }) -- x2 and x2
  T.eq({ pays(sevens, "WRU") }, { 80, "sevens" })
  T.eq({ pays(sevens, "WWW") }, { 1000, "W" }) -- wilds on their own don't double
  T.eq({ pays(thunder, "WWWJA") }, { 25, "W" }) -- three wilds beat four jacks
  T.eq({ pays(thunder, "WJJJJ") }, { 30, "J" })
  T.eq({ pays(thunder, "TWWWW") }, { 0 })
  T.eq({ pays(thunder, "WTJJJ") }, { 0 }) -- a wild can't be a scatter
end)

T.test("scatters pay anywhere, and each line pays once", function()
  local m = S.load("thunder")
  local wins = S.wins(m, { "JTA", "QKT", "KJE", "THA", "ZVQ" })
  T.eq(#wins, 1)
  T.eq({ wins[1].sym, wins[1].n, wins[1].pay, wins[1].cells }, { "T", 3, 20, { 2, 6, 10 } })
  wins = S.wins(m, { "AJQ", "AKQ", "AHV", "ZHV", "EHV" })
  local lines = {}
  for _, w in ipairs(wins) do
    T.eq(w.sym, "A"); T.eq(w.pay, 5); T.eq(w.cells, { 1, 4, 7 })
    lines[#lines + 1] = m.lines[w.line]
  end
  T.eq(lines, { "11111" })
end)

T.test("ways: reels multiply, and wilds count for every symbol", function()
  local m = S.load("plains")
  local wins = S.wins(m, { "BBB", "BBQ", "KBB", "FOR", "JQR" })
  T.eq(#wins, 1)
  T.eq({ wins[1].sym, wins[1].n, wins[1].pay }, { "B", 3, 3 * 2 * 2 * 2 })
  T.eq(#wins[1].cells, 7)
  wins = S.wins(m, { "FAK", "FWO", "FRO", "WJJ", "FFQ" })
  T.eq({ wins[1].sym, wins[1].n, wins[1].pay }, { "F", 5, 50 * 1 * 2 * 1 * 1 * 2 })
  T.eq(#S.wins(m, { "FAK", "QJO", "FAK", "FAK", "FAK" }), 0) -- the second reel breaks them all
end)

T.test("classic machines: the exact return over every stop", function()
  for id, want in pairs({ cherry = { 95, 96 }, sevens = { 93, 95 } }) do
    local m = S.load(id)
    local coins, spins = 0, 0
    for a = 1, #m.strips[1] do
      for b = 1, #m.strips[2] do
        for c = 1, #m.strips[3] do
          spins = spins + 1
          local grid = { S.window(m.strips[1], a, 3), S.window(m.strips[2], b, 3), S.window(m.strips[3], c, 3) }
          for _, w in ipairs(S.wins(m, grid)) do coins = coins + w.pay end
        end
      end
      sleep(0)
    end
    local back = coins / spins / m.cost * 100
    T.truthy(back >= want[1] and back <= want[2], ("%s pays back %.2f%%"):format(id, back))
  end
end)

T.test("rounds add up, stay within their limits, and can be saved", function()
  math.randomseed(11)
  local Store = require("casino.lib.store")
  for _, id in ipairs(S.installed()) do
    local m = S.load(id)
    for i = 1, 400 do
      local r = S.play(m, numbers({}, true))
      local total = 0
      T.truthy(#r.steps >= 1 and #r.steps <= S.MAX_STEPS)
      for _, st in ipairs(r.steps) do
        T.truthy(st.pay >= 0 and st.pay % 1 == 0)
        total = total + st.pay
        T.eq(st.total, total)
        if st.kind == "spin" or st.kind == "respin" then
          T.eq(#(st.final or st.grid), m.reels)
          for _, reel in ipairs(st.final or st.grid) do T.eq(#reel, m.rows) end
        end
      end
      T.eq(r.coins, total)
      T.truthy(r.coins <= m.maxWin * m.cost)
      if i % 100 == 0 or #r.steps > 15 then
        Store.save("/slots_test.dat", r)
        T.eq(Store.load("/slots_test.dat"), r)
        T.truthy(fs.getSize("/slots_test.dat") < 30000)
      end
    end
    sleep(0)
  end
  fs.delete("/slots_test.dat")
end)

T.test("wins stop at the maximum, and the bank's reserve covers it exactly", function()
  local m = machine({ maxWin = 7 })
  local r = S.play(m, numbers({ 1, 1, 1 }))
  T.eq(r.coins, 7)
  T.eq(r.steps[1].capped, true)
  local bet, risk, paid = S.bet(m, 25), S.risk(m, 25), S.payout(r, 25)
  T.eq({ bet, risk, paid }, { 25, 150, 175 })

  -- the bank's own checks, with a house that has exactly enough
  local s = { house = risk, accounts = { d1 = { bal = bet } }, pos = {}, stats = {} }
  local wager = { node = "5", tbl = "Slots 1", acct = "d1", amount = bet, risk = risk }
  T.eq(Ledger.OPS.wager.check(s, wager), nil)
  Ledger.OPS.wager.apply(s, wager)
  local settle = { node = "5", tbl = "Slots 1", acct = "d1", credit = paid, stakeAfter = 0, riskAfter = 0 }
  T.eq(Ledger.OPS.settle.check(s, settle), nil)
  settle.credit = paid + 1
  T.eq(Ledger.OPS.settle.check(s, settle), "payout is over the reserve")
end)

T.test("bets: only whole levels within the table's limits", function()
  local m = S.load("thunder")
  T.eq(S.levels(m, 1, 500), { 1, 2, 3, 5, 10, 20, 25, 50 })
  T.eq(S.levels(m, 25, 60), { 3, 5 })
  T.eq(S.levels(m, 1, 9), {})
  T.eq(S.check(m, 5, 1, 500), nil)
  T.eq(S.check(m, 4, 1, 500), "Bad bet")
  T.eq(S.check(m, 1.5, 1, 500), "Bad bet")
  T.eq(S.check(m, 1, 20, 500), "Minimum bet is 20")
  T.eq(S.check(m, 100, 1, 500), "Maximum bet is 500")
end)

T.test("free spins: multiplied wins, more spins, and a limit", function()
  local m = machine({ features = { F.freeSpins({ scatter = "S", spins = { [2] = 2 }, again = { [3] = 2 }, max = 4, mult = 3 }) } })
  -- 3 scatters win 2 spins; those win 2 more, which are all it allows
  local r = S.play(m, numbers({ 4, 4, 4, 4, 4, 4, 1, 1, 1, 4, 4, 4, 1, 2, 1 }))
  T.eq(#r.steps, 5)
  local left = {}
  for i, st in ipairs(r.steps) do left[i] = st.left or "base" end
  T.eq(left, { "base", 1, 2, 1, 0 })
  T.eq(r.steps[1].say, { name = "free", text = "2 FREE SPINS" })
  T.eq(r.steps[2].say, { name = "again", text = "+2 SPINS" })
  T.eq(r.steps[4].say, nil)
  T.eq(r.steps[3].pay, 30)
  T.eq(r.coins, 30)
end)

T.test("a bonus that never ends is stopped", function()
  local forever = { after = function(round) while not round:over() do round:spin({ mode = "free" }) end end }
  local r = S.play(machine({ features = { forever } }), numbers({ 1, 2, 1 }, false))
  T.truthy(#r.steps <= S.MAX_STEPS)
  T.eq(r.coins, 100) -- these all win, so it stops at the maximum win
  r = S.play(machine({ features = { forever }, strips = { "A", "B", "A" } }), numbers({}))
  T.eq({ #r.steps, r.coins }, { S.MAX_STEPS, 0 })
end)

T.test("strike: changes symbols before wins are counted, but never scatters", function()
  local strike = F.strike({ name = "bolt", symbol = "W", keep = "S", chance = { 1, 2 }, freeChance = { 1, 1 },
    counts = { { n = 3, weight = 1 } } })
  local m = machine({ features = { strike } })
  local r = S.play(m, numbers({ 1, 2, 1, 1, 1 })) -- A B A, struck
  local st = r.steps[1]
  T.eq(st.grid, { "A", "B", "A" })
  T.eq(st.final, { "W", "W", "W" })
  T.eq({ st.effect, st.changed }, { "bolt", { 1, 2, 3 } })
  r = S.play(m, numbers({ 1, 2, 1, 2 })) -- not struck
  T.eq({ r.steps[1].final, r.coins }, { nil, 0 })
  r = S.play(m, numbers({ 4, 2, 4, 1, 1 }))
  T.eq(r.steps[1].final, { "S", "W", "S" })
end)

T.test("hold and respin: keeps going while more land, then pays once", function()
  local m = machine({ reels = 3, lines = { "111" }, features = { F.holdAndRespin({ symbols = "B", need = 1, max = 5,
    name = "stampede", text = "STAMPEDE!" }) } })
  -- B A A, then B B A, then B B B
  local r = S.play(m, numbers({ 2, 1, 1, 2, 1, 2 }))
  T.eq(#r.steps, 3)
  T.eq(r.steps[1].say.name, "stampede")
  T.eq({ r.steps[2].grid, r.steps[2].held, r.steps[2].pay }, { { "B", "B", "A" }, { 1 }, 0 })
  T.eq({ r.steps[3].grid, r.steps[3].held, r.steps[3].pay }, { { "B", "B", "B" }, { 1, 2 }, 5 })
  T.eq(r.coins, 5)
  r = S.play(m, numbers({ 2, 1, 1, 1, 1 })) -- nothing new lands
  T.eq({ #r.steps, r.coins }, { 2, 0 })
end)

T.test("pick bonus: pays the first boxes, and saves every prize", function()
  local m = machine({ features = { F.pickBonus({ scatter = "S", need = 2, count = 2, title = "PICK 2", text = "BONUS",
    prizes = { 5, { coins = 7, text = "STAR" }, 50 } }) } })
  local r = S.play(m, numbers({ 4, 4, 1 }))
  local st = r.steps[2]
  T.eq({ st.kind, st.count, st.pay, #st.prizes }, { "pick", 2, 12, 3 })
  T.eq(st.prizes[2], { coins = 7, text = "STAR" })
  T.eq(r.coins, 12)
end)

T.test("custom features can pay prizes and use weighted choices", function()
  local got
  local m = machine({ features = { { after = function(round)
    got = round:choose({ { id = "a", weight = 2 }, { id = "b", weight = 3 } })
    round:award(9, { wheel = got.id })
  end } } })
  local r = S.play(m, numbers({ 1, 2, 1, 3 }))
  T.eq({ got.id, r.coins, r.steps[2].kind, r.steps[2].show }, { "b", 9, "award", { wheel = "b" } })
  S.play(m, numbers({ 1, 2, 1, 2 }))
  T.eq(got.id, "a")
end)

T.test("timing: held reels don't move, and slowing down gives nothing away", function()
  local m = S.load("thunder")
  local function plan(grid, o)
    local step = { kind = "spin", grid = grid }
    for k, v in pairs(o or {}) do step[k] = v end
    return Theme.plan(m, step)
  end
  local none = plan({ "AAA", "AAA", "AAA", "AAA", "AAA" })
  for reel = 2, 5 do T.truthy(none.stops[reel] > none.stops[reel - 1]) end
  T.eq(none.length, none.stops[5])
  T.eq(next(none.tease), nil)
  -- two temples showing: the last two reels slow down, whatever they'll show
  local miss = plan({ "TAA", "AAA", "ATA", "AAA", "AAA" })
  local hit = plan({ "TAA", "AAA", "ATA", "AAA", "AAT" })
  T.eq(miss, hit)
  T.eq(miss.tease, { [4] = true, [5] = true })
  -- once there are three, there's nothing left to wait for
  T.eq(plan({ "TAA", "ATA", "AAT", "AAA", "AAA" }).tease, { [3] = true })
  local held = plan({ "AAA", "AAA", "AAA", "AAA", "AAA" }, { kind = "respin", held = { 1, 2, 3, 7 } })
  T.eq(held.stops[1], 0)
  T.truthy(held.stops[2] > 0 and held.stops[3] > held.stops[2])
  T.eq(plan({}, { kind = "pick" }).length, 0)
end)

T.test("symbols never spill into the monitor's border", function()
  local Pix = require("casino.lib.pix")
  local back = { [Theme.C.reelA] = true, [Theme.C.reelB] = true, [Theme.C.glow] = true }
  for _, id in ipairs(S.installed()) do
    local m = S.load(id)
    local tw, th = Theme.tileSize(m)
    for key, def in pairs(m.symbols) do
      local w = tw * 2 - 2
      for _, side in ipairs({ "left", "right" }) do
        if def.narrow then
          T.eq(#def.narrow, #def.art, id .. key)
          for _, row in ipairs(def.narrow) do
            T.eq(#row, w, id .. " " .. key)
            T.eq(row:find("[^%x%.]"), nil, id .. " " .. key)
          end
        elseif def.art then
          T.eq((#def.art[1] - w) % 2, 0, id .. " " .. key .. " needs narrow art")
        end
        -- every height it can be at while it's spinning
        for shift = 0, 2 do
          local tile = Theme.tile(m, key, Theme.C.reelA, side)
          local buf, c = Pix.buffer(tw * 2, (th + 1) * 3), Pix.canvas(tw, th + 1)
          buf:rect(0, 0, buf.w, buf.h, Theme.C.reelA)
          for y = 0, tile.h - 1 do
            for x = 0, tile.w - 1 do buf:set(x, y + shift, tile:get(x, y)) end
          end
          buf:stamp(c, 1, 1, Pix.rgb(Theme.palette(m)))
          for y = 1, c.h do
            T.eq(c.bg[y][side == "left" and 1 or tw], Theme.C.reelA, ("%s %s %s"):format(id, key, side))
          end
        end
      end
    end
    -- and in whole frames
    math.randomseed(9)
    local step = S.play(m, numbers({}, true)).steps[1]
    local plan = Theme.plan(m, step)
    for t = 0, plan.length + 0.1, 0.1 do
      local c = Pix.canvas(15, 12)
      Theme.reels(m, step, plan, t):stamp(c, 1, 1, Pix.rgb(Theme.palette(m)))
      for y = 1, 12 do T.truthy(back[c.bg[y][1]] and back[c.bg[y][15]], id .. " at " .. t) end
    end
    sleep(0)
  end
end)

T.test("drawing shows the saved result, and never changes it", function()
  math.randomseed(5)
  for _, id in ipairs(S.installed()) do
    local m = S.load(id)
    for _ = 1, 3 do
      local step = S.play(m, numbers({}, true)).steps[1]
      local before, plan = copy(step), Theme.plan(m, step)
      for t = 0, plan.length, 0.4 do
        local a, b = Theme.reels(m, step, plan, t), Theme.reels(m, step, plan, t)
        T.eq(#a.p, #b.p)
        for i, v in pairs(a.p) do if v ~= b.p[i] then error("a frame changed") end end
      end
      T.eq(step, before)
      local last = Theme.reels(m, step, plan, plan.length)
      local tw, th = Theme.tileSize(m)
      for cell = 1, m.reels * m.rows do
        local reel, row = math.floor((cell - 1) / m.rows), (cell - 1) % m.rows
        local tile = Theme.tile(m, S.at(m, step.final or step.grid, cell), reel % 2 == 0 and Theme.C.reelA or Theme.C.reelB,
          Theme.side(m, reel + 1))
        for y = 0, th * 3 - 1 do
          for x = 0, tw * 2 - 1 do
            if last:get(reel * tw * 2 + x, row * th * 3 + y) ~= tile:get(x, y) then error("wrong symbol in cell " .. cell) end
          end
        end
      end
    end
    sleep(0)
  end
end)

T.test("symbols fit, and no character needs more than two colors", function()
  for _, id in ipairs(S.installed()) do
    local m = S.load(id)
    local tw, th = Theme.tileSize(m)
    for key, def in pairs(m.symbols) do
      if def.letter then T.truthy(Theme.LETTERS[def.letter], key) end
      for _, row in ipairs(def.art or {}) do
        T.eq(#row, #def.art[1], id .. " " .. key)
        T.eq(row:find("[^%x%.]"), nil, id .. " " .. key)
      end
      if def.art then T.truthy(#def.art[1] <= tw * 2 and #def.art <= th * 3, id .. " " .. key) end
      for _, side in ipairs({ false, "left", "right" }) do
        local tile = Theme.tile(m, key, Theme.C.reelA, side or nil)
        for cy = 0, th - 1 do
          for cx = 0, tw - 1 do
            local seen, n = {}, 0
            for i = 0, 5 do
              local c = tile:get(cx * 2 + i % 2, cy * 3 + math.floor(i / 2))
              if not seen[c] then seen[c], n = true, n + 1 end
            end
            T.truthy(n <= 2, ("%s: %s has %d colors at %d,%d"):format(id, key, n, cx, cy))
          end
        end
      end
    end
  end
end)

local INSTRUMENTS = {}
for _, n in ipairs({ "harp", "basedrum", "snare", "hat", "bass", "flute", "bell", "guitar", "chime", "xylophone",
  "iron_xylophone", "cow_bell", "didgeridoo", "bit", "banjo", "pling" }) do INSTRUMENTS[n] = true end

T.test("sounds: every one can be played, and every effect has one", function()
  for _, id in ipairs(S.installed()) do
    local m = S.load(id)
    local lib = Sounds.forMachine(m)
    for name, def in pairs(lib) do
      for _, s in ipairs(def.steps) do
        T.truthy(type(s[1]) == "number" and s[1] >= 0, id .. " " .. name)
        if not s.sound then
          T.truthy(INSTRUMENTS[s[2]], id .. " " .. name .. ": " .. tostring(s[2]))
          T.truthy(s[3] >= 0 and s[3] <= 24 and s[4] >= 0 and s[4] <= 3, id .. " " .. name)
        end
      end
    end
  end
  T.truthy(Sounds.forMachine(S.load("thunder")).bolt)
  T.truthy(Sounds.forMachine(S.load("plains")).stampede)
  T.eq({ Sounds.win(10, 0), Sounds.win(10, 10) }, {})
  T.eq({ Sounds.win(10, 11), Sounds.win(10, 99), Sounds.win(10, 100) }, { "win", "win", "bigwin" })
end)

T.test("reel sounds play exactly when each reel stops, and fit the queue", function()
  for _, id in ipairs(S.installed()) do
    local m = S.load(id)
    local lib = Sounds.forMachine(m)
    local grid = {}
    for reel = 1, m.reels do grid[reel] = (m.tease and reel <= 2 and m.tease.symbol or m.order[2]):rep(1) .. m.order[2]:rep(m.rows - 1) end
    local plan = Theme.plan(m, { kind = "spin", grid = grid })
    local parts = Sounds.reels(lib, plan)
    local at = {}
    for _, s in ipairs(parts[2].steps) do at[s[1]] = true end
    for reel, time in ipairs(plan.stops) do T.truthy(at[time], id .. " reel " .. reel) end
    T.truthy(#parts[1].steps + #parts[2].steps < Sound.MAX_QUEUE, id)
    local q = Sound.new({ name = "nothing", sounds = lib })
    for _, p in ipairs(parts) do q:add(p) end
    T.eq(#q.queue, #parts[1].steps + #parts[2].steps)
    local quiet = Sound.new({ sounds = lib }) -- no speaker
    for _, p in ipairs(parts) do quiet:add(p) end
    T.eq(#quiet.queue, 0)
  end
end)
