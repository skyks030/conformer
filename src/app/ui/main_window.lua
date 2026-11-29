-- Hauptfenster: Conform-Prüfung der aktuellen Timeline gegen ihre
-- Offline-Referenz (Calibrate Difference → Start Comparison → Ergebnisse),
-- plus Update-Banner und Dev-Hot-Reload.
local M = {}

local WIN_ID = "ConformerMain"

-- Fortschrittsbalken: Label mit Farbverlauf (UIManager hat kein ProgressBar-Element)
local function bar_style(frac)
  local p = math.max(0, math.min(1, frac or 0))
  local a, b = string.format("%.4f", p), string.format("%.4f", math.min(1, p + 0.0001))
  return "QLabel { color: #fff; border: 1px solid #555; border-radius: 3px; padding: 4px; " ..
    "background: qlineargradient(x1:0, y1:0, x2:1, y2:0, stop:0 #2f7d4f, stop:" .. a .. " #2f7d4f, " ..
    "stop:" .. b .. " #2a2a2a, stop:1 #2a2a2a); }"
end

local function html(s) return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end

local function fmt_int(n)
  local s = tostring(math.floor(n or 0))
  return (s:reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", ""))
end

function M.run(ctx)
  local util, storage, updater, config = ctx.util, ctx.storage, ctx.updater, ctx.config
  local resolve = ctx.resolve
  local ui = ctx.fu.UIManager
  local disp = bmd.UIDispatcher(ui)

  -- Nur ein Fenster gleichzeitig: bei erneutem Menüaufruf vorhandenes nach vorn holen.
  if ctx.reloads == 0 then
    local existing = ui:FindWindow(WIN_ID)
    if existing then
      existing:Show(); existing:Raise()
      return "quit"
    end
  end

  local Session = ctx.import("lib/conform/session")
  local session = Session.new(ctx)
  local tc = session.tc

  local settings = storage.load("settings", {})
  local saved_results = storage.load("results", {})       -- [timeline_id] = { ranges, level, date }
  settings.sensitivity = settings.sensitivity or 5
  settings.workers = settings.workers or 1          -- parallele Operationen (Standard: 1)
  settings.mode = settings.mode or "shots"

  local title = "Conformer v" .. ctx.version .. (ctx.dev and "  [DEV]" or "")
  local geo = settings.geometry or { 200, 160, 620, 640 }

  local win = disp:AddWindow({
    ID = WIN_ID, WindowTitle = title, Geometry = geo,
    Events = { Close = true, Resize = true, Move = true },
  }, ui:VGroup{ Spacing = 6,
    ui:HGroup{ Weight = 0,
      ui:Label{ ID = "Header", Text = "<b>Conformer</b> – Offline-Referenz-Abgleich", Weight = 1 },
      ui:Label{ ID = "Version", Text = "v" .. ctx.version .. (ctx.dev and " · DEV (Hot-Reload aktiv)" or ""),
                Alignment = { AlignRight = true }, Weight = 0 },
    },
    -- Update-Banner (versteckt, bis ein Update gefunden wurde)
    ui:VGroup{ ID = "UpdateBox", Weight = 0, Hidden = true,
      ui:Label{ ID = "UpdateText", Text = "", WordWrap = true,
                StyleSheet = "QLabel { background: #2d4a2d; color: #e8ffe8; padding: 6px; border-radius: 4px; }" },
      ui:HGroup{ Weight = 0,
        ui:Button{ ID = "UpdateNow",  Text = "Ja, jetzt updaten" },
        ui:Button{ ID = "UpdateLater", Text = "Später" },
        ui:Button{ ID = "UpdateSkip", Text = "Diese Version überspringen" },
      },
    },
    ui:Label{ ID = "Context", Text = "…", WordWrap = true, Weight = 0 },
    ui:HGroup{ Weight = 0,
      ui:Label{ Text = "Offline-Referenz:", Weight = 0 },
      ui:ComboBox{ ID = "RefCombo", Weight = 1 },
      ui:Button{ ID = "RefReload", Text = "↻", Weight = 0, ToolTip = "Media Pool neu durchsuchen" },
    },
    ui:Label{ ID = "RefInfo", Text = "", WordWrap = true, Weight = 0, StyleSheet = "QLabel { color: #aaa; }" },
    ui:HGroup{ Weight = 0,
      ui:Button{ ID = "Calibrate", Text = "Calibrate Difference", Weight = 0,
                 ToolTip = "Playhead an eine Stelle setzen, an der Timeline und Offline-Referenz in den nächsten 16 Frames identisch sind" },
      ui:Label{ ID = "CalibInfo", Text = "", WordWrap = true, Weight = 1 },
    },
    ui:HGroup{ Weight = 0,
      ui:Label{ Text = "Empfindlichkeit:", Weight = 0 },
      ui:Slider{ ID = "Sens", Minimum = 1, Maximum = 9, Value = settings.sensitivity, Orientation = "Horizontal",
                 Weight = 1, Events = { ValueChanged = true } },
      ui:Label{ ID = "SensText", Text = "", Weight = 0, MinimumSize = { 70, 0 } },
    },
    ui:HGroup{ Weight = 0,
      ui:Label{ Text = "Prüfen:", Weight = 0 },
      ui:ComboBox{ ID = "Mode", Weight = 1 },
      ui:Label{ Text = "Parallele Operationen:", Weight = 0 },
      ui:SpinBox{ ID = "Workers", Minimum = 1, Maximum = 16, Value = settings.workers, Weight = 0,
                  Events = { ValueChanged = true },
                  ToolTip = "Wie viele Frames die GPU-Engine gleichzeitig berechnet. Das Holen der Viewer-Bilder aus Resolve bleibt seriell." },
    },
    ui:Label{ ID = "PlanInfo", Text = "", Weight = 0, StyleSheet = "QLabel { color: #aaa; }" },
    ui:HGroup{ Weight = 0,
      ui:Button{ ID = "Start", Text = "Start Comparison", Weight = 1 },
      ui:Button{ ID = "Cancel", Text = "Cancel", Weight = 0, Enabled = false },
    },
    ui:Label{ ID = "Bar", Text = "Bereit", Alignment = { AlignHCenter = true, AlignVCenter = true },
              Weight = 0, StyleSheet = bar_style(0) },
    ui:Label{ ID = "BarInfo", Text = "", Weight = 0, StyleSheet = "QLabel { color: #aaa; }" },
    ui:Tree{ ID = "Results", Weight = 1, RootIsDecorated = false, AlternatingRowColors = true,
             SelectionMode = "SingleSelection", Events = { ItemClicked = true, ItemDoubleClicked = true } },
    ui:HGroup{ Weight = 0,
      ui:Label{ ID = "ResultInfo", Text = "", Weight = 1 },
      ui:Button{ ID = "Markers", Text = "Als Marker setzen", Weight = 0, Enabled = false },
      ui:Button{ ID = "ClearMarkers", Text = "Marker entfernen", Weight = 0 },
    },
    ui:Label{ ID = "Status", Text = "", Weight = 0, WordWrap = true, StyleSheet = "QLabel { color: #888; }" },
  })

  local items = win:GetItems()
  local tree = items.Results
  local hdr = tree:NewItem()
  hdr.Text[0] = "#"; hdr.Text[1] = "TC In"; hdr.Text[2] = "TC Out"; hdr.Text[3] = "Frames"; hdr.Text[4] = "Stärke"
  tree:SetHeaderItem(hdr)
  tree.ColumnCount = 5
  tree.ColumnWidth[0] = 40; tree.ColumnWidth[1] = 110; tree.ColumnWidth[2] = 110; tree.ColumnWidth[3] = 70

  items.Mode:AddItem("Shots – Anfang, Mitte, Ende je Shot (empfohlen)")
  items.Mode:AddItem("Jeder Frame")
  items.Mode.CurrentIndex = settings.mode == "all" and 1 or 0

  local state = {
    result = "quit", ticks = 0, update_info = nil, dev_sig = nil, pending_reload = false,
    building = false, calibration = nil, job = nil, ranges = {}, last_job = nil,
  }

  local function set_status(s) items.Status.Text = s end
  local function busy() return state.job ~= nil or state.calibration ~= nil end

  local function set_bar(frac, text)
    items.Bar.StyleSheet = bar_style(frac)
    items.Bar.Text = text
  end

  ---------------------------------------------------------------- Anzeige
  local function show_ranges(ranges, info)
    state.ranges = ranges or {}
    tree:Clear()
    for i, r in ipairs(state.ranges) do
      local it = tree:NewItem()
      it.Text[0] = tostring(i)
      it.Text[1] = session:frame_tc(r.first)
      it.Text[2] = session:frame_tc(r.last)
      it.Text[3] = tostring(r.last - r.first + 1)
      it.Text[4] = string.format("%d / %.1f", math.floor(r.peak + 0.5), r.peak_avg or 0)
      tree:AddTopLevelItem(it)
    end
    items.ResultInfo.Text = info or (#state.ranges == 0 and "" or (#state.ranges .. " Abweichung(en) – Doppelklick springt zur Stelle"))
    items.Markers.Enabled = #state.ranges > 0 and not busy()
  end

  local function update_sens_text()
    local f = Session.SENSITIVITY[settings.sensitivity] or 1
    items.SensText.Text = string.format("%d (×%.2f)", settings.sensitivity, 1 / f)
  end

  local function update_controls()
    local blocker = session:blocker()
    local b = busy()
    items.Calibrate.Enabled = not b and blocker == nil
    items.Start.Enabled = not b and blocker == nil and session.calib ~= nil
    items.Cancel.Enabled = b
    items.RefCombo.Enabled = not b
    items.RefReload.Enabled = not b
    items.Mode.Enabled = not b
    items.Workers.Enabled = not b
    items.Markers.Enabled = not b and #state.ranges > 0
  end

  local function update_calib_info()
    local c = session.calib
    if not c then
      items.CalibInfo.Text = "<span style='color:#d9a33b'>Nicht kalibriert</span> – Playhead an eine passende Stelle setzen"
    else
      local txt = string.format("Kalibriert bei <b>%s</b> · Abgleich %.1f → %.1f · Rauschen %d/%.1f · Schwellen %d/%.1f",
        c.tc, c.diff_before, c.diff_after, math.floor(c.noise_block + 0.5), c.noise_avg, math.floor(c.th_block + 0.5), c.th_avg)
      if c.suspicious then
        txt = txt .. "<br><span style='color:#e05a4f'>Achtung: Die Bilder unterscheiden sich stark. War die Stelle wirklich identisch?</span>"
      end
      items.CalibInfo.Text = txt
    end
  end

  local function update_reference_view()
    state.building = true
    items.RefCombo:Clear()
    for _, c in ipairs(session.candidates or {}) do
      items.RefCombo:AddItem(c.name .. (c.folder ~= "" and ("  (" .. c.folder .. ")") or ""))
    end
    if #(session.candidates or {}) == 0 then items.RefCombo:AddItem("– keine passenden Clips im Media Pool –") end
    for i, c in ipairs(session.candidates or {}) do
      if c == session.ref then items.RefCombo.CurrentIndex = i - 1 end
    end
    state.building = false
    local r = session.ref
    if r then
      local rng = session.range_last >= session.range_first and
        string.format("Vergleichsbereich %s – %s (%s Frames)", session:frame_tc(session.range_first),
          session:frame_tc(session.range_last), fmt_int(session.range_last - session.range_first + 1)) or "kein gemeinsamer Bereich"
      items.RefInfo.Text = string.format("%s · %sx%s · %s fps · Start-TC %s · %s<br>%s<br><i>%s</i>",
        html(r.path:match("[^/]+$") or r.path), tostring(r.width), tostring(r.height), tostring(r.fps), tostring(r.start_tc),
        table.concat(r.reasons or {}, ", "), rng, html(r.path))
    else
      items.RefInfo.Text = ""
    end
  end

  local function update_context()
    if not session.project then
      items.Context.Text = "<i>Kein Projekt geöffnet.</i>"
    elseif not session.timeline then
      items.Context.Text = "Projekt: <b>" .. html(session.project_name) .. "</b> · <i>Keine Timeline geöffnet.</i>"
    else
      items.Context.Text = string.format("Projekt: <b>%s</b> · Timeline: <b>%s</b> · %s fps · %s – %s",
        html(session.project_name), html(session.tl_name), tostring(session.fps),
        session:frame_tc(session.tl_start), session:frame_tc(session.tl_end - 1))
    end
  end

  -- Schätzung vor dem Start (gemessen ≈ 0,5 s pro Viewer-Bild)
  local function update_plan_info()
    if session:blocker() then items.PlanInfo.Text = "" return end
    local ok, plan = pcall(session.plan, session, settings.mode)
    if not ok then items.PlanInfo.Text = "Prüfplan nicht ermittelbar: " .. tostring(plan) return end
    state.plan_preview = plan
    items.PlanInfo.Text = string.format("%s Frames werden geprüft (%s Shots) · geschätzt ca. %s",
      fmt_int(#plan.frames), fmt_int(#plan.segments), tc.duration(#plan.frames * 0.55))
  end

  local function full_refresh()
    update_context(); update_reference_view(); update_calib_info(); update_plan_info()
    local saved = session.timeline_id and saved_results[session.timeline_id]
    if saved then
      show_ranges(saved.ranges, string.format("%d Abweichung(en) aus dem letzten Lauf (%s)", #(saved.ranges or {}), saved.date or "?"))
    else
      show_ranges({}, "")
    end
    local blocker = session:blocker()
    set_status(blocker or (session.calib and "Bereit für den Vergleich." or "Bitte kalibrieren: Playhead an eine identische Stelle setzen und »Calibrate Difference« klicken."))
    update_controls()
  end

  local function poll_resolve()
    if busy() then return end   -- während eines Laufs bleibt die Timeline fixiert
    local ok, changed = pcall(session.refresh, session)
    if not ok then set_status("Fehler beim Lesen der Timeline: " .. tostring(changed)) return end
    if changed then full_refresh() end
  end

  -- Signatur aller Plugin-Quelldateien (nur im Dev-Modus) für Hot-Reload.
  local function dev_signature()
    return util.exec("find " .. util.q(ctx.app .. "/") .. " \\( -name '*.lua' -o -name VERSION \\) -exec stat -f '%m%N' {} + | sort | md5")
  end

  local function stop_all()
    if state.calibration then state.calibration:cancel(); state.calibration = nil end
    if state.job then state.job:cancel(); state.job = nil end
  end

  local function close(result)
    stop_all()
    state.result, state.result_set = result, true
    local g = { win:Pos()[1], win:Pos()[2], win:Size()[1], win:Size()[2] }
    if g[3] and g[3] > 0 then settings.geometry = g end
    storage.save("settings", settings)
    disp:ExitLoop()
  end

  ---------------------------------------------------------------- Referenz
  function win.On.RefCombo.CurrentIndexChanged()
    if state.building or busy() then return end
    local cand = session.candidates and session.candidates[items.RefCombo.CurrentIndex + 1]
    if cand and cand ~= session.ref then
      session:select(cand, true)
      update_reference_view(); update_calib_info(); update_plan_info(); update_controls()
      set_status(session:blocker() or "Referenz gewählt: " .. cand.name)
    end
  end

  function win.On.RefReload.Clicked()
    if busy() then return end
    session.timeline_id = nil
    poll_resolve()
    set_status("Media Pool neu durchsucht: " .. #(session.candidates or {}) .. " Kandidat(en)")
  end

  ---------------------------------------------------------------- Kalibrierung
  function win.On.Calibrate.Clicked()
    if busy() then return end
    local frame = session:playhead_frame()
    if not frame then set_status("Playhead-Position konnte nicht gelesen werden.") return end
    local cal, err = session.Calibration.start(session:env(), frame)
    if not cal then set_status("Kalibrierung nicht möglich: " .. tostring(err)) return end
    state.calibration = cal
    set_bar(0, "Kalibriere bei " .. session:frame_tc(frame) .. " …")
    items.BarInfo.Text = "16 Viewer-Bilder ab dem Playhead werden geholt, danach rechnet die GPU-Engine"
    set_status("Kalibrierung läuft …")
    update_controls()
  end

  local function tick_calibration()
    local res = state.calibration:tick()
    if not res then set_bar(state.calibration:fraction(), "Kalibriere …") return end
    state.calibration = nil
    if res.ok then
      session.calib = session:load_calibration() or res.meta
      update_calib_info()
      set_bar(1, "Kalibrierung abgeschlossen")
      items.BarInfo.Text = ""
      set_status(res.meta.suspicious and "Kalibriert – aber mit großen Unterschieden. Ggf. an anderer Stelle wiederholen."
        or "Kalibriert. Jetzt »Start Comparison«.")
      util.log("Kalibrierung", res.meta.tc, "th", res.meta.th_block, res.meta.th_avg)
    else
      set_bar(0, "Kalibrierung fehlgeschlagen")
      set_status("Kalibrierung fehlgeschlagen: " .. tostring(res.message))
      util.log("Kalibrierung fehlgeschlagen:", res.message)
    end
    update_controls()
  end

  ---------------------------------------------------------------- Vergleich
  function win.On.Start.Clicked()
    if busy() or not session.calib then return end
    local env = session:env()
    env.sensitivity = Session.SENSITIVITY[settings.sensitivity] or 1
    env.workers = settings.workers
    local plan = session:plan(settings.mode)
    local job, err = session.Job.start(env, session.calib, plan)
    if not job then set_status("Start nicht möglich: " .. tostring(err)) return end
    state.job, state.last_job = job, nil
    show_ranges({}, "")
    set_bar(0, "Starte …")
    set_status(string.format("Prüfe %s Frames aus dem Viewer · %d parallele Operation(en) auf der GPU", fmt_int(job.total), job.workers))
    util.log("Vergleich gestartet:", job.total, "Frames,", #plan.segments, "Shots, Modus", plan.mode, ",", job.workers, "Operationen")
    update_controls()
  end

  function win.On.Cancel.Clicked()
    if state.calibration then
      state.calibration:cancel(); state.calibration = nil
      set_bar(0, "Kalibrierung abgebrochen")
    elseif state.job then
      state.job:cancel(); state.job = nil
      set_bar(0, "Abgebrochen")
      items.BarInfo.Text = "Alle temporären Bilder wurden gelöscht, Playhead zurückgesetzt."
      util.log("Vergleich abgebrochen")
    end
    set_status("Abgebrochen.")
    update_controls()
  end

  local function finish_job(job)
    state.job, state.last_job = nil, job
    if job.state == "done" then
      local th = session:thresholds(settings.sensitivity)
      local ranges = job:ranges(th)
      saved_results[session.timeline_id] = { ranges = ranges, level = settings.sensitivity, date = os.date("%Y-%m-%d %H:%M") }
      storage.save("results", saved_results)
      set_bar(1, string.format("Fertig – %s Frames geprüft", fmt_int(job.total)))
      items.BarInfo.Text = "Dauer " .. tc.duration(os.time() - job.started)
      show_ranges(ranges)
      set_status(#ranges == 0 and "Keine Abweichungen gefunden." or (#ranges .. " Abweichung(en) gefunden."))
      util.log("Vergleich fertig:", #ranges, "Abweichungen")
    else
      set_bar(job.compared / math.max(1, job.total), "Fehler")
      set_status("Vergleich fehlgeschlagen: " .. tostring(job.error))
      util.log("Vergleich fehlgeschlagen:", job.error)
    end
    update_controls()
  end

  local function tick_job()
    local job = state.job
    job:tick()
    if job.state ~= "running" then finish_job(job) return end
    local p = job:progress()
    local eta = p.eta and ("Rest ca. " .. tc.duration(p.eta)) or "Restzeit wird ermittelt …"
    set_bar(p.fraction, string.format("%s / %s Frames · %d %% · %s", fmt_int(p.compared), fmt_int(p.total),
      math.floor(p.fraction * 100), eta))
    items.BarInfo.Text = string.format("Shot %s / %s · aktuell %s · bisher %s auffällige Frames · vergangen %s",
      fmt_int(p.segment or 0), fmt_int(p.segments), p.current and session:frame_tc(p.current) or "–",
      fmt_int(p.mismatches), tc.duration(p.elapsed))
  end

  ---------------------------------------------------------------- Ergebnisse
  local function selected_range(ev)
    local it = ev and ev.item or tree:CurrentItem()
    local idx = it and tonumber(it.Text[0])
    return idx and state.ranges[idx]
  end

  function win.On.Results.ItemDoubleClicked(ev)
    local r = selected_range(ev)
    if r then session:jump(r.first); set_status("Playhead auf " .. session:frame_tc(r.first)) end
  end
  function win.On.Results.ItemClicked(ev)
    local r = selected_range(ev)
    if r then session:jump(r.first) end
  end

  function win.On.Markers.Clicked()
    local n = session:add_markers(state.ranges)
    set_status(n .. " rote Marker gesetzt (ersetzt frühere Conformer-Marker).")
  end
  function win.On.ClearMarkers.Clicked()
    set_status(session:remove_markers() .. " Conformer-Marker entfernt.")
  end

  function win.On.Mode.CurrentIndexChanged()
    settings.mode = items.Mode.CurrentIndex == 1 and "all" or "shots"
    storage.save("settings", settings)
    update_plan_info()
  end

  function win.On.Workers.ValueChanged()
    settings.workers = math.max(1, math.floor(items.Workers.Value))
    storage.save("settings", settings)
  end

  function win.On.Sens.ValueChanged()
    settings.sensitivity = math.floor(items.Sens.Value + 0.5)
    update_sens_text()
    storage.save("settings", settings)
    if state.last_job and state.last_job.state == "done" and session.calib then
      local ranges = state.last_job:ranges(session:thresholds(settings.sensitivity))
      saved_results[session.timeline_id] = { ranges = ranges, level = settings.sensitivity, date = os.date("%Y-%m-%d %H:%M") }
      storage.save("results", saved_results)
      show_ranges(ranges)
    end
  end

  ---------------------------------------------------------------- Update-UI
  local function show_update(info)
    state.update_info = info
    local txt = string.format("<b>Update verfügbar:</b> v%s (installiert: v%s)", info.latest, info.current)
    if info.restart then txt = txt .. "<br>Dieses Update erfordert einen Neustart von DaVinci Resolve." end
    if ctx.dev then
      txt = txt .. "<br><i>Dev-Modus: Installation deaktiviert (Repo per git aktualisieren).</i>"
      items.UpdateNow.Enabled = false
    end
    items.UpdateText.Text = txt
    items.UpdateBox.Hidden = false
    win:RecalcLayout()
  end

  local function hide_update()
    items.UpdateBox.Hidden = true
    win:RecalcLayout()
  end

  function win.On.UpdateNow.Clicked()
    local info = state.update_info
    if not info then return end
    if busy() then set_status("Bitte erst den laufenden Vorgang beenden oder abbrechen.") return end
    items.UpdateNow.Enabled = false
    items.UpdateText.Text = "Installiere v" .. info.latest .. " …"
    set_status("Update wird geladen …")
    local ok, msg = updater.install(info)
    if not ok then
      items.UpdateText.Text = "<b>Update fehlgeschlagen:</b> " .. tostring(msg)
      items.UpdateNow.Enabled = true
      return
    end
    util.log("Update auf v" .. info.latest .. " installiert")
    if info.restart then
      set_status("Starte DaVinci Resolve neu …")
      close("quit")
      updater.restart_resolve(resolve)
    else
      close("reload")   -- neuer Code wird sofort geladen – kein Neustart nötig
    end
  end

  function win.On.UpdateLater.Clicked() hide_update() end

  function win.On.UpdateSkip.Clicked()
    if state.update_info then
      settings.skip_version = state.update_info.latest
      storage.save("settings", settings)
    end
    hide_update()
  end

  win.On[WIN_ID].Close = function() close("quit") end

  ---------------------------------------------------------------- Timer
  -- Ein Timer für alles: Timeline beobachten, Kalibrierung/Vergleich vorantreiben,
  -- Update-Ergebnis, Dev-Hot-Reload. Nichts davon blockiert Resolve.
  local timer = ui:Timer{ ID = "ConformerTick", Interval = config.poll_interval }
  -- Während eines Laufs: Timer anhalten, arbeiten, neu starten. So bleibt nach
  -- jedem Viewer-Bild ein festes Zeitfenster, in dem Klicks (Cancel!) und
  -- Fensterbewegungen verarbeitet werden – der Timer kann sie nie verdrängen.
  local BUSY_GAP = 120
  local tick
  function disp.On.Timeout()
    local was_busy = busy()
    if was_busy then timer:Stop() end
    tick()
    local want = busy() and BUSY_GAP or config.poll_interval
    if state.interval ~= want then state.interval = want; timer.Interval = want end
    if state.result_set then return end
    if was_busy or busy() then timer:Start() end
  end

  tick = function()
    state.ticks = state.ticks + 1

    if state.calibration then
      local ok, err = pcall(tick_calibration)
      if not ok then stop_all(); set_status("Fehler: " .. tostring(err)); update_controls() end
    elseif state.job then
      local ok, err = pcall(tick_job)
      if not ok then stop_all(); set_status("Fehler: " .. tostring(err)); update_controls() end
    else
      poll_resolve()
    end

    local info = updater.poll()
    if info then
      if info.status == "available" and settings.skip_version ~= info.latest then
        show_update(info)
        set_status("Update v" .. info.latest .. " verfügbar")
      elseif info.status == "error" then
        util.log("Update-Prüfung:", info.message)
      end
    end

    if ctx.dev and state.ticks % 2 == 0 then
      local s = dev_signature()
      if state.dev_sig and s ~= state.dev_sig then state.pending_reload = true end
      state.dev_sig = s
      -- Hot-Reload erst, wenn kein Vergleich läuft
      if state.pending_reload and not busy() then
        util.log("Quellcode geändert – Hot-Reload")
        timer:Stop()
        close("reload")
        return
      end
    end

    -- Nur für automatisierte Tests (tests/resolve/*): Der Hook bekommt Zugriff
    -- auf das Fenster und kann es mit "quit"/"reload" beenden.
    if ctx.test_hook then
      local verdict = ctx.test_hook(state.ticks, { win = win, items = items, tree = tree, state = state,
                                                   settings = settings, session = session })
      if verdict then close(verdict) return end
    end
  end

  ---------------------------------------------------------------- Start
  update_sens_text()
  session:refresh()
  full_refresh()
  updater.start_check()
  if ctx.dev then state.dev_sig = dev_signature() end

  win:Show()
  timer:Start()
  disp:RunLoop()
  timer:Stop()
  stop_all()
  win:Hide()
  return state.result
end

return M
