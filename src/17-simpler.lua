-- FH.capture, a line said the way the rest reads it: "Jonas swapped shifts, now late on Friday" is
-- "Jonas late Friday", and "can't make climbing tomorrow" is "climbing tomorrow cancelled". Only what is
-- clear; any other line stays as it is. Pure, like the rest of FH.capture.

local C, R, D = FH.capture, FH.when, FH.dates
local words_of, date_at, set_of = R.words_of, R.date_at, R.set_of
local trim = FH.util.trim

local SHIFT = set_of("early late night nights lates earlies off free works working")
local ROSTER = set_of("shift shifts roster rota schedule hours")

local function join(w, from)
    local out = {}
    for i = from, #w do out[#out + 1] = w[i].raw end
    return table.concat(out, " ")
end

local function days_in(text, today)
    local w, n, i = words_of(text), 0, 1
    while w[i] do
        local on, used = date_at(w, i, today)
        if on then n = n + 1 end
        i = i + (on and used or 1)
    end
    return n
end

-- "Jonas's shifts next week: Mon early, Tue late": the roster of Jonas, without the word for it.
local function roster(w, opts)
    if #w < 5 or not ROSTER[w[2].key] then return nil end
    local at = 3
    local next_week = w[3].key == "next" and w[4].key == "week"
    if next_week then at = 5 end
    local rest = join(w, at)
    -- "Jonas shift Mon 6-14" is one shift, and called so.
    if days_in(rest, opts.today) < 2 or not (SHIFT[w[at] and w[at].key or ""] or w[at] and date_at(w, at, opts.today)) or not rest:find(",", 1, true) then return nil end
    return w[1].raw:gsub("'s$", ""):gsub("\226\128\153s$", ""):gsub(":$", "") .. (next_week and " next week: " or " ") .. rest
end

-- "Swapped with Ali, works Saturday", "swapped his shift, off on Friday": what holds from now on.
local function swapped(w, text, opts)
    if #w < 4 or w[2].key ~= "swapped" and not (w[2].key == "has" and w[3].key == "swapped") then return nil end
    local before, rest = text:match("^(.-)%s*[,;:]%s*(.+)$")
    if not rest then return nil end
    before = " " .. before:lower() .. " "
    rest = rest:gsub("^[nN]ow%s+", ""):gsub("^[iI]s%s+", ""):gsub("^[hs]h?e%s+", ""):gsub("^now%s+", "")
    local first = words_of(rest)[1]
    if not (before:find("%sshifts?%s") or before:find("%sswapped%s+with%s")) or not first or not SHIFT[first.key] or days_in(rest, opts.today) == 0 then return nil end
    return w[1].raw .. " " .. rest
end

-- "Jonas doesn't work tomorrow" is off, and "has to work on Sunday" works.
local NOT_WORKING = { "is not working", "isn't working", "isnt working", "not working", "doesn't work", "doesnt work", "does not work", "doesn't have to work", "does not have to work" }
local WORKING = { "has to work", "must work", "needs to work", "is working", "will work" }
local function works(w, text, opts)
    local rest = text:sub(#w[1].raw + 1):gsub("^%s+", "")
    local lower = rest:lower():gsub("\226\128\153", "'")
    rest = rest:gsub("\226\128\153", "'")
    for i, all in ipairs({ NOT_WORKING, WORKING }) do
        for _, words in ipairs(all) do
            if lower:sub(1, #words + 1) == words .. " " then
                local behind = trim(rest:sub(#words + 1)):gsub("^[oO]n%s+", "")
                local b = words_of(behind)
                local on, used = date_at(b, 1, opts.today)
                -- "Has to work on the shelf Sunday" is a job, and so is all else that is said behind it.
                if on and (used == #b or i == 2) then return w[1].raw .. (i == 1 and " off " or " works ") .. behind end
            end
        end
    end
    return nil
end

-- "Can't make climbing tomorrow", "we can't make it to the dentist today".
local function cannot(text)
    local plain = text:gsub("\226\128\153", "'")
    local lower = plain:lower()
    for _, words in ipairs({ "can't make", "cant make", "cannot make", "can not make" }) do
        local from, to = lower:find(words .. " ", 1, true)
        if from then
            local who = trim(plain:sub(1, from - 1))
            local rest = plain:sub(to + 1):gsub("^it%s+to%s+", ""):gsub("^[tT]he%s+", ""):gsub("^to%s+", ""):gsub("[%.!]+$", "")
            local low, known = who:lower(), false
            for _, word in ipairs(words_of(rest)) do known = known or C.is_event(word.key) or C.OFFICES[word.key] or word.key ~= "dinner" and C.ONE_THING[word.key] or false end
            if low == "i" or low == "we" or low == "sorry" then who = "" end
            if known and not who:find("%s") and #words_of(rest) < 6 then return trim(who .. " " .. rest .. " cancelled") end
        end
    end
    return nil
end

local OCCASION = set_of("wonderful lovely great amazing beautiful brilliant fantastic magical perfect hilarious adorable")
local MOMENT = set_of("day evening afternoon morning weekend time walk trip dinner lunch holiday")
local MOMENT_AT = set_of("at in with on by today")
-- What tells of a moment: "Lena's play was wonderful", "Theo can ride his bike without training wheels!"
function C.tells(text, opts)
    local w = words_of((text:gsub("[%.!]+$", "")))
    local n = #w
    if n < 3 or n > 16 or text:find("?", 1, true) then return false end
    if n > 3 and OCCASION[w[n].key] and (w[n - 1].key == "was" or w[n - 1].key == "were" or w[n - 1].key == "so" and w[n - 2].key == "was") then return true end
    -- "Lovely day at the zoo with the kids", with no day that is still ahead.
    local at = w[1].key == "what" and w[2].key == "a" and 3 or 1
    if OCCASION[w[at].key] and w[at + 1] and MOMENT[w[at + 1].key] and w[at + 2] and MOMENT_AT[w[at + 2].key] then
        local ahead = false
        for i = at + 2, n do
            local on = date_at(w, i, opts.today)
            if on and on > opts.today then ahead = true end
        end
        if not ahead then return true end
    end
    local child = C.person_named(opts.people, w[1].key)
    if n > 3 and child and child.birthday and D.age_on(child.birthday, opts.today, false) < 16 and w[2].key == "can" and text:find("!%s*$") and w[3].key ~= "have" and w[3].key ~= "go" and w[3].key ~= "come" then return true end
    return text:lower():find("^first%s+snow%s+today%W") ~= nil
end

function C.simpler(text, opts)
    if not opts.people or #text > 200 or text:find("\n") then return text end
    local w = words_of(text)
    if #w < 3 then return text end
    if C.person_named(opts.people, w[1].key) then
        local said = roster(w, opts) or swapped(w, text, opts) or works(w, text, opts)
        if said then return said end
    end
    local off = cannot(text)
    if off then return off end
    -- "School starts later tomorrow, 9:30": the hour is no entry of its own.
    local before, hour = text:match("^(.-),%s+(%d%d?[:%.]%d%d)$")
    if before and not before:find("%d") and days_in(before, opts.today) == 1 then return before .. " " .. hour end
    return text
end

-- "Works Saturday instead of Sunday", and nothing is there on Sunday: it is on Saturday.
function C.no_instead(text, opts)
    local before, behind = text:match("^(.-%S)%s+[iI]nstead%s+of%s+(%S+)$")
    if not before or not R.WEEKDAYS[behind:lower()] or days_in(before, opts.today) == 0 and not opts.day then return text end
    return before
end
