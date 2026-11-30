-- Small text compressor (LZW) for install disks. mkdisk packs with it, and the
-- installer unpacks with the copy on the disk.
-- Each code is two 7-bit characters. When all 16,384 codes are used, the
-- dictionary starts over. Both sides do this at the same point.
local Archive = {}

local MAX = 128 * 128

function Archive.pack(s)
  local out, dict, n = {}, {}, 256
  local function emit(code)
    out[#out + 1] = string.char(math.floor(code / 128), code % 128)
  end
  local code -- code for the text matched so far
  for i = 1, #s do
    local b = s:byte(i)
    if not code then
      code = b
    else
      local key = code * 256 + b
      if dict[key] then
        code = dict[key]
      else
        emit(code)
        if n < MAX then
          dict[key] = n
          n = n + 1
        else
          dict, n = {}, 256
        end
        code = b
      end
    end
  end
  if code then emit(code) end
  return table.concat(out)
end

-- Returns the original text, or nil if the data is damaged.
function Archive.unpack(s)
  if #s % 2 ~= 0 then return nil end
  local out, dict, n, last = {}, {}, 256, nil
  for i = 1, #s, 2 do
    local hi, lo = s:byte(i, i + 1)
    if hi > 127 or lo > 127 then return nil end
    local code = hi * 128 + lo
    local text
    if code < 256 then text = string.char(code)
    elseif dict[code] then text = dict[code]
    elseif last and code == n and n < MAX then text = last .. last:sub(1, 1)
    else return nil end
    out[#out + 1] = text
    if last then
      if n < MAX then
        dict[n] = last .. text:sub(1, 1)
        n = n + 1
      else
        dict, n = {}, 256
      end
    end
    last = text
  end
  return table.concat(out)
end

return Archive
