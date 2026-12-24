-- FH.capture, short lines about somebody: "Theo to Ben's after school Monday", "Mia over on Saturday", "Lena: head torch
-- for Christmas", "Theo's allergy: peanuts", "Helga can't on Wednesday". Each is read as the longer line that says the
-- same, and keeps its own words as the name. Pure, like the rest.

local C, R, D = FH.capture, FH.when, FH.dates
local words_of, date_at, set_of = R.words_of, R.date_at, R.set_of

local function with(opts, more)
    local own = {}
    for key, value in pairs(opts) do own[key] = value end
    for key, value in pairs(more) do own[key] = value end
    return own
end
local function from(w, at)
    local out = {}
    for i = at, #w do out[#out + 1] = w[i].raw end
    return table.concat(out, " ")
end
local function flat(text) return (text:lower():gsub("\226\128\153", "'")) end

-- ---------------------------------------------------------------------------
-- Words that stand for others
-- ---------------------------------------------------------------------------

local WRITES = set_of("text email mail message call ask write tell remind ring phone")
local SHIFTS = { E = "early shift", L = "late shift", N = "night shift" }

local NO_FOOD = set_of("med meds medicine medication tablets pills test tests appointment clinic doctor spray shot shots refill season")

local function plainer(text, people, today)
    -- "330pm", "1130 am"
    text = text:gsub("(%s)(%d%d?)([0-5]%d)%s?([aApP][mM])", "%1%2:%3%4")
    local w = words_of(text)
    if not w[2] then return text end
    -- "Dentist Theo 1530 tomorrow", and no year.
    for i = 2, #w do
        local hour, minutes = w[i].raw:match("^([01]%d)([0-5]%d)$")
        if not hour then hour, minutes = w[i].raw:match("^(2[1-3])([0-5]%d)$") end
        if hour and hour ~= "19" and (date_at(w, i - 1, today) or w[i + 1] and date_at(w, i + 1, today)) then
            text = text:gsub("(%s)" .. hour .. minutes, "%1" .. hour .. ":" .. minutes, 1)
            return text
        end
    end
    -- "Text Emma's mum re Saturday"
    if WRITES[w[1].key] then text = text:gsub("%s[rR]e:?%s", " about ") end
    -- "Jonas N Mon Tue Wed", as it stands on his plan.
    local letter = w[2].raw:match("^([ELN])$")
    if letter and w[3] and C.person_named(people, w[1].key) then text = w[1].raw .. " " .. SHIFTS[letter] .. " " .. from(w, 3) end
    -- "Theo's allergy: peanuts" is what "Theo is allergic to peanuts" says.
    local whose, what = text:match("^%s*(%S+)%s+[aA]llerg[yi]e?s?%s*:?%s+(.+)$")
    for i, word in ipairs(whose and words_of(what) or {}) do if NO_FOOD[word.key] or date_at(words_of(what), i, today) then whose = nil end end
    if whose and C.person_named(people, (flat(whose):gsub("'s$", ""))) then text = whose:gsub("'s$", ""):gsub("\226\128\153s$", "") .. " is allergic to " .. what:gsub("^to%s+", "") end
    return text
end

-- ---------------------------------------------------------------------------
-- Where somebody is
-- ---------------------------------------------------------------------------

local PLACES = set_of("school library kita kindergarten nursery bed town cinema pool gym work hospital church club grandma grandma's grandpa nana oma opa playground park camp university")

local function place(w, at, people)
    local word = w[at]
    if not word or C.begins_job({ word, w[at + 1] }) then return false end
    return word.key == "the" and w[at + 1] ~= nil or flat(word.raw):find("^%S+'s$") ~= nil or word.raw:find("^%u") ~= nil or PLACES[word.key] or C.person_named(people, word.key) ~= nil
end

