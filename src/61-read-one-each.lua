-- Several entries of a letter that are about one entry of the hub: "at 11:00 and at 16:00", and the play is there without a
-- time. Each is right by itself, and Save would lose one of the two: the hub's goes to one of them, and the others are new.
-- No writes here.
--
--   FH.read.one_each(views, known, env, again)   looks through what FH.read.notices gave for all entries, with what each was
--                                                 looked at with, and has those that come second looked at again without
--                                                 what the first one takes

local R, P, U, D = FH.read, FH.read.parts, FH.ui, FH.dates
local contains = FH.util.contains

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
local function key_of(it) return it.carrier .. ":" .. U.int(it.id) .. ":" .. (it.round or "") end

-- What a contact, a contract or an ID has once.
local ONCE = { "phone", "email", "address", "customer_number", "number", "contact_person", "amount", "starts_on", "ends_on", "expires_on" }
local function same_value(name, a, b)
    return a == b or name == "phone" and P.same_number(a, b) or type(a) == "string" and type(b) == "string" and P.code(a) == P.code(b)
end

-- Why two entries cannot both go into one, in words about the first of them; nil when each only adds to it. What is on one
-- day of a camp goes into its text, and so does what else is said.
local function apart(a, b, today)
    local x, y = a.one.entry, b.one.entry
    if not a.item then
        if x.kind == "recipe" then return "" end
        for _, name in ipairs(ONCE) do
            if x[name] ~= nil and y[name] ~= nil and not same_value(name, x[name], y[name]) then return type(x[name]) == "string" and not D.parse(x[name]) and "with " .. x[name] or "" end
        end
        return nil
    end
    if a.part or b.part then return nil end
    if (x.kind == "todo" or a.one.does.what == "move" or b.one.does.what == "move") and x.date and y.date and x.date ~= y.date then return "for " .. D.short(x.date, today) end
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
            if one.days then return contains(one.days, day) end
            return day >= one.date and day <= (one.to or one.date == item.first and item.last or one.date)
        end
    end
    return false
end

-- "The camp moves", and one of its days as it was is called off: that goes along, and there is nothing to take off any more.
-- What is left of `does`, nil when it is nothing.
local function but_for(does, it)
    local left = {}
    for _, one in ipairs({ does, unpack(does.also or {}) }) do
        if not (one.item.carrier == it.carrier and U.int(one.item.id) == U.int(it.id) and one.only == it.round) then
            left[#left + 1] = FH.util.copy(one)
            left[#left].also = nil
        end
    end
    if #left > 1 then left[1].also = { unpack(left, 2) } end
    return left[1], #left == 1 + #(does.also or {})
end

-- Who keeps it: what is said to change, then what is there as it is, then who only adds something, then the first.
local RANK = { nothing = 1, add = 2, fill = 2, change = 3, move = 4 }
local function rank(one) return (one.entry.change or one.entry.old_date) and 0 or RANK[one.does.what] or 5 end

function R.one_each(views, known, env, again)
    -- What of the hub is not for an entry any more: { [i] = { what `takes` gives, … } }.
    local gone, asked = {}, {}
    local function without(i)
        local out = {}
        for k, v in pairs(known[i]) do out[k] = v end
        local function stays(id, carrier, round)
            for _, it in ipairs(gone[i]) do if it.carrier == carrier and U.int(it.id) == U.int(id) and (carrier == "todo" or not it.round or it.round == round) then return false end end
            return true
        end
        out.on, out.todos = {}, {}
        for day, items in pairs(known[i].on) do
            out.on[day] = {}
            for _, item in ipairs(items) do if stays(item.id, item.carrier, item.first or item.date) then table.insert(out.on[day], item) end end
        end
        for _, item in ipairs(known[i].todos) do if stays(item.id, "todo", nil) then table.insert(out.todos, item) end end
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
            table.insert(one.notices, 1, { key = "one_more", text = text .. " This is a new one." })
        end
    end
    local function name_of(it) return "\226\128\156" .. FH.actions.brief(it.name) .. "\226\128\157" end

    local function another(why) return why ~= "" and " in the hub is the one " .. why .. "." or " in the hub is another one of this letter." end

    -- "17:00 is off" and "at 19:00": what is off is no longer there to be changed. Each entry once.
    local function look_at_off(off, it, looked)
        local one, does = it.one, it.one.does
        local rest, all_left = nil, true
        if does.what == "move" then rest, all_left = but_for(off.does, it) end
        if does.what ~= "nothing" and it.item and covers(off.does, it, one.entry) then
            local set, fields = does.set or {}, does.fields or {}
            looked[one] = true
            if not it.part and (does.what == "move" or set.time or set.location or fields.time or fields.location) then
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
        for _, off in ipairs({ unpack(views) }) do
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
        if not next(looked) then return end
    end
end
