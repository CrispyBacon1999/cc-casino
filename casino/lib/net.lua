-- Signed requests and replies between the bank and its enrolled computers.
-- Each computer has its own key. The body is JSON (never run as Lua), and its
-- hash is signed with every other field, so nothing can be changed unnoticed.
local Sha = require("casino.lib.sha256")
local Store = require("casino.lib.store")

local Net = {}

Net.PROTOCOL = "casino1"
Net.MAX_AGE = 10 -- seconds

local function signedPart(m)
  return { v = m.v, kind = m.kind, from = m.from, to = m.to, req = m.req,
    seq = m.seq, t = m.t, bh = Sha.sha256(m.body), mac = m.mac }
end

function Net.seal(key, m)
  m.v = 1
  m.seq = m.seq or 0
  if type(m.body) ~= "string" then m.body = textutils.serializeJSON(m.body) end
  local s = Sha.sign(key, signedPart(m))
  m.t, m.mac = s.t, s.mac
  return m
end

local function int(n) return type(n) == "number" and n % 1 == 0 and n >= 0 and n < 2 ^ 53 end

-- cheap shape check before any hashing
function Net.wellFormed(m, kind, to)
  return type(m) == "table" and m.v == 1 and m.kind == kind and m.to == to
    and int(m.from) and int(m.seq) and int(m.t)
    and type(m.req) == "string" and #m.req <= 64 and m.req:find("^%w+$") ~= nil
    and type(m.mac) == "string" and type(m.body) == "string" and #m.body <= 8192
end

-- decoded body of a valid message, or nil
function Net.unseal(key, m, kind, to, now)
  if not Net.wellFormed(m, kind, to) then return nil end
  if not Sha.verify(key, signedPart(m), Net.MAX_AGE, now) then return nil end
  local body = textutils.unserializeJSON(m.body)
  return type(body) == "table" and body or nil
end

function Net.openModem()
  local found
  peripheral.find("modem", function(name, m)
    if m.isWireless() then
      if not found then found = name end
      if not rednet.isOpen(name) then rednet.open(name) end
    end
    return false
  end)
  return found
end

---------------------------------------------------------------- client

-- Money requests go through a saved outbox: one at a time, each with the next
-- sequence number, resent until the bank gives a definite answer. The caller
-- picks a unique tag, so after a crash it can ask what happened to a request:
--   submit(tag, op)  save the request (does nothing if the tag is known)
--   wait(tag)        wait for its reply
--   ack(tag)         forget the reply; only after the caller saved its result
local Client = {}
Client.__index = Client
Net.Client = Client

local counter = 0
local function newReq()
  counter = counter + 1
  return ("%dx%dx%d"):format(os.epoch("utc"), counter, math.random(0, 2 ^ 30))
end

function Net.client(o)
  local self = setmetatable({ bank = o.bank, key = o.key, path = o.path, replies = {},
    lastOk = nil, retry = o.retry or 2 }, Client)
  self.box = Store.load(o.path) or { seq = 0, queue = {}, done = {} }
  -- an outbox from an older enrollment would resend with the wrong key
  local kid = Sha.sha256(o.key):sub(1, 16)
  if self.box.kid and self.box.kid ~= kid then
    if #self.box.queue > 0 or next(self.box.done) then
      error("HALT: this computer was enrolled again with unfinished requests; check them at the bank, then delete " .. o.path, 0)
    end
    self.box = { seq = 0, queue = {}, done = {} }
  end
  self.box.kid = kid
  self:save()
  return self
end

function Client:save() Store.save(self.path, self.box) end
function Client:online() return self.lastOk ~= nil and os.clock() - self.lastOk < 12 end

-- one signed request; returns the reply body, or nil if none came in time
function Client:call(body, seq, timeout)
  Net.openModem()
  local req = newReq()
  local m = Net.seal(self.key, { kind = "req", from = os.getComputerID(), to = self.bank,
    req = req, seq = seq or 0, body = body })
  self.replies[req] = false
  rednet.send(self.bank, m, Net.PROTOCOL)
  local timer = os.startTimer(timeout or self.retry)
  while not self.replies[req] do
    local ev, id = os.pullEvent()
    if ev == "timer" and id == timer then break end
  end
  os.cancelTimer(timer)
  local reply = self.replies[req]
  self.replies[req] = nil
  return reply or nil
end

function Client:find(tag)
  for i, q in ipairs(self.box.queue) do if q.tag == tag then return i end end
end

-- "done", "queued" or nil (never submitted)
function Client:status(tag)
  if self.box.done[tag] then return "done", self.box.done[tag] end
  if self:find(tag) then return "queued" end
end

function Client:submit(tag, op)
  if self:status(tag) then return end
  -- Saved as text: a resend after a reboot must match byte for byte, and Lua's
  -- table order can change between boots.
  table.insert(self.box.queue, { tag = tag, body = textutils.serializeJSON(op) })
  self:save()
  os.queueEvent("casino_outbox")
end

-- reply, or nil if `timeout` seconds pass first (the request stays queued)
function Client:wait(tag, timeout)
  local timer = timeout and os.startTimer(timeout)
  while not self.box.done[tag] do
    if not self:find(tag) then error("no such request: " .. tostring(tag), 2) end
    local ev, id = os.pullEvent()
    if timer and ev == "timer" and id == timer then return nil end
  end
  if timer then os.cancelTimer(timer) end
  return self.box.done[tag]
end

function Client:ack(tag)
  if self.box.done[tag] then
    self.box.done[tag] = nil
    self:save()
  end
end

function Client:do_(tag, op)
  self:submit(tag, op)
  return self:wait(tag)
end

-- Is every money request finished and dealt with? false and why if not.
function Client:idle()
  if #self.box.queue > 0 then return false, "waiting for the bank to finish a payment" end
  if next(self.box.done) then return false, "a payment isn't finished" end
  return true
end

-- task: match replies to waiting requests
function Client:receiver()
  while true do
    local _, _, m, proto = os.pullEvent("rednet_message")
    if proto == Net.PROTOCOL and type(m) == "table" and self.replies[m.req] == false and m.from == self.bank then
      local body = Net.unseal(self.key, m, "rep", os.getComputerID())
      if body then
        self.replies[m.req] = body
        self.lastOk = os.clock()
        os.queueEvent("casino_reply")
      end
    end
  end
end

-- task: send queued money requests in order
function Client:sender()
  while true do
    local head = self.box.queue[1]
    if not head or self.fault then
      os.pullEvent("casino_outbox")
    else
      local seq = self.box.seq + 1
      local reply = self:call(head.body, seq)
      if reply and reply.final then
        self.box.seq = seq
        self.box.done[head.tag] = reply
        table.remove(self.box.queue, 1)
        self:save()
        os.queueEvent("casino_done", head.tag)
      elseif reply and reply.err == "bad sequence" then
        self.fault = "Out of step with the bank - see an admin"
        os.queueEvent("casino_fault")
      elseif reply then
        sleep(self.retry) -- the bank can't take it right now (e.g. its disk is full)
      end
    end
  end
end

return Net
