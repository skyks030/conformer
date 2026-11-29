-- Minimal-Testframework für fuscript (LuaJIT 2.1 = dieselbe Engine wie in Resolve).
local T = { passed = 0, failed = 0, skipped = 0, failures = {}, suite_name = "" }

local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end

function T.suite(name)
  T.suite_name = name
  print("\n  ## " .. name)
end

function T.it(name, fn)
  local ok, err = xpcall(fn, debug.traceback)
  if ok then
    T.passed = T.passed + 1
    print("    ok    " .. name)
  elseif type(err) == "string" and err:match("^SKIP:") then
    T.skipped = T.skipped + 1
    print("    skip  " .. name .. "  (" .. err:gsub("^SKIP:%s*", ""):gsub("\n.*", "") .. ")")
  else
    T.failed = T.failed + 1
    T.failures[#T.failures + 1] = T.suite_name .. " › " .. name
    print("    FAIL  " .. name)
    print("          " .. tostring(err):gsub("\n", "\n          "))
  end
end

function T.skip(reason) error("SKIP: " .. tostring(reason), 0) end

function T.ok(v, msg) if not v then error(msg or "erwartet truthy", 2) end end
function T.no(v, msg) if v then error((msg or "erwartet falsy") .. ", bekam " .. fmt(v), 2) end end
function T.eq(a, b, msg)
  if a ~= b then error((msg and (msg .. ": ") or "") .. "erwartet " .. fmt(b) .. ", bekam " .. fmt(a), 2) end
end
function T.match(s, pat, msg)
  if type(s) ~= "string" or not s:match(pat) then
    error((msg and (msg .. ": ") or "") .. fmt(s) .. " passt nicht zu " .. fmt(pat), 2)
  end
end
function T.raises(fn, pat)
  local ok, err = pcall(fn)
  if ok then error("erwartet Fehler, aber keiner geworfen", 2) end
  if pat and not tostring(err):match(pat) then error("Fehlertext " .. fmt(err) .. " passt nicht zu " .. fmt(pat), 2) end
end
function T.deep_eq(a, b, path)
  path = path or "wert"
  if type(a) ~= type(b) then error(path .. ": Typ " .. type(a) .. " ≠ " .. type(b), 2) end
  if type(a) ~= "table" then
    if a ~= b then error(path .. ": " .. fmt(a) .. " ≠ " .. fmt(b), 2) end
    return
  end
  for k, v in pairs(a) do T.deep_eq(v, b[k], path .. "[" .. fmt(k) .. "]") end
  for k in pairs(b) do if a[k] == nil then error(path .. "[" .. fmt(k) .. "] fehlt", 2) end end
end

-- Hilfen
function T.sh(cmd)
  local p = io.popen(cmd .. " 2>&1"); local out = p:read("*a"); p:close()
  return (out:gsub("%s+$", ""))
end
function T.tmpdir(tag)
  return T.sh("mktemp -d -t conformer_" .. (tag or "t"))
end
function T.write(path, s) local f = assert(io.open(path, "w")); f:write(s); f:close() end
function T.read(path) local f = io.open(path, "r"); if not f then return nil end local s = f:read("*a"); f:close(); return s end
function T.q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

-- Wartet bis cond() true liefert (Polling), max. seconds.
function T.wait_for(cond, seconds)
  local deadline = os.time() + (seconds or 10)
  while os.time() <= deadline do
    local v = cond()
    if v then return v end
    T.sh("sleep 0.2")
  end
  return nil
end

function T.report()
  print(string.format("\nRESULT passed=%d failed=%d skipped=%d", T.passed, T.failed, T.skipped))
  for _, f in ipairs(T.failures) do print("FAILED " .. f) end
end

return T
