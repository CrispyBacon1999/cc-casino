-- The bank's books. Every change is checked, written to the log, then applied,
-- so replaying the log rebuilds exactly the same state.
--   cards + table stakes + cash-out holds + house == deposits - withdrawals
local Store = require("casino.lib.store")

local Ledger = {}
Ledger.__index = Ledger

Ledger.MAX = 1e12 -- largest amount anywhere; exact in JSON and in Lua numbers
Ledger.SNAPSHOT_EVERY = 500

local function amount(n, min)
  return type(n) == "number" and n % 1 == 0 and n >= (min or 1) and n <= Ledger.MAX
end
local function name(s, max)
  return type(s) == "string" and #s >= 1 and #s <= (max or 24) and not s:find("[^%w %-_#']")
end
local function acctId(s) return type(s) == "string" and s:find("^d%d+$") ~= nil and #s <= 16 end

Ledger.TABLE_DEFAULTS = { open = true, min = 1, max = 500, volume = 1, muted = false, reduced = false }

local function fresh()
  return { index = 0, house = 0, inTotal = 0, outTotal = 0,
    accounts = {}, pos = {}, holds = {}, nodes = {}, tables = {}, stats = {}, titles = {} }
end

---------------------------------------------------------------- helpers

-- a replaced card's money goes to its replacement
local function owner(s, id)
  local a = s.accounts[id]
  while a and a.movedTo do id = a.movedTo; a = s.accounts[id] end
  return a, id
end

local function posKey(node, tbl, acct) return node .. "/" .. tbl .. "/" .. acct end

local function reserved(s)
  local r = 0
  for _, p in pairs(s.pos) do r = r + p.risk end
  return r
end

local function stat(s, node, tbl)
  local k = node .. "/" .. tbl
  s.stats[k] = s.stats[k] or { bet = 0, paid = 0 }
  return s.stats[k]
end

local function settled(s, op)
  local p = s.pos[posKey(op.node, op.tbl, op.acct)]
  return p, p and p.stake - op.credit - op.stakeAfter
end

local function nodeBusy(s, id)
  if s.holds[id] then return "has an unfinished cash-out" end
  for _, p in pairs(s.pos) do if p.node == id then return "has bets in play" end end
end

---------------------------------------------------------------- operations
-- check(s, op) returns an error text or nil; apply(s, op) returns extra reply
-- fields. `who` is the role allowed to send it ("admin" = bank console only).

local OPS = {}

OPS.openAccount = { who = "atm",
  check = function(s, op) if not acctId(op.acct) then return "bad card" end end,
  apply = function(s, op)
    if not s.accounts[op.acct] then
      s.accounts[op.acct] = { bal = 0, name = "", frozen = false, created = op.at }
    end
    return { bal = s.accounts[op.acct].bal }
  end }

OPS.deposit = { who = "atm",
  -- Frozen and replaced cards still accept deposits: by now the items are
  -- already inside the ATM.
  check = function(s, op)
    if not amount(op.amount) then return "bad amount" end
    if not acctId(op.acct) or not s.accounts[op.acct] then return "unknown card" end
  end,
  apply = function(s, op)
    local a = owner(s, op.acct)
    a.bal = a.bal + op.amount
    s.inTotal = s.inTotal + op.amount
    return { bal = a.bal }
  end }

OPS.cashoutHold = { who = "atm",
  check = function(s, op)
    if not amount(op.amount) then return "bad amount" end
    local a = s.accounts[op.acct]
    if not a then return "unknown card" end
    if a.frozen then return "card is frozen" end
    if s.holds[op.node] then return "ATM is busy" end
    if a.bal < op.amount then return "not enough credits" end
  end,
  apply = function(s, op)
    local a = s.accounts[op.acct]
    a.bal = a.bal - op.amount
    s.holds[op.node] = { acct = op.acct, amount = op.amount }
    return { bal = a.bal }
  end }

local function finishHold(s, node, spent)
  local h = s.holds[node]
  local a = owner(s, h.acct)
  a.bal = a.bal + h.amount - spent
  s.outTotal = s.outTotal + spent
  s.holds[node] = nil
  return { bal = a.bal }
end

OPS.cashoutDone = { who = "atm",
  check = function(s, op)
    local h = s.holds[op.node]
    if not h then return "no cash-out in progress" end
    if not amount(op.spent, 0) or op.spent > h.amount then return "bad amount" end
  end,
  apply = function(s, op) return finishHold(s, op.node, op.spent) end }

