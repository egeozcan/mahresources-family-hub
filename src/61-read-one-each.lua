-- Several entries of a letter that are about one entry of the hub: "at 11:00 and at 16:00", and the play is there without a
-- time. Each is right by itself, and Save would lose one of the two: the hub's goes to one of them, and the others are new.
-- No writes here.
--
--   FH.read.one_each(views, known, env, again, begin)   looks through what FH.read.notices gave for all entries, with what each was
--                                                 looked at with, and has those that come second looked at again without
--                                                 what the first one takes. `again(i, known, unsure, goes_on)`:
--                                                 `unsure` when the letter has the one that is there as well, `goes_on` is
--                                                 the day on which the letter has it again after a gap. `begin()` gives what
--                                                 is known with the series that the letter begins

local R, P, U, D = FH.read, FH.read.parts, FH.ui, FH.dates
local contains, copy = FH.util.contains, FH.util.copy
local low = P.low

local function series_of(item) return item.row and type(item.row.meta) == "table" and item.row.meta.series or nil end
local GOES_IN = { add = true, change = true, move = true }

-- What of the hub an entry goes into, { carrier, id, round, item }; nil when it is new, or left out. (`at` is what is there
-- and has all of it.)
local function takes(one)
    local v, does = one.entry, one.does
    if v.out and v.on ~= true then return nil end
    if does.what == "fill" or does.what == "nothing" and does.id then return { carrier = does.carrier, id = does.id, name = does.name } end
    local at = does.what == "nothing" and one.at or (one.ticked or one.open) and GOES_IN[does.what] and does or nil
    return at and { carrier = at.item.carrier, id = at.item.id, round = at.only, item = at.item, part = at.part, name = at.item.name } or nil
