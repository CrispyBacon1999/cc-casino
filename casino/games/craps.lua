-- Craps rules only: no screens, money or network.
-- A player's bets are a table of bet ID -> whole-number stake:
--   pass dont              line bets, made on the come-out roll
--   passodds dontodds      odds behind them, once there's a point
--   come dontcome          waiting in the box for their first roll
--   come6 comeodds6        a come bet that moved to 6, and its odds
--   dc6 dcodds6            the same for don't come
--   place6                 place bets (4, 5, 6, 8, 9, 10)
--   hard4 hard6 hard8 hard10
--   field any7 anycraps two three eleven twelve    one roll only
-- `point` is nil on the come-out roll.
local C = {}

C.POINTS = { 4, 5, 6, 8, 9, 10 }
local IS_POINT = {}
for _, n in ipairs(C.POINTS) do IS_POINT[n] = true end
C.isPoint = IS_POINT

-- what each kind of bet pays, as { win, per }
local ODDS = { [4] = { 2, 1 }, [5] = { 3, 2 }, [6] = { 6, 5 }, [8] = { 6, 5 }, [9] = { 3, 2 }, [10] = { 2, 1 } }
local PLACE = { [4] = { 9, 5 }, [5] = { 7, 5 }, [6] = { 7, 6 }, [8] = { 7, 6 }, [9] = { 7, 5 }, [10] = { 9, 5 } }
local HARD = { [4] = 7, [6] = 9, [8] = 9, [10] = 7 }
local MAX_ODDS = { [4] = 3, [5] = 4, [6] = 5, [8] = 5, [9] = 4, [10] = 3 } -- times the line bet
local MAX_LAY = 6 -- don't side: 6x on any number wins the same as 3-4-5x would

local ONE_ROLL = {
  any7 = { 4, "Any 7", function(t) return t == 7 end },
  anycraps = { 7, "Any craps", function(t) return t == 2 or t == 3 or t == 12 end },
  two = { 30, "Two", function(t) return t == 2 end },
  three = { 15, "Three", function(t) return t == 3 end },
  eleven = { 15, "Eleven", function(t) return t == 11 end },
  twelve = { 30, "Twelve", function(t) return t == 12 end },
}

---------------------------------------------------------------- bet list

-- id -> { id, kind, n (its number, if it has one), name, pays (text) }
C.bets = {}
local function add(id, kind, n, name, pays)
  C.bets[id] = { id = id, kind = kind, n = n, name = name, pays = pays }
end
add("pass", "pass", nil, "Pass line", "1:1")
add("dont", "dont", nil, "Don't pass", "1:1, 12 pushes")
add("passodds", "passodds", nil, "Pass odds", "true odds")
add("dontodds", "dontodds", nil, "Don't pass odds", "true odds")
add("come", "comebox", nil, "Come", "1:1")
add("dontcome", "dcbox", nil, "Don't come", "1:1, 12 pushes")
add("field", "field", nil, "Field", "1:1, 2 pays 2:1, 12 pays 3:1")
for id, b in pairs(ONE_ROLL) do add(id, "oneroll", nil, b[2], b[1] .. ":1") end
for _, n in ipairs(C.POINTS) do
  local o, p = ODDS[n], PLACE[n]
  add("come" .. n, "come", n, "Come on " .. n, "1:1")
  add("comeodds" .. n, "comeodds", n, "Come odds on " .. n, o[1] .. ":" .. o[2])
  add("dc" .. n, "dc", n, "Don't come on " .. n, "1:1")
  add("dcodds" .. n, "dcodds", n, "Don't come odds on " .. n, o[2] .. ":" .. o[1])
  add("place" .. n, "place", n, "Place " .. n, p[1] .. ":" .. p[2])
  if HARD[n] then add("hard" .. n, "hard", n, "Hard " .. n, HARD[n] .. ":1") end
end

local ONCE = { comebox = true, dcbox = true, field = true, oneroll = true }
-- kinds that rest on another bet: the bet ID they need
local function base(b)
  if b.kind == "passodds" then return "pass" end
  if b.kind == "dontodds" then return "dont" end
  if b.kind == "comeodds" then return "come" .. b.n end
  if b.kind == "dcodds" then return "dc" .. b.n end
end

-- odds text for a bet, given the point
function C.pays(id, point)
  if point and id == "passodds" then return ODDS[point][1] .. ":" .. ODDS[point][2] end
  if point and id == "dontodds" then return ODDS[point][2] .. ":" .. ODDS[point][1] end
  return C.bets[id].pays
end

---------------------------------------------------------------- one bet, one roll

