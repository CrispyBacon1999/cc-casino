-- Checks a set of program files, works out how to update this computer with
-- it, and saves it for startup.lua. Floppy, web and remote installs use this.
--
-- A set is a header and the files' contents. The header has: build, version,
-- minBank, files = { { path, size, sum } } and packages = { name = { role,
-- title, data, reads, files } }. See scripts/release.py and mkdisk.lua.
-- This loads nothing else, because the installers run it from their own copy.
local Bundle = {}

local function int(n, min) return type(n) == "number" and n % 1 == 0 and n >= (min or 0) and n < 2 ^ 31 end
Bundle.int = int

-- Only casino program files: never config.lua, saved data or /startup.lua.
function Bundle.safePath(path)
  return type(path) == "string" and #path <= 80 and path:find("^casino/[%w_/%.]+%.lua$") ~= nil
    and not path:find("..", 1, true) and not path:find("//", 1, true) and not path:find("/.", 1, true)
    and path:lower() ~= "casino/config.lua"
end

-- nil if the header is good, or what's wrong with it
function Bundle.problem(h)
  if type(h) ~= "table" or not int(h.build) or type(h.version) ~= "string" or not h.version:find("^%d[%w%.%-]*$")
    or #h.version > 20 or type(h.files) ~= "table" or type(h.packages) ~= "table" or not int(h.minBank or 0) then
    return "The file list is damaged."
  end
  local have = {}
  for _, f in ipairs(h.files) do
    if type(f) ~= "table" or not Bundle.safePath(f.path) then
      return "Bad file name: " .. tostring(type(f) == "table" and f.path)
    end
    if have[f.path:lower()] or not int(f.size) or type(f.sum) ~= "string" then return "The file list is damaged." end
    have[f.path:lower()] = true
  end
  for name, p in pairs(h.packages) do
    if type(name) ~= "string" or type(p) ~= "table" or type(p.role) ~= "string" or type(p.title) ~= "string"
      or not int(p.data, 1) or not int(p.reads, 1) or p.reads > p.data or type(p.files) ~= "table" or #p.files == 0 then
      return "The package list is damaged."
    end
    for _, path in ipairs(p.files) do
      if type(path) ~= "string" or not have[path:lower()] then return "A package needs a missing file: " .. tostring(path) end
    end
  end
  if not next(h.packages) then return "The package list is damaged." end
end

-- Read casino.bundle. Returns the header, and where the files start, or nil
-- and what's wrong. The caller has already checked the whole bundle's SHA-256.
function Bundle.parse(data)
  local n, pos = data:match("^CASINO1 (%d+)\n()")
  n = tonumber(n)
  if not n or n > 100000 or pos + n - 1 > #data then return nil, "The download is damaged." end
  local ok, h = pcall(textutils.unserializeJSON, data:sub(pos, pos + n - 1))
  local why = not ok and "The file list is damaged." or Bundle.problem(h)
  if why then return nil, why end
  return h, pos + n
end

-- Split the contents into files and check each one. Returns path -> contents,
-- or nil and what's wrong. pause() is called between files.
function Bundle.split(h, data, pos, checksum, pause)
  local out = {}
  for _, f in ipairs(h.files) do
    local s = data:sub(pos, pos + f.size - 1)
    pos = pos + f.size
    if #s ~= f.size or checksum(s) ~= f.sum then return nil, "Damaged or missing: " .. f.path end
    if not load(s, "@" .. f.path, "t", {}) then return nil, "This file doesn't compile: " .. f.path end
    out[f.path] = s
    if pause then pause() end
  end
  if pos ~= #data + 1 then return nil, "The files don't match their list." end
  return out
end

