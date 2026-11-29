-- Hauptfenster: zeigt die Videospuren der aktuellen Timeline (live) mit
-- Checkboxen zum An-/Abwählen, plus Update-Banner und Dev-Hot-Reload.
local M = {}

local WIN_ID = "ConformerMain"

function M.run(ctx)
  local util, storage, updater, config = ctx.util, ctx.storage, ctx.updater, ctx.config
  local tracks = ctx.import("lib/tracks")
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

  local settings   = storage.load("settings", {})
  local selections = storage.load("selections", {})   -- [timeline_id] = { [index] = true }

  local title = "Conformer v" .. ctx.version .. (ctx.dev and "  [DEV]" or "")
  local geo = settings.geometry or { 200, 200, 460, 520 }

  local win = disp:AddWindow({
    ID = WIN_ID,
    WindowTitle = title,
    Geometry = geo,
    Events = { Close = true, Resize = true, Move = true },
  }, ui:VGroup{ Spacing = 6,
    ui:HGroup{ Weight = 0,
      ui:Label{ ID = "Header", Text = "<b>Conformer</b>", Weight = 1 },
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
    ui:Tree{ ID = "Tracks", Weight = 1, HeaderHidden = false, RootIsDecorated = false,
             AlternatingRowColors = true, SelectionMode = "NoSelection",
             Events = { ItemChanged = true, ItemClicked = true } },
    ui:HGroup{ Weight = 0,
      ui:Button{ ID = "SelectAll",  Text = "Alle wählen" },
      ui:Button{ ID = "SelectNone", Text = "Keine" },
      ui:HGap(0, 1),
      ui:Label{ ID = "SelCount", Text = "", Alignment = { AlignRight = true } },
    },
    ui:Label{ ID = "Status", Text = "", Weight = 0, StyleSheet = "QLabel { color: #888; }" },
  })

  local items = win:GetItems()
  local tree = items.Tracks

  local hdr = tree:NewItem()
  hdr.Text[0] = "Wahl"; hdr.Text[1] = "Spur"; hdr.Text[2] = "Name"; hdr.Text[3] = "Status"
  tree:SetHeaderItem(hdr)
  tree.ColumnCount = 4
  tree.ColumnWidth[0] = 50; tree.ColumnWidth[1] = 50; tree.ColumnWidth[2] = 200

  local state = {
    result = "quit",
    sig = nil,
    snap = nil,
    building = false,
    update_info = nil,
    dev_sig = nil,
    ticks = 0,
  }

  local function set_status(s) items.Status.Text = s end

  local function current_selection()
    local id = state.snap and state.snap.timeline_id
    if not id then return {} end
    selections[id] = selections[id] or {}
    return selections[id]
  end

  local function update_count()
    local sel, n, total = current_selection(), 0, 0
    for _, t in ipairs(state.snap and state.snap.tracks or {}) do
      total = total + 1
      if sel[t.index] then n = n + 1 end
    end
    items.SelCount.Text = string.format("%d von %d ausgewählt", n, total)
  end

  local function rebuild()
    local snap = state.snap
    state.building = true
    tree:Clear()
    if not snap.project then
      items.Context.Text = "<i>Kein Projekt geöffnet.</i>"
    elseif not snap.timeline then
      items.Context.Text = "Projekt: <b>" .. snap.project .. "</b><br><i>Keine Timeline geöffnet.</i>"
    else
      items.Context.Text = "Projekt: <b>" .. snap.project .. "</b> · Timeline: <b>" .. snap.timeline .. "</b>"
      local sel = current_selection()
      -- Oberste Spur zuerst, wie in der Resolve-Timeline
      for i = #snap.tracks, 1, -1 do
        local t = snap.tracks[i]
        local it = tree:NewItem()
        it.Flags = { ItemIsEnabled = true, ItemIsUserCheckable = true, ItemIsSelectable = false }
        it.CheckState[0] = sel[t.index] and "Checked" or "Unchecked"
        it.Text[1] = "V" .. t.index
        it.Text[2] = t.name
        local st = {}
        st[#st + 1] = t.enabled and "aktiv" or "deaktiviert"
        if t.locked then st[#st + 1] = "gesperrt" end
        it.Text[3] = table.concat(st, ", ")
        tree:AddTopLevelItem(it)
      end
    end
    state.building = false
    update_count()
  end

  local function refresh(force)
    local ok, snap, sig = pcall(tracks.snapshot, resolve)
    if not ok then set_status("Fehler beim Lesen: " .. tostring(snap)) return end
    if force or sig ~= state.sig then
      state.snap, state.sig = snap, sig
      rebuild()
    end
  end

  local function save_selection() storage.save("selections", selections) end

  local function on_item_toggled(item)
    if state.building or not item then return end
    local idx = tonumber((item.Text[1] or ""):match("^V(%d+)$"))
    if not idx then return end
    local sel = current_selection()
    sel[idx] = (item.CheckState[0] == "Checked") or nil
    save_selection()
    update_count()
  end

  -- Signatur aller Plugin-Quelldateien (nur im Dev-Modus) für Hot-Reload.
  local function dev_signature()
    return util.exec("find " .. util.q(ctx.app .. "/") .. " \\( -name '*.lua' -o -name VERSION \\) -exec stat -f '%m%N' {} + | sort | md5")
  end

  local function close(result)
    state.result = result
    local g = { win:Pos()[1], win:Pos()[2], win:Size()[1], win:Size()[2] }
    if g[3] and g[3] > 0 then settings.geometry = g end
    storage.save("settings", settings)
    disp:ExitLoop()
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
      -- Neuer Code wird sofort geladen – kein Neustart nötig.
      close("reload")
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

  ---------------------------------------------------------------- Events
  function win.On.Tracks.ItemChanged(ev) on_item_toggled(ev.item) end

  function win.On.SelectAll.Clicked()
    local sel = current_selection()
    for _, t in ipairs(state.snap and state.snap.tracks or {}) do sel[t.index] = true end
    save_selection(); refresh(true)
  end

  function win.On.SelectNone.Clicked()
    local id = state.snap and state.snap.timeline_id
    if id then selections[id] = {} end
    save_selection(); refresh(true)
  end

  win.On[WIN_ID].Close = function() close("quit") end

  -- Ein Timer für alles: Spuren-Polling, Update-Ergebnis, Dev-Hot-Reload.
  local timer = ui:Timer{ ID = "ConformerTick", Interval = config.poll_interval }
  function disp.On.Timeout(ev)
    state.ticks = state.ticks + 1
    refresh(false)

    local info = updater.poll()
    if info then
      if info.status == "available" and settings.skip_version ~= info.latest then
        show_update(info)
        set_status("Update v" .. info.latest .. " verfügbar")
      elseif info.status == "none" then
        set_status("Plugin ist aktuell (v" .. ctx.version .. ")")
      elseif info.status == "error" then
        set_status("Update-Prüfung: " .. tostring(info.message))
      end
    end

    if ctx.dev and state.ticks % 2 == 0 then
      local s = dev_signature()
      if state.dev_sig and s ~= state.dev_sig then
        util.log("Quellcode geändert – Hot-Reload")
        timer:Stop()
        close("reload")
        return
      end
      state.dev_sig = s
    end

    -- Nur für automatisierte Tests (tests/resolve/*): Der Hook bekommt Zugriff
    -- auf das Fenster und kann es mit "quit"/"reload" beenden.
    if ctx.test_hook then
      local verdict = ctx.test_hook(state.ticks, { win = win, items = items, tree = tree, state = state,
                                                   settings = settings, selections = selections })
      if verdict then close(verdict) return end
    end
  end

  ---------------------------------------------------------------- Start
  refresh(true)
  set_status("Suche nach Updates …")
  updater.start_check()
  if ctx.dev then state.dev_sig = dev_signature() end

  win:Show()
  timer:Start()
  disp:RunLoop()
  timer:Stop()
  win:Hide()
  return state.result
end

return M
