-- While a trip lasts, or the school holidays do: what repeats is skipped for those days, all
-- at once.
--
--   FH.away.link(env, item)     the way there from a trip on Today or in Coming up
--   FH.away.week_html(view)     the trips and holidays of a week, above it, each with its list
--   FH.away.sort_of(name, people, owner, with)  "school", "away", "ill" or "one" for an event that is one of those
--   FH.away.absence(...)        the same with its days in mind: one day may be an absence as well
--   FH.away.no_dinner(env)      the days on which nobody eats at home, for the shopping list
--   op "away"                   skips the rounds of what stayed ticked, as one change
--   op "away_page"              leads to the list of an event
--   FH.away.settle(env, row, rest)  what was skipped for days it no longer has comes back
--   op "away_back"              the same for a trip whose days were changed on its own page
--   FH.away.carry(...)          what was left out of a series goes along when that moves
--   FH.away.takers(env, date)   who can have a job on a day: those who are not away
--   FH.away.remember(...)       keeps what a trip skipped, for when that is deleted
--   op "away_gone"              then what it had skipped comes back
--
-- A round skipped here is skipped like any other (`skips`, `called_off`), so the Week page
-- shows it crossed out and "Put back" works. What she unticked is kept on the trip as
-- `goes_on`, by name: when the trip gets longer, the cat is still fed. Which rounds were skipped
-- because of it stands there as `skipped`, so that they come back with it. The dinners of these days
-- are taken off the plan, and only when everybody is away; one she unticked is cooked and bought for.

FH.away = {}
local Y = FH.away
local D, U, A, H, W = FH.dates, FH.ui, FH.actions, FH.hub, FH.week
local esc = FH.util.esc

