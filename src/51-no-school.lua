-- FH.away, the days without school: also a single one ("school closed Friday", "teacher training day 12 March", "public
-- holiday", "snow day"), and what is for school. What comes "every school day" (`school_days` in its meta) is left out on
-- those days without being asked, whichever of the two was there first; the packed lunch and the PE bag are ticked in the
-- list of what repeats. A rounds left out here is one like any that a holiday has skipped: it stands in the holidays'
-- `skipped`, and comes back with them.

local Y, A, H, C, D, K, U = FH.away, FH.actions, FH.hub, FH.capture, FH.dates, FH.asks, FH.ui

-- ---------------------------------------------------------------------------
-- Which days, and whose
-- ---------------------------------------------------------------------------

local SMALL = { "kindergarten", "kita", "nursery", "preschool", "playgroup", "daycare" }
local CLOSED = FH.when.set_of("closed closes shut off cancelled canceled")
local IS = FH.when.set_of("is are will be stays stay remains")
-- "No school run" and "ask when the school closes" are no day without school.
local BEHIND = FH.when.set_of("for because as on in from this next today tomorrow due after kids children again")
local ASKS = { " when ", " if ", " ask ", " before ", " whether ", " why " }
local FREE = { " teacher training ", " teachers training ", " teacher training day ", " inset ", " inset day ", " pd day ", " student free day ", " pupil free day ", " staff day ", " bridge day ", " public holiday ", " bank holiday ",
    " national holiday ", " school holiday ", " feiertag ", " snow day ", " snowday ", " heat day ", " hitzefrei ", " schulfrei ", " no lessons " }

local function read_name(name)
    local text = " " .. tostring(name):lower():gsub("['\226\128\153]+", ""):gsub("[%-%p]", " "):gsub("%s+", " ") .. " "
    for _, words in ipairs(FREE) do if text:find(words, 1, true) then return "school" end end
    for _, word in ipairs(ASKS) do if text:find(word, 1, true) then return nil end end
    local function closed(place)
        local _, to = text:find(" no " .. place .. " ", 1, true)
        local nxt = to and text:sub(to):match("^%s(%S+)")
        if to and (not nxt or BEHIND[nxt]) then return true end
        _, to = text:find(" " .. place .. " ", 1, true)
        for word in (to and text:sub(to) or ""):gmatch("%S+") do
            if CLOSED[word] then return true elseif not IS[word] then return false end
        end
        return false
    end
    if closed("school") or closed("schools") then return "school" end
    for _, place in ipairs(SMALL) do if closed(place) then return "small" end end
    return nil
end

-- Whether a name says that there is no school on its day: "school", "small" where it is only the kindergarten, or nil.
-- A page asks this of every entry for each trip and each menu, so the answer is kept for the names of a household.
local said, count = {}, 0
function Y.no_school_on(name)
    name = tostring(name)
    if said[name] == nil then
        if count >= 1000 then said, count = {}, 0 end
        said[name], count = read_name(name) or false, count + 1
    end
    return said[name] or nil
end

-- The teacher in the family has her training day at school.
local function is_grown(people, id)
    for _, p in ipairs(id and people or {}) do
        if p.id == id then return p.birthday and D.age_on(p.birthday, mah.util.today(), false) >= H.IS_GROWN or not p.birthday and p.role ~= "child" end
    end
    return false
end

local sort_of = Y.sort_of
function Y.sort_of(name, people, owner, with)
    if Y.no_school_on(name) and not is_grown(people, owner) then return "school", "word" end
    return sort_of(name, people, owner, with)
end

-- Whether days without school are those of a child: not when they are the ones of a brother, and "kindergarten closed" is
-- for the small ones. What is nobody's is about everybody it could be about.
Y.STARTS_SCHOOL = 7
function Y.frees(env, trip, owner_id, name)
    local own, small = H.is_young(env, trip.ownerId) and trip.ownerId or nil, Y.no_school_on(trip.name) == "small"
    if not own and not small then return true end
    local theirs = {}
    if H.is_young(env, owner_id) then theirs[1] = H.person_in(env, owner_id) end
    for _, p in ipairs(#theirs == 0 and name and C.all_mentioned(name, env.people) or {}) do if H.is_young(env, p.id) then theirs[#theirs + 1] = p end end
    for _, p in ipairs(theirs) do
        if own and p.id ~= own or small and D.age_on(p.birthday, env.today, false) >= Y.STARTS_SCHOOL then return false end
    end
    return #theirs > 0
end

-- ---------------------------------------------------------------------------
-- What is for school
-- ---------------------------------------------------------------------------

local FOR_SCHOOL = { "school", "schoolbag", "schoolbags", "homework", "satchel", "satchels", "kita", "kindergarten", "nursery", "lunch box", "lunch boxes", "lunchbox",
    "lunchboxes", "lunch bag", "lunch bags", "pack lunch", "pack lunches", "packed lunch", "packed lunches", "make lunches", "snack box", "snack boxes", "book bag", "reading log", "spelling", "spellings", "times tables" }
local FOR_SPORT = { "pe", "gym bag", "gym kit", "gym clothes", "sports bag", "sports kit", "sports clothes" }

-- "Homework", "PE bag Theo", "pack the lunch boxes": a chore that is for school, by its name: "school", or "sport" where
-- it may as well be somebody's own gym.
function Y.about_school(name)
    local text = " " .. tostring(name):lower():gsub("['\226\128\153]+", ""):gsub("%p", " "):gsub("%sthe%s", " "):gsub("%s+", " ") .. " "
    for _, words in ipairs(FOR_SCHOOL) do if text:find(" " .. words .. " ", 1, true) then return "school" end end
    for _, words in ipairs(FOR_SPORT) do if text:find(" " .. words .. " ", 1, true) then return "sport" end end
    return nil
end

-- What was said to be every school day, or every Tuesday in term time.
function Y.on_school_days(meta) return meta.school_days == true and (meta.repeats or "") ~= "" end

function Y.for_school(env, row)
    if Y.on_school_days(row.meta) then return true end
    local about = Y.about_school(row.name)
    if not about then return false end
    local others = about == "sport" and row.ownerId and not H.is_young(env, row.ownerId)
    for _, p in ipairs(others and C.all_mentioned(row.name, env.people) or env.people) do if H.is_young(env, p.id) then return true end end
    return false
end

-- ---------------------------------------------------------------------------
-- Every school day, and no school then
-- ---------------------------------------------------------------------------

Y.SCHOOL_YEAR = 400
-- The days without school from `from` on, { { row, from, to } }, the first ones first.
function Y.free_days(env, from)
    env.free_days = env.free_days or {}
    if env.free_days[from] then return env.free_days[from] end
    local to, out, known = D.add(from, Y.SCHOOL_YEAR), {}, {}
    local query = H.events_query(env.tax, from, { ahead = Y.SCHOOL_YEAR, grid_from = from, grid_to = to })
    for _, row in ipairs(query and H.fetch({ { key = "events", query = query, complete = true } }).events.items or {}) do
        row.meta = type(row.meta) == "table" and row.meta or {}
        local first = D.parse(row.meta.date) and row.meta.date:sub(1, 10)
        local last = D.parse(row.meta.ends_on) and row.meta.ends_on:sub(1, 10) or first
        if not known[row.id] and first and first < to and last >= from and Y.absence(row.name, env.people, row.ownerId, row.meta) == "school" then out[#out + 1] = { row = row, from = first, to = last } end
        known[row.id] = true
    end
    table.sort(out, function(a, b) return a.from .. a.to < b.from .. b.to end)
    env.free_days[from] = out
    return out
end

-- "Until Wed 6 Jan, Mon 29 Mar to Fri 9 Apr and 2 times more"
local function days_said(list, first, today)
    local out = {}
    for i, one in ipairs(list) do
        if i <= 3 then out[i] = one.from <= first and one.to > first and "until " .. D.short(one.to, today) or D.short(one.from, today) .. (one.to ~= one.from and " to " .. D.short(one.to, today) or "") end
    end
    if #list > 3 then out[3] = #list - 2 .. " times more" end
    return FH.shopping.names(out)
end

-- The days in the holidays from `first` on which something of this rhythm would come: { { row, from, to, rounds } }.
-- `one` is { title, person_id, repeats, until_day, kind }. What comes every few days is counted from when it is done, so
-- that any day may be one of them.
function Y.free_rounds(env, one, first)
    local off, any = {}, one.kind == "todo" and A.EVERY_N[one.repeats]
    for _, free in ipairs(Y.free_days(env, first)) do
        local rounds = {}
        for i = 0, Y.frees(env, free.row, one.person_id, one.title) and D.diff(free.from, free.to) or -1 do
            local iso = D.add(free.from, i)
            if iso >= first and not (one.until_day and iso > one.until_day) and (any or D.next_round(first, one.repeats, iso) == iso) then rounds[#rounds + 1] = iso end
        end
        if #rounds > 0 then off[#off + 1] = { row = free.row, from = free.from, to = free.to, rounds = rounds } end
    end
    return off
end

-- "Homework every school day" and "swimming every Tuesday in term time", with the holidays on the calendar: `read` begins
-- after them and leaves them out. args.in_holidays keeps them in: then it is every weekday.
function Y.leave_out(read, args, env)
    if args.in_holidays or not read.repeats then read.school_days = nil end
    if read.school_days and read.also and #read.also > 0 and read.date and not read.school_off then
        -- Several weekdays, each for itself; what is said is the same for all of them.
        local starts, off, hint = {}, nil, nil
        for i, iso in ipairs({ read.date, unpack(read.also) }) do
            local one = { kind = read.kind, title = read.title, person_id = read.person_id, repeats = read.repeats, until_day = read.until_day, skips = read.skips, date = iso, school_days = true, but_school = read.but_school }
            Y.leave_out(one, args, env)
            starts[i] = one.date
            if one.school_off then off = one.school_off end
            if one.hint then hint = one.hint end
        end
        table.sort(starts)
        read.date = table.remove(starts, 1)
        read.also = starts
        if off then read.school_off = off end
        if hint then read.hint = hint end
        return
    end
    if not read.school_days or not read.date or read.school_off or read.kind ~= "todo" and read.kind ~= "event" then return end
    local days, off, first = {}, Y.free_rounds(env, read, read.date), read.date
    for _, iso in ipairs(read.skips or {}) do days[iso] = true end
    for _, one in ipairs(off) do for _, iso in ipairs(one.rounds) do days[iso] = true end end
    if #off == 0 then
        -- She asked for it by name, and nothing on the calendar says when that is.
        if read.but_school and #Y.free_days(env, env.today) == 0 then read.hint = Y.NO_HOLIDAYS end
        return
    end
    local list = FH.util.sorted_keys(days)
    -- What is counted in months keeps its first day: the 31st stays the 31st.
    local counted = D.REPEAT_MONTHS[read.repeats] or read.repeats == "yearly"
    local begins = D.next_round(first, read.repeats, first, table.concat(list, ", "), read.until_day)
    if not begins then return end
    if counted then begins = first end
    local skips = {}
    for _, iso in ipairs(list) do if iso > begins or counted and iso == first then skips[#skips + 1] = iso end end
    read.date, read.skips, read.school_off = begins, #skips > 0 and skips or nil, off
    read.hint = "Off while there is no school: " .. days_said(off, first, env.today) .. "."
end
Y.NO_HOLIDAYS = "No school holidays are on the calendar yet. Add them, for example “school holidays 29 March to 9 April”, and it is off then."

-- An entry that is there already is off in the school holidays from now on (`on`), or comes in them as well. `changes` are
-- those of its meta that are written with it. Returns the undos of the holidays, which remember what they left out, and
-- what to say.
function Y.set_term(kind, row, on, changes, env)
    local meta, ops, gone, key = {}, {}, {}, kind .. ":" .. U.int(row.id)
    for k, v in pairs(row.meta) do meta[k] = v end
    for k, v in pairs(changes) do if v == A.NONE then meta[k] = nil else meta[k] = v end end
    local field = kind == "note" and "due" or "date"
    local first = D.parse(meta[field]) and meta[field]:sub(1, 10) or env.today
    local one = { title = row.name, person_id = row.ownerId, repeats = meta.repeats or (kind == "group" and FH.rules.event_repeats(meta)), until_day = meta.repeats_until, kind = kind == "note" and "todo" or "event" }
    local series = kind == "note" and FH.rules.todo_series(meta) or first
    local off, by_row, days, all = on and Y.free_rounds(env, one, series > env.today and series or first) or {}, {}, {}, {}
    for _, free in ipairs(off) do by_row[free.row.id] = free end
    for _, free in ipairs(Y.free_days(env, env.today)) do
        if not all[free.row.id] then
            all[free.row.id] = true
            local noted, before = Y.left_out(free.row.meta), false
            for i = #noted, 1, -1 do
                if noted[i].key == key then
                    for _, iso in ipairs(noted[i].dates) do gone[iso] = true end
                    before = true
                    table.remove(noted, i)
                end
            end
            local now = by_row[free.row.id]
            if now then Y.note_down(noted, key, now.rounds) end
            if now or before then ops[#ops + 1] = A.set_meta("group", free.row, { skipped = Y.written(noted) or A.NONE }) end
        end
    end
    for _, free in ipairs(off) do for _, iso in ipairs(free.rounds) do days[iso] = true end end
    for _, field_name in ipairs({ "skips", "called_off" }) do
        local list = {}
        for iso in tostring(meta[field_name] or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do if not gone[iso] then list[iso] = true end end
        for iso in pairs(days) do list[iso] = true end
        local text = table.concat(FH.util.sorted_keys(list), ", ")
        if text ~= "" then changes[field_name] = text elseif meta[field_name] then changes[field_name] = A.NONE end
        meta[field_name] = text ~= "" and text or nil
    end
    -- The one that is due is on such a day: it waits for the first one after that.
    if kind == "note" and days[first] and meta.status ~= "done" then
        local nxt, step = A.next_due(meta, env.today)
        if nxt then for k, v in pairs(step) do changes[k] = v end end
    end
    changes.school_days = on or A.NONE
    return ops, on and (#off > 0 and " Off while there is no school: " .. days_said(off, first, env.today) .. "." or #Y.free_days(env, env.today) == 0 and " " .. Y.NO_HOLIDAYS or "") or ""
end

-- What a child goes to and what is for school was added (`ids`), and comes in the school holidays that are on the calendar:
-- the button for that, with what is said before it. nil when it does not, or when that was said.
function Y.term_offer(read, ids, first, env)
    if read.kind ~= "event" and read.kind ~= "todo" or not read.repeats or not first or read.school_days or read.ends_on then return nil end
    if not (read.kind == "event" and H.is_young(env, read.person_id)) and not (read.kind == "todo" and Y.for_school(env, { name = read.title, ownerId = read.person_id, meta = { repeats = read.repeats } })) then return nil end
    local days = { kind = read.kind, title = read.title, person_id = read.person_id, repeats = read.repeats, until_day = read.until_day }
    -- (What is for school by its name asks that at once, and not when the first holidays are there.)
    local named = (" " .. read.title:lower() .. " "):find("[^%a]school[^%a]") ~= nil
    local comes = #Y.free_rounds(env, days, first) > 0
    if Y.absence(read.title, env.people, read.person_id, read) or not comes and not named then return nil end
    local ops, rule = {}, read.kind == "todo" and "todo_due" or "event_date"
    for i, id in ipairs(ids) do ops[i] = { rule = rule, id = id } end
    return { text = comes and " It comes in the school holidays as well." or "", label = "Not in the school holidays", op = { op = "term_only", entries = ops } }
end

A.op("term_only", function(args, env)
    local ops, names, off = {}, {}, ""
    for i, one in ipairs(type(args.entries) == "table" and args.entries or {}) do
        if i > 7 or type(one) ~= "table" then A.fail("That cannot be done from here.") end
        local out = A.OPS.move({ op = "move", rule = one.rule, id = one.id, term = "1" }, env)
        A.join_undo(ops, out.undo)
        local name = out.message:match("^(.-): ")
        if name and not FH.util.contains(names, name) then names[#names + 1] = name end
        off = out.message:match(" Off while there is no school: .+$") or off
    end
    if #ops == 0 then A.fail("That cannot be done from here.") end
    return { message = (names[1] and FH.shopping.names(names) or "Done") .. ": not in the school holidays." .. off, undo = { op = "undo_all", ops = ops } }
end)

-- It was added as `id`: the holidays remember what they left out, so that it comes back with them. Returns the undos.
function Y.remember_off(read, kind, id, env)
    local ops = {}
    env.free_undo = env.free_undo or {}
    for _, one in ipairs(read.school_off or {}) do
        local dates = {}
        for _, iso in ipairs(one.rounds) do if iso > read.date then dates[#dates + 1] = iso end end
        if #dates > 0 then
            local list, key = Y.left_out(one.row.meta), U.int(one.row.id)
            Y.note_down(list, kind .. ":" .. U.int(id), dates)
            local undo = A.set_meta("group", one.row, { skipped = Y.written(list) })
            -- Of several lines typed at once each row has one undo.
            if env.free_undo[key] then A.one_undo(env.free_undo[key], undo) else
                env.free_undo[key] = undo
                ops[#ops + 1] = undo
            end
        end
    end
    return ops
end

-- The holidays were added, or have other days than before (`was`): what is every school day is off then. Returns the
-- undos, a sentence, and what repeats as it is by now; nil when there is nothing of the kind.
function Y.no_school(env, row, was)
    if Y.absence(row.name, env.people, row.ownerId, row.meta) ~= "school" then return nil end
    local data = Y.repeating(env)
    -- What this action has written already is not read back.
    for key, kind in pairs({ todos = "note", events = "group" }) do
        for _, one in ipairs(data and data[key].items or {}) do
            local known = env.settled and env.settled[kind .. one.id]
            if known then one.meta = known.meta end
        end
    end
    local list = data and Y.list(env, row, {}, {}, data)
    local noted, ops, names = Y.left_out(row.meta), {}, {}
    local lessons = {}
    for _, one in ipairs(list and list.rows or {}) do if one.kind == "group" and one.on and one.row.meta and Y.on_school_days(one.row.meta) then lessons[#lessons + 1] = one end end
    -- The bag that is packed for a lesson: on that day, or up to three before.
    local function goes_with_one(one, iso)
        for _, lesson in ipairs(one.kind == "note" and one.row.meta and not Y.daily(one.row.meta.repeats) and lessons or {}) do
            for _, on in ipairs(Y.goes_with(one.row.name, lesson.row.name) and lesson.rounds or {}) do if on >= iso and D.diff(iso, on) <= 3 then return true end end
        end
        return false
    end
    for _, one in ipairs(list and list.rows or {}) do
        local rounds, own = {}, one.row.meta and Y.on_school_days(one.row.meta)
        for _, iso in ipairs(one.rounds or {}) do if not (was and Y.on_its_days(was, iso)) and (own or goes_with_one(one, iso)) then rounds[#rounds + 1] = iso end end
        if (one.on or not own) and #rounds > 0 and one.row.meta and #ops < 60 then
            one.now, one.rounds = one.now and rounds[1] == one.rounds[1], rounds
            ops[#ops + 1] = Y.skip(one, list.from, list.to, env)
            Y.note_down(noted, Y.key(one), rounds)
            if not FH.util.contains(names, A.brief(one.row.name)) then names[#names + 1] = A.brief(one.row.name) end
        end
    end
    if #ops == 0 then return nil end
    ops[#ops + 1] = A.set_meta("group", row, { skipped = Y.written(noted) })
    return ops, " " .. FH.shopping.names(names) .. (#names > 1 and " are" or " is") .. " off then: no school.", data
end

-- Puts `ops` in front of those of `undo`, with one for each row.
function Y.with_undos(undo, ops)
    local all, out = undo.op == "undo_all" and undo.ops or { undo }, {}
    for _, op in ipairs(ops) do
        local same = nil
        for _, one in ipairs(all) do if one.op == "restore" and op.op == "restore" and one.kind == op.kind and one.id == op.id then same = one end end
        if same then A.one_undo(same, op) else out[#out + 1] = op end
    end
    for _, one in ipairs(all) do out[#out + 1] = one end
    return { op = "undo_all", ops = out }
end

-- "No school tomorrow" is no lesson of that name that is off.
local off_words, preview, saved, without_holidays = K.off_words, K.preview, K.saved, K.without_holidays
function K.off_words(title, people)
    if Y.no_school_on(title) then return nil end
    return off_words(title, people)
end

function K.without_holidays(read, args, env)
    without_holidays(read, args, env)
    Y.leave_out(read, args, env)
end

-- What says that it is left out has the way to have it in the holidays as well.
local function in_holidays(args) return { label = "Also in the holidays", op = K.again(args, { in_holidays = "1" }) } end
function K.preview(read, args, env)
    local ask = preview(read, args, env)
    if ask or not read.school_off or read.but_school then return ask end
    local out = { text = read.hint, choices = { in_holidays(args) } }
    out.choices[1].clears, read.hint = true, nil
    return out
end

function K.saved(read, args, env, id)
    local ask = saved(read, args, env, id)
    -- Whose job it is is asked before that.
    if ask or not read.school_off or read.but_school or read.kind == "todo" and not read.person_id and not read.with then return ask end
    local out = { text = " " .. read.hint, offer = in_holidays(args) }
    out.offer.op, read.hint = K.instead(read.kind, id, out.offer.op), nil
    return out
end
