-- A course that the hub has as single dates, "12, 19 and 26 January", as a letter lists them and as they are typed. The next
-- letter says "every Tuesday until 9 February", or "from 26 January at 17:00": that is about all of these dates, and not
-- about the first one, nor is it a series beside them. No writes here.
--
--   P.singles_of(v, known, env)            those of the name of an entry that are still to come, in their order, with `sure`; nil when
--                                          there are not at least two, or when it is something else
--   P.look_at_course(look, known, env)     true when that has settled the entry
--   P.look_at_the_one(look, known, env)    the same for what is called off without a day, where the hub has one of that name
--
-- What Save has to do is what it does for single ones, `also` for each of the others. `more` are the days of the letter that are
-- missing: { days = { ... } }, or { from, repeats } for what goes on after the last one.

local R, P, H, D = FH.read, FH.read.parts, FH.hub, FH.dates
local contains, copy = FH.util.contains, FH.util.copy
local function low(text) return P.low(text) end      -- (src/61-read-match.lua is loaded after this one.)

local MOST = 60      -- dates of one course that are looked at

function P.singles_of(v, known, env)
    local all, theirs = {}, false
    for _, item in ipairs(v.kind == "event" and not v.shift and known.singles or {}) do
        local whose = P.whose_is(item, v, env)
        if P.same_name(v, item, env.people) and whose ~= "other" and not R.shift_of(item.name, nil, env.people) then
            -- (With a camp of that name it is about that.)
            if item.last > item.date then return nil end
            local one = copy(item)
            one.whose = whose
            if item.date >= env.today and #all < MOST then all[#all + 1] = one end
            theirs = theirs or whose == "same"
        end
    end
    -- (Theo's is Theo's, whoever else has one of that name.)
    for i = #all, 1, -1 do if theirs and all[i].whose == "grown" then table.remove(all, i) end end
    all.sure = theirs
    for _, one in ipairs(theirs and {} or all) do all.sure = one.whose == "nobody" end
    return #all > 1 and all or nil
end

-- Whether `e` calls something off without a day, and `v` is what comes in its place.
function P.has_new_day(e, v)
    return e.n ~= v.n and e.kind == "event" and v.kind == "event" and e.cancelled and not e.out and not (e.date or e.old_date or e.repeats or e.change == "for_good")
        and not v.cancelled and not v.out and v.on ~= false and v.answers.old ~= "new" and v.change == "once" and v.date ~= nil and not v.old_date and low(e.title) == low(v.title)
end

-- "Emma's party is cancelled", with no day, and one of that name is coming: that one.
function P.look_at_the_one(look, known, env)
    local v, one = look.v, nil
    if v.kind ~= "event" or not v.cancelled or v.date or v.old_date or v.repeats or v.ends_on or v.shift or v.change == "for_good" or #P.series_of(v, known, env) > 0 then return false end
    for _, item in ipairs(known.singles or {}) do
        local whose = P.whose_is(item, v, env)
        if P.same_name(v, item, env.people) and whose ~= "other" and whose ~= "grown" then
            if one or item.date < env.today then return false end
            one = item
        end
    end
    if not one then
        -- (Nor anything like it: so there is no day to ask for. She has taken it off, or never had it.)
        for _, list in ipairs({ known.singles or {}, known.series or {} }) do
            for _, item in ipairs(list) do if P.whose_is(item, v, env) ~= "other" and (P.same_name(v, item, env.people) or R.shares(v.title, item.name, env.people)) then return false end end
        end
        look.say("nothing_there", "Called off; the hub does not have it.")
        look.nothing()
        return true
    end
    -- ("Cancelled, the new date is 28 January", and it is there on that day: this was done, and the new one is not off.)
    for _, e in ipairs(look.all or {}) do
        if e.n ~= v.n and e.kind == v.kind and not e.cancelled and not e.out and e.date == one.date and P.same_name(e, one, env.people) then
            look.say("old", "In the hub already: " .. P.name_among(one, { one }, env) .. " is on " .. D.short(one.date, env.today) .. ", the new day in this letter.")
            look.nothing()
            return true
        elseif P.has_new_day(v, e) then
            look.say("old", "The new day is in this letter, too.")
            look.nothing()
            return true
        end
    end
    local days = one.last > one.date and P.trip_days(one, env.today) or D.short(one.date, env.today)
    look.ask("old", "Called off: " .. P.name_among(one, { one }, env) .. ", " .. days .. ".", {
        { value = "off:" .. low(one.name), label = "Take it off", chosen = true, does = { what = "off", item = P.ref(one), date = one.date } },
        { value = "leave", label = "Leave it", does = { what = "nothing" } },
    })
    if look.out.does.what == "nothing" then look.out.ticked = false end
    return true
end

