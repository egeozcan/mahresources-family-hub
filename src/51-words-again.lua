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

local move = K.move
function K.move(text, env, day, office, this_week)
    local said = U.trim(tostring(text or "")):gsub("[%.!]+$", ""):gsub("\226\128\153", "'")
    if day or office or this_week or #said > 100 or said:find("[\n%?]") then return move(text, env, day, office, this_week) end
    local there = K.goes_on(said, env)
    if there then return there end
    local line = whose_job(said, env)
    there = line and move(line, env) or nil
    if there and (there.op or there.choices) then return there end
    return move(text, env, day, office, this_week)
end

-- ---------------------------------------------------------------------------
-- Rhythms
-- ---------------------------------------------------------------------------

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
    return parse(line, opts)
end
