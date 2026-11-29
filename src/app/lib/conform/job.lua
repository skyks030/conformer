-- Orchestrierung des kompletten Vergleichs.
--
--   Resolve rendert die Timeline als JPEG-Sequenz (ein Render-Job)
--        │  Frames erscheinen nacheinander im Arbeitsordner
--        ▼
--   Abschnitte à CHUNK Frames ──► Warteschlange ──► bis zu N ffmpeg-Worker parallel
--        ▲                                             │ Kennzahlen pro Frame
--        └── Frames eines fertigen Abschnitts werden ──┘ sofort gelöscht
--
-- Jeder Abschnitt ist genau einem Worker zugeordnet (Zustand pending →
-- running → done), dadurch wird kein Frame doppelt geprüft. Alles läuft über
-- tick() aus dem UI-Timer: Resolve bleibt bedienbar, Abbruch jederzeit möglich.
local M = {}
M.__index = M

M.CHUNK = 480

function M.default_workers()
  local p = io.popen("sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || sysctl -n hw.physicalcpu 2>/dev/null")
  local n = p and tonumber((p:read("*a") or ""):match("%d+")) or 4
  if p then p:close() end
  return math.max(2, math.min(8, n - 2))
end

-- env wie bei calibration + calib (meta), sensitivity (Faktor), workers
function M.start(env, calib)
  local self = setmetatable({ env = env, calib = calib, state = "running", chunks = {},
                              m_avg = {}, m_max = {}, mismatches = 0,
                              compared = 0, started = os.time() }, M)
  local first, last = env.range_first, env.range_last
  self.first, self.last, self.total = first, last, last - first + 1
  if self.total <= 0 then return nil, "Timeline und Referenz überlappen nicht" end
  self.workers = env.workers or M.default_workers()
  self.th = { block = calib.th_block * (env.sensitivity or 1), avg = calib.th_avg * (env.sensitivity or 1), min_block_run = 2 }
  self.work = string.format("%s/job-%d-%d", env.cache, os.time(), math.random(1000, 9999))
  env.util.mkdirp(self.work .. "/frames")
  env.util.run("cp " .. env.util.q(calib.dir .. "/calib.cube") .. " " .. env.util.q(self.work .. "/calib.cube"))
  env.util.run("cp " .. env.util.q(calib.dir .. "/floor.pgm") .. " " .. env.util.q(self.work .. "/floor.pgm"))
  local chunk = env.chunk_frames or M.CHUNK
  local a, k = first, 0
  while a <= last do
    local b = math.min(last, a + chunk - 1)
    k = k + 1
    self.chunks[k] = { id = k, first = a, last = b, state = "pending" }
    a = b + 1
  end
  local r, err = env.Render.start({ resolve = env.resolve, project = env.project, timeline = env.timeline,
    dir = self.work .. "/frames", first = first, last = last, width = env.width, height = env.height })
  if not r then self:cleanup() return nil, err end
  self.render = r
  self.render_state = { state = "rendering", percent = 0 }
  return self
end

function M:frame_file(f) return self.work .. "/frames/" .. string.format(self.env.Render.PATTERN, f) end

-- Ein Abschnitt ist bereit, wenn alle seine Frames geschrieben sind.
-- Resolve schreibt der Reihe nach: existiert ein späterer Frame, sind die davor fertig.
function M:chunk_ready(c)
  if self.render_state.state == "complete" then return true end
  if c.last + 2 <= self.last then return self.env.util.exists(self:frame_file(c.last + 2)) end
  return false
end

function M:spawn(c)
  local env, E = self.env, self.env.engine
  c.base = string.format("%s/chunk_%05d", self.work, c.id)
  c.metrics = string.format("chunk_%05d.txt", c.id)
  local cmd = E.cmd_compare({ ffmpeg = env.ffmpeg, cwd = self.work, pattern = "frames/" .. env.Render.PATTERN,
    ref = env.ref.path, fps = env.fps, w = env.width, h = env.height, first = c.first,
    ref_idx = c.first - env.ref.start, count = c.last - c.first + 1,
    lut = "calib.cube", floor = "floor.pgm", metrics = c.metrics })
  os.execute(E.background(cmd, c.base))
  c.state, c.started = "running", os.time()
end

