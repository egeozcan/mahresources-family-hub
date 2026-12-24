-- FH.capture, lines that say more than one thing, or less than a day: "Jonas early, Mira office tomorrow", "Theo swimming
-- tomorrow, pack towel", "Mira picks up Theo and Lena", "parents' evening next week", "concert in March". Pure, like the rest.

local C, R, D = FH.capture, FH.when, FH.dates
local words_of, set_of = R.words_of, R.set_of

local function with(opts, more)
    local own = {}
    for key, value in pairs(opts) do own[key] = value end
    for key, value in pairs(more) do own[key] = value end
    return own
end
local function short(p) return p.short or p.name:match("^%S+") end

-- ---------------------------------------------------------------------------
-- The same line in words the rest can read
-- ---------------------------------------------------------------------------

local NTH, ONES = { twentieth = 20, thirtieth = 30, ["thirty-first"] = 31 }, {}
for i, word in ipairs({ "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth",
    "seventeenth", "eighteenth", "nineteenth" }) do
    NTH[word], ONES[i] = i, word
end
for i = 1, 9 do NTH["twenty-" .. ONES[i]] = 20 + i end

-- "On the fifteenth of January" is "15 January", "within 2 weeks" is "in 2 weeks", and "on the 28th return parcel" has
-- its day in front.
local function plainer(text)
    local said = (" " .. text):gsub("(%s)([oO]?n?%s?[tT]he)%s+([%a%-]+)%s+of%s+(%a+)", function(gap, _, nth, month)
        return NTH[nth:lower()] and R.MONTHS[month:lower()] and gap .. NTH[nth:lower()] .. " " .. month or nil
    end)
    said = said:gsub("%s[wW]ithin%s+(%d+)%s+(%a+)", function(n, unit)
        unit = unit:lower()
        return (unit:find("^days?$") or unit:find("^weeks?$")) and " in " .. n .. " " .. unit or nil
    end)
    local nth, rest = said:match("^%s[oO]n%s+the%s+(%d%d?%a%a)%s+(%a.*)$")
    if nth and (nth:find("st$") or nth:find("nd$") or nth:find("rd$") or nth:find("th$")) and not rest:lower():find("^of%s") and not R.MONTHS[rest:lower():match("^%a+")] then said = " " .. rest .. " on the " .. nth end
    return said:sub(2)
end

-- ---------------------------------------------------------------------------
-- An event, and what is to do for it
-- ---------------------------------------------------------------------------

local PREPARES = set_of("get need pack ask study bring buy book practise practice revise order call find remind wrap bake print")
local OWN_WORK = set_of("study practise practice revise pack bring")

-- "Theo swimming tomorrow, pack towel", "Lena test Tuesday, study Sunday": the event, and the job with its own day.
local function and_job(text, opts)
    local event, job = text:match("^([^,]+),%s*([^,]+)$")
    if not event then return nil end
    local w = words_of(job)
    if not w[2] or not PREPARES[w[1].key] or #words_of(event) < 2 then return nil end
    local read = C.parse(event, with(opts, { apart_once = true }))
    -- "Lasagne Monday, buy mince": a dinner, and what is missing for it.
    if read.kind == "dinner" and read.date and not read.more and not read.repeats and (w[1].key == "buy" or w[1].key == "get" or w[1].key == "need") then
        local buys = C.parse(job, with(opts, { kind = "shopping", single = true }))
        if buys.kind ~= "shopping" or buys.job or #buys.items == 0 then return nil end
        read.more, read.split = { buys }, true
        return read
    end
    if read.kind ~= "event" or not read.date or read.more or read.also or read.repeats or read.hint or read.date < opts.today then return nil end
    -- Under the "Add" of a day the job has its own, or the one below.
    local todo = C.parse(job, with(opts, { kind = "todo", single = true, day = false, cell = false }))
    if todo.kind ~= "todo" or todo.more or todo.also or todo.repeats or todo.time then return nil end
    -- What is taken along is for that day. Anything else has its day in the line or none.
    if not todo.date and (w[1].key == "pack" or w[1].key == "bring") then todo.date = read.date end
    if not todo.date and w[1].key == "buy" and read.date > opts.today then todo.date = D.add(read.date, -1) end
    if todo.date and todo.date > read.date then return nil end
    -- "Theo fever, call school" is for today. "Dentist Friday, call Helga" may have nothing to do with it.
    if w[1].key == "call" then
        if read.date ~= opts.today then return nil end
        todo.date = read.date
    end
    if OWN_WORK[w[1].key] and not todo.person_id and w[1].key ~= "pack" and w[1].key ~= "bring" then todo.person_id, todo.person_name = read.person_id, read.person_name end
    todo.title = todo.title .. " (" .. read.title .. ")"
    read.more, read.split = { todo }, true
    return read
