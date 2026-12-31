-- The letterhead says "Sunflower day care", and in the hub it is "Day care". Mostly she is asked along with what is new in it.
-- But a letter that is about some weekdays of a series, or about all dates of a course, is only understood once it is known
-- to be that one: else the other weekdays would go without a word. So there she is asked first, and after a yes the entry has
-- the name that the hub has for it, as if the letter had said so. No writes here.
--
--   P.called(all, known, env)   says for each entry what it may be called in the hub (`v.called`), and gives it that name when she
--                               has said yes; true when one has another name by now, since then the hub has to be looked up again
--   P.called_as(v, again)       `again`, the same entry read anew, with what was found for `v`
--   P.ask_called(look, env)     the question; true while it is open
--   P.closed_name(v)            "Day care" of "Day care closed", which is off then (P.look_at_closed asks)

local R, P, D, H = FH.read, FH.read.parts, FH.dates, FH.hub
local contains = FH.util.contains

local MOST = 4      -- names that are offered

local function named(name) return { title = name, kind = "event" } end

-- What the hub has under other names that say something of the title, the names that are likeliest first: { { name, series, singles } }.
-- nil when it has something under this very name.
local function candidates(v, known, env)
    local out, theirs, from = {}, false, v.date or env.today
    -- ("Kindergarten" at 8:00, and "Day care" is at 8:00 on that day.)
    local function at_its_hour(item) return v.kind == "event" and v.time ~= nil and v.date ~= nil and item.repeats and item.time == v.time and P.next_of(item, v.date) == v.date end
    local function add(item, list)
        local whose = P.whose_is(item, v, env)
        if whose == "other" or R.shift_of(item.name, nil, env.people) then return true end
        if P.same_name(v, item, env.people) then return false end
        local over = item.until_day and item.until_day < from and (P.meta(item.row or {}).series or "") == ""
        if over or item.done or (known.named or {})[P.low(item.name)] or not R.shares(v.title, item.name, env.people) and not at_its_hour(item) then return true end
        local one = nil
        for _, other in ipairs(out) do if P.same_name(named(other.name), item, env.people) then one = other end end
        if not one then
            one = { name = item.name, series = {}, singles = {}, same = false }
            out[#out + 1] = one
        end
        table.insert(one[list], item)
        if whose == "same" then one.same, theirs = true, true end
        return true
    end
    for _, item in ipairs(v.kind == "todo" and known.todos or known.series or {}) do if item.repeats and not add(item, "series") then return nil end end
    for _, item in ipairs(v.kind == "event" and known.singles or {}) do if item.date >= env.today and not add(item, "singles") then return nil end end
    for _, item in ipairs(v.kind == "event" and v.date and known.on[v.date] or {}) do if P.same_name(v, item, env.people) and P.whose_is(item, v, env) ~= "other" then return nil end end
    -- (Theo's is Theo's, whoever else has something like it.)
    for i = #out, 1, -1 do if theirs and not out[i].same then table.remove(out, i) end end
    return out
end

-- The weekdays on which it is in the hub, in one entry or in several.
local function days_there(one)
    local out, n = {}, 0
    for _, item in ipairs(one.series) do
        local m = P.meta(item.row or {})
        for i in pairs(P.weekdays_of(item.repeats, P.day_of(m.date) or item.date, P.day_of(m.ends_on)) or {}) do
            if not out[i] then out[i], n = true, n + 1 end
        end
    end
    return out, n
end

-- "Day care closed", "Sunflower day care: closing days", "No football": the name of what does not take place then, or nil where
-- the title says no such thing. (That there is no school is for src/51-no-school.lua.)
local CLOSED = FH.when.set_of("closed closing closure closures shut cancelled canceled off geschlossen schließtag schließtage schließzeit schließzeiten schließung schliesstag schliesstage schliesszeit schliesszeiten abgesagt entfällt fällt ausfall")
local BESIDE = FH.when.set_of("is are be called day days time times aus due to from at on noon midday early mondays tuesdays wednesdays thursdays fridays summer winter christmas easter")
local NOT = FH.when.set_of("no kein keine")
function P.closed_name(v)
    -- (The hub adds "(no school)" itself.)
    local out, found, bare = {}, false, tostring(v.title):gsub("%b()", " ")
    if v.kind ~= "event" or v.cancelled or FH.away.no_school_on(bare) == "school" then return nil end
    for word in bare:gmatch("%S+") do
        local plain = P.low((word:gsub("[%p]+$", "")))
        if CLOSED[plain] or #out == 0 and NOT[plain] and not found then found = true
        elseif not (found and #out > 0 and BESIDE[plain]) then out[#out + 1] = word end
    end
    while found and #out > 0 and BESIDE[P.low((out[#out]:gsub("[%p]+$", "")))] do out[#out] = nil end
    local name = table.concat(out, " "):gsub("[%s%-,:;]+$", "")
    return found and #name > 1 and name or nil
end

-- "Day care closed on Mondays", "closed for good from 1 August": that calls it off, as if the letter had said so. "Closed from 12:00"
-- is until 12:00 then. For what the hub has under that very name. True when it does.
local function closed_then(v, known, env)
    local name = not v.old_date and v.date and (v.repeats or v.change == "for_good" or v.time) and P.closed_name(v) or nil
    local it = nil
    for _, item in ipairs(name and known.series or {}) do
        if not it and item.repeats and P.same_name(named(name), item, env.people) and P.whose_is(item, v, env) ~= "other" then it = item end
    end
    if not it then return false end
    local begins, ends = it.time, it.time_to
    if v.repeats or v.change == "for_good" then
        if v.time and begins and v.time ~= begins then return false end
        v.cancelled, v.time, v.time_to = true, nil, nil
    elseif not begins or v.time <= begins and (not v.time_to or v.time_to >= (ends or begins)) then
        v.cancelled, v.time, v.time_to = true, nil, nil
    elseif v.time > begins and (not ends or v.time < ends) and (not v.time_to or v.time_to >= (ends or "")) then
        v.time_to, v.time, v.change = v.time, nil, "once"
    else
        return false
    end
    v.title, v.no_school, v.closed = name, nil, true
    return true
end

-- Whether the name decides: the letter or the hub has several weekdays, and not the very same ones in one entry, or it is
-- about all dates of a course.
local function decides(v, one)
    if P.closed_name(v) then return false end
    local want, wanted = P.weekdays_of(v.repeats, v.date, v.ends_on, v.weekday)
    local has, n = days_there(one)
    if want and n > 0 and (n > 1 or wanted > 1) then
        for i = 0, 6 do if has[i] ~= want[i] then return true end end
        if #one.series > 1 or one.series[1].repeats ~= v.repeats then return true end
    end
    if #one.series > 0 and P.another_from(v, one.series) then return true end
    if #one.series > 0 and v.ends_on and v.date and v.ends_on > v.date and not v.repeats and P.on_all_of(one.series, v.date, v.ends_on) then return true end
    return #one.singles > 1 and (v.repeats ~= nil or v.change == "for_good")
end

-- "Football training, every Tuesday at 17:30 from 2 February", and in the hub football is on Tuesdays at 17:00: with a yes that
-- changes from that day on, and not today.
function P.another_from(v, series)
    if not v.repeats or not v.date or v.cancelled then return false end
    for _, item in ipairs(series) do
        local at = P.next_of(item, v.date)
        if at and at == v.date and item.repeats == v.repeats and (item.date < v.date) and (v.time and item.time and v.time ~= item.time or v.time_to and item.time_to and v.time_to ~= item.time_to
            or v.location and not v.maybe_there and (item.location or "") ~= "" and not P.same_place(item.location, v.location, v.change)) then return true end
    end
    return false
end

function P.called(all, known, env)
    local by, again = {}, false
    local function title_of(v) return (v.kind == "event" and not v.shift or v.kind == "todo") and not (v.out and v.on ~= true) and v.title and v.kind .. ":" .. P.low(v.said or v.title) or nil end
    for _, v in ipairs(all) do
        if closed_then(v, known, env) then again = true end
        local said = title_of(v)
        if said then
            by[said] = by[said] or { n = 0 }
            by[said].n = by[said].n + 1
            by[said].answer = by[said].answer or v.answers.called ~= "out" and v.answers.called or nil
        end
    end
    for _, v in ipairs(all) do
        local said = title_of(v)
        -- (Six dates of a course are not asked about six times, either.)
        -- (And what is closed on six days is asked about there.)
        local often = said and by[said].n > 2 and not P.closed_name(v)
        if said and (v.repeats or v.change == "for_good" or v.cancelled and v.weekday or often or v.ends_on and v.date and v.ends_on > v.date and not v.cancelled) then
            local found, any = candidates(v, known, env), often
            for i, one in ipairs(found or {}) do if i <= MOST and decides(v, one) then any = true end end
            if any and found and #found > 0 then by[said].found = by[said].found or found end
            by[said].may_be = by[said].may_be or found
        end
    end
    -- (What she says of one entry goes for the others of that title.)
    for _, v in ipairs(all) do
        local about = title_of(v) and by[title_of(v)] or {}
        local answer, yes = v.answers.called or about.answer, nil
        for _, one in ipairs(answer and (about.found or about.may_be) or {}) do if answer == "yes:" .. P.low(one.name) then yes = one end end
        local found = about.found or yes and about.may_be or nil
        if found then
            v.called = found
            if answer ~= v.answers.called then
                v.answers = FH.util.copy(v.answers)
                v.answers.called = answer
            end
            if yes then
                if not v.change and P.another_from(v, yes.series) then v.change = "for_good" end
                v.title, again = yes.name, true
            elseif answer == "no" then
                v.unlike = {}
                for _, one in ipairs(found) do v.unlike[P.low(one.name)] = true end
            end
        end
    end
    return again
end

-- The same entry, looked at once more.
function P.called_as(v, again)
    again.called, again.title, again.answers, again.unlike, again.change = v.called, v.title, v.answers, v.unlike, again.change or v.change
    if v.closed then again.cancelled, again.time, again.time_to, again.no_school, again.change = v.cancelled, v.time, v.time_to, nil, v.change end
    return again
end

-- "“Day care”, Theo, every weekday 08:00"
local function in_words(one, env)
    local whose, time = {}, nil
    for _, list in ipairs({ one.series, one.singles }) do
        for _, item in ipairs(list) do
            local p = H.person_in(env, item.owner_id)
            if p and not contains(whose, p.short) and not P.low(item.name):find(P.low(p.short), 1, true) then whose[#whose + 1] = p.short end
        end
    end
    for _, item in ipairs(one.series) do
        local at = item.time or ""
        if time ~= nil and time ~= at then time = "" else time = at end
    end
    local text = P.quoted(one.name) .. (#whose > 0 and ", " .. FH.shopping.names(whose) or "")
    if #one.series > 0 then
        local days, n = days_there(one)
        local often = n > 0 and P.weekdays_text(days) or H.repeats_label(one.series[1].repeats, one.series[1].date)
        return text .. (often and ", " .. often or "") .. (time ~= "" and " " .. time or "")
    end
    local on = P.days_in(one.singles)
    return text .. ", " .. #on .. " times from " .. D.short(on[1], env.today) .. " to " .. D.short(on[#on], env.today)
end

function P.ask_called(look, env)
    local found, choices = look.v.called, {}
    if not found then return false end
    for i, one in ipairs(found) do
        if i <= MOST then choices[i] = { value = "yes:" .. P.low(one.name), label = #found == 1 and "Yes, it is" or in_words(one, env) } end
    end
    choices[#choices + 1] = { value = "no", label = "No, something else" }
    -- (What she is asked about is not at the same time as itself.)
    look.asked = {}
    for _, one in ipairs(look.v.answers.called ~= "no" and found or {}) do
        for _, list in ipairs({ one.series, one.singles }) do for _, item in ipairs(list) do look.asked[#look.asked + 1] = item end end
    end
    return look.ask("called", #found == 1 and "Is this your " .. in_words(found[1], env) .. "?" or "Is it one of these?", choices) == nil
end
