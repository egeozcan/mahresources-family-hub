-- "From recipes" on the Shopping page (src/65-from-recipes.lua): the recipes to tick, what they need in one list, and that
-- list on the shopping list in one go. A planned dinner is counted as the Week page counts it.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local K = dofile("tests/lua/kitchen.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local W, S, N, F = FH.week, FH.shopping, FH.readings, FH.from_recipes
local host = K.host

local function id_of(name) return K.named(name).id end
local function page(query) return F.html(K.env(query)) end
-- The rows of the list: "[x] 3 onions (for Vegetable curry)".
local function rows(html)
  local out = {}
  for box, inside in html:gmatch('(<input type="checkbox" id="need%-[^>]*>)(.-)</label>') do
    out[#out + 1] = (box:find(" checked", 1, true) and "[x] " or "[ ] ") .. K.words(inside)
  end
  return table.concat(out, "\n")
end
local function picks_of(html)
  local out = {}
  for box, inside in html:gmatch('(<input type="checkbox" id="pick%-[^>]*>)(.-)</label>') do
    out[#out + 1] = (box:find(" checked", 1, true) and "[x] " or "[ ] ") .. K.words(inside)
  end
  return table.concat(out, "\n")
end
-- Presses the button of the page as it is, with these rows unticked or ticked as well.
local function press(query, change)
  local html, args = page(query), { needs = query.needs, got = query.got, keys = {}, shown = {}, write = {} }
  change = change or {}
  for box in html:gmatch('<input type="checkbox" id="need%-[^>]*>') do
    local key = box:match('value="([^"]*)"')
    local on = box:find(" checked", 1, true) ~= nil
    if change[key] ~= nil then on = change[key] end
    if on then table.insert(args.keys, key) end
  end
  for key in html:gmatch('name="shown%[%]" value="([^"]*)"') do table.insert(args.shown, key) end
  for box in html:gmatch('<input type="checkbox" id="write%-[^>]*>') do
    local id = box:match('value="([^"]*)"')
    local on = box:find(" checked", 1, true) ~= nil
    if change["write " .. id] ~= nil then on = change["write " .. id] end
    if on then table.insert(args.write, id) end
  end
  return K.run("recipes_shop", args)
end
local function dinners(week, given)
  local args = { week = week }
  for day, dish in pairs(given) do args[day] = dish end
  return assert(K.run("dinners", args))
end

-- ---------------------------------------------------------------------------
-- The address
-- ---------------------------------------------------------------------------
do
  local picks = F.read("2026-12-24.12x4.15.12.nonsense.2026-99-99.7x0")
  eq(table.concat(picks.days, ","), "2026-12-24", "a day")
  eq(#picks.others .. " " .. picks.others[1].id .. " " .. picks.others[1].eat .. " " .. tostring(picks.others[2].eat), "3 12 4 nil", "recipes, each once, with for how many")
  eq(F.text(picks), "2026-12-24.12x4.15.7", "and back")
  local ids = {}
  for i = 1, 22 do ids[i] = i end
  eq(F.text(F.read(table.concat(ids, "."))), table.concat(ids, ".", 1, 20), "twenty at most")
  eq(F.url(F.read("12"), 'a.b"><script>'), "/plugins/family-hub/shopping?needs=12&got=a.b.script#recipe-needs", "nothing of a stranger's address gets into a link")
end

-- ---------------------------------------------------------------------------
-- The recipes to tick
-- ---------------------------------------------------------------------------
do
  K.start({ ["Vegetable curry"] = "2 carrots\n1 onion", ["Lentil soup"] = { text = "## Ingredients\n\n- 300 g lentils\n- 1 onion", meta = { servings = 4 } },
    Goulash = "", ["Apple pie"] = "4 apples", Risotto = "300 g rice" })
  local head = S.head_html(K.env())
  truthy(head:find('href="/plugins/family-hub/shopping?from=recipes#from-recipes">From recipes</a>', 1, true), "the way there stands below the field")
  eq(page({}), "", "the page as ever has nothing of it")
  eq(F.html((function() local env = K.env({ from = "recipes" }); env.can_write = false; return env end)()), "", "nor has it for somebody who only reads")

  dinners("2026-12-07", { friday = "Risotto" })
  dinners("2026-12-14", { monday = "Lentil soup" })
  dinners(K.THIS, { thursday = "Vegetable curry", friday = "Pizza" })
  dinners(K.NEXT, { monday = "Goulash" })
  local html = page({ from = "recipes" })
  eq(picks_of(html), "[ ] Vegetable curry Thu 24 Dec\n[ ] Goulash Mon 28 Dec · no ingredients yet\n"
    .. "[ ] Lentil soup had Mon 14 Dec\n[ ] Risotto had Fri 11 Dec · does not say for how many\n[ ] Apple pie does not say for how many", "first what is planned, then what was cooked last")
  truthy(html:find('name="eat_' .. id_of("Lentil soup") .. '" value="4"', 1, true), "for as many as are at home")
  falsy(html:find('name="eat_' .. id_of("Risotto") .. '"', 1, true), "and as it is written where the recipe does not say")
  truthy(html:find('data-fh-find="', 1, true) == nil, "five need no search")
  truthy(html:find(">Show what they need</button>", 1, true), "")

  local answer = K.run("recipes_need", { picks = { "2026-12-24", tostring(id_of("Lentil soup")), tostring(id_of("Risotto")) }, ["eat_" .. id_of("Lentil soup")] = "6", ["eat_" .. id_of("Goulash")] = "4" })
  local chosen = "2026-12-24." .. id_of("Lentil soup") .. "x6." .. id_of("Risotto")
  eq(answer.goto_url, "/plugins/family-hub/shopping?needs=" .. chosen .. "#recipe-needs", "the choice stands in the address")
  eq(select(2, K.run("recipes_need", {})), "Tick a recipe first.", "")
  local many = {}
  for i = 1, 21 do many[i] = tostring(i) end
  eq(select(2, K.run("recipes_need", { picks = many })), "Twenty recipes at most in one go.", "")

  html = page({ needs = chosen })
  truthy(html:find('href="/plugins/family-hub/shopping?from=recipes&amp;picked=' .. chosen .. '#from-recipes">Choose others</a>', 1, true), "the way back")
  html = page({ from = "recipes", picked = chosen })
  truthy(picks_of(html):find("[x] Vegetable curry", 1, true) and picks_of(html):find("[x] Lentil soup", 1, true) and picks_of(html):find("[ ] Apple pie", 1, true), "has her ticks")
  truthy(html:find('name="eat_' .. id_of("Lentil soup") .. '" value="6"', 1, true) and html:find(">Show what the 3 need</button>", 1, true), "and her numbers")

  K.start()
  truthy(page({ from = "recipes" }):find("There is no recipe yet.", 1, true), "")
end

-- ---------------------------------------------------------------------------
-- What several recipes need, none of them planned
-- ---------------------------------------------------------------------------
do
  K.start({ ["Lentil soup"] = { text = "## Ingredients\n\n- 300 g lentils\n- 2 onions\n- salt\n- 100 g peanuts", meta = { servings = 4 } }, Goulash = "3 onions\n500 g beef" })
  K.run("shop_add", { text = "2 onions, milk" })
  local needs = id_of("Lentil soup") .. "x6." .. id_of("Goulash") .. "x6"
  local html = page({ needs = needs })
  truthy(K.words(html):find("Lentil soup for 6 Goulash as it is written", 1, true), K.words(html))
  truthy(html:find("Goulash does not say for how many it is, so the amounts stay as written.", 1, true), "")
  eq(rows(html), "[x] 450 g lentils for Lentil soup\n[x] 6 onions for Lentil soup and Goulash, besides the 2 on the list\n[x] 150 g peanuts for Lentil soup Allergy, Peanuts: Theo\n[x] 500 g beef for Goulash\n[ ] salt usually at home, for Lentil soup",
    "added up for as many as she said; what is on the list is told and not taken for covered")
  truthy(html:find(">Put 4 things on the list</button>", 1, true) and html:find("1 already on the list or at home", 1, true), "")
  truthy(html:find("no mark is no guarantee", 1, true), "")

  local r = press({ needs = needs }, { beef = false })
  eq(K.list(), "8 onions | milk | 450 g lentils | 150 g peanuts", "one line for each")
  truthy(r.message:find("Left out this time: beef.", 1, true), r.message)
  eq(r.offer.label, "Usually at home", "")
  assert(K.take(r.undo))
  eq(K.list(), "2 onions | milk", "one undo for all of it")

  press({ needs = needs }, { salt = true, lentil = false, onion = false, beef = false, peanut = false })
  eq(K.list(), "2 onions | milk | salt", "what is at home comes along when she ticks it")
  eq(select(2, press({ needs = needs }, { lentil = false, onion = false, beef = false, peanut = false })), "Nothing is ticked, so nothing was added.", "")
  eq(select(2, K.run("recipes_shop", { needs = "99999", keys = { "onion" } })), "These are not planned any more, or the recipes are gone. Reload the page.", "")
end

-- ---------------------------------------------------------------------------
-- A planned dinner is the plan's, and not counted twice
-- ---------------------------------------------------------------------------
do
  K.start({ ["Vegetable curry"] = "2 onions\n400 ml coconut milk", ["Lentil soup"] = "3 onions\n300 g lentils", ["Onion tart"] = "4 onions" })
  dinners(K.THIS, { thursday = "Vegetable curry" })
  dinners(K.NEXT, { tuesday = "Onion tart" })
  local soup = id_of("Lentil soup")
  local all = "2026-12-24.2026-12-29." .. soup
  eq(rows(page({ needs = all })), "[x] 9 onions for Vegetable curry, Onion tart and Lentil soup\n[x] 400 ml coconut milk for Vegetable curry\n[x] 300 g lentils for Lentil soup", "two weeks and one beside them")
  press({ needs = all })
  eq(K.list(), "9 onions | 400 ml coconut milk | 300 g lentils", "")
  eq(K.plan(K.THIS).meta.on_list, "400 ml coconut milk; 2 onions", "the plan of each week has its part")
  eq(K.plan(K.NEXT).meta.on_list, "4 onions", "")

  local again = rows(page({ needs = all }))
  eq(again, "[x] 3 onions for Vegetable curry, Onion tart and Lentil soup, besides the 9 on the list for Vegetable curry (Thu 24 Dec)\n[x] 300 g lentils for Lentil soup, besides the 300 g on the list\n[ ] 400 ml coconut milk already on the list, for Vegetable curry",
    "for the plan nothing is missing any more, for the other one only she knows")

  -- The dinner is dropped: its part can go again, and that of the others stays.
  dinners(K.THIS, { thursday = "" })
  local left = W.leftover(W.food_shown(K.env(), K.THIS))
  eq(#left .. " " .. left[1].key .. " " .. left[2].key, "2 onion coconut milk", "the page asks about both")
  assert(K.run("week_take_off", { week = K.THIS, keys = { "onion", "coconut milk" } }))
  eq(K.list(), "7 onions | 300 g lentils", "")

  K.start({ ["Vegetable curry"] = "2 onions\n400 ml coconut milk", ["Lentil soup"] = "3 onions\n300 g lentils", ["Onion tart"] = "4 onions" })
  dinners(K.THIS, { thursday = "Vegetable curry" })
  local r = press({ needs = "2026-12-24." .. soup })
  eq(#r.undo.ops, 2, "the list and the plan")
  assert(K.take(r.undo))
  eq(K.list() .. "/" .. tostring(K.plan(K.THIS).meta.on_list), "/nil", "one undo takes both back")
end

-- Half of it is on the list, and nothing is missing at all.
do
  K.start({ ["Vegetable curry"] = "4 onions\n400 ml coconut milk", ["Lentil soup"] = "3 onions" })
  dinners(K.THIS, { thursday = "Vegetable curry" })
  K.run("shop_add", { text = "1 onion" })
  local curry, both = "2026-12-24", "2026-12-24." .. id_of("Lentil soup")
  eq(rows(page({ needs = curry })), "[x] 3 onions for Vegetable curry, besides the 1 on the list\n[x] 400 ml coconut milk for Vegetable curry", "what is there counts for the plan, as on the Week page")
  eq(rows(page({ needs = both })), "[x] 6 onions for Vegetable curry and Lentil soup, besides the 1 on the list\n[x] 400 ml coconut milk for Vegetable curry", "")
  press({ needs = curry })
  eq(K.list(), "4 onions | 400 ml coconut milk", "")
  local html = page({ needs = curry })
  eq(rows(html), "[ ] 4 onions already on the list, for Vegetable curry\n[ ] 400 ml coconut milk already on the list, for Vegetable curry", "")
  truthy(html:find("Nothing is missing. Tick what you need once more.", 1, true) and html:find(">Put them on the list</button>", 1, true), "")
  local _, why = press({ needs = curry })
  eq(why, "Nothing is ticked, so nothing was added.", "")
  press({ needs = both })
  eq(K.list(), "7 onions | 400 ml coconut milk", "of a planned one that lacks nothing nothing is added, and it is no error")

  local r = press({ needs = curry }, { onion = true })
  eq(K.list(), "11 onions | 400 ml coconut milk", "once more, when she asks for it: " .. r.message)

  -- What she has at home is noted for that week.
  K.start({ ["Vegetable curry"] = "4 onions\n400 ml coconut milk" })
  dinners(K.THIS, { thursday = "Vegetable curry" })
  r = press({ needs = curry }, { onion = false })
  eq(K.plan(K.THIS).meta.left_out .. "/" .. K.list(), "4 onions/400 ml coconut milk", "")
  truthy(r.message:find("Left out this time: onions.", 1, true), r.message)
  eq(rows(page({ needs = curry })), "[ ] 4 onions left out, for Vegetable curry\n[ ] 400 ml coconut milk already on the list, for Vegetable curry", "and it is not asked about again")
  press({ needs = curry }, { onion = true })
  eq(tostring(K.plan(K.THIS).meta.left_out) .. "/" .. K.list(), "nil/4 onions | 400 ml coconut milk", "until she ticks it after all")
end

-- The day in the address has no dinner any more.
do
  K.start({ ["Vegetable curry"] = "4 onions" })
  local html = page({ needs = "2026-12-24" })
  truthy(html:find("These are not planned any more", 1, true) and html:find("Choose others", 1, true), "")
  dinners(K.THIS, { monday = "Vegetable curry" })
  truthy(page({ needs = "2026-12-21" }):find("These are not planned any more", 1, true), "nor does a day gone by count")
end

-- ---------------------------------------------------------------------------
-- Those without ingredients
-- ---------------------------------------------------------------------------
local function found(entries, missed)
  for i, e in ipairs(entries) do e.n = i end
  return N.create(K.env(), { kind = "ingredients", entries = entries, missed = missed }).id
end
do
  K.start({ ["Lentil soup"] = "3 onions", Goulash = "", Stew = "", ["Fish pie"] = "" })
  K.run("recipe_add", { name = "Plum cake", link = "https://example.org/plum-cake" })
  local photo = K.file("image/jpeg", id_of("Goulash"))
  K.file("application/pdf", id_of("Fish pie"))
  local goulash, stew = id_of("Goulash"), id_of("Stew")
  local needs = id_of("Lentil soup") .. "." .. goulash .. "x4." .. stew .. "x6." .. id_of("Fish pie") .. "x4." .. id_of("Plum cake") .. "x4"
  local html = page({ needs = needs })
  truthy(K.words(html):find("4 have no ingredients yet: Goulash (a photo) Add them , Goulash Stew Add them , Stew Fish pie (a PDF) Add them , Fish pie Plum cake (a link) Read it from its link , Plum cake Add them , Plum cake Read or suggest their ingredients with AI", 1, true), K.words(html))
  local ask = mah.json.decode((html:match('data%-fh%-need%-read="([^"]*)"'):gsub("&quot;", '"')))
  eq(table.concat(ask.recipes, ",") .. "/" .. table.concat(ask.eat, ",") .. "/" .. table.concat(ask.resources, ","), goulash .. "," .. stew .. "," .. id_of("Plum cake") .. "/4,6,4/" .. photo, "the PDF is for the page of its recipe")
  truthy(html:find("change=" .. goulash .. "&amp;needs=" .. needs .. "#recipe-" .. goulash .. "-text", 1, true), "Add them leads to its page")
  local change = W.body(K.env({ change = tostring(goulash), needs = needs, got = "abc" }))
  truthy(change:find('href="/plugins/family-hub/shopping?needs=' .. needs .. '&amp;got=abc#recipe-needs">Back to the shopping list</a>', 1, true), "and from there back")
  truthy(change:find('name="needs" value="' .. needs .. '" data-fh-keep', 1, true), "")
  local saved = K.run("recipe_change", { id = goulash, ingredients = "500 g beef", needs = needs, got = "abc" })
  eq(K.take(saved.offer.op).goto_url, "/plugins/family-hub/shopping?needs=" .. needs .. "&got=abc#recipe-needs", "also from the message that it is saved")
  assert(K.take(saved.undo))

  host.agent.status = { available = true, images = false, pdf = false }
  html = page({ needs = needs })
  ask = mah.json.decode((html:match('data%-fh%-need%-read="([^"]*)"'):gsub("&quot;", '"')))
  eq(table.concat(ask.recipes, ","), stew .. "," .. id_of("Plum cake"), "a model that reads no photos is not asked to make up what is on one")
  host.agent.status = { available = false, reason = "off" }
  html = page({ needs = needs })
  falsy(html:find("AI", 1, true), "without an AI the word is not there")
  truthy(html:find("Read it from its link", 1, true) and html:find("Add them", 1, true), "and the rest is")
  mah.http = nil
  falsy(page({ needs = needs }):find("Read it from its link", 1, true), "")
end

-- What was found comes into the same list, and into the recipes.
do
  K.start({ ["Lentil soup"] = "3 onions", Goulash = { text = "From Helga." }, Stew = "" })
  K.file("image/jpeg", id_of("Goulash"))
  local goulash, stew = id_of("Goulash"), id_of("Stew")
  local got = found({ { recipe_id = goulash, title = "Goulash", eat = 4, from = "photo", lines = { "500 g beef", "2 onions" }, servings = 4 },
    { recipe_id = stew, title = "Stew", eat = 3, from = "suggested", lines = { "300 g peanuts", "1 carrot" }, servings = 3 } }, { "Old book" })
  local needs = id_of("Lentil soup") .. "." .. goulash .. "x8." .. stew .. "x3"
  local query = { needs = needs, got = got }
  local html = page(query)
  eq(rows(html), "[x] 7 onions read from its photo by AI for Lentil soup and Goulash\n[x] 1 kg beef read from its photo by AI for Goulash\n[ ] 300 g peanuts suggested by AI for Stew Allergy, Peanuts: Theo\n[x] 1 carrot suggested by AI for Stew",
    "with its mark, for as many as she said, and what Theo must not eat is hers to tick")
  truthy(html:find('id="write-' .. goulash .. '" name="write[]" value="' .. goulash .. '" checked', 1, true) and html:find('id="write-' .. stew .. '" name="write[]" value="' .. stew .. '">', 1, true), "what was read is written into the recipe, what was suggested is not")
  truthy(html:find("Suggested by an AI, not tried yet", 1, true) and html:find("<p>Read there, for 4: 500 g beef, 2 onions.</p>", 1, true), "to compare with the photo it stands there as it was read")
  falsy(html:find("no ingredients yet", 1, true) or html:find("Not read this time", 1, true), "nothing is left to be read")

  local r = press(query)
  eq(K.list(), "7 onions | 1 carrot | 1 kg beef", "without the peanuts")
  truthy(r.message:find("Written into the recipe: Goulash.", 1, true), r.message)
  eq(K.named("Goulash").description, "## Ingredients\n\n- 500 g beef\n- 2 onions\n\n## How to make it\n\nFrom Helga.", "as it was read, and not as it was multiplied")
  eq(W.servings(K.named("Goulash")), 4, "")
  eq(K.named("Stew").description, "", "")
  assert(K.take(r.undo))
  eq(K.list() .. K.named("Goulash").description, "From Helga.", "one undo for all of it")

  r = press(query, { ["write " .. goulash] = false, ["write " .. stew] = true })
  truthy(r.message:find("Written into the recipe: Stew.", 1, true), r.message)
  truthy(K.named("Stew").description:find("- 300 g peanuts\n- 1 carrot\n", 1, true) and K.named("Stew").description:find("Suggested by an AI, not tried yet", 1, true), K.named("Stew").description)
  eq(K.named("Goulash").description, "From Helga.", "")

  -- It has its own by now.
  eq(rows(page(query)):find("suggested by AI", 1, true), nil, "what stands in a recipe goes before what was found for it")
end

-- What could not be read stays for the next press.
do
  K.start({ Goulash = "", Stew = "" })
  for _ = 1, 6 do K.file("image/jpeg", id_of("Goulash")) end
  for _ = 1, 6 do K.file("image/jpeg", id_of("Stew")) end
  local needs = id_of("Goulash") .. "x4." .. id_of("Stew") .. "x4"
  local function ask_of(html) return mah.json.decode((html:match('data%-fh%-need%-read="([^"]*)"'):gsub("&quot;", '"'))) end
  local ask = ask_of(page({ needs = needs }))
  eq(#ask.recipes .. " " .. #ask.resources, "1 6", "ten photos at most, and of a recipe all or none")
  local sent = {}
  for i, id in ipairs(ask.resources) do sent[i] = { id = id, content_type = "image/jpeg" } end
  local answer = K.ask("ingredients", { params = { recipes = { id_of("Goulash"), id_of("Stew") }, eat = { 4, 4 } }, resources = sent }, { recipes = { { n = 1, lines = { "1 onion" } } } })
  local got = answer.id
  local html = page({ needs = needs, got = got })
  truthy(K.words(html):find("One has no ingredients yet: Stew (6 photos) Add them , Stew Not read this time: Stew. Read its ingredients with AI", 1, true), K.words(html))
  eq(ask_of(html).recipes[1], id_of("Stew"), "")
end

-- From its link, without an AI: a reading of its own.
do
  K.start()
  K.run("recipe_add", { name = "Plum cake", link = "https://example.org/plum-cake" })
  local cake = id_of("Plum cake")
  host.pages["https://example.org/plum-cake"] = { body = '<script type="application/ld+json">{"@type":"Recipe","name":"Plum cake","recipeYield":"8","recipeIngredient":["1 kg plums","4 eggs"]}</script>' }
  local status, answer = K.call("api/recipe-page", { link = "https://example.org/plum-cake", recipe = cake })
  eq(status .. " " .. tostring(answer.found), "200 true", "")
  local html = page({ needs = cake .. "x4", got = answer.id })
  eq(rows(html), "[x] 500 g plums from its page for Plum cake\n[x] 2 eggs from its page for Plum cake", "")
  falsy(html:find("fh-ai", 1, true), "no AI had a part in it")
  eq(K.call("api/recipe-page", { link = "https://example.org/plum-cake", recipe = 4711 }), 404, "")
  host.pages["https://example.org/plum-cake"] = { body = "<p>Plums, and patience.</p>" }
  status, answer = K.call("api/recipe-page", { link = "https://example.org/plum-cake", recipe = cake })
  eq(status .. " " .. tostring(answer.found) .. " " .. answer.message, "200 false This page does not say its ingredients in a way the hub can read. Copy them from there: “Add them” leads to where they go.", "")
end

-- A planned dinner whose recipe has none: written into the recipe the plan has it, and otherwise the list alone.
do
  local function start()
    K.start({ Goulash = "" })
    dinners(K.THIS, { thursday = "Goulash" })
    K.run("shop_add", { text = "1 onion" })
    return { needs = "2026-12-24", got = found({ { recipe_id = id_of("Goulash"), title = "Goulash", eat = 4, from = "photo", lines = { "500 g beef", "3 onions" }, servings = 4 } }) }
  end
  local query = start()
  eq(rows(page({ needs = "2026-12-24" })), "", "")
  truthy(K.words(page({ needs = "2026-12-24" })):find("Goulash Thu 24 Dec Choose others Never mind One has no ingredients yet: Goulash", 1, true), K.words(page({ needs = "2026-12-24" })))
  eq(rows(page(query)), "[x] 500 g beef read from its photo by AI for Goulash\n[x] 2 onions read from its photo by AI for Goulash, besides the 1 on the list", "counted as the plan counts")
  press(query)
  eq(K.list() .. "/" .. K.plan(K.THIS).meta.on_list, "3 onions | 500 g beef/500 g beef; 3 onions", "so it is struck off again when the dinner is dropped")

  query = start()
  query.flip = tostring(id_of("Goulash"))
  eq(rows(page(query)), "[x] 500 g beef read from its photo by AI for Goulash\n[x] 3 onions read from its photo by AI for Goulash, besides the 1 on the list", "not written into it, it is like one that is not planned")
  press(query)
  eq(K.list() .. "/" .. tostring(K.plan(K.THIS).meta.on_list), "4 onions | 500 g beef/nil", "")
end

-- ---------------------------------------------------------------------------
-- The same ticks for Google Tasks: each recipe a task, each of its ingredients one below it
-- ---------------------------------------------------------------------------
-- "Lentil soup: 450 g lentils, salt" for each, or the words of the refusal.
local function as_tasks(args)
  local answer, why = K.run("recipes_tasks", args)
  if not answer then return why end
  local out = {}
  for i, task in ipairs(answer.tasks) do
    out[i] = task.title .. ": " .. table.concat(task.items, ", ")
    for key in pairs(task.items) do eq(type(key), "number", "a list and nothing besides, or it is none in the browser") end
  end
  return table.concat(out, "\n"), answer
end
do
  K.start({ ["Lentil soup"] = { text = "## Ingredients\n\n### Soup\n\n- 300 g lentils\n- 2 onions, chopped\n- salt", meta = { servings = 4 } }, ["Vegetable curry"] = "2 onions\n400 ml coconut milk",
    Risotto = "300 g rice\n1 onion", Goulash = "" })
  dinners(K.THIS, { thursday = "Vegetable curry" })
  dinners(K.NEXT, { monday = "Lentil soup for 8", tuesday = "Goulash" })
  local soup, risotto, goulash = tostring(id_of("Lentil soup")), tostring(id_of("Risotto")), tostring(id_of("Goulash"))
  K.run("shop_add", { text = "2 onions" })
  local list = K.list()

  local said, answer = as_tasks({ picks = { soup, risotto, "2026-12-24" }, ["eat_" .. soup] = "6", ["eat_" .. risotto] = "6" })
  eq(said, "Vegetable curry: 2 onions, 400 ml coconut milk\nLentil soup: 450 g lentils, 3 onions, salt\nRisotto: 300 g rice, 1 onion",
    "the planned ones first; for as many as she said where the recipe says for how many it is, all of it, each recipe on its own, and nothing is taken off for what is on the list or at home")
  eq(tostring(answer.bare) .. " " .. tostring(answer.unwritten) .. " " .. tostring(answer.undo), "nil true nil", "it has only looked")
  eq(K.list() .. "/" .. tostring(K.plan(K.THIS).meta.on_list), list .. "/nil", "the list and the plan are as they were")
  eq(as_tasks({ picks = { soup } }), "Lentil soup: 300 g lentils, 2 onions, salt", "one alone, as it is written")
  eq(as_tasks({ picks = { "2026-12-28" } }), "Lentil soup for 8: 600 g lentils, 4 onions, salt", "a dinner for more than usual")

  said, answer = as_tasks({ picks = { soup, goulash } })
  eq(said .. "/" .. table.concat(answer.bare, ","), "Lentil soup: 300 g lentils, 2 onions, salt/Goulash", "what has no ingredients is named and left out")
  said, answer = as_tasks({ picks = { soup, "2026-12-29" } })
  eq(said .. "/" .. table.concat(answer.bare, ","), "Lentil soup: 300 g lentils, 2 onions, salt/Goulash", "so is a planned one")
  eq(as_tasks({ picks = { goulash } }), "Goulash has no ingredients yet.", "")
  eq(as_tasks({ picks = { goulash, "2026-12-29" } }), "Goulash has no ingredients yet.", "named once")
  eq(as_tasks({}), "Tick a recipe first.", "")
  eq(as_tasks({ picks = { "99999", "2026-12-25" } }), "These are not planned any more, or the recipes are gone. Reload the page.", "")
  eq(as_tasks({ picks = { tostring(K.plan(K.THIS).id) } }), "These are not planned any more, or the recipes are gone. Reload the page.", "a note that is no recipe")
  local many = {}
  for i = 1, 21 do many[i] = tostring(i) end
  eq(as_tasks({ picks = many }), "Twenty recipes at most in one go.", "")
end

-- The button is there once an administrator has entered the client ID.
do
  K.start({ ["Lentil soup"] = "300 g lentils" })
  local soup = tostring(id_of("Lentil soup"))
  local function with(client, query, body)
    host.settings = { google_client_id = client }
    local env = K.env(query)
    return (body or F.html)(env), env
  end
  for _, none in ipairs({ false, "", "  " }) do
    local html, env = with(none or nil, { from = "recipes" })
    eq(tostring(html:find("Google", 1, true)) .. " " .. tostring(env.google), "nil nil", "no client ID, no button and no script")
    html, env = with(none or nil, { recipe = soup }, W.body)
    eq(tostring(html:find("Google", 1, true)) .. " " .. tostring(env.google), "nil nil", "nor on the Week page")
  end
  local html, env = with(' 12-ab"><script>.example.org ', { from = "recipes" })
  truthy(html:find('<button type="button" class="fh-btn" data-fh-google="12-ab&quot;&gt;&lt;script&gt;.example.org">Send to Google Tasks</button>', 1, true), html)
  eq(env.google, true, "the page loads its script")
  html, env = with("12-ab.example.org", { recipe = soup }, W.body)
  truthy(html:find('data-fh-google="12-ab.example.org" data-fh-google-recipe="' .. soup .. '">Send to Google Tasks</button>', 1, true), "beside the button for the list")
  eq(env.google, true, "")
  host.settings = { google_client_id = "12-ab.example.org" }
  env = K.env({ recipe = soup })
  env.can_write = false
  falsy(W.body(env):find("Google", 1, true), "not for somebody who only reads")
end

H.finish()
