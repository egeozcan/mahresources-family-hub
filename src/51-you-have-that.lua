-- What a line says of something that comes back and is there already: it changes that, and "Make a new entry" stands beside
-- it. "Handball at 18:00 on Tuesday", "judo also on Thursdays", "piano goes on until June", "judo not in the school holidays",
-- "school run: Jonas and Mira take turns". K and C are wrapped here last of all.

local C, K, A, D, R, U = FH.capture, FH.asks, FH.actions, FH.dates, FH.when, FH.util

local function opts_of(env, kind) return { today = env.today, people = env.people, me = env.me, kind = kind } end

-- The one series that is called so (K.series_named), or nil where there is none, or more.
local function the_one(name, env, person, from)
    local named = person and { person } or C.all_mentioned(name, env.people)
    local out = nil
    for _, one in ipairs(#name < 60 and K.series_named(name, named, env, from and from > env.today and from or env.today) or {}) do
        if one.whole then
            if out then return nil end
            out = one
        end
    end
    return out
end

local function weekday_text(iso) return D.short(iso):match("^%a+") end
local function kind_of(one) return one.rule == "todo_due" and "todo" or "event" end
local function new_one(one) return { label = "Make a new entry", set = { kind = kind_of(one) } } end

-- One change of every part of a series: its op, and `days` to say.
local function each_part(one, change)
    local ops, days = {}, {}
    table.sort(one.rows, function(a, b) return (D.weekday(a.round) + 6) % 7 < (D.weekday(b.round) + 6) % 7 end)
    for i, at in ipairs(one.rows) do
        ops[i] = { op = "move", rule = one.rule, id = at.row.id, only = at.round, span = "every" }
        for k, v in pairs(change) do ops[i][k] = v end
        days[i] = weekday_text(at.round)
    end
    if #ops == 1 then return ops[1], days[1] end
    days = FH.shopping.names(days)
    return { op = "each_day", ops = ops, days = days }, days
end

-- ---------------------------------------------------------------------------
-- Handball at 18:00 on Tuesday
-- ---------------------------------------------------------------------------

local function hour_of(read, row)
    local has = row.meta.time or ""
    if has == "" then return nil end
    local time = read.either and K.near(read.time, { time = has }) or read.time
    return time ~= has and time or nil
end

-- Another hour for what is on that day anyway: once where the line names a day or a week, and from now on where it says
-- "every Tuesday".
local function another_hour(said, env)
    if not said:find("%d") or (" " .. said:lower()):find("%sfrom%s") then return nil end
    local bare, which = said:match("^(.-%S)%s+([tTnN]%a+)%s+[wW]eek$")
    which = (which or ""):lower()
    if which ~= "this" and which ~= "next" or K.says_day(bare, env.today) then bare = nil end
    local read = C.parse(bare or said, opts_of(env))
    if read.kind ~= "event" and read.kind ~= "todo" or not read.time or read.ends_on or read.until_day or read.more or read.with or read.location or read.school_days or read.explicit then return nil end
    if read.repeats and (read.repeats ~= "weekly" or bare) or not read.repeats and read.also then return nil end
    if not (bare or read.repeats or read.date and K.says_day(said, env.today)) then return nil end
    local titled, whose = read.title:gsub("%s+[iI]s$", ""), read.person_id and { id = read.person_id, name = read.person_name or "" } or nil
    local one = the_one(titled, env, whose, not read.repeats and (bare and which == "next" and D.add(D.week_start(env.today), 7) or read.date) or nil)
    if not one then return nil end
    local name = A.brief(one.title)
    if read.repeats then
        local left, was = {}, nil
        for _, at in ipairs(one.rows) do left[D.weekday(at.begins)] = at.row.meta.repeats == "weekly" and at or nil end
        local parts, time = { rule = one.rule, rows = {} }, nil
        for _, iso in ipairs({ read.date, unpack(read.also or {}) }) do
            local at = left[D.weekday(iso)]
            local new = at and hour_of(read, at.row)
            if not new or time and new ~= time then return nil end
            time, was, parts.rows[#parts.rows + 1] = new, was or at.row.meta.time, at
        end
        local op, days = each_part(parts, { time = time, time_to = read.time_to, end_said = read.time_to and true or nil })
        return { kind = "move", title = one.title, says = name .. " at " .. time .. " on " .. days .. ", from now on, instead of " .. was, op = op, asks = "Or:", choices = { new_one(one) } }
    end
    local from, stop = read.date, read.date and D.add(read.date, 1)
    if bare then
        local monday = D.week_start(env.today)
        from, stop = which == "this" and env.today or D.add(monday, 7), D.add(monday, which == "this" and 7 or 14)
    end
    if from < env.today then return nil end
    local rounds = {}
    for _, at in ipairs(one.rows) do
        local meta = at.row.meta
        if FH.hub.DAILY[meta.repeats] and bare then return nil end
        for _, iso in ipairs(D.occurrences(at.begins, meta.repeats, from, stop, meta.skips, meta.repeats_until)) do
            local time = iso >= at.round and hour_of(read, at.row)
            if time then rounds[#rounds + 1] = { at = at, iso = iso, time = time } end
        end
    end
    if #rounds == 0 or #rounds > 7 then return nil end
    table.sort(rounds, function(a, b) return a.iso < b.iso end)
    local ops, days, choices, first = {}, {}, {}, rounds[1]
    for i, it in ipairs(rounds) do
        ops[i] = { op = "move", rule = one.rule, id = it.at.row.id, only = it.iso, date = it.iso, time = it.time, time_to = read.time_to, end_said = read.time_to and true or nil, span = "once" }
        days[i] = D.short(it.iso, env.today)
        if #rounds > 1 then choices[i] = { label = "Only " .. days[i], op = ops[i], clears = true } end
    end
    local says
    local op = ops[1]
    if #rounds > 1 then
        op = { op = "each_day", ops = ops, days = FH.shopping.names(days) }
        says = name .. " at " .. first.time .. " on " .. op.days .. ", only this time"
    else
        says = "Move " .. name .. ": " .. days[1] .. " " .. first.at.row.meta.time .. " → " .. days[1] .. " " .. first.time .. ", only this time"
        choices[1] = { label = "From now on", op = { op = "move", rule = one.rule, id = first.at.row.id, only = first.iso, time = first.time, time_to = read.time_to, end_said = read.time_to and true or nil, span = "every" }, clears = true }
    end
    choices[#choices + 1] = new_one(one)
    return { kind = "move", title = one.title, says = says, op = op, asks = "Or:", choices = choices }
end

-- ---------------------------------------------------------------------------
-- Judo also on Thursdays
-- ---------------------------------------------------------------------------

-- { name, the rest } of what is to be on one more day: "judo also on Thursdays", "judo on Thursdays as well at 17:00".
local function one_more(said)
    local name, on = said:match("^(.-%S)%s+[aA]lso%s+[oO]n%s+(%a.+)$")
    if name then return name, on end
    for _, too in ipairs({ "%s+[tT]oo", "%s+[aA]s%s+[wW]ell" }) do
        local before, behind = said:match("^(.-)" .. too .. "$"), ""
        if not before then before, behind = said:match("^(.-)" .. too .. "(%s+a?t?%s*%d%S*)$") end
        name, on = tostring(before):match("^(.-%S)%s+[oO]n%s+(%a.*)$")
        if name then return name, on .. behind end
    end
    return nil
end

local function also_on(said, env)
    local name, on = one_more(said)
    if not name then return nil end
    local read = C.parse("x every " .. on:gsub("^[eE]very%s+", ""), opts_of(env, "event"))
    if U.trim(read.title) ~= "x" or read.repeats ~= "weekly" or not read.date or read.until_day then return nil end
    local one = the_one(name, env)
    if not one then return nil end
    local has, new, all = {}, {}, {}
    for _, at in ipairs(one.rows) do
        if at.row.meta.repeats ~= "weekly" then return nil end
        has[D.weekday(at.begins)] = true
    end
    for _, iso in ipairs({ read.date, unpack(read.also or {}) }) do
        if not has[D.weekday(iso)] then new[#new + 1], has[D.weekday(iso)] = D.long(iso):match("^%a+") .. "s", true end
    end
    if #new == 0 then return nil end
    local other = read.time and hour_of(read, one.rows[1].row)
    if other then
        -- With an hour of its own it is an entry of its own, of the same person.
        local owner = FH.hub.person_in(env, one.owner)
        return { text = one.title .. " " .. (owner and owner.short .. " " or "") .. "every " .. on:gsub("^[eE]very%s+", ""), hint = "Beside the one on " .. weekday_text(one.rows[1].round) .. "." }
    end
    for i = 1, 7 do if has[i % 7] then all[#all + 1] = D.long(D.add("2023-01-01", i)):match("^%a+") .. "s" end end
    local there = K.move(one.title .. " on " .. FH.shopping.names(all) .. " from now on", env)
    if not there or not there.op or there.op.op ~= "on_days" then return nil end
    return { kind = "move", title = one.title, says = A.brief(one.title) .. " on " .. FH.shopping.names(new) .. " as well", op = there.op, asks = "Or:", choices = { new_one(one) } }
end

-- ---------------------------------------------------------------------------
-- Piano goes on until June
-- ---------------------------------------------------------------------------

-- What was to end goes on: with a later last day, or with none.
local function goes_on(said, env)
    local name, on = nil, nil
    for _, words in ipairs({ "%s+[gG]oes%s+[oO]n%s+[uU]ntil%s+", "%s+[gG]oes%s+[uU]ntil%s+", "%s+[cC]ontinues%s+[uU]ntil%s+", "%s+[eE]nds%s+[oO]n%s+", "%s+[eE]nds%s+", "%s+[uU]ntil%s+" }) do
        if not name then name, on = said:match("^(.-%S)" .. words .. "(%S.*)$") end
    end
    if not name then
        for _, words in ipairs({ "^(.-%S)%s+[gG]oes%s+[oO]n%s*a?f?t?e?r?%s*a?l?l?$", "^(.-%S)%s+[cC]ontinues$", "^[dD]on'?t%s+[sS]top%s+(.+)$", "^[dD]o%s+[nN]ot%s+[sS]top%s+(.+)$", "^[kK]eep%s+(.+)%s+going$", "^[rR]estart%s+(.+)$", "^[rR]esume%s+(.+)$", "^(.-%S)%s+again$" }) do name = name or said:match(words) end
    end
    -- (What is paused is taken up by K.goes_on.)
    if not name or K.says_day(name, env.today) or K.goes_on(said, env) then return nil end
    local day = nil
    if on then
        local read = C.parse("x until " .. on, opts_of(env, "event"))
        day = U.trim(read.title) == "x" and not read.time and (read.ends_on or read.until_day or read.date) or nil
        if not day then return nil end
    end
    local one = the_one(name, env)
    -- It is over already: what the Week page offers as well.
    for _, was in ipairs(not (on or one) and A.removed(env.today) or {}) do
        local title = tostring(was.text):match("^(.-), ") or tostring(was.text)
        if title:lower() == name:lower() then return { kind = "move", title = title, says = title .. (was.stopped and " goes on" or " comes back, as it was"), op = { op = "bring_back", key = was.key } } end
    end
    for _, at in ipairs(one and one.rows or {}) do
        local last = tostring(at.row.meta.repeats_until):sub(1, 10)
        if not D.parse(last) or day and day <= last then return nil end
    end
    if not one then return nil end
    local was, last = nil, nil
    for _, at in ipairs(one.rows) do
        local meta = at.row.meta
        local rounds = D.occurrences(at.begins, meta.repeats, at.round, D.add(meta.repeats_until:sub(1, 10), 1), meta.skips, meta.repeats_until)
        if #rounds > 0 and not (was and was > rounds[#rounds]) then was = rounds[#rounds] end
        rounds = day and D.occurrences(at.begins, meta.repeats, at.round, D.add(day, 1), meta.skips) or {}
        if #rounds > 0 and not (last and last > rounds[#rounds]) then last = rounds[#rounds] end
    end
    return { kind = "move", title = one.title, op = (each_part(one, { repeats_until = day or "" })), asks = "Something else?", choices = { new_one(one) },
        says = A.brief(one.title) .. " goes on after " .. D.short(was or env.today, env.today) .. (last and ", the last one is " .. D.short(last, env.today) or "") }
end

-- ---------------------------------------------------------------------------
-- Judo not in the school holidays
-- ---------------------------------------------------------------------------

local TERM = { "^(.-%S)%s+not%s+in%s+t?h?e?%s*school%s+holidays$", "^(.-%S)%s+not%s+during%s+t?h?e?%s*school%s+holidays$", "^(.-%S)%s+off%s+in%s+t?h?e?%s*school%s+holidays$", "^(.-%S)%s+off%s+during%s+t?h?e?%s*school%s+holidays$",
    "^no%s+(.-%S)%s+in%s+t?h?e?%s*school%s+holidays$", "^no%s+(.-%S)%s+during%s+t?h?e?%s*school%s+holidays$", "^(.-%S)%s+only%s+in%s+term%s*%-?time$", "^(.-%S)%s+only%s+during%s+term%s*%-?t?i?m?e?$", "^(.-%S)%s+in%s+term%s*%-?time$", "^(.-%S)%s+during%s+term%s*%-?time$" }
local function in_term(said, env)
    local name = nil
    for _, words in ipairs(TERM) do name = name or said:lower():match(words) end
    local one = name and the_one(name:gsub("%s+is$", ""), env)
    if not one then return nil end
    local open = { rule = one.rule, rows = {} }
    for _, at in ipairs(one.rows) do if not FH.away.on_school_days(at.row.meta) then open.rows[#open.rows + 1] = at end end
    if #open.rows == 0 then return { kind = "move", title = one.title, says = A.brief(one.title) .. " is off in the school holidays already." } end
    return { kind = "move", title = one.title, says = A.brief(one.title) .. ": not in the school holidays, from now on", op = (each_part(open, { term = "1" })), asks = "Something else?", choices = { new_one(one) } }
end

-- ---------------------------------------------------------------------------
-- School run: Jonas and Mira take turns
-- ---------------------------------------------------------------------------

-- What it is, and who: "school run: Jonas, Mira and Helga take turns", "Jonas and Mira take turns with the school run".
local function who_in_turns(said, env)
    local before, behind = said:match("^(.-%S)%s+[tT]akes?%s+turns(.*)$")
    if not before then before, behind = said:match("^(.-%S)%s+in%s+turns(.*)$") end
    if not before then return nil end
    local words, names, seen = {}, {}, {}
    for word in before:gmatch("%S+") do words[#words + 1] = word end
    while #words > 0 do
        local word = words[#words]:gsub(",$", "")
        local p = (word:lower() == "i" or word:lower() == "me") and env.me or C.person_named(env.people, word:lower())
        if not p and (word ~= "and" and word ~= "&" or #names == 0) or p and seen[p.id] then break end
        if p then table.insert(names, 1, p) seen[p.id] = true end
        table.remove(words)
    end
    local rest = U.trim(table.concat(words, " ")):gsub("[:,]+$", "")
    if rest == "" then rest = behind:match("^%s+with%s+(.+)$") or "" elseif U.trim(behind) ~= "" then return nil end
    rest = rest:gsub("^[tT]he%s+", "")
    return #names > 1 and #names < 5 and #rest > 2 and rest or nil, names
end

local function in_turns(said, env)
    local bare, weeks = said, nil
    for _, words in ipairs({ ",?%s+changing%s+every%s+week$", ",?%s+changing%s+weekly$", ",?%s+a%s+week%s+each$", ",?%s+week%s+by%s+week$", ",?%s+one%s+week%s+each$" }) do
        local n
        bare, n = bare:gsub(words, "")
        if n > 0 then weeks = "week" end
    end
    local rest, people = who_in_turns(bare, env)
    if not rest then return nil end
    local names = {}
    for i, p in ipairs(people) do names[i] = FH.ui.first_name(p.name) end
    local one = the_one(rest, env)
    if not one then return nil end
    local chore, order = one.rule == "todo_due", FH.shopping.names(names)
    local change = { with = FH.rules.TURNS .. names[2], third = #names > 2 and table.concat(names, ", ", 3) or nil }
    if FH.hub.DAILY[one.rows[1].row.meta.repeats] then change.turns_by = weeks or "" else weeks = nil end
    if chore then change.person_id = tostring(people[1].id) else change.takes = names[1] end
    return { kind = "move", title = one.title, op = (each_part(one, change)), asks = "Or:", choices = { new_one(one) },
        says = A.brief(one.title) .. ": " .. order .. " in turns" .. (weeks and ", a week each" or "") .. ", from " .. D.short(one.rows[1].round, env.today) .. " on" }
end

-- ---------------------------------------------------------------------------

-- "No judo in the school holidays": in those on the calendar, or in all of them. K.on_calendar has put their dates into the
-- line by then: this is what was written, and what became of it.
local written, dated = nil, nil
local on_calendar = K.on_calendar
function K.on_calendar(text, env)
    local with_dates = on_calendar(text, env)
    written, dated = nil, nil
    if with_dates ~= text then written, dated = text, with_dates end
    return with_dates
end

local function or_all(there, said, env)
    local each = written and there.op and not there.choices and dated:find(said, 1, true) == 1 and in_term((U.trim(written):gsub("[%.!]+$", "")), env)
    if each and each.op then
        there.asks, there.choices = "Or:", { { label = "In all school holidays, from now on", op = each.op, clears = true }, each.choices[1] }
    end
    return there
end

-- Several changes at once, which one press takes back.
A.op("for_each", function(args, env)
    local undo = {}
    for i, op in ipairs(type(args.ops) == "table" and args.ops or {}) do
        if i > 20 or op.op ~= "skip_days" and op.op ~= "done" and op.op ~= "move" and op.op ~= "give_days" then A.fail("That cannot be done from here.") end
        -- All days of one entry in one write.
        if op.op == "skip_days" then
            local row, from, to = A.entry("note", op.id, "todo", env.tax), A.need_date(op.from), A.need_date(op.to)
            local rounds = FH.away.rounds("note", row.meta, from, to, env.today)
            if #rounds > 0 then A.join_undo(undo, FH.away.skip({ kind = "note", row = row, rounds = rounds, now = rounds[1] == row.meta.due:sub(1, 10) }, from, to, env)) end
        else A.join_undo(undo, A.OPS[op.op](op, env).undo) end
    end
    if #undo == 0 then A.fail("Nothing to change yet.") end
    return { message = A.text(args.says, 300) .. ".", undo = { op = "undo_all", ops = undo } }
end)

-- What was missed is let go, for all of these: each comes again on its next day.
A.op("fresh_start", function(args, env)
    local undo, seen, rule, kind = {}, {}, FH.rules.get("todo_due"), "note"
    local names = {}
    for i, id in ipairs(type(args.ids) == "table" and args.ids or {}) do
        if i > 80 then A.fail("These are too many at once.") end
        local fine, row = pcall(A.entry, kind, id, "todo", env.tax)
        local due = fine and row.meta.status ~= "done" and (row.meta.repeats or "") ~= "" and not seen[row.id] and FH.dates.parse(row.meta.due) and row.meta.due:sub(1, 10) or nil
        if due and due < env.today then
            seen[row.id], names[tostring(row.name)] = true, true
            table.insert(undo, 1, A.skip_item(rule, kind, row, row.meta.due, env).undo)
        end
    end
    if #undo == 0 then A.fail("That is done already. Reload the page.") end
    -- "Walk to school" is on Tuesdays and Thursdays: the other one goes with it.
    local found = mah.db.mrql_query(FH.rules.entity_clause("todo", env.tax) .. " AND meta.due < " .. D.lit(env.today) .. ' AND meta.status != "done" ORDER BY meta.due DESC', { limit = 100, scope = "global" })
    for _, row in ipairs(found and found.items or {}) do
        row.meta = type(row.meta) == "table" and row.meta or {}
        if names[tostring(row.name)] and not seen[row.id] and (row.meta.repeats or "") ~= "" and D.parse(row.meta.due) and row.meta.due:sub(1, 10) < env.today and #undo < 80 then
            seen[row.id] = true
            table.insert(undo, 1, A.skip_item(rule, kind, row, row.meta.due:sub(1, 10), env).undo)
        end
    end
    return { message = #undo .. (#undo == 1 and " chore was" or " chores were") .. " let go. Each comes again on its next day.", undo = { op = "undo_all", ops = undo } }
end)

-- "Tidy desk", which Lena and Theo have each for themselves: every one of that name.
local function of_each(name, env)
    local out, all = {}, #name > 2 and #name < 60 and K.series_named(name, {}, env, env.today) or {}
    for _, one in ipairs(all) do if one.whole and one.rule == "todo_due" and one.title == all[1].title then out[#out + 1] = one end end
    local function who(one)
        local p = FH.hub.person_in(env, one.owner)
        return p and p.name or ""
    end
    table.sort(out, function(a, b) return who(a) < who(b) end)
    return #out > 1 and #out == #all and out or nil
end

-- "No tidy desk next week", "tidy desk done".
local function for_each(said, env)
    local name = said:match("^[nN]o%s+(%S.+)$") or said:match("^[sS]kip%s+(%S.+)$")
    local done = not name and (said:match("^(%S.-)%s+[iI]s%s+[dD]one$") or said:match("^(%S.-)%s+[dD]one$"))
    if done then
        local all, choices, ops = of_each(done, env), {}, {}
        for i, one in ipairs(all or {}) do
            local who = FH.hub.person_in(env, one.owner)
            ops[i] = { op = "done", rule = "todo_due", id = one.rows[1].row.id, due = one.rows[1].row.meta.due }
            choices[i] = { label = who and who.short or "Nobody's", op = ops[i], clears = true }
        end
        if #ops == 0 then return nil end
        choices[#choices + 1] = { label = "All of them", op = { op = "for_each", ops = ops, says = "Done: " .. A.brief(all[1].title) .. ", all of them" }, clears = true }
        return { kind = "move", title = all[1].title, says = A.brief(all[1].title) .. ": whose is done?", choices = choices, asks = "Tap whose:" }
    end
    if not name then return nil end
    local bare, which = name:match("^(.-%S)%s+([tTnN]%a+)%s+[wW]eek$")
    which = (which or ""):lower()
    local from, to = nil, nil
    if which == "next" or which == "this" then
        from = D.add(D.week_start(env.today), which == "next" and 7 or 0)
        to = D.add(from, 6)
    else
        local read = C.parse(name, opts_of(env))
        if read.date and not (read.repeats or read.also or read.ends_on or read.time or read.more) then bare, from, to = read.title, read.date, read.date end
    end
    local all = from and of_each(bare, env)
    if not all then return nil end
    local ops, names, days = {}, {}, {}
    for _, one in ipairs(all) do
        local who, n = FH.hub.person_in(env, one.owner), #ops
        for _, at in ipairs(one.rows) do
            local rounds = D.occurrences(at.begins, at.row.meta.repeats, from < at.round and at.round or from, D.add(to, 1), at.row.meta.skips, at.row.meta.repeats_until)
            if #rounds > 0 then ops[#ops + 1] = { op = "skip_days", id = at.row.id, from = rounds[1], to = rounds[#rounds] } end
            for _, iso in ipairs(rounds) do
                if not U.contains(days, iso) then days[#days + 1] = iso end
            end
        end
        if #ops > n then names[#names + 1] = who and who.short or "nobody" end
    end
    if #ops == 0 then return nil end
    table.sort(days)
    local text = A.brief(all[1].title) .. " on " .. K.days_text(days, env) .. " for " .. FH.shopping.names(names)
    return { kind = "move", title = all[1].title, says = "Skip " .. text, op = { op = "for_each", ops = ops, says = "Skipped: " .. text }, asks = "Something else?", choices = { { label = "Make a new entry", set = { kind = "todo" } } } }
end

-- "Climbing on Friday after all", which was off then.
local function after_all(said, env)
    local bare = said:match("^(%S.-)%s+[aA]fter%s+[aA]ll$") or said:match("^(%S.-)%s+is%s+[oO]n%s+[aA]gain$") or said
    local read = K.says_day(bare, env.today) and C.parse(bare, { today = env.today, people = {}, kind = "event" }) or nil
    if not read or not read.date or read.repeats or read.also or read.ends_on or read.time or read.more then return nil end
    local one = the_one(U.trim((read.title:gsub("%s+[iI]s$", ""):gsub("%s+[tT]akes%s+[pP]lace$", ""))), env)
    for _, at in ipairs(one and one.rows or {}) do
        if tostring(at.row.meta.called_off):find(read.date, 1, true) then
            return { kind = "move", title = one.title, says = A.brief(one.title) .. " is on again on " .. D.short(read.date, env.today) .. ", which was skipped", op = { op = "put_back", rule = one.rule, id = at.row.id, date = read.date },
                asks = "Something else?", choices = { new_one(one) } }
        end
    end
    return nil
end

-- "Jonas does the school run next week", "Jonas takes Theo to swimming tomorrow": of an event that comes again, who goes
-- along on these days.
local function goes_these_days(said, env)
    local who, name = said:match("^(%S+)%s+[dD]oes%s+(%S.+)$")
    for _, words in ipairs({ "[hH]as", "[iI]s%s+doing", "[wW]ill%s+do", "[tT]akes%s+over", "[tT]akes" }) do
        if not who then who, name = said:match("^(%S+)%s+" .. words .. "%s+(%S.+)$") end
    end
    if not who then return nil end
    local by = (who == "I" or who == "i") and env.me or C.person_named(env.people, who:lower())
    if not by then return nil end
    local does = said:find("^%S+%s+[dD]oes%s") or said:find("^%S+%s+[hH]as%s") or said:find("^%S+%s+%a+%s+do") or said:find("%s[oO]ver%s")
    local child, place = name:match("^(%a+)%s+[tT]o%s+(%S.+)$")
    if child then child = C.person_named(env.people, child:lower()) end
    if child then name = place end
    name = name:gsub("^[tT]he%s+", "")
    local from, to, when
    local bare, which = name:match("^(.-%S)%s+([tTnN]%a+)%s+[wW]eek$")
    which = (which or ""):lower()
    if which == "next" or which == "this" then
        from = D.add(D.week_start(env.today), which == "next" and 7 or 0)
        to, when = D.add(from, 6), which .. " week"
        if from < env.today then from = env.today end
    else
        local read = C.parse(name, { today = env.today, people = {}, kind = "event" })
        if not read.date or read.repeats or read.also or read.time or read.more then return nil end
        bare, from, to, when = read.title, read.date, read.ends_on or read.date, "on " .. D.short(read.date, env.today)
        if read.ends_on then when = "from " .. D.short(from, env.today) .. " to " .. D.short(to, env.today) end
        if from < env.today then from = env.today end
        if to < from or D.diff(from, to) > 31 then return nil end
    end
    local one = the_one(bare, env, child or nil, from) or the_one(bare, env, nil, from)
    if not one or one.rule ~= "event_date" or child and one.owner ~= child.id or one.owner == by.id then return nil end
    -- An appointment of a grown-up is nobody's to do for them.
    if not (one.owner and FH.hub.is_young(env, one.owner)) and tostring(one.rows[1].row.meta.with or "") == "" then return nil end
    local ops, days, any = {}, {}, 0
    for _, at in ipairs(one.rows) do
        local on, all = FH.away.not_along(at.row, by, from, to, env)
        any = any + #all
        if #on == 1 then ops[#ops + 1] = { op = "move", rule = "event_date", id = at.row.id, only = on[1], span = "once", with = by.short }
        elseif #on > 1 then ops[#ops + 1] = { op = "give_days", rule = "event_date", id = at.row.id, person_id = tostring(by.id), from = on[1], to = on[#on] } end
        for _, iso in ipairs(on) do days[#days + 1] = iso end
    end
    -- What is on another day or with somebody else this once is an entry of its own.
    for _, at in ipairs(one.rows) do
        local found = mah.db.mrql_query(FH.rules.entity_clause("event", env.tax) .. " AND meta.round_of = " .. FH.ui.int(at.row.id), { limit = 100, scope = "global" })
        for _, copy in ipairs(found and found.items or {}) do
            local meta = copy.meta
            local on = D.parse(meta.date) and meta.date:sub(1, 10)
            if on and (meta.repeats or "") ~= "" then
                local still, all = FH.away.not_along(copy, by, from, to, env)
                any = any + #all
                if #still > 0 then ops[#ops + 1] = { op = "give_days", rule = "event_date", id = copy.id, person_id = tostring(by.id), from = still[1], to = still[#still] } end
                for _, iso in ipairs(still) do days[#days + 1] = iso end
            elseif on and on >= from and on <= to then
                any = any + 1
                if not U.contains(FH.rules.company(meta.with, env.people), by.id) then
                    ops[#ops + 1], days[#days + 1] = { op = "move", rule = "event_date", id = copy.id, with = by.short }, on
                end
            end
        end
    end
    table.sort(days)
    local called, choices = "“" .. A.brief(one.title) .. "”", { new_one(one) }
    if #ops == 0 then return { kind = "move", title = one.title, says = any > 0 and by.short .. " goes along to " .. called .. " " .. when .. " already" or called .. " is not on " .. (when:gsub("^on ", "")), choices = choices, asks = "Something else?" } end
    local says = by.short .. (does and " does " or " goes along to ") .. called .. ", " .. FH.away.days_said(days, env) .. (#days == 1 and (one.rows[1].row.meta.time and " " .. one.rows[1].row.meta.time or "") .. ", only this time" or "")
    local op = ops[1]
    if #ops > 1 then
        op = { op = "for_each", ops = ops, says = says }
    end
    return { kind = "move", title = one.title, says = says, op = op, asks = "Something else?", choices = choices }
end

-- "Jonas can't do the bathroom on Saturday", which comes again: whose it is then, and no entry beside it. Whatever "Lena does
-- the bathroom on Saturday" would do is behind her name.
local CANNOT = { "[cC]an'?t", "[cC]annot", "[cC]an%s+not", "[wW]on't%s+be%s+able%s+to", "[iI]s%s+not%s+able%s+to", "[iI]sn't%s+able%s+to", "[wW]on'?t" }
local function cannot_do(said, env)
    said = said:gsub("\226\128\153", "'")
    local who, rest = nil, nil
    for _, words in ipairs(CANNOT) do if not who then who, rest = said:match("^(%S+)%s+" .. words .. "%s+(%S+%s+%S.*)$") end end
    local by = who and ((who == "I" or who == "i") and env.me or C.person_named(env.people, who:lower())) or nil
    if not by then return nil end
    local verb, what = rest:match("^(%a+)%s+(.+)$")
    if not verb then return nil end
    local bare, week = what:match("^(.-%S)%s+([tTnN]%a+%s+[wW]eek)$")
    if week and not (week:lower():find("^this") or week:lower():find("^next")) then bare = nil end
    local read = not bare and K.says_day(what, env.today) and C.parse(what, { today = env.today, people = {}, kind = "event" }) or nil
    if not bare and (not read or not read.date or read.date < env.today or read.repeats) then return nil end
    bare = (bare or read.title):gsub("^[tT]he%s+", ""):gsub("^[uU]p%s+", ""):gsub("^[oO]ut%s+", "")
    local there = K.series_named(bare, C.all_mentioned(bare, env.people), env, read and read.date or env.today)
    if #there == 0 or #there > 1 and not there[1].whole then return nil end
    local choices, one = {}, there[1]
    local chore = one.rule == "todo_due"
    -- Whose it is on these days: it may not be theirs at all.
    local from = read and read.date or week and D.add(D.week_start(env.today), week:lower():find("^next") and 7 or 0) or env.today
    if from < env.today then from = env.today end
    local to, theirs, has = read and (read.ends_on or read.date) or D.add(D.week_start(from), 6), false, nil
    for _, other in ipairs(there) do
        for _, at in ipairs(other.rows) do
            local row = at.row
            for _, iso in ipairs(FH.away.rounds(chore and "note" or "group", row.meta, from, to, env.today)) do
                for _, id in ipairs(FH.away.who_has(chore and "note" or "group", row, iso, env)) do
                    if id == by.id then theirs = true elseif not has then has = FH.hub.person_in(env, id) end
                end
            end
        end
    end
    local when = week and week:lower() or "on " .. D.short(read.date, env.today) .. (read.ends_on and " to " .. D.short(read.ends_on, env.today) or "")
    if not theirs and has then
        return { kind = "move", title = one.title, says = "“" .. A.brief(one.title) .. "” " .. when .. " is not " .. by.short .. "'s, " .. has.short .. " has it", asks = "Something else?", choices = { new_one(one) } }
    end
    for _, p in ipairs(env.people) do
        local given = p.id ~= by.id and (chore or not FH.hub.is_child(env.people, p.id) or tostring(one.rows[1].row.meta.with):find(p.short, 1, true)) and K.move(p.short .. " " .. K.third(verb:lower()) .. " " .. what, env) or nil
        if given and given.op and given.op.op ~= "capture" and #choices < 5 then choices[#choices + 1] = { label = p.short, op = given.op, clears = true } end
    end
    if #choices == 0 then return nil end
    choices[#choices + 1] = new_one(one)
    return { kind = "move", title = one.title, says = "“" .. A.brief(one.title) .. "” " .. when .. ": who does it, when " .. by.short .. " can't?",
        asks = "Tap who does it:", choices = choices }
end

-- "Lena is better", "Theo is healthy again tomorrow": the day before is the last one of what is on the calendar.
local WELL = { "is%s+better", "is%s+healthy", "is%s+well", "is%s+fine", "is%s+fit", "feels%s+better", "feels%s+fine", "is%s+recovered", "has%s+recovered", "is%s+no%s+longer%s+sick", "is%s+no%s+longer%s+ill", "is%s+not%s+sick%s+any%s*more", "isn't%s+sick%s+any%s*more",
    "is%s+back%s+at%s+school", "is%s+back%s+at%s+kita", "is%s+back%s+at%s+work", "is%s+back%s+to%s+school", "goes%s+back%s+to%s+school" }
local function is_well(said, env)
    local p, when = nil, nil
    for _, words in ipairs(WELL) do
        local who, behind = said:match("^(%S+)%s+" .. words .. "(.*)$")
        if who and not p then p, when = (who == "I" or who == "i") and env.me or C.person_named(env.people, who:lower()), behind end
    end
    if not p then return nil end
    when = U.trim((" " .. when .. " "):lower():gsub("%sagain%s", " "):gsub("%snow%s", " "))
    local from = env.today
    if when ~= "" and when ~= "today" then
        local read = C.parse("x " .. when, { today = env.today, people = {}, kind = "event" })
        if U.trim(read.title) ~= "x" or not read.date or read.repeats or read.ends_on or read.time or read.date < env.today then return nil end
        from = read.date
    end
    local head = FH.rules.entity_clause("event", env.tax)
    local found = head and mah.db.mrql_query(head .. " AND meta.ends_on >= " .. D.lit(from) .. " ORDER BY meta.ends_on ASC", { limit = 100, scope = "global" })
    for _, row in ipairs(found and found.items or {}) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local theirs = row.ownerId == p.id or #C.all_mentioned(tostring(row.name), { p }) > 0
        if theirs and D.parse(meta.date) and meta.date:sub(1, 10) <= from and not FH.rules.event_repeats(meta) and FH.away.sort_of(row.name, env.people, row.ownerId, meta.with) == "ill" then
            if meta.date:sub(1, 10) == from then
                return { kind = "move", title = row.name, says = p.short .. " is well: “" .. A.brief(row.name) .. "” comes off the calendar", op = { op = "delete", carrier = "event", id = row.id }, asks = "Something else?", choices = { { label = "Make a new entry", set = { kind = "event" } } } }
            end
            local last = D.add(from, -1)
            return { kind = "move", title = row.name, says = p.short .. " is well " .. (from == env.today and "again" or "from " .. D.short(from, env.today) .. " on") .. ": “" .. A.brief(row.name) .. "” until " .. D.short(last, env.today) .. ", instead of " .. D.short(meta.ends_on, env.today),
                op = { op = "move", rule = "event_date", id = row.id, ends_on = last }, asks = "Something else?", choices = { { label = "Make a new entry", set = { kind = "event" } } } }
        end
    end
    return nil
end

-- "Choir at 18:00 from now on", and it is at 17:30 from 20 January already: the parts of one series are one, and all of
-- them that are left change.
local function hour_for_good(said, env)
    local name, at, on = said:match("^(.-%S)%s+[aA]t%s+(%S+)%s+[fF]rom%s+(%S.*)$")
    if not name then name, at, on = said:match("^(.-%S)%s+[aA]t%s+(%S+%s*[ap]m)%s+[fF]rom%s+(%S.*)$") end
    if not name or not at:find("%d") then return nil end
    name = name:gsub("%s+[iI]s%s+[nN]ow$", ""):gsub("%s+[iI]s$", "")
    local from = on:lower() == "now on" and env.today or K.first_day((on:gsub("%s+[oO]n$", "")), env)
    local read = C.parse("x at " .. at, { today = env.today, people = {}, kind = "event" })
    local one = from and from >= env.today and read.time and the_one(name, env, nil, from)
    if not one or one.title:find('["\\]') then return nil end
    local chore = one.rule == "todo_due"
    local field, carrier = chore and "due" or "date", chore and "todo" or "event"
    local found = mah.db.mrql_query(FH.rules.entity_clause(carrier, env.tax) .. ' AND meta.repeats != "" AND name = "' .. one.title .. '"' .. (chore and " AND " .. FH.rules.TODO_OPEN or ""), { limit = 100, scope = "global" })
    local ops, first, parts, several, hour, of_series = {}, nil, {}, false, read.time, {}
    if read.either then hour = K.near(read.time, { time = one.rows[1].row.meta.time }) or read.time end
    for _, row in ipairs(found and found.items or {}) do
        local meta = row.meta
        local starts = type(meta) == "table" and row.ownerId == one.owner and not meta.round_of and D.parse(meta[field]) and meta[field]:sub(1, 10)
        local round = starts and D.next_round(starts, meta.repeats, from > starts and from or starts, meta.skips, meta.repeats_until)
        if round then
            if meta.series and parts[meta.series] then several = true end
            if meta.series then parts[meta.series] = true end
            if (meta.time or "") ~= hour then
                -- The first of its parts takes along those that come after it.
                local op, known = { op = "move", rule = one.rule, id = row.id, only = round, time = hour, span = "every" }, meta.series and of_series[meta.series]
                if not known then ops[#ops + 1] = op elseif round < ops[known].only then ops[known] = op end
                if meta.series then of_series[meta.series] = known or #ops end
                if not first or round < first then first = round end
            end
        end
    end
    -- (What is one entry is read elsewhere.)
    if one.rows[1].row.meta.series and from > env.today then several = true end
    if #ops == 0 or #ops > 7 or not several then return nil end
    local says = A.brief(one.title) .. " at " .. hour .. ", from " .. D.short(first, env.today) .. " on"
    return { kind = "move", title = one.title, says = says, op = { op = "for_each", ops = ops, says = says }, asks = "Something else?", choices = { new_one(one) } }
end

-- "School holidays until 16 April", which are on the calendar until the 9th: their last day.
local function lasts_until(said, env)
    local name, till = said:match("^(.-%S)%s+[uU]ntil%s+(.+)$")
    local head = name and #name > 2 and not K.says_day(name, env.today) and FH.rules.entity_clause("event", env.tax)
    if not head then return nil end
    name = name:gsub("%s+[iI]s$", ""):gsub("%s+[aA]re$", ""):gsub("%s+[lL]asts?$", ""):gsub("%s+[gG]oe?s?%s+on$", ""):lower()
    local read = C.parse("School holidays until " .. till, opts_of(env))
    local last = read.kind == "event" and read.title == "School holidays" and read.ends_on or nil
    if not last or last < env.today then return nil end
    local found, one = mah.db.mrql_query(head .. " AND meta.ends_on >= " .. D.lit(env.today) .. " ORDER BY meta.ends_on ASC", { limit = 100, scope = "global" }), nil
    for _, row in ipairs(found and found.items or {}) do
        -- The last one that has begun by then, and not Christmas for a day in April.
        if (row.name or ""):lower() == name and type(row.meta) == "table" and D.parse(row.meta.ends_on) and D.parse(row.meta.date) and not FH.rules.event_repeats(row.meta)
            and row.meta.date <= last and D.diff(row.meta.ends_on, last) < 22 and (not one or row.meta.date > one.meta.date) then one = row end
    end
    local was = one and one.meta.ends_on:sub(1, 10)
    if not was or was == last then return nil end
    return { kind = "move", title = one.name, says = A.brief(one.name) .. " until " .. D.short(last, env.today) .. ", instead of " .. D.short(was, env.today), asks = "Or:",
        op = { op = "move", rule = "event_date", id = one.id, ends_on = last }, choices = { { label = "Make a new entry", set = { kind = "event" } } } }
end

local OFF = { "pauses", "is%s+paused", "paused", "is%s+pausing", "takes%s+a%s+break", "has%s+a%s+break", "is%s+on%s+hold", "on%s+hold", "is%s+off", "off", "is%s+cancell?ed", "cancell?ed", "is%s+not%s+on", "stops" }
local AGAIN = { "starts%s+again", "begins%s+again", "is%s+back%s+on", "is%s+on%s+again", "is%s+back", "resumes", "comes%s+back" }
local MANY = { a = 1, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6 }
-- "Laundry starts again" and "swap dishwasher with Lena today": how this is said elsewhere, or nil. Only of what is there.
local function in_other_words(said, env)
    local low = said:lower()
    -- "Vacuum: Mira does it this week", "swap vacuum with Jonas this week"
    local chore, who, rest = said:match("^(.-%S)%s*:%s*(%a+)%s+does%s+it(.*)$")
    if chore and C.person_named(env.people, who:lower()) then return who .. " does " .. chore:sub(1, 1):lower() .. chore:sub(2) .. rest end
    local swapped, other = said:match("^([sS]wap%s+.-%s+with%s+(%a+))%s+this%s+week$")
    if swapped and C.person_named(env.people, other:lower()) then return swapped end
    for _, words in ipairs(AGAIN) do
        local what = low:match("^(%S.-)%s+" .. words .. "$")
        if what and not K.goes_on(said, env) and (the_one(what, env) or #(A.removed(env.today) or {}) > 0) then return said:sub(1, #what) .. " goes on" end
    end
    -- "Judo last time 24 February", "ballet only until the end of March".
    for _, words in ipairs({ "last%s+time%s+on", "last%s+time%s+is%s+on", "last%s+time%s+is", "last%s+time", "for%s+the%s+last%s+time%s+on", "for%s+the%s+last%s+time" }) do
        local ends, on = low:match("^(%S.-)%s+" .. words .. "%s+(%S.*)$")
        if ends and K.says_day(on, env.today) and the_one(ends, env) then return said:sub(1, #ends) .. " goes on until " .. on end
    end
    local ending, till = said:match("^(%S.-)%s+[oO]nly%s+[uU]ntil%s+(%S.*)$")
    if ending and the_one(ending, env) then return ending .. " until " .. till end
    -- "Piano moves to Tuesday 18:00 next week only".
    local once = said:match("^(.-%S)%s+[oO]nly$") or said:match("^(.-%S),?%s+[jJ]ust%s+[tT]his%s+[oO]nce$")
    if once and (low:find("%snext%s+week%s") or low:find("%sthis%s+week%s")) then return once end
    local thing, whom = said:match("^[sS]wap%s+(%S.-)%s+with%s+(%S.*)$")
    if thing then
        local name, on = whom:match("^(%S+)%s*(.*)$")
        local p = C.person_named(env.people, name:lower())
        local one = p and env.me and p.id ~= env.me.id and the_one(thing:gsub("^[tT]he%s+", ""):gsub("^[mM]y%s+", ""), env) or nil
        if not one or one.rule ~= "todo_due" then return nil end
        if on == "" then return "swap " .. one.title .. " " .. FH.ui.first_name(env.me.name) .. " and " .. FH.ui.first_name(p.name) end
        local iso = C.parse("x " .. on, opts_of(env)).date
        local taker = nil
        for _, at in ipairs(iso and one.rows or {}) do
            if #D.occurrences(at.begins, at.row.meta.repeats, iso, D.add(iso, 1), at.row.meta.skips, at.row.meta.repeats_until) > 0 then taker = A.whose_round(at.row, iso, env) == p.id and env.me or p end
        end
        return taker and FH.ui.first_name(taker.name) .. " does " .. one.title .. " " .. on or nil
    end
    return nil
end

-- What is off, and for how long: "swimming pauses until Easter", "no swimming for two weeks", "swimming is cancelled this month".
local BREAKS = { "break", "winter break", "autumn break", "spring break", "summer break", "easter break", "christmas break", "half term", "half-term", "holidays", "school holidays", "winter holidays", "autumn holidays", "spring holidays", "summer holidays", "easter holidays", "christmas holidays" }
local function off_so_long(said, env)
    local low = said:lower()
    -- "Delete judo", "Lena quit ballet": it stops, and what is over can be put back.
    local quit = said:match("^[dD]elete%s+(%S.*)$") or said:match("^[rR]emove%s+(%S.*)$")
    for _, words in ipairs({ "quit", "quits", "stopped", "gave%s+up", "gives%s+up", "has%s+quit", "has%s+stopped" }) do
        local by, what = said:match("^(%a+)%s+" .. words .. "%s+(%S.*)$")
        if not quit and by and C.person_named(env.people, by:lower()) then quit = what end
    end
    if quit then
        quit = quit:gsub("^[tT]he%s+", ""):gsub("^[mM]y%s+", "")
        return not K.says_day(quit, env.today) and not quit:lower():find("%sweek$") and the_one(quit, env) and "stop " .. quit or nil
    end
    local what, long = low:match("^no%s+(%S.-)%s+(for%s+%w+%s+%a+)$")
    if not what then what, long = low:match("^skip%s+(%S.-)%s+(for%s+%w+%s+%a+)$") end
    if not what then what, long = low:match("^pause%s+(%S.-)%s+(for%s+%w+%s+months?)$") end
    if not what then what, long = low:match("^no%s+(%S.-)%s+(this%s+month)$") end
    if not what then what, long = low:match("^skip%s+(%S.-)%s+(this%s+month)$") end
    if not what then what, long = low:match("^pause%s+(%S.-)%s+(this%s+month)$") end
    for _, words in ipairs(OFF) do
        for _, tail in ipairs({ "until%s+%S.*", "till%s+%S.*", "for%s+%w+%s+%a+", "this%s+month" }) do
            if not what then what, long = low:match("^(%S.-)%s+" .. words .. "%s+(" .. tail .. ")$") end
        end
    end
    -- "No football in the winter break, 15 to 19 February": the days say it all.
    local free, called, days = low:match("^no%s+(%S.-)%s+in%s+(.-)[,:%(]?%s+(%d.-)%)?$")
    if free and not what and U.contains(BREAKS, (called:gsub("^the%s+", ""))) and the_one(free, env) then return "no " .. free .. " " .. days end
    -- "Choir is cancelled next week", as "no choir next week".
    local off, week = nil, nil
    for _, words in ipairs({ "is%s+off", "is%s+cancell?ed", "is%s+not%s+on" }) do if not off then off, week = low:match("^(%S.-)%s+" .. words .. "%s+([tn][he][ix][st]%s+week)$") end end
    if off and the_one(off, env) then return "no " .. off .. " " .. week end
    local there = false
    for _, one in ipairs(what and #what < 60 and K.series_named(what, C.all_mentioned(what, env.people), env, env.today) or {}) do there = there or one.whole or false end
    if not there then return nil end
    if long:find("month$") and long:find("^this") then return "no " .. what .. " in " .. D.MONTH_NAMES[tonumber(env.today:sub(6, 7))] end
    local n = long:match("^for%s+(%w+)%s+months?$")
    if n then
        local many = tonumber(n) or MANY[n]
        if not many or many < 1 or many > 12 then return nil end
        return "pause " .. what .. " until " .. D.long(D.next_round(env.today, "monthly", D.add(env.today, many * 30 - 3))):gsub("^%a+,?%s+", "")
    end
    return "pause " .. what .. " " .. long
end

local move, asking = K.move, false
-- (A step before this one takes "from now on" off again and begins anew: once is enough.)
local function from_now_on(line, env, day, office, this_week)
    if asking then return nil end
    asking = true
    local fine, out = pcall(move, line, env, day, office, this_week)
    asking = false
    if not fine then error(out, 0) end
    return out
end
function K.move(text, env, day, office, this_week)
    -- "Piano until June" is with June, as in "piano every Monday until June".
    text = tostring(text or ""):gsub("^(%S.-%s[uU]ntil%s+)(%a+)[%.!]*$", function(lead, month) return R.MONTHS[month:lower()] and #month > 2 and lead .. "end of " .. month or nil end)
    local said = not day and not office and not this_week and #tostring(text) < 100 and U.trim(tostring(text or "")):gsub("[%.!]+$", "") or nil
    if said and said:find("[\n%?]") then said = nil end
    -- "Jonas does the school run in the week of 8 February": from its Monday to its Sunday.
    local lead, of = nil, nil
    if said then lead, of = said:match("^(.-%S)%s+[iI]?[nN]?%s*[tT]he%s+[wW]eek%s+[oO]f%s+(%d.*)$") end
    local within = lead and C.parse("x on " .. of, { today = env.today, people = {}, kind = "event" }).date or nil
    if within and D.add(D.week_start(within), 6) >= env.today then
        local function named(iso) return (D.long(iso):gsub("^%a+,?%s+", "")) end
        local there = K.move(lead .. " " .. named(D.week_start(within)) .. " to " .. named(D.add(D.week_start(within), 6)), env)
        if there then return there end
    end
    local other = said and in_other_words(said, env) or nil
    if other and other:lower() ~= said:lower() then
        local there = K.move(other, env, day, office, this_week)
        if there then return there end
    end
    -- "Choir is every Thursday now", and it is on Wednesdays.
    local what, days = nil, nil
    if said then what, days = said:match("^(.-%S)%s+[iI]s%s+[eE]very%s+(.+)%s+[nN]ow$") end
    if said and not what then what, days = said:match("^(.-%S)%s+[iI]s%s+[nN]ow%s+[eE]very%s+(.+)$") end
    if what and R.WEEKDAYS[days:lower():match("^%a+")] and the_one(what, env) then
        local change = from_now_on(what .. " only on " .. days .. " from now on", env, day, office, this_week)
        if change then return change end
    end
    -- "Gym only on Mondays", which is there on Mondays and Wednesdays: said of what comes again it is for good.
    local bare = said and (said:match("^(.-%S)%s+[oO]nly%s+[oO]n%s+%a+$") or said:match("^(.-%S)%s+[oO]n%s+%a+%s+[oO]nly$"))
    if bare and the_one(bare, env) then
        local change = from_now_on(bare .. " only on " .. (said:match("[oO]n%s+(%a+)$") or said:match("[oO]n%s+(%a+)%s+[oO]nly$")) .. " from now on", env, day, office, this_week)
        if change then return change end
    end
    -- (The step before reads "until 30 March" of what ends on 5 January as that day.)
    local there = said and (lasts_until(said, env) or goes_on(said, env)) or nil
    if there then return there end
    there = said and (hour_for_good(said, env) or is_well(said, env) or for_each(said, env) or after_all(said, env) or goes_these_days(said, env) or cannot_do(said, env)) or nil
    if there then return there end
    there = move(text, env, day, office, this_week)
    if there and said then return or_all(there, said, env) end
    if there or not said then return there end
    return in_term(said, env) or in_turns(said, env) or also_on(said, env) or another_hour(said, env)
end

-- After the holidays were settled: the same lessons need not be ticked again for the next ones.
local settle = A.OPS.away
A.OPS.away = function(args, env)
    local out = settle(args, env)
    if args.carrier ~= "event" or not D.parse(args.ends) or D.diff(args.starts, args.ends) < 3 then return out end
    local free = A.entry("group", args.id, "event", env.tax)
    if FH.away.sort_of(free.name, env.people, free.ownerId, free.meta.with) ~= "school" then return out end
    local rows, names = {}, {}
    for _, keys in ipairs(type(args.items) == "table" and args.items or {}) do
        for kind, id in tostring(keys):gmatch("(%a+):(%d+)") do
            local row = (kind == "group" or kind == "note") and A.entry(kind, id, kind == "note" and "todo" or "event", env.tax)
            local meta = row and row.meta or {}
            local child = row and (FH.hub.is_young(env, row.ownerId) or FH.hub.about_child(row.name, env.people) or (" " .. tostring(row.name):lower() .. " "):find("%Wschool%W"))
            if child and meta.repeats and meta.repeats ~= "daily" and not meta.round_of and not FH.away.on_school_days(meta) then
                rows[#rows + 1] = { rule = kind == "note" and "todo_due" or "event_date", id = FH.ui.positive_int(id) }
                if not U.contains(names, A.brief(row.name)) then names[#names + 1] = A.brief(row.name) end
            end
        end
    end
    if #rows > 0 and #rows < 8 then
        -- What lasts comes before who does the next one.
        local lasting = { label = "Always leave out " .. FH.shopping.names(names) .. " in the school holidays", op = { op = "term_only", entries = rows } }
        out.offer = out.offer and { choices = { lasting, (out.offer.choices or { out.offer })[1] } } or lasting
    end
    return out
end

-- "No school run on Friday", and it is off then anyway.
local cancelled = K.cancelled
function K.cancelled(read, env, text)
    local so_long = off_so_long((U.trim(tostring(text or "")):gsub("[%.!]+$", "")), env)
    if so_long and so_long:lower() ~= U.trim(tostring(text)):lower() then
        local there = K.cancelled(C.parse(so_long, opts_of(env)), env, so_long)
        if there then return there end
    end
    local there = cancelled(read, env, text)
    if there then return or_all(there, (U.trim(tostring(text)):gsub("[%.!]+$", "")), env) end
    local name = not there and read.date and (read.title:match("^[nN]o%s+(.+)$") or read.title:match("^[sS]kip%s+(.+)$"))
    local one = name and the_one(name, env)
    if one then
        for _, at in ipairs(one.rows) do
            if tostring(at.row.meta.skips):find(read.date, 1, true) then return { kind = "move", title = one.title, says = A.brief(one.title) .. " is off on " .. D.short(read.date, env.today) .. " already." } end
        end
    end
    return there
end

-- "Ballet every Tue and Thu 16:30 Lena until July": whoever stands between the days and the end of it has both days.
local ENDS_AT = R.set_of("until till til")
local ENDS = R.set_of("until till til from starting since")
local BETWEEN = R.set_of("with at and in the turns term time")
local function who_last(text, people, today)
    local at = 1
    while at do
        local from_here, one, two, stop = text:match("()(%a+)%s+[aA&][nN]?[dD]?%s+(%a+)()", at)
        if not from_here then return text end
        at = from_here
        if R.WEEKDAYS[one:lower()] and R.WEEKDAYS[two:lower()] then
            local first, tail = nil, nil
            for from, word in text:gmatch("()(%S+)") do
                if from >= stop and ENDS[word:lower()] and not first and not text:sub(stop, from):find("%d%s+$") then first, tail = from, text:sub(from) end
            end
            local bare = not first and text:sub(stop):lower():find("%sfor%s+%a+%s*$")
            if bare then first, tail = #text + 1, "" elseif not first or not (C.names_day(tail, today) or R.feast_named(R.words_of(tail), 2) or tail:lower():find("%seaster") or R.MONTHS[tail:lower():match("(%a+)%s*%d*%s*$") or ""]) then return text end
            if tail:find(",") or (" " .. tail:lower() .. " "):find("%sand%s") then return text end
            -- What begins in May is no single Monday.
            if not (" " .. text:sub(1, at):lower()):find("%s[e][av][ce][rh]") and not bare and not ENDS_AT[tail:lower():match("^%a+")] then text, stop, first = text:sub(1, at - 1) .. "every " .. text:sub(at), stop + 6, first + 6 end
            local kept, who, named = {}, {}, false
            for word in text:sub(stop, first - 1):gsub("%s[fF]or%s", " "):gmatch("%S+") do
                local plain = word:lower()
                if word:find("%d") or plain == "at" or plain == "am" or plain == "pm" then
                    if #who > 0 then return text end
                    kept[#kept + 1] = word
                elseif BETWEEN[plain] then who[#who + 1] = word
                else
                    local known = plain == "me" or plain == "us"
                    for _, p in ipairs(people) do if tostring(p.name):lower():match("^%S+") == plain then known = true end end
                    if not known then return text end
                    who[#who + 1], named = word, true
                end
            end
            if not named then return text end
            return U.trim(text:sub(1, stop - 1) .. " " .. (#kept > 0 and table.concat(kept, " ") .. " " or "") .. tail .. " " .. table.concat(who, " "))
        end
        at = stop - #two
    end
    return text
end

-- "Tidy desk every Wednesday Lena and Theo, each their own", "Lena and Theo each tidy their desk every Wednesday": one
-- for each of them, as lines of their own, or nil.
local function each_own(text, people)
    local line, own = U.trim((text:gsub("[%.!]+%s*$", ""))), 0
    for _, tail in ipairs({ ",?%s+[eE]ach%s+of%s+them%s*$", ",?%s+[eE]ach%s+on%s+their%s+own%s*$", ",?%s+[eE]ach%s+their%s+own%s*$", ",?%s+[eE]ach%s+for%s+themselves%s*$", ",?%s+[eE]ach%s*$" }) do
        if own == 0 then line, own = line:gsub(tail, "") end
    end
    local function known(word)
        for _, p in ipairs(people) do if tostring(p.name):lower():match("^%S+") == word:lower() then return true end end
        return false
    end
    local names, rest = {}, nil
    if own > 0 then
        -- From the end: "Lena, Mira and Theo".
        local left, last = line:match("^(.*%S)%s+(%S+)$")
        while last and known(last) do
            table.insert(names, 1, last)
            rest = left
            local more = left:match("^(.*%S)%s+[aA]nd$") or left:match("^(.*%S)%s+&$") or left:match("^(.*%S),$")
            if not more then break end
            left, last = more:match("^(.*%S)%s+(%S+)$")
        end
        if rest then rest = (rest:gsub("%s+[fF]or$", "")) end
    else
        local who, job = line:match("^(%S.-)%s+each%s+(%S.+)$")
        for word in (who or ""):gmatch("[^%s,]+") do
            if known(word) then names[#names + 1] = word elseif word ~= "and" and word ~= "&" then return nil end
        end
        rest = job
    end
    if #names < 2 or not rest then return nil end
    local out = {}
    for i, name in ipairs(names) do out[i] = rest .. " " .. name end
    return out
end

-- "Jonas away in April" is all of April.
local function whole_month(text, today)
    local head, month, tail = text:match("^(.-%s[aA]way)%s+[iI]n%s+(%a+)([%.!]*)$")
    if not head then head, month, tail = text:match("^(.-%s[aA]way)%s+all%s+of%s+(%a+)([%.!]*)$") end
    local m = month and #month > 2 and R.MONTHS[month:lower()]
    if not m then return text end
    local y, now, day = D.parse(today)
    local year = m < now and y + 1 or y
    return head .. " " .. (m == now and day or 1) .. " " .. month .. " to " .. D.days_in_month(year, m) .. " " .. month .. tail
end

-- "Lena chess every Monday 15:00, Mira or Jonas picks her up", "swimming with Mira or Jonas": who it is, is still open.
-- The line without it, and the two; or nil.
local GOES, WHOM = R.set_of("picks pick takes take brings bring drives drive collects collect fetches fetch"), R.set_of("her him them")
local function either_goes(line, people)
    local function named(word) return C.person_named(people, word:lower()) end
    local head, one, two, does, whom, rest = line:match("^(.-%S),?%s+(%a+)%s+or%s+(%a+)%s+(%a+)%s+(%a+)%s*(%a*)[%.!]?$")
    if head and named(one) and named(two) and GOES[does:lower()] and (WHOM[whom:lower()] or named(whom)) and (rest == "" or rest:lower() == "up" or rest:lower() == "there" or rest:lower() == "home" or rest:lower() == "along") then
        return head, named(one), named(two)
    end
    one, two, does, whom, rest = line:match("^(%a+)%s+or%s+(%a+)%s+(%a+)%s+(%a+)%s+to%s+(.+)$")
    if one and named(one) and named(two) and GOES[does:lower()] and named(whom) then return whom .. " " .. rest, named(one), named(two) end
    head, one, two, rest = line:match("^(.-%S)%s+with%s+(%a+)%s+or%s+(%a+)(.*)$")
    if head and named(one) and named(two) and (rest == "" or rest:find("^[%s,%.]")) then return U.trim(head .. rest), named(one), named(two) end
    return nil
end

local parse = C.parse
function C.parse(text, opts)
    text = tostring(text or "")
    if opts.people and not opts.kind and not text:find("\n") and text:find("%sor%s") then
        local head, one, two = either_goes(text, opts.people)
        local read = head and parse(head, opts) or nil
        if read and read.kind == "event" and read.date and not read.with and not read.more and read.person_id and read.person_id ~= one.id and read.person_id ~= two.id then
            read.either_of = { one, two }
            return read
        end
    end
    if opts.people and not opts.kind and not text:find("\n") and text:lower():find("%seach") then
        local lines = each_own(text, opts.people)
        local read = lines and parse(lines[1], opts) or nil
        if read and read.kind == "todo" and read.person_id and not read.more then
            read.more = { unpack(lines, 2) }
            return read
        end
    end
    if opts.people and not text:find("\n") then text = whole_month(text, opts.today) end
    if opts.people and not text:find("\n") then text = who_last(text, opts.people, opts.today) end
    -- "Lena is ill today and tomorrow" is one absence.
    if opts.people and not text:find("\n") then
        local before, behind = (" " .. text .. " "):match("^(.-)%s+[tT]oday%s+and%s+[tT]omorrow%s*[%.!]?(.-)$")
        if before and U.trim(before) ~= "" then
            local read = parse(U.trim(before .. " today until tomorrow " .. behind), opts)
            if read.kind == "event" and read.ends_on and FH.away.sort_of(read.title, opts.people, read.person_id, read.with) then return read end
        end
    end
    -- "Football Theo Mon and Wed 16:00-17:30 except holidays": what has holidays comes every week.
    local low_line = " " .. text:lower() .. " "
    if opts.people and not text:find("\n") and not opts.repeats and (low_line:find("%sexcept%s+[%a%s]-holidays%s") or low_line:find("%snot%s+[id][nu]%a*%s+[%a%s]-school%s+holidays%s") or low_line:find("%sin%s+term%s*%-?time%s"))
        and not low_line:find("%severy%s") and not low_line:find("%seach%s") and not low_line:find("%sweekly") and not low_line:find("%sdaily") and not low_line:find("%sweekdays") and not low_line:find("%smonth") then
        for at, word in text:gmatch("()(%a+)") do
            if R.WEEKDAYS[word:lower()] then
                local all = C.parse(text:sub(1, at - 1) .. "every " .. text:sub(at), opts)
                if all.repeats == "weekly" and all.school_days and not all.more then return all end
                break
            end
        end
    end
    -- "Piano lesson 10 times from 12 January" is once a week, as with "from Thursday".
    local lesson, times, since = text:match("^(.-%S)%s+(%d%d?%s+[tT]imes)%s+([fF]rom%s+%S.*)$")
    if lesson and not opts.repeats and not (" " .. text:lower() .. " "):find("%severy%s") and not text:lower():find("%sweekly") and not text:lower():find("%sdaily") and not text:lower():find("%seach%s") then
        local weekly = parse(lesson .. " every week " .. times .. " " .. since, opts)
        if weekly.kind == "event" and weekly.repeats == "weekly" and weekly.ends_on == nil then return weekly end
    end
    -- "Jonas and me take turns", "club Theo Mon Wed Fri except school holidays": every one of them.
    text = text:gsub("(%s[aA]nd%s+)me(%s+take%s+turns)", "%1I%2"):gsub("(%s[aA]nd%s+)me(%s+in%s+turns)", "%1I%2")
    local read = parse(text, opts)
    -- "Gym Mon Wed Fri except holidays": what is left in the name means those of the school.
    if (read.kind == "event" or read.kind == "todo") and tostring(read.title):lower():find("except.*holidays") and not text:lower():find("school%s+holidays") then
        local school = text:gsub("([eE]xcept)%s+holidays", "%1 school holidays"):gsub("([eE]xcept)%s+[iIdD]%a+%s+holidays", "%1 school holidays"):gsub("([eE]xcept)%s+[iIdD]%a+%s+the%s+holidays", "%1 school holidays"):gsub("([eE]xcept)%s+the%s+holidays", "%1 school holidays"):gsub("([nN]ot%s+in)%s+holidays", "%1 school holidays")
        if school ~= text then return C.parse(school, opts) end
    end
    if read.kind == "event" and read.also and not read.repeats and not text:find("\n") and not text:lower():find("%severy%s") then
        local low = " " .. text:lower() .. " "
        if low:find("%sexcept%s+t?h?e?%s*school%s+holidays") or low:find("%snot%s+[id][nu]%a*%s+t?h?e?%s*school%s+holidays") or low:find("%sin%s+term%s*%-?time") then
            for at, word in text:gmatch("()(%a+)") do
                if R.WEEKDAYS[word:lower()] then
                    local all = parse(text:sub(1, at - 1) .. "every " .. text:sub(at), opts)
                    if all.repeats == "weekly" and all.school_days then read = all end
                    break
                end
            end
        end
    end
    -- "Make lunch boxes Monday to Friday" is ticked every day, and of every week; "28 December to 1 January", or next
    -- week's, once on each of these days.
    if read.kind == "todo" and read.ends_on and read.date and not read.repeats and not opts.repeats and opts.people and not text:find("\n") then
        local days = D.long(read.date):gsub("^%a+ ", "") .. " to " .. D.long(read.ends_on):gsub("^%a+ ", "")
        local weekly, once = C.every_day_of(text), C.every_day_of(text, days)
        local all = weekly and parse(weekly, opts) or nil
        if all and all.kind == "todo" and all.repeats then
            all.only_week = once and { text = once, from = read.date, to = read.ends_on } or nil
            read = all
        elseif D.diff(read.date, read.ends_on) < 32 then
            read.repeats, read.until_day, read.ends_on, read.week, read.hint, read.unread = "daily", read.ends_on, nil, nil, nil, nil
        end
    end
    if read.repeats and (read.kind == "todo" or read.kind == "event") then
        local title = read.title
        -- "Gym also on Thursdays", and there is none yet.
        for _, too in ipairs({ "%s+[aA]lso$", "%s+[tT]oo$", "%s+[aA]s%s+[wW]ell$" }) do title = title:gsub(too, "") end
        -- "Lena or Theo sets the table": set the table.
        local verb = title:match("^(%a+)%s")
        local plain = read.kind == "todo" and verb and tostring(read.with):find(FH.rules.TURNS, 1, true) == 1 and K.plain_verb(verb:lower()) or nil
        if plain and C.begins_job(R.words_of(plain .. " it")) then title = plain .. title:sub(#verb + 1) end
        if title ~= "" and title ~= read.title then read.title = title end
    end
    return read
end

-- "Climbing is not in the school holidays", and its kit is packed all the same: that is one tap.
local function kit_too(out, args, env)
    if type(out) ~= "table" or out.offer or args.term ~= "1" or args.rule ~= "event_date" then return out end
    local row = A.entry("group", args.id, "event", env.tax)
    for _, one in ipairs(A.chores(env)) do
        if type(one.meta) == "table" and not FH.away.daily(one.meta.repeats) and not FH.away.on_school_days(one.meta) and FH.away.goes_with(one.name, row.name) then
            out.offer = { label = "“" .. A.brief(one.name) .. "” too", op = { op = "move", rule = "todo_due", id = one.id, span = "every", term = "1" } }
            return out
        end
    end
    return out
end
local move_op, each_day = A.OPS.move, A.OPS.each_day
A.OPS.move = function(args, env) return kit_too(move_op(args, env), args, env) end
A.OPS.each_day = function(args, env) return kit_too(each_day(args, env), type(args.ops) == "table" and args.ops[1] or {}, env) end

-- A lesson that is removed for good: its bag as well.
local removed = A.OPS.delete
A.OPS.delete = function(args, env)
    local kit = nil
    if args.carrier == "event" and not args.part and not args.once then
        local fine, row = pcall(A.entry, "group", args.id, "event", env.tax)
        if fine and FH.rules.event_repeats(row.meta) and not row.meta.round_of then kit = A.stop_too({ name = row.name, meta = row.meta }, env.today, env) end
    end
    local out = removed(args, env)
    if kit then out.offer = A.and_offer(out.offer, kit) end
    return out
end

local preview = K.preview
function K.preview(read, args, env)
    if read and read.either_of and tostring(args.with or "") == "" and not tostring(args.touched):find("with", 1, true) then
        local one, two = read.either_of[1].name:match("^%S+"), read.either_of[2].name:match("^%S+")
        local choices = { { label = one, set = { with = one } }, { label = two, set = { with = two } } }
        if read.repeats then choices[3] = { label = "In turns", set = { with = FH.rules.TURNS .. one .. ", " .. two } } end
        return { text = "Who goes along?", choices = choices }
    end
    local out = preview(read, args, env)
    if not out and read and read.only_week and tostring(args.touched or "") == "" then
        return { text = "", choices = { { label = "Only " .. D.short(read.only_week.from, env.today) .. " to " .. D.short(read.only_week.to, env.today), op = { op = "capture", text = read.only_week.text }, clears = true } } }
    end
    return out
end
