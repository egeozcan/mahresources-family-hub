-- Structure tests for the taxonomy, the schema builder, the rules and the CSS
-- builder. Loads the built plugin.lua with a stub `mah`.
local H = dofile("tests/lua/harness.lua")
local P = dofile("tests/lua/jsonparse.lua")
H.load_plugin()

local eq, truthy = H.eq, H.truthy

-- Carriers --------------------------------------------------------------------
eq(#FH.carriers, 25, "25 carriers")
local counts = { group = 0, note = 0, resource = 0 }
local seen_keys, seen_names = {}, {}
for _, spec in ipairs(FH.carriers) do
  counts[spec.kind] = counts[spec.kind] + 1
  eq(seen_keys[spec.key], nil, "unique key " .. spec.key)
  seen_keys[spec.key] = true
  eq(seen_names[spec.kind .. spec.name], nil, "unique name " .. spec.name)
  seen_names[spec.kind .. spec.name] = true
  truthy(spec.key:match("^[a-z][a-z0-9_]*$"), "snake_case key " .. spec.key)
  eq(FH.carrier[spec.key], spec, "FH.carrier lookup " .. spec.key)
  truthy(spec.plural and spec.emoji and spec.family and spec.description, "spec fields of " .. spec.key)
  truthy(FH.util.contains({ "people", "household", "admin", "plans" }, spec.family), "family of " .. spec.key)
end
eq(counts.group, 8, "8 group categories")
eq(counts.note, 10, "10 note types")
eq(counts.resource, 7, "7 resource categories")

local expected_names = {
  "Person", "Residence", "Vehicle", "Contract", "Institution", "Trip", "Event", "Project",
  "To-do", "Week Plan", "Recipe", "Checklist", "Shopping List", "Itinerary", "House Manual", "Visit Log", "Memory", "Gift Idea",
  "ID Document", "Receipt", "Contract Document", "Medical Record", "Manual", "Keepsake", "Photo",
}
for i, name in ipairs(expected_names) do eq(FH.carriers[i].name, name, "carrier order " .. i) end

-- Shareable note types: exactly the five the plan names.
local shareable = {}
for _, spec in ipairs(FH.carriers) do
  if spec.kind == "note" and spec.shareable then shareable[#shareable + 1] = spec.key end
end
table.sort(shareable)
eq(table.concat(shareable, ","), "checklist,house_manual,itinerary,memory,recipe", "shareable note types")

-- Schemas ---------------------------------------------------------------------
local function walk_fields(fields, fn)
  for _, f in ipairs(fields) do
    fn(f)
    if f.fields then walk_fields(f.fields, fn) end
  end
end

for _, spec in ipairs(FH.carriers) do
  local text = FH.schema.build(spec)
  local schema = P.decode(text, true)
  eq(schema.type, "object", spec.key .. " schema is an object")
  -- property order is field order
  local want = {}
  for _, f in ipairs(spec.fields) do want[#want + 1] = f.key end
  eq(table.concat(schema.properties.__order, ","), table.concat(want, ","), spec.key .. " property order")
  walk_fields(spec.fields, function(f)
    truthy(f.label and f.label ~= "", spec.key .. "." .. f.key .. " has a label")
    truthy(f.key:match("^[a-z][a-z0-9_]*$"), spec.key .. "." .. f.key .. " snake_case")
    truthy(f.format, spec.key .. "." .. f.key .. " has a derived format")
  end)
  for _, f in ipairs(spec.fields) do
    local node = schema.properties[f.key]
    eq(node.title, f.label, spec.key .. "." .. f.key .. " title")
    if f.type == "date" then
      eq(node.type, "string", spec.key .. "." .. f.key .. " date type")
      eq(node.format, "date", spec.key .. "." .. f.key .. " date format")
    elseif f.type == "enum" then
      truthy(#node.oneOf >= 2, spec.key .. "." .. f.key .. " labeled enum")
      for _, o in ipairs(node.oneOf) do
        truthy(o.const:match("^[a-z][a-z0-9_]*$"), spec.key .. "." .. f.key .. "=" .. o.const .. " machine value")
        truthy(o.title and o.title ~= "", spec.key .. "." .. f.key .. "=" .. o.const .. " title")
      end
    elseif f.money then
      eq(node.type, "number", spec.key .. "." .. f.key .. " money type")
      eq(node.minimum, 0, spec.key .. "." .. f.key .. " money minimum")
      eq(node.description:find("EUR", 1, true) ~= nil, true, spec.key .. "." .. f.key .. " names the currency")
    elseif f.type == "uri" then
      eq(node.format, "uri", spec.key .. "." .. f.key .. " uri")
    elseif f.type == "email" then
      eq(node.format, "email", spec.key .. "." .. f.key .. " email")
    end
  end
end

-- Spot checks the plan names.
do
  local person = P.decode(FH.schema.build(FH.carrier.person), true)
  eq(person.properties.emoji.maxLength, 16, "Person emoji maxLength")
  eq(person.properties.health.type, "object", "Person health is a nested object")
  eq(person.properties.health.properties.__order[1], "allergies", "health fieldset order")
  eq(person.properties.sizes.properties.shoe.title, "Shoe size", "sizes fieldset")
  local residence = P.decode(FH.schema.build(FH.carrier.residence), true)
  eq(residence.properties.trash_days.type, "array", "trash_days is an array")
  eq(residence.properties.trash_days.uniqueItems, true, "trash_days is unique")
  eq(#residence.properties.trash_days.items.oneOf, 7, "seven weekdays")
  local trip = P.decode(FH.schema.build(FH.carrier.trip), true)
  eq(trip.properties.bookings.items.properties.__order[2], "code", "bookings item fields")
  local contract = P.decode(FH.schema.build(FH.carrier.contract), true)
  eq(contract.properties.status.oneOf[1]["x-color"] ~= nil, true, "status pills carry colors")
  eq(contract.properties.cancel_by.format, "date", "cancel_by is a date")
  eq(contract.properties.portal_url.format, "uri", "portal_url is a uri")
  local recipe = P.decode(FH.schema.build(FH.carrier.recipe), true)
  eq(recipe.properties.rating.minimum, 1, "rating minimum")
  eq(recipe.properties.rating.maximum, 5, "rating maximum")
  eq(recipe.properties.servings.type, "integer", "servings is an integer")
end

-- Section configs are valid JSON objects.
for _, spec in ipairs(FH.carriers) do
  local text = FH.schema.section_config(spec)
  local decoded = P.decode(text, true)
  eq(decoded.metaJson, false, spec.key .. " hides the raw meta JSON")
end
-- A group carrier whose footer renders [relations] switches the native panel off.
for _, spec in ipairs(FH.carriers) do
  local relations = P.decode(FH.schema.section_config(spec)).relations
  if spec.kind == "group" then
    eq(relations and relations.state, "off", spec.key .. " turns the native relations panel off")
  else
    eq(relations, nil, spec.key .. " keeps the native relations")
  end
end

-- Sensitive and card-safe fields: nothing sensitive is ever card-safe.
for _, spec in ipairs(FH.carriers) do
  walk_fields(spec.fields, function(f)
    if f.sensitive then eq(f.card, nil, spec.key .. "." .. f.key .. " is sensitive and not card-safe") end
  end)
  for _, f in ipairs(FH.carrier_card_fields(spec)) do
    truthy(not f.sensitive, spec.key .. "." .. f.key .. " card field is not sensitive")
  end
end

local function field_at(path)
  local key, rest = path:match("^([^.]+)%.(.+)$")
  local fields = FH.carrier[key].fields
  local f
  for part in rest:gmatch("[^.]+") do
    f = nil
    for _, candidate in ipairs(fields) do
      if candidate.key == part then f = candidate end
    end
    if not f then return nil end
    fields = f.fields or {}
  end
  return f
end
for _, path in ipairs({
  "person.health", "person.health.insurance_number", "person.health.blood_type", "person.health.allergies",
  "id_document.number", "contract.customer_number", "vehicle.vin", "residence.electricity_meter",
  "residence.gas_meter", "residence.water_meter", "institution.client_number", "trip.bookings.code",
}) do
  local f = field_at(path)
  truthy(f and f.sensitive, "sensitive: " .. path)
end

-- JSON encoder ----------------------------------------------------------------
eq(FH.json.encode({ a = 1, b = { "x", "y" } }), '{"a":1,"b":["x","y"]}', "plain tables sort keys")
eq(FH.json.encode("tab\there \"q\" \\ \n"), '"tab\\there \\"q\\" \\\\ \\n"', "string escapes")
eq(FH.json.encode(0.5), "0.5", "fraction")
eq(FH.json.encode(3), "3", "integer")
eq(FH.json.encode(true), "true", "boolean")
eq(FH.json.encode(FH.json.array({})), "[]", "explicit empty array")
local o = FH.json.object()
FH.json.set(o, "z", 1)
FH.json.set(o, "a", 2)
FH.json.set(o, "skip", nil)
eq(FH.json.encode(o), '{"z":1,"a":2}', "ordered object keeps insertion order")

-- Rules -----------------------------------------------------------------------
local tax = { groups = {}, notes = {}, resources = {} }
local next_id = 10
for _, spec in ipairs(FH.carriers) do
  local bucket = ({ group = "groups", note = "notes", resource = "resources" })[spec.kind]
  tax[bucket][spec.key] = next_id
  next_id = next_id + 1
end
local contract_id = tax.groups.contract

local r = FH.rules.get("contract_cancel_by")
eq(FH.rules.coming_up_query(r, tax, "2026-12-20"),
  'type = group AND category = ' .. contract_id .. ' AND (meta.status IS NULL OR meta.status = "" OR meta.status = "active")'
    .. ' AND meta.cancel_by != "" AND meta.cancel_by >= "2026-12-20" AND meta.cancel_by < "2027-02-18"'
    .. ' ORDER BY meta.cancel_by ASC',
  "contract coming-up query")
eq(FH.rules.overdue_query(r, tax, "2026-12-20"),
  'type = group AND category = ' .. contract_id .. ' AND (meta.status IS NULL OR meta.status = "" OR meta.status = "active")'
    .. ' AND meta.cancel_by != "" AND meta.cancel_by >= "2026-11-20" AND meta.cancel_by < "2026-12-20"'
    .. ' ORDER BY meta.cancel_by ASC',
  "contract overdue query reaches back 30 days")
eq(FH.rules.all_query(r, tax),
  'type = group AND category = ' .. contract_id .. ' AND (meta.status IS NULL OR meta.status = "" OR meta.status = "active")'
    .. ' AND meta.cancel_by != "" ORDER BY meta.cancel_by ASC',
  "contract saved query text")
eq(FH.rules.overdue_query(FH.rules.get("vehicle_inspection"), tax, "2026-12-20"),
  'type = group AND category = ' .. tax.groups.vehicle .. ' AND meta.next_inspection != "" AND meta.next_inspection < "2026-12-20" ORDER BY meta.next_inspection ASC',
  "vehicle overdue has no lower bound")
eq(FH.rules.coming_up_query(FH.rules.get("itinerary_start"), tax, "2026-12-20"),
  'type = note AND noteType = ' .. tax.notes.itinerary .. ' AND startDate >= "2026-12-20" AND startDate < "2027-02-18" ORDER BY startDate ASC',
  "itinerary uses the native start date")
eq(FH.rules.coming_up_query(FH.rules.get("id_expiry"), tax, "2026-12-20"),
  'type = resource AND category = ' .. tax.resources.id_document .. ' AND meta.expires_on != "" AND meta.expires_on >= "2026-12-20" AND meta.expires_on < "2027-06-18" ORDER BY meta.expires_on ASC',
  "ID documents use a 180 day window")
eq(FH.rules.overdue_query(FH.rules.get("trip_start"), tax, "2026-12-20"), nil, "no attention, no overdue query")
eq(FH.rules.window_query(r, {}, "2026-12-20", "2027-01-01"), nil, "no query before setup")
eq(FH.rules.fetch_all_query(FH.rules.get("person_birthday"), tax),
  "type = group AND category = " .. tax.groups.person .. " ORDER BY name ASC", "birthdays are fetched whole")
eq(select(2, pcall(FH.rules.window_query, r, tax, '2026-12-20" OR 1=1 --', "2027-01-01")) ~= nil, true, "a bad window literal raises")

-- Every rule's carrier exists, and every date field exists on its carrier.
for _, rule in ipairs(FH.RULES) do
  local spec = FH.carrier[rule.carrier]
  truthy(spec, "rule " .. rule.id .. " has a carrier")
  if rule.source == "meta" then
    local f = FH.carrier_field(spec, rule.field)
    truthy(f and f.type == "date", "rule " .. rule.id .. " reads a date field")
  else
    eq(spec.kind, "note", "start_date rules belong to notes: " .. rule.id)
  end
end

-- Saved queries: 9, no params, one entity type each.
eq(#FH.SAVED_QUERIES, 9, "9 saved queries")
for _, def in ipairs(FH.SAVED_QUERIES) do
  local text = FH.rules.saved_text(def, tax)
  truthy(text, "saved query text " .. def.key)
  eq(text:find("$", 1, true), nil, "no params in " .. def.key)
  truthy(text:match("^type = (%a+)"), "one entity type in " .. def.key)
  truthy(FH.rules.saved_name(def):match("^Family: "), "prefix on " .. def.key)
  truthy(def.description and def.description ~= "", "description on " .. def.key)
end
eq(FH.rules.saved_text(FH.SAVED_QUERIES[8], tax), 'type = note AND tags = "to-file" ORDER BY created DESC', "to-file notes")

-- CSS ---------------------------------------------------------------------------
local css = FH.css.build(FH.carrier.person)
truthy(css:find("family-hub:css:v1", 1, true), "css marker")
truthy(css:find(":root{", 1, true), "css variables")
truthy(css:find("forced-colors", 1, true), "forced-colors block")
eq(css:find("prefers-color-scheme", 1, true), nil, "no dark mode block")
eq(css:find("url(", 1, true), nil, "no url()")
eq(css:find("@import", 1, true), nil, "no @import")
local share = FH.css.share(FH.carrier.recipe)
truthy(share:find(".fh-share .fh-card,.fh-share.fh-card{", 1, true), "share css matches wrapper and descendants")
truthy(share:find(".fh-share{--fh-ink", 1, true), "share css declares the variables on the wrapper")
eq(share:find(":root", 1, true), nil, "share css does not touch :root")
-- braces balance
local function balanced(text)
  local depth = 0
  for c in text:gmatch("[{}]") do depth = depth + (c == "{" and 1 or -1); if depth < 0 then return false end end
  return depth == 0
end
truthy(balanced(css), "css braces balance")
truthy(balanced(share), "share css braces balance")

-- Core lookups ------------------------------------------------------------------
eq(FH.core.carrier_id(tax, "contract"), contract_id, "carrier_id")
eq(FH.core.carrier_id(tax, "nope"), nil, "carrier_id of an unknown key")
eq(FH.core.new_url(FH.carrier.contract, 5), "/group/new?CategoryId=5", "new url, group")
eq(FH.core.new_url(FH.carrier.recipe, 5), "/note/new?NoteTypeId=5", "new url, note")
eq(FH.core.new_url(FH.carrier.receipt, 5), "/resource/new?ResourceCategoryId=5", "new url, resource")
eq(FH.core.list_url(FH.carrier.contract, 5), "/groups?Categories=5", "list url, group")
eq(FH.core.is_admin({}), true, "no principal is an admin (auth off)")
eq(FH.core.is_admin({ principal = { isAdmin = false } }), false, "editor is not an admin")
eq(FH.core.is_admin({ principal = { isAdmin = true } }), true, "admin")
eq(FH.util.url_encode('a b&"c"'), "a%20b%26%22c%22", "url_encode")

H.finish()
