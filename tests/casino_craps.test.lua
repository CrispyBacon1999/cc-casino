-- Craps rules: every roll, exact house edges, and the house reserve.
package.path = "/?.lua;/?/init.lua;" .. package.path
local C = require("casino.games.craps")
local Rng = require("casino.lib.rng")
local T = ccunit

local function each(fn) for a = 1, 6 do for b = 1, 6 do fn(a, b, a + b) end end end
local function dice(t) -- an easy (not matching) pair, except for 2 and 12
  if t == 2 then return 1, 1 elseif t == 12 then return 6, 6 end
  for a = 1, 6 do local b = t - a; if b >= 1 and b <= 6 and a ~= b then return a, b end end
end
local function roll(bets, point, t) return C.roll(bets, point, dice(t)) end

-- { credit, stake left up } after one bet of 60 sees a total
local function after(id, point, t)
  local r = roll({ [id] = 60 }, point, t)
  return { r.credit, C.total(r.left) }
end

T.test("the point: set, made, seven-out, and what each roll is called", function()
  for t = 2, 12 do T.eq(C.nextPoint(nil, t), C.isPoint[t] and t or nil) end
  for _, p in ipairs(C.POINTS) do
    for t = 2, 12 do
      T.eq(C.nextPoint(p, t), t ~= p and t ~= 7 and p or nil)
      T.eq(C.event(p, t), t == p and "made" or t == 7 and "sevenout" or "roll")
    end
  end
  T.eq(C.event(nil, 7), "natural"); T.eq(C.event(nil, 11), "natural")
  T.eq(C.event(nil, 12), "craps"); T.eq(C.event(nil, 6), "point")
end)

T.test("pass and don't pass on every total, with and without a point", function()
  for t = 2, 12 do
    local natural, craps = t == 7 or t == 11, t == 2 or t == 3 or t == 12
    T.eq(after("pass", nil, t), natural and { 120, 0 } or craps and { 0, 0 } or { 0, 60 }, "pass " .. t)
    T.eq(after("dont", nil, t), natural and { 0, 0 } or (t == 2 or t == 3) and { 120, 0 } or { 0, 60 }, "dont " .. t)
    for _, p in ipairs(C.POINTS) do
      T.eq(after("pass", p, t), t == p and { 120, 0 } or t == 7 and { 0, 0 } or { 0, 60 })
      T.eq(after("dont", p, t), t == 7 and { 120, 0 } or t == p and { 0, 0 } or { 0, 60 })
    end
  end
end)

T.test("pass wins exactly 244 in 495, and don't pass has its exact edge", function()
  -- Work in 1980ths (36 x 55). From point p, the pass line wins with chance
  -- ways[p] / (ways[p] + 6), found by playing the real rules.
  local function chance(id)
    local win, push = 0, 0
    each(function(a, b, t)
      local r = C.roll({ [id] = 1 }, nil, a, b)
      if r.won > 0 then win = win + 55
      elseif C.nextPoint(nil, t) then
        local w, l = 0, 0
        each(function(c, d)
          local q = C.roll({ [id] = 1 }, t, c, d)
          if q.won > 0 then w = w + 1 elseif q.lost > 0 then l = l + 1 end
        end)
        win = win + 55 * w / (w + l)
      elseif r.lost == 0 then push = push + 55 end
    end)
    return win, push
  end
  local pass, none = chance("pass")
  T.near(pass, 976, 1e-9); T.eq(none, 0) -- 976/1980 = 244/495
  local dont, push = chance("dont")
  T.near(dont, 949, 1e-9); T.eq(push, 55) -- loses 976, so the edge is 27/1980
end)

T.test("odds pay true odds with no house edge, on both sides", function()
  for _, p in ipairs(C.POINTS) do
    for _, case in ipairs({ { "passodds", p }, { "dontodds", p }, { "comeodds" .. p, p == 4 and 5 or 4 }, { "dcodds" .. p, p == 4 and 5 or 4 } }) do
      local net = 0
      each(function(a, b)
        local r = C.roll({ [case[1]] = 60 }, case[2], a, b)
        net = net + r.won - r.lost
      end)
      T.eq(net, 0, case[1] .. " point " .. case[2])
    end
  end
  T.eq(roll({ passodds = 10 }, 4, 4).credit, 30)
  T.eq(roll({ passodds = 10 }, 5, 5).credit, 25)
  T.eq(roll({ dontodds = 60 }, 6, 7).credit, 110)
  T.eq(roll({ dontodds = 60 }, 10, 7).credit, 90)
end)

