-- FH.capture and FH.asks, a line written in other words than the ones the hub waits for: "until Easter" and "until the
-- summer holidays", "rent every 1st and 15th", "bins this week on Saturday". And the net under all of them: a single thing
-- that has the name of something that comes again and again is asked about, so that no second one stands beside it.
local K, C, A, D, H, U, R = FH.asks, FH.capture, FH.actions, FH.dates, FH.hub, FH.util, FH.when

-- ---------------------------------------------------------------------------
-- What the days are called
-- ---------------------------------------------------------------------------

-- "Until Easter" is a day of the calendar.
local function until_easter(line, today)
    local at, stop = line:lower():find("%s[ut][ni][tl][il]l?%s+easter%s")
    if not at then return line end
    local year = tonumber(today:sub(1, 4))
    local month, day = FH.when.easter(year)
    if string.format("%04d-%02d-%02d", year, month, day) < today then
        year = year + 1
        month, day = FH.when.easter(year)
    end
    return line:sub(1, at) .. "until " .. day .. " " .. D.long(string.format("%04d-%02d-%02d", year, month, day)):match("(%a+)$") .. " " .. line:sub(stop + 1)
end

-- "Until the summer holidays", "until the end of term": no day of the calendar. The line without it, and what it said.
local ENDS = { "the summer holidays", "summer holidays", "the school holidays", "the easter holidays", "the holidays", "the end of term", "end of term", "the end of the term", "the end of the school year", "end of the school year", "end of school year", "school ends", "school breaks up" }
local function until_school_ends(line)
    local lower = line:lower()
    for _, words in ipairs(ENDS) do
        local at, stop = lower:find(" until " .. words .. " ", 1, true)
        if at then return line:sub(1, at) .. line:sub(stop + 1), words end
    end
    return line, nil
end

local TH = { st = true, nd = true, rd = true, th = true }
local function two_days(line, today)
    -- "Rent every 1st and 15th"
    line = line:gsub("(%s[eE]very%s+)(%d%d?)(%a%a)%s+and%s+t?h?e?%s*(%d%d?)(%a%a)(%s+)(%a*)", function(every, one, a, two, b, gap, nxt)
        if not TH[a:lower()] or not TH[b:lower()] then return nil end
        local word = nxt:lower()
        if word == "of" or R.WEEKDAYS[word] or R.MONTHS[word] then return nil end
        return every .. one .. a .. " and " .. two .. b .. " of the month" .. gap .. nxt
    end)
    -- "Smoke alarms every 1st of January and July"
    line = line:gsub("(%s[eE]very%s+)(%d%d?)(%a%a)%s+of%s+(%a+)%s+and%s+(%a+)%s", function(_, day, th, one, two)
        local a, b = R.MONTHS[one:lower()], R.MONTHS[two:lower()]
        if not TH[th:lower()] or not a or not b or (b - a) % 12 ~= 6 then return nil end
        return " every 6 months from " .. day .. " " .. one .. " "
    end)
    -- "Pay rent on the 3rd and 17th": two days of this month or the next.
    line = line:gsub("(%s[oO]n%s+the%s+)(%d%d?)(%a%a)%s+and%s+t?h?e?%s*(%d%d?)(%a%a)%s$", function(_, one, a, two, b)
        local first, second = tonumber(one), tonumber(two)
        if not TH[a:lower()] or not TH[b:lower()] or first >= second or second > 28 then return nil end
        local month = today:sub(1, 8)
        if month .. string.format("%02d", first) < today then month = D.add(month .. "28", 10):sub(1, 8) end
        local name = D.long(month .. "01"):match("(%a+)$")
        return " on " .. first .. " " .. name .. " and " .. second .. " " .. name .. " "
    end)
    return line
end

