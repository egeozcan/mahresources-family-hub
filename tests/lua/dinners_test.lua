-- The dinners of two weeks over one shopping list, as one household uses them: what is bought
-- for one dinner and to buy for the next, a thing she had written down without an amount, a
-- dinner that needs nothing, and a recipe that is changed. The ops run against the fake host.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local fakehost = dofile("tests/lua/fakehost.lua")
local P = dofile("tests/lua/jsonparse.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local W, A, S = FH.week, FH.actions, FH.shopping

local tax = { groups = {}, notes = {}, resources = {}, default_resource_category = 1 }
-- Tables, not locals: the host's Lua loses what is assigned to an outer local after an error.
local ids = { next = 10 }
for _, spec in ipairs(FH.carriers) do
  tax[({ group = "groups", note = "notes", resource = "resources" })[spec.kind]][spec.key] = ids.next
  ids.next = ids.next + 1
end

local TODAY, THIS, NEXT = "2026-12-22", "2026-12-21", "2026-12-28"
-- One table over whichever is in use, see `ids`.
local in_use = {}
local host = setmetatable({}, { __index = function(_, k) return in_use.host[k] end, __newindex = function(_, k, v) in_use.host[k] = v end })

-- Just enough MRQL over the notes of the fake host.
local function mrql(query)
  local out = {}
  local kind, id = tonumber((query:match("noteType = (%d+)"))), tonumber((query:match("AND id = (%d+)")))
  local from, to = query:match('meta%.week_of >= "(.-)" AND meta%.week_of < "(.-)"')
  for _, n in pairs(host.stores.note) do
    local meta = P.decode(n.meta or "{}")
    local ok = (not id or n.id == id) and (not kind or n.note_type_id == kind) and (id or kind) and true or false
    if from then ok = ok and meta.week_of >= from and meta.week_of < to or false end
    if query:find("name = ", 1, true) then ok = ok and query:lower():find('name = "' .. n.name:lower() .. '"', 1, true) or false end
    if ok then out[#out + 1] = { id = n.id, name = n.name, noteTypeId = n.note_type_id, meta = meta, description = n.description } end
  end
  -- The trips and events: all of them, or the ones that come back.
  for _, g in ipairs(query:find("type = group", 1, true) and host.trips or {}) do
    if g.id == id or query:find("category = " .. g.categoryId .. "%D") and (not query:find("meta.yearly = true) ORDER", 1, true) or g.meta.repeats) then
      out[#out + 1] = { id = g.id, name = g.name, categoryId = g.categoryId, meta = P.decode(FH.json.encode(g.meta)) }
    end
  end
  return { items = out }
end

local function env(today, query)
  return { tax = tax, today = today or TODAY, query = query or {}, can_write = true, people = {
    { id = 501, name = "Mira Example", short = "Mira", home = true }, { id = 502, name = "Lena Example", short = "Lena", home = true },
    { id = 503, name = "Jonas Example", short = "Jonas", home = true } } }
end

local function recipe(name, text)
  return mah.db.create_note({ name = name, note_type_id = tax.notes.recipe, meta = "{}", description = text:find("#", 1, true) and text or "## Ingredients\n\n" .. text }).id
end
local function start(recipes)
  in_use.host = fakehost.new({ mrql = mrql })
  mah = host.mah
  for name, text in pairs(recipes or {}) do recipe(name, text) end
end
-- Runs an op; for a refusal nil and its words, and the whole of it.
local function run(name, args, today)
  local ok, r = H.op(name, args, env(today))
  if ok then return r end
  return nil, type(r) == "table" and r.user or error(r), r
end
local function take(op) return run(op.op, op) end
-- The button of a result that adds what is missing, alone or beside "Look through them".
local function adding(result)
  for _, one in ipairs(result.offer.choices or { result.offer }) do if one.op.op == "week_add" then return one.op end end
end

local function shown()
  local out = {}
  for _, item in ipairs(S.lists(tax)[1].open) do out[#out + 1] = item.label end
  return table.concat(out, " | ")
end
local function tick_all()
  local list = S.lists(tax)[1]
  for _, item in ipairs(list.open) do run("shop_set", { list = list.id, item = item.id, checked = true }) end
end
local function clear() return run("shop_clear", { list = S.lists(tax)[1].id }) end

-- "[x] 4 carrots: 2 on the list, 4 needed" as the panel of a week shows it, for one ingredient.
local function panel(want, week)
  local html = W.body(env(TODAY, { week = week }))
  for checked, text, about in html:gmatch('name="items%[%]" value="[^"]*"( ?%a*)> <strong>(.-)</strong> <span class="fh%-muted">(.-)</span>') do
    if text:lower():find(want, 1, true) then return (checked == " checked" and "[x] " or "[ ] ") .. text .. ": " .. about end
  end
end
-- What a row of the Shopping page says below its name.
local function row(want)
  for label, rest in S.body_html(env()):gmatch('fh%-buy__label">(.-)</span>(.-)</button>') do
    if label:lower():find(want, 1, true) then return label .. ": " .. (rest:match('fh%-buy__for">(.-)</span>') or "") end
  end
end
local function plan(week)
  for _, r in ipairs(mrql("noteType = " .. tax.notes.week_plan).items) do if r.meta.week_of == week then return r end end
end

-- Bought for one dinner, and to buy for the next ----------------------------------
do
  start({ ["Fish pie"] = "- 600 g cod\n- Garlic (2 cloves)\n- handful of parsley\n- bread" })
  take(adding(run("dinners", { week = THIS, wednesday = "Fish pie" })))
  tick_all()
  local again = run("dinners", { week = NEXT, saturday = "Fish pie" })
  eq(again.message, "Dinner on Sat 2 Jan: Fish pie. 4 ingredients missing.", "what is in the basket is for Wednesday")
  take(adding(again))
  eq(panel("cod", THIS) .. "|" .. panel("bread", THIS), "[ ] 600 g cod: in the basket, for Fish pie|[ ] bread: in the basket, for Fish pie", "and stands there, not on the list")
  eq(panel("cod", NEXT) .. "|" .. panel("bread", NEXT), "[ ] 600 g cod: already on the list, for Fish pie|[ ] bread: already on the list, for Fish pie", "where the next one has its own")
  clear()
  eq(shown(), "Garlic (2 cloves) | handful of parsley | bread | 600 g cod", "to buy for Saturday")
  for _, thing in ipairs({ "cod", "garlic", "parsley", "bread" }) do
    truthy(row(thing):find(": Fish pie Sat 2 Jan", 1, true), "the row says for which dinner it is: " .. thing)
    truthy(panel(thing, THIS):find(": bought already, for Fish pie", 1, true), "bought for this Wednesday: " .. thing)
    truthy(panel(thing, NEXT):find(": already on the list, for Fish pie", 1, true), "to buy for Saturday: " .. thing)
  end
  falsy(plan(NEXT).meta.on_list_bought, "nothing is noted as bought for Saturday")

  -- Without Saturday nobody needs the second lot, garlic and all.
  local dropped = run("dinners", { week = NEXT, saturday = "" })
  eq(dropped.message, "No dinner planned for Sat 2 Jan any more. Still on the shopping list: Garlic (2 cloves), handful of parsley, bread and 600 g cod.", "all four can go")
  eq(row("garlic"), "Garlic: no dinner needs this now", "and the row says so")
  take(dropped.offer.op)
  eq(shown(), "", "in one tap")
  truthy(panel("garlic", THIS):find("bought already", 1, true), "Wednesday keeps its own")
  take(dropped.undo)

  -- 800 g of cod after all.
  start({ ["Fish pie"] = "- 600 g cod\n- Garlic (2 cloves)\n- handful of parsley\n- bread" })
  take(adding(run("dinners", { week = THIS, wednesday = "Fish pie" })))
  tick_all()
  take(adding(run("dinners", { week = NEXT, saturday = "Fish pie" })))
  clear()
  for _, n in pairs(host.stores.note) do if n.name == "Fish pie" then n.description = n.description:gsub("600", "800") end end
  eq(panel("cod", THIS), "[x] 200 g cod: for Fish pie, besides the 600 g you bought", "200 g more for Wednesday")
  eq(panel("cod", NEXT), "[x] 200 g cod: for Fish pie, besides the 600 g on the list", "and for Saturday, which left nothing out")
  run("week_add", { from = TODAY, to = "2026-12-27" })
  eq(row("cod"), "800 g cod: Fish pie Wed and Sat 2 Jan", "one row for both days")
  run("week_add", { from = NEXT, to = "2027-01-03" })
  eq(row("cod"), "1 kg cod: Fish pie Wed and Sat 2 Jan", "200 g for the first and 800 g for the second")
  eq(panel("cod", THIS), "[ ] 800 g cod: partly bought, partly on the list, for Fish pie", "enough for Wednesday")
  eq(panel("cod", NEXT), "[ ] 800 g cod: already on the list, for Fish pie", "and for Saturday")

  -- Something without an amount in the basket, for a week that has its own on the list.
  start({ Curry = "- rice" })
  take(adding(run("dinners", { week = NEXT, tuesday = "Curry" })))
  tick_all()
  run("dinners", { week = THIS, thursday = "Curry" })
  eq(panel("rice", NEXT), "[ ] rice: in the basket, for Curry", "it was put there for next week")
end

-- A thing she had written down without an amount -----------------------------------
do
  start({ ["Potato pancakes"] = "- 1 kg potatoes\n- 3 eggs", Curry = "- rice" })
  run("shop_add", { text = "potatoes, candles, rice" })
  local planned = run("dinners", { week = THIS, wednesday = "Potato pancakes" })
  eq(planned.message, "Dinner on Wed 23 Dec: Potato pancakes. Not on the list: 3 eggs. On the list without the amount: 1 kg potatoes.", "the message names them")
  eq(select(2, S.body_html(env()):match('<div class="fh%-need"><p>(.-)</p>'):gsub("Wednesday to Sunday, not on the list: 3 eggs%. On the list without the amount: 1 kg potatoes%.", "")), 1, "Shopping says it, too")
  truthy(W.body(env()):find("Check ingredients (2 missing)", 1, true), "and the panel counts them")
  local added = take(planned.offer.op)
  eq(added.message, "Added 3 eggs to the shopping list. Now 1 kg potatoes instead of potatoes.", "one tap")
  eq(shown(), "1 kg potatoes | 3 eggs | rice | candles", "gives her row the amount")
  eq(row("potatoes"), "1 kg potatoes: Potato pancakes Wed", "and the dinner")
  falsy(S.body_html(env()):find("fh-need", 1, true), "then nothing is missing")
  run("undo_all", added.undo)
  eq(shown(), "potatoes | rice | candles", "undo gives her own row back")
  falsy(plan(THIS).meta.on_list, "and the plan forgets it")

  -- From the panel, and off again: what is left is hers.
  run("week_shop", { plan = plan(THIS).id, items = { "1 kg potatoes", "3 eggs" }, shown = { "potato", "egg" } })
  eq(shown(), "1 kg potatoes | 3 eggs | rice | candles", "the panel does the same")
  local dropped = run("dinners", { week = THIS, wednesday = "" })
  take(dropped.offer.op)
  eq(shown(), "potatoes | rice | candles", "without the dinner it is as she wrote it")

  -- In the panel she can say that it will do as it is.
  run("dinners", { week = THIS, wednesday = "Potato pancakes" })
  run("week_shop", { plan = plan(THIS).id, items = { "3 eggs" }, shown = { "potato", "egg" } })
  falsy(S.body_html(env()):find("fh-need", 1, true), "unticked, it is not asked for again")

  -- A recipe that does not say how much: the row has the dinner, and nothing is missing.
  local curry = run("dinners", { week = THIS, thursday = "Curry" })
  eq(curry.message, "Dinner on Thu 24 Dec: Curry.", "nothing to add")
  eq(row("rice"), "rice: Curry Thu", "the row gains the dinner")
  eq(row("candles"), "candles: ", "and no other row does")
  eq(shown():match("rice"), "rice", "as it stood")

  -- In the basket it is there, however much of it.
  start({ ["Potato pancakes"] = "- 1 kg potatoes" })
  run("shop_add", { text = "potatoes" })
  tick_all()
  eq(run("dinners", { week = THIS, wednesday = "Potato pancakes" }).message, "Dinner on Wed 23 Dec: Potato pancakes.", "ticked, they are enough")
end

-- A dinner that needs no recipe -----------------------------------------------------
do
  start({ ["Fish pie"] = "- 600 g cod" })
  for dish, want in pairs({ ["Pizza from Luigi"] = false, ["Lena cooks"] = false, ["Lena and Theo cook!"] = false, ["Curry from the Lotus"] = false, ["Soup from \195\150zg\195\188r"] = false,
    ["Pizza from scratch"] = true, ["Pizza from the freezer"] = true, ["Cooked ham"] = true, Fondue = true }) do
    eq(W.cooked(dish), want, "asks for a recipe: " .. dish)
  end
  local luigi = run("dinners", { week = THIS, thursday = "Pizza from Luigi", friday = "Lena cooks" })
  eq(luigi.message .. tostring(luigi.offer), "2 dinners saved.nil", "nothing to ask")
  falsy(W.body(env()):find("fh-bare", 1, true), "nor on the page")

  local fondue = run("dinners", { week = THIS, saturday = "Fondue" })
  eq(#fondue.offer.choices, 2, "the list and the recipe: the third answer is on the page, and the message stays small")
  run("dinners", { week = THIS, sunday = "Fish pie" })
  run("week_add", { from = TODAY, to = "2026-12-27" })
  truthy(W.body(env()):find('Fondue <small>no recipe</small>', 1, true) and W.body(env()):find(">Check ingredients</summary>", 1, true), "until then its line says what the button cannot know")
  truthy(W.body(env()):find('aria-label="Needs nothing: Fondue">Needs nothing</button>', 1, true), "on the page as well")
  truthy(select(2, S.body_html(env()):gsub('aria%-label="Needs nothing: Fondue"', "")) == 1, "and on Shopping")
  local settled = run("dish_nothing", { dish = "Fondue" })
  eq(settled.message, "Fondue needs nothing, from now on.", "one tap")
  eq(P.decode(host.stores.note[S.lists(tax)[1].id].meta).needs_nothing, "Fondue", "kept where the ready made dishes are")
  local html = W.body(env())
  truthy(html:find("Ingredients: nothing is missing", 1, true) and not html:find("fh-bare", 1, true), "then the button says nothing about it")
  eq(run("dinners", { week = NEXT, monday = "fondue" }).message, "Dinner on Mon 28 Dec: fondue.", "nor is it asked about the next time")
  truthy(run("dinners", { week = NEXT, monday = "Fondue and salad" }).message:find("Not on the list: salad.", 1, true), "what comes with it is still to buy")
  run("dinners", { week = NEXT, monday = "" })
  run(settled.undo.op, settled.undo)
  truthy(W.body(env()):find('Fondue <small>no recipe</small>', 1, true), "undo asks again")
  run("dish_nothing", { dish = "Fondue" })
  recipe("Fondue", "- 800 g cheese")
  truthy(W.body(env()):find("1 missing", 1, true), "a recipe of that name counts all the same")
end

-- Who comes along is nothing to buy --------------------------------------------------
do
  for dish, want in pairs({
    ["Raclette with Jonas's parents"] = "Raclette", ["Fondue with the M\195\188llers"] = "Fondue", ["Fondue with the \195\150zg\195\188rs and salad"] = "Fondue+salad",
    ["Raclette with our neighbours from upstairs"] = "Raclette", ["Tacos with Lena's friends and their kids"] = "Tacos", ["Raclette mit Freunden"] = "Raclette",
    ["Raclette with Jonas' parents, bread"] = "Raclette+bread", ["Tacos with Ben\226\128\153s mother"] = "Tacos", ["Fondue (with Lena and the Millers)"] = "Fondue",
    ["Raclette with potatoes"] = "Raclette+potatoes", ["Sausages with the good mustard"] = "Sausages+the good mustard", ["Burgers with chips and Ben's ketchup"] = "Burgers+chips+Ben's ketchup",
    ["Fish fingers with peas"] = "Fish fingers+peas",
  }) do eq(table.concat(W.things(dish, env().people), "+"), want, "to buy for " .. dish) end
  start({})
  local raclette = run("dinners", { week = THIS, thursday = "Raclette with Jonas's parents" })
  eq(take(raclette.offer.choices[1].op).message, "Added Raclette to the shopping list.", "the guests stay off the list")
end

-- What is missing comes first ---------------------------------------------------------
do
  start({ Stew = "- 1 onion\n- 2 carrots\n- salt\n- bread\n- 1 leek\n- water" })
  run("dinners", { week = THIS, thursday = "Stew" })
  run("shop_add", { text = "1 onion, bread" })
  local html = W.body(env())
  local missing, rest = html:match('id="week%-shop%-form".-(<ul.-</ul>)<details class="fh%-fold" id="week%-shop%-rest"><summary>4 already on the list or at home</summary>(<ul.-</ul>)</details><button type="submit"')
  truthy(missing and missing:find("2 carrots", 1, true) and missing:find("1 leek", 1, true) and select(2, missing:gsub("<li>", "")) == 2, "the two that are missing")
  truthy(rest and rest:find("1 onion", 1, true) and rest:find("salt", 1, true) and rest:find("water", 1, true) and not rest:find(" checked", 1, true), "and the others in one fold")
  run("week_add", { from = TODAY, to = "2026-12-27" })
  html = W.body(env())
  falsy(html:find("week-shop-rest", 1, true), "with nothing missing there is no fold")
  truthy(html:find("Tick what you need once more.", 1, true) and html:find("2 carrots", 1, true), "but the list, to have more of something")
end

-- Changing a recipe -------------------------------------------------------------------
do
  start()
  local text = "By Helga, *from* 1970.\n\n## Ingredients\n\nFor the dough:\n* 500 g **flour** ([this one](https://example.org/flour))\n\n### For the top\n* 2 onions\n* salt\n\n## Steps\n- Knead\n- Bake\n\n## Notes\nGood cold."
  local cake = recipe("Onion cake", text)
  local function note() return host.stores.note[cake] end
  local function reads(id) return note(id).name .. "\n" .. note(id).description end

  -- The form, filled in: from its own page, and in the panel of a week that has it.
  local html = W.body(env(TODAY, { change = tostring(cake) }))
  local form = html:match('<section class="fh%-section" id="change".-</section>')
  truthy(form:find('<details class="fh-reveal" id="recipe-' .. cake .. '" open>', 1, true) and form:find('data-fh-form="recipe_change"', 1, true) and form:find("data-fh-partial data-fh-guard data-fh-closes", 1, true), "open, and it sends what she changed")
  truthy(form:find('value="Onion cake"', 1, true), "the name")
  eq(form:match('name="ingredients".->(.-)</textarea>'), "500 g flour (this one)\n\nFor the top:\n2 onions\nsalt", "the ingredients")
  eq(form:match('name="how".->(.-)</textarea>'), "- Knead\n- Bake", "how to make it")
  falsy(form:find("Good cold", 1, true) or form:find("Helga", 1, true), "what else it says has no field")
  local reader = env(TODAY, { change = tostring(cake) })
  reader.can_write = false
  falsy(W.body(reader):find('id="change"', 1, true), "not for somebody who may only read")
  truthy(W.body(env(TODAY, { change = "999" })):find("That recipe is gone", 1, true), "nor for what is not there")
  local other = mah.db.create_note({ name = "Private words", note_type_id = tax.notes.todo, meta = "{}" }).id
  falsy(W.body(env(TODAY, { change = tostring(other) })):find("Private words", 1, true), "nor for what is no recipe")
  run("dinners", { week = THIS, thursday = "Onion cake" })
  truthy(W.body(env()):find('id="ing-' .. cake .. '-form" aria-label="Change Onion cake" data-fh-form="recipe_change"', 1, true), "the same form below the ingredients of the week")

  -- One field at a time, and the rest stays word for word.
  local typed = "500 g flour (this one)\n\nFor the top:\n2 onions\nsalt"
  local out = run("recipe_change", { id = cake, was_ingredients = typed, ingredients = "500 g flour (this one)\n1 egg\n\nFor the top:\n3 onions\nsalt" })
  eq(out.message .. " " .. out.offer.label, "Onion cake saved. 4 ingredients: 500 g flour (this one), 1 egg, 3 onions and salt. It is planned for Thu 24 Dec. Check what is missing", "ingredients, and the dinner that may lack one now")
  eq(note().description, (text:gsub("%* 2 onions", "* 3 onions"):gsub("flour%)%)\n", "%0* 1 egg\n")), "her line keeps its link, and the others are written the same way")
  eq(run(out.undo.op, out.undo).message .. note().description, "Undone." .. text, "undo")
  out = run("recipe_change", { id = cake, was_how = "- Knead\n- Bake", how = "Knead it.\r\nBake it.\n" })
  eq(out.message, "Onion cake saved.", "how to make it")
  eq(note().description, (text:gsub("%- Knead\n%- Bake", "Knead it.\nBake it.")), "under its own heading")
  run(out.undo.op, out.undo)
  out = run("recipe_change", { id = cake, was_how = "- Knead\n- Bake", how = "" })
  eq(note().description, (text:gsub("## Steps\n%- Knead\n%- Bake\n\n", "")), "without it the heading goes, too")
  run(out.undo.op, out.undo)
  out = run("recipe_change", { id = cake, was_name = "Onion cake", name = "Onion tart" })
  eq(out.message .. "/" .. note().name, "Onion cake is called Onion tart now./Onion tart", "another name")
  eq(note().description, text, "and nothing else")
  truthy(W.body(env()):find("Onion tart", 1, true), "the plan follows")
  run(out.undo.op, out.undo)
  eq(reads(), "Onion cake\n" .. text, "all of it can be undone")
  eq(run("recipe_change", { id = cake }).message, "Nothing to change.", "saved without a change")

  -- Not over somebody else's change.
  out = run("recipe_change", { id = cake, was_how = "- Knead\n- Bake", how = "Buy one." })
  local _, said, refusal = run("recipe_change", { id = cake, form = "recipe-1-form", was_how = "- Knead\n- Bake", how = "Knead, rest, bake." })
  eq(said, "Onion cake was changed since you opened it, so yours was not saved. Your words are still in the form.", "she is told")
  local newer = refusal.offer.choices[1].op.newer
  eq(newer.form .. ": " .. newer.how .. tostring(newer.ingredients) .. tostring(refusal.offer.choices[2].op.mine), "recipe-1-form: Buy one.niltrue", "and can see the newer words, or save hers")
  truthy(note().description:find("Buy one.", 1, true), "nothing is lost")
  truthy(run("recipe_change", { id = cake, was_ingredients = typed, ingredients = "1 kg flour" }), "another field is not in the way")
  falsy(run(out.undo.op, out.undo), "an undo does not go over it either")
  eq(select(2, run("recipe_change", { id = cake, was_ingredients = "1 kg flour", ingredients = "- \n" })), "Write at least one ingredient, each on a line of its own.", "a recipe keeps its ingredients")
  recipe("Pizza", "- dough")
  local taken = select(3, run("recipe_change", { id = cake, name = "pizza" }))
  eq(taken.user, "There is a recipe called Pizza already. Choose another name.", "no two of one name")
  eq(run("recipe_change", { id = cake, name = "ONION cake" }).message, "Onion cake is called ONION cake now.", "but its own in other letters")

  -- Written in other ways.
  local function changed(before, args)
    local id = recipe("Other " .. ids.next, before)
    ids.next = ids.next + 1
    args.id = id
    local back = run("recipe_change", args)
    local after = host.stores.note[id].description
    run(back.undo.op, back.undo)
    eq(host.stores.note[id].description, before, "undo: " .. before:sub(1, 20))
    return after
  end
  eq(changed("# Rice\n300 g rice\n1 onion\n\nFry the onion.\nAdd the rice.", { ingredients = "300 g rice\n2 onions" }), "# Rice\n- 300 g rice\n- 2 onions\n\nFry the onion.\nAdd the rice.", "without a heading or bullets")
  eq(changed("# Rice\n- 300 g rice\n\nFry it.", { how = "- Fry it\n- Eat it" }), "# Rice\n- 300 g rice\n\n## How to make it\n\n- Fry it\n- Eat it", "steps in a list are no ingredients")
  eq(changed("## Ingredients\n\n- 1 egg", { how = "Boil it." }), "## Ingredients\n\n- 1 egg\n\n## How to make it\n\nBoil it.", "it said nothing about that yet")
  eq(changed("# Eggs\nJust know it.", { ingredients = "2 eggs", was_ingredients = "" }), "## Ingredients\n\n- 2 eggs\n\n# Eggs\nJust know it.", "nor about the ingredients")
  eq(changed("## Zubereitung\nKochen.\n\n## Zutaten\n- 1 Ei", { how = "Braten." }), "## Zubereitung\nBraten.\n\n## Zutaten\n- 1 Ei", "the steps first")

  -- In several places: that field is not in the form, and the page of the recipe is a tap away.
  local mixed = recipe("Mixed", "## Ingredients\n- 1 egg\nBeat it well first.\n- milk\n\n## Steps\nFry.")
  form = W.body(env(TODAY, { change = tostring(mixed) })):match('<section class="fh%-section" id="change".-</section>')
  falsy(form:find('name="ingredients"', 1, true), "words between the ingredients")
  truthy(form:find('Its ingredients stand in several places: <a href="/note?id=' .. mixed .. '"', 1, true), "she is led to its page")
  eq(form:match('name="how".->(.-)</textarea>'), "Fry.", "the other field is there")

  -- A recipe of blocks: the text is written to its block.
  mah.db.create_note_block(mixed, { type = "text", content = { text = "## Ingredients\n- 1 egg\n\n## Steps\nFry." } })
  mah.db.create_note_block(mixed, { type = "todos", content = { items = { { label = "2 pans" } } } })
  out = run("recipe_change", { id = mixed, was_ingredients = "1 egg", ingredients = "2 eggs" })
  eq(tostring(out and host.stores.note[mixed].blocks[1].content.text), "## Ingredients\n- 2 eggs\n\n## Steps\nFry.", "in the block")
end

-- A recipe that was just written gets a day ---------------------------------------------
do
  start()
  local saved = run("recipe_add", { name = "Crumble", ingredients = "4 apples", week = NEXT })
  eq(saved.offer.label, "Plan it", "beside the message")
  local url = run(saved.offer.op.op, saved.offer.op).goto_url
  eq(url, "/plugins/family-hub/week?week=" .. NEXT .. "&recipe=" .. saved.undo.id .. "#pick", "leads to the days of that week")
  truthy(W.body(env(TODAY, { week = NEXT, recipe = tostring(saved.undo.id) })):find("Which day for Crumble?", 1, true), "to choose from")
  -- A dinner that is the address of a recipe, from before the hub asked for its name, gets it with the recipe.
  local link = "https://recipes.example.org/satay?id=4"
  run("dinners", { week = NEXT, friday = "Satay" })
  local old = plan(NEXT)
  old.meta.dinners.friday = link
  mah.db.patch_note(old.id, { meta = FH.json.encode(old.meta) })
  local function friday() return (plan(NEXT) or { meta = { dinners = {} } }).meta.dinners.friday end
  local named = run("recipe_add", { name = "Satay noodles", ingredients = "200 g noodles\nServes 4", week = NEXT, dinner = link })
  eq(friday(), "Satay noodles", "the dinner is called so")
  truthy(named.message:find("1 ingredient: 200 g noodles.", 1, true), named.message)
  eq(named.offer.choices[2].label, "Add ingredients", "and its ingredients are next")
  take(named.undo)
  eq(friday(), link, "one Undo for both")
  eq(run("recipe_add", { name = "Tart", ingredients = "4 pears", week = "2026-12-14" }).offer.op.week, THIS, "never a week gone by")
  eq(run("recipe_add", { name = "Compote", ingredients = "4 pears" }).offer.op.week, THIS, "from the box, this week")
  run("dinners", { week = THIS, friday = "Jelly" })
  eq(run("recipe_add", { name = "Jelly", ingredients = "4 pears", week = THIS }).offer.choices[2].label, "Add ingredients", "one that is planned goes on with its ingredients")
end

-- What is for dinner tonight -----------------------------------------------------------
do
  start({ ["Butter chicken"] = "- 2 chicken breasts\n- 1 lemon", ["Lentil soup"] = "- 250 g red lentils" })
  run("dinners", { week = THIS, friday = "Lentil soup" })
  local out = run("dinners", { week = THIS, tuesday = "Butter chicken" })
  truthy(out.message:find("Not on the list for tonight: 2 chicken breasts and 1 lemon.", 1, true), out.message)
  eq(out.offer.choices[1].label .. " / " .. out.offer.choices[2].label, "Add ingredients / Add all of this week", "tonight's first")
  take(out.offer.choices[1].op)
  eq(shown(), "1 lemon | 2 chicken breasts", "nothing of Friday's")
end

-- Ideas ---------------------------------------------------------------------------------
do
  local function ideas(e)
    local out = {}
    local html = W.body(e):match('data%-fh%-ideas="%a+"(.-)<details') or W.body(e):match('data%-fh%-ideas="%a+"(.-)</div>')
    for name, more in html:gmatch('<button id="plan%-idea%-%d".->([^<]+)(.-)</button>') do
      out[#out + 1] = FH.util.trim(name) .. (more:find("fh-allergy", 1, true) and "!" or "") .. (more:match("<small>(.-)</small>") and " (" .. more:match("<small>(.-)</small>") .. ")" or "")
    end
    return table.concat(out, "|")
  end
  -- What is baked for tea is the last idea there is.
  start({ ["Banana bread"] = "- 3 bananas", ["Bread soup"] = "- bread", Curry = "- rice", ["Apple cake"] = "- 4 apples", Tart = "- 4 leeks" })
  eq(ideas(env()), "Bread soup|Curry|Tart|Apple cake", "no banana bread for dinner")
  -- On the list for tonight already, and what is missing is for another day.
  start({ Curry = "- 2 onions\n- rice", Soup = "- 4 onions\n- leeks" })
  run("dinners", { week = THIS, thursday = "Soup" })
  run("shop_add", { text = "2 onions" })
  run("shop_add", { text = "rice" })
  eq(run("dinners", { week = THIS, wednesday = "Curry" }, "2026-12-23").message, "Dinner on Wed 23 Dec: Curry. Nothing is missing for tonight. Not on the list for the other dinners of this week: leeks. Not enough yet: 4 onions more.", "tonight can be cooked")
  start({ Apples = "- 4 apples", Broth = "- flour", Curry = "- rice" })
  run("dinners", { week = THIS, monday = "Broth", friday = "Curry" }, "2026-12-21")
  eq(ideas(env()), "Apples|Curry (planned Fri)|Broth (had Mon)", "those of this week fill up, and say why they come later")
  eq(ideas(env(TODAY, { week = NEXT })), "Apples|Broth (had Mon 21 Dec)|Curry (planned Fri 25 Dec)", "for the next week with the date, too")
  local allergic = env()
  allergic.people[2].allergies = "Apples"
  eq(ideas(allergic), "Curry (planned Fri)|Broth (had Mon)|Apples!", "what Lena may not eat comes last")
end


-- Ideas that do not run dry -------------------------------------------------------------
do
  -- The buttons of a piece of a page: "Curry (planned Fri)!", the mark being an allergy.
  local function buttons(html)
    local out = {}
    for name, more in (html or ""):gmatch('<button [^>]*data%-fh%-do[^>]*>([^<]+)(.-)</button>') do
      local why = more:match("<small>(.-)</small>")
      out[#out + 1] = FH.util.trim(name) .. (why and " (" .. why .. ")" or "") .. (more:find("fh-allergy", 1, true) and "!" or "")
    end
    return table.concat(out, "|")
  end
  -- Few and all the others, as the panel of a day on Today has them.
  local function tonight(e)
    local few, rest = W.dinner_html(e, TODAY):match('aria%-label="Ideas for dinner">(.*)$'), ""
    if few and few:find("<details", 1, true) then few, rest = few:match('^(.-)<details class="fh%-reveal" id="dinner%-tuesday%-more"><summary class="fh%-btn">(.+)$') end
    return buttons(few and few:match("^(.-)</div>") or few), buttons(rest), rest:match("^(.-)</summary>")
  end
  start({ Apples = "- 4 apples", Broth = "- flour", Curry = "- rice", Dumplings = "- flour" })
  run("dinners", { week = THIS, wednesday = "Apples", friday = "Broth" })
  run("dinners", { week = NEXT, monday = "Curry", thursday = "Dumplings" })
  eq((tonight(env())), "Dumplings (planned Thu 31 Dec)|Curry (planned Mon)|Broth (planned Fri)|Apples (planned Wed)", "all four are planned, and all four are there")
  truthy(W.dinner_html(env(), TODAY):find('>Ideas</p>', 1, true), "not as if they were not had lately")
  -- A fifth, which Theo may not eat.
  recipe("Satay", "- peanut butter")
  local function with_allergy(query)
    local e = env(TODAY, query)
    e.people[2].allergies = "Peanuts"
    return e
  end
  local few, rest, more = tonight(with_allergy())
  eq(few .. " / " .. rest .. " / " .. more, "Dumplings (planned Thu 31 Dec)|Curry (planned Mon)|Broth (planned Fri)|Apples (planned Wed) / Satay! / 1 more recipe", "it is not the only one, and behind the fold with its mark")
  eq((tonight(env())), "Satay|Dumplings (planned Thu 31 Dec)|Curry (planned Mon)|Broth (planned Fri)", "without the allergy it is the first")
  run("dinners", { week = NEXT, thursday = "" })
  run("dinners", { week = THIS, tuesday = "Dumplings" })
  few, rest = tonight(with_allergy())
  eq(few .. " / " .. rest, "Curry (planned Mon)|Broth (planned Fri)|Apples (planned Wed)|Satay! / ", "last where there are few, and not the one that is for tonight")

  -- The Week page: the panels lead to the one list below, which is there for a full week, too.
  local for_tonight = '{"day":"Tuesday","name":"tuesday","was":"Dumplings"}'
  recipe("Eggs", "- 4 eggs")
  local html = W.body(env())
  truthy(html:find('<a class="fh-btn" href="#plan-more" data-fh-ideas-for="' .. FH.util.esc(for_tonight) .. '">More ideas</a>', 1, true), "from the panel of a day")
  eq(select(2, html:gsub('id="plan%-more"', "")), 1, "one list")
  run("dinners", { week = THIS, wednesday = "A", thursday = "B", friday = "C", saturday = "D", sunday = "E" })
  html = W.body(env())
  truthy(html:find('data-fh-ideas="sunday" hidden>', 1, true) and html:find('id="plan-more"', 1, true), "and waits when every day has a dinner")
  -- Five recipes, and one of them on the day whose ideas are drawn: the panels still lead somewhere.
  start({ Apples = "- 4 apples", Broth = "- flour", Curry = "- rice", Dumplings = "- flour", Eggs = "- 4 eggs" })
  run("dinners", { week = THIS, tuesday = "A", wednesday = "A", thursday = "B", friday = "C", saturday = "D", sunday = "Eggs" })
  html = W.body(env())
  truthy(html:find('href="#plan-more"', 1, true) and html:find('id="plan-more"', 1, true), "also when it is one of the recipes")
  local reader = env()
  reader.can_write = false
  falsy(W.body(reader):find("Ideas for", 1, true), "not for somebody who may only read")
end

-- Pizza every Friday --------------------------------------------------------------------
do
  local AT = {}
  for i, key in ipairs(W.DAYS) do AT[key] = i - 1 end
  -- Every dinner of every plan, by its day.
  local function planned()
    local out = {}
    for _, r in ipairs(mrql("noteType = " .. tax.notes.week_plan).items) do
      for key, dish in pairs(r.meta.dinners or {}) do out[#out + 1] = FH.dates.add(r.meta.week_of, AT[key]):sub(6) .. " " .. dish end
    end
    table.sort(out)
    return #out .. ": " .. table.concat(out, ", ")
  end
  start({ Pizza = "- 1 mozzarella", ["Lentil soup"] = "- 250 g red lentils", Tacos = "- 8 tortillas" })
  run("dinners", { week = "2027-01-04", friday = "Lentil soup" })
  local out = run("dinners", { week = THIS, friday = "Pizza every Friday", was_friday = "" })
  eq(out.message, "Pizza is the dinner every Friday until 12 March (you are asked before it ends). Fri 8 Jan keeps Lentil soup. Not on the list: 1 mozzarella.", "said as it is")
  eq(out.offer.label, "Add ingredients", "and on to this week's ingredients")
  eq(planned(), "12: 01-01 Pizza, 01-08 Lentil soup, 01-15 Pizza, 01-22 Pizza, 01-29 Pizza, 02-05 Pizza, 02-12 Pizza, 02-19 Pizza, 02-26 Pizza, 03-05 Pizza, 03-12 Pizza, 12-25 Pizza", "twelve weeks")
  run("undo_all", out.undo)
  eq(planned(), "1: 01-08 Lentil soup", "one Undo for all of it")

  -- Once more, with a dinner in the field: that one goes, and one word changes one day only.
  run("dinners", { week = THIS, friday = "Lentil soup" })
  out = run("dinners", { week = THIS, friday = "Pizza every Friday", was_friday = "Lentil soup" })
  eq(out.message:match("^(.-) Not on"), "Pizza is the dinner every Friday until 12 March (you are asked before it ends). On Fri 25 Dec it takes the place of Lentil soup. Fri 8 Jan keeps Lentil soup.", "what she wrote over is gone, on that day only")
  run("dinners", { week = NEXT, friday = "Lentil soup", was_friday = "Pizza" })
  truthy(planned():find("01-01 Lentil soup, 01-08 Lentil soup, 01-15 Pizza", 1, true), "without \"every\" it is for one day")
  eq(run("dinners", { week = THIS, friday = "Tacos every Friday", was_friday = "Pizza" }).message:match("^.-%. .-%. "),
    "Tacos is the dinner every Friday until 12 March (you are asked before it ends), in place of Pizza. Fri 1 Jan keeps Lentil soup and Fri 8 Jan Lentil soup. ", "she has changed her mind")
  eq(planned():gsub("Tacos", ""), "12: 01-01 Lentil soup, 01-08 Lentil soup, 01-15 , 01-22 , 01-29 , 02-05 , 02-12 , 02-19 , 02-26 , 03-05 , 03-12 , 12-25 ", "in one go")
  eq(run("dinners", { week = THIS, friday = "Tacos every Friday", was_friday = "Tacos" }).message, "Tacos is the dinner every Friday until 12 March (you are asked before it ends). Fri 1 Jan keeps Lentil soup and Fri 8 Jan Lentil soup. It was planned already.", "nothing new")

  -- In the field of another day, for another rhythm, and until it ends.
  start({ Pizza = "- 1 mozzarella" })
  run("dinners", { week = THIS, thursday = "Stew" })
  run("dinners", { week = THIS, thursday = "Pizza every other Saturday until 25 January", was_thursday = "Stew" })
  eq(planned(), "4: 01-09 Pizza, 01-23 Pizza, 12-24 Stew, 12-26 Pizza", "Thursday keeps what it had")
  start({})
  eq(run("dinners", { week = NEXT, wednesday = "Soup every week", was_wednesday = "" }).message:match("^.-%."), "Soup is the dinner every Wednesday until 17 March (you are asked before it ends).", "the day of the field")
  eq(run("dinners", { week = NEXT, tuesday = "Soup every Tuesday and Thursday until 8 January", was_tuesday = "" }).message:match("^.-%."), "Soup is the dinner every Tuesday and Thursday until 7 January.", "two days")
  eq(run("dinners", { week = THIS, thursday = "Every day soup" }).message:match("^.-%."), "Dinner on Thu 24 Dec: Every day soup.", "every day is no rhythm by the week")

  -- Many days with a dinner are a number, and what somebody has just put there is named.
  start({})
  for i = 0, 4 do run("dinners", { week = FH.dates.add(THIS, 7 * i), friday = "Dish " .. i }) end
  out = run("dinners", { week = THIS, friday = "Pizza every Friday", was_friday = "" })
  eq(out.message:match("^(.-) No recipe"), "Pizza is the dinner every Friday until 12 March (you are asked before it ends). On Fri 25 Dec it takes the place of Dish 0, which somebody just added. "
    .. "4 days keep their dinner: Fri 1 Jan, Fri 8 Jan, Fri 15 Jan and Fri 22 Jan.", "short")

  -- From the box, where no day is written over.
  start({ ["Pizza Margherita"] = "- 1 mozzarella", Tacos = "- 8 tortillas" })
  run("dinners", { week = THIS, friday = "Stew" })
  local read = FH.capture.parse("pizza for dinner every Friday", { today = TODAY, people = env().people })
  eq(FH.asks.taken(read, env()), "Fri 25 Dec keeps Stew.", "said before it is saved")
  out = run("capture", { text = "pizza for dinner every Friday" })
  eq(out.message, "pizza is the dinner every Friday until 12 March (you are asked before it ends). Fri 25 Dec keeps Stew.", "this Friday keeps its dinner")
  run("undo_all", out.undo)
  eq(planned(), "1: 12-25 Stew", "undo")
  run("dinners", { week = THIS, friday = "" })
  out = run("capture", { text = "pizza every Friday" })
  eq(out.message, "pizza is the dinner every Friday until 12 March (you are asked before it ends). Did you mean Pizza Margherita?", "nearly a recipe")
  eq(take(out.offer.choices[1].op).message, "Pizza Margherita is the dinner every Friday until 12 March (you are asked before it ends), in place of pizza. Not on the list: 1 mozzarella.", "is put right for all of them")
  eq(select(2, planned():gsub("Pizza Margherita", "")), 12, "every one")
  start({ Tacos = "- 8 tortillas" })
  out = run("capture", { text = "tacos every Tuesday and stew for dinner tomorrow" })
  eq(out.message:match("^.- March %b()%."), "Dinner on Wed 23 Dec: stew. tacos is the dinner every Tuesday until 9 March (you are asked before it ends).", "beside one for a single day")
  eq(planned():match("^%d+: .-, .-,"), "13: 01-05 Tacos, 01-12 Tacos,", "in the same plans")
  eq(#mrql("noteType = " .. tax.notes.week_plan).items, 12, "a plan for each week, and no second one")

  -- Which days say so -------------------------------------------------------------------
  local function again(dinners, iso, today)
    local one = W.series(dinners, today or TODAY)[iso]
    return one and W.again_text(one, iso) or "-"
  end
  local function each(first, step, n, dish)
    local days = {}
    for i = 0, n - 1 do days[FH.dates.add(first, step * i)] = dish or "Pizza" end
    return days
  end
  eq(again(each("2026-12-25", 7, 3), "2027-01-01"), "every Fri", "three weeks in a row")
  eq(again(each("2026-12-25", 7, 2), "2027-01-01"), "-", "two are none")
  eq(again(each("2026-12-25", 14, 3), "2027-01-08"), "every other Fri", "every other week")
  eq(again(each("2026-11-27", 7, 4), "2026-12-18"), "-", "over before today")
  eq(again(each("2026-11-27", 7, 5), "2026-12-25"), "every Fri", "the last of many")
  local gap = each("2026-12-25", 7, 5)
  gap["2027-01-08"] = "Lentil soup"
  eq(again(gap, "2027-01-15") .. again(gap, "2027-01-08"), "every Fri-", "one week with another dinner does not end it")

  -- One of them is changed: the later ones on request, with one Undo for both.
  start({ Pizza = "- 1 mozzarella", Tacos = "- 8 tortillas" })
  run("dinners", { week = THIS, friday = "Pizza every Friday", was_friday = "" })
  local all_pizza = planned()
  truthy(W.body(env()):find('Pizza</a> <span class="fh-again">every Fri</span>', 1, true), "the day says that it comes back")
  truthy(W.body(env(TODAY, { week = "2027-03-01" })):find("every Fri</span>", 1, true), "so does a week in March")
  out = run("dinners", { week = NEXT, friday = "", was_friday = "Pizza" })
  eq(out.message, "No dinner planned for Fri 1 Jan any more. Pizza stays on the later days.", "one day only")
  eq(out.offer.choices[1].label, "Later Fridays too", "and the others in one tap")
  eq(planned():match("^%d+: .-,"), "11: 01-08 Pizza,", "so far they stay")
  out = take(out.offer.choices[1].op)
  eq(out.message, "No more Pizza on Fridays.", "gone")
  eq(planned(), "1: 12-25 Pizza", "but the one before")
  run("undo_all", out.undo)
  eq(planned(), all_pizza, "one Undo for all")
  out = take(run("dinners", { week = NEXT, friday = "Tacos", was_friday = "Pizza" }).offer.choices[1].op)
  eq(out.message:match("^.- March%."), "Tacos in place of Pizza on the later Fridays, until 12 March.", "another dish")
  eq(select(2, planned():gsub("Tacos", "")), 11, "on all of them")
  run("undo_all", out.undo)
  eq(planned(), all_pizza, "and back")
  eq(tostring(run("dinners", { week = "2027-03-08", friday = "", was_friday = "Pizza" }).offer), "nil", "the last one has none after it")

  -- What was put on the list for it goes back with the same Undo.
  start({ Pizza = "- 1 mozzarella" })
  take(adding(run("dinners", { week = THIS, friday = "Pizza every Friday", was_friday = "" })))
  local before = plan(THIS).meta.on_list
  out = take(run("dinners", { week = THIS, friday = "", was_friday = "Pizza" }).offer.choices[1].op)
  run("undo_all", out.undo)
  eq(plan(THIS).meta.on_list, before, "the record of the list")
  eq(select(2, planned():gsub("Pizza", "")), 12, "and every dinner")

  -- Said in words, in the field and in the box.
  for text, want in pairs({
    ["no dinner every friday"] = "5 -", ["nothing every friday"] = "5 -", ["stop pizza every friday"] = "5 pizza", ["no more pizza fridays"] = "5 pizza",
    ["No more pizza on Fridays."] = "5 pizza", ["stop the friday pizza"] = "5 pizza", ["no more friday pizza"] = "5 pizza", ["no pizza every other friday any more"] = "5 pizza",
    ["nothing on Fri"] = "nil", ["no more pizza"] = "nil", ["no more pizza on friday"] = "nil", ["no dinner on friday"] = "nil", ["pizza every friday"] = "nil", ["nothing special fridays"] = "nil",
    ["stop pizza every week"] = "nil pizza", ["no dinners on friday evenings"] = "5 -", ["no dinner fridays"] = "5 -", ["stop fish and chips on tuesdays"] = "2 fish and chips",
  }) do
    local stop = W.stopping(text)
    eq(stop and tostring(stop.day) .. " " .. (stop.dish or "-") or "nil", want, "to stop: " .. text)
  end
  start({ Pizza = "- 1 mozzarella" })
  run("dinners", { week = "2027-01-04", friday = "Lentil soup" })
  run("dinners", { week = THIS, friday = "Pizza every Friday", was_friday = "" })
  all_pizza = planned()
  out = run("dinners", { week = THIS, friday = "no dinner every friday", was_friday = "Pizza" })
  eq(out.message, "No more Pizza on Fridays, from 25 December on. Fri 8 Jan keeps Lentil soup.", "in the field")
  eq(planned(), "1: 01-08 Lentil soup", "all of them")
  run("undo_all", out.undo)
  eq(planned(), all_pizza, "and back with one Undo")
  out = run("capture", { text = "no more pizza fridays" })
  eq(out.message, "No more Pizza on Fridays, from 25 December on.", "in the box")
  eq(planned(), "1: 01-08 Lentil soup", "the same")
  eq(select(2, run("dinners", { week = THIS, friday = "stop pizza every friday", was_friday = "" })), "pizza is not planned on Fridays.", "nothing to stop")
  run("dinners", { week = THIS, friday = "Stew" })
  eq(run("dinners", { week = THIS, friday = "nothing every friday", was_friday = "Stew" }).message, "No more Stew on Fridays, from 25 December on. Fri 8 Jan keeps Lentil soup.", "the day of the field goes in any case")
  falsy(W.stop_line(env(), "stop the newspaper every friday"), "a job is a job")

  -- It ends, and says so -------------------------------------------------------------------
  start({ Pizza = "- 1 mozzarella" })
  run("dinners", { week = THIS, friday = "Pizza every Friday", was_friday = "" })
  local function page(today, query) return W.body(env(today, query)) end
  falsy(page("2027-02-26"):find("ends on", 1, true), "not three weeks before")
  local html = page("2027-02-27")
  truthy(html:find("<p>Pizza every Friday ends on 12 March.</p>", 1, true), "in its last two weeks the Week page says it")
  truthy(page("2027-03-12"):find("Pizza every Friday ends on 12 March.", 1, true), "up to its last day")
  falsy(page("2027-03-13"):find("ends on", 1, true), "and not after")
  truthy(W.dinner_html(env("2027-03-05"), "2027-03-05"):find("Go on for 12 more weeks", 1, true), "Today says it with that dinner")
  falsy(W.dinner_html(env("2027-03-04"), "2027-03-05"):find("ends on", 1, true), "and on no other day")
  out = run("dinner_on", { dish = "Pizza", date = "2027-03-12", repeats = "weekly" }, "2027-03-05")
  eq(out.message:match("^.-%."), "Pizza is the dinner every Friday until 4 June (you are asked before it ends).", "on it goes")
  falsy(page("2027-03-05"):find("ends on", 1, true), "and the line is gone")
end

-- What is left out is always said ---------------------------------------------------------
do
  start({ ["Pasta with sauce"] = "- 500 g pasta\n- 1 onion" })
  take(adding(run("dinners", { week = THIS, wednesday = "Pasta with sauce" })))
  run("dinners", { week = NEXT, monday = "Pasta with sauce" })
  local out = run("week_shop", { plan = plan(NEXT).id, items = { "500 g pasta" }, shown = { "pasta", "onion" } })
  eq(out.message, "On the shopping list now: 1 kg pasta instead of 500 g pasta. Left out this time: onion.", "also when an amount on the list grows")
  eq(out.offer.label, "Usually at home", "with the button")
end

-- How much of a line is for tonight ---------------------------------------------------------
do
  start({ Curry = "- 1 cauliflower\n- rice\n- 400 ml coconut milk", Bake = "- 1/2 cauliflower" })
  run("dinners", { week = THIS, tuesday = "Curry" })
  run("week_add", { from = TODAY, to = "2026-12-27" })
  eq(row("cauliflower"), "1 cauliflower: Curry tonight", "all of it is for tonight")
  run("dinners", { week = NEXT, monday = "Curry", thursday = "Curry" })
  run("week_add", { from = NEXT, to = "2027-01-03" })
  eq(row("cauliflower"), "3 cauliflowers: 1 for tonight · Curry tonight, Mon and Thu 31 Dec", "one of three")
  eq(row("coconut"), "1.2 l coconut milk: 400 ml for tonight · Curry tonight, Mon and Thu 31 Dec", "with its measure")
  falsy(row("rice"):find("for tonight", 1, true), "nothing where there is no amount")
  run("dinners", { week = THIS, tuesday = "Bake" })
  truthy(row("cauliflower"):find("1 for tonight", 1, true), "half of one is one")
  tick_all()
  clear()
  run("dinners", { week = THIS, saturday = "Curry" })
  run("week_add", { from = TODAY, to = "2026-12-27" })
  falsy((row("cauliflower") or ""):find("for tonight", 1, true), "what is bought is not to buy")
end

-- What the button adds ------------------------------------------------------------------------
do
  start({ Soup = "- 2 leeks\n- 1 onion", Curry = "- rice\n- 1 cauliflower" })
  eq(run("dinners", { week = NEXT, monday = "Soup" }).offer.label, "Add ingredients", "only what this dish needs")
  local all = run("dinners", { week = NEXT, tuesday = "Curry" })
  eq(all.offer.choices[2].label, "Add all 4", "with what the others lack")
  take(adding(all))
  eq(select(2, shown():gsub("[^|]+", "")), 4, "and that is what it adds")
  run("dinners", { week = NEXT, wednesday = "Pie", thursday = "Soup" })
  eq(run("recipe_add", { name = "Pie", ingredients = "4 apples", week = NEXT }).offer.choices[2].label, "Add all of that week", "after writing down a recipe as well")
end

-- "from Sunday" is a rest only of what was cooked then --------------------------------------------
do
  start({ ["Lentil soup"] = "- 250 g red lentils" })
  local stew = run("dinners", { week = NEXT, monday = "Beef stew and the good gravy from Sunday" })
  truthy(stew.message:find("No recipe yet", 1, true), "a dish of its own: " .. stew.message)
  run("dinners", { week = NEXT, sunday = "Lentil soup" })
  falsy(run("dinners", { week = NEXT, tuesday = "Meatloaf from Sunday" }).message:find("250 g", 1, true), "Sunday has not been")
  truthy(run("dinners", { week = NEXT, tuesday = "Meatloaf from yesterday" }).message:find("No recipe yet", 1, true), "nobody cooked a meatloaf")
  run("dinners", { week = NEXT, monday = "Lentil soup" })
  for _, words in ipairs({ "Soup from yesterday", "Leftover lentil soup", "Rest of the lentil soup", "Lentil soup from Monday", "Leftovers" }) do
    local rest = run("dinners", { week = NEXT, tuesday = words })
    falsy(rest.message:find("No recipe yet", 1, true) or rest.message:find("missing", 1, true), "cooked already: " .. rest.message)
  end
end

-- What is on the list is for the dinners of these days ----------------------------------------------
do
  start({ Pancakes = "- 1 kg potatoes\n- 2 eggs", Pasta = "- 500 g pasta" })
  for i = 0, 3 do run("dinners", { week = FH.dates.add(THIS, 7 * i), friday = "Pancakes" }) end
  run("week_add", { from = THIS, to = FH.dates.add(THIS, 6) })
  eq(shown(), "1 kg potatoes | 2 eggs", "on the list")
  local off = run("dinners", { week = THIS, friday = "Pasta" })
  eq(off.message:find("no dinner", 1, true) or off.message:find("Still on the shopping list", 1, true) and true, nil, "the pancakes of next week will need them: " .. off.message)
  local on = run("dinners", { week = THIS, saturday = "Pancakes" })
  eq(on.message:find("potatoes", 1, true), nil, "and those of Saturday have them first: " .. on.message)
  -- In three weeks is no reason to buy it now.
  start({ Pizza = "- 1 mozzarella" })
  run("dinners", { week = THIS, friday = "Pizza" })
  run("dinners", { week = FH.dates.add(THIS, 21), friday = "Pizza" })
  run("week_add", { from = THIS, to = FH.dates.add(THIS, 6) })
  off = run("dinners", { week = THIS, friday = "" })
  eq(off.offer and off.offer.label, "Take it off", off.message)
  truthy(W.body(env()):find("no dinner needs it soon: 1 mozzarella", 1, true), "said on the page as well")
end

-- Which dinners a row of the Shopping page names --------------------------------------------------
do
  start({ ["Lentil soup"] = "- 2 carrots", Curry = "- 2 carrots", Pie = "- 4 apples" })
  -- The curry is dropped, and the soup of a later week waits for carrots: who is named is counted.
  take(adding(run("dinners", { week = THIS, thursday = "Curry" })))
  run("dinners", { week = "2027-01-04", thursday = "Lentil soup" })
  local function both(what)
    local html = S.body_html(env())
    local named = (row("carrots") or ""):find("Thu 7 Jan", 1, true) ~= nil
    local amount = html:match("more than the dinners need now") or html:match("no dinner needs this now")
    return what .. ": " .. tostring(named) .. ", " .. tostring(amount)
  end
  run("dinners", { week = THIS, thursday = "" })
  eq(both("dropped"), "dropped: true, nil", "the soup takes them")
  run("dinners", { week = THIS, thursday = "Lentil soup" })
  eq(both("two soups"), "two soups: false, nil", "the first of them")
  -- Also when its recipe was written down after the curry had gone.
  start({ Curry = "- 2 carrots" })
  take(adding(run("dinners", { week = THIS, thursday = "Curry" })))
  run("dinners", { week = THIS, thursday = "" })
  eq(both("nobody"), "nobody: false, no dinner needs this now", "as before")
  run("dinners", { week = "2027-01-04", thursday = "Lentil soup" })
  run("recipe_add", { name = "Lentil soup", ingredients = "2 carrots" })
  eq(both("written later"), "written later: true, nil", "named and counted")
  -- What she did not want for that week is not waited for.
  start({ ["Lentil soup"] = "- 2 carrots\n- 1 onion", Curry = "- 2 carrots", Pie = "- 4 apples" })
  run("dinners", { week = "2027-01-04", thursday = "Lentil soup" })
  run("week_shop", { plan = plan("2027-01-04").id, items = { "1 onion" }, shown = { "carrot", "onion" } })
  take(adding(run("dinners", { week = THIS, thursday = "Curry" })))
  run("dinners", { week = THIS, thursday = "" })
  eq(both("left out"), "left out: false, no dinner needs this now", "neither named nor counted")
  for i = 0, 5 do run("dinners", { week = FH.dates.add(THIS, i * 7), friday = "Pie" }) end
  run("week_add", { from = TODAY, to = "2026-12-27" })
  run("week_add", { from = NEXT, to = "2027-01-03" })
  for i = 2, 5 do run("week_add", { from = FH.dates.add(THIS, i * 7), to = FH.dates.add(THIS, i * 7 + 6) }) end
  eq(row("apples"), "24 apples: Pie Fri, Fri 1 Jan and later", "this week and the next, not six dates")
end

-- Small things of the check ------------------------------------------------------------------------
do
  -- The carrots are there for the curry, so only the soup lacks them.
  start({ Curry = "- 2 carrots\n- 1 tsp turmeric\n- 1/2 tsp cumin\n- 1 tsp ginger, grated\n- 1 tsp ground ginger\n- 3 tbsp paprika", ["Lentil soup"] = "- 2 carrots" })
  run("dinners", { week = NEXT, monday = "Curry" })
  for name, words in pairs({ turmeric = "usually at home", cumin = "usually at home", ["ground ginger"] = "usually at home", ["tbsp paprika"] = ": for Curry" }) do
    truthy((panel(name, NEXT) or ""):find(words, 1, true), name .. ": " .. tostring(panel(name, NEXT)))
  end
  eq(panel("cumin", NEXT):sub(1, 3), "[ ]", "a teaspoon of a spice begins unticked")
  eq(panel("turmeric", NEXT):sub(1, 3), "[ ]", "each of them")
  eq(W.at_home({ home = {} }, { key = "ginger", text = "1 tsp ginger" }), nil, "fresh ginger is bought")
  run("week_shop", { plan = plan(NEXT).id, items = { "3 tbsp paprika" }, shown = { "carrot", "paprika" } })
  run("dinners", { week = NEXT, wednesday = "Lentil soup" })
  eq(panel("carrot", NEXT), "[x] 2 carrots: for Lentil soup", "the curry has its own")

  -- Twice the soup.
  for _, words in ipairs({ "Lentil soup (double)", "2x lentil soup", "2 x Lentil soup", "Lentil soup (x2)" }) do
    start({ ["Lentil soup"] = "- 250 g red lentils\n- 2 carrots\n- salt" })
    local out = run("dinners", { week = NEXT, monday = words })
    falsy(out.message:find("No recipe yet", 1, true), words .. ": " .. out.message)
    take(out.offer.op)
    eq(shown(), "4 carrots | 500 g red lentils", words)
  end

  -- "For the chilli:" is no part of what stands before it.
  start()
  local chilli = run("recipe_add", { name = "Chilli", ingredients = "Serves 4\nFor the chilli:\n500 g mince\nFor the topping:\n1 lime", week = NEXT })
  local text = host.stores.note[chilli.undo.id].description
  truthy(text:find("## Ingredients\n\nFor the chilli:", 1, true), "a line of its own: " .. text)
  eq(W.servings(host.stores.note[chilli.undo.id]), 4, "and for how many it is, is noted")

  -- Written down for the six it was planned for, which is what the form starts with. What a pasted
  -- one says itself goes before that, and what she typed before both.
  start()
  run("dinners", { week = THIS, friday = "Goulash for 6" })
  local form = W.body(env(TODAY, { write = "Goulash for 6" })):match('<form id="recipe%-form".-</form>')
  truthy(form:find('name="guess" value="6"', 1, true) and form:match('id="recipe%-servings"[^>]*'):find('value="6"', 1, true), "for six")
  eq(W.servings(host.stores.note[run("recipe_add", { name = "Goulash", ingredients = "1.5 kg beef", servings = "6", guess = "6", week = THIS }).undo.id]), 6, "as it was shown")
  eq(W.servings(host.stores.note[run("recipe_add", { name = "Stew", ingredients = "Serves 4\n1 kg beef", servings = "6", guess = "6", week = THIS }).undo.id]), 4, "the pasted one says four")
  eq(W.servings(host.stores.note[run("recipe_add", { name = "Roast", ingredients = "Serves 4\n1 kg beef", servings = "8", guess = "6", week = THIS }).undo.id]), 8, "she says eight")

  -- "Raclette" was on the list by its name, until somebody wrote down what it takes.
  start()
  run("dinners", { week = THIS, friday = "Raclette" })
  run("dish_buy", { week = THIS, dish = "Raclette" })
  eq(shown(), "Raclette", "by its name")
  local melted = run("recipe_add", { name = "Raclette", ingredients = "800 g cheese\n1 kg potatoes", week = THIS })
  truthy(melted.message:find("“Raclette” is off the shopping list", 1, true), melted.message)
  eq(shown(), "", "in its place is what it takes")
  eq(melted.offer.choices[1].label, "Look through them", "or a look at them first")
  run(melted.offer.choices[2].op.op, melted.offer.choices[2].op)
  eq(shown(), "1 kg potatoes | 800 g cheese", "one tap later")

  for label, want in pairs({ ["juice of 1 lime"] = "1 lime", ["4 heaped tbsp crunchy satay paste"] = "crunchy satay paste", ["600g chicken breast, cut into strips"] = "600g chicken breast", ["300 g basmati rice, to serve"] = "300 g basmati rice" }) do
    eq(FH.amounts.for_shop(label), want, "in the shop: " .. label)
  end

  -- One letter wrong is no other dish.
  start({ Goulash = "- 500 g beef" })
  run("dinners", { week = "2026-12-14", friday = "Goulasch", saturday = "Risotto" }, "2026-12-14")
  local ideas = W.body(env(TODAY, { week = NEXT }))
  truthy(ideas:find('>Risotto <', 1, true), "what was cooked is an idea, and says when it was")
  falsy(ideas:find('>Goulasch<', 1, true), "the misspelt one is there already as Goulash")
end

-- What a dish is free of is to be checked, not named as in it ----------------------------------------
do
  start({ ["Peanut-free satay"] = "- 400 g chicken", Satay = "- 100 g peanuts" })
  local theirs = env(TODAY, { week = NEXT })
  theirs.people[2].allergies = "peanuts"
  local function said(name, items) return { W.contains(theirs, { name, named = true, unpack(items or {}) }) } end
  for _, name in ipairs({ "Peanut-free satay", "Satay without peanuts", "Satay, no peanuts" }) do
    eq(said(name)[1], nil, name .. " contains none")
    eq(said(name)[2], "Check: peanuts (Lena)", name)
  end
  truthy(said("Peanut-free satay", { "100 g peanuts" })[1], "an ingredient that is there counts")
  truthy(said("Peanut satay")[1], "and the name of any other")
end

-- While everybody is away ---------------------------------------------------------------------------
do
  -- A table: the host's Lua loses what is assigned to an outer local after an error.
  local at = {}
  local function away(name, meta, carrier)
    at.trip = { id = 900, name = name, categoryId = tax.groups[carrier or "trip"], meta = meta }
    host.trips = { at.trip }
    mah.db.patch_group = function(_, o) at.trip.meta = P.decode(o.meta) return { id = at.trip.id } end
  end
  local function setup(...)
    start({ Pizza = "- 1 ball of mozzarella", Pie = "- 4 apples", Roast = "- 1 chicken" })
    if ... then away(...) end
    run("dinners", { week = NEXT, tuesday = "Pie", friday = "Pizza", saturday = "Roast" })
  end
  local function list()
    local out = {}
    for i, one in ipairs(FH.away.list(env(), at.trip).rows) do out[i] = (one.on and "+" or "-") .. one.row.name end
    return table.concat(out, " ")
  end
  local function dinners()
    local out = plan(NEXT).meta.dinners or {}
    return (out.tuesday or "none") .. ", " .. (out.friday or "none") .. ", " .. (out.saturday or "none")
  end
  -- From Thursday to Saturday: they are back for the roast.
  local LAKE = { starts_on = "2026-12-31", ends_on = "2027-01-02" }
  setup("Lake", LAKE)
  eq(panel("mozzarella", NEXT), nil, "nobody shops for the Friday they are away")
  truthy(panel("apples", NEXT) and panel("chicken", NEXT), "but for the day before, and the evening they are back")
  truthy(W.body(env(TODAY, { week = NEXT })):find("Not counted, because nobody is at home: Fri 1 Jan Pizza.", 1, true), "and it is said")
  eq(list(), "+Pizza +Roast", "the dinners of these days are in the list, ticked")
  run("week_add", { from = NEXT, to = "2027-01-03" })
  eq(shown(), "4 apples | 1 chicken", "the button leaves them out as well")
  local html = FH.away.form_html(at.trip, FH.away.list(env(), at.trip))
  truthy(html:find('value="dinner:pizza" checked> <span>Pizza</span> <span class="fh-muted">dinner · Fri 1 Jan<', 1, true), "with its day: " .. html)
  local out = run("away", { id = at.trip.id, starts = LAKE.starts_on, ends = LAKE.ends_on, items = { "dinner:pizza" } })
  truthy(out.message:find("Skipped while you are away: Pizza.", 1, true) == 1, out.message)
  eq(dinners(), "Pie, none, Roast", "the ticked one is off the plan")
  eq(at.trip.meta.goes_on, "Roast", "and the other goes on")
  take(out.undo)
  eq(dinners() .. "|" .. tostring(at.trip.meta.goes_on), "Pie, Pizza, Roast|nil", "one Undo for both")

  -- The jobs are named by themselves, or five dinners would hide them.
  local jobs = host.mah.db.mrql_query
  host.mah.db.mrql_query = function(q)
    if q:find("meta.repeats != ", 1, true) and q:find("noteType = " .. tax.notes.todo .. " ", 1, true) then
      return { items = { { id = 77, name = "Water the plants", noteTypeId = tax.notes.todo, meta = { status = "open", due = "2027-01-01", repeats = "weekly" } } } }
    end
    return jobs(q)
  end
  host.stores.note[77] = { id = 77, name = "Water the plants", note_type_id = tax.notes.todo, meta = "{}" }
  out = run("away", { id = at.trip.id, starts = LAKE.starts_on, ends = LAKE.ends_on, items = { "dinner:pizza", "note:77", "dinner:roast" } })
  truthy(out.message:find("^Skipped while you are away: Water the plants%. Dinners, too: Pizza and Roast%."), out.message)
  setup("Lake", LAKE)

  -- She unticks the pizza: Grandma eats it.
  run("away", { id = at.trip.id, starts = LAKE.starts_on, ends = LAKE.ends_on, items = { "dinner:roast" } })
  truthy(panel("mozzarella", NEXT), "what goes on is bought for")

  setup("Lake", { starts_on = "2026-12-31", ends_on = "2027-01-02", with = "Lena" })
  eq(list(), "", "of a at.trip of some of them no dinner is skipped")
  truthy(panel("mozzarella", NEXT), "and all of them count")
  setup("Lake", { starts_on = "2026-12-31", ends_on = "2027-01-02", with = "Lena, Mira, Jonas" })
  eq(panel("mozzarella", NEXT), nil, "all by name is everybody")
  setup("We are away", { date = "2026-12-31", ends_on = "2027-01-02" }, "event")
  eq(panel("mozzarella", NEXT), nil, "an event of several days, too")
  eq(list(), "+Pizza +Roast", "with its list")
  setup("Winter holidays", { date = "2026-12-24", ends_on = "2027-01-06" }, "event")
  truthy(panel("mozzarella", NEXT), "in the school holidays they eat at home")
  eq(list(), "-Pie -Pizza -Roast", "so nothing is ticked")
end

-- A recipe that is a link ------------------------------------------------------------------------------
do
  local LINK = "https://www.example.org/recipes/satay-(best)?id=4&x=[1]"
  local function words(out) return host.stores.note[(out.undo.ops and out.undo.ops[2] or out.undo).id].description end
  start()
  local out = run("recipe_add", { name = "Satay noodles", link = LINK, ingredients = "", how = "", week = NEXT })
  eq(out.message, "Recipe saved: Satay noodles. No ingredients yet.", "without ingredients")
  eq(words(out), "From [example.org](https://www.example.org/recipes/satay-%28best%29?id=4&x=%5B1%5D)", "the host is read, and nothing ends the link early")
  eq(#W.ingredients({ description = words(out) }), 0, "it is no ingredient")
  local parts = W.recipe_parts({ name = "x", description = words(out) })
  eq(parts.link .. parts.how, "https://www.example.org/recipes/satay-%28best%29?id=4&x=%5B1%5D", "and has a field of its own when it is changed")
  eq(out.offer.choices[1].label .. out.offer.choices[2].label, "Read it from its linkPlan it", "it can be read, and planned all the same")
  local form = FH.actions.OPS.dinner_page(out.offer.choices[1].op, env(TODAY)).goto_url
  truthy(form:find("?change=%d+&from=link#change$"), "in the form that changes it: " .. form)
  take(out.undo)
  eq(next(host.stores.note), nil, "and undone")

  out = run("recipe_add", { name = "Satay", link = "example.org/satay", ingredients = "200 g noodles", how = "Fry them.", week = NEXT })
  eq(words(out), "## Ingredients\n\n- 200 g noodles\n\n## How to make it\n\nFrom [example.org](https://example.org/satay)\n\nFry them.", "https:// is added, and it stands with how it is made")
  out = run("recipe_add", { name = "Curry", ingredients = "https://example.org/curry\n2 carrots", week = NEXT })
  eq(out.message:match("%d ingredient.*"), "1 ingredient: 2 carrots.", "a line that is an address is no ingredient")
  truthy(words(out):find("From [example.org](https://example.org/curry)", 1, true), "but the link")
  out = run("recipe_add", { name = "Stew", ingredients = "Source: www.example.org/stew", week = NEXT })
  eq(words(out), "From [www.example.org](https://www.example.org/stew)" and words(out), "alone, too")
  truthy(words(out):find("https://www.example.org/stew", 1, true), words(out))
  truthy(run("recipe_add", { name = "Lasagne", week = NEXT }).message:find("No ingredients yet", 1, true), "only the name")
  for _, bad in ipairs({ "javascript:alert(1)", "ftp://example.org/x", "mailto:me@example.org", "page 84", "data:text/html,x" }) do
    truthy((select(2, run("recipe_add", { name = "Bad", link = bad })) or ""):find("no web address", 1, true), bad)
  end
  truthy(select(2, run("recipe_add", { name = "Two", link = LINK, ingredients = "https://example.org/other" })):find("one link", 1, true), "not two")

  -- Written later, or changed.
  local id = nil
  for _, n in pairs(host.stores.note) do if n.name == "Lasagne" then id = n.id end end
  run("recipe_change", { id = id, ingredients = "1 box lasagne sheets\nhttps://example.org/lasagne" })
  eq(host.stores.note[id].description, "## Ingredients\n\n- 1 box lasagne sheets\n\n## How to make it\n\nFrom [example.org](https://example.org/lasagne)", "with its ingredients")
  for _, n in pairs(host.stores.note) do if n.name == "Curry" then id = n.id end end
  run("recipe_change", { id = id, ingredients = "3 carrots\nhttps://example.org/better", was_ingredients = "2 carrots" })
  truthy(host.stores.note[id].description:find("- 3 carrots", 1, true) and host.stores.note[id].description:find("example.org/better", 1, true), host.stores.note[id].description)

  -- Typed as a dinner, it asks what the dish is called.
  start()
  run("dinners", { week = NEXT, friday = "Pizza" })
  local there = run("dinners", { week = NEXT, friday = LINK, was_friday = "Pizza", monday = "", was_monday = "" })
  eq(there.goto_url, "/plugins/family-hub/week?week=" .. NEXT .. "&day=2027-01-01&write=" .. FH.util.url_encode(LINK) .. "#week-recipe", "the form opens")
  eq(there.message .. " " .. there.offer.label, "For Fri 1 Jan you gave a link: what is the dish called? Write down the recipe", "said when it was sent only later")
  eq(run(there.offer.op.op, there.offer.op).goto_url, there.goto_url, "with the way there")
  eq(plan(NEXT).meta.dinners.friday, "Pizza", "and nothing is planned under that name")
  local html = W.body(env(TODAY, { week = NEXT, day = "2027-01-01", write = LINK }))
  truthy(html:find('id="week-recipe" open', 1, true) and html:find('name="day" value="2027-01-01"', 1, true), "open, for that day")
  truthy(html:find('name="link" type="text" value="https://www.example.org/recipes/satay-(best)?id=4&x=[1]"', 1, true), "with the link")
  truthy(html:find('name="name" type="text" value="Satay best"', 1, true), "and the name that the address has")
  for link, name in pairs({ ["https://www.example.org/recipes/chicken-tikka-masala"] = "Chicken tikka masala", ["https://example.org/r/8812"] = "", ["https://example.org/"] = "",
    ["https://example.org/recipe/99-lentil_soup-recipe/"] = "Lentil soup", ["https://example.org/linsensuppe.html?x=1"] = "Linsensuppe", ["https://example.org/k%C3%A4se"] = "" }) do
    eq(W.name_in_link(link), name, link)
  end
  truthy(html:find('id="recipe%-ingredients"[^>]*></textarea>'), "nor ingredients")
  falsy(W.body(env(TODAY, { week = NEXT, write = "javascript:alert(1)", day = "2027-01-01" })):find("javascript", 1, true), "nothing else is taken from the address")
  out = run("recipe_add", { name = "Satay noodles", link = LINK, ingredients = "", week = NEXT, day = "2027-01-01" })
  eq(out.message, "Recipe saved: Satay noodles. No ingredients yet. It is the dinner on Fri 1 Jan instead of Pizza.", "saved and planned")
  eq(plan(NEXT).meta.dinners.friday, "Satay noodles", "under its name")
  take(out.undo)
  eq(plan(NEXT).meta.dinners.friday, "Pizza", "one Undo for both")
  local two = run("dinners", { week = NEXT, friday = "Satay " .. LINK, was_friday = "Pizza", monday = "Pie", was_monday = "" })
  eq(plan(NEXT).meta.dinners.monday, "Pie", "another day is saved first")
  eq(two.offer.label, "Write down the recipe", "and the form is one tap away")
  local page = W.body(env(TODAY, { week = NEXT, day = "2027-01-01", write = "Satay " .. LINK }))
  truthy(page:find('name="name" type="text" value="Satay"', 1, true), "words beside the link are the name")
  eq(run("dinners", { week = NEXT, friday = "www.example.org/pie" }).goto_url:match("write=(.*)#"), "www.example.org%2Fpie", "without https:// as well")
  eq(W.link_of("Pie from www.example.org/pie"), "https://www.example.org/pie", "which is added")
  eq(W.link_of("Lena's www. and so on"), nil, "and nothing else is one")
  eq(run("capture", { text = "dinner friday: https://example.org/pie" }).goto_url, "/plugins/family-hub/week?week=" .. THIS .. "&day=2026-12-25&write=https%3A%2F%2Fexample.org%2Fpie#week-recipe", "from the box as well")
end

-- Sentences about dinners, in the box and in the field of a day ---------------------------------------
do
  local taxonomy, people, util = FH.core.taxonomy, FH.ui.people, nil
  FH.core.taxonomy, FH.ui.people = function() return tax end, function() return env().people end
  local function kitchen()
    start({ ["Potato pancakes"] = "Serves 4\n\n## Ingredients\n\n- 1 kg potatoes\n- 3 eggs\n- 1 onion", ["Lentil soup"] = "- 250 g red lentils\n- 2 carrots",
      ["Vegetable curry"] = "- 3 carrots\n- 400 ml coconut milk" })
    util = mah.util
    mah.util = setmetatable({ today = function() return TODAY end }, { __index = util })
    run("dinners", { week = THIS, friday = "Potato pancakes", saturday = "Lentil soup" })
  end
  local function read(text, more)
    local body
    local q = { text = text }
    for k, v in pairs(more or {}) do q[k] = v end
    A.parse({ query = q, status = function() end, json = function(b) body = b end })
    return body
  end
  local function box(text, more)
    local args = { text = text }
    for k, v in pairs(more or {}) do args[k] = v end
    local r, err = run("capture", args)
    return r or { message = err }
  end
  local function on(day) return plan(THIS).meta.dinners and plan(THIS).meta.dinners[day] or "" end
  local function notes() local n = 0 for _ in pairs(host.stores.note) do n = n + 1 end return n end

  -- "No dinner on Friday" is the button of that day.
  for _, line in ipairs({ "No dinner on Friday", "no dinner Friday", "cancel dinner Friday", "dinner cancelled Friday", "Friday no dinner" }) do
    kitchen()
    local before = notes()
    eq(read(line).says, "No dinner on Fri 25 Dec, instead of Potato pancakes", line)
    local out = box(line)
    truthy(out.message:find("^No dinner planned for Fri 25 Dec any more%."), line .. ": " .. out.message)
    eq(on("friday") .. "/" .. on("saturday") .. "/" .. notes(), "/Lentil soup/" .. before, "nothing else is written")
    take(out.undo)
    eq(on("friday"), "Potato pancakes", "and Undo has it back")
  end
  kitchen()
  run("dinners", { week = THIS, saturday = "", was_saturday = "Lentil soup" })
  local bought = run("dinners", { week = THIS, friday = "Potato pancakes for 4", was_friday = "Potato pancakes" }).offer
  take(bought.op or bought.choices[1].op)
  eq(shown(), "1 kg potatoes | 1 onion | 3 eggs", "on the list")
  local off = box("no dinner on Friday")
  truthy(off.message:find("Still on the shopping list: ", 1, true) and off.offer.label == "Take them off", "with what is over on the list, as the button has it: " .. off.message)
  kitchen()
  eq(read("no dinner tonight").says, "No dinner is planned for Tue 22 Dec.", "where there is none it says so")
  eq(box("no dinner tonight").message, "No dinner is planned for Tue 22 Dec. Nothing has changed.", "and writes nothing")
  eq(read("cancel dinner with the Bergers Friday").says:find("instead of", 1, true), nil, "guests are an event")

  -- Eating out.
  for _, line in ipairs({ "We eat out Friday", "eating out Friday", "eat out on Friday" }) do
    kitchen()
    eq(read(line).says:match("^Dinner: Eating out · Fri 25 Dec"), "Dinner: Eating out · Fri 25 Dec", line)
    local out = box(line)
    eq(on("friday"), "Eating out", line)
    falsy(out.message:find("ngredients", 1, true), "asks for none: " .. out.message)
    take(out.undo)
    eq(on("friday"), "Potato pancakes", "Undo")
  end
  -- The fields of the days read the same.
  kitchen()
  run("dinners", { week = THIS, friday = "we eat out", was_friday = "Potato pancakes", saturday = "No dinner", was_saturday = "Lentil soup" })
  eq(on("friday") .. "/" .. on("saturday"), "Eating out/", "in the field of a day")

  -- Instead of, and a swap.
  kitchen()
  box("pizza on Friday instead of potato pancakes")
  eq(on("friday"), "pizza", "the other one gives way, and is no part of the name")
  kitchen()
  for _, line in ipairs({ "swap dinner Friday and Saturday", "swap Friday and Saturday dinner" }) do
    local out = box(line)
    eq(on("friday") .. "/" .. on("saturday"), "Lentil soup/Potato pancakes", line)
    take(out.undo)
    eq(on("friday") .. "/" .. on("saturday"), "Potato pancakes/Lentil soup", "Undo")
  end

  -- For how many.
  local function parts(text) local bare, n = W.for_people(text) return bare .. "/" .. tostring(n) end
  eq(parts("Lentil soup for 8"), "Lentil soup/8", "people")
  eq(parts("Lentil soup for eight people"), "Lentil soup/8", "as a word")
  eq(parts("Soup for Theo"), "Soup for Theo/nil", "a name is none")
  eq(parts("Soup for 2 days"), "Soup for 2 days/nil", "nor days")
  kitchen()
  eq(read("potato pancakes for 8 on Friday").says:match("Potato pancakes for 8"), "Potato pancakes for 8", "read as the recipe")
  run("dinners", { week = THIS, saturday = "", was_saturday = "Lentil soup" })
  local out = box("potato pancakes for 8 on Friday")
  eq(on("friday"), "Potato pancakes for 8", "planned with the number")
  take(out.offer.op or out.offer.choices[1].op)
  eq(shown(), "2 kg potatoes | 2 onions | 6 eggs", "twice the amounts")
  local less = run("dinners", { week = THIS, friday = "Potato pancakes", was_friday = "Potato pancakes for 8" })
  truthy(less.message:find("1 kg of the 2 kg potatoes", 1, true), "for fewer, the rest is over: " .. less.message)
  take(less.undo)
  eq(on("friday"), "Potato pancakes for 8", "Undo has the number back")
  run("dinner_move", { from = "2026-12-25", to = "2026-12-29", dish = "Potato pancakes for 8", there = "" })
  eq(on("friday") .. "/" .. plan(NEXT).meta.dinners.tuesday, "/Potato pancakes for 8", "and it moves along")
  kitchen()
  local soup = box("lentil soup for 8 on Sunday")
  truthy(soup.message:find("Lentil soup does not say for how many it is, so the amounts stay as written.", 1, true), "said when the recipe has no number")
  truthy(soup.url_text == "Say for how many" and soup.url:find("change=%d+&week=[%d%-]+#recipe%-%d+%-servings$"), "with the way to its form")
  local Q = FH.amounts
  eq(W.servings({ description = "Makes 12", meta = "{}" }), nil, "pieces are no people")
  eq(W.servings({ description = "", meta = '{"servings":6}' }), 6, "the field of the recipe")
  truthy(Q.scaled, "amounts are scaled in one place")

  -- "recipe ..." is a recipe.
  kitchen()
  for line, name in pairs({ ["recipe goulash"] = "goulash", ["Recipe: Rice pudding"] = "Rice pudding", ["Recipe for goulash from Helga"] = "goulash" }) do
    eq(read(line).kind .. "/" .. (read(line).says:find(name, 1, true) and name or read(line).says), "recipe/" .. name, line)
  end
  local ramen = box("recipe ramen https://example.org/x")
  eq(ramen.message, "Recipe saved: ramen. No ingredients yet.", "with a link")
  local found
  for _, n in pairs(host.stores.note) do if n.name == "ramen" then found = n end end
  eq(found.description, "From [example.org](https://example.org/x)", "which is kept")
  eq(read("Print recipe").kind .. read("ask Helga for the recipe").kind, "todotodo", "but not these")

  -- "Buy ingredients for ..."
  for _, line in ipairs({ "ingredients for vegetable curry", "Buy ingredients for vegetable curry", "get the ingredients for vegetable curry" }) do
    kitchen()
    box(line)
    eq(shown(), "3 carrots | 400 ml coconut milk", line)
  end
  kitchen()
  box("ingredients for potato pancakes and vegetable curry")
  eq(shown(), "1 kg potatoes | 1 onion | 3 carrots | 3 eggs | 400 ml coconut milk", "of both")

  -- A dinner without a dish, and what somebody cooks.
  kitchen()
  local ask = read("Dinner Sunday").ask
  eq(ask.choices[1].label, "What’s for dinner?", "stays an event, with the way to the plan")
  eq(run("dinner_page", ask.choices[1].op).goto_url, "/plugins/family-hub/week?week=" .. THIS .. "#plan-sunday", "to the field of that day")
  eq(read("Dinner Sunday 19:00").ask, nil, "with a time it is an event")
  local cooks = box("Lena cooks lentil soup Thursday")
  eq(cooks.offer and cooks.offer.label, "Also Thursday's dinner", "her job, and the dinner")
  take(cooks.offer.op)
  eq(on("thursday"):lower(), "lentil soup", "in one tap")
  take({ op = "dinners", week = THIS, thursday = "", was_thursday = "lentil soup" })
  eq((box("Lena cooks pasta Thursday").offer or {}).label, "Also Thursday's dinner", "without a recipe, too")
  local create = mah.db.create_group
  mah.db.create_group = function(o) return { id = 9001, name = o.name } end
  local eaten = box("we eat at Helga's on Sunday")
  mah.db.create_group = create
  eq((eaten.offer.choices or { eaten.offer })[1].label, "Also Sunday's dinner", "nor does the plan ask for Sunday")
  take((eaten.offer.choices or { eaten.offer })[1].op)
  eq(on("sunday"), "Eating at Helga's", "in one tap")
  take({ op = "dinners", week = THIS, sunday = "", was_sunday = "Eating at Helga's" })
  FH.core.taxonomy, FH.ui.people = taxonomy, people
end

-- The form that changes a recipe has what the one for a new recipe has ---------------------------------
do
  start()
  run("recipe_add", { name = "Curry", link = "example.org/curry", servings = "4 people", ingredients = "2 carrots", how = "Stir.", week = NEXT })
  local id = next(host.stores.note)
  local function meta() return P.decode(host.stores.note[id].meta or "{}") end
  eq(meta().servings, 4, "for how many")
  local text = host.stores.note[id].description
  local parts = W.recipe_parts(host.stores.note[id])
  eq(table.concat({ parts.link, parts.servings, parts.ingredients, parts.how }, " / "), "https://example.org/curry / 4 / 2 carrots / Stir.", "each in its field")
  eq(run("recipe_change", { id = id, link = parts.link, servings = "4", ingredients = "2 carrots", how = "Stir." }).message, "Nothing to change.", "as it was")
  local out = run("recipe_change", { id = id, link = "https://example.org/better", was_link = parts.link, servings = "6", was_servings = "4" })
  eq(out.message, "Curry saved. It is for 6.", "both changed")
  eq(host.stores.note[id].description, (text:gsub("example.org/curry", "example.org/better")), "the link where it stood")
  eq(meta().servings, 6, "and the number")
  take(out.undo)
  eq(host.stores.note[id].description .. meta().servings, text .. 4, "one Undo for both")
  out = run("recipe_change", { id = id, servings = "", was_servings = "4" })
  eq(meta().servings, nil, "emptied")
  take(out.undo)
  eq(meta().servings, 4, "and back")
  run("recipe_change", { id = id, link = "", was_link = parts.link })
  falsy(host.stores.note[id].description:find("example.org", 1, true), "the link can go")
  truthy(host.stores.note[id].description:find("Stir.", 1, true), "and the steps stay")
  for _, bad in ipairs({ "lots", "0", "100", "-2" }) do
    eq(select(2, run("recipe_change", { id = id, servings = bad })), "For how many is it? Write a number, like 4.", bad)
  end
  truthy(select(2, run("recipe_change", { id = id, link = "javascript:alert(1)" })):find("no web address", 1, true), "no other link")
  -- What is no dinner.
  out = run("recipe_change", { id = id, meal = "other", was_meal = "dinner" })
  eq(out.message .. meta().course, "Curry saved.baking", "no dinner")
  eq(W.recipe_parts(host.stores.note[id]).meal, "baking", "so the form says")
  eq(run("recipe_change", { id = id, meal = "other" }).message, "Nothing to change.", "which is none already")
  take(out.undo)
  eq(meta().course, nil, "and back")
  eq(run("recipe_change", { id = id, meal = "main" }).message, "Nothing to change.", "a dinner is one")
  run("recipe_change", { id = id, course = "x", meal = "nonsense" })
  eq(meta().course, nil, "nothing else")
  -- How long it takes.
  out = run("recipe_change", { id = id, prep_minutes = "10 min", was_prep_minutes = "", cook_minutes = "1 h 20", was_cook_minutes = "", meal = "side", was_meal = "dinner", servings = "2", was_servings = "4" })
  eq(out.message, "Curry saved. It is for 2.", "minutes, course and number in one")
  parts = W.recipe_parts(host.stores.note[id])
  eq(table.concat({ meta().prep_minutes, meta().cook_minutes, meta().course, parts.prep_minutes, parts.cook_minutes, parts.meal }, " "), "10 80 side 10 80 side", "each in its field")
  eq(run("recipe_change", { id = id, prep_minutes = "10", cook_minutes = "80 minutes", meal = "side" }).message, "Nothing to change.", "the same in other words")
  local _, newer = run("recipe_change", { id = id, prep_minutes = "15", was_prep_minutes = "" })
  truthy(newer and newer:find("was changed since you opened it", 1, true), "nothing newer is overwritten")
  local cleared = run("recipe_change", { id = id, cook_minutes = "", was_cook_minutes = "80" })
  eq(meta().cook_minutes, nil, "emptied")
  take(cleared.undo)
  eq(meta().cook_minutes, 80, "and back")
  take(out.undo)
  eq(tostring(meta().prep_minutes) .. tostring(meta().cook_minutes) .. tostring(meta().course) .. meta().servings, "nilnilnil4", "one Undo for all of them")
  for typed, want in pairs({ ["20"] = 20, ["0"] = 0, ["45 Min."] = 45, ["1 hour"] = 60, ["2 hours 5 minutes"] = 125, ["1:30"] = 90, ["1 Std. 15 Min."] = 75, ["1h30"] = 90 }) do
    run("recipe_change", { id = id, prep_minutes = typed })
    eq(meta().prep_minutes, want, typed)
  end
  for _, bad in ipairs({ "long", "-5", "20 onions", "123456", "1.5" }) do
    eq(select(2, run("recipe_change", { id = id, cook_minutes = bad })), "How long does that take? Write the minutes, like 20.", bad)
    eq(select(2, run("recipe_add", { name = "Stew " .. bad, prep_minutes = bad, week = NEXT })), "How long does that take? Write the minutes, like 20.", bad)
  end
  -- The form has a field for each, with what is known in it, and every course of the carrier.
  start()
  local tart = run("recipe_add", { name = "Onion tart", meal = "starter", prep_minutes = "25", cook_minutes = "40", servings = "4", link = "example.org/tart", ingredients = "4 onions", how = "Bake it.", week = NEXT })
  id = next(host.stores.note)
  eq(table.concat({ meta().course, meta().prep_minutes, meta().cook_minutes, meta().servings }, " "), "starter 25 40 4", "a new one has them all")
  local form = W.body(env(TODAY, { change = tostring(id) }))
  truthy(form:find('name="prep_minutes" type="text" value="25"', 1, true) and form:find('name="cook_minutes" type="text" value="40"', 1, true), "the minutes in the form")
  truthy(form:find('<option value="starter" selected>', 1, true), "and what it is")
  form = W.body(env(TODAY, { recipes = "1" }))
  truthy(form:find('id="recipe-prep" name="prep_minutes" type="text" value=""', 1, true) and form:find('id="recipe-cook" name="cook_minutes"', 1, true), "the form of a new one has them, too")
  truthy(form:find('<option value="dinner" selected>', 1, true), "a dinner unless she says otherwise")
  for _, field in ipairs(FH.carrier.recipe.fields) do
    for _, course in ipairs(field.key == "course" and field.options or {}) do
      truthy(course.value == "main" or form:find('<option value="' .. course.value .. '"', 1, true), course.value)
    end
  end
  take(tart.undo)
  eq(next(host.stores.note), nil, "gone with one Undo")
  recipe("Banana bread", "- 3 bananas")
  id = next(host.stores.note)
  truthy(W.body(env(TODAY, { change = tostring(id) })):find('<option value="other" selected>No dinner</option>', 1, true), "what only its name says stays unsaid")
  eq(run("recipe_change", { id = id, meal = "breakfast", was_meal = "other" }).message .. P.decode(host.stores.note[id].meta).course, "Banana bread saved.breakfast", "until she says it")
  start()
  run("recipe_add", { name = "Porridge", meal = "other", ingredients = "100 g oats", week = NEXT })
  eq(meta and P.decode(host.stores.note[next(host.stores.note)].meta).course, "baking", "a new one, too")
  for name, sweet in pairs({ ["Grandma's apple pie"] = true, ["Apple pie"] = true, ["Fish pie"] = false, ["Shepherd's pie"] = false, ["Rhubarb tart"] = true, ["Onion tart"] = false }) do
    eq(W.is_sweet({ name = name }), sweet, name)
  end
end

-- All the recipes on one page ---------------------------------------------------------
do
  start({ Curry = "2 carrots\n400 g rice", ["<b>Pie</b>"] = "3 eggs" })
  recipe("Toast", "# Toast")
  mah.html_escape = nil -- the fake host leaves text as it is; without it the plugin escapes by itself
  local html = W.body(env(TODAY, { recipes = "1" }))
  truthy(html:find("Recipes (3)", 1, true), "how many")
  truthy(html:find("carrots, rice", 1, true) or html:find("carrots", 1, true) and html:find("rice", 1, true), "what each needs")
  truthy(html:find("&lt;b&gt;Pie", 1, true) and not html:find("<b>Pie", 1, true), "a name is text")
  truthy(html:find("No ingredients yet", 1, true), "one without")
  truthy(html:find('data-fh-form="recipe_add"', 1, true) and html:find("#pick", 1, true), "with the form for one more, and on to a day")
end

-- Recipes without ingredients, and dinners without a recipe ---------------------------
do
  local function labels(r)
    local out = {}
    for i, c in ipairs(r.offer and (r.offer.choices or { r.offer }) or {}) do out[i] = c.label end
    return table.concat(out, "|")
  end
  -- Only a name, only a link, only steps: each is bought, filled in or settled like a dish without one.
  for _, text in ipairs({ "", "From [example.org](https://example.org/tacos)", "## How to make it\n\nFry it." }) do
    start()
    local id = mah.db.create_note({ name = "tacos", note_type_id = tax.notes.recipe, meta = "{}", description = text }).id
    local out = run("dinners", { week = THIS, friday = "tacos" })
    eq(out.message .. " " .. labels(out), "Dinner on Fri 25 Dec: tacos. No ingredients yet. Add them|Put it on the list", "said: " .. text)
    eq(take(out.offer.choices[1].op).goto_url, "/plugins/family-hub/week?change=" .. id .. "&week=" .. THIS .. "#change", "to the form")
    truthy(S.body_html(env()):find("tacos <small>no ingredients yet</small>", 1, true), "on Shopping")
    truthy(W.body(env()):find("tacos <small>no ingredients yet</small>", 1, true), "on Week")
    truthy(W.body(env(nil, { change = tostring(id) })):find('id="recipe-' .. id .. '-text"', 1, true), "a field for them")
    local bought = take(out.offer.choices[2].op)
    eq(bought.message .. " " .. shown(), "Added tacos to the shopping list. tacos", "bought as it is")
    falsy(S.body_html(env()):find("fh-bare", 1, true) or W.body(env()):find("fh-bare", 1, true), "then nothing is asked")
    take(bought.undo)
    eq(shown(), "", "and back")
    run("dish_nothing", { dish = "tacos" })
    falsy(S.body_html(env()):find("fh-bare", 1, true), "it needs nothing")
    eq(run("dinners", { week = NEXT, monday = "Tacos" }).message, "Dinner on Mon 28 Dec: tacos.", "nor the next time")
    run("dinners", { week = NEXT, monday = "" })
    run("recipe_change", { id = id, ingredients = "8 shells", was_ingredients = "" })
    eq(run("dinners", { week = NEXT, tuesday = "Tacos" }).message, "Dinner on Tue 29 Dec: tacos. Not on the list: 8 shells.", "its ingredients count, once it has some")
  end
  start({ ["Fish pie"] = "- 600 g cod", tacos = "## How to make it\n\nFry it." })
  local both = run("dinners", { week = THIS, friday = "Fish pie and tacos" })
  eq(both.message, "Dinner on Fri 25 Dec: Fish pie and tacos. Not on the list: 600 g cod. tacos has no ingredients yet.", "beside a recipe that has some")

  -- What may be a slip for a recipe is not bought along with the others.
  start({ ["Chili con carne"] = "- 1 onion", ["Lentil soup"] = "- 1 onion\n- 5 cloves garlic" })
  local slips = run("dinners", { week = NEXT, monday = "chili", tuesday = "lentil sup", wednesday = "fish pie", thursday = "ratatouille" })
  eq(slips.message .. " " .. labels(slips), "4 dinners saved. No recipe yet: chili, lentil sup, fish pie and ratatouille. Did you mean chili con carne and lentil soup? Put both on the list", "only the other two")
  eq(#slips.offer.op.dishes, 2, "which are two")
  local asked = W.body(env(nil, { week = NEXT }))
  truthy(asked:find(">Put fish pie and ratatouille on the list</button>", 1, true) and asked:find('aria-label="Lentil soup: in place of lentil sup">Lentil soup</button><button type="button" class="fh-btn" data-fh-do=', 1, true), "and both answers stand side by side")
  eq(run("dinners", { week = NEXT, monday = "Chili con carne x2" }).message, "Dinner on Mon 28 Dec: Chili con carne x2. Not on the list: 2 onions.", "twice, said behind it")
  run("dinners", { week = NEXT, monday = "" })
  eq(run("dinners", { week = NEXT, monday = "Grandma Helgas famous slow braised beef with dumplings and gravy from Thuringia" }).message:match("[^%.]+%.$"), " No recipe yet.", "a long name is no takeaway")

  -- At the weekend the way to the plan leads to the next week, until its working days have dinners.
  start({ ["Lentil soup"] = "- 1 onion" })
  local function way(today) return (W.dinner_html(env(today), today):match('dinners">([^<]*)</a>')) end
  eq(way("2026-12-23"), "Plan dinners", "in the middle of a week")
  eq(way("2026-12-26"), "Plan next week's dinners", "on a Saturday")
  run("dinners", { week = THIS, sunday = "Lentil soup" }, "2026-12-26")
  eq(way("2026-12-27"), "Plan next week's dinners", "also with a dinner for tonight")
  run("dinners", { week = NEXT, monday = "a", tuesday = "b", wednesday = "c", thursday = "d", friday = "e" }, "2026-12-26")
  eq(way("2026-12-27"), nil, "not when it is planned")

  -- Several at once: one button for all, with one Undo.
  start({ tacos = "## How to make it\n\nFry it." })
  local three = run("dinners", { week = THIS, thursday = "tacos", friday = "ratatouille", saturday = "leftovers" })
  eq(three.message .. " " .. labels(three), "3 dinners saved. No recipe yet: ratatouille. No ingredients yet: tacos. Put both on the list", "named once")
  run("dinners", { week = NEXT, monday = "Ratatouille", tuesday = "moussaka" })
  local _, lines = S.body_html(env()):gsub("fh%-bare__dish", "")
  eq(lines, 3, "one line for each on Shopping")
  local op = S.body_html(env()):match('data%-fh%-do="([^>]*)">Put both on the list')
  truthy(op, "and one button for those of this week")
  truthy(S.body_html(env()):find("Next week: 1 dinner to shop for by name", 1, true), "the others are a line to unfold")
  local all = take(P.decode(op))
  eq(shown():lower(), "tacos | ratatouille", "both on the list: " .. all.message)
  eq(select(2, S.body_html(env()):gsub("fh%-bare__dish", "")), 1, "only next week is left to ask")
  take(all.undo)
  eq(shown(), "", "one Undo")
  eq(select(2, S.body_html(env()):gsub("fh%-bare__dish", "")), 3, "and they ask again")
  eq(select(2, run("dish_buy", { dishes = {} })), "That could not be read. Reload the page.", "nothing named")
end

-- What is there for two dinners is for the first of them --------------------------------
do
  start({ ["Lentil soup"] = "- 250 g lentils\n- 2 carrots", ["Vegetable curry"] = "- 2 carrots\n- 1 cauliflower" })
  take(adding(run("dinners", { week = NEXT, monday = "Lentil soup" })))
  run("dinners", { week = THIS, saturday = "Vegetable curry" })
  run("dinners", { week = THIS, tuesday = "Lentil soup" })
  eq(row("carrots"), "2 carrots: Lentil soup Mon", "put there for Monday")
  run("capture", { text = "ingredients for lentil soup" })
  eq(row("carrots"), "4 carrots: 2 for tonight \194\183 Lentil soup tonight and Mon", "two of the four are for tonight, and none for Saturday")
  local list = S.lists(tax)[1]
  for _, item in ipairs(list.open) do if item.label == "4 carrots" then run("shop_rename", { list = list.id, item = item.id, label = "6 carrots" }) end end
  eq(row("carrots"), "6 carrots: 2 for tonight \194\183 Lentil soup tonight and Mon and Vegetable curry Sat", "until there are enough")
  start({ ["Slow roasted peppers with beans and feta"] = "- 2 peppers" })
  take(adding(run("dinners", { week = NEXT, monday = "Slow roasted peppers with beans and feta" })))
  truthy(S.body_html(env()):find('<span class="fh-buy__dish" title="Slow roasted peppers with beans and feta">Slow roasted peppers with beans and feta</span> Mon<', 1, true), "a long name is one line, with its day")
end

-- Sentences about dinners in the box ------------------------------------------------------
do
  local taxonomy, today = FH.core.taxonomy, nil
  local function preview(text)
    local body
    mah.util.today, FH.core.taxonomy = function() return TODAY end, function() return tax end
    FH.ui.people, today = function() return env().people end, FH.ui.people
    A.parse({ query = { text = text }, status = function() end, json = function(b) body = b end })
    FH.core.taxonomy, FH.ui.people = taxonomy, today
    return body
  end
  local RECIPES = { ["Lentil soup"] = "- 2 carrots", ["Potato pancakes"] = "- 3 eggs", ["Vegetable curry"] = "- 1 cauliflower", Satay = "- 200 g peanuts" }
  local function begin()
    start(RECIPES)
    host.trips = {}
    mah.db.create_group = function(o)
      local g = { id = 9000 + #host.trips, name = o.name, categoryId = o.category_id, meta = P.decode(o.meta) }
      table.insert(host.trips, g)
      return g
    end
    mah.db.delete_group = function(id) for i, g in ipairs(host.trips) do if g.id == id then table.remove(host.trips, i) end end return true end
    mah.db.get_group = function(id) for _, g in ipairs(host.trips) do if g.id == id then return g end end end
    mah.db.get_note = function(id) return { id = id, description = host.stores.note[id].description, blocks = host.stores.note[id].blocks or {} } end
    run("dinners", { week = THIS, friday = "Potato pancakes", saturday = "Lentil soup" })
  end
  local function dinner(day) return (plan(day < NEXT and THIS or NEXT).meta.dinners or {})[W.day_key(day)] end
  for text, want in pairs({
    ["for dinner on Thursday: fish"] = "2026-12-24 fish", ["for dinner Sunday: roast chicken"] = "2026-12-27 roast chicken",
    ["dinner for Thursday: fish"] = "2026-12-24 fish", ["Dinner is pasta tomorrow"] = "2026-12-23 pasta", ["tomorrow's dinner will be pasta!"] = "2026-12-23 pasta",
    ["cook lentil soup tomorrow"] = "2026-12-23 Lentil soup", ["let\226\128\153s make lentil soup for 8 tomorrow"] = "2026-12-23 Lentil soup for 8", ["make pizza on sunday"] = "2026-12-27 pizza",
    ["cook rice, beans and salad tomorrow"] = "2026-12-23 rice, beans and salad", ["bake vegetable curry on sunday"] = "2026-12-27 Vegetable curry", ["Satay on sunday"] = "2026-12-27 Satay",
    ["sunday dinner: fish curry (Jonas cooks)"] = "2026-12-27 fish curry (Jonas cooks)", ["dinner sunday: beans on toast."] = "2026-12-27 beans on toast",
  }) do
    begin()
    eq(preview(text).kind, "dinner", text)
    run("capture", { text = text })
    eq(dinner(want:sub(1, 10)), want:sub(12), text)
  end
  -- No dinner of that day, and nothing but what it was before.
  for text, kind in pairs({ ["make lentil soup with Lena on Thursday"] = "todo", ["Jonas cooks lentil soup tomorrow"] = "todo", ["make pizza dough on saturday"] = "todo",
    ["bake a cake for Lena tomorrow"] = "todo", ["dinner is ready"] = "todo", ["make lentil soup"] = "todo", ["for dinner on Friday 18:00: fish"] = "event", ["dinner friday: Lena comes"] = "event",
    ["dinner friday: the Bergers come"] = "event", ["Dinner Friday: bring wine"] = "event", ["dinner on friday: 3 guests"] = "event", ["dinner is booked at the Lotus Friday"] = "event" }) do
    begin()
    eq(preview(text).kind, kind, text)
  end
  begin()
  eq(preview("make pizza tomorrow and lasagne on sunday").says, "Dinner: pizza \194\183 Wed 23 Dec. And dinner: lasagne \194\183 Sun 27 Dec", "two of them")
  eq(preview("sunday dinner is rice, beans and salad").kind, "dinner", "commas take no dinner apart")

  -- Its cook stands in brackets: the recipe is found all the same.
  begin()
  eq(run("capture", { text = "sunday dinner: vegetable curry (Jonas cooks)" }).message, "Dinner on Sun 27 Dec: Vegetable curry (Jonas cooks). Not on the list this week: 3 eggs, 2 carrots and 1 cauliflower.", "with its ingredients")

  -- "Move lentil soup": the planned dinner goes, and two of them swap only when she says so.
  begin()
  eq(preview("move lentil soup to thursday").says, "Move Lentil soup from Sat 26 Dec to Thu 24 Dec", "both days are named")
  local moved = run("capture", { text = "move the lentil soup to thursday" })
  eq(tostring(dinner("2026-12-24")) .. tostring(dinner("2026-12-26")), "Lentil soupnil", moved.message)
  take(moved.undo)
  eq(dinner("2026-12-26"), "Lentil soup", "undone")
  eq(preview("move lentil soup to friday").ask.choices[1].label, "Swap them", "offered before it is saved")
  local taken = run("capture", { text = "move lentil soup to friday" })
  eq(taken.message .. taken.offer.label, "Fri 25 Dec has Potato pancakes already. Nothing has changed.Swap them", "a day that is taken")
  eq(dinner("2026-12-25") .. "|" .. dinner("2026-12-26"), "Potato pancakes|Lentil soup", "both stay")
  take(taken.offer.op)
  eq(dinner("2026-12-25") .. "|" .. dinner("2026-12-26"), "Lentil soup|Potato pancakes", "one tap")
  run("capture", { text = "move friday's dinner to monday" })
  eq(dinner("2026-12-28"), "Lentil soup", "by its day, into the next week")
  eq(preview("move pasta to sunday").kind, "todo", "what is not planned is not moved")

  -- "What is for dinner?" adds nothing.
  begin()
  local before = 0
  for _ in pairs(host.stores.note) do before = before + 1 end
  for text, want in pairs({ ["what is for dinner"] = "No dinner is planned for tonight.", ["what's for dinner on friday?"] = "Dinner on Fri 25 Dec: Potato pancakes.", ["What are we having for dinner tomorrow?"] = "No dinner is planned for Wed 23 Dec." }) do
    eq(preview(text).says, want, text)
    eq(run("capture", { text = text }).message, want, text)
  end
  local answer = run("capture", { text = "whats for dinner" })
  eq(answer.offer.label .. " " .. take(answer.offer.op).goto_url, "Choose one /plugins/family-hub/week?week=2026-12-21#plan-tuesday", "to the field of today")
  for _ in pairs(host.stores.note) do before = before - 1 end
  eq(before, 0, "nothing was written")
  run("dinners", { week = THIS, tuesday = "Lentil soup" })
  eq(run("capture", { text = "what is for dinner?" }).message, "Dinner tonight: Lentil soup.", "tonight's")

  -- Ingredients, however they are asked for.
  for _, text in ipairs({ "add the ingredients for vegetable curry", "add ingredients for vegetable curry to the shopping list", "put the ingredients for vegetable curry on the list" }) do
    begin()
    eq(run("capture", { text = text }).message, "Added 1 cauliflower to the shopping list.", text)
  end

  -- A recipe that was typed or pasted without the word.
  local function last(r) return r.offer.choices and r.offer.choices[#r.offer.choices] or r.offer end
  for text, want in pairs({ ["pasta bake: pasta, cheese, cream"] = "Recipe saved: pasta bake. 3 ingredients: pasta, cheese and cream.", ["https://www.example.org/recipes/lentil-dal"] = "Recipe saved: Lentil dal. No ingredients yet.",
    ["https://example.org/recipes/12345"] = "Recipe saved: Recipe from example.org. No ingredients yet." }) do
    begin()
    eq(preview(text).ask.choices[1].label, "Save as recipe", text)
    local out = run("capture", { text = text })
    eq(last(out).label, "Save as recipe", text)
    local saved = take(last(out).op)
    eq(saved.message:sub(1, #want), want, text)
    eq(host.stores.note[out.undo.id], nil, "in place of the entry")
    take(saved.undo)
    local names = {}
    for _, n in pairs(host.stores.note) do names[n.name] = true end
    eq(tostring(names[text]) .. tostring(names[want:match("saved: (.-)%. ")]), "truenil", "one Undo puts the entry back")
  end
  for _, text in ipairs({ "read https://example.org/news", "holiday bag: jumper, hat, gloves" }) do eq((preview(text).ask or {}).text, nil, "no recipe: " .. text) end

  -- What became something else although it spoke of a dinner or a recipe.
  for text, want in pairs({ ["make lentil soup with Lena on Thursday"] = "2026-12-24 Lentil soup", ["dinner friday: Lena comes"] = "2026-12-25 Lena comes", ["buy lentil soup sunday"] = "2026-12-27 Lentil soup" }) do
    begin()
    local was = dinner(want:sub(1, 10))
    local out = run("capture", { text = text })
    eq(last(out).label, "Make it the dinner", text)
    local made = take(last(out).op)
    eq(dinner(want:sub(1, 10)), want:sub(12), text .. ": " .. made.message)
    truthy(out.undo.kind ~= "note" or not host.stores.note[out.undo.id], "the entry is gone")
    take(made.undo)
    eq(dinner(want:sub(1, 10)), was, "one Undo for both")
  end
  for _, text in ipairs({ "call the dentist before dinner", "dinner money for Theo", "water the plants tomorrow" }) do
    begin()
    local out = run("capture", { text = text })
    falsy(FH.json.encode(out.offer or {}):find("Make it the dinner", 1, true), "no dinner: " .. text)
  end
end

-- A recipe for more than are at home ----------------------------------------------------
do
  start()
  local id = mah.db.create_note({ name = "Goulash", note_type_id = tax.notes.recipe, meta = '{"servings":6}', description = "## Ingredients\n\n- 1200 g beef\n- 1 onion\n- 1 onion for the gravy" }).id
  local out = run("dinners", { week = THIS, friday = "Goulash" })
  eq(out.message, "Dinner on Fri 25 Dec: Goulash. Not on the list: 1200 g beef and 2 onions. The recipe is for 6.", "said, with the onions in one line")
  eq(out.offer.choices[2].label, "Make it for 3", "one tap")
  truthy(W.body(env()):find("Goulash: the recipe is for 6.", 1, true), "beside the ingredients as well")
  eq(take(out.offer.choices[2].op).message, "Dinner on Fri 25 Dec: Goulash for 3. Not on the list: 600 g beef and 2 onions.", "half of the beef")
  falsy(W.body(env()):find("the recipe is for", 1, true), "then it is said")
  mah.db.patch_note(id, { meta = '{"servings":3}' })
  eq(run("dinners", { week = THIS, saturday = "Goulash" }).message:find("recipe is for"), nil, "nothing to say when it is for those at home")
  eq(W.sized_html({ food = { days = {} } }), "", "nor without a dinner")
end

-- A recipe without steps ----------------------------------------------------------------
-- In the VM of the host a range behind the last line gave the last line ("- flour").
do
  for _, text in ipairs({ "## Ingredients\n\n- 3 eggs\n- flour", "- 3 eggs\n- flour", "Ingredients:\n- 3 eggs\n- flour", "- [ ] 3 eggs\n- [ ] flour",
    "- 3 eggs\n\nDough:\n- flour", "**Ingredients**\n- 3 eggs\n- flour", "- 3 eggs\n- flour\n\nFrom [x](https://example.org/a)" }) do
    for _, blocks in ipairs({ false, true }) do
      local note = blocks and { id = 1, name = "Pancakes", blocks = { { id = 2, type = "text", content = { text = text } } } } or { id = 1, name = "Pancakes", description = text }
      eq(W.recipe_parts(note).how, "", "no steps in: " .. text)
    end
  end
end

-- A dinner that was there before its recipe follows it, too -------------------------------
do
  start()
  run("dinners", { week = THIS, friday = "Goulash" })
  run("dinners", { week = NEXT, monday = "goulash for 6" })
  local id = run("recipe_add", { name = "Goulash", ingredients = "2 tbsp peanut butter\n500 g beef", servings = "4-6 people" })
  truthy(id.message:find("It is for 4.", 1, true), "the smaller number, and it says so: " .. id.message)
  local note = mrql("noteType = " .. tax.notes.recipe).items[1]
  run("recipe_change", { id = note.id, was_name = "Goulash", name = "Hungarian goulash" })
  local html = W.body(env())
  truthy(html:find("Hungarian goulash", 1, true) and not html:find("Did you mean", 1, true), "renamed on its day")
  eq(W.dinners(W.plans_of(env(), NEXT))["2026-12-28"], "Hungarian goulash for 6", "and on that of the week after, with its number")

  -- One the host has made, which only its new name tells of.
  start()
  run("dinners", { week = THIS, friday = "Goulash" })
  local own = recipe("Goulash", "500 g beef")
  run("recipe_change", { id = own, was_name = "Goulash", name = "Beef stew" })
  eq(W.dinners(W.plans_of(env(), THIS))["2026-12-25"], "Beef stew", "as well")

  for typed, n in pairs({ ["4"] = 4, ["4 people"] = 4, ["4\226\128\1476"] = 4, ["2 to 3 persons"] = 2, ["serves 4 or 5"] = 4 }) do
    start()
    run("recipe_add", { name = "Stew", servings = typed })
    eq(mrql("noteType = " .. tax.notes.recipe).items[1].meta.servings, n, "for how many: " .. typed)
  end
  local _, words, all = run("recipe_add", { name = "Other stew", servings = "a few" })
  eq(words .. " " .. tostring(all.field), "For how many is it? Write a number, like 4. servings", "and which field it is about")

  -- What pasted lines are in the shop.
  for line, want in pairs({ ["juice of 1 lemon"] = "1 lemon", ["Zest of 2 limes"] = "2 limes", ["juice of a lemon"] = "1 lemon", ["juice and zest of 1 orange"] = "1 orange",
    ["200g/7oz butter"] = "200 g butter", ["1 tin (400 g) chopped tomatoes"] = "1 tin chopped tomatoes", ["500 ml/2 cups milk"] = "500 ml milk" }) do
    local a, b = FH.amounts.read(line), FH.amounts.read(want)
    eq(a.key .. " " .. FH.amounts.amounts(a), b.key .. " " .. FH.amounts.amounts(b), line)
  end

  -- Tonight as written, on Monday for two: the page of the recipe is about tonight.
  start()
  local soup = recipe("Lentil soup", "250 g lentils")
  run("recipe_change", { id = soup, servings = "4", was_servings = "" })
  run("dinners", { week = THIS, wednesday = "Lentil soup" })
  run("dinners", { week = NEXT, monday = "Lentil soup for 2" })
  local whole = mah.db.query_notes({ mrql = "id = " .. soup, limit = 1, include_blocks = true })[1]
  eq(W.planned_for(tax, whole, TODAY), "", "nothing about Monday tonight")
  truthy(W.planned_for(tax, whole, "2026-12-24"):find("Mon 28 Dec", 1, true), "but from tomorrow on")
  eq(W.steps_html({ description = "## Ingredients\n\n- 2 eggs\n\n## Steps\n\n1. **Whisk** the eggs.\n2. Fry & serve." }):gsub("<[^>]+>", "|"):gsub("|+", "|"), "|How to make it|1. Whisk the eggs.|2. Fry & serve.|", "the steps for below the amounts")
end

-- Pasted from a page, eaten elsewhere, and what else there is that evening ----------------
do
  start()
  run("recipe_add", { name = "Bread salad", ingredients = "For the salad:\n\226\150\162 1 tbsp olive oil\n\226\150\162 1 large onion (chopped)\n1 small pack basil leaves picked, \194\190 finely chopped and the rest left whole for garnish\nTopping\n50 g peanut-free crumbs\nsalt",
    how = "Toast the bread. Serve with peanut sauce. https://example.org/peanut" })
  local note = mrql("noteType = " .. tax.notes.recipe).items[1]
  local items = W.ingredients(host.stores.note[note.id])
  eq(#items, 5, "one line is one thing, a heading none: " .. table.concat(items, " | "))
  eq(items[1], "1 tbsp olive oil", "without the box")
  for _, line in ipairs({ "1 large onion (chopped)", "4 medium onions", "2 small onions, sliced" }) do eq(W.split_amount(line).key, "onion", "an onion: " .. line) end
  eq(table.concat(W.typed_items("2 eggs, 1 onion, milk"), "|"), "2 eggs|1 onion|milk", "several things on a line are several")

  local theirs = { people = { { id = 1, name = "Theo Example", short = "Theo", home = true, allergies = "peanuts" } } }
  eq((W.contains(theirs, W.texts("Bread salad", items, W.said_in(host.stores.note[note.id])))), "peanuts: Theo (in the steps)", "peanuts in the steps")
  eq((W.contains(theirs, W.texts("Salad", { "1 onion" }, "Serve without peanuts."))), nil, "and not where it says without")
  eq((W.contains(theirs, W.texts("Salad", { "peanuts" }, "Add the peanuts."))), "peanuts: Theo", "among the ingredients as ever")

  mah.db.get_note = function(id) return { id = id, description = host.stores.note[id].description, blocks = {} } end
  host.trips = {}
  mah.db.create_group = function(o)
    local g = { id = 9000 + #host.trips, name = o.name, categoryId = o.category_id, meta = P.decode(o.meta) }
    table.insert(host.trips, g)
    return g
  end
  -- Deleted, and back with its dinner.
  run("dinners", { week = THIS, friday = "Old bread for 6" })
  run("recipe_change", { id = note.id, was_name = "Bread salad", name = "Old bread" })
  run("recipe_change", { id = note.id, was_name = "Old bread", name = "Bread salad" })
  local gone = run("delete", { carrier = "recipe", id = note.id })
  eq(host.stores.note[note.id], nil, "a recipe is deleted: " .. gone.message)
  truthy(gone.message:find("It was planned for Fri 25 Dec. The dinner stays, without ingredients.", 1, true), "and what becomes of the plan is said: " .. gone.message)
  eq(W.dinners(W.plans_of(env(), THIS))["2026-12-25"], "Bread salad for 6", "its dinner has its last name")
  take(gone.undo)
  local back = mrql("noteType = " .. tax.notes.recipe).items[1]
  run("recipe_change", { id = back.id, was_name = "Bread salad", name = "Panzanella" })
  eq(W.dinners(W.plans_of(env(), THIS))["2026-12-25"], "Panzanella for 6", "its dinner knows it again")

  -- "Friday dinner at Helga's" while there is something planned.
  local eaten = run("capture", { text = "Friday dinner at Helga's 19:00" })
  truthy(eaten.message:find("Panzanella for 6 is the dinner planned for that day.", 1, true), "it says what is planned: " .. eaten.message)
  eq(eaten.offer.choices[1].label, "No Panzanella for 6 on Fri 25 Dec", "and offers to call it off")
  eq(eaten.offer.choices[2].label, "Have it on Sat 26 Dec", "or to have it the day after")
  take(eaten.offer.choices[2].op)
  local dinners = W.dinners(W.plans_of(env(), THIS))
  eq(tostring(dinners["2026-12-25"]) .. " " .. tostring(dinners["2026-12-26"]), "nil Panzanella for 6", "moved")
  local html = W.body(env())
  truthy(html:find("19:00 Dinner at Helga&#39;s", 1, true) or html:find("19:00 [dD]inner at Helga"), "the evening stands by its dinner")
  local free = run("capture", { text = "Friday dinner with Anna 20:00" })
  truthy(not free.message:find("is the dinner planned", 1, true), "nothing to say on a free day")
  local bare = run("capture", { text = "https://www.example.org/wok-noodles" })
  local last = bare.offer.choices and bare.offer.choices[#bare.offer.choices] or bare.offer
  eq(last.label, "Save as recipe", "an address alone may be a recipe")
  recipe("spaghetti", "500 g spaghetti")
  recipe("Vegetable curry", "1 onion")
  local all = W.all_recipes(tax)
  eq(all[2].name .. all[3].name, "spaghettiVegetable curry", "sorted whatever the case")
end

-- A whole recipe pasted into the field for the ingredients ---------------------------
do
  start()
  local page = "Serves 2\nPrep time: 10 mins\nCook: 25 min\nIngredients\n1 leek\n2 parsnips\n1 tbsp cooking oil\nMethod\n1. Heat the oil in a pan and fry the leek for 5 minutes.\n2. Add 200 ml water."
  local saved = run("recipe_add", { name = "Leek soup", ingredients = page })
  local note = host.stores.note[saved.undo.id]
  truthy(saved.message:find("3 ingredients: 1 leek, 2 parsnips and 1 tbsp cooking oil. It is for 2. The steps are under “How to make it”.", 1, true), "it says what was understood: " .. saved.message)
  eq(table.concat(W.ingredients(note), "|"), "1 leek|2 parsnips|1 tbsp cooking oil", "only these are shopped for")
  eq(W.servings(note), 2, "for how many it is")
  truthy(note.description:find("## How to make it\n\n1. Heat the oil in a pan and fry the leek for 5 minutes.\n2. Add 200 ml water.\n\nPrep time: 10 mins\nCook: 25 min", 1, true), "the rest is how to make it: " .. note.description)
  for _, head in ipairs({ "Method:", "## Instructions", "**Directions**", "Preparation", "STEPS", "Zubereitung" }) do
    local items, how = W.pasted("1 leek\n" .. head .. "\nFry it.")
    eq(items .. "|" .. tostring(how), "1 leek|Fry it.", "a heading: " .. head)
  end
  for _, line in ipairs({ "cooking oil: 2 tbsp", "500 g bread flour", "prepared mustard", "1 total mess of herbs" }) do
    local items, how = W.pasted("1 leek\n" .. line)
    eq(items .. "|" .. tostring(how), "1 leek\n" .. line .. "|nil", "an ingredient: " .. line)
  end
  eq(select(3, W.pasted("Serves 400\n1 leek")), nil, "nobody cooks for that many")

  -- The same when she corrects one.
  recipe("Risotto", "- 300 g rice")
  local id
  for _, n in pairs(host.stores.note) do if n.name == "Risotto" then id = n.id end end
  local changed, why = run("recipe_change", { id = id, ingredients = "Serves 4\n300 g rice\n1 onion\nMethod\nStir." })
  truthy(changed, tostring(why))
  eq(table.concat(W.ingredients(host.stores.note[id]), "|") .. "/" .. tostring(W.servings(host.stores.note[id])), "300 g rice|1 onion/4", "corrected with a pasted page")
  truthy(host.stores.note[id].description:find("## How to make it\n\nStir.", 1, true), "with its steps: " .. host.stores.note[id].description)
end

-- One line for two dinners of different weeks ----------------------------------------
do
  start()
  run("dinners", { week = NEXT, thursday = "Pizza" })
  run("dish_buy", { week = NEXT, dish = "Pizza" })
  run("dinners", { week = THIS, thursday = "Pizza" })
  tick_all()
  falsy(S.body_html(env("2026-12-24")):find("ot on the list", 1, true), "in the basket is no more missing for tonight")
  clear()
  falsy(S.body_html(env("2026-12-24")):find("ot on the list", 1, true), "nor when it is bought")
end

-- With the ingredients, in one go ------------------------------------------------------
do
  start({ ["Fish pie"] = "- 600 g cod\n- 1 leek" })
  run("dinners", { week = THIS, thursday = "Fish pie", friday = "Pizza", saturday = "Burgers" })
  truthy(W.body(env()):find('name="dishes[]" value="Pizza">', 1, true), "the pizza stands below the ingredients, and nobody has ticked it")
  local r = run("week_shop", { plan = plan(THIS).id, items = { "600 g cod" }, dishes = { "Pizza" }, shown = {} })
  eq(shown(), "600 g cod | Pizza", "one button for both: " .. r.message)
  eq(P.decode(host.stores.note[S.lists(tax)[1].id].meta).ready_made, "Pizza", "remembered as bought by its name")
  truthy(W.body(env()):find('name="dishes[]" value="Burgers">', 1, true) and not W.body(env()):find('name="dishes[]" value="Pizza"', 1, true), "the other one is still asked about")
  take(r.undo)
  eq(shown(), "", "and one Undo")
end

-- On Shopping what is not needed any more is one notice ----------------------------------
do
  start({ ["Fish pie"] = "- 600 g cod", Curry = "- 1 leek" })
  run("dinners", { week = THIS, thursday = "Fish pie" }) run("week_add", { from = THIS, to = "2026-12-27" })
  run("dinners", { week = NEXT, thursday = "Curry" }) run("week_add", { from = NEXT, to = "2027-01-03" })
  run("dinners", { week = THIS, thursday = "" }) run("dinners", { week = NEXT, thursday = "" })
  local html = S.body_html(env())
  eq(select(2, html:gsub("no dinner needs it", "")), 1, "one notice for both weeks")
  local ops = {}
  for _, week in ipairs({ THIS, NEXT }) do for _, c in ipairs({ "cod", "leek" }) do ops[#ops + 1] = { week = week, keys = { c } } end end
  local r = run("week_take_off", { weeks = ops })
  eq(shown(), "", "one tap: " .. tostring(r and r.message))
  take(r.undo)
  truthy(shown():find("cod", 1, true) and shown():find("leek", 1, true), "and one Undo: " .. shown())
end

-- For how many it is, said beside the plan ---------------------------------------------
do
  start({ ["Fish pie"] = "- 600 g cod" })
  run("dinners", { week = NEXT, thursday = "Fish pie for 6" })
  local html = W.body(env(nil, { week = NEXT }))
  truthy(html:find('class="fh-unsized"', 1, true) and html:find('name="servings"', 1, true), "a field right there")
  local id
  for _, n in pairs(host.stores.note) do if n.name == "Fish pie" then id = n.id end end
  run("recipe_change", { id = id, servings = "3", was_servings = "" })
  truthy(panel("cod", NEXT):find("1.2 kg", 1, true), "and the amounts follow: " .. tostring(panel("cod", NEXT)))
  truthy(W.body(env(nil, { change = tostring(id), week = NEXT })):find("Back to the dinners of", 1, true), "the way back is to the week she plans")
end

-- What a reviewer stumbled over: the number in a heading, onions she left out, and the Shopping page
do
  start()
  for head, want in pairs({ ["Ingredients for 4 people:"] = 4, ["Zutaten f\195\188r 4 Personen"] = 4, ["Ingredients (serves 6)"] = 6, ["## Zutaten f\195\188r 2 Personen:"] = 2 }) do
    local text, _, number = W.pasted(head .. "\n600 g beef\n3 onions")
    eq(text .. "|" .. tostring(number), "600 g beef\n3 onions|" .. want, head)
  end
  eq((W.pasted("ingredients for the dough:\n500 g flour")), "ingredients for the dough:\n500 g flour", "no number, no heading of that kind")

  -- She had 2 onions at home, bought 1 more for the pancakes, and changes her mind.
  start({ ["Lentil soup"] = "- 1 onion\n- 250 g lentils", Pasta = "- 1 onion\n- 500 g pasta", Pancakes = "- 1 onion\n- 1 kg potatoes" })
  run("dinners", { week = NEXT, tuesday = "Lentil soup", wednesday = "Pasta" })
  local shown_keys = { FH.amounts.read("onions").key, FH.amounts.read("lentils").key, FH.amounts.read("pasta").key }
  run("week_shop", { plan = plan(NEXT).id, items = { "250 g lentils", "500 g pasta" }, shown = shown_keys })
  take(adding(run("dinners", { week = NEXT, friday = "Pancakes" })))
  eq(panel("onion", NEXT), "[ ] 2 onions: left out, besides the 1 on the list, for Lentil soup, Pasta and Pancakes", "two of the three are not there")
  run("week_shop", { plan = plan(NEXT).id, items = { "2 onions" }, shown = shown_keys })
  truthy((" " .. shown() .. " "):find("3 onions", 1, true), "and so many are on the list then: " .. shown())

  -- In the shop, what is missing for later stands below the list, and what is over is one line.
  start({ Curry = "- 1 cauliflower\n- 4 carrots\n- rice\n- 400 ml coconut milk", Soup = "- 2 leeks\n- 1 celeriac\n- barley\n- stock" })
  take(adding(run("dinners", { week = THIS, friday = "Curry" })))
  run("dinners", { week = THIS, friday = "Soup", was_friday = "Curry" })
  local page = S.body_html(env())
  local fold, first, missing = page:find('id="shop-leftover-open">4 things no dinner needs any more<', 1, true), page:find('class="fh-buy"', 1, true), page:find("4 ingredients missing", 1, true)
  truthy(fold and first and missing and fold < first and first < missing, "one line, the list, and then the rest of the week")
  truthy(page:find('Look through them<span class="fh-sr-only">, what is missing for Wednesday to Sunday</span>', 1, true), "with the way to the list of them")

  -- Tonight's are tonight's: what Friday lacks is in a list of its own.
  start({ Curry = "- 2 onions\n- 4 carrots\n- rice\n- 400 ml coconut milk", Soup = "- 2 onions\n- 1 celeriac\n- barley\n- stock" })
  run("dinners", { week = THIS, tuesday = "Curry", friday = "Soup" })
  page = S.body_html(env())
  local own = page:match('<form id="need%-2026%-12%-22%-form".-</form>')
  truthy(own and own:find("2 onions", 1, true) and own:find("coconut milk", 1, true) and not own:find("celeriac", 1, true) and not own:find("4 onions", 1, true), "what tonight needs, and no more")
  local ticked, all = {}, {}
  for key in own:gmatch('name="shown%[%]" value="([^"]+)"') do
    all[#all + 1] = key
    if key ~= "rice" then ticked[#ticked + 1] = key end
  end
  local out = run("week_add", { from = "2026-12-22", to = "2026-12-22", shown = all, keys = ticked })
  truthy(out.message:find("Left out this time: rice.", 1, true), out.message)
  eq(out.offer.label, "Usually at home", "and asked whether it always is")
  local listed = " " .. shown() .. " "
  truthy(listed:find("2 onions", 1, true) and listed:find("4 carrots", 1, true) and not listed:find("rice", 1, true) and not listed:find("celeriac", 1, true), "only those are on the list: " .. listed)
  page = S.body_html(env())
  falsy(page:find('id="need-2026-12-22"', 1, true), "tonight is settled")
  truthy(page:find("4 ingredients missing", 1, true), "and Friday still lacks its own, the onions among them")

  -- Whoever writes "leftover" has it.
  start()
  falsy(run("dinners", { week = THIS, thursday = "leftover curry" }).offer, "no recipe is asked for")

  -- The last week of a dinner that comes back offers to go on, and so does the one after it.
  start()
  run("dinners", { week = THIS, friday = "Pizza every Friday" })
  local function goes_on(week) return W.body(env(nil, { week = week })):find("Go on for 12 more weeks", 1, true) ~= nil end
  eq(table.concat({ tostring(goes_on("2027-03-01")), tostring(goes_on("2027-03-08")), tostring(goes_on("2027-03-15")) }, " "), "false true true", "seen from December")
end

do -- Who cooks, and what a recipe needs without a day
  for typed, want in pairs({ ["Jonas cooks lentil soup"] = "lentil soup (Jonas cooks)", ["Lentil soup (Jonas)"] = "Lentil soup (Jonas cooks)", ["lentil soup, jonas cooks"] = "lentil soup (Jonas cooks)",
      ["Lentil soup (Jonas cooks)"] = "Lentil soup (Jonas cooks)", ["Lentil soup"] = "Lentil soup", ["Jonas cooks"] = "Jonas cooks", ["Lena and Jonas cook"] = "Lena and Jonas cook",
      ["Helga cooks goulash"] = "Helga cooks goulash", ["Lentil soup (spicy)"] = "Lentil soup (spicy)", ["Jonas cooks for the team"] = "Jonas cooks for the team" }) do
    eq((W.who_cooks(typed, env().people)), want, typed)
  end
  start({ ["Lentil soup"] = "- 250 g red lentils\n- 2 carrots\n- salt", ["Lemon cake"] = "- 200 g flour\n- 4 eggs" })
  eq(run("dinners", { week = THIS, friday = "Jonas cooks lentil soup" }).message:match("^[^%.]+"), "Dinner on Fri 25 Dec: Lentil soup (Jonas cooks)", "the cook stands behind the dish")
  local menu = W.body(env(nil, { week = THIS })):match('aria%-label="Who cooks%?".-</div>')
  truthy(menu and menu:find('aria%-pressed="true">Jonas'), "and is marked in the menu")
  truthy(menu and menu:find('aria%-label="Mira: cooks Lentil soup"'), "the others are one tap away")
  local box = run("capture", { text = "Dinner tomorrow Jonas cooks lentil soup" })
  truthy(box.message:find("Dinner on Wed 23 Dec: Lentil soup (Jonas cooks)", 1, true), box.message)
  box = run("capture", { text = "Dinner Sunday: raclette with Helga" })
  truthy(box.message:find("Dinner on Sun 27 Dec: raclette with Helga", 1, true) or box.message:find("Raclette with Helga", 1, true), "a guest leaves it a dinner: " .. box.message)

  start({ ["Lentil soup"] = "- 250 g red lentils\n- 2 carrots\n- salt", ["Lemon cake"] = "- 200 g flour\n- 4 eggs" })
  local out = run("shop_add", { text = "buy ingredients for lentil soup" })
  local listed = " " .. shown() .. " "
  truthy(listed:find("red lentils", 1, true) and listed:find("2 carrots", 1, true) and not listed:find("ingredients", 1, true), "typed on the Shopping page, too: " .. listed)
  truthy(out.message:find("Usually at home: salt", 1, true), out.message)
  run("undo_all", { ops = { out.undo } })
  out = run("shop_add", { text = "Lemon cake" })
  eq(out.offer and out.offer.label, "Add its 2 ingredients instead", "a name of a recipe")
  out = run(out.offer.op.op, out.offer.op)
  listed = " " .. shown() .. " "
  truthy(listed:find("4 eggs", 1, true) and not listed:lower():find("lemon cake", 1, true), "in its place: " .. listed)
  run(out.undo.op, out.undo)
  truthy(shown():lower():find("lemon cake", 1, true) and not shown():find("4 eggs", 1, true), "and one Undo brings the name back: " .. shown())
  run("shop_add", { text = "we have no more butter" })
  run("shop_add", { text = "we need to buy bin bags" })
  listed = " " .. shown() .. " "
  truthy(listed:lower():find("[ |]butter ") and listed:lower():find("[ |]bin bags ") and not listed:find("no more", 1, true) and not listed:find("need", 1, true), "whole sentences, too: " .. listed)
  out = run("shop_add", { text = "ingredients for lentl soup" })
  truthy(out.message:find("Nothing was added", 1, true) and out.offer.choices[1].label == "Lentil soup", "a slip is asked about: " .. out.message)

  out = run("recipe_add", { name = "Nut roll", meal = "snack", ingredients = "200 g walnuts", week = THIS })
  eq(out.offer and out.offer.label, "Put its ingredients on the list", "a cake is not planned")
  local page = W.body(env(nil, { recipes = "1" }))
  truthy(page:find("Onto the list: the ingredients of Nut roll", 1, true), "on the page of all recipes")
  local items = W.pasted("Serves 4\nPrep 10 min\nIngredients\n1 leek")
  falsy(items:find("Prep", 1, true), "a time is no ingredient: " .. items)

  start({ Soup = "- 1 onion", Pasta = "- 2 onions", Curry = "- 1 onion", Stew = "- 1 onion" })
  run("dinners", { week = NEXT, monday = "Soup", tuesday = "Pasta" })
  run("week_add", { week = NEXT, from = NEXT, to = "2027-01-03", shown = { "onion" }, keys = { "onion" } })
  run("dinners", { week = NEXT, wednesday = "Curry", thursday = "Stew" })
  local line = W.body(env(nil, { week = NEXT })):match("besides the [^<]+") or "no such line"
  falsy(line:find("for Pasta$"), "the two onions are not said to be for the pasta: " .. line)
end

do -- "Kellers for dinner Saturday": a dish, or who comes?
  start()
  local out = run("capture", { text = "Kellers for dinner Saturday" })
  eq(out.offer.choices[1].label, "They are guests", "asked beside the message")
  local create = mah.db.create_group
  mah.db.create_group = function(o) return { id = 9001, name = o.name } end
  local came = run(out.offer.choices[1].op.op, out.offer.choices[1].op)
  mah.db.create_group = create
  truthy(came.message:find("Kellers for dinner", 1, true) and came.message:find("26 Dec", 1, true), came.message)
  falsy(W.body(env(nil, { week = THIS })):find('value="Kellers"', 1, true), "the dish is off the plan")
end

H.finish()

-- Two tins and 400 ml of one thing are two lines, each for its own dinner -------------------------
do
  start({ ["Vegetable curry"] = "- 400 ml coconut milk", ["Thai curry"] = "- 2 tins of coconut milk" })
  run("dinners", { week = THIS, thursday = "Vegetable curry" })
  run("week_add", { week = THIS, from = TODAY, to = "2026-12-27" })
  run("dinners", { week = THIS, friday = "Thai curry" })
  run("week_add", { week = THIS, from = TODAY, to = "2026-12-27" })
  local said, page = {}, S.body_html(env())
  for li in page:gmatch("<li.-</li>") do
    local what, dish = li:match('fh%-buy__label">(.-)<'), li:match('fh%-buy__for">(.-)</span>')
    if what then said[#said + 1] = what .. " = " .. tostring(dish) end
  end
  table.sort(said)
  eq(table.concat(said, " | "), "2 tins of coconut milk = Thai curry Fri | 400 ml coconut milk = Vegetable curry Thu", "each line says its dinner")
  take(run("dinners", { week = THIS, friday = "" }).offer.op)
  eq(shown(), "400 ml coconut milk", "the tins go, and do not become a second 400 ml")
end

-- Tonight's soup takes the carrots of a later curry: both numbers are said ------------------------
do
  start({ ["Vegetable curry"] = "- 2 carrots", ["Lentil soup"] = "- 250 g red lentils\n- 2 carrots" })
  run("dinners", { week = THIS, thursday = "Vegetable curry" })
  run("week_add", { week = THIS, from = TODAY, to = "2026-12-27" })
  local soup = run("dinners", { week = THIS, tuesday = "Lentil soup" })
  truthy(soup.message:find("Not on the list for tonight: 250 g red lentils. 1 more for the other dinners of this week.", 1, true), soup.message)
end

-- The words of recipes from everywhere -------------------------------------------------------------
do
  local Q, L = FH.amounts, FH.shelves
  for _, one in ipairs({ { "3 garlic cloves", "garlic", 1 }, { "1 clove of garlic", "garlic", 1 }, { "2 garlic cloves, crushed", "garlic", 1 }, { "a knob of butter", "butter", 3 },
    { "a pinch of salt", "salt", 4 }, { "1-2 chillies", "chilli", 1 }, { "400 g chopped tomatoes", "chopped tomato", 4 }, { "3 tomatoes, chopped", "tomato", 1 } }) do
    eq(Q.read(one[1]).key .. " " .. L.of(one[1]), one[2] .. " " .. one[3], one[1])
  end
end

-- Three letters of the only recipe that begins so --------------------------------------------------
do
  local all = { { name = "Pasta with tomato sauce" }, { name = "Lentil soup" }, { name = "Lemon chicken" } }
  local function near(dish) local out = {} for i, one in ipairs(W.near(dish, all)) do out[i] = one.name end return table.concat(out, ", ") end
  eq(near("pas") .. " / " .. near("le") .. " / " .. near("lem") .. " / " .. near("zit"), "Pasta with tomato sauce /  / Lemon chicken / ", "and nothing where it is anybody's guess")
end

-- Who can hardly cook that evening ---------------------------------------------------------------
do
  local p = env().people[3]
  local function busy(title, from, to, extra)
    local item = { rule = "event_date", date = TODAY, title = title, time = from, time_to = to, owner_id = 503 }
    for k, v in pairs(extra or {}) do item[k] = v end
    return W.busy_cook(env(), { item }, TODAY, p)
  end
  eq(busy("Late shift", "13:30"), "13:30 Late shift", "at work")
  eq(busy("Judo", "17:00", "18:00"), "17:00 Judo", "at a course")
  eq(busy("Late shift"), "Late shift", "without a time")
  eq(busy("Early shift", "06:00"), nil, "home by then")
  eq(busy("Night shift", "21:00", "06:00"), nil, "eats before it")
  eq(busy("Dentist", "15:00", "15:30"), nil, "back in time")
  eq(busy("Judo", "17:00", "18:00", { owner_id = 502 }), nil, "somebody else's")
  eq(busy("Judo", "17:00", "18:00", { skipped = true }), nil, "not this time")
end