function M:collect(c)
  local util = self.env.util
  local code = tonumber(util.trim(util.read(c.base .. ".done") or ""))
  if code ~= 0 then
    c.retries = (c.retries or 0) + 1
    local err = util.trim(util.read(c.base .. ".err") or "")
    if c.retries <= 1 then c.state = "pending"; return end      -- ein neuer Versuch
    error(string.format("Vergleich Abschnitt %d fehlgeschlagen: %s", c.id, err:sub(1, 400)))
  end
  local metrics = self.env.engine.parse_metrics(util.read(self.work .. "/" .. c.metrics))
  local count = c.last - c.first + 1
  if #metrics < count then error(string.format("Abschnitt %d: nur %d von %d Frames ausgewertet", c.id, #metrics, count)) end
  -- Kennzahlen ALLER Frames kompakt speichern: So kann die Empfindlichkeit
  -- nach dem Durchlauf ohne neuen Vergleich geändert werden.
  local off = c.first - self.first
  for i = 1, count do
    local m = metrics[i]
    self.m_avg[off + i], self.m_max[off + i] = m.avg, m.max
    if self.env.engine.is_mismatch(m, self.th) then self.mismatches = self.mismatches + 1 end
  end
  -- Aufräumen: Frames und Hilfsdateien dieses Abschnitts löschen
  for f = c.first, c.last do os.remove(self:frame_file(f)) end
  for _, ext in ipairs({ ".done", ".err", ".pid" }) do os.remove(c.base .. ext) end
  os.remove(self.work .. "/" .. c.metrics)
  c.state = "done"
  self.compared = self.compared + count
  if not self.first_done then self.first_done = os.time() end
end

-- Abweichungs-Bereiche für beliebige Schwellwerte (aus den gespeicherten Kennzahlen)
function M:ranges(th)
  local frames = {}
  for i = 1, self.total do
    local mx, av = self.m_max[i], self.m_avg[i]
    if mx and self.env.engine.is_mismatch({ max = mx, avg = av }, th) then
      frames[#frames + 1] = { frame = self.first + i - 1, max = mx, avg = av }
    end
  end
  return self.env.engine.ranges(frames, th)
end

function M:running_count()
  local n = 0
  for _, c in ipairs(self.chunks) do if c.state == "running" then n = n + 1 end end
  return n
end

-- Fortschritt für die Anzeige
function M:progress()
  local elapsed = os.time() - self.started
  local frac = self.total > 0 and self.compared / self.total or 0
  -- Restzeit: aus Vergleichs- UND Render-Fortschritt geschätzt (der langsamere zählt).
  -- Das Rendern ist meist der Engpass, deshalb gibt es so früh eine Schätzung.
  local rf = (self.render_state and self.render_state.percent or 0) / 100
  if self.render_state and self.render_state.state == "complete" then rf = 1 end
  local eta
  if elapsed >= 2 then
    local e1 = frac > 0 and elapsed / frac * (1 - frac) or nil
    local e2 = (rf > 0 and rf < 1) and elapsed / rf * (1 - rf) or nil
    if e1 or e2 then eta = math.max(e1 or 0, e2 or 0) end
  end
  return { compared = self.compared, total = self.total, fraction = frac, elapsed = elapsed, eta = eta,
           render_percent = self.render_state and self.render_state.percent or 0,
           running = self:running_count(), mismatches = self.mismatches }
end

function M:tick()
  if self.state ~= "running" then return end
  local ok, err = pcall(function()
    self.render_state = self.render:poll()
    if self.render_state.state == "failed" or self.render_state.state == "cancelled" then
      error("Resolve-Rendern abgebrochen (" .. self.render_state.state .. ")")
    end
    for _, c in ipairs(self.chunks) do
      if c.state == "running" and self.env.util.exists(c.base .. ".done") then self:collect(c) end
    end
    local free = self.workers - self:running_count()
    for _, c in ipairs(self.chunks) do
      if free <= 0 then break end
      if c.state == "pending" and self:chunk_ready(c) then self:spawn(c); free = free - 1 end
    end
    local all_done = true
    for _, c in ipairs(self.chunks) do if c.state ~= "done" then all_done = false break end end
    if all_done then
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

function M:kill_workers()
  for _, c in ipairs(self.chunks) do
    if c.state == "running" then
      local pid = tonumber(self.env.util.trim(self.env.util.read(c.base .. ".pid") or ""))
      if pid then os.execute("kill " .. pid .. " 2>/dev/null") end
      c.state = "cancelled"
    end
  end
end

function M:cancel()
  if self.state ~= "running" then return end
  self.state = "cancelled"
  self:cleanup()
end

-- Räumt IMMER vollständig auf: Worker, Render-Job, Render-Einstellungen, Dateien.
function M:cleanup()
  self:kill_workers()
  if self.render then self.render:cleanup({ self.work }); self.render = nil
  elseif self.work then os.execute("rm -rf " .. self.env.util.q(self.work)) end
  self.work = nil
end

return M
