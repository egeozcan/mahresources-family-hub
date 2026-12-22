-- Unit tests for quick capture: what one typed line turns into.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local eq = H.eq

-- 2026-12-22 is a Tuesday.
local PEOPLE = { { id = 1, name = "Mira Example" }, { id = 2, name = "Jonas Example" }, { id = 3, name = "Theo Example" }, { id = 4, name = "Lena Example" } }
local function show(text)
  local r = FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE })
  return table.concat({ r.kind, r.title, r.date or "-", r.time or "-", r.repeats or "-", r.person_name and r.person_name:match("^%S+") or "-" }, " | ")
end

for _, c in ipairs({
  -- the lines of the persona
  { "dentist called, Theo 14 January 15:30", "event | dentist called, Theo | 2027-01-14 | 15:30 | - | Theo" },
  { "sign the school form by Friday (Jonas)", "todo | sign the school form | 2026-12-25 | - | - | Jonas" },
  { "Theo said the moon follows us because it is lonely", "memory | Theo said the moon follows us because it is lonely | 2026-12-22 | - | - | Theo" },
  -- who
  { "Jonas: book the car service", "todo | book the car service | - | - | - | Jonas" },
  { "Jonas has to renew the parking permit tomorrow", "todo | renew the parking permit | 2026-12-23 | - | - | Jonas" },
  { "@lena pack the climbing bag today", "todo | pack the climbing bag | 2026-12-22 | - | - | Lena" },
  { "call Theo's teacher", "todo | call Theo's teacher | - | - | - | -" },
  -- when
  { "water the plants every week", "todo | water the plants | 2026-12-22 | - | weekly | -" },
  { "change bedding every 2 weeks", "todo | change bedding | 2026-12-22 | - | biweekly | -" },
  { "Lena climbing every Tuesday 17:00", "event | Lena climbing | 2026-12-22 | 17:00 | weekly | Lena" },
  { "bins every other Thursday", "todo | bins | 2026-12-24 | - | biweekly | -" },
  { "pay the kindergarten fee monthly", "todo | pay the kindergarten fee | 2026-12-22 | - | monthly | -" },
  { "parents evening 12.1. at 7pm", "event | parents evening | 2027-01-12 | 19:00 | - | -" },
  { "return library books in 2 weeks", "todo | return library books | 2027-01-05 | - | - | -" },
  { "book the ferry before 1 March", "todo | book the ferry | 2027-03-01 | - | - | -" },
  { "visit Helga next Friday", "event | visit Helga | 2027-01-01 | - | - | -" },
  { "swimming at 9", "event | swimming | 2026-12-22 | 09:00 | - | -" },
  { "tax papers 31/7/2027", "todo | tax papers | 2027-07-31 | - | - | -" },
  { "school play January 20th 2027 5:30 pm", "event | school play | 2027-01-20 | 17:30 | - | -" },
  { "renew passport 2027-02-03", "todo | renew passport | 2027-02-03 | - | - | -" },
  { "party at 12am", "event | party | 2026-12-22 | 00:00 | - | -" },
  -- words that only look like dates stay in the title
  { "we sat in the sun", "todo | we sat in the sun | - | - | - | -" },
  { "buy a 14.1 inch laptop bag", "shopping | a 14.1 inch laptop bag | - | - | - | -" },
  { "return 3 books", "todo | return 3 books | - | - | - | -" },
  { "ask about 32.13.", "todo | ask about 32.13. | - | - | - | -" },
  { "tomorrow", "todo | tomorrow | - | - | - | -" },
  { "meet at 25:00", "todo | meet at 25:00 | - | - | - | -" },
  -- the other kinds
  { "gift for Lena: chalk bag", "gift_idea | chalk bag | - | - | - | Lena" },
  { "gift idea climbing gym pass", "gift_idea | climbing gym pass | - | - | - | -" },
  { "memory: first snow with Theo at 14:00", "memory | first snow with Theo at 14:00 | 2026-12-22 | - | - | Theo" },
}) do
  eq(show(c[1]), c[2], "capture: " .. c[1])
end

local function items(text) return table.concat(FH.capture.parse(text, { today = "2026-12-22", people = PEOPLE }).items or {}, "|") end
eq(items("we are out of dishwasher tablets"), "dishwasher tablets", "out of")
eq(items("buy milk, eggs and bread"), "milk|eggs|bread", "a list of things")
eq(items("shopping: 2 l milk; candles"), "2 l milk|candles", "a semicolon separates too")

-- Two people with the same first name are never guessed between.
do
  local r = FH.capture.parse("Alex: feed the cat", { today = "2026-12-22", people = { { id = 1, name = "Alex A" }, { id = 2, name = "Alex B" } } })
  eq(r.person_id, nil, "an ambiguous name assigns nobody")
  eq(r.title, "Alex: feed the cat", "and stays in the title")
end
eq(FH.capture.parse("", { today = "2026-12-22" }).title, "", "an empty line has an empty title")

H.finish()
