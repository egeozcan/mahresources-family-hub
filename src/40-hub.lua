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
