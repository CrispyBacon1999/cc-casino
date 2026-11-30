-- Key disks: a floppy that carries one computer's key from the bank to its
-- setup, so nobody has to type it. The file is only ever read as JSON, never
-- run, and setup erases it once the key works. Install disks and player cards
-- never hold keys.
local K = {}

K.FILE = "casino_key.json"
K.LABEL = "Casino Key"

-- the floppy in a drive: { drive, id, label, path }, or nil
local function floppy(drive)
  local ok, d = pcall(function()
    if not peripheral.hasType(drive, "drive") then return nil end
    return { drive = drive, id = peripheral.call(drive, "getDiskID"),
      label = peripheral.call(drive, "getDiskLabel"), path = peripheral.call(drive, "getMountPath") }
  end)
  -- only real floppies have an ID; pocket computers and music discs don't
  if ok and d and type(d.id) == "number" and type(d.path) == "string" then return d end
end

local function file(d) return fs.combine(d.path, K.FILE) end

local function int(n) return type(n) == "number" and n % 1 == 0 and n >= 0 and n < 2 ^ 31 end

-- the key on a floppy: { bank, node, key }, or nil if there's no valid one
local function load(d)
  local ok, r = pcall(function()
    local path = file(d)
    if not fs.exists(path) or fs.isDir(path) or fs.getSize(path) > 500 then return nil end
    local f = fs.open(path, "r")
    local s = f.readAll()
    f.close()
    return textutils.unserializeJSON(s)
  end)
  if ok and type(r) == "table" and int(r.bank) and int(r.node)
    and type(r.key) == "string" and #r.key == 24 and not r.key:find("[^A-Z0-9]") then
    return { bank = r.bank, node = r.node, key = r.key }
  end
end

-- every floppy in a drive, in order of drive name
function K.floppies()
  local out = {}
  for _, name in ipairs(peripheral.getNames()) do out[#out + 1] = floppy(name) end
  table.sort(out, function(a, b) return a.drive < b.drive end)
  return out
end

-- Why a key can't go on this floppy, or nil if it can. With no reason, also
-- returns the key that's already on it, if any. isCard(diskID) says whether
-- it's a player card.
function K.problem(d, isCard)
  if isCard(d.id) then return "it's a player card" end
  if type(d.label) == "string" and d.label ~= "" and d.label:sub(1, #K.LABEL) ~= K.LABEL then
    return "it's labelled " .. d.label:gsub("[^%g ]", "?")
  end
  local ok, list = pcall(fs.list, d.path)
  if not ok then return "it can't be read" end
  for _, name in ipairs(list) do
    if name ~= K.FILE or fs.isDir(file(d)) then return "it isn't empty" end
  end
  if fs.isReadOnly(d.path) then return "it can't be written to" end
  return nil, load(d)
end

-- Put a key on a floppy, then read it back. Returns true, or false and why.
function K.write(d, rec, isCard)
  local now = floppy(d.drive)
  if not now or now.id ~= d.id then return false, "the floppy was taken out" end
  local why = K.problem(now, isCard)
  if why then return false, why end
  local ok, err = pcall(function()
    local f = assert(fs.open(file(now), "w"))
    f.write(textutils.serializeJSON({ bank = rec.bank, node = rec.node, key = rec.key }))
    f.close()
  end)
  local back = ok and load(now)
  if not back or back.key ~= rec.key or back.node ~= rec.node or back.bank ~= rec.bank then
    pcall(fs.delete, file(now)) -- never leave part of a key behind
    return false, ok and "the copy didn't match" or tostring(err)
  end
  pcall(peripheral.call, now.drive, "setDiskLabel", K.LABEL .. " for computer " .. rec.node)
  return true
end

-- Look for computer `me`'s key. Returns { bank, node, key, disk }, or nil and,
-- if there's a key file that can't be used, the reason.
function K.find(me)
  local why
  for _, d in ipairs(K.floppies()) do
    local rec = load(d)
    if rec and rec.node == me then
      rec.disk = d
      return rec
    elseif rec then
      why = ("The key in %s is for computer %d. This is computer %d."):format(d.drive, rec.node, me)
    elseif fs.exists(file(d)) then
      why = "The key file in " .. d.drive .. " is damaged. Write it again at the bank."
    end
  end
  return nil, why
end

-- Erase a key that find() returned, so the floppy can be used again. Returns
-- false if it might still be there: the floppy was taken out, swapped, or
-- can't be changed.
function K.erase(rec)
  local d = floppy(rec.disk.drive)
  if not d or d.id ~= rec.disk.id then return false end
  local now = load(d)
  if not now or now.key ~= rec.key then return false end
  pcall(fs.delete, file(d))
  local after = floppy(d.drive)
  if not after or after.id ~= d.id or fs.exists(file(d)) then return false end
  if type(d.label) == "string" and d.label:sub(1, #K.LABEL) == K.LABEL then
    pcall(peripheral.call, d.drive, "setDiskLabel", nil)
  end
  return true
end

return K
