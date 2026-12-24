-- The days of what comes every day, and what a line says of them: "homework only on Mondays", "no homework on Fridays",
-- "Jonas does the school run every Monday", while Mira has the other days. And what has no day at all: "pause climbing",
-- "climbing starts again on 5 March". The last words are for a line that names something that is there and says a change
-- the hub does not know: it asks, and adds nothing. K, C and A are wrapped here last of all.

local C, K, A, D, R, U = FH.capture, FH.asks, FH.actions, FH.dates, FH.when, FH.util
local TURNS = FH.rules.TURNS

local function opts_of(env) return { today = env.today, people = env.people, me = env.me } end
local function trimmed(text) return (U.trim(tostring(text or "")):gsub("[%.!]+$", "")) end
local function in_turns(with) return type(with) == "string" and with:sub(1, #TURNS) == TURNS end
local function carrier_of(rule) return rule == "todo_due" and "todo" or "event" end
local function new_one(one) return { label = "Make a new entry", set = { kind = carrier_of(one.rule) } } end

-- The one series that is called so, or nil where there is none, or more.
local function the_one(name, env)
    local out = nil
    for _, one in ipairs(name ~= "" and #name < 60 and K.series_named(name, C.all_mentioned(name, env.people), env, env.today) or {}) do
        if one.whole then
            if out then return nil end
            out = one
        end
    end
    return out
end

-- "Mondays and Thursdays", "weekends": { [1] = true, [4] = true }, how many, and whether that is said of every week.
local AND = R.set_of("and on the every")
local function days_in(text)
    local days, n, plural = {}, 0, false
    for word in text:lower():gsub("[,&]", " "):gmatch("%S+") do
        local day = R.WEEKDAYS[word] or R.WEEKDAYS[word:match("^(%a+day)s$") or ""]
        if word:find("^weekends?$") then
            days[6], days[0], n, plural = true, true, n + 2, true
        elseif word:find("^weekdays?$") then
            for i = 1, 5 do days[i] = true end
            n, plural = n + 5, true
        elseif day then
            days[day], n = true, n + 1
            if word:find("days$") then plural = true end
        elseif AND[word] then
            if word == "every" then plural = true end
        else return nil end
    end
    if n == 0 then return nil end
    return days, n, plural
end

local function named_days(days)
    local all = not days[0] and not days[6]
    for i = 1, 5 do all = all and days[i] or false end
    if all then return "weekdays" end
    return (K.names_of(days))
end

-- The weekdays something comes on, or nil where they change.
local function comes_on(one)
    local days = {}
    for _, at in ipairs(one.rows) do
        local freq = at.row.meta.repeats
        if freq == "daily" or freq == "weekdays" then
            if #one.rows > 1 then return nil end
            for i = freq == "daily" and 0 or 1, freq == "daily" and 6 or 5 do days[i] = true end
        elseif freq == "weekly" then days[D.weekday(at.round)] = true
        else return nil end
    end
    return days, one.rows[1].row.meta.repeats ~= "weekly"
end

-- What comes every day is on `days` from now on (Sunday is 0), an entry for each. With `who` one of the weekdays is
-- somebody's for good: { day, person_id } of a chore, { day, with } of what somebody takes a child to.
A.op("only_days", function(args, env)
    local rule = FH.rules.get(args.rule)
    if not rule or rule.id ~= "event_date" and rule.id ~= "todo_due" then A.fail("That cannot be done from here.") end
    local kind, want, n = rule.id == "todo_due" and "note" or "group", {}, 0
    for _, day in ipairs(type(args.days) == "table" and args.days or {}) do
        day = tonumber(day)
        if day and day >= 0 and day < 7 and day % 1 == 0 and not want[day] then want[day], n = true, n + 1 end
    end
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    local freq = row.meta.repeats
    if n == 0 or freq ~= "daily" and freq ~= "weekdays" then A.fail("It does not come every day any more. Reload the page.") end
    local begins = kind == "note" and FH.rules.todo_series(row.meta) or row.meta.date
    local only = D.parse(begins) and D.next_round(begins, freq, env.today, row.meta.skips, row.meta.repeats_until)
    if not only then A.fail("That one is over. Reload the page.") end
    local from, all, days = only, true, {}
    while not want[D.weekday(from)] do from = D.add(from, 1) end
    for i = 0, 6 do
        if want[i] ~= (i > 0 and i < 6 or nil) then all = false end
        if want[D.weekday(D.add(from, i))] then days[#days + 1] = D.add(from, i) end
    end
    local move = { op = "move", rule = rule.id, id = row.id, only = only, date = from ~= only and from or nil, span = "every", repeats = "weekly" }
    -- What comes on school days has the holidays off on each of them.
    local school, less = FH.away.on_school_days(row.meta), {}
    if school then move.term = "1" end
    for i = freq == "daily" and 0 or 1, freq == "daily" and 6 or 5 do if not want[i] then less[i] = true end end
    local who = type(args.who) == "table" and args.who or nil
    if all and not who then move.repeats = "weekdays"
    else
        for i = 2, #days do
            move.also = move.also or {}
            move.also[i - 1] = tostring(math.floor(D.weekday(days[i])))
        end
    end
    local shared, whose = nil, nil
    if who then
        local mine = FH.hub.person_in(env, row.ownerId)
        local taker = U.trim(tostring(who.with or ""))
        local person = kind == "note" and A.person(who.person_id, env) or nil
        if in_turns(row.meta.with) or kind == "note" and not person or kind == "group" and taker == "" then A.fail("That cannot be done from here.") end
        local names = person and mine and { mine.short, person.short } or nil
        if names then table.sort(names) end
        shared = { shares = names and table.concat(names, ", ") or nil }
        for _, iso in ipairs(days) do
            local his = D.weekday(iso) == tonumber(who.day)
            shared[D.weekday(iso)] = kind == "note" and { person_id = his and person.id or row.ownerId, with = not his and row.meta.with or nil } or { person_id = row.ownerId, with = his and taker or row.meta.with }
        end
        local on = tonumber(who.day) or 0
        whose = (person and person.short or taker) .. " every " .. D.short(D.add("2024-01-07", on)):match("^%a+")
    elseif in_turns(row.meta.with) and move.also then
        local owner, with = row.ownerId, row.meta.with
        if kind == "note" then owner, with = A.whose_round(row, only, env) end
        shared = A.turn_days({ kind = rule.carrier, repeats = "weekly", with = with, person_id = owner }, days, env)
    end
    if shared and move.also then
        local deal = { shares = shared.shares }
        for _, iso in ipairs(days) do deal[D.weekday(iso)] = shared[iso] or shared[D.weekday(iso)] end
        local first = deal[D.weekday(from)]
        move.with, move.shares = first.with or "", shared.shares or ""
        if kind == "note" then move.person_id = tostring(first.person_id or "") end
        env.deal = deal
    end
    local out = A.OPS.move(move, env)
    out.message = A.brief(row.name) .. ": " .. (whose and whose .. ", the other days as before" or n > 4 and next(less) and "no longer on " .. named_days(less) or "only on " .. named_days(want)) .. " from now on, next on " .. D.short(from, env.today) .. "."
        .. (shared and shared.said and " In turns: " .. shared.said .. "." or "")
    out.offer = nil
    return out
end)

-- "Every week" in the form of something daily has a box for each weekday, its own among them: without that one it begins
-- on the next that is ticked.
local move_op = A.OPS.move
A.OPS.move = function(args, env)
    if args.week_days ~= nil then
        local on = D.parse(args.date) and args.date or D.parse(args.only) and args.only or nil
        local days = type(args.also) == "table" and args.also or {}
        -- (None ticked: every week on the day it is on.)
        local more = args.span == "all" or D.parse(args.date) and args.date ~= args.only
        for _, key in ipairs({ "time", "time_to", "person_id", "with", "third", "name", "location", "repeats_until", "term", "let_go" }) do if args[key] ~= nil then more = true end end
        if on and args.repeats == "weekly" and #days > 0 and not more then
            return A.OPS.only_days({ rule = args.rule, id = args.id, days = days }, env)
        elseif on and args.repeats == "weekly" and #days > 0 then
            local first = on
            while not U.contains(days, tostring(math.floor(D.weekday(first)))) do first = D.add(first, 1) end
            local rest = {}
            for _, day in ipairs(days) do if tonumber(day) ~= D.weekday(first) then rest[#rest + 1] = day end end
            args.date, args.also, args.span = first ~= args.only and first or args.date, #rest > 0 and rest or nil, "every"
        end
        args.week_days = nil
    end
    return move_op(args, env)
end

-- What was stopped or has ended comes again as it was, from a day on. What is over keeps its past.
A.op("begin_again", function(args, env)
    local rule = FH.rules.get(args.rule)
    if not rule or rule.id ~= "event_date" and rule.id ~= "todo_due" then A.fail("That cannot be done from here.") end
    local kind, from, ops, name, first = rule.id == "todo_due" and "note" or "group", A.need_date(args.date), {}, nil, nil
    for i, id in ipairs(type(args.ids) == "table" and args.ids or {}) do
        local row = i <= 7 and A.entry(kind, id, rule.carrier, env.tax, true) or A.fail("That cannot be done from here.")
        local begins = kind == "note" and FH.rules.todo_series(row.meta) or row.meta.date
        local on = D.parse(begins) and (row.meta.repeats or "") ~= "" and D.next_round(begins, row.meta.repeats, from)
        if not on then A.fail("That cannot be done from here.") end
        local meta = {}
        for k, v in pairs(row.meta) do meta[k] = v end
        for _, k in ipairs({ "repeats_until", "skips", "called_off", "repeat_from", "moved", "usually", "done_on", "done_by", "done_undo", "rounds", "ends_on", "bins_of", "given", "series" }) do meta[k] = nil end
        meta[rule.field] = on
        if kind == "note" then meta.status = "open" end
        ops[#ops + 1] = { op = "remove", carrier = rule.carrier, id = A.copy_of(kind, row, meta, row.ownerId, env).id }
        name = row.name
        if not first or on < first then first = on end
    end
    if #ops == 0 then A.fail("That cannot be done from here.") end
    return { message = A.brief(name) .. " goes on, next on " .. D.short(first, env.today) .. ".", undo = { op = "undo_all", ops = ops } }
end)

-- ---------------------------------------------------------------------------
-- What a line says
-- ---------------------------------------------------------------------------

local ON_DAYS = {
    { "^(.-%S)%s+[iI]?s?%s*[oO]nly%s+(%S.*)$", "only" }, { "^(.-%S)%s+[jJ]ust%s+[oO]n%s+(%S.*)$", "only" }, { "^(.-%S)%s+[oO]n%s+(%S.*)%s+[oO]nly$", "only" },
    { "^(.-%S),?%s+[eE]xcept%s+(%S.*)$", "not" }, { "^(.-%S),?%s+[bB]ut%s+[nN]ot%s+(%S.*)$", "not" }, { "^(.-%S)%s+[iI]?s?%s*[nN]o%s+longer%s+(%S.*)$", "not" },
    { "^(.-%S)%s+[iI]?s?%s*[nN]ot%s+(%S.*)$", "not", true }, { "^[nN]o%s+more%s+(.-%S)%s+[oO]n%s+(%S.*)$", "not" }, { "^[nN]o%s+(.-%S)%s+[oO]n%s+(%S.*)$", "not", true },
}
-- "Homework only on Mondays", "make the beds except Sundays".
local function on_its_days(said, env, daily_only)
    local bare, n = said:gsub("%s+[fF]rom%s+now%s+on$", "")
    for _, form in ipairs(ON_DAYS) do
        local name, text = bare:match(form[1])
        local days, _, plural = nil, nil, nil
        if name then days, _, plural = days_in(text) end
        local one = days and (plural or n > 0 or not form[3]) and the_one(name, env) or nil
        local has, daily = nil, nil
        if one then has, daily = comes_on(one) end
        if has and daily == daily_only then
            local want, list, less = {}, {}, false
            for i = 0, 6 do
                local on = form[2] == "only" and days[i] or form[2] == "not" and has[i] and not days[i] or false
                if on then want[i], list[#list + 1] = true, i end
                if on ~= (has[i] or false) then less = true end
            end
            if #list == 0 then return nil end
            local title, ids = A.brief(one.title), {}
            for i = 2, #one.rows do ids[i - 1] = one.rows[i].row.id end
            if not less then return { kind = "move", title = one.title, says = title .. " is only on " .. named_days(want) .. " already", asks = "Something else?", choices = { new_one(one) } } end
            return { kind = "move", title = one.title, says = title .. " " .. (form[2] == "not" and "not on " .. named_days(days) or "only on " .. named_days(want)) .. " from now on", asks = "Something else?", choices = { new_one(one) },
                op = { op = daily and "only_days" or "on_days", rule = one.rule, id = one.rows[1].row.id, also = #ids > 0 and ids or nil, days = list } }
        end
    end
    return nil
end

-- "Jonas does the school run every Monday", which is Mira's every school day; "Mira does the dishwasher on Mondays from
-- now on", which is Lena's every Monday.
local function has_the_day(said, env, daily_only)
    local bare, n = said:gsub("%s+[fF]rom%s+now%s+on$", "")
    local job, text = bare:match("^(%a+%s+%S.-)%s+[oO]n%s+(%S+)$")
    if not job then job, text = bare:match("^(%a+%s+%S.-)%s+([eE]very%s+%S+)$") end
    local who = job and C.person_named(env.people, job:match("^%a+"):lower())
    local days, count, plural = nil, nil, nil
    if who then days, count, plural = days_in(text) end
    if not days or count ~= 1 or not plural and n == 0 then return nil end
    local day = next(days)
    local iso, given = D.add(env.today, (day - D.weekday(env.today)) % 7), nil
    -- (In the holidays there is no school run.)
    for i = 0, 7 do
        given = given or K.gives(job, env, D.add(iso, 7 * i))
        if given and not given.op then given = nil end
    end
    local op = given and given.op
    if not op or op.op ~= "move" or op.date then return nil end
    local kind = op.rule == "todo_due" and "note" or "group"
    local row = A.entry(kind, op.id, carrier_of(op.rule), env.tax)
    local freq, title = row.meta.repeats, A.brief(row.name)
    local named = D.long(D.add("2024-01-07", day)):match("^%a+") .. "s"
    local one = { rule = op.rule }
    if (freq ~= "weekly") ~= daily_only then return nil end
    if freq == "weekly" and D.parse(op.only) then
        local change = { span = "every" }
        for k, v in pairs(op) do change[k] = v end
        return { kind = "move", title = row.name, says = "Give “" .. title .. "” on " .. named .. " to " .. who.name:match("^%S+") .. ", from now on", op = change, asks = "Something else?", choices = { new_one(one) } }
    end
    if freq ~= "daily" and freq ~= "weekdays" or in_turns(row.meta.with) then return nil end
    local list, others = {}, nil
    for i = freq == "daily" and 0 or 1, freq == "daily" and 6 or 5 do list[#list + 1] = i end
    if kind == "note" then others = FH.hub.person_in(env, row.ownerId) elseif (row.meta.with or "") ~= "" then others = { short = row.meta.with } end
    if kind == "group" and (op.with or "") == "" then return nil end
    return { kind = "move", title = row.name, says = "“" .. title .. "” on " .. named .. ": " .. who.name:match("^%S+") .. ", from now on" .. (others and ". " .. others.short .. " the other days" or ""),
        op = { op = "only_days", rule = op.rule, id = row.id, days = list, who = { day = day, person_id = kind == "note" and tostring(who.id) or nil, with = kind == "group" and op.with or nil } },
        asks = "Something else?", choices = { new_one(one) } }
end

local OPEN = {
    "^[pP]ause%s+(%S.*)$", "^(.-%S)%s+[iI]s%s+[pP]aused$", "^(.-%S)%s+[pP]aused$", "^(.-%S)%s+[iI]s%s+[oO]n%s+[hH]old$", "^(.-%S)%s+[oO]n%s+[hH]old$", "^[pP]ut%s+(.-%S)%s+[oO]n%s+[hH]old$",
    "^[nN]o%s+(.-%S)%s+[uU]ntil%s+[fF]urther%s+[nN]otice$", "^[nN]o%s+(.-%S)%s+[fF]or%s+[nN]ow$", "^[nN]o%s+(.-%S)%s+[fF]or%s+[tT]he%s+[tT]ime%s+[bB]eing$", "^[nN]o%s+(.-%S)%s+[fF]or%s+a%s+while$",
}
-- "Pause climbing", and nobody knows for how long.
local function for_how_long(said, env)
    if K.says_day(said, env.today) then return nil end
    for _, form in ipairs(OPEN) do
        local name = said:match(form)
        local one = name and the_one(name:gsub("^[tT]he%s+", ""), env) or nil
        if one then
            local choices, ids = {}, {}
            for i = 2, #one.rows do ids[i - 1] = one.rows[i].row.id end
            for _, weeks in ipairs({ 2, 4 }) do
                local text = "no " .. one.title .. " for " .. weeks .. " weeks"
                local off = K.cancelled(C.parse(text, opts_of(env)), env, text)
                if off and off.op then choices[#choices + 1] = { label = weeks .. " weeks", op = off.op, clears = true } end
            end
            choices[#choices + 1] = { label = "Until I say so", op = { op = "stop_series", rule = one.rule, id = one.rows[1].row.id, also = #ids > 0 and ids or nil, date = env.today }, clears = true }
            return { kind = "move", title = one.title, says = "Pause " .. A.brief(one.title) .. ": until when?", asks = "“" .. A.brief(one.title) .. " starts again” brings it back.", choices = choices }
        end
    end
    return nil
end

local AGAIN = { "^(.-%S)%s+[sS]tarts%s+again%s*(.*)$", "^(.-%S)%s+[bB]egins%s+again%s*(.*)$", "^(.-%S)%s+[iI]s%s+back%s+on%s*(.*)$", "^(.-%S)%s+[iI]s%s+on%s+again%s*(.*)$", "^(.-%S)%s+[iI]s%s+back%s*(.*)$",
    "^(.-%S)%s+[rR]esumes%s*(.*)$", "^[rR]esume%s+(.-%S)%s+([oOfF][nr]%S*%s+%S.*)$", "^[rR]esume%s+(.-%S)()$", "^[rR]estart%s+(.-%S)()$" }
-- "Climbing starts again on 5 March", and it has ended.
local function begins_again(said, env)
    local name, on = nil, nil
    for _, form in ipairs(AGAIN) do if not name then name, on = said:match(form) end end
    if not name or #name > 60 or name:find('["\\]') or the_one(name, env) then return nil end
    local from = env.today
    if type(on) == "string" and on ~= "" then
        local read = C.parse("x " .. on:gsub("^[fF]rom%s+", "on "), opts_of(env))
        if U.trim(read.title) ~= "x" or not read.date or read.date < env.today then return nil end
        from = read.date
    end
    for _, rule in ipairs({ FH.rules.get("event_date"), FH.rules.get("todo_due") }) do
        local clause = FH.rules.entity_clause(rule.carrier, env.tax)
        local found = clause and mah.db.mrql_query(clause .. ' AND name = "' .. name .. '"', { limit = 100, scope = "global" })
        local rows, last = {}, nil
        for _, row in ipairs(found and found.items or {}) do
            local meta = type(row.meta) == "table" and row.meta or {}
            if row.name:lower() == name:lower() and (meta.repeats or "") ~= "" and not meta.round_of and D.parse(meta.repeats_until) and meta.repeats_until <= env.today then
                rows[#rows + 1] = row
                if not last or meta.repeats_until > last then last = meta.repeats_until end
            end
        end
        local ids, seen = {}, {}
        for _, row in ipairs(rows) do
            local day = tostring(row.meta.repeats) .. D.weekday(row.meta[rule.field] or last)
            if D.diff(row.meta.repeats_until, last) < 7 and not seen[day] and #ids < 7 then ids[#ids + 1], seen[day] = row.id, true end
        end
        if #ids > 0 then
            return { kind = "move", title = rows[1].name, says = A.brief(rows[1].name) .. " goes on as it was, from " .. D.short(from, env.today) .. " on", op = { op = "begin_again", rule = rule.id, ids = ids, date = from },
                asks = "Something else?", choices = { new_one({ rule = rule.id }) } }
        end
    end
    return nil
end

-- "Jonas can't hoover on Saturday" is "can't do the hoover", where that is a chore.
local function cannot(said, env)
    local who, word, verb, rest = said:match("^(%a+)%s+([cC][aA][nN]%S*)%s+(%a+)(.*)$")
    if not who or not (word:lower() == "cannot" or word:lower():find("^can.?.?.?t$")) or verb:lower() == "do" or not C.person_named(env.people, who:lower()) or not the_one(verb, env) then return nil end
    return who .. " " .. word .. " do the " .. verb .. rest
end

-- A change, by its words, of something that is there, and not one that the hub knows: it says so before it is there twice.
local CHANGE = R.set_of("only except but not no can't cannot cant won't doesn't instead later earlier again paused pause resume resumes swap swaps skip skips skipped different longer anymore less often off stops stop starts changes changed")
local SAYS_NOTHING = R.set_of("is are on at in to from now the a an of for and this next every each week weeks day days time times does do has have will be it any more please other another more than with by")
local function not_understood(said, env)
    local change, left = false, {}
    for word in said:gsub("[,:;]", " "):gmatch("%S+") do
        local key = word:lower():gsub("’", "'")
        if CHANGE[key] then change = true
        elseif not (SAYS_NOTHING[key] and #left == 0 or C.person_named(env.people, key) or R.WEEKDAYS[key] or R.WEEKDAYS[key:match("^(%a+day)s$") or ""] or key:find("^week%a*$") or key:find("%d") or key == "today" or key == "tomorrow" or key == "tonight") then
            left[#left + 1] = word
        end
    end
    while #left > 0 and SAYS_NOTHING[left[#left]:lower()] do left[#left] = nil end
    local one = change and #left > 0 and the_one(table.concat(left, " "), env) or nil
    if not one then return nil end
    local first = nil
    for _, at in ipairs(one.rows) do if not first or at.round < first then first = at.round end end
    return { kind = "move", title = one.title, says = A.brief(one.title) .. " is there already, next on " .. D.short(first, env.today) .. ": what changes?",
        asks = "Say it another way, change it behind ⋯ on its row, or:", choices = { { label = "Make a new entry", op = { op = "capture", text = said, kind = carrier_of(one.rule), touched = "kind" }, clears = true } } }
end

local move = K.move
function K.move(text, env, day, office, this_week)
    local said = not day and not office and not this_week and #tostring(text or "") < 100 and trimmed(text) or nil
    if not said or said == "" or said:find("[\n%?]") then return move(text, env, day, office, this_week) end
    local there = on_its_days(said, env, true) or has_the_day(said, env, true) or for_how_long(said, env)
    if there then return there end
    local again = cannot(said, env)
    return again and move(again, env, day, office, this_week) or move(text, env, day, office, this_week) or on_its_days(said, env, false) or has_the_day(said, env, false) or begins_again(said, env)
end

local cancelled = K.cancelled
function K.cancelled(read, env, text)
    local said = trimmed(text)
    local plain = said:gsub("%s+[fF]or%s+the%s+next%s+(%w+%s+%a+)$", " for %1")
    if plain ~= said then return cancelled(C.parse(plain, opts_of(env)), env, plain) end
    return cancelled(read, env, text)
end

-- ("Lena waters the cactus every Monday" is "water the cactus", and hers: it keeps its name when it is somebody else's.)
local parse, HERS = C.parse, R.set_of("his her their")
function C.parse(text, opts)
    local read = parse(text, opts)
    if read.kind ~= "todo" or not read.repeats or not read.person_name then return read end
    local who, verb, rest = read.title:match("^(%a+)%s+(%a+)%s+(%S.*)$")
    if not who or HERS[rest:lower():match("^%a+") or ""] or who:lower() ~= read.person_name:match("^%S+"):lower() then return read end
    local plain = K.plain_verb(verb:lower())
    read.called = read.title
    if verb:lower() == "does" then read.title = rest:gsub("^the%s+", "")
    elseif plain and plain ~= verb:lower() and C.begins_job(R.words_of(plain .. " it")) then read.title = plain .. " " .. rest end
    return read
end

K.not_understood = not_understood
