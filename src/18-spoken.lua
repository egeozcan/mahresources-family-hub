-- FH.capture, whole sentences: what somebody says rather than writes. "We need to buy milk", "there is no
-- bread", "9 Jan Theo judo 10:00, Lena drums 13:00", "antibiotics 8am and 8pm until 30 Dec". Each is put as
-- the shorter line that says the same, and read once more. Pure, like the rest.

local C, R = FH.capture, FH.when
local words_of, date_at, time_at, set_of = R.words_of, R.date_at, R.time_at, R.set_of

local function with(opts, more)
    local own = {}
    for key, value in pairs(opts) do own[key] = value end
    for key, value in pairs(more) do own[key] = value end
    return own
end

-- ---------------------------------------------------------------------------
-- What there is to buy
-- ---------------------------------------------------------------------------

local NEEDS = { "need to", "have to", "must", "should", "ought to", "gotta", "got to", "want to", "still need to", "still have to", "really need to", "also need to", "also have to", "remember to", "please" }
-- "Buy milk" of "we need to buy milk", or nil.
local function to_buy(text)
    local bare = text:gsub("^%s*[wW][eE]%s+", ""):gsub("^%s*[iI]%s+", "")
    local lower = bare:lower()
    for _, lead in ipairs(NEEDS) do
        local at = lower:match("^%s*" .. lead .. "%s+()[bg][ue][yt]%s+%S")
        if at then return bare:sub(at) end
    end
    return nil
end

local NONE = { "we have no more ", "we have no ", "we've no more ", "we've no ", "we've got no ", "we got no ", "there is no more ", "there is no ", "there's no more ", "there's no ", "there are no more ", "there are no ",
    "we don't have any more ", "we don't have any ", "we dont have any ", "there isn't any more ", "there isn't any ", "there aren't any ", "we haven't any ", "we haven't got any ", "last " }
