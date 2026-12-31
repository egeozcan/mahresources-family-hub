-- Save for what an AI has read: every ticked entry of a reading in one transaction, with one Undo that stands as long as
-- the reading does.
--
--   op read_save { id, check, photos, fresh, smaller }   `check` writes nothing: { open, keep, category }
--                { ..., only = n }                       one that was left out, later; { ..., only = n, also = i } an offer beside it
--   op read_undo { id, only, also, anyway }              src/63-read-undo.lua
--
-- A reading that is saved has `saved`, in the order of the letter:
--   { n, title, url, text, notes, offers = { { label, op, text, taken } }, files = { ["1"] = id }, at = { carrier, id }, steps }
-- `put` has the files that were uploaded for it, as the hub left them last: { ["id"] = as in `was` }.
-- `n` is 0 for what was asked above the entries. `steps` is what Undo needs: { at, offer, ops, was }, `ops` in the order in
-- which they run, and `was` what each entry it made was saved as. What an Undo had to keep back stands in `stays`, a list
-- of { title, step }, until the next Save, and `back_as` has the new ids of what was deleted and is back.

local S, R, N = FH.read.saving, FH.read, FH.readings
local A, U, H = FH.actions, FH.ui, FH.hub
local contains, copy = FH.util.contains, FH.util.copy
local quoted, ops_of, join = S.quoted, S.ops_of, S.join

-- ---------------------------------------------------------------------------
-- What an entry was saved as
-- ---------------------------------------------------------------------------

-- An entry as it is by now, for as long as this transaction knows it; nil when it is gone.
local function now_of(kind, id)
    local found = A.must(mah.db.mrql_query("type = " .. kind .. " AND id = " .. U.int(id), { limit = 1, scope = "global" }))
    return A.by_now(kind, found.items or {}, function(row) return row.id == id end)[1]
end
local function groups_of(id)
    local out = {}
    for i, g in ipairs((mah.db.get_resource(id) or {}).groups or {}) do out[i] = g.id end
    return out
end
local function snapshot(kind, id)
    local row = now_of(kind, id)
    return row and { groups = row and kind == "resource" and groups_of(id) or nil, kind = kind, id = id, name = row.name, description = row.description or "", meta = row.meta or {}, owner_id = row.ownerId or 0, category = row.resourceCategoryId } or nil
end

-- What an undo op takes away, { { kind, id } }, or puts back, as the third.
local function about(op)
    if op.op == "remove" then return { { (A.stored_as(op.carrier)), op.id } }
    elseif op.op == "entry_unsave" then
        local out = {}
        for i, id in ipairs(op.ids or {}) do out[i] = { (A.stored_as(op.carrier)), id } end
        return out
    elseif op.op == "recipe_undo" then return { { "note", op.id } }
    elseif op.op == "read_unmake" then return { { "group", op.id } }
    elseif op.op == "file_back" and op.fresh then return { { "resource", op.id } } end
    return {}
end

