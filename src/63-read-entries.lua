-- Save for what an AI has read, first part: what the box can save goes through the box's own ops, so that an entry from a
-- letter and the same one typed end the same; and what is there already is changed by the ops that change it by hand.
--
--   FH.read.saving.NEW[kind](v, does, files, env)     writes a new one and answers like an op: { message, undo, offer, url,
--                                                     drop }, and `notes`, sentences of what else there is to say
--   FH.read.saving.DO[what](v, does, files, env)      does the same to one that is there
--   FH.read.saving.BACK[op](args, env)                undos that only a reading can run (src/63-read-papers.lua)
--
-- `v` is the entry and `does` what it does, as FH.read.view has them; `files` are those to be kept with it, a list of
-- { n, id, fresh, image }. `env` is that of the op, for all entries of a letter: env.taken_off are the days that an entry
-- before this one has taken off, env.rounds the single rounds that one has made an entry of its own.

FH.read.saving = { NEW = {}, DO = {}, BACK = {} }
local S, R, N = FH.read.saving, FH.read, FH.readings
local A, M, D, U, H, C = FH.actions, FH.memories, FH.dates, FH.ui, FH.hub, FH.capture
local contains, copy = FH.util.contains, FH.util.copy
local P = R.parts

local function quoted(name) return "\226\128\156" .. A.brief(name) .. "\226\128\157" end
local function url_of(kind, id) return FH.core.entity_url(kind, U.int(id)) end
local function again(item) return (item.repeats or "") ~= "" end
local function ops_of(undo, into)
    into = into or {}
    for _, op in ipairs(undo and undo.op == "undo_all" and undo.ops or {}) do ops_of(op, into) end
    if undo and undo.op ~= "undo_all" then into[#into + 1] = undo end
    return into
end

-- Adds what a second op has done for the same entry: its undo goes in front, its message behind.
local function join(out, more)
    if not more then return out end
    if more.undo then out.undo = out.undo and A.undo_with(out.undo, ops_of(more.undo)) or more.undo end
    if (more.message or "") ~= "" then out.message = (out.message and out.message .. " " or "") .. more.message end
    for _, id in ipairs(more.drop or {}) do
        out.drop = out.drop or {}
        table.insert(out.drop, id)
    end
    for _, one in ipairs(more.notes or {}) do
        out.notes = out.notes or {}
        table.insert(out.notes, one)
    end
    out.offer, out.url = out.offer or more.offer, out.url or more.url
    return out
end

-- ---------------------------------------------------------------------------
-- What the box can save
-- ---------------------------------------------------------------------------

local function names_of(ids, env, but)
    local out = {}
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
        local p = id ~= but and H.person_in(env, id) or nil
        if p and not contains(out, p.short) then out[#out + 1] = p.short end
    end
    return out
end
local function bring_of(list) return list and #list > 0 and { "Please bring:", unpack(list) } or nil end
local function below(...)
    local out = {}
    for _, text in ipairs({ ... }) do if text ~= "" then out[#out + 1] = text end end
    return #out > 0 and table.concat(out, "\n\n") or nil
end

-- An entry as the box's reader would have it (`read` in src/36-actions.lua).
local function as_typed(v, env)
    local about, title = type(v.about) == "table" and v.about or {}, M.cut(v.title, A.TITLE_MAX)
    if v.kind == "shopping" then return { kind = "shopping", title = title, items = v.lines or {} } end
    -- Two children: nobody can be the owner for both, so the text says whom it is about.
    local both = #about > 1 and "About " .. FH.shopping.names(names_of(about, env)) .. "." or ""
    if v.kind == "note" then
        return { kind = "note", title = title, note = below(v.details or "", both), person_id = #about == 1 and about[1] or nil, hint = C.secret(title .. " " .. (v.details or "")) and C.READ_BY_ALL or nil }
    end
    local read = { kind = v.kind, title = title, date = v.date, time = v.time, repeats = v.repeats, until_day = v.repeats and v.repeats_until or nil, skips = v.repeats and #P.days_off(v) == 0 and v.not_on or nil, note = v.details, bring = bring_of(v.bring) }
    if v.kind == "todo" then
        for _, id in ipairs(about) do if #C.all_mentioned(title, env.people) > 0 and contains(names_of(about, env), (H.person_in(env, id) or {}).short) and title:find((H.person_in(env, id) or {}).short, 1, true) then both = "" end end
        read.person_id, read.note = v.whose, below(v.details or "", both)
        return read
    end
    read.ends_on, read.time_to, read.location, read.event_kind = v.ends_on, v.time and v.time_to, v.location, v.event_kind
    -- (An event has no end without a beginning: "ends at 11:00" goes into its text.)
    if v.time_to and not v.time then read.note = below(P.until_text(v), v.details or "") end
    if v.all then read.with = FH.rules.ALL_OF_US return read end
    read.person_id = about[1]
    local with = names_of({ unpack(about, 2) }, env)
    for _, name in ipairs(names_of(v.with, env, about[1])) do if not contains(with, name) then with[#with + 1] = name end end
    read.with = #with > 0 and table.concat(with, ", ") or nil
    return read
end

-- The photos and the PDFs of an entry, { n, id, fresh, image }, as the ops of the box take the first and FH.memories the
-- second.
local function ids_of(files, want)
    local ids, fresh = {}, {}
    for _, f in ipairs(files or {}) do
        if want == nil or f.image == want then
            ids[#ids + 1] = f.id
            if f.fresh then fresh[#fresh + 1] = f.id end
        end
    end
    return ids, fresh
end

-- Puts the PDFs with an entry that was made just now, so that its undo takes them along.
local function with_pdfs(out, carrier, id, files, env)
    local ids, fresh = ids_of(files, false)
    if #ids == 0 then return out end
    local kind = A.stored_as(carrier)
    M.hold_again(env, kind, id, ids)
    for _, op in ipairs(ops_of(out.undo)) do
        if op.op == "remove" and op.id == id then op.op, op.id, op.kind, op.ids, op.fresh = "entry_unsave", nil, nil, { id }, fresh
        elseif op.op == "entry_unsave" and contains(op.ids, id) or op.op == "recipe_undo" and op.id == id then
            op.fresh = op.fresh or {}
            for _, one in ipairs(fresh) do table.insert(op.fresh, one) end
        end
    end
    return join(out, { message = #ids == 1 and "The PDF is kept with it." or "The PDFs are kept with it." })
end

-- Puts files with an entry that was there before.
local function with_files(out, carrier, id, files, env)
    local ids, fresh = ids_of(files)
    local undo = #ids > 0 and M.put_with(env, carrier, id, ids, fresh) or nil
    return undo and join(out, { undo = undo, message = #ids == 1 and (files[1].image and "The photo is kept with it." or "The PDF is kept with it.") or "The files are kept with it." }) or out
end

-- A block of days that comes again, "Monday to Friday, every other week": the first day of the one that has `day`.
local function block_of(item, day, env)
    if not (again(item) and item.first and item.last and item.last > item.first) then return nil end
    local m = A.entry("group", item.id, "event", env.tax).meta
    for i = 0, D.diff(item.first, item.last) do
        local first = D.add(day, -i)
        if D.next_round(m.date, m.repeats, first, nil, m.repeats_until) == first then return first end
    end
    return item.first
end

-- What takes several days in a row as it is by now, `item` with its first and its last one; nil for anything else. (One that
-- this save has cut already reaches from its first part to its last.)
function S.as_block(item, env)
    if item.carrier ~= "event" then return nil end
    local first, last, m = nil, nil, {}
    for i, id in ipairs({ item.id, unpack(env.cut and env.cut[item.id] or {}) }) do
        local fine, row = pcall(A.entry, "group", id, "event", env.tax)
        local from = fine and P.day_of(row.meta.date) or nil
        local to = from and P.day_of(row.meta.ends_on) or from
        if from and (i == 1 or (m.repeats or "") == "") then
            if not first or from < first then first = from end
            if not last or to > last then last = to end
            if i == 1 or not m.date then m = row.meta end
        end
    end
    if not first or last <= first then return nil end
    item = copy(item)
    item.date, item.first, item.last, item.repeats = first, first, last, (m.repeats or "") ~= "" and m.repeats or nil
    item.time, item.time_to = H.event_time(m), H.event_time({ time = m.time_to })
    return item
end

-- One day of something is off: a round of what repeats, a day of several, or all of it.
local function take_off(item, day, env)
    local key = item.carrier .. " " .. U.int(item.id) .. " " .. (day or "")
    env.taken_off = env.taken_off or {}
    if env.taken_off[key] then return {} end
    env.taken_off[key] = true
    local block = day and block_of(item, day, env)
    -- (An entry before this one may have made one of its own of that week.)
    local made = block and env.rounds and env.rounds[item.carrier .. " " .. U.int(item.id) .. " " .. block]
    local out
    -- (What is from 8 to 4 is so on each of its days, also on those behind this one.)
    local fine, row = pcall(A.entry, (A.stored_as(item.carrier)), made or item.id, item.carrier, env.tax)
    local from = fine and H.event_time(row.meta) or nil
    env.each_day = from and (H.event_time({ time = row.meta.time_to }) or "") > from or nil
    if made then out = A.OPS.skip({ rule = item.rule, id = made, date = day }, env)
    elseif block then out = A.OPS.block_day({ rule = item.rule, id = item.id, only = block, day = day, to = "skip" }, env)
    elseif day and (again(item) or item.only or item.last and item.first and item.last > item.first) then out = A.OPS.skip({ rule = item.rule, id = item.id, date = day }, env)
    else out = A.OPS.delete({ carrier = item.carrier, id = item.id, dated = item.carrier == "event" }, env) end
    env.each_day = nil
    return out
end

local function shift_words(items, env, dated)
    local out = {}
    for i, one in ipairs(items) do out[i] = A.brief(one.name) .. (one.time and " " .. one.time or "") .. ((dated or #items > 1) and ", " .. D.short(one.day, env.today) or "") end
    return table.concat(out, "; ")
end

local NEW = S.NEW
local function by_box(v, does, files, env)
    local out = nil
    if v.repeats and v.date and v.repeats_until and v.repeats_until < v.date then error({ user = "It would end before it begins. Check the days.", field = "repeats_until" }, 0) end
    local ids, fresh = ids_of(files, true)
    env.instead, env.one_more, env.ended = does.instead, does.one_more, does.ended
    -- (From 29 March to 9 April, but not on 5 April: that is two of them, each with its hours.)
    local off, first, others = P.days_off(v), nil, {}
    local parts = does.parts or #off > 0 and not v.repeats and P.stretches_of(v) or { false }
    if #parts == 0 then error({ user = "No day is left of it. Check the days.", field = "not_on" }, 0) end
    for i, part in ipairs(parts) do
        local read = as_typed(v, env)
        if part then read.date, read.ends_on = part.from, part.to ~= part.from and part.to or nil end
        if part and read.skips then
            local left = P.from_day(read.skips, part.from)
            read.skips = #left > 0 and left or nil
        end
        if i == 1 and does.instead then read.hint = "In place of " .. shift_words(does.instead, env) .. "." end
        local one = A.save(read, { touched = "kind", resource_ids = i == 1 and ids or nil, fresh = i == 1 and fresh or nil }, env, false)
        if i == 1 and read.saved_as then one = with_pdfs(one, v.kind, read.saved_as, files, env) end
        if i == 1 then first = read.saved_as else others[#others + 1] = read.saved_as end
        out = out and join(out, one) or one
    end
    if first and #others > 0 then A.cut_off(first, others, env) end
    if first and v.repeats then
        local item, from = { carrier = "event", rule = "event_date", id = first, name = v.title }, parts[1] and parts[1].from or v.date
        if #off > 0 then out = S.not_on(out, item, P.from_day(off, from), env) end
        -- (The days that were there before it are said on the page.)
        local said = out.message
        out = S.not_on(out, item, P.from_day(does.had or {}, from), env)
        out.message = said
    end
    env.instead, env.one_more, env.ended = nil, nil, nil
    -- (The shift that goes is about another entry, and its undo stands behind.)
    for _, item in ipairs(does.instead or {}) do
        local gone = take_off(item, item.day, env)
        if gone.undo then out.undo = A.undo_with(out.undo, ops_of(gone.undo), true) end
    end
    if v.kind == "shopping" then out.url = FH.shopping.PATH end
    out.made = first
    return out
end
NEW.event, NEW.todo, NEW.shopping, NEW.note = by_box, by_box, by_box, by_box

local function recipe_args(v, files, env)
    local form = N.recipe_form(v)
    local ids, fresh = ids_of(files, true)
    local function said(n) return n and U.int(n) or nil end
    return { name = form.name, ingredients = form.ingredients, how = form.how, link = form.link, servings = said(form.servings), prep_minutes = said(form.prep_minutes), cook_minutes = said(form.cook_minutes), meal = form.course,
        week = env.today, resource_ids = ids, fresh = fresh }
end
function NEW.recipe(v, _, files, env)
    local out = A.OPS.recipe_add(recipe_args(v, files, env), env)
    return with_pdfs(out, "recipe", env.written.id, files, env)
end

-- ---------------------------------------------------------------------------
-- What is there already: added to, changed, moved, called off
-- ---------------------------------------------------------------------------

local DO = S.DO

-- The parts of a series as they are by now, in their order: an entry of the same letter may have divided it just before.
local function parts_of(item, env)
    local kind = A.stored_as(item.carrier)
    local row = A.entry(kind, item.id, item.carrier, env.tax)
    local out = {}
    for _, one in ipairs({ row, unpack(A.later_parts(item.carrier, kind, row, "1900-01-01", env)) }) do
        local m = one.meta
        if m.status ~= "done" and (m.repeats or "") ~= "" then
            out[#out + 1] = { id = one.id, rule = item.rule, carrier = item.carrier, name = one.name, row = one, date = P.day_of(m.due) or P.day_of(m.date), time = H.event_time(m), repeats = m.repeats, until_day = P.day_of(m.repeats_until) }
        end
    end
    table.sort(out, function(a, b) return a.date < b.date end)
    return out
end

-- The one round of a series that an entry before this one has made: it is an entry of its own by now. So is the part that has
-- the day of a block of days that was cut before.
local function round_of(v, does, env)
    local item, key = does.item, does.only and does.item.carrier .. " " .. U.int(does.item.id) .. " " .. does.only or ""
    local made = env.rounds and env.rounds[key]
    if item.carrier == "event" and v.date and not v.old_date and env.cut and env.cut[made or item.id] then
        local fine, row = pcall(A.entry, "group", made or item.id, "event", env.tax)
        local part = A.part_on(fine and row or { id = made or item.id, meta = {} }, v.date, env)
        made = part and part.id or made
    end
    if not made and does.after then
        -- The series has changed before this one, and may be another entry by now.
        for _, part in ipairs(parts_of(item, env)) do
            if P.takes_place(part, does.only) then
                item = copy(item)
                item.id = part.id
            end
        end
    end
    if not made then return item, does.only, key end
    item = copy(item)
    item.id, item.repeats = made, nil
    return item, nil, key
end
local function went_to(out, item, only, key, env)
    local first = only and ops_of(out.undo)[1] or nil
    local id = first and first.op == "remove" and first.id or item.id
    if id ~= item.id then
        env.rounds = env.rounds or {}
        env.rounds[key] = id
    end
    return id
end

local TEXTS = { "time", "time_to", "ends_on", "location", "details", "bring" }
local function add(item, only, f, env)
    local any = false
    for _, name in ipairs(TEXTS) do any = any or f[name] ~= nil end
    if not any then return nil end
    return A.OPS.entry_add({ carrier = item.carrier, id = item.id, only = only, time = f.time, time_to = f.time_to, ends_on = f.ends_on, location = f.location, text = f.details, bring = bring_of(f.bring) }, env)
end
local function has(fields) return next(fields or {}) ~= nil end

-- The days on which a series does not take place, as if each had been called off by hand.
local function not_on(out, item, days, env)
    if #(days or {}) == 0 then return out end
    local kind, left = A.stored_as(item.carrier), {}
    -- (Days of one block, "from 1 to 12 February", or of a week that comes again.)
    if S.as_block(item, env) then return join(out, { undo = DO.off({}, { item = item, days = days }, nil, env).undo, message = "Not " .. P.days_text(days) .. "." }) end
    if (A.entry(kind, item.id, item.carrier, env.tax).meta.repeats or "") == "" then return out end
    for _, day in ipairs(days) do
        local row = A.entry(kind, item.id, item.carrier, env.tax)
        local first = kind == "note" and FH.rules.todo_series(row.meta) or row.meta.date
        if day >= env.today and D.parse(first) and D.next_round(first, row.meta.repeats, day, row.meta.skips, row.meta.repeats_until) == day then
            left[#left + 1] = D.day_month(day)
            out = join(out, { undo = A.OPS.skip({ rule = item.rule, id = item.id, date = day }, env).undo })
        end
    end
    return #left > 0 and join(out, { message = "Not on " .. FH.shopping.names(left) .. "." }) or out
end

-- The same for whom else it is, each in its own way.
local function for_others(v, does, out, env)
    local same = {}
    for _, one in ipairs(does.also or {}) do
        local more, its = DO[one.what](v, one, nil, env), one.item or {}
        -- (What is said of each of many dates is said once.)
        if (more.message or "") ~= "" and tostring(out.message):find(more.message, 1, true) then
            local p = its.owner_id ~= (does.item or {}).owner_id and FH.hub.person_in(env, its.owner_id) or nil
            local of = p and p.short or not again(its) and its.date and D.short(one.to or its.date, env.today) or nil
            more.message = nil
            if of and not contains(same, of) then same[#same + 1] = of end
        end
        out = join(out, more)
    end
    if #same > 0 then out.message = out.message .. " The same for " .. FH.shopping.names(same) .. "." end
    -- (Last, or what is new of the other child's would go to the first part of what is left of it.)
    if does.off then out = join(out, DO.off(v, does.off, nil, env)) end
    if does.more then out = join(out, S.more_dates(does, env)) end
    return out
end

-- The dates of a course that the letter has and the hub does not, as one more of what is there: `does.more` is
-- { days = { ... } }, or { from, repeats } for what goes on every week.
function S.more_dates(does, env)
    local item, more, ops, words, url = does.item, does.more, {}, {}, nil
    local kind = A.stored_as(item.carrier)
    local row = A.entry(kind, item.id, item.carrier, env.tax)
    local function one(day, repeats, last)
        local meta = {}
        for k, value in pairs(row.meta) do meta[k] = value end
        for _, k in ipairs({ "ends_on", "skipped", "series", "round_of", "round", "skips", "called_off" }) do meta[k] = nil end
        meta.date, meta.repeats = day, repeats
        if repeats then meta.repeats_until = last end
        local made = A.copy_of(kind, row, meta, row.ownerId, env)
        ops[#ops + 1] = { op = "remove", carrier = item.carrier, id = made.id }
        url = url or FH.core.entity_url(kind, U.int(made.id))
        words[#words + 1] = repeats and FH.hub.repeats_label(repeats, day) .. " from " .. D.short(day, env.today) .. " on" or D.short(day, env.today)
    end
    for _, day in ipairs(more.days or {}) do one(day) end
    if more.from then one(more.from, more.repeats) end
    for _, one_day in ipairs(more.series or {}) do one(one_day.from, one_day.repeats, more.last) end
    return { message = "Added: " .. A.brief(item.name) .. " " .. (#words > 6 and #words .. " times from " .. words[1] .. " to " .. words[#words] or FH.shopping.names(words)) .. ".", undo = { op = "undo_all", ops = ops }, url = url }
end

function DO.add(v, does, files, env)
    local item, only, key = round_of(v, does, env)
    local f = does.fields or {}
    local out = add(item, only, f, env) or {}
    if f.repeats_until then out = join(out, A.OPS.move({ rule = item.rule, id = item.id, span = "every", repeats_until = f.repeats_until }, env)) end
    local at = went_to(out, item, only, key, env)
    out = not_on(out, item, f.not_on, env)
    return for_others(v, does, with_files(out, item.carrier, at, files, env), env)
end

-- What an entry before this one has changed in the same way already is no reason to refuse all of them.
local function unless_done(fn, ...)
    local fine, out = pcall(fn, ...)
    if not fine and (type(out) ~= "table" or not tostring(out.user):find("^Nothing to change yet")) then error(out, 0) end
    return fine and out or {}
end

-- Another time, place or day. Of one round only that one changes, and what else the letter says stands with it.
function DO.change(v, does, files, env)
    local item, only, key = round_of(v, does, env)
    local set, f, at = does.set or {}, does.fields or {}, nil
    local args = { rule = item.rule, id = item.id, date = does.to, time = set.time, time_to = set.time_to, end_said = set.time_to and true or nil, person_id = set.person }
    local out
    if only then
        args.only, args.span, args.time, args.time_to = only, "once", set.time or f.time, set.time_to or f.time_to
        out = unless_done(A.this_time, args, { place = set.location or f.location, text = A.in_full({ note = f.details, bring = bring_of(f.bring) }) }, env)
        at = went_to(out, item, only, key, env)
        out = not_on(out, item, f.not_on, env)
    else
        args.location, args.ends_on, args.exact, args.span = set.location, set.ends_on or does.ends_on, does.ends_on ~= nil or nil, (again(item) or set.repeats) and "every" or nil
        args.repeats, args.repeats_until = set.repeats, set.repeats_until or f.repeats_until
        out = unless_done(A.OPS.move, args, env)
        if args.ends_on and not again(item) then
            env.ends_by_now = env.ends_by_now or {}
            env.ends_by_now[item.id] = args.ends_on
        end
        out = not_on(join(out, add(item, nil, f, env)), item, f.not_on, env)
    end
    at = at or went_to(out, item, only, key, env)
    return for_others(v, does, with_files(out, item.carrier, at, files, env), env)
end
DO.move = DO.change

-- Its other weekdays, with which the same is done.
local function each_other(does)
    local out = {}
    for i, one in ipairs(does.also or {}) do
        out[i] = copy(one)
        out[i].among = true
    end
    return out
end

-- Sets the days on which a series does not take place: those that it has, but for the ones that `drop` says.
local function not_on_days(part, days, drop, env)
    local kind, left = A.stored_as(part.carrier), {}
    local row = A.entry(kind, part.id, part.carrier, env.tax)
    for iso in tostring(days or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do if not drop(iso) then left[#left + 1] = iso end end
    left = #left > 0 and table.concat(left, ", ") or nil
    return (row.meta.skips or "") ~= (left or "") and { undo = A.set_meta(kind, row, { skips = left or A.NONE }) } or nil
end

-- Who has the turn when all is as before again, as if nothing had been between.
local function same_turns(part, day, env)
    local old, kind = part.row.meta, A.stored_as(part.carrier)
    local row = A.entry(kind, part.id, part.carrier, env.tax)
    if part.carrier == "event" then
        local with = select(2, FH.rules.goes_along(old, day))
        return with and with ~= row.meta.with and { undo = A.set_meta(kind, row, { with = with }) } or nil
    end
    local who, with = FH.rules.turn(old.with, A.person_id_of(old.usually, env) or part.row.ownerId, env.people, FH.rules.turns_between(old, FH.rules.todo_series(old), old.due, day))
    if not who or who == row.ownerId and with == row.meta.with then return nil end
    local undo = A.set_meta(kind, row, { with = with })
    if who ~= row.ownerId then
        undo.owner_id, undo.owner_now = row.ownerId or 0, who
        A.write(kind, row, { owner_id = who })
    end
    return { undo = undo }
end

-- One part of a series, from `one.from` on. With `does.back` it is as before behind the last day, and then the part has
-- become up to three entries. Returns what was done and the entry that is the changed one.
local function change_part(one, does, stop, env)
    local part, set, event = one.item, one.set or does.set or {}, one.item.carrier == "event"
    local old, repeats, back, last = part.row.meta, one.same and part.repeats or does.repeats, nil, nil
    if does.back then
        local after = D.add(does.on, 1)
        back, last = D.next_round(part.date, part.repeats, after, old.skips, old.repeats_until), D.next_round(one.from, repeats, after, nil, old.repeats_until)
        if not last then back = nil end
    end
    local function move(args)
        args.end_said = args.time_to and true or nil
        args.rule, args.id, args.span, args.split, args.alone, args.among = part.rule, part.id, "every", true, not stop, does.also ~= nil or does.among
        if not event then args.location = nil end
        return A.OPS.move(args, env)
    end
    -- (What had its own hour or place for one day keeps it, also where that is the one of these weeks.)
    local apart = { time = {}, location = {} }
    for _, single in ipairs(back and A.stand_ins(part.carrier, A.stored_as(part.carrier), part.row, env) or {}) do
        for name, ids in pairs(apart) do if (single.meta[name] or "") ~= (old[name] or "") then ids[single.id] = true end end
    end
    local other = repeats ~= part.repeats
    -- "From 16 February on", and that day was changed by itself: the series goes on behind it, and what of that day is as it
    -- was before is as the others.
    local first_ones, days = {}, {}
    for _, single in ipairs(one.same and not other and A.stand_ins(part.carrier, A.stored_as(part.carrier), part.row, env) or {}) do
        local meta, changes = single.meta, {}
        local round = tostring(meta.round or meta[event and "date" or "due"])
        if D.parse(does.since) and round >= does.since and round < one.first then
            local to = does.first_set or set
            if to.time and (meta.time or "") == (old.time or "") then changes.time, changes.time_to = to.time, to.time_to or old.time_to and H.shifted(old.time_to, old.time, to.time) or nil end
            if event and to.location and (meta.location or "") == (old.location or "") then changes.location = to.location end
            if next(changes) then
                first_ones[#first_ones + 1] = A.set_meta(A.stored_as(part.carrier), single, changes)
                days[#days + 1] = D.short(meta[event and "date" or "due"], env.today)
            end
        end
    end
    env.on = back and does.on or nil
    local last_day = does.length and not one.same and (does.length > 0 and D.add(one.from, does.length) or "") or nil
    local out, at = move({ only = one.first, date = one.from, ends_on = last_day, exact = last_day ~= nil or nil, repeats = other and repeats or nil, repeats_until = stop, time = set.time, time_to = set.time_to, location = set.location }), part
    env.on = nil
    if out.message == "" then out.message = nil end
    -- ("every week. Next: Mon 8 Feb. Judo: moved to Sat 6 Feb": the day that counts is the one it moves to.)
    local name = A.brief(part.name) .. ": "
    if other and out.message then
        local rhythm, rest = out.message:match("^(.-)%. Next: [^%.]+%. (.+)$")
        if not rhythm then rhythm, rest = out.message:match("^(.-)%. (.+)$") end
        if rest and rhythm:sub(1, #name) == name and rest:sub(1, #name) == name then out.message = rhythm .. ", " .. rest:sub(#name + 1) end
    end
    if #first_ones > 0 then
        out.undo = A.undo_with(out.undo, first_ones, true)
        out.message = FH.util.trim((out.message or "") .. " " .. FH.shopping.names(days) .. " as well.")
    end
    if back then
        out = join(out, not_on_days(part, A.entry(A.stored_as(part.carrier), part.id, part.carrier, env.tax).meta.skips, function(iso) return iso > does.on end, env))
        env.apart = apart
        local then_on = move({ only = last, date = back, repeats = other and part.repeats or nil, time = old.time or "", time_to = old.time_to or "", location = old.location or "" })
        env.apart = nil
        -- What it is meanwhile is an entry of its own by now.
        local made = ops_of(then_on.undo)[1]
        if made and made.op == "remove" then
            at = copy(part)
            at.id = made.id
        end
        out = join(join(out, { undo = then_on.undo }), same_turns(part, back, env))
        out = join(out, not_on_days(part, old.skips, function(iso) return iso < back end, env))
        out.offer, out.url = nil, url_of(A.stored_as(part.carrier), at.id)
    end
    return out, at
end

-- From one day on, or with `on` until another, and with `back` as before after that. A series that was changed before has
-- several parts: each of them that lies in that time changes, and the others stay as they are.
function DO.series(v, does, files, env)
    if does.on and does.on < does.from then error({ user = "It would end before it begins. Check the days.", field = "repeats_until" }, 0) end
    local parts = parts_of(does.item, env)
    local list, out, at = P.changed(parts, does, env.today), nil, nil
    if #list == 0 then error({ user = "It does not take place in that time any more. Check the days.", field = "date" }, 0) end
    -- It ends on that day: what comes after it goes.
    local ends = does.on and not does.back and does.on or nil
    local last = parts[#parts]
    for _, part in ipairs(ends and parts or {}) do if part.date <= ends then last = part end end
    local after = does.back and P.next_of({ parts = parts }, D.add(does.on, 1)) or nil
    for i, one in ipairs(list) do
        local done, now = change_part(one, does, one.item.id == last.id and ends or nil, env)
        done = not_on(join(done, add(now, nil, one.fields, env)), now, v.not_on, env)
        at = at or now
        out = i == 1 and done or join(out, { undo = done.undo, drop = done.drop })
    end
    if ends and list[#list].item.id ~= last.id then out = join(out, A.OPS.move({ rule = last.rule, id = last.id, span = "every", repeats_until = ends, split = true, among = does.also ~= nil or does.among }, env)) end
    local since = "from " .. D.short(does.from, env.today)
    if not tostring(out.message):find(since, 1, true) then out.message = since:gsub("^f", "F") .. " on: " .. FH.util.trim(out.message or "") end
    if after then out.message = out.message .. " From " .. D.short(after, env.today) .. " on it is as before." end
    out = with_files(out, does.item.carrier, at.id, files, env)
    -- (And its other weekdays.)
    local same = {}
    local function begins(one) return D.short(one.from or one.item.date, env.today) end
    local function plain(said, one) return (tostring(said):gsub(begins(one), "")) end
    for _, one in ipairs(each_other(does)) do
        local more, its = DO[one.what](v, one, nil, env), one.item
        -- (What is said of each of its days is said once.)
        if plain(more.message, one) == plain(out.said or out.message, does) then
            local p = its.owner_id ~= does.item.owner_id and H.person_in(env, its.owner_id)
            local as = p and "for " .. p.short or "on " .. begins(one):match("^%a+")
            more.message = nil
            if not contains(same, as) and as ~= "on " .. D.short(does.from, env.today):match("^%a+") then same[#same + 1] = as end
        end
        out.said = out.said or out.message
        out = join(out, more)
    end
    out.said = nil
    if does.more then out = join(out, S.more_dates({ item = at, more = does.more }, env)) end
    if #same > 0 then
        local text = same[1]
        for i = 2, #same do text = text .. (i == #same and " and " or ", ") .. (same[i]:match("^%a+") == same[i - 1]:match("^%a+") and same[i]:match(" (.*)$") or same[i]) end
        out.message = out.message .. " The same " .. text .. "."
    end
    return out
end
-- "No holiday care from Wednesday 10 February on", and it is from Monday to Friday: of that week only the days before are left.
-- The undo of it, nil when it ends with a whole week.
local function rest_of_week(item, on, env)
    local meta, undo = item.carrier == "event" and A.entry("group", item.id, "event", env.tax).meta or {}, nil
    local length = D.parse(meta.date) and D.parse(meta.ends_on) and D.diff(meta.date, meta.ends_on) or 0
    for i = 0, length - 1 do
        local first = D.add(on, -i)
        if first >= meta.date and D.next_round(meta.date, meta.repeats, first, meta.skips, meta.repeats_until) == first then
            for day = i + 1, length do
                local one = A.OPS.block_day({ rule = item.rule, id = item.id, only = first, day = D.add(first, day), to = "skip" }, env)
                undo = undo and A.undo_with(undo, ops_of(one.undo)) or one.undo
            end
            break
        end
    end
    return undo
end

function DO.ends(v, does, files, env)
    local item, parts, out, begins = does.item, parts_of(does.item, env), nil, nil
    for _, one in ipairs(parts) do if one.id == item.id then begins = one.date end end
    if begins and begins > does.on then
        -- What ends before it has begun does not take place: all of it, or what was to be from some day on.
        for _, one in ipairs(parts) do
            if one.date > does.on then
                local gone = A.OPS.delete({ carrier = item.carrier, id = one.id, part = #parts > 1 or nil, dated = item.carrier == "event", among = does.also ~= nil or does.among }, env)
                -- (Two jobs of one name are said to be gone once.)
                if out and gone.message == out.message then gone.message = "" end
                out = out and join(out, gone) or gone
            end
        end
        for _, one in ipairs(each_other(does)) do out = join(out, DO.ends(v, one, nil, env)) end
        return out
    end
    local cut = rest_of_week(item, does.on, env)
    local off = does.off and DO.off(v, does.off, nil, env) or nil
    -- (`split`: the one that has this day may end then as it is, and only those after it go.)
    out = A.OPS.move({ rule = item.rule, id = item.id, span = "every", repeats_until = does.on, split = true, among = does.also ~= nil or does.among }, env)
    if out.message == "" then out.message = A.brief(item.name) .. ": until " .. D.short(does.on, env.today) .. "." end
    if off then out = join(off, out) end
    if cut then out = join({ undo = cut }, out) end
    out = join(out, add(item, nil, does.fields, env))
    out = with_files(out, item.carrier, item.id, files, env)
    for _, one in ipairs(each_other(does)) do out = join(out, DO.ends(v, one, nil, env)) end
    return out
end

-- The days on which one entry is called off; none when it goes as a whole.
local function days_off(v, does, env)
    local item, last = does.item, does.item.last or does.item.first
    local several = item.first and last and last > item.first
    -- (`only` is the round, and of a block that is its first day.)
    local from = not several and does.only or does.date
    local to, all = does.to or from, {}
    if does.days then return does.days end
    if again(item) and from and not several then
        local row = A.entry((A.stored_as(item.carrier)), item.id, item.carrier, env.tax)
        all[1] = from
        for _, iso in ipairs(to > from and D.occurrences(from, item.repeats, D.add(from, 1), D.add(to, 1), row.meta.skips, row.meta.repeats_until) or {}) do all[#all + 1] = iso end
    elseif several and (does.to or v.shift or R.shift_of(item.name, nil, env.people) or from > item.first) and (from > item.first or to < last) then
        for i = 0, D.diff(from, to < last and to or last) do all[#all + 1] = D.add(from, i) end
    end
    return all
end

-- Called off, on one day or on all from one to another, and whatever else of that name is off with it.
function DO.off(v, does, _, env)
    local todo, out, offers = {}, nil, {}
    for _, one in ipairs({ does, unpack(does.also or {}) }) do
        local days, item = days_off(v, one, env), one.days and #one.days > 0 and S.as_block(one.item, env) or one.item
        -- (The same letter ends it before that day.)
        local ended = env.ends_by_now and env.ends_by_now[item.id]
        local over = false
        if ended and #days > 0 then
            local left = {}
            for _, day in ipairs(days) do if day <= ended then left[#left + 1] = day end end
            over, days = #left == 0, left
        end
        local cut, length = env.cut and env.cut[item.id], item.first and item.last and D.diff(item.first, item.last) + 1 or 1
        -- All of a block of days: of one that comes again only this time, and where it was cut before, each of its parts.
        if #days == 0 and not over and length > 1 and (cut or again(item)) then for i = 1, length do days[i] = D.add(item.first, i - 1) end end
        local weeks = {}
        for _, day in ipairs(length > 1 and not cut and again(item) and days or {}) do
            local first = block_of(item, day, env)
            weeks[first] = (weeks[first] or 0) + 1
            if weeks[first] == length then todo[#todo + 1] = { day = first, run = function() return A.OPS.skip({ rule = item.rule, id = item.id, date = first }, env) end } end
        end
        for _, day in ipairs(days) do
            if (weeks[block_of(item, day, env) or ""] or 0) < length then todo[#todo + 1] = { day = day, run = function() return take_off(item, day, env) end } end
        end
        if over then todo[#todo + 1] = { day = item.date, run = function() return { message = A.brief(item.name) .. ": it ends before that day." } end }
        elseif #days == 0 then todo[#todo + 1] = { day = item.date, run = function() return take_off(item, nil, env) end } end
    end
    table.sort(todo, function(a, b) return tostring(a.day) < tostring(b.day) end)
    for _, one in ipairs(todo) do
        local done = one.run()
        -- The bag of each of these days is a button of its own.
        for _, button in ipairs(#todo > 1 and S.buttons(done.offer) or {}) do
            button.label = button.label .. (one.day and ", " .. D.short(one.day, env.today) or "")
            offers[#offers + 1] = button
        end
        out = out and join(out, done) or done
    end
    if #offers > 0 then out.offer = { choices = offers } end
    return out
end

for name, fn in pairs({ quoted = quoted, url_of = url_of, ops_of = ops_of, join = join, below = below, has = has, as_typed = as_typed, ids_of = ids_of, with_pdfs = with_pdfs, with_files = with_files, take_off = take_off, not_on = not_on, shift_words = shift_words, recipe_args = recipe_args }) do
    S[name] = fn
end
