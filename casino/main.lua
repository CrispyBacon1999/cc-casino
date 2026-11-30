-- Starts whatever this computer was set up as: bank, ATM or table.
package.path = "/?.lua;" .. package.path

local DATA = "/casino_data"

local function refuse(msg)
  printError(msg)
end

-- A floppy with a startup file could otherwise run its own code here on reboot.
if settings.get("shell.allow_disk_startup") ~= false then
  return refuse("Disk startup is on, which isn't safe here. Disconnect every disk drive players can reach, then run: casino/setup")
end
if fs.exists(DATA .. "/installing.dat") or fs.exists(DATA .. "/installing.dat.new") then
  return refuse("An update didn't finish. Run the install disk again: disk/install")
end

local version = dofile("/casino/version.lua")
if fs.exists(DATA .. "/installed.dat") then
  local f = fs.open(DATA .. "/installed.dat", "r")
  local inst = textutils.unserialize(f.readAll())
  f.close()
  if type(inst) ~= "table" then return refuse("Can't read the install record. Run the install disk again.") end
  for name, p in pairs(inst.packages) do
    if p.version ~= version then
      return refuse(("The %s package is version %s, but this computer needs %s. Update it with a new install disk."):format(name, p.version, version))
    end
  end
end

local Store = require("casino.lib.store")
local node = Store.load(DATA .. "/node.dat")
if not node then
  print("This computer isn't set up yet.")
  return shell.run("/casino/setup.lua")
end

local RUN = { bank = "casino.bank.console", atm = "casino.atm.ui", table = "casino.table.runtime" }
if not RUN[node.role] then return refuse("Unknown role: " .. tostring(node.role)) end

_G.__casino_running = true
local ok, err = xpcall(function()
  require("casino.lib.conf").create()
  require(RUN[node.role]).run(node)
end, function(e)
  e = tostring(e)
  return e:find("^HALT:") and e or debug.traceback(e, 2)
end)
_G.__casino_running = nil

term.redirect(term.native())
term.setBackgroundColor(colors.black)
term.setTextColor(colors.white)
if ok then
  term.clear()
  term.setCursorPos(1, 1)
  print("Casino stopped. Type reboot to start it again.")
  return
end

pcall(function()
  local f = fs.open(DATA .. "/crash.txt", "w") -- only the latest, so it can't fill the disk
  f.write(("%s (version %s)\n%s\n"):format(os.date("!%Y-%m-%d %H:%M:%S UTC"), version, err))
  f.close()
end)
term.clear()
term.setCursorPos(1, 1)
if err:find("^HALT:") then
  printError(err:sub(7))
  print("\nStopped to keep the money records safe. This needs an admin.")
else
  printError(err)
  print("\nRestarting in 10 seconds. (Saved to " .. DATA .. "/crash.txt)")
  sleep(10)
  os.reboot()
end
