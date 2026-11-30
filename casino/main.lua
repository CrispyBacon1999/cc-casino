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
-- startup.lua finishes updates. Starting by hand must never run a mix of files.
local Boot = assert(loadfile("/casino/startup.lua", "t", _ENV))("lib")
local okState, update = pcall(Boot.load)
if not okState then return refuse(tostring(update) .. ". This needs an admin.") end
if not Boot.canRun(update) then
  return refuse(update.phase == "stuck" and tostring(update.why) .. " This needs an admin."
    or "An update isn't finished. Type reboot to finish it.")
end
if fs.exists(DATA .. "/installing.dat") or fs.exists(DATA .. "/installing.dat.new") then
  return refuse("An update didn't finish. Type reboot, or run the installer again.")
end

local version, build = dofile("/casino/version.lua"), dofile("/casino/build.lua")
local okRecord, inst = pcall(Boot.record)
if not okRecord then return refuse("Can't read the install record. Run the installer again.") end
for name, p in pairs(inst and inst.packages or {}) do
  if p.version ~= version or p.build ~= build then
    return refuse(("The %s package is version %s%s, but this computer needs %s, build %d. Update it with the installer.")
      :format(name, p.version, p.build and ", build " .. p.build or "", version, build))
  end
end

local RUN = { bank = "casino.bank.console", atm = "casino.atm.ui", table = "casino.table.runtime" }
local needSetup, unknown = false, nil

_G.__casino_running = true
local ok, err = xpcall(function()
  local node = require("casino.lib.store").load(DATA .. "/node.dat")
  needSetup = not node
  unknown = node and not RUN[node.role] and tostring(node.role)
  if needSetup or unknown then return end
  require("casino.lib.conf").create()
  require(RUN[node.role]).run(node)
end, function(e)
  e = tostring(e)
  return e:find("^HALT:") and e or debug.traceback(e, 2)
end)
_G.__casino_running = nil

if ok and needSetup then
  print("This computer isn't set up yet.")
  return shell.run("/casino/setup.lua")
end
if unknown then return refuse("Unknown role: " .. unknown) end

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
  f.write(("%s (version %s, build %d)\n%s\n"):format(os.date("!%Y-%m-%d %H:%M:%S UTC"), version, build, err))
  f.close()
end)
term.clear()
term.setCursorPos(1, 1)
if err:find("^HALT:") then
  printError(err:sub(7))
  print("\nStopped to keep the money records safe. This needs an admin.")
else
  -- Only crashes count against a new build. A HALT never does: it can mean
  -- there's a problem with the money records, so it's never undone.
  pcall(Boot.crashed, err)
  printError(err)
  print("\nRestarting in 10 seconds. (Saved to " .. DATA .. "/crash.txt)")
  sleep(10)
  os.reboot()
end
