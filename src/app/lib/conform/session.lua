-- Verbindet den Resolve-Zustand (Timeline + verknüpfte Offline-Referenz) mit
-- Engine, Viewer und Job. Das Fenster arbeitet nur mit dieser Sitzung.
local M = {}
M.__index = M

local function num(v) return tonumber((tostring(v or ""):gsub(",", "."))) end

function M.new(ctx)
  local imp = ctx.import
  local self = setmetatable({ ctx = ctx, util = ctx.util }, M)
  self.tc        = imp("lib/conform/timecode")
  self.engine    = imp("lib/conform/engine")
  self.reference = imp("lib/conform/reference")
  self.Grabber   = imp("lib/conform/viewer")
  self.Sampler   = imp("lib/conform/sampler")
  self.Job       = imp("lib/conform/job")
  self.tools_dir = ctx.root .. "/tools"
  self:find_tools()
  return self
end

-- Werkzeuge (erneut) suchen – z. B. nachdem ffmpeg installiert wurde
function M:find_tools()
  self.ffmpeg, self.engine_bin = self.engine.find_tools(self.ctx.app, self.ctx.config.ffmpeg_path, self.tools_dir)
  return self.ffmpeg ~= nil
end

function M:ffmpeg_install_command() return self.engine.ffmpeg_install_command(self.tools_dir) end

-- Führt einen Befehl sichtbar im Terminal aus (der Nutzer sieht Fortschritt und Rückfragen)
function M:run_in_terminal(cmd)
  local as = cmd:gsub("\\", "\\\\"):gsub('"', '\\"')
  local script = 'tell application "Terminal" to activate\ntell application "Terminal" to do script "' .. as .. '"'
  local f = io.popen("/usr/bin/osascript >/dev/null 2>&1", "w")
  if not f then return false end
  f:write(script); f:close()
  return true
end

-- Liest die aktuelle Timeline. Liefert true, wenn sich Timeline/Projekt geändert haben.
function M:refresh(force)
  local pm = self.ctx.resolve:GetProjectManager()
  local project = pm and pm:GetCurrentProject()
  local timeline = project and project:GetCurrentTimeline()
  local id = timeline and timeline:GetUniqueId()
  local changed = force or id ~= self.timeline_id or (project and project:GetName()) ~= self.project_name
  self.project, self.timeline = project, timeline
  self.project_name = project and project:GetName()
  if not changed then return false end
  self.timeline_id, self.ref, self.ref_problem = id, nil, nil
  if timeline then
    local s = timeline:GetSetting() or {}
    self.fps = num(s.timelineFrameRate) or 24
    self.drop = tostring(s.timelineDropFrameTimecode) == "1"
    self.tl_name = timeline:GetName()
    self.tl_start, self.tl_end = timeline:GetStartFrame(), timeline:GetEndFrame()
    self:load_reference()
  end
  return true
end

-- Verknüpfte Offline-Referenz der Timeline laden (keine Auswahl, keine Heuristik)
function M:load_reference()
  local ok, ref, why = pcall(self.reference.linked, self:env())
  if not ok then ref, why = nil, tostring(ref) end
  self.ref, self.ref_problem = ref, why
  if ref then
    local start = self.tc.to_frames(ref.start_tc, self.fps, self.drop) or 0
    self.ref_start = start - (ref.offset or 0)
    self.range_first = math.max(self.tl_start, self.ref_start)
    self.range_last = math.min(self.tl_end, self.ref_start + (ref.frames or 0)) - 1
    self.width, self.height = self.engine.analysis_size(ref.width, ref.height)
  end
end

-- Problem, das einen Start verhindert (oder nil)
function M:blocker()
  if not self.project then return "Kein Projekt geöffnet." end
  if not self.timeline then return "Keine Timeline geöffnet." end
  if not self.ffmpeg then return "ffmpeg nicht gefunden (brew install ffmpeg)." end
  if not self.engine_bin then return "GPU-Engine fehlt (im Repo: make engine)." end
  if not self.ref then
    if self.ref_problem == "none" or not self.ref_problem then
      return "Keine Offline-Referenz mit dieser Timeline verknüpft."
    end
    return self.ref_problem
  end
  if not self.ref.fps or math.abs(self.ref.fps - self.fps) > 0.01 then
    return string.format("Framerate der Referenz (%s) passt nicht zur Timeline (%s).", tostring(self.ref.fps), tostring(self.fps))
  end
  if not self.util.exists(self.ref.path) then return "Referenzdatei nicht gefunden: " .. tostring(self.ref.path) end
  if self.range_last < self.range_first then return "Referenz und Timeline überlappen zeitlich nicht." end
  return nil
end

