-- The create and edit forms: what setup writes into a carrier's Section Config ("form") and MetaSchema ("x-form",
-- "readOnly", "x-editor") so that mahresources lays its own form out. Run: lua tests/lua/form_test.lua
local H = dofile("tests/lua/harness.lua")
local P = dofile("tests/lua/jsonparse.lua")
local eq, truthy = H.eq, H.truthy
H.load_plugin()

local OWN = {
  group = { "name", "description", "url", "tags", "groups", "owner", "category" },
  note = { "name", "description", "startDate", "endDate", "tags", "groups", "owner", "category" },
  resource = { "name", "description", "tags", "groups", "notes", "owner", "category", "series" },
}
local function schema_of(key) return P.decode(FH.schema.build(FH.carrier[key]), true) end
local function form_of(key) return P.decode(FH.schema.section_config(FH.carrier[key]), true).form end
local function set(list) local out = {} for _, one in ipairs(list) do out[one] = true end return out end

for _, spec in ipairs(FH.carriers) do
  local form, schema = form_of(spec.key), schema_of(spec.key)
  truthy(form, spec.key .. " lays its form out")
  eq(form.title, "Details", spec.key .. " has a plain heading")
  local own = set(OWN[spec.kind])
  for key, field in pairs(form.fields) do
    if key ~= "__order" then
      truthy(own[key], spec.key .. " lays out a field the form has: " .. key)
      truthy(field.state == nil or field.state == "more" or field.state == "off", spec.key .. "." .. key .. " has a state the host knows")
      truthy(key ~= "name" or field.state == nil, spec.key .. " never puts the name away")
    end
  end
  eq(form.fields.category.state, "more", spec.key .. " folds the category away")
  eq(form.fields.tags.state, "more", spec.key .. " folds the tags away")
  local others = (spec.key == "memory" or spec.key == "photo") and "Who else" or nil
  eq(form.fields.groups.state, not others and "more" or nil, spec.key .. " folds the groups away, unless they are the people it is about")
  if others then truthy(form.fields.groups.label:find(others, 1, true), spec.key .. " says what they are") end
  if spec.kind == "group" then eq(form.fields.url.state, "off", spec.key .. " asks for no link of its own") end
  if spec.kind == "note" then
    local dated = spec.key == "itinerary" or spec.key == "visit_log"
    eq(form.fields.startDate and form.fields.startDate.state, not dated and "off" or nil, spec.key .. " start date")
  end

  -- What no field names is kept, and folded away. The schema never forbids it.
  eq(schema["x-form"].extra, "more", spec.key .. " folds away what it does not know")
  eq(schema.additionalProperties, nil, spec.key .. " keeps what it does not know")
  eq(schema.required, nil, spec.key .. " requires nothing")
  local groups, used = {}, {}
  for _, group in ipairs(schema["x-form"].groups or {}) do
    truthy(group.title and group.title ~= "", spec.key .. " group " .. group.key .. " has a title")
    eq(group.open, nil, spec.key .. " group " .. group.key .. " is closed")
    groups[group.key] = true
  end
  local half = 0
  local function halves(where) eq(half % 2, 0, spec.key .. ": two halves make a line, before " .. where) half = 0 end
  local last
  for _, f in ipairs(spec.fields) do
    local node, at = schema.properties[f.key], spec.key .. "." .. f.key
    local form_bits = node["x-form"] or {}
    -- Whatever says that the hub fills it in cannot be typed into, and the other way round.
    local says = ((f.description or ""):lower():find("filled in by the hub", 1, true) or (f.description or ""):find("The hub fills it in", 1, true)) ~= nil
    if says then truthy(f.by_hub or f.internal, at .. " is the hub's") end
    eq(node.readOnly, f.by_hub and true or nil, at .. " is read only when it is the hub's")
    eq(form_bits.hidden, f.internal and true or nil, at .. " is not shown when it means nothing to anybody")
    if f.by_hub then eq(form_bits.group, "hub", at .. " stands with what the hub filled in") end
    if form_bits.group then truthy(groups[form_bits.group], at .. " is in a group that is there: " .. form_bits.group) used[form_bits.group] = true end
    if f.editor then eq(node["x-editor"], "plugin:family-hub:" .. f.editor, at .. " has its control") end
    if not f.internal then
      if last ~= (form_bits.group or "") then halves(at) end
      last = form_bits.group or ""
      if form_bits.width == "half" then half = half + 1 else halves(at) end
    end
  end
  halves("the end")
  for key in pairs(groups) do truthy(used[key], spec.key .. " group " .. key .. " has a field") end
  -- A group's fields stand together: the form draws them behind the others anyway.
  local seen, before = {}, nil
  for _, f in ipairs(spec.fields) do
    local group = not f.internal and ((schema.properties[f.key]["x-form"] or {}).group or "") or nil
    if group and group ~= before then
      truthy(not seen[group], spec.key .. "." .. f.key .. ": the fields of group '" .. group .. "' stand together")
      seen[group], before = true, group
    end
  end
end

-- A to-do asks for what matters first.
do
  local todo = schema_of("todo")
  local first = {}
  for _, key in ipairs(todo.properties.__order) do
    local bits = todo.properties[key]["x-form"] or {}
    if not bits.group and not bits.hidden then first[#first + 1] = key end
  end
  eq(table.concat(first, " "), "due time status repeats repeats_until with", "the fields of a to-do that are open")
  eq(form_of("todo").fields.owner.label, "Who does it", "the owner of a to-do")
  eq(form_of("event").fields.owner.label, "Who it is about", "the owner of an event")
  eq(form_of("gift_idea").fields.owner.label, "For whom", "the owner of a gift idea")
  eq(form_of("id_document").fields.owner.label, "Holder", "the owner of a document")
  eq(todo.properties.skips.maxLength, nil, "the days it is left out have no limit")
end

-- The section config keeps what it had.
eq(P.decode(FH.schema.section_config(FH.carrier.person), true).relations.state, "off", "relations stay off")
-- Building does not change the spec, or a second setup would write something else.
eq(FH.schema.section_config(FH.carrier.todo), FH.schema.section_config(FH.carrier.todo), "the same text each time")
eq(FH.carrier.todo.section_config.form, nil, "and the spec is left alone")

H.finish()
