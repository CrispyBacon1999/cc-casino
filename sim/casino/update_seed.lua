-- Makes this emulated computer's saved data, then restarts it (see
-- make_update_worlds.py). Only for testing. IDs: 1 bank, 6 ATM, 7 roulette,
-- 8 craps. These keys are only for the emulator.
package.path = "/?.lua;" .. package.path
local Store = require("casino.lib.store")
local Sha = require("casino.lib.sha256")
local C = fs.exists("/casino/games/craps.lua") and require("casino.games.craps")
local id = os.getComputerID()
local function key(n) return ("TESTKEYTESTKEYTESTKEY%03d"):format(n) end
local BET = { pass = 5 }

settings.set("shell.allow_disk_startup", false)
settings.save()
fs.makeDir("/casino_data")
fs.move("/installed.txt", "/casino_data/installed.dat")
fs.copy("/casino/startup.lua", "/startup.lua")

if id == 1 then
  Store.save("/casino_data/node.dat", { role = "bank" })
  local L = require("casino.bank.ledger").open("/casino_data/bank")
  local function admin(op) assert(L:admin(op)) end
  local function request(node, seq, op)
    local r = L:request(node, seq, op, textutils.serializeJSON(op))
    assert(r.ok, r.err)
  end
  admin({ op = "enroll", node = "6", role = "atm", name = "Main ATM", key = key(6) })
  admin({ op = "enroll", node = "7", role = "table", name = "Roulette 1", key = key(7) })
  admin({ op = "enroll", node = "8", role = "table", name = "Craps 1", key = key(8) })
  -- card 42 has 1000 credits, 5 of them on the pass line at craps with a
  -- point of 6. Card 43 gave the house 50000.
  admin({ op = "enroll", node = "99", role = "atm", name = "Setup", key = key(99) })
  request("99", 1, { op = "openAccount", acct = "d42" })
  request("99", 2, { op = "deposit", acct = "d42", amount = 1000 })
  request("99", 3, { op = "openAccount", acct = "d43" })
  request("99", 4, { op = "deposit", acct = "d43", amount = 50000 })
  admin({ op = "toHouse", acct = "d43", amount = 50000 })
  admin({ op = "revoke", node = "99" })
  -- the craps computer's seed makes the same request, so they agree
  request("8", 1, { op = "wager", tbl = "Craps 1", acct = "d42", amount = 5, risk = 5 })
  L:close()
elseif id == 6 then
  Store.save("/casino_data/node.dat", { role = "atm", bank = 1, key = key(6),
    atm = { monitor = "screen", drive = "cards", tray = "minecraft:chest_0", staging = "minecraft:chest_1", vault = "minecraft:chest_2" } })
else
  local game = id == 7 and "roulette" or "craps"
  local name = id == 7 and "Roulette 1" or "Craps 1"
  Store.save("/casino_data/node.dat", { role = "table", bank = 1, key = key(id), tables = {
    { id = 1, name = name, game = game, seats = { { monitor = "seat", drive = "cards" } } } } })
  if C then
    assert(C.risk(BET, 6) == 5, "the risk in the bank's seed must match: " .. C.risk(BET, 6))
    Store.save("/casino_data/outbox.dat", { seq = 1, queue = {}, done = {}, kid = Sha.sha256(key(id)):sub(1, 16) })
    Store.save("/casino_data/table_1.dat", { n = 1, k = 0, point = 6, ops = {}, game = { history = { 6 } },
      players = { d42 = { bets = BET, risk = 5, seat = 1, num = 42 } } })
    -- 5 minutes to bet, so this bet is still up during the first update
    local f = fs.open("/casino/config.lua", "w")
    f.write("return { bettingTime = 300 }")
    f.close()
  end
end
os.reboot()
