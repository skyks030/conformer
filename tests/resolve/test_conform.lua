-- Conform-Prüfung Ende-zu-Ende im echten Resolve.
-- Nutzt das vorhandene "Conformer Testprojekt" (Timeline "Kinofilm Conform" mit
-- VERKNÜPFTER Offline-Referenz). Die Verknüpfung lässt sich nur in der Resolve-
-- Oberfläche setzen – deshalb wird das Projekt NIE neu angelegt und bleibt geöffnet.
-- Timeline: 3 Shots (86400–86499, 86500–86523, 86524–86639); in der Referenz ist
-- Shot 2 ein falscher Shot (Farbbalken).
local resolve = Resolve and Resolve() or bmd.scriptapp("Resolve")
if not resolve then T.it("Resolve erreichbar", function() T.ok(false) end) return end
local W = dofile(T.REPO .. "/tests/lib/window.lua")
local expect = W.expect

local pm = resolve:GetProjectManager()
T.suite("Testprojekt")
local project = pm:GetCurrentProject()
if not project or project:GetName() ~= "Conformer Testprojekt" then
  pm:SaveProject()
  project = pm:LoadProject("Conformer Testprojekt")
end
T.it("'Conformer Testprojekt' geöffnet", function() T.ok(project, "Projekt fehlt") end)
if not project then return end
local tl
for i = 1, project:GetTimelineCount() do
  local t = project:GetTimelineByIndex(i)
  if t:GetName() == "Kinofilm Conform" then tl = t end
