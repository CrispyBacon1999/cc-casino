-- Casino installer. Runs from an install floppy:  disk/install
-- Run it again with a newer disk to update. Keys, saved data and config stay.

-- First of all: never run programs from a disk when this computer starts up.
settings.set("shell.allow_disk_startup", false)
if not settings.save() then error("Couldn't save settings. Nothing was installed.", 0) end

local here = fs.getDir(shell.getRunningProgram())

local function readAll(path)
  local f = fs.open(path, "rb")
  if not f then return nil end
  local s = f.readAll() or ""
  f.close()
  return s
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

local function stop(msg) printError(msg) print("Nothing was changed.") end

if _G.__casino_running then return stop("Exit the casino program on this computer first.") end

---------------------------------------------------------------- check the disk

local info = readAll(fs.combine(here, "package.dat"))
local pkg = info and textutils.unserialize(info)
if type(pkg) ~= "table" then return stop("This isn't a complete install disk. Make it again.") end
print(("%s package, version %s%s"):format(pkg.title, pkg.version,
  pkg.build and pkg.build > 0 and ", build " .. pkg.build or ""))

-- files.dat holds every file, one after another, in the order listed
local packed = readAll(fs.combine(here, "files.dat"))
local okArchive, Archive = pcall(dofile, "/" .. fs.combine(here, "archive.lua"))
local okAll, all = pcall(function() return packed and Archive.unpack(packed) end)
if not okArchive or not okAll or not all then
  return stop("The files on this disk are damaged or missing. Make the disk again.")
end

local bodies, paths, pos = {}, {}, 1
for i, f in ipairs(pkg.files) do
  if f.path:find("..", 1, true) or not f.path:find("^casino/") then return stop("Bad file name on this disk: " .. f.path) end
  local s = all:sub(pos, pos + f.size - 1)
  pos = pos + f.size
  if #s ~= f.size or checksum(s) ~= f.sum then
    return stop("Damaged or missing on this disk: " .. f.path .. ". Make the disk again.")
  end
  bodies[f.path], paths[i] = s, f.path
end
if pos ~= #all + 1 then return stop("The files on this disk don't match its list. Make the disk again.") end

---------------------------------------------------------------- install

-- the disk's own copies, which were just checked
local function lib(path, ...)
  return assert(load(bodies[path], "@" .. path, "t", _ENV))(...)
end
local Bundle = lib("casino/lib/bundle.lua")
local Installer = lib("casino/lib/installer.lua")

local header = { version = pkg.version, build = pkg.build, files = pkg.files, packages = {
  [pkg.package] = { role = pkg.role, title = pkg.title, data = pkg.data, reads = pkg.reads, files = paths } } }
local bad = Bundle.problem(header)
if bad then return stop(bad .. " Make the disk again.") end

local record, why = Installer.install({ header = header, bodies = bodies, names = { pkg.package },
  Bundle = Bundle, Boot = lib("casino/startup.lua", "lib"), startup = bodies["casino/startup.lua"] })
if not record then return stop(why) end
local all_ok = Installer.report(record, Bundle)

print("Now take out the install disk.")
while fs.exists(fs.combine(here, "package.dat")) do sleep(0.5) end
if all_ok then Installer.next() end
