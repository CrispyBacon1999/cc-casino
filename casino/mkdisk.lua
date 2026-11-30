-- Make an install floppy:  casino/mkdisk <package>
-- Copies only the files listed for that package, plus the installer. It never
-- copies keys, saved data or config.lua (only config.default.lua).
package.path = "/?.lua;" .. package.path
local Manifest = require("casino.manifest")
local Store = require("casino.lib.store")
local Archive = require("casino.archive")

local pkgName, yes = ...
local pkg = Manifest.packages[pkgName or ""]
if not pkg then
  print("Usage: casino/mkdisk <package>")
  local names = {}
  for n in pairs(Manifest.packages) do names[#names + 1] = n end
  table.sort(names)
  print("Packages: " .. table.concat(names, ", "))
  return
end

local function ask(q)
  if yes == "--yes" then return true end
  write(q .. " (y/n) ")
  return read():lower():sub(1, 1) == "y"
end

local drives = { peripheral.find("drive", function(_, d) return d.isDiskPresent() end) }
if #drives ~= 1 then
  printError(#drives == 0 and "Put a floppy in a disk drive first." or "Leave a disk in only one drive.")
  return
end
local drive = drives[1]
local mount = drive.getMountPath()
if not mount or not drive.getDiskID() then printError("That isn't a floppy disk.") return end

-- read and check everything before touching the disk
local DISK_SIZE = 125000 -- CC's default floppy size
local info = { package = pkgName, role = pkg.role, title = pkg.title, version = Manifest.version, build = Manifest.build,
  data = pkg.data, reads = pkg.reads, files = {} }
local copy, used, bodies = {}, 0, {}
for _, path in ipairs(Manifest.files(pkgName)) do
  if not fs.exists("/" .. path) then printError("Missing file: /" .. path) return end
  local body = Manifest.pack(path, Store.readAll("/" .. path))
  local ok, err = load(body, "@" .. path, "t", {}) -- check it still compiles
  if not ok then printError("Can't make the disk: " .. tostring(err)) return end
  info.files[#info.files + 1] = { path = path, size = #body, sum = Store.checksum(body) }
  bodies[#bodies + 1] = body
end
local all = table.concat(bodies)
copy["files.dat"] = Archive.pack(all) -- every file, one after another
if Archive.unpack(copy["files.dat"]) ~= all then printError("Can't make the disk: the compression check failed.") return end
copy["archive.lua"] = Store.readAll("/casino/archive.lua")
copy["install.lua"] = Store.readAll("/casino/install.lua")
copy["package.dat"] = textutils.serialize(info)
for _, body in pairs(copy) do used = used + math.max(#body, 500) end -- CC counts at least 500 bytes a file

local capacity = fs.getCapacity(mount) or DISK_SIZE
if used > capacity then
  printError(("The %s package needs %d bytes, but this disk holds %d."):format(pkgName, used, capacity))
  return
end

local label, existing = drive.getDiskLabel(), fs.list(mount)
if label and label:find("^Casino Card") then
  printError("WARNING: this is a player's card: " .. label)
  print("If you reuse it, that player loses their card. Their money stays in the bank.")
  if not ask("Really turn this card into an install disk?") then return end
elseif label or #existing > 0 then
  print(("This disk has %d files%s."):format(#existing, label and (", label: " .. label) or ""))
  if not ask("Erase it?") then return end
end

for _, f in ipairs(existing) do fs.delete(fs.combine(mount, f)) end
for path, body in pairs(copy) do
  local to = fs.combine(mount, path)
  Store.writeAll(to, body)
  if Store.readAll(to) ~= body then printError("Copy check failed: " .. path) return end
end
drive.setDiskLabel("Casino Install: " .. pkg.title)
print(("Made the %s install disk (version %s)."):format(pkg.title, Manifest.version))
print(("%d files, %d of %d bytes used."):format(#info.files, used, capacity))
print("On the new computer, run: disk/install")
