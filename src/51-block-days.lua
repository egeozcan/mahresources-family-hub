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
    local with = FH.rules.goes_along(row.meta, round)
    local undo = {}
    local function piece(from, to)
        local meta = {}
        for k, v in pairs(row.meta) do meta[k] = v end
        for _, k in ipairs(OF_SERIES) do meta[k] = nil end
        meta.date, meta.with, meta.round_of = from, with, row.id
        if to ~= from then meta.ends_on = to end
        -- A shift begins every day anew, a journey only once.
        if meta.kind ~= "shift" and from ~= round then meta.time, meta.time_to = nil, nil end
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
