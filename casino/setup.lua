-- Set up this computer as the bank, an ATM or a table. Safe to run again.
package.path = "/?.lua;" .. package.path

-- First of all: never run programs from a disk when this computer starts up.
settings.set("shell.allow_disk_startup", false)
if not settings.save() then error("Couldn't save settings, so setup can't continue safely.", 0) end

local Store = require("casino.lib.store")
local P = require("casino.lib.prompt")
local Net = require("casino.lib.net")
local Conf = require("casino.lib.conf")
local KeyDisk = require("casino.lib.keydisk")

local DATA = "/casino_data"
local NODE = DATA .. "/node.dat"
-- a key that works, saved until setup is finished: { bank, key }
local PENDING = DATA .. "/key.dat"

if _G.__casino_running then return printError("Exit the casino program first.") end
fs.makeDir(DATA)
if Conf.create() then print("Made /casino/config.lua") end

local ROLES = {
  { id = "bank", title = "Bank (main computer, holds all balances)", file = "/casino/bank/console.lua" },
  { id = "atm", title = "ATM", file = "/casino/atm/ui.lua" },
  { id = "table", title = "Game table", file = "/casino/table/runtime.lua" },
}

local old = Store.load(NODE)
local saved = Store.load(PENDING) or old

local function pickRole()
  if old then return old.role end
  local have, titles = {}, {}
  for _, r in ipairs(ROLES) do
    if fs.exists(r.file) then
      have[#have + 1] = r
      titles[#titles + 1] = r.title
    end
  end
  if #have == 1 then return have[1].id end
  if #have == 0 then return nil end
  local n = P.choose("What is this computer?", titles)
  return n and have[n].id
end

local function waitForModem()
  while not Net.openModem() do
    print("Attach an ender or wireless modem to this computer. Waiting...")
    os.pullEvent("peripheral")
  end
end

-- Wait for a key disk, or for Enter. Returns the key disk's key, or nil.
local function keyDisk()
  local told
  print("Put the key disk in a drive here,")
  print(saved and saved.key and "or press Enter to keep the current key or type one." or "or press Enter to type the key.")
  while true do
    local rec, why = KeyDisk.find(os.getComputerID())
    if rec then
      print()
      print(("Found a key for bank %d in %s."):format(rec.bank, rec.disk.drive))
      if saved and saved.bank and saved.bank ~= rec.bank then
        printError("That's a different bank! This computer uses bank " .. saved.bank .. ".")
      end
      -- a player could leave a fake key in a drive they can reach
      print("Only use it if you put it there and the bank ID is right.")
      return P.yes("Use this key?") and rec or nil
    end
    if why and why ~= told then printError(why) end
    told = why
    local ev, k
    repeat ev, k = os.pullEvent()
    until ev == "disk" or ev == "disk_eject" or ev == "peripheral" or ev == "peripheral_detach"
      or ev == "key" and (k == keys.enter or k == keys.numPadEnter)
    if ev == "key" then return nil end
  end
end

-- Ask for the bank's ID and this computer's key, and check that they work.
-- Also returns the bank's settings for each table, which include its new name
-- if it was renamed.
local function enroll()
  waitForModem()
  while true do
    P.title("Connect to the bank")
    print("This computer's ID is " .. os.getComputerID())
    print("At the bank, choose cOmputers > Enroll a computer,")
    print("then write its key to a floppy (or note it down).")
    print()
    local disk = keyDisk()
    local bank, key
    if disk then
      bank, key = disk.bank, disk.key
    else
      bank = P.number("Bank ID", saved and saved.bank)
      key = P.ask("Key" .. (saved and saved.key and " (blank = keep current)" or ""))
      key = key and key:upper():gsub("[^A-Z0-9]", "")
      if (not key or key == "") and saved then key = saved.key end
    end
    if bank and key and #key == 24 then
      local tables = {}
      for i, t in ipairs(old and old.tables or {}) do tables[i] = { name = t.name, game = t.game } end
      print("Checking...")
      -- a throwaway client: it never touches the saved outbox
      local c = setmetatable({ bank = bank, key = key, replies = {}, retry = 2 }, { __index = Net.Client })
      local reply
      parallel.waitForAny(function() c:receiver() end, function()
        for _ = 1, 4 do
          reply = c:call({ op = "hello", tables = tables })
          if reply then return end
        end
      end)
      if reply then
        print("Connected.")
        -- Save the key before erasing it from the disk, so it's always in at
        -- least one place, even if setup is stopped before it finishes.
        if not old or old.key ~= key or old.bank ~= bank then Store.save(PENDING, { bank = bank, key = key }) end
        if disk then
          if KeyDisk.erase(disk) then
            print("The key was erased from the floppy. Take it out; you can use it again.")
          else
            printError("Couldn't erase the key from the floppy! Delete " .. KeyDisk.FILE .. " from it, or destroy the floppy.")
          end
          P.pause()
        end
        return bank, key, reply.settings
      end
      printError("No answer. Check the ID, the key, both modems, and that the bank is running.")
    else
      printError("Enter the bank's number and the 24-character key.")
    end
    if not P.yes("Try again?") then return end
  end
end

local role = pickRole()
if not role then return printError("No casino package is installed here.") end
P.title("Casino setup: " .. role)

local node = old or { role = role }
if role == "bank" then
  waitForModem()
  if not os.getComputerLabel() then os.setComputerLabel("Casino Bank") end
  print("The bank is ready. Its ID is " .. os.getComputerID() .. ".")
  print("Keep this computer locked away and its chunk loaded.")
else
  local bank, key, settings = enroll()
  if not bank then return print("Setup stopped. Nothing was changed.") end
  local stopped = fs.exists(PENDING) and "Setup stopped. The key is saved for next time, but nothing else was changed."
    or "Setup stopped. Nothing was changed."
  node.bank, node.key = bank, key
  local devices = require(role == "atm" and "casino.atm.setup" or "casino.table.setup")
  if not devices(node, settings) then return print(stopped) end
  if not os.getComputerLabel() then os.setComputerLabel(role == "atm" and "Casino ATM" or "Casino Table") end
end
Store.save(NODE, node)
if fs.exists(PENDING) then fs.delete(PENDING) end
print()
if P.yes("Start the casino now?") then shell.run("/casino/main.lua") end
