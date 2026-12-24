-- FH.capture, four more things a line can say about when and whose: "every school day", which leaves out the holidays;
-- "every Saturday in January", which ends with the month; "Lena Mon Wed Fri, Theo Tue Thu", who has it on which days;
-- and "Jonas then Mira then Lena", who take turns. Pure, like the rest of FH.capture.

local C, R, D = FH.capture, FH.when, FH.dates
local before, in_turns, parts = C.parse, C.goes_in_turns, C.apart
local words_of, set_of = R.words_of, R.set_of

local function join(w, from, to)
    local out = {}
    for i = from, to or #w do out[#out + 1] = w[i].raw end
    return table.concat(out, " ")
end
local ANDS = set_of("and & plus")
local EVERY = set_of("every each")
local OFTEN = set_of("daily weekly")
local function is_day(word) return word and (R.WEEKDAYS[word.key] ~= nil or R.plural_day(word.key) and true) or false end
local function is_often(w)
    for _, word in ipairs(w) do if EVERY[word.key] or OFTEN[word.key] or R.plural_day(word.key) then return true end end
    return false
end

-- "Every school day" and "on school days", and nothing that says "weekday" besides.
function C.on_school_days(text)
    local lower = " " .. tostring(text):lower():gsub("%-", " ") .. " "
    return (lower:find("%severy%s+school%s+days?[%s%p]") or lower:find("%seach%s+school%s+day[%s%p]") or lower:find("%son%s+school%s+days[%s%p]") or lower:find("%severy%s+schoolday[%s%p]") or lower:find("%son%s+schooldays[%s%p]")) ~= nil
        and not lower:find("%sweekdays?[%s%p]") and not lower:find("%sworkdays?[%s%p]")
end

-- "Every Saturday in January", "every day in January and February": from the first to the last day of it.
local LONG = set_of("year years month months quarter half")
local function in_month(text, today)
    local w, from, to = words_of(text), nil, nil
    local rhythm = nil
    for i, word in ipairs(w) do
        if word.key == "from" or word.key == "until" or word.key == "till" or word.key == "except" or word.key == "not" then return text end
        if EVERY[word.key] and w[i + 1] and not LONG[w[i + 1].key] and not (w[i + 2] and LONG[w[i + 2].key]) or OFTEN[word.key] or R.plural_day(word.key) then rhythm = rhythm or i end
        if rhythm and word.key == "in" and w[i + 1] and #w[i + 1].key > 2 and R.MONTHS[w[i + 1].key] and not from then
            from, to = i, i + 1
            if w[to + 1] and (ANDS[w[to + 1].key] or w[to + 1].key == "to") and w[to + 2] and #w[to + 2].key > 2 and R.MONTHS[w[to + 2].key] and not (w[to + 3] and w[to + 3].key:find("^%d+%.?$")) then to = to + 2 end
        end
    end
    if not from or w[to + 1] and w[to + 1].key:find("^%d%d%d%d$") then return text end
    local function begin(month, after)
        local at = D.month_start(after)
        while tonumber(at:sub(6, 7)) ~= month do at = D.month_start(D.add(at, 31)) end
        return at
    end
    local function said(iso)
        local _, month, day = D.parse(iso)
        return day .. " " .. D.MONTH_NAMES[month]
    end
    local first = begin(R.MONTHS[w[from + 1].key], today)
    local last = D.add(D.month_end_exclusive(begin(R.MONTHS[w[to].key], first)), -1)
    local days = (first > today and "from " .. said(first) .. " " or "") .. "until " .. said(last) .. (w[to].raw:match("[,;]$") or "")
    return R.squeeze(join(w, 1, from - 1) .. " " .. days .. " " .. join(w, to + 1))
end

