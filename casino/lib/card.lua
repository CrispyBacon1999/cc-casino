-- Player cards: floppy disks, known only by the ID the server gave them.
-- Files on a card are never read or run.
local Card = {}

-- Returns the card in a drive: { id = "d12", num = 12 }.
-- Otherwise returns nil and, if something unusable is inserted, the reason.
function Card.read(drive)
  local ok, id, label, present = pcall(function()
    if not peripheral.hasType(drive, "drive") then return nil, nil, false end
    return peripheral.call(drive, "getDiskID"), peripheral.call(drive, "getDiskLabel"),
      peripheral.call(drive, "isDiskPresent")
  end)
  if not ok or not present then return nil end
  if type(id) ~= "number" then return nil, "That isn't a floppy disk" end
  if type(label) == "string" and label:find("^Casino Install") then return nil, "That's an install disk" end
  return { id = ("d%d"):format(id), num = id }
end

function Card.setLabel(drive, card)
  return pcall(function()
    if peripheral.call(drive, "getDiskID") == card.num then
      peripheral.call(drive, "setDiskLabel", "Casino Card #" .. card.num)
    end
  end)
end

function Card.eject(drive) return pcall(peripheral.call, drive, "ejectDisk") end

return Card
