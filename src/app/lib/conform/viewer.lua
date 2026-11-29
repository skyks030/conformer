-- Holt Bilder direkt aus dem Resolve-Viewer – ohne Rendern.
--
-- Schnellweg: Resolve bewegt den Playhead bei SetCurrentTimecode sofort, der Aufruf
-- kehrt aber erst ~0,45 s später zurück. Deshalb setzen mehrere Helfer-Prozesse
-- (bin/mover.lua) den Playhead reihum; das Plugin wartet nur, bis der Playhead
-- angekommen ist (~50–130 ms), und exportiert das Viewer-Bild (~25 ms).
-- Ohne externes Scripting (Resolve-Einstellung) fällt es auf den direkten, langsamen Weg zurück.
local M = {}
M.__index = M
M.PATTERN = "cf_%08d.jpg"
M.MOVERS = 16
M.FUSCRIPT = "/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents/Libraries/Fusion/fuscript"
M.TIMEOUT = 4       -- Sekunden, bis der Schnellweg als gescheitert gilt

local VIEWER_PAGES = { edit = true, cut = true, color = true }
local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

-- opts: { resolve, project, timeline, dir, frames | first/last, fps, drop, tc, app, fast }
function M.start(opts)
  local self = setmetatable({ opts = opts, i = 1, movers = {}, next_mover = 1, fast = opts.fast ~= false,
                              grabbed = 0, ms_wait = 0, ms_export = 0, now = opts.now or function() return os.time() * 1000 end }, M)
  if opts.frames then
    self.frames = opts.frames
  else
    self.frames = {}
    for f = opts.first, opts.last do self.frames[#self.frames + 1] = f end
  end
  self.prev_page = opts.resolve:GetCurrentPage()
  if not VIEWER_PAGES[self.prev_page] then opts.resolve:OpenPage("edit") end
  self.prev_tc = opts.timeline:GetCurrentTimecode()
  if self.fast and opts.app then
    local f = io.open(M.FUSCRIPT, "r")
    if f then
      f:close()
      for i = 1, M.MOVERS do
        self.movers[i] = io.popen(q(M.FUSCRIPT) .. " -l lua " .. q(opts.app .. "/bin/mover.lua") .. " >/dev/null 2>&1", "w")
      end
    else
      self.fast = false
    end
  end
  return self
end

function M.frame_path(dir, frame) return string.format("%s/" .. M.PATTERN, dir, frame) end
function M:done() return self.i > #self.frames and not self.pending end
function M:tc(f) return self.opts.tc.from_frames(f, self.opts.fps, self.opts.drop) end

-- Schritt der Zustandsmaschine (pro Timer-Tick aufrufen, blockiert nie lange).
-- Liefert frame, pfad wenn ein Bild fertig ist; nil (noch nichts); oder nil, fehler.
function M:step()
  local o = self.opts
  if not self.pending then
    local f = self.frames[self.i]
    if not f then return nil end
    self.pending, self.target, self.since = f, self:tc(f), os.time()
    self.t0 = self.now()
    self.i = self.i + 1
    if self.fast then
      local m = self.movers[self.next_mover]
      self.next_mover = self.next_mover % #self.movers + 1
      m:write(self.target, "\n"); m:flush()
    else
      if not o.timeline:SetCurrentTimecode(self.target) then return nil, "Playhead konnte nicht auf " .. self.target .. " gesetzt werden" end
    end
  end
  if o.timeline:GetCurrentTimecode() ~= self.target then
    if self.fast and os.time() - self.since > M.TIMEOUT then
      -- Helfer reagieren nicht (z. B. externes Scripting aus) -> direkter Weg
      self.fast, self.fallback = false, true
      self:stop_movers()
      o.timeline:SetCurrentTimecode(self.target)
    end
    return nil
  end
  local f, path = self.pending, M.frame_path(o.dir, self.pending)
  local t1 = self.now()
  if not o.project:ExportCurrentFrameAsStill(path) then return nil, "Viewer-Bild bei " .. self.target .. " nicht lesbar" end
  local t2 = self.now()
  self.ms_wait, self.ms_export, self.grabbed = self.ms_wait + (t1 - self.t0), self.ms_export + (t2 - t1), self.grabbed + 1
  self.pending = nil
  return f, path
end

-- Für Einzelbilder (Check Current Frame / Kalibrier-Kompatibilität): blockierend
function M:grab_current(path)
  return self.opts.project:ExportCurrentFrameAsStill(path)
end

function M:stop_movers()
  for _, m in ipairs(self.movers) do pcall(function() m:write("QUIT\n"); m:flush() end) end
  for _, m in ipairs(self.movers) do pcall(m.close, m) end
  self.movers = {}
end

-- Playhead und Seite zurückstellen, Helfer beenden, Arbeitsordner löschen.
function M:cleanup(dirs)
  local o = self.opts
  self:stop_movers()
  if self.prev_tc then pcall(o.timeline.SetCurrentTimecode, o.timeline, self.prev_tc) end
  if self.prev_page and o.resolve:GetCurrentPage() ~= self.prev_page then pcall(o.resolve.OpenPage, o.resolve, self.prev_page) end
  for _, d in ipairs(dirs or {}) do os.execute("rm -rf " .. q(d)) end
end

return M
