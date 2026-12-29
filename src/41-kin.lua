-- FH.kin: who belongs to whom.
--
-- The ties are ordinary relations of the host between two people, of the types `parent of`
-- (and `child of`), `partner of`, `sibling of`, `relative of` and `friend of`. This file is
-- the model: it reads them into a graph, works out who follows from them, and says what a
-- change makes of them. Nothing here writes. The files after it: 42 the ops, 43 the questions,
-- 44 the typed lines, 45 the page.
--
-- A row is { type, from, to, name, description }, where `type` is the key of a relation type
-- ("parent_of"). The word for a tie stands in the relation's own name, which is free text of
-- the user's: it is read as a list with commas, only words of FORMS are read or written, and
-- whatever else is in it stays. A word says what `from` is to `to`.
--
-- A tie is { kind, variant, sex, stored }: what one person is to the other.

FH.kin = {}
local N = FH.kin
local U = FH.ui
local trim = FH.util.trim

-- ---------------------------------------------------------------------------
-- The words
-- ---------------------------------------------------------------------------

-- Each kind with its word for anybody, for a woman and for a man, and what the other one is.
-- `family` says which relation type keeps it. A `variant` is the same kind in other words.
local FORMS = {
    { kind = "partner", family = "partner", back = "partner", n = "partner" },
    { kind = "partner", variant = "married", family = "partner", back = "partner", n = "partner", f = "wife", m = "husband" },
    { kind = "partner", variant = "dating", family = "partner", back = "partner", n = "partner", f = "girlfriend", m = "boyfriend" },
    { kind = "parent", family = "parent", back = "child", n = "parent", f = "mother", m = "father" },
    { kind = "parent", variant = "step", family = "parent", back = "child", n = "step-parent", f = "stepmother", m = "stepfather" },
    { kind = "child", family = "parent", back = "parent", n = "child", f = "daughter", m = "son" },
    { kind = "child", variant = "step", family = "parent", back = "parent", n = "stepchild", f = "stepdaughter", m = "stepson" },
    { kind = "sibling", family = "sibling", back = "sibling", n = "sibling", f = "sister", m = "brother" },
    { kind = "sibling", variant = "half", family = "sibling", back = "sibling", n = "half-sibling", f = "half-sister", m = "half-brother" },
    { kind = "sibling", variant = "step", family = "sibling", back = "sibling", n = "stepsibling", f = "stepsister", m = "stepbrother" },
    { kind = "grandparent", family = "relative", back = "grandchild", n = "grandparent", f = "grandmother", m = "grandfather" },
    { kind = "grandchild", family = "relative", back = "grandparent", n = "grandchild", f = "granddaughter", m = "grandson" },
    { kind = "aunt", family = "relative", back = "niece", n = "aunt or uncle", f = "aunt", m = "uncle" },
    { kind = "niece", family = "relative", back = "aunt", n = "niece or nephew", f = "niece", m = "nephew" },
    { kind = "cousin", family = "relative", back = "cousin", n = "cousin" },
    { kind = "parent_in_law", family = "relative", back = "child_in_law", n = "parent-in-law", f = "mother-in-law", m = "father-in-law" },
    { kind = "child_in_law", family = "relative", back = "parent_in_law", n = "child-in-law", f = "daughter-in-law", m = "son-in-law" },
    { kind = "sibling_in_law", family = "relative", back = "sibling_in_law", n = "brother- or sister-in-law", f = "sister-in-law", m = "brother-in-law" },
    { kind = "godparent", family = "relative", back = "godchild", n = "godparent", f = "godmother", m = "godfather" },
    { kind = "godchild", family = "relative", back = "godparent", n = "godchild", f = "goddaughter", m = "godson" },
    { kind = "relative", family = "relative", back = "relative", n = "relative" },
    { kind = "friend", family = "friend", back = "friend", n = "friend" },
    { kind = "friend", variant = "best", family = "friend", back = "friend", n = "best friend" },
    { kind = "neighbour", family = "friend", back = "neighbour", n = "neighbour" },
    { kind = "babysitter", family = "friend", back = "minded", n = "babysitter" },
    -- Whom a babysitter looks after. Kept as the word on the babysitter's side.
    { kind = "minded", family = "friend", back = "babysitter", n = "child to look after" },
}
N.FORMS = FORMS

-- The order in which ties are listed.
local ORDER = {}
for i, f in ipairs(FORMS) do ORDER[f.kind .. (f.variant or "")] = i end

local FORM = {}
for _, f in ipairs(FORMS) do
    FORM[f.kind] = FORM[f.kind] or {}
    FORM[f.kind][f.variant or ""] = f
end
function N.form(kind, variant)
    local of = FORM[kind]
    return of and (of[variant or ""] or of[""]) or nil
end

local function plural(word)
    if word:find(" or ", 1, true) and not word:find("- or ", 1, true) then
        local a, b = word:match("^(.-) or (.+)$")
        return plural(a) .. " and " .. plural(b)
    end
    if word == "brother- or sister-in-law" then return "brothers- and sisters-in-law" end
    local first, rest = word:match("^(.-)(%-in%-law)$")
    if first then return plural(first) .. rest end
    if word:find("child$") then return word .. "ren" end
    if word == "child to look after" then return "children to look after" end
    if word == "wife" then return "wives" end
    return word .. "s"
