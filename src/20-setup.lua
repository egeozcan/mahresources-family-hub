-- Setup: provisioning of the taxonomy, with an ownership-safe ledger.
--
-- Two phases, because templates bake in other carriers' ids:
--   1. find-or-create the 25 carrier shells (name and description), the tags and
--      the relation types, and cache every id in kv (cfg_taxonomy);
--   2. generate each carrier's fields with all ids known and write them through
--      the ledger rule, one transaction per carrier.
-- Saved queries are created last, through the same ledger rule.
--
-- The ledger (kv key "ledger") stores, per carrier field, the sha256 of the value
-- as read back after the plugin wrote it. Postgres re-serializes JSONB, so the
-- hash must be of what the database returns, not of what was sent. A field is
-- written only when it is empty or its current hash still equals the ledger
-- hash; otherwise an operator edited it and setup reports it as kept.

FH.setup = FH.setup or {}

local S = FH.setup

-- Per-kind access to the host's taxonomy functions.
local KINDS = {
    group = {
        bucket = "groups", label = "category", ledger = "category",
        list = "list_categories", get = "get_category", create = "create_category", patch = "patch_category",
    },
    note = {
        bucket = "notes", label = "note type", ledger = "note_type",
        list = "list_note_types", get = "get_note_type", create = "create_note_type", patch = "patch_note_type",
    },
    resource = {
        bucket = "resources", label = "resource category", ledger = "resource_category",
        list = "list_resource_categories", get = "get_resource_category",
        create = "create_resource_category", patch = "patch_resource_category",
    },
}
S.KINDS = KINDS

-- The template slots a carrier may carry (each also has a companion `<slot>_css`),
-- by kind. FH.templates.for_carrier may return only these names, plus `custom_css`.
local COMMON_SLOTS = {
    "custom_header", "custom_detail_title", "custom_detail_description", "custom_card_title",
    "custom_card_description", "custom_detail_footer", "custom_sidebar", "custom_summary",
    "custom_avatar", "custom_hover_card", "custom_panel_summary", "custom_list_header",
    "custom_list_footer", "custom_mrql_result", "custom_entity_picker_result", "custom_form_guide",
}
local SLOTS_BY_KIND = {
    group = { "custom_own_entities" },
    note = {},
    resource = { "custom_preview", "custom_detail_preview", "custom_card_preview", "custom_lightbox", "custom_cell" },
}

-- Set of allowed slot field names for a kind, including the `_css` companions.
local function allowed_slots(kind)
    local set = { custom_css = true }
    local function add(name)
        set[name] = true
        set[name .. "_css"] = true
    end
    for _, n in ipairs(COMMON_SLOTS) do add(n) end
    for _, n in ipairs(SLOTS_BY_KIND[kind]) do add(n) end
    return set
end
S.allowed_slots = allowed_slots

local function int(n)
    return string.format("%d", n)
end

-- ---------------------------------------------------------------------------
-- Finding things by exact name
-- ---------------------------------------------------------------------------

-- The host's name filter is a substring match, so ask for a page and compare
-- exactly, paging until a short page ends the list.
local function find_exact(list_fn, name, extra)
    local offset = 0
    while true do
        local filter = { name = name, limit = 100, offset = offset }
        for k, v in pairs(extra or {}) do filter[k] = v end
        local rows, err = list_fn(filter)
        if err then return nil, err end
        rows = rows or {}
        for _, row in ipairs(rows) do
            if row.name == name then return row end
        end
        if #rows < 100 or offset >= 9900 then return nil end
        offset = offset + 100
    end
end

-- ---------------------------------------------------------------------------
-- The ledger rule
-- ---------------------------------------------------------------------------

-- The share flag is a boolean the host defaults to false, so a bare "false" is
-- only "never touched" while the ledger has no entry for it. Once setup has
-- recorded the field, an operator's false differs from the hash and is kept.
local function is_blank(name, value, ledger_hash)
    if value == nil or value == "" then return true end
    if name == "section_config" then return value == "null" or value == "{}" end
    if name == "apply_templates_to_shares" then return value == "false" and ledger_hash == nil end
    return false
end

local function canonical(name, value)
    if name == "section_config" then return FH.json.canonical(value) end
    return value
end

-- A field's value as the string the ledger hashes.
local function field_text(entity, name)
    local v = entity[name]
    if type(v) == "boolean" then return v and "true" or "false" end
    if v == nil then return "" end
    return tostring(v)
