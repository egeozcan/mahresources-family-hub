-- FH.actions, what a letter says about an entry that is there already.
--
--   FH.actions.this_time(args, details, env)    the op `move` for one time (`only`), whose copy has `details` as well:
--                                               { place, said, text }, a sentence behind "Only this time …" and what stands below

local A, D, U = FH.actions, FH.dates, FH.ui

-- Whether `iso` is the last round of a to-do: it is the entry itself, and no other comes after it.
local function last_round(row, iso)
    return D.parse(row.meta.due) and row.meta.due:sub(1, 10) == iso and D.next_round(FH.rules.todo_series(row.meta), row.meta.repeats, D.add(iso, 1), row.meta.skips, row.meta.repeats_until) == nil
end

-- Writes `text` under the description of an entry and returns the undo.
local function put_under(kind, row, text)
    local was = type(row.description) == "string" and row.description or ""
    local now = (was ~= "" and was .. "\n\n" or "") .. text
    A.write(kind, row, { description = now })
    row.description = now
    return { op = "restore", kind = kind, id = row.id, description = was, description_now = now }
end

function A.this_time(args, details, env)
    local kind = args.rule == "event_date" and "group" or "note"
    local row = A.entry(kind, args.id, kind == "group" and "event" or "todo", env.tax)
    local text = FH.util.trim((details.said or "") .. "\n\n" .. (details.text or ""))
    if kind == "note" and last_round(row, A.need_date(args.only)) and text ~= "" then
        local undo = put_under(kind, row, text)
        local fine, out = pcall(A.OPS.move, args, env)
        if fine then
            out.undo = A.undo_with(undo, out.undo.op == "undo_all" and out.undo.ops or { out.undo })
            return out
        end
        if type(out) ~= "table" or not tostring(out.user):find("^Nothing to change yet") then error(out, 0) end
        return { message = "Added to “" .. A.brief(row.name) .. "”.", undo = undo, url = FH.core.entity_url(kind, U.int(row.id)) }
    end
    env.details = details
    local fine, out = pcall(A.OPS.move, args, env)
    env.details = nil
    if not fine then error(out, 0) end
    return out
end
