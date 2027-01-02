-- Template generation (lane B).
--
-- Contract with setup (src/20-setup.lua):
--
--   FH.templates.for_carrier(spec, tax) -> table
--     spec  the carrier spec (see src/11-taxonomy.lua)
--     tax   the cfg_taxonomy table (ids of every carrier, tag and relation type)
--     Returns a table whose keys are host template slot field names and whose
--     values are template text. The function is pure: it reads only its
--     arguments, so setup can call it for all 25 carriers in one request.
--
--   FH.templates.register()
--     Called from init(). Registers the plugin shortcodes `due` and
--     `list-overview` (mah.shortcode, each with label, description, attrs,
--     examples and notes).
--
-- Rules the generator keeps (docs/costs.md has the per-slot query costs):
--   * Built-ins first. A plugin shortcode appears only in detail headers
--     (`due`, `recipe-allergies`), list headers (`list-overview`) and shareable-note sidebars. Cards,
--     panel summaries, MRQL result cards, cells, hover cards and lightboxes
--     carry absolute dates and built-ins only.
--   * Surfaces without Alpine (list header, list footer, cell, MRQL result) get
--     server-side shortcodes and plain HTML only: no x- or @ attributes, no
--     [lazy], [reload] or [action].
--   * A shareable note's CustomHeader is the one slot that also renders on the
--     public share page. It is read-only, public-safe and built-ins only: no
--     crumb, link, editable control, owner or plugin shortcode. Everything
--     private goes in CustomSidebar, which share pages do not render.
--     One exception, H.plan_dinner: two links and the allergy marks behind a query, which
--     a share page does not run. tests/e2e/share.spec.ts checks that it stays away.
--   * Data a plugin shortcode emits goes through mah.html_escape (FH.util.esc),
--     which also escapes square brackets, so a name like `[mrql query="..."]`
--     cannot become a shortcode.

FH.templates = FH.templates or {}

local T = FH.templates
local H = {}
T.helpers = H

H.esc = FH.util.esc

H.HUB_URL = "/plugins/family-hub"

-- Status colors (taxonomy STATUS_COLORS values) to the stylesheet's pill classes.
H.COLOR_CLASS = {
    [FH.STATUS_COLORS.green] = "ok",
    [FH.STATUS_COLORS.amber] = "warn",
    [FH.STATUS_COLORS.red] = "bad",
    [FH.STATUS_COLORS.blue] = "info",
    [FH.STATUS_COLORS.grey] = "neutral",
}

-- ---------------------------------------------------------------------------
-- Per-carrier plan. Everything not listed here comes from the field specs.
--
--   due        badges for the detail header. Each: { path | field, warn,
--              repeat, repeat_when, until_path, soon_label, unless }. A badge
--              whose path is also a fact in the grid sits next to that fact;
--              the rest go in the title row. At most 3 per header.
--   facts_extra  extra field keys (not card or key_fact) to put in the grid
--   avatar_by    { field = "kind", map = { value = emoji } }
--   owner_label  label of the owner chip on resource and non-shareable note headers
--   overview     true when the list header runs list-overview for this carrier
-- ---------------------------------------------------------------------------

T.PLAN = {
    person = {
        facts_extra = { "year_unknown" },
        due = { { path = "birthday", warn = 30, repeat_yearly = true, soon_label = "coming up" } },
    },
    residence = {},
    vehicle = {
        avatar_by = { field = "kind", map = {
            car = "🚗", motorbike = "🏍️", bike = "🚲", e_bike = "🚲", scooter = "🛵", other = "🚗",
        } },
        due = {
            { path = "next_inspection", warn = 60 },
            { path = "next_service", warn = 60 },
        },
    },
    contract = {
        due = { { path = "cancel_by", warn = 60 } },
    },
    institution = {
        avatar_by = { field = "kind", map = {
            school = "🏫", kindergarten = "🧸", doctor = "🩺", dentist = "🦷", hospital = "🏥",
            authority = "🏛️", bank = "🏦", employer = "💼", other = "🏛️",
        } },
    },
    trip = {
        due = { { path = "starts_on", warn = 60, until_path = "ends_on", soon_label = "starts soon" } },
    },
    event = {
        due = { { path = "date", warn = 30, repeat_path = "repeats", soon_label = "coming up" } },
    },
    project = {
        due = { { path = "due", warn = 30, unless = { path = "status", value = "done" } } },
    },
    recipe = {},
    todo = {
        owner_label = "Who",
        due = { { path = "due", warn = 7, unless = { path = "status", value = "done" } } },
    },
    week_plan = {},
    checklist = {},
    shopping_list = {},
    itinerary = {
        due = { { field = "StartDate", warn = 14, soon_label = "starts soon" } },
    },
    house_manual = {},
    visit_log = {
        owner_label = "Patient or student",
        due = { { path = "follow_up", warn = 60 } },
    },
    memory = {},
    gift_idea = { owner_label = "For" },
    id_document = {
        owner_label = "Holder",
        due = { { path = "expires_on", warn = 180 } },
    },
    receipt = {
        owner_label = "Belongs to",
        due = { { path = "warranty_until", warn = 90 } },
    },
    contract_document = { owner_label = "Belongs to" },
    medical_record = {
        owner_label = "Patient",
        due = { { path = "next_due", warn = 60 } },
    },
    manual = { owner_label = "Belongs to" },
    keepsake = { owner_label = "Belongs to" },
    photo = {},
}

-- ---------------------------------------------------------------------------
-- Small builders
-- ---------------------------------------------------------------------------

