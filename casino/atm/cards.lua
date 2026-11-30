-- Free cards: moves a blank floppy from a locked chest into the ATM's drive
-- and opens its account. The new card stays in the drive.
--
-- Nothing here needs to be saved. After a crash the floppy is either still in
-- the chest, or in the drive, where the ATM offers to activate it as usual.
local Card = require("casino.lib.card")

local Cards = {}
Cards.__index = Cards

Cards.ITEM = "computercraft:disk"
Cards.WAIT = 30 -- seconds between cards
Cards.LOW = 5   -- tell the bank when this few are left

-- o: chest, drive (peripheral names), client, money(tag, op)
function Cards.new(o)
  local self = setmetatable(o, Cards)
  self.ejects = 0   -- how often a disk has left the drive
  self.used = {}    -- floppies in the chest that turned out not to be blank
  self.readyAt = 0
  return self
end

-- task: notice when someone takes a disk out
function Cards:watch()
  while true do
    local _, name = os.pullEvent("disk_eject")
    if name == self.drive then self.ejects = self.ejects + 1 end
  end
end

-- A floppy's ID and label change this hash, so it tells used floppies apart.
-- Blank ones can share a hash, and dyed ones have one too, so a hash alone
-- doesn't mean a floppy was used.
local function mark(slot, item) return item.nbt or "slot" .. slot end

