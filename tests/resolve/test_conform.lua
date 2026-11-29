-- Conform-Prüfung Ende-zu-Ende im echten Resolve (ohne Rendern, Viewer + GPU-Engine).
--
-- Kamera-Clip: 10 s testsrc2 (1280x720, 24 fps). Timeline ab 01:00:00:00 aus 3 Shots:
--   Shot 1: 86400–86499 · Shot 2: 86500–86523 · Shot 3: 86524–86639
-- Offline-Referenz: beginnt 2 s früher (00:59:58:00), anders gegradet, stark komprimiert,
-- Burn-in-Balken – und in Shot 2 ein FALSCHER SHOT (Farbbalken).
-- Das Projekt "Conformer Testprojekt" bleibt danach geöffnet.
local resolve = Resolve and Resolve() or bmd.scriptapp("Resolve")
if not resolve then T.it("Resolve erreichbar", function() T.ok(false) end) return end
local W = dofile(T.REPO .. "/tests/lib/window.lua")
local expect = W.expect

local FF = "/opt/homebrew/bin/ffmpeg"
for _, c in ipairs({ os.getenv("CONFORMER_FFMPEG") or "", "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg" }) do
  if c ~= "" and T.read(c) then FF = c break end
end

T.suite("Testmaterial (dauerhaft in ~/Movies/Conformer-Testmaterial)")
local media = os.getenv("HOME") .. "/Movies/Conformer-Testmaterial"
T.sh("mkdir -p " .. T.q(media))
local cam, ref = media .. "/A001_C001.mov", media .. "/Offline_Ref_Avid.mp4"
T.it("Kamera-Clip", function()
  if not T.read(cam) then
    T.sh(string.format("%s -v error -y -f lavfi -i testsrc2=size=1280x720:rate=24:duration=10 -c:v prores_ks -profile:v 3 -pix_fmt yuv422p10le %s",
      T.q(FF), T.q(cam)))
  end
  T.ok(T.read(cam), "nicht erzeugt")
end)
T.it("Offline-Referenz mit falschem Shot", function()
  if not T.read(ref) then
    T.sh(string.format("%s -v error -y -f lavfi -i testsrc2=size=1280x720:rate=24:duration=2 -f lavfi -i smptehdbars=size=1280x720:rate=24:duration=1 -i %s " ..
      "-filter_complex '[2:v]trim=end_frame=100,setpts=N/24/TB[a];[1:v]setpts=N/24/TB[b];[2:v]trim=start_frame=124,setpts=N/24/TB[c];" ..
      "[0:v]setpts=N/24/TB[lead];[lead][a][b][c]concat=n=4,eq=contrast=1.25:brightness=0.06:saturation=0.6:gamma=1.3," ..
      "drawbox=x=0:y=660:w=1280:h=60:color=black:t=fill' -c:v libx264 -crf 30 -pix_fmt yuv420p -timecode 00:59:58:00 %s",
      T.q(FF), T.q(cam), T.q(ref)))
  end
  T.ok(T.read(ref), "nicht erzeugt")
end)

local project = W.test_project(resolve, "Conformer Testprojekt")
T.it("Testprojekt angelegt", function() T.ok(project) end)
if not project then return end