-- "Clean bathroom every Saturday, Jonas then Mira then Lena": they take turns, in this order.
local function one_by_one(text, opts)
    local w = words_of(text)
    if not is_often(w) then return text end
    for i = 1, #w do
        local names, at, last, thens = {}, w[i].key == "first" and i + 1 or i, nil, 0
        while w[at] and C.person_named(opts.people, w[at].key) do
            names[#names + 1], last = w[at].raw:gsub("[,;%.]+$", ""), at
            at = at + 1
            local link = at
            if w[link] and ANDS[w[link].key] then link = link + 1 end
            if w[link] and w[link].key == "then" then thens, at = thens + 1, link + 1 elseif not w[last].raw:find(",$") then break end
        end
        if #names > 1 and thens > 0 and thens >= #names - 2 then
            return R.squeeze((join(w, 1, i - 1):gsub("[%s,;:]+$", "")) .. ", " .. table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names] .. " take turns " .. join(w, last + 1))
        end
    end
    return text
end

-- "Lena dishwasher Mondays, Theo Tuesdays", "school run Mon Wed Mira, Tue Thu Fri Jonas": the same with each name in front of
-- its days, "dishwasher Lena Mondays, Theo Tuesdays". Any other text comes back as it is.
local function names_first(text, opts)
    local pieces, job = {}, nil
    for piece in text:gmatch("[^,;]+") do pieces[#pieces + 1] = words_of(piece) end
    if #pieces < 2 or #pieces > 5 then return text end
    for k, w in ipairs(pieces) do
        local head = w[1] and C.person_named(opts.people, w[1].key) and w[1]
        local tail = #w > 1 and C.person_named(opts.people, w[#w].key) and w[#w] or nil
        local from, to = 1, #w
        if tail then to = to - 1 elseif head then from = 2 else return text end
        local days, at = {}, to
        while at >= from and (is_day(w[at]) or #days > 0 and (ANDS[w[at].key] or w[at].key == "on" or w[at].key == "every")) do
            if is_day(w[at]) then table.insert(days, 1, w[at].raw) end
            at = at - 1
        end
        if #days == 0 or (k == 1) ~= (at >= from) then return text end
        if k == 1 then job = join(w, from, at) end
        pieces[k] = (tail or head).raw .. " " .. table.concat(days, " ")
    end
    return job .. " " .. table.concat(pieces, ", ")
end

-- "Set the table every day Lena Mon Wed Fri, Theo Tue Thu": a line for each of them, { line, ... }, or nil. That it is
-- every week is said, or clear from so many days.
local function each_theirs(text, opts)
    local w, first, who, many, plural = words_of(names_first(text, opts)), nil, {}, 0, false
    local i = 1
    while i <= #w do
        local person = C.person_named(opts.people, (w[i].key:gsub("[:]+$", "")))
        local at, days = i + 1, {}
        while person and w[at] do
            if is_day(w[at]) and R.plural_day(w[at].key) and w[at].key:find("s$") and #w[at].key > 5 then plural = true end
            if is_day(w[at]) then days[#days + 1] = R.plural_day(w[at].key) and w[at].key:gsub("s$", "") or w[at].key
            elseif not (w[at].key == "on" or w[at].key == "every" or ANDS[w[at].key] and is_day(w[at + 1])) then break end
            at = at + 1
        end
        if #days > 0 then
            first = first or i
            who[#who + 1], many = { name = w[i].raw:gsub("[,:;]+$", ""), person = person, days = days }, many + #days
            i = at
            if w[i] and ANDS[w[i].key] then i = i + 1 end
        elseif first then return nil
        else i = i + 1 end
    end
    if #who < 2 or who[1].person.id == who[2].person.id or first == 1 then return nil end
    -- What stands in front of it: the job, and how often.
    local stop, often = first - 1, false
    local lead = w[stop - 1] and w[stop - 1].key or ""
    if OFTEN[w[stop].key] then often, stop = true, stop - 1
    elseif EVERY[lead] and (w[stop].key == "day" or w[stop].key == "week" or w[stop].key == "weekday") then often, stop = true, stop - 2 end
    often = often or plural
    local job = join(w, 1, stop):gsub("[%s,;:]+$", "")
    if stop < 1 or not job:find("%a") or not often and (many < 4 or is_often(words_of(job))) then return nil end
    local out = {}
    for k, one in ipairs(who) do out[k] = job .. " every " .. (#one.days > 1 and table.concat(one.days, ", ", 1, #one.days - 1) .. " and " or "") .. one.days[#one.days] .. " " .. one.name end
    return out
end

-- "Guitar from February every Monday 17:00", "every Monday 17:00 starting in February", "since 5 December": the
-- beginning stands behind the rest, said with "from".
local function begins_behind(text)
    if not is_often(words_of(text)) then return text end
    for _, says in ipairs({ "[sS]tarting%s+in", "[sS]tarting%s+from", "[bB]eginning%s+in", "[sS]tarts%s+in", "[sS]tarting", "[bB]eginning", "[aA]s%s+of", "[sS]ince" }) do
        text = text:gsub("(%s)" .. says .. "(%s+%a+)", function(gap, month) return R.MONTHS[month:lower():match("%a+")] and gap .. "from" .. month or nil end)
    end
    text = text:gsub("%s[sS]ince(%s+%d)", " starting%1")
    -- "From March to June" has both ends, and so has "every Tuesday March to June".
    text = text:gsub("(%S+%s+)(%a+)(%s+to%s+)(%a+)", function(lead, one, to, other)
        local months = #one > 2 and #other > 2 and R.MONTHS[one:lower()] and R.MONTHS[other:lower()]
        return months and not lead:find("^%d") and not lead:lower():find("^from%s") and not lead:lower():find("^in%s") and lead .. "from " .. one .. to .. other or nil
    end)
    text = text:gsub("(%s[fF]rom%s+)(%a+)%s+to%s+(%a+)", function(from, one, other) return R.MONTHS[one:lower()] and R.MONTHS[other:lower()] and from .. one .. " until " .. other or nil end)
    local thing, one, other, rest = text:match("^(.-%S)%s+[fF]rom%s+(%a+)%s+until%s+(%a+),?%s+(%a.*)$")
    if one and #one > 2 and #other > 2 and R.MONTHS[one:lower()] and R.MONTHS[other:lower()] and is_often(words_of(rest)) then
        return thing .. " " .. rest:gsub("[%.!]+$", "") .. " from " .. one .. " until " .. other
    end
    local what, month, behind = text:match("^(.-%S)%s+[fF]rom%s+(%a+)%s+(%a.*)$")
    if month and #month > 2 and R.MONTHS[month:lower()] and is_often(words_of(behind)) and not behind:lower():find("^to%s") and not behind:lower():find("^until%s") then
        return what .. " " .. behind:gsub("[%.!]+$", "") .. " from " .. month
    end
    return text
end

local function said_plainly(text, opts)
    if not opts.people or opts.photos or #text > 200 or text:find("\n") then return text end
    text = begins_behind(text)
    text = text:gsub("(%s)[oO]n%s+school%s+days", "%1every school day"):gsub("^[oO]n%s+school%s+days", "Every school day")
    return one_by_one(in_month(text, opts.day or opts.today), opts)
end

function C.goes_in_turns(text, opts)
    return in_turns(said_plainly(tostring(text or ""), opts), opts)
end

function C.apart(text, opts)
    if not (opts.photos or opts.single) and #tostring(text or "") < 200 and opts.people and each_theirs(tostring(text), opts) then return nil end
    return parts(text, opts)
end

function C.parse(text, opts)
    text = tostring(text or "")
    local plain = said_plainly(text, opts)
    local lines = opts.people and not (opts.photos or opts.single) and #text <= 200 and not text:find("\n") and each_theirs(plain, opts) or nil
    if lines then
        local read = C.parse(lines[1], opts)
        if read.repeats and not read.more and (read.kind == "todo" or read.kind == "event") then
            read.more = { unpack(lines, 2) }
            return read
        end
    end
    local read = before(plain, opts)
    -- "Snow day" and nothing else is about today.
    if read.kind == "todo" and not (read.date or opts.kind or read.repeats) and opts.people and not opts.photos and #text < 40 and FH.away.no_school_on(text) and not text:find("%?") then
        read = before("today " .. text, opts)
        if read.kind == "todo" then read.kind = "event" end
    end
    if read.repeats == "weekdays" and C.on_school_days(text) then read.school_days = true end
    return read
end
