-- Choosing monitors, drives and inventories during setup, without typing names.
local P = require("casino.lib.prompt")

local D = {}

local SIDES = {}
for _, s in ipairs(redstone.getSides()) do SIDES[s] = true end

local function names(kind, taken)
  local out = {}
  for _, n in ipairs(peripheral.getNames()) do
    if peripheral.hasType(n, kind) and not (taken and taken[n]) then out[#out + 1] = n end
  end
  table.sort(out)
  return out
end

local function plain(m, scale)
  for i = 0, 15 do m.setPaletteColor(2 ^ i, term.nativePaletteColor(2 ^ i)) end
  m.setTextScale(scale)
  m.setBackgroundColor(colors.black)
  m.setTextColor(colors.yellow)
  m.clear()
end

-- Returns the monitor the admin touches; nil if they press Q.
function D.monitor(what, taken)
  print("Touch the monitor for: " .. what .. "  (Q = cancel)")
  local shown = {}
  local function show()
    for _, n in ipairs(names("monitor", taken)) do
      local m = peripheral.wrap(n)
      if m and m.isColor() and not shown[n] then
        shown[n] = true
        plain(m, 1)
        m.setCursorPos(1, 1)
        m.write("Touch me:")
        m.setCursorPos(1, 2)
        m.write(what)
      end
    end
    if next(shown) == nil then print("No free advanced monitor found. Connect one now.") end
  end
  show()
  local picked
  while not picked do
    local ev, a = os.pullEvent()
    if ev == "monitor_touch" and shown[a] then picked = a
    elseif ev == "peripheral" then show()
    elseif ev == "peripheral_detach" then shown[a] = nil
    elseif ev == "char" and a:lower() == "q" then break end
  end
  for n in pairs(shown) do
    pcall(function() plain(peripheral.wrap(n), 1) end)
  end
  if picked then print("  Using " .. picked) end
  return picked
end

-- Returns the drive the admin puts a floppy in; nil if they press Q.
function D.drive(what, taken)
  for _, n in ipairs(names("drive", taken)) do
    while peripheral.isPresent(n) and peripheral.call(n, "isDiskPresent") do
      print("Take the disk out of " .. n .. " first.")
      os.pullEvent("disk_eject")
    end
  end
  print("Put a floppy in the drive for: " .. what .. "  (Q = cancel)")
  while true do
    local ev, a = os.pullEvent()
    if ev == "disk" and peripheral.hasType(a, "drive") then
      if taken and taken[a] then
        print("  That drive is already used for something else.")
      else
        print("  Using " .. a .. ". You can take the floppy out.")
        return a
      end
    elseif ev == "char" and a:lower() == "q" then
      return nil
    end
  end
end

-- Returns an inventory on the wired network, chosen from a list.
function D.inventory(what, taken)
  while true do
    local list, labels = {}, {}
    for _, n in ipairs(names("inventory", taken)) do
      -- Inventories touching the computer can't be used: pushItems needs
      -- names that the other inventories on the network can see.
      if not SIDES[n] then
        local ok, items = pcall(peripheral.call, n, "list")
        local kinds, used = {}, 0
        for _, it in pairs(ok and items or {}) do
          used = used + 1
          if #kinds < 2 then kinds[#kinds + 1] = it.count .. " " .. it.name:gsub("^.*:", "") end
        end
        list[#list + 1] = n
        labels[#labels + 1] = n .. (used == 0 and " (empty)" or " (" .. table.concat(kinds, ", ") .. (used > 2 and ", ..." or "") .. ")")
      end
    end
    if #list > 0 then
      print("Which inventory is the " .. what .. "?")
      print("Not sure? Put an item in it, then press Enter to refresh.")
      local n = P.choose("Number (blank = refresh)", labels)
      if n then return list[n] end
    else
      print("No inventory found for the " .. what .. ". Connect it with a wired modem and right-click the modem to turn it on.")
    end
    if P.yes("Cancel?") then return nil end
  end
end

return D
