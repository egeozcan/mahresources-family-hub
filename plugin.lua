-- GENERATED FILE: do not edit. Edit src/*.lua and run scripts/build.sh.
-- Family Hub, a mahresources plugin. AGPL-3.0-or-later, see LICENSE.

-- ===== src/00-manifest.lua =====
do
-- Family Hub: a mahresources plugin that provisions a household taxonomy
-- (group categories, note types, resource categories, relation types, tags and
-- saved queries), gives each carrier a template set, and serves an overview hub.
--
-- This file is generated from src/*.lua by scripts/build.sh. Top-level code in
-- every source file must be pure: the host runs plugin.lua once at discovery
-- and again at load, and the two manifests must match. All module state lives in
-- the FH table, because the plugin VM caps locals per function and upvalues.

plugin = {
    name = "family-hub",
    label = "Family hub",
    version = "0.1.0",
    description = "Household taxonomy, templates and an overview hub for family notes, documents and plans",
    api_version = 1,
    capabilities = { "db:read", "db:write", "kv", "api", "pages", "render", "inject" },
    settings = {
        {
            name = "auto_categorize_photos",
            type = "boolean",
            label = "Auto-categorize photos",
            default = false,
        },
    },
}

FH = FH or {}

-- Constants. The currency and the zone are code-level on purpose: they feed the
-- generated templates (money formatting, the `tz=` of the built-in age format),
-- so changing them means editing this file and re-running setup.
FH.NAME = "family-hub"
FH.VERSION = "0.1.0"
FH.CURRENCY = "EUR"
FH.TZ = "Europe/Berlin"

-- Shape version of what setup stores in kv. Bump when cfg_taxonomy changes shape.
FH.TAXONOMY_VERSION = 1

-- Names of the host entities setup reads or writes. Kept in one place so a
-- typo cannot split the plugin and its tests.
FH.KV_TAXONOMY = "cfg_taxonomy"
FH.KV_LEDGER = "ledger"
FH.TOO_OLD = "this mahresources is too old; update it first"
end

-- ===== src/10-core.lua =====
do
-- Core helpers: small utilities, an order-preserving JSON encoder, civil-date
-- math, and the lookups every other part of the plugin shares. Nothing here
-- touches `mah` at load time.

FH.util = FH.util or {}
FH.json = FH.json or {}
FH.dates = FH.dates or {}
FH.core = FH.core or {}

-- ---------------------------------------------------------------------------
-- Utilities
-- ---------------------------------------------------------------------------

function FH.util.trim(s)
    if s == nil then return "" end
    return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

function FH.util.is_empty(s)
    return s == nil or s == ""
end

function FH.util.starts_with(s, prefix)
    return type(s) == "string" and s:sub(1, #prefix) == prefix
end

function FH.util.copy(t)
    local out = {}
    for k, v in pairs(t or {}) do out[k] = v end
    return out
end

-- Sorted string keys, so output never depends on Lua's table iteration order.
function FH.util.sorted_keys(t)
    local keys = {}
    for k in pairs(t or {}) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    return keys
end

function FH.util.contains(list, value)
    for _, v in ipairs(list or {}) do
        if v == value then return true end
    end
    return false
end

-- HTML-escapes text. mah.html_escape also escapes square brackets, so data can
-- never smuggle shortcode syntax into a template. The fallback keeps the unit
-- tests, which run without a host, honest about the same rule.
function FH.util.esc(s)
    s = tostring(s == nil and "" or s)
    if mah and mah.html_escape then return mah.html_escape(s) end
    return (s:gsub("[&<>\"'%[%]]", {
        ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;",
        ["'"] = "&#39;", ["["] = "&#91;", ["]"] = "&#93;",
    }))
end

-- Percent-encodes a query-string component.
function FH.util.url_encode(s)
    return (tostring(s == nil and "" or s):gsub("[^%w%-_%.~]", function(c)
        return string.format("%%%02X", string.byte(c))
    end))
end

function FH.util.sha256(s)
    return mah.util.sha256(s)
end

-- ---------------------------------------------------------------------------
-- Order-preserving JSON
--
-- mah.json.encode writes object keys in sorted order, which would put a schema's
-- form fields in alphabetical order. The meta-schema form renders properties in
-- the order they appear in the JSON text, so schemas are written by this encoder.
-- An ordered object is made with FH.json.object() and filled with FH.json.set().
-- Plain tables with string keys encode with sorted keys; tables that have a
-- positive length encode as arrays, and FH.json.array() marks an empty one.
-- ---------------------------------------------------------------------------

local ESCAPES = {
    ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
    ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function json_string(s)
    return '"' .. s:gsub('[%c"\\]', function(c)
        return ESCAPES[c] or string.format("\\u%04x", string.byte(c))
    end) .. '"'
end

local function json_number(n)
    if n ~= n or n == math.huge or n == -math.huge then return "null" end
    if n == math.floor(n) and math.abs(n) < 1e15 then
        return string.format("%d", n)
    end
    return string.format("%.14g", n)
end

function FH.json.object()
    return { __fh_object = true, keys = {}, vals = {} }
end

function FH.json.array(list)
    local t = list or {}
    t.__fh_array = true
    return t
end

-- Sets (or replaces) a key on an ordered object, keeping first-set order.
function FH.json.set(obj, key, value)
    if value == nil then return obj end
    if obj.vals[key] == nil then obj.keys[#obj.keys + 1] = key end
    obj.vals[key] = value
    return obj
end

function FH.json.encode(v)
    local t = type(v)
    if v == nil then return "null" end
    if t == "string" then return json_string(v) end
    if t == "number" then return json_number(v) end
    if t == "boolean" then return v and "true" or "false" end
    if t ~= "table" then error("cannot encode " .. t) end

    if v.__fh_object then
        local parts = {}
        for _, k in ipairs(v.keys) do
            parts[#parts + 1] = json_string(k) .. ":" .. FH.json.encode(v.vals[k])
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end

    if v.__fh_array or #v > 0 then
        local parts = {}
        for i = 1, #v do parts[i] = FH.json.encode(v[i]) end
        return "[" .. table.concat(parts, ",") .. "]"
    end

    local parts = {}
    for _, k in ipairs(FH.util.sorted_keys(v)) do
        if k ~= "__fh_array" then
            parts[#parts + 1] = json_string(tostring(k)) .. ":" .. FH.json.encode(v[k])
        end
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

-- Canonical form of a JSON text (keys sorted), or the text itself when it does
-- not decode. Used to compare section configs that a database may re-serialize.
function FH.json.canonical(text)
    if text == nil or text == "" then return "" end
    local ok, decoded = pcall(mah.json.decode, text)
    if not ok or type(decoded) ~= "table" then return text end
    local ok2, out = pcall(mah.json.encode, decoded)
    if not ok2 then return text end
    return out
end

-- ---------------------------------------------------------------------------
-- Civil dates
--
-- Lua in the plugin sandbox has no os library, so the plugin carries its own
-- calendar math (days-from-civil, after Howard Hinnant). Dates are ISO strings
-- "YYYY-MM-DD"; a datetime-shaped value is read by its first ten characters.
-- "Today" is passed in by the caller (mah.util.today() in production), which
-- keeps every function here pure and testable.
-- ---------------------------------------------------------------------------

local D = FH.dates

-- Machine values of the Residence trash_days enum, indexed from Sunday = 1.
D.WEEKDAYS = { "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday" }

local DAYS_IN_MONTH = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

function D.is_leap(y)
    return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0
end

function D.days_in_month(y, m)
    if m == 2 and D.is_leap(y) then return 29 end
    return DAYS_IN_MONTH[m]
end

function D.fmt(y, m, d)
    return string.format("%04d-%02d-%02d", y, m, d)
end

-- Parses the leading YYYY-MM-DD of a string. With `lenient_feb29`, Feb 29 is
-- accepted in any year: a person whose birth year is unknown has a placeholder
-- year, and the day and month are all that count.
-- Returns year, month, day (numbers) or nil.
function D.parse(s, lenient_feb29)
    if type(s) ~= "string" then return nil end
    local y, m, d = s:match("^(%d%d%d%d)-(%d%d)-(%d%d)")
    if not y then return nil end
    y, m, d = tonumber(y), tonumber(m), tonumber(d)
    if m < 1 or m > 12 or d < 1 then return nil end
    local limit = D.days_in_month(y, m)
    if lenient_feb29 and m == 2 then limit = 29 end
    if d > limit then return nil end
    return y, m, d
end

-- Days since 1970-01-01 for a civil date.
function D.to_days(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = m + (m > 2 and -3 or 9)
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

function D.from_days(z)
    z = z + 719468
    local era = math.floor(z / 146097)
    local doe = z - era * 146097
    local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
    local y = yoe + era * 400
    local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
    local mp = math.floor((5 * doy + 2) / 153)
    local d = doy - math.floor((153 * mp + 2) / 5) + 1
    local m = mp < 10 and mp + 3 or mp - 9
    if m <= 2 then y = y + 1 end
    return y, m, d
end

-- Day number of an ISO date string, or nil.
function D.days(iso)
    local y, m, d = D.parse(iso)
    if not y then return nil end
    return D.to_days(y, m, d)
end

function D.iso(days)
    return D.fmt(D.from_days(days))
end

function D.add(iso, n)
    local z = D.days(iso)
    if not z then return nil end
    return D.iso(z + n)
end

-- Whole days from a to b (positive when b is later), or nil for a bad date.
function D.diff(a, b)
    local za, zb = D.days(a), D.days(b)
    if not za or not zb then return nil end
    return zb - za
end

-- 0 = Sunday .. 6 = Saturday.
function D.weekday(iso)
    local z = D.days(iso)
    if not z then return nil end
    return (z + 4) % 7
end

function D.weekday_name(iso)
    local w = D.weekday(iso)
    if not w then return nil end
    return D.WEEKDAYS[w + 1]
end

-- The day and month a yearly date falls on in year `y`. Feb 29 moves to March 1
-- in a common year, which is also what the host's built-in age format does, so
-- the hub and a detail page always agree on when someone turns a year older.
local function occurrence_in(m, d, y)
    if m == 2 and d == 29 and not D.is_leap(y) then return 3, 1 end
    return m, d
end

-- Full years elapsed on `on_iso` since `birth_iso`. nil when the birth year is
-- unknown (`year_unknown`), when either date is bad, or when the person is not
-- born yet.
function D.age_on(birth_iso, on_iso, year_unknown)
    if year_unknown then return nil end
    local by, bm, bd = D.parse(birth_iso)
    local oy, om, od = D.parse(on_iso)
    if not by or not oy then return nil end
    local age = oy - by
    local m, d = occurrence_in(bm, bd, oy)
    if om < m or (om == m and od < d) then age = age - 1 end
    if age < 0 then return nil end
    return age
end

-- The next date on or after `today_iso` on which a yearly date recurs, and the
-- number of years since its first occurrence (nil when that is not meaningful).
function D.next_occurrence(iso, today_iso, ignore_year)
    local by, bm, bd = D.parse(iso, ignore_year)
    local ty, tm, td = D.parse(today_iso)
    if not by or not ty then return nil end
    local y = ty
    local m, d = occurrence_in(bm, bd, y)
    if tm > m or (tm == m and td > d) then
        y = y + 1
        m, d = occurrence_in(bm, bd, y)
    end
    local years = nil
    if not ignore_year and y >= by then years = y - by end
    return D.fmt(y, m, d), years
end

-- Next birthday and the age turned on it. With `year_unknown` the typed year is
-- ignored entirely and no age is returned.
function D.next_birthday(birth_iso, today_iso, year_unknown)
    local nxt, years = D.next_occurrence(birth_iso, today_iso, year_unknown and true or false)
    if not nxt then return nil end
    if year_unknown then return nxt, nil end
    return nxt, years
end

-- ---------------------------------------------------------------------------
-- Repeats. A repeating date is its first day plus a frequency, so an occurrence
-- never drifts: "monthly" on the 31st is the 30th in June and the 31st again in
-- July. Yearly keeps the birthday rule (Feb 29 is March 1 in a common year).
-- ---------------------------------------------------------------------------

D.REPEAT_DAYS = { daily = 1, weekly = 7, biweekly = 14 }

-- The first occurrence of a repeating date on or after `from_iso`. A frequency
-- that is nil, "" or unknown does not repeat: the date itself, or nil once it has
-- passed.
function D.next_repeat(start_iso, freq, from_iso)
    local start, from = D.days(start_iso), D.days(from_iso)
    if not start or not from then return nil end
    if start >= from then return D.iso(start) end
    local step = D.REPEAT_DAYS[freq]
    if step then
        return D.iso(start + math.ceil((from - start) / step) * step)
    end
    if freq == "monthly" then
        local _, _, day = D.parse(start_iso)
        local y, m = D.parse(from_iso)
        for _ = 1, 2 do
            local candidate = D.fmt(y, m, math.min(day, D.days_in_month(y, m)))
            if D.days(candidate) >= from then return candidate end
            m = m + 1
            if m > 12 then y, m = y + 1, 1 end
        end
    end
    if freq == "yearly" then return (D.next_occurrence(start_iso, from_iso, false)) end
    return nil
end

-- Every occurrence of a date in [from, to_exclusive), oldest first.
function D.occurrences(start_iso, freq, from_iso, to_exclusive)
    local out = {}
    local to = D.days(to_exclusive)
    local at = D.next_repeat(start_iso, freq, from_iso)
    while at and to and D.days(at) < to and #out < 400 do
        out[#out + 1] = at
        at = D.next_repeat(start_iso, freq, D.add(at, 1))
    end
    return out
end

-- The Monday of the week a date lies in.
function D.week_start(iso)
    local w = D.weekday(iso)
    if not w then return nil end
    return D.add(iso, -((w + 6) % 7))
end

-- Days from today to a date (negative when it has passed).
function D.countdown(today_iso, target_iso)
    return D.diff(today_iso, target_iso)
end

-- "today", "tomorrow", "in 12 days", "1 day overdue", "3 days overdue".
function D.relative_text(days)
    if days == nil then return "" end
    if days == 0 then return "today" end
    if days == 1 then return "tomorrow" end
    if days > 1 then return string.format("in %d days", days) end
    if days == -1 then return "1 day overdue" end
    return string.format("%d days overdue", -days)
end

-- Coarse grouping for a countdown: overdue, this_week (today through day 6),
-- this_month (day 7 through 29) and later (day 30 on).
function D.bucket(days)
    if days < 0 then return "overdue" end
    if days <= 6 then return "this_week" end
    if days <= 29 then return "this_month" end
    return "later"
end

-- The half-open interval [from, to) that starts `back` days before today and
-- ends `ahead` days after it (today is day 0, so ahead = 60 includes day 59).
function D.window(today_iso, ahead, back)
    local from = D.add(today_iso, -(back or 0))
    local to = D.add(today_iso, ahead)
    return from, to
end

function D.month_start(iso)
    local y, m = D.parse(iso)
    if not y then return nil end
    return D.fmt(y, m, 1)
end

function D.month_end_exclusive(iso)
    local y, m = D.parse(iso)
    if not y then return nil end
    return D.add(D.fmt(y, m, D.days_in_month(y, m)), 1)
end

function D.ym(iso)
    local y, m = D.parse(iso)
    if not y then return nil end
    return string.format("%04d-%02d", y, m)
end

-- Moves a "YYYY-MM" string by whole months.
function D.shift_month(ym, delta)
    local y, m = tostring(ym):match("^(%d%d%d%d)-(%d%d)$")
    if not y then return nil end
    local index = tonumber(y) * 12 + (tonumber(m) - 1) + delta
    return string.format("%04d-%02d", math.floor(index / 12), index % 12 + 1)
end

D.MIN_YEAR = 1900
D.MAX_YEAR = 9998

-- "YYYY-MM" to the first day of that month, or nil (also outside MIN_YEAR..MAX_YEAR).
function D.parse_ym(ym)
    local y, m = tostring(ym or ""):match("^(%d%d%d%d)-(%d%d)$")
    if not y then return nil end
    m = tonumber(m)
    if m < 1 or m > 12 then return nil end
    -- A year far outside any household's dates would run the 24 queries over a
    -- window the date helpers cannot format (9999-12 plus a day is year 10000).
    y = tonumber(y)
    if y < D.MIN_YEAR or y > D.MAX_YEAR then return nil end
    return D.fmt(y, m, 1)
end

-- A quoted ISO date for use inside an MRQL query, or nil when the value is not
-- a date. Queries built in Lua inline these instead of $params (an unquoted
-- param is coerced to a date and matches no meta string), and a value that
-- parsed as a date cannot carry a quote, so it cannot inject anything.
function D.lit(iso)
    local y, m, d = D.parse(iso)
    if not y then return nil end
    local rest = iso:sub(11)
    if rest ~= "" and not rest:match("^[T ]") then return nil end
    return '"' .. D.fmt(y, m, d) .. '"'
end

-- ---------------------------------------------------------------------------
-- Core lookups shared by setup, the templates and the hub
-- ---------------------------------------------------------------------------

-- The setup cache (ids of everything setup provisioned), or nil before setup.
function FH.core.taxonomy()
    local tax = mah.kv.get(FH.KV_TAXONOMY)
    if type(tax) ~= "table" then return nil end
    return tax
end

local KIND_BUCKET = { group = "groups", note = "notes", resource = "resources" }
FH.core.KIND_BUCKET = KIND_BUCKET

-- Id of a carrier (by its spec key) in a taxonomy table, or nil.
function FH.core.carrier_id(tax, key)
    local spec = FH.carrier and FH.carrier[key]
    if not spec or type(tax) ~= "table" then return nil end
    local bucket = tax[KIND_BUCKET[spec.kind]]
    return bucket and bucket[key] or nil
end

-- True when the principal may administer the plugin. With auth off there is no
-- principal and everyone is an implicit administrator.
function FH.core.is_admin(ctx)
    local p = ctx and ctx.principal
    if p == nil then return true end
    return p.isAdmin == true or p.superUser == true
end

-- Link to the quick-add form of a carrier, preselecting it.
function FH.core.new_url(spec, id)
    if spec.kind == "group" then return "/group/new?CategoryId=" .. id end
    if spec.kind == "note" then return "/note/new?NoteTypeId=" .. id end
    return "/resource/new?ResourceCategoryId=" .. id
end

-- Link to the list page filtered to one carrier.
function FH.core.list_url(spec, id)
    if spec.kind == "group" then return "/groups?Categories=" .. id end
    if spec.kind == "note" then return "/notes?NoteTypeId=" .. id end
    return "/resources?ResourceCategoryId=" .. id
end

-- Link to the entity's detail page.
function FH.core.entity_url(kind, id)
    return "/" .. kind .. "?id=" .. id
end

-- Link that runs an MRQL query on the /mrql page (it reads ?q= and auto-runs).
function FH.core.mrql_url(query)
    return "/mrql?q=" .. FH.util.url_encode(query)
end

-- Reports which of the host features this plugin needs are missing. The list
-- calls were added for this plugin; without them setup, the saved queries and
-- the hub cannot work. Returns ok, missing-list.
function FH.core.host_check()
    local missing = {}
    if mah.db == nil then
        missing[#missing + 1] = "mah.db"
    else
        if mah.db.list_saved_mrql_queries == nil then missing[#missing + 1] = "mah.db.list_saved_mrql_queries" end
        if mah.db.create_saved_mrql_query == nil then missing[#missing + 1] = "mah.db.create_saved_mrql_query" end
        if mah.db.list_relation_types == nil then missing[#missing + 1] = "mah.db.list_relation_types" end
        if mah.db.transaction == nil then missing[#missing + 1] = "mah.db.transaction" end
    end
    return #missing == 0, missing
end

-- Probes the additive mrql_query item keys (categoryId, noteTypeId,
-- resourceCategoryId) on whatever entities exist. An empty library proves
-- nothing, so it passes; the first entity that has a carrier but lacks its key
-- fails the check. Returns ok, missing-key-list.
function FH.core.probe_item_keys()
    local missing = {}
    local checks = {
        { query = "type = group AND category > 0", key = "categoryId" },
        { query = "type = note AND noteType > 0", key = "noteTypeId" },
        { query = "type = resource AND category > 0", key = "resourceCategoryId" },
    }
    for _, c in ipairs(checks) do
        local result = mah.db.mrql_query(c.query, { limit = 1, scope = "global" })
        local item = result and result.items and result.items[1]
        if item and item[c.key] == nil then missing[#missing + 1] = c.key end
    end
    return #missing == 0, missing
end
end

-- ===== src/11-taxonomy.lua =====
do
-- The taxonomy: 25 carriers (8 group categories, 10 note types, 7 resource
-- categories) with their meta fields, plus the relation types, tags and saved
-- query definitions. Everything is data. Setup turns each carrier spec into a
-- MetaSchema, a SectionConfig and (through FH.templates) its template slots.
--
-- Carrier spec shape, shared with the template and hub code:
--   key          snake_case, unique across all kinds; the key in cfg_taxonomy
--   kind         "group" | "note" | "resource"
--   name         exact host name ("Gift Idea")
--   plural       display plural ("Gift ideas")
--   emoji        default avatar glyph
--   family       accent family: "people" | "household" | "admin" | "plans"
--   description  one sentence, written to the host entity
--   fields       ordered array of field specs (below)
--   hub          true when the hub reads this carrier
--   shareable    notes only: ApplyTemplatesToShares is on
--   section_config  table, or nil
--
-- Field spec shape:
--   key, label, type          type: string | date | boolean | number | integer
--                             | uri | email | enum | array_enum | object
--                             | array_object
--   format       display hint for templates: date | currency | link | email
--                | pill | pills | bool | text (derived when omitted)
--   options      enum / array_enum: array of { value, label, color }
--   fields       object / array_object: nested field specs
--   card         true when the field is safe on hover cards, summaries, list
--                cells and MRQL cards
--   key_fact     true when the detail header's fact grid leads with it
--   sensitive    true for fields that appear only on the detail page and never
--                on a share-eligible header
--   description  help text written into the schema
--   min, max, max_length   schema constraints

FH.fields = FH.fields or {}
-- Data tables are rebuilt on every load, so running plugin.lua twice (discovery,
-- then load) never appends to them twice.
FH.carriers = {}
FH.carrier = {}
FH.schema = FH.schema or {}

local F = FH.fields

-- ---------------------------------------------------------------------------
-- Field constructors
-- ---------------------------------------------------------------------------

local function field(key, label, ftype, o)
    local f = { key = key, label = label, type = ftype }
    for k, v in pairs(o or {}) do f[k] = v end
    return f
end

-- An enum option. Machine values are stable snake_case; labels are display text.
function F.opt(value, label, color)
    return { value = value, label = label, color = color }
end

function F.string(key, label, o) return field(key, label, "string", o) end
function F.date(key, label, o) return field(key, label, "date", o) end
function F.boolean(key, label, o) return field(key, label, "boolean", o) end
function F.integer(key, label, o) return field(key, label, "integer", o) end
function F.uri(key, label, o) return field(key, label, "uri", o) end
function F.email(key, label, o) return field(key, label, "email", o) end
function F.enum(key, label, options, o)
    local f = field(key, label, "enum", o)
    f.options = options
    return f
end
function F.array_enum(key, label, options, o)
    local f = field(key, label, "array_enum", o)
    f.options = options
    return f
end
function F.object(key, label, fields, o)
    local f = field(key, label, "object", o)
    f.fields = fields
    return f
end
function F.array_object(key, label, fields, o)
    local f = field(key, label, "array_object", o)
    f.fields = fields
    return f
end

-- Money is a number of the plugin currency, never negative.
function F.money(key, label, o)
    local f = field(key, label, "number", o)
    f.money = true
    f.min = 0
    f.description = f.description or (FH.CURRENCY)
    return f
end

local opt = F.opt

local STATUS_COLORS = {
    grey = "#57534e",
    blue = "#1d4ed8",
    amber = "#b45309",
    green = "#15803d",
    red = "#b91c1c",
}
FH.STATUS_COLORS = STATUS_COLORS

-- ---------------------------------------------------------------------------
-- Carrier definitions
-- ---------------------------------------------------------------------------

local function carrier(spec)
    FH.carriers[#FH.carriers + 1] = spec
    FH.carrier[spec.key] = spec
end

local WEEKDAY_OPTIONS = {
    opt("monday", "Monday"), opt("tuesday", "Tuesday"), opt("wednesday", "Wednesday"),
    opt("thursday", "Thursday"), opt("friday", "Friday"), opt("saturday", "Saturday"),
    opt("sunday", "Sunday"),
}
FH.WEEKDAY_OPTIONS = WEEKDAY_OPTIONS

-- How often a dated entry comes back. The values are the frequencies of
-- FH.dates.next_repeat.
local REPEAT_OPTIONS = {
    opt("weekly", "Every week"), opt("biweekly", "Every 2 weeks"), opt("monthly", "Every month"),
    opt("yearly", "Every year"),
}
FH.REPEAT_OPTIONS = REPEAT_OPTIONS

-- Groups ---------------------------------------------------------------------
-- Every group carrier turns the host's native Relations panel off because its
-- generated detail footer renders [relations] itself (see FH.templates).

carrier({
    key = "person", kind = "group", name = "Person", plural = "People",
    emoji = "🧑", family = "people", hub = true,
    description = "A member of the household, a relative or a friend.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    fields = {
        F.date("birthday", "Birthday", { card = true, key_fact = true,
            description = "If the birth year is unknown, enter any date and tick the box below. 1904 is a leap year, so February 29 works." }),
        F.boolean("year_unknown", "Birth year unknown", { description = "Hides the age and ignores the year typed above." }),
        F.enum("role", "Role", {
            opt("parent", "Parent"), opt("child", "Child"), opt("partner", "Partner"),
            opt("grandparent", "Grandparent"), opt("relative", "Relative"),
            opt("friend", "Friend"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("emoji", "Emoji", { max_length = 16, card = true, description = "Shown as the avatar." }),
        F.string("phone", "Phone", { card = true }),
        F.email("email", "Email", { card = true }),
        F.object("health", "Health", {
            F.string("allergies", "Allergies", { sensitive = true }),
            F.enum("blood_type", "Blood type", {
                opt("a_pos", "A+"), opt("a_neg", "A-"), opt("b_pos", "B+"), opt("b_neg", "B-"),
                opt("ab_pos", "AB+"), opt("ab_neg", "AB-"), opt("o_pos", "O+"), opt("o_neg", "O-"),
            }, { sensitive = true }),
            F.string("insurer", "Health insurer"),
            F.string("insurance_number", "Insurance number", { sensitive = true }),
        }, { sensitive = true }),
        F.object("sizes", "Sizes", {
            F.string("clothing", "Clothing size"),
            F.string("shoe", "Shoe size"),
        }),
    },
})

carrier({
    key = "residence", kind = "group", name = "Residence", plural = "Residences",
    emoji = "🏠", family = "household", hub = true,
    description = "A home: where the household lives, or a holiday home.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    fields = {
        F.enum("kind", "Kind", {
            opt("apartment", "Apartment"), opt("house", "House"),
            opt("holiday_home", "Holiday home"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("address", "Address", { card = true, key_fact = true }),
        F.string("landlord", "Landlord"),
        F.string("landlord_phone", "Landlord phone"),
        F.date("moved_in", "Moved in", { key_fact = true }),
        F.string("wifi_name", "Wi-Fi name"),
        F.array_enum("trash_days", "Bin days", WEEKDAY_OPTIONS, { description = "The weekdays the bins go out." }),
        F.string("electricity_meter", "Electricity meter", { sensitive = true }),
        F.string("gas_meter", "Gas meter", { sensitive = true }),
        F.string("water_meter", "Water meter", { sensitive = true }),
    },
})

carrier({
    key = "vehicle", kind = "group", name = "Vehicle", plural = "Vehicles",
    emoji = "🚗", family = "household", hub = true,
    description = "A car, bike or other vehicle the household owns.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    fields = {
        F.enum("kind", "Kind", {
            opt("car", "Car"), opt("motorbike", "Motorbike"), opt("bike", "Bike"),
            opt("e_bike", "E-bike"), opt("scooter", "Scooter"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("make_model", "Make and model", { card = true, key_fact = true }),
        F.string("plate", "Plate", { card = true, key_fact = true }),
        F.string("vin", "VIN", { sensitive = true }),
        F.date("next_inspection", "Next inspection", { card = true, key_fact = true }),
        F.date("next_service", "Next service", { key_fact = true }),
    },
})

carrier({
    key = "contract", kind = "group", name = "Contract", plural = "Contracts",
    emoji = "📄", family = "admin", hub = true,
    description = "An insurance, utility, subscription or other recurring agreement.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    fields = {
        F.enum("kind", "Kind", {
            opt("insurance", "Insurance"), opt("utilities", "Utilities"),
            opt("internet_phone", "Internet & phone"), opt("streaming", "Streaming"),
            opt("membership", "Membership"), opt("loan", "Loan"), opt("rent", "Rent"),
            opt("other", "Other"),
        }, { card = true }),
        F.enum("status", "Status", {
            opt("active", "Active", STATUS_COLORS.green),
            opt("cancelled", "Cancelled", STATUS_COLORS.amber),
            opt("ended", "Ended", STATUS_COLORS.grey),
        }, { card = true, key_fact = true, description = "A contract with no status counts as active." }),
        F.string("provider", "Provider", { card = true, key_fact = true }),
        F.string("customer_number", "Customer number", { sensitive = true }),
        F.money("cost", "Cost", { card = true, key_fact = true,
            description = FH.CURRENCY .. ", per billing period." }),
        F.enum("billing", "Billing", {
            opt("monthly", "Monthly"), opt("quarterly", "Quarterly"), opt("yearly", "Yearly"),
        }, { key_fact = true, description = "A contract with no billing period counts as monthly." }),
        F.date("starts_on", "Starts on"),
        F.date("renews_on", "Renews on", { key_fact = true }),
        F.boolean("auto_renews", "Renews automatically"),
        F.date("cancel_by", "Cancel by", { card = true, key_fact = true,
            description = "The last day to cancel. Reminders and the hub use this date." }),
        F.uri("portal_url", "Customer portal"),
    },
})

carrier({
    key = "institution", kind = "group", name = "Institution", plural = "Institutions",
    emoji = "🏛️", family = "admin", hub = false,
    description = "A school, doctor, authority, bank or employer.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    fields = {
        F.enum("kind", "Kind", {
            opt("school", "School"), opt("kindergarten", "Kindergarten"), opt("doctor", "Doctor"),
            opt("dentist", "Dentist"), opt("hospital", "Hospital"), opt("authority", "Authority"),
            opt("bank", "Bank"), opt("employer", "Employer"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("contact_person", "Contact person", { card = true }),
        F.string("phone", "Phone", { card = true, key_fact = true }),
        F.email("email", "Email"),
        F.uri("website", "Website"),
        F.string("address", "Address", { key_fact = true }),
        F.string("opening_hours", "Opening hours"),
        F.string("client_number", "Client number", { sensitive = true }),
    },
})

carrier({
    key = "trip", kind = "group", name = "Trip", plural = "Trips",
    emoji = "✈️", family = "plans", hub = true,
    description = "A journey, from the first idea to the booked plan.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    fields = {
        F.enum("status", "Status", {
            opt("idea", "Idea", STATUS_COLORS.grey),
            opt("planned", "Planned", STATUS_COLORS.blue),
            opt("booked", "Booked", STATUS_COLORS.green),
            opt("done", "Done", STATUS_COLORS.grey),
        }, { card = true, key_fact = true }),
        F.string("destination", "Destination", { card = true, key_fact = true }),
        F.date("starts_on", "Starts on", { card = true, key_fact = true }),
        F.date("ends_on", "Ends on", { key_fact = true }),
        F.money("budget", "Budget", { key_fact = true }),
        F.money("spent", "Spent", { key_fact = true }),
        F.array_object("bookings", "Bookings", {
            F.string("what", "What"),
            F.string("code", "Booking code", { sensitive = true }),
            F.uri("url", "Link"),
        }, { sensitive = true }),
    },
})

carrier({
    key = "event", kind = "group", name = "Event", plural = "Events",
    emoji = "🎉", family = "plans", hub = true,
    description = "An appointment, a practice, a shift, a party or a holiday. The owner is the person it is about. Birthdays live on the Person.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    fields = {
        F.enum("kind", "Kind", {
            opt("appointment", "Appointment"), opt("activity", "Activity"), opt("shift", "Work or shift"),
            opt("party", "Party"), opt("holiday", "Holiday"), opt("anniversary", "Anniversary"),
            opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.date("date", "Date", { card = true, key_fact = true }),
        F.string("time", "Time", { max_length = 5, card = true, key_fact = true, description = "24-hour clock, for example 15:30. Leave empty for an all-day event." }),
        F.date("ends_on", "Last day", { key_fact = true, description = "Only for an event of several days." }),
        F.enum("repeats", "Repeats", REPEAT_OPTIONS, { key_fact = true, description = "Counted from the date above." }),
        F.string("location", "Location", { card = true, key_fact = true }),
    },
})

carrier({
    key = "project", kind = "group", name = "Project", plural = "Projects",
    emoji = "🛠️", family = "plans", hub = true,
    description = "Something to get done: renovation, move, a purchase.",
    section_config = { metaJson = false, relations = { state = "off" }, relatedEntities = { state = "collapsed" } },
    fields = {
        F.enum("status", "Status", {
            opt("idea", "Idea", STATUS_COLORS.grey),
            opt("active", "Active", STATUS_COLORS.blue),
            opt("paused", "Paused", STATUS_COLORS.amber),
            opt("done", "Done", STATUS_COLORS.green),
        }, { card = true, key_fact = true }),
        F.date("due", "Due", { card = true, key_fact = true }),
        F.money("budget", "Budget", { key_fact = true }),
        F.money("spent", "Spent", { key_fact = true }),
    },
})

-- Notes ------------------------------------------------------------------------

carrier({
    key = "todo", kind = "note", name = "To-do", plural = "To-dos",
    emoji = "☑️", family = "household", hub = true, shareable = false,
    description = "One job for one person. The owner is whoever does it.",
    section_config = { metaJson = false },
    fields = {
        F.enum("status", "Status", {
            opt("open", "Open", STATUS_COLORS.blue),
            opt("done", "Done", STATUS_COLORS.green),
        }, { card = true, key_fact = true, description = "A to-do with no status counts as open." }),
        F.date("due", "Due", { card = true, key_fact = true }),
        F.enum("repeats", "Repeats", {
            opt("daily", "Every day"), opt("weekly", "Every week"), opt("biweekly", "Every 2 weeks"),
            opt("monthly", "Every month"), opt("yearly", "Every year"),
        }, { card = true, key_fact = true, description = "Ticking it off on the hub moves the due date to the next one." }),
        F.date("done_on", "Last done", { key_fact = true }),
    },
})

carrier({
    key = "week_plan", kind = "note", name = "Week Plan", plural = "Week plans",
    emoji = "🗓️", family = "plans", hub = false, shareable = false,
    description = "The dinners of one week, and a few lines about how it went. The Week page of the hub writes it.",
    section_config = { metaJson = false },
    fields = {
        F.date("week_of", "Week of", { card = true, key_fact = true, description = "The Monday of the week." }),
        F.object("dinners", "Dinners", {
            F.string("monday", "Monday"), F.string("tuesday", "Tuesday"), F.string("wednesday", "Wednesday"),
            F.string("thursday", "Thursday"), F.string("friday", "Friday"), F.string("saturday", "Saturday"),
            F.string("sunday", "Sunday"),
        }, { key_fact = true, description = "A dinner named like a recipe links to that recipe." }),
        F.date("reviewed_on", "Reviewed on"),
    },
})

carrier({
    key = "recipe", kind = "note", name = "Recipe", plural = "Recipes",
    emoji = "🍳", family = "household", hub = true, shareable = true,
    description = "A dish: ingredients and steps.",
    section_config = { metaJson = false },
    fields = {
        F.integer("servings", "Servings", { min = 1, card = true, key_fact = true }),
        F.integer("prep_minutes", "Prep time", { min = 0, key_fact = true }),
        F.integer("cook_minutes", "Cook time", { min = 0, key_fact = true }),
        F.enum("course", "Course", {
            opt("starter", "Starter"), opt("main", "Main"), opt("side", "Side"),
            opt("dessert", "Dessert"), opt("baking", "Baking"), opt("breakfast", "Breakfast"),
            opt("drink", "Drink"), opt("snack", "Snack"),
        }, { card = true, key_fact = true }),
        F.uri("source_url", "Source"),
        F.integer("rating", "Rating", { min = 1, max = 5, card = true, key_fact = true,
            description = "1 to 5." }),
    },
})

carrier({
    key = "checklist", kind = "note", name = "Checklist", plural = "Checklists",
    emoji = "✅", family = "household", hub = false, shareable = true,
    description = "A list to tick off: packing, cleaning, moving, a routine.",
    section_config = { metaJson = false },
    fields = {
        F.enum("purpose", "Purpose", {
            opt("packing", "Packing"), opt("cleaning", "Cleaning"), opt("moving", "Moving"),
            opt("routine", "Routine"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
    },
})

carrier({
    key = "shopping_list", kind = "note", name = "Shopping List", plural = "Shopping lists",
    emoji = "🛒", family = "household", hub = false, shareable = false,
    description = "What to buy. Anyone with a share link to a shared list can tick items.",
    section_config = { metaJson = false },
    fields = {
        F.string("store", "Store", { card = true, key_fact = true }),
    },
})

carrier({
    key = "itinerary", kind = "note", name = "Itinerary", plural = "Itineraries",
    emoji = "🧭", family = "plans", hub = true, shareable = true,
    description = "A day-by-day plan for a trip. The dates are the note's own start and end.",
    section_config = { metaJson = false },
    fields = {
        F.string("destination", "Destination", { card = true, key_fact = true }),
    },
})

carrier({
    key = "house_manual", kind = "note", name = "House Manual", plural = "House manuals",
    emoji = "📘", family = "household", hub = false, shareable = true,
    description = "How things work at home: Wi-Fi, heating, appliances, waste, emergencies.",
    section_config = { metaJson = false },
    fields = {
        F.enum("topic", "Topic", {
            opt("wifi", "Wi-Fi"), opt("heating", "Heating"), opt("appliances", "Appliances"),
            opt("waste", "Waste"), opt("emergency", "Emergency"), opt("guests", "Guests"),
            opt("other", "Other"),
        }, { card = true, key_fact = true }),
    },
})

carrier({
    key = "visit_log", kind = "note", name = "Visit Log", plural = "Visit logs",
    emoji = "🩺", family = "people", hub = true, shareable = false,
    description = "Notes from a visit to a doctor, school or authority. The visit date is the note's own start.",
    section_config = { metaJson = false },
    fields = {
        F.string("with", "With", { card = true, key_fact = true, description = "Doctor, teacher, caseworker." }),
        F.enum("kind", "Kind", {
            opt("doctor", "Doctor"), opt("dentist", "Dentist"), opt("school", "School"),
            opt("authority", "Authority"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.date("follow_up", "Follow-up", { card = true, key_fact = true,
            description = "The hub reminds you when this date comes up or has passed." }),
    },
})

carrier({
    key = "memory", kind = "note", name = "Memory", plural = "Memories",
    emoji = "💭", family = "people", hub = false, shareable = true,
    description = "Something worth remembering: a day, a saying, a milestone.",
    section_config = { metaJson = false },
    fields = {
        F.date("date", "Date", { card = true, key_fact = true }),
        F.string("place", "Place", { card = true, key_fact = true }),
    },
})

carrier({
    key = "gift_idea", kind = "note", name = "Gift Idea", plural = "Gift ideas",
    emoji = "🎁", family = "people", hub = false, shareable = false,
    description = "An idea for a present. The recipient is the owner.",
    section_config = { metaJson = false },
    fields = {
        F.enum("occasion", "Occasion", {
            opt("birthday", "Birthday"), opt("christmas", "Christmas"),
            opt("anniversary", "Anniversary"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.money("price", "Price", { card = true, key_fact = true }),
        F.enum("status", "Status", {
            opt("idea", "Idea", STATUS_COLORS.grey),
            opt("bought", "Bought", STATUS_COLORS.blue),
            opt("given", "Given", STATUS_COLORS.green),
        }, { card = true, key_fact = true }),
        F.uri("url", "Link"),
    },
})

-- Resources --------------------------------------------------------------------

carrier({
    key = "id_document", kind = "resource", name = "ID Document", plural = "ID documents",
    emoji = "🪪", family = "admin", hub = true,
    description = "A passport, ID card, licence or permit. The holder is the owner.",
    section_config = { metaJson = false },
    fields = {
        F.enum("kind", "Kind", {
            opt("passport", "Passport"), opt("id_card", "ID card"),
            opt("driving_licence", "Driving licence"), opt("residence_permit", "Residence permit"),
            opt("health_card", "Health card"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("number", "Number", { sensitive = true }),
        F.date("expires_on", "Expires on", { card = true, key_fact = true }),
        F.string("issued_by", "Issued by"),
    },
})

carrier({
    key = "receipt", kind = "resource", name = "Receipt", plural = "Receipts",
    emoji = "🧾", family = "admin", hub = true,
    description = "Proof of purchase, with the warranty end where there is one.",
    section_config = { metaJson = false },
    fields = {
        F.money("amount", "Amount", { card = true, key_fact = true }),
        F.string("store", "Store", { card = true, key_fact = true }),
        F.date("purchased_on", "Purchased on", { card = true, key_fact = true }),
        F.date("warranty_until", "Warranty until", { card = true, key_fact = true }),
    },
})

carrier({
    key = "contract_document", kind = "resource", name = "Contract Document", plural = "Contract documents",
    emoji = "📑", family = "admin", hub = false,
    description = "The signed paper behind a contract.",
    section_config = { metaJson = false },
    fields = {
        F.string("provider", "Provider", { card = true, key_fact = true }),
        F.date("signed_on", "Signed on", { card = true, key_fact = true }),
    },
})

carrier({
    key = "medical_record", kind = "resource", name = "Medical Record", plural = "Medical records",
    emoji = "🏥", family = "people", hub = false,
    description = "A report, prescription, vaccination or lab result. Treat as private.",
    section_config = { metaJson = false },
    fields = {
        F.enum("kind", "Kind", {
            opt("report", "Report"), opt("prescription", "Prescription"),
            opt("vaccination", "Vaccination"), opt("lab_result", "Lab result"),
            opt("referral", "Referral"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.string("provider", "Provider", { card = true, key_fact = true }),
        F.date("date", "Date", { card = true, key_fact = true }),
        F.date("next_due", "Next due", { key_fact = true,
            description = "A booster, follow-up or refill." }),
    },
})

carrier({
    key = "manual", kind = "resource", name = "Manual", plural = "Manuals",
    emoji = "📖", family = "household", hub = false,
    description = "An appliance or product manual.",
    section_config = { metaJson = false },
    fields = {
        F.string("product", "Product", { card = true, key_fact = true }),
        F.string("model", "Model", { card = true, key_fact = true }),
        F.string("serial_number", "Serial number", { sensitive = true }),
    },
})

carrier({
    key = "keepsake", kind = "resource", name = "Keepsake", plural = "Keepsakes",
    emoji = "🎨", family = "people", hub = false,
    description = "Artwork, a school report, a certificate.",
    section_config = { metaJson = false },
    fields = {
        F.enum("kind", "Kind", {
            opt("artwork", "Artwork"), opt("school_report", "School report"),
            opt("certificate", "Certificate"), opt("other", "Other"),
        }, { card = true, key_fact = true }),
        F.date("date", "Date", { card = true, key_fact = true }),
    },
})

carrier({
    key = "photo", kind = "resource", name = "Photo", plural = "Photos",
    emoji = "🖼️", family = "people", hub = false,
    description = "A family photo.",
    section_config = { metaJson = false },
    fields = {
        F.date("taken_on", "Taken on", { card = true, key_fact = true }),
        F.string("place", "Place", { card = true, key_fact = true }),
    },
})

-- Photos are categorized by content type only when the operator opts in: the
-- rule would also catch photographed receipts. Priority 1 keeps it behind any
-- rule the operator wrote.
FH.PHOTO_AUTO_DETECT = '{"contentTypes":["image/jpeg","image/heic","image/heif"],"priority":1}'

-- ---------------------------------------------------------------------------
-- Display format derivation and card fields
-- ---------------------------------------------------------------------------

local DERIVED_FORMAT = {
    date = "date", uri = "link", email = "email", enum = "pill",
    array_enum = "pills", boolean = "bool", number = "number", integer = "number",
}

local function derive(fields)
    for _, f in ipairs(fields) do
        if not f.format then
            f.format = (f.money and "currency") or DERIVED_FORMAT[f.type] or "text"
        end
        if f.fields then derive(f.fields) end
    end
end
for _, spec in ipairs(FH.carriers) do derive(spec.fields) end

-- Top-level fields of a carrier that are safe to show on cards.
function FH.carrier_card_fields(spec)
    local out = {}
    for _, f in ipairs(spec.fields) do
        if f.card and not f.sensitive then out[#out + 1] = f end
    end
    return out
end

-- Top-level fields the detail header's fact grid leads with.
function FH.carrier_key_facts(spec)
    local out = {}
    for _, f in ipairs(spec.fields) do
        if f.key_fact then out[#out + 1] = f end
    end
    return out
end

-- The field spec for a meta key, or nil.
function FH.carrier_field(spec, key)
    for _, f in ipairs(spec.fields) do
        if f.key == key then return f end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Relation types, tags and saved query definitions
-- ---------------------------------------------------------------------------

-- Relation types between group categories. `key` names the forward type in
-- cfg_taxonomy.relation_types; `back_key` names its reverse. A type whose
-- reverse has the same name is self-inverse ("partner of").
FH.RELATION_TYPES = {
    { key = "parent_of", name = "parent of", from = "person", to = "person", back_key = "child_of", back_name = "child of" },
    { key = "partner_of", name = "partner of", from = "person", to = "person", back_key = "partner_of", back_name = "partner of" },
    { key = "sibling_of", name = "sibling of", from = "person", to = "person", back_key = "sibling_of", back_name = "sibling of" },
    { key = "lives_in", name = "lives in", from = "person", to = "residence", back_key = "residents", back_name = "residents" },
    { key = "drives", name = "drives", from = "person", to = "vehicle", back_key = "driven_by", back_name = "driven by" },
    { key = "travels_on", name = "travels on", from = "person", to = "trip", back_key = "travelers", back_name = "travelers" },
    { key = "attends", name = "attends", from = "person", to = "institution", back_key = "attended_by", back_name = "attended by" },
    { key = "takes_part_in", name = "takes part in", from = "person", to = "event", back_key = "participants", back_name = "participants" },
    { key = "covers_residence", name = "covers", from = "contract", to = "residence", back_key = "covered_by_residence", back_name = "covered by" },
    { key = "covers_vehicle", name = "covers", from = "contract", to = "vehicle", back_key = "covered_by_vehicle", back_name = "covered by" },
    { key = "covers_person", name = "covers", from = "contract", to = "person", back_key = "covered_by_person", back_name = "covered by" },
    { key = "improves", name = "improves", from = "project", to = "residence", back_key = "improved_by", back_name = "improved by" },
}

-- Each tag has one defined use. `key` is the cfg_taxonomy.tags key.
FH.TAGS = {
    { key = "important", name = "important", description = "Pinned on the Family hub." },
    { key = "to_file", name = "to-file", description = "Needs filing; listed under Needs attention on the Family hub." },
    { key = "tax", name = "tax", description = "Relevant for the tax return." },
}
end

-- ===== src/12-schema.lua =====
do
-- MetaSchema and SectionConfig generation from carrier specs.
--
-- Properties are written in field order (the meta form renders them in the order
-- they appear in the JSON text), through the order-preserving encoder in
-- FH.json. Date fields are plain {"type":"string","format":"date"} so the form
-- stores YYYY-MM-DD; enums are labeled (`oneOf` of const and title) so the
-- detail view shows pills; money is a non-negative number.

local J = FH.json

local function enum_one_of(options)
    local list = {}
    for _, o in ipairs(options) do
        local item = J.object()
        J.set(item, "const", o.value)
        J.set(item, "title", o.label)
        J.set(item, "x-color", o.color)
        list[#list + 1] = item
    end
    return J.array(list)
end

local property

local function properties_of(fields)
    local props = J.object()
    for _, f in ipairs(fields) do J.set(props, f.key, property(f)) end
    return props
end

-- The JSON Schema node for one field spec, as an ordered object.
function property(f)
    local node = J.object()
    local t = f.type
    if t == "string" then
        J.set(node, "type", "string")
    elseif t == "date" then
        J.set(node, "type", "string")
        J.set(node, "format", "date")
    elseif t == "uri" then
        J.set(node, "type", "string")
        J.set(node, "format", "uri")
    elseif t == "email" then
        J.set(node, "type", "string")
        J.set(node, "format", "email")
    elseif t == "boolean" then
        J.set(node, "type", "boolean")
    elseif t == "number" then
        J.set(node, "type", "number")
    elseif t == "integer" then
        J.set(node, "type", "integer")
    elseif t == "enum" then
        J.set(node, "type", "string")
    elseif t == "array_enum" then
        J.set(node, "type", "array")
    elseif t == "object" then
        J.set(node, "type", "object")
    elseif t == "array_object" then
        J.set(node, "type", "array")
    else
        error("unknown field type " .. tostring(t) .. " for " .. tostring(f.key))
    end

    J.set(node, "title", f.label)
    J.set(node, "description", f.description)
    J.set(node, "minimum", f.min)
    J.set(node, "maximum", f.max)
    J.set(node, "maxLength", f.max_length)

    if t == "enum" then
        J.set(node, "oneOf", enum_one_of(f.options))
    elseif t == "array_enum" then
        J.set(node, "uniqueItems", true)
        local items = J.object()
        J.set(items, "type", "string")
        J.set(items, "oneOf", enum_one_of(f.options))
        J.set(node, "items", items)
    elseif t == "object" then
        J.set(node, "properties", properties_of(f.fields))
    elseif t == "array_object" then
        local items = J.object()
        J.set(items, "type", "object")
        J.set(items, "properties", properties_of(f.fields))
        J.set(node, "items", items)
    end
    return node
end

-- The carrier's MetaSchema as JSON text.
function FH.schema.build(spec)
    local root = J.object()
    J.set(root, "type", "object")
    J.set(root, "properties", properties_of(spec.fields))
    return J.encode(root)
end

-- The carrier's SectionConfig as JSON text, or "" when it has none.
function FH.schema.section_config(spec)
    if spec.section_config == nil then return "" end
    return J.encode(spec.section_config)
end
end

-- ===== src/13-rules.lua =====
do
-- RULES: the one source of truth for every "coming up / needs attention" date.
-- The hub sections, the list-header overviews and the saved-query texts are all
-- generated from this table, so they cannot drift apart.
--
-- MRQL on meta date strings has two traps: `meta.d < "X"` also matches "" (empty
-- sorts lowest), and a value like 2026-12-20T10:00 falls outside
-- `<= "2026-12-20"`. Every date predicate is therefore
--     meta.x != "" AND meta.x >= "<from>" AND meta.x < "<to, exclusive>"
-- with the quoted ISO literals computed in Lua (FH.dates.lit). A missing key is
-- NULL, which the guard also drops.

FH.rules = FH.rules or {}
FH.RULES = {}

-- A contract with no status counts as active. A plain `!=` would drop NULLs.
FH.rules.CONTRACT_ACTIVE = '(meta.status IS NULL OR meta.status = "" OR meta.status = "active")'
-- A project with no status is still open.
FH.rules.PROJECT_OPEN = '(meta.status IS NULL OR meta.status != "done")'

-- A to-do with no status is still open.
FH.rules.TODO_OPEN = '(meta.status IS NULL OR meta.status != "done")'

-- How often an event comes back, or nil. Events written before 0.2 carry a
-- `yearly` checkbox; setup rewrites it to `repeats`, and until then it counts.
function FH.rules.event_repeats(meta)
    if type(meta.repeats) == "string" and meta.repeats ~= "" then return meta.repeats end
    if meta.yearly == true or meta.yearly == "true" then return "yearly" end
    return nil
end

-- Rule fields:
--   id, carrier        stable id; carrier key from FH.carrier
--   source             "meta" (a meta key in `field`) or "start_date" (the
--                      note's native StartDate)
--   field              meta key (source = "meta")
--   label              short human name of the date, for section rows
--   ahead_days         Coming up window, in days from today
--   attention          nil, or { back_days = n|nil, label = "..." }: dates that
--                      have passed belong under Needs attention; back_days limits
--                      how far back (nil = no limit)
--   filter             extra MRQL conjunct, or nil
--   recurring          "birthday" or "event": next occurrence is computed in
--                      Lua from rows fetched whole, so no window query exists
--   saved              key of the saved query generated from this rule, or nil
--   overview_only      true for a rule only the list-header overview reads: the
--                      hub has no section for it (the hub stays at 24 queries)
--   fold_into          id of another rule of the same carrier and filter whose
--                      overview query also fetches this rule's rows, so the two
--                      cost one query together (see FH.rules.folded_query)
local function rule(r)
    FH.RULES[#FH.RULES + 1] = r
end

rule({ id = "person_birthday", carrier = "person", source = "meta", field = "birthday",
    label = "Birthday", ahead_days = 60, recurring = "birthday" })
rule({ id = "event_date", carrier = "event", source = "meta", field = "date",
    label = "Event", ahead_days = 60, recurring = "event" })
rule({ id = "todo_due", carrier = "todo", source = "meta", field = "due",
    label = "Due", ahead_days = 60,
    attention = { label = "To-do overdue" }, filter = FH.rules.TODO_OPEN, saved = "todos_open" })
rule({ id = "trip_start", carrier = "trip", source = "meta", field = "starts_on",
    label = "Trip starts", ahead_days = 60, saved = "trips_start" })
rule({ id = "contract_cancel_by", carrier = "contract", source = "meta", field = "cancel_by",
    label = "Cancel by", ahead_days = 60,
    attention = { back_days = 30, label = "Cancel-by date passed" },
    filter = FH.rules.CONTRACT_ACTIVE, saved = "contracts_cancel_by" })
rule({ id = "vehicle_inspection", carrier = "vehicle", source = "meta", field = "next_inspection",
    label = "Inspection", ahead_days = 60,
    attention = { label = "Inspection overdue" }, saved = "vehicles_inspection" })
rule({ id = "vehicle_service", carrier = "vehicle", source = "meta", field = "next_service",
    label = "Service", ahead_days = 60,
    attention = { label = "Service overdue" } })
rule({ id = "project_due", carrier = "project", source = "meta", field = "due",
    label = "Due", ahead_days = 60,
    attention = { label = "Project overdue" }, filter = FH.rules.PROJECT_OPEN })
rule({ id = "id_expiry", carrier = "id_document", source = "meta", field = "expires_on",
    label = "Expires", ahead_days = 180,
    attention = { label = "Expired" }, saved = "id_documents_expiry" })
rule({ id = "warranty_end", carrier = "receipt", source = "meta", field = "warranty_until",
    label = "Warranty ends", ahead_days = 90, saved = "receipts_warranty" })
rule({ id = "visit_follow_up", carrier = "visit_log", source = "meta", field = "follow_up",
    label = "Follow-up", ahead_days = 60,
    attention = { label = "Follow-up passed" } })
rule({ id = "itinerary_start", carrier = "itinerary", source = "start_date",
    label = "Itinerary starts", ahead_days = 60 })
-- Overview-only rules: the list headers show them, the hub does not.
rule({ id = "contract_renewal", carrier = "contract", source = "meta", field = "renews_on",
    label = "Renews", ahead_days = 60, filter = FH.rules.CONTRACT_ACTIVE,
    overview_only = true, fold_into = "contract_cancel_by" })
rule({ id = "medical_next_due", carrier = "medical_record", source = "meta", field = "next_due",
    label = "Next due", ahead_days = 60,
    attention = { back_days = 90, label = "Follow-up overdue" }, overview_only = true })

function FH.rules.get(id)
    for _, r in ipairs(FH.RULES) do
        if r.id == id then return r end
    end
    return nil
end

-- All rules of one carrier, in table order.
function FH.rules.for_carrier(key)
    local out = {}
    for _, r in ipairs(FH.RULES) do
        if r.carrier == key then out[#out + 1] = r end
    end
    return out
end

local function int(n)
    return string.format("%d", n)
end

-- "type = group AND category = 5": the entity-type and carrier prefix of every
-- query. `tax` is the cfg_taxonomy table. Returns nil when the carrier has no id
-- yet (setup has not run).
function FH.rules.entity_clause(carrier_key, tax)
    local spec = FH.carrier[carrier_key]
    local id = FH.core.carrier_id(tax, carrier_key)
    if not spec or not id then return nil end
    if spec.kind == "group" then return "type = group AND category = " .. int(id) end
    if spec.kind == "note" then return "type = note AND noteType = " .. int(id) end
    return "type = resource AND category = " .. int(id)
end

-- The MRQL operand that reads a rule's date.
local function date_operand(r)
    if r.source == "start_date" then return "startDate" end
    return "meta." .. r.field
end

-- The text of a rule's date predicate. With `from` and `to_exclusive` (ISO
-- strings) it is a window; with either nil that side is open. The empty-string
-- guard applies to meta dates only: a native StartDate is a real datetime or
-- NULL, and NULL fails every comparison.
local function date_clause(r, from, to_exclusive)
    local op = date_operand(r)
    local parts = {}
    if r.source == "meta" then parts[#parts + 1] = op .. ' != ""' end
    if from then
        local lit = FH.dates.lit(from)
        if not lit then error("bad window start: " .. tostring(from)) end
        parts[#parts + 1] = op .. " >= " .. lit
    end
    if to_exclusive then
        local lit = FH.dates.lit(to_exclusive)
        if not lit then error("bad window end: " .. tostring(to_exclusive)) end
        parts[#parts + 1] = op .. " < " .. lit
    end
    if r.source ~= "meta" and #parts == 0 then parts[1] = op .. " IS NOT NULL" end
    return table.concat(parts, " AND ")
end

local function compose(r, tax, from, to_exclusive, order)
    local head = FH.rules.entity_clause(r.carrier, tax)
    if not head then return nil end
    local parts = { head }
    if r.filter then parts[#parts + 1] = r.filter end
    parts[#parts + 1] = date_clause(r, from, to_exclusive)
    return table.concat(parts, " AND ") .. " ORDER BY " .. date_operand(r) .. " " .. (order or "ASC")
end

-- Items of the rule whose date falls in [from, to_exclusive), soonest first.
function FH.rules.window_query(r, tax, from, to_exclusive)
    return compose(r, tax, from, to_exclusive)
end

-- Items of the rule due in its Coming up window starting today.
function FH.rules.coming_up_query(r, tax, today)
    local from, to = FH.dates.window(today, r.ahead_days)
    return compose(r, tax, from, to)
end

-- The earliest date a rule's overdue reach includes, as an ISO string, or nil
-- when the reach is unbounded (an attention rule with no back_days). A rule with
-- no attention behavior reaches back no further than today. The hub, the
-- overdue query and the list overviews all read the reach from here.
function FH.rules.reach_from(r, today)
    if not r.attention then return today end
    if r.attention.back_days == nil then return nil end
    return FH.dates.add(today, -r.attention.back_days)
end

-- True when `date` (ISO) lies in the rule's overview window: from its overdue
-- reach (or today) up to, not including, today plus ahead_days.
function FH.rules.in_window(r, date, today)
    local from = FH.rules.reach_from(r, today)
    if from and date < from then return false end
    return date < FH.dates.add(today, r.ahead_days)
end

-- The rules whose rows one query fetches: the host rule, then every rule folded
-- into it, in table order.
function FH.rules.fold_group(host)
    local group = { host }
    for _, r in ipairs(FH.RULES) do
        if r.fold_into == host.id then group[#group + 1] = r end
    end
    return group
end

-- One query for a group of rules (FH.rules.fold_group) of the same carrier and
-- filter: items that fall in the overview window of ANY of them. The caller sorts
-- the rows into the rules' own sections with FH.rules.in_window. nil before setup.
function FH.rules.folded_query(group, tax, today)
    local head = FH.rules.entity_clause(group[1].carrier, tax)
    if not head then return nil end
    local parts = { head }
    if group[1].filter then parts[#parts + 1] = group[1].filter end
    local alts = {}
    for _, r in ipairs(group) do
        if r.carrier ~= group[1].carrier or r.filter ~= group[1].filter then
            error("folded rules must share a carrier and a filter: " .. r.id)
        end
        alts[#alts + 1] = "(" .. date_clause(r, FH.rules.reach_from(r, today), FH.dates.add(today, r.ahead_days)) .. ")"
    end
    parts[#parts + 1] = "(" .. table.concat(alts, " OR ") .. ")"
    return table.concat(parts, " AND ") .. " ORDER BY name ASC"
end

-- Items whose date has passed, within the rule's attention reach, most overdue
-- first. nil for a rule with no attention behavior.
function FH.rules.overdue_query(r, tax, today)
    if not r.attention then return nil end
    return compose(r, tax, FH.rules.reach_from(r, today), today)
end

-- Every item with a date, soonest first: the text of the rule's saved query.
function FH.rules.all_query(r, tax)
    return compose(r, tax, nil, nil)
end

-- A carrier fetched whole, for the rules whose next occurrence Lua computes.
function FH.rules.fetch_all_query(r, tax)
    local head = FH.rules.entity_clause(r.carrier, tax)
    if not head then return nil end
    return head .. " ORDER BY name ASC"
end

-- ---------------------------------------------------------------------------
-- Saved queries. Names are prefixed "Family: ". None takes params: an unquoted
-- ISO date param is coerced to a date and silently matches no meta string.
-- A saved query names exactly one entity type, because MRQL needs one.
-- ---------------------------------------------------------------------------

FH.SAVED_PREFIX = "Family: "

FH.SAVED_QUERIES = {
    { key = "todos_open", name = "Open to-dos by due date", rule = "todo_due",
        description = "To-dos that are not done and have a due date, soonest first." },
    { key = "contracts_cancel_by", name = "Contracts by cancel-by date", rule = "contract_cancel_by",
        description = "Active contracts that have a cancel-by date, soonest first." },
    { key = "id_documents_expiry", name = "ID documents by expiry", rule = "id_expiry",
        description = "ID documents that have an expiry date, soonest first." },
    { key = "receipts_warranty", name = "Receipts by warranty end", rule = "warranty_end",
        description = "Receipts that have a warranty end date, soonest first." },
    { key = "vehicles_inspection", name = "Vehicles by next inspection", rule = "vehicle_inspection",
        description = "Vehicles that have a next-inspection date, soonest first." },
    { key = "trips_start", name = "Trips by start date", rule = "trip_start",
        description = "Trips that have a start date, soonest first." },
    { key = "to_file_resources", name = "Things to file: resources", entity = "resource", tag = "to-file",
        description = "Resources tagged to-file." },
    { key = "to_file_notes", name = "Things to file: notes", entity = "note", tag = "to-file",
        description = "Notes tagged to-file." },
    { key = "tax_resources", name = "Tax documents: resources", entity = "resource", tag = "tax",
        description = "Resources tagged tax." },
}

function FH.rules.saved_name(def)
    return FH.SAVED_PREFIX .. def.name
end

-- The MRQL text of a saved query, or nil when the carrier it needs has no id yet.
function FH.rules.saved_text(def, tax)
    if def.rule then
        return FH.rules.all_query(FH.rules.get(def.rule), tax)
    end
    return "type = " .. def.entity .. ' AND tags = "' .. def.tag .. '" ORDER BY created DESC'
end
end

-- ===== src/14-css.lua =====
do
-- The Family Hub stylesheet.
--
-- One stylesheet, generated here and written into every provisioned carrier's
-- custom_css. The host emits a category's CSS once per page with no plugin VM
-- call, and the CSS survives a disabled plugin. The hub and the upcoming page
-- inline the same text. Shareable note types additionally carry a copy scoped
-- under `.fh-share` in custom_header_css, because a share page applies only the
-- header and its CSS.
--
-- Class vocabulary (templates and the hub use these, nothing else):
--   fh-card            a soft card; add fh-family-people|household|admin|plans
--                      for the accent stripe
--   fh-crumb           breadcrumb line above a header
--   fh-title-row       avatar + title/line row inside a header
--   fh-avatar          round avatar (emoji or initials)
--   fh-facts           definition list grid; each fh-fact holds
--                      fh-fact__label (dt) and fh-fact__value (dd)
--   fh-pill            status pill; add fh-pill--ok|warn|bad|info|neutral
--   fh-due             countdown badge; add fh-due--soon|overdue|ok|none
--   fh-chip            small category chip
--   fh-muted           secondary text
--   fh-actions         row of links; fh-btn is a link styled as a button
--   fh-notice          a boxed note; add fh-notice--warn for cautions
--   fh-list            plain list of fh-item rows (fh-item__main, fh-item__meta)
--   fh-grid            responsive grid of fh-tile blocks
--   fh-hub             hub page root; fh-section is one section, fh-section__title
--   fh-month           month grid table of the hub; fh-month__day, --today, --other
--   fh-sr-only         visually hidden text
-- Colors are CSS custom properties on :root (or on .fh-share when scoped). The
-- host UI is light-only, so there is no prefers-color-scheme block; forced-colors
-- gets real borders so nothing depends on a background tint. Color is never the
-- only signal: pills and badges carry text.

FH.css = FH.css or {}

local VARS = [[
--fh-ink:#1c1917;--fh-muted:#57534e;--fh-line:#d6d3d1;--fh-surface:#ffffff;--fh-soft:#f5f5f4;
--fh-accent:#57534e;--fh-link:#1d4ed8;
--fh-people:#be185d;--fh-household:#0f766e;--fh-admin:#1d4ed8;--fh-plans:#b45309;
--fh-ok-bg:#dcfce7;--fh-ok-ink:#14532d;--fh-warn-bg:#fef3c7;--fh-warn-ink:#78350f;
--fh-bad-bg:#fee2e2;--fh-bad-ink:#7f1d1d;--fh-info-bg:#dbeafe;--fh-info-ink:#1e3a8a;
--fh-neutral-bg:#e7e5e4;--fh-neutral-ink:#292524;]]

-- {selector, declarations}. One simple selector per entry so scoping is mechanical.
local RULES = {
    { ".fh-card", "background:var(--fh-surface);color:var(--fh-ink);border:1px solid var(--fh-line);border-left:4px solid var(--fh-accent);border-radius:.5rem;padding:.75rem 1rem;margin:0 0 1rem" },
    { ".fh-family-people", "--fh-accent:var(--fh-people)" },
    { ".fh-family-household", "--fh-accent:var(--fh-household)" },
    { ".fh-family-admin", "--fh-accent:var(--fh-admin)" },
    { ".fh-family-plans", "--fh-accent:var(--fh-plans)" },
    { ".fh-crumb", "font-size:.8125rem;color:var(--fh-muted);margin:0 0 .5rem" },
    { ".fh-crumb a", "color:var(--fh-link);text-decoration:underline" },
    { ".fh-title-row", "display:flex;align-items:center;gap:.75rem;flex-wrap:wrap" },
    { ".fh-avatar", "display:inline-flex;align-items:center;justify-content:center;width:2.5rem;height:2.5rem;border-radius:9999px;background:var(--fh-soft);border:1px solid var(--fh-line);font-size:1.25rem;line-height:1;flex:none" },
    { ".fh-facts", "display:grid;grid-template-columns:repeat(auto-fit,minmax(10rem,1fr));gap:.5rem 1rem;margin:.5rem 0 0" },
    { ".fh-fact", "min-width:0" },
    { ".fh-fact__label", "font-size:.8125rem;color:var(--fh-muted);text-transform:none;margin:0" },
    { ".fh-fact__value", "font-size:.9375rem;color:var(--fh-ink);margin:0;overflow-wrap:anywhere" },
    { ".fh-pill", "display:inline-block;border-radius:9999px;padding:.05rem .6rem;font-size:.75rem;font-weight:600;background:var(--fh-neutral-bg);color:var(--fh-neutral-ink);border:1px solid transparent" },
    { ".fh-pill--ok", "background:var(--fh-ok-bg);color:var(--fh-ok-ink)" },
    { ".fh-pill--warn", "background:var(--fh-warn-bg);color:var(--fh-warn-ink)" },
    { ".fh-pill--bad", "background:var(--fh-bad-bg);color:var(--fh-bad-ink)" },
    { ".fh-pill--info", "background:var(--fh-info-bg);color:var(--fh-info-ink)" },
    { ".fh-pill--neutral", "background:var(--fh-neutral-bg);color:var(--fh-neutral-ink)" },
    { ".fh-due", "display:inline-block;border-radius:.375rem;padding:.05rem .5rem;font-size:.75rem;font-weight:600;background:var(--fh-neutral-bg);color:var(--fh-neutral-ink);border:1px solid transparent" },
    { ".fh-due--ok", "background:var(--fh-info-bg);color:var(--fh-info-ink)" },
    { ".fh-due--soon", "background:var(--fh-warn-bg);color:var(--fh-warn-ink)" },
    { ".fh-due--overdue", "background:var(--fh-bad-bg);color:var(--fh-bad-ink)" },
    { ".fh-due--none", "background:var(--fh-neutral-bg);color:var(--fh-neutral-ink)" },
    { ".fh-chip", "display:inline-block;border:1px solid var(--fh-line);border-radius:.375rem;padding:0 .4rem;font-size:.75rem;color:var(--fh-muted);background:var(--fh-soft)" },
    { ".fh-muted", "color:var(--fh-muted)" },
    { ".fh-actions", "display:flex;flex-wrap:wrap;gap:.5rem;align-items:center;margin:.5rem 0 0" },
    { ".fh-btn", "display:inline-block;border:1px solid var(--fh-line);border-radius:.375rem;padding:.25rem .75rem;font-size:.875rem;color:var(--fh-link);background:var(--fh-surface);text-decoration:none" },
    { ".fh-btn:hover", "background:var(--fh-soft)" },
    { ".fh-notice", "border:1px solid var(--fh-line);border-left:4px solid var(--fh-admin);border-radius:.375rem;background:var(--fh-soft);color:var(--fh-ink);padding:.5rem .75rem;margin:.5rem 0;font-size:.875rem" },
    { ".fh-notice--warn", "border-left-color:var(--fh-plans);background:var(--fh-warn-bg);color:var(--fh-warn-ink)" },
    { ".fh-list", "list-style:none;margin:0;padding:0" },
    { ".fh-item", "display:flex;flex-wrap:wrap;align-items:baseline;gap:.25rem .75rem;padding:.35rem 0;border-top:1px solid var(--fh-line)" },
    { ".fh-item:first-child", "border-top:0" },
    { ".fh-item__main", "flex:1 1 7rem;min-width:0;overflow-wrap:anywhere" },
    { ".fh-item__meta", "display:flex;flex-wrap:wrap;gap:.25rem .5rem;align-items:center;font-size:.8125rem;color:var(--fh-muted)" },
    { ".fh-grid", "display:grid;grid-template-columns:repeat(auto-fill,minmax(10rem,1fr));gap:.5rem" },
    { ".fh-tile", "display:block;border:1px solid var(--fh-line);border-left:4px solid var(--fh-accent);border-radius:.5rem;padding:.5rem .75rem;background:var(--fh-surface);color:var(--fh-ink);text-decoration:none" },
    { ".fh-tile:hover", "background:var(--fh-soft)" },
    { ".fh-hub", "color:var(--fh-ink)" },
    { ".fh-section", "margin:0 0 1.5rem" },
    { ".fh-section__title", "font-size:1.125rem;font-weight:700;margin:0 0 .5rem" },
    { ".fh-month", "width:100%;border-collapse:collapse;table-layout:fixed" },
    { ".fh-month__day", "border:1px solid var(--fh-line);vertical-align:top;padding:.25rem;height:4rem;font-size:.8125rem;overflow:hidden;min-width:0" },
    { ".fh-month__day--today", "background:var(--fh-info-bg);color:var(--fh-info-ink);font-weight:700" },
    { ".fh-month__day--other", "background:var(--fh-soft);color:var(--fh-muted)" },
    { ":where(.fh-hub) a", "color:var(--fh-link);text-decoration:underline" },
    { ".fh-section__sub", "font-size:1rem;font-weight:600;margin:.75rem 0 .25rem" },
    { ".fh-btn[aria-current=\"true\"]", "background:var(--fh-info-bg);color:var(--fh-info-ink);border-color:var(--fh-info-ink);font-weight:700" },
    { ".fh-month__day a", "display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap" },
    { ".fh-month__day ul", "list-style:none;margin:0;padding:0" },
    { ".fh-fact__value .fh-muted", "white-space:nowrap" },
    { ".fh-kv", "display:inline-block;white-space:nowrap;margin:0 .9rem 0 0" },
    { ".fh-kv__k", "font-size:.75rem;color:var(--fh-muted)" },
    { ".fh-kv__v", "color:var(--fh-ink);font-weight:500" },
    { ".fh-extras", "display:flex;flex-wrap:wrap;gap:.25rem 1rem;margin:.75rem 0 0;padding-top:.5rem;border-top:1px solid var(--fh-line);font-size:.8125rem;color:var(--fh-muted)" },
    { ".fh-extra", "display:inline-block" },
    { ".fh-facts--owner", "margin-top:.75rem" },
    { ".fh-section--footer:has(> .fh-section__body:empty)", "display:none" },
    { ".fh-section--footer:has(.mrql-results:empty)", "display:none" },
    { ".fh-hub .fh-section", "background:var(--fh-surface);border:1px solid var(--fh-line);border-radius:.5rem;padding:.75rem 1rem;margin:0 0 1rem;min-width:0" },
    { ".fh-hub__grid", "display:block" },
    { ".fh-jump", "list-style:none;margin:0 0 1rem;padding:0" },
    { ".fh-jump a", "display:inline-block;border:1px solid var(--fh-line);border-radius:9999px;padding:.15rem .7rem;font-size:.8125rem;background:var(--fh-surface);text-decoration:none" },
    { ".fh-jump a:hover", "background:var(--fh-soft)" },
    { ".fh-tile strong", "white-space:nowrap;margin-left:.35rem" },
    { ".fh-tile--zero", "opacity:.65;border-left-color:var(--fh-line)" },
    { ".fh-sr-only", "position:absolute;width:1px;height:1px;padding:0;margin:-1px;overflow:hidden;clip:rect(0,0,0,0);white-space:nowrap;border:0" },
}

local FORCED = {
    { ".fh-pill", "border-color:CanvasText" },
    { ".fh-due", "border-color:CanvasText" },
    { ".fh-chip", "border-color:CanvasText" },
    { ".fh-card", "border-color:CanvasText" },
    { ".fh-tile", "border-color:CanvasText" },
    { ".fh-notice", "border-color:CanvasText" },
    { ".fh-avatar", "border-color:CanvasText" },
}

-- Layout of the hub by width. Only the global stylesheet carries these.
local WIDE = {
    { ".fh-hub__grid", "column-count:2;column-gap:1rem" },
    { ".fh-hub__grid > .fh-section", "break-inside:avoid" },
    { ".fh-hub__grid > #pinned,.fh-hub__grid > #quick-add,.fh-hub__grid > #browse,.fh-hub__grid > #recent", "column-span:all" },
}
local NARROW = {
    { ".fh-monthwrap", "display:none" },
    { ".fh-hub .fh-section", "padding:.6rem .75rem" },
}

local NARROW_ALL = {
    { ".fh-facts", "grid-template-columns:repeat(2,minmax(0,1fr))" },
}

local FOCUS = "outline:2px solid var(--fh-link);outline-offset:2px"

-- Selector for a rule under an optional scope (".fh-share"). A scoped rule
-- matches both a descendant and the scope element itself when the selector is a
-- single class, because a share header's wrapper carries both classes.
local function scoped(selector, scope)
    if scope == "" then return selector end
    local out = scope .. " " .. selector
    if selector:match("^%.[%w_-]+$") then out = out .. "," .. scope .. selector end
    return out
end

local function emit(rules, scope)
    local lines = {}
    for _, r in ipairs(rules) do
        lines[#lines + 1] = scoped(r[1], scope) .. "{" .. r[2] .. "}"
    end
    return table.concat(lines, "\n")
end

-- The base stylesheet. `scope` is "" for the global one, or ".fh-share".
function FH.css.base(scope)
    scope = scope or ""
    local root = scope == "" and ":root" or scope
    local parts = {
        "/* family-hub:css:v1 */",
        root .. "{" .. VARS:gsub("\n", "") .. "}",
        emit(RULES, scope),
        scoped(".fh-btn:focus-visible", scope) .. "," .. scoped(".fh-tile:focus-visible", scope) .. ","
            .. scoped(".fh-crumb a:focus-visible", scope) .. "{" .. FOCUS .. "}",
        "@media (forced-colors:active){" .. emit(FORCED, scope) .. "}",
    }
    parts[#parts + 1] = "@media (max-width:40rem){" .. emit(NARROW_ALL, scope) .. "}"
    if scope == "" then
        parts[#parts + 1] = "@media (min-width:64rem){" .. emit(WIDE, scope) .. "}"
        parts[#parts + 1] = "@media (max-width:40rem){" .. emit(NARROW, scope) .. "}"
    end
    return table.concat(parts, "\n") .. "\n"
end

-- The CSS written to a carrier's custom_css. Carrier-specific CSS from the
-- template builder (FH.templates.for_carrier returns it as custom_css) is
-- appended by setup after this text.
function FH.css.build(_spec)
    return FH.css.base("")
end

-- The CSS written to a shareable note type's custom_header_css: the same rules,
-- scoped under .fh-share.
function FH.css.share(_spec)
    return FH.css.base(".fh-share")
end
end

-- ===== src/16-capture.lua =====
do
-- Quick capture: one typed line to a dated, assigned entry.
--
--   FH.capture.parse(text, { today = "YYYY-MM-DD", people = { { id, name } } })
--     -> { kind, title, date, time, repeats, person_id, person_name, items }
--
-- Pure. The capture box shows the result before anything is saved and lets the
-- reader change the kind, so a wrong guess costs one tap. The parser prefers
-- leaving a word in the title over removing one it is not sure about.
--
-- kind: "todo", "event", "shopping", "memory" or "gift_idea".
-- Dates are read day first ("14.1.", "14/1/2027"), as the hub's users write them.

FH.capture = FH.capture or {}
local C = FH.capture
local D = FH.dates

C.KINDS = {
    { key = "todo", label = "To-do" },
    { key = "event", label = "Event" },
    { key = "shopping", label = "Shopping" },
    { key = "memory", label = "Memory" },
    { key = "gift_idea", label = "Gift idea" },
}

local MONTHS = {
    jan = 1, january = 1, feb = 2, february = 2, mar = 3, march = 3, apr = 4, april = 4, may = 5,
    jun = 6, june = 6, jul = 7, july = 7, aug = 8, august = 8, sep = 9, sept = 9, september = 9,
    oct = 10, october = 10, nov = 11, november = 11, dec = 12, december = 12,
}

-- Machine weekday names and their abbreviations, 0 = Sunday.
local WEEKDAYS = {
    sunday = 0, sun = 0, monday = 1, mon = 1, tuesday = 2, tue = 2, tues = 2, wednesday = 3, wed = 3,
    thursday = 4, thu = 4, thur = 4, thurs = 4, friday = 5, fri = 5, saturday = 6, sat = 6,
}
-- Abbreviations that are also ordinary words count only after "on", "by", "next"...
local AMBIGUOUS_DAY = { sun = true, sat = true, mon = true, wed = true }

local NUMBERS = { a = 1, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6 }

-- Words that may introduce a date or a time and go with it when it is removed.
local LEAD_WORDS = { on = true, by = true, before = true, at = true, ["until"] = true, due = true, from = true, this = true }

local function squeeze(s)
    return FH.util.trim((s:gsub("%s+", " ")))
end

-- Splits a line into words, keeping each word's spelling and a lower-case key
-- without the punctuation around it.
local function words_of(text)
    local out = {}
    for raw in text:gmatch("%S+") do
        local key = raw:lower():gsub("^[%(%[\"']+", ""):gsub("[%)%]\"',;:!%?]+$", "")
        out[#out + 1] = { raw = raw, key = key }
    end
    return out
end

local function ymd(y, m, d)
    if m < 1 or m > 12 or d < 1 or d > D.days_in_month(y, m) then return nil end
    return D.fmt(y, m, d)
end

-- A day and month with no year is the next one: "3 January" typed in December.
local function upcoming(m, d, today)
    local y = D.parse(today)
    for offset = 0, 4 do
        local iso = ymd(y + offset, m, d)
        if iso and D.diff(today, iso) >= 0 then return iso end
    end
    return nil
end

local function full_year(text)
    local y = tonumber(text)
    if #text == 2 then return 2000 + y end
    if #text == 4 then return y end
    return nil
end

-- The date a word (or two, or three) at position i names: iso, words used,
-- certain. An uncertain hit (a bare weekday abbreviation) needs a lead word.
local function date_at(w, i, today)
    local key = w[i].key
    local k2 = w[i + 1] and w[i + 1].key or ""
    local k3 = w[i + 2] and w[i + 2].key or ""

    if key == "today" or key == "tonight" then return today, 1, true end
    if key == "tomorrow" then return D.add(today, 1), 1, true end
    if key == "day" and k2 == "after" and k3 == "tomorrow" then return D.add(today, 2), 3, true end
    if key == "next" and k2 == "week" then return D.add(D.week_start(today), 7), 2, true end
    if key == "next" and k2 == "month" then return D.month_end_exclusive(today), 2, true end
    if key == "this" and k2 == "weekend" or key == "at" and k2 == "the" and k3 == "weekend" then
        return D.next_repeat(D.add(D.week_start(today), 5), "weekly", today), key == "at" and 3 or 2, true
    end
    if key == "in" then
        local n = tonumber(k2:match("^%d+$")) or NUMBERS[k2]
        if n and n <= 366 then
            if k3:match("^days?$") then return D.add(today, n), 3, true end
            if k3:match("^weeks?$") then return D.add(today, 7 * n), 3, true end
            if k3:match("^months?$") and n <= 24 then
                local y, m, d = D.parse(today)
                local index = y * 12 + m - 1 + n
                y, m = math.floor(index / 12), index % 12 + 1
                return D.fmt(y, m, math.min(d, D.days_in_month(y, m))), 3, true
            end
        end
    end

    -- "friday", "next friday": the coming one; "next" skips one that is in this week.
    local skip = key == "next" and 1 or 0
    local day = WEEKDAYS[skip == 1 and k2 or key]
    if day then
        local ahead = (day - D.weekday(today)) % 7
        if ahead == 0 then ahead = 7 end
        local iso = D.add(today, ahead)
        if skip == 1 and D.week_start(iso) == D.week_start(today) then iso = D.add(iso, 7) end
        return iso, 1 + skip, skip == 1 or not AMBIGUOUS_DAY[key]
    end

    if key:match("^%d%d%d%d%-%d%d%-%d%d$") and D.parse(key) then return key, 1, true end

    -- 14.1. | 14.01.2027 | 14/1 | 14/1/27. "14.1" without the last dot is a number.
    local raw = w[i].raw:gsub("^%(", ""):gsub("[%),;:!%?]+$", "")
    local d, m, y = raw:match("^(%d%d?)[%./](%d%d?)[%./](%d%d%d?%d?)$")
    if d and full_year(y) then
        local iso = ymd(full_year(y), tonumber(m), tonumber(d))
        if iso then return iso, 1, true end
    end
    d, m = raw:match("^(%d%d?)%.(%d%d?)%.$")
    if not d then d, m = raw:match("^(%d%d?)/(%d%d?)$") end
    if d and tonumber(m) >= 1 and tonumber(m) <= 12 then
        local iso = upcoming(tonumber(m), tonumber(d), today)
        if iso then return iso, 1, true end
    end

    -- "14 January", "14th Jan 2027", "January 14"
    local num = key:match("^(%d%d?)%.?$") or key:match("^(%d%d?)[snrt][tdh]$")
    local month, used = nil, 2
    if num then
        month = MONTHS[(k2:gsub("%.$", ""))]
    elseif MONTHS[(key:gsub("%.$", ""))] then
        num = k2:match("^(%d%d?)$") or k2:match("^(%d%d?)[snrt][tdh]$")
        month = num and MONTHS[(key:gsub("%.$", ""))]
    end
    if num and month then
        if k3:match("^20%d%d$") then
            local iso = ymd(tonumber(k3), month, tonumber(num))
            if iso then return iso, 3, true end
        end
        local iso = upcoming(month, tonumber(num), today)
        if iso then return iso, used, true end
    end
    return nil
end

-- A clock time at position i: "15:30", "3pm", "3:30 pm", "at 9", "9 o'clock".
local function time_at(w, i)
    local key = w[i].key
    local k2 = w[i + 1] and w[i + 1].key or ""
    local h, m, half = key:match("^(%d%d?):(%d%d)([ap]?m?)$")
    if not h then h, half = key:match("^(%d%d?)([ap]m)$") end
    if not h and k2 == "o'clock" then h = key:match("^(%d%d?)$") end
    if not h and i > 1 and w[i - 1].key == "at" then h = key:match("^(%d%d?)$") end
    if not h then return nil end
    local used = k2 == "o'clock" and 2 or 1
    if (half == nil or half == "") and (k2 == "am" or k2 == "pm") then half, used = k2, 2 end
    h, m = tonumber(h), tonumber(m or 0)
    if half == "am" or half == "pm" then
        if h < 1 or h > 12 then return nil end
        h = h % 12 + (half == "pm" and 12 or 0)
    end
    if h > 23 or m > 59 then return nil end
    return string.format("%02d:%02d", h, m), used
end

-- "every week", "every 2 weeks", "every other week", "every Tuesday", "weekly".
-- Returns the frequency, the words used and, for a weekday, its first date.
local ADVERBS = { daily = "daily", weekly = "weekly", fortnightly = "biweekly", monthly = "monthly", yearly = "yearly" }
local UNITS = { day = "daily", week = "weekly", month = "monthly", year = "yearly", fortnight = "biweekly" }
local function repeat_at(w, i, today)
    local key = w[i].key
    if ADVERBS[key] then return ADVERBS[key], 1 end
    if key ~= "every" and key ~= "each" then return nil end
    local k2 = w[i + 1] and w[i + 1].key or ""
    local k3 = w[i + 2] and w[i + 2].key or ""
    if UNITS[k2] then return UNITS[k2], 2 end
    local other = k2 == "other" or k2 == "second" or k2 == "2" or k2 == "two"
    if other and (k3 == "week" or k3 == "weeks") then return "biweekly", 3 end
    local day = WEEKDAYS[other and k3 or k2]
    if day then
        local iso = D.add(today, (day - D.weekday(today)) % 7)
        return other and "biweekly" or "weekly", other and 3 or 2, iso
    end
    return nil
end

-- The person whose name starts with this word, when exactly one does.
local function person_named(people, key)
    key = key:gsub("^@", ""):gsub("'s$", ""):gsub("\226\128\153s$", "")
    if #key < 2 then return nil end
    local hit = nil
    for _, p in ipairs(people or {}) do
        local first = tostring(p.name or ""):match("^%S+")
        if first and first:lower() == key then
            if hit then return nil end
            hit = p
        end
    end
    return hit
end

-- Who has to do it. Only forms that hand a job over count and are taken out of
-- the title: "Jonas: ...", "... (Jonas)", "@Jonas", "Jonas has to ...". A name
-- inside the sentence ("call Theo's teacher") is part of what has to be done.
local HANDOVER = { ["to"] = 1, ["should"] = 1, ["must"] = 1 }
local function assignee(w, people)
    for i, word in ipairs(w) do
        if word.raw:match("^@") or word.raw:match("^%(.+%)[%.,]?$") then
            local p = person_named(people, word.key)
            if p then return p, i, 1 end
        end
    end
    if w[1] and #w > 1 then
        local p = person_named(people, w[1].key)
        if p and w[1].raw:match(":$") then return p, 1, 1 end
        if p and HANDOVER[w[2].key] and #w > 2 then return p, 1, 2 end
        if p and #w > 3 and (w[2].key == "has" or w[2].key == "needs") and w[3].key == "to" then return p, 1, 3 end
    end
    return nil
end

-- The first person mentioned anywhere, and left in the text.
local function mentioned(w, people)
    for _, word in ipairs(w) do
        local p = person_named(people, word.key)
        if p then return p end
    end
    return nil
end
C.mentioned = function(text, people) return mentioned(words_of(text), people) end

local EVENT_WORDS = {
    appointment = true, party = true, concert = true, meeting = true, birthday = true, dentist = true,
    doctor = true, checkup = true, ["check-up"] = true, practice = true, training = true, lesson = true,
    visit = true, dinner = true, lunch = true, brunch = true, wedding = true, holiday = true, holidays = true,
    recital = true, match = true, competition = true, shift = true, shifts = true, nights = true, playdate = true,
}
local SAID = { said = true, says = true, asked = true, laughed = true, whispered = true }

-- What a line is, from its first words. Returns the kind and the text without
-- the words that only said what it is.
local function classify(text)
    local lower = text:lower()
    for _, p in ipairs({
        { "^shopping:%s*", "shopping" }, { "^memory:%s*", "memory" }, { "^gift idea:?%s*", "gift_idea" },
        { "^gift:%s*", "gift_idea" }, { "^gift for%s+", "gift_idea" }, { "^present for%s+", "gift_idea" },
        { "^to%-?do:%s*", "todo" }, { "^event:%s*", "event" },
        { "^we%s+are%s+out%s+of%s+", "shopping" }, { "^we're%s+out%s+of%s+", "shopping" },
        { "^out%s+of%s+", "shopping" }, { "^we%s+need%s+", "shopping" }, { "^buy%s+", "shopping" },
    }) do
        local _, stop = lower:find(p[1])
        if stop and stop < #text then return p[2], text:sub(stop + 1), true end
    end
    return nil, text, false
end

-- "milk, eggs and bread" to three items.
function C.items(text)
    local out = {}
    text = text:gsub("%s+[aA][nN][dD]%s+", ","):gsub("[;\n]", ",")
    for part in text:gmatch("[^,]+") do
        part = squeeze(part):gsub("%.$", "")
        if part ~= "" then out[#out + 1] = part end
    end
    return out
end

local function cut(w, i, used)
    -- Take the word that introduced the date with it, unless that empties the line.
    local first = i
    if i > 1 and LEAD_WORDS[w[i - 1].key] then first = i - 1 end
    for _ = first, i + used - 1 do table.remove(w, first) end
    return first
end

local function join(w)
    local parts = {}
    for _, word in ipairs(w) do parts[#parts + 1] = word.raw end
    return (squeeze(table.concat(parts, " ")):gsub("[%s,;:%-]+$", ""):gsub("^[%s,;:%-]+", ""))
end

function C.parse(text, opts)
    local today, people = opts.today, opts.people or {}
    text = squeeze(tostring(text or ""))
    local out = { title = text }
    local kind, rest, explicit = classify(text)
    local all = words_of(rest)

    -- A memory keeps every word: "yesterday" and "14:00" are part of the story.
    local quoted = rest:find('"', 1, true) or rest:find("\226\128\156", 1, true)
    local speaks = false
    for i = 1, math.min(3, #all) do speaks = speaks or SAID[all[i].key] or false end
    if kind == "memory" or (not kind and speaks and mentioned(all, people)) or (not kind and quoted and speaks) then
        out.kind, out.title, out.date = "memory", rest, today
        local p = mentioned(all, people)
        if p then out.person_id, out.person_name = p.id, p.name end
        return out
    end
    if kind == "shopping" then
        out.kind, out.items = "shopping", C.items(rest)
        out.title = table.concat(out.items, ", ")
        return out
    end
    if kind == "gift_idea" then
        local p = mentioned(all, people)
        if p then
            out.person_id, out.person_name = p.id, p.name
            if all[1] and person_named(people, all[1].key) == p and #all > 1 then table.remove(all, 1) end
        end
        out.kind, out.title = "gift_idea", join(all)
        return out
    end

    local w = all
    local who, at, used = assignee(w, people)
    if who then
        for _ = 1, used do table.remove(w, at) end
        out.person_id, out.person_name = who.id, who.name
    end

    -- The repeat first: "every Tuesday" holds a weekday that is not a single date.
    for i = 1, #w do
        local freq, n, first = repeat_at(w, i, today)
        if freq and #w > n then
            out.repeats, out.date = freq, first
            cut(w, i, n)
            break
        end
    end
    local deadline = false
    for i = 1, #w do
        local iso, n, certain = date_at(w, i, today)
        local lead = i > 1 and w[i - 1].key or ""
        if iso and (certain or LEAD_WORDS[lead]) and #w > n then
            out.date = iso
            deadline = lead == "by" or lead == "before" or lead == "until" or lead == "due"
            cut(w, i, n)
            break
        end
    end
    for i = 1, #w do
        local t, n = time_at(w, i)
        if t and #w > n then
            out.time = t
            cut(w, i, n)
            break
        end
    end

    out.title = join(w)
    if out.title == "" then out.title = rest end
    if not kind then
        local eventful = out.time ~= nil and not deadline
        if out.date and not deadline and not eventful then
            for _, word in ipairs(w) do eventful = eventful or EVENT_WORDS[word.key] or false end
        end
        kind = eventful and "event" or "todo"
    end
    out.kind = kind
    if out.time and not out.date then out.date = today end
    if out.repeats and not out.date then out.date = today end
    -- An event is about someone, so a name in it says whose it is.
    if kind == "event" and not out.person_id then
        local p = mentioned(w, people)
        if p then out.person_id, out.person_name = p.id, p.name end
    end
    out.explicit = explicit or nil
    return out
end
end

-- ===== src/20-setup.lua =====
do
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
    "custom_list_footer", "custom_mrql_result", "custom_entity_picker_result",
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
                            back = row and row.id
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
end

-- ===== src/30-templates.lua =====
do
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
--     (`due`), list headers (`list-overview`) and shareable-note sidebars. Cards,
--     panel summaries, MRQL result cards, cells, hover cards and lightboxes
--     carry absolute dates and built-ins only.
--   * Surfaces without Alpine (list header, list footer, cell, MRQL result) get
--     server-side shortcodes and plain HTML only: no x- or @ attributes, no
--     [lazy], [reload] or [action].
--   * A shareable note's CustomHeader is the one slot that also renders on the
--     public share page. It is read-only, public-safe and built-ins only: no
--     crumb, link, editable control, owner or plugin shortcode. Everything
--     private goes in CustomSidebar, which share pages do not render.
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
        .. "[else]" .. H.meta_inline("birthday", ' format="date"') .. "[/conditional]"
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
    if t == "date" then return H.meta_inline(k, ' format="date"') end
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
    if t == "date" then return '[datetime path="' .. k .. '" editable="true"]' end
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
    if id then list = '<a href="' .. FH.core.list_url(spec, id) .. '">' .. list .. "</a>" end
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
        rows[#rows + 1] = H.fact("Visit date", H.when_field("StartDate", '[property path="StartDate" format="date"]'))
    elseif spec.key == "itinerary" then
        rows[#rows + 1] = H.fact("Dates", H.when_field("StartDate", '[property path="StartDate" format="date"]'
            .. H.when_field("EndDate", ' to [property path="EndDate" format="date"]')))
    end
    if extra_row then rows[#rows + 1] = extra_row end
    return '<dl class="fh-facts">' .. table.concat(rows) .. "</dl>"
end

function H.title_row(spec)
    local parts = { H.avatar(spec) }
    local st = H.status_field(spec)
    if st then parts[#parts + 1] = '[pills path="status" editable="true"]' end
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
            '<span class="fh-extra">Renews automatically on ' .. H.meta_inline("renews_on", ' format="date"') .. "</span>")
            .. "[/conditional]")
        .. H.when("starts_on", "not-empty", '<span class="fh-extra">Since ' .. H.meta_inline("starts_on", ' format="date"')
            .. " (" .. H.meta_inline("starts_on", ' format="relative"') .. ")</span>")
    return '<p class="fh-extras">' .. items .. "</p>"
        .. H.while_running('[conditional path="cancel_by" empty="true"]<p class="fh-notice">Set a cancel-by date to get reminders.</p>[/conditional]')
end

function H.EXTRAS.project()
    return H.when("budget", "not-empty", '<p class="fh-extras"><span class="fh-extra">Remaining budget: '
        .. H.money_calc("meta.budget - coalesce(meta.spent, 0)") .. "</span></p>")
end

function H.EXTRAS.shopping_list()
    return '<p class="fh-notice">Add a Todos block to this note to get tick boxes.</p>'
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

-- The public-safe header of a shareable note. Built-ins only, read-only.
function H.share_header(spec, _tax)
    local rows = {}
    for _, f in ipairs(H.header_fields(spec)) do
        rows[#rows + 1] = H.when(f.key, "not-empty", H.fact(f.label, H.value_inline(spec, f)))
    end
    if spec.key == "itinerary" then
        rows[#rows + 1] = H.when_field("StartDate", H.fact("Dates", '[property path="StartDate" format="date"]'
            .. H.when_field("EndDate", ' to [property path="EndDate" format="date"]')))
    end
    return '<div class="fh-share ' .. H.family_class(spec) .. '"><dl class="fh-facts">'
        .. table.concat(rows) .. "</dl></div>"
end

H.SHARE_NOTICE = '<p class="fh-notice">Sharing publishes the whole note: its title, description and body. '
    .. "Rotate the link to revoke it.</p>"

H.SHARE_CAUTION = {
    house_manual = '<p class="fh-notice fh-notice--warn">A manual about Wi-Fi or emergencies should be shared only '
        .. "with people you would hand the paper to.</p>",
    itinerary = '<p class="fh-notice fh-notice--warn">An itinerary with booking codes should be shared only '
        .. "with people you would hand the paper to.</p>",
    checklist = '<p class="fh-notice">Add a Todos block to this note to get tick boxes.</p>',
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
        items[#items + 1] = H.when_field("StartDate", '<span class="fh-muted">Visit</span> [property path="StartDate" format="date"]')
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
    local rows = {}
    for _, f in ipairs(FH.carrier_card_fields(spec)) do
        if #rows < 5 then
            rows[#rows + 1] = H.when(f.key, "not-empty", H.fact(f.label, H.value_inline(spec, f)))
        end
    end
    return '<div class="fh-title-row">' .. H.avatar(spec) .. " <strong>[property path=\"Name\"]</strong></div>"
        .. '<dl class="fh-facts">' .. table.concat(rows) .. "</dl>"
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
    parts[#parts + 1] = H.section("Related", "[relations][else][/relations]")
    parts[#parts + 1] = H.section("Documents", '[lazy]' .. H.quiet_mrql("type = resource ORDER BY created DESC", 10) .. "[/lazy]")
    if spec.key ~= "institution" then
        parts[#parts + 1] = H.section("Notes", '[lazy]' .. H.quiet_mrql("type = note ORDER BY created DESC", 10) .. "[/lazy]")
    end
    return table.concat(parts)
end

function H.footer(spec, tax)
    if spec.kind == "group" then
        if spec.key == "person" then return H.person_footer(tax) end
        return H.group_footer(spec)
    end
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

function T.for_carrier(spec, tax)
    local out = {}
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
        raw = ctx.entity and ctx.entity[attrs.field]
    else
        raw = H.lookup(ctx.value or {}, attrs.path or "")
    end
    if type(raw) ~= "string" or raw == "" then return "" end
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
        local nxt = freq and FH.dates.next_repeat(date, freq, today) or date
        return H.due_html(FH.dates.countdown(today, nxt), warn, label, nxt)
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
                when_date = FH.dates.next_repeat(date, freq, today)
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
        local ok, result = pcall(render, ctx)
        if ok then return result end
        mah.log("error", "family-hub shortcode failed", { error = tostring(result) })
        return '<span class="fh-muted">unavailable</span>'
    end
end

function T.register()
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
            { name = "repeat-path", type = "string", required = false, description = "A Meta path of a frequency (weekly, biweekly, monthly or yearly). The badge counts down to the next occurrence; an empty frequency is a single date." },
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
end

-- ===== src/40-hub.lua =====
do
-- The hub (lane C): the index and upcoming pages, quick add, browse, and the
-- sidebar block.
--
-- Contract with init (src/90-init.lua):
--
--   FH.hub.register()
--     Called from init(). Registers mah.page("index", ...) and the context page
--     "upcoming", and mah.inject("sidebar_top", ...). It reads the setup cache
--     with FH.core.taxonomy() and the date rules from FH.RULES.
--
-- Layout of this file, top to bottom:
--   1. queries   FH.hub.queries(tax, today, opts): the exact MRQL list (pure)
--   2. fetch     FH.hub.fetch(list): runs it, one result table per query key
--   3. model     FH.hub.model(tax, today, data, opts): items, buckets, grid (pure)
--   4. render    HTML sections from the model
--   5. register  pages and the sidebar block
--
-- Every hub query passes scope = "global" and limit = 100, because the host
-- default limit is 20 and the default scope would match nothing.

FH.hub = FH.hub or {}
local H = FH.hub
local D = FH.dates

H.LIMIT = 100
H.RECENT_DAYS = 14
H.UPCOMING_AHEAD = 365
H.PINNED_SHOWN = 12
H.LIST_SHOWN = 10
H.SOON_DAYS = 14
H.PATH = "/plugins/" .. FH.NAME
H.UPCOMING_PATH = "/plugins/" .. FH.NAME .. "/upcoming"

local function int(n)
    return string.format("%d", n)
end
H.int = int

-- Which fetched row set feeds each date rule.
H.RULE_DATA = {
    person_birthday = "persons", event_date = "events", trip_start = "trips",
    contract_cancel_by = "contracts", vehicle_inspection = "vehicles",
    vehicle_service = "vehicles", project_due = "projects", id_expiry = "id_documents",
    warranty_end = "receipts", visit_follow_up = "visit_logs", itinerary_start = "itineraries",
}

-- The query keys the upcoming page needs: just the dated ones.
H.UPCOMING_KEYS = {
    persons = true, events = true, trips = true, contracts = true, vehicles = true,
    projects = true, residences = true, id_documents = true, receipts = true,
    itineraries = true, visit_logs = true,
}

-- ---------------------------------------------------------------------------
-- 1. Queries
-- ---------------------------------------------------------------------------

-- The rule's [from, to) window for this render. The window always covers the
-- month shown in the grid as well as the Coming up reach.
function H.window(rule, today, opts)
    local from, to = D.window(today, opts.ahead or rule.ahead_days)
    if opts.grid_from and D.diff(opts.grid_from, from) > 0 then from = opts.grid_from end
    if opts.grid_to and D.diff(to, opts.grid_to) > 0 then to = opts.grid_to end
    return from, to
end

-- The ordered list of queries one render runs: { key, query, kind, complete }.
-- opts: ahead (days, overrides every rule), grid_from / grid_to (ISO dates the
-- month grid needs), only (set of keys to keep). A carrier whose id is missing
-- from the taxonomy yields no query.
function H.queries(tax, today, opts)
    opts = opts or {}
    local list = {}

    local function add(key, text, extra)
        if not text then return end
        if opts.only and not opts.only[key] then return end
        local entry = { key = key, query = text, kind = "items" }
        for k, v in pairs(extra or {}) do entry[k] = v end
        list[#list + 1] = entry
    end

    local function windowed(rule_id, open_start)
        local rule = FH.rules.get(rule_id)
        local from, to = H.window(rule, today, opts)
        if open_start then from = nil end
        return FH.rules.window_query(rule, tax, from, to)
    end

    local function ordered(carrier, order)
        local head = FH.rules.entity_clause(carrier, tax)
        return head and (head .. " ORDER BY " .. order) or nil
    end

    local recent = "created >= -" .. H.RECENT_DAYS .. "d"

    -- Groups (7). People and events are fetched whole: the year of a stored
    -- birthday says nothing about urgency, so Lua sorts them by next occurrence.
    add("persons", FH.rules.fetch_all_query(FH.rules.get("person_birthday"), tax), { complete = true })
    add("events", FH.rules.fetch_all_query(FH.rules.get("event_date"), tax), { complete = true })
    add("trips", windowed("trip_start"))
    add("contracts", ordered("contract", "meta.cancel_by ASC"))
    add("vehicles", ordered("vehicle", "meta.next_inspection ASC"))
    add("projects", windowed("project_due", true))
    add("residences", ordered("residence", "meta.moved_in ASC"))

    -- Resources (7).
    add("id_documents", windowed("id_expiry", true))
    add("receipts", windowed("warranty_end"))
    add("to_file_resources", 'type = resource AND tags = "to-file" ORDER BY created ASC')
    add("pinned_resources", 'type = resource AND tags = "important" ORDER BY created ASC')
    add("recent_resources", "type = resource AND " .. recent .. " ORDER BY created DESC")
    local default_id = tax and tax.default_resource_category
    if default_id then
        add("inbox_default", "type = resource AND category = " .. int(default_id) .. " ORDER BY created DESC")
    end
    add("inbox_unowned", "type = resource AND owner IS NULL ORDER BY created DESC")

    -- Notes (6).
    add("itineraries", windowed("itinerary_start"))
    add("visit_logs", windowed("visit_follow_up", true))
    add("to_file_notes", 'type = note AND tags = "to-file" ORDER BY created ASC')
    add("recent_notes", "type = note AND " .. recent .. " ORDER BY created DESC")
    add("shared_notes", "type = note AND shared = true ORDER BY created ASC")
    add("pinned_notes", 'type = note AND tags = "important" ORDER BY created ASC')

    -- Grouped (4): one count per carrier family for Browse, and the contract sum.
    add("count_groups", "type = group GROUP BY category COUNT()", { kind = "rows" })
    add("count_resources", "type = resource GROUP BY category COUNT()", { kind = "rows" })
    add("count_notes", "type = note GROUP BY noteType COUNT()", { kind = "rows" })
    local contract_head = FH.rules.entity_clause("contract", tax)
    if contract_head then
        add("contract_totals", contract_head .. " AND " .. FH.rules.CONTRACT_ACTIVE
            .. " GROUP BY meta.billing COUNT() SUM(meta.cost)", { kind = "rows" })
    end
    return list
end

-- ---------------------------------------------------------------------------
-- 2. Fetch
-- ---------------------------------------------------------------------------

-- Runs the queries as the viewing user. A failing query becomes that key's `err`
-- and never an error of the page: its section renders an error state.
function H.fetch(list)
    local data = {}
    for _, q in ipairs(list) do
        local ok, result, err = pcall(mah.db.mrql_query, q.query, { limit = H.LIMIT, scope = "global" })
        local entry = { query = q.query, kind = q.kind, items = {}, rows = {} }
        if not ok then
            entry.err = tostring(result)
        elseif result == nil then
            entry.err = tostring(err or "the query failed")
        elseif q.kind == "rows" then
            entry.rows = result.rows or {}
        else
            entry.items = result.items or {}
            entry.truncated = #entry.items >= H.LIMIT and not q.complete
        end
        data[q.key] = entry
    end
    return data
end

-- ---------------------------------------------------------------------------
-- 3. Model
-- ---------------------------------------------------------------------------

local function truthy(v)
    return v == true or v == "true" or v == 1
end

local function meta_of(row)
    return type(row.meta) == "table" and row.meta or {}
end

-- A meta value that holds a calendar date, as an ISO day, or nil.
local function iso_day(v)
    if type(v) ~= "string" or #v < 10 then return nil end
    local day = v:sub(1, 10)
    if D.parse(day) then return day end
    return nil
end

function H.row_date(rule, row)
    if rule.source == "start_date" then return iso_day(row.startDate) end
    return iso_day(meta_of(row)[rule.field])
end

-- The Lua twin of a rule's MRQL `filter`: the query already applies it to
-- windowed sets, but contracts and vehicles are fetched unfiltered.
function H.row_passes(rule, row)
    local status = meta_of(row).status
    if rule.id == "contract_cancel_by" then
        return status == nil or status == "" or status == "active"
    end
    if rule.id == "project_due" then
        return status ~= "done"
    end
    return true
end

local function first_word(name)
    return (tostring(name or ""):match("^%S+")) or ""
end

-- The first UTF-8 character of a string ("" for an empty one), upper-cased only
-- when it is ASCII: a byte-wise :sub(1, 1) would cut a multi-byte letter in half.
function H.first_char(s)
    local ch = tostring(s or ""):match("^[\1-\127\194-\244][\128-\191]*") or ""
    if #ch == 1 then ch = ch:upper() end
    return ch
end

-- id -> carrier spec, per entity kind, from the taxonomy cache.
function H.reverse(tax)
    local rev = { group = {}, note = {}, resource = {} }
    for _, spec in ipairs(FH.carriers) do
        local id = FH.core.carrier_id(tax, spec.key)
        if id then rev[spec.kind][id] = spec end
    end
    return rev
end

-- The carrier spec of an mrql_query item, or nil.
function H.spec_of(rev, row)
    if row.entity_type == "group" then return rev.group[row.categoryId] end
    if row.entity_type == "note" then return rev.note[row.noteTypeId] end
    return rev.resource[row.resourceCategoryId]
end

local function url_of(row)
    return FH.core.entity_url(row.entity_type or "group", int(row.id))
end

-- "Alex's passport": a Person owner is named by first name, any other owner is
-- appended by the renderer. The name is left alone when it already says whose it is.
function H.owned_title(name, owner)
    if owner and owner.kind == "persons" then
        local first = first_word(owner.name)
        if first ~= "" and not tostring(name):lower():find(first:lower(), 1, true) then
            return first .. "'s " .. name
        end
    end
    return name
end

-- One dated row of a rule as a display item.
function H.make_item(rule, row, date, days, owners)
    local owner = row.ownerId and owners[row.ownerId] or nil
    local spec = FH.carrier[rule.carrier]
    local item = {
        rule = rule.id, carrier = rule.carrier, chip = spec and spec.name or rule.carrier,
        label = rule.label, date = date, days = days,
        title = H.owned_title(row.name or "", owner), url = url_of(row),
        owner_id = row.ownerId, key = rule.carrier .. ":" .. int(row.id),
    }
    if owner and owner.kind ~= "persons" then item.owner_label = owner.name end
    return item
end

-- A birthday or event as an item for the occurrence on `date`.
local function recurring_item(rule, row, date, days, years, year_unknown)
    local spec = FH.carrier[rule.carrier]
    local item = {
        rule = rule.id, carrier = rule.carrier, chip = spec and spec.name or rule.carrier,
        label = rule.label, date = date, days = days, url = url_of(row),
        key = rule.carrier .. ":" .. int(row.id), owner_id = row.ownerId,
    }
    if rule.recurring == "birthday" then
        item.person_id = row.id
        if years and not year_unknown then
            item.title = (row.name or "") .. " turns " .. years
            item.age = years
        else
            item.title = (row.name or "") .. "'s birthday"
        end
        item.label = "Birthday"
    else
        item.title = row.name or ""
        if years and years > 0 then item.note = years == 1 and "1 year" or (years .. " years") end
    end
    return item
end

-- How many days one occurrence of an event covers: 1 without a usable last day.
function H.event_length(meta)
    local span = D.diff(iso_day(meta.date), iso_day(meta.ends_on))
    if not span or span < 0 or span > 366 then return 1 end
    return span + 1
end

-- "15:30" from an event's time field, or nil for an all-day event.
function H.event_time(meta)
    if type(meta.time) ~= "string" then return nil end
    local h, m = meta.time:match("^%s*(%d%d?):(%d%d)%s*$")
    if not h or tonumber(h) > 23 or tonumber(m) > 59 then return nil end
    return string.format("%02d:%02d", tonumber(h), tonumber(m))
end

-- The next occurrence of a birthday or event on or after `from_iso`: its date, the
-- years since the first one (birthdays and yearly events), and whether the birth
-- year is unknown. An event of several days that is still running counts from its
-- first day, which then lies before `from_iso`.
local function occurrence(rule, row, from_iso)
    local meta = meta_of(row)
    if rule.recurring == "birthday" then
        local birthday = iso_day(meta.birthday)
        if not birthday then return nil end
        local yu = truthy(meta.year_unknown)
        local nxt, years = D.next_birthday(birthday, from_iso, yu)
        return nxt, years, yu
    end
    local date = iso_day(meta.date)
    if not date then return nil end
    local freq = FH.rules.event_repeats(meta)
    local length = H.event_length(meta)
    local nxt = D.next_repeat(date, freq, D.add(from_iso, 1 - length))
    if not nxt and not freq then nxt = date end
    local years = nil
    if nxt and freq == "yearly" then years = D.parse(nxt) - D.parse(date) end
    return nxt, years, false
end

local function bin_items(residences, today)
    local items = {}
    local names = { [0] = D.weekday_name(today), [1] = D.weekday_name(D.add(today, 1)) }
    for _, row in ipairs(residences) do
        local days_set = meta_of(row).trash_days
        if type(days_set) == "table" then
            for offset = 0, 1 do
                if FH.util.contains(days_set, names[offset]) then
                    items[#items + 1] = {
                        rule = "bin_day", carrier = "residence", chip = "Bin day", label = "Bin day",
                        date = D.add(today, offset), days = offset,
                        title = "Bin day " .. (offset == 0 and "today" or "tomorrow") .. ": " .. (row.name or ""),
                        url = url_of(row), key = "bin:" .. int(row.id) .. ":" .. offset,
                    }
                end
            end
        end
    end
    return items
end

local function by_days(a, b)
    if a.days ~= b.days then return a.days < b.days end
    if a.title ~= b.title then return a.title < b.title end
    return a.key < b.key
end

-- Keeps the items of one person, or all of them when no person is chosen.
function H.for_person(items, person)
    if not person then return items end
    local out = {}
    for _, it in ipairs(items) do
        if it.owner_id == person or it.person_id == person then out[#out + 1] = it end
    end
    return out
end

-- Everything the renderer shows, computed from the fetched rows. Pure.
-- opts: person (id or nil), month ("YYYY-MM"), ahead (days or nil)
function H.model(tax, today, data, opts)
    opts = opts or {}
    local function rows(key) return data[key] and data[key].items or {} end
    local rev = H.reverse(tax)
    local m = {
        today = today, tomorrow = D.add(today, 1), rev = rev, person = opts.person,
        month = opts.month or D.ym(today),
    }

    m.owners = {}
    for _, key in ipairs({ "persons", "residences", "vehicles", "contracts" }) do
        for _, row in ipairs(rows(key)) do
            m.owners[row.id] = { name = row.name or "", kind = key }
        end
    end

    local grid_first = D.parse_ym(m.month) or D.month_start(today)
    local grid_end = D.month_end_exclusive(grid_first)
    m.grid_first, m.grid_end = grid_first, grid_end

    local coming, overdue, grid = {}, {}, {}

    local function put_grid(item)
        if D.diff(grid_first, item.date) >= 0 and D.diff(item.date, grid_end) > 0 then
            grid[#grid + 1] = item
        end
    end

    for _, rule in ipairs(FH.RULES) do
        -- A rule the list overviews own is not a hub section: the hub stays at 24 queries.
        local ahead = opts.ahead or rule.ahead_days
        for _, row in ipairs(not rule.overview_only and rows(H.RULE_DATA[rule.id]) or {}) do
            if rule.recurring then
                local nxt, years, yu = occurrence(rule, row, today)
                if nxt then
                    local days = D.diff(today, nxt)
                    if days >= 0 and days < ahead then coming[#coming + 1] = recurring_item(rule, row, nxt, days, years, yu) end
                end
                local in_month, y2, yu2 = occurrence(rule, row, grid_first)
                if in_month then
                    put_grid(recurring_item(rule, row, in_month, D.diff(today, in_month), y2, yu2))
                end
            elseif H.row_passes(rule, row) then
                local date = H.row_date(rule, row)
                if date then
                    local days = D.diff(today, date)
                    local item = H.make_item(rule, row, date, days, m.owners)
                    if days >= 0 and days < ahead then coming[#coming + 1] = item end
                    local reach = rule.attention and (rule.attention.back_days == nil or -days <= rule.attention.back_days)
                    if days < 0 and rule.attention and reach then
                        item.reason = rule.attention.label
                        overdue[#overdue + 1] = item
                    end
                    put_grid(item)
                end
            end
        end
    end

    for _, item in ipairs(bin_items(rows("residences"), today)) do coming[#coming + 1] = item end

    table.sort(coming, by_days)
    table.sort(overdue, function(a, b)
        if a.days ~= b.days then return a.days < b.days end
        return a.key < b.key
    end)
    table.sort(grid, by_days)

    m.coming = H.for_person(coming, opts.person)
    m.overdue = H.for_person(overdue, opts.person)
    m.grid = H.for_person(grid, opts.person)

    -- Day buckets of the Coming up list.
    m.buckets = { today = {}, this_week = {}, this_month = {}, later = {} }
    for _, item in ipairs(m.coming) do
        local name = item.days == 0 and "today" or D.bucket(item.days)
        local bucket = m.buckets[name]
        if bucket then bucket[#bucket + 1] = item end
    end

    -- The one "dates need updating" row: an active contract whose cancel_by and
    -- renews_on both lie in the past and that is not already listed as overdue.
    local listed = {}
    for _, item in ipairs(m.overdue) do listed[item.key] = true end
    m.stale_contracts = {}
    for _, row in ipairs(rows("contracts")) do
        local meta = meta_of(row)
        local cancel, renew = iso_day(meta.cancel_by), iso_day(meta.renews_on)
        local key = "contract:" .. int(row.id)
        if H.row_passes(FH.rules.get("contract_cancel_by"), row) and cancel and renew
            and D.diff(today, cancel) < 0 and D.diff(today, renew) < 0 and not listed[key]
            and (not opts.person or row.ownerId == opts.person) then
            m.stale_contracts[#m.stale_contracts + 1] = { name = row.name or "", url = url_of(row) }
        end
    end

    -- Needs attention also holds the to-file items. Gift ideas stay out of every
    -- dashboard list so a surprise is not spoiled in passing.
    local gift = FH.core.carrier_id(tax, "gift_idea")
    local function visible(row)
        if row.entity_type == "note" and gift and row.noteTypeId == gift then return false end
        if opts.person and row.ownerId ~= opts.person then return false end
        return true
    end
    local function pick(key)
        local out = {}
        for _, row in ipairs(rows(key)) do
            if visible(row) then out[#out + 1] = row end
        end
        return out
    end
    m.to_file = {}
    for _, key in ipairs({ "to_file_resources", "to_file_notes" }) do
        for _, row in ipairs(pick(key)) do m.to_file[#m.to_file + 1] = row end
    end

    m.pinned = {}
    for _, key in ipairs({ "pinned_notes", "pinned_resources" }) do
        for _, row in ipairs(pick(key)) do m.pinned[#m.pinned + 1] = row end
    end
    m.recent_notes = pick("recent_notes")
    m.recent_resources = pick("recent_resources")

    -- Inbox: the Default category and unowned resources, each resource once.
    m.inbox = {}
    local seen = {}
    for _, key in ipairs({ "inbox_default", "inbox_unowned" }) do
        for _, row in ipairs(rows(key)) do
            if not seen[row.id] then
                seen[row.id] = true
                m.inbox[#m.inbox + 1] = row
            end
        end
    end

    m.shared = rows("shared_notes")

    -- People, with the next birthday.
    m.people = {}
    local rule = FH.rules.get("person_birthday")
    for _, row in ipairs(rows("persons")) do
        local person = { row = row, name = row.name or "", meta = meta_of(row) }
        local nxt, years, yu = occurrence(rule, row, today)
        if nxt then
            person.next_birthday = nxt
            person.days = D.diff(today, nxt)
            if not yu and years then person.turns = years end
            local birthday = iso_day(person.meta.birthday)
            if birthday and not yu then person.age = D.age_on(birthday, today, false) end
        end
        m.people[#m.people + 1] = person
    end
    table.sort(m.people, function(a, b)
        if a.name ~= b.name then return a.name < b.name end
        return a.row.id < b.row.id
    end)

    -- Household: monthly contract total from the grouped rows, never from a
    -- limited list. cost is per billing period: quarterly / 3, yearly / 12.
    local divisor = { monthly = 1, quarterly = 3, yearly = 12 }
    m.contracts_active, m.contracts_monthly, m.totals_ok = 0, 0, false
    local totals = data.contract_totals
    if totals and not totals.err then
        m.totals_ok = true
        for _, row in ipairs(totals.rows) do
            local billing = row["meta.billing"]
            if billing == nil or billing == "" then billing = "monthly" end
            m.contracts_active = m.contracts_active + (tonumber(row.count) or 0)
            m.contracts_monthly = m.contracts_monthly + (tonumber(row["sum_meta.cost"]) or 0) / (divisor[billing] or 1)
        end
    end

    -- Browse counts, by carrier id from kv so an empty carrier shows 0.
    m.counts = {}
    local sources = { group = { "count_groups", "category" }, note = { "count_notes", "noteType" },
        resource = { "count_resources", "category" } }
    for kind, src in pairs(sources) do
        local entry = data[src[1]]
        m.counts[kind] = { ok = entry ~= nil and not entry.err, by_id = {} }
        if entry and not entry.err then
            for _, row in ipairs(entry.rows) do
                local id = tonumber(row[src[2]])
                if id then m.counts[kind].by_id[id] = tonumber(row.count) or 0 end
            end
        end
    end
    return m
end

-- ---------------------------------------------------------------------------
-- 4. Render
-- ---------------------------------------------------------------------------

local esc = FH.util.esc

local function attr(s) return esc(s) end

-- A link to the hub that keeps the person and month choice in the URL.
function H.hub_url(path, person, month)
    local params = {}
    if person then params[#params + 1] = "person=" .. int(person) end
    if month then params[#params + 1] = "month=" .. month end
    if #params == 0 then return path end
    return path .. "?" .. table.concat(params, "&")
end

local function link(url, text, class)
    return '<a' .. (class and (' class="' .. class .. '"') or "") .. ' href="' .. attr(url) .. '">' .. esc(text) .. "</a>"
end

local function notice(html, warn, role)
    return '<div class="fh-notice' .. (warn and " fh-notice--warn" or "") .. '"'
        .. (role and (' role="' .. role .. '"') or "") .. ">" .. html .. "</div>"
end

local function section(id, title, body)
    return '<section class="fh-section" id="' .. id .. '" aria-labelledby="' .. id .. '-h">'
        .. '<h2 class="fh-section__title" id="' .. id .. '-h">' .. esc(title) .. "</h2>" .. body .. "</section>"
end

local function subheading(text)
    return '<h3 class="fh-section__sub">' .. esc(text) .. "</h3>"
end

local function list(items)
    if #items == 0 then return "" end
    return '<ul class="fh-list" role="list">' .. table.concat(items) .. "</ul>"
end

function H.due_badge(days)
    local state = "ok"
    if days < 0 then
        state = "overdue"
    elseif days <= H.SOON_DAYS then
        state = "soon"
    end
    return '<span class="fh-due fh-due--' .. state .. '">' .. esc(D.relative_text(days)) .. "</span>"
end

-- One Coming up or Needs attention row.
function H.item_html(item)
    local meta = {}
    meta[#meta + 1] = '<span class="fh-chip">' .. esc(item.chip) .. "</span>"
    if item.owner_label then meta[#meta + 1] = '<span>' .. esc(item.owner_label) .. "</span>" end
    local label = item.reason or item.label
    if item.note then label = label .. " (" .. item.note .. ")" end
    meta[#meta + 1] = '<time datetime="' .. item.date .. '">' .. esc(label .. " " .. item.date) .. "</time>"
    meta[#meta + 1] = H.due_badge(item.days)
    return '<li class="fh-item" data-key="' .. attr(item.key) .. '" data-days="' .. item.days .. '">'
        .. '<span class="fh-item__main">' .. link(item.url, item.title) .. "</span>"
        .. '<span class="fh-item__meta">' .. table.concat(meta) .. "</span></li>"
end

local function row_li(row, chip)
    return '<li class="fh-item" data-key="' .. attr((row.entity_type or "item") .. ":" .. int(row.id)) .. '">'
        .. '<span class="fh-item__main">' .. link(url_of(row), row.name ~= "" and row.name or "(unnamed)") .. "</span>"
        .. '<span class="fh-item__meta"><span class="fh-chip">' .. esc(chip) .. "</span></span></li>"
end

local function chip_of(m, row)
    local spec = H.spec_of(m.rev, row)
    if spec then return spec.name end
    if row.entity_type == "note" then return "Note" end
    if row.entity_type == "resource" then return "File" end
    return "Group"
end

-- "Showing the first 100" with a way to the rest, for the keys that hit the limit.
local function truncation(data, keys, labels)
    local parts = {}
    for _, key in ipairs(keys) do
        local entry = data[key]
        if entry and entry.truncated then
            parts[#parts + 1] = "Showing the first " .. H.LIMIT .. " " .. labels[key] .. " ("
                .. link(FH.core.mrql_url(entry.query), "show all") .. ")."
        end
    end
    if #parts == 0 then return "" end
    return '<p class="fh-muted">' .. table.concat(parts, " ") .. "</p>"
end

local function section_error(data, keys)
    for _, key in ipairs(keys) do
        local entry = data[key]
        if entry and entry.err then
            return notice("This section could not load: " .. esc(entry.err) .. ". Reload the page to try again.", true, "alert")
        end
    end
    return nil
end

local function quick_add_links(tax, keys)
    local out = {}
    for _, key in ipairs(keys) do
        local spec = FH.carrier[key]
        local id = FH.core.carrier_id(tax, key)
        if spec and id then
            out[#out + 1] = '<li>' .. link(FH.core.new_url(spec, id), "Add " .. spec.name:lower(), "fh-btn") .. "</li>"
        end
    end
    return out
end

local QUICK_ADD = {
    "person", "event", "trip", "contract", "vehicle", "recipe", "shopping_list", "checklist",
    "visit_log", "memory", "id_document", "receipt", "medical_record", "photo",
}

local function month_title(ym)
    local names = { "January", "February", "March", "April", "May", "June", "July", "August",
        "September", "October", "November", "December" }
    local y, mo = ym:match("^(%d%d%d%d)-(%d%d)$")
    return names[tonumber(mo)] .. " " .. y
end

-- The month grid: a real table, Monday first, from rows already fetched.
function H.grid_html(m, path)
    local ym = m.month
    local first = m.grid_first
    local y, mo = D.parse(first)
    local days_in = D.days_in_month(y, mo)
    local lead = (D.weekday(first) + 6) % 7
    local by_day = {}
    for _, item in ipairs(m.grid) do
        by_day[item.date] = by_day[item.date] or {}
        table.insert(by_day[item.date], item)
    end

    local heads = {}
    local names = { { "Mon", "Monday" }, { "Tue", "Tuesday" }, { "Wed", "Wednesday" }, { "Thu", "Thursday" },
        { "Fri", "Friday" }, { "Sat", "Saturday" }, { "Sun", "Sunday" } }
    for _, n in ipairs(names) do
        heads[#heads + 1] = '<th scope="col" abbr="' .. n[2] .. '">' .. n[1] .. "</th>"
    end

    local cells = {}
    for _ = 1, lead do cells[#cells + 1] = '<td class="fh-month__day fh-month__day--other"></td>' end
    for day = 1, days_in do
        local iso = D.fmt(y, mo, day)
        local classes = "fh-month__day"
        local aria = ""
        if iso == m.today then
            classes = classes .. " fh-month__day--today"
            aria = ' aria-current="date"'
        end
        local items = {}
        for _, item in ipairs(by_day[iso] or {}) do
            items[#items + 1] = '<li><a href="' .. attr(item.url) .. '" title="' .. attr(item.title) .. '">'
                .. esc(item.title) .. "</a></li>"
        end
        cells[#cells + 1] = '<td class="' .. classes .. '"' .. aria .. ' data-date="' .. iso .. '">'
            .. '<time datetime="' .. iso .. '">' .. day .. "</time>"
            .. (#items > 0 and ('<ul class="fh-list" role="list">' .. table.concat(items) .. "</ul>") or "")
            .. "</td>"
    end
    while #cells % 7 ~= 0 do cells[#cells + 1] = '<td class="fh-month__day fh-month__day--other"></td>' end

    local rows = {}
    for i = 1, #cells, 7 do
        rows[#rows + 1] = "<tr>" .. table.concat(cells, "", i, i + 6) .. "</tr>"
    end

    local nav = {
        link(H.hub_url(path, m.person, D.shift_month(ym, -1)), "Previous month", "fh-btn"),
        link(H.hub_url(path, m.person, D.shift_month(ym, 1)), "Next month", "fh-btn"),
    }
    if ym ~= D.ym(m.today) then
        nav[#nav + 1] = link(H.hub_url(path, m.person, nil), "This month", "fh-btn")
    end
    return '<div class="fh-actions" role="group" aria-label="Choose a month">' .. table.concat(nav) .. "</div>"
        .. '<table class="fh-month" data-month="' .. ym .. '"><caption>' .. esc(month_title(ym)) .. "</caption>"
        .. "<thead><tr>" .. table.concat(heads) .. "</tr></thead><tbody>" .. table.concat(rows) .. "</tbody></table>"
end

-- The person chips: real links, so the choice lives in the URL and works with
-- no JavaScript. aria-current marks the chosen one.
function H.person_chips(m, path)
    local chips = {}
    local function chip(label, url, on)
        chips[#chips + 1] = '<li>' .. '<a class="fh-btn" href="' .. attr(url) .. '"'
            .. (on and ' aria-current="true"' or "") .. ">" .. esc(label)
            .. (on and ' <span class="fh-sr-only">(selected)</span>' or "") .. "</a></li>"
    end
    chip("Everyone", H.hub_url(path, nil, m.month ~= D.ym(m.today) and m.month or nil), m.person == nil)
    for _, p in ipairs(m.people) do
        chip(p.name, H.hub_url(path, p.row.id, m.month ~= D.ym(m.today) and m.month or nil), m.person == p.row.id)
    end
    return '<nav aria-label="Filter by person"><ul class="fh-actions" role="list">' .. table.concat(chips) .. "</ul></nav>"
end

local BUCKET_TITLES = {
    { "today", "Today" }, { "this_week", "This week" }, { "this_month", "This month" }, { "later", "Later" },
}

local function windows_text(ahead)
    if ahead then return "next " .. ahead .. " days" end
    return "next 60 days; ID documents 180 days, warranties 90"
end

function H.sections(tax, m, data, opts)
    local out = {}
    local path = opts.path

    -- Coming up ----------------------------------------------------------------
    local parts = {}
    local err = section_error(data, { "persons", "events", "trips", "contracts", "vehicles", "projects",
        "id_documents", "receipts", "itineraries", "visit_logs" })
    if err then parts[#parts + 1] = err end
    local shown = 0
    for _, b in ipairs(BUCKET_TITLES) do
        local items = {}
        for _, item in ipairs(m.buckets[b[1]]) do
            items[#items + 1] = H.item_html(item)
            shown = shown + 1
        end
        if #items > 0 then
            parts[#parts + 1] = '<div data-bucket="' .. b[1] .. '">' .. subheading(b[2]) .. list(items) .. "</div>"
        end
    end
    if shown == 0 then
        local hint = "Nothing is coming up. Add a birthday to a person, or a date to a contract, trip or vehicle."
        local quick = quick_add_links(tax, { "person", "contract" })
        parts[#parts + 1] = '<p class="fh-muted">' .. esc(hint) .. "</p>"
            .. (#quick > 0 and ('<ul class="fh-actions" role="list">' .. table.concat(quick) .. "</ul>") or "")
    end
    parts[#parts + 1] = truncation(data, { "trips", "contracts", "vehicles", "projects", "id_documents", "receipts",
        "itineraries", "visit_logs" }, {
        trips = "trips", contracts = "contracts", vehicles = "vehicles", projects = "projects",
        id_documents = "ID documents", receipts = "receipts", itineraries = "itineraries", visit_logs = "visit logs",
    })
    if opts.mode == "hub" then
        parts[#parts + 1] = '<p>' .. link(H.UPCOMING_PATH, "See the full 12-month list") .. "</p>"
    end
    parts[#parts + 1] = '<div class="fh-monthwrap">' .. subheading("Month") .. H.grid_html(m, path) .. "</div>"
    local lead = "Windows: " .. windows_text(opts.ahead) .. ". Today is " .. m.today .. " (the server's date)."
    local coming = '<p class="fh-muted">' .. esc(lead) .. "</p>" .. table.concat(parts)
    local coming_section = section("coming-up", opts.mode == "hub" and "Coming up" or "Next 12 months", coming)

    if opts.mode == "upcoming" then
        out[#out + 1] = coming_section
        return out
    end

    -- Pinned -------------------------------------------------------------------
    do
        local err1 = section_error(data, { "pinned_notes", "pinned_resources" })
        local items = {}
        for i, row in ipairs(m.pinned) do
            if i > H.PINNED_SHOWN then break end
            items[#items + 1] = row_li(row, chip_of(m, row))
        end
        local body = err1 or ""
        if #items == 0 and not err1 then
            body = '<p class="fh-muted">Nothing is pinned. Tag a note or file <em>important</em> to keep it here.</p>'
        end
        out[#out + 1] = section("pinned", "Pinned", body .. list(items)
            .. (#m.pinned > H.PINNED_SHOWN and ('<p class="fh-muted">Showing the first ' .. H.PINNED_SHOWN
                .. " of " .. #m.pinned .. ".</p>") or ""))
    end

    -- Quick add ----------------------------------------------------------------
    do
        local quick = quick_add_links(tax, QUICK_ADD)
        local body = #quick > 0 and ('<ul class="fh-actions" role="list">' .. table.concat(quick) .. "</ul>")
            or '<p class="fh-muted">Quick add appears once setup has run.</p>'
        out[#out + 1] = section("quick-add", "Quick add", body)
    end

    out[#out + 1] = coming_section

    -- Needs attention ----------------------------------------------------------
    do
        local err2 = section_error(data, { "contracts", "vehicles", "projects", "id_documents", "visit_logs",
            "to_file_notes", "to_file_resources" })
        local parts2 = { err2 or "" }
        local items = {}
        for _, item in ipairs(m.overdue) do items[#items + 1] = H.item_html(item) end
        if #items > 0 then
            parts2[#parts2 + 1] = '<div data-kind="overdue">' .. subheading("Overdue") .. list(items) .. "</div>"
        end
        local files = {}
        for i, row in ipairs(m.to_file) do
            if i > H.LIST_SHOWN then break end
            files[#files + 1] = row_li(row, chip_of(m, row))
        end
        if #files > 0 then
            local more = #m.to_file > H.LIST_SHOWN and ('<p class="fh-muted">Showing the first ' .. H.LIST_SHOWN
                .. " of " .. #m.to_file .. ". " .. link(FH.core.mrql_url('tags = "to-file" ORDER BY created ASC'), "Show all")
                .. "</p>") or ""
            parts2[#parts2 + 1] = '<div data-kind="to-file">' .. subheading("To file") .. list(files) .. more .. "</div>"
        end
        if #m.stale_contracts > 0 then
            local names = {}
            for i, c in ipairs(m.stale_contracts) do
                if i > 5 then break end
                names[#names + 1] = link(c.url, c.name)
            end
            parts2[#parts2 + 1] = '<div class="fh-notice fh-notice--warn" data-kind="stale"><p><strong>Dates need updating.</strong> '
                .. #m.stale_contracts .. (#m.stale_contracts == 1 and " active contract has" or " active contracts have")
                .. " a cancel-by and a renewal date that have both passed: " .. table.concat(names, ", ")
                .. ". They were probably renewed. Roll the dates forward.</p></div>"
        end
        if #items == 0 and #files == 0 and #m.stale_contracts == 0 and not err2 then
            parts2[#parts2 + 1] = '<p class="fh-muted">Nothing needs attention.</p>'
        end
        parts2[#parts2 + 1] = truncation(data, { "contracts", "vehicles", "projects", "id_documents", "visit_logs",
            "to_file_notes", "to_file_resources" }, {
            contracts = "contracts", vehicles = "vehicles", projects = "projects", id_documents = "ID documents",
            visit_logs = "visit logs", to_file_notes = "notes to file", to_file_resources = "files to file",
        })
        out[#out + 1] = section("needs-attention", "Needs attention", table.concat(parts2))
    end

    -- Inbox --------------------------------------------------------------------
    do
        local err3 = section_error(data, { "inbox_default", "inbox_unowned" })
        local items = {}
        for i, row in ipairs(m.inbox) do
            if i > H.LIST_SHOWN then break end
            items[#items + 1] = row_li(row, row.ownerId and "Uncategorized" or "No owner")
        end
        local body = err3 or ""
        if #items == 0 and not err3 then
            body = '<p class="fh-muted">The inbox is empty. New uploads without a category or an owner land here.</p>'
        end
        local more = {}
        if #m.inbox > H.LIST_SHOWN then more[#more + 1] = "Showing the first " .. H.LIST_SHOWN .. " of " .. #m.inbox .. "." end
        local all = {}
        if tax.default_resource_category then
            all[#all + 1] = link("/resources?ResourceCategoryId=" .. int(tax.default_resource_category), "All uncategorized files")
        end
        all[#all + 1] = link(FH.core.mrql_url("type = resource AND owner IS NULL ORDER BY created DESC"), "All files without an owner")
        body = body .. list(items) .. '<p class="fh-muted">' .. esc(table.concat(more, " ")) .. " " .. table.concat(all, " | ") .. "</p>"
        local trunc = truncation(data, { "inbox_default", "inbox_unowned" },
            { inbox_default = "uncategorized files", inbox_unowned = "files without an owner" })
        out[#out + 1] = section("inbox", "Inbox", body .. trunc)
    end

    -- People -------------------------------------------------------------------
    do
        local err4 = section_error(data, { "persons" })
        local items = {}
        for _, p in ipairs(m.people) do
            local emoji = type(p.meta.emoji) == "string" and p.meta.emoji ~= "" and p.meta.emoji or nil
            local avatar = emoji or H.first_char(first_word(p.name))
            local facts = {}
            if p.age then facts[#facts + 1] = "age " .. p.age end
            if p.next_birthday then
                local when = p.days == 0 and "today" or (p.days == 1 and "tomorrow" or ("in " .. p.days .. " days"))
                facts[#facts + 1] = "birthday " .. p.next_birthday:sub(6) .. " (" .. when .. ")"
            end
            if type(p.meta.role) == "string" and p.meta.role ~= "" then facts[#facts + 1] = (p.meta.role:gsub("_", " ")) end
            items[#items + 1] = '<li class="fh-item" data-key="person:' .. int(p.row.id) .. '">'
                .. '<span class="fh-avatar" aria-hidden="true">' .. esc(avatar) .. "</span>"
                .. '<span class="fh-item__main">' .. link(url_of(p.row), p.name) .. "</span>"
                .. '<span class="fh-item__meta">' .. esc(table.concat(facts, ", ")) .. "</span></li>"
        end
        local body = err4 or ""
        if #items == 0 and not err4 then
            local quick = quick_add_links(tax, { "person" })
            body = '<p class="fh-muted">No people yet.</p>' .. (#quick > 0 and ('<ul class="fh-actions" role="list">' .. quick[1] .. "</ul>") or "")
        end
        out[#out + 1] = section("people", "People", body .. list(items))
    end

    -- Household ----------------------------------------------------------------
    do
        local err5 = section_error(data, { "residences", "vehicles", "contracts", "contract_totals" })
        local parts5 = { err5 or "" }
        local function carrier_list(title, key, carrier, intro)
            local items = {}
            for i, row in ipairs(data[key] and data[key].items or {}) do
                if i > H.LIST_SHOWN then break end
                local sub = {}
                local meta = meta_of(row)
                if carrier == "vehicle" and meta.make_model and meta.make_model ~= "" and meta.make_model ~= row.name then sub[#sub + 1] = tostring(meta.make_model) end
                if carrier == "residence" and type(meta.kind) == "string" and meta.kind ~= "" then sub[#sub + 1] = (meta.kind:gsub("_", " ")) end
                if carrier == "contract" then
                    if meta.provider and meta.provider ~= "" then sub[#sub + 1] = tostring(meta.provider) end
                    if type(meta.cost) == "number" then sub[#sub + 1] = string.format("%.2f %s", meta.cost, FH.CURRENCY) end
                    if meta.status == "ended" or meta.status == "cancelled" then sub[#sub + 1] = tostring(meta.status) end
                end
                items[#items + 1] = '<li class="fh-item" data-key="' .. carrier .. ":" .. int(row.id) .. '">'
                    .. '<span class="fh-item__main">' .. link(url_of(row), row.name or "") .. "</span>"
                    .. '<span class="fh-item__meta">' .. esc(table.concat(sub, ", ")) .. "</span></li>"
            end
            local spec, id = FH.carrier[carrier], FH.core.carrier_id(tax, carrier)
            local foot = ""
            if spec and id then
                foot = '<p class="fh-muted">' .. link(FH.core.list_url(spec, id), "All " .. spec.plural:lower()) .. " | "
                    .. link(FH.core.new_url(spec, id), "Add " .. spec.name:lower()) .. "</p>"
            end
            if #items == 0 then
                return subheading(title) .. (intro or "") .. '<p class="fh-muted">None yet.</p>' .. foot
            end
            return subheading(title) .. (intro or "") .. list(items) .. foot
        end
        parts5[#parts5 + 1] = carrier_list("Residences", "residences", "residence")
        parts5[#parts5 + 1] = carrier_list("Vehicles", "vehicles", "vehicle")
        local summary
        if m.totals_ok then
            summary = '<p data-kind="contract-summary">' .. m.contracts_active .. " active "
                .. (m.contracts_active == 1 and "contract" or "contracts") .. ", about "
                .. '<strong>' .. esc(string.format("%.2f %s", m.contracts_monthly, FH.CURRENCY)) .. "</strong> per month.</p>"
        else
            summary = '<p class="fh-muted">The contract total is not available.</p>'
        end
        parts5[#parts5 + 1] = carrier_list("Contracts", "contracts", "contract", summary)
        out[#out + 1] = section("household", "Household", table.concat(parts5))
    end

    -- Shared publicly ----------------------------------------------------------
    do
        local err6 = section_error(data, { "shared_notes" })
        local items = {}
        for i, row in ipairs(m.shared) do
            if i > H.LIST_SHOWN then break end
            items[#items + 1] = row_li(row, chip_of(m, row))
        end
        local body = '<p class="fh-muted">Anyone with the link can read these notes, and anyone with the link can tick '
            .. "their to-dos. " .. link("/admin/shares", "Manage share links") .. ".</p>"
        if err6 then
            body = body .. err6
        elseif #items == 0 then
            body = body .. '<p class="fh-muted">No note is shared.</p>'
        end
        local more = #m.shared > H.LIST_SHOWN and ('<p class="fh-muted">Showing the first ' .. H.LIST_SHOWN
            .. " of " .. #m.shared .. ". " .. link(FH.core.mrql_url("type = note AND shared = true ORDER BY created ASC"), "Show all") .. "</p>") or ""
        out[#out + 1] = section("shared", "Shared publicly", body .. list(items) .. more)
    end

    -- Recently added -----------------------------------------------------------
    do
        local err7 = section_error(data, { "recent_notes", "recent_resources" })
        local function recent_list(title, rows, mrql)
            local items = {}
            for i, row in ipairs(rows) do
                if i > H.LIST_SHOWN then break end
                items[#items + 1] = row_li(row, chip_of(m, row))
            end
            if #items == 0 then return "" end
            local more = #rows > H.LIST_SHOWN and ('<p class="fh-muted">Showing the first ' .. H.LIST_SHOWN .. " of "
                .. #rows .. ". " .. link(FH.core.mrql_url(mrql), "Show all") .. "</p>") or ""
            return subheading(title) .. list(items) .. more
        end
        local body = (err7 or "")
            .. recent_list("Notes", m.recent_notes, "type = note AND created >= -" .. H.RECENT_DAYS .. "d ORDER BY created DESC")
            .. recent_list("Files", m.recent_resources, "type = resource AND created >= -" .. H.RECENT_DAYS .. "d ORDER BY created DESC")
        if #m.recent_notes == 0 and #m.recent_resources == 0 and not err7 then
            local quick = quick_add_links(tax, { "memory", "id_document" })
            body = '<p class="fh-muted">Nothing was added in the last ' .. H.RECENT_DAYS .. " days.</p>"
                .. (#quick > 0 and ('<ul class="fh-actions" role="list">' .. table.concat(quick) .. "</ul>") or "")
        end
        out[#out + 1] = section("recent", "Recently added", body)
    end

    -- Browse -------------------------------------------------------------------
    do
        local tiles = {}
        for _, spec in ipairs(FH.carriers) do
            local id = FH.core.carrier_id(tax, spec.key)
            if id then
                local counts = m.counts[spec.kind]
                local n = counts and counts.ok and (counts.by_id[id] or 0) or nil
                tiles[#tiles + 1] = '<li><a class="fh-tile fh-family-' .. spec.family .. (n == 0 and " fh-tile--zero" or "") .. '" href="'
                    .. attr(FH.core.list_url(spec, id)) .. '" data-carrier="' .. spec.key .. '">'
                    .. '<span aria-hidden="true">' .. esc(spec.emoji) .. "</span> " .. esc(spec.plural)
                    .. ' <strong>' .. (n ~= nil and int(n) or "?") .. '</strong><span class="fh-sr-only"> items</span></a></li>'
            end
        end
        local err8 = section_error(data, { "count_groups", "count_notes", "count_resources" })
        out[#out + 1] = section("browse", "Browse",
            (err8 or "") .. '<ul class="fh-grid" role="list">' .. table.concat(tiles) .. "</ul>")
    end
    return out
end

local SKIP_LINKS = {
    { "pinned", "Pinned" }, { "quick-add", "Quick add" }, { "coming-up", "Coming up" },
    { "needs-attention", "Needs attention" }, { "inbox", "Inbox" }, { "people", "People" },
    { "household", "Household" }, { "shared", "Shared publicly" }, { "recent", "Recently added" },
    { "browse", "Browse" },
}

local function positive_int(v)
    if type(v) == "table" then v = v[1] end
    if v == nil then return nil end
    local n = tostring(v):match("^(%d+)$")
    n = n and tonumber(n)
    if n and n > 0 then return n end
    return nil
end

local function first_value(v)
    if type(v) == "table" then return v[1] end
    return v
end

function H.css_text()
    H.css_cache = H.css_cache or FH.css.build()
    return H.css_cache
end

-- The notice shown instead of the hub before setup or on a host that is too old.
function H.gate_html(status, is_admin)
    if not status.host_ok then
        if is_admin then
            return notice("<strong>This mahresources is too old for Family hub.</strong> Update it first. "
                .. "Missing: " .. esc(table.concat(status.host_missing or {}, ", ")) .. ".", true, "alert")
        end
        return notice("Family hub needs a newer mahresources than this one. Ask an administrator to update it.", true)
    end
    if not status.configured then
        if is_admin then
            return notice("<strong>Family hub is not set up yet.</strong> Setup creates the categories, note types, "
                .. "tags and saved queries, and takes a few seconds.")
                .. '<p><button type="button" class="fh-btn" id="fh-setup" data-url="/v1/plugins/' .. FH.NAME .. '/api/setup">'
                .. "Set up Family hub</button></p>"
                .. '<p id="fh-setup-status" role="status" aria-live="polite" class="fh-muted"></p>' .. H.setup_script()
        end
        return notice("<strong>Family hub has not been set up yet.</strong> Ask an administrator to set it up.")
    end
    return nil
end

-- The few lines of script behind the setup button. The hub works without
-- JavaScript; only this button needs it.
function H.setup_script()
    return "<script>(function(){var b=document.getElementById('fh-setup');if(!b)return;"
        .. "var s=document.getElementById('fh-setup-status');"
        .. "b.addEventListener('click',function(){b.disabled=true;s.textContent='Setting up, this takes a few seconds...';"
        .. "var m=document.querySelector('meta[name=\"csrf-token\"]');"
        .. "fetch(b.getAttribute('data-url'),{method:'POST',headers:{'Content-Type':'application/json','X-CSRF-Token':m?m.content:''},body:'{}'})"
        .. ".then(function(r){return r.json().then(function(j){return{ok:r.ok&&j.ok!==false,j:j};});})"
        .. ".then(function(x){if(x.ok){s.textContent='Done. Reloading...';location.reload();}"
        .. "else{b.disabled=false;s.textContent='Setup failed: '+(x.j.error||x.j.code||'unknown error');}})"
        .. ".catch(function(e){b.disabled=false;s.textContent='Setup failed: '+e;});});})();</script>"
end

-- The problems an administrator sees when the cached taxonomy no longer matches.
function H.problems_html(status, is_admin)
    if status.taxonomy_ok ~= false then return "" end
    local items = {}
    for _, p in ipairs(status.problems or {}) do items[#items + 1] = "<li>" .. esc(p) .. "</li>" end
    local head = "<strong>The taxonomy is out of date.</strong> "
    if is_admin then
        return notice(head .. "Re-run setup to repair it:<ul>" .. table.concat(items) .. "</ul>"
            .. '<button type="button" class="fh-btn" id="fh-setup" data-url="/v1/plugins/' .. FH.NAME .. '/api/setup">'
            .. "Re-run setup</button>"
            .. '<span id="fh-setup-status" role="status" aria-live="polite" class="fh-muted"></span>', true)
            .. H.setup_script()
    end
    return notice(head .. "Some sections may be incomplete. Ask an administrator to re-run setup.", true)
end

-- Shown to an administrator when the plugin was updated after setup last ran.
-- Skipped while the taxonomy-problems notice is up: that one has the button.
function H.outdated_html(status, is_admin)
    if not status.outdated or status.taxonomy_ok == false then return "" end
    if is_admin then
        return notice("<strong>Family hub was updated; run setup again</strong> to bring the templates, "
            .. "styles and saved queries up to date. Your own edits are kept.")
            .. '<p><button type="button" class="fh-btn" id="fh-setup" data-url="/v1/plugins/' .. FH.NAME .. '/api/setup">'
            .. "Run setup</button> "
            .. '<span id="fh-setup-status" role="status" aria-live="polite" class="fh-muted"></span></p>' .. H.setup_script()
    end
    return notice("Family hub was updated. Ask an administrator to run setup again.")
end

-- The script behind the reset button: confirm, POST, reload.
function H.reset_script()
    return "<script>(function(){var b=document.getElementById('fh-reset');if(!b)return;"
        .. "var s=document.getElementById('fh-reset-status');var c=document.getElementById('fh-reset-schemas');"
        .. "b.addEventListener('click',function(){var all=c&&c.checked;"
        .. "if(!confirm('Reset the bundled templates, styles and layouts? Your edits to them are discarded.'"
        .. "+(all?' Field schemas and saved queries are rewritten too.':'')))return;"
        .. "b.disabled=true;s.textContent='Resetting, this takes a few seconds...';"
        .. "var m=document.querySelector('meta[name=\"csrf-token\"]');"
        .. "fetch(b.getAttribute('data-url'),{method:'POST',headers:{'Content-Type':'application/json','X-CSRF-Token':m?m.content:''},"
        .. "body:JSON.stringify({include_schemas:!!all})})"
        .. ".then(function(r){return r.json().then(function(j){return{ok:r.ok&&j.ok!==false,j:j};});})"
        .. ".then(function(x){if(x.ok){s.textContent='Done. Reloading...';location.reload();}"
        .. "else{b.disabled=false;s.textContent='Reset failed: '+(x.j.error||x.j.code||'unknown error');}})"
        .. ".catch(function(e){b.disabled=false;s.textContent='Reset failed: '+e;});});})();</script>"
end

-- Administrators only: a collapsed footer with the Reset templates control.
function H.admin_footer(is_admin)
    if not is_admin then return "" end
    return '<details class="fh-admin" id="fh-admin"><summary>Administration</summary>'
        .. '<p class="fh-muted">Reset rewrites the bundled templates, styles and section layouts over any edits you made to them.</p>'
        .. '<p><label><input type="checkbox" id="fh-reset-schemas"> also reset field schemas (and saved queries)</label></p>'
        .. '<p><button type="button" class="fh-btn" id="fh-reset" data-url="/v1/plugins/' .. FH.NAME .. '/api/reset">'
        .. "Reset templates</button> "
        .. '<span id="fh-reset-status" role="status" aria-live="polite" class="fh-muted"></span></p></details>'
        .. H.reset_script()
end

-- The whole page body for the index (mode "hub") and upcoming pages.
function H.page(ctx, mode)
    local is_admin = FH.core.is_admin(ctx)
    local style = "<style>" .. H.css_text() .. "</style>"
    local ok, status = pcall(FH.setup.status, ctx)
    if not ok then
        return style .. '<div class="fh-hub">' .. notice("Family hub could not check its setup: " .. esc(status), true, "alert") .. "</div>"
    end
    local gate = H.gate_html(status, is_admin)
    if gate then return style .. '<div class="fh-hub">' .. gate .. "</div>" end

    local tax = status.taxonomy or FH.core.taxonomy()
    local today = mah.util.today()
    local query = ctx.query or {}
    local person = positive_int(query.person)
    local month = first_value(query.month)
    if month ~= nil and not D.parse_ym(month) then month = nil end
    month = month or D.ym(today)

    local path = mode == "hub" and H.PATH or H.UPCOMING_PATH
    local opts = { path = path, mode = mode, ahead = mode == "upcoming" and H.UPCOMING_AHEAD or nil }
    local grid_first = D.parse_ym(month)
    local qopts = {
        ahead = opts.ahead, grid_from = grid_first, grid_to = D.month_end_exclusive(grid_first),
        only = mode == "upcoming" and H.UPCOMING_KEYS or nil,
    }

    local data = H.fetch(H.queries(tax, today, qopts))
    local m = H.model(tax, today, data, { person = person, month = month, ahead = opts.ahead })

    local parts = { style, '<div class="fh-hub">', H.problems_html(status, is_admin), H.outdated_html(status, is_admin) }
    if mode == "hub" then
        local jump = {}
        for _, s in ipairs(SKIP_LINKS) do jump[#jump + 1] = "<li>" .. link("#" .. s[1], s[2]) .. "</li>" end
        parts[#parts + 1] = '<nav aria-label="Jump to a section"><ul class="fh-actions fh-jump" role="list">' .. table.concat(jump) .. "</ul></nav>"
    else
        parts[#parts + 1] = '<p>' .. link(H.PATH, "Back to the Family hub") .. "</p>"
    end
    parts[#parts + 1] = H.person_chips(m, path)
    if person then
        local owner = m.owners[person]
        parts[#parts + 1] = '<p class="fh-muted">Showing items for ' .. esc(owner and owner.name or "this person")
            .. ". " .. link(H.hub_url(path, nil, month ~= D.ym(today) and month or nil), "Show everyone") .. ".</p>"
    end
    parts[#parts + 1] = mode == "hub" and '<div class="fh-hub__grid">' or ""
    for _, html in ipairs(H.sections(tax, m, data, opts)) do parts[#parts + 1] = html end
    parts[#parts + 1] = mode == "hub" and "</div>" .. H.admin_footer(is_admin) .. "</div>" or "</div>"
    return table.concat(parts)
end

-- ---------------------------------------------------------------------------
-- 5. Register
-- ---------------------------------------------------------------------------

-- Runs a page body and turns an error into a notice instead of a 500.
local function guarded(ctx, mode)
    local ok, html = pcall(H.page, ctx, mode)
    if ok then return html end
    mah.log("error", "family-hub page failed", { error = tostring(html) })
    return "<style>" .. H.css_text() .. '</style><div class="fh-hub">'
        .. notice("Family hub could not render: " .. esc(html), true, "alert") .. "</div>"
end

-- The compact navigation block for the global sidebar. It reads kv only.
function H.sidebar_html()
    local tax = FH.core.taxonomy()
    local links = { { H.PATH, "Family hub" } }
    if tax then
        links[#links + 1] = { H.UPCOMING_PATH, "Upcoming" }
        for _, key in ipairs({ "person", "contract", "recipe", "id_document" }) do
            local spec, id = FH.carrier[key], FH.core.carrier_id(tax, key)
            if spec and id then
                local label = key == "id_document" and "Documents" or spec.plural
                links[#links + 1] = { FH.core.list_url(spec, id), label }
            end
        end
    end
    local out = {}
    for _, l in ipairs(links) do
        out[#out + 1] = '<a class="sidebar-action-btn block" href="' .. attr(l[1]) .. '">' .. esc(l[2]) .. "</a>"
    end
    return '<nav class="sidebar-section" aria-label="Family hub"><h2 class="sidebar-section-title">Family</h2>'
        .. table.concat(out) .. "</nav>"
end

function FH.hub.register()
    mah.page("index", function(ctx) return guarded(ctx, "hub") end, {
        title = "Family hub", description = "What is coming up, what needs attention, and who and what you have.",
        menu = true, order = 0, hide_sidebar = true,
    })
    mah.page("upcoming", function(ctx) return guarded(ctx, "upcoming") end, {
        title = "Upcoming", description = "Everything dated in the next 12 months.",
        menu = false, parent = "index", hide_sidebar = true,
    })
    mah.inject("sidebar_top", function() return H.sidebar_html() end, { max_wait = 0.25 })
end
end

-- ===== src/90-init.lua =====
do
-- init() is the only entry point the host calls at load. Everything it registers
-- is defined by the modules above; this file only wires them together.

-- Writes a JSON error body with a status code.
local function api_error(ctx, status, message, extra)
    ctx.status(status)
    local body = { ok = false, error = message }
    for k, v in pairs(extra or {}) do body[k] = v end
    ctx.json(body)
end

local function admin_only(ctx)
    if FH.core.is_admin(ctx) then return true end
    api_error(ctx, 403, "setting up Family hub requires an administrator")
    return false
end

-- Runs a setup-style function and answers with its result. A host that is too old
-- answers 409 with code "host_too_old"; an unexpected error answers 500 with its
-- message (the caller is an administrator).
local function respond(ctx, run)
    local ok, result = pcall(run)
    if not ok then
        mah.log("error", "family-hub setup failed", { error = tostring(result) })
        api_error(ctx, 500, "setup failed: " .. tostring(result))
        return
    end
    if result.code == "host_too_old" then
        ctx.status(409)
    end
    ctx.json(result)
end

local function request_flag(ctx, name)
    if ctx.body == nil or ctx.body == "" then return false end
    local ok, decoded = pcall(mah.json.decode, ctx.body)
    return ok and type(decoded) == "table" and decoded[name] == true
end

function init()
    -- GET api/status: what the hub needs to decide between the setup call to
    -- action, the working hub and the "update the host" notice. Any signed-in user.
    mah.api("GET", "api/status", function(ctx)
        local ok, result = pcall(FH.setup.status, ctx)
        if not ok then
            api_error(ctx, 500, "status failed: " .. tostring(result))
            return
        end
        ctx.json(result)
    end)

    -- POST api/setup: idempotent provisioning. Administrators only.
    mah.api("POST", "api/setup", function(ctx)
        if not admin_only(ctx) then return end
        respond(ctx, function() return FH.setup.run({ mode = "setup" }) end)
    end, { timeout = 120 })

    -- POST api/reset: rewrite the bundled templates over operator edits. The body
    -- {"include_schemas": true} also rewrites meta schemas and saved queries.
    mah.api("POST", "api/reset", function(ctx)
        if not admin_only(ctx) then return end
        local include = request_flag(ctx, "include_schemas")
        respond(ctx, function() return FH.setup.reset(include) end)
    end, { timeout = 120 })

    -- GET api/rules?today=YYYY-MM-DD: the MRQL every rule generates for that day.
    -- A diagnostic for administrators; the tests run each query on a real database.
    mah.api("GET", "api/rules", function(ctx)
        if not admin_only(ctx) then return end
        local today = ctx.query and ctx.query.today
        if type(today) == "table" then today = today[1] end
        if today == nil or today == "" then today = mah.util.today() end
        if not FH.dates.parse(today) then
            api_error(ctx, 400, "today must be YYYY-MM-DD")
            return
        end
        local report = FH.setup.rules_report(today)
        if not report then
            api_error(ctx, 409, "setup has not run")
            return
        end
        ctx.json(report)
    end)

    FH.templates.register()
    FH.hub.register()
end
end