OPS.wager = { who = "table",
  check = function(s, op)
    if not amount(op.amount) or not amount(op.risk, 0) then return "bad amount" end
    if not name(op.tbl) then return "bad table" end
    local a = s.accounts[op.acct]
    if not a then return "unknown card" end
    if a.frozen then return "card is frozen" end
    if a.bal < op.amount then return "not enough credits" end
    if s.house - reserved(s) < op.risk then return "over the house limit" end
  end,
  apply = function(s, op)
    local a = s.accounts[op.acct]
    local k = posKey(op.node, op.tbl, op.acct)
    local p = s.pos[k] or { node = op.node, tbl = op.tbl, acct = op.acct, stake = 0, risk = 0 }
    a.bal = a.bal - op.amount
    p.stake, p.risk = p.stake + op.amount, p.risk + op.risk
    s.pos[k] = p
    local st = stat(s, op.node, op.tbl)
    st.bet = st.bet + op.amount
    return { bal = a.bal, stake = p.stake }
  end }

OPS.settle = { who = "table",
  check = function(s, op)
    if not (amount(op.credit, 0) and amount(op.stakeAfter, 0) and amount(op.riskAfter, 0)) then return "bad amount" end
    if not name(op.tbl) or not acctId(op.acct) then return "bad position" end
    local p, houseGain = settled(s, op)
    if not p then return "no such position" end
    if op.stakeAfter > p.stake then return "stake can't grow" end
    if -houseGain > p.risk then return "payout is over the reserve" end
    if op.stakeAfter == 0 and op.riskAfter > 0 then return "risk without a stake" end
  end,
  apply = function(s, op)
    local p, houseGain = settled(s, op)
    local k = posKey(op.node, op.tbl, op.acct)
    local a = owner(s, op.acct)
    a.bal = a.bal + op.credit
    s.house = s.house + houseGain
    p.stake, p.risk = op.stakeAfter, 0
    -- can't go below 0: this position's old reserve covered the loss
    local room = s.house - reserved(s)
    local over = op.riskAfter > room
    p.risk = over and room or op.riskAfter
    if p.stake == 0 then s.pos[k] = nil end
    local st = stat(s, op.node, op.tbl)
    st.paid = st.paid + op.credit
    return { bal = a.bal, overLimit = over or nil }
  end }

OPS.setName = { who = "admin",
  check = function(s, op)
    if not s.accounts[op.acct] then return "unknown card" end
    if op.name ~= "" and not name(op.name) then return "use letters, numbers, spaces and - _ # ' (up to 24)" end
  end,
  apply = function(s, op) s.accounts[op.acct].name = op.name end }

OPS.freeze = { who = "admin",
  check = function(s, op)
    local a = s.accounts[op.acct]
    if not a then return "unknown card" end
    if a.movedTo then return "this card was replaced" end
    if type(op.frozen) ~= "boolean" then return "bad value" end
  end,
  apply = function(s, op) s.accounts[op.acct].frozen = op.frozen end }

OPS.replaceCard = { who = "admin",
  check = function(s, op)
    local a, b = s.accounts[op.acct], s.accounts[op.to]
    if not a or not b then return "unknown card" end
    if op.acct == op.to then return "choose a different card" end
    if a.movedTo or b.movedTo then return "a replaced card can't be used here" end
    if b.frozen then return "the new card is frozen" end
  end,
  apply = function(s, op)
    local a, b = s.accounts[op.acct], s.accounts[op.to]
    b.bal, a.bal = b.bal + a.bal, 0
    if b.name == "" then b.name = a.name end
    a.frozen, a.movedTo = true, op.to
  end }

OPS.toHouse = { who = "admin",
  check = function(s, op)
    if not amount(op.amount) then return "bad amount" end
    local a = s.accounts[op.acct]
    if not a then return "unknown card" end
    if a.bal < op.amount then return "not enough credits" end
  end,
  apply = function(s, op)
    local a = s.accounts[op.acct]
    a.bal, s.house = a.bal - op.amount, s.house + op.amount
  end }

OPS.fromHouse = { who = "admin",
  check = function(s, op)
    if not amount(op.amount) then return "bad amount" end
    local a = s.accounts[op.acct]
    if not a then return "unknown card" end
    if a.movedTo then return "this card was replaced" end
    if s.house - reserved(s) < op.amount then return "the house needs that to cover bets in play" end
  end,
  apply = function(s, op)
    local a = s.accounts[op.acct]
    a.bal, s.house = a.bal + op.amount, s.house - op.amount
  end }

