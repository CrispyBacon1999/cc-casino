-- Bonuses that any slot machine can use, in its `features` list.
-- A feature is a table with either or both of these:
--   change(round, step)   can change a spin's symbols before wins are counted
--   after(round, step)    can add more steps once a spin has been paid
-- Both run for every spin(), free spins included, so check step.mode.
-- casino/games/slots.lua has everything a round can do.
local S = require("casino.games.slots")

local F = {}

-- Free spins, which can win more free spins.
-- o: scatter, spins = { [3] = 8, ... } (the most matching scatters counts),
-- again (the same, for winning more; leave it out to turn that off),
-- max (the most free spins in one round), mult, strips (an otherStrips name)
function F.freeSpins(o)
  local function won(round, step, spins)
    local n = #S.find(round.m, step.final or step.grid, o.scatter)
    while n > 0 and not spins[n] do n = n - 1 end
    return n > 0 and spins[n] or 0
  end
  return { after = function(round, step)
    local st = round.data.freeSpins
    if step.mode == "free" then
      local more = math.min(o.again and won(round, step, o.again) or 0, o.max - st.given)
      if more > 0 then
        st.left, st.given = st.left + more, st.given + more
        round:say(step, "again", "+" .. more .. " SPINS")
      end
    elseif step.mode == "base" then
      local n = math.min(won(round, step, o.spins), o.max)
      if n == 0 then return end
      st = { left = n, given = n }
      round.data.freeSpins = st
      round:say(step, "free", n .. " FREE SPINS")
      while st.left > 0 and not round:over() do
        st.left = st.left - 1
        round:spin({ mode = "free", mult = o.mult, strips = o.strips, left = st.left })
      end
    end
  end }
end

-- Turns random cells into another symbol, usually a wild.
-- o: symbol, chance = { n, of } in normal spins, freeChance (the same, for free
-- spins), counts = { { n = 1, weight = 5 }, ... }, keep (symbols it never
-- changes, such as scatters), name (the effect)
function F.strike(o)
  return { change = function(round, step)
    local chance = step.mode == "free" and o.freeChance or o.chance
    if not round:chance(chance[1], chance[2]) then return end
    local free = {}
    for cell = 1, round.m.reels * round.m.rows do
      if not (o.keep .. o.symbol):find(S.at(round.m, step.grid, cell), 1, true) then free[#free + 1] = cell end
    end
    round.rng:shuffle(free)
    local cells = {}
    for i = 1, math.min(#free, round:choose(o.counts).n) do cells[i] = free[i] end
    if #cells > 0 then round:put(step, cells, o.symbol, o.name) end
  end }
end

-- When enough of these symbols land, they stay and the other cells spin again.
-- It goes on while more keep landing, then pays for the final grid (as well as
-- the first spin's wins).
-- o: symbols (every one that stays), need, max (the most respins), name, text
function F.holdAndRespin(o)
  return { after = function(round, step)
    if step.mode ~= "base" then return end
    local keep = S.find(round.m, step.final or step.grid, o.symbols)
    if #keep < o.need or #keep == round.m.reels * round.m.rows then return end
    round:say(step, o.name, o.text)
    local last
    for i = 1, o.max do
      local now = round:respin(last or step, keep, { left = o.max - i })
      if not now then break end
      last = now
      local found = S.find(round.m, now.grid, o.symbols)
      if #found == #keep then break end
      keep = found
      if #keep == round.m.reels * round.m.rows then break end
    end
    if last then round:scoreStep(last) end
  end }
end

-- Enough scatters let the player open boxes.
-- o: scatter, need, prizes, count, title, text
function F.pickBonus(o)
  return { after = function(round, step)
    if step.mode ~= "base" or #S.find(round.m, step.final or step.grid, o.scatter) < o.need then return end
    round:say(step, "bonus", o.text)
    round:pick(o.prizes, o.count, o.title)
  end }
end

return F
