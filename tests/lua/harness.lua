-- Minimal assertion helpers shared by the plain-Lua tests. Run from the repo
-- root: `lua tests/lua/<name>_test.lua`.
local H = { passed = 0, failed = 0 }

local function show(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end

function H.eq(got, want, name)
  if got == want then
    H.passed = H.passed + 1
  else
    H.failed = H.failed + 1
    io.stderr:write(string.format("FAIL %s\n  got:  %s\n  want: %s\n", name, show(got), show(want)))
  end
end

function H.truthy(v, name)
  H.eq(not not v, true, name)
end

function H.falsy(v, name)
  H.eq(not not v, false, name)
end

-- Loads the built plugin.lua into the current global environment with a stub
-- `mah` that fails loudly when top-level code touches it: top-level code must be
-- pure, because the host runs plugin.lua at discovery and again at load.
function H.load_plugin(path)
  rawset(_G, "mah", setmetatable({}, {
    __index = function(_, k)
      error("top-level code touched mah." .. tostring(k), 2)
    end,
  }))
  local chunk, err = loadfile(path or "plugin.lua")
  if not chunk then error(err) end
  chunk()
end

function H.deep_copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = H.deep_copy(x) end
  return out
end

-- What is in a table, all the way down, and back into the same tables: a test that holds a row still has that row.
local function remember(v)
  if type(v) ~= "table" then return v end
  local held = { of = v, has = {} }
  for k, x in pairs(v) do held.has[k] = remember(x) end
  return held
end
local function put_back(held)
  if type(held) ~= "table" then return held end
  for k in pairs(held.of) do held.of[k] = nil end
  for k, x in pairs(held.has) do held.of[k] = put_back(x) end
  return held.of
end

-- Gives a small library for tests the transactions of the host. It lies in `at`, under `names` (at.note, at.group).
-- A query runs on a connection of its own: inside of a transaction it finds what was there before that began, and
-- its rows are copies. Everything else reads and writes what is there by now. When it is refused, a transaction takes
-- back what it wrote, one inside of another only its own.
function H.transactions(db, at, names)
  local open = {}
  local function all()
    local out = {}
    for _, name in ipairs(names) do out[name] = at[name] end
    return out
  end
  local function put(from) for _, name in ipairs(names) do at[name] = from[name] end end
  local query = db.mrql_query
  function db.mrql_query(...)
    if not open.before then return query(...) end
    local now = all()
    put(open.before)
    local ok, result, err = pcall(query, ...)
    put(now)
    if not ok then error(result, 0) end
    return H.deep_copy(result), err
  end
  function db.transaction(fn)
    local first, held = not open.before, remember(all())
    if first then open.before = H.deep_copy(all()) end
    local ok, err = pcall(fn)
    if first then open.before = nil end
    if ok then return true end
    put(put_back(held))
    return nil, tostring(err)
  end
end

-- Runs an op as a button does, in a transaction of its own. Returns whether it went through, and its answer or refusal.
function H.op(name, args, env)
  return FH.actions.atomic(FH.actions.OPS[name], args, env)
end

function H.finish()
  io.write(string.format("%d passed, %d failed\n", H.passed, H.failed))
  if H.failed > 0 then os.exit(1) end
end

return H
