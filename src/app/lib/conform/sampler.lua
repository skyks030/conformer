-- Plant, welche Frames geprüft werden.
--   "shots": je Shot (Abschnitt zwischen zwei Schnitten auf irgendeiner
--            Videospur) Anfang, Mitte und Ende – Conform-Fehler betreffen
--            praktisch immer einen ganzen Shot.
--   "all":   jeder Frame.
local M = {}

-- Schnittpunkte (Frame-Nummern, an denen ein neuer Abschnitt beginnt) aus der Timeline
function M.cuts(timeline)
  local cuts = {}
  for t = 1, timeline:GetTrackCount("video") or 0 do
    if timeline:GetIsTrackEnabled("video", t) ~= false then
      for _, item in ipairs(timeline:GetItemListInTrack("video", t) or {}) do
        local s = item:GetStart()
        cuts[#cuts + 1] = s
        cuts[#cuts + 1] = s + (item:GetDuration() or 0)   -- exklusives Ende
      end
    end
  end
  return cuts
end

-- Abschnitte [first, last] innerhalb des Prüfbereichs aus Schnittpunkten
function M.segments(cuts, first, last)
  local set, list = {}, {}
  set[first] = true; set[last + 1] = true
  for _, c in ipairs(cuts or {}) do if c > first and c <= last then set[c] = true end end
  for c in pairs(set) do list[#list + 1] = c end
  table.sort(list)
  local segs = {}
  for i = 1, #list - 1 do segs[#segs + 1] = { first = list[i], last = list[i + 1] - 1 } end
  return segs
end

-- Plan: { mode, frames = {…sortiert}, segments = {…}, owner = {[frame]=segment-index} }
function M.plan(mode, segs)
  local frames, owner = {}, {}
  local function add(f, i) if not owner[f] then owner[f] = i; frames[#frames + 1] = f end end
  for i, s in ipairs(segs) do
    if mode == "all" or (s.last - s.first) < 3 then
      for f = s.first, s.last do add(f, i) end
    else
      add(s.first, i); add(math.floor((s.first + s.last) / 2), i); add(s.last, i)
    end
  end
  table.sort(frames)
  return { mode = mode, frames = frames, segments = segs, owner = owner }
end

return M
