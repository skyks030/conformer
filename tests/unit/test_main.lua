-- main.lua: Fehlerpfade ohne echtes Resolve.
local tmp = T.tmpdir("main")
local function run_main(ctx)
  local chunk = assert(loadfile(T.APP .. "/main.lua"))
  return pcall(chunk, ctx)
end
T.suite("main.lua Fehlerpfade")
T.it("ohne resolve-Objekt klare Fehlermeldung", function()
  local ok, err = run_main({ root = tmp, app = T.APP, reloads = 0 })
  T.no(ok); T.match(tostring(err), "Kein Zugriff auf DaVinci Resolve")
end)
T.it("ohne UIManager Hinweis auf Studio", function()
  local fake = { GetProductName = function() return "DaVinci Resolve" end, GetVersionString = function() return "20" end }
  local ok, err = run_main({ root = tmp, app = T.APP, reloads = 0, resolve = fake, fu = {} })
  T.no(ok); T.match(tostring(err), "Studio")
end)
T.it("legt Ordnerstruktur an", function()
  for _, d in ipairs({ "userdata", "cache", "logs" }) do
    T.eq(T.sh("test -d " .. T.q(tmp .. "/" .. d) .. " && echo y"), "y", d)
  end
end)
T.sh("rm -rf " .. T.q(tmp))
