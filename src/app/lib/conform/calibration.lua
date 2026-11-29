-- "Calibrate Difference": misst an einer passenden Stelle, wie groß die
-- Unterschiede zwischen Timeline und Offline-Referenz bei einem perfekten
-- Match sind (Farbe/Gamma, Burn-ins, Kompression). Ergebnis:
--   calib.cube  – Helligkeitsabgleich Timeline -> Referenz
--   floor.pgm   – Grundrauschen je Bildblock (wird später abgezogen)
--   meta.lua    – Schwellwerte und Infos
-- Ablauf: 24 Frames ab Playhead rendern (Resolve) -> 12 Frames bilden das
-- Grundrauschen, 12 weitere prüfen es und bestimmen die Schwellwerte.
local M = {}
M.__index = M

M.FRAMES = 24
M.FLOOR_FRAMES = 12
M.FLOOR_MARGIN = 4

function M.store_dir(env) return env.userdata .. "/calibration/" .. env.timeline_id end

function M.load(env)
  local dir = M.store_dir(env)
  local meta = env.util.deserialize(env.util.read(dir .. "/meta.lua"))
  if not meta then return nil end
  if not (env.util.exists(dir .. "/calib.cube") and env.util.exists(dir .. "/floor.pgm")) then return nil end
  meta.dir = dir
  return meta
end

function M.forget(env)
  os.execute("rm -rf " .. env.util.q(M.store_dir(env)))
end

-- env: { resolve, project, timeline, timeline_id, ref, ffmpeg, util, cache, userdata, Render, engine, calibrate, tc, fps, width, height }
function M.start(env, frame)
  local self = setmetatable({ env = env, frame = frame, state = "rendering" }, M)
  local ref = env.ref
  local last = frame + M.FRAMES - 1
  if frame < env.range_first or last > env.range_last then
    return nil, "An dieser Position fehlen Timeline- oder Referenz-Frames (die nächste Sekunde muss in beiden vorhanden sein)."
  end
  self.work = string.format("%s/calib-%d-%d", env.cache, os.time(), math.random(1000, 9999))
  env.util.mkdirp(self.work .. "/frames")
  self.ref_idx = frame - ref.start
  local r, err = env.Render.start({ resolve = env.resolve, project = env.project, timeline = env.timeline,
    dir = self.work .. "/frames", first = frame, last = last, width = env.width, height = env.height })
  if not r then self:cleanup() return nil, err end
  self.render = r
  return self
end

function M:cleanup()
  if self.render then self.render:cleanup({ self.work }); self.render = nil
  elseif self.work then os.execute("rm -rf " .. self.env.util.q(self.work)) end
  self.work = nil
end

function M:cancel()
  self:cleanup()
  self.state = "cancelled"
end

local function read_bin(path)
  local f = io.open(path, "rb"); if not f then return nil end
  local s = f:read("*a"); f:close(); return s
end

-- Wird vom UI-Timer aufgerufen. Liefert nil (läuft noch) oder Ergebnis-Tabelle.
function M:tick()
  if self.state ~= "rendering" then return nil end
  local st = self.render:poll()
  if st.state == "rendering" then return nil end
  if st.state ~= "complete" then
    self:cleanup(); self.state = "error"
    return { ok = false, message = "Rendern der Kalibrier-Frames fehlgeschlagen (" .. st.state .. ")" }
  end
  local ok, res = pcall(function() return self:compute() end)
  self:cleanup()
  if not ok then self.state = "error"; return { ok = false, message = tostring(res) } end
  self.state = "done"
  return res
end

function M:compute()
  local env, E, C, util = self.env, self.env.engine, self.env.calibrate, self.env.util
  local w, h, n, nf = env.width, env.height, M.FRAMES, M.FLOOR_FRAMES
  local base = { ffmpeg = env.ffmpeg, cwd = self.work, pattern = "frames/cf_%08d.jpg", ref = env.ref.path,
                 fps = env.fps, w = w, h = h, first = self.frame, ref_idx = self.ref_idx, count = n }
  local function with(t) local o = {} for k, v in pairs(base) do o[k] = v end for k, v in pairs(t) do o[k] = v end return o end

  for i = 0, n - 1 do
    if not util.exists(self.work .. "/frames/" .. string.format(env.Render.PATTERN, self.frame + i)) then
      error("Gerenderter Frame fehlt: " .. (self.frame + i))
    end
  end
  local ok, out = util.run(E.cmd_extract(with({ out_tl = "tl.gray", out_ref = "ref.gray" })))
  if not ok then error("ffmpeg (Pixel lesen): " .. out) end
  local tl, ref = read_bin(self.work .. "/tl.gray"), read_bin(self.work .. "/ref.gray")
  if not tl or #tl < n * w * h or not ref or #ref < n * w * h then error("Zu wenige Pixeldaten von ffmpeg") end

  local split = nf * w * h
  local lut = C.histogram_lut(tl:sub(1, split), ref:sub(1, split))
  local diff_before = C.mean_abs_diff(tl, ref)
  local diff_after = C.mean_abs_diff(C.apply_lut(tl, lut), ref)
  util.write(self.work .. "/calib.cube", C.cube_text(lut))

  ok, out = util.run(E.cmd_blocks(with({ lut = "calib.cube", out = "blocks.gray" })))
  if not ok then error("ffmpeg (Differenz): " .. out) end
  local bw, bh = E.BLOCKS_W, E.BLOCKS_H
  local blocks = read_bin(self.work .. "/blocks.gray")
  if not blocks or #blocks < n * bw * bh then error("Zu wenige Differenzdaten von ffmpeg") end
  local fl = C.noise_floor(blocks:sub(1, nf * bw * bh), nf, bw, bh, M.FLOOR_MARGIN)
  local check = C.frame_stats(blocks:sub(nf * bw * bh + 1, n * bw * bh), n - nf, bw * bh, fl)
  local noise_block, noise_avg = 0, 0
  for _, s in ipairs(check) do noise_block = math.max(noise_block, s.max); noise_avg = math.max(noise_avg, s.avg) end

  local meta = {
    frame = self.frame, tc = env.tc.from_frames(self.frame, env.fps, env.drop),
    ref_path = env.ref.path, ref_start = env.ref.start, ref_name = env.ref.name,
    width = w, height = h, fps = env.fps,
    diff_before = diff_before, diff_after = diff_after,
    noise_block = noise_block, noise_avg = noise_avg,
    th_block = math.max(50, noise_block * 2.5 + 25),
    th_avg = math.max(5, noise_avg * 3 + 3),
    created = os.date("%Y-%m-%d %H:%M"),
    suspicious = diff_after > 40 or noise_avg > 12,
  }
  local dir = M.store_dir(env)
  util.mkdirp(dir)
  util.write(dir .. "/calib.cube", C.cube_text(lut))
  util.write(dir .. "/floor.pgm", C.pgm(bw, bh, fl))
  util.write(dir .. "/meta.lua", util.serialize(meta) .. "\n")
  meta.dir = dir
  return { ok = true, meta = meta }
end

return M
