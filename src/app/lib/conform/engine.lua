-- Anbindung an die GPU-Engine (engine/, Rust + wgpu) und Auswertung ihrer Ergebnisse.
--   conformer-engine check      – ein einzelnes Viewer-Bild prüfen (Check Current Frame)
--   conformer-engine watch      – verarbeitet Viewer-Bilder, sobald sie bereitliegen
local M = {}

M.BINARY = "conformer-engine"

local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
M.q = q

local function exists(p) local f = io.open(p, "r"); if f then f:close() return true end return false end

-- ffmpeg (für die Referenz) und die Engine finden.
-- tools_dir: ~/Library/Application Support/Conformer/tools (überlebt Plugin-Updates)
function M.find_tools(app_dir, ffmpeg_override, tools_dir)
  local ff
  -- Reihenfolge: eigene Einstellung, mitgeliefertes ffmpeg (app/bin), nachinstalliertes, Homebrew
  for _, c in ipairs({ ffmpeg_override or "", app_dir .. "/bin/ffmpeg", tools_dir and (tools_dir .. "/ffmpeg") or "",
                       "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg" }) do
    if c ~= "" and exists(c) then ff = c break end
  end
  local eng = app_dir .. "/bin/" .. M.BINARY
  return ff, exists(eng) and eng or nil
end

-- Installationsbefehl für ffmpeg: über Homebrew, falls vorhanden – sonst statischer
-- Build (ffmpeg.martin-riedl.de, aktuelles Release) passend zur Mac-Architektur nach tools_dir.
M.FFMPEG_URL = "https://ffmpeg.martin-riedl.de/redirect/latest/macos/%s/release/ffmpeg.zip"

function M.ffmpeg_install_command(tools_dir, arch)
  for _, brew in ipairs({ "/opt/homebrew/bin/brew", "/usr/local/bin/brew" }) do
    if exists(brew) then return brew .. " install ffmpeg", "brew" end
  end
  if not arch then
    local p = io.popen("uname -m 2>/dev/null"); arch = p and p:read("*l") or "arm64"; if p then p:close() end
  end
  local url = string.format(M.FFMPEG_URL, arch == "x86_64" and "amd64" or "arm64")
  local dq = '"' .. tools_dir .. '"'
  return string.format('mkdir -p %s && cd %s && curl -fL --max-time 600 -o ffmpeg.zip "%s" && unzip -o ffmpeg.zip && rm ffmpeg.zip && chmod +x ffmpeg && ./ffmpeg -version | head -1',
    dq, dq, url), "curl"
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

function M.cmd_watch(o)
  return string.format("exec %s watch --dir %s --workers %d %s", q(o.engine), q(o.dir), o.workers or 1, common(o))
end

function M.cmd_check(o)
  return string.format("exec %s check --still %s --frame %d %s > %s", q(o.engine), q(o.still), o.frame, common(o), q(o.out))
end

-- Startet einen Befehl im Hintergrund; PID, Exit-Code und stderr landen in Dateien.
function M.background(cmd, base)
  return string.format("(%s 2>%s & echo $! > %s; wait $!; echo $? > %s) >/dev/null 2>&1 &",
    cmd, q(base .. ".err"), q(base .. ".pid"), q(base .. ".done"))
end

-- Zeilen "<frame> <übereinstimmung> <ms_bild> <ms_ref> <ms_gpu> <ms_metrik>" bzw. "<frame> ERR <text>".
-- Nur vollständige Zeilen; liefert Liste, neue Leseposition.
function M.parse_results(text, offset)
  local out, pos = {}, offset or 0
  for line in (text or ""):sub(pos + 1):gmatch("([^\n]*)\n") do
    pos = pos + #line + 1
    local f, rest = line:match("^(%-?%d+)%s+(.*)$")
    if f then
      local err = rest:match("^ERR%s+(.*)$")
      if err then
        out[#out + 1] = { frame = tonumber(f), error = err }
      else
        local v = {}
        for x in rest:gmatch("[%d%.]+") do v[#v + 1] = tonumber(x) end
        out[#out + 1] = { frame = tonumber(f), sim = v[1], t_still = v[2] or 0, t_ref = v[3] or 0, t_gpu = v[4] or 0, t_metric = v[5] or 0 }
      end
    end
  end
  return out, pos
end

-- Abweichung: Übereinstimmung unter der Schwelle (in %)
function M.is_mismatch(sim, threshold) return sim < threshold end

-- Aufeinanderfolgende abweichende Frames zu Bereichen zusammenfassen.
-- frames: { {frame=, sim=}, … }
function M.ranges(frames, threshold)
  table.sort(frames, function(a, b) return a.frame < b.frame end)
  local out, cur = {}, nil
  for _, f in ipairs(frames) do
    if f.sim < threshold then
      if cur and f.frame == cur.last + 1 then
        cur.last = f.frame
        cur.min_sim = math.min(cur.min_sim, f.sim)
      else
        cur = { first = f.frame, last = f.frame, min_sim = f.sim }
        out[#out + 1] = cur
      end
    end
  end
  return out
end

return M
