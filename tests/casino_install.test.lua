-- The file list, FILES.md, mkdisk and the installer. Disks and new computers
-- are folders here: each program runs with its file access redirected.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Manifest = require("casino.manifest")
local Store = require("casino.lib.store")
local Archive = require("casino.archive")
local T = ccunit

local function put(path, s) local f = fs.open(path, "wb"); f.write(s); f.close() end
local function get(path) return fs.exists(path) and Store.readAll(path) or nil end

-- run a program; opts.fs replaces fs functions, opts.answers feeds read()
local out
local function program(path, opts, ...)
  out = {}
  local function say(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
    out[#out + 1] = table.concat(t, " ")
  end
  local answers = opts.answers or {}
  local env = setmetatable({ print = say, write = say, printError = say, fs = opts.fs or fs,
    peripheral = opts.peripheral or peripheral, settings = opts.settings or settings,
    shell = opts.shell or shell, sleep = opts.sleep or sleep, require = require, package = package,
    read = function() return table.remove(answers, 1) or "n" end }, { __index = _ENV })
  local fn = assert(loadfile(path, "t", env))
  local ok, err = pcall(fn, ...)
  return ok, err, table.concat(out, "\n")
end

---------------------------------------------------------------- file list

T.test("every listed file exists, and nothing private or development-only is listed", function()
  for name in pairs(Manifest.packages) do
    local seen = {}
    for _, f in ipairs(Manifest.files(name)) do
      T.truthy(fs.exists("/" .. f), name .. " needs missing file " .. f)
      T.eq(seen[f], nil, "listed twice: " .. f)
      seen[f] = true
      T.eq(f:find("^casino_data") or f:find("^tests") or f:find("^sim") or f:find("casino/config.lua", 1, true), nil, f)
    end
  end
end)

T.test("every module a package loads is in that package", function()
  -- roles are loaded by name from main and setup, so only the installed ones are needed
  local optional = { ["casino/main.lua"] = true, ["casino/setup.lua"] = true }
  for name in pairs(Manifest.packages) do
    local have = {}
    for _, f in ipairs(Manifest.files(name)) do have[f] = true end
    for f in pairs(have) do
      if not optional[f] then
        for mod in get("/" .. f):gmatch('require%(?%s*"([%w_%.]+)"') do
          if (mod:find("^casino") or mod:find("^reactor")) and mod:sub(-1) ~= "." then -- "casino.play." .. game is checked by the next test
            local file = mod:gsub("%.", "/") .. ".lua"
            T.truthy(have[file], name .. ": " .. f .. " needs " .. file)
          end
        end
      end
    end
  end
end)

T.test("each table package has every part of its game", function()
  for name, p in pairs(Manifest.packages) do
    if p.role == "table" then
      local have = {}
      for _, f in ipairs(Manifest.files(name)) do have[f] = true end
      for _, dir in ipairs({ "games", "play", "views", "themes", "sounds" }) do
        T.truthy(have[("casino/%s/%s.lua"):format(dir, name)], name .. " needs its " .. dir .. " file")
      end
    end
  end
end)

-- Every token with its line number; spaces and comments don't count.
-- (string.dump would be simpler, but CC doesn't support it.)
local function tokens(src)
  local out, pos, line = {}, 1, 1
  while pos <= #src do
    local c = src:sub(pos, pos)
    local stop
    if c == "\n" then
      line, stop = line + 1, pos
    elseif c:find("%s") then
      stop = pos
    elseif src:sub(pos, pos + 1) == "--" then
      stop = (src:find("\n", pos, true) or #src + 1) - 1
    else
      if c == '"' or c == "'" then
        stop = pos + 1
        while src:sub(stop, stop) ~= c do
          assert(stop <= #src and src:sub(stop, stop) ~= "\n", "string across lines at line " .. line)
          stop = stop + (src:sub(stop, stop) == "\\" and 2 or 1)
        end
      else
        stop = select(2, src:find("^[%w_]+", pos)) or pos
      end
      out[#out + 1] = line .. ":" .. src:sub(pos, stop)
    end
    pos = stop + 1
  end
  return out
end

T.test("slimmed files are the same program with the same line numbers", function()
  for name in pairs(Manifest.packages) do
    for _, f in ipairs(Manifest.files(name)) do
      local full = get("/" .. f)
      local slim = Manifest.pack(f, full)
      T.eq(full:find("[[", 1, true), nil, f .. " uses [[ ]]")
      T.eq(select(2, slim:gsub("\n", "")), select(2, full:gsub("\n", "")), f)
      assert(load(slim, "@" .. f, "t", {}))
      local a, b = tokens(full), tokens(slim)
      T.eq(#b, #a, f)
      for i = 1, #a do T.eq(b[i], a[i], f) end
    end
  end
end)

T.test("FILES.md lists exactly the files in each package", function()
  local doc, section = {}, nil
  for line in io.lines("/casino/FILES.md") do
    if line:find("^## ") then section = line:match("^## .-`(%w+)`"); if section then doc[section] = {} end end
    local path = line:match("^%- `/(.-)`")
    if section and path and not line:find("created here", 1, true) then table.insert(doc[section], path) end
  end
  for name in pairs(Manifest.packages) do
    T.truthy(doc[name], "no section for " .. name)
    table.sort(doc[name])
    T.eq(doc[name], Manifest.files(name), name)
    doc[name] = nil
  end
  local maker = doc.maker
  doc.maker = nil
  T.eq(next(doc), nil, "FILES.md has a section for an unknown package")
  table.sort(maker)
  local want = {}
  for i, f in ipairs(Manifest.maker) do want[i] = f end
  table.sort(want)
  T.eq(maker, want)
end)

---------------------------------------------------------------- mkdisk

local function redirect(map, extra)
  local f = {}
  for k, v in pairs(fs) do f[k] = v end
  for _, k in ipairs({ "open", "exists", "delete", "makeDir", "getFreeSpace", "getSize", "list", "isDir" }) do
    f[k] = function(p, ...) return fs[k](map(p), ...) end
  end
  f.move = function(a, b) return fs.move(map(a), map(b)) end
  for k, v in pairs(extra or {}) do f[k] = v end
  return f
end

local disk
local function makeDisk(pkg, o)
  o = o or {}
  disk = disk or {}
  if not o.keep then fs.delete("/fd"); fs.makeDir("/fd"); disk.label = o.label end
  local drive = { isDiskPresent = function() return true end, getMountPath = function() return "fd" end,
    getDiskID = function() return 5 end, getDiskLabel = function() return disk.label end,
    setDiskLabel = function(l) disk.label = l end }
  return program("/casino/mkdisk.lua", { answers = o.answers,
    fs = redirect(function(p) return p end, { getCapacity = function() return o.capacity or 125000 end }),
    peripheral = setmetatable({ find = function() return drive end }, { __index = peripheral }) }, pkg)
end

T.test("compression: gives back exactly the same text, and never crashes on damage", function()
  local long = {}
  math.randomseed(5)
  -- enough different text to use every code several times over
  for i = 1, 90000 do long[i] = string.char(math.random(0, 255)) end
  local mixed = table.concat(long)
  for i, s in ipairs({ "", "a", "aaaaaaaaaaaa", ("abab"):rep(3000), ("x"):rep(50000), mixed, mixed:sub(1, 16200) .. ("no"):rep(9000) }) do
    T.eq(Archive.unpack(Archive.pack(s)) == s, true, "case " .. i)
  end
  -- every length near where the dictionary starts over
  for n = 16120, 16140 do
    local s = mixed:sub(1, n) .. "zzzzzz"
    T.eq(Archive.unpack(Archive.pack(s)) == s, true, "length " .. n)
  end
  T.eq(Archive.pack(mixed):find("[\128-\255]"), nil)
  for _ = 1, 300 do Archive.unpack(mixed:sub(math.random(1, 400), math.random(401, 900)):gsub("[\128-\255]", "a")) end
end)

T.test("mkdisk: every package fits on a floppy and holds only its own files", function()
  for name, pkg in pairs(Manifest.packages) do
    local _, _, text = makeDisk(name)
    T.contains(text, "Made the")
    T.eq(disk.label, "Casino Install: " .. pkg.title)
    local n = 0
    local function walk(dir)
      for _, f in ipairs(fs.list(dir)) do
        local p = fs.combine(dir, f)
        if fs.isDir(p) then walk(p) else n = n + 1 end
      end
    end
    walk("/fd")
    T.eq(n, 4) -- install.lua, archive.lua, package.dat and files.dat
    local all = {}
    for i, f in ipairs(Manifest.files(name)) do all[i] = Manifest.pack(f, get("/" .. f)) end
    T.eq(Archive.unpack(get("/fd/files.dat")) == table.concat(all), true, name)
  end
end)

T.test("mkdisk: asks before erasing, warns about player cards, refuses small disks", function()
  local _, _, text = makeDisk("bank", { label = "My stuff" })
  T.contains(text, "Erase it?"); T.eq(disk.label, "My stuff"); T.eq(#fs.list("/fd"), 0)
  _, _, text = makeDisk("bank", { label = "Casino Card #5" })
  T.contains(text, "player's card"); T.eq(disk.label, "Casino Card #5")
  _, _, text = makeDisk("bank", { label = "Casino Card #5", answers = { "y" } })
  T.contains(text, "Made the")
  fs.delete("/fd"); fs.makeDir("/fd"); put("/fd/x", "1"); disk.label = nil
  _, _, text = makeDisk("bank", { keep = true })
  T.contains(text, "1 files"); T.eq(get("/fd/x"), "1")
  _, _, text = makeDisk("bank", { capacity = 5000 })
  T.contains(text, "this disk holds"); T.eq(#fs.list("/fd"), 0)
end)

---------------------------------------------------------------- installer

local CRASH = {}
local saved
-- install from /fd onto the pretend computer /box. crashAt stops it at that
-- file change (as a power cut would). After that, every change fails, so
-- nothing can catch the error and carry on.
local function install(o)
  o = o or {}
  local changes = 0
  local function map(p)
    if p:find("^fd") or p:find("^/fd") then return p end
    return fs.combine("/box", p)
  end
  local f = redirect(map, { getFreeSpace = function() return o.free or 900000 end })
  for _, k in ipairs({ "delete", "move" }) do
    local real = f[k]
    f[k] = function(...)
      changes = changes + 1
      if o.crashAt and changes >= o.crashAt then error(CRASH, 0) end
      return real(...)
    end
  end
  saved = {}
  local ran
  local pulled = get("/fd/package.dat")
  local ok, err, text = program("/fd/install.lua", { fs = f, answers = o.answers,
    settings = { set = function(k, v) saved[k] = v end, save = function() saved.done = true; return true end },
    shell = setmetatable({ getRunningProgram = function() return "fd/install.lua" end,
      run = function(p) ran = p end }, { __index = shell }),
    sleep = function() fs.delete("/fd/package.dat") end }) -- the disk is taken out
  if pulled and not fs.exists("/fd/package.dat") then put("/fd/package.dat", pulled) end
  local crashed = o.crashAt ~= nil and changes >= o.crashAt
  if not ok and not crashed then error(err, 0) end
  return text, ran, crashed
end

local function setPkg(change) -- edit the disk's package record
  local t = textutils.unserialize(get("/fd/package.dat"))
  change(t)
  put("/fd/package.dat", textutils.serialize(t))
end
local function newBox() fs.delete("/box"); fs.makeDir("/box") end
local function installed() return textutils.unserialize(get("/box/casino_data/installed.dat")) end

T.test("install: turns off disk startup, installs on an empty computer, then runs setup", function()
  for name in pairs(Manifest.packages) do
    makeDisk(name); newBox()
    local text, ran = install()
    T.eq(saved, { ["shell.allow_disk_startup"] = false, done = true })
    T.contains(text, "take out the install disk")
    T.eq(ran, "/casino/setup.lua")
    for _, f in ipairs(Manifest.files(name)) do T.eq(get("/box/" .. f), Manifest.pack(f, get("/" .. f)), f) end
    T.eq(get("/box/startup.lua"), get("/box/casino/startup.lua"))
    T.eq(get("/box/casino/manifest.lua"), nil)
  end
end)

T.test("install: an update keeps config, keys and data, and removes old files", function()
  makeDisk("bank"); newBox(); install()
  put("/box/casino_data/node.dat", "my key"); put("/box/casino/config.lua", "mine"); put("/box/casino/extra.lua", "player's")
  put("/box/casino/old.lua", "old")
  local rec = installed()
  table.insert(rec.packages.bank.files, "casino/old.lua")
  put("/box/casino_data/installed.dat", textutils.serialize(rec))
  setPkg(function(t) t.version = "9.0.0" end)
  local text, ran = install()
  T.contains(text, "Update finished"); T.eq(ran, nil)
  T.eq(get("/box/casino_data/node.dat"), "my key")
  T.eq(get("/box/casino/config.lua"), "mine")
  T.eq(get("/box/casino/extra.lua"), "player's")
  T.eq(get("/box/casino/old.lua"), nil)
  T.eq(installed().version, "9.0.0")
end)

T.test("install: refuses other roles, older versions, damaged disks, full computers and bad paths", function()
  makeDisk("bank"); newBox(); install()
  local before = get("/box/casino_data/installed.dat")
  makeDisk("atm")
  T.contains(install(), "Use a different computer")
  makeDisk("bank")
  setPkg(function(t) t.version = "0.0.9" end)
  T.contains(install(), "already installed")
  -- every kind of damage is found before anything changes
  makeDisk("bank")
  local good = get("/fd/files.dat")
  put("/fd/files.dat", good:sub(1, 200) .. "xx" .. good:sub(203)); T.contains(install():lower(), "damaged")
  put("/fd/files.dat", good:sub(1, -3)); T.contains(install():lower(), "damaged")
  put("/fd/files.dat", good:sub(1, -2)); T.contains(install(), "damaged")
  put("/fd/files.dat", good .. "\0a"); T.contains(install(), "don't match")
  put("/fd/files.dat", "\200" .. good:sub(2)); T.contains(install(), "damaged")
  fs.delete("/fd/files.dat"); T.contains(install(), "damaged or missing")
  makeDisk("bank"); fs.delete("/fd/archive.lua")
  T.contains(install(), "damaged or missing")
  makeDisk("bank")
  T.contains(install({ free = 20000 }), "Not enough space")
  for _, bad in ipairs({ "../evil.lua", "/startup.lua" }) do
    makeDisk("bank"); setPkg(function(t) t.files[1].path = bad end)
    T.contains(install(), "Bad file name")
  end
  _G.__casino_running = true
  makeDisk("bank")
  local text = install()
  _G.__casino_running = nil
  T.contains(text, "Exit the casino program")
  T.eq(get("/box/casino_data/installed.dat"), before)
  T.eq(get("/box/casino/main.lua"), Manifest.pack("casino/main.lua", get("/casino/main.lua")))
end)

T.test("install: asks before replacing another startup file", function()
  makeDisk("bank"); newBox(); put("/box/startup.lua", "reactor")
  T.contains(install({ answers = { "n" } }), "Kept it")
  T.eq(get("/box/startup.lua"), "reactor")
  install({ answers = { "y" } })
  T.eq(get("/box/startup.lua"), get("/box/casino/startup.lua"))
end)

T.test("install: two packages with the same role share files and must match versions", function()
  makeDisk("bank"); newBox(); install()
  local full = Archive.unpack(get("/fd/files.dat"))
  setPkg(function(t) -- a pretend second package, without the last file
    t.package = "bank2"
    local gone = table.remove(t.files)
    put("/fd/files.dat", Archive.pack(full:sub(1, -gone.size - 1)))
  end)
  local last = Manifest.files("bank")[#Manifest.files("bank")]
  install()
  T.truthy(installed().packages.bank and installed().packages.bank2)
  setPkg(function(t) t.version = "9.0.0" end)
  local text, ran = install()
  T.contains(text, "Also update: bank"); T.eq(ran, nil)
  T.truthy(get("/box/" .. last), "a file the other package still uses stays")
end)

T.test("install: stopped at any point, it can be run again to finish", function()
  -- making a disk is slow, so make it once and copy it
  makeDisk("bank"); newBox(); install()
  for _, d in ipairs({ "/fd", "/box" }) do
    fs.delete(d .. "_start")
    fs.copy(d, d .. "_start")
  end
  local at, crashes, mixes = 0, 0, 0
  while true do
    at = at + 1
    sleep(0)
    for _, d in ipairs({ "/fd", "/box" }) do
      fs.delete(d)
      fs.copy(d .. "_start", d)
    end
    put("/box/casino_data/node.dat", "my key")
    for _, f in ipairs(Manifest.files("bank")) do put("/box/" .. f, "older") end -- everything needs updating
    setPkg(function(t) t.version = "9.0.0" end)
    local _, _, crashed = install({ crashAt = at })
    if not crashed then break end
    crashes = crashes + 1
    local old, new = 0, 0
    for _, f in ipairs(Manifest.files("bank")) do
      local body = get("/box/" .. f)
      if body == "older" then old = old + 1 elseif body == Manifest.pack(f, get("/" .. f)) then new = new + 1 end
    end
    local all = #Manifest.files("bank")
    if old < all and new < all then
      mixes = mixes + 1
      T.truthy(get("/box/casino_data/installing.dat"), "casino can't start mid-update, point " .. at)
    end
    T.contains(install(), "Update finished")
    for _, f in ipairs(Manifest.files("bank")) do
      T.eq(get("/box/" .. f), Manifest.pack(f, get("/" .. f)), f)
    end
    T.eq(installed().version, "9.0.0")
    T.eq(get("/box/casino_data/node.dat"), "my key")
    T.eq(get("/box/casino_data/installing.dat"), nil)
    T.eq(get("/box/casino_update/state.dat"), nil)
  end
  T.truthy(crashes > 40, crashes .. " crash points")
  T.truthy(mixes > 20, mixes .. " mixes")
end, { timeout = 200 })
