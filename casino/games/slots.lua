-- Slot rules, shared by every machine: no screens, money or network.
-- A machine is one file in casino/slots/machines/ (casino/slots/README.md
-- explains the format). Its bonuses come from casino/slots/features.lua, or
-- from functions in its own file.
--
-- play() works out a whole round at once, bonuses included. It returns a list
-- of steps, which the table saves before showing any of them. The screen only
-- plays them back, so nothing that happens there can change what's paid.
--
-- Pays are in coins. A spin costs m.cost coins, and the player's bet level is
-- how many credits each coin is worth. Everything stays a whole number, so
-- payouts are never rounded.
--
-- Cells are numbered down each reel: 1 is reel 1's top row. A grid has one
-- string per reel, with one character per row.
local S = {}

S.MAX_STEPS = 60 -- so a round always ends, and its saved file stays small
S.LEVELS = { 1, 2, 3, 5, 10, 20, 25, 50, 100, 200, 250, 500, 1000, 2000, 2500, 5000, 10000 }

-- Each line has one digit per reel: the row it crosses, 1 at the top.
local LINES = {
  [3] = { "222", "111", "333", "123", "321" },
  [5] = { "22222", "11111", "33333", "12321", "32123", "11211", "33233", "21112", "23332", "21212",
    "23232", "12121", "32323", "12221", "32223", "22122", "22322", "11311", "33133", "13131" },
}

-- the first `count` standard lines for 3 rows
function S.lines(reels, count)
  local out = {}
  for i = 1, count do out[i] = assert(LINES[reels] and LINES[reels][i], "not that many lines") end
  return out
end

function S.cell(m, reel, row) return (reel - 1) * m.rows + row end
function S.at(m, grid, cell)
  local reel, row = math.floor((cell - 1) / m.rows) + 1, (cell - 1) % m.rows + 1
  return grid[reel]:sub(row, row)
end

