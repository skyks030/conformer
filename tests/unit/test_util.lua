local tmp = T.tmpdir("util")
local ctx = { root = tmp .. "/root with space's", app = T.APP }
local util = dofile(T.APP .. "/lib/util.lua").init(ctx)

T.suite("util.init")
T.it("legt userdata/cache/logs an", function()
  for _, d in ipairs({ "userdata", "cache", "logs" }) do
    T.eq(T.sh("test -d " .. T.q(ctx.root .. "/" .. d) .. " && echo y"), "y", d)
  end
end)

T.suite("Versionsvergleich")
local cases = {
  { "0.1.0", "0.1.0", 0 }, { "v0.1.0", "0.1.0", 0 }, { "0.2.0", "0.1.9", 1 }, { "0.1.9", "0.2.0", -1 },
  { "0.1.10", "0.1.9", 1 }, { "1.0", "1.0.0", 0 }, { "1.0.0.1", "1.0.0", 1 }, { "10.0.0", "9.99.99", 1 },
  { "0.0.0", "0.0.1", -1 }, { "", "0.0.0", 0 }, { "v2", "v1.99", 1 }, { "1.2.3", "1.2.3.0", 0 },
  { "20.3.3.10", "20.3.3.9", 1 }, { "1.0.0-beta", "1.0.0", 0 },
}
for _, c in ipairs(cases) do
  T.it(string.format("compare(%q, %q) = %d", c[1], c[2], c[3]), function()
    T.eq(util.compare_versions(c[1], c[2]), c[3])
    T.eq(util.compare_versions(c[2], c[1]), -c[3], "symmetrisch")
  end)
end
T.it("compare mit nil wirft nicht", function() T.eq(util.compare_versions(nil, nil), 0) end)

T.suite("Shell-Quoting")
local nasty = { "einfach", "mit leerzeichen", "it's", "''", "\"doppelt\"", "$HOME", "`whoami`", "$(id)",
                "a;b", "a&&b", "a|b", "*", "~", "zeile1\nzeile2", "äöü ß 🎬", "\\backslash", "-n", "" }
for _, s in ipairs(nasty) do
  T.it("q() übersteht " .. string.format("%q", s), function()
    local p = io.popen("printf %s " .. util.q(s)); local out = p:read("*a"); p:close()
    T.eq(out, s)
  end)
end

T.suite("exec / run / spawn")
T.it("exec liefert stdout ohne Zeilenende", function() T.eq(util.exec("echo hallo"), "hallo") end)
T.it("exec schluckt stderr", function() T.eq(util.exec("echo fehler >&2"), "") end)
T.it("run: Erfolg", function() local ok, out = util.run("echo x"); T.ok(ok); T.eq(out, "x") end)
T.it("run: Exit-Code ≠ 0 erkannt", function() T.no((util.run("exit 7"))) end)
T.it("run: stderr wird mitgeliefert", function() local _, out = util.run("echo boom >&2; exit 1"); T.eq(out, "boom") end)
T.it("run: Marker in Ausgabe bricht nichts", function() local ok, out = util.run("echo __CONFORMER_EXIT__5"); T.ok(ok); T.eq(out, "__CONFORMER_EXIT__5") end)
T.it("spawn blockiert nicht", function()
  local t0 = os.time(); util.spawn("sleep 3"); T.ok(os.time() - t0 < 2)
end)

