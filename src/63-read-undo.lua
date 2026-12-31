-- The Undo of a letter that was saved. It stands as long as the reading, so by then others may have changed something: that
-- stays, and is named. What is gone counts as undone.
--
--   op read_undo { id, only, also, anyway }   all of it, one entry, or one offer that was taken; `anyway` also what was changed
--
-- What is kept in a reading for it is explained in src/63-read-save.lua.

local S, N = FH.read.saving, FH.readings
local A, D, U = FH.actions, FH.dates, FH.ui
local contains, copy = FH.util.contains, FH.util.copy
local quoted, now_of, line_of, as_it_was, BACK = S.quoted, S.now_of, S.line_of, S.as_it_was, S.BACK

local function days(text)
    local out = {}
    for iso in tostring(text or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do out[#out + 1] = iso end
    return out
end

-- Homework that was left out for this letter's holiday and since then for another one: only the days of this one are taken
-- out again. Returns the op as it fits what is there by now, or the op itself.
local LISTS = { "skips", "called_off" }
local function only_ours(op, row)
    if op.op ~= "restore" or type(op.now) ~= "table" or A.unchanged(row, op) then return op end
    local out = copy(op)
    out.set, out.unset, out.now = copy(op.set or {}), {}, copy(op.now)
    for _, key in ipairs(op.unset or {}) do out.unset[#out.unset + 1] = key end
    local touched = false
    for _, key in ipairs(LISTS) do
        local was = op.set and op.set[key]
        if op.now[key] and row.meta[key] and row.meta[key] ~= op.now[key] then
            local before, ours, left = days(was), {}, {}
            for _, iso in ipairs(days(op.now[key])) do if not contains(before, iso) then ours[iso] = true end end
            for _, iso in ipairs(days(row.meta[key])) do if not ours[iso] then left[#left + 1] = iso end end
            -- One of its own days is there no more: that was put back by hand.
            for iso in pairs(ours) do if not contains(days(row.meta[key]), iso) then return op end end
            out.now[key], out.set[key], touched = row.meta[key], #left > 0 and table.concat(left, ", ") or nil, true
            for i = #out.unset, 1, -1 do if out.unset[i] == key then table.remove(out.unset, i) end end
            if #left == 0 then out.unset[#out.unset + 1] = key end
        end
    end
    -- The round that waits has moved on with it, and not because somebody ticked it.
    if touched and op.now.due and row.meta.due ~= op.now.due then
        local series = FH.rules.todo_series(row.meta)
        if series and D.next_round(series, row.meta.repeats, op.now.due, row.meta.skips, row.meta.repeats_until) == row.meta.due then out.now.due = row.meta.due end
    end
    return out
end

-- As if nobody had changed it since: what it was before is written over whatever is there.
local function by_force(op, row)
    if op.op == "file_back" then
        local out = copy(op)
        out.back, out.category_now = by_force(op.back and copy(op.back) or {}, row), op.category_now and row.resourceCategoryId
        return out
    end
    local out = copy(op)
    out.now, out.name_now, out.description_now, out.owner_now = {}, row.name, row.description or "", op.owner_now and (row.ownerId or 0) or nil
    for _, key in ipairs(op.unset or {}) do out.now[key] = row.meta[key] end
    for key in pairs(op.set or {}) do out.now[key] = row.meta[key] end
    return out
end

-- What was deleted and brought back has another id by now.
local function id_now(kind, id, env)
    local other = env.back_as[kind .. " " .. U.int(id)]
    return other and not now_of(kind, id) and other or id
end

-- Whether another line of this letter has taken off what this one had changed: it comes back with that line.
local function gone_with_another(kind, id, env)
    for _, line in ipairs(env.reading.saved or {}) do
        for _, step in ipairs(line.steps or {}) do
            for _, op in ipairs(step.ops or {}) do
                if op.op == "recreate" and op.was and U.int(op.was) == U.int(id) and A.stored_as(op.carrier) == kind then return true end
            end
        end
    end
    return false
end

-- Runs an undo op on what is there by now. What is gone counts as undone.
local TARGET = { restore = function(op) return op.kind end, file_back = function() return "resource" end, recipe_undo = function() return "note" end, recipe_back = function() return "note" end, read_unmake = function() return "group" end,
    files_back = function() return "group" end, remove = function(op) return (A.stored_as(op.carrier)) end, entry_unhold = function(op) return (A.stored_as(op.carrier)) end, shop_take_back = function() return "note" end }
local function take_back(op, anyway, env)
    local run = type(op) == "table" and op.op ~= "undo_all" and op.op ~= "read_undo" and (BACK[op.op] or A.OPS[op.op])
    if not run then A.fail("That cannot be undone.") end
    op = copy(op)
    if op.op == "file_back" then
        -- (A paper is its file, and was asked for by itself where it was changed.)
        if A.limited_to then op.fresh = nil end
    elseif op.fresh and A.limited_to then
        -- (An account that sees only a part of the library cannot know who else has them by now.)
        op.fresh = {}
    elseif op.fresh then
        local fresh = {}
        for _, id in ipairs(A.resource_ids(op.fresh)) do if not env.theirs[id] then fresh[#fresh + 1] = id end end
        op.fresh = fresh
    end
    if op.op == "recreate" then
        local out = A.OPS.recreate(op, env)
        if op.was then N.known_as((A.stored_as(op.carrier)), op.was, out.back_as, env.reading) end
        return out
    end
    if op.op == "entry_unsave" then
        local left = {}
        for _, id in ipairs(op.ids or {}) do if now_of((A.stored_as(op.carrier)), id) then left[#left + 1] = id end end
        op.ids = left
    elseif TARGET[op.op] then
        if op.id then op.id = id_now(TARGET[op.op](op), op.id, env) end
        local id = op.id or op.list
        local row = id and now_of(TARGET[op.op](op), id)
        if not row then
            if op.op == "restore" and id and gone_with_another(op.kind, id, env) then A.fail(env.one_line and "Another line of this letter took the rest of it off. Take that back first." or "changed") end
            return {}
        end
        -- The rounds of a series before some day, and the rest of it is gone by now: there is nothing they could go back into.
        if op.part_of and not now_of(TARGET[op.op](op), id_now(TARGET[op.op](op), op.part_of, env)) then
            if anyway then return {} end
            A.fail("changed")
        end
        op = only_ours(op, row)
        if anyway and (op.op == "restore" or op.op == "file_back") then op = by_force(op, row) end
        if anyway and op.op == "recipe_undo" then op.now = FH.week.recipe_parts(A.must(mah.db.query_notes({ mrql = "id = " .. U.int(op.id), limit = 1, include_blocks = true }))[1]).at.text end
        -- A line that has grown since goes as well when she says so.
        if anyway and op.op == "shop_take_back" then
            local labels, lines = {}, {}
            for _, list in ipairs(FH.shopping.lists(env.tax, op.list)) do for _, block in ipairs(list.blocks) do for _, item in ipairs(block.items) do labels[item.id] = item.label end end end
            for i, line in ipairs(op.lines or {}) do lines[i] = { id = line.id, was = line.was, now = labels[line.id] or line.now } end
            op.lines = lines
        end
    end
    return run(op, env)
end

-- One step back, all of it or nothing: whoever has changed an entry since then keeps it.
local function back(args, env)
    local step, drop, stays = args.step, {}, {}
    for _, was in ipairs(args.anyway and {} or step.was or {}) do
        local row = now_of(was.kind, id_now(was.kind, was.id, env))
        -- (What a holiday has left out is the hub's own list, and no change of anybody's.)
        if row and row.meta and was.meta then row.meta.skipped = was.meta.skipped end
        if row and not as_it_was(row, was) then A.fail("changed") end
    end
    for _, op in ipairs(step.ops or {}) do
        local out = take_back(op, args.anyway, env)
        for _, id in ipairs(out.drop or {}) do drop[#drop + 1] = id end
        if out.stays then stays[#stays + 1] = out.stays end
    end
    return { drop = drop, stays = stays }
end

A.op("read_undo", function(args, env)
    local reading, only, offer = S.reading_of(args, env), args.only ~= nil and (tonumber(args.only) or -1) or nil, U.positive_int(args.also)
    local anyway, list = args.anyway == true, {}
    -- (An old button for what an Undo had left: by now it would take back all of a new Save.)
    if anyway and not only and reading.state == "saved" then A.fail("This one was saved again since. Reload the page.") end
    if reading.state == "discarded" or reading.state ~= "saved" and not (anyway and reading.stays) then A.fail("This one is open already. Reload the page.") end
    if reading.state == "saved" then
        for _, line in ipairs(reading.saved or {}) do
            for _, step in ipairs(line.steps or {}) do
                if (only == nil or line.n == only) and (offer == nil or step.offer == offer) then list[#list + 1] = { title = line.title, line = line, step = step } end
            end
        end
        if #list == 0 and only then A.fail("That was taken back already. Reload the page.") end
    else
        for i, one in ipairs(reading.stays) do list[i] = { title = one.title, n = one.n, step = one.step } end
    end
    -- What was done last is taken back first, each by itself.
    table.sort(list, function(a, b) return a.step.at > b.step.at end)
    reading.back_as = reading.back_as or {}
    env.reading, env.back_as, env.theirs = reading, reading.back_as, S.touched(reading, env)
    env.one_line = only ~= nil
    local drop, said, stays, left = {}, "", {}, {}
    env.dropping = drop
    for _, one in ipairs(list) do
        local known = copy(reading.back_as)
        local fine, out = A.atomic(back, { step = one.step, anyway = anyway }, env)
        if not fine then reading.back_as, env.back_as = known, known end
        if fine then
            for _, id in ipairs(out.drop) do drop[#drop + 1] = id end
            for _, id in ipairs(S.fresh_of(one.step)) do if not contains(out.drop, id) then left[#left + 1] = id end end
            said = said .. table.concat(out.stays)
        elseif type(out) == "table" and out.user then
            stays[#stays + 1] = one
            one.why = not tostring(out.user):find("changed", 1, true) and quoted(one.title) .. ": " .. out.user or nil
        else error(out, 0) end
    end
    -- What was changed since can be taken back all the same; for the rest it is said why not.
    local names, whys = {}, ""
    for _, one in ipairs(stays) do
        if one.why then whys = whys .. " " .. one.why
        elseif not contains(names, quoted(one.title)) then names[#names + 1] = quoted(one.title) end
    end
    if only and #stays > 0 then
        if #names == 0 then A.fail(FH.util.trim(whys)) end
        error({ user = FH.shopping.names(names) .. " was changed since then, so it stays.", offer = not anyway and { label = "Take it back too", op = { op = "read_undo", id = reading.id, only = only, also = offer, anyway = true } } or nil }, 0)
    end
    if offer then
        for _, one in ipairs(list) do
            for i, step in ipairs(one.line.steps) do if step == one.step then table.remove(one.line.steps, i) break end end
            one.line.offers[offer].taken = nil
        end
    elseif only then
        local line = table.remove(reading.saved, select(2, line_of(reading, only)))
        local more
        drop, more = S.pass_on(reading, line, drop, env)
        said = said .. more
    end
    -- What is left of it holds its files still.
    local all, held, files = not offer and (not only or #reading.saved == 0), {}, {}
    for _, one in ipairs(all and stays or reading.saved) do
        for _, id in pairs((one.line or one).files or {}) do held[id] = true end
    end
    -- With the last of it goes whatever was uploaded for it, also a photo that has come from one entry to another since.
    if all then
        left = {}
        for id in pairs(reading.put or {}) do left[#left + 1] = tonumber(id) end
        table.sort(left)
        for _, id in ipairs(A.limited_to and {} or left) do
            if not held[id] and not env.theirs[id] and not contains(drop, id) and FH.memories.only_here(env, { id })[1] then drop[#drop + 1] = id end
        end
    end
    for _, id in ipairs(left) do
        local row = not held[id] and not contains(drop, id) and now_of("resource", id)
        if row and not contains(files, quoted(row.name)) then files[#files + 1] = quoted(row.name) end
    end
    if #files > 0 then said = said .. " " .. FH.shopping.names(files) .. (#files == 1 and " stays" or " stay") .. " in the library" .. (A.limited_to and "." or ", used or changed since.") end
    -- What was changed since is still in the hub: saved again with the others it would be there twice.
    local entries = (reading.side or {}).entries or {}
    for _, one in ipairs(offer and {} or list) do
        local mine, was = entries[tostring(one.line and one.line.n or one.n or 0)], one.step.was and one.step.was[1]
        local stayed = contains(stays, one) and not one.step.offer and was
        if mine then mine.stays = nil end
        if stayed then
            local key = tostring(one.line and one.line.n or one.n)
            entries[key] = entries[key] or {}
            entries[key].stays, entries[key].on = { was.kind, was.id }, nil
        end
    end
    S.put_again(reading, env.theirs)
    if not only or #reading.saved == 0 then
        reading.state, reading.saved, reading.stays = "open", nil, nil
        for _, one in ipairs(stays) do
            reading.stays = reading.stays or {}
            table.insert(reading.stays, { title = one.title, n = one.line and one.line.n or one.n, step = one.step })
        end
    end
    N.save(env, reading)
    return {
        message = (#names > 0 and "Undone, but for " .. FH.shopping.names(names) .. ", which " .. (#names == 1 and "was" or "were") .. " changed since." or "Undone.") .. whys .. said,
        offer = #names > 0 and not anyway and { label = #names == 1 and "Take it back too" or "Take them back too", op = { op = "read_undo", id = reading.id, anyway = true } } or nil,
        drop = #drop > 0 and drop or nil,
    }
end)