-- "Theo to Ben's after school Monday" is where he is then, as "Theo at Ben's" is. "Lena to tidy her room" is a job.
local function goes(text, read, opts)
    if read.kind ~= "todo" and read.kind ~= "event" or read.explicit or read.more or read.with then return nil end
    local w = words_of(text)
    local at = w[2] and (w[2].key == "to" and 2 or (w[2].key == "goes" or w[2].key == "going") and w[3] and w[3].key == "to" and 3) or nil
    if not at or not C.person_named(opts.people, (w[1].key:gsub(":$", ""))) or not place(w, at + 1, opts.people) then return nil end
    if read.kind == "event" and at == 3 then return nil end
    local lead = w[1].raw .. " " .. (at == 3 and w[2].raw .. " " or "") .. "to "
    if not read.date then
        if at == 2 and read.kind == "todo" then read.title = (from(w, 1):gsub("[%.!]+$", "")) end
        return nil
    end
    local there = C.parse(w[1].raw .. " at " .. from(w, at + 1), with(opts, { kind = "event", placed = true }))
    if there.kind ~= "event" or there.date ~= read.date or there.more then return nil end
    if there.title:find("^%S+%s+at%s") then there.title = there.title:gsub("^%S+%s+at%s+", lead, 1) elseif there.title:find("^at%s") then there.title = lead .. there.title:sub(4) end
    if there.with and there.with == read.with then there.with = nil end
    return there
end

local WITH_OTHERS = { "is%s+at", "is%s+with", "is%s+coming", "comes%s+to", "comes%s+for", "comes%s+with", "goes%s+home", "goes%s+with", "goes%s+%a+ing", "eats%s+at", "eats%s+with", "eats%s+lunch", "plays%s+at", "plays%s+with",
    "stays%s+at", "stays%s+with", "spends", "meets", "gets%s+picked", "gets%s+fetched", "gets%s+collected", "is%s+picked", "is%s+fetched", "is%s+collected", "has%s+lunch", "has%s+a%s+playdate" }

-- "Ben to us on Friday", "Mia over on Saturday": who comes.
local function comes(text, read, opts)
    if read.kind ~= "todo" or read.explicit or read.more or not (read.date or opts.day) then return nil end
    local w = words_of(text)
    if not w[2] or C.begins_job(w) or not w[1].raw:find("^%u") then return nil end
    local n = w[2].key == "over" and 1 or w[2].key == "to" and w[3] and (w[3].key == "us" or w[3].key == "ours") and 2 or nil
    if n and (w[2 + n] == nil or date_at(w, 2 + n, opts.today) or w[2 + n].key == "on" or w[2 + n].key == "at" or w[2 + n].key == "after" or w[2 + n].key == "for" or w[2 + n].key:find("^%d")) then
        local here = C.parse(w[1].raw .. " here " .. from(w, 2 + n), with(opts, { kind = "event", placed = true }))
        here.title = here.title:gsub("^(%S+) here", "%1 " .. (n == 1 and "over" or "to us"), 1)
        return here
    end
    local lower = " " .. flat(text) .. " "
    -- "Ben's mum over on Friday", "Jonas WFH Friday"
    if w[3] and w[3].key == "over" and w[1].key:find("'s$") or w[2].key == "wfh" then return C.parse(text, with(opts, { kind = "event", placed = true })) end
    for _, says in ipairs(WITH_OTHERS) do if lower:find("^%s%S+%s+" .. says .. "%s") then return C.parse(text, with(opts, { kind = "event", placed = true })) end end
    if lower:find("%ssleep[sing]*%s+over%s") or lower:find("%sstay[sing]*%s+over%s") or lower:find("%sis%s+visiting%s") then return C.parse(text, with(opts, { kind = "event", placed = true })) end
    return nil
end

-- ---------------------------------------------------------------------------
-- What is known of somebody, and what they wish for
-- ---------------------------------------------------------------------------

local FACTS = { "phone", "phone number", "number", "mobile", "mobile number", "passport number", "insurance number", "tax number", "account number", "id number", "weight", "height", "blood group", "blood type" }

