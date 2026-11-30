-- Downloads an approved build while the casino runs, then restarts into it
-- when that's safe. Every computer runs one of these. The bank decides what to
-- install (casino/bank/rollout.lua) and tells the others in its signed
-- check-in replies. startup.lua replaces the files and undoes bad updates.
local Bundle = require("casino.lib.bundle")
local Sha = require("casino.lib.sha256")

local Updater = {}
Updater.__index = Updater

-- The only place builds come from. The bank sends a build number, never an address.
Updater.URL = "https://github.com/CrispyBacon1999/cc-casino/releases/download/build-%d/casino.bundle"
Updater.DRAIN = 600 -- seconds to wait for a safe moment before giving up
Updater.HOLD = 180 -- seconds a pause lasts without hearing from the bank
Updater.RETRIES = { 15, 60, 120 } -- seconds between download attempts

local MIN_STARTUP = 2

-- o.safe()   may this computer restart now? Returns true, or false and why not
-- o.drain(on) stop (or allow) new activity
-- o.trialTime for the bank, which has no one to hear from: seconds to run
--            before passing the health check
function Updater.new(o)
  local self = setmetatable({ safe = o.safe, drainTo = o.drain, trialTime = o.trialTime, draining = false,
    startedAt = os.clock(), status = "current", build = dofile("/casino/build.lua") }, Updater)
  self.Boot = assert(loadfile("/casino/startup.lua", "t", _ENV))("lib")
  self.record = self.Boot.record() or { packages = {} }
  local startup = self.Boot.readAll("/startup.lua") or ""
  self.startup = tonumber(startup:match("^local STARTUP = (%d+)")) or 1
  local s = self.Boot.load()
  self.saved = s -- the saved update, if there is one
  if s and s.phase == "trial" then self.status = "trial"
  elseif s and (s.phase == "failed" or s.phase == "undone") then
    self.status, self.err = "failed", s.why
    -- the reason can be a long crash report, so keep its first line
    if s.phase == "undone" then self.err = "it kept crashing: " .. tostring(s.why):match("^[^\n]*") end
  elseif s and s.phase == "staged" then
    self.status = "ready"
  end
  return self
end

