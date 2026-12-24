-- How much of a thing: what is behind "2 on the list, 4 needed".
--
--   FH.amounts.read("500 g flour")   { key = "flour", name, label, parts }
--
-- `parts` are the amounts, one per dimension: grams, millilitres, a plain count, tins.
-- `plain` is the name as it stands without them: "tinned tomatoes" of "2 tins of tomatoes".
-- A name without an amount has none. Two amounts of one dimension can be compared and
-- added; "1 kg" and "2 tins" cannot. All of this is pure, and nothing is changed in
-- place.

FH.amounts = FH.amounts or {}
local Q = FH.amounts

local SIZE = {
    g = { "g", 1 }, gram = { "g", 1 }, mg = { "g", 0.001 }, kg = { "g", 1000 },
    ml = { "ml", 1 }, cl = { "ml", 10 }, dl = { "ml", 100 }, l = { "ml", 1000 }, litre = { "ml", 1000 }, liter = { "ml", 1000 },
    oz = { "oz", 1 }, lb = { "oz", 16 }, lbs = { "oz", 16 },
}
-- Measures of the kitchen, not of the shop: any olive oil will do for two spoons of it.
local SPOON = {}
for word in ("tbsp tsp pinch handful clove knob splash dash drizzle glug"):gmatch("%S+") do SPOON[word] = true end
-- Two words for one measure.
local SAME = {}
for word, unit in pairs({ can = "tin", dose = "tin", dosen = "tin", tablespoon = "tbsp", el = "tbsp", teaspoon = "tsp", tl = "tsp", prise = "pinch", prisen = "pinch",
    zehe = "clove", zehen = "clove", packet = "pack", packung = "pack", packungen = "pack", kugel = "ball", kugeln = "ball", scheibe = "slice", scheiben = "slice" }) do SAME[word] = unit end
local FRACTION = { ["\194\188"] = " 0.25", ["\194\189"] = " 0.5", ["\194\190"] = " 0.75", ["\226\133\147"] = " 0.3333", ["\226\133\148"] = " 0.6667" }

-- "1 1/2", "1½" and "1,5" as numbers; of "2-3" the larger one. Nil for anything else.
local function number(text)
    for char, value in pairs(FRACTION) do text = text:gsub(char, value) end
    local sum = nil
    for word in text:gmatch("%S+") do
        word = word:gsub(",", ".")
        local top, bottom = word:match("^(%d+)/(%d+)$")
        local n
        if top then
            n = tonumber(bottom) > 0 and tonumber(top) / tonumber(bottom) or nil
        else
            n = tonumber((word:gsub("^[%d%.]+%-", "")))
        end
        if not n then return nil end
        sum = (sum or 0) + n
    end
    return sum
end

local function part_of(split)
    local n = split.amount and number(split.amount)
    if not n then return nil end
    if not split.unit then return { n = n, dim = "count", size = 1 } end
    local unit = FH.week.singular((split.unit:lower():gsub(" of$", "")))
    local size = SIZE[unit]
    unit = SAME[unit] or unit
    if size then return { n = n * size[2], dim = size[1], size = size[2], unit = split.unit } end
    return { n = n, dim = unit, size = 1, unit = split.unit, spoon = SPOON[unit] }
end

local function with_n(p, n)
    return { n = n, dim = p.dim, size = p.size, unit = p.unit, spoon = p.spoon }
end

local function at(q, dim)
    for _, p in ipairs(q and q.parts or {}) do
        if p.dim == dim then return p end
    end
end

