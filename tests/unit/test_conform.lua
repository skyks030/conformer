-- Reine Conform-Logik (ohne Resolve/ffmpeg) – schnell.
local TC = dofile(T.APP .. "/lib/conform/timecode.lua")
local E = dofile(T.APP .. "/lib/conform/engine.lua")
local S = dofile(T.APP .. "/lib/conform/sampler.lua")

T.suite("Timecode")
T.it("01:00:00:00 @24 = 86400", function() T.eq(TC.to_frames("01:00:00:00", 24), 86400) end)
T.it("Roundtrip 24/25 fps", function()
  for _, fps in ipairs({ 24, 25, 23.976 }) do
    for _, n in ipairs({ 0, 1, 86399, 86400, 172799, 999999 }) do T.eq(TC.to_frames(TC.from_frames(n, fps), fps), n) end
  end
end)
T.it("Drop-Frame 29.97 Roundtrip + Format", function()
  T.eq(TC.from_frames(1800, 29.97, true), "00:01:00;02")
  for n = 0, 20000, 37 do T.eq(TC.to_frames(TC.from_frames(n, 29.97, true), 29.97, true), n) end
end)
T.it("ungültiger TC -> nil", function() T.eq(TC.to_frames("kaputt", 24), nil) end)

T.suite("Bereiche & Schwellen (Übereinstimmung in %)")
local function f(n, sim) return { frame = n, sim = sim } end
T.it("Frames unter der Schwelle werden zu Bereichen", function()
  local r = E.ranges({ f(10, 80), f(11, 70), f(12, 99), f(13, 85) }, 95)
  T.eq(#r, 2); T.eq(r[1].first, 10); T.eq(r[1].last, 11); T.eq(r[1].min_sim, 70)
end)
T.it("Frames über der Schwelle sind unauffällig", function() T.eq(#E.ranges({ f(1, 99.5), f(2, 96) }, 95), 0) end)
T.it("Engine-Ergebnisse: nur vollständige Zeilen, Fehler, Zeiten", function()
  local rows, pos = E.parse_results("86400 97.512 6.1 16.0 12.2 4.4\n86401 ERR kaputt\n86402 9", 0)
  T.eq(#rows, 2); T.eq(rows[1].sim, 97.512); T.eq(rows[1].t_ref, 16); T.eq(rows[2].error, "kaputt")
  local more = E.parse_results("86400 97.512 6.1 16.0 12.2 4.4\n86401 ERR kaputt\n86402 99.0 1 2 3 4\n", pos)
  T.eq(#more, 1); T.eq(more[1].frame, 86402)
end)
T.it("Analysegröße behält Seitenverhältnis", function()
  local w, h = E.analysis_size(4096, 1716); T.eq(w, 960); T.eq(h, 402)
end)

T.suite("Prüfplan (Shots / jeder Frame)")
local segs = S.segments({ 100, 124, 124, 240, 0, 999 }, 0, 239)
T.it("Abschnitte aus Schnittpunkten", function()
  T.eq(#segs, 3); T.eq(segs[2].first, 100); T.eq(segs[2].last, 123); T.eq(segs[3].last, 239)
end)
T.it("Shots: Anfang, Mitte, Ende je Shot", function()
  local p = S.plan("shots", segs)
  T.eq(table.concat(p.frames, ","), "0,49,99,100,111,123,124,181,239"); T.eq(p.owner[111], 2)
end)
T.it("Jeder Frame", function() T.eq(#S.plan("all", segs).frames, 240) end)
T.it("sehr kurze Shots werden komplett geprüft", function()
  local p = S.plan("shots", S.segments({ 10, 12 }, 0, 20)); T.ok(p.owner[10] and p.owner[11])
end)

T.suite("Läufe pro Timeline")
local Runs = dofile(T.APP .. "/lib/conform/runs.lua")
local rtmp = T.tmpdir("runs")
local util = dofile(T.APP .. "/lib/util.lua").init({ root = rtmp, app = T.APP })
local segs2 = { { first = 0, last = 99 }, { first = 100, last = 123 }, { first = 124, last = 239 } }
T.it("speichern, auflisten (neueste zuerst), laden", function()
  local a = Runs.save(util, rtmp, "tl-1", { mode = "shots", segments = segs2, sims = { [0] = 99, [49] = 98.5, [100] = 60.25, [111] = 61, [124] = 99.1 } }, { threshold = 90 })
  T.sh("sleep 1")
  local b = Runs.save(util, rtmp, "tl-1", { mode = "all", segments = { { first = 0, last = 3 } }, sims = { [0] = 99, [1] = 50, [2] = 40, [3] = 99 } }, { threshold = 80 })
  local list = Runs.list(util, rtmp, "tl-1")
  T.eq(#list, 2); T.eq(list[1].id, b.id); T.eq(list[2].threshold, 90)
  local run = Runs.load(util, rtmp, "tl-1", a.id)
  T.eq(run.mode, "shots"); T.eq(run.sims[100], 60.25); T.eq(run.owner[111], 2); T.eq(run.owner[124], 3)
end)
T.it("Shots-Lauf: auffälliger Shot je nach Schwelle", function()
  local run = Runs.load(util, rtmp, "tl-1", Runs.list(util, rtmp, "tl-1")[2].id)
  local r = Runs.ranges(run, 90)
  T.eq(#r, 1); T.eq(r[1].first, 100); T.eq(r[1].last, 123); T.eq(r[1].min_sim, 60.25)
  T.eq(#Runs.ranges(run, 50), 0); T.eq(#Runs.ranges(run, 99.05), 2)
end)
T.it("Jeder-Frame-Lauf: zusammenhängende Bereiche", function()
  local run = Runs.load(util, rtmp, "tl-1", Runs.list(util, rtmp, "tl-1")[1].id)
  local r = Runs.ranges(run, 80); T.eq(#r, 1); T.eq(r[1].first, 1); T.eq(r[1].last, 2)
end)
T.it("Schwelle eines Laufs aktualisieren", function()
  local id = Runs.list(util, rtmp, "tl-1")[1].id
  Runs.update(util, rtmp, "tl-1", id, { threshold = 77.5 }); T.eq(Runs.list(util, rtmp, "tl-1")[1].threshold, 77.5)
end)
T.it("Timelines sind getrennt", function() T.eq(#Runs.list(util, rtmp, "tl-2"), 0) end)
T.sh("rm -rf " .. T.q(rtmp))

T.suite("ffmpeg-Installationsbefehl")
T.it("ohne Homebrew: curl-Befehl für die richtige Architektur, Ziel mit Leerzeichen korrekt gequotet", function()
  local real = io.open
  io.open = function(p, m) if tostring(p):match("/brew$") then return nil end return real(p, m) end
  local arm = E.ffmpeg_install_command("/Users/x/Library/Application Support/Conformer/tools", "arm64")
  local intel = E.ffmpeg_install_command("/tmp/t", "x86_64")
  io.open = real
  T.match(arm, "macos/arm64/release/ffmpeg%.zip"); T.match(intel, "macos/amd64/release/ffmpeg%.zip")
  T.match(arm, '^mkdir %-p "/Users/x/Library/Application Support/Conformer/tools"')
  T.match(arm, "curl %-fL"); T.match(arm, "chmod %+x ffmpeg")
end)
T.it("mit Homebrew: brew install ffmpeg", function()
  local real = io.open
  io.open = function(p, m) if p == "/opt/homebrew/bin/brew" then return { close = function() end } end return real(p, m) end
  local cmd, via = E.ffmpeg_install_command("/tmp/t", "arm64")
  io.open = real
  T.eq(cmd, "/opt/homebrew/bin/brew install ffmpeg"); T.eq(via, "brew")
end)
T.it("Fallback findet ffmpeg im Conformer-tools-Ordner", function()
  local d = T.tmpdir("tools")
  T.write(d .. "/ffmpeg", "x")
  local real = io.open
  io.open = function(p, m) if tostring(p):match("^/opt/homebrew") or tostring(p):match("^/usr/local") then return nil end return real(p, m) end
  local ff = E.find_tools(d .. "/noapp", nil, d)
  io.open = real
  T.eq(ff, d .. "/ffmpeg")
  T.sh("rm -rf " .. T.q(d))
end)
T.it("mitgeliefertes ffmpeg hat Vorrang vor Homebrew", function()
  local d = T.tmpdir("bundled")
  T.sh("mkdir -p " .. T.q(d .. "/app/bin") .. " && touch " .. T.q(d .. "/app/bin/ffmpeg"))
  T.eq(E.find_tools(d .. "/app", nil, d .. "/tools"), d .. "/app/bin/ffmpeg")
  T.sh("rm -rf " .. T.q(d))
end)
