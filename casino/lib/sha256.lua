-- SHA-256 and HMAC-SHA256 (pure Lua 5.2, bit32). Used to sign wireless
-- messages so the shared key is never sent over the air.
local band, bor, bxor, bnot = bit32.band, bit32.bor, bit32.bxor, bit32.bnot
local rrot, rshift = bit32.rrotate, bit32.rshift

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

-- pause() is called every 4 KB, so hashing a big file doesn't hold everything up
local function digest(msg, pause)
  local len = #msg
  msg = msg .. "\128" .. ("\0"):rep((55 - len) % 64)
  local bits = len * 8
  local hi = math.floor(bits / 2 ^ 32)
  msg = msg .. string.char(
    band(rshift(hi, 24), 255), band(rshift(hi, 16), 255), band(rshift(hi, 8), 255), band(hi, 255),
    band(rshift(bits, 24), 255), band(rshift(bits, 16), 255), band(rshift(bits, 8), 255), band(bits, 255))
  local h = { 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19 }
  local w = {}
  for chunk = 1, #msg, 64 do
    if pause and chunk % 4096 == 1 and chunk > 1 then pause() end
    for i = 0, 15 do
      local a, b, c, d = msg:byte(chunk + i * 4, chunk + i * 4 + 3)
      w[i] = bor(a * 2 ^ 24, b * 2 ^ 16, c * 2 ^ 8, d)
    end
    for i = 16, 63 do
      local s0 = bxor(rrot(w[i - 15], 7), rrot(w[i - 15], 18), rshift(w[i - 15], 3))
      local s1 = bxor(rrot(w[i - 2], 17), rrot(w[i - 2], 19), rshift(w[i - 2], 10))
      w[i] = band(w[i - 16] + s0 + w[i - 7] + s1, 0xffffffff)
    end
    local a, b, c, d, e, f, g, hh = h[1], h[2], h[3], h[4], h[5], h[6], h[7], h[8]
    for i = 0, 63 do
      local S1 = bxor(rrot(e, 6), rrot(e, 11), rrot(e, 25))
      local ch = bxor(band(e, f), band(bnot(e), g))
      local t1 = hh + S1 + ch + K[i + 1] + w[i]
      local S0 = bxor(rrot(a, 2), rrot(a, 13), rrot(a, 22))
      local maj = bxor(band(a, b), band(a, c), band(b, c))
      local t2 = S0 + maj
      hh, g, f, e, d, c, b, a = g, f, e, band(d + t1, 0xffffffff), c, b, a, band(t1 + t2, 0xffffffff)
    end
    h[1], h[2], h[3], h[4] = band(h[1] + a, 0xffffffff), band(h[2] + b, 0xffffffff), band(h[3] + c, 0xffffffff), band(h[4] + d, 0xffffffff)
    h[5], h[6], h[7], h[8] = band(h[5] + e, 0xffffffff), band(h[6] + f, 0xffffffff), band(h[7] + g, 0xffffffff), band(h[8] + hh, 0xffffffff)
  end
  local out = {}
  for i = 1, 8 do
    local v = h[i]
    out[i] = string.char(band(rshift(v, 24), 255), band(rshift(v, 16), 255), band(rshift(v, 8), 255), band(v, 255))
  end
  return table.concat(out)
end

local function hex(s) return (s:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end

local M = {}
function M.sha256(msg, pause) return hex(digest(msg, pause)) end

function M.hmac(key, msg)
  if #key > 64 then key = digest(key) end
  key = key .. ("\0"):rep(64 - #key)
  local ipad = key:gsub(".", function(c) return string.char(bxor(c:byte(), 0x36)) end)
  local opad = key:gsub(".", function(c) return string.char(bxor(c:byte(), 0x5c)) end)
  return hex(digest(opad .. digest(ipad .. msg)))
end

-- canonical text of a flat message table (sorted keys, scalar values, `mac` left out)
function M.canonical(t)
  local ks = {}
  for k, v in pairs(t) do
    local tv = type(v)
    if k ~= "mac" and (tv == "string" or tv == "number" or tv == "boolean") then ks[#ks + 1] = tostring(k) end
  end
  table.sort(ks)
  local parts = {}
  for i, k in ipairs(ks) do parts[i] = k .. "=" .. tostring(t[k]) end
  return table.concat(parts, ";")
end

-- add t (time) and mac to a message; check one (with a max age in seconds)
function M.sign(key, t)
  t.t = t.t or os.epoch("utc")
  t.mac = M.hmac(key, M.canonical(t))
  return t
end

function M.verify(key, t, maxAge, now)
  if type(t) ~= "table" or type(t.mac) ~= "string" or type(t.t) ~= "number" then return false end
  now = now or os.epoch("utc")
  if maxAge and math.abs(now - t.t) > maxAge * 1000 then return false end
  return M.hmac(key, M.canonical(t)) == t.mac
end

return M