-- "Piano each Monday", "dishwasher daily Lena weekdays only", "Thursday 15 o clock".
local function plain_rhythm(line)
    line = line:gsub("(%s)[eE]ach(%s+)(%a+)%s", function(gap, space, day)
        local word = day:lower()
        return (R.WEEKDAYS[word:gsub("s$", "")] or word == "day" or word == "week" or word == "month" or word == "year" or word == "morning" or word == "evening") and gap .. "every" .. space .. day .. " " or nil
    end)
    line = line:gsub("(%d)%s+[oO]%s+[cC]lock%s", "%1 o'clock ")
    local lower = line:lower()
    for _, only in ipairs({ "%s*,?%s+weekdays%s+only%s", "%s*,?%s+only%s+on%s+weekdays%s", "%s*,?%s+on%s+weekdays%s+only%s", "%s*,?%s+only%s+weekdays%s" }) do
        local from, to = lower:find(only)
        local daily = from and (lower:find("%sdaily%s") or lower:find("%severy%s+day%s"))
        if daily then
            line = line:sub(1, from - 1) .. " " .. line:sub(to + 1)
            return (line:gsub("%s[dD]aily%s", " every weekday "):gsub("%s[eE]very%s+[dD]ay%s", " every weekday "))
        end
    end
    return line
end

local parse = C.parse
C.parse = function(text, opts)
    if type(text) ~= "string" or not D.parse(opts.today) or opts.photos or #text > 300 or text:find("\n") then return parse(text, opts) end
    local line, ends = until_school_ends(until_easter(" " .. text .. " ", opts.today))
    line = plain_rhythm(two_days(line, opts.today))
    -- "Bins this week on Saturday": the week says no more than the day.
    line = line:gsub("%s[tT]his%s+week(%s+[oO]n%s+)(%a+)%s", function(on, day) return R.WEEKDAYS[day:lower()] and on .. day .. " " or nil end)
    local read = parse(line == " " .. text .. " " and text or U.trim(line), opts)
    if ends and read then read.until_words = ends end
    return read
end

-- ---------------------------------------------------------------------------
-- "Until the summer holidays"
-- ---------------------------------------------------------------------------

