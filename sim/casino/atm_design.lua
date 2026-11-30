-- Design preview for free cards at the ATM (sample data only, not the real ATM).
-- The new card stays in the drive, ready to use.
-- Needs five 2x2 monitors: home, making, done, account and empty.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Screen = require("casino.lib.ui")

-- the same colors as casino/atm/ui.lua
local PALETTE = { ["0"] = 0xF4F1E8, ["1"] = 0xD9A441, ["4"] = 0xFFD877, ["5"] = 0x4FC37A, ["7"] = 0x2A3550,
  ["8"] = 0x9AA7C2, ["9"] = 0x3D7BD9, ["e"] = 0xE0564F, ["f"] = 0x0E1526 }
local BG, PANEL, TEXT, DIM, GOLD, BRIGHT, GREEN = "f", "7", "0", "8", "1", "4", "5"

local function page(name, fn)
  local s = Screen.new(name, { palette = PALETTE, minW = 36, minH = 24 })
  assert(s:ready(), name .. " is too small")
  local c, w, h = s.canvas, s.w, s.h
  s:clear(BG)
  c:fill(1, 1, w, 3, PANEL)
  c:text(3, 2, "CASINO ATM", BRIGHT, PANEL)
  c:text(w - 7, 2, "ONLINE", GREEN, PANEL)
  c:fill(1, 4, w, 1, BG, "\140", GOLD)
  local function say(y, text, col) c:center(1, y, w, text, col or TEXT, BG) end
  local function button(y, bh, label, bg, off, sub)
    s:button({ id = label, x = 3, y = y, w = w - 4, h = bh, label = label, sub = sub, off = off,
      bg = off and PANEL or bg, fg = off and DIM or (bg == PANEL and TEXT or BG) })
  end
  fn(say, button, h)
  s:flush()
end

local function insert(say)
  say(7, "Insert your card", BRIGHT)
  say(9, "Put your casino card")
  say(10, "in the drive.")
end

page("home", function(say, button, h)
  insert(say)
  say(14, "New here?", BRIGHT)
  say(15, "Get a card, ready to use.", DIM)
  button(h - 6, 5, "GET A FREE CARD", GOLD)
end)

page("making", function(say)
  say(8, "MAKING YOUR CARD", BRIGHT)
  say(11, "Please wait.")
  say(13, "Don't touch the drive.")
  say(17, "Your card will stay in the", DIM)
  say(18, "drive, ready to use.", DIM)
end)

page("done", function(say, button)
  say(6, "YOUR CARD IS READY", GREEN)
  say(7, "Card #128", BRIGHT)
  say(9, "It's in the drive, ready to use.")
  say(11, "Eject it before you leave!", BRIGHT)
  say(13, "No PIN: anyone holding this", DIM)
  say(14, "card can spend its credits.", DIM)
  button(16, 3, "ADD CREDITS", GOLD)
  button(20, 3, "EJECT CARD", PANEL)
end)

-- the normal account screen; only the reminder at the bottom is new
page("account", function(say, button)
  say(6, "#128", DIM)
  say(7, "0 credits", BRIGHT)
  say(9, "In the tray: 0 credits")
  button(12, 3, "DEPOSIT", GREEN, "Put items in the tray first")
  button(16, 3, "CASH OUT", GOLD, "There are no credits on this card")
  button(20, 3, "EJECT CARD", PANEL)
  say(24, "Eject your card before you leave", BRIGHT) -- messages cover this row
end)

page("empty", function(say, button, h)
  insert(say)
  say(14, "Need a card?", BRIGHT)
  say(15, "You can also use your own", DIM)
  say(16, "blank floppy.", DIM)
  button(h - 6, 5, "OUT OF CARDS", GOLD, "Please tell an admin")
end)
