-- FH.actions, several changes in one save: the lines of a letter, the parts of a series, or an entry and the holidays that
-- remember it. They have one Undo.
--
--   FH.actions.join_undo(ops, undo)     adds the undo of a later change to a list of them
--   FH.actions.undo_with(undo, ops)     an undo with those of what was written after it
--   FH.actions.cut_off, part_on         which part of a block of days has a day by now

local A, D = FH.actions, FH.dates

-- What an undo is about, as { kind, id }: the entry it puts back as it was, or writes again. nil for any other.
local function about_entry(op)
    if op.op == "restore" then return op.kind, op.id end
    if op.op == "recreate" and op.was then return (A.stored_as(op.carrier)), op.was end
    return nil
end

-- Whether `op` takes away the entry `id`, which was only just made.
local function takes_away(op, kind, id)
    if op.op ~= "remove" and op.op ~= "entry_unsave" or A.stored_as(op.carrier) ~= kind then return false end
    return op.op == "remove" and op.id == id or op.op == "entry_unsave" and FH.util.contains(op.ids, id)
end

-- It was made and deleted again: nothing is left of it to take away, but perhaps of the others it came with.
local function forget(ops, i, id)
    local left = {}
    for _, other in ipairs(ops[i].ids or {}) do if other ~= id then left[#left + 1] = other end end
    if ops[i].op == "remove" then table.remove(ops, i) else ops[i].ids = left end
end

-- It was changed and then deleted: `op` writes it as it was before both.
local function as_before(op, known)
    for _, k in ipairs(known.unset or {}) do op.meta[k] = nil end
    for k, v in pairs(known.set or {}) do op.meta[k] = v end
    op.name, op.description = known.name or op.name, known.description or op.description
    if known.owner_id then op.owner_id = known.owner_id ~= 0 and known.owner_id or nil end
end

-- Adds the undo of a later change to `ops`, which take back the ones before it. It comes first, since what was done last
-- is taken back first. What was changed before already, such as the holidays that remember each of these lessons, has one
-- undo, back to how it was before the first; and what was made before goes, whatever was done to it since.
-- `beside`: it is about other entries, and stands behind.
function A.join_undo(ops, undo, beside)
    local later = {}
    for _, op in ipairs(undo.op == "undo_all" and undo.ops or { undo }) do
        local kind, id = about_entry(op)
        local again, done = op.op == "recreate", false
        for i = kind and #ops or 0, 1, -1 do
            local known = ops[i]
            if takes_away(known, kind, id) then
                if again then forget(ops, i, id) end
                -- (With what stood in for one time of it.)
                for _, one in ipairs(op.stand_ins or {}) do A.join_undo(ops, one) end
                done = true
                break
            elseif known.op == "restore" and known.kind == kind and known.id == id then
                if again then
                    as_before(op, known)
                    table.remove(ops, i)
                else
                    A.one_undo(known, op)
                    done = true
                    break
                end
            end
        end
        if not done then later[#later + 1] = op end
    end
    for i, op in ipairs(later) do table.insert(ops, beside and #ops + 1 or i, op) end
end

-- `undo` with those of what was written after it, a list.
function A.undo_with(undo, ops, beside)
    local all = undo.op == "undo_all" and undo.ops or { undo }
    A.join_undo(all, { op = "undo_all", ops = ops }, beside)
    return #all == 1 and all[1] or { op = "undo_all", ops = all }
end

-- What was cut off a block of days in this save, `ids`. A line that takes out the next day still names the block as a whole.
function A.cut_off(id, ids, env)
    env.cut = env.cut or {}
    env.cut[id] = env.cut[id] or {}
    for _, one in ipairs(ids) do
        table.insert(env.cut[id], one)
        env.cut[one] = env.cut[one] or {}
    end
end

-- The part that has `day` by now, `row` itself or one that was cut off it; nil when none has.
function A.part_on(row, day, env)
    local first = row.meta.date
    if not FH.rules.event_repeats(row.meta) and D.parse(first) and day >= first and day <= (D.parse(row.meta.ends_on) and row.meta.ends_on or first) then return row end
    for _, id in ipairs(env.cut and env.cut[row.id] or {}) do
        local fine, part = pcall(A.entry, "group", id, "event", env.tax)
        local has = fine and A.part_on(part, day, env) or nil
        if has then return has end
    end
    return nil
end
