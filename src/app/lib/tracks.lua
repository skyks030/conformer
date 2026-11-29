-- Liest den aktuellen Zustand von Projekt/Timeline/Videospuren aus Resolve.
local M = {}

-- Liefert einen Snapshot und eine Signatur (String), um Änderungen zu erkennen.
function M.snapshot(resolve)
  local snap = { project = nil, timeline = nil, timeline_id = nil, tracks = {} }
  if not resolve then return snap, "no-resolve" end

  local pm = resolve:GetProjectManager()
  local project = pm and pm:GetCurrentProject()
  if not project then return snap, "no-project" end
  snap.project = project:GetName()

  local tl = project:GetCurrentTimeline()
  if not tl then return snap, "no-timeline|" .. tostring(snap.project) end
  snap.timeline = tl:GetName()
  snap.timeline_id = tl:GetUniqueId()

  local sig = { snap.project, snap.timeline_id, snap.timeline }
  local count = tl:GetTrackCount("video") or 0
  for i = 1, count do
    local t = {
      index   = i,
      name    = tl:GetTrackName("video", i) or ("Video " .. i),
      enabled = tl:GetIsTrackEnabled("video", i) and true or false,
      locked  = tl:GetIsTrackLocked("video", i) and true or false,
    }
    snap.tracks[i] = t
    sig[#sig + 1] = i .. ":" .. t.name .. ":" .. tostring(t.enabled) .. ":" .. tostring(t.locked)
  end
  return snap, table.concat(sig, "|")
end

return M
