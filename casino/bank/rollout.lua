-- Updates from the bank: which build each channel points to, and an approved
-- rollout, one step at a time. Saved in rollout.dat, not the money records.
--
-- A rollout locks in one build and its hash when it's approved. Steps:
--   prepare  every online computer in it downloads and checks the build
--   bank     every online table and ATM pauses, then the bank restarts into it
--   first    the table you chose updates
--   check    you check that table, then choose Continue
--   rest     the others update, one at a time. Offline ones update when they
--            come back, or you can cancel instead of waiting.
--   done     all updated
-- It stops at the first failure (`stopped` says why) until you choose Retry.
local Store = require("casino.lib.store")
local Bundle = require("casino.lib.bundle")
local Updater = require("casino.lib.updater")

local Rollout = {}
Rollout.__index = Rollout

Rollout.CHANNELS = { "stable", "beta", "nightly" }
Rollout.URL = "https://raw.githubusercontent.com/CrispyBacon1999/cc-casino/channels/channels.json"
Rollout.CHECK = 600 -- seconds between checks
Rollout.GONE = 300 -- seconds an updating computer can be offline before the rollout stops
Rollout.PAUSE = 600 -- seconds to wait for tables and ATMs to pause
Rollout.TRIAL = 60 -- seconds the bank must run a new build before it's healthy
Rollout.SETTLE = 20 -- seconds after the bank starts before it decides who is offline

-- o: path, ledger, server
function Rollout.new(o)
  local self = setmetatable({ path = o.path, ledger = o.ledger, server = o.server, channels = {},
    startedAt = os.clock() }, Rollout)
  self.st = Store.load(o.path) or { channel = "stable", nodes = {} }
  self.updater = Updater.new({ trialTime = Rollout.TRIAL, drain = function() end,
    safe = function() return self:allPaused() end })
  self:tellBank()
  return self
end

function Rollout:save() Store.save(self.path, self.st) end

---------------------------------------------------------------- channels

local function validEntry(e)
  return type(e) == "table" and Bundle.int(e.build, 1) and Bundle.int(e.size, 1) and e.size <= 2000000
    and type(e.version) == "string" and #e.version <= 20 and type(e.sha256) == "string" and #e.sha256 == 64
    and e.sha256:find("^%x+$") ~= nil and Bundle.int(e.minBank or 0)
end

-- each package's data version, or nil if the list doesn't say
local function dataOf(e)
  if type(e.data) ~= "table" then return nil end
  local out = {}
  for name, d in pairs(e.data) do
    if type(name) ~= "string" or not Bundle.int(d, 1) then return nil end
    out[name] = d
  end
  return out
end

-- Ask GitHub which build each channel points to. If it fails, the last known
-- answer is kept. Returns true, or false and why.
function Rollout:check()
  self.checking = true
  local data, why = self.updater:download(Rollout.URL)
  self.checking = false
  self.checkedAt = os.clock()
  os.queueEvent("casino_checked")
  local ok, t = pcall(textutils.unserializeJSON, data or "")
  if not data or not ok or type(t) ~= "table" then
    self.checkErr = why or "The channel list is damaged"
    return false, self.checkErr
  end
  local found = {}
  for _, name in ipairs(Rollout.CHANNELS) do
    if validEntry(t[name]) then
      local e = t[name]
      found[name] = { build = e.build, version = e.version, size = e.size, sha256 = e.sha256:lower(), minBank = e.minBank or 0,
        data = dataOf(e) }
    end
  end
  self.channels, self.checkErr = found, nil
  return true
end

-- "bank", or a computer's ID
function Rollout:channelOf(id) return self.st.nodes[id] or self.st.channel end

-- id nil changes the main channel; channel nil makes a computer follow it.
function Rollout:setChannel(id, channel)
  if id then self.st.nodes[id] = channel else self.st.channel = channel end
  self:save()
end

---------------------------------------------------------------- computers

