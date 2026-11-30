-- Which files each kind of computer needs. mkdisk and the tests use this list;
-- casino/FILES.md is the readable version (a test checks that they match).
local M = { version = dofile("/casino/version.lua"), build = dofile("/casino/build.lua") }

local SHARED = {
  "casino/version.lua", "casino/build.lua", "casino/config.default.lua", "casino/startup.lua", "casino/main.lua", "casino/setup.lua",
  "casino/lib/store.lua", "casino/lib/net.lua", "casino/lib/rng.lua", "casino/lib/sched.lua", "casino/lib/sha256.lua",
  "casino/lib/conf.lua", "casino/lib/prompt.lua", "casino/lib/keydisk.lua",
  "casino/lib/bundle.lua", "casino/lib/installer.lua", "casino/lib/updater.lua",
}
-- monitors and player cards: the ATM and every table
local SCREEN = { "casino/lib/pix.lua", "casino/lib/ui.lua", "casino/lib/card.lua",
  "casino/lib/devices.lua" }

-- everything the game tables share
local TABLE = { "casino/table/runtime.lua", "casino/table/client.lua", "casino/table/setup.lua",
  "casino/table/sound.lua", "casino/table/anim.lua", "casino/table/widgets.lua" }

-- Saved data versions. `data` is the version this code writes. Increase it
-- when the previous code couldn't safely read what the new code saves.
-- `reads` is the oldest version this code can read. If two builds have
-- different data versions, an update between them can't be undone.
-- scripts/release.py reads this table too, so keep its layout.
M.packages = {
  bank = { role = "bank", title = "Bank", data = 1, reads = 1, groups = { SHARED, {
    "casino/bank/ledger.lua", "casino/bank/server.lua", "casino/bank/console.lua",
    "casino/bank/dashboard.lua", "casino/bank/rollout.lua", "casino/bank/updates.lua", "casino/lib/pix.lua", "casino/lib/ui.lua", "casino/lib/devices.lua",
    "casino/table/widgets.lua",
  } } },
  atm = { role = "atm", title = "ATM", data = 1, reads = 1, groups = { SHARED, SCREEN, {
    "casino/atm/cashier.lua", "casino/atm/cards.lua", "casino/atm/ui.lua", "casino/atm/setup.lua",
  } } },
  roulette = { role = "table", title = "Roulette", data = 1, reads = 1, groups = { SHARED, SCREEN, TABLE, {
    "casino/games/roulette.lua", "casino/play/roulette.lua", "casino/views/roulette.lua",
    "casino/themes/roulette.lua", "casino/sounds/roulette.lua",
  } } },
  craps = { role = "table", title = "Craps", data = 1, reads = 1, groups = { SHARED, SCREEN, TABLE, {
    "casino/games/craps.lua", "casino/play/craps.lua", "casino/views/craps.lua",
    "casino/themes/craps.lua", "casino/sounds/craps.lua", "casino/table/book.lua",
  } } },
  blackjack = { role = "table", title = "Blackjack", data = 1, reads = 1, groups = { SHARED, SCREEN, TABLE, {
    "casino/games/blackjack.lua", "casino/play/blackjack.lua", "casino/views/blackjack.lua",
    "casino/themes/blackjack.lua", "casino/sounds/blackjack.lua", "casino/table/book.lua", "casino/table/hands.lua",
  } } },
  slots = { role = "table", title = "Slots", data = 1, reads = 1, groups = { SHARED, SCREEN, TABLE, {
    "casino/games/slots.lua", "casino/play/slots.lua", "casino/views/slots.lua",
    "casino/themes/slots.lua", "casino/sounds/slots.lua", "casino/slots/features.lua",
    "casino/slots/machines/cherry.lua", "casino/slots/machines/plains.lua",
    "casino/slots/machines/sevens.lua", "casino/slots/machines/thunder.lua",
  } } },
}

-- The oldest bank build that these tables and ATMs work with.
M.minBank = 0

function M.files(pkg)
  local out = {}
  for _, g in ipairs(M.packages[pkg].groups) do
    for _, f in ipairs(g) do out[#out + 1] = f end
  end
  table.sort(out)
  return out
end

-- What goes on a disk: the same program without indentation or comment lines,
-- which archive.lua then compresses into one file. Comment lines become empty ones, so line numbers
-- in errors still match the source. config.default.lua keeps its comments,
-- because config.lua is made from it. Don't use [[ ]] strings or comments that
-- span lines in casino files: this would change them (a test checks).
function M.pack(path, body)
  if path == "casino/config.default.lua" then return body end
  return (body:gsub("[^\n]*", function(line)
    line = line:gsub("^[ \t]+", "")
    return line:find("^%-%-") and "" or line
  end))
end

-- extra files only the disk-making computer needs
M.maker = { "casino/manifest.lua", "casino/mkdisk.lua", "casino/install.lua", "casino/archive.lua" }

return M
