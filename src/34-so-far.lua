-- What an op has written so far.
--
-- The host answers a query from before the transaction an op runs in, so the second line of a letter would not know what
-- the first one wrote. What is written to an entry is noted here for as long as the transaction lasts (`atomic` in
-- src/36-actions.lua), and by_now puts it into whatever a query found.
--
--   FH.so_far.by_now(kind, items, fits)     the rows a query found, as they are by now
--   FH.so_far.any()                         whether anything was written yet
--   FH.so_far.note_down(kind, row, fields)  after each write; `fields` as the host takes them, `meta` a table
--   FH.so_far.gone(kind, id)                after a delete
--   FH.so_far.open(), close(before, keep)   around a transaction, also one inside of another
--
-- FH.actions.write and FH.actions.erase write and note, and FH.actions.look_up reads.

FH.so_far = {}
local S = FH.so_far

-- `rows` is nil when no transaction is open, and then nothing is noted and nothing copied. Else it maps "group 5" to
-- { kind, row, set } or to { kind, gone }.
S.rows = nil
-- (Left from an op that was cut off, it would be laid over whatever is read from then on.)
FH.FORGETS[#FH.FORGETS + 1] = function() S.rows = nil end

-- A copy of a meta table without empty tables: Lua cannot tell an empty list
-- from an empty object, and in a form both mean "nothing entered".
local function prune(v)
    if type(v) ~= "table" then return v end
    local out = {}
    -- An empty entry inside a list stays: a list with a hole would not be a list.
    for k, x in pairs(v) do
        out[k] = prune(x)
        if out[k] == nil and #v > 0 then out[k] = x end
    end
    return next(out) ~= nil and out or nil
end
S.prune = prune

local FIELDS = { name = "name", description = "description", owner_id = "ownerId", note_type_id = "noteTypeId", category_id = "categoryId", resource_category_id = "resourceCategoryId" }

local function deep(v)
    if type(v) ~= "table" then return v end
    local out = {}
    for k, x in pairs(v) do out[k] = deep(x) end
    return out
end

-- (Each note is a new table: one that was there before a savepoint is put back as it was.)
function S.note_down(kind, row, fields)
    if not S.rows then return end
    local key = kind .. " " .. math.floor(row.id)
    local was = S.rows[key] or {}
    local one = { kind = kind, row = was.row or row, set = FH.util.copy(was.set) }
    for from, to in pairs(FIELDS) do if fields[from] ~= nil then one.set[to] = fields[from] end end
    if one.set.ownerId == 0 then one.set.ownerId = false end
    if fields.meta then one.set.meta = prune(fields.meta) or {} end
    if not was.row then
        one.row = FH.util.copy(row)
        -- As it is written down, and not whose turn it is today (FH.rules.as_of).
        if row.lapsed then one.row.ownerId, one.row.lapsed = row.lapsed.owner, nil end
    end
    S.rows[key] = one
end

-- `found` as it is by now, or a noted row by itself; always a copy.
local function as_noted(one, found)
    local row = FH.util.copy(found or one.row)
    for field, v in pairs(one and one.set or {}) do row[field] = v or nil end
    -- What belonged to an entry that this op has deleted is nobody's now.
    local owner = row.ownerId and S.rows and S.rows["group " .. math.floor(row.ownerId)]
    if owner and owner.gone then row.ownerId = nil end
    row.meta = deep(type(row.meta) == "table" and row.meta or {})
    return row
end

-- What a query found, as it is by now: `items` are rows of `kind`, "note", "group" or "resource". What this op has changed
-- is handed out as it was written, what it has deleted is left out, and what it has made or changed joins them when
-- `fits(row)` says that the query would find it now. `fits` may be nil: then nothing joins. Every row is a copy.
function S.by_now(kind, items, fits)
    if not S.rows then return items end
    local out, seen, more = {}, {}, {}
    for _, row in ipairs(items) do
        local key = kind .. " " .. math.floor(row.id)
        local one = S.rows[key]
        seen[key] = true
        local now = not (one and one.gone) and as_noted(one, row) or nil
        if now and not (one and fits and not fits(now)) then out[#out + 1] = now end
    end
    for key, one in pairs(fits and S.rows or {}) do
        local now = one.kind == kind and not one.gone and not seen[key] and as_noted(one) or nil
        if now and fits(now) then more[#more + 1] = now end
    end
    table.sort(more, function(a, b) return a.id < b.id end)
    for _, row in ipairs(more) do out[#out + 1] = row end
    return out
end

function S.gone(kind, id)
    if S.rows then S.rows[kind .. " " .. math.floor(id)] = { kind = kind, gone = true } end
end

function S.any() return S.rows ~= nil and next(S.rows) ~= nil end

-- Returns what was noted before, for `close`.
function S.open()
    local before = S.rows
    S.rows = FH.util.copy(before)
    return before
end

-- What is not kept is forgotten; and at the end of the outermost one everything is, as a query finds it then.
function S.close(before, keep)
    if not before or not keep then S.rows = before end
end
