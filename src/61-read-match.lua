-- What of a letter is in the hub already: one rule for an addition, a change, a move and a "called off" alike. It is looked
-- up whenever a reading is shown or saved, and never kept in one. No writes here.
--
--   FH.read.known(env, entries)              what is in the hub around these entries, with few queries for all of them
--   FH.read.match(entry, day, known, env)    what on that day is the same: { sure, likely, others, done }
--   FH.read.match_paper(entry, known, env)   the same for a contact, a contract, an ID and a recipe: { sure, likely }, rows
--   FH.read.shift_on(entry, day, known, env) the shift somebody has on that day: { item, same }

local R = FH.read
local D, U, H, A, C, K, W = FH.dates, FH.ui, FH.hub, FH.actions, FH.capture, FH.asks, FH.week
local trim, contains = FH.util.trim, FH.util.contains

-- ---------------------------------------------------------------------------
-- Names, words and kinds of places
-- ---------------------------------------------------------------------------

-- Small letters, also of the umlauts, which the host's Lua leaves as they are.
local function low(text)
    return (tostring(text or ""):lower():gsub("\195([\128-\158])", function(c) return c ~= "\151" and "\195" .. string.char(c:byte() + 32) or nil end))
end

-- Words that tell nothing about what it is, in the languages the letters and the hub are in.
local EMPTY = {}
for word in ([[the and for from with take takes drive drives bring brings pick picks collect fetch drop goes going see meet have has get off out this that our her his appt appointment
    session class lesson new date day time early late shift school trip away not are was will please all about
    der die das den dem des ein eine einen einem einer und oder f]] .. "\195\188" .. [[r mit von vom zum zur bei beim nach bis auf aus ihr ihre ihren ihrer unser unsere unseren sein seine mein meine kein keine nicht noch auch
    bitte neu neue neuer neues neuen termin tag uhr zeit klasse stunde wird werden sind ist findet statt alle wir sie abgeben mitbringen dienst schicht
    holiday holidays vacation ferien urlaub
    monday tuesday wednesday thursday friday saturday sunday montag dienstag mittwoch donnerstag freitag samstag sonntag
    january february march april may june july august september october november december januar februar mai juni juli oktober dezember]]):gmatch("%S+") do EMPTY[word] = true end

-- { word = "thing" or "name" } of a title: what says what it is, and whose name stands in it.
function R.telling(text, people)
    local out = {}
    for word in low(text):gmatch("[%w\128-\255]+") do
        if #word > 2 and not EMPTY[word] and not word:find("^%d+$") then out[word] = C.mentioned(word, people) and "name" or "thing" end
    end
    return out
end

-- "Class trip" and "Class trip to the Baltic Sea": no word that says something, and one is all of the other.
local function all_of(a, b)
    a, b = low(a), low(b)
    if #a > #b then a, b = FH.util.swap(a, b) end
    return a:find("%S%s+%S") ~= nil and (" " .. b .. " "):find(" " .. a .. " ", 1, true) ~= nil
end

-- Whether two titles have a word in common that says something, also at either end of a longer one: "Museumsausflug" and
-- "Trip to the museum".
local function within(short, long)
    return #short >= 4 and #long > #short and (long:sub(1, #short) == short or long:sub(-#short) == short)
end
function R.shares(a, b, people)
    local of_b = R.telling(b, people)
    for word, what in pairs(R.telling(a, people)) do
        for other, is in pairs(what == "thing" and of_b or {}) do
            if is == "thing" and (word == other or within(word, other) or within(other, word)) then return true end
        end
    end
    return false
end

-- "Zahnarzt" and "Dentist" have no word in common and are one kind of place. The first that fits is meant: an orthodontist
-- before a doctor.
local PLACES = {
    { "dentist", "dentist", "dental", "zahn", "orthodont", "kieferorth" }, { "vet", "tierarzt", "veterinar", "tierklinik" }, { "hairdresser", "hairdress", "haircut", "barber", "fris", "haarschnitt" },
    { "optician", "optic", "optik", "brille", "augenarzt", "eye clinic", "eye doctor" }, { "hospital", "hospital", "krankenhaus", "spital" },
    { "doctor", "doctor", "arzt", "\195\164rzt", "praxis", "paediatric", "pediatric", "clinic", "klinik", "checkup", "check-up", "vaccination", "impf" },
    { "kindergarten", "kindergarten", "kita", "nursery", "daycare" }, { "parents", "elternabend", "parents' evening", "parents evening", "parents\226\128\153 evening", "elternsprechtag", "parent teacher", "parent-teacher" },
    { "garage", "garage", "werkstatt", "inspection", "t\195\188v" }, { "authority", "b\195\188rgeramt", "rathaus", "town hall", "city hall", "standesamt" },
}
function R.place_kind(text)
    text = low(text)
    for _, one in ipairs(PLACES) do
        for i = 2, #one do if text:find(one[i], 1, true) then return one[1] end end
    end
    return nil
end

-- Which shift a title is about: "early", "late", "night", or "other" for one that does not say; nil when it is none.
local SHIFTS = { { "early", "early", "fr\195\188h" }, { "late", "late", "sp\195\164t" }, { "night", "night", "nacht" } }
function R.shift_of(title, is_shift, people)
    local text = low(title)
    local short = K.shift_kind(tostring(title or ""), people)
    for _, one in ipairs(SHIFTS) do
        if short and one[1]:sub(1, 4) == short:sub(1, 4) or text:find(one[3] .. "%s*dienst") or text:find(one[3] .. "%s*schicht") or text:find(one[2] .. "%s+shift") then return one[1] end
    end
    for _, one in ipairs(is_shift and SHIFTS or {}) do if text:find(one[2], 1, true) or text:find(one[3], 1, true) then return one[1] end end
    return is_shift and "other" or nil
end

local function meta(row) return type(row.meta) == "table" and row.meta or {} end
local function day_of(v) return type(v) == "string" and D.parse(v) and v:sub(1, 10) or nil end

local function todo_item(row, people)
    local m = meta(row)
    return { id = row.id, carrier = "todo", rule = "todo_due", name = row.name or "", title = row.name or "", row = row, date = day_of(m.due), time = H.event_time(m), owner_id = row.ownerId, repeats = m.repeats ~= "" and m.repeats or nil,
        company = FH.rules.company(m.with, people), done = m.status == "done", done_on = day_of(m.done_on), until_day = day_of(m.repeats_until) }
end

