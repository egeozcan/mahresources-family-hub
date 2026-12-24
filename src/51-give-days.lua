-- FH.asks and FH.actions, a whole week of a daily job and another companion: "Jonas does the dishes next week", "gym on
-- 9 January with Mira", "Mira goes along to gym on Saturday".
local K, C, A, D, H, U, Y = FH.asks, FH.capture, FH.actions, FH.dates, FH.hub, FH.util, FH.away

-- The rounds of a daily job from `from` to `to` that are not yet those of `person`: { iso, ... }, and all of them.
local function not_theirs(row, person, from, to, env)
    local out, all = {}, Y.rounds("note", row.meta, from, to, env.today)
    for _, iso in ipairs(all) do if not U.contains(Y.who_has("note", row, iso, env), person.id) then out[#out + 1] = iso end end
    return out, all
end
local function days_said(days, env)
    local last = days[#days]
    return #days > 2 and D.diff(days[1], last) == #days - 1 and D.short(days[1], env.today) .. " to " .. D.short(last, env.today) or K.days_text(days, env)
end

-- "Jonas does the dishes" (`bare`) from `from` until before `stop`: all of these days, as the answer to a line. nil when it
-- is no job of every day, or only one of them is left.
function K.gives_days(bare, from, stop, env)
    local given, i = nil, 0
    while not given and D.add(from, i) < stop do
        given = K.gives(bare, env, D.add(from, i))
        i = i + 1
    end
    if not given or not given.op or given.op.rule ~= "todo_due" then return nil end
    local row = A.entry("note", given.op.id, "todo", env.tax)
    if not H.DAILY[row.meta.repeats or ""] then return nil end
    local to = D.add(stop, -1)
    local days, all = not_theirs(row, given.p, from, to, env)
    local name = "“" .. A.brief(row.name) .. "”"
    if #days == 0 then return { kind = "move", title = bare, says = given.p.short .. " has " .. name .. " " .. (#all == 1 and "on " or "") .. days_said(all, env) .. " already." } end
    if #days == 1 then
        local one = K.gives(bare, env, days[1])
        return one and one.op and { kind = "move", title = bare, op = one.op, says = one.label .. ", only this time" } or nil
    end
    return { kind = "move", title = bare, says = "Give " .. name .. " to " .. given.p.short .. ", " .. days_said(days, env),
        op = { op = "give_days", id = row.id, person_id = tostring(given.p.id), from = from, to = to } }
end

-- The rounds of an event from `from` to `to` on which `person` does not go along yet, and all of them.
function Y.not_along(row, person, from, to, env)
    local out, all = {}, Y.rounds("group", row.meta, from, to, env.today)
    for _, iso in ipairs(all) do
        local with = FH.rules.goes_along(row.meta, iso) or row.meta.with
        if not U.contains(FH.rules.company(with, env.people), person.id) then out[#out + 1] = iso end
    end
    return out, all
end
Y.days_said = days_said

A.op("give_days", function(args, env)
    local event = args.rule == "event_date"
    local row, person = A.entry(event and "group" or "note", args.id, event and "event" or "todo", env.tax), A.person(args.person_id, env)
    local from, to = A.need_date(args.from), A.need_date(args.to)
    if event then
        if from < env.today then from = env.today end
        if not person or from > to or D.diff(from, to) > 31 then A.fail("That cannot be done from here.") end
        local on, any = Y.not_along(row, person, from, to, env)
        if #on == 0 then A.fail(person.short .. " goes along on those days already. Reload the page.") end
        local freq = FH.rules.event_repeats(row.meta)
        local extra, off = Y.give({ kind = "group", row = row, rounds = on, freq = freq, daily = Y.daily(freq), turns = #on < #any }, to, person, env)
        return { message = A.brief(row.name) .. ": with " .. person.short .. " " .. (#on == 1 and "on " or "") .. days_said(on, env) .. ".", undo = { op = "undo_all", ops = { extra, off } } }
    end
    if from < env.today then from = env.today end
    local freq = row.meta.repeats or ""
    if not person or not H.DAILY[freq] or from > to or D.diff(from, to) > 31 then A.fail("That cannot be done from here.") end
    local days, all = not_theirs(row, person, from, to, env)
    if #days == 0 then A.fail("Those days are " .. person.short .. "'s already. Reload the page.") end
    local one = { kind = "note", row = row, rounds = days, freq = freq, daily = Y.daily(freq), turns = #days < #all, now = days[1] == row.meta.due:sub(1, 10) }
    local copy, skip = Y.give(one, to, person, env)
    return { message = A.brief(row.name) .. ": " .. person.short .. " has it " .. (#days == 1 and "on " or "") .. days_said(days, env) .. ".", undo = { op = "undo_all", ops = { copy, skip } } }
end)

-- "Jonas picks up Theo on Tuesday", where that is on the calendar of every school day: whom he has to fetch, or nil.
local FETCHES = { "^(%S+)%s+picks%s+up%s+(%S+)$", "^(%S+)%s+picks%s+(%S+)%s+up$", "^(%S+)%s+collects%s+(%S+)$", "^(%S+)%s+fetches%s+(%S+)$", "^(%S+)%s+gets%s+(%S+)$" }
local function picked_up(read, env)
    for _, words in ipairs(FETCHES) do
        local who, whom = U.trim(tostring(read.title)):match(words)
        local by, child = who and C.person_named(env.people, who:lower()), whom and C.person_named(env.people, whom:lower())
        if by and child and by.id ~= child.id then return child, by end
    end
    return nil
end

-- What it stands for on the calendar or as a job of that day: "pick up Theo", with or without its hour.
function K.fetched(read, env)
    if read.also or read.repeats or read.more or read.ends_on or read.explicit or not read.date or read.date < env.today then return nil end
    local child, by = picked_up(read, env)
    if not child then return nil end
    local there = nil
    for _, verb in ipairs({ "pick", "collect", "fetch" }) do
        for _, one in ipairs((K.find({ verb }, { child }, env, read.date, D.add(read.date, 1)))) do
            local item = one.item
            local his = item.owner_id == child.id or (" " .. item.title:lower() .. " "):find("%s" .. FH.ui.first_name(child.name):lower() .. "%s") ~= nil
            if his and H.is_lift(item.title) and (not read.time or not item.time or read.time == item.time) then
                -- At noon and in the evening: which of them is for her to say.
                if there and (there.id ~= item.id or there.rule ~= item.rule) then return nil end
                there = item
            end
        end
    end
    return there, by
end

-- "Gym on 9 January with Mira", "Mira goes along to gym", "Mira takes Theo swimming": what a child goes to is on the
-- calendar, and Mira goes along. Returns the event and the person, or nil.
function K.along(read, env, text)
    if read.also or read.repeats or read.more or read.ends_on or read.explicit then return nil end
    local line = U.trim(text):gsub("[%.!]+$", "")
    local child, by, rest
    local function person(word) return word and C.person_named(env.people, word:lower()) or nil end
    local who, place = line:match("^(%S+)%s+goes%s+along%s+to%s+(.+)$")
    if not who then who, place = line:match("^(%S+)%s+is%s+going%s+along%s+to%s+(.+)$") end
    if who then by, rest = person(who), place end
    if not who then
        local second
        who, second, place = line:match("^(%S+)%s+takes%s+(%S+)%s+(.+)$")
        if not who then
            who, second, place = line:match("^(%S+)%s+goes%s+with%s+(%S+)%s+to%s+(.+)$")
        end
        by, child = person(who), person(second)
        if by and child then rest = place:gsub("^to%s+", "")
        else
            -- Which of them it is has to be said by a day.
            local before, name, behind = line:match("^(.-%S)%s+with%s+(%a+)(.*)$")
            by, child = read.date and person(name) or nil, nil
            rest = by and (behind == "" or behind:find("^%s")) and before .. behind or nil
        end
    end
    if not by or not rest or child and child.id == by.id then return nil end
    local title = C.parse("x " .. rest, { today = env.today, people = {}, kind = "event", single = true }).title:gsub("^x%s*", "")
    local _, n = K.telling(title, env.people)
    if n == 0 then return nil end
    local from = read.date or env.today
    local found = K.find(K.words_for(title, env.people), child and { child } or {}, env, from, D.add(from, read.date and 1 or 8))
    local item = #found == 1 and found[1].item or nil
    if not item or item.rule ~= "event_date" or not H.is_young(env, item.owner_id) or child and item.owner_id ~= child.id or read.time and read.time ~= item.time then return nil end
    local _, m = K.telling(item.title, env.people)
    return m == n and item or nil, by
end
