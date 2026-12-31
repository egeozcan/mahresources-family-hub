-- FH.asks, a line about something that comes again and again: "judo at 16:00 from now on", "no more climbing after
-- 4 Feb", "Lena does the bins from now on", "Jonas takes Theo to judo from now on". What is there already changes, and
-- nothing is written beside it. And a new activity that would begin in the school holidays.

local K, A, D, C, R, U = FH.asks, FH.actions, FH.dates, FH.capture, FH.when, FH.ui
local move, cancelled, preview, saved = K.move, K.cancelled, K.preview, K.saved

-- The line without "from now on", wherever it stands, or nil when it does not say so.
local function for_good(text)
    text = " " .. FH.util.trim(text):gsub("[%.!]+$", "") .. " "
    local bare, n = text:gsub(",?%s+[fF]rom%s+[nN]ow%s+[oO]n,?%s+", " ", 1)
    return n > 0 and bare:find("%S") and FH.util.trim(bare) or nil
end

-- "Football moved to 18:00", "move football to 18:00" and "football is now at 18:00" are "football 18:00" where it is
-- said from now on.
local function without_moved(bare)
    local text = " " .. bare .. " "
    text = text:gsub("^%s+[mM]ove%s+(.-)%s+to%s+", " %1 "):gsub("^%s+[cC]hange%s+(.-)%s+to%s+", " %1 "):gsub("^%s+[pP]ut%s+(.-)%s+on%s+", " %1 on ")
    text = text:gsub(",?%s+has%s+moved%s", " moved "):gsub(",?%s+is%s+moved%s", " moved "):gsub(",?%s+was%s+moved%s", " moved "):gsub(",?%s+has%s+changed%s", " changed ")
    for _, verb in ipairs({ "moved", "moves", "changed", "changes", "goes", "switches", "switched" }) do text = text:gsub(",?%s+" .. verb .. "%s+to%s+", " ") end
    for _, verb in ipairs({ "moved", "will be", "takes place", "starts", "begins", "is" }) do text = text:gsub(",?%s+" .. verb:gsub(" ", "%%s+") .. "%s+(%S+)", function(nxt) return (nxt == "at" or nxt == "on" or nxt == "now" or nxt == "every" or nxt == "only" or nxt == "not" or nxt == "no") and " " .. nxt or nil end) end
    text = text:gsub("%s+now%s+", " "):gsub("^(%s+%S+)%s+has%s+", "%1 ")
    return FH.util.trim(text)
end

