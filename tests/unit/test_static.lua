-- Statische Prüfungen des Lua-Codes.
local function lua_files(dir)
  local list = {}
  for f in T.sh("find " .. T.q(dir) .. " -name '*.lua' | sort"):gmatch("[^\n]+") do list[#list + 1] = f end
  return list
end
local src = lua_files(T.REPO .. "/src")
local tests = lua_files(T.REPO .. "/tests")

T.suite("Kompilierung (LuaJIT wie in Resolve)")
for _, f in ipairs(src) do
  T.it("kompiliert: " .. f:gsub("^.*/src/", "src/"), function()
    local ok, err = loadfile(f); T.ok(ok, err)
  end)
end
for _, f in ipairs(tests) do
  T.it("kompiliert: " .. f:gsub("^.*/tests/", "tests/"), function()
    local ok, err = loadfile(f); T.ok(ok, err)
  end)
end

T.suite("Modulstruktur")
T.it("alle import()-Ziele existieren", function()
  local missing = {}
  for _, f in ipairs(src) do
    for name in (T.read(f) or ""):gmatch('import%(%s*"([^"]+)"%s*%)') do
      if not T.read(T.APP .. "/" .. name .. ".lua") then missing[#missing + 1] = f:gsub("^.*/src/", "") .. " -> " .. name end
    end
  end
  T.eq(#missing, 0, table.concat(missing, ", "))
end)
T.it("kein require() im Plugin (bricht Hot-Reload)", function()
  for _, f in ipairs(src) do
    local code = (T.read(f) or ""):gsub("%-%-%[%[.-%]%]", ""):gsub("%-%-[^\n]*", "")
    T.no(code:gsub('require%("ffi"%)', ""):match("[^%w_]require%s*%("), f)
  end
end)
T.it("jedes Modul in lib/ und ui/ gibt eine Tabelle zurück", function()
  for _, f in ipairs(src) do
    if f:match("/app/lib/") or f:match("/app/ui/") or f:match("/config%.lua$") then
      local chunk = assert(loadfile(f))
      local ok, res = pcall(chunk)
      T.ok(ok and type(res) == "table", f .. " liefert keine Tabelle")
    end
  end
end)

T.suite("Keine globalen Variablen (Sandbox-Prüfung)")
local function sandboxed(file)
  local leaks = {}
  local env = setmetatable({}, {
    __index = _G,
    __newindex = function(t, k, v) leaks[#leaks + 1] = k; rawset(t, k, v) end,
  })
  local chunk = assert(loadfile(file)); setfenv(chunk, env)
  return chunk, leaks
end
for _, name in ipairs({ "config", "lib/util", "lib/storage", "lib/updater", "ui/main_window",
                         "lib/conform/timecode", "lib/conform/engine", "lib/conform/reference", "lib/conform/sampler",
                         "lib/conform/viewer", "lib/conform/job", "lib/conform/session", "lib/conform/runs" }) do
  T.it(name .. ".lua setzt keine Globals", function()
    local chunk, leaks = sandboxed(T.APP .. "/" .. name .. ".lua")
    local M = chunk()
    local tmp = T.tmpdir("glob")
    local ctx = { root = tmp, app = T.APP }
    if name == "lib/util" then M.init(ctx); M.q("x"); M.serialize({ a = { 1 } }); M.compare_versions("1", "2") end
    T.sh("rm -rf " .. T.q(tmp))
    T.eq(#leaks, 0, "Globals: " .. table.concat(leaks, ", "))
  end)
end

T.suite("Konfiguration")
local cfg = dofile(T.APP .. "/config.lua")
T.it("github_repo hat Format owner/name", function() T.match(cfg.github_repo, "^[%w%-_%.]+/[%w%-_%.]+$") end)
T.it("api_base ist https (ohne Test-Override)", function()
  if os.getenv("CONFORMER_API_BASE") then T.skip("Override aktiv") end
  T.match(cfg.api_base, "^https://")
end)
T.it("asset_pattern passt auf gebauten ZIP-Namen", function()
  local v = T.read(T.APP .. "/VERSION"):gsub("%s", "")
  T.ok(("conformer-v" .. v .. ".zip"):match("^" .. cfg.asset_pattern .. "$"))
  T.no(("conformer-v" .. v .. ".zip.sig"):match("^" .. cfg.asset_pattern .. "$"))
  T.no(("other-v" .. v .. ".zip"):match("^" .. cfg.asset_pattern .. "$"))
end)
T.it("poll_interval sinnvoll (100–5000 ms)", function() T.ok(cfg.poll_interval >= 100 and cfg.poll_interval <= 5000) end)
T.it("update_timeout sinnvoll (1–60 s)", function() T.ok(cfg.update_timeout >= 1 and cfg.update_timeout <= 60) end)
T.it("tested_resolve ist Versionsstring", function() T.match(cfg.tested_resolve, "^%d+%.%d+%.%d+") end)

T.suite("Launcher")
local launcher = T.read(T.REPO .. "/src/Conformer.lua")
T.it("Launcher ist klein (< 6 KB)", function() T.ok(#launcher < 6144, #launcher .. " Bytes") end)
T.it("Launcher lädt app/main.lua per loadfile", function() T.ok(launcher:find('APP .. "/main.lua"', 1, true)) end)
T.it("Launcher nutzt keine Plugin-Module direkt", function() T.no(launcher:find("import(", 1, true)) end)
T.it("Launcher hat Reload-Schleife", function() T.ok(launcher:find('result == "reload"', 1, true)) end)