end
-- What an entry may go into, by its question.
local function may_take(one)
    local out = {}
    for _, note in ipairs(one.open and not one.entry.cancelled and one.notices or {}) do
        for _, c in ipairs(note.question and note.choices or {}) do
            local does = c.does
            if does and does.item and (GOES_IN[does.what] or does.what == "nothing") then
                out[#out + 1] = { carrier = does.item.carrier, id = does.item.id, round = does.only, item = does.item, part = does.part, name = does.item.name, one = { entry = one.entry, does = does } }
            end
        end
    end
    return out
end
local function key_of(it) return it.carrier .. ":" .. U.int(it.id) .. ":" .. (it.round or it.item and it.item.one_of and "on " .. it.item.one_of or "") end

-- What a contact, a contract or an ID has once. (Another name or kind of it is only said in another way.)
local function said_once(kind)
    local out = {}
    for _, f in ipairs(R.KIND[kind].fields) do
        if f.of and f.type ~= "lines" and f.name ~= "details" and f.name ~= "provider" and not f.name:find("_kind$") then out[#out + 1] = f.name end
    end
    return out
end
local function same_value(name, a, b)
    return a == b or name == "phone" and P.same_number(a, b) or type(a) == "string" and type(b) == "string" and P.code(a) == P.code(b)
end

-- Why two entries cannot both go into one, in words about the first of them; nil when each only adds to it. What is on one
-- day of a camp goes into its text, and so does what else is said.
local function apart(a, b, today)
    local x, y = a.one.entry, b.one.entry
    if not a.item then
        if x.kind == "recipe" then return "" end
        for _, name in ipairs(said_once(x.kind)) do
            if x[name] ~= nil and y[name] ~= nil and not same_value(name, x[name], y[name]) then return type(x[name]) == "string" and not D.parse(x[name]) and "with " .. x[name] or "" end
        end
        return nil
    end
    -- (The end of a course is not what is said of its later part.)
    if a.part or b.part or a.one.does.just_end or b.one.does.just_end then return nil end
    if (x.kind == "todo" and not (x.repeats and y.repeats) or a.one.does.what == "move" or b.one.does.what == "move") and x.date and y.date and x.date ~= y.date then return "for " .. D.short(x.date, today) end
    if x.time and y.time and x.time ~= y.time then return "at " .. x.time end
    if x.location and y.location and not (x.maybe_there or y.maybe_there) and not P.same_place(x.location, y.location) then return x.location end
    if x.time == y.time and x.time_to and y.time_to and x.time_to ~= y.time_to then return "until " .. x.time_to end
    return nil
end

-- Whether `off` calls off what another entry goes into, on the day that one is about.
local function covers(off, it, v)
    for _, one in ipairs({ off, unpack(off.also or {}) }) do
        local item, day = one.item, it.part and v.date or it.item.date
        if item and item.carrier == it.carrier and U.int(item.id) == U.int(it.id) then
            if not day or not one.date then return true end
            -- (The first day of a camp that the letter has with its other days is one day of it.)
            -- (A round of what comes again and again is one day, however long that is which takes its place.)
            local last = v.ends_on and v.ends_on > day and not it.round and v.ends_on or day
            if one.days then return contains(one.days, day) and contains(one.days, last) end
            return day >= one.date and day <= (one.to or one.date == item.first and item.last or one.date)
        end
    end
    return false
end

-- Whether two are one in the hub, on the day `day`: the same entry, or parts of one series. (Of what comes every weekday the
-- Fridays and the Mondays are two, where the letter is about some of them, see src/61-read-weekdays.lua.)
local function same_one(a, b, day)
    if a.one_of and b.one_of and a.one_of ~= b.one_of or day and (a.one_of or b.one_of or D.weekday(day)) ~= D.weekday(day) then return false end
    local function key(item) return (item.series or ""):gsub("/%d$", "") end
    return a.carrier == b.carrier and (U.int(a.id) == U.int(b.id) or key(a) ~= "" and key(a) == key(b))
end
-- What of the hub an entry is about on some day or from it on: { { item, day } }.
local function about(one, for_good)
    local out, does = {}, one.does
    if one.entry.out and one.entry.on ~= true then return out end
    -- ("On Tuesdays at 17:00 from 16 February": is that instead of the one at 16:00? Not when that one is over by then.)
    for _, note in ipairs(for_good and one.open and does.what == "new" and one.notices or {}) do
        for _, c in ipairs(note.question and note.choices or {}) do
            local d = c.does
            if d and d.item and (GOES_IN[d.what] or d.what == "series") then out[#out + 1] = { item = d.item, day = d.only or one.entry.date } end
        end
    end
    if does.what == "nothing" then return one.at and { { item = one.at.item, day = one.at.only or one.entry.date } } or out end
    for _, d in ipairs((one.ticked or one.open) and (GOES_IN[does.what] or does.what == "series") and { does, unpack(does.also or {}) } or {}) do
        out[#out + 1] = { item = d.item, day = d.only or d.what == "series" and d.from or one.entry.date }
    end
    return out
end
-- After which day nothing is left of something, by an entry: { { item, on, for_good } }. `for_good`: the letter says that it
-- ends, and does not only list it until then.
local function ends_of(one)
    local out, does = {}, one.does
    for _, d in ipairs(one.ticked and { does, unpack(does.also or {}) } or {}) do
        local set, fields = d.set or {}, d.fields or {}
        if d.what == "ends" or d.what == "series" and d.on and not d.back then out[#out + 1] = { item = d.item, on = d.on, for_good = true }
        elseif GOES_IN[d.what] and not d.only then
            local on = set.repeats_until or fields.repeats_until or set.ends_on and d.item.last and set.ends_on < d.item.last and set.ends_on
            if on then out[#out + 1] = { item = d.item, on = on } end
        end
    end
    return out
end

-- "The camp moves", and one of its days as it was is called off: that goes along, and there is nothing to take off any more.
-- What is left of `does`, nil when it is nothing.
local function but_for(does, it)
    local left, fewer = {}, false
    for _, one in ipairs({ does, unpack(does.also or {}) }) do
        local its = one.item.carrier == it.carrier and U.int(one.item.id) == U.int(it.id)
        -- (Off for two weeks, and one of its rounds in these goes to another day: the others are off.)
        local days = its and one.days and it.round and contains(one.days, it.round) and {} or nil
        for _, day in ipairs(days and one.days or {}) do if day ~= it.round then days[#days + 1] = day end end
        if days then fewer = true end
        if days and #days > 0 or not days and not (its and one.only == it.round) then
            left[#left + 1] = FH.util.copy(one)
            left[#left].also = nil
            if days then left[#left].days, left[#left].date, left[#left].only = days, days[1], days[1] end
        end
    end
    if #left > 1 then left[1].also = { unpack(left, 2) } end
    return left[1], not fewer and #left == 1 + #(does.also or {})
end

-- Who keeps it: what is said to change, then what is there as it is, then who only adds something, then the first.
local RANK = { nothing = 1, add = 2, fill = 2, change = 3, move = 4 }
local function rank(one)
    if one.entry.change or one.entry.old_date then return 0 end
    -- (Of two people of one school the one with fewer things that differ is the one that is there.)
    return (RANK[one.does.what] or 5) + math.min(#(one.does.differs or {}), 9) / 10
end

function R.one_each(views, known, env, again, begin)
    -- What of the hub is not for an entry any more: { [i] = { what `takes` gives, … } }.
    local gone, asked = {}, {}
    local function without(i)
        local out = {}
        for k, v in pairs(known[i]) do out[k] = v end
        local function stays(id, carrier, round, series, name, day)
            for _, it in ipairs(gone[i]) do if it.carrier == carrier and (it.one_of or day) == day and (U.int(it.id) == U.int(id) and (carrier == "todo" or not it.round or it.round == round) or it.series and it.series == series or it.name and it.name == low(name) and U.int(id):sub(1, 1) ~= "-") then return false end end
            return true
        end
        out.on, out.todos = {}, {}
        for day, items in pairs(known[i].on) do
            out.on[day] = {}
            for _, item in ipairs(items) do if stays(item.id, item.carrier, item.first or item.date, series_of(item), item.name, D.weekday(day)) then table.insert(out.on[day], item) end end
        end
        for _, item in ipairs(known[i].todos) do if stays(item.id, "todo", nil, series_of(item), item.name) then table.insert(out.todos, item) end end
        out.series = {}
        for _, item in ipairs(known[i].series) do if stays(item.id, item.carrier, nil, series_of(item), item.name, item.one_of) then table.insert(out.series, item) end end
        out.singles = {}
        for _, item in ipairs(known[i].singles or {}) do if stays(item.id, item.carrier, item.date, nil, item.name) then table.insert(out.singles, item) end end
        for key, carrier in pairs({ institutions = "institution", persons = "person", contracts = "contract", id_documents = "id_document", recipes = "recipe" }) do
            out[key] = {}
            for _, row in ipairs(known[i][key] or {}) do if stays(row.id, carrier, nil) then table.insert(out[key], row) end end
        end
        return out
    end
    local function leave(i, it, text)
        gone[i] = gone[i] or {}
        table.insert(gone[i], it)
        local one = again(i, without(i))
        if one.does.what == "new" and not one.open then
            one.does.one_more = true
            for k = #one.notices, 1, -1 do if one.notices[k].key == "nothing_there" then table.remove(one.notices, k) end end
            table.insert(one.notices, 1, { key = "one_more", text = text .. " This is a new one." })
        end
    end
    local function name_of(it) return "\226\128\156" .. FH.actions.brief(it.name) .. "\226\128\157" end

    local function another(why) return why ~= "" and " in the hub is the one " .. why .. "." or " in the hub is another one of this letter." end

    -- "17:00 is off" and "at 19:00": what is off is no longer there to be changed. Each entry once.
    local function look_at_off(off, it, looked)
        local one, does = it.one, it.one.does
        local rest, all_left = nil, true
        -- (One of its days where it is by then.)
        local its = does.what == "move" and does.ends_on and off.entry.date
        if its and its >= does.to and (off.entry.ends_on or its) <= does.ends_on then return end
        if does.what == "move" then rest, all_left = but_for(off.does, it) end
        if does.what ~= "nothing" and it.item and covers(off.does, it, one.entry) then
            local set, fields = does.set or {}, does.fields or {}
            looked[one] = true
            if not it.part and (one.entry.on == true or does.what == "move" or set.time or set.location or fields.time or fields.location) then
                leave(it.i, it, name_of(it) .. (it.item.time and " " .. it.item.time or "") .. " is called off in this letter.")
            else
                one.does, one.ticked = { what = "nothing" }, false
                table.insert(one.notices, 1, { key = "one_more", text = name_of(it) .. " is called off in this letter." })
            end
        elseif not all_left then
            looked[off] = true
            off.does, off.ticked = rest or { what = "nothing" }, rest ~= nil
            table.insert(off.notices, 1, { key = "one_more", text = name_of(it) .. " goes to another day in this letter." })
        end
    end

    -- What the letter does not say of one that comes after the end is as before.
    local function goes_on_as(one, item)
        local v, said = one.entry, {}
        if one.does.what ~= "new" or one.open then return end
        if v.change == "for_good" and not v.repeats and v.date and item.repeats then v.repeats, said[1] = item.repeats, FH.hub.repeats_label(item.repeats, v.date) end
        if not v.time and item.time then v.time, v.time_to, said[#said + 1] = item.time, v.time_to or item.time_to, item.time end
        if not v.location and (item.location or "") ~= "" then v.location, said[#said + 1] = item.location, item.location end
        if #said > 0 then one.notices[1].text = one.notices[1].text:gsub("%.$", "") .. ", as before: " .. table.concat(said, ", ") .. "." end
    end

    -- "Ends on 16 February", and something of that name after it: that is a new one. Where the letter only lists it, from 1 to 5
    -- and from 8 to 12 February, it does not end in between: what is off are the days between. (`goes_on`)
    local function look_after(i, looked)
        local function lasts(v) return v.repeats or v.ends_on or v.change == "for_good" end
        for _, over in ipairs(ends_of(views[i])) do
            -- With "again from 2 March to 30 March" in it, the 9th is one of these: of the one that is there, or of the new one.
            local again_from, comes = nil, nil
            for k, one in ipairs(views) do
                local v = one.entry
                if k ~= i and lasts(v) and v.date and v.date > over.on and not v.cancelled and (low(v.title) == low(over.item.name) or low(v.title) == low(views[i].entry.title)) then
                    if one.does.what == "new" and one.ticked and v.repeats and not (comes and comes[1] <= v.date) then comes = { v.date, v.repeats_until, k = k }
                    elseif not again_from or v.date < again_from then again_from = v.date end
                end
            end
            -- (In the order of their days: what begins it again comes before what changes in that.)
            local goes_on, order = nil, {}
            for k in ipairs(views) do order[k] = k end
            table.sort(order, function(a, b)
                local x, y = views[a].entry.date or "", views[b].entry.date or ""
                return x < y or x == y and a < b
            end)
            for _, k in ipairs(order) do
                local one = views[k]
                for _, it in ipairs(k ~= i and not looked[one] and about(one, over.for_good) or {}) do
                    local long = lasts(one.entry)
                    local its = not over.for_good and not long and again_from and it.day and it.day >= again_from
                    if it.day and it.day > over.on and same_one(it.item, over.item, it.day) and not looked[one] and not its then
                        if over.for_good or not long then
                            looked[one] = true
                            if comes and comes.k ~= k and it.day >= comes[1] and not (comes[2] and it.day > comes[2]) then known[k] = begin() or known[k] end
                            leave(k, { carrier = it.item.carrier, id = it.item.id, name = low(it.item.name), one_of = over.item.one_of }, name_of(it.item) .. " ends on " .. D.day_month(over.on) .. " in this letter.")
                            if views[k].does.what == "new" then views[k].does.ended = { id = over.item.id, on = over.on } end
                            goes_on_as(views[k], it.item)
                            local now = views[k]
                            if now.does.what == "new" and now.ticked and now.entry.repeats and not comes then comes = { now.entry.date, now.entry.repeats_until, k = k } end
                        elseif not goes_on or it.day < goes_on then goes_on = it.day end
                    end
                end
            end
            if goes_on and not over.for_good and not looked[views[i]] then
                looked[views[i]] = true
                again(i, known[i], nil, goes_on)
            end
        end
    end

    -- "From 26 January at 17:00 in hall 5", and on 9 February something else: Save changes the series first, and the 9th is then
    -- as the others are, but for what the letter says of it (`after`). So a day "at 16:00, as ever" is no longer there already.
    local function as_the_others(one)
        local does, v = one.does, one.entry
        -- (Ticked by hand while it was there already it is no second one either.)
        local there = does.what == "nothing" and v.on == nil and not v.out or does.what == "new" and v.on == true
        local its = there and one.at or one.ticked and GOES_IN[does.what] and does or {}
        for _, other in ipairs(its.only and views or {}) do
            for _, series in ipairs(other ~= one and other.ticked and other.does.what == "series" and { other.does, unpack(other.does.also or {}) } or {}) do
                if same_one(series.item, its.item, its.only) and not series.repeats and (series.from or "") <= its.only and not (series.on and series.on < its.only) then
                    local now, set, said = series.set or {}, copy(its.set or {}), {}
                    if now.time and v.time and now.time ~= v.time then set.time, set.time_to = v.time, v.time_to end
                    if now.time_to and v.time_to then set.time_to = v.time_to end
                    if now.location and v.location and not v.maybe_there then set.location = v.location end
                    if now.time and not v.time then said[1] = now.time end
                    if now.location and not v.location then said[#said + 1] = now.location end
                    if (series.fields or {}).bring then said[#said + 1] = "what to bring" end
                    if (series.fields or {}).details then said[#said + 1] = "more about it" end
                    if not there or next(set) then
                        if there then
                            one.ticked = true
                            for _, note in ipairs(one.notices) do if note.key == "there" then note.text = "Only on " .. D.short(its.only, env.today) .. ": " .. (set.time or set.location) .. ", and not as the others from " .. D.short(series.from, env.today) .. " on." end end
                        elseif #said > 0 then
                            table.insert(one.notices, { key = "as_others", text = "As the others from " .. D.short(series.from, env.today) .. " on: " .. FH.shopping.names(said) .. "." })
                        end
                        one.does = copy(its)
                        one.does.what, one.does.set, one.does.fields, one.does.after = (there or does.what == "add" and next(set)) and "change" or does.what, set, its.fields or {}, true
                        does, its, there = one.does, one.does, false
                    end
                end
            end
        end
    end

    -- Until nothing is taken twice. (Each time something of the hub is out for one of them.)
    for _ = 1, 20 do
        local by, order, looked = {}, {}, {}
        for i, one in ipairs(views) do
            local it = takes(one)
            if it then
                it.one, it.i = one, i
                local key = key_of(it)
                if not by[key] then
                    by[key] = {}
                    order[#order + 1] = key
                end
                table.insert(by[key], it)
            end
        end
        for i in ipairs(views) do look_after(i, looked) end
        for _, off in ipairs(next(looked) and {} or { unpack(views) }) do
            for _, key in ipairs(off.ticked and off.does.what == "off" and order or {}) do
                for _, it in ipairs(by[key]) do
                    if it.one ~= off and not looked[off] and not looked[it.one] then look_at_off(off, it, looked) end
                end
            end
        end
        for _, key in ipairs(next(looked) and {} or order) do
            local all, kept = by[key], {}
            table.sort(all, function(a, b)
                local x, y = rank(a.one), rank(b.one)
                if x ~= y then return x < y end
                return a.i < b.i
            end)
            for _, it in ipairs(all) do
                local why, first = nil, nil
                for _, other in ipairs(kept) do
                    if not why then why, first = apart(other, it, env.today), other end
                end
                if not why then kept[#kept + 1] = it
                elseif it.one.does.what ~= "nothing" then
                    looked[it.one] = true
                    leave(it.i, it, name_of(it) .. another(why))
                elseif first.one.does.what ~= "nothing" and not asked[first.i] then
                    -- "14:00 instead", and the letter has the one at 10:00 as well: is it a change?
                    looked[first.one], asked[first.i] = true, true
                    again(first.i, known[first.i], true)
                end
            end
            by[key] = kept
        end
        -- Who is asked "Is it this one?" is not asked about what another entry has.
        for i, one in ipairs(next(looked) and {} or { unpack(views) }) do
            for _, it in ipairs(asked[i] and {} or may_take(one)) do
                for _, other in ipairs(not looked[one] and by[key_of(it)] or {}) do
                    local why = other.i ~= i and not other.one.open and apart(other, it, env.today)
                    if why and not looked[one] then
                        looked[one] = true
                        leave(i, it, name_of(it) .. another(why))
                    end
                end
            end
        end
        if not next(looked) then break end
    end
    for _, one in ipairs(views) do as_the_others(one) end
end
