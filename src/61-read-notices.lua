-- What the hub says and asks about what was read, as data. The check page draws it, and Save asks it once more before it
-- writes. No writes here, and no HTML.
--
--   FH.read.view(reading, env)               everything a page or a Save has to know: { entries, top, open, ticked, there, known }
--   FH.read.notices(entry, known, env, all)  the same about one entry
--   FH.read.lines(reading, env)              the list as it stands, in lines that a person and an AI can read

local R = FH.read
local D, U, H, A, W = FH.dates, FH.ui, FH.hub, FH.actions, FH.week
local contains = FH.util.contains
local P = FH.read.parts
local low, meta, day_of, code, same_name, same_place = P.low, P.meta, P.day_of, P.code, P.same_name, P.same_place

-- ---------------------------------------------------------------------------
-- A notice, and what Save has to do
-- ---------------------------------------------------------------------------

-- A notice is { key, text, choices, answer, question, calm }. A choice is { value, label, chosen, set, does }: `set` are
-- fields that change with it, `does` what Save has to do. A question has no choice that is taken for granted; it holds
-- Save until she has answered, and "Leave it out" is always one of its answers. What she answered is kept by the key of
-- the notice, as the value of a choice, and a value names what it is about by its name and not by its id: an event that
-- was deleted and brought back has another one. An answer whose choice is no longer there counts as none.
--
-- What Save has to do, `does`:
--   { what = "new" }                                   as an entry of its own; `also` holds one more that goes with it
--   { what = "nothing" }                               all of it is there, or there is nothing to take off
--   { what = "add", item, fields, only }               puts `fields` into what is there; `only` is the day of one round
--   { what = "change", item, set, fields, only }       another time, end, place or last day, by `move`; adds as well
--   { what = "move", item, from, to, ends_on, set, fields, only }  to another day; `ends_on` when its last one is said
--   { what = "off", item, date, to, only, days, also } called off: one round, all of the `days`, or the whole entry; `also`
--                                                      has the others that are off with it, each with its own days
--   { what = "series", item, first, from, set, fields, repeats, on, back }  from that round on, until the day `on`, and
--                                                      with `back` as before after it; { what = "ends", item, on } its last
--                                                      day. `also` has the same for its other weekdays
--   { what = "yours", item }                           a Trip that moves: hers to change, linked and never ticked
--   { what = "fill", carrier, id, name, fields, differs }  a contact, contract, ID or recipe that is there
-- With `off`, one that adds, changes or ends has days that are called off besides.
-- `instead` in one that is new lists the shifts it takes the place of, `parts` the stretches of days that are missing, and
-- `one_more` says that another entry of the letter has the one that is there, and `ended`, { id, on }, that it is over by
-- then. `part` is about some days of a camp only. `after`: the series of `only` changes first.

local function ref(item)
    return { series = item.row and meta(item.row).series or nil, id = item.id, one_of = item.one_of, rule = item.rule, carrier = item.carrier, name = item.name, date = item.date, time = item.time, time_to = item.time_to, location = item.location, owner_id = item.owner_id, company = item.travellers or item.company, repeats = item.repeats, first = item.first, last = item.last, until_day = item.until_day, url = item.url or item.row and FH.core.entity_url(item.row.entity_type or (item.carrier == "todo" and "note" or "group"), U.int(item.id)) }
end

local function quoted(name) return "\226\128\156" .. A.brief(name) .. "\226\128\157" end

-- "“Parents' evening 1b”, 19:00, Theo"
local function named(item, env, day)
    local owner = H.person_in(env, item.owner_id)
    return quoted(item.name) .. (day and item.date and ", " .. D.short(item.date, env.today) or "") .. (item.time and (day and " " or ", ") .. item.time or "")
        .. (owner and not low(item.name):find(low(owner.short), 1, true) and ", " .. owner.short or "")
end
-- "“Swimming”", and "“Swimming”, Theo" where another one of that name is somebody else's, or this one is that of somebody grown.
function P.name_among(item, all, env)
    for _, one in ipairs(all) do if item.grown or low(one.name) == low(item.name) and one.owner_id ~= item.owner_id then return named({ name = item.name, owner_id = item.owner_id }, env) end end
    return quoted(item.name)
end
-- (What the letter itself begins has an id below zero, see `begun`.)
local function there_already(item) return U.int(item.id):sub(1, 1) == "-" and "In this letter" or "In the hub already" end
-- The day of the round an item is of: the first one of a block of days.
local function round_day(item) return item.first or item.date end
local function every(item, day)
    -- (A block of days is on each of them: "every Mon, Tue and Wed".)
    local days, n = P.days_of_item(item)
    if item.repeats == "weekly" and days and n > 1 then return P.weekdays_text(days) end
    return H.repeats_label(item.repeats, day or item.date, item.row and meta(item.row).school_days) or "again and again"
end

-- Whether a text says it already, in whatever order: most of its words are there. A second reading of the same letter
-- never has the very same sentence.
local function knows(text, said)
    local all, there = 0, 0
    text = " " .. low(text):gsub("[^%w\128-\255]+", " ") .. " "
    for word in low(said):gmatch("[%w\128-\255]+") do
        if #word > 2 or word:find("%d") then
            all = all + 1
            if text:find(" " .. word, 1, true) then there = there + 1 end
        end
    end
    return all == 0 or there / all >= 0.6
end

-- Whether one part of a text names these days and says that as well: a line of what to bring, or a paragraph. With `any` one
-- that names no day will do.
local function has_with(text, apart, days, said, any)
    for part in (text .. apart):gmatch("(.-)" .. apart) do
        local at, dated = low(part):find(low(days), 1, true), false
        for i = 1, any and 12 or 0 do dated = dated or part:find("%d " .. D.day_month(("2027-%02d-01"):format(i)):match("%a+$")) ~= nil end
        -- ("3 February" is not in "13 February".)
        if (at and not low(part):sub(at - 1, at - 1):find("%d") or any and not dated) and (not said or knows(part, said)) then return true end
    end
    return false
end

