-- Vergleichsläufe pro Timeline speichern und laden.
--   userdata/runs/<timeline-id>/index.lua   – Liste der Läufe (Datum, Modus, Schwelle, …)
--   userdata/runs/<timeline-id>/<lauf>.txt  – Messwerte: "M <modus>", "S <von> <bis>", "F <frame> <übereinstimmung>"
-- Gespeichert wird die Übereinstimmung JEDES geprüften Frames, damit alte Läufe
-- jederzeit mit einer anderen Schwelle neu ausgewertet werden können.
local M = {}

local function dir(userdata, tlid) return userdata .. "/runs/" .. tostring(tlid):gsub("[^%w%-]", "_") end

function M.list(util, userdata, tlid)
  local idx = util.deserialize(util.read(dir(userdata, tlid) .. "/index.lua")) or {}
  table.sort(idx, function(a, b) return a.id > b.id end)   -- neueste zuerst
  return idx
end

local function write_index(util, userdata, tlid, idx)
  util.mkdirp(dir(userdata, tlid))
  util.write(dir(userdata, tlid) .. "/index.lua", util.serialize(idx) .. "\n")
end

-- data: { mode, segments = {{first,last}…}, sims = {[frame]=sim} }; meta: Zusatzinfos
function M.save(util, userdata, tlid, data, meta)
  local d = dir(userdata, tlid)
  util.mkdirp(d)
  local id = os.date("%Y%m%d-%H%M%S")
  local idx = M.list(util, userdata, tlid)
  for _, r in ipairs(idx) do if r.id == id then id = id .. "-" .. math.random(100, 999) end end
  local lines = { "M " .. data.mode }
  for _, s in ipairs(data.segments) do lines[#lines + 1] = string.format("S %d %d", s.first, s.last) end
  local frames = {}
  for f in pairs(data.sims) do frames[#frames + 1] = f end
  table.sort(frames)
  for _, f in ipairs(frames) do lines[#lines + 1] = string.format("F %d %.3f", f, data.sims[f]) end
  util.write(d .. "/" .. id .. ".txt", table.concat(lines, "\n") .. "\n")
  local entry = { id = id, date = os.date("%d.%m.%Y %H:%M"), mode = data.mode, frames = #frames }
  for k, v in pairs(meta or {}) do entry[k] = v end
  idx[#idx + 1] = entry
  write_index(util, userdata, tlid, idx)
  return entry
end

function M.update(util, userdata, tlid, id, fields)
  local idx = M.list(util, userdata, tlid)
  for _, r in ipairs(idx) do
    if r.id == id then for k, v in pairs(fields) do r[k] = v end end
  end
  write_index(util, userdata, tlid, idx)
end

-- Messwerte eines Laufs laden: { mode, segments, sims, owner }
function M.load(util, userdata, tlid, id)
  local text = util.read(dir(userdata, tlid) .. "/" .. id .. ".txt")
  if not text then return nil end
  local run = { mode = "shots", segments = {}, sims = {}, owner = {} }
  local frames = {}
  for kind, a, b in text:gmatch("(%a) (%S+) ?([^\n]*)\n") do
    if kind == "M" then run.mode = a
    elseif kind == "S" then run.segments[#run.segments + 1] = { first = tonumber(a), last = tonumber(b) }
    elseif kind == "F" then local f = tonumber(a); run.sims[f] = tonumber(b); frames[#frames + 1] = f end
  end
  table.sort(frames)
  -- Zuordnung Frame -> Shot (beide Listen sind sortiert)
  local si = 1
  for _, f in ipairs(frames) do
    while run.segments[si] and run.segments[si].last < f do si = si + 1 end
    if run.segments[si] and f >= run.segments[si].first then run.owner[f] = si end
  end
  return run
end

-- Abweichungen eines Laufs für eine Schwelle (in %)
--   "all":   aufeinanderfolgende Frames unter der Schwelle bilden Bereiche
--   "shots": ein Shot ist auffällig, wenn eine seiner Stichproben darunter liegt
function M.ranges(run, threshold)
  local out = {}
  if run.mode == "all" then
    local frames = {}
    for f in pairs(run.sims) do frames[#frames + 1] = f end
    table.sort(frames)
    local cur
    for _, f in ipairs(frames) do
      local s = run.sims[f]
      if s < threshold then
        if cur and f == cur.last + 1 then cur.last = f; cur.min_sim = math.min(cur.min_sim, s)
        else cur = { first = f, last = f, min_sim = s }; out[#out + 1] = cur end
      end
    end
    return out
  end
  for i, seg in ipairs(run.segments) do
    local min_sim
    for f = seg.first, seg.last do
      local v = run.sims[f]
      if v and run.owner[f] == i then min_sim = math.min(min_sim or 100, v) end
    end
    if min_sim and min_sim < threshold then out[#out + 1] = { first = seg.first, last = seg.last, min_sim = min_sim } end
  end
  return out
end

return M
