-- Kleine Hilfsfunktionen: Shell, Dateien, Logging, Versionen.
local M = {}
local ctx

function M.init(c)
  ctx = c
  M.mkdirp(ctx.root .. "/userdata")
  M.mkdirp(ctx.root .. "/cache")
  M.mkdirp(ctx.root .. "/logs")
  return M
end

-- Shell-Quoting für Pfade mit Leerzeichen ("Application Support").
function M.q(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

-- Führt einen Befehl aus und liefert stdout (ohne abschließenden Zeilenumbruch).
function M.exec(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  if not p then return "" end
  local out = p:read("*a") or ""
  p:close()
  return (out:gsub("%s+$", ""))
end

-- Führt einen Befehl aus und liefert (ok, ausgabe inkl. stderr).
function M.run(cmd)
  local marker = "__CONFORMER_EXIT__"
  local p = io.popen("(" .. cmd .. ") 2>&1; echo " .. marker .. "$?")
  if not p then return false, "popen fehlgeschlagen" end
  local out = p:read("*a") or ""
  p:close()
  local code = tonumber(out:match(marker .. "(%d+)%s*$")) or 1
  out = out:gsub(marker .. "%d+%s*$", ""):gsub("%s+$", "")
  return code == 0, out
end

function M.spawn(cmd)
  os.execute("(" .. cmd .. ") >/dev/null 2>&1 &")
end

function M.exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end

function M.read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

-- Atomisches Schreiben: erst Temp-Datei, dann rename.
function M.write(path, content)
  local tmp = path .. ".tmp"
  local f, err = io.open(tmp, "w")
  if not f then return false, err end
  f:write(content)
  f:close()
  return os.rename(tmp, path)
end

function M.mkdirp(path)
  os.execute("mkdir -p " .. M.q(path))
end

function M.is_symlink(path)
  return M.exec("test -L " .. M.q(path) .. " && echo yes") == "yes"
end

function M.log(...)
  local parts = {}
  for i = 1, select("#", ...) do parts[#parts + 1] = tostring(select(i, ...)) end
  local line = os.date("%Y-%m-%d %H:%M:%S") .. "  " .. table.concat(parts, " ")
  print("[Conformer] " .. table.concat(parts, " "))
  if ctx then
    local f = io.open(ctx.root .. "/logs/conformer.log", "a")
    if f then f:write(line, "\n") f:close() end
  end
end

-- Millisekunden-Uhr (LuaJIT-FFI, monoton); Rückfall auf Sekundenauflösung.
local ffi_ok, ffi = pcall(require, "ffi")
local clock
if ffi_ok then
  pcall(ffi.cdef, "typedef struct { long tv_sec; long tv_nsec; } cf_timespec; int clock_gettime(int clk, cf_timespec *tp);")
  local ok, ts = pcall(ffi.new, "cf_timespec")
  if ok then
    clock = function()
      ffi.C.clock_gettime(6, ts)      -- CLOCK_MONOTONIC (macOS)
      return tonumber(ts.tv_sec) * 1000 + tonumber(ts.tv_nsec) / 1e6
    end
    if not pcall(clock) then clock = nil end
  end
end
function M.now_ms() return clock and clock() or os.time() * 1000 end

function M.trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

-- "v1.2.10" -> {1,2,10}
function M.parse_version(v)
  local t = {}
  for n in tostring(v or ""):gsub("^v", ""):gmatch("%d+") do t[#t + 1] = tonumber(n) end
  return t
end

-- -1 wenn a<b, 0 wenn gleich, 1 wenn a>b
function M.compare_versions(a, b)
  local x, y = M.parse_version(a), M.parse_version(b)
  for i = 1, math.max(#x, #y) do
    local p, q = x[i] or 0, y[i] or 0
    if p ~= q then return p < q and -1 or 1 end
  end
  return 0
end

-- Serialisiert eine Lua-Tabelle (nur Strings, Zahlen, Booleans, Tabellen).
local function num(n)
  if n ~= n then return nil end                       -- NaN wird ausgelassen
  if n == math.huge then return "1e309" end
  if n == -math.huge then return "-1e309" end
  if n == math.floor(n) and math.abs(n) < 2^53 then return string.format("%d", n) end
  return string.format("%.17g", n)                    -- verlustfrei
end

function M.serialize(v, indent)
  indent = indent or ""
  local t = type(v)
  if t == "string" then return string.format("%q", v)
  elseif t == "number" then return num(v) or "nil"
  elseif t == "boolean" then return tostring(v)
  elseif t == "table" then
    local keys = {}
    for k, val in pairs(v) do
      local kt, vt = type(k), type(val)
      if (kt == "string" or (kt == "number" and k == k) or kt == "boolean")
         and (vt == "string" or vt == "number" or vt == "boolean" or vt == "table") then
        keys[#keys + 1] = k
      end
    end
    table.sort(keys, function(a, b)
      if type(a) ~= type(b) then return type(a) < type(b) end
      if type(a) == "boolean" then return (not a) and b end
      return a < b
    end)
    local inner = indent .. "  "
    local out = { "{\n" }
    for _, k in ipairs(keys) do
      local vs = M.serialize(v[k], inner)
      if vs ~= "nil" then
        local key = type(k) == "string" and string.format("%q", k) or (type(k) == "number" and num(k) or tostring(k))
        out[#out + 1] = inner .. "[" .. key .. "] = " .. vs .. ",\n"
      end
    end
    out[#out + 1] = indent .. "}"
    return table.concat(out)
  end
  return "nil"
end

-- Sicherer Parser für das obige Format. Führt KEINEN Code aus: Eine
-- manipulierte oder kaputte Datei kann weder Befehle starten noch hängen.
function M.deserialize(s)
  if type(s) ~= "string" or s == "" then return nil end
  local pos, len = 1, #s
  local fail = {}

  local function skip()
    while true do
      local _, e = s:find("^%s+", pos)
      if e then pos = e + 1 end
      if s:sub(pos, pos + 1) == "--" then
        local nl = s:find("\n", pos, true)
        pos = nl and nl + 1 or len + 1
      else
        return
      end
    end
  end

  local escapes = { n = "\n", t = "\t", r = "\r", a = "\a", b = "\b", f = "\f", v = "\v",
                    ["\\"] = "\\", ['"'] = '"', ["'"] = "'", ["\n"] = "\n" }

  local function parse_string()
    pos = pos + 1
    local buf = {}
    while pos <= len do
      local c = s:sub(pos, pos)
      if c == '"' then pos = pos + 1 return table.concat(buf) end
      if c == "\\" then
        local n = s:sub(pos + 1, pos + 1)
        local digits = s:match("^%d%d?%d?", pos + 1)
        if digits then
          local code = tonumber(digits)
          if code > 255 then error(fail) end
          buf[#buf + 1] = string.char(code); pos = pos + 1 + #digits
        elseif n == "\r" and s:sub(pos + 2, pos + 2) == "\n" then
          buf[#buf + 1] = "\n"; pos = pos + 3
        elseif escapes[n] then
          buf[#buf + 1] = escapes[n]; pos = pos + 2
        else
          error(fail)
        end
      elseif c == "\n" then
        error(fail)
      else
        buf[#buf + 1] = c; pos = pos + 1
      end
    end
    error(fail)
  end

  local parse_value
  local depth = 0

  local function parse_table()
    depth = depth + 1
    if depth > 100 then error(fail) end
    pos = pos + 1
    local t = {}
    local auto = 1
    while true do
      skip()
      local c = s:sub(pos, pos)
      if c == "}" then pos = pos + 1 depth = depth - 1 return t end
      local key
      if c == "[" then
        pos = pos + 1; skip()
        key = parse_value(); skip()
        if type(key) == "table" or key == nil or s:sub(pos, pos) ~= "]" then error(fail) end
        pos = pos + 1; skip()
        if s:sub(pos, pos) ~= "=" then error(fail) end
        pos = pos + 1; skip()
      else
        local name, e = s:match("^([%a_][%w_]*)%s*=()", pos)
        if name and name ~= "true" and name ~= "false" then key = name; pos = e; skip()
        else key = auto; auto = auto + 1 end
      end
      t[key] = parse_value()
      skip()
      local sep = s:sub(pos, pos)
      if sep == "," or sep == ";" then pos = pos + 1
      elseif sep ~= "}" then error(fail) end
    end
  end

  function parse_value()
    skip()
    local c = s:sub(pos, pos)
    if c == "{" then return parse_table() end
    if c == '"' then return parse_string() end
    if s:find("^true[^%w_]", pos) or s:sub(pos) == "true" then pos = pos + 4 return true end
    if s:find("^false[^%w_]", pos) or s:sub(pos) == "false" then pos = pos + 5 return false end
    local numstr = s:match("^%-?%d+%.?%d*[eE]?[%+%-]?%d*", pos) or s:match("^%-?%.%d+[eE]?[%+%-]?%d*", pos)
    if numstr then
      local n = tonumber(numstr)
      if not n then error(fail) end
      pos = pos + #numstr
      return n
    end
    error(fail)
  end

  local ok, res = pcall(function()
    skip()
    if s:sub(pos, pos) ~= "{" then error(fail) end
    local v = parse_value()
    skip()
    if pos <= len then error(fail) end
    return v
  end)
  if ok and type(res) == "table" then return res end
  return nil
end

return M
