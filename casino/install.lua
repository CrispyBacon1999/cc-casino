-- Casino installer. Runs from an install floppy:  disk/install
-- Run it again with a newer disk to update. Keys, saved data and config stay.

-- First of all: never run programs from a disk when this computer starts up.
settings.set("shell.allow_disk_startup", false)
if not settings.save() then error("Couldn't save settings. Nothing was installed.", 0) end

local DATA = "/casino_data"
local INSTALLED, MARKER = DATA .. "/installed.dat", DATA .. "/installing.dat"
local here = fs.getDir(shell.getRunningProgram())

local function readAll(path)
  local f = fs.open(path, "rb")
  if not f then return nil end
  local s = f.readAll() or ""
  f.close()
  return s
end

local function writeAll(path, s)
  local f = fs.open(path, "wb")
  if not f then error("Can't write " .. path, 0) end
  f.write(s)
  f.close()
  if readAll(path) ~= s then error("Copy check failed: " .. path, 0) end
end

local function loadTable(path)
  local s = readAll(path) or readAll(path .. ".new")
  return s and textutils.unserialize(s)
end

local function saveTable(path, t)
  writeAll(path .. ".new", textutils.serialize(t))
  if fs.exists(path) then fs.delete(path) end
  fs.move(path .. ".new", path)
end

-- the same checksum as casino/lib/store.lua
local function checksum(s)
  local a, b = 1, 0
  for i = 1, #s, 64 do
    local t = { s:byte(i, i + 63) }
    for j = 1, #t do a = a + t[j]; b = b + a end
    a, b = a % 65521, b % 65521
  end
  return ("%04x%04x"):format(b, a)
end

local function newer(a, b) -- is version a newer than b?
  local x, y = {}, {}
  for n in a:gmatch("%d+") do x[#x + 1] = tonumber(n) end
  for n in b:gmatch("%d+") do y[#y + 1] = tonumber(n) end
  for i = 1, math.max(#x, #y) do
    if (x[i] or 0) ~= (y[i] or 0) then return (x[i] or 0) > (y[i] or 0) end
  end
  return false
end

local function stop(msg) printError(msg) print("Nothing was changed.") end

if _G.__casino_running then return stop("Exit the casino program on this computer first.") end

---------------------------------------------------------------- checks

local pkg = loadTable(fs.combine(here, "package.dat"))
if type(pkg) ~= "table" then return stop("This isn't a complete install disk. Make it again.") end
print(("%s package, version %s"):format(pkg.title, pkg.version))

-- files.dat holds every file, one after another, in the order listed
local packed = readAll(fs.combine(here, "files.dat"))
local okArchive, Archive = pcall(dofile, "/" .. fs.combine(here, "archive.lua"))
local okAll, all = pcall(function() return packed and Archive.unpack(packed) end)
if not okArchive or not okAll or not all then
  return stop("The files on this disk are damaged or missing. Make the disk again.")
end

local bodies, need, pos = {}, 5000, 1
for _, f in ipairs(pkg.files) do
  if f.path:find("..", 1, true) or f.path:find("^/") then return stop("Bad file name on this disk: " .. f.path) end
  local s = all:sub(pos, pos + f.size - 1)
  pos = pos + f.size
  if #s ~= f.size or checksum(s) ~= f.sum then
    return stop("Damaged or missing on this disk: " .. f.path .. ". Make the disk again.")
  end
  bodies[f.path] = s
  need = need + math.max(#s, 500) + 500
end
if pos ~= #all + 1 then return stop("The files on this disk don't match its list. Make the disk again.") end

local inst = loadTable(INSTALLED) or { packages = {} }
local marker = loadTable(MARKER)
if inst.role and inst.role ~= pkg.role then
  return stop(("This computer is set up as: %s. Use a different computer for: %s."):format(inst.role, pkg.role))
end
if inst.version and newer(inst.version, pkg.version) then
  return stop(("Version %s is already installed. Make a new disk."):format(inst.version))
end
if marker and (marker.package ~= pkg.package or newer(marker.version, pkg.version)) then
  return stop(("First finish the interrupted update with the %s disk, version %s or newer."):format(marker.package, marker.version))
end

-- clean up after an interrupted copy, then check the space
for _, f in ipairs(pkg.files) do
  if fs.exists("/" .. f.path .. ".inst") then fs.delete("/" .. f.path .. ".inst") end
end
local free = fs.getFreeSpace("/")
if type(free) == "number" and free < need then
  return stop(("Not enough space: needs %d bytes, %d free."):format(need, free))
end

---------------------------------------------------------------- copy, then swap

fs.makeDir(DATA)
local swap = {}
for _, f in ipairs(pkg.files) do
  writeAll("/" .. f.path .. ".inst", bodies[f.path])
  swap[#swap + 1] = f.path
end

-- While this marker exists the casino won't start, so it can never run a mix
-- of old and new files. Running this installer again finishes the job.
saveTable(MARKER, { package = pkg.package, version = pkg.version })
for _, path in ipairs(swap) do
  if fs.exists("/" .. path) then fs.delete("/" .. path) end
  fs.move("/" .. path .. ".inst", "/" .. path)
end

-- remove program files that no installed package uses any more
local used = {}
for _, f in ipairs(pkg.files) do used[f.path] = true end
for name, p in pairs(inst.packages) do
  if name ~= pkg.package then
    for _, path in ipairs(p.files) do used[path] = true end
  end
end
local old = inst.packages[pkg.package]
for _, path in ipairs(old and old.files or {}) do
  if not used[path] and path ~= "casino/config.lua" and path:find("^casino/") and fs.exists("/" .. path) then
    fs.delete("/" .. path)
    print("Removed old file: /" .. path)
  end
end

local paths = {}
for i, f in ipairs(pkg.files) do paths[i] = f.path end
inst.role, inst.version = pkg.role, pkg.version
inst.packages[pkg.package] = { version = pkg.version, files = paths }
saveTable(INSTALLED, inst)
fs.delete(MARKER)
print(("Installed %d files."):format(#paths))

---------------------------------------------------------------- finish

local boot = readAll("/casino/startup.lua")
local current = readAll("/startup.lua")
if current ~= boot then
  local ok = true
  if current then
    print("This computer already has a /startup.lua.")
    write("Replace it, so the casino starts by itself? (y/n) ")
    ok = read():lower():sub(1, 1) == "y"
  end
  if ok then
    writeAll("/startup.lua.inst", boot)
    if current then fs.delete("/startup.lua") end
    fs.move("/startup.lua.inst", "/startup.lua")
  else
    print("Kept it. To start the casino yourself, run: casino/main")
  end
end

local behind = {}
for name, p in pairs(inst.packages) do
  if p.version ~= pkg.version then behind[#behind + 1] = name end
end
if #behind > 0 then
  table.sort(behind)
  printError("Also update: " .. table.concat(behind, ", "))
  print("The casino won't start until every package is version " .. pkg.version .. ".")
end

print("Now take out the install disk.")
while fs.exists(fs.combine(here, "package.dat")) do sleep(0.5) end
if #behind > 0 then return end
if fs.exists(DATA .. "/node.dat") then
  print("Update finished. Type reboot to start the casino.")
else
  shell.run("/casino/setup.lua")
end
