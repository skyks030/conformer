-- Hilfen, um das echte Plugin-Fenster in Resolve schrittweise fernzusteuern.
-- Ein Szenario ist eine Liste von Schritten { name, act(h), check(h) -> true | Fehlertext, ticks, closes }.
-- act() wird einmal ausgeführt, check() danach bei jedem Timer-Tick, bis true oder ticks erreicht.
local W = {}

function W.expect(cond, msg) if cond then return true end return tostring(msg) end

function W.run(T, resolve, opts)
  -- Zeitlimit je Schritt: ticks × 0,5 s (unabhängig vom Timer-Takt des Fensters)
  local results, idx, deadline, acted = {}, 1, 0, false
  local steps = opts.steps
  local ctx = {
    root = opts.root, app = opts.app or T.APP, resolve = resolve, fu = resolve:Fusion(),
    reloads = opts.reloads or 1, config_overrides = opts.overrides,
  }
  ctx.test_hook = function(tick, h)
    if opts.each_tick then opts.each_tick(tick, h) end
    local st = steps[idx]
    if not st then return "quit" end
    if not acted then
      if st.act then
        local ok, e = pcall(st.act, h)
        if not ok then results[idx] = { st.name, "act: " .. tostring(e) }; idx = idx + 1; return end
      end
      acted, deadline = true, os.time() + math.ceil((st.ticks or 8) * 0.5)
      return
    end
    local ok, res = pcall(st.check, h)
    if ok and res == true then
      results[idx] = { st.name, true }; idx = idx + 1; acted = false
    elseif os.time() >= deadline then
      results[idx] = { st.name, ok and tostring(res) or ("Fehler: " .. tostring(res)) }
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
      if not r and steps[i].closes and i == #steps then return end
      T.ok(r, "nicht erreicht")
      T.ok(r[2] == true, tostring(r[2]))
    end)
  end
  return ok and ret, ctx
end

-- Testprojekt anlegen. Es bleibt danach GEÖFFNET, damit man selbst damit
-- weiterarbeiten kann; ein älteres Testprojekt gleichen Namens wird ersetzt.
function W.test_project(resolve, name)
  local pm = resolve:GetProjectManager()
  local cur = pm:GetCurrentProject()
  if cur then pm:SaveProject() end
  if cur and cur:GetName() == name then
    pm:CreateProject("Conformer-Zwischenablage-" .. os.time())   -- zum Freigeben wechseln
    pm:DeleteProject(name)
    local tmp = pm:GetCurrentProject():GetName()
    local p = pm:CreateProject(name)
    pm:DeleteProject(tmp)
    return p
  end
  pm:DeleteProject(name)
  return pm:CreateProject(name)
end

return W
