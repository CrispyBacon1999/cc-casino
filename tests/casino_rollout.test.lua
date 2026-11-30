-- The updater on each computer, and the bank's rollout steps.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Store = require("casino.lib.store")
local Sha = require("casino.lib.sha256")
local Net = require("casino.lib.net")
local T = ccunit

local Boot = assert(loadfile("/casino/startup.lua", "t", _ENV))("lib")
local function get(path) return fs.exists(path) and Store.readAll(path) or nil end

---------------------------------------------------------------- a pretend computer

local clock = 0
local rebooted, web
-- a computer in /rb. Time only moves when the test says so, or when it waits.
local function computer(buildNo, startup)
  local env = {}
  local f = {}
  for k, v in pairs(fs) do f[k] = v end
  local function map(p) return fs.combine("/rb", p) end
  for _, k in ipairs({ "exists", "getSize", "list", "isDir", "makeDir", "delete" }) do
    f[k] = function(p) return fs[k](map(p)) end
  end
  f.open = function(p, m) return fs.open(map(p), m) end
  f.move = function(a, b) return fs.move(map(a), map(b)) end
  f.getFreeSpace = function() return 900000 end
  env.fs = f
  env.dofile = function(p) return p == "/casino/build.lua" and buildNo or dofile(p) end
  env.loadfile = function(p, m) return loadfile(p, m, env) end
  env.sleep = function() end
  env.os = setmetatable({ clock = function() return clock end,
    reboot = function() rebooted = true; error("rebooted", 0) end }, { __index = os })
  env.http = { request = function(r) web.asked[#web.asked + 1] = r.url; return true end }
  env.require = function(name)
    if name == "casino.lib.bundle" then
      env.bundle = env.bundle or assert(loadfile("/casino/lib/bundle.lua", "t", env))()
      return env.bundle
    end
    return require(name)
  end
  setmetatable(env, { __index = _ENV })
  local U = assert(loadfile("/casino/lib/updater.lua", "t", env))()
  -- downloads answer at once, and waiting only moves the clock
  U.download = function(self, url)
    web.asked[#web.asked + 1] = url
    if web.during then web.during(self) end
    if web.body then return web.body end
    return nil, "Could not connect"
  end
  U.wait = function(self, seconds, done)
    local stop = clock + seconds
    while clock < stop and not done() do
      clock = clock + 1
      if web.tick then web.tick(self) end
      self:checkHold()
    end
  end
  fs.makeDir("/rb")
  if startup ~= false then
    local h = fs.open("/rb/startup.lua", "w")
    h.write(startup or "local STARTUP = 2\n")
    h.close()
  end
  return U, env
end

local FILES = { ["casino/main.lua"] = "return 'new'", ["casino/lib/x.lua"] = "return 'new x'" }
local function bundle(n, o)
  o = o or {}
  local h = { build = n, version = "0.9.1", minBank = o.minBank or 0, files = {},
    packages = { roulette = { role = "table", title = "Roulette", data = o.data or 1, reads = 1, files = {} } } }
  local body = ""
  for _, path in ipairs({ "casino/lib/x.lua", "casino/main.lua" }) do
    local s = FILES[path]
    h.files[#h.files + 1] = { path = o.path or path, size = #s, sum = Boot.checksum(s) }
    table.insert(h.packages.roulette.files, o.path or path)
    body = body .. s
    if o.path then break end
  end
  local json = textutils.serializeJSON(h)
  local data = ("CASINO1 %d\n"):format(#json) .. json .. body
  return data, { build = n, size = #data, sha256 = Sha.sha256(data), try = 1, bank = o.bank or 5 }
end

local idle, drains
local function start(buildNo, startup, keep)
  if not keep then
    fs.delete("/rb")
    clock, web = 100, { asked = {} }
    idle, drains = true, {}
    fs.makeDir("/rb/casino_data")
    local f = fs.open("/rb/casino_data/installed.dat", "w")
    f.write(textutils.serialize({ role = "table", version = "0.9.0", build = buildNo, packages = {
      roulette = { version = "0.9.0", build = buildNo, data = 1, reads = 1, files = { "casino/main.lua" } } } }))
    f.close()
    f = fs.open("/rb/casino/main.lua", "w"); f.write("return 'old'"); f.close()
  end
  rebooted = false
  local U = computer(buildNo, startup)
  return U.new({ safe = function() if idle then return true end return false, "a round is being played" end,
    drain = function(on) drains[#drains + 1] = on end })
end

local function copy(t, change)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  for k, v in pairs(change or {}) do out[k] = v end
  return out
end
local function phase() local s = Store.load("/rb/casino_update/state.dat"); return s and s.phase end

---------------------------------------------------------------- updater

T.test("updater: downloads and checks first, and restarts only when told to", function()
  local u = start(1)
  local data, want = bundle(2)
  web.body = data
  u:step()
  T.eq(#web.asked, 0, "nothing without a signed reply")
  u:reply({ ok = true, update = want })
  u:step()
  T.eq(web.asked, { "https://github.com/CrispyBacon1999/cc-casino/releases/download/build-2/casino.bundle" })
  T.eq(u:report().state, "ready")
  T.eq(u:report().target, 2)
  T.eq(phase(), "staged")
  for _ = 1, 5 do u:step() end
  T.eq(rebooted, false)
  T.eq(get("/rb/casino/main.lua"), "return 'old'")
  T.eq(#web.asked, 1)
  -- a restart keeps the download, even before the bank answers
  u = start(1, nil, true)
  u:step()
  T.eq(phase(), "staged")
  T.eq(u:report().state, "ready")
  u:reply({ update = copy(want, { apply = true }) })
  T.eq({ pcall(u.step, u) }, { false, "rebooted" })
  T.eq(phase(), "ready")
  T.eq(drains, { true })
  T.eq(get("/rb/casino/main.lua"), "return 'old'", "only startup.lua replaces files")
end)

T.test("updater: waits for a safe moment, and stops if it's cancelled", function()
  local u = start(1)
  local data, want = bundle(2)
  web.body, idle = data, false
  u:reply({ update = want })
  u:step()
  web.tick = function(self)
    T.eq(self.draining, true)
    if clock > 130 then self:reply({}) end -- cancelled
  end
  u:reply({ update = copy(want, { apply = true }) })
  u:step()
  T.eq(rebooted, false)
  T.eq(u.draining, false, "the pause ended")
  web.tick = nil
  u:step()
  T.eq(phase(), nil)
  T.eq(u:report().state, "current")
  T.eq(drains, { true, false })
end)

T.test("updater: gives up if there's no safe moment, until it's retried", function()
  local u = start(1)
  local data, want = bundle(2)
  web.body, idle = data, false
  u:reply({ update = copy(want, { apply = true }) })
  u:step()
  u:step()
  T.eq(u:report().state, "failed")
  T.contains(u:report().err, "a round is being played")
  T.eq(u.draining, false)
  T.eq(clock >= 700, true)
  idle = true
  for _ = 1, 3 do u:step() end
  T.eq(rebooted, false, "it waits for Retry")
  u:reply({ update = copy(want, { apply = true, try = 2 }) })
  u:step()
  T.eq(u:report().state, "ready")
  T.eq({ pcall(u.step, u) }, { false, "rebooted" })
end)

T.test("updater: bad downloads never change anything", function()
  local good, want = bundle(2)
  local function fails(text, body, w, buildNo, startup)
    local u = start(buildNo or 1, startup)
    web.body = body
    u:reply({ update = w or want })
    u:step()
    T.eq(u:report().state, "failed")
    T.contains(u:report().err, text)
    T.eq(phase(), nil)
    T.eq(get("/rb/casino/main.lua"), "return 'old'")
    local asked = #web.asked
    u:step()
    T.eq(#web.asked, asked, "it isn't tried again by itself")
    return asked
  end
  T.eq(fails("Could not connect", nil), 4, "four tries")
  T.eq(fails("Incomplete", good:sub(1, -2)), 4)
  T.eq(fails("doesn't match", good:sub(1, -2) .. "x"), 4)
  local three, w3 = bundle(3)
  T.eq(fails("wrong build", three, copy(w3, { build = 2 })), 1)
  local needs, wNeeds = bundle(2, { minBank = 9 })
  fails("needs bank build 9", needs, wNeeds)
  local evil, wEvil = bundle(2, { path = "casino/config.lua" })
  fails("Bad file name", evil, wEvil)
  local out, wOut = bundle(2, { path = "startup.lua" })
  fails("Bad file name", out, wOut)
  fails("newer", good, want, 3)
  T.eq(fails("startup.lua is too old", good, want, 1, 'shell.run("/casino/main.lua")'), 0)
  fails("startup.lua is too old", good, want, 1, false)
  -- an older build is allowed only if the bank says so
  local u = start(3)
  web.body = good
  u:reply({ update = copy(want, { older = true }) })
  u:step()
  T.eq(u:report().state, "ready")
end)

T.test("updater: damaged or missing instructions do nothing", function()
  local _, want = bundle(2)
  for _, bad in ipairs({ { build = "2" }, { build = 0 }, { build = 1.5 }, { size = -1 }, { size = 1e9 }, { sha256 = "abc" },
    { sha256 = ("z"):rep(64) }, { try = "x" }, { bank = -1 } }) do
    local u = start(1)
    u:reply({ update = copy(want, bad) })
    u:step()
    T.eq(#web.asked, 0, textutils.serialize(bad))
    T.eq(u:report().state, "current")
  end
  local u = start(1)
  for _, r in ipairs({ 5, "x", false, {}, { update = 5 }, { hold = "yes" } }) do u:reply(r) end
  u:step()
  T.eq(u.draining, false)
  T.eq(#web.asked, 0)
end)

T.test("updater: a pause ends when it's lifted, or if the bank goes quiet", function()
  local u = start(1)
  u:reply({ hold = true })
  T.eq(u.draining, true)
  T.eq(u:report().held, true)
  idle = false
  T.eq(u:report().held, false)
  u:reply({})
  T.eq(u.draining, false)
  u:reply({ hold = true })
  clock = clock + 170
  u:step()
  T.eq(u.draining, true)
  clock = clock + 20
  u:step()
  T.eq(u.draining, false)
  T.eq(drains, { true, false, true, false })
end)

T.test("updater: cancelling during a download saves nothing", function()
  local u = start(1)
  local data, want = bundle(2)
  web.body = data
  web.during = function(self) self:reply({}) end
  u:reply({ update = want })
  u:step()
  T.eq(phase(), nil)
  T.eq(u:report().state, "current")
end)

T.test("updater: a signed reply passes the health check, and an undone build isn't retried", function()
  local u = start(1)
  local data, want = bundle(2)
  web.body = data
  u:reply({ update = want })
  u:step()
  local s = Store.load("/rb/casino_update/state.dat")
  s.phase = "trial"
  Store.save("/rb/casino_update/state.dat", s)
  u = start(2, nil, true)
  for _ = 1, 5 do u:step() end
  T.eq(u:report().state, "trial", "it waits for the bank, however long that takes")
  u:reply({ update = want })
  T.eq(u:report().state, "current")
  T.eq(phase(), nil)

  s.phase, s.why = "undone", "it crashed"
  Store.save("/rb/casino_update/state.dat", s)
  u = start(1, nil, true)
  local asked = #web.asked
  u:reply({ update = copy(want, { apply = true }) })
  for _ = 1, 3 do u:step() end
  local r = u:report()
  T.eq({ r.state, r.err, r.target, r.try }, { "failed", "it kept crashing: it crashed", 2, 1 })
  T.eq(r.undone, true)
  T.eq(r.data, { roulette = 1 })
  T.eq(#web.asked, asked)
  u:reply({ update = copy(want, { try = 2 }) })
  u:step()
  T.eq(u:report().state, "ready")
end)

---------------------------------------------------------------- rollout

local HASH = ("a"):rep(64)
local R, seen, offline, nodes, bankU
local function newRollout(keep)
  if not keep then
    fs.delete("/ro.dat")
    nodes = { ["5"] = { role = "table" }, ["6"] = { role = "atm" }, ["7"] = { role = "table" }, ["8"] = { role = "table", revoked = true } }
    seen, offline, clock = {}, {}, 100
    for id in pairs(nodes) do seen[id] = { update = { build = 1, startup = 2, state = "current", held = false } } end
    bankU = { build = 1, status = "current" }
  end
  local env = setmetatable({ os = setmetatable({ clock = function() return clock end }, { __index = os }) }, { __index = _ENV })
  env.require = function(name)
    if name ~= "casino.lib.updater" then return require(name) end
    return { new = function(o)
      bankU.safe = o.safe
      bankU.reply = function(self, r) self.want = r.update end
      bankU.report = function(self) return { build = self.build, state = self.status, target = self.target, try = self.try, startup = 2, err = self.err } end
      return bankU
    end }
  end
  local M = assert(loadfile("/casino/bank/rollout.lua", "t", env))()
  R = M.new({ path = "/ro.dat", ledger = { s = { nodes = nodes } },
    server = { seen = seen, online = function(_, id) return seen[id] ~= nil and not offline[id] end } })
  if not keep then
    R.channels = { stable = { build = 2, version = "0.9.1", size = 100, sha256 = HASH, minBank = 0 } }
  end
  clock = clock + 30
  return R
end
local function step() return R.st.rollout.step end
local function tick() R:step() end
local function ready(id)
  local u = id == "bank" and bankU or seen[id].update
  if id == "bank" then bankU.status = "ready" end
  u.state, u.target, u.try = "ready", 2, R.st.rollout.try
end
local function done(id) seen[id].update = { build = 2, startup = 2, state = "current" } end
local function begin(first) return R:start("stable", { build = 2, sha256 = HASH }, first) end
-- who may restart into the build now
local function applying()
  local out = {}
  for _, id in ipairs({ "5", "6", "7", "8" }) do
    local u = R:replyFor(id)
    if u and u.apply then out[#out + 1] = id end
  end
  return table.concat(out, ",")
end
local function toBank()
  begin("7")
  for _, id in ipairs({ "bank", "5", "6", "7" }) do ready(id) end
  tick()
  T.eq(step(), "bank")
end
local function bankDone()
  bankU.build, bankU.status = 2, "trial"
  newRollout(true)
end

T.test("rollout: prepare, bank, first table, check, then one at a time", function()
  newRollout()
  T.eq(begin("7"), true)
  T.eq(step(), "prepare")
  T.eq(R.st.rollout.targets, { "5", "6", "7" })
  T.eq(R:replyFor("8"), nil)
  tick()
  T.eq(step(), "prepare")
  T.eq(applying(), "")
  T.eq(bankU.want.apply, false)
  for _, id in ipairs({ "bank", "5", "6" }) do ready(id) end
  tick()
  T.eq(step(), "prepare", "7 isn't ready yet")
  ready("7")
  tick()
  T.eq(step(), "bank")
  T.eq(applying(), "", "the bank goes first")
  T.eq(bankU.want.apply, true)
  T.eq(select(2, R:replyFor("5")), true)

  local ok, why = bankU.safe()
  T.eq(ok, false)
  T.contains(why, "5, 6, 7")
  for _, id in ipairs({ "5", "6" }) do seen[id].update.held = true end
  T.eq(bankU.safe(), false)
  seen["7"].update.held = true
  T.eq(bankU.safe(), true)

  bankDone()
  T.eq(step(), "bank")
  tick()
  T.eq(step(), "bank", "on trial")
  T.eq(select(2, R:replyFor("5")), true, "still paused during the trial")
  bankU.status = "current"
  tick()
  T.eq(step(), "first")
  T.eq(select(2, R:replyFor("5")), nil)
  T.eq(applying(), "7")

  seen["7"].update = { build = 2, startup = 2, state = "trial" }
  tick()
  T.eq(step(), "first")
  done("7")
  tick()
  T.eq(step(), "check")
  for _ = 1, 5 do tick() end
  T.eq(step(), "check", "it waits for you")
  T.eq(applying(), "")
  R:continue()
  tick()
  T.eq(applying(), "5")
  done("5")
  tick()
  T.eq(applying(), "6")
  done("6")
  tick()
  T.eq(step(), "done")
  T.eq(applying(), "")
end)

T.test("rollout: stops at the first failure, and Retry starts that step again", function()
  newRollout()
  toBank()
  bankDone()
  bankU.status = "current"
  tick()
  local try = R.st.rollout.try
  seen["7"].update = { build = 1, startup = 2, state = "failed", target = 2, try = try - 1, err = "an earlier one" }
  tick()
  T.eq(R.st.rollout.stopped, nil, "an earlier attempt doesn't count")
  seen["7"].update.try, seen["7"].update.err = try, "it crashed"
  tick()
  T.eq(R.st.rollout.stopped, "Computer 7: it crashed")
  T.eq(applying(), "")
  for _ = 1, 5 do tick() end
  T.eq(step(), "first")
  newRollout(true)
  T.eq(R.st.rollout.stopped, "Computer 7: it crashed", "it's saved")
  R:retry()
  T.eq(R.st.rollout.try, try + 1)
  T.eq(applying(), "7")
  T.eq(R:replyFor("7").try, try + 1)
end)

T.test("rollout: an undone bank update stops it and ends the pause", function()
  newRollout()
  toBank()
  bankU.build, bankU.status, bankU.target, bankU.try, bankU.err = 1, "failed", 2, R.st.rollout.try, "kept crashing"
  newRollout(true)
  tick()
  T.eq(R.st.rollout.stopped, "The bank: kept crashing")
  T.eq(select(2, R:replyFor("5")), nil)
  T.eq(applying(), "")
  R:retry()
  T.eq(step(), "prepare", "the bank downloads it again first")
end)

T.test("rollout: computers that can't pause stop it, unless you continue without them", function()
  newRollout()
  toBank()
  seen["5"].update.held, seen["6"].update.held = true, true
  T.contains(select(2, bankU.safe()), "computer 7")
  R:skip("7")
  T.eq(bankU.safe(), true)
  newRollout()
  toBank()
  clock = clock + 500
  tick()
  T.eq(R.st.rollout.stopped, nil)
  clock = clock + 200
  tick()
  T.contains(R.st.rollout.stopped, "waiting for computer 5, 6, 7")
  T.eq(select(2, R:replyFor("5")), nil)
  -- the bank doesn't restart before computers have had time to check in
  newRollout()
  toBank()
  for id in pairs(seen) do seen[id] = nil end
  newRollout(true)
  R.startedAt = clock
  T.eq(bankU.safe(), false)
end)

T.test("rollout: offline computers update when they come back", function()
  newRollout()
  offline["5"] = true
  begin("7")
  for _, id in ipairs({ "bank", "6", "7" }) do ready(id) end
  tick()
  T.eq(step(), "bank")
  bankDone()
  bankU.status = "current"
  tick()
  done("7")
  tick()
  R:continue()
  tick()
  T.eq(applying(), "6")
  done("6")
  tick()
  T.eq(applying(), "")
  T.eq(R.st.rollout.stopped, nil)
  offline["5"] = nil
  tick()
  T.eq(applying(), "5")
  -- but one that vanishes during its update stops the rollout
  offline["5"] = true
  tick()
  clock = clock + 290
  tick()
  T.eq(R.st.rollout.stopped, nil)
  clock = clock + 20
  tick()
  T.contains(R.st.rollout.stopped, "Computer 5 went offline")
end)

T.test("rollout: a new promotion doesn't change it, and pause and cancel work", function()
  newRollout()
  local ok, why = R:start("stable", { build = 2, sha256 = ("b"):rep(64) }, "7")
  T.eq(ok, false)
  T.contains(why, "has changed")
  begin("7")
  R.channels.stable = { build = 3, version = "0.9.2", size = 5, sha256 = ("c"):rep(64), minBank = 0 }
  local u = R:replyFor("5")
  T.eq({ u.build, u.sha256, u.size }, { 2, HASH, 100 })
  T.contains(R:plan("stable"), "Cancel the current rollout")
  for _, id in ipairs({ "bank", "5", "6", "7" }) do ready(id) end
  tick()
  R:pause(true)
  T.eq(select(2, R:replyFor("5")), nil)
  T.eq(bankU.want.apply, false)
  tick()
  T.eq(step(), "bank")
  R:pause(false)
  T.eq(bankU.want.apply, true)
  R:cancel()
  T.eq(R:replyFor("5"), nil)
  T.eq(bankU.want, nil)
  newRollout(true)
  T.eq(R.st.rollout, nil)
end)

T.test("rollout: channels for single computers, older builds, and builds that need a newer bank", function()
  newRollout()
  R.channels.beta = { build = 4, version = "0.9.2", size = 5, sha256 = HASH, minBank = 3 }
  T.contains(R:plan("beta"), "already has build 4")
  R:setChannel("7", "beta")
  T.contains(R:plan("beta"), "needs bank build 3")
  R.channels.beta.minBank = 1
  local why, p = R:plan("beta", "7")
  T.eq(why, nil)
  T.eq({ p.targets, p.bank }, { { "7" }, false })
  T.contains(R:plan("beta", "5"), "isn't in this rollout")
  why, p = R:plan("stable")
  T.eq({ why, p.targets, p.bank }, { nil, { "5", "6" }, true })
  -- one table on beta: the bank isn't restarted, and nobody is paused
  T.eq(R:start("beta", { build = 4, sha256 = HASH }, "7"), true)
  T.eq(bankU.want, nil)
  T.eq(R:replyFor("7").bank, 1)
  seen["7"].update = { build = 1, startup = 2, state = "ready", target = 4, try = R.st.rollout.try }
  tick()
  T.eq(step(), "first")
  T.eq(applying(), "7")
  T.eq(select(2, R:replyFor("5")), nil)
  -- going back needs approval
  newRollout()
  for _, id in ipairs({ "5", "6", "7" }) do seen[id].update.build = 3 end
  local ok, reason = begin("7")
  T.eq(ok, false)
  T.contains(reason, "older build")
  T.eq(R:start("stable", { build = 2, sha256 = HASH }, "7", true), true)
  T.eq(R:replyFor("5").older, true)
  -- 0.8.0 computers, and ones with an old startup file, need a visit
  newRollout()
  seen["5"].update, seen["6"].update.startup = nil, 1
  T.contains(R:needsVisit("5"), "older than 0.9.0")
  T.contains(R:needsVisit("6"), "old startup")
  T.eq(select(2, R:plan("stable")).targets, { "7" })
end)

T.test("rollout: says whether a build can be undone, and never guesses yes", function()
  newRollout()
  local e = R.channels.stable
  local function undo() return select(2, R:plan("stable")).undo end
  local function report(id, packages, data) seen[id].update.packages, seen[id].update.data = packages, data end
  T.eq(undo(), "unknown", "the list doesn't say")
  e.data = { bank = 1, atm = 1, roulette = 1, craps = 2 }
  bankU.report = function(self) return { build = self.build, state = self.status, startup = 2, packages = { "bank" }, data = { bank = 1 } } end
  report("5", { "roulette" }, { roulette = 1 })
  report("6", { "atm" }, { atm = 1 })
  T.eq(undo(), "unknown", "7 didn't say")
  report("7", { "roulette" }, { roulette = 1 })
  T.eq(undo(), "yes")
  report("7", { "roulette", "craps" }, { roulette = 1, craps = 2 })
  T.eq(undo(), "yes")
  report("7", { "roulette", "craps" }, { roulette = 1, craps = 1 })
  T.eq(undo(), "no")
  report("7", { "blackjack" }, { blackjack = 1 })
  T.eq(undo(), "unknown", "the list doesn't include it")
  report("7", {}, {})
  T.eq(undo(), "unknown")
  report("7", { "roulette" }, { roulette = 1 })
  seen["5"] = nil
  T.eq(undo(), "unknown", "one that's never checked in")
end)

T.test("rollout: the first computer is online, and if none are, the first one back goes first", function()
  newRollout()
  T.eq(R:pickFirst({ "5", "6", "7" }), "5")
  offline["5"] = true
  T.eq(R:pickFirst({ "5", "6", "7" }), "7", "a table before an ATM")
  offline["7"] = true
  T.eq(R:pickFirst({ "5", "6", "7" }), "6")
  offline["6"] = true
  T.eq(begin(), true)
  T.eq(R.st.rollout.first, nil)
  ready("bank")
  tick()
  bankDone()
  bankU.status = "current"
  tick()
  T.eq(step(), "first")
  clock = clock + 5000
  for _ = 1, 3 do tick() end
  T.eq(R.st.rollout.stopped, nil, "it waits as long as it takes")
  T.eq(applying(), "")
  offline["7"] = nil
  tick()
  T.eq(applying(), "7")
  done("7")
  tick()
  T.eq(step(), "check", "you still check it")
  offline["5"] = nil
  tick()
  T.eq(applying(), "")
  -- only the bank needed it
  newRollout()
  for _, id in ipairs({ "5", "6", "7" }) do done(id) end
  T.eq(begin(), true)
  ready("bank")
  tick()
  bankDone()
  bankU.status = "current"
  tick()
  tick()
  T.eq(step(), "done")
end)

T.test("rollout: the channel list is checked, and a failed check keeps the last one", function()
  newRollout()
  local body
  bankU.download = function(_, url)
    T.contains(url, "raw.githubusercontent.com/CrispyBacon1999/cc-casino/channels/channels.json")
    if body then return body end
    return nil, "Could not connect"
  end
  T.eq(R:check(), false)
  T.eq(R.channels.stable.build, 2)
  body = "{not json"
  T.eq(R:check(), false)
  T.eq(R.channels.stable.build, 2)
  body = textutils.serializeJSON({ stable = { build = 9, version = "1.0", size = 10, sha256 = HASH:upper(), data = { bank = 1 } },
    beta = { build = "9", version = "1.0", size = 10, sha256 = HASH }, evil = { build = 1 },
    nightly = { build = 10, version = "1.0", size = 10, sha256 = "../" .. HASH } })
  T.eq(R:check(), true)
  T.eq(R.channels, { stable = { build = 9, version = "1.0", size = 10, sha256 = HASH, minBank = 0, data = { bank = 1 } } })
  for _, bad in ipairs({ { bank = "1" }, { bank = 0 }, { 1 }, "x" }) do
    body = textutils.serializeJSON({ stable = { build = 9, version = "1.0", size = 10, sha256 = HASH, data = bad } })
    T.eq(R:check(), true)
    T.eq(R.channels.stable.data, nil)
  end
  T.eq(R.checkErr, nil)
end)

---------------------------------------------------------------- messages

T.test("check-ins: only signed requests get instructions, and reports are cleaned up", function()
  local Server = require("casino.bank.server")
  local me, key = os.getComputerID(), ("K"):rep(24)
  local S = Server.new({ s = { nodes = { ["42"] = { key = key, role = "atm" } } } })
  local asked = 0
  S.rollout = { replyFor = function(_, id) asked = asked + 1; T.eq(id, "42"); return { build = 2 }, true end }
  local function ask(update, k)
    local m = Net.seal(k or key, { kind = "req", from = 42, to = me, req = "a" .. asked, seq = 0,
      body = { op = "hello", version = "0.9.0", update = update } })
    local r = S:handle(m)
    return r and Net.unseal(key, r, "rep", 42)
  end
  local good = { build = 1, startup = 2, state = "ready", packages = { "atm" }, data = { atm = 3, other = "x" },
    target = 2, try = 1, held = true, err = ("x"):rep(500) }
  local r = ask(good)
  T.eq({ r.update.build, r.hold }, { 2, true })
  local info = S.seen["42"].update
  T.eq({ info.build, info.state, info.held, info.packages, info.data, #info.err }, { 1, "ready", true, { "atm" }, { atm = 3 }, 100 })
  -- 0.8.0 computers don't send this, so they get nothing new back
  r = ask(nil)
  T.eq({ r.ok, r.update, r.hold }, { true, nil, nil })
  for _, bad in ipairs({ { build = "1" }, { state = "evil" }, { startup = -1 }, { build = 1.5 } }) do
    r = ask(copy(good, bad))
    T.eq(r.update, nil)
    T.eq(S.seen["42"].update, nil)
  end
  local before = asked
  T.eq(ask(good, ("X"):rep(24)), nil, "forged")
  T.eq(asked, before)
end)

T.test("check-ins: forged, changed, old and replayed replies are ignored", function()
  local key, me = ("K"):rep(24), os.getComputerID()
  local function reply(k, change)
    local m = Net.seal(k, { kind = "rep", from = 9, to = me, req = "abc", body = { ok = true, update = { build = 2 } } })
    if change then change(m) end
    return m
  end
  T.eq(Net.unseal(key, reply(key), "rep", me).update.build, 2)
  T.eq(Net.unseal(key, reply(("X"):rep(24)), "rep", me), nil)
  T.eq(Net.unseal(key, reply(key, function(m) m.body = m.body:gsub("2", "3") end), "rep", me), nil)
  T.eq(Net.unseal(key, reply(key, function(m) m.req = "other" end), "rep", me), nil)
  T.eq(Net.unseal(key, reply(key), "rep", me, os.epoch("utc") + 60000), nil)
end)
