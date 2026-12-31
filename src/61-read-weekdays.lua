-- "On Fridays until 14:00 from 5 February", and the hub has day care every weekday: that is about Fridays, and the other days
-- stay as they are. And the other way round: "every weekday until 15:00", and the hub has five entries, one for each day.
-- No writes here.
--
--   P.weekdays_of(repeats, date, ends_on, weekday)   the weekdays of a rhythm, { [0 to 6] = true }, and how many; nil for one that
--                                                    goes by months
--   P.by_weekday(known, entries, env)                has each series of which a letter names some weekdays only in `known.series`
--                                                    once for each of its weekdays: weekly, with `one_of` = the weekday
--   P.look_at_weekdays(look, known, env, all)        true when that has settled the entry
--
-- What is to be done for one with `one_of` is done by Save after it has divided the entry (src/63-read-weekdays.lua), as the
-- hub does by hand when "every weekday" is on some days only.

local P, D = FH.read.parts, FH.dates
local contains, copy, meta = FH.util.contains, FH.util.copy, P.meta

local LONG = { weekly = 7, biweekly = 14 }

local function number_of(weekday)
    for i = 0, 6 do if D.weekday_name(D.add("2024-01-07", i)) == weekday then return i end end
    return nil
end

function P.weekdays_of(repeats, date, ends_on, weekday)
    local out, n = {}, 0
    if repeats == "daily" or repeats == "weekdays" then
        for i = repeats == "daily" and 0 or 1, repeats == "daily" and 6 or 5 do out[i], n = true, n + 1 end
        return out, n
    end
    if not LONG[repeats or ""] then return nil end
    local length = D.parse(date) and D.parse(ends_on) and ends_on > date and D.diff(date, ends_on) or 0
    if length > 6 then return nil end
    if length > 0 then
        for i = 0, length do out[(D.weekday(date) + i) % 7], n = true, n + 1 end
        return out, n
    end
    local day = number_of(weekday) or D.parse(date) and D.weekday(date)
    if not day then return nil end
    out[day] = true
    return out, 1
end

local function of_item(part)
    local m = meta(part.row or {})
    return P.weekdays_of(part.repeats, P.day_of(m.date) or part.date, P.day_of(m.ends_on))
end
P.days_of_item = of_item
local function of_entry(v)
    if v.kind ~= "event" or v.shift or not v.repeats then return nil end
    return P.weekdays_of(v.repeats, v.date, v.ends_on, v.weekday)
end
local function shared(a, b)
    local n, all = 0, true
    for i = 0, 6 do if a[i] and b[i] then n = n + 1 elseif a[i] then all = false end end
    return n, all
end

-- Whether an entry names one of the weekdays of a series, those that it has by then; nil where one of them does not go by
-- weekdays.
function P.on_its_days(item, e)
    local _, part = nil, nil
    if item.parts and D.parse(e.date) then _, part = P.next_of(item, e.date, true) end
    local has, want = of_item(part or item), of_entry(e)
    if not has or not want then return nil end
    return shared(has, want) > 0
end

local function first_of(e)
    local by = e.weekday and not e.ends_on and number_of(e.weekday) and (number_of(e.weekday) - D.weekday(e.date)) % 7 or 0
    return D.add(e.date, by)
end
-- "From 1 March until 14:00", without a word of which days, is about all that the hub has: `have`.
local function days_of(v, have)
    return of_entry(v) or v.kind == "event" and v.change == "for_good" and not (v.repeats or v.weekday or v.ends_on or v.shift or v.old_date) and have or nil
end
function P.days_there(v, known, env)
    local have, n = {}, 0
    for _, item in ipairs(D.parse(v.date) and v.change == "for_good" and not v.repeats and known.series or {}) do
        if item.carrier == "event" and not (item.until_day and item.until_day < v.date) and P.same_name(v, item, env.people) and P.whose_is(item, v, env) ~= "other" then
            for i in pairs(of_item(item) or {}) do have[i], n = true, n + (have[i] and 0 or 1) end
        end
    end
    return n > 1 and have or nil
