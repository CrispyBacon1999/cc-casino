-- The bank dashboard: what it shows, that it only reads the books, and that
-- its errors stay contained. Needs monitor "dash" (3x2 blocks or larger).
package.path = "/?.lua;/?/init.lua;" .. package.path
local Ledger = require("casino.bank.ledger")
local Dash = require("casino.bank.dashboard")
local Server = require("casino.bank.server")
local Store = require("casino.lib.store")
local Pix = require("casino.lib.pix")
local W = require("casino.table.widgets")
local T = ccunit

local KEY = ("K"):rep(24)
local GOOD = { modem = true, space = true, starting = false }

local function bank()
  fs.delete("/d"); fs.makeDir("/d")
  local L = Ledger.open("/d/bank")
  local S = Server.new(L)
  local seq = {}
  local function req(node, op)
    seq[node] = (seq[node] or 0) + 1
    local r = L:request(node, seq[node], op, textutils.serializeJSON(op))
    T.truthy(r.ok, tostring(r.err))
  end
  L:admin({ op = "enroll", node = "5", role = "table", name = "Game room", key = KEY })
  L:admin({ op = "enroll", node = "6", role = "atm", name = "ATM 1", key = KEY })
  req("6", { op = "openAccount", acct = "d7" })
  req("6", { op = "deposit", acct = "d7", amount = 5000 })
  L:admin({ op = "setName", acct = "d7", name = "SecretPlayer" })
  L:admin({ op = "toHouse", acct = "d7", amount = 3000 })
  return L, S, req
end
local function seen(S, id, o)
  S.seen[id] = { at = os.clock(), tables = {}, stock = {}, note = "", version = "0.8.0" }
  for k, v in pairs(o or {}) do S.seen[id][k] = v end
end
local function online(S)
  seen(S, "5", { tables = { { name = "Roulette 1", game = "roulette" }, { name = "Craps 1", game = "craps" } } })
  seen(S, "6", { stock = { { item = "minecraft:iron_ingot", count = 64 }, { item = "minecraft:diamond", count = 31 } } })
end
local function alerts(L, S, o)
  local out = {}
  for i, a in ipairs(Dash.snapshot(L, S, o or GOOD).alerts) do out[i] = a.text end
  return out
end
local function fake(w, h) return { w = w, h = h, canvas = Pix.canvas(w, h) } end
local function text(screen)
  local rows = {}
  for y = 1, screen.h do rows[y] = table.concat(screen.canvas.ch[y]) end
  return table.concat(rows, "\n")
end

T.test("totals, tables, profit, ATM stock and computers are right", function()
  local L, S, req = bank()
  online(S)
  req("5", { op = "wager", tbl = "Roulette 1", acct = "d7", amount = 100, risk = 100 })
  req("5", { op = "settle", tbl = "Roulette 1", acct = "d7", credit = 0, stakeAfter = 0, riskAfter = 0 })
  req("5", { op = "wager", tbl = "Craps 1", acct = "d7", amount = 40, risk = 60 })
  local st = Dash.snapshot(L, S, GOOD)
  T.eq({ st.totals.house, st.totals.reserved, st.totals.cards, st.totals.stakes }, { 3100, 60, 1860, 40 })
  T.eq({ st.tables[1].name, st.tables[1].profit, st.tables[1].playing, st.tables[1].open }, { "Roulette 1", 100, 0, true })
  -- bets still in play aren't profit yet
  T.eq({ st.tables[2].name, st.tables[2].profit, st.tables[2].playing }, { "Craps 1", 0, 40 })
  T.eq(st.atms[1].stock, { { item = "Iron ingot", count = 64 }, { item = "Diamond", count = 31 } })
  T.eq({ st.computers[1].name, st.computers[1].state }, { "Game room", "online" })
  T.eq(st.alerts, {})
end)

