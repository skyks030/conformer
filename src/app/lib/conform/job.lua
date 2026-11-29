-- Ablauf des Vergleichs – ohne Rendern:
--
--   Plugin (seriell, ein Bild pro Timer-Tick):        GPU-Engine (N parallele Operationen):
--   Playhead setzen → Viewer-Bild → cf_<f>.ready  ──►  Referenz-Frame dekodieren (VideoToolbox),
--                                                      Difference auf der GPU, Bild löschen,
--                     results.txt  ◄──────────────────  "<frame> <avg> <max>" anhängen
--
-- Zwischen zwei Bildern verarbeitet das Fenster seine Ereignisse: Resolve
-- bleibt bedienbar, Cancel greift sofort. Jeder Frame wird genau einmal geprüft.
local M = {}
M.__index = M

-- plan: von sampler.plan (frames, segments, owner, mode)
function M.start(env, calib, plan)
  if not plan or #plan.frames == 0 then return nil, "Nichts zu prüfen" end
  local self = setmetatable({ env = env, calib = calib, plan = plan, state = "running",
                              metrics = {}, compared = 0, total = #plan.frames, started = os.time(),
                              mismatches = 0, offset = 0, workers = env.workers or 1 }, M)
  self.th = { block = calib.th_block * (env.sensitivity or 1), avg = calib.th_avg * (env.sensitivity or 1), min_block_run = 2 }
  self.work = string.format("%s/job-%d-%d", env.cache, os.time(), math.random(1000, 9999))
  env.util.mkdirp(self.work)
  local cmd = env.engine.cmd_watch({ engine = env.engine_bin, ffmpeg = env.ffmpeg, dir = self.work, calib = calib.dir,
    workers = self.workers, ref = env.ref.path, ref_start = env.ref.start, fps = env.fps, w = env.width, h = env.height })
  os.execute(env.engine.background(cmd, self.work .. "/engine"))
  self.grabber = env.Grabber.start({ resolve = env.resolve, project = env.project, timeline = env.timeline,
    dir = self.work, frames = plan.frames, fps = env.fps, drop = env.drop, tc = env.tc })
  return self
end

function M:grabbed() return self.grabber and (self.grabber.i - 1) or self.total end

-- Neue Ergebnisse der Engine einlesen
function M:collect()
  local text = self.env.util.read(self.work .. "/results.txt")
  if not text then return end
  local rows, pos = self.env.engine.parse_results(text, self.offset)
  self.offset = pos
  for _, r in ipairs(rows) do
    if r.error then error("Vergleich bei " .. self.env.tc.from_frames(r.frame, self.env.fps, self.env.drop) .. ": " .. r.error) end
    self.metrics[r.frame] = { avg = r.avg, max = r.max }
    if self.env.engine.is_mismatch(r, self.th) then self.mismatches = self.mismatches + 1 end
    self.compared = self.compared + 1
  end
end

function M:tick()
  if self.state ~= "running" then return end
  local ok, err = pcall(function()
    local util = self.env.util
    if util.exists(self.work .. "/engine.done") and not self.stopping then
      error("GPU-Engine beendet: " .. util.trim(util.read(self.work .. "/engine.err") or ""))
    end
    self:collect()
    -- Höchstens (Operationen + 1) Bilder warten lassen, dann erst das nächste holen
    if not self.grabber:done() and (self:grabbed() - self.compared) <= self.workers then
      local f, path = self.grabber:grab_next()
      if not f then error(path) end
      util.write(self.work .. string.format("/cf_%08d.ready", f), "")
      self.current = f
    end
    if self.grabber:done() and self.compared >= self.total then
      self.stopping = true
      util.write(self.work .. "/STOP", "")
      self.result_ranges = self:ranges(self.th)
      self.state = "done"
      self:cleanup()
    end
  end)
  if not ok then
    self.state, self.error = "error", tostring(err)
    self:cleanup()
  end
end

function M:progress()
  local elapsed = os.time() - self.started
  local frac = self.compared / math.max(1, self.total)
  local eta
  if self.compared > 0 and elapsed >= 2 then eta = elapsed / self.compared * (self.total - self.compared) end
  local seg = self.current and self.plan.owner[self.current]
  return { compared = self.compared, total = self.total, fraction = frac, elapsed = elapsed, eta = eta,
           current = self.current, segment = seg, segments = #self.plan.segments, mismatches = self.mismatches }
end

-- Abweichungen für beliebige Schwellwerte (aus den gespeicherten Messwerten).
--   Modus "all":   aufeinanderfolgende abweichende Frames werden zu Bereichen
--   Modus "shots": ein Shot ist auffällig, wenn eine Stichprobe als ganzes Bild
--                  abweicht oder mind. 2 Stichproben in Teilbereichen abweichen
function M:ranges(th)
  local E = self.env.engine
  if self.plan.mode == "all" then
    local frames = {}
    for f, m in pairs(self.metrics) do frames[#frames + 1] = { frame = f, avg = m.avg, max = m.max } end
    return E.ranges(frames, th)
  end
  local out = {}
  for i, s in ipairs(self.plan.segments) do
    local hits, samples, peak, peak_avg, whole = 0, 0, 0, 0, false
    for f = s.first, s.last do
      local m = self.metrics[f]
      if m and self.plan.owner[f] == i then
        samples = samples + 1
        if E.is_mismatch(m, th) then
          hits = hits + 1
          peak, peak_avg = math.max(peak, m.max), math.max(peak_avg, m.avg)
          if m.avg > th.avg then whole = true end
        end
      end
    end
    if hits > 0 and (whole or hits >= math.min(th.min_block_run or 2, samples)) then
      out[#out + 1] = { first = s.first, last = s.last, peak = peak, peak_avg = peak_avg, hits = hits, samples = samples }
    end
  end
  return out
end

function M:cancel()
  if self.state ~= "running" then return end
  self.state = "cancelled"
  self:cleanup()
end

-- Räumt IMMER auf: Engine beenden, Bilder löschen, Playhead/Seite zurück.
function M:cleanup()
  local util = self.env.util
  if self.work then
    if not self.stopping then util.write(self.work .. "/ABORT", "") end
    local pid = tonumber(util.trim(util.read(self.work .. "/engine.pid") or ""))
    if pid then os.execute("kill " .. pid .. " 2>/dev/null") end   -- Engine immer beenden
  end
  if self.grabber then self.grabber:cleanup({ self.work }); self.grabber = nil
  elseif self.work then os.execute("rm -rf " .. util.q(self.work)) end
  self.work = nil
end

return M
