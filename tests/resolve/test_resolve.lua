-- Stufe 6: Tests im echten DaVinci Resolve (API + echtes Plugin-Fenster).
-- Arbeitet in einem TEMPORÄREN Projekt; das offene Projekt wird vorher
-- gespeichert und danach wiederhergestellt.
local resolve = Resolve and Resolve() or bmd.scriptapp("Resolve")
T.suite("Verbindung")
T.it("Resolve erreichbar (externes Scripting aktiv)", function() T.ok(resolve, "Resolve() = nil") end)
if not resolve then return end

local cfg = dofile(T.APP .. "/config.lua")
local function hrtime() return tonumber(T.sh("perl -MTime::HiRes=time -e 'printf \"%.4f\", time'")) end

T.suite("Umgebung & Kompatibilität")
T.it("Produkt ist DaVinci Resolve Studio", function() T.match(resolve:GetProductName(), "Studio") end)
T.it("Version >= getestete Version " .. cfg.tested_resolve, function()
  local util = dofile(T.APP .. "/lib/util.lua")
  local v = resolve:GetVersionString()
  T.ok(util.compare_versions(v, cfg.tested_resolve) >= 0, v)
  if util.compare_versions(v, cfg.tested_resolve) > 0 then print("          Hinweis: neuer als getestet (" .. v .. ")") end
end)
T.it("Fusion-Objekt", function() T.ok(resolve:Fusion()) end)
T.it("UIManager verfügbar", function() T.ok(resolve:Fusion().UIManager) end)
T.it("bmd.UIDispatcher verfügbar", function() T.ok(bmd and bmd.UIDispatcher) end)
T.it("ui:Timer erzeugbar", function() T.ok(resolve:Fusion().UIManager:Timer{ ID = "ConformerProbe", Interval = 1000 }) end)

-- Temporäres Projekt -------------------------------------------------------
local pm = resolve:GetProjectManager()
local orig = pm:GetCurrentProject()
local orig_name = orig and orig:GetName()
local TEST_PROJECT = "Conformer-Test-" .. os.time()
local project, tlA

T.suite("Testprojekt anlegen")
T.it("aktuelles Projekt gespeichert", function() if orig then T.ok(pm:SaveProject()) end end)
T.it("temporäres Projekt erstellt", function()
  project = pm:CreateProject(TEST_PROJECT); T.ok(project, "CreateProject fehlgeschlagen")
end)
if not project then return end
T.it("Timeline A erstellt", function()
  tlA = project:GetMediaPool():CreateEmptyTimeline("Conformer Test A"); T.ok(tlA)
  T.ok(project:SetCurrentTimeline(tlA))
end)

