-- The bank's Updates page: see every computer's build, then approve, watch or
-- stop an update. rollout.lua does the work, and carries on when this is closed.
local P = require("casino.lib.prompt")

local Updates = {}

local R, L, S, audit

local function at(x, y, text, col)
  local w = term.getSize()
  term.setCursorPos(x, y)
  term.setTextColor(col or colors.white)
  term.write(tostring(text):sub(1, math.max(0, w - x + 1)))
end

local function heading(text)
  term.setBackgroundColor(colors.black)
  term.clear()
  at(2, 1, text, colors.yellow)
end

local function log(op, fields)
  local o = { op = op, at = os.epoch("utc") }
  for k, v in pairs(fields or {}) do o[k] = v end
  audit({ ok = true, op = o })
end

local function nameOf(id)
  if id == "bank" then return "Bank" end
  local n = L.s.nodes[id]
  return n and n.name or "Computer " .. tostring(id)
end

-- Text that fits on some lines, starting at y. Returns the next free line.
local function wrapped(y, lines, text, col)
  local w = term.getSize()
  for i, line in ipairs(require("cc.strings").wrap(text, w - 2)) do
    if i > lines then break end
    at(2, y, line, col)
    y = y + 1
  end
  return y
end

local function names(list)
  local out = {}
  for i, id in ipairs(list) do out[i] = nameOf(id) end
  return table.concat(out, ", ")
end

---------------------------------------------------------------- what to show

-- A rollout that needs watching, or nil. A finished one shows the normal page.
local function current()
  local r = R.st.rollout
  return r and r.step ~= "done" and r or nil
end

local function has(list, x)
  for _, v in ipairs(list) do if v == x then return true end end
  return false
end

-- one computer's build, status and color
local function status(id)
  local u, r = R:info(id), current()
  local seen = S.seen[id]
  local build = u and (u.build == 0 and "local" or tostring(u.build))
    or seen and seen.version ~= "" and seen.version or "?"
  local own = id ~= "bank" and R.st.nodes[id]
  local function out(text, col) return build, own and text .. " (" .. own .. ")" or text, col end

  if R:needsVisit(id) then return out("needs a visit", colors.red) end
  if not R:online(id) then return out("offline", colors.orange) end
  if u and u.state == "trial" then return out("checking it works", colors.yellow) end
  if r and (id == "bank" and r.bank or has(r.targets, id)) then
    if R:updated(id) then
      if r.step == "check" and id == r.first then return out("updated: check it", colors.lime) end
      return out("updated", colors.lime)
    end
    if R:failure(id) then return out(u.undone and "undone" or "failed", colors.red) end
    if u and u.target == r.build and u.try == r.try then
      local text = ({ downloading = "downloading", ready = "ready", waiting = "waiting for play",
        restarting = "restarting" })[u.state]
      if text == "ready" and r.step == "bank" and not r.stopped and not r.paused and id ~= "bank" and u.held then text = "paused" end
      if text then return out(text, text ~= "ready" and colors.yellow or nil) end
    end
    return out("waiting", colors.lightGray)
  end
  local e = R.channels[R:channelOf(id)]
  if not u or not e then return out("no build known", colors.lightGray) end
  if u.build == e.build then return out("up to date", colors.lime) end
  if u.build > e.build then return out("newer build", colors.orange) end
  return out("update ready", colors.yellow)
end

-- for the bank's overview: text and color
function Updates.summary(rollout)
  local r = rollout.st.rollout
  if r and r.step ~= "done" then
    if r.stopped then return "STOPPED - press U", colors.red end
    if r.paused then return "paused", colors.orange end
    if r.step == "check" then return "check " .. nameOf(r.first) .. ", then U", colors.lime end
    return "updating to build " .. r.build, colors.yellow
  end
  if rollout.updater.status == "trial" then return "checking the new build", colors.yellow end
  for _, channel in ipairs(rollout.CHANNELS) do
    local why, p = rollout:plan(channel)
    if not why and not p.older then return "build " .. p.entry.build .. " is ready", colors.yellow end
  end
  if rollout.checkErr then return "can't reach GitHub", colors.orange end
  if not rollout.checkedAt then return "checking..." end
  if not rollout.channels[rollout.st.channel] then return "no " .. rollout.st.channel .. " build yet", colors.lightGray end
  return "nothing to update"
end

---------------------------------------------------------------- drawing