OPS.enroll = { who = "admin",
  check = function(s, op)
    if type(op.node) ~= "string" or not op.node:find("^%d+$") then return "bad computer ID" end
    if op.role ~= "atm" and op.role ~= "table" then return "bad role" end
    if not name(op.name) then return "bad name" end
    if type(op.key) ~= "string" or #op.key < 20 then return "bad key" end
    local n = s.nodes[op.node]
    if n and not n.revoked then return "already enrolled; revoke it first" end
    local busy = nodeBusy(s, op.node)
    if busy then return "computer " .. op.node .. " " .. busy end
  end,
  apply = function(s, op)
    s.nodes[op.node] = { role = op.role, name = op.name, key = op.key, seq = 0 }
  end }

OPS.revoke = { who = "admin",
  check = function(s, op) if not s.nodes[op.node] then return "not enrolled" end end,
  apply = function(s, op) s.nodes[op.node].revoked = true end }

OPS.renameNode = { who = "admin",
  check = function(s, op)
    if not s.nodes[op.node] then return "not enrolled" end
    if not name(op.name) then return "use letters, numbers, spaces and - _ # ' (up to 24)" end
  end,
  apply = function(s, op) s.nodes[op.node].name = op.name end }

-- Only changes the name people see. Bets, settings and profit stay under the
-- name the table was set up with (op.tbl), so it's safe with bets in play.
OPS.renameTable = { who = "admin",
  check = function(s, op)
    local n = s.nodes[op.node]
    if not n or n.role ~= "table" then return "not a table computer" end
    if not name(op.tbl) then return "bad table" end
    if not name(op.name) then return "use letters, numbers, spaces and - _ # ' (up to 24)" end
  end,
  apply = function(s, op)
    s.titles[op.node .. "/" .. op.tbl] = op.name ~= op.tbl and op.name or nil
  end }

OPS.refundTable = { who = "admin",
  check = function(s, op)
    local n = s.nodes[op.node]
    if not n or n.role ~= "table" then return "not a table computer" end
    if not n.revoked then return "revoke its key first" end
  end,
  apply = function(s, op)
    local total = 0
    for k, p in pairs(s.pos) do
      if p.node == op.node then
        local a = owner(s, p.acct)
        a.bal = a.bal + p.stake
        total = total + p.stake
        s.pos[k] = nil
      end
    end
    return { refunded = total }
  end }

-- for a lost ATM: an admin works out how much it paid out
OPS.closeHold = { who = "admin",
  check = function(s, op)
    local n, h = s.nodes[op.node], s.holds[op.node]
    if not n or not h then return "no cash-out in progress there" end
    if not n.revoked then return "revoke its key first" end
    if not amount(op.spent, 0) or op.spent > h.amount then return "bad amount" end
  end,
  apply = function(s, op) return finishHold(s, op.node, op.spent) end }

OPS.setTable = { who = "admin",
  check = function(s, op)
    local n = s.nodes[op.node]
    if not n or n.role ~= "table" then return "not a table computer" end
    if not name(op.tbl) then return "bad table" end
    local v = op.set
    if type(v) ~= "table" then return "bad settings" end
    for _, f in ipairs({ "open", "muted", "reduced" }) do
      if type(v[f]) ~= "boolean" then return "bad " .. f end
    end
    if not amount(v.min) or not amount(v.max) or v.min > v.max then return "bad bet limits" end
    if type(v.volume) ~= "number" or not (v.volume >= 0 and v.volume <= 3) then return "bad volume" end
  end,
  apply = function(s, op)
    local t = {}
    for f in pairs(Ledger.TABLE_DEFAULTS) do t[f] = op.set[f] end
    s.tables[op.node .. "/" .. op.tbl] = t
  end }

Ledger.OPS = OPS

---------------------------------------------------------------- books

function Ledger.totals(s)
  local t = { cards = 0, stakes = 0, holds = 0, house = s.house, reserved = reserved(s) }
  for _, a in pairs(s.accounts) do t.cards = t.cards + a.bal end
  for _, p in pairs(s.pos) do t.stakes = t.stakes + p.stake end
  for _, h in pairs(s.holds) do t.holds = t.holds + h.amount end
  t.sum = t.cards + t.stakes + t.holds + t.house
  t.net = s.inTotal - s.outTotal
  t.ok = t.sum == t.net and t.house >= t.reserved and t.reserved >= 0
  return t
