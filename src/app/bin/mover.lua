-- Playhead-Helfer (läuft als eigener fuscript-Prozess, mehrere parallel).
-- Liest Timecodes von stdin und setzt den Playhead. Resolve bewegt den Playhead
-- sofort, wartet danach aber ~0,45 s – diese Wartezeit sitzt hier ab, nicht im Plugin.
local r = Resolve and Resolve() or (bmd and bmd.scriptapp and bmd.scriptapp("Resolve"))
local pm = r and r:GetProjectManager()
local tl = pm and pm:GetCurrentProject() and pm:GetCurrentProject():GetCurrentTimeline()
if not tl then return end
for line in io.lines() do
  if line == "QUIT" then break end
  tl:SetCurrentTimecode(line)
end
