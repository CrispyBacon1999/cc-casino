local STARTUP = 2 -- increase this whenever this file changes: the bank shows which computers have an old one
-- Starts the casino when this computer turns on. If an update is ready or was
-- interrupted, this finishes it first. If the new build keeps crashing, it
-- puts the old one back. It's copied to /startup.lua, loads nothing from
-- /casino, and is never changed by remote updates. Installers use the same
-- code: loadfile("/startup.lua")("lib").
--
-- Phases in /casino_update/state.dat:
--   staged    the new files are saved and checked; nothing happens on restart
--   ready     replace the files on the next start
--   swapping  replacing files (the backup is complete)
--   trial     the new build is running, but hasn't passed its health check
--   undoing   putting the old files back
--   done      finished (the update's files are about to be deleted)
--   failed    stopped before any program file changed
--   undone    the old build is back
--   stuck     needs an admin
-- Every step can be repeated, so stopping at any point is safe.

local DIR = "/casino_update"
local STATE, NEW, OLD = DIR .. "/state.dat", DIR .. "/new/", DIR .. "/old/"
local RECORD, MARKER = "/casino_data/installed.dat", "/casino_data/installing.dat"
local MAX_FAILS = 3

local Boot = { VERSION = STARTUP, DIR = DIR, NEW = NEW, OLD = OLD, STATE = STATE }

-- the same checksum as casino/lib/store.lua
local function checksum(s)
  local a, b = 1, 0
  for i = 1, #s, 64 do
    local t = { s:byte(i, i + 63) }
    for j = 1, #t do a = a + t[j]; b = b + a end
    a, b = a % 65521, b % 65521
  end
  return ("%04x%04x"):format(b, a)
end
Boot.checksum = checksum

local function readAll(path)
  local f = not fs.isDir(path) and fs.open(path, "rb")
  if not f then return nil end
  local s = f.readAll() or ""
  f.close()
  return s
end
Boot.readAll = readAll

local function writeAll(path, s)
  local f = fs.open(path, "wb")
  if not f then error("Can't write " .. path, 0) end
  local ok, err = pcall(f.write, s)
  local closed, cerr = pcall(f.close)
  if not ok or not closed then error(("Can't write %s: %s"):format(path, tostring(err or cerr)), 0) end
  if readAll(path) ~= s then error("Copy check failed: " .. path, 0) end
end
Boot.writeAll = writeAll

-- Replace a file. The old one stays until the new one is complete.
local function replace(path, s)
  writeAll(path .. ".new", s)
  if fs.exists(path) then fs.delete(path) end
  fs.move(path .. ".new", path)
end
Boot.replace = replace

-- The state file uses the same format as Store.save.
function Boot.save(s)
  local body = textutils.serialize(s, { compact = true, allow_repetitions = true })
  replace(STATE, ("CAS1 %d %s\n"):format(#body, checksum(body)) .. body)
end

local function decode(s)
  local len, sum, pos = s:match("^CAS1 (%d+) (%x+)\n()")
  local body = len and s:sub(pos)
  if not len or #body ~= tonumber(len) or checksum(body) ~= sum then return nil end
  return textutils.unserialize(body)
end

-- the saved state, or nil if there's no update
function Boot.load()
  local new = STATE .. ".new"
  if fs.exists(STATE) then
    local s = decode(readAll(STATE))
    if not s then error("The update's saved state is damaged: " .. STATE, 0) end
    return s
  elseif fs.exists(new) then
    local s = decode(readAll(new))
    if s then fs.move(new, STATE) else fs.delete(new) end
    return s
  end
end

-- the install record, or nil. A damaged one is an error.
function Boot.record()
  local path = fs.exists(RECORD) and RECORD or fs.exists(RECORD .. ".new") and RECORD .. ".new"
  if not path then return nil end
  local t = textutils.unserialize(readAll(path))
  if type(t) ~= "table" or type(t.packages) ~= "table" then
    if path ~= RECORD then return nil end -- its first save never finished
    error("Can't read the install record: " .. RECORD, 0)
  end
  return t
end

-- Let the computer breathe, so a slow server never stops this for running too
-- long. Every other event is ignored, including Ctrl+T.
local function pause()
  os.queueEvent("casino_pause")
  repeat until os.pullEventRaw() == "casino_pause"
end

local function same(path, f)
  if not fs.exists(path) or fs.getSize(path) ~= f.size then return false end
  pause()
  local s = readAll(path)
  return s ~= nil and #s == f.size and checksum(s) == f.sum
end

local function set(s, phase, why)
  s.phase, s.why = phase, why
  Boot.save(s)
end

-- every program file listed in an install record
local function filesOf(record)
  local out, seen = {}, {}
  for _, p in pairs(record and record.packages or {}) do
    for _, path in ipairs(p.files) do
      if not seen[path] then
        seen[path] = true
        out[#out + 1] = path
      end
    end
  end
  table.sort(out)
  return out
end
Boot.filesOf = filesOf

---------------------------------------------------------------- steps

-- ready -> swapping: check the new files and back up the current ones
local function backup(s)
  local ok, err = pcall(function()
    for _, f in ipairs(s.files) do
      if not same(NEW .. f.path, f) then error("A downloaded file is damaged or missing: " .. f.path, 0) end
    end
    if fs.exists(OLD) then fs.delete(OLD) end
    s.oldRecord, s.oldFiles = Boot.record(), {}
    for _, path in ipairs(filesOf(s.oldRecord)) do
      local body = readAll("/" .. path)
      if body then
        pause()
        writeAll(OLD .. path, body)
        s.oldFiles[#s.oldFiles + 1] = { path = path, size = #body, sum = checksum(body) }
      end
    end
  end)
  -- nothing has been replaced yet, so the current build carries on
  if ok then set(s, "swapping") else set(s, "failed", tostring(err)) end
end

-- the first file that's damaged or missing both in place and in a folder
local function missing(files, from)
  for _, f in ipairs(files) do
    if not same("/" .. f.path, f) and not same(from .. f.path, f) then return f.path end
  end
end

-- Put each file in place from a folder. If one is damaged or missing, this
-- returns it without changing anything, so it never leaves a new mix.
local function place(files, from)
  local bad = missing(files, from)
  if bad then return bad end
  for _, f in ipairs(files) do
    local to = "/" .. f.path
    if not same(to, f) then
      if fs.exists(to) then fs.delete(to) end
      fs.move(from .. f.path, to)
    end
  end
end

local function remove(paths)
  for _, path in ipairs(paths) do
    if fs.exists("/" .. path) then fs.delete("/" .. path) end
  end
end

-- While the marker exists, no version of main.lua starts. So a mix of old
-- and new files never runs, even if someone starts main.lua by hand.
local function mark(s)
  if not fs.exists(MARKER) then
    replace(MARKER, textutils.serialize({ package = "update", version = s.version }))
  end
end

local function swap(s)
  mark(s)
  local bad = place(s.files, NEW)
  if bad then
    if s.canUndo then return set(s, "undoing", "A new file was damaged: " .. bad) end
    return set(s, "stuck", "A new file was damaged: " .. bad)
  end
  remove(s.remove)
  replace(RECORD, textutils.serialize(s.record))
  s.fails = 0
  set(s, s.mode == "install" and "done" or "trial")
end

local function undo(s)
  mark(s)
  local bad = place(s.oldFiles, OLD)
  if bad then return set(s, "stuck", "A backup file is damaged: " .. bad) end
  local keep, extra = {}, {}
  for _, f in ipairs(s.oldFiles) do keep[f.path] = true end
  for _, f in ipairs(s.files) do
    if not keep[f.path] then extra[#extra + 1] = f.path end
  end
  remove(extra)
  replace(RECORD, textutils.serialize(s.oldRecord))
  set(s, "undone", s.why)
end

-- Delete an update that's over. It's marked as done first, because its backup
-- can't be used once any of it is deleted. The state goes last, so this can be
-- repeated.
function Boot.clear(keepState)
  if not keepState then
    local s = Boot.load()
    if s and s.phase ~= "done" then set(s, "done") end
  end
  for _, d in ipairs({ NEW, OLD }) do
    if fs.exists(d) then fs.delete(d) end
  end
  if keepState then return end
  for _, path in ipairs({ STATE .. ".new", STATE }) do
    if fs.exists(path) then fs.delete(path) end
  end
end

local RUNS = { staged = true, trial = true, done = true, failed = true, undone = true }

-- Do everything that's due. Returns the state, or nil if there's no update.
function Boot.finish()
  local s = Boot.load()
  if not s then return nil end
  if s.phase == "trial" and (s.fails or 0) >= MAX_FAILS then
    if s.canUndo then
      set(s, "undoing", s.why)
    else
      set(s, "stuck", ("Build %d keeps crashing, and it can't be undone: it may have changed the saved data. %s")
        :format(s.build, s.why or ""))
    end
  end
  if s.phase == "ready" then backup(s) end
  if s.phase == "swapping" then swap(s) end
  if s.phase == "undoing" then undo(s) end
  -- The marker is always ours here, because a state exists. Delete it only
  -- once all the files match. (staged and failed never made one.)
  if s.phase == "trial" or s.phase == "done" or s.phase == "undone" then
    for _, path in ipairs({ MARKER .. ".new", MARKER }) do
      if fs.exists(path) then fs.delete(path) end
    end
  end
  if s.phase == "done" then
    Boot.clear()
    return nil
  elseif s.phase == "undone" or s.phase == "failed" then
    Boot.clear(true)
  end
  return s
end

-- Count a crash, but only while a new build is on trial.
function Boot.crashed(why)
  local s = Boot.load()
  if s and s.phase == "trial" then
    s.fails = (s.fails or 0) + 1
    s.why = tostring(why):sub(1, 200)
    Boot.save(s)
    return true
  end
  return false
end

-- true if main.lua may run in this phase
function Boot.canRun(s) return s == nil or RUNS[s.phase] == true end

if ... == "lib" then return Boot end

---------------------------------------------------------------- starting up

local function stop(msg)
  printError(msg)
  print("The casino didn't start. This needs an admin.")
end

local ok, s = pcall(Boot.finish)
if not ok then return stop("The update couldn't finish: " .. tostring(s)) end
if not Boot.canRun(s) then return stop(s.why or "The update couldn't finish.") end
if s and s.phase == "undone" then printError("Build " .. s.build .. " kept crashing, so the old build is back.") end

-- main.lua records its own crashes. This catches the rest, such as main.lua
-- not loading at all.
if not shell.run("/casino/main.lua") then
  local counted, trial = pcall(Boot.crashed, "main.lua couldn't run")
  if counted and trial then
    print("\nRestarting in 10 seconds.")
    sleep(10)
    os.reboot()
  end
end
