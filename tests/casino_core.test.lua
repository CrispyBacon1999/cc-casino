-- Storage, random numbers, signed messages and the outbox.
package.path = "/?.lua;/?/init.lua;" .. package.path
local Store = require("casino.lib.store")
local Rng = require("casino.lib.rng")
local Net = require("casino.lib.net")
local Sched = require("casino.lib.sched")
local T = ccunit

fs.delete("/t"); fs.makeDir("/t")
local function put(path, s) local f = fs.open(path, "wb"); f.write(s); f.close() end

T.test("save and load round trip", function()
  Store.save("/t/a", { x = 1, list = { 1, 2 }, s = "line\nbreak" })
  T.eq(Store.load("/t/a"), { x = 1, list = { 1, 2 }, s = "line\nbreak" })
  T.eq(Store.load("/t/none"), nil)
end)

T.test("save survives a crash at each point", function()
  Store.save("/t/b", { v = 1 })
  local old = Store.readAll("/t/b")
  Store.save("/t/b", { v = 2 })
  local new = Store.readAll("/t/b")
  for cut = 0, #new - 1, 3 do -- torn .new beside the old file
    put("/t/b", old); put("/t/b.new", new:sub(1, cut))
    T.eq(Store.load("/t/b").v, 1)
    T.eq(fs.exists("/t/b.new"), false)
  end
  fs.delete("/t/b"); put("/t/b.new", new) -- between the delete and the move
  T.eq(Store.load("/t/b").v, 2)
  fs.delete("/t/b"); put("/t/b.new", new:sub(1, 9)) -- first save never finished
  T.eq(Store.load("/t/b"), nil)
end)

T.test("a damaged file is an error, not a guess", function()
  Store.save("/t/c", { v = 12345 })
  put("/t/c", (Store.readAll("/t/c"):gsub("12345", "92345")))
  T.raises(function() Store.load("/t/c") end, "damaged")
end)

