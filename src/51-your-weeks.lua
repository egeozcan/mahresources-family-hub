-- Odd and even weeks ("paper bin every Tuesday in odd weeks", "Jonas odd weeks, Mira even weeks"), turns that are set up in
-- the panel of something with several weekdays, and "stop judo now". K, C and A are wrapped here once more.

local C, K, A, D, R, U = FH.capture, FH.asks, FH.actions, FH.dates, FH.when, FH.util
local TURNS = FH.rules.TURNS

local function in_turns(with) return type(with) == "string" and with:sub(1, #TURNS) == TURNS end
local function opts_of(env) return { today = env.today, people = env.people, me = env.me } end

-- The number of a week as it is printed in calendars: the one of its Thursday.
function D.week_number(iso)
    local thursday = D.add(D.week_start(iso), 3)
    return math.floor(D.diff(thursday:sub(1, 4) .. "-01-01", thursday) / 7) + 1
end

-- The first day of that weekday from which every second week has the parity: after a week 53 comes week 1, and both are odd.
local function in_weeks(iso, odd)
    local function fits(day) return (D.week_number(day) % 2 == 1) == odd end
    for i = 0, 6 do
        local day = D.add(iso, 7 * i)
        if fits(day) and fits(D.add(day, 14)) and fits(D.add(day, 28)) then return day end
    end
    return iso
end

local WEEKS = { "^(.-),?%s+[iI]n%s+(%a+)%s+[wW]eeks%s*(.-)$", "^(.-),?%s+[oO]n%s+(%a+)%s+[wW]eeks%s*(.-)$", "^(.-),?%s+[eE]very%s+(%a+)%s+[wW]eek%s*(.-)$", "^(.-),?%s+(%a+)%s+[wW]eeks%s+[oO]nly%s*(.-)$", "^(.-),?%s+(%a+)%s+[wW]eeks%s*(.-)$" }
local function parity(word)
    word = tostring(word):lower()
    if word == "odd" or word == "uneven" then return true elseif word == "even" then return false end
    return nil
end
local function is_parity(word) return parity(word) ~= nil end

local parse = C.parse
-- "Bathroom every Saturday, Lena odd weeks, Mira even weeks": the two take turns, and whose the first one is says the week.
local function one_each(text, opts)
    local plain = text:gsub("(%a)%s+[iIoO]n%s+(%a+%s+[wW]eeks)", "%1 %2"):gsub("([wW]eeks),?%s+and%s+", "%1, ")
    local head, one, first, two, second = plain:match("^(.-)[,:]?%s+(%a+)%s+(%a+)%s+[wW]eeks,?%s+(%a+)%s+(%a+)%s+[wW]eeks[%.!]?$")
    if not head or not is_parity(first) or not is_parity(second) or parity(first) == parity(second) then return nil end
    if not C.person_named(opts.people, one:lower()) or not C.person_named(opts.people, two:lower()) then return nil end
    local read = parse(head, opts)
    if not read or read.kind ~= "todo" and read.kind ~= "event" or not read.date or read.with then return nil end
    local days = read.repeats == "daily" or read.repeats == "weekdays" or read.also
    if not days and read.repeats ~= "weekly" then return nil end
    -- (Of what comes every day it is this week that says who begins.)
    local odd = D.week_number(D.add(read.date, 28)) % 2 == 1
    if odd ~= parity(first) then one, two = FH.util.swap(one, two) end
    return parse(head .. " " .. one .. " and " .. two .. " take turns" .. (days and ", a week each" or ""), opts)
end

local function by_weeks(text, opts)
    for _, form in ipairs(WEEKS) do
        local head, word, rest = text:match(form)
        if head and is_parity(word) then
            local read = parse(U.trim(head .. " " .. rest), opts)
            if not read or read.kind ~= "todo" and read.kind ~= "event" or read.repeats and read.repeats ~= "weekly" and read.repeats ~= "biweekly" then return nil end
            read.repeats, read.unsure = "biweekly", nil
            local was = read.date or opts.today
            read.date = in_weeks(was, parity(word))
            if D.parse(read.ends_on) then read.ends_on = D.add(read.ends_on, D.diff(was, read.date)) end
            if type(read.also) == "table" then
                local first = read.date
                for i, iso in ipairs(read.also) do
                    read.also[i] = in_weeks(iso, parity(word))
                    if read.also[i] < first then read.also[i], first = first, read.also[i] end
                end
                read.date = first
            end
            return read
        end
    end
    return nil
end

-- "In turns by week" is a week each, and "Jonas cooks one week, Mira the next" is every week.
local function week_about(text, opts)
    local head = text:match("^(.-),?%s+[bB]y%s+[wW]eek[%.!]?$") or text:match("^(.-),?%s+[wW]eek%s+by%s+[wW]eek[%.!]?$")
    local read = head and parse(head, opts) or nil
    if read and read.kind == "todo" and read.repeats and read.with and read.person_id then
        return parse(head .. (in_turns(read.with) and "" or " take turns") .. ", a week each", opts)
    end
    local one, does, two = text:match("^(%a+)%s+(%a.-),?%s+[oO]ne%s+[wW]eek,?%s+(%a+)%s+[tT]he%s+[nNoO][%a]+%s*[wW]?[eE]?[eE]?[kK]?[%.!]?$")
    if not one or not C.person_named(opts.people, one:lower()) or not C.person_named(opts.people, two:lower()) then return nil end
    local verb, rest = does:match("^(%a+)(.*)$")
    does = (K.plain_verb(verb:lower()) or verb) .. rest
    local each = parse(does .. " every week, " .. one .. " and " .. two .. " take turns", opts)
    return each.repeats and in_turns(each.with) and each or nil
end

-- "Table setting Lena on Mondays, Theo on Thursdays": who stands behind the day does it, however young.
local function theirs(read, opts)
    if type(read) ~= "table" or type(read.more) ~= "table" or read.kind ~= "todo" or not read.person_id then return read end
    for i, line in ipairs(read.more) do
        local what, who = tostring(line):match("^(.-)%s+(%a+)$")
        local p = who and C.person_named(opts.people, who:lower())
        local other = p and parse(line, opts) or nil
        if other and other.kind == "todo" and not other.person_id then
            local hers = parse(who .. ": " .. what, opts)
            if hers.person_id == p.id and hers.title:lower() == tostring(read.title):lower() then read.more[i] = who .. ": " .. what end
        end
    end
    return read
end

-- "Feed Oskar every morning and every evening": one for each, with its own tick. ("Every noon" reads as "every evening" does.)
local TIMES = { morning = "morning", noon = "noon", lunchtime = "noon", midday = "noon", evening = "evening", night = "night" }
local function each_time(text, opts)
    local at, stop, said = text:lower():find("(every%s+%a+,%s*every%s+%a+%s+and%s+every%s+%a+)")
    if not at then at, stop, said = text:lower():find("(every%s+%a+%s+and%s+every%s+%a+)") end
    local lines = {}
    for part in (said or ""):gmatch("every%s+(%a+)") do if TIMES[part] then lines[#lines + 1] = text:sub(1, at - 1) .. "every " .. part .. text:sub(stop + 1) end end
    if #lines > 1 then
        local read = C.parse(lines[1], opts)
        if read.kind ~= "todo" or read.more then return nil end
        if not opts.single then read.more = { unpack(lines, 2) } end
        return read
    end
    local before, part, after = text:match("^(.-[eE]very%s+)(%a+)(.*)$")
    if not part or TIMES[part:lower()] ~= "noon" then return nil end
    local read = parse(before .. "evening" .. after, opts)
    if not read.repeats or not read.title:find("(evening)", 1, true) then return nil end
    read.title = read.title:gsub("%(evening%)", "(noon)")
    return read
end

function C.parse(text, opts)
    local said = type(text) == "string" and text or ""
    if opts and opts.today and opts.people and (not opts.kind or opts.kind == "todo") and #said < 150 and not said:find("\n") and said:lower():find("every%s+%a") then
        local each = each_time(said, opts)
        if each then return each end
    end
    if not opts or not opts.today or not opts.people or opts.kind or said:find("\n") then return parse(text, opts) end
    if said:lower():find("%sweek") then return one_each(said, opts) or by_weeks(said, opts) or week_about(said, opts) or theirs(parse(text, opts), opts) end
    return theirs(parse(text, opts), opts)
end

-- ---------------------------------------------------------------------------
-- "Take turns from now on", behind the row of Tuesday's judo, which is on Thursday too
-- ---------------------------------------------------------------------------

-- Each weekday to whoever has it when they go on from one day to the next (A.turn_days).
A.op("each_turn", function(args, env)
    local ops, name, from = {}, nil, nil
    for i, one in ipairs(type(args.ops) == "table" and args.ops or {}) do
        if i > 7 or type(one) ~= "table" or one.op ~= "move" then A.fail("That cannot be done from here.") end
        if not from or tostring(one.only) < from then from = A.need_date(one.only) end
        local fine, out = pcall(A.OPS.move, one, env)
        if fine then
            A.join_undo(ops, out.undo)
            name = name or out.message:match("^(.-): ")
        elseif type(out) ~= "table" or not tostring(out.user):find("^Nothing to change yet") then error(out, 0) end
    end
    if #ops == 0 then A.fail("Nothing to change yet. Reload the page.") end
    return { message = (name or "Done") .. ": in turns from " .. D.short(from, env.today) .. " on, " .. A.text(args.said, 200) .. ".", undo = { op = "undo_all", ops = ops } }
end)

-- What is offered after one weekday was given turns: the others by the day, before "Thursday as well", which gives each
-- of them both days of a week.
local function by_the_day(rule, args, offer, env)
    local names, others = {}, {}
    for _, choice in ipairs(offer and (offer.choices or { offer }) or {}) do
        local op = type(choice.op) == "table" and choice.op or {}
        if op.op == "move" and op.id ~= args.id and D.parse(op.only) and in_turns(op.with) and op.span == "every" then others[#others + 1], names[#names + 1] = op, D.long(op.only):match("^%S+") end
    end
    local on = D.parse(args.only) and args.only or nil
    if #others == 0 or not on then return nil end
    local days, chore = { on }, rule.id == "todo_due"
    for _, op in ipairs(others) do if D.diff(on, op.only) < 7 and D.diff(op.only, on) < 7 then days[#days + 1] = op.only end end
    if #days ~= #others + 1 then return nil end
    -- The one she looks at is the first of them, whatever weekday that is.
    for i = 2, #days do if days[i] < on then days[i] = D.add(days[i], 7) end end
    local turn = A.turn_days({ kind = rule.carrier, repeats = "weekly", with = others[1].with, person_id = chore and FH.ui.positive_int(others[1].person_id) or nil }, days, env)
    if not turn then return nil end
    local ops = {}
    for i, iso in ipairs(days) do
        local one = i == 1 and { op = "move", rule = rule.id, id = args.id } or { op = "move", rule = rule.id, id = others[i - 1].id }
        one.only, one.span, one.with, one.person_id = iso, "every", turn[iso].with or "", chore and tostring(turn[iso].person_id) or nil
        ops[i] = one
    end
    table.sort(names)
    return { label = FH.shopping.names(names) .. " as well, taking turns each time", op = { op = "each_turn", ops = ops, said = turn.said } }
end

-- What was changed "from now on" can go back for two months, from its own panel: { id, date, text, undo }, the newest first.
local CHANGED, KEPT = "changed:series", 30
function A.changed(env)
    if not env.changed then
        local kept = mah.kv and mah.kv.get(CHANGED) or nil
        env.changed = {}
        for _, one in ipairs(type(kept) == "table" and kept or {}) do
            if type(one) == "table" and type(one.undo) == "table" and D.parse(one.date) and D.diff(one.date, env.today) <= 60 then env.changed[#env.changed + 1] = one end
        end
    end
    return env.changed
end
local function remember_changed(id, text, undo, env)
    local list = { { id = FH.ui.int(id), date = env.today, text = text, undo = undo, key = A.version() } }
    for _, one in ipairs(A.changed(env)) do if #list < KEPT and one.id ~= list[1].id then list[#list + 1] = one end end
    env.changed = list
    mah.kv.set(CHANGED, list)
end
-- Only as a whole: when something of it was changed since, nothing is touched.
A.op("back_to_before", function(args, env)
    for i, one in ipairs(A.changed(env)) do
        if one.key == args.key then
            local ops = one.undo.op == "undo_all" and one.undo.ops or { one.undo }
            for _, op in ipairs(ops) do
                if op.op ~= "restore" and op.op ~= "remove" then A.fail("That cannot be done from here.") end
                local fine, row = pcall(A.entry, op.kind or (op.carrier == "event" and "group" or "note"), op.id, op.carrier, env.tax)
                if not fine or op.op == "restore" and not A.unchanged(row, op) then A.fail("It was changed again since then. Change it in its panel.") end
            end
            A.OPS[one.undo.op](one.undo, env)
            table.remove(env.changed, i)
            if #env.changed > 0 then mah.kv.set(CHANGED, env.changed) else mah.kv.delete(CHANGED) end
            return { message = A.brief(one.text:match("^(.-): ") or one.text) .. ": as it was before." }
        end
    end
    A.fail("That is back already, or it was too long ago. Reload the page.")
end)
function A.changed_html(item, env)
    if not env.can_write or item.carrier ~= "event" or not item.repeats then return "" end
    for _, one in ipairs(A.changed(env)) do
        local its = one.id == FH.ui.int(item.id)
        for _, op in ipairs(one.undo.ops or {}) do if op.op == "restore" and FH.ui.int(op.id) == FH.ui.int(item.id) then its = true end end
        if its then
            return '<p class="fh-muted fh-pop__last">Changed on ' .. U.esc(D.short(one.date, env.today)) .. ": " .. U.esc((one.text:match("^.-: (.+)$") or one.text):gsub("%. [^%.:]+: ", ", ")) .. ".</p>"
                .. FH.ui.action("Back to how it was", { op = "back_to_before", key = one.key }, { name = item.title })
        end
    end
    return ""
end

-- Another place or another name for one time only: "climbing is at the Boulder Barn this Friday".
local function elsewhere(args, env)
    if args.rule ~= "event_date" or args.span ~= "once" or args.day or not D.parse(args.only) or args.name == nil and args.location == nil then return nil end
    local row = A.entry("group", args.id, "event", env.tax)
    if not FH.rules.event_repeats(row.meta) then return nil end
    local name, place = args.name ~= nil and A.text(args.name) or row.name, args.location ~= nil and A.text(args.location, 200) or row.meta.location or ""
    if name == "" then A.fail("It needs a name.") end
    args.name, args.location = nil, nil
    if name == row.name and place == (row.meta.location or "") then return nil end
    return { name = name, place = place, was = row.name }
end

local move = A.OPS.move
local function moved_there(args, env)
    local there, more = elsewhere(args, env), env.details
    -- What a letter says of this one besides (A.this_time).
    if more then
        there = there or {}
        there.place, there.said, there.text = more.place or there.place, more.said, more.text
    end
    if not there then return move(args, env) end
    env.once_there = there
    local fine, out = pcall(move, args, env)
    env.once_there = nil
    if not fine then error(out, 0) end
    local said = (there.name ~= there.was and " It is “" .. A.brief(there.name) .. "” then." or "") .. ((there.place or "") ~= "" and " At " .. there.place .. "." or "") .. (there.text and " The rest stands with it." or "")
    out.message = out.message .. said
    return out
end
A.OPS.move = function(args, env)
    local lasting = (args.span == "every" or args.span == "all") and args.rule == "event_date" and args.repeats_until == nil and args.id
    local rule, given = FH.rules.get(args.rule), in_turns(args.with) and args.span == "every" and args.also == nil and not env.each_turn
    local asked = given and { id = args.id, only = D.parse(args.only) and args.only or D.parse(args.first_on) and args.first_on or nil }
    local out = moved_there(args, env)
    if lasting and type(out) == "table" and out.undo then
        local kept = true
        for _, op in ipairs(out.undo.op == "undo_all" and out.undo.ops or { out.undo }) do if op.op ~= "restore" and op.op ~= "remove" then kept = false end end
        if kept then remember_changed(lasting, (out.message:match("^(.-), from now on") or out.message:match("^(.-)%.%s") or out.message:gsub("%.$", "")), out.undo, env) end
    end
    if asked and rule and type(out) == "table" and out.offer then
        local each = by_the_day(rule, asked, out.offer, env)
        if each then
            local choices = { each }
            for _, choice in ipairs(out.offer.choices or { out.offer }) do
                if type(choice.op) == "table" and in_turns(choice.op.with) then choice.label = choice.label .. ", a week each" end
                choices[#choices + 1] = choice
            end
            out.offer = { choices = choices }
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- What a line says of what is there
-- ---------------------------------------------------------------------------

-- "Stop judo now" is "no more judo"; "no more babysitter on Fridays", who comes on Fridays only, is that as well, and of
-- more weekdays it is that one which stops.
local move_said = K.move
local function none_of_it(name, day, env)
    local text = "no more " .. name
    local there = move_said(text, env) or K.cancelled(C.parse(text, opts_of(env)), env, text)
    local op = there and there.op
    if there and not op and there.choices then return there end
    if not op or op.op ~= "stop_series" and op.op ~= "delete" and op.op ~= "remove_days" then return nil end
    if not day then return there end
    local kind, carrier, field = "group", "event", "date"
    if op.rule == "todo_due" or op.carrier == "todo" then kind, carrier, field = "note", "todo", "due" end
    local n, all = 0, { op.id, unpack(op.also or {}) }
    for _, id in ipairs(all) do
        local at = A.entry(kind, id, carrier, env.tax).meta
        if at.repeats == "weekly" and D.parse(at[field]) and D.weekday(at[field]) == day then n = n + 1 end
    end
    -- (One weekday of several is left to src/51-your-weekdays.lua.)
    return n == #all and there or nil
end

-- "Climbing starts again on 6 September", and it is on until then: there is none before that day.
local function on_fridays(said)
    local what, day = said:match("^[nN]o%s+more%s+(.-%S)%s+[oO]n%s+(%a+day)s?$")
    return what, what and R.WEEKDAYS[day:lower()]
end
local in_plain_words = K.in_plain_words
function K.in_plain_words(text, env)
    local what, number = on_fridays((U.trim(tostring(text or "")):gsub("[%.!]+$", "")))
    if number and #what < 60 and none_of_it(what, number, env) then return text end
    return in_plain_words(text, env)
end

function K.move(text, env, day, office, this_week)
    local said = not day and not office and not this_week and #tostring(text or "") < 100 and U.trim(tostring(text or "")):gsub("[%.!]+$", "") or nil
    if said and not said:find("[\n%?]") then
        local all = said:match("^[sS]top%s+(.-%S)%s+now$") or said:match("^[sS]top%s+(.-%S)%s+altogether$") or said:match("^[nN]o%s+more%s+(.-%S)%s+now$")
        local what, number = on_fridays(said)
        local gone = all and none_of_it(all, nil, env) or number and none_of_it(what, number, env) or nil
        if gone then return gone end
    end
    local name, on = nil, nil
    for _, form in ipairs(said and { "^(.-%S)%s+[sS]tarts%s+again%s+(%S.*)$", "^(.-%S)%s+[bB]egins%s+again%s+(%S.*)$", "^(.-%S)%s+[iI]s%s+back%s+(%S.*)$", "^(.-%S)%s+[rR]esumes%s+(%S.*)$" } or {}) do
        if not name then name, on = said:match(form) end
    end
    local there = move_said(text, env, day, office, this_week)
    if not name or there and there.op and there.op.op ~= "put_back" then return there end
    local read = C.parse("x " .. on:gsub("^[fF]rom%s+", "on "), opts_of(env))
    if U.trim(read.title) ~= "x" or not read.date or D.diff(env.today, read.date) < 14 then return there end
    local pause = "pause " .. name .. " until " .. read.date
    local off = move_said(pause, env) or K.cancelled(C.parse(pause, opts_of(env)), env, pause)
    return off and off.op and off.op.op == "skip_until" and off or there
end

-- ---------------------------------------------------------------------------
-- Several times a day, one time somewhere else, and an illness that lasts longer
-- ---------------------------------------------------------------------------

-- "3 times a day" stands there once with one tick; one for each time is a tap away.
local PARTS = { [2] = { "morning", "evening" }, [3] = { "morning", "noon", "evening" } }
local function apart(text)
    local before, after, n = nil, nil, nil
    for _, form in ipairs({ { "^(.-)%s+[tT]wice%s+a%s+day(.*)$", 2 }, { "^(.-)%s+[tT]wice%s+daily(.*)$", 2 }, { "^(.-)%s+2%s*x%s+a%s+day(.*)$", 2 }, { "^(.-)%s+2%s+times%s+a%s+day(.*)$", 2 },
        { "^(.-)%s+two%s+times%s+a%s+day(.*)$", 2 }, { "^(.-)%s+3%s*x%s+a%s+day(.*)$", 3 }, { "^(.-)%s+3%s+times%s+a%s+day(.*)$", 3 }, { "^(.-)%s+three%s+times%s+a%s+day(.*)$", 3 },
        { "^(.-)%s+[eE]very%s+morning%s+and%s+evening(.*)$", 2 }, { "^(.-)%s+[eE]very%s+day%s+morning%s+and%s+evening(.*)$", 2 }, { "^(.-)%s+[eE]very%s+morning,%s*noon%s+and%s+evening(.*)$", 3 } }) do
        if not n then
            before, after = text:match(form[1])
            if before then n = form[2] end
        end
    end
    if not n or after:lower():find("%severy%s") or before:lower():find("%severy%s") then return nil end
    local parts = PARTS[n]
    local line = before .. (n == 3 and " every morning, every noon and every evening" or " every morning and every evening") .. after
    return line, #parts == 3 and "Three of them: morning, noon and evening" or "Two of them: morning and evening"
end
local preview = K.preview
function K.preview(read, args, env)
    local out = preview(read, args, env)
    if out or not read or read.kind ~= "todo" or read.repeats ~= "daily" or read.more or tostring(args.touched or "") ~= "" or (args.day or "") ~= "" then return out end
    local line, label = apart(U.trim(tostring(args.text or "")))
    if not line then return out end
    if read.hint and read.hint:find("^It stands on each day once") then read.hint = nil end
    return { text = "One tick a day.", choices = { { label = label, op = { op = "capture", text = line }, clears = true } } }
end

-- "Climbing this Friday at the Boulder Barn", and it is on that Friday anyway: there, only this time.
local function at_a_place(text, env)
    local read = C.parse(text, opts_of(env))
    if read.kind ~= "event" and read.kind ~= "todo" or not read.date or read.repeats or read.ends_on or read.also or read.more or read.date < env.today then return nil end
    for _, form in ipairs({ "^(.-)%s+at%s+(%S.*)$", "^(.-)%s+in%s+(%S.*)$" }) do
        local name, place = read.title:match(form)
        if not name and read.location and read.location ~= "" then name, place = read.title, read.location end
        -- ("In the evening" is no place.)
        local when = name and (place:lower():gsub("^the%s+", ""))
        if when and (TIMES[when] or when == "afternoon" or when == "holidays" or when:find("^%d")) then name = nil end
        local words = name and #place <= 60 and K.words_for(name, env.people) or {}
        local named = name and C.all_mentioned(text, env.people) or {}
        local found, sure = nil, nil
        if #words > 0 then found, sure = K.find(words, named, env, read.date, D.add(read.date, 1)) end
        local one = found and #found == 1 and sure and found[1].item or nil
        if one and one.rule == "event_date" and (not read.time or read.time == one.time) and (one.location or ""):lower() == place:lower() then
            return { kind = "move", title = one.title, says = A.brief(one.title) .. " is there on " .. D.short(one.date, env.today) .. " already, at " .. place,
                op = { op = "keep_old", name = one.title }, asks = "Or:", choices = { { label = "Make a new entry", set = { kind = "event" } } } }
        end
        if one and one.rule == "event_date" and (one.repeats or "") ~= "" and not one.off and table.concat(K.words_for(one.title, env.people), " ") == table.concat(words, " ")
            and (one.location or ""):lower() ~= place:lower() then
            local later = read.time and read.time ~= one.time and read.time or nil
            local op = { op = "move", rule = one.rule, id = one.id, only = one.date, span = "once", location = place, time = later }
            local every = {}
            for k, v in pairs(op) do every[k] = v end
            every.span = "every"
            return { kind = "move", title = one.title, op = op,
                says = A.brief(one.title) .. " on " .. D.short(one.date, env.today) .. (later and " " .. later or "") .. ": at " .. place .. ", only this time",
                asks = "Or:", choices = { { label = "From now on", op = every, clears = true }, { label = "Make a new entry", set = { kind = "event" } } } }
        end
    end
    return nil
end

-- "Lena sick until Friday" the day after "Lena sick today": that one lasts longer.
local function plain_ill(name) return (" " .. name:lower() .. " "):gsub("%sis%s", " "):gsub("%sstill%s", " "):gsub("%sill%s", " sick "):gsub("%s+", " ") end
local function lasts_longer(text, env)
    local read = C.parse(text, opts_of(env))
    if read.kind ~= "event" or not read.date or read.repeats or read.time or read.also or read.more then return nil end
    local last, title = read.ends_on or read.date, plain_ill(read.title)
    if not title:find(" sick ", 1, true) then return nil end
    local found = {}
    for _, word in ipairs({ "sick", "ill" }) do
        for _, one in ipairs((K.find({ word }, {}, env, D.add(env.today, -1), D.add(last, 1), nil, true))) do found[#found + 1] = one end
    end
    for _, one in ipairs(found) do
        local item = one.item
        if item.rule == "event_date" and (item.repeats or "") == "" and not item.time and plain_ill(item.title) == title and item.owner_id == read.person_id then
            local meta = A.entry("group", item.id, "event", env.tax).meta
            local stop = meta.ends_on or meta.date
            if last > stop and D.diff(stop, read.date) <= 1 and read.date >= meta.date then
                return { kind = "move", title = item.title, says = A.brief(item.title) .. ": until " .. D.short(last, env.today) .. ", instead of " .. (meta.ends_on and "until " or "only ") .. D.short(stop, env.today),
                    op = { op = "move", rule = "event_date", id = item.id, ends_on = last }, asks = "Or:", choices = { { label = "Make a new entry", set = { kind = "event" } } } }
            end
        end
    end
    return nil
end
local move_there = K.move
function K.move(text, env, day, office, this_week)
    local there = move_there(text, env, day, office, this_week)
    local said = not (there and there.kind) and not day and not office and not this_week and #tostring(text or "") < 120 and U.trim(tostring(text or "")):gsub("[%.!]+$", "") or nil
    if not said or said:find("[\n%?]") or said:find(":%s") then return there end
    local low = " " .. said:lower() .. " "
    if low:find("%ssick%s") or low:find("%sill%s") then return lasts_longer(said, env) or there end
    if low:find("%sat%s") or low:find("%sin%s") then return at_a_place(said, env) or there end
    return there
end
