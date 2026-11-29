-- Holt Bilder direkt aus dem Resolve-Viewer: Playhead auf den Frame setzen,
-- aktuelles Viewer-Bild abgreifen (Project:ExportCurrentFrameAsStill).
-- Kein Render-Job, keine Render-Einstellungen. Ein Frame nach dem anderen.
local M = {}
M.__index = M
M.PATTERN = "cf_%08d.jpg"

local VIEWER_PAGES = { edit = true, cut = true, color = true }

-- opts: { resolve, project, timeline, dir, frames = {…} | first/last, fps, drop, tc }
function M.start(opts)
  local self = setmetatable({ opts = opts, i = 1 }, M)
  if opts.frames then
    self.frames = opts.frames
  else
    self.frames = {}
    for f = opts.first, opts.last do self.frames[#self.frames + 1] = f end
  end
  self.prev_page = opts.resolve:GetCurrentPage()
  if not VIEWER_PAGES[self.prev_page] then opts.resolve:OpenPage("edit") end
  self.prev_tc = opts.timeline:GetCurrentTimecode()
  return self
end

function M.frame_path(dir, frame) return string.format("%s/" .. M.PATTERN, dir, frame) end

function M:done() return self.i > #self.frames end

-- Nächsten Frame abgreifen. Liefert frame, pfad oder nil, fehler.
function M:grab_next()
  local f = self.frames[self.i]
  if not f then return nil, "keine Frames mehr" end
  local o = self.opts
  local tc = o.tc.from_frames(f, o.fps, o.drop)
  if not o.timeline:SetCurrentTimecode(tc) then return nil, "Playhead konnte nicht auf " .. tc .. " gesetzt werden" end
  local path = M.frame_path(o.dir, f)
  if not o.project:ExportCurrentFrameAsStill(path) then return nil, "Viewer-Bild bei " .. tc .. " nicht lesbar" end
  self.i = self.i + 1
  return f, path
end

-- Kompatibel zur Kalibrierung: pro Aufruf ein Frame
function M:poll()
  if not self:done() then
    local f, err = self:grab_next()
    if not f then return { state = "failed", percent = 0, error = err } end
  end
  local pct = math.floor((self.i - 1) / math.max(1, #self.frames) * 100)
  return { state = self:done() and "complete" or "rendering", percent = pct }
end

-- Playhead und Seite zurückstellen, Arbeitsordner löschen.
function M:cleanup(dirs)
  local o = self.opts
  if self.prev_tc then pcall(o.timeline.SetCurrentTimecode, o.timeline, self.prev_tc) end
  if self.prev_page and o.resolve:GetCurrentPage() ~= self.prev_page then pcall(o.resolve.OpenPage, o.resolve, self.prev_page) end
  for _, d in ipairs(dirs or {}) do os.execute("rm -rf '" .. d:gsub("'", "'\\''") .. "'") end
end

return M
