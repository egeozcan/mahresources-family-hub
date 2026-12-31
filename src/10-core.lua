-- Core helpers: small utilities, an order-preserving JSON encoder, civil-date
-- math, and the lookups every other part of the plugin shares. Nothing here
-- touches `mah` at load time.

FH.util = FH.util or {}
FH.json = FH.json or {}
FH.dates = FH.dates or {}
FH.core = FH.core or {}

-- ---------------------------------------------------------------------------
-- Where a request begins
-- ---------------------------------------------------------------------------

-- The host stops the code of the plugin wherever it is when a request is cut off: the phone is off, or it took too long. No
-- line runs after that, so what a module keeps only while it works on a request is not cleared at the end of it but here, at
-- the beginning of the next one. FORGETS has a function for each. Every function that is given to the host calls this
-- first (tests/lua/begin_test.lua); the host runs one request at a time.
FH.FORGETS = {}
function FH.begin()
    for _, forget in ipairs(FH.FORGETS) do forget() end
end

-- ---------------------------------------------------------------------------
-- Utilities
-- ---------------------------------------------------------------------------

-- The number of characters in a UTF-8 text.
function FH.util.ulen(text)
    local _, n = tostring(text):gsub("[^\128-\191]", "")
    return n
end

-- (Byte by byte from both ends: "%s+$" begins anew at each space, and takes minutes for a text with a run of ten thousand.)
function FH.util.trim(s)
    if s == nil then return "" end
    s = tostring(s)
    local first, last = 1, #s
    local function blank(at)
        local b = s:byte(at)
        return b == 32 or b ~= nil and b >= 9 and b <= 13
    end
    while first <= last and blank(first) do first = first + 1 end
    while last >= first and blank(last) do last = last - 1 end
    return s:sub(first, last)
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

-- a, b = FH.util.swap(a, b). The host's Lua spoils the plain a, b = b, a: both are the old b then.
function FH.util.swap(a, b) return b, a end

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

D.REPEAT_DAYS = { daily = 1, other_day = 2, third_day = 3, four_day = 4, five_day = 5, six_day = 6, weekly = 7, ten_day = 10, biweekly = 14, three_weekly = 21, four_weekly = 28, five_weekly = 35, six_weekly = 42, eight_weekly = 56 }
D.REPEAT_MONTHS = { monthly = 1, two_monthly = 2, quarterly = 3, half_yearly = 6, two_yearly = 24 }

-- The nth of a weekday (0 = Sunday) in a month; the last one for nth 0, and where the
-- month has no fifth.
function D.month_weekday(y, m, weekday, nth)
    local days = D.days_in_month(y, m)
    local day = 1 + (weekday - D.weekday(D.fmt(y, m, 1))) % 7
    if nth > 0 then day = day + (nth - 1) * 7 end
    while nth == 0 and day + 7 <= days do day = day + 7 end
    if day > days then day = day - 7 end
    return D.fmt(y, m, day)
end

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
    if freq == "weekdays" then
        local day = D.weekday(from_iso)
        return D.iso(from + (day == 6 and 2 or day == 0 and 1 or 0))
    end
    -- "The first Monday of the month": which one it is, is read from the first date.
    if freq == "month_weekday" or freq == "month_last" then
        local _, _, day = D.parse(start_iso)
        local y, m = D.parse(from_iso)
        local nth = freq == "month_last" and 0 or math.ceil(day / 7)
        local candidate = D.month_weekday(y, m, D.weekday(start_iso), nth)
        if D.days(candidate) >= from then return candidate end
        return D.month_weekday(m == 12 and y + 1 or y, m % 12 + 1, D.weekday(start_iso), nth)
    end
    local months = D.REPEAT_MONTHS[freq]
    if months then
        local y, m, day = D.parse(start_iso)
        local fy, fm = D.parse(from_iso)
        local first = y * 12 + m - 1
        local gone = math.floor((fy * 12 + fm - 1 - first) / months)
        for i = gone, gone + 1 do
            local index = first + i * months
            local cy, cm = math.floor(index / 12), index % 12 + 1
            local candidate = D.fmt(cy, cm, math.min(day, D.days_in_month(cy, cm)))
            if D.days(candidate) >= from then return candidate end
        end
    end
    if freq == "yearly" then return (D.next_occurrence(start_iso, from_iso, false)) end
    return nil
end

-- The same, leaving out the rounds that do not take place and those after `last`.
-- `skips` is their dates in one string, "2026-12-23, 2026-12-30", or nil.
function D.next_round(start_iso, freq, from_iso, skips, last)
    local at = D.next_repeat(start_iso, freq, from_iso)
    while at and type(skips) == "string" and skips:find(at, 1, true) do
        at = D.next_repeat(start_iso, freq, D.add(at, 1))
    end
    if at and freq and D.parse(last) and D.diff(last, at) > 0 then return nil end
    return at
end

-- Every occurrence of a date in [from, to_exclusive), oldest first.
function D.occurrences(start_iso, freq, from_iso, to_exclusive, skips, last)
    local out = {}
    local to = D.days(to_exclusive)
    local at = D.next_round(start_iso, freq, from_iso, skips, last)
    while at and to and D.days(at) < to and #out < 400 do
        out[#out + 1] = at
        at = D.next_round(start_iso, freq, D.add(at, 1), skips, last)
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

local SHORT_DAY = { [0] = "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }
local LONG_DAY = { [0] = "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }
local MONTH_NAMES = { "January", "February", "March", "April", "May", "June", "July", "August",
    "September", "October", "November", "December" }
D.MONTH_NAMES = MONTH_NAMES

-- "3rd", of a day of the month.
function D.ordinal(day)
    local n = tonumber(day) or 0
    local ends = (n < 11 or n > 13) and ({ "st", "nd", "rd" })[n % 10] or "th"
    return n .. ends
end

-- "Fri 25 Dec", with the year once the date is far enough away to need it.
function D.short(iso, today_iso)
    local y, m, d = D.parse(iso)
    if not y then return tostring(iso or "") end
    local text = SHORT_DAY[D.weekday(iso)] .. " " .. d .. " " .. MONTH_NAMES[m]:sub(1, 3)
    if today_iso and math.abs(D.diff(today_iso, iso) or 0) > 180 then text = text .. " " .. y end
    return text
end

-- "25 December".
function D.day_month(iso)
    local _, m, d = D.parse(iso)
    return d .. " " .. MONTH_NAMES[m]
end

-- "Friday 25 December".
function D.long(iso)
    local y, m, d = D.parse(iso)
    if not y then return tostring(iso or "") end
    return LONG_DAY[D.weekday(iso)] .. " " .. d .. " " .. MONTH_NAMES[m]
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
    -- A year far outside any household's dates would run the queries over a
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
