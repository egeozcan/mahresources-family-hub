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
eq(#list, 24, "exactly 24 queries per render")

local expected_keys = {
  "persons", "events", "trips", "contracts", "vehicles", "projects", "residences",
  "id_documents", "receipts", "to_file_resources", "pinned_resources", "recent_resources",
  "inbox_default", "inbox_unowned",
  "itineraries", "visit_logs", "to_file_notes", "recent_notes", "shared_notes", "pinned_notes",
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
eq(count.note, 6, "6 note queries")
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
  eq(#seen, 24, "fetch runs every query")
  for _, s in ipairs(seen) do
    eq(s.opts.scope, "global", "scope global: " .. s.query)
    eq(s.opts.limit, 100, "limit 100: " .. s.query)
  end
  eq(data.trips.truncated, false, "an empty result is not truncated")
end

-- Truncation: a full page of 100 flags the key, except a complete fetch.
do
  _G.mah = {
    db = { mrql_query = function()
      local items = {}
      for i = 1, 100 do items[i] = { id = i, name = "x" } end
      return { items = items }
    end },
  }
  local data = Hub.fetch({ { key = "trips", query = "q", kind = "items" }, { key = "persons", query = "p", kind = "items", complete = true } })
  eq(data.trips.truncated, true, "100 rows is truncated")
  eq(data.persons.truncated, false, "a fetch-whole set is never truncated")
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
  eq(#wide, 24, "a shifted month still runs 24 queries")
  truthy(find(plain, "trips").query:find('meta.starts_on >= "2026-12-20"', 1, true), "the window starts today")
  truthy(find(wide, "trips").query:find('meta.starts_on >= "2026-12-20"', 1, true), "the window still starts today")
  truthy(find(wide, "trips").query:find('meta.starts_on < "2027-04-01"', 1, true), "the window ends at the grid month")
  local past = Hub.queries(tax, TODAY, { grid_from = "2026-11-01", grid_to = "2026-12-01" })
  truthy(find(past, "trips").query:find('meta.starts_on >= "2026-11-01"', 1, true), "a past month moves the start back")
end

-- The upcoming page runs the dated subset only.
do
  local up = Hub.queries(tax, TODAY, { ahead = 365, only = Hub.UPCOMING_KEYS })
  eq(#up, 11, "upcoming runs the 11 dated queries")
  truthy(find(up, "trips").query:find('meta.starts_on < "2027-12-20"', 1, true), "upcoming looks 365 days ahead")
end

-- A missing carrier id drops its query instead of failing.
do
  local partial = { groups = { person = 10 }, notes = {}, resources = {} }
  local few = Hub.queries(partial, TODAY, {})
  truthy(#few < 24, "a partial taxonomy yields fewer queries")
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
  eq(m.stale_contracts[1].name, "Old plan", "the lapsed contract is the stale one")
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
do
  _G.mah = { html_escape = function(s) return (s:gsub("[&<>\"'%[%]]", { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#39;", ["["] = "&#91;", ["]"] = "&#93;" })) end }
  local m = model({
    trips = { { id = 60, name = "<b>Lake</b> [mrql]", entity_type = "group", meta = { starts_on = "2026-12-28" } } },
  })
  local html = table.concat(Hub.sections(tax, m, {}, { path = Hub.PATH, mode = "hub" }))
  eq(html:find("<b>Lake", 1, true), nil, "names are escaped")
  eq(html:find("[mrql]", 1, true), nil, "shortcode syntax in a name is escaped")
  truthy(html:find('<table class="fh-month"', 1, true), "the grid is a table")
  truthy(html:find("<caption>December 2026</caption>", 1, true), "the grid has a caption")
  local ids = { "pinned", "quick-add", "coming-up", "needs-attention", "inbox", "people", "household", "shared", "recent", "browse" }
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
      util = { today = function() return TODAY end },
      html_escape = function(s) return s end,
      log = function() end,
      db = { mrql_query = function() return { items = {}, rows = {} } end },
    }
    local original = FH.setup.status
    FH.setup.status = function()
      return { host_ok = true, configured = true, taxonomy = tax, taxonomy_ok = true, problems = {}, outdated = false }
    end
    local ok, html = pcall(Hub.page, { query = { month = month } }, "hub")
    FH.setup.status = original
    return ok, html
  end
  for _, month in ipairs({ "0001-01", "1899-12", "9999-12", "10000-01", "2026-13", "junk" }) do
    local ok, html = page_for(month)
    eq(ok, true, "month=" .. month .. " renders instead of erroring")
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
  _G.mah = { html_escape = function(s) return s end }
  local m = model({ persons = { person(5, "Özlem Demir", { birthday = "1990-12-24" }) } })
  local html = table.concat(Hub.sections(tax, m, {}, { path = Hub.PATH, mode = "hub" }))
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

H.finish()
