-- Kalibrierungs-Mathematik (reines Lua, ohne Resolve – vollständig testbar).
--
-- 1. Helligkeitsabgleich: eine Kurve (Histogramm-Matching auf Luma), die die
--    Timeline auf die Offline-Referenz abbildet (Log/709, Grade, Gamma, Kontrast).
-- 2. Grundrauschen: Rest-Differenz je Bildblock an einer passenden Stelle
--    (Burn-ins, Letterbox, Kompression). Wird später von jedem Frame abgezogen.
local M = {}

local byte, char, min = string.byte, string.char, math.min

-- Histogramm eines Graustufenbilds (1 Byte/Pixel)
local function histogram(gray)
  local h = {}
  for v = 0, 255 do h[v] = 0 end
  for i = 1, #gray do local v = byte(gray, i); h[v] = h[v] + 1 end
  return h
end

local function cdf(hist)
  local c, sum, total = {}, 0, 0
  for v = 0, 255 do total = total + hist[v] end
  for v = 0, 255 do sum = sum + hist[v]; c[v] = total > 0 and sum / total or (v + 1) / 256 end
  return c
end

-- LUT[v] (v=0..255): Timeline-Luma -> Referenz-Luma (monoton steigend).
function M.histogram_lut(tl_gray, ref_gray)
  assert(#tl_gray > 0, "Timeline-Pixeldaten leer")
  assert(#ref_gray > 0, "Referenz-Pixeldaten leer")
  local ct, cr = cdf(histogram(tl_gray)), cdf(histogram(ref_gray))
  local out, r = {}, 0
  for v = 0, 255 do
    while r < 255 and cr[r] < ct[v] - 1e-9 do r = r + 1 end
    out[v] = r
  end
  return out
end

function M.apply_lut(gray, lut)
  local out = {}
  for i = 1, #gray do out[i] = char(lut[byte(gray, i)]) end
  return table.concat(out)
end

-- Mittlere absolute Differenz zweier gleich großer Byte-Strings (0..255)
function M.mean_abs_diff(a, b)
  local n = min(#a, #b)
  if n == 0 then return 0 end
  local sum = 0
  for i = 1, n do
    local d = byte(a, i) - byte(b, i)
    sum = sum + (d < 0 and -d or d)
  end
  return sum / n
end

-- 1D-.cube-LUT für ffmpeg (lut1d), gleiche Kurve auf allen Kanälen
function M.cube_text(lut)
  local lines = { "TITLE \"Conformer Kalibrierung\"", "LUT_1D_SIZE 256", "DOMAIN_MIN 0 0 0", "DOMAIN_MAX 1 1 1" }
  for v = 0, 255 do
    lines[#lines + 1] = string.format("%.6f %.6f %.6f", lut[v] / 255, lut[v] / 255, lut[v] / 255)
  end
  return table.concat(lines, "\n") .. "\n"
end

-- Grundrauschen: pro Block das Maximum über alle Kalibrier-Frames + Reserve.
-- blocks: Graustufen-Bytes, n Frames à (bw*bh) hintereinander.
function M.noise_floor(blocks, n, bw, bh, margin)
  local size = bw * bh
  assert(n >= 1 and #blocks >= n * size, "zu wenige Blockdaten")
  margin = margin or 0
  local fl = {}
  for p = 1, size do fl[p] = 0 end
  for f = 0, n - 1 do
    local off = f * size
    for p = 1, size do
      local v = byte(blocks, off + p)
      if v > fl[p] then fl[p] = v end
    end
  end
  local out = {}
  for p = 1, size do out[p] = char(min(255, fl[p] + margin)) end
  return table.concat(out)
end

-- Kennzahlen pro Frame (YAVG/YMAX wie ffmpeg signalstats) nach Abzug des Grundrauschens
function M.frame_stats(blocks, n, size, floor_bytes)
  local res = {}
  for f = 0, n - 1 do
    local sum, mx = 0, 0
    for p = 1, size do
      local v = byte(blocks, f * size + p) - (floor_bytes and byte(floor_bytes, p) or 0)
      if v < 0 then v = 0 end
      sum = sum + v
      if v > mx then mx = v end
    end
    res[#res + 1] = { avg = sum / size, max = mx }
  end
  return res
end

-- Binäres PGM (Graustufenbild) – ffmpeg liest es als Eingabe
function M.pgm(w, h, bytes)
  return string.format("P5\n%d %d\n255\n", w, h) .. bytes
end

function M.read_pgm(s)
  local w, h, maxv, rest = (s or ""):match("^P5%s+(%d+)%s+(%d+)%s+(%d+)%s()")
  if not w then return nil end
  return tonumber(w), tonumber(h), (s:sub(rest))
end

return M
