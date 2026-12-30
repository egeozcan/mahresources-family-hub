-- A kitchen in memory for the tests of reading recipes, of the shopping list from them and of ideas for dinner: recipes with
-- their photos, the plans of the weeks and one shopping list. The ops run against the fake host, and the tasks as in
-- tests/lua/family.lua. Used by recipe_form_test, from_recipes_test and ideas_test.
local H = dofile("tests/lua/harness.lua")
local fakehost = dofile("tests/lua/fakehost.lua")
local P = dofile("tests/lua/jsonparse.lua")
local W, S = FH.week, FH.shopping

local M = {}
M.TODAY, M.THIS, M.NEXT = "2026-12-22", "2026-12-21", "2026-12-28" -- a Tuesday, and the Mondays of two weeks
M.MIRA, M.JONAS, M.THEO, M.LENA = 501, 502, 503, 504

local tax = { groups = {}, notes = {}, resources = {}, tags = { to_file = 7 }, default_resource_category = 1 }
do
  local id = 10
  for _, spec in ipairs(FH.carriers) do
    tax[FH.core.KIND_BUCKET[spec.kind]][spec.key] = id
    id = id + 1
  end
end
M.tax = tax

-- One table over whichever is in use: the host's Lua loses what is assigned to an outer local after an error.
local in_use = {}
local host = setmetatable({}, { __index = function(_, k) return in_use.host[k] end, __newindex = function(_, k, v) in_use.host[k] = v end })
M.host = host

local function person(id, name, meta)
  meta.role = meta.role or "parent"
  return { id = id, name = name .. " Example", entity_type = "group", categoryId = tax.groups.person, meta = meta }
end
local PEOPLE = { person(M.MIRA, "Mira", {}), person(M.JONAS, "Jonas", { role = "partner" }),
  person(M.THEO, "Theo", { role = "child", birthday = "2019-05-11", health = { allergies = "peanuts" } }), person(M.LENA, "Lena", { role = "child" }) }

