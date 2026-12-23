-- "Set the table every day, one week Lena, one week Theo", "Lena and Theo alternate weeks", "in turns, a week each": they
-- take turns, and change on Mondays (meta.turns_by = "week", see FH.rules.turns_between).
local C, K, A, D = FH.capture, FH.asks, FH.actions, FH.dates

-- Said for the turns on its own, or only right behind "turns".
local EACH = { "for%s+a%s+week%s+each", "a%s+week%s+each", "one%s+week%s+each", "a%s+week%s+at%s+a%s+time", "week%s+by%s+week", "by%s+the%s+week", "chang%a+%s+every%s+week", "chang%a+%s+weekly" }
local BEHIND = { "every%s+week", "each%s+week", "weekly" }
local JOINS = { ["one week"] = true, ["next week"] = true, ["the next"] = true, ["the next week"] = true, ["the other"] = true, ["the other week"] = true, ["then"] = true, ["then one week"] = true, ["and one week"] = true, ["and next week"] = true, ["and the next"] = true }

-- The line with "take turns every week" in it, however that was said. `me` is who writes it.
local function said_plainly(line, people, me)
    -- "One week me", "I do one week": by name. Nobody knows yet who writes it: then it is asked, as in "Jonas and I take turns".
    local mine = me and tostring(me.name):match("^%S+") or "I"
    local function named(word) return word == mine or C.person_named(people, word:lower()) ~= nil end
    line = line:gsub("([oO]ne%s+week)%s+[mM]e([%s,])", function(week, rest) return week .. " " .. mine .. rest end):gsub("%sI%s+do%s+one%s+week%s", function() return " " .. mine .. " one week " end)
        :gsub("(%sone%s+week[%s,]+)[iI]([%s,])", function(week, rest) return week .. mine .. rest end):gsub("(%snext%s+week[%s,]+)[mM]e([%s,])", function(week, rest) return week .. mine .. rest end)
    -- "..., from January" stands behind.
    local whole, when = line, ""
    for _, word in ipairs({ "from", "starting", "until", "till" }) do
        local at = when == "" and line:find("[%s,]+" .. word .. "%s+%w+[^,]*$")
        if at then whole, when = line:sub(1, at - 1) .. " ", line:sub(at) end
    end
    local function turns(head, one, other)
        -- Whoever writes it is named last when nobody knows who that is.
        if one == "I" then one, other = other, one end
        return head .. " " .. one .. " and " .. other .. " take turns every week" .. when .. " "
    end
    -- "One week Lena, the other week Theo", and "Lena one week, Theo the next".
    local head, one, gap, other = whole:match("^(.-)[%s,;]+[oO]ne%s+week%s+(%a+)[%s,;]+([%a%s]-)%s+(%a+)[%s,]*$")
    if head and JOINS[(gap:lower():gsub("%s+", " "))] and named(one) and named(other) then return turns(head .. ",", one, other) end
    local tail
    head, one, gap, other, tail = whole:match("^(.-[%s,;])(%a+)%s+one%s+week([%s,;]+%a-)%s*(%a+)%s+the%s+([%a%s]-)[%s,]*$")
    if head and (gap:find("^[%s,;]*$") or gap:find("^[%s,;]*and$") or gap:find("^[%s,;]*then$")) and named(one) and named(other)
        and (tail == "next" or tail == "other" or tail == "next week" or tail == "next one") then return turns(head, one, other) end
    line = line:gsub("%s[aA]lternat%a+%s+weekly%s+between%s+(%a+)%s+and%s+(%a+)([%s,])", ", %1 and %2 take turns every week%3")
    line = line:gsub("one%s+week%s+on,?%s+a?n?d?%s*one%s+week%s+off%s+with%s", "in turns every week with ")
    line = line:gsub("%s[iI]n%s+weekly%s+turns([%s,])", " in turns every week%1"):gsub("%s[aA]lternat%a+%s+weeks([%s,])", " take turns every week%1")
    line = line:gsub("%s[aA]lternate%s+([ew])", " take turns %1"):gsub("%s[sS]wap%s+([ew])", " take turns %1"):gsub("%s[sS]wap%s+over%s+([ew])", " take turns %1")
    return line