-- "on Tue 26 Jan, Tue 2 Feb and Tue 9 Feb"
local function on_days(items, today)
    local days = {}
    for _, item in ipairs(items) do if not contains(days, item.date) then days[#days + 1] = item.date end end
    if #days > 4 then return #days .. " times from " .. D.short(days[1], today) .. " to " .. D.short(days[#days], today) end
    return "on " .. P.days_short(days, today)
end

-- What the letter says, of the date `item` alone.
local function as_one_of(v, item)
    local e = copy(v)
    e.repeats, e.repeats_until, e.not_on, e.ends_on, e.weekday, e.old_date, e.goes_on, e.date = nil, nil, nil, nil, nil, nil, nil, item.date
    return e
end

-- One thing to do, and the others along with it.
local function together(list)
    local first = copy(list[1])
    first.also = #list > 1 and { unpack(list, 2) } or nil
    return first
end

-- "Off for good from 26 January", and "ends on 26 January".
local function look_at_end(look, all, on, env)
    local v, today, gone, list = look.v, env.today, {}, {}
    for _, item in ipairs(all) do
        if item.date > on then
            gone[#gone + 1] = item
            list[#list + 1] = { what = "off", item = P.ref(item), date = item.date }
        end
    end
    local name = P.quoted(all[1].name)
    if #gone == 0 then
        look.say("series", "In the hub already: " .. name .. " ends on " .. D.day_month(all[#all].date) .. ".")
        look.nothing()
        return true
    end
    if #gone == #all and #gone > MOST - 1 then return false end
    local choices = { { value = "ends:" .. low(all[1].name) .. "|" .. on, label = #gone == 1 and "Take it off" or "Take them off", chosen = all.sure or nil, does = together(list) }, { value = "leave", label = "Leave it", does = { what = "nothing" } } }
    if #gone > 1 and v.cancelled and gone[1].date == v.date then table.insert(choices, 2, { value = "day", label = "Only " .. D.short(v.date, today), does = list[1] }) end
    look.ask("series", (all.sure and name or "Is this your " .. name .. "? It") .. " ends on " .. D.day_month(on) .. ". Called off: " .. P.days_short(P.days_in(gone), today) .. ".", choices)
    if look.out.does.what == "nothing" then look.out.ticked = false end
    return true
end

function P.days_in(items)
    local out = {}
    for _, item in ipairs(items) do if not contains(out, item.date) then out[#out + 1] = item.date end end
    return out
end

-- "On Thursdays from 28 January", of what is on Tuesdays: { [item] = the day it goes to }, each to that of its week. nil when
-- that is not one for one.
local function to_other_days(v, all)
    local out, taken = {}, {}
    for _, item in ipairs(all) do
        local monday, to = D.week_start(item.date), nil
        for i = 0, 6 do if not to and P.is_on(v, D.add(monday, i)) then to = D.add(monday, i) end end
        if not to or taken[to .. ":" .. tostring(item.owner_id)] then return nil end
        out[item], taken[to .. ":" .. tostring(item.owner_id)] = to, true
    end
    return out
end

function P.look_at_course(look, known, env)
    local v, today = look.v, env.today
    if v.kind ~= "event" or v.shift or v.change == "once" and not v.repeats and not v.ends_on then return false end
    local for_good, ends = v.change == "for_good", nil
    if not (v.repeats or for_good or v.change and v.ends_on) then return false end
    local all = P.singles_of(v, known, env)
    if not all then return false end
    for _, item in ipairs(P.series_of(v, known, env)) do
        if item.same_name then
            -- (Where the hub has the first of them as single dates, and what comes after them as a series, that is what it is about.)
            local has, day = {}, v.repeats and not v.cancelled and v.date
            for _, one in ipairs(all) do if not P.compare(as_one_of(v, one), one, today, false).other then has[one.date] = true end end
            while day and day < item.date and (day < today or has[day] or not P.is_on(v, day)) do day = D.add(day, 1) end
            if day and day == item.date and item.date > v.date then v.date = day end
            return false
        end
    end
    if v.cancelled then
        if not for_good then return false end
        ends = D.add(v.date or today, -1)
    elseif for_good and not v.repeats and (not v.date or v.date == v.repeats_until) then ends = v.repeats_until end
    if ends then return look_at_end(look, all, ends, env) end
    if not v.date then return false end
    -- (What another entry of the letter says of a day is said there, and from the day on which it is changed once more, too.)
    local own, before = {}, nil
    for _, e in ipairs(look.all or {}) do
        if e.n ~= v.n and e.kind == v.kind and not e.out and e.date and (low(e.title) == low(v.title) or P.same_name(e, all[1], env.people)) then
            if e.repeats or e.change == "for_good" then
                if e.date > v.date and not e.cancelled and (v.time and e.time or v.location and e.location) and (not before or e.date < before) then before = e.date end
            else
                own[e.date], own[e.old_date or e.date] = true, true
                for i = 1, e.ends_on and math.min(D.diff(e.date, e.ends_on), 100) or 0 do own[D.add(e.date, i)] = true end
            end
        end
    end
    local to, rounds, others = v.repeats_until or v.ends_on, {}, {}
    if before and not (to and to < before) then to = D.add(before, -1) end
    for _, item in ipairs(all) do
        if item.date >= v.date and not (to and item.date > to) then
            if not v.repeats or P.is_on(v, item.date) or contains(v.not_on or {}, item.date) then rounds[#rounds + 1] = item else others[#others + 1] = item end
        end
    end
    -- "Thursdays from 28 January", and all of them are on Tuesdays.
    local moves, alone, unlike = nil, false, false
    if v.change and v.repeats and #rounds == 0 then
        local later, monday = {}, D.week_start(v.date)
        for _, item in ipairs(all) do if item.date >= monday and not (to and D.week_start(item.date) > to) and not own[item.date] then later[#later + 1] = item end end
        moves = #later > 0 and to_other_days(v, later) or nil
        if not moves then return false end
        rounds, others = later, {}
    elseif not v.repeats then
        -- "From 26 January at 17:00": those that are like the first of them.
        local first, most = rounds[1], nil
        -- (In what the letter changes: a new hall is one for the date at another hour, too.)
        local function alike(a, b) return (v.location and not v.time or a.time == b.time) and (v.time and not v.location or P.same_place(a.location, b.location)) end
        -- (Where the first of them has an hour of its own, and the others are alike: these, too.)
        if for_good and #rounds > 1 then alone = true else alone = false end
        for i = 2, #rounds do
            if alike(rounds[i], first) then alone = false end
            local n = 0
            for _, other in ipairs(rounds) do if alike(other, rounds[i]) then n = n + 1 end end
            if not most or n > most.n then most = { one = rounds[i], n = n } end
        end
        for i = #rounds, 2, -1 do
            local other_day = D.weekday(rounds[i].date) ~= D.weekday(first.date)
            if not alike(rounds[i], alone and most.one or first) or other_day and v.weekday then table.insert(others, 1, table.remove(rounds, i))
            elseif alone and other_day then unlike = true end
        end
        if #rounds < 2 then alone = false end
        -- (Days in a row are no course.)
        for i = 2, v.ends_on and #rounds or 0 do if rounds[i].date ~= rounds[i - 1].date and D.diff(rounds[i - 1].date, rounds[i].date) <= R.GAP + 1 then return false end end
    end
    for i = #rounds, 1, -1 do if own[rounds[i].date] then table.remove(rounds, i) end end
    if #rounds == 0 or #rounds == 1 and not (v.repeats and v.change) then return false end

    -- What is new for each.
    local list, changed, said, news, stay, off = {}, {}, nil, nil, {}, {}
    local looks, as_said = {}, false
    for i, item in ipairs(rounds) do
        looks[i] = P.compare(as_one_of(v, item), item, today, false)
        if not looks[i].other then as_said = true end
    end
    for i, item in ipairs(rounds) do
        local new, does = looks[i]
        if contains(v.not_on or {}, item.date) and not moves then
            off[#off + 1] = item
            does = { what = "off", item = P.ref(item), date = item.date }
        elseif moves and moves[item] ~= item.date then
            does = { what = "move", item = P.ref(item), from = item.date, to = moves[item], set = new.set, fields = new.fields }
        else
            -- (A date that has its own hour since then, of a letter that lists the course: that hour stays.)
            if new.other and as_said and not v.change then
                stay[#stay + 1] = item
                new = { fields = new.fields, news = new.news }
            end
            does = P.add_to({ kind = v.kind, date = item.date }, item, new)
        end
        if does.what ~= "nothing" then
            list[#list + 1] = does
            if does.what ~= "off" then
                changed[#changed + 1] = item
                if alone and i == 2 then said = nil end
                said, news = said or new.other, news or new.news
            end
        end
    end
    -- The days of the letter that the hub does not have.
    local missing, there = {}, {}
    for _, item in ipairs(all) do there[item.date] = true end
    local until_then = v.repeats and not moves and (v.repeats_until and to or rounds[#rounds].date) or nil
    local day = until_then and v.date or nil
    while day and day <= until_then and #missing < MOST do
        if day >= today and P.is_on(v, day) and not there[day] and not own[day] then missing[#missing + 1] = day end
        day = D.add(day, 1)
    end

    local name, whose, last = P.quoted(rounds[1].name), {}, rounds[#rounds]
    for _, item in ipairs(rounds) do
        local p = H.person_in(env, item.owner_id)
        if p and not contains(whose, p.short) and not low(item.name):find(low(p.short), 1, true) then whose[#whose + 1] = p.short end
    end
    name = name .. (#whose > 0 and ", " .. FH.shopping.names(whose) or "")
    local text = (all.sure and "In the hub already: " .. name or "Is this your " .. name) .. ", " .. on_days(rounds, today) .. (all.sure and "." or "?")
    local more = #missing > 0 and { days = missing } or nil
    -- (What is added is as the others are, and not as the one that has an hour of its own.)
    local like = last
    for _, item in ipairs(rounds) do if not contains(stay, item) then like = item end end
    if #changed > 0 or more or #off > 0 then
        local words, days = {}, {}
        for i, item in ipairs(moves and rounds or {}) do days[i] = { date = moves[item] } end
        if moves then words[1] = on_days(days, today):gsub("^on ", "To "):gsub("^%d", "To %0") end
        if said then words[#words + 1] = P.first_up(said) end
        if #words > 0 then text = text .. " " .. table.concat(words, ". ") .. (#changed < #rounds and #changed > 0 and ", " .. on_days(changed, today) or "") .. "." end
        if news or more then text = text .. " New: " .. (news or "") .. (news and more and ", and " or "") .. (more and P.days_short(missing, today) or "") .. "." end
        if #off > 0 then text = text .. " Not " .. on_days(off, today) .. "." end
        local does = #list > 0 and together(list) or { what = "add", item = P.ref(like), fields = {} }
        does.more = more
        local choices = { { value = "course:" .. low(rounds[1].name) .. "|" .. v.date, label = (said or moves) and "Change them" or #changed == 0 and #off == 0 and "Add what is missing" or "Add it to them",
            -- (Matches at 10:00 on some Tuesdays, and a training every Tuesday at 16:00, are perhaps two things.)
            chosen = all.sure and not unlike and (v.change or not said or not more) and true or nil, does = does } }
        if #changed > 1 and v.change and not more and changed[1] == rounds[1] then choices[2] = { value = "first", label = "Only " .. D.short(rounds[1].date, today), does = list[1] } end
        choices[#choices + 1] = { value = "new", label = all.sure and "A new one" or "No, a new one" }
        look.new_is = said or news
        local taken = look.ask("there", text, choices)
        if not taken or taken.value == "new" then return true end
    elseif all.sure then
        look.say("there", text)
        look.nothing()
        look.those = rounds
    else
        local taken = look.ask("there", text, { { value = "course:" .. low(rounds[1].name), label = "Yes, it is", does = { what = "nothing" } }, { value = "new", label = "No, a new one" } })
        if not taken or taken.value == "new" then return true end
        look.out.ticked = false
    end
    local as_they_are = v.change and { unpack(others) } or {}
    for _, item in ipairs(stay) do as_they_are[#as_they_are + 1] = item end
    if #as_they_are > 0 then
        local words = {}
        for i, item in ipairs(as_they_are) do words[i] = D.short(item.date, today) .. (item.time and " " .. item.time or "") .. ((item.location or "") ~= "" and v.location and ", " .. item.location or "") end
        look.say("stays", (#words > 4 and #words .. " others of that name" or FH.shopping.names(words)) .. (#words == 1 and " stays as it is." or " stay as they are."), true)
    end
    -- "Every Tuesday", and no last day: the hub has it until 9 February, and it may go on or not.
    if v.repeats and not v.change and not v.repeats_until and not before then
        local on, next_one = { what = "add", item = P.ref(last), fields = {} }, D.next_round(v.date, v.repeats, D.add(last.date, 1))
        if look.out.does.what ~= "nothing" then on = copy(look.out.does) end
        on.more = { days = missing, from = next_one, repeats = v.repeats }
        local taken = look.ask("after", "The hub has it until " .. D.short(last.date, today) .. ", and the letter does not say until when.", {
            { value = "ends", label = "It ends then", chosen = #rounds > 2 and #missing == 0 or nil }, { value = "on", label = H.repeats_label(v.repeats, next_one):gsub("^%l", string.upper) .. " after that", does = on } })
        if taken and taken.value == "on" then look.out.ticked = v.on ~= false end
    end
    return true
end

-- "Every Tuesday until 9 February", without a first day: the next one of these dates that is on that weekday is the day.
function P.next_of_course(v, known, env)
    local all = v.kind == "event" and P.singles_of(v, known, env) or {}
    local same = true
    for _, item in ipairs(all) do if D.weekday(item.date) ~= D.weekday(all[1].date) then same = false end end
    for _, item in ipairs(all) do
        if v.weekday and v.weekday == D.weekday_name(item.date) or not v.weekday and same then return item.date end
    end
    return nil
end
