-- FH.capture and FH.asks: what was paused goes on ("climbing starts again on Monday"), "the bedding is Lena's job this
-- week", and holidays that are on the calendar said by their name ("no climbing during the Easter holidays").
local C, K, A, D, R, U, Y = FH.capture, FH.asks, FH.actions, FH.dates, FH.when, FH.util, FH.away

-- ---------------------------------------------------------------------------
-- The holidays of the calendar, by name
-- ---------------------------------------------------------------------------

local LEADS = { ["during"] = "in", ["in"] = "in", ["over"] = "in", ["until"] = "until", ["till"] = "until" }
-- "3 to 10 April", with what stands before and behind it. The line as it was, where no holidays of that name are ahead, or
-- it is about nothing that repeats or pauses.
function K.on_calendar(text, env)
    if type(text) ~= "string" or #text > 100 or text:find("\n") then return text end
    local low = text:lower():gsub("[%s%.!]+$", "")
    local before, lead, name = low:match("^(.-%S)%s+(%a+)%s+the%s+([%a%s]-)%s*holidays?$")
    if not before then before, lead, name = low:match("^(.-%S)%s+(%a+)%s+([%a%s]-)%s*holidays?$") end
    lead = lead and LEADS[lead] or nil
    local off = before and (before:find("^no%s") or before:find("^skip%s") or before:find("^pause%s"))
    if not lead or lead == "in" and not off or #name > 20 then return text end
    if name == "school" then name = "" end
    local found = nil
    for _, one in ipairs(Y.free_days(env, env.today)) do
        local called = " " .. tostring(one.row.name):lower()
        if one.to >= env.today and (name == "" or (called .. " "):find(" " .. name .. " ", 1, true)) and not (found and found.from <= one.from) then found = one end
    end
    if not found or lead == "until" and found.from <= env.today then return text end
    local head = text:sub(1, #before)
    local function day(iso) return tostring(tonumber(iso:sub(9, 10))) .. " " .. D.MONTH_NAMES[tonumber(iso:sub(6, 7))] end
    if lead == "until" then return head .. " until " .. day(off and found.from or D.add(found.from, -1)) end
    return head .. " " .. day(found.from < env.today and env.today or found.from) .. " to " .. day(found.to)
end

-- ---------------------------------------------------------------------------
-- What was paused goes on
-- ---------------------------------------------------------------------------

-- "Resume climbing", "climbing starts again on Monday", "climbing is back from 11 January": what, and the words of the day.
local AGAIN = { "%s+starts?%s+again", "%s+begins?%s+again", "%s+goes%s+on%s+again", "%s+is%s+on%s+again", "%s+is%s+back%s+on" }
local function goes_on(line)
    local low = line:lower()
    local what = low:match("^resume%s+(.+)$") or low:match("^restart%s+(.+)$") or low:match("^unpause%s+(.+)$")
    if what then
        local bare, on = what:match("^(.-)%s+(from%s.+)$")
        if not bare then bare, on = what:match("^(.-)%s+(on%s.+)$") end
        if not bare then bare, on = what:match("^(.-)%s+(tomorrow)$") end
        return bare or what, on
    end
    for _, words in ipairs(AGAIN) do
        local first, last = low:find(words)
        if first and first > 1 then
            local rest = U.trim(low:sub(last + 1))
            return low:sub(1, first - 1), rest ~= "" and rest or nil
        end
    end
    return nil
end

function K.goes_on(line, env)
    local what, on = goes_on(line)
    if not what then return nil end
    local from = nil
    if on then
        from = C.parse("x " .. on:gsub("^from%s+", "on "), { today = env.today, people = env.people, me = env.me }).date
        if not from or from < env.today then return nil end
    end
    local paused = {}
    for _, one in ipairs(K.series_named(what, C.all_mentioned(what, env.people), env, env.today)) do
        for _, at in ipairs(one.whole and one.rows or {}) do
            local off = K.first_off(at.row.meta, env.today, "9999-12-31", env, 1)
            if off then paused[#paused + 1] = { one = one, id = at.row.id, off = off, kind = one.rule == "todo_due" and "note" or "group", row = at.row } end
        end
    end
    if #paused == 0 then return nil end
    local first, more = paused[1], {}
    for i = 2, #paused do
        -- Two that are called the same, of two children: which one is hers to say, in the menu.
        if paused[i].one ~= first.one then return nil end
        more[#more + 1] = FH.ui.int(paused[i].id)
    end
    local name = A.brief(first.one.title)
    local last = nil
    for iso in tostring(first.row.meta.called_off):gmatch("%d%d%d%d%-%d%d%-%d%d") do if not last or iso > last then last = iso end end
    -- From the day on which it goes on anyway there is nothing to change.
    if from and last < from then return nil end
    local pause = K.pause_at(first.kind, { first.row }, first.off, env)
    if not pause then
        return { kind = "move", title = what, says = name .. " takes place on " .. D.short(first.off, env.today) .. " after all",
            op = { op = "put_back", rule = first.one.rule, id = first.id, dates = { first.off } } }
    end
    return { kind = "move", title = what, says = name .. " goes on" .. (from and " from " .. D.short(from, env.today) or " now"),
        op = { op = "end_pause", rule = first.one.rule, id = first.id, date = first.off, from = from, days = #more > 0 and table.concat(more, " ") or nil } }
end

-- ---------------------------------------------------------------------------
-- Whose job it is this week
-- ---------------------------------------------------------------------------

local THEN = { ["this week"] = true, ["next week"] = true, today = true, tonight = true, tomorrow = true }
-- "The bedding is Lena's job this week", as "Lena does the bedding this week".
local function whose_job(line, env)
    local what, who, when = line:match("^(.-)%s+is%s+(%a+)'s%s+job%s+(.+)$")
    if not what then what, who, when = line:match("^(.-)%s+is%s+(%a+)'s%s+turn%s+(.+)$") end
    if not what then what, who, when = line:match("^(.-)%s+is%s+(%a+)'s%s+(.+)$") end
    if not what or not C.person_named(env.people, who:lower()) then return nil end
    if not (THEN[when:lower()] or when:lower():find("^on%s+%a+$") and R.WEEKDAYS[when:lower():match("%a+$")]) then return nil end
    return who .. " does " .. what .. " " .. when
end

-- "Helga can't pick up Theo next Wednesday", where she does so every week: that time is somebody else's, and nothing is
-- written beside it.
local function without(line, env)
    local low = " " .. line:lower() .. " "
    if not (low:find("%scan'?t%s") or low:find("%scannot%s") or low:find("%scan%s+not%s") or low:find("%swon'?t%s")) then return nil end
    local read = C.parse(line, { today = env.today, people = env.people, me = env.me })
    if not read.cannot or not read.person_id or not read.date or read.date < env.today or read.also or read.more or read.ends_on then return nil end
    local others, there = {}, {}
    for _, p in ipairs(C.all_mentioned(read.cannot, env.people)) do if p.id ~= read.person_id then others[#others + 1] = p end end
    local verb, words = read.cannot:lower():match("^%a+") or "", {}
    for i, word in ipairs(K.words_for(read.cannot, env.people)) do if i > 1 and word ~= "up" and word ~= "off" then words[#words + 1] = word end end
    if #words == 0 and #others ~= 1 then return nil end
    for _, search in ipairs(#words > 0 and { words } or C.fetches(read.cannot) and { { "pick" }, { "collect" }, { "fetch" } } or { { verb } }) do
        for _, one in ipairs((K.find(search, others, env, read.date, D.add(read.date, 1)))) do
            local item = one.item
            if item.rule == "event_date" and (item.repeats or "") ~= "" and #(item.company or {}) == 1 and item.company[1] == read.person_id and item.owner_id ~= read.person_id
                and (not read.time or read.time == item.time) then there[#there + 1] = item end
        end
    end
    if #there ~= 1 then return nil end
    local item, who, choices = there[1], FH.hub.person_in(env, read.person_id), {}
    local function by(label, with)
        choices[#choices + 1] = { label = label, op = { op = "move", rule = "event_date", id = item.id, only = item.date, with = with }, clears = true }
    end
    for _, p in ipairs(FH.away.able(env, read.date)) do if p.id ~= read.person_id and p.id ~= item.owner_id then by(p.short, p.short) end end
    by("Nobody yet", "")
    return { kind = "move", title = item.title, says = A.brief(item.title) .. ", " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or "") .. ", without " .. who.short .. ": who does it then?", asks = "Tap who does it:", choices = choices }
end

-- "Swimming is on Wednesday instead next week", "Lena hoovers this Saturday instead of Jonas", "swap hoover Saturday to
-- Mira": in the words that are read already, or nil.
local function otherwise(line, env)
    local what, day, behind = line:match("^(.-)%s+is%s+on%s+(%a+)%s+instead(.*)$")
    if what and R.WEEKDAYS[day:lower()] and (behind == "" or behind:find("^%s+this%s+week$") or behind:find("^%s+next%s+week$")) then return what .. " moves to " .. day .. behind end
    local head, who = line:match("^(.-)%s+instead%s+of%s+(%a+)$")
    if head and C.person_named(env.people, who:lower()) and C.person_named(env.people, (head:match("^%a+") or ""):lower()) then return head end
    -- "Bins is Friday this week".
    local item, on_day, week = line:match("^(.-)%s+is%s+(%a+)%s+([tTnN]%a+%s+week)$")
    if not item then item, on_day, week = line:match("^(.-)%s+are%s+(%a+)%s+([tTnN]%a+%s+week)$") end
    if not item then item, on_day, week = line:match("^(.-)%s+are%s+on%s+(%a+)%s+([tTnN]%a+%s+week)$") end
    if item and R.WEEKDAYS[on_day:lower()] and (week:lower():find("^this%s") or week:lower():find("^next%s")) then return item .. " on " .. on_day .. " " .. week:lower() end
    -- "This week vacuum on Sunday".
    local which, thing, sunday = line:match("^([tTnN]%a+%s+week)%s+(.-)%s+on%s+(%a+)$")
    if which and (which:lower():find("^this%s") or which:lower():find("^next%s")) and R.WEEKDAYS[sunday:lower()] then return thing .. " moves to " .. sunday .. " " .. which:lower() end
    head, who = line:match("^[sS]wap%s+(.-)%s+to%s+(%a+)$")
    if head and C.person_named(env.people, who:lower()) then return who .. " does " .. head end
    -- "No bins on 31 December, bins on 30 December".
    local off, from, again, to = line:match("^[nN]o%s+(%a+)%s+on%s+([^,]+),%s*(%a+)%s+on%s+(.+)$")
    if off and off:lower() == again:lower() and from ~= to then return off .. " moved from " .. from .. " to " .. to, off .. " moved to " .. to end
    return nil
end

-- "Lena does the litter box today", "Lena hoovers this Saturday": whose chore it is that comes round on that day.
local function this_day(line, env)
    local bare, day = line:match("^(%a+%s+.-)%s+(%a+)$")
    if not bare or not C.person_named(env.people, bare:match("^%a+"):lower()) then return nil end
    local date, key = nil, day:lower()
    if key == "today" or key == "tonight" then date = env.today elseif key == "tomorrow" then date = D.add(env.today, 1)
    elseif R.WEEKDAYS[key] then date = D.add(env.today, (R.WEEKDAYS[key] - D.weekday(env.today) + 7) % 7) end
    if not date then return nil end
    bare = bare:gsub("%s+this$", ""):gsub("%s+on$", "")
    local who, verb = bare:match("^(%a+)%s+(%a+)$")
    if verb then bare = who .. " does " .. verb:gsub("s$", "") end
    local given = K.gives(bare, env, date)
    return given and given.op and { kind = "move", title = bare, op = given.op, says = given.label .. ", only this time" } or nil
end

-- "Jonas picks up Theo on Wednesday instead of Helga": the one that is hers, on that day or the next that there is.
local function in_place_of(line, env)
    local name, other, does = line:match("^(%a+)%s+instead%s+of%s+(%a+)%s+(.+)$")
    if not name then name, does, other = line:match("^(%a+)%s+(.-)%s+instead%s+of%s+(%a+)$") end
    if not name then return nil end
    local by, was = C.person_named(env.people, name:lower()), C.person_named(env.people, other:lower())
    if not by or not was or by.id == was.id or #does < 3 or (" " .. does:lower() .. " "):find("%severy%s") or does:lower():find("from now on", 1, true) then return nil end
    local read = C.parse("x " .. does, { today = env.today, people = env.people, kind = "event" })
    if read.repeats or read.also or read.more or read.ends_on or read.date and read.date < env.today then return nil end
    local from = read.date or env.today
    local others, words, verb = {}, {}, does:lower():match("^%a+") or ""
    local bare = C.parse(does, { today = env.today, people = {}, kind = "event" }).title
    for _, p in ipairs(C.all_mentioned(bare, env.people)) do if p.id ~= by.id and p.id ~= was.id then others[#others + 1] = p end end
    for _, word in ipairs(K.words_for(bare, env.people)) do if word ~= verb and word ~= "up" and word ~= "off" then words[#words + 1] = word end end
    if #words == 0 and #others ~= 1 and does:match("^%a+") ~= verb then return nil end
    for _, search in ipairs(#words > 0 and { words } or C.fetches(does) and { { "pick" }, { "collect" }, { "fetch" } } or { { (verb:gsub("s$", "")) } }) do
        local there = nil
        for _, one in ipairs((K.find(search, others, env, from, D.add(from, read.date and 1 or 14)))) do
            for _, item in ipairs(one.rounds or { one.item }) do
                local chore = item.rule == "todo_due"
                local theirs = chore and item.owner_id == was.id or item.rule == "event_date" and #(item.company or {}) == 1 and item.company[1] == was.id
                if theirs and (not read.time or read.time == item.time) and (not there or item.date < there.date) then there = item end
            end
        end
        if there then
            local chore, often = there.rule == "todo_due", (there.repeats or "") ~= ""
            return { kind = "move", title = there.title, says = by.short .. " does “" .. A.brief(there.title) .. "”, " .. D.short(there.date, env.today) .. (there.time and " " .. there.time or "") .. ", instead of " .. was.short .. (often and ", only this time" or ""),
                op = { op = "move", rule = there.rule, id = there.id, person_id = chore and tostring(by.id) or nil, with = not chore and by.short or nil, only = often and there.date or nil, span = often and "once" or nil } }
        end
    end
    return nil
end

local function weekday_of(word) local d = R.WEEKDAYS[(word or ""):lower()] return d and d % 7 or nil end

-- What somebody does is what "I" do: "I'm driving", "I'll drive" and "I drive" as "Mira drives".
local NO_JOB = { am = true, was = true, have = true, had = true, need = true, want = true, can = true, will = true, would = true, should = true, must = true, may = true, might = true, got = true, think = true, know = true, like = true, love = true, hope = true, forgot = true, ["go"] = true }
local function by_me(line, env)
    if not env.me then return nil end
    local text, n = line:gsub("^[iI]'ll%s+", "")
    if n == 0 then text, n = line:gsub("^[iI]%s+will%s+", "") end
    local ing = false
    if n == 0 then
        text, n = line:gsub("^[iI]'m%s+", "")
        if n == 0 then text, n = line:gsub("^[iI]%s+am%s+", "") end
        ing = n > 0
    end
    if n == 0 then text, n = line:gsub("^[iI]%s+", "") end
    local verb, rest = text:match("^(%a+)(%s+.+)$")
    if n == 0 or not verb then return nil end
    verb = verb:lower()
    if ing then
        local stem = verb:match("^(%a%a+)ing$")
        if not stem then return nil end
        if stem:find("([^aeiouls])%1$") then stem = stem:sub(1, -2) elseif stem:find("^[^aeiou]+[aiou][^aeiouwyx]$") then stem = stem .. "e" end
        verb = stem
    end
    if NO_JOB[verb] then return nil end
    return FH.ui.first_name(env.me.name) .. " " .. K.third(verb) .. rest
end

-- "Jonas does the litter box 8 to 12 February", "Jonas does the school run until Friday": these days of a daily job.
local function on_days(line, env)
    if not C.person_named(env.people, (line:match("^%a+") or ""):lower()) or not line:find("%d") and not line:lower():find("%suntil%s") and not line:lower():find("%sto%s") then return nil end
    local words = {}
    for word in line:gmatch("%S+") do words[#words + 1] = word end
    for i = 4, #words do
        local read = C.parse("x " .. table.concat(words, " ", i), { today = env.today, people = {}, kind = "event", single = true })
        -- "Until Friday" is from today on.
        if words[i]:lower() == "until" and not read.ends_on then read.date, read.ends_on = env.today, read.until_day or read.date end
        if U.trim(read.title) == "x" and read.date and read.ends_on and not read.time and not read.repeats and not read.also and read.ends_on >= env.today then
            local from = read.date < env.today and env.today or read.date
            if D.diff(from, read.ends_on) > 31 then return nil end
            return K.gives_days(table.concat(words, " ", 1, i - 1), from, D.add(read.ends_on, 1), env)
        end
    end
    return nil
end

-- "Jonas picks up Theo on Wednesday", and Helga does so every week: this once it is his, in one step.
local function this_once(line, env)
    if not C.person_named(env.people, (line:match("^%a+") or ""):lower()) then return nil end
    local read = C.parse(line, { today = env.today, people = env.people, me = env.me })
    if not read.date or read.date < env.today or read.repeats or read.also or read.more or read.ends_on or read.kind ~= "event" and read.kind ~= "todo" then return nil end
    local ask = K.preview(read, { text = line }, env)
    local first, always = ask and ask.choices and ask.choices[1], ask and ask.choices and ask.choices[2]
    local op = first and first.op
    if op and op.op == "move" and op.rule == "todo_due" and op.only == read.date and op.person_id and not op.date and first.label:find("^Give ") then
        return { kind = "move", title = read.title, says = first.label .. ", only this time", op = op }
    end
    if not op or op.op ~= "move" or op.rule ~= "event_date" or not op.only or op.only ~= read.date or not op.with or op.date or read.time and not first.label:find(read.time, 1, true) then return nil end
    return { kind = "move", title = read.title, says = first.label:gsub(",%s+this%s+time$", "") .. ", only this time", op = op,
        asks = always and "Or:" or nil, choices = always and always.op and always.op.op == "move" and { { label = always.label, op = always.op, clears = true }, { label = "Make a new entry", set = { kind = read.kind } } } or nil }
end

-- "Jonas takes Theo to football every Tuesday", where he goes every Tuesday: whose job it is from now on.
local function whose_from_now(line, env)
    if not C.person_named(env.people, (line:match("^%a+") or ""):lower()) then return nil end
    local what, day = line:match("^(.-)%s+[eE]very%s+(%a+)$")
    if not what then what, day = line:match("^(.-)%s+[oO]n%s+(%a+s)$") end
    local on = what and (weekday_of(day) or weekday_of((day:gsub("s$", ""))))
    if not on then return nil end
    local there = K.move(what .. " from now on", env)
    if not there then
        there = this_once(what .. " on " .. day:gsub("s$", ""), env)
        local always = there and there.choices and there.choices[1]
        there = always and always.op and { kind = "move", title = there.title, says = there.says:gsub(",%s%a+ %d+ %a+[%s%d:]*", "", 1):gsub("only this time$", "from now on"), op = always.op } or nil
    end
    local op = there and there.op
    if op and op.op == "bins" then
        local bins = K.bin_day(C.parse("bins every " .. day:gsub("s$", ""), { today = env.today, people = env.people }), env)
        return bins and bins.there and there or nil
    end
    if not op or op.op ~= "move" or there.choices and #there.choices > 0 or not op.id then return nil end
    -- That very one, on this day of every week.
    if op.rule ~= "todo_due" and op.rule ~= "event_date" then return nil end
    local chore = op.rule == "todo_due"
    local row = A.entry(chore and "note" or "group", op.id, chore and "todo" or "event", env.tax)
    if row.meta.repeats ~= "weekly" then return nil end
    local since = row.meta.date
    if chore then since = FH.rules.todo_series(row.meta) end
    return since and D.weekday(since) == on and there or nil
end

-- "Climbing next week at 18:00": the one of that week, on its day.
local function that_week(line, env)
    local what, which, at = line:match("^(.-)%s+([tTnN]%a+%s+week)%s+at%s+(%d[%d:%.apm]*)$")
    which = which and which:lower() or nil
    if which ~= "this week" and which ~= "next week" then return nil end
    local time = C.parse("x at " .. at, { today = env.today, people = {}, kind = "event" }).time
    local monday = D.add(D.week_start(env.today), which == "next week" and 7 or 0)
    local there = nil
    for _, one in ipairs(time and K.series_named(what, C.all_mentioned(what, env.people), env, monday > env.today and monday or env.today) or {}) do
        for _, entry in ipairs(one.whole and one.rule == "event_date" and one.rows or {}) do
            if entry.round < D.add(monday, 7) then
                if there then return nil end
                there = entry
            end
        end
    end
    if not there or there.row.meta.time == time then return nil end
    local on, has = D.short(there.round, env.today), there.row.meta.time
    return { kind = "move", title = what, says = "Move " .. A.brief(there.row.name) .. ": " .. (has and on .. " " .. has .. " → " or "") .. on .. " " .. time .. ", only this time",
        op = { op = "move", rule = "event_date", id = there.row.id, only = there.round, date = there.round, time = time } }
end

local move = K.move
function K.move(text, env, day, office, this_week)
    local said = U.trim(tostring(text or "")):gsub("[%.!]+$", ""):gsub("\226\128\153", "'")
    if day or office or this_week or #said > 100 or said:find("[\n%?]") then return move(text, env, day, office, this_week) end
    local there = K.goes_on(said, env)
    if there then return there end
    there = without(said, env)
    if not there then there = that_week(said, env) end
    if there then return there end
    local line = whose_job(said, env)
    local other, plain = otherwise(said, env)
    for _, words in ipairs({ line or other or "", plain or "" }) do
        there = words ~= "" and move(words, env) or nil
        if not there and words ~= "" then there = this_day(words, env) end
        if there and (there.op or there.choices) then return there end
    end
    there = in_place_of(said, env) or move(text, env, day, office, this_week)
    if there then return there end
    local mine = by_me(said, env)
    if mine then
        there = K.move(mine, env)
        if there and there.op and there.op.op == "move" then return there end
    end
    there = on_days(said, env) or whose_from_now(said, env) or this_once(said, env)
    if there then return there end
    if not line and not other then there = this_day(said, env) end
    -- "Bins every Friday instead of Thursday": the bins that are there, and no second ones.
    local job, on, was = said:match("^(.-%s+[eE]very%s+(%a+))%s+instead%s+of%s+e?v?e?r?y?%s*(%a+)$")
    if not there and job and weekday_of(on) and weekday_of(was) then
        local read = C.parse(job, { today = env.today, people = env.people, me = env.me })
        local ask = read and read.repeats and K.preview(read, { text = job }, env)
        local change = ask and ask.choices and ask.choices[1]
        local to = change and change.op and tostring(change.label):match("^Change it (to .+)$")
        if to then there = { kind = "move", title = read.title, says = "Change " .. A.brief(read.title) .. " " .. to, op = change.op } end
    end
    return there
end

-- ---------------------------------------------------------------------------
-- Off, on a day on which there is none
-- ---------------------------------------------------------------------------

-- "No climbing Friday", and it is on Thursdays: which one is off is asked, and nothing is written.
local cancelled = K.cancelled
-- "No bins next week", and they go out on Thursday this once; "skip football next week", and it is off already; "skip
-- swimming tomorrow", and it is on Mondays.
local function not_then(text, env)
    local line = U.trim(tostring(text or "")):gsub("[%.!]+$", "")
    local lead, what = line:match("^(%a+)%s+(.+)$")
    if not lead then return nil end
    lead = lead:lower()
    -- ("Cancel judo tomorrow" may be a job: somebody has to ring them.)
    if lead ~= "no" and lead ~= "skip" then return nil end
    local bare, said = what:match("^(.-)%s+([tTnN]%a+)%s+week$")
    local which = nil
    if said then which = said:lower() end
    if which and which ~= "this" and which ~= "next" then return nil end
    if not which then
        if lead == "no" then return nil end
        line = "no " .. what
        local read = C.parse(line, { today = env.today, people = env.people, me = env.me })
        return read.date and K.cancelled(read, env, line) or nil
    end
    local words = K.off_words("no " .. bare, env.people)
    if not words or #words == 0 then return nil end
    local monday = D.add(D.week_start(env.today), which == "next" and 7 or 0)
    local from = monday < env.today and env.today or monday
    local named = C.all_mentioned(bare, env.people)
    local found, theirs = K.find(words, named, env, from, D.add(monday, 7), true, true)
    local only = theirs and #found == 1 and found[1].item.date and (found[1].item.repeats or "") == "" and found[1].item or nil
    -- The bins that were moved this once: that day goes, and those of the other weeks stay.
    if only and only.rule == "todo_due" and only.id and not only.done_on and (only.round_of or only.title:find("^Bins out")) then
        return { kind = "move", title = bare, says = "Skip " .. A.brief(only.title) .. ", " .. D.short(only.date, env.today) .. ", only this time", op = { op = "delete", carrier = "todo", id = only.id } }
    end
    if only then
        line = "no " .. bare .. " on " .. D.long(found[1].item.date):gsub("^%a+,?%s+", "")
        return K.cancelled(C.parse(line, { today = env.today, people = env.people, me = env.me }), env, line)
    end
    if #found > 0 then return nil end
    local gone = K.off_already({ kind = "todo", title = "no " .. bare, date = from }, env, D.diff(from, D.add(monday, 7)))
    return gone and { kind = "move", title = bare, says = A.brief(gone.row.name) .. " is off on " .. D.short(gone.date, env.today) .. " already.", op = { op = "keep_old", name = gone.row.name } } or nil
end
function K.cancelled(read, env, text)
    local out = cancelled(read, env, text)
    if out or not read.date or read.date < env.today or read.also or read.repeats or read.ends_on or read.more or read.kind ~= "todo" and read.kind ~= "event" then return out end
    local then_off = not_then(text, env)
    if then_off then return then_off end
    if not read.title:lower():find("^no%s") and not K.is_off_nothing(read, env) then return nil end
    local words = K.off_words(read.title, env.people)
    if not words or #words == 0 then return nil end
    local from = D.add(read.date, -6)
    if from < env.today then from = env.today end
    local found, theirs = K.find(words, C.all_mentioned(read.title, env.people), env, from, D.add(read.date, 7), true, true)
    if not theirs or #found == 0 or #found > 2 then return nil end
    local days, name = {}, found[1].item.title
    for _, one in ipairs(found) do
        if one.item.rule ~= "event_date" or (one.item.repeats or "") == "" or one.item.title:lower() ~= name:lower() then return nil end
        for _, item in ipairs(one.rounds) do days[#days + 1] = item end
    end
    -- The one before and the one after: the closer one first.
    table.sort(days, function(a, b)
        local x, y = math.abs(D.diff(read.date, a.date)), math.abs(D.diff(read.date, b.date))
        if x == y then return a.date < b.date end
        return x < y
    end)
    local choices = {}
    for i = 1, math.min(2, #days) do
        choices[i] = { label = "Skip it on " .. D.short(days[i].date, env.today), op = { op = "skip", rule = "event_date", id = days[i].id, date = days[i].date }, clears = true }
    end
    return { kind = "move", title = read.title, says = A.brief(name) .. " is not on " .. D.short(read.date, env.today) .. ". Which one is off?", choices = choices, asks = "Tap the one that is off:" }
end

-- ---------------------------------------------------------------------------
-- Rhythms
-- ---------------------------------------------------------------------------

local VERBS = { picks = "Pick", collects = "Collect", fetches = "Fetch", drops = "Drop", drives = "Drive", brings = "Bring", walks = "Walk", takes = "Take" }
-- "Theo to football every Tuesday Jonas", "Theo packed lunch every school day Mira": who stands at the end, behind the
-- rhythm or the hour, goes along or does it.
local VERB_BEFORE = { ["for"] = true, with = true, ["and"] = true, to = true, from = true, of = true, at = true, call = true, ring = true, visit = true, see = true, meet = true, help = true, ask = true, tell = true, remind = true }
local function at_the_end(read, line, opts)
    if read.kind ~= "event" and read.kind ~= "todo" or read.more or read.turns or not opts.people then return end
    local low = " " .. line:lower() .. " "
    -- "Bake with Lena every Sunday Mira": the job of both.
    local one, two = low:match("%swith%s+(%a+)%s+and%s+(%a+)%s")
    if not one then one = low:match("%swith%s+(%a+)%s") end
    local beside, third = one and C.person_named(opts.people, one), two and C.person_named(opts.people, two)
    if read.kind == "todo" and beside and not read.with and read.person_id and read.person_id ~= beside.id and #C.all_mentioned(read.title, { beside }) == 0 then
        read.with = FH.ui.first_name(beside.name) .. (third and third.id ~= read.person_id and ", " .. FH.ui.first_name(third.name) or "")
    end
    local before, last = read.title:match("^(.*%S)%s+(%a+)$")
    local p = last and C.person_named(opts.people, last:lower())
    -- "Homework with Theo and Lena every day 16:00 Mira" is all three.
    if read.with and p and read.kind == "event" and read.person_id and read.person_id ~= p.id and read.with ~= FH.rules.ALL_OF_US and tostring(read.with):find(FH.rules.TURNS, 1, true) ~= 1
        and #C.all_mentioned(read.with, { p }) == 0 and low:find("%s" .. last:lower() .. "%p*%s$") and not VERB_BEFORE[before:lower():match("(%S+)$")] then
        read.title, read.with = before, FH.ui.first_name(p.name) .. ", " .. read.with
        return
    end
    if read.with then return end
    if not p or not line:lower():find("%s" .. last:lower() .. "%p*$") or VERB_BEFORE[before:lower():match("(%S+)$")] then return end
    -- "Every Tuesday lunch with Jonas" has the name behind its own words.
    if (" " .. line:lower()):find(" " .. (before:match("(%S+)$") .. " " .. last):lower(), 1, true) then return end
    if read.kind == "event" and read.person_id and read.person_id ~= p.id then read.title, read.with = before, FH.ui.first_name(p.name)
        return
    end
    -- "Swimming kit Tuesday Theo" is about him, and whose job it is gets asked.
    local small = p.birthday and D.age_on(p.birthday, opts.today, false) < FH.hub.IS_GROWN and #C.all_mentioned(before, opts.people) == 0
    if not read.person_id and (read.kind == "event" or before:find("%s") and not small) then
        read.title, read.person_id, read.person_name = before, p.id, p.name
    end
end

local HALF_YEARS = { ["spring and autumn"] = "March", ["spring and fall"] = "March", ["autumn and spring"] = "March", ["fall and spring"] = "March", ["summer and winter"] = "June", ["winter and summer"] = "June" }
-- The day `n` of a month by its name, this year, or nil.
local function day_of(n, month, today)
    n = tonumber(n)
    local m, y = R.MONTHS[(month or ""):lower()], D.parse(today)
    local iso = m and n and D.fmt(y, m, n) or nil
    return iso and D.parse(iso) and iso or nil
end

-- "Mon to Thu", the weekdays from one to the other written out: "homework every monday, tuesday, wednesday and thursday".
-- nil without such days, or where the line says which week or how often.
local NAMES = { "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday" }
-- With `days` those are put there instead of "every …".
function C.every_day_of(line, days_instead)
    local low = " " .. line:lower() .. " "
    if not days_instead and low:find("%severy%s") or low:find("%sweek[%s,]") or low:find("%sfrom%s") or low:find("%suntil%s") or low:find("%d%d?%s+%a%a%a") and R.MONTHS[low:match("%d%d?%s+(%a+)")] then return nil end
    local from, to, one, two = low:find("%s(%a+)%s*%-%s*(%a+)[%s,]")
    if not from or not R.WEEKDAYS[one] or not R.WEEKDAYS[two] then from, to, one, two = low:find("%s(%a+)%s+to%s+(%a+)[%s,]") end
    if not from or not R.WEEKDAYS[one] or not R.WEEKDAYS[two] then return nil end
    local days, at, last = {}, (R.WEEKDAYS[one] - 1) % 7 + 1, (R.WEEKDAYS[two] - 1) % 7 + 1
    if at >= last then return nil end
    local text = "every weekday"
    if at ~= 1 or last ~= 5 then
        for i = at, last - 1 do days[#days + 1] = NAMES[i] end
        text = "every " .. table.concat(days, ", ") .. " and " .. NAMES[last]
    end
    if days_instead then text = days_instead end
    return U.trim((" " .. line .. " "):sub(1, from) .. text .. (" " .. line .. " "):sub(to))
end
-- "Gym mon to wed" may be every week: the line for that, and how the button for it is called. nil for a trip, a course, an
-- illness and visitors, who come once.
function K.for_every_week(read, env, text)
    if read.kind ~= "event" or read.week ~= "days" and (read.week ~= "weekdays" or read.time) or not read.date or not read.ends_on or read.repeats then return nil end
    if Y.absence(read.title, env.people, read.person_id, { ends_on = read.ends_on, with = read.with }) or Y.at_once(read.title) then return nil end
    local again = C.every_day_of(tostring(text or ""))
    return again, again and (read.week == "weekdays" and "Every weekday" or "Every " .. D.short(read.date):match("^%a+") .. " to " .. D.short(read.ends_on):match("^%a+"))
end
-- What nobody does for one week only.
local ROUTINE = { "homework", "school run", "dishes", "dishwasher", "washing up", "litter box", "packed lunch", "lunchbox", "lunch box", "practice", "practise", "pick up", "drop off", "vocabulary", "spelling" }
local function routine(line)
    local low = " " .. line:lower():gsub("[%-,]", " ") .. " "
    for _, word in ipairs({ "no", "off", "closed", "away", "without", "trip", "camp" }) do if low:find(" " .. word .. " ", 1, true) then return false end end
    for _, word in ipairs(ROUTINE) do if low:find(" " .. word .. " ", 1, true) then return true end end
    return false
end

-- "Empty the dishwasher weekdays Lena, weekends Jonas": two lines, or nil.
local function week_and_weekend(line, people)
    local job, one, two
    for _, form in ipairs({ "^(.-),?%s+[oO]?n?%s*[wW]eekdays%s+(%a+),?%s+[aA]?n?d?%s*[oO]?n?%s*[wW]eekends%s+(%a+)$", "^(.-),?%s+(%a+)%s+[oO]?n?%s*[wW]eekdays,?%s+[aA]?n?d?%s*(%a+)%s+[oO]?n?%s*[wW]eekends$" }) do
        if not job then job, one, two = line:match(form) end
    end
    if not job or not C.person_named(people, one:lower()) then
        one, job, two = line:match("^(%a+)%s+(%l.-)%s+on%s+weekdays,?%s+[aA]?n?d?%s*(%a+)%s+on%s+weekends$")
        if job then job = job:gsub("^does%s+the%s+", ""):gsub("^does%s+", "") end
    end
    if not job or not C.person_named(people, one:lower()) or not C.person_named(people, two:lower()) then return nil end
    return job .. " every weekday " .. one, job .. " every saturday and sunday " .. two
end

-- Days as people write them for a rota.
local function days_plainly(line, opts)
    -- "Since Monday 14 December", which was last week.
    line = line:gsub("(%s[%a]+%s+)(%a+)(%s+)(%d%d?)(%s+)(%a+)", function(lead, day, _, n, space, month)
        local word, iso = lead:lower():match("%a+"), day_of(n, month, opts.today)
        if word ~= "since" and word ~= "from" and word ~= "starting" or not iso or not weekday_of(day) then return nil end
        return iso < opts.today and D.diff(iso, opts.today) < 100 and D.weekday(iso) == weekday_of(day) and lead .. n .. space .. month or nil
    end)
    -- "Mon 4 to Fri 8 January": the month is said once.
    line = line:gsub("(%s%a+)(%s+)(%d%d?)(%s+to%s+)(%a+)(%s+)(%d%d?)(%s+)(%a+)", function(one, gap, n, to, two, space, m, blank, month)
        if not weekday_of(one:sub(2)) or not weekday_of(two) or not day_of(m, month, opts.today) or tonumber(n) >= tonumber(m) then return nil end
        return one .. gap .. n .. " " .. month .. to .. two .. space .. m .. blank .. month
    end)
    -- "Take the bins out Thursday evenings" is every Thursday.
    if not line:lower():find("every", 1, true) then
        line = line:gsub("^(.*%s)(%a+)%s+(%a+)s$", function(before, day, part)
            part = part:lower()
            return weekday_of(day) and #day > 3 and (part == "evening" or part == "morning" or part == "afternoon" or part == "night") and before:gsub("%s[oO]n%s$", " ") .. "every " .. day .. (part == "night" and " evening" or " " .. part) or nil
        end)
    end
    -- "Every spring and autumn"
    line = line:gsub("([eE]very)%s+(%a+%s+and%s+%a+)", function(every, two) local from = HALF_YEARS[two:lower():gsub("%s+", " ")] return from and every .. " 6 months from " .. from or nil end)
    -- "Feed Oskar every day, kids in turns", "the kids take turns with the dishwasher"
    local before, behind = line:match("^(.-),?%s+[kK]ids%s+in%s+turns$"), ""
    if not before then before = line:match("^(.-),?%s+[kK]ids%s+take%s+turns$") end
    if not before then behind = line:match("^[tT]he%s+[kK]ids%s+take%s+turns(%s.+)$") or line:match("^[kK]ids%s+take%s+turns(%s.+)$") or line:match("^[cC]hildren%s+take%s+turns(%s.+)$") or line:match("^[tT]he%s+[cC]hildren%s+take%s+turns(%s.+)$") end
    local kids = (before or behind) and C.children(opts) or {}
    if #kids > 1 then
        local names = {}
        for i, p in ipairs(kids) do names[i] = p.short or FH.ui.first_name(p.name) end
        local all = table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names]
        if before then line = before:gsub(",?%s+[tT]he$", "") .. ", " .. all .. " in turns" else line = all .. " take turns" .. behind end
    end
    return line
end

-- Other words for a rhythm: "alternate Mondays", "first and third Friday", "weekly, not in the holidays", "10 lessons from".
local function rhythm_plainly(line, opts)
    line = " " .. line .. " "
    local function on_weekday(before, word, day)
        return (weekday_of(day) or weekday_of((day:gsub("s$", "")))) and before .. word .. day:gsub("s$", "") or nil
    end
    line = line:gsub("%s[oO]n%s+([aA]lternate%s)", " %1"):gsub("%s[eE]very%s+([aA]lternate%s)", " %1")
    line = line:gsub("(%s)[aA]lternate%s+(%a+)", function(before, day)
        local low = day:lower()
        -- "Mira Jonas alternate weeks" take turns.
        if (low == "weeks" or low == "week") and #C.all_mentioned(line, opts.people or {}) > 1 then return nil end
        if low == "weeks" or low == "week" then return before .. "every other week" end
        return on_weekday(before, "every other ", day)
    end)
    if not line:lower():find("%severy%s") then
        line = line:gsub("(%s)([%a%d]+%s+and%s+[%a%d]+%s+)(%a+)", function(before, which, day)
            local one, two = which:lower():match("^(%S+)%s+and%s+(%S+)")
            local nth = { first = true, second = true, third = true, fourth = true, ["1st"] = true, ["2nd"] = true, ["3rd"] = true, ["4th"] = true }
            return nth[one] and nth[two] and on_weekday(before, "every " .. which, day) or nil
        end)
    end
    -- "Football Tue and Thu 16:00 for 8 weeks", "every Tue and Thu 16:00 10 times": all of its days, and none is an entry of its own.
    local lower = line:lower()
    if lower:find("%s%d%d?[:%.]%d%d%s") and (lower:find("%sfor%s+%w+%s+weeks%s") or lower:find("%sfor%s+%w+%s+months%s") or lower:find("%s%d+%s+times%s")) then
        line = line:gsub("(%s%a+),?%s+and(%s+%a+)", function(one, two) return weekday_of(one:sub(2)) and weekday_of(two:match("%a+")) and one .. two or nil end)
        local first = not lower:find("%severy%s") and not lower:find("%seach%s") and not lower:find("%saway%s") and not lower:find("%sdays%s")
        if first then
            line = line:gsub("%s(%a+)", function(word)
                if not first or not weekday_of(word) then return nil end
                first = false
                return " every " .. word
            end)
        end
    end
    local before, behind = line:match("^(.-),?%s+[wW]eekly,?%s+not%s+[id][nu]r?i?n?g?%s+the%s+holidays(.*)$")
    if not before then before, behind = line:match("^(.-),?%s+[wW]eekly,?%s+not%s+[id][nu]r?i?n?g?%s+the%s+school%s+holidays(.*)$") end
    if before then line = before .. " every week except school holidays" .. behind end
    -- "Piano Lena Tue 16:00 10 lessons from 12 January"
    local low = line:lower()
    if low:find("%s%d%d?%s+lessons%s") or low:find("%s%d%d?%s+sessions%s") or low:find("%s%d%d?%s+classes%s") then
        local days, has = 0, low:find("%severy%s") or low:find("%sweekly%s")
        for word in low:gmatch("%a+") do if weekday_of(word) then days = days + 1 end end
        if has or days == 1 then
            line = line:gsub("(%s%d%d?%s+)[lL]essons(%s)", "%1times%2"):gsub("(%s%d%d?%s+)[sS]essions(%s)", "%1times%2"):gsub("(%s%d%d?%s+)[cC]lasses(%s)", "%1times%2")
            if not has then line = line:gsub("(%s)(%a+)(%s)", function(left, day, right) return weekday_of(day) and left .. "every " .. day .. right or nil end) end
        end
    end
    -- "Bathroom rota: Mira Jonas Lena each week"
    local job, names, rest = line:match("^%s*(.-%s[rR]ota):?%s+(.-)%s+([eE][av][ce][hr]y?%s.-)%s*$")
    if job then
        local all, words = C.all_mentioned(names, opts.people or {}), 0
        for word in names:gsub("[,&]", " "):gmatch("%a+") do if word:lower() ~= "and" then words = words + 1 end end
        if #all > 1 and #all == words then
            local said = {}
            for word in names:gsub("[,&]", " "):gmatch("%a+") do if word:lower() ~= "and" then said[#said + 1] = word end end
            line = job .. " " .. rest .. " " .. table.concat(said, ", ", 1, #said - 1) .. " and " .. said[#said] .. " take turns"
        end
    end
    return U.trim(line)
end

-- "Vacuum Mira and Jonas every Saturday": both do it, for nobody vacuums a person. As it is read with the names behind the
-- day, { text, names }; nil where they may be what it is about ("Bath Lena and Theo").
local HOUSEHOLD = {}
for word in ("vacuum hoover tidy clean mop sweep dust wipe dishes dishwasher laundry washing ironing iron cook cooking bins bedding polish shopping groceries rake mow weed gardening lawn scrub empty litter rubbish recycling bathroom kitchen plants compost"):gmatch("%a+") do HOUSEHOLD[word] = true end
local function both_do_it(line, people)
    local low = line:lower()
    if low:find("turns", 1, true) or low:find("%swith%s") or low:find("%sfor%s") then return nil end
    local before, one, two, behind = line:match("^(.-)%s+(%a+)%s+and%s+(%a+)%s+(every%s.+)$")
    if not before then before, one, two, behind = line:match("^(.-)%s+(%a+)%s+and%s+(%a+)%s+(each%s.+)$") end
    local home = false
    for word in (before or ""):lower():gmatch("%a+") do home = home or HOUSEHOLD[word] or false end
    if not home or not C.person_named(people, one:lower()) or not C.person_named(people, two:lower()) then return nil end
    return before .. " " .. behind .. " " .. one .. " and " .. two
end
-- Two names and a chore that comes back: whether they take turns is not said.
function K.both_or_turns(read, args)
    if read.kind ~= "todo" or not read.repeats or not read.person_id or not read.with or read.with == FH.rules.ALL_OF_US or read.more or (args.touched or "") ~= "" or tostring(args.day or "") ~= "" then return nil end
    local line = U.trim(tostring(args.text or ""))
    if line:lower():find("turn", 1, true) or tostring(read.with):find(FH.rules.TURNS, 1, true) == 1 or tostring(read.with):find(",", 1, true) or line:lower():find("%swith%s") or not line:lower():find("%a%s+and%s+%a") then return nil end
    return { text = "Both of them, each time?", choices = { { label = "In turns", op = { op = "capture", text = (line:gsub("[%.!]+$", "")) .. " in turns" }, clears = true },
        -- One entry and one tick for each: who has not done it yet is seen.
        { label = "Each their own", op = { op = "capture", text = (line:gsub("[%.!]+$", "")) .. ", each their own" }, clears = true } } }
end

-- "Early shift Monday to Friday from 11 January": the line without its start, and the start.
local function week_from(line, opts)
    local low = line:lower()
    local one, two = low:match("%s(%a+)%s+to%s+(%a+)")
    if not one or not weekday_of(one) or not weekday_of(two) then one, two = low:match("%s(%a+)%s*%-%s*(%a+)") end
    if not one or not weekday_of(one) or not weekday_of(two) then return nil end
    local from, to, n, month = low:find("%sfrom%s+(%d%d?)%s+(%a+)")
    if not from then from, to, n, month = low:find("%sstarting%s+(%d%d?)%s+(%a+)") end
    local iso = from and day_of(n, month, opts.today)
    if not iso then return nil end
    -- What began long ago is that of next year, and so is any that does not come again.
    if D.diff(iso, opts.today) > (low:find("every", 1, true) and 60 or 0) then
        local y, m, d = D.parse(iso)
        iso = D.fmt(y + 1, m, d)
    end
    return line:sub(1, from - 1) .. line:sub(to + 1), iso
end

local parse = C.parse
C.parse = function(text, opts)
    if type(text) ~= "string" then return parse(text, opts) end
    local short, start = nil, nil
    if D.parse(opts.today) then
        text = days_plainly(text, opts)
        if not opts.day and not opts.photos and (not opts.kind or opts.kind == "todo" or opts.kind == "event") then
            text = rhythm_plainly(text, opts)
            text = both_do_it(text, opts.people or {}) or text
            local all_week = routine(text) and C.every_day_of(text)
            if all_week then text = all_week end
            local on_weekdays, on_weekends = week_and_weekend(text, opts.people or {})
            if on_weekdays and not opts.single then
                local read = parse(on_weekdays, opts)
                read.more = { on_weekends }
                return read
            end
        end
        short, start = week_from(text, opts)
    end
    if start then
        local days = parse(short, opts)
        local length = days and days.kind == "event" and D.parse(days.ends_on) and D.diff(days.date, days.ends_on) or 0
        if length > 0 and length < 7 then
            local on = start
            while D.weekday(on) ~= D.weekday(days.date) do on = D.add(on, 1) end
            -- A rhythm that began last week goes on in its own weeks.
            if days.repeats and on < opts.today then on = D.next_repeat(on, days.repeats, D.add(opts.today, -length)) or on end
            days.date, days.ends_on, days.week = on, D.add(on, length), nil
            return days
        end
    end
    local line = text:gsub("(%s)[oO]nce%s+a%s+quarter", "%1every quarter")
    -- "Football Tue and Thu 16:00 from March to June" is every Tuesday and Thursday.
    local a, b = line:lower():match("%sfrom%s+(%a+)%s+to%s+(%a+)")
    if not a then a, b = line:lower():match("%sfrom%s+(%a+)%s+until%s+(%a+)") end
    if a and R.MONTHS[a] and R.MONTHS[b] and not line:lower():find("every", 1, true) then
        local before, one, two, behind = line:match("^(.-%s)(%a+)%s+and%s+(%a+)(.*)$")
        if one and R.WEEKDAYS[one:lower()] and R.WEEKDAYS[two:lower()] then line = before .. "every " .. one .. " and " .. two .. behind end
    end
    -- "Jonas Lena alternate" are two.
    local x, y = line:match("%s(%a+)%s+(%a+)%s+alternate$")
    if x and C.person_named(opts.people or {}, x:lower()) and C.person_named(opts.people or {}, y:lower()) then line = line:gsub("%s%a+%s+%a+%s+alternate$", "") .. " " .. x .. " and " .. y .. " take turns" end
    local read = parse(line, opts)
    if read then at_the_end(read, line, opts) end
    -- "Weekend at Helga" is no weekend of hers.
    if read and read.kind == "event" and read.ends_on and read.person_id and not read.with then
        local host = read.title:match("^[wW]eekend%s+at%s+(%a+)$")
        local p = host and C.person_named(opts.people or {}, host:lower())
        if p and p.id == read.person_id then read.person_id, read.person_name, read.with = nil, nil, FH.rules.ALL_OF_US end
    end
    if not read or opts.kind or read.kind ~= "event" or not read.repeats then return read end
    -- "Reading practice every day" is to do, and so it is "from 28 December". So is lunch money.
    if not (read.time or read.with or read.ends_on or read.more or read.items) then
        local bare = (" " .. line):gsub("%s[fF]rom%s+%d%d?%s+%a+", ""):gsub("%s[sS]tarting%s+%d%d?%s+%a+", ""):gsub("%s[fF]rom%s+%d%d%d%d%-%d%d%-%d%d", "")
        local job = read.title:lower():find("%smoney$") or bare ~= " " .. line and not bare:find("%s%-%s") and not bare:find("%sto%s+%d") and parse(U.trim(bare), opts).kind == "todo"
        if job then
            local again = {}
            for k, v in pairs(opts) do again[k] = v end
            again.kind = "todo"
            return parse(line, again)
        end
    end
    -- "Helga picks up Theo every Wednesday" is his pick-up, and hers until somebody else does it once.
    local who, verb, rest = read.title:match("^(%S+)%s+(%a+)%s+(.+)$")
    local by = who and read.person_id and C.person_named(opts.people or {}, who:lower())
    if by and by.id ~= read.person_id and VERBS[verb:lower()] and #C.all_mentioned(tostring(read.with), opts.people) == 1 and C.all_mentioned(tostring(read.with), opts.people)[1].id == by.id then
        for _, p in ipairs(C.all_mentioned(rest, opts.people)) do
            local name = FH.ui.first_name(p.name)
            rest = U.trim(((" " .. rest .. " "):gsub("(%s)" .. name:lower():gsub("%p", "%%%0") .. "(%s)", function(left, right) return left .. name .. right end)))
        end
        read.title = (VERBS[verb:lower()] .. " " .. rest):gsub("^Pick%s+(%S+)%s+up$", "Pick up %1")
    end
    return read
end

-- ---------------------------------------------------------------------------
-- One of its two weekdays is there already
-- ---------------------------------------------------------------------------

-- "Climbing every Tuesday and Thursday", and Lena goes on Thursdays: the days that are new, and the entry that is there.
local function half_there(read, args, env, made)
    if read.kind ~= "event" and read.kind ~= "todo" or not read.also or read.repeats ~= "weekly" or not read.date or read.more or #(read.title or "") < 3 then return nil end
    if tostring(args.touched or ""):find("date", 1, true) then return nil end
    local days, new, old = { read.date, unpack(read.also) }, {}, nil
    local all = K.series_named(read.title, read.person_id and { { id = read.person_id, name = read.person_name or "" } } or {}, env, env.today)
    local there = {}
    for _, one in ipairs(all) do
        for _, at in ipairs(one.whole and one.title:lower() == read.title:lower() and one.rows or {}) do
            if not U.contains(made or {}, at.row.id) and at.row.meta.repeats == "weekly" and (not read.time or not at.row.meta.time or read.time == at.row.meta.time) then
                if old and old ~= one then return nil end
                old, there[D.weekday(at.begins)] = one, at
            end
        end
    end
    if not old then return nil end
    local on = nil
    for _, iso in ipairs(days) do if there[D.weekday(iso)] then on = on or there[D.weekday(iso)] else new[#new + 1] = iso end end
    return on and { one = old, at = on, new = new } or nil
end

-- "Bedding every other Tuesday": of two Tuesdays only she knows which one.
local function other_week(read, args, env)
    if read.repeats ~= "biweekly" or read.kind ~= "todo" and read.kind ~= "event" or not read.date or read.also or read.more or read.ends_on or read.turns or tostring(args.touched or ""):find("date", 1, true) then return nil end
    local line = " " .. tostring(args.text or ""):lower() .. " "
    local rest, n = line, 0
    for _, words in ipairs({ "%s+every%s+other%s+%a+day", "%s+every%s+second%s+%a+day", "%s+every%s+2nd%s+%a+day", "%s+every%s+2%s+weeks%s+on%s+%a+day", "%s+every%s+two%s+weeks%s+on%s+%a+day", "%s+on%s+%a+day%s+every%s+2%s+weeks", "%s+on%s+%a+day%s+every%s+two%s+weeks", "%s+every%s+other%s+week%s+on%s+%a+day" }) do
        if n == 0 then rest, n = line:gsub(words, " ", 1) end
    end
    if n == 0 or rest:find("%sfrom%s") or rest:find("%sstart") or C.parse((rest:gsub("%d%d?[:%.]%d%d", "")), { today = env.today, people = env.people }).date then return nil end
    local nxt = D.add(read.date, 7)
    return { text = "Is it the other week?", choices = { { label = "Start " .. D.short(nxt, env.today), set = { date = nxt } } } }
end

local preview = K.preview
-- "Italy 14 to 24 May": whether all of them go is not said, and what repeats then waits for the answer.
local function all_away(read, args)
    if read.kind ~= "event" or not read.ends_on or read.ends_on == read.date or read.time or read.person_id or read.with or read.repeats or read.also or read.more or tostring(args.touched or ""):find("person_id", 1, true) then return nil end
    if not Y.just_a_place(read.title) then return nil end
    return { text = "Are you all away then?", choices = { { label = "Yes, all of us", set = { person_id = "all" } } } }
end

-- "Skip mop the floor": which one is not said, and the next is meant.
local function skip_by_name(args, env)
    local line = U.trim(tostring(args.text or "")):gsub("[%.!]+$", "")
    local what = (args.touched or "") == "" and (line:match("^[sS]kip%s+(.+)$") or line:match("^[cC]ancel%s+(.+)$") or line:match("^[nN]o%s+(.+)$")) or nil
    if not what or #what < 4 then return nil end
    what = what:gsub("%s+[tT]oday$", ""):gsub("^[tT]he%s+", "")
    local all = K.series_named(what, C.all_mentioned(what, env.people), env, env.today)
    local one = #all == 1 and all[1].whole and #all[1].rows == 1 and all[1] or nil
    if not one or one.rule ~= "todo_due" then return nil end
    local at = one.rows[1]
    return { text = "It is a chore that comes back.", choices = { { label = "Skip " .. A.brief(at.row.name) .. " on " .. D.short(at.round, env.today), op = { op = "skip", rule = "todo_due", id = at.row.id, date = at.round }, clears = true } } }
end

function K.preview(read, args, env)
    local asks = read and not read.op and all_away(read, args)
    if asks then return asks end
    local next_one = read and not read.op and skip_by_name(args, env)
    if next_one then return next_one end
    local both = read and not read.op and K.both_or_turns(read, args)
    if both then return both end
    local half = read and not read.op and half_there(read, args, env)
    if not half then return preview(read, args, env) or read and not read.op and other_week(read, args, env) or nil end
    local meta, on = half.at.row.meta, D.long(half.at.begins):match("^%a+")
    local choices = {}
    if #half.new == 1 then
        local owner = FH.hub.person_in(env, half.one.owner)
        choices[1] = { label = "Add only " .. D.long(half.new[1]):match("^%a+") .. (owner and " for " .. owner.short or ""), clears = true,
            op = { op = "capture", text = args.text, kind = read.kind, touched = "kind date repeats time person_id", date = half.new[1], repeats = "weekly", time = read.time or meta.time or "", time_to = read.time_to or not read.time and meta.time_to or nil,
                person_id = owner and tostring(owner.id) or nil, until_day = read.until_day } }
    end
    choices[#choices + 1] = { label = "Don't add it again", op = { op = "keep_old", name = half.one.title }, clears = true }
    return { text = "“" .. A.brief(half.one.title) .. "” is there already, every " .. on .. (meta.time and " at " .. meta.time or "") .. ".", choices = choices }
end

local saved = K.saved
function K.saved(read, args, env, id)
    local out, asks = saved(read, args, env, id), all_away(read, args)
    local again, days = K.for_every_week(read, env, args.text)
    if again and not (out and out.offer) and not tostring(args.touched or ""):find("repeats", 1, true) then
        return { text = (out and out.text or "") .. " It is there once.", double = out and out.double or nil, offer = { label = days, op = K.instead("event", id, { op = "capture", text = again, kind = "event", touched = "kind" }) } }
    end
    if not asks or out and out.offer then return out end
    return { text = (out and out.text or "") .. " " .. asks.text, double = out and out.double or nil, offer = { label = "Yes, all of us", op = { op = "move", rule = "event_date", id = id, person_id = "all" } } }
end

-- Where she was faster than the question: the new ones can go, all at once.
function K.half_saved(read, args, env, made)
    local half = half_there(read, args, env, made)
    if not half then return nil end
    return { text = " “" .. A.brief(half.one.title) .. "” was there every " .. D.long(half.at.begins):match("^%a+") .. " already, so now it is there twice.", double = true,
        offer = { label = "Remove the new ones", op = { op = "remove_days", carrier = read.kind, id = made[1], also = { unpack(made, 2) } } } }
end
