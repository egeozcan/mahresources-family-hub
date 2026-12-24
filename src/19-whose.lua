-- FH.capture, the last look at a line: moments with a comma ("met the new neighbours, very friendly"), whom the
-- second half is about ("Theo football Saturday 14:00 and birthday party Sunday 15:00"), who goes ("visit Helga
-- Sunday"), and names that lost a word in the middle ("has to be picked up"). Pure, like the rest.

local C, R, D = FH.capture, FH.when, FH.dates
local whole = C.parse
local words_of, date_at, time_at, set_of = R.words_of, R.date_at, R.time_at, R.set_of

local function with(opts, more)
    local own = {}
    for key, value in pairs(opts) do own[key] = value end
    for key, value in pairs(more) do own[key] = value end
    return own
end
local function short(p) return p.short or p.name:match("^%S+") end
local function named(text, people)
    for _, word in ipairs(words_of(text)) do
        if C.person_named(people, word.key) or C.person_named(people, (word.key:gsub("'s$", ""):gsub("\226\128\153s$", ""))) then return true end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Moments that look like a list
-- ---------------------------------------------------------------------------

local MET = set_of("met saw visited went played built baked had found watched heard made won lost finished learned learnt spent enjoyed laughed danced discovered")
local LIKED = set_of("nice lovely great wonderful beautiful long good happy tired cosy cozy quiet fun funny perfect sunny rainy magical amazing fantastic awful exhausting busy first")
local TIMES = set_of("evening day afternoon morning walk hike weekend party trip visit night dinner lunch breakfast picnic concert kids children time snow holiday ride swim talk chat")
local BEHIND = set_of("with at in on out by after together again today yesterday outside")

-- "Met the new neighbours, very friendly", "nice evening with Tom, good food", "back from the lake, all happy".
local function a_moment(text, today)
    local first = words_of(text:match("^([^,]+),") or "")
    if #first < 2 then return false end
    if MET[first[1].key] or (first[1].key == "back" or first[1].key == "home") and first[2].key == "from" then return #first > 2 end
    local at = (first[1].key == "very" or first[1].key == "a" or first[1].key == "such") and 2 or 1
    if not first[at] or not LIKED[first[at].key] then return false end
    for i = at + 1, math.min(at + 2, #first) do
        if TIMES[first[i].key] then return first[i + 1] == nil or BEHIND[first[i + 1].key] ~= nil or (date_at(first, i + 1, today) or today) < today end
    end
    return false
end

-- ---------------------------------------------------------------------------
-- Who the second half is about
-- ---------------------------------------------------------------------------

-- What is said behind somebody's event and names nobody is theirs too. A plumber is nobody's.
local function theirs(read, opts)
    if read.kind ~= "event" or not read.person_id or read.turns or not read.more then return end
    for i, more in ipairs(read.more) do
        local part = type(more) == "table" and more or C.parse(more, with(opts, { single = true }))
        if part.kind == "event" and not (part.person_id or part.with or part.turns) and not named(part.title, opts.people) and not C.comes_home(part.title) then
            if type(more) == "table" then part.person_id, part.person_name = read.person_id, read.person_name
            else read.more[i] = read.person_name:match("^%S+") .. " " .. more end
        end
        -- "..., leave at 9:15"
        if part.kind == "event" and type(more) == "table" and part.title:lower():find("^le?av[ei]n?g?$") then part.title = part.title .. " for " .. read.title end
    end
end

local GOES_ON = set_of("leaves leaving stays staying goes going returns returning comes coming back flies ends starts until then")

-- "Lena climbing Monday, orchestra Tuesday": two events, each with its day.
local function two_days(text, read, opts)
    if read.kind ~= "todo" and read.kind ~= "event" or read.more or read.also or read.repeats or read.time or read.explicit or not read.person_id or not (read.hint or ""):find("not read as a day", 1, true) then return nil end
    local one, two = text:match("^([^,]+),%s*([^,]+)$")
    if not one then one, two = text:match("^(.-)%s+and%s+(.+)$") end
    if not one or #words_of(one) > 5 or #words_of(two) > 4 or named(two, opts.people) or GOES_ON[words_of(two)[1].key] then return nil end
    local a = C.parse(one, with(opts, { kind = "event", single = true }))
    local b = C.parse(two, with(opts, { kind = "event", single = true }))
    local w, v = words_of(one), words_of(two)
    if not (w[2] and v[2]) or C.begins_job({ w[2], w[3] }) or C.begins_job(w) or C.begins_job(v) or not (a.date and b.date) or a.date == b.date or a.hint or b.hint or a.more or b.more or not a.person_id then return nil end
    b.person_id, b.person_name = a.person_id, a.person_name
    a.more, a.split = { b }, true
    return a
end

-- ---------------------------------------------------------------------------
-- Who goes
-- ---------------------------------------------------------------------------

local GOES = { "^visit%s+to%s+", "^visit%s+", "^visiting%s+", "^see%s+", "^go%s+to%s+", "^going%s+to%s+", "^drive%s+to%s+", "^off%s+to%s+", "^over%s+to%s+" }

-- "Visit Helga Sunday", "go to Helga's on Sunday": who writes it goes, and Helga is the one with them.
local function a_visit(text, read, opts)
    if read.kind ~= "todo" and read.kind ~= "event" or read.explicit or read.more or read.turns or not (read.date or opts.day) then return nil end
    local lower, rest = text:lower():gsub("\226\128\153", "'"), nil
    for _, words in ipairs(GOES) do rest = rest or lower:match(words .. "(%S+)") end
    local p = rest and C.person_named(opts.people, (rest:gsub("[,%.!]+$", ""):gsub("'s$", "")))
    if not p or lower:find(",", 1, true) or lower:find("%sabout%s") or lower:find("%sif%s") or lower:find("'s%s+%a") and not lower:find("'s%s+on%s") and not date_at(words_of(lower:match("'s%s+(.+)$")), 1, opts.today) then return nil end
    local seen = read.kind == "event" and read or C.parse(text, with(opts, { kind = "event", placed = true }))
    if seen.kind ~= "event" or seen.with and seen.with ~= "" and seen.person_id ~= p.id then return nil end
    if opts.me and opts.me.id ~= p.id and not (seen.with and seen.with ~= "") and (not seen.person_id or seen.person_id == p.id) then
        seen.person_id, seen.person_name, seen.with = p.id, p.name, short(opts.me)
    end
    return seen
end

-- "Theo has to bring 5 euros tomorrow": he is six, and somebody has to think of it.
local function too_young(text, read, opts)
    local p = read.kind == "todo" and read.person_id and not (read.with or read.repeats or read.more or opts.cell) and C.person_named(opts.people, (text:lower():match("^%s*(%a+)%s")) or "") or nil
    if not p or p.id ~= read.person_id or not p.birthday or D.age_on(p.birthday, opts.today, false) >= 10 then return end
    local how = text:lower():match("^%s*%a+%s+(%a+%s+to%s+%a+)%s") or text:lower():match("^%s*%a+%s+(must%s+%a+)%s")
    local verb = how and how:match("%a+$")
    if verb and (verb == "bring" or verb == "take" or verb == "return") and read.title:lower():find("^" .. verb .. "%s") then
        read.title, read.person_id, read.person_name = short(p) .. " " .. how:gsub("%a+$", "") .. read.title:sub(1, 1):lower() .. read.title:sub(2), nil, nil
    end
end

local MINE = set_of("yoga pilates gym mammography mammogram gynaecologist gynecologist massage manicure pedicure zumba")
local BEHIND_MINE = set_of("evening morning afternoon class lesson session course appointment with")
local DRINKS = set_of("coffee lunch drinks beer wine brunch")
local RELATED = set_of("oma opa grandma grandpa granny gran nana mum mom mama dad papa")

-- "Yoga Tuesday 19:00", "coffee with Sarah tomorrow 10": nobody else would write that for themselves.
local function own(read, opts)
    if read.kind ~= "event" or read.person_id or read.with or read.turns or read.both or read.more or not opts.me then return end
    local grown = not (opts.me.birthday and D.age_on(opts.me.birthday, opts.today, false) < 18)
    local w = words_of(read.title)
    if not grown or not w[1] or named(read.title, opts.people) then return end
    if MINE[w[1].key] and not read.ends_on and (not w[2] or BEHIND_MINE[w[2].key]) or w[4] == nil and w[3] and not RELATED[w[3].key] and DRINKS[w[1].key] and w[2].key == "with" and w[3].raw:find("^%u") then
        read.person_id, read.person_name = opts.me.id, opts.me.name
    end
end

-- ---------------------------------------------------------------------------
-- What a child asked for
-- ---------------------------------------------------------------------------

local TOLD = set_of("story hug cuddle more help water kiss second seconds dessert")

-- "Theo asked me to bring his drawing tomorrow" is a job, and "asked for new gloves" something they need.
local function asked(text, opts)
    local who, rest = text:match("^%s*(%a+)%s+[aA]sked%s+(%a.*)$")
    local p = who and C.person_named(opts.people, who:lower())
    if not p or text:find("%?") then return nil end
    local job = rest:match("^me%s+to%s+(.+)$") or rest:match("^us%s+to%s+(.+)$") or rest:match("^[mM]um%s+to%s+(.+)$") or rest:match("^[dD]ad%s+to%s+(.+)$")
    if job then
        local read = whole(job, with(opts, { kind = "todo", single = true }))
        if read.date and read.date < opts.today then return nil end
        if not named(read.title, { p }) then read.title = read.title .. " (" .. short(p) .. " asked)" end
        return read
    end
    local thing = rest:match("^for%s+(.+)$")
    if not thing or TOLD[(thing:lower():gsub("^an?%s+", ""):match("^%a+"))] then return nil end
    local gift = thing:match("^(.+)%s+for%s+h[ie][sr]%s+birthday%p*$") or thing:match("^(.+)%s+for%s+[cC]hristmas%p*$")
    if gift then return whole("gift idea for " .. short(p) .. ": " .. gift, with(opts, { placed = true })) end
    local read = whole(short(p) .. " needs " .. thing, opts)
    return read.kind ~= "memory" and read or nil
end

-- ---------------------------------------------------------------------------
-- Two appointments, each with its time
-- ---------------------------------------------------------------------------

local GOES_BACK = set_of("back home until till leave leaving pick pickup collect ends end finish finished then again bring take")

-- "Swimming Saturday 10, lunch with Anna 13:00"
local function two_times(text, read, opts)
    if read.kind ~= "event" and read.kind ~= "todo" or read.more or read.also or read.repeats or read.time_to or read.ends_on or read.turns or read.explicit or not (read.date or opts.day) then return nil end
    local one, two = text:match("^([^,]+),%s*([^,]+)$")
    if not one then one, two = text:match("^(.-%S)%s+and%s+(.+)$") end
    local w, v = words_of(one or ""), words_of(two or "")
    if #w < 2 or #v < 2 or GOES_BACK[v[1].key] or C.begins_job(w) or C.begins_job(v) or v[1].key:find("^%d") or v[1].key == "at" then return nil end
    -- "Swimming 10, lunch 13:00": beside an hour that is written out, or under a day, a bare one is an hour too.
    local function hour(part)
        local digits = part:match("%a%a%s+(%d%d?)$")
        local n = digits and tonumber(digits)
        return n and n >= 7 and n <= 21 and part .. ":00" or part
    end
    if opts.day or text:find("%d:%d%d") then one, two = hour(one), hour(two) end
    local a, b = C.parse(one, with(opts, { kind = "event", single = true })), C.parse(two, with(opts, { kind = "event", single = true }))
    if not (a.time and b.time) or a.more or b.more or a.repeats or b.repeats or a.hint or b.hint or not a.date or not a.title:find("%a%a") or not b.title:find("%a%a") then return nil end
    local dated = false
    for i = 1, #v do dated = dated or date_at(v, i, opts.today) ~= nil end
    if not dated then b.date = a.date end
    a.more, a.split = { b }, true
    return a
end

-- ---------------------------------------------------------------------------
-- Names with a word missing
-- ---------------------------------------------------------------------------

local FETCHED = { picked = "pick up", collected = "collect", fetched = "fetch", dropped = "drop off", brought = "bring", taken = "take", driven = "drive" }
local JOINS = set_of("at in on with for from to and or by of near via the a until till after before around about then plus")

local function whole_name(read, text, opts)
    if read.kind ~= "event" and read.kind ~= "todo" then return end
    local who = read.person_name and read.person_name:match("^%S+")
    local done, rest = read.title:match("^be%s+(%a+)(.*)$")
    if done and who and FETCHED[done] then read.title = FETCHED[done] .. " " .. who .. rest:gsub("^%s+up", ""):gsub("^%s+off", "")
    elseif done and read.title:find("^be%s+[ai][tn]%s") then read.title = read.title:sub(4) end
    -- "Trip deposit 50€ pay by 8.1."
    local owed = read.kind == "todo" and read.date and text:lower():find("%spay%s+by%s") and read.title:match("^(.+)%s+pay$")
    if owed then read.title = "pay " .. owed end
    -- "Uncle Peter arrives Tuesday 14:30 train station": the day stood between the two.
    if read.kind ~= "event" or read.title:find("[,%(]") or read.more then return end
    local w = words_of(text)
    for i = 3, #w - 1 do
        if time_at(w, i - 1) and not (time_at(w, i) or date_at(w, i, opts.today) or JOINS[w[i].key] or w[i].key:find("^%d")) then
            local before, behind = nil, {}
            for k = i, #w do behind[#behind + 1] = w[k].raw end
            local tail = table.concat(behind, " ")
            if #behind > 1 and read.title:sub(-#tail - 1) == " " .. tail then before = read.title:sub(1, -#tail - 2) end
            if before and before:find("%s") and not JOINS[before:lower():match("%S+$")] then read.title = before .. ", " .. tail end
            return
        end
    end
end

-- ---------------------------------------------------------------------------

-- "Pick up kids at 4" is about each of them.
local function all_the_kids(text, opts)
    local w = words_of(text)
    if not (w[3] and w[1].key == "pick" and w[2].key == "up") then return text end
    local at = w[3].key == "the" and 4 or 3
    if not w[at] or w[at].key ~= "kids" and w[at].key ~= "children" then return text end
    local names = {}
    for _, p in ipairs(opts.people) do
        if p.birthday and D.age_on(p.birthday, opts.today, false) < 16 or p.role == "child" then names[#names + 1] = short(p) end
    end
    if #names < 2 then return text end
    local out = { "Pick up " .. table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names] }
    for i = at + 1, #w do out[#out + 1] = w[i].raw end
    return table.concat(out, " ")
end

local SPORTS = set_of("running jogging swimming climbing cycling skating hiking walking playing skiing bowling dancing singing")
local PAPERS = set_of("money euros euro form letter slip consent pay payment by for needs")
local function takes_place(w)
    local said, paper = {}, false
    for i = 1, #w do said[i], paper = w[i].key, paper or PAPERS[w[i].key] ~= nil end
    local line = " " .. table.concat(said, " ") .. " "
    return line:find("%scoming%s+over%s") ~= nil or line:find("%scomes?%s+over%s") ~= nil or w[3] ~= nil and SPORTS[w[1].key] ~= nil and w[2].key == "with" or line:find("^%swork%s+from%s+home%s") ~= nil or line:find("^%sworking%s+from%s+home%s") ~= nil
        or line:find("^%sfirst%s+day%s+back%s") ~= nil or line:find("^%slast%s+day%s+of%s") ~= nil or line:find("%seye%s+op%s") ~= nil or line:find("%sknee%s+op%s") ~= nil or line:find("%ship%s+op%s") ~= nil or line:find("^%sschool%s+trip%s") ~= nil and (not paper or w[3] ~= nil and line:find("%sneeds%spacked%s") ~= nil)
end

function C.parse(text, opts)
    if opts.kind or opts.photos or opts.placed or opts.single or opts.apart_once or not opts.people or not opts.today then return whole(text, opts) end
    text = tostring(text or "")
    if #text > 200 or text:find("\n") or text == "" then return whole(text, opts) end
    text = all_the_kids(text, opts)
    local wanted = not opts.day and asked(text, opts)
    if wanted then return wanted end
    local read = whole(text, opts)
    if (read.kind == "shopping" and not read.explicit or read.kind == "todo" and not (read.date or read.time or read.explicit)) and not read.job and not read.more and not opts.day and a_moment(text, opts.today) then
        local told = whole(text, with(opts, { kind = "memory" }))
        told.guess, told.sure = true, true
        return told
    end
    local w = words_of(text)
    -- "wifi guest network Blumenwiese"
    if read.kind == "todo" and not (read.date or read.repeats or read.explicit) and w[3] and (w[1].key == "wifi" or w[1].key == "wi-fi" or w[1].key == "wlan") and not text:find("%?") then
        local known = whole(text, with(opts, { kind = "note" }))
        known.guess = true
        return known
    end
    -- "Jonas in the office Thursday"
    local at = w[1] and C.person_named(opts.people, w[1].key) and 2 or 1
    if read.kind == "todo" and (read.date or opts.day) and not (read.explicit or read.more) and w[at + 2] and w[at].key == "in" and w[at + 1].key == "the" and w[at + 2].key == "office" then
        read = whole(text, with(opts, { kind = "event" }))
    end
    -- "Anna and Tom coming over Saturday", "running with Lisa Sunday", "work from home Tuesday", "first day back at school"
    if read.kind == "todo" and (read.date or opts.day) and not (read.explicit or read.more or read.repeats) and takes_place(w) then read = whole(text, with(opts, { kind = "event" })) end
    local two = not opts.one and two_times(text, read, opts)
    if two then
        theirs(two, opts)
        return two
    end
    local instead = two_days(text, read, opts) or a_visit(text, read, opts)
    if instead then return instead end
    theirs(read, opts)
    own(read, opts)
    too_young(text, read, opts)
    whole_name(read, text, opts)
    return read
end
