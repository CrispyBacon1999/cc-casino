-- The bank's books: rules, recovery, and random operations that must balance.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Store = require("casino.lib.store")
local Ledger = require("casino.bank.ledger")
local T = ccunit

local KEY = ("K"):rep(24)
local function new(dir)
  fs.delete(dir)
  local L = Ledger.open(dir)
  local S = { L = L, seq = {} }
  function S.req(node, body, seq)
    seq = seq or (S.seq[node] or 0) + 1
    local r = S.L:request(node, seq, body, textutils.serializeJSON(body))
    if r.final then S.seq[node] = seq end
    return r
  end
  function S.admin(op) local ok, e = S.L:admin(op); T.truthy(ok, tostring(e)); return e end
  function S.house() return S.L.s.house end
  function S.bal(a) return S.L.s.accounts[a].bal end
  S.admin({ op = "enroll", node = "5", role = "table", name = "Table", key = KEY })
  S.admin({ op = "enroll", node = "6", role = "atm", name = "ATM", key = KEY })
  for _, a in ipairs({ "d1", "d2", "d3" }) do
    S.req("6", { op = "openAccount", acct = a })
    S.req("6", { op = "deposit", acct = a, amount = 1000 })
  end
  S.admin({ op = "toHouse", acct = "d3", amount = 1000 })
  return S
end
local function bet(a, n, risk) return { op = "wager", tbl = "T1", acct = a, amount = n, risk = risk or n } end
local function pay(a, credit, st, risk) return { op = "settle", tbl = "T1", acct = a, credit = credit, stakeAfter = st or 0, riskAfter = risk or 0 } end

T.test("win, lose, push and bets that stay up", function()
  local S = new("/b1")
  T.eq(S.req("5", bet("d1", 100)).bal, 900)
  T.eq(S.req("5", pay("d1", 200)).bal, 1100)
  T.eq(S.house(), 900)
  S.req("5", bet("d1", 100)); S.req("5", pay("d1", 0))
  T.eq(S.house(), 1000)
  S.req("5", bet("d1", 60, 70)); S.req("5", pay("d1", 70, 60, 70)) -- place bet wins and stays
  T.eq(S.bal("d1"), 1010); T.eq(S.house(), 930)
  S.req("5", pay("d1", 60))
  T.eq(S.bal("d1"), 1070)
  T.eq(next(S.L.s.pos), nil)
end)

T.test("a table can't pay more than it reserved, grow a stake, or use another table's", function()
  local S = new("/b2")
  S.req("5", bet("d1", 100, 50))
  T.eq(S.req("5", pay("d1", 151)).err, "payout is over the reserve")
  T.eq(S.req("5", pay("d1", 100, 100, 0)).err, "payout is over the reserve")
  T.eq(S.req("5", pay("d1", 0, 101)).err, "stake can't grow")
  T.eq(S.req("5", pay("d2", 0)).err, "no such position")
  S.admin({ op = "enroll", node = "8", role = "table", name = "Other", key = KEY })
  local stolen = pay("d1", 100); stolen.node = "5" -- a node field in the message is ignored
  T.eq(S.req("8", stolen).err, "no such position")
  T.eq(S.req("5", pay("d1", 150)).ok, true)
end)

T.test("wagers are refused when they should be", function()
  local S = new("/b3")
  T.eq(S.req("5", bet("d1", 1001, 0)).err, "not enough credits")
  T.eq(S.req("5", bet("d1", 1, 1001)).err, "over the house limit")
  T.eq(S.req("5", bet("d9", 1)).err, "unknown card")
  for _, n in ipairs({ 0, -5, 1.5, 1e13, "5" }) do T.eq(S.req("5", bet("d1", n, 0)).err, "bad amount") end
  T.eq(S.req("5", bet("d1", 1, -1)).err, "bad amount")
  S.req("5", bet("d1", 10, 600))
  T.eq(S.req("5", bet("d2", 10, 401)).err, "over the house limit")
  local ok, err = S.L:admin({ op = "fromHouse", acct = "d3", amount = 401 })
  T.eq(ok, false); T.contains(err, "bets in play")
  S.admin({ op = "freeze", acct = "d1", frozen = true })
  T.eq(S.req("5", bet("d1", 1, 1)).err, "card is frozen")
  T.eq(S.req("5", pay("d1", 610)).ok, true) -- bets in play still settle
end)

