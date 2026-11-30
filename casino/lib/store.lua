-- Crash-safe files: atomic whole-file saves, and an append-only log.
-- Neither ever yields, so a save can't interleave with another task's save.
local Store = {}

Store.MIN_FREE = 20000 -- bytes kept free; below this new operations are refused

function Store.checksum(s)
  local a, b = 1, 0
  for i = 1, #s, 64 do
    local t = { s:byte(i, i + 63) }
    for j = 1, #t do a = a + t[j]; b = b + a end
    a, b = a % 65521, b % 65521
  end
  return ("%04x%04x"):format(b, a)
end

local function readAll(path)
  local f, err = fs.open(path, "rb")
  if not f then error("can't read " .. path .. ": " .. tostring(err), 0) end
  local s = f.readAll() or ""
  f.close()
  return s
end
Store.readAll = readAll

local function writeAll(path, s)
  local f, err = fs.open(path, "wb")
  if not f then error("can't write " .. path .. ": " .. tostring(err), 0) end
  local ok, werr = pcall(f.write, s)
  local cok, cerr = pcall(f.close)
  if not ok or not cok then error("can't write " .. path .. ": " .. tostring(werr or cerr), 0) end
  if fs.getSize(path) < #s then error("short write to " .. path, 0) end
end
Store.writeAll = writeAll

function Store.hasSpace(path)
  local free = fs.getFreeSpace(fs.getDir(path))
  return free == "unlimited" or free > Store.MIN_FREE
end

local function decode(s)
  local len, sum, pos = s:match("^CAS1 (%d+) (%x+)\n()")
  if not len then return nil end
  local body = s:sub(pos)
  if #body ~= tonumber(len) or Store.checksum(body) ~= sum then return nil end
  return textutils.unserialize(body)
end

-- Replace path with table t. The old file stays until the new one is complete.
function Store.save(path, t)
  local body = textutils.serialize(t, { compact = true, allow_repetitions = true })
  local new = path .. ".new"
  writeAll(new, ("CAS1 %d %s\n"):format(#body, Store.checksum(body)) .. body)
  if fs.exists(path) then fs.delete(path) end
  fs.move(new, path)
end

-- Load a saved table; nil if it was never saved. Damage is an error, never a
-- guess. A leftover .new only counts when the real file is gone, which means
-- the crash came between the delete and the move.
function Store.load(path)
  local new = path .. ".new"
  if fs.exists(path) then
    local t = decode(readAll(path))
    if t == nil then error("HALT: " .. path .. " is damaged; restore it from a backup", 0) end
    if fs.exists(new) then fs.delete(new) end
    return t
  end
  if fs.exists(new) then
    local t = decode(readAll(new))
    if t == nil then fs.delete(new) return nil end -- first save never finished
    fs.move(new, path)
    return t
  end
end

---------------------------------------------------------------- log

local Log = {}
Log.__index = Log

local function encodeLine(n, entry)
  local body = n .. " " .. textutils.serializeJSON(entry)
  return Store.checksum(body) .. " " .. body .. "\n"
end

local function decodeLine(line)
  local sum, body = line:match("^(%x+) (.*)$")
  if not sum or Store.checksum(body) ~= sum then return nil end
  local n, json = body:match("^(%d+) (.*)$")
  local e = n and textutils.unserializeJSON(json)
  if type(e) ~= "table" then return nil end
  return tonumber(n), e
end

-- Open a log and pass each entry numbered above `after` to fn(n, entry).
-- Only an unfinished last line is dropped; any other damage or gap is an error.
function Store.openLog(path, after, fn)
  local self = setmetatable({ path = path, n = after }, Log)
  if fs.exists(path) then
    local s = readAll(path)
    local pos, prev, good = 1, nil, 0
    while pos <= #s do
      local nl = s:find("\n", pos, true)
      if not nl then break end -- no newline: the write never finished
      local n, e = decodeLine(s:sub(pos, nl - 1))
      if not n then error(("HALT: %s is damaged at byte %d"):format(path, pos), 0) end
      if prev and n ~= prev + 1 or not prev and n > after + 1 then
        error(("HALT: %s has a gap before entry %d"):format(path, n), 0)
      end
      prev = n
      if n > after then fn(n, e); self.n = n end
      good, pos = nl, nl + 1
    end
    if good < #s then
      -- drop the torn tail through a complete replacement copy
      local tmp = path .. ".new"
      writeAll(tmp, s:sub(1, good))
      fs.delete(path)
      fs.move(tmp, path)
    end
  elseif fs.exists(path .. ".new") then
    fs.move(path .. ".new", path) -- crashed between the delete and move above
    return Store.openLog(path, after, fn)
  end
  self:open()
  return self
end

function Log:open()
  local f, err = fs.open(self.path, "ab")
  if not f then error("HALT: can't open " .. self.path .. ": " .. tostring(err), 0) end
  self.f = f
end

-- Append and flush one entry. After a failed write the end of the file is
-- unknown, so the log stops; the next start cleans it up.
function Log:append(entry)
  if self.failed then error("HALT: log write failed earlier", 0) end
  local ok, err = pcall(function()
    self.f.write(encodeLine(self.n + 1, entry))
    self.f.flush()
  end)
  if not ok then
    self.failed = true
    error("HALT: log write failed: " .. tostring(err), 0)
  end
  self.n = self.n + 1
  return self.n
end

-- Empty the log once a snapshot covers every entry in it.
function Log:reset()
  self.f.close()
  writeAll(self.path, "")
  self:open()
end

function Log:close() self.f.close() end

return Store
