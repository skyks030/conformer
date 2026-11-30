-- Hauptfenster (bewusst schlicht):
--   Timeline + verknüpfte Offline-Referenz · Check Current Frame · Schwelle 0–100 %
--   · Prüfmodus + parallele Operationen · Start/Cancel · Fortschritt mit fps · Ergebnisse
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

-- Schwellen-Regler mit Markierung, wo der zuletzt geprüfte Frame liegt
local function slider_style(mark)
  local groove = "#3a3a3a"
  if mark then
    local p = math.max(0.004, math.min(0.996, mark))
    groove = string.format("qlineargradient(x1:0, y1:0, x2:1, y2:0, stop:0 #3a3a3a, stop:%.4f #3a3a3a, stop:%.4f #f0b030, " ..
      "stop:%.4f #f0b030, stop:%.4f #3a3a3a, stop:1 #3a3a3a)", p - 0.004, p - 0.0039, p + 0.0039, p + 0.004)
  end
  return "QSlider::groove:horizontal { height: 10px; border-radius: 3px; background: " .. groove .. "; } " ..
    "QSlider::handle:horizontal { background: #ddd; width: 12px; margin: -4px 0; border-radius: 6px; }"
end

local function html(s) return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")) end
local function pct(v) return (string.format("%.1f %%", v):gsub("%.", ",")) end
local function fmt_int(n)
  local s = tostring(math.floor(n or 0))
  return (s:reverse():gsub("(%d%d%d)", "%1."):reverse():gsub("^%.", ""))
end
local function dec(v) return (string.format("%.1f", v or 0):gsub("%.", ",")) end