T.test("if the house can't cover bets left up, the win is paid and they can be returned", function()
  local S = new("/b4")
  S.req("5", bet("d1", 100, 700))
  S.req("5", bet("d2", 100, 300))
  local r = S.req("5", pay("d1", 700, 100, 700))
  T.eq(r.ok, true); T.eq(r.overLimit, true)
  T.eq(S.house(), 300)
  T.eq(S.req("5", pay("d1", 100)).ok, true)
  T.eq(S.req("5", pay("d2", 400)).ok, true)
  T.eq(S.house(), 0)
end)

T.test("roles: tables can't deposit, ATMs can't bet, nobody can send admin actions", function()
  local S = new("/b5")
  T.eq(S.req("5", { op = "deposit", acct = "d1", amount = 5 }).err, "not allowed")
  T.eq(S.req("6", bet("d1", 5)).err, "not allowed")
  for _, n in ipairs({ "5", "6" }) do
    T.eq(S.req(n, { op = "fromHouse", acct = "d1", amount = 5 }).err, "not allowed")
    T.eq(S.req(n, { op = { "x" } }).err, "not allowed")
  end
  T.eq(S.req("99", bet("d1", 5)).err, "not enrolled")
  T.eq(S.L:admin({ op = "deposit", acct = "d1", amount = 5 }), false)
end)

T.test("sequence numbers: a repeat gets the saved reply, anything else is refused", function()
  local S = new("/b6")
  local op = { op = "deposit", acct = "d1", amount = 50 }
  local n = S.seq["6"] + 1
  T.eq(S.req("6", op, n).bal, 1050)
  T.eq(S.req("6", op, n).bal, 1050)
  T.eq(S.bal("d1"), 1050)
  T.eq(S.req("6", { op = "deposit", acct = "d1", amount = 51 }, n).err, "bad sequence")
  T.eq(S.req("6", op, n - 1).err, "bad sequence")
  T.eq(S.req("6", op, n + 2).err, "bad sequence")
  local no = S.req("5", bet("d1", 5000, 0), 1)
  S.req("6", { op = "deposit", acct = "d1", amount = 9000 }, n + 1)
  T.eq(S.req("5", bet("d1", 5000, 0), 1), no) -- a refusal stays a refusal
  S.L:close()
  S.L = Ledger.open("/b6")
  T.eq(S.req("6", { op = "deposit", acct = "d1", amount = 9000 }, n + 1).bal, 10050)
  T.eq(S.bal("d1"), 10050)
end)

T.test("cash-out: hold, partial payment, and one at a time", function()
  local S = new("/b7")
  T.eq(S.req("6", { op = "cashoutHold", acct = "d1", amount = 300 }).bal, 700)
  T.eq(S.req("6", { op = "cashoutHold", acct = "d2", amount = 1 }).err, "ATM is busy")
  T.eq(S.req("6", { op = "cashoutDone", spent = 301 }).err, "bad amount")
  T.eq(S.req("6", { op = "cashoutDone", spent = 250 }).bal, 750)
  T.eq(S.req("6", { op = "cashoutDone", spent = 0 }).err, "no cash-out in progress")
  T.eq(S.L.s.outTotal, 250)
end)

T.test("replacing a card moves its balance and later winnings", function()
  local S = new("/b8")
  S.req("5", bet("d1", 100))
  S.admin({ op = "replaceCard", acct = "d1", to = "d2" })
  T.eq(S.bal("d1"), 0); T.eq(S.bal("d2"), 1900)
  S.req("5", pay("d1", 200))
  T.eq(S.bal("d2"), 2100)
  T.eq(S.req("6", { op = "deposit", acct = "d1", amount = 5 }).bal, 2105)
  T.eq(S.req("5", bet("d1", 1)).err, "card is frozen")
  T.eq(S.L:admin({ op = "freeze", acct = "d1", frozen = false }), false)
  T.eq(S.L:admin({ op = "replaceCard", acct = "d2", to = "d1" }), false)
end)

