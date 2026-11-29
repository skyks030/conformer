-- Reine Conform-Logik (ohne Resolve/ffmpeg) – schnell.
local TC = dofile(T.APP .. "/lib/conform/timecode.lua")
local E = dofile(T.APP .. "/lib/conform/engine.lua")
local C = dofile(T.APP .. "/lib/conform/calibrate.lua")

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

T.suite("Bereiche & Schwellen")
local th = { block = 50, avg = 5, min_block_run = 2 }
local function f(n, avg, max) return { frame = n, avg = avg, max = max } end
T.it("zusammenhängende Frames -> ein Bereich", function()
  local r = E.ranges({ f(10, 20, 100), f(11, 30, 200), f(12, 1, 1), f(13, 20, 90) }, th)
  T.eq(#r, 2); T.eq(r[1].first, 10); T.eq(r[1].last, 11); T.eq(r[1].peak, 200)
end)
T.it("einzelner Block-Ausreißer (Kompression) wird ignoriert", function()
  T.eq(#E.ranges({ f(5, 1, 90) }, th), 0)
end)
T.it("einzelner ganz falscher Frame (Flash) wird gemeldet", function()
  T.eq(#E.ranges({ f(5, 40, 200) }, th), 1)
end)
T.it("Teilbild-Abweichung über 2+ Frames wird gemeldet", function()
  T.eq(#E.ranges({ f(5, 1, 90), f(6, 1, 95) }, th), 1)
end)
T.it("Metriken aus ffmpeg-Ausgabe", function()
  local m = E.parse_metrics("frame:0 pts:0\nlavfi.signalstats.YAVG=1.5\nlavfi.signalstats.YMAX=20\nframe:1 pts:1\nlavfi.signalstats.YAVG=2\nlavfi.signalstats.YMAX=30\n")
  T.eq(#m, 2); T.eq(m[2].max, 30); T.eq(m[1].avg, 1.5)
end)
T.it("Analysegröße behält Seitenverhältnis", function()
  local w, h = E.analysis_size(4096, 1716); T.eq(w, 480); T.eq(h, 202)
end)
T.it("unsichere Dateinamen im Filtergraph abgelehnt", function()
  T.raises(function() E.cmd_compare({ ffmpeg = "x", cwd = "/", pattern = "p", ref = "r", fps = 24, w = 2, h = 2, first = 1,
    ref_idx = 0, count = 1, lut = "a b'.cube", floor = "f", metrics = "m" }) end, "unsicher")
end)

T.suite("Kalibrier-Mathematik")
T.it("identische Bilder -> Identitäts-LUT", function()
  local g = {} for i = 0, 255 do g[#g + 1] = string.char(i) end
  local lut = C.histogram_lut(table.concat(g), table.concat(g))
  for v = 0, 255 do T.eq(lut[v], v) end
end)
T.it("LUT ist monoton und gleicht Helligkeit an", function()
  local a, b = {}, {}
  for i = 0, 199 do a[#a + 1] = string.char(i); b[#b + 1] = string.char(math.min(255, i + 40)) end
  local lut = C.histogram_lut(table.concat(a), table.concat(b))
  for v = 1, 255 do T.ok(lut[v] >= lut[v - 1]) end
  T.ok(C.mean_abs_diff(C.apply_lut(table.concat(a), lut), table.concat(b)) < 2)
end)
T.it("Grundrauschen = Maximum je Block + Reserve", function()
  local fl = C.noise_floor(string.char(1, 9, 5, 3), 2, 2, 1, 4)
  T.eq(fl, string.char(9, 13))
end)
T.it("PGM Roundtrip", function()
  local w, h, d = C.read_pgm(C.pgm(2, 1, "ab")); T.eq(w, 2); T.eq(h, 1); T.eq(d, "ab")
end)
