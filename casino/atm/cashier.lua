-- Moves items and credits for an ATM. Every step is saved before it happens,
-- so a crash at any point can be finished without losing or doubling money.
-- What's in staging is always counted; what a move was meant to do isn't trusted.
local Store = require("casino.lib.store")

local Cashier = {}
Cashier.__index = Cashier

-- o: path, tray, staging, vault (peripheral names), currency, client
function Cashier.new(o)
  local self = setmetatable(o, Cashier)
  self.value, self.payout = {}, {}
  for _, c in ipairs(o.currency) do
    self.value[c.item] = c.value
    if c.payout then self.payout[#self.payout + 1] = c end
  end
  table.sort(self.payout, function(a, b)
    if a.value ~= b.value then return a.value > b.value end
    return a.item < b.item
  end)
  local cheapest = self.payout[#self.payout]
  self.minimum = cheapest and cheapest.value or 0 -- cash-outs can't pay less
  -- every possible payout is a multiple of this (the greatest common divisor)
  self.unit = 0
  for _, c in ipairs(self.payout) do
    local a, b = self.unit, c.value
    while b > 0 do a, b = b, a % b end
    self.unit = a
  end
  if self.unit == 0 then self.unit = 1 end -- nothing can be paid out
  self.st = Store.load(o.path) or { n = 0 }
  return self
end

function Cashier:save() Store.save(self.path, self.st) end

function Cashier:say(msg)
  if msg ~= self.status then
    self.status = msg
    os.queueEvent("casino_atm")
  end
end

-- only plain items count: any NBT or component data changes what an item is
function Cashier:worth(item)
  return item and item.nbt == nil and self.value[item.name] or nil
end

---------------------------------------------------------------- inventories

local function tryList(name)
  local ok, l = pcall(peripheral.call, name, "list")
  if ok and type(l) == "table" then return l end
end

-- never guess what's inside: wait until it can be read
function Cashier:list(name, what)
  while true do
    local l = tryList(name)
    if l then return l end
    self:say("Out of service: can't reach the " .. what)
    sleep(2)
  end
end

-- errors count as nothing moved, because staging is counted afterwards
local function push(from, to, slot, limit)
  local ok, n = pcall(peripheral.call, from, "pushItems", to, slot, limit)
  return ok and type(n) == "number" and n or 0
end

function Cashier:total(list)
  local sum, count = 0, 0
  for _, item in pairs(list) do
    local v = self:worth(item)
    if v then sum = sum + v * item.count end
    count = count + item.count
  end
  return sum, count
end

-- what the tray is worth, for the screen (nil if it can't be read)
function Cashier:trayValue()
  local l = tryList(self.tray)
  if not l then return nil end
  local skipped = false
  for _, item in pairs(l) do if not self:worth(item) then skipped = true end end
  return (self:total(l)), skipped
end

-- plain payable items in the vault: item -> count (nil if it can't be read)
function Cashier:stock()
  local l = tryList(self.vault)
  if not l then return nil end
  local out = {}
  for _, item in pairs(l) do
    if self:worth(item) then out[item.name] = (out[item.name] or 0) + item.count end
  end
  return out
end

-- Empty staging: money goes to `dest`, anything else goes back to the tray.
function Cashier:emptyStaging(dest, fullMsg)
  while true do
    local left = false
    for slot, item in pairs(self:list(self.staging, "staging chest")) do
      local to = self:worth(item) and dest or self.tray
      if push(self.staging, to, slot) < item.count then left = to end
    end
    if not left then
      if next(self:list(self.staging, "staging chest")) == nil then return end
    else
      self:say(left == self.tray and "Please empty the tray" or fullMsg)
      sleep(1)
    end
  end
end

---------------------------------------------------------------- choosing items

-- the most of `amount` that's a multiple of the cash-out unit
function Cashier:whole(amount) return amount - amount % self.unit end

-- Items worth as close to `amount` as possible without going over, largest
-- first. Returns the total and { item = count }.
function Cashier:plan(amount, stock)
  local coins = {}
  for _, c in ipairs(self.payout) do
    if (stock[c.item] or 0) > 0 and c.value <= amount then
      coins[#coins + 1] = { item = c.item, value = c.value, have = stock[c.item] }
    end
  end
  local rest = { [#coins + 1] = 0 } -- most that coins i and up can pay
  for i = #coins, 1, -1 do rest[i] = rest[i + 1] + coins[i].value * coins[i].have end

  local best, bestPick, pick, steps = 0, {}, {}, 0
  local function try(i, left)
    steps = steps + 1
    local total = amount - left
    if total > best then
      best, bestPick = total, {}
      for k, v in pairs(pick) do bestPick[k] = v end
    end
    if left == 0 or i > #coins or best == amount or steps > 20000 then return end
    if total + math.min(left, rest[i]) <= best then return end
    local c = coins[i]
    for n = math.min(c.have, math.floor(left / c.value)), 0, -1 do
      pick[c.item] = n > 0 and n or nil
      try(i + 1, left - n * c.value)
      if best == amount or steps > 20000 then break end
    end
    pick[c.item] = nil
  end
  try(1, amount)
  return best, bestPick
end

---------------------------------------------------------------- transactions

function Cashier:begin(tx)
  self.st.n = self.st.n + 1
  tx.id = self.st.n
  self.st.tx = tx
  self:save()
end

function Cashier:phase(name)
  self.st.tx.phase = name
  self:save()
end

function Cashier:finish(result)
  self.st.tx = nil
  self:save()
  self.status = nil
  return result
end

function Cashier:money(tag, op)
  self.client:submit(tag, op)
  while true do
    local reply = self.client:wait(tag, 3)
    if reply then return reply end
    self:say(self.client.fault or "Waiting for the bank...")
  end
end

function Cashier:deposit(acct)
  self:begin({ kind = "deposit", acct = acct, phase = "collect" })
  self:say("Counting your items...")
  for slot, item in pairs(self:list(self.tray, "tray")) do
    if self:worth(item) then push(self.tray, self.staging, slot) end
  end
  return self:resume()
end

function Cashier:cashout(acct, amount, pick)
  self:begin({ kind = "cashout", acct = acct, phase = "hold", amount = amount, pick = pick })
  return self:resume()
end

function Cashier:loadStaging(pick)
  for slot, item in pairs(self:list(self.vault, "vault")) do
    local want = item.nbt == nil and pick[item.name] or 0
    if want > 0 then
      pick[item.name] = want - push(self.vault, self.staging, slot, math.min(want, item.count))
    end
  end
end

-- Carry on with the saved transaction from its saved step. Used for new
-- transactions and after a restart. Returns { ok, msg } when it's done.
function Cashier:resume()
  local tx = self.st.tx
  if not tx then return nil end
  local tag = tx.kind .. tx.id

  if tx.kind == "deposit" then
    if tx.phase == "collect" then
      -- after a crash, whatever reached staging is this player's deposit
      tx.amount = self:total(self:list(self.staging, "staging chest"))
      self:phase(tx.amount > 0 and "credit" or "return")
    end
    if tx.phase == "credit" then
      self:say("Adding credits...")
      local r = self:money(tag, { op = "deposit", acct = tx.acct, amount = tx.amount })
      tx.err = r.err
      self:phase(r.ok and "store" or "return")
    end
    -- safe to repeat after a restart: the result is already saved here
    self.client:ack(tag)
    if tx.phase == "store" then
      self:say("Storing items...")
      self:emptyStaging(self.vault, "Vault full - please tell an admin")
      return self:finish({ ok = true, msg = "Added " .. tx.amount .. " credits" })
    end
    self:emptyStaging(self.tray)
    return self:finish({ ok = false, msg = tx.err and "Not accepted: " .. tx.err or "No accepted items in the tray" })
  end

  if tx.phase == "hold" then
    self:say("Checking your balance...")
    local r = self:money(tag, { op = "cashoutHold", acct = tx.acct, amount = tx.amount })
    if not r.ok then
      tx.err = r.err
      self:phase("refused")
    else
      self:phase("load")
      self.client:ack(tag)
      self:say("Getting your items...")
      self:loadStaging(tx.pick) -- only here: after a restart, count what was moved
    end
  end
  self.client:ack(tag)
  if tx.phase == "refused" then return self:finish({ ok = false, msg = "Refused: " .. tx.err }) end

  if tx.phase == "load" then
    local spent = self:total(self:list(self.staging, "staging chest"))
    if spent > tx.amount then -- someone changed the vault mid-move; pay nothing
      self:emptyStaging(self.vault, "Vault full - please tell an admin")
      spent = 0
    end
    tx.spent = spent
    self:phase("pay")
  end
  if tx.phase == "pay" then
    self:say("Finishing up...")
    local r = self:money(tag .. "done", { op = "cashoutDone", spent = tx.spent })
    if not r.ok then error("HALT: the bank refused to finish cash-out " .. tx.id .. ": " .. tostring(r.err), 0) end
    self:phase("dispense")
  end
  self.client:ack(tag .. "done")
  self:emptyStaging(self.tray)
  if tx.spent == 0 then
    return self:finish({ ok = false, msg = "Couldn't get the items. Your credits are back on your card" })
  end
  return self:finish({ ok = true, msg = "Paid " .. tx.spent .. " credits. Take your items"
    .. (tx.spent < tx.amount and ". The rest is back on your card" or "") })
end

-- Before new transactions: anything in staging without a saved transaction
-- was put there by someone, so an admin has to deal with it.
function Cashier:waitForEmptyStaging()
  while next(self:list(self.staging, "staging chest")) ~= nil do
    self:say("Out of service: an admin must empty the staging chest")
    sleep(2)
  end
  self.status = nil
end

return Cashier
