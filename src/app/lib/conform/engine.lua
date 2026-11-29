-- Vergleichs-Engine: baut ffmpeg-Befehle und wertet deren Ausgabe aus.
-- Der eigentliche Pixelvergleich läuft in ffmpeg-Prozessen im Hintergrund,
-- damit DaVinci Resolve nie blockiert.
--
-- Bildpfad je Frame:
--   Timeline (von Resolve gerendert) -> Farbabgleich (lut1d) ─┐
--   Offline-Referenz (ffmpeg dekodiert) ──────────────────────┴─ Difference
--   -> Graustufen -> Blöcke (BW x BH) -> minus Grundrauschen -> signalstats
local M = {}

M.BLOCKS_W, M.BLOCKS_H = 32, 18

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
M.q = q

-- ffmpeg/ffprobe finden (Plugin-eigenes Binary, Homebrew, /usr/local, PATH)
function M.find_tools(app_dir, override)
  local cands = {}
  if override and override ~= "" then cands[#cands + 1] = override end
  cands[#cands + 1] = app_dir .. "/bin/ffmpeg"
  cands[#cands + 1] = "/opt/homebrew/bin/ffmpeg"
  cands[#cands + 1] = "/usr/local/bin/ffmpeg"
  for _, c in ipairs(cands) do
    local f = io.open(c, "r")
    if f then
      f:close()
      local probe = c:gsub("ffmpeg$", "ffprobe")
      local pf = io.open(probe, "r")
      if pf then pf:close() else probe = nil end
      return c, probe
    end
  end
  return nil
end

-- Seek-Zeitpunkt für Frame idx: eine Viertel-Frame-Dauer davor, damit
-- ffmpegs genauer Seek exakt bei Frame idx beginnt.
function M.seek_seconds(idx, fps)
  return math.max(0, (idx - 0.25) / fps)
end

-- Ausgabegröße: 480 px breit, Seitenverhältnis der Referenz, gerade Werte
function M.analysis_size(ref_w, ref_h, width)
  width = width or 480
  ref_w, ref_h = tonumber(ref_w) or 1920, tonumber(ref_h) or 1080
  local h = math.floor(width * ref_h / ref_w / 2 + 0.5) * 2
  return width, math.max(2, h)
end

-- Gemeinsame Eingänge: Timeline-Bildsequenz ab Frame `first`, Referenz ab ref_idx
local function inputs(o)
  return string.format("-start_number %d -framerate %s -i %s -ss %.6f -i %s",
    o.first, o.fps, q(o.pattern), M.seek_seconds(o.ref_idx, o.fps), q(o.ref))
end

-- Dateinamen im Filtergraph: nur einfache Namen (ffmpeg läuft im Arbeitsordner),
-- damit Pfade mit Leerzeichen/Apostroph keine Maskierungsprobleme machen.
local function safe_name(n)
  assert(tostring(n):match("^[%w_%.%-]+$"), "unsicherer Dateiname im Filtergraph: " .. tostring(n))
  return n
end

-- Beide Seiten werden in Luma (Helligkeit) verglichen: Für einen Conform zählt
-- Schnitt/Shot/Bildausschnitt, nicht die Farbe. Leichte Weichzeichnung dämpft
-- Kompressionsartefakte und Subpixel-Unterschiede durch Skalierung.
M.BLUR = 1.0

local function tl_chain(o, with_lut)
  local s = string.format("[0:v]setpts=N/(%s*TB),scale=%d:%d:flags=area,format=gray", o.fps, o.w, o.h)
  if with_lut and o.lut then
    -- 1D-LUT wirkt auf RGB: Grau -> RGB (identische Kanäle) -> LUT -> Grau
    s = s .. ",format=rgb24,lut1d=file=" .. safe_name(o.lut) .. ",format=gray"
  end
  return s
end
local function ref_chain(o)
  return string.format("[1:v]setpts=N/(%s*TB),scale=%d:%d:flags=area,format=gray", o.fps, o.w, o.h)
end
local function blur() return string.format("gblur=sigma=%.2f", M.BLUR) end

-- Rohpixel (Luma, 1 Byte/Pixel) beider Seiten für die Kalibrierung
function M.cmd_extract(o)
  return string.format(
    "cd %s && exec %s -v error -nostdin -y %s -filter_complex %s -map '[t]' -frames:v %d -f rawvideo %s -map '[r]' -frames:v %d -f rawvideo %s",
    q(o.cwd), q(o.ffmpeg), inputs(o),
    q(tl_chain(o, false) .. "[t];" .. ref_chain(o) .. "[r]"),
    o.count, q(o.out_tl), o.count, q(o.out_ref))
end

-- Differenz-Blöcke (ohne Grundrauschen) als rohe Graustufen – für die Kalibrierung
function M.cmd_blocks(o)
  local graph = tl_chain(o, true) .. "[t];" .. ref_chain(o) .. "[r];" ..
    string.format("[t]%s[tb];[r]%s[rb];[tb][rb]blend=all_mode=difference:shortest=1,scale=%d:%d:flags=area[d]", blur(), blur(), M.BLOCKS_W, M.BLOCKS_H)
  return string.format("cd %s && exec %s -v error -nostdin -y %s -filter_complex %s -map '[d]' -frames:v %d -f rawvideo %s",
    q(o.cwd), q(o.ffmpeg), inputs(o), q(graph), o.count, q(o.out))
end

-- Hauptvergleich eines Abschnitts: schreibt Kennzahlen pro Frame in o.metrics
function M.cmd_compare(o)
  local graph = tl_chain(o, true) .. "[t];" .. ref_chain(o) .. "[r];" ..
    string.format("[t]%s[tb];[r]%s[rb];[tb][rb]blend=all_mode=difference:shortest=1,scale=%d:%d:flags=area[d];", blur(), blur(), M.BLOCKS_W, M.BLOCKS_H) ..
    "[2:v]format=gray[fl];[d][fl]blend=all_mode=subtract:shortest=0:repeatlast=1," ..
    "signalstats,metadata=mode=print:file=" .. safe_name(o.metrics)
  return string.format("cd %s && exec %s -v error -nostdin -y %s -loop 1 -framerate %s -i %s -filter_complex %s -frames:v %d -f null -",
    q(o.cwd), q(o.ffmpeg), inputs(o), o.fps, q(o.floor), q(graph), o.count)
end

-- Startet einen Befehl im Hintergrund; PID, Exit-Code und stderr landen in Dateien.
function M.background(cmd, base)
  return string.format("(%s 2>%s & echo $! > %s; wait $!; echo $? > %s) >/dev/null 2>&1 &",
    cmd, q(base .. ".err"), q(base .. ".pid"), q(base .. ".done"))
end

-- Kennzahlen aus der metadata=print-Ausgabe: { {avg=, max=}, ... } in Frame-Reihenfolge
function M.parse_metrics(text)
  local frames, cur = {}, nil
  for line in (text or ""):gmatch("[^\n]+") do
    local n = line:match("^frame:(%d+)")
    if n then
      cur = { avg = 0, max = 0 }
      frames[tonumber(n) + 1] = cur
    elseif cur then
      local k, v = line:match("^lavfi%.signalstats%.(Y[AM][VA][GX])=([%d%.%-]+)")
      if k == "YAVG" then cur.avg = tonumber(v) elseif k == "YMAX" then cur.max = tonumber(v) end
    end
  end
  return frames
end

-- Ein Frame gilt als abweichend, wenn ein Bildblock oder der Mittelwert die Schwelle übersteigt.
function M.is_mismatch(m, th)
  return m.max > th.block or m.avg > th.avg
end

-- Aufeinanderfolgende abweichende Frames zu Bereichen zusammenfassen.
-- frames: Liste {frame=<timeline-frame>, avg=, max=} (beliebige Reihenfolge)
-- th.min_block_run: Bereiche, die NUR über einzelne Bildblöcke ausgelöst wurden
-- (Mittelwert unter der Schwelle), müssen mindestens so viele Frames lang sein.
-- Das filtert Kompressions-Spitzen einzelner Keyframes, ganze falsche Frames
-- (hoher Mittelwert) werden immer gemeldet – auch einzeln.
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
