-- Thunder Peak: Zeus throws bolts that turn symbols wild, and three temples
-- win free spins, when bolts strike much more often.
local S = require("casino.games.slots")
local F = require("casino.slots.features")

return {
  name = "Thunder Peak", title = "ZEUS", about = "20 lines, wild bolts and free spins",
  reels = 5, rows = 3, lines = S.lines(5, 20),
  cost = 10, maxWin = 500,
  order = { "W", "Z", "E", "H", "V", "A", "K", "Q", "J", "T" },
  symbols = {
    W = { name = "Bolt (wild)", wild = true, pays = { [3] = 25, [4] = 100, [5] = 500 }, art = {
      "..111", "..11.", ".11..", ".1111", "11111", "..11.",
      "..1..", ".11..", ".1...", "1....", ".....", "....." }, narrow = {
      "..11", ".11.", ".11.", "1111", "1111", "..1.",
      ".11.", ".1..", ".1..", "1...", "....", "...." } },
    Z = { name = "Zeus", pays = { [3] = 25, [4] = 100, [5] = 500 }, art = {
      "1.1.1", "11111", "11111", "99999", "9f9f9", "99999",
      "00000", "00000", "00000", ".000.", "..0..", "....." }, narrow = {
      "1..1", "1111", "1111", "9999", "9ff9", "9999",
      "0000", "0000", "0000", ".00.", ".00.", "...." } },
    E = { name = "Eagle", pays = { [3] = 15, [4] = 50, [5] = 200 }, art = {
      ".000.", "00000", "00000", "0f0f0", "00000", "00000",
      "01110", "01110", "01110", "bbbbb", "bbbbb", "....." }, narrow = {
      ".00.", "0000", "0000", "0ff0", "0000", "0000",
      "0110", "0110", "0110", "bbbb", "bbbb", "...." } },
    H = { name = "Helmet", pays = { [3] = 12, [4] = 40, [5] = 125 }, art = {
      ".222.", "22222", "22222", "11111", "1f1f1", "11111",
      "11.11", "11.11", "11.11", "1...1", ".....", "....." }, narrow = {
      ".22.", "2222", "2222", "1111", "1ff1", "1111",
      "1111", "1111", "1..1", "1..1", "....", "...." } },
    V = { name = "Vase", pays = { [3] = 10, [4] = 30, [5] = 100 }, art = {
      ".999.", "..9..", ".999.", "99999", "99999", "99999",
      "9f9f9", "9f9f9", "9f9f9", ".999.", ".999.", "....." }, narrow = {
      ".99.", ".99.", ".99.", "9999", "9999", "9999",
      "9ff9", "9ff9", "9ff9", ".99.", ".99.", "...." } },
    A = { name = "Ace", pays = { [3] = 5, [4] = 15, [5] = 50 }, letter = "A", color = "2" },
    K = { name = "King", pays = { [3] = 5, [4] = 15, [5] = 50 }, letter = "K", color = "8" },
    Q = { name = "Queen", pays = { [3] = 4, [4] = 10, [5] = 30 }, letter = "Q", color = "a" },
    J = { name = "Jack", pays = { [3] = 4, [4] = 10, [5] = 30 }, letter = "J", color = "5" },
    T = { name = "Temple (scatter)", scatter = true, pays = { [3] = 20, [4] = 50, [5] = 200 }, art = {
      "..1..", ".111.", "11111", "0.0.0", "0.0.0", "0.0.0",
      "0.0.0", "0.0.0", "0.0.0", "00000", "00000", "....." }, narrow = {
      ".11.", "1111", "1111", "0..0", "0..0", "0..0",
      "0..0", "0..0", "0..0", "0000", "0000", "...." } },
  },
  strips = {
    "JQAVKHJQZEKATJVQKHJAEQKVJQZAHK",
    "QKJEAVQHJKWAQZJTVKEJQHAKVJQAEK",
    "KAJQVHTKJEAQZKJWVQHAJKEQJAVKQH",
    "AJKQHVEJAKQWZJTQKVAHJQEKAJQVKH",
    "JKQAHEVJKQZATJQKVHAJEQKAJVQKHA",
  },
  features = {
    F.strike({ name = "bolt", symbol = "W", keep = "T", chance = { 1, 12 }, freeChance = { 2, 5 },
      counts = { { n = 1, weight = 3 }, { n = 2, weight = 4 }, { n = 3, weight = 2 }, { n = 4, weight = 1 } } }),
    F.freeSpins({ scatter = "T", spins = { [3] = 8, [4] = 12, [5] = 16 }, again = { [3] = 5 }, max = 30, mult = 2 }),
  },
  rules = { "Bolts turn", "symbols wild", "3 temples:", "8 free spins", "that pay x2" },
  tease = { symbol = "T", need = 3 },
  palette = { ["e"] = 0x8A2A8F, ["3"] = 0x10254A, ["4"] = 0x17325F, ["7"] = 0x081428, ["2"] = 0xFF5A5A, ["8"] = 0x62B8FF, ["a"] = 0xC79BFF,
    ["1"] = 0xFFD84A, ["9"] = 0xF0A060, ["b"] = 0xC48548, ["6"] = 0x93ABD0 },
  sounds = {
    bolt = { { 0, sound = "minecraft:entity.lightning_bolt.thunder", volume = 0.6 }, { 0.1, "snare", 2, 0.9 }, { 0.2, "bell", 22, 0.7 } },
    free = { { 0, "didgeridoo", 8, 0.9 }, { 0.2, "chime", 8, 0.9 }, { 0.35, "chime", 13, 0.9 }, { 0.5, "bell", 20, 1 } },
  },
}
