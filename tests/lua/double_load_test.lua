-- The host runs plugin.lua at discovery and again at load, and refuses the load
-- when the two manifests differ. This test loads the built file twice into one
-- Lua state with a stub `mah` that fails on any top-level use, then runs init()
-- against a recording stub and checks what it registers.
local H = dofile("tests/lua/harness.lua")
local eq, truthy = H.eq, H.truthy

local function deep_equal(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do
    if not deep_equal(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

local function snapshot(t)
  local out = {}
  for k, v in pairs(t) do out[k] = type(v) == "table" and snapshot(v) or v end
  return out
end

H.load_plugin()
local first = snapshot(plugin)
local count_first = #FH.carriers

H.load_plugin()
eq(deep_equal(first, snapshot(plugin)), true, "the manifest is identical on the second load")
eq(#FH.carriers, count_first, "the carrier list is not appended to twice")
eq(#FH.RULES, 11, "rules are not duplicated by a second load")
eq(#FH.SAVED_QUERIES, 8, "saved queries are not duplicated by a second load")
eq(#FH.carriers, 23, "still 23 carriers after two loads")

-- Manifest ---------------------------------------------------------------------------
eq(plugin.name, "family-hub", "plugin name")
eq(plugin.api_version, 1, "api_version declares a manifest")
local caps = {}
for _, c in ipairs(plugin.capabilities) do caps[c] = true end
for _, want in ipairs({ "db:read", "db:write", "kv", "api", "pages", "render", "inject" }) do
  truthy(caps[want], "capability " .. want)
end
for _, banned in ipairs({ "http", "hooks", "schedule", "network", "actions", "jobs" }) do
  eq(caps[banned], nil, "no " .. banned .. " capability")
end
eq(plugin.network, nil, "no network field")
eq(plugin.settings[1].name, "auto_categorize_photos", "photo setting")
eq(plugin.settings[1].type, "boolean", "photo setting type")
eq(plugin.settings[1].default, false, "photo setting default is off")

-- init() registers the endpoints --------------------------------------------------------
local registered = { api = {}, pages = {}, shortcodes = {}, injects = {} }
rawset(_G, "mah", {
  api = function(method, path, fn, opts)
    registered.api[method .. " " .. path] = { fn = fn, opts = opts }
  end,
  page = function(path) registered.pages[#registered.pages + 1] = path end,
  shortcode = function(def) registered.shortcodes[#registered.shortcodes + 1] = def end,
  inject = function(slot) registered.injects[#registered.injects + 1] = slot end,
})
init()
truthy(registered.api["POST api/setup"], "POST api/setup")
truthy(registered.api["POST api/reset"], "POST api/reset")
truthy(registered.api["GET api/status"], "GET api/status")
truthy(registered.api["GET api/rules"], "GET api/rules")
eq(registered.api["POST api/setup"].opts.timeout, 120, "setup declares the 120 second timeout")
eq(registered.api["POST api/reset"].opts.timeout, 120, "reset declares the 120 second timeout")
-- init() twice is the host re-registering after a reload.
init()
truthy(registered.api["POST api/setup"], "init is repeatable")

-- Admin gate: a non-admin gets 403 and no work runs.
local function call(key, principal, body)
  local status, json
  local ctx = {
    principal = principal, body = body,
    status = function(code) status = code end,
    json = function(data) json = data end,
  }
  registered.api[key].fn(ctx)
  return status, json
end
local status, json = call("POST api/setup", { isAdmin = false, role = "editor" })
eq(status, 403, "an editor cannot run setup")
eq(json.ok, false, "403 body")
status = call("POST api/reset", { isAdmin = false, role = "editor" })
eq(status, 403, "an editor cannot reset")
status = call("POST api/reset", { isAdmin = false, role = "user" }, '{"include_schemas":true}')
eq(status, 403, "a user cannot reset")

H.finish()
