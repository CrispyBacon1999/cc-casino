-- Random numbers from an HMAC-SHA256 generator with a secret saved seed.
-- The seed is replaced on disk before its first use, so a restart can never
-- repeat numbers that were already drawn.
local Sha = require("casino.lib.sha256")
local Store = require("casino.lib.store")

local Rng = {}
Rng.__index = Rng

local function entropy(extra)
  local parts = { os.epoch("utc"), os.clock(), os.getComputerID(), tostring({}), tostring(extra) }
  for i = 1, 8 do parts[#parts + 1] = math.random(0, 2 ^ 30) end
  for i = 1, #parts do parts[i] = tostring(parts[i]) end
  return table.concat(parts, "|")
end

-- generator from a known secret (tests use this for fixed answers)
function Rng.fromSecret(secret)
  return setmetatable({ k = Sha.hmac(secret, "work"), n = 0, buf = "" }, Rng)
end

-- extra: anything hard to guess, such as this computer's enrollment key
function Rng.open(path, extra)
  local saved = Store.load(path)
  local seed = Sha.hmac(saved and saved.seed or "first", entropy(extra))
  Store.save(path, { seed = Sha.hmac(seed, "next") })
  return Rng.fromSecret(seed)
end

function Rng:word()
  if #self.buf < 8 then
    self.n = self.n + 1
    self.buf = Sha.hmac(self.k, "out" .. self.n)
    self.k = Sha.hmac(self.k, "step" .. self.n) -- old output can't be worked back
  end
  local w = tonumber(self.buf:sub(1, 8), 16)
  self.buf = self.buf:sub(9)
  return w
end

-- whole number 1..n, every value equally likely
function Rng:int(n)
  assert(n >= 1 and n <= 2 ^ 32 and n % 1 == 0, "bad range")
  local limit = 2 ^ 32 - 2 ^ 32 % n
  local w
  repeat w = self:word() until w < limit
  return w % n + 1
end

function Rng:shuffle(t)
  for i = #t, 2, -1 do
    local j = self:int(i)
    t[i], t[j] = t[j], t[i]
  end
  return t
end

-- key text without look-alike characters: 24 characters, about 119 bits
local ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
function Rng:key()
  local out = {}
  for i = 1, 24 do
    local c = self:int(#ALPHABET)
    out[i] = ALPHABET:sub(c, c)
  end
  return table.concat(out)
end

return Rng