-- every cell showing one of these symbols (a string of symbol characters)
function S.find(m, grid, symbols)
  local out = {}
  for cell = 1, m.reels * m.rows do
    if symbols:find(S.at(m, grid, cell), 1, true) then out[#out + 1] = cell end
  end
  return out
end

---------------------------------------------------------------- wins

-- Ways to win on one line. Each is a symbol or group, and which symbols count.
local function candidates(m, first)
  local def = m.symbols[first]
  if def.wild then
    return { { key = first, def = def, fits = function(s) return m.symbols[s].wild end } }
  elseif def.scatter then
    return {}
  end
  local out = { { key = first, def = def, fits = function(s) return s == first end } }
  local group = def.group
  if group then
    out[2] = { key = group, def = m.groups[group], fits = function(s) return m.symbols[s].group == group end }
  end
  return out
end

local function tryRun(syms, m, c, best)
  local mult = 1
  for n, s in ipairs(syms) do
    if not c.fits(s) then
      if not m.symbols[s].wild then break end
      mult = mult * (m.symbols[s].mult or 1) -- only wilds standing in for something multiply
    end
    local pay = (c.def.pays and c.def.pays[n] or 0) * mult
    if pay > 0 and (not best or pay > best.pay) then best = { sym = c.key, n = n, pay = pay } end
  end
  return best
end

-- The best win on one line, or nil. syms: the line's symbols, left to right.
function S.lineWin(m, syms)
  local best
  for _, c in ipairs(candidates(m, syms[1])) do best = tryRun(syms, m, c, best) end
  if m.symbols[syms[1]].wild then
    for _, s in ipairs(syms) do -- leading wilds can stand in for the first other symbol
      if not m.symbols[s].wild then
        for _, c in ipairs(candidates(m, s)) do best = tryRun(syms, m, c, best) end
        break
      end
    end
  end
  return best
end

-- Every way to pick one matching symbol from each reel, starting at the first.
local function waysWin(m, grid, key)
  local def, ways, cells, best = m.symbols[key], 1, {}, nil
  for reel = 1, m.reels do
    local found = 0
    for row = 1, m.rows do
      local s = grid[reel]:sub(row, row)
      local d = m.symbols[s]
      if s == key or d.wild then
        found = found + (s ~= key and d.mult or 1)
        cells[#cells + 1] = S.cell(m, reel, row)
      end
    end
    if found == 0 then break end
    ways = ways * found
    local pay = (def.pays[reel] or 0) * ways
    if pay > 0 and (not best or pay > best.pay) then
      best = { sym = key, n = reel, pay = pay, cells = { table.unpack(cells) } }
    end
  end
  return best
end

-- Every win on a grid: { sym, n, pay, cells, line }. sym can be a group's name.
function S.wins(m, grid)
  local out = {}
  if m.ways then
    for _, key in ipairs(m.order) do
      local def = m.symbols[key]
      if def.pays and not def.wild and not def.scatter then out[#out + 1] = waysWin(m, grid, key) end
    end
  else
    for i, line in ipairs(m.lines) do
      local syms, cells = {}, {}
      for reel = 1, m.reels do
        local row = tonumber(line:sub(reel, reel))
        syms[reel], cells[reel] = grid[reel]:sub(row, row), S.cell(m, reel, row)
      end
      local w = S.lineWin(m, syms)
      if w then
        for reel = m.reels, w.n + 1, -1 do cells[reel] = nil end
        w.line, w.cells = i, cells
        out[#out + 1] = w
      end
    end
  end
  for _, key in ipairs(m.order) do -- scatters pay anywhere
    local def = m.symbols[key]
    if def.scatter and def.pays then
      local cells = S.find(m, grid, key)
      local pay, n = 0, 0
      for count, p in pairs(def.pays) do
        if count <= #cells and count > n then pay, n = p, count end
      end
      if pay > 0 then out[#out + 1] = { sym = key, n = #cells, pay = pay, cells = cells } end
    end
  end
  return out
end

---------------------------------------------------------------- rounds

-- What bonuses use to add to a round. See casino/slots/README.md.
local Round = {}
Round.__index = Round

-- True once the round has reached its maximum win or step limit. Bonus loops
-- must check this, because spin(), respin(), pick() and award() then do
-- nothing and return nil.
function Round:over() return self.total >= self.max or #self.steps >= S.MAX_STEPS end

function Round:add(step, coins)
  step.pay = math.min(coins, self.max - self.total)
  self.total = self.total + step.pay
  step.total = self.total
  if self.total >= self.max then step.capped = true end
  self.steps[#self.steps + 1] = step
  return step
end

local function window(strip, stop, rows)
  local out = {}
  for row = 1, rows do
    local i = (stop + row - 2) % #strip + 1
    out[row] = strip:sub(i, i)
  end
  return table.concat(out)
end
S.window = window

local function score(self, step)
  step.wins = S.wins(self.m, step.final or step.grid)
  local coins = 0
  for _, w in ipairs(step.wins) do coins = coins + w.pay end
  return self:add(step, coins * step.mult)
end

-- Spin every reel.
-- o: mode ("base" if left out), mult (multiplies every win), strips (the name
-- of a set in m.otherStrips), left (free spins left, for the screen)
function Round:spin(o)
  if self:over() then return nil end
  o = o or {}
  local m = self.m
  local strips = o.strips and m.otherStrips[o.strips] or m.strips
  local step = { kind = "spin", mode = o.mode or "base", mult = o.mult or 1, strips = o.strips, left = o.left,
    stops = {}, grid = {} }
  for reel = 1, m.reels do
    local stop = self.rng:int(#strips[reel])
    step.stops[reel], step.grid[reel] = stop, window(strips[reel], stop, m.rows)
  end
  for _, f in ipairs(m.features or {}) do
    if f.change then f.change(self, step) end
  end
  score(self, step)
  for _, f in ipairs(m.features or {}) do
    if f.after and not self:over() then f.after(self, step) end
  end
  return step
end

-- Keep some cells from an earlier step and draw every other one again, each on
-- its own. This doesn't run the machine's features. Nothing is paid unless
-- o.pays is true; scoreStep() can pay for the final grid instead.
-- keep: a list of cells. o: mode, mult, pays, left
function Round:respin(from, keep, o)
  if self:over() then return nil end
  o = o or {}
  local m, held, grid = self.m, {}, {}
  for _, cell in ipairs(keep) do held[cell] = true end
  local old = from.final or from.grid
  for reel = 1, m.reels do
    local col = {}
    for row = 1, m.rows do
      local cell = S.cell(m, reel, row)
      if held[cell] then
        col[row] = S.at(m, old, cell)
      else
        local stop = self.rng:int(#m.strips[reel])
        col[row] = m.strips[reel]:sub(stop, stop)
      end
    end
    grid[reel] = table.concat(col)
  end
  local step = { kind = "respin", mode = o.mode or "respin", mult = o.mult or 1, left = o.left,
    held = { table.unpack(keep) }, grid = grid, wins = {} }
  if o.pays then return score(self, step) end
  return self:add(step, 0)
end

-- Pay for the last step's grid, if it hasn't been paid for yet.
function Round:scoreStep(step)
  assert(step == self.steps[#self.steps] and step.pay == 0 and #step.wins == 0, "can't pay for that step")
  table.remove(self.steps)
  return score(self, step)
end

-- Change some cells before wins are worked out. Only use this in a feature's
-- change(). The screen shows the reels landing first, then this change.
-- name: which effect and sound to use
function Round:put(step, cells, symbol, name)
  local m, set = self.m, {}
  for _, cell in ipairs(cells) do set[cell] = true end
  local grid = {}
  for reel = 1, m.reels do
    local col = {}
    for row = 1, m.rows do
      local cell = S.cell(m, reel, row)
      col[row] = set[cell] and symbol or S.at(m, step.final or step.grid, cell)
    end
    grid[reel] = table.concat(col)
  end
  step.final = grid
  step.changed = step.changed or {}
  for _, cell in ipairs(cells) do table.insert(step.changed, cell) end
  step.effect = name
end

-- Show a message after a step, such as "8 FREE SPINS". name picks its sound.
function Round:say(step, name, text)
  step.say = { name = name, text = text }
end

-- Let the player open `count` boxes. Each prize is a number of coins, or a
-- table with `coins` and anything else your feature needs. The prizes are
-- shuffled now, and each box the player touches opens the next one. That gives
-- exactly the same chances as hiding them behind the boxes first, and the
-- payout is already saved before the player chooses. Returns the prizes won.
function Round:pick(prizes, count, title)
  if self:over() then return nil end
  assert(#prizes <= 9, "there's only room for 9 boxes")
  assert(count >= 1 and count <= #prizes, "bad number of picks")
  local all = {}
  for i, p in ipairs(prizes) do all[i] = type(p) == "table" and p or { coins = p } end
  self.rng:shuffle(all)
  local won, coins = {}, 0
  for i = 1, count do
    won[i] = all[i]
    coins = coins + (all[i].coins or 0)
  end
  self:add({ kind = "pick", title = title, prizes = all, count = count }, coins)
  return won
end

-- Pay some coins for anything else, such as a bonus wheel. `show` is saved
-- with the step for the screen.
function Round:award(coins, show)
  if self:over() then return nil end
  return self:add({ kind = "award", show = show }, coins)
end

-- true `n` times out of `of`
function Round:chance(n, of) return self.rng:int(of) <= n end

-- one item from a list, where each item's `weight` is how likely it is
function Round:choose(list)
  local sum = 0
  for _, v in ipairs(list) do sum = sum + v.weight end
  local at = self.rng:int(sum)
  for _, v in ipairs(list) do
    at = at - v.weight
    if at <= 0 then return v end
  end
end

-- Play a whole round. Returns { machine, coins, steps }; everything in it can
-- be saved. maxCoins is the limit the bet was approved with. Normally that's
-- this machine's own limit, but its file could have changed since then.
function S.play(m, rng, maxCoins)
  local round = setmetatable({ m = m, rng = rng, steps = {}, total = 0,
    max = math.min(m.maxWin * m.cost, maxCoins or math.huge), data = {} }, Round) -- data: for features to use while the round is worked out
  round:spin()
  return { machine = m.id, coins = round.total, steps = round.steps }
end

---------------------------------------------------------------- money

function S.bet(m, level) return m.cost * level end
function S.payout(result, level) return result.coins * level end

-- The most the house could lose. It's the same for every spin at this bet, so
-- it can't give away the result.
function S.risk(m, level) return (m.maxWin - 1) * m.cost * level end

-- the bet levels allowed by a table's limits (there may be none)
function S.levels(m, min, max)
  local out = {}
  for _, level in ipairs(S.LEVELS) do
    local bet = S.bet(m, level)
    if bet >= min and bet <= max then out[#out + 1] = level end
  end
  return out
end

-- nil if a bet level is allowed, otherwise the reason
function S.check(m, level, min, max)
  local known = false
  for _, l in ipairs(S.LEVELS) do known = known or l == level end
  if not known then return "Bad bet" end
  if S.bet(m, level) < min then return "Minimum bet is " .. min end
  if S.bet(m, level) > max then return "Maximum bet is " .. max end
end

---------------------------------------------------------------- machine files

local function whole(n, min) return type(n) == "number" and n % 1 == 0 and n >= min end

local function checkPays(m, what, pays)
  for n, coins in pairs(pays or {}) do
    if not whole(n, 1) or not whole(coins, 1) then return what .. ": pays must be whole numbers" end
    if n > m.reels * m.rows then return what .. ": pays for more symbols than there are cells" end
  end
end

local function checkStrips(m, strips)
  if type(strips) ~= "table" or #strips ~= m.reels then return "there must be one strip per reel" end
  for reel, strip in ipairs(strips) do
    if #strip < m.rows then return "strip " .. reel .. " is too short" end
    for s in strip:gmatch(".") do
      if not m.symbols[s] then return ("strip %d has an unknown symbol: %s"):format(reel, s) end
    end
  end
end

-- What's wrong with a machine file, or nil.
function S.problem(m)
  if type(m) ~= "table" then return "it doesn't return a table" end
  if type(m.name) ~= "string" or type(m.title) ~= "string" then return "name and title are needed" end
  for _, k in ipairs({ "reels", "rows", "cost" }) do
    if not whole(m[k], 1) then return k .. " must be a whole number" end
  end
  if not whole(m.maxWin, 2) then return "maxWin must be a whole number, 2 or more" end
  if m.reels > 5 or m.rows > 4 then return "there's only room for 5 reels and 4 rows" end
  local listed = {}
  for _, key in ipairs(m.order or {}) do
    if listed[key] then return "order lists " .. key .. " twice" end
    if not m.symbols[key] then return "order lists an unknown symbol: " .. key end
    listed[key] = true
  end
  for key, def in pairs(m.symbols) do
    if #key ~= 1 then return "symbols must be one character: " .. key end
    if not listed[key] then return "order doesn't list " .. key end
    if def.wild and def.scatter then return key .. " can't be both wild and scatter" end
    if def.wild and def.pays and m.ways then return "a wild can't have its own pays with ways" end
    if def.mult and not (def.wild and whole(def.mult, 1)) then return key .. ": mult is only for wilds, and must be whole" end
    if def.group and not (m.groups and m.groups[def.group]) then return key .. " is in an unknown group" end
    if def.group and m.ways then return "groups don't work with ways" end
    local bad = checkPays(m, key, def.pays)
    if bad then return bad end
  end
  for key, def in pairs(m.groups or {}) do
    local bad = checkPays(m, key, def.pays)
    if bad then return bad end
  end
  if (m.ways and true or false) == (m.lines ~= nil) then return "use either lines or ways" end
  for i, line in ipairs(m.lines or {}) do
    if #line ~= m.reels then return "line " .. i .. " must have one digit per reel" end
    for row in line:gmatch(".") do
      local n = tonumber(row)
      if not n or n < 1 or n > m.rows then return "line " .. i .. " crosses a row that isn't there" end
    end
  end
  if m.lines and #m.lines == 0 then return "there are no lines" end
  local bad = checkStrips(m, m.strips)
  if bad then return bad end
  for name, strips in pairs(m.otherStrips or {}) do
    bad = checkStrips(m, strips)
    if bad then return name .. ": " .. bad end
  end
end

-- Load a machine by its file name.
function S.load(id)
  assert(type(id) == "string" and id:find("^%w+$"), "bad machine name")
  local m = require("casino.slots.machines." .. id)
  local bad = S.problem(m)
  if bad then error("Slot machine " .. id .. ": " .. bad, 0) end
  m.id = id
  return m
end

-- the machines on this computer, by file name
function S.installed()
  local out = {}
  for _, f in ipairs(fs.list("/casino/slots/machines")) do
    out[#out + 1] = f:match("^(%w+)%.lua$")
  end
  table.sort(out)
  return out
end

return S
