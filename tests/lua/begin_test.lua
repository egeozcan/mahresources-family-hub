-- FH.begin: what a request that was cut off has left behind is gone when the next one begins. The host stops the plugin's code
-- wherever it is, so no line at the end of an op can be relied on; and no test can stop Lua like that, so here the
-- state is left as it is then. tests/e2e/hub.spec.ts cuts requests off for real.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local W = dofile("tests/lua/writable.lua")
local eq, truthy = H.eq, H.truthy
local lib, host, reset, row, post = W.lib, W.host, W.reset, W.row, W.post
local mah = host.mah

-- ---------------------------------------------------------------------------
-- Every function that is given to the host
-- ---------------------------------------------------------------------------

local doors = {}
local function door(name, fn) doors[#doors + 1] = { name = name, fn = fn } end
-- (Whatever is a function in what is registered, how ever deep: also one that nobody has thought of here.)
local function all_in(name, v)
  if type(v) == "function" then door(name, v) elseif type(v) == "table" then for k, x in pairs(v) do all_in(name .. "." .. tostring(k), x) end end
end
local function recorder(what)
  return function(...)
    local given, name = { ... }, what
    for _, v in ipairs(given) do if type(v) == "string" then name = name .. " " .. v elseif type(v) == "table" and (v.name or v.id) then name = name .. " " .. (v.name or v.id) end end
    for i = 1, select("#", ...) do all_in(name, given[i]) end
  end
end
for _, what in ipairs({ "api", "page", "shortcode", "inject", "action", "on", "block_type", "display_type", "schedule", "meta_editor" }) do mah[what] = recorder(what) end
mah.agent.task = recorder("agent.task")
init()

truthy(#doors >= 28, "all of them are seen (" .. #doors .. ")")
for _, one in ipairs(doors) do
  reset()
  FH.so_far.rows = { ["group 1"] = { kind = "group", gone = true } }
  local ctx = { query = {}, principal = W.MIRAS, status = function() end, json = function() end, params = {}, attrs = {} }
  pcall(one.fn, ctx)
  eq(FH.so_far.rows, nil, one.name .. " calls FH.begin first")
end

-- ---------------------------------------------------------------------------
-- An op that was cut off
-- ---------------------------------------------------------------------------

-- What the op has written is rolled back by the host, and the plugin still has it noted.
local function cut_off(op)
  local transaction, wrote = mah.db.transaction, nil
  mah.db.transaction = function(fn)
    transaction(function() fn() wrote = FH.so_far.rows error("the phone is gone", 0) end)
    error("the phone is gone", 0)
  end
  pcall(post, op)
  mah.db.transaction = transaction
  truthy(next(wrote or {}), "the op had written something")
  FH.so_far.rows = wrote
end

do -- what is changed on a page of mahresources after that is not undone by the next change in the hub
  reset()
  local before = #lib.rows
  row("event", 20, "Choir", { date = "2027-01-12", time = "17:00" }, { owner = W.THEO })
  cut_off({ op = "capture", text = "Theo dentist 14 Jan at 9:00" })
  eq(#lib.rows, before + 1, "nothing of it was saved")
  eq(post({ op = "move", rule = "event_date", id = 20, date = "2027-01-13" }).ok, true, "")
  local choir = W.find("group", 20)
  choir.name, choir.meta.time, choir.meta.location = "Concert", "19:30", "Town hall"
  local moved = post({ op = "move", rule = "event_date", id = 20, date = "2027-01-14" })
  truthy(moved.message:find("Concert", 1, true), moved.message)
  eq(choir.name .. " " .. choir.meta.date .. " " .. choir.meta.time .. " " .. tostring(choir.meta.location), "Concert 2027-01-14 19:30 Town hall", "the hub writes what is there, and no more")
end

H.finish()
