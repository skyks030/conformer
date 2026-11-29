-- Verbindet Resolve-Zustand (Timeline, Referenz, Kalibrierung) mit den
-- Conform-Modulen. Das Fenster arbeitet nur mit dieser Sitzung.
local M = {}
M.__index = M

local function num(v) return tonumber((tostring(v or ""):gsub(",", "."))) end

-- Empfindlichkeit 1..9 (5 = Standard) -> Faktor auf die Schwellwerte
M.SENSITIVITY = { 2.0, 1.6, 1.3, 1.15, 1.0, 0.85, 0.7, 0.55, 0.4 }

function M.new(ctx)
  local imp = ctx.import
  local self = setmetatable({ ctx = ctx, util = ctx.util, storage = ctx.storage }, M)
  self.tc        = imp("lib/conform/timecode")
  self.engine    = imp("lib/conform/engine")
  self.reference = imp("lib/conform/reference")
  self.Grabber   = imp("lib/conform/viewer")
  self.Sampler   = imp("lib/conform/sampler")
  self.Calibration = imp("lib/conform/calibration")
  self.Job       = imp("lib/conform/job")
  self.choices = self.storage.load("references", {})      -- [timeline_id] = Clip-Name
  self.ffmpeg, self.engine_bin = self.engine.find_tools(ctx.app, ctx.config.ffmpeg_path)
  return self
end

-- Liest die aktuelle Timeline. Liefert true, wenn sich Timeline/Projekt geändert haben.
function M:refresh()
  local pm = self.ctx.resolve:GetProjectManager()
  local project = pm and pm:GetCurrentProject()
  local timeline = project and project:GetCurrentTimeline()
  local id = timeline and timeline:GetUniqueId()
  local changed = id ~= self.timeline_id or (project and project:GetName()) ~= self.project_name
  self.project, self.timeline = project, timeline
  self.project_name = project and project:GetName()
  if not changed then return false end
  self.timeline_id = id
  self.candidates, self.ref, self.calib = {}, nil, nil
  if timeline then
    local s = timeline:GetSetting() or {}
    self.fps = num(s.timelineFrameRate) or 24
    self.drop = tostring(s.timelineDropFrameTimecode) == "1"
    self.tl_name = timeline:GetName()
    self.tl_start, self.tl_end = timeline:GetStartFrame(), timeline:GetEndFrame()
    self:load_candidates()
  end
  return true
end

function M:load_candidates()
  local ok, list = pcall(self.reference.candidates, self.project, self.timeline, self.tc)
  self.candidates = ok and list or {}
  if not ok then self.util.log("Referenzsuche fehlgeschlagen:", list) end
  local wanted = self.choices[self.timeline_id]
  local pick = self.candidates[1]
  for _, c in ipairs(self.candidates) do if wanted and c.name == wanted then pick = c end end
  self:select(pick, false)
end

function M:select(cand, remember)
  self.ref = cand
  if cand then
    -- Referenzstart in Timeline-Frames (gleiche Framerate vorausgesetzt)
    cand.start = self.tc.to_frames(cand.start_tc, self.fps, self.drop) or cand.start
    self.range_first = math.max(self.tl_start, cand.start)
    self.range_last = math.min(self.tl_end, cand.start + (cand.frames or 0)) - 1
    self.width, self.height = self.engine.analysis_size(cand.width, cand.height)
    if remember then
      self.choices[self.timeline_id] = cand.name
      self.storage.save("references", self.choices)
    end
  end
  self.calib = self:load_calibration()
end

function M:load_calibration()
  if not (self.timeline_id and self.ref) then return nil end
  local meta = self.Calibration.load(self:env())
  if not meta then return nil end
  -- Kalibrierung gilt nur für dieselbe Referenz und Analysegröße
  if meta.ref_path ~= self.ref.path or meta.ref_start ~= self.ref.start
     or meta.width ~= self.width or meta.height ~= self.height then
    return nil
  end
  return meta
end

-- Problem, das einen Start verhindert (oder nil)
function M:blocker()
  if not self.project then return "Kein Projekt geöffnet." end
  if not self.timeline then return "Keine Timeline geöffnet." end
  if not self.ffmpeg then return "ffmpeg nicht gefunden (z. B. brew install ffmpeg)." end
  if not self.engine_bin then return "GPU-Engine fehlt (im Repo: make engine)." end
  if not self.ref then return "Keine Offline-Referenz gefunden. Bitte Referenzclip in den Media Pool importieren." end
  if not self.ref.fps or math.abs(self.ref.fps - self.fps) > 0.01 then
    return string.format("Framerate der Referenz (%s) passt nicht zur Timeline (%s).", tostring(self.ref.fps), tostring(self.fps))
  end
  if not self.util.exists(self.ref.path) then return "Referenzdatei nicht gefunden: " .. tostring(self.ref.path) end
  if self.range_last < self.range_first then return "Referenz und Timeline überlappen zeitlich nicht (Timecode prüfen)." end
  return nil
end

function M:env()
  return {
    resolve = self.ctx.resolve, project = self.project, timeline = self.timeline, timeline_id = self.timeline_id,
    ref = self.ref, ffmpeg = self.ffmpeg, util = self.util, tc = self.tc, fps = self.fps, drop = self.drop,
    cache = self.ctx.root .. "/cache", userdata = self.ctx.root .. "/userdata",
    width = self.width, height = self.height, range_first = self.range_first, range_last = self.range_last,
    engine = self.engine, engine_bin = self.engine_bin, Grabber = self.Grabber,
  }
end

function M:playhead_frame()
  local tc = self.timeline and self.timeline:GetCurrentTimecode()
  return tc and self.tc.to_frames(tc, self.fps, self.drop)
end

function M:frame_tc(f) return self.tc.from_frames(f, self.fps, self.drop) end

function M:jump(frame)
  if self.timeline then return self.timeline:SetCurrentTimecode(self:frame_tc(frame)) end
end

-- Marker für alle Abweichungen setzen (rot, mit Dauer)
function M:add_markers(ranges)
  self:remove_markers()
  local n = 0
  for i, r in ipairs(ranges or {}) do
    local ok = self.timeline:AddMarker(r.first - self.tl_start, "Red", "Conform " .. i,
      string.format("Abweichung zur Offline-Referenz (Stärke %d)", math.floor(r.peak + 0.5)),
      r.last - r.first + 1, "conformer")
    if ok then n = n + 1 end
  end
  return n
end

-- Entfernt alle von Conformer gesetzten Marker (API löscht je Aufruf nur einen)
function M:remove_markers()
  if not self.timeline then return 0 end
  local n = 0
  while n < 100000 and self.timeline:DeleteMarkerByCustomData("conformer") do n = n + 1 end
  return n
end

-- Prüfplan: "shots" (Anfang/Mitte/Ende je Shot) oder "all" (jeder Frame)
function M:plan(mode)
  local cuts = self.Sampler.cuts(self.timeline)
  local segs = self.Sampler.segments(cuts, self.range_first, self.range_last)
  return self.Sampler.plan(mode, segs)
end

function M:thresholds(level)
  local f = M.SENSITIVITY[level or 5] or 1
  return { block = self.calib.th_block * f, avg = self.calib.th_avg * f, min_block_run = 2 }, f
end

return M