local function newerVersion(a, b) -- is version a newer than b?
  local x, y = {}, {}
  for n in a:gmatch("%d+") do x[#x + 1] = tonumber(n) end
  for n in b:gmatch("%d+") do y[#y + 1] = tonumber(n) end
  for i = 1, math.max(#x, #y) do
    if (x[i] or 0) ~= (y[i] or 0) then return (x[i] or 0) > (y[i] or 0) end
  end
  return false
end

-- Is a newer than b? Builds from before 0.9.0 have no number, and ones made by
-- hand are all 0, so those are compared by version.
function Bundle.newer(a, b)
  if a.build and b.build and a.build ~= b.build then return a.build > b.build end
  return newerVersion(a.version, b.version)
end

-- Work out how to update a computer.
--   record  its install record (nil if it's empty)
--   names   the packages to install
--   o.older also allow an older build, if the saved data hasn't changed
-- Packages that aren't in names stay as they are. Returns a plan:
--   { build, version, files, remove, record, canUndo }, or nil and why not.
function Bundle.plan(h, record, names, o)
  record = record or { packages = {} }
  local role = record.role
  for _, name in ipairs(names) do
    local p = h.packages[name]
    if not p then return nil, "This build doesn't include the " .. name .. " package." end
    if role and role ~= p.role then
      return nil, ("This computer is set up as: %s. Use a different computer for: %s."):format(role, p.role)
    end
    role = p.role
  end

  local older = record.version and Bundle.newer(record, h)
  if older and not (o and o.older) then
    return nil, ("%s is already installed, and it's newer."):format(
      record.build and "Build " .. record.build or "Version " .. record.version)
  end
  local canUndo = next(record.packages) ~= nil
  for _, name in ipairs(names) do
    local p, was = h.packages[name], record.packages[name]
    if was then
      local data = was.data or 1 -- 0.8.0 and older didn't record it
      if p.data ~= data then
        canUndo = false
        if older or p.data < data then
          return nil, "The saved data has changed since that build, so this computer can't go back to it."
        end
        if p.reads > data then return nil, "This build can't read this computer's saved data. Install an earlier build first." end
      end
    end
  end

  local new = { role = role, version = h.version, build = h.build, packages = {} }
  for name, p in pairs(record.packages) do new.packages[name] = p end
  local want = {}
  for _, name in ipairs(names) do
    local p, paths = h.packages[name], {}
    for i, path in ipairs(p.files) do
      paths[i] = path
      want[path] = true
    end
    new.packages[name] = { version = h.version, build = h.build, data = p.data, reads = p.reads, files = paths }
  end
  local files = {}
  for _, f in ipairs(h.files) do
    if want[f.path] then files[#files + 1] = { path = f.path, size = f.size, sum = f.sum } end
  end

  -- program files that no package uses any more
  local used, gone, remove = {}, {}, {}
  for _, p in pairs(new.packages) do
    for _, path in ipairs(p.files) do used[path] = true end
  end
  for _, p in pairs(record.packages) do
    for _, path in ipairs(p.files) do
      if not used[path] and not gone[path] and Bundle.safePath(path) then
        gone[path] = true
        remove[#remove + 1] = path
      end
    end
  end
  table.sort(remove)
  return { build = h.build, version = h.version, files = files, remove = remove, record = new, canUndo = canUndo }
end

-- packages whose version or build doesn't match the rest of the computer
function Bundle.behind(record)
  local out = {}
  for name, p in pairs(record.packages) do
    if p.version ~= record.version or p.build ~= record.build then out[#out + 1] = name end
  end
  table.sort(out)
  return out
end

-- Free space needed: the new files, a backup of the current ones, and spare.
function Bundle.space(plan, Boot)
  local need = 20000
  local function add(size) need = need + math.max(size, 500) + 500 end
  for _, f in ipairs(plan.files) do add(f.size) end
  for _, path in ipairs(Boot.filesOf(Boot.record())) do
    if fs.exists("/" .. path) then add(fs.getSize("/" .. path)) end
  end
  return need
end

-- Save the new files and the plan. Nothing the casino runs is touched.
-- mode "install": nothing to try out or undo, because someone is there.
-- mode "remote": the new build is on trial until it passes its health check.
function Bundle.stage(plan, bodies, Boot, mode, phase, pause)
  Boot.clear() -- the state goes before any of the new files change
  local free, need = fs.getFreeSpace("/"), Bundle.space(plan, Boot)
  if type(free) == "number" and free < need then
    return nil, ("Not enough space: needs %d bytes, %d free."):format(need, free)
  end
  for _, f in ipairs(plan.files) do
    Boot.writeAll(Boot.NEW .. f.path, bodies[f.path])
    if pause then pause() end
  end
  local s = { mode = mode, phase = phase, fails = 0 }
  for k, v in pairs(plan) do s[k] = v end
  Boot.save(s)
  return s
end

return Bundle
