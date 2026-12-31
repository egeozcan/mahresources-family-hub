-- Unit tests for the hub: the exact query list, and the model built from canned
-- rows. The Playwright specs check the same hub against a real server.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()

local eq, truthy = H.eq, H.truthy
local Hub = FH.hub

-- A taxonomy with a distinct id per carrier.
local tax = { groups = {}, notes = {}, resources = {}, default_resource_category = 1 }
local next_id = 10
for _, spec in ipairs(FH.carriers) do
  local bucket = ({ group = "groups", note = "notes", resource = "resources" })[spec.kind]
  tax[bucket][spec.key] = next_id
  next_id = next_id + 1
end

local TODAY = "2026-12-20"

local function find(list, key)
  for _, q in ipairs(list) do
    if q.key == key then return q end
  end
  return nil
end

-- The query list ---------------------------------------------------------------
local list = Hub.queries(tax, TODAY, {})
eq(#list, 27, "exactly 27 queries per render")

local expected_keys = {
  "persons", "events", "trips", "contracts", "vehicles", "projects", "residences",
  "id_documents", "receipts", "to_file_resources", "pinned_resources", "recent_resources",
  "inbox_default", "inbox_unowned",
  "todos", "todos_undated", "done_today", "itineraries", "visit_logs", "to_file_notes", "recent_notes", "shared_notes", "pinned_notes",
  "count_groups", "count_resources", "count_notes", "contract_totals",
}
for i, key in ipairs(expected_keys) do
  eq(list[i] and list[i].key, key, "query " .. i .. " is " .. key)
end

local count = { group = 0, resource = 0, note = 0, rows = 0 }
for _, q in ipairs(list) do
  local entity = q.query:match("type = (%a+)")
  if q.kind == "rows" then
    count.rows = count.rows + 1
    truthy(q.query:find("GROUP BY", 1, true), q.key .. " groups")
  else
    count[entity] = count[entity] + 1
    local order = q.query:match(" ORDER BY (.+)$")
    truthy(order, q.key .. " has ORDER BY")
    if q.key == "recent_resources" or q.key == "recent_notes" or q.key == "inbox_default" or q.key == "inbox_unowned" then
      eq(order, "created DESC", q.key .. " lists newest first, so a long import keeps the newest")
    elseif q.key == "persons" or q.key == "events" then
      eq(order, "name ASC", q.key .. " are fetched whole and sorted in Lua")
    else
      truthy(order and order:match("ASC$"), q.key .. " is ordered ascending: " .. tostring(order))
    end
  end
end
eq(count.group, 7, "7 group queries")
eq(count.resource, 7, "7 resource queries")
eq(count.note, 9, "9 note queries")
eq(count.rows, 4, "4 grouped queries")

-- Every query runs with scope global and limit 100.
do
  local seen = {}
  _G.mah = {
    db = { mrql_query = function(query, opts)
      seen[#seen + 1] = { query = query, opts = opts }
      return { items = {}, rows = {} }
    end },
  }
  local data = Hub.fetch(list)
  eq(#seen, 27, "fetch runs every query")
  for _, s in ipairs(seen) do
    eq(s.opts.scope, "global", "scope global: " .. s.query)
    eq(s.opts.limit, 100, "limit 100: " .. s.query)
  end
  eq(data.trips.truncated, false, "an empty result is not truncated")
end

-- Truncation: a full page of 100 flags the key, except a complete fetch.
do
  _G.mah = {
    db = { mrql_query = function(q)
      local items = {}
      for i = 1, q:find("OFFSET 200", 1, true) and 7 or 100 do items[i] = { id = i, name = "x" } end
      return { items = items }
    end },
  }
  local data = Hub.fetch({ { key = "trips", query = "q", kind = "items" }, { key = "persons", query = "p", kind = "items", complete = true } })
  eq(data.trips.truncated, true, "100 rows is truncated")
  eq(data.persons.truncated, false, "a fetch-whole set is read to its end")
  eq(#data.persons.items, 207, "page by page")
  eq(Hub.fetch({ { key = "events", query = "e OFFSET", kind = "items", complete = true } }).events.truncated, false, "an end is an end")
end

-- A failing query becomes that key's error, never an error of the page.
do
  _G.mah = { db = { mrql_query = function() return nil, "boom" end } }
  local data = Hub.fetch({ { key = "trips", query = "q", kind = "items" } })
  eq(data.trips.err, "boom", "the error is kept on the key")
  eq(#data.trips.items, 0, "and the rows are empty")
end

-- Date predicates follow the guarded rule.
do
  local q = find(list, "id_documents").query
  truthy(q:find('meta.expires_on != ""', 1, true), "id documents guard empty dates")
  truthy(q:find('meta.expires_on < "2027-06-18"', 1, true), "id documents window ends 180 days out, exclusive")
  eq(q:find("meta.expires_on >=", 1, true), nil, "id documents include everything already expired")
  local trips = find(list, "trips").query
  truthy(trips:find('meta.starts_on >= "2026-12-20"', 1, true), "trips start today")
  truthy(trips:find('meta.starts_on < "2027-02-18"', 1, true), "trips end 60 days out")
  local it = find(list, "itineraries").query
  truthy(it:find('startDate >= "2026-12-20"', 1, true), "itineraries use the native start date")
  eq(it:find('startDate != ""', 1, true), nil, "no empty-string guard on a native date")
  truthy(find(list, "inbox_default").query:find("category = 1 ", 1, true), "inbox reads the Default category id")
  truthy(find(list, "inbox_unowned").query:find("owner IS NULL", 1, true), "inbox reads unowned resources")
  truthy(find(list, "contract_totals").query:find("SUM(meta.cost)", 1, true), "contract total is grouped")
  truthy(find(list, "contract_totals").query:find("GROUP BY meta.billing", 1, true), "contract total groups by billing")
end

-- Without a grid the window starts today; a later month widens the end.
do
  local plain = Hub.queries(tax, TODAY, {})
  local wide = Hub.queries(tax, TODAY, { grid_from = "2027-03-01", grid_to = "2027-04-01" })
  eq(#wide, 27, "a shifted month still runs 27 queries")
  truthy(find(plain, "trips").query:find('meta.starts_on >= "2026-12-20"', 1, true), "the window starts today")
  truthy(find(wide, "trips").query:find('meta.starts_on >= "2026-12-20"', 1, true), "the window still starts today")
  truthy(find(wide, "trips").query:find('meta.starts_on < "2027-04-01"', 1, true), "the window ends at the grid month")
  local past = Hub.queries(tax, TODAY, { grid_from = "2026-11-01", grid_to = "2026-12-01" })
  truthy(find(past, "trips").query:find('meta.starts_on >= "2026-11-01"', 1, true), "a past month moves the start back")
end

-- The upcoming page runs the dated subset only.
do
  local up = Hub.queries(tax, TODAY, { ahead = 365, only = Hub.UPCOMING_KEYS })
  eq(#up, 12, "upcoming runs the 12 dated queries")
  truthy(find(up, "trips").query:find('meta.starts_on < "2027-12-20"', 1, true), "upcoming looks 365 days ahead")
end

-- A missing carrier id drops its query instead of failing.
do
  local partial = { groups = { person = 10 }, notes = {}, resources = {} }
  local few = Hub.queries(partial, TODAY, {})
  truthy(#few < 26, "a partial taxonomy yields fewer queries")
  truthy(find(few, "persons"), "the known carrier still has its query")
  eq(find(few, "contracts"), nil, "the missing carrier has none")
end

-- The model ----------------------------------------------------------------------
local function person(id, name, meta, owner)
  return { id = id, name = name, entity_type = "group", categoryId = tax.groups.person, meta = meta, ownerId = owner }
end

local function model(rows, opts)
  local data = {}
  for key, items in pairs(rows) do data[key] = { items = items, rows = {} } end
  return Hub.model(tax, TODAY, data, opts or {})
end

do
  local m = model({
    persons = {
      person(1, "Alex Example", { birthday = "1990-12-24" }),
      person(2, "Sam Example", { birthday = "1904-02-29", year_unknown = true }),
      person(3, "Robin Example", { birthday = "2000-12-20" }),
    },
  })
  local by_key = {}
  for _, item in ipairs(m.coming) do by_key[item.key] = item end
  eq(by_key["person:1"].days, 4, "birthday in 4 days")
  eq(by_key["person:1"].title, "Alex Example turns 36", "age turned")
  eq(by_key["person:3"].days, 0, "birthday today")
  eq(m.buckets.today[1].key, "person:3", "today bucket")
  eq(by_key["person:2"], nil, "the Feb 29 birthday is outside the 60-day window")
end

do
  -- year_unknown hides the age; a Feb 29 birthday falls on March 1 in a common year.
  local m = Hub.model(tax, "2027-02-20", { persons = { items = {
    person(2, "Sam Example", { birthday = "1904-02-29", year_unknown = true }),
    person(4, "Kim Example", { birthday = "2000-02-29" }),
  } } }, {})
  local by_key = {}
  for _, item in ipairs(m.coming) do by_key[item.key] = item end
  eq(by_key["person:2"].date, "2027-03-01", "Feb 29 maps to March 1")
  eq(by_key["person:2"].title, "Sam Example's birthday", "an unknown birth year hides the age")
  eq(by_key["person:4"].title, "Kim Example turns 27", "a known year shows the age")
end

do
  -- A contract past its cancel-by date within 30 days is overdue; older is lapsed.
  local contract = function(id, name, meta, owner)
    return { id = id, name = name, entity_type = "group", categoryId = tax.groups.contract, meta = meta, ownerId = owner }
  end
  local m = model({
    contracts = {
      contract(5, "Phone plan", { cancel_by = "2026-12-10", status = "active" }),
      contract(6, "Old plan", { cancel_by = "2026-10-01", renews_on = "2026-11-01" }),
      contract(7, "Ended plan", { cancel_by = "2026-12-12", status = "ended" }),
      contract(8, "Soon plan", { cancel_by = "2026-12-23" }),
    },
  })
  eq(#m.overdue, 1, "one overdue item")
  eq(m.overdue[1].key, "contract:5", "the active contract within 30 days")
  eq(m.overdue[1].days, -10, "ten days overdue")
  eq(#m.stale_contracts, 1, "one contract has stale dates")
  eq(m.stale_contracts[1].title, "Old plan", "the lapsed contract is the stale one")
  eq(m.coming[1].key, "contract:8", "a missing status counts as active")
end

do
  -- The person filter keeps one owner's items; names come from the owner groups.
  local m = model({
    persons = { person(1, "Alex Example", { birthday = "1990-12-24" }), person(2, "Sam Example", {}) },
    id_documents = {
      { id = 30, name = "Passport", entity_type = "resource", ownerId = 1, meta = { expires_on = "2027-01-10" } },
      { id = 31, name = "Sam ID", entity_type = "resource", ownerId = 2, meta = { expires_on = "2027-01-11" } },
    },
  }, { person = 1 })
  local keys = {}
  for _, item in ipairs(m.coming) do keys[#keys + 1] = item.key end
  eq(table.concat(keys, ","), "person:1,id_document:30", "only Alex's items remain")
  eq(m.coming[2].title, "Alex's Passport", "owner first name prefixes the title")
end

do
  -- Bin day: today or tomorrow's weekday in trash_days (2026-12-20 is a Sunday).
  local m = model({
    residences = { { id = 40, name = "Main Home", entity_type = "group", meta = { trash_days = { "monday", "thursday" } } } },
  })
  eq(#m.coming, 1, "bin day tomorrow")
  eq(m.coming[1].title, "Bin day tomorrow: Main Home", "bin day text")
  local sunday = model({
    residences = { { id = 40, name = "Main Home", entity_type = "group", meta = { trash_days = { "sunday" } } } },
  })
  eq(sunday.coming[1].days, 0, "bin day today")
end

do
  -- Contract totals normalise to a month; the count rows give zeroes for the rest.
  local data = {
    contract_totals = { rows = {
      { ["meta.billing"] = "monthly", count = 2, ["sum_meta.cost"] = 30 },
      { ["meta.billing"] = "yearly", count = 1, ["sum_meta.cost"] = 120 },
      { ["meta.billing"] = "quarterly", count = 1, ["sum_meta.cost"] = 30 },
      { count = 1, ["sum_meta.cost"] = 5 },
    }, items = {} },
    count_groups = { rows = { { category = tax.groups.person, count = 3 } }, items = {} },
  }
  local m = Hub.model(tax, TODAY, data, {})
  eq(m.contracts_active, 5, "five active contracts")
  eq(m.contracts_monthly, 55, "30 + 120/12 + 30/3 + 5")
  eq(m.counts.group.by_id[tax.groups.person], 3, "the count row is keyed by category id")
  eq(m.counts.group.by_id[tax.groups.vehicle], nil, "an empty carrier has no row; the renderer shows 0")
end

do
  -- Gift ideas never appear in dashboard note lists.
  local gift = tax.notes.gift_idea
  local m = model({
    pinned_notes = {
      { id = 50, name = "Surprise", entity_type = "note", noteTypeId = gift },
      { id = 51, name = "Fine", entity_type = "note", noteTypeId = tax.notes.recipe },
    },
  })
  eq(#m.pinned, 1, "gift ideas are filtered from pinned notes")
  eq(m.pinned[1].name, "Fine", "the other note stays")
end

do
  -- The month grid holds the items of its month only.
  local m = model({
    trips = { { id = 60, name = "Lake trip", entity_type = "group", meta = { starts_on = "2026-12-28" } },
      { id = 61, name = "Next month", entity_type = "group", meta = { starts_on = "2027-01-03" } } },
  })
  eq(#m.grid, 1, "one trip in December")
  eq(m.grid[1].date, "2026-12-28", "grid item date")
  local jan = model({ trips = { { id = 61, name = "Next month", entity_type = "group", meta = { starts_on = "2027-01-03" } } } },
    { month = "2027-01" })
  eq(#jan.grid, 1, "January shows the January trip")
end

-- Rendering ------------------------------------------------------------------------
local quiet_db = {
  mrql_query = function() return { items = {}, rows = {} } end,
  query_notes = function() return {} end,
  query_resources = function() return {} end,
}
local function env_for(over)
  local env = { ctx = {}, tax = tax, today = TODAY, query = {}, people = {}, can_write = true }
  for k, v in pairs(over or {}) do env[k] = v end
  return env
end
do
  _G.mah = { kv = { get = function() end, list = function() return {} end }, db = quiet_db, html_escape = function(s) return (s:gsub("[&<>\"'%[%]]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#39;", ["["] = "&#91;", ["]"] = "&#93;" })) end }
  local m = model({
    trips = { { id = 60, name = "<b>Lake</b> [mrql]", entity_type = "group", meta = { starts_on = "2026-12-28" } } },
  })
  local html = table.concat(Hub.sections(tax, m, {}, { path = Hub.PATH, mode = "hub" }, env_for()))
  eq(html:find("<b>Lake", 1, true), nil, "names are escaped")
  eq(html:find("[mrql]", 1, true), nil, "shortcode syntax in a name is escaped")
  truthy(html:find('<table class="fh-month"', 1, true), "the grid is a table")
  truthy(html:find("<caption>December 2026</caption>", 1, true), "the grid has a caption")
  local ids = { "today", "needs-attention", "coming-up", "pinned", "inbox", "people", "recent", "shared", "quick-add",
    "household", "browse" }
  local last = 0
  for _, id in ipairs(ids) do
    local at = html:find('id="' .. id .. '"', 1, true)
    truthy(at and at > last, "section " .. id .. " in plan order")
    last = at or last
  end
end

-- ?month= outside the supported years falls back to the current month -------------------
do
  local function page_for(month)
    _G.mah = {
      kv = { get = function() end, list = function() return {} end },
      util = { today = function() return TODAY end },
      html_escape = function(s) return s end,
      log = function() end,
      db = quiet_db,
    }
    local original = FH.setup.status
    FH.setup.status = function()
      return { host_ok = true, configured = true, taxonomy = tax, taxonomy_ok = true, problems = {}, outdated = false }
    end
    local ok, html = pcall(FH.ui.page, { query = { month = month } }, { key = "hub",
      body = function(env) return Hub.body(env, "hub") end })
    FH.setup.status = original
    return ok, html
  end
  for _, month in ipairs({ "0001-01", "1899-12", "9999-12", "10000-01", "2026-13", "junk" }) do
    local ok, html = page_for(month)
    eq(ok and html:find("could not render", 1, true), nil, "month=" .. month .. " renders instead of erroring")
    truthy(ok and html:find('data-month="2026-12"', 1, true), "month=" .. month .. " shows the current month")
    truthy(ok and html:find("December 2026", 1, true), "month=" .. month .. " captions December 2026")
  end
  local ok, html = page_for("1900-01")
  truthy(ok and html:find('data-month="1900-01"', 1, true), "the first supported month is shown")
  ok, html = page_for("2027-02")
  truthy(ok and html:find('data-month="2027-02"', 1, true), "an ordinary month is still honoured")
end

-- Avatar initials take a whole UTF-8 character --------------------------------------------
eq(Hub.first_char("Özlem"), "Ö", "a multi-byte capital is kept whole")
eq(Hub.first_char("Élodie"), "É", "an accented capital is kept whole")
eq(Hub.first_char("élodie"), "é", "a multi-byte lowercase letter is not cut or changed")
eq(Hub.first_char("alex"), "A", "an ASCII letter is upper-cased")
eq(Hub.first_char("李明"), "李", "a three-byte character is kept whole")
eq(Hub.first_char(""), "", "an empty name has no initial")
do
  _G.mah = { kv = { get = function() end, list = function() return {} end }, db = quiet_db, html_escape = function(s) return s end }
  local m = model({ persons = { person(5, "Özlem Demir", { birthday = "1990-12-24" }) } })
  local html = table.concat(Hub.sections(tax, m, {}, { path = Hub.PATH, mode = "hub" }, env_for()))
  truthy(html:find('aria-hidden="true">Ö</span>', 1, true), "the People avatar shows Ö")
end

-- Out-of-date setup and the admin footer ------------------------------------------------------
do
  _G.mah = {}
  local admin_html = Hub.outdated_html({ outdated = true, taxonomy_ok = true }, true)
  truthy(admin_html:find("Family hub was updated; run setup again", 1, true), "admins are told to run setup again")
  truthy(admin_html:find('id="fh-setup"', 1, true), "with the setup button")
  local user_html = Hub.outdated_html({ outdated = true, taxonomy_ok = true }, false)
  eq(user_html:find("fh-setup", 1, true), nil, "others get no button")
  truthy(user_html:find("administrator", 1, true), "others are told to ask an administrator")
  eq(Hub.outdated_html({ outdated = false, taxonomy_ok = true }, true), "", "nothing when current")
  eq(Hub.outdated_html({ outdated = true, taxonomy_ok = false }, true), "", "the problems notice already has the button")
  local footer = Hub.admin_footer(true)
  truthy(footer:find('id="fh-reset"', 1, true), "admins get the reset button")
  truthy(footer:find('id="fh-reset-schemas"', 1, true), "and the schemas checkbox")
  truthy(footer:find("/api/reset", 1, true), "posting to the reset endpoint")
  truthy(footer:find("confirm(", 1, true), "behind a confirm")
  eq(Hub.admin_footer(false), "", "non-admins get no footer")
end

-- The agenda: one item per day of everything dated ---------------------------------------------
do
  local event = function(id, name, meta, owner)
    return { id = id, name = name, entity_type = "group", categoryId = tax.groups.event, meta = meta, ownerId = owner }
  end
  local todo = function(id, name, meta, owner)
    return { id = id, name = name, entity_type = "note", noteTypeId = tax.notes.todo, meta = meta, ownerId = owner }
  end
  local data = {
    persons = { items = { person(1, "Alex Example", { birthday = "1990-12-24" }) } },
    events = { items = {
      event(70, "Climbing", { date = "2026-12-01", time = "17:00", repeats = "weekly" }, 1),
      event(71, "Night shifts", { date = "2026-12-19", ends_on = "2026-12-21", time = "21:00" }, 1),
      event(72, "Anniversary", { date = "2015-12-26", yearly = true }),
    } },
    todos = { items = {
      todo(80, "Late form", { due = "2026-12-17" }, 1),
      todo(81, "Feed the cat", { due = "2026-12-20", repeats = "daily" }),
      todo(82, "Old job", { due = "2026-12-22", status = "done" }),
    } },
    trips = { items = { { id = 90, name = "Lake", entity_type = "group", meta = { starts_on = "2026-12-18", ends_on = "2026-12-21" } } } },
    residences = { items = { { id = 40, name = "Main Home", entity_type = "group", meta = { trash_days = { "monday", "friday" } } } } },
  }
  local function on(items, date)
    local names = {}
    for _, it in ipairs(items) do
      if it.date == date then names[#names + 1] = (it.time and (it.time .. " ") or "") .. it.title .. (it.part and (" (" .. it.part .. ")") or "") end
    end
    return table.concat(names, "; ")
  end
  local week = Hub.agenda(TODAY, data, TODAY, "2026-12-27")
  eq(on(week, "2026-12-20"), "Late form; Feed the cat; Lake (day 3 of 4); Night shifts (day 2 of 3)", "today holds what is late and what is under way")
  eq(on(week, "2026-12-21"), "Bins out: Main Home; Feed the cat; Lake (day 4 of 4); Night shifts (day 3 of 3)", "the last days")
  eq(on(week, "2026-12-22"), "Feed the cat; 17:00 Climbing", "a weekly event on its weekday, a done to-do on none")
  eq(on(week, "2026-12-24"), "Alex Example turns 36; Feed the cat", "a birthday")
  eq(on(week, "2026-12-26"), "Anniversary; Feed the cat", "a yearly event saved with the old checkbox")
  eq(week[1].late, 3, "three days late")
  -- Every week, and nobody ticked it for three: no number that grows.
  local kit = Hub.agenda(TODAY, { todos = { items = { { id = 77, name = "Rake the sand", meta = { status = "open", due = FH.dates.add(TODAY, -23), repeats = "weekly" } } } } }, TODAY, FH.dates.add(TODAY, 1))[1]
  local said = Hub.item_html(kit, { today = TODAY, people = {} }, "today")
  truthy(said:find("not ticked since " .. FH.dates.short(FH.dates.add(TODAY, -23), TODAY), 1, true) and not said:find("days late", 1, true), said)
  data.events.items[2].meta.kind = "shift"
  eq(on(Hub.agenda(TODAY, data, TODAY, "2026-12-22"), "2026-12-21"),
    "Bins out: Main Home; Feed the cat; Lake (day 4 of 4); 21:00 Night shifts (day 3 of 3)", "a shift has its hour every day")
  data.events.items[2].meta.kind = nil
  local projected = 0
  for _, it in ipairs(week) do if it.projected then projected = projected + 1 end end
  eq(projected, 6, "later rounds of the daily job are marked")

  -- What there is to bring stands under the row on the day and the day before, as the description has it.
  local bring = "The class goes to the zoo.\n\nPlease bring:\n- rain <jacket>\n- a snack\n\nBack at 13:00."
  data.events.items[4] = event(73, "Zoo", { date = "2026-12-21", time = "08:15", location = "School gate" }, 1)
  data.events.items[4].description = bring
  data.todos.items[4] = todo(83, "Swimming lesson", { due = "2026-12-20" })
  data.todos.items[4].description = "Bitte mitbringen: Badekappe und Handtuch."
  local rows, env = {}, { today = TODAY, people = {} }
  for _, it in ipairs(Hub.agenda(TODAY, data, TODAY, "2026-12-22")) do rows[it.title] = it end
  local zoo = Hub.item_html(rows.Zoo, env, "tomorrow")
  truthy(zoo:find('<span class="fh-clash fh-muted">School gate</span><span class="fh-clash fh-muted">Please bring: rain &lt;jacket&gt;, a snack</span>', 1, true), zoo)
  truthy(Hub.item_html(rows["Swimming lesson"], env, "today"):find(">Bitte mitbringen: Badekappe und Handtuch</span>", 1, true), "of a to-do, in the words of the letter")
  eq(Hub.item_html(rows.Zoo, env, "week"):find("Please bring", 1, true), nil, "the week has no room for it")
  rows.Zoo.text = "Please bring:\n- " .. ("Gummistiefel für Größe 31, "):rep(12)
  local long = Hub.item_html(rows.Zoo, env, "today"):match("Please bring[^<]*")
  truthy(#long <= Hub.BRING_MAX and long:find(" für…$"), "a long list is cut between two words: " .. tostring(long))
  data.events.items[4], data.todos.items[4] = nil, nil
  for text, want in pairs({
    ["Please bring slippers and a snack."] = "Please bring: slippers and a snack",
    ["Zoo trip\r\nWhat to bring:\r\nslippers\r\na snack\r\n\r\nThe bus leaves at 8:15"] = "What to bring: slippers, a snack",
    ["Please bring:\n- slippers\nWe meet at the gate"] = "Please bring: slippers",
    ["Bitte mitbringen:\n\n• Hausschuhe\n• Brotdose"] = "Bitte mitbringen: Hausschuhe, Brotdose",
    ["Please bring the form back by Friday"] = false, ["Please bring:"] = false, ["Bring the car to the garage"] = false, [""] = false,
  }) do
    eq(Hub.bring_text(text) or false, want, text)
  end

  local grid = Hub.agenda(TODAY, data, "2026-12-01", "2027-01-01", { as_dated = true })
  eq(on(grid, "2026-12-17"), "Late form", "the month grid keeps a late to-do on its day")
  eq(on(grid, "2026-12-15"), "17:00 Climbing", "and shows every round of a weekly event")
  eq(on(grid, "2026-12-23"), "", "but not every round of a daily job")

  local groups = Hub.by_person(week, { { id = 1, name = "Alex Example", short = "Alex" } })
  eq(groups[1].name, "Everyone", "what is nobody's comes first")
  eq(groups[2].name, "Alex", "then each person")
end

-- Company: an event stands with whoever it is about and with whoever comes along.
do
  local people = { { id = 1, name = "Theo Example", short = "Theo" }, { id = 2, name = "Mira Example", short = "Mira" }, { id = 3, name = "Jonas Example", short = "Jonas" } }
  local item = { owner_id = 1, key = "event:9", title = "Dentist", date = "2026-12-22", with = "Mira", company = { 2 } }
  local groups = Hub.by_person({ item }, people)
  eq(#groups, 2, "two people are concerned")
  eq(groups[2].name .. " with " .. groups[2].items[1].with, "Mira with Theo", "hers says with whom")
  eq(Hub.by_person({ item, { key = "todo:1", title = "Rent", date = "2026-12-22" } }, people, nil, 2)[1].name, "Mira", "whoever looks comes first")
  -- What nobody has taken yet and is about a child is looked for under his name.
  do
    local kids = { { id = 1, name = "Mira Example", short = "Mira", role = "parent" }, { id = 3, name = "Theo Example", short = "Theo", role = "child" }, { id = 4, name = "Lena Example", short = "Lena", role = "child" } }
    local function under(title, chosen, owner)
      return Hub.by_person({ { key = "todo:1", rule = "todo_due", title = title, owner_id = owner, date = "2026-12-24" } }, kids, chosen)[1].name
    end
    eq(under("Theo gym bag") .. " " .. under("swimming bag for Theo") .. " " .. under("Theo gym bag", 3), "Theo Theo Theo", "his bag")
    eq(under("Theo gym bag", 1), "Everyone", "with her chosen it is still to be done")
    eq(under("Theo gym bag", nil, 1) .. " " .. under("Theo and Lena haircut") .. " " .. under("call Mira back"), "Mira Everyone Everyone", "somebody has it, two of them, and no child")
    eq(under("birthday present for Theo"), "Everyone", "not where he would read it")
  end
  eq(#Hub.by_person({ item }, people, 2), 1, "under her filter it is hers")
  eq(#Hub.by_person({ item }, people, 3), 0, "and nothing of his")
  eq(table.concat(FH.rules.company("Mira, grandma & jonas", people), " "), "2 3", "names in a free text")
  eq(#FH.rules.company("Miranda", people), 0, "whole names only")
  eq(Hub.concerns(nil, 2, {}) and Hub.concerns(5, 2, { [5] = { kind = "vehicles" } }), true, "nobody's and the car's concern everybody")
  eq(Hub.concerns(1, 2, { [1] = { kind = "persons" } }), false, "somebody else's do not")
end

-- What is overdue about a child stands with its parents.
do
  local owners = { [1] = { kind = "persons", role = "child" }, [2] = { kind = "persons", role = "parent" }, [3] = { kind = "persons", role = "family" } }
  local item = { owner_id = 1, title = "Dentist Theo" }
  eq(#Hub.for_person({ item }, 2, owners, true), 1, "a parent sees it")
  eq(#Hub.for_person({ item }, 3, owners, true), 0, "an uncle does not")
  eq(#Hub.for_person({ item }, 2, owners), 0, "and other lists stay hers")
end

-- Bin day, until it is somebody's job.
do
  local home = { id = 40, name = "Main Home", entity_type = "group", meta = { trash_days = { "monday" } } }
  local chore = { id = 81, name = "Bins out: Main Home", entity_type = "note", noteTypeId = tax.notes.todo, meta = { due = "2026-12-21", time = "7:00", repeats = "weekly", repeats_until = "2026-12-28", bins_of = 40 } }
  local function titles(todos)
    local out = {}
    for _, it in ipairs(Hub.agenda(TODAY, { residences = { items = { home } }, todos = { items = todos } }, TODAY, "2027-01-10")) do
      out[#out + 1] = it.date:sub(6) .. " " .. it.rule .. (it.time and (" " .. it.time) or "")
    end
    return table.concat(out, "; ")
  end
  eq(titles({}), "12-21 bin_day; 12-28 bin_day; 01-04 bin_day", "the bins alone")
  eq(titles({ chore }), "12-21 todo_due 07:00; 12-28 todo_due 07:00", "the to-do stands in their place, at its time and until its end")
end

-- One person, two places.
do
  local people = { { id = 1, name = "Theo Example", short = "Theo" }, { id = 2, name = "Mira Example", short = "Mira" }, { id = 3, name = "Jonas Example", short = "Jonas" } }
  local function ev(id, title, owner, time, over)
    local item = { rule = "event_date", carrier = "event", id = id, key = "event:" .. id, title = title, owner_id = owner, time = time, date = TODAY }
    for k, v in pairs(over or {}) do item[k] = v end
    return item
  end
  local function clash(...)
    local rows = { ... }
    Hub.spread(rows, people)
    local out = {}
    for _, item in ipairs(rows) do out[#out + 1] = table.concat(item.clashes or { "-" }, ", ") end
    return table.concat(out, " | ")
  end
  eq(clash(ev(1, "Dentist", 1, "15:30", { with = "Jonas", company = { 3 } }), ev(2, "Late shift", 3, "13:30", { shift = true })),
    "Jonas also: 13:30 Late shift | -", "the later one says it")
  eq(clash(ev(1, "Dentist", 1, "15:30"), ev(2, "Late shift", 3, "13:30", { shift = true })), "- | -", "two people are no clash")
  eq(clash(ev(1, "Dentist", 2, "10:00"), ev(2, "Call", 2, "11:00")), "- | -", "an hour is enough")
  eq(clash(ev(1, "Course", 2, "10:00", { time_to = "12:00" }), ev(2, "Call", 2, "11:00")), "- | Mira also: 10:00 Course", "unless it says when it ends")
  eq(clash(ev(1, "Nights", 2, "21:00", { time_to = "06:00" }), ev(2, "Late film", 2, "23:00")), "- | Mira also: 21:00 Nights", "past midnight")
  eq(clash(ev(1, "Dentist", 1, "15:30", { with = "Jonas", company = { 3 } }), ev(2, "Swimming", 1, "15:00", { with = "Jonas", company = { 3 } })),
    "Theo and Jonas also: 15:00 Swimming | -", "both of them are wanted twice")
  eq(clash(ev(1, "Late shift", 3, "13:30", { shift = true }), ev(2, "Night shift", 3, "21:00", { shift = true })), "- | -", "one shift after the other")
  local todo = { rule = "todo_due", carrier = "todo" }
  eq(clash(ev(1, "Fetch the parcel", 3, "15:00", todo), ev(1, "Late shift", 3, "13:30", { shift = true })), "Jonas also: 13:30 Late shift | -", "a to-do at a time counts, whatever its number")
  eq(clash(ev(1, "Call", 3, "15:00", todo), ev(2, "Pack", 3, "15:00", todo)), "- | -", "two to-dos can wait for each other")
  -- On a trip: the second of its days, for everybody or for who travels.
  local function away(over)
    local item = { rule = "trip_start", carrier = "trip", id = 9, key = "trip:9", title = "Lake", date = TODAY, first = "2026-12-19", last = "2026-12-22" }
    for k, v in pairs(over or {}) do item[k] = v end
    return item
  end
  eq(clash(away(), ev(1, "Climbing", 1, "17:00"), ev(2, "Party", nil, "15:00")), "- | Lake that day | Lake that day", "everybody's trip, and an event of anybody")
  eq(clash(away({ travellers = { 2 } }), ev(1, "Climbing", 1, "17:00"), ev(2, "Choir", 2, "19:00"), ev(3, "Zoo", 1, "09:00", { with = "Mira", company = { 2 } })), "- | - | Lake that day | Lake that day", "only for who travels")
  eq(clash(away({ last = TODAY }), ev(1, "Climbing", 1, "17:00")) .. clash(away({ first = false, last = "2026-12-22" }), ev(1, "Climbing", 1, "17:00")), "- | -- | -", "not when they leave or come back")
  -- Whoever takes a child on such a day may still be there: said, and no clash.
  local trips = { { rule = "trip_start", carrier = "trip", id = 9, key = "trip:9", title = "Berlin", date = TODAY, last = "2026-12-30", travellers = { 3 } },
    { rule = "trip_start", carrier = "trip", id = 9, key = "trip:9", title = "Berlin", date = TODAY, first = "2026-12-18", last = TODAY, travellers = { 3 } } }
  for i, says in ipairs({ "Jonas leaves that day", "Jonas is back that day" }) do
    local swim, choir = ev(1, "Swimming", 1, "16:00", { with = "Jonas", company = { 3 } }), ev(2, "Choir", 2, "19:00")
    eq(clash(trips[i], swim, choir) .. " " .. tostring(swim.may_be_away) .. " " .. tostring(choir.may_be_away), "- | - | - " .. says .. " nil", says)
    swim.days = 0
    swim.clashes = { "Theo also: 15:00 Archery" }
    local html = Hub.item_html(swim, nil, "week")
    truthy(html:find(says, 1, true) and html:find("Theo also: 15:00 Archery", 1, true), "on its row, beside a clash")
  end
  eq(clash(away(), ev(1, "Boat tour", 9, "10:00"), ev(2, "Birthday", 1)), "- | - | -", "not for what belongs to the trip, or takes no time")
  eq(clash(away(), ev(1, "Course", 2, "10:00", { time_to = "12:00" }), ev(2, "Call", 2, "11:00")), "- | Lake that day | Lake that day, Mira also: 10:00 Course", "beside the other clashes")
  eq(Hub.shifted("18:30", "17:00", "18:00"), "19:30", "an end moves along")
  eq(Hub.shifted("23:30", "22:00", "23:00"), "00:30", "past midnight as well")
  eq(Hub.until_text("21:00", "06:00"), "until 06:00 the next day", "a night")
  -- Who goes, on the row of each and in its form.
  local rows = Hub.spread({ ev(1, "Zoo", 1, "10:00", { with = "Mira, Jonas", company = { 2, 3 } }) }, people)
  eq(rows[2].item.with .. " | " .. rows[2].item.company_text, "Theo, Jonas | Mira, Jonas", "her row names the others, its form keeps the company")
end

-- A child that is too young to go alone.
do
  local env = { today = TODAY, people = { { id = 1, name = "Theo Example", short = "Theo", home = true, birthday = "2019-05-01" }, { id = 2, name = "Lena Example", short = "Lena", home = true, birthday = "2014-05-01" } } }
  local function row(over)
    local item = { rule = "event_date", carrier = "event", id = 9, key = "event:9", title = "Dentist", date = TODAY, days = 0, time = "15:30", owner_id = 1, chip = "Event" }
    for k, v in pairs(over) do item[k] = v end
    return Hub.item_html(item, env, "today"):find("nobody with", 1, true) ~= nil
  end
  eq(row({}), true, "it says that nobody goes along yet")
  eq(row({ with = "Mira" }), false, "until somebody does")
  env.people[3], env.can_write = { id = 3, name = "Mira Example", short = "Mira", home = true }, true
  local function html(over)
    local item = { rule = "event_date", carrier = "event", id = 9, key = "event:9", title = "Swimming", date = TODAY, days = 0, time = "15:30", owner_id = 1, chip = "Event" }
    for k, v in pairs(over) do item[k] = v end
    return Hub.item_html(item, env, "week")
  end
  local weekly = html({ repeats = "weekly" })
  truthy(weekly:find("who takes Theo?", 1, true) and weekly:find("Only this time:", 1, true), "what comes every week asks too, for once or for good")
  truthy(html({ owner_id = false }):find("who goes?", 1, true), "an appointment of nobody asks who goes")
  truthy(not html({ owner_id = false, with = "all of us" }):find("who goes?", 1, true), "until it is everybody's")
  truthy(not html({ owner_id = false, time = false }):find("who goes?", 1, true), "a day without an hour is a day for all")
  env.people[3], env.can_write = nil, nil
  eq(row({ owner_id = 2 }), false, "a bigger child goes alone")
  eq(row({ owner_id = 2, with = "Theo", company = { 1 } }), true, "but is no company for a small one")
  local both = Hub.item_html({ rule = "event_date", carrier = "event", id = 9, key = "event:9", title = "Dentist", date = TODAY, days = 0, time = "15:30", owner_id = 2,
    with = "Theo", company = { 1 }, chip = "Event" }, { today = TODAY, can_write = true, people = { env.people[1], env.people[2], { id = 3, name = "Mira", short = "Mira" } } }, "today")
  truthy(both:find("Theo, Mira", 1, true), "whoever is chosen goes along as well, and nobody drops out")
end

-- A saved gift idea stands under the birthday it is for, but not for the one whose birthday it is.
do
  local had, asked = rawget(_G, "mah"), 0
  local rows = { { id = 1, name = "headlamp", ownerId = 4, meta = { status = "idea" } } }
  local gift_tax = { groups = {}, notes = { gift_idea = 9 }, resources = {} }
  local db = { mrql_query = function() asked = asked + 1 return { items = rows } end }
  _G.mah = setmetatable({ db = db, html_escape = function(text) return text end }, { __index = had })
  local item = { rule = "person_birthday", id = 4, url = "/group?id=4" }
  local env = { tax = gift_tax, me = { id = 1 } }
  local html = FH.asks.gifts_html(item, env)
  truthy(html:find("1 gift idea: headlamp", 1, true) and html:find("/group?id=4", 1, true), "one is named, on the way to her page")
  FH.asks.gifts_html({ rule = "person_birthday", id = 5, url = "/group?id=5" }, env)
  eq(asked, 1, "read once for the page")
  eq(FH.asks.gifts_html(item, { tax = gift_tax, me = { id = 4 } }), "", "nothing on her own page")
  truthy(not FH.asks.gifts_html(item, { tax = gift_tax }):find("headlamp", 1, true), "no name where nobody knows who is looking")
  rows[2] = { id = 2, name = "chalk bag", ownerId = 4, meta = {} }
  truthy(FH.asks.gifts_html(item, { tax = gift_tax, me = { id = 1 } }):find("2 gift ideas", 1, true), "several are counted")
  _G.mah = had
end

H.finish()
