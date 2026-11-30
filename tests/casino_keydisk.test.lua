-- Key disks: what they can be written to, what's accepted from one, and that
-- keys are erased. Drives are tables here, and each floppy is a folder.
package.path = "/?.lua;/?/init.lua;" .. package.path
local K = require("casino.lib.keydisk")
local T = ccunit

local KEY = ("AB12"):rep(6)
local REC = { bank = 1, node = 3, key = KEY }
local drives -- name -> { id, label, path } or {} when empty

local real = {}
for k, v in pairs(peripheral) do real[k] = v end
peripheral.getNames = function()
  local out = { "top" }
  for n in pairs(drives) do out[#out + 1] = n end
  return out
end
peripheral.hasType = function(n, t) return drives[n] ~= nil and t == "drive" end
peripheral.call = function(n, m, ...)
  local d = drives[n] or error("no such drive")
  if m == "getDiskID" then return d.id end
  if m == "getDiskLabel" then return d.label end
  if m == "getMountPath" then return d.path end
  if m == "setDiskLabel" then d.label = (...) return end
  error("unexpected call: " .. m)
end

local function put(path, s) local f = fs.open(path, "w"); f.write(s); f.close() end
local function get(path) local f = fs.open(path, "r"); local s = f.readAll(); f.close(); return s end
local function setup()
  fs.delete("/kd"); fs.makeDir("/kd/a"); fs.makeDir("/kd/b")
  drives = { drive_0 = { id = 10, path = "kd/a" }, drive_1 = {} }
end
local function noCards() return false end
local function first() return K.floppies()[1] end

T.test("write, find and erase: the floppy is blank again afterwards", function()
  setup()
  T.eq(K.problem(first(), noCards), nil)
  T.eq(K.write(first(), REC, noCards), true)
  T.eq(drives.drive_0.label, "Casino Key for computer 3")
  T.eq(textutils.unserializeJSON(get("/kd/a/" .. K.FILE)), REC)
  local rec = K.find(3)
  T.eq({ rec.bank, rec.node, rec.key, rec.disk.drive }, { 1, 3, KEY, "drive_0" })
  T.eq(K.erase(rec), true)
  T.eq(fs.list("/kd/a"), {})
  T.eq(drives.drive_0.label, nil)
  T.eq({ K.find(3) }, {})
  T.eq(K.write(first(), { bank = 1, node = 4, key = KEY }, noCards), true) -- reused
end)

T.test("never written to cards, labelled or used floppies, or things that aren't floppies", function()
  setup()
  local function refused(text, isCard)
    local d = first()
    T.contains(K.problem(d, isCard or noCards) or "", text)
    T.eq((K.write(d, REC, isCard or noCards)), false)
    T.eq(fs.exists("/kd/a/" .. K.FILE), false)
  end
  refused("player card", function(id) return id == 10 end)
  drives.drive_0.label = "Casino Card #10"; refused("labelled")
  drives.drive_0.label = "Casino Install: Bank"; refused("labelled")
  drives.drive_0.label = nil
  put("/kd/a/install.lua", "x"); refused("empty")
  T.eq(get("/kd/a/install.lua"), "x")
  fs.delete("/kd/a/install.lua")
  fs.makeDir("/kd/a/" .. K.FILE); T.contains(K.problem(first(), noCards), "empty")
  fs.delete("/kd/a/" .. K.FILE)
  drives.drive_0.id = nil; T.eq(K.floppies(), {}) -- a pocket computer
end)

T.test("an old key can be replaced, and the floppy can't be swapped first", function()
  setup()
  K.write(first(), REC, noCards)
  local why, old = K.problem(first(), noCards)
  T.eq({ why == nil, old.node }, { true, 3 })
  local d = first()
  drives.drive_0 = { id = 11, path = "kd/b" }
  T.eq((K.write(d, REC, noCards)), false)
  T.eq(fs.list("/kd/b"), {})
  drives.drive_0 = {}
  T.eq((K.write(d, REC, noCards)), false)
end)

T.test("only a valid key for this computer is accepted", function()
  setup()
  K.write(first(), REC, noCards)
  local rec, why = K.find(4)
  T.eq(rec, nil); T.contains(why, "for computer 3")
  local path = "/kd/a/" .. K.FILE
  for _, bad in ipairs({ "", "{", "[]", "5", ("x"):rep(600), "os.reboot()",
    textutils.serializeJSON({ bank = 1, node = 3, key = "short" }),
    textutils.serializeJSON({ bank = 1, node = 3, key = ("a"):rep(24) }),
    textutils.serializeJSON({ bank = "1", node = 3, key = KEY }),
    textutils.serializeJSON({ bank = 1.5, node = 3, key = KEY }),
    textutils.serializeJSON({ bank = -1, node = 3, key = KEY }),
    textutils.serializeJSON({ node = 3, key = KEY }) }) do
    put(path, bad)
    rec, why = K.find(3)
    T.eq(rec, nil, bad); T.contains(why, "damaged")
  end
end)

T.test("the right key is found even with other floppies in other drives", function()
  setup()
  drives.drive_1 = { id = 11, path = "kd/b" }
  K.write(K.floppies()[1], { bank = 1, node = 9, key = KEY }, noCards)
  K.write(K.floppies()[2], REC, noCards)
  local rec, why = K.find(3)
  T.eq({ rec.disk.drive, why }, { "drive_1" })
end)

T.test("erase says when the key might still be on the floppy", function()
  setup()
  K.write(first(), REC, noCards)
  local rec, disk = K.find(3), drives.drive_0
  drives.drive_0 = {}; T.eq(K.erase(rec), false) -- taken out
  drives.drive_0 = { id = 12, path = "kd/b" }; T.eq(K.erase(rec), false) -- swapped
  drives.drive_0 = disk
  local del = fs.delete
  fs.delete = function() error("read only") end
  local ok, erased = pcall(K.erase, rec)
  fs.delete = del
  T.eq({ ok, erased }, { true, false })
  T.eq(K.erase(rec), true)
end)

T.test("a failed write leaves no part of the key behind", function()
  setup()
  local toJSON = textutils.serializeJSON
  textutils.serializeJSON = function(t) return toJSON(t):sub(1, 30) end
  local ok, err = K.write(first(), REC, noCards)
  textutils.serializeJSON = toJSON
  T.eq(ok, false); T.contains(err, "match")
  T.eq(fs.list("/kd/a"), {})
end)

for k, v in pairs(real) do peripheral[k] = v end
