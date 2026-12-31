-- FH.asks, how often something comes that is there already: "climbing every two weeks from now on", "change the bedding
-- every week instead", "climbing on Mondays and Thursdays from January", "climbing until end of June", "climbing ends at
-- 18:30". What only has the name of a series, "bedding every 3 weeks", is asked before it is there twice.
local K, C, A, D, R = FH.asks, FH.capture, FH.actions, FH.dates, FH.when
local move, preview, saved = K.move, K.preview, K.saved

local WEEKS = { weekly = true, biweekly = true, three_weekly = true, four_weekly = true, five_weekly = true, six_weekly = true, eight_weekly = true }

local function opts_of(env, today, kind) return { today = today or env.today, people = env.people, me = env.me, kind = kind } end

local function names_a_weekday(text)
    for word in text:lower():gmatch("%a+") do
        if #word > 2 and word ~= "sun" and word ~= "sat" and (R.WEEKDAYS[word] or R.WEEKDAYS[word:match("^(%a+day)s$")]) then return true end
    end
    return false
end

-- The to-dos and events that repeat and have this name, one for each series, with an entry for every weekday it has:
-- { rule, title, owner, whole, rows = { { row, round, begins }, ... } }. `whole` when those words are all of its name.
-- `from` is the day from which it is to change, `but` the entry that was added just now.
local function series_named(name, named, env, from, but)
    local words, n = K.telling(name, env.people)
    if n == 0 then return {} end
    local list, tax = {}, env.tax
    for key, carrier in pairs({ events = "event", todos = "todo" }) do
        local head = FH.rules.entity_clause(carrier, tax)
        if head then list[#list + 1] = { key = key, query = head .. ' AND meta.repeats != ""' .. (key == "todos" and " AND " .. FH.rules.TODO_OPEN or "") .. " ORDER BY id ASC", complete = true } end
    end
    if #list == 0 then return {} end
    local data, found, whole, seen = FH.hub.fetch(list), {}, false, {}
    for _, rule in ipairs({ FH.rules.get("event_date"), FH.rules.get("todo_due") }) do
        local chore = rule.id == "todo_due"
        for _, row in ipairs((data[chore and "todos" or "events"] or {}).items or {}) do
            local own, m = K.telling((tostring(row.name):gsub(":.*$", "")), env.people)
            -- (What somebody has for a week is a part of it, and no series of its own.)
            local fits = type(row.meta) == "table" and (row.meta.repeats or "") ~= "" and not row.meta.round_of and row.id ~= but and not K.is_gone(env, row.id) and D.parse(row.meta[rule.field]) and true or false
            for word in pairs(words) do fits = fits and own[word] or false end
            local key = rule.id .. " " .. tostring(row.id)
            fits, seen[key] = fits and not seen[key], true
            if fits and #named > 0 then
                fits = false
                for _, p in ipairs(named) do fits = fits or row.ownerId == p.id or #C.all_mentioned(tostring(row.name), { p }) > 0 end
            end
            if fits then
                if chore then row = FH.rules.as_of(row, env.today, env.people) end
                local meta = row.meta
                local begins = chore and FH.rules.todo_series(meta) or meta.date:sub(1, 10)
                local start = chore and meta.due:sub(1, 10) or env.today
                local round = D.next_round(begins, meta.repeats, start > from and start or from, meta.skips, meta.repeats_until)
                if chore and start >= from then round = start end
                if round then
                    local same, whose = nil, chore and FH.rules.whose(meta, row.ownerId, env.people) or tostring(row.ownerId)
                    for _, one in ipairs(found) do if one.rule == rule.id and one.title:lower() == row.name:lower() and one.whose == whose and WEEKS[meta.repeats] and WEEKS[one.rows[1].row.meta.repeats] then same = one end end
                    if not same then
                        -- "Litter box" is "Clean the litter box", and "piano" is not "Practise piano".
                        local verb = K.telling(tostring(row.name):match("^%S+") or "", env.people)
                        local job = chore and m == n + 1 and n > 1 and next(verb) ~= nil and not words[next(verb)]
                        same = { rule = rule.id, title = row.name, owner = row.ownerId, whose = whose, whole = m == n, job = job, rows = {} }
                        found[#found + 1] = same
                    end
                    -- A Thursday that has another time from March on is two entries: the one that comes next.
                    local there = nil
                    for i, one in ipairs(same.rows) do if meta.series and one.row.meta.series == meta.series and D.weekday(one.begins) == D.weekday(begins) then there = i end end
                    if not there then same.rows[#same.rows + 1] = { row = row, round = round, begins = begins }
                    elseif round < same.rows[there].round then same.rows[there] = { row = row, round = round, begins = begins } end
                    whole = whole or m == n
                end
            end
        end
    end
    -- "Swimming" is that one, before it is "Swimming badge".
    local out = {}
    for _, one in ipairs(found) do
        if one.whole or not whole then
            table.sort(one.rows, function(a, b) return a.round < b.round end)
            out[#out + 1] = one
        end
    end
    return out
end

local function days_text(one)
    local set, n = {}, 0
    for _, at in ipairs(one.rows) do
        if at.row.meta.repeats ~= "weekly" then return FH.hub.repeats_label(at.row.meta.repeats, at.round, at.row.meta.school_days) or "again and again" end
        if not set[D.weekday(at.begins)] then set[D.weekday(at.begins)], n = true, n + 1 end
    end
    return "every " .. (K.names_of(set))
end

-- Several changes of one thing as one, each a "move" or the end of one of its weekdays.
A.op("new_rhythm", function(args, env)
    local ops, first, name, offer = {}, nil, nil, nil
    for i, op in ipairs(type(args.ops) == "table" and args.ops or {}) do
        if i > 7 or type(op) ~= "table" or op.op ~= "move" and op.op ~= "stop_series" then A.fail("That cannot be done from here.") end
        local rule = FH.rules.get(op.rule)
        if not rule or rule.id ~= "event_date" and rule.id ~= "todo_due" then A.fail("That cannot be done from here.") end
        local kind = rule.id == "todo_due" and "note" or "group"
        local row = A.entry(kind, op.id, rule.carrier, env.tax)
        name = name or row.name
        -- What is packed for it goes along.
        local before, day_now = kind == "group" and { name = row.name, meta = row.meta }, A.date(op.date)
        if before and op.op == "stop_series" then offer = A.and_offer(offer, A.stop_too(before, day_now or env.today, env))
        elseif before and D.parse(op.repeats_until) then offer = A.and_offer(offer, A.stop_too(before, D.add(op.repeats_until, 1), env))
        elseif before and op.repeats and op.repeats ~= row.meta.repeats and op.only and not (day_now and day_now ~= op.only) then offer = A.and_offer(offer, A.rhythm_too(before, op.only, op.repeats, env))
        elseif before and op.only and day_now and day_now ~= op.only then offer = A.and_offer(offer, A.move_too(nil, before, op.only, D.diff(op.only, day_now), env)) end
        if op.op == "stop_series" then
            for _, undo in ipairs(K.ends_now(rule, kind, row, env, op.date)) do A.join_undo(ops, undo) end
        else
            local day = op.date or op.only
            if not first or day < first then first = day end
            A.join_undo(ops, A.OPS.move(op, env).undo)
        end
    end
    if #ops == 0 then A.fail("That cannot be done from here.") end
    return { message = A.brief(name) .. ": " .. A.text(args.says, 100) .. (first and ", next on " .. D.short(first, env.today) or "") .. ".", undo = { op = "undo_all", ops = ops }, offer = offer }
end)

-- It is on the weekdays of `want` ({ [weekday] = its first date }): what is on one of them stays, another entry moves to a
-- day that is missing, and what is left over ends.
local function on_weekdays(one, want, from, env)
    local ops, kept, spare, missing, starts = {}, {}, {}, {}, nil
    local first = nil
    for _, at in ipairs(one.rows) do
        local on = D.weekday(at.begins)
        if at.row.meta.repeats == "weekly" and want[on] and not kept[on] then
            kept[on], first = true, first or at
        else spare[#spare + 1] = at end
    end
    for i = 1, 7 do if want[i % 7] and not kept[i % 7] then missing[#missing + 1] = i % 7 end end
    table.sort(missing, function(x, y) return want[x] < want[y] end)
    local function move_it(at, date, more)
        ops[#ops + 1] = { op = "move", rule = one.rule, id = at.row.id, only = at.round, date = date ~= at.round and date or nil, span = "every",
            repeats = at.row.meta.repeats ~= "weekly" and "weekly" or nil, also = more, also_was = more and {} or nil }
        if not starts or date < starts then starts = date end
    end
    local moved = {}
    while #spare > 0 and #missing > 0 do
        local at = table.remove(spare, 1)
        moved[#moved + 1] = { at = at, date = want[table.remove(missing, 1)] }
    end
    local more = nil
    for _, on in ipairs(missing) do
        more = more or {}
        more[#more + 1] = tostring(on)
        if not starts or want[on] < starts then starts = want[on] end
    end
    for i, it in ipairs(moved) do move_it(it.at, it.date, i == 1 and more or nil) end
    if more and #moved == 0 then move_it(first, first.round, more) end
    for _, at in ipairs(spare) do ops[#ops + 1] = { op = "stop_series", rule = one.rule, id = at.row.id, date = from or env.today } end
    return ops, starts or first and first.round
end

-- What the rhythm of `read` makes of a series: { label, op }, or { there } when it is like that.
-- `day` is true where the line names the day it comes on; `from` the day from which it is to be so.
local function changed(one, read, env, day, from)
    local rule, school = one.rule, read.school_days == true
    local first, freq = one.rows[1], read.repeats
    -- "Every week" is on the day it has.
    if freq == "weekly" and not day and first.row.meta.repeats == "weekly" then return { there = true } end
    if read.also and not (day and freq == "weekly") then return nil end
    local ops, starts, label = {}, nil
    if day and freq == "weekly" then
        local want = {}
        for _, iso in ipairs({ read.date, unpack(read.also or {}) }) do want[D.weekday(iso)] = want[D.weekday(iso)] or iso end
        label = "every " .. (K.names_of(want))
        ops, starts = on_weekdays(one, want, from, env)
    else
        label = FH.hub.repeats_label(freq, day and read.date or first.round, school)
        local value = school and freq == "weekdays" and A.SCHOOL_DAYS or freq
        for i, at in ipairs(label and label ~= days_text(one) and one.rows or {}) do
            if i == 1 or WEEKS[freq] and not day then
                local date = day and read.date or at.round
                -- Ticked today: two days from now, and not tomorrow.
                if not day and not from and rule == "todo_due" and at.row.meta.done_on == env.today and at.round < D.add(env.today, 7) then
                    -- Of what stays on its weekday it is counted from the round that was ticked, and not from the day of the tick.
                    local had, has = D.REPEAT_DAYS[at.row.meta.repeats], D.REPEAT_DAYS[freq]
                    if had and has and had % 7 == 0 and has % 7 == 0 then date = D.add(at.round, has - had)
                        while date <= env.today do date = D.add(date, 7) end
                    else date = D.next_repeat(env.today, freq, D.add(env.today, 1)) or date end
                end
                ops[#ops + 1] = { op = "move", rule = rule, id = at.row.id, only = at.round, date = date ~= at.round and date or nil, repeats = value, span = "every" }
                if not starts or date < starts then starts = date end
            else
                ops[#ops + 1] = { op = "stop_series", rule = rule, id = at.row.id, date = from or env.today }
            end
        end
    end
    if not label then return nil end
    -- With an hour it is for all that stay.
    local time = read.time and (read.either and K.near(read.time, { time = first.row.meta.time }) or read.time) or nil
    if #ops == 0 then
        -- "Swimming Mondays 17:30 from February", and it is every Mon at 17:00.
        for _, at in ipairs(time and one.rows or {}) do
            if at.row.meta.time ~= time then ops[#ops + 1] = { op = "move", rule = rule, id = at.row.id, only = at.round, time = time, time_to = read.time_to, end_said = read.time_to and true or nil, span = "every" } end
        end
        if #ops == 0 then return { there = true } end
        local says = "at " .. time
        return { label = says .. " instead of " .. (first.row.meta.time or "no time"), says = says, starts = ops[1].only, op = { op = "new_rhythm", ops = ops, says = says } }
    end
    for _, op in ipairs(time and ops or {}) do if op.op == "move" then op.time, op.time_to, op.end_said = time, read.time_to, read.time_to and true or nil end end
    if time then label = label .. " at " .. time end
    return { label = label .. " instead of " .. days_text(one), says = label, starts = starts, op = { op = "new_rhythm", ops = ops, says = label } }
end

-- The answer to a line that means one of these series: { kind = "move", ... }, or which one of them.
local function answer(all, text, env, make)
    local choices = {}
    for _, one in ipairs(all) do
        local out = #choices < 6 and make(one)
        if out then
            local owner = FH.hub.person_in(env, one.owner)
            choices[#choices + 1] = { out = out, one = one, owner = owner and " · " .. owner.short or "" }
        end
    end
    if #choices == 0 then return nil end
    local only = #choices == 1 and choices[1] or nil
    if only and only.out.choices then return { kind = "move", title = only.one.title, says = only.out.says, choices = only.out.choices, asks = only.out.asks } end
    if only then
        return { kind = "move", title = only.one.title, op = only.out.op, says = only.out.line or A.brief(only.one.title) .. (only.out.there and " is " .. days_text(only.one) .. " already." or ": " .. only.out.label .. (only.out.starts and ", from " .. D.short(only.out.starts, env.today) or "")) }
    end
    local out = {}
    for _, it in ipairs(choices) do
        if it.out.op then out[#out + 1] = { label = A.brief(it.one.title) .. " " .. (it.out.says or it.out.label) .. it.owner, op = it.out.op, clears = true } end
    end
    return #out > 0 and { kind = "move", title = text, says = "Which one?", choices = out, asks = "Tap the one that is meant:" } or nil
end

-- "Climbing every two weeks from now on": the line without what says that it is a change, and the day it begins, or nil.
local function change_in(text, env)
    local t, marked = " " .. FH.util.trim(text):gsub("[%.!]+$", "") .. " ", false
    local function drop(pattern, by)
        local out, n = t:gsub(pattern, by or " ", 1)
        if n > 0 then t, marked = out, true end
    end
    drop("^%s*[fF]rom%s+now%s+on,?%s+")
    drop("%s+[fF]rom%s+now%s+on%s+$")
    drop("%s+[iI]nstead%s+$")
    drop("%s+[iI]nstead%s+of%s+[eE]very%s+.+$")
    drop("%s+[iI]nstead%s+of%s+%a+ly%s+$")
    drop("^%s*[cC]hange%s+(.-)%s+to%s+([eE]very%s)", " %1 %2")
    drop("^%s*[cC]hange%s+(.-)%s+to%s+(%a+ly%s)", " %1 %2")
    drop("%s+[iI]s%s+now%s+")
    drop("%s+[iI]s%s+(only%s+every%s)", " %1")
    drop("%s+[nN]ow%s+([eE]very%s)", " %1")
    drop("%s+[oO]nly%s+([eE]very%s)", " %1")
    drop("%s+[iI]s%s+([eE]very%s)", " %1")
    drop("%s+[aA]re%s+([eE]very%s)", " %1")
    drop("%s+[nN]ow%s+$")
    -- "From January on".
    local bare, day = t:match("^%s*(%S.-)%s+[fF]rom%s+(%S.-)%s*$")
    if not bare then day, bare = t:match("^%s*[fF]rom%s+(%S.-)%s+[oO]n,?%s+(%S.-)%s*$") end
    local from = day and K.first_day((day:gsub("%s+[oO]n$", "")), env) or nil
    if day and not from then return nil end
    if from then t = " " .. bare .. " " end
    if not marked and not from then return nil end
    -- "Football is on Thursdays".
    local on = names_a_weekday(t) and not t:lower():find("%severy%s")
    if on then t = t:gsub("%s+[iI]s%s+([oO]n%s)", " %1", 1) end
    return FH.util.trim(t), marked, from, on
end

local function new_rhythm(text, env)
    local bare, marked, from, on = change_in(text, env)
    if not bare or #bare < 5 then return nil end
    local read = C.parse(bare, opts_of(env, from))
    if on and not read.repeats then read = C.parse(bare:gsub("%s+[oO]n%s+", " every ", 1), opts_of(env, from)) end
    if not read.repeats or not read.date or read.more or read.ends_on or read.until_day then return nil end
    local day = names_a_weekday(bare) or tostring(read.repeats):find("^month") ~= nil and bare:find("%d") ~= nil
    -- Another weekday from now on is what the rest here knows, and "every Monday from January" may be one more.
    local weekday = day and read.repeats == "weekly"
    if weekday and not marked and not on then return nil end
    local all = series_named(read.title, C.all_mentioned(bare, env.people), env, from or env.today)
    if weekday and not from then
        for i = #all, 1, -1 do
            local often = false
            for _, at in ipairs(all[i].rows) do often = often or at.row.meta.repeats == "weekly" end
            if often then table.remove(all, i) end
        end
    end
    -- Without "from now on" it has to be the name, and not only a word of it.
    if not marked then for i = #all, 1, -1 do if not all[i].whole then table.remove(all, i) end end end
    return answer(all, text, env, function(one) return changed(one, read, env, day, from) end)
end

K.series_named = series_named

-- What is changed on the way is two entries or more: of a series { rule, title, owner, rows } the part that runs just
-- before the day `stop`, or itself. "Stop piano after 24 March" is about the Wednesdays that begin in February.
function K.running_then(one, stop, env)
    for _ = 1, 6 do
        local ended, later = nil, nil
        for _, at in ipairs(one.rows) do
            local last = D.parse(at.row.meta.repeats_until) and at.row.meta.repeats_until:sub(1, 10)
            if not last or last >= D.add(stop, -1) then return one end
            if not ended or last > ended then ended = last end
        end
        for _, nxt in ipairs(ended and series_named(one.title, {}, env, D.add(ended, 1)) or {}) do
            local rows = {}
            for _, at in ipairs(nxt.rows) do if at.round < stop then rows[#rows + 1] = at end end
            if #rows > 0 and nxt.whole and nxt.rule == one.rule and nxt.owner == one.owner and nxt.title:lower() == one.title:lower() then
                later = setmetatable({ rows = rows }, { __index = nxt })
            end
        end
        if not later then return one end
        one = later
    end
    return one
end

-- "Climbing until end of June" and "climbing ends at 18:30": of what comes again and has this name.
local function ends(text, env)
    local t, always = " " .. FH.util.trim(text):gsub("[%.!]+$", "") .. " ", 0
    if t:lower():find("%severy%s") then return nil end
    for _, words in ipairs({ "%s+[fF]rom%s+now%s+on%s+$", "^%s*[fF]rom%s+now%s+on,?%s+" }) do
        local n
        t, n = t:gsub(words, " ", 1)
        always = always + n
    end
    local name, rest = nil, nil
    for _, words in ipairs({ "[iI]s%s+[oO]n%s+[uU]ntil", "[iI]s%s+[uU]ntil", "[gG]oes%s+[oO]n%s+[uU]ntil", "[gG]oes%s+[uU]ntil", "[uU]ntil", "[nN]ow%s+ends", "[eE]nds", "[fF]inishes" }) do
        if not name then name, rest = t:match("^%s*(%S.-)%s+" .. words .. "%s+(%S.-)%s*$") end
    end
    -- "Football off until 10 January" is a pause.
    if not name or #name > 60 or name:lower():find("%soff$") or name:lower():find("%scancelled$") then return nil end
    rest = rest:gsub("^[oO]n%s+", ""):gsub("^[aA]t%s+", ""):gsub("^[iI]n%s+", "")
    local clock = C.parse("x at " .. rest, opts_of(env, nil, "event"))
    local bare_clock = rest:find("^%d%d?[:%.]?%d?%d?%s*[ap]?m?$") and clock.time and FH.util.trim(clock.title) == "x" and clock.time or nil
    local day = not bare_clock and C.parse("x until " .. rest, opts_of(env, nil, "event")) or nil
    local last = day and FH.util.trim(day.title) == "x" and not day.time and (day.ends_on or day.until_day or day.date) or nil
    if not bare_clock and not (last and last > env.today) then return nil end
    -- "Climbing ends 4 February" is known, and "homework until Friday" is a deadline.
    if last and not t:lower():find("%suntil%s") then return nil end
    -- Its name alone, without a day of its own.
    if K.says_day(name, env.today) then return nil end
    local all = series_named(name, C.all_mentioned(name, env.people), env, env.today)
    for i, one in ipairs(last and all or {}) do all[i] = K.running_then(one, D.add(last, 1), env) end
    for i = #all, 1, -1 do if not all[i].whole or all[i].rule ~= "event_date" or bare_clock and not all[i].rows[1].row.meta.time then table.remove(all, i) end end
    return answer(all, text, env, function(one)
        local ops, to, final = {}, bare_clock, nil
        -- What was changed on the way ends with its later part.
        if not to and #one.rows > 1 then
            local ids, left = {}, {}
            for i, at in ipairs(one.rows) do ids[i] = at.row.id end
            local last_ones = K.last_parts(FH.rules.get(one.rule), "group", ids, D.add(last, 1), env)
            for _, at in ipairs(one.rows) do if FH.util.contains(last_ones, at.row.id) then left[#left + 1] = at end end
            one = setmetatable({ rows = left }, { __index = one })
        end
        if to and to <= one.rows[1].row.meta.time and tonumber(to:sub(1, 2)) < 12 then to = string.format("%02d", tonumber(to:sub(1, 2)) + 12) .. to:sub(3) end
        if to and to <= one.rows[1].row.meta.time then return nil end
        for i, at in ipairs(one.rows) do
            ops[i] = { op = "move", rule = one.rule, id = at.row.id, only = at.round, span = "every" }
            if to then ops[i].time, ops[i].time_to = at.row.meta.time, to else
                ops[i].repeats_until = last
                local rounds = D.occurrences(at.begins, at.row.meta.repeats, at.round, D.add(last, 1), at.row.meta.skips, at.row.meta.repeats_until)
                local mine = rounds[#rounds]
                if mine and not (final and final > mine) then final = mine end
            end
        end
        local says = "until " .. (to or D.short(last, env.today))
        local op = { op = "new_rhythm", ops = ops, says = says }
        if not to then return final and { line = "Stop " .. A.brief(one.title) .. " after " .. D.short(final, env.today), says = says, op = op } or nil end
        if always > 0 then return { label = says .. " from now on", says = says .. " from now on", op = op } end
        local once = { op = "move", rule = one.rule, id = ops[1].id, only = ops[1].only, time = ops[1].time, time_to = to, span = "once" }
        return { says = A.brief(one.title) .. " " .. says .. ": when?", asks = "Tap what is meant:", label = says, op = op,
            choices = { { label = "Only " .. D.short(ops[1].only, env.today), op = once, clears = true }, { label = "From now on", op = op, clears = true } } }
    end)
end

local inside = false
FH.FORGETS[#FH.FORGETS + 1] = function() inside = false end
function K.move(text, env, day, office, this_week)
    local said = tostring(text or "")
    if not (day or office or this_week) and #said <= 100 and said:lower():find("%soff%s+until%s") then
        local paused = move(said:gsub("%s+[iI]s%s+([oO]ff%s+[uU]ntil%s)", " %1", 1):gsub("%s+[oO]ff%s+[uU]ntil%s", " paused until ", 1), env)
        if paused and paused.op then return paused end
    end
    if not (inside or day or office or this_week) and #said <= 100 and not said:find("[\n%?]") then
        inside = true
        local fine, there = pcall(function() return new_rhythm(said, env) or ends(said, env) end)
        inside = false
        if not fine then error(there, 0) end
        if there then return there end
    end
    -- "No swimming on Monday" once more: nothing to add.
    if not (day or office or this_week) and #said <= 100 and said:lower():find("^%s*no%s+%a") and not said:find("[\n%?]") then
        local read = C.parse(said, opts_of(env))
        local off = read.kind == "todo" and read.date and not (read.repeats or read.more or read.time) and K.off_already(read, env) or nil
        if off then return { kind = "move", title = off.row.name, says = A.brief(off.row.name) .. " is off on " .. D.short(read.date, env.today) .. " already." } end
    end
    return move(text, env, day, office, this_week)
end

-- "Swimming Mondays 17:30" while "Swimming" is every Mon at 17:00, "pay rent on the 3rd of every month" while it is on the
-- 1st: the same series with another hour, day of the month or first day, { one, text, label, op }.
local function another_time(read, args, env, but)
    local text, monthly = A.text(args.text, A.LINE_MAX), read.repeats == "monthly"
    if not (monthly or WEEKS[read.repeats]) or read.also or tostring(read.with):find(FH.rules.TURNS, 1, true) == 1 then return nil end
    local named = read.person_id and { { id = read.person_id, name = read.person_name or "" } } or {}
    -- "From February": what comes before that stays.
    local later = text:lower():find("%sfrom%s") and read.date > env.today
    local from = later and (monthly and read.date:sub(1, 8) .. "01" or read.date) or env.today
    local one, at = nil, nil
    for _, series in ipairs(series_named(read.title, named, env, from, but)) do
        for _, entry in ipairs(series.whole and series.rows or {}) do
            if entry.row.meta.repeats == read.repeats and (monthly or D.weekday(entry.round) == D.weekday(read.date)) then
                if one then return nil end
                one, at = series, entry
            end
        end
    end
    if not one then return nil end
    local has, time = at.row.meta.time or "", nil
    -- An hour for what never had one is no other hour.
    if read.time and has ~= "" then time = read.either and K.near(read.time, { time = has }) or read.time end
    if time == has then time = nil end
    local date, to = nil, time
    -- "Pay rent every month" names no day.
    local names_day = monthly and text:gsub("%d%d?[:%.]%d%d", " "):gsub("%d+%s?[ap]m", " "):find("%d")
    if names_day and read.date:sub(9) ~= at.round:sub(9) then
        -- The rent of January stays in January.
        date = at.round:sub(1, 8) .. read.date:sub(9)
        if not D.parse(date) or date < env.today then date = read.date end
        to = "the " .. D.ordinal(read.date:sub(9)) .. (time and " at " .. time or "")
    end
    if not to then return nil end
    local as_it_is = days_text(one) .. (has ~= "" and " at " .. has or "") .. (date and " on the " .. D.ordinal(at.round:sub(9)) or "")
    local op = { op = "move", rule = one.rule, id = at.row.id, only = at.round, date = date, time = time, time_to = time and read.time_to or nil, end_said = read.time_to and true or nil, span = "every" }
    return { one = one, op = op, clock = true, label = "Change " .. (#one.rows > 1 and D.short(at.round):match("^%a+") or "it") .. " to " .. to .. (later and " from " .. D.short(date or at.round, env.today) or ""),
        text = "“" .. A.brief(one.title) .. "” is there already, " .. as_it_is .. ".", twice = " It was there already, " .. as_it_is .. ", so now it is there twice." }
end

-- "Bedding every 3 weeks", and it is there every 2 weeks: that one, and what it would be.
local function there_already(read, args, env, but)
    if read.kind ~= "todo" and read.kind ~= "event" or not read.repeats or not read.date or read.more or read.until_day or read.ends_on or read.explicit then return nil end
    if tostring(args.touched or ""):find("kind", 1, true) or #(read.title or "") < 3 or K.bin_day(read, env) then return nil end
    local all = series_named(read.title, read.person_id and { { id = read.person_id, name = read.person_name or "" } } or {}, env, env.today, but)
    for i = #all, 1, -1 do if not (all[i].whole or all[i].job) then table.remove(all, i) end end
    local another = another_time(read, args, env, but)
    if another then return another end
    if #all ~= 1 then return nil end
    local text = A.text(args.text, A.LINE_MAX)
    -- "Descale kettle every 2 weeks", and "Descale the kettle" comes every 2 weeks.
    local as_it_is = all[1].whole and #all[1].rows == 1 and all[1].rows[1] or nil
    if as_it_is and all[1].title:lower() ~= read.title:lower() and as_it_is.row.meta.repeats == read.repeats and (not read.time or read.time == as_it_is.row.meta.time)
        and (read.repeats ~= "weekly" or D.weekday(as_it_is.begins) == D.weekday(read.date)) then
        return { one = all[1], text = "“" .. A.brief(all[1].title) .. "” is there already, " .. days_text(all[1]) .. "." }
    end
    local day = names_a_weekday(text) or tostring(read.repeats):find("^month") ~= nil and text:find("%d") ~= nil
    local out = changed(all[1], read, env, day, nil)
    -- "Judo every Tuesday 15:00" with its hour is one more of the kind.
    if not out or not out.op or read.time and read.repeats == "weekly" and all[1].rows[1].row.meta.repeats == "weekly" then return nil end
    -- ("Swimming on Saturdays", and it is every weekday: that is not there twice.)
    local comes = read.repeats ~= "weekly"
    for _, entry in ipairs(all[1].rows) do
        local days = FH.read.parts.weekdays_of(entry.row.meta.repeats, entry.begins, D.parse(entry.row.meta.ends_on) and entry.row.meta.ends_on or nil)
        if not days or days[D.weekday(read.date)] then comes = true end
    end
    return { one = all[1], op = out.op, twice = comes and all[1].title:lower() == read.title:lower() and " It was there already, " .. days_text(all[1]) .. ", so now it is there twice." or nil, text = "“" .. A.brief(all[1].title) .. "” is there already, " .. days_text(all[1]) .. ".", label = "Change it to " .. out.says }
end

function K.preview(read, args, env)
    local ask = preview(read, args, env)
    -- "Water filter", and nothing else: what is there of that name.
    if not ask and read.kind == "todo" and not (read.date or read.repeats or read.time or read.person_id or read.more or read.also or read.explicit) and tostring(args.touched or "") == "" then
        local all = #(read.title or "") > 3 and series_named(read.title, {}, env, env.today) or {}
        local one = #all == 1 and (all[1].whole or all[1].job) and all[1] or nil
        if one and one.rule == "todo_due" then
            return { text = "“" .. A.brief(one.title) .. "” is there already, " .. days_text(one) .. ", next on " .. D.short(one.rows[1].round, env.today) .. ".", choices = { { label = "Don't add it again", op = { op = "keep_old", name = one.title }, clears = true } } }
        end
    end
    local first = ask and ask.choices and ask.choices[1]
    if ask and not (first and first.op and first.op.op == "keep_old") then return ask end
    local there = there_already(read, args, env)
    if not there then return ask end
    local keep = first or { label = "Don't add it again", op = { op = "keep_old", name = there.one.title }, clears = true }
    if not there.op then return { text = there.text, choices = { keep } } end
    return { text = there.text, choices = { { label = there.label, op = there.op, clears = true }, keep } }
end

function K.saved(read, args, env, id)
    local there = there_already(read, args, env, id)
    -- Mondays and Thursdays are two entries on purpose.
    if there and not there.op then return { text = " " .. there.text, double = true } end
    if there and (there.clock or not (read.repeats == "weekly" and there.one.rows[1].row.meta.repeats == "weekly")) then return { text = there.twice or " " .. there.text, double = true, offer = { label = there.label, op = K.instead(read.kind, id, there.op) } } end
    return saved(read, args, env, id)
end