-- The files that were uploaded for a step, and would go again with it.
local function fresh_of(step)
    local out = {}
    for _, op in ipairs(step.ops or {}) do
        for _, id in ipairs(op.op == "file_back" and op.fresh and { op.id } or A.resource_ids(op.fresh)) do out[#out + 1] = id end
    end
    return out
end

local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, x in pairs(a) do if not same(x, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

-- Whether an entry or a file is as it was then.
local function as_it_was(row, was)
    return row.name == was.name and (row.description or "") == was.description and (row.ownerId or 0) == was.owner_id and row.resourceCategoryId == was.category and same(row.meta or {}, was.meta or {})
end

-- The files that were uploaded for a reading and are the family's by now: somebody has changed one, or has kept it when its
-- entry was deleted, or has said who is in it. { [id] = true }
local function touched(reading, env)
    local out = {}
    for id, was in pairs(reading.put or {}) do
        local n = tonumber(id)
        local row = now_of("resource", n)
        if row and not as_it_was(row, was) then out[n] = true end
        for _, group in ipairs(row and groups_of(n) or {}) do
            if H.person_in(env, group) and not contains(was.groups or {}, group) then out[n] = true end
        end
    end
    return out
end

-- What the hub does to a file itself, as with a receipt that is added later, is no change of anybody's: `before` is what
-- `touched` said when it began.
local function put_again(reading, before)
    for id in pairs(reading.put or {}) do
        local n = tonumber(id)
        if not before[n] then reading.put[id] = snapshot("resource", n) or reading.put[id] end
    end
end

local function step_of(out, reading)
    local step = { at = (reading.steps or 0) + 1, ops = ops_of(out.undo), was = {} }
    reading.steps, reading.put = step.at, reading.put or {}
    for _, op in ipairs(step.ops) do
        for _, one in ipairs(about(op)) do step.was[#step.was + 1] = snapshot(one[1], one[2]) end
    end
    for _, id in ipairs(fresh_of(step)) do reading.put[U.int(id)] = snapshot("resource", id) end
    return step
end

-- Every button by itself: { label, op, text }.
local function buttons(offer, out)
    out = out or {}
    if type(offer) ~= "table" then return out end
    if type(offer.op) == "table" and type(offer.op.op) == "string" and A.OPS[offer.op.op] and offer.label then out[#out + 1] = { label = offer.label, op = offer.op, text = offer.text } end
    for _, one in ipairs(offer.choices or {}) do buttons(one, out) end
    return out
end

-- ---------------------------------------------------------------------------
-- The op
-- ---------------------------------------------------------------------------

local function reading_of(args, env)
    return N.get(env, args.id) or error({ user = "This reading is no longer kept. Read it once more.", none = true }, 0)
end

-- The reading as if she had just ticked entry `n`, which was left out when the others were saved.
local function ticked(reading, n)
    local out, side = copy(reading), copy(reading.side)
    side.entries = copy(side.entries)
    local mine = copy(side.entries[tostring(n)] or {})
    mine.on, mine.answers = true, copy(mine.answers or {})
    for key, value in pairs(mine.answers) do if value == "out" then mine.answers[key] = nil end end
    side.entries[tostring(n)] = mine
    out.side = side
    return out
end

local function line_of(reading, n)
    for i, one in ipairs(reading.saved or {}) do if one.n == n then return one, i end end
    return nil
end

-- The files that are in the library already: those of a reading from there, those kept with an earlier entry, and those of
-- the first part of a long letter.
local function kept_before(reading, env)
    local out, first = {}, reading.rest_of and N.get(env, reading.rest_of) or nil
    for _, from in ipairs({ first or false, reading }) do
        for _, one in ipairs(from and from.saved or {}) do
            for n, id in pairs(one.files or {}) do
                local mine, theirs = reading.files[tonumber(n)], from.files[tonumber(n)]
                if mine and theirs and mine.name == theirs.name and now_of("resource", id) then out[tonumber(n)] = { id = id, here = from == reading, by = from == reading and one.n or nil } end
            end
        end
    end
    return out
end

-- What is new comes first: another entry may be about what this letter begins. Then what is called off, so that what is said of
-- another day of that week goes to the part that has it. What is about single rounds of a series is saved
-- before the series itself changes: afterwards they may not be among its days (`after`: they are, and are to be as the others
-- by then). Of two changes the one that begins first comes
-- first: "from 22 February in hall 2" leaves "in April in hall 3" alone. Of two from one day the one that is for a while is
-- the second. A camp gets its last day before one of its days
-- is off: afterwards it is two. Else as the letter has it.
local function in_order(todo)
    local at = {}
    local first = { new = 0, off = 2, series = 4 }
    for i, one in ipairs(todo) do
        local does = one.does
        local ends, from = false, does.what == "series" and does.from or nil
        for _, d in ipairs(does.what == "change" and does.also or {}) do if d.what == "series" and not (from and from <= d.from) then from = d.from end end
        for _, d in ipairs({ does, unpack(does.also or {}) }) do if d.item and not d.item.repeats and not d.only and ((d.set or {}).ends_on or (d.fields or {}).ends_on or d.what == "move" and d.ends_on) then ends = true end end
        at[one] = { does.after and 5 or ends and 1 or from and 4 or first[does.what] or 3, from or "", from and does.on and 1 or 0, i }
    end
    table.sort(todo, function(a, b)
        for i, x in ipairs(at[a]) do if x ~= at[b][i] then return x < at[b][i] end end
        return false
    end)
    return todo
end

-- Everything there is to know before the first write: { view, open, todo = the entries, files = for each file its entry }.
local function look(reading, only, env)
    local seen = only and ticked(reading, only) or reading
    local view = R.view(seen, env)
    local out = { view = view, open = {}, todo = {}, files = {}, before = kept_before(reading, env) }
    for _, note in ipairs(only and {} or view.top) do if note.question then out.open[#out.open + 1] = { key = note.key } end end
    for _, one in ipairs(view.entries) do
        local n = one.entry.n
        if only and n ~= only then one.ticked = false else
            if one.open then out.open[#out.open + 1] = { n = n, key = one.open } end
            if one.ticked and (S.DO[one.does.what] or one.does.what == "new") then out.todo[#out.todo + 1] = one end
        end
    end
    out.todo = in_order(out.todo)
    for _, f in ipairs(R.files_to(seen, view)) do
        local before = out.before[f.n]
        -- (What stands with another entry of this letter is there for good, but for a paper, which is the file.)
        if f.to and not (before and before.here and not f.paper) then
            f.resource = f.resource or before and before.id or nil
            out.files[#out.files + 1] = f
        end
    end
    return out
end

-- Runs `fn` for an entry. What it refuses says which entry it was, and which field.
local FIELD = { name = "title", meal = "course", ingredients = "lines", link = "website", how = "steps" }
local function for_entry(v, fn)
    local fine, out = pcall(fn)
    if fine then return out end
    if type(out) ~= "table" or not out.user then error(out, 0) end
    local name = FIELD[out.field] or out.field or ""
    if v.kind == "recipe" and tostring(out.user):find("^There is a recipe called") then name = "title" end
    error({ user = quoted(v.title) .. ": " .. out.user, field = U.int(v.n) .. "." .. ((R.KIND[v.kind].field[name] or name == "file") and name or ""), url = out.url }, 0)
end

-- The files that go with an entry, { n, id, fresh, image }, and the notes about those that did not come along.
local function files_for(v, seen, args, env)
    local files, notes, missing = {}, {}, 0
    local photos, fresh, smaller = type(args.photos) == "table" and args.photos or {}, A.resource_ids(args.fresh), type(args.smaller) == "table" and args.smaller or {}
    for _, f in ipairs(seen.files) do
        if f.to == v.n then
            local id = f.resource or U.positive_int(photos[tostring(f.n)])
            if id then
                local row = A.entry("resource", id, nil, env.tax)
                files[#files + 1] = { n = f.n, id = row.id, fresh = not f.resource and contains(fresh, row.id) or false, image = tostring(row.contentType):find("^image/") ~= nil }
                if contains(smaller, f.n) then notes[#notes + 1] = "Saved as a smaller copy. The photo itself is on the device it was taken with." end
            else missing = missing + 1 end
        end
    end
    if missing > 0 and not (R.PAPERS[v.kind] and v.kind ~= "contract" and #files == 0) then
        notes[#notes + 1] = missing == 1 and "Its photo was not found on this device, so it is saved without it." or "Not all of its photos were found on this device, so it is saved without them."
    end
    return files, notes
end

-- What keeps files as an event does, and can take one over from another entry of the letter.
local HOLDS = { event = true, todo = true, recipe = true }

local function save_entry(one, reading, seen, args, env)
    local v, does = one.entry, one.does
    return for_entry(v, function()
        local files, notes = files_for(v, seen, args, env)
        local out = does.what == "new" and S.NEW[v.kind](v, does, files, env) or S.DO[does.what](v, does, files, env)
        if one.also then
            local more = S.as_typed({ kind = "todo", title = one.also.title, date = one.also.date }, env)
            local child = type(one.also.about) == "table" and H.person_in(env, one.also.about[1])
            if child and child.role == "child" then more.title = more.title .. " for " .. child.short end
            local also = A.save(more, { touched = "kind" }, env, false)
            out.undo = A.undo_with(out.undo, ops_of(also.undo), true)
            out.message = out.message .. " " .. also.message
        end
        for _, text in ipairs(notes) do
            out.notes = out.notes or {}
            table.insert(out.notes, text)
        end
        local gone = false
        for _, op in ipairs(ops_of(out.undo)) do if does.item and op.op == "recreate" and op.was == does.item.id then gone = true end end
        local line = { n = v.n, title = does.item and does.item.name or does.what == "fill" and does.name or v.title, url = out.url or does.item and not gone and does.item.url or nil, text = out.message, notes = out.notes, offers = buttons(out.offer), steps = { step_of(out, reading) } }
        for _, f in ipairs(files) do
            line.files = line.files or {}
            line.files[tostring(f.n)] = f.id
        end
        local made = does.what == "new" and (out.made and { id = out.made } or line.steps[1].was[1]) or nil
        if HOLDS[v.kind] and not gone then line.at = made and { v.kind, made.id } or does.item and { does.item.carrier, does.item.id } or nil end
        return { line = line, drop = out.drop }
    end)
end

-- "Take them off": the shifts that are on his calendar and not on the roster any more.
local function save_top(view, reading, env)
    for _, note in ipairs(view.top) do
        for _, c in ipairs(note.choices or {}) do
            if note.answer == c.value and c.does and c.does.what == "off_all" then
                local out = {}
                for _, item in ipairs(c.does.items) do join(out, S.take_off(item, item.day, env)) end
                if out.undo then
                    return { n = 0, title = #c.does.items == 1 and c.does.items[1].name or U.int(#c.does.items) .. " shifts", text = "Not on the roster, and taken off: " .. S.shift_words(c.does.items, env, true) .. ".", offers = {}, steps = { step_of(out, reading) } }
                end
            end
        end
    end
    return nil
end

local function also(reading, line, i, env)
    local offer = line.offers and line.offers[i]
    if not offer or offer.taken then A.fail("That was done already. Reload the page.") end
    local before = touched(reading, env)
    local out = A.OPS[offer.op.op](copy(offer.op), env)
    local step = step_of(out, reading)
    put_again(reading, before)
    step.offer = i
    line.steps[#line.steps + 1] = step
    offer.taken = true
    for _, more in ipairs(buttons(out.offer)) do line.offers[#line.offers + 1] = more end
    N.save(env, reading)
    return { message = out.message, url = out.url, goto_url = out.goto_url, drop = out.drop, undo = #step.ops > 0 and { op = "read_undo", id = reading.id, only = line.n, also = i } or nil }
end

-- Whether it is a paper whose file is still to be uploaded.
local function waits_for_file(v, files)
    for _, f in ipairs(files) do if f.to == v.n and f.paper and not f.resource then return true end end
    return false
end

-- A series that this letter has begun has its id by now.
local function begun_by_now(does, made)
    local id = does.item and made[U.int(does.item.id)]
    if id then does.item.id, does.item.url = id, FH.core.entity_url("group", U.int(id)) end
    for _, one in ipairs(does.also or {}) do begun_by_now(one, made) end
    if does.off then begun_by_now(does.off, made) end
end

-- Writes every entry. Returns the files that go, how many entries there were, and the line of the last one.
local function write_all(args, env)
    local reading, seen, only = args.reading, args.seen, args.only
    local drop, count, last = {}, 0, nil
    reading.saved, reading.state, reading.stays = only and reading.saved or {}, "saved", nil
    if not only then reading.back_as, reading.put = nil, nil end
    local before = touched(reading, env)
    local made = {}
    for _, one in ipairs(seen.todo) do
        begun_by_now(one.does, made)
        local saved = save_entry(one, reading, seen, args.op, env)
        if saved.line.at then made[U.int(-one.entry.n)] = saved.line.at[2] end
        reading.saved[#reading.saved + 1], count, last = saved.line, count + 1, saved.line
        for _, id in ipairs(saved.drop or {}) do drop[#drop + 1] = id end
    end
    if not only then table.sort(reading.saved, function(a, b) return a.n < b.n end) end
    reading.saved[#reading.saved + 1] = not only and save_top(seen.view, reading, env) or nil
    put_again(reading, before)
    if args.rehearse then error({ rehearsed = true }, 0) end
    return { drop = drop, count = count, last = last }
end

local function save(args, env)
    local reading, only = reading_of(args, env), U.positive_int(args.only)
    if reading.kind ~= "letter" then A.fail("That cannot be saved here.") end
    local line = only and line_of(reading, only) or nil
    if args.also ~= nil then return also(reading, line or A.fail("That entry was taken back. Reload the page."), U.positive_int(args.also) or 0, env) end
    if reading.state == "discarded" then A.fail("This one is put away. Bring it back first.") end
    if only and reading.state ~= "saved" then A.fail("This one is open again. Reload the page.") end
    if only and line then A.fail("That one is saved already. Reload the page.") end
    if not only and reading.state ~= "open" then A.fail("This one is saved already. Reload the page.") end

    local seen = look(reading, only, env)
    if #seen.open > 0 then return { open = seen.open, unwritten = true } end
    if #seen.todo == 0 then A.fail(only and "There is nothing to save there." or "Nothing is ticked.") end
    -- A paper without a file is asked for before anything is uploaded for the others.
    for _, one in ipairs(seen.todo) do
        local v, there = one.entry, false
        for _, f in ipairs(seen.files) do there = there or f.to == v.n end
        if not there and one.does.what == "new" and R.PAPERS[v.kind] and v.kind ~= "contract" then for_entry(v, S.no_file) end
    end
    if args.check then
        local keep, category = {}, {}
        for _, f in ipairs(seen.files) do if not f.resource then keep[#keep + 1], category[tostring(f.n)] = f.n, false end end
        -- Whatever Save would refuse is said now, and not when a picture of a passport is in the library: all of it is
        -- written once, and taken back. (A paper is left out, which needs its file.)
        local todo = {}
        for _, one in ipairs(seen.todo) do
            if not waits_for_file(one.entry, seen.files) then todo[#todo + 1] = one end
        end
        seen.todo = todo
        local _, why = A.atomic(write_all, { reading = reading, seen = seen, only = only, op = args, rehearse = true }, env)
        if type(why) ~= "table" or not why.rehearsed then error(why, 0) end
        return { open = {}, keep = keep, category = category, unwritten = true }
    end

    -- A photo that the library has already, as a paper: that is known only now that it has come. She is asked first.
    local met, photos = nil, type(args.photos) == "table" and args.photos or {}
    for _, f in ipairs(seen.files) do
        local id = f.paper and not f.resource and U.positive_int(photos[tostring(f.n)])
        local paper = id and R.paper_of(id, env)
        if paper then reading.files[f.n].resource, met = id, paper end
    end
    if met then
        N.save(env, reading)
        return { open = look(reading, only, env).open, again = "Nothing is saved yet: that photo is in the library already, filed as " .. quoted(met.name) .. ". Look at it once more, and save then." }
    end

    local fine, out = A.atomic(write_all, { reading = reading, seen = seen, only = only, op = args }, env)
    if not fine then error(out, 0) end
    local drop, count, last = out.drop, out.count, out.last
    N.save(env, reading)
    local left = #reading.entries - #reading.saved + (line_of(reading, 0) and 1 or 0)
    return {
        message = count == 1 and last.text .. (left > 0 and not only and " " .. U.int(left) .. " left out." or "") or U.int(count) .. " saved" .. (left > 0 and ", " .. U.int(left) .. " left out" or "") .. ".",
        undo = { op = "read_undo", id = reading.id, only = only }, saved = count, url = count == 1 and last.url or nil, drop = #drop > 0 and drop or nil,
    }
end

A.op("read_save", function(args, env)
    local fine, out = pcall(save, args, env)
    if fine then return out end
    -- What was uploaded for it goes again: nothing of it was saved. (Or another device was first, with a photo of its own.)
    local reading = N.get(env, args.id)
    if type(out) == "table" and reading then out.drop = N.left_behind(env, reading, args.fresh) end
    error(out, 0)
end)

-- The photo of a letter lies with one of its entries. When that one is taken back, it goes to the next that was read from
-- it, as if the one had been left out from the start. `drop` are the files that would leave the library with the entry;
-- returns those that still do, and what to say of the others.
function S.pass_on(reading, line, drop, env)
    local out, said = {}, ""
    local function heir(n)
        for _, one in ipairs(reading.saved) do
            for _, e in ipairs(one.at and reading.entries or {}) do
                if e.n == one.n and R.stands_on(e, n) and now_of((A.stored_as(one.at[1])), one.at[2]) then return one end
            end
        end
        return nil
    end
    for _, id in ipairs(drop) do
        local to, n = nil, nil
        for k, file in pairs(line.at and line.files or {}) do if file == id then n = tonumber(k) to = heir(n) end end
        -- (One that was there before the letter is there still, and lets go of it.)
        if to and now_of((A.stored_as(line.at[1])), line.at[2]) then FH.memories.let_go((A.stored_as(line.at[1])), line.at[2], id, env) end
        local kept = to and S.with_files({}, to.at[1], to.at[2], { { n = n, id = id, fresh = true, image = reading.files[n].kind == "image" } }, env)
        if kept and kept.undo then
            to.files = to.files or {}
            to.files[tostring(n)], to.steps[#to.steps + 1] = id, step_of(kept, reading)
            said = said .. " " .. (reading.files[n].kind == "image" and "The photo" or "The PDF") .. " is kept with " .. quoted(to.title) .. " now."
        else out[#out + 1] = id end
    end
    return out, said
end

S.now_of, S.reading_of, S.line_of, S.buttons, S.fresh_of = now_of, reading_of, line_of, buttons, fresh_of
S.kept_before, S.as_it_was, S.touched, S.put_again = kept_before, as_it_was, touched, put_again
