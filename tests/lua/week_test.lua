-- Unit tests for the Week page: reading recipes, one line per ingredient, the
-- week plan notes, and the page rendered from canned rows. tests/e2e/week.spec.ts
-- checks the same page against a real server.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local W = FH.week

local tax = { groups = {}, notes = {}, resources = {}, default_resource_category = 1 }
-- Tables, not locals: the host's Lua loses what is assigned to an outer local after an error.
local ids = { next = 10 }
for _, spec in ipairs(FH.carriers) do
  tax[({ group = "groups", note = "notes", resource = "resources" })[spec.kind]][spec.key] = ids.next
  ids.next = ids.next + 1
end

-- Reading a recipe -------------------------------------------------------------
local function ing(text, blocks) return table.concat(W.ingredients({ description = text, blocks = blocks }), "|") end

eq(ing("## Ingredients\n\n- 250 g lentils\n- 2 carrots\n\n## Steps\n\n- Cook.\n1. Eat."), "250 g lentils|2 carrots", "bullets under the heading")
eq(ing("# Zutaten\r\n* 1 Zwiebel\r\n* Salz\r\n# Zubereitung\r\n* Kochen"), "1 Zwiebel|Salz", "German headings and CRLF")
eq(ing("## Ingredients\n### Dough\n- flour\n### Sauce\n- tomatoes\n## Method\n- mix"), "flour|tomatoes", "sub-headings stay inside")
eq(ing("**Ingredients:**\n- flour\n\nFor the sauce:\n- tomatoes\n\n**Method**\n- mix"), "flour|tomatoes", "bold and colon headings")
eq(ing("Ingredients\n\n- 500 g mince\n\nFor the bechamel\n\n- 50 g butter\n- For the top\n- parmesan\n\nMethod\n\n- For the best result wait"), "500 g mince|50 g butter|parmesan", "a group needs no colon")
eq(ing("Zutaten\n\n500 g Hack\nF\195\188r die So\195\159e\n50 g Butter\nFor the sauce 2 onions\n\nZubereitung"), "500 g Hack|50 g Butter|For the sauce 2 onions", "nor in German, and an amount makes it an ingredient")
eq((W.ingredients_typed({ description = "## Ingredients\n- 500 g mince\n- For the bechamel\n- 50 g butter", blocks = {} })), "500 g mince\n\nFor the bechamel:\n50 g butter", "and it stays one when the recipe is corrected")
eq(ing("Ingredients\n\nflour\n2 eggs\n\nSteps\n\nMix it all."), "flour|2 eggs", "lines without bullets under a bare heading")
eq(ing("A family classic.\n\n- 3 eggs\n- milk\n\n1. Whisk.\n\n- Tip: use a pan"), "3 eggs|milk", "without a heading, the list before the steps")
eq(ing("## Steps\n- Whisk\n- Fry"), "", "steps alone are no ingredients")
eq(ing("Grandma knows."), "", "no list, no ingredients")
eq(ing(""), "", "an empty recipe")
eq(ing("## Ingredients\n- [ ] **2** [eggs](https://example.org)\n- [x] salt &amp; pepper\n- Topping:\n  - parsley"),
  "2 eggs|salt & pepper|parsley", "Markdown, tick boxes and group labels")
eq(ing("", { { type = "todos", content = { items = { { id = "a", label = "2 leeks" }, { id = "b", label = "cream" } } } } }),
  "2 leeks|cream", "a to-do block counts")
eq(ing("## Ingredients\n- rice", { { type = "text", content = { text = "## Ingredients\n- rice" } },
  { type = "heading", content = { text = "Ingredients for the sauce", level = 2 } },
  { type = "todos", content = { items = { { id = "a", label = "curry" } } } } }), "rice|curry", "the first text block is not read twice")

