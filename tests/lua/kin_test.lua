-- Unit tests for who belongs to whom (src/41-kin.lua to src/45-kin-page.lua): the graph, what
-- follows from it, the questions, the typed lines, and the ops on a small library that treats
-- relations as the host does. tests/e2e/people.spec.ts uses the same on a real server.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local P = dofile("tests/lua/jsonparse.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local A, N, U = FH.actions, FH.kin, FH.ui
local TODAY = "2026-12-29"

-- The host -------------------------------------------------------------------------
local TYPE = { parent_of = 1, child_of = 2, partner_of = 3, sibling_of = 4, relative_of = 5, friend_of = 6, lives_in = 7, residents = 8 }
local BACK = { [1] = 2, [2] = 1, [3] = 3, [4] = 4, [5] = 5, [6] = 6, [7] = 8, [8] = 7 }
local tax = { groups = {}, notes = {}, resources = {}, tags = {}, relation_types = {} }
do
  local id = 100
  for _, spec in ipairs(FH.carriers) do
    tax[FH.core.KIND_BUCKET[spec.kind]][spec.key] = id
    id = id + 1
  end
end

-- Tables, not locals: the host's Lua loses what is assigned to an outer local after an error.
local lib = {}
local function relations(filter)
  local out = {}
  for _, row in pairs(lib.relations) do
    local fine = (not filter.group_id or row.from_group_id == filter.group_id or row.to_group_id == filter.group_id)
      and (not filter.from_group_id or row.from_group_id == filter.from_group_id) and (not filter.to_group_id or row.to_group_id == filter.to_group_id)
    if fine and filter.relation_types and #filter.relation_types > 0 then fine = FH.util.contains(filter.relation_types, row.relation_type_id) end
    if fine then out[#out + 1] = row end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out
end
local function put(from, to, type, name, description)
  lib.next = lib.next + 1
  lib.relations[lib.next] = { id = lib.next, from_group_id = from, to_group_id = to, relation_type_id = type, name = name or "", description = description or "" }
  return lib.relations[lib.next]
end

local function reset(role)
  lib.group, lib.note, lib.relations, lib.kv, lib.next, lib.reads, lib.role = {}, {}, {}, {}, 0, 0, role
  for key, id in pairs(TYPE) do tax.relation_types[key] = id end
  local db = {}
  function db.list_group_relations(o)
    lib.reads = lib.reads + 1
    local all, out = relations(o), {}
    for i = (o.offset or 0) + 1, math.min(#all, (o.offset or 0) + (o.limit or 20)) do out[#out + 1] = FH.util.copy(all[i]) end
    return out
  end
  function db.create_group_relation(o)
    if o.from_group_id == o.to_group_id then return nil, "cannot relate to self" end
    if not lib.group[o.from_group_id] or not lib.group[o.to_group_id] or not BACK[o.relation_type_id] then return nil, "record not found" end
    local row = put(o.from_group_id, o.to_group_id, o.relation_type_id, o.name, o.description)
    put(o.to_group_id, o.from_group_id, BACK[o.relation_type_id])
    return row
  end
  -- The host deletes every mirror along with one of them, and cannot clear a name.
  function db.delete_group_relation(id)
    local row = lib.relations[id]
    if not row then return nil, "record not found" end
    for _, other in ipairs(relations({ from_group_id = row.to_group_id, to_group_id = row.from_group_id, relation_types = { BACK[row.relation_type_id] } })) do lib.relations[other.id] = nil end
    lib.relations[id] = nil
    return true
  end
  function db.patch_group_relation(o)
    local row = lib.relations[o.id]
    if not row then return nil, "record not found" end
    if (o.name or "") ~= "" then row.name = o.name end
    if o.description then row.description = o.description end
    return row
  end
  function db.mrql_query(q)
    local kind, id = q:match("^type = (%a+) AND id = (%d+)$")
    local one = kind and lib[kind][tonumber(id)]
    if kind then return { items = { one and FH.util.copy(one) or nil } } end
    local items = {}
    -- The owner of a group is its `parent`, and any other field is refused.
    if q:find("type = group AND owner", 1, true) then return nil, "unknown or invalid field" end
    local owner = tonumber(q:match("owner = (%d+)") or q:match("parent = (%d+)") or "")
    if owner then
      for _, row in pairs(q:find("type = note", 1, true) and lib.note or q:find("type = group", 1, true) and lib.group or {}) do if row.ownerId == owner then items[#items + 1] = row end end
      return { items = items }
    end
    for _, carrier in ipairs({ "person", "institution" }) do
      if q:find("category = " .. tostring(tax.groups[carrier]) .. " ", 1, true) then
        if lib.broken == carrier then return nil, "disk I/O error" end
        for _, row in pairs(lib.group) do if row.categoryId == tax.groups[carrier] then items[#items + 1] = row end end
      end
    end
    table.sort(items, function(a, b) return a.name < b.name end)
    return { items = items }
  end
  function db.query_notes() return {} end
  for _, kind in ipairs({ "note", "group" }) do
    db["create_" .. kind] = function(o)
      lib.next = lib.next + 1
      local row = { id = lib.next, name = o.name, description = o.description, entity_type = kind, ownerId = o.owner_id, meta = P.decode(o.meta), categoryId = o.category_id, noteTypeId = o.note_type_id, tags = {} }
      lib[kind][row.id] = row
      return { id = row.id, name = row.name }
    end
    db["patch_" .. kind] = function(id, o)
      if o.meta then lib[kind][id].meta = P.decode(o.meta) end
      if o.name then lib[kind][id].name = o.name end
      return { id = id }
    end
    db["delete_" .. kind] = function(id) lib[kind][id] = nil return true end
  end
  H.transactions(db, lib, { "group", "relations", "note" })
  _G.mah = {
    db = db, kv = { get = function(key) return key == "cfg_taxonomy" and tax or lib.kv[key] end, set = function(key, value) lib.kv[key] = value end, delete = function(key) lib.kv[key] = nil end },
    log = function(_, text, more) lib.logged = text .. " " .. tostring(more and more.error) end,
    util = { today = function() return TODAY end, now = function() return 1766000000.5 end },
    json = { encode = FH.json.encode, decode = P.decode, array = function(t) return FH.json.array(t) end },
  }
end
local function person(name, role, more)
  local meta = FH.util.copy(more or {})
  meta.role = role
  return mah.db.create_group({ name = name, category_id = tax.groups.person, meta = A.encode_meta(meta) }).id
end
local function principal() return lib.role and { role = lib.role, userId = 9, username = "mira" } or nil end
local function post(op)
  local out = { status = 200 }
  lib.logged = nil
  A.run({ body = FH.json.encode(op), principal = principal(), status = function(s) out.status = s end, json = function(b) out.body = b end })
  if out.status == 500 then io.stderr:write("500: " .. tostring(lib.logged) .. "\n") end
  return out.body, out.status
end
local function env()
  local e = { ctx = { principal = principal() }, tax = tax, today = TODAY, people = U.people(tax) }
  e.me, e.me_known = A.me(e.ctx, e.people)
  FH.asks.own_names(e)
  return e
end
local function graph() return (N.fetch(env())) end
-- "Partner Jonas · Children Lena, Theo", with (…) around what is worked out.
local function lines(id, wide)
  local g, out = graph(), {}
  for i, line in ipairs(N.lines(g, id, wide)) do
    local names = {}
    for k, other in ipairs(line.ids) do names[k] = g.by[other].short end
    out[i] = (line.worked and "(" or "") .. line.label .. " " .. table.concat(names, ", ") .. (line.worked and ")" or "")
  end
  return table.concat(out, " · ")
end
local function phrase(id) return N.phrase(graph(), id) end
local function role(id) return lib.group[id].meta.role end
local function find_id(name) for id, one in pairs(lib.group) do if one.name == name then return id end end end
-- Everything there is, without ids, to compare before and after.
local function state()
  local out = {}
  for _, row in pairs(lib.relations) do out[#out + 1] = row.from_group_id .. ">" .. row.to_group_id .. ":" .. row.relation_type_id .. "[" .. row.name .. "|" .. row.description .. "]" end
  for id, row in pairs(lib.group) do out[#out + 1] = id .. "=" .. row.name .. ":" .. tostring(row.meta.role) end
  for key, value in pairs(lib.kv) do if key:find("^kin_") then out[#out + 1] = key .. "=" .. (type(value) == "table" and table.concat(FH.util.sorted_keys(value), ",") or tostring(value)) end end
  table.sort(out)
  return table.concat(out, " ")
end
-- Does something, checks what it says, and that Undo brings everything back.
local function there_and_back(op, message, name)
  local before = state()
  local r, status = post(op)
  eq(status, 200, name .. ": saved (" .. tostring(r.error) .. ")")
  eq(r.message, message, name)
  local after = state()
  truthy(after ~= before, name .. ": something changed")
  local back = post(r.undo or {})
  eq(back.message, "Undone.", name .. ": undone (" .. tostring(back.error) .. ")")
  eq(state(), before, name .. ": and all is as it was")
  return post(op)
end
local home = {}
-- Mira (41) and Jonas (43) with Lena (11) and Theo (6), as in docs/personas/mira.md.
local function family(role_of_reader)
  reset(role_of_reader)
  home.mira = person("Mira Example", "parent", { birthday = "1985-03-12" })
  home.jonas = person("Jonas Example", "parent", { birthday = "1983-08-30" })
  home.lena = person("Lena Example", "child", { birthday = "2015-01-09" })
  home.theo = person("Theo Example", "child", { birthday = "2020-05-03" })
  return home.mira, home.jonas, home.lena, home.theo
end
local function tied()
  local mira, jonas, lena, theo = family()
  put(mira, jonas, 3) put(jonas, mira, 3)
  for _, p in ipairs({ mira, jonas }) do for _, c in ipairs({ lena, theo }) do put(p, c, 1) put(c, p, 2) end end
  return mira, jonas, lena, theo
end

-- Words ----------------------------------------------------------------------------
do
  eq(N.plural("aunt or uncle"), "aunts and uncles", "a word for either, in the plural")
  eq(N.plural("mother-in-law"), "mothers-in-law", "in-laws")
  eq(N.plural("child-in-law"), "children-in-law", "children in law")
  eq(N.plural("brother- or sister-in-law"), "brothers- and sisters-in-law", "either in-law")
  eq(N.plural("wife"), "wives", "wives")
  eq(N.plural("stepchild"), "stepchildren", "stepchildren")
  for _, f in ipairs(N.FORMS) do
    local back = N.form(f.back)
    truthy(back, f.n .. ": has another side")
    eq(back.back, f.kind, f.n .. ": which leads back")
    eq(back.family, f.family, f.n .. ": in the same relation type")
    eq(N.WORDS[f.n] and N.WORDS[f.n].form.kind, f.kind, f.n .. ": is read as what it is")
  end
  eq(N.TYPED.mum.sex .. N.TYPED.mum.form.kind, "fparent", "mum is a mother")
  eq(N.TYPED.opas.form.kind, "grandparent", "in the plural too")
end

-- The graph ------------------------------------------------------------------------
do
  local mira, jonas, lena, theo = tied()
  eq(lines(mira), "Partner Jonas · Children Lena, Theo", "the row of a mother")
  eq(lines(theo), "Parents Jonas, Mira · (Sibling Lena)", "brothers and sisters are worked out")
  -- She and he come from words, on any of their ties.
  relations({ from_group_id = mira, to_group_id = lena })[1].name = "since 2015, Mother"
  relations({ from_group_id = lena, to_group_id = mira })[1].name = "daughter"
  eq(lines(theo), "Parents Jonas, Mira · (Sister Lena)", "a word on one tie is enough for all")
  eq(lines(lena, true), "Parents Jonas, Mira · (Sibling Theo)", "and two of a kind stand together")
  eq(lines(jonas), "Partner Mira · Children Lena, Theo", "nobody is made a wife")
  relations({ from_group_id = jonas, to_group_id = mira })[1].name = "husband"
  eq(lines(jonas), "Wife Mira · Children Lena, Theo", "but the wife of a husband is one")

  -- Said on a page, by a word everybody uses.
  local helga = person("Helga Example", "grandparent", { called = "Oma, Hexe" })
  put(helga, mira, 1) put(mira, helga, 2)
  eq(lines(mira), "Husband Jonas · Mother Helga · Children Lena, Theo", "Oma on the page makes her a mother")
  eq(lines(theo, true), "Parents Jonas, Mira · (Sister Lena) · (Grandmother Helga)", "and a grandmother")
  eq(lines(jonas, true), "Wife Mira · Children Lena, Theo · (Mother-in-law Helga)", "and a mother-in-law")
  eq(lines(helga, true), "Daughter Mira · (Grandchildren Lena, Theo) · (Son-in-law Jonas)", "seen from her")
  eq(phrase(helga), "Mira's mother", "in a few words: the nearest tie")
  -- Contradicting words are no word.
  lib.group[helga].meta.called = "Oma, Opa"
  eq(lines(mira), "Husband Jonas · Parent Helga · Children Lena, Theo", "contradicting words say nothing")

  -- One-sided, foreign and double relations, as the host's own form can leave them.
  local anna = person("Anna Example", "relative")
  put(anna, mira, 4, "favourite")
  eq(lines(mira), "Husband Jonas · Parent Helga · Children Lena, Theo · Sibling Anna", "a relation without a mirror counts")
  eq(lines(anna), "Sister Mira", "and from the other side")
  eq(phrase(anna), "Mira's sibling", "phrase of a one-sided one")
  put(anna, mira, 4, "sister")
  eq(lines(mira), "Husband Jonas · Parent Helga · Children Lena, Theo · Sister Anna", "a double one is one, with its word")
  local tom = person("Tom Example", "relative")
  put(tom, anna, 3, "husband") put(anna, tom, 3)
  eq(lines(theo, true), "Parents Jonas, Mira · (Sister Lena) · (Grandparent Helga) · (Aunt Anna) · (Uncle Tom)", "aunt, and uncle by marriage")
  local mia = person("Mia Example", "relative")
  put(anna, mia, 1) put(mia, anna, 2)
  eq(lines(mia, true), "Mother Anna · (Uncle Jonas) · (Aunt Mira) · (Cousins Lena, Theo)", "a cousin, an aunt and her husband")
  put(mia, home.lena, 7, "x")
  falsy(lines(mia, true):find("lives", 1, true), "other relation types are none of this")
end

-- The same for every reader ----------------------------------------------------------
do
  local mira, jonas = family("editor")
  local helga = person("Helga Example", "grandparent")
  put(helga, mira, 1) put(mira, helga, 2)
  lib.kv["calls:" .. mira] = { mum = tostring(helga) }
  eq(lines(mira), "Parent Helga", "what one of them calls her is nobody else's word")
  eq(jonas ~= nil, true, "both are there")
end

-- Step and half ----------------------------------------------------------------------
do
  local mira, jonas, lena = tied()
  local ben = person("Ben Example", "child", { birthday = "2012-01-01" })
  put(mira, ben, 1) put(ben, mira, 2)
  put(jonas, ben, 1, "stepfather") put(ben, jonas, 2)
  eq(lines(ben), "Parent Mira · Stepfather Jonas · (Siblings Lena, Theo)", "a stepfather, and brothers and sisters through her")
  eq(lines(jonas), "Partner Mira · Children Lena, Theo · Stepchild Ben", "the other side follows the word")
  local karl = person("Karl Example", "grandparent")
  put(karl, jonas, 1) put(jonas, karl, 2)
  falsy(lines(ben, true):find("Karl", 1, true), "nobody is made a grandchild by a stepfather")
  truthy(lines(lena, true):find("(Grandfather", 1, true) or lines(lena, true):find("(Grandparent Karl)", 1, true), "but the others are")
end

-- relate ---------------------------------------------------------------------------
do
  local mira, jonas, lena, theo = family()
  local r = there_and_back({ op = "relate", kind = "parent", person_id = { mira, jonas }, of = { lena, theo } }, "Mira and Jonas are Lena and Theo's parents now.", "both parents of both")
  eq(r.offer, nil, "nothing to add to that")
  eq(#relations({}), 8, "four ties, each with its mirror")
  r = there_and_back({ op = "relate", kind = "partner", person_id = mira, of = jonas }, "Mira is Jonas's partner now.", "a couple")
  eq(r.offer, nil, "nobody is asked for wife or husband")

  local helga = person("Helga Example", "grandparent", { birthday = "1954-02-02" })
  r = there_and_back({ op = "relate", kind = "parent", person_id = tostring(helga), of = tostring(mira) }, "Helga is Mira's parent now. Mother or father?", "a grandmother")
  eq(r.offer.choices[1].label .. r.offer.choices[2].label, "MotherFather", "how to say it is offered")
  there_and_back(r.offer.choices[1].op, "Helga is Mira's mother now.", "the word is a second step")
  eq(relations({ from_group_id = helga, to_group_id = mira })[1].name, "mother", "and stands in the relation's name")
  eq(relations({ from_group_id = mira, to_group_id = helga })[1].name, "", "not in its mirror")
  local again = post({ op = "relate", kind = "mother", person_id = helga, of = mira })
  eq(again.message, "The hub knows that already: Helga is Mira's mother.", "twice is once")
  eq(again.undo, nil, "with nothing to undo")
  eq(#relations({ group_id = helga }), 2, "and no second relation")

  -- Another word for the same tie keeps what else its name says.
  relations({ from_group_id = helga, to_group_id = mira })[1].name = "since ever, mother, very close"
  relations({ from_group_id = helga, to_group_id = mira })[1].description = "Her own words."
  there_and_back({ op = "relate", kind = "stepmother", person_id = helga, of = mira }, "Helga is Mira's stepmother now.", "the word changes")
  eq(relations({ from_group_id = helga, to_group_id = mira })[1].name, "since ever, very close, stepmother", "and foreign words stay")
  there_and_back({ op = "unrelate", kind = "parent", person_id = helga, of = mira }, "Helga is not Mira's stepmother any more.", "taken away")
  eq(#relations({ group_id = helga }), 0, "with its mirror")
  eq(role(helga), "grandparent", "her Role stays")

  -- Friends and the like add up.
  local yara = person("Yara Example", "other")
  there_and_back({ op = "relate", kind = "child to look after", person_id = { theo }, of = yara }, "Yara is Theo's babysitter now.", "from the other side")
  eq(relations({ from_group_id = yara, to_group_id = theo })[1].name, "babysitter", "the word stands with her")
  eq(role(yara), "other", "a babysitter is no friend by that")
  eq(lines(yara), "Looks after Theo", "in her row")
  eq(lines(theo), "Parents Jonas, Mira · (Sibling Lena) · Babysitter Yara", "and in his")
  there_and_back({ op = "relate", kind = "neighbour", person_id = yara, of = theo }, "Yara is Theo's neighbour now.", "a second word")
  eq(relations({ from_group_id = yara, to_group_id = theo })[1].name, "babysitter, neighbour", "beside the first")
  there_and_back({ op = "relate", kind = "friend", person_id = yara, of = theo }, "Yara is Theo's friend now. Yara counts as a friend now.", "and a third, which her Role follows")
  eq(role(yara), "friend", "from other to friend")
  there_and_back({ op = "relate", kind = "best friend", person_id = yara, of = theo }, "Yara is Theo's best friend now.", "best friend in place of friend")
  eq(relations({ from_group_id = yara, to_group_id = theo })[1].name, "babysitter, neighbour, best friend", "one word less")
  there_and_back({ op = "unrelate", kind = "babysitter", person_id = yara, of = theo }, "Yara is not Theo's babysitter any more.", "one word goes")
  eq(lines(theo), "Parents Jonas, Mira · (Sibling Lena) · Best friend Yara · Neighbour Yara", "the others stay")
  there_and_back({ op = "unrelate", kind = "neighbour", person_id = theo, of = yara }, "Theo is not Yara's neighbour any more.", "also from the other side")
  there_and_back({ op = "unrelate", kind = "best friend", person_id = yara, of = theo }, "Yara is not Theo's best friend any more.", "the last one")
  eq(#relations({ group_id = yara }), 0, "takes the tie along")

  -- A friend of the host's form has no word, and does not get lost.
  put(yara, lena, 6) put(lena, yara, 6)
  there_and_back({ op = "relate", kind = "babysitter", person_id = yara, of = lena }, "Yara is Lena's babysitter now.", "on top of a friend")
  eq(lines(lena), "Parents Jonas, Mira · (Sibling Theo) · Friend Yara · Babysitter Yara", "who stays one")
end

-- One thing or the other ---------------------------------------------------------------
do
  local mira, jonas, lena, theo = tied()
  local r, status = post({ op = "relate", kind = "brother", person_id = jonas, of = mira })
  eq(status, 400, "a partner is no brother")
  eq(r.error, "Jonas is Mira's partner already.", "and the hub says why")
  eq(r.offer.label, "Make Jonas Mira's brother instead", "with a way on")
  there_and_back(r.offer.op, "Jonas is Mira's brother now.", "which is taken")
  eq(lines(mira), "Children Lena, Theo · Brother Jonas", "the partner is gone")
  r, status = post({ op = "relate", kind = "parent", person_id = theo, of = mira })
  eq(status, 400, "a child is no parent")
  eq(r.error, "Theo is Mira's child already.", "says so")
  local helga = person("Helga Example", "grandparent")
  put(helga, mira, 1) put(mira, helga, 2)
  r, status = post({ op = "relate", kind = "mother", person_id = lena, of = helga })
  eq(status, 400, "nobody is above her own grandmother")
  truthy(r.error:find("round in a circle", 1, true), r.error)
  local ute = person("Ute Example", "other", { birthday = "1950-01-01" })
  r, status = post({ op = "relate", kind = "parent", person_id = theo, of = ute })
  eq(status, 400, "a parent is older")
  eq(r.error, "Theo is younger than Ute, so Theo cannot be Ute's parent.", "says so")
  eq(r.offer.label, "Theo is Ute's child", "and turns it round")
  eq(post({ op = "relate", kind = "friend", person_id = mira, of = mira }).error, "That is the same person twice.", "nobody is their own friend")
  eq(post({ op = "relate", kind = "friend", person_id = "", of = mira }).error, "Choose who it is first.", "nobody chosen")
  eq(post({ op = "relate", kind = "nonsense", person_id = jonas, of = mira }).error, "Choose what they are to each other first.", "no kind")
  eq(select(2, post({ op = "relate", kind = "friend", person_id = 999, of = mira })), 400, "somebody who is not there")
  tax.relation_types.friend_of = nil
  eq(post({ op = "relate", kind = "friend", person_id = ute, of = mira }).error, "Setup has to run again before this works. Ask an administrator.", "a type that is missing")
end

-- Who is new ---------------------------------------------------------------------------
do
  local mira, _, lena, theo = tied()
  local r = there_and_back({ op = "relate", kind = "friend", person_id = "new", name = "Paul", of = theo }, "Paul is Theo's friend now. Paul is new in the hub, as a friend.", "somebody new")
  local paul = relations({ to_group_id = theo, relation_types = { 6 } })[1].from_group_id
  eq(role(paul), "friend", "as what he is")
  local two = post({ op = "relate", kind = "parent", person_id = "new", name = { "Karl", "Ute" }, of = home.jonas })
  eq(two.message, "Karl and Ute are Jonas's parents now. Karl and Ute are new in the hub, as grandparents.", "two at once")
  eq(post(two.undo).message, "Undone.", "and back")
  eq(r.offer, nil, "he does not live here")
  eq(post({ op = "relate", kind = "friend", person_id = "new", name = "paul", of = lena }).error, "Paul is in the hub already. Choose Paul from the list.", "somebody new is new")
  eq(post({ op = "relate", kind = "friend", person_id = "new", name = " ", of = lena }).error, "What is the name?", "and has a name")
  r = there_and_back({ op = "relate", kind = "mother", person_id = "new", name = "Sandra", of = paul }, "Sandra is Paul's mother now. Sandra is new in the hub.", "somebody outside for somebody outside")
  eq(r.offer, nil, "nothing to offer")
  -- The name in the field counts only with "Somebody new".
  post({ op = "relate", kind = "neighbour", person_id = tostring(paul), name = "Emil", of = lena })
  eq(lines(lena), "Parents Jonas, Mira · (Sibling Theo) · Neighbour Paul", "a name left in the field is nobody")

  r = there_and_back({ op = "relate", kind = "son", person_id = "new", name = "Ben", of = mira }, "Ben is Mira's son now. Ben is new in the hub, as a relative.", "a child may live here")
  eq(r.offer.label, "Ben lives here", "which is one tap")
  r = there_and_back(r.offer.op, "Ben lives here, as a child.", "taken")
  eq(r.offer.label, "Jonas is Ben's parent, too", "and his other parent, maybe")
  r = there_and_back({ op = "relate", kind = "mother", person_id = "new", name = "Carla", of = lena }, "Carla is Lena's mother now. Carla is new in the hub, as a relative.", "a mother in another flat")
  eq(r.offer.op.role, "parent", "might live here too")

  -- Undo leaves whom something was added to.
  r = post({ op = "relate", kind = "friend", person_id = "new", name = "Emil", of = theo })
  local emil = r.undo.made[1].id
  lib.group[emil].meta.birthday = "2020-02-02"
  eq(post(r.undo).message, "Undone. Emil stays in the hub, because something was changed since.", "somebody with a birthday stays")
  truthy(lib.group[emil], "in the hub")
  eq(#relations({ group_id = emil }), 0, "without the tie")
  -- And refuses what has moved on.
  r = post({ op = "relate", kind = "friend", person_id = emil, of = theo })
  post({ op = "relate", kind = "neighbour", person_id = emil, of = theo })
  local late, status = post(r.undo)
  eq(status, 400, "an undo after a change in between is refused")
  eq(late.error, "That was changed again in the meantime, so it was not undone.", "in the hub's words")
  eq(select(2, post({ op = "kin_back", pairs = { { a = emil, b = theo, was = { { type = "lives_in", from = emil, to = theo, name = "", description = "" } }, now = {} } } })), 400, "an undo writes no other types")
end

-- No tie moves anybody into or out of the home ----------------------------------------------
for _, f in ipairs(N.FORMS) do
  for _, side in ipairs({ "out", "in" }) do
    local mira, jonas, lena, theo = family()
    local out = person("Alex Example", "other")
    local before = role(mira) .. role(jonas) .. role(lena) .. role(theo)
    local r = post(side == "out" and { op = "relate", kind = f.n, person_id = out, of = mira } or { op = "relate", kind = f.n, person_id = mira, of = out })
    truthy(r.ok, f.n .. ": saved " .. tostring(r.error))
    eq(role(mira) .. role(jonas) .. role(lena) .. role(theo), before, f.n .. ": the home stays")
    local now = role(out)
    truthy(now ~= "parent" and now ~= "child" and now ~= "partner", f.n .. ": nobody moves in, " .. now)
    if f.family ~= "friend" then eq(now, (f.kind == "parent" and side == "out" or f.kind == "child" and side == "in") and "grandparent" or "relative", f.n .. " " .. side .. ": of the family") end
    if f.kind == "friend" then eq(now, "friend", f.n .. ": a friend") end
  end
end
do
  -- One that was chosen by hand stays, and one without is asked for.
  local mira, _, lena = tied()
  local uma, vic = person("Uma Example", "friend"), person("Vic Example")
  post({ op = "relate", kind = "aunt", person_id = uma, of = lena })
  eq(role(uma), "friend", "a Role chosen differently stays")
  post({ op = "relate", kind = "aunt", person_id = vic, of = lena })
  eq(role(vic), nil, "no Role stays none")
  -- Whom another tie explains: Tom comes to Mira's sister.
  local anna, tom = person("Anna Example", "other"), person("Tom Example", "other")
  there_and_back({ op = "relate", kind = "partner", person_id = tom, of = anna }, "Tom is Anna's partner now.", "two outside")
  eq(role(tom), "other", "are nothing to the home")
  local r = there_and_back({ op = "relate", kind = "sister", person_id = anna, of = mira }, "Anna is Mira's sister now. Anna counts as a relative now. Tom counts as a relative now.", "until one of them is")
  eq(role(tom), "relative", "then both are")
  eq(r.undo.op, "kin_back", "one undo for all of it")
end

-- The word moves to the tie that explains it --------------------------------------------------
do
  local mira, jonas, lena, theo = tied()
  local helga = person("Helga Example", "other", { birthday = "1954-02-02" })
  local r = there_and_back({ op = "relate", kind = "grandmother", person_id = helga, of = { lena, theo } }, "Helga is Lena and Theo's grandmother now. Helga counts as a grandparent now. Whose side?", "through whom is not known")
  eq(r.offer.choices[1].label .. ", " .. r.offer.choices[2].label, "Jonas's side, Mira's side", "so it is asked")
  relations({ from_group_id = theo, to_group_id = helga })[1].name = "grandson"
  r = there_and_back(r.offer.choices[2].op, "Helga is Mira's mother now.", "one tap")
  eq(#relations({ group_id = helga }), 2, "one tie in place of two")
  eq(lines(theo, true), "Parents Jonas, Mira · (Sibling Lena) · (Grandmother Helga)", "she is his grandmother still")
  eq(lines(lena, true), "Parents Jonas, Mira · (Brother Theo) · (Grandmother Helga)", "and he is still a he")
  eq(relations({ from_group_id = theo, to_group_id = mira })[1].name, "son", "said on the tie that explains it")
  eq(r.offer, nil, "nothing more to ask")
  -- In-laws.
  local ute = person("Ute Example", "other")
  r = there_and_back({ op = "relate", kind = "mother-in-law", person_id = ute, of = mira }, "Ute is Mira's mother-in-law now. Ute counts as a relative now.", "a mother-in-law")
  eq(r.offer.label, "Jonas's mother", "whose mother that is, is known")
  there_and_back(r.offer.op, "Ute is Jonas's mother now. Ute counts as a grandparent now.", "one tap")
  eq(lines(mira, true), "Partner Jonas · Mother Helga · Children Lena, Theo · (Mother-in-law Ute)", "and it follows")
  -- Where the word finds no place, it stays.
  local tom = person("Tom Example", "other")
  post({ op = "relate", kind = "uncle", person_id = tom, of = lena })
  local anna = person("Anna Example", "other")
  post({ op = "relate", kind = "partner", person_id = tom, of = anna })
  post({ op = "relate", kind = "sister", person_id = anna, of = jonas })
  eq(lines(lena, true), "Parents Jonas, Mira · (Brother Theo) · Uncle Tom · (Grandmothers Helga, Ute) · (Aunt Anna)", "an uncle by marriage stays an uncle")
end

-- What is offered next ----------------------------------------------------------------------
do
  local mira, jonas, lena, theo = family()
  post({ op = "relate", kind = "partner", person_id = mira, of = jonas })
  local r = post({ op = "relate", kind = "parent", person_id = mira, of = { lena, theo } })
  eq(r.offer.label, "Jonas too", "the partner of a parent")
  there_and_back(r.offer.op, "Jonas is Lena and Theo's parent now. Mother or father?", "taken")
  local ben = person("Ben Example", "child", { birthday = "2012-01-01" })
  r = post({ op = "relate", kind = "sibling", person_id = ben, of = theo })
  eq(r.offer.label, "Same parents", "a brother without parents")
  there_and_back(r.offer.op, "Jonas and Mira are Ben's parents now.", "taken")
  eq(lines(ben), "Parents Jonas, Mira · Siblings Lena, Theo", "all of them are")
  r = post({ op = "relate", kind = "sister", person_id = lena, of = theo })
  eq(r.message, "Lena is Theo's sister now.", "that they are is known, that she is a she is not")
  eq(#relations({ from_group_id = lena, to_group_id = theo }), 0, "so there is no new tie")
  eq(relations({ from_group_id = lena, to_group_id = jonas })[1].name, "daughter", "but a word on one that is there")
end

-- Who lives here ------------------------------------------------------------------------------
do
  reset()
  local mira, jonas = person("Mira Example", nil, { birthday = "1985-03-12" }), person("Jonas Example", nil, { birthday = "1983-08-30" })
  local theo, yara, emma = person("Theo Example", nil, { birthday = "2020-05-03" }), person("Yara Example"), person("Emma Example", nil, { birthday = "2008-01-01" })
  local q = N.questions(env(), graph())
  eq(q[1].text, "Who lives here?", "asked first")
  eq(#q, 1, "and nothing before it is answered")
  local function names(list) local out = {} for i, p in ipairs(list) do out[i] = p.short end return table.concat(out, " ") end
  eq(names(q[1].grown), "Emma Jonas Mira Yara", "grown-ups, and who may be one")
  eq(names(q[1].children), "Emma Theo Yara", "sons and daughters, of any age")
  local r, status = post({ op = "kin_home", asked = q[1].asked })
  eq(status .. r.error, "400Tick who lives here first.", "nobody ticked")
  eq(post({ op = "kin_home", asked = q[1].asked, grown = { emma }, children = { emma } }).error, "Emma is ticked twice. Choose one of the two.", "ticked twice")
  there_and_back({ op = "kin_home", asked = q[1].asked, grown = { tostring(mira), tostring(jonas) }, children = { tostring(theo) } }, "Jonas, Mira and Theo live here.", "ticked")
  eq(role(mira) .. role(jonas) .. role(theo) .. role(yara) .. role(emma), "parentparentchildotherother", "and the others do not")
  -- One more, alone.
  local emil = person("Emil Example", nil, { birthday = "2021-01-01" })
  q = N.questions(env(), graph())[1]
  eq(q.text, "Does Emil live here?", "one alone")
  eq(#q.choices, 2, "too young for a grown-up")
  there_and_back(q.choices[1].op, "Emil lives here.", "yes")
  eq(role(emil), "child", "as a child")
  -- Two without a child.
  reset()
  mira, jonas = person("Mira Example"), person("Jonas Example")
  post({ op = "kin_home", asked = { mira, jonas }, grown = { mira, jonas } })
  eq(role(mira), "partner", "without a child nobody is a parent")
  -- Whoever is tied to somebody that lives here now, counts anew.
  local ben, sandra = person("Ben Example", "other"), person("Sandra Example", "other")
  put(sandra, ben, 1) put(ben, sandra, 2)
  there_and_back({ op = "kin_home", person_id = ben, role = "child" }, "Ben lives here, as a child.", "moved in")
  eq(role(sandra), "relative", "and his mother is a relative")
end

-- Questions --------------------------------------------------------------------------------------
local function asks(e) local out = {} for i, q in ipairs(N.questions(e or env(), graph())) do out[i] = q.text end return table.concat(out, " ") end
do
  local mira, jonas, lena, theo = family()
  eq(asks(), "Who are the parents of Lena and Theo? Are Jonas and Mira a couple?", "the children first")
  local q = N.questions(env(), graph())
  local labels = {}
  for i, one in ipairs(q[1].choices) do labels[i] = one.label end
  eq(table.concat(labels, "|"), "Jonas and Mira|Only Jonas|Only Mira|Not the same for both", "one tap each")
  there_and_back(q[1].choices[4].op, "Then one after the other.", "one by one")
  eq(asks(), "Who are Lena's parents? Who are Theo's parents? Are Jonas and Mira a couple?", "asked alone")
  q = N.questions(env(), graph())
  truthy(q[1].choices[4].url:find("?person=" .. lena .. "&tie=parent#do-person-" .. lena, 1, true), "somebody else opens the panel")
  there_and_back({ op = "kin_skip", key = q[2].skip }, "All right. The hub does not ask that again.", "not again")
  eq(asks(), "Who are Lena's parents? Are Jonas and Mira a couple?", "is not asked again")
  post(q[1].choices[1].op)
  eq(asks(), "Are Jonas and Mira a couple?", "answered")
  post(N.questions(env(), graph())[1].choices[2].op)
  eq(asks(), "", "nobody is asked twice")
  eq(theo ~= jonas and mira ~= nil, true, "all there")

  -- The guards.
  family()
  lib.group[home.theo].meta.birthday = "1984-01-01" -- a grown son, as old as they are
  eq(asks(), "Who are Lena's parents? Are Jonas and Mira a couple?", "nobody is offered who is as old")
  family()
  local helga = person("Helga Example", "parent", { birthday = "1954-02-02" })
  put(helga, home.mira, 1) put(home.mira, helga, 2)
  q = N.questions(env(), graph())
  eq(#q[1].ticks, 3, "three grown-ups are ticked")
  eq(q[1].sends.kind, "parent", "and sent at once")
  post({ op = "relate", kind = "parent", of = { home.lena, home.theo }, person_id = { tostring(home.mira), tostring(home.jonas) } })
  eq(asks(), "Are Jonas and Mira a couple?", "a child in common, among three")
  family()
  lib.group[home.jonas].meta.birthday = "1955-01-01"
  eq(asks():find("couple", 1, true), nil, "not where they are far apart")
  -- Her own word.
  family("editor")
  helga = person("Helga Example", "grandparent", { birthday = "1954-02-02" })
  lib.kv["calls:" .. home.mira] = { mum = tostring(helga), oma = tostring(helga) }
  q = N.questions(env(), graph())
  eq(q[1].text, "You call Helga “Mum”. Is Helga your mother?", "from what she said before")
  eq(post(q[1].choices[1].op).message, "Helga is Mira's mother now.", "yes")
  eq(asks():find("Helga", 1, true), nil, "and Helga is placed")
end
do
  -- Who is Helga?
  local mira, jonas, lena, theo = tied()
  local helga = person("Helga Example", "other", { birthday = "1954-02-02" })
  person("Paul Example", "other", { birthday = "2019-06-21" })
  local gran = person("Zoe Example", "grandparent")
  eq(asks(), "Whose parent is Zoe? Who is Helga? Who is Paul?", "a grandmother first")
  local q = N.questions(env(), graph())
  local function labels(one) local out = {} for i, c in ipairs(one.choices) do out[i] = c.label end return table.concat(out, "|") end
  eq(labels(q[1]), "Jonas|Mira|Somebody else…", "whose parent")
  eq(labels(q[2]), "Jonas's parent|Mira's parent|A relative|A friend|Something else…", "who is that")
  eq(labels(q[3]), "A relative|A friend|Something else…", "nobody's parent at seven")
  eq(tostring(q[1].today) .. tostring(q[2].today), "truefalse", "only the grandmother is asked for on Today")
  local r = there_and_back(q[3].choices[2].op, "Paul is a friend and does not live here.", "a friend")
  eq(asks(), "Whose parent is Zoe? Who is Helga? Whose friend is Paul?", "asked on in the same place, and not in the message as well")
  eq(r.offer, nil, "only there")
  q = N.questions(env(), graph())
  eq(labels(q[3]), "Lena|Theo|Jonas|Mira|Somebody else…", "the children first")
  r = post(q[3].choices[2].op)
  eq(r.message, "Paul is Theo's friend now.", "and tied")
  r = post(N.questions(env(), graph())[2].choices[3].op)
  eq(r.message, "Helga is a relative and does not live here.", "a relative")
  eq(asks(), "Whose parent is Zoe? Whose brother or sister is Helga?", "and so on")
  post({ op = "relate", kind = "mother", person_id = gran, of = mira })
  post({ op = "relate", kind = "sister", person_id = helga, of = jonas })
  eq(asks(), "", "until all are placed")
  eq(theo ~= lena, true, "all there")
  -- Nobody at home: nobody to belong to.
  reset()
  person("Helga Example", "other")
  person("Paul Example", "friend")
  eq(asks(), "", "without anybody at home nothing is asked")
end

-- One a day ----------------------------------------------------------------------------------------
do
  family("editor")
  local e = env()
  local html = N.today_html(e)
  truthy(html:find("Who are the parents of Lena and Theo?", 1, true), "Today asks")
  truthy(html:find("1 more on People", 1, true), "and says that there is more")
  truthy(html:find("Not now", 1, true), "it can wait")
  local r = post({ op = "relate", kind = "parent", person_id = { home.mira, home.jonas }, of = { home.lena, home.theo }, from = "today" })
  eq(N.today_html(env()), "", "one a day")
  eq(lib.kv["kin_today:9"], "2026-12-30", "until tomorrow")
  eq(post(r.undo).message, "Undone.", "undone")
  truthy(N.today_html(env()) ~= "", "and asked again")
  r = post({ op = "kin_skip", today = true })
  eq(lib.kv["kin_today:9"], "2027-01-05", "not now is a week")
  post(r.undo)
  eq(lib.kv["kin_today:9"], nil, "and back")
  lib.kv["kin_today:9"] = "2026-12-29"
  truthy(N.today_html(env()) ~= "", "from that day on")
  local unknown = env()
  unknown.me_known = false
  eq(N.today_html(unknown), "", "not before the hub knows who is reading")
  family()
  post({ op = "kin_skip", today = true })
  eq(lib.kv["kin_today:0"], "2027-01-05", "without a login once for all")
end

-- Who may ---------------------------------------------------------------------------------------------
for _, who in ipairs({ "user", "guest" }) do
  family(who)
  local r, status = post({ op = "relate", kind = "friend", person_id = home.mira, of = home.jonas })
  truthy(status == 400 or status == 403, who .. ": is refused")
  if who == "user" then eq(r.error, "Only editors can change who belongs to whom.", "in plain words") end
  eq(asks(), "", who .. ": is asked nothing")
  eq(#relations({}), 0, who .. ": nothing is written")
end
for _, who in ipairs({ "editor", "admin" }) do
  family(who)
  eq(select(2, post({ op = "relate", kind = "friend", person_id = home.mira, of = home.jonas })), 200, who .. ": may")
end
do
  -- A host that cannot tell.
  family()
  mah.db.list_group_relations = nil
  eq(N.fetch(env()), nil, "an older host has no graph")
  eq(N.today_html(env()), "", "and no questions")
  eq(post({ op = "relate", kind = "friend", person_id = home.mira, of = home.jonas }).error, "This mahresources cannot tell the hub yet who belongs to whom. Update it first.", "and says so")
  family()
  mah.db.list_group_relations = function() return nil, "database is locked" end
  eq(select(2, N.fetch(env())), "database is locked", "a failure is told")
end

-- Typed lines -----------------------------------------------------------------------------------------
local function read(text, e) return N.read(text, e or env()) end
do
  local mira = tied()
  lib.role = "editor"
  local helga = person("Helga Example", "grandparent", { birthday = "1954-02-02" })
  local ute, karl = person("Ute Example", "grandparent"), person("Karl Example", "grandparent")
  eq(helga ~= mira and ute ~= karl, true, "all there")
  for line, says in pairs({
    ["Helga is Mira's mother"] = "Helga is Mira's mother.",
    ["Helga is Mira’s mum."] = "Helga is Mira's mother.",
    ["helga is the mother of mira"] = "Helga is Mira's mother.",
    ["Helga is my mum"] = "Helga is Mira's mother.",
    ["My mum is Helga"] = "Helga is Mira's mother.",
    ["Mira's mother is Helga"] = "Helga is Mira's mother.",
    ["I am Helga's daughter"] = "Mira is Helga's daughter.",
    ["I'm Helga's daughter"] = "Mira is Helga's daughter.",
    ["Karl and Ute are Jonas's parents"] = "Karl and Ute are Jonas's parents.",
    ["Karl & Ute are Jonas' parents"] = "Karl and Ute are Jonas's parents.",
    ["Karl and Ute are my parents-in-law"] = "Karl and Ute are Mira's parents-in-law.",
    ["Karl and Ute are my in-laws"] = "Karl and Ute are Mira's parents-in-law.",
    ["Ute is my mother in law"] = "Ute is Mira's mother-in-law.",
    ["Helga is Lena's and Theo's godmother"] = "Helga is Lena and Theo's godmother.",
    ["Helga is Lena and Theo's godmother"] = "Helga is Lena and Theo's godmother.",
    ["Helga is the godmother of Lena and Theo"] = "Helga is Lena and Theo's godmother.",
    ["Karl and Ute are married"] = "Karl is Ute's partner.",
    ["Karl and Ute are a couple"] = "Karl is Ute's partner.",
    ["Karl is married to Ute"] = "Karl is Ute's partner.",
    ["Helga and Ute are sisters"] = "Helga is Ute's sister.",
    ["Helga and Ute are best friends"] = "Helga is Ute's best friend.",
    ["Helga and Ute are neighbors"] = "Helga is Ute's neighbour.",
    ["Helga is friends with Ute"] = "Helga is Ute's friend.",
    ["Helga is a friend of mine"] = "Helga is Mira's friend.",
    ["Paul is Theo's friend"] = "Paul is Theo's friend. Adds Paul as a new person.",
    ["Paul Miller is Theo's best friend"] = "Paul Miller is Theo's best friend. Adds Paul Miller as a new person.",
    ["Theo's babysitter is Yara"] = "Yara is Theo's babysitter. Adds Yara as a new person.",
    ["Auntie Anna is Mira's sister"] = "Auntie Anna is Mira's sister. Adds Anna as a new person.",
    ["Theo is Paul's friend"] = "Theo is Paul's friend. Adds Paul as a new person.",
    ["Émile and Zoë are Lena's friends"] = "Émile and Zoë are Lena's friends. Adds Émile and Zoë as new people.",
    ["Jonas is Theo's dad"] = "Jonas is Theo's father.",
  }) do
    local r = read(line)
    eq(r and r.kind .. ": " .. tostring(r.says), "move: " .. says, line)
    truthy(r and r.ask and r.ask.choices[1].set.kind == "note", line .. ": can stay a note")
  end
  eq(read("Mira is Theo's parent").says, "The hub knows that already: Mira is Theo's parent.", "known already")
  eq(read("Theo is Mira's dad").says, "Theo is Mira's child already.", "what cannot be is said at once")
  eq(read("Theo is Mira's dad").op, nil, "and not saved")
  -- Lines that stay what they were.
  for _, line in ipairs({
    "Theo is at Paul's", "Mira's mum is ill", "Paul is Theo's friend, call him", "Is Paul Theo's friend?", "Theo's friend is coming at 3", "Theo is ill", "Lena is Theo's favourite",
    "ring Mum back", "Helga's birthday", "Theo's birthday is on Friday", "dentist Friday", "Mira is home", "Jonas is away", "buy milk", "Theo and Lena are at Helga's", "Theo and Lena are home",
    "My sister is coming", "Theo's teacher is Ms Miller", "The car is Mira's", "She is Mira's mother", "Ask Theo's friend", "Jonas: ring the bank", "Theo's present for Paul", "Paul's mum called",
    "pick up Theo's friend", "Helga is Mira's mother and Paul is Theo's friend, yes", "party for Theo's friends", "Theo is 6", "my friend", "Theo's best friend", "Friday is Theo's friend",
    "Lena and Theo are friends of the zoo", "the cat is Theo's best friend",
  }) do
    local r = read(line)
    eq(r and r.kind or "nothing", "nothing", line .. ": is none of these")
  end
  -- What cannot be kept is a note, and no job.
  local r = read("Sandra is Paul's mum")
  eq(r.kind, "note", "two unknown people")
  eq(r.hint, "Add one of the two on People first, then the hub can keep who they are.", "and what to do")
  eq(read("Karl is Ute's ex-husband").kind, "note", "what the hub does not keep")
  lib.role = "user"
  eq(read("Helga is Mira's mother").kind, "note", "without the right to change it")
  lib.role = nil
  eq(read("Helga is my mum").kind, "note", "without knowing who types")
  -- Two of the same name.
  person("Theo Miller", "friend")
  r = read("Helga is Theo's godmother")
  eq(r.says .. r.asks, "There is more than one Theo.Which one?", "two of that name")
  eq(r.choices[1].label .. "|" .. r.choices[2].label, "Theo Example|Theo Miller", "by their whole names")
  eq(post(r.choices[1].op).message, "Helga is Theo Example's godmother now.", "one tap")
  local db = mah.db.list_group_relations
  mah.db.list_group_relations = nil
  eq(read("Karl is Mira's friend").kind, "note", "an older host")
  mah.db.list_group_relations = db
  -- Costs nothing for any other line.
  lib.reads = 0
  read("dentist Friday 15:30")
  eq(lib.reads, 0, "other lines read no relations")
end

-- Several lines at once ----------------------------------------------------------------------------------
do
  tied()
  local before = state()
  local r, status = post({ op = "capture", text = "Paul is Theo's friend\nSandra is Paul's mum\nPaul is Lena's friend" })
  eq(status, 200, "three lines: " .. tostring(r.error))
  eq(r.message, "3 lines: 3 changes. All saved.", "read together")
  local count = 0
  for _ in pairs(lib.group) do count = count + 1 end
  eq(count, 6, "two new people")
  eq(#relations({}), 10 + 6, "three ties")
  eq(post(r.undo).message, "Undone.", "undone")
  eq(state(), before, "all of it")
  r = post({ op = "capture", text = "Lena and Theo are brother and sister" })
  eq(r.message, "The hub knows that already: Lena is Theo's sibling. Sister or brother?", "typed what is known")
  r = post({ op = "capture", text = "Helga is Mira's mother" })
  eq(r.message, "Helga is Mira's mother now. Helga is new in the hub, as a grandparent.", "one line")
  -- Sisters are sisters both ways.
  family()
  post({ op = "capture", text = "Lena and Theo are brothers" })
  eq(relations({ from_group_id = home.lena, to_group_id = home.theo })[1].name .. relations({ from_group_id = home.theo, to_group_id = home.lena })[1].name, "brotherbrother", "both of them")
end

-- Who is Mum? ------------------------------------------------------------------------------------------------
do
  local mira = tied()
  lib.role = "editor"
  local helga, ute, karl, yara = person("Helga Example", "grandparent"), person("Ute Example", "grandparent"), person("Karl Example", "grandparent"), person("Yara Example", "other")
  local function may(word)
    local some, not_these = N.meant_by(env(), word)
    local out = {}
    for _, map in ipairs({ some or {}, not_these }) do
      local names = {}
      for id in pairs(map) do names[#names + 1] = lib.group[id].name:match("^%S+") end
      table.sort(names)
      out[#out + 1] = table.concat(names, " ")
    end
    return (some and "" or "nobody") .. table.concat(out, " / ")
  end
  function mah.util.today() return TODAY end
  local function ask(text)
    local body
    A.parse({ query = { text = text }, principal = principal(), status = function() end, json = function(b) body = b end })
    local names = {}
    for i, one in ipairs(body.ask and body.ask.choices or {}) do names[i] = one.label end
    return { whois = body.ask and body.ask.text:match("Who is “(.-)”"), names = table.concat(names, " "), says = body.says, kind = body.kind }
  end
  eq(may("Oma"), "nobody / ", "nothing is known of any grandmother")
  put(helga, mira, 1) put(mira, helga, 2)
  put(ute, home.jonas, 1, "mother") put(home.jonas, ute, 2)
  put(karl, home.jonas, 1, "father") put(home.jonas, karl, 2)
  -- Worked out: Ute is Jonas's mother, so she is Lena and Theo's grandmother.
  eq(may("Oma"), "Helga Ute / Karl", "the grandparents of the children, but for the grandfather")
  eq(may("Opa"), "Helga Karl / Ute", "and the other way round")
  eq(ask("coffee with Mum on Saturday").names, "Helga Ute Yara Jonas", "her own parent first, and the others as long as nobody said mother")
  put(helga, mira, 1, "mother")
  eq(may("Mum"), "Helga / Karl", "her own parent, not his")
  for id, row in pairs(lib.relations) do if row.from_group_id == helga and row.name == "mother" then lib.relations[id] = nil end end
  eq(may("Helga"), "nobody / ", "a name is no family word")
  -- One said to be her grandparent in so many words, rather than worked out.
  local old = person("Olga Example", "relative")
  put(old, mira, 5, "grandmother") put(mira, old, 5, "grandchild")
  eq(may("Oma"), "Helga Olga Ute / Karl", "her own as well")
  -- Whose mother nobody has said she is: she is asked, and the answer can be kept as a tie.
  local MUM = "coffee with Mum on Saturday"
  eq(ask(MUM).whois, "Mum", "a parent, but nobody said mother")
  local r = post({ op = "capture", text = "ring Mum back tomorrow with Jonas" })
  falsy(r.error, "saved")
  local mum
  for _, q in ipairs(U.people(tax)) do if q.id == helga then mum = q end end
  local offer = N.offer_after(env(), mum, "Mum") or {}
  eq(offer.label, "Helga is Mira's mother", "one more tap")
  eq(post(offer.op or {}).message, "Helga is Mira's mother now.", "and it is kept")
  eq(N.offer_after(env(), mum, "Mum"), nil, "known: not offered again")
  eq(N.offer_after(env(), mum, "Oma"), nil, "an Oma says nothing about whose parent she is")
  -- From now on nobody is asked.
  eq(ask(MUM).whois, nil, "the hub knows who that is")
  truthy(ask(MUM).says:find("Helga, with Mira", 1, true), "and puts her down")
  eq(ask("coffee with Mama on Saturday").whois, nil, "in any word for it")
  eq(ask("coffee with Dad on Saturday").whois, "Dad", "but not who her father is")
  -- What a child says to its mum, or of somebody else's: that is not the mother of whoever writes.
  for _, line in ipairs({ "Theo: Mama, why is the moon following us?", "Theo asks his mum why the sky is blue", "Lena said: my mum is the best climber", "Lena made a card for Mama",
    "Theo picked up by Max's mum Fri", "Theo's mum is ill", "Paul's mum picks up Theo Friday 15:00" }) do
    falsy((ask(line).says or ""):find("Helga", 1, true), line)
  end
  eq(ask("Lena made a card for Mama").whois, "Mama", "in a memory it may be herself, so she is asked")
  -- One line says nothing of the next.
  post({ op = "capture", text = MUM .. "\nTheo: Mama, why is the moon following us?" })
  for _, note in pairs(lib.note) do
    if note.name:find("moon", 1, true) then falsy(FH.json.encode(note):find("Helga", 1, true), "a memory after such a line") end
  end
  -- Two mothers: asked, between the two.
  put(yara, mira, 1, "mother") put(mira, yara, 2)
  eq(ask(MUM).whois, "Mum", "two of them")
  eq(may("Mum"), "Helga Yara / Karl", "between the two")
  -- A stepmother is asked for.
  tied()
  lib.role = "editor"
  local step = person("Sandra Example", "relative")
  put(step, home.mira, 1, "stepmother") put(home.mira, step, 2, "stepdaughter")
  eq(ask(MUM).whois, "Mum", "she may call her so, or not")
  -- Somebody nothing is known of may be meant as well, after those who fit.
  tied()
  lib.role = "editor"
  local one = person("Helga Example", "grandparent")
  person("Bea Example", "grandparent")
  person("Paul Example", "friend")
  put(one, home.mira, 1, "mother") put(home.mira, one, 2)
  eq(ask("Oma eye clinic Monday 10:15").names, "Helga Bea", "first who fits, then who may")
  -- One nobody has called she or he is not the only answer.
  tied()
  lib.role = "editor"
  one = person("Helga Example", "grandparent")
  local two = person("Otto Example", "grandparent")
  put(one, home.mira, 1) put(home.mira, one, 2)
  eq(ask("Dad eye clinic Monday 10:15").names, "Helga Otto", "both of them")
  put(two, home.jonas, 1, "father") put(home.jonas, two, 2)
  truthy(ask("Dad eye clinic Monday 10:15").names:find("Otto", 1, true), "she alone is no answer to who Dad is")
  -- Who may not write is offered nothing.
  lib.role = "user"
  eq(N.offer_after(env(), U.people(tax)[1], "Mum"), nil, "not for everybody")
end

-- Sections -----------------------------------------------------------------------------------------------
do
  tied()
  local sandra, paul, tom = person("Sandra Example", "other"), person("Paul Example", "friend"), person("Tom Example", "other")
  put(paul, home.theo, 6) put(home.theo, paul, 6)
  put(sandra, paul, 1, "mother") put(paul, sandra, 2)
  put(tom, home.lena, 5, "godfather") put(home.lena, tom, 5)
  local g = graph()
  eq(tostring(N.is_family(g, g.by[tom])) .. tostring(N.is_family(g, g.by[paul])) .. tostring(N.is_family(g, g.by[sandra])), "truefalsefalse", "who is family")
  eq(phrase(sandra), "Paul's mother", "somebody outside, by somebody outside")
  eq(phrase(tom), "Lena's godfather", "a godfather")
  eq(phrase(paul), "Theo's friend", "a friend")
end

-- What a second look found --------------------------------------------------------------------------------
do
  -- Whose side she is on is known, once she is the mother of one of them.
  tied()
  lib.role = "editor"
  local helga = person("Helga Example", "grandparent")
  put(helga, home.mira, 1, "mother") put(home.mira, helga, 2)
  local r = post({ op = "relate", kind = "grandmother", person_id = helga, of = home.theo })
  eq(r.message, "The hub knows that already: Helga is Theo's grandmother.", "nothing to ask")
  eq(r.offer, nil, "and no other side to choose")
  -- Known as a parent only: "grandmother" says that she is the mother.
  tied()
  helga = person("Helga Example", "grandparent")
  put(helga, home.mira, 1) put(home.mira, helga, 2)
  r = post({ op = "relate", kind = "grandmother", person_id = helga, of = home.theo })
  eq(r.message, "Helga is Theo's grandmother now.", "said, and nothing to ask")
  eq(lines(home.mira), "Partner Jonas · Mother Helga · Children Lena, Theo", "the word stands where it belongs")
  eq(#relations({ group_id = home.theo, relation_types = { 5 } }), 0, "and no second tie is made")

  -- A brother by word and a sister by the parents, on one line of the row.
  tied()
  lib.role = "editor"
  local ben = person("Ben Example", "other")
  put(ben, home.theo, 4, "brother") put(home.theo, ben, 4)
  local e = env()
  e.query, e.can_write = {}, true
  local row = N.page_body(e):match('data%-key="person:' .. U.int(home.theo) .. '".-</li></ul>.-Open Theo')
  truthy(row:find("Remove: Theo&#39;s brother Ben", 1, true), "what is stored can be removed")
  falsy(row:find("sibling Lena\"", 1, true), "what follows cannot")
  truthy(row:find("Worked out from these: sibling Lena.", 1, true), "it is said where it comes from")

  -- "Other" is an answer, and stays one.
  tied()
  lib.role = "editor"
  r = post({ op = "kin_home", person_id = home.jonas, role = "other" })
  eq(r.message .. " " .. role(home.jonas), "Jonas does not live here. other", "chosen by hand")
  eq(post(r.undo).message .. " " .. role(home.jonas), "Undone. parent", "and back")
  post({ op = "kin_home", person_id = home.jonas, role = "other" })
  local paul = person("Paul Example", "other")
  post({ op = "relate", kind = "friend", person_id = paul, of = home.theo })
  eq(role(home.jonas) .. " " .. role(paul), "other friend", "no tie of somebody else changes it")

  -- What somebody wrote on the page of a relation is theirs.
  tied()
  helga = person("Helga Example", "grandparent")
  put(helga, home.theo, 5, "grandmother, raised him 2020-2022", "Knows where his insulin is.") put(home.theo, helga, 5)
  there_and_back({ op = "relate", kind = "mother", person_id = helga, of = home.mira }, "Helga is Mira's mother now.", "a grandmother with a story")
  local kept = relations({ from_group_id = helga, to_group_id = home.theo })[1] or {}
  eq(tostring(kept.name) .. " | " .. tostring(kept.description), "raised him 2020-2022 | Knows where his insulin is.", "only the word moves")
  eq(lines(home.theo, true), "Parents Jonas, Mira · (Sibling Lena) · (Grandmother Helga)", "and she is listed once")
  family()
  local tom, anna = person("Tom Example", "friend"), person("Anna Example", "relative")
  put(anna, home.mira, 4, "sister") put(home.mira, anna, 4, "sister")
  put(tom, home.mira, 5, "best man at our wedding", "Phone 0123") put(home.mira, tom, 5)
  post({ op = "relate", kind = "partner", person_id = tom, of = anna })
  eq((relations({ from_group_id = tom, to_group_id = home.mira })[1] or {}).name, "best man at our wedding", "words of their own stay")
  put(anna, home.lena, 5, "great-aunt, aunt", "from Lyon") put(home.lena, anna, 5)
  post({ op = "unrelate", kind = "aunt", person_id = anna, of = home.lena })
  kept = relations({ from_group_id = anna, to_group_id = home.lena })[1] or {}
  eq(tostring(kept.name) .. " | " .. tostring(kept.description), "great-aunt | from Lyon", "Remove takes the word it names")
  post({ op = "unrelate", kind = "relative", person_id = anna, of = home.lena })
  eq(#relations({ from_group_id = anna, to_group_id = home.lena }), 0, "and the tie, when that is what it names")

  -- "Papa" at home is what the children call him.
  family("editor")
  for _, id in ipairs({ home.mira, home.jonas }) do lib.group[id].meta.birthday = nil end
  lib.kv["family:called:" .. U.int(home.mira)] = nil
  r = post({ op = "call_name", person_id = home.jonas, name = "Papa" })
  falsy(FH.json.encode(r):find("father", 1, true), "her husband is not offered as her father")
  falsy(asks():find("Is Jonas your father", 1, true), "nor asked about")

  -- The wrong way round.
  tied()
  helga = person("Helga Example", "grandparent", { birthday = "1954-02-02" })
  put(helga, home.mira, 1, "mother") put(home.mira, helga, 2)
  local function no(kind, who, whose) return (post({ op = "relate", kind = kind, person_id = who, of = whose }).error) end
  eq(no("grandparent", home.theo, helga), "Theo is Helga's grandchild already.", "no grandparent of his grandmother")
  eq(no("uncle", home.theo, home.jonas), "Theo is Jonas's child already.", "no uncle of his father")
  eq(no("mother", home.lena, home.theo), "Lena is only 5 years older than Theo, so Lena cannot be Theo's parent.", "no mother at five")
  eq(no("partner", home.mira, home.theo), "Mira is Theo's parent already.", "no couple")
  eq(post({ op = "relate", kind = "partner", person_id = home.mira, of = home.theo }).offer, nil, "and no button that makes them one")
  eq(no("godmother", home.lena, home.theo), nil, "a sister can be a godmother")
  eq(no("stepmother", person("Sandra Example", "other", { birthday = "2005-01-01" }), home.lena), nil, "a stepmother may be young")

  -- Undo takes nobody away who has become somebody.
  family()
  r = post({ op = "relate", kind = "friend", person_id = "new", name = "Paul", of = home.theo })
  lib.group[find_id("Paul")].name = "Paul Miller"
  eq(post(r.undo).message, "Undone. Paul stays in the hub, because something was changed since.", "another name")
  r = post({ op = "relate", kind = "friend", person_id = "new", name = "Kim", of = home.theo })
  lib.group[find_id("Kim")].meta.role = "child"
  eq(post(r.undo).message, "Undone. Kim stays in the hub, because something was changed since.", "another Role")

  -- That answers nothing, so it is not the question of the day.
  family("editor")
  r = post({ op = "kin_skip", key = { "alone:" .. U.int(home.lena), "alone:" .. U.int(home.theo) }, apart = true, from = "today" })
  eq(r.message .. tostring(N.may_ask_today(env())), "Then one after the other.true", "the next question comes at once")

  -- Husband and wife change words together.
  family()
  post({ op = "relate", kind = "girlfriend", person_id = home.mira, of = home.jonas })
  post({ op = "relate", kind = "husband", person_id = home.jonas, of = home.mira })
  eq(lines(home.jonas) .. " / " .. lines(home.mira), "Wife Mira / Husband Jonas", "married, both of them")
  -- Gone is the word, not what follows.
  tied()
  put(home.lena, home.theo, 4, "sister") put(home.theo, home.lena, 4)
  r = post({ op = "unrelate", kind = "sister", person_id = home.lena, of = home.theo })
  eq(r.message, "Removed. Lena is still Theo's sibling, because of whose children they are.", "no more is claimed than is so")
  -- Both words, also where one is known.
  post({ op = "capture", text = "Lena is Theo's sister" })
  r = post({ op = "capture", text = "Lena and Theo are sisters" })
  falsy(r.message:find("already", 1, true), "Theo's word is new")
  eq(lines(home.lena, true):match("%(?Sister Theo%)?") ~= nil, true, "and kept")
  -- A little cousin is nobody's brother here.
  family("editor")
  person("Emil Example", "relative", { birthday = "2019-01-01" })
  falsy(asks():find("Whose brother or sister is Emil", 1, true), "a boy of seven")
  -- A family name, and who "I" am.
  eq(tostring(read("Millers are Mira's neighbours")), "nil", "a family is nobody called Millers")
  lib.role = nil
  person("Helga Example", "grandparent")
  eq((N.read("I am Helga's daughter", env()) or {}).hint, "The hub does not know who you are yet, so this is only a note.", "I, like me")
  -- Answered twice.
  reset("editor")
  local pim = person("Pim Example", nil)
  post({ op = "kin_home", asked = { pim }, nobody = true })
  eq(post({ op = "kin_home", asked = { pim }, nobody = true }).error, "That was answered already. Reload the page.", "on another device")
  reset()
end

-- And a third one ----------------------------------------------------------------------------------------
do
  -- A caption that may be a memory: nobody is put down for "Mama" without being asked.
  tied()
  lib.role = "editor"
  local helga = person("Helga Example", "grandparent")
  put(helga, home.mira, 1, "mother") put(home.mira, helga, 2)
  for _, line in ipairs({ "Theo and Mama in the snow", "Mama and Theo on the swing", "Mama, Papa and Theo at the zoo", "Mama on the swing", "mum of Max rings tomorrow at 9", "new mum group Monday 10" }) do
    local r = post({ op = "capture", text = line })
    falsy((r.message or ""):find("Helga", 1, true), line .. ": " .. tostring(r.message))
  end
  local r = post({ op = "capture", text = "Mum would like a scarf" })
  truthy(r.message:find("Helga", 1, true), "what is hers stays hers: " .. tostring(r.message))

  -- With a day it is a plan.
  for _, line in ipairs({ "Mum brings the cake on Friday", "Mum and Dad come on Friday", "coffee with Mum on Friday" }) do
    r = post({ op = "capture", text = line })
    truthy(r.message:find("Helga", 1, true), line .. ": " .. tostring(r.message))
  end

  -- Several lines, undone together: who was added with them goes along.
  for _, lines_of in ipairs({ "Otto is Mira's father\nOlga is Otto's wife\nOlga is Theo's grandma", "Sandra is Lena's friend\nSandra is Mira's sister", "Paul is Theo's friend\nPaul is Lena's cousin" }) do
    tied()
    lib.role = "editor"
    local before = state()
    r = post({ op = "capture", text = lines_of })
    truthy(state() ~= before, "said")
    eq(post(r.undo).message, "Undone.", "undone at once")
    eq(state(), before, "and nobody is left over: " .. lines_of:match("^%a+"))
  end
  r = post({ op = "capture", text = "Paul is Theo's friend\nPaul is Lena's cousin" })
  for _, one in pairs(lib.group) do if one.name == "Paul" then one.meta.birthday = "2019-01-01" end end
  eq(post(r.undo).message, "Undone. Paul stays in the hub, because something was changed since.", "it is said who stays")

  -- A great-grandmother is on nobody's side as a mother.
  tied()
  lib.role = "editor"
  helga = person("Helga Example", "grandparent")
  local olga = person("Olga Example", "grandparent")
  put(helga, home.mira, 1, "mother") put(home.mira, helga, 2)
  put(olga, helga, 1, "mother") put(helga, olga, 2)
  r = post({ op = "relate", kind = "grandmother", person_id = olga, of = home.theo })
  eq(r.message, "Olga is Theo's grandmother now.", "said, and not asked whose side")
  eq(r.offer, nil, "she is Mira's grandmother already")

  -- A button is there only when it works.
  tied()
  lib.role = "editor"
  local anna = person("Anna Example", "relative", { birthday = "1980-01-01" })
  put(anna, home.mira, 4, "sister") put(home.mira, anna, 4, "sister")
  r = post({ op = "relate", kind = "mother", person_id = anna, of = home.mira })
  eq(r.error .. tostring(r.offer), "Anna is Mira's sister already.nil", "she is too young for that")
  eq(post({ op = "relate", kind = "partner", person_id = home.mira, of = home.theo, instead = true }).error, "Mira is Theo's mother already.", "nor without a button")
  -- In either order.
  for _, kinds in ipairs({ { "stepmother", "aunt" }, { "aunt", "stepmother" } }) do
    tied()
    anna = person("Anna Example", "relative")
    for _, kind in ipairs(kinds) do eq(post({ op = "relate", kind = kind, person_id = anna, of = home.theo }).error, nil, kind .. ", " .. kinds[1] .. " first") end
  end
  -- A husband is no uncle, also with that word, and half a sister no aunt.
  tied()
  put(home.jonas, home.mira, 3, "husband")
  for _, one in ipairs({ { "uncle", home.jonas, home.mira }, { "father-in-law", home.jonas, home.mira } }) do
    truthy(post({ op = "relate", kind = one[1], person_id = one[2], of = one[3] }).error, one[1])
  end
  family()
  post({ op = "relate", kind = "half-sister", person_id = home.lena, of = home.theo })
  eq(post({ op = "relate", kind = "aunt", person_id = home.lena, of = home.theo }).error, "Lena is Theo's half-sister already.", "nor she his aunt")
  r = post({ op = "relate", kind = "parent", person_id = home.theo, of = home.lena })
  eq(r.offer, nil, "the other way round would be refused as well")
  -- "Married" of one who was a girlfriend.
  family("editor")
  post({ op = "capture", text = "Mira is Jonas's girlfriend" })
  eq(post({ op = "capture", text = "Mira and Jonas are married" }).message, "Mira is Jonas's wife now.", "she is his wife now")
  family("editor")
  post({ op = "capture", text = "Jonas is Mira's boyfriend" })
  eq(post({ op = "capture", text = "Mira is married to Jonas" }).message, "Jonas is Mira's husband now.", "or he her husband")
  family("editor")
  eq(post({ op = "capture", text = "Mira and Jonas are married" }).message, "Mira is Jonas's partner now.", "nobody's sex is guessed")
  reset()
end

-- What the browser showed ---------------------------------------------------------------------------------
do
  local function parse(query)
    local body
    A.parse({ query = query, principal = principal(), status = function() end, json = function(b) body = b end })
    return body
  end
  -- Several lines: each says what it is.
  tied()
  lib.role = "editor"
  local body = parse({ text = "Paul is Lena's friend\nSandra is Paul's mum" })
  local rows = {}
  for i, one in ipairs(body.rows or {}) do rows[i] = one.says end
  eq(table.concat(rows, " | "), "Paul is Lena's friend. Adds Paul as a new person. | Sandra is Paul's mother. Adds Sandra as a new person.", "the tie itself, too")

  -- Somebody who moves in may have another parent there.
  local r = post({ op = "relate", kind = "daughter", person_id = "new", name = "emma", of = home.mira })
  eq(r.message, "Emma is Mira's daughter now. Emma is new in the hub, as a relative.", "a name begins with a capital")
  r = post(r.offer.op)
  eq(r.message, "Emma lives here, as a child.", "moved in")
  eq((r.offer or {}).label, "Jonas is Emma's parent, too", "and the other one is a tap away")
  eq(post(r.offer.op).message, "Jonas is Emma's parent now. Mother or father?", "taken")

  -- Her father lives elsewhere, and so does his new partner.
  tied()
  lib.role = "editor"
  local carl, dora = person("Carl Example", "relative"), person("Dora Example", "relative")
  put(carl, dora, 3) put(dora, carl, 3)
  local ina = person("Ina Example", "relative")
  put(carl, ina, 1) put(ina, carl, 2)
  eq(post({ op = "kin_home", person_id = ina, role = "child" }).offer, nil, "she is not offered as a mother")

  -- Mother or father, also later.
  tied()
  lib.role = "editor"
  local function panel(id)
    local e = env()
    e.query, e.can_write = {}, true
    return N.page_body(e):match('data%-key="person:' .. U.int(id) .. '".-Open [^<]+</a>')
  end
  local function which(id) return (panel(id):match('<p class="fh%-which">(.-)</p>') or "nothing"):gsub("<[^>]+>", "|"):gsub("|+", "|"):gsub("&#39;", "'") end
  eq(which(home.mira), "Mira is Lena and Theo's |mother|father|", "in her panel")
  eq(which(home.lena), "Lena is Jonas and Mira's |daughter|son|", "a child is somebody's child")
  truthy(panel(home.mira):find('aria-label="mother: what Mira is to Lena and Theo"', 1, true), "and the button says all of it")
  post({ op = "relate", kind = "mother", person_id = home.mira, of = { home.lena, home.theo } })
  eq(which(home.mira), "nothing", "said once is enough")
  truthy(panel(home.mira):find("Lives here: parent", 1, true), "what she is at home")
  local paul = person("Paul Example", "friend")
  eq(which(paul), "nothing", "a friend is a friend")
  truthy(panel(paul):find("Lives elsewhere: friend", 1, true), "and does not live there")

  -- "Ours".
  local yara = person("Yara Example", "other")
  eq(post({ op = "capture", text = "Yara is our babysitter" }).message, "Yara is Lena and Theo's babysitter now.", "of the children")
  eq(post({ op = "capture", text = "Our neighbour is Paul" }).message, "Paul is Mira's neighbour now.", "of whoever says it")
  eq(phrase(yara), "Lena and Theo's babysitter", "kept")
  eq(tostring(read("Yara is our hero")), "nil", "and nothing else")
  eq(post({ op = "capture", text = "Lena is our babysitter" }).message, "Lena is Theo's babysitter now.", "not her own")
  person("Our Nan", "grandparent")
  eq(post({ op = "capture", text = "Paul is Our Nan's friend" }).message, "Paul is Our's friend now.", "somebody may be called so (by the first word, as everywhere)")

  -- One or two of them, as the question says.
  family("editor")
  person("Ute Example", "parent")
  local q = N.questions(env(), graph())[1]
  eq(q.sends.most, 2, "sent along")
  local three = FH.util.copy(q.sends)
  three.person_id = { home.mira, home.jonas, find_id("Ute Example") }
  eq(post(three).error, "Tick one or two.", "not three")

  -- Nobody is said to live here: nobody can say who they are, and that question comes first.
  reset("editor")
  person("Mira Example", nil) person("Theo Example", nil)
  local e = env()
  e.me, e.me_known = nil, false
  truthy(N.today_html(e):find("Who lives here?", 1, true), "asked before who is reading is known")
  truthy(N.today_html(e):find("Whoever is not ticked lives elsewhere.", 1, true), "and what a gap means")
  family("editor")
  e = env()
  e.me, e.me_known = nil, false
  eq(N.today_html(e), "", "once somebody lives here, who is reading comes first")

  -- How many there are.
  tied()
  lib.role = "editor"
  person("Ina Example", "other") person("Ole Example", "friend") person("Tom Example", "friend")
  e = env()
  e.query, e.can_write = {}, true
  truthy(N.page_body(e):find("2 more questions", 1, true), "it is said how many follow")

  -- Setup has not run since the update.
  local keep_types = tax.relation_types
  tax.relation_types = nil
  eq((read("Paul is Theo's friend") or {}).hint, "Setup has to run again before the hub can keep who is whose. Until then this is a note.", "why it is a note")
  tax.relation_types = keep_types
  reset()
end

-- The page ------------------------------------------------------------------------------------------------
do
  local function page(query)
    local e = env()
    e.query, e.can_write = query or {}, lib.role ~= "guest"
    return N.page_body(e)
  end
  local function count(html, text) return select(2, html:gsub(text, "")) end
  tied()
  lib.role = "editor"
  local theo = home.theo
  local paul = person("Paul <b>&</b> Example", "friend")
  put(paul, theo, 6) put(theo, paul, 6)
  local html = page()
  eq(count(html, 'class="fh%-item fh%-person"'), 5, "a row for everybody")
  eq(count(html, 'id="people%-home"') .. count(html, 'id="people%-family"') .. count(html, 'id="people%-others"'), "101", "no heading over nobody")
  falsy(html:find("<b>", 1, true), "a name is no markup")
  falsy(html:find("kin-find", 1, true), "five are found by looking")
  truthy(html:find('<span class="fh-muted">Parent</span> Jonas</span>', 1, true), "the panel has a line for each tie")
  eq(count(html, ">Remove<"), 3 + 3 + 2 + 3 + 1, "each with its button")
  truthy(html:find("Worked out from these: sibling Theo.", 1, true), "and says what follows")
  -- A link from a question opens the panel with the kind chosen, but only one there is.
  html = page({ person = U.int(theo), tie = "parent" })
  truthy(html:find('<option value="parent" selected', 1, true) and html:find("data-fh-first", 1, true), "the kind of the link is chosen")
  falsy(page({ person = U.int(theo), tie = '"><script>' }):find("<script>", 1, true), "whatever the link says")
  falsy(page({ person = "x", tie = "parent" }):find("data-fh-first", 1, true), "for nobody")
  -- Places and practices: by name, each with its number to tap.
  local function place(name, meta) return mah.db.create_group({ name = name, category_id = tax.groups.institution, meta = A.encode_meta(meta) }).id end
  falsy(page():find("Places and practices", 1, true), "no heading over nothing")
  local school = place("School <b>", {})
  place("Paediatrician", { phone = "+49 (0)30 555-0123, Mon to Thu" })
  place("Dentist", { phone = "ask Helga" })
  local places = page():match('<section class="fh%-section" id="places".-</section>')
  truthy(places:find(">Dentist<.->Paediatrician<.->School &lt;b&gt;<"), "by their names")
  truthy(places:find('<a class="fh-btn fh-btn--tap" href="tel:+49305550123" aria-label="Call Paediatrician, +49 (0)30 555-0123, Mon to Thu">', 1, true), "the phone dials the number and nothing else")
  eq(count(places, "tel:"), 1, "and what is no number is only text")
  place("Plumber", { phone = "030/5550123 / 0170 5550124" })
  truthy(page():find('href="tel:0305550123"', 1, true), "of two numbers the first, and not both in one")
  truthy(places:find('<span class="fh-item__meta">ask Helga</span>', 1, true), "")
  truthy(places:find('href="/group?id=' .. U.int(school) .. '"', 1, true), "each leads to its page")
  lib.broken = "institution"
  truthy(page():find("The places and practices could not be read: disk I/O error.", 1, true), "a failure is said, and is not an empty list")
  lib.broken = nil
  local people = lib.group
  lib.group = { [school] = people[school] }
  truthy(page():find("Places and practices", 1, true), "also where nobody is entered yet")
  lib.group = people
  local id_was = tax.groups.institution
  tax.groups.institution = nil
  falsy(page():find("Places and practices", 1, true), "and not before setup has made the category")
  tax.groups.institution = id_was

  -- Somebody who may read only.
  lib.role = "user"
  html = page()
  eq(count(html, "fh%-pop") + count(html, "fh%-question") + count(html, "You can also type it"), 0, "no dots, no question, no hint")
  eq(count(html, "Parents"), 2, "but the ties")
  lib.role = "editor"
  -- More than a few: a field to find somebody.
  for i = 1, 6 do person("Guest" .. string.char(96 + i) .. " Example", "other") end
  truthy(page():find('data-fh-find="people-home people-family people-others"', 1, true), "eleven are looked for")
  -- Reading fails.
  local list = mah.db.list_group_relations
  mah.db.list_group_relations = function() return nil, "database is <locked>" end
  html = page()
  truthy(html:find("Who belongs to whom could not be read: database is &lt;locked&gt;.", 1, true), "said, with the reason")
  eq(count(html, 'class="fh%-item fh%-person"'), 11, "everybody is there")
  eq(count(html, "fh%-pop"), 0, "and nothing can be changed blindly")
  eq(N.header_html(env(), theo), "", "the header of a page says nothing")
  -- An older host.
  mah.db.list_group_relations = nil
  html = page()
  truthy(html:find("This mahresources cannot tell the hub yet who belongs to whom.", 1, true), "an older host is named as the reason")
  eq(count(html, "fh%-pop") .. count(html, "fh%-question"), "00", "without questions and panels")
  mah.db.list_group_relations = list
  -- Nobody lives here yet: one folded list, and the question.
  reset("editor")
  person("Mira Example", nil) person("Theo Example", nil)
  html = page()
  truthy(html:find("Who lives here?", 1, true) and html:find("<details", 1, true) and html:find("Everybody", 1, true), "the question first")
  eq(count(html, "At home") .. count(html, "Friends and others"), "00", "no list says what nobody said")
  -- Nobody at all.
  reset("editor")
  html = page()
  truthy(html:find("No people yet.", 1, true) and html:find("Add person", 1, true), "an empty hub")
  -- Setup of an older version has made no type for friends.
  tied()
  lib.role = "editor"
  tax.relation_types.friend_of, tax.relation_types.relative_of = nil, nil
  html = page()
  eq(count(html, '<option value="neighbour"') .. count(html, '<option value="aunt or uncle"'), "00", "what cannot be kept is not offered")
  truthy(html:find('<option value="parent"', 1, true), "the rest is")
  eq(select(2, post({ op = "relate", kind = "friend", person_id = home.mira, of = home.jonas })), 400, "and refused if it is sent")
  reset()
end

H.finish()
