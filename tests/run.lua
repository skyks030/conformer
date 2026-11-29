-- Lua-Testrunner. Aufruf über scripts/test.sh:
--   TEST_FILES="tests/unit/a.lua tests/unit/b.lua" REPO=... fuscript -l lua tests/run.lua
local REPO = assert(os.getenv("REPO"), "REPO nicht gesetzt")
T = dofile(REPO .. "/tests/lib/t.lua")
T.REPO = REPO
T.APP = REPO .. "/src/app"
for file in (os.getenv("TEST_FILES") or ""):gmatch("%S+") do
  print("\n# " .. file)
  local chunk, err = loadfile(REPO .. "/" .. file)
  if not chunk then
    T.failed = T.failed + 1
    T.failures[#T.failures + 1] = file .. " (lädt nicht: " .. tostring(err) .. ")"
    print("  FAIL  Datei lädt nicht: " .. tostring(err))
  else
    setfenv(chunk, getfenv(1))   -- fuscript: eigene Umgebung pro Skript
    local ok, e = xpcall(chunk, debug.traceback)
    if not ok then
      T.failed = T.failed + 1
      T.failures[#T.failures + 1] = file .. " (Abbruch)"
      print("  FAIL  Abbruch: " .. tostring(e))
    end
  end
end
T.report()
