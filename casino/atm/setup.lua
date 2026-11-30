-- ATM part of setup: choose its monitor, drive and three inventories.
local D = require("casino.lib.devices")
local P = require("casino.lib.prompt")
local Cards = require("casino.atm.cards")

-- Choose the chest for free cards. The test moves a real floppy into the drive
-- and back, so free cards only turn on if that works here.
local function cardChest(atm)
  print()
  if not P.yes("Give out free cards from a chest of blank floppies?") then
    atm.cards = nil
    return
  end
  for _, side in ipairs(redstone.getSides()) do
    if atm.drive == side then
      atm.cards = nil
      printError("The drive must be on the wired network, not touching this computer. Free cards are off.")
      print("Move the drive, then choose the ATM's devices again.")
      return
    end
  end
  print("\nUse a locked chest on the wired network. Put only new, blank floppies in it, and leave the drive empty.")
  local chest = D.inventory("card chest", { [atm.tray] = true, [atm.staging] = true, [atm.vault] = true })
  while chest do
    print("Testing: moving a floppy to the drive and back...")
    local ok, err = Cards.test(chest, atm.drive)
    if ok then
      atm.cards = chest
      print("It works. Free cards are on.")
      return
    end
    printError(err)
    if not P.yes("Try again?") then break end
  end
  atm.cards = nil
  print("Free cards are off. Everything else still works.")
end

return function(node)
  P.title("ATM devices")
  if node.atm and P.yes("Keep the current devices?") then
    if P.yes(node.atm.cards and "Change or turn off free cards?" or "Set up free cards?") then cardChest(node.atm) end
    return true
  end
  if fs.exists("/casino_data/atm.dat") then
    local st = require("casino.lib.store").load("/casino_data/atm.dat")
    if st and st.tx then
      printError("This ATM has an unfinished transaction. Start it and let that finish before changing devices.")
      return false
    end
  end

  local atm = {}
  atm.monitor = D.monitor("ATM screen (2x2 or larger)")
  if not atm.monitor then return false end

  print("\nConnect three inventories with wired modems, not touching this computer:")
  print(" tray    - players put in and take out items")
  print(" staging - locked; must be empty")
  print(" vault   - locked; holds the casino's items")
  local taken = {}
  for _, what in ipairs({ "tray", "staging", "vault" }) do
    print()
    atm[what] = D.inventory(what, taken)
    if not atm[what] then return false end
    taken[atm[what]] = true
  end
  if next(peripheral.call(atm.staging, "list")) then
    printError("Staging must be empty. Empty it, then run setup again.")
    return false
  end

  print()
  atm.drive = D.drive("player cards")
  if not atm.drive then return false end
  cardChest(atm)
  node.atm = atm
  return true
end