T.test("come and don't come: the first roll, moving, then winning or losing", function()
  for t = 2, 12 do
    local natural, craps = t == 7 or t == 11, t == 2 or t == 3 or t == 12
    local r = roll({ come = 60 }, 6, t)
    if natural then T.eq(r.credit, 120) elseif craps then T.eq(r.lost, 60)
    else T.eq(r.left, { ["come" .. t] = 60 }); T.eq(r.credit, 0) end
    r = roll({ dontcome = 60 }, 6, t)
    if natural then T.eq(r.lost, 60) elseif t == 12 then T.eq(r.left, { dontcome = 60 })
    elseif craps then T.eq(r.credit, 120) else T.eq(r.left, { ["dc" .. t] = 60 }) end
  end
  for _, point in ipairs({ 6, false }) do -- line parts stay on during the come-out
    local p = point or nil
    T.eq(roll({ come5 = 60 }, p, 5).credit, 120); T.eq(roll({ come5 = 60 }, p, 7).lost, 60)
    T.eq(roll({ dc5 = 60 }, p, 7).credit, 120); T.eq(roll({ dc5 = 60 }, p, 5).lost, 60)
  end
end)

T.test("a new come bet moves onto a number just as the old one there wins", function()
  local r = roll({ come = 10, come6 = 20, comeodds6 = 50, dontcome = 5, dc6 = 15 }, 8, 6)
  T.eq(r.left, { come6 = 10, dc6 = 5 })
  T.eq(r.credit, 40 + 50 + 60)
  T.eq(r.lost, 15)
end)

T.test("come odds are off on the come-out; don't odds never are", function()
  local r = roll({ come6 = 10, comeodds6 = 50 }, nil, 7)
  T.eq(r.credit, 50); T.eq(r.lost, 10); T.eq(r.left, {})
  r = roll({ come6 = 10, comeodds6 = 50 }, nil, 6)
  T.eq(r.credit, 20 + 50); T.eq(r.won, 10)
  r = roll({ come6 = 10, comeodds6 = 50 }, 8, 7)
  T.eq(r.credit, 0); T.eq(r.lost, 60)
  r = roll({ dc6 = 10, dcodds6 = 60 }, nil, 7)
  T.eq(r.credit, 20 + 110)
end)

T.test("place bets: pays, staying up, off on the come-out, and exact edges", function()
  -- net result over 36 rolls, for a stake that divides evenly
  local want = { [4] = { 5, 9, -3 }, [5] = { 5, 7, -2 }, [6] = { 6, 7, -1 }, [8] = { 6, 7, -1 }, [9] = { 5, 7, -2 }, [10] = { 5, 9, -3 } }
  for n, w in pairs(want) do
    local id, net = "place" .. n, 0
    local r = roll({ [id] = w[1] }, 6, n)
    T.eq(r.credit, w[2]); T.eq(r.left, { [id] = w[1] })
    each(function(a, b)
      local q = C.roll({ [id] = w[1] }, 6, a, b)
      net = net + q.won - q.lost
      T.eq(C.roll({ [id] = w[1] }, nil, a, b).left, { [id] = w[1] })
    end)
    T.eq(net, w[3], id)
  end
  T.eq(roll({ place6 = 5 }, 8, 6).won, 5) -- 5.83 rounds down
  T.eq(C.step("place6", 5), 6); T.eq(C.step("place8", 500), 600)
  T.eq(C.step("place6", 1), 1); T.eq(C.step("place5", 25), 25)
end)

T.test("hardways: only doubles win, easy ways and 7 lose, off on the come-out", function()
  for n, pays in pairs({ [4] = 7, [6] = 9, [8] = 9, [10] = 7 }) do
    local id, net = "hard" .. n, 0
    each(function(a, b, t)
      local r = C.roll({ [id] = 1 }, 5, a, b)
      if t == n and a == b then T.eq(r.credit, pays); T.eq(r.left, { [id] = 1 })
      elseif t == n or t == 7 then T.eq(r.lost, 1)
      else T.eq(r.left, { [id] = 1 }) end
      net = net + r.won - r.lost
      T.eq(C.roll({ [id] = 1 }, nil, a, b).left, { [id] = 1 })
    end)
    T.eq(net, -1, id)
  end
end)

