-- The bank's optional wall display. It only ever reads the books, and any
-- error here turns off the display for a while but never stops the bank.
-- It shows totals and problems, never players' names, cards or balances.
local Ledger = require("casino.bank.ledger")
local Net = require("casino.lib.net")
local Pix = require("casino.lib.pix")
local Screen = require("casino.lib.ui")
local Store = require("casino.lib.store")
local W = require("casino.table.widgets")

local Dash = {}
Dash.__index = Dash

Dash.MIN_W, Dash.MIN_H = 57, 24 -- 3x2 blocks
Dash.STARTUP = 20    -- seconds for computers to check in after the bank starts
local REFRESH = 2    -- seconds between updates
local PAGE = 8       -- seconds on each page, when there's more than one
local SAMPLE = 60    -- seconds between points on the graph
local POINTS = 48
local RETRY = 10     -- seconds to wait after an error

local C = { cream = "0", gold = "1", bright = "4", green = "5", line = "7", dim = "8", blue = "9",
  red = "e", bg = "f", panel = "b", orange = "c" }
Dash.C = C
Dash.palette = { [C.cream] = 0xF4F1E8, [C.gold] = 0xD9A441, [C.bright] = 0xFFD877, [C.green] = 0x4FC37A,
  [C.line] = 0x34425F, [C.dim] = 0x9AA7C2, [C.blue] = 0x3D7BD9, [C.red] = 0xF0665F, [C.bg] = 0x0E1526,
  [C.panel] = 0x18223A, [C.orange] = 0xF09A4A }

---------------------------------------------------------------- what to show

