-- Save for a letter that changes something on some of its weekdays only: "on Fridays until 14:00 from 5 February", of what
-- comes every weekday. One entry cannot say that, so from that day on it becomes one for each weekday, as it does by hand
-- (A.OPS.only_days), and the ordinary change is made to that of Fridays.
--
--   S.divide(id, from, but, env)     divides what comes on several weekdays, from the first round on or after a day; the undo of
--                                    it, nil when nothing is left to divide. `but`: the weekday that is not to keep the entry
--                                    itself, since it is about to end
--
-- env.divided: { [the id of each piece] = { { id, from }, … } }, all pieces of that series. `from`: the id of the entry that it was
-- part of before this save.

local S, A, D = FH.read.saving, FH.actions, FH.dates
local P, U = FH.read.parts, FH.ui
local copy = FH.util.copy
local LONG = { weekly = 7, biweekly = 14 }

local function key_of(row) return (row.meta.series or "") ~= "" and row.meta.series or "group " .. U.int(row.id) end

-- The days of `list`, "2027-02-05, 2027-02-12", that `keep` says, `by` days later; nil for none.
local function moved_days(list, by, keep)
    local out = {}
    for iso in tostring(list or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do if keep(iso) then out[#out + 1] = D.add(iso, by) end end
    return #out > 0 and table.concat(out, ", ") or nil
end

-- An entry, nil when this save has taken it away: it was divided, and what is left of one of its weekdays ended before it began.
local function still(id, env)
    local fine, row = pcall(A.entry, "group", id, "event", env.tax)
    return fine and row or nil
end

-- The pieces that are there, the first one first, { row, from }: of one weekday and of one entry, where these are given.
local function pieces(known, env, day, from)
    local out = {}
    for _, one in ipairs(known) do
        local row = (not from or U.int(one.from) == U.int(from)) and still(one.id, env) or nil
        local days, n = P.weekdays_of(row and row.meta.repeats, row and row.meta.date, row and row.meta.ends_on)
        if row and (not day or days and n == 1 and days[day]) then out[#out + 1] = { row = row, from = one.from } end
    end
    table.sort(out, function(a, b) return a.row.meta.date < b.row.meta.date end)
    return out
end

function S.divide(id, from, but, env)
    env.divided = env.divided or {}
    local known, ops = env.divided[U.int(id)], {}
    local function piece(one, of)
        known[#known + 1] = { id = one, from = of }
        env.divided[U.int(one)] = known
    end
    if not known then
        known = {}
        local head = A.entry("group", id, "event", env.tax)
        for _, row in ipairs({ head, unpack(A.later_parts("event", "group", head, "1900-01-01", env)) }) do piece(row.id, row.id) end
    end
    local rows = pieces(known, env)
    local function back(op) A.join_undo(ops, op) end
    for i = #rows, 1, -1 do
        local row, whose = rows[i].row, rows[i].from
        local days, n = P.weekdays_of(row.meta.repeats, row.meta.date, row.meta.ends_on)
        local length = D.parse(row.meta.ends_on) and D.diff(row.meta.date, row.meta.ends_on) or 0
        local since = D.add(from, -length)
        local round = days and n > 1 and D.next_round(row.meta.date, row.meta.repeats, since > row.meta.date and since or row.meta.date, row.meta.skips, row.meta.repeats_until)
        if round then
            local split = A.split_series("group", row, { only = round, split = true }, env)
            if split and split.undo then back(split.undo) end
            if split and split.copy then
                back(split.copy)
                piece(split.copy.id, whose)
            end
            local meta, step, list = row.meta, LONG[row.meta.repeats], {}
            for k = 0, 6 do if days[D.weekday(D.add(meta.date, k))] then list[#list + 1] = D.add(meta.date, k) end end
            local deal = type(meta.with) == "string" and A.turn_days({ kind = "event", repeats = "weekly", with = meta.with, person_id = row.ownerId }, list, env) or {}
            local alone = A.stand_ins("event", "group", row, env)
            -- Which of them the entry itself is: the one that a later part of it is as well, and else the first.
            -- (And one that has a round left: the end may be a few days later.)
            local function comes(iso) return step or not D.parse(meta.repeats_until) or iso <= meta.repeats_until end
            local keeps, on_day = nil, {}
            for _, iso in ipairs(list) do on_day[D.weekday(iso)] = iso end
            for _, other in ipairs((meta.series or "") ~= "" and pieces(known, env) or {}) do
                local its, alike = P.weekdays_of(other.row.meta.repeats, other.row.meta.date, other.row.meta.ends_on)
                local on = other.row.id ~= row.id and its and alike == 1 and other.row.meta.series == meta.series and D.weekday(other.row.meta.date) or nil
                if on and on_day[on] and comes(on_day[on]) and not keeps then keeps = on end
            end
            for _, iso in ipairs(list) do if not keeps and D.weekday(iso) ~= but and comes(iso) then keeps = D.weekday(iso) end end
            keeps = keeps or D.weekday(list[1])
            -- (That one has ended meanwhile, and the first one has a later part of its own.)
            local goes_on = keeps and pieces(known, env, keeps)[1]
            goes_on = goes_on and goes_on.row.id ~= row.id and (goes_on.row.meta.series or "") ~= (meta.series or "") and goes_on.row or nil
            local own, others = nil, {}
            for _, iso in ipairs(list) do
                local day, off = D.weekday(iso), D.diff(meta.date, iso)
                local one = copy(meta)
                one.date, one.ends_on, one.repeats, one.series = iso, nil, step and meta.repeats or "weekly", nil
                for _, name in ipairs({ "skips", "called_off" }) do one[name] = moved_days(meta[name], step and off or 0, function(at) return step ~= nil or D.weekday(at) == day end) end
                if step and D.parse(meta.repeats_until) then one.repeats_until = D.add(meta.date, math.floor(D.diff(meta.date, meta.repeats_until) / step) * step + off) end
                if deal[iso] then one.with = deal[iso].with end
                if day == keeps then own = one
                elseif not D.parse(one.repeats_until) or one.repeats_until >= iso then others[#others + 1] = { day = day, meta = one } end
            end
            for _, one in ipairs(others) do
                -- (With the later part of the same weekday it is one series.)
                local after = pieces(known, env, one.day)[1]
                local later = after and after.row
                if later then
                    if (later.meta.series or "") == "" then back(A.set_meta("group", later, { series = key_of(later) })) end
                    one.meta.series = later.meta.series
                end
                local made = A.copy_of("group", row, one.meta, row.ownerId, env)
                back({ op = "remove", carrier = "event", id = made.id })
                piece(made.id, whose)
                for _, single in ipairs(alone) do
                    local at = tostring(single.meta.round or single.meta.date)
                    if not step and at >= meta.date and D.weekday(at) == one.day then back(A.set_meta("group", single, { round_of = made.id })) end
                end
            end
            local changes = { ends_on = meta.ends_on ~= nil and A.NONE or nil }
            if goes_on then
                if (goes_on.meta.series or "") == "" then back(A.set_meta("group", goes_on, { series = key_of(goes_on) })) end
                own.series = goes_on.meta.series
                changes.series = own.series
            end
            for _, name in ipairs({ "date", "repeats", "skips", "called_off", "with", "repeats_until" }) do
                if own[name] ~= meta[name] then changes[name] = own[name] == nil and A.NONE or own[name] end
            end
            back(A.set_meta("group", row, changes))
        end
    end
    return #ops > 0 and { op = "undo_all", ops = ops } or nil
end

-- What is to be done for one weekday, to the entry that is that weekday's by now: { does }, and the undo of what was divided.
local function for_its_day(does, env)
    local item, day = does.item, does.item.one_of
    local known = env.divided and env.divided[U.int(item.id)]
    local row = still(item.id, env)
    local onwards = does.what == "series" or does.what == "ends"
    -- The same with the pieces of that entry: all of them, or of what is from some day on the one that is there by then.
    local function with(on, at)
        local all, out = env.divided[U.int(item.id)] or {}, nil
        local list = pieces(all, env, on, item.id)
        -- (Nothing is left of it on that weekday, and a later part has it.)
        if at and #list == 0 then list = pieces(all, env, on) end
        for i = #list, 1, -1 do
            if at and #list > 1 and (list[i].row.meta.date > at and i > 1 or i < #list and list[i + 1].row.meta.date <= at) then table.remove(list, i) end
        end
        for _, one in ipairs(list) do
            local more = copy(does)
            more.item, more.also = copy(item), nil
            more.item.id, more.item.date, more.item.one_of, more.item.piece = one.row.id, one.row.meta.date, nil, true
            if out then out.also[#out.also + 1] = more else out, more.also = more, { unpack(does.also or {}) } end
        end
        if out and #out.also == 0 then out.also = nil end
        return out
    end
    local at = does.only or does.what == "off" and (does.date or does.days and does.days[1]) or nil
    if at then
        if not known or env.rounds and env.rounds["event " .. U.int(item.id) .. " " .. at] then
            does.item = copy(item)
            does.item.one_of = nil
            if not (day and does.only and does.what ~= "off" and row and row.meta.ends_on) then return does end
        end
        day = day or D.weekday(at)
    end
    if not day then
        -- (All of it, and another entry of the letter has divided it.)
        if does.repeats or not known then return does end
        if not onwards then return with() or does end
        local all = nil
        for i = 0, 6 do
            local one = with(i, does.what == "ends" and D.add(does.on, 1) or does.from)
            if one and all then all.also = { one, unpack(all.also or {}) } else all = all or one end
        end
        return all or does
    end
    local from = at or does.what == "series" and (does.first and does.first < does.from and does.first or does.from) or does.what == "ends" and D.add(does.on, 1) or env.today
    -- (From its very first one of them on: then there is nothing before that to keep.)
    local begins = row and row.meta.date
    if begins and begins < from and D.next_round(D.add(begins, (day - D.weekday(begins)) % 7), "weekly", begins) >= from then from = begins end
    local undo = S.divide(item.id, from < env.today and (begins or "") < env.today and env.today or from, does.what == "ends" and day or nil, env)
    does = with(day, (at or onwards) and from or nil) or not (onwards and item.one_of) and does or nil
    if not does then error({ user = "It does not take place in that time any more. Check the days.", field = "date" }, 0) end
    return does, undo
end

for what, fn in pairs(S.DO) do
    S.DO[what] = function(v, does, files, env)
        local item = does.item
        local ours = item and item.carrier == "event" and what ~= "fill" and not item.piece and (item.one_of or env.divided and (item.repeats or "") ~= "")
        if not ours then return fn(v, does, files, env) end
        local mine, undo = for_its_day(copy(does), env)
        local day = item.one_of
        local out = fn(v, mine, files, env)
        if undo then
            local message = out.message
            out.message = nil
            out = S.join({ undo = undo, message = message }, out)
        end
        if day and what == "ends" and not does.among then out.message = A.brief(item.name) .. ": not " .. (does.named or FH.read.parts.on_weekdays_text({ [day] = true })) .. " any more, from " .. D.short(D.add(does.on, 1), env.today) .. " on." end
        if does.others then out.message = FH.util.trim((out.message or "") .. " " .. does.others) end
        return out
    end
end
