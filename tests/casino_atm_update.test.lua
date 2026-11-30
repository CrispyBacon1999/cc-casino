-- The real ATM program during an update, with a pretend drive, chests and bank.
-- Needs monitor "seat1" (3x2 blocks).
package.path = "/?.lua;/?/init.lua;" .. package.path
local Net = require("casino.lib.net")
local Sched = require("casino.lib.sched")
local Screen = require("casino.lib.ui")
local Updater = require("casino.lib.updater")
local T = ccunit

local call, hasType = peripheral.call, peripheral.hasType
local card, trayItems = 1, 1
peripheral.hasType = function(n, t)
  if n == "drv" then return t == "drive" end
  if n == "tray" or n == "staging" or n == "vault" then return t == "inventory" end
  return hasType(n, t)
end
peripheral.call = function(n, m, ...)
  if n == "drv" then
    if m == "isDiskPresent" then return card ~= nil end
    if m == "getDiskID" then return card end
    return nil
  elseif n == "tray" or n == "staging" or n == "vault" then
    if m == "list" then
      return n == "tray" and trayItems > 0 and { { name = "minecraft:diamond", count = trayItems } }
        or n == "vault" and { { name = "minecraft:diamond", count = 10 } } or {}
    end
    if m == "size" then return 27 end
    return 0
  end
  return call(n, m, ...)
end

T.test("ATM: nothing new starts before an update, and it waits for a forgotten card", function()
  fs.delete("/casino_data"); fs.makeDir("/casino_data")
  if fs.exists("/casino/config.lua") then fs.delete("/casino/config.lua") end
  local submitted, up, screen = 0, nil, nil
  local client = { box = { queue = {}, done = {} }, online = function() return true end, idle = Net.Client.idle,
    call = function(_, b)
      sleep(0)
      return b.op == "balance" and { ok = true, bal = 500, name = "", frozen = false } or { ok = true }
    end,
    status = function() end, submit = function() submitted = submitted + 1 end, ack = function() end,
    wait = function() os.pullEvent("never") end,
    receiver = function() os.pullEvent("never") end, sender = function() os.pullEvent("never") end }
  local realClient, realUpdater, realScreen = Net.client, Updater.new, Screen.new
  Net.client = function() return client end
  Updater.new = function(o)
    up = o
    return { report = function() end, reply = function() end, run = function() os.pullEvent("never") end }
  end
  Screen.new = function(...) screen = realScreen(...) return screen end

  local failed
  Sched.spawn("test", function()
    local ok, err = pcall(function()
      local function untilTrue(what, fn)
        local stop = os.clock() + 10
        while not fn() do
          if os.clock() > stop then error("timed out waiting for: " .. what, 0) end
          sleep(0.05)
        end
      end
      local function press(id)
        local b
        untilTrue(id, function()
          for _, x in ipairs(screen and screen.buttons or {}) do if x.id == id and not x.off then b = x end end
          return b
        end)
        os.queueEvent("monitor_touch", "seat1", b.x + 1, b.y + 1)
        sleep(0.2)
      end
      untilTrue("started", function() return up and select(2, up.safe()) ~= "a transaction isn't finished" end)
      T.eq({ up.safe() }, { false, "someone is using it" }, "a card that was just put in")
      sleep(61)
      T.eq(up.safe(), true)
      press("cashout")
      local safe, why = up.safe()
      T.eq({ safe, why }, { false, "someone is using it" })
      press("max")
      local function shows(text)
        untilTrue(text, function()
          for y = 1, screen.h do
            if table.concat(screen.canvas.ch[y]):find(text, 1, true) then return true end
          end
        end)
      end
      up.drain(true)
      shows("UPDATING") shows("Back in a minute.") shows("You can take your card out.")
      T.eq({ #screen.buttons, screen.buttons[1].id }, { 1, "eject" })
      -- touches on buttons that were on the screen a moment ago
      for _, id in ipairs({ "pay", "deposit", "cashout", "activate", "newcard" }) do
        screen.buttons = { { id = id, x = 1, y = 1, w = 99, h = 99 } }
        os.queueEvent("monitor_touch", "seat1", 2, 2)
        sleep(0.2)
        T.contains(screen.toast, "Updating")
      end
      T.eq(submitted, 0)
      T.eq(up.safe(), false)
      sleep(61)
      T.eq(up.safe(), true, "a forgotten card doesn't hold it up")
      client.box.queue[1] = { tag = "x" }
      T.eq(up.safe(), false)
      client.box.queue[1] = nil
      press("eject")
      card = nil
      os.queueEvent("disk_eject", "drv")
      sleep(0.5)
      T.eq(up.safe(), true)
      shows("Your credits are safe.")
      T.eq(#screen.buttons, 0)
      up.drain(false)
      shows("Insert your card")
    end)
    if not ok then failed = err end
    Sched.stop()
  end)
  require("casino.atm.ui").run({ bank = 1, key = ("K"):rep(24), atm = { monitor = "seat1", drive = "drv",
    tray = "tray", staging = "staging", vault = "vault" } })
  Net.client, Updater.new, Screen.new = realClient, realUpdater, realScreen
  if failed then error(failed, 0) end
end, { timeout = 300 })
