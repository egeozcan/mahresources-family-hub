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

H.finish()
