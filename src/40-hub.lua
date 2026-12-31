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
local U = FH.ui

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
    todo_due = "todos",
}

-- The query keys the upcoming page needs: just the dated ones.
H.UPCOMING_KEYS = {
    persons = true, events = true, trips = true, contracts = true, vehicles = true,
    projects = true, residences = true, id_documents = true, receipts = true,
    itineraries = true, visit_logs = true, todos = true,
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

-- Trips that start in the window, and trips that are under way when it opens.
function H.trips_query(tax, today, opts)
    local head = FH.rules.entity_clause("trip", tax)
    if not head then return nil end
    local from, to = H.window(FH.rules.get("trip_start"), today, opts)
    return head .. ' AND meta.starts_on != "" AND meta.starts_on < ' .. D.lit(to)
        .. " AND (meta.starts_on >= " .. D.lit(from) .. " OR meta.ends_on >= " .. D.lit(from) .. ")"
        .. " ORDER BY meta.starts_on ASC"
end

-- Events that touch the window, and every event that repeats: its stored date says
-- nothing about its next round, so Lua works that out.
function H.events_query(tax, today, opts)
    local head = FH.rules.entity_clause("event", tax)
    if not head then return nil end
    local from, to = H.window(FH.rules.get("event_date"), today, opts)
    return head .. ' AND (meta.repeats != "" OR meta.yearly = true OR (meta.date >= ' .. D.lit(from) .. " AND meta.date < " .. D.lit(to)
        .. ") OR (meta.ends_on >= " .. D.lit(from) .. " AND meta.date < " .. D.lit(to) .. ")) ORDER BY name ASC"
end

function H.unowned(tax)
    local photo = FH.core.carrier_id(tax, "photo")
    return "type = resource AND owner IS NULL" .. (photo and (" AND category != " .. int(photo)) or "")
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

    -- Groups (7). People are fetched whole, and so is every event that may matter:
    -- the year of a stored birthday says nothing about urgency, so Lua sorts them by
    -- next occurrence.
    add("persons", FH.rules.fetch_all_query(FH.rules.get("person_birthday"), tax), { complete = true })
    add("events", H.events_query(tax, today, opts), { complete = true })
    add("trips", H.trips_query(tax, today, opts))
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
        add("inbox_default", "type = resource AND category = " .. int(default_id) .. FH.memories.loose(tax) .. " ORDER BY created DESC")
    end
    -- What is in the album is filed, also when it is about nobody alone.
    add("inbox_unowned", H.unowned(tax) .. " AND notes IS EMPTY ORDER BY created DESC")

    -- Notes (8). Open to-dos come in two sets: one with a date, one without.
    add("todos", windowed("todo_due", true))
    local todo_head = FH.rules.entity_clause("todo", tax)
    add("todos_undated", todo_head and (todo_head .. " AND " .. FH.rules.TODO_OPEN
        .. ' AND (meta.due IS NULL OR meta.due = "") ORDER BY created ASC'))
    if opts.only and opts.only.residences then
        add("bin_chores", todo_head and (todo_head .. " AND " .. FH.rules.TODO_OPEN .. ' AND meta.bins_of != "" ORDER BY created ASC'))
    end
    add("done_today", todo_head and (todo_head .. " AND meta.done_on = " .. D.lit(today) .. " ORDER BY updated ASC"))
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
-- and never an error of the page: its section renders an error state. A query marked
-- `complete` is read on past the first hundred rows.
H.PAGES_MAX = 10

local function run_whole(q)
    local all
    for page = 0, H.PAGES_MAX - 1 do
        local text = page == 0 and q.query or (q.query .. " LIMIT " .. H.LIMIT .. " OFFSET " .. int(page * H.LIMIT))
        local result, err = mah.db.mrql_query(text, { limit = H.LIMIT, scope = "global" })
        if result == nil then return nil, err end
        local items = result.items or {}
        if not all then all = result else
            for _, row in ipairs(items) do all.items[#all.items + 1] = row end
        end
        if #items < H.LIMIT then break end
    end
    return all
end

-- What comes every day stands on today, in place of the row that says yesterday (FH.rules.as_of). Every page that
-- shows to-dos asks the agenda or the model first, which begin with this.
function H.lapse(data, today)
    local todos, people = data.todos, nil
    local function named()
        if not people then
            people = {}
            for _, row in ipairs(data.persons and data.persons.items or {}) do people[#people + 1] = { id = row.id, name = row.name or "" } end
        end
        return people
    end
    for i, row in ipairs(todos and todos.items or {}) do todos.items[i] = FH.rules.as_of(row, today, named) end
    if todos then
        FH.rules.one_of_days(todos.items or {}, today, named)
        FH.rules.come_round(todos.items or {}, today)
    end
end

function H.fetch(list)
    local data = {}
    for _, q in ipairs(list) do
        local ok, result, err
        if q.complete then
            ok, result, err = pcall(run_whole, q)
        else
            ok, result, err = pcall(mah.db.mrql_query, q.query, { limit = H.LIMIT, scope = "global" })
        end
        local entry = { query = q.query, kind = q.kind, items = {}, rows = {} }
        if not ok then
            entry.err = tostring(result)
        elseif result == nil then
            entry.err = tostring(err or "the query failed")
        elseif q.kind == "rows" then
            entry.rows = result.rows or {}
        else
            entry.items = result.items or {}
            entry.truncated = #entry.items >= (q.complete and H.PAGES_MAX or 1) * H.LIMIT
            -- An op that has written something finds it like that (A.by_now). `fits` lets in what it has made or changed, and
            -- `raw` is for rows that are kept, since a part of what is written may be taken back.
            local of = not q.raw and q.query:match("^type = (%a+)")
            if of then entry.items = FH.actions.by_now(of, entry.items, q.fits) end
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
    if rule.id == "project_due" or rule.id == "todo_due" then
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

-- What the hub knows about whoever owns a row: id -> { name, kind }.
function H.owners(data)
    local owners = {}
    for _, key in ipairs({ "persons", "residences", "vehicles", "contracts" }) do
        for _, row in ipairs(data[key] and data[key].items or {}) do
            owners[row.id] = { name = row.name or "", kind = key, role = meta_of(row).role }
        end
    end
    return owners
end

-- One dated row of a rule as a display item.
-- One time of something that repeats, put elsewhere or given to somebody.
function H.stands_in(item, meta)
    item.stands_for, item.school_days, item.let_go = U.positive_int(meta.round_of) or nil, meta.school_days, item.carrier == "todo" and FH.rules.lets_go(meta, item.title) or nil
    item.goes_alone = meta.goes_alone == true or nil
    item.shares = type(meta.shares) == "string" and (meta.with or "") == "" and meta.shares or nil
    item.off = type(meta.called_off) == "string" and meta.called_off ~= "" and meta or nil
    if meta.round_of and type(meta.usual) == "string" and meta.usual ~= "" and not item.repeats then
        item.usual = meta.usual
        item.usual_day, item.round_of = iso_day(meta.round), U.positive_int(meta.round_of)
    end
end

function H.make_item(rule, row, date, days, owners)
    local owner = row.ownerId and owners[row.ownerId] or nil
    local spec = FH.carrier[rule.carrier]
    local item = {
        rule = rule.id, carrier = rule.carrier, chip = spec and spec.name or rule.carrier,
        label = rule.label, date = date, days = days,
        title = H.owned_title(row.name or "", owner), url = url_of(row),
        owner_id = row.ownerId, key = rule.carrier .. ":" .. int(row.id), id = row.id, text = row.description,
    }
    if rule.carrier == "todo" then
        item.repeats, item.due, item.title = meta_of(row).repeats, date, row.name or ""
        item.time, item.until_day = H.event_time(meta_of(row)), iso_day(meta_of(row).repeats_until)
        item.had_some = meta_of(row).done_on ~= nil
        if item.repeats and item.repeats ~= "" then item.round = select(2, FH.rules.todo_series(meta_of(row))) end
        local usually = meta_of(row).usually
        item.usually = type(usually) == "string" and usually ~= "" and usually or nil
        item.done_on, item.done_by = iso_day(meta_of(row).done_on), meta_of(row).done_by
        -- Its first round, which nobody has seen yet.
        item.missed = row.lapsed and row.lapsed.missed or nil
        if row.lapsed and row.lapsed.turn and row.lapsed.missed == row.lapsed.due and owners[row.lapsed.owner or 0] and row.lapsed.owner ~= row.ownerId then item.missed_by = first_word(owners[row.lapsed.owner].name) end
        item.starts = item.repeats and not item.done_on and not row.lapsed and iso_day(meta_of(row).due) == date and not meta_of(row).repeat_from
        H.stands_in(item, meta_of(row))
        H.with_of(item, meta_of(row), owners)
        if owner and owner.kind == "persons" then item.owner_label = first_word(owner.name) end
    end
    if owner and owner.kind ~= "persons" then item.owner_label = owner.name end
    return item
end

-- A birthday or event as an item for the occurrence on `date`.
local function recurring_item(rule, row, date, days, years, year_unknown, owners)
    local spec = FH.carrier[rule.carrier]
    local item = {
        rule = rule.id, carrier = rule.carrier, chip = spec and spec.name or rule.carrier,
        label = rule.label, date = date, days = days, url = url_of(row),
        key = rule.carrier .. ":" .. int(row.id), owner_id = row.ownerId, id = row.id,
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
        local meta = meta_of(row)
        item.title, item.text, item.time, item.repeats = row.name or "", row.description, H.event_time(meta), FH.rules.event_repeats(meta)
        item.time_to, item.shift = item.time and H.event_time({ time = meta.time_to }) or nil, meta.kind == "shift"
        item.location = type(meta.location) == "string" and meta.location ~= "" and meta.location or nil
        item.round = iso_day(meta.date)
        item.starts = item.repeats and item.round == date
        H.stands_in(item, meta)
        item.length, item.until_day = H.event_length(meta), iso_day(meta.repeats_until)
        item.begins = iso_day(meta.date)
        if item.length > 1 then item.last = D.add(date, item.length - 1) end
        for _, o in ipairs(FH.carrier.event.fields[1].options) do
            if o.value == meta.kind and o.value ~= "other" then item.chip = o.label end
        end
        local owner = row.ownerId and owners and owners[row.ownerId]
        if owner and owner.kind == "persons" then
            local first = first_word(owner.name)
            if not item.title:lower():find(first:lower(), 1, true) then item.owner_label = first end
        end
        H.with_of(item, meta, owners)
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
    local nxt = D.next_round(date, freq, D.add(from_iso, 1 - length), meta.skips, meta.repeats_until)
    if not nxt and not freq then nxt = date end
    local years = nil
    if nxt and freq == "yearly" then years = D.parse(nxt) - D.parse(date) end
    return nxt, years, false
end

-- The residences whose bins are somebody's job by now: the to-do stands where bin day
-- stood. { [residence id] = true }
local function with_of(item, meta, owners)
    if type(meta.with) ~= "string" or meta.with == "" then return end
    local people = {}
    for id, o in pairs(owners or {}) do if o.kind == "persons" then people[#people + 1] = { id = id, name = o.name } end end
    local with, turns = meta.with, nil
    if item.carrier == "event" then
        local now, all = FH.rules.goes_along(meta, item.date)
        if now then with, turns = now, all end
    end
    item.with, item.turns, item.company, item.by_week = with, turns, FH.rules.company(with, people), FH.rules.by_week(meta) or nil
end
H.with_of = with_of

-- Who is away on a trip, as ids: its owner and the names under "Who travels"; nil when it
-- names nobody, because then it is everybody's.
function H.travellers(meta, owner_id, people)
    local out = FH.rules.company(meta.with, people)
    for _, p in ipairs(people) do if p.id == owner_id and not FH.util.contains(out, p.id) then out[#out + 1] = p.id end end
    return #out > 0 and out or nil
end

-- "with Lena", but "all of us" and "in turns with Lena" as they are.
function H.with_text(with)
    if with == FH.rules.ALL_OF_US then return with end
    if with:sub(1, #FH.rules.TURNS) == FH.rules.TURNS then return (with:gsub(", ([^,]+)$", " and %1")) end
    return "with " .. with
end

-- Who takes Theo, where all who do are named: "with Mira and Jonas in turns".
function H.along_text(with)
    if with:sub(1, #FH.rules.TURNS) ~= FH.rules.TURNS then return H.with_text(with) end
    return (("with " .. with:sub(#FH.rules.TURNS + 1)):gsub(", ([^,]+)$", " and %1")) .. " in turns"
end

-- "with Jonas, in turns with Mira": who goes along to this round of an event, and who else does.
function H.goes_text(item)
    if not item.turns or item.along then return H.with_text(item.with) .. (item.by_week and H.in_turns(item) and ", a week each" or "") end
    return H.with_text(item.with) .. ", " .. H.with_text(FH.rules.TURNS .. item.turns:sub(#FH.rules.TURNS + #item.with + 3)) .. (item.by_week and ", a week each" or "")
end

-- Whose job it usually is, while somebody has it this once.
function H.usual_owner(name, people)
    for _, p in ipairs((name or "") ~= "" and people or {}) do if p.name == name then return p.id end end
    return nil
end

-- Whose turn the round of `iso` of a chore is or was, as an id.
local function whose_round(row, iso, people)
    local meta = row.meta
    return D.parse(meta.due) and FH.rules.turn(meta.with, H.usual_owner(meta.usually, people) or row.ownerId, people,
        iso < meta.due and -FH.rules.turns_between(meta, iso, iso, meta.due) or FH.rules.turns_between(meta, FH.rules.todo_series(meta), meta.due, iso)) or H.usual_owner(meta.usually, people) or row.ownerId
end

-- One round that somebody else has: whose it is as a rule, as a name in item.instead.
local function say_instead(items, data, owners)
    local series, people = {}, nil
    for key, carrier in pairs({ events = "event", todos = "todo" }) do
        for _, row in ipairs(data[key] and data[key].items or {}) do series[carrier .. int(row.id)] = row end
    end
    for _, item in ipairs(items) do
        local row = item.stands_for and series[item.carrier .. int(item.stands_for)]
        if row and type(row.meta) == "table" then
            if not people then
                people = {}
                for id, owner in pairs(owners) do if owner.kind == "persons" then people[#people + 1] = { id = id, name = owner.name } end end
            end
            local on = item.usual_day or item.date
            local whose = item.carrier == "todo" and whose_round(row, on, people) or row.ownerId
            if whose == item.owner_id then
                whose = nil
                -- Whoever takes the child, where somebody else does.
                local has = item.carrier == "event" and FH.rules.company(item.with, people) or {}
                local usual = #has > 0 and FH.rules.company(FH.rules.goes_along(row.meta, on) or row.meta.with, people) or {}
                if #usual == 1 and not FH.util.contains(has, usual[1]) then whose = usual[1] end
            end
            item.instead = whose and owners[whose] and owners[whose].kind == "persons" and first_word(owners[whose].name) or nil
        end
    end
end

-- The rounds in [from, to) that were called off: { row, rule, date }.
-- `people`: to say whose turn it was.
function H.called_off(data, from, to, people)
    local out = {}
    for rule, key in pairs({ event_date = "events", todo_due = "todos" }) do
        for _, row in ipairs(data[key] and data[key].items or {}) do
            local meta = meta_of(row)
            for iso in (type(meta.called_off) == "string" and meta.called_off or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do
                if D.parse(iso) and D.diff(from, iso) >= 0 and D.diff(iso, to) > 0 and tostring(meta.skips):find(iso, 1, true) and not (D.parse(meta.repeats_until) and meta.repeats_until < iso) then
                    out[#out + 1] = { row = row, rule = rule, date = iso, who = key == "todos" and people and whose_round(row, iso, people) or row.ownerId }
                end
            end
        end
    end
    table.sort(out, function(a, b) return a.date .. a.rule .. int(a.row.id) < b.date .. b.rule .. int(b.row.id) end)
    return out
end

local function bin_chores(todos)
    local out = {}
    for _, row in ipairs(todos) do
        local id = tonumber(meta_of(row).bins_of)
        if id and meta_of(row).status ~= "done" then out[id] = true end
    end
    return out
end

local function bin_items(residences, todos, today)
    local taken = bin_chores(todos)
    local items = {}
    local names = { [0] = D.weekday_name(today), [1] = D.weekday_name(D.add(today, 1)) }
    for _, row in ipairs(residences) do
        local days_set = not taken[row.id] and meta_of(row).trash_days
        if type(days_set) == "table" then
            for offset = 0, 1 do
                if FH.util.contains(days_set, names[offset]) then
                    items[#items + 1] = {
                        rule = "bin_day", carrier = "residence", chip = "Bin day", label = "Bin day",
                        date = D.add(today, offset), days = offset,
                        title = "Bin day " .. (offset == 0 and "today" or "tomorrow") .. ": " .. (row.name or ""),
                        url = url_of(row), id = row.id, key = "bin:" .. int(row.id) .. ":" .. offset,
                    }
                end
            end
        end
    end
    return items
end

-- "Piano every Monday and Thursday" is two entries of one name: each item gets the other
-- weekdays as `also_days`, { [weekday] = true }.
function H.pair_days(items, data, today)
    local groups, mine, parts, people = {}, {}, {}, {}
    for _, row in ipairs(data.persons and data.persons.items or {}) do people[#people + 1] = { id = row.id, name = row.name or "" } end
    for carrier, key in pairs({ event = "events", todo = "todos" }) do
        for _, row in ipairs(data[key] and data[key].items or {}) do
            local meta = meta_of(row)
            local begins = iso_day(carrier == "event" and meta.date or meta.due)
            if meta.series and begins and FH.rules.event_repeats(meta) and meta.status ~= "done" then
                parts[meta.series] = parts[meta.series] or {}
                table.insert(parts[meta.series], { id = row.id, from = begins, time = H.event_time(meta), like = tostring(row.ownerId) .. "|" .. tostring(meta.with or "") .. "|" .. tostring(meta.location or "") .. "|" .. tostring(meta.time_to or "") .. "|" .. tostring(row.name), key = carrier .. ":" .. int(row.id) })
                mine[carrier .. ":" .. int(row.id)] = { series = meta.series }
            end
            local at = meta.repeats == "weekly" and begins
            if at and meta.status ~= "done" and not (iso_day(meta.repeats_until) and meta.repeats_until < today) then
                if carrier == "todo" then at = select(2, FH.rules.todo_series(meta)) or at end
                local name = carrier .. ":" .. (row.name or "") .. ":" .. (carrier == "todo" and FH.rules.whose(meta, row.ownerId, people) or tostring(row.ownerId))
                groups[name] = groups[name] or {}
                local one = { id = row.id, day = D.weekday(at), series = meta.series, from = begins, till = iso_day(meta.repeats_until) }
                table.insert(groups[name], one)
                mine[carrier .. ":" .. int(row.id)] = { group = groups[name], one = one, series = meta.series, whose = carrier == "todo" and FH.rules.whose(meta, row.ownerId, people) or nil }
            end
        end
    end
    for _, item in ipairs(items) do
        local own = (item.repeats or "") ~= "" and mine[item.carrier .. ":" .. int(item.id)]
        if own then item.whose = own.whose end
        -- The part before "from now on" ends, and the course does not.
        for _, part in ipairs(own and own.series and item.until_day and parts[own.series] or {}) do
            if part.id == item.id then item.like = part.like end
            if part.id ~= item.id and part.from > item.until_day and not (item.goes_on and item.goes_on.from < part.from) then item.goes_on = part end
        end
        for _, other in ipairs(own and own.group or {}) do
            -- The parts of a series that changed on the way follow each other, and what has
            -- ended by the time this one comes is no day of it any more.
            local ended = other.till and D.parse(item.date) and D.add(item.date, (other.day - D.weekday(item.date)) % 7) > other.till
            -- Mondays that are Tuesdays from the 12th on are still Mondays before.
            local early = false
            for _, part in ipairs(other.series and D.parse(item.date) and other.from > D.add(item.date, 6) and own.group or {}) do
                if part.series == other.series and part.id ~= other.id and part.from < other.from and part.till and part.till >= item.date then early = true end
            end
            if other.day ~= own.one.day and not ended and not early and not (other.series and other.series == own.one.series) then
                item.also_days, item.also_of = item.also_days or {}, item.also_of or {}
                item.also_days[other.day] = true
                -- Of a day that changed on the way the first part stands for all of it.
                if not item.also_of[other.day] or other.from < item.also_of[other.day].from then item.also_of[other.day] = other end
                item.also_open = item.also_open or not other.till or false
                item.also_till = other.till and (not item.also_till or other.till > item.also_till) and other.till or item.also_till or nil
            end
        end
    end
end

-- "Mon and Thu", with a day of the item's own, and the ids of the entries of the other days.
function H.weekdays_of(item)
    local own, out, ids = D.weekday(item.round or item.date), {}, {}
    for i = 1, 7 do
        if i % 7 == own or item.also_days[i % 7] then out[#out + 1] = D.short(D.add("2024-01-07", i)):match("^%a+") end
        if item.also_of and item.also_of[i % 7] then ids[#ids + 1] = item.also_of[i % 7].id end
    end
    return FH.shopping.names(out), ids
end
local function weekdays_text(item) return "every " .. H.weekdays_of(item) end

-- Every dated thing in [from, to), one item per day it touches: each occurrence of
-- a repeating event or to-do, each day of a trip or of an event of several days,
-- bin days, birthdays and every other rule's date. Items carry `date`, `days`
-- (from today), and where they apply `time`, `late` (an overdue to-do, shown on
-- today), `projected` (a later round of a repeating to-do) and `part` ("day 2 of
-- 3"). Pure; Today, the Week page and the month grid read it. opts.as_dated leaves
-- a late to-do on its own day and drops the projected rounds, for the month grid.
function H.agenda(today, data, from, to, opts)
    local as_dated = opts and opts.as_dated
    local function rows(key) return data[key] and data[key].items or {} end
    H.lapse(data, today)
    local owners, out = H.owners(data), {}

    local function put(item, date)
        if D.diff(from, date) < 0 or D.diff(date, to) <= 0 then return end
        item.date, item.days = date, D.diff(today, date)
        out[#out + 1] = item
    end
    -- One item per day of a stretch, "day 2 of 3" from the second day on.
    local function stretch(make, first, length)
        for i = 0, length - 1 do
            local date = D.add(first, i)
            if D.diff(from, date) >= 0 and D.diff(date, to) > 0 then
                local item = make(date)
                if length > 1 then item.part, item.last = "day " .. (i + 1) .. " of " .. length, D.add(first, length - 1) end
                -- Night shifts start at nine every evening, a camp only on its first day.
                if i > 0 then
                    item.first = first
                    if not item.shift then item.time, item.time_to = nil, nil end
                end
                put(item, date)
            end
        end
    end

    for _, rule in ipairs(FH.RULES) do
        for _, row in ipairs(not rule.overview_only and rows(H.RULE_DATA[rule.id]) or {}) do
            local meta = meta_of(row)
            if rule.recurring == "birthday" then
                local date, years, unknown = occurrence(rule, row, from)
                while date and D.diff(date, to) > 0 do
                    put(recurring_item(rule, row, date, 0, years, unknown, owners), date)
                    date, years, unknown = occurrence(rule, row, D.add(date, 1))
                end
            elseif rule.recurring == "event" then
                local date, freq, length = iso_day(meta.date), FH.rules.event_repeats(meta), H.event_length(meta)
                for _, first in ipairs(date and D.occurrences(date, freq, D.add(from, 1 - length), to, meta.skips, meta.repeats_until) or {}) do
                    local years = freq == "yearly" and D.parse(first) - D.parse(date) or nil
                    stretch(function(day) return recurring_item(rule, row, day, 0, years, false, owners) end, first, length)
                end
            elseif rule.id == "todo_due" and H.row_passes(rule, row) then
                local due = iso_day(meta.due)
                local anchor, round = FH.rules.todo_series(meta)
                if due then
                    local item = H.make_item(rule, row, due, 0, owners)
                    if D.diff(today, due) < 0 and not as_dated then
                        item.late = -D.diff(today, due)
                        -- Its day has come round again since: that it was never ticked is no debt that grows.
                        local again = (meta.repeats or "") ~= "" and not FH.rules.EVERY_DAY[meta.repeats] and D.next_round(anchor, meta.repeats, D.add(due, 1), meta.skips)
                        item.unticked = again and again <= today or nil
                        put(item, today)
                    else
                        put(item, due)
                    end
                    -- In the month what comes every day would only hide the rest.
                    local again = meta.repeats and meta.repeats ~= "" and not (as_dated and H.DAILY[meta.repeats])
                    local base, turn, people = row.ownerId, 0, {}
                    for id, owner in pairs(owners) do
                        if owner.kind == "persons" then
                            people[#people + 1] = { id = id, name = owner.name }
                            if owner.name == meta.usually then base = id end
                        end
                    end
                    -- A skipped round was somebody's turn as well (FH.rules.turns_between).
                    for _, date in ipairs(again and D.occurrences(anchor, meta.repeats, D.add(D.diff(due, round) > 0 and round or due, 1), to, nil, meta.repeats_until) or {}) do
                        if D.diff(today, date) > 0 then turn = FH.rules.by_week(meta) and FH.rules.turns_between(meta, anchor, due > today and due or today, date) or turn + 1
                        -- (One before today that is no longer open was somebody's as well.)
                        elseif date > due and not (meta.from_done or FH.actions.EVERY_N[meta.repeats]) then turn = turn + 1 end
                        if D.diff(today, date) > 0 and D.next_round(date, meta.repeats, date, meta.skips) == date then
                            local later = H.make_item(rule, row, date, 0, owners)
                            later.projected, later.due, later.missed = true, nil, nil
                            -- Somebody covers the round that is due; this one is as usual.
                            if meta.usually and meta.usually ~= "" then
                                later.owner_id = nil
                                for id, owner in pairs(owners) do
                                    if owner.kind == "persons" and owner.name == meta.usually then later.owner_id = id end
                                end
                            end
                            later.usually = nil
                            local whose, with = FH.rules.turn(meta.with, base, people, turn)
                            if whose then
                                later.owner_id = whose
                                later.with = with
                            end
                            put(later, date)
                        end
                    end
                end
            elseif rule.id == "trip_start" then
                local first, last = iso_day(meta.starts_on), iso_day(meta.ends_on)
                if first then
                    local length = math.max(1, math.min(366, (D.diff(first, last) or 0) + 1))
                    local people = {}
                    for id, owner in pairs(owners) do if owner.kind == "persons" then people[#people + 1] = { id = id, name = owner.name } end end
                    local going = H.travellers(meta, row.ownerId, people)
                    stretch(function(day)
                        local item = H.make_item(rule, row, day, 0, owners)
                        item.travellers, item.note = going, type(meta.with) == "string" and meta.with ~= "" and meta.with or nil
                        if day ~= first then item.label = "Trip" end
                        return item
                    end, first, length)
                end
            elseif H.row_passes(rule, row) then
                local date = H.row_date(rule, row)
                if date then put(H.make_item(rule, row, date, 0, owners), date) end
            end
        end
    end

    -- One that was ticked ahead is due after the days shown.
    local taken = bin_chores(rows("bin_chores"))
    for id in pairs(bin_chores(rows("todos"))) do taken[id] = true end
    for _, row in ipairs(rows("residences")) do
        local set = not taken[row.id] and meta_of(row).trash_days
        for i = 0, type(set) == "table" and D.diff(from, to) - 1 or -1 do
            local date = D.add(from, i)
            -- Nobody knows any more whether they went out.
            if FH.util.contains(set, D.weekday_name(date)) and (as_dated or D.diff(today, date) >= 0) then
                put({ rule = "bin_day", carrier = "residence", chip = "Bin day", label = "Bin day",
                    title = "Bins out: " .. (row.name or ""), url = url_of(row), id = row.id,
                    key = "bin:" .. int(row.id) .. ":" .. date }, date)
            end
        end
    end

    H.pair_days(out, data, today)
    say_instead(out, data, owners)
    H.once_only(out)
    table.sort(out, H.by_time)
    return out
end

-- Somebody does it today for whoever is away, and the round before the trip was never ticked: one row, of the one who
-- does it, which says so. (Its tick is for both: src/51-missed.lua. What is paid or put out has its own day.)
function H.once_only(items)
    local does = {}
    for _, item in ipairs(items) do
        if item.rule == "todo_due" and item.stands_for and not item.projected then
            local key = item.date .. " " .. int(item.stands_for)
            does[key] = does[key] or item
        end
    end
    for i = #items, 1, -1 do
        local item = items[i]
        local one = item.rule == "todo_due" and item.late and not item.stands_for and does[item.date .. " " .. int(item.id)] or nil
        if one and not FH.capture.has_its_day(item.title) then
            one.since = item.due or item.date
            table.remove(items, i)
        end
    end
end

-- Within a day: late first, then all day, then by the clock.
function H.by_time(a, b)
    if a.date ~= b.date then return a.date < b.date end
    if (a.late or 0) ~= (b.late or 0) then return (a.late or 0) > (b.late or 0) end
    if (a.time or "") ~= (b.time or "") then return (a.time or "") < (b.time or "") end
    if a.title ~= b.title then return a.title < b.title end
    return a.key < b.key
end

local function minutes(time)
    return tonumber(time:sub(1, 2)) * 60 + tonumber(time:sub(4, 5))
end

-- "11:30" for an end of 10:30, when the start moves from 9:00 to 10:00.
function H.shifted(stop, from, to)
    -- One by one: the host's Lua fails on several at once here.
    from = H.event_time({ time = from })
    to = H.event_time({ time = to })
    stop = H.event_time({ time = stop })
    if not from or not to or not stop then return nil end
    local at = minutes(stop) - minutes(from) + minutes(to)
    at = at % 1440
    return string.format("%02d:%02d", math.floor(at / 60), at % 60)
end

-- "until 18:30", and "until 06:00 the next day" for a night.
function H.until_text(from, to)
    return "until " .. to .. (to <= from and " the next day" or "")
end

-- Whether two things of one day are in each other's way. Without an end one takes an
-- hour, and a shift seven: what comes eight hours after a late shift is no clash yet.
local function overlap(a, b)
    if FH.asks.way_to(a, b) or FH.asks.way_to(b, a) then return false end
    if a.date ~= b.date or a.id == b.id and (a.carrier or "event") == (b.carrier or "event") or not a.time or not b.time then return false end
    local function span(item)
        local from = minutes(item.time)
        local to = item.time_to and minutes(item.time_to) or from + (item.shift and 420 or 60)
        return from, to <= from and to + 1440 or to
    end
    local a1, a2 = span(a)
    local b1, b2 = span(b)
    return a1 < b2 and b1 < a2
end

-- When it is over, as "16:30"; nil when that is another day.
function H.over_at(item)
    if not item.time or (item.length or 1) > 1 then return nil end
    local to = item.time_to and minutes(item.time_to) or minutes(item.time) + (item.shift and 420 or 60)
    if to <= minutes(item.time) or to >= 1440 then return nil end
    return string.format("%02d:%02d", math.floor(to / 60), to % 60)
end

-- What a person has at the time of `item`, as the hub knows it: the rows of H.spread.
function H.busy(rows, person_id, item)
    for _, at in ipairs(rows or {}) do
        if at.id == person_id and at.item.rule == "event_date" and overlap(item, at.item) then return at.item end
    end
    return nil
end

local function about_when(item) return item.time .. " " .. item.title end

-- Whether a day of a trip lies between its first and its last.
function H.under_way(trip) return trip.first and trip.last and trip.first < trip.date and trip.date < trip.last end

-- Whether an item is a trip, or an event for which somebody is not there: "Jonas in Berlin", between its first
-- and its last day, or for one whole day. Who is ill is so from the first day on.
function H.journey(item, people)
    if item.rule == "trip_start" then return H.under_way(item) end
    local sort = item.rule == "event_date" and FH.away.absence(item.title, people, item.owner_id, item)
    return sort == "ill" or sort == "away" and (H.under_way(item) or not item.last and not item.time) or false
end

-- Who goes, as ids; nil when that is everybody.
function H.travels(item, people)
    if item.rule == "trip_start" then return item.travellers end
    return H.travellers({ with = item.company_text or item.with }, item.owner_id, people)
end

-- Says that somebody who goes is somewhere else at that time: once, on the later of the
-- two. An appointment and a to-do at a time count, two to-dos do not.
local function mark_clashes(rows, by_id, people)
    local function on_day(iso) return mah.util and iso == mah.util.today() and " today" or " that day" end
    local seen, marked = {}, {}
    for _, at in ipairs(rows) do
        local item = at.item
        if at.id and item.time and not item.done and (item.rule == "event_date" or item.rule == "todo_due") then
            for _, other in ipairs(seen[at.id] or {}) do
                if (item.rule == "event_date" or other.rule == "event_date") and overlap(item, other) then
                    local later, first = item, other
                    if item.time < other.time then later, first = other, item end
                    local key = later.carrier .. int(later.id) .. " " .. later.date
                    marked[key] = marked[key] or {}
                    local said = nil
                    for _, one in ipairs(marked[key]) do if one.with == first.carrier .. int(first.id) then said = one end end
                    if not said then
                        said = { with = first.carrier .. int(first.id), names = {}, about = about_when(first) }
                        table.insert(marked[key], said)
                    end
                    table.insert(said.names, by_id[at.id].short)
                end
            end
            seen[at.id] = seen[at.id] or {}
            table.insert(seen[at.id], item)
        end
    end
    -- Somebody who travels is not at the climbing hall. On the day of departure and on the
    -- last one that may well be, so these two are left out.
    local away = {}
    for _, at in ipairs(rows) do
        if H.journey(at.item, people) then away[#away + 1] = at.item end
    end
    for _, at in ipairs(rows) do
        -- The job of somebody who travels waits for somebody else as well.
        local job = at.item.rule == "todo_due" and at.id and not at.item.done
        -- A lesson without its hour is one, too; a birthday and the school holidays are nowhere.
        local lesson = at.item.rule == "event_date" and (at.item.time or FH.away.routine(at.item.repeats) and not at.item.last)
        for _, trip in ipairs((job or lesson) and away or {}) do
            local going = H.travels(trip, people)
            -- Helga does not come along, and her appointment takes place.
            local home = not at.id and not job or at.id and (by_id[at.id].home or not by_id[at.id].role)
            if trip.date == at.item.date and at.item.owner_id ~= trip.id and (at.item.carrier ~= trip.carrier or at.item.id ~= trip.id)
                and (not going and home or going and at.id and FH.util.contains(going, at.id) or job and FH.away.fetches_nobody(at.item.title, going, at.id, people)) then
                local key = at.item.carrier .. int(at.item.id) .. " " .. at.item.date
                marked[key] = marked[key] or {}
                -- "Helga sick" says enough where she is away as well.
                local said, who = false, going and #going == 1 and going[1] or nil
                for _, one in ipairs(marked[key]) do if one.trip == trip.id or who and one.who == who then said = true end end
                if not said then table.insert(marked[key], 1, { trip = trip.id, who = who, text = trip.title .. on_day(at.item.date) }) end
            end
        end
    end
    -- Whoever takes a child may be back by then or not yet gone: said, and no more.
    local perhaps = {}
    -- His own jobs and appointments on these two days as well.
    for _, at in ipairs(rows) do
        local item, who = at.item, at.id and by_id[at.id]
        local own = who and not item.done and (item.rule == "todo_due" or item.rule == "event_date" and item.time and at.id == item.owner_id)
        for _, one in ipairs(own and rows or {}) do
            local trip = one.item
            local begins = not trip.first
            if trip.date == item.date and trip.id ~= item.id and trip.last and (begins or trip.last == item.date) and FH.util.contains(H.travels(trip, people) or {}, at.id)
                and (trip.rule == "trip_start" or trip.rule == "event_date" and FH.away.absence(trip.title, people, trip.owner_id, trip) == "away") then
                perhaps[item.carrier .. int(item.id) .. " " .. item.date] = who.short .. (begins and " leaves" or " is back") .. on_day(item.date)
            end
        end
    end
    for _, at in ipairs(rows) do
        local item, who = at.item, at.id and by_id[at.id]
        for _, one in ipairs(who and item.rule == "event_date" and item.time and at.id ~= item.owner_id and rows or {}) do
            local trip = one.item
            local begins = not trip.first
            if trip.date == item.date and trip.last and (begins or trip.last == item.date)
                and (trip.rule == "trip_start" or trip.rule == "event_date" and FH.away.absence(trip.title, people, trip.owner_id, trip) == "away") then
                local going = H.travels(trip, people)
                if going and FH.util.contains(going, at.id) and not FH.util.contains(going, item.owner_id) then perhaps[item.carrier .. int(item.id) .. " " .. item.date] = who.short .. (begins and " leaves" or " is back") .. on_day(item.date) end
            end
        end
    end
    for _, at in ipairs(rows) do
        local item = at.item
        item.may_be_away = item.carrier and perhaps[item.carrier .. int(item.id) .. " " .. item.date] or nil
        local all = item.carrier and marked[item.carrier .. int(item.id) .. " " .. item.date]
        if all then
            item.clashes = {}
            for i, one in ipairs(all) do item.clashes[i] = one.text or table.concat(one.names, " and ") .. " also: " .. one.about end
        end
    end
end

-- " At that time Jonas has 13:30 Late shift.", " You are away that day: Lake Holiday.", or "",
-- for an event or a to-do (`kind`) that was just written: { id, kind, title, date, time, time_to, shift, owner_id or person_id, with }.
function H.clash_text(env, event)
    local date, time = event.date, H.event_time({ time = event.time })
    if not D.parse(date) then return "" end
    local people, going = {}, {}
    for _, p in ipairs(env.people) do people[#people + 1] = { id = p.id, name = p.name } end
    going[1] = event.owner_id or event.person_id
    for _, id in ipairs(FH.rules.company(event.with, people)) do going[#going + 1] = id end
    local opts = { ahead = 1, grid_from = date, grid_to = D.add(date, 1) }
    local events, trips, list = #going > 0 and H.events_query(env.tax, date, opts), H.trips_query(env.tax, date, opts), {}
    if events then list[1] = { key = "events", query = events, complete = true } end
    if trips then list[#list + 1] = { key = "trips", query = trips } end
    local data = H.fetch(list)
    data.persons = { items = people }
    local on, away = {}, ""
    -- `gone` is about to be removed for this one, and so is what it takes the place of: { id, day }.
    local function goes(at)
        for _, one in ipairs(env.instead or {}) do if one.id == at.id and (one.day or date) == date then return true end end
        -- (It ends before that, says the same letter, and the end is written after this.)
        if env.ended and U.int(env.ended.id) == U.int(at.id) and date > env.ended.on then return true end
        return at.id == event.gone
    end
    for _, at in ipairs(H.agenda(env.today, data, date, D.add(date, 1))) do
        if not goes(at) then on[#on + 1] = at end
        -- (What was just added is not its own clash.)
        if (event.kind == "todo" or at.id ~= event.id and at.title ~= event.title) and H.journey(at, env.people) then
            local names, travel, home = {}, H.travels(at, env.people), #going == 0
            for _, id in ipairs(going) do
                local p = H.person_in(env, id)
                if p and travel and FH.util.contains(travel, id) then names[#names + 1] = p.short end
                home = home or p and (p.home or not p.role) or false
            end
            if #names > 0 or not travel and home then
                away = away .. " " .. (FH.away.sort_of(at.title, env.people, at.owner_id, at.with) == "ill" and at.title .. (event.date == env.today and " today." or " that day.") or (#names == 0 and "You are" or table.concat(names, " and ") .. (#names == 1 and " is" or " are")) .. " away that day: " .. at.title .. ".")
            end
        end
    end
    if not time then return away end
    local rows = H.spread(on, env.people)
    local item = { id = event.id, title = event.title, carrier = event.kind == "todo" and "todo" or "event", date = date, time = time, time_to = H.event_time({ time = event.time_to }),
        shift = event.shift or type(event.title) == "string" and event.title:lower():find("shift", 1, true) ~= nil }
    local out = {}
    for _, id in ipairs(going) do
        local other, p = H.busy(rows, id, item), H.person_in(env, id)
        if other and p then out[#out + 1] = p.short .. " has " .. about_when(other) end
    end
    return (#out > 0 and (" At that time " .. table.concat(out, ", and ") .. ".") or "") .. away
end

-- The child whom a to-do of nobody is about, "Theo gym bag": he does not do it, and whoever looks after him
-- looks for it under his name. nil for a present for him, and for what names two.
function H.about_child(title, people)
    local child = nil
    for _, p in ipairs(FH.capture.all_mentioned(title or "", people)) do
        if child or p.role ~= "child" then return nil end
        child = p
    end
    return child and not FH.capture.present(FH.when.words_of(title)) and child or nil
end

-- The items of a day with whose they are: { { item, id } }, `id` nil for "Everyone",
-- which holds what belongs to nobody in particular, to the flat or to the car. An
-- event somebody comes along to is listed with both; the second time it says with whom. With `person`, what
-- is about another child is everyone's.
function H.spread(items, people, person)
    local by_id, out = {}, {}
    for _, p in ipairs(people) do by_id[p.id] = p end
    for _, item in ipairs(items) do
        local id = by_id[item.owner_id] and item.owner_id or by_id[item.person_id] and item.person_id or nil
        out[#out + 1] = { item = item, id = id }
        for _, other in ipairs(item.company or {}) do
            if by_id[other] and other ~= id then
                local copy = {}
                for k, v in pairs(item) do copy[k] = v end
                -- Her row names everybody else who goes; its form shows who is down for it.
                local others = { id and by_id[id].short }
                for _, third in ipairs(item.company) do
                    if third ~= other and third ~= id and by_id[third] then others[#others + 1] = by_id[third].short end
                end
                copy.with, copy.along, copy.company_text = #others > 0 and table.concat(others, ", ") or nil, true, item.with
                copy.key = item.key .. ":" .. int(other)
                out[#out + 1] = { item = copy, id = other }
            end
        end
    end
    mark_clashes(out, by_id, people)
    for _, at in ipairs(out) do
        local child = not at.id and at.item.rule == "todo_due" and #(at.item.company or {}) == 0 and at.item.with ~= FH.rules.ALL_OF_US and H.about_child(at.item.title, people)
        if child and (not person or person == child.id) then at.id = child.id end
    end
    return out
end

-- The same by person: { { id, name, emoji, items } }, with `me` first and then Everyone.
-- With `person`, only what is theirs and what is everyone's.
function H.by_person(items, people, person, me)
    local everyone = { name = "Everyone", items = {} }
    local groups, by_id = { everyone }, {}
    for _, p in ipairs(people) do
        local g = { id = p.id, name = p.short, emoji = p.emoji, items = {} }
        table.insert(groups, p.id == me and 1 or #groups + 1, g)
        by_id[p.id] = g
    end
    for _, at in ipairs(H.spread(items, people, person)) do
        local g = at.id and by_id[at.id] or everyone
        g.items[#g.items + 1] = at.item
    end
    local out = {}
    for _, g in ipairs(groups) do
        if #g.items > 0 and (not person or not g.id or g.id == person) then out[#out + 1] = g end
    end
    return out
end

local function by_days(a, b)
    if a.days ~= b.days then return a.days < b.days end
    if (a.time or "") ~= (b.time or "") then return (a.time or "") < (b.time or "") end
    if a.title ~= b.title then return a.title < b.title end
    return a.key < b.key
end

-- Whether something with this owner concerns the chosen person: it is theirs, or it
-- belongs to nobody in particular. Somebody has to see the car's inspection.
function H.concerns(owner_id, person, owners)
    if not person or owner_id == person then return true end
    local owner = owner_id and owners[owner_id]
    return not owner or owner.kind ~= "persons"
end

-- What is overdue about a child is a parent's to do.
local function looks_after(person, owner_id, owners)
    local who, owner = owners[person], owner_id and owners[owner_id]
    return who and owner and owner.role == "child" and (who.role == "parent" or who.role == "partner") or false
end

-- Keeps the items that concern one person, or all of them when no person is chosen.
function H.for_person(items, person, owners, children)
    if not person then return items end
    local out = {}
    for _, it in ipairs(items) do
        if FH.util.contains(it.company or {}, person) or H.concerns(it.owner_id or it.person_id, person, owners)
            or (children and looks_after(person, it.owner_id, owners)) then
            if not it.owner_id and not it.person_id then it.owner_label = "Everyone" end
            out[#out + 1] = it
        end
    end
    return out
end

-- Whether a date that has passed still asks for something; says so on the item.
function H.wants_attention(rule, row, item)
    if item.days >= 0 or not rule.attention then return false end
    if rule.attention.back_days and -item.days > rule.attention.back_days then return false end
    local booked = iso_day(meta_of(row).booked_for)
    if booked and D.diff(D.add(item.date, -item.days), booked) >= 0 then return false end
    item.reason = rule.attention.label
    return true
end

local function latest_first(a, b)
    if a.days ~= b.days then return a.days < b.days end
    return a.key < b.key
end

-- What is late and is no to-do, for the Week page: the car, the doctor's follow-up.
function H.late(today, data)
    local owners, out = H.owners(data), {}
    for _, rule in ipairs(FH.RULES) do
        if rule.attention and not rule.recurring and not rule.overview_only and rule.id ~= "todo_due" then
            for _, row in ipairs(data[H.RULE_DATA[rule.id]] and data[H.RULE_DATA[rule.id]].items or {}) do
                local date = H.row_passes(rule, row) and H.row_date(rule, row)
                local item = date and H.make_item(rule, row, date, D.diff(today, date), owners)
                if item and H.wants_attention(rule, row, item) then out[#out + 1] = item end
            end
        end
    end
    table.sort(out, latest_first)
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

    m.owners = H.owners(data)

    local grid_first = D.parse_ym(m.month) or D.month_start(today)
    local grid_end = D.month_end_exclusive(grid_first)
    m.grid_first, m.grid_end = grid_first, grid_end

    local coming, overdue = {}, {}
    local grid = H.agenda(today, data, grid_first, grid_end, { as_dated = true })
    m.days = H.agenda(today, data, today, D.add(today, 2))

    for _, rule in ipairs(FH.RULES) do
        -- A rule the list overviews own is not a hub section: the hub stays at 27 queries.
        local ahead = opts.ahead or rule.ahead_days
        for _, row in ipairs(not rule.overview_only and rows(H.RULE_DATA[rule.id]) or {}) do
            if rule.recurring then
                local nxt, years, yu = occurrence(rule, row, today)
                if nxt then
                    local days = D.diff(today, nxt)
                    if days >= 0 and days < ahead then coming[#coming + 1] = recurring_item(rule, row, nxt, days, years, yu, m.owners) end
                end
            elseif H.row_passes(rule, row) then
                local date = H.row_date(rule, row)
                if date then
                    local days = D.diff(today, date)
                    local item = H.make_item(rule, row, date, days, m.owners)
                    if days >= 0 and days < ahead then coming[#coming + 1] = item end
                    if H.wants_attention(rule, row, item) then overdue[#overdue + 1] = item end
                end
            end
        end
    end

    for _, item in ipairs(bin_items(rows("residences"), rows("todos"), today)) do coming[#coming + 1] = item end

    table.sort(coming, by_days)
    table.sort(overdue, latest_first)

    H.pair_days(coming, data, today)
    m.coming = H.for_person(coming, opts.person, m.owners)
    m.overdue = H.for_person(overdue, opts.person, m.owners, true)
    m.grid = H.for_person(grid, opts.person, m.owners)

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
            and H.concerns(row.ownerId, opts.person, m.owners) then
            m.stale_contracts[#m.stale_contracts + 1] = { rule = "contract_cancel_by", id = row.id, key = key,
                title = row.name or "", url = url_of(row), date = cancel, days = D.diff(today, cancel) }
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
    -- `open`: what nobody in particular has to do concerns the chosen person too.
    local function pick(key, open)
        local out = {}
        for _, row in ipairs(rows(key)) do
            if visible(row) or (open and H.concerns(row.ownerId, opts.person, m.owners)) then out[#out + 1] = row end
        end
        return out
    end
    m.to_file = {}
    for _, key in ipairs({ "to_file_resources", "to_file_notes" }) do
        for _, row in ipairs(pick(key, true)) do m.to_file[#m.to_file + 1] = row end
    end

    m.pinned = {}
    for _, key in ipairs({ "pinned_notes", "pinned_resources" }) do
        for _, row in ipairs(pick(key)) do m.pinned[#m.pinned + 1] = row end
    end
    m.recent_notes = pick("recent_notes")
    m.recent_resources = pick("recent_resources")

    -- Inbox: the Default category and unowned resources, each resource once.
    m.todos_undated = pick("todos_undated", true)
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

local link, notice, section, subheading, list = U.link, U.notice, U.section, U.sub, U.list

function H.due_badge(days)
    local state = "ok"
    if days < 0 then
        state = "overdue"
    elseif days <= H.SOON_DAYS then
        state = "soon"
    end
    return '<span class="fh-due fh-due--' .. state .. '">' .. esc(D.relative_text(days)) .. "</span>"
end

-- ---- What a row lets the reader do ------------------------------------------

local function domid(scope, item)
    -- The Week page shows an event of several days once per day.
    local day = scope == "week" and item.date and (item.date .. "-") or ""
    return scope .. "-" .. day .. (item.projected and (item.date .. "-") or "") .. item.key:gsub("[^%w]", "-")
end

-- "Next inspection" above the date a renewal sets.
local RENEW_FIELD = {
    id_expiry = "New expiry date", vehicle_inspection = "Next inspection", vehicle_service = "Next service",
    contract_cancel_by = "Next cancel-by date",
}

local function renew_form(item, id, env)
    return U.form(id .. "-renew", "renew", { rule = item.rule, id = item.id })
        .. U.field(id .. "-until", RENEW_FIELD[item.rule],
            U.input(id .. "-until", "date", "date", FH.actions.renewal_date(item.rule, item.date, env.today), "required"))
        .. '<button type="submit" class="fh-btn fh-btn--main">Save</button></form>'
end

-- The days offered in one tap are env.move_days ({ { label, iso } }) when the page
-- set them.
-- Of something that repeats, `only` is the round the row shows: the others stay,
-- unless "Save from now on" is pressed.
-- `iso` is the day it is on, for "Every month on the fourth Tuesday" (family-hub.js follows a
-- day that is changed in the form).
function H.repeat_options(chosen, iso)
    local out = { U.option("", "No", not chosen or chosen == "") }
    for _, o in ipairs(FH.REPEAT_OPTIONS) do
        local monthly = D.parse(iso) and o.value:find("^month_") and "Every month on the " .. H.repeats_label(o.value, iso):gsub(" of the month$", "")
        local option = U.option(o.value, monthly or o.label, o.value == chosen)
        -- Hardly anything comes on every fifth Monday: only offered where that is so already.
        if o.value == "month_weekday" and monthly and tonumber(iso:sub(9, 10)) > 28 and o.value ~= chosen then option = option:gsub(">", " hidden disabled>", 1) end
        out[#out + 1] = option
        if o.value == "weekdays" then out[#out + 1] = U.option(FH.actions.SCHOOL_DAYS, "Every school day", chosen == FH.actions.SCHOOL_DAYS) end
    end
    return table.concat(out)
end

-- "Tuesday, and Thursday as well": the other days of something weekly. In the form of anything else
-- they wait until "Every week" is chosen, and its own day follows the date (family-hub.js).
-- What comes every day keeps those of its days that stay ticked: its own has a box, too, and none is given (`week_days`).
local function also_on(item, id, round, daily)
    if item.bins then return "" end
    local weekly, days = item.repeats == "weekly", {}
    local own = D.weekday(item.round or round)
    if daily then
        for i = 1, 7 do
            days[i] = '<label class="fh-btn"><input type="checkbox" name="also[]" id="' .. id .. "-also-" .. (i % 7) .. '" value="' .. (i % 7) .. '" disabled> ' .. D.short(D.add("2024-01-07", i)):match("^%a+") .. "</label>"
        end
        return '<div class="fh-also" role="group" data-fh-weekly="all" aria-labelledby="' .. id .. '-also" hidden><p id="' .. id .. '-also">On which days?</p><input type="hidden" name="week_days" value="1" data-fh-keep disabled>'
            .. '<div class="fh-actions">' .. table.concat(days) .. "</div></div>"
    end
    for i = 1, 7 do
        days[i] = '<label class="fh-btn"' .. (i % 7 == own and " hidden" or "") .. '><input type="checkbox" name="also[]" id="' .. id .. "-also-" .. (i % 7) .. '" value="' .. (i % 7) .. '"' .. (item.also_days and item.also_days[i % 7] and " checked" or "")
            .. ((i % 7 == own or not weekly) and " disabled" or "") .. "> " .. D.short(D.add("2024-01-07", i)):match("^%a+") .. "</label>"
    end
    return '<div class="fh-also" role="group" data-fh-weekly="' .. own .. '" aria-labelledby="' .. id .. '-also"' .. (weekly and "" or " hidden") .. '><p id="' .. id .. '-also">Every ' .. D.short(item.round or round):match("^%a+") .. ", and as well on</p>"
        .. '<div class="fh-actions">' .. table.concat(days) .. "</div></div>"
end

-- One does it this time and the other the next: who begins, and who follows. "First" is on the
-- round she looks at. `op` is another one than "move" for bin day. Those who take turns already
-- stand there in their order.
function H.turns_html(item, env, id, op)
    local turns, event = item.turns or H.in_turns(item), item.carrier == "event"
    local order, known = turns and H.turn_order(item, env) or {}, {}
    for _, p in ipairs(order) do known[p.id] = true end
    if not turns then
        -- Whoever has it now begins, and Grandma only when she is asked.
        local now, away = event and (item.company or {})[1] or item.owner_id, {}
        for _, p in ipairs(event and H.go_along(item, env) or H.takers(env)) do
            if p.id ~= now and not p.home then away[#away + 1] = p else table.insert(order, p.id == now and 1 or #order + 1, p) end
        end
        for _, p in ipairs(away) do order[#order + 1] = p end
        -- A child takes turns with the other one before anybody else.
        local at = 2
        for _, p in ipairs(not event and order[1] and order[1].id == now and H.is_young(env, now) and env.people or {}) do
            if p.id ~= now and p.home and H.is_young(env, p.id) then
                for i = #order, 2, -1 do if order[i].id == p.id then table.remove(order, i) end end
                table.insert(order, at, p)
                at = at + 1
            end
        end
    end
    local all, first, second, third, fourth, rest = {}, {}, {}, {}, {}, {}
    for _, p in ipairs(event and H.go_along(item, env) or env.people) do if event or p.home or known[p.id] then all[#all + 1] = p end end
    if #all < 2 or #order < 2 then return "" end
    for i = 3, turns and #order or 0 do rest[#rest + 1] = order[i].short end
    third[1], fourth[1] = U.option("", "the first again", #rest == 0), U.option("", "the first again", #rest < 2)
    -- Five of them: the last ones stand together.
    if #rest > 2 then fourth[2] = U.option(table.concat(rest, ", ", 2), table.concat(rest, ", then ", 2), true) end
    for i, p in ipairs(all) do
        first[i] = U.option(event and p.short or U.int(p.id), p.short, p.id == order[1].id)
        second[i] = U.option(FH.rules.TURNS .. p.short, p.short, p.id == order[2].id)
        third[#third + 1] = U.option(p.short, p.short, rest[1] == p.short)
        fourth[#fourth + 1] = U.option(p.short, p.short, #rest == 2 and rest[2] == p.short)
    end
    -- One that is late is the first of them.
    local on = not item.undated and (event and item.first or item.due or item.date) or nil
    -- And the way out of it.
    local only = {}
    for i, p in ipairs(turns and on and order or {}) do
        only[i] = U.action(p.short, { op = "move", rule = item.rule, id = item.id, only = on, span = "every", person_id = not event and U.int(p.id) or nil, with = event and p.short or "" }, { name = item.title .. ", no more turns" })
    end
    local ends = '<div class="fh-actions fh-turns-end" role="group" aria-label="No more turns, only"><span class="fh-muted fh-this-time">No more turns, only:</span>' .. table.concat(only) .. "</div>"
    return U.form(id .. "-turns", op or "move", { rule = item.rule, id = item.id, span = "every", first_on = not event and on or nil, only = not item.bins and on or nil }) .. '<div class="fh-pair">'
        .. U.field(id .. "-turns-a", on and "On " .. D.short(on, env.today) or "First", U.select(id .. "-turns-a", event and "takes" or "person_id", table.concat(first)))
        .. U.field(id .. "-turns-b", "Then", U.select(id .. "-turns-b", "with", table.concat(second))) .. "</div>"
        .. (#third > 3 and U.field(id .. "-turns-c", "And then", U.select(id .. "-turns-c", "third", table.concat(third))) or "")
        .. (#fourth > 4 and #rest > 0 and U.field(id .. "-turns-d", "After that", U.select(id .. "-turns-d", "fourth", table.concat(fourth))) or "")
        .. (H.DAILY[item.repeats or ""] and U.field(id .. "-turns-by", "They change", U.select(id .. "-turns-by", "turns_by", U.option("", "every time", not item.by_week) .. U.option("week", "every week, on Mondays", item.by_week))) or "") .. '<button type="submit" class="fh-btn">' .. (turns and "Change the turns" or "Take turns") .. "</button></form>"
        .. (turns and not op and on and ends or "")
end

function H.in_turns(item) return (item.with or ""):find(FH.rules.TURNS, 1, true) == 1 end

-- Who takes turns, whoever has this round first; and of a round that somebody else has this
-- once, whose it would be.
function H.turn_order(item, env)
    local out = {}
    if not item.turns then out[1] = H.person_in(env, item.usually and H.usual_owner(item.usually, env.people) or item.owner_id) end
    for name in (item.turns or item.with):sub(#FH.rules.TURNS + 1):gmatch("[^,]+") do
        for _, p in ipairs(env.people) do if p.short == FH.util.trim(name) then out[#out + 1] = p end end
    end
    return out
end

-- Who can go along to an event that is somebody else's: the grown-ups, wherever they live, and
-- whoever takes turns with it already.
function H.go_along(item, env)
    local out, known = {}, item.turns and H.turn_order(item, env) or {}
    for _, p in ipairs(env.people) do
        local grown = p.id ~= item.owner_id and not (p.birthday and D.age_on(p.birthday, env.today, false) < H.IS_GROWN)
        if grown or FH.util.contains(known, p) then out[#out + 1] = p end
    end
    return out
end

-- "Today", "Tomorrow", "Thu 24".
local function day_name(iso, today)
    return iso == today and "Today" or iso == D.add(today, 1) and "Tomorrow" or D.short(iso):match("^%a+ %d+")
end

-- What comes every day stands once for the whole week, so she says first which of its days
-- still to come (item.days_ahead) she means: { date, short }.
local function one_day(item, id, env, able)
    local to_whom = item.carrier == "event" and "This time with" or "Give this one to"
    local days, give = {}, {}
    for i, one in ipairs(item.days_ahead) do
        days[i] = '<label class="fh-btn"><input type="radio" name="date" value="' .. one.date .. '" data-fh-name="' .. esc(D.short(one.date, env.today)) .. '"' .. (i == 1 and " checked" or "") .. "> " .. esc(day_name(one.date, env.today) .. (one.short and ": " .. one.short or "")) .. "</label>"
    end
    for i, p in ipairs(able) do give[i] = '<button type="submit" class="fh-btn" name="to" value="' .. U.int(p.id) .. '" aria-label="' .. esc(p.short .. ": " .. item.title .. ", this one") .. '">' .. esc(p.short) .. "</button>" end
    return U.form(id .. "-one", "one_day", { rule = item.rule, id = item.id }) .. '<div class="fh-also" data-fh-days role="radiogroup" aria-labelledby="' .. id .. '-one-day"><p id="' .. id .. '-one-day">Which day?</p><div class="fh-actions">' .. table.concat(days) .. "</div></div>"
        .. '<div class="fh-actions"><button type="submit" class="fh-btn" name="to" value="skip" aria-label="' .. esc("Skip it: " .. item.title) .. '">Skip it</button></div>'
        .. (#give > 0 and '<div class="fh-actions" role="group" aria-label="' .. to_whom .. '"><span class="fh-muted fh-this-time">' .. to_whom .. ':</span>' .. table.concat(give) .. "</div>" or "") .. "</form>"
end

-- The last round of what repeats until a day.
-- What is paused now and goes on with this round: { on, days }, the day and those that are still left out until then. nil for
-- everything else, also for what was skipped only once.
function H.paused(item, env)
    if not item.off or not env or (item.repeats or "") == "" or item.pause ~= nil then return item.pause or nil end
    item.pause = false
    local ahead = false
    for iso in item.off.called_off:gmatch("%d%d%d%d%-%d%d%-%d%d") do if iso >= env.today and iso < item.date then ahead = true end end
    local kind = item.carrier == "event" and "group" or "note"
    local row, data = { id = item.id, meta = item.off }, env.away_data
    local pause = ahead and FH.asks.pause_at(kind, H.parts_of(row, data and data[kind == "note" and "todos" or "events"]), env.today, env) or nil
    local days = {}
    for _, round in ipairs(pause and pause.on == item.date and pause.rounds or {}) do if round.iso >= env.today then days[#days + 1] = round.iso end end
    if #days > 0 then item.pause = { on = pause.on, days = days } end
    return item.pause or nil
end

-- The rows of a series that was changed on the way, as far as the page has read them.
function H.parts_of(row, read)
    local parts = { row }
    for _, other in ipairs(row.meta.series and read and read.items or {}) do
        if other.id ~= row.id and type(other.meta) == "table" and other.meta.series == row.meta.series then parts[#parts + 1] = other end
    end
    return parts
end

function H.is_last(item)
    return not item.goes_on and item.repeats and item.date and D.parse(item.until_day) and not D.next_round(item.round or item.date, item.repeats, D.add(item.date, 1), nil, item.until_day)
end

-- "until Thu 7 Jan", of what was stopped and ends soon; an end next summer is no news. nil otherwise.
function H.stops(item, today)
    if item.also_days and D.parse(item.until_day) and not item.also_open and item.also_till > item.until_day then
        local all = {}
        for k, v in pairs(item) do all[k] = v end
        all.also_days, all.until_day = nil, item.also_till
        return H.stops(all, today)
    end
    if not today or item.goes_on or (item.repeats or "") == "" or not D.parse(item.until_day) or D.diff(today, item.until_day) > 60 then return nil end
    return (item.also_days and item.also_open and D.short(item.round or item.date):match("^%a+") .. " " or "") .. "until " .. D.short(item.until_day, today)
end

-- The school holidays the page has read, once for all of its menus.
local function school_holidays(env)
    if env.holidays_of ~= env.away_rows or not env.holidays then
        env.holidays, env.holidays_of = {}, env.away_rows
        for _, row in ipairs(env.away_rows or {}) do
            local meta = meta_of(row)
            local first, last = iso_day(meta.date), iso_day(meta.ends_on)
            if first and last and FH.away.absence(row.name, env.people, row.ownerId, meta) == "school" then
                env.holidays[#env.holidays + 1] = { from = first, to = last }
            end
        end
    end
    return env.holidays
end

-- "1 week", "2 weeks" and "after the holidays", with the day on which it goes on. `ids`: with its other weekdays.
function H.pauses_html(item, starts, ids, env)
    local from, step, out, seen = starts > env.today and starts or env.today, D.REPEAT_DAYS[item.repeats] or item.repeats == "weekdays" and 1 or 14, {}, {}
    local function add(label, stop, lead)
        local on = D.parse(item.round or starts) and D.next_round(item.round or starts, item.repeats, stop) or stop
        if ids and on > stop then on = stop end
        if seen[on] or item.until_day and item.until_day < on then return end
        seen[on] = true
        out[#out + 1] = '<button type="submit" class="fh-btn" name="stop" formnovalidate value="' .. on .. (ids and " " .. table.concat(ids, " ") or "") .. '">' .. esc(label .. (lead or ", until ") .. D.short(on, env.today)) .. "</button>"
    end
    if step < 7 then add("1 week", D.add(from, 7)) end
    if step <= 7 then add("2 weeks", D.add(from, 14)) end
    if step == 7 then add("4 weeks", D.add(from, 28)) end
    local ends = nil
    local soon = D.add(from, 14)
    for _, one in ipairs(school_holidays(env)) do
        if one.to >= from and one.from <= soon and not (ends and ends <= one.to) then ends = one.to end
    end
    if ends then add("After the holidays", D.add(ends, 1), ", on ") end
    return #out > 0 and '<div class="fh-actions fh-pause__for">' .. table.concat(out) .. "</div>" or ""
end

-- What the folded part of the form says of itself: what is in it for this one.
local function seldom_of(html, weekdays)
    local out = { weekdays and "other weekdays" or nil }
    if html:find('name="term"', 1, true) then out[#out + 1] = "holidays" end
    if html:find('name="let_go"', 1, true) then out[#out + 1] = "if it is missed" end
    return ((table.concat(out, ", ") .. (#out > 0 and ", " or "") .. "last day, name, "):gsub("^%l", string.upper))
end

local function move_form(item, id, env)
    local round = not item.undated and (item.due or item.first or item.date) or nil
    local event = item.carrier == "event"
    local only = item.repeats and item.repeats ~= "" and round or nil
    -- One night of three shifts can be swapped by itself.
    local night = event and not only and item.part and item.date or nil
    -- Somebody else has it for some days: the series is hers, and so are its rhythm and its end.
    local stand = only and item.stands_for and not item.usual or false
    if night then round = night end
    -- One day of a week of early shifts that comes every third week (src/51-block-days.lua).
    local block = event and only and not stand and item.part and item.part:match("%d+$") or nil
    local begins = night and D.add(night, 1 - (tonumber(tostring(item.part):match("^day (%d+)") or "") or 1)) or nil
    -- Who is away from Monday to Friday goes on another day as a whole; of three shifts it is this one.
    local starts_on = night and not item.time and not item.shift and not item.title:lower():find("shift", 1, true) and begins or nil
    -- A round of a chore that was moved goes back to where it was.
    local usual = only and item.due and D.parse(item.round) and item.round ~= item.due and D.diff(env.today, item.round) >= 0 and item.round or nil
    -- What is done with this one before it is put anywhere: skipped, given back, paused.
    local days, first = {}, { usual and U.action("Back to " .. D.short(usual, env.today), { op = "move", rule = item.rule, id = item.id, date = usual, only = only }, { name = item.title }) }
    local saturday = D.next_repeat(D.add(D.week_start(env.today), 5), "weekly", D.add(env.today, 2))
    local daily = only and (item.repeats == "daily" or item.repeats == "weekdays")
    local offered = env.move_days or { { "Today", env.today }, { "Tomorrow", D.add(env.today, 1) }, { "Saturday", saturday },
        { "Next Monday", D.add(D.week_start(env.today), 7) } }
    if only or item.usual and round then
        -- The days around this round, as they come. What comes every day is there tomorrow anyway.
        offered = {}
        local from = round < env.today and D.add(env.today, -1) or round
        for _, n in ipairs((daily or block) and {} or { -2, -1, 1, 2, 3, 4 }) do
            local iso = D.add(from, n)
            if iso >= env.today and iso ~= item.usual_day then offered[#offered + 1] = { day_name(iso, env.today), iso } end
        end
    end
    if starts_on then
        offered = {}
        for _, n in ipairs(starts_on > env.today and { -2, -1, 1, 2, 3, 7 } or {}) do
            local iso = D.add(starts_on, n)
            if iso >= env.today then offered[#offered + 1] = { day_name(iso, env.today), iso } end
        end
        for _, d in ipairs(offered) do days[#days + 1] = U.action(d[1], { op = "move", rule = item.rule, id = item.id, date = d[2] }, { name = item.title .. ", all days" }) end
        offered = {}
    end
    for _, d in ipairs(offered) do
        local covered = night and item.last and d[2] <= item.last and d[2] >= begins
        if d[2] ~= round and d[2] ~= usual and not covered then
            days[#days + 1] = U.action(d[1], { op = "move", rule = item.rule, id = item.id, date = d[2], only = only, day = night }, { name = item.title })
        end
    end
    if item.carrier == "todo" and not only and round then
        days[#days + 1] = U.action("No date", { op = "move", rule = item.rule, id = item.id, date = "" }, { name = item.title })
    end
    -- An entry that belongs to a trip or a flat keeps that owner: no choice of person.
    local owner = item.owner_id and FH.hub.person_in(env, item.owner_id)
    local fields = { U.field(id .. "-day", starts_on and "First day" or "Day", U.input(id .. "-day", "date", "date", starts_on or block and item.date or round)) }
    if starts_on then fields[2] = U.field(id .. "-ends-on", "Last day", U.input(id .. "-ends-on", "ends_on", "date", item.last)) end
    if event or item.carrier == "todo" then fields[#fields + 1] = U.field(id .. "-time", "Time", U.input(id .. "-time", "time", "time", item.time)) end
    if event then fields[#fields + 1] = U.field(id .. "-time-to", "Ends at", U.input(id .. "-time-to", "time_to", "time", item.time_to)) end
    if (item.carrier == "todo" or event) and (owner or not item.owner_id) then
        fields[#fields + 1] = U.field(id .. "-who", "Who", U.select(id .. "-who", "person_id", U.people_options(env.people, item.owner_id or item.with == H.ALL_OF_US and "all" or nil, true)))
    end
    local company = nil
    if event or item.carrier == "todo" then
        local with = item.turns or item.company_text or item.with
        if with == H.ALL_OF_US then with = nil end
        local names, known = { U.option("", "Nobody else", not with) }, not with
        for _, p in ipairs(env.people) do
            if p.id ~= item.owner_id then
                local busy = item.time and H.busy(env.agenda, p.id, item)
                names[#names + 1] = U.option(p.short, p.short .. (busy and (" (" .. about_when(busy) .. ")") or ""), p.short == with)
                known = known or p.short == with
            end
        end
        -- One does it this time and the other the next.
        for _, p in ipairs(item.carrier == "todo" and item.repeats and item.owner_id and env.people or {}) do
            if p.id ~= item.owner_id and p.home then
                local turns = FH.rules.TURNS .. p.short
                names[#names + 1] = U.option(turns, turns, turns == with)
                known = known or turns == with
            end
        end
        if not known then names[#names + 1] = U.option(with, item.turns and "in turns: " .. with:sub(#FH.rules.TURNS + 1) or item.usually and with:find(FH.rules.TURNS, 1, true) == 1 and "in turns, as usual" or with, true) end
        company = U.field(id .. "-with", "With", U.select(id .. "-with", "with", table.concat(names)))
        -- Few jobs are done by two: asked for further down, unless this is one.
        -- And whose turn it is has "Give this one to" and "Change the turns" of its own.
        if (event or with) and not (only and (item.turns or H.in_turns(item))) then
            fields[#fields + 1] = company
            company = nil
        end
    end
    local every_one, all_of = nil, nil
    if only and not stand and item.also_days then every_one, all_of = H.weekdays_of(item) end
    if #(all_of or {}) == 0 then every_one, all_of = nil, nil end
    -- Two buttons say more than a choice she may overlook.
    local save = '<button type="submit" class="fh-btn fh-btn--main">Save</button>'
    -- Of what comes every day, the buttons name the day that is chosen above them. The page keeps both in step.
    local named = item.days_ahead and D.short(only, env.today) or nil
    if item.usual and not stand and item.round_of then
        save = '<div class="fh-actions fh-save" role="group" aria-label="Save"><button type="submit" class="fh-btn fh-btn--main">Save this time</button><button type="submit" class="fh-btn" name="span" value="always">Like this from now on</button></div>'
    end
    if only then
        save = '<div class="fh-actions fh-save" role="group" aria-label="Save"><button type="submit" class="fh-btn fh-btn--main" name="span" value="once">' .. (named and "Only " .. named or "Save this time") .. "</button>"
            .. (stand and H.is_last(item) and "" or '<button type="submit" class="fh-btn" name="span" value="every">' .. (stand and "Save all " .. (H.stops(item, env.today) or "of them") or "Save from now on") .. "</button>") .. "</div>"
        -- "Orchestra every Mon, Wed and Fri": a new hour is for all of them more often than for one.
        if every_one then
            save = save:gsub('<button type="submit" class="fh%-btn" name="span" value="every">.-</button>', function()
                return '<button type="submit" class="fh-btn" name="span" value="all">' .. esc(every_one) .. ' from now on</button><button type="submit" class="fh-btn" name="span" value="every">Only ' .. D.short(item.round or item.date):match("^%a+") .. " from now on</button>"
            end)
        end
        if block then
            save = '<div class="fh-actions fh-save" role="group" aria-label="Save"><button type="submit" class="fh-btn fh-btn--main" name="span" value="day">Only ' .. D.short(item.date, env.today) .. "</button>"
                .. '<button type="submit" class="fh-btn" name="span" value="once">All ' .. block .. ' days this time</button><button type="submit" class="fh-btn" name="span" value="every">From now on</button></div>'
        end
    elseif night then
        save = '<div class="fh-actions fh-save" role="group" aria-label="Save"><button type="submit" class="fh-btn fh-btn--main" name="span" value="once">Save this day</button>'
            .. '<button type="submit" class="fh-btn" name="span" value="every">Save all days</button></div>'
        if starts_on then
            save = '<div class="fh-actions fh-save" role="group" aria-label="Save"><button type="submit" class="fh-btn fh-btn--main" name="span" value="every">Save all days</button>'
                .. '<button type="submit" class="fh-btn" name="span" value="once">Save this day</button></div>'
        end
    end
    -- `more` is what hardly anybody wants of what repeats: folded away behind one word.
    local foot, more, into = {}, {}, ""
    if item.usual and item.usual_day or stand and item.date >= env.today then
        local moved = item.usual_day and item.usual_day ~= item.date and D.short(item.usual_day, env.today) or nil
        table.insert(first, 1, U.action("Back to " .. (item.instead and item.instead .. (moved and ", " .. moved or "") or moved or "how it usually is"), { op = "usual", rule = item.rule, id = item.id }, { name = item.title }))
    end
    if item.missed then
        first[#first + 1] = U.action("It was done " .. (D.diff(item.missed, env.today) == 1 and "yesterday" or "on " .. D.short(item.missed)), { op = "done", rule = item.rule, id = item.id, due = item.missed, on = item.missed }, { name = item.title })
    end
    if only and not item.days_ahead then
        -- The commonest exception stands in front of everything.
        table.insert(first, 1, U.action(daily and ("Skip " .. (round == env.today and "today" or D.short(round))) or block and "Skip all " .. block .. " days" or "Skip it this time", { op = "skip", rule = item.rule, id = item.id, date = round }, { name = item.title }))
        if block then table.insert(first, 1, U.action("Take out " .. D.short(item.date, env.today), { op = "block_day", rule = item.rule, id = item.id, only = round, day = item.date, to = "skip" }, { name = item.title })) end
    end
    -- For longer than once: until a day she chooses. From a round that was moved it is the same series.
    local series, starts = only and item.id or item.round_of, only and round or item.date
    -- "Swimming every Mon and Wed": both of them, or the one she looks at.
    local names, ids, own = nil, {}, ""
    if only and item.also_days then names, ids = H.weekdays_of(item) end
    if #ids == 0 then names = nil else own = D.short(item.round or item.date):match("^%a+") end
    for i, other in ipairs(ids) do ids[i] = U.int(other) end
    local paused = only and not stand and H.paused(item, env)
    if paused then
        table.insert(first, 1, '<p class="fh-muted fh-pop__paused">' .. (paused.on == item.date and "Off until this one" or "Off until " .. esc(D.short(paused.on, env.today))) .. ".</p>"
            .. U.action("Go on now", { op = "end_pause", rule = item.rule, id = item.id, date = paused.days[1], days = names and table.concat(ids, " ") or nil }, { name = item.title }))
    end
    local pause = series and starts and not stand and '<details class="fh-pause"><summary class="fh-btn" aria-label="' .. esc("Pause until …: " .. item.title) .. '">Pause until …</summary>'
        .. U.form(id .. "-pause", "skip_until", { rule = item.rule, id = series, from = starts }) .. H.pauses_html(item, starts, names and ids, env) .. U.field(id .. "-pause-day", "It goes on from", U.input(id .. "-pause-day", "date", "date", "", 'required min="' .. D.add(starts > env.today and starts or env.today, 1) .. '"'))
        .. (names and '<button type="submit" class="fh-btn fh-btn--main" name="days" value="' .. table.concat(ids, " ") .. '">Pause ' .. esc(names) .. '</button><button type="submit" class="fh-btn">Pause only ' .. own .. "</button>"
            or '<button type="submit" class="fh-btn fh-btn--main">Pause it</button>') .. "</form></details>" or ""
    first[#first + 1] = pause ~= "" and pause or nil
    if night then
        foot[1] = U.action("Take out this day", { op = "skip", rule = item.rule, id = item.id, date = night }, { name = item.title })
    end
    local about, rhythm, other = "", "", {}
    if item.carrier == "todo" or event then
        rhythm = (item.usual or stand) and "" or '<div class="fh-pair fh-every">' .. U.field(id .. "-repeats", "Repeats", U.select(id .. "-repeats", "repeats", H.repeat_options(item.school_days and item.repeats == "weekdays" and FH.actions.SCHOOL_DAYS or item.repeats, item.round or round))) .. "</div>"
        -- What is about the series and seldom asked for stands with its name, folded.
        local seldom, weekdays = "", ""
        if rhythm ~= "" then
            local all = only and (item.repeats == "daily" or item.repeats == "weekdays") and also_on(item, id, round or env.today, true) or nil
            if all then rhythm = rhythm .. all else weekdays = also_on(item, id, round or env.today) end
            seldom = '<div class="fh-pair fh-every">' .. U.field(id .. "-until-day", "Until", U.input(id .. "-until-day", "repeats_until", "date", item.until_day)) .. weekdays
            -- What a child goes to is off in the holidays, for good.
            .. (only and item.repeats ~= "daily" and item.repeats ~= "weekdays" and not item.bins and (item.school_days or H.is_young(env, item.owner_id) or H.about_child(item.title, env.people)) and '<label class="fh-check"><input type="checkbox" name="term" id="' .. id .. '-term" value="1"' .. (item.school_days and " checked" or "") .. "> Not in the school holidays</label>" or "")
            .. (only and item.carrier == "todo" and not item.bins and not H.DAILY[item.repeats] and not FH.actions.EVERY_N[item.repeats] and '<label class="fh-check"><input type="checkbox" name="let_go" id="' .. id .. '-let-go" value="1"' .. (item.let_go and " checked" or "") .. "> If it is missed, let it go after a day</label>" or "") .. "</div>"
        end
        -- What does not repeat yet has its last day beside the rhythm.
        if not only then rhythm, seldom = rhythm .. seldom, "" end
        about = '<details class="fh-about"><summary>' .. (seldom ~= "" and seldom_of(seldom, weekdays ~= "" and item.repeats == "weekly") or "Name, ") .. (event and "place" or "") .. (only and (event and "" or "with whom") or (event and "" or "with whom")) .. (event and not only and not starts_on and ", last day" or "") .. (item.repeats and not (event and only and not night) and " (every time)" or night and " (all days)" or "") .. '</summary>'
            .. seldom .. U.field(id .. "-name", "Name", U.input(id .. "-name", "name", "text", item.title, 'required maxlength="1000"'))
            .. (company or "") .. (event and U.field(id .. "-where", "Where", U.input(id .. "-where", "location", "text", item.location, 'maxlength="200"')) or "")
            .. (event and not only and not starts_on and U.field(id .. "-ends-on", "Last day, if it takes several", U.input(id .. "-ends-on", "ends_on", "date", item.last)) or "")
            .. (item.usual and '<p class="fh-muted">Once in place of ' .. esc(item.usual) .. ". How often it comes is changed on another of its days.</p>" or "") .. "</details>"
        if stand then more = {}
        elseif only and H.is_last(item) then
            more[#more + 1] = U.action(names and "Keep going on " .. own or "Keep going after this one", { op = "move", rule = item.rule, id = item.id, repeats_until = "" }, { name = item.title })
        elseif only then
            if item.until_day then more[#more + 1] = U.action(names and "Don't stop " .. own or "Don't stop after " .. D.short(item.until_day, env.today), { op = "move", rule = item.rule, id = item.id, repeats_until = "" }, { name = item.title }) end
            -- The course is over, and this one does not take place any more either.
            if item.had_some or item.begins and item.begins < round then more[#more + 1] = U.action(named and "Stop before " .. named or "Stop now, without this one", { op = "stop_series", rule = item.rule, id = item.id, also = names and ids or nil, date = round }, { name = item.title }) end
            if names then more[#more + 1] = U.action("Stop " .. names .. " after this one", { op = "stop_series", rule = item.rule, id = item.id, also = ids, date = D.add(round, 1) }, { name = item.title }) end
            more[#more + 1] = U.action(names and "Stop only " .. own .. " after this one" or "Stop after " .. (named or "this one"), { op = "move", rule = item.rule, id = item.id, repeats_until = round, stop = true }, { name = item.title })
        end
        -- The open form has a button for it that takes along what is typed there.
        if item.usual then foot[#foot + 1] = '<div class="fh-as-is">' .. U.action("Like this from now on", { op = "from_now_on", rule = item.rule, id = item.id }, { name = item.title }) .. "</div>" end
        if (night or event and not only and item.date and FH.away.absence(item.title, env.people, item.owner_id, item)) and not item.shift then foot[#foot + 1] = FH.away.way(env, item.id, FH.away.url(item.id, item.date > env.today and item.date or env.today), FH.away.event_label(env, item.title, item.owner_id, item)) end
        -- Shifts of several days: what they leave undone, as on the message.
        if event and not only and item.date and item.last and not item.shift and FH.away.shifts(env, { name = item.title, ownerId = item.owner_id, meta = { repeats = item.repeats, date = item.first or item.date, ends_on = item.last } }) then
            foot[#foot + 1] = FH.away.way(env, item.id, FH.away.url(item.id, item.date > env.today and item.date or env.today), FH.away.label(env, item.owner_id, item))
        end
        if block then
            foot[#foot + 1] = FH.away.block_way(env, { id = item.id, name = item.title, ownerId = item.owner_id, meta = { repeats = item.repeats, date = round, ends_on = item.last, with = item.with } }, round, item.title)
        end
        -- What stands on the calendar may want a tick, and what waits for one may only take place.
        if round and not item.usual and not stand and not item.last and not item.turns and not (item.with or ""):find(FH.rules.TURNS, 1, true) and not (item.carrier == "todo" and item.title:find("^Bins out: ")) then
            local turn = U.action(event and "Make it a to-do" or "Make it an event", { op = "turn_into", carrier = item.carrier, id = item.id }, { name = item.title })
            if only then into = turn elseif event or item.repeats then foot[#foot + 1] = turn else other[1] = turn end
        end
        -- What was taken for a to-do. A chore that comes back is no moment, and nothing to buy.
        if item.carrier == "todo" and not item.repeats then
            other[#other + 1] = U.action("Make it a memory", { op = "to_memory", id = item.id }, { name = item.title })
            other[#other + 1] = U.action("Make it a note", FH.asks.instead("todo", item.id, { op = "capture", text = item.title, kind = "note", touched = "kind,person_id", person_id = item.owner_id }), { name = item.title })
            other[#other + 1] = U.action("Put it on the shopping list", { op = "to_shopping", id = item.id }, { name = item.title })
            about = about .. '<details class="fh-about"><summary>It is no to-do</summary><div class="fh-actions">' .. table.concat(other) .. "</div></details>"
        end
        -- Today's climbing is one, also when it is every Tuesday.
        if event and not item.shift and not item.undated and item.date and D.diff(item.date, env.today) >= 0 then foot[#foot + 1] = FH.memories.event_link(env, item) end
        if item.bins then more[#more + 1] = U.action("Remove every " .. D.long(item.date):match("^%a+"), { op = "bins", id = item.id, date = item.date, stop = true }, { name = item.title })
        elseif stand then
            -- Late, and so no more to go back to: whoever has it may take it off.
            if item.date < env.today then foot[#foot + 1] = U.action("Remove", { op = "delete", carrier = item.carrier, id = item.id, once = true }, { name = item.title }) end
        elseif only then
            if names then more[#more + 1] = U.action("Remove " .. names, { op = "remove_days", carrier = item.carrier, id = item.id, also = ids }, { name = item.title }) end
            more[#more + 1] = U.action(names and "Remove every " .. own or item.repeats == "weekly" and "Remove every " .. D.long(item.round or round):match("^%a+") or "Remove every one of them", { op = "delete", carrier = item.carrier, id = item.id }, { name = item.title })
        elseif item.usual then table.insert(first, 1, U.action("Skip it this time", { op = "delete", carrier = item.carrier, id = item.id, once = true }, { name = item.title }))
        else foot[#foot + 1] = U.action(night and "Remove all days" or "Remove", { op = "delete", carrier = item.carrier, id = item.id }, { name = item.title }) end
        -- The series ends as from any other of its rounds, before this one or after it.
        if item.usual and item.round_of and round then
            local was, after = item.usual_day or round, D.add(round, 1)
            if item.usual_day and item.usual_day > round then after = D.add(item.usual_day, 1) end
            more[#more + 1] = U.action("Stop now, without this one", { op = "stop_series", rule = item.rule, id = item.round_of, date = was < round and was or round }, { name = item.title })
            more[#more + 1] = U.action("Stop after this one", { op = "stop_series", rule = item.rule, id = item.round_of, date = after }, { name = item.title })
        end
        if item.usual and item.round_of then more[#more + 1] = U.action("Remove every one of them", { op = "delete", carrier = item.carrier, id = item.round_of }, { name = item.title }) end
    end
    -- "Jonas can't, you do it tonight." Whose nobody's is asks that on its row (H.whose_html).
    local give = {}
    -- Whoever takes turns with her first, however young.
    local able, some_away, gone = {}, false, {}
    if item.carrier == "todo" and (item.owner_id or item.with or item.days_ahead) and round then able, some_away, gone = FH.away.takers(env, not item.days_ahead and round or nil) end
    for _, one in ipairs(#able > 0 and item.days_ahead or {}) do
        for _, p in ipairs(FH.away.takers(env, one.date)) do if not FH.util.contains(able, p) then able[#able + 1] = p end end
    end
    for _, p in ipairs(#able > 0 and H.in_turns(item) and env.people or {}) do
        if (", " .. item.with:sub(#FH.rules.TURNS + 1) .. ","):find(" " .. p.short .. ",", 1, true) and not (some_away and (gone[p.id] or not next(gone))) then
            for i = #able, 1, -1 do if able[i].id == p.id then table.remove(able, i) end end
            table.insert(able, 1, p)
        end
    end
    -- Who takes Theo to this one.
    local drives = event and only and (item.turns or #(item.company or {}) == 1 and H.is_young(env, item.owner_id))
    for _, p in ipairs(drives and not item.days_ahead and H.go_along(item, env) or {}) do
        if p.id ~= item.company[1] then
            local button = U.action(p.short, { op = "move", rule = item.rule, id = item.id, with = p.short, only = only, span = "once" }, { name = item.title .. ", this time" })
            table.insert(give, FH.util.contains(H.turn_order(item, env), p) and 1 or #give + 1, button)
        end
    end
    local rota = not stand and (event and only and (item.turns or #(item.company or {}) > 0 or H.is_young(env, item.owner_id)) or #able > 0 and only and (item.owner_id or item.with))
    if drives and item.days_ahead then for _, p in ipairs(H.go_along(item, env)) do if p.id ~= item.company[1] then able[#able + 1] = p end end end
    local picks = item.days_ahead and one_day(item, id, env, able) or ""
    for _, p in ipairs(picks == "" and able or {}) do
        if p.id ~= item.owner_id then
            give[#give + 1] = U.action(p.short, { op = "move", rule = item.rule, id = item.id, person_id = p.id, only = only, span = only and "once" or nil }, { name = item.title .. (only and ", this time" or "") })
        end
    end
    -- On a phone the panel of a round is its days and what follows; the page opens the rest at
    -- once where there is room for it.
    local also_was = item.also_days and {} or nil
    for i = 0, also_was and 6 or -1 do if item.also_days[i] then also_was[#also_was + 1] = i end end
    local fold, stop = "", ""
    if only or item.usual then fold, stop = '<details class="fh-change"><summary class="fh-btn">Time, who or ' .. (only and "how often" or "where") .. "</summary>", "</details>" end
    -- "When did we do it last?" Of what comes every day the row says enough.
    local done_on = item.carrier == "todo" and only and not item.projected and not daily and D.parse(item.done_on) and item.done_on or nil
    local by = done_on and type(item.done_by) == "string" and item.done_by:match("^%S+") or nil
    local before = only and not stand and FH.actions.changed_html(item, env) or ""
    if before ~= "" then foot[#foot + 1] = before end
    local last = done_on and '<p class="fh-muted fh-pop__last">Last done ' .. esc(D.short(done_on, env.today)) .. (by and ", " .. esc(by) or "") .. ".</p>" or ""
    return last .. picks .. (#first > 0 and '<div class="fh-actions fh-first">' .. table.concat(first) .. "</div>" or "") .. (#days > 0 and '<div class="fh-actions" role="group" aria-label="' .. (only and "Move this one to" or "Move to") .. '">' or "") .. (#days > 0 and '<span class="fh-muted fh-this-time">' .. (only and "This time, move it to:" or starts_on and "All days, begin on:" or night and "Only this day, move it to:" or "Move it to:") .. "</span>" or "") .. table.concat(days) .. (#days > 0 and "</div>" or "")
        .. (#give > 0 and ('<div class="fh-actions" role="group" aria-label="' .. (drives and "This time with" or only and "Give this one to" or "Give it to") .. '"><span class="fh-muted fh-this-time">' .. (drives and "This time with:" or only and "Give this one to:" or "Give it to:") .. "</span>" .. table.concat(give) .. "</div>") or "")
        .. (rota and ('<details class="fh-about"><summary>' .. ((item.turns or H.in_turns(item)) and "Change the turns" .. (names and " of " .. own or "") or event and "Take turns going along from now on" or "Take turns from now on") .. "</summary>" .. H.turns_html(item, env, id) .. "</details>") or "")
        .. fold .. U.form(id .. "-move", "move", { rule = item.rule, id = item.id, only = only, day = night or block and item.date or nil, begins = starts_on, also_was = also_was, all = all_of }):gsub(">$", " data-fh-partial>")
        .. '<div class="fh-pair">' .. table.concat(fields) .. "</div>" .. rhythm .. about .. save .. "</form>" .. into .. stop
        .. (#foot > 0 and ('<div class="fh-actions fh-pop__foot">' .. table.concat(foot) .. "</div>") or "")
        .. (#more > 0 and ('<details class="fh-more"><summary>' .. (only and (item.until_day or H.is_last(item)) and "Keep going, stop or remove" or "Stop or remove") .. '</summary>' .. (only and (item.had_some or item.begins and item.begins < round) and '<p class="fh-muted">Stop keeps the past ones on the calendar, and Remove takes them off as well.</p>' or "") .. '<div class="fh-actions">' .. table.concat(more) .. "</div></details>") or "")
end

H.move_form = move_form

function H.person_in(env, id)
    for _, p in ipairs(env.people) do
        if p.id == id then return p end
    end
    return nil
end

-- The op that settles an item. A to-do sends its due date along, so that a second
-- tap on the same round is refused instead of skipping the next one.
local function done_op(item)
    return { op = "done", rule = item.rule, id = item.id, due = item.due }
end

-- The buttons of a row. In Needs attention they stand open; in the calmer lists
-- one "Change" panel holds them.
function H.item_actions(item, env, scope)
    -- Bin day that is nobody's: this round on another day, or not at all. The rest is asked
    -- by "whose job?" on its row (H.whose_html).
    if item.rule == "bin_day" then
        if not env or not env.can_write or item.days < 0 or not item.date then return "" end
        -- The menu of every chore. Whatever is changed there makes it one (A.op "bins").
        local chore = { rule = "bin_day " .. item.date, carrier = "todo", id = item.id, title = item.title, date = item.date, due = item.date, repeats = "weekly", bins = true }
        return U.pop(domid(scope, item), "Change", item.title, move_form(chore, domid(scope, item), env) .. H.page_link(item.url), { quiet = true })
    end
    local spec = FH.actions.RULES[item.rule]
    if not env or not env.can_write or not spec then return "" end
    local id, out = domid(scope, item), {}
    local cancelled = item.rule == "contract_cancel_by"
        and U.action("Cancelled", { op = "contract_cancelled", id = item.id }, { name = item.title }) or ""
    local book = spec.book and U.form(id .. "-book", "book", { rule = item.rule, id = item.id })
        .. '<div class="fh-pair">' .. U.field(id .. "-book-day", "Appointment on", U.input(id .. "-book-day", "date", "date", nil, "required"))
        .. U.field(id .. "-book-time", "Time", U.input(id .. "-book-time", "time", "time"))
        .. (item.owner_id and H.person_in(env, item.owner_id) and ""
            or U.field(id .. "-book-who", "Who goes", U.select(id .. "-book-who", "person_id", U.people_options(env.people)))) .. "</div>"
        .. '<button type="submit" class="fh-btn fh-btn--main">Save</button></form>' or nil
    if scope == "due" then
        if spec.done and item.rule ~= "todo_due" then out[#out + 1] = U.action("Done", done_op(item), { name = item.title }) end
        if spec.renew then out[#out + 1] = U.pop(id, spec.renew.label, item.title, renew_form(item, id, env)) .. cancelled end
        if book then out[#out + 1] = U.pop(id .. "-b", "Booked", item.title, book) end
        if spec.move then out[#out + 1] = U.pop(id, "Move", item.title, move_form(item, id, env)) end
        return table.concat(out)
    end
    if spec.done and item.rule ~= "todo_due" then out[#out + 1] = U.action("Done", done_op(item), { name = item.title }) end
    if spec.renew then out[#out + 1] = subheading(spec.renew.label) .. renew_form(item, id, env) .. cancelled end
    if book then out[#out + 1] = subheading("Booked") .. book end
    if spec.move then out[#out + 1] = move_form(item, id, env) end
    return U.pop(id, "Change", item.title, table.concat(out) .. H.page_link(item.url), { quiet = true })
end

-- The entry as mahresources shows it, with all its fields.
function H.page_link(url, label) return '<p class="fh-pop__page">' .. link(url, label or "Open its page") .. "</p>" end

-- The name of a row: a tap on it opens the row's panel, which has the link to the page. The
-- link itself is for a new tab, and for a browser without scripts.
function H.name_link(url, title, pop)
    return ((link(url, title):gsub("^<a ", '<a data-fh-opens="' .. pop .. '" ')))
end

H.NTH = { "first", "second", "third", "fourth", "fifth" }
-- "every Tue" for what is weekly, when its day is known: two entries of one name, for
-- Tuesday and Thursday, are told apart.
function H.repeats_label(freq, iso, school)
    if freq == "weekdays" and school == true then return "every school day" end
    if school == true and freq then return H.repeats_label(freq, iso) .. " in term time" end
    if freq == "weekly" and iso then return "every " .. D.short(iso):match("^%a+") end
    if iso and (freq == "month_weekday" or freq == "month_last") then
        local _, _, day = D.parse(iso)
        return (freq == "month_last" and "last" or H.NTH[math.ceil(day / 7)]) .. " " .. D.long(iso):match("^%a+") .. " of the month"
    end
    for _, o in ipairs(FH.REPEAT_OPTIONS) do
        if o.value == freq then return o.label:lower() end
    end
    return nil
end

-- What to say about a row besides its name and date. A label that only repeats
-- the chip ("Event", "Event") is left out.
local QUIET_LABEL = { event_date = true, todo_due = true, bin_day = true, person_birthday = true }

-- What comes so often that nobody needs to be told of the next one weeks ahead.
H.DAILY = { daily = true, weekdays = true, other_day = true, third_day = true, four_day = true, five_day = true, six_day = true }
H.ROUTINE = { daily = true, weekdays = true, other_day = true, third_day = true, four_day = true, five_day = true, six_day = true, weekly = true }

function H.is_young(env, id)
    local p = id and H.person_in(env, id)
    return p and p.birthday and D.age_on(p.birthday, env.today, false) < H.IS_GROWN or false
end

-- Who can be given a job: everybody at home but the small ones.
function H.takers(env)
    local out = {}
    for _, p in ipairs(env.people) do
        if p.home and not (p.birthday and D.age_on(p.birthday, env.today, false) < H.GOES_ALONE) then out[#out + 1] = p end
    end
    return out
end

-- "Theo feeds Oskar every day": he does it himself, however small, where the line says so. Not what he needs.
local NEEDS = { needs = true, is = true, has = true, was = true, wants = true, wishes = true, goes = true, gets = true, starts = true }
function H.does_it(title, env)
    local who, verb = tostring(title):match("^([%a\128-\255]+)%s+(%l+s)%s")
    if not who or NEEDS[verb] then return nil end
    local p = FH.capture.person_named(env.people, who:lower())
    return p and p.home and p or nil
end
-- Those who can be given this job, with the one it names first.
function H.takers_of(title, env, some)
    local out, named = {}, H.does_it(title, env)
    if named then out[1] = named end
    for _, p in ipairs(some or H.takers(env)) do if not (named and p.id == named.id) then out[#out + 1] = p end end
    -- "Recorder practice Theo" may well be his own. "Bath Theo" is not.
    local last = tostring(title):match("^%S+%s+%S.*%s([%a\128-\255]+)$")
    local lead = last and tostring(title):lower():match("(%S+)%s+%S+$") or ""
    local own = last and not H.is_lift(title) and lead ~= "for" and lead ~= "with" and lead ~= "to" and lead ~= "and" and lead ~= "from" and FH.capture.person_named(env.people, last:lower()) or nil
    if own and own.home and not FH.util.contains(out, own) then out[#out + 1] = own end
    return out
end
function H.is_child(people, id)
    for _, p in ipairs(people or {}) do if p.id == id then return p.role == "child" end end
    return false
end

-- The child an appointment is about, when it is too young to go alone and nobody is
-- down for it.
H.GOES_ALONE, H.IS_GROWN = 10, 16
-- "Collect Lena from school", "take Lena to climbing", "parents' evening": somebody grown does that,
-- however well she gets about by herself.
local LIFTS = { "^pick%s+up%s", "^pick%s.+%sup", "^pickup%s", "^collect%s", "^fetch%s", "^drive%s", "^drop%s", "^take%s.+%sto%s", "^bring%s.+%sto%s", "^lift%s", "^parents?.?.?.?s?.?%s+evening", "^parents?.?.?.?s?.?%s+meeting", "^parent%s+teacher" }
function H.is_lift(title)
    title = tostring(title or ""):lower()
    for _, words in ipairs(LIFTS) do if title:find(words) then return true end end
    return false
end
local function child_alone(item, env)
    if not env or item.carrier ~= "event" or not item.time or item.along or item.goes_alone or item.days < 0 then return nil end
    -- A babysitter is for the children.
    if (" " .. item.title:lower()):find("%Wbabysit") or (" " .. item.title:lower() .. " "):find("%Wsitter%W") then return nil end
    -- "Grandma" is no person of the hub, and may well be the one who goes.
    if item.with and #(item.company or {}) == 0 then return nil end
    local small = nil
    for _, id in ipairs({ item.owner_id or 0, unpack(item.company or {}) }) do
        local p = H.person_in(env, id)
        local age = p and p.birthday and D.age_on(p.birthday, item.date, false)
        if p and not (age and age < H.IS_GROWN) then return nil end
        if p and p.home and (age < H.GOES_ALONE or H.is_lift(item.title)) then small = small or p end
    end
    return small
end

-- Who could go to an event that says it of nobody, as { label, op }, and the child it is
-- about if there is one. nil when it is settled.
H.ALL_OF_US = FH.rules.ALL_OF_US
function H.who_goes(item, env)
    local alone = child_alone(item, env)
    if not alone and (not env or item.carrier ~= "event" or item.owner_id or item.with or not item.time or item.days < 0) then return nil end
    local again, names = (item.repeats or "") ~= "", {}
    local elsewhere = FH.capture.says_family(item.title or "")
    local function add(label, op)
        op.op, op.rule, op.id = "move", item.rule, item.id
        if again then op.only, op.span = item.first or item.date, "every" end
        names[#names + 1] = { label = label, op = op }
    end
    -- Who writes it is asked first: most often it is her own.
    local asked = {}
    for _, p in ipairs(env.people) do if env.me and p.id == env.me.id then asked[1] = p end end
    for _, p in ipairs(env.people) do if p ~= asked[1] then asked[#asked + 1] = p end end
    for _, p in ipairs(asked) do
        local grown = not (p.birthday and D.age_on(p.birthday, item.date, false) < H.IS_GROWN)
        if alone and p.id ~= alone.id and grown or not alone and (p.home or elsewhere) then
            local busy = H.busy(env.agenda or {}, p.id, item)
            add(p.short .. (busy and (" (" .. about_when(busy) .. ")") or ""),
                alone and { with = (item.with and (item.with .. ", ") or "") .. p.short } or { person_id = p.id })
        end
    end
    if #names == 0 then return nil, alone end
    if not alone then add("All of us", { with = H.ALL_OF_US })
    else names[#names + 1] = { label = "Nobody needs to", always = true, op = { op = "goes_alone", id = item.id, also = item.also_days and select(2, H.weekdays_of(item)) or nil } } end
    return names, alone
end

-- "whose job?" on a to-do that is nobody's yet: whose it is can be said right here. nil when
-- it is settled, or for a reader.
function H.whose_html(item, env, id)
    if not env or not env.can_write then return nil end
    -- Bin day becomes a chore with whoever takes it.
    if item.rule == "bin_day" and item.days >= 0 then
        local names = {}
        for i, p in ipairs(H.takers(env)) do names[i] = U.action(p.short, { op = "bins", id = item.id, person_id = p.id }, { name = item.title .. ", every week" }) end
        names[#names + 1] = U.action("All of us", { op = "bins", id = item.id, with = H.ALL_OF_US }, { name = item.title .. ", every week" })
        local turns, once = H.turns_html(item, env, id, "bins"), {}
        for i, p in ipairs(FH.away.takers(env, item.date)) do once[i] = U.action(p.short, { op = "move", rule = "bin_day " .. item.date, id = item.id, person_id = p.id, only = item.date, span = "once" }, { name = item.title .. ", this time" }) end
        return U.pop(id .. "-whose", "whose job?", item.title, '<p>Who does it?</p><p>From now on, every week:</p><div class="fh-actions">' .. table.concat(names) .. "</div>"
            .. (#once > 0 and '<p>Only this time:</p><div class="fh-actions">' .. table.concat(once) .. "</div>" or "")
            .. (turns ~= "" and "<p>In turns:</p>" .. turns or ""), { class = "fh-whose" })
    end
    if item.rule ~= "todo_due" or item.owner_id or item.with then return nil end
    local round, always, once = not item.undated and (item.due or item.date) or nil, {}, {}
    local again = (item.repeats or "") ~= ""
    local function give(p, span, said)
        return U.action(p.short, { op = "move", rule = item.rule, id = item.id, person_id = p.id, only = span == "once" and round or nil, span = span ~= "once" and span or nil }, { name = item.title .. said })
    end
    for i, p in ipairs(again and H.takers_of(item.title, env) or {}) do always[i] = give(p, "every", ", from now on") end
    -- On a day on which they are away: whoever is at home.
    local free, _, gone = FH.away.takers(env, round)
    local named = H.does_it(item.title, env)
    if not (named and gone and gone[named.id]) then free = H.takers_of(item.title, env, free) end
    for i, p in ipairs(free) do once[i] = give(p, again and "once" or nil, again and ", this time" or "") end
    if #once == 0 then return nil end
    local all = U.action("All of us", { op = "move", rule = item.rule, id = item.id, with = H.ALL_OF_US, span = again and "every" or nil }, { name = item.title })
    if again then always[#always + 1] = all else once[#once + 1] = all end
    local function group(buttons) return '<div class="fh-actions">' .. table.concat(buttons) .. "</div>" end
    local turns = again and H.turns_html(item, env, id) or ""
    turns = turns ~= "" and ("<p>In turns:</p>" .. turns) or ""
    return U.pop(id .. "-whose", "whose job?", item.title, "<p>Who does it?</p>"
        .. (again and ("<p>From now on:</p>" .. group(always) .. "<p>Only this time:</p>") or "") .. group(once) .. turns, { class = "fh-whose" })
end

-- One dated row. scope: "up" (Coming up), "due" (Needs attention), "today" or
-- "tomorrow" (a day of its own, so the date is left out) or "week".
-- "not ticked yesterday", of what comes every day: no more than that, for today's is there by now.
function H.missed_text(item, today)
    local ago = D.diff(item.missed, today)
    if item.missed_by then return item.missed_by .. "'s turn on " .. D.short(item.missed, today) .. " is not ticked" end
    return "not ticked " .. (ago == 1 and "yesterday" or ago > 7 and "on " .. D.short(item.missed, today) or "last " .. D.short(item.missed):match("^%a+"))
end

-- What is let go a day after it was missed, on that day: it may still be ticked, and is nothing to be red about.
function H.barely_late(item) return item.late == 1 and item.let_go == true end

-- "Please bring: rain jacket, a snack and a drink", from the description of what is on: she looks for it on her way out,
-- and not on the page of the entry. nil when it says nothing of the kind.
H.BRING_MAX = 160
function H.bring_text(text)
    if type(text) ~= "string" or text == "" then return nil end
    local bring = FH.capture.bring_in(text)
    if not bring then return nil end
    local out = bring[1] .. " " .. table.concat(bring, ", ", 2)
    if #out <= H.BRING_MAX then return out end
    return (out:sub(1, H.BRING_MAX - 3):gsub("[\194-\244][\128-\191]*$", ""):gsub("[%s,]+%S*$", "")) .. "…"
end

function H.item_html(item, env, scope)
    scope = scope or "up"
    local by_day = scope ~= "up" and scope ~= "due"
    local can = env and env.can_write and not item.projected
    -- Today's is done, and nobody waters tomorrow's plants today.
    local ahead = item.days > 0 and H.DAILY[item.repeats or ""] and item.done_on == (env and env.today)
    local meta, today = {}, env and env.today
    local label = item.reason or (not QUIET_LABEL[item.rule] and item.label) or nil
    if by_day then
        if label then meta[#meta + 1] = "<span>" .. esc(label) .. "</span>" end
        if item.late and item.unticked then
            meta[#meta + 1] = '<span class="fh-due">not ticked since ' .. esc(D.short(item.due or item.date, today)) .. "</span>"
        elseif H.barely_late(item) then
            meta[#meta + 1] = '<span class="fh-due">not ticked yesterday</span>'
        elseif item.late and not item.since then
            meta[#meta + 1] = '<span class="fh-due fh-due--overdue">' .. esc(item.late == 1 and "1 day late" or (item.late .. " days late")) .. "</span>"
        end
    else
        if item.rule ~= "person_birthday" then meta[#meta + 1] = '<span class="fh-chip">' .. esc(item.chip) .. "</span>" end
    end
    if item.since then meta[#meta + 1] = '<span class="fh-due">not ticked since ' .. esc(D.short(item.since, today)) .. "</span>" end
    if item.part then meta[#meta + 1] = "<span>" .. esc(item.part) .. "</span>" end
    -- A day is listed by person, so the name stands above the row already.
    -- In a week gone by: the car that still has no inspection.
    local rule = scope == "week" and today and item.date < today and item.rule ~= "todo_due" and FH.rules.get(item.rule)
    if rule and rule.attention and not rule.recurring and not rule.overview_only then meta[#meta + 1] = '<span class="fh-due fh-due--overdue">still open</span>' end
    -- On Today the round of tomorrow need not ask what the one above it asks.
    local whose = (scope == "up" and (item.rule == "todo_due" or item.rule == "bin_day") or by_day and not (item.projected and scope ~= "week")) and H.whose_html(item, env, domid(scope, item)) or nil
    if not by_day and not whose and (item.owner_label or item.rule == "todo_due" and not item.owner_id and not item.with) then
        meta[#meta + 1] = "<span>" .. esc(item.rule == "todo_due" and not item.owner_id and "nobody yet" or item.owner_label) .. "</span>"
    end
    -- Somebody has the round of whoever takes turns with them.
    local covers = item.usually and item.usually ~= "Everyone" and ((item.with or "") == "" or item.with:find(FH.rules.TURNS, 1, true) == 1)
    if item.with or covers then meta[#meta + 1] = "<span>" .. esc(covers and ("instead of " .. first_word(item.usually) .. " this time") or H.goes_text(item)) .. "</span>" end
    -- She has the Tuesdays, and Theo the Fridays.
    if item.shares and not item.with and not covers and item.owner_id then
        local others, own = {}, env and H.person_in(env, item.owner_id)
        for name in item.shares:gmatch("[^,]+") do if own and FH.util.trim(name) ~= own.short then others[#others + 1] = FH.util.trim(name) end end
        if #others > 0 then meta[#meta + 1] = "<span>" .. esc("in turns with " .. table.concat(others, ", ")) .. "</span>" end
    end
    local names, alone = H.who_goes(item, env)
    if alone and not (names and env.can_write) then
        meta[#meta + 1] = '<span class="fh-due fh-due--soon">nobody with ' .. esc(alone.short) .. " yet</span>"
    elseif names and env.can_write and (alone or by_day) then
        local again = (item.repeats or "") ~= ""
        local function choices(once)
            local buttons = {}
            for _, one in ipairs(names) do
                if once and not one.always then one.op.only, one.op.span = item.first or item.date, nil end
                if not (once and one.always) then buttons[#buttons + 1] = U.action(one.label, one.op, { name = item.title .. (again and (once and ", this time" or ", from now on") or "") }) end
            end
            return '<div class="fh-actions">' .. table.concat(buttons) .. "</div>"
        end
        -- What repeats is often settled between the parents: asked in a lower voice.
        local body = "<p>" .. (alone and "Who goes along?" or "Who goes?") .. "</p>"
            .. (again and ("<p>From now on:</p>" .. choices() .. "<p>Only this time:</p>") or "") .. choices(again)
        local turns = alone and again and H.turns_html(item, env, domid(scope, item) .. "-goes") or ""
        if turns ~= "" then body = body .. "<p>In turns:</p>" .. turns end
        meta[#meta + 1] = U.pop(domid(scope, item) .. "-goes", alone and ((again or item.usual) and ("who takes " .. alone.short .. "?") or ("nobody with " .. alone.short .. " yet")) or "who goes?",
            item.title, body, { class = alone and not again and not item.usual and "fh-due fh-due--soon" or "fh-whose" })
    end
    if whose then meta[#meta + 1] = whose end
    if by_day and item.time_to then table.insert(meta, 1, "<span>" .. esc(H.until_text(item.time, item.time_to)) .. "</span>") end
    -- Where it is and who is wanted elsewhere: under the title, with the whole width of a phone.
    local below = {}
    for i, clash in ipairs(item.clashes or {}) do below[i] = '<span class="fh-clash"><span class="fh-due fh-due--soon">' .. esc(clash) .. "</span></span>" end
    if item.may_be_away then below[#below + 1] = '<span class="fh-clash fh-muted">' .. esc(item.may_be_away) .. "</span>" end
    if scope == "today" or scope == "tomorrow" then
        local bring = H.bring_text(item.text)
        if bring then table.insert(below, 1, '<span class="fh-clash fh-muted">' .. esc(bring) .. "</span>") end
        if item.location then table.insert(below, 1, '<span class="fh-clash fh-muted">' .. esc(item.location) .. "</span>") end
    end
    if item.note then meta[#meta + 1] = "<span>" .. esc(item.note) .. "</span>" end
    if item.rule == "person_birthday" and scope ~= "week" then
        -- "Sandra Example, Paul's mother".
        local whose_who = env and FH.kin.outside(env, item.id)
        if whose_who then table.insert(meta, 1, "<span>" .. esc(whose_who) .. "</span>") end
        local gifts = FH.asks.gifts_html(item, env)
        if gifts ~= "" then meta[#meta + 1] = gifts end
    end
    local again = item.rule == "bin_day" and by_day and item.date and H.repeats_label("weekly", item.date) or item.also_days and weekdays_text(item) .. (item.school_days and " in term time" or "") or item.rule ~= "person_birthday" and (item.repeats ~= "yearly" or item.carrier == "todo") and H.repeats_label(item.repeats, item.round or item.date, item.school_days)
        or item.usual and (item.usual == D.short(item.date):match("^%a+") .. (item.time and (" " .. item.time) or "") and (item.instead and "instead of " .. item.instead or "changed this time") or "usually " .. item.usual .. (item.instead and ", instead of " .. item.instead or ""))
    -- A chore that is on another day this once.
    if again and item.rule == "todo_due" and item.due and item.round and not H.DAILY[item.repeats] and item.due ~= item.round then
        again = item.repeats == "weekly" and "usually " .. again or again .. ", this time not " .. D.short(item.round, today)
    end
    -- Monday goes on, or has its last one another day.
    if again and H.is_last(item) and not item.stands_for then again = again .. (item.also_days and ", the last " .. D.short(item.round or item.date):match("^%a+") or ", for the last time") end
    if again and not H.is_last(item) and H.stops(item, today) then again = again .. ", " .. H.stops(item, today) end
    -- The round before a change says what comes next.
    if again and item.goes_on and not D.next_round(item.round or item.date, item.repeats, D.add(item.date, 1), nil, item.until_day) then
        local on = item.goes_on
        local other = (item.repeats == "weekly" or item.repeats == "biweekly") and D.weekday(on.from) ~= D.weekday(item.date) and D.short(on.from, today) or nil
        if other then again = again .. ", " .. other:match("^%a+") .. " from " .. other:match("^%a+ (.+)$") .. ((on.time or "") ~= (item.time or "") and on.time and " at " .. on.time or "")
        -- (Not when it goes on as it was.)
        elseif not (on.like and on.like == item.like and (on.time or "") == (item.time or "") and D.weekday(on.from) == D.weekday(item.date)) then again = again .. ", from " .. D.short(on.from, today) .. ((on.time or "") ~= (item.time or "") and on.time and " at " .. on.time or on.from and D.weekday(on.from) == D.weekday(item.date) and " changed" or " on") .. "" end
    end
    -- One day of what comes every day is not "every day, for the last time" of whoever has it.
    if item.instead and not item.usual then again = (again and not H.is_last(item) and again .. ", " or "") .. "instead of " .. item.instead end
    -- It is not gone, and comes back on its own.
    local paused = again and not by_day and scope ~= "week" and H.paused(item, env)
    if paused then again = again .. ", paused until " .. D.short(paused.on, today) end
    if again then meta[#meta + 1] = "<span>" .. esc(again) .. "</span>" end
    if item.missed then meta[#meta + 1] = "<span>" .. esc(H.missed_text(item, today)) .. "</span>" end
    if not by_day then
        local when = D.short(item.date, today) .. (item.last and (" to " .. D.short(item.last, today)) or "")
            .. (item.time and (", " .. item.time .. (item.time_to and ("–" .. item.time_to) or "")) or "")
        meta[#meta + 1] = '<time datetime="' .. item.date .. '">' .. esc((label and (label .. " ") or "") .. when) .. "</time>"
        meta[#meta + 1] = H.due_badge(item.days)
    end
    if scope ~= "week" then meta[#meta + 1] = FH.away.link(env, item, scope) end
    local clock = by_day and item.time and ('<span class="fh-clock">' .. esc(item.time) .. "</span> ") or ""
    local actions = H.item_actions(item, env, scope)
    local opens = actions ~= "" and scope ~= "due"
    -- "Every 2 weeks" beside a name of some length leaves no room for either on a phone.
    local wide = again and #again + #tostring(item.title) > 26 or whose or item.usual or item.with or item.late or alone or item.time_to or label
    return '<li class="fh-item' .. (by_day and wide and " fh-item--wide" or "") .. (item.late and not H.barely_late(item) and " fh-item--late" or "") .. (scope == "up" and " fh-item--stack" or "")
        .. '" data-key="' .. attr(item.key)
        .. '" data-days="' .. item.days .. (scope == "today" and item.rule == "event_date" and H.over_at(item) and ('" data-over="' .. H.over_at(item)) or "") .. '">'
        .. (can and item.rule == "todo_due" and not ahead and U.tick(done_op(item), item.title) or "")
        .. (can and by_day and item.rule == "bin_day" and item.days >= 0 and item.days < 7
            and U.tick({ op = "bins", id = item.id, date = item.date, done = true }, item.title) or "")
        .. ((scope == "today" or scope == "tomorrow") and env and env.can_write and item.rule == "todo_due" and (ahead or item.projected) and '<span class="fh-tick fh-tick--ahead" aria-hidden="true"><span></span></span>' or "")
        .. (scope == "week" and env and env.can_write and (item.rule == "todo_due" and (ahead or item.projected) or item.rule == "bin_day" and item.days >= 7)
            and U.action("Not yet", { op = "not_yet", rule = item.rule, id = item.id, date = item.date }, { class = "fh-tick fh-tick--later", name = item.title, html = '<span aria-hidden="true"></span>' }) or "")
        .. '<span class="fh-item__main">' .. clock .. (opens and H.name_link(item.url, item.title, domid(scope, item)) or link(item.url, item.title)) .. FH.memories.photo_link(env, item) .. table.concat(below) .. "</span>"
        .. (#meta > 0 and ('<span class="fh-item__meta">' .. table.concat(meta) .. "</span>") or "")
        .. (actions ~= "" and ('<span class="fh-item__actions">' .. actions .. "</span>") or "") .. "</li>"
end

-- The blocks of one day, a heading per person. Shared with the Week page.
function H.day_html(items, env, scope, person)
    local out = {}
    local me, mine = env.me and env.me.id, false
    -- What is yours and has no day yet, by name: nobody misses what somebody gave them.
    local waiting, names = scope == "today" and me and (not person or person == me) and env.undated or {}, {}
    for i, row in ipairs(waiting) do if i < 4 then names[i] = '<a href="#someday">' .. esc(row.name) .. "</a>" end end
    if #waiting > 3 then names[3] = '<a href="#someday">' .. (#waiting - 2) .. " more</a>" end
    waiting = #names > 0 and '<p class="fh-muted fh-undated">No date yet: ' .. table.concat(names, ", ") .. "</p>" or ""
    for _, g in ipairs(H.by_person(items, env.people, person, me)) do
        local rows = {}
        for _, item in ipairs(g.items) do rows[#rows + 1] = H.item_html(item, env, scope) end
        out[#out + 1] = '<div class="fh-who" data-who="' .. (g.id and int(g.id) or "all") .. '"><h4 class="fh-who__name">'
            .. (g.emoji and ('<span aria-hidden="true">' .. esc(g.emoji) .. "</span> ") or "") .. esc(g.name) .. (g.id and g.id == me and " (you)" or "") .. "</h4>"
            .. list(rows) .. (g.id == me and me and waiting or "") .. "</div>"
        mine = mine or g.id == me
    end
    if scope == "today" and me and not mine and #out > 0 and (not person or person == me) then
        table.insert(out, 1, '<div class="fh-who" data-who="' .. int(me) .. '"><h4 class="fh-who__name">'
            .. (env.me.emoji and ('<span aria-hidden="true">' .. esc(env.me.emoji) .. "</span> ") or "") .. esc(env.me.short)
            .. ' (you)</h4><p class="fh-muted">Nothing for you today.</p>' .. waiting .. "</div>")
    end
    return table.concat(out)
end

local function row_li(row, chip, actions)
    return '<li class="fh-item" data-key="' .. attr((row.entity_type or "item") .. ":" .. int(row.id)) .. '">'
        .. '<span class="fh-item__main">' .. link(url_of(row), row.name ~= "" and row.name or "(unnamed)") .. "</span>"
        .. '<span class="fh-item__meta"><span class="fh-chip">' .. esc(chip) .. "</span></span>"
        .. (actions and ('<span class="fh-item__actions">' .. actions .. "</span>") or "") .. "</li>"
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

H.section_error, H.truncation = section_error, truncation

local function quick_add_links(tax, keys)
    local out = {}
    for _, key in ipairs(keys) do
        local spec = FH.carrier[key]
        local id = FH.core.carrier_id(tax, key)
        if spec and id then
            local name = spec.name:lower():gsub("^id ", "ID ")
            -- A photo has no more details than the form of the Memories page asks for.
            local url = key == "photo" and FH.memories.PATH .. "#memory-photos" or FH.core.new_url(spec, id)
            out[#out + 1] = '<li>' .. link(url, "Add " .. name, "fh-btn") .. "</li>"
        end
    end
    return out
end

local QUICK_ADD = {
    "trip", "project", "visit_log", "recipe", "checklist", "contract", "receipt", "id_document",
    "medical_record", "photo", "person", "institution", "vehicle",
}

local function month_title(ym)
    local y, mo = ym:match("^(%d%d%d%d)-(%d%d)$")
    return D.MONTH_NAMES[tonumber(mo)] .. " " .. y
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
        link(H.hub_url(path, m.person, D.shift_month(ym, -1)) .. "#month", "Previous month", "fh-btn"),
        link(H.hub_url(path, m.person, D.shift_month(ym, 1)) .. "#month", "Next month", "fh-btn"),
    }
    if ym ~= D.ym(m.today) then
        nav[#nav + 1] = link(H.hub_url(path, m.person, nil) .. "#month", "This month", "fh-btn")
    end
    return '<div class="fh-actions" role="group" aria-label="Choose a month">' .. table.concat(nav) .. "</div>"
        .. '<table class="fh-month" data-month="' .. ym .. '"><caption>' .. esc(month_title(ym)) .. "</caption>"
        .. "<thead><tr>" .. table.concat(heads) .. "</tr></thead><tbody>" .. table.concat(rows) .. "</tbody></table>"
end

-- The person chips: real links, so the choice lives in the URL and works with
-- no JavaScript. aria-current marks the chosen one.
function H.person_chips(m, path, people)
    local chips = {}
    local function chip(label, url, on)
        chips[#chips + 1] = '<li>' .. '<a class="fh-btn" href="' .. attr(url) .. '"'
            .. (on and ' aria-current="true"' or "") .. ">" .. esc(label)
            .. (on and ' <span class="fh-sr-only">(selected)</span>' or "") .. "</a></li>"
    end
    chip("Everyone", H.hub_url(path, nil, m.month ~= D.ym(m.today) and m.month or nil), m.person == nil)
    for _, p in ipairs(people) do
        chip(p.short, H.hub_url(path, p.id, m.month ~= D.ym(m.today) and m.month or nil), m.person == p.id)
    end
    return '<nav class="fh-people-filter" aria-label="Filter by person"><ul role="list">' .. table.concat(chips) .. "</ul></nav>"
end

local BUCKET_TITLES = {
    { "today", "Today" }, { "this_week", "This week" }, { "this_month", "This month" }, { "later", "Later" },
}

-- What was ticked off, with who did it; a tap on the tick opens it again. Shared with the
-- Week page. nil when there is nothing.
function H.untick(row, env)
    local meta = meta_of(row)
    local ok, before = pcall(mah.json.decode, meta.done_undo or "")
    local at = ok and type(before) == "table" and before.at or nil
    if not env.can_write or not at and meta.status ~= "done" then return '<span class="fh-done" aria-hidden="true">&#10003;</span>' end
    return U.action("Open again", { op = "undone", id = row.id, at = at }, { class = "fh-tick", name = row.name or "", html = '<span aria-hidden="true"></span>' })
end

function H.done_list(rows, env, owners)
    local items = {}
    for _, row in ipairs(rows) do
        local meta = meta_of(row)
        local name, by = row.name ~= "" and row.name or "(unnamed)", meta.done_by
        local owner = owners[row.ownerId]
        by = type(by) == "string" and by ~= "" and by or nil
        -- Whose it was: of what comes back that is written with its round, for the row is somebody else's by now.
        local round = (meta.repeats or "") ~= "" and FH.rules.rounds(meta)[1] or nil
        local whose = round and round.done == iso_day(meta.done_on) and round.who or not round and owner and owner.kind == "persons" and owner.name or nil
        if not whose then
            whose = by or owner and owner.name or nil
            by = nil
        end
        for _, p in ipairs(env.people) do
            if p.name == by then by = p.short end
            if p.name == whose then whose = p.short end
        end
        local facts = {}
        if whose then facts[1] = esc(by and by ~= whose and whose .. ", ticked by " .. by or whose) end
        items[#items + 1] = '<li class="fh-item fh-item--ticked" data-key="done:' .. int(row.id) .. '">' .. H.untick(row, env)
            .. '<span class="fh-item__main">' .. link(url_of(row), name) .. "</span>"
            .. '<span class="fh-item__meta">' .. table.concat(facts, ", ") .. "</span></li>"
    end
    return #items > 0 and list(items) or nil, #items
end

-- What was done in the week from `monday`, each at the day it was due, or, when that is in
-- another week, the day it was done: { row, date, done, who, latest }.
function H.done_rounds(rows, owners, monday)
    local out, stop = {}, D.add(monday, 7)
    local function at(iso) return iso and D.parse(iso) and iso >= monday and iso < stop and iso or nil end
    for _, row in ipairs(rows) do
        local meta, owner = meta_of(row), owners[row.ownerId]
        local done_on, by = iso_day(meta.done_on), type(meta.done_by) == "string" and meta.done_by ~= "" and meta.done_by or nil
        local rounds = (meta.repeats or "") ~= "" and FH.rules.rounds(meta) or {}
        -- Ticked for the last time, or before rounds were kept.
        if done_on and (not rounds[1] or rounds[1].done < done_on) then
            table.insert(rounds, 1, { due = meta.status == "done" and iso_day(meta.due) or done_on, done = done_on, who = owner and owner.kind == "persons" and owner.name or by })
        end
        for i, one in ipairs(rounds) do
            local date = at(one.due) or at(one.done)
            if date then out[#out + 1] = { row = row, date = date, done = one.done, who = one.who, by = i == 1 and by or nil, latest = i == 1 } end
        end
    end
    table.sort(out, function(a, b) return a.date .. a.done .. int(a.row.id) < b.date .. b.done .. int(b.row.id) end)
    return out
end

-- "Removed: Swimming, every Tue · Put it back", under Today and the week until the next day is over.
-- What was stopped is no news in the weeks after the next one (`later`).
function H.removed_html(env, later)
    local p, out = type(env.ctx) == "table" and type(env.ctx.principal) == "table" and env.ctx.principal or {}, {}
    -- An account that sees only a part of the hub does not read here what the others had.
    if not env.can_write or U.positive_int(p.scopeGroupId) then return "" end
    for _, one in ipairs(FH.actions.removed(env.today)) do
        if not (later and one.stopped) then out[#out + 1] = "<li><span>" .. (one.stopped and "Stopped: " or "Removed: ") .. esc(one.text) .. "</span> " .. U.action(one.stopped and "Let it go on" or "Put it back", { op = "bring_back", key = one.key }, { name = one.text, class = "fh-link" }) .. "</li>" end
    end
    return #out > 0 and '<ul class="fh-removed fh-muted" role="list">' .. table.concat(out) .. "</ul>" or ""
end

-- What was skipped today and may take place after all, folded away like what is done: "Skipped today (1)".
function H.skipped_html(m, data, env)
    local out = {}
    for _, off in ipairs(H.called_off(data, m.today, D.add(m.today, 1), env.people)) do
        if not m.person or off.who == m.person or H.concerns(off.who, m.person, m.owners) then
            local whose, name = off.who and H.person_in(env, off.who), off.row.name or ""
            -- The same words as on the Week page, with the way out of a pause.
            local until_text, back = FH.week.pause_html(off, off.date, { off.date }, env, data)
            out[#out + 1] = '<li class="fh-item fh-item--off"><span class="fh-item__main"><s>' .. esc(name) .. '</s></span><span class="fh-item__meta">' .. (whose and "<span>" .. esc(whose.short) .. "</span>" or "")
                .. (until_text and "<span>" .. esc(until_text) .. "</span>" or "") .. back .. "</span></li>"
        end
    end
    return #out > 0 and '<details class="fh-reveal" id="skipped-today"><summary class="fh-link">Skipped today (' .. #out .. ")</summary>" .. list(out) .. "</details>" or ""
end

-- After the flu three weeks of chores are late, and what matters is somewhere between them: one tap, and each comes again on
-- its next day. What is to be paid, and what is to be done once, stays.
local MANY_LATE = 3
local function fresh_start(items, m, env)
    local ids = {}
    for _, item in ipairs(env.can_write and items or {}) do
        if item.rule == "todo_due" and item.late and (item.repeats or "") ~= "" and not H.barely_late(item) and not FH.capture.has_its_day(item.title)
            and (not m.person or H.concerns(item.owner_id, m.person, m.owners)) then ids[#ids + 1] = int(item.id) end
    end
    if #ids <= MANY_LATE then return "" end
    return '<div class="fh-notice fh-fresh"><p>' .. #ids .. " chores that repeat are late.</p>" .. U.action("Let them go until their next day", { op = "fresh_start", ids = ids }) .. "</div>"
end

local EVERY_DAY = { daily = true, weekdays = true }

-- Today and tomorrow, by person, with tonight's dinner on top.
function H.today_html(m, data, env)
    local err = section_error(data, { "persons", "events", "todos", "trips", "residences" }) or ""
    local cols = {}
    -- Read by the rows below: who is somewhere else at that time.
    env.agenda, env.day_items = H.spread(m.days, env.people), m.days
    -- What is nobody's yet first: somebody has to decide. Your own stand in your day by name.
    local own, open, theirs = {}, {}, {}
    for _, row in ipairs(m.todos_undated) do
        local into = env.me and row.ownerId == env.me.id and own or H.concerns(row.ownerId, env.me and env.me.id or 0, m.owners) and open or theirs
        into[#into + 1] = row
    end
    env.undated, m.todos_undated = own, {}
    for _, rows in ipairs({ open, own, theirs }) do for _, row in ipairs(rows) do m.todos_undated[#m.todos_undated + 1] = row end end
    for i, day in ipairs({ { "today", "" }, { "tomorrow", "Tomorrow, " } }) do
        local date = D.add(m.today, i - 1)
        local mine = {}
        -- What was said today already, and comes every day, is one line tomorrow.
        local daily, said, again = {}, {}, ""
        for _, item in ipairs(m.days) do
            if item.date == date then mine[#mine + 1] = item end
            if i == 2 and item.date == date and item.rule == "todo_due" and EVERY_DAY[item.repeats or ""] and not (item.with or item.instead or item.usual or item.usually or item.clashes or item.may_be_away) then daily[#daily + 1] = item end
        end
        if #daily > 2 then
            local rest = {}
            for _, item in ipairs(mine) do if not FH.util.contains(daily, item) then rest[#rest + 1] = item end end
            for _, item in ipairs(daily) do if not FH.util.contains(said, item.title) then said[#said + 1] = item.title end end
            local names = #said > 4 and table.concat(said, ", ", 1, 3) .. " and " .. (#said - 3) .. " more" or FH.shopping.names(said)
            again = '<details class="fh-reveal fh-again-daily" id="daily-tomorrow"><summary class="fh-link">Every day: ' .. esc(names) .. "</summary>" .. H.day_html(daily, env, day[1], m.person) .. "</details>"
            mine = rest
        end
        -- On holiday nobody hoovers at home: what was late before waits in one line. What Helga has meanwhile is hers.
        local _, all_gone = FH.away.gone(env, i == 1 and date or nil)
        if all_gone then
            local wait, rest = {}, {}
            for _, item in ipairs(mine) do
                local whose = H.person_in(env, item.owner_id)
                local waits = item.rule == "todo_due" and item.late and not (whose and not whose.home) and not FH.capture.has_its_day(item.title)
                table.insert(waits and wait or rest, item)
            end
            if #wait > 2 then
                again = '<details class="fh-reveal" id="late-meanwhile"><summary class="fh-link">' .. #wait .. " late things wait until you are back</summary>" .. H.day_html(wait, env, day[1], m.person) .. "</details>"
                mine = rest
            end
        end
        local dinner, list_html = FH.week.dinner_html(env, date), H.day_html(mine, env, day[1], m.person)
        local done, count = nil, 0
        if i == 1 then
            local rows = {}
            for _, row in ipairs(data.done_today and data.done_today.items or {}) do
                if not m.person or row.ownerId == m.person or H.concerns(row.ownerId, m.person, m.owners) then rows[#rows + 1] = row end
            end
            done, count = H.done_list(rows, env, m.owners)
        end
        -- On a phone the strip can be two screens down: a line leads there.
        local back, jump = "", ""
        if i == 1 then back, jump = FH.memories.hub_section(env, m.person) end
        cols[#cols + 1] = '<div data-day="' .. day[1] .. '">' .. subheading(day[2] .. D.long(date)) .. (#mine > 3 and jump or "") .. dinner .. (i == 1 and fresh_start(mine, m, env) or "")
            .. (list_html ~= "" and list_html or again == "" and '<p class="fh-muted">Nothing planned.</p>' or "") .. again
            .. (done and ('<details class="fh-reveal" id="done-today"><summary class="fh-link">Done today (' .. count .. ")</summary>" .. done .. "</details>") or "")
            .. (i == 1 and H.skipped_html(m, data, env) or "") .. back .. (i == 1 and not m.person and FH.kin.today_html(env) or "") .. "</div>"
    end
    local ask = ""
    local names = {}
    for _, p in ipairs(env.people) do if p.home then names[#names + 1] = U.action(p.short, { op = "me", person_id = p.id }) end end
    -- With nobody to choose, who lives here is asked first (43-kin-questions).
    if not env.me_known and env.can_write and not m.person and #names > 0 then
        names[#names + 1] = U.action("None of them", { op = "me" })
        ask = '<div class="fh-actions fh-ask" role="group" aria-label="Who are you?"><p>Who are you? Your own day then comes first.</p>' .. table.concat(names) .. "</div>"
    end
    return section("today", "Today", err .. (m.person and "" or FH.read.waiting_html(env)) .. ask .. '<div class="fh-days" data-fh-watch="60">' .. table.concat(cols) .. "</div>" .. H.removed_html(env))
end

-- Open to-dos nobody has put on a day yet.
local function undated_html(m, data, env)
    local items = {}
    for i, row in ipairs(m.todos_undated) do
        if i > H.LIST_SHOWN then break end
        local item = H.make_item(FH.rules.get("todo_due"), row, m.today, 0, m.owners)
        item.due, item.undated = nil, true
        local actions = H.item_actions(item, env, "someday")
        items[#items + 1] = '<li class="fh-item" data-key="' .. attr(item.key) .. '">'
            .. (env.can_write and U.tick(done_op(item), item.title) or "")
            .. '<span class="fh-item__main">' .. (actions ~= "" and H.name_link(item.url, item.title, domid("someday", item)) or link(item.url, item.title)) .. FH.memories.photo_link(env, item) .. "</span>"
            .. '<span class="fh-item__meta">' .. (H.whose_html(item, env, domid("someday", item)) or esc(item.owner_label or item.with or "nobody yet")) .. "</span>"
            .. (actions ~= "" and ('<span class="fh-item__actions">' .. actions .. "</span>") or "") .. "</li>"
    end
    local err = section_error(data, { "todos_undated" })
    if #items == 0 and not err then return nil end
    local more = #m.todos_undated > H.LIST_SHOWN and ('<p class="fh-muted">Showing the first ' .. H.LIST_SHOWN .. " of "
        .. #m.todos_undated .. ". " .. link(FH.core.mrql_url(data.todos_undated.query), "Show all") .. "</p>") or ""
    return section("someday", "To do, no date yet", (err or "") .. list(items) .. more)
end

-- The hub from top to bottom: what needs doing today first, what is only looked
-- up now and then behind its heading at the end.
-- Each entry is one full-width section or a pair of columns, which a phone shows
-- one after the other.
H.ORDER = {
    { "today" },
    { { "needs-attention", "shopping", "someday" }, { "coming-up", "pinned" } },
    { { "inbox", "people", "recent", "shared" }, { "quick-add", "household" } },
    { "browse" },
}

local PER = { monthly = " a month", quarterly = " a quarter", yearly = " a year" }

function H.sections(tax, m, data, opts, env)
    local sec = {}
    local path = opts.path

    -- Coming up ----------------------------------------------------------------
    local parts = {}
    local err = section_error(data, { "persons", "events", "trips", "contracts", "vehicles", "projects",
        "id_documents", "receipts", "itineraries", "visit_logs", "todos" })
    if err then parts[#parts + 1] = err end
    local shown, routines = 0, nil
    for _, b in ipairs(BUCKET_TITLES) do
        local items = {}
        for _, item in ipairs(m.buckets[b[1]]) do
            -- The hub shows today and tomorrow above, in full.
            local routine = opts.mode == "hub" and item.days > 1 and H.ROUTINE[item.repeats or ""]
            routines = routines or routine
            if opts.mode ~= "hub" or item.days > 1 and not routine then
                items[#items + 1] = H.item_html(item, env, "up")
                shown = shown + 1
            end
        end
        if #items > 0 then
            parts[#parts + 1] = '<div data-bucket="' .. b[1] .. '">' .. subheading(b[2]) .. list(items) .. "</div>"
        end
    end
    if routines then
        parts[#parts + 1] = '<p class="fh-muted">What comes every week is on the ' .. link(FH.week.PATH, "Week page") .. ".</p>"
    end
    if shown == 0 and not routines then
        local hint = opts.mode == "hub" and "Nothing is coming up after tomorrow. " or "Nothing is coming up. "
        hint = hint .. "Add a birthday to a person, or a date to a contract, trip or vehicle."
        local quick = quick_add_links(tax, { "person", "contract" })
        parts[#parts + 1] = '<p class="fh-muted">' .. esc(hint) .. "</p>"
            .. (#quick > 0 and ('<ul class="fh-actions" role="list">' .. table.concat(quick) .. "</ul>") or "")
    end
    parts[#parts + 1] = truncation(data, { "trips", "contracts", "vehicles", "projects", "id_documents", "receipts",
        "itineraries", "visit_logs", "todos" }, {
        todos = "to-dos", trips = "trips", contracts = "contracts", vehicles = "vehicles", projects = "projects",
        id_documents = "ID documents", receipts = "receipts", itineraries = "itineraries", visit_logs = "visit logs",
    })
    if opts.mode == "hub" then
        parts[#parts + 1] = '<p>' .. link(H.UPCOMING_PATH, "See the full 12-month list", "fh-btn") .. "</p>"
    end
    parts[#parts + 1] = '<div class="fh-monthwrap" id="month">' .. subheading("Month") .. H.grid_html(m, path) .. "</div>"
    local coming = table.concat(parts)
    local coming_section = section("coming-up", opts.mode == "hub" and "Coming up" or "Next 12 months", coming)

    if opts.mode == "upcoming" then return { coming_section } end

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
        sec.pinned = section("pinned", "Pinned", body .. list(items)
            .. (#m.pinned > H.PINNED_SHOWN and ('<p class="fh-muted">Showing the first ' .. H.PINNED_SHOWN
                .. " of " .. #m.pinned .. ".</p>") or ""), #m.pinned == 0 and not err1 and { fold = true, count = 0 } or nil)
    end

    -- Quick add ----------------------------------------------------------------
    do
        local quick = quick_add_links(tax, QUICK_ADD)
        local body = #quick > 0 and ('<ul class="fh-actions" role="list">' .. table.concat(quick) .. "</ul>")
            or '<p class="fh-muted">Quick add appears once setup has run.</p>'
        sec["quick-add"] = section("quick-add", "Add with all details", body, { fold = true })
    end

    sec["coming-up"] = coming_section
    sec.today = H.today_html(m, data, env)
    sec.someday = undated_html(m, data, env)
    sec.shopping = FH.shopping.hub_section(env)

    -- Needs attention ----------------------------------------------------------
    do
        local err2 = section_error(data, { "contracts", "vehicles", "projects", "id_documents", "visit_logs",
            "to_file_notes", "to_file_resources" })
        local parts2 = { err2 or "" }
        local items = {}
        -- A late to-do stands under Today, with whoever has to do it.
        for _, item in ipairs(m.overdue) do
            if item.rule ~= "todo_due" then items[#items + 1] = H.item_html(item, env, "due") end
        end
        if #items > 0 then
            parts2[#parts2 + 1] = '<div data-kind="overdue">' .. subheading("Overdue") .. list(items) .. "</div>"
        end
        local files = {}
        for i, row in ipairs(m.to_file) do
            if i > H.LIST_SHOWN then break end
            files[#files + 1] = row_li(row, chip_of(m, row), env.can_write
                and FH.read.file_button(env, row) .. U.action("Filed", { op = "filed", kind = row.entity_type, id = row.id }, { name = row.name }) or nil)
        end
        if #files > 0 then
            local more = #m.to_file > H.LIST_SHOWN and ('<p class="fh-muted">Showing the first ' .. H.LIST_SHOWN
                .. " of " .. #m.to_file .. ". " .. link(FH.core.mrql_url('tags = "to-file" ORDER BY created ASC'), "Show all")
                .. "</p>") or ""
            parts2[#parts2 + 1] = '<div data-kind="to-file">' .. subheading("To file") .. list(files) .. more .. "</div>"
        end
        if #m.stale_contracts > 0 then
            local stale = {}
            for i, item in ipairs(m.stale_contracts) do
                if i > H.LIST_SHOWN then break end
                stale[#stale + 1] = '<li class="fh-item" data-key="' .. attr(item.key) .. '"><span class="fh-item__main">'
                    .. link(item.url, item.title) .. '</span><span class="fh-item__actions">'
                    .. H.item_actions(item, env, "due") .. "</span></li>"
            end
            parts2[#parts2 + 1] = '<div class="fh-notice fh-notice--warn" data-kind="stale"><p><strong>Dates need updating.</strong> '
                .. #m.stale_contracts .. (#m.stale_contracts == 1 and " active contract has" or " active contracts have")
                .. " a cancel-by and a renewal date that have both passed. "
                .. (#m.stale_contracts == 1 and "It was" or "They were") .. " probably renewed.</p>" .. list(stale) .. "</div>"
        end
        local gone = FH.away.gone_html(env)
        parts2[#parts2 + 1] = gone
        if #items == 0 and #files == 0 and #m.stale_contracts == 0 and gone == "" and not err2 then
            parts2[#parts2 + 1] = '<p class="fh-muted">Nothing needs attention.</p>'
        end
        parts2[#parts2 + 1] = truncation(data, { "contracts", "vehicles", "projects", "id_documents", "visit_logs",
            "to_file_notes", "to_file_resources" }, {
            contracts = "contracts", vehicles = "vehicles", projects = "projects", id_documents = "ID documents",
            visit_logs = "visit logs", to_file_notes = "notes to file", to_file_resources = "files to file",
        })
        sec["needs-attention"] = section("needs-attention", "Needs attention", table.concat(parts2))
    end

    -- Inbox --------------------------------------------------------------------
    do
        local err3 = section_error(data, { "inbox_default", "inbox_unowned" })
        local items = {}
        for i, row in ipairs(m.inbox) do
            if i > H.LIST_SHOWN then break end
            local read = FH.read.file_button(env, row)
            items[#items + 1] = row_li(row, row.ownerId and "Uncategorized" or "No owner", read ~= "" and read or nil)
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
        all[#all + 1] = link(FH.core.mrql_url(H.unowned(tax) .. " ORDER BY created DESC"), "All files without an owner")
        body = body .. list(items) .. '<p class="fh-muted">' .. esc(table.concat(more, " ")) .. " " .. table.concat(all, " | ") .. "</p>"
        local trunc = truncation(data, { "inbox_default", "inbox_unowned" },
            { inbox_default = "uncategorized files", inbox_unowned = "files without an owner" })
        sec.inbox = section("inbox", "Inbox", body .. trunc, { fold = true, count = #m.inbox })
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
                facts[#facts + 1] = "birthday " .. D.day_month(p.next_birthday) .. " (" .. when .. ")"
            end
            local whose_who = FH.kin.outside(env, p.row.id)
            if whose_who then facts[#facts + 1] = whose_who elseif type(p.meta.role) == "string" and p.meta.role ~= "" then facts[#facts + 1] = (p.meta.role:gsub("_", " ")) end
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
        local foot = #items > 0 and '<p class="fh-actions">' .. link(FH.kin.PATH, FH.kin.can_read() and "Who belongs to whom" or "Everybody", "fh-btn") .. "</p>" or ""
        sec.people = section("people", "People", body .. list(items) .. foot, { fold = true, wide = true, count = #m.people })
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
                    if type(meta.cost) == "number" then sub[#sub + 1] = string.format("%.2f %s", meta.cost, FH.CURRENCY) .. (PER[meta.billing] or "") end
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
        sec.household = section("household", "Household", table.concat(parts5), { fold = true, wide = true })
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
        sec.shared = section("shared", "Shared publicly", body .. list(items) .. more, { fold = true, count = #m.shared })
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
        sec.recent = section("recent", "Recently added", body, { fold = true, count = #m.recent_notes + #m.recent_resources })
    end

    -- Browse -------------------------------------------------------------------
    do
        local tiles, known = {}, {}
        for _, spec in ipairs(FH.carriers) do
            local id = FH.core.carrier_id(tax, spec.key)
            if id then
                known[id] = known[id] or spec.kind == "note"
                local counts = m.counts[spec.kind]
                local n = counts and counts.ok and (counts.by_id[id] or 0) or nil
                tiles[#tiles + 1] = '<li><a class="fh-tile fh-family-' .. spec.family .. (n == 0 and " fh-tile--zero" or "") .. '" href="'
                    .. attr(FH.core.list_url(spec, id)) .. '" data-carrier="' .. spec.key .. '">'
                    .. '<span aria-hidden="true">' .. esc(spec.emoji) .. "</span> " .. esc(spec.plural)
                    .. ' <strong>' .. (n ~= nil and int(n) or "?") .. '</strong><span class="fh-sr-only"> items</span></a></li>'
            end
        end
        -- Phone numbers, passwords and whatever else is a note of no kind: the type the app gives them.
        local plain, count = nil, 0
        for id, n in pairs(m.counts.note.by_id) do if known[id] ~= true and (not plain or id < plain) then plain, count = id, n end end
        if plain then
            tiles[#tiles + 1] = '<li><a class="fh-tile" href="/notes?NoteTypeId=' .. int(plain) .. '" data-plain-notes><span aria-hidden="true">\240\159\147\157</span> Other notes <strong>' .. int(count)
                .. '</strong><span class="fh-sr-only"> items</span></a></li>'
        end
        local err8 = section_error(data, { "count_groups", "count_notes", "count_resources" })
        sec.browse = section("browse", "Browse",
            (err8 or "") .. '<ul class="fh-grid" role="list">' .. table.concat(tiles) .. "</ul>", { fold = true })
    end
    local out = {}
    for _, row in ipairs(H.ORDER) do
        if type(row[1]) == "string" then
            out[#out + 1] = sec[row[1]]
        else
            out[#out + 1] = '<div class="fh-cols">'
            for _, col in ipairs(row) do
                out[#out + 1] = "<div>"
                for _, id in ipairs(col) do out[#out + 1] = sec[id] end
                out[#out + 1] = "</div>"
            end
            out[#out + 1] = "</div>"
        end
    end
    return out
end

local positive_int, first_value = U.positive_int, U.first_value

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
    return '<details class="fh-admin" id="fh-admin"><summary>Administration</summary>' .. FH.read.admin_html()
        .. '<p class="fh-muted">Reset rewrites the bundled templates, styles and section layouts over any edits you made to them.</p>'
        .. '<p><label><input type="checkbox" id="fh-reset-schemas"> also reset field schemas (and saved queries)</label></p>'
        .. '<p><button type="button" class="fh-btn" id="fh-reset" data-url="/v1/plugins/' .. FH.NAME .. '/api/reset">'
        .. "Reset templates</button> "
        .. '<span id="fh-reset-status" role="status" aria-live="polite" class="fh-muted"></span></p></details>'
        .. H.reset_script()
end

-- Leaves the trips and events of a page for whoever asks when nobody is at home (FH.away.no_dinner).
function H.leave_away(env, data)
    if not data.trips or data.trips.err or not data.events or data.events.err then return end
    env.away_rows, env.away_data = {}, data.todos and not data.todos.err and data or nil
    for _, key in ipairs({ "trips", "events" }) do for _, row in ipairs(data[key].items or {}) do table.insert(env.away_rows, row) end end
end

-- The live part of the index (mode "hub") and upcoming pages. env: see FH.ui.page.
function H.body(env, mode)
    local tax, today, query = env.tax, env.today, env.query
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
    H.leave_away(env, data)
    local m = H.model(tax, today, data, { person = person, month = month, ahead = opts.ahead })

    -- On the hub her own day comes first; the filter is for a look at one of the others.
    local chips, parts = H.person_chips(m, path, env.people), {}
    if mode ~= "hub" then parts[1] = chips end
    if person then
        local owner = m.owners[person]
        parts[#parts + 1] = '<p class="fh-muted">Showing what concerns ' .. esc(owner and owner.name or "this person")
            .. ", and what belongs to everyone. " .. link(H.hub_url(path, nil, month ~= D.ym(today) and month or nil), "Show everyone") .. "."
            .. ((not env.me or env.me.id ~= person) and FH.actions.me_key(env.ctx) and env.can_write
                and H.person_in(env, person) and (" " .. U.action("This is me", { op = "me", person_id = person }, { class = "fh-link" })) or "") .. "</p>"
    end
    for i, html in ipairs(H.sections(tax, m, data, opts, env)) do
        parts[#parts + 1] = html
        if i == 1 and mode == "hub" then parts[#parts + 1] = chips end
    end
    return table.concat(parts)
end

-- ---------------------------------------------------------------------------
-- 5. Register
-- ---------------------------------------------------------------------------

U.PAGES[#U.PAGES + 1] = { key = "upcoming", path = H.UPCOMING_PATH, label = "Upcoming", order = 90 }

-- The compact navigation block for the global sidebar. It reads kv only.
function H.sidebar_html()
    FH.begin()
    local tax = FH.core.taxonomy()
    local links = { { H.PATH, "Family hub" } }
    if tax then
        for _, p in ipairs(U.pages()) do
            if p.key ~= "hub" then links[#links + 1] = { p.path, p.label } end
        end
        for _, key in ipairs({ "contract", "recipe", "id_document" }) do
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
    mah.page("index", function(ctx)
        return U.page(ctx, { key = "hub", capture = true, body = function(env) return H.body(env, "hub") end,
            after = function(env) return H.admin_footer(env.is_admin) .. (env.can_write and FH.memories.photos_dialog(env) or "") end })
    end, {
        title = "Family hub", description = "What is coming up, what needs attention, and who and what you have.",
        menu = true, order = 0, hide_sidebar = true,
    })
    mah.page("upcoming", function(ctx)
        return U.page(ctx, { key = "upcoming", body = function(env) return H.body(env, "upcoming") end })
    end, {
        title = "Upcoming", description = "Everything dated in the next 12 months.",
        menu = false, parent = "index", hide_sidebar = true,
    })
    mah.inject("sidebar_top", function() return H.sidebar_html() end, { max_wait = 0.25 })
end
