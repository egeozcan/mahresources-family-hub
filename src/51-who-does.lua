-- FH.capture and FH.asks: "Lena cleans the litter box every day" while that is a chore already, "vacuum on Saturdays instead
-- of Mondays", "pause climbing for 4 weeks", "climbing starts at 17:30 from February".
local C, K, A, D, R, U, Y = FH.capture, FH.asks, FH.actions, FH.dates, FH.when, FH.util, FH.away
local WEEKS = { weekly = true, biweekly = true }

-- ---------------------------------------------------------------------------
-- Whose it is, said with how often it comes
-- ---------------------------------------------------------------------------

-- The chore that this new one would be once more, as K.gives has it: "Lena cleans the litter box every day". Nil when there is
-- none, or it comes at other times.
local function given_to(read, args, env, but)
    if read.kind ~= "todo" or not read.repeats or not read.person_id or read.also or read.more or read.explicit or read.until_day or read.ends_on or read.time then return nil end
    if (read.with or "") ~= "" or tostring(args.touched or "") ~= "" then return nil end
    local name = R.first_word(read.person_name or "")
    -- (As it was typed: src/51-your-weekdays.lua takes the name off "Lena empties the litter box".)
    local title = read.called or read.title or ""
    local first = title:match("^%S+") or ""
    local named = first:lower() == name:lower()
    local tries = {}
    if named then
        tries[1] = title
        -- "Empties the litter box" is what "Clean the litter box" says. "Brushes the cat" is not "Feed the cat".
        local rest = title:match("^%S+%s+%S+%s+(.+)$")
        local _, n = K.telling(rest or "", env.people)
        -- "Lena vacuums".
        local verb = title:match("^%S+%s+(%a+)$")
        if verb then tries[2] = name .. " does " .. (K.plain_verb(verb:lower()) or verb)
        elseif n > 1 then tries[2] = name .. " does " .. rest end
    else tries[1] = name .. " does " .. title end
    for _, line in ipairs(tries) do
        local given = K.gives(line, env)
        local row = given and given.row or nil
        if row and row.id ~= but and row.meta.repeats == read.repeats and not (WEEKS[read.repeats] and read.date and R.says_weekday(args.text) and D.weekday(read.date) ~= D.weekday(row.meta.due)) then return given end
    end
    return nil
end

-- Whether a weekday stands in the line.
function R.says_weekday(text)
    for word in tostring(text or ""):lower():gmatch("%a+") do
        local bare = word:gsub("s$", "")
        if #bare > 2 and R.WEEKDAYS[bare] then return true end
    end
    return false
end

local preview, saved = K.preview, K.saved
function K.preview(read, args, env)
    local given = given_to(read, args, env)
    if not given then return preview(read, args, env) end
    local keep = { label = "Don't add it again", op = { op = "keep_old", name = given.row.name }, clears = true }
    if given.there then return { text = given.there, choices = { keep } } end
    return { text = "“" .. A.brief(given.row.name) .. "” is there already, " .. given.often .. ".", choices = { { label = given.label .. ", from now on", op = given.op, clears = true }, keep } }
end
function K.saved(read, args, env, id)
    local given = given_to(read, args, env, id)
    if not given then return saved(read, args, env, id) end
    if given.there then return { text = " " .. given.there, double = true, offer = { label = "Remove the new one", op = { op = "delete", carrier = read.kind, id = id } } } end
    return { text = " “" .. A.brief(given.row.name) .. "” was there already, " .. given.often .. ".", double = true, offer = { label = given.label .. ", from now on", op = K.instead(read.kind, id, given.op) } }
end

-- ---------------------------------------------------------------------------
-- Said in another way
-- ---------------------------------------------------------------------------

local NUMBER = { a = 1, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8 }
local DAYS = { day = 1, days = 1, week = 7, weeks = 7 }

-- "Pause climbing for 4 weeks", "climbing paused for two weeks": until when.
local function paused_for(line, env)
    local what, n, unit = line:match("^[pP]ause%s+(.+)%s+for%s+(%w+)%s+(%a+)$")
    if not what then what, n, unit = line:match("^(.+)%s+i?s?%s*paused%s+for%s+(%w+)%s+(%a+)$") end
    local many = n and (tonumber(n) or NUMBER[n:lower()]) or nil
    local days = many and many > 0 and many < 60 and DAYS[unit:lower()] or nil
    if not days then return nil end
    what = what:gsub("%s+is$", "")
    return what .. " paused until " .. D.long(D.add(env.today, many * days)):gsub("^%a+,?%s+", "")
