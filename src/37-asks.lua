-- FH.asks: what the hub asks about a typed line, one question at a time and each answered
-- with one tap: who "Mum" is, whether Climbing is off that day, which evening a recipe is
-- for. The same question stands in the preview and, unanswered, in the message after saving.
--
-- A question is { text, choices = { { label, op | set, clears } } }. In the preview `set`
-- fills fields of the capture box, as if chosen by hand, and `op` runs an op; `clears` empties
-- the box, because the op did what the line said.

FH.asks = {}
local K, A, D, U = FH.asks, FH.actions, FH.dates, FH.ui

-- ---------------------------------------------------------------------------
-- Who is Mum?
-- ---------------------------------------------------------------------------

-- The people of the hub with one of them also called `name`.
local function with_name(people, person, name)
    local out = {}
    for i, p in ipairs(people) do
        out[i] = p
        if p.id == person.id then
            local copy = { called = { [name:lower()] = true } }
            for k, v in pairs(p) do if k ~= "called" then copy[k] = v end end
            for word in pairs(p.called or {}) do copy.called[word] = true end
            out[i] = copy
        end
    end
    return out
end

-- Mira's mum is not Jonas's: what somebody calls their own family is kept for the person who
-- said it, { mum = "5" } under this key. "Also called" on a page is for everybody, but for "Mum"
-- and "Dad", which only say who it is for the one who speaks. "Granny" on a page is what the whole
-- home calls her, so it holds for whoever has no answer of their own.
local function names_key(me) return "calls:" .. U.int(me.id) end
local function names_of(me)
    local own = mah.kv.get(names_key(me))
    return type(own) == "table" and own or {}
end
-- What somebody calls their own family, { mum = "5" }.
K.called_by = names_of

-- Puts the names the reader uses to the people of `env`, which are read anew for each request.
-- Where nobody knows who is reading, those on the pages hold for all of them.
function K.own_names(env)
    if not env.me then return end
    local own = names_of(env.me)
    for _, p in ipairs(env.people) do
        for word, what in pairs(FH.capture.FAMILY) do
            local mine = own[word] and tostring(own[word]) == U.int(p.id)
            if mine then p.called = p.called or {} end
            if p.called and (mine or own[word] or what == "parent") then p.called[word] = mine or nil end
        end
    end
end

-- Forgets who that is again.
A.op("call_back", function(args, env)
    local name = A.text(args.name, 30):lower()
    if not env.me or not FH.capture.FAMILY[name] then A.fail("That cannot be undone here.") end
    local own = names_of(env.me)
    own[name] = args.was and U.int(args.was) or nil
    if next(own) then mah.kv.set(names_key(env.me), own) else mah.kv.delete(names_key(env.me)) end
    return { message = "Undone." }
end)

