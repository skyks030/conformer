-- Benutzerdaten des Plugins: ~/Library/Application Support/Conformer/userdata/
-- Dieser Ordner liegt AUSSERHALB von app/ und wird bei Updates nie verändert.
local M = {}
local util, dir

function M.init(ctx, u)
  util = u
  dir = ctx.root .. "/userdata"
  return M
end

function M.path(name) return dir .. "/" .. name .. ".lua" end

function M.load(name, default)
  local data = util.deserialize(util.read(M.path(name)))
  if data == nil then return default or {} end
  return data
end

function M.save(name, data)
  local ok, err = util.write(M.path(name), "-- Conformer userdata (automatisch erzeugt)\n" .. util.serialize(data) .. "\n")
  if not ok then util.log("Konnte userdata nicht speichern:", name, err) end
  return ok
end

return M
