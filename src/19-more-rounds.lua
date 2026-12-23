-- FH.capture, four more lines about what comes again: "descale the kettle every 3 months, last done 1 October", "rubbish
-- every Monday, recycling every other Tuesday", "take pill every day at 8 and 20" and "dentist check twice a year".
-- Pure, like the rest of FH.capture.

local C, R, D = FH.capture, FH.when, FH.dates
local before = C.parse
local words_of, set_of = R.words_of, R.set_of

local EVERY = set_of("every each daily weekly monthly yearly")
local function rhythm_at(w)
    for i, word in ipairs(w) do if EVERY[word.key] or R.plural_day(word.key) then return i end end
    return nil
end

local function with(opts, more)
    local out = {}
    for k, v in pairs(opts) do out[k] = v end
    for k, v in pairs(more) do out[k] = v end
    return out
end

-- "Twice a year" is every 6 months, and "in term time" leaves the school holidays out.
local OFTEN = { { "twice", "every 6 months" }, { "two%s+times", "every 6 months" }, { "2%s+times", "every 6 months" }, { "2x", "every 6 months" }, { "four%s+times", "every 3 months" }, { "4%s+times", "every 3 months" }, { "4x", "every 3 months" } }
local function said(text)
    local line = " " .. text .. " "
    for _, one in ipairs(OFTEN) do line = line:gsub("(%s)" .. one[1] .. "%s+[ap]e?r?%s+year([%s,;%.])", "%1" .. one[2] .. "%2") end
    if rhythm_at(words_of(line)) then
        for _, lead in ipairs({ "only%s+in", "only%s+during", "in", "during" }) do line = line:gsub("%s" .. lead .. "%s+term%s*%-?time([%s,;%.])", " except school holidays%1") end
        line = line:gsub("[%s,]+term%s*%-?time%s+only([%s,;%.])", " except school holidays%1")
    end
    return FH.util.trim(line)
end

-- "Paint the fence on Friday this week" is on Friday, where that is still to come.
local function this_week(text, today)
    return (text:gsub("(%s)(%a+)%s+[tT]his%s+[wW]eek(%p*)$", function(gap, day, rest)
        local n = R.WEEKDAYS[day:lower()]
        return n and (n + 6) % 7 >= (D.weekday(today) + 6) % 7 and gap .. day .. rest or nil
    end))
end

-- "..., last done 1 October": the line without it, and that day.
local LAST = { "done", "changed", "time", "one", "cleaned", "replaced", "washed", "given", "had", "was" }
local function last_time(text, opts)
    local lower = text:lower()
    for _, word in ipairs(LAST) do
        local from, till = lower:find("[%s,;%(]+last%s+" .. word .. "[%s:]+")
        if from and from > 1 then
            local rest = text:sub(till + 1):gsub("^[wW]as%s+", ""):gsub("^[oO]n%s+", ""):gsub("^[iI]n%s+", "")
            local w = words_of(rest)
            local on
            local used = 1
            local month = w[1] and #w[1].key > 2 and R.MONTHS[w[1].key]
            if month and not (w[2] and w[2].key:find("^%d")) then
                on = string.format("%s-%02d-01", opts.today:sub(1, 4), month)
            else
                local iso, n = R.date_at(w, 1, opts.today)
                on = iso or nil
                used = n or 1
                if not on and w[1] and (w[1].key == "yesterday" or w[1].key == "today") then on, used = D.add(opts.today, w[1].key == "today" and 0 or -1), 1 end
                if on and on > opts.today and w[1] and R.WEEKDAYS[w[1].key] and used == 1 then on = D.add(on, -7) end
                local digits = w[1] and w[1].key:match("^%d+$") or "0"
                local count, unit = tonumber(digits), w[2] and w[2].key:match("^(week)s?$") or w[2] and w[2].key:match("^(day)s?$") or w[2] and w[2].key:match("^(month)s?$")
                if not on and count > 0 and count < 100 and unit and w[3] and w[3].key == "ago" then on, used = D.add(opts.today, -count * (unit == "day" and 1 or unit == "week" and 7 or 30)), 3 end
            end
            while on and on > opts.today do on = string.format("%04d", tonumber(on:sub(1, 4)) - 1) .. on:sub(5) end
            if on then
                local out = { text:sub(1, from - 1) }
                for i = used + 1, #w do out[#out + 1] = w[i].raw end
                return table.concat(out, " "), on
            end
        end
    end
    return nil
end

-- "Rubbish every Monday, recycling every other Tuesday": two things, each with its own rhythm.
local function two_rhythms(text, opts)
    for _, parts in ipairs({ { text:match("^([^,;]+)[,;]%s*([^,;]+)$") }, { text:match("^(.-%S)%s+and%s+(.+)$") } }) do
        local one, two = words_of(parts[1] or ""), words_of(parts[2] or "")
        local a, b = rhythm_at(one), rhythm_at(two)
        local new = a and b and a > 1 and b > 1 and two[1].key ~= "then" and two[1].key ~= "and" and not two[1].key:find("^%d")
        for i = 1, new and b - 1 or 0 do if C.person_named(opts.people, two[i].key) and b == 2 or R.WEEKDAYS[two[i].key] then new = false end end
        local first = new and before(parts[1], with(opts, { single = true }))
        local second = new and before(parts[2], with(opts, { single = true }))
        if first and first.repeats and second.repeats and not first.hint and not second.hint and first.title:find("%a%a") and second.title:find("%a%a") then
            first.more = { parts[2] }
            return first
        end
    end
    return nil
end

-- "Take pill every day at 8 and 20" is twice every day.
local function two_hours(text)
    local lead, one, two = text:match("^(.-%sat)%s+(%d%d?[:%.]?%d?%d?)%s+and%s+a?t?%s*(%d%d?[:%.]?%d?%d?)$")
    if not lead or not rhythm_at(words_of(lead)) then return nil end
    local function hour(said_so)
        local digits = said_so:match("^%d+")
        local n = tonumber(digits)
        return n and n < 24 and (said_so:find("[:%.]") and said_so or said_so .. ":00") or nil
    end
    one, two = hour(one), hour(two)
    return one and two and one ~= two and { lead .. " " .. one, lead .. " " .. two } or nil
end

function C.parse(text, opts)
    text = tostring(text or "")
    if not opts.people or opts.photos or #text > 200 or text:find("\n") then return before(text, opts) end
    local line = this_week(said(text), opts.today)
    local bare, on = nil, nil
    if rhythm_at(words_of(line)) then bare, on = last_time(line, opts) end
    if on then
        local read = before(bare, opts)
        if read.repeats and not read.more and (read.kind == "todo" or read.kind == "event") then
            local nxt = D.next_repeat(on, read.repeats, D.add(on, 1))
            local late = nxt and nxt < opts.today
            if nxt then
                read.date, read.also = late and opts.today or nxt, nil
                read.hint = late and "It was due " .. D.short(nxt, opts.today) .. ", so it starts today." or nil
                return read
            end
        end
    end
    local hours = not opts.single and two_hours(line)
    if hours then
        local read = before(hours[1], opts)
        if read.repeats and read.time and not read.more then
            read.more = { hours[2] }
            return read
        end
    end
    return not (opts.single or opts.kind) and two_rhythms(line, opts) or before(line, opts)
end
