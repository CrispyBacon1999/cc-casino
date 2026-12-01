-- ATM screen and tasks.
local Screen = require("casino.lib.ui")
local Card = require("casino.lib.card")
local Cashier = require("casino.atm.cashier")
local Cards = require("casino.atm.cards")
local Net = require("casino.lib.net")
local Sched = require("casino.lib.sched")
local Conf = require("casino.lib.conf")
local Updater = require("casino.lib.updater")

local Atm = {}

-- dark navy with gold; the digits are the palette slots used below
local PALETTE = { ["0"] = 0xF4F1E8, ["1"] = 0xD9A441, ["4"] = 0xFFD877, ["5"] = 0x4FC37A, ["7"] = 0x2A3550,
  ["8"] = 0x9AA7C2, ["9"] = 0x3D7BD9, ["e"] = 0xE0564F, ["f"] = 0x0E1526 }
local BG, PANEL, TEXT, DIM, GOLD, BRIGHT, GREEN, RED, BLUE = "f", "7", "0", "8", "1", "4", "5", "e", "9"

-- buttons that start something, so they're blocked before an update
local STARTS = { activate = true, newcard = true, deposit = true, cashout = true, pay = true }

local function commas(n)
  local s = ("%d"):format(n)
  local k
  repeat s, k = s:gsub("^(%-?%d+)(%d%d%d)", "%1,%2") until k == 0
  return s
end

-- 10000 -> "10k", so big steps fit on their buttons
local function short(n)
  if n >= 1e6 and n % 1e6 == 0 then return ("%dM"):format(n / 1e6) end
  if n >= 1e4 and n % 1e3 == 0 then return ("%dk"):format(n / 1e3) end
  return ("%d"):format(n)
end