local function win(stake, win_, per) return math.floor(stake * win_ / per) end

-- What a roll does to one bet. Returns:
--   "win", winnings    and whether the stake stays up as a third value
--   "lose"
--   "back"             stake returned, with no winnings
--   "move", newId      a come or don't come bet goes to its number
--   nil                nothing happens
-- allOn treats bets that are off on the come-out roll as on (for the reserve).
local function resolve(id, stake, point, d1, d2, allOn)
  local b, t = C.bets[id], d1 + d2
  local kind, n = b.kind, b.n
  local on = point ~= nil or allOn

  if kind == "pass" then
    if not point then
      if t == 7 or t == 11 then return "win", stake end
      if t == 2 or t == 3 or t == 12 then return "lose" end
    elseif t == point then return "win", stake
    elseif t == 7 then return "lose" end
  elseif kind == "dont" then
    if not point then
      if t == 2 or t == 3 then return "win", stake end
      if t == 7 or t == 11 then return "lose" end
      -- 12 is a push: the bet just stays
    elseif t == 7 then return "win", stake
    elseif t == point then return "lose" end
  elseif kind == "passodds" then
    if not point then return nil end
    if t == point then return "win", win(stake, ODDS[point][1], ODDS[point][2]) end
    if t == 7 then return "lose" end
  elseif kind == "dontodds" then
    if not point then return nil end
    if t == 7 then return "win", win(stake, ODDS[point][2], ODDS[point][1]) end
    if t == point then return "lose" end

  elseif kind == "comebox" then
    if t == 7 or t == 11 then return "win", stake end
    if t == 2 or t == 3 or t == 12 then return "lose" end
    return "move", "come" .. t
  elseif kind == "dcbox" then
    if t == 2 or t == 3 then return "win", stake end
    if t == 7 or t == 11 then return "lose" end
    if t ~= 12 then return "move", "dc" .. t end
  elseif kind == "come" then
    if t == n then return "win", stake end
    if t == 7 then return "lose" end
  elseif kind == "comeodds" then
    if t == n then
      if not on then return "back" end
      return "win", win(stake, ODDS[n][1], ODDS[n][2])
    elseif t == 7 then
      return on and "lose" or "back"
    end
  elseif kind == "dc" then
    if t == 7 then return "win", stake end
    if t == n then return "lose" end
  elseif kind == "dcodds" then -- don't odds are always on
    if t == 7 then return "win", win(stake, ODDS[n][2], ODDS[n][1]) end
    if t == n then return "lose" end

  elseif kind == "place" then
    if not on then return nil end
    if t == n then return "win", win(stake, PLACE[n][1], PLACE[n][2]), true end
    if t == 7 then return "lose" end
  elseif kind == "hard" then
    if not on then return nil end
    if t == n and d1 == d2 then return "win", stake * HARD[n], true end
    if t == n or t == 7 then return "lose" end

  elseif kind == "field" then
    if t == 2 then return "win", stake * 2 end
    if t == 12 then return "win", stake * 3 end
    if t == 3 or t == 4 or t == 9 or t == 10 or t == 11 then return "win", stake end
    return "lose"
  elseif kind == "oneroll" then
    local o = ONE_ROLL[id]
    if o[3](t) then return "win", stake * o[1] end
    return "lose"
  end
end

---------------------------------------------------------------- rolls

function C.nextPoint(point, total)
  if not point then return IS_POINT[total] and total or nil end
  if total == point or total == 7 then return nil end
  return point
end

-- what a roll means for the table
function C.event(point, total)
  if not point then
    if IS_POINT[total] then return "point" end
    if total == 7 or total == 11 then return "natural" end
    return "craps"
  end
  if total == point then return "made" end
  if total == 7 then return "sevenout" end
  return "roll"
end

