-- Timecode <-> Frames (inkl. Drop-Frame für 29.97/59.94).
local M = {}

-- Nominale Framerate (23.976 -> 24, 29.97 -> 30 …)
function M.nominal(fps)
  return math.floor((tonumber(fps) or 24) + 0.5)
end

function M.is_drop_capable(fps)
  local n = M.nominal(fps)
  return n == 30 or n == 60
end

function M.parse(tc)
  local h, m, s, sep, f = tostring(tc or ""):match("^(%d+):(%d+):(%d+)([:;%.,])(%d+)$")
  if not h then return nil end
  return tonumber(h), tonumber(m), tonumber(s), tonumber(f), (sep == ";" or sep == ",")
end

-- Timecode -> absolute Framezahl. drop=nil: aus Trennzeichen ";" ableiten.
function M.to_frames(tc, fps, drop)
  local h, m, s, f, sep_drop = M.parse(tc)
  if not h then return nil end
  if drop == nil then drop = sep_drop end
  local base = M.nominal(fps)
  local total = ((h * 60 + m) * 60 + s) * base + f
  if drop and M.is_drop_capable(fps) then
    local d = base == 60 and 4 or 2
    local minutes = h * 60 + m
    total = total - d * (minutes - math.floor(minutes / 10))
  end
  return total
end

function M.from_frames(n, fps, drop)
  n = math.floor(tonumber(n) or 0)
  local base = M.nominal(fps)
  local sep = ":"
  if drop and M.is_drop_capable(fps) then
    sep = ";"
    local d = base == 60 and 4 or 2
    local per10 = base * 600 - d * 9         -- Frames pro 10 Minuten
    local per1 = base * 60 - d               -- Frames pro (Drop-)Minute
    local tens = math.floor(n / per10)
    local rem = n % per10
    if rem > d then
      n = n + d * 9 * tens + d * math.floor((rem - d) / per1)
    else
      n = n + d * 9 * tens
    end
  end
  local f = n % base
  local s = math.floor(n / base) % 60
  local m = math.floor(n / (base * 60)) % 60
  local h = math.floor(n / (base * 3600))
  return string.format("%02d:%02d:%02d%s%02d", h, m, s, sep, f)
end

-- "01:23:45" für Restzeit-Anzeigen
function M.duration(seconds)
  seconds = math.max(0, math.floor(seconds + 0.5))
  local h = math.floor(seconds / 3600)
  local m = math.floor(seconds / 60) % 60
  local s = seconds % 60
  if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
  return string.format("%d:%02d", m, s)
end

return M