function Atm.run(node)
  local cfg = Conf.load()
  local dev = node.atm
  local client = Net.client({ bank = node.bank, key = node.key, path = "/casino_data/outbox.dat" })
  local cashier = Cashier.new({ path = "/casino_data/atm.dat", tray = dev.tray, staging = dev.staging,
    vault = dev.vault, currency = cfg.currency, client = client })
  local cards = dev.cards and Cards.new({ chest = dev.cards, drive = dev.drive, client = client,
    money = function(tag, op) return cashier:money(tag, op) end })
  local screen = Screen.new(dev.monitor, { palette = PALETTE, minW = 36, minH = 24 })

  local card, cardErr, account     -- account: the bank's latest reply for this card
  local page, entry, message = "home", 0, nil
  local tray, trayOther, stock     -- latest readings from the watch task
  local quote, quotePick = 0, {}
  local making = false             -- true while making a free card
  local cardsLeft, cardNote        -- the card chest, from the watch task
  local busy, job = true, nil      -- busy until any unfinished transaction is done

  local draining = false           -- true before an update: nothing new can start
  local touchedAt = -math.huge     -- the last touch, or when the card changed
  local LEFT = 60                  -- seconds without a touch before a card counts as forgotten

  local function redraw() os.queueEvent("casino_atm") end

  ---------------------------------------------------------------- drawing

  local function draw()
    if not screen:ready() then return end
    local c, w, h = screen.canvas, screen.w, screen.h
    screen:clear(BG)
    c:fill(1, 1, w, 3, PANEL)
    c:text(3, 2, "CASINO ATM", BRIGHT, PANEL)
    local link = client:online()
    c:text(w - (link and 7 or 12), 2, link and "ONLINE" or "BANK OFFLINE", link and GREEN or RED, PANEL)
    c:fill(1, 4, w, 1, BG, "\140", GOLD)

    local function say(y, s, col) c:center(1, y, w, s, col or TEXT, BG) end
    local function wrapped(y, s, col)
      for _, line in ipairs(require("cc.strings").wrap(s, w - 4)) do say(y, line, col); y = y + 1 end
      return y
    end
    local function button(id, x, y, bw, bh, label, bg, off, sub)
      screen:button({ id = id, x = x, y = y, w = bw, h = bh, label = label, sub = sub, off = off,
        bg = off and PANEL or bg, fg = off and DIM or (bg == PANEL and TEXT or BG) })
    end
    local full = w - 4
    local half = math.floor((full - 2) / 2)

    if busy and making then
      say(8, "MAKING YOUR CARD", BRIGHT)
      wrapped(11, cashier.status or "Please wait.", TEXT)
      say(14, "Don't touch the drive.")
      say(17, "Your card will stay in the", DIM)
      say(18, "drive, ready to use.", DIM)
    elseif busy then
      say(10, "PLEASE WAIT", BRIGHT)
      wrapped(12, cashier.status or "Working...", TEXT)
      say(17, "You can take your card out.", DIM)
    elseif message and message.card and card and card.id == message.card.id then
      say(6, "YOUR CARD IS READY", GREEN)
      say(7, "Card #" .. card.num, BRIGHT)
      say(9, "It's in the drive, ready to use.")
      say(11, "Eject it before you leave!", BRIGHT)
      say(13, "No PIN: anyone holding this", DIM)
      say(14, "card can spend its credits.", DIM)
      button("ok", 3, 16, full, 3, "ADD CREDITS", GOLD)
      button("eject", 3, 20, full, 3, "EJECT CARD", PANEL)
    elseif message then
      say(9, message.ok and "DONE" or "SORRY", message.ok and GREEN or RED)
      wrapped(11, message.msg, TEXT)
      button("ok", 3, h - 4, full, 3, "OK", GOLD)
    elseif draining then
      say(9, "UPDATING", BRIGHT)
      say(11, "Back in a minute.")
      say(14, "Your credits are safe.", DIM)
      if card or cardErr then
        say(15, "You can take your card out.", DIM)
        button("eject", 3, h - 4, full, 3, "EJECT CARD", PANEL)
      end
    elseif not card and not cardErr and cards then
      say(7, "Insert your card", BRIGHT)
      say(9, "Put your casino card")
      say(10, "in the drive.")
      if cardsLeft and cardsLeft > 0 then
        local wait = cards:wait()
        say(14, "New here?", BRIGHT)
        say(15, "Get a card, ready to use.", DIM)
        button("newcard", 3, h - 6, full, 5, wait > 0 and "NEXT CARD IN " .. wait .. "s" or "GET A FREE CARD", GOLD,
          not link and "The bank is offline" or wait > 0 and "Please wait for the next card" or nil)
      else
        say(14, "Need a card?", BRIGHT)
        say(15, "You can also use your own", DIM)
        say(16, "blank floppy.", DIM)
        button("newcard", 3, h - 6, full, 5, cardsLeft and not cards.fault and "OUT OF CARDS" or "CARDS UNAVAILABLE", GOLD,
          "Please tell an admin")
      end
    elseif not card then
      say(10, cardErr or "Insert your card", cardErr and RED or BRIGHT)
      wrapped(12, cardErr and "Use a floppy disk as your card." or "Put your casino card, or any blank floppy to get a new one, in the drive.", DIM)
    elseif not account then
      say(11, link and "Reading card..." or "Waiting for the bank...", TEXT)
      button("eject", 3, h - 4, full, 3, "EJECT CARD", PANEL)
    elseif account.err == "unknown card" then
      say(8, "New card #" .. card.num, BRIGHT)
      wrapped(10, "Activate it to open an account. There's no PIN: anyone holding this card can spend its credits.", TEXT)
      button("activate", 3, h - 8, full, 3, "ACTIVATE CARD", GOLD)
      button("eject", 3, h - 4, full, 3, "EJECT CARD", PANEL)
    elseif account.frozen then
      say(10, "This card is blocked", RED)
      say(12, "Please see an admin.", TEXT)
      button("eject", 3, h - 4, full, 3, "EJECT CARD", PANEL)
    else
      say(6, "#" .. card.num .. (account.name ~= "" and "  " .. account.name or ""), DIM)
      say(7, commas(account.bal) .. " credits", BRIGHT)
      if page == "home" then
        say(9, tray and "In the tray: " .. commas(tray) .. " credits" or "Can't reach the tray", tray and TEXT or RED)
        if trayOther then say(10, "Some items aren't accepted", DIM) end
        button("deposit", 3, 12, full, 3, "DEPOSIT", GREEN, not tray and "Can't reach the tray" or tray == 0 and "Put items in the tray first" or nil,
          tray and tray > 0 and "+" .. commas(tray) or nil)
        button("cashout", 3, 16, full, 3, "CASH OUT", GOLD, account.bal == 0 and "There are no credits on this card" or nil)
        button("eject", 3, 20, full, 3, "EJECT CARD", PANEL)
        c:center(1, h, w, "Eject your card before you leave", BRIGHT, BG) -- messages cover this
      else
        say(9, "Cash out: " .. commas(entry), TEXT)
        local note, col = " ", DIM
        local poor = account.bal < cashier.minimum
        local low = (poor or entry > 0 and entry < cashier.minimum) and "The minimum cash-out is " .. commas(cashier.minimum)
        if not stock then note, col = "Can't reach the vault", RED
        elseif low then note, col = low, RED
        elseif entry == 0 and cashier.unit > 1 then note = "Cash out in multiples of " .. commas(cashier.unit)
        elseif entry > 0 and quote == 0 then note, col = "Not enough items in stock", RED
        elseif quote < entry then note, col = "Closest we can pay: " .. commas(quote), BRIGHT end
        say(10, note, col)
        local steps = { 1, 10, 100, 1000 }
        local bw = math.floor((full - 3) / 4)
        for i, step in ipairs(steps) do
          local n = step * cashier.unit
          button("add" .. n, 3 + (i - 1) * (bw + 1), 12, bw, 3, "+" .. short(n), BLUE, entry + n > account.bal and "That's more than your balance" or nil)
        end
        button("max", 3, 16, half, 3, "MAX", BLUE, poor and low or nil)
        button("clear", 5 + half, 16, half, 3, "CLEAR", PANEL)
        button("back", 3, 20, half, 3, "BACK", PANEL)
        button("pay", 5 + half, 20, half, 3, quote > 0 and "PAY " .. commas(quote) or "PAY", GOLD,
          quote == 0 and (low or entry == 0 and "Choose an amount first" or "Not enough items in stock") or nil)
      end
    end
    if client.fault then
      c:fill(1, h, w, 1, BG)
      c:center(1, h, w, client.fault, RED, BG)
    end
    if screen.toast then
      c:fill(1, h, w, 1, RED)
      c:center(1, h, w, screen.toast, TEXT, RED)
    end
    screen:flush()
  end

  local function updateQuote()
    quote, quotePick = 0, {}
    if stock and account and account.bal and page == "amount" then
      entry = cashier:whole(math.min(entry, account.bal))
      if entry > 0 then quote, quotePick = cashier:plan(entry, stock) end
    end
  end

  ---------------------------------------------------------------- tasks

  local function readCard()
    local was = card and card.id
    card, cardErr = Card.read(dev.drive)
    if (card and card.id) ~= was then
      account, page, entry = nil, "home", 0
      touchedAt = os.clock()
      if not busy then message = nil end
      os.queueEvent("casino_card")
    end
    redraw()
  end

  -- balance lookups, in their own task so the screen never waits for them
  local function lookups()
    while true do
      local c = card
      if c and not busy then
        local r = client:call({ op = "balance", acct = c.id })
        if card and card.id == c.id and r and not busy then
          if r.ok or r.err == "unknown card" then account = r end
          updateQuote()
        end
        redraw()
      end
      local timer = os.startTimer(account and 5 or 1)
      local ev, id
      repeat ev, id = os.pullEvent() until ev == "casino_card" or ev == "timer" and id == timer
      os.cancelTimer(timer)
    end
  end

  -- inventory readings; these calls wait, so they get their own task too
  local function watch()
    local waiting = false -- so the countdown is drawn once more when it ends
    while true do
      if not busy then
        local v, other = cashier:trayValue()
        local s = cashier:stock()
        if v ~= tray or other ~= trayOther then tray, trayOther = v, other; redraw() end
        stock = s
        if cards then
          local left, note = cards:status()
          if left ~= cardsLeft or note ~= cardNote or cards:wait() > 0 or waiting then redraw() end
          cardsLeft, cardNote, waiting = left, note, cards:wait() > 0
        end
      end
      sleep(1)
    end
  end

  local updater = Updater.new({
    drain = function(on) draining = on; redraw() end,
    safe = function()
      -- when it isn't busy, staging is empty and nothing is unfinished
      if busy or job or cashier.st.tx then return false, "a transaction isn't finished" end
      if card and os.clock() - touchedAt < LEFT then return false, "someone is using it" end
      return client:idle()
    end })

  local function hello()
    while true do
      local list = {}
      for item, count in pairs(stock or {}) do list[#list + 1] = { item = item, count = count } end
      table.sort(list, function(a, b) return a.item < b.item end)
      local r = client:call({ op = "hello", update = updater:report(), stock = #list > 0 and list or nil, version = dofile("/casino/version.lua"),
        note = busy and cashier.status or (not stock and "Can't reach the vault")
          or #list > 0 and cardNote or nil }) -- an empty vault is the bigger problem
      if r then updater:reply(r) end
      redraw()
      sleep(5)
    end
  end

  -- the only task that moves items; one transaction at a time
  local function worker()
    if cashier.st.tx then message = cashier:resume() end
    while true do
      cashier:waitForEmptyStaging()
      busy, account = false, nil
      os.queueEvent("casino_card")
      redraw()
      while not job do os.pullEvent("casino_job") end
      local j = job
      job = nil
      message = j()
      making = false
    end
  end

  local function start(fn)
    if busy then return end
    busy, message, job = true, nil, fn
    os.queueEvent("casino_job")
  end

  local function touched(id)
    local acct = card and card.id
    if id == "ok" then message = nil
    elseif id == "eject" then Card.eject(dev.drive)
    elseif id == "cashout" then page, entry = "amount", 0
    elseif id == "back" then page = "home"
    elseif id == "clear" then entry = 0
    elseif id == "max" then entry = cashier:whole(account.bal)
    elseif id:find("^add") then entry = entry + tonumber(id:sub(4))
    elseif id == "activate" then
      local c = card
      start(function()
        cashier:say("Activating your card...")
        local tag = "open" .. c.id
        local r = cashier:money(tag, { op = "openAccount", acct = c.id })
        client:ack(tag)
        if r.ok then Card.setLabel(dev.drive, c) end
        return { ok = r.ok, msg = r.ok and "Card #" .. c.num .. " is ready to use" or tostring(r.err) }
      end)
    elseif id == "newcard" then
      making = true
      start(function() return cards:make() end)
    elseif id == "deposit" then
      start(function() return cashier:deposit(acct) end)
    elseif id == "pay" then
      local amount, pick = quote, quotePick
      page = "home"
      start(function() return cashier:cashout(acct, amount, pick) end)
    end
    updateQuote()
  end

  local function ui()
    local toastTimer
    local dirty = true
    readCard()
    while true do
      if dirty then draw() end
      -- every event is handled here, so a touch is never missed
      local ev, a, b, c = os.pullEvent()
      dirty = true
      if ev == "monitor_touch" and a == dev.monitor then
        local hit = screen:ready() and not busy and screen:hit(b, c)
        if hit then
          -- check the card again: it may have been swapped a moment ago
          local now = Card.read(dev.drive)
          touchedAt = os.clock()
          if hit.id ~= "ok" and (now and now.id) ~= (card and card.id) then
            readCard()
          elseif hit.off or draining and STARTS[hit.id] then
            screen.toast = hit.off or "Updating. Back in a minute."
            toastTimer = os.startTimer(2)
          else
            screen.toast = nil
            touched(hit.id)
          end
        end
      elseif a == dev.drive and (ev == "disk" or ev == "disk_eject" or ev == "peripheral" or ev == "peripheral_detach") then
        readCard()
      elseif ev == "timer" and a == toastTimer then
        screen.toast = nil
      elseif ev ~= "casino_atm" then
        dirty = screen:event(ev, a)
      end
    end
  end

  local function localMenu()
    while true do
      term.setBackgroundColor(colors.black)
      term.setTextColor(colors.white)
      term.clear()
      term.setCursorPos(1, 1)
      print("Casino ATM  (computer " .. os.getComputerID() .. ")")
      print("Bank: " .. (client:online() and "online" or "offline"))
      print("Status: " .. (cashier.status or (busy and "working" or "ready")))
      print("\nPress Q to stop.")
      local timer = os.startTimer(2)
      local ev, v
      repeat ev, v = os.pullEvent() until ev == "char" or ev == "timer" and v == timer
      os.cancelTimer(timer)
      if ev == "char" and v:lower() == "q" then Sched.stop() return end
    end
  end

  Net.openModem()
  Sched.spawn("receiver", function() client:receiver() end)
  Sched.spawn("sender", function() client:sender() end)
  Sched.spawn("ui", ui)
  Sched.spawn("lookups", lookups)
  Sched.spawn("watch", watch)
  Sched.spawn("hello", hello)
  Sched.spawn("worker", worker)
  Sched.spawn("updater", function() updater:run() end)
  if cards then Sched.spawn("cards", function() cards:watch() end) end
  Sched.spawn("menu", localMenu)
  Sched.run()
end

return Atm
