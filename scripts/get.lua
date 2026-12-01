-- Casino web installer for build @BUILD@ (version @VERSION@).
--   wget run <this file's address> <package> ...
-- It installs those packages, and updates any others on this computer, so
-- they always match. With no packages, it only updates what's installed.
-- Connect player drives only after it has started.

-- First of all: never run programs from a disk when this computer starts up.
settings.set("shell.allow_disk_startup", false)
if not settings.save() then error("Couldn't save settings. Nothing was installed.", 0) end

local BUILD, SIZE, HASH = @BUILD@, @SIZE@, "@SHA256@"
local URL = "https://github.com/@REPO@/releases/download/build-" .. BUILD .. "/casino.bundle"

local Sha = (function()
@SHA_LUA@
end)()

local function stop(msg) printError(msg) print("Nothing was changed.") end
local function pause() sleep(0) end

if _G.__casino_running then return stop("Exit the casino program on this computer first.") end
if not http then return stop("HTTP is off on this server, so use an install floppy.") end

print("Downloading casino build " .. BUILD .. "...")
local r, why = http.get({ url = URL, binary = true })
if not r then return stop("The download failed: " .. tostring(why) .. ". Try again, or use an install floppy.") end
local data = r.readAll() or ""
r.close()
if #data ~= SIZE then return stop(("The download is incomplete: %d of %d bytes. Try again."):format(#data, SIZE)) end
print("Checking it...")
if Sha.sha256(data, pause) ~= HASH then return stop("The download doesn't match this installer. Try again.") end

-- It's exactly the published bundle, so use the installer code inside it.
local n, start = data:match("^CASINO1 (%d+)\n()")
local pos, code = start + n, {}
for _, f in ipairs(textutils.unserializeJSON(data:sub(start, pos - 1)).files) do
  code[f.path] = { pos, pos + f.size - 1 }
  pos = pos + f.size
end
local function lib(path, ...)
  return assert(load(data:sub(code[path][1], code[path][2]), "@" .. path, "t", _ENV))(...)
end
local Bundle = lib("casino/lib/bundle.lua")
local Installer = lib("casino/lib/installer.lua")
local Boot = lib("casino/startup.lua", "lib")

local header, from = Bundle.parse(data)
if not header then return stop(from) end
if header.build ~= BUILD then return stop("That's the wrong build.") end

local names, picked = {}, {}
local function pick(name)
  if not picked[name] then
    picked[name] = true
    names[#names + 1] = name
  end
end
for _, name in ipairs({ ... }) do
  if not header.packages[name] then
    local all = {}
    for p in pairs(header.packages) do all[#all + 1] = p end
    table.sort(all)
    return stop(("There's no package called %s. Choose from: %s"):format(name, table.concat(all, ", ")))
  end
  pick(name)
end
Boot.finish() -- an interrupted update can change what's installed
local record = Boot.record()
for name in pairs(record and record.packages or {}) do pick(name) end
if #names == 0 then return stop("Say what to install: bank, atm, roulette, craps, blackjack or slots.") end
table.sort(names)
print("Installing: " .. table.concat(names, ", "))

local bodies, bad = Bundle.split(header, data, from, Boot.checksum, pause)
if not bodies then return stop(bad) end
local done, err = Installer.install({ header = header, bodies = bodies, names = names,
  Bundle = Bundle, Boot = Boot, startup = bodies["casino/startup.lua"] })
if not done then return stop(err) end
if Installer.report(done, Bundle) then Installer.next() end