T.suite("Dateien")
local f = ctx.root .. "/datei mit leerzeichen.txt"
T.it("write + read", function() T.ok(util.write(f, "inhalt\nzwei")); T.eq(util.read(f), "inhalt\nzwei") end)
T.it("write ist atomar (keine .tmp-Reste)", function() util.write(f, "neu"); T.no(util.exists(f .. ".tmp")) end)
T.it("write überschreibt", function() util.write(f, "a"); util.write(f, "b"); T.eq(util.read(f), "b") end)
T.it("write binär-sicher", function() local b = string.char(0, 1, 2, 255, 10, 13); util.write(f, b); T.eq(util.read(f), b) end)
T.it("write großer Inhalt (2 MB)", function() local big = string.rep("x", 2 * 1024 * 1024); util.write(f, big); T.eq(#util.read(f), #big) end)
T.it("write in nicht existierenden Ordner schlägt sauber fehl", function() T.no((util.write(tmp .. "/gibts/nicht/x", "y"))) end)
T.it("read nicht existierend = nil", function() T.eq(util.read(tmp .. "/nope"), nil) end)
T.it("exists", function() T.ok(util.exists(f)); T.no(util.exists(f .. "x")) end)
T.it("mkdirp verschachtelt", function()
  util.mkdirp(ctx.root .. "/a/b c/d"); T.eq(T.sh("test -d " .. T.q(ctx.root .. "/a/b c/d") .. " && echo y"), "y")
end)
T.it("is_symlink", function()
  T.sh("ln -s " .. T.q(f) .. " " .. T.q(ctx.root .. "/link"))
  T.ok(util.is_symlink(ctx.root .. "/link")); T.no(util.is_symlink(f)); T.no(util.is_symlink(tmp .. "/nope"))
end)
T.it("trim", function() T.eq(util.trim("  a b \n\t"), "a b"); T.eq(util.trim(nil), "") end)

T.suite("Logging")
T.it("log schreibt Datei mit Zeitstempel", function()
  util.log("Testeintrag", 42, nil)
  local s = T.read(ctx.root .. "/logs/conformer.log") or ""
  T.match(s, "%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d  Testeintrag 42 nil")
end)

T.suite("Serialisierung")
local samples = {
  {}, { 1, 2, 3 }, { a = 1, b = "zwei", c = true, d = false },
  { nested = { deep = { deeper = { "x" } } } }, { ["key with spaces"] = 1, ["ä"] = "ö" },
  { s = "quote\" back\\ slash \n newline \0 nul" }, { [1] = "a", [3] = "c", [10] = "j" },
  { n = 1.5, neg = -3, big = 1e15, small = 1e-9 }, { ["17221ed8-a199-4908-b76b-586246727c73"] = { [3] = true } },
}
for i, v in ipairs(samples) do
  T.it("Roundtrip Beispiel " .. i, function() T.deep_eq(util.deserialize(util.serialize(v)), v) end)
end
T.it("Fuzz: 300 zufällige Tabellen überstehen Roundtrip", function()
  math.randomseed(12345)
  local function rstr()
    local t = {}
    for _ = 1, math.random(0, 12) do t[#t + 1] = string.char(math.random(0, 255)) end
    return table.concat(t)
  end
  local function rval(depth)
    local k = math.random(1, depth > 3 and 4 or 5)
    if k == 1 then return math.random(-1e6, 1e6) elseif k == 2 then return rstr()
    elseif k == 3 then return math.random() > 0.5 elseif k == 4 then return math.random(1, 1000) / 7 end
    local t = {}
    for _ = 1, math.random(0, 6) do
      local key = math.random() > 0.5 and rstr() or math.random(1, 50)
      t[key] = rval(depth + 1)
    end
    return t
  end
  for _ = 1, 300 do
    local v = { root = rval(0) }
    T.deep_eq(util.deserialize(util.serialize(v)), v)
  end
end)
T.it("Ausgabe ist deterministisch (sortierte Schlüssel)", function()
  T.eq(util.serialize({ b = 1, a = 2, c = 3 }), util.serialize({ c = 3, a = 2, b = 1 }))
end)
T.it("Funktionen/userdata werden nicht serialisiert", function()
  T.deep_eq(util.deserialize(util.serialize({ f = print, x = 1 })), { x = 1 })
end)

T.suite("Deserialisierung ist sicher")
local evil = {
  "os.exit(1)", "(function() os.execute('touch /tmp/pwned') end)()", "{ a = os.getenv('HOME') }",
  "{ a = io.open('/etc/passwd') }", "{ a = require('os') }", "{ a = loadstring('x') }",
  "setmetatable({}, {})", "{ a = _G }", "{ x = string.rep('a', 3) }",
}
for _, s in ipairs(evil) do
  T.it("blockiert: " .. s:sub(1, 45), function()
    local ok, res = pcall(util.deserialize, s)
    T.ok(ok, "darf nicht werfen")
    T.ok(res == nil or (type(res) == "table" and next(res) == nil) or (res.a == nil and res.x == nil),
         "Code wurde ausgeführt")
  end)
end
T.it("kaputte Eingaben -> nil", function()
  for _, s in ipairs({ "", "{", "}", "{ a = }", "nil", "42", "\"string\"", string.rep("{", 500) }) do
    T.eq(util.deserialize(s), nil, s:sub(1, 10))
  end
end)
T.it("Endlosschleife in Datei läuft nicht (kein Ausdruck erlaubt)", function()
  T.eq(util.deserialize("(function() while true do end end)()"), nil)
end)

T.sh("rm -rf " .. T.q(tmp))
