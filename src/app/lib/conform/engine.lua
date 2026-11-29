-- Anbindung an die GPU-Engine (engine/, Rust + wgpu) und Auswertung ihrer Ergebnisse.
--   conformer-engine calibrate  – Kalibrierung aus Viewer-Bildern
--   conformer-engine watch      – verarbeitet Viewer-Bilder, sobald sie bereitliegen
local M = {}

M.BLOCKS_W, M.BLOCKS_H = 32, 18
M.BINARY = "conformer-engine"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
M.q = q

local function exists(p) local f = io.open(p, "r"); if f then f:close() return true end return false end

-- ffmpeg (für die Referenz) und die Engine finden
function M.find_tools(app_dir, ffmpeg_override)
  local ff
  for _, c in ipairs({ ffmpeg_override or "", app_dir .. "/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg" }) do
    if c ~= "" and exists(c) then ff = c break end
  end
  local eng = app_dir .. "/bin/" .. M.BINARY
  return ff, exists(eng) and eng or nil
end

-- Analysegröße: 960 px breit, Seitenverhältnis der Referenz, gerade Werte
function M.analysis_size(ref_w, ref_h, width)
  width = width or 960
  ref_w, ref_h = tonumber(ref_w) or 1920, tonumber(ref_h) or 1080
  local h = math.floor(width * ref_h / ref_w / 2 + 0.5) * 2
  return width, math.max(2, h)
end

local function common(o)
  return string.format("--ref %s --ref-start %d --fps %s --width %d --height %d --ffmpeg %s",
    q(o.ref), o.ref_start, tostring(o.fps), o.w, o.h, q(o.ffmpeg))
end

function M.cmd_calibrate(o)
  return string.format("exec %s calibrate --dir %s --first %d --count %d --floor-count %d --out %s %s",
    q(o.engine), q(o.dir), o.first, o.count, o.floor_count, q(o.out), common(o))
end

function M.cmd_watch(o)
  return string.format("exec %s watch --dir %s --calib %s --workers %d %s",
    q(o.engine), q(o.dir), q(o.calib), o.workers or 1, common(o))
end

-- Startet einen Befehl im Hintergrund; PID, Exit-Code und stderr landen in Dateien.
function M.background(cmd, base)
  return string.format("(%s 2>%s & echo $! > %s; wait $!; echo $? > %s) >/dev/null 2>&1 &",
    cmd, q(base .. ".err"), q(base .. ".pid"), q(base .. ".done"))
end

-- Zeilen "<frame> <avg> <max>" bzw. "<frame> ERR <text>"; nur vollständige Zeilen.
-- Liefert Liste, neue Leseposition.
function M.parse_results(text, offset)
  local out, pos = {}, offset or 0
  local chunk = (text or ""):sub(pos + 1)
  for line in chunk:gmatch("([^\n]*)\n") do
    pos = pos + #line + 1
    local f, rest = line:match("^(%-?%d+)%s+(.*)$")
    if f then
      local err = rest:match("^ERR%s+(.*)$")
      if err then
        out[#out + 1] = { frame = tonumber(f), error = err }
      else
        local a, m = rest:match("^([%d%.]+)%s+([%d%.]+)")
        out[#out + 1] = { frame = tonumber(f), avg = tonumber(a), max = tonumber(m) }
      end
    end
  end
  return out, pos
end

-- "key value"-Zeilen (meta.txt der Engine)
function M.parse_meta(text)
  local t = {}
  for k, v in (text or ""):gmatch("(%S+)%s+([^\n]*)") do t[k] = tonumber(v) or v end
  return t
end

function M.is_mismatch(m, th)
  return m.max > th.block or m.avg > th.avg
end

-- Aufeinanderfolgende abweichende Frames zu Bereichen zusammenfassen.
-- th.min_block_run: Bereiche, die NUR über einzelne Bildblöcke ausgelöst wurden,
-- müssen mindestens so viele Frames lang sein (filtert Kompressions-Spitzen).
function M.ranges(frames, th)
  table.sort(frames, function(a, b) return a.frame < b.frame end)
  local all, cur = {}, nil
  for _, f in ipairs(frames) do
    if M.is_mismatch(f, th) then
      if cur and f.frame == cur.last + 1 then
        cur.last = f.frame
        cur.peak = math.max(cur.peak, f.max)
        cur.peak_avg = math.max(cur.peak_avg, f.avg)
      else
        cur = { first = f.frame, last = f.frame, peak = f.max, peak_avg = f.avg }
        all[#all + 1] = cur
      end
    end
  end
  local out, min_run = {}, th.min_block_run or 1
  for _, r in ipairs(all) do
    if r.peak_avg > th.avg or (r.last - r.first + 1) >= min_run then out[#out + 1] = r end
  end
  return out
end

return M