end

-- Decides what to do with one field. Returns "write", "unchanged" or "kept".
local function decide(name, current, want, ledger_hash, force)
    if canonical(name, current) == canonical(name, want) then return "unchanged" end
    if force then return "write" end
    if is_blank(name, current, ledger_hash) then return "write" end
    if ledger_hash ~= nil and ledger_hash == FH.util.sha256(current) then return "write" end
    return "kept"
end
S.decide = decide

-- The managed fields of a carrier: an ordered array of { name, value } where
-- value is the bundled text ("true"/"false" for the share flag).
local function desired_fields(spec, tax, settings)
    local out = {}
    local function add(name, value)
        out[#out + 1] = { name = name, value = value }
    end

    add("meta_schema", FH.schema.build(spec))
    add("section_config", FH.schema.section_config(spec))

    local slots = {}
    if FH.templates and FH.templates.for_carrier then
        slots = FH.templates.for_carrier(spec, tax) or {}
    end
    local allowed = allowed_slots(spec.kind)

    -- Base stylesheet first, then whatever the template builder adds.
    local css = FH.css.build(spec)
    if type(slots.custom_css) == "string" and slots.custom_css ~= "" then
        css = css .. slots.custom_css
    end
    add("custom_css", css)

    if spec.kind == "note" then
        add("apply_templates_to_shares", spec.shareable and "true" or "false")
        if spec.shareable then
            local share = FH.css.share(spec)
            if type(slots.custom_header_css) == "string" and slots.custom_header_css ~= "" then
                share = share .. slots.custom_header_css
            end
            add("custom_header_css", share)
        end
    end
    if spec.key == "photo" then
        add("auto_detect_rules", settings.auto_categorize_photos and FH.PHOTO_AUTO_DETECT or "")
    end

    local ignored = {}
    local handled = { custom_css = true, custom_header_css = spec.kind == "note" and spec.shareable }
    for _, name in ipairs(FH.util.sorted_keys(slots)) do
        local value = slots[name]
        if not allowed[name] then
            ignored[#ignored + 1] = name
        elseif not handled[name] then
            if type(value) == "string" then add(name, value) else ignored[#ignored + 1] = name end
        end
    end
    return out, ignored
end

-- ---------------------------------------------------------------------------
-- Phase 1: shells, tags, relation types
-- ---------------------------------------------------------------------------

local function ensure_carrier_shell(spec, tax, report)
    local kind = KINDS[spec.kind]
    local bucket = tax[kind.bucket]
    local entry = { key = spec.key, kind = spec.kind, name = spec.name }

    local existing = nil
    local cached = bucket[spec.key]
    if cached then
        existing = mah.db[kind.get](cached)
        if not existing then bucket[spec.key] = nil end
    end
    if not existing then
        local found, ferr = find_exact(mah.db[kind.list], spec.name)
        if ferr then
            entry.status = "failed"
            entry.error = "looking up " .. kind.label .. " " .. spec.name .. ": " .. tostring(ferr)
            report.carriers[#report.carriers + 1] = entry
            return nil
        end
        existing = found
        if existing then entry.adopted = true end
    end
    if not existing then
        local created, cerr = mah.db[kind.create]({ name = spec.name, description = spec.description })
        if not created then
            entry.status = "failed"
            entry.error = "creating " .. kind.label .. " " .. spec.name .. ": " .. tostring(cerr)
            report.carriers[#report.carriers + 1] = entry
            return nil
        end
        existing = created
        entry.created = true
    end
    bucket[spec.key] = existing.id
    entry.id = existing.id
    report.carriers[#report.carriers + 1] = entry
    return entry
end

local function ensure_tags(tax, report)
    for _, def in ipairs(FH.TAGS) do
        local found = nil
        local cached = tax.tags[def.key]
        if cached then found = mah.db.get_tag(cached) end
        local lookup_failed = false
        if not found then
            local row, ferr = find_exact(mah.db.list_tags, def.name)
            if ferr then
                lookup_failed = true
                report.errors[#report.errors + 1] = "looking up tag " .. def.name .. ": " .. tostring(ferr)
            end
            found = row
        end
        local created = false
        if not found and not lookup_failed then
            local made, cerr = mah.db.create_tag({ name = def.name, description = def.description })
            if made then
                found = made
                created = true
            else
                report.errors[#report.errors + 1] = "creating tag " .. def.name .. ": " .. tostring(cerr)
            end
        end
        if found then
            tax.tags[def.key] = found.id
            report.tags[#report.tags + 1] = { key = def.key, name = def.name, id = found.id, created = created }
        end
    end
end

-- Finds a relation type by its exact name and category pair.
local function find_relation_type(name, from_id, to_id)
    local offset = 0
    while true do
        local rows, err = mah.db.list_relation_types({ name = name, limit = 100, offset = offset })
        if err then return nil, err end
        rows = rows or {}
        for _, row in ipairs(rows) do
            if row.name == name and row.from_category_id == from_id and row.to_category_id == to_id then
                return row
            end
        end
        if #rows < 100 or offset >= 9900 then return nil end
        offset = offset + 100
    end
end

local function ensure_relation_types(tax, report)
    for _, def in ipairs(FH.RELATION_TYPES) do
        local from_id = tax.groups[def.from]
        local to_id = tax.groups[def.to]
        local entry = { key = def.key, name = def.name, from = def.from, to = def.to }
        if not from_id or not to_id then
            entry.status = "skipped"
            entry.error = "needs the " .. def.from .. " and " .. def.to .. " categories"
        else
            local found, ferr = find_relation_type(def.name, from_id, to_id)
            if ferr then
                entry.status = "failed"
                entry.error = tostring(ferr)
            else
                if not found then
                    local made, cerr = mah.db.create_relation_type({
                        name = def.name,
                        from_category = from_id,
                        to_category = to_id,
                        reverse_name = def.back_name,
                    })
                    if made then
                        found = made
                        entry.status = "created"
                    else
                        entry.status = "failed"
                        entry.error = tostring(cerr)
                    end
                else
                    entry.status = "unchanged"
                end
                if found then
                    tax.relation_types[def.key] = found.id
                    entry.id = found.id
                    if def.back_key ~= def.key then
                        local back = found.back_relation_id
                        if not back then
                            local row = find_relation_type(def.back_name, to_id, from_id)
                            back = row and row.id or nil
                        end
                        if back then tax.relation_types[def.back_key] = back end
                    end
                end
            end
        end
        report.relation_types[#report.relation_types + 1] = entry
    end
end

-- ---------------------------------------------------------------------------
-- Phase 2: fields, through the ledger
-- ---------------------------------------------------------------------------

local function ledger_key(spec, id)
    return KINDS[spec.kind].ledger .. ":" .. int(id)
end

-- Applies a carrier's managed fields inside one transaction. Returns the
-- carrier's result entry changes and the new ledger table, or nil, error.
local function apply_carrier(spec, entry, tax, ledger, settings, opts)
    local kind = KINDS[spec.kind]
    local lkey = ledger_key(spec, entry.id)
    local fields, ignored = desired_fields(spec, tax, settings)
    local outcome = { written = {}, kept = {}, unchanged = {}, ignored = ignored }
    local new_ledger = nil

    local ok, err = mah.db.transaction(function()
        local current = mah.db[kind.get](entry.id)
        if not current then error("the " .. kind.label .. " disappeared during setup") end
        -- The guide above the form is newer than the rest. A host without it does not name it, and nothing is written.
        if current.custom_form_guide == nil then
            for i = #fields, 1, -1 do if fields[i].name == "custom_form_guide" then table.remove(fields, i) end end
        end
        local old = ledger[lkey] or {}
        local patch = {}
        local actions = {}
        -- The description is written only into an empty one (a fresh shell, or an
        -- adopted carrier with none): the host's own seeded categories carry
        -- descriptions of their own, and rewriting those would be noise.
        local described = false
        if (current.description or "") == "" and spec.description and spec.description ~= "" then
            patch.description = spec.description
            described = true
        end
        for _, f in ipairs(fields) do
            local force = opts.force_all or (opts.force and opts.force[f.name]) or false
            local action = decide(f.name, field_text(current, f.name), f.value, old[f.name], force)
            actions[f.name] = action
            if action == "write" then
                if f.name == "apply_templates_to_shares" then
                    patch[f.name] = f.value == "true"
                else
                    patch[f.name] = f.value
                end
            end
        end
        if next(patch) ~= nil then
            local res, perr = mah.db[kind.patch](entry.id, patch)
            if not res then error("patching " .. spec.name .. ": " .. tostring(perr)) end
            current = mah.db[kind.get](entry.id)
        end
        local entry_hashes = FH.util.copy(old)
        if described then outcome.written[#outcome.written + 1] = "description" end
        for _, f in ipairs(fields) do
            local action = actions[f.name]
            if action == "write" then
                outcome.written[#outcome.written + 1] = f.name
                entry_hashes[f.name] = FH.util.sha256(field_text(current, f.name))
            elseif action == "unchanged" then
                outcome.unchanged[#outcome.unchanged + 1] = f.name
                entry_hashes[f.name] = FH.util.sha256(field_text(current, f.name))
            else
                outcome.kept[#outcome.kept + 1] = f.name
            end
        end
        new_ledger = FH.util.copy(ledger)
        new_ledger[lkey] = entry_hashes
        mah.kv.set(FH.KV_LEDGER, new_ledger)
    end)
    if not ok then return nil, tostring(err) end
    return outcome, nil, new_ledger
end

-- ---------------------------------------------------------------------------
-- Saved queries
-- ---------------------------------------------------------------------------

local function ensure_saved_query(def, tax, ledger, opts, report)
    local entry = { key = def.key, name = FH.rules.saved_name(def) }
    local text = FH.rules.saved_text(def, tax)
    if not text then
        entry.status = "skipped"
        entry.error = "its carrier has no id yet"
        report.saved_queries[#report.saved_queries + 1] = entry
        return ledger
    end

    local rows, lerr = mah.db.list_saved_mrql_queries({ name = entry.name, limit = 100 })
    if lerr then
        entry.status = "failed"
        entry.error = tostring(lerr)
        report.saved_queries[#report.saved_queries + 1] = entry
        return ledger
    end
    local found = nil
    for _, row in ipairs(rows or {}) do
        if row.name == entry.name then found = row end
    end

    local function remember(id)
        local back = mah.db.get_saved_mrql_query(id)
        local out = FH.util.copy(ledger)
        out["saved_query:" .. int(id)] = { query = FH.util.sha256(back and back.query or "") }
        mah.kv.set(FH.KV_LEDGER, out)
        tax.saved_queries[def.key] = id
        entry.id = id
        return out
    end

    if not found then
        local made, cerr = mah.db.create_saved_mrql_query({ name = entry.name, query = text, description = def.description })
        if not made then
            entry.status = "failed"
            entry.error = tostring(cerr)
        else
            entry.status = "created"
            ledger = remember(made.id)
        end
    else
        local old = ledger["saved_query:" .. int(found.id)] or {}
        local action = decide("query", found.query or "", text, old.query, opts.force_queries)
        if action == "unchanged" then
            entry.status = "unchanged"
            ledger = remember(found.id)
        elseif action == "write" then
            local res, uerr = mah.db.update_saved_mrql_query(found.id, { query = text, description = def.description })
            if res then
                entry.status = "updated"
                ledger = remember(found.id)
            else
                entry.status = "failed"
                entry.error = tostring(uerr)
            end
        else
            entry.status = "kept"
            entry.note = "edited by an operator"
            tax.saved_queries[def.key] = found.id
            entry.id = found.id
        end
    end
    report.saved_queries[#report.saved_queries + 1] = entry
    return ledger
end

-- ---------------------------------------------------------------------------
-- Entry points
-- ---------------------------------------------------------------------------

local function empty_taxonomy(previous)
    local tax = {
        version = FH.TAXONOMY_VERSION,
        -- Carried over, and stamped with FH.VERSION only when a run finishes
        -- phase 2 without a failed carrier (see S.run).
        plugin_version = type(previous) == "table" and previous.plugin_version or nil,
        groups = {}, notes = {}, resources = {},
        tags = {}, relation_types = {}, saved_queries = {},
    }
    if type(previous) == "table" then
        for _, bucket in ipairs({ "groups", "notes", "resources", "tags", "relation_types", "saved_queries" }) do
            for k, v in pairs(previous[bucket] or {}) do tax[bucket][k] = v end
        end
    end
    return tax
end

local function plugin_settings()
    return { auto_categorize_photos = mah.get_setting("auto_categorize_photos") == true }
end

-- Counts carrier outcomes into a summary table.
local function summarize(report)
    local s = { created = 0, updated = 0, unchanged = 0, failed = 0, kept_fields = 0 }
    for _, c in ipairs(report.carriers) do
        if c.status == "failed" then
            s.failed = s.failed + 1
        elseif c.created then
            s.created = s.created + 1
        elseif c.fields and #c.fields.written > 0 then
            s.updated = s.updated + 1
        else
            s.unchanged = s.unchanged + 1
        end
        if c.fields then s.kept_fields = s.kept_fields + #c.fields.kept end
    end
    for _, q in ipairs(report.saved_queries) do
        if q.status == "failed" then s.failed = s.failed + 1 end
        if q.status == "kept" then s.kept_fields = s.kept_fields + 1 end
    end
    for _, r in ipairs(report.relation_types) do
        if r.status == "failed" then s.failed = s.failed + 1 end
    end
    s.failed = s.failed + #report.errors
    return s
end

-- Events saved before 0.2 say "every year" with a checkbox, `yearly`. The form has
-- no such field any more, so each is rewritten to `repeats` once.
local function migrate_events(tax, report)
    local category = tax.groups.event
    if not category or not mah.db.query_groups then return end
    local offset, moved = 0, 0
    while true do
        local rows, err = mah.db.query_groups({ category_id = category, limit = 100, offset = offset, sort_by = { "id" } })
        if not rows then
            report.errors[#report.errors + 1] = "Events could not be read: " .. tostring(err)
            return
        end
        for _, row in ipairs(rows) do
            local meta = row.meta
            if type(meta) == "string" then
                local ok, decoded = pcall(mah.json.decode, meta)
                meta = ok and decoded or nil
            end
            if type(meta) == "table" and meta.yearly ~= nil then
                meta.repeats = FH.rules.event_repeats(meta)
                meta.yearly = nil
                local done, patch_err = mah.db.patch_group(row.id, { meta = FH.actions.encode_meta(meta) })
                if done then
                    moved = moved + 1
                else
                    report.errors[#report.errors + 1] = "Event " .. tostring(row.name) .. ": " .. tostring(patch_err)
                end
            end
        end
        if #rows < 100 then break end
        offset = offset + 100
    end
    if moved > 0 then
        report.notes[#report.notes + 1] = moved .. (moved == 1 and " event" or " events") .. " moved to the new Repeats field."
    end
end

-- Runs setup. `opts`: force_all (rewrite every managed field), force (set of
-- field names to rewrite), force_queries (rewrite saved queries).
-- Returns the result table; result.ok is false when anything failed, and
-- result.code is "host_too_old" when the host lacks what the plugin needs.
function S.run(opts)
    opts = opts or {}
    local started = mah.util.now()

    local ok, missing = FH.core.host_check()
    if not ok then
        return { ok = false, code = "host_too_old", error = FH.TOO_OLD, missing = missing }
    end
    local keys_ok, key_missing = FH.core.probe_item_keys()
    if not keys_ok then
        return { ok = false, code = "host_too_old", error = FH.TOO_OLD, missing = key_missing }
    end

    local report = {
        ok = true,
        mode = opts.mode or "setup",
        carriers = {}, tags = {}, relation_types = {}, saved_queries = {}, errors = {}, notes = {},
    }
    local settings = plugin_settings()
    local tax = empty_taxonomy(mah.kv.get(FH.KV_TAXONOMY))
    local ledger = mah.kv.get(FH.KV_LEDGER)
    if type(ledger) ~= "table" then ledger = {} end

    -- Phase 1.
    local entries = {}
    for _, spec in ipairs(FH.carriers) do
        local entry = ensure_carrier_shell(spec, tax, report)
        if entry then entries[#entries + 1] = { spec = spec, entry = entry } end
    end
    ensure_tags(tax, report)
    ensure_relation_types(tax, report)

    local default_rc = find_exact(mah.db.list_resource_categories, "Default")
    tax.default_resource_category = default_rc and default_rc.id or nil
    tax.setup_at = mah.util.now_iso()
    mah.kv.set(FH.KV_TAXONOMY, tax)

    -- Phase 2.
    for _, item in ipairs(entries) do
        local outcome, err, new_ledger = apply_carrier(item.spec, item.entry, tax, ledger, settings, opts)
        if outcome then
            item.entry.status = item.entry.created and "created" or (#outcome.written > 0 and "updated" or "unchanged")
            item.entry.fields = outcome
            ledger = new_ledger
        else
            item.entry.status = "failed"
            item.entry.error = err
        end
    end

    local carriers_ok = true
    for _, c in ipairs(report.carriers) do
        if c.status == "failed" then carriers_ok = false end
    end
    -- A run that left a carrier unpatched has not brought the install up to this
    -- plugin version, so the hub keeps offering setup.
    if carriers_ok then tax.plugin_version = FH.VERSION end

    for _, def in ipairs(FH.SAVED_QUERIES) do
        ledger = ensure_saved_query(def, tax, ledger, opts, report)
    end
    mah.kv.set(FH.KV_TAXONOMY, tax)
    migrate_events(tax, report)

    report.summary = summarize(report)
    report.ok = report.summary.failed == 0
    report.duration_ms = math.floor((mah.util.now() - started) * 1000)
    if not report.ok then
        report.notes[#report.notes + 1] = "Some items failed. Re-run setup: it finds what already exists."
    end
    return report
end

-- Rewrites the bundled templates, styles and section layouts, discarding
-- operator edits to them. With include_schemas it also rewrites the meta schemas
-- and the saved queries.
function S.reset(include_schemas)
    local force = {
        section_config = true, custom_css = true, custom_header_css = true, apply_templates_to_shares = true,
    }
    for _, slot in ipairs(COMMON_SLOTS) do
        force[slot] = true
        force[slot .. "_css"] = true
    end
    for _, list in pairs(SLOTS_BY_KIND) do
        for _, slot in ipairs(list) do
            force[slot] = true
            force[slot .. "_css"] = true
        end
    end
    if include_schemas then force.meta_schema = true end
    return S.run({ mode = "reset", force = force, force_queries = include_schemas and true or false })
end

-- Checks that every id cached in cfg_taxonomy still resolves. Returns a list of
-- human-readable problems (empty when the taxonomy is intact).
function FH.core.check_taxonomy(tax)
    local problems = {}
    if type(tax) ~= "table" then return { "setup has not run" } end
    for _, spec in ipairs(FH.carriers) do
        local kind = KINDS[spec.kind]
        local id = tax[kind.bucket] and tax[kind.bucket][spec.key]
        if not id then
            problems[#problems + 1] = spec.name .. " (" .. kind.label .. ") is missing"
        elseif not mah.db[kind.get](id) then
            problems[#problems + 1] = spec.name .. " (" .. kind.label .. ") was deleted"
        end
    end
    for _, def in ipairs(FH.TAGS) do
        local id = tax.tags and tax.tags[def.key]
        if not id or not mah.db.get_tag(id) then
            problems[#problems + 1] = "tag " .. def.name .. " is missing"
        end
    end
    return problems
end

-- What the hub and the API's status endpoint need to know.
function S.status(ctx)
    local ok, missing = FH.core.host_check()
    local status = {
        version = FH.VERSION,
        host_ok = ok,
        host_missing = missing,
        is_admin = FH.core.is_admin(ctx),
    }
    local tax = FH.core.taxonomy()
    status.configured = tax ~= nil
    if ok and tax then
        status.problems = FH.core.check_taxonomy(tax)
        status.taxonomy_ok = #status.problems == 0
        status.taxonomy = tax
        -- Setup stamps the plugin version it ran under; a different one means
        -- the plugin was updated since and setup should run again.
        status.outdated = tax.plugin_version ~= FH.VERSION
    end
    return status
end

-- The MRQL text every rule generates for a given day, plus the saved queries'
-- text, for diagnostics and for the tests that run each one against a real
-- database. Returns nil before setup has run.
function S.rules_report(today)
    local tax = FH.core.taxonomy()
    if not tax then return nil end
    local report = { today = today, rules = {}, saved_queries = {} }
    for _, r in ipairs(FH.RULES) do
        local item = { id = r.id, carrier = r.carrier, recurring = r.recurring }
        if r.recurring then
            item.fetch_all = FH.rules.fetch_all_query(r, tax)
        else
            item.coming_up = FH.rules.coming_up_query(r, tax, today)
            item.overdue = FH.rules.overdue_query(r, tax, today)
            item.all = FH.rules.all_query(r, tax)
        end
        report.rules[#report.rules + 1] = item
    end
    for _, def in ipairs(FH.SAVED_QUERIES) do
        report.saved_queries[#report.saved_queries + 1] = {
            key = def.key, name = FH.rules.saved_name(def), query = FH.rules.saved_text(def, tax),
        }
    end
    return report
end
