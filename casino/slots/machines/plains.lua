-- Open Plains: 243 ways to win. Six buffalo start a stampede of respins, and
-- three lanterns let the player open tents at the campfire.
local F = require("casino.slots.features")

return {
  name = "Open Plains", title = "PLAINS", about = "243 ways, stampedes and a pick bonus",
  reels = 5, rows = 3, ways = true,
  cost = 10, maxWin = 500,
  order = { "W", "B", "F", "R", "O", "A", "K", "Q", "J", "L" },
  symbols = {
    W = { name = "Sun (wild)", wild = true, art = {
      "......", "1.1.1.", ".111..", "11111.", "11111.", "11111.",
      "11111.", "11111.", ".111..", "1.1.1.", "......", "......" } },
    B = { name = "Buffalo", pays = { [3] = 2, [4] = 6, [5] = 20 }, art = {
      "0...0.", "0...0.", "00.00.", "bbbbb.", "bfbfb.", "bbbbb.",
      "bbbbb.", ".bbb..", ".bbb..", ".fff..", ".fff..", "......" } },
    F = { name = "Fox", pays = { [3] = 6, [4] = 16, [5] = 50 }, art = {
      "9...9.", "99.99.", "99999.", "9f9f9.", "99999.", "99999.",
      "09990.", "09990.", "09990.", "..f...", "......", "......" } },
    R = { name = "Hare", pays = { [3] = 5, [4] = 14, [5] = 40 }, art = {
      "......", ".d.d..", ".d.d..", ".d.d..", ".d.d..", ".d.d..",
      "ddddd.", "dfdfd.", "ddddd.", "ddfdd.", "ddddd.", ".ddd.." } },
    O = { name = "Owl", pays = { [3] = 5, [4] = 12, [5] = 35 }, art = {
      "a...a.", "aa.aa.", "aaaaa.", "a1a1a.", "a1a1a.", "aaaaa.",
      "aa9aa.", "aa9aa.", "aaaaa.", ".aaa..", "..a...", "......" } },
    A = { name = "Ace", pays = { [3] = 3, [4] = 6, [5] = 18 }, letter = "A", color = "2" },
    K = { name = "King", pays = { [3] = 3, [4] = 6, [5] = 18 }, letter = "K", color = "8" },
    Q = { name = "Queen", pays = { [3] = 2, [4] = 5, [5] = 14 }, letter = "Q", color = "0" },
    J = { name = "Jack", pays = { [3] = 2, [4] = 5, [5] = 14 }, letter = "J", color = "5" },
    L = { name = "Lantern (bonus)", scatter = true, art = {
      "..d...", ".d.d..", ".ddd..", "ddddd.", "d111d.", "d111d.",
      "d111d.", "d121d.", "d121d.", "ddddd.", ".ddd..", "......" } },
  },
  strips = {
    "BBBQAJFKRQOJAKQLJFRKOAQJROKQFJAO",
    "JBBBQKAFWJORKQAJLKQRFOJARQKOFJAQ",
    "QBBBKJROAFQJWKLAQJOKFRAQJRKOFAJQ",
    "KBBBAQFJORKQAWJLQKRAOJFKRQOAJFKQ",
    "ABBBJKQRFOAJQKLQAJROKFQJARKOFQJK",
  },
  features = {
    F.holdAndRespin({ symbols = "B", need = 6, max = 5, name = "stampede", text = "STAMPEDE!" }),
    F.pickBonus({ scatter = "L", need = 3, count = 3, title = "PICK 3", text = "CAMPFIRE",
      prizes = { 20, 20, 30, 30, 50, 60, 80, 120, 250 } }),
  },
  rules = { "6 buffalo:", "they stay, the", "rest respin", "3 lanterns:", "pick 3 tents" },
  tease = { symbol = "L", need = 3 },
  palette = { ["e"] = 0x2F55B8, ["3"] = 0x123A3A, ["4"] = 0x184A48, ["7"] = 0x0A2020, ["2"] = 0xFF6248, ["8"] = 0x6CC8F0, ["a"] = 0xB58AD8,
    ["1"] = 0xFFC93C, ["9"] = 0xFF8A34, ["b"] = 0xB8733C, ["6"] = 0x9CC4B8 },
  sounds = {
    stampede = { { 0, "basedrum", 4, 1 }, { 0.15, "basedrum", 8, 0.8 }, { 0.25, "basedrum", 8, 0.8 }, { 0.5, "basedrum", 4, 1 },
      { 0.65, "basedrum", 8, 0.8 }, { 0.75, "basedrum", 8, 0.8 }, { 1, "didgeridoo", 6, 1 } },
    stop = { { 0, "basedrum", 6, 0.6 }, { 0, "xylophone", 2, 0.4 } },
  },
}
