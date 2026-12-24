-- Unit tests for the template shortcodes: the countdown badge on dates that
-- cannot be counted, and the list overview's overdue reach.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()

local eq, truthy = H.eq, H.truthy
local T = FH.templates.helpers

local TODAY = "2026-12-20"
local function stub(mrql)
  _G.mah = {
    util = { today = function() return TODAY end },
    kv = { get = function(key)
      if key == FH.KV_TAXONOMY then return FH._test_tax end
      return nil
    end },
    db = { mrql_query = mrql or function() return { items = {} } end },
    log = function() end,
  }
end

local tax = { groups = {}, notes = {}, resources = {}, default_resource_category = 1 }
local id = 10
for _, spec in ipairs(FH.carriers) do
  tax[FH.core.KIND_BUCKET[spec.kind]][spec.key] = id
  id = id + 1
end
FH._test_tax = tax

-- due: Feb 29 of a non-leap year on a non-yearly field renders the plain date -------
stub()
do
  local html = T.due_render({ attrs = { path = "d" }, value = { d = "2026-02-29" } })
  truthy(html:find("2026-02-29", 1, true), "an impossible date is shown")
  eq(html:find("fh-due--", 1, true), nil, "without a badge")
  local ok = T.due_render({ attrs = { path = "d" }, value = { d = "2026-12-25" } })
  truthy(ok:find("fh-due--", 1, true), "a real date still gets its badge")
  local yearly = T.due_render({ attrs = { path = "d", ["repeat"] = "yearly" }, value = { d = "2026-02-29" } })
  truthy(yearly:find("fh-due--", 1, true), "a yearly Feb 29 still counts down")
  local trip = T.due_render({ attrs = { path = "s", ["until"] = "e" }, value = { s = "2026-02-29", e = "2026-03-02" } })
  eq(trip:find("fh-due--", 1, true), nil, "a trip starting on an impossible date has no badge")
  -- A chore of every day is due today, whenever it was ticked last; and over once its end day is.
  local day = mah.util.today()
  local function chore(more)
    local value = { due = FH.dates.add(day, -3), repeats = "daily", status = "open" }
    for k, v in pairs(more or {}) do value[k] = v end
    return T.due_render({ attrs = { path = "due", warn = "7" }, value = value }):match('data%-fh%-due="(%a+)"')
  end
  eq(chore() .. " " .. chore({ repeats = "weekly" }) .. " " .. chore({ repeats_until = FH.dates.add(day, -1) }), "today overdue ended", "no countdown to a day gone by")
  local function series(value) return T.due_render({ attrs = { path = "date", ["repeat-path"] = "repeats" }, value = value }) end
  truthy(series({ date = "2020-01-01", repeats = "weekly" }):find("The date is the first time.", 1, true), "a series says that its date is the first one")
  -- Climbing that moved to Fridays goes on in another entry, and nobody is late for a birthday party that was.
  local function state(value) return series(value):match('data%-fh%-due="(%a+)"') .. " " .. series(value):match(">([^<]+)</span>") end
  eq(state({ date = FH.dates.add(day, -20), repeats = "weekly", repeats_until = FH.dates.add(day, -6) }), "ended ended", "a series that is over")
  eq(state({ date = FH.dates.add(day, -20) }), "ended over", "a single event that was")
  eq(state({ date = FH.dates.add(day, -2), ends_on = FH.dates.add(day, 1) }), "ongoing ongoing", "one of several days")
  eq(series({ date = "2099-01-01", repeats = "weekly" }):find("first time", 1, true), nil, "not before it began")
end

-- overview_event: a one-off event on an impossible date is listed without a badge ----
do
  stub(function()
    return { items = {
      { id = 1, name = "Odd day", meta = { date = "2026-02-29" } },
      { id = 2, name = "Real day", meta = { date = "2026-12-25" } },
    } }
  end)
  local html = T.overview_event(FH.carrier.event, tax, TODAY)
  truthy(html:find("Odd day", 1, true), "the event is listed")
  truthy(html:find("2026-02-29", 1, true), "with its plain date")
  truthy(html:find("Real day", 1, true), "the other event too")
  local _, badges = html:gsub("fh%-due fh%-due", "")
  eq(badges, 1, "only the countable event has a badge")
