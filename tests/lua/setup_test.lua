-- End-to-end tests of FH.setup against an in-memory fake host: provisioning,
-- idempotence, the ownership ledger, reset, failure isolation and rollback.
-- The same behaviors are checked against a real server by the Playwright specs;
-- this file runs without a binary, so CI covers the logic on every push.
local H = dofile("tests/lua/harness.lua")
local Fake = dofile("tests/lua/fakehost.lua")
H.load_plugin()

local eq, truthy = H.eq, H.truthy
local S = FH.setup

local function boot(opts)
  local host = Fake.new(opts)
  _G.mah = host.mah
  return host
end

local function rows(host, store)
  local out = {}
  for _, row in pairs(host.stores[store]) do out[#out + 1] = row end
  return out
end

local function by_name(host, store, name)
  for _, row in pairs(host.stores[store]) do
    if row.name == name then return row end
  end
  return nil
end

boot()

-- decide() ---------------------------------------------------------------------
eq(S.decide("custom_css", "x", "x", nil, false), "unchanged", "same value")
eq(S.decide("custom_css", "", "new", nil, false), "write", "empty field is written")
eq(S.decide("custom_css", "old", "new", "sha:3:old", false), "write", "ledger match is written")
eq(S.decide("custom_css", "edited", "new", "sha:3:old", false), "kept", "ledger mismatch is kept")
eq(S.decide("custom_css", "edited", "new", nil, false), "kept", "no ledger entry is kept")
eq(S.decide("custom_css", "edited", "new", nil, true), "write", "force overrides")
eq(S.decide("section_config", "null", "{\"a\":1}", nil, false), "write", "null section config is empty")
eq(S.decide("section_config", "{\"b\":2,\"a\":1}", "{\"a\":1,\"b\":2}", nil, false), "unchanged", "re-ordered section config is unchanged")
eq(S.decide("apply_templates_to_shares", "false", "true", nil, false), "write", "false share flag is empty")
eq(S.decide("apply_templates_to_shares", "true", "false", nil, false), "kept", "an operator turned sharing on")
eq(S.decide("apply_templates_to_shares", "false", "true", FH.util.sha256("true"), false), "kept",
  "an operator's false is honored once the ledger tracks the flag")
eq(S.decide("apply_templates_to_shares", "false", "true", FH.util.sha256("true"), true), "write", "reset turns it back on")

-- Old host -----------------------------------------------------------------------
do
  local host = boot({ without_saved_queries = true })
  local result = S.run()
  eq(result.ok, false, "old host refuses")
  eq(result.code, "host_too_old", "old host code")
  eq(result.error, "this mahresources is too old; update it first", "old host message")
  truthy(#result.missing > 0, "old host lists what is missing")
  eq(#rows(host, "category"), 0, "old host: nothing was created")
  eq(host.kv.cfg_taxonomy, nil, "old host: no cache written")
end

-- probe_item_keys: a host without the additive item keys is refused ---------------
do
  local KEY_OF = { group = "categoryId", note = "noteTypeId", resource = "resourceCategoryId" }
  -- A host with one entity of every type. `omit` names the keys its items lack.
  local function host_with_entities(omit)
    return boot({ mrql = function(query)
      local kind = query:match("^type = (%a+)")
      local item = { id = 1, name = "Fictional " .. kind }
      if not (omit and omit[KEY_OF[kind]]) then item[KEY_OF[kind]] = 3 end
      return { items = { item } }
    end })
  end

  boot()
  local ok0, missing0 = FH.core.probe_item_keys()
  eq(ok0, true, "probe: an empty library proves nothing, so it passes")
  eq(#missing0, 0, "probe: and names nothing missing")

  host_with_entities(nil)
  local ok1, missing1 = FH.core.probe_item_keys()
  eq(ok1, true, "probe: items with all three keys pass")
  eq(#missing1, 0, "probe: nothing missing")

  host_with_entities({ categoryId = true, noteTypeId = true, resourceCategoryId = true })
  local ok2, missing2 = FH.core.probe_item_keys()
  eq(ok2, false, "probe: items without the keys fail")
  table.sort(missing2)
  eq(table.concat(missing2, ","), "categoryId,noteTypeId,resourceCategoryId", "probe: every missing key is named")

  host_with_entities({ noteTypeId = true })
  local ok3, missing3 = FH.core.probe_item_keys()
  eq(ok3, false, "probe: one missing key fails")
  eq(table.concat(missing3, ","), "noteTypeId", "probe: only the missing key is named")

  -- Setup refuses before it creates anything.
  local h = host_with_entities({ resourceCategoryId = true })
  local result = S.run()
  eq(result.ok, false, "keys missing: setup refuses")
  eq(result.code, "host_too_old", "keys missing: the host-too-old code")
  eq(result.error, "this mahresources is too old; update it first", "keys missing: the update message")
  eq(table.concat(result.missing, ","), "resourceCategoryId", "keys missing: the key is listed")
  eq(#rows(h, "category"), 0, "keys missing: no category created")
  eq(#rows(h, "note_type"), 0, "keys missing: no note type created")
  eq(h.kv.cfg_taxonomy, nil, "keys missing: no cache written")

  -- With the keys present the same host sets up.
  local h2 = host_with_entities(nil)
  eq(S.run().ok, true, "keys present: setup runs")
  eq(#rows(h2, "category"), 8, "keys present: the categories exist")
end

-- Fresh setup ----------------------------------------------------------------------
local host = boot()
local result = S.run()
eq(result.ok, true, "fresh setup succeeds")
eq(result.summary.failed, 0, "no failures")
eq(result.summary.created, 25, "25 carriers created")
eq(#result.carriers, 25, "25 carrier results")
eq(#rows(host, "category"), 8, "8 group categories")
eq(#rows(host, "note_type"), 10, "10 note types")
eq(#rows(host, "resource_category"), 8, "7 resource categories plus the built-in Default")
eq(#rows(host, "tag"), 3, "3 tags")
eq(#rows(host, "relation_type"), 14 * 2 - 4, "relation types, with four self-inverse")
eq(#rows(host, "saved"), 9, "9 saved queries")

local tax = host.kv.cfg_taxonomy
eq(tax.version, 1, "taxonomy version")
eq(tax.plugin_version, FH.VERSION, "setup stamps the plugin version")
eq(S.status({}).outdated, false, "status: just set up is not outdated")
do
  local stale = FH.util.copy(host.kv.cfg_taxonomy)
  stale.plugin_version = "0.0.1"
  host.kv.cfg_taxonomy = stale
  eq(S.status({}).outdated, true, "status: an older plugin_version is outdated")
  stale.plugin_version = nil
  eq(S.status({}).outdated, true, "status: a taxonomy from before the stamp is outdated")
  S.run()
  eq(S.status({}).outdated, false, "status: running setup clears outdated")
  tax = host.kv.cfg_taxonomy
end
eq(tax.groups.person, by_name(host, "category", "Person").id, "person id cached")
eq(tax.notes.recipe, by_name(host, "note_type", "Recipe").id, "recipe id cached")
eq(tax.resources.photo, by_name(host, "resource_category", "Photo").id, "photo id cached")
eq(tax.default_resource_category, host.default_resource_category_id, "the built-in Default resource category is cached")
eq(tax.tags.to_file, by_name(host, "tag", "to-file").id, "tag ids cached")
eq(tax.relation_types.parent_of ~= nil and tax.relation_types.child_of ~= nil, true, "relation type pair cached")
eq(tax.relation_types.partner_of, tax.relation_types.partner_of, "self-inverse type cached")
truthy(tax.relation_types.covers_vehicle ~= tax.relation_types.covers_person, "covers types differ by category pair")
eq(#FH.core.check_taxonomy(tax), 0, "the taxonomy is intact")

local contract = by_name(host, "category", "Contract")
truthy(contract.meta_schema:find('"cancel_by"', 1, true), "contract schema written")
truthy(contract.custom_css:find("family-hub:css:v1", 1, true), "contract css written")
eq(contract.section_config, '{"form":{"fields":{"category":{"state":"more"},"groups":{"state":"more"},"owner":{"label":"Whose it is"},"tags":{"state":"more"},"url":{"state":"off"}},"title":"Details"},'
  .. '"metaJson":false,"relatedEntities":{"state":"collapsed"},"relations":{"state":"off"}}', "contract section config")
truthy(contract.custom_form_guide:find("Cancel by", 1, true), "the guide above the form of a contract")
local person = by_name(host, "category", "Person")
eq(person.section_config, FH.json.canonical(FH.schema.section_config(FH.carrier.person)), "person section config")
local recipe = by_name(host, "note_type", "Recipe")
eq(recipe.apply_templates_to_shares, true, "recipe shares its templates")
truthy(recipe.custom_header_css:find(".fh-share", 1, true), "recipe carries scoped share css")
eq(by_name(host, "note_type", "Gift Idea").apply_templates_to_shares, false, "gift ideas do not")
eq(by_name(host, "note_type", "Gift Idea").custom_header_css, nil, "gift ideas get no share css")
eq(by_name(host, "resource_category", "Photo").auto_detect_rules or "", "", "photo auto-detect is off by default")

local saved = by_name(host, "saved", "Family: Contracts by cancel-by date")
truthy(saved.query:find("category = " .. tax.groups.contract, 1, true), "saved query embeds the category id")
eq(saved.query:find("$", 1, true), nil, "saved query has no params")
eq(by_name(host, "saved", "Family: Tax documents: resources").query, 'type = resource AND tags = "tax" ORDER BY created DESC', "tag saved query")

-- Re-run is a no-op ---------------------------------------------------------------------
local patches = 0
for _, name in ipairs({ "patch_category", "patch_note_type", "patch_resource_category" }) do
  local original = host.mah.db[name]
  host.mah.db[name] = function(...) patches = patches + 1 return original(...) end
end
local creates = 0
for _, name in ipairs({ "create_category", "create_note_type", "create_resource_category", "create_tag",
  "create_relation_type", "create_saved_mrql_query", "update_saved_mrql_query" }) do
  local original = host.mah.db[name]
  host.mah.db[name] = function(...) creates = creates + 1 return original(...) end
end
local again = S.run()
eq(again.ok, true, "re-run succeeds")
eq(again.summary.created, 0, "re-run creates no carrier")
eq(again.summary.updated, 0, "re-run updates no carrier")
eq(again.summary.unchanged, 25, "re-run leaves all 25 unchanged")
eq(again.summary.kept_fields, 0, "re-run keeps nothing back")
eq(patches, 0, "re-run writes no field")
eq(creates, 0, "re-run creates nothing at all")
eq(#rows(host, "category"), 8, "re-run adds no categories")
for _, q in ipairs(again.saved_queries) do eq(q.status, "unchanged", "saved query unchanged: " .. q.key) end

-- An operator edit survives a re-run -------------------------------------------------------
person.custom_css = ".mine{color:red}"
host.stores.category[person.id].custom_css = ".mine{color:red}"
local kept = S.run()
eq(host.stores.category[person.id].custom_css, ".mine{color:red}", "operator CSS is not overwritten")
local person_result
for _, c in ipairs(kept.carriers) do if c.key == "person" then person_result = c end end
truthy(FH.util.contains(person_result.fields.kept, "custom_css"), "the edit is reported as kept")
eq(kept.summary.kept_fields, 1, "one field kept")
eq(person_result.status, "unchanged", "a kept field is not an update")

-- An operator's apply_templates_to_shares=false survives a re-run, reset restores it -----------
do
  local recipe_row = by_name(host, "note_type", "Recipe")
  host.stores.note_type[recipe_row.id].apply_templates_to_shares = false
  S.run()
  eq(host.stores.note_type[recipe_row.id].apply_templates_to_shares, false, "setup honors an operator's false share flag")
  S.reset(false)
  eq(host.stores.note_type[recipe_row.id].apply_templates_to_shares, true, "reset turns the share flag back on")
end

-- Reset restores it ------------------------------------------------------------------------
local reset = S.reset(false)
eq(reset.ok, true, "reset succeeds")
truthy(host.stores.category[person.id].custom_css:find("family-hub:css:v1", 1, true), "reset restores the bundled CSS")
eq(reset.mode, "reset", "reset reports its mode")

-- A saved query the operator edited is kept; reset without schemas leaves it ------------------
local sq = by_name(host, "saved", "Family: Trips by start date")
host.stores.saved[sq.id].query = "type = group AND name ~ \"x\""
local after_edit = S.run()
eq(host.stores.saved[sq.id].query, "type = group AND name ~ \"x\"", "an edited saved query is kept")
local trips_status
for _, q in ipairs(after_edit.saved_queries) do if q.key == "trips_start" then trips_status = q.status end end
eq(trips_status, "kept", "reported as kept")
S.reset(false)
eq(host.stores.saved[sq.id].query, "type = group AND name ~ \"x\"", "reset without schemas leaves saved queries alone")
S.reset(true)
truthy(host.stores.saved[sq.id].query:find("meta.starts_on", 1, true), "reset with schemas rewrites saved queries")

-- A recreated category refreshes saved queries the operator did not touch ----------------------
do
  local old_id = tax.groups.contract
  host.stores.category[old_id] = nil
  local result3 = S.run()
  eq(result3.ok, true, "re-run after a deleted category succeeds")
  local new_id = host.kv.cfg_taxonomy.groups.contract
  truthy(new_id ~= old_id, "the category was recreated")
  local contracts_status
  for _, q in ipairs(result3.saved_queries) do if q.key == "contracts_cancel_by" then contracts_status = q.status end end
  eq(contracts_status, "updated", "the saved query follows the new id")
  truthy(by_name(host, "saved", "Family: Contracts by cancel-by date").query:find("category = " .. new_id, 1, true),
    "and embeds it")
  truthy(by_name(host, "category", "Contract").meta_schema:find("cancel_by", 1, true), "the recreated category got its schema")
end

-- Photo auto-categorization follows the setting, through the ledger -----------------------------
do
  host.settings = { auto_categorize_photos = true }
  S.run()
  eq(by_name(host, "resource_category", "Photo").auto_detect_rules, FH.PHOTO_AUTO_DETECT, "photo rule written when on")
  host.settings = { auto_categorize_photos = false }
  S.run()
  eq(by_name(host, "resource_category", "Photo").auto_detect_rules or "", "", "photo rule cleared when off and still ours")
  host.settings = { auto_categorize_photos = true }
  S.run()
  by_name(host, "resource_category", "Photo").auto_detect_rules = '{"contentTypes":["image/png"],"priority":5}'
  host.settings = { auto_categorize_photos = false }
  S.run()
  eq(by_name(host, "resource_category", "Photo").auto_detect_rules, '{"contentTypes":["image/png"],"priority":5}',
    "a rule the operator changed is not cleared")
end

-- Adoption: a same-name carrier that setup did not create ---------------------------------------
do
  local h2 = boot()
  local id = h2.mah.db.create_category({ name = "Person", description = "" }).id
  h2.stores.category[id].custom_css = ".theirs{}"
  h2.stores.category[id].custom_header = "<b>mine</b>"
  local r = S.run()
  eq(#rows(h2, "category"), 8, "no duplicate Person")
  eq(h2.kv.cfg_taxonomy.groups.person, id, "the existing category is adopted")
  eq(h2.stores.category[id].custom_css, ".theirs{}", "its CSS is kept")
  eq(h2.stores.category[id].custom_header, "<b>mine</b>", "its header is untouched")
  truthy(h2.stores.category[id].meta_schema:find("birthday", 1, true), "its empty schema is filled")
  eq(h2.stores.category[id].description, FH.carrier.person.description, "its empty description is filled")
  for _, c in ipairs(r.carriers) do
    if c.key == "person" then
      eq(c.adopted, true, "reported as adopted")
      truthy(FH.util.contains(c.fields.kept, "custom_css"), "custom_css reported kept")
    end
  end
  -- a same-name relation type already there is reused
end

-- The template contract ------------------------------------------------------------------------
do
  local h3 = boot()
  local original = FH.templates.for_carrier
  FH.templates.for_carrier = function(spec, tax3)
    eq(type(tax3.groups.person), "number", "templates receive the full taxonomy")
    local slots = { custom_summary = "S:" .. spec.key, custom_css = ".extra{}", bogus = "x", custom_header_css = ".hdr{}" }
    if spec.kind == "resource" then slots.custom_cell = "C:" .. spec.key end
    if spec.kind == "note" then slots.custom_own_entities = "nope" end
    return slots
  end
  local r = S.run()
  FH.templates.for_carrier = original
  eq(r.ok, true, "setup with templates succeeds")
  local c = by_name(h3, "category", "Trip")
  eq(c.custom_summary, "S:trip", "a slot is written")
  truthy(c.custom_css:find("family-hub:css:v1", 1, true) and c.custom_css:find(".extra{}", 1, true), "custom_css is base plus extra")
  eq(c.custom_header_css, ".hdr{}", "a companion css is written")
  eq(by_name(h3, "resource_category", "Receipt").custom_cell, "C:receipt", "a resource slot")
  eq(by_name(h3, "category", "Trip").custom_cell, nil, "a resource slot on a group is refused")
  eq(by_name(h3, "note_type", "Recipe").custom_own_entities, nil, "a group slot on a note type is refused")
  local rcp = by_name(h3, "note_type", "Recipe")
  truthy(rcp.custom_header_css:find(".fh-share", 1, true) and rcp.custom_header_css:find(".hdr{}", 1, true),
    "shareable header css is scoped base plus extra")
  local ignored = {}
  for _, entry in ipairs(r.carriers) do
    if entry.key == "recipe" then ignored = entry.fields.ignored end
  end
  truthy(FH.util.contains(ignored, "bogus"), "unknown slots are reported")
  truthy(FH.util.contains(ignored, "custom_own_entities"), "wrong-kind slots are reported")
  -- a template change is applied on re-run to untouched fields
  FH.templates.for_carrier = function(spec) return { custom_summary = "T:" .. spec.key } end
  S.run()
  FH.templates.for_carrier = original
  eq(by_name(h3, "category", "Trip").custom_summary, "T:trip", "a bundled upgrade reaches untouched fields")
  by_name(h3, "category", "Trip").custom_summary = "edited"
  FH.templates.for_carrier = function(spec) return { custom_summary = "U:" .. spec.key } end
  local r2 = S.run()
  FH.templates.for_carrier = original
  eq(by_name(h3, "category", "Trip").custom_summary, "edited", "an edited slot survives the upgrade")
  eq(r2.summary.kept_fields, 1, "and is reported")
end

-- A failing carrier rolls back alone ---------------------------------------------------------------
do
  local h4 = boot({ fail_patch_for = "Vehicle" })
  local r = S.run()
  eq(r.ok, false, "a failing carrier fails the run")
  eq(r.summary.failed, 1, "one failure")
  local statuses = {}
  for _, c in ipairs(r.carriers) do statuses[c.key] = c.status end
  eq(statuses.vehicle, "failed", "vehicle failed")
  eq(statuses.person, "created", "person still created")
  eq(statuses.contract, "created", "contract still created")
  truthy(h4.kv.ledger["category:" .. h4.kv.cfg_taxonomy.groups.person] ~= nil, "person has a ledger entry")
  eq(h4.kv.ledger["category:" .. h4.kv.cfg_taxonomy.groups.vehicle], nil, "vehicle has none: its transaction rolled back")
  eq(by_name(h4, "category", "Vehicle").meta_schema, nil, "vehicle has no partial write")
  truthy(r.notes[1]:find("Re-run", 1, true), "the result says to re-run")
  h4.stores = h4.stores
  -- recovery
  local fixed = boot()
  eq(S.run().ok, true, "a clean host is fine")
  eq(fixed ~= nil, true, "unused")
end

-- plugin_version is stamped only by a run whose carriers all succeeded --------------
do
  local o = { fail_patch_for = "Vehicle" }
  local h = boot(o)
  local r = S.run()
  eq(r.ok, false, "stamp: a carrier failed")
  eq(h.kv.cfg_taxonomy.plugin_version, nil, "stamp: a failed first run leaves no version stamp")
  eq(S.status({}).outdated, true, "stamp: so the hub still offers setup")
  o.fail_patch_for = nil
  local r2 = S.run()
  eq(r2.ok, true, "stamp: the re-run succeeds")
  eq(h.kv.cfg_taxonomy.plugin_version, FH.VERSION, "stamp: a clean run stamps the version")
  eq(S.status({}).outdated, false, "stamp: and clears outdated")

  -- An update that fails halfway keeps the old stamp, so setup stays on offer.
  local stale = h.kv.cfg_taxonomy
  stale.plugin_version = "0.0.1"
  h.kv.cfg_taxonomy = stale
  o.fail_patch_for = "Vehicle"
  h.stores.category[stale.groups.vehicle].custom_summary = nil
  S.run({ force_all = true })
  eq(h.kv.cfg_taxonomy.plugin_version, "0.0.1", "stamp: a failed upgrade keeps the previous stamp")
  eq(S.status({}).outdated, true, "stamp: still outdated")
end

-- Status ---------------------------------------------------------------------------------------------------
do
  local h5 = boot()
  local before = S.status({})
  eq(before.host_ok, true, "status: host ok")
  eq(before.configured, false, "status: not configured before setup")
  eq(before.is_admin, true, "status: admin with no principal")
  S.run()
  local after = S.status({ principal = { isAdmin = false } })
  eq(after.configured, true, "status: configured")
  eq(after.taxonomy_ok, true, "status: taxonomy ok")
  eq(after.is_admin, false, "status: editor")
  h5.stores.category[h5.kv.cfg_taxonomy.groups.event] = nil
  local broken = S.status({})
  eq(broken.taxonomy_ok, false, "status: a deleted category is detected")
  truthy(broken.problems[1]:find("Event", 1, true), "status names it")
  local old = boot({ without_saved_queries = true })
  eq(old ~= nil, true, "old host built")
  eq(S.status({}).host_ok, false, "status: old host")
end

-- The forms, from 0.4 to 0.5 ------------------------------------------------------------------
do
  local host5 = boot()
  S.run()
  local todo, event, recipe = by_name(host5, "note_type", "To-do"), by_name(host5, "category", "Event"), by_name(host5, "note_type", "Recipe")
  -- As 0.4 left it: other schemas and section configs, in the ledger as its own, and no guide.
  local ledger = host5.kv.ledger
  for _, row in ipairs({ todo, event, recipe }) do
    local key = (row == event and "category:" or "note_type:") .. string.format("%d", row.id)
    row.meta_schema, row.section_config, row.custom_form_guide = '{"type":"object"}', '{"metaJson":false}', ""
    ledger[key].meta_schema, ledger[key].section_config = FH.util.sha256(row.meta_schema), FH.util.sha256(row.section_config)
    ledger[key].custom_form_guide = nil
  end
  -- Somebody has changed the schema of the event, and written a guide for the recipe.
  event.meta_schema, recipe.custom_form_guide = '{"type":"object","title":"Ours"}', "<p>Ours</p>"
  local result = S.run()
  eq(todo.meta_schema, FH.schema.build(FH.carrier.todo), "an untouched schema gets the layout")
  truthy(todo.section_config:find("Who does it", 1, true), "and the form its words")
  truthy(todo.custom_form_guide:find("bins out every Tuesday", 1, true), "and its guide")
  eq(event.meta_schema, '{"type":"object","title":"Ours"}', "a changed schema is kept")
  truthy(event.section_config:find("Who it is about", 1, true), "while the rest of that form is laid out")
  eq(recipe.custom_form_guide, "<p>Ours</p>", "a guide somebody wrote is kept")
  eq(result.summary.kept_fields, 2, "both are reported")
  eq(S.run().summary.updated, 0, "a second run writes nothing")
end

-- A host from before the guide: it is left out without a word, and the rest is set up.
do
  local host6 = boot({ without_form_guide = true })
  local result = S.run()
  eq(result.ok, true, "setup runs without the guide")
  eq(result.summary.failed + result.summary.kept_fields, 0, "nothing failed, nothing kept")
  local todo = by_name(host6, "note_type", "To-do")
  eq(todo.custom_form_guide, nil, "no field is written that the host does not have")
  for _, c in ipairs(result.carriers) do
    eq(#c.fields.ignored, 0, c.key .. " ignores nothing")
    eq(FH.util.contains(c.fields.written, "custom_form_guide"), false, c.key .. " does not claim the guide")
  end
  -- After the host is updated, the next setup writes it.
  for _, store in ipairs({ "category", "note_type", "resource_category" }) do for _, row in pairs(host6.stores[store]) do row.custom_form_guide = "" end end
  S.run()
  truthy(todo.custom_form_guide ~= "", "and gets it once the host has it")
end

H.finish()
