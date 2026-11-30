-- The bank's Updates page: what it shows and what each key does. The rollout
-- is real; its computers and GitHub aren't.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Updater = require("casino.lib.updater")
local T = ccunit

local HASH = "3f9a02c7" .. ("0"):rep(52) .. "e81b"
local R, L, S, offline, logged, Updates, bankU

local realNew = Updater.new
Updater.new = function()
  bankU = { build = 137, status = "current", reply = function() end }
  function bankU:report()
    return { build = self.build, state = self.status, startup = 2, packages = { "bank" }, data = { bank = 1 }, err = self.err,
      target = self.target, try = self.try, undone = self.undone }
  end
  return bankU
end
local Rollout = require("casino.bank.rollout")

local function new()
  fs.delete("/up.dat")
  offline, logged = { ["8"] = true }, {}
  local function pc(build, pkg) return { version = "0.9.0", update = { build = build, startup = 2, state = "current", packages = { pkg },
    data = { [pkg] = 1 } } } end
  L = { s = { nodes = { ["6"] = { name = "Main ATM", role = "atm" }, ["7"] = { name = "Roulette 1", role = "table" },
    ["8"] = { name = "Craps 1", role = "table" }, ["9"] = { name = "Blackjack 1", role = "table" },
    ["12"] = { name = "Roulette 2", role = "table" }, ["13"] = { name = "Gone", role = "table", revoked = true } } } }
  S = { seen = { ["6"] = pc(137, "atm"), ["7"] = pc(137, "roulette"), ["8"] = pc(137, "craps"), ["9"] = pc(142, "blackjack"),
    ["12"] = { version = "0.8.0" } } }
  function S:online(id) return self.seen[id] ~= nil and not offline[id] end
  R = Rollout.new({ path = "/up.dat", ledger = L, server = S })
  R.startedAt = os.clock() - 100
  R.checkedAt = os.clock() - 250
  R.channels = { stable = { build = 142, version = "0.9.1", size = 100, sha256 = HASH, minBank = 0,
    data = { bank = 1, atm = 1, roulette = 1, craps = 1, blackjack = 1 } } }
  Updates = require("casino.bank.updates")
  Updates.open({ rollout = R, ledger = L, server = S, audit = function(e) logged[#logged + 1] = e.op.op end })
end
local function r() return R.st.rollout end
local function ready(id)
  local u = id == "bank" and bankU or S.seen[id].update
  if id == "bank" then u.status = "ready" else u.state = "ready" end
  u.target, u.try = r().build, r().try
end
local function done(id) S.seen[id].update.build, S.seen[id].update.state = 142, "current" end

-- Run the page with a script, then close it. Records the screen as it goes.
local win
local function screen()
  local out = {}
  local _, h = win.getSize()
  for y = 1, h do out[y] = (win.getLine(y)) end
  return table.concat(out, "\n")
end
local function shows(text) T.contains(screen(), text) end
local function hides(text) T.eq(screen():find(text, 1, true), nil, text .. "\n" .. screen()) end
local function page(script)
  local failed
  win = window.create(term.current(), 1, 1, 51, 19, true)
  local old = term.redirect(win)
  local closed
  parallel.waitForAny(function() Updates.run() closed = true end, function()
    sleep(0.1)
    local ok, err = pcall(script)
    if not ok then failed = err end
  end)
  term.redirect(old)
  if failed then error(failed, 0) end
  return closed
end
local function key(c) os.queueEvent("char", c) sleep(0.15) end
local function answer(text) -- for prompts that use read()
  for c in text:gmatch(".") do os.queueEvent("char", c) end
  os.queueEvent("key", keys.enter, false)
  sleep(0.15)
end

T.test("home: every computer's build and status, matching the approved design", function()
  new()
  T.eq({ Updates.summary(R) }, { "build 142 is ready", colors.yellow })
  page(function()
    local want = {
      "UPDATES", "Stable    0.9.1, build 142", "checked 4 min ago",
      "Computer            Build  Status",
      "Bank                137    update ready",
      "6  Main ATM         137    update ready",
      "7  Roulette 1       137    update ready",
      "8  Craps 1          137    offline",
      "9  Blackjack 1      142    up to date",
      "12 Roulette 2       0.8.0  needs a visit",
      "Players aren't interrupted until you approve it.",
      "[U]pdate  [C]heck now  c[H]annel  [B]ack" }
    for _, text in ipairs(want) do shows(text) end
    hides("Gone")
    -- keys from other pages do nothing
    for c in ("ynprs"):gmatch(".") do key(c) end
    shows("[U]pdate")
    T.eq(r(), nil)
  end)
  R.checkErr = "Could not connect"
  page(function() shows("Can't check GitHub: Could not connect") end)
  T.eq(page(function() key("b") sleep(1) end), true, "B closes it")
end)

T.test("approve: shows exactly what will happen, and N changes nothing", function()
  new()
  page(function()
    key("u")
    local want = { "UPDATE TO 0.9.1 (BUILD 142)?", "Channel       stable", "SHA-256       3f9a 02c7 ... e81b",
      "Can be undone yes", "1. Everyone online downloads it. Play goes on.", "2. Tables and ATMs pause; the bank restarts.",
      "3. Roulette 1 updates, then waits for you.", "4. The others update, one at a time.",
      "Offline: Craps 1. It updates when it's back.", "Needs a visit: Roulette 2.", "It stops at the first failure.",
      "[Y]es, update  [F]irst table  [N]o" }
    for _, text in ipairs(want) do shows(text) end
    key("x")
    key("n")
    shows("[U]pdate")
    T.eq(r(), nil)
    -- choose which goes first: not one that's offline
    key("u") key("f")
    shows("3. Craps 1 (offline)")
    answer("3")
    shows("so it can't go first")
    answer("")
    shows("3. Roulette 1 updates")
    key("f") answer("1")
    shows("3. Main ATM updates")
    key("y")
    shows("UPDATING TO 0.9.1 (BUILD 142)")
    T.eq({ r().build, r().first, r().targets, r().sha256 }, { 142, "6", { "6", "7", "8" }, HASH })
    T.eq(logged, { "updateStart" })
  end)
end)

T.test("approve: a new build promoted while you're reading isn't started", function()
  new()
  page(function()
    key("u")
    shows("BUILD 142")
    R.channels.stable = { build = 143, version = "0.9.2", size = 5, sha256 = ("b"):rep(64), minBank = 0 }
    key("y")
    shows("The channel has changed")
    T.eq(r(), nil)
  end)
end)

T.test("approve: warns about undo and older builds, and older ones need a second yes", function()
  new()
  R.channels.stable.data.roulette = 2
  page(function() key("u") shows("Can be undone no") end)
  R.channels.stable.data = nil
  page(function() key("u") shows("Can be undone unknown") end)
  new()
  bankU.build = 150
  page(function()
    key("u")
    shows("this goes back to an older build")
    key("y")
    shows("Go back to build 142?")
    answer("n")
    T.eq(r(), nil)
    key("u") key("y") answer("y")
    T.eq(r().older, true)
  end)
end)

T.test("watching an update: each step, pause, skip, continue and cancel", function()
  new()
  R:start("stable", { build = 142, sha256 = HASH }, "7")
  page(function()
    shows("Downloading. Play goes on.")
    ready("6") sleep(1.2)
    shows("6  Main ATM         137    ready")
    shows("7  Roulette 1       137    waiting")
    key("c")
    T.eq(r().step, "prepare", "C does nothing yet")
    key("p")
    shows("Paused. Nothing else will update.")
    T.eq(r().paused, true)
    key("r")
    T.eq(r().paused, nil)

    ready("bank") ready("7")
    R:step() sleep(1.2)
    T.eq(r().step, "bank")
    shows("Pausing: Main ATM, Roulette 1, Blackjack 1")
    S.seen["6"].update.held = true
    sleep(1.2)
    shows("6  Main ATM         137    paused")
    key("p") shows("6  Main ATM         137    ready") key("r")
    shows("[S]kip waiting")
    key("s")
    shows("Still busy: Roulette 1, Blackjack 1") -- everyone pauses, even if they're up to date
    answer("n")
    T.eq(r().skip, {})
    key("s") answer("y")
    T.eq(r().skip["7"], true)
    shows("Restarting the bank.")

    bankU.build, bankU.status = 142, "trial"
    sleep(1.2)
    shows("Checking that the bank's new build works.")
    shows("Bank                142    checking it works")
    bankU.status = "current"
    R:step() sleep(1.2)
    shows("Updating Roulette 1.")
    done("7")
    R:step() sleep(1.2)
    local want = { "Check Roulette 1, then press C to continue.", "Bank                142    updated",
      "7  Roulette 1       142    updated: check it", "6  Main ATM         137    ready", "8  Craps 1          137    offline",
      "9  Blackjack 1      142    up to date", "Play a round at Roulette 1 before continuing.",
      "[C]ontinue  [P]ause  ca[N]cel  [B]ack" }
    for _, text in ipairs(want) do shows(text) end
    T.eq({ Updates.summary(R) }, { "check Roulette 1, then U", colors.lime })
    key("c")
    T.eq(r().step, "rest")
    shows("Starting the next one.")
    R:step() sleep(1.2)
    shows("Updating Main ATM.")
    done("6")
    R:step() R:step() sleep(1.2)
    shows("Waiting for offline computers.")
    key("n")
    shows("stay on build 142")
    answer("n")
    T.truthy(r())
    key("n") answer("y")
    T.eq(r(), nil)
    shows("[U]pdate")
  end)
  T.eq(logged, { "updatePause", "updateResume", "updatePause", "updateResume", "updateSkip", "updateSkip", "updateContinue", "updateCancel" })
end, { timeout = 60 })

T.test("a stopped update says why, and Retry starts that step again", function()
  new()
  R:start("stable", { build = 142, sha256 = HASH }, "7")
  r().step, bankU.build = "first", 142
  local u = S.seen["7"].update
  u.state, u.target, u.try, u.err, u.undone = "failed", 142, r().try, "it kept crashing: " .. ("long reason "):rep(6), true
  R:step()
  T.eq({ Updates.summary(R) }, { "STOPPED - press U", colors.red })
  page(function()
    local want = { "UPDATE STOPPED", "Computer 7: it kept crashing", "Its old build is back and running.",
      "7  Roulette 1       137    undone", "No other computers will update. Retry tries",
      "build 142 again, even if a newer one is out.", "[R]etry  ca[N]cel  [B]ack" }
    for _, text in ipairs(want) do shows(text) end
    key("c") key("p")
    T.truthy(r().stopped)
    local try = r().try
    key("r")
    T.eq({ r().stopped, r().step, r().try }, { nil, "first", try + 1 })
    shows("Updating Roulette 1.")
  end)
end)

T.test("channels: one table on beta, and nightly needs a yes", function()
  new()
  R.channels.beta = { build = 145, version = "0.9.2", size = 5, sha256 = HASH, minBank = 0 }
  page(function()
    key("h") answer("3") answer("2") -- Roulette 1, beta
    T.eq(R:channelOf("7"), "beta")
    shows("7  Roulette 1       137    update ready (beta)")
    key("u")
    shows("Stable: build 142, for 3 computers")
    shows("Beta: build 145, for 1 computer")
    answer("2")
    shows("BUILD 145")
    shows("2. Roulette 1 updates")
    hides("the bank restarts")
    hides("[F]irst")
    key("n")
    key("h") answer("1") answer("3")
    shows("real balances")
    answer("n")
    T.eq(R.st.channel, "stable")
    key("h") answer("3") answer("4")
    T.eq(R:channelOf("7"), "stable")
    key("h") answer("")
    shows("[U]pdate")
  end)
  T.eq(logged, { "updateChannel", "updateChannel" })
end)

T.test("long lists have pages, and nothing runs off the screen", function()
  new()
  for i = 20, 45 do
    L.s.nodes[tostring(i)] = { name = "A table with a very long name", role = "table" }
    S.seen[tostring(i)] = { version = "0.9.0", update = { build = 1234567, startup = 2, state = "current", packages = {}, data = {} } }
  end
  page(function()
    shows("< 1/4 >")
    for _ = 1, 6 do os.queueEvent("key", keys.right, false) sleep(0.1) end
    shows("< 4/4 >")
    shows("45 A table with a ")
    for _ = 1, 6 do os.queueEvent("key", keys.left, false) sleep(0.1) end
    shows("6  Main ATM")
    shows("[U]pdate")
  end)
  Updater.new = realNew
end)