end

-- Two of them, or one who says "I" or takes turns "with" the other.
local function enough(line, people)
    local n, seen = 0, {}
    for word in line:lower():gmatch("[^%s,;%.:]+") do
        local p = C.person_named(people, word)
        if p and not seen["p" .. p.id] or word == "i" or word == "me" then
            n = n + 1
            if p then seen["p" .. p.id] = true end
        elseif word == "with" then n = n + 1 end
    end
    return n > 1
end

-- The line without what says that they change by the week, or nil. Without another rhythm that is how often it comes,
-- and the third value is true.
function C.without_week(text, people, me)
    if not enough(text, people) then
        local line, n = (" " .. text .. " "):gsub("%s[aA]lternat%a+%s+weeks([%s,%.])", " every other week%1")
        return n > 0 and FH.util.trim(line) or nil, true, false
    end
    local line = said_plainly(" " .. text:gsub("[%.!]%s*$", "") .. " ", people, me)
    local low = line:lower()
    local from, to, turns = nil, nil, low:find("%sturns[%s,]")
    for _, words in ipairs(EACH) do
        if not from then from, to = low:find("[%s,]+" .. words .. "[%s,]") end
    end
    if not from then
        if not turns then return nil end
        for _, words in ipairs(BEHIND) do
            local a, b = low:find("%sturns[%s,]+" .. words .. "[%s,]")
            if a and not from then from, to = a + 6, b end
        end
        if not from then return nil end
    end
    local before, behind = line:sub(1, from - 1), line:sub(to + 1)
    if not turns then before = before .. " take turns" end
    line = before .. " " .. behind
    low = line:lower()
    local added = false
    if not (low:find("%severy%s") or low:find("%seach%s") or low:find("%sdaily[%s,]") or low:find("%sweekdays[%s,]") or low:find("%sweekly[%s,]") or low:find("%a%a%adays[%s,]")) then
        line, added = line .. " every week", true
    end
    return FH.util.trim((line:gsub("%s+", " "):gsub("%s,", ","))), false, added
end

local parse = C.parse
C.parse = function(text, opts)
    if type(text) == "string" and opts and opts.people and not opts.photos and (not opts.kind or opts.kind == "todo" or opts.kind == "event") and text:lower():find("week", 1, true) then
        local line, other = C.without_week(text, opts.people, opts.me)
        if other then return parse(line or text, opts) end
        local read = line and parse(line, opts)
        if read and (read.kind == "todo" or read.kind == "event") and read.repeats and tostring(read.with):find(FH.rules.TURNS, 1, true) == 1 then
            if read.kind == "todo" and FH.rules.by_week({ turns_by = "week", repeats = read.repeats }) then read.turns_by = "week" end
            read.week_each = read.also and true or nil
            return read
        end
    end
    return parse(text, opts)
end

-- "Set the table, one week Lena, one week Theo" and "Lena and Theo take turns setting the table", and that is there already:
-- it changes hands from its next time on, and is not there twice.
local function stems(word)
    local bare = word:match("^(%a%a+)ing$")
    if not bare then return { word } end
    return { bare, bare .. "e", bare:sub(-1) == bare:sub(-2, -2) and bare:sub(1, -2) or nil }
end
local WEEKS = { weekly = true, biweekly = true }
local function same_chore(title, env, loose)
    local first, rest = title:match("^(%S+)%s+(.+)$")
    local _, n = K.telling(title, env.people)
    for _, verb in ipairs(first and first:lower():find("%a%aing$") and stems(first:lower()) or { false }) do
        local row, home, days = K.chore_named(verb or nil, verb and rest or title, env)
        if row and not home and not days and row.id and (row.meta.repeats or "") ~= "" and D.parse(row.meta.due) then
            local _, m = K.telling(tostring(row.name), env.people)
            if m == n or loose then return row end
        end
    end
    return nil
end

