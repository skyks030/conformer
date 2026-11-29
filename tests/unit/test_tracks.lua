-- Tracks-Modul gegen ein Mock-Resolve (läuft ohne Resolve).
local tracks = dofile(T.APP .. "/lib/tracks.lua")

local function mock(opts)
  opts = opts or {}
  local tl = {
    tracks = opts.tracks or { { name = "Video 1", enabled = true, locked = false } },
    GetName = function() return opts.tl_name or "Timeline 1" end,
    GetUniqueId = function() return opts.tl_id or "uuid-1" end,
  }
  function tl:GetTrackCount(kind) return kind == "video" and #self.tracks or 0 end
  function tl:GetTrackName(_, i) return self.tracks[i].name end
  function tl:GetIsTrackEnabled(_, i) return self.tracks[i].enabled end
  function tl:GetIsTrackLocked(_, i) return self.tracks[i].locked end
  local project = { GetName = function() return opts.project or "Projekt" end,
                    GetCurrentTimeline = function() if opts.no_timeline then return nil end return tl end }
  local pm = { GetCurrentProject = function() if opts.no_project then return nil end return project end }
  return { GetProjectManager = function() return pm end }, tl
end

T.suite("Tracks-Snapshot (Mock)")
T.it("ohne Resolve", function() local s, sig = tracks.snapshot(nil); T.eq(sig, "no-resolve"); T.eq(#s.tracks, 0) end)
T.it("ohne Projekt", function() local _, sig = tracks.snapshot(mock({ no_project = true })); T.eq(sig, "no-project") end)
T.it("ohne Timeline", function()
  local s, sig = tracks.snapshot(mock({ no_timeline = true })); T.match(sig, "^no%-timeline"); T.eq(s.project, "Projekt")
end)
T.it("liest Spuren mit Namen/Status", function()
  local r = mock({ tracks = { { name = "A", enabled = true, locked = false }, { name = "B", enabled = false, locked = true } } })
  local s = tracks.snapshot(r)
  T.eq(#s.tracks, 2); T.eq(s.tracks[2].name, "B"); T.eq(s.tracks[2].enabled, false); T.eq(s.tracks[2].locked, true)
  T.eq(s.timeline_id, "uuid-1")
end)
T.it("Fallback-Name bei nil", function()
  local r = mock({ tracks = { { name = nil, enabled = true, locked = false } } })
  T.eq(tracks.snapshot(r).tracks[1].name, "Video 1")
end)
T.it("0 Spuren", function() T.eq(#tracks.snapshot(mock({ tracks = {} })).tracks, 0) end)
T.it("200 Spuren", function()
  local list = {}
  for i = 1, 200 do list[i] = { name = "V" .. i, enabled = i % 2 == 0, locked = false } end
  T.eq(#tracks.snapshot(mock({ tracks = list })).tracks, 200)
end)

T.suite("Änderungserkennung (Signatur)")
local r, tl = mock({ tracks = { { name = "A", enabled = true, locked = false } } })
local _, base = tracks.snapshot(r)
local function changed(fn) fn(); local _, sig = tracks.snapshot(r); local c = sig ~= base; base = sig; return c end
T.it("unverändert -> gleiche Signatur", function() T.no(changed(function() end)) end)
T.it("Umbenennen erkannt", function() T.ok(changed(function() tl.tracks[1].name = "B" end)) end)
T.it("Deaktivieren erkannt", function() T.ok(changed(function() tl.tracks[1].enabled = false end)) end)
T.it("Sperren erkannt", function() T.ok(changed(function() tl.tracks[1].locked = true end)) end)
T.it("Spur hinzufügen erkannt", function() T.ok(changed(function() tl.tracks[2] = { name = "N", enabled = true, locked = false } end)) end)
T.it("Spur entfernen erkannt", function() T.ok(changed(function() tl.tracks[2] = nil end)) end)
T.it("Name mit Trennzeichen '|' / ':' kollidiert nicht", function()
  local r1 = mock({ tracks = { { name = "a|b", enabled = true, locked = false } } })
  local r2 = mock({ tracks = { { name = "a", enabled = true, locked = false }, { name = "b", enabled = true, locked = false } } })
  local _, s1 = tracks.snapshot(r1); local _, s2 = tracks.snapshot(r2)
  T.ok(s1 ~= s2)
end)
T.it("Timeline-Wechsel erkannt (gleiche Spuren)", function()
  local _, s1 = tracks.snapshot(mock({ tl_id = "x" })); local _, s2 = tracks.snapshot(mock({ tl_id = "y" }))
  T.ok(s1 ~= s2)
end)
T.it("Projektwechsel erkannt", function()
  local _, s1 = tracks.snapshot(mock({ project = "P1" })); local _, s2 = tracks.snapshot(mock({ project = "P2" }))
  T.ok(s1 ~= s2)
end)
