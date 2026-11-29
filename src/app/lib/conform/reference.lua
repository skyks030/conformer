-- Ermittelt die Offline-Referenz, die in Resolve mit der Timeline verknüpft ist
-- (Media Pool › Rechtsklick auf die Timeline › Timelines › Link Offline Reference Clip).
--
-- Die Scripting-API gibt diese Verknüpfung nicht heraus. Resolve speichert sie aber
-- in der Timeline (<OfflineClip>Clip-ID</OfflineClip>, <OfflineFrameOffset>). Deshalb
-- wird die Timeline kurz als .drt exportiert, die ID gelesen und der Clip im Media Pool gesucht.
local M = {}

local function num(v) return tonumber((tostring(v or ""):gsub(",", "."))) end

local function find_clip(folder, id)
  for _, c in ipairs(folder:GetClipList() or {}) do
    if c:GetUniqueId() == id then return c end
  end
  for _, sub in ipairs(folder:GetSubFolderList() or {}) do
    local c = find_clip(sub, id)
    if c then return c end
  end
end

-- Liest OfflineClip/OfflineFrameOffset aus dem DRT-Export. Liefert id, offset oder nil.
function M.read_link(env)
  local util = env.util
  local dir = string.format("%s/drt-%d-%d", env.cache, os.time(), math.random(1000, 9999))
  util.mkdirp(dir)
  local ok = env.timeline:Export(dir .. "/tl.drt", env.resolve.EXPORT_DRT)
  local text = ""
  if ok then
    util.run("cd " .. util.q(dir) .. " && /usr/bin/ditto -x -k tl.drt x")
    text = util.exec("grep -h -o -E '<OfflineClip>[^<]*</OfflineClip>|<OfflineFrameOffset>[^<]*</OfflineFrameOffset>' -r " .. util.q(dir .. "/x"))
  end
  os.execute("rm -rf " .. util.q(dir))
  if not ok then return nil, nil, "Timeline konnte nicht gelesen werden (DRT-Export)" end
  local id = text:match("<OfflineClip>([^<]+)</OfflineClip>")
  local offset = tonumber(text:match("<OfflineFrameOffset>(%-?%d+)</OfflineFrameOffset>")) or 0
  if not id or id == "" or not id:match("%x") or id:match("^[0%-]+$") then return nil end
  return id, offset
end

-- Liefert Beschreibung der verknüpften Referenz oder nil, grund
function M.linked(env)
  local id, offset, err = M.read_link(env)
  if err then return nil, err end
  if not id then return nil, "none" end
  local item = find_clip(env.project:GetMediaPool():GetRootFolder(), id)
  if not item then return nil, "Verknüpfter Referenzclip nicht im Media Pool gefunden" end
  local p = item:GetClipProperty() or {}
  local w, h = tostring(p["Resolution"] or ""):match("(%d+)%s*x%s*(%d+)")
  local d = {
    name = item:GetName(), id = id, path = p["File Path"], fps = num(p["FPS"]),
    start_tc = p["Start TC"], frames = num(p["Frames"]), width = tonumber(w), height = tonumber(h),
    offset = offset,
  }
  if not d.path or d.path == "" then return nil, "Referenzclip hat keine Datei" end
  return d
end

return M