local function sortedIds(t)
  local out = {}
  for id in pairs(t) do out[#out + 1] = id end
  table.sort(out, function(a, b) return tonumber(a) < tonumber(b) end)
  return out
end

-- "minecraft:iron_ingot" -> "Iron ingot"
local function itemName(id)
  local s = id:gsub("^.*:", ""):gsub("_", " ")
  return s:sub(1, 1):upper() .. s:sub(2)
end

-- Everything on the display, worked out from the books (L) and the latest
-- check-ins (S). Changes nothing.
--   o.modem, o.space  whether the bank has a modem and free disk space
--   o.starting        true while computers may not have checked in yet
function Dash.snapshot(L, S, o)
  local s = L.s
  local st = { totals = Ledger.totals(s), tables = {}, computers = {}, atms = {}, alerts = {} }
  local t = st.totals
  local function alert(bad, text) table.insert(st.alerts, { bad = bad, text = text }) end

  if not t.ok then alert(true, "BOOKS DON'T BALANCE") end
  if not o.modem then alert(true, "The bank has no modem") end
  if not o.space then alert(true, "The bank's disk is almost full") end
  if t.house == 0 then
    alert(true, "No house funds: bets are refused")
  elseif t.house - t.reserved < t.house * 0.1 then
    alert(false, "House funds are almost all in use")
  end

  local playing = {} -- "node/table" -> credits in play there
  local atNode = {}  -- node -> the same for the whole computer
  for _, p in pairs(s.pos) do
    local k = p.node .. "/" .. p.tbl
    playing[k] = (playing[k] or 0) + p.stake
    atNode[p.node] = (atNode[p.node] or 0) + p.stake
  end

  for _, id in ipairs(sortedIds(s.nodes)) do
    local n, seen = s.nodes[id], S.seen[id]
    local online = not n.revoked and S:online(id)
    local state = n.revoked and "revoked" or online and "online" or o.starting and "starting" or "offline"
    st.computers[#st.computers + 1] = { id = id, name = n.name, role = n.role, state = state }
    if n.revoked then
      if atNode[id] then alert(true, n.name .. ": revoked with bets to refund") end
      if s.holds[id] then alert(true, n.name .. ": revoked with a cash-out open") end
    elseif state == "offline" then
      alert(true, n.name .. " is offline" .. ((atNode[id] or s.holds[id]) and " with money in play" or ""))
    elseif online and seen.note ~= "" then
      alert(false, n.name .. ": " .. seen.note)
    end
    if n.role == "atm" and not n.revoked then
      local atm = { name = n.name, state = state, stock = {} }
      for _, item in ipairs(seen and seen.stock or {}) do
        atm.stock[#atm.stock + 1] = { item = itemName(item.item), count = item.count }
      end
      if online and #atm.stock == 0 and seen.note == "" then alert(false, n.name .. ": the vault is empty") end
      st.atms[#st.atms + 1] = atm
    end
  end

  -- tables that have checked in, plus any the books know about
  local have = {}
  local function addTable(node, name, game)
    local k = node .. "/" .. name
    local n = s.nodes[node]
    if have[k] or not n or n.revoked then return end
    have[k] = true
    local stat = s.stats[k] or { bet = 0, paid = 0 }
    local up = playing[k] or 0
    st.tables[#st.tables + 1] = { name = L:tableName(node, name), game = game, open = L:tableSettings(node, name).open,
      state = S:online(node) and "online" or o.starting and "starting" or "offline",
      playing = up, bet = stat.bet, profit = stat.bet - stat.paid - up }
  end
  for _, id in ipairs(sortedIds(s.nodes)) do
    for _, tb in ipairs(S.seen[id] and S.seen[id].tables or {}) do addTable(id, tb.name, tb.game) end
  end
  for _, src in ipairs({ s.stats, s.tables }) do
    local keys = {}
    for k in pairs(src) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local node, name = k:match("^(%d+)/(.+)$")
      if node then addTable(node, name, "") end
    end
  end

  -- the most serious problems first, otherwise in the order found
  local sorted = {}
  for _, bad in ipairs({ true, false }) do
    for _, a in ipairs(st.alerts) do if a.bad == bad then sorted[#sorted + 1] = a end end
  end
  st.alerts = sorted
  return st
end

local STATE = { online = C.green, offline = C.red, revoked = C.dim, starting = C.dim }

-- Split text to fit, so the end of a warning is never cut off.
local function wrap(text, width)
  local out, row = {}, ""
  for word in text:gmatch("%S+") do
    if row ~= "" and #row + 1 + #word > width then
      out[#out + 1] = row
      row = ""
    end
    row = row == "" and word or row .. " " .. word
    while #row > width do
      out[#out + 1] = row:sub(1, width)
      row = row:sub(width + 1)
    end
  end
  if row ~= "" then out[#out + 1] = row end
  return out
end

-- true while some computers haven't had time to check in
local function checking(st)
  for _, n in ipairs(st.computers) do if n.state == "starting" then return true end end
  return false
end

-- The right-hand column as lines: { left, right, color, rightColor, head }
function Dash.lines(st, width)
  local out = {}
  local function head(text) out[#out + 1] = { left = text, head = true } end
  local function line(left, right, color, rightColor)
    out[#out + 1] = { left = left, right = right or "", color = color or C.cream, rightColor = rightColor or C.dim }
  end
  head(#st.alerts == 0 and "NO PROBLEMS" or #st.alerts == 1 and "1 PROBLEM" or #st.alerts .. " PROBLEMS")
  if checking(st) then
    line("Waiting for check-ins", "", C.dim)
  elseif #st.alerts == 0 then
    line("Nothing to fix", "", C.green)
  end
  for _, a in ipairs(st.alerts) do
    for i, row in ipairs(wrap(a.text, width - 2)) do
      line((i > 1 and "  " or a.bad and "! " or "- ") .. row, "", a.bad and C.red or C.orange)
    end
  end
  head("TABLES")
  if #st.tables == 0 then line("None yet", "", C.dim) end
  for _, t in ipairs(st.tables) do
    local word = t.state ~= "online" and t.state:upper() or t.open and "OPEN" or "CLOSED"
    line(t.name, word, C.cream, t.state ~= "online" and STATE[t.state] or t.open and C.green or C.orange)
    line("  in play " .. W.fit(t.playing, 7), (t.profit > 0 and "+" or "") ..
      (t.profit < 0 and "-" .. W.fit(-t.profit, 8) or W.fit(t.profit, 8)), C.dim, t.profit < 0 and C.red or C.green)
  end
  head("ATM STOCK")
  if #st.atms == 0 then line("No ATMs yet", "", C.dim) end
  for _, a in ipairs(st.atms) do
    line(a.name, a.state:upper(), C.cream, STATE[a.state])
    for _, i in ipairs(a.stock) do line("  " .. i.item, W.fit(i.count, 9), C.dim, C.cream) end
    if #a.stock == 0 then line("  Nothing reported", "", C.dim) end
  end
  head("COMPUTERS")
  if #st.computers == 0 then line("None enrolled yet", "", C.dim) end
  for _, n in ipairs(st.computers) do line(n.id .. " " .. n.name, n.state:upper(), C.cream, STATE[n.state]) end
  return out
end

-- Split lines into pages of `rows`. Every line is on exactly one page, and a
-- heading is never left alone at the bottom of one.
function Dash.pages(lines, rows)
  local pages, page = {}, {}
  for i, l in ipairs(lines) do
    local nextLine = lines[i + 1]
    local needs = l.head and nextLine and not nextLine.head and 2 or 1
    if #page > 0 and #page + needs > rows then
      pages[#pages + 1] = page
      page = {}
    end
    page[#page + 1] = l
  end
  pages[#pages + 1] = page
  return pages
end

---------------------------------------------------------------- drawing

-- House funds over time, as a filled area. It uses only two colors, because a
-- character can only show two, and a third would leave gaps.
local function graph(c, x, y, w, h, points)
  local pw, ph = w * 2, h * 3
  local low, high = math.huge, -math.huge
  for _, v in ipairs(points) do low, high = math.min(low, v), math.max(high, v) end
  local buf = Pix.buffer(pw, ph)
  buf:rect(0, 0, pw, ph, C.panel)
  for px = 0, pw - 1 do
    -- points run from left (oldest) to right (newest)
    local at = 1 + px * (#points - 1) / (pw - 1)
    local i = math.floor(at)
    local v = points[i] + ((points[i + 1] or points[i]) - points[i]) * (at - i)
    local f = high > low and (v - low) / (high - low) or 0.5
    local top = math.floor((1 - f) * (ph - 2) + 0.5)
    buf:rect(px, top, 1, ph, C.blue)
  end
  buf:stamp(c, x, y, Pix.rgb(Dash.palette))
end

-- points: house funds over time. Returns how many pages there are.
function Dash.draw(screen, st, points, page)
  local c, w, h = screen.canvas, screen.w, screen.h
  local t = st.totals
  local bad = st.alerts[1] and st.alerts[1].bad
  c:fill(1, 1, w, h, C.bg)
  c:fill(1, 1, w, 3, C.panel)
  W.title(c, 2, 2, 24, "CASINO BANK", C.bright, 1)
  local word, color = "ALL GOOD", C.green
  if bad then word, color = "NEEDS ATTENTION", C.red
  elseif #st.alerts > 0 then word, color = "CHECK PROBLEMS", C.orange
  elseif checking(st) then word, color = "CHECKING", C.dim end
  c:text(w - #word - 1, 2, word, color)
  c:fill(1, 4, w, 1, C.bg, "\140", bad and C.red or C.gold)

  -- left: money
  local lw = 25
  c:text(2, 5, "HOUSE FUNDS", C.dim)
  -- the block font has no commas, so the exact amount is below it too
  local digits = ("%d"):format(t.house)
  if W.bigWidth(digits) <= lw * 2 then W.title(c, 2, 6, lw, digits, t.house > 0 and C.bright or C.red, 1) end
  c:center(2, 8, lw, W.money(t.house) .. " credits", C.cream)
  local used = t.house > 0 and t.reserved / t.house or 0
  local bar = math.min(lw, math.ceil(used * lw))
  c:fill(2, 10, lw, 1, C.line)
  c:fill(2, 10, bar, 1, used > 0.9 and C.orange or C.blue)
  c:text(2, 11, "Covering bets", C.dim)
  local cover = W.fit(t.reserved, 10)
  c:text(2 + lw - #cover, 11, cover, C.cream)
  local rows = { { "On cards", t.cards }, { "Bets in play", t.stakes }, { "Cash-outs", t.holds }, { "Total credits", t.sum } }
  for i, r in ipairs(rows) do
    local v = W.fit(r[2], lw - #r[1] - 1)
    c:text(2, 11 + i, r[1], C.dim)
    c:text(2 + lw - #v, 11 + i, v, C.cream)
  end
  c:text(2, 16, "Books", C.dim)
  local books = t.ok and "BALANCED" or "NOT BALANCED"
  c:text(2 + lw - #books, 16, books, t.ok and C.green or C.red)

  local gh = h - 18 -- rows for the graph
  if #points >= 2 then
    c:text(2, 18, ("House, last %d min"):format((#points - 1) * SAMPLE / 60), C.dim)
    graph(c, 2, 19, lw, gh - 1, points)
  else
    c:text(2, 18, "House history starts soon", C.dim)
    c:fill(2, 19, lw, gh - 1, C.panel)
  end

  -- right: problems, tables, ATMs and computers
  local x = lw + 4
  local rw = w - x
  for y = 5, h do c:text(x - 2, y, "\149", C.line, C.bg) end
  local pages = Dash.pages(Dash.lines(st, rw), h - 5)
  page = (page - 1) % #pages + 1
  for i, l in ipairs(pages[page]) do
    local y = 4 + i
    if l.head then
      c:fill(x, y, rw, 1, C.panel)
      c:text(x, y, l.left:sub(1, rw), C.gold, C.panel)
    else
      local room = rw - (#l.right > 0 and #l.right + 1 or 0)
      local left = l.left
      if #left > room then left = left:sub(1, room - 2) .. ".." end
      c:text(x, y, left, l.color)
      c:text(x + rw - #l.right, y, l.right, l.rightColor)
    end
  end
  if #pages > 1 then
    local text = ("Page %d of %d  (touch for next)"):format(page, #pages)
    if #text > rw then text = ("Page %d of %d"):format(page, #pages) end
    c:center(x, h, rw, text, C.dim)
  end
  return #pages
end

---------------------------------------------------------------- task

-- uses the whole monitor, with the largest text that still leaves room
local Wide = setmetatable({}, { __index = Screen })
Wide.__index = Wide
function Wide:attach()
  pcall(function()
    local m = peripheral.wrap(self.name)
    local w, h = m.getSize()
    self.o.scale = W.bestScale(m.getTextScale(), w, h, self.o.minW, self.o.minH)
  end)
  return Screen.attach(self)
end

function Dash.openScreen(name)
  local s = setmetatable({ name = name, buttons = {}, rgb = Pix.rgb(Dash.palette),
    o = { palette = Dash.palette, minW = Dash.MIN_W, minH = Dash.MIN_H } }, Wide)
  s:attach()
  return s
end

-- path: where the choice of monitor is saved
function Dash.new(ledger, server, path)
  local self = setmetatable({ L = ledger, S = server, path = path, points = {}, page = 1, started = os.clock() }, Dash)
  -- a damaged file only means choosing the monitor again
  local ok, saved = pcall(Store.load, path)
  self.name = ok and type(saved) == "table" and type(saved.monitor) == "string" and saved.monitor or nil
  return self
end

-- Use this monitor, or none (nil). With keep, the choice isn't saved.
function Dash:choose(name, keep)
  if self.screen and self.screen.mon and name ~= self.name then
    pcall(function()
      self.screen.mon.setBackgroundColor(2 ^ tonumber(C.bg, 16))
      self.screen.mon.clear()
    end)
  end
  self.name, self.screen, self.err, self.page = name, nil, nil, 1
  if not keep then
    -- this file holds nothing important, so a damaged one is just replaced
    pcall(function()
      if fs.exists(self.path) then fs.delete(self.path) end
      Store.save(self.path, { monitor = name })
    end)
  end
  os.queueEvent("casino_dash")
end

function Dash:status()
  if not self.name then return "off" end
  if self.err then return "error, trying again" end
  if not self.screen then return self.name .. " (starting)" end
  if not self.screen.mon then return self.name .. " (not found)" end
  if self.screen.small then return self.name .. " (too small)" end
  return self.name
end

function Dash:sample()
  local now = os.clock()
  if self.sampled and now - self.sampled < SAMPLE then return end
  self.sampled = now
  self.points[#self.points + 1] = self.L.s.house
  if #self.points > POINTS then table.remove(self.points, 1) end
end

function Dash:show()
  local s = self.screen
  if not s or not s:ready() then return end
  local st = Dash.snapshot(self.L, self.S, { modem = Net.openModem() ~= nil, space = Store.hasSpace(self.path),
    starting = os.clock() - self.started < Dash.STARTUP })
  self.pageCount = Dash.draw(s, st, self.points, self.page)
  s:flush()
end

function Dash:loop()
  local timer = os.startTimer(0)
  local turned = os.clock()
  while true do
    local ev, a = os.pullEvent()
    local draw = false
    if self.name and not self.screen then
      self.screen = Dash.openScreen(self.name)
      draw = true
    end
    if ev == "timer" and a == timer then
      timer = os.startTimer(REFRESH)
      self:sample()
      if os.clock() - turned >= PAGE then
        self.page, turned = self.page % (self.pageCount or 1) + 1, os.clock()
      end
      draw = true
    elseif ev == "monitor_touch" and a == self.name then -- the only thing touching does
      self.page, turned = self.page % (self.pageCount or 1) + 1, os.clock()
      draw = true
    elseif self.screen and self.screen:event(ev, a) then
      draw = true
    end
    if draw then self:show() end
  end
end

-- Task: runs forever. Errors stay in here, so they can't stop the bank.
function Dash:run()
  while true do
    local ok, err = pcall(self.loop, self)
    if not ok then
      self.err, self.screen = tostring(err), nil
      sleep(RETRY)
      self.err = nil
    end
  end
end

return Dash