-- One line per ingredient ------------------------------------------------------
local function lines(...)
  local recipes = {}
  for i, items in ipairs({ ... }) do recipes[i] = { name = "R" .. i, items = items } end
  local out = {}
  for _, line in ipairs(W.combine(recipes)) do out[#out + 1] = line.text .. " <" .. table.concat(line.from, "+") .. ">" end
  return table.concat(out, " | ")
end
eq(lines({ "1 onion", "2 carrots" }, { "1 onion", "2 carrots", "rice" }), "2 onions <R1+R2> | 4 carrots <R1+R2> | rice <R2>", "amounts add up")
eq(lines({ "200 g flour" }, { "300g flour" }), "500 g flour <R1+R2>", "the same unit, written together or not")
eq(lines({ "2 tins of tomatoes" }, { "1 tin tomatoes" }), "3 tins of tomatoes <R1+R2>", "singular and plural units")
eq(lines({ "200 g flour" }, { "2 tbsp flour" }), "200 g and 2 tbsp flour <R1+R2>", "different units keep both amounts")
eq(lines({ "1/2 lemon" }, { "1 lemon" }), "1.5 lemons <R1+R2>", "fractions add up, too")
eq(lines({ "parmesan" }, { "50 g parmesan" }), "50 g parmesan and some more <R1+R2>", "nobody's part is lost")
eq(lines({ "200 g carrots" }, { "2 carrots" }, { "2 carrots" }), "200 g and 4 carrots <R1+R2+R3>", "what cannot be added is said one after the other")
eq(lines({ "onion" }, { "2 onions" }, { "1 onion" }), "3 onions and some more <R1+R2+R3>", "and reads like no sum")
eq(lines({ "1 kg flour" }, { "Flour 500g" }), "1.5 kg flour <R1+R2>", "kilos and grams, in front and behind")
eq(lines({ "Onions" }, { "onion" }), "Onions <R1+R2>", "no amounts, one name")
eq(lines({ "1 onion, finely chopped" }, { "3 onions" }), "4 onions <R1+R2>", "a preparation is not another ingredient")
eq(lines({ "1 onion, finely chopped" }), "1 onion, finely chopped <R1>", "a single line stays as it was written")
eq(lines({ "salt, pepper" }, { "salt" }), "salt, pepper <R1> | salt <R2>", "a comma can also separate two things")
eq(lines({ "0,5 l milk" }, { "0.5 l milk" }), "1 l milk <R1+R2>", "decimal comma")

-- Week plans -------------------------------------------------------------------
local plan = function(id, week_of, dinners) return { id = id, name = "p" .. id, meta = { week_of = week_of, dinners = dinners } } end
do
  local d = W.dinners({ plan(9, "2026-12-21", { monday = "Late", tuesday = "Soup" }), plan(3, "2026-12-23", { monday = "First", friday = " " }) })
  eq(d["2026-12-21"], "First", "of two notes for one week the older one wins")
  eq(d["2026-12-22"], "Soup", "and the other one fills the gaps")
  eq(d["2026-12-25"], nil, "blank is no dinner")
  eq(next(W.dinners({ { id = 1, meta = {} }, { id = 2, meta = { week_of = "soon", dinners = { monday = "x" } } } })), nil, "a broken plan is skipped")
end
do
  local rows = { { name = "A" }, { name = "B" }, { name = "C" }, { name = "D" } }
  local function ideas(dinners, monday)
    local names = {}
    for i, row in ipairs(W.ideas(rows, dinners, { monday = monday or "2026-12-21", today = "2026-12-22" })) do names[i] = row.name .. (row.near and row.near:sub(9) or "") end
    return table.concat(names, ",")
  end
  eq(ideas({ ["2026-12-22"] = "a", ["2026-12-10"] = "B", ["2026-12-01"] = "C" }), "D,C,B10,A22", "ideas: longest ago first, and what is planned behind them")
  eq(ideas({ ["2026-12-15"] = "A", ["2026-12-14"] = "B", ["2027-01-03"] = "C", ["2027-01-04"] = "D" }), "D04,C03,B14,A15", "two weeks back and three on, the further away the better")
  eq(ideas({ ["2026-12-20"] = "A", ["2026-12-25"] = "A", ["2026-12-27"] = "A", ["2027-01-01"] = "A" }), "B,C,D,A25", "the next one that is planned counts")
  eq(ideas({ ["2026-12-20"] = "A", ["2026-12-21"] = "B", ["2026-12-24"] = "C" }, "2026-12-28"), "D,A20,B21,C24", "for the next week from its own days")
end

eq(W.monday_of("2027-01-03", "2026-12-22"), "2026-12-28", "any day of a week opens it")
for _, bad in ipairs({ "2026-13-01", "x", "", "0000-01-01", "9999-12-31", "2026-12-28T00:00" }) do
  eq(W.monday_of(bad, "2026-12-22"), "2026-12-21", "invalid week: " .. bad)
end
eq(W.monday_of(nil, "2026-12-27"), "2026-12-21", "Sunday still opens its own week")
eq(W.title("2026-12-21", "2026-12-22"), "This week, 21 to 27 December", "title, this week")
eq(W.title("2026-12-28", "2026-12-22"), "Next week, 28 December to 3 January 2027", "title across the year")

-- A small host: notes in a table, and just enough MRQL -------------------------
local small, asked = { notes = {} }, { n = 0 }
local function add(id, type_key, name, meta, extra)
  local n = { id = id, noteTypeId = tax.notes[type_key], name = name, meta = meta or {}, entity_type = "note" }
  for k, v in pairs(extra or {}) do n[k] = v end
  small.notes[#small.notes + 1] = n
  return n
end
local function find(id) for i, n in ipairs(small.notes) do if n.id == id then return n, i end end end
local P = dofile("tests/lua/jsonparse.lua")
local trips = {}
local people = {
  { id = 501, name = "Mira Example", entity_type = "group", categoryId = tax.groups.person, meta = {} },
  { id = 502, name = "Lena <b>Example</b>", entity_type = "group", categoryId = tax.groups.person, meta = {} },
}
mah = {
  get_setting = function() end,
  html_escape = function(s) return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;")) end,
  log = function() end,
  kv = { get = function() return 7 end },
  json = { encode = function(v) return FH.json.encode(v) end },
  db = {
    mrql_query = function(q)
      asked.n = asked.n + 1
      if q:find("category = " .. tax.groups.person, 1, true) then return { items = people } end
      if q:find("category = " .. tax.groups.trip .. " ", 1, true) then return { items = trips } end
      local out = {}
      local kind = tonumber((q:match("noteType = (%d+)")))
      local from, to = q:match('meta%.week_of >= "(.-)" AND meta%.week_of < "(.-)"')
      local id = tonumber((q:match("AND id = (%d+)")))
      for _, n in ipairs(small.notes) do
        local ok = (kind and n.noteTypeId == kind) or (id and n.id == id)
        if from then ok = ok and n.meta.week_of >= from and n.meta.week_of < to or false end
        if q:find("name = ", 1, true) then ok = ok and q:lower():find('name = "' .. n.name:lower() .. '"', 1, true) or false end
        if q:find("meta.done_on", 1, true) then ok = ok and n.meta.done_on ~= nil or false end
        if q:find("meta.due IS NULL", 1, true) then ok = ok and n.meta.due == nil or false end
        if q:find("meta.due <", 1, true) then ok = ok and n.meta.due ~= nil or false end
        if ok then out[#out + 1] = n end
      end
      return { items = out }
    end,
    query_notes = function(f)
      local out = {}
      for _, n in ipairs(small.notes) do
        if f.note_type_id and n.noteTypeId == f.note_type_id or f.mrql and (f.mrql .. " "):find("id = " .. n.id .. " ", 1, true) then out[#out + 1] = n end
      end
      return out
    end,
    create_note = function(o)
      return add(900 + #small.notes, "week_plan", o.name, P.decode(o.meta))
    end,
    patch_note = function(id, o)
      find(id).meta = P.decode(o.meta)
      return find(id)
    end,
  },
}
H.transactions(mah.db, small, { "notes" })
local RECIPE = "## Ingredients\n- 1 onion\n- 2 carrots\n## Steps\n1. Cook."
add(1, "recipe", "Lentil soup", {}, { description = RECIPE })
add(2, "recipe", "Pancakes", {}, { description = "## Ingredients\n- 2 eggs\n- 1 onion" })
add(3, "recipe", "Mystery", {}, { description = "Just know it." })
add(20, "todo", "Sort the cellar", { status = "open" })
add(21, "todo", "Litter box", { status = "open", due = "2026-12-22", repeats = "daily" })
add(22, "todo", "Library <i>books</i>", { status = "open", due = "2026-12-19" }, { ownerId = 502 })
add(23, "todo", "Booked", { status = "done", done_on = "2026-12-22" }, { ownerId = 501 })
add(30, "shopping_list", "Shopping", {}, { blocks = { { type = "todos",
  content = { items = { { id = "a", label = "2 carrots" }, { id = "b", label = "eggs" } } }, state = { checked = { "b" } } } } })

local function env(today, query, can_write)
  return { tax = tax, today = today, query = query or {}, can_write = can_write ~= false, people = {
    { id = 502, name = "Lena <b>Example</b>", short = "Lena" }, { id = 501, name = "Mira Example", short = "Mira" } } }
end
-- What an op answers, or its refusal.
local function done(good, r) if not good then error(r, 0) end return r end
local function op(name, args, today) return done(H.op(name, args, env(today or "2026-12-22"))) end
local function plans()
  local out = {}
  for _, n in ipairs(small.notes) do if n.noteTypeId == tax.notes.week_plan then out[#out + 1] = n end end
  return out
end

-- What a dinner line says, without the panel behind its dots.
local function said(html)
  local out = {}
  local text_in = html:gsub('<div class="fh%-need"><p>', '<p class="fh-dinner">')
  for text in text_in:gmatch('<p class="fh%-dinner[^>]*>(.-)</p>') do
    out[#out + 1] = (text:gsub("<[^>]+>", ""))
  end
  return table.concat(out, " / ")
end

-- The dinners op ---------------------------------------------------------------
do
  local first = op("dinners", { week = "2026-12-24", tuesday = "lentil SOUP", friday = " Fish  fingers " })
  eq(first.message, "2 dinners saved. No recipe yet: Fish fingers.", "several dinners at once")
  eq(#plans(), 1, "the first dinner creates the note")
  local note = plans()[1]
  eq(note.name, "Week of 21 December 2026", "the note's name")
  eq(note.meta.week_of, "2026-12-21", "the note belongs to the Monday")
  eq(note.meta.dinners.tuesday, "Lentil soup", "a recipe's own spelling is kept")
  eq(note.meta.dinners.friday, "Fish fingers", "free text is tidied")

  local one = op("dinners", { week = "2026-12-21", friday = "Pancakes" })
  eq(one.message, "Dinner on Fri 25 Dec: Pancakes.", "one dinner is named")
  eq(#plans(), 1, "never a second note for a week")
  op("dinners", one.undo)
  eq(plans()[1].meta.dinners.friday, "Fish fingers", "undo puts the old dinner back")
  eq(plans()[1].meta.dinners.tuesday, "Lentil soup", "and leaves the others alone")

  -- Someone else changed Friday while the form was open.
  op("dinners", { week = "2026-12-21", tuesday = "Pancakes", was_tuesday = "Lentil soup", friday = "", was_friday = "" })
  eq(plans()[1].meta.dinners.friday, "Fish fingers", "a day left alone in the form keeps the newer plan")
  eq(op("dinners", { week = "2026-12-21", tuesday = "Pancakes" }).undo, nil, "a second tap changes nothing")

  small.notes[#small.notes + 1] = { id = 990, noteTypeId = tax.notes.week_plan, entity_type = "note", name = "copy",
    meta = { week_of = "2026-12-21", dinners = { friday = "Copy", sunday = "Roast" } } }
  local gone = op("dinners", { week = "2026-12-21", friday = "" })
  eq(gone.message, "No dinner planned for Fri 25 Dec any more.", "clearing says so")
  eq(W.dinners(plans())["2026-12-25"], nil, "a cleared dinner does not come back from a copy")
  eq(W.dinners(plans())["2026-12-27"], "Roast", "the copy's other days stay")
  op("dinners", { week = "2026-12-21", sunday = "" })
  falsy(pcall(op, "dinners", { week = "nonsense", monday = "x" }), "a bad week is refused")
  op("dinners", { week = "2026-12-21", tuesday = "Lentil soup", wednesday = "Pancakes", thursday = "Mystery", saturday = "Fish <u>fingers</u>" })
end

-- Dinner on the hub ------------------------------------------------------------
do
  local e = env("2026-12-22")
  -- The hub has read who is away already.
  e.away_rows = {}
  asked.n = 0
  local today, tomorrow = W.dinner_html(e, "2026-12-22"), W.dinner_html(e, "2026-12-23")
  truthy(today:find('href="/note?id=1"', 1, true), "tonight links to the recipe")
  truthy(tomorrow:find("Pancakes", 1, true), "and tomorrow is there too")
  eq(asked.n, 2, "both days cost two queries")
  asked.n = 0
  W.dinner_html(env("2026-12-22"), "2026-12-22")
  eq(asked.n, 3, "and one more on the Shopping page, for who is away")
  local none = W.dinner_html(env("2026-12-14"), "2026-12-14")
  truthy(none:find("/week?week=2026-12-14#dinners", 1, true), "nothing planned today links to the page")
  eq(W.dinner_html(env("2026-12-14"), "2026-12-15"), "", "nothing planned tomorrow says nothing")
  eq(W.dinner_html(env("2026-12-14", nil, false), "2026-12-14"), "", "a reader gets no link")
  -- The panel of the Week page behind the dots, here as there.
  for _, part in ipairs({ 'id="dinner-tuesday"', 'data-fh-form="dinners"', ">No dinner</button>", "Move to another day", "Next week" }) do
    truthy(today:find(part, 1, true), "tonight's dinner can be changed there: " .. part)
  end
  truthy(tomorrow:find('id="dinner-wednesday"', 1, true), "and tomorrow's")
  eq(select(2, (today .. tomorrow):gsub('<datalist id="fh%-recipes">', "")), 1, "the names of the recipes once")
  truthy(none:find('id="dinner-monday"', 1, true), "or one be chosen")
  local read = W.dinner_html(env("2026-12-22", nil, false), "2026-12-22")
  truthy(read:find("Lentil soup", 1, true) and not read:find("fh-pop", 1, true), "but not by a reader")
end

-- The page ---------------------------------------------------------------------
do
  local html = W.body(env("2026-12-22"))
  truthy(html:find("This week, 21 to 27 December", 1, true), "title")
  falsy(html:find("<i>books", 1, true) or html:find("<u>fingers", 1, true) or html:find("<b>Example", 1, true), "names are escaped")
  local _, litter = html:gsub(">Litter box</a>", "")
  eq(litter, 1, "a job of every day stands once, above the week")
  truthy(html:match('fh%-week__daily.-fh%-tick.-Litter box'), "with its tick")
  truthy(html:find('id="add-2026-12-22"', 1, true) and not html:find('id="add-2026-12-21"', 1, true), "Add on days still to come")
  truthy(html:find('value="2 onions" checked', 1, true), "ingredients of two dishes on one line")
  truthy(html:find('value="2 carrots">', 1, true) and html:find("already on the list, for Lentil soup", 1, true), "what is on the list is not ticked")
  truthy(html:find('value="2 eggs" checked', 1, true), "what was bought is offered again")
  truthy(html:find('Mystery <small>no ingredients yet</small>', 1, true) and html:find('aria-label="Add the ingredients: Mystery"', 1, true), "a recipe without ingredients asks for them")
  truthy(html:find('data-fh-fill="recipe-name">Fish &lt;u&gt;', 1, true), "a dish that is no recipe can become one")
  falsy(html:find("not among your recipes", 1, true), "and is not complained about")
  truthy(html:find('fh-item--ticked" data-key="done:23"', 1, true), "what is done stays on its day, ticked")
  falsy(html:find("Plan next week", 1, true), "no planning prompt on a Tuesday")

  local seen = {}
  for id in html:gmatch(' id="([^"]+)"') do
    falsy(seen[id], "unique id " .. id)
    seen[id] = true
  end

  local sunday = W.body(env("2026-12-27"))
  truthy(sunday:find("This week, 21 to 27 December", 1, true) and sunday:find('fh%-btn%-%-main"[^>]*>Plan next week'), "Sunday: this week, with next week offered")
  local ahead = W.body(env("2026-12-27", { week = "2026-12-28" }))
  truthy(ahead:find("Still open", 1, true) and ahead:find("&quot;date&quot;:&quot;2026-12-28&quot;", 1, true), "what is late can go to Monday")

  local past = W.body(env("2026-12-22", { week = "2026-12-14" }))
  truthy(past:find("Left undone that week", 1, true) and past:find("was due Sat 19 Dec", 1, true), "a past week shows what was left")
  falsy(past:find("data-fh-form=\"capture\"", 1, true), "nothing is added to a past week")
  falsy(past:find("Bins out", 1, true), "nobody knows any more whether the bins went out")

  local reader = W.body(env("2026-12-22", { recipe = "1" }, false))
  falsy(reader:find("data-fh-do", 1, true) or reader:find("data-fh-form", 1, true) or reader:find("<form", 1, true), "a reader gets no controls")
  truthy(W.body(env("2026-12-22", { recipe = "2" })):find("Which day for Pancakes?", 1, true), "coming from a recipe")
end

-- The first screen of a phone, and what was called off -------------------------
do
  local html = W.body(env("2026-12-22"))
  truthy(html:find('<a href="#day-2026-12-22" aria-current="date"><span>Tue</span> <span>22</span><', 1, true), "a strip of the days, with today marked")
  for i = 21, 27 do truthy(html:find('href="#day-2026-12-' .. i .. '"', 1, true) and html:find('id="day-2026-12-' .. i .. '"', 1, true), "a way to day " .. i) end
  truthy(html:find("choir every Friday 19:00", 1, true), "Add on a Friday shows how to say that it repeats")
  truthy(html:find('name="date" value="2026-12-22" data-fh-name="Tue 22 Dec" checked> Today</label>', 1, true) and html:find('name="date" value="2026-12-27" data-fh-name="Sun 27 Dec"> Sun 27</label>', 1, true)
    and not html:find('name="date" value="2026-12-21"', 1, true) and html:find('name="to" value="skip"', 1, true) and not html:find(">Skip it this time</button>", 1, true), "what comes every day asks which day is skipped")
  local ahead = W.body(env("2026-12-22", { week = "2026-12-28" }))
  truthy(ahead:find('<details class="fh-fold" id="left-fold">', 1, true), "what is still open is one line until it is opened")
  falsy(ahead:find('aria-current="date"', 1, true), "today is not in that week")

  -- A daily chore that was skipped for some days: one line, one way back.
  local litter = find(21)
  local meta = litter.meta
  litter.meta = { status = "open", due = "2026-12-22", repeats = "daily", skips = "2026-12-24, 2026-12-25, 2026-12-26", called_off = "2026-12-24, 2026-12-25, 2026-12-26" }
  html = W.body(env("2026-12-22"))
  truthy(html:find('(not Thu 24 Dec to Sat 26 Dec)', 1, true) and not html:find("<s>Litter box</s>", 1, true), "it stands in the line of what comes every day")
  truthy(html:find("&quot;dates&quot;:[&quot;2026-12-24&quot;,&quot;2026-12-25&quot;,&quot;2026-12-26&quot;]", 1, true), "all of it can be put back")
  falsy(html:find("fh-item--off", 1, true), "and in no cell")
  html = W.body(env("2026-12-22", { week = "2026-12-28" }))
  falsy(html:find("Off:", 1, true), "the week after it is as ever")
  html = W.body(env("2026-12-25"))
  truthy(html:find("&quot;dates&quot;:[&quot;2026-12-25&quot;,&quot;2026-12-26&quot;]", 1, true), "only what is still to come")
  eq(W.days_text({ "2026-12-24", "2026-12-26" }), "Thu 24 Dec, Sat 26 Dec", "with a gap, each day")
  -- Three days without a tick: today's is open, and the line says no more than that yesterday's was not.
  litter.meta = { status = "open", due = "2026-12-19", repeats = "daily" }
  local line = W.body(env("2026-12-22")):match('id="week%-every".-</details>')
  truthy(line:find("not ticked yesterday", 1, true) and line:find("&quot;due&quot;:&quot;2026-12-22&quot;", 1, true), "today's has the tick")
  falsy(line:find("late", 1, true), "nothing is late")
  litter.meta = meta

  -- A trip stands above the weeks it touches, with the list of what repeats.
  trips[1] = { id = 70, name = "Lake <b>Holiday", entity_type = "group", categoryId = tax.groups.trip, meta = { starts_on = "2026-12-24", ends_on = "2026-12-29" } }
  html = W.body(env("2026-12-22"))
  truthy(html:find('<details class="fh-reveal" id="away-70">', 1, true) and html:find('name="items[]" value="note:21">', 1, true), "with its list")
  truthy(html:find("every day · 6 times", 1, true), "a line, however often")
  falsy(html:find("Lake <b>", 1, true), "its name is escaped")
  truthy(W.body(env("2026-12-22", { week = "2026-12-28" })):find('id="away-70"', 1, true), "in both weeks")
  falsy(W.body(env("2026-12-22", { week = "2027-01-04" })):find("away-70", 1, true), "and in no other")
  falsy(W.body(env("2026-12-22", nil, false)):find("away-70", 1, true), "a reader cannot skip anything")
  local later = W.body(env("2026-12-15"))
  truthy(later:find('href="/plugins/family-hub/week?week=2026-12-21#away-70"', 1, true), "from the weeks before there is a way to it")
  trips[1] = nil
end

-- Several to-dos at once -------------------------------------------------------
do
  local r = op("carry", { date = "2026-12-22", items = { { id = 22, due = "2026-12-19" }, { id = 23, due = "2026-12-19" } } })
  eq(r.message, "1 to-do moved to Tue 22 Dec.", "a finished one is left alone")
  eq(find(22).meta.due, "2026-12-22", "carried")
  falsy(pcall(op, "carry", { date = "2026-12-22", items = { { id = 22, due = "2026-12-19" } } }), "a second tap is refused")
  op("undo_all", r.undo)
  eq(find(22).meta.due, "2026-12-19", "and back")
end

-- Shopping ---------------------------------------------------------------------
do
  local got
  FH.shopping.add = function(_, items) got = items return { message = "ok" } end
  op("week_shop", { items = { " 2  eggs ", "", "rice" } })
  eq(table.concat(got, "|"), "2 eggs|rice", "the ticked ones go to the shopping list")
  falsy(pcall(op, "week_shop", {}), "nothing ticked is refused")
  eq(W.split_amount("2 \195\151 onion").key, "onion", "what the page wrote is read back")
  eq(W.split_amount("flour (200 g + 2 tbsp)").key, "flour", "with several amounts too")
end

-- The food of a week, with a real list -------------------------------------------
do
  local fakehost = dofile("tests/lua/fakehost.lua")
  H.load_plugin()
  W = FH.week
  -- One table over whichever is in use: the host's Lua loses what is assigned to an outer local after an error.
  local S, in_use = FH.shopping, {}
  local host = setmetatable({}, { __index = function(_, k) return in_use.host[k] end, __newindex = function(_, k, v) in_use.host[k] = v end })
  -- Just enough MRQL over the notes of the fake host.
  local function mrql(query)
    local out = {}
    local kind, id = tonumber((query:match("noteType = (%d+)"))), tonumber((query:match("AND id = (%d+)")))
    local from, to = query:match('meta%.week_of >= "(.-)" AND meta%.week_of < "(.-)"')
    for _, n in pairs(host.stores.note) do
      local meta = P.decode(n.meta or "{}")
      local ok = id and n.id == id or kind and n.note_type_id == kind
      if from then ok = ok and meta.week_of >= from and meta.week_of < to or false end
      if query:find("name = ", 1, true) then ok = ok and query:lower():find('name = "' .. n.name:lower() .. '"', 1, true) or false end
      if ok then out[#out + 1] = { id = n.id, name = n.name, noteTypeId = n.note_type_id, meta = meta, description = n.description } end
    end
    return { items = out }
  end
  local monday = "2026-12-21"
  local function start()
    in_use.host = fakehost.new({ mrql = mrql })
    mah = host.mah
    for name, items in pairs({ Curry = "- 400 ml coconut milk\n- 1 cauliflower\n- 2 carrots\n- rice", Soup = "- 2 carrots\n- 1 onion\n- 2 tbsp curry paste", Stew = "- 3 onions" }) do
      mah.db.create_note({ name = name, note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n" .. items })
    end
  end
  local function run(name, args)
    local ok, r = H.op(name, args, env("2026-12-22"))
    if ok then return r end
    return nil, type(r) == "table" and r.user or error(r)
  end
  local function plan_rows() return mrql("noteType = " .. tax.notes.week_plan).items end
  local function shown()
    local out = {}
    for _, item in ipairs(S.lists(tax)[1].open) do out[#out + 1] = item.label end
    return table.concat(out, " | ")
  end
  -- "[x] 4 carrots: 2 on the list, 4 needed" as the panel shows it, for one ingredient.
  local function panel(want, week)
    local html = W.body(env("2026-12-22", { week = week }))
    for checked, text, about in html:gmatch('name="items%[%]" value="[^"]*"( ?%a*)> <strong>(.-)</strong> <span class="fh%-muted">(.-)</span>') do
      if text:find(want, 1, true) then return (checked == " checked" and "[x] " or "[ ] ") .. text .. ": " .. about end
    end
  end
  local function shop(...) return run("week_shop", { plan = plan_rows()[1].id, items = { ... } }) end
  local function clear()
    local list = S.lists(tax)[1]
    for _, item in ipairs(list.open) do run("shop_set", { list = list.id, item = item.id, checked = true }) end
    return run("shop_clear", { list = list.id })
  end

  -- What is there already counts with its amount.
  start()
  run("dinners", { week = monday, thursday = "Curry", friday = "Soup" })
  run("shop_add", { text = "2 carrots, onions" })
  eq(panel("carrots"), "[x] 2 carrots: for Soup, besides the 2 on the list", "two short, and it says so")
  eq(panel("onion"), "[x] 1 onion: for Soup, already on the list without an amount", "no amount, no promise")
  local put = shop("4 carrots", "rice")
  eq(put.message, "Added rice to the shopping list. Now 4 carrots instead of 2 carrots.", "the line there is grows")
  eq(shown(), "4 carrots | onions | rice", "and there is no second one")
  eq(panel("carrots"), "[ ] 4 carrots: already on the list, for Curry and Soup", "now it is enough")
  run("undo_all", put.undo)
  eq(shown(), "2 carrots | onions", "undo gives back what she typed")
  eq(plan_rows()[1].meta.on_list, nil, "and the plan forgets it")

  -- The plan grows later, also when the food was bought already.
  start()
  run("dinners", { week = monday, thursday = "Stew" })
  shop("3 onions")
  run("dinners", { week = monday, friday = "Soup" })
  eq(panel("onion"), "[x] 1 onion: for Soup, besides the 3 on the list", "one more dish, one more onion")
  shop("4 onions")
  eq(shown(), "4 onions", "the line is raised")
  clear()
  eq(panel("onion"), "[ ] 4 onions: bought already, for Stew and Soup", "bought")
  run("dinners", { week = monday, saturday = "Soup" })
  eq(panel("onion"), "[x] 1 onion: for Soup, besides the 4 you bought", "a dish more after the shop")
  shop("5 onions")
  eq(shown(), "1 onion", "only what is missing is bought")
  local fewer = run("dinners", { week = monday, saturday = "" })
  run("week_take_off", fewer.offer.op)
  eq(#S.lists(tax)[1].open, 0, "and can go again, whatever was bought before")

  -- What she typed herself and bought is not offered again.
  start()
  run("dinners", { week = monday, thursday = "Curry", friday = "Soup" })
  run("shop_add", { text = "2 carrots, 1 onion, rice" })
  shop("4 carrots", "400 ml coconut milk", "1 cauliflower")
  local cleared = clear()
  eq(panel("carrots"), "[ ] 4 carrots: bought already, for Curry and Soup", "raised by the plan")
  eq(panel("onion"), "[ ] 1 onion: bought already, for Soup", "typed by hand")
  eq(panel("curry paste"), "[x] 2 tbsp curry paste: for Soup", "what she left out is still offered")
  run("shop_put_back", cleared.undo)
  start()
  run("dinners", { week = monday, friday = "Soup" })
  run("shop_add", { text = "1 onion" })
  cleared = clear()
  eq(panel("onion"), "[ ] 1 onion: bought already, for Soup", "also when the panel was never used")
  run("shop_put_back", cleared.undo)
  eq(panel("onion"), "[ ] 1 onion: in the basket, for Soup", "and back in the basket, where it says so")
  eq(plan_rows()[1].meta.on_list, nil, "with the note in the plan")

  -- The days gone by have used up theirs.
  start()
  run("dinners", { week = monday, monday = "Soup", thursday = "Curry" })
  shop("2 carrots", "rice")
  clear()
  run("dinners", { week = monday, friday = "Soup" })
  eq(panel("carrots"), "[x] 2 carrots: for Soup, besides the 2 you bought", "Monday's carrots do not count for Friday")

  -- Another dish: what only the old one needed can go.
  start()
  run("dinners", { week = monday, thursday = "Curry", friday = "Soup" })
  run("shop_add", { text = "rice, 1 carrot, candles" })
  shop("4 carrots", "400 ml coconut milk", "1 cauliflower", "1 onion")
  eq(shown(), "1 cauliflower | 1 onion | 4 carrots | 400 ml coconut milk | rice | candles", "everything is on the list")
  local other = run("dinners", { week = monday, thursday = "Pizza" })
  eq(other.message, "Dinner on Thu 24 Dec: Pizza. Still on the shopping list: 1 cauliflower, 2 of the 4 carrots and 400 ml coconut milk. No recipe yet.",
    "it says what is left over")
  local html = W.body(env("2026-12-22"))
  truthy(html:find("no dinner needs it any more: 1 cauliflower, 2 of the 4 carrots and 400 ml coconut milk.", 1, true), "the page says so, too")
  local off = run("week_take_off", other.offer.choices[1].op)
  eq(other.offer.choices[2].label, "Write it down", "and the new dish can be written down")
  eq(off.message, "Off the list: 1 cauliflower, 2 of the 4 carrots and 400 ml coconut milk.", "one tap")
  eq(shown(), "1 onion | 2 carrots | rice | candles", "what the soup needs and what she typed stay")
  falsy(W.body(env("2026-12-22")):find("week-leftover", 1, true), "nothing is left to ask")
  falsy(run("week_take_off", other.offer.choices[1].op), "a second tap is refused")
  run("undo_all", off.undo)
  eq(shown(), "1 cauliflower | 1 onion | 4 carrots | 400 ml coconut milk | rice | candles", "undo puts each back in its place")
  local leave = {}
  for k, v in pairs(other.offer.choices[1].op) do leave[k] = v end
  leave.leave = true
  local left = run("week_take_off", leave)
  falsy(W.body(env("2026-12-22")):find("week-leftover", 1, true), "or it stays, and she is not asked again")
  run("undo_all", { ops = { left.undo } })
  run("dinners", { week = monday, friday = "" })
  run("week_take_off", { week = monday, keys = { "carrot", "onion" } })
  eq(shown(), "1 cauliflower | 1 carrot | 400 ml coconut milk | rice | candles", "without any dish the carrot she typed is left")
  eq(run("dinners", { week = monday, friday = "Leftovers" }).offer, nil, "nothing to offer, no button")

  -- Two weeks: each needs its own.
  start()
  local after = "2026-12-28"
  mah.db.create_note({ name = "Pasta", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 500 g pasta\n- basil" })
  -- The button of a result that adds what is missing, alone or beside "Look through them".
local function adding(result)
  for _, one in ipairs(result.offer.choices or { result.offer }) do if one.op.op == "week_add" then return one.op end end
end
local function week_panel(week, want) return panel(want, week) end
  local function shop_week(week, ...)
    for _, row in ipairs(plan_rows()) do
      if row.meta.week_of == week then return run("week_shop", { plan = row.id, items = { ... } }) end
    end
  end
  run("dinners", { week = monday, friday = "Pasta" })
  run("dinners", { week = after, tuesday = "Pasta" })
  shop_week(monday, "500 g pasta", "basil")
  eq(week_panel(after, "pasta"), "[x] 500 g pasta: for Pasta, besides the 500 g for Fri 25 Dec", "the other week's pasta does not count")
  eq(week_panel(after, "basil"), "[ ] basil: already on the list, for Pasta", "without an amount one line is enough")
  shop_week(after, "500 g pasta")
  eq(shown(), "basil | 1 kg pasta", "both weeks get theirs")
  eq(week_panel(monday, "pasta") .. week_panel(after, "pasta"), "[ ] 500 g pasta: already on the list, for Pasta[ ] 500 g pasta: already on the list, for Pasta", "and neither is offered again")
  clear()
  eq(week_panel(monday, "pasta") .. week_panel(after, "pasta"), "[ ] 500 g pasta: bought already, for Pasta[ ] 500 g pasta: bought already, for Pasta", "bought for both")
  run("shop_add", { text = "300 g pasta" })
  run("dinners", { week = after, thursday = "Pasta" })
  eq(week_panel(after, "pasta"), "[x] 200 g pasta: for Pasta, besides the 800 g you bought or have on the list", "what is bought and what is typed anew add up")
  -- Typed by hand it is for the week that comes first.
  start()
  mah.db.create_note({ name = "Pasta", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 500 g pasta" })
  run("dinners", { week = monday, friday = "Pasta" })
  run("dinners", { week = after, tuesday = "Pasta" })
  run("shop_add", { text = "700 g pasta" })
  eq(week_panel(monday, "pasta"), "[ ] 500 g pasta: already on the list, for Pasta", "the first week has enough")
  eq(week_panel(after, "pasta"), "[x] 300 g pasta: for Pasta, besides the 200 g on the list", "the second one gets the rest")

  -- Planning a dish says what is missing for it, and one button adds it.
  start()
  local planned = run("dinners", { week = monday, thursday = "Curry" })
  eq(planned.message, "Dinner on Thu 24 Dec: Curry. 4 ingredients missing.", "the next step is said")
  eq(planned.offer.choices[1].label .. " / " .. planned.offer.choices[2].label, "Look through them / Add all 4", "first to see what is at home")
  eq(run("dinner_page", planned.offer.choices[1].op).goto_url, "/plugins/family-hub/week?week=2026-12-21#week-shop", "in the list of them")
  planned = run("dinners", { week = monday, friday = "Soup" })
  eq(planned.message, "Dinner on Fri 25 Dec: Soup. 6 ingredients missing this week.", "for the week together")
  local function line(iso) return said(W.dinner_html(env("2026-12-22"), iso)) end
  eq(line("2026-12-22"), "No dinner planned tonight. Plan dinners", "nothing tonight")
  local e = env("2026-12-24")
  truthy(W.dinner_html(e, "2026-12-24"):find('<p>4 ingredients missing</p><div class="fh-actions"><details class="fh-reveal fh-need__look" id="need-2026-12-24"><summary class="fh-btn" id="need-2026-12-24-open">Look through them', 1, true), "today's dinner says it, and shows them")
  truthy(W.dinner_html(e, "2026-12-25"):find("<p>Not on the list: 2 carrots, 1 onion and curry paste.</p>", 1, true), "tomorrow's its own, by name")
  local function shop_says(iso) return said(table.concat({ W.shop_html(env(iso)) })) end
  eq(shop_says("2026-12-24"), "Dinner Curry / Tonight: 4 ingredients missing / Friday to Sunday, not on the list: 2 carrots, 1 onion and curry paste.", "the Shopping page says which days it means")
  eq(shop_says("2026-12-23"), "No dinner planned tonight. Plan dinners / Thursday to Sunday: 6 ingredients missing", "and no more than there is")
  falsy(W.dinner_html(env("2026-12-24", nil, false), "2026-12-24"):find("ingredient", 1, true), "a reader is not asked")
  local tomorrow = run("week_add", { from = "2026-12-25", to = "2026-12-25" })
  eq(shown(), "2 carrots | 1 onion | 2 tbsp curry paste", "the button of one day adds what that day lacks")
  run("undo_all", tomorrow.undo)
  eq(shown() .. tostring(plan_rows()[1].meta.on_list), "nil", "with undo")
  -- Single days of a week, whatever lies between them.
  run("dinners", { week = monday, saturday = "Curry" })
  local single = run("week_add", { days = { "2026-12-26", "2026-12-24" } })
  eq(shown(), "2 cauliflowers | 4 carrots | 800 ml coconut milk | rice", "both curries, and not the soup of the day between")
  run("undo_all", single.undo)
  single = run("week_add", { days = { "2026-12-25" } })
  eq(shown(), "2 carrots | 1 onion | 2 tbsp curry paste", "one day by itself")
  local others = run("week_add", { days = { "2026-12-24", "2026-12-26" } })
  eq(shown(), "2 cauliflowers | 6 carrots | 1 onion | 800 ml coconut milk | rice | 2 tbsp curry paste", "and then the others, each once")
  falsy(run("week_add", adding(planned)), "nothing of the week is missing then")
  run("undo_all", others.undo)
  run("undo_all", single.undo)
  for days, want in pairs({ [{ "2026-12-27", "2026-12-28" }] = "Those days are not in one week.", [{}] = "Choose a date first.", [{ "x" }] = "That date could not be read." }) do
    eq(select(2, run("week_add", { days = days })), want, want)
  end
  run("dinners", { week = monday, saturday = "" })
  run("week_add", adding(planned))
  eq(shown(), "1 cauliflower | 4 carrots | 1 onion | 400 ml coconut milk | rice | 2 tbsp curry paste", "the button of the message adds all of them")
  eq(shop_says("2026-12-24"), "Dinner Curry", "then nothing is said any more")
  falsy(run("week_add", adding(planned)), "a second tap is refused")
  local e_for = W.for_dinner(env("2026-12-22"))
  eq(table.concat(e_for.carrot, "+") .. "|" .. table.concat(e_for.rice, "+"), "Curry+Soup|Curry", "the list knows which dinner a thing is for")
  clear()
  eq(next((W.for_dinner(env("2026-12-22")))), nil, "until it is bought")
  eq(shop_says("2026-12-24"), "Dinner Curry", "bought is there")
  run("dinners", { week = after, monday = "Stew" })
  eq(shop_says("2026-12-24"), "Dinner Curry / Next week, not on the list: 3 onions.", "next week, too")

  -- Nobody sells half an onion.
  start()
  mah.db.create_note({ name = "Broth", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 1.5 onions\n- 1/2 celeriac\n- 0.5 l stock" })
  mah.db.create_note({ name = "Roast", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 1.5 onions" })
  run("dinners", { week = monday, thursday = "Broth" })
  eq(panel("onions"), "[x] 2 onions: for Broth", "the list of the week rounds up what is counted")
  run("week_add", { from = "2026-12-24", to = "2026-12-24" })
  eq(shown(), "2 onions | 1 celeriac | 0.5 l stock", "and so does the button, and not what is measured")
  local halves = run("dinners", { week = monday, friday = "Roast" })
  eq(halves.message, "Dinner on Fri 25 Dec: Roast. Not enough yet: 1 onion more.", "two halves are one")
  run("week_add", halves.offer.op)
  eq(shown():match("%d onions"), "3 onions", "three for one and a half twice")
  run("dinners", { week = monday, friday = "" })
  eq(run("week_take_off", { week = monday, keys = { "onion" } }).message, "Off the list: 1 of the 3 onions.", "and one less without the second dish")
  run("dinners", { week = monday, thursday = "" })
  run("week_take_off", { week = monday, keys = { "onion" } })
  eq(shown():find("onion", 1, true), nil, "with no half left behind")

  -- Her own words for it will do, also when some were bought before.
  run("dinners", { week = monday, friday = "Roast" })
  run("week_add", { from = "2026-12-25", to = "2026-12-25" })
  clear()
  FH.shopping.add(env("2026-12-22"), { "onions" })
  run("dinners", { week = monday, saturday = "Roast" })
  truthy(shop_says("2026-12-22"):find("not enough yet: 1 onion more.", 1, true), "'onions' on the list do not say how many another roast needs")

  -- What is usually at home stays unticked.
  start()
  mah.db.create_note({ name = "Dough", note_type_id = tax.notes.recipe, meta = "{}",
    description = "## Ingredients\n\n- 500 g flour\n- 300 ml lukewarm water\n- 1 tsp salt\n- salt and pepper\n- 200 g salt\n- 2 peppers\n- 1 bottle olive oil" })
  run("dinners", { week = monday, thursday = "Dough" })
  eq(panel("lukewarm water"), "[ ] 300 ml lukewarm water: from the tap, for Dough", "water is not bought")
  eq(panel("salt and pepper"), "[ ] salt and pepper: usually at home, for Dough", "nor a pinch of salt")
  eq(panel("1 tsp and 200 g salt"), "[x] 1 tsp and 200 g salt: for Dough", "but a packet is")
  eq(panel("2 peppers"), "[x] 2 peppers: for Dough", "and a vegetable")
  eq(W.at_home({ home = {} }, { key = "olive oil", text = "2 tbsp olive oil" }), "usually at home", "a spoon of oil is there, as salt is")
  eq(W.at_home({ home = {} }, { key = "oliven\195\182l", text = "3 EL Oliven\195\182l" }), "usually at home", "in German, too")
  eq(W.at_home({ home = {} }, { key = "olive oil", text = "500 ml olive oil" }), nil, "half a litre is bought")
  eq(W.at_home({ home = {} }, { key = "olive", text = "2 tbsp olives" }), nil, "olives are no oil")
  local all_shown = { "flour", "lukewarm water", "salt", "salt and pepper", "pepper", "olive oil" }
  local function submit(week, ...)
    for _, row in ipairs(plan_rows()) do
      if row.meta.week_of == week then return run("week_shop", { plan = row.id, items = { ... }, shown = all_shown }) end
    end
  end
  local left_out = submit(monday, "500 g flour", "1 tsp and 200 g salt", "2 peppers")
  truthy(left_out.message:find("Left out this time: olive oil.", 1, true), "what she unticked is said")
  eq(panel("olive oil"), "[ ] 1 bottle olive oil: left out, for Dough", "settled for this week")
  run("dinners", { week = after, monday = "Dough" })
  eq(panel("olive oil", after), "[x] 1 bottle olive oil: for Dough", "and wanted the next time")
  run("dinners", { week = after, monday = "" })
  eq(left_out.offer.label, "Usually at home", "unless it is always there")
  local always = left_out.offer.op
  left_out = run("at_home", always)
  truthy(left_out.message:find("Usually at home from now on: olive oil.", 1, true), "said once more")
  eq(P.decode(host.stores.note[S.lists(tax)[1].id].meta).at_home, "olive oil", "in a field of the everyday list")
  falsy(W.shop_html(env("2026-12-23")):find("missing", 1, true), "and not missing")
  run("dinners", { week = after, monday = "Dough" })
  eq(panel("olive oil", after), "[ ] 1 bottle olive oil: usually at home, for Dough", "and the next time")
  run(left_out.undo.op, left_out.undo)
  eq(panel("olive oil", after), "[x] 1 bottle olive oil: for Dough", "undo forgets it")
  run("at_home", always)
  submit(after, "500 g flour", "1 bottle olive oil")
  eq(P.decode(host.stores.note[S.lists(tax)[1].id].meta).at_home, nil, "ticked once, it is ordinary again")
  eq(select(2, submit(after)), "Nothing is ticked, so nothing was added.", "nothing ticked and nothing new is refused")

  -- Two of four are on the list, and she unticks the rest: two will do.
  start()
  run("dinners", { week = monday, thursday = "Curry", friday = "Soup" })
  run("shop_add", { text = "2 carrots" })
  local enough = run("week_shop", { plan = plan_rows()[1].id, items = { "rice" }, shown = { "carrot", "rice" } })
  eq(enough.message, "Added rice to the shopping list. Left out this time: carrots.", "she is told, and asked")
  eq(enough.offer.label, "Usually at home", "with the button")
  eq(shown(), "2 carrots | rice", "nothing is added")
  eq(panel("carrots"), "[ ] 2 carrots: left out, besides the 2 on the list, for Curry and Soup", "and she is not asked again for this week")
  run("undo_all", enough.undo)
  eq(panel("carrots"), "[x] 2 carrots: for Soup, besides the 2 on the list", "undo")

  -- Moving a dinner.
  start()
  run("dinners", { week = monday, thursday = "Curry", friday = "Soup" })
  local function dinners_now()
    local d = plan_rows()[1].meta.dinners
    return (d.thursday or "-") .. " " .. (d.friday or "-") .. " " .. (d.saturday or "-")
  end
  local swap = { week = monday, moved_to = "friday", friday = "Curry", was_friday = "Soup", thursday = "Soup", was_thursday = "Curry" }
  local moved = run("dinners", swap)
  eq(moved.message:match("^[^.]+%."), "Curry moved to Fri 25 Dec, and Soup to Thu 24 Dec.", "two dinners change places")
  eq(dinners_now(), "Soup Curry -", "in the plan")
  eq(select(2, run("dinners", swap)), "Those dinners were changed in the meantime. Reload the page.", "an old page moves nothing")
  run("dinners", moved.undo)
  eq(dinners_now(), "Curry Soup -", "undo")
  run("dinners", { week = monday, moved_to = "saturday", saturday = "Curry", was_saturday = "", thursday = "", was_thursday = "Curry" })
  eq(dinners_now(), "- Soup Curry", "to a free day")

  -- A postponed dinner is shopped for once.
  local function record(week)
    for _, row in ipairs(plan_rows()) do
      if row.meta.week_of == week then return row.meta.on_list, row.meta.on_list_bought end
    end
  end
  local function week_html(week) return W.body(env("2026-12-22", { week = week })) end
  start()
  run("dinners", { week = monday, tuesday = "Soup", wednesday = "Stew" })
  run("week_add", { from = "2026-12-22", to = "2026-12-27" })
  eq(shown(), "2 carrots | 4 onions | 2 tbsp curry paste", "for both")
  local gone = run("dinners", { week = monday, tuesday = "" })
  truthy(gone.message:find("Still on the shopping list: 2 carrots, 1 of the 4 onions and 2 tbsp curry paste.", 1, true), "left on the list")
  local again = run("dinners", { week = after, monday = "Soup" })
  eq(again.message, "Dinner on Mon 28 Dec: Soup.", "nothing is missing for it")
  eq(again.offer, nil, "and nothing is offered")
  eq(panel("carrots", after) .. panel("onion", after), "[ ] 2 carrots: already on the list, for Soup[ ] 1 onion: already on the list, for Soup", "the next week counts what is there")
  falsy(week_html(monday):find("week-leftover", 1, true), "and this week does not call it left over")
  eq(select(2, run("week_add", { from = after, to = after })), "Nothing is missing any more. Somebody was faster.", "nor can it be added twice")
  eq(record(after), "2 carrots; 2 tbsp curry paste; 1 onion", "the plan knows what waits for it")
  run("undo_all", again.undo)
  eq(tostring(record(after)) .. "|" .. record(monday), "nil|2 carrots; 2 tbsp curry paste; 4 onions", "undo gives it back")
  truthy(week_html(monday):find("no dinner needs it any more: 2 carrots, 1 of the 4 onions", 1, true), "with the question")
  -- What she took off the list by hand is not there.
  local lid = S.lists(tax)[1]
  for _, item in ipairs(lid.open) do if item.label == "2 carrots" then run("shop_remove", { list = lid.id, item = item.id }) end end
  run("dinners", { week = after, monday = "Soup" })
  eq(panel("carrots", after), "[x] 2 carrots: for Soup", "a line she removed is missing")

  -- The other way round: planned twice, and then the first one is dropped.
  start()
  run("dinners", { week = monday, tuesday = "Soup" })
  run("week_add", { from = "2026-12-22", to = "2026-12-27" })
  run("dinners", { week = after, monday = "Soup" })
  eq(panel("carrots", after), "[x] 2 carrots: for Soup, besides the 2 for Tue 22 Dec", "two dinners need two")
  gone = run("dinners", { week = monday, tuesday = "" })
  eq(gone.message, "No dinner planned for Tue 22 Dec any more.", "what the next week takes is not left over")
  eq(panel("carrots", after), "[ ] 2 carrots: already on the list, for Soup", "but there for it")
  run(gone.undo.op, gone.undo)
  eq(panel("carrots", after), "[x] 2 carrots: for Soup, besides the 2 for Tue 22 Dec", "undo")
  eq(panel("carrots"), "[ ] 2 carrots: already on the list, for Soup", "for both weeks")

  -- Moved in one step, also when it is bought already.
  start()
  run("dinners", { week = monday, tuesday = "Soup" })
  run("dinners", { week = after, wednesday = "Curry" })
  run("week_add", { from = "2026-12-22", to = "2026-12-27" })
  clear()
  html = week_html(monday)
  truthy(html:find('aria-label="Mon 28: Soup"', 1, true) and html:find("Soup in exchange for Curry", 1, true), "next week is offered")
  local later = run("dinner_move", { from = "2026-12-22", to = "2026-12-30", dish = "Soup", there = "Curry" })
  eq(later.message, "Soup moved to Wed 30 Dec, and Curry to Tue 22 Dec. Not on the list: 400 ml coconut milk, 1 cauliflower and rice.", "with the one that was there")
  eq(later.offer.op.from .. later.offer.op.to, "2026-12-222026-12-27", "the button is for the week that comes first")
  eq(panel("onion", after), "[ ] 1 onion: bought already, for Soup", "what is bought goes along")
  eq(panel("carrots") .. panel("carrots", after), "[ ] 2 carrots: bought already, for Curry[x] 2 carrots: for Soup", "or stays for the dish that needs it first")
  run("undo_all", later.undo)
  eq(W.dinners(plan_rows())["2026-12-22"] .. W.dinners(plan_rows())["2026-12-30"], "SoupCurry", "undo")
  eq(select(2, record(monday)), "2 carrots; 2 tbsp curry paste; 1 onion", "with what was bought")
  eq(select(2, run("dinner_move", { from = "2026-12-22", to = "2026-12-28", dish = "Curry", there = "" })), "Those dinners were changed in the meantime. Reload the page.", "an old page moves nothing")
  eq(select(2, run("dinner_move", { from = "2026-12-22", to = "2026-12-23", dish = "Soup", there = "" })), "Choose a day of another week.", "within a week the other op does it")
  truthy(week_html(after):find("This week</summary>", 1, true), "and back from there")

  -- A dinner put off for weeks leaves its shopping behind: she would not buy for it today.
  start()
  run("dinners", { week = "2027-01-04", monday = "Soup" })
  run("dinners", { week = monday, tuesday = "Soup" })
  run("week_add", { from = "2026-12-22", to = "2026-12-27" })
  later = run("dinner_move", { from = "2026-12-22", to = "2027-01-11", dish = "Soup", there = "" })
  eq(later.message, "Soup moved to Mon 11 Jan. Still on the shopping list: 2 carrots, 1 onion and 2 tbsp curry paste.", "and says so")
  eq(later.offer.label, "Take them off", "with the way to take it off")
  eq(panel("carrots", "2027-01-04"), "[ ] 2 carrots: already on the list, for Soup", "until then the one before counts on it")

  -- Meant for a recipe.
  start()
  mah.db.create_note({ name = "Vegetable curry", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 1 cauliflower" })
  local meant = run("dinners", { week = monday, thursday = "vegetable cury" })
  eq(meant.message, "Dinner on Thu 24 Dec: vegetable cury. Did you mean Vegetable curry?", "asked, not corrected")
  eq(meant.offer.choices[2].label, "Write it down", "it can be another dish")
  meant = run("dinners", meant.offer.choices[1].op)
  eq(meant.message .. meant.offer.label, "Dinner on Thu 24 Dec: Vegetable curry. Not on the list: 1 cauliflower.Add ingredients", "one tap, and on to the ingredients")
  eq(W.plan_dinner(env("2026-12-22"), "2026-12-25", "a stew").offer.choices[1].op.friday, "Stew", "from the capture box, too")
  local fresh = run("dinners", { week = monday, saturday = "Goulash" })
  eq(fresh.message .. " " .. fresh.offer.choices[1].label .. "|" .. fresh.offer.choices[2].label,
    "Dinner on Sat 26 Dec: Goulash. No recipe yet. Put it on the list|Write it down", "or to buy, or a new recipe")
  local url = run("dinner_page", fresh.offer.choices[2].op).goto_url
  eq(url, "/plugins/family-hub/week?week=2026-12-21&write=Goulash#week-recipe", "which leads to the form")
  html = W.body(env("2026-12-22", { write = "Goulash" }))
  truthy(html:find('id="week-recipe" open>', 1, true) and html:find('name="name" type="text" value="Goulash"', 1, true), "open, with the name")
  truthy(html:find('aria-label="Stew: in place of a stew"', 1, true), "the page keeps asking")
  falsy(W.body(env("2026-12-22", { write = "<b>" })):find('id="week-recipe" open', 1, true), "nothing that is not planned")
  eq(run("dinners", { week = monday, sunday = "Pizza at Helga's" }).message, "Dinner on Sun 27 Dec: Pizza at Helga's.", "nobody writes a recipe for eating out")
  local no_recipe = select(2, W.shop_html(env("2026-12-22")))
  truthy(no_recipe:find("a stew <small>no recipe. Did you mean:</small>", 1, true) and no_recipe:find("Goulash <small>no recipe</small>", 1, true), "the Shopping page says why nothing is listed")
  truthy(no_recipe:find("<p>2 dinners without a recipe</p>", 1, true) and not no_recipe:find("Put both on the list", 1, true), "no button for both where one of them may be a slip")
  truthy(no_recipe:find('href="/plugins/family-hub/week?week=2026-12-21&write=Goulash#week-recipe"', 1, true), "and leads to the form for that one")
  falsy(no_recipe:find("Helga", 1, true), "but not for eating out")
  run("dinners", { week = monday, sunday = "curry with rice" })
  run("dinners", { week = after, monday = "vegetable" })
  no_recipe = select(2, W.shop_html(env("2026-12-22")))
  truthy(no_recipe:find("vegetable <small>next week, no recipe. Did you mean:</small>", 1, true)
    and no_recipe:find('aria-label="Vegetable curry: in place of vegetable"', 1, true), "and offers the recipe it may be meant for")
  run("dinners", { week = after, monday = "" })
  local before = W.plan_dinner(env("2026-12-22"), "2026-12-24", "Curry")
  eq(before.message, "Dinner on Thu 24 Dec: Curry instead of Vegetable curry. 4 ingredients missing.",
    "what it replaces is said at once")
  eq(before.offer.choices[2].label, "Add all 4", "with the same buttons")

  -- A recipe in one line of the capture box.
  start()
  run("dinners", { week = monday, thursday = "Pancakes" })
  local entered = run("capture", { text = "recipe pancakes: 200 g flour, 2 eggs" })
  eq(entered.message, "Recipe saved: pancakes. 2 ingredients: 200 g flour and 2 eggs.", "is a recipe")
  eq(entered.offer and entered.offer.choices[2].label, "Add ingredients", "and leads on when it is planned")
  local kept = mrql("noteType = " .. tax.notes.recipe .. " ")
  local written
  for _, n in ipairs(kept.items) do if n.name == "pancakes" then written = n.description end end
  eq(written, "## Ingredients\n\n- 200 g flour\n- 2 eggs", "written down as the form does")
  run("recipe_undo", entered.undo)
  eq(run("capture", { text = "recipe pancakes: 200 g flour, 2 eggs", kind = "todo", touched = "kind" }).message:match("^To%-do "), "To-do ", "unless she says it is something else")

  -- Ingredients on top of the text, as it was pasted, are read as well. A story is not.
  eq(table.concat(W.ingredients({ description = "300 g risotto rice\n1 onion\n1 l stock\n\nFry the onion.\nStir for long." }), "|"), "300 g risotto rice|1 onion|1 l stock", "without a heading")
  eq(table.concat(W.ingredients({ description = "## Ingredients\n- Serves 8\n- 300 g rice\n- Serves: 4 people\n- 2 servings\n- 1 serving spoon of oil" }), "|"), "300 g rice|1 serving spoon of oil", "how many it serves is no ingredient")
  eq(#W.ingredients({ description = "Grandma's own\nFrom the blue book\n\n2 people love it." }), 0, "but no two lines of words")

  -- One line of garlic is for two dinners: when one of them is dropped it stays.
  start()
  mah.db.create_note({ name = "Gratin", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 500 g potatoes\n- 2-3 cloves garlic\n- 1 tbsp butter\n- Gruyere" })
  run("dinners", { week = monday, thursday = "Gratin" })
  local function id_of(m) for _, r in ipairs(plan_rows()) do if r.meta.week_of == m then return r.id end end end
  local keys = { "potato", "garlic", "butter", "gruyere" }
  run("week_shop", { plan = id_of(monday), items = { "500 g potatoes", "2-3 cloves garlic", "1 tbsp butter" }, shown = keys })
  -- What was left out once is missing the next time.
  truthy(run("dinners", { week = "2026-12-28", monday = "Gratin" }).message:find("Not on the list: 500 g potatoes and Gruyere.", 1, true), "asked for again")
  run("week_shop", { plan = id_of("2026-12-28"), items = { "500 g potatoes", "Gruyere" }, shown = keys })
  local dropped = run("dinners", { week = monday, thursday = "" })
  truthy(dropped.message:find("Still on the shopping list: 500 g of the 1 kg potatoes.", 1, true), "and no garlic: " .. dropped.message)
  run("week_take_off", { week = monday, keys = dropped.offer.op.keys })
  truthy(shown():find("500 g potatoes", 1, true) and shown():find("garlic", 1, true) and shown():find("butter", 1, true), "all there for Monday")

  -- Two milks, and one of them is for the dinner.
  start()
  mah.db.create_note({ name = "Mash", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 200 ml milk" })
  run("dinners", { week = monday, thursday = "Mash" })
  run("week_add", { from = "2026-12-24", to = "2026-12-24" })
  run("shop_add", { text = "2 milk" })
  run("shop_add", { text = "1,5 l milk", larger = true })
  eq(shown(), "2 milk | 1.5 l milk", "two that cannot be added up")
  local milks = S.body_html(env("2026-12-22"))
  eq(select(2, milks:gsub('fh%-buy__for">Mash Thu<', "")), 1, "one line names the dish")
  truthy(milks:find('1.5 l milk</span><span class="fh-sr-only">, for </span><span class="fh-buy__for">Mash Thu<', 1, true), "the one with litres")

  -- What was bought before: what was bought again comes first, by its name alone.
  start()
  local function chips()
    local out = {}
    local text_in = S.body_html(env("2026-12-22"))
    for name in text_in:gmatch('aria%-label="Add ([^"]+)"><span') do out[#out + 1] = name end
    return table.concat(out, "|")
  end
  run("shop_add", { text = "1 cauliflower, candles, pizza for dinner, 2 l milk" })
  clear()
  eq(chips(), "cauliflower|candles|milk", "without amounts, and without what was for one evening")
  run("shop_add", { text = "milk" })
  local second = clear()
  eq(chips(), "milk|cauliflower|candles", "bought twice stands in front")
  eq(P.decode(host.stores.note[S.lists(tax)[1].id].meta).often_once, "cauliflower; candles", "the others were bought once")
  run("shop_put_back", second.undo)
  eq(P.decode(host.stores.note[S.lists(tax)[1].id].meta).often_once, "cauliflower; candles; milk", "undo knows that, too")
  eq(run("capture", { text = "get cauliflower" }).message, "Added cauliflower to the shopping list.", "'get' in front of a thing")
  eq(run("capture", { text = "get candles" }).message, "Added candles to the shopping list.", "that was bought before")

  -- What was ticked for one dinner is that dinner's: the next one needs its own, everywhere.
  local function tick_all()
    local l = S.lists(tax)[1]
    for _, item in ipairs(l.open) do run("shop_set", { list = l.id, item = item.id, checked = true }) end
    return l
  end
  local function shop_line(iso) return said(table.concat({ W.shop_html(env(iso)) })) end
  for _, cleared_too in ipairs({ false, true }) do
    start()
    local first_soup = run("dinners", { week = monday, wednesday = "Soup" })
    run("week_add", first_soup.offer.op)
    tick_all()
    if cleared_too then run("shop_clear", { list = S.lists(tax)[1].id }) end
    local how = cleared_too and " (cleared)" or " (ticked)"
    eq(shop_line("2026-12-23"), "Dinner Soup", "a ticked thing is there for its own dinner" .. how)
    eq(panel("carrots"), "[ ] 2 carrots: " .. (cleared_too and "bought already" or "in the basket") .. ", for Soup", "and the panel says where" .. how)
    local curry = run("dinners", { week = monday, friday = "Curry" })
    eq(curry.message, "Dinner on Fri 25 Dec: Curry. 4 ingredients missing.", "the carrots are among them" .. how)
    eq(panel("carrots"), "[x] 2 carrots: for Curry, besides the 2 " .. (cleared_too and "you bought" or "in the basket"), "in the panel" .. how)
    truthy(W.dinner_html(env("2026-12-25"), "2026-12-25"):find("4 ingredients missing", 1, true), "on Today" .. how)
    eq(shop_line("2026-12-23"), "Dinner Soup / Thursday to Sunday: 4 ingredients missing", "on Shopping" .. how)
    local added = run("week_add", adding(curry))
    eq(shown(), "2 carrots | 1 cauliflower | 400 ml coconut milk | rice", "and the button adds them" .. how)
    eq(#S.lists(tax)[1].ticked, cleared_too and 0 or 3, "beside what is in the basket" .. how)
    eq(panel("carrots"), "[ ] 4 carrots: " .. (cleared_too and "partly bought, partly on the list" or "on the list and in the basket") .. ", for Soup and Curry", "then all of it is there" .. how)
    eq(table.concat(W.for_dinner(env("2026-12-22")).carrot, "+"), "Curry", "the row on the list is for the second dinner" .. how)
    eq(shop_line("2026-12-23"), "Dinner Soup", "nothing is said any more" .. how)
    run("undo_all", added.undo)
    eq(shown(), "", "undo" .. how)
    run("week_add", adding(curry))
    tick_all()
    run("shop_clear", { list = S.lists(tax)[1].id })
    eq(panel("carrots"), "[ ] 4 carrots: bought already, for Soup and Curry", "bought for both" .. how)
    -- The same recipe once more.
    local soups = run("dinners", { week = monday, sunday = "Soup" })
    eq(soups.message, "Dinner on Sun 27 Dec: Soup. Not enough yet: 2 carrots and 1 onion more.", "and the same dish a second time" .. how)
    local next_week = run("dinners", { week = after, tuesday = "Soup" })
    truthy(next_week.message:find("2 carrots, 1 onion and curry paste", 1, true), "or next week" .. how)
  end
  -- A basket nobody cleared: what was for dinners that are eaten is gone.
  local function on(iso, name, args)
    local ok, r = H.op(name, args, env(iso))
    return ok and r or error(type(r) == "table" and r.user or r)
  end
  start()
  run("dinners", { week = monday, wednesday = "Soup" })
  run("week_add", { from = "2026-12-23", to = "2026-12-23" })
  tick_all()
  eq(on("2026-12-24", "dinners", { week = monday, friday = "Curry" }).message, "Dinner on Fri 25 Dec: Curry. 4 ingredients missing.", "Wednesday's carrots, on Thursday")
  local late = on("2026-12-24", "shop_clear", { list = S.lists(tax)[1].id })
  eq(shop_line("2026-12-24"), "No dinner planned tonight. Plan dinners / Friday to Sunday: 4 ingredients missing", "nor does clearing it late help")
  on("2026-12-24", "shop_put_back", late.undo)
  eq(on("2026-12-28", "dinners", { week = after, tuesday = "Curry" }).message, "Dinner on Tue 29 Dec: Curry. 4 ingredients missing.", "nor on the Monday after")
  on("2026-12-28", "shop_clear", { list = S.lists(tax)[1].id })
  truthy(shop_line("2026-12-28"):find("4 ingredients missing", 1, true), "whether it is cleared or not")
  on("2026-12-28", "shop_add", { text = "2 carrots" })
  tick_all()
  truthy(shop_line("2026-12-28"):find("3 ingredients missing", 1, true) or shop_line("2026-12-28"):find("not on the list: 400 ml", 1, true), "what is bought now counts")

  -- Ticked in the panel, although it is in the basket: she wants more of it.
  start()
  run("dinners", { week = monday, wednesday = "Curry" })
  run("shop_add", { text = "2 carrots, rice" })
  tick_all()
  eq(panel("carrots") .. panel("rice"), "[ ] 2 carrots: in the basket, for Curry[ ] rice: in the basket, for Curry", "typed by hand and ticked counts, too")
  eq(run("dinners", { week = monday, thursday = "Stew" }).message, "Dinner on Thu 24 Dec: Stew. Not on the list this week: 400 ml coconut milk, 1 cauliflower and 3 onions.", "and is not asked for")
  eq(shop("2 carrots").message, "Added 2 carrots to the shopping list.", "but can be bought again")
  -- One line without an amount is enough while it is to buy; what is bought is somebody's.
  start()
  run("dinners", { week = monday, wednesday = "Curry" })
  run("week_add", { from = "2026-12-23", to = "2026-12-23" })
  run("dinners", { week = after, tuesday = "Curry" })
  eq(panel("rice", after), "[ ] rice: already on the list, for Curry", "one bag for two dinners")
  run("dinners", { week = monday, friday = "Soup" })
  run("week_add", { from = "2026-12-25", to = "2026-12-25" })
  eq(panel("carrots", after), "[x] 2 carrots: for Curry, besides the 4 for other dinners", "no day where it is for several")
  tick_all()
  eq(panel("rice", after), "[x] rice: for Curry, besides what is for Wed 23 Dec", "but asked again once it is bought")

  -- A recipe with a new name stays planned, with what is on the list for it.
  start()
  local rice = mah.db.create_note({ name = "Fried rice", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 2 carrots\n- https://example.org/rice" })
  run("dinners", { week = monday, friday = "fried rice and salad", saturday = "Soup" })
  run("week_add", { from = "2026-12-25", to = "2026-12-25" })
  mah.db.patch_note(rice.id, { name = "Egg fried rice" })
  local after_it = W.body(env("2026-12-22"))
  truthy(after_it:find('value="Egg fried rice and salad"', 1, true), "the words follow")
  falsy(after_it:find("no dinner needs", 1, true) or after_it:find("> <strong>https", 1, true), "nothing is left over, and an address is nothing to buy")
  run("dinners", { week = monday, sunday = "Curry" })
  eq(plan_rows()[1].meta.dinners.friday, "Egg fried rice and salad", "written with the next change")
  truthy(plan_rows()[1].meta.recipes:find(rice.id .. " Egg fried rice", 1, true), "with the new name")

  -- The same dish twice: the row on the list names both days, and a dish no recipe has is
  -- named once, whatever its capital letter.
  start()
  mah.db.create_note({ name = "Lentil soup", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 200 g lentils" })
  run("dinners", { week = monday, tuesday = "Lentil soup", thursday = "Lentil soup" })
  run("week_add", { from = "2026-12-22", to = "2026-12-24" })
  eq(select(3, W.for_dinner(env("2026-12-22"))).lentil["Lentil soup"], "tonight and Thu", "both days")
  run("dinners", { week = monday, friday = "fish pie" })
  run("dinners", { week = "2026-12-28", monday = "Fish pie" })
  truthy(select(2, select(2, W.shop_html(env("2026-12-22"))):gsub("<small>no recipe", "")) == 1, "one line")

  -- Tins and fresh ones are two rows, and what is at home is remembered as what it is.
  start()
  mah.db.create_note({ name = "Sugo", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 2 tins of tomatoes\n- 1 mozzarella" })
  mah.db.create_note({ name = "Salad", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 3 tomatoes\n- 1 mozzarella" })
  run("dinners", { week = monday, thursday = "Sugo", friday = "Salad" })
  eq(panel("tins of tomatoes") .. panel("3 tomatoes"), "[x] 2 tins of tomatoes: for Sugo[x] 3 tomatoes: for Salad", "a row each")
  local each = run("week_shop", { plan = plan_rows()[1].id, items = { "3 tomatoes" }, shown = { "tinned tomato", "tomato", "mozzarella" } }).offer.choices
  eq(each[1].label .. " | " .. each[2].label, "Usually at home: tinned tomatoes | Usually at home: mozzarella", "each has its button")
  local one = run("at_home", each[1].op)
  eq(one.offer.label, "Usually at home", "and the other is asked about after that")
  run("at_home", one.offer.op)
  eq(P.decode(host.stores.note[S.lists(tax)[1].id].meta).at_home, "mozzarella; tinned tomatoes", "the tins are at home")
  eq(panel("tins of tomatoes") .. panel("3 tomatoes"), "[ ] 2 tins of tomatoes: usually at home, for Sugo[ ] 3 tomatoes: already on the list, for Salad", "the fresh ones are not")

  -- Dinners without a recipe come back as suggestions.
  start()
  run("dinners", { week = "2026-11-02", monday = "tacos", tuesday = "Leftovers", wednesday = "Pizza", thursday = "eating out", friday = "Curry" })
  run("dinners", { week = "2026-12-14", monday = "Taco", tuesday = "Tacos", wednesday = "Pizza at Helga's", thursday = "Soup and bread" })
  run("dinners", { week = "2026-09-07", monday = "Goulash" })
  local function names_of(page_html)
    local out = {}
    local text_in = page_html:match('<datalist id="fh%-recipes">(.-)</datalist>')
    for name in text_in:gmatch('value="([^"]*)"') do out[#out + 1] = name end
    return table.concat(out, "|")
  end
  local suggested = names_of(W.body(env("2026-12-22")))
  eq(suggested:gsub("^%a+|%a+|%a+|", ""), "Tacos|Pizza", "after the recipes, each once and as she wrote it last")
  eq(names_of(W.dinner_html(env("2026-12-22"), "2026-12-22")), suggested, "on Today, too")
  local ideas = {}
  local text_in = W.body(env("2026-12-22")):match('id="plan%-ideas".-</div>')
  for name, why in text_in:gmatch('<button id="plan%-idea%-%d".->([^<]+)(.-)</button>') do ideas[#ideas + 1] = name .. why:gsub("%b<>", "") end
  eq(table.concat(ideas, "|"), "Stew|Curry|Pizza|Soup had Thu", "and behind the ideas, the longest ago first")

  -- A dish with a side.
  start()
  mah.db.create_note({ name = "Pasta with tomato sauce", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 500 g pasta\n- 1 onion" })
  local side = run("dinners", { week = monday, thursday = "Soup and bread" })
  eq(side.message .. side.offer.choices[2].label, "Dinner on Thu 24 Dec: Soup and bread. 4 ingredients missing.Add all 4", "the recipe, and what goes with it")
  run("undo_all", run("week_add", adding(side)).undo)
  eq(panel("bread"), "[x] bread: for Soup and bread", "bread is an ingredient")
  html = W.body(env("2026-12-22"))
  truthy(html:find('>Soup</a> and bread', 1, true), "her words, with the link on the recipe")
  truthy(html:find('data-fh-form="recipe_change"', 1, true), "and the recipe can be corrected")
  falsy(html:find("fh-bare", 1, true), "nothing is said to have no recipe")
  local wide = run("dinner_move", { from = "2026-12-24", to = "2026-12-30", dish = "Soup and bread", there = "" })
  eq(wide.message, "Soup and bread moved to Wed 30 Dec. 4 ingredients missing.", "it moves as it is")
  run("undo_all", wide.undo)
  eq(W.plan_dinner(env("2026-12-22"), "2026-12-25", "Soup, Curry").message,
    "Dinner on Fri 25 Dec: Soup, Curry. 7 ingredients missing this week.", "two recipes, from the capture box")
  eq(panel("carrots"), "[x] 6 carrots: for Soup and bread and Soup, Curry", "with the carrots of both")
  local maybe = run("dinners", { week = monday, saturday = "Soup / Pasta" })
  eq(maybe.message, "Dinner on Sat 26 Dec: Soup / Pasta. Did you mean Pasta with tomato sauce?", "the other half may be a recipe, too")
  run("dinners", maybe.offer.choices[1].op)
  eq(plan_rows()[1].meta.dinners.saturday, "Soup / Pasta with tomato sauce", "put in its place")
  run("dinners", { week = monday, thursday = "", friday = "", saturday = "" })
  run("recipe_add", { name = "Pie", ingredients = "4 apples", week = monday })
  run("dinners", { week = monday, friday = "Pie and cream" })
  eq(W.offer_saved(env("2026-12-22"), monday, "Pie").choices[2].label, "Add ingredients", "after writing the recipe of a part")

  -- A dish that is bought as it is.
  start()
  run("dinners", { week = monday, thursday = "Fish fingers", friday = "Soup", saturday = "Leftovers", sunday = "at Grandma's" })
  run("week_add", { from = "2026-12-22", to = "2026-12-27" })
  html = W.body(env("2026-12-22"))
  truthy(html:find("Fish fingers <small>no recipe</small>", 1, true), "said in its line")
  falsy(html:find("Leftovers <small>", 1, true) or html:find("Grandma's <small>", 1, true), "leftovers ask for nothing")
  local _, buttons = html:gsub('aria%-label="Put it on the list: Fish fingers"', "")
  eq(buttons, 1, "one tap")
  local bought = run("dish_buy", { week = monday, dish = "Fish fingers" })
  eq(bought.message, "Added fish fingers to the shopping list.", "onto the list")
  truthy(W.body(env("2026-12-22")):find("Ingredients: nothing is missing", 1, true), "then it is covered")
  eq(select(2, W.shop_html(env("2026-12-22"))), "", "on Shopping, too")
  clear()
  truthy(W.body(env("2026-12-22")):find("Ingredients: nothing is missing", 1, true), "and stays so once it is bought")
  eq(run("dinners", { week = after, monday = "fish fingers" }).message, "Dinner on Mon 28 Dec: fish fingers. Not on the list: fish fingers.", "the next time it is known")
  local gone_dish = run("dinners", { week = after, monday = "" })
  eq(gone_dish.offer, nil, "and nothing of it is left behind")
  start()
  run("dinners", { week = monday, thursday = "Fish fingers" })
  run("shop_add", { text = "fish fingers" })
  bought = run("dish_buy", { week = monday, dish = "Fish fingers" })
  eq(bought.message, "That is on the shopping list already: fish fingers.", "nothing twice")
  run("undo_all", bought.undo)
  truthy(select(2, W.shop_html(env("2026-12-22"))):find("Fish fingers <small>no recipe</small>", 1, true), "undo asks again")
  eq(select(2, run("dish_buy", { week = monday, dish = "Pizza" })), "That dinner is not planned any more. Reload the page.", "only what is planned")

  -- Two people plan the same day.
  start()
  local function as(name, args)
    local mine = env("2026-12-22")
    mine.me = { short = name }
    return done(H.op("dinners", args, mine))
  end
  as("Jonas", { week = monday, thursday = "Pizza", was_thursday = "" })
  local both_planned = as("Mira", { week = monday, thursday = "Risotto", was_thursday = "" })
  truthy(both_planned.message:find("Dinner on Thu 24 Dec: Risotto instead of Pizza, which Jonas just added.", 1, true), "she is told")
  as("Mira", both_planned.undo)
  eq(plan_rows()[1].meta.dinners.thursday, "Pizza", "with undo")
  falsy(as("Mira", { week = monday, thursday = "Risotto", was_thursday = "pizza" }).message:find("instead", 1, true), "but not of what she saw")
  truthy(as("Lena", { week = monday, thursday = "", was_thursday = "Pizza" }).message:find("Risotto, which Mira just added, is gone.", 1, true), "nor does it go in silence")
  run("dinners", { week = monday, friday = "Stew" })
  truthy(as("Mira", { week = monday, friday = "Pizza", was_friday = "" }).message:find("instead of Stew, which somebody just added.", 1, true), "without a name")

  -- What no dinner needs any more, on the Shopping page.
  start()
  run("dinners", { week = monday, thursday = "Curry", friday = "Soup" })
  run("week_add", { from = "2026-12-22", to = "2026-12-27" })
  run("dinners", { week = monday, thursday = "Pizza" })
  local list_html = S.body_html(env("2026-12-22"))
  truthy(list_html:find(">1 cauliflower</span><span class=\"fh-sr-only\">, </span><span class=\"fh-buy__for\">no dinner needs this now<", 1, true), "said below the item")
  truthy(list_html:find("more than the dinners need now", 1, true), "or of a part")
  eq(select(2, list_html:gsub("no dinner needs this", "")), 3, "and of nothing else")
  truthy(list_html:find('id="shop-leftover-1"', 1, true) and list_html:find("Take the ticked ones off", 1, true), "and taken off together, with a tick for each of four")
  do
    local offered, open = {}, function() return #S.lists(tax)[1].open end
    for pick in list_html:gmatch('name="shown%[%]" value="([^"]+)"') do offered[#offered + 1] = pick end
    local at_first = open()
    local r = run("week_take_off", { shown = offered, picks = { offered[1] } })
    truthy(r.message:find("^Off the list: .* The rest stays%.$"), r.message)
    eq(open(), at_first - 1, "only that one")
    falsy(S.body_html(env("2026-12-22")):find("shop-leftover-1", 1, true), "and she is not asked again")
    done(H.op("undo_all", r.undo, env("2026-12-22")))
    eq(open(), at_first, "undone")
    eq(select(2, S.body_html(env("2026-12-22")):gsub("no dinner needs this", "")), 3, "and asked again")
    r = run("week_take_off", { shown = offered })
    eq(r.message, "They stay on the list.", "nothing ticked")
    done(H.op(r.undo.op, r.undo, env("2026-12-22")))
  end
  local spare = nil
  for _, item in pairs(W.unneeded(env("2026-12-22"))) do if item[1] == "no dinner needs this now" then spare = item end end
  run("week_take_off", spare.keep)
  eq(select(2, S.body_html(env("2026-12-22")):gsub("no dinner needs this", "")), 2, "until she keeps it")
  -- A store's own list has nothing to do with the dinners.
  local store = run("shop_list_new", { name = "Drugstore" }).goto_url:match("list=(%d+)")
  run("dinners", { week = monday, saturday = "Stew" })
  truthy(S.body_html(env("2026-12-22")):find("Stew", 1, true) and S.body_html(env("2026-12-22")):find("missing", 1, true), "the everyday list says what is missing")
  falsy(S.body_html(env("2026-12-22", { list = store })):find("missing", 1, true), "the other one does not")

  -- Whom it may not agree with.
  start()
  mah.db.create_note({ name = "Noodles", note_type_id = tax.notes.recipe, meta = "{}", description = "## Ingredients\n\n- 250 g noodles\n- 3 tbsp peanut butter" })
  run("dinners", { week = monday, tuesday = "Noodles" })
  run("shop_add", { text = "peanuts, nutmeg" })
  local function with_theo(query)
    local with = env("2026-12-22", query)
    with.people[1].home, with.people[1].allergies = true, "Peanuts (severe); Eggs"
    return with
  end
  local hint = '<span class="fh-sr-only">Allergy, </span>Peanuts: Lena</span>'
  local _, n = W.body(with_theo()):gsub("<button.-</button>", ""):gsub(hint:gsub("%p", "%%%0"), "")
  eq(n, 3, "at the dinner, at its row of the plan and at the ingredient")
  local warned = with_theo()
  eq(done(H.op("dinners", { week = monday, thursday = "Noodles" }, warned)).message,
    "Dinner on Thu 24 Dec: Noodles. Contains peanuts: Lena. Not on the list: 500 g noodles and peanut butter.", "and right after planning it")
  run("dinners", { week = monday, thursday = "" })
  truthy(W.dinner_html(with_theo(), "2026-12-22"):find(hint, 1, true), "on Today")
  _, n = S.body_html(with_theo()):gsub(hint:gsub("%p", "%%%0"), "")
  eq(n, 2, "on Shopping: at the dinner, and at the peanuts, not at the nutmeg")
  falsy(W.body(env("2026-12-22")):find("fh-sr-only\">Allergy", 1, true), "nobody's allergy, no label")
  -- On an idea, after writing a recipe down, and on its page.
  run("dinners", { week = monday, tuesday = "" })
  truthy(W.body(with_theo({ week = "2026-12-28" })):find("Noodles " .. '<span class="fh-pill fh-pill--warn fh-allergy">' .. hint, 1, true), "at the idea")
  local pancakes = done(H.op("recipe_add", { name = "Pancakes", ingredients = "2 Eier\nMehl" }, with_theo()))
  eq(pancakes.message, "Recipe saved: Pancakes. 2 ingredients: 2 Eier and Mehl. Contains eggs: Lena.", "said when it is saved")
  local all_people, taxonomy = FH.ui.people, FH.core.taxonomy
  FH.core.taxonomy = function() return tax end
  FH.ui.people = function() return with_theo().people end
  local page = W.recipe_allergies({ entity_type = "note", entity_id = pancakes.undo.id })
  truthy(page:find("Eggs: Lena", 1, true) and page:find("no guarantee", 1, true), "on its page")
  eq(W.recipe_allergies({ entity_type = "note", entity_id = 999999 }), "", "nothing to read")
  FH.ui.people = function() return {} end
  eq(W.recipe_allergies({ entity_type = "note", entity_id = pancakes.undo.id }), "", "nor for somebody who may not see the person")
  FH.ui.people, FH.core.taxonomy = all_people, taxonomy

  -- A recipe in a few lines.
  start()
  local saved = run("recipe_add", { name = " Fish  tacos ", ingredients = "Ingredients:\n- 4 fish fingers\r\n1 lime, juiced\n\nFor the sauce\n\226\128\162 salt and pepper\n3. yoghurt", how = "Fry.\nFold." })
  eq(saved.message, "Recipe saved: Fish tacos. 4 ingredients: 4 fish fingers, 1 lime, juiced, salt and pepper and yoghurt.", "saved, and she sees how it was read")
  eq(saved.offer.label .. " " .. run("dinner_page", saved.offer.op).goto_url, "Plan it /plugins/family-hub/week?week=" .. monday .. "&recipe=" .. saved.undo.id .. "#pick", "planned for no day, so she can choose one")
  run("dinners", { week = monday, friday = "crumble" })
  saved.next = run("recipe_add", { name = "Crumble", ingredients = "4 apples", week = monday })
  eq(run("week_add", saved.next.offer.choices[2].op).message, "Added 4 apples to the shopping list.", "for a planned dish, the ingredients are next")
  local note = host.stores.note[saved.undo.id]
  eq(note.note_type_id, tax.notes.recipe, "an ordinary recipe note")
  eq(note.description, "## Ingredients\n\n- 4 fish fingers\n- 1 lime, juiced\n\nFor the sauce:\n\n- salt and pepper\n- yoghurt\n\n## How to make it\n\nFry.\nFold.", "as a recipe is written")
  eq(ing(note.description), "4 fish fingers|1 lime, juiced|salt and pepper|yoghurt", "and read")
  truthy(select(2, run("recipe_add", { name = "fish tacos", ingredients = "fish" })):find("already", 1, true), "no second one of that name")
  eq(select(2, run("recipe_add", { name = "Air", ingredients = " \n- \nIngredients" })), "Write at least one ingredient, each on a line of its own.", "without ingredients there is no recipe")
  note.description = "Changed"
  falsy(run("recipe_undo", saved.undo), "a recipe that was changed since is not deleted")
  note.description = saved.undo.now
  run("recipe_undo", saved.undo)
  eq(host.stores.note[saved.undo.id], nil, "undo removes it")

  -- As it is typed again. dinners_test.lua changes one.
  local text = "By Helga.\n\n## Ingredients\n\nFor the dough:\n* 500 g **flour**\n\n### For the top\n- 2 onions\n- salt\n\n## Steps\n- Bake"
  local cake = mah.db.create_note({ name = "Onion cake", note_type_id = tax.notes.recipe, meta = "{}", description = text }).id
  local typed = W.ingredients_typed({ description = text, blocks = {} })
  eq(typed, "500 g flour\n\nFor the top:\n2 onions\nsalt", "as she would type it")
  eq(W.ingredients_typed({ description = "## Ingredients\n- 1 egg\nBeat it well first.\n- milk", blocks = {} }), nil, "words in between: on its own page")
  eq(W.ingredients_typed({ blocks = { { type = "todos", content = { items = { { label = "2 eggs" } } } } } }), nil, "a to-do block, too")
  local known, refused = H.op("recipe_add", { name = "onion CAKE", ingredients = "x" }, env("2026-12-22"))
  eq(tostring(known) .. refused.url, "false/note?id=" .. cake, "the refusal leads to the recipe there is")

  local bare = mah.db.create_note({ name = "Mystery", note_type_id = tax.notes.recipe, meta = "{}", description = "Just know it." }).id
  local filled = run("recipe_change", { id = bare, ingredients = "2 eggs\nflour" })
  eq(host.stores.note[bare].description, "## Ingredients\n\n- 2 eggs\n- flour\n\n## How to make it\n\nJust know it.", "in front of what it says")
  falsy(run("recipe_change", { id = bare, ingredients = "sugar", was_ingredients = "" }), "somebody else was faster")
  run(filled.undo.op, filled.undo)
  eq(host.stores.note[bare].description, "Just know it.", "and back")
  mah.db.create_note_block(bare, { type = "text", content = { text = "## Steps\n- Whisk" } })
  filled = run("recipe_change", { id = bare, ingredients = "2 eggs" })
  eq(host.stores.note[bare].blocks[1].content.text, "## Ingredients\n\n- 2 eggs\n\n## Steps\n- Whisk", "a recipe of blocks keeps them")
  run(filled.undo.op, filled.undo)
  eq(host.stores.note[bare].blocks[1].content.text, "## Steps\n- Whisk", "undone in the block")
end

-- Names that are nearly right, and allergies -------------------------------------------
do
  local all = { { name = "Pasta with tomato sauce" }, { name = "Potato pancakes" }, { name = "Lentil soup" }, { name = "Tomato soup" }, { name = "Fish pie" } }
  local function near(dish)
    local out = {}
    for i, row in ipairs(W.near(dish, all)) do out[i] = row.name end
    return table.concat(out, "|")
  end
  for dish, want in pairs({
    pasta = "Pasta with tomato sauce", Pancakes = "Potato pancakes", ["potatoe pancake"] = "Potato pancakes", ["lentil suop"] = "Lentil soup", ["lentil sop"] = "Lentil soup",
    soup = "Lentil soup|Tomato soup", ["tomato pasta"] = "Pasta with tomato sauce", dish = "", ["fish fingers"] = "", pizza = "", ["the"] = "", past = "Pasta with tomato sauce",
  }) do eq(near(dish), want, "recipes like " .. dish) end

  eq(near("Grandma's tomato soup") .. "/" .. near("pie"), "Tomato soup/Fish pie", "a recipe that is named in full in it")

  -- What the words of a dinner mean.
  local known = { recipes = W.by_name({ { id = 1, name = "Lentil soup" }, { id = 2, name = "Pasta" }, { id = 3, name = "Pasta with tomato sauce" },
    { id = 4, name = "Vegetable curry" }, { id = 5, name = "Fish and chips" } }), ready = { ["fish fingers"] = true }, people = { { short = "Helga" } } }
  local function means(dish)
    local read, names = W.read_dish(dish, known), {}
    for i, row in ipairs(read.rows) do names[i] = row.name end
    local words = ""
    for _, part in ipairs(read.parts) do words = words .. part.text end
    eq(words, dish, "nothing of her words is lost")
    return read.known and table.concat(names, "+") .. "|" .. table.concat(read.things, "+") or "-"
  end
  for dish, want in pairs({
    ["Lentil soup and bread"] = "Lentil soup|bread", ["lentil soup with salad"] = "Lentil soup|salad", ["Lentil soup / Pasta"] = "Lentil soup+Pasta|",
    ["Lentil soup + Vegetable curry"] = "Lentil soup+Vegetable curry|", ["Pasta with tomato sauce"] = "Pasta with tomato sauce|",
    ["Pasta with tomato sauce, salad and bread"] = "Pasta with tomato sauce|salad+bread", ["Pasta with pesto"] = "Pasta|pesto", ["Pasta & some salad"] = "Pasta|salad",
    ["Bread und Lentil soup"] = "Lentil soup|Bread", ["Pasta mit Salat"] = "Pasta|Salat", ["Lentil soup/Pasta"] = "Lentil soup+Pasta|", ["Lentil soup (with bread)"] = "Lentil soup|bread",
    ["Fish and chips"] = "Fish and chips|", ["Fish and chips and peas"] = "Fish and chips|peas", ["Lentil soup with Helga and friends"] = "Lentil soup|",
    ["Lentil soup, leftovers"] = "Lentil soup|", ["Lentil soup!"] = "Lentil soup|", ["Fish fingers with peas"] = "|fish fingers+peas",
    ["Lentil soup w/ bread"] = "Lentil soup|bread", ["Lentils and soup"] = "-", ["Pasta salad"] = "-", ["and"] = "-", [""] = "-", ["/"] = "-", ["Pasta and"] = "Pasta|",
  }) do eq(means(dish), want, "what is meant by " .. dish) end
  for dish, want in pairs({ ["Leftovers"] = false, ["eating out"] = false, ["Pizza delivery"] = false, ["at Grandma's"] = false, ["Helga's"] = false, ["Restaurant"] = false,
    ["take away"] = false, ["?"] = false, ["Fish fingers"] = true, ["Grandma's lasagne"] = true, ["Bread out of the oven"] = true }) do eq(W.cooked(dish), want, "cooked: " .. dish) end

  -- Several ingredients on one line.
  for line, want in pairs({
    ["500g pasta, 2 tins tomatoes, garlic (2 cloves)"] = "500g pasta|2 tins tomatoes|garlic (2 cloves)", ["chicken, diced"] = "chicken, diced", ["onions, finely chopped"] = "onions, finely chopped",
    ["1 onion, finely chopped, 2 carrots, peeled and diced"] = "1 onion, finely chopped|2 carrots, peeled and diced", ["pasta, tomatoes, garlic"] = "pasta|tomatoes|garlic",
    ["1,5 l milk"] = "1,5 l milk", ["1 l milk, \194\189 lemon"] = "1 l milk|\194\189 lemon", ["tomatoes (2 tins, drained, 400 g each)"] = "tomatoes (2 tins, drained, 400 g each)",
    ["chicken breast, skinless, cut into strips"] = "chicken breast, skinless, cut into strips", ["onions, minced meat, chopped tomatoes"] = "onions|minced meat|chopped tomatoes",
    ["carrots, 2 cm thick"] = "carrots, 2 cm thick", ["salt, pepper"] = "salt, pepper", ["rice; peas"] = "rice|peas",
    ["frozen peas, 1 bag"] = "frozen peas, 1 bag", ["mozzarella, 2 balls"] = "mozzarella, 2 balls", ["carrots, 2"] = "carrots, 2", ["carrots, onions, leek"] = "carrots|onions|leek",
    ["mozzarella, 2 balls, basil, 1 bunch"] = "mozzarella, 2 balls, basil, 1 bunch", ["flour, 200g, sugar, eggs"] = "flour, 200g|sugar|eggs", ["lemon, \194\189"] = "lemon, \194\189",
    ["peas, 1 \194\189 bags"] = "peas, 1 \194\189 bags", ["Mozzarella, 2 Kugeln"] = "Mozzarella, 2 Kugeln", ["butter, softened, plus some for the tin"] = "butter, softened, plus some for the tin",
    ["1 cucumber, mozzarella and basil"] = "1 cucumber|mozzarella|basil", ["1 onion, peeled and chopped"] = "1 onion, peeled and chopped", ["1 lemon, juice and zest"] = "1 lemon, juice and zest",
    ["1 pack of tortellini, ham and cheese"] = "1 pack of tortellini, ham and cheese", ["2 peppers, red and yellow"] = "2 peppers, red and yellow", ["1 cucumber, basil"] = "1 cucumber, basil",
  }) do eq(table.concat(W.typed_items(line), "|"), want, "read as typed: " .. line) end

  local function hints(allergy, text)
    return table.concat(W.allergy_hints(W.allergies({ { home = true, short = "Theo", allergies = allergy } }), { text }), "|")
  end
  for _, c in ipairs({
    { "Peanuts", "3 tbsp peanut butter", "Peanuts: Theo" }, { "peanuts", "50g peanuts", "Peanuts: Theo" }, { "Peanuts", "300 g walnuts", "" },
    { "Peanuts", "100 g mixed nuts", "May have peanuts: Theo" }, { "Peanuts", "nuts, chopped", "May have peanuts: Theo" }, { "Peanuts", "trail mix", "May have peanuts: Theo" },
    { "Peanuts", "50 g pine nuts", "" }, { "Eggs", "mixed nuts", "" }, { "Peanuts", "1 nutmeg", "" }, { "Nuts", "mixed nuts", "Nuts: Theo" },
    { "Nuts", "1 pinch nutmeg", "" }, { "Nuts", "400 ml coconut milk", "" }, { "tree nuts", "100 g mixed nuts", "Tree nuts: Theo" },
    { "Egg", "2 eggs", "Egg: Theo" }, { "Eggs", "1 eggplant", "" }, { "Cow\226\128\153s milk", "1 l milk", "Cow\226\128\153s milk: Theo" },
    { "Milk", "400 ml coconut milk", "" }, { "Nuts", "nut-free muesli", "" }, { "Severe allergy to eggs, fish", "Fish pie with egg", "Severe allergy to eggs: Theo|Fish: Theo" },
    { "None", "2 eggs", "" }, { "no known allergies", "2 eggs", "" }, { "not eggs", "2 eggs", "" }, { "\195\132pfel", "2 \195\132pfel", "\195\132pfel: Theo" },
    -- English and German, and what is made of it.
    { "Peanuts", "50 g Erdn\195\188sse", "Peanuts: Theo" }, { "Erdnuss", "3 tbsp peanut butter", "Erdnuss: Theo" }, { "Erdn\195\188sse", "Erdnussbutter", "Erdn\195\188sse: Theo" },
    { "Nuts", "200 g gemahlene Haseln\195\188sse", "Nuts: Theo" }, { "N\195\188sse", "100 g walnuts", "N\195\188sse: Theo" }, { "Hazelnut", "Haselnusskerne", "Hazelnut: Theo" },
    { "Haselnuss", "100 g almonds", "" }, { "Mandel", "ground almonds", "Mandel: Theo" }, { "Nuts", "1 Prise Muskatnuss", "" }, { "Nuts", "Kokosnuss", "" },
    { "Milk", "200 ml Sahne", "Milk: Theo" }, { "Milch", "100 g parmesan", "Milch: Theo" }, { "Milch", "Vollmilch", "Milch: Theo" }, { "Milk", "Hafermilch", "" },
    { "Milk", "Kokosmilch", "" }, { "Milk", "3 tbsp peanut butter", "" }, { "Milk", "50 g butter", "Milk: Theo" }, { "Cheese", "1 l milk", "" }, { "Lactose", "1 Becher Sahne", "Lactose: Theo" },
    { "Egg", "3 Eier", "Egg: Theo" }, { "Ei", "2 eggs", "Ei: Theo" }, { "Eier", "1 Ei", "Eier: Theo" }, { "Ei", "Reis", "" }, { "Eggs", "Eisbergsalat", "" },
    { "Wheat", "500 g Weizenmehl", "Wheat: Theo" }, { "Weizen", "500 g flour", "Weizen: Theo" }, { "Gluten", "Mehl", "Gluten: Theo" }, { "Gluten", "Reismehl", "" }, { "Gluten", "rice flour", "" },
    { "Soja", "tofu", "Soja: Theo" }, { "Soy", "4 EL Sojaso\195\159e", "Soy: Theo" }, { "Sesame", "Sesam\195\182l", "Sesame: Theo" }, { "Fish", "R\195\164ucherlachs", "Fish: Theo" },
    { "Fisch", "2 tins tuna", "Fisch: Theo" }, { "Shrimps", "200 g Garnelen", "Shrimps: Theo" }, { "Krebs", "crab", "Krebs: Theo" }, { "Shellfish", "Garnelen", "Shellfish: Theo" },
    { "Celery", "1/2 Knolle Sellerie", "Celery: Theo" }, { "Senf", "1 tsp mustard", "Senf: Theo" }, { "Lupin", "Lupinenmehl", "Lupin: Theo" }, { "Allergie gegen N\195\188sse", "walnuts", "Allergie gegen N\195\188sse: Theo" },
    { "Peanuts", "Erdnussfrei", "" }, { "Nuts", "doughnuts", "" }, { "Fish", "fish fingers", "Fish: Theo" }, { "Tree nuts", "peanuts", "Tree nuts: Theo" },
  }) do eq(hints(c[1], c[2]), c[3], c[1] .. " in " .. c[2]) end
  local function contains(allergies, text) return tostring(W.contains({ people = { { home = true, short = "Theo", allergies = allergies } } }, { text })) end
  eq(contains("Severe allergy to eggs, Peanuts", "egg and peanuts"), "eggs: Theo, peanuts: Theo", "in a sentence")
  eq(contains("Erdnuss", "peanuts"), "Erdnuss: Theo", "a German word keeps its capital")
  eq(contains("Eggs", "rice"), "nil", "nothing to say")
  eq(#W.allergies({ { short = "Helga", allergies = "Eggs" } }), 0, "only of the people who live here")
  eq(W.allergy_hints(W.allergies({ { home = true, short = "Theo", allergies = "Nuts" }, { home = true, short = "Lena", allergies = "nuts" } }), { "nuts" })[1], "Nuts: Theo and Lena", "one label for both")
end

-- Amounts ------------------------------------------------------------------------
do
  local Q = FH.amounts
  local function both(a, b) return Q.sum(Q.read(a), Q.read(b)).label end
  eq(both("1 kg flour", "500 g flour"), "1.5 kg flour", "kilos and grams")
  eq(both("1/2 lemon", "1 lemon"), "1.5 lemons", "fractions")
  eq(both("1 tin of tomatoes", "1 tin tomatoes"), "2 tins of tomatoes", "units in the plural")
  eq(both("flour (200 g + 2 tbsp)", "100 g flour"), "300 g and 2 tbsp flour", "several amounts, as they were written once")
  eq(both("200 g and 4 carrots", "1 carrot"), "200 g and 5 carrots", "and as they are written now")
  eq(both("3 onions and some more", "1 onion"), "4 onions", "some more is no amount")
  local function read(text)
    local q = Q.read(text)
    return Q.amounts(q) .. "|" .. q.key
  end
  for text, want in pairs({
    ["Butter 500g"] = "500 g|butter", ["potatoes 3 kg"] = "3 kg|potato", ["eggs x6"] = "6|egg", ["eggs 6x"] = "6|egg", ["Eggs x 6"] = "6|egg",
    ["milk, 1,5 l"] = "1.5 l|milk", ["cream 1/2 l"] = "500 ml|cream", ["salt and pepper"] = "|salt and pepper", ["2 and a half kg flour"] = "2.5 kg|flour",
    ["eggs 6"] = "6|egg", ["Eier 10"] = "10|eier", ["WD 40"] = "|wd 40", ["wd 40"] = "|wd 40", ["flour type 405"] = "|flour type 405", ["nappies size 4"] = "|nappies size 4",
    ["AAA 4"] = "|aaa 4", ["sunscreen 50"] = "|sunscreen 50", ["vitamin B 12"] = "|vitamin b 12", ["ibuprofen 400 mg"] = "|ibuprofen 400 mg", ["7 up"] = "7|up", ["500 g"] = "500|g", ["x2"] = "|x2",
  }) do eq(read(text), want, "the amount of " .. text) end
  eq(Q.missing(Q.read("1,5 l milk"), Q.read("500 ml milk")).label, "1 l milk", "what is missing")
  eq(Q.missing(Q.read("2 tbsp olive oil"), Q.read("1 bottle olive oil")), nil, "a spoonful is met by any bottle")
  eq(Q.missing(Q.read("2 cans tomatoes"), Q.read("2 tins tomatoes")), nil, "a can is a tin")
  eq(both("1 tin tomatoes", "1 can of tomatoes"), "2 tins tomatoes", "one line")
  for label, want in pairs({
    ["2 tbsp olive oil"] = "olive oil", ["3 cloves garlic"] = "garlic", ["1 pinch of salt"] = "salt", ["garlic (2 cloves)"] = "garlic", ["2 Zehen Knoblauch"] = "Knoblauch",
    ["200 g and 2 tbsp flour"] = "200 g flour", ["1 bottle olive oil"] = "1 bottle olive oil", ["olive oil"] = "olive oil", ["4 carrots"] = "4 carrots", ["2 tbsp"] = "2 tbsp",
  }) do eq(Q.for_shop(label), want, "in the shop: " .. label) end
  eq(Q.missing(Q.read("2 tins of tomatoes"), Q.read("1 kg tomatoes")).label, "2 tins of tomatoes", "what cannot be compared is missing")
  eq(Q.read("2 x couscous").key, "couscous", "2 x")
  eq(Q.read("2 1/2 cups flour").parts[1].n, 2.5, "a whole and a fraction")
  eq(Q.read("2-3 carrots").parts[1].n, 3, "the larger end of a range")
  eq(Q.read("1/0 carrots").parts[1], nil, "nonsense is no amount")
end

-- A line for one day -----------------------------------------------------------
do
  local ppl = { { id = 502, name = "Lena Example" } }
  local r = FH.capture.parse("call Helga before Friday", { today = "2026-12-22", people = ppl, kind = "todo", day = "2026-12-24" })
  eq(r.title .. r.date, "call Helga before Friday2026-12-24", "a chosen day wins and the words stay")
  r = FH.capture.parse("Lena: swimming 17:00", { today = "2026-12-22", people = ppl, kind = "todo", day = "2026-12-24" })
  eq(r.title .. r.time .. r.person_id, "swimming17:00502", "the rest of the line is still read")
end


-- Who has some days of a daily job while somebody is away stands in the line of the job.
do
  local usual = { id = 5, key = "todo:5", rule = "todo_due", repeats = "daily", date = "2026-12-24" }
  local stand = { id = 9, key = "todo:9", rule = "todo_due", repeats = "daily", date = "2026-12-22", stands_for = 5 }
  -- What comes every day is said once, and who takes Theo with it.
  local function run(over)
    local one = { rule = "event_date", carrier = "event", id = 7, key = "event:7", date = "2026-12-22", title = "School", repeats = "weekdays" }
    for k, v in pairs(over) do one[k] = v end
    return #FH.week.daily_apart({ one })
  end
  eq(run({}) .. run({ time = "08:00" }) .. run({ with = "all of us" }) .. run({ title = "pick up Theo" }) .. run({ title = "Judo", with = "Jonas" }) .. run({ rule = "todo_due", title = "pick up Theo" }), "000100", "in the grid: only whom nobody fetches yet")
  eq(run({ title = "Judo", with = "Jonas", clashes = { "Jonas also: 08:00 Dentist" } }) .. run({ title = "Judo", with = "in turns with Jonas" }) .. run({ title = "Judo", with = "Jonas", may_be_away = "Jonas leaves that day" }), "111", "and the day on which it does not work out, or whose turn it is")
  local ride = { rule = "event_date", carrier = "event", id = 7, key = "event:7", date = "2026-12-22", title = "Judo", repeats = "daily", with = "Jonas" }
  local with_helga = { rule = "event_date", carrier = "event", id = 8, key = "event:8", date = "2026-12-23", title = "Judo", with = "Helga", stands_for = 7 }
  local _, _, _, apart = FH.week.daily_apart({ ride, with_helga })
  eq(table.concat(apart["event7"], ","), "Wed", "and the line says on which day it is somebody else")
  local _, daily, days = FH.week.daily_apart({ stand, usual })
  eq(#daily .. " " .. daily[1].id .. " " .. daily[1].meanwhile.id, "1 9 5", "one line, for the one that is due first")
  eq(days[daily[1].key][1].date .. " " .. days[daily[1].key][2].date, "2026-12-22 2026-12-24", "with the days of both")
end

H.finish()