local function a_fact(text, opts)
    local whose, rest = flat(text):match("^%s*(%S+)'s%s+(.+)$")
    if whose and rest:find("%d") or whose and rest:find("^blood%s") then
        for _, fact in ipairs(FACTS) do
            local behind = rest:sub(1, #fact) == fact and rest:sub(#fact + 1) or ""
            if behind:find("^%s*:?%s+is%s+%S") or behind:find("^%s*:?%s+%+?[%w]*%d") or behind:find("^%s*:%s*%S") or fact:find("^blood") and behind:find("^%s+%S") then return true end
        end
    end
    local who = flat(text):match("^%s*(%a+)%s+weighs%s+%d+[%d%.,]*%s*%a*%s*$")
    return who ~= nil and C.person_named(opts.people, who) ~= nil
end

local FOR_THE_DAY = { "for christmas", "for xmas", "for her birthday", "for his birthday", "for easter", "for advent" }

-- "Lena: head torch for Christmas" is what she may get, and no job of hers.
local function a_wish(text, read, opts)
    if read.kind ~= "todo" or read.date or read.explicit or read.repeats then return nil end
    local lower = flat(text):gsub("[%.!]+$", "")
    local meant = false
    for _, words in ipairs(FOR_THE_DAY) do meant = meant or lower:sub(-#words - 1) == " " .. words end
    local w = words_of(text)
    local p = meant and w[3] and C.person_named(opts.people, (w[1].key:gsub(":$", ""))) or nil
    local first = p and (w[2].key == "needs" or w[2].key == "wants") and 3 or 2
    if not p or #w < first + 2 or C.begins_job({ w[first], w[first + 1] }) then return nil end
    for i = 2, #w do if w[i].key == "to" or w[i].key == "is" or w[i].key == "with" or w[i].key == "at" then return nil end end
    local gift = C.parse("gift idea for " .. (p.short or p.name:match("^%S+")) .. ": " .. from(w, first), with(opts, { placed = true }))
    return gift.kind == "gift_idea" and gift or nil
end

-- ---------------------------------------------------------------------------
-- Two sentences with an "and" between them
-- ---------------------------------------------------------------------------

local HAS = set_of("has needs is gets goes wants have need")

-- "We need milk and eggs and Theo needs new gym shoes": where the second one begins, or nil.
local function second(text, opts)
    local w = words_of(text)
    for i = 3, #w - 3 do
        if w[i].key == "and" then
            local n = w[i + 1].key == "also" and 2 or w[i + 1].key == "then" and 2 or 1
            local p = w[i + n] and C.person_named(opts.people, w[i + n].key)
            if p and w[i + n + 1] and HAS[w[i + n + 1].key] and not C.person_named(opts.people, w[i - 1].key) and not (i == 3 and w[1].key == "both") then
                local before = {}
                for k = 1, i - 1 do before[k] = w[k].raw end
                return table.concat(before, " "), from(w, i + n)
            end
        end
    end
    return nil
end

local function told_apart(text, opts)
    local one, two = second(text, opts)
    if not one then return nil end
    local read = C.parse(one, opts)
    if read.more or read.job or read.kind == "move" or read.kind == "memory" then return nil end
    local other = C.parse(two, opts)
    if other.more or other.kind == "memory" or other.kind == "shopping" then return nil end
    if read.kind == "shopping" then read.job = two else read.more, read.split = { two }, true end
    return read
end

-- ---------------------------------------------------------------------------

-- "Plumber comes Tuesday 8-12": nobody goes there, and somebody has to be in.
local CALLERS = set_of("plumber electrician handyman babysitter sitter nanny cleaner technician delivery engineer painter carpenter gardener chimney boiler gasman")
function C.comes_home(title)
    local w = words_of(title)
    for i = 1, math.min(#w, 3) do if CALLERS[w[i].key] then return true end end
    return false
end

-- In a cell of the week, what is an event behind the name and with its day is one there too: "sick", "at Mia's".
function C.in_cell(read, text, cell, opts)
    if read.kind ~= "todo" or read.person_id and read.person_id ~= cell.id or read.more or read.also or read.repeats or read.explicit or not opts.day then return read end
    local w = words_of(text)
    if flat(text):find("^wfh$") or flat(text):find("^work%s+from%s+home$") then return C.parse(text, with(opts, { kind = "event" })) end
    if not w[1] or C.begins_job(w) then return read end
    local at_theirs = flat(w[1].raw):find("^%S+'s$") and w[1].raw:find("^%u") and not C.person_named(opts.people, (flat(w[1].raw):gsub("'s$", ""))) and (not w[2] or w[2].key == "after" or w[2].key == "from" or w[2].key == "until" or w[2].key:find("^%d"))
    local line = (cell.short or cell.name:match("^%S+")) .. (at_theirs and " at " or " ") .. text .. " " .. D.short(opts.day)
    local hub = C.parse(line, { today = opts.today, people = opts.people, me = opts.me })
    if hub.kind ~= "event" or hub.date ~= opts.day or hub.more or hub.also or hub.person_id ~= cell.id then return read end
    local event = C.parse(text, with(opts, { kind = "event", day = opts.day }))
    if event.date ~= opts.day then return read end
    return event
end

local whole = C.parse
function C.parse(text, opts)
    if opts.photos or opts.placed or opts.kind and opts.kind ~= "event" or not opts.people or not opts.today then return whole(text, opts) end
    text = tostring(text or "")
    if #text > 200 or text:find("\n") or text == "" then return whole(text, opts) end
    text = plainer(text, opts.people, opts.today)
    if opts.kind then return whole(text, opts) end
    if a_fact(text, opts) then return whole(text, with(opts, { kind = "note" })) end
    if not opts.day and not opts.one and not opts.single then
        local two = told_apart(text, opts)
        if two then return two end
    end
    local read = whole(text, opts)
    local w = words_of(text)
    local instead = goes(text, read, opts) or comes(text, read, opts) or a_wish(text, read, opts)
    if instead then return instead end
    -- "Jonas could you get bread on the way home": the list is everybody's.
    if read.kind == "shopping" and not read.hint and w[4] and (w[2].key == "can" or w[2].key == "could" or w[2].key == "please" or w[2].key == "would") then
        local buyer = C.person_named(opts.people, (w[1].key:gsub(",$", "")))
        if buyer then read.hint = "The list is for everybody: that " .. (buyer.short or buyer.name:match("^%S+")) .. " buys it is not noted." end
    end
    -- "Theo to Ben's Monday, Jonas picks him up 18:00": the first of the two.
    if read.more and read.kind == "todo" and not opts.single then
        local first = text:match("^([^,]+),")
        local gone = first and C.parse(first, with(opts, { single = true })) or nil
        if gone and gone.kind == "event" and gone.date == read.date then
            gone.more, gone.split = read.more, read.split
            return gone
        end
    end
    -- "Who can take Lena on Thursday" is asked of everybody, and not of her.
    if read.kind == "todo" and w[1] and w[1].key == "who" and read.person_id then
        local name = read.person_name:match("^%S+")
        if not read.title:lower():find(name:lower(), 1, true) then read.title = read.title .. " " .. name end
        read.person_id, read.person_name, read.unsure, read.may_be_past = nil, nil, nil, nil
    end
    -- "Helga can't on Wednesday" is news of that day.
    if read.kind == "todo" and read.date and read.person_id and w[2] and flat(read.title):find("^%S+%s+can'?n?o?t'?%s*%(?%a*%)?$") then return whole(text, with(opts, { kind = "event" })) end
    -- "Jonas Tuesday 6-14" is his shift, and not called Jonas.
    local p = read.kind == "event" and read.time_to and read.person_id and C.person_named(opts.people, read.title:lower())
    if p and p.id == read.person_id and not (p.birthday and D.age_on(p.birthday, opts.today, false) < 18) then read.title = "work shift" end
    -- "Jonas has Friday off"
    if read.kind == "event" then read.title = read.title:gsub("^(%S+)%s+has%s+off$", "%1 off") end
    -- The day that was read stands behind the name already: "New Year's Eve party 31 Dec".
    if read.kind == "event" and read.date then
        local before, tail = read.title:match("^(.+%S)%s+(%d%d?%s+%a+)$")
        local day = tail and date_at(words_of(tail), 1, opts.today)
        if day and day == read.date then read.title = before end
    end
    -- "Swimming goggles Theo", as "oven gloves": to buy, if she says so.
    if read.kind == "todo" and #w == 3 and not (read.date or read.time or read.repeats or read.hint or opts.day) and C.person_named(opts.people, w[3].key) and not C.begins_job(w) then read.thing = true end
    return read
end