end

local function verify(s)
  local t = Ledger.totals(s)
  if t.ok then
    for id, a in pairs(s.accounts) do
      if a.bal < 0 then error("HALT: card " .. id .. " is below zero", 0) end
    end
    return
  end
  error(("HALT: the books don't balance (%d held, %d expected, house %d, reserved %d)")
    :format(t.sum, t.net, t.house, t.reserved), 0)
end

-- Apply one log entry. Live operations and recovery both use this.
local function play(s, n, e)
  local extra
  if e.ok then
    extra = OPS[e.op.op].apply(s, e.op)
    if e.op.op ~= "setName" then verify(s) end
  end
  local node = e.seq and s.nodes[e.op.node]
  if node then
    local reply = { final = true, ok = e.ok, err = e.err }
    for k, v in pairs(extra or {}) do reply[k] = v end
    node.seq, node.lastBody, node.lastReply = e.seq, e.body, reply
  end
  s.index = n
  return extra
end

function Ledger.open(dir)
  fs.makeDir(dir)
  local self = setmetatable({ dir = dir, snap = fs.combine(dir, "books.dat") }, Ledger)
  self.s = Store.load(self.snap) or fresh()
  self.s.titles = self.s.titles or {} -- books from before 0.6.0
  verify(self.s)
  self.snapAt = self.s.index
  self.log = Store.openLog(fs.combine(dir, "books.log"), self.s.index, function(n, e) play(self.s, n, e) end)
  return self
end

function Ledger:snapshot()
  Store.save(self.snap, self.s)
  self.log:reset()
  self.snapAt = self.s.index
end

function Ledger:commit(e)
  local n = self.log:append(e)
  local extra = play(self.s, n, e)
  if self.onCommit then self.onCommit(e) end
  if n - self.snapAt >= Ledger.SNAPSHOT_EVERY and Store.hasSpace(self.snap) then self:snapshot() end
  return extra
end

-- a change from the bank console: returns true and extra fields, or false and why
function Ledger:admin(op)
  local def = OPS[op.op]
  if not def or def.who ~= "admin" then return false, "unknown action" end
  local err = def.check(self.s, op)
  if err then return false, err end
  if not Store.hasSpace(self.snap) then return false, "the bank's disk is full" end
  op.at = os.epoch("utc")
  return true, self:commit({ ok = true, op = op })
end

-- A numbered request from an enrolled computer. A repeat of the last request
-- gets its saved reply; only the next number is applied. Refusals are logged
-- too, so asking again always gives the same answer.
function Ledger:request(nodeId, seq, body, rawBody)
  local node = self.s.nodes[nodeId]
  if not node or node.revoked then return { ok = false, err = "not enrolled" } end
  if seq == node.seq and seq > 0 then
    if rawBody == node.lastBody then return node.lastReply end
    return { ok = false, err = "bad sequence" }
  end
  if seq ~= node.seq + 1 then return { ok = false, err = "bad sequence" } end
  if not Store.hasSpace(self.snap) then return { ok = false, err = "the bank's disk is full" } end

  local def = type(body.op) == "string" and OPS[body.op]
  local op, err = {}, nil
  for k, v in pairs(body) do if type(v) ~= "table" then op[k] = v end end
  op.node, op.at = nodeId, os.epoch("utc") -- never taken from the message
  if not def or def.who ~= node.role then
    err = "not allowed"
  else
    err = def.check(self.s, op)
  end
  self:commit({ ok = err == nil, err = err, op = err and { op = tostring(body.op):sub(1, 20), node = nodeId, acct = op.acct, at = op.at } or op,
    seq = seq, body = rawBody })
  return self.s.nodes[nodeId].lastReply
end

-- table settings, with defaults for tables that were never changed
function Ledger:tableSettings(nodeId, tbl)
  local out = {}
  local set = self.s.tables[nodeId .. "/" .. tbl] or {}
  for k, v in pairs(Ledger.TABLE_DEFAULTS) do
    if set[k] ~= nil then out[k] = set[k] else out[k] = v end
  end
  return out
end

-- the name people see for a table; `tbl` is the name it was set up with
function Ledger:tableName(nodeId, tbl)
  return self.s.titles[nodeId .. "/" .. tbl] or tbl
end

function Ledger:account(id) return self.s.accounts[id] end
function Ledger:close() self.log:close() end

return Ledger
