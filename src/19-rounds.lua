-- FH.capture, what comes again and again: who takes a child in turns, and what takes several days
-- each time ("night duty 4 Jan to 7 Jan every 3 weeks", "away every weekend"). Pure, like the rest of FH.capture.

local C, R, D = FH.capture, FH.when, FH.dates
local before = C.parse
local words_of, set_of = R.words_of, R.set_of

local function join(w, from, to)
    local out = {}
    for i = from, to or #w do out[#out + 1] = w[i].raw end
    return (table.concat(out, " "):gsub("[%s,;:]+$", ""))
end

local function is_small(p, today) return p.birthday and D.age_on(p.birthday, today, false) < FH.hub.IS_GROWN or not p.birthday and p.role == "child" or false end

-- ---------------------------------------------------------------------------
-- Mira and Jonas take turns
-- ---------------------------------------------------------------------------

-- "Take turns driving him": what they do in turns, in so many words, is to go along.
local ALONG = set_of("drive driving take taking bring bringing fetch fetching collect collecting pick picking drop dropping go going accompany accompanying to with him her them there home up off and back")
local ANDS = set_of("and & or")

-- The words "take turns", "in turns", "alternate", and where they begin and end in `w`. nil without them.
local function turning(w)
    for i, word in ipairs(w) do
        local lead = i > 1 and w[i - 1].key or ""
        if word.key == "turns" and (lead == "take" or lead == "taking" or lead == "in" or lead == "by") then
            local from = i - 1
            if from > 1 and (w[from - 1].key == "will" or w[from - 1].key == "can") then from = from - 1 end
            return from, i
        end
        if word.key == "alternate" or word.key == "alternately" or word.key == "alternating" then return i, i end
    end
    return nil
end