local ok_all, err_all = xpcall(function()
  local tracks = dofile(T.APP .. "/lib/tracks.lua")

  T.suite("Resolve-API, die das Plugin nutzt")
  for _, fn in ipairs({ "GetTrackCount", "GetTrackName", "SetTrackName", "GetIsTrackEnabled", "SetTrackEnable",
                        "GetIsTrackLocked", "SetTrackLock", "AddTrack", "DeleteTrack", "GetUniqueId", "GetName" }) do
    T.it("Timeline:" .. fn .. " existiert", function() T.ok(tlA[fn], fn .. " fehlt") end)
  end
  T.it("neue Timeline hat 1 Videospur", function() T.eq(tlA:GetTrackCount("video"), 1) end)
  T.it("Snapshot liest Testprojekt", function()
    local s = tracks.snapshot(resolve); T.eq(s.project, TEST_PROJECT); T.eq(s.timeline, "Conformer Test A"); T.eq(#s.tracks, 1)
  end)
  T.it("Spur hinzufügen + umbenennen", function()
    T.ok(tlA:AddTrack("video")); T.ok(tlA:SetTrackName("video", 2, "Alpha"))
    T.eq(tracks.snapshot(resolve).tracks[2].name, "Alpha")
  end)
  T.it("Unicode-Spurname überlebt Roundtrip", function()
    T.ok(tlA:SetTrackName("video", 2, "Ümlaut ß 🎬 日本")); T.eq(tlA:GetTrackName("video", 2), "Ümlaut ß 🎬 日本")
  end)
  T.it("sehr langer Spurname", function()
    local long = string.rep("x", 200); tlA:SetTrackName("video", 2, long); T.eq(#tracks.snapshot(resolve).tracks[2].name > 0, true)
  end)
  T.it("Aktivieren/Deaktivieren wird erkannt", function()
    local _, s1 = tracks.snapshot(resolve); tlA:SetTrackEnable("video", 2, false)
    local s, s2 = tracks.snapshot(resolve); T.eq(s.tracks[2].enabled, false); T.ok(s1 ~= s2)
    tlA:SetTrackEnable("video", 2, true)
  end)
  T.it("Sperren wird erkannt", function()
    tlA:SetTrackLock("video", 2, true); T.eq(tracks.snapshot(resolve).tracks[2].locked, true); tlA:SetTrackLock("video", 2, false)
  end)
  T.it("Spur löschen", function() T.ok(tlA:DeleteTrack("video", 2)); T.eq(#tracks.snapshot(resolve).tracks, 1) end)
  T.it("Performance: Snapshot mit 20 Spuren < 150 ms", function()
    for _ = 1, 19 do tlA:AddTrack("video") end
    local t0 = hrtime(); for _ = 1, 10 do tracks.snapshot(resolve) end
    local ms = (hrtime() - t0) * 100
    print(string.format("          Ø %.1f ms pro Snapshot", ms))
    T.ok(ms < 150, string.format("%.1f ms", ms))
    for i = 20, 2, -1 do tlA:DeleteTrack("video", i) end
    T.eq(tlA:GetTrackCount("video"), 1)
  end)

  -- Echtes Plugin-Fenster ----------------------------------------------------
  -- Szenario-Runner: Schritte {name, act(h), check(h) -> true/fehlertext}
  local function run_window(opts)
    local results, idx, waited, acted = {}, 1, 0, false
    local steps = opts.steps
    local ctx = {
      root = opts.root, app = opts.app or T.APP, resolve = resolve, fu = resolve:Fusion(),
      reloads = opts.reloads or 1, config_overrides = opts.overrides,
    }
    ctx.test_hook = function(tick, h)
      local st = steps[idx]
      if not st then return "quit" end
      if not acted then
        if st.act then
          local ok, e = pcall(st.act, h)
          if not ok then results[#results + 1] = { st.name, "act: " .. tostring(e) }; idx = idx + 1; return end
        end
        acted, waited = true, 0
        return
      end
      waited = waited + 1
      local ok, res = pcall(st.check, h)
      if ok and res == true then
        results[#results + 1] = { st.name, true }; idx = idx + 1; acted = false
      elseif waited >= (st.ticks or 8) then
        results[#results + 1] = { st.name, ok and tostring(res) or ("Fehler: " .. tostring(res)) }
        idx = idx + 1; acted = false
      end
      if not steps[idx] and opts.final ~= "external" then return opts.final or "quit" end
    end
    local chunk = assert(loadfile(ctx.app .. "/main.lua"))
    local ok, ret = xpcall(function() return chunk(ctx) end, debug.traceback)
    for i = 1, #steps do
      local r = results[i]
      T.it((opts.prefix or "") .. steps[i].name, function()
        T.ok(ok, "Fenster abgestürzt: " .. tostring(ret))
        if not r and steps[i].closes and i == #steps then return end   -- Schritt schließt das Fenster selbst
        T.ok(r, "nicht erreicht")
        T.ok(r[2] == true, tostring(r[2]))
      end)
    end
    return ok and ret, ctx
  end
  local function rows(h)
    local t = {}
    for i = 0, h.tree:TopLevelItemCount() - 1 do
      local it = h.tree:TopLevelItem(i)
      t[#t + 1] = { check = it.CheckState[0], id = it.Text[1], name = it.Text[2], status = it.Text[3], item = it }
    end
    return t
  end
  local function expect(cond, msg) if cond then return true end return msg end
  local function newroot(tag)
    local r = T.tmpdir("ui_" .. tag) .. "/Conformer it's"
    T.sh("mkdir -p " .. T.q(r)); return r
  end

  T.suite("Plugin-Fenster: Spurenliste live")
  local root = newroot("main")
  local tlid = tlA:GetUniqueId()
  local tlB
  local result = run_window({ root = root, overrides = { api_base = os.getenv("FAKE_API") or "http://127.0.0.1:1", github_repo = "test/same" }, steps = {
    { name = "zeigt Projekt + Timeline", check = function(h)
        local c = h.items.Context.Text
        return expect(c:find(TEST_PROJECT, 1, true) and c:find("Conformer Test A", 1, true), c) end },
    { name = "1 Zeile 'V1 / Video 1'", check = function(h)
        local r = rows(h); return expect(#r == 1 and r[1].id == "V1" and r[1].name == "Video 1", #r .. " Zeilen") end },
    { name = "Fenstertitel enthält Version", check = function(h)
        return expect(h.win.WindowTitle:find("v" .. T.read(T.APP .. "/VERSION"):gsub("%s", ""), 1, true), h.win.WindowTitle) end },
    { name = "LIVE: neue Spur erscheint mit Namen", act = function() tlA:AddTrack("video"); tlA:SetTrackName("video", 2, "Alpha") end,
      check = function(h) local r = rows(h); return expect(#r == 2 and r[1].id == "V2" and r[1].name == "Alpha", #r .. " Zeilen") end },
    { name = "oberste Spur steht oben (wie in Resolve)", check = function(h) return expect(rows(h)[2].id == "V1", rows(h)[1].id) end },
    { name = "LIVE: Umbenennen (Unicode)", act = function() tlA:SetTrackName("video", 1, "Beta äöü 🎬") end,
      check = function(h) return expect(rows(h)[2].name == "Beta äöü 🎬", rows(h)[2].name) end },
    { name = "LIVE: Deaktivieren sichtbar", act = function() tlA:SetTrackEnable("video", 1, false) end,
      check = function(h) return expect(rows(h)[2].status:find("deaktiviert"), rows(h)[2].status) end },
    { name = "LIVE: Sperren sichtbar", act = function() tlA:SetTrackLock("video", 2, true) end,
      check = function(h) return expect(rows(h)[1].status:find("gesperrt"), rows(h)[1].status) end },
    { name = "Checkbox an -> gespeichert + Zähler", act = function(h) rows(h)[1].item.CheckState[0] = "Checked" end,
      check = function(h)
        local f = T.read(root .. "/userdata/selections.lua") or ""
        return expect(h.items.SelCount.Text == "1 von 2 ausgewählt" and f:find(tlid, 1, true), h.items.SelCount.Text) end },
    { name = "Auswahl übersteht Neuaufbau der Liste", act = function() tlA:SetTrackName("video", 2, "Alpha2") end,
      check = function(h) local r = rows(h); return expect(r[1].name == "Alpha2" and r[1].check == "Checked", r[1].check) end },
    { name = "Checkbox aus", act = function(h) rows(h)[1].item.CheckState[0] = "Unchecked" end,
      check = function(h) return expect(h.items.SelCount.Text == "0 von 2 ausgewählt", h.items.SelCount.Text) end },
    { name = "'Alle wählen'", act = function(h) h.items.SelectAll:Click() end,
      check = function(h) local r = rows(h); return expect(h.items.SelCount.Text == "2 von 2 ausgewählt" and r[1].check == "Checked" and r[2].check == "Checked", h.items.SelCount.Text) end },
    { name = "'Keine'", act = function(h) h.items.SelectNone:Click() end,
      check = function(h) return expect(h.items.SelCount.Text == "0 von 2 ausgewählt" and rows(h)[1].check == "Unchecked", h.items.SelCount.Text) end },
    { name = "LIVE: 8 Spuren auf einmal", act = function() for _ = 1, 8 do tlA:AddTrack("video") end end,
      check = function(h) return expect(#rows(h) == 10, #rows(h)) end },
    { name = "LIVE: Spuren löschen", act = function() for i = 10, 3, -1 do tlA:DeleteTrack("video", i) end end,
      check = function(h) return expect(#rows(h) == 2, #rows(h)) end },
    { name = "Auswahl V2 für Timeline A", act = function(h) rows(h)[1].item.CheckState[0] = "Checked" end,
      check = function(h) return expect(h.items.SelCount.Text == "1 von 2 ausgewählt", h.items.SelCount.Text) end },
    { name = "LIVE: Timeline-Wechsel auf B", act = function()
        tlB = project:GetMediaPool():CreateEmptyTimeline("Conformer Test B"); project:SetCurrentTimeline(tlB) end,
      check = function(h) return expect(h.items.Context.Text:find("Conformer Test B", 1, true) and #rows(h) == 1
        and h.items.SelCount.Text == "0 von 1 ausgewählt", h.items.Context.Text) end },
    { name = "Auswahl ist pro Timeline getrennt", act = function(h) rows(h)[1].item.CheckState[0] = "Checked" end,
      check = function(h) return expect(h.items.SelCount.Text == "1 von 1 ausgewählt", h.items.SelCount.Text) end },
    { name = "zurück zu A: Auswahl von A wiederhergestellt", act = function() project:SetCurrentTimeline(tlA) end,
      check = function(h) local r = rows(h); return expect(#r == 2 and r[1].check == "Checked" and r[2].check == "Unchecked", h.items.SelCount.Text) end },
    { name = "Update-Status: 'aktuell'", ticks = 30, check = function(h)
        return expect(h.items.Status.Text:find("aktuell") and h.items.UpdateBox.Hidden, h.items.Status.Text) end },
    { name = "zweiter Menüaufruf öffnet kein zweites Fenster", check = function()
        local ctx2 = { root = root, app = T.APP, resolve = resolve, fu = resolve:Fusion(), reloads = 0 }
        local r = assert(loadfile(T.APP .. "/main.lua"))(ctx2)
        return expect(r == "quit", tostring(r)) end },
  }})
  T.it("Fenster endet mit 'quit'", function() T.eq(result, "quit") end)
  T.it("Fensterposition gespeichert", function()
    local s = dofile(T.APP .. "/lib/util.lua").deserialize(T.read(root .. "/userdata/settings.lua"))
    T.ok(s and s.geometry and #s.geometry == 4, "keine geometry")
  end)
  T.it("Log-Datei geschrieben", function() T.match(T.read(root .. "/logs/conformer.log") or "", "Start v") end)

  T.suite("Plugin-Fenster: Update-Dialog")
  local function installed_root(tag)
    local r = newroot(tag); T.sh("cp -R " .. T.q(T.APP) .. " " .. T.q(r .. "/app"))
    T.sh("mkdir -p " .. T.q(r .. "/userdata") .. "; echo 'meine Daten' > " .. T.q(r .. "/userdata/notes.txt"))
    return r
  end
  local FAKE = os.getenv("FAKE_API")
  if not FAKE then
    T.it("Fake-GitHub verfügbar", function() T.ok(false, "FAKE_API fehlt") end)
  else
    local NEW = os.getenv("NEW_VERSION")
    local r1 = installed_root("upd")
    local res1 = run_window({ root = r1, app = r1 .. "/app", final = "external", prefix = "Update: ",
      overrides = { api_base = FAKE, github_repo = "test/newer" }, steps = {
      { name = "Banner erscheint mit neuer Version", ticks = 30, check = function(h)
          return expect(not h.items.UpdateBox.Hidden and h.items.UpdateText.Text:find(NEW, 1, true), h.items.Status.Text) end },
      { name = "Kein Neustart-Hinweis bei normalem Update", check = function(h)
          return expect(not h.items.UpdateText.Text:find("Neustart"), h.items.UpdateText.Text) end },
      { name = "Klick 'Ja, jetzt updaten'", act = function(h) h.items.UpdateNow:Click() end,
        closes = true, check = function() return "Fenster hätte sich schließen müssen" end, ticks = 2 },
    }})
    T.it("Update: Fenster lädt neu ('reload')", function() T.eq(res1, "reload") end)
    T.it("Update: neue Version installiert", function() T.eq(T.read(r1 .. "/app/VERSION"):gsub("%s", ""), NEW) end)
    T.it("Update: Benutzerdaten erhalten", function() T.eq(T.read(r1 .. "/userdata/notes.txt"), "meine Daten\n") end)

    local r2 = installed_root("skip")
    run_window({ root = r2, app = r2 .. "/app", prefix = "Überspringen: ",
      overrides = { api_base = FAKE, github_repo = "test/newer" }, steps = {
      { name = "Banner erscheint", ticks = 30, check = function(h) return expect(not h.items.UpdateBox.Hidden, h.items.Status.Text) end },
      { name = "Klick 'Diese Version überspringen' blendet aus", act = function(h) h.items.UpdateSkip:Click() end,
        check = function(h) return expect(h.items.UpdateBox.Hidden, "Banner noch sichtbar") end },
    }})
    T.it("Überspringen: skip_version gespeichert", function() T.match(T.read(r2 .. "/userdata/settings.lua") or "", NEW:gsub("%.", "%%.")) end)
    local seen = false
    run_window({ root = r2, app = r2 .. "/app", prefix = "Überspringen: ",
      overrides = { api_base = FAKE, github_repo = "test/newer" }, steps = {
      { name = "beim nächsten Start kein Banner", ticks = 12, check = function(h)
          if not h.items.UpdateBox.Hidden then seen = true end
          return seen and "Banner erschien trotz Überspringen" or (h.state.ticks >= 10 or nil) end },
    }})
    T.it("Überspringen: Version weiterhin alt", function() T.eq(T.read(r2 .. "/app/VERSION"):gsub("%s", ""), T.read(T.APP .. "/VERSION"):gsub("%s", "")) end)

    local r3 = installed_root("later")
    run_window({ root = r3, app = r3 .. "/app", prefix = "Später: ",
      overrides = { api_base = FAKE, github_repo = "test/restart" }, steps = {
      { name = "Neustart-Hinweis bei [requires-restart]", ticks = 30, check = function(h)
          return expect(not h.items.UpdateBox.Hidden and h.items.UpdateText.Text:find("Neustart"), h.items.UpdateText.Text) end },
      { name = "Klick 'Später' blendet aus", act = function(h) h.items.UpdateLater:Click() end,
        check = function(h) return expect(h.items.UpdateBox.Hidden, "noch sichtbar") end },
    }})
    T.it("Später: nichts installiert", function() T.eq(T.read(r3 .. "/app/VERSION"):gsub("%s", ""), T.read(T.APP .. "/VERSION"):gsub("%s", "")) end)

    local r4 = installed_root("err")
    run_window({ root = r4, app = r4 .. "/app", prefix = "Fehler: ",
      overrides = { api_base = FAKE, github_repo = "test/missing" }, steps = {
      { name = "404 zeigt verständlichen Status, kein Banner", ticks = 30, check = function(h)
          return expect(h.items.Status.Text:find("Noch kein Release") and h.items.UpdateBox.Hidden, h.items.Status.Text) end },
    }})
  end

  T.suite("Plugin-Fenster: Dev-Hot-Reload")
  local base = T.tmpdir("dev")
  local r5 = base .. "/root"
  T.sh("mkdir -p " .. T.q(r5) .. " && cp -R " .. T.q(T.APP) .. " " .. T.q(base .. "/src_app") .. " && ln -s " .. T.q(base .. "/src_app") .. " " .. T.q(r5 .. "/app"))
  local res5 = run_window({ root = r5, app = r5 .. "/app", final = "external", prefix = "Dev: ",
    overrides = { api_base = FAKE or "http://127.0.0.1:1", github_repo = "test/newer" }, steps = {
    { name = "Titel zeigt [DEV]", check = function(h) return expect(h.win.WindowTitle:find("DEV"), h.win.WindowTitle) end },
    { name = "Update-Knopf im Dev-Modus deaktiviert", ticks = 30, check = function(h)
        if not FAKE then return true end
        return expect(not h.items.UpdateBox.Hidden and h.items.UpdateNow.Enabled == false, "Enabled=" .. tostring(h.items.UpdateNow.Enabled)) end },
    { name = "Code-Änderung löst Reload aus", act = function()
        T.sh("sleep 1.1; echo '-- geändert' >> " .. T.q(base .. "/src_app/config.lua")) end,
      closes = true, check = function() return "kein Reload" end, ticks = 8 },
  }})
  T.it("Dev: Ergebnis 'reload'", function() T.eq(res5, "reload") end)
  T.sh("rm -rf " .. T.q(base))
end, debug.traceback)

T.suite("Aufräumen")
T.it("Testablauf ohne Abbruch", function() T.ok(ok_all, err_all) end)
T.it("Originalprojekt wiederhergestellt", function()
  if orig_name then T.ok(pm:LoadProject(orig_name), "LoadProject(" .. orig_name .. ")") end
end)
T.it("Testprojekt gelöscht", function() T.ok(pm:DeleteProject(TEST_PROJECT)) end)
T.it("Testprojekt existiert nicht mehr", function()
  for _, n in ipairs(pm:GetProjectListInCurrentFolder() or {}) do T.ok(n ~= TEST_PROJECT, "noch da") end
end)
