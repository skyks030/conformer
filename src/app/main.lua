-- Einstiegspunkt des Plugin-Codes. Wird vom Launcher bei jedem Aufruf (und
-- bei jedem Hot-Reload) frisch geladen. Rückgabe: "reload" oder "quit".
local ctx = ...

-- Eigenes import() statt require(): lädt immer frisch von der Platte,
-- damit Hot-Reload ohne Cache-Probleme funktioniert.
local loaded = {}
local function import(name)
  if loaded[name] == nil then
    loaded[name] = dofile(ctx.app .. "/" .. name .. ".lua")
  end
  return loaded[name]
end
ctx.import = import

local config  = import("config")
for k, v in pairs(ctx.config_overrides or {}) do config[k] = v end   -- nur Tests
local util    = import("lib/util").init(ctx)
local storage = import("lib/storage").init(ctx, util)
local updater = import("lib/updater").init(ctx, util, config)

ctx.config, ctx.util, ctx.storage, ctx.updater = config, util, storage, updater
ctx.version = updater.current_version()
ctx.dev = updater.is_dev()

if not ctx.resolve then
  error("Kein Zugriff auf DaVinci Resolve (resolve-Objekt fehlt).")
end
if not (ctx.fu and ctx.fu.UIManager) then
  error("UIManager nicht verfügbar. Seit Resolve 19.1 benötigen Skript-Fenster DaVinci Resolve Studio.")
end

util.log(string.format("Start v%s%s auf %s %s (reload #%d)", ctx.version, ctx.dev and " [dev]" or "",
  ctx.resolve:GetProductName(), ctx.resolve:GetVersionString(), ctx.reloads))

return import("ui/main_window").run(ctx)