local ok_all, err_all = xpcall(function()
  local mp = project:GetMediaPool()
  local imported = mp:ImportMedia({ cam, ref }) or {}
  local cam_item
  for _, it in ipairs(imported) do if it:GetName():find("A001") then cam_item = it end end
  local tl = mp:CreateEmptyTimeline("Kinofilm Conform")
  project:SetCurrentTimeline(tl)
  mp:AppendToTimeline({
    { mediaPoolItem = cam_item, startFrame = 0, endFrame = 100 },     -- endFrame ist exklusiv
    { mediaPoolItem = cam_item, startFrame = 100, endFrame = 124 },
    { mediaPoolItem = cam_item, startFrame = 124, endFrame = 240 },
  })
  resolve:OpenPage("edit")

  T.suite("Vorbereitung")
  T.it("Timeline: 3 Shots, 240 Frames ab 01:00:00:00", function()
    T.eq(#(tl:GetItemListInTrack("video", 1) or {}), 3); T.eq(tl:GetStartTimecode(), "01:00:00:00")
    T.eq(tl:GetEndFrame() - tl:GetStartFrame(), 240)
  end)
  T.it("Resolve liest Start-TC der Referenz", function()
    local r
    for _, it in ipairs(imported) do if it:GetName():find("Offline") then r = it end end
    T.eq(r:GetClipProperty("Start TC"), "00:59:58:00")
  end)

  local root = T.tmpdir("conform") .. "/Conformer it's"
  T.sh("mkdir -p " .. T.q(root))
  local jobs_before = #(project:GetRenderJobList() or {})
  local ticks_during, t_start, t_end = 0, nil, nil
  local seen = {}
  local function work_dirs() return T.sh("ls -d " .. T.q(root .. "/cache") .. "/job-* " .. T.q(root .. "/cache") .. "/calib-* 2>/dev/null | wc -l"):gsub("%s", "") end
  local function engines() return tonumber(T.sh("pgrep -f 'conformer-engine (watch|calibrate)' | wc -l")) or 0 end

  T.suite("Conform-Ablauf im Plugin-Fenster")
  W.run(T, resolve, {
    root = root, overrides = { api_base = os.getenv("FAKE_API") or "http://127.0.0.1:1", github_repo = "test/same" },
    each_tick = function(_, h)
      if h.state.job then
        ticks_during = ticks_during + 1
        if h.items.Bar.Text:find("Frames") then seen.bar = h.items.Bar.Text end
        if h.items.BarInfo.Text:find("Shot") then seen.info = h.items.BarInfo.Text end
      end
    end,
    steps = {
      { name = "Offline-Referenz automatisch erkannt", ticks = 10, check = function(h)
          return expect(h.session.ref and h.session.ref.name == "Offline_Ref_Avid.mp4", h.items.RefCombo.CurrentText) end },
      { name = "Prüfplan: 3 Shots, 9 Frames, Standard 1 Operation", check = function(h)
          return expect(h.items.PlanInfo.Text:find("9 Frames", 1, true) and h.items.PlanInfo.Text:find("3 Shots", 1, true)
            and h.items.Workers.Value == 1, h.items.PlanInfo.Text) end },
      { name = "ohne Kalibrierung: Start gesperrt", check = function(h)
          return expect(not h.items.Start.Enabled and h.items.Calibrate.Enabled, h.items.Status.Text) end },
      { name = "Calibrate Difference bei 01:00:00:10 (Viewer)", ticks = 120,
        act = function(h) tl:SetCurrentTimecode("01:00:00:10"); h.items.Calibrate:Click() end,
        check = function(h) return expect(h.state.calibration == nil and h.session.calib ~= nil, h.items.Status.Text) end },
      { name = "Kalibrierung plausibel", check = function(h)
          local c = h.session.calib
          return expect(c and not c.suspicious and c.diff_after < c.diff_before, h.items.CalibInfo.Text) end },
      { name = "Kalibrier-Bilder gelöscht, Playhead zurück", check = function()
          return expect(work_dirs() == "0" and tl:GetCurrentTimecode() == "01:00:00:10", work_dirs() .. " / " .. tl:GetCurrentTimecode()) end },
      { name = "Start Comparison (Shots) läuft bis zum Ende", ticks = 240,
        act = function(h) t_start = os.time(); tl:SetCurrentTimecode("01:00:01:00"); h.items.Start:Click() end,
        check = function(h)
          if h.state.job then return "läuft noch" end
          t_end = os.time()
          return expect(h.state.last_job and h.state.last_job.state == "done", h.items.Status.Text) end },
      { name = "genau der falsche Shot gemeldet (86500–86523)", check = function(h)
          local d = {}
          for _, r in ipairs(h.state.ranges) do d[#d + 1] = r.first .. "-" .. r.last end
          local r = h.state.ranges[1]
          return expect(#h.state.ranges == 1 and r.first == 86500 and r.last == 86523, table.concat(d, ", ")) end },
      { name = "Ergebnisliste zeigt Timecode", check = function(h)
          local it = h.tree:TopLevelItem(0)
          return expect(it and it.Text[1] == "01:00:04:04", it and it.Text[1]) end },
      { name = "kein Render-Job angelegt", check = function()
          return expect(#(project:GetRenderJobList() or {}) == jobs_before, #(project:GetRenderJobList() or {})) end },
      { name = "Playhead zurück auf Startposition, Edit-Seite", check = function()
          return expect(tl:GetCurrentTimecode() == "01:00:01:00" and resolve:GetCurrentPage() == "edit",
            tl:GetCurrentTimecode() .. " / " .. resolve:GetCurrentPage()) end },
      { name = "alle Viewer-Bilder gelöscht, Engine beendet", ticks = 10, check = function()
          return expect(work_dirs() == "0" and engines() == 0, work_dirs() .. " Ordner, " .. engines() .. " Engines") end },
      { name = "Als Marker setzen", act = function(h) h.items.Markers:Click() end, check = function()
          local n = 0
          for _, m in pairs(tl:GetMarkers() or {}) do if m.customData == "conformer" then n = n + 1 end end
          return expect(n == 1, n) end },
      { name = "Marker entfernen", act = function(h) h.items.ClearMarkers:Click() end, check = function()
          local n = 0
          for _ in pairs(tl:GetMarkers() or {}) do n = n + 1 end
          return expect(n == 0, n) end },
      -- Jeder Frame, 2 parallele Operationen, Abbruch
      { name = "Modus 'Jeder Frame' + 2 Operationen", act = function(h) h.items.Mode.CurrentIndex = 1; h.items.Workers.Value = 2 end,
        check = function(h) return expect(h.items.PlanInfo.Text:find("240 Frames", 1, true) and h.settings.workers == 2, h.items.PlanInfo.Text) end },
      { name = "Lauf startet (jeder Frame)", ticks = 30, act = function(h) h.items.Start:Click() end,
        check = function(h) return expect(h.state.job and h.state.job.compared >= 3, "noch keine 3 Frames") end },
      { name = "Cancel greift während des Laufs", ticks = 10, act = function(h) h.items.Cancel:Click() end,
        check = function(h) return expect(h.state.job == nil, "läuft noch") end },
      { name = "nach Cancel: Bilder gelöscht, Engine beendet, Buttons bereit", ticks = 10, check = function(h)
          return expect(work_dirs() == "0" and engines() == 0 and h.items.Start.Enabled and not h.items.Cancel.Enabled,
            work_dirs() .. " Ordner, " .. engines() .. " Engines") end },
      { name = "zurück auf Shots", act = function(h) h.items.Mode.CurrentIndex = 0; h.items.Workers.Value = 1 end,
        check = function(h) return expect(h.settings.mode == "shots", h.settings.mode) end },
    } })

  T.suite("Bedienbarkeit")
  T.it("Fortschritt mit Frames und Shot-Anzeige", function() T.ok(seen.bar and seen.info, "nie gesehen") end)
  T.it("Fenster blieb reaktionsfähig (≥ 1 Tick/s während des Laufs)", function()
    T.ok(t_start and t_end, "keine Zeitmessung")
    T.ok(ticks_during >= math.max(1, t_end - t_start), string.format("%d Ticks in %d s", ticks_during, t_end - t_start))
  end)
end, debug.traceback)

T.suite("Abschluss")
T.it("Ablauf ohne Abbruch", function() T.ok(ok_all, err_all) end)
-- Das Testprojekt bleibt absichtlich geöffnet (Timeline + Offline-Referenz zum Ausprobieren).
