-- Stufe 5: Updater end-to-end gegen einen lokalen Fake-GitHub-Server.
-- Benötigt: FAKE_API (http://127.0.0.1:PORT), NEW_VERSION
local API = os.getenv("FAKE_API"); local NEW = os.getenv("NEW_VERSION")
if not API then T.it("Fake-Server verfügbar", function() T.ok(false, "FAKE_API fehlt") end) return end
local CUR = T.read(T.APP .. "/VERSION"):gsub("%s", "")

-- Frische Installation in Temp-Root (Pfad mit Leerzeichen + Apostroph)
local function fresh(tag)
  local base = T.tmpdir("upd")
  local root = base .. "/Conformer " .. tag .. " it's"
  T.sh("mkdir -p " .. T.q(root .. "/userdata/sub") .. " && cp -R " .. T.q(T.APP) .. " " .. T.q(root .. "/app"))
  T.write(root .. "/userdata/settings.lua", '{\n  ["skip_version"] = "0.0.1",\n}\n')
  T.write(root .. "/userdata/sub/blob.txt", string.rep("Benutzerdaten äöü\n", 500))
  local launcher = base .. "/Conformer.lua"
  T.sh("cp " .. T.q(T.REPO .. "/src/Conformer.lua") .. " " .. T.q(launcher))
  local ctx = { root = root, app = root .. "/app", launcher = launcher, reloads = 0 }
  local util = dofile(ctx.app .. "/lib/util.lua").init(ctx)
  local config = dofile(ctx.app .. "/config.lua")
  config.api_base = API
  local updater = dofile(ctx.app .. "/lib/updater.lua").init(ctx, util, config)
  return { base = base, root = root, ctx = ctx, util = util, config = config, updater = updater, launcher = launcher }
end
local function tree_hash(dir)
  return T.sh("cd " .. T.q(dir) .. " && find . -type f -print0 | sort -z | xargs -0 md5 -r | md5 -q")
end
local function check(env, scenario, timeout)
  env.config.github_repo = "test/" .. scenario
  env.updater.start_check()
  return T.wait_for(function() return env.updater.poll() end, timeout or 20)
end

local E = fresh("check")

T.suite("Update-Prüfung: Szenarien")
T.it("poll() vor start_check() liefert nil", function()
  local e = fresh("nocheck"); T.eq(e.updater.poll(), nil); T.sh("rm -rf " .. T.q(e.base))
end)
T.it("neuere Version -> available", function()
  local r = check(E, "newer"); T.eq(r.status, "available"); T.eq(r.latest, NEW); T.eq(r.current, CUR)
  T.match(r.url, "/dl/conformer%-v" .. NEW:gsub("%.", "%%.") .. "%.zip$"); T.eq(r.restart, false)
end)
T.it("Neustart-Markierung erkannt", function() local r = check(E, "restart"); T.eq(r.status, "available"); T.eq(r.restart, true) end)
T.it("gleiche Version -> none", function() T.eq(check(E, "same").status, "none") end)
T.it("ältere Version -> none (kein Downgrade)", function() T.eq(check(E, "older").status, "none") end)
T.it("Release ohne Asset -> Fehler", function() local r = check(E, "noasset"); T.eq(r.status, "error"); T.match(r.message, "kein passendes") end)
T.it("falsches Asset -> Fehler", function() local r = check(E, "wrongasset"); T.eq(r.status, "error"); T.match(r.message, "kein passendes") end)
T.it("404 -> 'Noch kein Release'", function() local r = check(E, "missing"); T.eq(r.status, "error"); T.match(r.message, "Noch kein Release") end)
T.it("403 -> Abfragelimit", function() local r = check(E, "limited"); T.eq(r.status, "error"); T.match(r.message, "Abfragelimit") end)
T.it("500 -> HTTP-Fehler", function() local r = check(E, "servererror"); T.eq(r.status, "error"); T.match(r.message, "HTTP 500") end)
T.it("kein JSON -> unverständlich", function() local r = check(E, "garbage"); T.eq(r.status, "error"); T.match(r.message, "unverständlich") end)
T.it("offline (Port zu) -> nicht erreichbar", function()
  local e = fresh("offline"); e.config.api_base = "http://127.0.0.1:1"
  local r = check(e, "newer"); T.eq(r.status, "error"); T.match(r.message, "nicht erreichbar"); T.sh("rm -rf " .. T.q(e.base))
end)
T.it("hängender Server -> Timeout greift", function()
  local e = fresh("slow"); e.config.update_timeout = 2
  local t0 = os.time(); local r = check(e, "slow", 15)
  T.ok(r, "kein Ergebnis"); T.eq(r.status, "error"); T.ok(os.time() - t0 <= 10, "dauerte " .. (os.time() - t0) .. " s")
  T.sh("rm -rf " .. T.q(e.base))
end)
T.it("start_check blockiert nicht (UI bleibt flüssig)", function()
  local t0 = os.time(); E.config.github_repo = "test/slow"; E.updater.start_check(); T.ok(os.time() - t0 <= 1)
  check(E, "same") -- aufräumen: neuer Check überschreibt
end)
T.it("Cache-Dateien liegen in cache/, nicht in userdata/", function()
  T.ok(T.read(E.root .. "/cache/latest.json")); T.eq(T.read(E.root .. "/userdata/latest.json"), nil)
end)

T.suite("Update installieren")
local I = fresh("install")
local ud_before = tree_hash(I.root .. "/userdata")
local info = check(I, "newer")
T.it("Update gefunden", function() T.eq(info and info.status, "available") end)
local ok, msg = I.updater.install(info)
T.it("install() erfolgreich", function() T.ok(ok, msg) end)
T.it("neue Version installiert", function() T.eq(T.read(I.root .. "/app/VERSION"):gsub("%s", ""), NEW) end)
T.it("current_version() meldet neue Version", function() T.eq(I.updater.current_version(), NEW) end)
T.it("userdata bit-identisch", function() T.eq(tree_hash(I.root .. "/userdata"), ud_before) end)
T.it("Vorversion in app.previous", function() T.eq(T.read(I.root .. "/app.previous/VERSION"):gsub("%s", ""), CUR) end)
T.it("Launcher aktualisiert", function() T.match(T.read(I.launcher), "Testversion " .. NEW:gsub("%.", "%%.")) end)
T.it("kein .staging übrig", function() T.eq(T.sh("test -e " .. T.q(I.root .. "/.staging") .. " && echo da"), "") end)
T.it("Update-Log geschrieben", function() T.match(T.read(I.root .. "/logs/conformer.log") or "", "Update%-Ausgabe") end)
T.it("neuer Code lädt (main.lua kompiliert)", function() T.ok(loadfile(I.root .. "/app/main.lua")) end)
T.it("danach: keine weitere Update-Meldung", function()
  local cfg = dofile(I.root .. "/app/config.lua"); cfg.api_base = API
  local up = dofile(I.root .. "/app/lib/updater.lua").init(I.ctx, I.util, cfg)
  cfg.github_repo = "test/newer"; up.start_check()
  local r = T.wait_for(function() return up.poll() end, 20); T.eq(r.status, "none")
end)

T.suite("Fehlerhafte Updates")
local B = fresh("broken")
local app_before, ud_b = tree_hash(B.root .. "/app"), tree_hash(B.root .. "/userdata")
T.it("kaputtes ZIP -> install() false", function()
  local r = check(B, "broken"); T.eq(r.status, "available")
  local ok2, m = B.updater.install(r); T.no(ok2); T.ok(#tostring(m) > 0, "keine Fehlermeldung")
end)
T.it("  app unverändert", function() T.eq(tree_hash(B.root .. "/app"), app_before) end)
T.it("  userdata unverändert", function() T.eq(tree_hash(B.root .. "/userdata"), ud_b) end)
T.it("Download-URL 404 -> false, nichts verändert", function()
  local ok2 = B.updater.install({ url = API .. "/dl/gibtsnicht.zip", latest = "9.9.9" })
  T.no(ok2); T.eq(tree_hash(B.root .. "/app"), app_before)
end)
T.it("Dev-Modus (Symlink) -> install verweigert", function()
  local d = fresh("dev")
  T.sh("mv " .. T.q(d.root .. "/app") .. " " .. T.q(d.base .. "/realapp") .. " && ln -s " .. T.q(d.base .. "/realapp") .. " " .. T.q(d.root .. "/app"))
  T.ok(d.updater.is_dev())
  local ok2, m = d.updater.install({ url = API .. "/dl/conformer-v" .. NEW .. ".zip", latest = NEW })
  T.no(ok2); T.match(m, "Dev%-Modus")
  T.eq(T.read(d.base .. "/realapp/VERSION"):gsub("%s", ""), CUR)
  T.sh("rm -rf " .. T.q(d.base))
end)

T.suite("Resolve-Neustart (simuliert)")
T.it("restart_resolve speichert, beendet und startet Watcher", function()
  local r = fresh("restart")
  local marker = r.base .. "/relaunched"
  T.write(r.ctx.app .. "/bin/relaunch_resolve.sh", "#!/bin/bash\ntouch " .. T.q(marker) .. "\n")
  local calls = {}
  local fake = { GetProjectManager = function() return {
      GetCurrentProject = function() return {} end,
      SaveProject = function() calls[#calls + 1] = "save" return true end } end,
    Quit = function() calls[#calls + 1] = "quit" end }
  r.updater.restart_resolve(fake)
  T.eq(table.concat(calls, ","), "save,quit", "Reihenfolge")
  T.ok(T.wait_for(function() return T.read(marker) end, 5), "Watcher nicht gestartet")
  T.sh("rm -rf " .. T.q(r.base))
end)
T.it("restart_resolve ohne Projekt beendet trotzdem", function()
  local r = fresh("restart2")
  T.write(r.ctx.app .. "/bin/relaunch_resolve.sh", "#!/bin/bash\n")
  local quit = false
  r.updater.restart_resolve({ GetProjectManager = function() return { GetCurrentProject = function() return nil end } end,
                              Quit = function() quit = true end })
  T.ok(quit); T.sh("rm -rf " .. T.q(r.base))
end)

for _, e in ipairs({ E, I, B }) do T.sh("rm -rf " .. T.q(e.base)) end