function H.attr_string(attrs)
    local out = {}
    for _, kv in ipairs(attrs) do
        out[#out + 1] = " " .. kv[1] .. '="' .. kv[2] .. '"'
    end
    return table.concat(out)
end

-- [conditional path="x" <op>="true"]inner[/conditional]
function H.when(path, op, inner)
    return '[conditional path="' .. path .. '" ' .. op .. '="true"]' .. inner .. "[/conditional]"
end

function H.when_field(field, inner)
    return '[conditional field="' .. field .. '" not-empty="true"]' .. inner .. "[/conditional]"
end

function H.meta_inline(path, extra)
    return '[meta path="' .. path .. '" inline="true"' .. (extra or "") .. "]"
end

function H.date_inline(path)
    return H.meta_inline(path, ' layout="2 Jan 2006"')
end

-- The plugin shortcode text for a due badge.
function H.due_code(d)
    local attrs = {}
    if d.path then attrs[#attrs + 1] = { "path", d.path } end
    if d.field then attrs[#attrs + 1] = { "field", d.field } end
    attrs[#attrs + 1] = { "warn", tostring(d.warn or 30) }
    if d.repeat_yearly then attrs[#attrs + 1] = { "repeat", "yearly" } end
    if d.repeat_path then attrs[#attrs + 1] = { "repeat-path", d.repeat_path } end
    if d.until_path then attrs[#attrs + 1] = { "until", d.until_path } end
    if d.soon_label then attrs[#attrs + 1] = { "soon-label", d.soon_label } end
    local code = "[plugin:family-hub:due" .. H.attr_string(attrs) .. "]"
    if d.unless then
        code = '[conditional path="' .. d.unless.path .. '" neq="' .. d.unless.value .. '"]' .. code .. "[/conditional]"
    end
    return code
end

function H.field_by_key(spec, key)
    return FH.carrier_field(spec, key)
end

-- ---------------------------------------------------------------------------
-- Values
-- ---------------------------------------------------------------------------

-- The enum as a conditional chain that prints each option's label (or a colored
-- pill). The stored value is the fallback so an unknown value still shows.
function H.enum_inline(f, pill)
    local parts = {}
    for i, o in ipairs(f.options) do
        local text = H.esc(o.label)
        if pill then
            text = '<span class="fh-pill fh-pill--' .. (H.COLOR_CLASS[o.color or ""] or "neutral") .. '">' .. text .. "</span>"
        end
        local head = (i == 1) and '[conditional path="' .. f.key .. '" eq="' .. o.value .. '"]'
            or '[elseif path="' .. f.key .. '" eq="' .. o.value .. '"]'
        parts[#parts + 1] = head .. text
    end
    parts[#parts + 1] = "[else]" .. H.meta_inline(f.key) .. "[/conditional]"
    return table.concat(parts)
end

function H.has_color(f)
    for _, o in ipairs(f.options or {}) do
        if o.color then return true end
    end
    return false
end

-- The birthday, read-only. With year_unknown the typed year is not shown: only
-- the day and month.
function H.birthday_inline()
    return '[conditional path="year_unknown" eq="true"]' .. H.meta_inline("birthday", ' layout="Jan 2"')
        .. "[else]" .. H.date_inline("birthday") .. "[/conditional]"
end

-- The age in years, hidden when the birth year is unknown (a stored false
-- stringifies to "false", which is non-empty, so only eq="true" is right).
function H.age_inline()
    return '[conditional path="year_unknown" eq="true"]<span class="fh-muted">(no age: year unknown)</span>[else]'
        .. H.when("birthday", "not-empty", '<span class="fh-muted">(age ' .. H.meta_inline("birthday",
            ' format="age" tz="' .. FH.TZ .. '"') .. ")</span>")
        .. "[/conditional]"
end

-- A field's value as text with no widget: safe on share pages, cards, cells,
-- hover cards and MRQL results.
function H.value_inline(spec, f)
    local t, k = f.type, f.key
    if spec.key == "person" and k == "birthday" then return H.birthday_inline() end
    if t == "date" then return H.date_inline(k) end
    if f.money then
        return H.meta_inline(k, ' format="currency" code="' .. FH.CURRENCY .. '" position="after"')
    end
    if t == "boolean" then return H.meta_inline(k, ' format="yesno"') end
    if t == "enum" then return H.enum_inline(f, H.has_color(f)) end
    if t == "uri" then return H.meta_inline(k, ' format="host"') end
    if t == "integer" and k:match("_minutes$") then
        return H.meta_inline(k, ' format="duration" unit="min"')
    end
    if t == "integer" and k == "rating" then return H.meta_inline(k) .. "/" .. tostring(f.max or 5) end
    return H.meta_inline(k)
end

-- The editable widget of a field for detail headers and sidebars.
function H.value_editable(_spec, f)
    local t, k = f.type, f.key
    if t == "date" then return '[datetime path="' .. k .. '" layout="2 Jan 2006" default="not set" editable="true"]' end
    if t == "enum" and k == "status" then return '[pills path="' .. k .. '" editable="true"]' end
    local w = '[meta path="' .. k .. '" editable="true"]'
    -- The inline editor has no format, so a money field names its currency.
    if f.money then
        w = w .. ' <span class="fh-muted">' .. FH.CURRENCY .. "</span>"
    end
    return w
end

function H.fact(label, value_html)
    return '<div class="fh-fact"><dt class="fh-fact__label">' .. H.esc(label)
        .. '</dt><dd class="fh-fact__value">' .. value_html .. "</dd></div>"
end

-- Fields of the detail grid: key facts and card fields, in spec order, plus the
-- plan's extras. Sensitive fields never appear; the schema panel shows them.
-- `status` leads the title row instead.
function H.header_fields(spec)
    local extra = {}
    for _, k in ipairs((T.PLAN[spec.key] or {}).facts_extra or {}) do extra[k] = true end
    local out = {}
    for _, f in ipairs(spec.fields) do
        if not f.sensitive and f.key ~= "status" and (f.key_fact or f.card or extra[f.key]) then
            out[#out + 1] = f
        end
    end
    return out
end

function H.status_field(spec)
    local f = H.field_by_key(spec, "status")
    if f and f.type == "enum" and not f.sensitive then return f end
    return nil
end

-- ---------------------------------------------------------------------------
-- Structure: crumb, avatar, owner, title row
-- ---------------------------------------------------------------------------

function H.crumb(spec, tax)
    local id = FH.core.carrier_id(tax, spec.key)
    local list = H.esc(spec.plural)
    local url = spec.key == "person" and H.HUB_URL .. "/people" or id and FH.core.list_url(spec, id)
    if url then list = '<a href="' .. url .. '">' .. list .. "</a>" end
    return '<nav class="fh-crumb" aria-label="Breadcrumb"><a href="' .. H.HUB_URL .. '">Family hub</a> › ' .. list .. "</nav>"
end

-- The glyph of an avatar. A Person shows the emoji field or initials; a carrier
-- with an `avatar_by` map shows the emoji for its kind; every other carrier its
-- own emoji.
function H.avatar_glyph(spec)
    if spec.key == "person" then
        return H.when("emoji", "not-empty", H.meta_inline("emoji"))
            .. '[conditional path="emoji" empty="true"][property path="Name" format="initials" max="2"][/conditional]'
    end
    local by = (T.PLAN[spec.key] or {}).avatar_by
    if by then
        local parts = {}
        for i, v in ipairs(FH.util.sorted_keys(by.map)) do
            local head = (i == 1) and '[conditional path="' .. by.field .. '" eq="' .. v .. '"]'
                or '[elseif path="' .. by.field .. '" eq="' .. v .. '"]'
            parts[#parts + 1] = head .. by.map[v]
        end
        parts[#parts + 1] = "[else]" .. spec.emoji .. "[/conditional]"
        return table.concat(parts)
    end
    return spec.emoji
end

function H.avatar(spec)
    return '<span class="fh-avatar" aria-hidden="true">' .. H.avatar_glyph(spec) .. "</span>"
end

-- The owner as a chip. [using] costs one page query; it is for private slots.
function H.owner_fact(spec)
    local label = (T.PLAN[spec.key] or {}).owner_label or "Owner"
    return H.fact(label, '[using rel="owner"]<a class="fh-chip" href="[link]">'
        .. '[property path="Name"]</a>[else]none[/using]')
end

function H.owner_chip(spec)
    return '<dl class="fh-facts fh-facts--owner">' .. H.owner_fact(spec) .. "</dl>"
end

function H.family_class(spec)
    return "fh-card fh-family-" .. spec.family
end

-- Due badges that are not attached to a fact, for the title row.
function H.loose_due(spec)
    local plan = T.PLAN[spec.key] or {}
    local keys = {}
    for _, f in ipairs(H.header_fields(spec)) do keys[f.key] = true end
    local out = {}
    for _, d in ipairs(plan.due or {}) do
        if d.field or not keys[d.path] then out[#out + 1] = H.due_code(d) end
    end
    return out
end

function H.due_for(spec, key)
    for _, d in ipairs((T.PLAN[spec.key] or {}).due or {}) do
        if d.path == key then return H.due_code(d) end
    end
    return nil
end

-- Facts that are not plain widgets: they carry a due badge, a relative phrase
-- or an age beside the editor.
function H.fact_value(spec, f)
    local k = f.key
    if spec.key == "person" and k == "birthday" then
        local due = H.due_for(spec, k) or ""
        return '[conditional path="year_unknown" eq="true"]' .. H.meta_inline("birthday", ' layout="Jan 2"')
            .. "[else]" .. H.value_editable(spec, f) .. "[/conditional] " .. H.age_inline() .. " " .. due
    end
    if spec.key == "residence" and k == "moved_in" then
        return H.value_editable(spec, f) .. " " .. H.when("moved_in", "not-empty",
            '<span class="fh-muted">(' .. H.meta_inline("moved_in", ' format="relative"') .. ")</span>")
    end
    if spec.key == "contract" and k == "starts_on" then
        return H.value_editable(spec, f)
    end
    local out = H.value_editable(spec, f)
    local due = H.due_for(spec, k)
    if due then out = out .. " " .. H.when(k, "not-empty", due) end
    return out
end

-- A fact of the editable header. An empty optional field is left out, so the
-- card is not a column of dashes; key facts stay so there is a place to type the
-- value in, and a boolean shows only when it is on.
function H.fact_row(spec, f)
    local row = H.fact(f.label, H.fact_value(spec, f))
    if f.key_fact then return row end
    if f.type == "boolean" then return H.when(f.key, "eq", row) end
    return H.when(f.key, "not-empty", row)
end

function H.facts_grid(spec, extra_row)
    local rows = {}
    for _, f in ipairs(H.header_fields(spec)) do
        rows[#rows + 1] = H.fact_row(spec, f)
    end
    -- Native dates of the two note types that use them.
    if spec.key == "visit_log" then
        rows[#rows + 1] = H.fact("Visit date", H.when_field("StartDate", '[property path="StartDate" layout="2 Jan 2006"]'))
    elseif spec.key == "itinerary" then
        rows[#rows + 1] = H.fact("Dates", H.when_field("StartDate", '[property path="StartDate" layout="2 Jan 2006"]'
            .. H.when_field("EndDate", ' to [property path="EndDate" layout="2 Jan 2006"]')))
    end
    if extra_row then rows[#rows + 1] = extra_row end
    return '<dl class="fh-facts">' .. table.concat(rows) .. "</dl>"
end

-- "Done" of a to-do that comes back ends this round and not the series: the same op as the
-- tick on the hub, with what it says and an undo after the page was read again.
function H.done_once()
    local send = "run(op) { this.busy = true; const csrf = document.querySelector('meta[name=csrf-token]')?.content ?? ''; "
        .. "fetch('/v1/plugins/family-hub/api/do', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-CSRF-Token': csrf }, body: JSON.stringify(op) })"
        .. ".then((r) => r.json()).then((a) => { if (!a.ok) throw new Error(a.error); sessionStorage.setItem('fh-said', JSON.stringify({ id: entity.ID, message: a.message, undo: a.undo })); location.reload(); })"
        .. ".catch((e) => { this.busy = false; this.said = { message: e.message || 'That did not work.' }; }); }"
    send = send:gsub("meta%[name=csrf%-token%]", "meta&#91;name=csrf-token&#93;")
    return '<div class="fh-done-once" x-data="{ busy: false, said: null, ' .. send .. ' }" '
        .. "x-init=\"const s = JSON.parse(sessionStorage.getItem('fh-said') ?? 'null'); if (s?.id === entity.ID) { said = s; sessionStorage.removeItem('fh-said'); }\">"
        .. "<button type=\"button\" class=\"fh-btn\" :disabled=\"busy\" @click=\"run({ op: 'done', rule: 'todo_due', id: entity.ID, due: entity.Meta?.due })\">Done this time</button> "
        .. "<a class=\"fh-btn\" :href=\"'/plugins/family-hub/week?week=' + String(entity.Meta?.due ?? '').slice(0, 10) + '#do-todo-' + entity.ID\">Skip, move or pause it</a> "
        .. '<span role="status"><template x-if="said"><span><span x-text="said.message"></span> '
        .. '<button type="button" class="fh-btn" x-show="said.undo" :disabled="busy" @click="run(said.undo)">Undo</button></span></template></span></div>'
end

function H.title_row(spec)
    local parts = { H.avatar(spec) }
    local st = H.status_field(spec)
    if st then
        local pills = '[pills path="status" editable="true"]'
        parts[#parts + 1] = spec.key ~= "todo" and pills
            or '[conditional path="repeats" not-empty="true"][conditional path="status" eq="done"]' .. pills .. "[else]" .. H.done_once() .. "[/conditional][else]" .. pills .. "[/conditional]"
    end
    for _, d in ipairs(H.loose_due(spec)) do parts[#parts + 1] = d end
    return '<div class="fh-title-row">' .. table.concat(parts, " ") .. "</div>"
end

-- ---------------------------------------------------------------------------
-- Hand-tuned header extras
-- ---------------------------------------------------------------------------

function H.money_calc(expr)
    return '[calc expr="' .. expr .. '" format="currency" code="' .. FH.CURRENCY
        .. '" position="after" decimals="2" default="not set"]'
end

H.EXTRAS = {}

-- A block shown only while the contract still runs: a missing status counts as
-- active, an ended or cancelled one has no renewal to announce and no deadline
-- to remind of.
function H.while_running(inner)
    return '[conditional path="status" neq="ended"][conditional path="status" neq="cancelled"]' .. inner
        .. "[/conditional][/conditional]"
end

-- Yearly cost (one branch per billing value; a missing billing counts as
-- monthly), renewal, start and the prompt to set a cancel-by date. The renewal
-- line and the prompt appear only while the contract is running.
function H.EXTRAS.contract()
    local yearly = '[conditional path="billing" eq="yearly"]' .. H.money_calc("meta.cost")
        .. '[elseif path="billing" eq="quarterly"]' .. H.money_calc("meta.cost * 4")
        .. "[else]" .. H.money_calc("meta.cost * 12") .. "[/conditional]"
    local items = H.when("cost", "not-empty", '<span class="fh-extra">Yearly cost: ' .. yearly .. "</span>")
        .. H.while_running('[conditional path="auto_renews" eq="true"]' .. H.when("renews_on", "not-empty",
            '<span class="fh-extra">Renews automatically on ' .. H.date_inline("renews_on") .. "</span>")
            .. "[/conditional]")
        .. H.when("starts_on", "not-empty", '<span class="fh-extra">Since ' .. H.date_inline("starts_on")
            .. " (" .. H.meta_inline("starts_on", ' format="relative"') .. ")</span>")
    return '<p class="fh-extras">' .. items .. "</p>"
        .. H.while_running('[conditional path="cancel_by" empty="true"]<p class="fh-notice">Set a cancel-by date to get reminders.</p>[/conditional]')
end

function H.EXTRAS.person()
    return '<div class="fh-actions">[plugin:family-hub:kin][plugin:family-hub:album]</div>'
end

function H.EXTRAS.project()
    return H.when("budget", "not-empty", '<p class="fh-extras"><span class="fh-extra">Remaining budget: '
        .. H.money_calc("meta.budget - coalesce(meta.spent, 0)") .. "</span></p>")
end

function H.EXTRAS.shopping_list()
    return '<p class="fh-actions"><a class="fh-btn" href="' .. H.HUB_URL
        .. '/shopping?list=[property path=&quot;ID&quot;]">Open in the shopping list</a></p>'
end

-- ---------------------------------------------------------------------------
-- Detail header (private carriers) and the shareable-note header
-- ---------------------------------------------------------------------------

function H.detail_header(spec, tax)
    local parts = {
        '<div class="' .. H.family_class(spec) .. '">',
        H.crumb(spec, tax),
        H.title_row(spec),
        -- The owner is one more fact of the grid, not a line of its own.
        H.facts_grid(spec, spec.kind ~= "group" and H.owner_fact(spec) or nil),
    }
    if H.EXTRAS[spec.key] and not spec.shareable then parts[#parts + 1] = H.EXTRAS[spec.key]() end
    parts[#parts + 1] = "</div>"
    return table.concat(parts)
end

-- The public-safe header of a shareable note, read-only. A memory starts with whose it
-- is, the first of them and the others alike: the sidebar that says so is closed on a phone.
-- A plugin shortcode never runs on the public share page, so the names do not get out.
function H.share_header(spec, tax)
    local rows = {}
    if spec.key == "memory" then
        rows[1] = "[plugin:family-hub:who]"
    end
    for _, f in ipairs(H.header_fields(spec)) do
        rows[#rows + 1] = H.when(f.key, "not-empty", H.fact(f.label, H.value_inline(spec, f)))
    end
    if spec.key == "itinerary" then
        rows[#rows + 1] = H.when_field("StartDate", H.fact("Dates", '[property path="StartDate" layout="2 Jan 2006"]'
            .. H.when_field("EndDate", ' to [property path="EndDate" layout="2 Jan 2006"]')))
    end
    return '<div class="fh-share ' .. H.family_class(spec) .. '"><dl class="fh-facts">'
        .. table.concat(rows) .. "</dl>" .. (spec.key == "recipe" and H.plan_dinner(tax) or "") .. "</div>"
end

-- Leads from a recipe to the Week page, to plan it and to change it, above the recipe because
-- the sidebar is folded away on a phone, and names whom at home it may not agree with. A share page runs no
-- query, so there neither is rendered.
function H.plan_dinner(tax)
    local clause = FH.rules.entity_clause("recipe", tax)
    if not clause then return "" end
    return "[conditional mrql='" .. clause .. "' limit=\"1\" scope=\"global\" gt=\"0\"]" .. '<p class="fh-actions"><a class="fh-btn" href="' .. H.HUB_URL
        .. '/week?recipe=[property path="ID"]">Plan it or shop for it</a> <a class="fh-btn" href="' .. H.HUB_URL
        .. '/week?change=[property path="ID"]#change">Change this recipe</a></p>[plugin:family-hub:recipe-allergies][/conditional]'
end

H.SHARE_NOTICE = '<p class="fh-notice">Sharing publishes the whole note: its title, description and body. '
    .. "Rotate the link to revoke it.</p>"

H.SHARE_CAUTION = {
    house_manual = '<p class="fh-notice fh-notice--warn">A manual about Wi-Fi or emergencies should be shared only '
        .. "with people you would hand the paper to.</p>",
    itinerary = '<p class="fh-notice fh-notice--warn">An itinerary with booking codes should be shared only '
        .. "with people you would hand the paper to.</p>",
    -- The Week page puts the ingredients of a planned recipe on the shopping list.
    recipe = '[conditional field="Description" contains="ngredients"][elseif field="Description" contains="utaten"][else]'
        .. '<p class="fh-notice">List the ingredients under a heading <em>Ingredients</em>, one per line, and the Week page '
        .. "can put them on the shopping list.</p>[/conditional]",
}

-- The private side of a shareable note: crumb, editors, owner, notice. The
-- public header is read-only, so the inline editors live here: this is the
-- slot the share page does not render.
function H.share_sidebar(spec, tax)
    local parts = {
        '<div class="' .. H.family_class(spec) .. '">',
        H.crumb(spec, tax),
    }
    for _, d in ipairs(H.loose_due(spec)) do parts[#parts + 1] = '<p class="fh-muted">' .. d .. "</p>" end
    parts[#parts + 1] = H.facts_grid(spec)
    parts[#parts + 1] = H.owner_chip(spec)
    parts[#parts + 1] = H.SHARE_NOTICE
    if H.SHARE_CAUTION[spec.key] then parts[#parts + 1] = H.SHARE_CAUTION[spec.key] end
    parts[#parts + 1] = "</div>"
    return table.concat(parts)
end

-- ---------------------------------------------------------------------------
-- Cards: summary, panel summary, hover card, MRQL result, cell, lightbox
-- ---------------------------------------------------------------------------

-- One labelled item of a card line, shown only when the field has a value.
function H.card_item(spec, f)
    local value = H.value_inline(spec, f)
    if f.type == "enum" and H.has_color(f) then
        return H.when(f.key, "not-empty", value)
    end
    return H.when(f.key, "not-empty", '<span class="fh-kv"><span class="fh-kv__k">' .. H.esc(f.label)
        .. '</span> <span class="fh-kv__v">' .. value .. "</span></span>")
end

function H.card_items(spec, limit)
    local items = {}
    local status = H.status_field(spec)
    if status and status.card then items[#items + 1] = H.card_item(spec, status) end
    for _, f in ipairs(FH.carrier_card_fields(spec)) do
        if f.key ~= "status" and #items < limit then items[#items + 1] = H.card_item(spec, f) end
    end
    if spec.key == "visit_log" then
        items[#items + 1] = H.when_field("StartDate", '<span class="fh-muted">Visit</span> [property path="StartDate" layout="2 Jan 2006"]')
    end
    return items
end

function H.summary(spec)
    return '<p class="fh-muted">' .. table.concat(H.card_items(spec, 4), " ") .. "</p>"
end

function H.panel_summary(spec)
    return '<p class="fh-muted">' .. table.concat(H.card_items(spec, 3), " ") .. "</p>"
end

function H.hover_card(spec)
    local rows, repeats = {}, nil
    for _, f in ipairs(spec.fields) do if f.key == "repeats" then repeats = f end end
    for _, f in ipairs(FH.carrier_card_fields(spec)) do
        if #rows < 5 and f ~= repeats then
            local fact = H.when(f.key, "not-empty", H.fact(f.label, H.value_inline(spec, f)))
            -- The stored day of an event that repeats is its first ever.
            if repeats and f.key == "date" then
                fact = H.when("repeats", "empty", fact) .. H.when("repeats", "not-empty", H.fact("Repeats", H.value_inline(spec, repeats)) .. H.fact("Since", H.value_inline(spec, f)))
            end
            rows[#rows + 1] = fact
        end
    end
    if repeats and repeats.card then rows[#rows + 1] = H.when("repeats", "not-empty", H.fact(repeats.label, H.value_inline(spec, repeats))) end
    -- The page puts picture and name above it.
    return '<dl class="fh-facts">' .. table.concat(rows) .. "</dl>"
end

-- A compact row for [mrql] results and, for resources, the table cell.
function H.row(spec)
    return '<div class="fh-item"><span class="fh-item__main">' .. H.avatar(spec)
        .. ' <a href="[link]">[property path="Name"]</a></span><span class="fh-item__meta">'
        .. table.concat(H.card_items(spec, 3), " ") .. "</span></div>"
end

function H.lightbox(spec)
    local rows = {}
    for _, f in ipairs(H.header_fields(spec)) do
        rows[#rows + 1] = H.when(f.key, "not-empty", H.fact(f.label, H.value_inline(spec, f)))
    end
    return '<dl class="fh-facts">' .. table.concat(rows) .. "</dl>"
end

-- ---------------------------------------------------------------------------
-- Detail footers
-- ---------------------------------------------------------------------------

-- A footer section. Its body is wrapped so the stylesheet can hide the whole
-- section (heading too) when the body renders nothing: an empty query ends in
-- an empty [else], and a deferred block that loads nothing is an empty element.
function H.section(title, body)
    return '<section class="fh-section fh-section--footer" aria-label="' .. H.esc(title) .. '"><h2 class="fh-section__title">'
        .. H.esc(title) .. '</h2><div class="fh-section__body">' .. body .. "</div></section>"
end

-- A list query that renders nothing, not a "No results." line, when it is empty.
function H.quiet_mrql(query, limit)
    return '[mrql query="' .. query .. '" format="list" limit="' .. limit .. '"][else][/mrql]'
end

function H.resource_query(tax, key, order)
    local id = FH.core.carrier_id(tax, key)
    local head = "type = resource"
    if id then head = head .. string.format(" AND category = %d", id) end
    return head .. " ORDER BY " .. order
end

function H.person_footer(tax)
    local docs = '[mrql query="' .. H.resource_query(tax, "id_document", "meta.expires_on ASC")
        .. '" format="list" limit="10"]'
    local photos = '[mrql query="' .. H.resource_query(tax, "photo", "created DESC") .. '" format="list" limit="10"]'
    local notes = '[mrql query="type = note ORDER BY created DESC" format="list" limit="10"]'
    return '[tabs label="Person details"]'
        .. '[tab label="ID documents"]' .. docs .. "[/tab]"
        .. '[tab label="Photos and notes" lazy="true"]<h3>Photos</h3>' .. photos .. "<h3>Notes</h3>" .. notes
        .. '<h3>Linked photos and files</h3>[relations kind="resources" limit="10"]'
        .. '<h3>Linked notes</h3>[relations kind="notes" limit="10"][/tab]'
        .. '[tab label="Relations" lazy="true"][relations][/tab]'
        .. "[/tabs]"
end

function H.group_footer(spec)
    local parts = {}
    if spec.key == "institution" then
        parts[#parts + 1] = H.section("Notes about this", '[relations kind="notes" limit="20"][else][/relations]')
    end
    if spec.key == "event" then
        parts[#parts + 1] = H.section("Memories and notes", '[relations kind="notes" limit="50"][else][/relations]')
    end
    parts[#parts + 1] = H.section("Related", "[relations][else][/relations]")
    parts[#parts + 1] = H.section("Documents", '[lazy]' .. H.quiet_mrql("type = resource ORDER BY created DESC", 10) .. "[/lazy]")
    if spec.key ~= "institution" then
        parts[#parts + 1] = H.section("Notes", '[lazy]' .. H.quiet_mrql("type = note ORDER BY created DESC", 10) .. "[/lazy]")
    end
    return table.concat(parts)
end

-- A checklist without a to-do block offers to make one, and says nothing once
-- it is there. The form uses the host's own block route, so it works with the
-- plugin disabled too.
function H.checklist_start()
    local send = "fetch('/v1/note/block', { method: 'POST', headers: { 'Content-Type': 'application/json' }, "
        .. "body: JSON.stringify({ noteId: entity.ID, type: 'todos', content: { items: text.split(/\\n/).filter((t) => t.trim())"
        .. ".map((t, i) => ({ id: 'item-' + (i + 1), label: t.trim() })) } }) })"
        .. ".then((r) => { if (r.ok) location.reload(); else bad = true }, () => { bad = true })"
    return [=[[conditional field="Blocks" contains='"type":"todos"'][else]]=]
        .. '<form class="fh-notice" x-data="{ text: \'\', bad: false }" @submit.prevent="' .. send .. '">'
        .. '<label for="fh-checklist-items">What is on the list? One thing per line.</label>'
        .. '<textarea class="w-full" id="fh-checklist-items" rows="5" required x-model="text"></textarea>'
        .. '<p class="fh-actions"><button type="submit" class="fh-btn">Make the list</button></p>'
        .. '<p role="alert" x-show="bad" style="display:none">That did not work. Your account may only read this note.</p>'
        .. "</form>[/conditional]"
end

function H.footer(spec, tax)
    if spec.kind == "group" then
        if spec.key == "person" then return H.person_footer(tax) end
        return H.group_footer(spec)
    end
    if spec.key == "checklist" then return H.checklist_start() end
    if spec.key == "photo" then return H.section("Similar photos", "[similar]") end
    return nil
end

-- ---------------------------------------------------------------------------
-- List headers
-- ---------------------------------------------------------------------------

function H.entity_filter(spec, tax)
    local id = FH.core.carrier_id(tax, spec.key)
    if not id then return nil end
    if spec.kind == "group" then return string.format("type = group AND category = %d", id) end
    if spec.kind == "note" then return string.format("type = note AND noteType = %d", id) end
    return string.format("type = resource AND category = %d", id)
end

function H.list_header(spec, tax)
    local id = FH.core.carrier_id(tax, spec.key)
    local filter = H.entity_filter(spec, tax)
    local parts = {
        '<div class="' .. H.family_class(spec) .. '">',
        H.crumb(spec, tax),
        '<div class="fh-actions">',
    }
    if id then
        parts[#parts + 1] = '<a class="fh-btn" href="' .. FH.core.new_url(spec, id) .. '">Add ' .. H.esc(spec.name) .. "</a>"
    end
    if filter then
        parts[#parts + 1] = '<span class="fh-muted">' .. H.esc(spec.plural) .. ': [mrql query="' .. filter .. ' COUNT() AS n" value="n"]</span>'
    end
    parts[#parts + 1] = "</div>"
    if #FH.rules.for_carrier(spec.key) > 0 then
        parts[#parts + 1] = '[plugin:family-hub:list-overview kind="' .. spec.key .. '"]'
    end
    if filter then
        local key = spec.key
        if key == "trip" then
            parts[#parts + 1] = '[calendar mrql="' .. filter .. '" date="meta.starts_on" scope="global"]'
        elseif key == "event" then
            parts[#parts + 1] = '[calendar mrql="' .. filter .. '" date="meta.date" scope="global"]'
        elseif key == "medical_record" then
            -- The next-due overview takes the third query of the budget, so the
            -- "Latest 12" list that Memory has is left to the list below.
            parts[#parts + 1] = '[calendar mrql="' .. filter .. '" date="meta.date" scope="global"]'
        elseif key == "memory" then
            parts[#parts + 1] = '[calendar mrql="' .. filter .. '" date="meta.date" scope="global"]'
            parts[#parts + 1] = H.section("Latest 12", "[mrql query='" .. filter
                .. ' AND meta.date != "" ORDER BY meta.date DESC\' format="list" limit="12" scope="global"]')
        elseif key == "project" then
            parts[#parts + 1] = "[chart title=\"Budget by status\" scope=\"global\" query=\"" .. filter
                .. " GROUP BY meta.status COUNT() AS projects SUM(meta.budget) AS budget\"]"
        end
    end
    parts[#parts + 1] = "</div>"
    return table.concat(parts)
end

-- ---------------------------------------------------------------------------
-- for_carrier
-- ---------------------------------------------------------------------------

-- One or two sentences above the create and the edit form (custom_form_guide): what fills itself in, what a field does on
-- the hub, and the quicker way where there is one. The same text for a new entry and for an old one. `{page|words}` is a
-- link to a page of the hub. A type with nothing to say has none.
T.GUIDES = {
    person = "Who lives here (role Parent, Partner or Child) can be given to-dos and is asked about on the hub. Who belongs to whom is set on {people|People}.",
    residence = "With bin days set, {|Today} says when the bins go out.",
    vehicle = "{|Today} reminds you of the next inspection and the next service, until an appointment is set.",
    contract = "Fill in “Cancel by” and {|Today} reminds you in time.",
    trip = "“Skip what repeats while we are away” stands with the trip on {|Today} once it is saved.",
    event = "Quicker on {|Today}: type a line, such as “Theo dentist Tuesday 15:30”.",
    project = "With a due day, {|Today} reminds you of it.",
    todo = "Quicker on {|Today}: type a line, such as “bins out every Tuesday”.",
    week_plan = "The {week|Week page} writes this. Plan and change the dinners there.",
    recipe = "The {week|Week page} has a form for ingredients and steps, and can read a recipe from a link, a photo or a PDF.",
    checklist = "Save it, then add a Todos block on its page: that is the list to tick.",
    shopping_list = "Things are added and ticked on the {shopping|Shopping page}. Here is what it remembers.",
    itinerary = "Start and end are the days of the trip. Write one paragraph for each day.",
    house_manual = "Shared with a link, this page is public. Leave out what guests should not know.",
    visit_log = "Start is the day of the visit. {|Today} reminds you of the follow-up.",
    memory = "{memories|Memories} has a quicker form, with photos.",
    gift_idea = "Not secret: whoever may open notes here can open this one, the person it is for as well.",
    id_document = "Fill in “Expires on” and {|Today} reminds you in time.",
    receipt = "Fill in “Warranty until” and {|Today} says so before it ends.",
    contract_document = "The paper behind a contract. Costs and deadlines stand on the Contract itself.",
    medical_record = "Treat this as private. Leave the day empty if you do not know it.",
    keepsake = "A drawing, a school report, a certificate. Photos of a day belong in the {memories|family album}.",
    photo = "{memories|Memories} adds several photos at once, and takes the day from each file.",
}

function H.form_guide(spec)
    if not T.GUIDES[spec.key] then return nil end
    local text = H.esc(T.GUIDES[spec.key]):gsub("{(%a*)|([^}]*)}", function(page, words)
        return '<a style="text-decoration:underline" href="' .. H.HUB_URL .. (page ~= "" and "/" .. page or "") .. '">' .. words .. "</a>"
    end)
    return "<p>" .. text .. "</p>"
end

function T.for_carrier(spec, tax)
    local out = { custom_form_guide = H.form_guide(spec) }
    if spec.kind == "note" and spec.shareable then
        out.custom_header = H.share_header(spec, tax)
        out.custom_sidebar = H.share_sidebar(spec, tax)
    else
        out.custom_header = H.detail_header(spec, tax)
    end
    out.custom_summary = H.summary(spec)
    out.custom_panel_summary = H.panel_summary(spec)
    out.custom_avatar = H.avatar(spec)
    out.custom_hover_card = H.hover_card(spec)
    out.custom_list_header = H.list_header(spec, tax)
    out.custom_mrql_result = H.row(spec)
    local footer = H.footer(spec, tax)
    if footer then out.custom_detail_footer = footer end
    if spec.kind == "resource" then
        out.custom_cell = H.row(spec)
        out.custom_lightbox = H.lightbox(spec)
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Plugin shortcodes
-- ---------------------------------------------------------------------------

-- Reads a dot path out of a decoded Meta table.
function H.lookup(tbl, path)
    local cur = tbl
    for part in tostring(path):gmatch("[^%.]+") do
        if type(cur) ~= "table" then return nil end
        cur = cur[part]
    end
    return cur
end

function H.truthy(v)
    return v == true or v == "true"
end

-- The countdown badge. `days` counts calendar days from today to the date; a
-- negative number has passed. Text always names the state, so color is never the
-- only signal. `soon_label` replaces "due soon" (a birthday is "coming up").
function H.due_html(days, warn, soon_label, date_iso)
    local state, klass, text
    soon_label = soon_label or "due soon"
    if days < 0 then
        state, klass, text = "overdue", "overdue", FH.dates.relative_text(days)
    elseif days == 0 then
        state, klass, text = "today", "soon", (soon_label == "due soon") and "due today" or "today"
    elseif days <= warn then
        state, klass, text = "soon", "soon", soon_label .. ": " .. FH.dates.relative_text(days)
    else
        state, klass, text = "ok", "ok", FH.dates.relative_text(days)
    end
    return '<span class="fh-due fh-due--' .. klass .. '" data-fh-due="' .. state .. '" title="' .. H.esc(date_iso or "")
        .. '">' .. H.esc(text) .. "</span>"
end

function H.plain_date(date)
    return '<span class="fh-muted" data-fh-due="none">' .. H.esc(date) .. "</span>"
end

function H.due_render(ctx)
    local attrs = ctx.attrs or {}
    local today = mah.util.today()
    local raw
    if attrs.field and attrs.field ~= "" then
        raw = ctx.entity and ctx.entity[attrs.field] or nil
    else
        raw = H.lookup(ctx.value or {}, attrs.path or "")
    end
    if type(raw) ~= "string" or raw == "" then return "" end
    -- A chore of every day is due today, whatever day it was last ticked for.
    if attrs.path == "due" and type(ctx.value) == "table" then
        local now = FH.rules.as_of({ meta = ctx.value }, today).meta
        if now.status ~= ctx.value.status then return '<span class="fh-due fh-due--none" data-fh-due="ended">ended</span>' end
        -- The date beside the badge is the one that is written down.
        if now.due ~= raw then
            return H.due_html(FH.dates.countdown(today, now.due), tonumber(attrs.warn) or 30, nil, now.due) .. ' <span class="fh-muted fh-due__note">Not ticked since then.'
                .. (tostring(ctx.value.with):find(FH.rules.TURNS, 1, true) == 1 and ' <a href="/plugins/' .. FH.NAME .. '">Today</a> says whose turn it is now.' or "") .. "</span>"
        end
    end
    local date = raw:sub(1, 10)
    if not FH.dates.parse(date, true) then return "" end

    local warn = tonumber(attrs.warn) or 30
    local label = attrs["soon-label"]
    if label == "" then label = nil end

    local yearly = attrs["repeat"] == "yearly"
    local when_key = attrs["repeat-when"]
    if when_key and when_key ~= "" and not H.truthy(H.lookup(ctx.value or {}, when_key)) then yearly = false end
    if yearly then
        local nxt = FH.dates.next_occurrence(date, today, true)
        if not nxt then return "" end
        return H.due_html(FH.dates.countdown(today, nxt), warn, label, nxt)
    end

    -- A Feb 29 in a year that has none passed the lenient parse above (it is
    -- valid for a yearly date) but cannot be counted down to: show it plainly.
    if not FH.dates.parse(date) then return H.plain_date(date) end

    -- A date that repeats by a frequency in the meta counts down to its next one.
    if attrs["repeat-path"] and attrs["repeat-path"] ~= "" then
        local freq = H.lookup(ctx.value or {}, attrs["repeat-path"])
        if freq == nil or freq == "" then freq = FH.rules.event_repeats(ctx.value or {}) end
        local nxt = freq and FH.dates.next_round(date, freq, today, (ctx.value or {}).skips, (ctx.value or {}).repeats_until) or not freq and date
        -- Nobody is late for an event that is over, nor for a series that has ended.
        if not nxt or nxt < today then
            local last = nxt and FH.dates.parse(H.lookup(ctx.value or {}, "ends_on")) and H.lookup(ctx.value or {}, "ends_on"):sub(1, 10) or nxt
            local on = last and last >= today
            return '<span class="fh-due fh-due--' .. (on and "ok" or "none") .. '" data-fh-due="' .. (on and "ongoing" or "ended") .. '">' .. (on and "ongoing" or nxt and "over" or "ended") .. "</span>"
        end
        local badge = H.due_html(FH.dates.countdown(today, nxt), warn, label, nxt)
        if nxt == date then return badge end
        -- The date beside it is the first of many: to change it changes them all.
        return badge .. ' <span class="fh-muted fh-due__note">The date is the first time. <a href="/plugins/' .. FH.NAME .. "/week?week=" .. FH.dates.week_start(nxt)
            .. '">Change or skip one time</a> on the Week page.</span>'
    end

    local until_path = attrs["until"]
    if until_path and until_path ~= "" then
        local fin = H.lookup(ctx.value or {}, until_path)
        fin = type(fin) == "string" and fin:sub(1, 10) or ""
        local from_start = FH.dates.countdown(today, date)
        if FH.dates.parse(fin) then
            if FH.dates.diff(date, fin) < 0 then
                return '<span class="fh-due fh-due--overdue" data-fh-due="check">check dates: the end is before the start</span>'
            end
            local span = FH.dates.diff(date, fin) + 1
            local length = ' <span class="fh-muted">(' .. span .. (span == 1 and " day" or " days") .. " long)</span>"
            if from_start > 0 then
                return H.due_html(from_start, warn, label, date) .. length
            end
            local to_end = FH.dates.countdown(today, fin)
            if to_end >= 0 then
                return '<span class="fh-due fh-due--ok" data-fh-due="ongoing" title="' .. H.esc(date) .. '">ongoing</span>' .. length
            end
            return '<span class="fh-due fh-due--none" data-fh-due="ended" title="' .. H.esc(fin) .. '">ended</span>' .. length
        end
        if from_start < 0 then
            return '<span class="fh-due fh-due--none" data-fh-due="started" title="' .. H.esc(date) .. '">started</span>'
        end
        return H.due_html(from_start, warn, label, date)
    end

    return H.due_html(FH.dates.countdown(today, date), warn, label, date)
end

-- The heading of a rule's overview section: the label and the window it covers.
function H.rule_heading(rule)
    local text = rule.label .. ": next " .. rule.ahead_days .. " days"
    if rule.attention then text = text .. " and overdue" end
    return text
end

-- Window rows of list-overview ------------------------------------------------

function H.row_date(rule, item)
    if rule.source == "start_date" then
        local s = item.startDate
        return type(s) == "string" and s:sub(1, 10) or nil
    end
    local v = H.lookup(item.meta or {}, rule.field)
    return type(v) == "string" and v:sub(1, 10) or nil
end

function H.overview_item(spec, item, date, meta_html, days, warn)
    return '<li class="fh-item"><span class="fh-item__main"><a href="' .. FH.core.entity_url(spec.kind, math.floor(item.id)) .. '">'
        .. H.esc(item.name) .. '</a></span><span class="fh-item__meta">' .. meta_html .. " "
        .. (days ~= nil and H.due_html(days, warn, nil, date) or "") .. "</span></li>"
end

function H.overview_section(title, items, show_all_url, empty_text)
    local body
    if #items == 0 then
        body = '<p class="fh-muted">' .. H.esc(empty_text) .. "</p>"
    else
        body = '<ul class="fh-list">' .. table.concat(items) .. "</ul>"
    end
    if show_all_url then
        body = body .. '<p class="fh-actions"><a class="fh-btn" href="' .. show_all_url .. '">Show all</a></p>'
    end
    return '<section class="fh-section" aria-label="' .. H.esc(title) .. '"><h2 class="fh-section__title">'
        .. H.esc(title) .. "</h2>" .. body .. "</section>"
end

function H.run_query(query, limit)
    local res, err = mah.db.mrql_query(query, { limit = limit, scope = "global" })
    if not res then return nil, tostring(err) end
    return res.items or {}
end

function H.notice(text)
    return '<p class="fh-notice fh-notice--warn">' .. H.esc(text) .. "</p>"
end

-- Birthdays: persons fetched whole, next occurrence computed here.
function H.overview_person(spec, tax, today)
    local rule = FH.rules.get("person_birthday")
    local items, err = H.run_query(FH.rules.fetch_all_query(rule, tax), 100)
    if not items then return H.notice("Birthdays unavailable: " .. err) end
    local rows = {}
    for _, item in ipairs(items) do
        local meta = item.meta or {}
        local birth = type(meta.birthday) == "string" and meta.birthday:sub(1, 10) or nil
        if birth then
            local unknown = H.truthy(meta.year_unknown)
            local nxt, turns = FH.dates.next_birthday(birth, today, unknown)
            if nxt then rows[#rows + 1] = { item = item, next = nxt, turns = turns } end
        end
    end
    table.sort(rows, function(a, b)
        if a.next ~= b.next then return a.next < b.next end
        return a.item.name < b.item.name
    end)
    local out = {}
    for i = 1, math.min(#rows, 5) do
        local r = rows[i]
        local meta_html = '<span class="fh-muted">' .. H.esc(r.next) .. (r.turns and (", turns " .. r.turns) or "") .. "</span>"
        out[#out + 1] = H.overview_item(spec, r.item, r.next, meta_html, FH.dates.countdown(today, r.next), 30)
    end
    return H.overview_section("Upcoming birthdays", out, nil, "No birthdays recorded yet.")
end

-- Events: repeating ones recur, one-off ones count only while ahead.
function H.overview_event(spec, tax, today)
    local rule = FH.rules.get("event_date")
    local items, err = H.run_query(FH.rules.fetch_all_query(rule, tax), 100)
    if not items then return H.notice("Events unavailable: " .. err) end
    local rows = {}
    for _, item in ipairs(items) do
        local meta = item.meta or {}
        local date = type(meta.date) == "string" and meta.date:sub(1, 10) or nil
        if date and FH.dates.parse(date, true) then
            local when_date
            local freq = FH.rules.event_repeats(meta)
            if freq == "yearly" then
                when_date = FH.dates.next_occurrence(date, today, true)
            elseif freq then
                when_date = FH.dates.next_round(date, freq, today, meta.skips, meta.repeats_until)
            else
                -- nil: a Feb 29 in a year without one cannot be counted, so the
                -- plain date is listed without a badge.
                local days = FH.dates.countdown(today, date)
                if days == nil or days >= 0 then when_date = date end
            end
            if when_date then rows[#rows + 1] = { item = item, next = when_date } end
        end
    end
    table.sort(rows, function(a, b)
        if a.next ~= b.next then return a.next < b.next end
        return a.item.name < b.item.name
    end)
    local out = {}
    for i = 1, math.min(#rows, 6) do
        local r = rows[i]
        local meta_html = '<span class="fh-muted">' .. H.esc(r.next) .. "</span>"
        out[#out + 1] = H.overview_item(spec, r.item, r.next, meta_html, FH.dates.countdown(today, r.next), 30)
    end
    return H.overview_section("Coming up", out, nil, "No upcoming events.")
end

-- Money normalized to a month: monthly x1, quarterly /3, yearly /12.
function H.monthly_amount(billing, amount)
    if billing == "quarterly" then return amount / 3 end
    if billing == "yearly" then return amount / 12 end
    return amount
end

-- Reads a number out of a grouped row, whatever the aggregate's key is called.
function H.row_number(row, needle)
    for k, v in pairs(row) do
        if type(v) == "number" and tostring(k):lower():find(needle, 1, true) then return v end
    end
    return nil
end

function H.row_group(row)
    for k, v in pairs(row) do
        if (type(v) == "string" or v == nil) and tostring(k):lower():find("billing", 1, true) then return v end
    end
    return nil
end

function H.contract_summary(_spec, tax)
    local head = FH.rules.entity_clause("contract", tax)
    local query = head .. " AND " .. FH.rules.CONTRACT_ACTIVE .. " GROUP BY meta.billing COUNT() SUM(meta.cost)"
    local res, err = mah.db.mrql_query(query, { limit = 100, scope = "global" })
    if not res then return H.notice("Contract totals unavailable: " .. tostring(err)) end
    local count, monthly = 0, 0
    for _, row in ipairs(res.rows or {}) do
        count = count + (H.row_number(row, "count") or 0)
        local sum = H.row_number(row, "sum") or 0
        monthly = monthly + H.monthly_amount(H.row_group(row), sum)
    end
    return '<p class="fh-muted">Active contracts: ' .. string.format("%d", count) .. ". Monthly total: "
        .. H.esc(string.format("%.2f", monthly)) .. " " .. H.esc(FH.CURRENCY) .. ".</p>"
end

function H.list_overview_render(ctx)
    local attrs = ctx.attrs or {}
    local spec = FH.carrier[attrs.kind or ""]
    if not spec then return H.notice("list-overview needs kind= to name a carrier, for example kind=\"vehicle\".") end
    local tax = FH.core.taxonomy()
    if not tax or not FH.core.carrier_id(tax, spec.key) then
        return H.notice("Run Family hub setup to enable this overview.")
    end
    local today = mah.util.today()
    if spec.key == "person" then return H.overview_person(spec, tax, today) end
    if spec.key == "event" then return H.overview_event(spec, tax, today) end

    local out = {}
    if spec.key == "contract" then out[#out + 1] = H.contract_summary(spec, tax) end
    for _, rule in ipairs(FH.rules.for_carrier(spec.key)) do
        -- A rule folded into another is fetched by the host rule's query.
        if not rule.fold_into then
            local group = FH.rules.fold_group(rule)
            if #group == 1 then
                local from = FH.rules.reach_from(rule, today)
                local to = FH.dates.add(today, rule.ahead_days)
                local items, err = H.run_query(FH.rules.window_query(rule, tax, from, to), 10)
                out[#out + 1] = H.rule_section(spec, rule, tax, today, items, err)
            else
                -- One query for the whole group; each rule picks its own rows.
                local items, err = H.run_query(FH.rules.folded_query(group, tax, today), 100)
                for _, r in ipairs(group) do
                    local mine = {}
                    for _, item in ipairs(items or {}) do
                        local date = H.row_date(r, item)
                        if date and FH.rules.in_window(r, date, today) then mine[#mine + 1] = item end
                    end
                    table.sort(mine, function(x, y)
                        local dx, dy = H.row_date(r, x), H.row_date(r, y)
                        if dx ~= dy then return dx < dy end
                        return tostring(x.name) < tostring(y.name)
                    end)
                    out[#out + 1] = H.rule_section(spec, r, tax, today, items and mine, err)
                end
            end
        end
    end
    return table.concat(out)
end

-- One rule's section of a list overview, from the rows its window holds (nil
-- items and an error text when the query failed).
function H.rule_section(spec, rule, tax, today, items, err)
    if not items then return H.notice(rule.label .. " unavailable: " .. tostring(err)) end
    local rows = {}
    if rule.id == "todo_due" then
        local open = {}
        for _, item in ipairs(items) do
            item = FH.rules.as_of(item, today)
            if (item.meta or {}).status ~= "done" then open[#open + 1] = item end
        end
        table.sort(open, function(x, y) return tostring(H.row_date(rule, x)) .. tostring(x.name) < tostring(H.row_date(rule, y)) .. tostring(y.name) end)
        items = open
    end
    for i = 1, math.min(#items, 8) do
        local item = items[i]
        local date = H.row_date(rule, item)
        if date and FH.dates.parse(date) then
            local meta_html = '<span class="fh-muted">' .. H.esc(rule.label) .. " " .. H.esc(date) .. "</span>"
            rows[#rows + 1] = H.overview_item(spec, item, date, meta_html, FH.dates.countdown(today, date), 30)
        end
    end
    return H.overview_section(H.rule_heading(rule), rows,
        FH.core.mrql_url(FH.rules.all_query(rule, tax)), "Nothing in this window.")
end

function H.guarded(render)
    return function(ctx)
        FH.begin()
        local ok, result = pcall(render, ctx)
        if ok then return result end
        mah.log("error", "family-hub shortcode failed", { error = tostring(result) })
        return '<span class="fh-muted">unavailable</span>'
    end
end

-- Everybody a memory is about, and the event it is of, each a link.
function H.who_render(ctx)
    local tax = FH.core.taxonomy()
    if not tax or ctx.entity_type ~= "note" then return "" end
    local id = FH.ui.int(ctx.entity_id)
    local found = mah.db.mrql_query("type = note AND id = " .. id, { limit = 1, scope = "global" })
    local row = found and found.items and found.items[1]
    if not row then return "" end
    local function chip(g) return '<a class="fh-chip" href="' .. FH.core.entity_url("group", FH.ui.int(g.id)) .. '">' .. H.esc(g.name) .. "</a>" end
    local out, about, others = {}, FH.memories.people_of({ people = FH.ui.people(tax) }, "note", { row })
    for i, p in ipairs(about[row.id]) do out[i] = chip(p) end
    local event = others[row.id] and FH.memories.events_of({ tax = tax }, { row })[row.id]
    return (#out > 0 and H.fact("Who", table.concat(out, " ")) or "") .. (event and H.fact("Event", chip(event)) or "")
end

-- From somebody's page to the album with what is theirs.
function H.album_render(ctx)
    if ctx.entity_type ~= "group" then return "" end
    local id = FH.ui.int(ctx.entity_id)
    local found = mah.db.mrql_query("type = group AND id = " .. id, { limit = 1, scope = "global" })
    local row = found and found.items and found.items[1]
    if not row then return "" end
    return '<a class="fh-btn fh-btn--tap" href="' .. H.HUB_URL .. "/memories?person=" .. id .. '">Album of ' .. H.esc(FH.ui.first_name(row.name)) .. "</a>"
end

-- Who belongs to somebody, with everything that follows from it, and the way to change it.
function H.kin_render(ctx)
    local tax = FH.core.taxonomy()
    if not tax or ctx.entity_type ~= "group" or not FH.kin.can_read() then return "" end
    local env = { tax = tax, today = mah.util.today(), people = FH.ui.people(tax) }
    return FH.kin.header_html(env, FH.ui.positive_int(ctx.entity_id))
end

function T.register()
    mah.shortcode({
        name = "who",
        label = "Who",
        description = "Everybody a memory is about: its owner and the people among its groups, and the event it is of, each a link. For the header of a Memory. On a public share page it renders nothing.",
        attrs = {},
        examples = { { title = "Who a memory is about", code = "[plugin:family-hub:who]" } },
        notes = { "Only people the viewer may see are named." },
        render = H.guarded(H.who_render),
    })

    mah.shortcode({
        name = "album",
        label = "Album of a person",
        description = "A link from a Person to the memories and photos of that person in the family album.",
        attrs = {},
        examples = { { title = "On a person's page", code = "[plugin:family-hub:album]" } },
        notes = { "Meant for the header of a Person." },
        render = H.guarded(H.album_render),
    })

    mah.shortcode({
        name = "kin",
        label = "Who belongs to a person",
        description = "On the page of a Person: partner, parents, children, brothers and sisters, friends and the like, each a link, with what follows from them (grandparents, aunts and uncles, cousins, in-laws), and a link to the page People, where they are changed. Without any it is that link alone.",
        attrs = {},
        examples = { { title = "On a person's page", code = "[plugin:family-hub:kin]" } },
        notes = { "Meant for the header of a Person.", "Only people the viewer may see are named.", "Runs one query for the people and one read of their relations." },
        render = H.guarded(H.kin_render),
    })

    mah.shortcode({
        name = "due",
        label = "Due badge",
        description = "A countdown badge for a date in the entity's Meta (or a native note date). It counts calendar days from today (the server's local date) and always says the state in words: overdue, due today, due soon, or the days left. A missing or invalid date renders nothing. A trip can pass until= to show ongoing, the duration and a check-dates warning.",
        attrs = {
            { name = "path", type = "string", required = false, description = "Dot path of the date in the entity's Meta, for example cancel_by. Give path or field." },
            { name = "field", type = "string", required = false, description = "A native entity field instead of Meta, for example StartDate on a note." },
            { name = "warn", type = "number", required = false, default = "30", description = "Days before the date from which the badge reads due soon." },
            { name = "repeat", type = "string", required = false, description = "yearly counts down to the next day and month, ignoring the year (birthdays, anniversaries). Feb 29 falls on March 1 in common years." },
            { name = "repeat-when", type = "string", required = false, description = "A Meta path of a boolean; repeat applies only when it is true." },
            { name = "repeat-path", type = "string", required = false, description = "A Meta path of a frequency, as the Repeats field stores it (weekly, monthly, ...). The badge counts down to the next occurrence; an empty frequency is a single date." },
            { name = "until", type = "string", required = false, description = "A Meta path of an end date. Shows ongoing between the two dates, the length in days, and a check-dates warning when the end is before the start." },
            { name = "soon-label", type = "string", required = false, default = "due soon", description = "The words before the countdown while the date is inside the warn window." },
        },
        examples = {
            { title = "Contract deadline", code = '[plugin:family-hub:due path="cancel_by" warn="60"]' },
            { title = "Birthday", code = '[plugin:family-hub:due path="birthday" warn="30" repeat="yearly" soon-label="coming up"]' },
            { title = "Trip", code = '[plugin:family-hub:due path="starts_on" until="ends_on"]' },
        },
        notes = {
            "Each badge is one serialized call on the plugin VM, so a detail header carries at most three.",
            "With the plugin disabled the badge disappears; every date is also shown as an absolute date.",
        },
        render = H.guarded(H.due_render),
    })

    mah.shortcode({
        name = "recipe-allergies",
        label = "Allergies at home",
        description = "On the page of a recipe: names the allergies of the people who live here (Allergies on their Person page) that the name or the ingredients of the recipe mention, as \"Peanuts: Theo\". It compares words, in English and German. Without a match it renders nothing, which does not mean that the recipe is free of anything.",
        attrs = {},
        examples = { { title = "Recipe header", code = "[plugin:family-hub:recipe-allergies]" } },
        notes = {
            "It reads the people as the viewing user. Never put it where a share page renders it: health details are private.",
            "Also says what the recipe takes when it is planned for more people in the next seven days.", "Runs one query each for the people, the recipe and the dinners of the week.",
        },
        render = H.guarded(function(ctx) return FH.week.recipe_allergies(ctx) end),
    })

    mah.shortcode({
        name = "list-overview",
        label = "List overview",
        description = "The overview block of a Family hub list header: what is coming up, what is overdue and what needs attention for one carrier. It runs one rule-driven query per date rule of the carrier (people and events are fetched whole, because their next occurrence is computed here) and links to the full list on the MRQL page. The contract overview adds the active count and the monthly total from one grouped query, and lists renewals in the next 60 days from the same query as the cancel-by dates.",
        attrs = {
            { name = "kind", type = "string", required = true, description = "The carrier key: person, event, trip, contract, vehicle, project, id_document, receipt, medical_record, visit_log or itinerary." },
        },
        examples = {
            { title = "Vehicles", code = '[plugin:family-hub:list-overview kind="vehicle"]' },
            { title = "Birthdays", code = '[plugin:family-hub:list-overview kind="person"]' },
        },
        notes = {
            "Meant for the CustomListHeader of the carrier; it queries globally as the viewing user.",
            "Dates come from the same rules as the hub and the saved queries.",
        },
        render = H.guarded(H.list_overview_render),
    })
end
