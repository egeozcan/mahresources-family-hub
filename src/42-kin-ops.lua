-- What the hub does about who belongs to whom: the ops behind the questions, the panel and
-- the typed lines (FH.kin, src/41-kin.lua), and the writing of relations.
--
--   relate     "person_id is of's kind", one or several on either side
--   unrelate   takes away one word, or the tie
--   kin_back   undoes either of them
--   kin_home   who lives here, and what somebody is in this home
--   kin_skip   does not ask again, or not today

local N, A, U = FH.kin, FH.actions, FH.ui
local D = FH.dates

N.ASKED, N.TODAY = "kin_asked", "kin_today:"
-- How many people one tap or one line can be about, on either side.
local MOST = 20

-- The graph, or a refusal.
local function need(env)
    if not N.can_edit(env.ctx) then A.fail("Only editors can change who belongs to whom.") end
    if not N.can_read() then A.fail("This mahresources cannot tell the hub yet who belongs to whom. Update it first.") end
    local g, err = N.fetch(env)
    if not g then A.fail("Who belongs to whom could not be read: " .. tostring(err)) end
    return g
end

local function listed(v)
    if type(v) == "table" then return v end
    if v == nil or v == "" then return {} end
    return { v }
end

local function refuse(message, offer, field) error({ user = message, offer = offer, field = field }, 0) end

-- ---------------------------------------------------------------------------
-- Writing relations
-- ---------------------------------------------------------------------------

-- A relation and its mirror belong together: the host makes and deletes them at once.
local function couple_of(row)
    local type, a, b = row.type, row.from, row.to
    if type == "child_of" or type ~= "parent_of" and a > b then a, b = FH.util.swap(a, b) end
    if type == "child_of" then type = "parent_of" end
    return type .. ":" .. U.int(a) .. ":" .. U.int(b)
end

local function by_couple(rows)
    local out = {}
    for _, row in ipairs(rows) do
        local key = couple_of(row)
        out[key] = out[key] or {}
        table.insert(out[key], row)
    end
    return out
end

local function signs(rows)
    local out = {}
    for i, row in ipairs(rows) do out[i] = table.concat({ row.type, U.int(row.from), row.name or "", row.description or "" }, "\1") end
    table.sort(out)
    return table.concat(out, "\2")
end