-- Who may be meant, those outside the home first. A child is nobody's mum, and she would not
-- call herself so. Who is somebody's dad or grandpa is no mum, as far as the hub was told.
local HE = { dad = true, daddy = true, papa = true, grandpa = true, grandad = true, granddad = true, gramps = true, opa = true, grandfather = true }
-- In a memory they are called what the children call them: "Mama on the swing" may be herself.
local function candidates(env, name, memory)
    local out, home = {}, {}
    local kin, he = FH.capture.FAMILY, HE[name:lower()] or false
    local function other(p)
        for word in pairs(p.called or {}) do if kin[word] and (HE[word] or false) ~= he then return true end end
        return false
    end
    -- Whose mother is whose may say more than that.
    local fitting, not_these = FH.kin.meant_by(env, name)
    if memory then fitting = nil end
    for _, p in ipairs(env.people) do
        local fits = not not_these[p.id] and (not fitting or fitting[p.id])
        if fits and p.role ~= "child" and (memory or not (env.me and env.me.id == p.id)) and not other(p) then table.insert(p.home and home or out, p) end
    end
    for _, p in ipairs(home) do out[#out + 1] = p end
    if not fitting then return out end
    -- Those whose ties fit come before those of whom nothing is known.
    local sorted = {}
    for rank = 1, 3 do for _, p in ipairs(out) do if fitting[p.id] == rank then sorted[#sorted + 1] = p end end end
    return sorted
end

-- The people to choose from, or nothing when the answer would not change the entry:
-- "ring Mum back" is as good without it.
local function who_is(read, text, env)
    local people = read.whois and candidates(env, read.whois, read.kind == "memory") or {}
    if #people == 0 then return {} end
    if read.kind == "memory" then
        -- "Papa and me": he is none of those who are named beside him.
        local out, named = {}, FH.capture.all_about(text, env.people, env.me)
        for _, p in ipairs(people) do
            local there = false
            for _, one in ipairs(named) do there = there or one.id == p.id end
            if not there then out[#out + 1] = p end
        end
        return out
    end
    local function line(all) return FH.capture.parse(text, { today = env.today, people = all, me = env.me, kind = read.kind }) end
    local before, after = line(env.people), line(with_name(env.people, people[1], read.whois))
    return (before.person_id ~= after.person_id or before.with ~= after.with) and people or {}
end

-- Writes down that args.person_id is also called args.name: for whoever says so where it is one
-- of their own family, else on the person's page. With args.id the entry that was
-- just saved from args.text gets the person as well, where nobody was chosen for it since.
A.op("call_name", function(args, env)
    local person, name = A.person(args.person_id, env), A.text(args.name, 30)
    if not person or not name:find("^[%a\128-\255]+$") then A.fail("That name could not be read.") end
    local row, undo = A.entry("group", person.id, "person", env.tax), {}
    local known = type(row.meta.called) == "string" and FH.util.trim(row.meta.called) or ""
    local own = env.me and FH.capture.FAMILY[name:lower()] and names_of(env.me)
    if own then
        undo[1] = { op = "call_back", name = name, was = own[name:lower()] }
        own[name:lower()] = U.int(person.id)
        mah.kv.set(names_key(env.me), own)
    elseif not (person.called and person.called[name:lower()]) then
        local called = known == "" and name or known .. ", " .. name
        if #called > 100 then A.fail("There is no room for another name on " .. person.short .. "'s page.") end
        undo[1] = A.set_meta("group", row, { called = called })
    end
    local message = "The hub knows now that " .. name .. " is " .. person.short .. (own and ", when you say it." or ".")
    if args.id and FH.carrier[args.carrier] then
        local kind = FH.carrier[args.carrier].kind
        local entry = A.entry(kind, args.id, args.carrier, env.tax)
        local read = FH.capture.parse(A.text(args.text, A.LINE_MAX), { today = env.today, people = with_name(env.people, person, name), me = env.me, kind = args.carrier })
        if args.carrier == "memory" then
            local ids = {}
            for i, p in ipairs(FH.memories.people_of(env, "note", { entry })[entry.id] or {}) do ids[i] = p.id end
            ids[#ids + 1] = person.id
            undo[#undo + 1] = A.OPS.memory_edit({ id = entry.id, person_ids = ids }, env).undo
            read = {}
        end
        if read.with and not entry.meta.with and args.carrier ~= "gift_idea" then undo[#undo + 1] = A.set_meta(kind, entry, { with = read.with }) end
        if read.person_id and (entry.ownerId or A.nobody()) == A.nobody() then
            A.write(kind, entry, { owner_id = read.person_id })
            undo[#undo + 1] = { op = "restore", kind = kind, id = entry.id, owner_id = 0, owner_now = read.person_id }
        end
    end
    return { message = message, undo = #undo == 1 and undo[1] or #undo > 1 and { op = "undo_all", ops = undo } or nil, offer = FH.kin.offer_after(env, person, name) }
end)

-- ---------------------------------------------------------------------------
-- No climbing on Wednesday
-- ---------------------------------------------------------------------------

local OFF = { " has been cancelled ", " was cancelled ", " is cancelled ", " cancelled ", " canceled ", " is called off ", " called off ", " is postponed ", " postponed ", " does not take place ", " is off ", " off " }
local NOT_GOING = { "%snot%s+going%s+", "%sisn't%s+going%s+", "%sisnt%s+going%s+", "%saren't%s+going%s+", "%swon't%s+go%s+", "%swont%s+go%s+", "%scan't%s+go%s+", "%scannot%s+go%s+" }
local FILLER = { the = true, a = true, ["and"] = true, ["for"] = true, is = true, s = true }

-- Words that a line has and the entry may not: "climbing training" is Climbing.
local GENERIC = {}
for word in ("training lesson lessons class practice practise appointment session event my our"):gmatch("%a+") do GENERIC[word] = true end

-- The words an entry is looked for by, without names and those above, unless that is all.
function K.words_for(text, people)
    local out, generic = {}, {}
    for word in text:lower():gmatch("[%w\128-\255]+") do
        if not FILLER[word] and not FH.capture.mentioned(word, people) then table.insert(GENERIC[word] and generic or out, word) end
    end
    return #out > 0 and out or generic
end

-- The entries from `from` until before `to` whose name has all these words, each with its rounds:
-- { { item, rounds = { item, ... } } }, events, or to-dos where there is no such event. Those of
-- a person the line names come before all others; the second value is false when a person is
-- named and none of them is about that one.
function K.find(words, named, env, from, to, every, within)
    local ahead, tax = D.diff(from, to), env.tax
    local list, people = {}, {}
    local events, head = FH.hub.events_query(tax, from, { ahead = ahead, grid_from = from, grid_to = to }), FH.rules.entity_clause("todo", tax)
    if #words == 0 then return {}, true end
    if events then list[1] = { key = "events", query = events, complete = true } end
    if head then list[#list + 1] = { key = "todos", query = head .. " AND " .. FH.rules.TODO_OPEN .. ' AND meta.due != "" ORDER BY id ASC', complete = true } end
    for i, p in ipairs(env.people) do people[i] = { id = p.id, name = p.name } end
    local data = FH.hub.fetch(list)
    data.persons = { items = people }
    local all, by_id = { event_date = {}, todo_due = {} }, {}
    for _, item in ipairs(FH.hub.agenda(env.today, data, from, to)) do
        -- With `within` also a later day of what takes several.
        local fits = all[item.rule] ~= nil and (not item.first or within and item.part ~= nil)
        for _, word in ipairs(words) do fits = fits and (" " .. item.title:lower()):find("[^%w\128-\255]" .. word) ~= nil or false end
        local key = fits and item.rule .. item.id
        if key and not by_id[key] then
            by_id[key] = { item = item, rounds = {} }
            table.insert(all[item.rule], by_id[key])
        end
        if key then table.insert(by_id[key].rounds, item) end
    end
    local found, theirs = #all.event_date > 0 and all.event_date or all.todo_due, {}
    for _, one in ipairs(found) do
        for _, p in ipairs(named) do
            if one.item.owner_id == p.id or FH.util.contains(one.item.company or {}, p.id) or (" " .. one.item.title:lower()):find("[^%w]" .. U.first_name(p.name):lower()) then
                theirs[#theirs + 1] = one
                break
            end
        end
    end
    if #theirs > 0 then return theirs, true end
    -- "Eye test" is that one, and not "Theo eye test".
    local same, near = {}, {}
    for _, one in ipairs(found) do if one.item.title:lower() == table.concat(words, " ") then same[#same + 1] = one end end
    -- Without a name it is hers or nobody's, before it is Theo's.
    for _, one in ipairs(every and {} or same) do if not one.item.owner_id or env.me and one.item.owner_id == env.me.id then near[#near + 1] = one end end
    if #near > 0 then same = near end
    if #same > 0 and #named == 0 then return same, true end
    return found, #named == 0
end

-- What a line says does not take place, as words: "Lena climbing cancelled", "no climbing",
-- "skip climbing". Names are left out. nil when it says nothing of the kind.
function K.off_words(title, people)
    local said = " " .. FH.util.trim((title:lower():gsub("[%.!]+$", ""):gsub("%s+this%s+week$", ""))) .. " "
    local core = said:match("%sno%s(.+)$") or said:match("^%sskip%s(.+)$") or said:match("^%scancel%s(.+)$")
    for _, words in ipairs(NOT_GOING) do core = core or said:match(words .. "to%s(.+)$") or said:match(words .. "(.+)$") end
    -- "Lena not climbing", and not "not sure about climbing".
    core = core or said:match("%snot%s+(%S+)%s$")
    for _, words in ipairs(OFF) do if not core and said:sub(-#words) == words then core = said:sub(1, #said - #words) end end
    local out = K.words_for(core or "", people)
    return #out > 0 and out or nil
end

-- How far ahead an entry is looked for that a line names without its day.
K.AHEAD = 120

-- Takes out one part of a series from day to day: its rounds, and those of them that stand on another
-- day. Adds the days to out.days, the lessons to out.rounds, what holds something and stays to
-- out.stay, and to out.ops.
local function pause_part(rule, kind, row, from, stop, out, env)
    local note, last = kind == "note", D.add(stop, -1)
    -- Of a late one the round that waits is meant as well.
    if not from then from = note and D.parse(row.meta.due) and row.meta.due < env.today and row.meta.due or env.today end
    if not note and from < env.today then from = env.today end
    local rounds, now = FH.away.rounds(kind, row.meta, from, last, env.today)
    for _, iso in ipairs(rounds) do out.days[#out.days + 1] = iso end
    for _, one in ipairs(A.stand_ins(rule.carrier, kind, row, env)) do
        local on, till = one.meta[rule.field], (one.meta.repeats or "") ~= "" and (one.meta.repeats_until or "9999-12-31") or nil
        if on >= from and on <= last then
            -- Before anything is written, delete refuses what has something attached to it.
            local fine, gone = false, nil
            if not till or till <= last then fine, gone = pcall(A.OPS.delete, { carrier = rule.carrier, id = one.id, once = true, along = true }, env) end
            if fine then
                out.ops[#out.ops + 1] = gone.undo
                for _, iso in ipairs(till and D.occurrences(on, one.meta.repeats, on, D.add(till, 1), one.meta.skips) or { on }) do
                    out.days[#out.days + 1] = iso
                    rounds[#rounds + 1] = till and iso or one.meta.round
                end
            else
                out.stay[#out.stay + 1] = one
            end
        end
        if on > last and not (out.next and out.next <= on) then out.next = on end
    end
    if #rounds > 0 then
        local undo = FH.away.skip({ kind = kind, row = row, rounds = rounds, now = now }, from, last, env)
        out.ops[#out.ops + 1] = undo
        out.whose = now and FH.hub.person_in(env, undo.owner_now) or nil
        for _, iso in ipairs(rounds) do out.rounds[#out.rounds + 1] = { iso = iso, row = row } end
    end
    -- The first one after it.
    local first, freq, nxt = row.meta.date, FH.rules.event_repeats(row.meta), nil
    if note then first, freq = FH.rules.todo_series(row.meta), row.meta.repeats end
    if note and row.meta.due >= stop then nxt = row.meta.due elseif row.meta.status ~= "done" then nxt = D.next_round(first, freq, stop, row.meta.skips, row.meta.repeats_until) end
    if nxt and not (out.next and out.next <= nxt) then out.next = nxt end
end

-- "12 15", as the menu sends the other weekdays.
local function ids_in(text)
    local out = {}
    for id in tostring(text):gmatch("%d+") do out[#out + 1] = id end
    return out
end

-- "No piano until 11 January", "Pause until ...": all of its times before that day, from args.from
-- on, or from now on. args.also are its other weekdays, for one that comes twice a week.
-- (args.stop is a button of the menu: that day, and its other weekdays behind it. Bins that are no chore yet become one.)
A.op("skip_until", function(args, env)
    if (args.stop or "") ~= "" then args.date, args.days = tostring(args.stop):match("^(%S+)%s*(.*)$") end
    local bins = A.bin_round(args)
    local rule, stop, from = FH.rules.get(bins and "todo_due" or args.rule or "event_date"), A.need_date(args.date), A.date(args.from)
    if not rule or rule.id ~= "event_date" and rule.id ~= "todo_due" then A.fail("That cannot be done from here.") end
    if stop <= env.today or from and stop <= from then A.fail("Choose a later day on which it goes on.") end
    local kind, out = rule.id == "todo_due" and "note" or "group", { days = {}, rounds = {}, ops = {}, stay = {} }
    local row, seen = nil, {}
    if type(args.days) == "string" and args.days ~= "" then args.also = ids_in(args.days) end
    local chores, bin_days = nil, {}
    if bins then chores, bin_days = A.OPS.bins({ id = args.id }, env) end
    for _, one in ipairs(bin_days) do
        row = row or one
        pause_part(rule, kind, one, from, stop, out, env)
    end
    for _, id in ipairs(bins and {} or { args.id, unpack(type(args.also) == "table" and args.also or {}) }) do
        local one = A.entry(kind, id, rule.carrier, env.tax)
        row = row or one
        -- What was changed "from now on" on the way is in several parts.
        local parts = A.later_parts(rule.carrier, kind, one, env.today, env, true)
        table.insert(parts, 1, one)
        for _, part in ipairs(parts) do
            if not seen[part.id] and part.meta.status ~= "done" then pause_part(rule, kind, part, from, stop, out, env) end
            seen[part.id] = true
        end
    end
    if #out.days == 0 then A.fail(#out.stay > 0 and "Something is attached to it. Open it to delete it." or "There is nothing left to skip before that day.") end
    table.sort(out.days)
    table.sort(out.rounds, function(a, b) return a.iso < b.iso end)
    local first, last = out.days[1], out.days[#out.days]
    local message = A.brief(row.name) .. ": " .. (#out.days > 4 and "off from " .. D.short(first, env.today) .. " to " .. D.short(last, env.today) or "not on " .. K.days_text(out.days, env)) .. ". "
        .. (out.next and "It goes on " .. D.short(out.next, env.today) .. (out.whose and ", " .. out.whose.short .. "'s turn" or "") .. "." or "There is none after that.")
    if #out.stay > 0 then message = message .. " " .. A.days_of(out.stay, env) .. (#out.stay == 1 and not A.span_of(out.stay[1], env) and " stays as it is." or " stay as they are.") end
    local choices, stays = {}, ""
    -- What is packed for these lessons.
    for _, at in ipairs(kind == "group" and { out.rounds[1], #out.rounds > 1 and out.rounds[#out.rounds] or nil } or {}) do
        local too, iso = FH.away.left_over(at.row, at.iso, env)
        if too and not choices[1] then choices[1] = { label = "Skip " .. A.brief(too.name) .. " too", op = { op = "skip_until", rule = "todo_due", id = too.id, from = iso } } end
        if too and too.id == choices[1].op.id then choices[1].op.date = D.add(iso, 1) end
    end
    if not args.also and not bins then
        local other, said = A.same_elsewhere(rule, row, { name = row.name or "", owner = row.ownerId, repeats = row.meta.repeats, date = row.meta[rule.field] }, { paused = { from = from, date = stop } }, env)
        for _, one in ipairs(other and other.choices or {}) do choices[#choices + 1] = one end
        stays = other and said or ""
    end
    return { message = message .. stays, undo = bins and chores.undo or #out.ops == 1 and out.ops[1] or { op = "undo_all", ops = out.ops },
        offer = #choices > 1 and { choices = choices } or choices[1] }
end)

-- The pause a round is part of that was called off: { on, first, rounds = { { iso, row } } }, with the day it goes on,
-- nil when nothing comes after it, and every round before that which is off, without one between
-- them that takes place. `parts` are the rows of the series (one, unless it was changed on the way).
-- Skipped once is no pause: nil.
function K.pause_at(kind, parts, date, env)
    local note = kind == "note"
    -- A round that was put on another day takes place there. It is looked for only when something was left out for it.
    local moved = {}
    for _, row in ipairs(parts) do
        local others = false
        for iso in tostring(row.meta.skips or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do others = others or not tostring(row.meta.called_off):find(iso, 1, true) end
        for _, one in ipairs(others and A.stand_ins(note and "todo" or "event", kind, row, env) or {}) do moved[#moved + 1] = one.meta[note and "due" or "date"]:sub(1, 10) end
    end
    local function goes_on(from)
        local on = nil
        for _, row in ipairs(parts) do
            local meta, at = row.meta, nil
            local first, freq = meta.date, FH.rules.event_repeats(meta)
            if note then first, freq = FH.rules.todo_series(meta), meta.repeats end
            if note and D.parse(meta.due) and meta.due >= from then
                at = meta.status ~= "done" and meta.due:sub(1, 10) or nil
            elseif D.parse(first) then
                at = D.next_round(first:sub(1, 10), freq, from > first and from or first:sub(1, 10), meta.skips, meta.repeats_until)
            end
            if at and not (on and on <= at) then on = at end
        end
        for _, at in ipairs(moved) do if at >= from and not (on and on <= at) then on = at end end
        return on
    end
    local off = {}
    for _, row in ipairs(parts) do
        for iso in tostring(row.meta.called_off or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do
            if tostring(row.meta.skips):find(iso, 1, true) and not (D.parse(row.meta.repeats_until) and row.meta.repeats_until < iso)
                -- What was ticked off since then took place.
                and not (note and D.parse(row.meta.done_on) and row.meta.done_on > iso and date > row.meta.done_on) then off[#off + 1] = { iso = iso, row = row } end
        end
    end
    table.sort(off, function(a, b) return a.iso < b.iso end)
    local out = { on = goes_on(date), rounds = {} }
    for _, one in ipairs(off) do
        local before = one.iso < date and goes_on(one.iso)
        if one.iso < date and before == out.on or one.iso >= date and not (out.on and one.iso > out.on) then out.rounds[#out.rounds + 1] = one end
    end
    return #out.rounds > 1 and out or nil
end

-- "Go on now": what is left of a pause takes place, in every part of the series, or what is left from the day args.from
-- on. `args.date` is one of its rounds, and args.days are its other weekdays.
A.op("end_pause", function(args, env)
    local rule, date = FH.rules.get(args.rule or "event_date"), A.need_date(args.date)
    if not rule or rule.id ~= "event_date" and rule.id ~= "todo_due" then A.fail("That cannot be done from here.") end
    local kind, from = rule.id == "todo_due" and "note" or "group", A.date(args.from) or env.today
    if from < env.today then from = env.today end
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    local function left_of(one, at)
        local parts = A.later_parts(rule.carrier, kind, one, env.today, env, true)
        table.insert(parts, 1, one)
        local pause, days, by = K.pause_at(kind, parts, at, env), {}, {}
        for _, round in ipairs(pause and pause.rounds or {}) do
            if round.iso >= from then
                days[#days + 1] = round.iso
                local key = "id" .. U.int(round.row.id)
                if not by[key] then
                    by[key] = { row = round.row, days = {} }
                    by[#by + 1] = by[key]
                end
                table.insert(by[key].days, round.iso)
            end
        end
        return days, by
    end
    local days, by = left_of(row, date)
    if #days == 0 then A.fail("That pause is over already. Reload the page.") end
    for _, id in ipairs(ids_in(args.days or "")) do
        local other = A.entry(kind, id, rule.carrier, env.tax)
        local at = K.first_off(other.meta, from, "9999-12-31", env, 1)
        local more, rows = left_of(other, at or date)
        for _, iso in ipairs(more) do days[#days + 1] = iso end
        for _, one in ipairs(rows) do by[#by + 1] = one end
    end
    table.sort(days)
    local ops = {}
    for i, one in ipairs(by) do ops[i] = A.bring_back(kind, one.row, one.days, env) end
    -- Its other weekday, and what is packed for it, were paused with it.
    local choices, more = {}, kind == "group"
    local others = row.name:find('["\\]') and {} or A.look_up(rule.carrier, ' AND name = "' .. row.name .. '"', 20, env, function(other) return other.name == row.name end)
    for _, other in ipairs(more and A.look_up("todo", ' AND meta.called_off != "" AND ' .. FH.rules.TODO_OPEN .. " ORDER BY name ASC", 100, env, function(other) return (other.meta.called_off or "") ~= "" and other.meta.status ~= "done" end) or {}) do
        if FH.away.goes_with(other.name, row.name) then others[#others + 1] = other end
    end
    local seen, first = { ["id" .. U.int(row.id)] = true }, #ops
    for _, one in ipairs(by) do seen["id" .. U.int(one.row.id)] = true end
    for _, other in ipairs(others) do
        local same = other.name == row.name
        local at = type(other.meta) == "table" and not (row.meta.series and other.meta.series == row.meta.series) and not seen["id" .. U.int(other.id)] and FH.rules.whose(other.meta, other.ownerId, env.people) == FH.rules.whose(row.meta, row.ownerId, env.people) and K.first_off(other.meta, D.add(days[1], same and -6 or -3), days[#days], env)
        -- "Every Tue and Fri" is paused as one, and goes on as one.
        local mine = at and same and not args.days and other.meta.repeats == "weekly" and row.meta.repeats == "weekly"
        if mine then
            local whole = A.entry(kind, other.id, rule.carrier, env.tax)
            for _, one in ipairs(select(2, left_of(whole, at))) do
                ops[#ops + 1] = A.bring_back(kind, one.row, one.days, env)
                for _, iso in ipairs(one.days) do days[#days + 1] = iso end
            end
        elseif at and #choices < 3 then
            choices[#choices + 1] = { label = "Also " .. (same and D.long(at):match("^%S+") or A.brief(other.name)),
                op = { op = "end_pause", rule = same and rule.id or "todo_due", id = other.id, date = at, from = args.from and D.add(from, same and -6 or -3) or nil } }
        end
    end
    if #ops > first and first == 1 then table.insert(choices, 1, { label = "Only " .. D.long(days[1]):match("^%S+") .. "s", op = { op = "undo_all", ops = { unpack(ops, first + 1) } } }) end
    table.sort(days)
    return { message = A.brief(row.name) .. (args.from and ": goes on from " or ": the pause is over. Next time ") .. D.short(days[1], env.today) .. ".",
        undo = #ops == 1 and ops[1] or { op = "undo_all", ops = ops }, offer = #choices > 1 and { choices = choices } or choices[1] }
end)
-- The first round from day to day that is off, when more than one is (or `least`).
function K.first_off(meta, from, to, env, least)
    local out, n = nil, 0
    for iso in tostring(meta.called_off or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do
        if iso >= from and iso >= env.today and iso <= to and tostring(meta.skips):find(iso, 1, true) then
            n, out = n + 1, out and out < iso and out or iso
        end
    end
    return n >= (least or 2) and out or nil
end

-- "Thu 24 Dec, Thu 31 Dec and Thu 7 Jan"
function K.days_text(days, env)
    local out = {}
    for i, iso in ipairs(days) do out[i] = D.short(iso, env.today) end
    return FH.shopping.names(out)
end

-- The one home with bin days, or nil: with two of them nobody knows whose bins are meant.
local BINS = { bins = true, bin = true, rubbish = true, trash = true, garbage = true }
local function bin_home(env)
    local list, head, homes = {}, FH.rules.entity_clause("residence", env.tax), {}
    if head then list[1] = { key = "homes", query = head .. " ORDER BY name ASC", complete = true } end
    for _, row in ipairs(head and FH.hub.fetch(list).homes.items or {}) do
        if type(row.meta) == "table" and type(row.meta.trash_days) == "table" and #row.meta.trash_days > 0 then homes[#homes + 1] = row end
    end
    return #homes == 1 and homes[1] or nil
end

K.BINS, K.bin_home = BINS, bin_home

-- "Skip bins on 6 January", "bins out done": bin day while it is no chore yet. `date` is the day to
-- leave out, nil for the one to tick off, which is today's or tomorrow's.
local function bin_round(words, date, env)
    local all = #words > 0 and words[1] ~= "out"
    for _, word in ipairs(words) do all = all and (BINS[word] or word == "out") or false end
    local home = all and bin_home(env)
    for i = 0, home and not date and 1 or -1 do
        local day = D.add(env.today, i)
        if not date and FH.util.contains(home.meta.trash_days, D.weekday_name(day)) then return { label = "Tick off Bins out, " .. D.short(day, env.today), op = { op = "bins", id = home.id, date = day, done = true }, clears = true, on = "to do" } end
    end
    if not home or not date or not FH.util.contains(home.meta.trash_days, D.weekday_name(date)) then return nil end
    return { label = "Skip Bins out on " .. D.short(date, env.today), op = { op = "skip", rule = "bin_day " .. date, id = home.id, date = date }, clears = true }
end

-- The series among what K.find found, { { item, ids, rounds = { iso, ... } } }: one round of it that stands on
-- another day, what it is after a change from some day on, and its other weekday belong to it. What takes place once is
-- left out.
function K.series(found)
    local out, at, later = {}, {}, {}
    for _, one in ipairs(found) do if one.item.goes_on then later[one.item.goes_on.id] = one.item.goes_on end end
    for _, stand_in in ipairs({ false, true }) do
        for _, one in ipairs(found) do
            local item = one.item
            local id = item.stands_for or item.id
            if (item.stands_for ~= nil) == stand_in and ((item.repeats or "") ~= "" or stand_in) then
                local name = item.rule .. item.title:lower() .. (item.rule == "todo_due" and item.whose or tostring(item.owner_id))
                local group = at[item.rule .. id] or not stand_in and at[name]
                if not group then
                    group = { item = item, ids = {}, rounds = {} }
                    out[#out + 1] = group
                end
                at[item.rule .. id], at[name] = group, at[name] or group
                if not FH.util.contains(group.ids, id) and not later[id] then group.ids[#group.ids + 1] = id end
                for _, round in ipairs(one.rounds) do group.rounds[#group.rounds + 1] = round.date end
            end
        end
    end
    for _, group in ipairs(out) do
        if #group.ids == 0 then group.ids[1] = group.item.stands_for or group.item.id end
        table.sort(group.rounds)
    end
    return out
end

-- "Until March" is until the first of March: the line read again with that day, or as it was.
local function with_day(read, env, text)
    if read.date or read.kind ~= "todo" and read.kind ~= "event" then return read, text, false end
    local head, lead, month = tostring(text):gsub("[%s%.!]+$", ""):match("^(.+)%s(%a+)%s+(%a+)$")
    lead, month = (lead or ""):lower(), (month or ""):lower()
    if lead ~= "until" and lead ~= "till" and lead ~= "til" and lead ~= "from" then return read, text, false end
    for _, name in ipairs(D.MONTH_NAMES) do
        if #month > 2 and name:lower():sub(1, #month) == month then
            text = head .. " " .. (lead == "from" and "on" or "until") .. " 1 " .. name
            return FH.capture.parse(text, { today = env.today, people = env.people, me = env.me }), text, true
        end
    end
    return read, text, false
end

-- "Climbing break 24 December to 6 January", "no ballet in January", "pause piano until 24 January": what
-- pauses, as words, and the days: from (nil for from now on), the day on which it goes on again, and
-- how that is said. nil when a line is no such thing.
local function pause_in(read, env, text, first)
    if read.also or read.repeats or not read.date or read.kind ~= "todo" and read.kind ~= "event" then return nil end
    local lower, words = tostring(text):lower():gsub("%p+$", ""), K.off_words(read.title, env.people)
    local said = (" " .. read.title:lower()):gsub("%s+on$", ""):gsub("%s+from$", "")
    local pause = not words and (said:match("^%s+pause%s+(.+)$") or lower:find("%suntil%s") and said:match("^%s+stop%s+(.+)$") or said:match("^(.+)%s+paused?$"))
    local rest = not words and not pause and (said:match("^(.+)%s+on%s+a%s+break$") or said:match("^(.+)%s+break$")) or nil
    words = words or (pause or rest) and K.words_for(pause or rest, env.people) or {}
    -- "Winter break" and "no school" are holidays, and no lesson of that name.
    if #words == 0 or #words == 1 and FH.capture.OFFICES[words[1]] or FH.away.sort_of(read.title) == "school" then return nil end
    if first and lower:find("%suntil%s") then return words, nil, read.ends_on or read.date, " until " .. D.short(read.ends_on or read.date, env.today) end
    if read.ends_on then return words, read.date, D.add(read.ends_on, 1), " from " .. D.short(read.date, env.today) .. " to " .. D.short(read.ends_on, env.today) end
    local month = lower:match("%sin%s+(%a+)$")
    if month and #month > 2 and D.MONTH_NAMES[tonumber(read.date:sub(6, 7))]:lower():sub(1, #month) == month then
        return words, D.month_start(read.date), D.month_start(D.add(D.month_start(read.date), 31)), " in " .. D.MONTH_NAMES[tonumber(read.date:sub(6, 7))]
    end
    -- "A break until 10 January" is also on the 10th; "no piano until 11 January" is not, and what is
    -- paused until then goes on. "Until March" (`first`) is over in March, whatever is said.
    if lower:find("%suntil%s") or lower:find("%still%s") then return words, nil, rest and D.add(read.date, 1) or read.date, " until " .. D.short(read.date, env.today) end
    return nil
end

-- The series that a line pauses for some days: { label, op, clears, says, sure }, or { choices } where it may be one of
-- several. `sure` when there is no doubt: "no homework" may be the homework check, or not.
local function pauses(read, env, text)
    local first
    read, text, first = with_day(read, env, text)
    local words, from, stop, said = pause_in(read, env, text, first)
    if not words or stop <= env.today then return nil end
    if from and from < env.today then from = env.today end
    local found, theirs = K.find(words, FH.capture.all_mentioned(read.title, env.people), env, from or env.today, stop)
    local choices = {}
    for _, one in ipairs(theirs and K.series(found) or {}) do
        local item, todo, off = one.item, one.item.rule == "todo_due", nil
        for _, word in ipairs(todo and words or {}) do off = off or FH.capture.is_event(word) or FH.capture.GOES[word] or nil end
        -- "No climbing" is not about "Pack the climbing kit".
        if not (off and #K.words_for(item.title, env.people) > #words) then
            local owner, verb = FH.hub.person_in(env, item.owner_id), said:find("^ until") and "Pause " or "Skip "
            choices[#choices + 1] = { label = verb .. A.brief(item.title) .. (read.ends_on and " then" or " until then"), clears = true, owner = owner and owner.short,
                op = { op = "skip_until", rule = item.rule, id = one.ids[1], also = #one.ids > 1 and { unpack(one.ids, 2) } or nil, from = from, date = stop },
                says = verb .. A.brief(item.title) .. said .. ": " .. (#one.rounds > 4 and #one.rounds .. " times" or K.days_text(one.rounds, env)),
                sure = not todo or #K.words_for(item.title, env.people) <= #words }
        end
    end
    if #choices < 2 then return choices[1] end
    for i, one in ipairs(choices) do choices[i] = { label = one.says .. (one.owner and " · " .. one.owner or ""), op = one.op, clears = true } end
    return { choices = choices, sure = true }
end

-- The last round of a series that stops now, which is its next one like for "Stop after this one", or that has none
-- from the day `stop` on. nil when there was none before that day.
local function last_round(rule, row, stop, env)
    local meta = row.meta
    local freq = rule.id == "todo_due" and meta.repeats or FH.rules.event_repeats(meta)
    local first = D.parse(meta[rule.field]) and meta[rule.field]:sub(1, 10)
    if not first or (freq or "") == "" then return nil end
    local due = rule.id == "todo_due" and first or nil
    if due then first = FH.rules.todo_series(meta) end
    if not stop then return due or D.next_round(first, freq, env.today, meta.skips, meta.repeats_until) end
    local rounds = D.occurrences(first, freq, due or first, stop, meta.skips, meta.repeats_until)
    return rounds[#rounds]
end

-- What was changed "from now on" is an entry for before and one for after. Of the two only one ends: the later one, when it
-- has begun by then, or the earlier one, which takes the later along.
function K.last_parts(rule, kind, ids, stop, env)
    local rows, out = {}, {}
    for i, id in ipairs(ids) do rows[i] = A.entry(kind, id, rule.carrier, env.tax) end
    for i, row in ipairs(rows) do
        local series, at, stays = row.meta.series, tostring(row.meta[rule.field]), true
        for k, other in ipairs(type(series) == "string" and rows or {}) do
            if k ~= i and other.meta.series == series then
                local on = tostring(other.meta[rule.field])
                if on > at and stop and last_round(rule, other, stop, env) or on < at and not (stop and last_round(rule, row, stop, env)) then stays = false end
            end
        end
        if stays then out[#out + 1] = ids[i] end
    end
    return out
end

A.op("stop_series", function(args, env)
    local rule = FH.rules.get(args.rule or "event_date")
    if not rule or rule.id ~= "event_date" and rule.id ~= "todo_due" then A.fail("That cannot be done from here.") end
    local kind, ids, ops, days, name, before = rule.id == "todo_due" and "note" or "group", { args.id }, {}, {}, nil, nil
    local open = nil
    for _, id in ipairs(type(args.also) == "table" and args.also or {}) do ids[#ids + 1] = id end
    local now = (not args.date or args.soon) and K.stop_now({ op = "stop_series", rule = rule.id, id = args.id, also = args.also, soon = args.soon }, env) or nil
    ids = K.last_parts(rule, kind, ids, A.date(args.date), env)
    for _, id in ipairs(ids) do
        local row = A.entry(kind, id, rule.carrier, env.tax)
        local last, undo = last_round(rule, row, A.date(args.date), env), nil
        before = before or { id = row.id, name = row.name, ownerId = row.ownerId, meta = { date = row.meta.date, due = row.meta.due, repeats = row.meta.repeats, skips = row.meta.skips } }
        -- A lesson that was put on another day or hour is one as well: the last one may be that.
        local shown = last
        for _, one in ipairs(args.date and A.stand_ins(rule.carrier, kind, row, env) or {}) do
            local round = tostring(one.meta.round)
            if D.parse(round) and round < args.date and one.meta[rule.field] < args.date and (not last or round > last) then
                last, shown = round, one.meta[rule.field]:sub(1, 10)
            end
        end
        if last and kind == "note" and not args.date and last < env.today then
            -- It was not done for weeks, and is not wanted any more: the open one goes with it.
            undo = A.set_meta(kind, row, { status = "done", repeats_until = last })
            days[#days + 1], open = shown, last
        elseif last then
            undo = A.OPS.move({ op = "move", rule = rule.id, id = id, repeats_until = last }, env).undo
            days[#days + 1] = shown
        elseif kind == "note" and row.meta.done_on and (#ids > 1 or args.date) then
            -- Of two weekdays one has had its last time: it was ticked, and there is none before that day any more.
            undo = A.set_meta(kind, row, { status = "done", repeats_until = D.add(row.meta.due, -1) })
            if #ids == 1 then days[1] = row.meta.done_on:sub(1, 10) end
        elseif #ids > 1 then undo = A.OPS.delete({ carrier = rule.carrier, id = id, part = true }, env).undo end
        for _, op in ipairs(undo and (undo.op == "undo_all" and undo.ops or { undo }) or {}) do ops[#ops + 1] = op end
        name = row.name
    end
    if #days == 0 then
        -- All that came before that day was skipped, or put on another day: nothing is left of the series itself.
        if not (args.date and before and D.parse(before.meta.date) and before.meta.date < args.date) then A.fail(A.brief(name) .. " has not begun by then. Remove it instead.") end
        if #ops == 0 then return A.OPS.delete({ carrier = rule.carrier, id = args.id }, env) end
        local undo = #ops == 1 and ops[1] or { op = "undo_all", ops = ops }
        A.remember_removed(args.id, A.brief(name) .. ", every week", ops[1], undo, env)
        return { message = "Removed " .. A.brief(name) .. ".", undo = undo }
    end
    table.sort(days)
    if args.soon then
        -- Of two weekdays only the next one is still to come.
        while #days > 1 and days[1] < env.today do table.remove(days, 1) end
    end
    local one = #ids == 1 and days[1]
    local undo, last = #ops == 1 and ops[1] or { op = "undo_all", ops = ops }, "the last " .. (#days > 1 and (days[#days] < env.today and "ones were " or "ones are ") or days[1] < env.today and "one was " or "one is ") .. K.days_text(days, env)
    A.remember_stopped(args.id, A.brief(name) .. ", " .. last, undo, env)
    -- What is packed for it stops with it.
    local kit = kind == "group" and before and A.stop_too(before, args.date or D.add(days[#days], 1), env) or nil
    if kit then
        local once = one and one >= env.today and not args.date and { label = "Stop now, without " .. D.short(one, env.today), op = { op = "skip", rule = rule.id, id = args.id, date = one } } or now
        return { message = A.brief(name) .. ": " .. last .. ".", undo = undo, offer = once and { choices = { kit, once } } or kit }
    end
    return { message = A.brief(name) .. ": " .. last .. "." .. (open and " It is no longer open." or ""),
        undo = undo,
        offer = one and one >= env.today and not args.date and { label = "Stop now, without " .. D.short(one, env.today), op = { op = "skip", rule = rule.id, id = args.id, date = one } } or now }
end)

-- "Remove Mon and Wed": all weekdays of something at once, args.also are the others. One line offers it again.
A.op("remove_days", function(args, env)
    if args.carrier ~= "event" and args.carrier ~= "todo" then A.fail("That cannot be done from here.") end
    local kind = args.carrier == "event" and "group" or "note"
    local ops, back, days, name = {}, nil, {}, nil
    for i, id in ipairs({ args.id, unpack(type(args.also) == "table" and args.also or {}) }) do
        local row = A.entry(kind, id, args.carrier, env.tax)
        local undo = A.OPS.delete({ carrier = args.carrier, id = id, quiet = true }, env).undo
        for _, op in ipairs(undo.op == "undo_all" and undo.ops or { undo }) do ops[#ops + 1] = op end
        local on = kind == "group" and row.meta.date or FH.rules.todo_series(row.meta)
        back, name, days[i] = back or ops[1], row.name, { at = (D.weekday(on) + 6) % 7, day = D.short(on):match("^%a+") }
    end
    table.sort(days, function(a, b) return a.at < b.at end)
    for i, one in ipairs(days) do days[i] = one.day end
    local undo, text = { op = "undo_all", ops = ops }, A.brief(name) .. ", every " .. FH.shopping.names(days)
    A.remember_removed(args.id, text, back, undo, env)
    return { message = "Removed " .. text .. ".", undo = undo }
end)

-- The series that a line ends, "stop football", "Theo stops swimming in March", "no more ballet", in the shape of
-- `pauses`. `sure` when that is its whole name.
local function stops(read, env, text)
    local first
    read, text, first = with_day(read, env, text)
    local lower = " " .. FH.util.trim((tostring(text):lower():gsub("[%.!]+$", "")))
    local more = read.kind == "shopping" and lower:match("^ no more%s+(.+)$")
    if read.also or read.repeats or read.ends_on or read.more or lower:find("%suntil%s") or not more and read.kind ~= "todo" and read.kind ~= "event" or read.date and read.date < env.today then return nil end
    local what = more or (" " .. read.title:lower()):match("%sstops?%s+(.+)$") or read.title:lower():match("^quit%s+(.+)$") or read.title:lower():match("^end%s+(.+)$")
        -- "No football from March", and not "no football on 1 March".
        or first and read.title:lower():match("^no%s+(.+)$")
    local words = what and K.words_for(what, env.people) or {}
    if #words == 0 then return nil end
    local found, theirs = K.find(words, FH.capture.all_mentioned(text, env.people), env, env.today, D.add(env.today, K.AHEAD))
    local choices = {}
    for _, one in ipairs(theirs and K.series(found) or {}) do
        local item, owner = one.item, FH.hub.person_in(env, one.item.owner_id)
        local rule = FH.rules.get(item.rule)
        local days = {}
        if read.date and item.rule == "event_date" then
            local rows, ids = {}, {}
            for i, id in ipairs(one.ids) do rows[i] = { row = A.entry("group", id, rule.carrier, env.tax) } end
            for i, at in ipairs(K.running_then({ rule = item.rule, title = item.title, owner = item.owner_id, rows = rows }, read.date, env).rows) do ids[i] = at.row.id end
            one = { item = item, ids = ids }
        end
        for i, id in ipairs(one.ids) do days[i] = last_round(rule, A.entry(item.rule == "todo_due" and "note" or "group", id, rule.carrier, env.tax), read.date, env) end
        table.sort(days)
        -- Of two weekdays the next one is the last, and not one of each.
        local soon = item.rule == "event_date" and not read.date and #days == #one.ids and days[1] and days[1] < days[#days]
        local stop = read.date
        if soon then stop, days = D.add(days[1], 1), { days[1] } end
        -- "No more vacuum" is that chore, and "no more milk" is not "Buy milk", nor what stands on the list.
        local chore = more and item.rule == "todo_due"
        if (soon or #days == #one.ids) and not (chore and (#K.words_for(item.title, env.people) > #words or FH.shopping.knows(FH.shopping.lists(env.tax), what))) then
            choices[#choices + 1] = { label = "Stop " .. A.brief(item.title) .. " after " .. D.short(days[#days], env.today), clears = true, owner = owner and owner.short, sure = #K.words_for(item.title, env.people) <= #words,
                op = { op = "stop_series", rule = item.rule, id = one.ids[1], also = #one.ids > 1 and { unpack(one.ids, 2) } or nil, date = stop, soon = soon or nil } }
            choices[#choices].says = choices[#choices].label
            if item.rule == "todo_due" and not read.date and days[#days] < env.today then choices[#choices].says = "Stop " .. A.brief(item.title) .. ", and take off the open one of " .. D.short(days[#days], env.today) end
        end
    end
    if #choices < 2 then return choices[1] end
    for i, one in ipairs(choices) do choices[i] = { label = one.label .. (one.owner and " · " .. one.owner or ""), op = one.op, clears = true } end
    return { choices = choices, sure = true, asks = "Tap the one that stops:" }
end

-- "Jonas night shift Saturday cancelled", and his nights are Saturday to Monday: the op that takes only that
-- one off. nil for what is one day, comes back, or where the line names no day.
function K.one_of_days(item, read)
    return item.rule == "event_date" and item.part and read.date == item.date and (item.repeats or "") == "" and { op = "skip", rule = item.rule, id = item.id, date = item.date } or nil
end

-- The one event which the line calls off, as a choice: of that day, or the next one.
local function skips(read, env, text)
    -- "Climbing off this week", and not "Jonas off this week".
    local off = read.ends_on and tostring(text):match("^(.+)%s+off%s+this%s+week%p*$")
    if off and not FH.capture.person_named(env.people, off:lower()) then
        text = "no " .. off:gsub("%s+is$", "") .. " this week"
        read = { kind = "todo", title = text }
    end
    local long = pauses(read, env, text) or stops(read, env, text)
    if long and long.op then return long end
    if long or read.also or read.repeats or read.ends_on or read.kind ~= "todo" and read.kind ~= "event" or read.date and read.date < env.today then return nil end
    local words = K.off_words(read.title, env.people)
    local from = read.date or env.today
    if not words or read.date and read.kind == "todo" and tostring(text):lower():find("%suntil%s") then return nil end
    local named, whole = FH.capture.all_mentioned(read.title, env.people), (" " .. tostring(text):lower() .. " "):find("%snext%s+week%W") ~= nil
    -- "isn't going to climbing", of Lena: her name is not in it any more.
    local whose = #named == 0 and read.title:lower():find("going%s") and FH.hub.person_in(env, read.person_id)
    if whose then named[1] = whose end
    local found, theirs = K.find(words, named, env, from, D.add(from, whole and 7 or read.date and 1 or K.AHEAD), nil, read.date ~= nil)
    local item = #found == 1 and theirs and found[1].item
    if #found == 0 and read.date and read.kind == "todo" then return bin_round(words, read.date, env) end
    -- "No climbing" is not about "Pack the climbing kit".
    -- It is about the "School run", where that is all of its name.
    if item and item.rule == "todo_due" and #K.words_for(item.title, env.people) > #words then for _, word in ipairs(words) do if FH.capture.is_event(word) or FH.capture.GOES[word] then item = nil end end end
    -- One round of a chore can be left out, where the line says which.
    local chore = item and item.rule == "todo_due" and (item.repeats or "") ~= "" and read.date ~= nil
    if not item or item.rule ~= "event_date" and not chore or read.kind == "event" and not read.date then return nil end
    local again, one = (item.repeats or "") ~= "", K.one_of_days(item, read)
    if one then return { label = "Take " .. A.brief(item.title) .. " off on " .. D.short(item.date, env.today), op = one, clears = true, item = item } end
    return {
        label = (again and "Skip " or "Delete ") .. A.brief(item.title) .. " on " .. D.short(item.date, env.today),
        op = again and { op = "skip", rule = item.rule, id = item.id, date = chore and item.due or item.first or item.date } or { op = "delete", carrier = "event", id = item.id },
        clears = true, item = item,
    }
end

-- "Theo dentist cancelled" is read as that itself, { kind = "move", op, says }, where it is clear
-- which one it is. "No climbing this week" and "climbing off" may be meant otherwise: asked.
function K.cancelled(read, env, text)
    local title = FH.capture.owners(read.title .. " ", env.people)
    if title ~= read.title .. " " then
        read = setmetatable({ title = FH.util.trim(title) }, { __index = read })
    end
    title = read.title:lower():gsub("[%.!]+$", "")
    local long = pauses(read, env, text) or stops(read, env, text)
    if long and long.sure then
        if long.choices then return { kind = "move", title = title, says = "Which one?", choices = long.choices, asks = long.asks or "Tap the one that pauses:" } end
        return { kind = "move", title = title, op = long.op, says = long.says }
    end
    local said, sure = " " .. title .. " ", false
    for _, words in ipairs(OFF) do sure = sure or words ~= " off " and not words:find("postponed", 1, true) and said:sub(-#words) == words or false end
    -- "No climbing tomorrow", "Lena not climbing tomorrow": with its day there is no doubt either, but "next week" has seven.
    if not sure and read.date and not tostring(text):lower():find("%sweek%s*%p*$") then sure = title:find("^no%s") ~= nil or title:find("^%S+%s+no%s+%S+$") ~= nil and FH.capture.person_named(env.people, title:match("^%S+")) ~= nil or title:find("^skip%s") ~= nil or title:find("%snot%s+%S+$") ~= nil end
    -- "Climbing cancelled this week" is the one that is still to come this week.
    local week = read.kind == "todo" and not read.date and tostring(text):lower():find("%sthis%s+week%p*$") ~= nil
    if week then
        local skip = skips(read, env, text)
        if not skip or skip.item.rule ~= "event_date" or D.week_start(skip.item.date) ~= D.week_start(env.today) then return nil end
        sure, title = true, title:gsub("%s+this%s+week$", "")
    end
    if not sure and said:sub(-11) == " postponed " and not read.date then
        local skip = skips(read, env, text)
        if skip and skip.op.op == "delete" then
            return { kind = "move", title = title, says = A.brief(skip.item.title) .. ", " .. D.short(skip.item.date, env.today) .. ": postponed until when?",
                choices = { { label = "Take it off the calendar", op = skip.op, clears = true } }, asks = "Write the new day behind it, or:" }
        end
    end
    if not sure then return nil end
    local function reads(item, op)
        if op.op == "block_day" or op.op == "skip" and K.one_of_days(item, read) then return "Take " .. A.brief(item.title) .. " off on " .. D.short(item.date, env.today) .. ". The other days stay" end
        if op.op == "delete" and item.part and item.last then
            local first = D.add(item.last, 1 - tonumber((item.part:match("%d+$"))))
            return "Remove " .. A.brief(item.title) .. ", " .. D.short(first, env.today) .. " to " .. D.short(item.last, env.today) .. ", all " .. item.part:match("%d+$") .. " days"
        end
        return (op.op == "skip" and "Skip " or "Remove ") .. A.brief(item.title) .. ", " .. D.short(item.date, env.today) .. (item.time and (" " .. item.time) or "") .. (op.op == "skip" and ", only this time" or "")
    end
    -- Two dentists: which of them is for her to say.
    local words = read.kind ~= "note" and not (read.also or read.repeats or read.ends_on) and K.off_words(read.title, env.people) or nil
    local from = read.date or env.today
    if words and read.date and tostring(text):lower():find("%suntil%s") then return nil end
    if words and from >= env.today then
        local found = K.find(words, FH.capture.all_mentioned(read.title, env.people), env, from, D.add(from, read.date and 1 or K.AHEAD), true, read.date ~= nil)
        local choices = {}
        for _, one in ipairs(found) do
            local item = one.item
            if item.rule == "event_date" and #choices < 4 then
                local op = K.one_of_days(item, read) or (item.repeats or "") ~= "" and { op = "skip", rule = item.rule, id = item.id, date = item.first or item.date } or { op = "delete", carrier = "event", id = item.id, dated = true }
                local owner = FH.hub.person_in(env, item.owner_id)
                choices[#choices + 1] = { label = reads(item, op) .. (owner and " · " .. owner.short or ""), op = op, clears = true }
            end
        end
        if #choices > 1 then return { kind = "move", title = title, says = "Which one?", choices = choices, asks = "Tap the one that is off:" } end
    end
    local skip = skips(read, env, text)
    local item = skip and skip.item
    if not item then return nil end
    if skip.op.op == "delete" then skip.op.dated = true end
    return { kind = "move", title = item.title, op = skip.op, says = reads(item, skip.op) }
end

-- ---------------------------------------------------------------------------
-- Bought milk, school form signed
-- ---------------------------------------------------------------------------

-- What was done, and how the job is called: "paid the rent" was "Pay the rent". Other words lose
-- their "ed", and the beginning is enough: "call" for "called", "tid" for "tidied".
local WAS = { bought = "buy", got = "get", paid = "pay", sent = "send", made = "make", rang = "ring", wrote = "write", took = "take", taken = "take", brought = "bring", found = "find", hung = "hang",
    built = "build", sold = "sell", swept = "sweep", gave = "give", given = "give", done = "", finished = "", sorted = "sort", written = "write", fed = "feed" }
local function job_word(word)
    if WAS[word] then return WAS[word] end
    local stem = #word > 4 and word:match("^(%a+)ed$")
    if not stem or #stem < 3 then return nil end
    if stem:find("i$") then return stem:sub(1, -2) end
    return stem:sub(-1) == stem:sub(-2, -2) and stem:sub(1, -2) or stem
end

-- "Bought milk", "school form signed", "we have paid the rent": the verb of the job and what it was
-- done to, or nil.
function K.done_words(text)
    local said = FH.util.trim((text:lower():gsub("\226\128\153", "'"):gsub("[%.!]+$", "")))
    for _, lead in ipairs({ "^i've%s+", "^we've%s+", "^ive%s+", "^weve%s+", "^i%s+", "^we%s+", "^have%s+", "^just%s+", "^already%s+" }) do said = said:gsub(lead, "") end
    said = said:gsub("%s+already$", ""):gsub("%s+now$", ""):gsub("%s+today$", "")
    local first, rest = said:match("^(%a+):?%s+(.+)$")
    local job = first and job_word(first)
    if job then return job, first == "picked" and rest:gsub("^up%s+", "") or rest end
    local front, last = said:match("^(.+)%s+(%a+)$")
    job = last and job_word(last) or nil
    if not job then return nil end
    for _, word in ipairs({ " has been", " have been", " is", " are", " was", " got" }) do if front:sub(-#word) == word then front = front:sub(1, #front - #word) end end
    return job, front
end

-- "Fed the cat", where nothing of the kind is open: that is over rather than still to do.
function K.sounds_done(read, text)
    local first = read.kind == "todo" and not (read.date or read.repeats or read.person_id or read.more or read.hint) and text:match("^(%l%a+)%s+%S") or text:match("^(%u%l+)%s+%S")
    return first and read.kind == "todo" and not read.date and job_word(first:lower()) ~= nil or false
end

-- The open to-do, or what is on a shopping list, which the line says is done: a choice that ticks
-- it off, or nil.
local function ticks(read, env, text, id)
    if read.date or read.repeats or read.more or read.kind == "move" or read.kind == "dinner" or read.kind == "shopping" then return nil end
    local job, what = K.done_words(text)
    if not job or #what > 60 then return nil end
    if job == "buy" or job == "get" or text:lower():find("^picked%s+up%s") then
        local things = {}
        for i, item in ipairs(FH.capture.items(what)) do things[i] = item:gsub("^the%s+", ""):gsub("^some%s+", "") end
        local list, items = FH.shopping.open_of(FH.shopping.lists(env.tax), things)
        if list then
            local ids, names = {}, {}
            for i, item in ipairs(items) do ids[i], names[i] = item.id, FH.amounts.for_shop(item.label) end
            return { sure = #items == #things, label = "Tick off " .. FH.shopping.names(names), op = { op = "shop_tick", list = list.id, items = ids, checked = true }, clears = true, on = "the list" }
        end
    end
    local head = FH.rules.entity_clause("todo", env.tax)
    local words, named = K.words_for(what, env.people), FH.capture.all_mentioned(what, env.people)
    if not head or #words == 0 and (#named == 0 or job == "") then return nil end
    local found, best = {}, 0
    for _, row in ipairs(FH.hub.fetch({ { key = "todos", query = head .. " AND " .. FH.rules.TODO_OPEN .. " ORDER BY id ASC", complete = true } }).todos.items) do
        local title, points = " " .. tostring(row.name or ""):lower(), 1
        for _, word in ipairs(words) do if not title:find("[^%w\128-\255]" .. word) then points = 0 end end
        local same_job = job ~= "" and title:find("[^%w\128-\255]" .. job) ~= nil
        local theirs = #named == 0
        for _, p in ipairs(named) do theirs = theirs or row.ownerId == p.id or title:find("[^%w]" .. U.first_name(p.name):lower()) ~= nil end
        -- "Called Helga" is only told apart by both.
        if #words == 0 and not (same_job and theirs) or row.id == id then points = 0 end
        if points > 0 then points = points + (same_job and 2 or 0) + (theirs and 1 or 0) end
        if points > best then found, best = {}, points end
        if points > 0 and points == best then found[#found + 1] = row end
    end
    if #found == 0 and job == "" then return bin_round(words, nil, env) end
    -- One word alone is not enough to go by: "painted" and some other fence.
    -- "Vacuum done" names all there is to it.
    local whole = #found == 1 and job == "" and #K.words_for(tostring(found[1].name), env.people) == #words
    if #found ~= 1 or best < 3 and #words < 2 and not whole then return nil end
    local due = type(found[1].meta) == "table" and found[1].meta.due or nil
    return { sure = job ~= "" and best > 2, label = "Tick off " .. A.brief(found[1].name), op = { op = "done", rule = "todo_due", id = found[1].id, due = due }, clears = true, on = "to do" }
end

-- "Paid the school trip", while "Pay the school trip" is open and nothing else it can be: that is
-- ticked off, and nothing is written.
function K.done(read, env, text)
    local done = (read.kind == "todo" or read.kind == "note") and not (read.explicit or read.hint) and ticks(read, env, text) or nil
    return done and done.sure and { kind = "move", title = read.title, op = done.op, says = done.label } or nil
end

-- ---------------------------------------------------------------------------
-- Is it there already?
-- ---------------------------------------------------------------------------

-- Words that tell nothing about what it is: "take Helga to", "appointment at".
local EMPTY = {}
for word in ("the and for from with take takes drive drives bring brings pick picks collect fetch drop goes going see meet have has get off out this that our her his appt appointment session class lesson early late shift "
    .. "der die das den dem des ein eine einen einem einer und oder für fuer mit ohne vom von zum zur bei beim nach aus auf vor bis über ins ist sind wird hat haben unser unsere unseren ihr ihre sein seine mein meine dein deine kein keine alle "
    .. "bringen holen abholen hinbringen fahren gehen kommen treffen termin stunde kurs klasse früh spät dienst schicht uhr"):gmatch("[%a\128-\255]+") do EMPTY[word] = true end
local function telling(title, people)
    local out = {}
    for word in tostring(title):lower():gmatch("[%w\128-\255]+") do
        if #word > 2 and not EMPTY[word] then out[word] = FH.capture.mentioned(word, people) and "name" or "thing" end
    end
    return out
end

-- The entry of the same day and time that this one most likely is, or nil. One word they share is
-- enough, unless it is only somebody's name; an appointment of somebody else is another one.
function K.double(read, env, id)
    if read.kind ~= "event" and read.kind ~= "todo" or not (read.date and read.time) or read.also or read.cannot then return nil end
    local from, to, tax = read.date, D.add(read.date, 1), env.tax
    local events, head = FH.hub.events_query(tax, from, { ahead = 1, grid_from = from, grid_to = to }), FH.rules.entity_clause("todo", tax)
    local list, people = {}, {}
    if events then list[1] = { key = "events", query = events, complete = true } end
    if head then list[#list + 1] = { key = "todos", query = head .. " AND " .. FH.rules.TODO_OPEN .. " AND meta.due = " .. D.lit(from) .. " ORDER BY id ASC", complete = true } end
    for i, p in ipairs(env.people) do people[i] = { id = p.id, name = p.name } end
    local data = FH.hub.fetch(list)
    data.persons = { items = people }
    local new = telling(read.title, env.people)
    for _, item in ipairs(FH.hub.agenda(env.today, data, from, to)) do
        if (item.rule == "event_date" or item.rule == "todo_due") and item.date == read.date and item.time == read.time and not K.is_gone(env, item.id) and not (item.id == id and item.carrier == read.kind) then
            local names, things, old = 0, 0, telling(item.title, env.people)
            for word, what in pairs(old) do
                if new[word] and what == "name" then names = names + 1 elseif new[word] then things = things + 1 end
            end
            local whose = FH.hub.person_in(env, read.person_id)
            local another = whose and item.owner_id and item.owner_id ~= whose.id and not old[whose.short:lower()] and not FH.util.contains(item.company or {}, whose.id)
            if not another and (things > 0 or names > 1) then return item end
        end
    end
    return nil
end

-- "Climbing Wed 18:00", and Climbing is there on that day at 17:00: the way to move that one, or
-- nil.
local function other_time(read, env, id)
    if read.kind ~= "event" or not (read.date and read.time) or read.date < env.today or read.also or read.repeats or read.ends_on or read.cannot or read.moves then return nil end
    local words, named = K.words_for(read.title, env.people), FH.capture.all_mentioned(read.title, env.people)
    local whose, there = FH.hub.person_in(env, read.person_id), {}
    if #named == 0 and whose then named[1] = whose end
    local all, theirs = K.find(words, named, env, read.date, D.add(read.date, 1))
    for _, one in ipairs(theirs and all or {}) do
        local item = one.item
        local title, same = K.words_for(item.title, env.people), item.rule == "event_date" and item.time and item.id ~= id and not K.is_gone(env, item.id)
        -- "Eye clinic" is "Eye clinic, drive Helga", and "party" is not "Staff party".
        for i, word in ipairs(words) do same = same and title[i] == word or false end
        if same then there[#there + 1] = item end
    end
    local item = there[1]
    if #there ~= 1 or item.time == read.time then return nil end
    read.gone = item.id
    local again = (item.repeats or "") ~= ""
    return {
        label = "Move " .. A.brief(item.title) .. " " .. item.time .. " → " .. read.time .. (again and ", only this time" or ""),
        op = { op = "move", rule = item.rule, id = item.id, date = read.date, time = read.time, time_to = read.time_to, end_said = read.time_to and true or nil, only = again and item.date or nil },
        clears = true, item = item,
    }
end

-- "Lena climbing tomorrow", and Climbing is there at 17:00: that entry, or nil.
function K.untimed(read, env, id)
    if read.kind ~= "event" or not read.date or read.time or read.date < env.today or read.also or read.repeats or read.ends_on or read.cannot or read.moves then return nil end
    local words, named = K.words_for(read.title, env.people), FH.capture.all_mentioned(read.title, env.people)
    local whose = FH.hub.person_in(env, read.person_id)
    if #named == 0 and whose then named[1] = whose end
    -- "Jonas late" is his "Late shift", also in the middle of a run of nights.
    local shift = whose and K.shift_kind(read.title, env.people, read.event_kind == "shift")
    if #words == 0 and not shift then return nil end
    local all, theirs = K.find(shift and { "" } or words, named, env, read.date, D.add(read.date, 1), nil, shift ~= nil)
    for _, one in ipairs(theirs and all or {}) do
        local item, title = one.item, K.words_for(one.item.title, env.people)
        local same = table.concat(title, " ") == table.concat(words, " ") or shift and item.owner_id == whose.id and K.shift_kind(item.title, env.people, item.shift) == shift
        if same and item.rule == "event_date" and (item.time or shift) and item.id ~= id and not K.is_gone(env, item.id) then return item end
    end
    return nil
end
function K.untimed_text(item) return "“" .. A.brief(item.title) .. "” is there " .. (item.time and "at " .. item.time .. " " or "") .. "already." end

-- "Jonas takes Theo to the dentist", and the dentist is on the calendar: Jonas goes along, or nil.
local function goes_along(read, env, text)
    local child, by = FH.capture.fetching(text, env.people)
    local place = child and by and by.id ~= child.id and text:lower():match("%sto%s+(.+)$")
    if read.also or read.repeats then return nil end
    local from, item = read.date or env.today, nil
    local fetched, who = K.fetched(read, env)
    if fetched and fetched.rule == "todo_due" then
        if fetched.owner_id == who.id then return nil end
        return { label = who.short .. " does “" .. A.brief(fetched.title) .. "”, " .. D.short(fetched.date, env.today) .. (fetched.time and (" " .. fetched.time) or ""), clears = true,
            op = { op = "move", rule = "todo_due", id = fetched.id, person_id = tostring(who.id), only = (fetched.repeats or "") ~= "" and fetched.date or nil, span = (fetched.repeats or "") ~= "" and "once" or nil } }
    end
    if fetched then item, by, child, place = fetched, who, { id = fetched.owner_id }, true end
    if not place then
        item, by = K.along(read, env, text)
        if not item then return nil end
        child = { id = item.owner_id }
    end
    if place and not fetched then
        local found, theirs = K.find(K.words_for(FH.capture.parse("x " .. place, { today = env.today, people = {}, kind = "event", single = true }).title:gsub("^x%s+", "") .. "", env.people), { child }, env, from, D.add(from, read.date and 1 or K.AHEAD))
        if theirs and #found == 1 then item = found[1].item end
    end
    if not item or item.rule ~= "event_date" or item.owner_id ~= child.id or FH.util.contains(item.company or {}, by.id) or item.with == FH.rules.ALL_OF_US then return nil end
    -- Every week it is somebody's job, and this time that of another; to the one dentist both may go.
    local instead = (item.repeats or "") ~= "" and #(item.company or {}) == 1 and not (" " .. text:lower() .. " "):find("%salso%s") and FH.hub.person_in(env, item.company[1]) or nil
    return {
        label = by.short .. (fetched and " does “" .. A.brief(item.title) .. "”, " or " goes along to " .. A.brief(item.title) .. ", ") .. D.short(item.date, env.today) .. (item.time and (" " .. item.time) or "") .. (instead and ", instead of " .. instead.short or ""),
        op = { op = "move", rule = "event_date", id = item.id, with = (not instead and (item.with or "") ~= "" and (item.with .. ", ") or "") .. by.short, only = (item.repeats or "") ~= "" and item.date or nil }, clears = true,
    }
end

local function is_this(item, env) return "Is this “" .. A.brief(item.title) .. "”, " .. D.short(item.date, env.today) .. " " .. item.time .. "?" end

A.op("keep_old", function(args)
    local name = A.text(args.name, 200)
    local again = A.text(args.again, A.LINE_MAX)
    return { message = "“" .. A.brief(name) .. "” stays as it is. Nothing was added.",
        offer = again ~= "" and { label = "Add it anyway", op = { op = "capture", text = again, kind = "todo", touched = "kind" } } or nil }
end)

-- ---------------------------------------------------------------------------
-- Helga can't pick up Theo
-- ---------------------------------------------------------------------------

-- "pick up Theo" is what he "picks up".
local function third(does)
    return (does:gsub("^%a+", function(verb)
        if verb:find("[^aeiou]y$") then return verb:sub(1, -2) .. "ies" end
        return verb .. (verb:find("[sxo]$") and "es" or verb:find("[cs]h$") and "es" or "s")
    end))
end

K.third = third

-- Who does it now: asked where somebody has to be picked up or brought, or where it stands on the
-- calendar of whoever cannot. The answer is a to-do of that day.
local function who_then(read, env)
    if not read.cannot or not read.date or read.also then return nil end
    local about = nil
    for _, p in ipairs(FH.capture.all_mentioned(read.cannot, env.people)) do if p.id ~= read.person_id then about = p end end
    local there = {}
    if read.person_id then
        local words = {}
        for i, word in ipairs(K.words_for(read.cannot, env.people)) do if i > 1 and word ~= "up" and word ~= "off" then words[#words + 1] = word end end
        for _, one in ipairs(K.find(words, {}, env, read.date, D.add(read.date, 1))) do
            local item = one.item
            if item.owner_id == read.person_id or FH.util.contains(item.company or {}, read.person_id) then there[#there + 1] = item end
        end
    end
    if not there[1] and not (about and FH.capture.fetches(read.cannot)) then return nil end
    local choices, time = {}, read.time or there[1] and there[1].time
    for _, p in ipairs(FH.away.able(env, read.date)) do
        if p.id ~= read.person_id and not (about and about.id == p.id) then
            choices[#choices + 1] = { label = p.short, op = { op = "capture", text = read.cannot, touched = "kind date time person_id repeats", kind = "todo", date = read.date, time = time or "", person_id = p.id, repeats = "" } }
        end
    end
    return #choices > 0 and { text = " Who " .. third(read.cannot) .. " on " .. D.short(read.date, env.today) .. "?", offer = { choices = choices } } or nil
end

-- ---------------------------------------------------------------------------
-- Climbing moved to Thursday
-- ---------------------------------------------------------------------------

-- "Eye clinic moved to 14 Jan", "move the dentist to Monday 9:00", "climbing Thursday 17:30
-- instead of Wed": what is moved, to when, and from when. The first ones say outright that
-- something moves.
local MOVES = {
    { "^move%s+(.+)%s+to%s+(.+)$", verb = true }, { "^reschedule%s+(.+)%s+to%s+(.+)$", verb = true }, { "^reschedule%s+(.+)%s+for%s+(.+)$", verb = true },
    { "^postpone%s+(.+)%s+to%s+(.+)$", verb = true }, { "^postpone%s+(.+)%s+until%s+(.+)$", verb = true }, { "^push%s+(.+)%s+to%s+(.+)$", verb = true },
    { "^(.+)%s+moved%s+to%s+(.+)$", said = true }, { "^(.+)%s+moved%s+(.+)$", said = true }, { "^(.+)%s+moves%s+to%s+(.+)$", said = true },
    { "^(.+)%s+changed%s+to%s+(.+)$", said = true }, { "^(.+)%s+changed,?%s+now%s+(.+)$", said = true }, { "^(.+)%s+changed,?%s+(.+)$", said = true },
    { "^(.+)%s+new%s+date%s+(.+)$", said = true }, { "^(.+)%s+new%s+date%s+is%s+(.+)$", said = true }, { "^(.+)%s+new%s+time%s+(.+)$", said = true }, { "^(.+)%s+new%s+time%s+is%s+(.+)$", said = true },
    { "^(.+)%s+rescheduled%s+to%s+(.+)$", said = true }, { "^(.+)%s+rescheduled%s+for%s+(.+)$", said = true }, { "^(.+)%s+postponed%s+to%s+(.+)$", said = true },
    { "^(.+)%s+postponed%s+until%s+(.+)$", said = true }, { "^(.+)%s+pushed%s+to%s+(.+)$", said = true }, { "^(.+)%s+pushed%s+back%s+to%s+(.+)$", said = true },
    { "^(.+)%s+rescheduled,?%s+(.+)$", said = true }, { "^(.+)%s+postponed,?%s+(.+)$", said = true },
    { "^(.+)%s+starts%s+(at%s+%d[%d:%.]*)$" }, { "^(.+)%s+is%s+(on%s+.+)%s+now$" }, { "^(.+)%s+is%s+(at%s+.+)%s+now$" }, { "^(.+)%s+is%s+(%d.*)%s+now$" }, { "^(.+)%s+is%s+now%s+(.+)$" }, { "^(.+)%s+now%s+(.+)$" }, { "^(.+)%s+(at%s+%d[%d:%.]*)%s+instead$" }, { "^(.+)%s+on%s+(%a+)%s+instead$" }, { "^(.+)%s+instead%s+of%s+(.+)$", from = true }, { "^(.+)%s+not%s+(.+)$", from = true },
}
local TRAILING = { " has been", " have been", " had to be", " was", " is", " got", " were" }

-- Whether a day stands in these words.
local function says_day(text, today)
    local w = FH.when.words_of(text)
    for i = 1, #w do if FH.when.date_at(w, i, today) then return true end end
    return false
end

-- A day, a time or both and nothing else: "monday 9:00", "the 14th", "18:00". nil otherwise.
local function when_only(text, today)
    for _, lead in ipairs({ "x ", "x on " }) do
        local read = FH.capture.parse(lead .. text, { today = today, people = {}, kind = "event", single = true })
        if FH.util.trim(read.title) == "x" and (read.date or read.time) and not read.also and not read.ends_on then
            return { date = (read.repeats or says_day(text, today)) and read.date or nil, time = read.time, time_to = read.time_to, repeats = read.repeats, either = read.either }
        end
    end
    return nil
end

-- "Climbing starts at 5:30 from now on", and it is at 17:00: half past five in the afternoon.
local function near(time, item)
    local was, new = tonumber((item.time or ""):sub(1, 2)), tonumber(time:sub(1, 2))
    return was and new and math.abs(new + 12 - was) < math.abs(new - was) and string.format("%02d", new + 12) .. time:sub(3) or time
end

K.near, K.says_day, K.when_only = near, says_day, when_only

local function move_op(one, to, from, env)
    local item, again = one.item, (one.item.repeats or "") ~= ""
    if to.either and to.time and not to.time_to then
        local settled = {}
        for key, value in pairs(to) do settled[key] = value end
        settled.time, to = near(to.time, item), settled
    end
    for _, round in ipairs(again and to.date and not from and one.rounds or {}) do
        if math.abs(D.diff(round.date, to.date)) < math.abs(D.diff(item.date, to.date)) then item = round end
    end
    local date, other = to.date or item.date, nil
    -- "Moved to Friday", and it is on Monday the 28th: this Friday or the one of that week. Where the rounds before it are
    -- skipped, this Friday is far from it.
    if again and to.weekday and to.date and not from and not to.repeats then
        local there = D.add(D.week_start(item.date), D.diff(D.week_start(to.date), to.date))
        if there ~= date and there > env.today and there ~= item.date then
            if math.abs(D.diff(date, item.date)) > 6 then date = there else other = there end
        end
    end
    -- "Next week" is the same weekday of it.
    if to.next_week then date = D.add(D.add(D.week_start(env.today), 7), D.diff(D.week_start(item.date), item.date)) end
    local op = { op = "move", rule = item.rule, id = item.id, date = date, time = to.time, time_to = to.time_to, end_said = to.time_to and true or nil, only = again and (item.due or item.date) or nil, or_on = other }
    if to.repeats then
        if not again then return nil end
        op.span = "every"
        -- "Now on Fridays", and it is off until school begins: the Friday of its next round, and not Christmas Day.
        -- And "to Thursdays", said on a Thursday, is the one after Tuesday's.
        local there = D.add(D.week_start(item.date), D.diff(D.week_start(date), date))
        if to.repeats == "weekly" and (D.diff(date, item.date) > 6 or there > env.today) then
            date = there
            op.date = date
        end
    end
    local time = to.time or item.time
    if again and not to.repeats and date ~= item.date then
        return op, A.brief(item.title) .. " to " .. D.short(date, env.today) .. (time and " " .. time or "") .. ", only this time, instead of " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or ""), false, item
    end
    return op, A.brief(item.title) .. ": " .. D.short(item.date, env.today) .. (item.time and (" " .. item.time) or "") .. " → " .. D.short(date, env.today) .. (time and (" " .. time) or "")
        .. (to.repeats and ", from then on" or again and ", only this time" or ""), date == item.date and time == item.time and not to.repeats, item
end

-- What a line moves: { kind = "move", op, says } when it is clear which entry it is; else
-- { text, choices, hint }, the line to read in its place and what to ask. nil when it moves nothing.
-- "Theo's appointment" is his dentist, where he has only that; `office` is who called about it.
local function named_by(what, env, office, from, ahead)
    local words, named, general = K.words_for(what, env.people), FH.capture.all_mentioned(what, env.people), true
    for _, word in ipairs(words) do general = general and GENERIC[word] or false end
    if general and office then words = { office } end
    local found, theirs = K.find(words, named, env, from, D.add(from, ahead))
    if #found > 0 or not general or #words == 0 or #named == 0 then return found, theirs end
    found, theirs = {}, false
    local all, his = K.find({ "" }, named, env, from, D.add(from, ahead))
    for _, one in ipairs(his and all or {}) do
        local booked = false
        for word in one.item.title:lower():gmatch("%S+") do booked = booked or FH.capture.BOOKED[word] or FH.capture.OFFICES[word] or false end
        if booked and one.item.rule == "event_date" and (one.item.repeats or "") == "" then found[#found + 1], theirs = one, true end
    end
    return found, theirs
end

-- One round that a line moves, and it says "from now on": all of them.
function K.for_good(there, env)
    local op, item = there.op, there.moved
    op.span, op.or_on = "every", nil
    if item then
        local time = op.time or item.time
        there.says = "Move " .. A.brief(item.title) .. ": " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or "") .. " → " .. D.short(op.date, env.today) .. (time and " " .. time or "") .. ", from then on"
    end
    return there
end

function K.move(text, env, day, office, this_week)
    text = FH.capture.owners(text, env.people)
    -- "Piano moved to Wednesday 17:00 this week"
    local short = text:match("^(.-%S)%s+[tT]his%s+[wW]eek%p*$")
    -- "Climbing this week at 6", "climbing 6pm this week", "climbing is at 6"
    local HOUR = "(%d%d?[:%.]?%d?%d?[ap]?m?)"
    local called, clock = text:match("^(.-%S)%s+[tT]his%s+[wW]eek,?%s+i?s?%s*at%s+" .. HOUR .. "%p*$")
    if called then short = called .. " is at " .. clock .. " now" end
    if short and not called then
        called, clock = short:match("^(.-%S)%s+a?t?%s*" .. HOUR .. "$")
        if called and not says_day(called, env.today) and not called:lower():find("%Wstarts$") and not called:find("%d$") then short = called:gsub("%s+[iI]s$", "") .. " is at " .. clock .. " now" end
    end
    if not short then text = text:gsub("(%s[iI]s%s+at%s+%d%d?[:%.]?%d?%d?[ap]?m?)%p*$", "%1 now") end
    if short then
        local there = K.move(short, env, day, office, true)
        return there and there.op and there or nil
    end
    -- "Climbing starts at 17:30 from now on" is about all that are still to come.
    local good = text:match("^(.-%S)%s+[fF]rom%s+[nN]ow%s+[oO]n%p*$")
    if good then
        local there = K.move(good, env, day, office)
        if there and there.op and there.op.only then
            return K.for_good(there, env)
        end
        return nil
    end
    -- "Piano lesson tomorrow instead": the shortest name behind which there are only a day and a time.
    local instead = text:match("^(.-%S)%s+[iI]nstead%p*$")
    for before, behind in (instead or ""):gmatch("()%s+()") do
        if when_only(instead:sub(behind):lower(), env.today) then
            local there = K.move(instead:sub(1, before - 1) .. " moved to " .. instead:sub(behind), env, day, office)
            return there and (there.op or there.choices) and there or nil
        end
    end
    -- "Eye clinic moved to 11": o'clock, and in the afternoon below 7.
    -- "Climbing moved to 6 tomorrow"
    text = text:gsub("(%smoved%s+to%s+)(%d%d?)(%s*%a*%s*%a*)$", function(lead, hour, on)
        hour = tonumber(hour)
        if on ~= "" and not (when_only(FH.util.trim(on), env.today) or {}).date then return nil end
        return hour > 0 and hour < 24 and lead .. (hour < 7 and hour + 12 or hour) .. ":00" .. on or nil
    end)
    -- "Eye clinic postponed to January": the month is no day yet.
    for _, verb in ipairs({ "moved", "postponed", "rescheduled", "pushed", "pushed back", "put off" }) do
        local thing, to, month = text:match("^(.-%S)%s+" .. verb .. "%s+(%a+)%s+(%a+)%p*$")
        if month and (to == "to" or to == "until" or to == "till") and FH.when.MONTHS[month:lower()] and not FH.when.WEEKDAYS[month:lower()] then
            local found, theirs = named_by(thing, env, office, env.today, K.AHEAD)
            local item = #found == 1 and theirs and found[1].item
            if not item or item.rule ~= "event_date" or (item.repeats or "") ~= "" then return nil end
            return { kind = "move", title = item.title, says = A.brief(item.title) .. ", " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or "") .. ": which day in " .. month .. "?",
                choices = { { label = "Take it off the calendar", op = { op = "delete", carrier = "event", id = item.id, dated = true }, clears = true } }, asks = "Write the day behind it, or:" }
        end
    end
    -- "Dentist 15:30 moved to 16:30", "eye clinic is at 11 not 10": the old time finds nothing more.
    text = text:gsub("%s+%d%d?[:%.]%d%d(%s+moved%s+to%s+%d)", "%1"):gsub("(%sis%s+at%s+%d[%d:%.]*[ap]?m?),?%s+not%s+%a*%s*%d[%d:%.]*[ap]?m?$", "%1 now")
    -- "Climbing at 6 tomorrow instead of 5"
    local name_of, hour, on = text:match("^(.-%S)%s+at%s+(%d%S*)(.-)%s+instead%s+of%s+%d[%d:%.]*[ap]?m?$")
    if name_of and not name_of:find("^[mM]ove%s") then
        local there = K.move(name_of .. on .. " is at " .. hour .. " now", env, day, office)
        return there and (there.op or there.choices) and there or nil
    end
    -- "The dentist rang, new time 4 January 14:20"
    for _, verb in ipairs({ "rang", "called", "phoned", "wrote" }) do text = text:gsub("^([^,]-%S)%s+" .. verb .. "[,:]?%s+([nN]ew%s+[dt][ai][tm]e%s)", "%1 %2") end
    -- "Dentist called, move Theo's appointment to Monday 9am"
    for _, verb in ipairs(office and {} or { "called", "phoned", "rang", "wrote", "emailed", "texted" }) do
        local who, rest = (" " .. text):match("^%s*(.-)%s+" .. verb .. ",?:?%s+(.+)$")
        who = who and who:lower():gsub("^the%s+", "") or nil
        if who and (FH.capture.OFFICES[who] or FH.capture.is_event(who)) then
            local there = K.move(rest, env, day, who)
            if there and (there.op or there.choices) then return there end
        end
    end
    -- "Moved Theo's appointment to Monday", "school moved the winter party to 28 Dec", "the doctor
    -- moved Lena to Tuesday": who did it, and what moves.
    for _, verb in ipairs({ "moved", "shifted", "changed", "rescheduled", "postponed" }) do
        local who, thing, to = (" " .. text):match("^(.-)%s+" .. verb .. "%s+(%S.-)%s+[tT]o%s+(.+)$")
        local _, spaces = tostring(who):gsub("%S+", "")
        if who and spaces < 4 then
            who = FH.util.trim(who):lower():gsub("^the%s+", ""):gsub("^i%s*$", "")
            local there = K.move("move " .. thing .. " to " .. to, env, day, (FH.capture.OFFICES[who] or FH.capture.is_event(who)) and who or office)
            if there then return there end
        end
    end
    -- "Moved from Wed to Thu" is Wed's one, moved to Thu.
    -- "... is at 6 instead of 5" says the same as "is at 6".
    if text:lower():find("%sis%s+n?o?w?%s*at%s") then text = text:gsub("%s+instead%s+of%s+%d%d?[:%.]?%d*[ap]?m?%p*$", "") end
    text = text:gsub("[%.!]+$", ""):gsub("%s([mM]oved)%s+from%s+(.-)%s+to%s", " %2 %1 to ")
    -- "Dentist, new date: 12 January"
    text = text:gsub("[,:]%s+([nN]ew%s+[dt][ai][tm]e)", " %1"):gsub("(%s[nN]ew%s+[dt][ai][tm]e):", "%1")
    local lower, how, what, when, said = text:lower(), nil, nil, nil, nil
    for _, m in ipairs(MOVES) do
        if not what then
            what, when = lower:match(m[1])
            how = m
            -- "He moved to the big bed" has no day in it.
            -- Under the "Add" of a day in January "to Friday" is the one after that day.
            local target = what and when_only(when, day and not (when:find("today", 1, true) or when:find("tomorrow", 1, true)) and day or env.today)
            if target then
                target.next_week = when == "next week"
                target.weekday = not day and target.date and FH.capture.bare_weekday(when, target.date, env.today) or false
                said, when = when, target
            else
                what = nil
            end
        end
    end
    if not what then return nil end
    -- `lower` and the text have the same length, so a place in one is the same in the other.
    said = text:sub(-#said)
    for _, word in ipairs(TRAILING) do if what:sub(-#word) == word then what = what:sub(1, #what - #word) end end
    local to, from, name = when, nil, text:sub(1, #what)
    if how.from or says_day(what, env.today) then
        local read = FH.capture.parse(what, { today = env.today, people = env.people, kind = "event", single = true })
        if how.from then
            from = when.date
            -- Opened on a Saturday, "instead of Thursday" is the one of that week.
            local week = day and from and not said:find("%d") and D.add(D.week_start(day), D.diff(D.week_start(from), from)) or nil
            if week and week >= env.today then from = week end
            to = { date = says_day(what, env.today) and read.date or nil, time = read.time, time_to = read.time_to }
            if day and not to.date and from and from ~= day then to.date = day end
            if not to.date and not to.time or read.repeats then return nil end
        else
            from = read.date
        end
        -- "Judo on Saturday 16 January instead of Friday" is the Friday beside that Saturday, and not the next one.
        local days = to.date and from and not (how.from and said or what):find("%d") and D.diff(from, to.date) or 0
        if days > 6 then
            local beside = D.add(from, math.floor(days / 7 + 0.5) * 7)
            if K.find(K.words_for(read.title, env.people), FH.capture.all_mentioned(what, env.people), env, beside, D.add(beside, 1))[1] then from = beside end
        end
        what = read.title
        if not how.from then name = FH.capture.parse(name, { today = env.today, people = env.people, kind = "event", single = true, day = nil }).title end
    end
    -- Under the "Add" of a day it is what stands on that day, if something does.
    if day and not from and K.find(K.words_for(what, env.people), FH.capture.all_mentioned(what, env.people), env, day, D.add(day, 1))[1] then from = day end
    local first = from or env.today
    local found, theirs = named_by(what, env, office, first, from and 1 or K.AHEAD)
    -- "Dentist Tue is now 16:00", typed on that Tuesday.
    if #found == 0 and from and D.diff(env.today, from) == 7 then
        from = env.today
        found, theirs = K.find(K.words_for(what, env.people), FH.capture.all_mentioned(what, env.people), env, from, D.add(from, 1))
    end
    -- The one of this week, also when its day was yesterday, goes to that day of this week.
    if this_week and to.date and not from then
        local monday, target = D.week_start(env.today), D.add(D.week_start(env.today), D.diff(D.week_start(to.date), to.date))
        local there = target >= env.today and K.find(K.words_for(what, env.people), FH.capture.all_mentioned(what, env.people), env, monday, D.add(monday, 7)) or {}
        if #there == 1 then
            found, theirs = there, true
            to.date = target
        end
    end
    -- It comes on another day from now on: that is about the series, from its first part on, and not about one round of it
    -- that was moved.
    if to.repeats then
        local again, later = {}, {}
        for _, one in ipairs(found) do if one.item.goes_on then later[one.item.goes_on.id] = true end end
        for _, one in ipairs(found) do if (one.item.repeats or "") ~= "" and not one.item.stands_for and not later[one.item.id] then again[#again + 1] = one end end
        if #again > 0 then found = again end
    end
    -- "Lena dentist moved", and only Theo has one: his stays where it is.
    local named = FH.capture.all_mentioned(what, env.people)
    if #named > 0 and not theirs then
        local nobodys = {}
        for _, one in ipairs(found) do if not FH.hub.person_in(env, one.item.owner_id) then nobodys[#nobodys + 1] = one end end
        found = nobodys
    end
    if #found == 0 then
        return how.said and #K.words_for(what, env.people) > 0 and { text = name .. " " .. said, hint = "Nothing called “" .. name .. "” was found, so this is a new entry." } or nil
    end
    -- Read without the "moved", if she wants a new one.
    local plain = how.said and name .. " " .. said or nil
    local choices, only = {}, nil
    for i, one in ipairs(found) do
        local op, says, same, item = move_op(one, to, from, env)
        local owner = op and #found > 1 and FH.hub.person_in(env, item.owner_id)
        if op and i <= 7 then
            choices[#choices + 1] = same and { label = A.brief(item.title) .. " is on " .. D.short(item.date, env.today) .. (item.time and " " .. item.time or "") .. " already", op = { op = "keep_old", name = item.title }, clears = true }
                or { label = "Move " .. says .. (owner and " · " .. owner.short or ""), op = op, clears = true }
            only = { kind = "move", text = plain, title = item.title, moved = item, op = not same and op or nil, says = same and A.brief(item.title) .. " is down for " .. D.short(item.date, env.today) .. (item.time and (" " .. item.time) or "") .. " already." or "Move " .. says .. (owner and " · " .. owner.short or "") }
        end
    end
    if #choices == 1 and #found == 1 and theirs then return only end
    -- "Move Theo's dentist to Thursday" is no entry: which one has to be said first.
    if #choices > 1 and not plain then return { kind = "move", title = name, says = "Which one?", choices = choices } end
    return #choices > 0 and { choices = choices, text = plain } or nil
end

-- ---------------------------------------------------------------------------
-- Which evening?
-- ---------------------------------------------------------------------------

-- "Lentil soup", the name of a saved recipe and nothing else, is a dinner: on the first
-- evening of this week and the next that has none, with the others to choose from.
function K.dinner(text, env)
    local _, spaces = text:gsub("%S+", "")
    if spaces > 6 then return nil end
    local bare = FH.week.for_people(text)
    local named = FH.week.recipes_named(env.tax, { text, bare })
    local recipe = named[text:lower()] or named[bare:lower()]
    if not recipe then return nil end
    local title = recipe.name .. (named[text:lower()] and "" or text:sub(#bare + 1))
    local monday, free = D.week_start(env.today), {}
    local taken = FH.week.dinners(FH.week.read_plans(env.tax, monday, D.add(monday, 14)).items)
    for i = 0, 13 do
        local iso = D.add(env.today, i)
        if D.diff(monday, iso) < 14 and not taken[iso] then free[#free + 1] = iso end
    end
    if #free == 0 then return nil end
    return { kind = "dinner", title = title, date = table.remove(free, 1), evenings = free }
end

local function evenings(read, env)
    local out = {}
    for i = 1, math.min(#read.evenings, 4) do out[i] = { iso = read.evenings[i], label = D.short(read.evenings[i], env.today) } end
    return out
end

-- The op that moves a dinner that was just planned to an evening without one.
local function move_dinner(from, to, dish)
    if D.week_start(from) ~= D.week_start(to) then return { op = "dinner_move", from = from, to = to, dish = dish, there = "" } end
    local old, new = FH.week.day_key(from), FH.week.day_key(to)
    return { op = "dinners", week = D.week_start(from), moved_to = new, [new] = dish, ["was_" .. new] = "", [old] = "", ["was_" .. old] = dish }
end

-- ---------------------------------------------------------------------------
-- Something for the page of a person
-- ---------------------------------------------------------------------------

local PLACES = {
    allergies = { label = "Add to %s's allergies", name = "allergies", group = "health", key = "allergies" },
    clothing = { label = "Put it under %s's sizes", name = "clothing size", group = "sizes", key = "clothing" },
    shoe = { label = "Put it under %s's sizes", name = "shoe size", group = "sizes", key = "shoe" },
    phone = { label = "Put it on %s's page", name = "phone", key = "phone" },
    blood = { label = "Put it on %s's page", name = "blood type", group = "health", key = "blood_type" },
}

-- The way from a fact to the field it fits into, or nil when it stands there already.
local function place_choice(read, env)
    local place = read.kind == "note" and read.place
    local person = place and FH.hub.person_in(env, place.person_id)
    if not person or place.field == "allergies" and (person.allergies or ""):lower():find(place.value:lower(), 1, true) then return nil end
    return { label = PLACES[place.field].label:format(person.short), op = { op = "to_person", person_id = person.id, field = place.field, value = place.value }, clears = true }
end

-- Writes args.value into a field of a person: one more allergy, the size of now, a number.
A.op("to_person", function(args, env)
    local person, place, value = A.person(args.person_id, env), PLACES[args.field], A.text(args.value, 100)
    if not person or not place or value == "" then A.fail("That could not be read.") end
    local row = A.entry("group", person.id, "person", env.tax)
    local inside = place.group and (type(row.meta[place.group]) == "table" and row.meta[place.group] or {}) or row.meta
    local before = inside[place.key]
    before = (type(before) == "string" or type(before) == "number") and tostring(before) or ""
    if args.field == "allergies" and before ~= "" then
        if before:lower():find(value:lower(), 1, true) then A.fail("That stands on " .. person.short .. "'s page already: " .. before .. ".") end
        value = before .. ", " .. value
        before = ""
    end
    local stored = args.field == "blood" and value:gsub("^0", "o"):gsub("%+$", "_pos"):gsub("%-$", "_neg"):lower() or value
    if args.field == "blood" then before = "" end
    local changed = { [place.key] = stored }
    if place.group then
        local all = {}
        for k, v in pairs(inside) do all[k] = v end
        all[place.key] = stored
        changed = { [place.group] = all }
    end
    return {
        message = person.short .. "'s " .. place.name .. ": " .. value .. (before ~= "" and before ~= value and (", instead of " .. before) or "") .. ".",
        undo = A.set_meta("group", row, changed), url = FH.core.entity_url("group", U.int(person.id)),
    }
end)

-- "Passport Theo expires 3 March", and his passport is among the documents: the day goes there.
local PAPERS = { { "passport", "passport" }, { "reisepass", "passport" }, { "id card", "id_card" }, { "personalausweis", "id_card" }, { "ausweis", "id_card" }, { "driving licen[cs]e", "driving_licence" },
    { "residence permit", "residence_permit" }, { "health card", "health_card" }, { "id", "id_card" } }
local function paper_choice(read, env, text)
    local lower, kind = " " .. text:lower() .. " ", nil
    if not read.date or read.date < env.today or not (lower:find("%sexpir") or lower:find("%svalid%s+until%s") or lower:find("%svalid%s+till?%s") or lower:find("%sruns%s+out%s")) then return nil end
    for _, p in ipairs(PAPERS) do kind = kind or lower:find("[^%a]" .. p[1] .. "[^%a]") and p[2] or nil end
    local head = kind and FH.rules.entity_clause("id_document", env.tax)
    local named = FH.capture.all_mentioned(text, env.people)
    local whose = named[1] or env.me
    if not head or not whose or #named > 1 then return nil end
    local found = {}
    for _, row in ipairs(FH.hub.fetch({ { key = "papers", query = head .. " ORDER BY id ASC", complete = true } }).papers.items) do
        if row.ownerId == whose.id and type(row.meta) == "table" and row.meta.kind == kind then found[#found + 1] = row end
    end
    if #found ~= 1 or found[1].meta.expires_on == read.date then return nil end
    return { label = "Put it on " .. A.brief(found[1].name), op = { op = "expires", id = found[1].id, date = read.date }, clears = true }
end

A.op("expires", function(args, env)
    local row, date = A.entry("resource", args.id, "id_document", env.tax), A.need_date(args.date)
    local before = row.meta.expires_on
    return { message = A.brief(row.name) .. " expires on " .. D.short(date, env.today) .. (D.parse(before) and before ~= date and (", instead of " .. D.short(before, env.today)) or "") .. ".",
        undo = A.set_meta("resource", row, { expires_on = date }), url = FH.core.entity_url("resource", U.int(row.id)) }
end)

-- "Stuff for lentil soup", "buy the ingredients for lentil soup and pancakes": what the recipes of these
-- names need, as a line for the shopping list. Of a dish without a recipe the line itself goes there.
function K.ingredients(text, env)
    local lower, name = " " .. text:lower():gsub("[%.!]+$", ""), nil
    local whole, asks = #lower, lower:find("ingredients", 1, true) ~= nil
    for _, lead in ipairs({ "we", "i", "please", "need", "to", "buy", "get", "add", "put", "all", "the" }) do lower = lower:gsub("^%s+" .. lead .. "(%s)", "%1") end
    for _, word in ipairs({ "stuff", "ingredients", "things", "everything", "food" }) do name = name or lower:match("^%s+" .. word .. "%s+for%s+(.+)$") end
    if not name then return nil end
    local led = #lower < whole
    for _, tail in ipairs({ "%s+[io]nto%s+", "%s+on%s+", "%s+to%s+" }) do name = name:gsub(tail .. "the%s+list$", ""):gsub(tail .. "the%s+shopping%s+list$", "") end
    name = name:gsub("^the%s+", "")
    if says_day(name, env.today) then name = FH.capture.parse("x " .. name, { today = env.today, people = {}, kind = "todo", single = true }).title:gsub("^x%s+", "") end
    local needs = FH.week.needs_of(env, name, asks)
    if needs then return needs end
    return not led and FH.capture.is_dish(name) and { kind = "shopping", items = { text }, title = text } or nil
end

-- What is planned already for the evenings of a dinner that is typed: "Wed 23 Dec has Pizza
-- already. This takes its place."
function K.taken(read, env)
    if read.repeats then return FH.week.kept(env, read) or read.hint end
    local dish = read.date and FH.week.dinners(FH.week.read_plans(env.tax, D.week_start(read.date), D.add(D.week_start(read.date), 7)).items)[read.date]
    if not dish then return read.hint end
    if dish:lower() == read.title:lower() then return "It is planned for " .. D.short(read.date, env.today) .. " already." end
    return D.short(read.date, env.today) .. " has " .. A.brief(dish) .. " already. This takes its place."
end

-- "Climbing cancelled tomorrow", and that one was skipped already: the row of the series, or nil.
local function off_already(read, env, days)
    local title = FH.capture.owners(read.title, env.people):gsub("%s+[tT]his%s+[wW]eek", "")
    local from = read.date or days and env.today
    local words = from and (read.kind == "event" or read.kind == "todo") and K.off_words(title, env.people)
    local query = words and FH.hub.events_query(env.tax, from, { ahead = days or 1, grid_from = from, grid_to = D.add(from, days or 1) })
    if not query then return nil end
    local named = FH.capture.all_mentioned(title, env.people)
    for _, off in ipairs(FH.hub.called_off(FH.hub.fetch({ { key = "events", query = query, complete = true } }), from, D.add(from, days or 1))) do
        local fits = #named == 0 or not off.row.ownerId
        for _, p in ipairs(named) do fits = fits or p.id == off.row.ownerId end
        for _, word in ipairs(words) do fits = fits and (" " .. off.row.name:lower()):find("[^%w\128-\255]" .. word) ~= nil or false end
        if fits then return off.row, off end
    end
    return nil
end
function K.off_already(read, env, days)
    local _, off = off_already(read, env, days)
    return off
end

-- ---------------------------------------------------------------------------
-- The question itself
-- ---------------------------------------------------------------------------

-- Before the line is saved. args.week is the week on screen.
function K.preview(read, args, env)
    local touched = " " .. tostring(args.touched or "") .. " "
    local function open(name) return not touched:find(" " .. name .. " ", 1, true) end
    local text, choices = A.text(args.text, A.LINE_MAX), {}
    if read.more then
        local there = K.untimed(read, env) or K.double(read, env)
        if there and there.time then
            return { text = K.untimed_text(there), choices = #read.more == 1 and type(read.more[1]) == "string" and { { label = "Add only the rest", op = { op = "capture", text = read.more[1] }, clears = true } } or nil }
        end
    end
    for _, p in ipairs(open("person_id") and open("person_ids") and who_is(read, text, env) or {}) do
        choices[#choices + 1] = { label = p.short, op = { op = "call_name", person_id = p.id, name = read.whois } }
    end
    if #choices > 0 then return { text = "Who is “" .. read.whois .. "”?", choices = choices } end
    if read.near and #read.near > 0 then
        for i = 1, math.min(#read.near, 3) do choices[i] = { label = read.near[i].name, op = { op = "capture", text = "ingredients for " .. read.near[i].dish }, clears = true } end
        choices[#choices + 1] = { label = "Put the words on the list", set = { kind = "shopping" } }
        return { text = "Did you mean:", choices = choices }
    end
    if read.kind == "shopping" and read.recipe and open("kind") then
        local there = FH.week.listed_already(env, read.items)
        if there then return there end
    end
    if read.bare then return { text = "Write them down first?", choices = { { label = "Write them down", op = { op = "dinner_page", week = env.today, change = read.bare } } } } end
    if read.kind == "move" and read.choices then return { text = read.asks or "Tap the one that moves:", choices = read.choices } end
    if read.ask ~= nil then return read.ask or nil end
    local or_on = read.kind == "move" and read.op and read.op.or_on
    if or_on then
        local op = {}
        for k, v in pairs(read.op) do op[k] = v end
        op.date, op.or_on = or_on, nil
        return { text = "Or:", choices = { { label = D.short(or_on, env.today) .. " instead", op = op, clears = true }, { label = "Make a new entry", set = { kind = "event" } } } }
    end
    if read.kind == "move" then return read.op and { text = "Something else?", choices = { { label = "Make a new entry", set = { kind = "event" } } } } or nil end
    if read.moves and read.moves.choices and open("kind") then return { text = #read.moves.choices == 1 and "Do you mean this one?" or "Which one?", choices = read.moves.choices } end
    -- "Dinner Sunday" is an event, or the start of a plan.
    if read.kind == "event" and read.title:lower() == "dinner" and read.date and read.date >= env.today and not (read.time or read.repeats or read.also or read.person_id or read.with) then
        return { text = "No dish is named.", choices = { { label = "What’s for dinner?", op = { op = "dinner_page", week = read.date, day = read.date }, clears = true } } }
    end
    if read.may_be_guests and open("kind") then return { text = "Is that who comes?", choices = { { label = "Yes, they are guests", set = { kind = "event" } } } } end
    local recipe = open("kind") and FH.week.as_recipe(read, text)
    if recipe then return { text = "Is it a recipe?", choices = { recipe } } end
    if read.maybe_day and open("date") and open("sure") then return { text = "Is that " .. D.short(read.maybe_day, env.today) .. "?", choices = { { label = "Yes, " .. D.short(read.maybe_day, env.today), set = { sure = "1" } } } } end
    -- "Yoga Friday 7": in the morning or in the evening? Nobody but her knows.
    local half = open("time") and (read.kind == "event" or read.kind == "todo") and not read.also and FH.capture.other_half(text, read)
    if half then return { text = read.time .. " or " .. half .. "?", choices = { { label = "Make it " .. half, set = { time = half } } } } end
    -- "Pick up Theo Wed 15:00", typed on a Wednesday: the next one, unless she says that it is today.
    -- On another week it may be the one of that week, see below.
    if (args.day or "") == "" and not (A.date(args.week) and A.date(args.week) > env.today) and (read.kind == "event" or read.kind == "todo" or read.kind == "dinner") and open("date") and read.date and D.diff(env.today, read.date) == 7 and not (read.also or read.more or read.repeats or read.ends_on)
        and FH.capture.bare_weekday(text, read.date, env.today) and not (read.time and tostring(args.clock):sub(1, 10) == env.today and read.time <= tostring(args.clock):sub(12, 16)) then
        choices[1] = { label = "Today instead", set = { date = env.today } }
        -- "Piano Wednesday 18:00", and it is there at 17:00.
        local moved = read.time and other_time(read, env) or nil
        if not moved then moved = goes_along(read, env, text) end
        if moved then table.insert(choices, 1, moved) end
        return { text = "Next " .. D.long(read.date):match("^%a+") .. ".", choices = choices }
    end
    -- The "Add" of a day asks the rest in the message.
    if (args.day or "") ~= "" then
        local skip = skips(read, env, text)
        skip = skip or other_time(read, env)
        return skip and { text = (not skip.item or skip.item.rule ~= "event_date") and (skip.op.op == "skip" or skip.op.rule == "todo_due") and "It is an open to-do." or "It is on the calendar.", choices = { skip } } or nil
    end
    local along = goes_along(read, env, text)
    if along then return { text = "It is on the calendar.", choices = { along } } end
    local place = place_choice(read, env)
    place = place or paper_choice(read, env, text)
    if place then return { text = "There is a place for it.", choices = { place } } end
    local done = ticks(read, env, text)
    if done then return { text = done.on == "the list" and "It is on the shopping list." or "It is an open to-do.", choices = { done } } end
    local bins = K.bin_day(read, env)
    if bins and bins.there then return { text = "“" .. A.brief(bins.label) .. "” is there every " .. D.long(read.date):match("^%a+") .. " already.", choices = { { label = "Don't add it again", op = bins.op, clears = true } } } end
    if bins then K.bins_stay(read, text, bins) end
    if bins then return { text = "“Bins out” is there already.", choices = { { label = "Change it to " .. K.bins_then(read, bins.op, env), op = bins.op, clears = true } } } end
    local double = K.double(read, env)
    if double then
        -- That is what the note would say in other words.
        if double.rule == "event_date" then read.gone = double.id end
        return { text = is_this(double, env), choices = { { label = "Don't add it again", op = { op = "keep_old", name = double.title }, clears = true } } }
    end
    -- Typed by both of them, before it is there twice.
    local _, same = nil, nil
    if (read.kind == "todo" or read.kind == "event") and not (read.also or read.more) then _, same = A.entered_already(read, env) end
    if same then return { text = "“" .. A.brief(same.name) .. "” is there already" .. (read.repeats and ", " .. (FH.hub.repeats_label(same.meta.repeats, same.meta.due or same.meta.date, same.meta.school_days) or "again and again") or read.date and ", " .. D.short(read.date, env.today) or "") .. ".", choices = { { label = "Don't add it again", op = { op = "keep_old", name = same.name }, clears = true } } } end
    local other = K.other_day(read, env)
    if other then return other end
    local at = open("time") and K.untimed(read, env)
    if at then return { text = K.untimed_text(at), choices = { { label = "Don't add it again", op = { op = "keep_old", name = at.title }, clears = true } } } end
    local gone = off_already(read, env)
    if gone then return { text = A.brief(gone.name) .. " is off on " .. D.short(read.date, env.today) .. " already.", choices = { { label = "Don't add it again", op = { op = "keep_old", name = gone.name }, clears = true } } } end
    local skip = skips(read, env, text)
    skip = skip or other_time(read, env)
    if skip then return { text = (not skip.item or skip.item.rule ~= "event_date") and (skip.op.op == "skip" or skip.op.rule == "todo_due") and "It is an open to-do." or "It is on the calendar.", choices = { skip } } end
    if read.split and open("both") then return { text = "Read as two entries.", choices = { { label = "No, it is one", set = { both = "0" } } } } end
    if read.vague and open("date") then
        for i, iso in ipairs(read.vague.days) do choices[i] = { label = D.short(iso, env.today), set = { date = iso } } end
        return { text = read.vague.text, choices = choices }
    end
    if read.both and open("both") then return { text = "Read as one entry.", choices = { { label = "Make it two", set = { both = "1" } } } } end
    local again, days = K.for_every_week(read, env, text)
    if again and open("repeats") then
        return { text = "One entry over " .. (D.diff(read.date, read.ends_on) + 1) .. " days, once.", choices = { { label = days, op = { op = "capture", text = again, kind = "event", touched = "kind" }, clears = true } } }
    end
    if read.week == "weekdays" and read.ends_on and read.time and open("repeats") then
        return { text = "One entry over 5 days.", choices = { { label = "Every weekday", set = { repeats = "weekdays" } } } }
    end
    if read.evenings and open("date") then
        for i, one in ipairs(evenings(read, env)) do choices[i] = { label = one.label, set = { date = one.iso } } end
        return #choices > 0 and { text = "Which evening?", choices = choices } or nil
    end
    local week = A.date(args.week)
    if week and read.date and open("date") and not (read.also or read.more) and D.week_start(read.date) ~= week and FH.capture.bare_weekday(text, read.date, env.today) then
        local there = D.add(week, D.diff(D.week_start(read.date), read.date))
        if there > env.today then
            return { text = "That is not in the week on this page.", choices = { { label = D.short(there, env.today) .. " instead", set = { date = there } } } }
        end
    end
    return nil
end

-- Whether a to-do that comes back is the one of the line: "Bins out: Our Flat" for "bins out". One with
-- a day is only meant where a round of it falls on that day.
function K.comes_back(row, read, due)
    if row.ownerId and read.person_id and row.ownerId ~= read.person_id then return false end
    if A.bare_words(row.name) ~= A.bare_words(read.title) and A.bare_words((row.name:gsub(":.*$", ""))) ~= A.bare_words(read.title) then return false end
    if not read.date or not due or row.meta.repeats == "daily" then return true end
    if D.parse(row.meta.repeats_until) and row.meta.repeats_until < read.date then return false end
    return D.next_repeat(due, row.meta.repeats, read.date) == read.date
end

-- "Sort the cellar Saturday" while "Sort the cellar" is open without a day, or for another one.
function K.other_day(read, env, twice)
    local todos = read.kind == "todo" and FH.rules.entity_clause("todo", env.tax)
    if not todos or read.also or read.more or read.repeats or #read.title < 4 then return nil end
    -- "Return library books" is "Return the library books".
    local long = ""
    for word in read.title:gmatch("[%w\128-\255]+") do if #word > #long then long = word end end
    local found = #long > 2 and mah.db.mrql_query(todos .. " AND " .. FH.rules.TODO_OPEN .. " AND name ~ " .. FH.week.quoted(long), { limit = 100, scope = "global" }) or nil
    for _, row in ipairs(found and found.items or {}) do
        local due = D.parse(row.meta.due) and row.meta.due or nil
        if row.meta.repeats and K.comes_back(row, read, due) then
            return { text = "“" .. A.brief(row.name) .. "” is there already, " .. (FH.hub.repeats_label(row.meta.repeats, due, row.meta.school_days) or "again and again") .. ".", choices = { { label = "Don't add it again", op = { op = "keep_old", name = row.name }, clears = true } } }
        end
        if A.bare_words(row.name) == A.bare_words(read.title) and (twice or due ~= read.date or row.name:lower() ~= read.title:lower()) and not row.meta.repeats and not (row.ownerId and read.person_id and row.ownerId ~= read.person_id) then
            local text = "“" .. A.brief(row.name) .. "” is there already, " .. (due and "for " .. D.short(due, env.today) or "without a day") .. "."
            if not read.date or due == read.date then return { text = text, choices = { { label = "Don't add it again", op = { op = "keep_old", name = row.name }, clears = true } } } end
            return { text = text, choices = { { label = (due and "Move it to " or "Put it on ") .. D.short(read.date, env.today), op = { op = "move", rule = "todo_due", id = row.id, date = read.date }, clears = true } } }
        end
    end
    return nil
end

-- "Every 2 weeks, from Thu 24 Dec".
function K.bins_then(read, op, env)
    return (FH.hub.repeats_label(read.repeats, op.date):gsub("^E", "e")) .. ", from " .. D.short(op.date, env.today)
end
-- "Bins every 2 weeks" names no day: they stay on theirs.
function K.bins_stay(read, text, bins)
    if not FH.when.says_weekday(text) and bins.op.date == read.date then bins.op.date = bins.op.only end
end

-- "Bins every other Wednesday" where the hub has a bin day of its own: that one gets the rhythm.
function K.bin_day(read, env)
    local said = (" " .. read.title:lower() .. " "):gsub("%s+the%s+", " "):gsub("^%s+take%s+", " "):gsub("^%s+put%s+", " "):gsub("%s+out%s+", " ")
    if read.kind ~= "todo" or not read.date or read.also or not ({ weekly = true, biweekly = true })[read.repeats] or not BINS[FH.util.trim(said)] then return nil end
    local home, day = bin_home(env), nil
    if not home then return nil end
    for i = 0, 6 do
        local iso = D.add(env.today, i)
        if FH.util.contains(home.meta.trash_days, D.weekday_name(iso)) and (#home.meta.trash_days == 1 or D.weekday(iso) == D.weekday(read.date)) then day = iso end
    end
    if not day then return nil end
    local op = { op = "move", rule = "bin_day " .. day, id = home.id, only = day, date = read.date, repeats = read.repeats, span = "every" }
    local chores = mah.db.mrql_query(FH.rules.entity_clause("todo", env.tax) .. " AND meta.bins_of = " .. U.int(home.id) .. " AND " .. FH.rules.TODO_OPEN, { limit = 100, scope = "global" })
    local chore = nil
    for _, row in ipairs(chores and chores.items or {}) do
        if D.parse(row.meta.due) and (#chores.items == 1 or D.weekday(row.meta.due) == D.weekday(read.date)) then chore = row end
    end
    if chore then
        if chore.meta.repeats == read.repeats and D.weekday(chore.meta.due) == D.weekday(read.date) then return { there = true, label = chore.name, op = { op = "keep_old", name = chore.name } } end
        op.rule, op.id, op.only = "todo_due", chore.id, chore.meta.due
    elseif #(chores and chores.items or {}) > 0 then
        return nil
    elseif read.repeats == "weekly" and D.weekday(day) == D.weekday(read.date) then
        -- Bin day comes every week as it is.
        return { there = true, label = "Bins out: " .. A.brief(home.name), op = { op = "keep_old", name = "Bins out: " .. home.name } }
    end
    if read.person_id then op.person_id = tostring(U.int(read.person_id)) end
    return { label = "Change Bins out: " .. A.brief(home.name) .. " instead", op = op }
end

-- Whether an entry was deleted in this very step (op "instead"): it is still found until that is through.
function K.is_gone(env, id)
    if id == nil or id == env.gone then return id ~= nil end
    for _, one in ipairs(type(env.gone_too) == "table" and env.gone_too or {}) do if U.positive_int(one) == U.positive_int(id) then return true end end
    return false
end

-- The way from an entry that was just made to what else the line may be: args.run in its place.
-- The undo of both puts the entry back.
local INSTEAD = { capture = true, bins = true, skip = true, skip_until = true, delete = true, move = true, to_person = true, expires = true, done = true, shop_tick = true, new_rhythm = true }
function K.instead(carrier, id, run)
    return { op = "instead", carrier = carrier, id = id, run = run }
end
A.op("instead", function(args, env)
    local run = type(args.run) == "table" and INSTEAD[args.run.op] and args.run or A.fail("That cannot be done here.")
    local back = {}
    -- `also` are its other weekdays.
    for _, id in ipairs({ args.id, unpack(type(args.also) == "table" and args.also or {}) }) do
        local undo = A.OPS.delete({ carrier = args.carrier, id = id, quiet = true }, env).undo
        for _, op in ipairs(undo.op == "undo_all" and undo.ops or { undo }) do back[#back + 1] = op end
    end
    -- Queries still find it until this is through.
    env.gone, env.gone_too = U.positive_int(args.id), args.also
    local out = A.OPS[run.op](run, env)
    local ops = out.undo and (out.undo.op == "undo_all" and out.undo.ops or { out.undo }) or {}
    for _, op in ipairs(back) do ops[#ops + 1] = op end
    out.undo = { op = "undo_all", ops = ops }
    return out
end)

-- "Kellers for dinner Saturday" was planned as a dish, and they are guests: `back` takes the dish off the plan.
A.op("to_guests", function(args, env)
    local back = type(args.back) == "table" and args.back.op == "dinners" and args.back or A.fail("That cannot be done here.")
    local planned = A.OPS.dinners(back, env).undo
    local out = A.OPS.capture({ text = args.text, kind = "event", touched = "kind" }, env)
    local ops = out.undo and (out.undo.op == "undo_all" and out.undo.ops or { out.undo }) or {}
    ops[#ops + 1] = planned
    out.undo = { op = "undo_all", ops = ops }
    return out
end)

-- "Who is Papa?" after a memory was saved on the Memories page: { text, offer }, or nil.
function K.whose_memory(env, id, text)
    local read, choices = { kind = "memory", whois = FH.capture.parse(text, { today = env.today, people = env.people, me = env.me, kind = "memory" }).whois }, {}
    for i, p in ipairs(who_is(read, text, env)) do
        choices[i] = { label = p.short, op = { op = "call_name", person_id = p.id, name = read.whois, id = id, carrier = "memory", text = text } }
    end
    return #choices > 0 and { text = " Who is “" .. read.whois .. "”?", offer = { choices = choices } } or nil
end

-- After it was saved as `id`, where she did not answer: { text, offer } for the message.
-- "Jonas late shift Friday": his last one had its hours, and one tap gives them to this one.
K.SHIFT_BACK = 60
-- "Frühdienst", "Spätschicht" and "Nacht" on the roster are an early, a late and a night one.
local SHIFT_NAMES = { late = { "late", "spät" }, earl = { "earl", "früh" }, night = { "night", "nacht" } }
local GERMAN = { { "^früh%-?(.*)$", "early", "earlies" }, { "^spät%-?(.*)$", "late", "lates" }, { "^nacht%-?(.*)$", "night", "nights" } }
local ON_DUTY = FH.when.set_of("dienst dienste schicht schichten wache wachen")
local function in_english(w)
    local out = {}
    for i, word in ipairs(w) do
        local key = word.key:gsub("Ü", "ü"):gsub("Ä", "ä")
        for _, one in ipairs(GERMAN) do
            local rest = key:match(one[1])
            if rest == "" then key = one[2] elseif rest and ON_DUTY[rest] then key = one[3] end
        end
        out[i] = { raw = word.raw, key = ON_DUTY[key] and "shift" or key }
    end
    return out
end
-- "late", "earl" or "night" for a title that names a shift and nothing else. `known` when it is one in any case: then "Late"
-- alone will do.
local function shift_kind(title, people, known)
    local w, kind = in_english(FH.when.words_of(title)), nil
    if #w == 0 or not (known and #w == 1 or FH.capture.only_shift(w, people)) then return nil end
    for _, word in ipairs(w) do kind = kind or word.key:match("^(late)") or word.key:match("^(earl)") or word.key:match("^(night)") end
    return kind
end
K.shift_kind = shift_kind
-- When the last shift of that kind was that somebody had: { time, time_to }, or nil. For one day alone, so a roster can be
-- asked about each of its days before those in a row are made one entry. `id` is the entry it is for, if it is there.
function K.last_hours(title, person_id, env, id, known)
    local kind, head = shift_kind(title, env.people, known), FH.rules.entity_clause("event", env.tax)
    if not kind or not head then return nil end
    local since, any = D.add(env.today, -K.SHIFT_BACK), {}
    for i, name in ipairs(SHIFT_NAMES[kind]) do any[i] = 'name ~ "' .. name .. '"' end
    local rows = FH.hub.fetch({ { key = "shifts", query = head .. " AND (" .. table.concat(any, " OR ") .. ') AND meta.time != "" AND meta.date >= ' .. D.lit(since) .. " ORDER BY meta.date DESC LIMIT 60", kind = "items" } }).shifts.items or {}
    for _, row in ipairs(rows) do
        local meta = type(row.meta) == "table" and row.meta or {}
        if row.id ~= id and row.ownerId == person_id and meta.time and shift_kind(row.name or "", env.people, meta.kind == "shift") == kind then return { time = meta.time, time_to = meta.time_to } end
    end
    return nil
end
function K.shift_hours(read, env, id)
    if read.kind ~= "event" or not (read.date and read.person_id) or read.date < env.today or read.time or read.repeats or read.also or read.more or read.ends_on then return nil end
    local at = K.last_hours(read.title, read.person_id, env, id, read.event_kind == "shift")
    if not at then return nil end
    return { text = "", offer = { label = "At " .. at.time .. (at.time_to and "–" .. at.time_to or "") .. ", as last time", op = { op = "move", rule = "event_date", id = id, date = read.date, time = at.time, time_to = at.time_to, end_said = at.time_to and true or nil } } }
end

-- "Jonas off", "Jonas sick": he works no shift that day.
local NO_SHIFT = { off = true, free = true, sick = true, ill = true, day = true, a = true, has = true, is = true, the = true }
local function no_shift(title, people)
    local out = nil
    for _, word in ipairs(FH.when.words_of(title)) do
        if not (NO_SHIFT[word.key] or FH.capture.person_named(people, word.key)) then return nil end
        if word.key == "off" or word.key == "free" or word.key == "sick" or word.key == "ill" then out = "none" end
    end
    return out
end

-- The shift of the same person on the day of `read` that is another than this one, { item, op, label }: of
-- `kind`, or of any. Of one of several days only that day goes.
function K.shift_there(read, env, id, kind)
    local own = read.kind == "event" and read.date and read.person_id and read.date >= env.today and not (read.also or read.more or read.repeats or read.ends_on) and (shift_kind(read.title, env.people, read.event_kind == "shift") or no_shift(read.title, env.people))
    if not own then return nil end
    local whose = FH.hub.person_in(env, read.person_id)
    local found = whose and K.find({ "" }, { whose }, env, read.date, D.add(read.date, 1), nil, true) or {}
    for _, one in ipairs(found) do
        local item, is = one.item, shift_kind(one.item.title, env.people, one.item.shift)
        if is and is ~= own and (not kind or is:sub(1, 4) == kind:sub(1, 4)) and item.id ~= id and item.rule == "event_date" and item.owner_id == read.person_id and (item.part or not item.ends_on) then
            local again = (item.repeats or "") ~= "" or item.part ~= nil
            return { item = item, none = own == "none", label = A.brief(item.title) .. (item.time and " " .. item.time or ""),
                op = again and { op = "skip", rule = item.rule, id = item.id, date = item.date } or { op = "delete", carrier = "event", id = item.id } }
        end
    end
    return nil
end

-- "Early instead of late": which late shift that is, without a day his next one.
K.NEXT_SHIFT = 14
function K.in_place(read, opts, env)
    local was, day = opts.in_place, read.date
    if not was.dated and opts.day then was.dated = true end
    if not was.dated or not was.named then
        local whose, first = was.named and FH.hub.person_in(env, read.person_id) or nil, nil
        local from = was.dated and day or env.today
        for _, one in ipairs(K.find({ "" }, { whose }, env, from, D.add(from, was.dated and 1 or K.NEXT_SHIFT))) do
            local item, is = one.item, shift_kind(one.item.title, env.people, one.item.shift)
            if is and is:sub(1, 4) == was.kind:sub(1, 4) and item.owner_id and (not whose or item.owner_id == whose.id) and (not first or item.date < first.date) then first = item end
        end
        whose = first and FH.hub.person_in(env, first.owner_id) or nil
        if not whose then return read end
        read = FH.capture.parse((was.named and "" or whose.short .. " ") .. was.line .. " " .. D.short(first.date), opts)
    end
    local there = K.shift_there(read, env, nil, was.kind)
    if there then
        read.shift_there, read.gone = there, there.item.id
        read.hint = "In place of " .. there.label .. "."
    end
    return read
end

-- "Theo swimming cancelled", and there is no such thing.
function K.is_off_nothing(read, env)
    local title, sure = " " .. read.title:lower():gsub("[%.!]+$", "") .. " ", false
    for _, words in ipairs(OFF) do sure = sure or words ~= " off " and title:sub(-#words) == words or false end
    local words = sure and K.off_words(read.title, env.people)
    local from = read.date or env.today
    return words and #K.find(words, {}, env, from, D.add(from, read.date and 1 or K.AHEAD), true, true) == 0 or false
end

A.op("in_place", function(args, env)
    local gone = type(args.gone) == "table" and args.gone or {}
    if gone.op ~= "skip" and gone.op ~= "delete" then A.fail("That cannot be done here.") end
    local out = A.OPS[gone.op](gone, env)
    local hours = type(args.hours) == "table" and type(args.hours.op) == "table" and args.hours.op.op == "move" and args.hours or nil
    return { message = tostring(args.name) .. " is off.", undo = out.undo, offer = hours }
end)

-- One part of "Lena climbing tomorrow, Mira picks her up 18:30" that is on the calendar already.
function K.already(read, env, id)
    local double = K.double(read, env, id)
    local remove = { label = "Remove the new one", op = { op = "delete", carrier = read.kind, id = id } }
    if double then return { text = " " .. is_this(double, env), offer = remove } end
    local other = other_time(read, env, id)
    if other then return { text = " " .. A.brief(other.item.title) .. " is there at " .. other.item.time .. " too.", offer = { label = other.label, op = K.instead(read.kind, id, other.op) } } end
    local there = K.shift_there(read, env, id)
    if there then return { text = " " .. there.label .. (there.none and " is still there." or " is there on that day, too."), offer = { label = (there.none and "Take off " or "In place of ") .. there.label, op = { op = "in_place", gone = there.op, name = there.label } } } end
    local at = K.untimed(read, env, id)
    if at then return { text = " " .. K.untimed_text(at), offer = remove } end
    return read.there and { text = " The same was there already.", offer = remove } or nil
end

function K.saved(read, args, env, id)
    local text, choices = A.text(args.text, A.LINE_MAX), {}
    if read.evenings then
        for i, one in ipairs(evenings(read, env)) do choices[i] = { label = one.label, op = move_dinner(read.date, one.iso, read.title) } end
        -- Three fit into one row of a phone.
        table.remove(choices, 4)
        return #choices > 0 and { text = " Another evening?", offer = { choices = choices } } or nil
    end
    if read.vague and not tostring(args.touched or ""):find("date", 1, true) then
        for i, iso in ipairs(read.vague.days) do choices[i] = { label = D.short(iso, env.today), op = { op = "move", rule = "event_date", id = id, date = iso } } end
        table.remove(choices, 4)
        return { text = " " .. read.vague.text, offer = { choices = choices } }
    end
    local touched = tostring(args.touched or "")
    for _, p in ipairs(not touched:find("person_id", 1, true) and who_is(read, text, env) or {}) do
        choices[#choices + 1] = { label = p.short, op = { op = "call_name", person_id = p.id, name = read.whois, id = id, carrier = read.kind, text = text } }
    end
    if #choices > 0 then return { text = " Who is “" .. read.whois .. "”?", offer = { choices = choices } } end
    if read.moves and read.moves.choices and not touched:find("kind", 1, true) then
        for i, one in ipairs(read.moves.choices) do choices[i] = { label = one.label, op = K.instead(read.kind, id, one.op) } end
        return { text = " This is a new entry. " .. (#choices == 1 and "Do you mean this one?" or "Which one has moved?"), offer = { choices = choices } }
    end
    if read.maybe_day and touched == "" then
        return { text = " Is that " .. D.short(read.maybe_day, env.today) .. "?", offer = { label = "Yes, " .. D.short(read.maybe_day, env.today), op = K.instead(read.kind, id, { op = "capture", text = text, touched = "sure", sure = "1" }) } }
    end
    local place = place_choice(read, env)
    place = place or paper_choice(read, env, text)
    if place then return { text = "", offer = { label = place.label, op = K.instead(read.kind, id, place.op) } } end
    local along = goes_along(read, env, text)
    if along then return { text = " It is on the calendar.", offer = { label = along.label, op = K.instead(read.kind, id, along.op) } } end
    local done = ticks(read, env, text, id)
    if done then return { text = done.on == "the list" and " It is still on the shopping list." or " The to-do is still open.", offer = { label = done.label, op = K.instead(read.kind, id, done.op) } } end
    local then_who = who_then(read, env)
    if then_who then return then_who end
    local bins = K.bin_day(read, env)
    if bins and bins.there then return { text = " “" .. A.brief(bins.label) .. "” is there every " .. D.long(read.date):match("^%a+") .. " already.", double = true, offer = { label = "Remove the new one", op = { op = "delete", carrier = read.kind, id = id } } } end
    if bins then return { text = "", offer = { label = bins.label, op = K.instead(read.kind, id, bins.op) } } end
    local double = K.double(read, env, id)
    if double then
        if double.rule == "event_date" then read.gone = double.id end
        return { text = " " .. is_this(double, env), double = true, offer = { label = "Remove the new one", op = { op = "delete", carrier = read.kind, id = id } } }
    end
    -- "Return library books Tuesday", and they are to be returned already.
    local open = K.other_day(read, env)
    local op = open and open.choices[1].op
    if open then return { text = " " .. open.text, double = true, offer = op.op == "move" and { label = open.choices[1].label, op = K.instead(read.kind, id, op) } or { label = "Remove the new one", op = { op = "delete", carrier = read.kind, id = id } } } end
    -- "Lena cooks lentil soup Thursday": her job, and what there is to eat.
    local dish = read.kind == "todo" and read.date and read.date >= env.today and not (read.repeats or read.also) and (read.title:match("%scooks%s+(.+)$") or read.title:match("%sis%s+cooking%s+(.+)$"))
    local recipe = dish and FH.week.recipes_named(env.tax, { dish })[(FH.week.for_people(dish)):lower()]
    if recipe or dish and not dish:lower():find("^dinner") and not dish:lower():find("^lunch") and not dish:lower():find("^breakfast") and not dish:lower():find("^for%s") and not dish:lower():find("^with%s") and not dish:lower():find("^food") then
        return { text = "", offer = { label = "Also " .. D.long(read.date):match("^%a+") .. "'s dinner", op = { op = "capture", text = dish .. " on " .. read.date, touched = "kind", kind = "dinner" } } }
    end
    local skip = skips(read, env, text)
    if skip then return { text = " " .. (skip.op.op ~= "delete" and (skip.op.rule == "event_date" and "It is still on the calendar." or "It is still to be done.") or "The event is still there."), offer = { label = skip.label, op = K.instead(read.kind, id, skip.op) } } end
    local other = other_time(read, env, id)
    local at = not other and K.untimed(read, env, id)
    if at then return { text = " " .. K.untimed_text(at), double = true, offer = { label = "Remove the new one", op = { op = "delete", carrier = read.kind, id = id } } } end
    if other then return { text = " It is there at " .. other.item.time .. " too.", offer = { label = other.label, op = K.instead(read.kind, id, other.op) } } end
    if read.week == "weekdays" and read.ends_on and read.time and touched == "" then
        return { text = "", offer = { label = "Every weekday", op = K.instead(read.kind, id, { op = "capture", text = text, touched = "repeats", repeats = "weekdays", day = args.day, cell = args.cell }) } }
    end
    local hours = touched == "" and K.shift_hours(read, env, id) or nil
    local there = touched == "" and not read.shift_there and K.shift_there(read, env, id) or nil
    if there then
        return { text = " " .. there.label .. (there.none and " is still there." or " is there on that day, too."), offer = { label = (there.none and "Take off " or "In place of ") .. there.label, op = { op = "in_place", gone = there.op, name = there.label, hours = hours and hours.offer or nil } } }
    end
    if hours then return hours end
    if read.both and touched == "" then
        return { text = " It is one entry.", offer = { label = "Make it two", op = K.instead(read.kind, id, { op = "capture", text = text, touched = "both", both = "1" }) } }
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- What a line means for the rest of the hub
-- ---------------------------------------------------------------------------

-- Several of them, "tacos Friday and pizza Saturday": those of one week are written together.
function K.plan_dinners(env, dinners)
    for _, d in ipairs(dinners) do if d.repeats then return FH.week.plan_rounds(env, dinners) end end
    local weeks, at, planned, said, new = {}, {}, {}, {}, {}
    for _, d in ipairs(dinners) do
        local monday = D.week_start(d.date)
        if not at[monday] then
            at[monday] = { week = monday }
            weeks[#weeks + 1] = monday
        end
        at[monday][FH.week.day_key(d.date)] = d.title
    end
    table.sort(weeks)
    for _, monday in ipairs(weeks) do
        local w = FH.week.plan_week(env, at[monday])
        if #w.changed > 0 then planned[#planned + 1] = w end
        for _, c in ipairs(w.changed) do
            new[#new + 1] = c
            said[#said + 1] = (c.dish == "" and "none" or c.dish) .. " on " .. D.short(c.iso, env.today) .. (c.old ~= "" and (" instead of " .. c.old) or "")
        end
    end
    if #planned == 0 then return { message = "Those dinners are planned already." } end
    return FH.week.planned(env, "Dinner: " .. table.concat(said, ", ") .. ".", planned, new)
end

-- "Drive Lena to climbing" at 16:45 is the way to Climbing at 17:00, and no clash with it.
local RIDE = {}
for word in ("drive drives take takes bring brings pick picks fetch fetches collect collects drop drops walk walks ride lift"):gmatch("%a+") do RIDE[word] = true end
function K.way_to(ride, event)
    local title = " " .. tostring(ride.title):lower()
    local place, rides = title:match(".*%sto%s+(.+)$") or title:match(".*%sfrom%s+(.+)$"), false
    for word in title:gmatch("%a+") do rides = rides or RIDE[word] or false end
    for word in (rides and place or ""):gmatch("[%a\128-\255]+") do
        if #word > 3 and (" " .. tostring(event.title):lower() .. " "):find("%A" .. word .. "%A") then return true end
    end
    return false
end

-- "1 gift idea: headlamp" under a birthday, on the way to the person's page. The open ideas are
-- read once, and only for a page with a birthday on it. The one whose birthday it is sees
-- nothing, and where nobody knows who is looking there is a number and no name.
function K.gifts_html(item, env)
    if not env or not env.tax or env.me and env.me.id == item.id then return "" end
    if not env.gifts then
        env.gifts = {}
        local head = FH.rules.entity_clause("gift_idea", env.tax)
        local query = head and head .. ' AND (meta.status IS NULL OR meta.status = "" OR meta.status = "idea") ORDER BY id DESC'
        for _, row in ipairs(query and FH.hub.fetch({ { key = "gifts", query = query } }).gifts.items or {}) do
            local whose = row.ownerId or 0
            env.gifts[whose] = env.gifts[whose] or {}
            table.insert(env.gifts[whose], row.name or "")
        end
    end
    local ideas = env.gifts[item.id]
    if not ideas then return "" end
    local text = #ideas == 1 and "1 gift idea" .. (env.me and (": " .. A.brief(ideas[1])) or "") or #ideas .. " gift ideas"
    return '<span class="fh-gifts">' .. '<a href="' .. FH.util.esc(item.url) .. '">' .. FH.util.esc(text) .. "</a>" .. "</span>"
end
