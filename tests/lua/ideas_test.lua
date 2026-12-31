-- "Ask an AI for ideas" on the Week page (src/66-ideas.lua): for which days, what the hub says about an idea itself, and the
-- ticked ones on the plan in one go.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local K = dofile("tests/lua/kitchen.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local host = K.host

local function week(query, today)
  local env = K.env(query, today)
  return FH.week.body(env), env
end
local function days_of(html)
  local out = {}
  for iso in html:gmatch('id="ask%-([%d%-]+)" name="days%[%]" value="[%d%-]+" checked') do out[#out + 1] = iso:sub(6) end
  return table.concat(out, " ")
end
local function rows(html)
  local out, list = {}, html:match('<ul class="fh%-list fh%-ideas__days".-</ul>') or ""
  for row in list:gmatch("<li>(.-)</li>") do
    local box = row:match("<input[^>]*>")
    out[#out + 1] = (box and (box:find(" checked", 1, true) and "[x] " or "[ ] ") or "- ") .. K.words(row)
  end
  return table.concat(out, "\n")
end
local function dinners(monday, given)
  local args = { week = monday }
  for day, dish in pairs(given) do args[day] = dish end
  return assert(K.run("dinners", args))
end
local function ask(params, ideas) return (assert(K.ask("dinners", { params = params }, { ideas = ideas }))) end

-- ---------------------------------------------------------------------------
-- Where it is offered, and for which days
-- ---------------------------------------------------------------------------
do
  K.start({ ["Lentil soup"] = "300 g lentils" })
  dinners(K.THIS, { wednesday = "Lentil soup" })
  local html, env = week({})
  truthy(html:find(">Ask an AI for ideas</summary>", 1, true) and html:find(">Ask the AI</button>", 1, true) and env.reads, "")
  eq(days_of(html), "12-22 12-24 12-25 12-26 12-27", "from today on, and none that has its dinner")
  truthy(html:find('data%-fh%-ideas=.-id="plan%-ask".-id="plan%-form"'), "behind the ideas of the hub, before the days")
  eq(days_of(week({ week = K.NEXT })), "12-28 12-29 12-30 12-31 01-01 01-02 01-03", "another week")
  eq(days_of(week({ week = "2026-12-14" })), "", "nothing for a week gone by")

  host.trips = { { id = 900, entity_type = "group", name = "Lake Example", categoryId = K.tax.groups.trip, meta = { starts_on = "2026-12-24", ends_on = "2026-12-26" } } }
  local away = days_of(week({}))
  falsy(away:find("12-25", 1, true) and FH.away.no_dinner(K.env())["2026-12-25"], "nor for a day on which nobody is at home")
  host.trips = {}

  dinners(K.THIS, { tuesday = "a", thursday = "b", friday = "c", saturday = "d", sunday = "e" })
  falsy(week({}):find("Ask an AI", 1, true), "a full week asks for nothing")

  K.start()
  host.agent.status = { available = false, reason = "off" }
  html = week({})
  falsy(html:find("Ask an AI", 1, true) or html:find("fh-ask-ideas", 1, true), "")
  host.agent.status = { available = true, images = true, pdf = true }
  env = K.env({})
  env.can_write = false
  falsy(FH.week.body(env):find("Ask an AI", 1, true), "nor for somebody who only reads")
end

-- ---------------------------------------------------------------------------
-- The list
-- ---------------------------------------------------------------------------
do -- a day without an idea
  K.start()
  local id = ask({ days = { "2026-12-22", "2026-12-24", "2027-01-05" } }, { { day = "2026-12-22", dish = "Omelette" } }).id
  local html = week({ ideas = id })
  truthy(html:find("No idea came back for Thu 24 Dec.", 1, true), "is named")
  falsy(html:find("5 Jan.", 1, true), "but not one of another week")
  truthy(html:find('data-fh-go-on="ideas" hidden', 1, true) and html:find('data-fh-never-mind="ideas"', 1, true), "")
end

do
  K.start({ ["Lentil soup"] = "300 g lentils", ["Peanut stew"] = "200 g peanuts", Risotto = "300 g rice" })
  dinners("2026-11-09", { thursday = "Lentil soup" })
  dinners("2026-12-14", { monday = "Risotto" })
  dinners(K.THIS, { wednesday = "Pizza" })
  local id = ask({ days = { "2026-12-22", "2026-12-24", "2026-12-25", "2026-12-26" }, wish = "use up the pumpkin" }, {
    { day = "2026-12-22", dish = "lentil soup", minutes = 20 }, { day = "2026-12-24", dish = "Pumpkin <b>risotto</b>", reason = "uses up the pumpkin" },
    { day = "2026-12-25", dish = "Peanut stew" }, { day = "2026-12-26", dish = "Risotto" } }).id
  local html = week({ ideas = id })
  eq(rows(html), "[x] Tue 22 Dec lentil soup 20 minutes · not had since Thu 12 Nov Another one with AI for Tuesday\n"
    .. "[x] Thu 24 Dec Pumpkin ‹b›risotto‹/b› uses up the pumpkin · no recipe yet Another one with AI for Thursday\n"
    .. "[ ] Fri 25 Dec Peanut stew Allergy, Peanuts: Theo Another one with AI for Friday\n"
    .. "[x] Sat 26 Dec Risotto had Mon 14 Dec Another one with AI for Saturday", "what the AI said, and what the hub knows")
  falsy(html:find("<b>risotto", 1, true), "text and never markup")
  truthy(html:find("Suggested by an AI. Nothing of it is on the plan yet.", 1, true) and html:find(">Put 3 on the plan</button>", 1, true), "what may do harm to somebody is hers to tick")
  truthy(html:find('value="use up the pumpkin"', 1, true), "her wish is there for the next time")
  eq(rows(week({ ideas = "nonsense" })), "", "")

  K.call("api/reading", { op = "change", id = id, changes = { { n = 2, on = false } } })
  dinners(K.THIS, { friday = "Goulash" })
  html = week({ ideas = id })
  truthy(rows(html):find("[ ] Thu 24 Dec Pumpkin ‹b›risotto", 1, true) and rows(html):find("- Fri 25 Dec: Goulash is planned by now, and not Peanut stew.", 1, true), rows(html))
  truthy(html:find(">Put 2 on the plan</button>", 1, true), "her ticks are kept, and a day that has its dinner has none")

  dinners(K.THIS, { friday = "" })
  K.call("api/reading", { op = "change", id = id, changes = { { n = 3, on = true } } })
  truthy(rows(week({ ideas = id })):find("[x] Fri 25 Dec Peanut stew", 1, true), "her own tick is kept there as well")

  -- Another one for a day, and the rest stays as it is.
  eq(ask({ days = { "2026-12-26" }, reading = id }, { { day = "2026-12-26", dish = "Omelette" } }).id, id, "")
  truthy(rows(week({ ideas = id })):find("[ ] Thu 24 Dec Pumpkin ‹b›risotto", 1, true) and rows(week({ ideas = id })):find("[x] Sat 26 Dec Omelette no recipe yet", 1, true), "")

  -- What was asked for is there also when the AI is off by then.
  host.agent.status = { available = false, reason = "off" }
  html = week({ ideas = id })
  truthy(rows(html):find("Omelette", 1, true), "")
  falsy(html:find("Another one with AI", 1, true) or html:find("Ask an AI", 1, true), "")
end

-- ---------------------------------------------------------------------------
-- Onto the plan
-- ---------------------------------------------------------------------------
do
  K.start({ ["Lentil soup"] = "300 g lentils\n1 onion", ["Peanut stew"] = "200 g peanuts" })
  local id = ask({ days = { "2026-12-24", "2026-12-25", "2026-12-26", "2026-12-29" } }, { { day = "2026-12-24", dish = "lentil soup" }, { day = "2026-12-25", dish = "Pizza every Friday" },
    { day = "2026-12-26", dish = "Peanut stew" }, { day = "2026-12-29", dish = "Omelette" } }).id
  eq(select(2, K.run("ideas_plan", { id = id })), "Tick an idea first.", "")
  eq(select(2, K.run("ideas_plan", { id = "gone", picks = { "1" } })), "These ideas are not kept any more. Ask again.", "")

  dinners(K.THIS, { saturday = "Goulash" })
  local r = K.run("ideas_plan", { id = id, picks = { "1", "2", "3", "4" } })
  eq(K.dinners(K.THIS), "thu Lentil soup, fri Pizza every Friday, sat Goulash", "a day that has got a dinner keeps it, and the words of an AI plan no Fridays")
  eq(K.dinners(K.NEXT), "tue Omelette", "two weeks in one go")
  truthy(r.message:find("On the plan: Lentil soup on Thu 24 Dec, Pizza every Friday on Fri 25 Dec and Omelette on Tue 29 Dec. Sat 26 Dec keeps Goulash.", 1, true), r.message)
  truthy(r.offer, "with the way to the shopping list, as for every dinner")
  eq(rows(week({ ideas = id })), "", "nothing is left to be ticked")
  assert(K.take(r.undo))
  eq(K.dinners(K.THIS) .. "/" .. K.dinners(K.NEXT), "sat Goulash/", "one undo for all of it")
  truthy(rows(week({ ideas = id })):find("[x] Thu 24 Dec lentil soup", 1, true), "and the ideas are there again")

  eq(select(2, K.run("ideas_plan", { id = id, picks = { "3" } })), "Sat 26 Dec keeps Goulash. Nothing else was ticked.", "")
  r = K.run("ideas_plan", { id = id, picks = { "1" } })
  local list = r.offer.op or r.offer.choices[1].op
  assert(K.take(list))
  truthy(K.list():find("300 g lentils", 1, true), "the offer puts it on the list")

  dinners(K.THIS, { saturday = "" })
  truthy(K.run("ideas_plan", { id = id, picks = { "3" } }).message:find("Contains peanuts: Theo.", 1, true), "and it warns as for every dinner")
end

H.finish()
