-- Dinners that come back: "pizza every Friday". Nothing says so in the plans, which only hold
-- the dish of each day. It is read from them: the same dish on the same weekday, week after
-- week. So a day that is changed, moved or undone needs no second place to be put right.
--
--   FH.week.series(dinners, today)     which days belong to such a dinner. Pure
--   FH.week.again_text(one, iso)       "every Fri"
--   FH.week.ending_html(env, series)   "Pizza every Friday ends on 12 March.", and its button
--   FH.week.later_rounds(env, ...)     what is offered when one of these days is changed
--   FH.week.stopping(text)             "no more pizza fridays", read. Pure
--   FH.week.stop_rounds(env, stop)     and done

local W, D, U, A = FH.week, FH.dates, FH.ui, FH.actions
local esc = FH.util.esc

-- How far ahead the pages read the plans to know when a dinner ends: all of W.ROUNDS, and
-- those that are added in the last two weeks.
W.FAR = (W.ROUNDS + 3) * 7
-- Of a dinner that is nearly through only a day or two are to come: then it counts with the ones
-- that were had.
W.IN_A_ROW = 5
W.LAST_WEEKS = 14

local FREQ = {}
for name, days in pairs(D.REPEAT_DAYS) do if days % 7 == 0 then FREQ[days] = name end end

