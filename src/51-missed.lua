-- What is no use any more a day after it was due: "pack the climbing bag every Tuesday" is let go when it was missed
-- (meta.let_go, FH.rules.as_of), and nobody has eleven days late on Today for a lesson that is long over.
local C = FH.capture

local THINGS = { bag = true, bags = true, kit = true, kits = true, lunchbox = true, lunchboxes = true, backpack = true, rucksack = true, satchel = true, snack = true, snacks = true }
local PACKS = { pack = true, bring = true, prepare = true, lay = true, packing = true }
-- "Wash the PE kit" on Friday is still to do on Sunday.
local STAYS = FH.when.set_of("wash clean dry iron mend repair fix sew check buy order sort label return find hang fold")
local ALONE = { kit = true, lunchbox = true, lunchboxes = true, satchel = true }
local BINS, OUT = FH.when.set_of("bin bins trash garbage rubbish recycling waste sack sacks collection cardboard"), FH.when.set_of("the out evening morning night tonight take put bring set to at street kerb curb and bio paper plastic glass general waste residual yellow blue green brown black grey gray food garden organic compost newspaper newspapers mixed pickup day")
function C.puts_out(title)
    local bins, n, last = false, 0, nil
    for word in tostring(title):gsub(":.*$", ""):lower():gmatch("%a+") do
        if BINS[word] then bins, n = true, n + 1 elseif not OUT[word] then return false end
        last = word
    end
    -- "Collection" alone may be of anything.
    return bins and not (n == 1 and last == "collection" and not tostring(title):lower():find("%a%s+collection"))
end
function C.no_use_later(title)
    local packs, thing, first = false, false, nil
    for word in tostring(title):lower():gmatch("%a+") do
        if STAYS[word] and not first then return false end
        packs, thing, first = packs or PACKS[word] or false, thing or THINGS[word] or false, first or word
        if ALONE[word] then return true end
    end
    -- The bins are collected on their day, or they are not. ("Clean the bins" is none of that, nor "buy bin bags".)
    if C.puts_out(title) then return true end
    -- Nobody takes Theo to school on Wednesday for last Tuesday.
    local low = tostring(title):lower()
    if C.is_run(title) or low:find("^walking%s+bus") then return true end
    if (first == "walk" or first == "take" or first == "bring" or first == "drive" or first == "fetch" or first == "collect" or first == "pick" or first == "drop")
        and (low:find("%sto%s+school") or low:find("%sfrom%s+school") or low:find("%sat%s+school") or low:find("%snursery") or low:find("%skita") or low:find("%skindergarten")) then return true end
    return first == "pack" or packs and thing
end

-- Helga does it while everybody is away, and it was late before: that is done with the same tick (H.once_only shows one row).
local done = FH.actions.OPS.done
function FH.actions.OPS.done(args, env)
    local A, row = FH.actions, nil
    if args.rule == "todo_due" then
        local fine, one = pcall(A.entry, "note", args.id, "todo", env.tax)
        if fine and FH.ui.positive_int(one.meta.round_of) and one.meta.status ~= "done" and FH.dates.parse(one.meta.due) and one.meta.due <= env.today then row = one end
    end
    local out = done(args, env)
    if not row or type(out) ~= "table" or not out.undo then return out end
    local fine, whole = pcall(A.entry, "note", row.meta.round_of, "todo", env.tax)
    local due = fine and whole.meta.status ~= "done" and (whole.meta.repeats or "") ~= "" and FH.dates.parse(whole.meta.due) and whole.meta.due:sub(1, 10)
    if not due or due >= env.today or C.has_its_day(whole.name) then return out end
    local past = A.skip_item(FH.rules.get("todo_due"), "note", whole, whole.meta.due, env)
    out.undo = { op = "undo_all", ops = { past.undo, out.undo } }
    return out
end

local function has_its_day(name)
    local text = " " .. tostring(name):lower():gsub("%p", " ") .. " "
    for word in ("pay rent bill bills bin bins rubbish trash recycling tax taxes insurance invoice transfer allowance"):gmatch("%a+") do
        if text:find(" " .. word .. " ", 1, true) then return true end
    end
    return C.puts_out(name)
