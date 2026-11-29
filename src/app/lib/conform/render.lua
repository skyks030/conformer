-- Lässt Resolve Timeline-Frames als kleine JPEG-Sequenz rendern.
-- Die Render-Einstellungen des Nutzers werden vorher als Preset gesichert
-- und danach wiederhergestellt.
local M = {}
M.__index = M
M.PREFIX = "Conformer_Backup_"
M.log = function() end   -- wird von der Sitzung auf util.log gesetzt

-- Resolve stoppt/beendet das Rendern asynchron. Was in diesem Moment noch
-- nicht geht (Einstellungen zurückladen, Ordner löschen, Seite zurückstellen),
-- wird hier vorgemerkt und von housekeeping() erledigt, sobald Resolve fertig ist.
M.pending = {}

local function rmdir(dir) if dir then os.execute("rm -rf '" .. dir:gsub("'", "'\\''") .. "'") end end

local function job_exists(p, id)
  for _, j in pairs(p:GetRenderJobList() or {}) do if type(j) == "table" and j.JobId == id then return true end end
  return false
end

local function finish_pending(e)
  local p = e.project
  if e.job then
    if job_exists(p, e.job) and not p:DeleteRenderJob(e.job) then return false end
    e.job = nil
  end
  if e.preset then
    local loaded = p:LoadRenderPreset(e.preset)
    local deleted = loaded and p:DeleteRenderPreset(e.preset)
    if not deleted then return false end
    e.preset = nil
  end
  for _, d in ipairs(e.dirs or {}) do rmdir(d) end
  e.dirs = nil
  if e.prev_page and e.resolve and e.resolve:GetCurrentPage() == "deliver" then e.resolve:OpenPage(e.prev_page) end
  return true
end

-- Wird regelmäßig im Leerlauf aufgerufen. Liefert Anzahl offener Aufgaben.
function M.housekeeping(project, sweep)
  if not project then return #M.pending end
  if project:IsRenderingInProgress() then return #M.pending end
  local still = {}
  for _, e in ipairs(M.pending) do
    local ok, done = pcall(finish_pending, e)
    if not (ok and done) and os.time() - e.since < 120 then still[#still + 1] = e end
    -- Seite noch ein paar Sekunden beobachten: Resolve springt mitunter verspätet auf Deliver
    if ok and done and os.time() - e.since < 6 then e.preset = nil; still[#still + 1] = e end
  end
  M.pending = still
  if sweep and #M.pending == 0 then
    -- verwaiste Backups früherer Sitzungen (nur wenn nichts mehr wiederherzustellen ist)
    local n = 0
    for _, name in pairs(project:GetRenderPresetList() or {}) do
      if type(name) == "string" and name:sub(1, #M.PREFIX) == M.PREFIX and project:DeleteRenderPreset(name) then n = n + 1 end
    end
    if n > 0 then M.log("Verwaiste Backup-Presets entfernt:", n) end
  end
  return #M.pending
end

-- opts: { resolve, project, timeline, dir, first, last, width, height }
function M.start(opts)
  local self = setmetatable({ opts = opts, status = "starting" }, M)
  local p = opts.project
  M.housekeeping(p, true)
  self.prev_page = opts.resolve:GetCurrentPage()
  self.preset = M.PREFIX .. os.time() .. "_" .. math.random(1000, 9999)
  self.preset_saved = p:SaveAsNewRenderPreset(self.preset) and true or false
  self.prev_format = p:GetCurrentRenderFormatAndCodec()
  if not p:SetCurrentRenderFormatAndCodec("jpg", "YUV444_8") then
    return nil, "Konnte Renderformat JPEG nicht setzen"
  end
  p:SetCurrentRenderMode(1)
  local ok = p:SetRenderSettings({
    SelectAllFrames = false, MarkIn = opts.first, MarkOut = opts.last,
    TargetDir = opts.dir, CustomName = "cf_",
    FormatWidth = opts.width, FormatHeight = opts.height,
    ExportVideo = true, ExportAudio = false,
  })
  if not ok then self:restore() return nil, "Render-Einstellungen wurden abgelehnt" end
  self.job = p:AddRenderJob()
  if not self.job then self:restore() return nil, "Render-Job konnte nicht angelegt werden" end
  if not p:StartRendering({ self.job }, false) then
    self:cleanup()
    return nil, "Rendern konnte nicht gestartet werden"
  end
  self.status = "rendering"
  -- Resolve springt zum Rendern auf die Deliver-Seite – zurück zur vorherigen Seite
  if self.prev_page and self.prev_page ~= "deliver" then opts.resolve:OpenPage(self.prev_page) end
  return self
end

-- Bildpfad eines Timeline-Frames
function M.frame_path(dir, frame) return string.format("%s/cf_%08d.jpg", dir, frame) end
M.PATTERN = "cf_%08d.jpg"

-- { state = "rendering"|"complete"|"failed"|"cancelled", percent = 0..100 }
function M:poll()
  if not self.job then return { state = self.status, percent = 0 } end
  local st = self.opts.project:GetRenderJobStatus(self.job) or {}
  local js = tostring(st.JobStatus or "")
  local state = "rendering"
  if js == "Complete" then state = "complete"
  elseif js == "Failed" then state = "failed"
  elseif js == "Cancelled" then state = "cancelled" end
  self.status = state
  return { state = state, percent = tonumber(st.CompletionPercentage) or 0, error = st.Error }
end

function M:stop()
  local p = self.opts.project
  if p:IsRenderingInProgress() then p:StopRendering() end
end

-- Stoppt, entfernt den Job aus der Render-Queue und stellt die Einstellungen
-- wieder her. dirs: Arbeitsordner, die (ggf. verzögert) gelöscht werden.
function M:cleanup(dirs)
  local p = self.opts.project
  if p:IsRenderingInProgress() then p:StopRendering() end
  local e = { project = p, resolve = self.opts.resolve, prev_page = self.prev_page, dirs = dirs or {}, since = os.time(),
              preset = self.preset_saved and self.preset or nil }
  if self.job and not p:DeleteRenderJob(self.job) then e.job = self.job end   -- später erneut
  self.job = nil
  self.preset_saved = false
  if not e.preset and self.prev_format and self.prev_format.format then
    p:SetCurrentRenderFormatAndCodec(self.prev_format.format, self.prev_format.codec)
  end
  for _, d in ipairs(e.dirs) do rmdir(d) end   -- sofort versuchen …
  M.pending[#M.pending + 1] = e                -- … und nach Render-Ende sicherstellen
  M.housekeeping(p)
end

return M