local function day(v) return D.parse(v) and v:sub(1, 10) or nil end
-- The days in a list such as `skips`.
local function days_in(text)
    local out = {}
    for iso in tostring(text or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do if D.parse(iso) then out[#out + 1] = iso end end
    return out
end

-- "Jonas in Berlin", of an event that is his. Not "Lena in bed", "Theo in school" or "Helga in January".
local HERE = {}
for word in ("a an bed quarantine isolation charge pain class year grade court town person two three spring summer autumn fall winter"):gmatch("%a+") do HERE[word] = true end
local function is_place(place)
    local word = place:gsub("^[tT]he%s+(%u)", "%1"):lower():match("^[%a\128-\255]+") or "a"
    local known = HERE[word] or word == "the" or FH.capture.OFFICES[word] or FH.capture.is_event(word) or FH.capture.is_event((word:gsub("s$", ""))) or false
    for _, month in ipairs(D.MONTH_NAMES) do known = known or #word > 2 and month:lower():sub(1, #word) == word or false end
    return not known
end
-- One or two words with a capital, and none that is known: "Italy", "Lake Garda". Nor what is celebrated or looked at.
local NO_PLACE = FH.when.set_of("visit visitors guests party festival fair exhibition sale project birthday christmas easter xmas wedding reunion anniversary fast lent carnival week weekend days open test exam exams work painters builders renovation")
function Y.just_a_place(name)
    name = tostring(name)
    local n = 0
    for word in name:gmatch("%S+") do
        n = n + 1
        if not word:find("^[%u\128-\255]") or NO_PLACE[word:lower()] or FH.capture.is_event(word:lower()) then return false end
    end
    return n > 0 and n < 4 and not name:find("%d") and is_place(name)
end
local function in_a_place(name, people, owner)
    local who, between, place = tostring(name):match("^(%S+)(.-)%s+in%s+(.+)$")
    for word in (between or ""):lower():gmatch("%S+") do
        if word ~= "and" and word ~= "&" and word ~= "is" and word ~= "conference" and not FH.capture.mentioned(word, people or {}) then return false end
    end
    for _, p in ipairs(owner and who and people or {}) do
        if p.id == owner and who:lower() == U.first_name(p.name):lower() then
            return is_place(place)
        end
    end
    return false
end

-- What one goes to every week: "gym holiday", "violin break" and "pool closed" are about that alone.
local WEEKLY = {}
for word in ("gym pool club studio course class lesson lessons training practice rehearsal violin guitar flute drums cello recorder music karate playgroup library"):gmatch("%a+") do WEEKLY[word] = true end

-- "Theo at grandma's", "Kids at the coast", "Lena stays with Emma": nothing but who, and then where. Not
-- "Party at Emma's", nor "Lena at the dentist".
local function word_set(list)
    local out = {}
    for word in list:gmatch("%a+") do out[word] = true end
    return out
end
local WHO = word_set("and is are both all the kids children boys girls stay stays staying sleep sleeps sleeping sleepover go goes going")
local HOSTS = word_set("grandma grandpa grandmother grandfather grandparents granny grandad granddad nana nanna gran oma opa aunt auntie aunty uncle cousin cousins mum mom mama dad papa parents friend friends")
local PLACES = word_set("coast sea seaside beach lake cabin cottage mountains hospital clinic")
local MY = word_set("the a my our his her their")
local function stays_at(name, people)
    local text, list, at, sleeps = tostring(name):gsub("\226\128\153", "'"):gsub("&", "and"):lower(), {}, nil, false
    for word in text:gmatch("%S+") do list[#list + 1] = word end
    for i, word in ipairs(list) do
        if i > 1 and (word == "at" or word == "to" or word == "with") then at = i break end
        if not WHO[word] and not FH.capture.mentioned(word, people or {}) then return false end
        sleeps = sleeps or word:find("^stay") ~= nil or word:find("^sleep") ~= nil
    end
    local host = at and (MY[list[at + 1]] and list[at + 2] or list[at + 1])
    if not host or list[at] == "with" and not sleeps then return false end
    local whose = host:match("^(.-)'s?$")
    return HOSTS[whose or host] or PLACES[host] or FH.capture.mentioned(whose or host, people or {}) ~= nil
        or list[at] == "at" and whose ~= nil and not FH.capture.OFFICES[whose] or false
end

-- An event of several days may be a break as well: "Winter holidays", in which the lessons
-- pause and the chores do not, "We are away" or, of one of the `people`, "Jonas in Berlin" ("away"), or the
-- "gym holiday" ("one"). Somebody's own only: a camp, "Theo at grandma's" ("away"), and "Lena sick" ("ill"), who
-- is at home and does neither. nil for a week of night shifts. The second value is what one day needs
-- to be an absence (Y.absence): "word" for one that says so, "place" for a place.
function Y.sort_of(name, people, owner, with)
    local text = " " .. tostring(name):lower():gsub("[%-%p]", " ") .. " "
    local function any(list) for word in list:gmatch("[^,]+") do if text:find(" " .. word .. " ", 1, true) then return true end end return false end
    local pause = any("holiday,holidays,break,closed,closes,shut,ferien,vacation,vacations")
    if any("half term,school holidays,schulferien,ferien,term break") or pause and any("school,kita,nursery,kindergarten,winter,summer,autumn,spring,easter,christmas,xmas,october,february,whitsun") or text == " holidays " then return "school" end
    for word in (pause and text or ""):gmatch("[%a\128-\255]+") do if WEEKLY[word] or FH.capture.SPORTS[word] and word ~= "office" then return "one" end end
    local theirs = owner ~= nil or with == FH.rules.ALL_OF_US or #FH.rules.company(with, people or {}) > 0
    if theirs and any("hospital,rehab") and any("in hospital,in the hospital,in rehab,to hospital") then return "away", "word" end
    -- (His teacher's fever is not his.)
    if theirs and not tostring(name):find("'s %a") and any("sick,ill,unwell,poorly,fever,flu,covid,chickenpox,tonsillitis,vomiting,stomach bug,quarantine")
        and not any("note,notes,certificate,form,pay,shot,shots,jab,vaccination,vaccine,check,test,medicine,doctor,visit,clinic") then return "ill", "word" end
    -- "Helga can't on Wednesday".
    if owner and (" " .. tostring(name):lower():gsub("\226\128\153", "'") .. " "):find("^%s%a+%s+can'?t%s+[make%sitcodh]*$") then return "away", "word" end
    if any("away,trip,travelling,traveling,abroad,camping") then return "away", "word" end
    if theirs and any("camp,excursion,sleepover") then return "away", "word" end
    if any("holiday,holidays,vacation,urlaub") then return "away" end
    if theirs and any("not here,not home,not at home,out of town,out of the country") then return "away", "word" end
    -- "We are in Italy"
    local where = with == FH.rules.ALL_OF_US and (tostring(name):match("^[iI]n%s+(.+)$") or tostring(name):match("^[wW]e%s+are%s+in%s+(.+)$") or tostring(name):match("^[wW]e're%s+in%s+(.+)$"))
    if where and is_place(where) then return "away", "place" end
    -- "Weekend in Berlin", "all of us at Grandma": of several days, or it may be an afternoon.
    local stay = tostring(name):match("^[wW]eekend%s+in%s+(.+)$") or tostring(name):match("[%s]weekend%s+in%s+(.+)$")
    if stay and is_place(stay) or tostring(name):lower():find("weekend%s+at%s+%a") or with == FH.rules.ALL_OF_US and tostring(name):lower():find("^everyone%s+at%s+%a") then return "away" end
    -- Several days of a course or a conference, of somebody grown: not there in the evening either, as far as anybody knows.
    local at_work = " " .. tostring(name):lower() .. " "
    if owner and not H.is_child(people, owner) and (any("conference,seminar,trade fair,on training,training in,on a course,on course") or at_work:find("%son%s+an?%s+[%a%s]-course%s") or at_work:find("%son%s+an?%s+[%a%s]-training%s")) then return "away" end
    -- "Italy", for several days and all of us (Y.absence and the lists look at the days).
    if with == FH.rules.ALL_OF_US and Y.just_a_place(name) then return "away" end
    if in_a_place(name, people, owner) or theirs and stays_at(name, people) then return "away", "place" end
    return nil
end
-- What takes several days, and that once: a camp, a course, visitors, shifts.
function Y.at_once(name)
    local text = " " .. tostring(name):lower():gsub("[%-%p]", " ") .. " "
    for word in ("camp course shift shifts conference seminar training painters builders visitors visit guests festival fair duty exam exams test tests trip holiday holidays nights workshop project fever open closed sale on call"):gmatch("%a+") do
        if #word > 2 and text:find(" " .. word .. " ", 1, true) then return true end
    end
    return text:find(" on call ", 1, true) ~= nil or text:find(" at %a") ~= nil
end
local function sort_of(env, row) return Y.sort_of(row.name, env.people, row.ownerId, type(row.meta) == "table" and row.meta.with or nil) end

-- What an event leaves undone at home on its days, as the sort above, or nil when it is none of those. Of one
-- day only when somebody is not there for it: "Lena class trip tomorrow", "Theo at grandma's", "Lena sick",
-- and neither two hours at Emma's nor the meeting about the trip. `at` is a row or an item of the hub.
function Y.absence(name, people, owner, at)
    if (at.repeats or "") ~= "" or at.yearly == true or at.yearly == "true" or at.kind == "shift" or at.shift then return nil end
    local sort, how = Y.sort_of(name, people, owner, at.company_text or at.with)
    -- "Jonas course 15 to 19 March": whole days, and he is grown.
    local course = not sort and (at.ends_on or at.last) and not at.time and owner and not H.is_child(people, owner) and (" " .. tostring(name):lower() .. " "):gsub("[%-%p]", " ")
    if course and (course:find(" course ", 1, true) or course:find(" training ", 1, true) or course:find(" workshop ", 1, true)) then return "away" end
    if at.ends_on or at.last then return sort end
    if not how or how == "place" and at.time then return nil end
    if sort == "ill" then return sort end
    -- A day without school (src/51-no-school.lua) is a whole one.
    if sort == "school" then return not at.time and sort or nil end
    local text = " " .. tostring(name):lower():gsub("[%-%p]", " ") .. " "
    for word in ("meeting evening talk info deadline payment money pay pack packing party planning plan form game match fixture kit take"):gmatch("%a+") do
        if text:find(" " .. word .. " ", 1, true) then return nil end
    end
    -- A boat trip from two to four is no day away; without anybody's name it may be anything.
    local from, to = tonumber((tostring(at.time):match("^(%d+):"))), tonumber((tostring(at.time_to):match("^(%d+):")))
    if from and to and to > from and to - from < 5 then return nil end
    return (owner or (at.with or "") ~= "" or text:find(" away ", 1, true)) and sort or nil
end
local function absence(env, row) return Y.absence(row.name, env.people, row.ownerId, row.meta) end

-- Whether the break is one of this series: "gym holiday" of Gym, "piano break" of Piano lesson.
local PAUSES = { holiday = true, holidays = true, ["break"] = true, closed = true, closes = true, shut = true, vacation = true, pause = true }
function Y.is_of(name, series, people)
    local pause, said, words = false, {}, FH.asks.words_for(tostring(series), people)
    for word in tostring(name):lower():gmatch("[%w\128-\255]+") do
        pause = pause or PAUSES[word] or false
        said[word] = true
    end
    local known = false
    -- "Bouldering break" is the bouldering course.
    for _, word in ipairs(words) do
        if said[word] then known = true elseif #words == 1 or not WEEKLY[word] then return false end
    end
    return pause and known
end

-- "Pack the climbing kit" goes with "Climbing": a telling word of its name.
function Y.goes_with(todo, event)
    for word in tostring(event):lower():gmatch("[%a\128-\255]+") do
        if (#word > 3 or #word > 2 and word == tostring(event):lower()) and (" " .. tostring(todo):lower() .. " "):find("[^%w]" .. word .. "[^%w]") then return true end
    end
    return false
end

-- The kit of a lesson is packed on its day or up to three days before: the next of the `lessons`
-- ({ iso, ... }, sorted) that a round on `iso` can be about.
function Y.lesson_for(iso, lessons)
    for _, on in ipairs(lessons) do if on >= iso then return D.diff(iso, on) <= 3 and on or nil end end
    return nil
end

-- The chore that has nothing to do once `event` is off on `date`, and the day of that chore.
function Y.left_over(event, date, env)
    local found = A.chores(env)
    -- With the one that is off, and those before it, whose kit is another one.
    local lessons = { date }
    if FH.rules.event_repeats(event.meta) and day(event.meta.date) then lessons = D.occurrences(day(event.meta.date), FH.rules.event_repeats(event.meta), D.add(date, -3), date, event.meta.skips) end
    if lessons[#lessons] ~= date then lessons[#lessons + 1] = date end
    for _, row in ipairs(found) do
        row = FH.rules.as_of(row, env.today, env.people)
        for _, iso in ipairs(type(row.meta) == "table" and not Y.daily(row.meta.repeats) and Y.goes_with(row.name, event.name) and Y.rounds("note", row.meta, D.add(date, -3), date, env.today) or {}) do
            if iso >= env.today and Y.lesson_for(iso, lessons) == date then return row, iso end
        end
    end
    return nil
end

local function first_day(meta) return day(meta.starts_on) or day(meta.date) end

-- The days of a trip that are still to come, or nil once it is over.
function Y.days(meta, today)
    local first, last = first_day(meta), day(meta.ends_on)
    if not first then return nil end
    if not last or last < first then last = first end
    if last < today then return nil end
    return first > today and first or today, last
end

-- Whether it is a routine. What comes once a month or less, such as the rent, goes on
-- unless she ticks it.
function Y.routine(freq) return D.REPEAT_DAYS[freq] ~= nil or freq == "weekdays" end

-- The rounds of a repeating row from day to day that are not left out yet. The second value
-- is true when the first of them is the one a to-do is due with.
function Y.rounds(kind, meta, from, to, today)
    local stop = D.add(to, 1)
    if kind == "group" then
        local freq = FH.rules.event_repeats(meta)
        return day(meta.date) and freq and D.occurrences(day(meta.date), freq, from, stop, meta.skips, meta.repeats_until) or {}, false
    end
    local anchor, round = FH.rules.todo_series(meta)
    if not anchor or not meta.repeats or meta.repeats == "" then return {}, false end
    local due, out = day(meta.due), {}
    local now = due >= from and due <= to
    if now then out[1] = due end
    -- One that is late is late: its next round is tomorrow's at the earliest.
    local after = D.add(due > round and due or round, 1)
    if due < today and after <= today then after = D.add(today, 1) end
    for _, iso in ipairs(D.occurrences(anchor, meta.repeats, after > from and after or from, stop, meta.skips, meta.repeats_until)) do out[#out + 1] = iso end
    return out, now
end

-- Whether nobody who lives here stays at home: false for a trip of some of them.
local function everybody(env, trip)
    local going = H.travellers(trip.meta, trip.ownerId, env.people)
    for _, p in ipairs(going and env.people or {}) do if p.home and not FH.util.contains(going, p.id) then return false end end
    return true
end

-- Whether somebody of an entry comes along: its owner or its company. On a trip of everybody that is who
-- lives here; Helga stays behind, and so does her physiotherapy.
function Y.travels(env, going, owner_id, with)
    for _, id in ipairs({ owner_id or 0, unpack(with or {}) }) do
        local p = H.person_in(env, id)
        if p and (going and FH.util.contains(going, id) or not going and (p.home or not p.role)) then return true end
    end
    return false
end

-- "Pick up Theo", as a chore of Helga's: nobody has to when he is away or ill himself. True where everybody it is about is
-- (`going`, or with nil the whole household).
function Y.fetches_nobody(title, going, owner_id, people)
    if not H.is_lift(title) then return false end
    local n = 0
    for _, p in ipairs(FH.capture.all_mentioned(tostring(title), people)) do
        if p.id ~= owner_id then
            local home = p.home
            for _, q in ipairs(home == nil and people or {}) do if q.id == p.id then home = q.home or not q.role end end
            if going and not FH.util.contains(going, p.id) or not going and not home then return false end
            n = n + 1
        end
    end
    return n > 0
end

-- "Pick up Theo", and no word of where: from school, as long as he is young, and it is not his brother's that is closed.
local FETCH = { "^pick%s+up%s+(.+)$", "^collect%s+(.+)$", "^fetch%s+(.+)$" }
function Y.from_school(env, trip, row)
    for _, words in ipairs(FETCH) do
        local whom = tostring(row.name):lower():match(words)
        if whom then
            local from = whom:match("%sfrom%s+(.+)$")
            whom = whom:gsub("%s+from%s.*$", ""):gsub("%s+and%s+", " ")
            local all = FH.capture.all_mentioned(whom, env.people)
            for _, p in ipairs(all) do if not H.is_young(env, p.id) then return false end end
            return #all > 0 and select(2, whom:gsub("%S+", "")) == #all and (not from or Y.about_school(from) == "school") and Y.frees(env, trip, nil, row.name)
        end
    end
    return false
end

-- What of a trip goes on, as a set of lower-case names.
local function goes_on(meta)
    local out = {}
    for name in tostring(meta.goes_on or ""):gmatch("[^;]+") do out[FH.util.trim(name):lower()] = true end
    return out
end
local function plain(name) return (tostring(name):gsub(";", ",")) end
-- What whoever is away does all the same (`as_usual`, by name): the rent is paid from the beach.
local function as_usual(meta) return goes_on({ goes_on = meta.as_usual }) end
local FROM_ANYWHERE = {}
for word in ("pay rent bill bills tax taxes insurance invoice transfer allowance backup call phone email"):gmatch("%a+") do FROM_ANYWHERE[word] = true end
function Y.from_anywhere(name)
    for word in tostring(name):lower():gmatch("%a+") do if FROM_ANYWHERE[word] then return true end end
    return false
end

-- What a trip or the holidays left out stands in their `skipped`: "group:7 2026-12-30 2027-01-06;
-- note>5 2026-12-28", with ">" for what somebody else has meanwhile.
local function left_out(meta)
    local out = {}
    for kind, sign, id, days in tostring(meta.skipped or ""):gmatch("(%a+)([:>])(%d+)([^;]*)") do
        local one = { key = kind .. sign .. id, kind = kind, id = tonumber(id), given = sign == ">", dates = {} }
        for iso in days:gmatch("%d%d%d%d%-%d%d%-%d%d") do one.dates[#one.dates + 1] = iso end
        out[#out + 1] = one
    end
    return out
end

-- The trips and the events of several days that are not over. A page that has read them leaves
-- them in env.away_rows, or they are read here.
local function not_over(env, row)
    local meta = type(row.meta) == "table" and row.meta or {}
    return (A.is_a(row, "trip", env.tax) or A.is_a(row, "event", env.tax)) and (day(meta.ends_on) or "") >= env.today
        or A.is_a(row, "event", env.tax) and (day(meta.date) or "") >= env.today and (meta.skipped or "") ~= ""
end
local function away_by_now(env) return A.by_now("group", env.away_rows or {}, function(row) return not_over(env, row) end) end
local function away_rows(env)
    if not env.away_rows then
        local trip, event = FH.core.carrier_id(env.tax, "trip"), FH.core.carrier_id(env.tax, "event")
        local found = trip and event and mah.db.mrql_query("type = group AND (category = " .. U.int(trip) .. " OR category = " .. U.int(event) .. ") AND (meta.ends_on >= " .. D.lit(env.today)
            -- One day of being away has no last day, and matters here once something was skipped for it.
            .. " OR meta.date >= " .. D.lit(env.today) .. ' AND meta.skipped != "")'
            .. " ORDER BY meta.ends_on ASC", { limit = 100, scope = "global" })
        env.away_rows = found and found.items or {}
    end
    return away_by_now(env)
end

-- The days on which nobody eats at home, { [iso] = { trip, stays } }: of a trip, or an event such as
-- "We are away", on which everybody goes. On the last of its days they are back for dinner.
function Y.no_dinner(env)
    local out = {}
    for _, row in ipairs(away_rows(env)) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local first, last = first_day(meta), day(meta.ends_on)
        local off = first and last and (day(meta.starts_on) or Y.absence(row.name, env.people, row.ownerId, meta) == "away")
        if off and everybody(env, { meta = meta, ownerId = row.ownerId }) then
            for i = 0, D.diff(first, last) - 1 do out[D.add(first, i)] = { trip = row.name, stays = goes_on(meta) } end
        end
    end
    return out
end
function Y.eats_out(day_off, dish) return day_off ~= nil and not day_off.stays[plain(dish):lower()] end

-- Who is away (or ill) on `date`, as { [id] = true }; the second value is true for everybody. Only on a page that has
-- read the trips. The days of departure and return count like in H.under_way, but not those of an event such as
-- "Jonas away" or "Mira sick".
function Y.gone(env, date)
    local gone, whole = {}, false
    for _, row in ipairs(date and env.away_rows and away_by_now(env) or {}) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local first, trip = first_day(meta), day(meta.starts_on)
        local last, sort = day(meta.ends_on) or first, not trip and Y.absence(row.name, env.people, row.ownerId, meta)
        if first and (trip and first < date and date < last or first <= date and date <= last and (sort == "away" or sort == "ill")) then
            local going = H.travellers(meta, row.ownerId, env.people)
            for _, id in ipairs(going or {}) do gone[id] = true end
            whole = whole or not going
        end
    end
    return gone, whole
end

-- Who can be given a job on `date`: H.takers without those who are away that day, and when nobody is
-- left whoever lives elsewhere. The second value is true when somebody is away, and the third who.
function Y.takers(env, date)
    local all, gone, whole = H.takers(env), Y.gone(env, date)
    if not whole and not next(gone) then return all end
    local out, elsewhere = {}, {}
    for _, p in ipairs(whole and {} or all) do if not gone[p.id] then out[#out + 1] = p end end
    for _, p in ipairs(env.people) do
        if not p.home and not gone[p.id] and not (p.birthday and D.age_on(p.birthday, env.today, false) < H.GOES_ALONE) then elsewhere[#elsewhere + 1] = p end
    end
    return #out > 0 and out or #elsewhere > 0 and elsewhere or all, true, gone
end

-- The same outside of a page, which has read who is away.
function Y.able(env, date)
    away_rows(env)
    return (Y.takers(env, date))
end

-- The dinners planned from day to day, one row for each dish, in the shape of Y.list.
local function dinners(env, trip, from, to, plans)
    local out, at = {}, {}
    if not everybody(env, trip) or not day(trip.meta.starts_on) and sort_of(env, trip) == "ill" then return out end
    local planned = W.dinners(plans or W.read_plans(env.tax, D.week_start(from), D.add(to, 1)).items)
    for _, iso in ipairs(FH.util.sorted_keys(planned)) do
        local name = planned[iso]
        if iso >= from and iso <= to and at[name:lower()] then
            table.insert(at[name:lower()].rounds, iso)
        elseif iso >= from and iso <= to then
            local one = { kind = "dinner", row = { id = name:lower(), name = name }, rounds = { iso } }
            out[#out + 1], at[name:lower()] = one, one
        end
    end
    return out
end

-- Whether an entry is one that a trip, or the holidays, are about, so that it is skipped for it. The
-- second value is true for the school holidays, in which the children's lessons pause and everything
-- at home goes on. When only some of them are away, their jobs wait for somebody else, and an
-- appointment takes place unless it is their own. The break of one thing, and any other event of several
-- days, is about nothing but what it names.
local function concerned(env, trip)
    local going, young = H.travellers(trip.meta, trip.ownerId, env.people), {}
    local sort = day(trip.meta.starts_on) and "away" or sort_of(env, trip)
    local school = sort == "school"
    local some = not school and sort ~= "one" and not everybody(env, trip)
    for _, p in ipairs(school and env.people or {}) do young[p.id] = p.birthday and D.age_on(p.birthday, env.today, false) < H.IS_GROWN and Y.frees(env, trip, p.id) or nil end
    return function(kind, row)
        local owner, with = H.person_in(env, row.ownerId), FH.rules.company(row.meta.with, env.people)
        if sort ~= "away" and sort ~= "ill" and not school then return Y.is_of(trip.name, row.name, env.people) end
        if some then
            local all = kind == "group" and not owner and #with > 0
            for _, id in ipairs(with) do if not FH.util.contains(going, id) then all = false end end
            return all or kind == "group" and owner ~= nil and FH.util.contains(going, owner.id) or false
        end
        -- With travellers named, only what is theirs or nobody's.
        local ours = not owner and #with == 0 or Y.travels(env, going, row.ownerId, with)
        if school then
            if kind == "note" then return Y.for_school(env, row) and Y.frees(env, trip, row.ownerId, row.name) end
            ours = kind == "group" and owner ~= nil and young[owner.id] or false
            -- "School run every school day" is off as well, whoever drives.
            if kind == "group" and not ours and (Y.on_school_days(row.meta) or Y.about_school(row.name) == "school") then return Y.for_school(env, row) and Y.frees(env, trip, nil, row.name) end
            for _, id in ipairs(kind == "group" and with or {}) do ours = ours or young[id] or false end
        end
        return ours
    end, school, some, going
end

-- Who has the round of `iso`, or the one `more` turns after it: whose job it is, or who goes along to
-- the event.
local function who_has(kind, row, iso, env, more)
    local meta = row.meta
    if kind == "group" then
        local now = FH.rules.turned(meta.with, (FH.rules.rounds_since(meta, iso) or 0) + (more or 0))
        return FH.rules.company(now or meta.with, env.people)
    end
    -- Whoever has the one that is due this once has only that one; and a late one is today's turn.
    local due = day(meta.due) or iso
    local usual = H.usual_owner(meta.usually, env.people)
    if iso == due and usual and not more then return { row.ownerId } end
    local holder = usual or row.ownerId
    if due < env.today then due = env.today end
    local turns = iso > due and FH.rules.turns_between(meta, FH.rules.todo_series(meta), due, iso) or 0
    local id, with = FH.rules.turn(meta.with, holder, env.people, turns + (more or 0))
    return { id or holder }, with
end

Y.who_has = who_has

-- Everything that repeats, and what stands in for a round of it: { events, todos }.
local function again(meta) return (meta.repeats or "") ~= "" or U.positive_int(meta.round_of) ~= nil end
function Y.repeating(env)
    local event, todo = FH.rules.entity_clause("event", env.tax), FH.rules.entity_clause("todo", env.tax)
    local data = event and todo and H.fetch({
        { key = "events", kind = "items", complete = true, query = event .. ' AND (meta.repeats != "" OR meta.yearly = true OR meta.round_of > 0) ORDER BY name ASC',
            fits = function(row) return A.is_a(row, "event", env.tax) and (row.meta.yearly == true or again(row.meta)) end },
        { key = "todos", kind = "items", complete = true, query = todo .. ' AND (meta.repeats != "" OR meta.round_of > 0) AND ' .. FH.rules.TODO_OPEN .. " ORDER BY name ASC",
            fits = function(row) return A.is_a(row, "todo", env.tax) and row.meta.status ~= "done" and again(row.meta) end },
    }) or nil
    for i, row in ipairs(data and data.todos.items or {}) do data.todos.items[i] = FH.rules.as_of(row, env.today, env.people) end
    return data
end

-- What repeats while they are away: { from, to, rows, off }. `rows` are { kind, row, rounds,
-- now, freq, who, on }, `on` when it is ticked at first; `off` names what is skipped already.
-- When only some of them are away, `rows` are what is theirs, and of what goes in turns only their
-- turns (`turns`). `ask` says that somebody else can have it meanwhile, "job" or "child", out of
-- `takers`; `preset` is who has the turn after theirs. `given` names what somebody has already, and
-- `apart` what was changed for one time.
-- `plans` are the week plans of these days, `homes` the residences and `data` what repeats, where they
-- are read already.
function Y.list(env, trip, plans, homes, data)
    local from, to = Y.days(trip.meta, env.today)
    data = from and (data or Y.repeating(env)) or nil
    if not from or not data then return nil end
    local out = { from = from, to = to, rows = {}, off = {}, back = {}, given = {}, apart = {}, apart_at = {}, all = {}, others = {}, err = data.events.err or data.todos.err }
    local given_on, sort_ill = {}, false
    -- Of the trip, and no lesson that stops.
    -- Who is ill needs no lunch box for school.
    local function idle_lunch(kind, row)
        local named = sort_ill and kind == "note" and Y.for_school(env, row) and FH.capture.all_mentioned(row.name, env.people) or {}
        for _, p in ipairs(named) do if not FH.util.contains(out.going or {}, p.id) then return false end end
        return #named > 0
    end
    local function idle_lift(kind, row) return idle_lunch(kind, row) or kind == "note" and out.away and Y.fetches_nobody(row.name, out.going, row.ownerId, env.people) end
    local stays, seen, ours, school, some, going = goes_on(trip.meta), {}, concerned(env, trip)
    -- "Cello holiday", where there is a Cello every week, is no journey either.
    local sort = day(trip.meta.starts_on) and "away" or sort_of(env, trip)
    for _, key in ipairs({ "events", "todos" }) do
        for _, row in ipairs(sort == "away" and not day(trip.meta.starts_on) and data[key].items or {}) do if Y.is_of(trip.name, row.name, env.people) then out.one = true end end
    end
    if out.one then ours, some = function(_, row) return Y.is_of(trip.name, row.name, env.people) end, false end
    out.one = out.one or sort == "one"
    -- Who is ill does neither what is to do nor what is on, and that is all: dinner is cooked, and
    -- somebody may do the chores in between.
    local ill = sort == "ill"
    sort_ill = ill
    if ill then sort = "away" end
    out.school, out.some, out.away, out.going = school, some, sort == "away" and not out.one, going
    local function away(id) return FH.util.contains(going or {}, id) end
    -- Who could feed the cat meanwhile: whoever does not come along, wherever they live.
    for _, p in ipairs((some or sort == "away" and not out.one) and env.people or {}) do
        local small = p.birthday and D.age_on(p.birthday, env.today, false) < H.GOES_ALONE
        if not small and (going and not away(p.id) or not going and not p.home) then out.others[#out.others + 1] = p end
    end
    local grown, passed = {}, {}
    for _, p in ipairs(out.others) do if not (p.birthday and D.age_on(p.birthday, env.today, false) < H.IS_GROWN) then grown[#grown + 1] = p end end
    for _, one in ipairs(left_out(trip.meta)) do if one.given then passed[one.kind .. one.id] = true end end
    for _, key in ipairs({ "todos", "events" }) do
        for _, row in ipairs(data[key].items) do
            row.meta = type(row.meta) == "table" and row.meta or {}
            local kind, meta = key == "todos" and "note" or "group", row.meta
            out.all[kind .. U.int(row.id)] = row
            local rounds, now = Y.rounds(kind, meta, from, to, env.today)
            -- What she has not got round to yet is hers on these days as well.
            local late = some and kind == "note" and from == env.today and (meta.repeats or "") ~= "" and not Y.daily(meta.repeats) and day(meta.due) and day(meta.due) < from
            if late then
                table.insert(rounds, 1, day(meta.due))
                now = true
            end
            local owner, with = H.person_in(env, row.ownerId), FH.rules.company(meta.with, env.people)
            local freq = kind == "note" and meta.repeats or FH.rules.event_repeats(meta)
            local on_day = day(kind == "note" and meta.due or meta.date)
            if meta.round_of and passed[kind .. tostring(meta.round_of):gsub("%.0$", "")] and (#rounds > 0 or (freq or "") == "" and on_day and on_day >= from and on_day <= to) then
                local who = kind == "note" and owner or kind == "group" and H.person_in(env, with[1])
                local line = (row.name or "") .. (who and " (" .. who.short .. ")" or "")
                if not FH.util.contains(out.given, line) then out.given[#out.given + 1] = line end
                given_on[row.name or ""] = { at = #out.given, days = #rounds > 0 and rounds or { on_day } }
            -- What was changed for one time stands by itself, and is not skipped with the others.
            elseif meta.round_of and (freq or "") == "" then
                if on_day and on_day >= from and on_day <= to and ours(kind, row) then
                    local who = kind == "note" and owner and owner.short or kind == "group" and with[1] and "with " .. H.person_in(env, with[1]).short
                    out.apart[#out.apart + 1] = (row.name or "") .. " on " .. D.short(on_day, env.today) .. (who and " (" .. who .. ")" or "")
                    out.apart_at[#out.apart_at + 1] = FH.core.entity_url(kind, U.int(row.id))
                end
            -- What is only somebody's who stays behind goes on, and is nothing to ask about.
            elseif #rounds > 0 and (some or sort ~= "away" or out.one or not owner and #with == 0 or Y.travels(env, going, row.ownerId, with) or idle_lift(kind, row)) then
                local one = { kind = kind, row = row, freq = freq, daily = kind == "note" and Y.daily(freq) }
                local turns = tostring(meta.with):find(FH.rules.TURNS, 1, true) == 1
                local theirs, idle = {}, idle_lift(kind, row)
                for _, iso in ipairs(some and rounds or {}) do
                    local has = who_has(kind, row, iso, env)
                    -- Of an event of somebody at home only when nobody is left to go along.
                    local own = kind == "group" and (away(row.ownerId) or not owner and #has == 0)
                    local mine = own or idle or #has > 0
                    for _, id in ipairs((own or idle) and {} or has) do if not away(id) then mine = false end end
                    if mine then theirs[#theirs + 1] = iso end
                end
                if some then one.turns, rounds = turns and #theirs < #rounds, theirs end
                one.rounds, one.now = rounds, now and rounds[1] == day(meta.due)
                local child = some and kind == "group" and not away(row.ownerId) and H.is_young(env, row.ownerId)
                -- "School run" of somebody grown on the calendar: a job as well, which somebody else has meanwhile.
                one.hands = kind == "group" and not school and not turns and #with == 0 and away(row.ownerId) and not H.is_child(env.people, row.ownerId) and (H.is_lift(row.name) or FH.capture.is_run(row.name))
                one.takers = (kind == "note" or one.hands) and out.others or child and grown or {}
                -- Who takes turns with them does it first, however young.
                if some and turns and kind == "note" then
                    local first, partner = {}, {}
                    for _, id in ipairs({ row.ownerId or 0, unpack(FH.rules.company(meta.with:sub(#FH.rules.TURNS + 1), env.people)) }) do
                        local p = not away(id) and not partner[id] and H.person_in(env, id)
                        if p then first[#first + 1], partner[id] = p, true end
                    end
                    for _, p in ipairs(out.others) do if not partner[p.id] then first[#first + 1] = p end end
                    one.takers, one.partners = first, true
                end
                one.ask = #one.takers > 0 and (child and "child" or "job") or nil
                for k = 1, some and turns and rounds[1] and 9 or 0 do
                    local nxt = who_has(kind, row, rounds[1], env, k)[1]
                    for _, p in ipairs(one.takers) do if p.id == nxt and not one.preset then one.preset = nxt end end
                end
                local who = owner and owner.short
                if (turns or (meta.usually or "") ~= "") and kind == "note" and rounds[1] and owner then
                    -- Whose turn that one is. Of several rounds, who begins and who follows.
                    local has, others = who_has(kind, row, rounds[1], env)
                    local first = H.person_in(env, has[1])
                    who = first and first.short .. (others and (some or #rounds > 1) and " " .. H.with_text(others) or "") or who
                elseif child and rounds[1] then
                    local goes = H.person_in(env, who_has(kind, row, rounds[1], env)[1])
                    who = who .. (goes and ", with " .. goes.short or "")
                end
                one.who = who
                -- The bins are there, whoever is not.
                one.on = ours(kind, row) and (Y.routine(freq) or school and Y.on_school_days(row.meta)) and not (kind == "note" and Y.daily(freq) and not school and not (sort == "away" and not out.one and not some and Y.needs_them(row.name)))
                    and not (kind == "note" and not school and not out.one and Y.house_needs(row.name)) and not meta.bins_of and not (ill and kind == "note") and not stays[(row.name or ""):lower()] or false
                if late then one.on = false end
                -- A week of early shifts of which two days are theirs: skipped it is as a whole, and only when she says so.
                local length = kind == "group" and day(meta.ends_on) and on_day and D.diff(on_day, day(meta.ends_on)) or 0
                for _, iso in ipairs(length > 0 and rounds or {}) do if D.add(iso, length) > to then one.past = D.add(iso, length) end end
                -- Nobody has to be picked up, whoever does it. Nor from school, when there is none.
                if one.hands and not idle then one.on = false end
                if (idle or school and kind == "note" and Y.from_school(env, trip, row)) and not stays[(row.name or ""):lower()] then one.on = true end
                -- What is done with a phone is done from there, unless she says otherwise.
                local by_phone = out.away and not ill and kind == "note" and Y.from_anywhere(row.name)
                local same = as_usual(trip.meta)[plain(row.name):lower()] or false
                if by_phone or same then one.on = false end
                -- (Of a chore that somebody has this once: whose it is on that day.)
                local whose = kind == "note" and not turns and (meta.usually or "") ~= "" and rounds[1] and H.person_in(env, who_has(kind, row, rounds[1], env)[1]) or owner
                one.self = whose and whose.short
                one.usual = owner and one.ask == "job" and (by_phone or same)
                -- What comes every two weeks or less often is done when they are back, and not half as often.
                if one.ask and not one.usual and stays[(row.name or ""):lower()] and Y.routine(freq) and not Y.house_needs(row.name) and kind == "note" and out.away and not idle and (D.REPEAT_DAYS[freq] or 0) > 13 then one.waits = true end
                if one.on and kind == "note" and out.away and not idle and (D.REPEAT_DAYS[freq] or 0) > 13 then one.on, one.waits = false, true end
                if one.past then one.on = false end
                -- Looked at, and left as it is. When they are all away, somebody has to be found.
                one.stays = some and stays[(row.name or ""):lower()] or false
                if #rounds > 0 then out.rows[#out.rows + 1] = one end
            end
        end
    end
    -- With the lesson goes what is packed for it, also when the lesson was skipped before.
    local called = H.called_off(data, from, D.add(to, 1), env.people)
    for _, one in ipairs((school or some or out.one) and out.rows or {}) do
        if one.kind == "note" and not one.daily and not one.on and not stays[(one.row.name or ""):lower()] then
            local idle = {}
            for _, other in ipairs(out.rows) do
                if other.kind == "group" and other.on and Y.goes_with(one.row.name, other.row.name) then
                    -- All its lessons, those after the holidays as well: the kit for one that takes place is packed.
                    local meta = other.row.meta
                    local lessons = D.occurrences(day(meta.date), other.freq, from, D.add(to, 4), meta.skips, meta.repeats_until)
                    for _, iso in ipairs(one.rounds) do
                        local on = Y.lesson_for(iso, lessons)
                        if on and FH.util.contains(other.rounds, on) then idle[#idle + 1] = iso end
                    end
                end
            end
            for _, off in ipairs(called) do
                local meta = off.rule == "event_date" and Y.goes_with(one.row.name, off.row.name or "") and off.row.meta or nil
                local lessons = meta and D.occurrences(day(meta.date), FH.rules.event_repeats(meta), from, D.add(to, 4), nil, meta.repeats_until) or {}
                for _, iso in ipairs(one.rounds) do
                    if Y.lesson_for(iso, lessons) == off.date and not FH.util.contains(idle, iso) then idle[#idle + 1] = iso end
                end
            end
            if #idle > 0 then
                table.sort(idle)
                one.on, one.rounds, one.now, one.turns = true, idle, one.now and idle[1] == one.rounds[1], one.turns or #idle < #one.rounds
            end
        end
    end
    -- Bin day that is nobody's chore does not wait for them.
    if (#out.others > 0 or sort == "away" and not out.one and not ill) and not some and not school then
        for _, one in ipairs(Y.bin_days(env, from, to, data.todos.items, homes)) do
            one.takers, one.ask, out.rows[#out.rows + 1] = out.others, #out.others > 0 and "job" or nil, one
        end
    end
    -- Nobody is there to eat them. In the holidays of the school, somebody is.
    local empty = sort == "away" and not out.one and (day(trip.meta.starts_on) or day(trip.meta.ends_on)) ~= nil
    for _, one in ipairs(dinners(env, trip, from, to, plans)) do
        one.on = empty and not stays[plain(one.row.name):lower()] or false
        out.rows[#out.rows + 1] = one
    end
    -- What of this is theirs: under Helga's journey stands nothing of what the others skipped for theirs.
    local function about(off)
        local kind, row = off.rule == "todo_due" and "note" or "group", off.row
        if out.one then return ours(kind, row) end
        if sort ~= "away" and not Y.shifts(env, trip) or idle_lift(kind, row) then return true end
        local has = kind == "note" and { off.who } or who_has(kind, row, off.date, env)
        if not some then return not row.ownerId and #has == 0 or Y.travels(env, going, row.ownerId, has) end
        for _, id in ipairs(has) do if away(id) then return true end end
        return kind == "group" and away(row.ownerId)
    end
    for _, off in ipairs(called) do
        local name = off.row.name or ""
        if about(off) then
            if not seen[name] then
                out.off[#out.off + 1] = name
                seen[name] = { at = #out.off, days = {} }
            end
            if type(seen[name]) == "table" then
                table.insert(seen[name].days, off.date)
                local key, ways = off.rule .. " " .. FH.ui.int(off.row.id), out.back
                if not ways[key] then
                    ways[key] = { name = name, rule = off.rule, id = off.row.id, dates = {} }
                    ways[#ways + 1] = ways[key]
                end
                if off.date >= env.today then table.insert(ways[key].dates, off.date) end
            end
        end
    end
    -- Skipped on Monday, and Helga's from Tuesday on: each with its days.
    for name, given in pairs(given_on) do
        local off = type(seen[name]) == "table" and seen[name] or nil
        if off then
            out.off[off.at] = name .. " on " .. FH.asks.days_text(off.days, env)
            for _, one in ipairs(out.back) do if one.name == name then one.name = out.off[off.at] end end
            out.given[given.at] = out.given[given.at] .. " on " .. FH.asks.days_text(given.days, env)
        end
    end
    table.sort(out.rows, function(a, b)
        if a.on ~= b.on then return a.on end
        if a.daily ~= b.daily then return a.daily or false end
        if a.kind == "dinner" and b.kind == "dinner" then return a.rounds[1] < b.rounds[1] end
        if a.row.name ~= b.row.name then return (a.row.name or "") < (b.row.name or "") end
        return a.kind .. a.row.id < b.kind .. b.row.id
    end)
    return out
end

-- Pets and plants want what they get every day, whoever is away: nobody skips that by haste.
-- The table is not set while nobody eats at it.
local ONLY_THERE = {}
for word in ("table dishes dishwasher homework lunchbox lunchboxes lunch breakfast cook cooking bed beds teeth toys satchel schoolbag bags reading piano violin practise practice bath"):gmatch("%a+") do ONLY_THERE[word] = true end
function Y.needs_them(name)
    for word in tostring(name):lower():gmatch("%a+") do if ONLY_THERE[word] then return true end end
    return false
end

-- The plants want water and the bins are collected, whoever is there.
local THE_HOUSE = {}
for word in ("water watering plants plant flowers garden lawn greenhouse rubbish bin bins trash garbage recycling mail mailbox letterbox feed fish hamster rabbit rabbits chickens hens guinea"):gmatch("%a+") do THE_HOUSE[word] = true end
function Y.house_needs(name)
    for word in tostring(name):lower():gmatch("%a+") do if THE_HOUSE[word] then return true end end
    return false
end

function Y.daily(freq) return H.DAILY[freq] == true and freq ~= "weekdays" end

-- Leaves out several rounds of one row in one write. Returns its undo. `given`: they take place,
-- and somebody else has them (Y.give).
function Y.skip(one, from, to, env, given)
    local meta = one.row.meta
    local days, off = {}, {}
    local function add(into, iso) if not FH.util.contains(into, iso) then into[#into + 1] = iso end end
    for iso in tostring(meta.skips or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do add(days, iso) end
    for iso in tostring(meta.called_off or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do add(off, iso) end
    for _, iso in ipairs(one.rounds) do
        add(days, iso)
        if not given then add(off, iso) end
    end
    -- "Every 3 days" is counted from the day it is done, so its rounds may shift until then.
    for i = 0, one.kind == "note" and A.EVERY_N[meta.repeats] and not one.turns and D.diff(from, to) or -1 do add(days, D.add(from, i)) end
    local changes = { skips = table.concat(days, ", "), called_off = #off > 0 and table.concat(off, ", ") or nil }
    if not one.now then return A.set_meta(one.kind, one.row, changes) end
    -- The round that is due is one of them: the to-do moves on to the first one after the trip.
    local without = {}
    for k, v in pairs(meta) do without[k] = v end
    without.skips = changes.skips
    local nxt, step = A.next_due(without, env.today)
    if not nxt then
        changes.status = "done"
        return A.set_meta(one.kind, one.row, changes)
    end
    for k, v in pairs(step) do changes[k] = v end
    return A.next_round(one.kind, one.row, changes, env)
end

-- Somebody else has these rounds of a job, or goes along to these of an event: an entry of its own
-- that ends with them, and stands in for them. Returns the undo ops.
function Y.give(one, to, person, env)
    local event, meta, rounds = one.kind == "group", {}, one.rounds
    for k, v in pairs(event and one.row.meta or { time = one.row.meta.time, status = "open" }) do meta[k] = v end
    for _, k in ipairs({ "yearly", "called_off", "skips", "series", "skipped", "goes_on", "as_usual", "turns_by" }) do meta[k] = nil end
    -- Of what somebody else has meanwhile already it is a time of the same series.
    meta.repeats, meta.repeats_until, meta.round_of, meta.round = nil, nil, U.positive_int(one.row.meta.round_of) or one.row.id, rounds[1]
    meta[event and "date" or "due"] = rounds[1]
    -- Home again, nobody asks any more whether Grandma put the bins out or fed the cat. The bedding that nobody changed
    -- is still to do, until its next round comes.
    if not event then
        meta.over_after = to
        local series = one.row.meta
        -- (Whoever lives elsewhere ticks nothing, and it is not asked of her when they are back.)
        local nxt = person.home and not one.daily and not series.bins_of and not FH.rules.passes(series, one.row.name)
            and D.next_round(FH.rules.todo_series(series), series.repeats, D.add(rounds[#rounds], 1), series.skips, series.repeats_until)
        if nxt and D.add(nxt, -1) > to then meta.over_after = D.add(nxt, -1) end
    end
    if event then
        if not one.hands then meta.with = person.short end
        if day(meta.ends_on) then meta.ends_on = D.add(rounds[1], D.diff(day(one.row.meta.date), day(meta.ends_on))) end
    end
    if #rounds > 1 or one.daily then
        meta.repeats, meta.repeats_until = one.freq, one.turns and rounds[#rounds] or to
        local others = {}
        for _, iso in ipairs(one.turns and D.occurrences(rounds[1], one.freq, rounds[1], rounds[#rounds]) or {}) do
            if not FH.util.contains(rounds, iso) then others[#others + 1] = iso end
        end
        meta.skips = #others > 0 and table.concat(others, ", ") or nil
    else
        meta.usual = D.short(rounds[1]):match("^%a+") .. (meta.time and (" " .. meta.time) or "")
    end
    local copy = A.copy_of(one.kind, one.row, meta, (not event or one.hands) and person.id or one.row.ownerId, env)
    return { op = "remove", carrier = event and "event" or "todo", id = copy.id }, Y.skip(one, rounds[1], to, env, true)
end

-- The bin days of the residences that are no chore yet, a row for each residence.
function Y.bin_days(env, from, to, todos, homes)
    local head, out = FH.rules.entity_clause("residence", env.tax), {}
    homes = homes or head and (mah.db.mrql_query(head .. " ORDER BY meta.moved_in ASC", { limit = 100, scope = "global" }) or {}).items or {}
    for _, home in ipairs(homes) do
        local set, rounds = type(home.meta) == "table" and home.meta.trash_days, {}
        for _, todo in ipairs(todos) do if type(todo.meta) == "table" and tonumber(todo.meta.bins_of) == home.id then set = nil end end
        for i = 0, type(set) == "table" and D.diff(from, to) or -1 do
            if FH.util.contains(set, D.weekday_name(D.add(from, i))) then rounds[#rounds + 1] = D.add(from, i) end
        end
        if #rounds > 0 then out[#out + 1] = { kind = "bins", row = { id = home.id, name = "Bins out: " .. (home.name or ""), meta = {} }, rounds = rounds, freq = "weekly", daily = false, on = false } end
    end
    return out
end

local function written(list)
    local out = {}
    for _, one in ipairs(list) do if #one.dates > 0 then out[#out + 1] = one.key .. " " .. table.concat(one.dates, " ") end end
    return #out > 0 and table.concat(out, "; ") or nil
end
local function note_down(list, key, dates)
    local at = nil
    for _, one in ipairs(list) do if one.key == key then at = one end end
    if not at then
        at = { key = key, dates = {} }
        list[#list + 1] = at
    end
    for _, iso in ipairs(dates) do if not FH.util.contains(at.dates, iso) then at.dates[#at.dates + 1] = iso end end
end

Y.left_out, Y.written, Y.note_down = left_out, written, note_down

-- What was removed is back under another id: what a trip did with it is still about it.
function Y.known_as(kind, old, id, env)
    for _, row in ipairs(away_rows(env)) do
        local list, found = left_out(type(row.meta) == "table" and row.meta or {}), false
        for _, one in ipairs(list) do
            if one.kind == kind and one.id == old then one.key, found = kind .. (one.given and ">" or ":") .. U.int(id), true end
        end
        if found then A.set_meta("group", row, { skipped = written(list) }) end
    end
end

local function on_its_days(meta, iso)
    local first = first_day(meta)
    return first ~= nil and iso >= first and iso <= (day(meta.ends_on) or first)
end
Y.on_its_days = on_its_days
-- `skipped` with the rounds of its own days only.
function Y.of_its_days(text, meta)
    local list = left_out({ skipped = text })
    for _, one in ipairs(list) do
        for i = #one.dates, 1, -1 do if not on_its_days(meta, one.dates[i]) then table.remove(one.dates, i) end end
    end
    return written(list)
end

-- "Climbing on Wed 6 Jan and 3 more"
local function some(list, env)
    table.sort(list, function(a, b) return a.iso .. a.name < b.iso .. b.name end)
    return A.brief(list[1].name) .. " on " .. D.short(list[1].iso, env.today) .. (#list > 1 and " and " .. #list - 1 .. " more" or "")
end

-- Whether a round is still left out, and would take place otherwise.
local function is_off(meta, iso, given)
    return tostring(meta.skips):find(iso, 1, true) and (given or tostring(meta.called_off):find(iso, 1, true))
        and not (D.parse(meta.repeats_until) and meta.repeats_until < iso) or false
end

-- Takes the rounds `dates` of an entry back from whoever has them meanwhile. Returns those that
-- were still to come, and adds to `ops`.
local function take_back(kind, row, dates, env, ops)
    local carrier, field = kind == "group" and "event" or "todo", kind == "group" and "date" or "due"
    local out, ahead, past = {}, A.stand_ins(carrier, kind, row, env)
    for _, id in ipairs(past) do ahead[#ahead + 1] = A.entry(kind, id, carrier, env.tax) end
    for _, one in ipairs(ahead) do
        local meta, days, left = one.meta, {}, {}
        local from, freq = day(meta[field]), (meta.repeats or "") ~= "" and meta.repeats or nil
        local to = freq and day(meta.repeats_until) or not freq and from
        for _, iso in ipairs(meta.status ~= "done" and from and to and dates or {}) do
            if iso >= from and iso <= to and not tostring(meta.skips):find(iso, 1, true) then days[#days + 1] = iso end
        end
        for _, iso in ipairs(#days > 0 and freq and D.occurrences(from, freq, env.today > from and env.today or from, D.add(to, 1), meta.skips) or {}) do
            if not FH.util.contains(days, iso) then left[#left + 1] = iso end
        end
        if #left > 0 then
            ops[#ops + 1] = A.set_meta(kind, one, { [field] = left[1] > from and FH.util.contains(days, from) and left[1] or meta[field], repeats_until = left[#left],
                skips = (meta.skips and meta.skips .. ", " or "") .. table.concat(days, ", ") })
        elseif #days > 0 then
            -- With something attached to it, it stays.
            local fine, gone = pcall(A.OPS.delete, { carrier = carrier, id = one.id, once = true, along = true }, env)
            if fine then ops[#ops + 1] = gone.undo else days = {} end
        end
        for _, iso in ipairs(days) do out[#out + 1] = iso end
    end
    return out
end

-- What was skipped because of a trip or the holidays, and falls on none of their days any more,
-- comes back. `rest` are the rows they go on as: none when they are removed, two when a day was
-- taken out of the middle. What another trip is about as well stays off, and is its own from then
-- on; what was put back or changed by hand meanwhile is left alone. Returns { skipped, ops, said }:
-- what `skipped` says now, the undos, and a sentence for the message.
function Y.settle(env, trip, rest)
    local list, ops, kept, back, stay, others, own = left_out(trip.meta), {}, {}, {}, {}, {}, { [trip.id] = true }
    for _, row in ipairs(rest) do own[row.id] = true end
    for _, row in ipairs(away_rows(env)) do
        row.meta = type(row.meta) == "table" and row.meta or {}
        if not own[row.id] and (day(row.meta.starts_on) or absence(env, row)) then
            others[#others + 1] = { row = row, ours = concerned(env, row), stays = goes_on(row.meta), more = {} }
        end
    end
    local function also_away(kind, row, iso)
        for _, other in ipairs(others) do
            if on_its_days(other.row.meta, iso) and not other.stays[(row.name or ""):lower()] then
                local with = other.ours(kind, row)
                -- The kit stays unpacked while the lesson is off.
                for _, one in ipairs(kind == "note" and stay or {}) do
                    if one.iso >= iso and D.diff(iso, one.iso) <= 3 and one.other == other and Y.goes_with(row.name, one.name) then with = true end
                end
                if with then return other end
            end
        end
        return nil
    end
    -- The lessons first, and then what goes with them. Each row is written once.
    table.sort(list, function(a, b) return a.key < b.key end)
    local rows, days = {}, {}
    -- Shifts that were within the days it had, and go on beyond those it has now, are there again.
    local was_to, now_to = day(trip.meta.ends_on) or first_day(trip.meta), nil
    for _, row in ipairs(rest) do
        local last = day(row.meta.ends_on) or first_day(row.meta)
        if last and (not now_to or last > now_to) then now_to = last end
    end
    local function too_long(one, iso)
        if one.kind ~= "group" or not was_to or not now_to or now_to >= was_to then return false end
        local fine, row = pcall(A.entry, "group", one.id, "event", env.tax)
        local first, last = fine and day(row.meta.date), fine and day(row.meta.ends_on)
        local ends = first and last and last > first and D.add(iso, D.diff(first, last))
        return ends and ends <= was_to and ends > now_to or false
    end
    for _, one in ipairs(list) do
        local here, gone, carrier = {}, {}, one.kind == "group" and "event" or "todo"
        for _, iso in ipairs(one.dates) do
            local still = false
            for _, row in ipairs(rest) do still = still or on_its_days(row.meta, iso) end
            if still and iso >= env.today and too_long(one, iso) then still = false end
            if still then here[#here + 1] = iso elseif iso >= env.today then gone[#gone + 1] = iso end
        end
        kept[#kept + 1] = { key = one.key, dates = here }
        local fine, row = true, rows[one.kind .. one.id]
        if not row and #gone > 0 then fine, row = pcall(A.entry, one.kind, one.id, carrier, env.tax) end
        -- What was changed "from now on" since then is in several parts.
        local parts = fine and #gone > 0 and { row } or {}
        if parts[1] and row.meta.series then for _, part in ipairs(A.later_parts(carrier, one.kind, row, env.today, env, true)) do parts[#parts + 1] = part end end
        for _, part in ipairs(parts) do
            local key, off = one.kind .. part.id, {}
            part = rows[key] or part
            for _, iso in ipairs(gone) do
                local other = not one.given and is_off(part.meta, iso) and also_away(one.kind, part, iso)
                if other then
                    note_down(other.more, one.key, { iso })
                    stay[#stay + 1] = { name = part.name or "", iso = iso, other = other }
                elseif is_off(part.meta, iso, one.given) then
                    off[#off + 1] = iso
                end
            end
            if one.given and #off > 0 then off = take_back(one.kind, part, off, env, ops) end
            if #off > 0 and not rows[key] then
                part.back, rows[key] = {}, part
                days[#days + 1] = { kind = one.kind, row = part }
            end
            for _, iso in ipairs(off) do
                table.insert(part.back, iso)
                back[#back + 1] = { name = part.name or "", iso = iso }
            end
        end
    end
    for _, one in ipairs(days) do ops[#ops + 1] = A.bring_back(one.kind, one.row, one.row.back, env) end
    for _, other in ipairs(others) do
        if #other.more > 0 then
            local all = left_out(other.row.meta)
            for _, one in ipairs(other.more) do note_down(all, one.key, one.dates) end
            ops[#ops + 1] = A.set_meta("group", other.row, { skipped = written(all) })
        end
    end
    return { skipped = written(kept) or A.NONE, ops = ops, said = (#back > 0 and " " .. some(back, env) .. (#back == 1 and " is back." or " are back.") or "")
        .. (#stay > 0 and " " .. some(stay, env) .. (#stay == 1 and " stays off: " or " stay off: ") .. A.brief(stay[1].other.row.name) .. "." or "") }
end

-- What a trip left out on days it does not have any more, since those were changed on its own
-- page: { name, iso } for each round.
local function stale(trip, list, today)
    -- (All of them, when the trip itself is gone.)
    local out = {}
    for _, one in ipairs(left_out(trip.meta)) do
        local row = list.all[one.kind .. one.id]
        for _, iso in ipairs(row and one.dates or {}) do
            if iso >= today and not on_its_days(trip.meta, iso) and is_off(row.meta, iso, one.given) then out[#out + 1] = { name = row.name or "", iso = iso } end
        end
    end
    return out
end

-- "Thu 7 Jan and Thu 14 Jan stay skipped", "Thu 7 Jan and 3 more stay skipped".
local function stay_skipped(days, env)
    local out = {}
    for i, iso in ipairs(days) do out[i] = D.short(iso, env.today) end
    if #out > 3 then out = { out[1], #out - 1 .. " more" } end
    return FH.shopping.names(out) .. (#days == 1 and " stays" or " stay") .. " skipped"
end

-- A series comes on other days from now on, and what was left out of it goes along. `was` is its
-- meta before, `from` the round it was changed from, and `split` says that a copy keeps what came
-- sooner. What a trip or the holidays had skipped is worked out again from their days. What was
-- skipped by hand, or put on another day, is the round of the same week, or of the same month; a
-- round that has none falls away. Returns { undo, ops, said }: the undo of the row, those of the
-- trips, and sentences for the message; or nil where nothing was left out. In `row.carried` stands
-- where each of these days went, or false (`follow` in src/36-actions.lua).
function Y.carry(kind, row, was, from, split, env)
    local meta, note, field = row.meta, kind == "note", kind == "note" and "due" or "date"
    local function rhythm(of)
        if note then return FH.rules.todo_series(of), of.repeats end
        return day(of.date), FH.rules.event_repeats(of)
    end
    local first, freq = rhythm(meta)
    local old_first, old_freq = rhythm(was)
    local old, later, begins = {}, {}, day(meta[field])
    -- What lies after its end is the next part's, or waits until it goes on again.
    for _, iso in ipairs(days_in(was.skips)) do table.insert(D.parse(was.repeats_until) and iso > was.repeats_until and later or old, iso) end
    if #old == 0 or not begins or not first or (freq or "") == "" or (old_freq or "") == "" then return nil end
    local cut = from < begins and from or begins
    local function round(iso) return D.next_repeat(first, freq, iso) == iso end
    local months = D.REPEAT_MONTHS[freq] or freq:find("^month_") or freq == "yearly"
    -- The round that takes the place of the one on `iso`. The day she has just put the series on
    -- takes place in any case.
    local function instead(iso)
        if iso <= begins then return nil end
        if round(iso) then return iso end
        if note and A.EVERY_N[freq] or freq == "daily" or freq == "weekdays" or note and A.EVERY_N[old_freq] or old_freq == "daily" or old_freq == "weekdays" then return nil end
        local monday, near = D.week_start(iso), nil
        local here = D.next_repeat(first, freq, months and D.month_start(iso) or monday)
        if here and here > begins and (months and here:sub(1, 7) == iso:sub(1, 7) or not months and here <= D.add(monday, 6)) then near = here end
        -- "The 31st" that is the 1st from now on, or a Sunday that is a Monday.
        for i = 3, 1, -1 do
            for _, other in ipairs({ D.add(iso, i), D.add(iso, -i) }) do
                if (months or not near) and other > begins and round(other) then near = other end
            end
        end
        return near
    end

    -- The trips and holidays that had left something out of it.
    local called, keys, breaks = days_in(was.called_off), { [kind .. U.int(row.id)] = true }, {}
    local series = tostring(was.series or meta.series or ""):match("^" .. kind .. " (%d+)$")
    if series then keys[kind .. series] = true end
    for _, trip in ipairs(away_rows(env)) do
        trip.meta = type(trip.meta) == "table" and trip.meta or {}
        for _, one in ipairs(trip.meta.skipped and left_out(trip.meta) or {}) do
            if keys[one.kind .. one.id] then
                local at = { trip = trip, key = one.key, given = one.given, had = {}, kept = {}, back = {} }
                for _, iso in ipairs(one.dates) do
                    local off = FH.util.contains(old, iso) and (one.given or FH.util.contains(called, iso))
                    -- One that was put back by hand is on, and so is the one that takes its place.
                    local into = iso < cut and "kept" or off and "had" or D.next_round(old_first, old_freq, iso, nil, was.repeats_until) == iso and "back" or "kept"
                    table.insert(at[into], iso)
                end
                if #at.had > 0 then breaks[#breaks + 1] = at end
            end
        end
    end

    local skips, off, moved, hand, gone = {}, {}, {}, {}, {}
    local function add(into, iso) if not FH.util.contains(into, iso) then into[#into + 1] = iso end end
    -- What was left out in this very change, such as the one round that was moved with it.
    for _, iso in ipairs(days_in(meta.skips)) do if not FH.util.contains(old, iso) then add(skips, iso) end end
    for _, iso in ipairs(later) do
        add(skips, iso)
        if FH.util.contains(called, iso) then add(off, iso) end
    end
    for _, iso in ipairs(old) do
        local by_trip, was_off = false, FH.util.contains(called, iso)
        for _, at in ipairs(breaks) do
            by_trip = by_trip or FH.util.contains(at.had, iso) or note and A.EVERY_N[old_freq] and not was_off and on_its_days(at.trip.meta, iso) or false
        end
        if iso < cut then
            if not split then
                add(skips, iso)
                if was_off then add(off, iso) end
            end
        elseif not by_trip then
            local now = instead(iso)
            moved[iso] = now or false
            if now then add(skips, now) end
            if now and was_off then add(off, now) end
            if was_off and now and now >= env.today then add(hand, now) end
            -- Before the day it begins on now there is nothing to say.
            if was_off and not now and iso >= env.today and iso >= begins then gone[#gone + 1] = iso end
        end
    end

    local said, ops = {}, {}
    if #hand > 0 then
        local only = nil
        for iso, now in pairs(moved) do if now == hand[1] and iso ~= now and FH.util.contains(called, iso) then only = iso end end
        table.sort(hand)
        said[1] = #hand == 1 and only and D.short(hand[1], env.today) .. " is skipped in place of " .. D.short(only, env.today) .. "." or stay_skipped(hand, env) .. "."
    end
    for _, at in ipairs(breaks) do
        local trip, list, now, ahead = at.trip, left_out(at.trip.meta), {}, {}
        for i, iso in ipairs(at.back) do at.back[i] = instead(iso) or iso end
        local last = day(trip.meta.ends_on) or first_day(trip.meta)
        local start = first_day(trip.meta) > begins and first_day(trip.meta) or D.add(begins, 1)
        for _, iso in ipairs(start <= last and D.occurrences(first, freq, start, D.add(last, 1), nil, meta.repeats_until) or {}) do
            if not FH.util.contains(at.back, iso) and not FH.util.contains(skips, iso) then
                add(skips, iso)
                if not at.given then add(off, iso) end
                now[#now + 1] = iso
                if iso >= env.today and not at.given then ahead[#ahead + 1] = iso end
            end
        end
        -- "Every 3 days" is counted from the day it is done, so nothing may be due in between.
        for i = 0, #now > 0 and note and A.EVERY_N[freq] and D.diff(start, last) or -1 do add(skips, D.add(start, i)) end
        for _, one in ipairs(list) do if one.key == at.key then one.dates = at.kept end end
        note_down(list, kind .. (at.given and ">" or ":") .. U.int(row.id), at.back)
        note_down(list, kind .. (at.given and ">" or ":") .. U.int(row.id), now)
        local name = A.brief(trip.name)
        if #ahead > 0 then said[#said + 1] = stay_skipped(ahead, env) .. ": " .. name .. "."
        elseif not at.given then said[#said + 1] = "Nothing of it is skipped for " .. name .. " any more." end
        ops[#ops + 1] = A.set_meta("group", trip, { skipped = written(list) or A.NONE })
    end
    if #gone > 0 then
        local back = #gone == 1 and gone[1] == begins
        said[#said + 1] = D.short(gone[1], env.today) .. (back and " takes place." or (#gone > 1 and " and " .. #gone - 1 .. " more" or "") .. (#gone > 1 and " were" or " was") .. " skipped, and " .. (#gone > 1 and "are" or "is") .. " not among its days any more.")
    end
    table.sort(skips)
    table.sort(off)
    row.carried = moved
    return { ops = ops, said = #said > 0 and " " .. table.concat(said, " ") or "",
        undo = A.set_meta(kind, row, { skips = #skips > 0 and table.concat(skips, ", ") or A.NONE, called_off = #off > 0 and table.concat(off, ", ") or A.NONE }) }
end

-- Trips are deleted on the host's own page, which tells the hub nothing. So what each of them left
-- out is kept here as well: { ["12"] = { name, meta } }, with only its days and `skipped` in `meta`.
Y.KEPT = "away:kept"
local function kept_trips()
    local out = {}
    local kept = mah.kv.get(Y.KEPT)
    for id, one in pairs(type(kept) == "table" and kept or {}) do
        if U.positive_int(id) and type(one) == "table" and type(one.name) == "string" and type(one.meta) == "table" and type(one.meta.skipped) == "string" then out[tostring(id)] = one end
    end
    return out
end

-- Written with every change of `skipped` (A.set_meta). Without a `meta` it is forgotten.
function Y.remember(id, name, meta)
    local kept, key = kept_trips(), U.int(id)
    if not kept[key] and not (meta and meta.skipped) then return end
    for old, one in pairs(kept) do
        local last = day(one.meta.ends_on) or first_day(one.meta)
        if not last or last < mah.util.today() then kept[old] = nil end
    end
    kept[key] = meta and meta.skipped and { name = name or "", meta = { starts_on = meta.starts_on, date = meta.date, ends_on = meta.ends_on, skipped = meta.skipped } } or nil
    if next(kept) then mah.kv.set(Y.KEPT, kept) else mah.kv.delete(Y.KEPT) end
end

-- The trips of these days that were deleted, as rows. For an account that sees only a part, every
-- trip outside of it would look deleted.
local function gone_trips(env, from, stop, known)
    local out, p = {}, type(env.ctx) == "table" and type(env.ctx.principal) == "table" and env.ctx.principal or {}
    if U.positive_int(p.scopeGroupId) then return out end
    for id, one in pairs(kept_trips()) do
        local first, last = first_day(one.meta), day(one.meta.ends_on) or first_day(one.meta)
        if first and last >= env.today and first < stop and last >= from and not (known and known[id]) then
            -- No row and no error: it was looked for and is not there.
            local row, err = mah.db.get_group(tonumber(id))
            if not row and not err then out[#out + 1] = { id = tonumber(id), name = one.name, meta = one.meta } end
        end
    end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
end

A.op("away_gone", function(args, env)
    local trip = nil
    for _, one in ipairs(gone_trips(env, env.today, "9999-12-31")) do if one.id == U.positive_int(args.id) then trip = one end end
    if not trip then A.fail("That is back already. Reload the page.") end
    local back = Y.settle(env, trip, {})
    if #back.ops == 0 then A.fail("That is back already. Reload the page.") end
    Y.remember(trip.id)
    table.insert(back.ops, { op = "away_keep", id = trip.id, name = trip.name, meta = trip.meta })
    return { message = FH.util.trim(back.said), undo = { op = "undo_all", ops = back.ops } }
end)

-- Only as an undo of that.
A.op("away_keep", function(args)
    local meta = type(args.meta) == "table" and args.meta or {}
    if not U.positive_int(args.id) or type(args.name) ~= "string" or type(meta.skipped) ~= "string" then A.fail("That cannot be undone here.") end
    Y.remember(args.id, args.name, meta)
    return { message = "Undone." }
end)

A.op("away_back", function(args, env)
    local trip = A.entry("group", args.id, args.carrier == "event" and "event" or "trip", env.tax)
    local back = Y.settle(env, trip, { trip })
    if #back.ops == 0 then A.fail("That is back already. Reload the page.") end
    back.ops[#back.ops + 1] = A.set_meta("group", trip, { skipped = back.skipped })
    return { message = FH.util.trim(back.said), undo = { op = "undo_all", ops = back.ops } }
end)

-- One thing of the list takes place after all, and is not asked about again.
A.op("away_put_back", function(args, env)
    local trip = A.entry("group", args.trip, args.carrier == "event" and "event" or "trip", env.tax)
    local row = A.entry(args.rule == "todo_due" and "note" or "group", args.id, args.rule == "todo_due" and "todo" or "event", env.tax)
    local out, on = A.OPS.put_back({ rule = args.rule, id = args.id, dates = args.dates }, env), tostring(trip.meta.goes_on or "")
    if not goes_on(trip.meta)[plain(row.name):lower()] then
        out.undo = { op = "undo_all", ops = { out.undo, A.set_meta("group", trip, { goes_on = (on ~= "" and on .. "; " or "") .. plain(row.name) }) } }
    end
    return out
end)

-- What was skipped is named one by one: she cannot look it up anywhere else.
local function in_full(names)
    if #names > 12 then return table.concat(names, ", ", 1, 11) .. " and " .. #names - 11 .. " more" end
    return #names > 1 and table.concat(names, ", ", 1, #names - 1) .. " and " .. names[#names] or names[1] or ""
end

-- Bin day becomes a chore first, one for each of its weekdays, which goes with it when this is undone (`ops`). Returns them with
-- the rounds of `one`, in the shape of Y.list.
local function bin_chores(one, ops, env)
    local chores, rows = A.OPS.bins({ id = one.row.id }, env)
    local parts = {}
    for _, row in ipairs(rows) do
        local part = { kind = "note", row = row, rounds = {}, freq = "weekly" }
        for _, iso in ipairs(one.rounds) do if D.weekday(iso) == D.weekday(row.meta.due) then part.rounds[#part.rounds + 1] = iso end end
        part.now = part.rounds[1] == row.meta.due
        if #part.rounds > 0 then parts[#parts + 1] = part end
    end
    for _, op in ipairs(chores.undo.ops) do ops[#ops + 1] = op end
    return parts
end

-- They take turns, and with Jonas's Saturday in the holiday Lena has the one before it and the one after it: his is put
-- off until then with one tap. `one` as it is before anything is skipped; nil where nobody has it twice.
local function twice_in_a_row(one, env)
    local meta, row = one.row.meta, one.row
    if one.kind ~= "note" or #one.rounds == 0 or tostring(meta.with):find(FH.rules.TURNS, 1, true) ~= 1 or FH.rules.by_week(meta) or FH.hub.DAILY[meta.repeats] then return nil end
    local _, others = tostring(meta.with):gsub(",", ",")
    if (#one.rounds + 1) % (others + 2) ~= 0 then return nil end
    local anchor = FH.rules.todo_series(meta)
    local nxt = anchor and D.next_round(anchor, meta.repeats, D.add(one.rounds[#one.rounds], 1), meta.skips, meta.repeats_until)
    local holder, with = A.whose_round(row, one.rounds[1], env)
    local who = nxt and holder and H.person_in(env, holder)
    if not who or not with then return nil end
    return { label = who.short .. " does " .. A.brief(row.name) .. " on " .. D.short(nxt, env.today) .. " instead", op = { op = "move", rule = "todo_due", id = row.id, span = "every", first_on = nxt, only = nxt, person_id = tostring(holder), with = with } }
end

A.op("away", function(args, env)
    local fair = {}
    local event = args.carrier == "event"
    local trip = A.entry("group", args.id, event and "event" or "trip", env.tax)
    if args.starts ~= first_day(trip.meta) or args.ends ~= (day(trip.meta.ends_on) or args.starts) then
        A.fail((event and "It" or "The trip") .. " has other days now. Reload the page.")
    end
    local list = Y.list(env, trip)
    if not list then A.fail("That" .. (event and "" or " trip") .. " is over.") end
    local wanted, gives, ops, names, dishes, stay, dinner, given, out_now = {}, {}, {}, {}, {}, {}, {}, {}, left_out(trip.meta)
    local who_has_it, usual, told = {}, {}, {}
    for _, key in ipairs(type(args.items) == "table" and args.items or {}) do
        key = tostring(key)
        -- "group:7+group:9" is one job on two weekdays.
        for one in (key:find("^dinner:") and "" or key):gmatch("[^+]+") do wanted[one] = true end
        if key:find("^dinner:") then wanted[key] = true end
    end
    -- What is ticked nobody has to do, whoever stands beside it.
    for _, text in ipairs(type(args.meanwhile) == "table" and args.meanwhile or {}) do
        local keys, id = tostring(text):match("^(%S+) (%w+)$")
        for key in (keys or ""):gmatch("[^+]+") do
            if id == "0" then wanted[key] = true elseif id == "self" then usual[key] = not wanted[key] or nil elseif not wanted[key] then gives[key] = A.person(id, env) end
        end
    end
    -- Who does it all the same. What is not in the list any more stays as it was said.
    local same, listed = {}, {}
    for _, one in ipairs(list.rows) do
        local name = plain(one.row.name)
        if usual[Y.key(one)] and not FH.util.contains(same, name) then same[#same + 1] = name end
        listed[name:lower()] = true
    end
    for name in tostring(trip.meta.as_usual or ""):gmatch("[^;]+") do
        name = FH.util.trim(name)
        if not listed[name:lower()] then same[#same + 1] = name end
    end
    same = #same > 0 and table.concat(same, "; ") or A.NONE
    -- Nothing ticked: it all goes on, and is not asked again. While all of them are away, who feeds the cat is still to be said.
    if not next(wanted) and not next(gives) then
        local open, names_on, seen = false, {}, {}
        for _, one in ipairs(list.rows) do
            local name = one.row.name or ""
            if one.waits or usual[Y.key(one)] then seen[name] = true
            elseif one.ask and (not list.some or one.ask == "child" and not seen[name]) then open = true
            elseif not seen[name] then names_on[#names_on + 1], seen[name] = (name:gsub(";", ",")), true end
        end
        if #names_on == 0 and not next(usual) and open then return { message = "Nothing was changed. It is all still open." } end
        return { message = open and "The rest goes on. Who does what is marked “nobody yet” is still to be said." or #list.off > 0 and "Nothing else is skipped. The rest goes on." or "Nothing is skipped. It all goes on.",
            undo = A.set_meta("group", trip, { goes_on = #names_on > 0 and table.concat(names_on, "; ") or nil, as_usual = same }) }
    end
    for name in tostring(trip.meta.goes_on or ""):gmatch("[^;]+") do stay[#stay + 1] = FH.util.trim(name) end
    for _, one in ipairs(list.rows) do
        local name, other = one.row.name or "", one.ask and gives[Y.key(one)] or nil
        if #ops >= 90 then A.fail("These are too many at once. Untick some of them.") end
        if other then
            -- Of those who take turns: two in a row, unless they swap.
            local swap = one.kind == "note" and #one.rounds == 1 and A.swap(FH.rules.get("todo_due"), one.row, { only = one.rounds[1], person_id = other.id }, env)
                or one.kind == "group" and one.turns and #one.rounds == 1 and A.swap(FH.rules.get("event_date"), one.row, { only = one.rounds[1], with = other.short }, env) or nil
            if swap and swap.op.only <= list.to then swap = nil end
            for _, part in ipairs(one.kind == "bins" and bin_chores(one, ops, env) or { one }) do
                local copy, skip = Y.give(part, list.to, other, env)
                table.insert(ops, 1, copy)
                if one.kind ~= "bins" then ops[#ops + 1] = skip end
                note_down(out_now, part.kind .. ">" .. U.int(part.row.id), part.rounds)
            end
            local whole = one.daily and not one.turns
            who_has_it[#who_has_it + 1] = { name = A.brief(name), who = other.short }
            -- Mondays and Fridays of one chore are said once.
            local head = " " .. A.brief(name) .. ": " .. (one.ask == "child" and "with " or "") .. other.short .. ", "
            local too = swap and A.has_next(swap, other.id, one.row, one.rounds[1], env) ~= "" and swap.op.only or nil
            local at = not whole and told[head] or { n = #given + 1, days = {}, too = {} }
            if not whole then told[head] = at end
            for _, iso in ipairs(one.rounds) do at.days[#at.days + 1] = iso end
            at.too[#at.too + 1] = too
            table.sort(at.days)
            table.sort(at.too)
            given[at.n] = head .. (whole and D.short(one.rounds[1], env.today) .. (one.rounds[2] and " to " .. D.short(list.to, env.today) or "") or Y.when(at.days)) .. "."
                .. (#at.too > 0 and " " .. other.short .. " has " .. FH.asks.days_text(at.too, env) .. " as well." or "")
            fair[#fair + 1] = swap
            for i = #stay, 1, -1 do if stay[i] == plain(name) then table.remove(stay, i) end end
        elseif wanted[Y.key(one)] then
            if one.kind == "dinner" then
                for _, iso in ipairs(one.rounds) do dinner[iso] = "" end
            elseif one.kind == "bins" then
                for _, part in ipairs(bin_chores(one, ops, env)) do
                    Y.skip(part, list.from, list.to, env)
                    note_down(out_now, Y.key(part), part.rounds)
                end
            else
                fair[#fair + 1] = twice_in_a_row(one, env)
                ops[#ops + 1] = Y.skip(one, list.from, list.to, env)
                note_down(out_now, Y.key(one), one.rounds)
            end
            local said = one.kind == "dinner" and dishes or names
            if not FH.util.contains(said, A.brief(name)) then said[#said + 1] = A.brief(name) end
            for i = #stay, 1, -1 do if stay[i] == plain(name) then table.remove(stay, i) end end
        elseif (one.on or list.some) and not usual[Y.key(one)] and not FH.util.contains(stay, plain(name)) then
            stay[#stay + 1] = plain(name)
        end
    end
    if #ops == 0 and not next(dinner) then A.fail("That is skipped already. Reload the page.") end
    local offer = #fair > 0 and (#fair == 1 and fair[1] or { choices = { fair[1], fair[2] } }) or nil
    local left = #stay > 0 and table.concat(stay, "; ") or nil
    ops[#ops + 1] = A.set_meta("group", trip, { goes_on = left or A.NONE, skipped = written(out_now), as_usual = same })
    local message = #names + #dishes == 0 and "" or "Skipped " .. ((event or list.some) and (list.from == list.to and "on " or "from ") .. D.short(list.from, env.today) .. (list.from ~= list.to and " to " .. D.short(list.to, env.today) or "") or "while you are away") .. ": " .. in_full(#names > 0 and names or dishes) .. "." .. (#names > 0 and #dishes > 0 and " Dinners, too: " .. in_full(dishes) .. "." or "")
    -- Of many the days stand on the Week page, and here only who has what.
    if #given > 3 then
        local by, order = {}, {}
        for _, one in ipairs(who_has_it) do
            if not by[one.who] then by[one.who], order[#order + 1] = {}, one.who end
            if not FH.util.contains(by[one.who], one.name) then by[one.who][#by[one.who] + 1] = one.name end
        end
        for i, who in ipairs(order) do order[i] = " " .. who .. " has " .. FH.shopping.names(by[who]) .. "." end
        given = order
    end
    message = FH.util.trim(message .. table.concat(given))
    local out = next(dinner) and W.set_days(env, message, dinner) or { message = message }
    for _, op in ipairs(out.undo and (out.undo.op == "undo_all" and out.undo.ops or { out.undo }) or {}) do ops[#ops + 1] = op end
    out.undo = { op = "undo_all", ops = ops }
    out.offer = out.offer or offer
    return out
end)

-- What a row of the list is called in the form.
function Y.key(one) return one.kind .. ":" .. (one.kind == "dinner" and one.row.id or U.int(one.row.id)) end

-- The list of an event stands on the Week page, which is asked for it by name.
function Y.url(id, date) return W.PATH .. "?week=" .. D.week_start(date) .. "&skip=" .. U.int(id) .. "#away-" .. U.int(id) end

A.op("away_page", function(args, env)
    local row = A.entry("group", args.id, "event", env.tax)
    local from = Y.days(row.meta, env.today)
    if not from then A.fail("That is over.") end
    return { goto_url = Y.url(row.id, from) }
end)

-- Shifts of somebody grown: at home, and not there in the evening. Nothing is ticked in that list. The second value is
-- true for several days of them, whose list stays with the week.
function Y.shifts(env, row)
    local meta, text = row.meta, " " .. tostring(row.name):lower():gsub("[%-%p]", " ") .. " "
    if (meta.repeats or "") ~= "" or not row.ownerId or H.is_child(env.people, row.ownerId) then return false end
    return text:find(" shifts? ") ~= nil or text:find(" nights ", 1, true) ~= nil or text:find(" on call ", 1, true) ~= nil, day(meta.ends_on) ~= nil and day(meta.ends_on) > (day(meta.date) or "")
end

-- What is offered once such an event was added, if anything repeats on its days. `was` is what it
-- was before it moved: then only for days it did not have.
function Y.offer(env, row, was, data)
    local shifts = Y.shifts(env, row)
    if not shifts and not absence(env, row) then return nil end
    local list, new = Y.list(env, row, nil, nil, data), false
    for _, one in ipairs(list and list.rows or {}) do
        for _, iso in ipairs(one.rounds) do new = new or not was or not on_its_days(was, iso) end
    end
    if not new then return nil end
    -- "Gym holiday": the gym, in one tap, and what is packed for it.
    local names, keys = {}, {}
    for _, one in ipairs(list.one and list.rows or {}) do
        if one.on then
            keys[#keys + 1] = Y.key(one)
            if not FH.util.contains(names, A.brief(one.row.name)) then names[#names + 1] = A.brief(one.row.name) end
        end
    end
    if #names > 0 and #names < 4 then
        return { label = "Skip " .. in_full(names) .. " then", op = { op = "away", carrier = "event", id = row.id, starts = first_day(row.meta), ends = day(row.meta.ends_on) or first_day(row.meta), items = keys } }
    end
    return { label = (list.away or shifts) and Y.label(env, row.ownerId, row.meta) or "Skip what repeats then", op = { op = "away_page", id = row.id } }
end

-- ---------------------------------------------------------------------------
-- On the page
-- ---------------------------------------------------------------------------

Y.LABEL = "Skip what repeats while we are away"
-- Of an event of several days, or of one.
local function label_then(meta)
    local first, last = first_day(meta), day(meta.ends_on or meta.last)
    return "Skip what repeats on " .. (last and first and last > first and "these days" or "this day")
end
-- When only some of them are away it is about theirs: "Skip or give away what Jonas has then". `short` is
-- what it is called otherwise.
function Y.label(env, owner_id, meta, short)
    local going, names = not everybody(env, { meta = meta, ownerId = owner_id }) and H.travellers(meta, owner_id, env.people) or {}, {}
    for i, id in ipairs(going) do names[i] = H.person_in(env, id).short end
    return #names == 0 and (short or "Skip what repeats then") or "Skip or give away what " .. FH.shopping.names(names) .. (#names == 1 and " has" or " have") .. " then"
end

-- Of an event: not for the break of one thing, or of the school.
function Y.event_label(env, name, owner_id, meta)
    local sort = Y.sort_of(name, env.people, owner_id, meta.company_text or meta.with)
    if sort == "one" or sort == "school" then return label_then(meta) end
    return Y.label(env, owner_id, { with = meta.company_text or meta.with }, label_then(meta))
end

-- What would be ticked in the list, by its name: she has not said yet that it goes on.
-- How many names are off because of this trip. What was skipped by hand, or is paused anyway, says nothing about it.
local function off_for(trip, list)
    local n, seen, theirs = 0, {}, {}
    for _, one in ipairs(left_out(trip.meta)) do theirs[one.key] = true end
    for _, one in ipairs(list.back) do
        if theirs[(one.rule == "todo_due" and "note" or "group") .. ":" .. FH.ui.int(one.id)] and not seen[one.name] then n, seen[one.name] = n + 1, true end
    end
    return n
end

local function undecided(list)
    local n, seen = 0, {}
    for _, one in ipairs(list.rows) do
        -- And who takes Theo or feeds the cat, until somebody does.
        if (one.on or one.ask and not one.waits and not one.stays and not one.usual) and not seen[one.row.name or ""] then n, seen[one.row.name or ""] = n + 1, true end
    end
    return n
end

-- What the box behind the link has in it, by what the page has read (H.leave_away): "rows" to skip, how many are
-- "off" already, or false. nil when that is not known.
local function has_rows(env, id)
    env.away_has = env.away_has or {}
    for _, row in ipairs(env.away_has[id] == nil and env.away_data and env.away_rows or {}) do
        if row.id == id then
            row.meta = type(row.meta) == "table" and row.meta or {}
            local list = Y.list(env, row, {}, {}, env.away_data)
            local here = list and off_for(row, list) or 0
            local off = list and here + #list.given or 0
            -- Dinner and the bins, which the page has not read, are looked up only where nothing else is left.
            if list and not list.some and #list.rows + off == 0 then list = Y.list(env, row, nil, nil, env.away_data) end
            env.away_has[id] = list and (off > 0 and { off = here, given = #list.given, new = undecided(list) }
                or #list.rows > 0 and not (undecided(list) == 0 and (row.meta.goes_on or row.meta.as_usual or "") ~= "") and "rows") or false
        end
    end
    return env.away_has[id]
end

-- What was done with it: "6 skipped · See list". `new` came to it later, such as the lessons of a week that was added.
local function done_already(has)
    return (has.off > 0 and has.off .. " skipped" or "") .. (has.off > 0 and has.given > 0 and ", " or "") .. (has.given > 0 and has.given .. " given away" or "") .. (has.new > 0 and ", " .. has.new .. " to decide" or "") .. " · See list"
end

-- The way to the list: `label` as long as there is something to skip, and then what is done. nil without either.
function Y.way(env, id, url, label)
    local has = has_rows(env, id)
    if has == false then return nil end
    return U.link(url, type(has) == "table" and done_already(has) or label, "fh-btn")
end

-- On Today and in Coming up: a button that leads to the list, above the first week of it. A trip
-- stands there on every day it takes, and has the button once.
function Y.link(env, item, scope)
    if not env or not env.can_write or item.first and scope ~= "today" then return nil end
    local date = item.date > env.today and item.date or env.today
    if item.rule == "event_date" and Y.absence(item.title, env.people, item.owner_id, item) then
        return Y.way(env, item.id, Y.url(item.id, date), Y.event_label(env, item.title, item.owner_id, item))
    end
    -- (An ordinary week of shifts has its list on the Week page and behind "⋯".)
    if scope ~= "today" and item.rule == "event_date" and item.last and Y.shifts(env, { name = item.title, ownerId = item.owner_id, meta = { repeats = item.repeats, date = item.first or item.date, ends_on = item.last } }) then
        return Y.way(env, item.id, Y.url(item.id, date), Y.label(env, item.owner_id, item))
    end
    if item.rule ~= "trip_start" then return nil end
    return Y.way(env, item.id, W.PATH .. "?week=" .. D.week_start(date) .. "#away-" .. U.int(item.id), Y.label(env, item.owner_id, { with = item.note }, Y.LABEL))
end

-- "Wed 27 Jan", or how often.
-- The day its rhythm goes by: the bins that were moved to Saturday once are still "every Wed".
function Y.usual_day(one)
    local _, round = FH.rules.todo_series(one.kind == "note" and one.row.meta or {})
    return one.now and round or one.rounds[1]
end

function Y.when(rounds)
    if #rounds > 3 then return #rounds .. " times" end
    local out = {}
    for i, iso in ipairs(rounds) do out[i] = D.short(iso) end
    return table.concat(out, ", ")
end

-- "Violin every Wednesday and Friday" is two entries and one line, with one tick.
local function in_lines(list)
    local out, at = {}, {}
    for _, one in ipairs(list.rows) do
        local key = one.kind .. ":" .. (one.row.name or "") .. ":" .. tostring(one.row.ownerId) .. ":" .. tostring(one.who) .. ":" .. tostring(one.preset) .. ":" .. tostring(one.usual)
        local line = one.kind ~= "dinner" and one.freq == "weekly" and at[key] or nil
        if not line then
            line = { one = one, keys = {}, days = {}, rounds = {}, on = false }
            out[#out + 1] = line
            if one.freq == "weekly" then at[key] = line end
        end
        line.keys[#line.keys + 1] = Y.key(one)
        line.on = line.on or one.on
        if one.kind ~= "dinner" and one.kind ~= "bins" then line.days[#line.days + 1] = Y.usual_day(one) end
        for _, iso in ipairs(one.rounds) do
            if not FH.util.contains(line.rounds, iso) then line.rounds[#line.rounds + 1] = iso end
            -- A residence may have two bin days in a week.
            local known = one.kind ~= "bins"
            for _, other in ipairs(line.days) do known = known or D.weekday(other) == D.weekday(iso) end
            if not known then line.days[#line.days + 1] = iso end
        end
    end
    for _, line in ipairs(out) do
        table.sort(line.rounds)
        table.sort(line.days, function(a, b) return (D.weekday(a) + 6) % 7 < (D.weekday(b) + 6) % 7 end)
    end
    return out
end

function Y.form_html(trip, list)
    local calm = {}
    local rows, open, below, id, asks, daily, ticked = {}, {}, nil, "away-" .. U.int(trip.id), false, false, false
    for i, line in ipairs(in_lines(list)) do
        local one, said, names = line.one, { line.one.who }, {}
        asks, daily = asks or one.ask ~= nil and not line.on or false, daily or one.daily or false
        ticked = ticked or line.on or false
        for n, iso in ipairs(line.days) do names[n] = D.short(iso):match("^%a+") end
        said[#said + 1] = one.kind == "dinner" and "dinner" or #names > 1 and "every " .. FH.shopping.names(names) or H.repeats_label(one.freq, line.days[1], one.row.meta.school_days)
        said[#said + 1] = Y.when(line.rounds)
        if one.waits then said[#said + 1] = "waits until you are back" end
        if one.past then said[#said + 1] = "all of it, to " .. D.short(one.past) end
        local name, keys, meanwhile = one.row.name ~= "" and one.row.name or "(unnamed)", table.concat(line.keys, "+"), ""
        if one.ask then
            local owner = one.ask == "child" and one.who:match("^[^,]+")
            if not owner and not line.on and not one.usual then open[#open + 1], below = name, below or i end
            local who, self = { U.option("", "nobody yet", not one.preset and not one.usual) }, one.ask == "job" and one.self
            local same = self and U.option(keys .. " self", tostring(one.row.meta.with):find(FH.rules.TURNS, 1, true) == 1 and "as usual" or self .. ", as usual", one.usual) or nil
            if same and one.usual then table.insert(who, 2, same) end
            for _, p in ipairs(one.takers) do
                if p.id ~= one.row.ownerId or one.partners then who[#who + 1] = U.option(keys .. " " .. U.int(p.id), p.short, p.id == one.preset and not one.usual) end
            end
            if not owner then who[#who + 1] = U.option(keys .. " 0", "nobody, skip it") end
            if same and not one.usual then who[#who + 1] = same end
            local at = id .. "-who-" .. (one.kind == "note" and "" or one.kind .. "-") .. U.int(one.row.id)
            meanwhile = '<div class="fh-away__who"><label for="' .. at .. '">' .. (owner and "Who takes " .. esc(owner) .. "?" or "Meanwhile") .. '<span class="fh-sr-only">, ' .. esc(name) .. "</span></label>" .. U.select(at, "meanwhile[]", table.concat(who)) .. "</div>"
        end
        local about = "<span>" .. esc(name) .. '</span> <span class="fh-muted">' .. esc(table.concat(said, " · ")) .. "</span>"
        rows[i] = '<li><label class="fh-check"><input type="checkbox" name="items[]" value="' .. esc(keys) .. '"' .. (line.on and " checked" or "") .. "> " .. about .. "</label>" .. meanwhile .. "</li>"
        if list.school and not line.on then calm[#calm + 1] = rows[i] end
    end
    -- Most of what is done at home goes on in the school holidays, and is no question.
    local rest = ""
    if #calm > 4 and #calm < #rows then
        for _ = 1, #calm do table.remove(rows) end
        rest = '<details class="fh-reveal"><summary class="fh-link">Goes on as usual (' .. #calm .. ')</summary><ul role="list" class="fh-away__list" aria-label="Goes on as usual">' .. table.concat(calm) .. "</ul></details>"
    end
    local first = first_day(trip.meta)
    if #open > 2 then
        -- One answer for all of them; each can still be somebody else's.
        local who = { U.option("", "choose for each", true) }
        for _, p in ipairs(list.others) do who[#who + 1] = U.option(U.int(p.id), p.short, false) end
        who[#who + 1] = U.option("0", "nobody, skip them", false)
        local at_once = '<li><div class="fh-away__who fh-away__all" data-fh-all><label for="' .. id .. '-all">All ' .. #open .. " with nobody yet, meanwhile</label>" .. U.select(id .. "-all", "", table.concat(who)) .. "</div></li>"
        table.insert(rows, below, at_once)
    end
    return U.form(id .. "-form", "away", { id = trip.id, carrier = not day(trip.meta.starts_on) and "event" or nil, starts = first, ends = day(trip.meta.ends_on) or first })
        .. '<p id="' .. id .. '-says">' .. (list.school and (ticked and "Ticked is what the children go to, and what is for school. Untick what goes on." or "Tick what is off on these days.")
            or asks and (ticked and "Ticked is what is skipped. For the rest, say" or "Say") .. " who does it meanwhile, or tick what nobody has to do."
            or daily and "Ticked is what is skipped. Who feeds the cat meanwhile? Tick only what nobody has to do." or ticked and "Untick what goes on." or #list.off > 0 and "Tick what else is off." or "Nothing is skipped so far. Tick what is.") .. "</p>"
        .. '<ul role="list" class="fh-away__list" aria-describedby="' .. id .. '-says">' .. table.concat(rows) .. "</ul>" .. rest
        .. '<button type="submit" class="fh-btn fh-btn--main">' .. (asks and "Save" or "Skip what is ticked") .. '</button></form>'
end

-- What a deleted trip has left out is still off: a line for each, with the way back. On the Week page those of its days, on
-- Today all of them.
function Y.gone_html(env, trips, data)
    local out = {}
    trips = trips or env.can_write and gone_trips(env, env.today, "9999-12-31") or {}
    data = data or #trips > 0 and Y.repeating(env) or nil
    for _, trip in ipairs(trips) do
        local list = Y.list(env, trip, {}, {}, data)
        local off = list and stale({ meta = { skipped = trip.meta.skipped } }, list, env.today) or {}
        if #off > 0 then
            out[#out + 1] = '<div class="fh-away" id="away-' .. U.int(trip.id) .. '"><p class="fh-away__moved"><strong>' .. esc(trip.name) .. "</strong> was deleted. What was skipped for it is still off. "
                .. U.action("Put back " .. some(off, env), { op = "away_gone", id = trip.id }) .. "</p></div>"
        end
    end
    return table.concat(out)
end

-- One line for each trip of the week that is not over, with the list behind its button.
function Y.week_html(view)
    local env, out, stop = view.env, {}, D.add(view.monday, 7)
    local all = {}
    for _, trip in ipairs(env.can_write and view.data.trips and view.data.trips.items or {}) do all[#all + 1] = trip end
    for _, row in ipairs(env.can_write and view.data.events and view.data.events.items or {}) do
        local meta = type(row.meta) == "table" and row.meta or {}
        if day(meta.date) and not FH.rules.event_repeats(meta) and (row.id == view.skip or absence(env, row) or select(2, Y.shifts(env, row)) and Y.shifts(env, row)) then all[#all + 1] = row end
    end
    local known = {}
    for _, key in ipairs({ "trips", "events" }) do for _, row in ipairs(view.data[key] and view.data[key].items or {}) do known[U.int(row.id)] = true end end
    local gone_now = env.can_write and gone_trips(env, view.monday, stop, known) or {}
    local data = #all + #gone_now > 0 and Y.repeating(env) or nil
    if #gone_now > 0 then out[1] = Y.gone_html(env, gone_now, data) end
    for _, trip in ipairs(all) do
        trip.meta = type(trip.meta) == "table" and trip.meta or {}
        local event = not day(trip.meta.starts_on)
        local from, to = Y.days(trip.meta, env.today)
        local list = from and from < stop and to >= view.monday and Y.list(env, trip, view.data.plans and view.data.plans.items, view.data.residences and view.data.residences.items or {}, data)
        local gone = list and stale(trip, list, env.today) or {}
        if list and not (event and trip.id ~= view.skip and #list.rows + #list.off + #list.given + #list.apart + #gone == 0) then
            local id, first = "away-" .. U.int(trip.id), first_day(trip.meta)
            local ways = {}
            local named = {}
            for _, one in ipairs(list.back) do named[one.name] = (named[one.name] or 0) + 1 end
            for i, one in ipairs(list.back) do
                -- Football on Tuesdays, and the one on Thursdays.
                local on = named[one.name] > 1 and one.dates[1] and " on " .. D.short(one.dates[1]):match("^%a+") or ""
                ways[i] = '<li><span class="fh-muted">' .. esc(one.name .. on) .. "</span> " .. (#one.dates > 0
                    and U.action("Put back", { op = "away_put_back", trip = trip.id, carrier = event and "event" or nil, rule = one.rule, id = one.id, dates = one.dates }, { name = one.name, class = "fh-link" }) or "") .. "</li>"
            end
            local off = #list.off > 0 and ('<div class="fh-away__off"><span class="fh-muted">Skipped already:</span><ul role="list">' .. table.concat(ways) .. "</ul></div>") or ""
            if #list.given > 0 then off = off .. '<p class="fh-muted">Somebody does it meanwhile: ' .. esc(FH.shopping.names(list.given)) .. ".</p>" end
            if #list.apart > 0 then
                local links = {}
                for i, text in ipairs(list.apart) do links[i] = '<a href="' .. esc(list.apart_at[i]) .. '">' .. esc(text) .. "</a>" end
                off = off .. '<p class="fh-muted">Changed for one time, and still on: ' .. table.concat(links, ", ") .. ". Open it to skip it or to give it to somebody.</p>"
            end
            local here = off_for(trip, list)
            local done = here + #list.given
            local on = done == 0 and undecided(list) == 0 and (trip.meta.goes_on or trip.meta.as_usual or "") ~= ""
            local open = '<details class="fh-reveal" id="' .. id .. '"><summary class="fh-btn">' .. (on and "It all goes on · See list" or done > 0 and done_already({ off = here, given = #list.given, new = undecided(list) }) or list.some and Y.label(env, trip.ownerId, trip.meta) or event and label_then(trip.meta) or Y.LABEL) .. "</summary>"
            out[#out + 1] = '<div class="fh-away" data-name="' .. esc(trip.name or "") .. '"><p><strong>' .. U.link(FH.core.entity_url("group", U.int(trip.id)), trip.name or "") .. "</strong> "
                .. esc(D.short(first, env.today) .. (to ~= first and (" to " .. D.short(to, env.today)) or "")) .. "</p>"
                .. (#gone > 0 and ('<p class="fh-away__moved">Its days have changed. ' .. U.action("Put back " .. some(gone, env), { op = "away_back", id = trip.id, carrier = event and "event" or nil }) .. "</p>") or "")
                .. (list.err and U.notice(esc(list.err), true)
                    or #list.rows > 0 and (open .. off .. Y.form_html(trip, list) .. "</details>")
                    or '<div id="' .. id .. '">' .. (off ~= "" and off or '<p class="fh-muted">Nothing that repeats falls on these days.</p>') .. "</div>") .. "</div>"
        end
    end
    return table.concat(out)
end

FH.css.add([[
.fh-away{margin:0 0 .75rem;background:var(--fh-soft);border-radius:.5rem;padding:.25rem .75rem}
.fh-away>p{margin:0;padding:.25rem 0}.fh-away>p a{display:inline-block;padding:.35rem 0}
.fh-away .fh-reveal form{background:var(--fh-surface);max-width:40rem}
.fh-away__off,.fh-away__off ul{display:flex;flex-wrap:wrap;align-items:center;gap:0 .75rem;list-style:none;margin:0;padding:0}
.fh-away__list{list-style:none;margin:0;padding:0}
.fh-away__list .fh-check{border-top:1px solid var(--fh-line);padding:.35rem 0;box-sizing:border-box}
.fh-away__list li:has(.fh-check input:checked) .fh-away__who{display:none}
.fh-away__all{padding:.35rem 0;border-top:1px solid var(--fh-line);font-weight:600}@media (scripting:none){.fh-away__all{display:none}}
.fh-away__who{display:flex;align-items:center;gap:.5rem;padding:0 0 .5rem 2rem}.fh-away__who .fh-input{width:auto;min-width:0}
.fh-away .fh-reveal,.fh-away>div{scroll-margin-top:3rem}
.fh-away__list .fh-check>span:first-of-type{min-width:0;overflow-wrap:anywhere}
@media (min-width:40rem){.fh-away{display:flex;flex-wrap:wrap;align-items:center;gap:0 1rem}.fh-away .fh-reveal{margin:0}.fh-away .fh-reveal[open]{flex:1 0 100%;padding-bottom:.5rem}}
@media print{.fh-away .fh-reveal{display:none}}
]])