-- The list of computers. Returns how many pages it has.
local function list(y, last, page)
  at(2, y, "Computer", colors.lightGray)
  at(22, y, "Build", colors.lightGray)
  at(29, y, "Status", colors.lightGray)
  local ids = { "bank" }
  local r = current()
  if r and r.first then ids[2] = r.first end
  for _, id in ipairs(R:nodes()) do
    if not has(ids, id) then ids[#ids + 1] = id end
  end
  local rows = math.max(1, last - y)
  local pages = math.ceil(#ids / rows)
  page = math.min(page, pages)
  for i = 1, rows do
    local id = ids[(page - 1) * rows + i]
    if id then
      local build, text, col = status(id)
      at(2, y + i, (id == "bank" and "Bank" or ("%-2s %s"):format(id, nameOf(id))):sub(1, 19))
      at(22, y + i, build:sub(1, 6))
      at(29, y + i, text, col)
    end
  end
  return pages
end

local function ago()
  if R.checking or not R.checkedAt then return "checking..." end
  local min = math.floor((os.clock() - R.checkedAt) / 60)
  return min < 1 and "checked just now" or ("checked %d min ago"):format(min)
end

local function title(s) return s:sub(1, 1):upper() .. s:sub(2) end

-- Each page's drawing returns the keys it offers, and the number of list pages.
local function drawHome(page)
  local _, h = term.getSize()
  heading("UPDATES")
  local channel = R.st.channel
  local e = R.channels[channel]
  at(2, 3, title(channel), colors.lightGray)
  at(12, 3, e and ("%s, build %d"):format(e.version, e.build) or "no build yet", e and colors.lime or colors.lightGray)
  at(34, 3, ago(), colors.lightGray)
  if R.checkErr then at(2, 4, "Can't check GitHub: " .. R.checkErr, colors.orange) end
  local pages = list(5, h - 4, page)
  at(2, h - 2, "Players aren't interrupted until you approve it.", colors.lightGray)
  at(2, h, "[U]pdate  [C]heck now  c[H]annel  [B]ack", colors.yellow)
  return "uchb", pages
end

local function drawRollout(r, page)
  local _, h = term.getSize()
  local y, keysText, allowed = 5, nil, nil
  local note
  if r.stopped then
    heading("UPDATE STOPPED")
    y = wrapped(3, 3, r.stopped .. ".", colors.red)
    local id = r.step == "bank" and "bank" or r.current or r.first
    local u = id and R:info(id)
    if u and u.undone and R:failure(id) then
      at(2, y, "Its old build is back and running.")
      y = y + 1
    end
    y = y + 1
    note = { "No other computers will update. Retry tries", ("build %d again, even if a newer one is out."):format(r.build) }
    keysText, allowed = "[R]etry  ca[N]cel  [B]ack", "rnb"
  else
    heading(("UPDATING TO %s (BUILD %d)"):format(r.version, r.build))
    local text, col = nil, colors.yellow
    local skip = false
    if r.paused then
      text, col = "Paused. Nothing else will update.", colors.orange
    elseif r.step == "prepare" then
      text = "Downloading. Play goes on."
    elseif r.step == "bank" then
      if R.updater.build == r.build then
        text = "Checking that the bank's new build works."
      else
        local waiting = R:notPaused()
        skip = #waiting > 0
        text = skip and "Pausing: " .. names(waiting) or "Restarting the bank."
      end
    elseif r.step == "first" then
      text = r.first and "Updating " .. nameOf(r.first) .. "." or "Waiting for a computer to come online."
    elseif r.step == "check" then
      text, col = "Check " .. nameOf(r.first) .. ", then press C to continue.", colors.lime
      local n = L.s.nodes[r.first]
      note = { n and n.role == "atm" and "Make a deposit and a cash-out there first."
        or "Play a round at " .. nameOf(r.first) .. " before continuing." }
    elseif r.current then
      text = "Updating " .. nameOf(r.current) .. "."
    elseif R:pickFirst(R:left()) then
      text = "Starting the next one."
    else
      text = "Waiting for offline computers."
      note = { "They update when they're back. Or cancel", "this, and update them another time." }
    end
    at(2, 3, text, col)
    allowed = "nb"
    keysText = "ca[N]cel  [B]ack"
    if r.paused then
      keysText, allowed = "[R]esume  " .. keysText, "r" .. allowed
    else
      keysText, allowed = "[P]ause  " .. keysText, "p" .. allowed
      if r.step == "check" then keysText, allowed = "[C]ontinue  " .. keysText, "c" .. allowed end
      if skip then keysText, allowed = "[S]kip waiting  " .. keysText, "s" .. allowed end
    end
  end
  local notes = note and #note or 0
  local pages = list(y, h - 2 - notes, page)
  for i, line in ipairs(note or {}) do at(2, h - 2 - notes + i, line, colors.lightGray) end
  at(2, h, keysText, colors.yellow)
  return allowed, pages
end

---------------------------------------------------------------- choices

local function say(text, bad)
  P.title("Updates")
  if bad then printError(text) else print(text) end
  P.pause()
end

-- Show exactly what would happen, and ask. Uses the build it shows, even if
-- the channel changes meanwhile: rollout.lua refuses to start a different one.
local function approve(channel)
  local first
  while true do
    local why, p = R:plan(channel, first)
    if why then return say(why .. ".", true) end
    local e = p.entry
    local _, h = term.getSize()
    heading(("UPDATE TO %s (BUILD %d)?"):format(e.version, e.build))
    at(2, 3, "Channel", colors.lightGray)
    at(16, 3, channel)
    at(2, 4, "SHA-256", colors.lightGray)
    at(16, 4, ("%s %s ... %s"):format(e.sha256:sub(1, 4), e.sha256:sub(5, 8), e.sha256:sub(-4)))
    at(2, 5, "Can be undone", colors.lightGray)
    at(16, 5, p.undo, p.undo == "yes" and colors.lime or p.undo == "no" and colors.red or colors.orange)

    local steps = { "Everyone online downloads it. Play goes on." }
    if p.bank then steps[#steps + 1] = "Tables and ATMs pause; the bank restarts." end
    if p.first then
      steps[#steps + 1] = nameOf(p.first) .. " updates, then waits for you."
    elseif #p.targets > 0 then
      steps[#steps + 1] = "The first one back updates, then waits for you."
    end
    if #p.targets > 1 then steps[#steps + 1] = "The others update, one at a time." end
    for i, text in ipairs(steps) do at(2, 6 + i, i .. ". " .. text) end

    local y = 8 + #steps
    local offline, visit = {}, {}
    for _, id in ipairs(p.targets) do if not R:online(id) then offline[#offline + 1] = id end end
    for _, id in ipairs(R:nodes()) do
      if R:channelOf(id) == channel and R:needsVisit(id) then visit[#visit + 1] = id end
    end
    if p.older then
      at(2, y, "WARNING: this goes back to an older build.", colors.red)
      y = y + 1
    end
    if #offline > 0 then
      at(2, y, ("Offline: %s. %s back."):format(names(offline), #offline == 1 and "It updates when it's" or "They update when"),
        colors.orange)
      y = y + 1
    end
    if #visit > 0 then
      at(2, y, "Needs a visit: " .. names(visit) .. ".", colors.red)
      y = y + 1
    end
    at(2, math.min(y + 1, h - 1), "It stops at the first failure.", colors.lightGray)
    local pick = #p.targets > 1
    at(2, h, pick and "[Y]es, update  [F]irst table  [N]o" or "[Y]es, update  [N]o", colors.yellow)

    local _, key
    repeat
      _, key = os.pullEvent("char")
      key = key:lower()
    until key == "y" or key == "n" or pick and key == "f"
    if key == "n" then
      return
    elseif key == "f" then
      P.title("Which one updates first?")
      print("Pick your quietest table. You'll check it before the others update.\n")
      local labels = {}
      for i, id in ipairs(p.targets) do labels[i] = nameOf(id) .. (R:online(id) and "" or " (offline)") end
      local n = P.choose("First (blank = no change)", labels)
      if n then
        if R:online(p.targets[n]) then first = p.targets[n] else say("That one is offline, so it can't go first.", true) end
      else
        first = p.first
      end
    else
      if p.older then
        P.title("Go back to an older build?")
        print("Only do this if you know the older build works.\n")
        if not P.yes("Go back to build " .. e.build .. "?") then return end
      end
      local ok, problem = R:start(channel, { build = e.build, sha256 = e.sha256 }, p.first, p.older)
      if not ok then return say(problem .. ".", true) end
      log("updateStart", { build = e.build, channel = channel, sha256 = e.sha256 })
      return
    end
  end
end

local function update()
  local ready, labels, reason = {}, {}, nil
  for _, channel in ipairs(R.CHANNELS) do
    local why, p = R:plan(channel)
    if not why then
      ready[#ready + 1] = channel
      labels[#labels + 1] = ("%s: build %d, for %d computer%s"):format(title(channel), p.entry.build,
        #p.targets + (p.bank and 1 or 0), #p.targets + (p.bank and 1 or 0) == 1 and "" or "s")
    elseif channel == R.st.channel then
      reason = why
    end
  end
  if #ready == 0 then return say((reason or "There's nothing to update") .. ".") end
  local n = 1
  if #ready > 1 then
    P.title("Which update?")
    n = P.choose("Choose (blank = back)", labels)
  end
  if n then approve(ready[n]) end
end

local function channels()
  P.title("Update channels")
  print("Stable is for the live casino. Use beta to try a build on one table first.\n")
  local ids, labels = { false }, { "Everything else: " .. R.st.channel }
  for _, id in ipairs(R:nodes()) do
    ids[#ids + 1] = id
    labels[#labels + 1] = nameOf(id) .. ": " .. (R.st.nodes[id] or "same as everything else")
  end
  local n = P.choose("Change (blank = back)", labels)
  if not n then return end
  local id = ids[n] or nil
  P.title(id and nameOf(id) or "Everything else")
  local options = {}
  for i, c in ipairs(R.CHANNELS) do options[i] = title(c) end
  if id then options[#options + 1] = "Same as everything else" end
  local k = P.choose("Channel (blank = back)", options)
  if not k then return end
  local channel = R.CHANNELS[k]
  if channel == "nightly" then
    printError("Nightly builds haven't been tried on a real table. This one would use real balances.")
    print("Only use nightly in a test world with its own bank.")
    if not P.yes("Is this a test world?") then return end
  end
  R:setChannel(id, channel)
  log("updateChannel", { node = id or "all", channel = channel or "default" })
end

local function cancel(r)
  P.title("Cancel this update?")
  print("Updated computers stay on build " .. r.build .. ".")
  print("One that's already replacing its files will finish.\n")
  -- it may have moved on or finished while this was open
  if P.yes("Cancel it?") and R.st.rollout == r then
    R:cancel()
    log("updateCancel", { build = r.build })
  end
end

local function skip(r)
  local waiting = R:notPaused()
  if #waiting == 0 then return end
  P.title("Restart the bank without waiting?")
  print("Still busy: " .. names(waiting))
  print("Their bets and payments are saved, and wait for the bank, but players there may be interrupted.\n")
  if P.yes("Restart without them?") and R.st.rollout == r then
    for _, id in ipairs(waiting) do
      R:skip(id)
      log("updateSkip", { node = id, build = r.build })
    end
  end
end

---------------------------------------------------------------- page

-- o: rollout, ledger, server, audit
function Updates.open(o) R, L, S, audit = o.rollout, o.ledger, o.server, o.audit end

function Updates.run()
  local page = 1
  while true do
    local r = current()
    local allowed, pages
    if r then allowed, pages = drawRollout(r, page) else allowed, pages = drawHome(page) end
    page = math.min(page, pages)
    if pages > 1 then
      local w, h = term.getSize()
      local text = ("< %d/%d >"):format(page, pages)
      at(w - #text + 1, h, text, colors.lightGray)
    end
    local timer = os.startTimer(1)
    local ev, v
    repeat
      ev, v = os.pullEvent()
    until ev == "char" or ev == "timer" and v == timer or ev == "casino_checked"
      or ev == "key" and (v == keys.left or v == keys.right)
    os.cancelTimer(timer)
    if ev == "key" then
      page = math.max(1, math.min(pages, page + (v == keys.right and 1 or -1)))
    elseif ev == "char" then
      v = v:lower()
      -- The rollout may have moved on since this was drawn. Then the key
      -- might mean something else, so draw again instead.
      if not allowed:find(v, 1, true) or current() ~= r then
        -- nothing to do
      elseif v == "b" then
        return
      elseif not r then
        if v == "u" then update() elseif v == "h" then channels() elseif v == "c" and not R.checking then
          os.queueEvent("casino_check")
        end
      elseif v == "n" then cancel(r)
      elseif v == "s" then skip(r)
      elseif v == "p" then R:pause(true) log("updatePause", { build = r.build })
      elseif v == "c" and r.step == "check" and not r.stopped then R:continue() log("updateContinue", { build = r.build })
      elseif v == "r" and r.stopped then R:retry() log("updateRetry", { build = r.build })
      elseif v == "r" and r.paused then R:pause(false) log("updateResume", { build = r.build })
      end
    end
  end
end

return Updates
