-- What the form of a recipe has for reading one (src/64-recipe-form.lua): which buttons there are, the line about what was
-- read with its fields as data, the others on the page, and a save that takes the reading and the papers along.
-- tests/e2e/read-recipes.spec.ts fills in the same form in a browser.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local K = dofile("tests/lua/kitchen.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local W, N, R = FH.week, FH.readings, FH.read
local host = K.host

local function form(query)
  query = query or {}
  if not (query.change or query.week) then query.recipes = "1" end
  local env = K.env(query)
  return W.body(env), env
end
-- What the line hands over to the script.
local function data_of(html)
  local data = html:match('data%-fh%-reading="([^"]*)"')
  return data and mah.json.decode((data:gsub("&quot;", '"'):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&amp;", "&")))
end
local function line_of(html) return K.words(html:match('id="recipe%-read".-data%-fh%-keep') or "") end
local function reading(more)
  local e = { kind = "recipe", n = 1, title = "Goulash", lines = { "500 g beef", "3 onions" }, steps = "Cook it.", servings = 4, prep_minutes = 20, course = "main" }
  for k, v in pairs(more.entry or {}) do e[k] = v or nil end
  local r = { kind = "recipe", entries = { e }, files = more.files, also = more.also, suggested = more.suggested, from_page = more.from_page, key = more.key }
  return N.create(K.env(), r)
end

-- ---------------------------------------------------------------------------
-- Which ways there are
-- ---------------------------------------------------------------------------
do -- "Read it from its link" in the message that a recipe is saved leads to the form, which reads at once.
  K.start()
  local function saved(name) return FH.actions.OPS.recipe_add({ name = name, link = "https://example.org/" .. name, ingredients = "" }, K.env()) end
  local out = saved("satay")
  eq(out.offer.choices[1].label, "Read it from its link", "")
  local id = FH.actions.OPS.dinner_page(out.offer.choices[1].op, K.env()).goto_url:match("[?]change=(%d+)&from=link#change$")
  truthy(form({ change = id, from = "link" }):find('>Read it from its link', 1, true), "")
  truthy(form({ change = id, from = "link" }):find("data-fh-read-now", 1, true), "it is pressed for her")
  falsy(form({ change = id }):find("data-fh-read-now", 1, true), "but not when she only comes to change it")
  mah.http = nil
  eq(saved("rice").offer.label, "Plan it", "nothing of it where no page can be read")
  -- An address that was pasted where an AI reads.
  K.start()
  truthy(form({ recipes = "1", link = "https://example.org/satay" }):find('value="https://example.org/satay"', 1, true), "stands in the field for a link")
  falsy(form({ recipes = "1", link = "javascript:alert(1)" }):find("javascript", 1, true), "if it is an address")
end
do
  K.start({ Pancakes = "2 eggs\n1 onion" })
  local html, env = form()
  truthy(html:find('<summary class="fh-btn">From a link</summary>', 1, true) and html:find(">From a photo or PDF, with AI</button>", 1, true), "both ways above the form")
  truthy(html:find('data%-fh%-from="recipe%-form".-<form id="recipe%-form"'), "above it, and not in it")
  truthy(env.reads, "the page loads the second script")
  truthy(html:find('data-fh-read-name', 1, true) and html:find("data-fh-read-text", 1, true) and html:find("data-fh-seen", 1, true), "and has a place for the rest")
  falsy(html:find("data-fh-reading", 1, true), "nothing was read yet")

  host.agent.status = { available = true, images = true, pdf = false }
  truthy(form():find(">From a photo, with AI</button>", 1, true), "a model that reads no PDF")
  host.agent.status = { available = true, images = false, pdf = false }
  html = form()
  falsy(html:find("From a photo", 1, true), "a model that reads only text")
  truthy(html:find("data-fh-read-name", 1, true), "still suggests")

  host.agent.status = { available = false, reason = "off", images = true, pdf = true }
  html, env = form()
  truthy(html:find(">From a link</summary>", 1, true) and env.reads, "a link needs no AI")
  falsy(html:find("AI", 1, true), "and nothing else is offered, nor is the word there")

  mah.http = nil
  html, env = form()
  falsy(html:find("data-fh-from", 1, true) or html:find("From a link", 1, true) or env.reads, "without both the page is as ever")

  K.start()
  local reader = K.env({ recipes = "1" })
  reader.can_write = false
  falsy(W.body(reader):find("data-fh-from", 1, true), "a reader has none of it")
end

-- The link she typed as a dinner.
do
  K.start()
  mah.db.create_note({ name = "Week", note_type_id = K.tax.notes.week_plan, meta = FH.json.encode({ week_of = K.THIS, dinners = { wednesday = "https://example.org/best-goulash" } }) })
  local query = { week = K.THIS, write = "https://example.org/best-goulash" }
  local html = form(query)
  truthy(html:find('id="recipe-from-link" open', 1, true) and html:find('name="address" type="text" value="https://example.org/best-goulash"', 1, true), "stands in the field for the address")
  truthy(html:find("data-fh-guessed", 1, true), "the name in the address is a guess")
  falsy(html:find("Copy the ingredients from that page", 1, true), "nothing is to be copied before it was tried")
  mah.http = nil
  truthy(form(query):find("Copy the ingredients from that page", 1, true), "where the hub cannot open it, it says so as ever")
end

-- ---------------------------------------------------------------------------
-- What was read
-- ---------------------------------------------------------------------------
do
  K.start({ Pancakes = "2 eggs" })
  local r = reading({ files = { { name = "a.jpg", kind = "image" }, { name = "b.jpg", kind = "image" } }, key = "abc", also = { "Potato salad", "Pancakes" } })
  local html = form({ read = r.id })
  truthy(html:find('id="week-recipe" open', 1, true), "the form is open")
  local says = line_of(html)
  truthy(says:find("Read by AI from your 2 photos. Compare the amounts, then save.", 1, true), "it says from what: " .. says)
  truthy(says:find("Also on it: Potato salad. You can read that one once this one is saved.", 1, true), "the other one, and not the one she has: " .. says)
  local data = data_of(html)
  eq(data.fields.ingredients .. "|" .. data.fields.servings .. "|" .. data.fields.prep_minutes .. "|" .. data.fields.meal .. "|" .. data.says .. "|" .. data.key .. "|" .. data.files, "500 g beef\n3 onions|4|20|dinner|read by AI|abc|2", "the fields as the form has them")
  truthy(html:find('name="read" value="' .. r.id .. '" data-fh-keep disabled', 1, true), "it goes along once it is filled in")

  local function told(more) return line_of(form({ read = reading(more).id })) end
  truthy(told({ files = { { name = "a.pdf", kind = "pdf" } } }):find("from your PDF.", 1, true), "a PDF")
  truthy(told({ files = { { name = "a.jpg", kind = "image", resource = 700 } } }):find("from its photo.", 1, true), "the photo of a recipe")
  truthy(told({ entry = { website = "https://example.org/x" } }):find("Read by AI from the page.", 1, true), "a page")
  truthy(told({}):find("Read by AI from the text you pasted.", 1, true), "a text")
  local plain = form({ read = reading({ from_page = true, entry = { website = "https://example.org/x", servings = false } }).id })
  truthy(line_of(plain):find("Filled in from the page. Look it over, then save. It does not say for how many it is.", 1, true), "without an AI: " .. line_of(plain))
  falsy(plain:find("fh-from__read fh-ai", 1, true) or data_of(plain).says, "and without its mark")
  truthy(told({ suggested = true, entry = { servings = false } }):find("Suggested by an AI, not tried yet. Look it over, then save.", 1, true), "a suggestion")
  local nuts = told({ entry = { lines = { "200 g peanuts" } } })
  truthy(nuts:find("Allergy,", 1, true) and nuts:find("no mark is no guarantee", 1, true), "what is in it for Theo, and that it is no check: " .. nuts)
  truthy(told({ entry = { lines = false } }):find("There were no ingredients to be read.", 1, true), "a card with steps alone")

  falsy(form({ read = "nonsense" }):find("data-fh-reading", 1, true), "an address that names none")
  local letter = N.create(K.env(), { kind = "letter", entries = {} })
  falsy(form({ read = letter.id }):find("data-fh-reading", 1, true), "or a letter")
  falsy(W.body(K.env({ recipes = "1", read = r.id }, nil, { userId = 12, username = "jonas", role = "editor" })):find("data-fh-reading", 1, true), "nobody else sees it")
end

-- Whatever it says, it is text.
do
  K.start()
  local bad = '"><script>alert(1)</script>'
  local html = form({ read = reading({ entry = { title = bad, lines = { bad }, steps = bad }, also = { bad } }).id })
  falsy(html:find("<script>", 1, true), "nothing that was read is markup")
  eq(data_of(html).fields.name, bad, "and the fields have it as it is")
end

-- ---------------------------------------------------------------------------
-- A recipe that is there without ingredients
-- ---------------------------------------------------------------------------
do
  K.start({ Stew = "", Curry = { text = "From [example.org](https://example.org/curry)" }, Mystery = "", Pancakes = "2 eggs" })
  local stew = K.named("Stew").id
  local photo = K.file("image/jpeg", stew)
  local html = form({ change = tostring(stew) })
  truthy(html:find(">Read it from its photo with AI</button>", 1, true) and html:find("{&quot;resources&quot;:[" .. photo .. "]}", 1, true), "one that is only a photo")
  falsy(html:find("data-fh-read-name", 1, true) or html:find("data-fh-read-files", 1, true), "is not made up from its name")
  local card = K.file("application/pdf", stew, "card.pdf")
  truthy(form({ change = tostring(stew) }):find("Read it from its photos with AI", 1, true) and card, "with a PDF beside it")
  html = form({ change = tostring(K.named("Curry").id) })
  truthy(html:find(">Read it from its link</button>", 1, true) and html:find("example.org/curry&quot;}", 1, true), "one that is only a link")
  truthy(html:find("From a photo or PDF, with AI", 1, true) and not html:find("data-fh-read-name", 1, true), "or from a photo she has of it")
  html = form({ change = tostring(K.named("Mystery").id) })
  truthy(html:find("data-fh-read-name", 1, true) and html:find("From a link", 1, true), "only a name: every way there is")
  falsy(form({ change = tostring(K.named("Pancakes").id) }):find("data-fh-from", 1, true), "one with ingredients is changed as ever")

  local r = reading({ files = { { name = "photo.jpg", kind = "image", resource = photo } } })
  html = form({ change = tostring(stew), read = r.id })
  truthy(html:find('id="recipe%-' .. stew .. '%-form".-data%-fh%-reading'), "the line stands in the form of that recipe")
  local saved = K.run("recipe_change", { id = stew, ingredients = "500 g beef\n3 onions", was_ingredients = "", servings = "4", was_servings = "", read = r.id })
  eq(saved.message, "Stew saved. It is for 4. 2 ingredients: 500 g beef and 3 onions.", "saved")
  eq(N.get(K.env(), r.id).state, "saved", "and the reading with it")
  K.take(saved.undo)
  eq(N.get(K.env(), r.id).state .. "|" .. K.named("Stew").description, "open|", "both are as before")
end

-- ---------------------------------------------------------------------------
-- Saving it
-- ---------------------------------------------------------------------------
do
  K.start({ Pancakes = "2 eggs" })
  local r = reading({ files = { { name = "a.pdf", kind = "pdf" } }, key = "abc", also = { "Potato salad", "Pancakes" } })
  local paper, photo = K.file("application/pdf", nil, "goulash.pdf"), K.file("image/jpeg")
  local saved = K.run("recipe_add", { name = "Goulash", ingredients = "500 g beef", servings = "4", read = r.id, file_ids = { tostring(paper) }, fresh_files = { tostring(paper) }, resource_ids = { photo }, fresh = { photo } })
  eq(saved.message, "Recipe saved: Goulash, with its photo and its PDF. 1 ingredient: 500 g beef.", "the paper is kept with it")
  local note = K.named("Goulash")
  truthy(host.files[1].on[note.id] and host.files[2].on[note.id], "both files")
  local next_one = form({ read = r.id })
  falsy(next_one:find("data-fh-reading", 1, true), "the form is empty again")
  truthy(next_one:find('id="recipe%-next".-Also on it: Potato salad%..->Read Potato salad with AI</button>') and next_one:find("{&quot;key&quot;:&quot;abc&quot;,&quot;which&quot;:&quot;Potato salad&quot;}", 1, true), "what else was on the page comes next")
  local back = K.take(saved.undo)
  eq(tostring(back.message) .. #host.files .. tostring(K.named("Goulash")), "Undone.0nil", "and all of it goes again")
  eq(N.get(K.env(), r.id).state, "open", "with the reading there to be put right")
  eq(K.run("recipe_add", { name = "Soup", ingredients = "1 leek" }).undo.op, "recipe_undo", "a recipe she typed has the undo it always had")

  local page = reading({ from_page = true, also = { "Potato salad" }, entry = { website = "https://example.org/two" } })
  K.run("recipe_add", { name = "Goulash", ingredients = "500 g beef", read = page.id })
  local html = form({ read = page.id })
  truthy(html:find(">Read Potato salad</button>", 1, true), "from a page the hub reads itself, without the word")
  local text = reading({ also = { "Potato salad" } })
  K.run("recipe_change", { id = K.named("Soup").id, servings = "2", read = text.id })
  html = form({ read = text.id })
  truthy(html:find("Also on it: Potato salad.", 1, true) and not html:find("Read Potato salad", 1, true), "a pasted text is not kept, so it is only named")
end

-- ---------------------------------------------------------------------------
-- What the hub can use of a pasted text, and one of several on a page
-- ---------------------------------------------------------------------------
do
  K.start()
  local function reads(text) return select(2, K.call("api/recipe-page", { text = text })).found end
  eq(reads("500 g beef\n3 onions\n\nMethod\nFry the onions slowly. Add the beef and leave it alone for two hours, stirring now and then."), true, "a list with the steps below it")
  eq(reads("flour, butter, sugar, 2 eggs, vanilla, baking powder, a pinch of salt, 100 ml milk, chocolate chips, walnuts and icing sugar"), true, "one line of things")
  eq(reads("1 tin of chopped tomatoes (the good ones from the market, about 400 g)"), true, "a long line about one thing")
  eq(reads("Hi Mira, for the goulash you fry the onions slowly. Then the beef goes in, about a pound, and paprika. Leave it for two hours."), false, "a message that tells it")
  eq(reads("Fry the onions slowly in butter until they are soft and golden, which takes longer than you think, and add the beef in small lots so that it browns"), false, "a sentence that goes on")
  eq(reads("Method\n"), true, "a word is a thing")
  eq(reads(""), false, "nothing")

  local two = '<script type="application/ld+json">[{"@type":"Recipe","name":"Goulash","recipeIngredient":["500 g beef"]},{"@type":"Recipe","name":"Potato salad","recipeIngredient":["1 kg potatoes"]}]</script>'
  host.pages["https://example.org/two"] = { body = two }
  local _, first = K.call("api/recipe-page", { link = "https://example.org/two" })
  eq(first.fields.name .. "|" .. first.also[1], "Goulash|Potato salad", "the first of two")
  local _, other = K.call("api/recipe-page", { link = "https://example.org/two", which = "potato salad" })
  eq(other.fields.name .. "|" .. other.fields.ingredients .. "|" .. other.also[1], "Potato salad|1 kg potatoes|Goulash", "and the other one by its name")
end

eq(R.status().available, true, "")
H.finish()
