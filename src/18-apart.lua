-- FH.capture, what is said around one entry and what is several of them: "the kids", a shift
-- "until Sunday", a birthday, something to buy "for Saturday", and the line that holds a whole
-- head: "get milk, call the dentist and sign the form". Pure, like the rest of FH.capture.

local C, R, D = FH.capture, FH.when, FH.dates
local words_of, date_at, time_at, squeeze, set_of = R.words_of, R.date_at, R.time_at, R.squeeze, R.set_of
local LEADS = set_of("on by before at for this until till til from due")

local function join(words, from, to)
    local out = {}
    for i = from or 1, to or #words do out[#out + 1] = words[i].raw end
    return table.concat(out, " ")
end

-- ---------------------------------------------------------------------------
-- Several entries in one line
-- ---------------------------------------------------------------------------

-- What one does with one thing. "Call the dentist and ask about braces" is one call, and so is
-- all that speaks of "it".
local DOES = set_of("answer arrange bake book buy call cancel change check clean clear collect cook email empty feed fetch fill find finish fix get hang hoover install iron mend mow order organise "
    .. "organize pack paint pay phone pick plan post prepare print register renew repair reply return ring schedule send sew sign sort submit take text tidy transfer update upload vacuum wash water wrap write")
local LEANS = set_of("it them him her they that this there back to for with about at in on by up out off down over again everything all")
local PARTICLE = set_of("up out off down")
local SAME = set_of("appointment slot date time form it answer")

-- What a piece of the line is: "thing" for the shopping list, "job", "plan", or nil.
local function piece_of(text, own)
    local w = words_of(text)
    if #w == 0 then return nil end
    local buys = (w[1].key == "buy" or w[1].key == "get") and #w > 1
    local bare = buys and join(w, 2) or text
    if C.staple(bare:lower()) then return "thing", bare end
    if #w < 2 then return nil end
    for i = 2, #w do
        local key = w[i].key
        if key == "it" or key == "them" or key == "him" or key == "her" or key == "they" then return nil end
    end
    local read = C.parse(text, own)
    if read.hint or read.more then return nil end
    if DOES[w[1].key] and not (w[1].key == "water" and w[2].key:find("^bottles?$")) then
        local at = PARTICLE[w[2].key] and w[3] and 3 or 2
        if LEANS[w[at].key] and not date_at(w, at, own.today) then return nil end
        if read.kind == "shopping" then return "thing", bare end
        return read.kind == "todo" and not read.repeats and "job" or nil, text
    end
    -- "Theo gym bag tomorrow", "Lena choir Wed 17:00": somebody's, or with a day.
    local whose = C.person_named(own.people, w[1].key) ~= nil
    if (read.kind == "event" or read.kind == "todo") and read.date and (whose or read.time) and read.title ~= "" then return "plan", text end
    return nil
end

-- A day alone, and a time alone.
function C.names_day(text, today)
    local w = words_of(text)
    for i = 1, #w do if date_at(w, i, today) then return true end end
    return false
end
function C.says_time(text)
    local w = words_of(text)
    for i = 1, #w do if time_at(w, i) then return true end end
    return false
end
local function has_day(text, today)
    local w = words_of(text)
    for i = 1, #w do if date_at(w, i, today) or time_at(w, i) then return true end end
    return false
end

