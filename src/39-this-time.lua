-- FH.asks, what a line changes for one time of something that is there: "bins on Friday this week", "Mira does the bins
-- this week", "no swimming 29 Dec and 5 Jan", and "change climbing to Friday". "Climbing is now at 17:00" is for good.
local K, C, A, D, R = FH.asks, FH.capture, FH.actions, FH.dates, FH.when
local move, cancelled, preview = K.move, K.cancelled, K.preview

local BINS = R.set_of("bin bins rubbish trash garbage out the day")

-- The home whose bin day is no chore yet, where these words are about the bins.
local function bin_home(what, env)
    local n = 0
    for _, word in ipairs(R.words_of(what)) do
        if not BINS[word.key] then return nil end
        n = n + 1
    end
    local row, home = nil, nil
    if n > 0 then row, home = K.chore_named("take", "bins", env) end
    return not row and home or nil
end

local function week_of(which, env)
    local monday = D.week_start(env.today)
    if which:lower() == "next" then return D.add(monday, 7), D.add(monday, 14) end
    return env.today, D.add(monday, 7)
end

-- "Bins on Friday this week", "bins moved to Friday": the collection of that week.
local function bins_to(what, when, env)
    local to = K.when_only(when:lower(), env.today)
    local home = to and to.date and not to.repeats and bin_home(what, env)
    if not home then return nil end
    local monday, round = D.week_start(to.date), nil
    for i = 0, 6 do
        local iso = D.add(monday, i)
        if iso >= env.today and FH.util.contains(home.meta.trash_days, D.weekday_name(iso)) then
            if iso == to.date then return nil end
            if not round or math.abs(D.diff(iso, to.date)) < math.abs(D.diff(round, to.date)) then round = iso end
        end
    end
    if not round then return nil end
    return { kind = "move", title = "Bins out", says = "Move Bins out to " .. D.short(to.date, env.today) .. ", only this time, instead of " .. D.short(round, env.today),
        op = { op = "move", rule = "bin_day " .. round, id = home.id, date = to.date, only = round, span = "once" } }
end

-- "Mira does the bins this week": the round of that week is hers.
local function gives_once(text, env)
    local bare, which = text:match("^(.-%S)%s+([tTnN]%a+)%s+[wW]eek$")
    if not which or which:lower() ~= "this" and which:lower() ~= "next" then return nil end
    local first, stop = week_of(which, env)
    for i = 0, D.diff(first, stop) - 1 do
        local given = K.gives(bare, env, D.add(first, i))
        if given and given.op then return { kind = "move", title = bare, op = given.op, says = given.label .. ", only this time" } end
    end
    return nil
end

local inside = false
local function this_time(text, env)
    text = FH.util.trim(tostring(text or "")):gsub("[%.!]+$", "")
    if #text > 100 or text:find("[\n%?]") then return nil end
    -- "Climbing is now at 17:00", without a day.
    local called, clock = text:match("^(.-%S)%s+[nN]ow%s+at%s+(%d%S*)$")
    if not called then called, clock = text:match("^(.-%S)%s+[aA]t%s+(%d%S*)%s+[nN]ow$") end
    if called and not K.says_day(called, env.today) then
        local there = K.move((called:gsub("%s+[iI]s$", "")) .. " at " .. clock .. " from now on", env)
        local once = there and there.op and there.op.span == "every" and move(text, env)
        if once and once.op and once.op.only then there.once = once end
        return there and there.op and there or nil
    end
    local given = gives_once(text, env)
    if given then return given end
    local what, when = text:match("^[cC]hange%s+(%S.-)%s+to%s+(%S.*)$")
    if what then
        local there = K.when_only(when:lower(), env.today) and (bins_to(what, when, env) or move("move " .. what .. " to " .. when, env))
        return there and (there.op or there.choices) and there or nil
    end
    local week, which = text:match("^(.-%S)%s+([tTnN]%a+)%s+[wW]eek$")
    which = (which or ""):lower()
    if which ~= "this" and which ~= "next" then week = nil end
    local line = week or text
    what, when = line:match("^(.-%S)%s+moved%s+to%s+(%S.*)$")
    if not what then what, when = line:match("^[mM]ove%s+(%S.-)%s+to%s+(%S.*)$") end
    if what then return bins_to(what, when, env) end
    if not week then return nil end
    for _, link in ipairs({ "%s+on%s+", "%s+" }) do
        what, when = line:match("^(.-%S)" .. link .. "(%a+)$")
        if what and R.WEEKDAYS[when:lower()] then
            local on = when
            if which == "next" then
                local _, month, date = D.parse(D.add(D.week_start(env.today), 6 + (R.WEEKDAYS[when:lower()] + 6) % 7 + 1))
                on = date .. "." .. month .. "."
            end
            local there = bins_to(what, on, env) or move(what .. " moved to " .. on, env, nil, nil, which == "this")
            if there and there.op and there.op.only and (there.op.date ~= there.op.only) then return there end
        end
    end
    return nil