-- Play one roll for one player. Nothing passed in is changed. Returns:
--   left    bets still up afterwards
--   credit  paid to the card: winnings plus stakes that came down
--   won     winnings only
--   lost    stakes lost
--   events  list of { id, what, stake, win }, sorted by ID
function C.roll(bets, point, d1, d2)
  local r = { left = {}, credit = 0, won = 0, lost = 0, events = {} }
  local moves = {}
  for id, stake in pairs(bets) do
    local what, x, stays = resolve(id, stake, point, d1, d2)
    if what == "win" then
      r.won = r.won + x
      r.credit = r.credit + x + (stays and 0 or stake)
      if stays then r.left[id] = stake end
    elseif what == "lose" then
      r.lost = r.lost + stake
    elseif what == "back" then
      r.credit = r.credit + stake
    elseif what == "move" then
      moves[x] = stake
    else
      r.left[id] = stake
    end
    if what then
      r.events[#r.events + 1] = { id = id, what = what, stake = stake, win = what == "win" and x or 0, to = what == "move" and x or nil }
    end
  end
  -- Any bet already on that number was just settled by the same roll, so
  -- moved bets never land on top of another one.
  for id, stake in pairs(moves) do
    assert(not r.left[id], "two bets on " .. id)
    r.left[id] = stake
  end
  table.sort(r.events, function(a, b) return a.id < b.id end)
  return r
end

function C.total(bets)
  local t = 0
  for _, s in pairs(bets) do t = t + s end
  return t
end

---------------------------------------------------------------- house reserve

local function bestRoll(bets, point)
  local best = 0
  for d1 = 1, 6 do
    for d2 = d1, 6 do
      local sum = 0
      for id, stake in pairs(bets) do
        local what, x = resolve(id, stake, point, d1, d2, true)
        if what == "win" then sum = sum + x end
      end
      best = math.max(best, sum)
    end
  end
  return best
end

-- House funds to reserve for these bets. It's never less than one roll can
-- win, and never goes up from a roll alone, so the bank doesn't have to send
-- bets back just because the point changed. To make that true:
--   * losing bets don't reduce it: they may be gone by the next roll
--   * bets that are off count as on
--   * it covers every point these bets could still be up for
--   * come box bets count on top, because they can move to any number
function C.risk(bets, point)
  local rest, box = {}, 0
  for id, s in pairs(bets) do
    if id == "come" or id == "dontcome" then box = box + s else rest[id] = s end
  end
  local worst = math.max(bestRoll(rest, point), bestRoll(rest, nil))
  if not point then
    for _, p in ipairs(C.POINTS) do worst = math.max(worst, bestRoll(rest, p)) end
  end
  return worst + box
end

---------------------------------------------------------------- making and removing bets

-- most odds allowed on this bet, or nil if it isn't an odds bet
function C.maxOdds(bets, id, point)
  local b = C.bets[id]
  local need = b and base(b)
  if not need then return nil end
  local flat = bets[need] or 0
  if b.kind == "dontodds" or b.kind == "dcodds" then return flat * MAX_LAY end
  local n = b.n or point
  return n and flat * MAX_ODDS[n] or 0
end

-- nil if `amount` can be added to this bet now, otherwise the reason
function C.canAdd(bets, id, amount, point)
  local b = C.bets[id]
  if not b then return "Unknown bet" end
  if type(amount) ~= "number" or amount % 1 ~= 0 or amount < 1 then return "Bad amount" end
  if (b.kind == "pass" or b.kind == "dont") and point then return "Only before a point is set. Try Come" end
  if (b.kind == "comebox" or b.kind == "dcbox") and not point then return "Only after a point is set. Try Pass" end
  if b.kind == "come" or b.kind == "dc" then return "Bet on Come first. It moves here by itself" end
  local need = base(b)
  if need then
    if not bets[need] then return "Needs a bet on " .. C.bets[need].name end
    if (b.kind == "passodds" or b.kind == "dontodds") and not point then return "Odds need a point first" end
    local max = C.maxOdds(bets, id, point)
    if (bets[id] or 0) + amount > max then return "Most odds here: " .. max end
  end
end

-- nil if this bet can be taken down now, otherwise the reason
function C.canRemove(bets, id, point)
  local b = C.bets[id]
  if not b or not bets[id] then return "No bet there" end
  if b.kind == "pass" and point then return "Locked until it wins or loses" end
  if b.kind == "come" then return "Locked until it wins or loses" end
end

-- every bet that comes down with this one (a line bet takes its odds along)
function C.removeWith(bets, id)
  local out = { id }
  for other in pairs(bets) do
    if base(C.bets[other]) == id then out[#out + 1] = other end
  end
  return out
end

-- The amount a chip adds. Place 6 and 8 pay 7 for every 6, so chips in
-- multiples of 5 add multiples of 6 there, and nothing is lost to rounding.
function C.step(id, chip)
  if (id == "place6" or id == "place8") and chip % 5 == 0 then return chip / 5 * 6 end
  return chip
end

-- true if the bet is waiting because there's no point
function C.isOff(id, point)
  local k = C.bets[id].kind
  return not point and (k == "place" or k == "hard" or k == "comeodds")
end

function C.isOneRoll(id) return ONCE[C.bets[id].kind] == true end

function C.draw(rng) return rng:int(6), rng:int(6) end

return C