-- "Butter" of "we have no more butter", or nil. "There is no school on Friday" is nothing to buy.
local function gone(text)
    local line = text:gsub("\226\128\153", "'"):gsub("[%.!%s]+$", "")
    local lower = line:lower()
    for _, lead in ipairs(NONE) do
        if lower:sub(1, #lead) == lead then
            local thing = line:sub(#lead + 1):gsub("%s+[lL]eft$", ""):gsub("%s+[aA]ny%s?more$", ""):gsub("%s+[aA]t home$", "")
            if lead == "last " then
                -- "Last roll of toilet paper", "last of the milk"
                thing = thing:match("^%a+%s+of%s+(.+)$") or thing:match("^of%s+(.+)$") or ""
                thing = thing:gsub("^[tT]he%s+", "")
            end
            return thing ~= "" and #thing < 40 and thing or nil
        end
    end
    return nil
end

-- What is to buy in such a sentence, for a field that is about nothing else; other words as they are.
function C.spoken_thing(text)
    local buy, none = to_buy(text), gone(text)
    return buy and buy:gsub("^%a+%s+", "") or none or text
end

-- ---------------------------------------------------------------------------
-- Two things on one day
-- ---------------------------------------------------------------------------

local function raw_of(w, from, to)
    local out = {}
    for i = from, to do out[#out + 1] = w[i].raw end
    return table.concat(out, " ")
end

-- "9 Jan Theo judo 10:00, Lena drums 13:00": the parts, each with the day, or nil. A bare number counts as
-- a time where it ends the part, and somebody is named in front.
local function same_day(text, opts)
    if #text > 160 or text:find('[%?!"\n:;]%s') or text:find("\226\128[\156\158]") or not (text:find(",", 1, true) or text:lower():find("%sand%s")) then return nil end
    local parts = {}
    local list = text:gsub("%s+[aA][nN][dD]%s+", ",") .. ","
    for piece in list:gmatch("%s*([^,]*)%s*,") do
        if piece ~= "" then parts[#parts + 1] = piece end
    end
    if #parts < 2 or #parts > 4 then return nil end
    local day, lines, bare = nil, {}, false
    for n, part in ipairs(parts) do
        local w, rest = words_of(part), {}
        local i = 1
        while w[i] do
            local iso, long = date_at(w, i, opts.today)
            if iso and not time_at(w, i) then
                -- Each on a day of its own is read elsewhere.
                if day then return nil end
                day = iso
                if #rest > 0 and (rest[#rest].key == "on" or rest[#rest].key == "at") then table.remove(rest) end
                i = i + long
            else
                rest[#rest + 1] = w[i]
                i = i + 1
            end
        end
        if #rest < 2 then return nil end
        local timed = false
        for k = 1, #rest do timed = timed or time_at(rest, k) ~= nil end
        local named = C.person_named(opts.people, rest[1].key)
        if not timed then
            local hour = tonumber((rest[#rest].key:match("^%d%d?$")))
            if not named or not hour or hour < 7 or hour > 21 or #rest < 3 then return nil end
            bare = true
            rest[#rest] = { raw = hour .. ":00", key = hour .. ":00" }
        elseif not (named or n > 1 and #rest < 4) and not C.is_event(rest[#rest].key) then
            local known = false
            for _, word in ipairs(rest) do known = known or C.SPORTS[word.key] or C.is_event(word.key) or C.person_named(opts.people, word.key) ~= nil end
            if not known then return nil end
        end
        lines[n] = raw_of(rest, 1, #rest)
    end
    if not day and not opts.day and bare then return nil end
    local out = {}
    for n, line in ipairs(lines) do
        out[n] = C.parse((day and FH.dates.short(day, opts.today) .. " " or "") .. line, with(opts, { single = true }))
        local read = out[n]
        if (read.kind ~= "event" and read.kind ~= "todo") or not read.time or not read.date or read.more or read.also or read.repeats or read.hint or read.unread then return nil end
        if read.kind == "todo" and n > 1 and out[1].kind == "event" and not read.person_id then return nil end
    end
    local first = table.remove(out, 1)
    first.more = out
    return first
end

-- ---------------------------------------------------------------------------
-- Medicine
-- ---------------------------------------------------------------------------

local DAYTIMES = { "morning and evening", "mornings and evenings", "morning, noon and evening", "morning, noon and night", "morning and night", "morning, lunch and evening", "before breakfast", "with meals", "after meals", "before bed", "at bedtime", "in the morning", "in the evening" }
-- "Theo antibiotics 8am and 8pm until 30 Dec": every day until then, one for each time.
local function doses(text, opts)
    local w = words_of(text)
    if #text > 120 or text:find("\n") or not C.takes_medicine(w) then return nil end
    local lower = " " .. text:lower()
    if lower:find("%severy") or lower:find("%sdaily") or lower:find("%stwice") or lower:find("%stimes") or lower:find("%sonce") then return nil end
    local till = nil
    for i = 2, #w - 1 do
        if (w[i].key == "until" or w[i].key == "till" or w[i].key == "til" or w[i].key == "for" and w[i + 1].key:find("^%d+$") and w[i + 2] and w[i + 2].key:find("^days?$")) then till = till or i end
    end
    if not till or w[till].key ~= "for" and not date_at(w, till + 1, opts.today) then return nil end
    local what, times, i = {}, {}, 1
    while i < till do
        local iso, long = time_at(w, i)
        if iso then
            times[#times + 1] = iso
            i = i + long
        else
            what[#what + 1] = w[i]
            i = i + 1
        end
    end
    while #what > 1 and (what[#what].key == "and" or what[#what].key == "at" or what[#what].key == "&") do table.remove(what) end
    local head, tail = raw_of(what, 1, #what):gsub(",%s*$", ""), raw_of(w, till, #w)
    if #times < 2 then
        for _, words in ipairs(#times == 0 and DAYTIMES or {}) do
            if lower:find(" " .. words .. " ", 1, true) then
                local read = C.parse(head .. " every day " .. tail, opts)
                return read.repeats and read or nil
            end
        end
        return nil
    end
    if #times > 4 or head:find("%sand%s") then return nil end
    local out = {}
    for n, time in ipairs(times) do
        out[n] = C.parse(head .. " every day at " .. time .. " " .. tail, with(opts, { single = true }))
        if not out[n].repeats or not out[n].time then return nil end
    end
    local first = table.remove(out, 1)
    first.more = out
    return first
end

-- ---------------------------------------------------------------------------

-- Who comes to lunch: "Kellers for lunch Sunday". For dinner it may be a dish, and is asked, see `may_be_guests`.
local function by_name(w)
    local first = w[1] and (w[1].key == "the" or w[1].key == "our") and 2 or 1
    return w[first] and w[first].raw:find("^%u%l+s$") and not (C.is_dish(w[first].key) or C.is_dish((w[first].key:gsub("s$", ""))) or C.staple(w[first].key)) and w[first + 1] and w[first + 1].key == "for" and w[first + 2] and w[first + 2].key or nil
end
local LUNCH = set_of("lunch brunch breakfast coffee cake tea")

-- "Packed lunch for Lena tomorrow", "make Theo's lunch", "lunch boxes for Friday": somebody has to make it, and nobody
-- is asked to lunch.
local function lunch_to_make(w)
    -- "School trip Tuesday, bring a packed lunch" is a trip.
    for i = 1, math.min(#w, 2) do
        local word, behind = w[i], w[i + 1] and w[i + 1].key or ""
        if i == 2 and w[1].key ~= "make" and w[1].key ~= "pack" and w[1].key ~= "prepare" and w[1].key ~= "the" then break end
        if word.key:find("^lunchbox") or word.key == "lunch" and behind:find("^box") or word.key == "packed" and behind:find("^lunch") then return true end
    end
    local meal = #w > 1 and w[1].key == "make" and w[#w].key
    return meal and (meal == "lunch" or meal == "breakfast" or meal == "sandwiches") or false
end

-- What was done, by its verb. Not what leaves something to do: "Theo lost his jacket", "Jonas left the light on".
local DID = set_of("ate saw found made built burnt burned fell won sang swam ran drove slept wrote drew threw caught met took went did stayed danced played watched laughed cooked baked visited climbed "
    .. "jumped walked hiked skated cuddled giggled spotted discovered rode hid learned learnt tried spent stood sat")
local GOT = set_of("lost stuck soaked wet caught muddy")
local BETWEEN = set_of("all both then just finally even almost nearly really actually")
local WE = set_of("we everyone everybody")
local MOMENT, GOOD = set_of("day evening afternoon morning night weekend holiday holidays time"), set_of("best worst lovely great wonderful nice perfect funny crazy terrible awful fantastic amazing brilliant cosy magical")
local ENDS = "[,!%.;:]$"
-- "We got lost on the way to the lake", "Jonas burnt the pancakes and we ate them anyway", "what a day, everyone ill",
-- "best day of the holidays so far", "Theo's joke: ...". Only where no day is ahead.
local function tells_of(text, w, opts)
    if #w < 3 then return false end
    for i = 1, #w do
        local on = date_at(w, i, opts.today)
        if on and on > opts.today then return false end
    end
    local lower = text:lower():gsub("\226\128\153", "'")
    for _, words in ipairs({ "^funny%s+thing%s", "^joke%s*:", "'s%s+joke%s*:", "'s%s+joke%s+of%s+the%s+day%s*:", "^quote%s*:" }) do if lower:find(words) then return true end end
    if w[1].key == "what" and w[2].key == "a" and MOMENT[w[3].key] then return true end
    if GOOD[w[1].key] and MOMENT[w[2].key] and (w[2].raw:find(ENDS) or lower:find("%sso%s+far%p*$") or lower:find("%sever%p*$")) then return true end
    if lower:find("%?%p*$") then return false end
    -- "Theo fell, call Helga"
    for i = 2, #w do
        if (w[i - 1].raw:find(ENDS) or w[i - 1].key == "and" or w[i - 1].key == "so" or w[i - 1].key == "then") and C.begins_job({ w[i], w[i + 1] }) then return false end
    end
    for i = 1, #w do if C.TROUBLE[w[i].key] or w[i].key == "please" or w[i].key == "must" or w[i].key == "need" or w[i].key == "needs" or w[i].key == "should" then return false end end
    local at = (WE[w[1].key] or C.person_named(opts.people, w[1].key) and w[1].raw:find("%a$")) and 2 or w[1].key == "the" and (w[2].key == "kids" or w[2].key == "children" or w[2].key == "boys" or w[2].key == "girls") and 3 or nil
    if at and w[at + 1] and w[at].key == "and" and C.person_named(opts.people, w[at + 1].key) then at = at + 2 end
    while at and w[at] and BETWEEN[w[at].key] do at = at + 1 end
    if not at or not w[at] or not w[at + 1] then return false end
    return DID[w[at].key] or w[at].key == "got" and GOT[w[at + 1].key] or false
end

-- "Feed the neighbours' cat 24 to 30 December" is to be done on each of these days.
local EACH_DAY = set_of("feed water walk empty air")

-- "Chicken and rice Sunday": what is cooked, and what goes with it. "Milk and eggs Friday" is to buy.
local PLATE = set_of("chicken salmon beef pork lamb fish cod trout tuna prawns sausages sausage steak tofu mince rice potatoes potato noodles couscous vegetables veg veggies spinach lentils beans dumplings gnocchi halloumi")
local TO_BUY = set_of("milk butter juice water coffee flour sugar yoghurt yogurt cereal bananas apples oats honey jam")
local function a_plate(title)
    local plate, n = false, 0
    local list = title:lower():gsub("%s+with%s+", " and ") .. " and "
    for item in list:gmatch("(.-)%s+and%s+") do
        local last = item:match("(%S+)$")
        if not last or TO_BUY[last] or #words_of(item) > 2 or not (PLATE[last] or C.goods(item)) then return false end
        plate, n = plate or PLATE[last] or false, n + 1
    end
    return plate and n == 2
end

-- "Put the washing on tonight": the "on" is what is done with it, and not the day's.
local PUTS = set_of("put turn switch leave keep")
local function put_on(text)
    local before, day, behind = text:match("^(%a+%s+%a+%s+%a.-%s+on)%s+(%a+)(.*)$")
    if not before or not PUTS[before:lower():match("^%a+")] or not ({ tonight = true, tomorrow = true, today = true })[day:lower()] or #words_of(before) > 6 then return nil end
    return day .. " " .. before .. behind
end

-- "Jonas swapped to early on Monday" is his early shift on the Monday that comes.
local TO_SHIFT = { early = "early shift", earlies = "early shift", late = "late shift", lates = "late shift", night = "night shift", nights = "night shift" }
local function to_shift(text, opts)
    local w = words_of(text)
    local at = w[2] and w[2].key == "has" and 3 or 2
    if #w < at + 2 or not (w[at].key == "swapped" or w[at].key == "changed" or w[at].key == "switched") or not C.person_named(opts.people, w[1].key) then return nil end
    if w[at + 1].key ~= "to" then return nil end
    local kind = w[at + 2].key == "an" and at + 3 or w[at + 2].key == "a" and at + 3 or w[at + 2].key == "the" and at + 3 or at + 2
    local shift = w[kind] and TO_SHIFT[w[kind].key]
    if not shift then return nil end
    local next_one = w[kind + 1] and w[kind + 1].key:find("^shifts?$") and kind + 2 or kind + 1
    return w[1].raw .. " " .. shift .. " " .. raw_of(w, next_one, #w)
end

local THAWS = set_of("defrost thaw soak marinate")
-- "Defrost the mince for tomorrow" is for today, and "sign Theo's form for tomorrow" is due then.
local function for_tomorrow(text, opts)
    local before = text:match("^(.-%S)%s+for%s+tomorrow[%s%.!]*$")
    local w = before and words_of(before) or {}
    if #w < 2 or not C.begins_job(w) and not THAWS[w[1].key] and w[1].key ~= "sign" or opts.day then return nil end
    return THAWS[w[1].key] and "today" or "tomorrow", before
end

-- "Helga picks up 13:00", "swimming 16:00 Jonas" in the row of a child: the child stays on it, and who is named
-- goes along. A shift, a trip or an illness of the other one is not the child's.
local THEIRS = set_of("shift nights night early late shifts away sick ill off holiday vacation leave birthday conference work working")
local BRINGS = set_of("picks takes drives brings collects fetches")
function C.goes_with(read, cell, env)
    local fetched = read.kind == "todo" and BRINGS[read.title:lower():match("^%S+%s+(%a+)") or ""] or false
    if not cell or read.kind ~= "event" and not fetched or not read.person_id or read.person_id == cell.id or read.with and read.with ~= cell.short or read.turns or read.ends_on then return end
    local function small(p) return p and p.birthday and FH.dates.age_on(p.birthday, env.today, false) < FH.hub.IS_GROWN or false end
    local other = FH.hub.person_in(env, read.person_id)
    if not other or not small(cell) or small(other) then return end
    for _, word in ipairs(words_of(read.title)) do if THEIRS[word.key] then return end end
    -- "Pick up 15:00 Jonas": he does it, and nobody picks him up.
    local rest, name = read.title:match("^(.-)%s+(%S+)$")
    if name and (name:lower() == other.short:lower() or C.person_named(env.people, name:lower()) == other) and #words_of(rest) < 4 then read.title = rest end
    -- "Helga dentist 14:00" is the child's dentist.
    local first, what = read.title:match("^(%S+)%s+(.+)$")
    if first and first:lower() == other.short:lower() and C.is_event(what:lower():match("^%S+")) then read.title = what end
    read.kind, read.person_id, read.person_name, read.with = "event", cell.id, cell.name, other.short
end

local whole = C.parse
function C.parse(text, opts)
    if opts.photos or not opts.people or not opts.today or opts.single and not opts.kind then return whole(text, opts) end
    text = tostring(text or "")
    if #text > 200 or text:find("\n") or text == "" then return whole(text, opts) end
    if not opts.kind or opts.kind == "shopping" then
        local buy, none = to_buy(text), gone(text)
        local short = buy or none and "buy " .. none
        if short then
            local seen = whole(short, opts)
            -- "There is no school" is not sold anywhere, and "we have no plans" neither.
            if seen.kind == "shopping" and not (none and not opts.kind and not seen.job and not C.all_goods(seen.items)) then return seen end
        end
    end
    if opts.kind then return whole(text, opts) end
    local several = doses(text, opts)
    if several then return several end
    -- "The party starts at 15:00 not 16:00" says what "instead of" does.
    text = C.not_that(text)
    text = put_on(text) or to_shift(text, opts) or text:gsub("^(%S+)%s+visits%s+until%s", "%1 is visiting until "):gsub("^(%a+itors)%s+until%s", "%1 here until "):gsub("^([gG]uests)%s+until%s", "%1 here until ")
    -- "Idea: scooter for Theo's birthday"
    local thing, who = text:gsub("\226\128\153", "'"):match("^%s*[iI]deas?%s*:%s*(.-%S)%s+for%s+(%S+)")
    local p = thing and C.person_named(opts.people, (who:lower():gsub("'s?$", "")))
    if p then return whole("gift idea for " .. who:gsub("'s?$", "") .. ": " .. thing, opts) end
    -- "Present for Theo's friend Max, party Saturday 15:00": the party, and what is to buy for it.
    local lead, guest, rest = text:gsub("\226\128\153", "'"):match("^%s*(%a+)%s+for%s+([^,]-)%s*,%s*([pP]arty%s+.+)$")
    if lead and (lead:lower() == "present" or lead:lower() == "gift") and #words_of(guest) < 5 then
        local whose = C.person_named(opts.people, (guest:lower():match("^(%S-)'s%s+friend") or ""))
        local party = whole((whose and (whose.short or whose.name) .. " " or "") .. rest, with(opts, { kind = "event" }))
        if party.date and not party.more then
            party.title = guest:match("(%S+)$") .. "'s party"
            party.more = { whole("buy a present for " .. guest, with(opts, { kind = "todo" })) }
            return party
        end
    end
    -- "Phone number plumber 030 1234567"
    if text:lower():find("^%s*phone%s+number%s") and text:find("%d%d%d") or text:lower():find("^%s*phone%s+%a+%s+[%d%+]") then
        local seen = whole(text, with(opts, { kind = "note" }))
        seen.guess = true
        return seen
    end
    local read = whole(text, opts)
    local when, job = nil, nil
    if read.kind == "todo" then when, job = for_tomorrow(text, opts) end
    if when then
        local due = whole(job .. " " .. when, opts)
        if due.kind == "todo" and when == "today" then due.title = due.title .. " for " .. FH.dates.long(FH.dates.add(opts.today, 1)):match("^%a+") end
        if due.kind == "todo" and due.date then return due end
    end
    local two = not (read.more or read.also or read.repeats or read.explicit) and (read.kind == "event" or read.kind == "todo") and same_day(text, opts) or nil
    if two then return two end
    -- "Chicken and rice Sunday"
    if (read.kind == "todo" and read.date or read.kind == "shopping" and opts.day and not read.explicit) and not (read.explicit or read.more or read.time or read.repeats or read.person_id or read.with)
        and (read.date or opts.day) >= opts.today and a_plate(read.kind == "todo" and read.title or text) then
        return whole(text, with(opts, { kind = "dinner" }))
    end
    -- "Library opens at 10" is worth knowing, and nobody has to be there.
    if read.kind == "event" and not read.explicit and read.time and read.date == opts.today and not text:lower():find("today", 1, true) and not read.repeats and #words_of(text) < 7 and (" " .. text:lower()):find("%s[oc][pl][eo][ns]e?s%s+at%s+%d") then
        local known = whole(text, with(opts, { kind = "note" }))
        known.guess = true
        return known
    end
    -- "Theo 1.24 m", "Theo is 124 cm tall": how tall that day.
    if read.kind == "todo" and not read.explicit and text:lower():find("^%S+%s+i?s?%s*%d[%d%.,]*%s?c?m%s*t?a?l?l?[%.!]*$") and C.person_named(opts.people, text:lower():match("^%S+")) then
        return whole(text, with(opts, { kind = "memory" }))
    end
    -- "Bad cold, everyone in bed" is in no shop.
    if read.kind == "shopping" and not read.explicit and (" " .. text:lower() .. " "):find("%severyone%s") and not C.all_goods(read.items) then
        local told = whole(text, with(opts, { kind = "memory" }))
        told.guess = true
        return told
    end
    -- "Jonas swapped his shift on Saturday" is about the one to come.
    if read.kind == "memory" and not read.explicit and read.date and read.date < opts.today then
        local w = words_of(text)
        local ahead = C.person_named(opts.people, w[1].key) and w[2] and (w[2].key == "swapped" or w[2].key == "changed") and text:lower():find("%sshifts?%s") and whole(text, with(opts, { kind = "event" })) or nil
        if ahead and ahead.date and ahead.date >= opts.today then return ahead end
    end
    if (read.kind == "event" or read.kind == "todo") and not (read.explicit or read.more) then
        local w = words_of(text)
        if read.kind == "event" and lunch_to_make(words_of(read.title)) then return whole(text, with(opts, { kind = "todo" })) end
        if read.kind == "event" and read.ends_on and read.date and not (read.time or read.repeats) and EACH_DAY[w[1].key] then
            local daily = whole(read.title .. " every day from " .. FH.dates.short(read.date, opts.today) .. " until " .. FH.dates.short(read.ends_on, opts.today), opts)
            if daily.repeats and daily.date == read.date then return daily end
        end
        if read.kind == "todo" and not (read.date or read.repeats or opts.day) and tells_of(text, w, opts) then
            local told = whole(text, with(opts, { kind = "memory" }))
            told.guess = true
            return told
        end
        -- With whom he swapped, and what for, stands with the entry.
        if read.kind == "event" and not read.note and w[2] and (w[2].key == "swapped" or w[3] and w[3].key == "swapped") and not read.title:lower():find("swapped", 1, true) then read.note = text end
    end
    if (read.kind == "todo" or read.kind == "dinner") and not read.explicit then
        local meal = by_name(words_of(text))
        if meal and LUNCH[meal] and read.date then return whole(text, with(opts, { kind = "event" })) end
        if meal == "dinner" and read.kind == "dinner" then read.may_be_guests = true end
    end
    if read.kind == "todo" and not (read.date or read.time or read.repeats) then
        local w = words_of(text)
        -- "Theo's juice": whoever drinks it, it is bought.
        local owner = w[1] and w[1].key:gsub("\226\128\153", "'"):match("^(.+)'s$")
        if owner and #w > 1 and #w < 4 and C.person_named(opts.people, owner) and C.all_goods({ raw_of(w, 2, #w) }) then return { kind = "shopping", items = { text }, title = text } end
        if (#w == 2 or #w == 3) and C.is_dish(text:lower()) and not C.begins_job(w) and not read.person_id then read.dish = true end
    end
    -- "Theo and Lena tidy their room" is a job of both.
    if read.kind == "todo" and read.person_id and not read.with then
        local w = words_of(text)
        local a, b = w[2] and w[2].key == "and" and C.person_named(opts.people, w[1].key), w[3] and C.person_named(opts.people, w[3].key)
        if a and b and a ~= b and (read.person_id == a.id or read.person_id == b.id) and w[4] and C.begins_job({ w[4], w[5] }) then
            read.person_id, read.person_name, read.with = a.id, a.name, b.short or b.name:match("^%S+")
        end
    end
    -- The list is everybody's.
    if read.kind == "shopping" and not read.hint and read.items and not read.job then
        local w = words_of(text)
        local buyer = w[2] and (w[2].key == "buy" or w[2].key == "get") and C.person_named(opts.people, w[1].key)
        if buyer then read.hint = "The list is for everybody: that " .. (buyer.short or buyer.name:match("^%S+")) .. " buys it is not noted." end
    end
    return read
end

-- "At 15:00 not 16:00" with the words that everything else knows.
function C.not_that(text)
    local out, n = text:gsub("(%d),?%s+not%s+(%d[%d:%.]*%s*%p*)$", "%1 instead of %2")
    if n == 0 then return text end
    for _, verb in ipairs({ "is", "starts", "begins" }) do out = out:gsub("%s+" .. verb .. "%s+at%s+(%d)", " at %1"):gsub("%s+" .. verb .. "%s+(%d)", " at %1") end
    return out
end

-- Whether all of these are sold in a shop, by what they are called.
function C.all_goods(items)
    for _, item in ipairs(items or {}) do if not C.goods(item) then return false end end
    return #(items or {}) > 0
end