T.test("one-roll bets: always settled, with exact edges", function()
  local want = { field = -1, any7 = -6, anycraps = -4, two = -5, twelve = -5, three = -4, eleven = -4 }
  for id, w in pairs(want) do
    for _, point in ipairs({ 6, false }) do
      local net = 0
      each(function(a, b)
        local r = C.roll({ [id] = 1 }, point or nil, a, b)
        T.eq(r.left, {})
        net = net + r.won - r.lost
      end)
      T.eq(net, w, id) -- out of 36
    end
    T.truthy(C.isOneRoll(id))
  end
  T.eq(roll({ field = 10 }, nil, 2).credit, 30)
  T.eq(roll({ field = 10 }, nil, 12).credit, 40)
end)

T.test("which bets can be made, and when", function()
  local function ok(bets, id, n, point) return C.canAdd(bets, id, n, point) == nil end
  T.truthy(ok({}, "pass", 5)); T.truthy(not ok({}, "pass", 5, 6)); T.truthy(not ok({ dont = 5 }, "dont", 5, 6))
  T.truthy(not ok({}, "come", 5)); T.truthy(ok({}, "come", 5, 6)); T.truthy(ok({}, "dontcome", 5, 6))
  T.truthy(not ok({ come6 = 5 }, "come6", 5, 8)); T.truthy(not ok({}, "dc6", 5, 8))
  T.truthy(not ok({}, "passodds", 5, 6)); T.truthy(not ok({ pass = 5 }, "passodds", 5))
  for p, x in pairs({ [4] = 3, [5] = 4, [6] = 5, [8] = 5, [9] = 4, [10] = 3 }) do
    T.truthy(ok({ pass = 10 }, "passodds", 10 * x, p)); T.truthy(not ok({ pass = 10 }, "passodds", 10 * x + 1, p))
    T.truthy(not ok({ pass = 10, passodds = 10 * x }, "passodds", 1, p))
    T.truthy(ok({ come6 = 10 }, "comeodds6", 50, p)); T.truthy(not ok({ come6 = 10 }, "comeodds6", 51, p))
    T.truthy(ok({ dont = 10 }, "dontodds", 60, p)); T.truthy(not ok({ dont = 10 }, "dontodds", 61, p))
    -- the largest lay wins exactly what the largest odds bet could have
    T.eq(roll({ dontodds = 60 }, p, 7).won, 10 * x)
  end
  for _, id in ipairs({ "place6", "hard8", "field", "any7" }) do T.truthy(ok({}, id, 5) and ok({}, id, 5, 6)) end
  for _, bad in ipairs({ 0, -1, 1.5, "5", 0 / 0 }) do T.eq(C.canAdd({}, "pass", bad), "Bad amount") end
  T.eq(C.canAdd({}, "nope", 5), "Unknown bet")
end)

T.test("which bets can be taken down, and odds go with their bet", function()
  T.eq(C.canRemove({ pass = 5 }, "pass"), nil)
  T.contains(C.canRemove({ pass = 5 }, "pass", 6), "Locked")
  T.contains(C.canRemove({ come6 = 5 }, "come6"), "Locked")
  for _, id in ipairs({ "passodds", "dont", "dc6", "comeodds6", "place6", "hard6", "come" }) do
    T.eq(C.canRemove({ [id] = 5 }, id, 6), nil, id)
  end
  T.eq(C.canRemove({}, "field"), "No bet there")
  local with = C.removeWith({ dont = 5, dontodds = 30, dc6 = 5, dcodds6 = 6 }, "dont")
  table.sort(with)
  T.eq(with, { "dont", "dontodds" })
  T.eq(C.removeWith({ dc6 = 5, dcodds6 = 6, dc8 = 5, dcodds8 = 6 }, "dc6"), { "dc6", "dcodds6" })
end)

