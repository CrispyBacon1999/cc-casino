-- Neon Sevens: five lines, mixed sevens and bars, and wilds that double wins.
local S = require("casino.games.slots")

return {
  name = "Neon Sevens", title = "SEVENS", about = "5 lines. Each wild doubles its win",
  reels = 3, rows = 3, lines = S.lines(3, 5),
  cost = 5, maxWin = 250,
  order = { "W", "R", "U", "3", "2", "1", "L", "-" },
  symbols = {
    W = { name = "Wild x2", wild = true, mult = 2, pays = { [3] = 1000 }, art = {
      ".11111111.", "1111111111", "1111111111", "11f1f1fff1", "11f1f111f1", "111f11fff1",
      "11f1f1f111", "11f1f1fff1", "1111111111", "1111111111", "1111111111", ".11111111." } },
    R = { name = "Red seven", group = "sevens", pays = { [3] = 140 }, art = {
      ".22222222.", ".22222222.", ".22222222.", ".....2222.", "....2222..", "....222...",
      "...2222...", "...222....", "..2222....", "..2222....", "..2222....", ".........." } },
    U = { name = "Blue seven", group = "sevens", pays = { [3] = 80 }, art = {
      ".88888888.", ".88888888.", ".88888888.", ".....8888.", "....8888..", "....888...",
      "...8888...", "...888....", "..8888....", "..8888....", "..8888....", ".........." } },
    ["3"] = { name = "Triple bar", group = "bars", pays = { [3] = 50 }, art = {
      "cccccccccc", "cccccccccc", "cccccccccc", "..........", "cccccccccc", "cccccccccc",
      "cccccccccc", "..........", "cccccccccc", "cccccccccc", "cccccccccc", ".........." } },
    ["2"] = { name = "Double bar", group = "bars", pays = { [3] = 25 }, art = {
      "..........", "..........", "9999999999", "9999999999", "9999999999", "..........",
      "9999999999", "9999999999", "9999999999", "..........", "..........", ".........." } },
    ["1"] = { name = "Bar", group = "bars", pays = { [3] = 12 }, art = {
      "..........", "..........", "..........", "..........", "dddddddddd", "dddddddddd",
      "dddddddddd", "..........", "..........", "..........", "..........", ".........." } },
    L = { name = "Bell", pays = { [3] = 12 }, art = {
      "....11....", "...1111...", "..111111..", "..111111..", "..111111..", ".11111111.",
      ".11111111.", ".11111111.", "1111111111", "....99....", "....99....", ".........." } },
    ["-"] = { name = "Blank" },
  },
  groups = {
    sevens = { name = "Any sevens", pays = { [3] = 40 } },
    bars = { name = "Any bars", pays = { [3] = 6 } },
  },
  strips = {
    "1-L-2-R-1-L-3-U-1-2-L-W-",
    "L-1-2-U-3-L-1-R-2-L-W-1-",
    "2-L-1-U-3-L-1-R-2-1-W-L-",
  },
  palette = { ["e"] = 0x3444C8, ["3"] = 0x1A0F33, ["4"] = 0x241545, ["7"] = 0x0C0619, ["2"] = 0xFF2E7E, ["8"] = 0x2ED8FF, ["1"] = 0xFFD23C,
    ["c"] = 0x7CF03C, ["9"] = 0xFF8C2A },
  sounds = {
    stop = { { 0, "bit", 6, 0.5 }, { 0, "basedrum", 12, 0.5 } },
  },
}