end
N.plural = plural

-- { word = { form, sex } }: every word a relation's name may keep, and what may be typed for it.
local WORDS = {}
for _, f in ipairs(FORMS) do
    WORDS[f.n] = WORDS[f.n] or { form = f }
    if f.f then WORDS[f.f] = { form = f, sex = "f" } end
    if f.m then WORDS[f.m] = { form = f, sex = "m" } end
end
N.WORDS = WORDS

local TYPED = {}
for word, what in pairs(WORDS) do
    TYPED[word] = what
    TYPED[plural(word)] = what
end
for word, as in pairs({
    mum = "mother", mummy = "mother", mom = "mother", mommy = "mother", mama = "mother", mumma = "mother", dad = "father", daddy = "father", papa = "father",
    granny = "grandmother", gran = "grandmother", grandma = "grandmother", nana = "grandmother", nan = "grandmother", oma = "grandmother", omi = "grandmother",
    grandad = "grandfather", granddad = "grandfather", grandpa = "grandfather", gramps = "grandfather", opa = "grandfather",
    kid = "child", ["step-child"] = "stepchild", ["step-mother"] = "stepmother", ["step-father"] = "stepfather", stepmum = "stepmother", stepmom = "stepmother", stepdad = "stepfather",
    stepparent = "step-parent", ["step-son"] = "stepson", ["step-daughter"] = "stepdaughter", ["step-sister"] = "stepsister", ["step-brother"] = "stepbrother",
    ["brother or sister"] = "sibling", ["half sister"] = "half-sister", ["half brother"] = "half-brother", twin = "sibling", ["twin sister"] = "sister", ["twin brother"] = "brother",
    ["fiancé"] = "partner", ["fiancée"] = "partner", fiance = "partner", fiancee = "partner", spouse = "partner", ["other half"] = "partner",
    auntie = "aunt", aunty = "aunt", ["in-law"] = "parent-in-law", neighbor = "neighbour", ["best mate"] = "best friend", mate = "friend", buddy = "friend",
    grannies = "grandmother", aunties = "aunt", buddies = "friend", nannies = "babysitter",
    nanny = "babysitter", childminder = "babysitter", ["baby-sitter"] = "babysitter", sitter = "babysitter",
}) do
    TYPED[word] = WORDS[as]
    TYPED[plural(word)] = WORDS[as]
end
TYPED["mother in law"], TYPED["father in law"] = WORDS["mother-in-law"], WORDS["father-in-law"]
TYPED["sister in law"], TYPED["brother in law"] = WORDS["sister-in-law"], WORDS["brother-in-law"]
TYPED["daughter in law"], TYPED["son in law"] = WORDS["daughter-in-law"], WORDS["son-in-law"]
-- "Child to look after" is for the list of the panel and is nothing anybody types.
TYPED["child to look after"], TYPED["children to look after"] = nil, nil
N.TYPED = TYPED

-- The word for this form and she or he, nil where the plain kind says it all already.
local function word_of(form, sex)
    return sex and form[sex] or form.n
end
N.word_of = word_of

local function capital(text) return (text:gsub("^%l", string.upper)) end

-- "Mother", "Aunt or uncle", "Looks after"; `many` for more than one of them.
function N.label(form, sex, many)
    if form.kind == "minded" then return "Looks after" end
    local word = word_of(form, sex)
    return capital(many and plural(word) or word)
end

-- ---------------------------------------------------------------------------
-- Rows
-- ---------------------------------------------------------------------------

local FAMILY = { parent_of = "parent", child_of = "parent", partner_of = "partner", sibling_of = "sibling", relative_of = "relative", friend_of = "friend" }
local BACK = { parent_of = "child_of", child_of = "parent_of", partner_of = "partner_of", sibling_of = "sibling_of", relative_of = "relative_of", friend_of = "friend_of" }
N.TYPES = { "parent_of", "child_of", "partner_of", "sibling_of", "relative_of", "friend_of" }
N.BACK = BACK
-- For the same two people these say one thing or the other.
local CLOSE = { parent = true, partner = true, sibling = true }

-- The relation type that says `kind` of the one it comes from.
local function type_of(kind)
    local family = FORM[kind][""].family
    return family == "parent" and (kind == "parent" and "parent_of" or "child_of") or family .. "_of"
end
N.type_of = type_of

-- Whether this word may stand on a relation of this type: "son" is nothing a `parent of` says.
local function fits(what, type)
    return what ~= nil and type_of(what.form.kind) == type
end

