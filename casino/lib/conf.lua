-- Settings: /casino/config.lua on top of /casino/config.default.lua.
local Conf = {}

local DEFAULT, MINE = "/casino/config.default.lua", "/casino/config.lua"

local function loadTable(path)
  local fn, err = loadfile(path, "t", {}) -- plain values only, no API access
  if not fn then error("HALT: " .. path .. ": " .. tostring(err), 0) end
  local ok, t = pcall(fn)
  if not ok or type(t) ~= "table" then error("HALT: " .. path .. " must return a table of settings", 0) end
  return t
end

-- Make config.lua the first time. Returns true if it was made just now.
function Conf.create()
  if fs.exists(MINE) then return false end
  local f = fs.open(DEFAULT, "r")
  local s = f.readAll()
  f.close()
  -- swap the "don't edit" header for one that fits this copy
  s = "-- This computer's casino settings. Updates never change this file.\n" ..
    "-- Anything left out uses the value in /casino/config.default.lua.\n" .. s:match("\n(return .*)$")
  f = fs.open(MINE .. ".new", "w")
  f.write(s)
  f.close()
  fs.move(MINE .. ".new", MINE)
  return true
end

function Conf.checkCurrency(list)
  if type(list) ~= "table" or #list == 0 then return "currency needs at least one item" end
  local seen = {}
  for i, c in ipairs(list) do
    if type(c) ~= "table" or type(c.item) ~= "string" or not c.item:find("^[%w_%-%.]+:[%w_%-%./]+$") then
      return "currency item " .. i .. " needs an item ID like minecraft:diamond"
    end
    if type(c.value) ~= "number" or c.value % 1 ~= 0 or c.value < 1 or c.value > 1e6 then
      return c.item .. " needs a whole-number value from 1 to 1000000"
    end
    if seen[c.item] then return c.item .. " is listed twice" end
    seen[c.item] = true
  end
end

function Conf.checkTables(t)
  if type(t.chips) ~= "table" or #t.chips ~= 5 then return "chips needs exactly 5 values" end
  for i, v in ipairs(t.chips) do
    if type(v) ~= "number" or v % 1 ~= 0 or v < 1 or v > 1e9 then return "chips must be whole numbers, 1 or more" end
    if i > 1 and v <= t.chips[i - 1] then return "chips must go from smallest to largest" end
  end
  local function range(key, min, max)
    local v = t[key]
    if type(v) ~= "number" or not (v >= min and v <= max) then return ("%s must be %d to %d"):format(key, min, max) end
  end
  if type(t.sounds) ~= "table" then return "sounds must be a list of true/false settings" end
  return range("bettingTime", 10, 300) or range("confirmTime", 5, 60)
end

function Conf.load()
  local t = loadTable(DEFAULT)
  if fs.exists(MINE) then
    for k, v in pairs(loadTable(MINE)) do t[k] = v end
  end
  local err = Conf.checkCurrency(t.currency) or Conf.checkTables(t)
  if err then error("HALT: " .. MINE .. ": " .. err, 0) end
  return t
end

return Conf
