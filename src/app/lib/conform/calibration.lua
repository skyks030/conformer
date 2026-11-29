-- "Calibrate Difference": Ab dem Playhead werden 16 Viewer-Bilder geholt
-- (Timeline und Offline-Referenz müssen dort identisch sein). Die GPU-Engine
-- berechnet daraus Helligkeitsabgleich (lut.txt), Grundrauschen je Bildblock
-- (floor.txt) und Schwellwerte. 8 Frames bilden das Grundrauschen, 8 prüfen es.
local M = {}
M.__index = M

M.FRAMES = 16
M.FLOOR_FRAMES = 8

function M.store_dir(env) return env.userdata .. "/calibration/" .. env.timeline_id end

function M.load(env)
  local dir = M.store_dir(env)
  local meta = env.util.deserialize(env.util.read(dir .. "/meta.lua"))
  if not meta then return nil end
  if not (env.util.exists(dir .. "/lut.txt") and env.util.exists(dir .. "/floor.txt")) then return nil end
  meta.dir = dir
  return meta
end

-- env: siehe session:env()
function M.start(env, frame)
  local last = frame + M.FRAMES - 1
  if frame < env.range_first or last > env.range_last then
    return nil, "An dieser Position fehlen Timeline- oder Referenz-Frames (die nächsten 16 Frames müssen in beiden vorhanden sein)."
  end
  local self = setmetatable({ env = env, frame = frame, state = "grabbing" }, M)
  self.work = string.format("%s/calib-%d-%d", env.cache, os.time(), math.random(1000, 9999))
  env.util.mkdirp(self.work)
  self.grabber = env.Grabber.start({ resolve = env.resolve, project = env.project, timeline = env.timeline,
    dir = self.work, first = frame, last = last, fps = env.fps, drop = env.drop, tc = env.tc })
  return self
end

function M:cleanup()
  if self.pid then os.execute("kill " .. self.pid .. " 2>/dev/null") end
  if self.grabber then self.grabber:cleanup({ self.work }); self.grabber = nil
  elseif self.work then os.execute("rm -rf " .. self.env.util.q(self.work)) end
  self.work = nil
end

function M:cancel() self:cleanup(); self.state = "cancelled" end

-- Fortschritt 0..1 für die Anzeige
function M:fraction()
  if self.state == "grabbing" and self.grabber then return (self.grabber.i - 1) / M.FRAMES * 0.8 end
  return 0.9
end

-- Vom UI-Timer aufgerufen. Liefert nil (läuft noch) oder Ergebnis-Tabelle.
function M:tick()
  local env, util = self.env, self.env.util
  if self.state == "grabbing" then
    local st = self.grabber:poll()                 -- ein Viewer-Bild pro Tick
    if st.state == "failed" then
      self:cleanup(); self.state = "error"
      return { ok = false, message = st.error or "Viewer-Bild nicht lesbar" }
    end
    if st.state == "complete" then
      self.out = self.work .. "/out"
      local cmd = env.engine.cmd_calibrate({ engine = env.engine_bin, ffmpeg = env.ffmpeg, dir = self.work,
        first = self.frame, count = M.FRAMES, floor_count = M.FLOOR_FRAMES, out = self.out,
        ref = env.ref.path, ref_start = env.ref.start, fps = env.fps, w = env.width, h = env.height })
      os.execute(env.engine.background(cmd, self.work .. "/engine"))
      self.state = "computing"
    end
    return nil
  end
  if self.state ~= "computing" then return nil end
  local done = util.read(self.work .. "/engine.done")
  if not done then return nil end
  local code = tonumber(util.trim(done))
  if code ~= 0 then
    local err = util.trim(util.read(self.work .. "/engine.err") or "")
    self:cleanup(); self.state = "error"
    return { ok = false, message = "GPU-Engine: " .. err }
  end
  local meta = env.engine.parse_meta(util.read(self.out .. "/meta.txt"))
  meta.suspicious = meta.suspicious == 1
  meta.frame, meta.tc = self.frame, env.tc.from_frames(self.frame, env.fps, env.drop)
  meta.ref_path, meta.ref_start, meta.ref_name = env.ref.path, env.ref.start, env.ref.name
  meta.width, meta.height, meta.fps = env.width, env.height, env.fps
  meta.created = os.date("%Y-%m-%d %H:%M")
  local dir = M.store_dir(env)
  util.mkdirp(dir)
  util.run("cp " .. util.q(self.out .. "/lut.txt") .. " " .. util.q(self.out .. "/floor.txt") .. " " .. util.q(dir .. "/"))
  util.write(dir .. "/meta.lua", util.serialize(meta) .. "\n")
  meta.dir = dir
  self:cleanup()
  self.state = "done"
  return { ok = true, meta = meta }
end

return M
