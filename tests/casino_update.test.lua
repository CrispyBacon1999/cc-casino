-- startup.lua (finishing and undoing updates), the bundle checks and the web
-- installer. New computers are folders here, with file access redirected.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Manifest = require("casino.manifest")
local Store = require("casino.lib.store")
local Bundle = require("casino.lib.bundle")
local Sha = require("casino.lib.sha256")
local T = ccunit

local function get(path) return fs.exists(path) and Store.readAll(path) or nil end
local function put(path, s) local f = fs.open(path, "wb"); f.write(s); f.close() end

---------------------------------------------------------------- a computer that can lose power

local CRASH = "power cut"
local changes, crashAt = 0, nil

-- Counts every change to a file. At crashAt, a write saves only half; then
-- every later change fails too, so nothing can catch the error and carry on.
local function boxFs()
  local function map(p) return fs.combine("/box", p) end
  local f = {}
  for k, v in pairs(fs) do f[k] = v end
  for _, k in ipairs({ "exists", "getSize", "list", "isDir", "makeDir" }) do
    f[k] = function(p) return fs[k](map(p)) end
  end
  f.getFreeSpace = function() return 900000 end
  local function step()
    changes = changes + 1
    return crashAt ~= nil and changes >= crashAt
  end
  f.delete = function(p)
    if step() then error(CRASH, 0) end
    fs.delete(map(p))
  end
  f.move = function(a, b)
    if step() then error(CRASH, 0) end
    fs.move(map(a), map(b))
  end
  f.open = function(p, mode)
    if not mode:find("[wa]") then return fs.open(map(p), mode) end
    if step() then error(CRASH, 0) end
    local h = fs.open(map(p), mode)
    if not h then return nil end
    return {
      write = function(s)
        if step() then
          if changes == crashAt then h.write(s:sub(1, math.floor(#s / 2))) end
          h.close()
          error(CRASH, 0)
        end
        h.write(s)
      end,
      close = function() pcall(h.close) end,
    }
  end
  return f
end

local said = {}
local function env(extra)
  local e = { fs = boxFs(), printError = function(s) said[#said + 1] = tostring(s) end,
    print = function(s) said[#said + 1] = tostring(s) end, write = function(s) said[#said + 1] = tostring(s) end,
    require = require, package = package }
  for k, v in pairs(extra or {}) do e[k] = v end
  return setmetatable(e, { __index = _ENV })
end
local function boot() return assert(loadfile("/casino/startup.lua", "t", env()))("lib") end

-- Turn the computer on: returns "main" if the casino starts, "rebooted" if it
-- reboots itself, or "stopped". mainWorks: what running main.lua returns.
local function turnOn(mainWorks)
  said = {}
  local ran, rebooted
  local e = env({ sleep = function() end,
    shell = setmetatable({ run = function(p) ran = p; return mainWorks ~= false end }, { __index = shell }),
    os = setmetatable({ reboot = function() rebooted = true; error("rebooted", 0) end }, { __index = os }) })
  local ok, err = pcall(assert(loadfile("/casino/startup.lua", "t", e)))
  if not ok and err ~= "rebooted" then error(err, 0) end
  return rebooted and "rebooted" or ran == "/casino/main.lua" and "main" or "stopped", table.concat(said, "\n")
end

---------------------------------------------------------------- small pretend builds

local function build(n, files, o)
  local h = { build = n, version = "1.0.0", minBank = 0, files = {}, packages = { bank = { role = "bank", title = "Bank",
    data = o and o.data or 1, reads = o and o.reads or 1, files = {} } } }
  local B = boot()
  local bodies, names = {}, {}
  for path in pairs(files) do names[#names + 1] = path end
  table.sort(names)
  for i, path in ipairs(names) do
    local body = files[path]
    bodies[path] = body
    h.files[i] = { path = path, size = #body, sum = B.checksum(body) }
    h.packages.bank.files[i] = path
  end
  return h, bodies
end

local OLD = { ["casino/main.lua"] = "return 'old main'", ["casino/lib/a.lua"] = "return 'old a'",
  ["casino/gone.lua"] = "return 'removed in the new build'", ["casino/same.lua"] = "return 'same'" }
local NEW = { ["casino/main.lua"] = "return 'the new main'", ["casino/lib/a.lua"] = "return 'the new a'",
  ["casino/added.lua"] = "return 'added'", ["casino/same.lua"] = "return 'same'" }

local function onDisk()
  local out = {}
  for _, set in ipairs({ OLD, NEW }) do
    for path in pairs(set) do out[path] = get("/box/" .. path) end
  end
  return out
end

local function record() return textutils.unserialize(get("/box/casino_data/installed.dat")) end
local function state() return Store.load("/box/casino_update/state.dat") end

-- build 1 installed, and build 2 saved by the updater
local function newBox(o)
  o = o or {}
  crashAt, changes = nil, 0
  fs.delete("/box")
  fs.makeDir("/box/casino_data")
  local B = boot()
  local h = build(1, OLD, { data = o.oldData })
  for path, body in pairs(OLD) do put("/box/" .. path, body) end
  local plan = assert(Bundle.plan(h, nil, { "bank" }))
  put("/box/casino_data/installed.dat", textutils.serialize(plan.record))
  put("/box/casino_data/node.dat", "my key")
  put("/box/casino/config.lua", "my config")
  put("/box/startup.lua", "my startup")
  local h2, bodies = build(2, NEW, { data = o.data, reads = o.reads })
  local plan2, why = Bundle.plan(h2, B.record(), { "bank" })
  if not plan2 then return nil, why end
  local e = env()
  local Boxed = assert(loadfile("/casino/lib/bundle.lua", "t", e))()
  assert(Boxed.stage(plan2, bodies, B, "remote", o.phase or "ready"))
  changes = 0
  return plan2
end

local function checkKept()
  T.eq(get("/box/casino_data/node.dat"), "my key")
  T.eq(get("/box/casino/config.lua"), "my config")
  T.eq(get("/box/startup.lua"), "my startup")
end

-- It must be all old or all new, unless the marker stops main.lua.
local function checkNoMix(at)
  local isOld, isNew = true, true
  for _, set in ipairs({ OLD, NEW }) do
    for path in pairs(set) do
      local body = get("/box/" .. path)
      isOld, isNew = isOld and body == OLD[path], isNew and body == NEW[path]
    end
  end
  if not isOld and not isNew then
    T.truthy(get("/box/casino_data/installing.dat"), "a mix of files could start, point " .. at)
    return true
  end
end

---------------------------------------------------------------- updating

T.test("update: new files replace old ones, then the new build is on trial", function()
  newBox()
  T.eq(turnOn(), "main")
  T.eq(onDisk(), NEW)
  T.eq(state().phase, "trial")
  T.eq(record().build, 2)
  T.eq(record().packages.bank.build, 2)
  T.eq(get("/box/casino_data/installing.dat"), nil)
  checkKept()
  -- once it's healthy, everything the update saved is deleted
  boot().clear()
  T.eq(state(), nil)
  T.eq(fs.exists("/box/casino_update/old"), false)
  T.eq(turnOn(), "main")
  T.eq(onDisk(), NEW)
end)

T.test("update: staged files do nothing on a restart", function()
  newBox({ phase = "staged" })
  T.eq(turnOn(), "main")
  T.eq(onDisk(), OLD)
  T.eq(record().build, 1)
end)

T.test("update: power cut at every file change, then it always finishes", function()
  local at, mixes = 0, 0
  while true do
    at = at + 1
    newBox()
    crashAt = at
    pcall(turnOn)
    local crashed = changes >= at
    crashAt = nil
    if not crashed then break end
    if checkNoMix(at) then mixes = mixes + 1 end
    T.eq(turnOn(), "main", "point " .. at)
    T.eq(onDisk(), NEW, "point " .. at)
    T.eq(state().phase, "trial", "point " .. at)
    T.eq(record().build, 2)
    T.eq(get("/box/casino_data/installing.dat"), nil, "point " .. at)
    checkKept()
  end
  T.truthy(at > 25, at .. " points")
  T.truthy(mixes > 3, mixes .. " mixes")
end, { timeout = 200 })

T.test("update: a second power cut while finishing is safe too", function()
  for first = 2, 30, 3 do
    for second = 1, 12, 2 do
      newBox()
      crashAt = first
      pcall(turnOn)
      crashAt, changes = second, 0
      pcall(turnOn)
      crashAt = nil
      checkNoMix(first .. "+" .. second)
      T.eq(turnOn(), "main")
      T.eq(onDisk(), NEW, first .. "+" .. second)
      T.eq(state().phase, "trial")
    end
  end
end, { timeout = 200 })

T.test("update: a damaged download changes nothing", function()
  newBox()
  put("/box/casino_update/new/casino/main.lua", "return 'the bad main'")
  T.eq(turnOn(), "main")
  T.eq(onDisk(), OLD)
  T.eq(state().phase, "failed")
  T.contains(state().why, "casino/main.lua")
  T.eq(record().build, 1)
  T.eq(turnOn(), "main")
  T.eq(state().phase, "failed", "it isn't tried again")
end)

---------------------------------------------------------------- undoing

T.test("undo: three crashes bring the old build back, and restarts don't count", function()
  newBox()
  for _ = 1, 5 do T.eq(turnOn(), "main") end -- chunk unloads, not crashes
  T.eq(state().phase, "trial")
  for _ = 1, 3 do T.eq(turnOn(false), "rebooted") end
  local what, text = turnOn()
  T.eq(what, "main")
  T.contains(text, "old build is back")
  T.eq(onDisk(), OLD)
  T.eq(record().build, 1)
  T.eq(state().phase, "undone")
  T.eq(get("/box/casino_data/installing.dat"), nil)
  checkKept()
  T.eq(turnOn(false), "main", "crashes after that don't reboot or count")
  T.eq(state().phase, "undone")
end)

T.test("undo: never when the saved data may have changed", function()
  newBox({ data = 2, reads = 1 })
  for _ = 1, 3 do T.eq(turnOn(false), "rebooted") end
  local what, text = turnOn()
  T.eq(what, "stopped")
  T.contains(text, "can't be undone")
  T.eq(state().phase, "stuck")
  T.eq(onDisk(), NEW)
  T.eq(turnOn(), "stopped")
end)

T.test("undo: power cut at every file change, then it always finishes", function()
  local at, mixes = 0, 0
  while true do
    at = at + 1
    newBox()
    turnOn()
    for _ = 1, 3 do turnOn(false) end
    crashAt, changes = at, 0
    pcall(turnOn)
    local crashed = changes >= at
    crashAt = nil
    if not crashed then break end
    if checkNoMix(at) then mixes = mixes + 1 end
    T.eq(turnOn(), "main", "point " .. at)
    T.eq(onDisk(), OLD, "point " .. at)
    T.eq(record().build, 1)
    T.eq(state().phase, "undone", "point " .. at)
    T.eq(get("/box/casino_data/installing.dat"), nil, "point " .. at)
    checkKept()
  end
  T.truthy(at > 15, at .. " points")
  T.truthy(mixes > 2, mixes .. " mixes")
end, { timeout = 200 })

T.test("main.lua: a crash counts against a new build, but a HALT never does", function()
  local function runMain(err)
    local e = env({ sleep = function() end, dofile = function(p) return get("/box" .. p) == nil and 1 or 2 end,
      settings = { get = function() return false end },
      os = setmetatable({ reboot = function() error("rebooted", 0) end }, { __index = os }),
      loadfile = function(_, mode, en) return loadfile("/casino/startup.lua", mode, en) end,
      require = function(name)
        if name == "casino.lib.store" then return { load = function() return { role = "bank" } end } end
        if name == "casino.lib.conf" then return { create = function() end } end
        return { run = function() error(err, 0) end }
      end })
    e._ENV = e
    local r = record()
    r.packages = {}
    put("/box/casino_data/installed.dat", textutils.serialize(r))
    local ok, why = pcall(assert(loadfile("/casino/main.lua", "t", e)))
    if not ok and why ~= "rebooted" then error(why, 0) end
    return not ok
  end
  newBox()
  turnOn()
  T.eq(runMain("HALT: the books don't add up"), false)
  T.eq(state().fails, 0)
  T.eq(runMain("oops"), true)
  T.eq(state().fails, 1)
  T.contains(state().why, "oops")
  -- an unfinished update never starts, even by hand
  newBox()
  T.eq(runMain("oops"), false)
  T.contains(table.concat(said, "\n"), "Type reboot to finish it")
end)

T.test("undo: a damaged backup stops without changing any files", function()
  newBox()
  turnOn()
  for _ = 1, 3 do turnOn(false) end
  put("/box/casino_update/old/casino/lib/a.lua", "return 'bad'")
  local what, text = turnOn()
  T.eq(what, "stopped")
  T.contains(text, "backup file is damaged")
  T.eq(onDisk(), NEW)
  T.eq(state().phase, "stuck")
end)

T.test("clearing an update is safe at every step, and it can't be undone afterwards", function()
  local at = 0
  while true do
    at = at + 1
    newBox()
    turnOn()
    crashAt, changes = at, 0
    pcall(boot().clear)
    local crashed = changes >= at
    crashAt = nil
    if not crashed then break end
    T.eq(turnOn(), "main", "point " .. at)
    T.eq(onDisk(), NEW, "point " .. at)
  end
  T.truthy(at > 4, at .. " points")
end)

T.test("state: a damaged file stops the casino, and a half-saved first one is ignored", function()
  newBox()
  put("/box/casino_update/state.dat", "CAS1 5 00000000\nxxxxx")
  local what, text = turnOn()
  T.eq(what, "stopped")
  T.contains(text, "damaged")
  T.eq(onDisk(), OLD)
  fs.delete("/box/casino_update/state.dat")
  put("/box/casino_update/state.dat.new", "CAS1 500 00")
  T.eq(turnOn(), "main")
  T.eq(onDisk(), OLD)
end)

---------------------------------------------------------------- bundles and plans

T.test("bundle: unsafe file names and damaged lists are refused", function()
  for _, path in ipairs({ "/startup.lua", "startup.lua", "casino/../startup.lua", "casino_data/node.dat",
    "casino_data/x.lua", "casino/config.lua", "casino/Config.lua", "casino//config.lua", "casino/./config.lua",
    "casino/x", "Casino/x.lua", "casino/a b.lua", "casino\\config.lua", "/casino/x.lua", "casino/" .. ("x"):rep(99) .. ".lua" }) do
    T.eq(Bundle.safePath(path), false, path)
    local h = build(2, NEW)
    h.files[1].path = path
    T.contains(Bundle.problem(h), "Bad file name")
  end
  T.eq(Bundle.safePath("casino/config.default.lua"), true)
  local function broken(change)
    local h = build(2, NEW)
    T.eq(Bundle.problem(h), nil)
    change(h)
    T.truthy(Bundle.problem(h))
  end
  broken(function(h) h.build = "2" end)
  broken(function(h) h.build = -1 end)
  broken(function(h) h.build = 0 / 0 end)
  broken(function(h) h.version = nil end)
  broken(function(h) h.files[1].size = 1.5 end)
  broken(function(h) h.files[2].path = h.files[1].path end)
  broken(function(h) h.packages.bank.files[1] = "casino/missing.lua" end)
  broken(function(h) h.packages.bank.reads = 2 end)
  broken(function(h) h.packages.bank.data = nil end)
  broken(function(h) h.packages = {} end)
  for _, s in ipairs({ "", "x", "CASINO1 ", "CASINO1 99999999\n{}", "CASINO1 2\n{}", "CASINO1 5\nnope!", "CASINO2 2\n{}" }) do
    local h, why = Bundle.parse(s)
    T.eq(h, nil, s)
    T.truthy(why)
  end
end)

T.test("bundle: every file is checked, and must compile", function()
  local h, bodies = build(2, NEW)
  local sum = boot().checksum
  local all = ""
  for _, f in ipairs(h.files) do all = all .. bodies[f.path] end
  T.eq(Bundle.split(h, "x" .. all, 2, sum), bodies)
  T.eq(Bundle.split(h, all .. "x", 1, sum), nil)
  T.eq(Bundle.split(h, all:sub(1, -2), 1, sum), nil)
  T.eq(Bundle.split(h, (all:gsub("added", "ADDED")), 1, sum), nil)
  local bad = build(2, { ["casino/x.lua"] = "return return" })
  local _, why = Bundle.split(bad, "return return", 1, sum)
  T.contains(why, "compile")
end)

T.test("plan: older builds, data versions, roles and missing packages", function()
  local function rec(n, data) return Bundle.plan(build(n, OLD, { data = data, reads = 1 }), nil, { "bank" }).record end
  local function plan(r, n, o, opts) return Bundle.plan(build(n, NEW, o), r, { "bank" }, opts) end
  local function refused(text, ...)
    local p, why = plan(...)
    T.eq(p, nil)
    T.contains(why, text)
  end
  T.eq(plan(rec(1), 2).canUndo, true)
  T.eq(plan(rec(1), 2).remove, { "casino/gone.lua" })
  T.eq(plan(nil, 2).canUndo, false)
  T.eq(plan(rec(1), 2, { data = 2, reads = 1 }).canUndo, false)
  refused("already installed", rec(3), 2)
  T.truthy(plan(rec(3), 2, nil, { older = true }))
  refused("can't go back", rec(3, 2), 2, nil, { older = true })
  refused("can't go back", rec(3, 2), 4, { data = 1 })
  refused("can't read", rec(1), 2, { data = 3, reads = 2 })
  -- 0.8.0: no build numbers or data versions
  local old = rec(1)
  old.build, old.version, old.packages.bank.build, old.packages.bank.data = nil, "0.8.0", nil, nil
  T.eq(plan(old, 2).canUndo, true)
  old.version = "1.0.1"
  refused("already installed", old, 2)
  local atm = { role = "atm", version = "0.9.0", build = 1, packages = {} }
  refused("Use a different computer", atm, 2)
  local none, why = Bundle.plan(build(2, NEW), nil, { "poker" })
  T.eq(none, nil)
  T.contains(why, "poker")
end)

T.test("plan: packages that aren't updated keep their files, and show as behind", function()
  local r = Bundle.plan(build(1, OLD), nil, { "bank" }).record
  r.packages.other = { version = "1.0.0", build = 1, data = 1, files = { "casino/gone.lua", "casino/config.lua" } }
  local p = Bundle.plan(build(2, NEW), r, { "bank" })
  T.eq(p.remove, {})
  T.eq(Bundle.behind(p.record), { "other" })
  T.eq(Bundle.behind(Bundle.plan(build(2, NEW), nil, { "bank" }).record), {})
end)

T.test("hashing in pieces gives the same result, and pauses", function()
  for _, n in ipairs({ 0, 1, 55, 56, 64, 4095, 4096, 4097, 20000 }) do
    local s, pauses = ("abc\255"):rep(n):sub(1, n), 0
    T.eq(Sha.sha256(s, function() pauses = pauses + 1 end), Sha.sha256(s))
    T.eq(pauses >= math.floor(n / 4096) - 1, true)
  end
  T.eq(Sha.sha256("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
end)

---------------------------------------------------------------- web installer

-- a bundle of the real files, made the way scripts/release.py does
local function realBundle(n)
  local h = { build = n, version = Manifest.version, minBank = Manifest.minBank, commit = "test", files = {}, packages = {} }
  local seen, parts = {}, {}
  local sum = boot().checksum
  for name, p in pairs(Manifest.packages) do
    h.packages[name] = { role = p.role, title = p.title, data = p.data, reads = p.reads, files = Manifest.files(name) }
    for _, path in ipairs(h.packages[name].files) do
      if not seen[path] then
        seen[path] = true
        local body = get("/" .. path)
        if path == "casino/build.lua" then body = body:gsub("return 0", "return " .. n) end
        body = Manifest.pack(path, body)
        h.files[#h.files + 1] = { path = path, size = #body, sum = sum(body) }
        parts[#parts + 1] = body
        sleep(0)
      end
    end
  end
  local json = textutils.serializeJSON(h)
  return ("CASINO1 %d\n"):format(#json) .. json .. table.concat(parts), h
end

local data, real, hash
local function web(args, o)
  o = o or {}
  if not data then
    data, real = realBundle(5)
    hash = Sha.sha256(data, function() sleep(0) end)
  end
  local src = get("/scripts/get.lua")
  local fill = { BUILD = "5", VERSION = "1", SIZE = tostring(#data), SHA256 = hash, REPO = "me/casino",
    SHA_LUA = get("/casino/lib/sha256.lua") }
  src = src:gsub("@([A-Z_0-9]+)@", fill)
  said = {}
  local ran, url, secured
  local e = env({
    settings = { set = function(k, v) secured = k == "shell.allow_disk_startup" and v == false end, save = function() return true end },
    http = { get = function(r)
      T.truthy(secured, "disk startup must be off before anything else")
      url = r.url
      T.eq(r.binary, true)
      if o.down then return nil, "Could not connect" end
      return { readAll = function() return o.body or data end, close = function() end }
    end },
    read = function() return o.answer or "n" end,
    shell = setmetatable({ run = function(p) ran = p end }, { __index = shell }) })
  local ok, err = pcall(assert(load(src, "@get.lua", "t", e)), table.unpack(args))
  if not ok and err ~= CRASH then error(err, 0) end
  return table.concat(said, "\n"), ran, url
end
local function empty() crashAt, changes = nil, 0; fs.delete("/box"); fs.makeDir("/box") end

T.test("web: installs on an empty computer, then runs setup", function()
  empty()
  local text, ran, url = web({ "blackjack" })
  T.contains(text, "Installed")
  T.eq(url, "https://github.com/me/casino/releases/download/build-5/casino.bundle")
  T.eq(ran, "/casino/setup.lua")
  T.eq(record().build, 5)
  T.eq(get("/box/startup.lua"), Manifest.pack("casino/startup.lua", get("/casino/startup.lua")))
  T.contains(get("/box/casino/build.lua"), "return 5")
  for _, path in ipairs(Manifest.files("blackjack")) do T.truthy(get("/box/" .. path), path) end
  T.eq(get("/box/casino/play/craps.lua"), nil)
  T.eq(fs.exists("/box/casino_update/state.dat"), false)
end, { timeout = 60 })

T.test("web: adding a game updates every game on the computer", function()
  empty()
  web({ "craps" })
  local r = record()
  r.build, r.packages.craps.build = 4, 4
  put("/box/casino_data/installed.dat", textutils.serialize(r))
  put("/box/casino_data/node.dat", "my key")
  local text, ran = web({ "roulette" })
  T.contains(text, "Installing: craps, roulette")
  T.contains(text, "Update finished")
  T.eq(ran, nil)
  T.eq(record().packages.craps.build, 5)
  T.eq(record().packages.roulette.build, 5)
  T.contains((web({})), "Installing: craps, roulette")
end, { timeout = 60 })

T.test("web: bad downloads, wrong packages and other roles change nothing", function()
  empty()
  T.contains((web({ "bank" }, { down = true })), "Could not connect")
  T.contains((web({ "bank" }, { body = data:sub(1, -2) })), "incomplete")
  T.contains((web({ "bank" }, { body = data:sub(1, -2) .. "x" })), "doesn't match")
  T.contains((web({ "poker" })), "no package called poker")
  T.contains((web({})), "Say what to install")
  T.eq(fs.list("/box"), {})
  web({ "bank" })
  T.contains((web({ "atm" })), "Use a different computer")
  T.eq(record().role, "bank")
end, { timeout = 60 })

T.test("installing: asks before replacing a startup file with your own code in it", function()
  local ours = { 'shell.run("/casino/main.lua")', '-- Start the casino when this computer turns on.\nshell.run("/casino/main.lua")\n',
    '\nshell.run("/casino/main.lua")\n' }
  local Installer = require("casino.lib.installer")
  for _, s in ipairs(ours) do T.eq(Installer.isOurs(s), true, s) end
  T.eq(Installer.isOurs(Manifest.pack("casino/startup.lua", get("/casino/startup.lua"))), true)
  T.eq(Installer.isOurs('shell.run("bg", "lights")\nshell.run("/casino/main.lua")'), false)
  empty()
  put("/box/startup.lua", 'shell.run("bg", "lights")\nshell.run("/casino/main.lua")')
  local text = web({ "bank" })
  T.contains(text, "already has a /startup.lua")
  T.contains(get("/box/startup.lua"), "lights")
  T.truthy(record(), "it's still installed")
end, { timeout = 60 })