-- Puts a part into a list of parts: added to the one it can be added to, or in place of
-- a smaller one. The unit of the larger one stays: "3 tins", not "3 tin".
local function put(parts, p, sum)
    for i, have in ipairs(parts) do
        if have.dim == p.dim then
            local n = sum and have.n + p.n or math.max(have.n, p.n)
            parts[i] = with_n(p.n > have.n and p or have, n)
            return
        end
    end
    parts[#parts + 1] = p
end

local function amount_text(p)
    -- What is left of a kilo is 200 g.
    if (p.unit == "kg" or p.unit == "l") and p.n < 1000 then p = { n = p.n, size = 1, unit = p.unit == "kg" and "g" or "ml" } end
    local n = p.n / p.size
    return string.format("%g", n) .. (p.unit and (" " .. FH.week.unit_for(n, p.unit):gsub(" of$", "")) or "")
end

-- "2", "200 g and 2 tbsp", or "" for a bare name. A plain count comes last, where the
-- name follows: "200 g and 4 carrots".
function Q.amounts(q)
    local out, count = {}, nil
    for _, p in ipairs(q.parts) do
        if p.dim == "count" then count = amount_text(p) else out[#out + 1] = amount_text(p) end
    end
    out[#out + 1] = count
    return table.concat(out, " and ")
end

-- The name to stand behind these parts: tomatoes behind "2 tins of", and tinned ones without.
local function called(q)
    for _, p in ipairs(q.parts) do
        if p.dim == "tin" and p.unit then return q.name end
    end
    return q.plain
end

local named
function named(q)
    local p = q.parts[1]
    if not p then return q.plain end
    if #q.parts > 1 then
        local rest, last = {}, at(q, "count") or q.parts[#q.parts]
        for _, other in ipairs(q.parts) do rest[#rest + 1] = other ~= last and other or nil end
        return Q.amounts({ parts = rest }) .. " and " .. named({ name = called(q), plain = called(q), parts = { last } })
    end
    local n, name = p.n / p.size, called(q)
    if p.unit then return string.format("%g", n) .. " " .. FH.week.unit_for(n, p.unit) .. " " .. name end
    if n == 1 then return "1 " .. (name:gsub("(%S+)$", FH.week.singular)) end
    local several = not FH.week.plural(name) and n > 1 and FH.week.several(name)
    -- "3 × daikon": the plural is anybody's guess.
    return string.format("%g", n) .. ((several or FH.week.plural(name)) and " " or " \195\151 ") .. (several or name)
end

-- `other` is a second quantity of the same thing. Of "onion" and "onions" the plural is
-- the better name: one of something is written in the singular all the same.
local LARGE, SMALL = { g = "kg", ml = "l" }, { kg = "g", l = "ml" }
local function make(q, parts, other)
    -- What adds up to 1000 g is a kilo, and what is left of one is 200 g.
    for i, p in ipairs(parts) do
        local unit = p.unit and (p.n >= 1000 and LARGE[p.unit] or p.n > 0 and p.n < 1000 and SMALL[p.unit]) or nil
        if unit then parts[i] = { n = p.n, dim = p.dim, size = LARGE[p.unit] and 1000 or 1, unit = unit } end
    end
    local out = { key = q.key, name = q.name, plain = q.plain, parts = parts }
    if other and FH.week.plural(other.name) and not FH.week.plural(q.name) and not q.remark then out.name, out.plain = other.name, other.plain end
    out.label = named(out)
    return out
end

function Q.read(label)
    label = FH.util.trim(tostring(label or ""))
    -- "flour (200 g + 2 tbsp)", as one line of two dishes was written until 0.2.
    local name, inner = label:match("^(%D.-)%s+%(([^()]*%d[^()]*)%)$")
    if name then
        local q, good = { key = FH.week.split_amount(name).key, name = name, plain = name, label = label, parts = {} }, true
        inner = inner .. "+"
        for piece in inner:gmatch("(.-)%+") do
            piece = FH.util.trim(piece)
            local split = FH.week.split_amount(piece .. " x")
            local part = split.name == "x" and part_of(split)
            if part then put(q.parts, part, true) elseif piece ~= "some" then good = false end
        end
        if good then return q end
    end
    local split = FH.week.split_amount(label)
    local part = part_of(split)
    -- "2 tinned tomatoes" are two tins.
    if part and part.dim == "count" and split.state == "tinned" then part.dim = "tin" end
    -- "milk (organic)" is milk, and stays organic. "Peas (frozen)" are frozen peas.
    local remark = label:match("%s+(%([^()]*%))$")
    local behind = remark and (" " .. remark) or ""
    local q = { key = split.key, name = split.name .. behind, plain = split.plain .. behind, label = label, parts = {}, remark = not split.remarked and remark or nil, tail = split.tail }
    for _, amount in ipairs(split.front) do
        local more = part_of(FH.week.split_amount(amount .. " x"))
        if more then put(q.parts, more, true) end
    end
    if part then put(q.parts, part, true) end
    return q
end

-- "2 onions, chopped" are bought whole.
function Q.uncut(label)
    -- The juice of a lime is a lime there.
    label = label:gsub("^[jJ]uice of an?%s", "1 "):gsub("^[jJ]uice of (%d)", "%1"):gsub("^[zZ]est of an?%s", "1 "):gsub("^[zZ]est of (%d)", "%1")
    local tail = Q.read(label).tail
    return tail and label:sub(-#tail) == tail and (label:sub(1, -#tail - 1):gsub("[%s,]+$", "")) or label
end

-- The label as somebody needs it in the shop: "2 tbsp olive oil" is olive oil there, and
-- nobody buys three cloves of garlic.
function Q.for_shop(label)
    local q, parts = Q.read(label), {}
    for _, p in ipairs(q.parts) do parts[#parts + 1] = not p.spoon and p or nil end
    if #parts == #q.parts or q.name == "" then return Q.uncut(label) end
    return #parts > 0 and make(q, parts).label or q.plain
end

-- { [key] = quantity } of several labels. The same thing twice: the larger amount, or
-- with `sum` all of it.
function Q.index(labels, sum)
    local out = {}
    for _, label in ipairs(labels) do
        local q = Q.read(label)
        out[q.key] = (sum and Q.sum or Q.max)(out[q.key], q)
    end
    return out
end

local function union(a, b, sum)
    if not a or not b then return a or b end
    local parts = {}
    for _, p in ipairs(a.parts) do parts[#parts + 1] = p end
    for _, p in ipairs(b.parts) do put(parts, p, sum) end
    return make(a, parts, b)
end
function Q.max(a, b) return union(a, b, false) end
function Q.sum(a, b) return union(a, b, true) end

-- As much of a as is within b as well, or nil when that is nothing. Where one of them has
-- no amount for the shop, that is all of a.
function Q.least(a, b)
    if not a or not b then return nil end
    if Q.vague(a) or Q.vague(b) then return a end
    local parts = {}
    for _, p in ipairs(a.parts) do
        local there = at(b, p.dim)
        if there then parts[#parts + 1] = with_n(p, math.min(p.n, there.n)) end
    end
    return #parts > 0 and make(a, parts) or nil
end

-- What of q is more than `kept`, or nil.
function Q.beyond(q, kept)
    if not q or not kept then return q end
    -- "Rice" and "500 g rice": one of them will do for the other.
    if Q.vague(q) or Q.vague(kept) then return nil end
    -- A spoonful alone is nothing to hand on.
    local rest = Q.minus(q, kept)
    return rest and not Q.vague(rest) and rest or nil
end

-- What is left of q without `other`, or nil when that is nothing.
function Q.minus(q, other)
    if not other or #q.parts == 0 then return q end
    local parts = {}
    for _, p in ipairs(q.parts) do
        local off = at(other, p.dim)
        if p.spoon or not off then parts[#parts + 1] = p
        elseif p.n - off.n > 0.001 then parts[#parts + 1] = with_n(p, p.n - off.n) end
    end
    return #parts > 0 and make(q, parts) or nil
end

-- What is left of q when `part` of it is used up, where a bare name is all of it.
function Q.used(q, part)
    if not q or not part then return q end
    return not Q.vague(q) and not Q.vague(part) and Q.minus(q, part) or nil
end

-- What `have` lacks of `need`, or nil when it is enough. A need without an amount, or
-- of a spoonful, is met by any amount.
function Q.missing(need, have)
    if not have then return need end
    local parts, less = {}, false
    for _, p in ipairs(need.parts) do
        local there = not p.spoon and at(have, p.dim)
        if there then less = true end
        local n = p.n - (there and there.n or 0)
        if not p.spoon and n > 0.001 then parts[#parts + 1] = with_n(p, n) end
    end
    if #parts == 0 then return nil end
    return less and make(need, parts) or need
end

-- The same as it is bought: nobody sells half an onion. What is weighed or packed stays.
function Q.whole(q)
    local p = q and at(q, "count")
    if not p or p.n - math.floor(p.n) < 0.001 then return q end
    local parts = {}
    for i, other in ipairs(q.parts) do parts[i] = other == p and with_n(p, math.ceil(p.n)) or other end
    return make(q, parts)
end

-- As much of it for other people: `factor` is 2 for a recipe for 4 that 8 will eat. What is counted or
-- packed is whole then, a spoon may be half of one, and what is weighed is a number for the shop.
local STEPS = { { 20, 1 }, { 500, 5 }, { 1000, 10 }, { math.huge, 50 } }
function Q.scaled(q, factor)
    if factor == 1 or #q.parts == 0 then return q end
    local parts = {}
    for i, p in ipairs(q.parts) do
        local n = p.n * factor
        local step = p.spoon and 0.5 or p.size == 16 and 4 or 1
        for k = #STEPS, 1, -1 do if (p.dim == "g" or p.dim == "ml") and n <= STEPS[k][1] then step = STEPS[k][2] end end
        parts[i] = with_n(p, math.max(math.ceil(n / step - 0.001), 1) * step)
    end
    return make(q, parts)
end

-- Whether both have an amount of one kind, so that one can be a part of the other.
function Q.alike(a, b)
    for _, p in ipairs(a and a.parts or {}) do if at(b, p.dim) then return true end end
    return false
end

-- Whether q has no amount for the shop: a bare name, or only spoonfuls.
function Q.vague(q)
    for _, p in ipairs(q.parts) do
        if not p.spoon then return false end
    end
    return true
end

-- One line for something that is wanted a second time: `have` itself when it says
-- enough, a new quantity, or nil when the two amounts need a line each. The larger
-- amount counts, or with `sum` both together.
function Q.join(have, new, sum)
    -- "milk (organic)" is not the milk that stands there already.
    if new.remark and new.remark ~= have.remark then return nil end
    if Q.vague(new) then return have end
    if Q.vague(have) then return have.remark and make(have, new.parts) or new end
    local parts, shared, grown = {}, false, false
    for _, p in ipairs(have.parts) do parts[#parts + 1] = p end
    for _, p in ipairs(new.parts) do
        local there = at(have, p.dim)
        if there then shared = true end
        if there and (sum or p.n - there.n > 0.001) or not there and not p.spoon then grown = true end
        if there or not p.spoon then put(parts, p, sum) end
    end
    if not shared then return nil end
    return grown and make(have, parts, new) or have
end

-- An open line without what is not needed any more. `put` is what the line got for the
-- dinners, `stay` what of it has to stay, or nil. Returns the new label ("" when nothing
-- is left) and what went, in words; or nil when the line stays as it is.
function Q.lower(line, was_put, stay)
    if #line.parts == 0 then
        -- Without an amount it is all or nothing, and a line that lost its amount is hers.
        if stay or #was_put.parts > 0 then return nil end
        return "", line.label
    end
    local rest, gone = {}, {}
    for _, p in ipairs(line.parts) do
        local got, keep = at(was_put, p.dim), at(stay, p.dim)
        local off = math.min(p.n, math.max(0, (got and got.n or 0) - (keep and keep.n or 0)))
        if off > 0.001 then gone[#gone + 1] = with_n(p, off) end
        if p.n - off > 0.001 then rest[#rest + 1] = off > 0.001 and with_n(p, p.n - off) or p end
    end
    if #gone == 0 then return nil end
    if #rest > 0 then return make(line, rest).label, Q.amounts({ parts = gone }) .. " of the " .. line.label end
    -- "carrots" had no amount before the dinners gave it one. An amount that stays was
    -- counted above, or was bought and is not on this line.
    for _, p in ipairs(gone) do
        if at(stay, p.dim) then return "", line.label end
    end
    return stay and stay.label or "", line.label
end