end

-- list-overview: the overdue reach matches the hub's --------------------------------
do
  local seen = {}
  stub(function(q) seen[#seen + 1] = q return { items = {} } end)
  T.list_overview_render({ attrs = { kind = "vehicle" } })
  local inspection
  for _, q in ipairs(seen) do
    if q:find("next_inspection", 1, true) then inspection = q end
  end
  truthy(inspection ~= nil, "the inspection query ran")
  eq(inspection:find("next_inspection >=", 1, true), nil, "no back_days means no lower bound, as on the hub")
  truthy(inspection:find("next_inspection <", 1, true), "the upper bound is the Coming up window")

  seen = {}
  T.list_overview_render({ attrs = { kind = "contract" } })
  local cancel
  for _, q in ipairs(seen) do
    if q:find("cancel_by", 1, true) and not q:find("GROUP BY", 1, true) then cancel = q end
  end
  truthy(cancel and cancel:find('cancel_by >= "2026-11-20"', 1, true), "back_days 30 still bounds the contract overview")

  eq(FH.rules.reach_from(FH.rules.get("vehicle_inspection") or { attention = {} }, TODAY), nil, "reach_from: unbounded")
  eq(FH.rules.reach_from({ attention = { back_days = 30 } }, TODAY), "2026-11-20", "reach_from: bounded")
  eq(FH.rules.reach_from({}, TODAY), TODAY, "reach_from: no attention starts today")
end

-- list-overview: renewals ride on the cancel-by query ----------------------------------
do
  local seen = {}
  stub(function(q)
    seen[#seen + 1] = q
    if q:find("GROUP BY", 1, true) then return { rows = {} } end
    return { items = {
      { id = 1, name = "Cancel soon plan", meta = { cancel_by = "2026-12-30", renews_on = "2027-06-01" } },
      { id = 2, name = "Renews soon plan", meta = { cancel_by = "2027-06-01", renews_on = "2027-01-10" } },
      { id = 3, name = "Renewal passed plan", meta = { renews_on = "2026-12-01" } },
      { id = 4, name = "Cancel passed plan", meta = { cancel_by = "2026-12-10" } },
      { id = 5, name = "Far plan", meta = { cancel_by = "2028-01-01", renews_on = "2028-01-01" } },
    } }
  end)
  local html = T.list_overview_render({ attrs = { kind = "contract" } })
  local plain = 0
  local fetch
  for _, q in ipairs(seen) do
    if not q:find("GROUP BY", 1, true) then plain = plain + 1 fetch = q end
  end
  eq(plain, 1, "the contract overview runs one rule query besides the summary")
  eq(#seen, 2, "two queries in all: the rows and the monthly summary")
  truthy(fetch:find("meta.cancel_by", 1, true) and fetch:find("meta.renews_on", 1, true), "that query reads both dates")
  truthy(fetch:find(" OR ", 1, true), "as alternatives")
  truthy(fetch:find('meta.status = "active"', 1, true), "for active contracts")
  local cancel_at = html:find("Cancel by: next 60 days and overdue", 1, true)
  local renew_at = html:find("Renews: next 60 days", 1, true)
  truthy(cancel_at and renew_at and cancel_at < renew_at, "both sections render, cancel-by first")
  local cancel_html, renew_html = html:sub(cancel_at, renew_at - 1), html:sub(renew_at)
  truthy(cancel_html:find("Cancel soon plan", 1, true), "a cancel-by in the window is under Cancel by")
  truthy(cancel_html:find("Cancel passed plan", 1, true), "an overdue cancel-by within 30 days is under Cancel by")
  eq(cancel_html:find("Renews soon plan", 1, true), nil, "a renewal-only row is not under Cancel by")
  truthy(renew_html:find("Renews soon plan", 1, true), "a renewal in the window is under Renews")
  eq(renew_html:find("Cancel soon plan", 1, true), nil, "a row whose renewal is far off is not under Renews")
  eq(renew_html:find("Renewal passed plan", 1, true), nil, "a renewal already passed is not listed")
  eq(html:find("Far plan", 1, true), nil, "a row outside both windows is not listed")
  truthy(renew_html:find("/mrql?q=", 1, true), "Renews has its own Show all link")
end

-- list-overview: medical records by next due date ----------------------------------------
do
  local seen = {}
  stub(function(q)
    seen[#seen + 1] = q
    return { items = {
      { id = 7, name = "Booster card", meta = { next_due = "2027-01-15" } },
      { id = 8, name = "Missed refill", meta = { next_due = "2026-12-01" } },
    } }
  end)
  local html = T.list_overview_render({ attrs = { kind = "medical_record" } })
  eq(#seen, 1, "the medical overview runs one query")
  truthy(seen[1]:find('meta.next_due >= "2026-09-21"', 1, true), "it reaches 90 days back")
  truthy(seen[1]:find('meta.next_due < "2027-02-18"', 1, true), "and 60 days ahead")
  truthy(html:find("Next due: next 60 days and overdue", 1, true), "its section is named")
  truthy(html:find("Booster card", 1, true) and html:find("Missed refill", 1, true), "both rows are listed")
  truthy(html:find('data-fh-due="overdue"', 1, true), "the missed one reads overdue")
  eq(FH.rules.get("medical_next_due").overview_only, true, "the rule is overview-only")
end

-- the hub ignores overview-only rules --------------------------------------------------------
do
  local hub_queries = FH.hub.queries(tax, TODAY, {})
  eq(#hub_queries, 27, "the hub runs 27 queries")
  for _, q in ipairs(hub_queries) do
    eq(q.query:find("next_due", 1, true), nil, "the hub does not read next_due: " .. q.key)
    eq(q.query:find("renews_on", 1, true), nil, "or renews_on: " .. q.key)
  end
end

-- the contract header: ended and cancelled contracts get no renewal or reminder ---------------
do
  local extras = T.EXTRAS.contract()
  local gate = '[conditional path="status" neq="ended"][conditional path="status" neq="cancelled"]'
  local close = "[/conditional][/conditional]"
  truthy(extras:find(gate .. '[conditional path="auto_renews" eq="true"]', 1, true),
    "the renewal line opens inside the not-ended, not-cancelled gate")
  truthy(extras:find(gate .. '[conditional path="cancel_by" empty="true"]<p class="fh-notice">Set a cancel-by date to get reminders.</p>[/conditional]' .. close, 1, true),
    "the cancel-by prompt sits inside the same gate")
  local renew_gate = extras:find(gate .. '[conditional path="auto_renews"', 1, true)
  local renew_text = extras:find("Renews automatically on", 1, true)
  local renew_close = extras:find(close, renew_text, true)
  truthy(renew_gate < renew_text and renew_text < renew_close, "the renewal text is between the gate and its closing")
  truthy(extras:find("Yearly cost:", 1, true) < renew_gate, "the yearly cost is not gated")
  truthy(extras:find("Since ", renew_close, true), "the start line is outside the gate")
end

-- shareable notes: editors in the sidebar, none in the public header ---------------------------
do
  rawset(_G, "mah", { html_escape = function(s) return s end })
  for _, key in ipairs({ "recipe", "checklist", "itinerary", "house_manual", "memory" }) do
    local slots = FH.templates.for_carrier(FH.carrier[key], tax)
    truthy(slots.custom_sidebar:find('editable="true"', 1, true), key .. " sidebar has inline editors")
    eq(slots.custom_header:find("editable", 1, true), nil, key .. " public header has none")
    truthy(slots.custom_sidebar:find("Sharing publishes the whole note", 1, true), key .. " sidebar keeps its notice")
    truthy(slots.custom_sidebar:find('class="fh-crumb"', 1, true), key .. " sidebar keeps the crumb")
    truthy(slots.custom_sidebar:find('rel="owner"', 1, true), key .. " sidebar keeps the owner chip")
    eq(slots.custom_header:find("[plugin:family-hub:who]", 1, true) ~= nil, key == "memory", key .. " header: only a memory says whose it is")
    eq(slots.custom_header:find('rel="owner"', 1, true), nil, key .. " header: and with no name of its own")
  end
  stub()
end

H.finish()
