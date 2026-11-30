-- Answers signed requests from enrolled computers.
local Net = require("casino.lib.net")
local Bundle = require("casino.lib.bundle")

local Server = {}
Server.__index = Server

function Server.new(ledger)
  return setmetatable({ ledger = ledger, seen = {} }, Server)
end

local function short(s, n) return type(s) == "string" and s:gsub("[^%g ]", "?"):sub(1, n) or "" end

-- Reads change nothing, so they have no sequence number.
local READS = {}

function READS.balance(self, _, body)
  local a = type(body.acct) == "string" and self.ledger:account(body.acct)
  if not a then return { ok = false, err = "unknown card" } end
  return { ok = true, bal = a.bal, name = a.name, frozen = a.frozen, replaced = a.movedTo ~= nil }
end

local STATES = { current = true, downloading = true, ready = true, waiting = true, restarting = true, trial = true, failed = true }

-- what a computer says about its updates, or nil if it's too old to say
local function updateInfo(u)
  if type(u) ~= "table" or not Bundle.int(u.build) or not Bundle.int(u.startup) or not STATES[u.state] then return nil end
  local packages, data = {}, {}
  for i, p in ipairs(type(u.packages) == "table" and u.packages or {}) do
    if i > 8 then break end
    packages[i] = short(p, 16)
    local d = type(u.data) == "table" and u.data[p]
    data[packages[i]] = Bundle.int(d, 1) and d or nil
  end
  return { build = u.build, startup = u.startup, state = u.state, err = short(u.err, 100), packages = packages, data = data,
    undone = u.undone == true or nil,
    target = Bundle.int(u.target) and u.target or nil, try = Bundle.int(u.try) and u.try or nil, held = u.held == true }
end

-- check-in: what the computer runs, its ATM stock, and (in the reply) its table settings
function READS.hello(self, id, body)
  local info = { at = os.clock(), tables = {}, stock = {}, note = short(body.note, 60), version = short(body.version, 12),
    update = updateInfo(body.update) }
  local settings = {}
  for i, t in ipairs(type(body.tables) == "table" and body.tables or {}) do
    if i > 8 then break end
    local name = type(t) == "table" and short(t.name, 24) or ""
    if name ~= "" then
      info.tables[#info.tables + 1] = { name = name, game = short(t.game, 16) }
      settings[name] = self.ledger:tableSettings(id, name)
      settings[name].title = self.ledger:tableName(id, name)
    end
  end
  for i, s in ipairs(type(body.stock) == "table" and body.stock or {}) do
    if i > 16 then break end
    if type(s) == "table" and type(s.count) == "number" then
      info.stock[#info.stock + 1] = { item = short(s.item, 60), count = s.count }
    end
  end
  self.seen[id] = info
  local update, hold
  if self.rollout and info.update then update, hold = self.rollout:replyFor(id) end
  return { ok = true, settings = settings, update = update, hold = hold }
end

-- reply message for a request, or nil to ignore it
function Server:handle(m)
  local me = os.getComputerID()
  if not Net.wellFormed(m, "req", me) then return nil end
  local id = ("%d"):format(m.from)
  local node = self.ledger.s.nodes[id]
  if not node or node.revoked then return nil end
  local body = Net.unseal(node.key, m, "req", me)
  if not body then return nil end

  local reply
  if m.seq > 0 then
    reply = self.ledger:request(id, m.seq, body, m.body)
  elseif type(body.op) == "string" and READS[body.op] then
    local ok, r = pcall(READS[body.op], self, id, body)
    reply = ok and r or { ok = false, err = "bad request" }
  else
    reply = { ok = false, err = "unknown request" }
  end
  return Net.seal(node.key, { kind = "rep", from = me, to = m.from, req = m.req, body = reply })
end

function Server:run()
  while true do
    local _, _, m, proto = os.pullEvent("rednet_message")
    if proto == Net.PROTOCOL then
      local reply = self:handle(m)
      if reply then
        Net.openModem()
        rednet.send(m.from, reply, Net.PROTOCOL)
      end
    end
  end
end

function Server:online(id)
  local s = self.seen[id]
  return s ~= nil and os.clock() - s.at < 15
end

return Server