end

-- "Climbing is over": it stops.
local function is_over(line)
    for _, words in ipairs({ "is%s+over", "is%s+finished", "has%s+ended", "is%s+over%s+now", "is%s+no%s+more", "stops", "has%s+stopped", "ends" }) do
        local what = line:lower():match("^(.+)%s+" .. words .. "$")
        if what then return "stop " .. what end
    end
    return nil
end

-- "Skip the bins this week", "no bins on Thursday", "pause the bins until March": bin day is a chore of somebody, or stands
-- with the home (K.bin_home). Nil when no bins are out then.
local function bin_days(env)
    local home, out = K.bin_home(env), {}
    if not home then return nil end
    local chores = mah.db.mrql_query(FH.rules.entity_clause("todo", env.tax) .. " AND meta.bins_of = " .. FH.ui.int(home.id) .. " AND " .. FH.rules.TODO_OPEN, { limit = 100, scope = "global" }).items or {}
    function out.on(iso)
        for _, row in ipairs(chores) do
            local rounds = Y.rounds("note", row.meta, iso, iso, env.today)
            if #rounds > 0 then return "todo_due", row.id end
        end
        if #chores == 0 and U.contains(home.meta.trash_days, D.weekday_name(iso)) and not tostring(home.meta.skips):find(iso, 1, true) then return "bin_day " .. iso, home.id end
        return nil
    end
    function out.next(from, stop)
        while from < stop do
            local rule, id = out.on(from)
            if rule then return from, rule, id end
            from = D.add(from, 1)
        end
        return nil
    end
    return out
end
local function bins_named(words) return words and K.BINS[U.trim((words:lower():gsub("^the%s+", ""):gsub("%s+out$", "")))] or false end
local function month_first(when)
    for _, name in ipairs(D.MONTH_NAMES) do if #when > 2 and name:lower():sub(1, #when) == when:lower() then return "1 " .. name end end
    return when
