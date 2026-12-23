-- Unit tests for the shopping list: its ops against an in-memory host. The
-- Playwright spec uses the page and the real blocks.
local H = dofile("tests/lua/harness.lua")
local fakehost = dofile("tests/lua/fakehost.lua")
H.load_plugin()
local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local S = FH.shopping

local TYPE = 900
local env = { tax = { notes = { shopping_list = TYPE } }, today = "2026-12-20", people = {}, query = {}, can_write = true }
-- `host` stays one table, over whichever is in use: the host's Lua loses what is assigned to an
-- outer local after an error.
local in_use = {}
local host = setmetatable({}, { __index = function(_, k) return in_use.host[k] end, __newindex = function(_, k, v) in_use.host[k] = v end })

local function fresh(opts)
  in_use.host = fakehost.new(opts)
  _G.mah = host.mah
end

local function run(op, args)
  local ok, result = pcall(FH.actions.OPS[op], args, env)
  if ok then return result end
  return nil, type(result) == "table" and result.user or error(result)
end

-- "milk* | eggs": the items in stored order, a star behind the ticked ones.
local function shown(id)
  local list = S.lists(env.tax, id)[1]
  local out = {}
  for _, block in ipairs(list.blocks) do
    for _, item in ipairs(block.items) do out[#out + 1] = item.label .. (item.checked and "*" or "") end
  end
  return table.concat(out, " | ")
end

local function item_id(list_id, label)
  for _, block in ipairs(S.lists(env.tax, list_id)[1].blocks) do
    for _, item in ipairs(block.items) do
      if item.label == label then return item.id end
    end
  end
end

-- Reading what was typed ---------------------------------------------------------
eq(table.concat(FH.capture.items("milk, eggs;bread,, "), "|"), "milk|eggs|bread", "commas and semicolons separate")
eq(table.concat(FH.capture.items("mac and cheese, 1,5 l milk and eggs"), "|"), "mac and cheese|1,5 l milk|eggs", "so does 'and', except within a pair")
eq(S.names({ "milk" }), "milk", "one name")
eq(S.names({ "milk", "eggs", "bread" }), "milk, eggs and bread", "three names")
eq(S.names({ "a", "b", "c", "d", "e" }), "a, b, c and 2 more", "many names are cut")

-- What is bought often rises, a one-off stays behind
eq(table.concat(S.often_after({}, { "milk", "candles", "eggs" }), " "), "milk candles eggs", "a first shop keeps its order")
eq(table.concat(S.often_after({ "a", "b", "c", "d", "e", "f" }, { "F" }), " "), "a b f c d e", "bought again: halfway to the front")
eq(table.concat(S.often_after({ "milk", "1 cauliflower", "Aptamil 2" }, { "cauliflowers", "Aptamil 1" }), "|"), "cauliflower|milk|Aptamil 2|Aptamil 1", "whatever the amount was, but not whatever the name")
eq(S.plain("1 cauliflower") .. "|" .. S.plain("2 l milk") .. "|" .. S.plain("Aptamil 2") .. "|" .. S.plain("milk (organic)"), "cauliflower|milk|Aptamil 2|milk (organic)", "the name without the amount")
do
  local often = {}
  for i = 1, S.OFTEN_KEPT + 5 do often = S.often_after(often, { "thing " .. i }) end
  eq(#often, S.OFTEN_KEPT, "the memory of the list is bounded")
end

-- Adding --------------------------------------------------------------------------
fresh()
local first = S.add(env, { "milk", " eggs  ", "Milk" })
eq(first.message, "Added milk and eggs to the shopping list.", "the message names what was added, once")
local id = first.undo.list
truthy(first.url == "/plugins/family-hub/shopping?list=" .. id, "and links to the list")
eq(host.stores.note[id].name, "Shopping", "the first add makes the list")
eq(host.stores.note[id].owner_id, nil, "which belongs to nobody in particular")
eq(shown(id), "milk | eggs", "both are on it")
eq(host.stores.note[id].description, "On this list: milk, eggs.", "the description names them, for the search")
eq(S.add(env, { "MILK" }).message, "Already on the shopping list: milk.", "an open item is not added twice")
eq(shown(id), "milk | eggs", "and the list is as it was")

run("shop_set", { list = id, item = item_id(id, "milk"), checked = true })
eq(shown(id), "milk* | eggs", "ticked")
local again = S.add(env, { "milk", "eggs", "bread" })
eq(again.message, "Added milk and bread to the shopping list. Already there: eggs.", "a ticked item is needed again")
eq(shown(id), "bread | milk | eggs", "it is un-ticked, and the new one stands on top")
run("shop_take_back", again.undo)
eq(shown(id), "milk* | eggs", "undo takes back exactly that")

do
  local long = {}
  for i = 1, S.ADD_MAX + 1 do long[i] = "thing " .. i end
  local _, err = run("shop_add", { items = long })
  truthy(err and err:find("too much at once", 1, true), "a flood is refused")
  _, err = run("shop_add", { text = " , " })
  eq(err, "Type what you need first.", "nothing typed")
  _, err = run("shop_add", { text = "milk", list = 12345 })
  eq(err, "That list is gone. Reload the page.", "a list that is gone")
  _, err = run("shop_add", { text = string.rep("ß", 121) })
  truthy(err and err:find("too long", 1, true), "a name that is too long is refused, not cut")
  eq(FH.util.ulen(string.rep("ß", 120)), 120, "characters are counted, not bytes")
end

-- Ticking says the wanted state ----------------------------------------------------
local eggs = item_id(id, "eggs")
local tick = run("shop_set", { list = id, item = eggs, checked = true })
eq(run("shop_set", { list = id, item = eggs, checked = true }).message, "In the basket: eggs.", "a second tap says the same")
eq(shown(id), "milk* | eggs*", "and changes nothing")
run("shop_set", tick.undo)
eq(shown(id), "milk* | eggs", "undo puts it back")
eq(select(2, run("shop_set", { list = id, item = eggs })), "That could not be read. Reload the page.", "no state, no change")

-- Renaming and removing
local renamed = run("shop_rename", { list = id, item = eggs, label = "12 eggs" })
eq(shown(id), "milk* | 12 eggs", "renamed")
run("shop_rename", renamed.undo)
local removed = run("shop_remove", { list = id, item = item_id(id, "milk") })
eq(shown(id), "eggs", "removed")
eq(run("shop_remove", { list = id, item = "nope" }).message, "That is off the list already.", "removing twice is fine")
run("shop_put_back", removed.undo)
run("shop_put_back", removed.undo)
eq(shown(id), "milk* | eggs", "undo puts it back in its place, with its tick, once")

-- Clearing
local cleared = run("shop_clear", { list = id })
eq(shown(id), "eggs", "the ticked things leave")
eq(S.lists(env.tax, id)[1].often[1], "milk", "and are remembered")
truthy(select(2, run("shop_clear", { list = id })):find("Nothing is ticked", 1, true), "clearing twice")
eq(run("shop_set", { list = id, item = cleared.undo.items[1].id, checked = true }).message, "That is off the list already.",
  "a late tick on a cleared item is no error")
run("shop_put_back", cleared.undo)
eq(shown(id), "milk* | eggs", "undo brings them back")
eq(#S.lists(env.tax, id)[1].often, 0, "and forgets them again")

-- Several lists ---------------------------------------------------------------------
local drug = run("shop_list_new", { name = "Drugstore" })
local drug_id = tonumber(drug.goto_url:match("list=(%d+)$"))
eq(run("shop_list_new", { name = "drugstore" }).goto_url, drug.goto_url, "the same name opens the same list")
eq(run("shop_add", { list = drug_id, text = "shampoo" }).message, "Added shampoo to the list Drugstore.", "a store's list is named")
eq(S.add(env, { "bread" }).undo.list, id, "what is captured still goes to the everyday list")
run("shop_list_away", { list = drug_id, away = true })
eq(S.lists(env.tax, drug_id)[1].archived, true, "put away")
truthy(select(2, run("shop_add", { list = drug_id, text = "soap" })):find("put away", 1, true), "nothing goes there unseen")
run("shop_list_new", { name = "Drugstore" })
eq(S.lists(env.tax, drug_id)[1].archived, false, "asking for it again brings it back")
eq(shown(drug_id), "shampoo", "with its things")
run("shop_list_away", { list = id, away = true })
eq(S.standing(S.lists(env.tax)).id, drug_id, "without another one, a store's list is the everyday one")

-- Blocks somebody else made ------------------------------------------------------------
fresh()
local own = host.mah.db.create_note({ name = "Weekly shop", note_type_id = TYPE, meta = { store = "Example Market" }, description = "By the river" })
host.mah.db.create_note_block(own.id, { type = "todos", content = { items = { { id = "a.b", label = "Leeks" }, { id = "c", label = "" } } },
  state = { checked = { "gone", "a.b" } } })
host.mah.db.create_note_block(own.id, { type = "todos", content = { items = { { id = "d", label = "Fish" } } }, state = { checked = {} } })
S.add(env, { "salt" })
eq(shown(own.id), "salt | Leeks* |  | Fish", "every to-do block counts, new things go to the first")
eq(host.stores.note[own.id].description, "By the river", "a description somebody wrote stays")
local html = S.body_html({ tax = env.tax, today = env.today, query = {}, can_write = true })
truthy(html:find('id="buy-a_46b-more"', 1, true), "an item id becomes a valid HTML id")
eq(select(2, html:gsub('role="checkbox"', "")), 3, "a blank item is not shown")

-- A write that fails leaves everything
host.fail_blocks = true
local _, err = run("shop_add", { list = own.id, text = "pepper" })
truthy(err and err:find("disk full", 1, true), "the reason is passed on")
host.fail_blocks = nil
eq(shown(own.id), "salt | Leeks* |  | Fish", "nothing was written")

-- A reader who may only read, and a host that cannot write blocks
local guest = S.body_html({ tax = env.tax, today = env.today, query = {}, can_write = false })
falsy(guest:find("data-fh-set", 1, true), "a guest gets no ticks")
falsy(guest:find("<button", 1, true) or guest:find("<form", 1, true), "and nothing to press")
truthy(guest:find("Fish", 1, true), "but the list")
host.mah.db.create_note_block, host.mah.db.update_note_block = nil, nil
local old = S.body_html({ tax = env.tax, today = env.today, query = {}, can_write = true })
truthy(old:find("read only here until mahresources is updated", 1, true), "an old host shows why")
falsy(old:find("data-fh-set", 1, true), "and offers no ticks")
eq(S.head_html({ tax = env.tax, today = env.today, query = {}, can_write = true }), "", "and no field")
truthy(S.hub_section({ tax = env.tax, today = env.today, query = {}, can_write = true }):find("Fish", 1, true), "the hub shows the list too")
_, err = run("shop_add", { text = "milk" })
truthy(err and err:find("has to be updated", 1, true), "ops refuse kindly")

-- Before anything exists
fresh()
truthy(S.hub_section({ tax = env.tax, today = env.today, query = {}, can_write = true }):find('data-fh-form="shop_add"', 1, true),
  "an empty hub offers the field")
eq(S.hub_section({ tax = { notes = {} }, query = {}, can_write = true }), nil, "without setup there is no section")

-- A pasted list goes there at once, with one Undo (the box of the hub).
fresh()
local pasted = run("capture", { text = "milk\n- eggs, bread\r\n\n3. olive oil" })
eq(pasted.message, "3 lines: 3 for shopping. All saved.", "line by line")
local pasted_list = tonumber(pasted.undo.ops[1].list)
eq(shown(pasted_list), "milk | eggs | bread | olive oil", "in one piece")
eq(#pasted.undo.ops, 1, "one Undo")
run(pasted.undo.ops[1].op, pasted.undo.ops[1])
eq(shown(pasted_list), "", "and it is empty again")

-- The same thing in another amount ----------------------------------------------------
fresh()
local list = S.add(env, { "milk", "6 eggs", "Tomato", "olive oil", "500 g flour", "milk (organic)" }).undo.list
eq(shown(list), "milk | 6 eggs | Tomato | olive oil | 500 g flour | milk (organic)", "a remark makes it another thing")
run("shop_remove", { list = list, item = item_id(list, "milk (organic)") })
local more = run("shop_add", { text = "2 l milk, eggs, tomatoes, 2 tbsp olive oil, 1 kg flour and rice" })
eq(more.message, "Added rice to the shopping list. Now 2 l milk instead of milk. "
  .. "Already there: 6 eggs, Tomato, olive oil and 500 g flour.", "the message says what became of each")
eq(shown(list), "rice | 2 l milk | 6 eggs | Tomato | olive oil | 500 g flour", "no line beside its double")
run("shop_take_back", more.undo)
eq(shown(list), "milk | 6 eggs | Tomato | olive oil | 500 g flour", "undo gives back the old amounts")
-- Two amounts by hand: the line stays, and she is asked.
local function offers(result)
  local out = {}
  for i, one in ipairs(result.offer and (result.offer.choices or { result.offer }) or {}) do out[i] = one.label end
  return table.concat(out, " | ")
end
local fewer = run("shop_add", { text = "4 eggs" })
eq(fewer.message .. " " .. offers(fewer), "Already on the shopping list: 6 eggs. Make it 10 eggs", "she is told, and offered the sum")
eq(fewer.undo, nil, "nothing has changed")
local ten = run("shop_add", fewer.offer.op)
eq(ten.message, "On the shopping list now: 10 eggs instead of 6 eggs.", "one tap")
run("shop_take_back", ten.undo)
eq(shown(list), "milk | 6 eggs | Tomato | olive oil | 500 g flour", "undo")
local larger = run("shop_add", { text = "8 eggs, bread" })
eq(larger.message .. " " .. offers(larger), "Added bread to the shopping list. Already there: 6 eggs. Make it 8 eggs | Make it 14 eggs", "a larger number follows the same rule")
run("shop_take_back", larger.undo)
run("shop_take_back", run("shop_add", larger.offer.choices[1].op).undo)
eq(run("shop_add", larger.offer.choices[1].op).message, "On the shopping list now: 8 eggs instead of 6 eggs.", "the first button is what she typed")
run("shop_rename", { list = list, item = item_id(list, "8 eggs"), label = "6 eggs" })
eq(offers(run("shop_add", { text = "1 kg flour" })), "Make it 1 kg flour | Make it 1.5 kg flour", "with units")
local two = run("shop_add", { text = "2 eggs, 100 g flour" })
eq(two.message .. " " .. offers(two), "Already on the shopping list: 6 eggs and 500 g flour. Add them up", "two at once: one button")
run("shop_take_back", run("shop_add", two.offer.op).undo)
eq(offers(run("shop_add", { text = "eggs" })), "", "no number, no question")
eq(run("shop_add", { text = "another 2 eggs" }).message, "On the shopping list now: 8 eggs instead of 6 eggs.", "'another' says it")
eq(run("shop_add", { text = "2 more eggs" }).message, "On the shopping list now: 10 eggs instead of 8 eggs.", "so does 'more'")
eq(run("shop_add", { text = "another egg" }).message, "On the shopping list now: 11 eggs instead of 10 eggs.", "one of them")
eq(run("shop_add", { text = "another milk" }).message, "On the shopping list now: 2 \195\151 milk instead of milk.", "a line without a number is one")
local once_more = run("shop_add", { text = "one more milk" })
eq(once_more.message, "On the shopping list now: 3 \195\151 milk instead of 2 \195\151 milk.", "in words, too")
run("shop_take_back", once_more.undo)
eq(run("shop_add", { text = "more tomatoes" }).message, "Already on the shopping list: Tomato.", "'more' without a number is nothing new")
eq(run("shop_add", { text = "another 2 leeks, another lime, another pack of tea" }).message, "Added 2 leeks, lime and 1 pack of tea to the shopping list.", "nor what is not there yet")
for _, name in ipairs({ "2 leeks", "lime", "1 pack of tea" }) do run("shop_remove", { list = list, item = item_id(list, name) }) end
run("shop_rename", { list = list, item = item_id(list, "2 \195\151 milk"), label = "milk" })
run("shop_rename", { list = list, item = item_id(list, "11 eggs"), label = "6 eggs" })
eq(shown(list), "milk | 6 eggs | Tomato | olive oil | 500 g flour", "as it was")
eq(run("shop_add", { text = "2 packs flour" }).message, "Added 2 packs flour to the shopping list.", "what cannot be compared gets its own line")
ten = run("shop_add", { text = "10 eggs", larger = true })
run("shop_rename", { list = list, item = item_id(list, "10 eggs"), label = "12 eggs" })
eq(select(2, run("shop_take_back", ten.undo)), "That was changed again in the meantime, so it was not undone.", "an undo leaves a later change alone")
local renaming = run("shop_rename", { list = list, item = item_id(list, "12 eggs"), label = "9 eggs" })
run("shop_rename", { list = list, item = item_id(list, "9 eggs"), label = "8 eggs" })
falsy(run("shop_rename", renaming.undo), "nor does the undo of a new name")
eq(run("shop_add", { text = "butter, 2 packs butter" }).message, "Added 2 packs butter to the shopping list.", "twice in one line")
run("shop_set", { list = list, item = item_id(list, "Tomato"), checked = true })
run("shop_add", { text = "3 tomatoes" })
truthy(shown(list):find("3 tomatoes", 1, true) and shown(list):find("Tomato*", 1, true), "what is in the basket stays as it is")
eq(table.concat({ S.add(env, { "4 carrots" }, { sum = true }).message, S.add(env, { "2 carrots" }, { sum = true }).message }, " "),
  "Added 4 carrots to the shopping list. On the shopping list now: 6 carrots instead of 4 carrots.", "with sum the amounts add up")

-- What is ticked was bought: the sum for the dinners is a line of its own.
run("shop_set", { list = list, item = item_id(list, "6 carrots"), checked = true })
S.add(env, { "6 carrots" }, { sum = true })
eq(select(2, shown(list):gsub("6 carrots", "")), 2, "six more to buy, and six in the basket")
run("shop_set", { list = list, item = item_id(list, "6 carrots"), checked = true })
run("shop_clear", { list = list })
eq(host.stores.note[list].meta:match('"often_once":"([^"]+)"'), "carrots; Tomato", "one thing all the same")

-- From a tin, from the freezer, or fresh
do
  local function key(label) return FH.amounts.read(label).key end
  for _, group in ipairs({
    { "2 tins of tomatoes", "tinned tomatoes", "canned tomatoes", "tomatoes (tinned)", "tomatoes, tinned", "tins of tomatoes", "2 cans tomatoes", "2 x 400 g tins of tomatoes", "400g tin of tomatoes", "2 tins and 400 g tomatoes" },
    { "tomatoes", "3 tomatoes", "500 g tomatoes" }, { "2 Dosen Tomaten", "Dosentomaten" }, { "Tomaten" },
    { "frozen peas", "500 g frozen peas", "peas (frozen)", "peas, frozen" }, { "peas" }, { "dried oregano", "oregano (dried)" }, { "oregano" },
    { "2 tins of chickpeas", "tinned chickpeas", "chickpeas" }, { "6 cans of beer", "beer" }, { "tin foil" },
  }) do
    for _, label in ipairs(group) do eq(key(label), key(group[1]), label .. " is " .. group[1]) end
    for _, other in ipairs({ "tomatoes", "Tomaten", "peas", "oregano", "foil" }) do
      if other ~= group[1] then truthy(key(group[1]) ~= key(other), group[1] .. " is not " .. other) end
    end
  end
  local Q = FH.amounts
  local function sum(a, b) return Q.sum(Q.read(a), Q.read(b)).label end
  eq(sum("2 tins of tomatoes", "3 tinned tomatoes"), "5 tinned tomatoes", "tins are counted as tins")
  eq(sum("2 x 400 g tins of tomatoes", "1 tin of tomatoes"), "3 tins of tomatoes", "whatever is in them")
  eq(Q.minus(Q.read("2 tins and 400 g tomatoes"), Q.read("2 tins of tomatoes")).label, "400 g tinned tomatoes", "and stay tinned without the word")
  eq(S.plain("2 tins of tomatoes") .. "|" .. S.plain("2 Dosen Tomaten") .. "|" .. S.plain("2 tins of chickpeas"), "tinned tomatoes|Dosentomaten|chickpeas", "what they are called when they are bought again")
  local both = FH.week.combine({ { name = "Soup", items = { "2 tins of tomatoes" } }, { name = "Salad", items = { "2 tomatoes" } }, { name = "Stew", items = { "1 tinned tomato" } } })
  eq(#both .. ": " .. both[1].text .. ", " .. both[2].text, "2: 3 tins of tomatoes, 2 tomatoes", "a line each in the week, too")
end
fresh()
list = S.add(env, { "2 tins of tomatoes", "frozen peas" }).undo.list
eq(run("shop_add", { text = "tomatoes, peas" }).message, "Added tomatoes and peas to the shopping list.", "the fresh ones are not swallowed")
eq(run("shop_add", { text = "tinned tomatoes" }).message, "Already on the shopping list: 2 tins of tomatoes.", "the tinned ones are there")
eq(offers(run("shop_add", { text = "3 tins of tomatoes" })), "Make it 3 tins of tomatoes | Make it 5 tins of tomatoes", "with their amount")
do
  local open = {}
  for i, item in ipairs(S.lists(env.tax, list)[1].open) do open[i] = item.label end
  eq(table.concat(open, " | "), "tomatoes | peas | 2 tins of tomatoes | frozen peas", "and each stands on its own shelf")
end

-- The amount behind the name
fresh()
list = S.add(env, { "butter", "potatoes" }).undo.list
eq(run("shop_add", { text = "Butter 500g, potatoes 3 kg" }).message,
  "On the shopping list now: Butter 500g instead of butter and potatoes 3 kg instead of potatoes.", "is the same thing")
eq(shown(list), "Butter 500g | potatoes 3 kg", "on one line")
run("shop_rename", { list = list, item = item_id(list, "potatoes 3 kg"), label = "3 kg potatoes" })

-- A new name that is on the list already
run("shop_add", { text = "spuds 1 kg, onions" })
local merged = run("shop_rename", { list = list, item = item_id(list, "spuds 1 kg"), label = "potatoes 1 kg" })
eq(merged.message, "That is one line with 3 kg potatoes now: 4 kg potatoes.", "two lines become one")
eq(shown(list), "onions | Butter 500g | 4 kg potatoes", "with both amounts")
run("shop_take_back", merged.undo)
eq(shown(list), "spuds 1 kg | onions | Butter 500g | 3 kg potatoes", "undo gives back both")
run("shop_rename", { list = list, item = item_id(list, "spuds 1 kg"), label = "2 bags potatoes" })
eq(shown(list), "2 bags potatoes | onions | Butter 500g | 3 kg potatoes", "amounts that cannot be added keep a line each")
run("shop_rename", { list = list, item = item_id(list, "onions"), label = "3 Onions" })
eq(shown(list), "2 bags potatoes | 3 Onions | Butter 500g | 3 kg potatoes", "a line is not merged with itself")

-- The shelves -------------------------------------------------------------------------
for label, want in pairs({
  ["2 apples"] = 1, ["500 g Kartoffeln"] = 1, ["green beans"] = 1, ["1 red pepper"] = 1, ["2 cloves garlic"] = 1, ["Zwiebeln"] = 1, ["1 cauliflower"] = 1, ["peppers"] = 1,
  ["wholemeal bread"] = 2, ["Vollkornbrot"] = 2, ["6 rolls"] = 2, ["kitchen rolls"] = 7, ["\195\132pfel"] = 1, ["Tomatenmark"] = 4, ["bread rolls"] = 2, ["Br\195\182tchen"] = 2, ["2 l milk"] = 3, ["Butter 500g"] = 3, ["minced beef"] = 3, ["chicken breast"] = 3,
  ["K\195\164se"] = 3, ["10 Eier"] = 3, ["500 g pasta"] = 4, ["2 tins tomatoes"] = 4, ["2 Dosen Tomaten"] = 4, ["400 ml coconut milk"] = 4, ["peanut butter"] = 4, ["black pepper"] = 4,
  ["250 g red lentils"] = 4, ["Oliven\195\182l"] = 4, ["frozen peas"] = 5, ["ice cream"] = 5, ["fish fingers"] = 5, ["TK Spinat"] = 5, ["Apfelsaft"] = 6, ["orange juice"] = 6, ["Mineralwasser"] = 6,
  ["toilet paper"] = 7, ["Toilettenpapier"] = 7, ["nappies size 4"] = 7, ["cat food"] = 7, ["shampoo"] = 7, ["washing-up liquid"] = 7,
}) do eq(FH.shelves.of(label), want, "the shelf of " .. label) end
eq(FH.shelves.of("Aptamil 2"), nil, "a word that says nothing")
local function walk(keys, way)
  local places, at = FH.shelves.places(keys, way), {}
  for i, key in ipairs(keys) do at[key] = i end
  table.sort(keys, function(a, b)
    local p, q = places[a], places[b]
    if p[1] ~= q[1] then return p[1] < q[1] end
    if p[2] ~= q[2] then return p[2] < q[2] end
    return at[a] < at[b]
  end)
  return table.concat(keys, " ")
end
eq(walk({ "shampoo", "pasta", "milk", "bread", "apple", "onion" }, {}), "apple onion bread milk pasta shampoo", "before the first shop, as most shops stand")
eq(walk({ "leek", "yoghurt", "bread", "carrot", "apple", "milk", "butter", "gizmo" }, { "bread", "milk", "butter", "carrot", "apple" }), "bread milk yoghurt butter gizmo carrot leek apple",
  "each new thing among its own, where this household finds them")
eq(walk({ "pasta", "apple", "shampoo" }, { "milk" }), "apple pasta shampoo", "or next to the nearest shelf")
eq(walk({ "candles", "salt", "milk" }, { "salt", "milk" }), "salt milk candles", "and household things at the end, though the salt came first")

-- The way through the shop -------------------------------------------------------------
local function way(before, ticked) return table.concat(S.way_after(before, ticked), " ") end
eq(way({}, { "a", "b", "c" }), "a b c", "the first trip")
eq(way({ "a", "b", "c", "d" }, { "c", "a" }), "c b a d", "the things of a trip change places among themselves")
eq(way({ "a", "b", "c" }, { "a", "x", "c", "y" }), "a x b c y", "a new thing comes behind the one ticked before it")
eq(way({ "a", "b" }, { "x", "b" }), "a x b", "or before the first one that is known")
eq(way({ "a", "b" }, { "x", "x", "" }), "a b x", "or at the end")
fresh()
list = S.add(env, { "milk", "bread", "apples", "rice", "juice", "soap" }).undo.list
local function shop_in(...)
  for _, name in ipairs({ ... }) do run("shop_set", { list = list, item = item_id(list, name), checked = true }) end
  return run("shop_clear", { list = list })
end
local function order() return S.lists(env.tax, list)[1].meta.shop_order end
local done = shop_in("apples", "bread", "milk", "soap", "juice", "rice")
eq(order(), "apple; bread; milk; soap; juice; rice", "the order of the ticks is kept on the note")
S.add(env, { "2 l milk", "apples", "candles" })
local function open_names()
  local out = {}
  for i, item in ipairs(S.lists(env.tax, list)[1].open) do out[i] = item.label end
  return table.concat(out, " | ")
end
eq(open_names(), "apples | 2 l milk | candles", "next time the list stands in that order, and what is new behind it, on its shelf")
run("shop_put_back", done.undo)
eq(order(), nil, "undo forgets it again")

-- One odd trip teaches nothing, and the usual order is one tap away.
fresh()
local twenty = { "apples", "bread", "milk", "rice", "peas", "juice", "soap", "eggs", "salt", "leeks", "candles", "butter", "honey", "tea" }
list = S.add(env, twenty).undo.list
local usual = open_names()
shop_in("candles", "milk", "apples")
eq(order(), nil, "three ticks of many")
S.add(env, { "candles", "milk", "apples" })
shop_in("candles", "soap", "milk", "apples", "tea", "rice")
eq(order(), nil, "six are many, and still not half of it")
S.add(env, { "candles", "soap", "milk", "apples", "tea", "rice" })
eq(open_names():gsub(" | ", "") ~= "", true, "the list is whole again")
local function head(q) return S.body_html({ tax = env.tax, today = env.today, query = q or {}, can_write = true }) end
local function aisles(page_html)
  local out = {}
  for name in page_html:gmatch('<h3 class="fh%-aisle"[^>]*>([^<]+)</h3>') do out[#out + 1] = name end
  return table.concat(out, "|")
end
eq(aisles(head()), "Fruit and vegetables|Bread|Fridge|Dry goods, tins and the rest|Drinks|Household", "fourteen things: the names of the aisles")
eq(select(2, head():gsub('<ul class="fh%-buys"', "")), 6, "with a list below each")
for _, name in ipairs({ "candles", "soap" }) do run("shop_set", { list = list, item = item_id(list, name), checked = true }) end
eq(aisles(head()), "Fruit and vegetables|Bread|Fridge|Dry goods, tins and the rest|Drinks", "they stay while the basket fills")
shop_in("milk", "apples", "tea", "rice", "bread", "honey")
truthy(order():find("candle; soap; milk", 1, true), "more than half of a list is the way through the shop")
S.add(env, twenty)
local own_way = open_names()
truthy(own_way ~= usual, "that counts")
truthy(head():find("In the order you go through the shop</h3>", 1, true) and head():find(">Usual order</button>", 1, true), "it is said, with the way back")
eq(aisles(head()), "", "without the names of the aisles")
local back = run("shop_order", { list = list, to = S.USUAL })
eq(back.message, "Now in the usual order of a shop.", "one tap")
truthy(open_names():find("^apples | "), "vegetables first")
truthy(aisles(head()):find("Bread", 1, true) and not head():find(">Usual order<", 1, true), "with the aisles")
shop_in("candles", "soap", "milk", "apples", "tea", "rice", "bread")
eq(order(), "usual", "the next trip does not turn it round again")
truthy(head():find(">Learn the order I tick in</button>", 1, true), "until she wants it")
run("shop_order", back.undo)
truthy(order():find("candle; soap; milk", 1, true), "undo has the learned one again")
eq(select(2, run("shop_order", back.undo)), "The order was changed again in the meantime, so it was not undone.", "but not over a later change")
S.add(env, twenty)
local trip = shop_in("tea", "rice", "bread", "candles", "soap", "milk", "apples")
run("shop_order", { list = list, to = S.USUAL })
run("shop_put_back", trip.undo)
eq(order(), "usual", "nor does the undo of a trip")

-- Which list a line names --------------------------------------------------------------
do
  local lists = { { name = "Shopping", store = "" }, { name = "Drugstore", store = "" }, { name = "Weekly shop", store = "Example Market" }, { name = "Market", store = "" } }
  local function named(text)
    local found, rest = S.find_list(text, lists)
    return (found and found.name or "-") .. ": " .. rest
  end
  eq(named("drugstore: shampoo, soap"), "Drugstore: shampoo, soap", "in front")
  eq(named("Buy Shampoo at the DRUGSTORE."), "Drugstore: Buy Shampoo", "behind")
  eq(named("shampoo from the drugstore"), "Drugstore: shampoo", "from it")
  eq(named("leeks from example market"), "Weekly shop: leeks", "the name of the store, and the longest name")
  eq(named("leeks at the market"), "Market: leeks", "a shorter one when only that is said")
  for _, text in ipairs({ "drugstore shampoo", "drug: shampoo", "drugstores: shampoo", "call the drugstore", "meet Jonas at the drugstore cafe", "at the drugstore", "drugstore:", "" }) do
    eq(named(text), "-: " .. text, "no list in: " .. text)
  end
end

-- To another list -----------------------------------------------------------------------
fresh()
list = S.add(env, { "milk", "shampoo", "soap" }).undo.list
drug_id = tonumber(run("shop_list_new", { name = "Drugstore" }).goto_url:match("list=(%d+)$"))
run("shop_add", { list = drug_id, text = "2 soaps" })
local move = run("shop_move", { list = list, item = item_id(list, "shampoo"), to = drug_id })
eq(move.message, "shampoo moved to Drugstore.", "moved")
eq(shown(list) .. " / " .. shown(drug_id), "milk | soap / shampoo | 2 soaps", "from the one to the other")
run("undo_all", move.undo)
eq(shown(list) .. " / " .. shown(drug_id), "milk | shampoo | soap / 2 soaps", "and back to its place")
move = run("shop_move", { list = list, item = item_id(list, "soap"), to = drug_id })
eq(shown(drug_id), "2 soaps", "one line for one thing")
run("undo_all", move.undo)
eq(shown(list) .. " / " .. shown(drug_id), "milk | shampoo | soap / 2 soaps", "and back")
html = S.body_html({ tax = env.tax, today = env.today, query = {}, can_write = true })
truthy(html:find("Move to Drugstore", 1, true), "the menu offers it")
run("shop_list_away", { list = drug_id, away = true })
falsy(S.body_html({ tax = env.tax, today = env.today, query = {}, can_write = true }):find("Move to", 1, true), "but no list that is put away")
eq(select(2, run("shop_move", { list = list, item = item_id(list, "soap"), to = drug_id })), "That list is put away. Reload the page.", "nor does the op")

-- The same thing on two lists
fresh()
list = S.add(env, { "milk" }).undo.list
drug_id = tonumber(run("shop_list_new", { name = "Drugstore" }).goto_url:match("list=(%d+)$"))
run("shop_add", { list = drug_id, text = "2 packs butter, soap" })
local double = run("shop_add", { text = "butter" })
eq(double.message .. " " .. double.offer.label, "Added butter to the shopping list. On Drugstore as well: 2 packs butter. Only on Shopping", "is said")
local gathered = run("shop_gather", double.offer.op)
eq(gathered.message, "Only on Shopping now: 2 packs butter.", "one tap")
eq(shown(list) .. " / " .. shown(drug_id), "2 packs butter | milk / soap", "the larger amount stays")
run("undo_all", gathered.undo)
eq(shown(list) .. " / " .. shown(drug_id), "butter | milk / 2 packs butter | soap", "undo")
run("shop_set", { list = drug_id, item = item_id(drug_id, "2 packs butter"), checked = true })
eq(run("shop_add", { text = "butter" }).offer, nil, "what is in the basket there is no double")
falsy(run("shop_gather", double.offer.op), "nor is it taken off")

-- A bare number behind a name
fresh()
list = S.add(env, { "2 eggs" }).undo.list
eq(offers(run("shop_add", { text = "eggs 6" })), "Make it 6 eggs | Make it 8 eggs", "is an amount")
run("shop_add", { text = "Aptamil 2" })
local milk_powder = item_id(list, "Aptamil 2")
run("shop_set", { list = list, item = milk_powder, checked = true })
run("shop_clear", { list = list })
run("shop_add", { text = "Aptamil 1" })
eq(run("shop_add", { text = "Aptamil 2" }).message, "Added Aptamil 2 to the shopping list.", "but not in a name that is known")
eq(run("shop_add", { text = "aptamil 2" }).message, "Already on the shopping list: Aptamil 2.", "which is there once")

-- Words of habit
eq(run("shop_add", { text = "buy bread, Get 2 lemons and we need tea" }).message, "Added bread, 2 lemons and tea to the shopping list.", "'buy' is not part of the thing")
eq(run("shop_add", { text = "buyer's guide" }).message, "Added buyer's guide to the shopping list.", "but a word that begins like it is")

-- One line that is too long does not keep the others from the list.
do
  local r = run("shop_add", { text = "rye flakes, " .. ("very "):rep(30) .. "long story" })
  truthy(r.message:find("Added rye flakes", 1, true) and r.message:find("Too long for the list", 1, true), "said, and the other is there")
  eq(FH.amounts.for_shop("2 large onions, chopped") .. "|" .. FH.amounts.for_shop("yoghurt, plain"), "2 large onions|yoghurt, plain", "bought whole")
  eq(table.concat(FH.week.things("Potato and leek gratin of my grandmother with extra cheese and crumbs"), "|"), "Potato and leek gratin of my grandmother with extra cheese and crumbs", "one dish")
  eq(table.concat(FH.week.things("Sausages with bread and salad"), "|"), "Sausages|bread|salad", "three things")
end

-- "Bought milk", and milk is on the list.
do
  fresh()
  local other = run("shop_add", { text = "milk, 6 eggs, bread" }).undo.list
  local function ask(text) return FH.asks.preview({ kind = "todo", title = text }, { text = text }, env) end
  local seen = ask("bought milk")
  eq(seen.text .. " " .. seen.choices[1].label, "It is on the shopping list. Tick off milk", "offered")
  local r = run("shop_tick", seen.choices[1].op)
  eq(r.message .. " " .. shown(other), "In the basket: milk. milk* | 6 eggs | bread", "ticked")
  run("shop_tick", r.undo)
  eq(shown(other), "milk | 6 eggs | bread", "and back")
  eq(ask("got the eggs and bread").choices[1].label, "Tick off 6 eggs and bread", "several")
  run("shop_tick", ask("picked up bread and eggs").choices[1].op)
  eq(shown(other), "milk | 6 eggs* | bread*", "in one go")
  eq(ask("bought bread"), nil, "what is ticked is ticked")
  eq(ask("bought a car"), nil, "and what is not there is not offered")
end

-- What the plural says: "2 peppers" are no spice, and one zucchini is one of several.
do
  local L = FH.shelves
  eq(L.places({ "pepper" }, {}, { "2 peppers" }).pepper[2] .. L.places({ "pepper" }, {}, { "pepper" }).pepper[2], "14", "with the vegetables, or with the spices")
  eq(FH.amounts.read("3 zucchinis").key, FH.amounts.read("zucchini").key, "one line")
end

H.finish()