end

function K.move(text, env, day, office, this_week)
    if inside or day or office or this_week then return move(text, env, day, office, this_week) end
    inside = true
    local fine, there = pcall(this_time, text, env)
    inside = false
    if not fine then error(there, 0) end
    return there or move(text, env)
end

-- Several rounds of one series at once: args.days are { "2026-12-29", ... }, args.also its other weekdays.
A.op("skip_days", function(args, env)
    local rule = FH.rules.get(args.rule or "event_date")
    if not rule or rule.id ~= "event_date" and rule.id ~= "todo_due" then A.fail("That cannot be done from here.") end
    local kind, ops, gone, name = rule.id == "todo_due" and "note" or "group", {}, {}, nil
    for _, id in ipairs({ args.id, unpack(type(args.also) == "table" and args.also or {}) }) do
        local row = A.entry(kind, id, rule.carrier, env.tax)
        local mine = {}
        for _, day in ipairs(type(args.days) == "table" and args.days or {}) do
            local iso = A.need_date(day)
            local rounds, now = FH.away.rounds(kind, row.meta, iso, iso, env.today)
            if rounds[1] == iso and iso >= env.today then mine[#mine + 1], mine.now = iso, mine.now or now or false end
        end
        if #mine > 0 then
            table.sort(mine)
            ops[#ops + 1] = FH.away.skip({ kind = kind, row = row, rounds = mine, now = mine.now or false }, mine[1], mine[#mine], env)
            for _, iso in ipairs(mine) do gone[#gone + 1] = iso end
        end
        name = name or row.name
    end
    if #gone == 0 then A.fail("Those were moved or skipped already. Reload the page.") end
    table.sort(gone)
    return { message = A.brief(name) .. ": not on " .. K.days_text(gone, env) .. ".", undo = #ops == 1 and ops[1] or { op = "undo_all", ops = ops } }
end)

-- "No swimming 29 Dec and 5 Jan"
local function skips_days(read, env)
    local words = read.also and read.date and read.date >= env.today and not (read.repeats or read.more or read.time) and K.off_words(read.title, env.people)
    if not words or #words == 0 then return nil end
    local days, all = { read.date, unpack(read.also) }, {}
    for _, iso in ipairs(days) do
        local found, theirs = K.find(words, C.all_mentioned(read.title, env.people), env, iso, D.add(iso, 1), nil, true)
        if #found ~= 1 or not theirs then return nil end
        all[#all + 1] = found[1]
    end
    local item, ids = all[1].item, {}
    for _, one in ipairs(all) do
        local other = one.item
        if (other.repeats or "") == "" or other.stands_for or other.rule ~= item.rule or other.title ~= item.title or other.owner_id ~= item.owner_id then return nil end
        if not FH.util.contains(ids, other.id) then ids[#ids + 1] = other.id end
    end
    return { kind = "move", title = item.title, says = "Skip " .. A.brief(item.title) .. " on " .. K.days_text(days, env),
        op = { op = "skip_days", rule = item.rule, id = ids[1], also = { unpack(ids, 2) }, days = days } }
end

function K.cancelled(read, env, text)
    return skips_days(read, env) or cancelled(read, env, text)
end

function K.preview(read, args, env)
    local ask = preview(read, args, env)
    -- "Make the lunch box Mon to Fri" is a job, and more likely of every week than five days long.
    if not ask and read.kind == "event" and read.ends_on and not (read.repeats or read.time or read.more or read.explicit) and tostring(args.touched or "") == "" then
        local w = R.words_of(A.text(args.text, A.LINE_MAX))
        for i = 2, C.begins_job(w) and #w - 2 or 0 do
            local from, to = R.WEEKDAYS[w[i].key], w[i + 1].key == "to" and R.WEEKDAYS[w[i + 2].key]
            if from == 1 and to == 5 then return { text = "Or a to-do:", choices = { { label = "Every weekday", set = { kind = "todo", repeats = "weekdays" } } } } end
        end
    end
    if not (read.kind == "move" and read.once and ask and ask.choices) then return ask end
    return { text = "Or:", choices = { { label = "Only " .. D.short(read.once.op.only, env.today), op = read.once.op, clears = true }, unpack(ask.choices) } }
end
