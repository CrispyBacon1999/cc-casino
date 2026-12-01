-- Plays many rounds of slot machines and shows what they pay back.
--   luajit sim/casino/slots_odds.lua [rounds] [machine ...]     (from the repo folder)
package.path = "./?.lua;/?.lua;" .. package.path
table.unpack = table.unpack or unpack
local S = require("casino.games.slots")

local args = { ... }
local rounds = tonumber(args[1]) or 1000000
local ids = { table.unpack(args, 2) }
if #ids == 0 then ids = { "cherry", "sevens", "thunder", "plains" } end

-- fast test numbers; the casino itself uses casino/lib/rng.lua
local rng = { int = function(_, n) return math.random(1, n) end }
function rng:shuffle(t)
  for i = #t, 2, -1 do
    local j = self:int(i)
    t[i], t[j] = t[j], t[i]
  end
  return t
end

math.randomseed(20261130)
for _, id in ipairs(ids) do
  local m = S.load(id)
  local coins, squares, hits, best, capped, steps = 0, 0, 0, 0, 0, 0
  local parts, says = {}, {}
  for _ = 1, rounds do
    local r = S.play(m, rng)
    coins, squares = coins + r.coins, squares + (r.coins / m.cost) ^ 2
    if r.coins > 0 then hits = hits + 1 end
    if r.steps[#r.steps].capped then capped = capped + 1 end
    best, steps = math.max(best, r.coins), math.max(steps, #r.steps)
    for _, st in ipairs(r.steps) do
      local key = st.kind .. (st.mode and "/" .. st.mode or "") .. (st.effect and "/" .. st.effect or "")
      parts[key] = (parts[key] or 0) + st.pay
      if st.say then says[st.say.name] = (says[st.say.name] or 0) + 1 end
    end
  end
  local back = coins / rounds / m.cost
  local sd = math.sqrt(squares / rounds - back ^ 2)
  print(("%s: pays back %.2f%% (+/- %.2f), wins 1 in %.2f"):format(m.name, back * 100, 196 * sd / math.sqrt(rounds), rounds / hits))
  print(("  biggest win %.1fx, hit the %dx maximum 1 in %s, most steps %d"):format(best / m.cost, m.maxWin,
    capped > 0 and ("%d"):format(rounds / capped) or "-", steps))
  for k, v in pairs(parts) do print(("  %-22s %6.2f%%"):format(k, v / rounds / m.cost * 100)) end
  for k, v in pairs(says) do print(("  %-22s 1 in %.0f"):format(k, rounds / v)) end
end
