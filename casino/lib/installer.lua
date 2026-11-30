-- The part of installing that's the same for floppies (install.lua) and the
-- web installer (get.lua). Both run this from their own copy, with their own
-- Bundle and Boot, so nothing has to be installed first.
local Installer = {}

-- Before doing anything else: a player's floppy must never run when this
-- computer starts.
function Installer.secure()
  settings.set("shell.allow_disk_startup", false)
  if not settings.save() then error("Couldn't save settings. Nothing was installed.", 0) end
end

-- Is this /startup.lua one of ours, with nothing added? Version 0.8.0's only
-- ran main.lua. Later ones start with their version.
function Installer.isOurs(s)
  return s:gsub("%-%-[^\n]*", ""):gsub("%s", "") == 'shell.run("/casino/main.lua")'
    or s:find("^local STARTUP = %d+") ~= nil
end

local MARKER = "/casino_data/installing.dat"

-- o: header, bodies, names (packages to install), Bundle, Boot, startup (the
-- new /startup.lua). Returns the new install record, or nil and why nothing
-- was changed. Run it again if it's interrupted.
function Installer.install(o)
  local Bundle, Boot = o.Bundle, o.Boot
  if _G.__casino_running then return nil, "Exit the casino program on this computer first." end

  -- finish or undo an interrupted update first
  local s = Boot.finish()
  if not Boot.canRun(s) and s.phase ~= "stuck" then return nil, s.why end
  if s and s.phase == "stuck" then
    return nil, "An update is stuck, so this needs an admin: " .. tostring(s.why)
  end

  -- Version 0.8.0 and older replaced files without a saved plan, so only the
  -- same package can finish one of their updates.
  local marker = Boot.readAll(MARKER) or Boot.readAll(MARKER .. ".new")
  marker = marker and textutils.unserialize(marker)
  if marker then
    local found = false
    for _, name in ipairs(o.names) do found = found or name == marker.package end
    if not found or Bundle.newer({ version = marker.version }, o.header) then
      return nil, ("First finish the interrupted update with the %s package, version %s or newer.")
        :format(tostring(marker.package), tostring(marker.version))
    end
  end

  local record = Boot.record()
  local plan, why = Bundle.plan(o.header, record, o.names)
  if not plan then return nil, why end
  local staged, full = Bundle.stage(plan, o.bodies, Boot, "install", "staged")
  if not staged then return nil, full end

  -- startup.lua goes first, so if this stops partway, a restart finishes it
  local current = Boot.readAll("/startup.lua")
  if current ~= o.startup then
    local ok = true
    if current and not Installer.isOurs(current) then
      print("This computer already has a /startup.lua.")
      write("Replace it, so the casino starts by itself? (y/n) ")
      ok = read():lower():sub(1, 1) == "y"
    end
    if ok then
      Boot.replace("/startup.lua", o.startup)
    else
      print("Kept it. To start the casino yourself, run: casino/main")
      print("Remote updates won't work on this computer.")
    end
  end

  staged.phase = "ready"
  Boot.save(staged)
  s = Boot.finish()
  if s then return nil, "The update couldn't finish: " .. tostring(s.why) end
  for _, path in ipairs(plan.remove) do print("Removed old file: /" .. path) end
  print(("Installed %d files."):format(#plan.files))
  return plan.record
end

-- After installing: say what's left to do. Returns true if every package on
-- this computer matches.
function Installer.report(record, Bundle)
  local behind = Bundle.behind(record)
  if #behind == 0 then return true end
  printError("Also update: " .. table.concat(behind, ", "))
  print("The casino won't start until every package is version " .. record.version
    .. (record.build and record.build > 0 and ", build " .. record.build or "") .. ".")
  return false
end

function Installer.next()
  if fs.exists("/casino_data/node.dat") then
    print("Update finished. Type reboot to start the casino.")
  else
    shell.run("/casino/setup.lua")
  end
end

return Installer