-- random bets that the rules allow
local ids = {}
for id in pairs(C.bets) do ids[#ids + 1] = id end
table.sort(ids)
local function addRandom(bets, point)
  local id, n = ids[math.random(#ids)], math.random(1, 60)
  if not C.canAdd(bets, id, n, point) then bets[id] = (bets[id] or 0) + n end
end

T.test("8,000 random rolls: credits add up, and the reserve always covers the roll", function()
  math.randomseed(7)
  local bets, point, full = {}, nil, 0
  for i = 1, 8000 do
    for _ = 1, math.random(0, 4) do addRandom(bets, point) end
    local before, reserve = C.total(bets), C.risk(bets, point)
    local a, b = math.random(6), math.random(6)
    local r = C.roll(bets, point, a, b)
    local left = C.total(r.left)
    T.eq(r.credit + left, before + r.won - r.lost)
    -- the bank refuses a settle that breaks either of these
    T.truthy(left <= before)
    T.truthy(r.credit + left <= before + reserve, "over the reserve")
    -- and this is what stops bets being sent back when the point changes
    local nextPoint = C.nextPoint(point, a + b)
    T.truthy(C.risk(r.left, nextPoint) <= reserve,
      ("reserve grew from %d to %d after %d"):format(reserve, C.risk(r.left, nextPoint), a + b))
    if next(r.left) then full = full + 1 end
    bets, point = r.left, nextPoint
    if i % 100 == 0 then sleep(0) end
  end
  T.truthy(full > 4000)
end, { timeout = 120 })

T.test("reserve: known amounts, and losing bets never shrink it", function()
  T.eq(C.risk({}, nil), 0)
  T.eq(C.risk({ pass = 10 }, nil), 10)
  T.eq(C.risk({ pass = 10, passodds = 30 }, 4), 60 + 10)
  T.eq(C.risk({ place6 = 60 }, nil), 70) -- off now, but it will be on later
  T.eq(C.risk({ pass = 10, place6 = 60 }, nil), 80) -- both win if 6 becomes the point
  T.eq(C.risk({ come = 10 }, 6), 10)
  T.eq(C.risk({ field = 10, place6 = 36 }, 8), 42) -- the field's loss on 6 doesn't count
end)

T.test("dice: fair, separate and always 1 to 6", function()
  local rng, seen = Rng.fromSecret("dice"), {}
  for i = 1, 3600 do
    local a, b = C.draw(rng)
    T.truthy(a >= 1 and a <= 6 and b >= 1 and b <= 6)
    local k = a .. "-" .. b
    seen[k] = (seen[k] or 0) + 1
    if i % 200 == 0 then sleep(0) end
  end
  local chi, n = 0, 0
  for _, c in pairs(seen) do chi = chi + (c - 100) ^ 2 / 100; n = n + 1 end
  T.eq(n, 36)
  T.truthy(chi < 78, "chi-square " .. chi) -- 35 degrees of freedom
end, { timeout = 60 })

T.test("a roll never changes the bets passed in", function()
  local bets = { pass = 10, come = 5, place6 = 12 }
  C.roll(bets, 6, 3, 3); C.risk(bets, 6)
  T.eq(bets, { pass = 10, come = 5, place6 = 12 })
end)

T.test("design: touch areas are big enough, never overlap, and reach every bet", function()
  local V = require("casino.views.craps")
  local seen = {}
  for tab, list in pairs(V.areas) do
    local used = {}
    for _, a in ipairs(list) do
      local id, x, y, w, h = table.unpack(a)
      T.truthy(C.bets[id], id)
      T.eq(V.tabOf(id), tab, id)
      T.truthy(w >= 5 and h >= 2, id .. " is too small")
      T.truthy(x >= 1 and x + w - 1 <= V.SEAT_W and y >= 10 and y + h - 1 <= 17, id) -- row 9 is the gap below the tabs
      for cy = y, y + h - 1 do
        for cx = x, x + w - 1 do
          T.eq(used[cy * 100 + cx], nil, id)
          used[cy * 100 + cx] = true
        end
      end
      seen[id] = true
    end
  end
  for id, b in pairs(C.bets) do
    -- odds on a number share their come or don't come area
    local area = b.kind == "comeodds" and "come" .. b.n or b.kind == "dcodds" and "dc" .. b.n or id
    T.truthy(seen[area], "nowhere to touch " .. id)
  end
end)