end
T.it("Timeline 'Kinofilm Conform' mit 3 Shots", function()
  T.ok(tl, "Timeline fehlt"); project:SetCurrentTimeline(tl)
  T.eq(#(tl:GetItemListInTrack("video", 1) or {}), 3)
end)
if not tl then return end
resolve:OpenPage("edit")

local root = T.tmpdir("conform") .. "/Conformer it's"
T.sh("mkdir -p " .. T.q(root))
local jobs_before = #(project:GetRenderJobList() or {})
local sims, speed = {}, {}
local function work_dirs() return T.sh("ls " .. T.q(root .. "/cache") .. " 2>/dev/null | grep -v '^latest' | tr '\\n' ' '"):gsub("%s+$", "") end
local function helpers() return tonumber(T.sh("pgrep -f 'conformer-engine (watch|check)|bin/mover.lua' | wc -l")) or 0 end
local function check_at(tcode, key)
  return { name = "Check Current Frame bei " .. tcode, ticks = 30,
    act = function(h) tl:SetCurrentTimecode(tcode); h.items.Check:Click() end,
    check = function(h)
      if h.state.check then return "läuft" end
      sims[key] = h.state.last_check
      return expect(h.state.last_check and h.items.CheckResult.Text:find("Übereinstimmung", 1, true), h.items.CheckResult.Text .. " / " .. h.items.Status.Text) end }
end
local function run_to_end(label, key)
  return { name = label, ticks = 300,
    act = function(h) tl:SetCurrentTimecode("01:00:01:00"); h.items.Start:Click() end,
    check = function(h)
      if h.state.job then return "läuft noch" end
      local j = h.state.last_job
      if j then speed[key] = j:progress() end
      return expect(j and j.state == "done", h.items.Status.Text) end }
end

local steps = {
  { name = "verknüpfte Offline-Referenz automatisch erkannt", ticks = 10, check = function(h)
      return expect(h.session.ref and h.session.ref.name == "Offline_Ref_Avid.mp4", h.items.Info.Text) end },
  { name = "Bedienelemente bereit", check = function(h)
      return expect(h.items.Check.Enabled and h.items.Start.Enabled, h.items.Status.Text) end },
  check_at("01:00:00:10", "match"),
  check_at("01:00:04:10", "wrong"),
  { name = "passender Frame stimmt deutlich besser überein als der falsche", check = function()
      return expect(sims.match and sims.wrong and sims.match > sims.wrong + 5, tostring(sims.match) .. " vs " .. tostring(sims.wrong)) end },
  { name = "Schwelle zwischen beide Werte setzen", act = function(h)
      h.items.Threshold.Value = math.floor((sims.match + sims.wrong) / 2 * 10) end,
    check = function(h) return expect(math.abs(h.settings.threshold - (sims.match + sims.wrong) / 2) < 0.2, h.settings.threshold) end },
  { name = "Modus Shots, 1 Operation", act = function(h) h.items.Mode.CurrentIndex = 0; h.items.Workers.Value = 1 end,
    check = function(h) return expect(h.settings.mode == "shots" and h.settings.workers == 1, h.settings.mode) end },
  run_to_end("Start Comparison (Shots) läuft durch", "shots"),
  { name = "Shots: genau der falsche Shot 86500–86523", check = function(h)
      local r = h.state.ranges[1]
      return expect(#h.state.ranges == 1 and r.first == 86500 and r.last == 86523, #h.state.ranges .. " Bereiche") end },
  { name = "Geschwindigkeit wird angezeigt (fps + Zeitaufteilung)", check = function(h)
      return expect(h.items.BarInfo.Text:find("fps", 1, true) and h.items.BarInfo.Text:find("Playhead", 1, true), h.items.BarInfo.Text) end },
  { name = "Schnellweg aktiv (Playhead-Helfer)", check = function()
      return expect(speed.shots and speed.shots.fast and not speed.shots.fallback, "langsamer Modus") end },
  { name = "Modus Jeder Frame, 4 Operationen", act = function(h) h.items.Mode.CurrentIndex = 1; h.items.Workers.Value = 4 end,
    check = function(h) return expect(h.settings.mode == "all" and h.settings.workers == 4, h.settings.mode) end },
  run_to_end("Start Comparison (jeder Frame) läuft durch", "all"),
  { name = "Jeder Frame: Abweichung genau 86500–86523", check = function(h)
      local d = {}
      for _, r in ipairs(h.state.ranges) do d[#d + 1] = r.first .. "-" .. r.last end
      local r = h.state.ranges[1]
      return expect(#h.state.ranges == 1 and r.first == 86500 and r.last == 86523, table.concat(d, ", ")) end },
  { name = "Lauf-Dropdown: neuester Lauf (jeder Frame) ausgewählt, älterer verfügbar", check = function(h)
      return expect(#h.state.runs >= 2 and h.items.Runs.CurrentIndex == 0 and h.state.run_meta.mode == "all", #h.state.runs .. " Läufe") end },
  { name = "älteren Lauf (Shots) wählen zeigt dessen Ergebnis", act = function(h) h.items.Runs.CurrentIndex = 1 end,
    check = function(h)
      return expect(h.state.run_meta and h.state.run_meta.mode == "shots" and #h.state.ranges == 1, h.items.ResultInfo.Text) end },
  { name = "Marker dieses Laufs setzen (+ eigener Marker des Nutzers)", act = function(h)
      tl:AddMarker(5, "Blue", "Mein Marker", "vom Nutzer", 1, "")
      h.items.Markers:Click() end,
    check = function()
      local ours, mine = 0, 0
      for _, m in pairs(tl:GetMarkers() or {}) do
        if tostring(m.customData):find("^conformer:") then ours = ours + 1 elseif m.name == "Mein Marker" then mine = mine + 1 end
      end
      return expect(ours == 1 and mine == 1, ours .. " Conformer, " .. mine .. " eigene") end },
  { name = "'Marker entfernen' entfernt nur diesen Lauf, eigener Marker bleibt", act = function(h) h.items.ClearMarkers:Click() end,
    check = function()
      local ours, mine = 0, 0
      for _, m in pairs(tl:GetMarkers() or {}) do
        if tostring(m.customData):find("^conformer") then ours = ours + 1 elseif m.name == "Mein Marker" then mine = mine + 1 end
      end
      return expect(ours == 0 and mine == 1, ours .. " Conformer, " .. mine .. " eigene") end },
  { name = "'Alle Conformer-Marker entfernen' lässt eigene Marker stehen", act = function(h)
      h.items.Markers:Click(); h.items.ClearAllMarkers:Click() end,
    check = function()
      local ours, mine = 0, 0
      for _, m in pairs(tl:GetMarkers() or {}) do
        if tostring(m.customData):find("^conformer") then ours = ours + 1 elseif m.name == "Mein Marker" then mine = mine + 1 end
      end
      if ours == 0 and mine == 1 then tl:DeleteMarkerAtFrame(5) end
      return expect(ours == 0 and mine == 1, ours .. " Conformer, " .. mine .. " eigene") end },
  { name = "Nach Updates suchen gibt Rückmeldung", act = function(h) h.items.CheckUpdate:Click() end, ticks = 30,
    check = function(h) return expect(h.items.Status.Text:find("Conformer ist aktuell", 1, true) or h.items.Status.Text:find("Update", 1, true)
      and not h.items.Status.Text:find("Suche", 1, true), h.items.Status.Text) end },
  { name = "kein Render-Job, Playhead zurück, aufgeräumt", ticks = 10, check = function()
      return expect(#(project:GetRenderJobList() or {}) == jobs_before and tl:GetCurrentTimecode() == "01:00:01:00"
        and work_dirs() == "" and helpers() == 0,
        string.format("Jobs %d, TC %s, Ordner %s, Hilfsprozesse %d", #(project:GetRenderJobList() or {}), tl:GetCurrentTimecode(), work_dirs(), helpers())) end },
  { name = "Lauf startet erneut", ticks = 30, act = function(h) h.items.Start:Click() end,
    check = function(h) return expect(h.state.job and h.state.job.compared >= 5, "noch keine 5 Frames") end },
  { name = "Cancel greift sofort", ticks = 6, act = function(h) h.items.Cancel:Click() end,
    check = function(h) return expect(h.state.job == nil, "läuft noch") end },
  { name = "nach Cancel: aufgeräumt, Hilfsprozesse beendet", ticks = 10, check = function()
      return expect(work_dirs() == "" and helpers() == 0, work_dirs() .. " Ordner, " .. helpers() .. " Prozesse") end },
  { name = "Einstellungen zurück (Shots, 1 Operation)", act = function(h) h.items.Mode.CurrentIndex = 0; h.items.Workers.Value = 1 end,
    check = function(h) return expect(h.settings.mode == "shots", h.settings.mode) end },
}

T.suite("Conform im Plugin-Fenster")
W.run(T, resolve, { root = root, overrides = { api_base = os.getenv("FAKE_API") or "http://127.0.0.1:1", github_repo = "test/same" }, steps = steps })

T.suite("Messwerte")
T.it("Bericht", function()
  print(string.format("          Check: passend %.2f %% · falscher Shot %.2f %%", sims.match or -1, sims.wrong or -1))
  for _, k in ipairs({ "shots", "all" }) do
    local p = speed[k]
    if p then
      print(string.format("          %-5s: %d Frames, %.1f fps · Playhead %.0f ms · Export %.0f ms · Engine Bild %.1f · Ref %.1f · GPU %.1f · Metrik %.1f ms",
        k, p.compared, p.fps, p.ms_playhead, p.ms_export, p.ms_still, p.ms_ref, p.ms_gpu, p.ms_metric))
    end
  end
end)