-- "Theo swimming every Tuesday 16:00, Mira and Jonas take turns": what is left without the turns, and the
-- short names of those who take them. nil where nobody else is named, as with a chore of two: that stays one.
function C.goes_in_turns(text, opts)
    if not opts.people or opts.photos or #text > 200 or text:find("\n") then return nil end
    local w = words_of(text)
    local from, to = turning(w)
    if not from then return nil end
    local function one(i)
        local word = w[i]
        if not word or word.key:find("['\226]") then return nil end
        return (word.key == "i" or word.key == "me") and opts.me or C.person_named(opts.people, word.key)
    end
    -- The names right before it, and behind "in turns with".
    local names, first, last = {}, from, to
    while first > 1 and (one(first - 1) or ANDS[w[first - 1].key] and first > 2 and one(first - 2) and first < from) do
        first = first - 1
        if one(first) then table.insert(names, 1, { p = one(first), at = first }) end
    end
    local with = w[to + 1] and w[to + 1].key == "with"
    if #names < 2 or with then
        local at = with and to + 2 or to + 1
        while one(at) or w[at] and ANDS[w[at].key] and one(at + 1) and at > to + 1 do
            if one(at) then names[#names + 1] = { p = one(at), at = at } end
            last, at = at, at + 1
        end
    end
    -- "Swimming every Tuesday Theo, Mira and Jonas take turns driving": it is Theo's.
    local small, seen = {}, {}
    for i = #names, 1, -1 do
        if seen[names[i].p.id] then return nil end
        seen[names[i].p.id] = true
        if is_small(names[i].p, opts.today) then table.insert(small, 1, table.remove(names, i)) end
    end
    local drives, start = false, last
    while w[last + 1] and (ALONG[w[last + 1].key] or drives and one(last + 1)) do
        drives = drives or w[last + 1].key ~= "with"
        last = last + 1
    end
    -- "Take turns driving Theo to swimming": where he goes is what it is. "To pick up Theo from school" stays whole.
    local behind = {}
    for i = start + 2, last do if one(i) then behind[#behind + 1] = w[i].raw end end
    if #behind > 0 and not (w[last].key == "to" and w[last + 1]) then behind, last = {}, w[start + 1].key == "to" and start + 1 or start end
    if #names < 2 then return nil end
    local rest = join(w, 1, (w[first - 1] and w[first - 1].key == "with") and first - 2 or first - 1)
    for _, child in ipairs(small) do rest = rest .. " " .. child.p.name:match("^%S+") end
    if #behind > 0 then rest = rest .. " " .. table.concat(behind, " ") end
    rest = FH.util.trim(rest .. " " .. join(w, last + 1))
    local whose, event = {}, drives
    for i, word in ipairs(words_of(rest)) do
        local p = C.person_named(opts.people, (word.key:gsub("'s$", ""):gsub("\226\128\153s$", "")))
        if p and not seen[p.id] or p and is_small(p, opts.today) then whose[#whose + 1] = p end
        -- "Theo unihockey" is his, and "putting Theo to bed" is a job.
        event = event or p and i == 1 and p ~= (small[1] and small[1].p) and not word.key:find("['\226]") or C.is_event(word.key) or C.GOES[word.key] or i > 1 and R.time_at(words_of(rest), i) ~= nil or false
    end
    -- A cell of the week says whose it is.
    if #whose == 0 and opts.cell and event and not seen[opts.cell.id] then whose[1] = opts.cell end
    if #whose == 0 or #small > 0 and not event then return nil end
    local out = {}
    for i, name in ipairs(names) do out[i] = name.p.short or R.first_word(name.p.name) end
    return rest, out, whose, event
end

local function in_turns(text, opts)
    if opts.kind and opts.kind ~= "event" then return nil end
    local rest, names, whose, event = C.goes_in_turns(text, opts)
    if not rest then return nil end
    -- "Bath for Theo every Sunday, Mira and Jonas take turns" is a chore of the two.
    if not event and not opts.kind then
        return before(#names == 2 and rest .. " with " .. table.concat(names, " and ") .. " in turns" or table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names] .. " take turns " .. rest, opts)
    end
    local again = {}
    for key, value in pairs(opts) do again[key] = value end
    again.kind = "event"
    local read = C.parse(rest, again)
    if read.kind ~= "event" or read.more or read.title == "" then return nil end
    -- Of two children the second one stays in the name.
    if read.with and #whose > 1 and not read.title:find(read.with, 1, true) then read.title = read.title .. " with " .. read.with end
    if not read.person_id then read.person_id, read.person_name = whose[1].id, whose[1].name end
    read.with, read.turns = FH.rules.TURNS .. table.concat(names, ", "), true
    if not read.repeats and not read.hint then read.hint, read.unread = "How often? Choose it under Repeats, and they take turns.", "repeats" end
    return read
end

-- "Lena sets the table every day in turns with Theo": the two are named apart, and belong together.
local function together(text, opts)
    if opts.kind and opts.kind ~= "todo" or not opts.people then return nil end
    local w, at = words_of(text), nil
    local first = w[1] and C.person_named(opts.people, w[1].key)
    for i = 4, first and #w - 3 or 0 do if w[i].key == "in" and w[i + 1].key == "turns" and w[i + 2].key == "with" then at = i end end
    local other = at and C.person_named(opts.people, w[at + 3].key)
    if not other or other.id == first.id or w[at + 4] and (ANDS[w[at + 4].key] or w[at + 3].raw:find(",$")) then return nil end
    local read = before(join(w, 2, at - 1) .. " " .. join(w, at + 4) .. " " .. w[1].raw .. " in turns with " .. w[at + 3].raw, opts)
    return read.kind == "todo" and read.person_id == first.id and tostring(read.with):find(FH.rules.TURNS, 1, true) == 1 and read or nil
end

-- ---------------------------------------------------------------------------
-- Several days, again and again
-- ---------------------------------------------------------------------------

local EACH = set_of("every each most")
-- "Every weekend", "every other weekend", "on weekends": Saturday and Sunday.
local function weekends(text)
    local w = words_of(text)
    for i = 2, #w do
        if w[i].key == "weekends" and w[i - 1].key ~= "no" and w[i - 1].key ~= "except" then return true end
        if w[i].key == "weekend" and (EACH[w[i - 1].key] or i > 2 and EACH[w[i - 2].key]) then return true end
    end
    return false
end

-- "4 Jan to 7 Jan every 3 weeks": these days, every three weeks, and not one day until the 7th.
local function in_blocks(read, text, opts)
    if read.also or read.more or not read.repeats or not read.date then return read end
    local lower = " " .. text:lower() .. " "
    -- "Jonas nights Mon-Thu every 3 weeks": the days are read without the rhythm.
    if (D.REPEAT_DAYS[read.repeats] or 0) >= 14 and not read.ends_on and not lower:find("%suntil%s") then
        local bare, n = text:gsub("[,%s]+[eE]very%s+%w+%s+[wW]eeks?", "", 1)
        local days = n == 1 and before(bare, opts) or {}
        if days.kind == "event" and days.ends_on and not (days.repeats or days.also or days.more) and D.diff(days.date, days.ends_on) < D.REPEAT_DAYS[read.repeats] then
            days.repeats, days.hint, days.unread, days.week = read.repeats, nil, nil, nil
            return days
        end
    end
    if not read.time and not read.ends_on and weekends(text) and D.weekday(read.date) == 6 and (read.repeats == "weekly" or read.repeats == "biweekly" or read.repeats:find("^month")) then
        local away = read.kind == "todo" and not opts.kind and (read.title:lower() == "away" or read.title:lower():find("^we are away") or C.whereabouts(read.title, opts))
        if away then
            local again = {}
            for key, value in pairs(opts) do again[key] = value end
            again.kind = "event"
            read = C.parse(text, again)
            return read
        end
        -- "Football every weekend" is one match.
        local match = false
        for _, word in ipairs(words_of(read.title)) do match = match or C.SPORTS[word.key] or C.GOES[word.key] or false end
        if read.kind == "event" and not match then read.ends_on = D.add(read.date, 1) end
        return read
    end
    if read.kind == "event" and read.until_day and not read.ends_on and not lower:find("%suntil%s") and not lower:find("%still?%s") then
        local step = D.REPEAT_DAYS[read.repeats] or read.repeats ~= "weekdays" and 28 or 0
        local days = D.diff(read.date, read.until_day)
        if step >= 7 and days > 0 and days < step then read.ends_on, read.until_day = read.until_day, nil end
    end
    return read
end

-- ---------------------------------------------------------------------------
-- Tuesdays at five and Thursdays at half past four
-- ---------------------------------------------------------------------------

-- "Judo Tue 17:00 and Thu 16:30 every week": a line for each of them, or nil. Without a rhythm they are two single
-- days, which C.parts reads.
local function two_days(text)
    local w, at, plural = words_of(text), nil, false
    -- The weekday and its hour that begin at `i`, and where they end.
    local function one(i)
        local day = w[i] and R.WEEKDAYS[w[i].key] ~= nil and w[i].key or w[i] and R.plural_day(w[i].key) and w[i].key:gsub("s$", "") or nil
        local from = w[i + 1] and w[i + 1].key == "at" and i + 2 or i + 1
        if not day or not w[from] or not w[from].key:find("^%d%d?[:%.]%d%d") then return nil end
        return day .. " " .. w[from].raw:gsub(",$", ""), from, day ~= w[i].key
    end
    for i = 1, #w - 3 do
        local first, stop, many = one(i)
        local nxt = first and (w[stop + 1] and ANDS[w[stop + 1].key] and stop + 2 or w[stop].raw:find(",$") and stop + 1) or nil
        while nxt and w[nxt] and (w[nxt].key == "on" or w[nxt].key == "every") do nxt = nxt + 1 end
        local second, last = nil, nil
        if nxt then second, last = one(nxt) end
        if second and not at then at, plural = { i, last, first, second }, many end
    end
    if not at then return nil end
    local head, tail = join(w, 1, at[1] - 1), join(w, at[2] + 1)
    head = head:gsub("%s+[oO]n$", "")
    local rest, n = (" " .. head .. " \1 " .. tail .. " "):gsub("%s[eE]very%s+[wW]eek%s", " "):gsub("%s[wW]eekly%s", " ")
    rest = rest:gsub("%s[eE]very%s\1", " \1")
    if rest:lower():find("%severy%s") or not plural and not (" " .. text:lower() .. " "):find("%severy%s") and not (" " .. text:lower() .. " "):find("%sweekly%s") or n > 1 then return nil end
    local function line(day) return R.squeeze((rest:gsub("\1", "every " .. day))) end
    return line(at[3]), line(at[4])
end

function C.parse(text, opts)
    text = tostring(text or "")
    local first, second = nil, nil
    if opts.people and not (opts.photos or opts.single or opts.kind) then first, second = two_days(text) end
    if second then
        local read = C.parse(first, opts)
        if read.kind == "event" and read.time and not (read.more or read.also) then
            read.more = { second }
            return read
        end
    end
    local read = in_turns(text, opts) or together(text, opts) or before(text, opts)
    if not opts.people or opts.photos or read.kind ~= "event" and read.kind ~= "todo" then return read end
    return in_blocks(read, text, opts)
end

-- The comma before "Mira and Jonas take turns" is not one between two things.
local apart = C.apart
function C.apart(text, opts)
    if C.goes_in_turns(tostring(text or ""), opts) then return nil end
    return apart(text, opts)
end