-- The last days that may be meant, { label, date }: the day before the holidays that are on the calendar, or the ends of months.
local function last_days(read, env)
    if not read.until_words or not read.repeats or not read.date or read.until_day or read.more then return nil end
    local out, words = {}, read.until_words
    local summer, first = words:find("summer", 1, true) or words:find("year", 1, true), nil
    for _, one in ipairs(FH.away.free_days(env, read.date)) do
        local long = D.diff(one.from, one.to) >= (summer and 20 or 4)
        if one.from > read.date and long and (not first or one.from < first) then first = one.from end
    end
    if first then return { { label = "Until " .. D.short(D.add(first, -1), env.today) .. ", before the holidays", date = D.add(first, -1) } } end
    local year = tonumber(read.date:sub(1, 4))
    for _, month in ipairs(summer and { 6, 7 } or { 1, 2, 3, 4, 6, 7, 10, 12 }) do
        for y = year, year + 1 do
            local last = D.add(string.format("%04d-%02d-01", month == 12 and y + 1 or y, month % 12 + 1), -1)
            if last > D.add(read.date, 20) then out[#out + 1] = { label = "Until the end of " .. D.long(last):match("(%a+)$"), date = last } break end
        end
    end
    table.sort(out, function(a, b) return a.date < b.date end)
    return { out[1], out[2], out[3] }
end

local function with_end(args, day)
    local line = until_school_ends(" " .. tostring(args.text) .. " ")
    local op = { op = "capture" }
    for _, k in ipairs({ "touched", "kind", "date", "ends_on", "time", "time_to", "repeats", "person_id", "day", "cell", "clock" }) do op[k] = args[k] end
    op.text = U.trim(line) .. " until " .. D.long(day):match("(%d+ %a+)$") .. " " .. day:sub(1, 4)
    return op
end

-- ---------------------------------------------------------------------------
-- It is there already
-- ---------------------------------------------------------------------------

-- "Vacuums", "vacuuming" and "vacuum" are one word.
function K.stem(word)
    if #word < 5 then return (word:gsub("s$", "")) end
    local stem = word:match("^(.-)ing$")
    if stem and #stem > 2 then
        if stem:find("([^aeiouls])%1$") then stem = stem:sub(1, -2) end
    else stem = word:match("^(.-)es$") or word:match("^(.-)s$") or word end
    return (stem:gsub("e$", ""))
end

-- These say who does it, and not what.
local WHO_DOES = R.set_of("the a an my our on in at to for of is are do does has have take takes goes go put puts out get gets with")
-- The words of a name: whole and by their stem.
local function words_of(text, people)
    local out, n = {}, 0
    for word in text:lower():gmatch("[%w\128-\255]+") do
        if not WHO_DOES[word] and not C.mentioned(word, people) and not out[K.stem(word)] then out[K.stem(word)], n = word, n + 1 end
    end
    return out, n
end

-- What comes again and again under this name, and its round closest to the day of the line: the item, or nil.
local function comes_back(read, env)
    local words, n = words_of(read.title, env.people)
    if n == 0 then return nil end
    local ask = {}
    for stem in pairs(words) do ask[#ask + 1] = stem end
    local from = D.add(read.date, -6)
    if from < env.today then from = env.today end
    local best, seen = nil, nil
    for _, one in ipairs((K.find(ask, {}, env, from, D.add(read.date, 7)))) do
        local own, item = words_of(one.item.title, env.people), one.item
        local fits = (item.repeats or "") ~= "" and not H.DAILY[item.repeats] and not item.stands_for
        for stem in pairs(words) do if not own[stem] then fits = false end end
        if fits then
            -- Two of that name: which one is meant is not guessed.
            if seen and seen ~= item.rule .. item.id then return nil end
            seen = item.rule .. item.id
            for _, round in ipairs(one.rounds) do
                if not round.done and (not best or math.abs(D.diff(round.date, read.date)) < math.abs(D.diff(best.date, read.date))) then best = round end
            end
        end
    end
    return best
end

-- { text, label, op } for a single thing that has the name of what comes back; nil without one.
function K.near(read, args, env)
    if read.kind ~= "event" and read.kind ~= "todo" or not read.date or read.repeats or read.also or read.more or read.ends_on or read.op or read.explicit or read.date < env.today then return nil end
    -- She has answered a question about it, or chosen its day herself.
    local touched = tostring(args.touched or "")
    if touched:find("kind", 1, true) or touched:find("date", 1, true) or touched:find("sure", 1, true) or args.day or args.cell then return nil end
    -- "Skip bins on Friday", and there is none that day: nothing to move.
    local first = tostring(args.text or ""):lower():match("%a+")
    if first == "skip" or first == "no" or first == "cancel" or first == "stop" or first == "pause" then return nil end
    -- The bins of the residence: "bins on Saturday this week".
    local week = D.week_start(read.date)
    local which = week == D.week_start(env.today) and " this week" or week == D.add(D.week_start(env.today), 7) and " next week" or nil
    local words, n = words_of(read.title, env.people)
    local bins = which and n == 1 and words.bin and not read.time and not read.person_id and K.move("bins on " .. D.long(read.date):match("^%a+") .. which, env)
    if bins and bins.op then
        return { text = "“Bins out” is there already, " .. (bins.says:match("instead of (.+)$") or "this week") .. ".", label = "Move it to " .. D.short(read.date, env.today), op = bins.op }
    end
    local item = comes_back(read, env)
    if not item then return nil end
    local op = { op = "move", rule = item.rule, id = item.id, only = item.usual_day or item.date, span = "once" }
    local parts, by = {}, read.person_id and H.person_in(env, read.person_id)
    if item.date ~= read.date then
        op.date = read.date
        parts[1] = "Move it to " .. D.short(read.date, env.today)
    end
    if read.time and read.time ~= item.time then
        op.time = read.time
        parts[1] = (parts[1] or "Move it to") .. " " .. read.time
    end
    if by and by.id ~= item.owner_id and not U.contains(item.company or {}, by.id) then
        if item.rule == "todo_due" then
            op.person_id = tostring(by.id)
            parts[#parts + 1] = #parts > 0 and by.short .. " does it" or "Give “" .. A.brief(item.title) .. "” on " .. D.short(item.date, env.today) .. " to " .. by.short
        elseif not H.is_child(env.people, by.id) and H.is_young(env, item.owner_id) then
            op.with = by.short
            parts[#parts + 1] = by.short .. " goes along" .. (#parts == 0 and " to “" .. A.brief(item.title) .. "”, " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or "") or "")
        else return nil end
    end
    local text = "“" .. A.brief(item.title) .. "” is there already, " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or "") .. "."
    if #parts == 0 then return { text = text, same = true, name = item.title } end
    return { text = text, label = table.concat(parts, ", "), op = op }
end

local preview = K.preview
function K.preview(read, args, env)
    local days = read and not read.op and last_days(read, env)
    if days then
        local choices = {}
        for i, one in ipairs(days) do choices[i] = { label = one.label, op = with_end(args, one.date), clears = true } end
        return { text = "Which is the last day? “Until 24 June” works, too.", choices = choices }
    end
    local ask = preview(read, args, env)
    if ask or not read or read.op then return ask end
    local near = K.near(read, args, env)
    if not near then return nil end
    if near.same then return { text = near.text, choices = { { label = "Don't add it again", op = { op = "keep_old", name = near.name }, clears = true } } } end
    return { text = near.text, choices = { { label = near.label, op = near.op, clears = true } } }
end

local saved = K.saved
function K.saved(read, args, env, id)
    local days = last_days(read, env)
    if days then
        local choices = {}
        for i, one in ipairs(days) do choices[i] = { label = one.label, op = K.instead(read.kind, id, with_end(args, one.date)) } end
        return { text = " It has no last day yet.", offer = #choices == 1 and choices[1] or { choices = choices } }
    end
    local out = saved(read, args, env, id)
    if out then return out end
    -- (What was just added is once, and so is not what comes back.)
    local near = K.near(read, args, env)
    if not near then return nil end
    if near.same then return { text = " " .. near.text, double = true, offer = { label = "Remove the new one", op = { op = "delete", carrier = read.kind, id = id } } } end
    return { text = " " .. near.text, double = true, offer = { label = near.label .. " instead", op = K.instead(read.kind, id, near.op) } }
end

-- ---------------------------------------------------------------------------
-- One line in another order, and what ends now
-- ---------------------------------------------------------------------------

-- "Swap the bathroom Lena and Theo", "Lena and Theo swap the bathroom": whoever does not have the next one has it, and
-- what is offered then gives the one after it back.
local function swaps(said, env)
    local what, one, other = said:match("^[sS]wap%s+(.+)%s+(%a+)%s+and%s+(%a+)$")
    if not what then what, one, other = said:match("^[sS]wap%s+(.+)%s+(%a+)%s+with%s+(%a+)$") end
    if not what then one, other, what = said:match("^(%a+)%s+and%s+(%a+)%s+swap%s+(.+)$") end
    local a, b = one and C.person_named(env.people, one:lower()), other and C.person_named(env.people, other:lower())
    if not a or not b or a.id == b.id then return nil end
    what = what:gsub("^the%s+", ""):gsub("%s+turns?$", ""):gsub("%s+between$", ""):gsub("%s+for$", "")
    local row = K.chore_named(nil, what, env)
    if not row or tostring(row.meta.with):find(FH.rules.TURNS, 1, true) ~= 1 or FH.rules.by_week(row.meta) then return nil end
    local date = row.meta.due:sub(1, 10)
    if date < env.today then return nil end
    local has = A.whose_round(row, date, env)
    local gets, had = has == a.id and b or has == b.id and a or nil, has == a.id and a or b
    local swap = gets and A.swap(FH.rules.get("todo_due"), row, { only = date, person_id = gets.id }, env)
    if not swap then return nil end
    local name, on, back = A.brief(row.name), D.short(date, env.today), D.short(swap.op.only, env.today)
    return { kind = "move", title = name, says = "Swap “" .. name .. "”: " .. gets.short .. " " .. on .. ", " .. had.short .. " " .. back,
        op = { op = "swap_turns", id = row.id, date = date, person_id = tostring(gets.id) } }
end

A.op("swap_turns", function(args, env)
    local rule, row, date = FH.rules.get("todo_due"), A.entry("note", args.id, "todo", env.tax), A.need_date(args.date)
    local gets = A.person(args.person_id, env)
    local had = H.person_in(env, (A.whose_round(row, date, env)))
    local swap = gets and had and row.meta.due == date and A.swap(rule, row, { only = date, person_id = gets.id }, env)
    if not swap then A.fail("That was changed meanwhile. Reload the page.") end
    -- The later one first: it is an entry of its own, and leaves whose turn it is alone.
    local ops, back = {}, swap.op.only
    A.join_undo(ops, A.moved(rule, "note", row, { id = row.id, only = back, person_id = tostring(had.id), span = "once" }, env).undo)
    A.join_undo(ops, A.moved(rule, "note", row, { id = row.id, only = date, person_id = tostring(gets.id), span = "once" }, env).undo)
    return { message = A.brief(row.name) .. ": " .. gets.short .. " has " .. D.short(date, env.today) .. ", and " .. had.short .. " " .. D.short(back, env.today) .. ".", undo = #ops == 1 and ops[1] or { op = "undo_all", ops = ops } }
end)

-- "Bins this week on Saturday" is "bins on Saturday this week".
local move = K.move
function K.move(text, env, day, office, this_week)
    local swapped = not day and not office and not this_week and #tostring(text) < 100 and swaps((U.trim(tostring(text or "")):gsub("[%.!]+$", "")), env)
    if swapped then return swapped end
    local there = move(text, env, day, office, this_week)
    if there or day or office or this_week then return there end
    local said = U.trim(tostring(text or "")):gsub("[%.!]+$", "")
    if #said > 100 or said:find("[\n%?]") then return nil end
    local what, which, on = said:match("^(.-%S)%s+([tTnN]%a+%s+[wW]eek)%s+([oO]n%s+%a+.*)$")
    if what and (which:lower():find("^this%s") or which:lower():find("^next%s")) then
        there = move(what .. " " .. on .. " " .. which, env)
        if there then return there end
    end
    return nil
end

-- "No more guitar" means none, and that the next one still takes place is the other answer.
local cancelled = K.cancelled
function K.cancelled(read, env, text)
    local there = cancelled(read, env, text)
    local op, low = there and there.op, U.trim(tostring(text or "")):lower()
    if not op or op.op ~= "stop_series" or op.date and not op.soon or low:find("%safter%s") or low:find("%slast%s") then return there end
    if not low:find("^no%s+more%s") and not (" " .. low):find("%sstops?%s") then return there end
    local name = there.says:match("^Stop (.+) after ")
    local event, now = op.rule == "event_date", K.stop_now({ op = op.op, rule = op.rule, id = op.id, also = op.also, soon = op.soon }, env)
    local days = now and now.label:match("without (.+)$")
    if not now and not op.also then
        -- It has not begun, or is a chore: there may be nothing to keep.
        local meta = A.entry(event and "group" or "note", op.id, event and "event" or "todo", env.tax).meta
        local nxt = event and D.next_round(meta.date, FH.rules.event_repeats(meta), env.today, meta.skips, meta.repeats_until) or not event and tostring(meta.due):sub(1, 10)
        if not D.parse(nxt) or nxt < env.today then return there end
        days = D.short(nxt, env.today)
        now = { op = not event and meta.done_on and { op = "stop_series", rule = op.rule, id = op.id, date = env.today } or { op = "delete", carrier = event and "event" or "todo", id = op.id } }
    end
    if not name or not now then return there end
    local choices = { { label = "Keep " .. days .. (days:find(" and ", 1, true) and ", the last ones" or ", the last one"), op = op, clears = true } }
    for _, one in ipairs(there.choices or {}) do if one.set then choices[#choices + 1] = one end end
    if not choices[2] then choices[2] = { label = "Make a new entry", set = { kind = "todo" } } end
    return { kind = there.kind, title = there.title, says = "Stop " .. name .. " now, without " .. days, op = now.op, asks = "Or:", choices = choices }
end