end
-- "Every weekday 8 to 16, on Fridays until 14:00": whether the second of two entries says how some days of the first are.
-- (`also`: also when it does so for two weeks only. That is a change of its own, and then these days are as the others.)
function P.part_of_week(v, e, also, have)
    if e.n == v.n or e.out or e.cancelled or not (v.date and e.date) or P.low(e.title) ~= P.low(v.title) then return false end
    local days, some = days_of(v, have), of_entry(e)
    if not days or not some then return false end
    local day = first_of(e)
    if day < v.date or day > D.add(v.date, 6) then return false end
    if not also and e.repeats_until and e.repeats_until ~= v.repeats_until and not (v.repeats_until and v.repeats_until < e.repeats_until) then return false end
    local n, inside = shared(some, days)
    if n == 0 or not inside or select(2, shared(days, some)) then return false end
    -- (At another hour of the day it is something else of that name.)
    return not (v.time and e.time) or v.time == e.time or e.time < (v.time_to or v.time) and (e.time_to or e.time) > v.time
end

-- "Every weekday from 7:30, and not on Fridays": whether the second of two entries takes some days of the first away.
local function not_then(v, e, have)
    if e.n == v.n or e.out or not e.cancelled or not e.repeats or not e.weekday or e.repeats_until or not (v.date and e.date) or P.low(e.title) ~= P.low(v.title) then return false end
    local days, some = days_of(v, have), of_entry(e)
    if not days or not some then return false end
    local day = first_of(e)
    return day >= v.date and day <= D.add(v.date, 6) and shared(some, days) > 0 and not select(2, shared(days, some))
end

