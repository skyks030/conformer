-- Findet die Offline-Referenz der aktuellen Timeline.
--
-- Die Resolve-API bietet keine offizielle Funktion "verknüpfte Offline-Referenz".
-- Deshalb werden mehrere Hinweise kombiniert und als Kandidatenliste geliefert:
--   1. Eigenschaft "Offline Reference" der Timeline (falls Resolve sie füllt)
--   2. Eigenschaft "Offline Reference" eines Clips
--   3. Timecode-Abdeckung: Der Clip deckt den Timecode-Bereich der Timeline ab
--   4. Ähnliche Dauer, Name enthält "ref", "offline", "avid" …
-- Die Auswahl des Nutzers wird pro Timeline gespeichert und hat Vorrang.
local M = {}

local function num(v) return tonumber((tostring(v or ""):gsub(",", "."))) end

local VIDEO_TYPES = { ["Video"] = true, ["Video + Audio"] = true }

-- Alle Clips des Media Pools (rekursiv)
function M.all_clips(media_pool)
  local out = {}
  local function walk(folder, path)
    for _, c in ipairs(folder:GetClipList() or {}) do out[#out + 1] = { item = c, folder = path } end
    for _, sub in ipairs(folder:GetSubFolderList() or {}) do walk(sub, path .. "/" .. sub:GetName()) end
  end
  walk(media_pool:GetRootFolder(), "")
  return out
end

-- Liest die für den Vergleich nötigen Clip-Daten
function M.describe(item, tc)
  local p = item:GetClipProperty() or {}
  local fps = num(p["FPS"])
  local w, h = tostring(p["Resolution"] or ""):match("(%d+)%s*x%s*(%d+)")
  local d = {
    name = item:GetName(),
    id = item.GetUniqueId and item:GetUniqueId() or item:GetName(),
    type = p["Type"],
    path = p["File Path"],
    fps = fps,
    start_tc = p["Start TC"],
    frames = num(p["Frames"]),
    width = tonumber(w), height = tonumber(h),
    offline_flag = p["Offline Reference"],
  }
  if fps and d.start_tc then d.start = tc.to_frames(d.start_tc, fps) end
  return d
end

-- Bewertet Kandidaten. tl = { start=, finish=, fps=, linked_name= }
function M.score(d, tl)
  local score, why = 0, {}
  if not VIDEO_TYPES[d.type] or not d.path or d.path == "" then return nil end
  if tl.linked_name and tl.linked_name ~= "" and (tl.linked_name == d.name or tl.linked_name == d.id) then
    score = score + 1000; why[#why + 1] = "mit Timeline verknüpft"
  end
  local flag = tostring(d.offline_flag or ""):lower()
  if flag ~= "" and flag ~= "0" and flag ~= "false" and flag ~= "no" and flag ~= "nein" then
    score = score + 200; why[#why + 1] = "als Offline-Referenz markiert"
  end
  if d.fps and tl.fps and math.abs(d.fps - tl.fps) > 0.01 then
    score = score - 500; why[#why + 1] = "andere Framerate"
  end
  local coverage = 0
  if d.start and d.frames and tl.finish > tl.start then
    local a = math.max(d.start, tl.start)
    local b = math.min(d.start + d.frames, tl.finish)
    coverage = math.max(0, b - a) / (tl.finish - tl.start)
    score = score + math.floor(coverage * 300)
    if coverage > 0 then why[#why + 1] = string.format("deckt %d %% der Timeline ab", math.floor(coverage * 100 + 0.5)) end
    local len_ratio = d.frames / (tl.finish - tl.start)
    if len_ratio > 0.9 and len_ratio < 1.2 then score = score + 50 end
  end
  local lname = (d.name or ""):lower()
  for _, hint in ipairs({ "ref", "offline", "avid", "export", "review", "referenz" }) do
    if lname:find(hint, 1, true) then score = score + 40; why[#why + 1] = "Name enthält '" .. hint .. "'"; break end
  end
  d.coverage, d.score, d.reasons = coverage, score, why
  return d
end

-- Liefert sortierte Kandidaten (beste zuerst).
function M.candidates(project, timeline, tc)
  local s = timeline:GetSetting() or {}
  local fps = num(s.timelineFrameRate) or 24
  local start = timeline:GetStartFrame()
  local tlinfo = { start = start, finish = timeline:GetEndFrame(), fps = fps }
  local tl_item = timeline.GetMediaPoolItem and timeline:GetMediaPoolItem()
  if tl_item then tlinfo.linked_name = tl_item:GetClipProperty("Offline Reference") end
  local list = {}
  for _, c in ipairs(M.all_clips(project:GetMediaPool())) do
    local d = M.score(M.describe(c.item, tc), tlinfo)
    if d and d.score > 0 then d.folder = c.folder; d.item = c.item; list[#list + 1] = d end
  end
  table.sort(list, function(a, b) return a.score > b.score end)
  return list, tlinfo
end

return M