function M.run(ctx)
  local util, storage, updater, config = ctx.util, ctx.storage, ctx.updater, ctx.config
  local resolve = ctx.resolve
  local ui = ctx.fu.UIManager
  local disp = bmd.UIDispatcher(ui)

  -- Nur ein Fenster gleichzeitig: bei erneutem Menüaufruf vorhandenes nach vorn holen.
  if ctx.reloads == 0 then
    local existing = ui:FindWindow(WIN_ID)
    if existing then existing:Show(); existing:Raise(); return "quit" end
  end

  local Session = ctx.import("lib/conform/session")
  local session = Session.new(ctx)
  local tc = session.tc

  local Runs = ctx.import("lib/conform/runs")
  local userdata = ctx.root .. "/userdata"
  local settings = storage.load("settings", {})
  settings.threshold = tonumber(settings.threshold) or 95.0
  settings.workers = settings.workers or 1
  settings.mode = (settings.mode == "all") and "all" or "shots"

  local title = "Conformer v" .. ctx.version .. (ctx.dev and "  [DEV]" or "")
  local win = disp:AddWindow({
    ID = WIN_ID, WindowTitle = title, Geometry = settings.geometry or { 200, 160, 560, 560 },
    Events = { Close = true, Resize = true, Move = true },
  }, ui:VGroup{ Spacing = 6,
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
    ui:HGroup{ Weight = 0,
      ui:Label{ ID = "Info", Text = "…", WordWrap = true, Weight = 1 },
      ui:Button{ ID = "CheckUpdate", Text = "Nach Updates suchen", Weight = 0 },
    },
    -- Nur sichtbar, wenn ffmpeg fehlt: fertiger Installationsbefehl
    ui:VGroup{ ID = "FfBox", Weight = 0, Hidden = true,
      ui:Label{ ID = "FfText", Text = "", WordWrap = true,
                StyleSheet = "QLabel { background: #4a3a1e; color: #ffe9c4; padding: 6px; border-radius: 4px; }" },
      ui:LineEdit{ ID = "FfCmd", ReadOnly = true, Weight = 0 },
      ui:HGroup{ Weight = 0,
        ui:Button{ ID = "FfRun", Text = "Im Terminal ausführen", Weight = 0 },
        ui:Button{ ID = "FfCopy", Text = "Befehl kopieren", Weight = 0 },
        ui:HGap(0, 1),
      },
    },
    ui:HGroup{ Weight = 0,
      ui:Button{ ID = "Check", Text = "Check Current Frame", Weight = 0 },
      ui:Label{ ID = "CheckResult", Text = "", Weight = 1, WordWrap = true },
    },
    ui:HGroup{ Weight = 0,
      ui:Label{ Text = "Markieren unter", Weight = 0 },
      ui:Slider{ ID = "Threshold", Minimum = 0, Maximum = 1000, Value = math.floor(settings.threshold * 10 + 0.5),
                 Orientation = "Horizontal", Weight = 1, Events = { ValueChanged = true }, StyleSheet = slider_style(nil) },
      ui:Label{ ID = "ThresholdText", Text = "", Weight = 0, MinimumSize = { 60, 0 } },
    },
    ui:HGroup{ Weight = 0,
      ui:ComboBox{ ID = "Mode", Weight = 1 },
      ui:Label{ Text = "Parallel:", Weight = 0 },
      ui:SpinBox{ ID = "Workers", Minimum = 1, Maximum = 16, Value = settings.workers, Weight = 0, Events = { ValueChanged = true },
                  ToolTip = "Wie viele Frames die GPU-Engine gleichzeitig berechnet" },
    },
    ui:HGroup{ Weight = 0,
      ui:Button{ ID = "Start", Text = "Start Comparison", Weight = 1 },
      ui:Button{ ID = "Cancel", Text = "Cancel", Weight = 0, Enabled = false },
    },
    ui:Label{ ID = "Bar", Text = "Bereit", Alignment = { AlignHCenter = true, AlignVCenter = true }, Weight = 0, StyleSheet = bar_style(0) },
    ui:Label{ ID = "BarInfo", Text = "", Weight = 0, WordWrap = true, StyleSheet = "QLabel { color: #aaa; }" },
    ui:HGroup{ Weight = 0,
      ui:Label{ Text = "Lauf:", Weight = 0 },
      ui:ComboBox{ ID = "Runs", Weight = 1 },
    },
    ui:Tree{ ID = "Results", Weight = 1, MinimumSize = { 0, 70 }, RootIsDecorated = false, AlternatingRowColors = true,
             SelectionMode = "SingleSelection", Events = { ItemClicked = true, ItemDoubleClicked = true } },
    ui:HGroup{ Weight = 0,
      ui:Label{ ID = "ResultInfo", Text = "", Weight = 1, WordWrap = true },
      ui:Button{ ID = "Markers", Text = "Als Marker setzen", Weight = 0, Enabled = false },
      ui:Button{ ID = "ClearMarkers", Text = "Marker entfernen", Weight = 0, Enabled = false,
                 ToolTip = "Entfernt nur die Marker des angezeigten Laufs" },
    },
    ui:HGroup{ Weight = 0,
      ui:HGap(0, 1),
      ui:Button{ ID = "ClearAllMarkers", Text = "Alle Conformer-Marker entfernen", Weight = 0,
                 ToolTip = "Entfernt alle von Conformer gesetzten Marker dieser Timeline – eigene Marker bleiben erhalten" },
    },
    ui:Label{ ID = "Status", Text = "", Weight = 0, WordWrap = true, StyleSheet = "QLabel { color: #888; }" },
  })

  local items = win:GetItems()
  local tree = items.Results
  local hdr = tree:NewItem()
  hdr.Text[0] = "#"; hdr.Text[1] = "TC In"; hdr.Text[2] = "TC Out"; hdr.Text[3] = "Frames"; hdr.Text[4] = "Übereinstimmung"
  tree:SetHeaderItem(hdr)
  tree.ColumnCount = 5
  tree.ColumnWidth[0] = 40; tree.ColumnWidth[1] = 105; tree.ColumnWidth[2] = 105; tree.ColumnWidth[3] = 65
  items.Mode:AddItem("Shots prüfen (Anfang, Mitte, Ende)")
  items.Mode:AddItem("Jeden Frame prüfen")
  items.Mode.CurrentIndex = settings.mode == "all" and 1 or 0

  local state = { result = "quit", ticks = 0, ranges = {}, job = nil, last_job = nil, check = nil, last_check = nil,
                  runs = {}, run = nil, run_meta = nil, building = false, manual_update = false }

  local function set_status(s) items.Status.Text = s end

  -- Umbrechende Textfelder: Das UIManager-Layout berechnet ihre Höhe bei Zeilenumbruch
  -- nicht neu (Text wird abgeschnitten). Deshalb Höhe hier aus Textlänge und Breite
  -- bestimmen; die Ergebnistabelle (Weight 1) nimmt den restlichen Platz ein.
  local WRAP = { Info = 0, UpdateText = 12, FfText = 12, CheckResult = 0, BarInfo = 0, ResultInfo = 0, Status = 0 }
  local CHAR_W, LINE_H = 7, 17          -- bewusst großzügig: lieber etwas Luft als abgeschnitten
  local fitted = {}
  local function plain(t)
    return (tostring(t or ""):gsub("<br%s*/?>", "\n"):gsub("<[^>]*>", ""):gsub("&%a+;", "x"))
  end
  local function fit_labels()
    local changed = false
    local win_w = (win:Size() or {})[1] or 500
    for id, pad in pairs(WRAP) do
      local el = items[id]
      local w = (el:Size() or {})[1] or 0
      if w < 40 then w = win_w - 40 end
      local text = el.Text or ""
      local key = text .. "|" .. w
      if fitted[id] ~= key then
        fitted[id] = key
        local per = math.max(10, math.floor((w - pad) / CHAR_W))
        local lines = 0
        for seg in (plain(text) .. "\n"):gmatch("([^\n]*)\n") do
          local chars = select(2, seg:gsub("[^\128-\191]", ""))     -- Zeichen statt Bytes (UTF-8)
          lines = lines + math.max(1, math.ceil(chars / per))
        end
        local h = lines * LINE_H + pad + 2
        el.MinimumSize = { 0, h }
        el.MaximumSize = { 16777215, h }
        changed = true
      end
    end
    if changed then win:RecalcLayout() end
  end
  local function busy() return state.job ~= nil or state.check ~= nil end
  local function set_bar(frac, text) items.Bar.StyleSheet = bar_style(frac); items.Bar.Text = text end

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
      it.Text[4] = pct(r.min_sim)
      tree:AddTopLevelItem(it)
    end
    items.ResultInfo.Text = info or (#state.ranges == 0 and "" or (#state.ranges .. " Abweichung(en) – Klick springt zur Stelle"))
  end

  local function update_threshold_text() items.ThresholdText.Text = pct(settings.threshold) end

  local function update_controls()
    local blocked = session:blocker() ~= nil
    local b = busy()
    items.Check.Enabled = not b and not blocked
    items.Start.Enabled = not b and not blocked
    items.Cancel.Enabled = state.job ~= nil
    items.Mode.Enabled = not b
    items.Workers.Enabled = not b
    items.Markers.Enabled = not b and #state.ranges > 0 and state.run_meta ~= nil
    items.ClearMarkers.Enabled = not b and state.run_meta ~= nil
    items.ClearAllMarkers.Enabled = not b and session.timeline ~= nil
    items.Runs.Enabled = not b and #state.runs > 0
  end

  local function idle_bar()
    if session:blocker() then set_bar(0, "Bereit") items.BarInfo.Text = "" return end
    local ok, plan = pcall(session.plan, session, settings.mode)
    if not ok then set_bar(0, "Bereit") return end
    local fps = tonumber(settings.last_fps) or 2
    set_bar(0, string.format("Bereit · %s Frames (%s Shots) · ca. %s", fmt_int(#plan.frames), fmt_int(#plan.segments),
      tc.duration(#plan.frames / math.max(0.1, fps))))
  end

  local function update_info()
    if not session.timeline then
      items.Info.Text = "<i>Keine Timeline geöffnet.</i>"
    elseif session.ref then
      items.Info.Text = string.format("Timeline <b>%s</b> · Offline-Referenz <b>%s</b>", html(session.tl_name), html(session.ref.name))
    else
      items.Info.Text = string.format("Timeline <b>%s</b> · <span style='color:#e05a4f'>%s</span>", html(session.tl_name or "–"),
        html(session:blocker() or ""))
    end
  end

  -- Läufe der aktiven Timeline ins Dropdown laden und einen auswählen (Standard: neuester)
  local function select_run(meta)
    state.run_meta, state.run = meta, nil
    if meta then
      local ok, run = pcall(Runs.load, util, userdata, session.timeline_id, meta.id)
      state.run = ok and run or nil
      if meta.threshold then
        settings.threshold = meta.threshold
        state.building = true
        items.Threshold.Value = math.floor(meta.threshold * 10 + 0.5)
        state.building = false
        update_threshold_text()
      end
    end
    if state.run then
      local ranges = Runs.ranges(state.run, settings.threshold)
      show_ranges(ranges, string.format("%d Abweichung(en) bei %s · Lauf vom %s", #ranges, pct(settings.threshold), meta.date))
    else
      show_ranges({}, meta and "Messwerte dieses Laufs nicht gefunden" or "Noch kein Vergleich für diese Timeline")
    end
    update_controls()
  end

  local function run_label(r)
    return string.format("%s · %s · %s Frames%s", r.date, r.mode == "all" and "jeder Frame" or "Shots",
      fmt_int(r.frames), r.fps and (" · " .. dec(r.fps) .. " fps") or "")
  end

  local function load_runs(select_id)
    state.runs = session.timeline_id and Runs.list(util, userdata, session.timeline_id) or {}
    state.building = true
    items.Runs:Clear()
    local pick = 1
    for i, r in ipairs(state.runs) do
      items.Runs:AddItem(run_label(r))
      if select_id and r.id == select_id then pick = i end
    end
    if #state.runs == 0 then items.Runs:AddItem("– noch kein Vergleich –") end
    items.Runs.CurrentIndex = (#state.runs > 0) and (pick - 1) or 0
    state.building = false
    select_run(state.runs[pick])
  end

  local function update_ffmpeg_box()
    if session.ffmpeg then
      if not items.FfBox.Hidden then items.FfBox.Hidden = true; win:RecalcLayout() end
      return
    end
    local cmd, via = session:ffmpeg_install_command()
    items.FfText.Text = "<b>ffmpeg fehlt.</b> Conformer braucht es, um die Offline-Referenz zu lesen. " ..
      (via == "brew" and "Installation über Homebrew:" or
        "Homebrew ist nicht installiert – dieser Befehl lädt ein fertiges ffmpeg (aktuelles Release für deinen Mac) in den Conformer-Ordner:") ..
      "<br>Nach der Installation erkennt Conformer ffmpeg automatisch."
    items.FfCmd.Text = cmd
    if items.FfBox.Hidden then items.FfBox.Hidden = false; win:RecalcLayout() end
  end

  local function full_refresh()
    update_ffmpeg_box()
    update_info()
    load_runs()
    local blocker = session:blocker()
    set_status(blocker and ("<span style='color:#e05a4f'>" .. html(blocker) .. "</span>" ..
      ((blocker:find("verknüpft") and "<br>In Resolve: Media Pool › Rechtsklick auf die Timeline › Timelines › Link Offline Reference Clip.") or ""))
      or "Bereit. Tipp: »Check Current Frame« an einer passenden Stelle zeigt, wo die Schwelle liegen sollte.")
    idle_bar()
    update_controls()
  end

  local function poll_resolve()
    if busy() then return end
    -- Fehlt ffmpeg, regelmäßig nachsehen, ob es inzwischen installiert wurde
    if not session.ffmpeg and state.ticks % 4 == 0 and session:find_tools() then
      full_refresh()
      set_status("ffmpeg gefunden: " .. session.ffmpeg)
    end
    local ok, changed = pcall(session.refresh, session)
    if not ok then set_status("Fehler beim Lesen der Timeline: " .. tostring(changed)) return end
    if changed then full_refresh() end
  end

  local function dev_signature()
    return util.exec("find " .. util.q(ctx.app .. "/") .. " \\( -name '*.lua' -o -name VERSION \\) -exec stat -f '%m%N' {} + | sort | md5")
  end

  local function stop_all()
    if state.check then state.check.cancel(); state.check = nil end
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

  -- Verknüpfung kann sich in Resolve geändert haben: vor Aktionen neu lesen
  local function ensure_reference()
    pcall(session.refresh, session, true)
    full_refresh()
    return session:blocker() == nil
  end

  ---------------------------------------------------------------- Check Current Frame
  function win.On.Check.Clicked()
    if busy() or not ensure_reference() then return end
    local chk, err = session:check_current()
    if not chk then set_status("Check nicht möglich: " .. tostring(err)) return end
    state.check = chk
    items.CheckResult.Text = "Prüfe " .. session:frame_tc(chk.frame) .. " …"
    update_controls()
  end

  local function tick_check()
    local res = state.check.poll()
    if not res then return end
    local frame = state.check.frame
    state.check = nil
    if res.ok then
      state.last_check = res.sim
      local flagged = res.sim < settings.threshold
      items.CheckResult.Text = string.format("%s: <b>%s</b> Übereinstimmung – %s", session:frame_tc(frame), pct(res.sim),
        flagged and "<span style='color:#e05a4f'>würde markiert</span>" or "<span style='color:#5fbf7f'>gilt als gleich</span>")
      items.Threshold.StyleSheet = slider_style(res.sim / 100)
      set_status("Die gelbe Markierung am Regler zeigt den geprüften Frame. Schwelle knapp darunter setzen, um solche Frames als gleich zu werten.")
    else
      items.CheckResult.Text = "<span style='color:#e05a4f'>Check fehlgeschlagen</span>"
      set_status(tostring(res.message))
    end
    update_controls()
  end

  ---------------------------------------------------------------- Vergleich
  function win.On.Start.Clicked()
    if busy() or not ensure_reference() then return end
    local env = session:env()
    env.workers = settings.workers
    local plan = session:plan(settings.mode)
    local job, err = session.Job.start(env, plan)
    if not job then set_status("Start nicht möglich: " .. tostring(err)) return end
    state.job, state.last_job = job, nil
    show_ranges({}, "")
    set_bar(0, "Starte …")
    set_status(string.format("Prüfe %s Frames · %d parallele Operation(en)", fmt_int(job.total), job.workers))
    util.log("Vergleich gestartet:", job.total, "Frames,", #plan.segments, "Shots, Modus", plan.mode, ",", job.workers, "Operationen")
    update_controls()
  end

  function win.On.Cancel.Clicked()
    if state.job then
      state.job:cancel(); state.job = nil
      set_bar(0, "Abgebrochen")
      items.BarInfo.Text = "Alle temporären Bilder gelöscht, Playhead zurückgesetzt."
      util.log("Vergleich abgebrochen")
      set_status("Abgebrochen.")
    end
    update_controls()
  end

  local function speed_text(p)
    local t = string.format("<b>%s fps</b> · pro Frame – Resolve: Playhead %d ms, Viewer-Export %d ms · Engine: Bild %s, Referenz %s, GPU %s, Metrik %s ms",
      dec(p.fps), math.floor(p.ms_playhead + 0.5), math.floor(p.ms_export + 0.5), dec(p.ms_still), dec(p.ms_ref), dec(p.ms_gpu), dec(p.ms_metric))
    if p.fallback then
      t = t .. "<br><span style='color:#d9a33b'>Langsamer Modus: Für volle Geschwindigkeit in Resolve › Einstellungen › System › Allgemein › „Externes Scripting verwenden“ auf „Lokal“ stellen.</span>"
    end
    return t
  end

  local function finish_job(job)
    state.job, state.last_job = nil, job
    local p = job:progress()
    if job.state == "done" then
      local meta = Runs.save(util, userdata, session.timeline_id, job:run_data(),
        { threshold = settings.threshold, fps = p.fps, ref_name = session.ref and session.ref.name, workers = job.workers })
      local ranges = Runs.ranges(job:run_data(), settings.threshold)
      local avg = p.fps
      if avg > 0 then settings.last_fps = avg; storage.save("settings", settings) end
      set_bar(1, string.format("Fertig – %s Frames in %s (⌀ %s fps)", fmt_int(p.compared), tc.duration(p.elapsed), dec(avg)))
      items.BarInfo.Text = speed_text(p)
      load_runs(meta.id)
      set_status(#ranges == 0 and "Keine Abweichungen gefunden." or (#ranges .. " Abweichung(en) gefunden."))
      util.log(string.format("Vergleich fertig: %d Abweichungen, %d Frames, %.1f fps, Playhead %.0f ms, Export %.0f ms, Engine %.1f/%.1f/%.1f/%.1f ms",
        #ranges, p.compared, avg, p.ms_playhead, p.ms_export, p.ms_still, p.ms_ref, p.ms_gpu, p.ms_metric))
    else
      set_bar(p.fraction, "Fehler")
      set_status("Vergleich fehlgeschlagen: " .. tostring(job.error))
      util.log("Vergleich fehlgeschlagen:", job.error)
    end
    update_controls()
  end

  local function tick_job()
    local job = state.job
    job:tick()
    if job.state ~= "running" then finish_job(job) return end
    if state.ticks % 5 ~= 0 then return end        -- Anzeige nicht bei jedem Tick neu zeichnen
    local p = job:progress()
    set_bar(p.fraction, string.format("%s / %s Frames · %d %% · %s", fmt_int(p.compared), fmt_int(p.total),
      math.floor(p.fraction * 100), p.eta and ("Rest ca. " .. tc.duration(p.eta)) or "…"))
    items.BarInfo.Text = speed_text(p) .. string.format(" · Shot %s/%s", fmt_int(p.segment or 0), fmt_int(p.segments))
  end

  ---------------------------------------------------------------- Ergebnisse & Einstellungen
  local function selected_range(ev)
    local it = ev and ev.item or tree:CurrentItem()
    local idx = it and tonumber(it.Text[0])
    return idx and state.ranges[idx]
  end
  function win.On.Results.ItemClicked(ev) local r = selected_range(ev); if r then session:jump(r.first) end end
  function win.On.Results.ItemDoubleClicked(ev) local r = selected_range(ev); if r then session:jump(r.first) end end

  function win.On.Markers.Clicked()
    if not state.run_meta then return end
    local n, skipped = session:add_markers(state.ranges, state.run_meta.id)
    set_status(n .. " rote Marker für diesen Lauf gesetzt" ..
      (skipped > 0 and (" · " .. skipped .. " übersprungen (an der Stelle liegt schon ein anderer Marker)") or "") .. ".")
  end
  function win.On.ClearMarkers.Clicked()
    if not state.run_meta then return end
    set_status(session:remove_markers(state.run_meta.id) .. " Marker dieses Laufs entfernt.")
  end
  function win.On.ClearAllMarkers.Clicked()
    set_status(session:remove_markers(nil) .. " Conformer-Marker entfernt (eigene Marker bleiben erhalten).")
  end

  function win.On.Runs.CurrentIndexChanged()
    if state.building or busy() then return end
    select_run(state.runs[items.Runs.CurrentIndex + 1])
  end

  function win.On.FfRun.Clicked()
    if session:run_in_terminal(items.FfCmd.Text) then
      set_status("Installation läuft im Terminal. Conformer erkennt ffmpeg danach automatisch.")
    else
      set_status("Terminal konnte nicht geöffnet werden – bitte den Befehl kopieren und im Terminal einfügen.")
    end
  end
  function win.On.FfCopy.Clicked()
    local f = io.popen("/usr/bin/pbcopy", "w")
    if f then f:write(items.FfCmd.Text); f:close() end
    set_status("Befehl kopiert – im Terminal einfügen (⌘V) und Enter drücken.")
  end

  function win.On.CheckUpdate.Clicked()
    state.manual_update = true
    updater.start_check()
    set_status("Suche nach Updates …")
  end

  function win.On.Threshold.ValueChanged()
    if state.building then return end
    settings.threshold = math.floor(items.Threshold.Value + 0.5) / 10
    update_threshold_text()
    storage.save("settings", settings)
    if state.run and state.run_meta then
      local ranges = Runs.ranges(state.run, settings.threshold)
      Runs.update(util, userdata, session.timeline_id, state.run_meta.id, { threshold = settings.threshold })
      state.run_meta.threshold = settings.threshold
      show_ranges(ranges, string.format("%d Abweichung(en) bei %s · Lauf vom %s", #ranges, pct(settings.threshold), state.run_meta.date))
    end
    update_controls()
  end

  function win.On.Mode.CurrentIndexChanged()
    settings.mode = items.Mode.CurrentIndex == 1 and "all" or "shots"
    storage.save("settings", settings)
    idle_bar()
  end

  function win.On.Workers.ValueChanged()
    settings.workers = math.max(1, math.floor(items.Workers.Value))
    storage.save("settings", settings)
  end

  ---------------------------------------------------------------- Update-UI
  local update_info_data
  local function show_update(info)
    update_info_data = info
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
  local function hide_update() items.UpdateBox.Hidden = true; win:RecalcLayout() end

  function win.On.UpdateNow.Clicked()
    local info = update_info_data
    if not info then return end
    if busy() then set_status("Bitte erst den laufenden Vorgang beenden oder abbrechen.") return end
    items.UpdateNow.Enabled = false
    items.UpdateText.Text = "Installiere v" .. info.latest .. " …"
    local ok, msg = updater.install(info)
    if not ok then
      items.UpdateText.Text = "<b>Update fehlgeschlagen:</b> " .. tostring(msg)
      items.UpdateNow.Enabled = true
      return
    end
    util.log("Update auf v" .. info.latest .. " installiert")
    if info.restart then close("quit"); updater.restart_resolve(resolve) else close("reload") end
  end
  function win.On.UpdateLater.Clicked() hide_update() end
  function win.On.UpdateSkip.Clicked()
    if update_info_data then settings.skip_version = update_info_data.latest; storage.save("settings", settings) end
    hide_update()
  end

  win.On[WIN_ID].Close = function() close("quit") end
  win.On[WIN_ID].Resize = function() fit_labels() end

  ---------------------------------------------------------------- Timer
  -- Während eines Laufs: Timer anhalten, kurzen Schritt ausführen, neu starten. So bleibt
  -- nach jedem Schritt ein Zeitfenster für Klicks (Cancel!) und Fensterbewegungen.
  local timer = ui:Timer{ ID = "ConformerTick", Interval = config.poll_interval }
  local BUSY_GAP = 5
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
    if not busy() or state.ticks % 10 == 0 then fit_labels() end
    if state.check then
      local ok, err = pcall(tick_check)
      if not ok then state.check = nil; set_status("Fehler: " .. tostring(err)); update_controls() end
    elseif state.job then
      local ok, err = pcall(tick_job)
      if not ok then stop_all(); set_status("Fehler: " .. tostring(err)); update_controls() end
    else
      poll_resolve()
    end

    local info = updater.poll()
    if info then
      local manual = state.manual_update
      state.manual_update = false
      if info.status == "available" and (manual or settings.skip_version ~= info.latest) then
        show_update(info)
        if manual then set_status("Update v" .. info.latest .. " verfügbar.") end
      elseif info.status == "none" then
        if manual then set_status("Conformer ist aktuell (v" .. ctx.version .. ").") end
      elseif info.status == "error" then
        util.log("Update-Prüfung:", info.message)
        if manual then set_status("Update-Prüfung fehlgeschlagen: " .. tostring(info.message)) end
      end
    end

    if ctx.dev and not busy() and state.ticks % 2 == 0 then
      local s = dev_signature()
      if state.dev_sig and s ~= state.dev_sig then
        util.log("Quellcode geändert – Hot-Reload")
        close("reload")
        return
      end
      state.dev_sig = s
    end

    -- Nur für automatisierte Tests (tests/resolve/*)
    if ctx.test_hook then
      local verdict = ctx.test_hook(state.ticks, { win = win, items = items, tree = tree, state = state,
                                                   settings = settings, session = session })
      if verdict then close(verdict) return end
    end
  end

  ---------------------------------------------------------------- Start
  update_threshold_text()
  session:refresh(true)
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
