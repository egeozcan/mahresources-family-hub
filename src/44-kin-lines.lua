-- "Paul is Theo's friend": a typed line that says who belongs to whom (FH.kin). The whole line has
-- to be one of a few sentences, with a word of src/41-kin.lua in it; every other line is read as
-- it always was. It is a "move" like "dentist moved to Monday": the preview says what will be
-- there, and Add runs the op.

local N, K = FH.kin, FH.asks
local C = FH.capture
local trim = FH.util.trim

local TYPED = N.TYPED

-- What two are to each other: { word, sex of both }.
local COUPLES = {}
for text, what in pairs({
    ["a couple"] = { "partner" }, married = { "partner" }, ["married to each other"] = { "partner" }, engaged = { "partner" }, partners = { "partner" }, ["husband and wife"] = { "partner" }, ["wife and husband"] = { "partner" },
    siblings = { "sibling" }, twins = { "sibling" }, brothers = { "brother", "m" }, sisters = { "sister", "f" }, ["brother and sister"] = { "sibling" }, ["sister and brother"] = { "sibling" },
    ["half-siblings"] = { "half-sibling" }, ["half-sisters"] = { "half-sister", "f" }, ["half-brothers"] = { "half-brother", "m" }, cousins = { "cousin" },
    friends = { "friend" }, ["good friends"] = { "friend" }, ["best friends"] = { "best friend" }, neighbours = { "neighbour" }, neighbors = { "neighbour" },
}) do COUPLES[text] = what end

local NO_NAME = {}
for word in ("i me he she it they we you this that these those there here who what someone somebody nobody noone everyone everybody anyone anybody one none our my your his her their the a an "
    .. "today tomorrow yesterday monday tuesday wednesday thursday friday saturday sunday and or not mr mrs ms dr"):gmatch("%S+") do NO_NAME[word] = true end

-- "Auntie Anna", "Oma Helga": the name behind it.
local function without_title(name)
    local head, rest = name:match("^(%S+) (.+)$")
    return head and (C.FAMILY[head:lower()] or TYPED[head:lower()]) and rest or name
end