end

-- ---------------------------------------------------------------------------
-- Everybody it is about
-- ---------------------------------------------------------------------------

local FETCHES = set_of("picks takes drives brings collects fetches pick take drive bring collect fetch")

-- "Mira picks up Theo and Lena on Monday" is in the day of all three.
local function everybody(read, text, opts)
    if read.kind ~= "event" or not read.person_id or read.turns or read.more or read.cannot or read.with == FH.rules.ALL_OF_US then return end
    local w = words_of(text)
    local fetch = nil
    for i = 2, #w do if FETCHES[w[i].key] and not fetch then fetch = i end end
    if not fetch and not (w[1] and FETCHES[w[1].key]) then return end
    fetch = fetch or 1
    if w[fetch - 1] and not C.person_named(opts.people, w[fetch - 1].key) then return end
    local names = {}
    local function put(p) if p and p.id ~= read.person_id and not FH.util.contains(names, short(p)) then names[#names + 1] = short(p) end end
    for i = 1, fetch - 1 do if not w[i].key:find("['\226]") then put(C.person_named(opts.people, w[i].key)) elseif i == 1 then return end end
    -- Only those named one after the other: "Mira takes Theo and Lena to Helga".
    local first = nil
    for i = fetch + 1, #w do if not first and C.person_named(opts.people, w[i].key) then first = i end end
    local i = first
    while i and w[i] do
        put(C.person_named(opts.people, w[i].key))
        local nxt = w[i + 1] and (w[i + 1].key == "and" or w[i + 1].key == "&") and i + 2 or w[i].raw:find(",$") and i + 1 or nil
        i = nxt and w[nxt] and C.person_named(opts.people, w[nxt].key) and nxt or nil
    end
    local had = {}
    for name in (read.with or ""):gmatch("[^,]+") do had[#had + 1] = FH.util.trim(name) end
    for _, name in ipairs(had) do if not FH.util.contains(names, name) then return end end
    if #names > #had then read.with, read.both = table.concat(names, ", "), nil end
end

-- ---------------------------------------------------------------------------
-- A week or a month is no day
-- ---------------------------------------------------------------------------

local BORN = set_of("birthday birthdays bday born anniversary holiday holidays ferien")
-- "Parents' evening next week" stands on the Monday until somebody says which day, "movie this weekend" on the
-- Saturday, and "concert in March" on none.
local ENDS = set_of("no not stop stops skip skips pause cancel cancelled without off")
-- A job for some time in that week or month has until its end: the last day of the month, and the Friday, when
-- offices still answer.
local function until_then(read, w, lower)
    if #w > 12 or lower:find("%safter%s") or lower:find("%sfrom%s") or lower:find("%sbefore%s") or lower:find("%sby%s") or lower:find("%sstart") or lower:find("%suntil%s") then return end
    for _, word in ipairs(w) do if ENDS[word.key] then return end end
    if lower:find("%snext%s+week%s") and D.weekday(read.date) == 1 then read.date = D.add(read.date, 4)
    elseif read.date:sub(-2) == "01" and (lower:find("%snext%s+month%s$") or lower:find("%sin%s+%a+%s$") and R.MONTHS[lower:match("%sin%s+(%a+)%s$")]) then
        read.date = D.add(D.add(read.date, 32):sub(1, 8) .. "01", -1)
    end
end

local function vague(read, text, opts)
    if read.kind == "todo" and read.date and not (read.also or read.repeats or read.more or read.time or opts.day) then
        local w = words_of(text)
        for _, word in ipairs(w) do if R.WEEKDAYS[word.key] or word.key:find("%d") then return end end
        return until_then(read, w, " " .. text:lower():gsub("[%.!]+$", "") .. " ")
    end
    if read.kind ~= "event" or not read.date or read.also or read.repeats or read.ends_on or read.more or opts.day then return end
    local w, lower = words_of(text), " " .. text:lower():gsub("[%.!]+$", "") .. " "
    for _, word in ipairs(w) do if BORN[word.key] or R.WEEKDAYS[word.key] or word.key:find("%d") and not word.key:find(":") or word.key == "first" or word.key == "last" or word.key == "end" or word.key == "beginning" then return end end
    if lower:find("%snext%s+week%s") and D.weekday(read.date) == 1 then
        read.vague = { text = "Which day next week? It is on Monday until you say.", days = {} }
        for i = 1, 4 do read.vague.days[i] = D.add(read.date, i) end
    elseif lower:find("%sweekend%s") and D.weekday(read.date) == 6 then
        read.vague = { text = "Saturday or Sunday? It is on Saturday until you say.", days = { D.add(read.date, 1) } }
    elseif D.parse(read.date) and read.date:sub(-2) == "01" then
        local month = nil
        for i = 2, #w do if w[i - 1].key == "in" and R.MONTHS[w[i].key] or w[i - 1].key == "next" and w[i].key == "month" then month = i end end
        if not month then return end
        read.kind, read.date, read.time, read.time_to = "todo", nil, nil, nil
        read.title = text:gsub("[%.!]+$", "")
        read.hint = "The day is not known, so it is a to-do without one. Write the day behind it, and it is on the calendar."
    end
end

-- ---------------------------------------------------------------------------

local HAPPENED = set_of("cut read hit ate drank threw spilled spilt swam ran rode climbed wrote sang drew built")

-- "Theo cut his knee at school", "Lena read a whole book in one day".
local function happened(read, text, opts)
    if read.kind ~= "todo" or read.explicit or read.time or read.repeats or opts.day then return false end
    local w, lower = words_of(text), text:lower()
    if #w < 4 or not HAPPENED[w[2].key] or w[1].raw:find("%p$") or not C.person_named(opts.people, w[1].key) or lower:find("%?%s*$") then return false end
    local once = lower:find("%sin%s+one%s+%a+") or lower:find("%sin%s+an?%s+hour") or lower:find("%sin%s+a%s+day")
    return once ~= nil or w[2].key ~= "read" and not read.date
end

local whole = C.parse
function C.parse(text, opts)
    if opts.kind or opts.photos or opts.single or opts.apart_once or not opts.people or not opts.today then return whole(text, opts) end
    text = tostring(text or "")
    if #text > 200 or text:find("\n") or text == "" then return whole(text, opts) end
    text = plainer(text)
    -- "Theo (at breakfast): are eggs sad?", "remember: Theo calls spaghetti pasketti"
    local who = text:match("^%s*(%a+)%s+%b():%s+%S")
    if who and C.person_named(opts.people, who:lower()) then return whole(text, with(opts, { kind = "memory" })) end
    local kept = text:match("^%s*[rR]emember:%s+(.+)$")
    local says = kept and words_of(kept) or {}
    if says[3] and C.person_named(opts.people, says[1].key) and (says[2].key == "calls" or says[2].key == "says" or says[2].key == "said" or says[2].key == "called" or says[2].key == "thinks") then
        return whole(kept, with(opts, { kind = "memory" }))
    end
    local read = nil
    if not opts.one then read = and_job(text, opts) end
    if read then return read end
    read = whole(text, opts)
    -- "Jonas early, Mira office tomorrow": one thing of each.
    if read.both and #read.both == 2 and not opts.both and not opts.one and not opts.day then
        local second = read.both[2]:match("^(%a+)")
        local comma = second and text:find(",%s*" .. second .. "%s")
        local a, b = C.person_named(opts.people, (read.both[1]:lower():match("^%a+"))), second and C.person_named(opts.people, second:lower())
        if comma and a and b and a ~= b then
            local two = whole(text, with(opts, { both = true }))
            if two.more then
                two.split = true
                return two
            end
        end
    end
    if opts.one then read.both = nil end
    if happened(read, text, opts) then
        local told = whole(text, with(opts, { kind = "memory" }))
        told.guess = true
        return told
    end
    -- "Order school lunches for January": the month belongs to the name, and it is due by then.
    if read.kind == "todo" and read.date and read.title:find("%sfor$") then
        local month = text:match("%sfor%s+(%a+)%p*$")
        if month and R.MONTHS[month:lower()] then read.title = read.title .. " " .. month end
    end
    -- "Lena's friend Emma is vegetarian" is worth knowing.
    if read.kind == "todo" and not (read.date or read.repeats or read.explicit) and text:lower():gsub("\226\128\153", "'"):find("'s%s+%a+%s+%a+%s+is%s+%a+[%.!]*$") then
        local known = whole(text, with(opts, { kind = "note" }))
        known.guess = true
        return known
    end
    -- "Fish fingers" under a day is what "fish fingers tomorrow" is.
    if opts.day and not opts.cell and read.kind == "shopping" and not read.explicit and read.items and #read.items == 1 and opts.day >= opts.today then
        local eaten = whole(text .. " tomorrow", with(opts, { day = false }))
        if eaten.kind == "dinner" and not eaten.more then return whole(text, with(opts, { kind = "dinner" })) end
    end
    everybody(read, text, opts)
    vague(read, text, opts)
    return read
end

-- An event with its job, or a dinner with what is to buy, is no list of lines.
local apart = C.apart
function C.apart(text, opts)
    local two = type(text) == "string" and #text < 200 and opts.people and and_job(text, opts) or nil
    if two and (two.kind == "dinner" or text:lower():find(",%s*call%s")) then return nil end
    return apart(text, opts)
end