-- The days that have to be looked at, as stretches { from, to } that do not reach over weeks with nothing in them.
local function stretches(entries, today)
    local days, seen, first, last = {}, {}, nil, nil
    local function add(day) if day and not seen[day] then seen[day] = true days[#days + 1] = day end end
    for _, e in ipairs(entries) do
        if e.kind == "event" then
            add(e.date)
            add(e.old_date)
            local till = e.ends_on or e.cancelled and e.repeats_until or nil
            local length = e.date and till and math.min(D.diff(e.date, till), e.cancelled and R.OFF_MAX or 100) or 0
            for i = 1, length do add(D.add(e.date, i)) end
            for _, day in ipairs(R.parts.days_off(e)) do add(day) end
            -- (A camp of which a day was taken off goes on behind it, also where it was before it moved.)
            for i = 1, e.ends_on and length > 0 and not e.shift and R.GAP + 1 or 0 do add(D.add(e.ends_on, i)) end
            for i = 1, e.old_date and e.date and not e.repeats and not e.cancelled and not e.shift and math.max(length, 14) + R.GAP or 0 do add(D.add(e.old_date, i)) end
            for _, one in ipairs(e.shift and e.date and e.repeats and R.parts.shift_days(e) or {}) do add(one.day) end
            if e.shift and e.date then
                first, last = first and first < e.date and first or e.date, last and last > (e.ends_on or e.date) and last or e.ends_on or e.date
            end
            -- Moved, and nobody says from where: whatever is coming may be meant, and what is around the new day, however far
            -- away ("the class trip in June is a week later").
            if e.change and not e.old_date then
                for i = 0, K.AHEAD - 1 do add(D.add(today, i)) end
                for i = -R.AROUND, e.date and not e.repeats and not e.shift and R.AROUND or -R.AROUND - 1 do if D.add(e.date, i) > today then add(D.add(e.date, i)) end end
            end
        end
    end
    -- Of a roster also the days between its shifts, for what is there and no longer on it.
    for i = 1, first and math.min(D.diff(first, last), 100) or 0 do add(D.add(first, i)) end
    table.sort(days)
    local out = {}
    for _, day in ipairs(days) do
        local one = out[#out]
        if one and D.diff(one.to, day) <= 14 then one.to = D.add(day, 1) else out[#out + 1] = { from = day, to = D.add(day, 1) } end
    end
    return out
end

R.OFF_MAX = 200      -- days in a row that may be called off at once
R.GAP = 4            -- days that may lie between two parts of one camp
R.AROUND = 45        -- days before and after the new day of something that was moved
R.SHIFT_BACK = 60    -- days in which the last shift of a kind says when the next one is
R.DONE_BACK = 30     -- days for which a to-do that is done is still told of

-- What the hub has around these entries (as FH.read.now gives them), read once for all of them: { on = { [day] = items },
-- series, todos, shifts, institutions, persons, contracts, id_documents, recipes }.
function R.known(env, entries, begun)
    local tax, today, list, want = env.tax, env.today, {}, {}
    local known = { on = {}, series = {}, todos = {}, shifts = {}, named = {} }
    for _, e in ipairs(entries) do if e.title then known.named[low(e.title)] = true end end
    local people = {}
    for i, p in ipairs(env.people) do people[i] = { id = p.id, name = p.name } end
    local names = {}
    for _, e in ipairs(entries) do
        want[e.kind] = true
        if e.kind == "contact" and e.save_as == "person" then want.person = true end
        if e.kind == "event" and e.shift and not e.time then want.hours = true end
        if e.kind == "recipe" and e.title then names[#names + 1], names[low(e.title)] = "name = " .. W.quoted(e.title), true end
    end
    -- `fits` is for what the running transaction has written, which a query does not see: whoever saves one entry of a
    -- letter after the other has to match the second with what the first has made (H.fetch).
    local function add(key, query, complete, carrier, fits)
        if not query then return end
        list[#list + 1] = { key = key, query = query, complete = complete, fits = function(row)
            return (row.noteTypeId or row.categoryId or row.resourceCategoryId) == FH.core.carrier_id(tax, carrier) and (not fits or fits(meta(row), row))
        end }
    end
    local function of(carrier) return FH.rules.entity_clause(carrier, tax) end
    local windows = want.event and stretches(entries, today) or {}
    if want.event then
        local from = windows[1] and windows[1].from or today
        local to = windows[1] and windows[#windows].to or D.add(today, 1)
        local opts = { ahead = 1, grid_from = from, grid_to = to }
        add("events", H.events_query(tax, from, opts), true, "event")
        add("trips", #windows > 0 and H.trips_query(tax, from, opts), true, "trip")
        if want.hours and of("event") then
            local any = { 'meta.kind = "shift"' }
            for _, one in ipairs(SHIFTS) do for i = 2, 3 do any[#any + 1] = 'name ~ "' .. one[i] .. '"' end end
            add("shifts", of("event") .. " AND (" .. table.concat(any, " OR ") .. ') AND meta.time != "" AND meta.date >= ' .. D.lit(D.add(today, -R.SHIFT_BACK)) .. " ORDER BY meta.date DESC", false, "event", function(m, row) return H.event_time(m) and R.shift_of(row.name, m.kind == "shift", env.people) end)
        end
    end
    -- (A course that is there as single dates, for what the letter says of all of them.)
    local courses = {}
    for _, e in ipairs(entries) do
        if e.kind == "event" and not e.shift and (e.repeats or e.change or e.cancelled and not e.date) and e.title and not courses[low(e.title)] then
            courses[#courses + 1], courses[low(e.title)] = "name ~ " .. W.quoted(e.title), true
            -- (And under another name that says something of it, see P.called.)
            local telling = R.telling(e.title, env.people)
            for word in e.title:gmatch("[%w\128-\255]+") do
                if #word > 3 and telling[low(word)] == "thing" and #courses < 60 then courses[#courses + 1] = "name ~ " .. W.quoted(word) end
            end
        end
    end
    if #courses > 0 and of("event") then
        add("courses", of("event") .. " AND (" .. table.concat(courses, " OR ") .. ") AND meta.date >= " .. D.lit(today) .. " ORDER BY meta.date ASC", false, "event", function(m, row)
            for title in pairs(courses) do if type(title) == "string" and (low(row.name):find(title, 1, true) or R.shares(title, row.name, env.people)) then return (day_of(m.date) or "") >= today end end
        end)
    end
    if want.todo and of("todo") then
        add("todos", of("todo") .. " AND " .. FH.rules.TODO_OPEN .. " ORDER BY id ASC", true, "todo", function(m) return m.status ~= "done" end)
        add("done", of("todo") .. ' AND meta.status = "done" AND meta.done_on >= ' .. D.lit(D.add(today, -R.DONE_BACK)) .. " ORDER BY id ASC", true, "todo", function(m) return m.status == "done" and (day_of(m.done_on) or "") >= D.add(today, -R.DONE_BACK) end)
    end
    if want.contact and of("institution") then add("institutions", of("institution") .. " ORDER BY name ASC", true, "institution") end
    if want.person and of("person") then add("persons", of("person") .. " ORDER BY name ASC", true, "person") end
    if want.contract and of("contract") then add("contracts", of("contract") .. " ORDER BY name ASC", true, "contract") end
    if want.id_document and of("id_document") then add("id_documents", of("id_document") .. " ORDER BY id ASC", true, "id_document") end
    -- (Papers that may be this one, filed before: those of its day, and manuals of the product.)
    local papers = { receipt = {}, medical_record = {}, manual = {} }
    for _, e in ipairs(entries) do
        if e.kind == "manual" and e.product then table.insert(papers.manual, "meta.product = " .. W.quoted(e.product))
        elseif papers[e.kind] and e.date then table.insert(papers[e.kind], "meta." .. R.KIND[e.kind].field.date.of .. " = " .. D.lit(e.date)) end
    end
    for kind, any in pairs(papers) do
        if #any > 0 and of(kind) then add("filed_" .. kind, of(kind) .. " AND (" .. table.concat(any, " OR ") .. ") ORDER BY id ASC", false, kind) end
    end
    if #names > 0 and of("recipe") then add("recipes", of("recipe") .. " AND (" .. table.concat(names, " OR ") .. ") ORDER BY id ASC", false, "recipe", function(_, row) return names[low(row.name)] end) end

    local data = H.fetch(list)
    for _, q in ipairs(list) do if data[q.key].err or q.complete and data[q.key].truncated then known.partial = true end end
    -- (`begun`: series that the letter itself begins, which Save has made by the time it comes to what changes in them.)
    if begun and data.events then
        local items = {}
        -- (One that the letter makes longer is there already.)
        local longer = {}
        for _, row in ipairs(begun) do longer[row.id] = true end
        for _, row in ipairs(data.events.items or {}) do if not longer[row.id] then items[#items + 1] = row end end
        for _, row in ipairs(begun) do if not row.gone then items[#items + 1] = row end end
        data.events.items = items
    end
    local function rows(key) return data[key] and data[key].items or {} end
    local by_id = {}
    for _, key in ipairs({ "events", "trips" }) do for _, row in ipairs(data[key] and data[key].items or {}) do by_id[key .. U.int(row.id)] = row end end
    for _, w in ipairs(windows) do
        for _, item in ipairs(H.agenda(today, { events = data.events, trips = data.trips, persons = { items = people } }, w.from, w.to)) do
            item.row = by_id[(item.rule == "trip_start" and "trips" or "events") .. U.int(item.id)]
            -- (`off`: the days that a camp of this letter leaves out.)
            if item.row and not K.is_gone(env, item.id) and not (item.row.off and item.row.off[item.date]) then
                item.name = item.row.name or ""
                -- (The agenda says it from the second day on.)
                if item.last and not item.first then item.first = item.date end
                known.on[item.date] = known.on[item.date] or {}
                table.insert(known.on[item.date], item)
            end
        end
    end
    for _, row in ipairs(data.events and data.events.items or {}) do
        local m = meta(row)
        if (m.repeats or "") ~= "" and day_of(m.date) and not K.is_gone(env, row.id) then
            known.series[#known.series + 1] = { id = row.id, carrier = "event", rule = "event_date", name = row.name or "", title = row.name or "", row = row, date = day_of(m.date), time = H.event_time(m), time_to = H.event_time({ time = m.time_to }),
                location = m.location, owner_id = row.ownerId, repeats = m.repeats, until_day = day_of(m.repeats_until), company = FH.rules.company(m.with, people), with = m.with }
        end
    end
    R.parts.by_weekday(known, entries, env)
    -- (Not what stands in for one round of a series.)
    known.singles = {}
    for _, row in ipairs(rows("courses")) do
        local m = meta(row)
        if (m.repeats or "") == "" and not m.round_of and day_of(m.date) and not K.is_gone(env, row.id) then
            known.singles[#known.singles + 1] = { id = row.id, carrier = "event", rule = "event_date", name = row.name or "", title = row.name or "", row = row, date = day_of(m.date), last = day_of(m.ends_on) or day_of(m.date), time = H.event_time(m),
                time_to = H.event_time({ time = m.time_to }), location = m.location, owner_id = row.ownerId, company = FH.rules.company(m.with, people), with = m.with }
        end
    end
    table.sort(known.singles, function(a, b) return a.date < b.date or a.date == b.date and a.id < b.id end)
    for _, key in ipairs({ "todos", "done" }) do
        for _, row in ipairs(rows(key)) do
            row = FH.rules.as_of(row, today, env.people)
            if not K.is_gone(env, row.id) then known.todos[#known.todos + 1] = todo_item(row, people) end
        end
    end
    for _, row in ipairs(rows("shifts")) do
        local m = meta(row)
        local which = R.shift_of(row.name, m.kind == "shift", env.people)
        -- The latest one of each kind and person; the query begins with it.
        local key = which and which .. ":" .. tostring(row.ownerId or 0)
        if key and H.event_time(m) and not known.shifts[key] then known.shifts[key] = { time = H.event_time(m), time_to = H.event_time({ time = m.time_to }), id = row.id } end
    end
    known.institutions, known.persons = rows("institutions"), rows("persons")
    known.contracts, known.id_documents, known.recipes = rows("contracts"), rows("id_documents"), rows("recipes")
    known.papers, known.paper_of = {}, {}
    for kind in pairs(papers) do
        known.paper_of[kind] = FH.core.carrier_id(tax, kind)
        for _, row in ipairs(rows("filed_" .. kind)) do known.papers[#known.papers + 1] = row end
    end
    return known
end

-- Whose something in the hub is, seen from an entry of a letter: "same" for one of those it is about, "other" for another
-- child's, "grown" for that of somebody grown, or of anybody where the letter names nobody, else "nobody". The owner of an
-- event is often who goes there and not whom it is about, so a name in the title counts as well.
local function whose_is(item, e, env)
    local about, company = type(e.about) == "table" and e.about or {}, item.travellers or item.company or {}
    local owner, named = H.person_in(env, item.owner_id), C.all_mentioned(item.name, env.people)
    local ids = { owner and owner.id }
    for _, id in ipairs(company) do ids[#ids + 1] = id end
    -- Who takes turns with the one whose turn it is now has it as well.
    local turns = tostring(item.with or item.row and meta(item.row).with or ""):match("^" .. FH.rules.TURNS .. "(.+)$")
    for _, id in ipairs(FH.rules.company(turns, env.people)) do ids[#ids + 1] = id end
    for _, p in ipairs(named) do ids[#ids + 1] = p.id end
    for _, id in ipairs(ids) do if contains(about, id) then return "same" end end
    if #about == 0 then return #ids > 0 and "grown" or "nobody" end
    if owner and H.is_child(env.people, owner.id) then return "other" end
    for _, p in ipairs(named) do if p.role == "child" then return "other" end end
    return #ids > 0 and "grown" or "nobody"
end

local function plain_name(text, people)
    text = low(text)
    local name, rest = text:match("^(%S+):%s+(.+)$")
    if name and C.mentioned(name, people) then text = rest end
    return trim(text)
end
local function same_name(e, item, people)
    local name = plain_name(item.name, people)
    if name == plain_name(e.title, people) or name == plain_name(e.said or e.title, people) then return true end
    return e.kind == "todo" and A.bare_words(name) == A.bare_words(plain_name(e.title, people))
end

-- She has said that this one is not what the letter means (P.called).
local function unlike(e, item) return e.unlike ~= nil and e.unlike[low(item.name)] or false end

-- Whether what the hub has and what the letter says is one place, `changed` where the letter says that something changes. "The
-- gym" is "Gym, Example School". "Small gym" is not "Gym", "Hall 12" is not "Hall 1", and neither is "Hall 2" "Hall".
local ARTICLE, OTHER = {}, {}
for word in ("the a an der die das dem den im in at am zur zum beim"):gmatch("%S+") do ARTICLE[word] = true end
for word in ("small big large little old new upper lower north south east west main other left right first second third outdoor indoor outer inner front back "
    .. "nord s\195\188d ost links rechts oben unten vorne hinten ii iii iv"):gmatch("%S+") do OTHER[word] = word end
-- ("In der kleinen Turnhalle" is "kleine Turnhalle".)
for word in ("klein gro\195\159 alt neu ober unter ander link recht erst zweit dritt vorder hinter mittler n\195\182rdlich s\195\188dlich \195\182stlich westlich"):gmatch("%S+") do
    for _, ending in ipairs({ "", "e", "er", "es", "en", "em" }) do OTHER[word .. ending] = OTHER[word .. ending] or word end
end
local function same_place(has, said, changed)
    local function words(text)
        local out = {}
        -- (What comes after a comma, or "of the …", says more of the same place.)
        text = low(text):gsub("\226\128\147", "-"):gsub("%s[%-/]+%s", " , "):gsub("[,;:%(%)|]", " , ")
        for _, word in ipairs({ "of", "at", "in", "der", "des", "im" }) do text = text:gsub("%s" .. word .. "%s+", " , ") end
        for word in text:gmatch("%S+") do if word == "," and out[#out] ~= "," and #out > 0 or word ~= "," and not (ARTICLE[word] and (#out == 0 or out[#out] == ",")) then out[#out + 1] = OTHER[word] or word end end
        if out[#out] == "," then out[#out] = nil end
        return out
    end
    local a, b = words(has), words(said)
    if #a == 0 or #b == 0 or table.concat(a, " ") == table.concat(b, " ") then return true end
    -- (Where something changes, a place that says more than the hub has is what is new.)
    if changed and #b > #a then return false end
    local long, short = #a < #b and b or a, #a < #b and a or b
    for i = 1, #long - #short + 1 do
        local same = true
        for k = 1, #short do if long[i + k - 1] ~= short[k] then same = false end end
        local before, after = long[i - 1] or ",", long[i + #short] or ","
        -- ("Gym (small)" is not the gym, either.)
        if after == "," and OTHER[long[i + #short + 1]] then same = false end
        if same and not OTHER[before] and not OTHER[after] and not before:find("%d") and not after:find("%d") and (#after > 1 or after == ",") then return true end
    end
    return false
end
-- Whether it is at another time or in another place than what the hub has.
local function elsewhere(e, item)
    return e.time and item.time and e.time ~= item.time or not e.maybe_there and not same_place(item.location, e.location, e.change) or false
end

-- Whether something that repeats has one of its rounds on that day.
local function takes_place(item, day)
    local m = meta(item.row or {})
    local first = item.carrier == "todo" and FH.rules.todo_series(m) or item.date
    return first and day and day >= item.date and D.next_round(first, item.repeats, day, m.skips, m.repeats_until) == day or false
end

-- The one rule for what is the same: { sure, likely, others } among what stands on `day`, and of a to-do among those of
-- its name on any day (`done` is one that was ticked off lately). Never another child's. `all` has every one that surely is
-- meant, also where these are several: Theo and Lena both have football on that day, and the letter is about both.
function R.match(e, day, known, env)
    local out, alike_ones, people = { likely = {}, others = {} }, {}, env.people
    if e.kind == "todo" then
        local today_ones, near = {}, {}
        for _, item in ipairs(known.todos) do
            -- Of one that repeats the round of that day is meant, and it has to have one to be called off or moved.
            local round = item.repeats and not item.done and item.date ~= day and takes_place(item, day)
            if round then
                item = FH.util.copy(item)
                item.date = day
            end
            if whose_is(item, e, env) ~= "other" and not unlike(e, item) and not (item.repeats and item.date ~= day and (e.cancelled or e.old_date)) then
                local same = same_name(e, item, people)
                if item.done then
                    local was = out.done
                    if same and not item.repeats and (not was or item.date == day or was.date ~= day and tostring(item.done_on) >= tostring(was.done_on)) then out.done = item end
                elseif same then
                    alike_ones[#alike_ones + 1] = item
                    if item.date == day then today_ones[#today_ones + 1] = item end
                elseif day and item.date == day and (R.shares(e.title, item.name, people) or e.time and e.time == item.time) then near[#near + 1] = item end
            end
        end
        -- Who owns a to-do is who does it, so one that Mira has taken is the same one all the same.
        out.sure = #today_ones == 1 and today_ones[1] or #alike_ones == 1 and alike_ones[1] or nil
        -- (What is called off for the 20th may still be another one than that for the 8th.)
        if out.sure and e.cancelled and day and out.sure.date and out.sure.date ~= day then out.sure = nil end
        out.all = out.sure and { out.sure } or today_ones
        for _, item in ipairs(out.sure and {} or today_ones) do if whose_is(item, e, env) ~= "same" then out.all = {} end end
        if not out.sure then for _, item in ipairs(alike_ones) do out.likely[#out.likely + 1] = item end end
        for _, item in ipairs(near) do out.likely[#out.likely + 1] = item end
        return out
    end
    local shift, sure = e.shift ~= nil, {}
    for _, item in ipairs(day and known.on[day] or {}) do
        local whose = whose_is(item, e, env)
        local which = R.shift_of(item.name, item.shift, people)
        -- (A shift is no parents' evening, whenever it begins; that it is at the same time is said as such. "Early shift" is one,
        -- also where the AI does not say so.)
        local may_be = whose ~= "other" and not unlike(e, item) and (shift == (which ~= nil) or not shift and same_name(e, item, people))
        if may_be and (same_name(e, item, people) or shift and which == e.shift and which ~= "other") then
            alike_ones[#alike_ones + 1] = item
            if whose == "same" or whose == "nobody" and not elsewhere(e, item) then sure[#sure + 1] = item end
        -- (What another entry of the letter calls by its name is not this one.)
        elseif may_be and not (known.named or {})[low(item.name)] and (R.shares(e.title, item.name, people) or all_of(e.title, item.name) or e.time and e.time == item.time) then out.likely[#out.likely + 1] = item
        elseif may_be then out.others[#out.others + 1] = item end
    end
    -- (Theo's is Theo's, and that Jonas has one of the same name is nothing to the letter, unless his is at its hour.)
    local theirs, at_its_hour = {}, false
    for _, item in ipairs(sure) do
        if whose_is(item, e, env) == "same" then theirs[#theirs + 1], at_its_hour = item, at_its_hour or item.time == e.time end
    end
    -- (Also when hers is off on that day already.)
    local theirs_is_off = false
    for _, item in ipairs(#theirs == 0 and #alike_ones > 0 and day and e.cancelled and known.series or {}) do
        if whose_is(item, e, env) == "same" and same_name(e, item, people) and (not e.time or e.time == item.time) and day >= item.date and D.next_round(item.date, item.repeats, day, nil, item.until_day) == day then theirs_is_off = true end
    end
    for i = #alike_ones, 1, -1 do
        local item = alike_ones[i]
        if (#theirs > 0 or theirs_is_off) and whose_is(item, e, env) == "grown" and (theirs_is_off or at_its_hour or not e.time or item.time ~= e.time) then table.remove(alike_ones, i) end
    end
    out.all = #sure == #alike_ones and sure or {}
    if e.time and #out.all > 1 then
        local then_on = {}
        -- (The later days of a camp have no hour of their own.)
        for _, item in ipairs(sure) do if item.time == e.time or not item.time and item.first and item.first < day then then_on[#then_on + 1] = item end end
        out.all = then_on
    end
    -- (The play at 11:00 and the one at 16:00: what the letter has at 16:00 is the second. Without an hour the place says it.)
    local exact = {}
    for _, item in ipairs(not (e.old_date or e.cancelled) and sure or {}) do
        if e.time and item.time == e.time or not e.time and (e.location or "") ~= "" and (item.location or "") ~= "" and same_place(item.location, e.location, e.change) then exact[#exact + 1] = item end
    end
    if #exact == 1 then out.sure = exact[1] elseif #sure == 1 and #alike_ones == 1 then out.sure = sure[1] else
        for i = #alike_ones, 1, -1 do table.insert(out.likely, 1, alike_ones[i]) end
    end
    return out
end

-- The shift the same person has on a day already: { item, same }, `same` for one of that kind at that time.
function R.shift_on(e, day, known, env)
    local whose, found = type(e.about) == "table" and e.about[1] or nil, nil
    for _, item in ipairs(whose and known.on[day] or {}) do
        local which = item.owner_id == whose and R.shift_of(item.name, item.shift, env.people)
        if which then
            -- (A name that says nothing of the kind, "Ward 3", is the same at that very hour.)
            local alike = which == e.shift or which == "other" and e.time ~= nil and e.time == item.time and low(item.name) == low(e.title)
            local same = alike and (not e.time or not item.time or e.time == item.time) and (not e.time_to or not item.time_to or e.time_to == item.time_to)
            if same then return { item = item, same = true } end
            found = found or { item = item, same = false }
        end
    end
    return found
end

-- What may be moved by a letter that does not say from which day: whatever is coming with a telling word in common, or at
-- the same kind of place. The first round of each.
local function coming(e, known, env)
    local out, seen, days = {}, {}, {}
    if e.kind == "todo" then
        for _, item in ipairs(known.todos) do
            if not item.done and whose_is(item, e, env) ~= "other" and not unlike(e, item) and item.date ~= e.date and (same_name(e, item, env.people) or R.shares(e.title, item.name, env.people)) then out[#out + 1] = item end
        end
        return out
    end
    for day in pairs(known.on) do if day >= env.today and day ~= e.date then days[#days + 1] = day end end
    table.sort(days)
    local place = R.place_kind(e.title .. " " .. (e.location or "")) or R.place_kind(e.quote)
    for _, day in ipairs(days) do
        for _, item in ipairs(known.on[day]) do
            local new = not seen[item.key]
            seen[item.key] = true
            if new and not item.shift and whose_is(item, e, env) ~= "other" and not unlike(e, item) and (same_name(e, item, env.people) or R.shares(e.title, item.name, env.people) or place and R.place_kind(item.name .. " " .. (item.location or "")) == place) then
                out[#out + 1] = item
            end
        end
    end
    return out
end

-- A series that was changed from some day on is several entries, one after the other (`meta.series`). For a letter it is one:
-- the first of them that is still to come, with all of them as its `parts`. Where they take turns the next one of them has
-- another owner, and it is one of them all the same.
local function as_one(found, all, from)
    local out, seen = {}, {}
    local function series(item) return (item.row and meta(item.row).series or "") ~= "" and meta(item.row).series or nil end
    for _, item in ipairs(found) do
        local key, parts = series(item), { item }
        if not key or not seen[key] then
            if key then
                seen[key], parts = true, {}
                for _, part in ipairs(all) do
                    if series(part) == key and part.repeats and part.date and not part.done and not (part.until_day and part.until_day < from) then parts[#parts + 1] = part end
                end
                table.sort(parts, function(a, b) return a.date < b.date end)
            end
            local one, is_it = parts[1], item.is_it
            for _, part in ipairs(found) do if key and series(part) == key then is_it = is_it or part.is_it end end
            if one then
                one.parts, one.same_name, one.grown = parts, is_it, item.grown
                out[#out + 1] = one
            end
        end
    end
    return out
end

local function skips_of(part) return part.row and meta(part.row).skips or nil end

-- The first round of a series on a day or after it, and the part it belongs to. With `all` also one that was called off.
local function next_of(item, day, all)
    for _, part in ipairs(item.parts or { item }) do
        local at = D.next_round(part.date, part.repeats, day, not all and skips_of(part) or nil, part.until_day)
        if at then return at, part end
    end
    return nil
end

-- Whether a series ends on the one day as on the other: no round lies between them.
local function same_end(part, a, b)
    if a == b then return true end
    if not a or not b then return false end
    if a > b then a, b = FH.util.swap(a, b) end
    return D.next_round(part.date, part.repeats, D.add(a, 1), nil, b) == nil
end

-- The round of a series that is nearest to a day. One that was called off is none: then it is the next one, or it is the
-- last one before that.
local function round_near(part, day)
    local function around(skips)
        local after, before = D.next_round(part.date, part.repeats, day, skips, part.until_day), nil
        for _, at in ipairs(D.occurrences(part.date, part.repeats, D.add(day, -62), day, skips, part.until_day)) do before = at end
        -- ("From Monday the 8th on Mondays": Friday the 5th is of the week before, and stays.)
        if before and after and before < day and tostring(part.repeats):find("week", 1, true) and D.week_start(before) ~= D.week_start(day) then before = nil end
        -- (And of what comes every weekday Friday stays, when it is on Saturdays from the next day on.)
        if after and part.repeats == "weekdays" and before and before < day then before = nil end
        return before, after
    end
    local before, after = around(nil)
    local near = (not after or before and D.diff(before, day) <= D.diff(day, after)) and before or after
    return near and D.next_round(part.date, part.repeats, near, skips_of(part), part.until_day) or around(skips_of(part)) or near
end

-- What a change is about, { from, on, repeats }, from one day on and maybe until another: { item = a part of the series,
-- from = the day on which the new one begins, first = the round in whose place it is, same = the rhythm stays }. Without
-- `repeats` each part keeps its own.
local function stretch(parts, does)
    local out = {}
    -- (All of it, when no day is said.)
    if not does.from then
        does = FH.util.copy(does)
        does.from = parts[1] and parts[1].date or "1900-01-01"
    end
    for _, part in ipairs(parts) do
        local since = part.date > does.from and part.date or does.from
        if (not part.until_day or part.until_day >= since) and not (does.on and since > does.on) then
            local new = does.repeats and D.next_round(does.from, does.repeats, since) or nil
            local same = not does.repeats or does.repeats == part.repeats and D.next_round(part.date, part.repeats, since) == new
            local from = same and D.next_round(part.date, part.repeats, since, skips_of(part), part.until_day) or not same and new or nil
            if from and not (does.on and from > does.on) then
                -- (Of a part that begins later the new rhythm takes all.)
                out[#out + 1] = { item = part, from = from, first = same and from or since == does.from and round_near(part, from) or next_of({ parts = { part } }, part.date), same = same }
            end
        end
    end
    return out
end

-- What comes again and again under this name, for one of those it is about: that of the same day and time first.
local function series_of(e, known, env)
    local out, all, from, theirs = {}, e.kind == "todo" and known.todos or known.series, e.date or env.today, false
    for _, item in ipairs(all) do
        local whose = whose_is(item, e, env)
        -- (Of one that was changed before, a part that is over says as well that it is the one.)
        local over = item.until_day and item.until_day < from and (item.row and meta(item.row).series or "") == ""
        -- (What has the very name of another entry of the letter is that one: "Robotics club" is not "Chess club".)
        local like = e.change and not unlike(e, item) and not (known.named or {})[low(item.name)] and R.shares(e.title, item.name, env.people)
        if item.repeats and item.date and not item.done and whose ~= "other" and not over and (same_name(e, item, env.people) or like) then
            item.is_it = same_name(e, item, env.people)
            -- (Theo's swimming, and the hub has Jonas's: he may take him there, or swim himself. She is asked.)
            item.grown = e.kind ~= "todo" and whose == "grown" and type(e.about) == "table" and #e.about > 0 or nil
            if whose == "same" and item.is_it then theirs = true end
            table.insert(out, item)
        end
    end
    -- (With one of his own that is the one.)
    for i = #out, 1, -1 do if theirs and out[i].grown then table.remove(out, i) end end
    return as_one(out, all, from)
end

-- ---------------------------------------------------------------------------
-- Contacts, contracts, papers and recipes
-- ---------------------------------------------------------------------------

local function digits(text) return (tostring(text or ""):gsub("%D", ""):gsub("^0+", "")) end
-- "+49 30 1234567" is "030 1234567".
local function same_number(a, b)
    a, b = digits(a), digits(b)
    if #a > #b then a, b = FH.util.swap(a, b) end
    return #a >= 6 and b:sub(-#a) == a
end
local function code(text) return (low(text):gsub("[^%w]", "")) end
local function same_code(a, b)
    a, b = code(a), code(b)
    return #a >= 4 and a == b
end
local function host(url) return low(url):match("^%a+://([^/?#]+)") and (low(url):match("^%a+://([^/?#]+)"):gsub("^www%.", "")) or nil end

-- A contact, a contract, an ID or a recipe that is there already: { sure, likely }, rows of the library, the likeliest
-- first. A number or the same name is sure; an address, a word of the name and the kind of place are likely.
function R.match_paper(e, known, env)
    local rows, scored = {}, {}
    if e.kind == "contact" then rows = e.save_as == "person" and known.persons or known.institutions
    elseif e.kind == "contract" then rows = known.contracts
    elseif e.kind == "id_document" then rows = known.id_documents
    elseif e.kind == "recipe" then rows = known.recipes end
    local owner = type(e.about) == "table" and e.about[1] or nil
    for _, row in ipairs(rows or {}) do
        local m, points = meta(row), 0
        if e.kind == "contact" then
            if same_number(e.phone, m.phone) or same_code(e.customer_number, m.client_number) or e.email and low(e.email) == low(m.email) then points = 100
            -- (Two people of one school are two contacts.)
            elseif low(row.name) == low(e.title) or e.company and low(row.name) == low(e.company) then points = e.person and low(e.person) == low(m.contact_person) and 100 or 90
            elseif e.address and m.address and code(e.address) == code(m.address) then points = 50
            elseif e.website and host(e.website) and host(e.website) == host(m.website) then points = 45
            elseif R.shares(e.title .. " " .. (e.company or ""), row.name .. " " .. tostring(m.contact_person or ""), env.people) then points = 30
            elseif e.save_as ~= "person" and (e.contact_kind and e.contact_kind ~= "other" and e.contact_kind == m.kind
                or R.place_kind(e.title .. " " .. (e.trade or "")) and R.place_kind(e.title .. " " .. (e.trade or "")) == R.place_kind(row.name)) then points = 10 end
        elseif e.kind == "contract" then
            -- Two numbers are two contracts, also with one company.
            local other_kind = e.contract_kind and m.kind and e.contract_kind ~= m.kind
            local other_number = e.customer_number and code(m.customer_number) ~= "" and code(e.customer_number) ~= code(m.customer_number)
            if same_code(e.customer_number, m.customer_number) then points = 100
            elseif not other_kind and (low(row.name) == low(e.title) or e.provider and low(m.provider) == low(e.provider)) then points = other_number and 30 or 90
            elseif not other_kind and R.shares(e.title, row.name .. " " .. tostring(m.provider or ""), env.people) then points = 30
            elseif e.contract_kind and e.contract_kind ~= "other" and e.contract_kind == m.kind then points = 10 end
        elseif e.kind == "id_document" then
            if same_code(e.number, m.number) then points = 100
            elseif e.document_kind and e.document_kind == m.kind and e.document_kind ~= "other" and owner and row.ownerId == owner then points = 80 end
        elseif low(row.name) == low(e.title) then points = 90 end
        if points > 0 then scored[#scored + 1] = { row = row, points = points } end
    end
    table.sort(scored, function(a, b) if a.points ~= b.points then return a.points > b.points end return a.row.id < b.row.id end)
    local out = { likely = {} }
    for i, one in ipairs(scored) do
        -- Two contracts with one company, and no number that says which: she is asked.
        local alone = not scored[2] or scored[2].points < 80 or one.points == 100 and scored[2].points < 100
        if i == 1 and one.points >= 80 and alone then out.sure = one.row elseif #out.likely < 4 and not out.sure then out.likely[#out.likely + 1] = one.row end
    end
    return out
end

local P = R.parts
-- The same receipt, record or manual, photographed once more: a row of the library that is not one of the files that are
-- read just now. Two receipts of one day are told apart by what was paid.
local TELLS = { receipt = { must = { "store", "date" }, may = { "amount" } }, medical_record = { must = { "record_kind", "date" }, may = { "provider" }, whose = true },
    manual = { must = { "product" }, may = { "model", "serial_number" } } }
function P.filed_already(v, known, seen)
    local tells, mine = TELLS[v.kind], {}
    if not tells then return nil end
    for n, file in ipairs(seen and seen.files or {}) do
        if file.resource then mine[U.int(file.resource)] = true end
        if seen.filed[n] then mine[U.int(seen.filed[n].row.id)] = true end
    end
    for _, row in ipairs(known.papers or {}) do
        local m, same = meta(row), row.resourceCategoryId == known.paper_of[v.kind] and not mine[U.int(row.id)]
        if tells.whose and (type(v.about) ~= "table" or row.ownerId ~= v.about[1]) then same = false end
        for _, name in ipairs(tells.must) do
            local value = v[name]
            if value == nil or low(m[R.KIND[v.kind].field[name].of]) ~= low(value) then same = false end
        end
        for _, name in ipairs(tells.may) do
            local value, has = v[name], m[R.KIND[v.kind].field[name].of]
            if value ~= nil and has ~= nil and has ~= "" and low(has) ~= low(value) and tonumber(has or "") ~= (tonumber(value) or 0 / 0) then same = false end
        end
        if same then return row end
    end
    return nil
end

-- "Holiday care from 29 March to 9 April, not on 5 April": the days that something of several days leaves out, also where it
-- comes every week. What is not one of its days is none.
function P.days_off(v)
    local out = {}
    if v.kind ~= "event" or not (v.date and v.ends_on and v.ends_on > v.date) then return out end
    for _, day in ipairs(v.not_on or {}) do
        local has = not v.repeats and day >= v.date and day <= v.ends_on
        for i = 0, v.repeats and D.diff(v.date, v.ends_on) or -1 do
            local first = D.add(day, -i)
            if first >= v.date and D.next_round(v.date, v.repeats, first, nil, v.repeats_until) == first then has = true end
        end
        if has and not contains(out, day) then out[#out + 1] = day end
    end
    table.sort(out)
    return out
end
-- The days in a row that are left of it, as { from, to }.
function P.stretches_of(v)
    local off, out = P.days_off(v), {}
    for i = 0, D.diff(v.date, v.ends_on) do
        local day, last = D.add(v.date, i), out[#out]
        if not contains(off, day) then
            if last and D.add(last.to, 1) == day then last.to = day else out[#out + 1] = { from = day, to = day } end
        end
    end
    return out
end
function P.from_day(days, from)
    local out = {}
    for _, day in ipairs(days) do if day >= from then out[#out + 1] = day end end
    return out
end
-- The days of a shift, each with the first one of its round: { day, round }. Of one that comes again those of eight weeks.
function P.shift_days(v)
    local out = {}
    local length = v.ends_on and math.min(D.diff(v.date, v.ends_on), v.repeats and 6 or 100) or 0
    for _, round in ipairs(v.repeats and D.occurrences(v.date, v.repeats, v.date, D.add(v.date, 56), nil, v.repeats_until) or { v.date }) do
        for i = 0, length do out[#out + 1] = { day = D.add(round, i), round = round } end
    end
    return out
end
-- Whether something of the hub takes place on that day, a later day of its week too.
function P.has_day(item, day)
    local m = meta(item.row or {})
    if not item.repeats then return item.first ~= nil and item.last ~= nil and item.last > item.first and day >= item.first and day <= item.last end
    for i = 0, day_of(m.ends_on) and day_of(m.date) and D.diff(day_of(m.date), day_of(m.ends_on)) or 0 do
        if takes_place(item, D.add(day, -i)) then return true end
    end
    return false
end
-- "on 5 April", "from 5 to 7 April" or "on 5 and 7 April", each with its month.
function P.days_text(days)
    local last = days[#days]
    if #days > 1 and D.diff(days[1], last) == #days - 1 then return "from " .. D.day_month(days[1]) .. " to " .. D.day_month(last) end
    local out = {}
    for i, day in ipairs(days) do out[i] = D.day_month(day) end
    if #out > 4 then out = { out[1], out[2], out[3], #out - 3 .. " more days" } end
    return "on " .. FH.shopping.names(out)
end

-- Whether an entry is about some days of a camp only: "in" for its later ones, and "may be" for its first ones, which is
-- what is said of all of it as well.
function P.some_days(v, item)
    local first, last, till = item.first, item.last or item.first, v.ends_on or v.date
    -- (One of its last days may be off.)
    if v.all_there and last and till > last then till = last end
    if item.carrier ~= "event" or not first or not v.date or v.old_date or v.change and v.change ~= "once" or v.date < first or till > last then return nil end
    if v.date > first then return (not v.ends_on or v.time or v.location or v.details or v.bring) and "in" or nil end
    return till < last and "may be" or nil
end
-- Of what comes every Sunday, one on a Friday is not about all of them either.
function P.not_its_day(v, item)
    return v.kind == "todo" and item.repeats and not v.repeats and v.date and item.date and v.date ~= item.date or nil
end
-- "Camp from 1 to 5 February, not on the 3rd", read a second time: the hub has it from the 1st to the 2nd and from the 4th to
-- the 5th by now. Where each of its days is there or called off in the letter, `all_there` says so, and `begins` is the first
-- one that is there, when that is a later one.
function P.without_its_days_off(v, all, known, env)
    if v.kind ~= "event" or v.shift or v.repeats or v.cancelled or not v.date or not v.ends_on or v.ends_on <= v.date then return v end
    -- (Moved, and that was done when nothing is left where it was.)
    for _, item in ipairs(v.old_date and known.on[v.old_date] or {}) do if same_name(v, item, env.people) and whose_is(item, v, env) ~= "other" then return v end end
    local off, first = P.all_days_off(v, all), nil
    local any = next(off) ~= nil
    for i = 0, any and math.min(D.diff(v.date, v.ends_on), 60) or -1 do
        local day, there = D.add(v.date, i), false
        for _, item in ipairs(known.on[day] or {}) do if same_name(v, item, env.people) and whose_is(item, v, env) ~= "other" then there = true end end
        if there and not first then first = day end
        if not there and not off[day] then return v end
    end
    v.all_there = first ~= nil or nil
    if first and first > v.date then v.begins = first end
    return v
end
-- All days that the letter leaves out of a camp, there or in an entry of its own: { [day] = true }.
function P.all_days_off(v, all)
    local off = {}
    for _, day in ipairs(P.days_off(v)) do off[day] = true end
    for _, e in ipairs(all or {}) do
        if e.n ~= v.n and e.kind == v.kind and e.cancelled and not e.out and e.date and low(e.title) == low(v.title) then
            for i = 0, math.min(e.ends_on and D.diff(e.date, e.ends_on) or 0, 60) do off[D.add(e.date, i)] = true end
        end
    end
    return off
end
-- The camps of that name in the hub, { parts, sure }, one of each person: where a day was taken off, or each week was entered
-- by itself, one is several entries, and here they are its parts. Those that have a day between the two.
function P.camps_of(v, known, env, from, to)
    local out, by, seen = {}, {}, {}
    for i = 0, math.min(D.diff(from, to), 100) do
        for _, item in ipairs(known.on[D.add(from, i)] or {}) do
            local whose, m = whose_is(item, v, env), meta(item.row or {})
            if item.carrier == "event" and not item.repeats and not seen[item.id] and day_of(m.date) and whose ~= "other" and same_name(v, item, env.people) and not R.shift_of(item.name, item.shift, env.people) then
                seen[item.id] = true
                local one, key = FH.util.copy(item), item.owner_id or 0
                one.first, one.last, one.time = day_of(m.date), day_of(m.ends_on) or day_of(m.date), H.event_time(m)
                if one.last < one.first then one.last = one.first end
                one.date = one.first
                if not by[key] then
                    by[key] = { parts = {}, sure = true, whose = whose }
                    out[#out + 1] = by[key]
                end
                table.insert(by[key].parts, one)
                if whose ~= "same" and (whose ~= "nobody" or P.elsewhere(v, one)) then by[key].sure = false end
            end
        end
    end
    -- (Theo's is Theo's, whoever else has one of that name.)
    local theirs = false
    for _, camp in ipairs(out) do theirs = theirs or camp.whose == "same" end
    for i = #out, 1, -1 do if theirs and out[i].whose == "grown" then table.remove(out, i) end end
    for _, camp in ipairs(out) do table.sort(camp.parts, function(a, b) return a.first < b.first end) end
    return out
end
-- Whether what lies between two blocks looks like a day that was taken out, and not like a weekend, or the days between two
-- modules of a course: it is one day, and no Sunday.
function P.is_cut(before, after) return D.diff(before.last, after.first) == 2 and D.weekday(D.add(before.last, 1)) ~= 0 end
-- What comes after the last part of a camp, not more than a few days later. (`before`: before its first part, the nearest first.)
function P.goes_on_after(camp, v, known, env, before)
    local out, last = {}, camp.parts[before and 1 or #camp.parts]
    for _ = 1, 10 do
        local found = nil
        local from, to = D.add(last.last, 1), D.add(last.last, R.GAP + 1)
        if before then from, to = D.add(last.first, -R.GAP - 1), D.add(last.first, -1) end
        for _, one in ipairs(P.camps_of(v, known, env, from, to)) do
            if (one.parts[1].owner_id or 0) == (last.owner_id or 0) then found = one.parts[before and #one.parts or 1] end
        end
        if not found or not before and found.first <= last.last or before and found.last >= last.first then break end
        out[#out + 1], last = found, found
    end
    return out
end
-- The other parts of a camp that moves, of which `item` is the first; not those that the letter has on their own.
function P.rest_of(item, v, known, env, all)
    local first, out = FH.util.copy(item), {}
    first.first = first.first or first.date
    first.last = first.last or first.first
    for _, part in ipairs(P.goes_on_after({ parts = { first } }, v, known, env)) do
        local its_own = false
        for _, e in ipairs(all or {}) do
            if e.n ~= v.n and e.kind == v.kind and not e.out and not e.cancelled and low(e.title) == low(v.title) and (e.old_date and e.old_date >= part.first and e.old_date <= part.last or not e.old_date and e.date and e.date <= part.last and (e.ends_on or e.date) >= part.first) then its_own = true end
        end
        if its_own then break end
        out[#out + 1] = part
    end
    -- Two weeks of holiday care are two blocks with a weekend between, and so are the modules of a course: when one of them
    -- moves, the next one stays. How long it is in the letter says what moves, and without that only a day that was taken out
    -- makes one of two.
    local length, best, near, whole = v.ends_on and v.date and D.diff(v.date, v.ends_on), 0, nil, true
    if length then near = math.abs(D.diff(first.first, first.last) - length) end
    for i, part in ipairs(out) do
        if not P.is_cut(out[i - 1] or first, part) then whole = false end
        local off = length and math.abs(D.diff(first.first, part.last) - length)
        if not length and whole or length and off < near and (whole or off <= 2) then best, near = i, off end
    end
    for i = #out, best + 1, -1 do out[i] = nil end
    return out
end
function P.partly(v, item) return P.some_days(v, item) and v.change ~= nil or P.not_its_day(v, item) end
-- "10:00", "08:00–12:00" or "until 12:00".
function P.hours(v) return v.time and v.time .. (v.time_to and "\226\128\147" .. v.time_to or "") or "until " .. v.time_to end
-- "Ms Berg" is Anna Berg.
function P.same_person(a, b)
    local function last(name) return low(name):match("(%S+)%s*$") or "" end
    return last(a) == last(b)
end
-- "Ms Berg", without a first name.
function P.formal(name) return low(name):find("^mr?s?s?%.? ") ~= nil and select(2, low(name):gsub("%S+", "")) == 2 end
-- "Until 12:00.", as a text has it where there is no beginning.
function P.until_text(v) return "Until " .. v.time_to .. "." end
-- The days after one and before another; none where these are only a weekend.
function P.days_between(last, first, today, shift)
    local out, only_weekend = {}, not shift
    for i = 1, D.diff(last, first) - 1 do
        local day = D.add(last, i)
        if day >= today then out[#out + 1] = day end
        if D.weekday_name(day) ~= "saturday" and D.weekday_name(day) ~= "sunday" then only_weekend = false end
    end
    return only_weekend and {} or out
end
-- "3 February", or "3 February to 5 February".
function P.its_days(v) return D.day_month(v.date) .. (v.ends_on and v.ends_on > v.date and " to " .. D.day_month(v.ends_on) or "") end
-- Whether all of that is within one block of days that comes again, "Monday to Friday, every week".
function P.in_one_block(v, item)
    for _, part in ipairs(item.parts) do
        local ends_on = day_of(meta(part.row).ends_on)
        for i = 0, ends_on and ends_on > part.date and D.diff(part.date, ends_on) or -1 do
            local first = D.add(v.date, -i)
            if takes_place(part, first) and v.ends_on <= D.add(first, D.diff(part.date, ends_on)) then return true end
        end
    end
    return false
end

for name, fn in pairs({ next_of = next_of, same_end = same_end, stretch = stretch, low = low, meta = meta, day_of = day_of, code = code, same_name = same_name, whose_is = whose_is, same_place = same_place, elsewhere = elsewhere, same_number = same_number, same_code = same_code, coming = coming, round_near = round_near, series_of = series_of, takes_place = takes_place }) do
    R.parts[name] = fn
end
