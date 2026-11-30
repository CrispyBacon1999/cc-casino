-- Roulette rules: every bet against every result.
package.path = "/?.lua;/?/init.lua;" .. package.path
local R = require("casino.games.roulette")
local Rng = require("casino.lib.rng")
local T = ccunit

local function bySize(double)
  local n = {}
  for id, b in pairs(R.bets(double)) do
    local k = id:sub(1, 1) == "n" and id:find("%d") and b.size or "outside"
    n[k] = (n[k] or 0) + 1
  end
  return n
end

T.test("wheels: every number once, colors alternate between the greens", function()
  for _, double in ipairs({ false, true }) do
    local w, seen = R.wheel(double), {}
    T.eq(#w, double and 38 or 37)
    for _, n in ipairs(w) do T.eq(seen[n], nil); seen[n] = true end
    for n = 0, double and 37 or 36 do T.truthy(seen[n]) end
    for i = 1, #w do
      local a, b = R.color(w[i]), R.color(w[i % #w + 1])
      if a ~= "green" and b ~= "green" then T.neq(a, b, "next to " .. w[i]) end
    end
  end
  local red = 0
  for n = 0, 37 do if R.color(n) == "red" then red = red + 1 end end
  T.eq(red, 18)
  T.eq(R.color(0), "green"); T.eq(R.color(37), "green"); T.eq(R.label(37), "00")
end)

T.test("the right number of each kind of bet", function()
  -- splits: 24 across + 33 along + zero splits; streets: 12 + zero trios
  T.eq(bySize(false), { 37, 60, 14, 23, nil, 11, outside = 12 })
  T.eq(bySize(true), { 38, 62, 15, 22, 1, 11, outside = 12 })
end)

T.test("single zero: every bet has a house edge of exactly 1/37", function()
  for id, b in pairs(R.bets(false)) do
    local back = 0
    for n = 0, 36 do back = back + R.payout({ [id] = 1 }, n, false) end
    T.eq(back, 36, id)
    T.eq(b.size * (b.pays + 1), 36, id)
  end
end)

T.test("double zero: 2/38 on every bet except the first five (3/38)", function()
  for id in pairs(R.bets(true)) do
    local back = 0
    for n = 0, 37 do back = back + R.payout({ [id] = 1 }, n, true) end
    T.eq(back, id == "n0-1-2-3-37" and 35 or 36, id)
  end
end)

T.test("zeros lose every outside bet, and 00 needs the double-zero wheel", function()
  for id in pairs(R.bets(true)) do
    if not id:find("^n%d") then
      T.eq(R.payout({ [id] = 10 }, 0, true), 0, id)
      T.eq(R.payout({ [id] = 10 }, 37, true), 0, id)
    end
  end
  T.eq(R.bets(false).n37, nil)
  T.eq(R.check({ n37 = 5 }, 1, 100, false), "Unknown bet")
end)

T.test("outside bets cover the right numbers", function()
  local b = R.bets(false)
  T.truthy(b.col1.covers[1] and b.col1.covers[34] and not b.col1.covers[2])
  T.truthy(b.col3.covers[3] and b.col3.covers[36])
  T.truthy(b.dozen2.covers[13] and b.dozen2.covers[24] and not b.dozen2.covers[25])
  for n = 1, 36 do
    T.eq(b.red.covers[n] ~= nil, b.black.covers[n] == nil)
    T.eq(b.odd.covers[n] ~= nil, b.even.covers[n] == nil)
    T.eq(b.low.covers[n] ~= nil, b.high.covers[n] == nil)
  end
end)

T.test("names, and bets that aren't next to each other don't exist", function()
  local b = R.bets(false)
  T.eq(b["n17-20"].name, "Split 17-20")
  T.eq(b["n0-1-2"].name, "Trio 0-1-2")
  T.eq(b["n0-1-2-3"].name, "First four 0-1-2-3")
  T.eq(b["n1-2-3"].name, "Street 1-2-3")
  T.eq(R.bets(true)["n2-3-37"].name, "Trio 2-3-00")
  T.eq(R.insideId({ 20, 17 }), "n17-20")
  for _, id in ipairs({ "n3-4", "n1-5", "n36-39", "n3-4-6-7", "n2-3-4", "n0-4" }) do T.eq(b[id], nil, id) end
end)

T.test("several bets: payout, and the reserve covers the worst result exactly", function()
  local s = { n17 = 5, ["n17-20"] = 10, black = 20, dozen2 = 15, odd = 1 }
  T.eq(R.total(s), 51)
  T.eq(R.payout(s, 17), 5 * 36 + 10 * 18 + 40 + 45 + 2)
  T.eq(R.payout(s, 0), 0)
  T.eq(R.risk(s), R.payout(s, 17) - 51)
  local all = {}
  for n = 0, 36 do all["n" .. n] = 1 end
  T.eq(R.risk(all), 0) -- always loses 1, so there's nothing to reserve
end)

T.test("limits and bad stakes", function()
  T.eq(R.check({ red = 5 }, 5, 10), nil)
  T.contains(R.check({ red = 4 }, 5, 10), "minimum")
  T.contains(R.check({ red = 6, black = 6 }, 5, 10), "maximum")
  T.contains(R.check({}, 1, 10), "minimum")
  for _, bad in ipairs({ 0, -1, 1.5, "5", 0 / 0 }) do T.eq(R.check({ red = bad }, 1, 10), "Bad amount") end
end)

T.test("draws reach every pocket and nothing else", function()
  local rng, seen = Rng.fromSecret("wheel"), {}
  for _ = 1, 600 do
    local n = R.draw(rng, true)
    T.truthy(n >= 0 and n <= 37)
    seen[n] = true
  end
  for n = 0, 37 do T.truthy(seen[n], "never drew " .. n) end
  for _ = 1, 100 do T.truthy(R.draw(rng, false) <= 36) end
end)
