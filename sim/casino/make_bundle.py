#!/usr/bin/env python3
"""Make dist/casino-setup.lua: one file to drag onto the disk-making computer.

It holds every casino program file, without indentation or comment lines (as
on the install disks), so it fits in one transfer. Running it in game unpacks them, then helps
make the install disks. Run this again after any casino change, from the repo
root:  python3 sim/casino/make_bundle.py
"""
import glob, os, re, sys

sys.path.insert(0, "scripts")
from release import slim

LIMIT = 512 * 1024  # the most CC:Tweaked accepts in one transfer

files = sorted(glob.glob("casino/**/*.lua", recursive=True))
files = [f for f in files if f != "casino/config.lua"]  # never anyone's settings
# scripts/release.py passes the build number; a build made by hand is always 0
BUILD = int(sys.argv[1]) if len(sys.argv) > 1 else 0
version = re.search(r'return "([^"]+)"', open("casino/version.lua").read()).group(1)

def quote(b):
    assert b"\r" not in b
    n = 1
    while b"]" + b"=" * n + b"]" in b or b.endswith(b"]" + b"=" * n):
        n += 1
    eq = b"=" * n
    return b"[" + eq + b"[\n" + b + b"]" + eq + b"]"  # Lua skips the first newline

HEAD = """-- Casino %s: unpacks the casino's files, then makes the install disks.
-- Use it on a separate disk-making computer, not one that runs the casino.
-- Made by sim/casino/make_bundle.py. Don't edit it by hand.
local files = {}
"""

TAIL = """
local me = "/" .. shell.getRunningProgram()
if _G.__casino_running or fs.exists("/casino_data") then
  printError("This computer runs the casino. Use a separate computer to make disks.")
  return
end

local paths, need = {}, 0
for path, body in pairs(files) do
  paths[#paths + 1] = path
  local old = fs.exists("/" .. path) and fs.getSize("/" .. path) or 0
  need = need + math.max(#body, 500) - old
end
table.sort(paths)
local free = fs.getFreeSpace("/")
if free ~= "unlimited" and free < need + 5000 then
  printError(("This needs %d more bytes, but only %d are free. Use an empty computer."):format(need, free))
  return
end
for _, path in ipairs(paths) do
  local f = fs.open("/" .. path, "wb")
  if not f then printError("Couldn't write /" .. path) return end
  f.write(files[path])
  f.close()
  f = fs.open("/" .. path, "rb")
  local same = f.readAll() == files[path]
  f.close()
  if not same then printError("Copy check failed: /" .. path .. ". Run this again.") return end
end
fs.delete(me) -- everything is copied and checked, so free up its space
print(("Unpacked %d files."):format(#paths))

package.path = "/?.lua;" .. package.path
local Manifest = require("casino.manifest")

-- true if the disk holds this package, at this version, with all its files
local function isMade(mount, pkg)
  if not mount then return false end
  for _, name in ipairs({ "files.dat", "archive.lua", "install.lua", "package.dat" }) do
    if not fs.exists(fs.combine(mount, name)) then return false end
  end
  local f = fs.open(fs.combine(mount, "package.dat"), "r")
  local info = textutils.unserialize(f.readAll())
  f.close()
  return type(info) == "table" and info.package == pkg and info.version == Manifest.version
end

for _, pkg in ipairs({ "bank", "atm", "roulette", "craps", "blackjack", "slots" }) do
  local title = Manifest.packages[pkg].title
  local made = false
  while not made do
    print()
    write(title .. " disk: put in ONE blank floppy, then press Enter (S = skip) ")
    if read():lower():sub(1, 1) == "s" then break end
    shell.run("/casino/mkdisk.lua", pkg)
    peripheral.find("drive", function(_, d)
      if isMade(d.getMountPath(), pkg) then made = true end
      return false
    end)
    if made then print("Take it out.") else print("Not made. Try again, or skip it.") end
  end
end
print()
print("Done. To make more disks later: casino/mkdisk <package>")
"""

out = (HEAD % version).encode()
for f in files:
    body = open(f, "rb").read()
    if f == "casino/build.lua":
        body = body.replace(b"return 0", b"return %d" % BUILD)
    body = slim(f, body)
    assert slim(f, body) == body, f  # mkdisk does this again, so disks come out the same
    out += b'files["' + f.encode() + b'"] = ' + quote(body) + b"\n"
out += TAIL.encode()
assert len(out) < LIMIT, "too big to drag in: %d bytes" % len(out)
os.makedirs("dist", exist_ok=True)
open("dist/casino-setup.lua", "wb").write(out)
print("dist/casino-setup.lua: version %s, %d files, %d of %d bytes" % (version, len(files), len(out), LIMIT))