-- The series of `whose` (or anybody's) in the calendar by these words, as K.series gives them. With `chores` the to-dos
-- as well, where no event is called that.
local function lessons(words, whose, env, chores)
    if #words == 0 then return {} end
    local found, theirs = K.find(words, whose, env, env.today, D.add(env.today, K.AHEAD))
    local out = {}
    for _, one in ipairs(theirs and K.series(found) or {}) do if one.item.rule == "event_date" or chores then out[#out + 1] = one end end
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
-- Handball on Monday, Wednesday and Friday
-- ---------------------------------------------------------------------------

-- What comes on several weekdays is an entry for each. `ops` changes them one by one, as one change.
A.op("each_day", function(args, env)
    local ops, days, name, clash, off = {}, {}, nil, "", ""
    for i, one in ipairs(type(args.ops) == "table" and args.ops or {}) do
        if i > 7 or type(one) ~= "table" or one.op ~= "move" then A.fail("That cannot be done from here.") end
        local out = A.OPS.move(one, env)
        A.join_undo(ops, out.undo)
        off = out.message:match(" Off while there is no school: .+$") or out.message:match(" No school holidays are on the calendar yet.+$") or off
        days[i], name = one.only or "", out.message:match("^(.-): ") or name
        local busy = out.message:match(" At that time .+$")
        if busy and not clash:find(busy, 1, true) then clash = clash .. busy end
    end
    if #ops == 0 then A.fail("Nothing to change yet. Reload the page.") end
    table.sort(days)
    local said, first = {}, args.ops[1]
    local whose = FH.hub.person_in(env, U.positive_int(first.person_id))
    if (first.time or "") ~= "" then said[1] = "at " .. first.time .. ((first.time_to or "") ~= "" and " until " .. first.time_to or "")
    elseif first.time then said[1] = "without a time"
    elseif (first.time_to or "") ~= "" then said[1] = "until " .. first.time_to end
    if whose then said[#said + 1] = whose.short elseif first.person_id == "all" then said[#said + 1] = "all of us" elseif first.person_id then said[#said + 1] = "nobody's" end
    if (first.with or "") ~= "" then said[#said + 1] = FH.hub.with_text(first.with) elseif first.with then said[#said + 1] = "nobody goes along" end
    if first.repeats_until then said[#said + 1] = first.repeats_until ~= "" and "until " .. D.short(first.repeats_until, env.today) or "with no end" end
    if first.let_go then said[#said + 1] = first.let_go == "1" and "let go a day after it was missed" or "stays until it is ticked" end
    local called = first.name and A.brief(A.text(first.name)) or name or "Done"
    if first.term then
        local term = first.term == "1" and "not in the school holidays" or "in the school holidays as well"
        if #said == 0 then return { message = called .. ": " .. term .. "." .. off, undo = { op = "undo_all", ops = ops } } end
        clash = " And " .. term .. "." .. off .. clash
    end
    return { message = called .. ": " .. (#said > 0 and table.concat(said, ", ") or "changed") .. " on " .. A.text(args.days, 100) .. (days[1] ~= "" and first.span ~= "once" and ", from " .. D.short(days[1], env.today) .. " on" or "") .. "." .. clash,
        undo = { op = "undo_all", ops = ops } }
end)

-- "Mon, Wed and Fri", of { [weekday] = true }, where Sunday is 0; and how many.
local function names_of(set)
    local out = {}
    for i = 1, 7 do if set[i % 7] then out[#out + 1] = D.short(D.add("2024-01-07", i % 7)):match("^%a+") end end
    return FH.shopping.names(out), #out
end

-- The weekdays of these ops, "Mon, Wed and Fri", when each has its own; else nil.
local function days_of(ops)
    local seen = {}
    for _, op in ipairs(ops) do
        if seen[D.weekday(op.only)] then return nil end
        seen[D.weekday(op.only)] = true
    end
    return (names_of(seen))
end

-- The next round of `row` from `from` on, and the part of the series that has it: a Wednesday that has another time from
-- March on is two entries.
local function round_from(rule, kind, row, from, env)
    local best, at = nil, nil
    for _, part in ipairs((row.meta.series or "") ~= "" and A.parts_from(rule, kind, row.id, env) or { row }) do
        local meta = part.meta
        local begins = kind == "note" and FH.rules.todo_series(meta) or meta.date
        local start = kind == "note" and D.parse(meta.due) and meta.due > from and meta.due:sub(1, 10) or from
        local round = meta.repeats == "weekly" and meta.status ~= "done" and D.parse(begins) and D.next_round(begins, "weekly", start, meta.skips, meta.repeats_until) or nil
        if round and not (at and at <= round) then best, at = part, round end
    end
    return best, at
end

-- The same change as `op`, which begins with the next round, from `from` on; nil when it is over by then.
function K.begins_on(op, from, env)
    local rule = op.op == "move" and op.span == "every" and op.time and (not op.date or op.date == op.only) and FH.rules.get(op.rule)
    if not rule then return nil end
    local kind = rule.id == "todo_due" and "note" or "group"
    local row, round = round_from(rule, kind, A.entry(kind, op.id, rule.carrier, env.tax), from, env)
    return row and { op = "move", rule = op.rule, id = row.id, only = round, time = op.time, time_to = op.time_to, end_said = op.end_said, span = "every" } or nil
end

-- Whether what a "move" says is so already.
function A.is_so(row, args)
    if args.date or args.third or args.takes or args.repeats then return false end
    for _, key in ipairs({ "time", "time_to", "with", "location", "repeats_until" }) do
        if args[key] ~= nil and A.text(args[key]) ~= (row.meta[key] or "") then return false end
    end
    if args.term ~= nil and (args.term == "1") ~= (row.meta.school_days == true) then return false end
    if args.let_go ~= nil and (args.let_go == "1") ~= FH.rules.lets_go(row.meta, row.name) then return false end
    if args.person_id == "all" then return row.meta.with == FH.rules.ALL_OF_US end
    return (args.name == nil or A.text(args.name) == row.name) and (args.person_id == nil or U.positive_int(args.person_id) == row.ownerId)
end

-- "Mon, Wed and Fri from now on" in the menu of the Monday: what was changed there for its other days as well, args.all, each
-- from its next one on.
local CHANGES = { "time", "time_to", "end_said", "person_id", "with", "third", "name", "location", "repeats_until", "term", "let_go" }
function A.on_all_days(rule, kind, args, env)
    local only, ops = A.need_date(args.only), {}
    if args.date or args.repeats then A.fail("Another day or rhythm is for one of its days: save it for that one only.") end
    for i, id in ipairs({ args.id, unpack(type(args.all) == "table" and args.all or {}) }) do
        if i > 7 then A.fail("That cannot be done from here.") end
        local row, round = A.entry(kind, id, rule.carrier, env.tax), only
        if i > 1 then row, round = round_from(rule, kind, row, only > env.today and only or env.today, env) end
        local op = { op = "move", rule = rule.id, id = row and row.id, only = round, span = "every" }
        for _, key in ipairs(CHANGES) do op[key] = args[key] end
        if round and not A.is_so(row, op) then ops[#ops + 1] = op end
    end
    if #ops == 0 then A.fail("Nothing to change yet: choose another time or person.") end
    return A.OPS.each_day({ ops = ops, days = days_of(ops) }, env)
end

-- "Handball at 17:00 from now on", and it is on three days: all of them, or one. `there` is what K.move found. nil when
-- these are several things.
local function on_each(there, env)
    local ops, first = {}, nil
    for i, one in ipairs(there.choices) do
        local op = one.op
        if not op or op.op ~= "move" or not op.only or op.rule ~= "event_date" and op.rule ~= "todo_due" then return nil end
        local row = A.entry(op.rule == "todo_due" and "note" or "group", op.id, FH.rules.get(op.rule).carrier, env.tax)
        first = first or row
        if row.name ~= first.name or row.ownerId ~= first.ownerId or row.meta.repeats ~= "weekly" then return nil end
        ops[i] = { op = "move", rule = op.rule, id = op.id, only = op.only, date = op.date, time = op.time, time_to = op.time_to, end_said = op.end_said, span = "every" }
    end
    local names, choices = days_of(ops), {}
    if not names then return nil end
    for i, op in ipairs(ops) do
        choices[i] = { label = op.date == op.only and "Only " .. D.long(op.only):match("^%a+") .. "s, from " .. D.short(op.only, env.today) .. " on"
            or D.long(op.only):match("^%a+") .. "s move to " .. D.long(op.date):match("^%a+") .. (op.time and " " .. op.time or ""), op = op, clears = true }
        if op.date ~= op.only then names = nil end
    end
    -- "Football on Fridays": one of its days moves there, or it is on Friday as well.
    local days, target = {}, ops[1].date and D.weekday(ops[1].date)
    for _, op in ipairs(ops) do
        days[#days + 1] = D.weekday(op.only)
        target = target and op.date and D.weekday(op.date) == target and op.only ~= op.date and target or nil
    end
    if target then
        days[#days + 1] = target
        choices[#choices + 1] = { label = D.long(ops[1].date):match("^%a+") .. "s as well", clears = true, op = { op = "on_days", rule = ops[1].rule, id = ops[1].id, also = {}, days = days } }
        for i = 2, #ops do table.insert(choices[#choices].op.also, ops[i].id) end
    end
    if names then table.insert(choices, 1, { label = "All of them: " .. names, op = { op = "each_day", ops = ops, days = names }, clears = true }) end
    return { kind = "move", title = first.name, says = A.brief(first.name) .. (names and ops[1].time and " at " .. ops[1].time or "") .. " from now on: which days?", choices = choices, asks = names and "It is on " .. names .. ":" or "Tap the one that moves:" }
end

-- ---------------------------------------------------------------------------
-- Football only on Tuesdays
-- ---------------------------------------------------------------------------

-- The next round of something weekly and the weekday it comes on as a rule, or nil when it is over or not weekly.
local function weekly(rule, row, env)
    local meta = rule.id == "todo_due" and FH.rules.as_of(row, env.today, env.people).meta or row.meta
    if meta.repeats ~= "weekly" or not D.parse(meta[rule.field]) then return nil end
    local due = rule.id == "todo_due" and meta.status ~= "done" and meta.due:sub(1, 10) or rule.id == "event_date" and D.next_round(meta.date, "weekly", env.today, meta.skips, meta.repeats_until) or nil
    return due, D.weekday(rule.id == "todo_due" and FH.rules.todo_series(meta) or meta.date)
end

-- This weekday of it ends now, and keeps its past weeks. Returns the undo ops.
local function ends_now(rule, kind, row, env, date)
    local fine, out = pcall(A.OPS.stop_series, { rule = rule.id, id = row.id, date = date or env.today }, env)
    local undo = fine and out.undo
    if not undo and (type(out) ~= "table" or not tostring(out.user):find("has not begun", 1, true)) then error(out, 0) end
    if not undo and kind == "note" and row.meta.done_on then undo = A.set_meta(kind, row, { status = "done", repeats_until = D.add(row.meta.due, -1) }) end
    undo = undo or A.OPS.delete({ carrier = rule.carrier, id = row.id, part = true }, env).undo
    return undo.op == "undo_all" and undo.ops or { undo }
end

K.ends_now, K.names_of = ends_now, names_of

-- Something weekly is on `days` from now on (Sunday is 0) and on no others, as one change. `id` and `also` are its entries,
-- one for each weekday it has: one that is not wanted moves to a day that is, or ends.
A.op("on_days", function(args, env)
    local rule, want, have, spare, missing, ops = FH.rules.get(args.rule), {}, {}, {}, {}, {}
    if not rule or rule.id ~= "event_date" and rule.id ~= "todo_due" then A.fail("That cannot be done from here.") end
    local kind, name, first = rule.id == "todo_due" and "note" or "group", nil, nil
    for _, day in ipairs(type(args.days) == "table" and args.days or {}) do if U.positive_int(day) and day < 7 or day == 0 then want[math.floor(day)] = true end end
    local taken, ended = {}, {}
    for _, id in ipairs({ args.id, unpack(type(args.also) == "table" and args.also or {}) }) do
        local row = A.entry(kind, id, rule.carrier, env.tax)
        local due, on = weekly(rule, row, env)
        if due then
            name = row.name
            local one = { row = row, due = due, date = due, on = on }
            if not want[on] then ended[on] = true end
            if want[on] and not taken[on] then have[#have + 1], taken[on] = one, true else spare[#spare + 1] = one end
        end
    end
    if not name or not next(want) then A.fail("It does not come every week any more. Reload the page.") end
    for i = 1, 7 do if want[i % 7] and not taken[i % 7] then missing[#missing + 1] = i % 7 end end
    for _, day in ipairs(missing) do
        if #spare > 0 then
            local one = table.remove(spare, 1)
            one.date = D.add(D.week_start(one.due > env.today and one.due or env.today), (day + 6) % 7)
            if one.date < env.today then one.date = D.add(one.date, 7) end
            have[#have + 1] = one
        else
            have[1].more = have[1].more or {}
            table.insert(have[1].more, tostring(day))
        end
    end
    local offer = nil
    for _, one in ipairs(kind == "group" and have or {}) do if one.date ~= one.due then offer = A.and_offer(offer, A.move_too(nil, { name = one.row.name, meta = one.row.meta }, one.due, D.diff(one.due, one.date), env)) end end
    for _, one in ipairs(kind == "group" and spare or {}) do offer = A.and_offer(offer, A.stop_too({ name = one.row.name, meta = one.row.meta }, env.today, env)) end
    local shifted, dealt = #spare > 0, ""
    for _, one in ipairs(have) do if one.date ~= one.due then shifted = true end end
    for _, one in ipairs(have) do
        local time = args.time and args.time ~= one.row.meta.time and args.time or nil
        if time or one.more or one.date ~= one.due then
            local moved = A.OPS.move({ op = "move", rule = rule.id, id = one.row.id, only = one.due, date = one.date ~= one.due and one.date or nil, time = time, time_to = time and args.time_to or nil, end_said = args.end_said, span = "every", also = one.more, also_was = one.more and shifted and {} or nil }, env)
            A.join_undo(ops, moved.undo)
            -- (In turns they are dealt out again over all of its days: src/51-turns-on-days.lua.)
            if one.more then dealt = tostring(moved.message):match(" In turns.*$") or "" end
        end
        if not first or one.date < first then first = one.date end
    end
    for _, one in ipairs(spare) do
        for _, op in ipairs(ends_now(rule, kind, one.row, env)) do ops[#ops + 1] = op end
    end
    if #ops == 0 then A.fail("It is like that already.") end
    return { message = A.brief(name) .. ": " .. (next(ended) and "only " or "") .. "on " .. names_of(want) .. (args.time and " at " .. args.time or "") .. " from now on, next on " .. D.short(first, env.today) .. "."
        .. (next(ended) and " No longer on " .. names_of(ended) .. "." or "") .. dealt, undo = { op = "undo_all", ops = ops }, offer = offer }
end)

-- "Football only on Tuesdays", "football on Mondays and Wednesdays", "no football on Thursdays", said from now on: what
-- it is on then. nil when the line names no such thing, or one other day of several (on_each asks which one moves).
local function on_days(text, env)
    local bare, days, no, only = " " .. text .. " ", {}, nil, nil
    for _, words in ipairs({ "^%s*[nN]o%s+longer%s", "^%s*[nN]o%s+more%s", "^%s*[nN]o%s", "%s+not%s", "%s+no%s+longer%s", "%s+never%s" }) do
        local n
        bare, n = bare:gsub(words, " ", 1)
        no = no or n > 0
    end
    for _, words in ipairs({ "%s+[oO]nly%s", "%s+[jJ]ust%s" }) do
        local n
        bare, n = bare:gsub(words, " ", 1)
        only = only or n > 0
    end
    for word in bare:lower():gmatch("%a+") do
        local day = R.WEEKDAYS[word] or R.WEEKDAYS[word:match("^(%a+day)s$")]
        if day and word ~= "sun" and word ~= "sat" then days[day] = true end
    end
    local _, n = names_of(days)
    if not (no or n > 0) then return nil end
    local read = C.parse(FH.util.trim(bare), { today = env.today, people = env.people, me = env.me, kind = "event" })
    local named, choices = C.all_mentioned(bare, env.people), {}
    for _, one in ipairs(lessons(K.words_for(read.title or "", env.people), named, env, true)) do
        local item, has, fits, rule = one.item, {}, true, FH.rules.get(one.item.rule)
        for _, id in ipairs(one.ids) do
            local due, on = weekly(rule, A.entry(rule.id == "todo_due" and "note" or "group", id, rule.carrier, env.tax), env)
            if not due or has[on] then fits = false end
            if on then has[on] = true end
        end
        local want, list, ends, same = {}, {}, {}, 0
        for i = 0, 6 do
            local on = not no and days[i] or no and has[i] and not days[i] or false
            if on then
                want[i], list[#list + 1] = true, i
                if has[i] then same = same + 1 end
            end
            if has[i] and not on then ends[i] = true end
        end
        local gone, over = names_of(ends)
        local title, owner = A.brief(item.title), FH.hub.person_in(env, item.owner_id)
        local on_both = n == 1 and #one.ids > 1 and not only and not no and same == 1
        local time = not no and read.time and (read.either and K.near(read.time, item) or read.time) or nil
        local op, says = nil, nil
        if not fits or no and n > 0 and over == 0 then
            says = nil
        elseif no and #list == 0 or no and n == 0 then
            op = { op = "stop_series", rule = rule.id, id = one.ids[1], also = #one.ids > 1 and { unpack(one.ids, 2) } or nil, date = env.today }
            says = "Stop " .. title .. " now"
        elseif on_both and time then
            -- "Football on Tuesdays at 18:00": Thursday stays as it is.
            for _, id in ipairs(one.ids) do
                local due, on = weekly(rule, A.entry(rule.id == "todo_due" and "note" or "group", id, rule.carrier, env.tax), env)
                if want[on] then op = { op = "move", rule = rule.id, id = id, only = due, time = time, time_to = read.time_to, end_said = read.time_to and true or nil, span = "every" } end
            end
            says = title .. " on " .. names_of(want) .. " at " .. time .. ", from now on"
        elseif only or no or n > 1 or on_both then
            op = { op = "on_days", rule = rule.id, id = one.ids[1], also = #one.ids > 1 and { unpack(one.ids, 2) } or nil, days = list, time = time, time_to = time and read.time_to or nil, end_said = read.time_to and true or nil }
            says = title .. (over > 0 and " only" or "") .. " on " .. names_of(want) .. (time and " at " .. time or "") .. " from now on" .. (over > 0 and ", no longer on " .. gone or "")
            if over == 0 and same == #list and not time then
                op, says = nil, title .. " is on " .. names_of(has) .. " already"
            elseif over == 0 and same < #list then says = title .. " on " .. names_of(want) .. (time and " at " .. time or "") .. " from now on" end
        end
        if says then choices[#choices + 1] = { label = says, op = op, clears = true, title = item.title, owner = owner and owner.short, asked = on_both and not time } end
    end
    local one = #choices == 1 and choices[1]
    if one and one.asked then
        return { kind = "move", title = one.title, says = A.brief(one.title) .. " is on " .. names_of(days) .. " already", asks = "Or:", choices = { { label = one.label, op = one.op, clears = true } } }
    end
    if one then return { kind = "move", title = one.title, says = one.label .. (one.op and "" or "."), op = one.op } end
    for i = #choices, 1, -1 do
        local this = choices[i]
        choices[i] = { label = this.label .. (this.owner and " · " .. this.owner or ""), op = this.op, clears = true }
        if not this.op then table.remove(choices, i) end
    end
    return #choices > 0 and { kind = "move", title = text, says = "Which one?", choices = choices, asks = "Tap the one that is meant:" } or nil
end

-- Something the calendar has stands in the line with more than can be read as a change of it: asked, before it is there
-- twice. Not of a job, such as "practise piano every day".
local function known(bare, env)
    local words, said = {}, K.words_for(bare, env.people)
    for _, word in ipairs(said) do words[word] = true end
    if #said == 0 or C.begins_job(R.words_of(bare:lower())) then return nil end
    -- "Football with Jonas" is Theo's all the same.
    local found, theirs = K.find({ "" }, C.all_mentioned(bare:gsub("%s[wW]ith%s.*$", ""), env.people), env, env.today, D.add(env.today, K.AHEAD))
    for _, one in ipairs(theirs and K.series(found) or {}) do
        local item, all = one.item, K.words_for(one.item.title, env.people)
        local whole = #all > 0 and item.rule == "event_date"
        for _, word in ipairs(all) do whole = whole and words[word] or false end
        if whole then
            return { kind = "move", title = item.title, says = A.brief(item.title) .. " is there already, next on " .. D.short(item.date, env.today) .. ": what changes?",
                asks = "Write its new day or time behind it, or:", choices = { { label = "Make a new entry", op = { op = "capture", text = bare, kind = "event", touched = "kind" }, clears = true } } }
        end
    end
    return nil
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
-- none and for several. The third value are the entries of a chore that has one for each of its weekdays. Without a
-- `verb` the words are its name.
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
        local stems = {}
        for word in pairs(own) do stems[K.stem(word)] = true end
        for word in pairs(words) do whole = whole and stems[K.stem(word)] or false end
        -- "Lena brushes the cat" is not "Feed the cat".
        local first = name:lower():match("^%a+") or ""
        if whole and (not verb or LIGHT[verb] or first == verb or not C.begins_job(R.words_of(name:lower()))) then
            local same = nil
            for i, other in ipairs(found) do if meta.series and other.meta.series == meta.series then same = i end end
            if not same then found[#found + 1] = row elseif tostring(meta.due) < tostring(found[same].meta.due) then found[same] = row end
        end
    end
    -- What somebody has for some days beside the usual one is no second chore.
    for i = #found, 1, -1 do
        for _, other in ipairs(#found > 1 and found or {}) do if tonumber(found[i].meta.round_of) == other.id then table.remove(found, i) break end end
    end
    if #found == 1 then return FH.rules.as_of(found[1], env.today, env.people) end
    local same = #found > 1
    for _, one in ipairs(found) do same = same and one.name == found[1].name and FH.rules.whose(one.meta, one.ownerId, env.people) == FH.rules.whose(found[1].meta, found[1].ownerId, env.people) and one.meta.repeats == "weekly" or false end
    if #found > 0 or not bins or not LIGHT[verb] then return nil, nil, same and found or nil end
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
    local verb = p and w[3] and (w[1].key == "i" and w[2].key or plain(w[2].key)) or nil
    local from, to = 3, #w
    -- "Mira vacuums", on a day: the job is its own verb.
    if p and date and #w == 2 and w[1].key ~= "i" then verb, from = plain(w[2].key), 2 end
    -- "Dishes Jonas", "Jonas dishes", "the dishes are Jonas's job": only where it says from now on.
    if not verb and not date and #w > 1 then
        if p then from = 2
        else
            if (w[#w].key == "job" or w[#w].key == "chore") and #w > 2 then to = to - 1 end
            p, to = C.person_named(env.people, (w[to].key:gsub("'s$", ""):gsub("\226\128\153s$", ""))), to - 1
            while to > 1 and (w[to].key == "are" or w[to].key == "is" or w[to].key == "for" or w[to].key == "to") do to = to - 1 end
            from = 1
        end
    end
    if not p or not verb and date or to < from or #w > 9 then return nil end
    local what = {}
    for i = from, to do what[#what + 1] = w[i].raw end
    local row, home, each = chore_named(verb, table.concat(what, " "), env)
    if each and not date then
        local ops = {}
        for _, one in ipairs(each) do
            one = FH.rules.as_of(one, env.today, env.people)
            if one.ownerId ~= p.id then ops[#ops + 1] = { op = "move", rule = "todo_due", id = one.id, only = one.meta.due, person_id = tostring(p.id), span = "every" } end
        end
        local names = days_of(ops)
        if #ops == 0 or not names then return nil end
        return { p = p, label = "Give “" .. A.brief(each[1].name) .. "” on " .. names .. " to " .. p.short, often = "every " .. names, op = { op = "each_day", ops = ops, days = names } }
    end
    if home then
        if not date then return { p = p, label = "Give “Bins out” to " .. p.short, op = { op = "bins", id = home.id, person_id = tostring(p.id) } } end
        if not FH.util.contains(home.meta.trash_days, D.weekday_name(date)) then return nil end
        return { p = p, label = "Give “Bins out” on " .. D.short(date, env.today) .. " to " .. p.short, op = { op = "move", rule = "bin_day " .. date, id = home.id, person_id = tostring(p.id), only = date, span = "once" } }
    end
    if not row then return nil end
    local meta, name = row.meta, "“" .. A.brief((row.name:gsub(":.*$", ""))) .. "”"
    local in_turns = tostring(meta.with):find(FH.rules.TURNS, 1, true) == 1
    local often = FH.hub.repeats_label(meta.repeats, meta.due, meta.school_days) or "again and again"
    if date then
        if not D.parse(meta.due) or date < meta.due or D.next_round(FH.rules.todo_series(meta), meta.repeats, date, meta.skips, meta.repeats_until) ~= date then return nil end
        return { p = p, label = "Give " .. name .. " on " .. D.short(date, env.today) .. " to " .. p.short, op = { op = "move", rule = "todo_due", id = row.id, person_id = tostring(p.id), only = date, span = "once" } }
    end
    if row.ownerId == p.id and not in_turns and (meta.usually or "") == "" then return { p = p, there = name .. " is " .. p.short .. "'s already, " .. often .. ".", name = row.name, row = row } end
    local company = FH.util.contains(FH.rules.company(meta.with, env.people), p.id)
    return { p = p, label = "Give " .. name .. " to " .. p.short, often = often, row = row,
        op = { op = "move", rule = "todo_due", id = row.id, person_id = tostring(p.id), span = "every", with = (in_turns or company or meta.with == FH.rules.ALL_OF_US) and "" or nil } }
end

K.plain_verb = plain
K.gives, K.chore_named, K.telling = gives, chore_named, telling

-- ---------------------------------------------------------------------------
-- From now on
-- ---------------------------------------------------------------------------

-- "Climbing at 18:00 from now on" while one climbing was moved to Friday: that one stays, and what comes every week is meant.
local function that_lasts(there, env)
    if not there or there.op or not there.choices then return there end
    local left, name = {}, nil
    for _, one in ipairs(there.choices) do
        local op = one.op
        local rule = op and op.op == "move" and op.id and FH.rules.get(op.rule) or nil
        if not rule then
            -- "Climbing is on Friday already" is the one that was moved.
            if op and op.op ~= "keep_old" then return there end
        else
            local row = A.entry(rule.id == "todo_due" and "note" or "group", op.id, rule.carrier, env.tax)
            if name and row.name ~= name then return there end
            name = row.name
            if (row.meta.repeats or "") ~= "" then left[#left + 1] = one end
        end
    end
    if #left ~= 1 or #there.choices == 1 then return there end
    local op = left[1].op
    local label = left[1].label:gsub(", only this time.*$", "")
    return { kind = "move", title = name, op = op, says = label:find("from then on", 1, true) and label or label .. ", from then on" }
end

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
    -- "Practise piano every day" is a job beside the lesson.
    if bare:lower():find("^%a*%s*practi[sc]e%s") then return nil end
    there = on_days(without_moved(bare), env)
    if there then return there end
    there = move(bare .. " from now on", env, day)
    if there and there.choices and not there.op then there = on_each(there, env) or there.kind and there or nil end
    if there and there.kind then return there end
    -- "Judo at 16:00", "judo on Thursdays", "at 16:00 judo": the day and the time stand behind the name, or before it.
    bare = without_moved(bare)
    for _, turned in ipairs({ false, true }) do
        for before, behind in bare:gmatch("()%s+()") do
            local one, two = bare:sub(1, before - 1), bare:sub(behind)
            if turned then one, two = FH.util.swap(one, two) end
            there = that_lasts(move(one .. " moved to " .. two, env, day), env)
            if there and there.op and there.op.only then
                return K.for_good(there, env)
            end
            local each = there and there.choices and not there.op and on_each(there, env)
            if each then return each end
            -- It is at 16:00 already.
            if there and there.kind == "move" and not there.op and not there.choices then return there end
        end
    end
    return known(bare, env)
end

-- ---------------------------------------------------------------------------
-- No more climbing after 4 February
-- ---------------------------------------------------------------------------

-- What ends, and the first day without it: "no more climbing after 4 Feb", "judo ends 4 Feb", "last climbing on 4 Feb".
-- As a line that `stops` in 37-asks reads, or nil.
local function ends(text, env)
    text = FH.util.trim(text):gsub("[%.!]+$", "")
    text = text:gsub("(%s[eE]nds?)%s+in%s+(%a+)$", "%1 %2")
    -- "At the end of March" is after March, for what stops then.
    text = text:gsub("(%s[sS]tops?%s.-)%s*[aA]t%s+[tT]he%s+[eE]nd%s+of%s+(%a+)$", "%1 after %2"):gsub("(%s[eEfF][ni][dn]i?s?h?e?s)%s+[aA]t%s+[tT]he%s+[eE]nd%s+of%s+(%a+)$", "%1 %2")
    text = text:gsub("%s+", " ")
    local lower, what, how, on = text:lower(), nil, nil, nil
    local function part(from, to) return from and text:sub(from, to - 1) end
    for _, words in ipairs({ "^no%s+more%s+()(.-)()%s+(after)%s+()(.+)$", "^no%s+more%s+()(.-)()%s+(from)%s+()(.+)$", "^no%s+more%s+()(.-)()%s+(as%s+of)%s+()(.+)$", "^stop%s+()(.-)()%s+(after)%s+()(.+)$", "^%a+%s+stops%s+()(.-)()%s+(after)%s+()(.+)$",
        "^()(.-)()%s+ends?%s+(on)%s+()(.+)$", "^()(.-)()%s+ends?%s+(after)%s+()(.+)$", "^()(.-)()%s+ends?%s+()()(.+)$", "^last%s+()(.-)()%s+(on)%s+()(.+)$", "^last%s+()(.-)()%s+(is%s+on)%s+()(.+)$", "^last%s+()(%a+)()%s+()()(%d.+)$" }) do
        local from, _, to, lead, at = lower:match(words)
        if from and not what then what, how, on = part(from, to), lead, text:sub(at) end
    end
    -- "Choir stops at the end of March", and not "Jonas stops smoking".
    if not what then
        local thing, rest = text:match("^(.-%S)%s+[sS]tops%s+(.+)$")
        if not thing then thing, rest = text:match("^(.-%S)%s+[fF]inishes%s+(.+)$") end
        if thing and not C.person_named(env.people, thing:lower()) then
            what, on = thing, rest:gsub("^[oO]n%s+", ""):gsub("^[iI]n%s+", ""):gsub("^[aA]fter%s+", "")
        end
    end
    if on then on = on:gsub("^[aA]t%s+", ""):gsub("^[tT]he%s+", ""):gsub("^[eE]nd%s+of%s+", "") end
    if not what or #what < 3 then return nil end
    -- Whose it is stays with it: "Lena stops climbing after 4 Feb".
    local whose = text:match("^(%a+)%s+[sS]tops%s")
    local stop = (whose and whose:lower() ~= what:lower() and whose or "") .. " stops "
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

-- "No handball this week", "handball is off next week": all of its days that week, where it is one series.
local function week_off(text, env)
    local bare, which = FH.util.trim(text):gsub("[%.!]+$", ""):match("^(.-%S)%s+([tTnN]%a+)%s+[wW]eek$")
    which = (which or ""):lower()
    if which ~= "this" and which ~= "next" then return nil end
    local title = C.owners(bare .. " ", env.people)
    local words = K.off_words(title, env.people)
    if not words then return nil end
    local monday = D.week_start(env.today)
    local from, stop = env.today, D.add(monday, 7)
    if which == "next" then from, stop = stop, D.add(stop, 7) end
    local found, theirs = K.find(words, C.all_mentioned(title, env.people), env, from, stop)
    local series = theirs and K.series(found) or {}
    local one = #series == 1 and #found >= #series[1].ids and series[1]
    if not one or #one.rounds == 0 then return nil end
    local item = one.item
    -- A chore only by its whole name: "no climbing" is not about "Pack the climbing kit".
    if item.rule ~= "event_date" and #K.words_for(item.title, env.people) > #words then return nil end
    if #one.rounds == 1 and not item.stands_for then
        return { kind = "move", title = item.title, says = "Skip " .. A.brief(item.title) .. ", " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or "") .. ", only this time", op = { op = "skip", rule = item.rule, id = item.id, date = item.date } }
    end
    return { kind = "move", title = one.item.title, says = "Skip " .. A.brief(one.item.title) .. " " .. which .. " week: " .. K.days_text(one.rounds, env),
        op = { op = "skip_until", rule = one.item.rule, id = one.ids[1], also = { unpack(one.ids, 2) }, from = from, date = stop } }
end

function K.cancelled(read, env, text)
    local week = week_off(tostring(text), env)
    if week then return week end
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
    local days, begun = {}, false
    for i, id in ipairs({ op.id, unpack(op.also or {}) }) do
        local meta = A.entry("group", id, "event", env.tax).meta
        days[i] = D.next_round(meta.date, FH.rules.event_repeats(meta), env.today, meta.skips, meta.repeats_until)
        if not days[i] then return nil end
        begun = begun or meta.date < env.today
    end
    -- Nothing of it was yet: then it is removed, which is another way.
    if not begun then return nil end
    table.sort(days)
    if op.soon then days = { days[1] } end
    return { label = "Stop now, without " .. K.days_text(days, env), op = { op = "stop_series", rule = op.rule, id = op.id, also = op.also, date = env.today }, clears = true }
end

-- ---------------------------------------------------------------------------
-- It would begin in the holidays
-- ---------------------------------------------------------------------------

-- The days without school on the calendar between two days, { { from, to } }: everybody's, and those of `person_id`.
local function school_holidays(env, from, to, person_id)
    local out = {}
    for _, one in ipairs(FH.away.free_days(env, from)) do
        local owner = one.row.ownerId
        if one.from < to and (not owner or not person_id or owner == person_id) then out[#out + 1] = { from = one.from, to = one.to } end
    end
    return out
end

-- The same line once more, with `extra` said besides what she has chosen for it.
local function again(args, extra)
    local op = { op = "capture" }
    for _, k in ipairs({ "text", "touched", "kind", "date", "ends_on", "time", "time_to", "repeats", "until_day", "person_id", "day", "cell", "clock" }) do op[k] = args[k] end
    for k, v in pairs(extra) do op[k] = v end
    return op
end

-- What is taken to school: "Lunch box Theo", "homework". A job of every day at home goes on in the holidays.
local function for_school(read, env)
    local lower, child = " " .. read.title:lower() .. " ", FH.hub.is_young(env, read.person_id)
    for _, p in ipairs(child and {} or C.all_mentioned(read.title, env.people)) do child = child or FH.hub.is_young(env, p.id) end
    return child and (lower:find("lunch", 1, true) ~= nil or FH.away.about_school(read.title) ~= nil) or false
end

K.again = again

-- "Theo swimming every Friday 15:00", and there is no school until 6 January: the first round after that, as
-- { label, date, text }, with `starts` where it is on several weekdays. Only of what a child does or takes to school.
local function after_holidays(read, env)
    if read.kind ~= "event" and read.kind ~= "todo" or not read.repeats or not read.date or read.more or read.ends_on or read.skips or read.school_days or FH.away.sort_of(read.title, env.people, read.person_id) then return nil end
    if not (read.kind == "event" and FH.hub.is_young(env, read.person_id)) and not for_school(read, env) then return nil end
    local stop, one_day = nil, false
    for _, one in ipairs(school_holidays(env, read.date, D.add(read.date, 1), read.person_id)) do
        if not stop or one.to > stop then
            stop = one.to
            one_day = one.from == one.to
        end
    end
    local on = nil
    for _, iso in ipairs(stop and { read.date, unpack(read.also or {}) } or {}) do
        local nxt = D.next_round(iso, read.repeats, D.add(stop, 1), nil, not read.counted and read.until_day or nil)
        if nxt and (not on or nxt < on) then on = nxt end
    end
    return on and { label = "Start " .. D.short(on, env.today), date = on, starts = read.also and D.add(stop, 1) or nil, text = (one_day and "No school on " or "School holidays until ") .. D.short(stop, env.today) .. "." } or nil
end

-- What this button says with the line: `starts` is the first day it may begin on.
function K.without_holidays(read, args, _)
    if not read.repeats or not read.date then return end
    local starts = A.date(args.starts)
    if not starts then return end
    local days = {}
    for i, iso in ipairs({ read.date, unpack(read.also or {}) }) do days[i] = iso < starts and D.next_round(iso, read.repeats, starts, nil, not read.counted and read.until_day or nil) or iso end
    table.sort(days)
    -- "10 times" are as many when they begin later.
    if read.counted and read.until_day then read.until_day = D.add(read.until_day, D.diff(read.date, days[1])) end
    read.date = table.remove(days, 1)
    read.also = read.also and days
end

-- After what is on several weekdays was added (`ids`).
function K.after_holidays(read, args, env, ids)
    local rest = { unpack(ids, 2) }
    local function instead(extra)
        local op = K.instead(read.kind, ids[1], again(args, extra))
        op.also = rest
        return op
    end
    local later = not tostring(args.touched or ""):find("date", 1, true) and not args.starts and after_holidays(read, env)
    return later and later.starts and { begins = true, text = " " .. later.text, offer = { label = later.label, op = instead({ starts = later.starts }) } } or nil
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
    if later and later.starts then return { text = later.text, choices = { { label = later.label, op = again(args, { starts = later.starts }), clears = true } } } end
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
    return later and { begins = true, text = " " .. later.text, offer = { label = later.label, op = { op = "move", rule = read.kind == "todo" and "todo_due" or "event_date", id = id, only = read.date, date = later.date, span = "every" } } } or nil
end
