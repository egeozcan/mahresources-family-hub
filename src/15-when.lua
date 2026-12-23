-- FH.when: days, times and rhythms in a typed line, one reader for each. They take the
-- words of the line (`words_of`) and a position, and return what they found there and how
-- many words it took. src/16-capture.lua puts them together. Pure.
FH.when = {}
local D = FH.dates

local MONTHS = {
    jan = 1, january = 1, feb = 2, february = 2, mar = 3, march = 3, apr = 4, april = 4, may = 5,
    jun = 6, june = 6, jul = 7, july = 7, aug = 8, august = 8, sep = 9, sept = 9, september = 9,
    oct = 10, october = 10, nov = 11, november = 11, dec = 12, december = 12,
    januar = 1, februar = 2, ["m\195\164rz"] = 3, mai = 5, juni = 6, okt = 10, oktober = 10, dez = 12, dezember = 12,
}

-- Machine weekday names and their abbreviations, 0 = Sunday.
local WEEKDAYS = {
    sunday = 0, sun = 0, monday = 1, mon = 1, tuesday = 2, tue = 2, tues = 2, wednesday = 3, wed = 3,
    thursday = 4, thu = 4, thur = 4, thurs = 4, friday = 5, fri = 5, saturday = 6, sat = 6,
    mond = 1, weds = 3, wedn = 3, wednes = 3, thr = 4, thrs = 4, frid = 5, satur = 6,
}
-- Abbreviations that are also ordinary words: R.short_day says which it is.
local AMBIGUOUS_DAY = { sun = true, sat = true }

local NUMBERS = { a = 1, one = 1, two = 2, three = 3, four = 4, five = 5, six = 6 }
-- The hours in words, and the minutes one says before and after them.
FH.when.HOURS = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7, eight = 8, nine = 9, ten = 10, eleven = 11, twelve = 12 }
FH.when.MINUTES = { five = 5, ten = 10, twenty = 20, quarter = 15 }

-- Words that may introduce a date or a time and go with it when it is removed.
local LEAD_WORDS = { on = true, by = true, before = true, at = true, ["until"] = true, due = true, from = true, this = true, starting = true, beginning = true, till = true, ["til"] = true }

local function first_word(s)
    return tostring(s):match("^%S+")
end

local function squeeze(s)
    return FH.util.trim((s:gsub("%s+", " ")))
end

local function set_of(words)
    local out = {}
    for word in words:gmatch("%S+") do out[word] = true end
    return out
end

-- Whether the "sat" or "sun" at i is the day: true for "clean cellar sun", "Sat wash car" and
-- "jonas sat 6-14"; false for "the cat sat on the mat", "a day in the sun" and "sun cream";
-- "perhaps" for "swimming sat with helga", which has to be asked.
local ALONE = {}
ALONE.not_behind = { sat = set_of("we i he she they it who cat has have had just"), sun = set_of("the a in of my our no more some too much warm hot winter summer morning evening") }
ALONE.not_before = {
    sat = set_of("on down still there up under behind quietly together between around nav navi satnav tv dish"),
    sun = set_of("cream lotion screen hat hats block glasses shade shades is was shines shining shone burn burnt burned tan dress dresses protection milk rises sets bathing lounger umbrella dried spray"),
}
ALONE.maybe = { sat = set_of("in by with next beside for through opposite"), sun = set_of("and in") }
local function short_day(w, i)
    local key, nxt = w[i].key, w[i + 1] and w[i + 1].key or ""
    if not AMBIGUOUS_DAY[key] then return WEEKDAYS[key] ~= nil end
    if i > 1 and ALONE.not_behind[key][w[i - 1].key] or ALONE.not_before[key][nxt] then return false end
    if ALONE.maybe[key][nxt] and not (nxt == "and" and w[i + 2] and WEEKDAYS[w[i + 2].key]) then return i > 1 and "perhaps" or false end
    return true
end

-- A time without the full stop behind it, which a phone makes of a double space: "15:30.",
-- "3pm.", "3 p.m.", "9.30.", "8:15-9." The dot of "14.1." and "9.10." belongs to a day.
ALONE.counted = set_of("the on every each am")
function ALONE.stopped(key)
    if not key:find(".", 1, true) then return key end
    key = key:gsub("^([%d:%.]*[ap])%.m%.?$", "%1m")
    local bare = key:match("^(.-)%.+$")
    local minutes = bare and bare:match("^[012]?%d%.(%d%d)$")
    if bare and (bare:find("^%d%d?:%d%d[ap]?m?$") or bare:find("^%d%d?%.?%d?%d?[ap]m$") or bare:find("^20%d%d$") or minutes and (minutes == "00" or tonumber(minutes) > 12 and tonumber(minutes) < 60)
        or bare:find("^%d[%d:]*[ap]?m?%-%d[%d:]*[ap]?m?$") or bare:find("^%d[%d:]*[ap]?m?\226\128\147%d[%d:]*[ap]?m?$")) then return bare end
    return key
end

