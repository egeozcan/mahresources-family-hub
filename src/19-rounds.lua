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
    -- "Grocery run every Saturday Jonas, Mira and Lena in turns": named last, and nobody else is: she is one of the turns.
    if #small == 1 and #names > 1 and small[1].at > names[#names].at then
        local others = false
        for i = 1, #w do if (i < first or i > last) and C.person_named(opts.people, (w[i].key:gsub("'s$", ""))) then others = true end end
        if not others then return nil end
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

-- ---------------------------------------------------------------------------
-- But not on 28 December
-- ---------------------------------------------------------------------------

-- "Except 5 January", "but not on 28 and 29 December", "skip 4-8 January", "but not in January": the days a new series
-- leaves out. What stands in front of them, as patterns of the words.
local BUT = { { "except" }, { "excluding" }, { "but", "not" }, { "not" }, { "apart", "from" }, { "skip" }, { "skipping" }, { "without" } }
local WHOLE_DAYS = set_of("and or on & weekend weekends")
C.SKIPS_MAX = 60

-- The days in the words from..to of `w`, { iso, ... }, or nil when they are anything else than days.
local function days_said(w, from, to, today)
    local bare, months = true, {}
    for i = from, to do
        local key = w[i].key
        if not WHOLE_DAYS[key] and not R.WEEKDAYS[key] and not R.plural_day(key) then bare = false end
        if #key > 2 and R.MONTHS[key] and not R.WEEKDAYS[key] then months[#months + 1] = R.MONTHS[key]
        elseif key ~= "in" and key ~= "all" and key ~= "of" and not ANDS[key] then months.other = true end
    end
    -- "Every weekday except Wednesday" is another rhythm (FH.capture.parse).
    if bare or ANDS[w[to].key] then return nil end
    local out = {}
    if #months > 0 and not months.other then
        for _, month in ipairs(months) do
            local at = D.month_start(today)
            while tonumber(at:sub(6, 7)) ~= month do at = D.month_start(D.add(at, 31)) end
            for i = 0, D.diff(at, D.month_end_exclusive(at)) - 1 do out[#out + 1] = D.add(at, i) end
        end
        return out
    end
    local said = join(w, from, to):gsub("^[oO]n%s+", "")
    local read = before("x " .. said, { today = today, people = {}, kind = "event", single = true })
    if FH.util.trim(read.title) ~= "x" or not read.date or read.time or read.repeats or read.more then return nil end
    for _, iso in ipairs({ read.date, unpack(read.also or {}) }) do out[#out + 1] = iso end
    for i = 1, math.min(D.diff(read.date, read.ends_on) or 0, C.SKIPS_MAX) do out[#out + 1] = D.add(read.date, i) end
    return out
end

-- The line without its exception, the days of it, and the exception as it was said. nil without one.
local function without_days(text, today)
    local w = words_of(text)
    for i = 2, #w - 1 do
        for _, lead in ipairs(BUT) do
            local fits = true
            for k, key in ipairs(lead) do fits = fits and (w[i + k - 1] or {}).key == key or false end
            local from = i + #lead
            for to = fits and math.min(#w, from + 12) or 0, from, -1 do
                local days = days_said(w, from, to, today)
                if days then return FH.util.trim(join(w, 1, i - 1) .. " " .. join(w, to + 1)), days, join(w, i, to) end
            end
            if fits then break end
        end
    end
    return nil
end

-- Which of `read.left_out` are rounds of it: `read.skips`, each day once. One that would begin on such a day begins
-- with the round after it.
function C.leave_out(read)
    read.skips = nil
    if not read.left_out or not read.repeats or not read.date then return end
    local list, seen, starts = table.concat(read.left_out, ", "), {}, {}
    local out = {}
    for i, start in ipairs({ read.date, unpack(read.also or {}) }) do
        for _, iso in ipairs(read.left_out) do
            if iso >= start and not seen[iso] and #out < C.SKIPS_MAX and D.next_round(start, read.repeats, iso, nil, read.until_day) == iso then
                seen[iso] = true
                out[#out + 1] = iso
            end
        end
        -- The 31st stays the 31st: what is counted in months keeps its first day.
        starts[i] = not D.REPEAT_MONTHS[read.repeats] and read.repeats ~= "yearly" and D.next_round(start, read.repeats, start, list, read.until_day) or start
    end
    table.sort(out)
    table.sort(starts)
    read.date = table.remove(starts, 1)
    read.also = read.also and starts
    read.skips = #out > 0 and out or nil
end

-- "Not on Mon 28 Dec", as the preview and the message say it.
function C.skips_text(read, today)
    local days, said = read.skips, {}
    if not days then return nil end
    for i, iso in ipairs(days) do said[i] = D.short(iso, today) end
    if #days < 5 then return "not on " .. (#days > 1 and table.concat(said, ", ", 1, #days - 1) .. " and " or "") .. said[#days] end
    return "not on " .. #days .. " days from " .. said[1] .. " to " .. said[#days]
end

-- "The last day of every month" is what "monthly on the 31st" says. (A February has its last day, too.)
local LAST_DAY = { "[eE]very%s+[mM]onth,?%s+on%s+the%s+last%s+day", "[mM]onthly,?%s+on%s+the%s+last%s+day", "[eE]ach%s+[mM]onth,?%s+on%s+the%s+last%s+day", "[oO]n%s+the%s+last%s+day%s+of%s+each%s+[mM]onth" }

-- "Evry friday" is "every Friday", where a day or a stretch of time stands behind it.
local EVERY = set_of("evry evrey evey everey eveyr eveery evrry evvery erery evert ervery eery evrery evary")
local STRETCH = set_of("day week month year quarter other second third weekday weekend morning evening night")
local function every_time(text)
    return (text:gsub("(%a+)()", function(word, behind)
        local key = (text:sub(behind):match("^%s+(%w+)") or ""):lower()
        if not EVERY[word:lower()] or not (STRETCH[key] or R.WEEKDAYS[key] or R.plural_day(key) or key:find("^%d+$")) then return nil end
        return word:find("^E") and "Every" or "every"
    end))
end

-- "Every 3 months starting in March", "every 3 months, next on 15 January": where it begins, and no part of its name.
local function begins_with(text)
    if not text:lower():find("every%s") and not (text:lower() .. " "):find("%a%aly%s") then return text end
    text = text:gsub("(%s)[sSbB][te][ag][ri][tn]n?ing%s+in%s+(%a+)", function(space, month) return R.MONTHS[month:lower()] and space .. "from " .. month or nil end)
    for _, words in ipairs({ ",?%s+[nN]ext%s+on%s+", ",?%s+[nN]ext%s+one%s+on%s+", ",?%s+[nN]ext%s+one%s+", ",?%s+[nN]ext%s+time%s+on%s+", ",?%s+[nN]ext%s+time%s+", ",?%s+[fF]irst%s+on%s+", ",?%s+[fF]irst%s+one%s+on%s+", ",?%s+[fF]irst%s+time%s+on%s+", ",?%s+[nN]ext%s+" }) do
        text = text:gsub(words .. "([tT]?[hH]?[eE]?%s*%d[%w%.]*%s+%a+)", function(day) return R.MONTHS[day:lower():match("(%a+)$")] and " from " .. day or nil end)
    end
    return text
end

-- "Except school holidays", which stand on the calendar or do not: the line without it, or nil.
local function but_holidays(text)
    for _, lead in ipairs({ "but%s+not", "except", "excluding", "apart%s+from", "not", "without" }) do
        for _, which in ipairs({ "school%s+", "public%s+", "bank%s+", "" }) do
            for _, between in ipairs({ "%s+", "%s+in%s+", "%s+on%s+", "%s+during%s+", "%s+for%s+" }) do
                for _, article in ipairs({ "the%s+", "" }) do
                    local from, to = (text:lower() .. " "):find(",?%s+" .. lead .. between .. article .. which .. "holidays?[%s%p]")
                    if from then return text:sub(1, from - 1) .. text:sub(to), which:find("^[pb]") == nil, which:find("^school") ~= nil end
                end
            end
        end
    end
    return nil
end

function C.parse(text, opts)
    text = tostring(text or "")
    for _, words in ipairs(LAST_DAY) do text = text:gsub(words, "monthly on the 31st") end
    if #text < 300 and not text:find("\n") then text = begins_with(every_time(text)) end
    if opts.people and not opts.photos and #text < 300 and not text:find("\n") then
        local bare, school, by_name = but_holidays(text)
        local seen = bare and C.parse(bare, opts)
        if seen and seen.repeats and not seen.more and (seen.kind == "event" or seen.kind == "todo") then
            -- The school holidays stand on the calendar (src/51-no-school.lua); the hub knows no others.
            -- "Bins every Wednesday except holidays" are hardly those.
            if by_name or school and seen.kind == "event" then seen.but_school, seen.school_days = true, true else seen.hint = C.HOLIDAYS end
            return seen
        end
    end
    if opts.people and not opts.photos and #text < 300 and not text:find("\n") then
        local rest, days, said = without_days(text, opts.day or opts.today)
        local read = rest and rest ~= "" and C.parse(rest, opts)
        if read and read.repeats and (read.kind == "event" or read.kind == "todo" or read.kind == "dinner") then
            read.left_out = days
            for i, more in ipairs(read.more or {}) do read.more[i] = type(more) == "string" and more .. " " .. said or more end
            C.leave_out(read)
            if not read.skips and not read.hint then read.hint = "It does not come on " .. (#days == 1 and D.short(days[1], opts.today) or "those days") .. " anyway." end
            return read
        end
    end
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