-- "Get milk, call dentist and sign form", "milk, call dentist, theo gym bag tomorrow", "call
-- school and email landlord tomorrow": the lines they would be, one below the other, or nil when
-- one of them does not stand by itself. What is to buy is one line.
function C.apart(text, opts)
    text = squeeze(tostring(text or ""))
    if text:find('[%?!"\n:]%s') or text:find("\226\128[\156\158]") or #text > 200 then return nil end
    local parts, anded = {}, false
    -- A full stop ends a piece, and not that of "Dr. Weber" or "14. January".
    local marked = text:gsub("(%a%a%a)%.%s+", "%1, "):gsub("%s*;%s*", ", ")
    for piece in (marked .. ","):gmatch("%s*(.-)%s*,") do
        if piece ~= "" then
            local w, from = words_of(piece), 1
            for i = 2, #w - 1 do
                if (w[i].key == "and" or w[i].key == "&") and (DOES[w[i + 1].key] and w[i + 2] or C.staple(join(w, from, i - 1):lower()) or i == 2 and from == 1 and #w == 3 or w[from].key == "get" or w[from].key == "buy") then
                    if i > from then parts[#parts + 1] = join(w, from, i - 1) end
                    from, anded = i + 1, true
                elseif i == 2 and from == 1 and (w[1].key == "and" or w[1].key == "then") then
                    from = 2
                end
            end
            parts[#parts + 1] = join(w, from)
        end
    end
    if #parts < 2 or #parts > 8 then return nil end
    local own = { today = opts.today, people = opts.people, me = opts.me, single = true }
    local things, lines, jobs, dated, plans = {}, {}, 0, 0, 0
    for i, part in ipairs(parts) do
        part = part:gsub("^[aA]nd%s+", ""):gsub("^[tT]hen%s+", "")
        local kind, said = piece_of(part, own)
        if not kind then return nil end
        if kind == "thing" then
            if #things == 0 then lines[#lines + 1] = things end
            things[#things + 1] = said
        else
            jobs = jobs + 1
            if kind == "plan" then plans = plans + 1 end
            -- "Call the dentist and book the appointment" is one job.
            local w = words_of(said)
            if kind == "job" and i > 1 and (SAME[w[#w].key] and #parts == 2) then return nil end
            lines[#lines + 1] = said
            if has_day(said, opts.today) then dated = dated + 1 end
        end
    end
    -- What is to buy beside one job is read as one already, plans are (C.parts), and a list is a list.
    if jobs == 0 or plans == #lines or #lines == 2 and dated == 2 or #lines < 2 or #lines == 2 and jobs == 1 and not text:find("%a%a%.%s") then return nil end
    -- "... and email the landlord tomorrow": the day behind the last job is that of both.
    local last = lines[#lines]
    if anded and dated == 1 and #lines == jobs and type(last) == "string" and has_day(last, opts.today) then
        local w = words_of(last)
        for i = 2, #w do
            local _, used = date_at(w, i, opts.today)
            if used and i + used - 1 == #w then
                local from = LEADS[w[i - 1].key] and i - 1 or i
                for n = 1, #lines - 1 do lines[n] = lines[n] .. " " .. join(w, from) end
                break
            end
        end
    end
    for i, line in ipairs(lines) do
        if type(line) == "table" then lines[i] = #line == 1 and not C.staple(line[1]:lower()) and "buy " .. line[1] or table.concat(line, ", ") end
    end
    return lines
end

-- "Theo swimming Tue 16:00 Lena choir Wed 17:00": behind the time somebody else begins, and
-- something with a day of its own. The line with a comma there, or nil.
local function run_on(text, opts)
    local w = words_of(text)
    if #w < 6 or text:find("[,;:]%s") or not C.person_named(opts.people, w[1].key) then return nil end
    for i = 4, #w - 2 do
        local p = C.person_named(opts.people, w[i].key)
        if p and p ~= C.person_named(opts.people, w[1].key) and time_at(w, i - 1) and not date_at(w, i + 1, opts.today) and not time_at(w, i + 1) and has_day(join(w, i + 1), opts.today) then
            return join(w, 1, i - 1) .. ", " .. join(w, i)
        end
    end
    return nil
end

-- "Jonas early Mon Tue, late Thu Fri", "nights Mon-Wed, off Thu", "Jonas: Mon early, Tue late": every
-- shift is his, and each kind of shift is an entry. A roster runs forward: the nights behind
-- next week's Wednesday are not those of this Friday. The lines, or nil.
local SHIFT = set_of("early late night nights lates earlies off free")
local WORDS_OF_SHIFT = set_of("shift shifts duty")
local function shifts(text, opts)
    text = text:gsub("^(%S+)%s+%-%s+", "%1 ")
    -- "Jonas next week: early Mon, off Tue", "... next week" at its end: those of that week.
    local monday = nil
    local name, rest = text:match("^(%S+)%s+[nN]ext%s+[wW]eek:?%s+(.+)$")
    if not name then name, rest = text:match("^(%S+)%s+(.+)%s+[nN]ext%s+[wW]eek%p*$") end
    if name then text, monday = name .. " " .. rest, D.add(D.week_start(opts.today), 7) end
    local w = words_of(text)
    if #w < (monday and 3 or 5) or not C.person_named(opts.people, w[1].key) or w[1].raw:find("'s") then return nil end
    local function day_at(i)
        local from, last, long = R.range_at(w, i, opts.today)
        if not (from and last and from < last) then
            from, long = date_at(w, i, opts.today)
            last = from
        end
        if not from then return nil end
        while monday and from < monday do from, last = D.add(from, 7), D.add(last, 7) end
        while monday and from >= D.add(monday, 7) do from, last = D.add(from, -7), D.add(last, -7) end
        return from, last, long
    end
    local function hours(i) return w[i] and w[i].key:find("^%d%d?[:%.]?%d*%-%d%d?[:%.]?%d*$") and true or false end
    local days_first = day_at(2) ~= nil
    if not days_first and not SHIFT[w[2].key] then return nil end
    -- The shift, with its hours, and its days, in either order.
    local groups, i = {}, 2
    while w[i] do
        if w[i].key == "and" or w[i].key == "&" then i = i + 1 end
        if not w[i] then return nil end
        local group = { days = {} }
        local function said()
            -- "Mon 6-14" is a shift with its hours only.
            if days_first and hours(i) then
                group.words = "shift " .. w[i].raw:gsub(",$", "")
                i = i + 1
                return true
            end
            if not (w[i] and SHIFT[w[i].key]) then return false end
            local from = i
            i = i + 1
            if w[i] and WORDS_OF_SHIFT[w[i].key] then i = i + 1 end
            if hours(i) and (days_first or not day_at(i)) then i = i + 1 end
            group.words = join(w, from, i - 1):gsub(",$", ""):gsub(",(%s)", "%1")
            return true
        end
        local function when()
            while w[i] do
                local at = (w[i].key == "and" or w[i].key == "on" or w[i].key == "&") and i + 1 or i
                local from, last, used = nil, nil, nil
                if w[at] then from, last, used = day_at(at) end
                if not from or days_first and #group.days > 0 and at > i and w[at + used] and (SHIFT[w[at + used].key] or hours(at + used)) then break end
                group.days[#group.days + 1] = { from, last, join(w, at, at + used - 1):gsub(",$", "") }
                i = at + used
            end
            return #group.days > 0
        end
        if days_first then
            if not (when() and said()) then return nil end
        elseif not (said() and when()) then
            return nil
        end
        groups[#groups + 1] = group
    end
    if #groups < 2 and not monday then return nil end
    local out, before = {}, nil
    for k, group in ipairs(groups) do
        local days, dated, prior = {}, monday ~= nil, before
        -- "Wed 31.12." would be one day: where one of them has to be a date, all of them are.
        for _, day in ipairs(group.days) do
            if not monday and prior and day[1] < prior then
                day[1], day[2] = D.add(day[1], 7), D.add(day[2], 7)
                dated = dated or not day[3]:find("%d")
            end
            prior = day[2]
        end
        for d, day in ipairs(group.days) do
            local from, last, words = day[1], day[2], day[3]
            if dated and not words:find("%d") then
                words = tonumber(from:sub(9)) .. "." .. tonumber(from:sub(6, 7)) .. "." .. (last ~= from and "-" .. tonumber(last:sub(9)) .. "." .. tonumber(last:sub(6, 7)) .. "." or "")
            end
            before, days[d] = last, words
        end
        out[k] = w[1].raw:gsub("[:,]$", "") .. " " .. group.words .. " " .. table.concat(days, " "):gsub("(%d%.%d%d?%.) (%d)", "%1, %2")
    end
    return out
end

-- ---------------------------------------------------------------------------
-- "The kids"
-- ---------------------------------------------------------------------------

-- "Kids clothes", "kids party" and "kids menu" are a kind of thing.
local FOR_KIDS = set_of("clothes party parties menu club room shoes shampoo toothpaste books book bags bag things stuff tv film bike bikes birthday playlist show concert and or are were was")

local function children(opts)
    local out = {}
    for _, p in ipairs(opts.people or {}) do
        if p.home ~= false and p.birthday and D.age_on(p.birthday, opts.today, false) < FH.hub.IS_GROWN then out[#out + 1] = p end
    end
    return out
end

C.children = children

-- The line with their names in the place of "the kids", what was said there, and the names.
local function named_kids(text, opts)
    local w = words_of(text)
    local at = w[1] and (w[1].key == "the" or w[1].key == "our" or w[1].key == "my") and 2 or 1
    if not w[at] or w[at].key ~= "kids" and w[at].key ~= "children" or not w[at + 1] or FOR_KIDS[w[at + 1].key] then return nil end
    local kids, names = children(opts), {}
    if #kids == 0 then return nil end
    for i, p in ipairs(kids) do names[i] = p.short or R.first_word(p.name) end
    local all = #names == 1 and names[1] or table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
    return all .. " " .. join(w, at + 1), join(w, 1, at), all, kids, names
end

-- ---------------------------------------------------------------------------
-- One line
-- ---------------------------------------------------------------------------

local PAPERS = set_of("card cards box book books form forms slip permission costume folder certificate money letter bottle")
local SAYS = set_of("is was has moved now not cancelled canceled called off")
local FIRSTS = set_of("snow frost snowdrops snowdrop swallow strawberry strawberries ladybird")

-- "Beer for Friday", "milk, eggs and wine for Saturday": all of it is bought. The day stays with
-- the last of them. nil for anything else.
local function bought_for(text, opts)
    local w = words_of(text)
    for i = 2, #w - 1 do
        if w[i].key == "for" then
            local at = (w[i + 1].key == "this" or w[i + 1].key == "next" or w[i + 1].key == "the") and w[i + 2] and i + 2 or i + 1
            local iso, used = date_at(w, i + 1, opts.today)
            if not iso then iso, used = date_at(w, at, opts.today) else at = i + 1 end
            if (not iso or at + used - 1 ~= #w) and not (at == #w and w[at].key == "weekend") then return nil end
            local items = C.items((join(w, 1, i - 1):gsub("^[bB]uy%s+", ""):gsub("^[gG]et%s+", "")))
            for _, item in ipairs(items) do
                if not C.staple(item:lower()) then return nil end
            end
            if #items == 0 then return nil end
            items[#items] = items[#items] .. " " .. join(w, i)
            return items
        end
    end
    return nil
end

-- "Jonas nights until Sunday": it has begun, today or on the day of the "Add".
local function begun(read, text, opts)
    local from = text:lower():find("%suntil%s") or text:lower():find("%still%s")
    if not from or read.kind ~= "todo" and not opts.day or read.ends_on or read.repeats then return nil end
    local before = words_of(text:sub(1, from - 1))
    if #before < 2 or not C.lasts(before, opts.people) or has_day(text:sub(1, from - 1), opts.today) then return nil end
    local _, month, day = D.parse(opts.day or opts.today)
    local again = C.parse(text:sub(1, from - 1) .. " " .. string.format("%d.%d.", day, month) .. text:sub(from), { today = opts.today, people = opts.people, me = opts.me, single = true })
    return again.kind == "event" and again.ends_on and not again.time and again or nil
end

-- "Emma's birthday 3 Feb" comes every year. What the hub knows of somebody's is said.
local function birthday(read, text, opts)
    if text:lower():find("month%p*$") or read.kind ~= "event" or not read.date or read.time or read.repeats or read.ends_on or read.also then return end
    local w = words_of(read.title)
    local at = nil
    for i, word in ipairs(w) do if word.key == "birthday" or word.key == "bday" then at = i end end
    if not at or #w > 3 or at ~= #w and at ~= 1 or #w > 1 and at == 1 and C.is_event(w[2].key) then return end
    read.repeats = "yearly"
    local p = read.person_id and FH.hub.person_in(opts, read.person_id) or nil
    if not p or #w > 2 then return end
    local name = p.short or R.first_word(p.name)
    local known = type(p.birthday) == "string" and D.parse(p.birthday) and p.birthday or nil
    if known and known:sub(6) == read.date:sub(6) then
        read.hint = "The hub knows this one from " .. name .. "'s page and shows it every year. There is no need to add it."
    elseif known then
        read.hint = "On " .. name .. "'s page the birthday is " .. D.short(read.date:sub(1, 5) .. known:sub(6)):gsub("^%a+ ", "") .. ". If that is wrong, change it there."
    end
end

-- What is said in another way than the reader of a line knows it. The line, and the day that only
-- belongs to its name, "a table for the 15th".
local TO_BOOK = set_of("book reserve order")
local FETCH = set_of("get fetch collect")
local BEFORE_HOUR = set_of("at half past to -")
-- Whether what begins at `i` takes place, so that a number before it is the hour: "hairdresser",
-- "climbing comp", "Dr. Weber", and not "loads of washing" or "friends for dinner".
local MANY = set_of("people kids children adults guests")
local function hour_before(w, i, opts)
    local key = w[i].key
    if C.TITLES[(key:gsub("%.$", ""))] or C.person_named(opts.people, key) or C.is_event(key) or C.GOES[key] or C.TRADES[key] or C.OFFICES[key] then return true end
    if MANY[key] or key:find("[^s]s$") or C.begins_job({ w[i] }) or date_at(w, i, opts.today) then return false end
    for k = i + 1, math.min(#w, i + 2) do
        if w[k].key == "for" or w[k].key == "of" then return false end
        if C.is_event(w[k].key) or C.GOES[w[k].key] or C.EXAMS[w[k].key] then return true end
    end
    return false
end

local DAYTIME = set_of("morning afternoon evening night today tonight tomorrow")
local SPEAKS = set_of("he she they")
local function worded(text, opts)
    local w = words_of(text)
    local n, first = #w, w[1] and w[1].key or ""
    if n < 2 then return text end
    -- "What about risotto next Monday for dinner"
    if n > 3 and (first == "what" or first == "how") and w[2].key == "about" then return worded(join(w, 3), opts) end
    -- "Thu 24: Lena dentist 10:15"
    if n > 2 and R.WEEKDAYS[first] and w[2].raw:find("^%d%d?:$") then return worded(w[1].raw .. " " .. w[2].raw:gsub(":$", "th") .. " " .. join(w, 3), opts) end
    -- "Half past 3 Lena pick up"
    if n > 2 and w[n - 1].key == "pick" and w[n].key == "up" then
        for i = 1, n - 2 do
            if C.person_named(opts.people, w[i].key) then return worded("pick up " .. w[i].raw .. " " .. squeeze(join(w, 1, i - 1) .. " " .. join(w, i + 1, n - 2)), opts) end
        end
    end
    -- "Class trip Friday 8:00, back at 15:00" is until then.
    for i = 3, n - 1 do
        local at = w[i].key == "back" and (R.set_of("at by around before for")[w[i + 1].key] and i + 2 or i + 1) or nil
        local to = at and w[at] and w[at].key:find("^%d%d?[:%.]?%d*[ap]?m?$") and time_at(w, at)
        if to and at == n then
            for k = 1, i - 1 do
                local from, used = time_at(w, k)
                if from and used == 1 and from < to and w[k].raw:find("%d[:%.apAP]") and not w[k].raw:find("%-") then
                    return worded(join(w, 1, k - 1) .. " " .. from .. "-" .. to .. " " .. join(w, k + 1, i - 1):gsub(",$", ""), opts)
                end
            end
        end
    end
    -- "Call the school tomorrow morning." was dictated.
    local last = w[n].key:match("^(%a+)%.$")
    if last and (R.WEEKDAYS[last] or DAYTIME[last]) then return worded(join(w, 1, n - 1) .. " " .. w[n].raw:gsub("%.$", ""), opts) end
    -- "Jonas early shift tomorrow and Friday": two days.
    for i = 2, n - 2 do
        if w[i].key == "tomorrow" and (w[i + 1].key == "and" or w[i + 1].key == "&") and R.WEEKDAYS[w[i + 2].key] then
            return worded(join(w, 1, i - 1) .. " " .. D.long(D.add(opts.today, 1)):match("^%a+") .. " " .. join(w, i + 1), opts)
        end
    end
    -- "Emma turns 12 on 14 February"
    if n > 4 and w[2].key == "turns" and w[3].key:find("^%d+$") and w[1].raw:find("^%a") and w[4].key == "on" and date_at(w, 5, opts.today) then return w[1].raw .. " birthday " .. join(w, 5) end
    -- "Swimming every week 10"
    if n > 3 and w[n - 2].key == "every" and (w[n - 1].key == "week" or w[n - 1].key == "day" or w[n - 1].key == "month") and w[n].key:find("^%d%d?$") and tonumber(w[n].key) < 24 then return join(w, 1, n - 1) .. " at " .. w[n].raw end
    -- "Theo's teacher said they need egg cartons by Monday", "Lena says training is at 6 tomorrow": what was
    -- said is still to be done, or to come.
    for i = 2, math.min(n - 3, 4) do
        if w[i].key == "said" or w[i].key == "says" then
            local from = w[i + 1].key == "that" and i + 2 or i + 1
            local who, does = w[from].key, w[from + 1] and w[from + 1].key or ""
            if SPEAKS[who] and (does == "need" or does == "needs" or does == "must" or (does == "has" or does == "have") and w[from + 2] and w[from + 2].key == "to") then return "to-do: " .. text end
            local ahead = false
            -- "Theo says he wants to marry the bus driver tomorrow" is for the album.
            for k = from, (SPEAKS[who] or text:find('["\226]')) and 0 or n do ahead = ahead or w[k].key == "tomorrow" or w[k].key == "by" and w[k + 1] and date_at(w, k + 1, opts.today) ~= nil or w[k].key == "at" and w[k + 1] and w[k + 1].key:find("^%d") ~= nil or false end
            if ahead and w[n].key ~= "yesterday" then return worded(join(w, from), opts) end
            break
        end
    end
    -- "We eat at Helga's on Saturday" is arranged, and "Theo wants pancakes on Thursday" is a wish for that dinner.
    if n > 3 and first == "we" and (w[2].key == "eat" or w[2].key == "dine") and w[3].key == "at" then return "we are eating " .. join(w, 3) end
    if n > 3 and (w[2].key == "wants" or w[2].key == "wishes") and C.person_named(opts.people, first) then
        local at = w[3].key == "for" and 4 or 3
        for i = at + 1, n do
            local _, used = date_at(w, i, opts.today)
            if used and i + used > n and C.is_dish(join(w, at, i - 1):lower()) then return join(w, at) .. " for dinner" end
            if used and i + used > n and w[i - 1].key == "on" and i - 2 >= at and C.is_dish(join(w, at, i - 2):lower()) then return join(w, at) .. " for dinner" end
        end
    end
    -- "The day after tomorrow bring bottles back"
    if n > 4 and first == "the" and w[2].key == "day" and w[3].key == "after" and w[4].key == "tomorrow" then return worded(join(w, 2), opts) end
    -- "A costume for the 15th" is due then.
    if n > 3 and w[n - 2].key == "for" and w[n - 1].key == "the" and w[n].key:find("^%d%d?[snrt][tdh]$") then
        if TO_BOOK[first] then return text, join(w, n - 2) end
        return join(w, 1, n - 3) .. " on the " .. w[n].raw
    end
    -- "Dentist Friday week" is a week after Friday.
    if n > 2 and w[n].key == "week" and R.WEEKDAYS[w[n - 1].key] and w[n - 2].key ~= "every" and w[n - 2].key ~= "next" and w[n - 2].key ~= "each" then
        local iso = date_at(w, n - 1, opts.today)
        local _, month, day = D.parse(iso and D.add(iso, 7) or "")
        if day then return join(w, 1, n - 2) .. " " .. day .. "." .. month .. "." end
    end
    -- "Lena climbing tomorrow is at 6 instead of 5"
    if n > 4 and w[n - 2].key == "instead" and w[n - 1].key == "of" and w[n].key:find("^%d%d?[:%.]?%d*[ap]?m?$") then return worded(join(w, 1, n - 3), opts) end
    -- "Jonas late shift 28.12, 29.12"
    if text:find("%d%.%d%d?,%s*%d%d?%.%d") then
        local dots = text:gsub("(%d%.%d%d?)(,%s*%d%d?%.%d)", "%1.%2"):gsub("(%d%d?%.%d%d?)$", "%1.")
        if dots ~= text then return worded(dots, opts) end
    end
    -- "Until end of June"
    for i = 2, n - 2 do
        local key, month = w[i].key, w[i + 2] and R.MONTHS[w[i + 2].key]
        if key == "end" and w[i + 1].key == "of" and month and (w[i - 1].key == "until" or w[i - 1].key == "till" or w[i - 1].key == "til" or w[i - 1].key == "the") then
            local year = tonumber(opts.today:sub(1, 4)) + (month < tonumber(opts.today:sub(6, 7)) and 1 or 0)
            local final = D.add(string.format("%04d-%02d-01", month == 12 and year + 1 or year, month % 12 + 1), -1)
            return worded(join(w, 1, i - (w[i - 1].key == "the" and 2 or 1)) .. " " .. final .. (w[i + 3] and " " .. join(w, i + 3) or ""), opts)
        end
    end
    -- "Tomorrow pediatrician Theo 8.15": no month has that number.
    local hour, minutes = w[n].key:match("^(%d%d?)%.(%d%d)$")
    if hour and tonumber(hour) < 24 and tonumber(minutes) > 12 and tonumber(minutes) < 60 and (opts.day or has_day(join(w, 1, n - 1), opts.today)) then
        return worded(join(w, 1, n - 1) .. " " .. hour .. ":" .. minutes, opts)
    end
    -- "Sat 11 hairdresser", and under the "Add" of a day "11 hairdresser".
    for i = 1, n - 1 do
        local on, used = nil, 0
        if i > 1 or not opts.day then on, used = date_at(w, i, opts.today) end
        local at = on and i + used or i == 1 and opts.day and 1 or nil
        if at and w[at + 1] and not R.MONTHS[(w[at + 1].key:gsub("%.$", ""))] and w[at].key:find("^%d%d?$") and tonumber(w[at].key) > 0 and tonumber(w[at].key) < 24 and hour_before(w, at + 1, opts) then
            return join(w, 1, at - 1) .. (at > 1 and " " or "") .. "at " .. join(w, at)
        end
        if on then break end
    end
    -- "Party at the Millers Saturday from 7", "get Theo from kindergarten 12 tomorrow"
    for i = 3, n do
        local _, used = nil, 0
        if i < n then _, used = date_at(w, i + 1, opts.today) end
        if w[i].key:find("^%d%d?$") and tonumber(w[i].key) < 24 and i + (used or 0) == n and (used or 0) + (opts.day and 1 or 0) + (has_day(join(w, 1, i - 1), opts.today) and 1 or 0) > 0 then
            if w[i - 1].key == "from" and not FH.capture.starts_job(w) then return join(w, 1, i - 2) .. " at " .. join(w, i) end
            if i < n and FETCH[first] and C.person_named(opts.people, w[2].key) and not BEFORE_HOUR[w[i - 1].key] then return join(w, 1, i - 1) .. " at " .. join(w, i) end
        end
    end
    local child = false
    for i = 2, n do child = child or C.person_named(opts.people, w[i].key) ~= nil end
    -- "Pick up Theo 12", "get Theo from school 12"
    if child and (first == "pick" or FETCH[first]) and w[n].key:find("^%d%d?$") and tonumber(w[n].key) < 24 and not BEFORE_HOUR[w[n - 1].key] then return join(w, 1, n - 1) .. " at " .. w[n].raw end
    -- "Theo picked up by Max's mum Fri" is arranged.
    if n > 5 and w[2].key == "picked" and w[3].key == "up" and w[4].key == "by" and w[n].key ~= "yesterday" and w[n].key ~= "today" and date_at(w, n, opts.today) and C.person_named(opts.people, first) then
        return w[1].raw .. " gets " .. join(w, 2)
    end
    if (n == 3 or n == 4 and w[3].key == "on") and w[2].key == "free" and C.person_named(opts.people, first) and date_at(w, n, opts.today) then return w[1].raw .. " off " .. w[n].raw end
    -- "Jonas free 2 January", "buy tickets for the zoo"
    if (n == 4 or n == 5) and w[2].key == "free" and C.person_named(opts.people, first) then
        local at = w[3].key == "on" and 4 or 3
        local on, used = date_at(w, at, opts.today)
        if on and at + used - 1 == n then return w[1].raw .. " off " .. join(w, at) end
    end
    if (first == "buy" or first == "get") and w[2].key:find("^tickets?$") then return "to-do: " .. text end
    return text
end

-- "Pharmacy: cough syrup, plasters", "dm: shampoo": what is to buy there.
local MARKETS = set_of("dm rossmann lidl aldi rewe edeka penny netto kaufland ikea tesco sainsbury's asda waitrose boots walmart target costco")
local function at_the_shop(text)
    local shop, things = text:match("^%s*([%a']+):%s+(%S.*)$")
    if not shop or not (C.SHOPS[shop:lower()] or MARKETS[shop:lower()]) then return nil end
    local items = C.items(things)
    for _, item in ipairs(items) do if #words_of(item) > 4 then return nil end end
    return #items > 0 and items or nil
end

-- "Pick up cake Friday", "pick up cake Jonas": with a day or a name it is a job, as "get cake
-- Friday" is.
local function errand_on(text, opts)
    local w = words_of(text)
    if #w < 3 or not (w[1].key == "pick" and w[2].key == "up" or w[1].key == "grab" or w[1].key == "fetch") then return false end
    if C.person_named(opts.people, w[#w].key) then return true end
    for i = 3, #w do
        local iso, used = date_at(w, i, opts.today)
        if iso and i + used - 1 == #w then return true end
    end
    return false
end

-- "Ask Jonas if he can take Theo on Friday": the day is what she asks about. "Theo at Emil's until
-- 6": an end that has no beginning. The line without those words, the words, and which of both.
local ASKS = set_of("ask text tell call ring phone email message check see find")
local UNTIL = set_of("until till til")
local function held(text, opts)
    local w = words_of(text)
    if #w < 3 then return nil end
    local about = false
    for i = 2, ASKS[w[1].key] and #w or 0 do
        local iso, used = date_at(w, i, opts.today)
        if about and iso and i + used - 1 == #w then
            local from = w[i - 1].key == "on" and i - 1 or i
            return join(w, 1, from - 1), join(w, from), "day"
        end
        about = about or w[i].key == "if" or w[i].key == "whether"
    end
    -- "School trip Tuesday, back by 3pm" does not begin then.
    for i = 3, #w - 1 do
        local at = w[i].key == "back" and ((w[i + 1].key == "at" or w[i + 1].key == "by" or w[i + 1].key == "around" or w[i + 1].key == "before") and i + 2 or i + 1) or nil
        if at and at == #w and w[at].key:find("^%d%d?[:%.]?%d*[ap]?m?$") and has_day(join(w, 1, i - 1), opts.today) then
            local around = words_of(join(w, 1, i - 1))
            for k = 1, #around do if time_at(around, k) then return nil end end
            return (join(w, 1, i - 1):gsub(",$", "")), join(w, i), "back"
        end
    end
    for i = 2, #w - 1 do
        if UNTIL[w[i].key] and w[i + 1].key:find("^%d%d?[:%.]?%d*[ap]?m?$") and not date_at(w, i + 1, opts.today) and not w[i - 1].key:find("^%d") then
            local rest = join(w, 1, i - 1) .. (w[i + 2] and " " .. join(w, i + 2) or "")
            local around = words_of(rest)
            for k = 1, #around do if time_at(around, k) then return nil end end
            return rest, w[i].raw .. " " .. w[i + 1].raw, "end"
        end
    end
    return nil
end

-- What takes place and has no time in the line: "parents evening 14 Jan", "babysitter Friday",
-- "Helga has Theo Wednesday". Nothing that begins with something to do.
local TAKES_PLACE = set_of("evening conference council assembly babysitter sitter nanny visitors visitor guests lady tuner performance play festival ceremony graduation service audition interview viewing inspection disco panto pantomime prom premiere camp workshop")
local function takes_place(title, opts)
    local w = words_of(title)
    if #w == 2 and (w[1].key == "open" and w[2].key == "day" or w[1].key == "book" and (w[2].key == "club" or w[2].key == "group")) then return true end
    if #w == 0 or C.begins_job(w) then return false end
    if #w == 1 and C.FAMILY[w[1].key] then return true end
    if #w > 2 and w[2].key == "has" and C.person_named(opts.people, w[1].key) then
        for i = 3, #w do if not (C.person_named(opts.people, w[i].key) or w[i].key == "and") then return false end end
        return "as it is"
    end
    while #w > 1 and C.person_named(opts.people, w[#w].key) do table.remove(w) end
    for _, word in ipairs(w) do if word.key == "for" or word.key == "to" or R.WEEKDAYS[word.key] or word.key == "bath" then return false end end
    return #w < 5 and TAKES_PLACE[w[#w].key] == true and (#w > 1 or w[1].key ~= "evening" and w[1].key ~= "play" and w[1].key ~= "lady" and w[1].key ~= "service")
end

-- "Dentist Theo 15:30 Friday, take insurance card": the card is for that day.
local ALONG = set_of("take bring pack wear")
local FOR_THAT = set_of("buy get find wrap make bake order")
local apart = C.apart
function C.apart(text, opts)
    local lines = apart(text, opts)
    local along = lines and type(lines[1]) == "string" and has_day(lines[1], opts.today) or false
    for i = 2, along and #lines or 0 do
        local w = words_of(lines[i])
        along = along and ALONG[w[1].key] and not has_day(lines[i], opts.today) or false
    end
    if along then return nil end
    -- "Emma's birthday party Sunday 3pm, buy a present": a week later nobody knows for whom.
    local first = lines and has_day(lines[1], opts.today) and C.parse(lines[1], { today = opts.today, people = opts.people, me = opts.me, single = true })
    for i = 2, first and first.kind == "event" and first.date and first.date >= opts.today and #lines or 0 do
        local w = words_of(lines[i])
        if FOR_THAT[w[1].key] and #w < 5 and not has_day(lines[i], opts.today) and not lines[i]:find("[%(%):]") then
            local due = D.add(first.date, first.date > opts.today and -1 or 0)
            lines[i] = lines[i]:gsub("[%.!]+$", "") .. " (" .. first.title .. ") by " .. tonumber(due:sub(9)) .. "." .. tonumber(due:sub(6, 7)) .. "."
        end
    end
    return lines
end

-- "Vacuum Lena every Saturday": Lena does it, for nobody vacuums her.
-- Under the "Add" of a day "nights Wed to Fri", "nights 13-15 Jan" and "late shift Mon Tue Wed" are the
-- days they say, in the week of that day, as the box reads them. Without such days nil.
C.BIN_WORDS = set_of("bins bin trash rubbish garbage")
function C.over_days(read, text, opts)
    if not opts.day or opts.photos or read.kind ~= "event" and read.kind ~= "todo" or opts.kind and opts.kind ~= "event" or read.ends_on or read.also or read.repeats or read.more then return nil end
    local said = " " .. text:lower() .. " "
    for _, word in ipairs({ "next", "week", "weekend", "tomorrow", "today", "tonight", "every", "until", "till", "or" }) do if said:find("%W" .. word .. "%W") then return nil end end
    local from = D.add(D.week_start(opts.day), -1)
    if from < opts.today then from = opts.today end
    -- "28 to 30 Dec" is no year away under a day of January.
    local dated = text:find("%d%.%d") ~= nil
    for word in text:lower():gmatch("%a+") do if R.MONTHS[word] and not R.WEEKDAYS[word] then dated = true end end
    if dated then from = opts.today end
    local wide = C.parse(text, { today = from, people = opts.people, me = opts.me, kind = opts.kind, single = true })
    return (wide.kind == "event" or wide.kind == "todo") and (wide.ends_on or wide.also) and not (wide.repeats or wide.more or wide.hint and wide.hint:find("not read as a day", 1, true)) and wide or nil
end

local CHORES = set_of("vacuum hoover mop sweep dust iron laundry dishes dishwasher recycling bathroom")

-- What is said behind the entry, put the way the rest reads it: "Theo football Friday 4pm, Helga
-- drives" is with Helga, "cinema Friday 20:15 Mira Jonas" is both of them.
local DOES_GO = set_of("drives takes brings collects goes comes accompanies picks fetches")
local HIM = set_of("him her them us along too up there home it")
local function behind(text, opts)
    local w = words_of(text)
    local n = #w
    local function who(i) return w[i] and not w[i].raw:find("['\226]") and C.person_named(opts.people, w[i].key) or nil end
    local function timed(to)
        for i = 1, to do if time_at(w, i) or date_at(w, i, opts.today) then return true end end
        return false
    end
    local last = n
    while last > 3 and HIM[w[last].key] do last = last - 1 end
    if last > 3 and DOES_GO[w[last].key] and who(last - 1) and not C.begins_job(w) and timed(last - 2) then
        return join(w, 1, last - 2):gsub("[,;]$", "") .. " with " .. w[last - 1].raw
    end
    -- "Theo football Friday 4pm (Jonas)" is Theo's football.
    local inside = n > 3 and w[n].raw:match("^%((%a+)%)$")
    if inside and not C.begins_job(w) and C.person_named(opts.people, inside:lower()) then
        local other, clock = false, false
        for i = 1, n - 1 do other, clock = other or who(i) ~= nil, clock or time_at(w, i) ~= nil end
        if other and clock then return join(w, 1, n - 1) .. " with " .. inside end
    end
    for i = 2, n - 1 do
        local a, b = who(i), who(i + 1)
        if a and b and a.id ~= b.id and not w[i].raw:find("[,&]$") and not who(i - 1) and w[i - 1].key ~= "and" and not who(i + 2) and timed(n) and not C.begins_job(w)
            and (i + 1 == n or date_at(w, i + 2, opts.today) or time_at(w, i + 2)) then
            return join(w, 1, i) .. " and " .. join(w, i + 1)
        end
    end
    -- "Theo piano 4.30pm tomorrow til 5"
    if n > 3 and UNTIL[w[n - 1].key] and w[n].key:find("^%d%d?[:%.]?%d*[ap]?m?$") then
        for i = 1, n - 3 do
            local from, used = time_at(words_of((w[i].raw:gsub("^(%d%d?)%.(%d%d%a*)$", "%1:%2"))), 1)
            local bare = w[n].key:match("^(%d%d?)$")
            local to = from and used == 1 and w[i].raw:find("%d[:%.apAP]") and not w[i].raw:find("%-") and (bare and string.format("%02d:00", tonumber(bare)) or time_at(w, n))
            if to and to <= from and not w[n].key:find("[apm]") then to = string.format("%02d", tonumber(to:sub(1, 2)) + 12) .. to:sub(3) end
            if to and to > from and to < "24" then return join(w, 1, i - 1) .. " " .. from .. "-" .. to .. " " .. join(w, i + 1, n - 2) end
        end
    end
    -- "Climbing starts at 18:00 on Thursday"
    for i = 2, n - 2 do
        if (w[i].key == "starts" or w[i].key == "begins") and w[i + 1].key == "at" and time_at(w, i + 2) and i < 5 and (date_at(w, n, opts.today) or date_at(w, 1, opts.today)) then return join(w, 1, i - 1) .. " " .. join(w, i + 1) end
    end
    -- "Swim all of us 14:00"
    for i = 2, n - 3 do
        if w[i].key == "all" and w[i - 1].key ~= "for" and w[i + 1].key == "of" and w[i + 2].key == "us" and (time_at(w, i + 3) or date_at(w, i + 3, opts.today)) then return join(w, 1, i - 1) .. " " .. join(w, i + 3) .. " all of us" end
    end
    -- "Coffee's empty"
    local thing = text:match("^([%a ]+)'s%s+empty[%.!]*$") or text:match("^([%a ]+)\226\128\153s%s+empty[%.!]*$") or text:match("^([%a ]+)%s+is%s+empty[%.!]*$")
    if thing and C.staple(thing:lower()) then return thing .. " empty" end
    return text
end

-- "Theo needs a costume Friday, Lena needs cake Saturday": each has a name and a day. The lines, or nil.
local function each_ones(text, opts)
    local out = {}
    for piece in text:gmatch("[^,;]+") do
        local w = words_of(piece)
        if #w < 3 or not C.person_named(opts.people, w[1].key) or not has_day(piece, opts.today) then return nil end
        out[#out + 1] = FH.util.trim(piece)
    end
    return #out > 1 and out or nil
end

local parse = C.parse
function C.parse(text, opts)
    text = tostring(text or "")
    local free = not opts.kind and not opts.photos
    if free and not opts.single then text = C.no_instead(C.simpler(text, opts), opts) end
    if free and opts.people and #text < 300 and not text:find("\n") then
        if text:lower():find("^note:%s*%S") then return parse(text:gsub("^%a+:%s*", ""), { today = opts.today, people = opts.people, me = opts.me, kind = "note" }) end
        local mended = R.mend(text)
        local said = behind(mended, opts)
        if said ~= mended then text = said end
    end
    if free and opts.people and not (opts.single or opts.day) then text = run_on(text, opts) or text end
    local each = free and opts.people and not (opts.single or opts.day) and (shifts(text, opts) or C.fetched(text, opts) or each_ones(text, opts) or C.two_jobs(text, opts)) or nil
    if each then
        local first = parse(each[1], { today = opts.today, people = opts.people, me = opts.me, single = true })
        first.more = each[2] and { unpack(each, 2) } or nil
        return first
    end
    local aim = nil
    if free then text, aim = worded(R.mend(text), opts) end
    local read = nil
    if opts.people and not opts.photos and opts.kind ~= "memory" and opts.kind ~= "note" then
        local line, said, all, kids, names = named_kids(text, opts)
        local seen = line and parse(line, opts)
        if seen and (seen.kind == "event" or seen.kind == "todo") and seen.person_id and seen.date then
            local from, to = seen.title:find(all, 1, true)
            if from then seen.title = seen.title:sub(1, from - 1) .. said .. seen.title:sub(to + 1) end
            -- "Kids with Helga Friday": all of them, and Helga.
            local along = { unpack(names, 2) }
            -- "The kids take turns" is said already, and nobody is there twice.
            local turns = tostring(seen.with):find(FH.rules.TURNS, 1, true) == 1
            for name in ((turns and "" or seen.with or "") .. ","):gmatch("%s*(.-)%s*,") do
                local known = name == ""
                for _, one in ipairs(names) do known = known or one == name end
                if not known then
                    along[#along + 1] = name
                    if seen.title == said then seen.title = said .. " with " .. name end
                end
            end
            if not turns then seen.person_id, seen.person_name, seen.with = kids[1].id, kids[1].name, along[1] and table.concat(along, ", ") or nil end
            read = seen
        end
    end
    local rest, words, which = nil, nil, nil
    if free and not (read or opts.photos) then rest, words, which = held(text, opts) end
    local seen = rest and parse(rest, opts)
    if seen and seen.title ~= "" and not (seen.more or seen.also) and (seen.kind == "todo" and which == "day" or seen.kind == "event" and which == "end" or which == "back" and (seen.kind == "event" or seen.kind == "todo")) then
        if which == "back" and seen.kind == "todo" then
            local again = {}
            for key, value in pairs(opts) do again[key] = value end
            again.kind = "event"
            seen = parse(rest, again)
        end
        read, seen.title = seen, seen.title .. (which == "back" and ", " or " ") .. words
        if which ~= "day" then
            read.hint, read.unread = "When does it begin? “" .. words .. "” stays in the name until then.", "time"
        elseif not (read.date or read.hint) then
            aim = words:sub(1, 1):upper() .. words:sub(2)
        end
    end
    read = read or parse(text, opts)
    if not free then return read end
    local place = read.kind == "todo" and read.date and not (read.repeats or read.more or read.explicit or read.states) and takes_place(read.title:gsub("%s+%(%a+%)$", "") .. "", opts)
    if place then
        local again, was = {}, read
        for key, value in pairs(opts) do again[key] = value end
        again.kind = "event"
        read = parse(text, again)
        -- Whom Helga has is no company of hers.
        if place == "as it is" then read.title, read.person_id, read.person_name, read.with = was.title, was.person_id, was.person_name, was.with end
    end
    -- "Christmas cards Friday" may as well be a day for something.
    read.no_verb = read.kind == "todo" and read.date and not read.repeats and not C.begins_job(words_of(read.title)) or nil
    if aim and read.kind == "todo" and not (read.date or read.hint) then read.hint, read.unread = "“" .. aim .. "” stays in the name. Set a day for doing it, if you like.", "date" end
    local listed = (read.kind == "todo" or read.kind == "event") and at_the_shop(text) or nil
    if listed then return { kind = "shopping", items = listed, title = table.concat(listed, ", ") } end
    -- "Lena practice piano every day" is ticked off.
    local practice = read.kind == "event" and read.repeats == "daily" and not read.time and (" " .. read.title:lower() .. " "):find("%spracti[cs]e%s+%a") ~= nil
    if practice or read.kind == "shopping" and not read.recipe and errand_on(text, opts) then
        local again = {}
        for key, value in pairs(opts) do again[key] = value end
        again.kind = "todo"
        read = parse(text, again)
    end
    -- "Give Theo his medicine at 8" is ticked off, and "plumber came, 180 euros" was paid.
    if read.kind == "event" and text:lower():find("^give%s") and C.gives_medicine(words_of(text)) then
        local again = {}
        for key, value in pairs(opts) do again[key] = value end
        again.kind = "todo"
        read = parse(text, again)
    elseif read.kind == "shopping" and not C.begins_job(words_of(text)) and (text:lower():find(",%s*%d[%d%.,]*%s*euros?%p*$") or text:find(",%s*%d[%d%.,]*%s*\226\130\172%p*$")) then
        return parse(text, { today = opts.today, people = opts.people, me = opts.me, kind = "note" })
    end
    local food = C.food_for(read, opts)
    if food then return { kind = "shopping", items = food, title = table.concat(food, ", "), on_day = read.date } end
    -- "Milk, bread, Theo's yoghurt": with two things of the shop in it, it is the list.
    if read.kind == "todo" and not (opts.day or read.explicit or read.more or read.date or read.time or read.repeats) and text:find(",", 1, true) then
        local all, known, other = C.items(text), 0, false
        for _, item in ipairs(all) do
            local bare = item:lower():gsub("\226\128\153", "'"):gsub("^(%S+)'s%s+", function(who) return C.person_named(opts.people, who) and "" or nil end)
            local one = words_of(bare)
            if C.staple(bare) then known = known + 1 elseif #one > 3 or #one == 0 or C.begins_job(one) or bare:find("[:?]") then other = true end
        end
        if known > 1 and not other then return { kind = "shopping", items = all, title = table.concat(all, ", ") } end
    end
    local items = read.kind == "todo" and not (opts.day or read.explicit or read.more) and bought_for(text, opts) or nil
    if items then return { kind = "shopping", items = items, title = table.concat(items, ", ") } end
    read = begun(read, text, opts) or read
    birthday(read, text, opts)
    -- "Wedding anniversary 12 June" comes back, as a birthday does.
    if read.kind == "event" and read.date and not (read.time or read.repeats or read.ends_on) and read.title:lower():find("anniversary$") then read.repeats = "yearly" end
    -- Under the "Add" of a day "Lena sleepover until Thursday" is from that day on.
    if opts.day and read.kind == "event" and read.date and not (read.repeats or read.ends_on or read.also) then
        local w = words_of(read.title)
        for i = 2, #w - 1 do
            local stop, used = nil, 0
            if w[i].key == "until" or w[i].key == "till" then stop, used = date_at(w, i + 1, read.date) end
            if stop and i + used == #w and D.diff(read.date, stop) > 0 then
                read.title, read.ends_on, read.hint, read.unread = join(w, 1, i - 1), stop, nil, nil
                break
            end
        end
    end
    read = C.over_days(read, text, opts) or read
    -- "New years eve party 31.12.": the feast said the day, and so does the number.
    if read.date and read.title and (read.kind == "event" or read.kind == "todo") then
        local w, _, month, day = words_of(read.title), D.parse(read.date)
        for i = #w, 2, -1 do
            local d, m = w[i].raw:match("^(%d%d?)%.(%d%d?)%.?$")
            if d and tonumber(d) == day and tonumber(m) == month then table.remove(w, i) read.title = join(w) end
        end
        -- "Emil comes over tomorrow"
        if free and read.kind == "todo" and not (read.repeats or read.more or read.explicit) and (read.title:lower():find("%scomes%s+over$") or read.title:lower():find("%scoming%s+over$")) then
            read = parse(text, { today = opts.today, people = opts.people, me = opts.me, kind = "event", day = opts.day, single = opts.single })
        end
    end
    -- Theo called the ambulance the "weewoo taxi".
    if free and not opts.day and read.kind == "todo" and not (read.explicit or read.date) then
        local w = words_of(text)
        local child = w[4] and C.person_named(opts.people, w[1].key)
        if child and child.birthday and (w[2].key == "called" or w[2].key == "calls") and (text:find('"', 1, true) or text:find("\226\128\156", 1, true) or text:find("\226\128\158", 1, true)) and FH.dates.age_on(child.birthday, opts.today, false) < 16 then
            read = parse(text, { today = opts.today, people = opts.people, me = opts.me, kind = "memory", single = opts.single })
            read.guess = true
        end
    end
    -- "Bins out Thursday evening" is a job, as it is on Thursday.
    local part = read.kind == "event" and not (read.time or read.ends_on or read.with) and read.title:match("^(.+)%s+%(%a+%)$")
    local chore = part and words_of(part)[1]
    if chore and (CHORES[chore.key] or C.BIN_WORDS[chore.key]) then
        local again = {}
        for key, value in pairs(opts) do again[key] = value end
        again.kind = "todo"
        read = parse(text, again)
    end
    local two = read.kind == "todo" and not read.person_id and words_of(read.title) or {}
    local does = #two == 2 and CHORES[two[1].key] and C.person_named(opts.people, two[2].key) or nil
    if does then read.title, read.person_id, read.person_name = two[1].raw, does.id, does.name end
    -- "Dentist Lena Friday Dr. Braun": whose it is stands beside the name of the entry.
    local at = read.kind == "event" and read.person_id and not read.with and words_of(read.title) or {}
    local p = #at > 2 and C.OFFICES[at[1].key] and C.person_named(opts.people, at[2].key)
    if p and p.id == read.person_id and not at[2].raw:find("[',\226]") and not SAYS[at[3].key] then read.title = at[1].raw .. " " .. join(at, 3) end
    if read.kind == "event" and not (read.time or read.repeats or read.ends_on or read.more) then
        -- "Vaccination card Theo Friday", "lunch box Theo tomorrow": to bring along.
        local w = words_of(read.title)
        while #w > 2 and C.person_named(opts.people, w[#w].key) do table.remove(w) end
        if #w > 1 and PAPERS[w[#w].key] then
            local again = {}
            for key, value in pairs(opts) do again[key] = value end
            again.kind = "todo"
            read = parse(text, again)
        end
    elseif read.kind == "todo" and not read.explicit and (C.tells(text, opts) or not read.person_id and text:lower():find("^first%s+%a+%s+today%p*$") and FIRSTS[text:lower():match("^first%s+(%a+)")]) then
        read = parse(text, { today = opts.today, people = opts.people, me = opts.me, kind = "memory", single = opts.single })
        read.guess = true
    end
    return read
end

-- ---------------------------------------------------------------------------
-- What the whole line says besides
-- ---------------------------------------------------------------------------

local function as(kind, text, opts)
    local again = {}
    for key, value in pairs(opts) do again[key] = value end
    again.kind = kind
    return C.parse(text, again)
end

-- "Rice, onions, the cheese Lena likes": one thing among the others that only says which one.
local function which_one(item)
    local w = words_of(item)
    if #w == 0 or #w > 6 or C.begins_job(w) or item:find("[:%?%d]") then return false end
    for i = 1, math.min(#w, 3) do if C.staple(w[i].key) and (i == 1 or w[1].key == "the" or w[1].key == "that" or w[1].key == "some") then return true end end
    return false
end

-- Things of the shop, with what they are for or where they are from: "sun cream, plasters and wipes for the
-- trip", "printer paper from Staples". The items, or nil.
local OCCASION = set_of("trip party cake picnic journey holiday car weekend beach bath birthday packed school guests barbecue bbq")
local function to_buy(text, opts)
    local body, tail = text:match("^(.-)(%s+for%s+the%s+.+)$")
    local known = false
    for _, word in ipairs(tail and words_of(tail) or {}) do known = known or OCCASION[word.key] or false end
    if not known or #words_of(tail) > 5 then body, tail = nil, nil end
    if not body then
        local before, from, shop = text:match("^(.-)(%s+from%s+(%u[%w'&]+))%p*$")
        body, tail = before, from
        if shop and C.person_named(opts.people, shop:lower()) then body = nil end
    end
    local items, odd = C.items(body or text), 0
    if not body and #items < 3 or C.begins_job(words_of(text)) then return nil end
    for _, item in ipairs(items) do
        if not C.staple(item:lower()) then
            odd = odd + (which_one(item) and 1 or 99)
        elseif body and item:lower():find("cake") then
            return nil
        end
    end
    if #items == 0 or odd > 1 or odd == 1 and #items < 3 then return nil end
    if tail then items[#items] = items[#items] .. tail:gsub("%p+$", "") end
    return items
end

local KEEPS = set_of("has takes keeps minds watches babysits")
local KIDS = set_of("the kids children girls boys both and &")
-- "Helga has the kids on Wednesday", "Helga can take Theo on Wednesday": where they are that day.
local function has_the_kids(title, opts)
    local w = words_of(title)
    local who = w[1] and C.person_named(opts.people, w[1].key)
    local at = w[2] and (w[2].key == "can" or w[2].key == "will") and 3 or 2
    local looks = w[at] and w[at].key:find("^looks?$") and w[at + 1] and w[at + 1].key == "after"
    if not who or not w[at + 1] or not (looks or at == 3 and (w[3].key == "take" or w[3].key == "have" or w[3].key == "mind" or w[3].key == "watch") or KEEPS[w[at].key]) or who.home and w[at].key:find("^take") then return false end
    for i = looks and at + 2 or at + 1, #w do if not (KIDS[w[i].key] or C.person_named(opts.people, w[i].key)) then return false end end
    return true
end

local STARTS = { " starts again$", " starts$", " begins$", " begins again$", " is back$", " breaks up$", " ends$", " finishes$" }
local TERM = set_of("school kita term nursery kindergarten holidays")
local RANG = set_of("rang called phoned texted wrote emailed")

C.US = set_of("the my our kids children boys girls both and & i we am is are will be all of us")
C.NO_VISIT = set_of("home school work kita nursery door table desk lunch dinner")
-- "Theo is at grandma's until Sunday", "Jonas in Berlin tomorrow", "I am sick today": how it is with somebody,
-- and nothing to tick off.
function C.whereabouts(title, opts)
    local w, i, who = words_of(title), 1, false
    while w[i] and (C.US[w[i].key] or C.person_named(opts.people, w[i].key)) do
        who = who or C.person_named(opts.people, w[i].key) ~= nil or w[i].key == "i" or w[i].key == "we" or w[i].key == "kids" or w[i].key == "children" or false
        i = i + 1
    end
    if not who or not w[i] then return false end
    local rest = join(w, i, #w):lower():gsub("\226\128\153", "'"):gsub("%p+$", "")
    if rest == "sick" or rest == "ill" or rest == "unwell" or rest == "poorly" then return true end
    local has = rest:match("^has%s+(.+)$") or rest:match("^have%s+(.+)$") or rest:match("^got%s+(.+)$")
    if has then
        has = has:gsub("^an?%s+", ""):gsub("^the%s+", "")
        return has == "stomach bug" or has == "fever" or has == "flu" or has == "covid" or has == "chickenpox" or has == "cold" or has == "bug" or has == "high fever" or has == "tonsillitis"
    end
    -- One or two words behind it: "at grandma's", "in Berlin", "with Aunt Helga".
    if #w - i < 1 or #w - i > 2 or C.NO_VISIT[w[i + 1].key] then return false end
    if w[i].key == "in" then return w[i + 1].raw:find("^%u") ~= nil or w[i + 1].key == "hospital" end
    return (w[i].key == "at" or w[i].key == "with") and (C.person_named(opts.people, w[#w].key) ~= nil or w[#w].raw:find("['\128-\255]s%p*$") ~= nil or w[#w].key:find("^gran") ~= nil or w[#w].key:find("^nan") ~= nil) or false
end

-- "Pizza Friday, Theo swimming at 4": the dinner of Friday, and what is on that day.
function C.dish_and(text, opts)
    local first, rest = text:match("^([^,]+),%s*(.+)$")
    if not first or rest:find(",") or not C.names_day(first, opts.today) or C.names_day(rest, opts.today) or not C.says_time(rest) then return nil end
    local dinner = C.parse(first, opts)
    if dinner.kind ~= "dinner" or not dinner.date then return nil end
    dinner.more = { rest .. " " .. (C.day_words(first, opts.today) or D.short(dinner.date)) }
    return dinner
end

local whole = C.parse
function C.parse(text, opts)
    if not opts.kind and not opts.photos and not opts.day and opts.people and not opts.single then
        local two = C.dish_and(tostring(text or ""), opts)
        if two then return two end
    end
    local read = whole(text, opts)
    if opts.kind or opts.photos or not opts.people or not read.title or read.explicit then return read end
    text = tostring(text or "")
    local w = words_of(text)
    -- "Theo judo tomorrow 16:00, Lena choir 17:30": the same day.
    if read.more and read.date then
        for i, line in ipairs(read.more) do
            if type(line) == "string" and C.says_time(line) and not C.names_day(line, opts.today) then read.more[i] = line .. " " .. (C.day_words(text, opts.today) or D.short(read.date)) end
        end
        return read
    end
    -- "Lentil soup Monday and Tuesday" is two dinners.
    if read.also and read.kind == "todo" and not (read.repeats or read.time or read.person_id or read.with or opts.day) and #read.also < 7 and D.parse(read.date) then
        local dinner = whole(read.title .. " " .. D.short(read.date), opts)
        if dinner.kind == "dinner" and dinner.date == read.date then
            dinner.more = {}
            for i, iso in ipairs(read.also) do dinner.more[i] = dinner.title .. " " .. D.short(iso) end
            return dinner
        end
    end
    if read.also or read.more or read.repeats then return read end
    local title = read.title:lower():gsub("%p+$", "")
    -- What is for breakfast is no dinner.
    if read.kind == "dinner" and (title:find("%sfor%s+breakfast$") or title:find("%sfor%s+lunch$") or title:find("%sfor%s+brunch$")) then return as("event", text, opts) end
    if read.kind == "todo" and not opts.day and not (read.date or read.time or read.person_id) then
        local items = to_buy(text, opts)
        if items then return { kind = "shopping", items = items, title = table.concat(items, ", ") } end
    end
    -- "Boiler pressure should be 1.5" is no first of May.
    if read.kind == "todo" and read.date and not read.person_id and w[#w].raw:find("^%d%d?[%.,]%d%d?$") and (w[#w - 1].key == "be" or w[#w - 1].key == "is" or w[#w - 1].key == "to") and title:find("%s%a+$") then return as("note", text, opts) end
    if read.kind == "todo" and read.date and not read.time and C.whereabouts(read.title, opts) then
        local seen = as("event", text, opts)
        -- Until Sunday is from today.
        if not seen.ends_on and seen.date and seen.date > opts.today and (text:lower():find("%suntil%s") or text:lower():find("%still?%s")) then seen.date, seen.ends_on = opts.today, seen.date end
        if not seen.person_id and w[1].key == "i" and opts.me then seen.person_id, seen.person_name = opts.me.id, opts.me.name end
        return seen
    end
    if read.kind == "todo" and read.date then
        local happens = has_the_kids(read.title, opts)
        for _, ending in ipairs(TERM[title:match("^%S+") or ""] and STARTS or {}) do happens = happens or title:find(ending:gsub(" ", "%%s")) ~= nil end
        -- "Helga eye clinic 14.1. 10:30 needs a lift"
        if read.time and title:find("%sneeds%s") and not C.begins_job(w) then for _, word in ipairs(words_of(title:match("^(.-)%sneeds%s"))) do happens = happens or C.OPEN_BY_DAY[word.key] or C.is_event(word.key) or word.key == "trip" or false end end
        if happens then
            local seen = as("event", text, opts)
            -- Whom Helga has is no company of hers.
            seen.title, seen.person_id, seen.person_name, seen.with = read.title, read.person_id, read.person_name, read.with
            local one = C.all_mentioned(read.title, opts.people)
            if not seen.person_id and #one == 1 and not one[2] then seen.person_id, seen.person_name = one[1].id, one[1].name end
            return seen
        end
    end
    -- "Haircut Theo next week" is still to be booked.
    if read.kind == "event" and read.date and not (read.time or read.ends_on or opts.day) and text:lower():find("%snext%s+week%p*$") then
        for _, word in ipairs(w) do
            if C.OPEN_BY_DAY[word.key] and word.key ~= "party" and word.key ~= "choir" and word.key ~= "lesson" then
                local seen = as("todo", (text:gsub("%s+[nN]ext%s+[wW]eek%p*$", "")), opts)
                seen.title, seen.hint, seen.unread = seen.title .. " next week", "“Next week” stays in the name. Set a day for doing it, if you like.", "date"
                return seen
            end
        end
    end
    -- "Helga rang, she can't make Wednesday" is news.
    if (read.kind == "event" or read.kind == "todo") and w[2] and RANG[w[2].key] and w[2].raw:find("[,:]$") and w[3] and (w[3].key == "she" or w[3].key == "he" or w[3].key == "they") then return as("note", text, opts) end
    -- "Anna and Tom coming for dinner Saturday": guests, and no dish.
    if read.kind == "dinner" and title:find("%scom[ie]%a*") and not title:find("^%S+%s+with%s") then
        local seen = as("event", text, opts)
        if not seen.title:lower():find("dinner") then seen.title = seen.title .. " for dinner" end
        return seen
    end
    return read
end