T.test("renamed tables show their new name once, and check-ins still find their settings", function()
  local L, S, req = bank()
  online(S)
  req("5", { op = "wager", tbl = "Craps 1", acct = "d7", amount = 40, risk = 60 })
  L:admin({ op = "renameTable", node = "5", tbl = "Craps 1", name = "Dice Den" })
  L:admin({ op = "renameNode", node = "5", name = "Back room" })
  local st = Dash.snapshot(L, S, GOOD)
  T.eq(#st.tables, 2)
  T.eq({ st.tables[2].name, st.tables[2].game, st.tables[2].playing }, { "Dice Den", "craps", 40 })
  T.eq(st.computers[1].name, "Back room")
  local Net = require("casino.lib.net")
  local me = os.getComputerID()
  local r = S:handle(Net.seal(KEY, { kind = "req", from = 5, to = me, req = "a1",
    body = { op = "hello", tables = { { name = "Craps 1", game = "craps" }, { name = "Roulette 1", game = "roulette" } } } }))
  local settings = Net.unseal(KEY, r, "rep", 5).settings
  T.eq({ settings["Craps 1"].title, settings["Craps 1"].max }, { "Dice Den", 500 })
  T.eq(settings["Roulette 1"].title, "Roulette 1")
end)

T.test("problems: house funds, modem, disk, offline computers, notes and empty vaults", function()
  local L, S = bank()
  T.eq(alerts(L, S), { "Game room is offline", "ATM 1 is offline" })
  T.eq(alerts(L, S, { modem = true, space = true, starting = true }), {}) -- give them time to check in
  online(S)
  T.eq(alerts(L, S, { modem = false, space = false }), { "The bank has no modem", "The bank's disk is almost full" })
  seen(S, "5", { note = "Craps 1: seat 2's screen is missing" })
  seen(S, "6")
  T.eq(alerts(L, S), { "Game room: Craps 1: seat 2's screen is missing", "ATM 1: the vault is empty" })
  S.seen["5"].at = os.clock() - 60
  T.eq(alerts(L, S)[1], "Game room is offline") -- serious ones come first
  online(S)
  L:admin({ op = "fromHouse", acct = "d7", amount = 3000 })
  T.eq(alerts(L, S), { "No house funds: bets are refused" })
end)

T.test("problems: funds nearly all in use, and revoked computers with money to sort out", function()
  local L, S, req = bank()
  online(S)
  req("5", { op = "wager", tbl = "Craps 1", acct = "d7", amount = 100, risk = 2800 })
  req("6", { op = "cashoutHold", acct = "d7", amount = 50 })
  T.eq(alerts(L, S), { "House funds are almost all in use" })
  S.seen["5"].at = os.clock() - 60
  T.eq(alerts(L, S)[1], "Game room is offline with money in play")
  L:admin({ op = "revoke", node = "5" }); L:admin({ op = "revoke", node = "6" })
  local a = alerts(L, S)
  T.contains(a, "Game room: revoked with bets to refund")
  T.contains(a, "ATM 1: revoked with a cash-out open")
  L:admin({ op = "refundTable", node = "5" }); L:admin({ op = "closeHold", node = "6", spent = 0 })
  T.eq(alerts(L, S), {})
  T.eq(Dash.snapshot(L, S, GOOD).tables, {}); T.eq(Dash.snapshot(L, S, GOOD).atms, {})
end)

T.test("it never changes the books, and never shows players", function()
  local L, S, req = bank()
  online(S)
  req("5", { op = "wager", tbl = "Craps 1", acct = "d7", amount = 40, risk = 60 })
  local before = textutils.unserialize(textutils.serialize(L.s, { allow_repetitions = true }))
  local log = Store.readAll("/d/bank/books.log")
  -- any write to the books while drawing is an error
  local guard
  guard = function(t) return setmetatable({}, { __newindex = function() error("wrote to the books", 2) end,
    __index = function(_, k) local v = t[k]; return type(v) == "table" and guard(v) or v end,
    __pairs = function() return function(_, k)
      local nk, v = next(t, k)
      return nk, type(v) == "table" and guard(v) or v
    end, nil, nil end }) end
  local view = setmetatable({ s = guard(L.s) }, { __index = L })
  local sc = fake(82, 40)
  local st = Dash.snapshot(view, S, GOOD)
  for page = 1, Dash.draw(sc, st, { 1, 2, 3 }, 1) do
    Dash.draw(sc, st, { 1, 2, 3 }, page)
    T.eq(text(sc):find("SecretPlayer"), nil); T.eq(text(sc):find("d7", 1, true), nil); T.eq(text(sc):find("#7", 1, true), nil)
  end
  T.eq(textutils.unserialize(textutils.serialize(L.s, { allow_repetitions = true })), before)
  T.eq(Store.readAll("/d/bank/books.log"), log)
end)

T.test("pages: every line is on exactly one, and headings stay with their lists", function()
  for n = 1, 40 do
    local lines = {}
    for i = 1, n do lines[i] = { left = tostring(i), head = i % 5 == 1 } end
    for rows = 4, 20 do
      local pages, k = Dash.pages(lines, rows), 0
      for _, p in ipairs(pages) do
        T.truthy(#p <= rows and #p > 0)
        for _, l in ipairs(p) do k = k + 1; T.eq(l, lines[k]) end
        T.truthy(not p[#p].head or k == n, "a heading is alone at the end of a page")
      end
      T.eq(k, n)
    end
  end
end)

T.test("a big casino with huge amounts fits on every monitor size", function()
  local L, S = bank()
  local list = {}
  for i = 1, 8 do list[i] = { name = "A very long table name " .. i, game = "blackjack" } end
  seen(S, "5", { tables = list, note = ("long note "):rep(6) })
  seen(S, "6", { stock = { { item = "somemod:" .. ("very_long_item_name"):rep(3), count = 999999999 } } })
  for i = 10, 30 do L:admin({ op = "enroll", node = tostring(i), role = "table", name = "Computer number " .. i, key = KEY }) end
  local st = Dash.snapshot(L, S, GOOD)
  st.totals.house, st.totals.reserved, st.totals.cards, st.totals.sum = 999999999999, 999999999998, 999999999999, 999999999999
  st.tables[1].profit, st.tables[1].playing = -999999999999, 999999999999
  -- text must never run past its column, and the block font only gets digits
  local real = W.title
  W.title = function(c, x, y, w, t, ...)
    T.eq(t:find("[^%u%d ]"), nil, t)
    T.truthy(W.bigWidth(t) <= w * 2, "too wide: " .. t)
    return real(c, x, y, w, t, ...)
  end
  local ok, err = pcall(function()
    for _, size in ipairs({ { 57, 24 }, { 79, 38 }, { 82, 40 }, { 100, 30 }, { 110, 52 } }) do
      for _, points in ipairs({ {}, { 5 }, { 5, 5, 5 }, { 1, 999999999999, 3 } }) do
        local sc = fake(size[1], size[2])
        local textReal = sc.canvas.text
        sc.canvas.text = function(self, x, y, t, ...)
          T.truthy(x >= 1 and x + #t - 1 <= size[1] and y >= 1 and y <= size[2], ("%d,%d %q on %dx%d"):format(x, y, t, size[1], size[2]))
          return textReal(self, x, y, t, ...)
        end
        local n = Dash.draw(sc, st, points, 1)
        T.truthy(n >= 1)
        for p = 1, n + 1 do Dash.draw(sc, st, points, p) end
      end
      sleep(0)
    end
  end)
  W.title = real
  if not ok then error(err, 0) end
end, { timeout = 60 })

-- run the real task beside fn
local function running(d, fn)
  local failed
  parallel.waitForAny(function() d:run() end, function()
    local ok, err = pcall(fn)
    if not ok then failed = err end
  end)
  if failed then error(failed, 0) end
end

T.test("on a real monitor: it draws, updates, changes page by touch, and reconnects", function()
  local L, S = bank()
  online(S)
  for i = 10, 30 do L:admin({ op = "enroll", node = tostring(i), role = "table", name = "Computer " .. i, key = KEY }) end
  local d = Dash.new(L, S, "/d/screen.dat")
  running(d, function()
    sleep(0.3); T.eq(d:status(), "off")
    d:choose("dash"); sleep(0.5)
    T.eq(d:status(), "dash"); T.contains(text(d.screen), "3,000 credits")
    L:admin({ op = "toHouse", acct = "d7", amount = 500 })
    sleep(2.5); T.contains(text(d.screen), "3,500 credits")
    T.truthy(d.pageCount > 1)
    local page = d.page
    os.queueEvent("monitor_touch", "dash", 5, 5); sleep(0.2)
    T.eq(d.page, page % d.pageCount + 1)
    T.eq(L.s.house, 3500) -- touching changes nothing else
    os.queueEvent("peripheral_detach", "dash"); sleep(0.2)
    T.contains(d:status(), "not found")
    os.queueEvent("peripheral", "dash"); sleep(0.2)
    T.eq(d:status(), "dash")
    d:choose(nil); sleep(0.2); T.eq(d:status(), "off")
  end)
end, { timeout = 30 })

T.test("the monitor choice is saved, and a damaged file only turns the display off", function()
  local L, S = bank()
  Dash.new(L, S, "/d/screen.dat"):choose("dash")
  T.eq(Dash.new(L, S, "/d/screen.dat").name, "dash")
  Dash.new(L, S, "/d/screen.dat"):choose(nil, true) -- choosing again, then cancelled
  T.eq(Dash.new(L, S, "/d/screen.dat").name, "dash")
  local f = fs.open("/d/screen.dat", "w"); f.write("rubbish"); f.close()
  local d = Dash.new(L, S, "/d/screen.dat")
  T.eq(d.name, nil)
  d:choose("dash"); T.eq(Dash.new(L, S, "/d/screen.dat").name, "dash")
  local gone = Dash.new(L, S, "/d/screen.dat")
  gone:choose("no_such_monitor")
  running(gone, function() sleep(0.5); T.contains(gone:status(), "not found") end)
end, { timeout = 20 })

T.test("an error in the display never reaches the bank, and it recovers", function()
  local L, S = bank()
  online(S)
  local d = Dash.new(L, S, "/d/screen.dat")
  local real = Dash.snapshot
  Dash.snapshot = function() error("broken display", 0) end
  local ok, err = pcall(running, d, function()
    d:choose("dash"); sleep(3)
    T.contains(d:status(), "error"); T.contains(d.err, "broken display")
    -- the bank still works while the display is broken
    T.truthy(L:admin({ op = "toHouse", acct = "d7", amount = 10 }))
    Dash.snapshot = real
    sleep(13); T.eq(d:status(), "dash"); T.contains(text(d.screen), "3,010 credits")
  end)
  Dash.snapshot = real
  if not ok then error(err, 0) end
end, { timeout = 40 })

T.test("warnings are always shown in full, and it isn't ALL GOOD before check-ins", function()
  local L, S = bank()
  online(S)
  local notes = { "Craps 1: seat 2's screen is missing and seat 3's drive is too", ("x"):rep(60), "short" }
  for _, note in ipairs(notes) do
    seen(S, "5", { note = note })
    local st = Dash.snapshot(L, S, GOOD)
    for _, width in ipairs({ 28, 29, 50 }) do
      local shown = ""
      for _, l in ipairs(Dash.lines(st, width)) do
        T.truthy(#l.left <= width)
        if l.color == Dash.C.orange and not l.head then shown = shown .. l.left:sub(3) end
      end
      T.eq((shown:gsub(" ", "")), (("Game room: " .. note):gsub(" ", "")))
    end
  end
  S.seen = {}
  local sc = fake(57, 24)
  Dash.draw(sc, Dash.snapshot(L, S, { modem = true, space = true, starting = true }), {}, 1)
  T.contains(text(sc), "CHECKING"); T.eq(text(sc):find("ALL GOOD"), nil); T.eq(text(sc):find("Nothing to fix"), nil)
  online(S)
  Dash.draw(sc, Dash.snapshot(L, S, GOOD), {}, 1)
  T.contains(text(sc), "ALL GOOD")
end)

T.test("the graph has no gaps: below its top edge, every cell is filled", function()
  local L, S = bank()
  local sc = fake(57, 24)
  for _, points in ipairs({ { 5, 5 }, { 1, 9 }, { 9, 1 }, { 3, 8, 2, 9, 4, 4, 7, 1, 6 } }) do
    Dash.draw(sc, Dash.snapshot(L, S, GOOD), points, 1)
    for x = 2, 26 do
      local filled = false
      for y = 19, 23 do
        local c = sc.canvas
        local solid = c.ch[y][x] == " " and c.bg[y][x] == Dash.C.blue
        T.truthy(not filled or solid, ("a gap at %d,%d"):format(x, y))
        filled = filled or solid
      end
    end
  end
end)

T.test("the graph keeps a limited number of points, and a still display sends nothing", function()
  local L, S = bank()
  online(S)
  local d = Dash.new(L, S, "/d/none.dat")
  for i = 1, 100 do d.sampled = nil; d:sample() end
  T.eq(#d.points, 48)
  d:sample(); T.eq(#d.points, 48) -- too soon for another
  local sc = fake(57, 24)
  local win = window.create(term.current(), 1, 1, 57, 24, false)
  local st = Dash.snapshot(L, S, GOOD)
  Dash.draw(sc, st, d.points, 1); sc.canvas:flush(win)
  Dash.draw(sc, st, d.points, 1); T.eq(sc.canvas:flush(win), 0)
end)