-- "“Day care”, Lena and Theo", of the same for two children.
function P.name_of_all(items, env)
    local whose = {}
    for _, item in ipairs(items) do if not contains(whose, item.owner_id) then whose[#whose + 1] = item.owner_id end end
    if #whose < 2 then return P.name_among(items[1], items, env) end
    for i, id in ipairs(whose) do whose[i] = (FH.hub.person_in(env, id) or {}).short or "?" end
    return P.quoted(items[1].name) .. ", " .. FH.shopping.names(whose)
end

-- One weekday of a series, as if it were an entry of its own.
local function on_weekday(part, day, key)
    local m = copy(meta(part.row or {}))
    local begins, length = P.day_of(m.date) or part.date, LONG[part.repeats]
    local by = (day - D.weekday(begins)) % 7
    local one = copy(part)
    one.date, one.repeats, one.one_of, one.whole = D.add(begins, by), length and part.repeats or "weekly", day, part
    if length and by > 0 then
        -- (A week of several days is off as a whole: its Friday, too.)
        for _, name in ipairs({ "skips", "called_off" }) do
            if type(m[name]) == "string" then m[name] = m[name]:gsub("%d%d%d%d%-%d%d%-%d%d", function(iso) return D.add(iso, by) end) end
        end
        if one.until_day then one.until_day = D.add(begins, math.floor(D.diff(begins, one.until_day) / length) * length + by) end
    end
    if one.until_day and one.until_day < one.date then return nil end
    m.date, m.repeats, m.ends_on, m.repeats_until, m.series = one.date, one.repeats, nil, one.until_day, key .. "/" .. day
    one.row = copy(part.row or {})
    one.row.meta = m
    return one
end

local function key_of(item)
    local series = meta(item.row or {}).series
    return (series or "") ~= "" and series or "event " .. FH.ui.int(item.id)
end

function P.by_weekday(known, entries, env)
    local divided, any = {}, false
    for _, e in ipairs(entries) do
        local want = not (e.out and e.on ~= true) and not (e.cancelled and e.repeats_until) and of_entry(e)
        for _, item in ipairs(want and known.series or {}) do
            local has, n = of_item(item)
            if has and n > 1 and not divided[key_of(item)] and P.same_name(e, item, env.people) and P.whose_is(item, e, env) ~= "other" then
                local some, all = shared(has, want)
                if some > 0 and not all then divided[key_of(item)], any = true, true end
            end
        end
    end
    if not any then return end
    -- (When an earlier letter has divided it, the Mondays from 8 February on are an entry of their own, and what goes on there is
    -- the one that was every weekday until the 1st.)
    local function goes_on(item, day)
        for _, one in ipairs(known.series) do
            local has, n = of_item(one)
            if one ~= item and has and n > 1 and has[day] and divided[key_of(one)] and one.owner_id == item.owner_id and P.low(one.name) == P.low(item.name) and one.until_day
                and one.until_day < item.date and D.diff(one.until_day, item.date) <= 7 then return key_of(one) end
        end
        return nil
    end
    local out = {}
    for _, item in ipairs(known.series) do
        local has, n = of_item(item)
        local after = n == 1 and not divided[key_of(item)] and goes_on(item, D.weekday(item.date)) or nil
        if not divided[key_of(item)] and not after then out[#out + 1] = item
        elseif not has or n == 1 then
            local one, day = copy(item), D.weekday(item.date)
            one.row = copy(item.row)
            one.row.meta = copy(meta(item.row))
            one.row.meta.series = (after or key_of(item)) .. "/" .. day
            out[#out + 1] = one
        else for i = 1, 7 do if has[i % 7] then out[#out + 1] = on_weekday(item, i % 7, key_of(item)) end end end
    end
    known.series = out
end

-- "every weekday", "every Mon, Tue and Wed"
local function in_words(days)
    local names, n = {}, 0
    for i = 1, 7 do if days[i % 7] then names[#names + 1], n = D.short(D.add("2024-01-07", i)):match("^%a+"), n + 1 end end
    if n == 7 then return "every day" end
    if n == 5 and not days[0] and not days[6] then return "every weekday" end
    return "every " .. table.concat(names, ", ", 1, math.max(n - 1, 1)) .. (n > 1 and " and " .. names[n] or "")
end
-- "on weekdays", "on Mon, Tue and Wed"
local function on_words(days) return (in_words(days):gsub("^every weekday$", "on weekdays"):gsub("^every day$", "on all days"):gsub("^every ", "on ")) end
P.weekdays_text, P.on_weekdays_text = in_words, on_words

-- The choice that changes something, and not "Only this time" or "As well".
local function changing(choices)
    for _, c in ipairs(choices) do if c.does and c.does.what ~= "new" and c.does.what ~= "nothing" and c.value ~= "once" then return c end end
    return choices[1]
end

-- A chore is one entry on all of its days, and is not divided: what the letter says of its Fridays would be for all of
-- them, and that is not what she gets without a word.
local function look_at_chore(look, known, env, all)
    local v = look.v
    local want = v.weekday and v.repeats and (v.change or v.cancelled) and P.weekdays_of(v.repeats, v.date, nil, v.weekday)
    if look.only or not want then return false end
    local found = P.series_of(v, known, env)
    local has, n = P.weekdays_of(found[1] and found[1].repeats, found[1] and found[1].date)
    if not has or n == 1 or not found[1].same_name or select(2, shared(has, want)) then return false end
    look.only = found
    look.pick = function(choices)
        for _, c in ipairs(choices) do c.chosen = nil end
        return nil
    end
    local done = P.look_for_series(look, known, env, all)
    look.only, look.pick = nil, nil
    if done then look.say("days", P.quoted(found[1].name) .. " is one to-do, " .. in_words(has) .. ". A change is for all of its days.", true) end
    return done
end

function P.look_at_weekdays(look, known, env, all)
    local v, today = look.v, env.today
    if v.kind == "todo" then return look_at_chore(look, known, env, all) end
    if look.only or v.kind ~= "event" or v.shift or v.old_date then return false end
    local found = P.series_of(v, known, env)
    for i = #found, 1, -1 do if not found[i].same_name or found[i].grown then table.remove(found, i) end end
    if #found == 0 then return false end
    -- "It ends on 31 March", said as a rhythm with that one day: nothing changes on that day, and it is about all of them. (That
    -- 31 March is a Wednesday says nothing. "The Friday group" may be one of them.)
    local on_days, several_days = {}, 0
    for _, item in ipairs(found) do
        for _, part in ipairs(item.parts) do for i in pairs(of_item(part) or {}) do if not on_days[i] then on_days[i], several_days = true, several_days + 1 end end end
    end
    if several_days > 1 and v.change == "for_good" and not v.cancelled and v.repeats_until and (not v.date or v.date == v.repeats_until) then
        if v.repeats ~= "weekly" and v.repeats ~= "biweekly" and (v.repeats or v.weekday == D.weekday_name(v.repeats_until)) then v.weekday = nil end
        v.repeats = nil
        return false
    end
    local ends = v.cancelled and (v.change == "for_good" or v.repeats and v.weekday and v.change ~= "once" and not v.repeats_until)
    if v.cancelled and not ends or not v.cancelled and v.change == "once" and not v.repeats then return false end
    -- The days that it is about: those it names, and else all of them.
    local since = v.since or v.date or today
    local want, wanted = of_entry(v)
    local parts, divided, have, over, comes = {}, false, {}, {}, {}
    for _, item in ipairs(found) do
        local at, part = P.next_of(item, since, true)
        -- (One that does not come any more by then, or not until the last day of this, is not what it is about.)
        local round = P.next_of(item, since)
        local none = not round or not v.cancelled and v.repeats_until ~= nil and v.repeats_until >= since and round > v.repeats_until
        table.insert(none and over or comes, item)
        parts[item] = part or item.parts[#item.parts]
        if parts[item].one_of then divided = true end
        -- (One that has ended in that very week is no new day of it.)
        local days = (at or P.next_of(item, D.add(since, -7), true)) and of_item(parts[item]) or {}
        for i = 0, 6 do if days[i] then have[i] = true end end
    end
    -- (All of them only begin after it: then it is something that the hub does not have.)
    local not_yet = v.repeats_until ~= nil and not v.cancelled and #comes == 0
    for _, item in ipairs(found) do if not (item.parts and v.repeats_until and item.parts[1].date > v.repeats_until and P.begins_later(item, since)) then not_yet = false end end
    if not_yet then return false end
    if ends or #comes > 0 then found = comes end
    local alike = #found > 2 and not v.weekday
    for _, item in ipairs(found) do if parts[item].time ~= parts[found[1]].time then alike = false end end
    if not want then
        if v.repeats or not divided and not alike then return false end
        want, wanted = copy(have), 7
    end
    local others_too, off, named = false, {}, {}
    for _, e in ipairs(not v.cancelled and (all or look.all) or {}) do
        -- (What the letter says of Fridays by themselves is said there.)
        if P.part_of_week(v, e, nil, have) then
            for i in pairs(of_entry(e)) do want[i], others_too = nil, true end
        elseif not_then(v, e, have) and e.change ~= "once" then
            for i in pairs(of_entry(e)) do want[i], off[i], others_too = nil, true, true end
        end
        -- (What another entry says of Fridays is not for this one to say.)
        if e.n ~= v.n and not e.out and e.change ~= "once" and P.low(e.title) == P.low(v.title) and tostring((e.about or {})[1]) == tostring((v.about or {})[1]) then
            for i in pairs(of_entry(e) or {}) do named[i] = true end
        end
    end
    if others_too and not next(want) then
        look.say("each", "This letter has an entry of its own for each of these days.")
        look.nothing()
        return true
    end
    local targets, others, several = {}, {}, false
    for _, item in ipairs(found) do
        local days, n = of_item(parts[item])
        if not days then return false end
        local some, whole = shared(days, want)
        if some > 0 and not whole then return false end
        if some > 0 then
            targets[#targets + 1] = item
            if n > 1 and (parts[item].repeats ~= v.repeats or not ends and not select(2, shared(want, days))) then several = true end
        else others[#others + 1] = item end
    end
    if #targets == 0 then
        -- "Not on Fridays from 5 February on", read a second time: it was on Fridays until then.
        for _, item in ipairs(ends and v.weekday and known.series or {}) do
            local gone = item.until_day and (item.until_day < since or contains(over, item))
            if gone and P.same_name(v, item, env.people) and P.whose_is(item, v, env) ~= "other" and shared(of_item(item) or {}, want) > 0 then
                look.say("series", "In the hub already: " .. P.quoted(item.name) .. " is not " .. on_words(want) .. " from " .. D.short(since, today) .. " on.")
                look.nothing()
                return true
            end
        end
        for _, e in ipairs(ends and (all or look.all) or {}) do
            if not e.cancelled and e.kind == v.kind and not_then(e, v) then
                look.say("series", P.quoted(found[1].name) .. " is not " .. on_words(want) .. " in the hub.")
                look.nothing()
                return true
            end
        end
        return false
    end
    -- (Every weekday, and now every day: that is another rhythm of the one that is there. What does not come on some of its
    -- days only, and is not in several entries, is looked at as it always was.)
    local days_named = v.weekday ~= nil or wanted ~= 1
    if not look.either and not divided and not several and not others_too and (wanted == 1 or #found == 1) and not ((ends or #others > 2) and days_named and #found > 1) then return false end
    if #found == 1 and not divided and v.repeats == "daily" and parts[found[1]].repeats == "weekdays" then return false end
    local others_stay = {}
    for _, item in ipairs(others) do
        local begins_here = item.id < 0 and targets[1].id > 0
        if item.owner_id == targets[1].owner_id and not begins_here then for i in pairs(of_item(parts[item])) do others_stay[i] = not off[i] and not named[i] or nil end end
    end
    -- "From February on from Monday to Thursday", and the hub has every weekday: is it over on Fridays? The question, or nil
    -- where the letter means no such thing. Its first answer does what "not on Fridays any more" would.
    local function only_these()
        if v.change ~= "for_good" or v.cancelled or v.repeats_until or (wanted or 0) < 2 or not v.date then return nil end
        local first, last, n = nil, nil, 0
        for i = 0, 6 do
            local day = D.add(v.date, i)
            if others_stay[D.weekday(day)] then first, last, n = first or day, day, n + 1 end
        end
        if not first or D.diff(first, last) ~= n - 1 then return nil end
        -- (Where it is another hour or place on the others, the letter may have been about that, and is read a second time.)
        for _, item in ipairs(others) do
            local a, b = parts[item], parts[targets[1]]
            if item.owner_id == targets[1].owner_id and (a.time ~= b.time or a.time_to ~= b.time_to or (a.location or "") ~= (b.location or "")) then return nil end
        end
        local gone = copy(v)
        for _, key in ipairs({ "time", "time_to", "location", "details", "bring", "since" }) do gone[key] = nil end
        gone.cancelled, gone.repeats, gone.date, gone.answers = true, "weekly", first, {}
        gone.weekday, gone.ends_on = n == 1 and D.weekday_name(first) or nil, n > 1 and last or nil
        local sub = P.looking(gone)
        sub.all, sub.known, sub.unsure = {}, known, look.unsure
        if not P.look_at_weekdays(sub, known, env, {}) or sub.out.open or sub.out.does.what ~= "ends" then return nil end
        return { text = "In the letter it is not " .. on_words(others_stay) .. ".",
            { value = "over", label = "Not any more, from " .. D.short(first, today) .. " on", does = sub.out.does },
            { value = "stays", label = "It stays as it is", does = { what = "nothing" } } }
    end
    local function they_stay()
        local does = look.out.does
        for _, one in ipairs({ does, unpack(does.also or {}) }) do one.named = on_words(want) end
        if next(others_stay) and does.what ~= "nothing" and does.what ~= "new" and not does.each and not does.only then
            local text = on_words(others_stay):gsub("^o", "O") .. " it stays as it is."
            look.say("stays", text, true)
            does.others = does.what ~= "off" and text or nil
        end
        return true
    end
    if ends then
        if not days_named then return false end
        if look.either then
            -- "No day care on Wednesdays", and a day: that one, or none of them from then on?
            for _, one in ipairs(known.on[v.date] or {}) do
                for _, item in ipairs(targets) do
                    if one.id == item.id then look.either = { value = "day", label = "Only " .. D.short(v.date, today), does = { what = "off", item = P.ref(one), date = one.date, only = one.first or one.date, days = { v.date } } } end
                end
            end
            if look.either == true then return false end
        end
        v.change = "for_good"
        P.it_ends(look, env, targets, D.add(v.date or today, -1), nil, nil, in_words(want))
        return they_stay()
    end
    if not v.date then return false end

    -- Each of them by itself, as if it were the only one.
    local function look_at_one(item, pick)
        local one, part = copy(v), parts[item]
        local at, its = P.next_of(item, v.date, true)
        -- (One that begins weeks later is not there yet on that weekday.)
        if at and not v.change and P.begins_later(item, v.date) then
            local days = of_item(part) or {}
            at = v.date
            while not days[D.weekday(at)] and D.diff(v.date, at) < 7 do at = D.add(at, 1) end
        end
        one.since, one.date, one.of_week = since, at or v.date, divided or (wanted or 0) > 1 or #found > 1
        one.repeats = v.repeats and (v.repeats == "biweekly" and v.repeats or (its or part).repeats) or nil
        one.ends_on, one.weekday = nil, select(2, of_item(part)) == 1 and D.weekday_name(one.date) or nil
        local sub = P.looking(one)
        sub.all, sub.known, sub.unsure, sub.only, sub.pick, sub.days = look.all or all, known, look.unsure, { item }, pick, of_item(part)
        sub.among = found
        if not P.look_for_series(sub, known, env, all) then sub.out.does = { what = "new" } end
        return sub
    end
    local function together(subs)
        local first = nil
        for _, sub in ipairs(subs) do
            if sub.out.does.what ~= "nothing" and sub.out.does.what ~= "new" then
                local one = copy(sub.out.does)
                if first then
                    first.also[#first.also + 1] = one
                    for _, more in ipairs(one.also or {}) do first.also[#first.also + 1] = more end
                    one.also = nil
                else
                    first, one.also = one, { unpack(one.also or {}) }
                end
            end
        end
        if first and #first.also == 0 then first.also = nil end
        return first
    end
    -- (Every other Friday, of what is there on each of them: she says so.)
    local sure = days_named and not (divided and v.repeats == "biweekly")
    -- The weekdays that the hub does not have at all.
    local missing, more = {}, nil
    for i = 0, 6 do if want[i] and not have[i] and wanted > 1 and wanted < 7 then missing[i] = true end end
    if next(missing) then
        -- (They end with the others.)
        more = { series = {}, last = v.repeats_until or targets[1].parts[#targets[1].parts].until_day }
        for i = 1, 7 do
            local day = D.add(D.week_start(v.date), i - 1)
            if day < v.date then day = D.add(day, 7) end
            if missing[i % 7] and not (more.last and day > more.last) then table.insert(more.series, { from = day, repeats = "weekly" }) end
        end
        if #more.series == 0 then more = nil end
    end
    if #targets == 1 and not more then
        local pick = nil
        if not sure then
            -- "Until 14:00 every week from 5 February", which is a Friday: only then, or each day?
            local each = {}
            for i, item in ipairs(found) do each[i] = look_at_one(item, changing) end
            table.sort(each, function(a, b) return (a.out.does.from or "") < (b.out.does.from or "") end)
            local all_of = together(each)
            if all_of then all_of.each = true end
            pick = function(choices)
                local mine = changing(choices)
                mine.label = "Only " .. on_words(want) .. ", from then on"
                for _, c in ipairs(choices) do c.chosen = nil end
                if all_of and #found > 1 then table.insert(choices, 2, { value = "each", label = in_words(have):gsub("^e", "E") .. ", from then on", does = all_of }) end
                return nil
            end
        end
        local sub = look_at_one(targets[1], pick)
        for _, note in ipairs(sub.out.notices) do look.out.notices[#look.out.notices + 1] = note end
        look.out.does, look.out.ticked, look.out.open, look.left, look.those = sub.out.does, sub.out.ticked, sub.out.open, sub.left, sub.those
        if sub.out.does.what == "new" then v.ends_on = sub.v.ends_on or v.ends_on else v.repeats_until = sub.v.repeats_until end
        return they_stay()
    end
    local subs, news = {}, {}
    for i, item in ipairs(targets) do
        subs[i] = look_at_one(item, changing)
        if subs[i].out.does.what ~= "nothing" then news[#news + 1] = subs[i] end
    end
    local name = P.name_of_all(targets, env)
    local there = (targets[1].id < 0 and "In this letter" or "In the hub already") .. ", "
    if #news == 0 and not more then
        look.say("there", there .. in_words(want) .. ": " .. name .. ".")
        look.nothing()
        look.those = targets
        local asks = only_these()
        if asks then
            look.out.ticked = true
            look.ask("others", asks.text, { asks[1], asks[2] })
            if look.out.does.what == "nothing" then look.out.ticked = false end
            return true
        end
        if v.change == "for_good" and not (v.time or v.time_to or v.location) and next(others_stay) then
            look.say("stays", on_words(others_stay):gsub("^o", "O") .. " it stays as it is.", true)
        end
        look.those = targets
        return true
    end
    -- What is new, once for the days for which it is the same.
    local groups, by, asks, after = {}, {}, false, nil
    for _, sub in ipairs(news) do
        local does, note = sub.out.does, nil
        for _, one in ipairs(sub.out.notices) do if one.choices and one.key ~= "after" and not note then note = one elseif one.key == "after" then after = after or one end end
        local taken = note and changing(note.choices) or {}
        if not taken.chosen then sure = false end
        if note and note.choices[1].value == "new" then asks = true end
        local item = does.item or targets[1]
        local key = tostring(sub.new_is) .. "|" .. (item.time or "") .. "|" .. tostring(does.from ~= nil)
        if not by[key] then
            by[key] = { days = {}, time = item.time, from = does.from, new = sub.new_is }
            groups[#groups + 1] = by[key]
        end
        for i in pairs(sub.days) do by[key].days[i] = true end
        if does.from and does.from < (by[key].from or does.from) then by[key].from = does.from end
    end
    local words = {}
    for i, one in ipairs(groups) do
        words[i] = in_words(one.days) .. (one.time and " " .. one.time or "") .. ": " .. (one.from and "from " .. D.short(one.from, today) .. " on " or "") .. tostring(one.new or "as in the letter")
    end
    local text = name .. ", " .. table.concat(words, "; ") .. "."
    if #news == 0 then text = there .. in_words(want == have and want or have) .. ": " .. name .. "." end
    if more then text = text .. " New: " .. in_words(missing) .. "." end
    local does = together(news) or { what = "add", item = P.ref(targets[1]), fields = {} }
    does.more = more
    local first = { value = "days", label = asks and "Instead" or does.from and "From then on" or #news == 0 and "Add what is missing" or "Change them", chosen = sure or nil, does = does }
    local new = { value = "new", label = does.from and "As well" or "A new one" }
    look.new_is = text
    local taken = look.ask("series", asks and name .. " is " .. in_words(have) .. ". Is this" or text, asks and { { value = "new", label = "As well" }, first } or { first, new })
    if taken == first and after then
        if after.choices then look.ask("after", after.text, { { value = "back", label = "As before", chosen = true }, { value = "ends", label = "It ends then" } }) else look.say("after", after.text) end
    end
    return they_stay()
end
