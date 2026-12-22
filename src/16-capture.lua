-- Quick capture: one typed line to a dated, assigned entry.
--
--   FH.capture.parse(text, { today = "YYYY-MM-DD", people = { { id, name } } })
--     -> { kind, title, date, time, repeats, person_id, person_name, items }
--
-- Pure. The capture box shows the result before anything is saved and lets the
-- reader change the kind, so a wrong guess costs one tap. The parser prefers
-- leaving a word in the title over removing one it is not sure about.
--
-- kind: "todo", "event", "shopping", "memory" or "gift_idea".
-- Dates are read day first ("14.1.", "14/1/2027"), as the hub's users write them.

FH.capture = FH.capture or {}
local C = FH.capture
local D = FH.dates

C.KINDS = {
    { key = "todo", label = "To-do" },
    { key = "event", label = "Event" },
    { key = "shopping", label = "Shopping" },
    { key = "memory", label = "Memory" },
    { key = "gift_idea", label = "Gift idea" },
}

local MONTHS = {
    jan = 1, january = 1, feb = 2, february = 2, mar = 3, march = 3, apr = 4, april = 4, may = 5,
    jun = 6, june = 6, jul = 7, july = 7, aug = 8, august = 8, sep = 9, sept = 9, september = 9,
    oct = 10, october = 10, nov = 11, november = 11, dec = 12, december = 12,
}

-- Machine weekday names and their abbreviations, 0 = Sunday.
local WEEKDAYS = {
    sunday = 0, sun = 0, monday = 1, mon = 1, tuesday = 2, tue = 2, tues = 2, wednesday = 3, wed = 3,
    thursday = 4, thu = 4, thur = 4, thurs = 4, friday = 5, fri = 5, saturday = 6, sat = 6,
}
-- Abbreviations that are also ordinary words count only after "on", "by", "next"...
local AMBIGUOUS_DAY = { sun = true, sat = true, mon = true, wed = true }

local NUMBERS = { a = 1, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6 }

-- Words that may introduce a date or a time and go with it when it is removed.
local LEAD_WORDS = { on = true, by = true, before = true, at = true, ["until"] = true, due = true, from = true, this = true }

local function squeeze(s)
    return FH.util.trim((s:gsub("%s+", " ")))
end

