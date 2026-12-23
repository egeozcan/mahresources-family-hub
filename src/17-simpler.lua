-- FH.capture, a line said the way the rest reads it: "Jonas swapped shifts, now late on Friday" is
-- "Jonas late Friday", and "can't make climbing tomorrow" is "climbing tomorrow cancelled". Only what is
-- clear; any other line stays as it is. Pure, like the rest of FH.capture.

local C, R, D = FH.capture, FH.when, FH.dates
local words_of, date_at, set_of = R.words_of, R.date_at, R.set_of
local trim = FH.util.trim

local SHIFT = set_of("early late night nights lates earlies off free works working")
local ROSTER = set_of("shift shifts roster rota schedule hours")

local function join(w, from)
    local out = {}
    for i = from, #w do out[#out + 1] = w[i].raw end
    return table.concat(out, " ")
end

local function days_in(text, today)
    local w, n, i = words_of(text), 0, 1
    while w[i] do
        local on, used = date_at(w, i, today)
        if on then n = n + 1 end
        i = i + (on and used or 1)
    end
    return n
end

-- "Jonas's shifts next week: Mon early, Tue late": the roster of Jonas, without the word for it.
local function roster(w, opts)
    if #w < 5 or not ROSTER[w[2].key] then return nil end
    local at = 3
    local next_week = w[3].key == "next" and w[4].key == "week"
    if next_week then at = 5 end
    local rest = join(w, at)
    -- "Jonas shift Mon 6-14" is one shift, and called so.
    if days_in(rest, opts.today) < 2 or not (SHIFT[w[at] and w[at].key or ""] or w[at] and date_at(w, at, opts.today)) or not rest:find(",", 1, true) then return nil end
    return w[1].raw:gsub("'s$", ""):gsub("\226\128\153s$", ""):gsub(":$", "") .. (next_week and " next week: " or " ") .. rest
end

-- "Swapped with Ali, works Saturday", "swapped his shift, off on Friday": what holds from now on.
local function swapped(w, text, opts)
    if #w < 4 or w[2].key ~= "swapped" and not (w[2].key == "has" and w[3].key == "swapped") then return nil end
    local before, rest = text:match("^(.-)%s*[,;:]%s*(.+)$")
    if not rest then return nil end
    before = " " .. before:lower() .. " "
    rest = rest:gsub("^[nN]ow%s+", ""):gsub("^[iI]s%s+", ""):gsub("^[hs]h?e%s+", ""):gsub("^now%s+", "")
    local first = words_of(rest)[1]
    if not (before:find("%sshifts?%s") or before:find("%sswapped%s+with%s") or before:find("%sswapped%s$")) or not first or not SHIFT[first.key] or days_in(rest, opts.today) == 0 then return nil end
    return w[1].raw .. " " .. rest
end