T.test("lost computers: revoke first, then refund; never enroll over open bets", function()
  local S = new("/b9")
  S.req("5", bet("d1", 100))
  S.req("6", { op = "cashoutHold", acct = "d2", amount = 100 })
  T.eq(S.L:admin({ op = "refundTable", node = "5" }), false)
  T.eq(S.L:admin({ op = "enroll", node = "5", role = "table", name = "x", key = KEY }), false)
  S.admin({ op = "revoke", node = "5" }); S.admin({ op = "revoke", node = "6" })
  T.eq(S.req("5", pay("d1", 200)).err, "not enrolled")
  T.eq(S.L:admin({ op = "enroll", node = "5", role = "table", name = "x", key = KEY }), false)
  T.eq(S.admin({ op = "refundTable", node = "5" }).refunded, 100)
  S.admin({ op = "closeHold", node = "6", spent = 30 })
  T.eq(S.bal("d1"), 1000); T.eq(S.bal("d2"), 970)
  S.admin({ op = "enroll", node = "5", role = "table", name = "x", key = KEY })
  T.eq(S.req("5", bet("d1", 5), 1).ok, true)
end)

T.test("table settings: defaults, saved values and limits", function()
  local S = new("/b10")
  T.eq(S.L:tableSettings("5", "T1"), Ledger.TABLE_DEFAULTS)
  local set = { open = false, min = 5, max = 50, volume = 0.5, muted = true, reduced = true }
  S.admin({ op = "setTable", node = "5", tbl = "T1", set = set })
  T.eq(S.L:tableSettings("5", "T1"), set)
  set.volume = 0 / 0
  T.eq(S.L:admin({ op = "setTable", node = "5", tbl = "T1", set = set }), false)
end)

T.test("renaming a table keeps its bets, settings and profit, and survives restarts", function()
  local S = new("/b14")
  local set = { open = false, min = 5, max = 50, volume = 0.5, muted = true, reduced = true }
  S.admin({ op = "setTable", node = "5", tbl = "T1", set = set })
  S.req("5", bet("d1", 100))
  T.eq(S.L:tableName("5", "T1"), "T1")
  S.admin({ op = "renameTable", node = "5", tbl = "T1", name = "Roulette 1" })
  local function check()
    T.eq(S.L:tableName("5", "T1"), "Roulette 1")
    T.eq(S.L:tableName("5", "T2"), "T2")
    T.eq(S.L:tableSettings("5", "T1"), set)
    T.eq(S.L.s.stats["5/T1"].bet, 100)
  end
  check()
  S.L:close(); S.L = Ledger.open("/b14"); check() -- from the log
  S.L:snapshot()
  S.L:close(); S.L = Ledger.open("/b14"); check() -- from the snapshot
  -- the table still pays a bet from before the rename, under its original name
  T.eq(S.req("5", pay("d1", 200)).bal, 1100)
  S.admin({ op = "setTable", node = "5", tbl = "T1", set = set }) -- doesn't undo the rename
  check()
  -- back to the original name: nothing is left over
  S.admin({ op = "renameTable", node = "5", tbl = "T1", name = "T1" })
  T.eq(S.L.s.titles, {})
end)

T.test("renames are refused when they should be", function()
  local S = new("/b15")
  for _, bad in ipairs({ "", "a/b", ("x"):rep(25), 5 }) do
    T.eq(S.L:admin({ op = "renameTable", node = "5", tbl = "T1", name = bad }), false)
    T.eq(S.L:admin({ op = "renameNode", node = "5", name = bad }), false)
  end
  T.eq(S.L:admin({ op = "renameTable", node = "6", tbl = "T1", name = "x" }), false) -- an ATM
  T.eq(S.L:admin({ op = "renameNode", node = "9", name = "x" }), false)
  T.eq(S.req("5", { op = "renameTable", tbl = "T1", name = "x" }).err, "not allowed")
  T.eq(S.req("5", { op = "renameNode", name = "x" }).err, "not allowed")
end)

