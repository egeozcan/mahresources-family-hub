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
    if odd ~= parity(first) then one, two = two, one end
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

function C.parse(text, opts)
    local said = type(text) == "string" and text or ""
    if opts and opts.today and opts.people and not opts.kind and not said:find("\n") and said:lower():find("%sweek") then return one_each(said, opts) or by_weeks(said, opts) or parse(text, opts) end
    return parse(text, opts)
end

-- ---------------------------------------------------------------------------
-- "Take turns from now on", behind the row of Tuesday's judo, which is on Thursday too
-- ---------------------------------------------------------------------------

local function join(ops, undo) for _, op in ipairs(undo.op == "undo_all" and undo.ops or { undo }) do ops[#ops + 1] = op end end

-- Each weekday to whoever has it when they go on from one day to the next (A.turn_days).
A.op("each_turn", function(args, env)
    local ops, name, from = {}, nil, nil
    for i, one in ipairs(type(args.ops) == "table" and args.ops or {}) do
        if i > 7 or type(one) ~= "table" or one.op ~= "move" then A.fail("That cannot be done from here.") end
        if not from or tostring(one.only) < from then from = A.need_date(one.only) end
        local fine, out = pcall(A.OPS.move, one, env)
        if fine then
            join(ops, out.undo)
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

local move = A.OPS.move
A.OPS.move = function(args, env)
    local rule, given = FH.rules.get(args.rule), in_turns(args.with) and args.span == "every" and args.also == nil and not env.each_turn
    local asked = given and { id = args.id, only = D.parse(args.only) and args.only or D.parse(args.first_on) and args.first_on or nil }
    local out = move(args, env)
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
