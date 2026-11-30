-- Keyboard prompts for setup and the bank console.
local P = {}

function P.title(text)
  term.setBackgroundColor(colors.black)
  term.clear()
  term.setCursorPos(1, 1)
  term.setTextColor(colors.yellow)
  print(text)
  term.setTextColor(colors.white)
  print()
end

function P.ask(question, default)
  write(question .. (default and (" [" .. default .. "]") or "") .. ": ")
  local s = (read() or ""):gsub("^%s+", ""):gsub("%s+$", "")
  return s == "" and default or s
end

function P.yes(question)
  write(question .. " (y/n) ")
  return (read() or ""):lower():sub(1, 1) == "y"
end

-- whole number, or nil if it's blank or not one
function P.number(question, default)
  local n = tonumber(P.ask(question, default and tostring(default)))
  if n and n % 1 == 0 and n >= 0 and n < 2 ^ 53 then return n end
end

-- numbered list; returns the chosen index, or nil
function P.choose(question, items)
  for i, item in ipairs(items) do print((" %d. %s"):format(i, item)) end
  local n = tonumber(P.ask(question))
  if n and items[n] then return n end
end

function P.pause(msg)
  print()
  write(msg or "Press Enter to continue")
  read()
end

return P
