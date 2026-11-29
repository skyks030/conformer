-- Ablauf des Vergleichs – ohne Rendern:
--
--   Plugin (Viewer, seriell):                          GPU-Engine (N parallele Operationen):
--   Playhead-Helfer setzt Frame → Viewer-Bild    ──►   Referenz-Frame (Dekoder-Stream), GPU,
--   → cf_<f>.jpg + .ready                              Übereinstimmung in %, Bild löschen
--                     results.txt  ◄───────────────────  "<frame> <sim> <Zeiten…>"
--
-- Pro Timer-Tick nur kurze Schritte: Resolve bleibt bedienbar, Cancel greift sofort.
local M = {}
M.__index = M

function M.start(env, plan)
  if not plan or #plan.frames == 0 then return nil, "Nichts zu prüfen" end
  local self = setmetatable({ env = env, plan = plan, state = "running", sims = {}, compared = 0,
                              total = #plan.frames, started = os.time(), offset = 0,
                              workers = env.workers or 1, times = { still = 0, ref = 0, gpu = 0, metric = 0 },
                              history = {} }, M)
  self.work = string.format("%s/job-%d-%d", env.cache, os.time(), math.random(1000, 9999))
  env.util.mkdirp(self.work)
  local cmd = env.engine.cmd_watch({ engine = env.engine_bin, ffmpeg = env.ffmpeg, dir = self.work, workers = self.workers,
    ref = env.ref.path, ref_start = env.ref_start, fps = env.fps, w = env.width, h = env.height })
  os.execute(env.engine.background(cmd, self.work .. "/engine"))
  self.grabber = env.Grabber.start({ resolve = env.resolve, project = env.project, timeline = env.timeline, app = env.app,
    dir = self.work, frames = plan.frames, fps = env.fps, drop = env.drop, tc = env.tc, now = env.util.now_ms })
  self.t_start = env.util.now_ms()
  return self
end

function M:collect()
  local text = self.env.util.read(self.work .. "/results.txt")
  if not text then return end
  local rows, pos = self.env.engine.parse_results(text, self.offset)
  self.offset = pos
  for _, r in ipairs(rows) do
    if r.error then error("Vergleich bei " .. self.env.tc.from_frames(r.frame, self.env.fps, self.env.drop) .. ": " .. r.error) end
    self.sims[r.frame] = r.sim
    self.compared = self.compared + 1
    local t = self.times
    t.still, t.ref, t.gpu, t.metric = t.still + r.t_still, t.ref + r.t_ref, t.gpu + r.t_gpu, t.metric + r.t_metric
  end
end

function M:tick()
  if self.state ~= "running" then return end
  local ok, err = pcall(function()
    local util = self.env.util
    if util.exists(self.work .. "/engine.done") then
      error("GPU-Engine beendet: " .. util.trim(util.read(self.work .. "/engine.err") or ""))
    end
    self:collect()
    -- Nicht mehr als (Operationen + 2) Bilder auf Halde, dann wartet das Abgreifen
    if self.grabber.i <= #self.plan.frames or self.grabber.pending then
      if (self.grabber.i - 1) - self.compared <= self.workers + 1 then
        local f, e = self.grabber:step()
        if not f and e then error(e) end
        if f then
          util.write(self.work .. string.format("/cf_%08d.ready", f), "")
          self.current = f
        end
      end
    elseif self.compared >= self.total then
      self:progress()
      self.t_end = self.env.util.now_ms()
      self.state = "done"
      self:cleanup()
    end
  end)
  if not ok then
    self.state, self.error = "error", tostring(err)
    self:cleanup()
  end
end

-- Fortschritt + Geschwindigkeit (gleitend über die letzten ~5 s) und Zeitaufteilung pro Frame
function M:progress()
  local g = self.grabber
  if g then self.gstats = { grabbed = g.grabbed, ms_wait = g.ms_wait, ms_export = g.ms_export, fast = g.fast, fallback = g.fallback } end
  local gs = self.gstats or { grabbed = 0, ms_wait = 0, ms_export = 0 }
  local now = self.env.util.now_ms()
  local elapsed = ((self.t_end or now) - self.t_start) / 1000
  local h = self.history
  if self.state == "running" then
    h[#h + 1] = { t = now, n = self.compared }
    while #h > 2 and now - h[1].t > 5000 do table.remove(h, 1) end
  end
  local fps
  if self.state == "running" and #h >= 2 and h[#h].t - h[1].t > 500 then
    fps = (h[#h].n - h[1].n) / ((h[#h].t - h[1].t) / 1000)
  else
    fps = elapsed > 0 and self.compared / elapsed or 0
  end
  local n, gn = math.max(1, self.compared), math.max(1, gs.grabbed)
  local frac = self.compared / math.max(1, self.total)
  return {
    compared = self.compared, total = self.total, fraction = frac, elapsed = elapsed, fps = fps,
    eta = fps > 0 and (self.total - self.compared) / fps or nil,
    current = self.current, segment = self.current and self.plan.owner[self.current], segments = #self.plan.segments,
    ms_playhead = gs.ms_wait / gn, ms_export = gs.ms_export / gn,
    ms_still = self.times.still / n, ms_ref = self.times.ref / n, ms_gpu = self.times.gpu / n, ms_metric = self.times.metric / n,
    fast = gs.fast, fallback = gs.fallback,
  }
end

-- Abweichungen für eine Schwelle (in %), jederzeit neu berechenbar.
--   "all":   aufeinanderfolgende Frames unter der Schwelle bilden Bereiche
--   "shots": ein Shot ist auffällig, wenn eine seiner Stichproben unter der Schwelle liegt
function M:ranges(threshold)
  local E = self.env.engine
  if self.plan.mode == "all" then
    local frames = {}
    for f, s in pairs(self.sims) do frames[#frames + 1] = { frame = f, sim = s } end
    return E.ranges(frames, threshold)
  end
  local out = {}
  for i, s in ipairs(self.plan.segments) do
    local min_sim
    for f = s.first, s.last do
      local v = self.sims[f]
      if v and self.plan.owner[f] == i then min_sim = math.min(min_sim or 100, v) end
    end
    if min_sim and min_sim < threshold then out[#out + 1] = { first = s.first, last = s.last, min_sim = min_sim } end
  end
  return out
end

function M:cancel()
  if self.state ~= "running" then return end
  self:progress()
  self.t_end = self.env.util.now_ms()
  self.state = "cancelled"
  self:cleanup()
end

-- Räumt IMMER auf: Engine beenden, Bilder löschen, Helfer beenden, Playhead/Seite zurück.
function M:cleanup()
  local util = self.env.util
  if self.work then
    util.write(self.work .. "/STOP", "")
    local pid = tonumber(util.trim(util.read(self.work .. "/engine.pid") or ""))
    if pid then os.execute("kill " .. pid .. " 2>/dev/null") end
  end
  if self.grabber then self.grabber:cleanup({ self.work }); self.grabber = nil
  elseif self.work then os.execute("rm -rf " .. util.q(self.work)) end
  self.work = nil
end

return M