-- what a computer tells the bank about itself
function Updater:report()
  local packages, data = {}, {}
  for name, p in pairs(self.record.packages) do
    packages[#packages + 1] = name
    data[name] = p.data or 1
  end
  table.sort(packages)
  local s = self.saved
  return { build = self.build, startup = self.startup, packages = packages, data = data, state = self.status,
    undone = self.status == "failed" and s ~= nil and s.phase == "undone" or nil,
    err = self.err and self.err:sub(1, 100) or nil, target = s and s.build or self.job and self.job.build,
    try = s and s.try or self.job and self.job.try, held = self:held() }
end

-- true once this computer is paused and could safely restart
function Updater:held() return self.holding ~= nil and self.draining and (self.safe()) == true end

local function validWant(w)
  return type(w) == "table" and Bundle.int(w.build, 1) and Bundle.int(w.size, 1) and w.size <= 2000000
    and type(w.sha256) == "string" and #w.sha256 == 64 and w.sha256:find("^%x+$") ~= nil
    and Bundle.int(w.try, 1) and Bundle.int(w.bank or 0)
end

-- A valid signed reply arrived. Anything missing or damaged means no update
-- and no pause.
function Updater:reply(r)
  local w = type(r) == "table" and validWant(r.update) and r.update or nil
  self.want = w and { build = w.build, size = w.size, sha256 = w.sha256:lower(), try = w.try, apply = w.apply == true,
    older = w.older == true, bank = w.bank or 0 } or nil
  self.holding = type(r) == "table" and r.hold == true and os.clock() or nil
  self.heard = true
  self:healthy()
  self:checkHold()
  os.queueEvent("casino_update")
end

-- The new build works, so it can't be undone any more.
function Updater:healthy()
  if self.status == "trial" then
    self.Boot.clear()
    self.saved, self.status, self.err = nil, "current", nil
  end
end

local function pause() sleep(0) end

-- the same build and attempt as one that's already saved or failed?
local function matches(a, w) return a ~= nil and a.build == w.build and a.sha256 == w.sha256 and a.try == w.try end

function Updater:fail(w, why)
  self.status, self.err = "failed", why
  self.failed = { build = w.build, sha256 = w.sha256, try = w.try }
end

-- Download a file without holding up other tasks. Returns its contents, or
-- nil and why not.
function Updater:download(url)
  if not http then return nil, "HTTP is off" end
  local ok, why = http.request({ url = url, binary = true, timeout = 30 })
  if ok == false then return nil, tostring(why) end
  local timer = os.startTimer(60)
  while true do
    local ev, a, b, c = os.pullEvent()
    if ev == "http_success" and a == url then
      os.cancelTimer(timer)
      local data = b.readAll() or ""
      b.close()
      return data
    elseif ev == "http_failure" and a == url then
      os.cancelTimer(timer)
      if c then c.close() end
      return nil, tostring(b)
    elseif ev == "timer" and a == timer then
      return nil, "Timed out"
    end
  end
end

-- Check a downloaded build, then save it for startup.lua.
function Updater:stage(w, data)
  if #data ~= w.size then return nil, ("Incomplete download: %d of %d bytes"):format(#data, w.size) end
  if Sha.sha256(data, pause) ~= w.sha256 then return nil, "The download doesn't match the approved build" end
  local h, pos = Bundle.parse(data)
  if not h then return nil, pos end
  if h.build ~= w.build then return nil, "That's the wrong build" end
  if (h.minBank or 0) > w.bank then return nil, ("It needs bank build %d or newer"):format(h.minBank) end
  local names = {}
  for name in pairs(self.record.packages) do names[#names + 1] = name end
  if #names == 0 then return nil, "These files were copied by hand, so use an installer" end
  table.sort(names)
  local plan, why = Bundle.plan(h, self.record, names, { older = w.older })
  if not plan then return nil, why end
  local bodies, bad = Bundle.split(h, data, pos, self.Boot.checksum, pause)
  if not bodies then return nil, bad end
  if not matches(self.want, w) then return nil, "cancelled" end
  plan.sha256, plan.try = w.sha256, w.try
  -- no pausing from here, so nothing sees half-saved files
  local ok, s, full = pcall(Bundle.stage, plan, bodies, self.Boot, "remote", "staged")
  if not ok then return nil, tostring(s) end
  return s, full
end

function Updater:prepare(w)
  self.status, self.err = "downloading", nil
  self.job = { build = w.build, try = w.try }
  local data, why
  for attempt = 1, #Updater.RETRIES + 1 do
    data, why = self:download(Updater.URL:format(w.build))
    if not matches(self.want, w) then break end
    if data then
      local s, bad = self:stage(w, data)
      data, why = nil, bad
      if s then
        self.saved, self.status, self.err, self.job = s, "ready", nil, nil
        return
      end
      -- a bad download may be fine next time, but these can't be
      if not (why:find("^Incomplete") or why:find("doesn't match")) then break end
    end
    if attempt <= #Updater.RETRIES then
      self.err = why
      self:wait(Updater.RETRIES[attempt], function() return not matches(self.want, w) end)
    end
    if not matches(self.want, w) then break end
  end
  self.job = nil
  if matches(self.want, w) then self:fail(w, why) else self.status, self.err = "current", nil end
end

-- Pause or carry on, as the bank asked. A pause ends by itself if the bank
-- goes quiet. While waiting to restart, the updater stays paused anyway.
function Updater:checkHold()
  if self.holding and os.clock() - self.holding > Updater.HOLD then self.holding = nil end
  if self.status ~= "waiting" and self.status ~= "restarting" then self:drain(self.holding ~= nil) end
end

-- Wait for some seconds, or until done() is true.
function Updater:wait(seconds, done)
  local deadline = os.clock() + seconds
  while os.clock() < deadline and not done() do
    self:checkHold()
    local timer = os.startTimer(math.max(0.05, math.min(1, deadline - os.clock())))
    local ev, id
    repeat ev, id = os.pullEvent() until ev == "casino_update" or ev == "timer" and id == timer
    os.cancelTimer(timer)
  end
end

function Updater:drain(on)
  if on ~= self.draining then
    self.draining = on
    self.drainTo(on)
  end
end

-- Wait for a safe moment, then restart into the saved build. Returns only if
-- that didn't happen.
function Updater:apply(w)
  self.status, self.err = "waiting", nil
  self:drain(true)
  local deadline, why = os.clock() + Updater.DRAIN, nil
  while true do
    if not (matches(self.want, w) and self.want.apply) then
      self.status = "ready"
      return
    end
    local ok
    ok, why = self.safe()
    if ok then
      -- no pausing between the check and the restart
      self.status = "restarting"
      self.saved.phase = "ready"
      self.Boot.save(self.saved)
      os.reboot()
      while true do os.pullEvent("never") end
    end
    self.err = why
    if os.clock() >= deadline then
      return self:fail(w, "It couldn't find a safe moment: " .. tostring(why))
    end
    self:wait(0.5, function() return false end)
  end
end

-- One check. Returns after at most one step, so run() can keep checking.
function Updater:step()
  local w = self.want
  if self.status == "trial" then
    if self.trialTime and os.clock() - self.startedAt >= self.trialTime then self:healthy() end
  elseif not self.heard then
    -- After a restart, keep everything until the bank says what it wants.
  elseif not w or w.build == self.build then
    -- cancelled, or already on it
    if self.saved and self.saved.phase == "staged" then
      self.Boot.clear()
      self.saved = nil
    end
    if self.status ~= "failed" or w then self.status, self.err = "current", nil end
  elseif matches(self.saved, w) and self.saved.phase == "staged" and not matches(self.failed, w) then
    if w.apply then self:apply(w) end
  elseif matches(self.failed, w) or matches(self.saved, w) then
    self.status = "failed" -- it waits for an admin to choose Retry
  elseif self.startup < MIN_STARTUP then
    self:fail(w, "Its /startup.lua is too old for remote updates: run the installer there")
  else
    self:prepare(w)
  end
  self:checkHold()
end

-- task
function Updater:run()
  while true do
    self:step()
    self:wait(1, function() return false end)
  end
end

return Updater