-- What the letter knows about an entry that the hub does not: { fields, news } for what is empty there, and { set, other }
-- for another time, end, place or last day. (`part`: true when it is about some days of it only, false when about all of it,
-- and nil when that is for this to find out.)
local function compare(v, item, today, part)
    local out, news, other = { fields = {}, set = {} }, {}, {}
    -- "From 1 to 5 and from 8 to 12 February", and the hub has all of it as one: these are the days between.
    local skipped_days = v.goes_on and not item.repeats and v.ends_on and (item.last or "") > v.ends_on and P.days_between(v.ends_on, v.goes_on, today, v.shift) or nil
    local row = item.row or {}
    local m, text = meta(row), (row.description or "") .. " " .. (item.name or "") .. " " .. tostring(item.location or "")
    -- What is on one day of a camp is not when and where all of it is.
    local some = part == nil and P.some_days(v, item) or nil
    local inside = part or some == "in"
    out.part = inside or nil
    -- An end without a beginning goes into the text.
    local till = item.carrier == "event" and not inside and v.time_to and not v.time and not H.event_time(m) and v.time_to or nil
    if item.carrier ~= "trip" and not inside then
        local function field(name, has, say, was)
            if not v[name] then return end
            if (has or "") == "" then
                out.fields[name] = v[name]
                if say then news[#news + 1] = say end
            elseif name == "location" and not v.maybe_there and not same_place(has, v[name], v.change) or name ~= "location" and has ~= v[name] then
                out.set[name] = v[name]
                if was then other[#other + 1] = was end
            end
        end
        field("time", item.time, v.time, "at " .. tostring(v.time) .. " instead of " .. tostring(item.time))
        -- An event that begins later ends later.
        if out.set.time and not v.time_to and H.event_time({ time = m.time_to }) then other[#other] = other[#other] .. ", until " .. H.shifted(m.time_to, item.time, v.time) end
        if not till then field("time_to", H.event_time({ time = m.time_to }), v.time_to and not (out.fields.time or out.set.time) and "until " .. v.time_to or nil, "until " .. tostring(v.time_to) .. " instead of " .. tostring(m.time_to)) end
        -- (And where the letter says the end that it has, it stays.)
        if out.set.time and v.time_to and v.time_to == H.event_time({ time = m.time_to }) then
            out.set.time_to = v.time_to
            other[#other] = other[#other] .. ", until " .. v.time_to .. " as before"
        end
        if v.kind == "event" then
            field("location", m.location, v.location, tostring(v.location) .. " instead of " .. tostring(m.location))
            if not item.repeats and not skipped_days then
                local last = v.ends_on and D.short(v.ends_on) or nil
                -- (Of a camp that was cut the first part ends sooner than the letter says, and nothing is new with it.)
                if not v.all_there or item.last and v.ends_on and item.first <= v.ends_on and item.last > v.ends_on then field("ends_on", day_of(m.ends_on), last and "until " .. last, "until " .. tostring(last) .. " instead of " .. (day_of(m.ends_on) and D.short(m.ends_on) or "")) end
            end
        end
    end
    -- How often it comes, until when, and on which of its days not.
    if v.repeats and v.date and item.carrier ~= "trip" then
        local last, off, days = day_of(m.repeats_until), {}, {}
        local as_said = v.repeats_until and "until " .. D.day_month(v.repeats_until) or nil
        -- ("Every Friday until 29 January", from 29 January on: that is this one time.)
        local once = not item.repeats and v.repeats_until ~= nil and D.next_round(v.date, v.repeats, D.add(v.date, 1), nil, v.repeats_until) == nil
        if v.repeats ~= item.repeats and not once then
            out.set.repeats, out.set.repeats_until = v.repeats, v.repeats_until
            other[#other + 1] = (H.repeats_label(v.repeats, v.date) or "again and again") .. (as_said and " " .. as_said or "") .. " instead of " .. (item.repeats and H.repeats_label(item.repeats, item.date) or "only once")
        elseif as_said and not once and not v.goes_on and not P.same_end(item, last, v.repeats_until) then
            (last and out.set or out.fields).repeats_until = v.repeats_until
            if last then other[#other + 1] = as_said .. " instead of " .. D.day_month(last) else news[#news + 1] = as_said end
        end
        local series = v.repeats == item.repeats and item or { date = v.date, repeats = v.repeats }
        -- (Of several days in a row those that are there are looked at by themselves, see P.look_at_days_off.)
        local of_week = P.days_off(v)
        local all_days = #of_week > 0 and (v.repeats ~= item.repeats and of_week or {}) or v.not_on or {}
        for _, day in ipairs(all_days) do
            if day >= today and (#of_week > 0 or P.takes_place(series, day)) then off[#off + 1], days[#days + 1] = day, D.day_month(day) end
        end
        local day = v.goes_on and v.repeats == item.repeats and v.repeats_until and P.next_of(item, D.add(v.repeats_until, 1)) or nil
        while day and day < v.goes_on do
            if day >= today then off[#off + 1], days[#days + 1] = day, D.day_month(day) end
            day = P.next_of(item, D.add(day, 1))
        end
        if #off > 0 then
            out.fields.not_on = off
            if #days > 4 then days = { days[1], days[2], days[3], #days - 3 .. " more days" } end
            news[#news + 1] = "not on " .. FH.shopping.names(days)
        end
    elseif item.carrier ~= "trip" then
        -- (What has moved, or ends later now, has other days.)
        local off, longer = { unpack(skipped_days or {}) }, v.old_date ~= nil and not v.all_there or (out.fields.ends_on or out.set.ends_on) ~= nil
        for _, day in ipairs(P.days_off(v)) do
            if day >= today and not contains(off, day) and longer and (v.old_date or day > (item.last or item.date)) then off[#off + 1] = day end
        end
        table.sort(off)
        if #off > 0 then
            out.fields.not_on = off
            news[#news + 1] = "not " .. P.days_text(off)
        end
    end
    -- What is on some days of a camp or a trip has no field: it goes into the text, with these days. So does what is said of
    -- the first day alone, which may be all that the letter says of when it is.
    local trip = item.carrier == "trip"
    local days = v.date and (inside or some or trip and item.first and (v.date ~= item.first or v.ends_on ~= item.last)) and P.its_days(v) or nil
    local bring = {}
    for _, line in ipairs(v.bring or {}) do
        if days and not has_with(text, "\n", days, line, some == "may be") then bring[#bring + 1] = line .. " (" .. days .. ")"
        elseif not days and not knows(text, line) then bring[#bring + 1] = line end
    end
    if #bring > 0 then
        out.fields.bring = bring
        news[#news + 1] = #bring == #(v.bring or {}) and "what to bring" or "to bring: " .. table.concat(bring, ", ")
    end
    local on_it = nil
    if v.date and (trip or inside) then
        local when = (v.time or v.time_to) and (trip or v.time and v.time ~= H.event_time(m) or v.time_to and v.time_to ~= H.event_time({ time = m.time_to }))
        local where = v.location and not v.maybe_there and (trip or (item.location or "") == "" or not same_place(item.location, v.location, v.change))
        if when or where then on_it = P.its_days(v) .. (when and (v.ends_on and ", " or " ") .. P.hours(v) or "") .. (where and ", " .. v.location or "") end
    end
    if on_it or days and v.details then
        if not has_with(text, "\n\n", on_it or days, v.details, not on_it and some == "may be") then
            out.fields.details = v.title .. ", " .. (on_it or days) .. (v.details and ": " .. v.details or "")
            if on_it then news[#news + 1] = on_it end
            if v.details then news[#news + 1] = "more about " .. (on_it and "it" or days) end
        end
    else
        local more = {}
        if till and not low(text):find("until " .. till, 1, true) then more[1], news[#news + 1], out.till = P.until_text(v), "until " .. till, true end
        if v.details and not knows(text, v.details) then more[#more + 1], news[#news + 1] = v.details, "more about it" end
        if #more > 0 then out.fields.details = table.concat(more, "\n\n") end
    end
    -- (Yes and no again: nothing in these tables is "nothing new".)
    out.news, out.other = #news > 0 and table.concat(news, ", ") or nil, #other > 0 and table.concat(other, ", ") or nil
    return out
end

-- The parts of a series that a change is about and that do not have it yet, each with the `fields` that are new there; all of
-- them where nothing is.
-- What is left of a change, { time, time_to, location }, where another entry of the letter says something else of that time.
-- (`all`: also what it says in the same way.)
function P.left_of(set, e, all)
    local left = { time = set.time, time_to = set.time_to, location = set.location }
    if e.time and (all or e.time ~= left.time or e.time_to and e.time_to ~= left.time_to) then left.time, left.time_to = nil, nil
    -- ("On Thursdays until 13:00", listed after "from 9:00 to 15:00": from 9:00 to 13:00.)
    elseif not e.time and e.time_to and (all or e.time_to ~= left.time_to) then left.time_to = left.time and e.time_to > left.time and e.time_to or nil end
    if e.location and (all or not left.location or not P.same_place(left.location, e.location)) then left.location = nil end
    return left
end

function P.changed(parts, does, today)
    local all, out, set, more = P.stretch(parts, does), {}, does.set or {}, does.fields or {}
    -- (Those that the same letter changes from a later day on have what it says there. `one.set`: what is left for them.)
    for i = #all, 1, -1 do
        local left = { time = set.time, time_to = set.time_to, location = set.location }
        for _, e in ipairs(does.later or {}) do if all[i].from >= e.date then left = P.left_of(left, e) end end
        if does.before and all[i].from >= does.before then
            -- (Where no round is left before that day, the first one takes it all, and what comes later is changed after it.)
            local none = next(left) == nil or not all[i].same
            if none and i > 1 then table.remove(all, i) else all[i].set, all[i].none = not none and left or nil, none end
        end
    end
    for _, one in ipairs(all) do
        local its = one.set or set
        local new = compare({ kind = one.item.carrier, time = its.time, time_to = its.time_to, location = its.location, details = more.details, bring = more.bring }, one.item, today)
        one.fields = { details = new.fields.details, bring = new.fields.bring }
        if not one.same or next(new.fields) or next(new.set) then out[#out + 1] = one end
    end
    return #out > 0 and out or all
end

-- What a series is like from `day` on when the letter's `changes` of days before that are saved: "from 2 February in hall 2,
-- from 2 March in hall 1 again" is about one that is in hall 2 by then.
function P.as_changed(item, changes, day, today)
    local parts, any = { unpack(item.parts) }, false
    for _, does in ipairs(changes or {}) do
        local mine, now = false, {}
        for _, part in ipairs(parts) do
            local series = part.row and meta(part.row).series or ""
            if part.carrier == does.item.carrier and part.one_of == does.item.one_of and (U.int(part.id) == U.int(does.item.id) or series ~= "" and series == does.item.series) then mine = true end
        end
        local list = mine and P.changed(parts, does, today) or {}
        for _, part in ipairs(mine and parts or {}) do
            local one = nil
            for _, changed in ipairs(list) do if changed.item == part and not changed.none then one = changed end end
            if one then
                any = true
                local set = one.set or does.set or {}
                local before, new, after = FH.util.copy(part), FH.util.copy(part), FH.util.copy(part)
                before.until_day = D.add(one.from, -1)
                if before.date <= before.until_day then now[#now + 1] = before end
                new.date, new.repeats = one.from, one.same and part.repeats or does.repeats
                if set.time then new.time, new.time_to = set.time, set.time_to or part.time_to and part.time and H.shifted(part.time_to, part.time, set.time) or nil end
                if set.time_to and not set.time then new.time_to = set.time_to end
                if set.location then new.location = set.location end
                if does.on and (not part.until_day or part.until_day > does.on) then new.until_day = does.on end
                new.row = part.row and FH.util.copy(part.row) or nil
                if new.row then
                    new.row.meta = FH.util.copy(meta(part.row))
                    for key, value in pairs({ date = new.date, repeats = new.repeats, time = new.time, time_to = new.time_to, location = new.location, repeats_until = new.until_day }) do new.row.meta[key] = value end
                end
                now[#now + 1] = new
                after.date = does.on and does.back and D.next_round(part.date, part.repeats, D.add(does.on, 1), nil, part.until_day) or nil
                if after.date then now[#now + 1] = after end
            elseif not (does.on and not does.back and part.date > does.on) then now[#now + 1] = part end
        end
        if mine then parts = now end
    end
    if not any then return item end
    table.sort(parts, function(a, b) return a.date < b.date end)
    for i = #parts, 1, -1 do if #parts > 1 and parts[i].until_day and parts[i].until_day < day then table.remove(parts, i) end end
    local out = parts[1]
    out.parts, out.same_name, out.grown, out.by_now = parts, item.same_name, item.grown, true
    return out
end

local function first_up(text) return (text:gsub("^%l", string.upper)) end
P.ref, P.quoted, P.compare, P.first_up = ref, quoted, compare, first_up

-- "That was last week."
local function gone_text(day, today)
    if D.diff(day, today) == 1 then return "That was yesterday." end
    if D.add(D.week_start(day), 7) == D.week_start(today) then return "That was last week." end
    return "That was on " .. D.short(day, today) .. "."
end


-- The day with that weekday that is nearest to another one.
local function near_day(day, weekday)
    for i = 1, 3 do
        for _, at in ipairs({ D.add(day, -i), D.add(day, i) }) do if D.weekday_name(at) == weekday then return at end end
    end
    return day
end

-- At the same time: who has to be in two places, and who is not there at all.
local function clash(v, known, env, not_this)
    local out, items = {}, {}
    if v.kind ~= "event" or not v.date or v.repeats then return nil end
    local going = {}
    for _, name in ipairs({ "about", "with" }) do for _, id in ipairs(type(v[name]) == "table" and v[name] or {}) do if not contains(going, id) then going[#going + 1] = id end end end
    for _, item in ipairs(known.on[v.date] or {}) do if not (not_this and not_this[item.key]) then items[#items + 1] = item end end
    local spread = v.time and H.spread(items, env.people) or {}
    local me = { title = v.title, carrier = "event", date = v.date, time = v.time, time_to = v.time_to, shift = v.shift ~= nil }
    for _, id in ipairs(going) do
        local p, busy = H.person_in(env, id), H.busy(spread, id, me)
        if busy and p then out[#out + 1] = "At the same time: " .. busy.name .. " " .. busy.time .. ", " .. p.short .. "." end
        for _, item in ipairs(items) do
            local who = H.journey(item, env.people) and H.travels(item, env.people)
            if p and who and contains(who, id) and not same_name(v, item, env.people) then out[#out + 1] = p.short .. " is away that day: " .. item.name .. "." end
        end
    end
    return #out > 0 and table.concat(out, " ") or nil
end

-- One entry while it is looked at: what is noticed, asked and answered about it.
local function looking(v)
    local look = { v = v, out = { entry = v, notices = {}, ticked = true, does = { what = "new" } } }
    function look.say(key, text, calm) table.insert(look.out.notices, { key = key, text = text, calm = calm or nil }) end
    -- Returns the choice that counts, or nil while it is a question.
    function look.ask(key, text, choices, calm)
        local note, taken = { key = key, text = text, choices = choices, calm = calm or nil }, nil
        for _, c in ipairs(choices) do if c.value == v.answers[key] then taken, note.answer = c, c.value end end
        for _, c in ipairs(choices) do if not taken and c.chosen then taken = c end end
        -- (One of several that are asked about together, see src/61-read-weekdays.lua.)
        if look.pick and key ~= "after" then
            taken = look.pick(choices) or taken and taken.value == v.answers[key] and taken or nil
            for _, c in ipairs(choices) do if not taken and c.value == v.answers[key] then taken, note.answer = c, c.value end end
        end
        if not taken and not calm then
            note.question = true
            local leaves = v.answers[key] == "out" or v.on == false
            choices[#choices + 1] = { value = "out", label = "Leave it out" }
            if leaves then
                note.answer, look.out.ticked, look.left = "out", false, true
            else
                look.out.open = look.out.open or key
            end
        end
        table.insert(look.out.notices, note)
        for name, value in pairs(taken and taken.set or {}) do v[name] = value end
        if taken and taken.does then look.out.does = taken.does end
        return taken
    end
    function look.nothing(does) look.out.ticked, look.out.does = false, does or { what = "nothing" } end
    function look.stopped() return look.out.open ~= nil or look.left or false end
    return look
end

-- `other` is what the same letter means for the series of a second child: it is done along with the first, which may have
-- nothing new.
function P.as_well_as(main, other, item, env)
    local does, more = main.out.does, other.out.does
    main.those = main.those or {}
    main.those[#main.those + 1] = item
    if other.stopped() or more.what == "nothing" or more.what == "new" or does.what == "new" then return end
    if does.what == "nothing" then main.out = other.out return end
    does.also = does.also or {}
    does.also[#does.also + 1] = more
    main.say("too", "The same for " .. quoted(item.name) .. ", " .. ((H.person_in(env, item.owner_id) or {}).short or "nobody's name on it") .. ".", true)
end

-- "Every Tuesday in hall 2, not on 2 March", of a course that is at another hour since 16 February: that part of it is in
-- hall 2 as well, unless it has a place of its own, and is off on that day. `later`: what the letter itself changes in it.
function P.look_at_part(main, part, first, later, env, look_at)
    local v = FH.util.copy(main.v)
    v.time, v.time_to, v.repeats_until, v.goes_on, v.date = nil, nil, nil, nil, part.date > main.v.date and part.date or main.v.date
    if low(part.location or "") ~= low(first.location or "") then v.location = nil end
    for _, e in ipairs(later or {}) do if e.location and e.date <= part.date then v.location = nil end end
    local other = looking(v)
    other.all, other.known, other.unsure = main.all, main.known, main.unsure
    look_at(other, part, env, true)
    local does, more = main.out.does, other.out.does
    if other.stopped() or more.what ~= "add" and more.what ~= "change" or does.what == "new" then return end
    if does.what == "nothing" then
        for i = #main.out.notices, 1, -1 do if main.out.notices[i].key ~= "there" then table.insert(other.out.notices, 1, main.out.notices[i]) end end
        main.out = other.out
        main.out.entry = main.v
        return
    end
    does.also = does.also or {}
    does.also[#does.also + 1] = more
    main.say("too", "And from " .. D.short(part.date, env.today) .. " on" .. (part.time and ", at " .. part.time or "") .. ": " .. tostring(other.new_is) .. ".", true)
end

-- The value of an answer that is about something in the hub: by its name, and by its time and day where two have one.
local function value_of(verb, item, all)
    local twice, alike, other_day = 0, 0, false
    for _, one in ipairs(all or {}) do
        if low(one.name) == low(item.name) then twice = twice + 1 end
        if low(one.name) == low(item.name) and one.time == item.time and one.date == item.date then alike = alike + 1 end
        if low(one.name) == low(item.name) and one.date ~= item.date then other_day = true end
    end
    return verb .. ":" .. low(item.name) .. (twice > 1 and "|" .. (item.time or item.date or U.int(item.id)) .. ((item.repeats or other_day) and item.date and "|" .. item.date or "") .. (alike > 1 and "|" .. U.int(item.id) or "") or "")
end

-- The day: none, another weekday than the printed one, one that was worked out, one that is over. False when nothing more
-- can be said until she has answered.
local function look_at_day(look, env)
    local v, today = look.v, env.today
    if v.old_date and not v.date then
        -- Put off, and nobody knows until when.
        v.date, v.old_date, v.cancelled = v.old_date, nil, true
        look.say("put_off", "The new day is not on it.")
    end
    if not v.date then
        if v.kind ~= "event" or v.change == "for_good" then return true end
        look.ask("day", "No day on it. When is it?", {})
        return false
    end
    if not v.hers.date then
        local printed, says = v.weekday, D.weekday_name(v.date)
        if printed and printed ~= says and v.day_from ~= "words" then
            local near = near_day(v.date, printed)
            local days = near < v.date and { near, v.date } or { v.date, near }
            local by = v.ends_on and D.diff(v.date, near) or nil
            local choices, first = {}, v.date
            -- "On Fridays, from 1 February": a day from which on it goes, and no wrong one. The first Friday then.
            if (v.repeats == "weekly" or v.repeats == "biweekly") and not v.ends_on then
                while D.weekday_name(first) ~= printed do first = D.add(first, 1) end
                if near ~= first then days[3] = first end
            end
            for i, day in ipairs(days) do choices[i] = { value = day, label = D.short(day, today), chosen = first > v.date and day == first or nil, set = { date = day, ends_on = by and day == near and D.add(v.ends_on, by) or nil } } end
            if not look.ask("weekday", "The letter says " .. first_up(printed) .. ", but " .. D.day_month(v.date) .. " is a " .. first_up(says) .. ".", choices) then return false end
        elseif v.day_from == "words" then
            look.say("taken", (v.day_words and quoted(v.day_words) or "No date on it") .. ", read as " .. D.day_month(v.date) .. ".")
        elseif v.day_from == "no_year" and v.date:sub(1, 4) ~= today:sub(1, 4) and not printed then
            look.say("taken", "No year on it, read as " .. D.day_month(v.date) .. " " .. v.date:sub(1, 4) .. ".")
        end
    end
    if v.kind == "event" then
        local last = v.ends_on or v.date
        if v.repeats then last = D.next_round(v.date, v.repeats, today, table.concat(v.not_on or {}, ", "), v.repeats_until) or last end
        if last < today then
            look.say("past", gone_text(last, today))
            look.out.ticked, look.out.past = false, true
        end
    end
    return true
end

-- What Save does with something that is there: puts in what is new, or changes the time or the place; `only` is the day
-- of the one round it goes to.
local function add_to(v, item, new)
    return { what = new.other and "change" or new.news and "add" or "nothing", item = ref(item), set = new.other and new.set or nil, fields = new.fields, only = item.repeats and not v.repeats and (v.kind == "event" or v.date == item.date) and round_day(item) or nil, part = new.part }
end

P.add_to = add_to

-- A job that is there for another day goes to the one that the letter says; nil when it is for this one, or for every Tuesday.
local function goes_to(v, item, new)
    if v.kind ~= "todo" or not v.date or item.date == v.date or item.repeats and item.date then return nil end
    return { what = "move", item = ref(item), from = item.date, to = v.date, set = new.set, fields = new.fields, news = new.news }
end

-- The one grown-up of the letter, where the hub has it for another one. (Not of what comes again, or goes round.)
function P.somebody_else(v, item, env)
    local about = type(v.about) == "table" and #v.about == 1 and H.person_in(env, v.about[1]) or nil
    local owner = H.person_in(env, item.owner_id)
    if not about or not owner or about.id == owner.id or item.repeats or v.by_letter or H.is_child(env.people, about.id) or H.is_child(env.people, owner.id) then return nil end
    if contains(item.travellers or item.company or {}, about.id) or tostring(item.with or "") ~= "" then return nil end
    for _, p in ipairs(FH.capture.all_mentioned(item.name or "", env.people)) do if p.id ~= about.id then return nil end end
    return about
end
-- Whether two titles say the same but for a number.
function P.other_number(a, b)
    a, b = low(a), low(b)
    local plain, other = a:gsub("%d[%d.,]*", "#"), b:gsub("%d[%d.,]*", "#")
    return a ~= b and (plain == other or plain:sub(-#other - 2) == ": " .. other or other:sub(-#plain - 2) == ": " .. plain)
end

-- Something that stands there and is the same, or may be: what is new about it, and whether that is added or changed.
local function look_at_same(look, item, env, sure, all)
    local v, today = look.v, env.today
    -- "On the 1st and the 2nd bring a bike", and the letter has all of the camp as well: that is about these two days. (All
    -- of what is left of it, too: of a week from which a day was taken out, each part begins on a day of the letter's camp.)
    local maybe_all, whole = P.some_days(v, item) == "may be", nil
    for _, e in ipairs(maybe_all and look.all or {}) do
        if e.n ~= v.n and e.kind == v.kind and not e.out and not e.cancelled and e.ends_on and e.date <= item.first and e.ends_on > item.first and low(e.title) == low(v.title) then whole = true end
    end
    local new = compare(v, item, today, whole or P.not_its_day(v, item))
    local again, does = item.repeats and not v.repeats and (v.kind == "event" or v.date == item.date) and item.date ~= nil, add_to(v, item, new)
    local where = named(item, env) .. (item.repeats and ", " .. every(item) or "")
    local moves, news = goes_to(v, item, new), new.news and " New: " .. new.news .. "." or ""
    local label, text = new.other and "Change it" or new.news and "Add to it" or "Yes, it is"
    -- "On Monday in the museum", of a camp that begins on Monday: that day, or all of it? (What to do for only that day; and
    -- when it says so already, there is nothing to ask.)
    local first_day = maybe_all and not whole and (new.set.time or new.set.time_to or new.set.location or new.fields.time_to and not v.time or new.till or new.set.ends_on and (v.bring or v.details) or new.fields.time or new.fields.location)
        and add_to(v, item, compare(v, item, today, true)) or nil
    if first_day and first_day.what == "nothing" then does, first_day = first_day, nil end
    -- "Bring the money" by the 18th is seldom the one of the 8th, where the letter does not say that anything changes. (A
    -- few days are the same slip, read another way.) What comes every Tuesday is seldom that of a Thursday. (`unsure`: the
    -- letter has the one that is there as well.)
    local other_one = look.unsure or moves and item.date and not v.change and not v.old_date and math.abs(D.diff(item.date, v.date)) > 3
    if sure and P.not_its_day(v, item) then other_one = true end
    if moves then
        does = moves
        text, label = quoted(item.name) .. " is there already, " .. (item.date and "for " .. D.short(item.date, today) or "without a day") .. "." .. (other_one and " Is it the same?" or "") .. news, (item.date and "Move it to " or "Put it on ") .. D.short(v.date, today)
    elseif sure and P.not_its_day(v, item) then
        text = quoted(item.name) .. " is there already, " .. every(item) .. ", and not on " .. D.short(v.date, today) .. ". Is it the same?" .. (new.other and " " .. first_up(new.other) .. "." or "") .. news
    elseif sure and does.what == "nothing" and not (v.change and P.somebody_else(v, item, env)) then
        look.say("there", there_already(item) .. (item.repeats and ", " .. every(item) or "") .. ": " .. named(item, env, not (v.repeats and item.repeats)) .. ".")
        look.out.at = does
        return look.nothing()
    elseif not sure and item.carrier == "event" and not H.person_in(env, item.owner_id) and P.elsewhere(v, item) then
        text = named(item, env) .. ", nobody's name on it. Is this it, " .. (v.time and v.time ~= item.time and "at " .. v.time or tostring(v.location)) .. "?"
    elseif not sure then
        -- (What it would do is said before she says yes: "until 9 March" would end what comes every Tuesday.)
        text = "Is this your " .. where .. "?" .. (new.other and " " .. first_up(new.other) .. "." or "") .. news
    elseif again then
        local first, last = round_day(item), item.last
        text = there_already(item) .. ", " .. every(item, first) .. ". New, only " .. (last and last > first and "from " .. D.short(first, today) .. " to " .. D.short(last, today) or "on " .. D.short(first, today)) .. ": " .. (new.other or "") .. (new.other and new.news and ", " or "") .. (new.news or "") .. "." .. (other_one and " Is it the same?" or "")
    else
        text = there_already(item) .. ": " .. where .. "." .. (new.other and " " .. first_up(new.other) .. "." or "") .. (other_one and " Is it the same?" or "") .. news
    end
    local choices = {
        { value = value_of("add", item, all), label = label, chosen = sure and not other_one or nil, does = does },
        { value = "new", label = sure and not other_one and "A new one" or "No, a new one" },
    }
    if first_day then
        choices[1].label, choices[1].chosen, choices[1].does = again and "All of these days" or "All of it", nil, add_to(v, item, compare(v, item, today, false))
        table.insert(choices, 2, { value = "day", label = "Only " .. (v.ends_on and v.ends_on > v.date and P.its_days(v) or D.short(v.date, today)), does = first_day })
        if sure then text = named(item, env) .. ", is from " .. D.day_month(item.first) .. " to " .. D.day_month(item.last) .. "." .. (new.other and " " .. first_up(new.other) .. "." or "") .. news .. " Is that for all of it?" end
    end
    look.new_is = (new.other or "") .. (new.other and new.news and ", " or "") .. (new.news or "")
    -- "Cooking duty on the 26th: Mira", and in the hub it is Jonas's: it may be hers by now.
    local hers = not first_day and P.somebody_else(v, item, env)
    if hers then
        local gives = FH.util.copy(does)
        if gives.what == "nothing" or gives.what == "add" then gives.what = "change" end
        gives.item, gives.set = ref(item), FH.util.copy(does.set or {})
        gives.set.person = hers.id
        table.insert(choices, 2, { value = "give", label = "Give it to " .. hers.short, chosen = sure and v.kind == "todo" and v.change ~= nil or nil, does = gives })
        -- (Both may have a dentist on that day, so of an event she says it herself.)
        if choices[2].chosen then choices[1].chosen = nil end
        if choices[1].does.what == "nothing" then choices[1].label = sure and "Leave it" or "Yes, it is" end
        text = text .. " In the letter it is " .. hers.short .. "'s."
    end
    -- "Project week, 1 to 5 February", at the hour of what comes on the first of these days only.
    if not sure and P.first_of_them(v, item) and does.what ~= "nothing" then choices[1].label = "Change only " .. D.short(v.date, today) end
    local taken = look.ask("there", text, choices)
    -- ("Pay 68 euros", and there it is "Pay 62 euros".)
    if taken and taken.value ~= "new" and P.other_number(v.title, item.name) then
        look.say("title", "Its title stays " .. quoted(item.name) .. ". Change that in the hub.")
        look.out.notices[#look.out.notices].link = { label = "Open it", url = ref(item).url }
    end
    if taken and look.out.does.what == "nothing" then look.out.ticked, look.out.at = false, does end
    return taken
end

-- She has said that it is one of those that are there: what of it is about to change.
local function tell_of(look, taken)
    local does = look.out.does
    if not taken or not taken.does then return end
    if does.what == "nothing" then look.out.ticked = false
    elseif taken.tells then look.say("becomes", taken.tells) end
end

-- The swimming of two children, and the letter is for both of them, or nobody's name is on it: the choice of all, as the
-- `choices` for each of `items` have it. nil where these are not one thing. (`apart`: each has to be somebody else's.)
function P.for_each(items, choices, apart)
    local out, tells, seen = {}, {}, {}
    for i, item in ipairs(items) do
        local does = choices[i] and choices[i].does
        if not does or #items ~= #choices or low(item.name) ~= low(items[1].name) or item.carrier == "trip" or apart and (item.carrier ~= "event" or not item.owner_id or seen[item.owner_id]) then return nil end
        seen[item.owner_id or 0] = true
        for _, one in ipairs(does.what ~= "nothing" and { does, unpack(does.also or {}) } or {}) do
            one = FH.util.copy(one)
            one.also = nil
            out[#out + 1] = one
        end
        tells[#tells + 1] = choices[i].tells
    end
    if #items < 2 then return nil end
    if #out > 1 then out[1].also = { unpack(out, 2) } end
    return { value = "each", label = #items == 2 and "Both" or "All of them", does = out[1] or { what = "nothing" }, tells = tells[1] and table.concat(tells, " ") or nil }
end

-- "Class trip, Theo and Lena", and the hub has it once for each of them: then both are meant, and there is nothing to ask.
function P.one_of_each(v, items, both)
    if not both or type(v.about) ~= "table" or #v.about ~= #items or #items < 2 then return false end
    for _, item in ipairs(items) do if low(item.name) ~= low(v.title) or not contains(v.about, item.owner_id) then return false end end
    both.chosen = true
    return true
end
function P.names_of(items, env)
    local names = {}
    for i, item in ipairs(items) do names[i] = named({ name = item.name, owner_id = item.owner_id }, env) end
    return "In the hub already: " .. FH.shopping.names(names) .. "."
end

-- Whether an entry is about several days of what comes again and again, of which only the first is looked at here, and whether
-- it comes again itself, in another way than what is there or only from a later day on.
function P.first_of_them(v, item)
    return v.kind == "event" and item.repeats and not v.repeats and v.ends_on and v.date and v.ends_on > v.date and not (item.last and item.last > (item.first or item.date)) or false
end
function P.not_from_now(v, item, today)
    if v.kind ~= "event" or not v.repeats or not v.date or not item.repeats then return false end
    -- (`item` is the round of that day.)
    local next_one = D.next_round(day_of(meta(item.row or {}).date) or item.date, item.repeats, today, nil, item.until_day)
    return v.repeats ~= item.repeats or next_one ~= nil and next_one < v.date
end

-- What comes on the day, or on any day of that name: sure, likely, several, or something else.
local function look_for_same(look, known, env)
    local v, today = look.v, env.today
    local m, choices = R.match(v, v.begins or v.date, known, env), {}
    -- (She said that the training is not what is closed.)
    if look.not_it then
        if m.sure and m.sure.repeats then m.sure = nil end
        for i = #m.likely, 1, -1 do if m.likely[i].repeats then table.remove(m.likely, i) end end
    end
    -- One that was done covers a letter that is read again, and not the next slip of that name.
    local done, on = m.done, m.done and (m.done.done_on or m.done.date)
    local over = done and (not v.date or done.date and math.abs(D.diff(done.date, v.date)) <= 3 or on and on >= v.date)
    -- (Unless the letter has the one that was done as well: Monday's and Wednesday's are two.)
    for _, e in ipairs(over and v.date and done.date ~= v.date and look.all or {}) do
        if e.n ~= v.n and e.kind == v.kind and not e.out and e.date == done.date and low(e.title) == low(v.title) then over = false end
    end
    if m.sure and not (over and v.date and m.sure.date ~= v.date) then
        look_at_same(look, m.sure, env, true)
    elseif over and #m.likely == 0 then
        look.say("there", quoted(done.name) .. " is done" .. (done.done_on and ", on " .. D.day_month(done.done_on) or "") .. ".")
        look.nothing()
    elseif done and #m.likely == 0 then
        look.say("there", quoted(done.name) .. " was done" .. (done.done_on and " on " .. D.day_month(done.done_on) or "") .. ". This is a new one, for " .. D.short(v.date, today) .. ".")
    elseif #m.likely == 1 then
        look_at_same(look, m.likely[1], env, false)
    elseif #m.likely > 1 then
        for i, item in ipairs(m.likely) do
            if i <= 5 then
                local new = compare(v, item, today, P.partly(v, item))
                choices[i] = { value = value_of("add", item, m.likely), label = named(item, env, v.kind == "todo"), does = goes_to(v, item, new) or add_to(v, item, new) }
                -- (It is said what becomes of it, once she has chosen.)
                local becomes = {}
                for _, part in ipairs({ choices[i].does.what == "move" and "to " .. D.short(v.date, today), new.other or false, new.news and "new: " .. new.news or false }) do if part then becomes[#becomes + 1] = part end end
                choices[i].tells = #becomes > 0 and P.name_among(item, m.likely, env) .. ": " .. table.concat(becomes, ", ") .. "." or nil
            end
        end
        local both = P.for_each(m.likely, choices, true)
        if both and both.does.what == "nothing" then
            look.say("there", P.names_of(m.likely, env))
            look.those = m.likely
            return look.nothing()
        end
        choices[#choices + 1] = both
        choices[#choices + 1] = { value = "new", label = "No, a new one" }
        tell_of(look, look.ask("there", P.one_of_each(v, m.likely, both) and P.names_of(m.likely, env) or "Is it one of these?", choices))
    elseif #m.others > 0 then
        local names, becomes = {}, nil
        for i, item in ipairs(m.others) do
            if i <= 5 then
                names[i] = quoted(item.name) .. (item.time and " " .. item.time or "")
                local as_it_ends = FH.util.copy(v)
                as_it_ends.time_to = v.time_to or P.its_end(v, item, known)
                local new = compare(as_it_ends, item, today, P.partly(v, item))
                local it_is = { value = value_of("add", item, m.others), label = "It is " .. (#m.others == 1 and "this one" or quoted(item.name)), does = add_to(v, item, new),
                    tells = (new.other or new.news) and quoted(item.name) .. ": " .. (new.other or "") .. (new.other and new.news and ", " or "") .. (new.news and "new " .. new.news or "") .. "." or nil }
                if #m.others == 1 then becomes = new.other end
                -- "Closing day", 15 February, no school, and that is a day on which there is day care.
                local off, its = nil, nil
                if v.no_school and item.repeats then off, its = P.off_then(v, item, known, env, look.all) end
                if off then it_is = { value = value_of("off", item, m.others), label = "Only take " .. names[i] .. " off", does = off, tells = "Called off: " .. its .. "." }
                elseif P.first_of_them(v, item) then it_is.label = "Change only " .. (#m.others > 1 and quoted(item.name) .. " " or "") .. D.short(v.date, today) end
                -- (Of what comes again another way, or only from later on, this would change all rounds from now on.)
                if off or not P.not_from_now(v, item, today) then choices[#choices + 1] = it_is end
            end
        end
        if #choices == 0 then look.say("also", "On that day there is also: " .. FH.shopping.names(names) .. ".", true)
        elseif v.change == "once" and not v.old_date then
            -- Something changes on that day, and in another language it has another name.
            choices[#choices + 1] = { value = "new", label = "No, a new one" }
            tell_of(look, look.ask("there", "This changes something. On that day there is " .. FH.shopping.names(names) .. ". Is it " .. (#names == 1 and "this one?" or "one of them?") .. (becomes and " " .. first_up(becomes) .. "." or ""), choices))
        else
            tell_of(look, look.ask("also", "On that day there is also: " .. FH.shopping.names(names) .. ".", choices, true))
        end
    end
end

-- "Holiday care from 29 March to 9 April, bring a bike", and the hub has it from the 29th to the 4th and from the 6th to the 9th,
-- since a day was taken off, or each week was entered by itself: the letter is about all of it. And one that begins on another
-- day than the hub has it, which nobody may miss. False when it is nothing of the kind.
--   look.camps  those that it is about, { parts, sure }, for what comes after its last day (P.look_at_last_part)
function P.look_at_camp(look, known, env)
    local v, today = look.v, env.today
    if v.kind ~= "event" or v.shift or v.repeats or v.old_date or v.cancelled or not (v.date and v.ends_on and v.ends_on > v.date) then return false end
    local off, camps = P.all_days_off(v, look.all), P.camps_of(v, known, env, v.date, v.ends_on)
    local function covered(day)
        for _, e in ipairs(look.all or {}) do
            if e.n ~= v.n and e.kind == v.kind and not e.out and e.date and e.date <= day and (e.ends_on or e.date) >= day and low(e.title) == low(v.title) then return true end
        end
        return false
    end
    look.camps = camps
    local several, later, unsure = false, nil, #camps > 1
    for _, camp in ipairs(camps) do
        local days = false
        for i, part in ipairs(camp.parts) do
            days = days or part.last > part.first
            local before = camp.parts[i - 1]
            if before then
                several = true
                -- (Two at the same time, or two that have nothing to do with each other.)
                local missing = false
                for k = 1, D.diff(before.last, part.first) - 1 do missing = missing or not off[D.add(before.last, k)] end
                if part.first <= before.last or missing and D.diff(before.last, part.first) > R.GAP + 1 then return false end
            end
        end
        if not days then return false end
        camp.first, camp.last = camp.parts[1].first, camp.parts[#camp.parts].last
        -- (A first or a last day that is off is none.)
        camp.from, camp.to = v.date, v.ends_on
        while camp.from < camp.first and off[camp.from] do camp.from = D.add(camp.from, 1) end
        while camp.to > camp.last and off[camp.to] do camp.to = D.add(camp.to, -1) end
        if camp.from ~= v.date or camp.to ~= v.ends_on then several = true end
        camp.later = camp.from > camp.first and camp.first >= today and not covered(camp.first)
        if not camp.sure then unsure = true end
    end
    for _, camp in ipairs(camps) do
        -- ("From 9 to 11 March in the museum" is about these days of the trip from the 8th to the 12th. The hour and the place
        -- that it has anyway say nothing.)
        local first, from, to = camp.parts[1], camp.from, camp.to
        local said = v.details or v.bring or v.time and v.time ~= first.time or v.location and not (first.location and same_place(first.location, v.location, v.change))
            or v.time_to and first.time_to and v.time_to ~= first.time_to
        camp.said = said and to <= camp.last
        camp.inside = said and from > camp.first and (not camp.later or to < camp.last or to == camp.last and not v.change) and v.change ~= "for_good"
        if camp.later and not camp.inside then later = later or camp end
    end
    if #camps == 0 or not several and not later then return false end
    look.camped = true
    local begins = nil
    if later then
        local taken = look.ask("begins", quoted(later.parts[1].name) .. " begins on " .. D.short(later.first, today) .. " in the hub, and on " .. D.short(v.date, today) .. " in the letter.", {
            { value = "then", label = "Begin it then", chosen = v.change ~= nil and (v.change == "for_good" or not later.said) or nil }, { value = "leave", label = later.said and "It is about these days" or "Leave its beginning" } })
        if not taken then return true end
        begins = taken.value == "then"
    end
    -- What is new for one of them: { does, other, news }, with { what = "nothing" } where nothing is.
    local function look_into(camp)
        local parts, n, from, to = camp.parts, #camp.parts, camp.from, camp.to
        if camp.inside or camp.later and not begins and camp.said and v.change ~= "for_good" then
            for _, part in ipairs(parts) do
                if part.last >= from then
                    local new = compare(v, part, today, true)
                    return { does = add_to(v, part, new), other = new.other, news = new.news }
                end
            end
        end
        local all = FH.util.copy(v)
        all.all_there, all.begins, all.date = nil, nil, camp.first
        all.ends_on = (to > camp.last or n == 1 and not v.all_there) and to or camp.last
        -- (All of it as if it were one.)
        local whole = FH.util.copy(parts[1])
        whole.last, whole.row = camp.last, FH.util.copy(whole.row)
        whole.row.meta = FH.util.copy(meta(whole.row))
        whole.row.meta.ends_on = camp.last
        local new, list, other = compare(all, whole, today, false), {}, {}
        local begin = (from < camp.first or camp.later and begins) and from or nil
        if begin then other[1] = "from " .. D.short(begin, today) .. " instead of " .. D.short(camp.first, today) end
        if new.other then other[#other + 1] = new.other end
        for i, part in ipairs(parts) do
            if part.last >= today then
                local one = FH.util.copy(all)
                one.date, one.ends_on = part.first, i == n and all.ends_on or part.last
                if one.ends_on == one.date then one.ends_on = nil end
                -- (What is left behind a day that is off has no hour of its own.)
                if i > 1 and not part.time and parts[1].time then one.time, one.time_to = nil, nil end
                -- (Nor is it new where the letter says of these days what they have.)
                for _, e in ipairs(n > 1 and look.all or {}) do
                    if e.n ~= v.n and e.kind == v.kind and not (e.out or e.cancelled or e.repeats or e.old_date) and e.date and e.date <= part.first and (e.ends_on or e.date) >= part.last and low(e.title) == low(v.title) then
                        if e.location and part.location and same_place(part.location, e.location, v.change) then one.location = nil end
                        if e.time and part.time == e.time or e.time_to and part.time_to == e.time_to then one.time, one.time_to = nil, nil end
                    end
                end
                local its = compare(one, part, today, false)
                local does = add_to(one, part, its)
                if i == 1 and begin then
                    does.what, does.from, does.to, does.ends_on = "move", part.first, begin, one.ends_on or part.last
                    does.set, does.fields = its.set, its.fields
                    does.set.ends_on, does.fields.ends_on = nil, nil
                    for day in pairs(begin < part.first and off or {}) do
                        if day > begin and day < part.first and day >= today then
                            does.fields.not_on = does.fields.not_on or {}
                            if not contains(does.fields.not_on, day) then table.insert(does.fields.not_on, day) end
                        end
                    end
                    if does.fields.not_on then table.sort(does.fields.not_on) end
                end
                if i > 1 and its.other and not new.other then other[#other + 1] = "from " .. D.short(part.first, today) .. " on " .. its.other end
                if does.what ~= "nothing" then list[#list + 1] = does end
            end
        end
        local does = list[1] or { what = "nothing", item = ref(parts[1]) }
        if #list > 1 then does.also = { unpack(list, 2) } end
        return { does = does, other = #other > 0 and table.concat(other, ", ") or nil, news = new.news }
    end
    local function days_of(camp)
        local out = {}
        for i, part in ipairs(camp.parts) do out[i] = part.last > part.first and "from " .. D.day_month(part.first) .. " to " .. D.day_month(part.last) or "on " .. D.day_month(part.first) end
        return FH.shopping.names(out)
    end
    if #camps == 1 then
        local camp = camps[1]
        local item, new = camp.parts[1], look_into(camp)
        local text = (unsure and "Is this your " .. named(item, env) or there_already(item) .. ": " .. named(item, env)) .. ", " .. days_of(camp) .. (unsure and "?" or ".")
            .. (new.other and " " .. first_up(new.other) .. "." or "") .. (new.news and " New: " .. new.news .. "." or "")
        look.new_is = (new.other or "") .. (new.other and new.news and ", " or "") .. (new.news or "")
        if not unsure and new.does.what == "nothing" then
            look.say("there", text)
            look.out.at = new.does
            look.nothing()
        else
            local taken = look.ask("there", text, { { value = value_of("add", item), label = unsure and "Yes, it is" or (new.other or new.does.what == "move") and "Change it" or "Add to it", chosen = not unsure or nil, does = new.does },
                { value = "new", label = unsure and "No, a new one" or "A new one" } })
            if taken and look.out.does.what == "nothing" then look.out.ticked, look.out.at = false, new.does end
        end
    else
        local items, choices, nothing = {}, {}, true
        for i, camp in ipairs(camps) do items[i] = camp.parts[1] end
        for i, camp in ipairs(camps) do
            local new = look_into(camp)
            choices[i] = { value = value_of("add", items[i], items), label = named(items[i], env), does = new.does,
                tells = (new.other or new.news) and P.name_among(items[i], items, env) .. ": " .. (new.other or "") .. (new.other and new.news and ", " or "") .. (new.news and "new: " .. new.news or "") .. "." or nil }
            if new.does.what ~= "nothing" then nothing = false end
        end
        local both = P.for_each(items, choices, true)
        if both and nothing then
            look.say("there", P.names_of(items, env))
            look.those = items
            look.nothing()
        else
            choices[#choices + 1] = both
            choices[#choices + 1] = { value = "new", label = "No, a new one" }
            local taken = look.ask("there", P.one_of_each(v, items, both) and P.names_of(items, env) or "Is it one of these?", choices)
            if taken and taken.does then
                if look.out.does.what == "nothing" then look.out.ticked = false elseif taken.tells then look.say("becomes", taken.tells) end
            end
        end
    end
    -- (A day that is off in the hub, and of which the letter says nothing, stays off.)
    local gaps = {}
    for _, camp in ipairs(not look.stopped() and look.out.does.what ~= "new" and camps or {}) do
        for i = 2, camp.inside and 0 or #camp.parts do
            for _, day in ipairs(P.days_between(camp.parts[i - 1].last, camp.parts[i].first, today)) do if not off[day] and not contains(gaps, day) then gaps[#gaps + 1] = day end end
        end
    end
    table.sort(gaps)
    if #gaps > 0 then look.say("gaps", "The hub does not have it " .. P.days_text(gaps) .. ", and that stays so.") end
    return true
end

local function trip_days(item, today)
    return item.last and item.last ~= (item.first or item.date) and D.day_month(item.first or item.date) .. " to " .. D.day_month(item.last) or D.short(item.date, today)
end
P.trip_days = trip_days

local function days_text(days, today)
    if #days > 2 and D.diff(days[1], days[#days]) == #days - 1 then return D.short(days[1], today) .. " to " .. D.short(days[#days], today) end
    if #days > 6 then return #days .. " times from " .. D.short(days[1], today) .. " to " .. D.short(days[#days], today) end
    local out = {}
    for i, day in ipairs(days) do out[i] = D.short(day, today) end
    return FH.shopping.names(out)
end

P.days_short = days_text

-- Whether the day on which something stands is the first one of a block of days, and no shift.
local function on_first_day(v, item, env)
    return item.first ~= nil and (item.last or item.first) > item.first and item.date == item.first and not v.shift and not R.shift_of(item.name, nil, env.people)
end

-- Whether an entry of the letter takes place on that day.
function P.is_on(e, day)
    if not e.date or contains(e.not_on or {}, day) then return false end
    local round = e.date
    if e.repeats then
        -- (Of what lasts some days every week the round that has the day.)
        round = nil
        for i = 0, e.ends_on and math.min(D.diff(e.date, e.ends_on), 30) or 0 do
            local first = D.add(day, -i)
            if not round and first >= e.date and D.next_round(e.date, e.repeats, first, nil, e.repeats_until) == first then round = first end
        end
    end
    return round ~= nil and day >= round and day <= (e.ends_on and D.add(round, D.diff(e.date, e.ends_on)) or round)
end

-- "No training from 29 March to 10 April", and it is on Tuesdays and Thursdays: all of that name in these days, each as
-- { item, does }, then the words that name all of it, how many days these are, and, where nothing is surely meant, what may
-- be: one of each name, with its first day.
local function called_off(v, known, env, day, all)
    local out, by, maybe, today = {}, {}, {}, env.today
    local to = v.ends_on and day and v.ends_on > day and D.add(day, math.min(D.diff(day, v.ends_on), R.OFF_MAX)) or nil
    -- ("No training in the holidays, but on Wednesday 31 March at 10:00": what the letter itself puts there is not what it calls
    -- off, also when it is in the hub by now.)
    local function listed(item, on)
        for _, e in ipairs(day and all or {}) do
            local inside = e.n ~= v.n and e.kind == v.kind and not e.out and not e.cancelled and e.date and e.date >= day and (e.ends_on or e.repeats_until or not e.repeats and e.date or "9") <= (to or day)
            if inside and (low(e.title) == low(v.title) or same_name(e, item, env.people)) and P.is_on(e, on) and (not (e.time and item.time) or e.time == item.time) and (to or e.time and not item.repeats) then return true end
        end
        return false
    end
    for i = 0, to and D.diff(day, to) or 0 do
        local on = day and D.add(day, i)
        -- (Only of Tuesdays, where the letter says so.)
        if (not to or on >= today) and not (v.only_every and to and D.next_round(day, v.only_every, on) ~= on) then
            local m = R.match(v, on, known, env)
            -- (She said that the letter is about everyone: the swimming of each.)
            for _, item in ipairs(v.all and #m.all == 0 and m.likely or {}) do if low(item.name) == low(v.title) then m.all[#m.all + 1] = item end end
            for _, list in ipairs({ m.all, m.likely or {} }) do
                for k = #list, 1, -1 do if listed(list[k], on) then maybe.listed = table.remove(list, k) end end
            end
            if m.sure and listed(m.sure, on) then m.sure, maybe.listed = nil, m.sure end
            for _, item in ipairs(m.all) do
                local key = item.carrier .. " " .. U.int(item.id)
                if not by[key] then
                    by[key] = { item = item, days = {} }
                    out[#out + 1] = by[key]
                end
                table.insert(by[key].days, item.repeats and on or item.date)
            end
            for _, item in ipairs(#m.all == 0 and m.likely or {}) do
                local key = to and low(item.name) .. " " .. tostring(item.owner_id) or item
                if not maybe[key] then maybe[#maybe + 1], maybe[key] = item, true end
            end
        end
    end
    -- "Football at 17:00 is off": the one at 18:00 is not.
    local then_on = {}
    for _, one in ipairs(out) do if v.time and one.item.time == v.time then then_on[#then_on + 1] = one end end
    if #then_on > 0 then out = then_on end
    -- And the one at 19:00 is not surely that of 17:00.
    for i = #out, 1, -1 do
        local item = #then_on == 0 and v.time and out[i].item.time and out[i].item or nil
        if item then
            -- (Where the letter has that one as well, it stays.)
            local its = false
            for _, e in ipairs(all or {}) do if e.n ~= v.n and e.kind == v.kind and not e.out and not e.cancelled and e.date == item.date and e.time == item.time and low(e.title) == low(v.title) then its = true end end
            -- (Of a time that lasts longer one of each name and hour stands for the others.)
            local key = to and low(item.name) .. " " .. tostring(item.owner_id) .. " " .. item.time or item
            if its then maybe.its = item elseif not maybe[key] then
                table.insert(maybe, 1, item)
                maybe[key] = true
            end
            table.remove(out, i)
        end
    end
    local names, days, count = {}, {}, 0
    for _, one in ipairs(out) do
        local item, name = one.item, quoted(one.item.name)
        local first, last = item.first or item.date, item.last or item.first or item.date
        one.does = { what = "off", item = ref(item), date = item.date, to = to, only = item.repeats and first or nil }
        for _, other in ipairs(out) do if other.item.name == item.name and other.item.owner_id ~= item.owner_id then name = named({ name = item.name, owner_id = item.owner_id }, env) end end
        if item.repeats and to then
            one.does.days = one.days
        elseif last and last > first then
            -- Some of its days, or all of it (DO.off).
            local a_few = to or not on_first_day(v, item, env)
            local till = to and to > last and last or to or item.date
            one.days, one.first_day = nil, day and not a_few
            name = name .. ", " .. (a_few and (item.date > first or till < last) and (till > item.date and D.day_month(item.date) .. " to " .. D.day_month(till) or D.short(item.date, today)) or trip_days(item, today))
            count = count + 1
        end
        if not days[name] then names[#names + 1], days[name] = name, {} end
        for _, on in ipairs(one.days or {}) do
            if not contains(days[name], on) then table.insert(days[name], on) end
            count = count + 1
        end
    end
    for i, name in ipairs(names) do
        table.sort(days[name])
        names[i] = name .. (#days[name] > 0 and ", " .. days_text(days[name], today) or "")
    end
    return out, table.concat(names, "; "), count, maybe
end

-- "No swimming for Lena", and Theo is there with her: it is off for both, and so is whatever else changes.
local CHANGES = { off = "That takes it off for ", move = "That moves it for ", change = "That changes it for ", series = "That changes it for ", ends = "That ends it for " }
local function for_others(v, does, env)
    local out = {}
    for _, one in ipairs(CHANGES[does.what] and type(v.about) == "table" and { does, unpack(does.also or {}) } or {}) do
        for _, id in ipairs({ one.item.owner_id or 0, unpack(one.item.company or {}) }) do
            local p = H.person_in(env, id)
            if p and H.is_child(env.people, p.id) and not contains(v.about, p.id) and not contains(out, p.short) then out[#out + 1] = p.short end
        end
    end
    return #out > 0 and CHANGES[does.what] .. FH.shopping.names(out) .. " as well." or nil
end

-- What a letter calls off when it is about `all` of these: { does }, with the others in `also`.
local function all_off(all)
    local out = {}
    for _, one in ipairs(all) do if one.item.carrier ~= "trip" then out[#out + 1] = one.does end end
    if #out > 1 then out[1].also = { unpack(out, 2) } end
    return out[1]
end

-- "Holiday care from 29 March to 9 April, not on 5 April", and the hub has it on that day: it is taken off, whatever else
-- the letter says of it.
function P.look_at_days_off(look, known, env, off_days)
    local v, does, all, by, words = look.v, look.out.does, {}, {}, {}
    if v.shift or v.cancelled or look.stopped() or not (does.what == "nothing" or does.what == "add" or does.what == "change" or does.what == "move" and look.camped) then return end
    -- (What it adds may say so already.)
    local said = {}
    for _, one in ipairs({ does, unpack(does.also or {}) }) do for _, day in ipairs((one.fields or {}).not_on or {}) do said[day] = true end end
    for _, day in ipairs(off_days) do
        local m, on_it = said[day] and { all = {}, likely = {} } or R.match(v, day, known, env), {}
        -- (Theo's and Lena's, each its own, and the letter is for all children.)
        for _, item in ipairs(#m.all == 0 and look.those and m.likely or {}) do
            for _, one in ipairs(look.those) do if U.int(one.id) == U.int(item.id) then on_it[#on_it + 1] = item end end
        end
        for _, item in ipairs(day >= env.today and (#on_it > 0 and on_it or m.all) or {}) do
            local one = by[U.int(item.id)]
            if not one and item.carrier == "event" then
                one = { item = item, does = { what = "off", item = ref(item), date = day, days = {} } }
                all[#all + 1], by[U.int(item.id)] = one, one
            end
            if one then
                table.insert(one.does.days, day)
                if words[#words] ~= day then words[#words + 1] = day end
            end
        end
    end
    local off = all_off(all)
    if not off then return end
    local with = off
    if does.what ~= "nothing" then
        with = FH.util.copy(does)
        with.off = off
    end
    look.ask("days", quoted(all[1].item.name) .. " is there " .. P.days_text(words) .. " as well, and the letter leaves " .. (#words > 1 and "these days" or "that day") .. " out.", {
        { value = "off", label = #words > 1 and "Take them off" or "Take it off", chosen = true, does = with }, { value = "leave", label = "Leave it", does = does } })
    if look.out.does == off then look.out.ticked = true end
end

-- "Until 10 February", and the hub has it until the 12th, with a day in between that is off already: its last part ends then.
function P.look_at_last_part(look, known, env)
    local v, does, today = look.v, look.out.does, env.today
    if v.kind ~= "event" or not v.ends_on or v.repeats or v.cancelled or v.shift or v.old_date or look.stopped() or does.what ~= "nothing" and does.what ~= "add" and does.what ~= "change" and does.what ~= "off" and does.what ~= "move" then return end
    -- (Those that it is about: of two children it may be only one.)
    local about, ended = {}, {}
    for _, one in ipairs({ does, look.out.at or {}, unpack(does.also or {}) }) do
        if one.item then about[one.item.id] = true end
        if one.item and (one.set or {}).ends_on then ended[one.item.id] = true end
    end
    for _, item in ipairs(look.those or {}) do about[item.id] = true end
    local ends, goes_on, till, name = {}, {}, nil, nil
    for _, camp in ipairs(look.camps or {}) do
        local its, more = false, P.goes_on_after(camp, v, known, env)
        for _, part in ipairs(camp.parts) do its = its or about[part.id] end
        if its and not camp.inside then
            for _, part in ipairs(#camp.parts > 1 and camp.parts or v.all_there and camp.parts or {}) do
                if part.last > v.ends_on and part.last >= today and not ended[part.id] then
                    ends[#ends + 1] = part.first <= v.ends_on and { what = "change", item = ref(part), set = { ends_on = v.ends_on }, fields = {} } or { what = "off", item = ref(part), date = part.first }
                    till, name = math.max(tonumber((part.last:gsub("%D", ""))), till or 0), part.name
                end
            end
            local before, whole = camp.parts[#camp.parts], true
            for _, part in ipairs(more) do
                -- (What is in another entry of the letter is looked at there.)
                local its_own = false
                for _, e in ipairs(look.all or {}) do
                    if e.n ~= v.n and e.kind == v.kind and not e.out and e.date and e.date <= part.last and (e.ends_on or e.date) >= part.first and low(e.title) == low(v.title) then its_own = true end
                end
                -- (Another week of it, or the next module: that it is not in the letter does not end it. What was left behind a
                -- day that is off is short.)
                if not P.is_cut(before, part) or 2 * D.diff(part.first, part.last) >= D.diff(camp.parts[1].first, before.last) then whole = false end
                before = part
                if not its_own and part.last >= today and v.change and whole then
                    ends[#ends + 1] = { what = "off", item = ref(part), date = part.first }
                    till, name = math.max(tonumber((part.last:gsub("%D", ""))), till or 0), part.name
                elseif not its_own and part.last >= today then goes_on[#goes_on + 1] = part end
            end
        end
    end
    -- ("Now only from 5 to 9 April", and nothing else is new: then it may be what comes after that, or the letter was read before.)
    local open_end = v.change and does.what == "nothing" and #ends == 0 and #goes_on > 0
    for _, part in ipairs(open_end and goes_on or {}) do
        ends[#ends + 1] = { what = "off", item = ref(part), date = part.first }
        till, name = math.max(tonumber((part.last:gsub("%D", ""))), till or 0), part.name
    end
    for _, part in ipairs(open_end and {} or goes_on) do look.say("stays", P.name_among(part, goes_on, env) .. ", " .. P.its_days({ date = part.first, ends_on = part.last }) .. ", stays as it is.", true) end
    -- "Now from 6 to 9 April", and it was there in the week before, too: that may be another week, or not any more.
    for _, camp in ipairs(look.camps or {}) do
        local before = P.goes_on_after(camp, v, known, env, true)
        local first, all = before[#before], {}
        for _, part in ipairs(first and about[camp.parts[1].id] and before or {}) do
            local its_own = false
            for _, e in ipairs(look.all or {}) do
                if e.n ~= v.n and e.kind == v.kind and not e.out and e.date and e.date <= part.last and (e.ends_on or e.date) >= part.first and low(e.title) == low(v.title) then its_own = true end
            end
            if not its_own and part.first >= today then all[#all + 1] = { what = "off", item = ref(part), date = part.first } end
        end
        if #all > 0 and not v.change then look.say("stays", quoted(first.name) .. ", " .. P.its_days({ date = first.first, ends_on = before[1].last }) .. ", stays as it is.", true)
        elseif #all > 0 and #ends == 0 then
            local with = all[1]
            if does.what == "nothing" then with.also = { unpack(all, 2) } else
                with = FH.util.copy(does)
                with.also = { unpack(does.also or {}) }
                for _, one in ipairs(all) do with.also[#with.also + 1] = one end
            end
            look.ask("before", quoted(first.name) .. " is there from " .. D.day_month(first.first) .. " on, and the letter begins on " .. D.day_month(v.date) .. ".", {
                { value = "stays", label = "It stays", chosen = true, does = does }, { value = "off", label = "Take off what is before that", does = with } })
            if look.out.does == with then look.out.ticked = true end
        end
    end
    if #ends == 0 then return end
    till = tostring(till):gsub("^(%d%d%d%d)(%d%d)(%d%d)$", "%1-%2-%3")
    -- (One that ends sooner comes before what is off.)
    table.sort(ends, function(a, b) return a.what < b.what end)
    local first = ends[1]
    if does.what == "nothing" or does.what == "off" and first.what == "change" then
        first.off = does.what == "off" and does or nil
        first.also = { unpack(ends, 2) }
    else
        first = FH.util.copy(does)
        first.also = { unpack(does.also or {}) }
        for _, one in ipairs(ends) do first.also[#first.also + 1] = one end
    end
    look.ask("last", quoted(name) .. " is there until " .. D.day_month(till) .. ", and the letter ends on " .. D.day_month(v.ends_on) .. ".", {
        { value = "end", label = "End it then", chosen = not open_end and (v.all_there or v.change or not (v.bring or v.details)) and true or nil, does = first }, { value = "leave", label = "Leave it", chosen = open_end or nil, does = does } })
    if look.out.does == first then look.out.ticked = true end
end

-- A letter about two children, and the hub has it for one of them: she is told, and may add it for the other one.
function P.look_at_who_has_it(look, env)
    local v, does, has, left, any = look.v, look.out.does, {}, {}, {}
    if v.kind ~= "event" or v.shift or v.cancelled or v.old_date or look.stopped() or does.what == "new" or does.what == "yours" or type(v.about) ~= "table" or #v.about < 2 then return end
    local items = { unpack(look.those or {}) }
    items[#items + 1] = does.item or look.out.at and look.out.at.item or nil
    for _, one in ipairs(does.also or {}) do items[#items + 1] = one.item end
    for _, item in ipairs(items) do
        local ids, child = { item.owner_id or 0, unpack(item.company or {}) }, false
        for _, p in ipairs(FH.capture.all_mentioned(item.name or "", env.people)) do ids[#ids + 1] = p.id end
        for _, id in ipairs(ids) do if contains(v.about, id) then has[id], child = true, true end end
        -- (Without a name on it, or with that of who goes there, it is for all of them.)
        if not child then return end
    end
    for _, id in ipairs(v.about) do
        local p = H.person_in(env, id)
        if p then table.insert(has[id] and any or left, p) end
    end
    -- (Lena has one of her own, at another hour: that is no one that is missing.)
    for i = #left, 1, -1 do
        local own = nil
        for _, item in ipairs({ unpack(v.date and look.known.on[v.date] or {}) }) do own = own or item.owner_id == left[i].id and P.same_name(v, item, env.people) and item or nil end
        for _, item in ipairs(look.known.series) do own = own or v.repeats and item.owner_id == left[i].id and P.same_name(v, item, env.people) and item or nil end
        if own then
            local told = not v.time or own.time == v.time
            for _, note in ipairs(look.out.notices) do if note.key == "stays" and note.text:find(left[i].short, 1, true) then told = true end end
            if not told then look.say("stays", named(own, env) .. ", stays as it is.", true) end
            table.remove(left, i)
        end
    end
    if #any == 0 or #left == 0 then return end
    local function names(list) for i, p in ipairs(list) do list[i] = p.short end return FH.shopping.names(list) end
    local about = {}
    for i, p in ipairs(left) do about[i] = p.id end
    local missing = names(left)
    local text = "In the hub it is for " .. names(any) .. " only, and the letter is for " .. missing .. " as well."
    if does.what ~= "nothing" then return look.say("who_has_it", text) end
    look.ask("who_has_it", text, { { value = "add", label = "Add it for " .. missing, set = { about = about }, does = { what = "new" } }, { value = "leave", label = "Leave it", chosen = true, does = does } })
    look.out.ticked = look.out.does.what == "new"
end

-- What moves something of the hub to the day of the letter, as it is by then. `till`: of a camp in parts, the end of the last.
function P.move_of(look, item, known, env)
    local v, today = look.v, env.today
    local only = item.repeats and (item.first or item.date) or nil
    local new = compare(v, item, today)
    new.set.ends_on, new.fields.ends_on = nil, nil
    local last, off_days = v.ends_on, P.from_day(P.days_off(v), today)
    -- A camp that begins sooner: where it was cut, its first part does, and the others stay.
    if not v.old_date and #off_days > 0 and item.last and item.last < v.ends_on and #R.match(v, v.ends_on, known, env).all > 0 then
        last = item.last
        off_days = {}
        for _, one in ipairs(P.days_off(v)) do if one >= today and one <= last then off_days[#off_days + 1] = one end end
    end
    if not v.old_date and #off_days > 0 then
        new.fields.not_on = off_days
        new.news = (new.news and new.news .. ", " or "") .. "not " .. P.days_text(off_days)
    end
    local out = { what = "move", item = ref(item), from = item.first or item.date, to = v.date, ends_on = last, set = new.set, fields = new.fields, news = new.news, only = only }
    -- (Where a day of it is off it is there in parts: the first one moves as if it were all of it, and the others go.)
    -- (A to-do may have no day.)
    local first = item.first or item.date or ""
    local block = (item.last or first) > first or v.ends_on ~= nil and v.ends_on > v.date
    -- (Not where it only begins sooner: that is about the first of them.)
    local rest = item.carrier == "event" and block and not only and not v.shift and first == item.date and (v.old_date or v.date > first or v.ends_on and v.ends_on < first) and P.rest_of(item, v, known, env, look.all) or {}
    if #rest > 0 then
        out.till = rest[#rest].last
        out.ends_on, out.also = out.ends_on or D.add(v.date, D.diff(first, out.till)), {}
        for i, part in ipairs(rest) do out.also[i] = { what = "off", item = ref(part), date = part.first } end
    end
    return out
end

-- Called off, or moved from a day that is known: what stood there. `verb` is "off" or "move".
local function look_for_old(look, known, env, day, verb)
    local v, today = look.v, env.today
    local m, off, all, words, times, maybe = R.match(v, day, known, env), verb == "off", {}, nil, 0, {}
    if off then all, words, times, maybe = called_off(v, known, env, day, look.all) end
    local on = v.date and D.short(v.date, today) or ""
    local function does(item)
        if item.carrier == "trip" then return { what = "yours", item = ref(item) } end
        local only = item.repeats and (item.first or item.date) or nil
        if off then return { what = "off", item = ref(item), date = item.date, to = v.ends_on, only = only } end
        return P.move_of(look, item, known, env)
    end
    -- "The camp of 1 February is off", which goes on until the 5th: all of it, or only that day? What to do for only that day,
    -- as called_off gives it; nil when there is nothing to ask. Where the letter has another of its days as well, it is about
    -- the days, and the second value is true.
    local function only_that_day(those)
        local out, asks, a_day = {}, false, false
        for i, one in ipairs(those) do
            local item = one.item
            out[i] = { item = item, does = FH.util.copy(one.does) }
            out[i].does.also = nil
            if one.first_day then
                asks, out[i].does.days = true, { item.date }
                for _, e in ipairs(look.all or {}) do
                    -- (Or all of it, and then it does take place.)
                    if e.n ~= v.n and e.kind == v.kind and not e.out and e.date and e.date <= (e.cancelled and item.last or item.date) and (e.ends_on or e.date) > item.date and low(e.title) == low(v.title) then a_day = true end
                end
            end
        end
        return asks and all_off(out) or nil, a_day
    end
    -- A Trip has bookings and what is skipped at home hanging on it. That is hers to change.
    local function yours(item)
        look.say("trip", quoted(item.name) .. ", " .. trip_days(item, today) .. (off and ", is called off." or ", moves to " .. on .. "."))
        look.out.notices[#look.out.notices].link = { label = "Open the trip", url = ref(item).url }
        look.nothing({ what = "yours", item = ref(item) })
        look.out.yours = true
        return true
    end
    if off then
        local trip, what = nil, all_off(all)
        for _, one in ipairs(all) do if one.item.carrier == "trip" then trip = trip or one.item end end
        if trip and not what then return yours(trip) end
        if what then
            if trip then look.say("trip", quoted(trip.name) .. " is a trip: take that off there.") end
            local text, choices = "Called off: " .. words .. ".", { { value = value_of("off", all[1].item), label = times > 1 and "Take them off" or "Take it off", chosen = true, does = what }, { value = "leave", label = "Leave it", does = { what = "nothing" } } }
            local only, a_day = only_that_day(all)
            if a_day then
                local names = {}
                for i, one in ipairs(all) do names[i] = #all > 1 and named(one.item, env) or quoted(one.item.name) end
                text, choices[1].does = "Called off: " .. FH.shopping.names(names) .. ", " .. D.short(day, today) .. ".", only
            elseif only then
                text = #all == 1 and quoted(all[1].item.name) .. " is from " .. trip_days(all[1].item, today) .. ". Is all of it called off?" or words .. ". Is all of that called off?"
                choices[1].label, choices[1].chosen = #all == 1 and "All of it" or "All of that", nil
                table.insert(choices, 2, { value = "day", label = "Only " .. D.short(day, today), does = only })
            end
            look.ask("old", text, choices)
            if look.out.does.what == "nothing" then look.out.ticked = false end
            for i, item in ipairs(maybe) do if i <= 3 then look.say("stays", named(item, env) .. ", stays as it is.", true) end end
            return true
        end
        -- (What was on a day that is over is not called off any more.)
        m.sure = nil
        if #maybe > 0 then m.likely = maybe end
        if maybe.listed and v.time and maybe.listed.time and maybe.listed.time ~= v.time then maybe.its = maybe.its or maybe.listed end
        if #maybe == 0 and maybe.listed and not maybe.its then
            look.say("nothing_there", "Called off; the hub has only what this letter puts there.")
            look.nothing()
            return true
        end
        if #maybe == 0 and maybe.its then
            look.say("nothing_there", "Called off at " .. v.time .. "; the hub has only the one at " .. maybe.its.time .. ", which is in this letter as well.")
            look.nothing()
            return true
        end
    end
    if m.sure and m.sure.carrier == "trip" then return yours(m.sure) end
    if m.sure then
        local item = m.sure
        local what = does(item)
        -- (One day in the middle of a camp is not all of it.)
        local inside = item.first and item.date > item.first
        if what.till then
            item = FH.util.copy(item)
            item.first, item.last = item.first or item.date, what.till
        end
        local block = item.first and item.last and item.last > item.first and D.diff(item.first, item.last) or nil
        local whole = inside or block or what.ends_on and what.ends_on > v.date
        -- "Moved from 3 to 8 January", and the hub's is for the 18th: it may be another one.
        local other_day = item.carrier == "todo" and not item.repeats and item.date ~= nil and item.date ~= day
        local move = { value = value_of("move", item), label = "Move it", chosen = not inside and not other_day or nil, does = what }
        -- "Tuesday's choir is on the 23rd", which is a Tuesday as well, or Jonas has written it there and left the old one:
        -- there it is, and only the first one is off. "Tuesday's is on Thursday", where there is one anyway, may be both.
        local there = not whole and v.date and R.match(v, v.date, known, env).sure
        if there and there.date == v.date and (not v.time or v.time == there.time) then
            look.there = there
            local other, off_it, new = U.int(there.id) ~= U.int(item.id), { what = "off", item = ref(item), date = item.date, only = item.repeats and (item.first or item.date) or nil }, compare(v, there, today)
            -- What else the letter says goes with the one that is there.
            local more = add_to(v, there, new)
            local both = more.what ~= "nothing" and FH.util.copy(more) or off_it
            if both ~= off_it then both.off = off_it end
            local choices = { { value = value_of("off", item), label = "Take it off", chosen = not (other and there.repeats) or v.time ~= nil, does = both } }
            if other then
                move.label, move.chosen = "Move it there too", nil
                choices[2] = move
            end
            choices[#choices + 1] = { value = "leave", label = "Leave it", does = more }
            look.ask("old", quoted(there.name) .. " is on " .. on .. (there.repeats and " anyway" or " already") .. (there.time and ", at " .. there.time or "") .. "." .. (new.other and " " .. first_up(new.other) .. "." or "") .. (new.news and " New: " .. new.news .. "." or "") .. " What about " .. D.short(item.date, today) .. "?", choices)
            if look.out.does.what == "nothing" then look.out.ticked = false end
            return true
        end
        local taken = look.ask("old", "Moves " .. quoted(item.name) .. ", " .. (whole and trip_days(item, today) or item.date and D.short(item.date, today) or "without a day") .. ", to " .. (whole and trip_days({ date = v.date, last = what.ends_on or block and D.add(v.date, block) }, today) or on) .. (what.set.time and ", " .. what.set.time or "") .. (what.set.location and ", " .. what.set.location or "") .. "." .. (what.news and " New: " .. what.news .. "." or "") .. (other_day and " Is it that one?" or ""),
            { move, { value = "new", label = other_day and "No, a new one" or "Keep both" } })
        -- (A job that is another one is new, whatever its day.)
        return not taken or taken.value ~= "new" or item.carrier == "todo"
    end
    -- (What the letter itself has under that name is not what it calls off here: the match in place of the training.)
    for i = #m.others, 1, -1 do if (known.named or {})[low(m.others[i].name)] and low(m.others[i].name) ~= low(v.title) then table.remove(m.others, i) end end
    local found, sure_of = m.likely, #m.likely > 0
    if not sure_of then found = m.others end
    if #found > 0 then
        local names, choices, said, days_only = {}, {}, nil, {}
        for i, item in ipairs(found) do
            if i <= 6 then
                names[i] = quoted(item.name)
                for k, other in ipairs(found) do
                    if k ~= i and other.name == item.name then names[i] = other.owner_id ~= item.owner_id and named(item, env) or other.time ~= item.time and item.time and quoted(item.name) .. " " .. item.time or names[i] end
                end
                if off and day and not v.ends_on and on_first_day(v, item, env) then
                    names[i], said = names[i] .. ", " .. trip_days(item, today), named(item, env) .. ", " .. trip_days(item, today)
                    days_only[i] = { only_that_day({ { item = item, does = does(item), first_day = true } }) }
                end
                choices[i] = { value = value_of(verb, item, found), label = #found == 1 and (off and "Take it off" or "Move it") or named(item, env), does = does(item) }
                -- "Football training" is off for two weeks, and the hub has "Football" on two weekdays: that is all of it.
                if off and sure_of and v.ends_on and item.carrier ~= "trip" then
                    local as_there = FH.util.copy(v)
                    as_there.title, as_there.said = item.name, nil
                    local each, name, days = called_off(as_there, known, env, day)
                    -- (None at that hour: those at the one that it has.)
                    if #each == 0 and v.time then
                        as_there.time = item.time
                        each, name, days = called_off(as_there, known, env, day)
                    end
                    local what = all_off(each)
                    if what then
                        choices[i].does, said = what, name
                        choices[i].label = #found > 1 and name or days > 1 and "Take them off" or "Take it off"
                    end
                end
            end
        end
        for i = #choices, 1, -1 do
            local one, whose = days_only[i], #found > 1 and named(found[i], env) .. ", " or nil
            if one and one[2] then choices[i].does = one[1]
            elseif one then
                choices[i].label = whose and whose .. "all of it" or "All of it"
                table.insert(choices, i + 1, { value = value_of("day", found[i], found), label = whose and whose .. "only " .. D.short(day, today) or "Only " .. D.short(day, today), does = one[1] })
            end
        end
        -- (The swimming of two children, and nobody's name on the letter: it may be off for both.)
        choices[#choices + 1] = P.for_each(found, choices, not off)
        choices[#choices + 1] = { value = "neither", label = #found == 1 and (off and "No" or "No, a new one") or "Neither" }
        local text
        if #found == 1 and sure_of then
            text = "Is it " .. (said or named(found[1], env)) .. ", that " .. (off and "is called off?" or "moves to " .. on .. "?")
        else
            text = (#maybe > 0 and v.ends_on and "In that time" or "On " .. D.short(day, today)) .. " the hub has " .. FH.shopping.names(names) .. ". Is it " .. (#found == 1 and "this one?" or "one of them?")
        end
        local taken = look.ask("old", text, choices)
        if not taken then return true end
        if taken.value ~= "neither" then
            if taken.does.what == "yours" then
                for _, item in ipairs(found) do if U.int(item.id) == U.int(taken.does.item.id) then return yours(item) end end
            end
            return true
        end
    end
    if off then
        look.say("nothing_there", "Called off; the hub " .. (day and "has nothing on that day." or "does not have it."))
        look.nothing()
        return true
    end
    look.say("nothing_there", "Moved from " .. D.short(day, today) .. "; the hub has nothing on that day.")
    return false
end

-- What takes a series off on the days of an entry, how that is said, and how many days these are; nil where it is not there then.
function P.all_repeat(all)
    for _, one in ipairs(all) do if not one.item.repeats then return false end end
    return #all > 0
end
function P.off_then(v, item, known, env, all)
    local as_there = FH.util.copy(v)
    as_there.title, as_there.said, as_there.no_school, as_there.cancelled = item.name, nil, nil, true
    if (item.owner_id or 0) ~= 0 then as_there.about = { item.owner_id } end
    local each, its, days = called_off(as_there, known, env, v.date, all)
    if not P.all_repeat(each) then return nil end
    return all_off(each), its, days
end

-- "Day care closed", 15 February, or "Day care" and no school: what the hub has under that name on these days is off then, and
-- that is more use than an entry beside it. (Where the letter says "called off" itself, see look_for_old.) True when it is
-- settled, or a question.
function P.look_at_closed(look, known, env)
    local v, today = look.v, env.today
    if v.kind ~= "event" or v.shift or v.away or v.cancelled or v.old_date or v.repeats or not v.date or v.time or v.time_to or v.change == "for_good" then return false end
    local name, bare = P.closed_name(v), tostring(v.title):gsub("%s*%b()", "")
    if not name and not v.no_school or bare == "" or FH.away.no_school_on(bare) == "school" then return false end
    local as_off = FH.util.copy(v)
    as_off.title, as_off.said, as_off.no_school, as_off.cancelled = name or bare, nil, nil, true
    local all, words, times, maybe = called_off(as_off, known, env, v.date, look.all)
    local function settled(taken)
        look.not_it = taken ~= nil and taken.value == "new" or nil
        return not look.not_it
    end
    if P.all_repeat(all) then
        return settled(look.ask("old", "Called off: " .. words .. ".", { { value = value_of("off", all[1].item), label = times > 1 and "Take them off" or "Take it off", chosen = true, does = all_off(all) }, { value = "new", label = "No, a new one" } }))
    end
    if #all > 0 then return false end
    -- Under another name: she says so.
    local choices, said = {}, nil
    for _, item in ipairs(maybe) do
        if item.repeats and #choices < 6 then
            local off, its, days = P.off_then(as_off, item, known, env, look.all)
            if off then
                said = its
                choices[#choices + 1] = { value = value_of("off", item, maybe), label = days > 1 and "Take them off" or "Take it off", name = its, does = off }
            end
        end
    end
    if #choices > 0 then
        for _, one in ipairs(#choices > 1 and choices or {}) do one.label = one.name end
        choices[#choices + 1] = { value = "new", label = "No, a new one" }
        return settled(look.ask("old", #choices == 2 and "Is it " .. said .. ", that is off then?" or "Which of these is off then?", choices))
    end
    -- It was taken off before, when the other parent read it.
    for _, item in ipairs(known.series or {}) do
        local same = P.same_name(as_off, item, env.people)
        if item.repeats and P.whose_is(item, v, env) ~= "other" and (same or R.shares(as_off.title, item.name, env.people)) then
            local on = P.next_of(item, v.date, true)
            if on and on <= (v.ends_on or v.date) and P.next_of(item, v.date) ~= on then
                local text = quoted(item.name) .. " is off already, " .. D.short(on, today) .. "."
                if same then
                    look.say("there", text)
                    look.nothing()
                    return true
                end
                local taken = look.ask("old", text .. " Is that it?", { { value = "that", label = "Yes, it is", does = { what = "nothing" } }, { value = "new", label = "No, a new one" } })
                if taken and taken.value == "that" then look.out.ticked = false end
                return settled(taken)
            end
        end
    end
    return false
end

-- A new date or time, and nobody says for what. True when it is settled, or is a question. With `others` on that day they
-- are asked about next.
local function look_for_coming(look, known, env, others)
    local v = look.v
    local found = P.coming(v, known, env)
    -- ("On Monday 8 March": of what comes every Thursday that is about the one of that week, and not about the next one.)
    for i, item in ipairs(v.date and found or {}) do
        local near = nil
        for _, series in ipairs(item.repeats and item.carrier == "event" and (item.last or item.date) == item.date and known.series or {}) do
            local at = U.int(series.id) == U.int(item.id) and P.round_near(series, v.date) or nil
            if at and at >= env.today and at ~= v.date and (not near or math.abs(D.diff(at, v.date)) < math.abs(D.diff(near, v.date))) then near = at end
        end
        if near and near ~= item.date then
            found[i] = FH.util.copy(item)
            found[i].date, found[i].first = near, item.first and near
        end
    end
    -- (What the letter calls off itself is not what this takes the place of: then it is one more.)
    local off = nil
    for i = #found, 1, -1 do
        for _, e in ipairs(v.kind == "event" and found[i].repeats and look.all or {}) do
            if found[i] and e.n ~= v.n and e.kind == v.kind and e.cancelled and not e.out and e.on ~= false and e.date and e.date <= found[i].date and (e.ends_on or e.date) >= found[i].date and P.same_name(e, found[i], env.people) then off = table.remove(found, i) end
        end
    end
    if off and #found == 0 then
        look.say("one_more", quoted(off.name) .. (off.time and " " .. off.time or "") .. " is called off in this letter. This is a new one.")
        return true
    end
    if #found == 0 then
        if not others then look.say("nothing_there", "This changes something, and the hub does not know what. Save adds it as it stands here.") end
        return false
    end
    -- (Those of that very name first: only a few of them are offered.)
    local first, rest = {}, {}
    for _, item in ipairs(found) do table.insert(P.same_name(v, item, env.people) and first or rest, item) end
    for _, item in ipairs(rest) do first[#first + 1] = item end
    found = first
    local choices, does, part = {}, {}, {}
    for _, item in ipairs(found) do
        does[item] = P.move_of(look, item, known, env)
        for _, one in ipairs(does[item].also or {}) do part[U.int(one.item.id)] = true end
    end
    -- (The later parts of a camp go with the first.)
    for i = #found, 1, -1 do if found[i].carrier == "event" and part[U.int(found[i].id)] then table.remove(found, i) end end
    local function to_its_end(item) return named(item, env, true) .. (does[item].till and ", until " .. D.day_month(does[item].till) or "") end
    for i, item in ipairs(found) do
        if i <= 5 then
            choices[i] = { value = value_of("move", item, found), label = #found == 1 and "Move it" or to_its_end(item), does = does[item] }
        end
    end
    -- (The sports day of two children, there once for each of them.)
    local one_day = true
    for _, item in ipairs(found) do if item.date ~= found[1].date or item.time ~= found[1].time then one_day = false end end
    choices[#choices + 1] = one_day and P.for_each(found, choices, true) or nil
    choices[#choices + 1] = { value = "new", label = "No, a new one" }
    -- ("The evening is cancelled. New date: 28 January", in two entries: that is the one.)
    for _, e in ipairs(#found == 1 and P.same_name(v, found[1], env.people) and look.all or {}) do if P.has_new_day(e, v) then choices[1].chosen = true end end
    local taken = look.ask("old", #found == 1 and "Does this take the place of " .. to_its_end(found[1]) .. "?" or "Does this take the place of one of these?", choices)
    return not taken or taken.value ~= "new"
end

-- Whether a series only begins weeks after a day: then a letter that has it from that day on does not tell of this one.
function P.begins_later(item, day)
    local first = (item.parts or { item })[1]
    return D.diff(day, first.date) >= (({ weekly = 7, daily = 7, weekdays = 7, biweekly = 14 })[first.repeats or ""] or 28)
end

local function rhythm(repeats, day, time) return (H.repeats_label(repeats, day) or "again and again") .. (time and " " .. time or "") end
local function rhythm_of(item) return every(item) .. (item.time and " " .. item.time or "") end

-- "From 1 February in hall 2", of what is every Tuesday: 1 February is a Monday, and it is about the Tuesday after that. When
-- the letter names a weekday, or she has chosen the day, it is meant. A day that is called off anyway is no first one. True
-- when nothing but the day is new: then it is for her to say whether that is another weekday.
local function on_a_round(v, found)
    local round, part, item, open_day = nil, nil, nil, nil
    for _, one in ipairs(found) do
        if (one.same_name or v.change and #found == 1) and not (not v.change and P.begins_later(one, v.date)) then
            local at, its = P.next_of(one, v.date, true)
            local takes_place = P.next_of(one, v.date)
            if at and (not round or at < round) then round, part, item = at, its, one end
            if takes_place and (not open_day or takes_place < open_day) then open_day = takes_place end
        end
    end
    if not round then return nil end
    local only_a_day = round ~= v.date and not v.weekday and not v.hers.date and (not v.repeats or v.repeats == part.repeats) and (v.change or not v.time or v.time == part.time)
    local news = v.time_to or v.location or v.bring or v.details or v.repeats_until
    for _, one in ipairs(v.time and item.parts or {}) do news = news or one.time ~= v.time end
    -- (Thursday's stays Thursday's when the first one is off, and Friday's is none of it.)
    if round == v.date and (v.weekday or v.time) then open_day = P.next_of(item, v.date) end
    v.since = v.since or v.date
    if round == v.date or only_a_day and news then
        local length = v.ends_on and D.diff(v.date, v.ends_on)
        v.date = open_day or v.date
        if length then v.ends_on = D.add(v.date, length) end
    end
    return only_a_day and not news
end

local function several(n) return n == 2 and "Both" or "All of them" end

-- Theo's and Lena's swimming, both every Tuesday at 15:00, are two entries and one course: those of `items` that are the same
-- as that one, each for somebody else, with itself first.
function P.twins(item, items)
    local out, seen = { item }, { [item.owner_id or 0] = true }
    for _, one in ipairs(item.owner_id and item.carrier == "event" and items or {}) do
        if one ~= item and one.carrier == "event" and one.owner_id and not seen[one.owner_id] and one.same_name == item.same_name and low(one.name) == low(item.name)
            and rhythm(one.repeats, one.date, one.time) == rhythm(item.repeats, item.date, item.time) and P.next_of(one, item.date > one.date and item.date or one.date, true) == P.next_of(item, item.date > one.date and item.date or one.date, true) then
            seen[one.owner_id] = true
            out[#out + 1] = one
        end
    end
    return out
end
function P.their_names(items, env)
    local names = {}
    for i, item in ipairs(items) do names[i] = (H.person_in(env, item.owner_id) or {}).short or "?" end
    return FH.shopping.names(names)
end

-- "And not on 9 February": the days on which none of `found` takes place, as { does } to take them off, and in words. `but`
-- is a day of which something else is said.
local function days_not_on(v, found, env, but)
    local all, words = {}, {}
    for _, item in ipairs(found) do
        for _, part in ipairs(item.parts) do
            local days = {}
            for _, day in ipairs(v.not_on or {}) do
                if day >= env.today and day ~= but and P.takes_place(part, day) then
                    days[#days + 1] = day
                    if not contains(words, D.day_month(day)) then words[#words + 1] = D.day_month(day) end
                end
            end
            if #days > 0 then all[#all + 1] = { item = part, does = { what = "off", item = ref(part), date = days[1], only = days[1], days = days } } end
        end
    end
    return all_off(all), #words > 0 and "not on " .. FH.shopping.names(words) or nil
end

-- What comes again and again ends on a day. `which`: the letter names a weekday or a time, and so means one of them.
-- `doubt`: it may as well mean that it is like that until then, and something else after it.
-- `days`: the weekdays, where it is about all of `found`.
local function it_ends(look, env, found, ends, which, doubt, days)
    local v, choices, going_on, others, named_so, alike, never = look.v, {}, {}, {}, true, true, false
    -- (One that was changed from some day on, and was there before that in another way, ends then.)
    local function was_before(item)
        for _, one in ipairs(A.later_parts(item.carrier, (A.stored_as(item.carrier)), item.row, "1900-01-01", env)) do
            local since = (one.meta.repeats or "") ~= "" and (day_of(one.meta.due) or day_of(one.meta.date))
            if since and since <= ends then return true end
        end
        return false
    end
    -- Where one ends on that day already, another that only begins after it is what came next.
    local begun, over = {}, false
    for _, item in ipairs(found) do
        local last = item.parts[#item.parts]
        over = over or P.same_end(last, last.until_day, ends)
        if item.parts[1].date <= ends or was_before(item.parts[1]) then begun[#begun + 1] = item end
    end
    if over then found = begun end
    local off, off_words = days_not_on(v, found, env)
    for i, item in ipairs(found) do
        local part, last = item, item.parts[#item.parts]
        for _, one in ipairs(item.parts) do if one.date <= ends then part = one end end
        choices[i] = { value = value_of("ends", item, found), label = #found == 1 and "End it then" or P.name_among(item, found, env) .. ", " .. rhythm_of(item), chosen = #found == 1 and item.same_name and not item.grown and not doubt or nil, does = { what = "ends", item = ref(part), on = ends, off = days_not_on(v, { item }, env), fields = compare({ title = v.title, details = v.details, bring = v.bring }, part, env.today).fields } }
        if P.same_end(last, last.until_day, ends) then others.there = item
        elseif not last.until_day or last.until_day > ends then going_on[#going_on + 1] = choices[i]
        else others[#others + 1] = choices[i] end
        if not item.same_name or item.grown then named_so = false end
        if low(item.name) ~= low(found[1].name) then alike = false end
        if #found == 1 and item.parts[1].date > ends and not was_before(item.parts[1]) then never, choices[i].label = true, "Take it off" end
    end
    local sure = named_so and not doubt or nil
    -- It is about those that go on for longer. When there is none, it goes on longer than the hub knows, unless one ends then.
    local each = (#going_on > 0 or others.there) and going_on or others
    if #each == 0 then
        look.say("series", #found == 0 and "It ends on " .. D.day_month(ends) .. "; the hub does not have it." or there_already(others.there) .. ": " .. quoted(others.there.name) .. " ends on " .. D.day_month(ends) .. ".")
        look.nothing()
        if off then
            look.ask("old", "New: " .. off_words .. ".", { { value = value_of("off", others.there), label = "Take it off", chosen = true, does = off }, { value = "leave", label = "Leave it", does = { what = "nothing" } } })
            look.out.ticked = look.out.does.what ~= "nothing"
        end
        return true
    end
    if #found > 1 and alike and not which then
        if #each == 1 then each[1].chosen = sure
        else
            local first = FH.util.copy(each[1].does)
            first.also = {}
            for i = 2, #each do first.also[i - 1] = each[i].does end
            if days then choices = {} end
            table.insert(choices, 1, { value = "all", label = days and "End it then" or several(#each), chosen = sure, does = first })
        end
    elseif #found > 1 and #each > 1 then
        -- ("Tuesday's swimming" is Theo's and Lena's.)
        local group, first = {}, nil
        for _, item in ipairs(found) do if #group < 2 then group = P.twins(item, found) end end
        for i, item in ipairs(#group > 1 and found or {}) do
            if contains(group, item) and contains(each, choices[i]) then
                if first then first.also[#first.also + 1] = choices[i].does else
                    first = FH.util.copy(choices[i].does)
                    first.also = {}
                end
            end
        end
        if first and #first.also > 0 then
            local all_of = #group == #found
            table.insert(choices, 1, { value = "all", label = all_of and several(#group) or P.their_names(group, env) .. ", " .. rhythm_of(group[1]), chosen = all_of and sure or nil, does = first })
        end
    end
    if look.either then
        for _, c in ipairs(choices) do c.chosen, c.label = nil, "From then on" end
        choices[#choices + 1] = look.either
    end
    if not look.either then choices[#choices + 1] = { value = "leave", label = "Leave it", does = off or { what = "nothing" } } end
    local name = days and P.name_of_all(found, env) or #found == 1 and P.name_among(found[1], found, env) or first_up(v.title)
    if days then name = name .. ", " .. days .. "," end
    local text = doubt and name .. " is like that already" .. (off_words and ", but " .. off_words or "") .. ". Does it end on " .. D.day_month(ends) .. "?"
        or never and name .. (v.kind == "todo" and " is over." or " does not take place at all.")
        or name .. " ends on " .. D.day_month(ends) .. (off_words and ", and is " .. off_words or "") .. "." .. (#found > 1 and not days and " Which one is it?" or "")
    if look.either then text = P.name_among(found[1], found, env) .. ", " .. days .. ", is off. Only on " .. D.short(v.date, env.today) .. ", or from then on?" end
    look.ask("series", text, choices)
    if look.out.does.what == "nothing" then look.out.ticked = false end
    return true
end

-- Whether an entry is on the weekday of a series, also when that comes every other week and it is the week between.
local WEEKS = { weekly = 7, biweekly = 14 }
local function on_its_weekday(item, e)
    local at, part = P.next_of(item, e.date, true)
    return at == e.date or part ~= nil and WEEKS[part.repeats] ~= nil and WEEKS[e.repeats or part.repeats] ~= nil and D.weekday_name(part.date) == D.weekday_name(e.date)
end
-- Two that begin side by side are both there from then on, and neither takes the place of the other.
local function side_by_side(a, b)
    return math.abs(D.diff(a.date, b.date)) < (WEEKS[a.repeats] or 28)
end

-- What else of that name the letter has again and again.
local function listed_with(v, all, item, env)
    local out = {}
    for _, e in ipairs(all or {}) do
        if e.n ~= v.n and e.kind == v.kind and e.date and e.repeats and not e.cancelled and not e.out and not (e.repeats_until and e.repeats_until < v.date)
            and (low(e.title) == low(v.title) or same_name(e, item, env.people)) and P.whose_is(item, e, env) ~= "other" then out[#out + 1] = e end
    end
    return out
end

-- "New times: Tuesdays 16:30 and Thursdays 18:00", with Tuesday in the hub: that one is what the first of the two is about,
-- and Thursday is new, whether the letter calls it a change or not. Returns those that are left for this entry.
local function not_of_others(v, found, all, env)
    if v.old_date or not (v.weekday or v.hers.date or v.repeats and v.time) then return found end
    local out = {}
    for _, item in ipairs(found) do
        local taken = false
        for _, e in ipairs(listed_with(v, all, item, env)) do
            local nearer = not on_its_weekday(item, v) or e.time and v.time and e.time == item.time and v.time ~= item.time
            if nearer and on_its_weekday(item, e) and (not v.change or side_by_side(e, v)) then taken = true end
        end
        if not taken then out[#out + 1] = item
        elseif v.change == "for_good" then v.repeats = v.repeats or item.repeats end
    end
    return out
end

-- What comes every week: the same one, one that changes for good, one that ends, or one more. True when it is settled.
local function look_for_series(look, known, env, all)
    local v, today = look.v, env.today
    if P.look_at_weekdays(look, known, env, all) then return true end
    local found = look.only or P.series_of(v, known, env)
    -- "The party is off for good", and that is no series: it is called off like any other.
    if v.cancelled then
        local exact, there = false, v.date and R.match(v, v.date, known, env).sure or nil
        for _, item in ipairs(found) do exact = exact or item.same_name end
        if #found == 0 or not exact and there and not there.repeats then return false end
    end
    local ends = v.change == "for_good" and (v.cancelled and D.add(v.date or today, -1) or not v.repeats and (not v.date or v.date == v.repeats_until) and v.repeats_until) or nil
    -- "Football", which is on Tuesdays and Thursdays: a letter that names neither a weekday nor a time is about both.
    local which = not v.each_day and (v.weekday or v.time)
    if ends then return it_ends(look, env, found, ends, which) end
    for i, item in ipairs(v.date and v.after and found or {}) do
        found[i] = P.as_changed(item, v.after, v.date, today)
        -- (And "every Tuesday at 16:00 from 2 March", listed after that, is the next change.)
        -- (Also when it is on Thursdays since the change, and this is the Tuesday that it was on before.)
        if found[i] ~= item and not v.change and item.same_name and (on_its_weekday(found[i], v) or on_its_weekday(item, v)) then v.change = "for_good" end
    end
    if v.date then found = not_of_others(v, found, all, env) end
    -- (One that is off on the letter's day, and that was the last one, does not change any more.)
    local over = nil
    for i = #found, 1, -1 do
        if v.date and v.change == "for_good" and found[i].id > 0 and not found[i].by_now and not P.next_of(found[i], v.date) then over = table.remove(found, i) end
    end
    for _, item in ipairs(v.date and v.change == "for_good" and #found == 0 and not over and known.series or {}) do
        if item.id > 0 and item.until_day and item.until_day < v.date and P.same_name(v, item, env.people) and P.whose_is(item, v, env) ~= "other" and P.on_its_days(item, v) ~= false then over = item end
    end
    -- (And what is said until 17 February changes nothing of one that only begins after that.)
    for i = #found, 1, -1 do
        if v.date and not v.cancelled and v.repeats_until and v.repeats_until >= v.date and found[i].id > 0 and found[i].parts and found[i].parts[1].date > v.repeats_until and P.begins_later(found[i], v.date) then table.remove(found, i) end
    end
    if over and #found == 0 then look.say("over", quoted(over.name) .. ", " .. every(over) .. ", is over by then.") end
    -- (What the letter begins later than that day does not change on it.)
    for i = #found, 1, -1 do if v.date and #found > 1 and found[i].id < 0 and found[i].date > v.date then table.remove(found, i) end end
    if not v.date or #found == 0 then return false end
    local unclear = on_a_round(v, found)
    -- "Tuesdays, and from February on Thursdays": instead of Tuesday, or as well? With both in one letter that is for her to say.
    local function another_day(item)
        local days, n = P.days_of_item(item)
        return days ~= nil and n > 1 and v.repeats ~= nil and not v.old_date and item.carrier == "event" and P.on_its_days(item, v) == false
    end
    local function may_be_more(item)
        -- ("On the first Friday of the month", of what is there on each of them.)
        if v.repeats and P.weekdays_of(item.repeats, item.date) and select(2, P.weekdays_of(item.repeats, item.date)) > 1 and not P.weekdays_of(v.repeats, v.date) then return true end
        if v.old_date or on_its_weekday(item, v) then return false end
        -- (Lunch from Monday to Thursday, and on Fridays: that is a day more.)
        if another_day(item) then return true end
        for _, e in ipairs(listed_with(v, all, item, env)) do if not on_its_weekday(e, v) and (on_its_weekday(item, e) or side_by_side(e, v)) then return true end end
        return false
    end
    local set = { time = v.time, time_to = v.time_to, location = not v.maybe_there and v.location or nil }
    local as_well = { value = "new", label = "As well", set = v.for_a_while and not v.repeats and { ends_on = v.repeats_until } or nil }
    -- When the letter's day is one of its rounds as it is, each part of a series keeps its own weekday.
    local function change_of(item, from)
        local round, part = P.next_of(item, from, true)
        -- (A block of days that goes to other weekdays is as long as in the letter.)
        local length = round ~= from and v.repeats and part and part.row and day_of(meta(part.row).ends_on) and (v.ends_on and D.diff(v.date, v.ends_on) or 0) or nil
        return { what = "series", length = length, from = from, since = v.since or v.date, on = v.repeats_until, set = set, fields = { details = v.details, bring = v.bring },
            repeats = (round ~= from or v.repeats and v.repeats ~= part.repeats) and (v.repeats or item.repeats) or nil }
    end
    -- What is different for a part from a day on: { rhythm, other, news }, in words.
    local function differs(one, repeats, set_to)
        local rest, item = FH.util.copy(v), one.item
        if set_to.location ~= set.location then rest.location = set_to.location end
        if set_to.time_to ~= set.time_to then rest.time_to = set_to.time_to end
        rest.time, rest.repeats, rest.repeats_until, rest.not_on = nil, nil, nil, nil
        local new, now = compare(rest, item, today), rhythm(repeats or item.repeats, one.from, set_to.time or item.time)
        -- (With another beginning the end moves along, where the letter does not say one.)
        local shifted = set_to.time and not set_to.time_to and set_to.time ~= item.time and H.event_time({ time = item.time }) and H.event_time({ time = item.time_to }) and H.shifted(item.time_to, item.time, set_to.time)
        if shifted then new.other = (new.other and new.other .. ", " or "") .. "until " .. shifted end
        if set_to.time and set_to.time ~= item.time and set_to.time_to and set_to.time_to == item.time_to then new.other = "until " .. item.time_to .. " as before" .. (new.other and ", " .. new.other or "") end
        return { rhythm = (not one.same or now ~= rhythm(item.repeats, item.date, item.time)) and now or nil, other = new.other, news = new.news, fields = new.fields }
    end
    -- What Save has to do, and where it begins: with the first part for which anything is new. "Hall 2 until 22 March", said
    -- while it is there until the 8th, is about the time after that. Also what is new, nil when nothing is, the part, and
    -- whether the letter means it: one that only tells how it is anyway knows nothing of a hall for three weeks.
    local function change(item, from)
        from = from or v.date
        local does = change_of(item, from)
        -- (And what the same letter changes from a later day on is not about this one. `since`: the day that it says itself.)
        local since = v.since or v.date
        local later, meanwhile = {}, {}
        for _, e in ipairs(all or {}) do
            local its = false
            if e.n ~= v.n and e.kind == v.kind and not e.out and not e.cancelled and e.date and e.date > since and low(e.title) == low(v.title) then its = P.on_its_days(item, e) end
            -- ("From 8 February until 15:00", of day care: that is about all of its days.)
            if its == nil then its = on_its_weekday(item, e) or v.of_week and e.change == "for_good" and not e.repeats and not e.weekday and true or false end
            if its and v.change == "for_good" and e.change == "once" and e.repeats and e.repeats_until then meanwhile[#meanwhile + 1] = e
            elseif its and (e.change == "for_good" or v.change and not e.change and e.repeats) then
                later[#later + 1] = e
                does.later = later
                if not does.before or e.date < does.before then does.before = e.date end
            end
        end
        -- (None of its rounds comes before the next of these, since the day it names is off or an entry of its own: then only
        -- what that one does not change is left of it.)
        local first = P.stretch(item.parts, does)[1]
        local begins = first and first.from > from and first.from or from
        if does.before and begins >= does.before then
            does.first_set, does.set, does.before = set, FH.util.copy(set), nil
            for _, e in ipairs(later) do
                if e.date <= begins then does.set = P.left_of(does.set, e, true) end
                if e.date > begins and (not does.before or e.date < does.before) then does.before = e.date end
            end
            does.over = not (next(does.set) or v.details or v.bring or v.repeats_until or does.repeats) or nil
            if does.over then
                local part = first or { item = item, from = from, first = from }
                does.item, does.from, does.first = ref(part.item), part.from, part.first
                return does, nil, item, false
            end
        end
        local parts = P.stretch(item.parts, does)
        local one, new, sure, first_left = parts[1] or { item = item, from = from, first = from }, nil, true, nil
        for i, part in ipairs(parts) do
            if does.before and part.from >= does.before then break end
            -- (And what it says of two weeks in between is not either.)
            local left = does.set
            for _, e in ipairs(meanwhile) do if part.from >= e.date and not D.next_round(part.item.date, part.item.repeats, D.add(e.repeats_until, 1), nil, part.item.until_day) then left = P.left_of(left, e, true) end end
            if i == 1 then first_left = left end
            local now = differs(part, does.repeats, left)
            -- "At 17:00 from 26 January", and just then it began to be so: that letter was entered, and what another one has
            -- changed since then stays.
            if i == 1 and v.change and not v.repeats_until and part.item.date == part.from and #item.parts > 1 and not (now.other or now.rhythm or now.news) then
                local after = parts[2] and differs(parts[2], does.repeats, does.set)
                if after and (after.other or after.rhythm) then does.stays = parts[2].item break end
            end
            if now.other or v.change and (now.rhythm or now.news) then
                if not new then one, new, sure = part, now, i == 1 or v.change ~= nil
                elseif rhythm(part.item.repeats, part.item.date, part.item.time) ~= rhythm(one.item.repeats, one.item.date, one.item.time) then new.later = part.item end
            end
        end
        does.item, does.from, does.first = ref(one.item), one.from, one.first
        if not new and first_left then does.first_set, does.set = does.first_set or first_left ~= does.set and set or nil, first_left end
        return does, new, one.item, sure and not unclear and item.same_name and not item.grown and not may_be_more(item)
    end
    -- Its other weekdays, for which the same is new, each from its next day on: { does, new, item }.
    local function others_of(item)
        local out = {}
        local twins = P.twins(item, found)
        for _, other in ipairs(v.change and found or twins) do
            local from = other ~= item and (not which or contains(twins, other)) and other.same_name and (not v.repeats or v.repeats == other.repeats) and P.next_of(other, v.date) or nil
            if from and not (v.repeats_until and from > v.repeats_until) then
                local does, new, part = change(other, from)
                if new then out[#out + 1] = { does = does, new = new, item = part, whole = other, from = from } end
            end
        end
        return out
    end
    -- "“Football”, every Tue 17:00: from Tue 23 Feb Hall 2 instead of Gym."
    local function in_words(does, new, item, among)
        local said, since = {}, D.short(does.from, today)
        for _, part in ipairs({ new.rhythm or false, new.other or false }) do if part then said[#said + 1] = part end end
        local text = P.name_among(item, among or { item }, env) .. ", " .. rhythm_of(item)
        text = text .. (#said > 0 and ": from " .. since .. " " .. table.concat(said, ", ") .. "." .. (new.news and " New: " .. new.news .. "." or "") or ". New from " .. since .. " on: " .. tostring(new.news) .. ".")
        return text .. (new.later and " That goes for " .. rhythm_of(new.later) .. " from " .. D.short(new.later.date, today) .. " on as well." or "")
    end
    -- Nothing of it is new but perhaps its last day.
    local function as_it_is(item)
        local does, _, part = change(item)
        -- "From 9 March at 17:30, from 16 March at 15:00", and the 9th is an entry of its own by now: it is about that one,
        -- when the letter says nothing else of that day.
        if does.over then
            local since = v.since or v.date
            local one = R.match(v, since, known, env).sure
            for _, e in ipairs(all or {}) do
                if e.n ~= v.n and e.kind == v.kind and not e.out and e.change ~= "for_good" and (e.date == since or e.old_date == since) and low(e.title) == low(v.title) then one = nil end
            end
            if one then
                look.v = FH.util.copy(v)
                look.v.repeats, look.v.repeats_until, look.v.change = nil, nil, "once"
                -- What she has given it by hand stays, as when it is one of many.
                local as_ever = {}
                for _, other in ipairs(known.series) do if low(other.name) == low(one.name) then as_ever[other.time or ""], as_ever["@" .. low(other.location or "")] = true, true end end
                if one.time ~= v.time and not as_ever[one.time or ""] then look.v.time, look.v.time_to = nil, nil end
                if not as_ever["@" .. low(one.location or "")] then look.v.location = nil end
                look_at_same(look, one, env, true)
                look.v = v
            else
                look.say("there", there_already(item) .. ", " .. every(item) .. ".")
                look.nothing()
            end
            return true
        end
        -- That for a while all is as ever is no end of it, and neither is one behind which it goes on in another way.
        local parts = P.stretch(item.parts, does)
        local last = parts[#parts] and parts[#parts].item or item
        if v.change == "once" or v.for_a_while or last ~= item.parts[#item.parts] then v.repeats_until = nil end
        if v.change == "for_good" and v.repeats_until and item.same_name then return it_ends(look, env, which and { item } or found, v.repeats_until, nil, v.location or v.time) end
        if v.change == "for_good" or v.for_a_while then v.repeats = v.repeats or part.repeats end
        -- ("At 16:00, until 16 March", and since 2 March it is at 17:00: that stays so. Only its end may be another one.)
        local later = not v.change and v.repeats_until and #parts > 1 and part.id ~= last.id
        if does.first_set then
            look.v = FH.util.copy(v)
            look.v.time, look.v.time_to, look.v.location = does.set.time, does.set.time_to, does.set.location
        end
        if later and P.same_end(last, last.until_day, v.repeats_until) then later, v.repeats_until = false, nil end
        if later then
            look.v = FH.util.copy(v)
            look.v.time, look.v.time_to, look.v.location = nil, nil, nil
        end
        look_at_same(look, v.repeats_until and last or part, env, item.same_name)
        if does.stays then
            local other = does.stays
            look.say("stays", "From " .. D.short(other.date, today) .. " on it is " .. rhythm_of(other) .. (other.time and other.time_to and other.time_to ~= part.time_to and "\226\128\147" .. other.time_to or "") .. ((other.location or "") ~= "" and other.location ~= part.location and ", " .. other.location or "") .. ". That stays.", true)
        end
        look.v, look.out.does.just_end = v, later or nil
        -- (What the letter says of all of it goes for the parts behind this one as well.)
        for _, one in ipairs(not v.change and not v.for_a_while and item.same_name and not look.stopped() and parts or {}) do
            if one.item.id ~= part.id and one.item.id ~= last.id or one.item.id == last.id and not v.repeats_until and last.id ~= part.id then P.look_at_part(look, one.item, part, does.later, env, look_at_same) end
        end
        return true
    end
    -- (`look.among`: with the other weekdays, when "each day" is one of the answers.)
    local function whole(its)
        for _, list in ipairs({ found, look.among or {} }) do
            for _, item in ipairs(list) do for _, part in ipairs(item.parts) do if part.id == its.id and part.one_of == its.one_of then return item end end end
        end
        return nil
    end
    -- "From 10 to 24 February in the other hall": the last day is that of the change, and seldom that of all of it.
    local function and_then()
        local does = look.out.does
        if does.what ~= "series" or not does.on then return end
        local text, back, asks, says = "That is until " .. D.short(does.on, today) .. ".", nil, false, false
        local each = { does, unpack(does.also or {}) }
        for i = #each, 1, -1 do if not each[i].on or not whole(each[i].item) then return end end
        for _, one in ipairs(each) do asks = asks or P.next_of(whole(one.item), D.add(one.on, 1)) ~= nil end
        for _, one in ipairs(each) do
            local item, then_on = whole(one.item), FH.util.copy(one)
            local last = item.parts[#item.parts]
            if P.next_of(item, D.add(one.on, 1)) then then_on.back = true
            -- It ends by itself (then, or before that, when the day is that of another), or goes on until then from now on.
            elseif asks or P.same_end(one.repeats and { date = one.from, repeats = one.repeats } or last, last.until_day, one.on) then one.on, then_on.on = nil, nil
            else says = true end
            if not back then
                back = then_on
                back.also = does.also and {}
            else table.insert(back.also, then_on) end
        end
        if asks then
            look.ask("after", text .. " And then?", { { value = "back", label = "As before", chosen = true, does = back }, { value = "ends", label = "It ends then", does = does } })
        elseif says then look.say("after", text) end
    end
    local function from_then(whole_one, day)
        local does, new, item, sure = change(whole_one, day)
        if not new then return as_it_is(whole_one) end
        local from, first, more, among = does.from, does.first, others_of(whole_one), { item }
        for _, one in ipairs(more) do among[#among + 1] = one.item end
        local text, twins = in_words(does, new, item, among), P.twins(item, among)
        local news = {}
        if (does.set.time or item.time) ~= item.time then news[1] = "at " .. does.set.time .. (item.time and " instead of " .. item.time or "") end
        for _, part in ipairs({ new.other or false, new.news or false }) do if part then news[#news + 1] = part end end
        look.new_is = table.concat(news, ", ")
        local choices = { { value = value_of("then", item), label = "From then on", chosen = sure or nil, does = does } }
        local meant = { whole_one }
        for i, one in ipairs(more) do meant[i + 1] = one.whole end
        -- (The hour or the weekday that is printed is that of one of them.)
        for _, other in ipairs(which and v.change and found or {}) do
            local on = not contains(meant, other) and other.same_name and (not v.repeats or v.repeats == other.repeats) and P.next_of(other, v.date) or nil
            if on and not (v.repeats_until and on > v.repeats_until) then look.say("stays", P.name_among(other, found, env) .. ", " .. rhythm_of(other) .. ", stays as it is.", true) end
        end
        if #more > 0 then
            local both = FH.util.copy(does)
            both.also = {}
            for i, one in ipairs(more) do
                both.also[i] = one.does
                text = text .. " " .. in_words(one.does, one.new, one.item, among)
            end
            choices[1].label, choices[1].chosen = "Only " .. (#twins > 1 and "for " .. P.their_names({ item }, env) or rhythm_of(item)), nil
            table.insert(choices, 1, { value = "all", label = several(#more + 1) .. ", from then on", chosen = sure or nil, does = both })
        end
        local function once(one, on, back)
            return { what = back == on and "change" or "move", item = ref(one), from = back, to = back ~= on and on or nil, set = set, fields = new.fields, only = back, after = whole_one.by_now, off = days_not_on(v, meant, env, back) }
        end
        local only = once(item, from, first)
        for _, one in ipairs(#twins == #among and more or {}) do
            only.also = only.also or {}
            only.also[#only.also + 1] = once(one.item, one.does.from, one.does.first)
            only.also[#only.also].off = nil
        end
        for _, one in ipairs({ { value = "once", label = "Only this time", does = only, set = {} }, as_well }) do choices[#choices + 1] = one end
        look.ask("series", text, choices)
        and_then()
        return true
    end
    local function same_round(item, e)
        local at, part = P.next_of(item, e.date, true)
        return at == e.date and (not e.repeats or e.repeats == part.repeats) and (not e.time or not part.time or e.time == part.time)
    end
    for _, item in ipairs(found) do
        if item.same_name and same_round(item, v) then
            -- What was before that day stays as it was, and is not in the new hall since October. (Also when it is as ever again
            -- just from that day on, after two weeks at another hour.)
            local does, new = change(item)
            local later = item.by_now or does.from > item.date or #item.parts > 1 or v.repeats_until and not P.same_end(item, item.until_day, v.repeats_until)
            if later and new then return from_then(item) end
            -- (Tuesday is in the other hall by now, and Thursday is not.)
            local more = not which and others_of(item) or {}
            if #more > 0 then return from_then(more[1].whole, more[1].from) end
            -- (Theo's and Lena's are two, and the letter is for both: the same with each.)
            local main, others, done = look, {}, as_it_is(item)
            for _, one in ipairs(type(v.about) == "table" and #v.about > 1 and not main.stopped() and found or {}) do
                if one ~= item and one.same_name and one.owner_id ~= item.owner_id and low(one.name) == low(item.name) and same_round(one, v) and not select(2, change(one)) then others[#others + 1] = one end
            end
            for _, one in ipairs(others) do
                look = looking(FH.util.copy(v))
                look.all, look.known, look.unsure = all, known, main.unsure
                as_it_is(one)
                P.as_well_as(main, look, one, env)
            end
            look = main
            return done
        end
    end
    local one, choices, its_day = #found == 1 and found[1] or nil, {}, {}
    for _, item in ipairs(found) do
        if not one and v.old_date and D.next_repeat(item.date, item.repeats, v.old_date) == v.old_date then one = item end
        if on_its_weekday(item, v) then its_day[#its_day + 1] = item end
    end
    -- "Thursdays at 18:30 from now on" is Thursday's.
    if not one and v.weekday and not v.old_date and #its_day == 1 then one = its_day[1] end
    if not (one and another_day(one)) and (v.change == "for_good" or v.change and (v.repeats or v.for_a_while)) then
        if one then return from_then(one) end
        -- "Not on Wednesdays any more, but on Fridays": Wednesday's ends in the letter itself, and Friday's is a new one, as that was.
        for _, e in ipairs(v.weekday and #its_day == 0 and (all or {}) or {}) do
            for _, item in ipairs(e.n ~= v.n and e.kind == v.kind and e.cancelled and not e.out and e.on ~= false and e.weekday and e.weekday ~= v.weekday and (e.change == "for_good" or e.repeats and not e.change) and not e.repeats_until and found or {}) do
                if item.same_name and P.same_name(e, item, env.people) and on_its_weekday(item, e) then
                    look.say("one_more", quoted(item.name) .. ", " .. rhythm_of(item) .. ", ends in this letter. This is a new one.")
                    if not v.time then v.time, v.time_to = item.time, v.time_to or item.time_to end
                    v.location = v.location or item.location
                    return true
                end
            end
        end
        -- "From 23 February in hall 2": each on its own weekday, and it may be about all of one name. With an hour, or where
        -- nothing but the day is new, that day is the one on which it is from then on.
        local other = not which and (v.location or v.bring or v.details) and true or false
        local all_of, in_time = {}, {}
        for _, item in ipairs(found) do
            -- (One that is not at all in that time is not about to change.)
            local first = P.next_of(item, v.date)
            if not (other and first and v.repeats_until and first > v.repeats_until) then in_time[#in_time + 1] = item end
        end
        -- (Nor is one of which all days before the next change are off or on their own.)
        local none = nil
        for i = #in_time, 1, -1 do if change(in_time[i], other and P.next_of(in_time[i], v.date) or nil).over then none = table.remove(in_time, i) end end
        if none and #in_time == 0 then return as_it_is(none) end
        if #in_time == 1 then return from_then(in_time[1], P.next_of(in_time[1], v.date)) end
        if #in_time > 0 then found = in_time end
        for i, item in ipairs(found) do
            local does = change(item, other and P.next_of(item, v.date) or nil)
            choices[i] = { value = value_of("then", item, found) .. "|" .. item.date, label = P.name_among(item, found, env) .. ", " .. rhythm_of(item), does = does }
            if low(item.name) == low(found[1].name) then all_of[#all_of + 1] = does end
        end
        if other and #all_of == #found then
            local first = FH.util.copy(all_of[1])
            first.also = { unpack(all_of, 2) }
            table.insert(choices, 1, { value = "all", label = several(#found), does = first })
        else
            local same_day = true
            for _, item in ipairs(found) do if not on_its_weekday(item, v) then same_day = #P.twins(found[1], found) == #found end end
            choices[#choices + 1] = same_day and P.for_each(found, choices, true) or nil
        end
        choices[#choices + 1] = as_well
        look.ask("series", "From " .. D.short(v.date, today) .. " " .. (other and "on" .. (v.location and ": " .. v.location or "") or rhythm(v.repeats or found[1].repeats, v.date, v.time)) .. ". Which one changes?", choices)
        and_then()
        return true
    end
    if not v.repeats then return false end
    for i, item in ipairs(found) do choices[i + 1] = { value = value_of("then", item, found) .. (#found > 1 and "|" .. item.date or ""), label = #found == 1 and "Instead" or "Instead of " .. rhythm_of(item), does = (change(item)) } end
    -- (One day more of what is there anyway: at that hour and place, where the letter says no other.)
    local alike = #found > 1 and v.weekday ~= nil and #its_day == 0
    for _, item in ipairs(found) do if not item.same_name or item.repeats ~= "weekly" or item.time ~= found[1].time or item.time_to ~= found[1].time_to or low(item.location or "") ~= low(found[1].location or "") then alike = false end end
    if alike or #found == 1 and another_day(found[1]) then
        as_well.set = { time = v.time or found[1].time, time_to = v.time_to or not v.time and found[1].time_to or nil, location = v.location or found[1].location }
    end
    choices[1] = as_well
    local often = {}
    for _, item in ipairs(alike and found or {}) do for i in pairs(P.days_of_item(item) or {}) do often[i] = true end end
    look.ask("series", quoted(found[1].name) .. " is " .. (alike and P.weekdays_text(often) .. (found[1].time and " " .. found[1].time or "") or rhythm_of(found[1])) .. ". Is this", choices)
    and_then()
    return true
end

P.looking, P.look_for_series, P.it_ends = looking, look_for_series, it_ends

-- Shifts: the hours of the last one of that kind, what he works on these days already, and what is missing.
local function look_at_shift(look, known, env)
    local v, today = look.v, env.today
    local whose = type(v.about) == "table" and v.about[1] or nil
    -- One that is on another day now: it goes from the one it was on, and has the hours that it had.
    local moved = nil
    if v.old_date and v.old_date ~= v.date and v.old_date >= today then
        for _, item in ipairs(whose and known.on[v.old_date] or {}) do
            if item.owner_id == whose and R.shift_of(item.name, item.shift, env.people) == v.shift then moved = item end
        end
        if not moved then look.say("nothing_there", "Moved from " .. D.short(v.old_date, today) .. "; the hub has no such shift on that day.") end
    end
    local printed = v.time or v.time_to
    local last = whose and not v.time and (moved and moved.time and moved or known.shifts[v.shift .. ":" .. tostring(whose)])
    if last then
        -- ("Only until 12:00": that is its end.)
        local till = v.time_to or last.time_to
        look.ask("hours", v.time_to and "Only its end is on it." or "No times on it.", { { value = "last", label = "At " .. last.time .. (till and "\226\128\147" .. till or "") .. (last == moved and ", as before" or ", as last time"), chosen = true, set = { time = last.time, time_to = till } }, { value = "none", label = v.time_to and "Only until " .. v.time_to or "Without times" } })
    end
    local parts, same, instead, words, days_off, gone, had = {}, 0, {}, {}, v.repeats and v.not_on or P.days_off(v), {}, {}
    local till_then, both_after = v.repeats_until and v.date and D.diff(v.date, v.repeats_until) <= 56, false
    for _, one in ipairs(P.shift_days(v)) do
        local day = one.day
        local there = R.shift_on(v, day, known, env)
        if contains(days_off, day) then
            -- (Left out by the roster itself.)
            if there and there.same and day >= today then
                gone[#gone + 1] = ref(there.item)
                gone[#gone].day, gone[#gone].only = day, (there.item.repeats or there.item.part) and true or nil
            end
        elseif there and there.same then same, look.there, had[#had + 1] = same + 1, there.item, day else
            local part = parts[#parts]
            -- (What comes again is one series, from the first week on of which a day is missing.)
            if v.repeats then parts[1] = part or { from = one.round, to = v.ends_on and D.add(one.round, D.diff(v.date, v.ends_on)) or one.round }
            elseif part and D.add(part.to, 1) == day then part.to = day else parts[#parts + 1] = { from = day, to = day } end
            -- (Of two that come every week each week is meant where the letter says until when, and else only the first.)
            if there and day >= today and there.item.repeats and v.repeats and not till_then then
                if one.round == v.date then both_after = true end
            end
            if there and day >= today and not (v.repeats and there.item.repeats and one.round ~= v.date and not till_then) then
                instead[#instead + 1] = ref(there.item)
                instead[#instead].day, instead[#instead].only = day, (there.item.repeats or there.item.part) and true or nil
                words[#words + 1] = quoted(there.item.name) .. (there.item.time and " " .. there.item.time or "") .. ((v.ends_on or v.repeats) and ", " .. D.short(day, today) or "")
            end
        end
    end
    for _, one in ipairs(#parts > 0 and gone or {}) do
        instead[#instead + 1] = one
        words[#words + 1] = quoted(one.name) .. (one.time and " " .. one.time or "") .. ", " .. D.short(one.day, today)
    end
    if moved and #parts > 0 then
        table.insert(instead, 1, ref(moved))
        instead[1].day, instead[1].only = v.old_date, (moved.repeats or moved.part) and true or nil
        table.insert(words, 1, quoted(moved.name) .. (moved.time and " " .. moved.time or "") .. ", " .. D.short(v.old_date, today))
    end
    if #parts == 0 and moved then
        local off = { what = "off", item = ref(moved), date = v.old_date, to = v.old_date, only = moved.repeats and (moved.first or moved.date) or nil, days = { v.old_date } }
        look.ask("old", quoted(moved.name) .. " is on " .. D.short(v.date, today) .. " already. What about " .. D.short(v.old_date, today) .. "?", { { value = "off", label = "Take it off", chosen = true, does = off }, { value = "leave", label = "Leave it", does = { what = "nothing" } } })
        if look.out.does.what == "nothing" then look.out.ticked = false end
        return
    elseif #parts == 0 and #gone > 0 then
        local off = {}
        for i, one in ipairs(gone) do
            words[i] = quoted(one.name) .. (one.time and " " .. one.time or "") .. ", " .. D.short(one.day, today)
            off[i] = { what = "off", item = one, date = one.day, to = one.day, days = { one.day } }
        end
        off[1].also = #off > 1 and { unpack(off, 2) } or nil
        look.ask("old", "In the hub already, and " .. table.concat(words, "; ") .. " is not on it.", { { value = "off", label = #gone == 1 and "Take that one off" or "Take those off", chosen = true, does = off[1] }, { value = "leave", label = "Leave it", does = { what = "nothing" } } })
        if look.out.does.what == "nothing" then look.out.ticked = false end
        return
    elseif #parts == 0 and not look.there then
        look.say("there", "The letter leaves out all of its days.")
        return look.nothing()
    elseif #parts == 0 then
        -- (It is there without the hours that are printed.)
        if printed and not look.there.time then
            local one = R.shift_on(v, v.date, known, env)
            if one and U.int(one.item.id) == U.int(look.there.id) then return look_at_same(look, look.there, env, true) end
            look.say("there", "In the hub already, not all of it with its hours.")
            return look.nothing()
        end
        look.say("there", "In the hub already.")
        return look.nothing()
    end
    had = v.repeats and had or nil
    look.out.does = { what = "new", parts = parts, had = had }
    if same > 0 then look.say("there", same .. (same == 1 and " day of it is" or " days of it are") .. " in the hub already.") end
    if #instead > 0 then
        look.ask("instead", "In place of " .. table.concat(words, "; ") .. "." .. (both_after and " In the weeks after it both are there." or ""), { { value = "instead", label = #instead == 1 and "Take that one off" or "Take those off", chosen = true, does = { what = "new", parts = parts, had = had, instead = instead } }, { value = "both", label = "Keep both", does = { what = "new", parts = parts, had = had } } })
    end
    return nil
end

-- Whether what comes again is on all days of a stretch but the weekend, and that are two at least.
function P.on_all_of(items, from, to)
    local days, there = 0, 0
    for i = 0, math.min(D.diff(from, to), 60) do
        local day = D.add(from, i)
        if D.weekday(day) <= 5 then
            local on = false
            for _, item in ipairs(items) do if item.same_name ~= false and P.next_of(item, day) == day then on = true end end
            days = days + 1
            if on then there = there + 1 end
        end
    end
    return days > 1 and there == days
end

-- School that begins with the third lesson does not end later for that, as a training would: the end of what is there on four
-- days of the week or more stays. nil for all else, and where that is not one end.
function P.its_end(v, item, known)
    local stop = H.event_time({ time = item.time_to })
    if v.kind ~= "event" or v.shift or not v.time or v.time_to or not item.repeats or not stop or stop <= v.time then return nil end
    local on, n = {}, 0
    for _, other in ipairs(known.series) do
        if low(other.name) == low(item.name) and other.owner_id == item.owner_id and not (other.until_day and v.date and other.until_day < v.date) then
            if (v.repeats or v.for_a_while or v.change == "for_good") and other.time_to ~= item.time_to then return nil end
            for i in pairs(P.days_of_item(other) or {}) do
                if not on[i] then on[i], n = true, n + 1 end
            end
        end
    end
    return n >= 4 and stop or nil
end

-- "From 10 to 24 February in the other hall", said of what comes every week, is nothing that lasts two weeks: it is about
-- its rounds in that time.
local function in_that_time(v, known, env)
    local found, rounds, repeats, alike, mixed = P.series_of(v, known, env), {}, nil, true, false
    for _, item in ipairs(found) do if low(item.name) ~= low(found[1].name) then alike = false end end
    -- (Day care is on each of these days: no week of its own can be there beside it, whatever its hours are.)
    if not v.change and P.on_all_of(found, v.date, v.ends_on) then v.change = "once" end
    for _, item in ipairs(found) do
        local first, part = P.next_of(item, v.date)
        -- One that says neither that it is a change nor on which weekday may be a week of its own, with the same name.
        local is_it = item.same_name and (v.change or not v.time or v.weekday and first and v.weekday == D.weekday_name(part.date)) or v.change and alike
        if is_it and first and first <= v.ends_on and not P.in_one_block(v, item) then
            local more = P.next_of(item, D.add(first, 1))
            if repeats and repeats ~= part.repeats then mixed = true end
            repeats = part.repeats
            rounds[#rounds + 1] = first
            if more and more <= v.ends_on then rounds[#rounds + 1] = more end
            table.sort(rounds)
        end
    end
    if #rounds == 0 then return end
    -- (One every week and one every other week: each keeps its own.)
    if #rounds > 1 then v.repeats, v.repeats_until, v.for_a_while = not mixed and repeats or nil, v.ends_on, true end
    -- (School is five entries, one for each day, and the week with the tests is about all of them.)
    if #found > 1 and v.for_a_while and P.on_all_of(found, v.date, v.ends_on) then v.each_day = true end
    v.date, v.ends_on = rounds[1], nil
end

-- "Watering the plants is off", and no day on it: this time, or all of it?
local function look_for_job(look, known, env)
    local found = P.series_of(look.v, known, env)
    local item = #found == 1 and found[1].same_name and found[1] or nil
    if not item then return false end
    look.ask("old", quoted(item.name) .. ", " .. every(item) .. ", is called off.", {
        { value = "day", label = "Only " .. D.short(item.date, env.today), does = { what = "off", item = ref(item), date = item.date, only = item.date } },
        { value = value_of("ends", item), label = "From now on", does = { what = "ends", item = ref(item), on = D.add(item.date, -1) } },
    })
    return true
end

-- "Football, every Tuesday, until 9 February", without a first day: what the hub has every Tuesday goes on, and its next round
-- is the day.
function P.next_round_of(v, known, env)
    if not v.repeats or v.cancelled or v.shift or v.old_date or v.hers.date or v.date and (v.day_from ~= "words" or v.day_words) then return end
    local day = nil
    for _, item in ipairs(P.series_of(v, known, env)) do
        local at, part = P.next_of(item, env.today)
        local its = at and item.same_name and part.repeats == v.repeats and (not v.weekday or not WEEKS[v.repeats] or v.weekday == D.weekday_name(at))
        if its and (not day or at < day) then day = at end
    end
    day = day or P.next_of_course(v, known, env)
    -- (A weekday that is printed stays: "Tuesdays in hall 2" is nothing that Thursdays do.)
    if day then
        v.date, v.day_from = day, nil
        if v.weekday ~= D.weekday_name(day) then v.weekday = nil end
    end
end

-- An event or a to-do, from its day to what stands on it.
local function look_at_dated(look, known, env, all)
    local v, today = look.v, env.today
    if P.ask_called(look, env) then return end
    P.next_round_of(v, known, env)
    if v.cancelled and v.date and not v.ends_on and v.repeats_until and v.repeats_until > v.date then v.ends_on = v.repeats_until end
    if v.cancelled and v.date and v.ends_on and v.ends_on > v.date then
        -- "No training from 15 to 26 February" is about these days, whatever else is said with it.
        v.only_every, v.change, v.repeats, v.repeats_until = v.weekday and v.repeats or nil, "once", nil, nil
    elseif v.change == "for_good" and not v.date and not v.repeats and v.ends_on then
        -- "The course ends on 28 February."
        v.repeats_until, v.ends_on = v.repeats_until or v.ends_on, nil
    end
    if P.look_at_the_one(look, known, env) or not look_at_day(look, env) then return end
    local over = v.on ~= true and (look.out.past or v.kind == "todo" and v.date and not v.repeats and D.diff(v.date, today) > 14)
    if v.cancelled then
        look.out.no_tick = true
        if over then return end
        look.either = v.repeats and v.weekday and v.date and not v.change and not v.ends_on or nil
        if look.either and P.look_at_weekdays(look, known, env, all) then
            look.out.no_tick = look.out.does.what == "nothing" or nil
            return
        end
        look.either = nil
        if v.kind == "todo" and not v.date and v.change ~= "for_good" and look_for_job(look, known, env) or v.change == "for_good" and (P.look_at_course(look, known, env) or look_for_series(look, known, env, all)) or look_for_old(look, known, env, v.date, "off") then
            look.out.no_tick = look.out.does.what == "nothing" or nil
        end
        return
    end
    -- What is over asks nothing any more; a to-do of two weeks ago may still be open.
    if over then
        if v.kind == "todo" then
            look.say("past", gone_text(v.date, today))
            look.out.ticked, look.out.past = false, true
        end
        return
    end
    if P.look_at_closed(look, known, env) then return end
    local shift = v.kind == "event" and v.shift
    if v.change == "once" and v.date and not v.repeats and not v.ends_on and v.repeats_until and v.repeats_until > v.date then v.ends_on, v.repeats_until = v.repeats_until, nil end
    if not shift and not v.repeats and (not v.old_date or v.old_date == v.date) and v.date and v.ends_on and v.ends_on > v.date then in_that_time(v, known, env) end
    if not shift and P.look_at_course(look, known, env) then return end
    local its = not shift and v.time and not v.time_to and v.date and not v.old_date and (R.match(v, v.date, known, env).sure or P.series_of(v, known, env)[1]) or nil
    if its and P.same_name(v, its, env.people) then v.time_to = P.its_end(v, its, known) end
    if not shift and (v.repeats or v.for_a_while or v.change == "for_good") and look_for_series(look, known, env, all) then return end
    if v.kind == "event" and not v.date then return look.ask("day", "No day on it. When is it?", {}) end
    if shift then return look_at_shift(look, known, env) end
    -- "Not at 19:00 but at 19:30" is on the same day.
    if v.date and v.old_date == v.date then v.old_date, v.change = nil, v.change or "once" end
    if P.look_at_camp(look, known, env) then return end
    if v.old_date or v.change == "once" or v.change == "for_good" and v.kind == "event" and v.date and not v.repeats and #(look.camps or {}) == 0 then
        -- Jonas has moved it already, unless it still stands on the day it was on, too.
        local there, before = v.date and R.match(v, v.begins or v.date, known, env), v.old_date and R.match(v, v.old_date, known, env).all or {}
        local still = before[1] and (v.kind == "event" or before[1].date == v.old_date)
        -- (The day that it was on may be one of its days by now.)
        for _, camp in ipairs(still and #before == 1 and v.kind == "event" and v.ends_on and v.date and P.camps_of(v, known, env, v.date, v.ends_on) or {}) do
            local off, from, to = P.all_days_off(v, look.all), v.date, v.ends_on
            while from < to and off[from] do from = D.add(from, 1) end
            while to > from and off[to] do to = D.add(to, -1) end
            for _, part in ipairs(camp.parts[1].first == from and camp.parts[#camp.parts].last == to and camp.parts or {}) do if U.int(part.id) == U.int(before[1].id) then still = false end end
        end
        if not still and v.old_date and v.kind == "event" and there and there.sure and v.ends_on then
            look.v = FH.util.copy(v)
            look.v.old_date = nil
            local done = P.look_at_camp(look, known, env)
            look.v = v
            if done then return end
        end
        if still or not (there and there.sure and (v.kind == "event" or there.sure.date == v.date)) then
            local settled = nil
            if v.old_date then settled = look_for_old(look, known, env, v.old_date, "move")
            else
                -- (One of that very name is coming: then it is that one, whatever else is on the new day.)
                local by_name, on_the_day = not there or #there.likely == 0, false
                for _, item in ipairs(there and there.likely or {}) do on_the_day = on_the_day or P.same_name(v, item, env.people) end
                for _, item in ipairs((by_name or on_the_day) and {} or P.coming(v, known, env)) do by_name = by_name or P.same_name(v, item, env.people) end
                if by_name then
                    settled = look_for_coming(look, known, env, there and #there.others + #there.likely > 0)
                    -- (Of a to-do of that name she has said that this is a new one.)
                    if not settled and v.kind == "todo" and v.answers.old == "new" then return end
                elseif v.answers.there == "new" then
                    -- What is on that day is not it, so it may be something that is on another one.
                    look_for_same(look, known, env)
                    if look.out.does.what == "new" and not look.stopped() then look_for_coming(look, known, env, true) end
                    return
                end
            end
            if settled then return end
        end
    end
    if v.kind == "todo" and v.date and v.date < today and not v.repeats then
        local there = R.match(v, v.date, known, env)
        if not (there.sure or there.done) then
            local taken = look.ask("late", "The day was " .. D.short(v.date, today) .. ". Still to do?", { { value = "today", label = "Today", set = { date = today } } })
            if not taken then return end
        end
    end
    -- A camp that begins a day earlier than the hub has it.
    for i = 1, v.kind == "event" and not v.begins and v.ends_on and v.date and v.ends_on > v.date and #R.match(v, v.date, known, env).all == 0 and math.min(D.diff(v.date, v.ends_on), 30) or 0 do
        local item = R.match(v, D.add(v.date, i), known, env).sure
        if item and not item.repeats and (item.last or "") > (item.first or item.date) then
            if look_for_old(look, known, env, item.date, "move") then return end
            break
        end
    end
    look_for_same(look, known, env)
end

-- ---------------------------------------------------------------------------
-- Contacts, contracts, papers and recipes
-- ---------------------------------------------------------------------------

local function said_as(f, value)
    if value == true or value == false then return value and "yes" or "no" end
    for _, o in ipairs(f.options or {}) do if o.value == value then return o.label end end
    if f.type == "date" and D.parse(value) then return D.day_month(value) .. " " .. value:sub(1, 4) end
    return tostring(value)
end

-- What an entry would put into what is there: { fields = { [key of the carrier] = value }, differs = { { of, label, hers, printed } }, news }.
local function compare_paper(v, row, carrier)
    local out, news, m, takes = { fields = {}, differs = {}, same = 0 }, {}, meta(row), {}
    for _, f in ipairs(FH.carrier[carrier].fields) do takes[f.key] = true end
    for _, f in ipairs(R.KIND[v.kind].fields) do
        local value, has = v[f.name], f.of and m[f.of]
        if f.of and takes[f.of] and value ~= nil and type(value) ~= "table" then
            if has == nil or has == "" then
                out.fields[f.of] = value
                news[#news + 1] = f.label:gsub("^%u%l", string.lower)
            elseif has ~= value and not (type(value) == "string" and (low(value) == low(has) or f.name == "phone" and P.same_number(value, has) or f.name:find("number$") and code(value) == code(has))) then
                out.differs[#out.differs + 1] = { name = f.name, of = f.of, label = f.label, hers = has, printed = value, text = f.label .. ": " .. said_as(f, value) .. ", and the hub has " .. said_as(f, has) .. "." }
            else out.same = out.same + 1 end
        end
    end
    if v.details and not knows((row.description or "") .. " " .. row.name, v.details) then
        out.fields.details = v.details
        news[#news + 1] = "details"
    end
    out.news = #news > 0 and FH.shopping.names(news) or nil
    return out
end

-- The household insurance and the liability insurance of one company: it says something else, and is from another day on, for
-- another price or until another day. (Without a word of what it is for: another price and another last day.)
function P.may_be_another(v, row)
    local of_it = meta(row)
    -- (With one company a short number is enough, as "K 77".)
    local same = v.customer_number and P.code(v.customer_number) ~= "" and P.code(v.customer_number) == P.code(of_it.customer_number)
    local first, last, cost = day_of(of_it.starts_on), day_of(of_it.renews_on), tonumber(of_it.cost)
    local from = first and v.starts_on and v.starts_on ~= first
    local price = cost and v.amount and tonumber(v.amount) ~= cost
    -- (The same day of another year is its next term.)
    local till = last and v.ends_on and v.ends_on:sub(5) ~= last:sub(5)
    -- (One customer may have two contracts: another price, and it begins on another day.)
    if same then return v.details and not knows(row.name .. " " .. (row.description or ""), v.details) and price and from or false end
    if v.details and not knows(row.name .. " " .. (row.description or ""), v.details) then return from or price or till or false end
    return price and till or false
end

local function look_at_there(look, known, env)
    local v = look.v
    local carrier = v.kind == "contact" and v.save_as == "person" and "person" or R.KIND[v.kind].carrier
    local m = R.match_paper(v, known, env)
    -- Two of one name, and one of them has all that is printed: that is the one.
    local has_all = {}
    for _, row in ipairs(v.kind ~= "recipe" and v.kind ~= "id_document" and m.likely or {}) do
        local new = low(row.name) == low(v.title) and compare_paper(v, row, carrier)
        if new and not new.news and #new.differs == 0 and new.same > 0 then has_all[#has_all + 1] = row end
    end
    if #has_all == 1 then m.sure = has_all[1] end
    if v.kind == "contract" and m.sure and P.may_be_another(v, m.sure) then m.sure, m.likely = nil, { m.sure } end
    local rows = m.sure and { m.sure } or m.likely
    if #rows == 0 then return end
    if v.kind == "recipe" then
        local row = rows[1]
        if #W.ingredients(row) > 0 then
            look.say("there", "There is one of this name. Give this one another, or leave it.")
            look.out.ticked = false
        else
            look.ask("there", quoted(row.name) .. " is there without its ingredients.", { { value = "fill:" .. low(row.name), label = "Add to it", chosen = true, does = { what = "fill", carrier = "recipe", id = row.id, name = row.name, fields = compare_paper(v, row, "recipe").fields, differs = {} } }, { value = "new", label = "A new one" } })
        end
        return
    end
    local old = m.sure and day_of(meta(m.sure).expires_on)
    -- (Without a number on one side it is the one that is there, but for another last day.)
    local unlike = v.kind == "id_document" and m.sure and not P.same_code(v.number, meta(m.sure).number)
    if unlike and (v.number and (meta(m.sure).number or "") ~= "" or v.expires_on and old and v.expires_on ~= old) then
        if v.expires_on and old and old < v.expires_on then
            local row = m.sure
            look.ask("there", "Takes the place of " .. quoted(row.name) .. ", which " .. (old < env.today and "ran out on " or "runs out on ") .. D.day_month(old) .. " " .. old:sub(1, 4) .. ".",
                { { value = "replace:" .. low(row.name), label = "Take its place", chosen = true, does = { what = "new", replaces = { id = row.id, name = row.name, carrier = carrier } } }, { value = "new", label = "Keep both" } })
        end
        return
    end
    local choices, by_value = {}, {}
    for i, row in ipairs(rows) do
        local value, name = "fill:" .. low(row.name), quoted(row.name)
        if by_value[value] then value = value .. "|" .. U.int(row.id) end
        local new = compare_paper(v, row, carrier)
        by_value[value] = new
        -- (Two of one name: what tells them apart.)
        local of_it = meta(row)
        for k, other in ipairs(rows) do if k ~= i and low(other.name) == low(row.name) then name = quoted(row.name) .. ", " .. tostring(of_it.contact_person or of_it.phone or of_it.email or of_it.customer_number or of_it.address or "without more") end end
        choices[i] = { value = value, label = #rows == 1 and "Add to it" or name, chosen = m.sure and true or nil,
            does = { what = "fill", carrier = carrier, id = row.id, name = row.name, fields = new.fields, differs = new.differs } }
    end
    if m.sure then
        local new, whose = by_value[choices[1].value], v.kind == "contact" and carrier ~= "person" and v.person and meta(m.sure).contact_person or nil
        if not new.news and #new.differs == 0 then
            look.say("there", "In the hub already: " .. quoted(m.sure.name) .. ".")
            return look.nothing({ what = "nothing", id = m.sure.id, carrier = carrier })
        end
        choices[2] = { value = "new", label = "A new one" }
        -- (Another person of the same school may be a second one there, or the one who is there now.)
        if whose and not P.same_person(whose, v.person) then
            -- (With both in the letter, hers is the one that is there.)
            for _, e in ipairs(look.all or {}) do
                if e.n ~= v.n and e.kind == v.kind and not e.out and e.person and low(e.title) == low(v.title) and P.same_person(whose, e.person) then
                    return look.say("one_more", quoted(m.sure.name) .. " in the hub is the one with " .. whose .. ". This is a new one.")
                end
            end
            choices[1].chosen, choices[1].label = nil, v.person .. " instead of " .. whose
            look.ask("there", quoted(m.sure.name) .. " in the hub is the one with " .. whose .. ". This is " .. v.person .. ".", choices)
        else look.ask("there", "In the hub already: " .. quoted(m.sure.name) .. "." .. (new.news and " New: " .. new.news .. "." or ""), choices) end
    else
        choices[#choices + 1] = { value = "new", label = "No, a new one" }
        look.ask("there", #rows == 1 and "Is this your " .. quoted(rows[1].name) .. "?" or "Is it one of these?", choices)
    end
    -- A field with another value: the printed one is newer where it is surely this one, and hers stays where it may be. (A
    -- first day is none that changes: "from 1 February" is the new price.)
    local does = look.out.does
    for _, d in ipairs(does.what == "fill" and does.differs or {}) do
        -- ("Ms Berg" says less than "Anna Berg".)
        local newer = m.sure and d.name ~= "starts_on" and not (d.name == "person" and P.formal(d.printed) and not P.formal(d.hers))
        local taken = look.ask("field:" .. d.name, d.text, { { value = "printed", label = "Take the printed one", chosen = newer or nil }, { value = "hers", label = "Keep it as it is", chosen = not newer or nil } })
        d.take = taken.value == "printed"
        if d.take then does.fields[d.of] = d.printed end
    end
end

-- One file holds one paper: the second on the same photo can be filed when it has one of its own. That goes for one of
-- this letter as for one that is in the library since last week, whose photo was chosen again: it is never written over
-- without a word. (A contract is an entry of its own, and can do without the photo.) `seen` has the `views` of the entries
-- before this one, the `files`, and which of them are `filed`.
local function look_at_file(look, seen)
    local v, first, there = look.v, nil, nil
    if v.kind == "contract" then return end
    local what = "photo"
    for n, file in ipairs(seen.files) do
        if file.kind ~= "text" and R.stands_on(v, n) then
            local filed, by = seen.filed[n], nil
            if file.kind == "pdf" then what = "PDF" end
            for _, one in ipairs(seen.views) do
                local e = one.entry
                if not by and (one.ticked or one.open) and not one.does.own_photo and R.PAPERS[e.kind] and e.kind ~= "contract" and R.stands_on(e, n) then by = e end
            end
            if filed and filed.by ~= v.n then there = there or filed elseif by then first = first or by else return end
        end
    end
    local own = { value = "photo", label = there and "Take a photo of its own" or "Take one photo of each", does = { what = "new", own_photo = true } }
    local same = (#v.files > 0 or #seen.files < 2) and "It is on the same " .. what .. " as " .. quoted(first and first.title or "") or "The AI did not say which " .. what .. " it is on"
    if not there then return first and look.ask("file", same .. ", and a " .. what .. " can be filed once.", { own }) end
    local new = there.carrier == R.KIND[v.kind].carrier and compare_paper(v, there.row, there.carrier) or nil
    -- (The record of one child is not that of another.)
    local whose, theirs = (v.kind == "id_document" or v.kind == "medical_record") and v.about and v.about[1], there.row.ownerId
    local fits = new and not (whose and theirs and whose ~= theirs) and #new.differs == 0 and (new.same > 0 or low(there.name) == low(v.title)) or false
    if fits and not new.news and v.on ~= true then
        look.say("file", "In the hub already: " .. quoted(there.name) .. ".")
        return look.nothing()
    end
    local adds = fits and new.news ~= nil
    look.ask("file", (adds and "In the hub already: " .. quoted(there.name) .. ". New: " .. new.news or quoted(there.name) .. " is filed on this " .. what .. " already, and a " .. what .. " can be filed once") .. ".", {
        { value = "over:" .. low(there.name), label = adds and "Add to it" or "Write this over it", chosen = adds or nil, does = { what = "new", over = adds and "" or there.carrier } }, own })
end

-- ---------------------------------------------------------------------------
-- All of a reading
-- ---------------------------------------------------------------------------

-- Whose an ID or a shift may be, as choices that name them: who lives here, and for a paper the grandparents as well.
local function whose_choices(people, field, children)
    local out = {}
    for _, first in ipairs({ children and true or false, not children }) do
        for _, p in ipairs(people) do if p.home and (p.role == "child") == first then out[#out + 1] = { value = low(p.short), label = p.short, set = field and { [field] = { p.id } } or nil, about = { p.id } } end end
    end
    for _, p in ipairs(field and R.family(people) or {}) do if not p.home then out[#out + 1] = { value = low(p.short), label = p.short, set = { [field] = { p.id } } } end end
    return out
end

-- What the hub notices about one entry (as FH.read.now gives it), what is asked, and what Save has to do about it:
--   { entry, notices, open, ticked, no_tick, past, does, also }
-- `entry` has what her answers and the hub have set, such as the hours of the last shift; `open` is the key of the first
-- question without an answer. `all` are the entries of the reading, and `seen` is what look_at_file has to know. (`unsure`,
-- see FH.read.one_each.)
function R.notices(entry, known, env, all, seen, unsure)
    local v = FH.util.copy(entry)
    v.answers, v.hers = v.answers or {}, v.hers or {}
    local look = looking(v)
    look.all, look.known, look.unsure = all, known, unsure or false
    if v.out and v.on ~= true then
        look.say("taken_out", "Taken out by the AI.")
        look.out.ticked = false
        return look.out
    end
    -- An Undo has left it where it is, because it was changed there meanwhile.
    local there, row = false, nil
    if v.stays then there, row = pcall(A.entry, v.stays[1], v.stays[2], nil, env.tax) end
    if there then
        local day = day_of(row.meta.date) or day_of(row.meta.due)
        look.say("stays", "It is still in the hub, where it was changed after it was saved: " .. quoted(row.name) .. (day and ", " .. D.short(day, env.today) or "") .. ".")
        look.nothing()
    elseif v.kind == "event" or v.kind == "todo" then
        local off_days = P.days_off(v)
        look_at_dated(look, known, env, all)
        P.look_at_days_off(look, known, env, off_days)
        P.look_at_last_part(look, known, env)
        P.look_at_who_has_it(look, env)
        -- "Until 31 March", and the letter does not say how often it comes: an entry of one day, and she is told.
        if v.repeats_until and not v.repeats and not v.ends_on and v.date and v.repeats_until > v.date and look.out.does.what == "new" and look.out.ticked and not v.change and not v.cancelled then
            look.say("until", "“Until " .. D.day_month(v.repeats_until) .. "” is not kept: the letter does not say how often it comes. Fill in “Repeats” if it does.")
        end
        local gone, does = {}, look.out.does
        local others = for_others(v, does, env)
        if others then look.say("others", others) end
        for _, item in ipairs({ does.item or look.there, look.there }) do gone[item.carrier .. ":" .. U.int(item.id)] = true end
        for _, one in ipairs(does.instead or {}) do gone[one.carrier .. ":" .. U.int(one.id)] = true end
        for _, one in ipairs(does.also or {}) do if one.item then gone[one.item.carrier .. ":" .. U.int(one.item.id)] = true end end
        for _, one in ipairs(look.those or look.out.open == "called" and look.asked or {}) do gone[one.carrier .. ":" .. U.int(one.id)] = true end
        -- (What she is asked about is not at the same time as itself.)
        for _, note in ipairs(look.out.notices) do
            for _, c in ipairs(note.question and note.choices or {}) do
                if c.does and c.does.item then gone[c.does.item.carrier .. ":" .. U.int(c.does.item.id)] = true end
            end
        end
        local busy = look.out.ticked and not v.cancelled and clash(v, known, env, gone) or nil
        if busy then look.say("clash", busy, true) end
    else
        if (v.kind == "id_document" or v.kind == "medical_record") and type(v.about) ~= "table" then
            local taken = look.ask("whose", "Whose is it?", whose_choices(env.people, "about", true))
            if taken and not v.hers.title then v.title = P.paper_title(v, env) end
        end
        if R.PAPERS[v.kind] and not look.stopped() then look_at_file(look, seen or { views = {}, files = {}, filed = {} }) end
        if v.kind == "contract" and v.worked and (v.worked.cancel_by or v.worked.ends_on) and v.ends_on then
            local unit = v.notice and v.notice_unit and (v.notice .. " " .. (v.notice == 1 and v.notice_unit:gsub("s$", "") .. "'s" or v.notice_unit .. "'") .. " notice") or nil
            local function day(iso) return D.day_month(iso) .. " " .. iso:sub(1, 4) end
            local text = v.worked.ends_on and "Its term was over on " .. day(v.worked.first) .. " and goes on. " or ""
            if v.worked.late then text = text .. "It is too late to cancel for " .. day(v.ends_on) .. (unit and " (" .. unit .. ")" or "") .. ", so it goes on. Next time cancel by " .. day(v.cancel_by) .. "."
            else text = text .. "It ends on " .. day(v.ends_on) .. (unit and ", " .. unit or "") .. (v.cancel_by and ": cancel by " .. day(v.cancel_by) or "") .. "." end
            look.say("term", text)
        end
        if not look.stopped() and look.out.does.what == "new" and not look.out.does.own_photo and not look.out.does.over then look_at_there(look, known, env) end
        local filed = not look.stopped() and look.out.does.what == "new" and not look.out.does.own_photo and not look.out.does.over and P.filed_already(v, known, seen)
        -- (Two vaccinations on one day: the next one of this is due on another day, or the hub knows of none.)
        if filed and v.kind == "medical_record" and v.next_due and v.next_due ~= day_of(meta(filed).next_due) and v.on ~= true then
            local taken = look.ask("there", quoted(filed.name) .. " is filed already. Is this the same paper?", { { value = "same", label = "The same", does = { what = "nothing" } }, { value = "new", label = "Another one" } })
            if taken and taken.value == "same" then look.out.ticked = false else filed = nil end
        elseif filed then
            look.say("there", "In the hub already: " .. quoted(filed.name) .. ".")
            look.nothing({ what = "nothing" })
        end
        if v.kind == "medical_record" and v.next_due and v.next_due >= env.today and (not filed or v.on) then
            local title = "Book: " .. (v.next_due_for or v.record_kind and v.record_kind ~= "other" and low(P.label_of("medical_record", "record_kind", v.record_kind)) or "the next appointment")
            -- (With the appointment in the letter there is nothing left to book.)
            local booked = false
            for _, e in ipairs(all or {}) do if e.n ~= v.n and (e.kind == "event" or e.kind == "todo") and not e.cancelled and not e.out and e.date == v.next_due then booked = true end end
            local taken = look.ask("book", "Next due on " .. D.day_month(v.next_due) .. " " .. v.next_due:sub(1, 4) .. ".", { { value = "add", label = "Add the to-do " .. quoted(title), chosen = not booked or nil }, { value = "none", label = "No to-do", chosen = booked or nil } })
            if taken.value == "add" then look.out.also = { kind = "todo", title = title, date = v.next_due, about = v.about } end
        end
    end
    if v.kind == "recipe" or v.kind == "shopping" or v.bring then
        local bad, check = W.contains(env, W.texts(v.title, v.lines or v.bring, v.steps))
        if bad then look.say("allergy", "Contains " .. bad .. ".") elseif check then look.say("allergy", check .. ".") end
    end
    local out = look.out
    if out.open then
        out.ticked = false
    elseif out.no_tick or out.yours then
        out.ticked = false
    elseif v.on ~= nil and not look.left then
        out.ticked = v.on
        -- Ticked by hand although it is there: then she wants one more.
        if v.on and out.does.what == "nothing" then out.does = { what = "new" } end
    end
    return out
end

-- What is asked and said once for all of it, above the entries. The answers are kept in side.answers, whom it is about in
-- side.about.
local function top(reading, views, known, env)
    local side, out = reading.side or {}, {}
    local answers = side.answers or {}
    local dated, named_one, shifts, first, last, on = 0, false, {}, nil, nil, {}
    for _, one in ipairs(views) do
        local v = one.entry
        if (v.kind == "event" or v.kind == "todo") and not v.out and v.on ~= false then
            dated = dated + 1
            named_one = named_one or not v.by_letter and (type(v.about) == "table" or v.all) or v.hers.about or type(v.with) == "table" or false
        end
        if v.kind == "event" and v.shift and v.date and not v.change and not v.cancelled and not v.out then
            shifts[#shifts + 1] = v
            first, last = first and first < v.date and first or v.date, last and last > (v.ends_on or v.date) and last or v.ends_on or v.date
            for i = 0, v.ends_on and math.min(D.diff(v.date, v.ends_on), 100) or 0 do on[D.add(v.date, i)] = true end
        end
    end
    if dated > 0 and not named_one then
        local roster = #shifts == dated
        local choices = whose_choices(env.people, nil, not roster)
        if not roster then choices[#choices + 1] = { value = "all", label = "Everyone", about = "all" } end
        out[#out + 1] = { key = "about", text = roster and "Whose is it?" or "Who is this letter about?", choices = choices, question = side.about == nil or nil }
    end
    -- What was on his calendar and is not on the roster any more.
    local whose, gone, days = shifts[1] and type(shifts[1].about) == "table" and shifts[1].about[1] or nil, {}, 0
    for _ in pairs(on) do days = days + 1 end
    for i = 0, whose and days > 2 and math.min(D.diff(first, last), 100) or -1 do
        local day = D.add(first, i)
        for _, item in ipairs(not on[day] and day >= env.today and known.on[day] or {}) do
            if item.owner_id == whose and R.shift_of(item.name, item.shift, env.people) then
                gone[#gone + 1] = ref(item)
                gone[#gone].day, gone[#gone].only = day, (item.repeats or item.part) and true or nil
            end
        end
    end
    if #gone > 0 then
        -- The answer is about these days: after a correction there may be others, and then she is asked again.
        local words, on_days = {}, {}
        for i, one in ipairs(gone) do words[i], on_days[i] = D.day_month(one.day), one.day end
        on_days = table.concat(on_days, ",")
        local choices = { { value = "off:" .. on_days, label = #gone == 1 and "Take it off" or "Take them off", does = { what = "off_all", items = gone } }, { value = "leave:" .. on_days, label = #gone == 1 and "Leave it" or "Leave them" } }
        local answer = nil
        for _, c in ipairs(choices) do if c.value == answers.gone then answer = c.value end end
        out[#out + 1] = { key = "gone", text = "The roster has nothing on " .. FH.shopping.names(words) .. ", the hub has " .. (#gone == 1 and "a shift" or "shifts") .. " there.", question = answer == nil or nil, answer = answer, choices = choices }
    end
    if reading.more then out[#out + 1] = { key = "more", text = "There is more on it" .. (reading.more_after and ", after " .. reading.more_after or "") .. ".", after = reading.more_after } end
    if reading.bins then out[#out + 1] = { key = "bins", text = "Bin days are not entered one by one. Type \226\128\156bins every other Wednesday\226\128\157 in the box." } end
    return out
end

-- "Choir on Tuesdays at 17:00, and from 2 February at 18:00": the second changes the first, which is not in the hub yet. The
-- series that a letter begins, as the hub will have them, each with the number of its entry as its id, below zero. (One
-- that is still a question counts: nothing is saved before it has an answer.)
local function begun(views, env, known)
    local out, may_be = {}, {}
    local function add(v)
        -- (Who goes along stands there as the event will have it.)
        local with, off = {}, P.days_off(v)
        for _, ids in ipairs({ type(v.about) == "table" and { unpack(v.about, 2) } or {}, type(v.with) == "table" and v.with or {} }) do
            for _, id in ipairs(ids) do with[#with + 1] = (H.person_in(env, id) or {}).short end
        end
        out[#out + 1] = { id = -v.n, name = v.title, description = "", categoryId = FH.core.carrier_id(env.tax, "event"), ownerId = type(v.about) == "table" and v.about[1] or v.whose,
            meta = { date = v.date, time = v.time, time_to = v.time_to, ends_on = v.ends_on, location = v.location, repeats = v.repeats, repeats_until = v.repeats_until, with = v.all and FH.rules.ALL_OF_US or #with > 0 and table.concat(with, ", ") or nil, skips = #off == 0 and v.not_on and #v.not_on > 0 and table.concat(v.not_on, ", ") or nil } }
        -- (Of several days in a row those that are off.)
        if #off > 0 then out[#out].off = {} end
        for _, day in ipairs(off) do out[#out].off[day] = true end
    end
    for _, one in ipairs(views) do
        -- (As it will be saved, with what she has answered.)
        local v = one.entry
        local block = v.ends_on and v.date and v.ends_on > v.date and not v.change and not v.old_date
        -- ("On the 1st and the 2nd bring a bike" is about two days of the camp from the 1st to the 5th.)
        for _, other in ipairs(block and views or {}) do
            local e = other.entry
            if other ~= one and other.does.what == "new" and e.kind == v.kind and e.ends_on and e.date and not e.cancelled and e.date <= v.date and e.ends_on >= v.ends_on and D.diff(e.date, e.ends_on) > D.diff(v.date, v.ends_on) and low(e.title) == low(v.title) then block = nil end
        end
        -- "The camp goes on until the 9th now", and on the 8th bring a bike: that day is one of it by then.
        for _, does in ipairs(one.ticked and v.kind == "event" and v.ends_on and not v.repeats and { one.does, unpack(one.does.also or {}) } or {}) do
            local it = does.item
            local moves = does.what == "move"
            local more = it and it.carrier == "event" and not it.repeats and not does.only and (moves and (does.ends_on or it.last and D.add(does.to, D.diff(it.first or it.date, it.last))) or (does.what == "change" or does.what == "add") and ((does.set or {}).ends_on or (does.fields or {}).ends_on)) or nil
            -- (What is off along with it is not there any more, either.)
            local gone = it and it.carrier == "event" and does.what == "off" and one.does.what == "move" and not does.days or nil
            -- "Until 12:15 now, and on the last day until 15:00": the hub has 15:00 for all of its days, and will not.
            local set = it and it.carrier == "event" and not it.repeats and not does.only and does.what == "change" and does.set or {}
            local anew = set.time or set.time_to or set.location
            local row = nil
            for _, item in ipairs((more or gone or anew) and it.date and known.on[it.date] or {}) do if item.carrier == "event" and U.int(item.id) == U.int(it.id) then row = item.row end end
            if row and (gone or moves or anew or more > (day_of(meta(row).ends_on) or day_of(meta(row).date) or more)) then
                local m = FH.util.copy(meta(row))
                if moves then m.date = does.to end
                m.ends_on = more or m.ends_on
                m.time_to = set.time_to or set.time and m.time and m.time_to and H.shifted(m.time_to, m.time, set.time) or m.time_to
                m.time, m.location = set.time or m.time, set.location or m.location
                out[#out + 1] = { id = row.id, name = row.name, description = row.description, categoryId = row.categoryId, ownerId = row.ownerId, meta = m, by = v.n, off = {}, gone = gone }
                for _, day in ipairs(P.days_off(v)) do out[#out].off[day] = true end
            end
        end
        if v.kind == "event" and (one.ticked or one.open) and one.does.what == "new" and not one.does.parts and (v.repeats or block) and v.date and not v.cancelled then
            -- (Where she is asked whether it changes something of the hub, it begins nothing before she says so.)
            local asks = false
            for _, note in ipairs(one.open and one.notices or {}) do
                for _, c in ipairs(note.key == one.open and note.choices or {}) do if c.does and c.does.what == "series" and c.does.item and c.does.item.id > 0 then asks = true end end
            end
            if not (v.change or v.old_date) then add(v) elseif not asks then may_be[#may_be + 1] = v end
        end
    end
    -- All are said to be changes, and the hub knows of none: the first one begins it, and so do those that begin beside it on
    -- another weekday or at another time.
    table.sort(may_be, function(a, b) return a.date < b.date or a.date == b.date and a.n < b.n end)
    for _, v in ipairs(may_be) do
        local there = false
        for _, row in ipairs(out) do
            local item = { date = row.meta.date, repeats = row.meta.repeats, time = row.meta.time, until_day = row.meta.repeats_until }
            local beside = side_by_side(item, v) and (not on_its_weekday(item, v) or v.time and item.time and v.time ~= item.time and v.date == item.date)
            if (item.until_day or v.date) >= v.date and not beside and P.same_name(v, row, env.people) then there = true end
        end
        if not there then add(v) end
    end
    return out
end
local function changes_one(v, series, env, found)
    local changes = v.kind == "event" and v.date and (v.change or v.cancelled or v.old_date or not v.repeats)
    -- ("It ends on 23 February", and no other day: that may be the one that begins here, when the hub has none that ends then.)
    local ends = v.kind == "event" and not v.date and v.change == "for_good" and found == "nothing" and (v.repeats_until or v.ends_on)
    local out = false
    for _, row in ipairs(series) do
        if -row.id == v.n or row.by == v.n then return false end
        if (changes or ends and row.meta.date <= ends) and P.same_name(v, row, env.people) then out = true end
    end
    return out
end

-- "Mondays at 15:00 from 1 February, and from the 22nd at 16:00 again", which is as the hub has it: so the first one is a
-- change as well, whether the letter calls it one or not. And both are where the hub has both of them already.
function P.changes_unsaid(all, known, env)
    for _, v in ipairs(all) do
        local have = P.days_there(v, known, env)
        for _, e in ipairs((v.repeats or have) and not v.cancelled and not v.out and all or {}) do
            -- ("Every weekday from 7:30 to 15:30, on Fridays until 13:00": on Fridays it begins at 7:30 as well.)
            if P.part_of_week(v, e, nil, have) then
                if not e.time and v.time and v.time < (e.time_to or "24") then e.time = v.time end
                if not e.time_to and v.time_to and v.time_to > (e.time or "") then e.time_to = v.time_to end
                e.location = e.location or v.location
            end
            if not e.change and P.part_of_week(v, e, true, have) then e.change = "for_good" end
        end
    end
    local function in_turn(v, e)
        return v.kind == "event" and e.kind == v.kind and v.repeats and e.repeats == v.repeats and v.date and e.date and e.date > v.date and not (v.cancelled or e.cancelled or v.out or e.out or v.shift or v.ends_on)
            and low(e.title) == low(v.title) and D.weekday_name(e.date) == D.weekday_name(v.date)
    end
    -- "On Thursdays from 21 January in hall 2, from 11 February in hall 3": the second is what becomes of the first.
    for _, v in ipairs(all) do
        for _, e in ipairs(v.repeats_until and {} or all) do
            if in_turn(v, e) and not e.change and v.location and e.location and not same_place(v.location, e.location) and (not v.time or not e.time or v.time == e.time) and FH.json.encode(v.about or {}) == FH.json.encode(e.about or {}) then e.change = "for_good" end
        end
    end
    local function has(part, one) return part.repeats == one.repeats and (not one.time or one.time == part.time) and not P.elsewhere(one, part) end
    for _, v in ipairs(all) do
        for _, e in ipairs(not v.change and all or {}) do
            for _, item in ipairs(in_turn(v, e) and (e.time or e.location) and P.series_of(v, known, env) or {}) do
                local on, part = P.next_of(item, v.date, true)
                local day, next_part = P.next_of(item, e.date, true)
                if on == v.date and item.same_name and part.date < v.date and e.change == "for_good" and has(part, e) then v.change = "for_good"
                elseif on == v.date and item.same_name and day == e.date and part ~= next_part and has(part, v) and has(next_part, e) then v.change, e.change = "for_good", "for_good" end
            end
        end
    end
end

-- "On Tuesdays from 26 January, and on 9 March in the pool": 9 March is no day of what comes on Thursdays now, and it will be
-- one. The series as they will be on the day of entry `i`, rows as R.known takes them, where only this letter puts them there.
function P.on_new_days(i, all, views, known, env)
    local v, rows = all[i], {}
    local day = v.old_date or v.date
    if v.kind ~= "event" or v.shift or not day or v.repeats or v.for_a_while or v.ends_on or v.change == "for_good" then return rows end
    local changes = {}
    for k, one in ipairs(views) do
        for _, does in ipairs(k ~= i and one.ticked and one.does.what == "series" and { one.does, unpack(one.does.also or {}) } or {}) do
            if (does.from or day) <= day and P.same_name(v, does.item, env.people) then changes[#changes + 1] = does end
        end
    end
    table.sort(changes, function(a, b) return (a.from or "") < (b.from or "") end)
    for _, item in ipairs(#changes > 0 and P.series_of(v, known, env) or {}) do
        local now = P.next_of(item, day, true) ~= day and P.as_changed(item, changes, day, env.today) or item
        local at, part = nil, nil
        if now ~= item then at, part = P.next_of(now, day, true) end
        if at == day and part.row then
            local row = FH.util.copy(part.row)
            row.off = {}
            rows[#rows + 1] = row
        end
    end
    return rows
end

-- Everything about a reading, { entries, side, letter_date, more, more_after, bins }, as it stands now and with what is in
-- the hub now: { entries = { what FH.read.notices gives for each }, top, open = { n, key }, ticked = how many, there, partial }.
-- `there` is true when all of it is in the hub already, `partial` when not all of the hub could be looked through. Pages draw this, and Save asks it again before it writes.
function R.view(reading, env)
    local all, out = {}, { entries = {}, ticked = 0 }
    for i, e in ipairs(reading.entries or {}) do all[i] = R.now(e, reading.side, env) end
    out.known, out.filed = R.known(env, all), R.filed(reading, env)
    if P.called(all, out.known, env) then out.known = R.known(env, all) end
    local there = #all > 0
    for _, v in ipairs(all) do P.without_its_days_off(v, all, out.known, env) end
    P.changes_unsaid(all, out.known, env)
    local used = {}
    -- The changes for good of days before that one, as they are ticked.
    local function changes_before(i)
        local v, found = all[i], {}
        for k, one in ipairs(v.date and not v.cancelled and (v.repeats or v.for_a_while or v.change == "for_good") and out.entries or {}) do
            if k ~= i and one.ticked and one.does.what == "series" and one.entry.kind == v.kind and (one.entry.date or v.date) < v.date then
                for _, does in ipairs({ one.does, unpack(one.does.also or {}) }) do
                    if (does.from or v.date) < v.date and P.same_name(v, does.item, env.people) then found[#found + 1] = does end
                end
            end
        end
        table.sort(found, function(a, b) return (a.from or "") < (b.from or "") end)
        return #found > 0 and found or nil
    end
    local function look_at(i, v, known, unsure)
        v.after = changes_before(i)
        out.entries[i] = R.notices(v, known, env, all, { views = { unpack(out.entries, 1, i - 1) }, files = reading.files or {}, filed = out.filed }, unsure)
        return out.entries[i]
    end
    for i, v in ipairs(all) do
        used[i] = out.known
        look_at(i, v, out.known)
    end
    -- (Once a letter is saved, what was left out is added by itself.)
    local series, with = reading.state ~= "saved" and begun(out.entries, env, out.known) or {}, nil
    for i, v in ipairs(all) do
        if changes_one(v, series, env, out.entries[i].does.what) then
            with = with or R.known(env, all, series)
            v = P.without_its_days_off(P.called_as(v, R.now(reading.entries[i], reading.side, env)), all, with, env)
            all[i], used[i] = v, with
            look_at(i, v, with)
        end
    end
    local by_day = {}
    for i, v in ipairs(all) do if v.date then by_day[#by_day + 1] = { day = v.date, i = i } end end
    table.sort(by_day, function(a, b) return a.day < b.day or a.day == b.day and a.i < b.i end)
    for _, one in ipairs(by_day) do if changes_before(one.i) then look_at(one.i, all[one.i], used[one.i]) end end
    local on_new_day = {}
    for i, v in ipairs(all) do
        local rows = P.on_new_days(i, all, out.entries, out.known, env)
        if #rows > 0 then
            on_new_day[i] = true
            for _, row in ipairs(series) do rows[#rows + 1] = row end
            used[i] = R.known(env, all, rows)
            look_at(i, v, used[i])
        end
    end
    R.one_each(out.entries, used, env, function(i, known, unsure, goes_on)
        all[i].goes_on = goes_on or all[i].goes_on
        return look_at(i, all[i], known, unsure)
    end, function()
        local new = begun(out.entries, env, out.known)
        return #new > 0 and R.known(env, all, new) or nil
    end)
    for i, v in ipairs(all) do
        local one = out.entries[i]
        -- (First the series, then its day.)
        for _, does in ipairs(on_new_day[i] and one.does.item and { one.does, unpack(one.does.also or {}) } or {}) do does.after = true end
        if one.ticked then out.ticked = out.ticked + 1 end
        if one.does.what ~= "nothing" or v.on == true then there = false end
        for _, note in ipairs(one.notices) do if note.key == "nothing_there" or note.key == "last" then there = false end end
    end
    out.top = top(reading, out.entries, out.known, env)
    for _, note in ipairs(out.top) do if note.question and not out.open then out.open = { key = note.key } end end
    for _, one in ipairs(out.entries) do if one.open and not out.open then out.open = { n = one.entry.n, key = one.open } end end
    out.there = there and not out.open and not out.known.partial or nil
    out.partial = out.known.partial
    return out
end

-- The list as it stands with her changes, one entry in a paragraph: this goes out with a correction, and she reads it in
-- the window before it does. No JSON, no ids.
function R.lines(reading, env)
    local out = {}
    for _, e in ipairs(reading.entries or {}) do
        local v = R.now(e, reading.side, env)
        local line = { U.int(v.n) .. ". " .. R.KIND[v.kind].label .. ": " .. v.title }
        for _, f in ipairs(R.KIND[v.kind].fields) do
            local value = v[f.name]
            if f.name == "about" and v.all then value = "everyone" end
            if value ~= nil and f.name ~= "title" and not f.hub then
                if type(value) == "table" then
                    local words = {}
                    for i, one in ipairs(value) do
                        local p = f.type == "people" and H.person_in(env, one)
                        words[i] = p and p.short or tostring(one)
                    end
                    value = table.concat(words, "; ")
                elseif f.type ~= "date" then value = said_as(f, value) end
                line[#line + 1] = "   " .. f.label .. ": " .. value
            end
        end
        if v.on == false or v.out and v.on ~= true then line[#line + 1] = "   (left out)" end
        out[#out + 1] = table.concat(line, "\n")
    end
    return table.concat(out, "\n")
end
