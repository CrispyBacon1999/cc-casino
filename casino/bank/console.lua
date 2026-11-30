-- Bank console: overview, cards, tables, computers, the log, updates, and
-- which monitor shows the dashboard.
local Ledger = require("casino.bank.ledger")
local Server = require("casino.bank.server")
local Dashboard = require("casino.bank.dashboard")
local Rollout = require("casino.bank.rollout")
local Updates = require("casino.bank.updates")
local Devices = require("casino.lib.devices")
local KeyDisk = require("casino.lib.keydisk")
local Net = require("casino.lib.net")
local Rng = require("casino.lib.rng")
local Sched = require("casino.lib.sched")
local P = require("casino.lib.prompt")

local Console = {}
local DIR = "/casino_data/bank"
local AUDIT = DIR .. "/audit.log"
local AUDIT_MAX = 60000

local L, S, rng, dash, rollout

---------------------------------------------------------------- log

-- A readable record for admins. It's not used to rebuild balances, so a
-- failure here never blocks an operation.
local function audit(e)
  pcall(function()
    local op, parts = e.op, {}
    for k, v in pairs(op) do
      if k ~= "op" and k ~= "at" and k ~= "key" and type(v) ~= "table" then parts[#parts + 1] = k .. "=" .. tostring(v) end
    end
    table.sort(parts)
    if fs.exists(AUDIT) and fs.getSize(AUDIT) > AUDIT_MAX then
      if fs.exists(AUDIT .. ".1") then fs.delete(AUDIT .. ".1") end
      fs.move(AUDIT, AUDIT .. ".1")
    end
    local f = fs.open(AUDIT, "a")
    f.write(("%s %s%s %s%s\n"):format(os.date("!%m-%d %H:%M:%S", math.floor((op.at or 0) / 1000)), e.seq and "" or "ADMIN ",
      op.op, table.concat(parts, " "), e.ok and "" or " REFUSED: " .. tostring(e.err)))
    f.close()
  end)
end

local function showLog()
  P.title("Log (newest first, UTC)")
  local lines = {}
  for _, path in ipairs({ AUDIT .. ".1", AUDIT }) do
    if fs.exists(path) then for line in io.lines(path) do lines[#lines + 1] = line end end
  end
  local out = {}
  for i = #lines, math.max(1, #lines - 199), -1 do out[#out + 1] = lines[i] end
  if #out == 0 then print("Nothing yet.") else textutils.pagedPrint(table.concat(out, "\n"), 14) end
  P.pause()
end

---------------------------------------------------------------- helpers

local function result(ok, extra, done)
  if ok then
    term.setTextColor(colors.lime)
    print(type(done) == "function" and done(extra or {}) or done or "Done.")
    term.setTextColor(colors.white)
  else
    printError("Not done: " .. tostring(extra))
  end
end

local function act(op, done)
  local ok, extra = L:admin(op)
  result(ok, extra, done)
  return ok
end

local function acctText(id, a)
  return ("#%s %s  %d%s"):format(id:sub(2), a.name ~= "" and a.name or "(no name)", a.bal,
    a.movedTo and "  REPLACED by #" .. a.movedTo:sub(2) or a.frozen and "  FROZEN" or "")
end

local function sortedKeys(t, byNumber)
  local out = {}
  for k in pairs(t) do out[#out + 1] = k end
  table.sort(out, function(a, b)
    if byNumber then return tonumber((a:gsub("%D", ""))) < tonumber((b:gsub("%D", ""))) end
    return a < b
  end)
  return out
end

local function askCard(q)
  local s = P.ask(q .. " (card number)")
  local id = s and "d" .. s:gsub("%D", "")
  if id and L:account(id) then return id end
  printError("No card with that number.")
end

---------------------------------------------------------------- pages

local function cardPage(id)
  while true do
    local a = L:account(id)
    P.title("Card #" .. id:sub(2))
    print(acctText(id, a))
    for _, p in pairs(L.s.pos) do
      if p.acct == id then print(("  In play: %d at %s (computer %s)"):format(p.stake, L:tableName(p.node, p.tbl), p.node)) end
    end
    print()
    local n = P.choose("Choose (blank = back)", { "Change name", a.frozen and "Unfreeze" or "Freeze",
      "Move everything to a replacement card", "Move credits to the house", "Pay credits from the house" })
    if not n then return end
    if n == 1 then
      act({ op = "setName", acct = id, name = P.ask("New name (blank = none)") or "" })
    elseif n == 2 then
      act({ op = "freeze", acct = id, frozen = not a.frozen })
    elseif n == 3 then
      print("Activate the new card at an ATM first.")
      local to = askCard("New card")
      if to and P.yes(("Move %d credits to #%s and block the old card for good?"):format(a.bal, to:sub(2))) then
        act({ op = "replaceCard", acct = id, to = to })
      end
    else
      local amt = P.number("Credits")
      local op = n == 4 and "toHouse" or "fromHouse"
      if amt and P.yes(("Move %d credits %s?"):format(amt, n == 4 and "to the house" or "from the house")) then
        act({ op = op, acct = id, amount = amt }, function() return "Done. House funds: " .. L.s.house end)
      end
    end
    P.pause()
  end
end

local function cards()
  while true do
    P.title("Cards")
    local s = P.ask("Card number or part of a name (* = all, blank = back)")
    if not s or s == "" then return end
    local found = {}
    for _, id in ipairs(sortedKeys(L.s.accounts, true)) do
      local a = L.s.accounts[id]
      if s == "*" or id == "d" .. s:gsub("^#", "") or a.name:lower():find(s:lower(), 1, true) then found[#found + 1] = id end
    end
    if #found == 1 then
      cardPage(found[1])
    elseif #found == 0 then
      print("None found.")
      P.pause()
    else
      local lines = {}
      for i, id in ipairs(found) do lines[i] = acctText(id, L.s.accounts[id]) end
      textutils.pagedPrint(table.concat(lines, "\n"), 12)
      P.pause("Search by number to open one. Press Enter")
    end
  end
end

-- list: every table, to check that the new name isn't already used
local function renameTable(t, list)
  local name = P.ask("New name (blank = cancel)")
  if name == "" then return end
  for _, o in ipairs(list) do
    if o ~= t and o.node == t.node and o.title == name then
      return printError("Another table on that computer already has that name.")
    end
  end
  act({ op = "renameTable", node = t.node, tbl = t.tbl, name = name },
    "Renamed. Its bets, settings and profit are unchanged.")
end

local function tables()
  while true do
    P.title("Tables")
    local list, labels, have = {}, {}, {}
    local function add(node, tbl, game)
      local k = node .. "/" .. tbl
      if have[k] or not L.s.nodes[node] then return end
      have[k] = true
      local set, st = L:tableSettings(node, tbl), L.s.stats[k] or { bet = 0, paid = 0 }
      local stake = 0
      for _, p in pairs(L.s.pos) do if p.node == node and p.tbl == tbl then stake = stake + p.stake end end
      local title = L:tableName(node, tbl)
      list[#list + 1] = { node = node, tbl = tbl, set = set, title = title }
      labels[#labels + 1] = ("%s %s %s%s\n    bets %d  house profit %d"):format(title, game ~= "" and "(" .. game .. ")" or "",
        set.open and "OPEN" or "CLOSED", S:online(node) and "" or " offline", st.bet, st.bet - st.paid - stake)
    end
    for _, node in ipairs(sortedKeys(S.seen)) do
      for _, t in ipairs(S.seen[node].tables) do add(node, t.name, t.game) end
    end
    for _, src in ipairs({ L.s.tables, L.s.stats }) do
      for _, k in ipairs(sortedKeys(src)) do
        local node, tbl = k:match("^(%d+)/(.+)$")
        add(node, tbl, "")
      end
    end
    if #list == 0 then print("Tables appear here once they connect.") P.pause() return end
    local n = P.choose("Table (blank = back)", labels)
    if not n then return end
    local t = list[n]
    local set = t.set
    P.title(t.title)
    if t.title ~= t.tbl then print("Set up as: " .. t.tbl .. "\n") end
    local k = P.choose("Change (blank = back)", {
      set.open and "Close table" or "Open table", "Bet limits: " .. set.min .. " to " .. set.max,
      "Volume: " .. set.volume, set.muted and "Unmute" or "Mute",
      "Reduced motion: " .. (set.reduced and "on" or "off"), "Rename" })
    if k == 1 then set.open = not set.open
    elseif k == 2 then
      set.min = P.number("Smallest bet", set.min) or set.min
      set.max = P.number("Largest bet", set.max) or set.max
    elseif k == 3 then set.volume = tonumber(P.ask("Volume, 0 to 3", tostring(set.volume))) or set.volume
    elseif k == 4 then set.muted = not set.muted
    elseif k == 5 then set.reduced = not set.reduced end
    if k == 6 then
      renameTable(t, list)
      P.pause()
    elseif k then
      act({ op = "setTable", node = t.node, tbl = t.tbl, set = set }, "Saved. It applies from the next round.")
      P.pause()
    end
  end
end

-- Write an enrolled computer's key to a floppy in one of the bank's drives.
local function keyDisk(id)
  local node = L.s.nodes[id]
  local rec = { bank = os.getComputerID(), node = tonumber(id), key = node.key }
  local function isCard(disk) return L:account(("d%d"):format(disk)) ~= nil end
  local asked = {} -- floppies already dealt with, until they're taken out
  print("To copy the key, put a blank floppy in a drive on this computer. Press Enter to finish.")
  while true do
    local here = {}
    for _, d in ipairs(KeyDisk.floppies()) do
      here[d.drive] = d.id
      if asked[d.drive] ~= d.id then
        asked[d.drive] = d.id
        local why, old = KeyDisk.problem(d, isCard)
        if why then
          printError(("Can't use the floppy in %s: %s."):format(d.drive, why))
        elseif P.yes(old and ("The floppy in %s has computer %d's key. Replace it?"):format(d.drive, old.node)
            or ("Write the key to the floppy in %s?"):format(d.drive)) then
          local ok, err = KeyDisk.write(d, rec, isCard)
          if ok then
            audit({ ok = true, op = { op = "keyDisk", node = id, disk = d.id, at = os.epoch("utc") } })
            result(true, nil, "Key written. Take the floppy to computer " .. id .. " and run its setup. Setup erases the key once it works.")
            print("Until then, keep the floppy safe: anyone who has it can act as that computer.")
            return
          end
          printError("Not written: " .. err)
        end
        print("Put in another floppy, or press Enter to finish.")
      end
    end
    for drive, disk in pairs(asked) do
      if here[drive] ~= disk then asked[drive] = nil end
    end
    local ev, k
    repeat ev, k = os.pullEvent()
    until ev == "disk" or ev == "disk_eject" or ev == "peripheral" or ev == "peripheral_detach"
      or ev == "key" and (k == keys.enter or k == keys.numPadEnter)
    if ev == "key" then return end
  end
end

local function enroll()
  print("Run setup on the new computer; it shows its ID.")
  local id = P.number("Computer ID")
  local role = id and P.choose("What is it?", { "Table", "ATM" })
  local name = role and P.ask("Name, such as Roulette 1")
  if not name or name == "" then return end
  local key = rng:key()
  if act({ op = "enroll", node = ("%d"):format(id), role = role == 1 and "table" or "atm", name = name, key = key },
    "Enrolled. Copy its key to a floppy, or type these into its setup:") then
    print("  Bank ID: " .. os.getComputerID())
    term.setTextColor(colors.yellow)
    print("  Key: " .. key:gsub("....", "%0-"):sub(1, -2))
    term.setTextColor(colors.white)
    print("Anyone who has the key can act as that computer. It won't be shown again, but you can copy it to a floppy later.")
    print()
    keyDisk(("%d"):format(id))
  end
end

local function computers()
  while true do
    P.title("Computers (this bank is ID " .. os.getComputerID() .. ")")
    for _, id in ipairs(sortedKeys(L.s.nodes, true)) do
      local n, seen = L.s.nodes[id], S.seen[id]
      print(("%s: %s (%s) %s%s"):format(id, n.name, n.role,
        n.revoked and "REVOKED" or S:online(id) and "online" or "offline", seen and seen.version ~= "" and " v" .. seen.version or ""))
      if seen and seen.note ~= "" then print("   " .. seen.note) end
      for _, s in ipairs(seen and seen.stock or {}) do print(("   %d x %s"):format(s.count, s.item)) end
      local h = L.s.holds[id]
      if h then print(("   Unfinished cash-out: %d for card #%s"):format(h.amount, h.acct:sub(2))) end
    end
    print()
    local n = P.choose("Choose (blank = back)", { "Enroll a computer", "Revoke a computer's key",
      "Refund a lost table's bets", "Close a lost ATM's cash-out", "Rename a computer",
      "Copy a computer's key to a floppy" })
    if not n then return end
    if n == 1 then
      enroll()
    else
      local id = P.number("Computer ID")
      id = id and ("%d"):format(id)
      if not id then
        -- nothing to do
      elseif n == 2 then
        print("It stops working until it's enrolled again. Only do this if it's lost or no longer trusted.")
        if P.yes("Revoke it?") then act({ op = "revoke", node = id }) end
      elseif n == 3 then
        print("Only for a table that's gone for good. Results it already drew are lost, and all its bets go back to players.")
        if P.yes("Refund its bets?") then
          act({ op = "refundTable", node = id }, function(x) return "Refunded " .. x.refunded .. " credits." end)
        end
      elseif n == 4 then
        local h = L.s.holds[id]
        if not h then
          printError("It has no unfinished cash-out.")
        else
          print("First check the ATM's staging and tray, and ask the player.")
          local spent = P.number(("Of %d credits, how many were paid out in items?"):format(h.amount))
          if spent and P.yes(("Record %d paid and return %d to the card?"):format(spent, h.amount - spent)) then
            act({ op = "closeHold", node = id, spent = spent })
          end
        end
      elseif n == 5 then
        if not L.s.nodes[id] then
          printError("That computer isn't enrolled.")
        else
          print("Now: " .. L.s.nodes[id].name)
          local name = P.ask("New name (blank = cancel)")
          if name ~= "" then act({ op = "renameNode", node = id, name = name }, "Renamed. Its key is unchanged.") end
        end
      elseif n == 6 then
        local node = L.s.nodes[id]
        if not node or node.revoked then
          printError("That computer isn't enrolled.")
        else
          print("This is the key for: " .. node.name)
          keyDisk(id)
        end
      end
    end
    P.pause()
  end
end

local function dashboard()
  P.title("Dashboard")
  print("A read-only display for an advanced monitor, 3x2 or larger.")
  print("It shows house funds and problems, so put it where only admins can see it.")
  print()
  print("Now: " .. dash:status())
  print()
  local n = P.choose("Choose (blank = back)", { dash.name and "Use a different monitor" or "Choose a monitor", "Turn it off" })
  if n == 1 then
    local old = dash.name
    dash:choose(nil, true) -- let go of its monitor while you choose
    local picked = Devices.monitor("Bank dashboard")
    if picked then dash:choose(picked) else dash:choose(old, true) end
  elseif n == 2 then
    dash:choose(nil)
    print("The dashboard is off.")
  end
  if n then P.pause() end
end

local function overview()
  local t = Ledger.totals(L.s)
  local w, h = term.getSize()
  term.setBackgroundColor(colors.black)
  term.clear()
  local function line(y, a, b, col)
    term.setCursorPos(2, y)
    term.setTextColor(colors.lightGray)
    term.write(a)
    term.setTextColor(col or colors.white)
    term.setCursorPos(24, y)
    term.write(b)
  end
  term.setCursorPos(2, 1)
  term.setTextColor(colors.yellow)
  term.write("CASINO BANK  (computer " .. os.getComputerID() .. ")")
  line(3, "House funds", tostring(t.house), t.house == 0 and colors.red or colors.lime)
  line(4, "  covering bets", tostring(t.reserved))
  line(5, "On player cards", tostring(t.cards))
  line(6, "Bets in play", tostring(t.stakes))
  line(7, "Cash-outs in progress", tostring(t.holds))
  line(8, "Deposits - cash-outs", tostring(t.net))
  line(9, "Books", t.ok and "balanced" or "NOT BALANCED", t.ok and colors.lime or colors.red)
  local on, all = 0, 0
  for id, n in pairs(L.s.nodes) do
    if not n.revoked then
      all = all + 1
      if S:online(id) then on = on + 1 end
    end
  end
  line(10, "Computers online", on .. " of " .. all, on == all and colors.white or colors.orange)
  local modem = Net.openModem()
  line(11, "Modem", modem or "NONE - attach an ender modem", modem and colors.white or colors.red)
  line(12, "Dashboard", dash:status())
  line(13, "Updates", Updates.summary(rollout))
  if t.house == 0 then
    term.setCursorPos(2, 14)
    term.setTextColor(colors.orange)
    term.write("Tables need house funds. Deposit at an ATM,")
    term.setCursorPos(2, 15)
    term.write("then Cards > your card > move to the house.")
  end
  term.setTextColor(colors.yellow)
  term.setCursorPos(2, h - 2)
  term.write("[C]ards  [T]ables  c[O]mputers  [L]og")
  term.setCursorPos(2, h - 1)
  term.write("[D]ashboard  [U]pdates  [Q]uit")
end

local PAGES = { c = cards, t = tables, o = computers, l = showLog, d = dashboard, u = Updates.run }

local function screens()
  while true do
    overview()
    local timer = os.startTimer(2)
    local ev, v = os.pullEvent()
    while not (ev == "char" or ev == "timer" and v == timer) do ev, v = os.pullEvent() end
    os.cancelTimer(timer)
    if ev == "char" then
      v = v:lower()
      if PAGES[v] then
        PAGES[v]()
      elseif v == "q" then
        P.title("Stop the bank?")
        print("ATMs and tables will wait until it starts again.")
        if P.yes("Stop it?") then Sched.stop() return end
      end
    end
  end
end

function Console.run()
  L = Ledger.open(DIR)
  L.onCommit = audit
  S = Server.new(L)
  rng = Rng.open(DIR .. "/rng.dat", "bank")
  dash = Dashboard.new(L, S, DIR .. "/screen.dat")
  rollout = Rollout.new({ path = DIR .. "/rollout.dat", ledger = L, server = S })
  S.rollout = rollout
  Updates.open({ rollout = rollout, ledger = L, server = S, audit = audit })
  Net.openModem()
  Sched.spawn("updater", function() rollout.updater:run() end)
  Sched.spawn("rollout", function() rollout:run() end)
  Sched.spawn("update checks", function() rollout:checks() end)
  Sched.spawn("server", function() S:run() end)
  Sched.spawn("dashboard", function() dash:run() end)
  Sched.spawn("console", screens)
  Sched.run()
  L:close()
end

return Console