local function logAll(path, after)
  local got = {}
  local l = Store.openLog(path, after or 0, function(n, e) got[#got + 1] = { n, e.v } end)
  return l, got
end

T.test("log: every torn last line is dropped, and appending still works", function()
  local l = logAll("/t/log")
  l:append({ v = "one" }); l:append({ v = "two\nlines" }); l:close()
  local full = Store.readAll("/t/log")
  local first = full:find("\n", 1, true)
  for cut = first, #full - 1 do
    put("/t/log", full:sub(1, cut))
    local l2, got = logAll("/t/log")
    T.eq(got, { { 1, "one" } })
    T.eq(l2:append({ v = "again" }), 2)
    l2:close()
    local l3, got3 = logAll("/t/log"); l3:close()
    T.eq(got3, { { 1, "one" }, { 2, "again" } })
  end
end)

T.test("log: damage in the middle and gaps are errors; old entries are skipped", function()
  fs.delete("/t/log2")
  local l = logAll("/t/log2")
  for i = 1, 4 do l:append({ v = i }) end
  l:close()
  local s = Store.readAll("/t/log2")
  local l2, got = logAll("/t/log2", 2); l2:close()
  T.eq(got, { { 3, 3 }, { 4, 4 } })
  put("/t/log2", (s:gsub('"v":2', '"v":7')))
  T.raises(function() logAll("/t/log2") end, "damaged")
  local lines = {}
  for line in s:gmatch("[^\n]+\n") do lines[#lines + 1] = line end
  put("/t/log2", lines[1] .. lines[3])
  T.raises(function() logAll("/t/log2") end, "gap")
  put("/t/log2", lines[3] .. lines[4])
  T.raises(function() logAll("/t/log2", 1) end, "gap")
end)

T.test("random numbers: repeatable from a secret, in range, evenly spread", function()
  local a, b = Rng.fromSecret("s"), Rng.fromSecret("s")
  for _ = 1, 50 do T.eq(a:int(37), b:int(37)) end
  T.neq(Rng.fromSecret("x"):int(2 ^ 32), Rng.fromSecret("y"):int(2 ^ 32))
  local r, n, seen = Rng.fromSecret("spread"), 3700, {}
  for i = 1, 37 do seen[i] = 0 end
  for i = 1, n do
    local v = r:int(37)
    seen[v] = seen[v] + 1
    if i % 200 == 0 then sleep(0) end
  end
  local chi = 0
  for i = 1, 37 do chi = chi + (seen[i] - 100) ^ 2 / 100 end
  T.truthy(chi < 80, "chi-square " .. chi) -- 36 degrees of freedom; over 80 is about 1 in 30,000
end, { timeout = 60 })

T.test("random numbers: rejects the uneven top of the range", function()
  local r = Rng.fromSecret("z")
  local words = { 2 ^ 32 - 1, 5 } -- 2^32 % 37 ~= 0, so the top value must be thrown away
  r.word = function() return table.remove(words, 1) end
  T.eq(r:int(37), 6)
  T.eq(#words, 0)
end)

T.test("random numbers: a restart never repeats, even without a clean exit", function()
  local seen = {}
  for _ = 1, 6 do
    local before = fs.exists("/t/rng") and Store.load("/t/rng").seed
    local r = Rng.open("/t/rng", "k")
    T.neq(Store.load("/t/rng").seed, before)
    local v = r:word() .. "," .. r:word()
    T.eq(seen[v], nil)
    seen[v] = true
  end
  T.eq(#Rng.fromSecret("k"):key(), 24)
end)

T.test("messages: every field is protected", function()
  local function msg() return Net.seal("k1", { kind = "req", from = 7, to = 1, req = "abc", seq = 3, body = { op = "x", n = 5 } }) end
  T.eq(Net.unseal("k1", msg(), "req", 1), { op = "x", n = 5 })
  T.eq(Net.unseal("k2", msg(), "req", 1), nil)
  T.eq(Net.unseal("k1", msg(), "rep", 1), nil)
  T.eq(Net.unseal("k1", msg(), "req", 2), nil)
  for field, v in pairs({ from = 8, req = "abd", seq = 4, body = '{"op":"x","n":6}', t = os.epoch("utc") + 1 }) do
    local m = msg(); m[field] = v
    T.eq(Net.unseal("k1", m, "req", 1), nil, field)
  end
  T.eq(Net.unseal("k1", msg(), "req", 1, os.epoch("utc") + 11000), nil)
end)

T.test("messages: odd shapes are refused without an error", function()
  local ok = Net.seal("k", { kind = "req", from = 7, to = 1, req = "abc", body = {} })
  for _, bad in ipairs({ { "from", "7" }, { "seq", -1 }, { "seq", 0 / 0 }, { "seq", 1.5 }, { "req", "a;from=3" },
    { "req", {} }, { "body", {} }, { "body", ("x"):rep(9000) }, { "mac", 5 }, { "t", "now" } }) do
    local m = {}
    for k, v in pairs(ok) do m[k] = v end
    m[bad[1]] = bad[2]
    T.eq(Net.unseal("k", m, "req", 1), nil, bad[1])
  end
  T.eq(Net.unseal("k", "hi", "req", 1), nil)
  -- Lua code in a body is never run
  local evil = Net.seal("k", { kind = "req", from = 7, to = 1, req = "abc", body = "(function() while true do end end)()" })
  T.eq(Net.unseal("k", evil, "req", 1), nil)
end)

T.test("outbox: resends the same bytes after a restart, and keeps results until acked", function()
  local sent = {}
  local function client(reply)
    local c = Net.client({ bank = 1, key = "key", path = "/t/outbox", retry = 0.05 })
    c.call = function(_, body, seq)
      sent[#sent + 1] = { body, seq }
      sleep(0)
      return reply
    end
    return c
  end
  local c = client(nil) -- no answer
  parallel.waitForAny(function() c:sender() end, function()
    c:submit("a", { op = "deposit", amount = 5, acct = "d1" })
    c:submit("a", { op = "deposit", amount = 99, acct = "d1" }) -- same tag: ignored
    T.eq(c:wait("a", 0.2), nil)
  end)
  T.truthy(#sent > 1)
  local first = sent[1]
  sent = {}
  local c2 = client({ final = true, ok = true, bal = 5 })
  T.eq(c2:status("a"), "queued")
  parallel.waitForAny(function() c2:sender() end, function() T.eq(c2:wait("a").bal, 5) end)
  T.eq(sent, { first })
  local c3 = client(nil)
  T.eq(c3:status("a"), "done")
  c3:ack("a")
  T.eq(client(nil):status("a"), nil)
  T.eq(client(nil).box.seq, 1)
end)

T.test("outbox: a new key with unfinished requests stops instead of guessing", function()
  local c = Net.client({ bank = 1, key = "old", path = "/t/outbox2" })
  c:submit("a", { op = "x" })
  T.raises(function() Net.client({ bank = 1, key = "new", path = "/t/outbox2" }) end, "enrolled again")
end)

T.test("scheduler: tasks share events, ignore Ctrl+T, and can be stopped", function()
  local got = {}
  -- A real terminate event would also stop the test runner, so turn a stand-in
  -- event into one just for the scheduler.
  -- Only this coroutine may see it: parallel (used for test timeouts) calls the
  -- same function, and a terminate there ends the whole file without a failure.
  local real, sawTerminate, me = os.pullEventRaw, false, coroutine.running()
  os.pullEventRaw = function(...)
    local ev = table.pack(real(...))
    if ev[1] == "fake_terminate" and coroutine.running() == me then ev[1] = "terminate"; sawTerminate = true end
    return table.unpack(ev, 1, ev.n)
  end
  Sched.spawn("a", function() for _ = 1, 2 do local _, v = os.pullEvent("ping"); got[#got + 1] = "a" .. v end end)
  Sched.spawn("b", function()
    Sched.spawn("c", function() got[#got + 1] = "c" end)
    os.queueEvent("ping", 1); os.queueEvent("fake_terminate"); os.queueEvent("ping", 2)
    sleep(0.1)
    Sched.stop()
  end)
  Sched.spawn("d", function() while true do os.pullEvent() end end)
  local ok, err = pcall(Sched.run)
  os.pullEventRaw = real
  T.truthy(ok, tostring(err))
  T.truthy(sawTerminate)
  T.eq(got, { "c", "a1", "a2" })
end, { timeout = 5 })