end
local function no_bins(line, env)
    local low = line:lower()
    if not (low:find("bin", 1, true) or low:find("rubbish", 1, true) or low:find("trash", 1, true) or low:find("garbage", 1, true)) then return nil end
    local what, till = low:match("^pause%s+(.-)%s+until%s+(.+)$")
    if not what then what, till = low:match("^no%s+(.-)%s+until%s+(.+)$") end
    if not what then what, till = low:match("^(.-)%s+paused%s+until%s+(.+)$") end
    local function day_of(words) return C.parse("bins " .. words, { today = env.today, people = env.people, me = env.me }).date end
    if what then
        what = what:gsub("%s+is$", ""):gsub("%s+are$", "")
        local stop = bins_named(what) and day_of("on " .. month_first(till)) or nil
        local days = stop and stop > env.today and bin_days(env) or nil
        local from, rule, id = nil, nil, nil
        if days then from, rule, id = days.next(env.today, stop) end
        if not from then return nil end
        return { kind = "move", title = "bins", says = "Pause Bins out until " .. D.short(stop, env.today), op = { op = "skip_until", rule = rule, id = id, date = stop } }
    end
    local when
    for _, words in ipairs({ "^skip%s+(.+)$", "^no%s+(.+)$", "^cancel%s+(.+)$" }) do what = what or low:match(words) end
    if not what then return nil end
    for _, one in ipairs({ "this week", "next week", "today", "tomorrow" }) do
        if not when and what:sub(-#one - 1) == " " .. one then what, when = what:sub(1, -#one - 2), one end
    end
    if not when then
        local head, rest = what:match("^(.-)%s+(on%s.+)$")
        if not head then head, rest = what:match("^(.-)%s+(this%s.+)$") end
        if head then what, when = head, rest end
    end
    local days = when and bins_named(what) and bin_days(env) or nil
    if not days then return nil end
    local from, stop = env.today, D.add(D.week_start(env.today), 7)
    if when == "next week" then from, stop = stop, D.add(stop, 7)
    elseif when ~= "this week" then
        from = day_of(when)
        if not from or from < env.today then return nil end
        stop = D.add(from, 1)
    end
    local on, rule, id = days.next(from, stop)
    if not on then return nil end
    return { kind = "move", title = "bins", says = "Skip Bins out on " .. D.short(on, env.today) .. ", only this time", op = { op = "skip", rule = rule, id = id, date = on } }
end

local cancelled = K.cancelled
function K.cancelled(read, env, text)
    local plain = U.trim(tostring(text or "")):gsub("[%.!]+$", "")
    local off = no_bins(plain, env)
    if off then return off end
    local line = paused_for(plain, env) or is_over(plain)
    local there = line and cancelled(C.parse(line, { today = env.today, people = env.people, me = env.me }), env, line) or nil
    if there then return there end
    return cancelled(read, env, text)
end

-- The line as one of those that are read already, or nil.
local function other_words(line)
    -- "Vacuum on Saturdays instead of Mondays": for good. "On Saturday instead of Monday" is once.
    local what, to, from = line:match("^(.-)%s+on%s+(%a+)s%s+instead%s+of%s+o?n?%s*(%a+)s$")
    if what and R.WEEKDAYS[to:lower()] and R.WEEKDAYS[from:lower()] then return what .. " on " .. to .. "s from now on" end
    -- "Bins every Friday instead of Thursday"
    local job, day, was = line:match("^(.-)%s+[eE]very%s+(%a+)%s+instead%s+of%s+e?v?e?r?y?%s*(%a+)$")
    if job and R.WEEKDAYS[day:lower()] and R.WEEKDAYS[was:lower()] then return job .. " on " .. day:gsub("s$", "") .. "s from now on" end
    -- "Piano moves to Wednesday 18:00 from February".
    local lesson, weekday, hour, start = line:match("^(.-)%s+moves?%s+to%s+(%a+)%s+([%d:%.apm]+)%s+(from%s+.+)$")
    if not lesson then lesson, weekday, hour, start = line:match("^(.-)%s+moves?%s+to%s+(%a+)%s+at%s+([%d:%.apm]+)%s+(from%s+.+)$") end
    if lesson and hour:find("^%d") and R.WEEKDAYS[weekday:lower():gsub("s$", "")] and not start:lower():find("^from%s+now%s+on") then return lesson .. " on " .. weekday:gsub("s$", "") .. "s at " .. hour .. " " .. start end
    -- "Gym moves to Tuesday from January".
    local course, on, since = line:match("^(.-)%s+moves?%s+to%s+(%a+)%s+(from%s+.+)$")
    if course and R.WEEKDAYS[on:lower():gsub("s$", "")] and not since:lower():find("^from%s+now%s+on") then return course .. " on " .. on:gsub("s$", "") .. "s " .. since end
    -- "Climbing starts at 17:30 from February".
    local name, clock, when = line:match("^(.-)%s+starts%s+at%s+([%d:%.apm]+)%s+(from%s+.+)$")
    if name then return name .. " at " .. clock .. " " .. when end
    return nil
end

-- What is said of bin day, which is no chore of its own until somebody has it.
local BINS = { bins = true, bin = true, ["the bins"] = true, ["bins out"] = true, ["bin day"] = true, rubbish = true, ["the rubbish"] = true, trash = true, ["the trash"] = true }
local function of_bins(line)
    -- "Bin day moves to Wednesday from January".
    local which, then_on, start = line:match("^(.-)%s+moves?%s+to%s+(%a+)%s+(from%s+.+)$")
    if which and BINS[which:lower()] and R.WEEKDAYS[then_on:lower():gsub("s$", "")] then return nil, "bins every " .. then_on:gsub("s$", "") .. " " .. start end
    local what, to, from, rest = line:match("^(.-)%s+o?n?%s*(%a+)%s+instead%s+of%s+o?n?%s*(%a+)(.*)$")
    local day = what and R.WEEKDAYS[to:lower()]
    if day and BINS[what:lower()] and R.WEEKDAYS[from:lower()] and (rest == "" or rest:lower():find("^%s+this%s+week$")) then return "bins moved to " .. to, false end
    local usual, n = line:gsub(",?%s+from%s+now%s+on", "", 1)
    if n == 0 then usual, n = line:gsub("%s+on%s+(%a+)s%s+instead%s+of%s+%a+s$", " every %1", 1) end
    local who = n > 0 and usual:match("^(.-)%s+every%s") or nil
    return nil, who and BINS[who:lower()] and usual or nil
end
local function said_moves(line) return line:lower():find("%smoves?%s+to%s") ~= nil end
local function bins_said(line, env)
    local once, usual = of_bins(line)
    if once then return K.move(once, env) end
    -- "Bins Jonas from now on".
    local what, whose = line:match("^(.+)%s+(%S+)%s+from%s+now%s+on$")
    if whose and bins_named(what) and C.person_named(env.people, whose:lower()) then return K.move(whose .. " does the bins from now on", env) end
    if not usual then return nil end
    local read = C.parse(usual, { today = env.today, people = env.people, me = env.me })
    local bins = K.bin_day(read, env)
    if bins and bins.there and said_moves(line) then return { kind = "move", title = "bins", says = "The bins go out every " .. D.long(read.date):match("^%a+") .. " already.", op = bins.op } end
    if not bins or bins.there or not bins.op then return nil end
    K.bins_stay(read, usual, bins)
    return { kind = "move", title = "bins", op = bins.op, says = "Bins out: " .. K.bins_then(read, bins.op, env) .. " on" }
end

local move, inside = K.move, false
function K.move(text, env, day, office, this_week)
    local said = U.trim(tostring(text or "")):gsub("[%.!]+$", "")
    if inside or day or office or this_week or #said > 100 or said:find("[\n%?]") then return move(text, env, day, office, this_week) end
    local line = other_words((said:gsub("%s+[cC]hanges%s+to%s+", " moves to ", 1)))
    local bins = said:lower():find("bin", 1, true) or said:lower():find("rubbish", 1, true) or said:lower():find("trash", 1, true)
    if line or bins then
        inside = true
        local fine, there = pcall(function() return bins and bins_said((said:gsub("%s+[cC]hanges?%s+to%s+", " moves to ", 1)), env) or line and K.move(line, env) or nil end)
        inside = false
        if not fine then error(there, 0) end
        if there and (there.op or there.choices) then return there end
    end
    return move(text, env, day, office, this_week)
end

-- "Babysitter not this Friday": as "no babysitter this Friday".
local function not_then(line)
    local called, gap, day = line:match("^%s*(.-)%s+not(%s+)([%a%s]-)%s*[%.!]*$")
    local lead, rest = (day or ""):lower():match("^(%a+)%s*(%a*)$")
    if not called or called == "" or called:lower():find("%sbut$") or (" " .. called:lower() .. " "):find("%severy%s") then return nil end
    if (lead == "today" or lead == "tomorrow") and rest == "" or (lead == "this" or lead == "next" or lead == "on") and R.WEEKDAYS[rest] then return "no " .. called .. gap .. day end
    return nil
end

local NTH = { first = 1, second = 2, third = 3, fourth = 4, last = -1 }
local parse = C.parse
C.parse = function(text, opts)
    if type(text) ~= "string" then return parse(text, opts) end
    text = not_then(text) or text
    local line = text:gsub("([eE]very)%s+12%s+[mM]onths", "%1 year"):gsub("([eE]very)%s+[tT]welve%s+[mM]onths", "%1 year")
    -- "Every 2 months on the first Saturday": the first one is on that day, and it is said that the others are not.
    local before, often, nth, day, behind = line:match("^(.-[eE]very%s+)(%w+%s+[mM]onths)%s+on%s+the%s+(%a+)%s+(%a+)(.*)$")
    nth = nth and NTH[nth:lower()] or nil
    local weekday = nth and R.WEEKDAYS[day:lower()] or nil
    if not weekday or type(opts) ~= "table" or not opts.today then return parse(line, opts) end
    local read = parse(before .. often .. behind, opts)
    if read.repeats then
        local y, m = tonumber(opts.today:sub(1, 4)), tonumber(opts.today:sub(6, 7))
        local first = D.month_weekday(y, m, weekday % 7, nth)
        if first < opts.today then first = D.month_weekday(m == 12 and y + 1 or y, m % 12 + 1, weekday % 7, nth) end
        read.date = first
        read.hint = read.hint or "Only the first time is on a " .. D.long(first):match("^%a+") .. ". After that it comes on the " .. D.ordinal(first:sub(9)) .. "."
    end
    return read
end