-- "Jonas doesn't work tomorrow" is off, and "has to work on Sunday" works.
local NOT_WORKING = { "is not working", "isn't working", "isnt working", "not working", "doesn't work", "doesnt work", "does not work", "doesn't have to work", "does not have to work" }
local WORKING = { "has to work", "must work", "needs to work", "is working", "will work" }
local function works(w, text, opts)
    local rest = text:sub(#w[1].raw + 1):gsub("^%s+", "")
    local lower = rest:lower():gsub("\226\128\153", "'")
    rest = rest:gsub("\226\128\153", "'")
    for i, all in ipairs({ NOT_WORKING, WORKING }) do
        for _, words in ipairs(all) do
            if lower:sub(1, #words + 1) == words .. " " then
                local behind = trim(rest:sub(#words + 1)):gsub("^[oO]n%s+", ""):gsub("%s+after%s+all%p*$", "")
                local b = words_of(behind)
                local on, used = date_at(b, 1, opts.today)
                -- "Has to work on the shelf Sunday" is a job, and so is all else that is said behind it.
                if on and (used == #b or i == 2) then return w[1].raw .. (i == 1 and " off " or " works ") .. behind end
            end
        end
    end
    return nil
end

-- "Can't make climbing tomorrow", "we can't make it to the dentist today".
local function cannot(text)
    local plain = text:gsub("\226\128\153", "'")
    local lower = plain:lower()
    for _, words in ipairs({ "can't make", "cant make", "cannot make", "can not make" }) do
        local from, to = lower:find(words .. " ", 1, true)
        if from then
            local who = trim(plain:sub(1, from - 1))
            local rest = plain:sub(to + 1):gsub("^it%s+to%s+", ""):gsub("^[tT]he%s+", ""):gsub("^to%s+", ""):gsub("[%.!]+$", "")
            local low, known = who:lower(), false
            for _, word in ipairs(words_of(rest)) do known = known or C.is_event(word.key) or C.OFFICES[word.key] or word.key ~= "dinner" and C.ONE_THING[word.key] or false end
            if low == "i" or low == "we" or low == "sorry" then who = "" end
            if known and not who:find("%s") and #words_of(rest) < 6 then return trim(who .. " " .. rest .. " cancelled") end
        end
    end
    return nil
end

local OCCASION = set_of("wonderful lovely great amazing beautiful brilliant fantastic magical perfect hilarious adorable")
local MOMENT = set_of("day evening afternoon morning weekend time walk trip dinner lunch holiday")
local MOMENT_AT = set_of("at in with on by today")
-- What tells of a moment: "Lena's play was wonderful", "Theo can ride his bike without training wheels!"
function C.tells(text, opts)
    local w = words_of((text:gsub("[%.!]+$", "")))
    local n = #w
    if n < 3 or n > 16 or text:find("?", 1, true) then return false end
    if n > 3 and OCCASION[w[n].key] and (w[n - 1].key == "was" or w[n - 1].key == "were" or w[n - 1].key == "so" and w[n - 2].key == "was") then return true end
    -- "Lovely day at the zoo with the kids", with no day that is still ahead.
    local at = w[1].key == "what" and w[2].key == "a" and 3 or 1
    if OCCASION[w[at].key] and w[at + 1] and MOMENT[w[at + 1].key] and w[at + 2] and MOMENT_AT[w[at + 2].key] then
        local ahead = false
        for i = at + 2, n do
            local on = date_at(w, i, opts.today)
            if on and on > opts.today then ahead = true end
        end
        if not ahead then return true end
    end
    local child = C.person_named(opts.people, w[1].key)
    if n > 3 and child and child.birthday and D.age_on(child.birthday, opts.today, false) < 16 and w[2].key == "can" and text:find("!%s*$") and w[3].key ~= "have" and w[3].key ~= "go" and w[3].key ~= "come" then return true end
    return text:lower():find("^first%s+snow%s+today%W") ~= nil
end

-- "Jonas early instead of late today", "late shift changed to early", "Jonas swaps late today for early": the
-- shift that is worked, and in opts.in_place which one it takes the place of.
local KINDS = { early = "early", earlies = "early", late = "late", lates = "late", night = "night", nights = "night" }
local TURNS_INTO = { " instead of ", " changed to ", " is now ", " becomes ", " moved to " }
-- "late shift today" as "late", "today". nil for all that is no shift.
local function a_shift(text, today)
    local w = words_of((trim(text):gsub("^an?%s+", ""):gsub("^h[ie][sr]%s+", ""):gsub("^the%s+", ""):gsub("%s+one$", ""):gsub("%s+on%s+(%S+)$", " %1"):gsub("(%s)one%s+", "%1")))
    local kind = w[1] and KINDS[w[1].key]
    if not kind then return nil end
    local at = w[2] and (w[2].key == "shift" or w[2].key == "shifts") and 3 or 2
    local on, used = nil, nil
    if w[at] then on, used = date_at(w, at, today) end
    if w[at] and not (on and at + used - 1 == #w) then return nil end
    return kind, join(w, at)
end
local function other_shift(who, rest, opts)
    local lower, new, old = " " .. rest:lower() .. " ", nil, nil
    for i, words in ipairs(TURNS_INTO) do
        local from, to = lower:find(words, 1, true)
        if from and not new then
            local before, behind = rest:sub(1, from - 1), rest:sub(to)
            new = i == 1 and before or behind
            old = i == 1 and behind or before
        end
    end
    if not new then
        for _, words in ipairs({ "^swaps%s+", "^swapped%s+", "^swap%s+", "^trades%s+", "^changes%s+", "^changed%s+" }) do
            local behind = new == nil and rest:match(words .. "(.+)$")
            local a, b = (behind or ""):gsub("^[hm][ieyr][srt]?%s+", ""):match("^(.-)%s+for%s+(.+)$")
            if a then old, new = a, b end
        end
    end
    if not new then return nil end
    local is, on = a_shift(new, opts.today)
    local was, was_on = a_shift(old, opts.today)
    if not is or not was or is == was then return nil end
    local line = trim(who .. " " .. is .. " shift")
    on = on ~= "" and on or was_on
    opts.in_place = { kind = was, line = line, dated = on ~= "", named = who ~= "" }
    return trim(line .. " " .. on)
end

-- "early", "late Fri and Sat" in the row of somebody is a shift, as it is behind a name.
local IN_ROW = { early = "early shift", late = "late shift", night = "night shift", free = "off", work = "work shift", working = "work shift" }
local BEHIND_SHIFT = set_of("until till til from every and to")
function C.in_row(text, today)
    local w = words_of(text)
    local says = w[1] and IN_ROW[w[1].key]
    if not says or w[2] and w[2].key == "from" and w[3] and w[3].key == "home" or w[2] and not (BEHIND_SHIFT[w[2].key] or w[2].key:find("^%d") or date_at(w, w[2].key == "on" and w[3] and 3 or 2, today)) then return text end
    return trim((w[1].raw:find("^%u") and says:gsub("^%l", string.upper) or says) .. " " .. join(w, 2))
end

-- "Away until Sunday", "holiday until 3 January" under a day of the week: from that day to the other. "Finish the
-- report until Sunday" is a job with its last day, and "until 17:00" is no day.
-- What it is, and that day; nil otherwise.
function C.from_the_day(text, day)
    local w = words_of(text)
    if not day or not w[1] or C.begins_job(w) then return nil end
    for i = 2, #w - 1 do
        if w[i].key == "every" or w[i].key == "daily" or w[i].key == "weekly" then return nil end
        if w[i].key == "until" or w[i].key == "till" or w[i].key == "til" then
            local iso, n = date_at(w, w[i + 1].key == "the" and w[i + 2] and i + 2 or i + 1, day)
            if not iso or iso <= day or i + (w[i + 1].key == "the" and 1 or 0) + (n or 1) < #w then return nil end
            for k = 1, i - 1 do if date_at(w, k, day) then return nil end end
            local what = w[1].raw
            for k = 2, i - 1 do what = what .. " " .. w[k].raw end
            return what, iso
        end
    end
    return nil
end

function C.gives_medicine(w)
    for _, word in ipairs(w) do if C.MEDICINE[word.key] or C.DOSES[word.key] then return true end end
    return false
end

-- "Buy bread and cheese on Saturday" as { "bread for Saturday", "cheese for Saturday" }: food belongs on the
-- list, where the shop is, with its day. nil for "buy tickets on Saturday".
function C.food_for(read, opts)
    if read.kind ~= "todo" or not read.date or read.date < opts.today or opts.day or read.time or read.person_id or read.with or read.repeats or read.also or read.more or read.explicit or read.hint then return nil end
    local things = read.title:match("^[bB]uy%s+(%S.*)$") or read.title:match("^[gG]et%s+(%S.*)$")
    local items = things and C.items(things) or {}
    if #items == 0 then return nil end
    local on = D.diff(opts.today, read.date)
    local day = on == 0 and " for today" or " for " .. (on < 7 and D.weekday_name(read.date):gsub("^%l", string.upper) or D.short(read.date, opts.today))
    for i, item in ipairs(items) do
        if not C.staple(item:lower()) or item:find("%s%d+$") then return nil end
        items[i] = item .. day
    end
    return items
end

-- "Lena skips climbing tomorrow" is "Lena climbing tomorrow cancelled".
local SKIPS, EATEN = set_of("skips misses skipping missing"), set_of("breakfast lunch dinner tea supper")
local function left_out(w)
    local at = w[2].key == "is" and 3 or 2
    if not SKIPS[w[at].key] or not w[at + 1] or #w > at + 5 then return nil end
    local known = false
    for i = at + 1, #w do known = known or C.is_event(w[i].key) and not EATEN[w[i].key] or C.OFFICES[w[i].key] or false end
    return known and w[1].raw .. " " .. join(w, at + 1) .. " cancelled" or nil
end

-- "Jonas picks up Theo, I take Lena to climbing tomorrow" is a job for each of them, on the same day.
local DOES = set_of("pick picks take takes bring brings drive drives fetch fetches collect collects get gets")
function C.two_jobs(text, opts)
    local one, two = text:match("^([^,]+),%s*([^,]+)$")
    if not one then return nil end
    two = two:gsub("^and%s+", "")
    local function who(words)
        local p = words[1] and (words[1].key == "i" and "me" or C.person_named(opts.people, words[1].key))
        return p and #words > 2 and DOES[words[2].key] and p or nil
    end
    local a, b = words_of(one), words_of(two)
    local first, second = who(a), who(b)
    if not first or not second or first == second then return nil end
    local function day_of(w)
        for i = 3, #w do
            local on, used = date_at(w, i, opts.today)
            if on then
                local out = {}
                for n = i, i + used - 1 do out[#out + 1] = w[n].raw end
                return table.concat(out, " ")
            end
        end
        return nil
    end
    local on_a, on_b = day_of(a), day_of(b)
    if not on_a and on_b then one = one .. " " .. on_b elseif on_a and not on_b then two = two .. " " .. on_a end
    return { trim(one), trim(two) }
end

-- The words of the first day in a line: "tomorrow", "Friday", "14 Jan". nil without one.
local function day_words(text, today)
    local w = words_of(text)
    for i = 1, #w do
        local on, used = date_at(w, i, today)
        if on then return (join({ unpack(w, i, i + used - 1) }, 1):gsub("[,;]$", "")), on end
    end
    return nil
end
C.day_words = day_words

-- "Lena climbing tomorrow, Mira picks her up 18:30", "Theo has judo Friday 16:00, pick him up 17:30": the
-- way home is on the day of the climbing, and of that child. "Jonas early tomorrow, I pick up Theo" is a
-- shift of his and a job of mine. The two lines, or nil.
local GETS = { pick = "pick up", picks = "picks up", collect = "collect", collects = "collects", fetch = "fetch", fetches = "fetches" }
local WHOM = set_of("him her them")
local AFTER_WHOM = set_of("up at from after around by today tomorrow")
local OFF_WORK = set_of("off free sick ill")
C.AT_HOME_DOES = set_of("do does cook cooks make makes put puts stay stays read reads")
function C.fetched(text, opts)
    local one, two = text:match("^([^,;]+)[,;]%s*([^,;]+)$")
    if not one then one, two = text:match("^(.-%S)%s+[sS]o%s+(.+)$") end
    if not one then return nil end
    two = trim(two:gsub("^and%s+", ""):gsub("^so%s+", ""):gsub("^then%s+", ""):gsub("^I'll%s+", "I "):gsub("^I\226\128\153ll%s+", "I "))
    local a, b = words_of(one), words_of(two)
    local first = a[1] and C.person_named(opts.people, (a[1].key:gsub("'s$", "")))
    local on = day_words(one, opts.today)
    if not first or not on or #b < 2 then return nil end
    local doer = b[1].key == "i" or C.person_named(opts.people, b[1].key) ~= nil
    local at = doer and 2 or 1
    if not b[at] then return nil end
    local whom, fetch = b[at + 1], GETS[b[at].key]
    if fetch and whom and WHOM[whom.key] and (not b[at + 2] or AFTER_WHOM[b[at + 2].key] or b[at + 2].key:find("^%d")) then
        local from = b[at + 2] and b[at + 2].key == "up" and at + 3 or at + 2
        two = (doer and b[1].raw .. " " or "") .. fetch .. " " .. (first.short or first.name:match("^%S+")) .. (b[from] and " " .. join(b, from) or "")
    else
        local rest = trim(one:sub(#a[1].raw + 1))
        local shift = a_shift(rest, opts.today) or a[2] and OFF_WORK[a[2].key]
        if not shift or not DOES[b[at].key] and not C.AT_HOME_DOES[b[at].key] and not fetch or not b[at + 1] then return nil end
        -- Nobody knows who "I" is on a device without a name.
        if b[1].key == "i" and not opts.me then two = join(b, 2) end
    end
    if not day_words(two, opts.today) then two = two .. " " .. on end
    return { trim(one), trim(two) }
end

-- "A week on Friday", "Friday week": the Friday after the next one, by its date.
local function week_on(w, today)
    for i = 1, #w do
        local lead = w[i].key == "a" and w[i + 1] and w[i + 1].key == "week" and w[i + 2] and (w[i + 2].key == "on" or w[i + 2].key == "from") and w[i + 3]
        local at = lead and i + 3 or w[i + 1] and w[i + 1].key == "week" and not (w[i + 2] and (w[i + 2].key:find("^%d%d?$") or w[i + 2].key == "after" or w[i + 2].key == "before")) and i
        if at and R.WEEKDAYS[w[at].key] then
            local on = date_at(w, at, today)
            if on then return trim(join({ unpack(w, 1, i - 1) }, 1) .. " " .. D.short(D.add(on, 7)) .. " " .. join(w, at + (lead and 1 or 2))) end
        end
    end
    return nil
end

-- "Pick up Theo 15.30", "soccer 5.30": a time with a dot, where something takes place then.
local function dotted(text, w, opts)
    local plain = (text .. " "):gsub("(%s[012]?%d)%.([0-5]%d)h(%s)", "%1:%2%3")
    if #plain ~= #text + 1 then return trim(plain) end
    local hour, minutes = w[#w].key:match("^([012]?%d)%.([0-5][05])$")
    if not hour or tonumber(hour) > 23 or w[1].key == "pay" or w[1].key == "buy" or days_in(text, opts.today) > 0 then return text end
    local happens = false
    for i = 1, #w - 1 do happens = happens or C.is_event(w[i].key) or C.FETCHES[w[i].key] or C.OPEN_BY_DAY[w[i].key] or false end
    return happens and (text:gsub("%d+%.%d+%p*%s*$", hour .. ":" .. minutes)) or text
end

function C.simpler(text, opts)
    if not opts.people or #text > 200 or text:find("\n") then return text end
    local w = words_of(text)
    if #w > 1 then
        text = week_on(w, opts.today) or text
        -- "Monday til Thursday"
        text = text:gsub("(%s)[tT]il(%s+)(%a+)", function(front, gap, word) return R.WEEKDAYS[word:lower()] and front .. "till" .. gap .. word or nil end)
        text = dotted(text, words_of(text), opts)
        -- "Judo is at 6"
        text = text:gsub("^(%S+)%s+is%s+(at%s+%d%S*)$", "%1 %2")
        w = words_of(text)
    end
    if #w < 3 then return text end
    local who = C.person_named(opts.people, w[1].key) and w[1].raw
    local other = other_shift(who and who:gsub("'s$", ""):gsub("\226\128\153s$", "") or "", who and trim(text:sub(#who + 1)) or text, opts)
    if other then return other end
    -- "Late shift until 22:00" is today's, and no shift that begins at 22:00.
    local kind = a_shift((text:gsub("%s+[ut][ni][tl]i?l?%s+%d%d?[:%.]?%d*$", "")), opts.today)
    if kind and days_in(text, opts.today) == 0 and not opts.day then
        local untold = text:gsub("(%s+[ut][ni][tl]i?l?%s+%d%d?[:%.]?%d*)$", " today%1")
        return untold
    end
    -- "Jonas nights cancelled", and they are his "Night shifts".
    local last = w[#w].key
    if who and #w < 7 and KINDS[w[2].key] and w[2].key:find("s$") and (last == "cancelled" or last == "canceled" or last == "off" and #w == 3) then
        text = who .. " " .. KINDS[w[2].key] .. " " .. join(w, 3)
        w = words_of(text)
    end
    local without = who and left_out(w)
    if without then return without end
    if who then
        local said = roster(w, opts) or swapped(w, text, opts) or works(w, text, opts)
        if said then return said end
    end
    local off = cannot(text)
    if off then return off end
    -- "School starts later tomorrow, 9:30": the hour is no entry of its own.
    local before, hour = text:match("^(.-),%s+(%d%d?[:%.]%d%d)$")
    if before and not before:find("%d") and days_in(before, opts.today) == 1 then return before .. " " .. hour end
    return text
end

-- "Works Saturday instead of Sunday", and nothing is there on Sunday: it is on Saturday.
function C.no_instead(text, opts)
    local before, behind = text:match("^(.-%S)%s+[iI]nstead%s+of%s+(%S+)$")
    if not before or not R.WEEKDAYS[behind:lower()] or days_in(before, opts.today) == 0 and not opts.day then return text end
    return before
end