-- { [iso] = { dish, step, days } } from { [iso] = dish }. `step` is 7, or 14 for every other week.
-- A week in which that day has another dinner, or two on holiday, does not end it.
function W.series(dinners, today)
    local runs, open, out, now = {}, {}, {}, D.week_start(today)
    for _, iso in ipairs(FH.util.sorted_keys(dinners)) do
        local key = D.weekday(iso) .. dinners[iso]:lower()
        local run = open[key]
        if not run or D.diff(run.days[#run.days], iso) > 28 then
            run = { days = {} }
            open[key], runs[#runs + 1] = run, run
        end
        run.dish = dinners[iso]
        table.insert(run.days, iso)
    end
    for _, run in ipairs(runs) do
        local days, coming, gaps = run.days, 0, {}
        for i, iso in ipairs(days) do
            if iso >= now then coming = coming + 1 end
            local gap = i > 1 and D.diff(days[i - 1], iso)
            if gap then gaps[gap] = (gaps[gap] or 0) + 1 end
        end
        for gap, n in pairs(gaps) do
            if not run.step or n > gaps[run.step] or n == gaps[run.step] and gap < run.step then run.step = gap end
        end
        if coming >= W.AGAIN or #days >= W.IN_A_ROW and days[#days] >= today then
            for _, iso in ipairs(days) do out[iso] = run end
        end
    end
    return out
end

-- "every Fri", "every other Fri", "every 3 weeks", as the chores say it.
function W.again_text(one, iso)
    if one.step > 14 then return "every " .. one.step / 7 .. " weeks" end
    return "every " .. (one.step == 14 and "other " or "") .. D.short(iso):match("^%a+")
end

function W.again_html(series, iso)
    local one = series and series[iso]
    return one and ' <span class="fh-again">' .. W.again_text(one, iso) .. "</span>" or ""
end

-- "Pizza every Friday" of such a dinner.
local function called(one) return one.dish .. " " .. W.every({ date = one.days[1], repeats = FREQ[one.step] }) end

-- What ends within two weeks, with the button that goes on with it: of all dinners, or only that of
-- the day `iso`.
-- With `monday`, that of a later week, also of those that have their last day in it or had it in the
-- one before.
function W.ending_html(env, series, iso, monday)
    local out, seen = {}, {}
    for _, day in ipairs(env.can_write and FH.util.sorted_keys(series or {}) or {}) do
        local one = series[day]
        local last = one.days[#one.days]
        if (not iso or iso == day) and not seen[one] and #one.days >= W.IN_A_ROW and last >= env.today
            and (D.diff(env.today, last) < W.LAST_WEEKS or monday and last >= D.add(monday, -7) and last < D.add(monday, 7)) then
            seen[one] = true
            out[#out + 1] = '<div class="fh-need"><p>' .. esc(called(one)) .. " ends on " .. D.day_month(last) .. ".</p>"
                .. U.action("Go on for " .. W.ROUNDS .. " more weeks", { op = "dinner_on", dish = one.dish, date = last, repeats = FREQ[one.step] }, { name = one.dish }) .. "</div>"
        end
    end
    return table.concat(out)
end

A.op("dinner_on", function(args, env)
    local dish, step = A.text(args.dish), D.REPEAT_DAYS[args.repeats]
    if dish == "" or not step or step % 7 ~= 0 then A.fail("That could not be read. Reload the page.") end
    local date = D.add(A.need_date(args.date), step)
    return W.plan_rounds(env, { { title = dish, date = date, repeats = args.repeats, also = {} } })
end)

-- ---------------------------------------------------------------------------
-- One of them is changed, or all
-- ---------------------------------------------------------------------------

-- The plans around today, as far as such a dinner can reach, and their dinners.
local function read_all(env)
    local now = D.week_start(env.today)
    local rows, by_week = W.plans_of(env, D.add(now, -W.LOOK_BACK), D.add(now, W.FAR)), {}
    for _, row in ipairs(rows) do
        local monday = D.week_start(row.meta.week_of)
        by_week[monday] = by_week[monday] or {}
        table.insert(by_week[monday], row)
    end
    return W.dinners(rows), by_week
end

-- Writes { [iso] = dish } into the plans; `was` is what the days showed. Returns the weeks.
local function write(env, set, was, by_week)
    local args, weeks = {}, {}
    for iso, dish in pairs(set) do
        local monday, key = D.week_start(iso), W.day_key(iso)
        args[monday] = args[monday] or { week = monday }
        args[monday][key], args[monday]["was_" .. key] = dish, was[iso]
    end
    for _, monday in ipairs(FH.util.sorted_keys(args)) do
        local w = W.plan_week(env, args[monday], by_week[monday] or {})
        if #w.changed > 0 then weeks[#weeks + 1] = w end
    end
    return weeks
end

-- Sets the dinners of any days, { [iso] = dish }, as one change that says `message`.
function W.set_days(env, message, set)
    local dinners, by_week = read_all(env)
    return W.planned(env, message, write(env, set, dinners, by_week))
end

-- After the dinner of `c`, one changed day, was written: whether its old dish comes back on later
-- days. Then these are offered as well, in one change with the first: `undo` goes along, and comes
-- back in the undo of both.
function W.later_rounds(env, c, undo)
    if c.old == "" or c.iso < env.today then return nil end
    local dinners, later = read_all(env), 0
    dinners[c.iso] = c.old
    local one = W.series(dinners, env.today)[c.iso]
    if not one then return nil end
    for _, iso in ipairs(one.days) do later = later + (iso > c.iso and 1 or 0) end
    local day = D.long(c.iso):match("^%a+")
    return later > 0 and { label = "Later " .. day .. "s too", op = { op = "dinner_later", date = c.iso, was = c.old, dish = c.dish, back = undo } } or nil
end

-- Two undos in one. Each op finds an entry as it was before all of them, so what both write into one
-- note, the record of the list, is put into one of them. `first` was made before `second`;
-- `week_at` gives the Monday of a plan by its id.
local function both(first, second, week_at)
    local function ops(undo) return undo and (undo.op == "undo_all" and undo.ops or { undo }) or {} end
    local out, at = {}, {}
    for _, op in ipairs(ops(first)) do
        out[#out + 1] = op
        at[op.week or op.kind == "note" and week_at[op.id] or op] = op
    end
    for _, op in ipairs(ops(second)) do
        local old = at[op.week or op.kind == "note" and week_at[op.id] or op]
        if not old then
            out[#out + 1] = op
        elseif old.op == "dinners" then
            local was, now = {}, {}
            for _, key in ipairs(W.RECORD) do
                was[key], now[key] = type(op.set) == "table" and op.set[key] or nil, type(op.now) == "table" and op.now[key] or nil
            end
            old.record = { was = type(old.record) == "table" and old.record.was or was, now = now }
        elseif op.op == "dinners" then
            -- The later one brings the dinners of that week, and the record of before both.
            local now = type(op.record) == "table" and op.record.now or old.now
            op.record = { was = old.set, now = now }
            for i, one in ipairs(out) do if one == old then out[i] = op end end
        else
            old.now = op.now
        end
    end
    return { op = "undo_all", ops = out }
end

local function week_ids(by_week)
    local out = {}
    for monday, rows in pairs(by_week) do for _, row in ipairs(rows) do if row.id then out[row.id] = monday end end end
    return out
end

A.op("dinner_later", function(args, env)
    local date, was, dish = A.need_date(args.date), A.text(args.was), A.text(args.dish)
    local dinners, by_week = read_all(env)
    local set, last = {}, nil
    -- The day itself has its new dish already, and its week may be read without it.
    for _, iso in ipairs(FH.util.sorted_keys(dinners)) do
        if iso > date and D.weekday(iso) == D.weekday(date) and dinners[iso]:lower() == was:lower() then set[iso], last = dish, iso end
    end
    if not last or was == "" then A.fail("There are no later ones any more. Reload the page.") end
    local ids = week_ids(by_week)
    local weeks = write(env, set, dinners, by_week)
    local days = D.long(date):match("^%a+") .. "s"
    local out = W.planned(env, dish == "" and "No more " .. was .. " on " .. days .. "." or dish .. " in place of " .. was .. " on the later " .. days .. ", until " .. D.day_month(last) .. ".", weeks)
    out.undo = both(type(args.back) == "table" and args.back or nil, out.undo, ids)
    return out
end)

-- ---------------------------------------------------------------------------
-- "No more pizza fridays"
-- ---------------------------------------------------------------------------

local DAY = {}
for i, name in ipairs(D.WEEKDAYS) do
    DAY[name], DAY[name:sub(1, 3)] = i - 1, i - 1
end
DAY.tues, DAY.weds, DAY.thur, DAY.thurs = 2, 3, 4, 4
local NO_DISH = { dinner = true, dinners = true, cooking = true, food = true, cook = true }

-- { day, dish } of a line that ends a dinner that comes back: "no dinner every friday", "nothing on
-- fridays", "stop pizza every friday", "no more pizza fridays", "no more friday pizza". `day` is a
-- weekday, or nil for "every week", and `dish` nil for whatever comes back then. Nil for any other
-- line, and for one that is about one Friday.
function W.stopping(text)
    local w, day, whole = {}, nil, false
    for word in tostring(text):gsub("[%.!,]", " "):gmatch("%S+") do w[#w + 1] = word end
    local function at(i) return (w[i] or ""):lower():gsub("\226\128\153", "'") end
    -- What the line begins with, how many words that are, and whether more has to follow.
    local head = nil
    if at(1) == "no" and at(2) == "more" then head = 2 elseif at(1) == "stop" or at(1) == "cancel" then head = 1
    elseif at(1) == "nothing" then head = 0 elseif at(1) == "no" then head = 1 end
    if not head then return nil end
    local gone = {}
    for i = head + 1, #w do
        local word = at(i)
        local single = DAY[word]
        local plural = not single and word:sub(-1) == "s" and DAY[word:sub(1, -2)]
        local every = at(i - 1) == "every" or at(i - 1) == "each" or at(i - 2) == "every" and at(i - 1) == "other" or at(i + 1) == "evenings" or at(i + 1) == "nights"
        if (single and (every or i == head + 1 or i == head + 2 and at(i - 1) == "the")) or plural or every and (word == "week" or word == "weeks") then
            -- "The friday pizza" names the dish behind the day, "every friday" need not.
            if single and not every and i == #w then return nil end
            day, whole, gone[i] = single or plural or nil, true, true
            for k = i - 1, head + 1, -1 do
                local before = at(k)
                if not (before == "every" or before == "each" or before == "other" or before == "on" or before == "for") then break end
                gone[k] = true
            end
            local after = at(i + 1)
            if after == "evening" or after == "evenings" or after == "night" or after == "nights" then gone[i + 1] = true end
        end
    end
    if not whole then return nil end
    local words = {}
    for i = head + 1, #w do
        local word = at(i)
        local filler = word == "nothing" or word == "please" or word == "anymore" or word == "any" and at(i + 1) == "more" or word == "more" and at(i - 1) == "any"
            or #words == 0 and (word == "the" or word == "with" or word == "having" or word == "for" or word == "to")
        if not gone[i] and not filler and not NO_DISH[word] then words[#words + 1] = w[i] end
    end
    -- "Pizza for dinner" is pizza.
    while #words > 1 and words[#words]:lower() == "for" do table.remove(words) end
    if head == 0 and #words > 0 then return nil end
    return { day = day, dish = #words > 0 and table.concat(words, " ") or nil }
end

-- Whether her words name this dish: "pizza" is "Pizza Margherita" as well.
local function names(words, dish)
    local have = W.stems(dish)
    for _, word in ipairs(W.stems(words)) do if not FH.util.contains(have, word) then return false end end
    return words:lower() == dish:lower() or #W.stems(words) > 0
end

-- The coming days it is about, { iso, dish }, and those of that weekday that keep their dinner.
-- `own` is the day in whose field she wrote.
local function rounds_of(env, stop, dinners, own)
    local series, off, keep = W.series(dinners, env.today), {}, {}
    for _, iso in ipairs(FH.util.sorted_keys(dinners)) do
        if iso >= env.today and (not stop.day or D.weekday(iso) == stop.day) then
            local mine = iso == own or stop.dish and names(stop.dish, dinners[iso]) or not stop.dish and series[iso]
            table.insert(mine and off or keep, { iso = iso, dish = dinners[iso] })
        end
    end
    return off, not stop.dish and keep or {}
end

local function days_text(stop) return stop.day and "on " .. (D.WEEKDAYS[stop.day + 1]:gsub("^%l", string.upper)) .. "s" or "every week" end

-- "No more Pizza on Fridays, from 25 December on."
local function stop_text(stop, off)
    local dishes, seen = {}, {}
    for _, day in ipairs(off) do
        if not seen[day.dish:lower()] then dishes[#dishes + 1], seen[day.dish:lower()] = day.dish, true end
    end
    return "No more " .. FH.shopping.names(dishes) .. " " .. days_text(stop) .. ", from " .. D.day_month(off[1].iso) .. " on."
end

-- For the capture box: such a line, with what it would do, or nil where nothing of the kind is
-- planned: "stop the newspaper every Friday" is a job.
function W.stop_line(env, text)
    local stop = W.stopping(text)
    if not stop or not W.plans_query(env.tax, env.today, env.today) then return nil end
    local off, keep = rounds_of(env, stop, (read_all(env)))
    if #off == 0 then return nil end
    return { kind = "dinner", title = stop_text(stop, off), stop = stop, date = nil, hint = W.keeping(keep, env) }
end

-- `field` is the day in whose field she wrote it: that one is cleared, whatever it has.
function W.stop_rounds(env, stop, field)
    local dinners, by_week = read_all(env)
    local own = field and stop.day == D.weekday(field) and not stop.dish and field or nil
    local off, keep = rounds_of(env, stop, dinners, own)
    if #off == 0 then A.fail((stop.dish and stop.dish .. " is not planned " or "No dinner is planned ") .. days_text(stop) .. ".") end
    local set = {}
    for _, day in ipairs(off) do set[day.iso] = "" end
    local weeks = write(env, set, dinners, by_week)
    return W.planned(env, table.concat({ stop_text(stop, off), W.keeping(keep, env) }, " "), weeks)
end

-- ---------------------------------------------------------------------------
-- Rhythms in words the box does not read by itself
-- ---------------------------------------------------------------------------

local C = FH.capture

-- The line in the words that src/16-capture.lua reads, or nil: "on the last Friday of every month",
-- "rent first of the month", "every week, me and Jonas alternate".
function C.reworded(text, me)
    text = text:gsub("%.%s*$", "")
    local low, day = text:lower(), nil
    -- What they did on a last Friday is a memory.
    for word in low:gmatch("%a+") do if word == "went" or word == "was" or word == "were" or word == "had" then return nil end end
    local from, to = low:find("on the last %a+ of e%a+ month")
    if from then day = low:match("^on the last (%a+) of ", from) end
    if day and DAY[day] then
        -- At a time it stands before that: "20:00 on the last Friday" is read as well then.
        return text:sub(1, from - 1) .. "every last " .. day .. " of the month" .. text:sub(to + 1)
    end
    from = low:find("%s1st of %a+ month$") or low:find("%sfirst of %a+ month$")
    local each = from and low:match("(%a+) month$")
    if each == "the" or each == "every" or each == "each" then
        local before = (" " .. text:sub(1, from - 1)):gsub("%s[tT]he$", ""):gsub("%s[oO]n$", ""):gsub("%s[eE]very$", "")
        -- "The first of the month at 10:00" may be one appointment.
        return before:find("%S") and not before:find("%d:%d") and before:sub(2) .. " every month on the 1st" or nil
    end
    if low:find("%salternate$") or low:find("%stake turns$") then
        local short = me and tostring(me.name or ""):match("^%S+")
        local line = " " .. text
        if short then
            short = short:gsub("%%", "%%%%")
            line = line:gsub("([%s,])[mM]e and (%S+ %a+ ?%a*)$", "%1" .. short .. " and %2"):gsub("(%S+ and )[mMI]e? alternate$", "%1" .. short .. " alternate")
        else
            -- Nobody knows yet who writes it: then it is asked, as after "Jonas and I take turns".
            line = line:gsub("([%s,])[mM]e and (%S+) %a+ ?%a*$", "%1%2 and I take turns"):gsub("(%S+ and )[mMI]e? alternate$", "%1I take turns")
        end
        line = line:sub(2)
        return line ~= text and line or nil, true
    end
    return nil
end

-- "Pay rent first of the month Mira", "book club last Thursday of the month 19:00 Mira", "the 1st and 15th of the month":
-- the line with these words at its end and an "every", or nil; the second value is a line for the other day.
local MONTHLY = { "last%s+day", "first%s+day", "first", "last%s+%a+", "first%s+%a+", "second%s+%a+", "third%s+%a+", "fourth%s+%a+", "%d+[snrt][tdh]%s+%a+", "%d+[snrt][tdh]", "%d+%." }
local NO_RHYTHM = { by = true, ["until"] = true, till = true, before = true, since = true, from = true, after = true, starting = true, went = true, was = true, were = true, had = true, at = true }
local function monthly(text)
    text = text:gsub("[%.!]%s*$", "")
    -- "Pay rent last day of month".
    text = (text .. " "):gsub("(%s)(%S+)%s+of%s+month([%s,])", function(gap, word, rest)
        local w = word:lower()
        return (w == "day" or w == "first" or w:find("^%d+[snrt][tdh]$") or DAY[w]) and gap .. word .. " of the month" .. rest or nil
    end):sub(1, -2)
    local low = " " .. text:lower() .. " "
    for word in low:gmatch("%a+") do if word == "went" or word == "was" or word == "were" or word == "had" then return nil end end
    for _, words in ipairs({ "(%d+[snrt][tdh])%s+and%s+t?h?e?%s*(%d+[snrt][tdh])", unpack(MONTHLY) }) do
        local from, to, one, two = low:find("%s" .. words .. "%s+of%s+%a+%s+month%s")
        local which = from and low:sub(from, to):match("(%a+)%s+month%s$")
        if which == "the" or which == "every" or which == "each" then
            -- (`low` has a blank in front.)
            local before, behind = text:sub(1, from - 1), text:sub(to)
            before = (" " .. before):gsub("%s[tT]he%s*$", ""):gsub("%s[oO]n%s*$", ""):gsub("%s[eE]very%s*$", "")
            if NO_RHYTHM[before:lower():match("(%a+)%s*$") or ""] then return nil end
            local rest = FH.util.trim(FH.util.trim(before) .. " " .. FH.util.trim((behind:gsub("^[%s,;:]+", ""))))
            if rest == "" then return nil end
            if two then return rest .. " every month on the " .. one, rest .. " every month on the " .. two end
            local said = FH.util.trim(low:sub(from, to)):gsub("%s+of%s+%a+%s+month$", "")
            if said == "first" or said == "first day" then said = "1st" end
            if said:find("^%d+%S*$") then return not rest:find("%d:%d") and rest .. " every month on the " .. said or nil end
            if said == "last day" then return rest .. " every last day of the month" end
            local day = said:match("%s(%a+)$")
            return day and DAY[day] and rest .. " every " .. said .. " of the month" or nil
        end
    end
    return nil
end

-- What is due on the 31st is due on the last day of a short month, and so is the first one.
local function in_short_months(read, text, today)
    if read.kind ~= "todo" or read.repeats ~= "monthly" or not D.parse(read.date) or read.also or (" " .. text:lower()):find("%sfrom%s") or text:lower():find("start") or text:lower():find("since") then return read end
    local y, m = D.parse(today)
    local _, _, day = D.parse(read.date)
    local last = D.fmt(y, m, D.days_in_month(y, m))
    if day > D.days_in_month(y, m) and read.date > last then
        local counts = m == 1 and D.fmt(y - 1, 12, day) or D.days_in_month(y, m - 1) >= day and D.fmt(y, m - 1, day) or nil
        if counts then read.date, read.short, read.counts_from = last, last, counts end
    end
    return read
end

local parse = C.parse
local function rhythms(text, opts)
    local free = type(text) == "string" and (not opts.kind or opts.kind == "todo" or opts.kind == "event") and not opts.photos
    local line, turns = nil, false
    if free then line, turns = C.reworded(text, opts.me) end
    local read = line and parse(line, opts)
    -- Only when it is a rhythm then: anything else stays in her own words.
    local fits = read and (read.kind == "todo" or read.kind == "event") and read.repeats and (not turns or not opts.me or tostring(read.with):find(FH.rules.TURNS, 1, true) == 1)
    return fits and read or parse(text, opts)
end
-- Rhythms in other words: "Wednesday evenings", "monthly on the first", "every autumn", "every school night", "every
-- Saturday, one week Lena, next week Theo", "weekly" beside a weekday that says it as well.
local SEASONS = { spring = "March", summer = "June", autumn = "September", fall = "September", winter = "December" }
local NTH = { first = true, second = true, third = true, fourth = true, last = true, ["1st"] = true, ["2nd"] = true, ["3rd"] = true, ["4th"] = true }
local TERM = { "only%s+in%s+term%s*%-?time", "only%s+during%s+term%s*%-?time", "in%s+term%s*%-?time%s+only", "during%s+term%s*%-?time%s+only", "in%s+term%s*%-?time", "during%s+term%s*%-?time",
    "only%s+during%s+the%s+term", "only%s+during%s+term", "during%s+the%s+term", "during%s+term", "term%s*%-?time%s+only", "term%s*%-?time" }
-- "In term time" leaves the school holidays out ("during term break" is another thing).
local function in_term(line)
    if line:lower():find("holiday", 1, true) or line:lower():find("%sterm%s+[bh][ro][el]") then return line end
    for _, words in ipairs(TERM) do
        local from, to = line:lower():find("[%s,%(]+" .. words .. "[%s,;%.%)]")
        if from then return line:sub(1, from - 1) .. " except school holidays" .. line:sub(to):gsub("^%)", " ") end
    end
    return line
end
local function plainly(text, people)
    local line = " " .. text .. " "
    line = line:gsub("(%s)[mM]onthly%s+on%s+the%s+[fF]irst([%s,%.])", "%1every month on the 1st%2")
    -- "Every month on the last Sunday", as the list under Repeats has it.
    for _, often in ipairs({ "[eE]very%s+month", "[eE]ach%s+month", "[mM]onthly" }) do
        line = line:gsub("(%s)" .. often .. "%s+on%s+the%s+(%w+)%s+(%a+)([%s,%.])", function(gap, which, day, rest)
            return NTH[which:lower()] and #day > 2 and FH.when.WEEKDAYS[day:lower()] and gap .. "every " .. which:lower() .. " " .. day .. " of the month" .. rest or nil
        end)
    end
    line = line:gsub("(%s[eE]very%s+school)%s+night([%s,%.])", "%1 day%2")
    line = line:gsub("(%s[eE]very)%s+(%a+)([%s,%.])", function(every, season, rest) return SEASONS[season:lower()] and every .. " year in " .. SEASONS[season:lower()] .. rest or nil end)
    line = line:gsub("(%s)(%S+)(%s+)(%a+)%s+(%a+)s([%s,%.])", function(gap, lead, space, day, part, rest)
        local p = part:lower()
        if not FH.when.WEEKDAYS[day:lower()] or #day < 3 or p ~= "morning" and p ~= "afternoon" and p ~= "evening" and p ~= "night" then return nil end
        lead = lead:lower() == "on" and "" or lead .. space
        return gap .. lead .. (lead:lower():find("every") and "" or "every ") .. day .. " " .. part .. rest
    end)
    local often = line:lower():find("%severy%s+%a+day[%s,%.]") or line:lower():find("%a%a%a+days[%s,%.]")
    if often then line = line:gsub("%s[wW]eekly([%s,%.])", "%1") end
    -- "Mira, Jonas, Lena, Theo take turns": four names, and no "and".
    line = line:gsub("(%a+),%s+(%a+)(,?%s+[tT]ake%s+turns)", function(one, two, turns) return C.person_named(people, one:lower()) and C.person_named(people, two:lower()) and one .. " and " .. two .. turns or nil end)
        :gsub("(%a+),%s+(%a+)(,?%s+[iI]n%s+turns)", function(one, two, turns) return C.person_named(people, one:lower()) and C.person_named(people, two:lower()) and one .. " and " .. two .. turns or nil end)
    if often or line:lower():find("%severy%s") or line:lower():find("%sdaily[%s,]") or line:lower():find("%sweekly[%s,]") then line = in_term(line) end
    if line:lower():find("%severy%s") then
        local before, one, other = line:match("^(.-)[%s,;]+[oO]ne%s+week%s+(%a+)[%s,;]+[%a%s]-(%a+)[%s%.]*$")
        local middle = before and line:lower():match("one%s+week%s+%a+[%s,;]+(.-)%s*%a+[%s%.]*$")
        local fits = { ["next week"] = true, ["the next"] = true, ["the next week"] = true, ["the other"] = true, ["the other week"] = true, ["one week"] = true, ["then"] = true, ["then one week"] = true }
        if middle and fits[middle] and C.person_named(people, one:lower()) and C.person_named(people, other:lower()) then line = before .. " " .. one .. " and " .. other .. " take turns" end
    end
    return FH.util.trim(line)
end

-- "Change the tyres every April and October": a line for each, once a year.
local function each_month(text)
    local before, one, other, behind = text:match("^(.-)%s*[eE]very%s+(%a+)%s+and%s+(%a+)(.*)$")
    local months = FH.when.MONTHS
    if one and #one > 2 and #other > 2 and months[one:lower()] and months[other:lower()] then return before .. behind .. " every year in " .. one, before .. behind .. " every year in " .. other end
    return (text:gsub("([eE]very)%s+(%a+)$", function(every, month) return #month > 2 and months[month:lower()] and not text:lower():find("weekend") and every .. " year in " .. month or nil end))
end

-- "Antibiotics Theo every day at 8:00 and 20:00 for 7 days": a line for each hour, or nil.
local function each_hour(text)
    if not text:lower():find("%severy%s") and not text:lower():find("%sdaily") then text = text:gsub("(%s)(for%s+%w+%s+days%s)", "%1every day %2"):gsub("(%s)(for%s+a%s+week%s)", "%1every day %2") end
    local lower = text:lower()
    if not (lower:find("%severy%s") or lower:find("%sdaily") or lower:find("%a%a%adays%s")) then return nil end
    local CLOCKS = { "%d%d?[:%.]%d%d", "%d%d?%s?[ap]m" }
    for _, clock in ipairs(CLOCKS) do
        local from, first = lower:find(clock)
        local hours, stop = from and { text:sub(from, first) } or {}, first
        while stop do
            local rest = lower:sub(stop + 1)
            local _, gap = rest:find("^%s*,%s*and%s+")
            if not gap then _, gap = rest:find("^%s*[,&]%s*") end
            if not gap then _, gap = rest:find("^%s+and%s+") end
            local _, behind = nil, nil
            if gap then _, behind = rest:find("^at%s+", gap + 1) end
            local at, last = nil, nil
            if gap then at, last = rest:find("^" .. clock, (behind or gap) + 1) end
            if last and not rest:find("^%d", last + 1) then
                hours[#hours + 1] = text:sub(stop + at, stop + last)
                stop = stop + last
            else break end
        end
        if #hours > 1 and #hours < 6 then
            local out = {}
            for i, hour in ipairs(hours) do out[i] = text:sub(1, from - 1) .. hour .. text:sub(stop + 1) end
            return out
        end
    end
    return nil
end

function C.parse(text, opts)
    local another = nil
    if type(text) == "string" and #text <= 200 and not text:find("\n") and not opts.photos then
        local plain, too = each_month(plainly(text, opts.people or {}))
        if plain ~= FH.util.trim(text) then text = plain end
        another = too and { too } or nil
        local hours = not another and not opts.single and each_hour(" " .. text .. " ")
        if hours then
            text = FH.util.trim(hours[1])
            another = { unpack(hours, 2) }
        end
    end
    local read = rhythms(text, opts)
    if type(text) ~= "string" or opts.photos or opts.kind and opts.kind ~= "todo" and opts.kind ~= "event" or #text > 200 then return read end
    -- Of "the 1st and 15th" one day may have been read.
    if not read.more and (not read.repeats or text:lower():find("%d[snrt][tdh]%s+and%s+t?h?e?%s*%d+[snrt][tdh]%s+of%s+%a+%s+month")) then
        local line, other = monthly(text)
        local again = line and rhythms(line, opts)
        if again and again.repeats and (again.kind == "todo" or again.kind == "event") then
            read = again
            if other and not opts.single and not read.more then read.more = { other } end
        end
    end
    -- "Babysitter for Lena and Theo": the names are said beside it.
    if read.kind == "event" and read.person_id and type(read.title) == "string" and #read.title > 6 then read.title = read.title:gsub("%s+for$", "") end
    if another and not opts.single and read.repeats and not read.more then read.more = another end
    return in_short_months(read, text, opts.today)
end

-- "Football Mon and Wed 17:00": two single days, that may as well be every week. { label, ids } or
-- nil; not for dates, nor for "next week".
function A.each_week(read, args)
    local days, short = { read.date }, {}
    if (read.kind ~= "event" and read.kind ~= "todo") or not read.date or type(read.also) ~= "table" or read.repeats or (args.touched or "") ~= "" then return nil end
    local words = " " .. tostring(args.text):lower():gsub("%A+", " ") .. " "
    if words:find(" next ", 1, true) or words:find(" this ", 1, true) then return nil end
    for _, iso in ipairs(read.also) do days[#days + 1] = iso end
    table.sort(days, function(a, b) return (D.weekday(a) + 6) % 7 < (D.weekday(b) + 6) % 7 end)
    for i, iso in ipairs(days) do
        short[i] = D.short(iso):match("^%a+")
        local said = false
        for word in words:gmatch("%a+") do said = said or DAY[word] == D.weekday(iso) end
        if not said or i > 1 and short[i] == short[i - 1] then return nil end
    end
    return #days > 1 and "Every " .. FH.shopping.names(short) or nil
end

A.op("each_week", function(args, env)
    local event, ops, days, name = args.carrier == "event", {}, {}, nil
    local kind, field = event and "group" or "note", event and "date" or "due"
    for i, id in ipairs(type(args.ids) == "table" and args.ids or {}) do
        local row = i <= 7 and A.entry(kind, id, event and "event" or "todo", env.tax) or A.fail("That could not be read. Reload the page.")
        if (row.meta.repeats or "") ~= "" or not D.parse(row.meta[field]) then A.fail("It repeats already. Reload the page.") end
        ops[i], days[i], name = A.set_meta(kind, row, { repeats = "weekly" }), D.short(row.meta[field]):match("^%a+"), row.name
    end
    if #ops == 0 then A.fail("That could not be read. Reload the page.") end
    return { message = A.brief(name) .. ": every " .. FH.shopping.names(days) .. " from now on.", undo = { op = "undo_all", ops = ops } }
end)

FH.css.add([[
.fh-again{font-size:.8125rem;font-weight:400;color:var(--fh-muted);white-space:nowrap}
.fh-plan__day .fh-again{grid-column:2;margin-top:-.35rem;justify-self:start}
]])