function K.names_in(names)
    local all = {}
    for name in names:gmatch("[^,]+") do all[#all + 1] = FH.util.trim(name) end
    return all
end

local move = K.move
function K.move(text, env, day, office, this_week)
    local said = FH.util.trim(tostring(text or ""))
    local low = said:lower()
    if day or office or this_week or #said > 100 or said:find("[\n%?]") or not (low:find("turns", 1, true) or low:find("week", 1, true) and low:find("%sone%s+week") or low:find("alternat", 1, true) or low:find("week each", 1, true)) then
        return move(text, env, day, office, this_week)
    end
    local bare, n = (" " .. said:gsub("[%.!]+$", "") .. " "):gsub(",?%s+[fF]rom%s+[nN]ow%s+[oO]n,?%s+", " ", 1)
    bare = FH.util.trim(bare)
    local opts = { today = env.today, people = env.people, me = env.me }
    local line, other, added = C.without_week(bare, env.people, env.me)
    local read = C.parse(bare, opts)
    local names = read.kind == "todo" and not (read.more or read.also or read.until_day or read.time) and read.person_id and tostring(read.with):sub(1, #FH.rules.TURNS) == FH.rules.TURNS and read.with:sub(#FH.rules.TURNS + 1)
    local row = names and same_chore(read.title, env, n > 0 or not C.begins_job(FH.when.words_of(read.title:lower()))) or nil
    -- Bin day, which is nobody's chore yet.
    if names and not row and not line and (not read.repeats or added) then
        local first = FH.hub.person_in(env, read.person_id)
        local bins = first and K.gives(first.short .. " does " .. read.title:gsub("^%a+ing%s+", ""), env)
        if bins and bins.op and bins.op.op == "bins" then
            local one, rest = names:match("^([^,]+),?%s*(.*)$")
            bins.op.with, bins.op.third = FH.rules.TURNS .. one, rest ~= "" and rest or nil
            return { kind = "move", title = read.title, op = bins.op, says = "Bins out: " .. FH.shopping.names({ first.short, unpack(K.names_in(names)) }) .. " in turns" }
        end
    end
    if not row then return move(text, env, day, office, this_week) end
    -- "Every Sunday in turns", and it is every Saturday: both change. Only what goes by the week keeps count of its turns so.
    local rhythm = read.repeats and not added and read.repeats ~= row.meta.repeats and read.repeats or nil
    local days_on = read.repeats and not added and FH.when.says_weekday(bare) and D.weekday(read.date) ~= D.weekday(row.meta.due) and read.date or nil
    if rhythm and not (WEEKS[rhythm] and WEEKS[row.meta.repeats]) or days_on and (read.also or not WEEKS[row.meta.repeats]) then return move(text, env, day, office, this_week) end
    local all = K.names_in(names)
    local by = line and not other and FH.rules.by_week({ turns_by = "week", repeats = row.meta.repeats }) or false
    local round = row.meta.due:sub(1, 10)
    local first = FH.hub.person_in(env, read.person_id)
    -- The first time on the other day, or in the other rhythm.
    local date = days_on
    if days_on and days_on > round and D.diff(round, days_on) > 6 then date = D.add(days_on, -7) end
    if not first or not rhythm and not date and row.ownerId == first.id and row.meta.with == read.with and (row.meta.turns_by == "week") == by then return move(text, env, day, office, this_week) end
    return { kind = "move", title = row.name, says = A.brief(row.name) .. ": " .. FH.shopping.names({ first.short, unpack(all) }) .. " in turns" .. (by and ", a week each" or "")
            .. ((rhythm or date) and ", " .. (FH.hub.repeats_label(rhythm or row.meta.repeats, date or round):gsub("^E", "e")) .. " instead of " .. (FH.hub.repeats_label(row.meta.repeats, round):gsub("^E", "e")) or "") .. ", from " .. D.short(date or round, env.today) .. " on",
        op = { op = "move", rule = "todo_due", id = row.id, span = "every", first_on = round, only = round, date = date, repeats = rhythm, person_id = tostring(first.id), with = FH.rules.TURNS .. all[1],
            third = #all > 1 and table.concat(all, ", ", 2) or nil, turns_by = by and "week" or "" } }
end
