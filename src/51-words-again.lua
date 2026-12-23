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
    for _, p in ipairs(FH.hub.takers(env)) do if p.id ~= read.person_id and p.id ~= item.owner_id then by(p.short, p.short) end end
    by("Nobody yet", "")
    return { kind = "move", title = item.title, says = A.brief(item.title) .. ", " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or "") .. ", without " .. who.short .. ": who does it then?", asks = "Tap who does it:", choices = choices }
end

local move = K.move
function K.move(text, env, day, office, this_week)
    local said = U.trim(tostring(text or "")):gsub("[%.!]+$", ""):gsub("\226\128\153", "'")
    if day or office or this_week or #said > 100 or said:find("[\n%?]") then return move(text, env, day, office, this_week) end
    local there = K.goes_on(said, env)
    if there then return there end
    there = without(said, env)
    if there then return there end
    local line = whose_job(said, env)
    there = line and move(line, env) or nil
    if there and (there.op or there.choices) then return there end
    return move(text, env, day, office, this_week)
end

-- ---------------------------------------------------------------------------
-- Rhythms
-- ---------------------------------------------------------------------------

local VERBS = { picks = "Pick", collects = "Collect", fetches = "Fetch", drops = "Drop", drives = "Drive", brings = "Bring", walks = "Walk", takes = "Take" }
local parse = C.parse
C.parse = function(text, opts)
    if type(text) ~= "string" then return parse(text, opts) end
    local line = text:gsub("(%s)[oO]nce%s+a%s+quarter", "%1every quarter")
    -- "Football Tue and Thu 16:00 from March to June" is every Tuesday and Thursday.
    local a, b = line:lower():match("%sfrom%s+(%a+)%s+to%s+(%a+)")
    if not a then a, b = line:lower():match("%sfrom%s+(%a+)%s+until%s+(%a+)") end
    if a and R.MONTHS[a] and R.MONTHS[b] and not line:lower():find("every", 1, true) then
        local before, one, two, behind = line:match("^(.-%s)(%a+)%s+and%s+(%a+)(.*)$")
        if one and R.WEEKDAYS[one:lower()] and R.WEEKDAYS[two:lower()] then line = before .. "every " .. one .. " and " .. two .. behind end
    end
    local read = parse(line, opts)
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

local preview = K.preview
function K.preview(read, args, env)
    local half = read and not read.op and half_there(read, args, env)
    if not half then return preview(read, args, env) end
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

-- Where she was faster than the question: the new ones can go, all at once.
function K.half_saved(read, args, env, made)
    local half = half_there(read, args, env, made)
    if not half then return nil end
    return { text = " “" .. A.brief(half.one.title) .. "” was there every " .. D.long(half.at.begins):match("^%a+") .. " already, so now it is there twice.", double = true,
        offer = { label = "Remove the new ones", op = { op = "remove_days", carrier = read.kind, id = made[1], also = { unpack(made, 2) } } } }
end
