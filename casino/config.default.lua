-- Default casino settings. DON'T EDIT THIS FILE: updates replace it.
-- Edit /casino/config.lua instead. It's made from this file the first time the
-- casino or setup runs, and updates never change it. Anything you leave out of
-- it uses the value here. Restart the computer to apply changes.
return {
  -- Money (ATMs). Keep this list the same on every ATM.
  --   item   exact item ID
  --   value  credits each one is worth (whole number)
  --   payout true: cash-outs can pay with it; false: deposits only
  -- Cash-outs can't pay less than the cheapest payout item is worth, and go up
  -- by the biggest number that divides every payout item's value evenly.
  -- WARNING: with more than one item, players can deposit one and cash out
  -- another at these rates.
  -- Set values with your farms in mind, or use payout = false.
  -- Changing a value also changes what everyone's existing credits can buy.
  currency = {
    { item = "minecraft:diamond", value = 100, payout = true },
    -- To take more items, add a line for each one, for example:
    -- { item = "minecraft:gold_ingot", value = 20, payout = true },
  },

  -- Game tables. (Bet limits, volume, mute and reduced motion are set at the bank.)
  chips = { 1, 5, 25, 100, 500 }, -- exactly 5, smallest first
  bettingTime = 30,   -- seconds to bet, starting from the first bet (10 to 300)
  confirmTime = 15,   -- seconds to wait for the bank to approve bets (5 to 60)
  -- false turns off a group of sounds
  sounds = { buttons = true, timer = true, game = true, results = true },
  showTimings = false, -- true shows drawing times on the table computer's own screen
}