-- Splits a line into words, keeping each word's spelling and a lower-case key
-- without the punctuation around it.
local function words_of(text)
    local out = {}
    for raw in text:gmatch("%S+") do
        local key = raw:lower():gsub("^[%(%[\"']+", ""):gsub("[%)%]\"',;:!%?]+$", "")
        local day = key:match("^(%a+)%.+$")
        if day and (WEEKDAYS[day] or day == "today" or day == "tomorrow" or day == "tonight" or day == "noon" or day == "midday" or day == "am" or day == "pm") then key = day end
        out[#out + 1] = { raw = raw, key = ALONE.stopped(key) }
    end
    -- "at 9. bring card", "January 8. Please", "haircut fri 11.": a sentence ends there. "14. Januar",
    -- "on the 1." and "am 5." are days.
    for i = 2, #out do
        local bare, before, nxt = out[i].key:match("^(%d%d?)%.$"), out[i - 1].key, out[i + 1]
        if bare and (before == "at" or MONTHS[before] or not nxt and not ALONE.counted[before]) and not (nxt and MONTHS[nxt.key]) then out[i].key = bare end
    end
    return out
end

-- "tomorow", "wensday" and "Firday" are days, as long as they are no other word, and so is
-- what a thumb makes of tomorrow and today.
local MISSPELT = { wensday = "wednesday", wendsday = "wednesday", wedsday = "wednesday", wensdy = "wednesday", satday = "saturday", tommorow = "tomorrow" }
for short in ("tmr tmrw tmw tmro tmrow tmoro tmorow tomoro tomrow tomorow tommorw tomoz tomo 2moro 2moz 2mrw 2mrrw 2mrow 2morow 2morrow 2morro"):gmatch("%S+") do MISSPELT[short] = "tomorrow" end
for short in ("tdy tday tody 2day 2dy"):gmatch("%S+") do MISSPELT[short] = "today" end
for short in ("tonite tnite tonght tnight 2nite 2night 2nt"):gmatch("%S+") do MISSPELT[short] = "tonight" end
local OTHER_WORD = set_of("sundry sundae friary tomorrows frida toddy")
-- "14 janury", "3 septmber": a slip in the name of a month, beside a number.
local function mend_month(word)
    local key = word:lower()
    for month in pairs(#key > 4 and not MONTHS[key] and MONTHS or {}) do
        if #month > 5 and month ~= "januar" and FH.week.slip(key, month) then return month end
    end
    return nil
end
local function mend(text)
    -- "pick up the cake b4 fri", "playdate w emil", "plumber btw 9 and 11"
    text = text:gsub("(%s)[bB]4(%s)", "%1before%2"):gsub("(%s)[wW]/?(%s%a)", "%1with%2"):gsub("(%s)[wW]/(%a)", "%1with %2"):gsub("[bB]tw(%s+%d)", "between%1")
    -- "epipen expires june 2027"
    text = text:gsub("(expires%s+)(%a+)", function(lead, month) return MONTHS[month:lower()] and lead .. "in " .. month or nil end)
    -- "impfung 12.1. um 10"
    text = text:gsub("(%d%.?%s+)[uU]m(%s+%d)", "%1at%2")
    -- "climbing next week on Wednesday"
    text = text:gsub("([nN]ext%s+week),?(%s+)[oO]n%s+(%a+)", function(week, gap, day) return WEEKDAYS[day:lower()] and "on " .. day .. gap .. week or nil end)
    -- "football sat/sun"
    text = text:gsub("(%a+)/(%a+)", function(a, b) return WEEKDAYS[a:lower()] and WEEKDAYS[b:lower()] and a .. " and " .. b or nil end)
    -- "Football Mon + Wed", "late shift 28/29/30 Dec"
    text = text:gsub("(%a+)%s*%+%s*(%a+)", function(a, b) return WEEKDAYS[a:lower()] and WEEKDAYS[b:lower()] and a .. " and " .. b or nil end)
    text = text:gsub("(%d%d?/%d%d?/[%d/]*%d)(%s+)(%a+)", function(days, gap, month) return MONTHS[month:lower()] and days:gsub("/", ", ") .. gap .. month or nil end)
    text = text:gsub("(%d%d?[%.snrt]?[tdh]?%s+)(%a+)", function(day, word)
        local month = mend_month(word)
        return month and day .. month or nil
    end)
    text = text:gsub("2%a+", function(word) return MISSPELT[word:lower()] end)
    return (text:gsub("%a+", function(word)
        local key = word:lower()
        if MISSPELT[key] then return MISSPELT[key] end
        -- "saterdays" is every Saturday.
        if #key > 6 and key:find("s$") and not WEEKDAYS[key:sub(1, -2)] and not key:find("ss$") then
            for day in pairs(WEEKDAYS) do if #day > 5 and day ~= "wednes" and FH.week.slip(key:sub(1, -2), day) then return day .. "s" end end
        end
        if #key < 5 or WEEKDAYS[key] or WEEKDAYS[key:sub(1, -2)] or OTHER_WORD[key] or key == "tomorrow" then return nil end
        if FH.week.slip(key, "tomorrow") then return "tomorrow" end
        if key ~= "tonight" and key ~= "tonights" and FH.week.slip(key, "tonight") then return "tonight" end
        for day in pairs(WEEKDAYS) do
            if #day > 5 and day ~= "wednes" and FH.week.slip(key, day) then return (word:find("^%u") and day:gsub("^%l", string.upper) or day) end
        end
        return nil
    end))
end

local function ymd(y, m, d)
    if m < 1 or m > 12 or d < 1 or d > D.days_in_month(y, m) then return nil end
    return D.fmt(y, m, d)
end

-- A day and month with no year is the next one: "3 January" typed in December.
local function upcoming(m, d, today)
    local y = D.parse(today)
    for offset = 0, 4 do
        local iso = ymd(y + offset, m, d)
        if iso and D.diff(today, iso) >= 0 then return iso end
    end
    return nil
end

-- The next day of the month with this number.
local function next_nth(d, today)
    if d < 1 or d > 31 then return nil end
    local y, m = D.parse(today)
    for offset = 0, 2 do
        local index = y * 12 + m - 1 + offset
        local iso = ymd(math.floor(index / 12), index % 12 + 1, d)
        if iso and D.diff(today, iso) >= 0 then return iso end
    end
    return nil
end

local function full_year(text)
    local y = tonumber(text)
    if #text == 2 then return 2000 + y end
    if #text == 4 then return y end
    return nil
end

-- The date a word (or two, or three) at position i names: iso, words used,
-- certain. An uncertain hit (a bare weekday abbreviation) needs a lead word.
-- Days with a name of their own. The short ones count only behind "on", "by", "before":
-- "Christmas party Friday" is on Friday.
local FEASTS = {
    ["new year's eve"] = { 12, 31 }, ["new years eve"] = { 12, 31 }, ["new year's day"] = { 1, 1 }, ["new years day"] = { 1, 1 }, ["christmas eve"] = { 12, 24 },
    ["christmas day"] = { 12, 25 }, ["boxing day"] = { 12, 26 }, ["valentine's day"] = { 2, 14 }, ["xmas eve"] = { 12, 24 }, nye = { 12, 31 },
}
local SHORT_FEASTS = { christmas = { 12, 25 }, xmas = { 12, 25 }, ["new year"] = { 1, 1 }, halloween = { 10, 31 } }
-- What a feast has: "a lovely evening at Christmas market" is on any day.
FH.when.OF_FEAST = set_of("market markets tree party play concert fair bazaar lights shopping cards card dinner lunch breakfast present presents decorations cookies baking songs carols crafts do jumper sale film movie")
local FEAST_LEAD = { on = true, by = true, before = true, at = true, ["until"] = true, till = true }
-- The month and the day of the feast named at i, and how many words that takes. `loose` takes
-- the short names without such a word: "Christmas at Helga's".
function FH.when.feast_named(w, i, loose)
    local said = ""
    for n = 1, 3 do
        if not w[i + n - 1] then break end
        said = said .. (n > 1 and " " or "") .. w[i + n - 1].key:gsub("\226\128\153", "'")
        local day = FEASTS[said] or (loose or i > 1 and FEAST_LEAD[w[i - 1].key]) and not (n == 1 and w[i + 1] and (w[i + 1].key == "eve" or w[i + 1].key == "day")) and not (w[i + n] and FH.when.OF_FEAST[w[i + n].key]) and SHORT_FEASTS[said]
        if day then return day[1], day[2], n end
    end
    return nil
end
local function feast_at(w, i, today, loose)
    local m, d, n = FH.when.feast_named(w, i, loose)
    if m then return upcoming(m, d, today), n end
    return nil
end

ALONE.measures = set_of("km m cm mm metre metres meter meters hour hours hrs h min minutes year years month months week weeks day days percent euro euros times x o'clock uhr am pm")
local date_at
-- "Friday the 15th of January", "Fri 15th", "Thursday the 7th": the number says which one, the date and
-- how many words, or nil. "Friday 2nd class trip" is Friday.
function FH.when.weekday_nth(w, i, day, today)
    local at = w[i + 1] and w[i + 1].key == "the" and i + 2 or i + 1
    local nth = w[at] and w[at].key:match("^(%d%d?)[snrt][tdh]$")
    if not nth then return nil end
    local nxt = w[at + 1] and w[at + 1].key or ""
    local k = nxt == "of" and at + 2 or at + 1
    local month = w[k] and MONTHS[(w[k].key:gsub("%.$", ""))]
    if month then
        local year = w[k + 1] and w[k + 1].key:match("^20%d%d$")
        local iso = year and ymd(tonumber(year), month, tonumber(nth)) or not year and upcoming(month, tonumber(nth), today) or nil
        if iso and (day - D.weekday(iso)) % 7 ~= 0 then w.odd = "“" .. w[i].raw .. "” does not fit: that is " .. D.long(iso) .. "." end
        return iso, k - i + (year and 2 or 1)
    end
    if at == i + 1 and tonumber(nth) < 4 and nxt:find("^%a%a%a") then return nil end
    local iso = next_nth(tonumber(nth), today)
    for ahead = 1, 60 do
        local on = D.add(today, ahead)
        if D.weekday(on) == day % 7 and tonumber(on:sub(9)) == tonumber(nth) then return on, at - i + 1 end
    end
    if iso then w.odd = "“" .. w[i].raw .. "” does not fit: that is " .. D.long(iso) .. "." end
    return iso, at - i + 1
end

function date_at(w, i, today)
    local key = w[i].key
    local k2 = w[i + 1] and w[i + 1].key or ""
    local k3 = w[i + 2] and w[i + 2].key or ""

    local feast, long = feast_at(w, i, today)
    if feast then return feast, long, true end
    -- "8 weeks before 3 March"
    if (k3 == "before" or k3 == "after") and w[i + 3] then
        local n = tonumber((key:match("^%d+$"))) or NUMBERS[key]
        local days = k2:match("^days?$") and 1 or k2:match("^weeks?$") and 7 or k2:match("^months?$") and 30
        local iso, used = nil, 0
        if n and n <= 366 and days then iso, used = date_at(w, i + 3, today) end
        if iso then return D.add(iso, (k3 == "before" and -1 or 1) * n * days), 3 + used, true end
    end
    -- "next week Tuesday", "Tuesday next week"
    if key == "next" and k2 == "week" and WEEKDAYS[k3] then return D.add(D.week_start(today), 7 + (WEEKDAYS[k3] - 1) % 7), 3, true end
    if WEEKDAYS[key] and k2 == "next" and k3 == "week" then return D.add(D.week_start(today), 7 + (WEEKDAYS[key] - 1) % 7), 3, true end

    if key == "today" or key == "tonight" then return today, 1, true end
    if key == "tomorrow" then return D.add(today, 1), 1, true end
    if key == "day" and k2 == "after" and k3 == "tomorrow" then return D.add(today, 2), 3, true end
    if key == "next" and k2 == "week" then return D.add(D.week_start(today), 7), 2, true end
    if key == "next" and k2 == "month" then return D.month_end_exclusive(today), 2, true end
    if key == "this" and k2 == "weekend" or (key == "at" or key == "on" or key == "over") and k2 == "the" and k3 == "weekend" then
        return D.next_repeat(D.add(D.week_start(today), 5), "weekly", today), key ~= "this" and 3 or 2, true
    end
    -- "sort garage weekend"
    if key == "weekend" and i == #w and i > 2 and not (" the of every each a last long for our all that whole lovely great nice next this ski city "):find(" " .. w[i - 1].key .. " ", 1, true) then
        return D.next_repeat(D.add(D.week_start(today), 5), "weekly", today), 1, true
    end
    if key == "next" and k2 == "weekend" then return D.add(D.week_start(today), 12), 2, true end
    if key == "in" then
        local n = tonumber((k2:match("^%d+$"))) or NUMBERS[k2]
        if n and n <= 366 then
            if k3:match("^days?$") then return D.add(today, n), 3, true end
            if k3:match("^weeks?$") then return D.add(today, 7 * n), 3, true end
            if k3:match("^months?$") and n <= 24 then
                local y, m, d = D.parse(today)
                local index = y * 12 + m - 1 + n
                y, m = math.floor(index / 12), index % 12 + 1
                return D.fmt(y, m, math.min(d, D.days_in_month(y, m))), 3, true
            end
        end
    end

    -- "friday", "next friday": the coming one; "next" skips one that is in this week.
    local skip = key == "next" and 1 or 0
    local day = WEEKDAYS[skip == 1 and k2 or key]
    if day and skip == 0 then
        local iso, used = FH.when.weekday_nth(w, i, day, today)
        if iso then return iso, used, true end
    end
    if day then
        local ahead = (day - D.weekday(today)) % 7
        if ahead == 0 then ahead = 7 end
        local iso = D.add(today, ahead)
        if skip == 1 and D.week_start(iso) == D.week_start(today) then iso = D.add(iso, 7) end
        return iso, 1 + skip, skip == 1 or short_day(w, i) == true
    end

    if key:match("^%d%d%d%d%-%d%d%-%d%d$") and D.parse(key) then return key, 1, true end

    -- 14.1. | 14.01.2027 | 14/1 | 14/1/27. "14.1" without the last dot may be a number.
    local raw = w[i].raw:gsub("^%(", ""):gsub("[%),;:!%?]+$", "")
    local d, m, y = raw:match("^(%d%d?)[%./](%d%d?)[%./](%d%d%d?%d?)%.?$")
    if d and full_year(y) then
        local iso = ymd(full_year(y), tonumber(m), tonumber(d))
        if iso then return iso, 1, true end
    end
    d, m = raw:match("^(%d%d?)%.(%d%d?)%.$")
    if not d then d, m = raw:match("^(%d%d?)/(%d%d?)$") end
    if d and tonumber(m) >= 1 and tonumber(m) <= 12 then
        local iso = upcoming(tonumber(m), tonumber(d), today)
        if iso then return iso, 1, true end
    end
    d, m = raw:match("^(%d%d?)%.(%d%d?)$")
    if d and tonumber(m) >= 1 and tonumber(m) <= 12 then
        local iso = upcoming(tonumber(m), tonumber(d), today)
        -- "26.12 wash car", and not "1.5 kg flour" or "10.10 train".
        local first = i == 1 and k2:find("^%a") and not ALONE.measures[k2] and not FH.week.is_unit(k2) and (tonumber(d) > 23 or #m == 1 or tonumber(m) > 10)
        if iso then return iso, 1, first and true or false end
    end

    -- "on the 1st" is the next one, and "the 2nd floor" is none. "the 24th of December"
    local at = key == "the" and 1 or 0
    local nth = w[i + at] and (w[i + at].key:match("^(%d%d?)[snrt][tdh]$") or at == 1 and w[i + at].key:match("^(%d%d?)%.$"))
    local after = w[i + at + 1]
    if nth and after and after.key == "of" and w[i + at + 2] and MONTHS[w[i + at + 2].key] then
        local iso = upcoming(MONTHS[w[i + at + 2].key], tonumber(nth), today)
        if iso then return iso, at + 3, true end
    elseif nth and not (after and MONTHS[after.key]) and (not after or after.key == "at" or not after.raw:match("^%l")) then
        local iso = next_nth(tonumber(nth), today)
        if iso then return iso, at + 1, false end
    end

    -- "14 January", "14th Jan 2027", "January 14"
    local num = key:match("^(%d%d?)%.?$") or key:match("^(%d%d?)[snrt][tdh]$")
    local month, used = nil, 2
    if num then
        month = MONTHS[(k2:gsub("%.$", ""))]
    elseif MONTHS[(key:gsub("%.$", ""))] then
        num = k2:match("^(%d%d?)$") or k2:match("^(%d%d?)[snrt][tdh]$")
        month = num and MONTHS[(key:gsub("%.$", ""))] or nil
    end
    if num and month then
        if k3:match("^20%d%d$") then
            local iso = ymd(tonumber(k3), month, tonumber(num))
            if iso then return iso, 3, true end
        end
        local iso = upcoming(month, tonumber(num), today)
        if iso then return iso, used, true end
    end
    return nil
end

-- "20 July to 27 July", "20 to 27 July", "20.7.-27.7.": the first and the last day
-- of a stretch that starts at position i, and the words used.
local UNTIL = { to = true, ["until"] = true, till = true, ["-"] = true, ["\226\128\147"] = true }
local function ordered(first, last, today)
    if D.diff(first, last) < 0 then
        -- Under way: "20 to 27 December" typed on the 22nd.
        local y, m, d = D.parse(first)
        first = ymd(y - 1, m, d)
        if not first or D.diff(first, today) > 60 then return nil end
    end
    if D.diff(first, last) < 1 or D.diff(first, last) > 366 then return nil end
    return first, last
end
local function range_at(w, i, today)
    -- Written together, it is read as if it were apart.
    local a, b = w[i].raw:match("^(%d[%d%.]*)%-(%d[%d%.]*)$")
    if not a then a, b = w[i].raw:match("^(%d[%d%.]*)\226\128\147(%d[%d%.]*)$") end
    if not a then
        a, b = w[i].key:match("^(%a+)%-(%a+)$")
        if not a then a, b = w[i].key:match("^(%a+)\226\128\147(%a+)$") end
        if a and not (WEEKDAYS[a] and WEEKDAYS[b]) then a = nil end
    end
    local v, joined = w, 0
    if a then
        v, joined = words_of(a .. " - " .. b), 2
        v[4], i = w[i + 1], 1
    end
    if not v[i + 2] then return nil end
    local first, n = date_at(v, i, today)
    if first and v[i + n] and UNTIL[v[i + n].key] and v[i + n + 1] then
        local last, n2 = date_at(v, i + n + 1, today)
        -- "Monday to Wednesday": the Wednesday after that Monday.
        local from_day, to_day = WEEKDAYS[v[i + n - 1].key], WEEKDAYS[v[i + n + 1].key]
        if from_day and to_day then last = D.add(first, (to_day - from_day) % 7) end
        if last then
            first, last = ordered(first, last, today)
            if first then return first, last, n + 1 + n2 - joined end
        end
    elseif not first and v[i].key:match("^%d%d?%.?$") and UNTIL[v[i + 1].key] then
        local last, n2 = date_at(v, i + 2, today)
        local y, m = D.parse(last)
        first = last and v[i + 2].key:match("^%d") and ymd(y, m, tonumber((v[i].key:match("%d+")))) or nil
        if first then
            first, last = ordered(first, last, today)
            if first then return first, last, 2 + n2 - joined end
        end
    end
    return nil
end

-- "Mon, Tue and Thu": the weekdays named after the one at i, as dates after `first`, and
-- how many words they take. Nothing for a single day.
local function another_day(w, at, joined)
    -- "jonas nights sat sun"
    local last = w[at + 1] == nil or w[at + 1].key:find("^%d") ~= nil or WEEKDAYS[w[at + 1].key] ~= nil
    return joined or w[at - 1].raw:match("[,/]$") or not AMBIGUOUS_DAY[w[at].key] or w[at].raw:match("^%u") or last and WEEKDAYS[w[at - 1].key] ~= nil
end
-- With `today` the third value is the nearest of them, when that is another one than the first
-- named: "Monday and Thursday" on a Tuesday is Thursday and Monday. Days in a row and shifts are
-- those of one week.
ALONE.in_a_week = set_of("shift shifts nights lates earlies late early night nightshift nightshifts oncall call duty next from")
local function more_days(w, i, first, today)
    local out, used, day, last = {}, 1, WEEKDAYS[w[i].key], first
    -- "next week mon tue"
    if w[i].key == "next" and w[i + 1] and w[i + 1].key == "week" and w[i + 2] and WEEKDAYS[w[i + 2].key] then day, used = WEEKDAYS[w[i + 2].key], 3 end
    -- "12 and 19 January": the others were put aside by `tidy`.
    if w[i].more then
        local y, m = D.parse(first)
        for _, d in ipairs(w[i].more) do out[#out + 1] = ymd(y, m, d) end
        used = w[i + 2] and w[i + 2].key:match("^20%d%d$") and 3 or 2
        last = out[#out]
    elseif w[i].key:find("^%d") or MONTHS[w[i].key] then
        used = select(2, date_at(w, i, first)) or 1
    end
    -- "4 Jan, 5 Jan and 7 Jan", "4.1., 5.1. und 7.1."
    while not day and last and w[i + used] and (w[i].more or used > 1 or w[i].key:find("%.$")) do
        local at = (w[i + used].key == "and" or w[i + used].key == "und" or w[i + used].key == "&") and 1 or 0
        if at == 0 and not w[i + used - 1].raw:find(",$") then break end
        local nxt = w[i + used + at]
        local iso, n = nil, 0
        if nxt and (nxt.key:find("^%d%d?%.%d%d?%.$") or nxt.key:find("^%d") and w[i + used + at + 1] and MONTHS[w[i + used + at + 1].key]) then iso, n = date_at(w, i + used + at, last) end
        if not iso or nxt.more or D.diff(last, iso) < 1 then break end
        out[#out + 1] = iso
        last = iso
        used = used + at + n
    end
    while day and w[i + used] do
        local at = (w[i + used].key == "and" or w[i + used].key == "&") and 1 or 0
        local more = w[i + used + at] and WEEKDAYS[w[i + used + at].key]
        if not more or not another_day(w, i + used + at, at == 1) then break end
        out[#out + 1] = D.add(first, (more - day) % 7)
        used = used + at + 1
    end
    local apart = today and day and used < 5 and w[i].key ~= "next" and #out > 0
    for k, iso in ipairs(apart and out or {}) do apart = apart and D.diff(k == 1 and first or out[k - 1], iso) > 1 or false end
    for _, word in ipairs(apart and w or {}) do apart = apart and not ALONE.in_a_week[word.key] or false end
    if apart then
        out[#out + 1] = first
        for k, iso in ipairs(out) do if D.diff(today, iso) > 7 then out[k] = D.add(iso, -7) end end
        table.sort(out)
        return out, used, table.remove(out, 1)
    end
    if #out > 0 then return out, used end
    return nil
end

-- A clock time at position i: "15:30", "3pm", "3:30 pm", "at 9", "9 o'clock", and
-- "9.30" where a time is expected (`dotted`), right after a day. Nobody has a dentist at
-- "3:30" in the night: one to four is the afternoon, and so is "at 6", unless it says am,
-- 03:30 or "early". The third result is true for one that may be either.
--
-- The numbers as they are written: hour, minute, words used, whether it could as well be
-- the afternoon (`open`: no am, pm or leading zero), and whether it has no minutes.
FH.when.PAID = set_of("money cash fee fees pay paid costs cost price deposit euro euros eur \226\130\172")
local function clock_word(w, i, dotted)
    local key = w[i].key
    -- "School money 12.50 Friday": what it costs.
    if key:find("^%d+%.%d%d$") and not (i > 1 and w[i - 1].key == "at") then
        for _, word in ipairs(w) do if FH.when.PAID[word.key] then return nil end end
    end
    local k2 = w[i + 1] and w[i + 1].key or ""
    local at = i > 1 and w[i - 1].key == "at"
    local h, m, half = key:match("^(%d%d?):(%d%d)([ap]?m?)$")
    if not h then h, half = key:match("^(%d%d?)([ap]m)$") end
    -- "bus leaves 7.45"
    local says = i > 1 and (" leaves departs starts begins ends opens closes arrives "):find(" " .. w[i - 1].key .. " ", 1, true)
    if not h and (dotted or at or says) then h, m = key:match("^(%d%d?)%.(%d%d)$") end
    if not h and (k2 == "o'clock" or k2 == "am" or k2 == "pm" or at) then h = key:match("^(%d%d?)$") end
    if not h then return nil end
    local used = k2 == "o'clock" and 2 or 1
    if (half == nil or half == "") and (k2 == "am" or k2 == "pm") then half, used = k2, 2 end
    local open = not h:find("^0") and (half == nil or half == "") and #h == 1 or false
    local bare = m == nil
    h, m = tonumber(h), tonumber(m or 0)
    if half == "am" or half == "pm" then
        if h < 1 or h > 12 then return nil end
        h = h % 12 + (half == "pm" and 12 or 0)
    end
    if h > 23 or m > 59 then return nil end
    return h, m, used, open, bare
end

local time_at
function time_at(w, i, dotted)
    if not w[i] then return nil end
    local key = w[i].key
    local k2 = w[i + 1] and w[i + 1].key or ""
    -- "half past 3", "quarter to 4"
    -- "ten to nine", "twenty past four"
    local minutes_of = key == "half" and 30 or FH.when.MINUTES[key] or nil
    if minutes_of and (k2 == "past" or k2 == "to" and key ~= "half") and w[i + 2] then
        local spelled = FH.when.HOURS[w[i + 2].key]
        local whole, used = time_at({ { key = "at" }, spelled and { key = tostring(spelled) } or w[i + 2], w[i + 3] }, 2)
        if not whole or not whole:find(":00", 1, true) then return nil end
        local minutes = tonumber(whole:sub(1, 2)) * 60 + (k2 == "past" and minutes_of or -minutes_of)
        return string.format("%02d:%02d", math.floor(minutes / 60) % 24, minutes % 60), 2 + used
    end
    -- "at half 4" is half an hour before four, as in "halb vier". The box says so.
    local half = key == "half" and (dotted or i > 1 and (w[i - 1].key == "at" or i + 1 == #w) or FH.when.HOURS[k2] and (i == 1 or WEEKDAYS[w[i + 2] and w[i + 2].key or ""] or w[i + 2] and (w[i + 2].key == "tomorrow" or w[i + 2].key == "on"))) and (FH.when.HOURS[k2] or tonumber((k2:match("^%d%d?$"))))
    if half and half >= 1 and half <= 12 then
        local whole = time_at({ { key = "at" }, { key = tostring(half) } }, 2)
        w.half = { half = w[i].raw .. " " .. w[i + 1].key, hour = whole }
        return string.format("%02d:30", (tonumber(whole:sub(1, 2)) - 1) % 24), 2
    end
    -- "at nine", "at six o'clock"
    if FH.when.HOURS[key] and i > 1 and w[i - 1].key == "at" and not (w[i + 1] and k2 ~= "o'clock" and k2 ~= "am" and k2 ~= "pm" and k2:find("^%a") and not LEAD_WORDS[k2] and not WEEKDAYS[k2] and k2 ~= "tomorrow" and k2 ~= "today") then
        local whole, used = time_at({ { key = "at" }, { key = tostring(FH.when.HOURS[key]) }, w[i + 1] }, 2)
        return whole, used
    end
    if (key == "noon" or key == "midday") and (dotted or i > 1 and w[i - 1].key == "at") then return "12:00", 1 end
    local h, m, used, open, bare = clock_word(w, i, dotted)
    if not h then return nil end
    -- "5:30" is a train as often as a piano lesson: taken as written, and said so.
    local unsure = open and not w.early and not bare and h >= 5 and h <= 6
    if open and not w.early and not unsure and h >= 1 and h <= 6 then h = h + 12 end
    return string.format("%02d:%02d", h, m), used, unsure
end

-- "10-11:30", "9-11", "10:00 - 11:30", "from 9 to 11", "18:30 to 19:45": when it starts,
-- the words used and when it ends; "21:00-6:00" ends the next morning. Without a colon it
-- may as well be pages: then the word before decides.
local NUMBERED = { page = true, pages = true, p = true, chapter = true, chapters = true, exercise = true, exercises = true, ages = true, age = true, size = true, nr = true, no = true }
local DASH = { ["-"] = true, ["\226\128\147"] = true }
-- `loose`: "7 to 8" beside a day is a time without a "from", too.
local function starts_at(w, i, loose)
    if not w[i] then return nil end
    local one = "(%d[%d:%.]*[ap]?m?)"
    local a, b = w[i].key:match("^" .. one .. "%-" .. one .. "$")
    if not a then a, b = w[i].key:match("^" .. one .. "\226\128\147" .. one .. "$") end
    local mid, last, apart = w[i + 1], w[i + 2], 1
    if not a and mid and last and (DASH[mid.key] or UNTIL[mid.key] and (i > 1 and w[i - 1].key == "from" or w[i].key:find(":")
        or w[i].key:match("^%d[%d:%.]*[ap]m$") or last.key:match("^%d[%d:%.]*[ap]m$"))) then
        a, b, apart = w[i].key, last.key, 3
    end
    if not a and mid and last and loose and UNTIL[mid.key] and w[i].key:find("^%d%d?$") and last.key:find("^%d%d?$") then a, b, apart = w[i].key, last.key, 3 end
    -- "between 8 and 12"
    if not a and w[i].key == "between" and last and last.key == "and" and w[i + 3] then a, b, apart = mid.key:match("^" .. one .. "$"), w[i + 3].key:match("^" .. one .. "$"), 4 end
    if not a or not b or i > 1 and NUMBERED[w[i - 1].key] then return nil end
    local pair = words_of("at " .. a .. " at " .. b)
    local h1, m1, _, open1 = clock_word(pair, 2, true)
    local h2, m2, _, open2 = clock_word(pair, 4, true)
    if not h1 or not h2 then return nil end
    local from, to = h1 * 60 + m1, h2 * 60 + m2
    if open1 and h1 >= 1 and h1 <= 6 and not w.early then
        -- "4 to 5" and "6-7:30pm" are the afternoon, "6:00-14:00" and "6-2" a shift.
        if open2 and h2 < 10 and to > from then
            from, to = from + 720, to + 720
        elseif not open2 and to < 1320 and to > from + 720 and b:find("pm") then
            from = from + 720
        end
    end
    -- "9-1" ends after lunch.
    if to <= from and open2 and from <= 780 and to + 720 > from and to < 720 then to = to + 720 end
    if to == from or to < from and (from < 1020 or to > 720) then return nil end
    local function text(at) return string.format("%02d:%02d", math.floor(at / 60), at % 60) end
    return text(from), apart, text(to)
end
-- "Thursday 10" and "Friday 10 to 11": the number behind the day, at the end of the line.
-- "Sat 9 with the Bergers", "Sun 11 at Helga's": a bare hour stands before one of these, too.
ALONE.behind_hour = set_of("with at until till")
local hour_at
function hour_at(w, i)
    if w[i + 1] and ALONE.behind_hour[w[i + 1].key] and w[i].key:find("^%d%d?$") and not w[i].raw:find("%D") then return hour_at({ w[i] }, 1) end
    local pair = {}
    for k = i, #w do pair[#pair + 1] = w[k].key end
    local a, b = table.concat(pair, " "):match("^(%d%d?) ?[%-t]o? ?(%d%d?)$")
    local one = #pair == 1 and pair[1]:match("^%d%d?$")
    if not a and not one or tonumber(a or one) < 1 or tonumber(a or one) > 23 then return nil end
    if one then return time_at(words_of("at " .. one), 2), 1 end
    local from, _, to = starts_at(words_of("from " .. a .. " to " .. b), 2)
    return from, #pair, to
end

-- "in March": the first of it, or today when it is under way.
-- "at the end of January": its last day, or the last of them that is to come.
local month_at
function month_at(w, i, today)
    -- "by the end of the month", "the end of next week"
    local function word(n) return w[i + n] and w[i + n].key or "" end
    if w[i].key == "end" and word(1) == "of" then
        local at = (word(2) == "the" or word(2) == "this" or word(2) == "next") and 3 or 2
        local y, m = D.parse(today)
        if word(2) == "next" then m = m + 1 end
        if m > 12 then
            y = y + 1
            m = 1
        end
        if word(at) == "month" then return D.fmt(y, m, D.days_in_month(y, m)), at + 1 end
        if word(at) == "week" then return D.add(D.week_start(today), word(2) == "next" and 13 or 6), at + 1 end
        if word(at) == "year" and at == 3 and word(2) ~= "next" then return D.fmt(D.parse(today), 12, 31), 4 end
    end
    local of = w[i].key == "end" and w[i + 1] and w[i + 1].key == "of" and w[i + 2] and MONTHS[w[i + 2].key]
    if of then
        local y, m = D.parse(today)
        if of < m then y = y + 1 end
        return D.fmt(y, of, D.days_in_month(y, of)), 3
    end
    -- "by March": before it begins.
    local by = i > 1 and (w[i].key == "by" or w[i].key == "before")
    local month = (w[i].key == "in" or by) and w[i + 1] and MONTHS[w[i + 1].key]
    -- "renew passport theo feb": the month alone, at the end of the line.
    if not month and i == #w and #w > 2 and (" jan feb apr aug sep sept oct nov dec january february august september october november december "):find(" " .. w[i].key .. " ", 1, true)
        and not w[i - 1].key:find("^%d%d?%.?$") and not (" in by before after since last until till from end of every each "):find(" " .. w[i - 1].key .. " ", 1, true) then return month_at({ { key = "in" }, w[i] }, 1, today), 1 end
    if not month or by and w[i + 2] and w[i + 2].key:find("^%d%d?$") then return nil end
    local y, m = D.parse(today)
    local said = w[i + 2] and w[i + 2].key:match("^20%d%d$")
    if month == m and (not said or tonumber(said) == y) then return today, said and 3 or 2 end
    local first = D.fmt(tonumber(said) or (month < m and y + 1 or y), month, 1)
    -- "before March" is the last of February.
    return w[i].key == "before" and D.add(first, -1) or first, said and 3 or 2
end
local function clock_at(w, i, dotted) return time_at(w, i, dotted) or starts_at(w, i) end

-- "every week", "every 2 weeks", "every other week", "every Tuesday", "weekly".
-- Returns the frequency, the words used and, for a weekday, its first date and those
-- of the other weekdays named with it.
local ADVERBS = { annually = "yearly", daily = "daily", weekly = "weekly", fortnightly = "biweekly", biweekly = "biweekly", ["bi-weekly"] = "biweekly", monthly = "monthly", quarterly = "quarterly", yearly = "yearly" }
local EVERY_DAYS = { ["4"] = "four_day", four = "four_day", ["5"] = "five_day", five = "five_day", ["6"] = "six_day", six = "six_day", ["7"] = "weekly", seven = "weekly", ["10"] = "ten_day", ten = "ten_day", ["14"] = "biweekly", ["21"] = "three_weekly", ["28"] = "four_weekly" }
local EVERY_WEEKS = { ["3"] = "three_weekly", three = "three_weekly", third = "three_weekly", ["3rd"] = "three_weekly", ["4th"] = "four_weekly", ["4"] = "four_weekly", four = "four_weekly", fourth = "four_weekly",
    ["5"] = "five_weekly", five = "five_weekly", ["6"] = "six_weekly", six = "six_weekly", ["8"] = "eight_weekly", eight = "eight_weekly" }
local WORKDAYS = { weekday = true, weekdays = true, workday = true, workdays = true, ["school-day"] = true }
-- "mondays" is every Monday, and so are "mons" and "sats".
local function plural_day(key) return (key:match("days$") or key == "mons" or key == "fris" or key == "sats" or key == "suns") and WEEKDAYS[key:sub(1, -2)] end
-- "weekly on Mondays", "every week on Thursdays", "biweekly Friday" are "every Monday" and
-- "every other Friday", and "every Mon-Fri" is every weekday. Changes `w`.
local function plain_rhythm(w)
    local function put(i, n, words)
        for _ = 1, n do table.remove(w, i) end
        for k, word in ipairs(words) do table.insert(w, i + k - 1, { raw = word, key = word:gsub(",$", "") }) end
    end
    for i = 1, #w do
        local key, n, other = w[i] and w[i].key or "", 0, false
        local every = key == "every" or key == "each"
        local k2, k3 = w[i + 1] and w[i + 1].key or "", w[i + 2] and w[i + 2].key or ""
        if key == "weekly" then n = 1 elseif ADVERBS[key] == "biweekly" then n, other = 1, true
        elseif every and k2 == "week" then n = 2
        elseif every and (k2 == "other" or k2 == "2" or k2 == "two" or k2 == "second") and k3:find("^weeks?$") then n, other = 3, true end
        -- "Descale the kettle 6 weeks after last time" is every 6 weeks.
        if i > 1 and (key:find("^%d%d?$") or key == "a" or key == "one" or EVERY_WEEKS[key] or key == "two") and k2:find("^[dwmy]%a+$") and k3 == "after" then
            local unit, k = k2:match("^(day)s?$") or k2:match("^(week)s?$") or k2:match("^(month)s?$") or k2:match("^(year)s?$"), i + 3
            if w[k] and w[k].key == "the" then k = k + 1 end
            if unit and w[k] and (w[k].key == "last" or w[k].key == "previous") then
                if w[k + 1] and (w[k + 1].key == "time" or w[k + 1].key == "one") then k = k + 1 end
                local one = key == "a" or key == "one" or key == "1"
                put(i, k - i + 1, one and { "every", unit } or { "every", key, unit .. "s" })
            end
        end
        local at = i + n + (w[i + n] and w[i + n].key == "on" and 1 or 0)
        local day = n > 0 and w[at] and (WEEKDAYS[w[at].key] and w[at].key or plural_day(w[at].key) and w[at].key:sub(1, -2))
        if day then
            local comma = w[at].raw:find(",$") and "," or ""
            put(i, at - i + 1, other and { "every", "other", day .. comma } or { "every", day .. comma })
        end
        -- "every Mon-Fri", "every Mon to Fri", "every Monday to Thursday"
        local a, b = nil, nil
        if every then a, b = k2:gsub("\226\128\147", "-"):match("^(%a+)%-(%a+)$") end
        local used = 2
        if every and not a and (k3 == "to" or k3 == "-" or k3 == "until" or k3 == "\226\128\147") and w[i + 3] then a, b, used = k2, w[i + 3].key, 4 end
        local from, to = a and WEEKDAYS[a], b and WEEKDAYS[b]
        if from and to and from ~= to then
            from = from % 7
            to = to % 7
            if from == 1 and to == 5 then put(i, used, { "every", "weekday" }) else
                local days = { "every" }
                for k = 0, (to - from) % 7 do
                    local name = D.weekday_name(D.add("2024-01-07", (from + k) % 7)):lower()
                    days[#days + 1] = name .. (k < (to - from) % 7 and "," or "")
                end
                put(i, used, days)
            end
        end
    end
end
local PARTS = { morning = true, afternoon = true, evening = true, night = true }
local UNITS = { day = "daily", morning = "daily", afternoon = "daily", evening = "daily", night = "daily", week = "weekly", month = "monthly", year = "yearly", fortnight = "biweekly" }
-- "the first Monday of the month", "every last Friday": the rhythm, the words used and
-- the next such day.
local NTH = { first = 1, ["1st"] = 1, second = 2, ["2nd"] = 2, third = 3, ["3rd"] = 3, fourth = 4, ["4th"] = 4, last = 0 }
local function nth_weekday(w, i, today)
    local at = (w[i].key == "every" or w[i].key == "each") and 1 or 0
    local nth, day = w[i + at] and NTH[w[i + at].key], w[i + at + 1] and WEEKDAYS[w[i + at + 1].key]
    -- "every 1st and 3rd Thursday"
    local joint = nth and w[i + at + 1] and (w[i + at + 1].key == "and" or w[i + at + 1].key == "&")
    local other = joint and w[i + at + 3] and NTH[w[i + at + 2].key]
    if other then day = WEEKDAYS[w[i + at + 3].key] end
    if not nth or not day then return nil end
    local used = at + (other and 4 or 2)
    local pos = i + used
    if w[pos] and w[pos].key == "of" then pos = pos + 1 end
    if w[pos] and (w[pos].key == "the" or w[pos].key == "every" or w[pos].key == "each") then pos = pos + 1 end
    if w[pos] and w[pos].key == "month" then
        used = pos + 1 - i
    elseif at == 0 or nth > 1 and not other then
        return nil
    end
    local y, m = D.parse(today)
    local function coming(n)
        local iso = D.month_weekday(y, m, day, n)
        return D.diff(today, iso) < 0 and D.month_weekday(m == 12 and y + 1 or y, m % 12 + 1, day, n) or iso
    end
    if other and other > 0 and nth > 0 then
        local a, b = coming(nth), coming(other)
        if D.diff(a, b) < 0 then
            local later = a
            a = b
            b = later
        end
        return "month_weekday", used, a, { b }
    end
    if other then return nil end
    return nth == 0 and "month_last" or "month_weekday", used, coming(nth)
end

-- "the last day of every month", "end of each month", "every last day of the month": the words
-- used and the next last day. A round on the 31st is on the last day of a shorter month, so the
-- series has to begin in one with 31 days.
local function month_end(w, i, today)
    local function word(n) return w[n] and w[n].key or "" end
    local at, every = i, false
    if word(at) == "every" or word(at) == "each" then
        every = true
        at = at + 1
        -- "every month at the end"
        if word(at) == "month" and word(at + 1) == "at" and word(at + 2) == "the" and word(at + 3) == "end" then at = at + 3 end
    elseif word(at) == "the" and (word(at + 1) == "end" or word(at + 1) == "last") then
        at = at + 1
    end
    if word(at) == "end" then at = at + 1 elseif word(at) == "last" and word(at + 1) == "day" then at = at + 2 else return nil end
    if word(at) == "of" then
        at = at + 1
        if word(at) == "every" or word(at) == "each" then
            every = true
            at = at + 1
        elseif word(at) == "the" or word(at) == "a" then
            at = at + 1
        end
        if word(at) ~= "month" then return nil end
        at = at + 1
    elseif word(at - 2) ~= "the" or word(at - 3) ~= "at" then
        return nil
    end
    if not every then return nil end
    local y, m = D.parse(today)
    while D.days_in_month(y, m) < 31 do m = m + 1 end
    return at - i, D.fmt(y, m, 31)
end

local OFTEN = { day = "daily", week = "weekly", month = "monthly", year = "yearly", fortnight = "biweekly" }
local function repeat_at(w, i, today)
    local key = w[i].key
    local long, last = month_end(w, i, today)
    if long then return "monthly", long, last end
    -- "once a week"
    if key == "once" and w[i + 2] and (w[i + 1].key == "a" or w[i + 1].key == "per" or w[i + 1].key == "every") and OFTEN[w[i + 2].key] then return OFTEN[w[i + 2].key], 3 end
    -- "on weekends" is both days of it.
    if key == "weekends" and not (i > 1 and (w[i - 1].key == "no" or w[i - 1].key == "except" or w[i - 1].key == "not")) then
        local sat, sun = D.add(today, (6 - D.weekday(today)) % 7), D.add(today, -D.weekday(today) % 7)
        return "weekly", 1, sat < sun and sat or sun, { sat < sun and sun or sat }
    end
    local often, words, nearest, too = nth_weekday(w, i, today)
    if often then return often, words, nearest, too end
    -- "on the 1st of every month", "every month on the 1st"
    local function monthly(pos)
        -- "Rent first of every month"
        if w[pos] and w[pos].key == "first" then return next_nth(1, today) end
        local d = w[pos] and (w[pos].key:match("^(%d%d?)[snrt][tdh]$") or w[pos].key:match("^(%d%d?)%.$"))
        d = tonumber(d)
        return d and next_nth(d, today)
    end
    if monthly(i) and w[i + 1] then
        local at = w[i + 1].key == "of" and 2 or 1
        local every, unit = w[i + at], w[i + at + 1]
        if every and unit and (every.key == "every" or every.key == "each") and unit.key == "month" then
            return "monthly", at + 2, monthly(i)
        end
    end
    if (key == "every" or key == "each") and w[i + 1] and w[i + 1].key == "month" and w[i + 2] and w[i + 2].key == "on" then
        local at = w[i + 3] and w[i + 3].key == "the" and 4 or 3
        if monthly(i + at) then return "monthly", at + 1, monthly(i + at) end
    end
    -- "every 1st", "every 15th of the month", and not "every 2nd Wednesday" or "every 3rd week"
    if key == "every" or key == "each" then
        local nth, behind = monthly(i + 1), w[i + 2] and w[i + 2].key or ""
        if nth and w[i + 1].key ~= "first" and not (WEEKDAYS[behind] or plural_day(behind) or MONTHS[behind] or behind:find("^days?$") or behind:find("^week") or behind:find("^months?$")) then
            local of = behind == "of" and w[i + 3] and (w[i + 3].key == "month" and 4 or w[i + 4] and w[i + 4].key == "month" and 5)
            return "monthly", of or 2, nth
        end
    end
    if ADVERBS[key] then return ADVERBS[key], 1 end
    if key == "weekdays" or key == "workdays" then return "weekdays", 1, D.next_repeat("2000-01-03", "weekdays", today) end
    local bare = plural_day(key)
    if not bare and key ~= "every" and key ~= "each" then return nil end
    local k2 = w[i + 1] and w[i + 1].key or ""
    local k3 = w[i + 2] and w[i + 2].key or ""
    if not bare then
        -- "the first Monday of every month" is a rhythm the hub does not have.
        if k2 == "month" and i > 1 and w[i - 1].key == "of" then return nil end
        -- "every morning" leaves the morning to be read as a part of the day.
        if UNITS[k2] then return UNITS[k2], PARTS[k2] and 1 or 2 end
        if WORKDAYS[k2] then return "weekdays", 2, D.next_repeat("2000-01-03", "weekdays", today) end
        if k2 == "weekend" then return "weekly", 2, D.add(today, (6 - D.weekday(today)) % 7) end
        if EVERY_WEEKS[k2] and k3:match("^weeks?$") then return EVERY_WEEKS[k2], 3 end
    end
    local other = not bare and (k2 == "other" or k2 == "second" or k2 == "2nd" or k2 == "2" or k2 == "two")
    if other and (k3 == "week" or k3 == "weeks") then return "biweekly", 3 end
    if other and k3 == "weekend" then return "biweekly", 3, D.add(today, (6 - D.weekday(today)) % 7) end
    if other and (k3 == "day" or k3 == "days") then return "other_day", 3 end
    if (k3 == "day" or k3 == "days") and (k2 == "3" or k2 == "three" or k2 == "third" or k2 == "3rd") then return "third_day", 3 end
    if k3 == "days" and EVERY_DAYS[k2] then return EVERY_DAYS[k2], 3 end
    if (k3 == "months" or k3 == "month") and (other or k2 == "2" or k2 == "two") then return "two_monthly", 3 end
    if other and (k3 == "year" or k3 == "years") then return "two_yearly", 3 end
    if k2 == "school" and (k3 == "day" or k3 == "days") then return "weekdays", 3, D.next_repeat("2000-01-03", "weekdays", today) end
    -- "Theo's birthday every 3 March"
    if not bare and (k2:find("^%d") and MONTHS[k3] or MONTHS[k2] and k3:find("^%d")) then
        local iso, n = date_at(w, i + 1, today)
        if iso then return "yearly", n + 1, iso end
    end
    if k2 == "quarter" then return "quarterly", 2 end
    if k2 == "half-year" or k2 == "halfyear" then return "half_yearly", 2 end
    if k2 == "half" and k3 == "year" then return "half_yearly", 3 end
    if k3 == "months" and (k2 == "3" or k2 == "three") then return "quarterly", 3 end
    if k3 == "months" and (k2 == "6" or k2 == "six") then return "half_yearly", 3 end
    -- "every third Wednesday" is counted in weeks, like "every 2nd Wednesday".
    local weeks = not bare and EVERY_WEEKS[k2] and WEEKDAYS[k3]
    if weeks then return EVERY_WEEKS[k2], 3, D.add(today, (weeks - D.weekday(today)) % 7) end
    local day = bare or WEEKDAYS[other and k3 or k2] or plural_day(k2)
    if day then
        local used, also = bare and 1 or other and 3 or 2, {}
        -- "and Thursday", ", Thursday"
        while w[i + used] do
            local at = (w[i + used].key == "and" or w[i + used].key == "&") and 1 or 0
            local named = w[i + used + at] and w[i + used + at].key
            local more = named and (WEEKDAYS[named] or plural_day(named))
            if not more or not another_day(w, i + used + at, at == 1) then break end
            also[#also + 1] = D.add(today, (more - D.weekday(today)) % 7)
            used = used + at + 1
        end
        -- The next one first, whichever is named first.
        also[#also + 1] = D.add(today, (day - D.weekday(today)) % 7)
        table.sort(also)
        local nearest_day = table.remove(also, 1)
        return other and "biweekly" or "weekly", used, nearest_day, #also > 0 and also or nil
    end
    return nil
end

-- "every 3 days" is no repeat the hub knows: say so.
local function unknown_repeat(w)
    for i, word in ipairs(w) do
        local k2 = w[i + 1] and w[i + 1].key or ""
        -- "twice a week", "3 times a month"
        local n = (word.key == "once" or word.key == "twice" or word.key:find("^%dx$")) and i + 1 or (k2 == "times" or k2 == "x") and i + 2 or #w + 1
        if w[n + 1] and (w[n].key == "a" or w[n].key == "per") and (w[n + 1].key == "week" or w[n + 1].key == "month" or w[n + 1].key == "year") then
            if w[n + 1].key ~= "week" then return "The hub cannot repeat “" .. word.raw .. (n == i + 2 and (" " .. w[i + 1].raw) or "") .. " a " .. w[n + 1].key .. "”, so this is added once." end
            return "Which days? Write them, for example “every Monday and Thursday”, or choose under Repeats. So far it is added once."
        end
        if word.key == "every" and k2 == "month" then return "The hub cannot repeat a weekday of the month, so this is added once." end
        if word.key == "every" and (k2 == "other" or k2:match("^%d+$") or NUMBERS[k2]) then
            local said = "every " .. k2 .. (w[i + 2] and (" " .. w[i + 2].key) or "")
            return "The hub cannot repeat “" .. said .. "”, so this is added once."
        end
    end
    return nil
end

-- "31 feb", "until summer", or "45.12" beside a time: a day somebody meant and nobody
-- can read. Returns the words, or nil.
local MOVABLE = { easter = true, whitsun = true, pentecost = true, carnival = true, advent = true, thanksgiving = true, ramadan = true, eid = true, hanukkah = true }
local GERMAN_DAY = { montag = true, dienstag = true, mittwoch = true, donnerstag = true, freitag = true, samstag = true, sonntag = true, heute = true, morgen = true, ["\195\188bermorgen"] = true }
local function unread_day(w, timed, again)
    for i, word in ipairs(w) do
        local nxt = w[i + 1]
        if not again and MOVABLE[word.key] and i > 1 and FEAST_LEAD[w[i - 1].key] then return word.raw end
        if not again and GERMAN_DAY[word.key] then return word.raw end
        if timed and not again and WEEKDAYS[word.key] and not AMBIGUOUS_DAY[word.key] then return word.raw end
        if nxt and (word.key:match("^%d%d?%.?$") or word.key:match("^%d%d?[snrt][tdh]$")) and MONTHS[nxt.key] then return word.raw .. " " .. nxt.key end
        if timed and word.key:match("^%d%d?[%./]%d%d?[%./]?%d*$") then return word.key end
        if again and nxt and word.key == "until" then return word.key .. " " .. nxt.key end
    end
    return nil
end

-- The word of a line that looks like a day or a month and is none that was read: "wdnsday",
-- "satu", "14 janu", or "fr" before a number. `named` says which words are people. Asked for
-- when the line has a time and no day: it would be today, and nobody said so.
function FH.when.like_day(w, named)
    local days = { "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "tomorrow", "tonight" }
    for i, word in ipairs(w) do
        local key, before = word.key:gsub("%p+$", ""), w[i - 1] and w[i - 1].key or ""
        if GERMAN_DAY[key] then return word.raw end
        if key:find("^%a%a+$") and not named(key) and not OTHER_WORD[key] and not WEEKDAYS[key] then
            if (" mo tu th fr sa su di mi do so "):find(" " .. key .. " ", 1, true) and w[i + 1] and w[i + 1].key:find("^%d")
                -- "14 Uhr Team Mo", and not "3pm or so"
                or i == #w and #w > 2 and (" mo mi fr "):find(" " .. key .. " ", 1, true) then return word.raw end
            for _, day in ipairs(days) do
                -- "Toni" is somebody.
                if #key > (day == "tonight" and 4 or 3) and day:sub(1, #key) == key then return word.raw end
                if key:sub(1, 1) == day:sub(1, 1) and (not key:find("[aeiou]") and #key > 3 and key == day:gsub("[aeiou]", "") or #key > 5 and #day > 7 and FH.week.apart(key, day) <= 2) then return word.raw end
            end
            for month in pairs(before:find("^%d%d?%.?$") and #key > 2 and not MONTHS[key] and MONTHS or {}) do
                if #month > 6 and (month:sub(1, #key) == key or #key > 4 and key:sub(1, 1) == month:sub(1, 1) and FH.week.apart(key, month) <= 2) then return word.raw end
            end
        end
    end
    return nil
end

-- What has the look of a time or a day and is still in the name: "25:00", "at half past".
-- Said, so that nobody believes it was understood.
ALONE.paid = set_of("pay transfer buy costs for eur euro euros size owe owes tip cost price")
ALONE.around = set_of("before by after around about till til until ca approx")
local function left_over(w, dated)
    for i, word in ipairs(w) do
        local nxt = w[i + 1] and w[i + 1].key or ""
        if word.key:find("^%d%d?:%d%d") or word.key:find("^%d%d?%.?%d?%d?[ap]m$") then return word.key, "time" end
        if word.key:find("^%d+%.%d%d$") then for _, one in ipairs(w) do if FH.when.PAID[one.key] then return nil end end end
        -- "Pick up the coat 14.30 Friday", and not "pay 14.30" or "1.50 m".
        if dated and word.key:find("^[012]?%d%.[0-5][05]$") and not ALONE.measures[nxt] and not ALONE.paid[w[1].key] and not ALONE.paid[w[i - 1] and w[i - 1].key or ""] and not FH.week.is_unit(nxt) then return word.key, "time" end
        if ALONE.around[word.key] and i == #w - 1 and nxt:find("^%d%d?$") and tonumber(nxt) <= 24 then return word.key .. " " .. nxt, "time" end
        if word.key == "from" and nxt:find("^%d%d?$") and w[i + 2] and (w[i + 2].key == "until" or w[i + 2].key == "to") and w[i + 3] then return "from " .. nxt .. " " .. w[i + 2].key .. " " .. w[i + 3].key, "time" end
        if word.key == "half" and (nxt == "past" or tonumber(nxt) or i > 1 and w[i - 1].key == "at") or nxt == "o'clock" then return word.key .. " " .. nxt, "time" end
        if i > 1 and w[i - 1].key == "since" then return nil end
        if word.key == "tomorrow" or GERMAN_DAY[word.key] or i > 1 and WEEKDAYS[word.key] and not AMBIGUOUS_DAY[word.key] and w[i - 1].key ~= "for" then return word.raw:gsub("%p+$", ""), "day" end
    end
    return nil
end

-- Writes a line's days and times the way the readers below expect them: "Fri 25 Dec" is
-- 25 December, "3.30pm", "15h30" and "Friday 1530" are times, and "remind me Friday to call"
-- is "remind me to call Friday". Changes `w`.
-- "19 Uhr", "14-16h", "3 oclock" and "15 h" behind a day, as the clock writes them.
function FH.when.clocks(w, today)
    local function set(word, text)
        word.key = text
        word.raw = text .. (word.raw:match("[,;]$") or "")
    end
    for i = 1, #w do
        if not w[i] then break end
        -- "School closes 12 on fri"
        local ahead = w[i + 1] and w[i + 1].key == "on" and i + 2 or i + 1
        if i > 1 and (" closes starts ends opens finishes begins "):find(" " .. w[i - 1].key .. " ", 1, true) and w[i].key:find("^%d%d?$") and (not w[ahead] or date_at(w, ahead, today)) then set(w[i], w[i].key .. ":00") end
        local key, nxt = w[i].key:gsub("\226\128\147", "-"), w[i + 1] and w[i + 1].key:gsub("%.$", "") or ""
        if nxt:find("^o.*clock$") and key:find("^%d%d?$") then set(w[i + 1], "o'clock") end
        local glued = key:match("^(%d%d?)o.*clock$")
        if glued then
            set(w[i], glued)
            table.insert(w, i + 1, { raw = "o'clock", key = "o'clock" })
        end
        -- "2 h" may be how long it takes; behind a day or a range it is the clock.
        local uhr = nxt == "uhr" or nxt == "h" and (key:find("%-") or i > 1 and (date_at(w, i - 1, today) ~= nil or w[i - 1].key == "at" or w[i - 1].key:find("%.$") ~= nil))
        local bare = key:gsub("uhr$", "h")
        local a, b = bare:match("^(%d[%d%.:]*)h?%-(%d[%d%.:]*)h$")
        if not a and uhr then a, b = key:match("^(%d[%d%.:]*)h?%-(%d[%d%.:]*)$") end
        local one = not a and (uhr and key:match("^%d%d?[%.:]?%d?%d?$") or key ~= bare and bare:match("^(%d%d?[%.:]?%d?%d?)h$"))
        local function full(t) return (t:gsub("%.", ":"):gsub("^%d%d?$", "%0:00")) end
        if a or one then
            if uhr then table.remove(w, i + 1) end
            local minutes = one and uhr and w[i + 1] and w[i + 1].key:match("^[0-5]%d$")
            if minutes and one:find("^%d%d?$") then
                one = one .. ":" .. minutes
                table.remove(w, i + 1)
            end
            set(w[i], a and full(a) .. "-" .. full(b) or full(one))
            -- "14 bis 16 Uhr", "um 19 Uhr"
            if one and i > 2 and (w[i - 1].key == "bis" or w[i - 1].key == "to" or w[i - 1].key == "-") and w[i - 2].key:find("^%d%d?$") then
                set(w[i - 2], full(w[i - 2].key))
                set(w[i - 1], "to")
            elseif i > 1 and w[i - 1].key == "um" then
                set(w[i - 1], "at")
            end
        end
    end
end
local function tidy(w, today)
    FH.when.clocks(w, today)
    -- "4,5,6 January", "4, 5 and 6 January", "4 5 6 January" are a stretch, "12 and 19
    -- January" two days. "9 10 January" may be nine o'clock.
    for i = #w - 1, 1, -1 do
        if w[i].key:match("^%d%d?,[%d,]*%d$") and MONTHS[w[i + 1].key] then
            local at = i
            -- The host's Lua cannot call a method on a field of a call in the head of a loop.
            local list = table.remove(w, i).key
            for d in list:gmatch("%d+") do
                table.insert(w, at, { raw = d .. ",", key = d })
                at = at + 1
            end
        end
    end
    for i = 1, #w do
        if not w[i] then break end
        local days, at, bare = {}, i, false
        while w[at] and w[at].key:match("^%d%d?%.?$") do
            days[#days + 1] = tonumber((w[at].key:match("%d+")))
            if #days > 1 and days[#days] <= days[#days - 1] then break end
            local comma, nxt = w[at].raw:find(",$"), w[at + 1] and w[at + 1].key
            at = at + 1
            if nxt == "and" or nxt == "&" then at = at + 1 elseif not comma and nxt and nxt:match("^%d") then bare = true end
        end
        local n = #days
        local run = n > 1 and days[n] - days[1] == n - 1
        -- "30, 31 Dec and 1 Jan" goes on after the month.
        if run and n == 2 and w[at + 1] and w[at + 2] and w[at + 3] and w[at + 1].key == "and" and w[at + 2].key:find("^%d%d?$") and MONTHS[w[at + 3].key] then run = false end
        if n > 1 and w[at] and MONTHS[w[at].key] and days[n] > days[n - 1] and (not bare or n > 2 and run) then
            for _ = i + 1, at - 1 do table.remove(w, i + 1) end
            w[i].raw = tostring(days[1]) .. (run and ("-" .. days[n]) or "")
            w[i].key = w[i].raw
            if not run then
                table.remove(days, 1)
                w[i].more = days
            end
        end
    end
    -- "this afternoon" is today, "the weekend" the coming one.
    for i = 1, #w do
        local nxt = w[i + 1] and w[i + 1].key or ""
        if w[i].key == "this" and not (i > 1 and w[i - 1].key == "since") and (nxt == "morning" or nxt == "afternoon" or nxt == "evening") and #w > 2 then w[i].key = "today" end
        if w[i].key == "weekend" and (i == 1 and w[i].raw:find(":$") or i > 1 and w[i - 1].key == "on") then
            table.insert(w, i, { raw = "this", key = "this" })
        end
        if not w[i + 1] then break end
    end
    for i = #w - 1, 1, -1 do
        local nxt = w[i + 1].key
        -- "sat 26.12" and "dentist fri 8.1", where "fri 10.10" may be a time.
        local d, m = w[i + 1].raw:match("^(%d%d?)%.(%d%d?)$")
        local iso = WEEKDAYS[w[i].key] and d and date_at(w, i + 1, today)
        if iso and (tonumber(d) > 23 or #m == 1 or WEEKDAYS[w[i].key] % 7 == D.weekday(iso)) then
            w[i + 1].raw = w[i + 1].raw .. "."
        end
        if WEEKDAYS[w[i].key] and (nxt:find("^%d") or MONTHS[nxt]) and not (i > 1 and (w[i - 1].key == "every" or w[i - 1].key == "each")) then
            local on, _, certain = date_at(w, i + 1, today)
            if on and certain then
                -- "Fri 2 Jan" in a year in which that is a Saturday.
                if (WEEKDAYS[w[i].key] - D.weekday(on)) % 7 ~= 0 then w.odd = "“" .. w[i].raw .. "” does not fit: that is " .. D.long(on) .. "." end
                table.remove(w, i)
            end
        end
    end
    for i, word in ipairs(w) do
        local h, m, half = word.key:match("^(%d%d?)[%.h](%d%d)([ap]m)$")
        if not h and word.key:find("h", 1, true) then h, m = word.key:match("^(%d%d?)h(%d?%d?)$") end
        if not h and i > 1 and (date_at(w, i - 1, today) or w[i - 1].key == "at" or i > 2 and select(2, date_at(w, i - 2, today)) == 2) then
            h, m = word.key:match("^([012]?%d)([0-5]%d)$")
            if h and (tonumber(h) > 23 or word.key:find("^20") and not WEEKDAYS[w[i - 1].key]) then h = nil end
        end
        if h then
            word.key = h .. ":" .. (m == "" and "00" or m) .. (half or "")
            word.raw = word.key
        end
    end
    if #w > 4 and w[1].key == "remind" and w[3].key ~= "to" then
        local from = LEAD_WORDS[w[3].key] and 4 or 3
        local iso, n = date_at(w, from, today)
        local stop = iso and from + n
        local at, used = nil, 0
        if stop and w[stop] and w[stop].key ~= "to" then at, used = time_at(w, stop, true) end
        if at then stop = stop + used elseif stop and w[stop] and w[stop].key == "at" then
            at, used = time_at(w, stop + 1, true)
            stop = at and stop + 1 + used or stop
        end
        if stop and w[stop] and w[stop].key == "to" and w[stop + 1] then
            local moved = {}
            for _ = 3, stop - 1 do moved[#moved + 1] = table.remove(w, 3) end
            for _, word in ipairs(moved) do w[#w + 1] = word end
        end
    end
end

-- "Saturday 18:00 to Sunday 10:00": both ends of one stay, and the words they take.
local function stay_at(w, i, today)
    local first, n = date_at(w, i, today)
    if not first or not w[i + n] then return nil end
    local at = i + n + (w[i + n].key == "at" and 1 or 0)
    local from, n1 = time_at(w, at, true)
    local mid = from and at + n1
    if not mid or not w[mid] or not (UNTIL[w[mid].key]) or not w[mid + 1] then return nil end
    local last, n2 = date_at(w, mid + 1, today)
    if not last then return nil end
    if WEEKDAYS[w[mid + 1].key] and D.diff(first, last) < 0 then last = D.add(last, 7) end
    if D.diff(first, last) < 1 or D.diff(first, last) > 60 then return nil end
    local stop = mid + 1 + n2
    if w[stop] and w[stop].key == "at" then stop = stop + 1 end
    local to, n3 = nil, 0
    if w[stop] then to, n3 = time_at(w, stop, true) end
    return { first = first, last = last, from = from, to = to, used = (to and stop + n3 or mid + 1 + n2) - i }
end

-- "for 10 weeks", "10 times", behind a rhythm: how many rounds, and where it stands.
local function rounds_at(w, i, freq)
    local n = w[i].key == "for" and w[i + 1] and tonumber((w[i + 1].key:match("^%d+$"))) or nil
    local unit = n and w[i + 2] and w[i + 2].key or ""
    if n and n >= 2 and n <= 366 then
        if unit == "times" then return { rounds = n }, 3 end
        if unit == "days" then return { days = n }, 3 end
        if unit == "weeks" then return { days = 7 * n }, 3 end
        if unit == "months" and n <= 60 then return { months = n }, 3 end
    end
    n = tonumber((w[i].key:match("^%d+$")))
    if freq and n and n >= 2 and n <= 366 and w[i + 1] and w[i + 1].key == "times" then return { rounds = n }, 2 end
    return nil
end

-- Easter Sunday, which is on another day every year.
function FH.when.easter(y)
    local floor = math.floor
    local a, b, c = y % 19, floor(y / 100), y % 100
    local h = (19 * a + b - floor(b / 4) - floor((b - floor((b + 8) / 25) + 1) / 3) + 15) % 30
    local l = (32 + 2 * (b % 4) + 2 * floor(c / 4) - h - c % 4) % 7
    local n = h + l - 7 * floor((a + 11 * h + 22 * l) / 451) + 114
    return floor(n / 31), n % 31 + 1
end

-- A time gone by that is no single day: "February 2024", "in August", "Christmas 2024",
-- "last summer", "2019". A year may stand apart from the rest: "Christmas at Helga's 2024".
-- Returns { day, said, year, months } or, for a feast, { day, said, year, near }: the day it is
-- kept under, a feast's own and otherwise one in the middle, or today while that month
-- is under way; the words; the year when they name it; and which days of a photo fit
-- (FH.capture.fits). nil without one, and for a time to come.
ALONE.seasons = { spring = { 4, 3, 5 }, summer = { 7, 6, 8 }, autumn = { 10, 9, 11 }, fall = { 10, 9, 11 }, winter = { 1, 12, 2 } }
ALONE.behind_year = set_of("in at on with by and & to we the when from near our my - \226\128\147")
ALONE.in_it, ALONE.on_it = set_of("in last this during"), set_of("on at over last")
function FH.when.around(w, today)
    local now = D.parse(today)
    local function year_at(i)
        local y = w[i] and tonumber((w[i].key:match("^([12]%d%d%d)%.*$")))
        if not y or y < 1900 or y > now then return nil end
        -- "2000 piece puzzle" is none.
        return (not w[i + 1] or w[i].raw:find("%p$") or ALONE.behind_year[w[i + 1].key]) and y or nil
    end
    local function coming(i) return w[i] ~= nil and w[i].key:find("^20%d%d$") ~= nil and tonumber(w[i].key) > now end
    local year, at = nil, nil
    for i = 1, #w do if not year then year, at = year_at(i), i end end
    if not year then at = nil end
    local function said(i, n)
        local out, from = {}, i
        for k = i - 1, math.max(1, i - 2), -1 do
            if w[k].key == "in" or w[k].key == "last" or w[k].key == "this" then from = k elseif w[k].key ~= "the" then break end
        end
        for k = from, i + n - 1 do out[#out + 1] = w[k].raw end
        if at and (at < i or at >= i + n) then table.insert(out, at < i and 1 or #out + 1, w[at].raw) end
        return (table.concat(out, " "):gsub("%p+$", ""):gsub("^%p+", ""))
    end
    -- The day in the year that is named, or in the last one in which it has been.
    local function on(month, d, ends)
        for y = year or now, year or now - 1, -1 do
            local iso = type(month) == "function" and D.fmt(y, month(y)) or D.fmt(y, month, d)
            if iso <= today and iso:sub(1, 7) ~= (ends == month and today:sub(1, 7)) then return iso end
            if ends and D.fmt(y, ends, 1) <= today then return today end
        end
        return nil
    end
    for i = 1, #w do
        local key, lead = w[i].key:gsub("%.+$", ""), w[i - 1] and w[i - 1].key or ""
        if lead == "the" and w[i - 2] and w[i - 2].key == "in" then lead = "in" end
        local month, d, n = FH.when.feast_named(w, i, year ~= nil or ALONE.on_it[lead])
        if key == "easter" and (year or ALONE.on_it[lead]) then month, n = FH.when.easter, 1 end
        if month then
            local day = on(month, d)
            if day then return { day = day, said = said(i, n), year = year, near = 7 } end
        end
        -- "May" and "August" may be something else: they need the year beside them, or an "in".
        month = not coming(i + 1) and MONTHS[key] or nil
        if month and (ALONE.in_it[lead] or at == i + 1 or year and w[i].raw:find("^%p*%u")) then
            local day = on(month, 15, month)
            if day then return { day = day, said = said(i, 1), year = year, months = { [month] = true } } end
        end
        local season = not coming(i + 1) and ALONE.seasons[key]
        if season and (ALONE.in_it[lead] or at == i + 1 or year and key ~= "fall") then
            local day = on(season[1], 15, key ~= "winter" and season[2] or nil)
            local months = { [season[1]] = true, [season[2]] = true, [season[3]] = true }
            if day then return { day = day, said = said(i, 1), year = year, months = months } end
        end
    end
    -- "this weekend", "at the weekend", which has been.
    for i = 1, #w - 1 do
        local lead = w[i + 1].key == "weekend" and (w[i].key == "this" or w[i].key == "the" and w[i - 1] and (w[i - 1].key == "at" or w[i - 1].key == "on" or w[i - 1].key == "over"))
        if lead then
            local back = (D.weekday(today) - 6) % 7
            local day = D.add(today, back < 2 and 0 or -back)
            return { day = day, year = D.parse(day), near = 1, said = w[i].raw .. " " .. (w[i + 1].raw:gsub("%p+$", "")) }
        end
    end
    if not year then return nil end
    return { day = year == now and today or D.fmt(year, 7, 1), said = (w[at].raw:gsub("%p+", "")), year = year }
end

-- What a memory of such a time stands under, "Summer 2023", or nil when its day is as good as
-- known. `around` is what FH.when.around says.
function FH.when.about_text(around)
    if not around or around.near == 1 then return nil end
    local words = around.said:gsub("^[iI]n%s+", ""):gsub("^[oOaA][nt]%s+", ""):gsub("^[tT]h[ei]s?%s+", ""):gsub("^[lL]ast%s+", "")
    if not words:find("%d%d%d%d") then words = words .. " " .. around.day:sub(1, 4) end
    return (words:gsub("^%l", string.upper))
end

for name, reader in pairs({
    MONTHS = MONTHS, WEEKDAYS = WEEKDAYS, AMBIGUOUS_DAY = AMBIGUOUS_DAY, short_day = short_day, set_of = set_of, NUMBERS = NUMBERS,
    LEAD_WORDS = LEAD_WORDS, first_word = first_word, squeeze = squeeze, words_of = words_of,
    ymd = ymd, full_year = full_year, date_at = date_at, feast_at = feast_at, UNTIL = UNTIL, range_at = range_at,
    more_days = more_days, time_at = time_at, starts_at = starts_at, clock_at = clock_at, hour_at = hour_at, month_at = month_at, tidy = tidy, mend = mend, left_over = left_over, stay_at = stay_at, rounds_at = rounds_at,
    PARTS = PARTS, plural_day = plural_day, repeat_at = repeat_at, plain_rhythm = plain_rhythm, unknown_repeat = unknown_repeat, unread_day = unread_day,
}) do FH.when[name] = reader end