end

-- "School run", "kita drop-off": somebody grown brings or fetches the children, and no name says whom.
local RUNS = { ["school run"] = true, ["the school run"] = true, ["kita run"] = true, ["nursery run"] = true, ["kindergarten run"] = true, ["school drop off"] = true, ["school pick up"] = true, ["school pickup"] = true,
    ["kita drop off"] = true, ["kita pick up"] = true, ["kita pickup"] = true, ["nursery drop off"] = true, ["nursery pick up"] = true, ["nursery pickup"] = true, ["school dropoff"] = true, ["kita dropoff"] = true, ["nursery dropoff"] = true }
function C.is_run(title) return RUNS[(tostring(title):lower():gsub("%-", " "):gsub("%s+", " "))] or false end

-- "Put the kids to bed" on Mondays, Wednesdays and Fridays, or on more days of the week for two of them, is a routine as
-- what is done every day is: one that was missed is over.
function C.a_routine(parts)
    local read, days, n = parts[1], {}, 0
    for _, part in ipairs(parts) do
        if part.kind ~= "todo" or part.repeats ~= "weekly" or not part.date or tostring(part.title):lower() ~= tostring(read.title):lower() or has_its_day(part.title) then return end
        for _, iso in ipairs({ part.date, unpack(part.also or {}) }) do
            local on = FH.dates.weekday(iso)
            if not days[on] then days[on], n = true, n + 1 end
        end
    end
    if n < 3 then return end
    for _, part in ipairs(parts) do part.let_go, part.routine = true, true end
end

C.has_its_day = has_its_day

local parse = C.parse
C.parse = function(text, opts)
    -- "Every 3 months after the last time": how it is counted, and no name.
    local line, since = tostring(text or ""), 0
    for _, words in ipairs({ "after%s+last%s+time", "after%s+the%s+last%s+time", "from%s+last%s+time", "from%s+the%s+last%s+time", "after%s+the%s+last%s+one", "after%s+it%s+was%s+done", "after%s+it%s+was%s+last%s+done", "after%s+it's%s+done", "after%s+it%s+is%s+done", "after%s+it%s+has%s+been%s+done", "after%s+being%s+done", "after%s+doing%s+it", "from%s+when%s+it%s+was%s+done", "from%s+the%s+day%s+it%s+was%s+done", "since%s+it%s+was%s+done" }) do
        if since == 0 and line:lower():find("%severy%s") then line, since = line:gsub("%s+" .. words .. "%s*$", "") end
    end
    -- "On Friday 18:00 next week": Friday of next week.
    line = line:gsub("(%a+day)%s+(a?t?%s*%d%d?:%d%d)%s+(next%s+week)", "%1 %3 %2"):gsub("(%a+day)%s+(a?t?%s*%d%d?[ap]m)%s+(next%s+week)", "%1 %3 %2")
    local read = parse(line, opts)
    if since > 0 and read and read.kind == "todo" and read.repeats then read.from_done, read.since_done = true, true end
    if read and not read.op then C.a_routine({ read }) end
    -- "School run every weekday 7:40 Mira" is a job: somebody else can have it while she is away.
    if read and read.kind == "event" and not opts.kind and not read.op and read.repeats and not read.more and not read.with and not read.time_to and C.is_run(read.title) and #C.all_mentioned(read.title, opts.people or {}) == 0
        and not (read.person_id and FH.hub.is_child(opts.people, read.person_id)) then read.kind = "todo" end
    if read and read.kind == "todo" and read.repeats and not FH.rules.EVERY_DAY[read.repeats]
        and (C.no_use_later(read.title) or FH.hub.is_lift(read.title) and #C.all_mentioned(read.title, opts.people or {}) > 0) then read.let_go = true end
    -- "Descale the kettle every 6 weeks" has no day of its own. What is paid or put out at the kerb has, said or not.
    if read and read.kind == "todo" and read.no_own_day and (FH.dates.REPEAT_DAYS[read.repeats] or FH.dates.REPEAT_MONTHS[read.repeats] and 30 or 0) > 9 and not has_its_day(read.title) then read.from_done = true end
    return read
end
