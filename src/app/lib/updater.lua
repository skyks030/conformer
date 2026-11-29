-- Update-System: prüft GitHub-Releases im Hintergrund und installiert Updates.
--
-- Ablauf:
--   1. start_check()  – startet curl im Hintergrund (UI friert nicht ein)
--   2. poll()         – wird vom UI-Timer aufgerufen, liefert Ergebnis sobald da
--   3. install(info)  – lädt ZIP, ersetzt NUR den app/-Ordner (userdata bleibt)
local M = {}
local ctx, util, config, cache

function M.init(c, u, cfg)
  ctx, util, config = c, u, cfg
  cache = ctx.root .. "/cache"
  return M
end

function M.current_version()
  return util.trim(util.read(ctx.app .. "/VERSION") or "0.0.0")
end

-- Im Dev-Modus ist app/ ein Symlink auf das Git-Repo -> nie überschreiben.
function M.is_dev()
  return util.is_symlink(ctx.app)
end

local started_at

function M.start_check()
  local out, done = cache .. "/latest.json", cache .. "/latest.done"
  os.remove(out); os.remove(done)
  local url = config.api_base .. "/repos/" .. config.github_repo .. "/releases/latest"
  util.spawn(string.format(
    "http=$(curl -sSL --max-time %d -H 'Accept: application/vnd.github+json' -H 'User-Agent: Conformer-Updater' -w '%%{http_code}' -o %s %s); echo \"$? $http\" > %s",
    config.update_timeout, util.q(out), util.q(url), util.q(done)))
  started_at = os.time()
end

-- nil = läuft noch; sonst Tabelle { status = "none"|"available"|"error", ... }
function M.poll()
  if not started_at then return nil end
  local done = util.read(cache .. "/latest.done")
  if not done then
    if os.time() - started_at > config.update_timeout + 5 then
      started_at = nil
      return { status = "error", message = "Zeitüberschreitung" }
    end
    return nil
  end
  started_at = nil
  local code, http = util.trim(done):match("^(%d+)%s*(%d*)")
  code, http = tonumber(code) or 1, tonumber(http) or 0
  local json = util.read(cache .. "/latest.json") or ""
  if code ~= 0 then
    return { status = "error", message = "GitHub nicht erreichbar (offline? curl " .. code .. ")" }
  elseif http == 404 then
    return { status = "error", message = "Noch kein Release auf GitHub (" .. config.github_repo .. ")" }
  elseif http == 403 or http == 429 then
    return { status = "error", message = "GitHub-Abfragelimit erreicht – später erneut" }
  elseif http ~= 200 then
    return { status = "error", message = "GitHub antwortete mit HTTP " .. http }
  end
  local tag = json:match('"tag_name"%s*:%s*"([^"]+)"')
  if not tag then return { status = "error", message = "Antwort von GitHub unverständlich" } end

  local asset
  for u in json:gmatch('"browser_download_url"%s*:%s*"([^"]+)"') do
    local file = u:match("([^/]+)$") or ""
    if file:match("^" .. config.asset_pattern .. "$") then asset = u break end
  end

  local info = {
    latest  = tag:gsub("^v", ""),
    current = M.current_version(),
    url     = asset,
    page    = json:match('"html_url"%s*:%s*"([^"]+/releases/tag/[^"]+)"'),
    restart = json:find("%[requires%-restart%]") ~= nil,
  }
  if util.compare_versions(info.latest, info.current) > 0 then
    info.status = asset and "available" or "error"
    if not asset then info.message = "Release " .. tag .. " hat kein passendes ZIP-Asset" end
  else
    info.status = "none"
  end
  return info
end

-- Installiert das Update. Liefert ok, meldung.
function M.install(info)
  if M.is_dev() then return false, "Dev-Modus: app/ ist ein Symlink aufs Repo – bitte 'git pull' nutzen." end
  -- Updater-Skript nach cache/ kopieren, damit es nicht aus dem Ordner läuft,
  -- den es gerade ersetzt.
  local src = ctx.app .. "/bin/update.sh"
  local dst = cache .. "/update.sh"
  local ok, out = util.run("cp " .. util.q(src) .. " " .. util.q(dst) .. " && chmod +x " .. util.q(dst))
  if not ok then return false, "Konnte Updater nicht vorbereiten: " .. out end
  ok, out = util.run(string.format("/bin/bash %s %s %s %s",
    util.q(dst), util.q(info.url), util.q(ctx.root), util.q(ctx.launcher or "")))
  util.log("Update-Ausgabe:", out)
  if not ok then return false, out end
  return true, out
end

-- Startet Resolve neu: ein losgelöster Watcher wartet, bis Resolve beendet
-- ist, und öffnet es dann wieder. Danach speichern wir und beenden Resolve.
function M.restart_resolve(resolve)
  local src = ctx.app .. "/bin/relaunch_resolve.sh"
  local dst = cache .. "/relaunch_resolve.sh"
  util.run("cp " .. util.q(src) .. " " .. util.q(dst))
  util.spawn("/usr/bin/nohup /bin/bash " .. util.q(dst))
  local pm = resolve and resolve:GetProjectManager()
  if pm and pm:GetCurrentProject() then pm:SaveProject() end
  if resolve then resolve:Quit() end
end

return M
