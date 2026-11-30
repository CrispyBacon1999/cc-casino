-- Free cards: a simulated chest and drive with the bank's real books. Covers
-- used floppies, swaps and early removals at every step, and the wait.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Ledger = require("casino.bank.ledger")
local Cards = require("casino.atm.cards")
local T = ccunit

local realCall, realType = peripheral.call, peripheral.hasType
local KEY = ("K"):rep(24)
local W -- chest: slot -> disk or item; drive: a disk or nil; hook(step)

-- a floppy: id (nil until it's first in a drive), label, files
local function floppy(o)
  o = o or {}
  W.made = W.made + 1
  o.name, o.path = o.name or Cards.ITEM, "fd/" .. W.made
  fs.makeDir(o.path)
  for _, f in ipairs(o.files or {}) do local h = fs.open(o.path .. "/" .. f, "w"); h.write("x"); h.close() end
  return o
end
local function nbt(d) return (d.id or d.label or d.dyed) and ("%s/%s/%s"):format(d.id, d.label, d.dyed) or nil end

local function insert(d)
  W.drive = d
  if d and not d.id and d.name == Cards.ITEM then d.id = W.nextId; W.nextId = W.nextId + 1 end
end
-- a player takes the disk out, and may put another one in
local function swap(d)
  W.drive = nil
  os.queueEvent("disk_eject", "drv")
  if d then insert(d) end
end
local function hook(step) if W.hook then W.hook(step) end end

peripheral.hasType = function(n, t) if n == "drv" then return t == "drive" end return realType(n, t) end
peripheral.call = function(n, m, a, b, c, d)
  if n == "chest" then
    if W.down then error("detached", 0) end
    if m == "list" then
      local out = {}
      for slot, i in pairs(W.chest) do out[slot] = { name = i.name, count = 1, nbt = nbt(i) } end
      return out
    elseif m == "pushItems" then
      hook("load")
      if W.noLoad then error("Target 'drv' is not an inventory", 0) end
      if W.drive or not W.chest[b] then return 0 end
      local item = W.chest[b]
      W.chest[b] = nil
      insert(item)
      hook("loaded")
      return 1
    elseif m == "pullItems" then
      if W.noUnload or not W.drive or W.chest[d] then return 0 end
      W.chest[d], W.drive = W.drive, nil
      os.queueEvent("disk_eject", "drv")
      return 1
    end
  elseif n == "drv" then
    local x = W.drive
    if m == "isDiskPresent" then return x ~= nil end
    if m == "getDiskID" then return x and x.id end
    if m == "getDiskLabel" then return x and x.label end
    if m == "getMountPath" then return x and x.id and x.path end
    if m == "setDiskLabel" then x.label = a return end
  end
  error("unexpected call: " .. n .. "." .. m)
end

local function world(chest)
  fs.delete("/fd"); fs.delete("/cb")
  W = { made = 0, nextId = 100, opened = 0 }
  W.chest = chest and chest() or { floppy(), floppy({ dyed = "red" }) }
  W.bank = Ledger.open("/cb")
  W.bank:admin({ op = "enroll", node = "6", role = "atm", name = "ATM", key = KEY })
  local seq = 0
  function W.req(op)
    seq = seq + 1
    return W.bank:request("6", seq, op, textutils.serializeJSON(op) .. seq)
  end
  local client = {}
  function client:online() return not W.offline end
  function client:ack() end
  function client:call(body)
    T.eq(body.op, "balance")
    hook("check")
    if W.silent then return nil end
    local a = W.bank:account(body.acct)
    return a and { ok = true, bal = a.bal } or { ok = false, err = "unknown card" }
  end
  W.cards = Cards.new({ chest = "chest", drive = "drv", client = client, money = function(tag, op)
    T.eq(tag, "open" .. op.acct)
    W.opened = W.opened + 1
    hook("open")
    return W.req(op)
  end })
  return W.cards
end

local function make()
  local r, failed
  parallel.waitForAny(function() W.cards:watch() end, function()
    sleep(0)
    local ok, x = pcall(W.cards.make, W.cards)
    if ok then r = x else failed = x end
  end)
  if failed then error(failed, 0) end
  return r
end
local function accounts()
  local n = 0
  for _ in pairs(W.bank.s.accounts) do n = n + 1 end
  return n
end

T.test("a blank floppy becomes a card with 0 credits, and stays in the drive", function()
  local c = world()
  T.eq((c:status()), 2) -- dyed floppies count too
  local r = make()
  T.eq({ r.ok, r.card.id, r.card.num }, { true, "d100", 100 })
  T.eq({ W.drive.id, W.drive.label }, { 100, "Casino Card #100" })
  T.eq(W.bank:account("d100").bal, 0)
  T.eq(W.chest[1], nil)
  T.eq((c:status()), 1)
end)

T.test("there's a wait between cards, and nothing moves until it's over", function()
  local c = world()
  make()
  T.truthy(c:wait() > 25 and c:wait() <= Cards.WAIT)
  W.drive = nil
  T.eq(make().ok, false)
  T.eq({ W.drive, W.opened }, { nil, 1 })
  c.readyAt = os.clock()
  T.eq(make().ok, true)
  T.eq(accounts(), 2)
end)

T.test("someone's card in the chest is never given out, and goes back", function()
  local c = world(function()
    return { floppy({ id = 7 }), floppy({ id = 8, label = "Casino Card #8" }),
      floppy({ id = 9, files = { "casino_key.json" } }), floppy() }
  end)
  W.req({ op = "openAccount", acct = "d7" })
  W.req({ op = "deposit", acct = "d7", amount = 500 })
  local r = make()
  T.eq({ r.ok, r.card.id }, { true, "d100" })
  T.eq({ W.chest[1].id, W.chest[2].id, W.chest[3].id, W.chest[4] }, { 7, 8, 9, nil })
  T.eq(W.bank:account("d7").bal, 500)
  local left, note = c:status()
  T.eq(left, 0); T.contains(note, "used floppies")
  -- they aren't tried again, and nothing happens when only they are left
  W.drive, c.readyAt = nil, 0
  W.hook = function(step) T.neq(step, "load") end
  T.contains(make().msg, "Out of cards")
end)

T.test("a floppy taken out at any step: no account it shouldn't have, and the wait still applies", function()
  for _, step in ipairs({ "loaded", "check" }) do
    local c = world()
    W.hook = function(s) if s == step then W.hook = nil; swap(nil) end end
    local r = make()
    T.eq(r.ok, false, step); T.contains(r.msg, "too soon")
    T.eq({ W.opened, accounts() }, { 0, 0 })
    T.truthy(c:wait() > 0)
  end
  -- once the account is being opened, the card works even if it's taken out
  world()
  W.hook = function(s) if s == "open" then swap(nil) end end
  T.eq({ make().ok, accounts() }, { true, 1 })
end)

T.test("a player's own card, swapped in at any step, is never activated, labelled or taken", function()
  for _, first in ipairs({ "blank", "used" }) do
    for _, step in ipairs({ "load", "loaded", "check", "open" }) do
      world(function() return { first == "blank" and floppy() or floppy({ id = 7 }), floppy() } end)
      W.req({ op = "openAccount", acct = "d7" })
      W.req({ op = "openAccount", acct = "d50" })
      local mine = floppy({ id = 50 })
      local done = false
      W.hook = function(s) if s == step and not done then done = true; swap(mine) end end
      make()
      local what = first .. " " .. step
      T.eq(done, true, what)
      T.eq(W.drive, mine, what)
      T.eq(mine.label, nil, what)
      for _, d in pairs(W.chest) do T.neq(d.id, 50, what) end
    end
  end
end)

T.test("bank problems: an offline bank moves nothing, and a silent one returns the floppy", function()
  local c = world()
  W.offline = true
  T.contains(make().msg, "offline")
  T.eq(W.drive, nil)
  W.offline, W.silent = false, true
  T.contains(make().msg, "isn't answering")
  T.eq({ W.drive, W.chest[1].id, c:wait(), accounts() }, { nil, 100, 0, 0 })
  W.silent = false
  T.eq(make().card.id, "d100") -- it was still blank, so it can be used
end)

T.test("drive in use, unreachable chest, empty chest, and only floppies count", function()
  local c = world()
  local mine = floppy({ id = 50 })
  insert(mine)
  T.contains(make().msg, "in use")
  T.eq({ W.drive, W.chest[1] ~= nil }, { mine, true })
  W.drive, W.down = nil, true
  local left, note = c:status()
  T.eq(left, nil); T.contains(note, "reach")
  T.eq(make().ok, false)
  W.down, W.chest = false, { [3] = { name = "minecraft:dirt" } }
  left, note = c:status()
  T.eq({ left, note }, { 0, "Out of blank cards" })
  T.contains(make().msg, "Out of cards")
  W.chest[5] = floppy()
  left, note = c:status()
  T.eq({ left, note }, { 1, "Only 1 blank card left" })
end)

T.test("if a used floppy can't go back in the chest, it stops giving out cards", function()
  local c = world(function() return { floppy({ id = 9, label = "x" }), floppy() } end)
  W.noUnload = true
  T.eq(make().ok, false)
  local left, note = c:status()
  T.eq(left, 0); T.contains(note, "return")
  W.drive, c.readyAt = nil, 0
  T.eq(make().ok, false)
  T.eq({ W.drive, W.opened }, { nil, 0 })
end)

T.test("setup's test: moves a floppy there and back, and explains every failure", function()
  local function fails(text)
    local ok, err = Cards.test("chest", "drv")
    T.eq(ok, false); T.contains(err, text)
  end
  world()
  T.eq(Cards.test("chest", "drv"), true)
  T.eq({ W.drive, W.chest[1].id }, { nil, 100 })
  insert(floppy()); fails("empty"); W.drive = nil
  W.noLoad = true; fails("couldn't put"); W.noLoad = false
  W.down = true; fails("read that chest"); W.down = false
  W.noUnload = true; fails("moved back"); W.noUnload, W.drive = false, nil
  W.chest = {}; fails("at least one")
end)

peripheral.call, peripheral.hasType = realCall, realType