function M:env()
  return {
    resolve = self.ctx.resolve, project = self.project, timeline = self.timeline, timeline_id = self.timeline_id,
    app = self.ctx.app, ref = self.ref, ref_start = self.ref_start, ffmpeg = self.ffmpeg, engine_bin = self.engine_bin,
    util = self.util, tc = self.tc, fps = self.fps, drop = self.drop, cache = self.ctx.root .. "/cache",
    width = self.width, height = self.height, range_first = self.range_first, range_last = self.range_last,
    engine = self.engine, Grabber = self.Grabber,
  }
end

function M:frame_tc(f) return self.tc.from_frames(f, self.fps, self.drop) end

function M:playhead_frame()
  local tc = self.timeline and self.timeline:GetCurrentTimecode()
  return tc and self.tc.to_frames(tc, self.fps, self.drop)
end

function M:jump(frame)
  if self.timeline then return self.timeline:SetCurrentTimecode(self:frame_tc(frame)) end
end

-- Prüfplan: "shots" (Anfang/Mitte/Ende je Shot) oder "all" (jeder Frame)
function M:plan(mode)
  local cuts = self.Sampler.cuts(self.timeline)
  return self.Sampler.plan(mode, self.Sampler.segments(cuts, self.range_first, self.range_last))
end

-- Check Current Frame: Viewer-Bild am Playhead holen, Engine im Hintergrund starten.
-- Liefert ein Objekt mit :poll() -> nil (läuft) | {ok, sim, frame} | {ok=false, message}
function M:check_current()
  local frame = self:playhead_frame()
  if not frame then return nil, "Playhead-Position nicht lesbar" end
  if frame < self.range_first or frame > self.range_last then return nil, "Am Playhead gibt es keinen Referenz-Frame." end
  local util = self.util
  local dir = string.format("%s/check-%d-%d", self.ctx.root .. "/cache", os.time(), math.random(1000, 9999))
  util.mkdirp(dir)
  local still = dir .. "/frame.jpg"
  if not self.project:ExportCurrentFrameAsStill(still) then os.execute("rm -rf " .. util.q(dir)) return nil, "Viewer-Bild nicht lesbar" end
  local cmd = self.engine.cmd_check({ engine = self.engine_bin, ffmpeg = self.ffmpeg, still = still, frame = frame, out = dir .. "/out.txt",
    ref = self.ref.path, ref_start = self.ref_start, fps = self.fps, w = self.width, h = self.height })
  os.execute(self.engine.background(cmd, dir .. "/engine"))
  local engine = self.engine
  return {
    frame = frame,
    poll = function()
      local done = util.read(dir .. "/engine.done")
      if not done then return nil end
      local rows = engine.parse_results(util.read(dir .. "/out.txt") or "", 0)
      local err = util.trim(util.read(dir .. "/engine.err") or "")
      os.execute("rm -rf " .. util.q(dir))
      if rows[1] and rows[1].sim then return { ok = true, sim = rows[1].sim, frame = frame } end
      return { ok = false, message = err ~= "" and err or "Engine lieferte kein Ergebnis" }
    end,
    cancel = function() os.execute("rm -rf " .. util.q(dir)) end,
  }
end

-- Marker: Conformer kennzeichnet seine Marker über customData "conformer:<Lauf-ID>".
-- Manuell gesetzte Marker (ohne diese Kennung) werden nie angefasst.
local function is_ours(m, run_id)
  local cd = tostring(m.customData or "")
  if run_id then return cd == "conformer:" .. run_id end
  return cd:sub(1, 9) == "conformer"
end

-- Entfernt die Marker eines Laufs (run_id) bzw. ALLE Conformer-Marker (run_id = nil)
function M:remove_markers(run_id)
  if not self.timeline then return 0 end
  local n = 0
  for frame, m in pairs(self.timeline:GetMarkers() or {}) do
    if is_ours(m, run_id) and self.timeline:DeleteMarkerAtFrame(frame) then n = n + 1 end
  end
  return n
end

-- Setzt rote Marker für die Abweichungen eines Laufs (ersetzt dessen frühere Marker).
-- Liefert gesetzt, übersprungen (Frame bereits mit anderem Marker belegt)
function M:add_markers(ranges, run_id)
  self:remove_markers(run_id)
  local n, skipped = 0, 0
  for i, r in ipairs(ranges or {}) do
    if self.timeline:AddMarker(r.first - self.tl_start, "Red", "Conform " .. i,
      string.format("Übereinstimmung mit der Offline-Referenz: %.1f %% (Lauf %s)", r.min_sim, run_id), r.last - r.first + 1,
      "conformer:" .. run_id) then
      n = n + 1
    else
      skipped = skipped + 1
    end
  end
  return n, skipped
end

return M