-- The person of the hub behind a name as it was typed, or nil. The second value are those it
-- may mean when there are several.
function N.named(env, text)
    local name = trim(text):gsub("^@", "")
    local key = name:lower()
    if key == "i" or key == "me" or key == "myself" then return env.me end
    local hits = {}
    for _, p in ipairs(env.people) do if p.name:lower() == key then hits[#hits + 1] = p end end
    if #hits == 0 and not name:find(" ", 1, true) then
        for _, p in ipairs(env.people) do if FH.ui.first_name(p.name):lower() == key then hits[#hits + 1] = p end end
        if #hits == 0 then hits[1] = C.person_named(env.people, key) end
    end
    if #hits > 1 then return nil, hits end
    if hits[1] then return hits[1] end
    local bare = without_title(name)
    if bare ~= name then return N.named(env, bare) end
    return nil
end

-- A name somebody new may have, without "Auntie" in front, or nil: one to three words with a capital.
local function new_name(text)
    local name, count = without_title(trim(text)), 0
    for word in name:gmatch("%S+") do
        count = count + 1
        if not (word:find("^%u") or word:find("^\195[\128-\158]")) or word:find("[^%a%-'\128-\255]") or NO_NAME[word:lower()] or C.FAMILY[word:lower()] or TYPED[word:lower()] then return nil end
    end
    return count >= 1 and count <= 3 and name or nil
end

-- "Lena and Theo's" as { "Lena", "Theo" }.
local function split(text, whose)
    local out, list = {}, text:gsub(" & ", " and ") .. " and "
    for part in list:gmatch("(.-) and ") do
        part = trim(part)
        if whose then part = part:gsub("'s$", ""):gsub("s'$", "s") end
        if part == "" then return nil end
        out[#out + 1] = part
    end
    return out
end

-- The word at the end of such a sentence, and whether it is one the hub does not keep: "ex-husband".
local function word(text)
    local key = trim(text):lower()
    if TYPED[key] then return TYPED[key], false end
    local gone = key:match("^ex%-(.+)$") or key:match("^ex (.+)$") or key:match("^former (.+)$") or key:match("^late (.+)$")
    if gone and TYPED[gone] then return TYPED[gone], true end
    return nil
end

-- "Theo's friend", "my mum", "the mother of Theo": whose, what, and whether it is over.
local function whose_what(text)
    local low = text:lower()
    if low:find("^my ") then
        local what, gone = word(text:sub(4))
        if what then return { "me" }, what, gone end
        return nil
    end
    -- "Our babysitter" is the children's, "our neighbour" is hers. Whose mum "our mum" is, nobody knows.
    if low:find("^our ") then
        local what, gone = word(text:sub(5))
        if what and what.form.family == "friend" then return { what.form.kind == "babysitter" and "our children" or "me" }, what, gone end
    end
    local who, rest = text:match("^(.+)'s (.+)$")
    if not who then who, rest = text:match("^(.+s)' (.+)$") end
    if who then
        local what, gone = word(rest)
        if what then return split(who, true), what, gone end
        return nil
    end
    local kind, of = text:match("^(.-) [oO][fF] (.+)$")
    if not kind then return nil end
    local what, gone = word((kind:gsub("^[tT]he ", ""):gsub("^[aA]n? ", "")))
    if not what then return nil end
    return of:lower() == "mine" and { "me" } or split(of, true), what, gone
end

-- What a sentence says: { who = names, whose = names, what, gone, both }, or nil.
local function sentence(text)
    local s = trim((text:gsub("\226\128[\152\153]", "'"):gsub("%s+", " ")))
    s = trim((s:gsub("[%.!]+$", "")))
    if #s > 160 or s:find("[,;:?%d%(%)\"/]") then return nil end
    s = s:gsub("^I'm ", "I am ")
    local left, verb, right = nil, nil, nil
    for _, v in ipairs({ " is ", " are ", " am " }) do
        local at, stop = s:find(v, 1, true)
        if at and (not left or at <= #left) then left, verb, right = s:sub(1, at - 1), trim(v), s:sub(stop + 1) end
    end
    if not left or left == "" or right == "" then return nil end
    -- "Mira and Jonas are a couple."
    local two = verb == "are" and COUPLES[right:lower()]
    if two then
        local names = split(left)
        if not names or #names ~= 2 then return nil end
        return { who = { names[1] }, whose = { names[2] }, what = TYPED[two[1]], both = two[2] ~= nil, married = right:lower():find("married", 1, true) ~= nil }
    end
    -- "Mira is married to Jonas", "Theo is best friends with Paul".
    local to = right:match("^[mM]arried to (.+)$") or right:match("^[eE]ngaged to (.+)$")
    local with = right:match("^[fF]riends with (.+)$")
    local best = right:match("^[bB]est friends with (.+)$")
    if to or with or best then return { who = split(left), whose = split(to or with or best), what = TYPED[to and "partner" or with and "friend" or "best friend"], married = right:lower():find("^married") ~= nil } end
    local who, whose, what, gone = left, whose_what(right)
    if not whose then
        who = right
        whose, what, gone = whose_what(left)
    end
    if not whose then return nil end
    local all = split(who)
    -- "Millers are Mira's neighbours" is a whole family, and nobody of that name.
    if not all or verb == "are" and #all == 1 then return nil end
    return { who = all, whose = whose, what = what, gone = gone }
end

-- The line as a note, for what the hub has no place for. A note is a deliberate reading: such a
-- line is no job for whoever is named first.
local function as_note(text, env, hint)
    local read = C.parse(text, { today = env.today, people = env.people, me = env.me, kind = "note" })
    read.hint = hint or read.hint
    return read
end

local NOTE = { label = "Keep it as a note", set = { kind = "note" } }

-- Reads a line. nil when it is none of these sentences.
function N.read(text, env)
    local said = sentence(text)
    if not said or not said.who or not said.whose then return nil end
    local op = { op = "relate", kind = N.word_of(said.what.form, said.what.sex), person_id = {}, name = {}, of = {}, of_name = {}, both = said.both or nil }
    local known, which, names = { who = 0, whose = 0 }, nil, { who = {}, whose = {} }
    env.coming = env.coming or {}
    for _, side in ipairs({ "who", "whose" }) do
        local ids, news = side == "who" and op.person_id or op.of, side == "who" and op.name or op.of_name
        local all = said[side]
        if all[1] == "our children" then
            -- The eldest looks after the others.
            local sits = {}
            for _, name in ipairs(said.who) do
                local p = N.named(env, name)
                if p then sits[p.id] = true end
            end
            all = {}
            for _, p in ipairs(env.people) do if p.role == "child" and not sits[p.id] then all[#all + 1] = p.name end end
            if #all == 0 then return nil end
        end
        for _, name in ipairs(all) do
            local p, several = N.named(env, name)
            local coming = not p and not several and env.coming[without_title(name):lower()]
            if p then
                ids[#ids + 1] = p.id
            elseif several then
                if which then return as_note(text, env) end
                which = { name = name, people = several, ids = ids }
            elseif coming then
                news[#news + 1] = coming
            elseif name == "me" or name == "I" then
                return as_note(text, env, "The hub does not know who you are yet, so this is only a note.")
            else
                local new = new_name(name)
                -- "Theo's friend is ill" is no name.
                if not new then return nil end
                news[#news + 1], said.new = new, said.new or {}
                table.insert(said.new, new)
                known[side] = known[side] - 100
            end
            table.insert(names[side], p and p.short or coming or name)
        end
    end
    if said.gone or not N.can_edit(env.ctx) or not N.can_read() then return as_note(text, env) end
    if not N.has_type(env, said.what.form.kind) then
        return as_note(text, env, "Setup has to run again before the hub can keep who is whose. Until then this is a note.")
    end
    if known.who < 0 and known.whose < 0 then
        return as_note(text, env, "Add one of the two on People first, then the hub can keep who they are.")
    end
    local g = N.fetch(env)
    if not g then return as_note(text, env) end
    if which then
        local choices = {}
        for i, p in ipairs(which.people) do
            local one = FH.util.copy(op)
            local field = which.ids == op.of and "of" or "person_id"
            one[field] = FH.util.copy(op[field])
            table.insert(one[field], p.id)
            choices[i] = { label = p.short, op = one, clears = true }
        end
        return { kind = "move", title = text, says = "There is more than one " .. which.name .. ".", asks = "Which one?", choices = choices }
    end
    for _, name in ipairs(said.new or {}) do env.coming[name:lower()] = name end
    -- "Mira and Jonas are married", where the hub knows that she is a she: his wife.
    if said.married and #op.name + #op.of_name == 0 and #op.person_id == 1 and #op.of == 1 then
        if not g.sex[op.person_id[1]] and g.sex[op.of[1]] then
            op.person_id, op.of = FH.util.swap(op.person_id, op.of)
            names.who, names.whose = FH.util.swap(names.who, names.whose)
        end
        local sex = g.sex[op.person_id[1]]
        if sex then
            said.what = TYPED[sex == "f" and "wife" or "husband"]
            op.kind = N.word_of(said.what.form, said.what.sex)
        end
    end
    local one = { who = op.person_id, whose = op.of, form = said.what.form, sex = said.what.sex, both = said.both }
    if #op.name == 0 and #op.of_name == 0 then
        local no = N.why_not(g, one)
        if no then return { kind = "move", title = text, says = no.user, asks = "Is it this?", choices = no.offer and { no.offer } or nil, ask = not no.offer and { text = "Something else?", choices = { NOTE } } or nil } end
        if N.all_known(g, one) then
            return { kind = "move", title = text, op = op, says = "The hub knows that already: " .. N.sentence(names.who, names.whose, one.form, one.sex) .. ".", ask = { text = "Something else?", choices = { NOTE } } }
        end
    end
    local says = N.sentence(names.who, names.whose, one.form, one.sex) .. "."
    if said.new then
        local new = FH.shopping.names(said.new)
        says = says .. " Adds " .. new .. (#said.new == 1 and " as a new person." or " as new people.")
    end
    return { kind = "move", title = text, op = op, says = says, ask = { text = said.new and "Not a person?" or "Something else?", choices = { NOTE } } }
end

-- ---------------------------------------------------------------------------
-- Who is Mum?
-- ---------------------------------------------------------------------------

-- Whether somebody may be the "Mum" or "Oma" of whoever is reading, as far as the ties say: one
-- of their parents, or a grandparent of theirs or of a child at home, and not known to be the
-- other of she and he.
local function may_be(g, me, what, p)
    if g.sex[p.id] and what.sex and g.sex[p.id] ~= what.sex then return false end
    if what.form.kind == "parent" then return N.tie(g, p.id, me.id, "parent") ~= nil end
    for _, one in ipairs(g.people) do
        if (one.id == me.id or one.role == "child") and N.is(g, p.id, one.id, what.form.kind) then return true end
    end
    return false
end

-- The people a family word may mean for whoever is reading, or nil where the hub has nothing to go by:
-- { [id] = 1 } for those who fit, 2 for a grandparent, or somebody without a Role, of whom nothing more
-- is known yet, and 3 for all others, where only one fits and may not. The second value are those it cannot be.
local UNSAID = { [""] = true, grandparent = true }
function N.meant_by(env, name)
    local what = C.FAMILY[name:lower()] and TYPED[name:lower()]
    if not what or not env.me or not N.can_read() then return nil, {} end
    local g = N.fetch(env)
    if not g or not g.by[env.me.id] then return nil, {} end
    local rank, not_these, fitting, others, sure = {}, {}, 0, 0, false
    for _, p in ipairs(g.people) do
        if what.sex and g.sex[p.id] and g.sex[p.id] ~= what.sex then
            not_these[p.id] = true
        elseif p.id ~= env.me.id and may_be(g, env.me, what, p) then
            rank[p.id], fitting, sure = 1, fitting + 1, sure or g.sex[p.id] ~= nil
        elseif p.id ~= env.me.id and UNSAID[p.role or ""] and not next(g.ties[p.id] or {}) then
            rank[p.id], others = 2, others + 1
        end
    end
    if fitting == 0 then return nil, not_these end
    -- One of whom nobody has said whether she is a she is no answer by herself.
    if fitting + others == 1 and not sure then
        for _, p in ipairs(g.people) do if not rank[p.id] and not not_these[p.id] then rank[p.id] = 3 end end
    end
    return rank, not_these
end

-- "Coffee with Mum", from somebody whose mother the hub knows: that is Mum, and nobody is asked. For
-- a line that was read and would ask "Who is Mum?" (`read.whois`). In a memory "Mama" may be the writer
-- herself. True when the line has to be read again, with a mother who answers to that name; the next line
-- begins without.
function N.answer(env, read, text)
    local name = type(read.whois) == "string" and read.kind ~= "memory" and read.whois:lower() or nil
    if not name or C.FAMILY[name] ~= "parent" or not TYPED[name] or not env.me or not N.can_read() then return false end
    -- "Mum of Max", "mum group Monday 10".
    local after = (" " .. text:lower()):match("[^%a]" .. name .. " (%a+)")
    if after == "of" or after == "group" or after == "groups" then return false end
    local g, found = N.fetch(env), {}
    for _, id in ipairs(g and g.by[env.me.id] and N.of(g, env.me.id, "parent") or {}) do
        if not N.tie(g, id, env.me.id, "parent").variant and g.sex[id] == TYPED[name].sex then found[#found + 1] = g.by[id] end
    end
    if #found ~= 1 then return false end
    env.answers = { person = found[1], called = found[1].called }
    local called = FH.util.copy(found[1].called or {})
    called[name], found[1].called = true, called
    return true
end

-- Nobody answers to such a name any more.
function N.unanswer(env)
    if env.answers then env.answers.person.called = env.answers.called end
    env.answers = nil
end

-- What "Mum" says of her, once the hub knows who that is: the tie, as one more tap. Or nil.
function N.offer_after(env, person, name)
    local what = C.FAMILY[name:lower()] == "parent" and TYPED[name:lower()]
    if not what or not env.me or not N.can_edit(env.ctx) or not N.can_read() or not N.has_type(env, "parent") then return nil end
    local g = N.fetch(env)
    local one = { who = { person.id }, whose = { env.me.id }, form = what.form, sex = what.sex }
    if not g or not g.by[env.me.id] or not g.by[person.id] or N.all_known(g, one) or N.why_not(g, one) or not N.may_be_parent(person, env.me, env.today) then return nil end
    return { label = N.sentence({ person.short }, { env.me.short }, what.form, what.sex), op = N.relate_op(N.word_of(what.form, what.sex), person.id, env.me.id) }
end

local move = K.move
function K.move(text, env, day, office, this_week)
    local read = not office and N.read(text, env) or nil
    if read then return read end
    return move(text, env, day, office, this_week)
end