local function parts_of(name)
    local out = {}
    for part in tostring(name or ""):gmatch("[^,]+") do
        part = trim(part)
        if part ~= "" then out[#out + 1] = part end
    end
    return out
end

-- The words of ours in a row's name.
local function words_in(row)
    local out = {}
    for _, part in ipairs(parts_of(row.name)) do
        local what = WORDS[part:lower()]
        if fits(what, row.type) then out[#out + 1] = what end
    end
    return out
end

-- Whether a row's name says something in somebody's own words: "best man at our wedding".
local function own_words(row)
    for _, part in ipairs(parts_of(row.name)) do if not fits(WORDS[part:lower()], row.type) then return true end end
    return false
end

-- The row's name with other words of ours: `keep(what)` says which stay, and `add` goes to the end.
local function renamed(row, keep, add)
    local out, there = {}, false
    for _, part in ipairs(parts_of(row.name)) do
        local what = WORDS[part:lower()]
        if not fits(what, row.type) or keep(what) then
            out[#out + 1] = part
            there = there or part:lower() == add
        end
    end
    if add and not there then out[#out + 1] = add end
    return table.concat(out, ", ")
end

local function copy_row(row, name)
    return { id = row.id, type = row.type, from = row.from, to = row.to, name = name or row.name, description = row.description }
end

local function of_pair(row, a, b)
    return row.from == a and row.to == b or row.from == b and row.to == a
end

function N.pair(rows, a, b)
    local out = {}
    for _, row in ipairs(rows) do if of_pair(row, a, b) then out[#out + 1] = row end end
    return out
end

-- The rows with those between two people put through `fn`, which returns the row, another one or
-- nil; `more` are added.
local function changed(rows, a, b, fn, more)
    local out = {}
    for _, row in ipairs(rows) do
        local new = row
        if of_pair(row, a, b) then new = fn(row) or nil end
        if new then out[#out + 1] = new end
    end
    for _, row in ipairs(more or {}) do out[#out + 1] = row end
    return out
end

-- ---------------------------------------------------------------------------
-- The graph
-- ---------------------------------------------------------------------------

local function put(map, a, b, value)
    map[a] = map[a] or {}
    map[a][b] = value
end
local function get(map, a, b) return map[a] and map[a][b] or nil end

local SHE, HE = {}, {}
for word in ("mum mummy mom mommy mama grandma granny gran nana oma omi grandmother"):gmatch("%S+") do SHE[word] = true end
for word in ("dad daddy papa grandpa grandad granddad gramps opa grandfather"):gmatch("%S+") do HE[word] = true end
N.SHE, N.HE = SHE, HE

-- What `a` is to `b`, stored: for each family of types its ties, worded on either side.
local function stored_ties(own, other, family, close_kind)
    local out, at = {}, {}
    local function add(form, sex, from_other)
        local kind, variant = form.kind, form.variant
        if from_other then
            -- "Husband" on his side makes her the wife; a stepson has a step-parent.
            kind = form.back
        end
        local have = at[kind]
        if have then
            have.variant, have.sex = have.variant or variant, have.sex or sex
        else
            have = { kind = kind, variant = variant, sex = sex, stored = true }
            out[#out + 1], at[kind] = have, have
        end
    end
    for _, what in ipairs(own) do add(what.form, what.sex) end
    for _, what in ipairs(other) do add(what.form, nil, true) end
    if #out == 0 then out[1] = { kind = close_kind or family, stored = true } end
    -- "Relative, aunt" is an aunt.
    if #out > 1 and at.relative then
        for i, tie in ipairs(out) do if tie == at.relative then table.remove(out, i) break end end
    end
    return out
end

local function by_order(a, b) return ORDER[a.kind .. (a.variant or "")] < ORDER[b.kind .. (b.variant or "")] end

-- The graph of `rows` between `people`:
--   by      { [id] = person }, place { [id] = position in people }
--   ties    ties[a][b] = what a is to b, stored: a list
--   worked  worked[a][b] = what a is to b, worked out: one tie, or nil
--   raw     the same, without asking whether it is stored in so many words already
--   sex     { [id] = "f" | "m" }, only where somebody said so and nobody said otherwise
function N.graph(rows, people)
    local g = { rows = rows, people = people, by = {}, place = {}, ties = {}, worked = {}, raw = {}, sex = {} }
    for i, p in ipairs(people) do g.by[p.id], g.place[p.id] = p, i end
    local pairs_of, order, said = {}, {}, {}
    local function say(id, sex)
        if sex then said[id] = said[id] == nil and sex or said[id] == sex and sex or "both" end
    end
    for _, row in ipairs(rows) do
        if g.by[row.from] and g.by[row.to] and row.from ~= row.to then
            local family = FAMILY[row.type]
            -- A parent's tie has a direction of its own: from the parent to the child.
            local a, b = row.from, row.to
            if row.type == "child_of" or family ~= "parent" and a > b then a, b = FH.util.swap(a, b) end
            local key = family .. ":" .. a .. ":" .. b
            local one = pairs_of[key]
            if not one then
                one = { family = family, a = a, b = b, words = { [a] = {}, [b] = {} } }
                pairs_of[key], order[#order + 1] = one, one
            end
            for _, what in ipairs(words_in(row)) do
                table.insert(one.words[row.from], what)
                say(row.from, what.sex)
            end
        end
    end
    for _, p in ipairs(people) do
        for word in tostring(p.page_called or ""):lower():gmatch("[^%s,;/]+") do say(p.id, SHE[word] and "f" or HE[word] and "m" or nil) end
    end
    for id, sex in pairs(said) do if sex ~= "both" then g.sex[id] = sex end end
    for _, one in ipairs(order) do
        local a, b, up = one.a, one.b, one.family == "parent"
        for _, way in ipairs({ { a, b, up and "parent" or nil }, { b, a, up and "child" or nil } }) do
            local list = get(g.ties, way[1], way[2]) or {}
            for _, tie in ipairs(stored_ties(one.words[way[1]], one.words[way[2]], one.family, way[3])) do list[#list + 1] = tie end
            table.sort(list, by_order)
            put(g.ties, way[1], way[2], list)
        end
    end
    N.work_out(g)
    return g
end

-- What `a` is to `b` of this kind, stored; any variant.
function N.tie(g, a, b, kind)
    for _, tie in ipairs(get(g.ties, a, b) or {}) do if tie.kind == kind then return tie end end
    return nil
end

-- The same, also where it is only worked out: a parent's parent is a grandparent.
function N.is(g, a, b, kind)
    local worked = get(g.worked, a, b)
    return N.tie(g, a, b, kind) ~= nil or worked ~= nil and worked.kind == kind
end

-- The ids of those who are somebody's `kind`, stored, in the order of the people. With `real`
-- without step-parents, stepchildren and stepsiblings.
function N.of(g, id, kind, real)
    local out = {}
    for _, p in ipairs(g.people) do
        local tie = N.tie(g, p.id, id, kind)
        if tie and not (real and tie.variant == "step") then out[#out + 1] = p.id end
    end
    return out
end

-- Whether the two are parent and child, a couple, or brother and sister in so many words.
local function close(g, a, b)
    for _, tie in ipairs(get(g.ties, a, b) or {}) do if CLOSE[FORM[tie.kind][""].family] then return tie end end
    return nil
end
N.close = close

-- Everything that follows from who is whose parent, partner and sibling. The nearer one
-- counts where two would fit.
function N.work_out(g)
    local kin = { parent = {}, child = {}, partner = {}, sibling = {} }
    for _, p in ipairs(g.people) do
        for kind, of in pairs(kin) do of[p.id] = N.of(g, p.id, kind, true) end
    end
    local function add(a, b, kind, variant)
        if a == b or close(g, a, b) or get(g.raw, a, b) then return end
        put(g.raw, a, b, { kind = kind, variant = variant })
        put(g.raw, b, a, { kind = FORM[kind][""].back, variant = variant })
    end
    local step = {}
    for _, p in ipairs(g.people) do step[p.id] = N.of(g, p.id, "parent") end
    -- A parent in common. Where one of them is only a step-parent, so is the tie.
    for _, real in ipairs({ true, false }) do
        for _, x in ipairs(g.people) do
            for _, y in ipairs(g.people) do
                for _, mine in ipairs(real and kin.parent[x.id] or step[x.id]) do
                    if x.id < y.id and FH.util.contains(real and kin.parent[y.id] or step[y.id], mine) then add(x.id, y.id, "sibling", not real and "step" or nil) end
                end
            end
        end
    end
    -- Stored and worked out ones, without stepsiblings.
    local siblings = {}
    for _, x in ipairs(g.people) do
        siblings[x.id] = {}
        for _, y in ipairs(g.people) do
            local raw = get(g.raw, y.id, x.id)
            if raw and raw.kind == "sibling" and raw.variant ~= "step" or FH.util.contains(kin.sibling[x.id], y.id) then table.insert(siblings[x.id], y.id) end
        end
    end
    local function each(list, fn) for _, id in ipairs(list) do fn(id) end end
    local function round(fn) for _, x in ipairs(g.people) do fn(x.id) end end
    round(function(x) each(kin.parent[x], function(p) each(kin.parent[p], function(q) add(q, x, "grandparent") end) end) end)
    round(function(x) each(kin.parent[x], function(p) each(siblings[p], function(s) add(s, x, "aunt") end) end) end)
    round(function(x) each(kin.parent[x], function(p) each(siblings[p], function(s)
        each(kin.partner[s], function(q) add(q, x, "aunt") end)
        each(kin.child[s], function(c) add(c, x, "cousin") end)
    end) end) end)
    round(function(x) each(kin.partner[x], function(q)
        each(kin.parent[q], function(p) add(p, x, "parent_in_law") end)
        each(siblings[q], function(s) add(s, x, "sibling_in_law") end)
    end) end)
    for a, of in pairs(g.raw) do
        for b, tie in pairs(of) do
            local worded = N.tie(g, a, b, tie.kind)
            if not worded then put(g.worked, a, b, tie) end
        end
    end
end

-- Every tie of somebody, what the other one is to them: { id, tie }, stored ones first and in
-- the order in which they are listed. `wide` adds everything that is worked out, else only the
-- brothers and sisters.
function N.all(g, id, wide)
    local out = {}
    for i, p in ipairs(g.people) do
        local worked = get(g.worked, p.id, id)
        for _, tie in ipairs(get(g.ties, p.id, id) or {}) do
            -- "Relative" says nothing beside what is known.
            if not (tie.kind == "relative" and (worked or close(g, p.id, id))) then out[#out + 1] = { id = p.id, tie = tie, at = i } end
        end
        if worked and (wide or worked.kind == "sibling") then out[#out + 1] = { id = p.id, tie = worked, at = i } end
    end
    table.sort(out, function(a, b)
        if (a.tie.stored or a.tie.kind == "sibling") ~= (b.tie.stored or b.tie.kind == "sibling") then return (a.tie.stored or a.tie.kind == "sibling") == true end
        local x, y = ORDER[a.tie.kind .. (a.tie.variant or "")], ORDER[b.tie.kind .. (b.tie.variant or "")]
        if x ~= y then return x < y end
        return a.at < b.at
    end)
    return out
end

-- She or he of one entry of N.all: what the tie says, or else what is known of the person.
function N.sex(g, one) return one.tie.sex or g.sex[one.id] end

-- The entries of N.all as lines, { label, ids, form, sex, worked }: "Parents Mira, Jonas". `only`
-- leaves out what is worked out ("stored"), or what is not ("worked").
function N.lines(g, id, wide, only)
    local out, at, list = {}, {}, {}
    for _, one in ipairs(N.all(g, id, wide)) do
        if not only or (only == "stored") == (one.tie.stored == true) then list[#list + 1] = one end
    end
    for _, one in ipairs(list) do
        local form = N.form(one.tie.kind, one.tie.variant)
        -- "Aunt Anna · Uncle Tom", where one word for both would be two.
        local key = one.tie.kind .. (one.tie.variant or "") .. (form.n:find(" or ", 1, true) and N.sex(g, one) or "")
        local line = at[key]
        if not line then
            line = { form = form, sexes = {}, ids = {}, worked = not one.tie.stored }
            at[key], out[#out + 1] = line, line
        end
        line.ids[#line.ids + 1] = one.id
        line.sexes[#line.sexes + 1] = N.sex(g, one) or "?"
        line.worked = line.worked and not one.tie.stored
    end
    for _, line in ipairs(out) do
        local sex = line.sexes[1]
        for _, other in ipairs(line.sexes) do if other ~= sex then sex = "?" end end
        line.sex = sex ~= "?" and sex or nil
        line.label = N.label(line.form, line.sex, #line.ids > 1)
    end
    return out
end

-- What somebody is to whom, where nobody has said whether as a mother or a father: { form, ids }, or nil.
function N.unsaid(g, id)
    if g.sex[id] or not g.ties[id] then return nil end
    local first, at = nil, {}
    for _, p in ipairs(g.people) do
        for _, tie in ipairs(get(g.ties, id, p.id) or {}) do
            local form = N.form(tie.kind, tie.variant)
            local rank = form.f and form.kind ~= "partner" and ORDER[form.kind .. (form.variant or "")] or nil
            if rank then
                at[rank] = at[rank] or { form = form, ids = {} }
                table.insert(at[rank].ids, p.id)
                if not first or rank < first then first = rank end
            end
        end
    end
    return first and at[first] or nil
end

-- "Mira", "Mira and Jonas", "Mira, Jonas and Lena".
function N.names(g, ids)
    local out = {}
    for i, id in ipairs(ids) do out[i] = g.by[id].short end
    return FH.shopping.names(out)
end

-- "Mira's mother", "Lena and Theo's babysitter": what somebody is, in the fewest words. The tie
-- to somebody at home before all others, the nearest first, and what is stored before what is not.
-- nil for somebody nobody is tied to.
function N.phrase(g, id)
    local best = nil
    for _, p in ipairs(g.people) do
        local list = {}
        local worked = get(g.worked, id, p.id)
        for _, tie in ipairs(get(g.ties, id, p.id) or {}) do if not (tie.kind == "relative" and worked) then list[#list + 1] = tie end end
        list[#list + 1] = worked
        for _, tie in ipairs(list) do
            local rank = (p.home and 0 or 1000) + (tie.stored and 0 or 100) + ORDER[tie.kind .. (tie.variant or "")]
            if not best or rank < best.rank then
                best = { rank = rank, tie = tie, ids = { p.id } }
            elseif rank == best.rank and #best.ids < 3 then
                best.ids[#best.ids + 1] = p.id
            end
        end
    end
    if not best then return nil end
    if best.tie.kind == "minded" then return "looked after by " .. N.names(g, best.ids) end
    return N.names(g, best.ids) .. "'s " .. word_of(N.form(best.tie.kind, best.tie.variant), best.tie.sex or g.sex[id])
end

-- "Helga is Mira's mother", "Karl and Ute are Jonas's parents".
function N.sentence(who, whose, form, sex)
    local word = word_of(form, sex)
    return FH.shopping.names(who) .. (#who > 1 and " are " or " is ") .. FH.shopping.names(whose) .. "'s " .. (#who > 1 and plural(word) or word)
end

-- ---------------------------------------------------------------------------
-- What a change makes of the rows
-- ---------------------------------------------------------------------------

-- "Yara's child to look after is Theo" is "Yara is Theo's babysitter", and the word stands with her.
-- Returns a, b, form.
function N.turned(a, b, form)
    if form.kind ~= "minded" then return a, b, form end
    return b, a, FORM.babysitter[""]
end

-- Whether all that is said is there already.
function N.known(g, a, b, form, sex)
    local worked = get(g.worked, a, b)
    local tie = N.tie(g, a, b, form.kind) or worked and worked.kind == form.kind and worked or nil
    if not tie then
        -- A relative of some kind is a relative.
        if form.kind ~= "relative" then return false end
        for _, other in ipairs(get(g.ties, a, b) or {}) do if FORM[other.kind][""].family ~= "friend" then return true end end
        return worked ~= nil
    end
    if form.variant and tie.variant ~= form.variant then return false end
    -- "Mother" of one who is a stepmother so far says something new, and "parent" does not.
    if sex and tie.variant ~= form.variant then return false end
    return not sex or (tie.sex or g.sex[a]) == sex
end

-- The rows after "a is b's <form>". What the two are to each other in another way of the same
-- sort (partner, and now brother) goes; N.refuse says so before.
function N.joined(rows, a, b, form, sex)
    local type, close_one = type_of(form.kind), CLOSE[form.family]
    local word = word_of(form, sex)
    -- The plain word of these is what the type says by itself.
    if close_one and not form.variant and not sex then word = nil end
    local there, back, worded = false, false, false
    for _, row in ipairs(N.pair(rows, a, b)) do
        if row.type == type and row.from == a then there = true end
        if row.type == BACK[type] and row.from == b then back = true end
        if FAMILY[row.type] == form.family and #words_in(row) > 0 then worded = true end
    end
    -- A friend without a word is a friend, also when the babysitter comes on top.
    local plain = form.family == "friend" and (there or back) and not worded and form.kind ~= "friend" and "friend" or nil
    local function mine(row)
        return renamed(row, function(what)
            if close_one then return word == nil end
            return what.form.kind ~= form.kind and what.form.kind ~= "relative"
        end, word)
    end
    local out = changed(rows, a, b, function(row)
        if close_one and CLOSE[FAMILY[row.type]] and not (row.type == type and row.from == a or row.type == BACK[type] and row.from == b) then return nil end
        if row.type == type and row.from == a then
            local new = copy_row(row, mine(row))
            if plain then new.name = plain .. (new.name ~= "" and ", " .. new.name or "") end
            return new
        end
        if row.type == BACK[type] and row.from == b then
            if form.kind == "partner" and word and form.variant then
                -- He is her husband now, so she is no girlfriend but his wife.
                local hers = nil
                for _, what in ipairs(words_in(row)) do if what.form.variant ~= form.variant and what.sex then hers = word_of(form, what.sex) end end
                return copy_row(row, renamed(row, function(what) return what.form.variant == form.variant end, hers))
            end
            local other, add = form.kind ~= "partner" and word and form.variant or "", nil
            if close_one and form.kind ~= "partner" and word then
                -- He is her stepfather now, so she is no daughter but a stepdaughter.
                for _, what in ipairs(words_in(row)) do
                    if (what.form.variant or "") ~= other and what.sex then add = word_of(N.form(what.form.kind, form.variant), what.sex) end
                end
            end
            return copy_row(row, renamed(row, function(what)
                if close_one then return word == nil or form.kind == "partner" or (what.form.variant or "") == other end
                return what.form.kind ~= "relative" and not (what.form.kind == form.back and what.form.kind == form.kind and (what.form.variant or "") ~= (form.variant or ""))
            end, add))
        end
        return row
    end)
    if not there then out[#out + 1] = { type = type, from = a, to = b, name = (plain and plain .. ", " or "") .. (word or ""), description = "" } end
    if not back then out[#out + 1] = { type = BACK[type], from = b, to = a, name = "", description = "" } end
    return out
end

-- The rows without "a is b's <kind>": one word and its counterpart, or the tie where nothing else
-- is said by it. What somebody wrote in words of their own stays. `gently` is for a change that nobody
-- asked for: then a description keeps the tie as well, and one without a word of ours is left alone.
function N.parted(rows, a, b, kind, gently)
    local form = FORM[kind][""]
    local type = type_of(kind)
    if not CLOSE[form.family] then
        local named, left, described = false, false, false
        for _, row in ipairs(N.pair(rows, a, b)) do
            if FAMILY[row.type] == form.family then
                for _, what in ipairs(words_in(row)) do
                    if what.form.kind == (row.from == a and kind or form.back) then named = true else left = true end
                end
                described = described or row.description ~= ""
            end
        end
        -- "Relative" may be all that such a tie is to the hub. Then its own words are what goes.
        for _, row in ipairs((named or gently) and N.pair(rows, a, b) or {}) do
            if FAMILY[row.type] == form.family and own_words(row) then left = true end
        end
        if left or gently and described then
            return changed(rows, a, b, function(row)
                if FAMILY[row.type] ~= form.family then return row end
                return copy_row(row, renamed(row, function(what) return what.form.kind ~= (row.from == a and kind or form.back) end))
            end)
        end
    end
    return changed(rows, a, b, function(row)
        local this = row.type == type and row.from == a or row.type == BACK[type] and row.from == b
        return not this and row or nil
    end)
end

-- "Helga is Theo's grandmother" was said before the hub knew that she is Mira's mother. Now it
-- follows, so the word goes from the one tie to the other. `old` is the graph before the change:
-- only what follows since then moves. She or he is never lost: where the word finds no place, it stays.
function N.settled(rows, old, people)
    local g = N.graph(rows, people)
    for _, x in ipairs(people) do
        for _, y in ipairs(people) do
            local raw = get(g.raw, x.id, y.id)
            local now = raw or close(g, x.id, y.id)
            local before = get(old.raw, x.id, y.id) or close(old, x.id, y.id)
            for _, tie in ipairs(now and not before and get(g.ties, x.id, y.id) or {}) do
                if raw and tie.kind == raw.kind or tie.kind == "relative" then
                    local new = N.parted(rows, x.id, y.id, tie.kind, true)
                    local after = N.graph(new, people)
                    for _, id in ipairs({ x.id, y.id }) do
                        if after and after.sex[id] ~= g.sex[id] then
                            new = N.worded(new, after, id, g.sex[id], id == x.id and y.id or x.id)
                            after = new and N.graph(new, people) or nil
                        end
                    end
                    if new then rows, g = new, after end
                end
            end
        end
    end
    return rows
end

-- The rows with she or he said on a tie of `id` that has no word yet, best on the one that leads to
-- `toward`. nil when there is none.
function N.worded(rows, g, id, sex, toward)
    local best = nil
    for _, kind in ipairs({ "parent", "child", "sibling" }) do
        for _, p in ipairs(g.people) do
            local tie = N.tie(g, id, p.id, kind)
            if tie and not tie.sex then
                local leads = close(g, p.id, toward) and 0 or 10
                if not best or leads < best.rank then best = { rank = leads, to = p.id, form = N.form(kind, tie.variant) } end
            end
        end
    end
    return best and sex and N.joined(rows, id, best.to, best.form, sex) or nil
end

-- ---------------------------------------------------------------------------
-- What cannot be
-- ---------------------------------------------------------------------------

-- How many years a parent is older, at least.
N.PARENT_YEARS = 14
-- Who is somebody's parent, partner or sibling is none of these as well.
local NO_CLOSE = { grandparent = true, grandchild = true, aunt = true, niece = true, cousin = true, parent_in_law = true, child_in_law = true, sibling_in_law = true }
local FAMILY_OF = {}
for kind, of in pairs(FORM) do FAMILY_OF[kind] = of[""].family end

local function above(g, a, b, seen)
    seen = seen or {}
    if seen[b] then return false end
    seen[b] = true
    for _, p in ipairs(N.of(g, b, "parent")) do if p == a or above(g, a, p, seen) then return true end end
    return false
end
N.above = above

-- Why "a is b's <form>" cannot be written down: { text, instead = true, turn = true }, or nil. `instead`
-- says that it can be when the other tie goes, `turn` that it may be meant the other way round.
function N.refuse(g, a, b, form, instead)
    local p, q = g.by[a], g.by[b]
    if a == b then return { text = "That is the same person twice." } end
    local function already(tie) return N.sentence({ p.short }, { q.short }, N.form(tie.kind, tie.variant), tie.sex or g.sex[a]) .. " already." end
    local there = close(g, a, b)
    if CLOSE[form.family] and there and there.kind ~= form.kind then
        -- Nobody turns a mother into a wife with one tap.
        local couple = (form.kind == "partner") ~= (there.kind == "partner") and (FAMILY_OF[form.kind] == "parent" or FAMILY_OF[there.kind] == "parent")
        if couple then return { text = already(there) } end
        -- The way out is offered only where it is one.
        if not instead then return { instead = N.refuse(g, a, b, form, true) == nil, text = already(there) } end
    end
    -- An aunt may be the stepmother, too.
    if there and there.variant ~= "step" and NO_CLOSE[form.kind] then return { text = already(there) } end
    -- "Theo is Helga's grandfather", where it is she who is his grandmother.
    if form.back ~= form.kind and not CLOSE[form.family] then
        local ties = { get(g.worked, a, b) }
        for _, tie in ipairs(get(g.ties, a, b) or {}) do ties[#ties + 1] = tie end
        for _, tie in ipairs(ties) do if tie.kind == form.back then return { text = already(tie) } end end
    end
    if form.kind == "grandparent" or form.kind == "grandchild" then
        local old, young = p, q
        if form.kind == "grandchild" then old, young = q, p end
        if above(g, young.id, old.id) then return { text = "That goes round in a circle: " .. old.short .. " comes after " .. young.short .. "." } end
        if old.birthday and young.birthday and old.birthday >= young.birthday then
            return { text = old.short .. " is younger than " .. young.short .. ", so " .. old.short .. " cannot be " .. young.short .. "'s grandparent." }
        end
    end
    if form.family ~= "parent" then return nil end
    local up, down = p, q
    if form.kind == "child" then up, down = q, p end
    if above(g, down.id, up.id) and not (there and instead) then
        return { text = "That goes round in a circle: " .. down.short .. " is " .. up.short .. "'s parent or grandparent already." }
    end
    if not form.variant and up.birthday and down.birthday and up.birthday >= down.birthday then
        return { turn = true, text = up.short .. " is younger than " .. down.short .. ", so " .. up.short .. " cannot be " .. down.short .. "'s parent." }
    end
    local apart = not form.variant and up.birthday and down.birthday and FH.dates.age_on(up.birthday, down.birthday, false) or nil
    if apart and apart < N.PARENT_YEARS then
        return { text = up.short .. " is only " .. (apart < 1 and "months" or apart == 1 and "1 year" or string.format("%d", apart) .. " years") .. " older than " .. down.short .. ", so " .. up.short .. " cannot be " .. down.short .. "'s parent." }
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Role follows
-- ---------------------------------------------------------------------------

-- What somebody outside the home is to it, from the ties: "grandparent", "relative", "friend" or "other".
function N.role(g, id)
    local role = "other"
    for _, p in ipairs(g.people) do
        if p.home and p.id ~= id then
            local list = {}
            for _, tie in ipairs(get(g.ties, id, p.id) or {}) do list[#list + 1] = tie end
            list[#list + 1] = get(g.worked, id, p.id)
            for _, tie in ipairs(list) do
                if p.role == "child" and tie.kind == "grandparent" or p.role ~= "child" and tie.kind == "parent" then return "grandparent" end
                if FORM[tie.kind][""].family ~= "friend" then role = "relative" elseif tie.kind == "friend" and role == "other" then role = "friend" end
            end
        end
    end
    return role
end

-- { [id] = role } for everybody, as the ties say.
function N.roles(g)
    local out = {}
    for _, p in ipairs(g.people) do out[p.id] = N.role(g, p.id) end
    return out
end

-- Whose Role follows from a change, { { id, was, now } }: people outside the home whose Role was
-- "other", or just what the ties said before (`said`, of N.roles). One that was chosen differently
-- stays, one that is missing is asked for, and nobody goes back to "other". `chosen` are those whose Role
-- is being said right now, { [id] = true }.
function N.follow(said, g, chosen)
    local out = {}
    for _, p in ipairs(g.people) do
        if not p.home and type(p.role) == "string" and p.role ~= "" and not (chosen and chosen[p.id]) then
            local now = N.role(g, p.id)
            if now ~= p.role and now ~= "other" and now ~= said[p.id] and (p.role == "other" or p.role == said[p.id]) then out[#out + 1] = { id = p.id, was = p.role, now = now } end
        end
    end
    return out
end

-- Whether somebody belongs to the family: by Role, or by a tie to somebody at home.
function N.is_family(g, p)
    if p.home or p.role == "grandparent" or p.role == "relative" then return true end
    local role = N.role(g, p.id)
    return role == "grandparent" or role == "relative"
end

-- ---------------------------------------------------------------------------
-- Reading from the host
-- ---------------------------------------------------------------------------

-- Relations need the editor's role on the host, while a "user" may write entries.
function N.can_edit(ctx)
    local p = type(ctx) == "table" and ctx.principal or nil
    return p == nil or p.role == "editor" or p.role == "admin"
end

function N.can_read() return mah.db.list_group_relations ~= nil end

-- Whether setup has made the type that keeps this kind.
function N.has_type(env, kind)
    local types = env.tax.relation_types or {}
    local type = type_of(kind)
    return types[type] ~= nil and types[BACK[type]] ~= nil
end

-- All rows between the people of `env`, or nil and why.
local function read_rows(env)
    local ids, key_of, here = {}, {}, {}
    for _, key in ipairs(N.TYPES) do
        local id = (env.tax.relation_types or {})[key]
        if id and not key_of[id] then ids[#ids + 1], key_of[id] = id, key end
    end
    for _, p in ipairs(env.people) do here[p.id] = true end
    if #ids == 0 then return {} end
    local out, offset = {}, 0
    while true do
        local rows, err = mah.db.list_group_relations({ relation_types = ids, limit = 100, offset = offset })
        if not rows then return nil, tostring(err or "unknown error") end
        for _, row in ipairs(rows) do
            local type = key_of[row.relation_type_id]
            if type and here[row.from_group_id] and here[row.to_group_id] and row.from_group_id ~= row.to_group_id then
                out[#out + 1] = { id = row.id, type = type, from = row.from_group_id, to = row.to_group_id, name = row.name or "", description = row.description or "" }
            end
        end
        offset = offset + 100
        if #rows < 100 or offset >= 5000 then return out end
    end
end

-- The graph for this request, read once. nil on a host that cannot tell, and nil with a
-- text when reading failed.
function N.fetch(env)
    if not N.can_read() then return nil end
    if env.kin == nil then
        local rows, err = read_rows(env)
        env.kin = rows and { graph = N.graph(rows, env.people) } or { error = err }
    end
    return env.kin.graph, env.kin.error
end

-- After a change, or when somebody has joined the people.
function N.forget(env) env.kin = nil end

-- The age somebody has, or nil.
function N.age(p, today)
    return p.birthday and FH.dates.age_on(p.birthday, today, false) or nil
end

-- Whether `p` can be a parent of `child`, as far as the birthdays say.
function N.could_be_parent(p, child, today)
    local a, b = N.age(p, today), N.age(child, today)
    if a and b then return a - b >= N.PARENT_YEARS end
    return not a or a >= N.PARENT_YEARS
end

-- Whether it is worth asking. Of two grown-ups at home only their birthdays can tell: Jonas is
-- "Papa" there because the children call him so.
local GROWN_UP = { parent = true, partner = true }
function N.may_be_parent(p, child, today)
    if GROWN_UP[p.role] and GROWN_UP[child.role] and not (N.age(p, today) and N.age(child, today)) then return false end
    return N.could_be_parent(p, child, today)
end

-- "1 2", for the keys under which something is remembered of several.
function N.key(...)
    local ids = { ... }
    table.sort(ids)
    for i, id in ipairs(ids) do ids[i] = U.int(id) end
    return table.concat(ids, "-")
end
