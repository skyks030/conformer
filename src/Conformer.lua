--[[
  Conformer – Launcher für DaVinci Resolve
  =========================================
  Diese Datei liegt im Resolve-Skriptordner und erscheint unter
  Workspace > Scripts > Conformer. Sie ist absichtlich winzig und ändert
  sich (fast) nie. Der eigentliche Plugin-Code liegt in
      ~/Library/Application Support/Conformer/app/
  und wird bei JEDEM Aufruf frisch von der Festplatte geladen. Darum braucht
  weder ein Update noch eine Code-Änderung einen Neustart von Resolve.

  Benutzerdaten liegen getrennt in .../Conformer/userdata/ und werden von
  Updates nie angefasst.
]]

local HOME = os.getenv("HOME") or ""
local ROOT = HOME .. "/Library/Application Support/Conformer"
local APP  = ROOT .. "/app"

local function launcher_path()
  local src = debug.getinfo(1, "S").source or ""
  return (src:gsub("^@", ""))
end

local function get_resolve()
  if resolve then return resolve end
  if Resolve then return Resolve() end
  if bmd and bmd.scriptapp then return bmd.scriptapp("Resolve") end
end

local function show_error(msg)
  print("[Conformer] FEHLER: " .. tostring(msg))
  local f = fu or fusion
  if os.getenv("CONFORMER_HEADLESS") then return end   -- Tests: kein Dialog
  if not (f and bmd and bmd.UIDispatcher) then return end
  local ok = pcall(function()
    local ui = f.UIManager
    local disp = bmd.UIDispatcher(ui)
    local win = disp:AddWindow({ ID = "ConformerError", WindowTitle = "Conformer – Fehler", Geometry = { 300, 300, 560, 220 } },
      ui:VGroup{
        ui:TextEdit{ ID = "Msg", ReadOnly = true, Text = tostring(msg) },
        ui:Button{ ID = "Ok", Text = "OK", Weight = 0 },
      })
    function win.On.Ok.Clicked() disp:ExitLoop() end
    function win.On.ConformerError.Close() disp:ExitLoop() end
    win:Show(); disp:RunLoop(); win:Hide()
  end)
  if not ok then print("[Conformer] (Fehlerfenster konnte nicht angezeigt werden)") end
end

local ctx = {
  root     = ROOT,
  app      = APP,
  launcher = launcher_path(),
  resolve  = get_resolve(),
  fu       = fu or fusion,
  reloads  = 0,
}
if not ctx.fu and ctx.resolve then ctx.fu = ctx.resolve:Fusion() end

-- Hauptschleife: main.lua gibt "reload" zurück, wenn neuer Code geladen
-- werden soll (Dev-Hot-Reload oder nach einem Update).
local result = "reload"
while result == "reload" do
  local chunk, err = loadfile(APP .. "/main.lua")
  if not chunk then
    show_error("Plugin-Code nicht gefunden oder fehlerhaft:\n" .. tostring(err) ..
      "\n\nErwartet unter:\n" .. APP .. "/main.lua")
    break
  end
  local ok, res = xpcall(function() return chunk(ctx) end, debug.traceback)
  if not ok then
    show_error(res)
    break
  end
  result = res
  ctx.reloads = ctx.reloads + 1
end