-- Splits a line into words, keeping each word's spelling and a lower-case key
-- without the punctuation around it.
local function words_of(text)
    local out = {}
    for raw in text:gmatch("%S+") do
        local key = raw:lower():gsub("^[%(%[\"']+", ""):gsub("[%)%]\"',;:!%?]+$", "")
        out[#out + 1] = { raw = raw, key = key }
    end
    return out
end

local function ymd(y, m, d)
    if m < 1 or m > 12 or d < 1 or d > D.days_in_month(y, m) then return nil end
    return D.fmt(y, m, d)
end

-- A day and month with no year is the next one: "3 January" typed in December.
local function upcoming(m, d, today)
    local y = D.parse(today)
    for offset = 0, 4 do
        local iso = ymd(y + offset, m, d)
        if iso and D.diff(today, iso) >= 0 then return iso end
    end
    return nil
end

local function full_year(text)
    local y = tonumber(text)
    if #text == 2 then return 2000 + y end
    if #text == 4 then return y end
    return nil
end

-- The date a word (or two, or three) at position i names: iso, words used,
-- certain. An uncertain hit (a bare weekday abbreviation) needs a lead word.
local function date_at(w, i, today)
    local key = w[i].key
    local k2 = w[i + 1] and w[i + 1].key or ""
    local k3 = w[i + 2] and w[i + 2].key or ""

    if key == "today" or key == "tonight" then return today, 1, true end
    if key == "tomorrow" then return D.add(today, 1), 1, true end
    if key == "day" and k2 == "after" and k3 == "tomorrow" then return D.add(today, 2), 3, true end
    if key == "next" and k2 == "week" then return D.add(D.week_start(today), 7), 2, true end
    if key == "next" and k2 == "month" then return D.month_end_exclusive(today), 2, true end
    if key == "this" and k2 == "weekend" or key == "at" and k2 == "the" and k3 == "weekend" then
        return D.next_repeat(D.add(D.week_start(today), 5), "weekly", today), key == "at" and 3 or 2, true
    end
    if key == "in" then
        local n = tonumber(k2:match("^%d+$")) or NUMBERS[k2]
        if n and n <= 366 then
            if k3:match("^days?$") then return D.add(today, n), 3, true end
            if k3:match("^weeks?$") then return D.add(today, 7 * n), 3, true end
            if k3:match("^months?$") and n <= 24 then
                local y, m, d = D.parse(today)
                local index = y * 12 + m - 1 + n
                y, m = math.floor(index / 12), index % 12 + 1
                return D.fmt(y, m, math.min(d, D.days_in_month(y, m))), 3, true
            end
        end
    end

    -- "friday", "next friday": the coming one; "next" skips one that is in this week.
    local skip = key == "next" and 1 or 0
    local day = WEEKDAYS[skip == 1 and k2 or key]
    if day then
        local ahead = (day - D.weekday(today)) % 7
        if ahead == 0 then ahead = 7 end
        local iso = D.add(today, ahead)
        if skip == 1 and D.week_start(iso) == D.week_start(today) then iso = D.add(iso, 7) end
        return iso, 1 + skip, skip == 1 or not AMBIGUOUS_DAY[key]
    end

    if key:match("^%d%d%d%d%-%d%d%-%d%d$") and D.parse(key) then return key, 1, true end

    -- 14.1. | 14.01.2027 | 14/1 | 14/1/27. "14.1" without the last dot is a number.
    local raw = w[i].raw:gsub("^%(", ""):gsub("[%),;:!%?]+$", "")
    local d, m, y = raw:match("^(%d%d?)[%./](%d%d?)[%./](%d%d%d?%d?)$")
    if d and full_year(y) then
        local iso = ymd(full_year(y), tonumber(m), tonumber(d))
        if iso then return iso, 1, true end
    end
    d, m = raw:match("^(%d%d?)%.(%d%d?)%.$")
    if not d then d, m = raw:match("^(%d%d?)/(%d%d?)$") end
    if d and tonumber(m) >= 1 and tonumber(m) <= 12 then
        local iso = upcoming(tonumber(m), tonumber(d), today)
        if iso then return iso, 1, true end
    end

    -- "14 January", "14th Jan 2027", "January 14"
    local num = key:match("^(%d%d?)%.?$") or key:match("^(%d%d?)[snrt][tdh]$")
    local month, used = nil, 2
    if num then
        month = MONTHS[(k2:gsub("%.$", ""))]
    elseif MONTHS[(key:gsub("%.$", ""))] then
        num = k2:match("^(%d%d?)$") or k2:match("^(%d%d?)[snrt][tdh]$")
        month = num and MONTHS[(key:gsub("%.$", ""))]
    end
    if num and month then
        if k3:match("^20%d%d$") then
            local iso = ymd(tonumber(k3), month, tonumber(num))
            if iso then return iso, 3, true end
        end
        local iso = upcoming(month, tonumber(num), today)
        if iso then return iso, used, true end
    end
    return nil
end

-- A clock time at position i: "15:30", "3pm", "3:30 pm", "at 9", "9 o'clock".
local function time_at(w, i)
    local key = w[i].key
    local k2 = w[i + 1] and w[i + 1].key or ""
    local h, m, half = key:match("^(%d%d?):(%d%d)([ap]?m?)$")
    if not h then h, half = key:match("^(%d%d?)([ap]m)$") end
    if not h and k2 == "o'clock" then h = key:match("^(%d%d?)$") end
    if not h and i > 1 and w[i - 1].key == "at" then h = key:match("^(%d%d?)$") end
    if not h then return nil end
    local used = k2 == "o'clock" and 2 or 1
    if (half == nil or half == "") and (k2 == "am" or k2 == "pm") then half, used = k2, 2 end
    h, m = tonumber(h), tonumber(m or 0)
    if half == "am" or half == "pm" then
        if h < 1 or h > 12 then return nil end
        h = h % 12 + (half == "pm" and 12 or 0)
    end
    if h > 23 or m > 59 then return nil end
    return string.format("%02d:%02d", h, m), used
end

-- "every week", "every 2 weeks", "every other week", "every Tuesday", "weekly".
-- Returns the frequency, the words used and, for a weekday, its first date.
local ADVERBS = { daily = "daily", weekly = "weekly", fortnightly = "biweekly", monthly = "monthly", yearly = "yearly" }
local UNITS = { day = "daily", week = "weekly", month = "monthly", year = "yearly", fortnight = "biweekly" }
local function repeat_at(w, i, today)
    local key = w[i].key
    if ADVERBS[key] then return ADVERBS[key], 1 end
    if key ~= "every" and key ~= "each" then return nil end
    local k2 = w[i + 1] and w[i + 1].key or ""
    local k3 = w[i + 2] and w[i + 2].key or ""
    if UNITS[k2] then return UNITS[k2], 2 end
    local other = k2 == "other" or k2 == "second" or k2 == "2" or k2 == "two"
    if other and (k3 == "week" or k3 == "weeks") then return "biweekly", 3 end
    local day = WEEKDAYS[other and k3 or k2]
    if day then
        local iso = D.add(today, (day - D.weekday(today)) % 7)
        return other and "biweekly" or "weekly", other and 3 or 2, iso
    end
    return nil
end

-- The person whose name starts with this word, when exactly one does.
local function person_named(people, key)
    key = key:gsub("^@", ""):gsub("'s$", ""):gsub("\226\128\153s$", "")
    if #key < 2 then return nil end
    local hit = nil
    for _, p in ipairs(people or {}) do
        local first = tostring(p.name or ""):match("^%S+")
        if first and first:lower() == key then
            if hit then return nil end
            hit = p
        end
    end
    return hit
end

-- Who has to do it. Only forms that hand a job over count and are taken out of
-- the title: "Jonas: ...", "... (Jonas)", "@Jonas", "Jonas has to ...". A name
-- inside the sentence ("call Theo's teacher") is part of what has to be done.
local HANDOVER = { ["to"] = 1, ["should"] = 1, ["must"] = 1 }
local function assignee(w, people)
    for i, word in ipairs(w) do
        if word.raw:match("^@") or word.raw:match("^%(.+%)[%.,]?$") then
            local p = person_named(people, word.key)
            if p then return p, i, 1 end
        end
    end
    if w[1] and #w > 1 then
        local p = person_named(people, w[1].key)
        if p and w[1].raw:match(":$") then return p, 1, 1 end
        if p and HANDOVER[w[2].key] and #w > 2 then return p, 1, 2 end
        if p and #w > 3 and (w[2].key == "has" or w[2].key == "needs") and w[3].key == "to" then return p, 1, 3 end
    end
    return nil
end

-- The first person mentioned anywhere, and left in the text.
local function mentioned(w, people)
    for _, word in ipairs(w) do
        local p = person_named(people, word.key)
        if p then return p end
    end
    return nil
end
C.mentioned = function(text, people) return mentioned(words_of(text), people) end

local EVENT_WORDS = {
    appointment = true, party = true, concert = true, meeting = true, birthday = true, dentist = true,
    doctor = true, checkup = true, ["check-up"] = true, practice = true, training = true, lesson = true,
    visit = true, dinner = true, lunch = true, brunch = true, wedding = true, holiday = true, holidays = true,
    recital = true, match = true, competition = true, shift = true, shifts = true, nights = true, playdate = true,
}
local SAID = { said = true, says = true, asked = true, laughed = true, whispered = true }

-- What a line is, from its first words. Returns the kind and the text without
-- the words that only said what it is.
local function classify(text)
    local lower = text:lower()
    for _, p in ipairs({
        { "^shopping:%s*", "shopping" }, { "^memory:%s*", "memory" }, { "^gift idea:?%s*", "gift_idea" },
        { "^gift:%s*", "gift_idea" }, { "^gift for%s+", "gift_idea" }, { "^present for%s+", "gift_idea" },
        { "^to%-?do:%s*", "todo" }, { "^event:%s*", "event" },
        { "^we%s+are%s+out%s+of%s+", "shopping" }, { "^we're%s+out%s+of%s+", "shopping" },
        { "^out%s+of%s+", "shopping" }, { "^we%s+need%s+", "shopping" }, { "^buy%s+", "shopping" },
    }) do
        local _, stop = lower:find(p[1])
        if stop and stop < #text then return p[2], text:sub(stop + 1), true end
    end
    return nil, text, false
end

-- "milk, eggs and bread" to three items.
function C.items(text)
    local out = {}
    text = text:gsub("%s+[aA][nN][dD]%s+", ","):gsub("[;\n]", ",")
    for part in text:gmatch("[^,]+") do
        part = squeeze(part):gsub("%.$", "")
        if part ~= "" then out[#out + 1] = part end
    end
    return out
end

local function cut(w, i, used)
    -- Take the word that introduced the date with it, unless that empties the line.
    local first = i
    if i > 1 and LEAD_WORDS[w[i - 1].key] then first = i - 1 end
    for _ = first, i + used - 1 do table.remove(w, first) end
    return first
end

local function join(w)
    local parts = {}
    for _, word in ipairs(w) do parts[#parts + 1] = word.raw end
    return (squeeze(table.concat(parts, " ")):gsub("[%s,;:%-]+$", ""):gsub("^[%s,;:%-]+", ""))
end

function C.parse(text, opts)
    local today, people = opts.today, opts.people or {}
    text = squeeze(tostring(text or ""))
    local out = { title = text }
    local kind, rest, explicit = classify(text)
    local all = words_of(rest)

    -- A memory keeps every word: "yesterday" and "14:00" are part of the story.
    local quoted = rest:find('"', 1, true) or rest:find("\226\128\156", 1, true)
    local speaks = false
    for i = 1, math.min(3, #all) do speaks = speaks or SAID[all[i].key] or false end
    if kind == "memory" or (not kind and speaks and mentioned(all, people)) or (not kind and quoted and speaks) then
        out.kind, out.title, out.date = "memory", rest, today
        local p = mentioned(all, people)
        if p then out.person_id, out.person_name = p.id, p.name end
        return out
    end
    if kind == "shopping" then
        out.kind, out.items = "shopping", C.items(rest)
        out.title = table.concat(out.items, ", ")
        return out
    end
    if kind == "gift_idea" then
        local p = mentioned(all, people)
        if p then
            out.person_id, out.person_name = p.id, p.name
            if all[1] and person_named(people, all[1].key) == p and #all > 1 then table.remove(all, 1) end
        end
        out.kind, out.title = "gift_idea", join(all)
        return out
    end

    local w = all
    local who, at, used = assignee(w, people)
    if who then
        for _ = 1, used do table.remove(w, at) end
        out.person_id, out.person_name = who.id, who.name
    end

    -- The repeat first: "every Tuesday" holds a weekday that is not a single date.
    for i = 1, #w do
        local freq, n, first = repeat_at(w, i, today)
        if freq and #w > n then
            out.repeats, out.date = freq, first
            cut(w, i, n)
            break
        end
    end
    local deadline = false
    for i = 1, #w do
        local iso, n, certain = date_at(w, i, today)
        local lead = i > 1 and w[i - 1].key or ""
        if iso and (certain or LEAD_WORDS[lead]) and #w > n then
            out.date = iso
            deadline = lead == "by" or lead == "before" or lead == "until" or lead == "due"
            cut(w, i, n)
            break
        end
    end
    for i = 1, #w do
        local t, n = time_at(w, i)
        if t and #w > n then
            out.time = t
            cut(w, i, n)
            break
        end
    end

    out.title = join(w)
    if out.title == "" then out.title = rest end
    if not kind then
        local eventful = out.time ~= nil and not deadline
        if out.date and not deadline and not eventful then
            for _, word in ipairs(w) do eventful = eventful or EVENT_WORDS[word.key] or false end
        end
        kind = eventful and "event" or "todo"
    end
    out.kind = kind
    if out.time and not out.date then out.date = today end
    if out.repeats and not out.date then out.date = today end
    -- An event is about someone, so a name in it says whose it is.
    if kind == "event" and not out.person_id then
        local p = mentioned(w, people)
        if p then out.person_id, out.person_name = p.id, p.name end
    end
    out.explicit = explicit or nil
    return out
end