-- Makes the relations of one couple on the host what `want` says. A name cannot be cleared there,
-- so what loses its name is made anew.
local function write_couple(types, have, want)
    local patches, used, fine = {}, {}, #have == #want
    for _, row in ipairs(want) do
        local hit = nil
        for i, old in ipairs(have) do
            if not hit and not used[i] and old.type == row.type and old.from == row.from then hit, used[i] = old, true end
        end
        if not hit or (row.name or "") == "" and hit.name ~= "" then
            fine = false
        elseif hit.name ~= row.name or hit.description ~= (row.description or "") then
            patches[#patches + 1] = { id = hit.id, name = row.name, description = row.description or "" }
        end
    end
    if fine then
        for _, one in ipairs(patches) do A.must(mah.db.patch_group_relation(one)) end
        return
    end
    -- The mirrors go along with the first.
    for _, old in ipairs(have) do
        if old.type == have[1].type and old.from == have[1].from then A.must(mah.db.delete_group_relation(old.id)) end
    end
    if #want == 0 then return end
    -- The one with a word is made, and its mirror comes without.
    local lead = want[1]
    for _, row in ipairs(want) do if (lead.name or "") == "" and (row.name or "") ~= "" then lead = row end end
    local front, mirror = {}, {}
    for _, row in ipairs(want) do table.insert(row.type == lead.type and row.from == lead.from and front or mirror, row) end
    for i = 1, math.max(#front, #mirror) do
        local row = front[i] or { name = "", description = "" }
        A.must(mah.db.create_group_relation({ from_group_id = lead.from, to_group_id = lead.to, relation_type_id = types[lead.type], name = row.name, description = row.description }))
    end
    local worded = {}
    for _, row in ipairs(mirror) do if (row.name or "") ~= "" or (row.description or "") ~= "" then worded[#worded + 1] = row end end
    if #worded == 0 then return end
    local made = A.must(mah.db.list_group_relations({ from_group_id = lead.to, to_group_id = lead.from, relation_types = { types[N.BACK[lead.type]] }, limit = 100 }))
    for i, row in ipairs(worded) do
        if made[i] then A.must(mah.db.patch_group_relation({ id = made[i].id, name = row.name, description = row.description or "" })) end
    end
end

local function write_pair(env, have, want)
    local types, before, after = env.tax.relation_types or {}, by_couple(have), by_couple(want)
    local keys = {}
    for key in pairs(before) do keys[key] = true end
    for key in pairs(after) do keys[key] = true end
    for _, key in ipairs(FH.util.sorted_keys(keys)) do
        local old, new = before[key] or {}, after[key] or {}
        if signs(old) ~= signs(new) then write_couple(types, old, new) end
    end
end

-- Rows as an undo keeps them: without ids, which a row that is made anew does not keep.
local function plain(rows)
    local out = {}
    for i, row in ipairs(rows) do out[i] = { type = row.type, from = row.from, to = row.to, name = row.name or "", description = row.description or "" } end
    return out
end

-- Writes the difference between the graph and `rows`. Returns the graph as it is now, and what an
-- undo needs to know: { { a, b, was, now } }.
local function write(env, g, rows)
    local places, order = {}, {}
    for _, list in ipairs({ g.rows, rows }) do
        for _, row in ipairs(list) do
            local a, b = math.min(row.from, row.to), math.max(row.from, row.to)
            local key = U.int(a) .. ":" .. U.int(b)
            if not places[key] then places[key], order[#order + 1] = { a = a, b = b }, key end
        end
    end
    local touched = {}
    for _, key in ipairs(order) do
        local one = places[key]
        local have, want = N.pair(g.rows, one.a, one.b), N.pair(rows, one.a, one.b)
        if signs(have) ~= signs(want) then
            write_pair(env, have, want)
            touched[#touched + 1] = { a = one.a, b = one.b, was = plain(have) }
        end
    end
    N.forget(env)
    local now = need(env)
    for _, one in ipairs(touched) do one.now = plain(N.pair(now.rows, one.a, one.b)) end
    return now, touched
end

-- ---------------------------------------------------------------------------
-- Who is meant
-- ---------------------------------------------------------------------------

-- The people behind ids and names, { { person } or { name } }: a name nobody has yet is somebody new.
-- `strict` is for the panel, where "Somebody new" was chosen on purpose.
local function refs(ids, names, env)
    local out, seen, strict = {}, {}, false
    local function add(p)
        if not seen[p.id] then out[#out + 1], seen[p.id] = { person = p }, true end
    end
    for _, v in ipairs(listed(ids)) do
        if v == "new" then strict = true else add(A.person(v, env) or refuse("Choose who it is first.", nil, "person_id")) end
    end
    for _, v in ipairs((strict or type(ids) ~= "string") and listed(names) or {}) do
        local name = A.text(v)
        -- "emil", typed with one thumb.
        if strict then name = name:gsub("^%l", string.upper) end
        if name ~= "" then
            local there, several = N.named(env, name)
            if strict then
                for _, p in ipairs(env.people) do if p.name:lower() == name:lower() then there = p end end
                if there or several then
                    there = there or several[1]
                    refuse(there.short .. " is in the hub already. Choose " .. there.short .. " from the list.", nil, "name")
                end
            elseif several then
                refuse("There is more than one " .. A.brief(name) .. ". Write the whole name.")
            end
            if there then add(there) elseif not seen[name:lower()] then out[#out + 1], seen[name:lower()] = { name = name }, true end
        end
    end
    if strict and #out == 0 then refuse("What is the name?", nil, "name") end
    if #out > MOST then A.fail("That is too many people at once.") end
    return out
end

-- Makes somebody a person of the hub. Outside the home, until somebody says otherwise.
local function create(env, name)
    local row = A.create_group(env.tax, "person", { name = name, meta = { role = "other" } })
    -- An op is one transaction, and a query does not see yet what that has written: the row stays at hand.
    local p = { id = row.id, name = name, short = U.first_name(name), role = "other", home = false, row = { id = row.id, name = name, meta = { role = "other" } } }
    for _, other in ipairs(env.people) do if other.short == p.short then p.short = name end end
    env.people[#env.people + 1] = p
    return p
end

local function set_role(env, id, role)
    local p = A.person(id, env)
    local undo = A.set_meta("group", p.row or A.entry("group", id, "person", env.tax), { role = role })
    p.role, p.home = role, role == "parent" or role == "partner" or role == "child"
    return undo
end

local ROLE = { parent = "parent", child = "child", partner = "partner", grandparent = "grandparent", relative = "relative", friend = "friend", other = "other" }
local COUNTS_AS = { grandparent = "a grandparent", relative = "a relative", friend = "a friend" }

-- ---------------------------------------------------------------------------
-- One a day
-- ---------------------------------------------------------------------------

local function today_key(env)
    local me = A.me_key(env.ctx)
    return N.TODAY .. (me and me:match("%d+") or "0")
end

-- Whether the hub may ask something on Today.
function N.may_ask_today(env)
    local from = mah.kv.get(today_key(env))
    return not (type(from) == "string" and D.parse(from) and from > env.today)
end

local function rest(env, days)
    local key = today_key(env)
    local was = mah.kv.get(key)
    mah.kv.set(key, D.add(env.today, days))
    return { op = "kin_skip", today = true, off = true, was = type(was) == "string" and was or nil }
end

-- What was answered on Today is enough for the day. Adds that to the undo of `out`.
local function answered(args, env, out)
    if args.from ~= "today" then return out end
    local ops = out.undo and (out.undo.op == "undo_all" and out.undo.ops or { out.undo }) or {}
    ops[#ops + 1] = rest(env, 1)
    out.undo = { op = "undo_all", ops = ops }
    return out
end

-- ---------------------------------------------------------------------------
-- relate
-- ---------------------------------------------------------------------------

local function relate(kind, who, whose, more)
    local op = { op = "relate", kind = kind, person_id = who, of = whose }
    for k, v in pairs(more or {}) do op[k] = v end
    return op
end
N.relate_op = relate

local function capital(text) return (text:gsub("^%l", string.upper)) end

-- What somebody who has just been added may be at home, or nil: "Ben lives here".
local function lives_as(g, id)
    local at = {}
    for _, p in ipairs(g.people) do
        for _, kind in ipairs(p.home and { "partner", "child", "parent", "sibling" } or {}) do
            local tie = N.tie(g, id, p.id, kind) or g.worked[id] and g.worked[id][p.id]
            if tie and tie.kind == kind then at[kind .. (p.role == "child" and "_kid" or "")] = true end
        end
    end
    if at.child or at.sibling_kid then return "child" end
    if at.parent_kid then return "parent" end
    return at.partner and "partner" or nil
end

-- Whether somebody has fewer than two parents, without the step-parents.
local function has_room(g, id) return #N.of(g, id, "parent", true) < 2 end

-- The one thing that is worth offering after "a is b's <form>": { offer, ask }, the first that fits.
local function next_offer(env, g, who, whose, form, sex, made)
    local a, by = who[1], g.by
    for _, id in ipairs(made) do
        local role = lives_as(g, id)
        if role then return { offer = { label = by[id].short .. " lives here", op = { op = "kin_home", person_id = id, role = role } } } end
    end
    if form.kind == "grandparent" or form.kind == "grandchild" then
        -- Whose side is it? The parents in between.
        local up, down, out = form.kind == "grandparent" and who or whose, form.kind == "grandparent" and whose[1] or a, {}
        local parents, open = N.of(g, down, "parent", true), {}
        for _, id in ipairs(up) do
            local known = false
            -- And her great-grandchild's parents are her grandchildren, not her children.
            for _, p in ipairs(parents) do known = known or N.is(g, id, p, "parent") or N.is(g, id, p, "grandparent") end
            if not known then open[#open + 1] = id end
        end
        up = open
        for _, p in ipairs(#up > 0 and parents or {}) do
            local fine = #up + #N.of(g, p, "parent", true) <= 2
            for _, id in ipairs(up) do fine = fine and not N.close(g, id, p) and N.could_be_parent(by[id], by[p], env.today) or false end
            if fine then out[#out + 1] = { label = by[p].short .. "'s side", op = relate(N.word_of(N.form("parent"), #up == 1 and g.sex[up[1]] or nil), up, p) } end
        end
        if #out > 0 then return { offer = { choices = out }, ask = "Whose side?" } end
    end
    if #who == 1 and (form.kind == "parent_in_law" or form.kind == "child_in_law") then
        local up, down = form.kind == "parent_in_law" and a or whose[1], form.kind == "parent_in_law" and whose[1] or a
        for _, q in ipairs(N.of(g, down, "partner")) do
            if not N.close(g, up, q) and has_room(g, q) then
                local word = N.word_of(N.form("parent"), g.sex[up])
                return { offer = { label = by[q].short .. "'s " .. word, op = relate(word, up, q) } }
            end
        end
    end
    local up, kids = form.kind == "parent" and who or whose, form.kind == "parent" and whose or who
    if #up == 1 and (form.kind == "parent" or form.kind == "child") and not form.variant then
        for _, q in ipairs(N.of(g, up[1], "partner")) do
            local open = {}
            for _, c in ipairs(kids) do
                if not N.close(g, q, c) and has_room(g, c) and N.could_be_parent(by[q], by[c], env.today) then open[#open + 1] = c end
            end
            if #open > 0 then return { offer = { label = by[q].short .. " too", op = relate("parent", q, open) } } end
        end
    end
    if #who == 1 and #whose == 1 and form.kind == "sibling" and not form.variant then
        local x, y = a, whose[1]
        if #N.of(g, x, "parent") > 0 then x, y = FH.util.swap(x, y) end
        local parents = N.of(g, y, "parent", true)
        if #N.of(g, x, "parent") == 0 and #parents > 0 then return { offer = { label = "Same parents", op = relate("parent", parents, x) } } end
    end
    if #who == 1 and form.f and not sex and not g.sex[a] then
        return { ask = capital(form.f) .. " or " .. form.m .. "?", offer = { choices = {
            { label = capital(form.f), op = relate(form.f, a, whose[1]) }, { label = capital(form.m), op = relate(form.m, a, whose[1]) },
        } } }
    end
    return {}
end

local function shorts(g, ids)
    local out = {}
    for i, id in ipairs(ids) do out[i] = g.by[id].short end
    return out
end

-- "Helga is Mira's mother": in the words the hub has for it by now.
local function told(g, who, whose, form, sex)
    local all = sex or g.sex[who[1]]
    for _, id in ipairs(who) do if not sex and g.sex[id] ~= all then all = nil end end
    return N.sentence(shorts(g, who), shorts(g, whose), form, all)
end

-- The people on both sides of a tie as ids, the right way round: { who, whose, form, sex }, or a
-- refusal. `whom` and `of` are those of `refs`, with ids for everybody. With `both` the word is for either side.
local function sides(whom, of, what, both)
    local who, whose = {}, {}
    for i, one in ipairs(whom) do who[i] = one.person.id end
    for i, one in ipairs(of) do whose[i] = one.person.id end
    if what.form.kind == "minded" then return { who = whose, whose = who, form = N.form("babysitter") } end
    return { who = who, whose = whose, form = what.form, sex = what.sex, both = both }
end

-- Why it cannot be, with a way on where there is one, as { user, offer }; nil when it can.
function N.why_not(g, one, instead)
    for _, a in ipairs(one.who) do
        for _, b in ipairs(one.whose) do
            local no = N.refuse(g, a, b, one.form, instead)
            if no then
                local alone, offer = #one.who == 1 and #one.whose == 1, nil
                local word = N.word_of(one.form, one.sex or g.sex[a])
                if no.instead then
                    offer = { label = alone and "Make " .. g.by[a].short .. " " .. g.by[b].short .. "'s " .. word .. " instead" or "Change it", op = relate(N.word_of(one.form, one.sex), one.who, one.whose, { instead = true }) }
                elseif no.turn and alone then
                    local up, down = a, b
                    if one.form.kind == "child" then up, down = b, a end
                    if not N.refuse(g, up, down, N.form("child")) then offer = { label = g.by[up].short .. " is " .. g.by[down].short .. "'s child", op = relate("child", up, down) } end
                end
                return { user = no.text, offer = offer }
            end
        end
    end
    return nil
end

-- Every couple that such a sentence is about, { a, b }: "Lena and Theo are sisters" has two.
local function couples_of(one)
    local out = {}
    for _, a in ipairs(one.who) do
        for _, b in ipairs(one.whose) do
            out[#out + 1] = { a, b }
            if one.both then out[#out + 1] = { b, a } end
        end
    end
    return out
end

function N.all_known(g, one)
    for _, two in ipairs(couples_of(one)) do if not N.known(g, two[1], two[2], one.form, one.sex) then return false end end
    return true
end

-- Those who were added, as they are now: whoever has become somebody else since is not taken away.
local function as_made(g, made)
    local out = {}
    for i, id in ipairs(made) do out[i] = { id = id, name = g.by[id].name, role = g.by[id].role } end
    return out
end

A.op("relate", function(args, env)
    local g = need(env)
    local what = type(args.kind) == "string" and N.WORDS[args.kind:lower()]
    if not what then A.fail("Choose what they are to each other first.") end
    if not N.has_type(env, what.form.kind) then A.fail("Setup has to run again before this works. Ask an administrator.") end
    local whom, of = refs(args.person_id, args.name, env), refs(args.of, args.of_name, env)
    if #whom == 0 then refuse("Choose who it is first.", nil, "person_id") end
    if args.most == 2 and #whom > 2 then A.fail("Tick one or two.") end
    if #of == 0 then A.fail("Choose whose " .. N.word_of(what.form, what.sex) .. " that is first.") end
    -- What cannot be is said before anybody is added.
    local function known_ones(list)
        local out = {}
        for _, one in ipairs(list) do if one.person then out[#out + 1] = one end end
        return out
    end
    local here = sides(known_ones(whom), known_ones(of), what)
    local no = N.why_not(g, here, args.instead == true)
    if no then error(no, 0) end
    local made = {}
    for _, list in ipairs({ whom, of }) do
        for _, one in ipairs(list) do
            if not one.person then
                -- Named on both sides, it is one and the same.
                one.person = N.named(env, one.name) or create(env, one.name)
                if one.person.role == "other" and not g.by[one.person.id] then made[#made + 1] = one.person.id end
            end
        end
    end
    if #made > 0 then g = N.graph(g.rows, env.people) end
    local one = sides(whom, of, what, args.both == true)
    no = N.why_not(g, one, args.instead == true)
    if no then error(no, 0) end
    if #made == 0 and N.all_known(g, one) then
        local offer = next_offer(env, g, one.who, one.whose, one.form, one.sex, made)
        return answered(args, env, { message = "The hub knows that already: " .. told(g, one.who, one.whose, one.form, one.sex) .. "." .. (offer.ask and " " .. offer.ask or ""), offer = offer.offer })
    end

    local rows, now = g.rows, g
    for _, two in ipairs(couples_of(one)) do
        local a, b = two[1], two[2]
        if not N.known(now, a, b, one.form, one.sex) then
            -- "Lena is Theo's sister", and that they are brother and sister follows already: only she is new.
            -- So with a grandmother, who is somebody's mother then.
            local raw = now.worked[a] and now.worked[a][b]
            local worded = raw and raw.kind == one.form.kind and (raw.variant or "") == (one.form.variant or "") and one.sex and N.worded(rows, now, a, one.sex, b)
            rows = worded or N.joined(rows, a, b, one.form, one.sex)
            now = N.graph(rows, env.people)
        end
    end
    rows = N.settled(rows, g, env.people)
    now = N.graph(rows, env.people)
    local follows = N.follow(N.roles(g), now)
    local after, pairs_now = write(env, g, rows)
    local roles, says = {}, {}
    for _, p in ipairs(follows) do
        local new = FH.util.contains(made, p.id)
        set_role(env, p.id, p.now)
        if not new then
            roles[#roles + 1] = p
            says[#says + 1] = after.by[p.id].short .. " counts as " .. COUNTS_AS[p.now] .. " now."
        end
    end
    -- "Karl and Ute are new in the hub, as grandparents."
    local alike, order = {}, {}
    for _, id in ipairs(made) do
        local as = after.by[id].role
        if not alike[as] then alike[as], order[#order + 1] = {}, as end
        table.insert(alike[as], after.by[id].short)
    end
    for i, as in ipairs(order) do
        local single, counts = #alike[as] == 1, COUNTS_AS[as]
        table.insert(says, i, FH.shopping.names(alike[as]) .. (single and " is" or " are") .. " new in the hub" .. (counts and ", as " .. (single and counts or counts:gsub("^a ", "") .. "s") or "") .. ".")
    end
    -- Who is counted anew is worth a word, and not a list of them.
    while #says > math.max(2, #made) do table.remove(says) end
    local offer = next_offer(env, after, one.who, one.whose, one.form, one.sex, made)
    local message = told(after, one.who, one.whose, one.form, one.sex) .. " now."
    if #says > 0 then message = message .. " " .. table.concat(says, " ") end
    return answered(args, env, { message = message .. (offer.ask and " " .. offer.ask or ""), offer = offer.offer,
        undo = { op = "kin_back", pairs = pairs_now, made = #made > 0 and as_made(after, made) or nil, roles = #roles > 0 and roles or nil } })
end)

A.op("unrelate", function(args, env)
    local g = need(env)
    local what = type(args.kind) == "string" and N.WORDS[args.kind:lower()]
    local a, b = A.person(args.person_id, env), A.person(args.of, env)
    if not what or not a or not b then A.fail("That could not be read. Reload the page.") end
    local from, to, form = N.turned(a.id, b.id, what.form)
    local tie = N.tie(g, from, to, form.kind)
    if not tie then A.fail("That is not there any more. Reload the page.") end
    local said = N.sentence({ g.by[from].short }, { g.by[to].short }, N.form(tie.kind, tie.variant), tie.sex or g.sex[from]):gsub(" is ", " is not ", 1) .. " any more."
    local after, pairs_now = write(env, g, N.parted(g.rows, from, to, form.kind))
    local still = after.worked[from] and after.worked[from][to]
    if still and still.kind == form.kind then
        said = "Removed. " .. N.sentence({ g.by[from].short }, { g.by[to].short }, N.form(still.kind, still.variant), after.sex[from]):gsub(" is ", " is still ", 1) .. ", because of whose children they are."
    end
    return { message = said, undo = { op = "kin_back", pairs = pairs_now } }
end)

-- ---------------------------------------------------------------------------
-- And back
-- ---------------------------------------------------------------------------

local MOVED_ON = "That was changed again in the meantime, so it was not undone."

-- The rows of an undo came back from the browser: only what it was given is taken.
local function given(list, a, b)
    local out = {}
    for i, row in ipairs(type(list) == "table" and list or {}) do
        local fine = i <= MOST and type(row) == "table" and N.BACK[row.type] and type(row.name) == "string" and type(row.description) == "string"
            and #row.name <= 2000 and #row.description <= 200000 and (row.from == a and row.to == b or row.from == b and row.to == a)
        if not fine then A.fail("That cannot be undone here.") end
        out[i] = { type = row.type, from = row.from, to = row.to, name = row.name, description = row.description }
    end
    return out
end

-- Whether anything hangs on somebody who was just added.
local function untouched(env, p, one)
    local id = p.id
    local row = A.entry("group", id, "person", env.tax)
    -- The Role as it is now: a query does not see what this undo has just put back.
    if row.name ~= one.name or (p.role or "") ~= one.role then return false end
    for key in pairs(row.meta) do if key ~= "role" then return false end end
    if (row.description or "") ~= "" then return false end
    for _, query in ipairs({ "type = note AND (owner = %d OR groups = %d)", "type = resource AND (owner = %d OR groups = %d)", "type = group AND parent = %d" }) do
        local found = mah.db.mrql_query((query:gsub("%%d", U.int(id))), { limit = 1, scope = "global" })
        if not found or #(found.items or {}) > 0 then return false end
    end
    return #A.must(mah.db.list_group_relations({ group_id = id, limit = 1 })) == 0
end

A.op("kin_back", function(args, env)
    local g = need(env)
    local rows = g.rows
    if type(args.pairs) ~= "table" or #args.pairs > 400 then A.fail("That cannot be undone here.") end
    for _, one in ipairs(args.pairs) do
        local a, b = type(one) == "table" and A.person(one.a, env), type(one) == "table" and A.person(one.b, env)
        if not a or not b then A.fail("That cannot be undone here.") end
        if signs(N.pair(rows, a.id, b.id)) ~= signs(given(one.now, a.id, b.id)) then A.fail(MOVED_ON) end
        local kept = {}
        for _, row in ipairs(rows) do if not (row.from == a.id and row.to == b.id or row.from == b.id and row.to == a.id) then kept[#kept + 1] = row end end
        for _, row in ipairs(given(one.was, a.id, b.id)) do kept[#kept + 1] = row end
        rows = kept
    end
    write(env, g, rows)
    for _, one in ipairs(type(args.roles) == "table" and args.roles or {}) do
        local p = type(one) == "table" and ROLE[one.was] and A.person(one.id, env)
        -- Who was given another Role by hand since then keeps it.
        if p and p.role == one.now then set_role(env, p.id, one.was) end
    end
    local stays = {}
    for i, one in ipairs(type(args.made) == "table" and args.made or {}) do
        local p = i <= 2 * MOST and type(one) == "table" and A.person(one.id, env)
        if p and untouched(env, p, one) then
            A.must(mah.db.delete_group(p.id))
            for k, other in ipairs(env.people) do if other.id == p.id then table.remove(env.people, k) break end end
            N.forget(env)
        elseif p then
            stays[#stays + 1] = p.short
        end
    end
    local says = #stays > 0 and " " .. FH.shopping.names(stays) .. (#stays == 1 and " stays" or " stay") .. " in the hub, because something was changed since." or nil
    return { message = "Undone." .. (says or ""), stays = says }
end)

-- ---------------------------------------------------------------------------
-- Who lives here
-- ---------------------------------------------------------------------------

local LIVES_AS = { parent = "a parent", partner = "a partner", child = "a child" }

A.op("kin_home", function(args, env)
    local g = need(env)
    local said, ops, chosen = N.roles(g), {}, {}
    local message, offer
    if args.person_id then
        local p, role = A.person(args.person_id, env), ROLE[args.role]
        if not p or not role then A.fail("Choose what " .. (p and p.short or "that person") .. " is first.") end
        if p.role ~= role then ops[1] = set_role(env, p.id, role) end
        chosen[p.id] = true
        message = p.short .. (LIVES_AS[role] and " lives here, as " .. LIVES_AS[role] or COUNTS_AS[role] and " is " .. COUNTS_AS[role] .. " and does not live here" or " does not live here") .. "."
    else
        local as, asked, home = {}, {}, {}
        for _, list in ipairs({ { args.children, "child" }, { args.grown, "parent" } }) do
            for _, id in ipairs(listed(list[1])) do
                local p = A.person(id, env)
                if p and as[p.id] and as[p.id] ~= list[2] then A.fail(p.short .. " is ticked twice. Choose one of the two.") end
                if p and not as[p.id] then as[p.id], home[#home + 1] = list[2], p end
            end
        end
        for _, id in ipairs(listed(args.asked)) do
            local p = A.person(id, env)
            if p and (p.role or "") == "" then asked[#asked + 1] = p end
        end
        if #home == 0 and args.nobody ~= true then A.fail("Tick who lives here first.") end
        if #home == 0 and #asked == 0 then A.fail("That was answered already. Reload the page.") end
        local child = false
        for _, p in ipairs(env.people) do child = child or p.role == "child" or as[p.id] == "child" end
        for _, p in ipairs(home) do ops[#ops + 1] = set_role(env, p.id, as[p.id] == "parent" and not child and "partner" or as[p.id]) end
        g = N.graph(g.rows, env.people)
        for _, p in ipairs(asked) do chosen[p.id] = true end
        for _, p in ipairs(asked) do if not as[p.id] then ops[#ops + 1] = set_role(env, p.id, N.role(g, p.id)) end end
        local names = {}
        for _, p in ipairs(#home > 0 and env.people or asked) do if #home == 0 or as[p.id] then names[#names + 1] = p.short end end
        message = FH.shopping.names(names) .. (#home > 0 and (#names == 1 and " lives here." or " live here.") or (#names == 1 and " does not live here." or " do not live here."))
    end
    -- Who belongs to somebody that lives here now.
    g = N.graph(g.rows, env.people)
    for _, one in ipairs(N.follow(said, g, chosen)) do ops[#ops + 1] = set_role(env, one.id, one.now) end
    local p = args.person_id and A.person(args.person_id, env)
    -- "Emma is Mira's daughter", and she lives here now: Jonas may be her father.
    if p and p.role == "child" then
        local now = N.graph(g.rows, env.people)
        local parents = N.of(now, p.id, "parent", true)
        for _, id in ipairs(#parents == 1 and N.of(now, parents[1], "partner") or {}) do
            local other = now.by[id]
            if not offer and other.home and not N.close(now, id, p.id) and N.could_be_parent(other, p, env.today) then
                offer = { label = other.short .. " is " .. p.short .. "'s parent, too", op = relate("parent", id, p.id) }
            end
        end
    end
    return answered(args, env, { message = message, offer = offer, undo = #ops > 0 and { op = "undo_all", ops = ops } or nil })
end)

-- ---------------------------------------------------------------------------
-- Not again, and not today
-- ---------------------------------------------------------------------------

-- { [key] = true }: what was answered with "No", or is not to be asked any more.
function N.asked()
    local asked = mah.kv.get(N.ASKED)
    return type(asked) == "table" and asked or {}
end

A.op("kin_skip", function(args, env)
    if not N.can_edit(env.ctx) then A.fail("Only editors can change who belongs to whom.") end
    if args.today == true then
        if args.off == true then
            local was = type(args.was) == "string" and D.parse(args.was) and args.was or nil
            if was then mah.kv.set(today_key(env), was) else mah.kv.delete(today_key(env)) end
            return { message = "Undone." }
        end
        return { message = "The hub asks again in a week. On People you can answer at any time.", undo = rest(env, 7) }
    end
    local asked, keys = N.asked(), listed(args.key)
    if #keys == 0 or #keys > 200 then A.fail("That could not be read. Reload the page.") end
    for _, key in ipairs(keys) do
        if type(key) ~= "string" or #key > 60 or not key:find("^%a+:[%d:%-]+$") then A.fail("That could not be read. Reload the page.") end
        asked[key] = args.off ~= true or nil
    end
    if next(asked) then mah.kv.set(N.ASKED, asked) else mah.kv.delete(N.ASKED) end
    if args.off == true then return { message = "Undone." } end
    local undo = { op = "kin_skip", key = keys, off = true }
    -- That is no answer yet: the first of them is asked right away.
    if args.apart == true then return { message = "Then one after the other.", undo = undo } end
    return answered(args, env, { message = "All right. The hub does not ask that again.", undo = undo })
end)