-- slots that may hold blank floppies, and how many used ones were found
-- (nil if the chest can't be read)
function Cards:slots()
  local ok, list = pcall(peripheral.call, self.chest, "list")
  if not ok or type(list) ~= "table" then return nil end
  local out, used = {}, 0
  for slot, item in pairs(list) do
    if item.name == Cards.ITEM then
      if self.used[mark(slot, item)] then used = used + 1 else out[#out + 1] = slot end
    end
  end
  table.sort(out)
  return out, used
end

-- For the screen and the bank: floppies left (nil if the chest can't be read)
-- and a warning for admins, if there is one.
function Cards:status()
  if self.fault then return 0, self.fault end
  local slots, used = self:slots()
  if not slots then return nil, "Can't reach the card chest" end
  if used > 0 then return #slots, "Remove used floppies from the card chest" end
  if #slots == 0 then return 0, "Out of blank cards" end
  if #slots <= Cards.LOW then return #slots, ("Only %d blank card%s left"):format(#slots, #slots == 1 and "" or "s") end
  return #slots
end

-- seconds until the next card
function Cards:wait() return math.max(0, math.ceil(self.readyAt - os.clock())) end

-- what's in the drive: { id, label, path }; nil if it's empty or can't be read
local function inDrive(drive)
  local ok, d = pcall(function()
    if not peripheral.call(drive, "isDiskPresent") then return nil end
    return { id = peripheral.call(drive, "getDiskID"), label = peripheral.call(drive, "getDiskLabel"),
      path = peripheral.call(drive, "getMountPath") }
  end)
  return ok and d or nil
end

local function empty(drive)
  local ok, present = pcall(peripheral.call, drive, "isDiskPresent")
  return ok and present == false
end

local function load(chest, drive, slot)
  local ok, n = pcall(peripheral.call, chest, "pushItems", drive, slot, 1)
  return ok and n == 1
end

local function unload(chest, drive, slot)
  local ok, n = pcall(peripheral.call, chest, "pullItems", drive, 1, 1, slot)
  return ok and n == 1
end

-- wait for the floppy that was just loaded to get its ID
local function waitForId(drive)
  for _ = 1, 20 do
    local d = inDrive(drive)
    if d and type(d.id) == "number" and d.path then return d end
    sleep(0.1)
  end
  return inDrive(drive)
end

-- true if the same floppy has been in the drive since it was loaded
function Cards:same(d, ejects)
  sleep(0.1) -- let watch() see any disk that was just taken out
  local now = inDrive(self.drive)
  return now ~= nil and now.id == d.id and self.ejects == ejects
end

-- Put the floppy back in the chest, but only if nobody swapped it: a player's
-- own card must never end up in there. Returns true if it's back.
function Cards:giveBack(d, ejects, slot)
  if not self:same(d, ejects) then return false end
  if not unload(self.chest, self.drive, slot) then
    self.fault = "Can't return a floppy to the card chest"
    return false
  end
  self.readyAt = 0
  sleep(0.2) -- that was us, not a player
  return true
end

-- Only file names are checked; files are never read or run.
local function blank(d)
  if type(d.id) ~= "number" or not d.path or (d.label and d.label ~= "") then return false end
  local ok, files = pcall(fs.list, d.path)
  return ok and #files == 0
end

-- Make a card. Returns { ok, msg, card }; on success, card is the new card.
function Cards:make()
  local function sorry(msg) return { ok = false, msg = msg } end
  if self:wait() > 0 then return sorry("Please wait a moment for the next card") end
  if not self.client:online() then return sorry("The bank is offline. Please try again later") end
  local slots = not self.fault and self:slots()
  if not slots then return sorry("Can't get a card right now. Please tell an admin") end

  for _, slot in ipairs(slots) do
    if not empty(self.drive) then return sorry("The drive is in use. Take the disk out first") end
    local ejects = self.ejects
    if not load(self.chest, self.drive, slot) then
      return sorry(empty(self.drive) and "Couldn't load a card. Please tell an admin"
        or "The drive is in use. Take the disk out first")
    end
    -- starts now, so taking the floppy out early doesn't skip the wait
    self.readyAt = os.clock() + Cards.WAIT

    local d = waitForId(self.drive)
    if not d or not self:same(d, ejects) then
      return sorry("The floppy was taken out too soon. Put it back in to activate it")
    end
    local ok = blank(d)
    if ok then
      -- a floppy with an account is somebody's card
      local acct, reply = ("d%d"):format(d.id), nil
      for _ = 1, 3 do
        reply = reply or self.client:call({ op = "balance", acct = acct })
      end
      if not reply then
        self:giveBack(d, ejects, slot)
        return sorry("The bank isn't answering. Please try again later")
      end
      ok = reply.err == "unknown card"
    end

    if ok then
      if not self:same(d, ejects) then
        return sorry("The floppy was taken out too soon. Put it back in to activate it")
      end
      local card = { id = ("d%d"):format(d.id), num = d.id }
      local tag = "open" .. card.id
      local r = self.money(tag, { op = "openAccount", acct = card.id })
      self.client:ack(tag)
      if not r.ok then return sorry("Not activated: " .. tostring(r.err)) end
      Card.setLabel(self.drive, card) -- does nothing if it was taken out
      return { ok = true, msg = "Card #" .. card.num .. " is ready to use", card = card }
    end

    -- Not blank, so it shouldn't have been in the chest. Skip it from now on.
    if not self:giveBack(d, ejects, slot) then
      return sorry("Can't get a card right now. Please tell an admin")
    end
    local listed, list = pcall(peripheral.call, self.chest, "list")
    local item = listed and list[slot]
    if not item then return sorry("Can't get a card right now. Please tell an admin") end
    self.used[mark(slot, item)] = true
  end
  return sorry("Out of cards. Please tell an admin")
end

-- For setup: move a floppy to the drive and back. Returns true, or false and
-- what went wrong.
function Cards.test(chest, drive)
  if not empty(drive) then return false, "The drive must be empty." end
  local slots = Cards.new({ chest = chest, drive = drive }):slots()
  if not slots then return false, "Can't read that chest." end
  if #slots == 0 then return false, "Put at least one blank floppy in the chest." end
  if not load(chest, drive, slots[1]) then
    return false, "The chest couldn't put a floppy in the drive. Check they're on the same wired network, with their modems on."
  end
  local d = waitForId(drive)
  local back = unload(chest, drive, slots[1])
  if not back then return false, "The floppy couldn't be moved back. Take it out of the drive." end
  if not d or type(d.id) ~= "number" then return false, "The drive couldn't read the floppy." end
  return true
end

return Cards
