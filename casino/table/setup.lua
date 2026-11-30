-- Table part of setup: add, change or remove the tables on this computer.
local D = require("casino.lib.devices")
local P = require("casino.lib.prompt")
local Store = require("casino.lib.store")

local GAMES = { { "roulette", "Roulette" }, { "craps", "Bubble craps" }, { "blackjack", "Blackjack" },
  { "slots", "Slot machine" } }
local MAX_SEATS = { roulette = 8, craps = 8, blackjack = 5, slots = 1 }

local settings = {} -- from the bank
-- the name people see, which the bank can change; t.name always stays the same
local function title(t)
  local s = settings[t.name]
  return type(s) == "table" and type(s.title) == "string" and s.title or t.name
end

local function path(id) return ("/casino_data/table_%d.dat"):format(id) end

local function busy(t)
  local st = Store.load(path(t.id))
  -- a round to finish, late refunds, payments on their way, or bets still up
  return st and (st.round or #(st.late or {}) > 0 or #(st.ops or {}) > 0 or next(st.players or {}) ~= nil)
end

local function pickSpeaker(taken)
  while true do
    local found = false
    for _, n in ipairs(peripheral.getNames()) do
      if peripheral.hasType(n, "speaker") and not taken[n] then
        found = true
        for i = 0, 2 do
          pcall(peripheral.call, n, "playNote", "bell", 1, 8 + i * 4)
          sleep(0.2)
        end
        if P.yes("Did the sound come from this table's speaker? (" .. n .. ")") then return n end
      end
    end
    print(found and "Those are all the free speakers." or "No free speaker found.")
    if not P.yes("Look again? (no = play without sound)") then return nil end
  end
end

-- devices used by the other tables on this computer
local function takenBy(tables, except)
  local taken = {}
  for _, t in ipairs(tables) do
    if t ~= except then
      for _, s in ipairs(t.seats) do taken[s.monitor], taken[s.drive] = true, true end
      if t.display then taken[t.display] = true end
      if t.speaker then taken[t.speaker] = true end
    end
  end
  return taken
end

-- Ask which slot machine to use; returns its ID, or nil if none was chosen.
-- Only tables that use slots load their code: other packages don't have it.
local function pickMachine(t)
  local S = require("casino.games." .. t.game)
  local ids, labels = S.installed(), {}
  for i, id in ipairs(ids) do
    local m = S.load(id)
    labels[i] = ("%s: %s"):format(m.name, m.about or "")
  end
  print("Which machine?")
  local n = P.choose("Number (blank = cancel)", labels)
  return n and ids[n]
end

-- ask for a table's seats, display and speaker; returns true when done
local function devices(tables, t)
  local taken = takenBy(tables, t)
  local max = MAX_SEATS[t.game]
  local n = max == 1 and 1 or nil
  while not n or n < 1 or n > max do
    n = P.number(("How many seats (1 to %d)"):format(max), #(t.seats or {}) > 0 and #t.seats or 1)
  end
  local seats = {}
  for i = 1, n do
    print()
    local where = max == 1 and title(t) or ("%s seat %d"):format(title(t), i)
    local mon = D.monitor(where, taken)
    if not mon then return false end
    taken[mon] = true
    local drive = D.drive(where, taken)
    if not drive then return false end
    taken[drive] = true
    seats[i] = { monitor = mon, drive = drive }
  end
  print()
  local display
  if max > 1 and P.yes("Does it have a shared display (4x3 or larger)?") then
    display = D.monitor(title(t) .. " display", taken)
    if not display then return false end
  end
  print()
  local speaker = P.yes("Does it have a speaker?") and pickSpeaker(taken) or nil
  t.seats, t.display, t.speaker = seats, display, speaker
  return true
end

local function add(node)
  local have, titles = {}, {}
  for _, g in ipairs(GAMES) do
    if fs.exists("/casino/play/" .. g[1] .. ".lua") then
      have[#have + 1] = g[1]
      titles[#titles + 1] = g[2]
    end
  end
  local pick = #have == 1 and 1 or P.choose("Which game?", titles)
  if not pick then return end
  local t = { game = have[pick] }
  print("Adding: " .. titles[pick])
  if t.game == "slots" then
    t.machine = pickMachine(t)
    if not t.machine then return end
  end
  while not t.name do
    local s = P.ask("Table name, such as Roulette 1 (blank = cancel)")
    if not s or s == "" then return end
    local used = false
    for _, o in ipairs(node.tables) do used = used or o.name == s or title(o) == s end
    if used then printError("That name is used here, or was before a rename.")
    elseif #s > 24 or s:find("[^%w %-_#']") then printError("Use up to 24 letters, numbers, spaces and - _ # '")
    else t.name = s end
  end
  if t.game == "roulette" then t.double = P.yes("Use a double-zero wheel? (worse odds for players)") end
  if devices(node.tables, t) then
    -- IDs are never reused, so an old table's records can't mix with a new one's
    node.lastTable = (node.lastTable or 0) + 1
    t.id = node.lastTable
    node.tables[#node.tables + 1] = t
    print("Added " .. t.name .. ".")
  end
end

return function(node, fromBank)
  settings = type(fromBank) == "table" and fromBank or {}
  node.tables = node.tables or {}
  while true do
    P.title("Tables on this computer")
    print("To rename a table, press T at the bank.\n")
    local labels = {}
    for i, t in ipairs(node.tables) do
      labels[i] = ("%s (%s, %s%s%s)"):format(title(t), t.game, t.machine or #t.seats .. " seats",
        t.display and ", display" or "", t.speaker and ", speaker" or "")
    end
    labels[#labels + 1] = "Add a table"
    labels[#labels + 1] = "Finish"
    local n = P.choose("Choose", labels)
    local t = n and node.tables[n]
    if n == #labels then
      if #node.tables > 0 then return true end
      if P.yes("There are no tables yet. Stop setup?") then return false end
    elseif n == #labels - 1 then
      add(node)
      P.pause()
    elseif t then
      if busy(t) then
        printError("This table still has bets or payments to finish. Close it at the bank, start the casino and let them finish first.")
      else
        local what = { "Change its devices", "Remove it" }
        if t.game == "slots" then what[3] = "Change which machine it is" end
        local k = P.choose("Choose (blank = back)", what)
        if k == 1 then
          if devices(node.tables, t) then print("Changed.") end
        elseif k == 2 and P.yes("Remove " .. title(t) .. "?") then
          table.remove(node.tables, n)
        elseif k == 3 then
          local id = pickMachine(t)
          if id then
            t.machine = id
            print("Changed.")
          end
        end
      end
      P.pause()
    end
  end
end