-- what a computer reported in its check-ins, or nil
function Rollout:info(id)
  if id == "bank" then return self.updater:report() end
  local s = self.server.seen[id]
  return s and s.update
end

function Rollout:online(id) return id == "bank" or self.server:online(id) end

-- every computer that can be updated, in ID order (never the bank)
function Rollout:nodes()
  local out = {}
  for id, n in pairs(self.ledger.s.nodes) do
    if not n.revoked then out[#out + 1] = id end
  end
  table.sort(out, function(a, b) return tonumber(a) < tonumber(b) end)
  return out
end

-- Why this computer can't be updated from here, or nil
function Rollout:needsVisit(id)
  local s = self.server.seen[id]
  if id == "bank" or not s then return nil end
  if not s.update then return "needs a visit: older than 0.9.0" end
  if s.update.startup < 2 then return "needs a visit: old startup file" end
end

local function inList(list, x)
  for _, v in ipairs(list) do if v == x then return true end end
  return false
end

function Rollout:updated(id)
  local u, r = self:info(id), self.st.rollout
  return u ~= nil and u.build == r.build and u.state ~= "trial"
end

-- the failure this computer reported for this build and attempt, or nil
function Rollout:failure(id)
  local u, r = self:info(id), self.st.rollout
  if u and u.state == "failed" and u.target == r.build and u.try == r.try then
    return u.err and u.err ~= "" and u.err or "it failed"
  end
end

---------------------------------------------------------------- starting and stopping

-- Why a rollout of this channel can't start, or nil. The second result is
-- what it would do.
function Rollout:plan(channel, first)
  local r = self.st.rollout
  if r and r.step ~= "done" then return "Cancel the current rollout first" end
  if self.updater.status == "trial" then return "The bank is still checking its new build" end
  local e = self.channels[channel]
  if not e then return "No build is known for " .. channel .. " yet. Check again" end
  local targets, tables = {}, {}
  local older, bank = false, false
  local function add(id)
    local u = self:info(id)
    if self:channelOf(id) ~= channel or u and u.build == e.build or self:needsVisit(id) then return false end
    older = older or u ~= nil and u.build > e.build
    return true
  end
  bank = add("bank")
  for _, id in ipairs(self:nodes()) do
    if add(id) then
      targets[#targets + 1] = id
      if self.ledger.s.nodes[id].role == "table" then tables[#tables + 1] = id end
    end
  end
  if not bank and #targets == 0 then return "Every computer on " .. channel .. " already has build " .. e.build end
  local bankBuild = bank and e.build or self.updater.build
  if e.minBank > bankBuild then
    return ("Build %d needs bank build %d or newer. Update the bank first"):format(e.build, e.minBank)
  end
  if first and not inList(targets, first) then return "Computer " .. first .. " isn't in this rollout" end
  local list = { table.unpack(targets) }
  if bank then list[#list + 1] = "bank" end
  return nil, { entry = e, targets = targets, tables = tables, bank = bank, older = older,
    undo = self:canUndo(e, list), first = first or self:pickFirst(targets) }
end

-- Could this build be undone on these computers? "yes", "no" or "unknown".
-- An update can only be undone if it doesn't change the saved data's version.
function Rollout:canUndo(e, ids)
  local answer = "yes"
  for _, id in ipairs(ids) do
    local u = self:info(id)
    if not u or not e.data or not u.data or #u.packages == 0 then
      answer = "unknown"
    else
      for _, name in ipairs(u.packages) do
        local was, will = u.data[name], e.data[name]
        if was and will and was ~= will then return "no" end
        if not was or not will then answer = "unknown" end
      end
    end
  end
  return answer
end

-- The best computer to update first: one that's online, and a table if there
-- is one. nil if they're all offline.
function Rollout:pickFirst(targets)
  local found
  for _, id in ipairs(targets) do
    local n = self.ledger.s.nodes[id]
    if n and not n.revoked and self:online(id) then
      if n.role == "table" then return id end
      found = found or id
    end
  end
  return found
end

-- Start an approved rollout. shown is the build and hash the admin approved;
-- it won't start if the channel has changed since.
function Rollout:start(channel, shown, first, allowOlder)
  local why, p = self:plan(channel, first)
  if why then return false, why end
  local e = p.entry
  if e.build ~= shown.build or e.sha256 ~= shown.sha256 then return false, "The channel has changed. Check it again" end
  if p.older and not allowOlder then return false, "This goes back to an older build" end
  self.st.tries = (self.st.tries or 0) + 1
  self.st.rollout = { build = e.build, version = e.version, size = e.size, sha256 = e.sha256, minBank = e.minBank,
    channel = channel, bank = p.bank, targets = p.targets, first = p.first,
    older = p.older and true or nil, step = "prepare", try = self.st.tries, skip = {} }
  self:changed()
  return true
end

function Rollout:changed()
  self.since, self.goneSince = os.clock(), nil
  self:save()
  self:tellBank()
end

function Rollout:pause(on)
  local r = self.st.rollout
  if r then
    r.paused = on and true or nil
    self:changed()
  end
end

-- Cancel what hasn't started replacing files. Computers already updated stay so.
function Rollout:cancel()
  self.st.rollout = nil
  self:changed()
end

-- Try the failed step again. Computers that failed download the build again.
function Rollout:retry()
  local r = self.st.rollout
  if not r or not r.stopped then return end
  self.st.tries = self.st.tries + 1
  r.try, r.stopped = self.st.tries, nil
  r.current = nil
  if r.step == "bank" then r.step = "prepare" end
  self:changed()
end

-- You've checked the first table, so update the rest.
function Rollout:continue()
  local r = self.st.rollout
  if r and r.step == "check" then
    r.step = "rest"
    self:changed()
  end
end

-- Restart the bank without waiting for this computer to pause.
function Rollout:skip(id)
  local r = self.st.rollout
  if r and r.step == "bank" then
    r.skip[id] = true
    self:changed()
  end
end

function Rollout:stop(why)
  self.st.rollout.stopped = why
  self:changed()
end

---------------------------------------------------------------- what each computer is told

local function active(r) return r ~= nil and not r.stopped and not r.paused end

-- may this computer restart into the build now?
function Rollout:mayApply(id)
  local r = self.st.rollout
  return active(r) and (r.step == "first" and id == r.first
    or (r.step == "rest" or r.step == "done") and id == r.current)
end

-- Extra fields for a computer's signed check-in reply. After an update, it's
-- still told about the build, so it knows it's on the right one.
function Rollout:replyFor(id)
  local r = self.st.rollout
  if not r then return nil, nil end
  local update
  if inList(r.targets, id) then
    update = { build = r.build, size = r.size, sha256 = r.sha256, try = r.try, older = r.older,
      apply = self:mayApply(id), bank = r.bank and r.build or self.updater.build }
  end
  -- the pause lasts until the bank's new build has passed its health check
  return update, active(r) and r.step == "bank" and r.bank or nil
end

-- The bank's own updater gets the same kind of instructions.
function Rollout:tellBank()
  local r = self.st.rollout
  local w = r and r.bank and { build = r.build, size = r.size, sha256 = r.sha256, try = r.try, older = r.older,
    apply = active(r) and r.step == "bank", bank = r.build } or nil
  -- the bank's own health check is how long it has run, not this
  local status = self.updater.status
  if status ~= "trial" then self.updater:reply({ update = w }) end
end

-- tables and ATMs that the bank is still waiting for
function Rollout:notPaused()
  local out, r = {}, self.st.rollout
  for _, id in ipairs(self:nodes()) do
    local u = self:info(id)
    -- ones too old to pause are told nothing, but their bets and payments
    -- are saved and wait for the bank, as they always have
    if self:online(id) and u and not (r and r.skip[id]) and not u.held then out[#out + 1] = id end
  end
  return out
end

function Rollout:allPaused()
  if os.clock() - self.startedAt < Rollout.SETTLE then return false, "waiting for computers to check in" end
  local waiting = self:notPaused()
  if #waiting > 0 then return false, "waiting for computer " .. table.concat(waiting, ", ") .. " to pause" end
  return true
end

---------------------------------------------------------------- steps

-- the computers in this rollout that aren't updated yet
function Rollout:left()
  local out = {}
  for _, id in ipairs(self.st.rollout.targets) do
    local n = self.ledger.s.nodes[id]
    if n and not n.revoked and not self:updated(id) then out[#out + 1] = id end
  end
  return out
end

-- Update one computer. Returns true once it's finished.
function Rollout:updateOne(id)
  if self:updated(id) then return true end
  local why = self:failure(id)
  if why then
    self:stop(("Computer %s: %s"):format(id, why))
  elseif self:online(id) then
    self.goneSince = nil
  else
    self.goneSince = self.goneSince or os.clock()
    if os.clock() - self.goneSince > Rollout.GONE then self:stop("Computer " .. id .. " went offline and didn't come back") end
  end
  return false
end

function Rollout:go(step)
  self.st.rollout.step = step
  self:changed()
end

-- Do whatever is due now. Nothing here waits.
function Rollout:step()
  local r = self.st.rollout
  if not active(r) or os.clock() - self.startedAt < Rollout.SETTLE then return end

  if r.step == "prepare" then
    local ready = true
    local function look(id)
      local why = self:failure(id)
      if why then
        self:stop((id == "bank" and "The bank: " or "Computer " .. id .. ": ") .. why)
        return false
      end
      local u = self:info(id)
      if self:online(id) and not self:updated(id)
        and not (u and u.state == "ready" and u.target == r.build and u.try == r.try) then
        ready = false
      end
      return true
    end
    if r.bank and not look("bank") then return end
    for _, id in ipairs(r.targets) do if not look(id) then return end end
    if ready then self:go(r.bank and self.updater.build ~= r.build and "bank" or "first") end

  elseif r.step == "bank" then
    if self.updater.build == r.build then
      -- it restarted into the new build: wait for its health check
      if self.updater.status ~= "trial" then self:go("first") end
    else
      local why = self:failure("bank")
      if why then return self:stop("The bank: " .. why) end
      self.since = self.since or os.clock()
      if os.clock() - self.since > Rollout.PAUSE then
        local _, waiting = self:allPaused()
        self:stop("The bank couldn't restart: " .. tostring(waiting))
      end
    end

  elseif r.step == "first" then
    if not r.first then
      if #r.targets == 0 then return self:go("done") end
      -- they were all offline: the first one back goes first, and you still check it
      r.first = self:pickFirst(r.targets)
      if r.first then self:changed() end
      return
    end
    if self:updateOne(r.first) then self:go("check") end

  elseif r.step == "rest" or r.step == "done" then
    if r.current then
      if not self:updateOne(r.current) then return end
      r.current = nil
      self:changed()
    end
    local left = self:left()
    for _, id in ipairs(left) do
      if self:online(id) then
        r.current = id
        return self:changed()
      end
    end
    -- what's left is offline, and updates when it comes back
    if #left == 0 and r.step ~= "done" then self:go("done") end
  end
end

-- tasks
function Rollout:run()
  while true do
    self:step()
    sleep(1)
  end
end

function Rollout:checks()
  while true do
    self:check()
    self:wantCheck(Rollout.CHECK)
  end
end

function Rollout:wantCheck(seconds)
  local timer = os.startTimer(seconds)
  while true do
    local ev, id = os.pullEvent()
    if ev == "casino_check" or ev == "timer" and id == timer then break end
  end
  os.cancelTimer(timer)
end

return Rollout
