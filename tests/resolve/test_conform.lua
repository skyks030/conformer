-- Conform-Prüfung Ende-zu-Ende im echten Resolve:
-- synthetischer "Kinofilm" + Offline-Referenz mit bekanntem Fehler.
--
-- Kamera-Clip: 10 s testsrc2 (1280x720, 24 fps) -> Timeline ab 01:00:00:00
-- Referenz:    beginnt 2 s früher (00:59:58:00), anders gegradet, stark komprimiert,
--              eingebrannter Balken (wie Avid-Burn-in) und FALSCHER SHOT bei
--              Timeline-Frame 86500–86523 (01:00:04:04 – 01:00:05:03).
local resolve = Resolve and Resolve() or bmd.scriptapp("Resolve")
if not resolve then T.it("Resolve erreichbar", function() T.ok(false) end) return end
local W = dofile(T.REPO .. "/tests/lib/window.lua")
local expect = W.expect

local FF = "/opt/homebrew/bin/ffmpeg"
for _, c in ipairs({ os.getenv("CONFORMER_FFMPEG") or "", "/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg" }) do
  if c ~= "" and T.read(c) then FF = c break end
end

T.suite("Testmaterial (dauerhaft, damit das Testprojekt benutzbar bleibt)")
local media = os.getenv("HOME") .. "/Movies/Conformer-Testmaterial"
T.sh("mkdir -p " .. T.q(media))
local cam, ref = media .. "/A001_C001.mov", media .. "/Offline_Ref_Avid.mp4"
T.it("Kamera-Clip", function()
  if T.read(cam) then return end
  T.sh(string.format("%s -v error -y -f lavfi -i testsrc2=size=1280x720:rate=24:duration=10 -c:v prores_ks -profile:v 3 -pix_fmt yuv422p10le %s",
    T.q(FF), T.q(cam)))
  T.ok(T.read(cam), "nicht erzeugt")
end)
T.it("Offline-Referenz mit falschem Shot", function()
  if T.read(ref) then return end
  T.sh(string.format("%s -v error -y -f lavfi -i testsrc2=size=1280x720:rate=24:duration=2 -f lavfi -i smptehdbars=size=1280x720:rate=24:duration=1 -i %s " ..
    "-filter_complex '[2:v]trim=end_frame=100,setpts=N/24/TB[a];[1:v]setpts=N/24/TB[b];[2:v]trim=start_frame=124,setpts=N/24/TB[c];" ..
    "[0:v]setpts=N/24/TB[lead];[lead][a][b][c]concat=n=4,eq=contrast=1.25:brightness=0.06:saturation=0.6:gamma=1.3," ..
    "drawbox=x=0:y=660:w=1280:h=60:color=black:t=fill' -c:v libx264 -crf 30 -pix_fmt yuv420p -timecode 00:59:58:00 %s",
    T.q(FF), T.q(cam), T.q(ref)))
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
  local tl = mp:CreateTimelineFromClips("Kinofilm Conform", { cam_item })
  project:SetCurrentTimeline(tl)
  resolve:OpenPage("edit")

  T.suite("Vorbereitung")
  T.it("2 Clips importiert", function() T.eq(#imported, 2) end)
  T.it("Timeline beginnt bei 01:00:00:00", function() T.eq(tl:GetStartTimecode(), "01:00:00:00") end)
  T.it("Resolve liest Start-TC der Referenz", function()
    local r
    for _, it in ipairs(imported) do if it:GetName():find("Offline") then r = it end end
    T.eq(r:GetClipProperty("Start TC"), "00:59:58:00")
  end)

  local root = T.tmpdir("conform") .. "/Conformer it's"
  T.sh("mkdir -p " .. T.q(root))
  local jobs_before = #(project:GetRenderJobList() or {})
  local ticks_during, t_start, t_end = 0, nil, nil
  local progress_seen = {}
  local result_ranges

  local function job_dirs() return T.sh("ls -d " .. T.q(root .. "/cache") .. "/job-* " .. T.q(root .. "/cache") .. "/calib-* 2>/dev/null | wc -l"):gsub("%s", "") end
  local function presets_left()
    local n = 0
    for _, p in pairs(project:GetRenderPresetList() or {}) do
      local name = type(p) == "table" and (p.PresetName or p.Name) or p
      if tostring(name):find("Conformer_Backup", 1, true) then n = n + 1 end
    end
    return n
  end

  T.suite("Conform-Ablauf im Plugin-Fenster")
  W.run(T, resolve, {
    root = root, overrides = { api_base = os.getenv("FAKE_API") or "http://127.0.0.1:1", github_repo = "test/same",
                               chunk_frames = 48 },
    each_tick = function(_, h)
      if h.state.job then
        ticks_during = ticks_during + 1
        local txt = h.items.Bar.Text
        if txt:find("Frames") then progress_seen.bar = txt end
        if h.items.BarInfo.Text:find("Resolve rendert") then progress_seen.info = h.items.BarInfo.Text end
        if txt:find("Rest ca%.") then progress_seen.eta = txt end
      end
    end,
    steps = {
      { name = "Offline-Referenz automatisch erkannt", ticks = 10, check = function(h)
          return expect(h.session.ref and h.session.ref.name == "Offline_Ref_Avid.mp4", h.items.RefCombo.CurrentText) end },
      { name = "Abdeckung 100 % angezeigt", check = function(h)
          return expect(h.items.RefInfo.Text:find("100 %%"), h.items.RefInfo.Text) end },
      { name = "Vergleichsbereich = ganze Timeline (240 Frames)", check = function(h)
          return expect(h.session.range_first == 86400 and h.session.range_last == 86639,
            tostring(h.session.range_first) .. "-" .. tostring(h.session.range_last)) end },
      { name = "ohne Kalibrierung: Start gesperrt, Calibrate aktiv", check = function(h)
          return expect(not h.items.Start.Enabled and h.items.Calibrate.Enabled, h.items.Status.Text) end },
      { name = "Calibrate Difference an passender Stelle (01:00:00:10)", ticks = 120,
        act = function(h) tl:SetCurrentTimecode("01:00:00:10"); h.items.Calibrate:Click() end,
        check = function(h) return expect(h.state.calibration == nil and h.session.calib ~= nil, h.items.Status.Text) end },
      { name = "Kalibrierung plausibel (nicht verdächtig, Abgleich verbessert)", check = function(h)
          local c = h.session.calib
          return expect(not c.suspicious and c.diff_after < c.diff_before and c.th_block >= 40, h.items.CalibInfo.Text) end },
      { name = "Kalibrierung zeigt TC", check = function(h) return expect(h.items.CalibInfo.Text:find("01:00:00:10", 1, true), h.items.CalibInfo.Text) end },
      { name = "Kalibrier-Dateien aufgeräumt", check = function() return expect(job_dirs() == "0", job_dirs()) end },
      { name = "Start Comparison läuft bis zum Ende", ticks = 400,
        act = function(h) t_start = os.time(); h.items.Start:Click() end,
        check = function(h)
          if h.state.job then return "läuft noch" end
          t_end = os.time()
          return expect(h.state.last_job and h.state.last_job.state == "done", h.items.Status.Text) end },
      { name = "genau 1 Abweichung gefunden", check = function(h)
          result_ranges = h.state.ranges
          local d = {}
          for _, r in ipairs(h.state.ranges) do d[#d + 1] = string.format("%d-%d peak=%.0f avg=%.1f", r.first, r.last, r.peak, r.peak_avg) end
          local c = h.session.calib
          return expect(#h.state.ranges == 1, string.format("%d Bereiche [%s] Schwellen %.0f/%.1f Rauschen %.0f/%.1f",
            #h.state.ranges, table.concat(d, "; "), c.th_block, c.th_avg, c.noise_block, c.noise_avg)) end },
      { name = "Abweichung liegt beim falschen Shot (86500–86523 ±1)", check = function(h)
          local r = h.state.ranges[1]
          return expect(r and math.abs(r.first - 86500) <= 1 and math.abs(r.last - 86523) <= 1,
            r and (r.first .. "-" .. r.last) or "keine") end },
      { name = "Ergebnisliste zeigt Timecodes", check = function(h)
          local it = h.tree:TopLevelItem(0)
          return expect(it and it.Text[1]:match("^01:00:0[45]:%d%d$"), it and it.Text[1]) end },
      { name = "Fortschrittsbalken = 100 %", check = function(h) return expect(h.items.Bar.Text:find("Fertig"), h.items.Bar.Text) end },
      { name = "temporäre Frames gelöscht", check = function() return expect(job_dirs() == "0", job_dirs()) end },
      { name = "Render-Job aus der Queue entfernt", check = function()
          return expect(#(project:GetRenderJobList() or {}) == jobs_before, #(project:GetRenderJobList() or {})) end },
      { name = "Render-Einstellungen wiederhergestellt (Backup-Preset gelöscht)", ticks = 30, check = function()
          local names = {}
          for k, p in pairs(project:GetRenderPresetList() or {}) do names[#names + 1] = tostring(k) .. "=" .. (type(p) == "table" and tostring(p.PresetName or p.Name) or tostring(p)) end
          return expect(presets_left() == 0, presets_left() .. " :: " .. table.concat(names, ", "):sub(-300)) end },
      { name = "zurück auf der Edit-Seite", check = function() return expect(resolve:GetCurrentPage() == "edit", resolve:GetCurrentPage()) end },
      { name = "Klick auf Ergebnis springt zur Stelle", act = function(h) h.session:jump(h.state.ranges[1].first) end,
        check = function(h) return expect(tl:GetCurrentTimecode() == h.session:frame_tc(h.state.ranges[1].first), tl:GetCurrentTimecode()) end },
      { name = "Als Marker setzen", act = function(h) h.items.Markers:Click() end, check = function()
          local n = 0
          for _, m in pairs(tl:GetMarkers() or {}) do if m.customData == "conformer" and m.color == "Red" then n = n + 1 end end
          return expect(n == 1, n) end },
      { name = "erneutes Setzen erzeugt keine Dubletten", act = function(h) h.items.Markers:Click() end, check = function()
          local n = 0
          for _ in pairs(tl:GetMarkers() or {}) do n = n + 1 end
          return expect(n == 1, n) end },
      { name = "Marker entfernen", act = function(h) h.items.ClearMarkers:Click() end, check = function()
          local n = 0
          for _ in pairs(tl:GetMarkers() or {}) do n = n + 1 end
          return expect(n == 0, n) end },
      { name = "Empfindlichkeit ändern wertet sofort neu aus (ohne neuen Lauf)", act = function(h) h.items.Sens.Value = 1 end,
        check = function(h) return expect(h.state.job == nil and #h.state.ranges == 1, #h.state.ranges) end },
      { name = "Ergebnis pro Timeline gespeichert", check = function()
          local s = dofile(T.APP .. "/lib/util.lua").deserialize(T.read(root .. "/userdata/results.lua"))
          return expect(s and s[tl:GetUniqueId()] and #s[tl:GetUniqueId()].ranges == 1, "nicht gespeichert") end },
      -- Abbruch
      { name = "Cancel während des Vergleichs", ticks = 20,
        act = function(h) h.items.Start:Click() end,
        check = function(h)
          if h.state.job and h.state.job.compared == 0 and h.state.ticks % 3 ~= 0 then return "warte" end
          h.items.Cancel:Click()
          return expect(h.state.job == nil, "Job läuft noch") end },
      { name = "nach Cancel: Rendern gestoppt", ticks = 10, check = function()
          return expect(not project:IsRenderingInProgress(), "rendert noch") end },
      { name = "nach Cancel: keine temporären Dateien", ticks = 10, check = function() return expect(job_dirs() == "0", job_dirs()) end },
      { name = "nach Cancel: Render-Queue + Einstellungen sauber", ticks = 30, check = function()
          local jobs = #(project:GetRenderJobList() or {})
          return expect(jobs == jobs_before and presets_left() == 0,
            string.format("Jobs %d (vorher %d), Backup-Presets %d, rendert=%s", jobs, jobs_before, presets_left(), tostring(project:IsRenderingInProgress()))) end },
      { name = "nach Cancel: keine ffmpeg-Prozesse übrig", ticks = 10, check = function()
          local n = tonumber(T.sh("pgrep -f 'chunk_[0-9]+.txt' | wc -l")) or 0
          return expect(n == 0, n .. " Prozesse") end },
      { name = "nach Cancel: Buttons wieder bereit", check = function(h)
          return expect(h.items.Start.Enabled and not h.items.Cancel.Enabled, "Buttons falsch") end },
    } })

  T.suite("Bedienbarkeit während des Vergleichs")
  T.it("Fortschritt zeigt Frames/Prozent", function() T.ok(progress_seen.bar, "nie gesehen") end)
  T.it("Render-Fortschritt angezeigt", function() T.ok(progress_seen.info, "nie gesehen") end)
  T.it("Plugin-Fenster blieb reaktionsfähig (Timer lief weiter, ≥ 1 Tick/s)", function()
    T.ok(t_start and t_end, "keine Zeitmessung")
    local secs = math.max(1, t_end - t_start)
    T.ok(ticks_during >= secs, string.format("%d Ticks in %d s", ticks_during, secs))
  end)
end, debug.traceback)

T.suite("Abschluss")
T.it("Ablauf ohne Abbruch", function() T.ok(ok_all, err_all) end)
-- Das Testprojekt bleibt absichtlich geöffnet (Timeline + Offline-Referenz zum Ausprobieren).
