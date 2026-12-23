-- FH.asks, a line about something that comes again and again: "judo at 16:00 from now on", "no more climbing after
-- 4 Feb", "Lena does the bins from now on", "Jonas takes Theo to judo from now on". What is there already changes, and
-- nothing is written beside it. And a new activity that would begin in the school holidays.

local K, A, D, C, R = FH.asks, FH.actions, FH.dates, FH.capture, FH.when
local move, cancelled, preview, saved = K.move, K.cancelled, K.preview, K.saved

-- The line without "from now on", or nil when it does not say so.
local function for_good(text)
    text = FH.util.trim(text):gsub("[%.!]+$", "")
    return text:match("^(.-%S),?%s+[fF]rom%s+[nN]ow%s+[oO]n$") or text:match("^[fF]rom%s+[nN]ow%s+[oO]n,?%s+(.+)$")
end

-- The series of `whose` (or anybody's) in the calendar by these words, as K.series gives them.
local function lessons(words, whose, env)
    if #words == 0 then return {} end
    local found, theirs = K.find(words, whose, env, env.today, D.add(env.today, K.AHEAD))
    local out = {}
    for _, one in ipairs(theirs and K.series(found) or {}) do if one.item.rule == "event_date" then out[#out + 1] = one end end
    return out
end

-- ---------------------------------------------------------------------------
-- Who takes Theo to judo
-- ---------------------------------------------------------------------------

-- "Jonas takes Theo to judo", "Helga picks Theo up from judo": he goes along to all that are still to come.
local function takes(text, env)
    local child, by = C.fetching(text, env.people)
    if not child or not by or by.id == child.id then return nil end
    local place = text:match("%s[tT]o%s+(.+)$") or text:match("%s[fF]rom%s+(.+)$")
    local choices, there = {}, nil
    for _, one in ipairs(place and lessons(K.words_for(place, env.people), { child }, env) or {}) do
        local item = one.item
        if item.owner_id == child.id then
            if not item.turns and #(item.company or {}) == 1 and item.company[1] == by.id then
                there = item
            else
                choices[#choices + 1] = { label = A.brief(item.title) .. ": " .. by.short .. " goes along, from " .. D.short(item.date, env.today) .. " on", clears = true,
                    op = { op = "move", rule = "event_date", id = item.stands_for or item.id, only = item.usual_day or item.date, span = "every", with = by.short } }
            end
        end
    end
    if #choices == 0 then return there and { kind = "move", title = there.title, says = by.short .. " goes along to " .. A.brief(there.title) .. " already." } or nil end
    if #choices == 1 then return { kind = "move", title = text, op = choices[1].op, says = choices[1].label } end
    return { kind = "move", title = text, says = "Which one?", choices = choices, asks = "Tap the one that is meant:" }
end

-- "Mira and Jonas take turns taking Theo to judo", and judo is there: they take turns from now on.
local function turns(text, env)
    local rest, names, whose = C.goes_in_turns(text, { today = env.today, people = env.people, me = env.me })
    if not rest then return nil end
    local read = C.parse(rest, { today = env.today, people = env.people, me = env.me, kind = "event", single = true })
    if read.kind ~= "event" or read.also or read.until_day or read.ends_on then return nil end
    local there = {}
    for _, one in ipairs(lessons(K.words_for(read.title, env.people), { whose[1] }, env)) do
        local item, on = one.item, nil
        for _, iso in ipairs(one.rounds) do on = on or read.date and D.weekday(iso) == D.weekday(read.date) or nil end
        -- Another hour or weekday may be another course.
        if item.owner_id == whose[1].id and (not read.date or on) and (not read.time or read.time == item.time) and #K.words_for(item.title, env.people) == #K.words_for(read.title, env.people) then there[#there + 1] = item end
    end
    local item = #there == 1 and there[1]
    if not item then return nil end
    return { kind = "move", title = item.title, says = A.brief(item.title) .. ": " .. FH.shopping.names(names) .. " in turns, from " .. D.short(item.date, env.today) .. " on",
        op = { op = "move", rule = "event_date", id = item.stands_for or item.id, only = item.usual_day or item.date, span = "every", takes = names[1], with = FH.rules.TURNS .. names[2], third = #names > 2 and table.concat(names, ", ", 3) or nil } }
end

-- ---------------------------------------------------------------------------
-- Whose chore it is
-- ---------------------------------------------------------------------------

-- "Takes" is "take" and "empties" is "empty": the verb of a chore as its name has it.
local function plain(verb)
    if verb == "does" then return "do" end
    local stem = verb:match("^(%a+)ies$")
    if stem then return stem .. "y" end
    return verb:match("^(%a+[sxo])es$") or verb:match("^(%a+[cs]h)es$") or verb:match("^(%a+[^s])s$")
end
-- These say nothing about which chore it is.
local LIGHT = { ["do"] = true, take = true, put = true, bring = true, make = true, handle = true, get = true, carry = true }
local BINS = { bins = true, bin = true, rubbish = true, trash = true, garbage = true }
local SMALL = R.set_of("the a an my our out up off in away is are do take put bring to of")

-- The words that tell which chore a name or a line means, each as { [word] = true }, and how many.
local function telling(text, people)
    local out, n = {}, 0
    for word in text:lower():gmatch("[%w\128-\255]+") do
        if not SMALL[word] and not C.mentioned(word, people) and not out[word] then out[word], n = true, n + 1 end
    end
    return out, n
end

-- The one open chore that comes again and that these words mean, as a row, or the home whose bin day it is; nil for
-- none and for several.
local function chore_named(verb, what, env)
    local words, n = telling(what, env.people)
    local head = FH.rules.entity_clause("todo", env.tax)
    if n == 0 or not head then return nil end
    local found, bins = {}, true
    for word in pairs(words) do bins = bins and BINS[word] or false end
    for _, row in ipairs(FH.hub.fetch({ { key = "todos", query = head .. " AND " .. FH.rules.TODO_OPEN .. " ORDER BY id ASC", complete = true } }).todos.items) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local name = tostring(row.name or "")
        local own = telling((name:gsub(":.*$", "")), env.people)
        local whole = (meta.repeats or "") ~= ""
        for word in pairs(words) do whole = whole and own[word] or false end
        -- "Lena brushes the cat" is not "Feed the cat".
        local first = name:lower():match("^%a+") or ""
        if whole and (LIGHT[verb] or first == verb or not C.begins_job(R.words_of(name:lower()))) then
            local same = nil
            for i, other in ipairs(found) do if meta.series and other.meta.series == meta.series then same = i end end
            if not same then found[#found + 1] = row elseif tostring(meta.due) < tostring(found[same].meta.due) then found[same] = row end
        end
    end
    if #found == 1 then return FH.rules.as_of(found[1], env.today, env.people) end
    if #found > 0 or not bins or not LIGHT[verb] then return nil end
    local homes = {}
    for _, row in ipairs(FH.hub.fetch({ { key = "homes", query = FH.rules.entity_clause("residence", env.tax) .. " ORDER BY name ASC", complete = true } }).homes.items) do
        if type(row.meta) == "table" and type(row.meta.trash_days) == "table" and #row.meta.trash_days > 0 then homes[#homes + 1] = row end
    end
    return nil, #homes == 1 and homes[1] or nil
end

-- "Lena does the bins", "Jonas cleans the litter box": who has it and what is said of it, { p, label, op, there }.
-- `date` is the round that is meant, nil for all from now on.
local function gives(text, env, date)
    local w = R.words_of(text)
    local p = w[1] and not w[1].key:find("['\226]") and C.person_named(env.people, w[1].key)
    if w[1] and w[1].key == "i" then p = env.me end
    local verb = p and w[3] and (w[1].key == "i" and w[2].key or plain(w[2].key))
    if not verb or #w > 9 then return nil end
    local what = {}
    for i = 3, #w do what[#what + 1] = w[i].raw end
    local row, home = chore_named(verb, table.concat(what, " "), env)
    if home then
        if not date then return { p = p, label = "Give Bins out to " .. p.short, op = { op = "bins", id = home.id, person_id = tostring(p.id) } } end
        if not FH.util.contains(home.meta.trash_days, D.weekday_name(date)) then return nil end
        return { p = p, label = "Give Bins out on " .. D.short(date, env.today) .. " to " .. p.short, op = { op = "move", rule = "bin_day " .. date, id = home.id, person_id = tostring(p.id), only = date, span = "once" } }
    end
    if not row then return nil end
    local meta, name = row.meta, A.brief((row.name:gsub(":.*$", "")))
    -- "Give “Take the bins out” to Jonas", and "Give Bins out to Jonas".
    if C.begins_job(R.words_of(name:lower())) then name = "“" .. name .. "”" end
    local in_turns = tostring(meta.with):find(FH.rules.TURNS, 1, true) == 1
    local often = FH.hub.repeats_label(meta.repeats, meta.due) or "again and again"
    if date then
        if not D.parse(meta.due) or date < meta.due or D.next_round(FH.rules.todo_series(meta), meta.repeats, date, meta.skips, meta.repeats_until) ~= date then return nil end
        return { p = p, label = "Give " .. name .. " on " .. D.short(date, env.today) .. " to " .. p.short, op = { op = "move", rule = "todo_due", id = row.id, person_id = tostring(p.id), only = date, span = "once" } }
    end
    if row.ownerId == p.id and not in_turns and (meta.usually or "") == "" then return { p = p, there = name .. " is " .. p.short .. "'s already, " .. often .. ".", name = row.name } end
    local company = FH.util.contains(FH.rules.company(meta.with, env.people), p.id)
    return { p = p, label = "Give " .. name .. " to " .. p.short, often = often,
        op = { op = "move", rule = "todo_due", id = row.id, person_id = tostring(p.id), span = "every", with = (in_turns or company or meta.with == FH.rules.ALL_OF_US) and "" or nil } }
end

-- ---------------------------------------------------------------------------
-- From now on
-- ---------------------------------------------------------------------------

function K.move(text, env, day, office, this_week)
    if office or this_week then return move(text, env, day, office, this_week) end
    local bare = for_good(text)
    local there = turns(bare or text, env)
    if there then return there end
    if not bare then return move(text, env, day) end
    there = takes(bare, env)
    if there then return there end
    local given = gives(bare, env)
    if given then return { kind = "move", title = bare, op = given.op, says = given.there or given.label .. ", from now on" } end
    there = move(bare .. " from now on", env, day)
    if there then return there end
    -- "Judo at 16:00", "judo on Thursdays": the day and the time stand behind the name.
    for before, behind in bare:gmatch("()%s+()") do
        there = move(bare:sub(1, before - 1) .. " moved to " .. bare:sub(behind), env, day)
        if there and there.op and there.op.only then
            there.op.span, there.says = "every", there.says:gsub(", only this time$", ", from then on")
            return there
        end
        -- It is at 16:00 already.
        if there and there.kind == "move" and not there.op and not there.choices then return there end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- No more climbing after 4 February
-- ---------------------------------------------------------------------------

-- What ends, and the first day without it: "no more climbing after 4 Feb", "judo ends 4 Feb", "last climbing on 4 Feb".
-- As a line that `stops` in 37-asks reads, or nil.
local function ends(text, env)
    text = FH.util.trim(text):gsub("[%.!]+$", "")
    local lower, what, how, on = text:lower(), nil, nil, nil
    local function part(from, to) return from and text:sub(from, to - 1) end
    for _, words in ipairs({ "^no%s+more%s+()(.-)()%s+(after)%s+()(.+)$", "^no%s+more%s+()(.-)()%s+(from)%s+()(.+)$", "^no%s+more%s+()(.-)()%s+(as%s+of)%s+()(.+)$", "^stop%s+()(.-)()%s+(after)%s+()(.+)$", "^%a+%s+stops%s+()(.-)()%s+(after)%s+()(.+)$",
        "^()(.-)()%s+ends?%s+(on)%s+()(.+)$", "^()(.-)()%s+ends?%s+(after)%s+()(.+)$", "^()(.-)()%s+ends?%s+()()(.+)$", "^last%s+()(.-)()%s+(on)%s+()(.+)$", "^last%s+()(.-)()%s+(is%s+on)%s+()(.+)$", "^last%s+()(%a+)()%s+()()(%d.+)$" }) do
        local from, _, to, lead, at = lower:match(words)
        if from and not what then what, how, on = part(from, to), lead, text:sub(at) end
    end
    if not what or #what < 3 then return nil end
    -- Whose it is stays with it: "Lena stops climbing after 4 Feb".
    local stop = (text:match("^(%a+)%s+[sS]tops%s") or "") .. " stops "
    local first = how == "from" or tostring(how):find("^as") ~= nil
    for i, name in ipairs(D.MONTH_NAMES) do
        if on:lower() == name:lower() or #on > 2 and #on < 5 and name:lower():sub(1, #on) == on:lower() then
            -- After February is from March on.
            return stop .. what .. " from " .. (first and name or D.MONTH_NAMES[i % 12 + 1])
        end
    end
    local read = C.parse("x on " .. on, { today = env.today, people = {}, kind = "event", single = true })
    if FH.util.trim(read.title) ~= "x" or not read.date or read.time or read.repeats or read.ends_on or read.also then return nil end
    return stop .. what .. " on " .. (first and read.date or D.add(read.date, 1))
end

function K.cancelled(read, env, text)
    local line = ends(tostring(text), env)
    if line then
        local there = cancelled(C.parse(line, { today = env.today, people = env.people, me = env.me }), env, line)
        if there and (there.choices or there.op and there.op.op == "stop_series") then return there end
    end
    return cancelled(read, env, text)
end

-- "Stop judo" ends it after the next time. That one need not be, either.
function K.stop_now(op, env)
    if op.op ~= "stop_series" or op.date or op.rule ~= "event_date" then return nil end
    local days = {}
    for i, id in ipairs({ op.id, unpack(op.also or {}) }) do
        local meta = A.entry("group", id, "event", env.tax).meta
        days[i] = D.next_round(meta.date, FH.rules.event_repeats(meta), env.today, meta.skips, meta.repeats_until)
        if not days[i] or meta.date >= env.today then return nil end
    end
    table.sort(days)
    return { label = "Stop now, without " .. K.days_text(days, env), op = { op = "stop_series", rule = op.rule, id = op.id, also = op.also, date = env.today }, clears = true }
end

-- ---------------------------------------------------------------------------
-- It would begin in the holidays
-- ---------------------------------------------------------------------------

-- "Theo swimming every Friday 15:00", and there is no school until 6 January: the first round after that, as
-- { label, date, text }. Only of what a child does.
local function after_holidays(read, env)
    if read.kind ~= "event" or not read.repeats or not read.date or read.also or read.more or read.ends_on or not FH.hub.is_young(env, read.person_id) or FH.away.sort_of(read.title, env.people, read.person_id) then return nil end
    local query, stop = FH.hub.events_query(env.tax, read.date, { ahead = 1, grid_from = read.date, grid_to = D.add(read.date, 1) }), nil
    for _, row in ipairs(query and FH.hub.fetch({ { key = "events", query = query, complete = true } }).events.items or {}) do
        local meta = type(row.meta) == "table" and row.meta or {}
        if D.parse(meta.ends_on) and D.parse(meta.date) and meta.date <= read.date and meta.ends_on >= read.date and not (stop and stop >= meta.ends_on)
            and FH.away.sort_of(row.name, env.people, row.ownerId, meta.with) == "school" and (not row.ownerId or row.ownerId == read.person_id) then stop = meta.ends_on:sub(1, 10) end
    end
    local on = stop and D.next_round(read.date, read.repeats, D.add(stop, 1), nil, read.until_day)
    return on and { label = "Start " .. D.short(on, env.today), date = on, text = "School holidays until " .. D.short(stop, env.today) .. "." } or nil
end

-- ---------------------------------------------------------------------------
-- The question
-- ---------------------------------------------------------------------------

-- "Jonas takes the bins out", with or without a day, while that is a chore already.
local function habit(read, args, env)
    if read.kind ~= "todo" or read.repeats or read.also or read.more or read.explicit or read.time or tostring(args.touched or ""):find("kind", 1, true) then return nil end
    -- The day is read, and is no part of the chore.
    return gives((read.person_name and A.text(args.text):lower():find("^" .. R.first_word(read.person_name):lower() .. "%s") and not read.title:lower():find("^" .. R.first_word(read.person_name):lower() .. "%s") and R.first_word(read.person_name) .. " " or "") .. read.title, env, read.date)
end

-- "Jonas takes Theo to judo" is one time, and may as well be meant for all of them.
local function each_time(op)
    if type(op) ~= "table" or op.op ~= "move" or op.rule ~= "event_date" or not op.only or not op.with or op.span or op.date then return nil end
    return { op = "move", rule = op.rule, id = op.id, only = op.only, with = op.with, span = "every" }
end

function K.preview(read, args, env)
    local given = habit(read, args, env)
    if given and given.there then return { text = given.there, choices = { { label = "Don't add it again", op = { op = "keep_old", name = given.name }, clears = true } } } end
    if given then return { text = "It is a chore already" .. (given.often and ", " .. given.often or "") .. ".", choices = { { label = given.label .. (read.date and "" or ", from now on"), op = given.op, clears = true } } } end
    local ask = preview(read, args, env)
    local now = ask and read.kind == "move" and read.op and K.stop_now(read.op, env)
    if now then return { text = "Or:", choices = { now, unpack(ask.choices) } } end
    local all = ask and #(ask.choices or {}) == 1 and each_time(ask.choices[1].op)
    if all then ask.choices = { { label = ask.choices[1].label .. ", this time", op = ask.choices[1].op, clears = true }, { label = "From now on", op = all, clears = true } } end
    local touched = tostring(args.touched or "")
    local later = not ask and not touched:find("date", 1, true) and after_holidays(read, env)
    return later and { text = later.text, choices = { { label = later.label, set = { date = later.date } } } } or ask
end

function K.saved(read, args, env, id)
    local given = habit(read, args, env)
    if given and given.there then return { text = " " .. given.there, double = true, offer = { label = "Remove the new one", op = { op = "delete", carrier = read.kind, id = id } } } end
    if given and given.op then
        return { text = " It is a chore already" .. (given.often and ", " .. given.often or "") .. ".", double = true, offer = { label = given.label .. (read.date and "" or ", from now on"), op = K.instead(read.kind, id, given.op) } }
    end
    local ask = saved(read, args, env, id)
    local offer = ask and ask.offer
    local all = offer and offer.op and offer.op.op == "instead" and each_time(offer.op.run)
    if all then ask.offer = { choices = { { label = offer.label .. ", this time", op = offer.op }, { label = "From now on", op = K.instead(read.kind, id, all) } } } end
    if ask then return ask end
    local later = not tostring(args.touched or ""):find("date", 1, true) and after_holidays(read, env)
    return later and { text = " " .. later.text, offer = { label = later.label, op = { op = "move", rule = "event_date", id = id, only = read.date, date = later.date, span = "every" } } } or nil
end
