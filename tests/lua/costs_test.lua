-- Static query-cost counts for the generated template slots. Derives every number
-- from FH.templates.for_carrier output, so a generator change that adds a query
-- shortcode fails here until docs/costs.md is updated. Run from the repo root:
--   lua tests/lua/costs_test.lua            (assert budgets and the doc table)
--   lua tests/lua/costs_test.lua --table    (print the table for docs/costs.md)
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
-- Generation runs at setup time, with a real host; a bare stub is enough here.
rawset(_G, "mah", { html_escape = function(s) return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;")) end })

local T = FH.templates

-- A taxonomy with an id for every carrier, so the generated queries carry the
-- category filters they have in a real install.
local tax = { groups = {}, notes = {}, resources = {} }
do
  local n = 0
  for _, spec in ipairs(FH.carriers) do
    n = n + 1
    tax[FH.core.KIND_BUCKET[spec.kind]][spec.key] = n
  end
end

local function count(text, pattern)
  local n = 0
  for _ in (text or ""):gmatch(pattern) do n = n + 1 end
  return n
end

-- A query shortcode is one the host runs a page query for: [mrql], [calendar],
-- [chart], [similar], [using], [relations], [pivot], [adjacent].
local QUERY_TAGS = { "mrql", "calendar", "chart", "similar", "using", "relations", "pivot", "adjacent" }
local function query_shortcodes(text)
  local n = 0
  for _, tag in ipairs(QUERY_TAGS) do n = n + count(text, "%[" .. tag .. "[%s%]]") end
  n = n + count(text, "%[conditional[^%]]-mrql=")
  return n
end

-- Plugin shortcodes cost one serialized VM call each.
local function plugin_calls(text) return count(text, "%[plugin:family%-hub:") end

-- Query shortcodes that wait behind [lazy] or a lazy tab until the reader asks.
local function deferred(text)
  local n = 0
  for body in (text or ""):gmatch("%[lazy%](.-)%[/lazy%]") do n = n + query_shortcodes(body) end
  for body in (text or ""):gmatch('%[tab [^%]]-lazy="true"%](.-)%[/tab%]') do n = n + query_shortcodes(body) end
  return n
end

-- Queries one list-overview call runs: one per rule that is not folded into
-- another rule's query, plus the grouped summary a contract list adds. Mirrors
-- H.list_overview_render.
local function overview_queries(spec, text)
  if plugin_calls(text) == 0 then return 0 end
  local n = 0
  for _, r in ipairs(FH.rules.for_carrier(spec.key)) do
    if not r.fold_into then n = n + 1 end
  end
  if spec.key == "contract" then n = n + 1 end
  return n
end

local function due_badges(text) return count(text, "%[plugin:family%-hub:due[%s%]]") end

local function relations_config(spec)
  local text = spec.section_config and spec.section_config.relations
  return text
end

local rows = {}
for _, spec in ipairs(FH.carriers) do
  local slots = T.for_carrier(spec, tax)
  -- "Detail" is everything that renders on the detail page: header, sidebar, footer.
  local detail = (slots.custom_header or "") .. (slots.custom_sidebar or "") .. (slots.custom_detail_footer or "")
  rows[#rows + 1] = {
    key = spec.key,
    name = spec.name,
    detail_q = query_shortcodes(detail),
    detail_lazy = deferred(detail),
    detail_plugin = plugin_calls(detail),
    due = due_badges(detail),
    list_q = query_shortcodes(slots.custom_list_header),
    overview_q = overview_queries(spec, slots.custom_list_header),
    list_plugin = plugin_calls(slots.custom_list_header),
    list_due = due_badges(slots.custom_list_header),
    slots = slots,
    spec = spec,
  }
end

local function table_lines()
  local out = {
    "| Carrier | Detail query shortcodes | Of which deferred | Detail plugin calls | Due badges | List header query shortcodes | List-overview queries |",
    "|---|---|---|---|---|---|---|",
  }
  for _, r in ipairs(rows) do
    out[#out + 1] = string.format("| %s | %d | %d | %d | %d | %d | %d |", r.key, r.detail_q, r.detail_lazy,
      r.detail_plugin, r.due, r.list_q, r.overview_q)
  end
  return out
end

if arg and arg[1] == "--table" then
  print(table.concat(table_lines(), "\n"))
  return
end

-- Budgets -----------------------------------------------------------------------
for _, r in ipairs(rows) do
  local budget = r.key == "person" and 6 or 4
  H.truthy(r.detail_q <= budget, r.key .. " detail query shortcodes " .. r.detail_q .. " within " .. budget)
  H.truthy(r.list_q + r.overview_q <= 3, r.key .. " list header queries " .. (r.list_q + r.overview_q) .. " within 3")
  H.truthy(r.due <= 3, r.key .. " due badges " .. r.due .. " within 3")
  H.truthy(r.list_due <= 3, r.key .. " list header due badges within 3")
  H.truthy(r.detail_lazy <= r.detail_q, r.key .. " deferred never exceeds the total")
  -- A list header with list-overview spends its plugin call on the rule queries.
  H.truthy(r.list_plugin <= 1, r.key .. " one plugin call per list header")
  -- Card-sized slots never run a plugin shortcode.
  for _, slot in ipairs({ "custom_summary", "custom_panel_summary", "custom_avatar", "custom_hover_card",
      "custom_mrql_result", "custom_cell", "custom_lightbox" }) do
    H.eq(plugin_calls(r.slots[slot]), 0, r.key .. " " .. slot .. " has no plugin shortcode")
  end
end

-- Person is the only carrier that may spend 6; the rest sit at or under 4 already.
local person
for _, r in ipairs(rows) do if r.key == "person" then person = r end end
H.eq(person.detail_q, 6, "person detail runs six query shortcodes")
H.eq(person.detail_lazy, 5, "person detail defers five of them")

-- Docs drift guard: every generated row appears verbatim in docs/costs.md.
local f = io.open("docs/costs.md", "r")
H.truthy(f, "docs/costs.md exists")
if f then
  local doc = f:read("*a")
  f:close()
  for _, line in ipairs(table_lines()) do
    H.truthy(doc:find(line, 1, true), "docs/costs.md carries: " .. line)
  end
end

-- A group carrier's footer renders [relations] itself, so its native relations
-- panel must be off, or the page shows the same relations twice.
for _, r in ipairs(rows) do
  if r.spec.kind == "group" then
    local sc = relations_config(r.spec)
    H.eq(sc and sc.state, "off", r.key .. " turns the native relations panel off")
    H.truthy((r.slots.custom_detail_footer or ""):find("[relations", 1, true), r.key .. " footer renders [relations]")
  end
end

-- due_html and helpers ------------------------------------------------------------
local D = T.helpers
H.truthy(D.due_html(-3, 30):find('data%-fh%-due="overdue"'), "past date is overdue")
H.truthy(D.due_html(0, 30):find('data%-fh%-due="today"'), "zero days is today")
H.truthy(D.due_html(10, 30):find('data%-fh%-due="soon"'), "inside warn is soon")
H.truthy(D.due_html(31, 30):find('data%-fh%-due="ok"'), "outside warn is ok")
H.truthy(D.due_html(10, 30, "coming up"):find("coming up"), "soon-label replaces due soon")
H.truthy(D.due_html(1, 30, nil, '"><b>'):find("&quot;", 1, true), "date title is escaped")
H.eq(D.lookup({ a = { b = "x" } }, "a.b"), "x", "lookup walks a dot path")
H.eq(D.lookup({ a = "x" }, "a.b"), nil, "lookup stops at a scalar")

H.finish()
