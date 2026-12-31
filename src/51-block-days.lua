-- FH.actions, one day of several that come again and again: "Early shift, Monday to Friday, every 3 weeks", and on the
-- Wednesday of one of these weeks Jonas is free, or works at another hour. That week leaves the series and stands as entries of
-- its own, as one that is moved does (`round_of`): what is before the day, the day where it only changes, and what is after it.

local A, D, H, K = FH.actions, FH.dates, FH.hub, FH.asks

-- What belongs to the series and to no single week of it.
local OF_SERIES = { "repeats", "yearly", "called_off", "skips", "repeats_until", "repeat_from", "moved", "usually", "done_on", "rounds", "series", "skipped", "ends_on" }

-- The last day of the week that begins on `round`, or nil when the entry is no such block.
local function last_of(row, round)
    local meta = row.meta
    local length = D.parse(meta.date) and D.parse(meta.ends_on) and D.diff(meta.date, meta.ends_on) or 0
    return length > 0 and FH.rules.event_repeats(meta) and D.add(round, length) or nil
end

-- args: rule, id, only (the first day of that week), day; `to` = "skip", or what a form changes about the day.
A.op("block_day", function(args, env)
    local row = A.entry("group", args.id, "event", env.tax)
    local round, day = A.need_date(args.only), A.need_date(args.day)
    local last = last_of(row, round)
    if not last or day < round or day > last then A.fail("That day was changed already. Reload the page.") end
    -- The line before this one has taken that week out of the series, and one of its parts has the day.
    local part = env.cut and env.cut[row.id] and tostring(row.meta.skips):find(round, 1, true) and A.part_on(row, day, env)
    if part and args.to == "skip" then return A.skip_item(FH.rules.get("event_date"), "group", part, day, env) end
    if part then return A.OPS.move({ rule = "event_date", id = part.id, day = day, date = args.date, time = args.time, time_to = args.time_to, with = args.with, person_id = args.person_id, location = args.location }, env) end
    local with = FH.rules.goes_along(row.meta, round)
    local undo = {}
    local function piece(from, to)
        local meta = {}
        for k, v in pairs(row.meta) do meta[k] = v end
        for _, k in ipairs(OF_SERIES) do meta[k] = nil end
        meta.date, meta.with, meta.round_of = from, with, row.id
        if to ~= from then meta.ends_on = to end
        -- A shift begins every day anew, a journey only once. (`each_day`: and holiday care from 8 to 4.)
        if meta.kind ~= "shift" and not env.each_day and from ~= round then meta.time, meta.time_to = nil, nil end
        return meta
    end
    local function add(meta, owner)
        local copy = A.copy_of("group", row, meta, owner, env)
        undo[#undo + 1] = { op = "remove", carrier = "event", id = copy.id }
        return copy
    end
    local said, url = ": not on " .. D.short(day, env.today) .. ". The other days stay.", nil
    local one, owner = nil, row.ownerId
    if args.to ~= "skip" then
        one = piece(day, day)
        local was = { time = one.time, time_to = one.time_to, with = one.with }
        one.date = D.parse(args.date) and A.date(args.date) or day
        one.time, one.with, one.time_to = A.time_and_company(args, one)
        if args.person_id == "all" then one.with, owner = FH.rules.ALL_OF_US, nil
        elseif args.person_id ~= nil then
            local person = A.person(args.person_id, env)
            owner = person and person.id or nil
        end
        if args.location ~= nil then one.location = A.text(args.location) ~= "" and A.text(args.location) or nil end
        local same = (args.location or row.meta.location or "") == (row.meta.location or "")
        if one.date == day and owner == row.ownerId and one.time == was.time and one.time_to == was.time_to and one.with == was.with and same then
            A.fail("Nothing to change yet: choose another date, time or person.")
        end
        local who = owner ~= row.ownerId and (one.with == FH.rules.ALL_OF_US and "all of you" or owner and (H.person_in(env, owner) or {}).short or "nobody yet") or nil
        said = ": " .. (one.date ~= day and D.short(day, env.today) .. " → " or "") .. D.short(one.date, env.today) .. (one.time and " " .. one.time or "") .. (who and ", " .. who or "") .. ", only this day. The other days stay."
    end
    local left = A.skip_round("group", row, round)
    if day > round then add(piece(round, D.add(day, -1)), row.ownerId) end
    if one then url = FH.core.entity_url("group", FH.ui.int(add(one, owner).id)) end
    if day < last then add(piece(D.add(day, 1), last), row.ownerId) end
    local ids = {}
    for i, op in ipairs(undo) do ids[i] = op.id end
    A.cut_off(row.id, ids, env)
    undo[#undo + 1] = left
    return { message = A.brief(row.name) .. said, undo = { op = "undo_all", ops = undo }, url = url }
end)

-- The form shows the day she tapped. For all of that week, or from now on, it moves them by as much.
local move = A.OPS.move
A.OPS.move = function(args, env)
    -- "Like this from now on", with what the form of that one time says.
    if args.span == "always" then return A.OPS.from_now_on(args, env) end
    if args.only and args.day and (args.rule == "event_date") then
        if args.span == "day" then return A.OPS.block_day(args, env) end
        if D.parse(args.date) and D.parse(args.day) and D.parse(args.only) then args.date = D.add(args.only, D.diff(args.day, args.date)) end
        args.day = nil
    end
    -- Another day of that block was changed in this save already.
    if args.day and args.rule == "event_date" and env.cut and env.cut[FH.ui.positive_int(args.id) or 0] then
        local part = A.part_on(A.entry("group", args.id, "event", env.tax), A.need_date(args.day), env)
        if part then args.id, args.day = part.id, D.parse(part.meta.ends_on) and args.day or nil end
    end
    return move(args, env)
end

-- "Early shift: not on Mon 1 to Fri 5 Feb."
local skip_item = A.skip_item
function A.skip_item(rule, kind, row, round, env)
    local last = rule.id == "event_date" and last_of(row, round)
    local out = skip_item(rule, kind, row, round, env)
    if last then out.message = A.brief(row.name) .. ": not from " .. D.short(round, env.today) .. " to " .. D.short(last, env.today) .. "." end
    return out
end

-- "No early shift on Wednesday" is that one day, too.
local one_of_days = K.one_of_days
function K.one_of_days(item, read)
    if item.rule == "event_date" and item.part and (item.repeats or "") ~= "" and read.date == item.date then
        return { op = "block_day", rule = item.rule, id = item.id, only = item.first or item.date, day = item.date, to = "skip" }
    end
    return one_of_days(item, read)
end

-- ---------------------------------------------------------------------------
-- What Jonas has while he has his late shift this time: the list of src/51-away.lua is about an entry with days of its
-- own, so the week leaves the series when the list is opened.
-- ---------------------------------------------------------------------------

local Y, U = FH.away, FH.ui

-- That week as an entry by itself, not saved. nil unless these are shifts of somebody grown.
local function that_week(row, round, env)
    local last = D.parse(round) and last_of(row, round)
    if not last then return nil end
    local meta = {}
    for k, v in pairs(row.meta) do meta[k] = v end
    for _, k in ipairs(OF_SERIES) do meta[k] = nil end
    meta.date, meta.ends_on, meta.with = round, last, FH.rules.goes_along(row.meta, round)
    local week = { id = row.id, name = row.name, ownerId = row.ownerId, meta = meta }
    return Y.shifts(env, week) and week or nil
end

-- What the list would hold for it, without the shifts themselves. nil when nothing falls on these days.
local function on_those_days(week, env, data)
    local list = Y.list(env, week, {}, {}, data)
    for _, one in ipairs(list and list.rows or {}) do
        if not (one.kind == "group" and one.row.id == week.id) then return list end
    end
    return list and #list.apart > 0 and list or nil
end

-- The way there from the panel of one of its days, from the week, and from the message once they were added.
function Y.block_way(env, row, round, title)
    local week = env.can_write and that_week(row, round, env)
    return week and week.meta.ends_on >= env.today and U.action(Y.label(env, week.ownerId, week.meta), { op = "block_list", id = row.id, only = round }, { name = title }) or nil
end

local week_html = Y.week_html
function Y.week_html(view)
    local env, out, data = view.env, {}, nil
    for _, row in ipairs(env.can_write and view.data.events and view.data.events.items or {}) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local length = D.parse(meta.date) and D.parse(meta.ends_on) and D.diff(meta.date, meta.ends_on) or 0
        local round = length > 0 and FH.rules.event_repeats(meta) and D.next_round(meta.date, meta.repeats, D.add(view.monday, -length), meta.skips, meta.repeats_until) or nil
        local week = round and round < D.add(view.monday, 7) and that_week(row, round, env)
        if week and week.meta.ends_on >= env.today then
            data = data or Y.repeating(env)
            if on_those_days(week, env, data) then
                out[#out + 1] = '<div class="fh-away" data-name="' .. FH.util.esc(row.name or "") .. '"><p><strong>' .. U.link(FH.core.entity_url("group", U.int(row.id)), row.name or "") .. "</strong> "
                    .. FH.util.esc(D.short(round, env.today) .. " to " .. D.short(week.meta.ends_on, env.today)) .. "</p>" .. Y.block_way(env, row, round, row.name) .. "</div>"
            end
        end
    end
    local html = week_html(view) .. table.concat(out)
    -- Holidays, a trip and two shifts in one week: one line, so that Monday is not at the end of the screen.
    local names = {}
    for name in html:gmatch('<div class="fh%-away" data%-name="([^"]*)">') do if not FH.util.contains(names, name) then names[#names + 1] = name end end
    local n = select(2, html:gsub('<div class="fh%-away"', ""))
    if n < 3 then return html end
    return '<details class="fh-reveal fh-aways" id="week-aways"' .. (view.skip and " open" or "") .. '><summary class="fh-btn">' .. n .. " things this week: " .. table.concat(names, ", ") .. "</summary>" .. html .. "</details>"
end

local offer = Y.offer
function Y.offer(env, row, was, data)
    local round = not was and row.id and FH.rules.event_repeats(row.meta) and row.meta.date
    local week = round and that_week(row, round, env)
    if not week then return offer(env, row, was, data) end
    if week.meta.ends_on < env.today or not on_those_days(week, env, data) then return nil end
    return { label = Y.label(env, row.ownerId, week.meta), op = { op = "block_list", id = row.id, only = round } }
end

A.op("block_list", function(args, env)
    local row, round = A.entry("group", args.id, "event", env.tax), A.need_date(args.only)
    local week = that_week(row, round, env)
    if not week or D.next_round(row.meta.date, row.meta.repeats, round, row.meta.skips, row.meta.repeats_until) ~= round then A.fail("That week was changed already. Reload the page.") end
    if week.meta.ends_on < env.today then A.fail("That is over.") end
    week.meta.round_of = row.id
    local copy = A.copy_of("group", row, week.meta, row.ownerId, env)
    A.skip_round("group", row, round)
    return { goto_url = Y.url(copy.id, round > env.today and round or env.today) }
end)
