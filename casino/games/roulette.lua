-- Roulette rules only: no screens, money or network.
-- A bet is an ID and a whole-number stake:
--   inside:  "n" and its numbers, lowest first: "n17", "n17-20", "n0-1-2-3"
--   outside: red black odd even low high dozen1-3 col1-3
-- Double zero is number 37, shown as "00".
local R = {}

R.DOUBLE_ZERO = 37

local RED = {}
for _, n in ipairs({ 1, 3, 5, 7, 9, 12, 14, 16, 18, 19, 21, 23, 25, 27, 30, 32, 34, 36 }) do RED[n] = true end

local WHEEL = { 0, 32, 15, 19, 4, 21, 2, 25, 17, 34, 6, 27, 13, 36, 11, 30, 8, 23, 10,
  5, 24, 16, 33, 1, 20, 14, 31, 9, 22, 18, 29, 7, 28, 12, 35, 3, 26 }
local WHEEL2 = { 0, 28, 9, 26, 30, 11, 7, 20, 32, 17, 5, 22, 34, 15, 3, 24, 36, 13, 1,
  37, 27, 10, 25, 29, 12, 8, 19, 31, 18, 6, 21, 33, 16, 4, 23, 35, 14, 2 }

-- numbers clockwise around the wheel
function R.wheel(double) return double and WHEEL2 or WHEEL end

function R.color(n)
  if n == 0 or n == R.DOUBLE_ZERO then return "green" end
  return RED[n] and "red" or "black"
end

function R.label(n) return n == R.DOUBLE_ZERO and "00" or tostring(n) end

---------------------------------------------------------------- bets

local function insideId(list)
  table.sort(list)
  return "n" .. table.concat(list, "-")
end
R.insideId = insideId

local INSIDE = { [1] = { 35, "Straight" }, [2] = { 17, "Split" }, [3] = { 11, "Street" },
  [4] = { 8, "Corner" }, [5] = { 6, "First five" }, [6] = { 5, "Six line" } }

local OUTSIDE = {
  red = { 1, "Red", function(n) return RED[n] end },
  black = { 1, "Black", function(n) return not RED[n] end },
  odd = { 1, "Odd", function(n) return n % 2 == 1 end },
  even = { 1, "Even", function(n) return n % 2 == 0 end },
  low = { 1, "1 to 18", function(n) return n <= 18 end },
  high = { 1, "19 to 36", function(n) return n >= 19 end },
}
for i = 1, 3 do
  OUTSIDE["dozen" .. i] = { 2, ("%d to %d"):format(i * 12 - 11, i * 12),
    function(n) return math.ceil(n / 12) == i end }
  OUTSIDE["col" .. i] = { 2, "Column " .. i, function(n) return (n - 1) % 3 + 1 == i end }
end

local function build(double)
  local bets = {}
  local function inside(...)
    local list = { ... }
    local id = insideId(list)
    local kind = INSIDE[#list]
    local covers, names = {}, {}
    for i, n in ipairs(list) do
      covers[n] = true
      names[i] = R.label(n)
    end
    local what = #list == 3 and (list[1] == 0 or list[3] == R.DOUBLE_ZERO) and "Trio"
      or #list == 4 and list[1] == 0 and "First four" or kind[2]
    bets[id] = { id = id, pays = kind[1], covers = covers, size = #list, name = what .. " " .. table.concat(names, "-") }
  end

  for n = 0, double and 37 or 36 do inside(n) end
  for n = 1, 36 do
    if n % 3 ~= 0 then inside(n, n + 1) end
    if n <= 33 then inside(n, n + 3) end
    if n % 3 ~= 0 and n <= 32 then inside(n, n + 1, n + 3, n + 4) end
    if n % 3 == 1 then
      inside(n, n + 1, n + 2)
      if n <= 31 then inside(n, n + 1, n + 2, n + 3, n + 4, n + 5) end
    end
  end
  if double then
    -- 0 touches 1 and 2; 00 touches 2 and 3
    inside(0, 37); inside(0, 1); inside(0, 2); inside(2, 37); inside(3, 37)
    inside(0, 1, 2); inside(0, 2, 37); inside(2, 3, 37)
    inside(0, 1, 2, 3, 37)
  else
    inside(0, 1); inside(0, 2); inside(0, 3)
    inside(0, 1, 2); inside(0, 2, 3)
    inside(0, 1, 2, 3)
  end

  for id, o in pairs(OUTSIDE) do
    local covers, size = {}, 0
    for n = 1, 36 do
      if o[3](n) then covers[n] = true; size = size + 1 end
    end
    bets[id] = { id = id, pays = o[1], covers = covers, size = size, name = o[2] }
  end
  return bets
end

local cache = {}

-- every allowed bet: id -> { id, name, pays (to 1), covers (set), size }
function R.bets(double)
  double = double and true or false
  cache[double] = cache[double] or build(double)
  return cache[double]
end

---------------------------------------------------------------- money

function R.total(stakes)
  local t = 0
  for _, s in pairs(stakes) do t = t + s end
  return t
end

-- total paid back for a result, winning stakes included
function R.payout(stakes, result, double)
  local bets, pay = R.bets(double), 0
  for id, stake in pairs(stakes) do
    if bets[id].covers[result] then pay = pay + stake * (bets[id].pays + 1) end
  end
  return pay
end

-- the most the house could lose on these bets
function R.risk(stakes, double)
  local worst = 0
  for n = 0, double and 37 or 36 do worst = math.max(worst, R.payout(stakes, n, double)) end
  return math.max(0, worst - R.total(stakes))
end

-- nil if the stakes are allowed, otherwise the reason
function R.check(stakes, min, max, double)
  local bets = R.bets(double)
  for id, s in pairs(stakes) do
    if not bets[id] then return "Unknown bet" end
    if type(s) ~= "number" or s % 1 ~= 0 or s < 1 then return "Bad amount" end
  end
  local total = R.total(stakes)
  if total < min then return "Table minimum is " .. min end
  if total > max then return "Table maximum is " .. max end
end

function R.draw(rng, double) return rng:int(double and 38 or 37) - 1 end

return R
