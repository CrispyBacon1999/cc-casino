-- Checks the bundle that release.py (Python) made, using the same Lua code as
-- in game. scripts/check_bundle.sh runs this.
package.path = "/?.lua;" .. package.path
local Bundle = require("casino.lib.bundle")
local Manifest = require("casino.manifest")
local Sha = require("casino.lib.sha256")
local Boot = assert(loadfile("/casino/startup.lua", "t", _ENV))("lib")
local T = ccunit

T.test("the published bundle is exactly what the Lua code expects", function()
  local data = Boot.readAll("/casino.bundle")
  local entry = textutils.unserializeJSON(Boot.readAll("/build.json"))
  local pause = function() sleep(0) end
  T.eq(#data, entry.size)
  T.eq(Sha.sha256(data, pause), entry.sha256)
  local h, pos = Bundle.parse(data)
  T.truthy(h, pos)
  T.eq(h.build, entry.build)
  T.eq(h.version, Manifest.version)
  T.eq(h.minBank, Manifest.minBank)
  local bodies, why = Bundle.split(h, data, pos, Boot.checksum, pause)
  T.truthy(bodies, why)
  for name, p in pairs(Manifest.packages) do
    local got = h.packages[name]
    T.eq({ got.role, got.title, got.data, got.reads }, { p.role, p.title, p.data, p.reads })
    T.eq(got.files, Manifest.files(name))
    for _, path in ipairs(got.files) do
      local want = Boot.readAll("/" .. path)
      if path == "casino/build.lua" then want = want:gsub("return 0", "return " .. h.build) end
      T.eq(bodies[path] == Manifest.pack(path, want), true, path)
    end
    h.packages[name] = nil
  end
  T.eq(next(h.packages), nil)
  local get = Boot.readAll("/get.lua")
  T.truthy(load(get, "@get.lua", "t", {}))
  T.contains(get, entry.sha256)
end, { timeout = 60 })