local function mrql(query)
  local out = {}
  if query:find("type = resource", 1, true) then
    local note = tonumber((query:match("notes = (%d+)")))
    local one = tonumber((query:match("AND id = (%d+)")))
    for _, r in ipairs(host.files) do if one and r.id == one or note and r.on[note] then out[#out + 1] = r end end
    return { items = H.deep_copy(out) }
  end
  if (query .. " "):find("category = " .. tax.groups.person .. "%D") then return { items = H.deep_copy(PEOPLE) } end
  local kind, id = tonumber((query:match("noteType = (%d+)"))), tonumber((query:match("AND id = (%d+)")))
  local from, to = query:match('meta%.week_of >= "(.-)" AND meta%.week_of < "(.-)"')
  for _, n in pairs(host.stores.note) do
    local meta = type(n.meta) == "table" and n.meta or P.decode(n.meta or "{}")
    local ok = (not id or n.id == id) and (not kind or n.note_type_id == kind) and (id or kind) and true or false
    if from then ok = ok and meta.week_of >= from and meta.week_of < to or false end
    if query:find("name = ", 1, true) then ok = ok and query:lower():find('name = "' .. n.name:lower() .. '"', 1, true) or false end
    if ok then out[#out + 1] = { id = n.id, entity_type = "note", name = n.name, noteTypeId = n.note_type_id, meta = H.deep_copy(meta), description = n.description } end
  end
  for _, g in ipairs(query:find("type = group", 1, true) and host.trips or {}) do
    if g.id == id or query:find("category = " .. g.categoryId .. "%D") then out[#out + 1] = H.deep_copy(g) end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return { items = out }
end

M.MIRAS = { userId = 11, username = "mira", role = "editor" }
function M.env(query, today, principal)
  host.today = today or host.today
  local env = FH.readings.env({ principal = principal or M.MIRAS })
  env.query, env.can_write = query or {}, true
  return env
end

-- A new kitchen with these recipes: name to its ingredients, one per line, or its whole text with headings, or { text =, meta = }.
function M.start(recipes)
  in_use.host = fakehost.new({ mrql = mrql })
  _G.mah = host.mah
  host.files, host.trips, host.today = {}, {}, M.TODAY
  host.kv[FH.KV_TAXONOMY] = tax
  local mah, set = host.mah, host.mah.kv.set
  mah.util.today = function() return host.today end
  -- The host keeps a value as JSON.
  mah.kv.set = function(key, value) set(key, key:find("^reading") and mah.json.decode(FH.json.encode(value)) or value) end
  function mah.html_escape(s) return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;")) end
  function mah.db.add_resources_to_note(id, more)
    for _, r in ipairs(host.files) do for _, one in ipairs(more) do if r.id == one then r.on[id] = true end end end
    return true
  end
  function mah.db.remove_resources_from_note(id, more)
    for _, r in ipairs(host.files) do for _, one in ipairs(more) do if r.id == one then r.on[id] = nil end end end
    return true
  end
  function mah.db.get_resource(id)
    for _, r in ipairs(host.files) do
      if r.id == id then
        local out, notes = H.deep_copy(r), {}
        for note in pairs(r.on) do if host.stores.note[note] then notes[#notes + 1] = { id = note } end end
        out.notes, out.tags, out.groups = notes, {}, {}
        return out
      end
    end
  end
  function mah.db.delete_resource(id)
    for i, r in ipairs(host.files) do if r.id == id then table.remove(host.files, i) end end
    return true
  end
  M.endpoints = {}
  mah.api = function(method, path, fn) M.endpoints[method .. " " .. path] = fn end
  FH.read.register()
  for _, name in ipairs(FH.util.sorted_keys(recipes or {})) do M.recipe(name, recipes[name]) end
end

function M.recipe(name, given)
  local whole = type(given) == "table"
  given = whole and given or { text = given }
  local text = given.text or ""
  if text ~= "" and not whole and not text:find("#", 1, true) then text = "## Ingredients\n\n- " .. text:gsub("\n", "\n- ") end
  return host.mah.db.create_note({ name = name, note_type_id = tax.notes.recipe, meta = FH.json.encode(given.meta or {}), description = text }).id
end
-- A file of the library, on the note `on` when that is given.
function M.file(content_type, on, name)
  local id = 700 + #host.files
  host.files[#host.files + 1] = { id = id, entity_type = "resource", name = name or "photo.jpg", contentType = content_type or "image/jpeg", hash = "h" .. id, meta = {}, on = on and { [on] = true } or {} }
  return id
end
function M.named(name)
  for _, n in pairs(host.stores.note) do if n.name == name then return n end end
  return nil
end

-- Runs an op; for a refusal nil and its words, and the whole of it.
function M.run(name, args, today)
  local ok, r = H.op(name, args, M.env(nil, today))
  if not ok then return nil, type(r) == "table" and r.user or error(r), r end
  for _, id in ipairs(r.drop or {}) do host.mah.db.delete_resource(id) end
  return r
end
function M.take(op) return M.run(op.op, op) end

function M.list()
  local out = {}
  for _, item in ipairs(S.lists(tax)[1] and S.lists(tax)[1].open or {}) do out[#out + 1] = item.label end
  return table.concat(out, " | ")
end
function M.plan(week)
  for _, r in ipairs(mrql("noteType = " .. tax.notes.week_plan).items) do if r.meta.week_of == week then return r end end
end
function M.dinners(week)
  local out = {}
  local plan = M.plan(week)
  for _, day in ipairs(W.DAYS or { "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday" }) do
    local dish = plan and plan.meta.dinners and plan.meta.dinners[day]
    if dish then out[#out + 1] = day:sub(1, 3) .. " " .. dish end
  end
  return table.concat(out, ", ")
end

-- One of the hub's own endpoints: its status and its answer.
function M.call(path, body, principal)
  local out = { status = 200 }
  M.endpoints["POST " .. path]({ principal = principal or M.MIRAS, body = FH.json.encode(body), status = function(code) out.status = code end, json = function(d) out.json = d end })
  return out.status, out.json
end
-- A task as the host runs it.
function M.ask(id, given, answer)
  given.principal = given.principal or M.MIRAS
  return host.agent.run(id, given, answer)
end

function M.words(html)
  return (html:gsub("<[^>]+>", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

return M