T.test("renaming a computer keeps its key and its place in the request order", function()
  local S = new("/b16")
  local wager = bet("d1", 100)
  local first = S.req("5", wager)
  S.admin({ op = "renameNode", node = "5", name = "Game room" })
  S.L:close(); S.L = Ledger.open("/b16")
  local n = S.L.s.nodes["5"]
  T.eq({ n.name, n.key, n.role, n.seq, n.revoked }, { "Game room", KEY, "table", 1 })
  T.eq(S.req("5", wager, 1).bal, first.bal) -- a resend gets its saved reply
  T.eq(S.bal("d1"), 900)
  T.eq(S.req("5", pay("d1", 100)).ok, true)
end)

T.test("books from before renaming still open", function()
  local S = new("/b17")
  S.L.s.titles = nil
  S.L:snapshot()
  S.L:close(); S.L = Ledger.open("/b17")
  T.eq(S.L:tableName("5", "T1"), "T1")
  S.admin({ op = "renameTable", node = "5", tbl = "T1", name = "New" })
  S.L:close()
  T.eq(Ledger.open("/b17"):tableName("5", "T1"), "New")
end)

T.test("crash between the snapshot and emptying the log", function()
  local S = new("/b11")
  local before = textutils.unserialize(textutils.serialize(S.L.s.accounts)) -- a copy
  Store.save(S.L.snap, S.L.s) -- snapshot saved, log not emptied
  S.L:close()
  local L = Ledger.open("/b11")
  T.eq(L.s.accounts, before)
  L:admin({ op = "toHouse", acct = "d1", amount = 10 })
  L:close()
  T.eq(Ledger.open("/b11").s.house, 1010)
end)

T.test("a half-written last entry is dropped, and the resent request applies once", function()
  local S = new("/b12")
  local path = "/b12/books.log"
  local op = { op = "deposit", acct = "d1", amount = 77 }
  local n = S.seq["6"] + 1
  local a = #Store.readAll(path)
  S.req("6", op, n)
  S.L:close()
  local full = Store.readAll(path)
  for cut = a, #full, 9 do
    Store.writeAll(path, full:sub(1, cut))
    S.L = Ledger.open("/b12")
    T.eq(S.req("6", op, n).bal, 1077)
    T.eq(S.bal("d1"), 1077)
    S.L:close()
  end
end)

T.test("2,500 random operations always balance and survive restarts", function()
  local S = new("/b13")
  math.randomseed(4)
  local function acct() return "d" .. math.random(1, 4) end
  local function n() return math.random(0, 300) end
  for i = 1, 2500 do
    local k, a = math.random(1, 10), acct()
    if k <= 4 then S.req("5", bet(a, n(), n()))
    elseif k <= 7 then
      local p = S.L.s.pos["5/T1/" .. a]
      local stake = p and p.stake or 0
      S.req("5", pay(a, math.random(0, stake + 100), math.random(0, 1) * stake, n()))
    elseif k == 8 then S.req("6", { op = "deposit", acct = a, amount = n() })
    elseif k == 9 then
      S.req("6", { op = "cashoutHold", acct = a, amount = n() })
      if math.random() < 0.7 then S.req("6", { op = "cashoutDone", spent = n() }) end
    else
      S.L:admin({ op = math.random() < 0.5 and "toHouse" or "fromHouse", acct = a, amount = n() })
    end
    T.truthy(Ledger.totals(S.L.s).ok)
    if i % 400 == 0 then
      local was = textutils.serializeJSON(Ledger.totals(S.L.s)):len() .. "/" .. S.L.s.index .. "/" .. S.house()
      S.L:close()
      S.L = Ledger.open("/b13")
      T.eq(textutils.serializeJSON(Ledger.totals(S.L.s)):len() .. "/" .. S.L.s.index .. "/" .. S.house(), was)
      sleep(0)
    end
  end
  T.truthy(S.L.snapAt > 0, "a snapshot was taken")
end, { timeout = 120 })
