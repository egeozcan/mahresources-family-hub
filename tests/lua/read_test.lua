-- FH.read: what the hub makes of an answer of an AI, on a small library in memory. The answers here are written as one
-- would give them, and as nobody should.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local family = dofile("tests/lua/family.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local R, D = FH.read, FH.dates
local lib, host, row, reset, environment = family.lib, family.host, family.row, family.reset, family.env
local MIRA, JONAS, THEO, LENA = family.MIRA, family.JONAS, family.THEO, family.LENA

-- What the hub says about an answer: its view, and the reading behind it.
local function letter(entries, more)
  local reply = { entries = entries }
  for k, v in pairs(more or {}) do reply[k] = v end
  local env = environment()
  local answer = R.check(reply, env, { files = reply.files or 1 })
  local files = {}
  for i = 1, reply.files or 1 do files[i] = { name = "IMG_" .. i .. ".jpg", kind = "image" } end
  local reading = { entries = answer.entries, files = files, side = { entries = {} }, letter = answer.letter, letter_date = answer.letter_date, more = answer.more, more_after = answer.more_after, bins = answer.bins }
  return R.view(reading, env), reading, env
end
local function side_of(reading, n)
  local key = tostring(n)
  reading.side.entries[key] = reading.side.entries[key] or { fields = {}, answers = {} }
  return reading.side.entries[key]
end
local function note(one, key)
  for _, n in ipairs(one.notices or one.top or {}) do if n.key == key then return n end end
  return nil
end
local function says(one, key) local n = note(one, key) return n and n.text or nil end
-- The labels of a notice, the one taken for granted with a star.
local function buttons(one, key)
  local out, n = {}, note(one, key)
  for i, c in ipairs(n and n.choices or {}) do out[i] = c.label .. (c.chosen and "*" or "") end
  return table.concat(out, " | ")
end
local function value(one, key, label)
  for _, c in ipairs((note(one, key) or {}).choices or {}) do if c.label == label then return c.value end end
  error("no choice " .. label .. " under " .. key .. ": " .. buttons(one, key))
end
local function answered(reading, env, n, key, one, label)
  side_of(reading, n).answers[key] = value(one, key, label)
  return R.view(reading, env)
end
local function names_of(ids) return type(ids) == "table" and tostring(table.concat(ids, ",")) or tostring(ids) end

-- ---------------------------------------------------------------------------
-- The kinds, the form of the answer and the instructions
-- ---------------------------------------------------------------------------

-- Fields that no paper has: the hub fills them in, or they are asked elsewhere.
local LEFT_OUT = {
  event = "called_off goes_on series turns_by round_of round usual",
  todo = "status with turns_by let_go from_done over_after repeat_from called_off series moved bins_of usually round_of round usual done_on done_by rounds done_undo",
  shopping_list = "store often often_once at_home ready_made needs_nothing shop_order archived",
  recipe = "rating", id_document = "booked_for", contract = "status",
}
do
  local schema = R.schema()
  local fields = schema.properties.entries.items.properties
  eq(schema.type, "object", "an object at the root")
  local text = FH.json.encode(schema)
  truthy(#text < 24 * 1024, "the schema fits into the host's 24 KiB (" .. #text .. ")")
  truthy(not text:find("%$ref"), "and refers to nothing")
  reset()
  local told = R.instructions(environment())
  truthy(FH.util.ulen(told) < 8000, "the instructions fit into 8,000 characters (" .. FH.util.ulen(told) .. ")")
  truthy(told:find("Wednesday 30 December 2026, 2026-12-30", 1, true), "they say which day it is")
  truthy(told:find("Theo (child)", 1, true) and told:find("Helga (grandparent)", 1, true), "and who is in the family")

  local known = {}
  for _, k in ipairs(R.KINDS) do
    truthy(FH.util.contains(fields.kind.enum, k.key), k.key .. " is one the AI can answer")
    local mapped = {}
    for _, f in ipairs(k.fields) do
      truthy(f.label and f.type, k.key .. "." .. f.name .. " has a label and a type")
      if f.of then mapped[f.of] = true end
      if not f.hub then
        local p = fields[f.name]
        truthy(p, "the schema has " .. k.key .. "." .. f.name)
        truthy(p and (p.description or "") ~= "" or f.of, k.key .. "." .. f.name .. " says what it is")
        if f.type == "enum" then
          for _, o in ipairs(f.options) do truthy(FH.util.contains(p.enum, o.value), k.key .. "." .. f.name .. " may be " .. o.value) end
        end
        known[f.name] = true
      end
    end
    if k.carrier then
      local out = {}
      for word in (LEFT_OUT[k.carrier] or ""):gmatch("%S+") do out[word] = true end
      for _, f in ipairs(FH.carrier[k.carrier].fields) do
        truthy(mapped[f.key] or out[f.key], "a carrier's field is found on a paper or left out on purpose: " .. k.carrier .. "." .. f.key)
        falsy(mapped[f.key] and out[f.key], "and not both: " .. k.carrier .. "." .. f.key)
      end
    end
  end
  for name in pairs(fields) do
    truthy(known[name] or (" n kind quote files day_from day_words weekday "):find(" " .. name .. " ", 1, true), "every property is a field of some kind: " .. name)
  end
end

-- ---------------------------------------------------------------------------
-- Text
-- ---------------------------------------------------------------------------

eq(R.tame("[plugin:x y]"), "(plugin:x y)", "no shortcode")
eq(R.tame("a <b>bold</b> <img src=x onerror=y>"), "a \226\128\185b\226\128\186bold\226\128\185/b\226\128\186 \226\128\185img src=x onerror=y\226\128\186", "no HTML")
eq(R.tame("&#91;meta path&#93; &lbrack;x&rbrack;; &lt;b&gt;"), "& #91;meta path& #93; & lbrack;x& rbrack;; & lt;b& gt;", "nor one that is written in entities")
eq(R.tame("H&M, AT&T &amp; Sons; R&D"), "H&M, AT&T & Sons; R&D", "and what is only a sign stays one")
do -- What the renderer makes of a text: an entity is a sign again, whatever was taken out of it before.
  local NAMES = { lt = "<", gt = ">", LT = "<", GT = ">", lbrack = "[", lsqb = "[", rbrack = "]", rsqb = "]", amp = "&", AMP = "&", num = "#", semi = ";" }
  local function rendered(text)
    return (text:gsub("&#[xX](%x+);", function(n) return tonumber(n, 16) < 128 and string.char(tonumber(n, 16)) or "?" end):gsub("&#(%d+);", function(n) return tonumber(n) < 128 and string.char(tonumber(n)) or "?" end):gsub("&(%a+);", NAMES))
  end
  eq(rendered("&#9" .. "1;&#x5B;&lbrack;&lt;"), "[[[<", "")
  for _, text in ipairs({ "&#9;1;mrql x&#9;3;", "&#6;0;img src=x&#6;2;", "&#&#9;1;", "&&#91;", "&am&amp;p;#91;", "&amp;#91;", "&amp;amp;#91;", "&\226\128\139#91;", "&#\0009\1;1;", "&#9\194\1551;", "&#91", "&lbrack", "&l&lt;t;", "&#x5;b;", "&lt;;;", "&\\#91;", "&@#91;", "&l\\t;", "&(l)brack;", "&*#*91;" }) do
    for _, whole in ipairs({ R.tame(text), R.tame(text, 100, true), R.tame(text) .. "; " .. R.tame(text) }) do falsy(rendered(whole):find("[%[%]<>]"), "no bracket comes back: " .. text) end
    -- The hub takes signs out of a name that it puts into a link or a list.
    for _, sign in ipairs({ "\\", "@", "[%[%]<>@]", "%p" }) do falsy(rendered((R.tame(text):gsub(sign, "")) .. "; "):find("[%[%]<>]"), "nor when signs are taken out later: " .. text) end
  end
  -- And of whatever can be put together from its pieces.
  local PIECES, seed, back = { "&", "#", ";", "9", "1", "91", "93", "60", "x5b", "lt", "gt", "lbrack", "amp", " ", "\n", "\t", "\226\128\139", "\1", "\194\155", "[", "<", "&amp;", "&#", "\\", "@", "(" }, 7, 0
  for _ = 1, 4000 do
    local text = {}
    for i = 1, 3 + seed % 9 do
      seed = (seed * 1103 + 12345) % 1000003
      text[i] = PIECES[seed % #PIECES + 1]
    end
    text = table.concat(text)
    local tamed = R.tame(text, 100, seed % 2 == 0)
    if rendered(tamed .. "; "):find("[%[%]<>]") or rendered((tamed:gsub("[\\@]", "")) .. "; "):find("[%[%]<>]") then back = back + 1 end
  end
  eq(back, 0, "in 4000 of them")
end
eq(R.tame("![x](https://example.org/a.png)"), "!(x)(https://example.org/a.png)", "no picture from elsewhere")
eq(R.tame("one\0\7\27 two\226\128\174\226\128\139 three"), "one two three", "nothing that cannot be seen")
eq(R.tame("one\194\133\194\155 two"), "one two", "in either set of control characters")
eq(R.tame("one\r\ntwo\n\n\n\nthree", 100, true), "one\ntwo\n\nthree", "lines are kept where they are wanted")
eq(R.tame("one\ntwo"), "one two", "and else are one")
eq(R.tame(12), "", "what is no text is none")
eq(FH.util.ulen(R.tame(("\195\164"):rep(300), 200)) <= 200, true, "a text is cut by characters")
eq(R.link("javascript:alert(1)"), nil, "a script is no address")
eq(R.link("data:text/html,x"), nil, "nor data")
eq(R.link("www.example.org"), "https://www.example.org", "an address without its beginning gets one")
eq(R.link("example.org:8080/a"), "https://example.org:8080/a", "a port is none")
eq(R.link("http://example.org/a?b=1"), "http://example.org/a?b=1", "and one that has it stays")
eq(R.link("no address"), nil, "words are no address")

-- ---------------------------------------------------------------------------
-- Answers of small models, as they came
-- ---------------------------------------------------------------------------

do -- last year, for a planner without years
  reset()
  local function read(raw)
    raw.kind, raw.title = "event", "Sports day"
    return R.check({ entries = { raw } }, environment(), {}).entries[1].date
  end
  eq(read({ date = "2026-05-09", weekday = "sunday", day_from = "full" }), "2027-05-09", "9 May 2027 is the Sunday")
  eq(read({ date = "2026-05-09", weekday = "tuesday", day_from = "full" }), "2026-05-09", "a weekday that fits in neither year is asked about")
  eq(read({ date = "2026-05-09", weekday = "saturday", day_from = "full" }), "2026-05-09", "and what fits is over")
  eq(read({ date = "2027-01-09", weekday = "sunday", day_from = "full" }), "2027-01-09", "a day to come keeps its year")
end

do -- without a title
  reset()
  local function read(raw)
    local reading = R.check({ entries = { raw } }, environment(), {})
    return reading.entries[1] or {}
  end
  local slip = read({ about = { "Theo" }, kind = "todo", date = "2027-01-12", day_from = "full", details = "Abschnitt unten wieder abgeben." })
  eq(tostring(slip.title) .. "|" .. tostring(slip.details), "Abschnitt unten wieder abgeben|nil", "a to-do is named after its details")
  local off = read({ about = { "Theo" }, kind = "event", event_kind = "holiday", date = "2027-02-08", no_school = true, details = "beweglicher Ferientag, die Schule bleibt geschlossen." })
  eq(tostring(off.title) .. tostring(off.no_school), "Beweglicher Ferientag, die Schule bleibt geschlossentrue", "so is a day without school")
  local two = read({ kind = "todo", date = "2027-01-12", details = "Bitte bis 12. Januar bei Dr. Muster abgeben. Der Zettel liegt bei." })
  eq(tostring(two.title) .. "|" .. tostring(two.details), "Bitte bis 12. Januar bei Dr. Muster abgeben|Bitte bis 12. Januar bei Dr. Muster abgeben. Der Zettel liegt bei.", "after the first sentence, and the rest is kept")
  local long = read({ kind = "todo", date = "2027-01-12", details = ("word "):rep(40) })
  truthy(#(long.title or "") < 90 and long.details, "a long one is cut in the name and not in the details")
  local card = { kind = "event", event_kind = "appointment", date = "2027-01-25", time = "14:15", company = "Zahnarztpraxis M\195\188ller", address = "Hauptstr. 5, 12345 Beispielstadt", about = { "Theo" } }
  local dentist = read(card)
  eq(tostring(dentist.title) .. "|" .. tostring(dentist.location), "Zahnarztpraxis M\195\188ller|Hauptstr. 5, 12345 Beispielstadt", "an appointment is named after the practice")
  card.title = "Zahnarzttermin"
  eq(read(card).location, "Zahnarztpraxis M\195\188ller, Hauptstr. 5, 12345 Beispielstadt", "or is there, when it has a name")
  card.location = "Raum 3"
  eq(read(card).location, "Raum 3", "a place on the paper stays")
  eq(read({ kind = "event", date = "2027-02-08", no_school = true }).title, "No school", "nothing with a day is dropped")
  eq(read({ kind = "event", date = "2027-02-08", event_kind = "appointment" }).title, "Appointment", "")
  eq(read({ kind = "event", date = "2027-02-08", event_kind = "shift", shift = "night", quote = "N", about = { "Jonas" } }).title, "Night shift", "a cell of a roster has no words")
  eq(read({ kind = "event", quote = "Fest am 8.2.", date = "2027-02-08" }).title, "Fest am 8.2.", "")
  eq(read({ kind = "event" }).kind, nil, "but what says nothing is")
end

do -- the firm in a field of another kind, and a day off in a roster
  reset()
  local function read(raw) return R.check({ entries = { raw } }, environment(), {}).entries[1] or {} end
  eq(read({ kind = "contract", company = "Example Power", amount = 89 }).provider, "Example Power", "who a contract is with")
  eq(read({ kind = "receipt", company = "Example Store", amount = 9 }).store, "Example Store", "where it was bought")
  eq(read({ kind = "contact", provider = "Example Practice" }).company, "Example Practice", "whose card it is")
  eq(read({ kind = "contract", company = "Shop", provider = "Example Power" }).provider, "Example Power", "its own field counts first")
  local fixed = R.check({ entries = { { n = 1, kind = "contract", provider = "", company = "Example Power" } } }, environment(), { correction = true }).entries[1]
  eq(fixed.provider, nil, "also when a correction empties it")
  eq(read({ kind = "event", event_kind = "shift", title = "frei", date = "2027-01-06", about = { "Jonas" } }).kind, nil, "a day off is no shift")
  eq(read({ kind = "event", event_kind = "shift", title = "On call", date = "2027-01-06", about = { "Jonas" } }).shift, "other", "any other is")
end

-- ---------------------------------------------------------------------------
-- Days
-- ---------------------------------------------------------------------------

eq(R.year_of("2026-01-15", nil, "2026-12-30"), "2027-01-15", "15 January at the end of December is the next one")
eq(R.year_of("2027-01-13", nil, "2027-01-14"), "2027-01-13", "yesterday is yesterday")
eq(R.year_of("2027-11-20", nil, "2027-01-14"), "2026-11-20", "two months are not too long ago")
eq(R.year_of("2026-11-01", nil, "2027-01-14"), "2027-11-01", "more are")
eq(R.year_of("2027-10-16", "friday", "2027-01-14"), "2026-10-16", "but for the weekday that fits")
eq(R.year_of("2027-01-16", "friday", "2026-12-30"), "2027-01-16", "a weekday that would fit a year ago is a mistake")
eq(R.year_of("2028-02-29", nil, "2027-12-30"), "2028-02-29", "29 February is in the year that has one")
do
  reset("2027-01-14") -- a Thursday
  local function day(e, more)
    e.kind, e.title = "todo", "Return the form"
    local _, reading = letter({ e }, more)
    return reading.entries[1].date
  end
  eq(day({ date = "2027-01-13", day_from = "no_year", weekday = "wednesday" }), "2027-01-13", "a letter found a day late")
  eq(day({ date = "2028-01-13", day_from = "no_year" }), "2027-01-13", "also without the weekday, and whatever year the AI thought of")
  eq(day({ date = "2027-01-20", day_from = "words", weekday = "wednesday" }, { letter_date = "2027-01-11" }), "2027-01-20", "the AI may know better which Wednesday")
  eq(day({ date = "2027-01-15", day_from = "words", weekday = "wednesday" }, { letter_date = "2027-01-11" }), "2027-01-13", "a weekday alone counts from the day of the letter")
  eq(day({ weekday = "wednesday" }, { letter_date = "2027-01-11" }), "2027-01-13", "also when the AI gives no day")
  eq(day({ date = "2026-05-04", day_from = "words", weekday = "monday" }), "2027-01-18", "and from today where the letter has none")
  eq(day({ date = "2027-12-18", day_from = "no_year" }, { letter_date = "2026-12-01" }), "2026-12-18", "the year is that of the letter")
  eq(day({ date = "2027-03-02", day_from = "full" }), "2027-03-02", "a printed year is left alone")
  local view = letter({ { kind = "event", title = "Ferien", date = "2026-12-28", ends_on = "2026-01-08", day_from = "full" } })
  eq(view.entries[1].entry.ends_on, "2027-01-08", "from 28 December to 8 January goes over the new year")
end

-- ---------------------------------------------------------------------------
-- A German letter
-- ---------------------------------------------------------------------------

do
  reset("2027-01-08")
  local view, reading = letter({
    { kind = "event", title = "Museumsausflug", event_kind = "activity", date = "2027-01-15", day_from = "no_year", weekday = "friday", time = "8:00", time_to = "15:30", location = "Example Museum", about = { "Theo" },
      bring = { "Regenjacke", "Brotdose", "6 Euro" }, quote = "Am Freitag, 15. Januar, treffen wir uns um 8 Uhr", files = { 1 } },
    { kind = "todo", title = "Theos Formular abgeben", date = "2027-01-13", day_from = "words", day_words = "bis Mittwoch", weekday = "wednesday", about = { "theo" }, files = { 1, 7 } },
  }, { letter = "School letter", letter_date = "2027-01-08" })
  local trip, form = view.entries[1], view.entries[2]
  eq(reading.letter, "School letter", "what it is")
  eq(trip.entry.time .. " " .. trip.entry.time_to, "08:00 15:30", "times as the hub writes them")
  eq(names_of(trip.entry.about), tostring(THEO), "a name becomes the person")
  eq(#trip.entry.bring, 3, "what to bring stays with the event")
  eq(trip.ticked, true, "an ordinary entry is ticked")
  eq(trip.does.what, "new", "and is a new one")
  eq(#trip.notices, 0, "nothing to say about it")
  eq(form.entry.title, "Theo: Theos Formular abgeben", "the hub finds the child in the title by its name")
  eq(form.entry.said, "Theos Formular abgeben", "what the letter calls it is kept")
  eq(says(form, "taken"), "\226\128\156bis Mittwoch\226\128\157, read as 13 January.", "a day that was worked out is told")
  eq(#form.entry.files, 1, "a file that was not sent is dropped")
  eq(view.ticked, 2, "both can be saved")
  eq(view.open, nil, "nothing is asked")
  eq(#view.top, 0, "nor at the top")
  eq(reading.entries[1].n .. reading.entries[2].n, "12", "the hub numbers them itself")
end

-- Who a letter is about, when it does not say.
do
  reset()
  local view, reading, env = letter({ { kind = "event", title = "Wandertag Klasse 1b", date = "2027-01-15", day_from = "full" }, { kind = "todo", title = "Zettel abgeben", date = "2027-01-13", day_from = "full" } })
  eq(says({ notices = view.top }, "about"), "Who is this letter about?", "asked once for all")
  eq(buttons({ notices = view.top }, "about"), "Lena | Theo | Jonas | Mira | Everyone", "with everybody who lives here, the children first")
  eq(view.open and view.open.key, "about", "and it holds Save")
  reading.side.about = { THEO }
  view = R.view(reading, env)
  eq(view.open, nil, "answered")
  eq(says({ notices = view.top }, "about"), "Who is this letter about?", "and still there, so that she can say otherwise")
  eq(names_of(view.entries[1].entry.about), tostring(THEO), "it goes for all of them")
  eq(view.entries[2].entry.title, "Theo: Zettel abgeben", "and the to-do says whose it is")
  side_of(reading, 2).fields.about = { LENA }
  view = R.view(reading, env)
  eq(view.entries[2].entry.title, "Lena: Zettel abgeben", "but for one that was changed")
  reading.side.about = "all"
  view = R.view(reading, env)
  eq(view.entries[1].entry.all, true, "everyone is an answer")
  eq(#view.top, 0, "and settles it")
end

-- A year that is missing, a day that is, one that is over, and another weekday.
do
  reset()
  local view, reading, env = letter({
    { kind = "event", title = "Konzert", date = "2027-01-15", day_from = "no_year", about = { "Lena" } },
    { kind = "event", title = "Sommerfest", about = { "Lena" } },
    { kind = "event", title = "Basar", date = "2026-12-23", day_from = "full", about = { "Lena" } },
    { kind = "event", title = "Vorspiel", date = "2027-01-16", day_from = "no_year", weekday = "friday", about = { "Lena" } },
    { kind = "todo", title = "Lena: Geld abgeben", date = "2026-12-29", day_from = "full", about = { "Lena" } },
    { kind = "todo", title = "Lena: Zettel abgeben", date = "2026-11-02", day_from = "full", about = { "Lena" } },
  })
  eq(says(view.entries[1], "taken"), "No year on it, read as 15 January 2027.", "the year it was read as is told")
  eq(says(view.entries[2], "day"), "No day on it. When is it?", "an event needs a day")
  eq(view.open.n, 2, "the first question")
  eq(says(view.entries[3], "past"), "That was last week.", "what is over")
  eq(view.entries[3].ticked, false, "is not ticked")
  eq(view.entries[3].open, nil, "and asks nothing")
  eq(says(view.entries[4], "weekday"), "The letter says Friday, but 16 January is a Saturday.", "the weekday is compared")
  eq(buttons(view.entries[4], "weekday"), "Fri 15 Jan | Sat 16 Jan | Leave it out", "with both days")
  eq(view.entries[4].ticked, false, "a question is not ticked")
  eq(says(view.entries[5], "late"), "The day was Tue 29 Dec. Still to do?", "a to-do of yesterday may be open")
  eq(view.entries[6].open, nil, "one of November is not asked")
  eq(view.entries[6].ticked, false, "and not ticked")
  view = answered(reading, env, 4, "weekday", view.entries[4], "Fri 15 Jan")
  eq(view.entries[4].entry.date, "2027-01-15", "her answer is the day")
  eq(view.entries[4].ticked, true, "and it is ticked")
  view = answered(reading, env, 5, "late", view.entries[5], "Today")
  eq(view.entries[5].entry.date, "2026-12-30", "today")
  side_of(reading, 2).fields.date = "2027-06-12"
  view = R.view(reading, env)
  eq(view.entries[2].ticked, true, "a day she typed answers the question")
  eq(view.open, nil, "nothing is open any more")
  side_of(reading, 4).answers = { weekday = "out" }
  view = R.view(reading, env)
  eq(view.entries[4].ticked, false, "Leave it out")
  eq(view.open, nil, "is an answer")
end
-- ---------------------------------------------------------------------------
-- What is in the hub already
-- ---------------------------------------------------------------------------

local function event(id, name, date, more)
  more = more or {}
  local meta = { date = date }
  for _, key in ipairs({ "time", "time_to", "location", "ends_on", "repeats", "repeats_until", "skips", "with", "kind" }) do meta[key] = more[key] end
  return row("event", id, name, meta, more)
end
local function todo(id, name, due, more)
  more = more or {}
  return row("todo", id, name, { due = due, time = more.time, repeats = more.repeats, status = more.status, done_on = more.done_on, with = more.with }, more)
end
-- One entry about Theo in January 2027, and what the hub says about it.
local function one(e, more)
  e.kind, e.day_from = e.kind or "event", e.day_from or "full"
  if e.about == nil then e.about = { "Theo" } end
  local view, reading, env = letter({ e }, more)
  return view.entries[1], reading, env, view
end

do -- the same letter twice, and one with more on it
  reset()
  event(50, "Trip to the museum", "2027-01-15", { time = "08:00", time_to = "15:30", location = "Example Museum", owner = THEO, description = "Please bring:\nrain jacket\nlunch box" })
  local same, _, _, view = one({ title = "Trip to the museum", date = "2027-01-15", time = "08:00", time_to = "15:30", location = "Example Museum", bring = { "Rain jacket", "Lunch box" } })
  eq(same.does.what, "nothing", "all of it is there")
  eq(same.ticked, false, "so it is not ticked")
  eq(says(same, "there"), "In the hub already: \226\128\156Trip to the museum\226\128\157, Fri 15 Jan 08:00, Theo.", "and says so")
  eq(view.there, true, "everything on this letter is in the hub")
  local more = one({ title = "Trip to the museum", date = "2027-01-15", bring = { "rain jacket", "6 euros" }, details = "Meeting point is the main entrance." })
  eq(more.does.what, "add", "what is new is added")
  eq(table.concat(more.does.fields.bring, ","), "6 euros", "only what is not there: the first item says nothing about the rest")
  eq(says(more, "there"), "In the hub already: \226\128\156Trip to the museum\226\128\157, 08:00, Theo. New: to bring: 6 euros, more about it.", "and named")
  eq(buttons(more, "there"), "Add to it* | A new one", "which is chosen")
  eq(more.ticked, true, "and ticked")
end

do -- another time on the same day, an evening that is Mira's, nobody's, two on one day, another child's
  reset()
  event(50, "Parents' evening", "2027-01-19", { time = "19:00", owner = THEO, location = "Hall" })
  local later = one({ title = "Parents' evening", date = "2027-01-19", time = "18:00", location = "Gym" })
  eq(later.does.what, "change", "another time is a change and never nothing new")
  eq(later.does.set.time .. later.does.set.location, "18:00Gym", "of the time and the place")
  eq(says(later, "there"), "In the hub already: \226\128\156Parents' evening\226\128\157, 19:00, Theo. At 18:00 instead of 19:00, Gym instead of Hall.", "in words")
  eq(buttons(later, "there"), "Change it* | A new one", "chosen for what is surely this one")
  local place = one({ title = "Parents' evening", date = "2027-01-19", location = "Gym" })
  eq(place.does.what .. tostring(place.does.set.time), "changenil", "another place only")

  reset()
  event(50, "Parents' evening", "2027-01-19", { time = "19:00", owner = MIRA })
  local hers, reading, env = one({ title = "Parents' evening", date = "2027-01-19", time = "19:00" })
  eq(hers.open, "there", "an evening that is Mira's is asked about")
  eq(says(hers, "there"), "Is this your \226\128\156Parents' evening\226\128\157, 19:00, Mira?", "by its name, its time and whose it is")
  eq(buttons(hers, "there"), "Yes, it is | No, a new one | Leave it out", "")
  hers = answered(reading, env, 1, "there", hers, "Yes, it is").entries[1]
  eq(hers.does.what .. tostring(hers.ticked), "nothingfalse", "it is, and nothing is new")
  local _, second = one({ title = "Parents' evening", date = "2027-01-19", time = "18:00" })
  side_of(second, 1).answers.there = "add:parents' evening"
  eq(R.view(second, env).entries[1].does.what, "change", "at another time it changes that one")
  side_of(second, 1).answers.there = "new"
  eq(R.view(second, env).entries[1].does.what, "new", "or stays one of its own")

  reset()
  event(50, "Parents' evening", "2027-01-19", { time = "19:00" })
  eq(one({ title = "Parents' evening", date = "2027-01-19", time = "19:00" }).does.what, "nothing", "nobody's at the same time is this one")
  local nobodys = one({ title = "Parents' evening", date = "2027-01-19", time = "18:00" })
  eq(says(nobodys, "there"), "\226\128\156Parents' evening\226\128\157, 19:00, nobody's name on it. Is this it, at 18:00?", "at another time it may be a sibling's")
  eq(buttons(nobodys, "there"), "Change it | No, a new one | Leave it out", "")

  reset()
  event(50, "Parents' evening 5a", "2027-01-19", { time = "19:00", owner = LENA })
  event(51, "Lena parents' evening", "2027-01-19", { time = "19:00", owner = MIRA })
  local theirs = one({ title = "Parents' evening 1b", date = "2027-01-19", time = "19:00" })
  eq(theirs.does.what .. #theirs.notices, "new0", "another child's is never this one, by its owner or by its title")

  reset()
  event(50, "Parents' evening", "2027-01-19", { time = "19:00", owner = THEO })
  event(51, "Parents' evening", "2027-01-19", { time = "20:00" })
  local two = one({ title = "Parents' evening", date = "2027-01-19" })
  eq(two.open, "there", "two of that name on one day are asked about")
  eq(says(two, "there"), "Is it one of these?", "")
  two = one({ title = "Parents' evening", date = "2027-01-19", time = "19:00" })
  eq(two.does.what .. ": " .. says(two, "there"), "nothing: In the hub already: \226\128\156Parents' evening\226\128\157, Tue 19 Jan 19:00, Theo.", "but the one at that hour is it")
end

do -- a word in common, also inside a longer one; the same time; something else on that day
  reset()
  event(50, "Trip to the museum", "2027-01-15", { owner = THEO })
  local german = one({ title = "Museumsausflug", date = "2027-01-15", time = "08:00" })
  eq(says(german, "there"), "Is this your \226\128\156Trip to the museum\226\128\157, Theo? New: 08:00.", "the museum is in Museumsausflug")
  eq(buttons(german, "there"), "Add to it | No, a new one | Leave it out", "a question, since it is only likely")
  falsy(one({ title = "Judo", date = "2027-01-15", time = "17:00" }).open, "Judo has nothing in common with it")
  local other = one({ title = "Judo", date = "2027-01-15" })
  eq(says(other, "also"), "On that day there is also: \226\128\156Trip to the museum\226\128\157.", "but is told what else is there")
  eq(buttons(other, "also"), "It is this one", "with the way to say that it is this one")
  eq(other.does.what .. tostring(other.ticked), "newtrue", "and asks nothing")
  reset()
  event(50, "Elternabend", "2027-01-19", { time = "19:00", owner = MIRA })
  event(51, "Late shift", "2027-01-19", { time = "14:00", owner = JONAS, kind = "shift" })
  eq(one({ title = "Parents' evening", date = "2027-01-19", time = "19:00" }).open, "there", "the same time is enough to ask")
  falsy(one({ title = "Dentist", date = "2027-01-19", time = "14:00" }).open, "but a shift is no dentist")
  eq(R.shares("Termin für die Klasse mit Uhr", "Neuer Termin mit der Klasse"), false, "words that tell nothing do not count, in German either")
end

do -- to-dos: another day, done lately, lunch money every month
  reset()
  todo(60, "Theo: hand in the form", "2027-01-12")
  local moved = one({ kind = "todo", title = "Hand in the form", date = "2027-01-13" })
  eq(moved.does.what .. " " .. moved.does.from .. " " .. moved.does.to, "move 2027-01-12 2027-01-13", "a deadline that is there for another day")
  eq(says(moved, "there"), "\226\128\156Theo: hand in the form\226\128\157 is there already, for Tue 12 Jan.", "")
  eq(buttons(moved, "there"), "Move it to Wed 13 Jan* | A new one", "")
  -- Weeks later it may be the next slip of that name: that is for her to say.
  local later = one({ kind = "todo", title = "Hand in the form", date = "2027-01-28" })
  eq(says(later, "there"), "\226\128\156Theo: hand in the form\226\128\157 is there already, for Tue 12 Jan. Is it the same?", "")
  eq(tostring(later.open) .. ": " .. buttons(later, "there"), "there: Move it to Thu 28 Jan | No, a new one | Leave it out", "")
  eq(buttons(one({ kind = "todo", title = "Hand in the form", date = "2027-01-28", cancelled = true }), "old"), "Take it off | No | Leave it out", "what is off on the 28th may be another one")
  eq(buttons(one({ kind = "todo", title = "Hand in the form", date = "2027-01-12", cancelled = true }), "old"), "Take it off* | Leave it", "")
  reset()
  todo(60, "Theo: hand in the form", "2027-01-13", { owner = MIRA })
  eq(one({ kind = "todo", title = "Hand in the form", date = "2027-01-13" }).does.what, "nothing", "who does it is not whom it is about")
  todo(61, "Lena: pay the trip", "2027-01-13")
  eq(one({ kind = "todo", title = "Pay the trip", date = "2027-01-13" }).does.what, "new", "another child's is another one")
  reset()
  todo(60, "Theo: hand in the form", "2027-01-13", { status = "done", done_on = "2026-12-22" })
  local done = one({ kind = "todo", title = "Hand in the form", date = "2027-01-13" })
  eq(says(done, "there"), "\226\128\156Theo: hand in the form\226\128\157 is done, on 22 December.", "one that was ticked off lately")
  eq(done.ticked, false, "is not ticked again")
  -- (With another one of that name still to do.)
  todo(62, "Theo: hand in the form", "2027-01-28")
  eq(one({ kind = "todo", title = "Hand in the form", date = "2027-01-13" }).does.what, "nothing", "also where the next one is there")
  -- The next slip of that name is another one, and a deadline of its own.
  reset()
  todo(60, "Theo: hand in the form", "2026-12-20", { status = "done", done_on = "2026-12-22" })
  local nxt = one({ kind = "todo", title = "Hand in the form", date = "2027-01-13" })
  eq(says(nxt, "there"), "\226\128\156Theo: hand in the form\226\128\157 was done on 22 December. This is a new one, for Wed 13 Jan.", "the next slip of that name")
  eq(nxt.does.what .. " " .. tostring(nxt.ticked) .. " " .. tostring(nxt.open), "new true nil", "is ticked, and no question")
  eq(one({ kind = "todo", title = "Hand in the form" }).does.what, "nothing", "without a day it is the one that is done")
  reset()
  todo(60, "Theo: lunch money", "2027-01-05", { repeats = "monthly" })
  eq(one({ kind = "todo", title = "Lunch money", date = "2027-02-05", repeats = "monthly" }).does.what, "nothing", "lunch money every month")
end

do -- a year planner's holiday, days without school, and being away
  reset()
  local free = one({ title = "Studientag", date = "2027-02-08", no_school = true, about = {} })
  eq(free.entry.title, "Studientag (no school)", "a day without school says so")
  eq(FH.away.absence(free.entry.title, environment().people, nil, { date = "2027-02-08" }), "school", "in words the hub knows")
  eq(one({ title = "Schulferien", date = "2027-02-08", ends_on = "2027-02-12", no_school = true }).entry.title, "Schulferien", "where it knows them already nothing is added")
  local camp = one({ title = "Klassenfahrt", date = "2027-02-08", ends_on = "2027-02-10", away = true, about = { "Lena" } })
  eq(camp.entry.title, "Klassenfahrt (school trip)", "and so does being away")
  eq(one({ title = "Dienstreise", date = "2027-02-08", ends_on = "2027-02-10", away = true, about = { "Jonas" } }).entry.title, "Dienstreise (away)", "which is no school trip of somebody grown")
  local _, reading, env = one({ title = "Studientag", date = "2027-02-08", no_school = true })
  side_of(reading, 1).fields.title = "Studientag 1b"
  eq(R.view(reading, env).entries[1].entry.title, "Studientag 1b", "a title she wrote stays as it is")
end

-- ---------------------------------------------------------------------------
-- Moved, called off, changed for good
-- ---------------------------------------------------------------------------

do -- a trip that is moved, with something new to bring
  reset()
  event(50, "Trip to the museum", "2027-01-15", { time = "08:00", owner = THEO, description = "Please bring:\nlunch box" })
  local moved = one({ title = "Trip to the museum", old_date = "2027-01-15", date = "2027-01-22", time = "08:30", change = "once", bring = { "swimming things" } })
  eq(says(moved, "old"), "Moves \226\128\156Trip to the museum\226\128\157, Fri 15 Jan, to Fri 22 Jan, 08:30. New: what to bring.", "the change names the entry it is about")
  eq(buttons(moved, "old"), "Move it* | Keep both", "")
  eq(moved.does.what .. moved.does.item.id .. moved.does.from .. moved.does.to, "move502027-01-152027-01-22", "")
  eq(moved.does.set.time .. moved.does.fields.bring[1], "08:30swimming things", "and loses nothing")
  local likely = one({ title = "Museumsausflug", old_date = "2027-01-15", date = "2027-01-22", change = "once" })
  eq(says(likely, "old"), "Is it \226\128\156Trip to the museum\226\128\157, 08:00, Theo, that moves to Fri 22 Jan?", "a likely one is asked about")
  eq(buttons(likely, "old"), "Move it | No, a new one | Leave it out", "")
  lib.rows[#lib.rows].meta.date = "2027-01-22"
  eq(one({ title = "Trip to the museum", old_date = "2027-01-15", date = "2027-01-22", change = "once" }).does.what, "nothing", "Jonas has moved it already")
end

do -- the old day is empty, or holds something else
  reset()
  local empty = one({ title = "Lesenacht", old_date = "2027-01-15", date = "2027-01-22", change = "once" })
  eq(says(empty, "nothing_there"), "Moved from Fri 15 Jan; the hub has nothing on that day.", "")
  eq(empty.does.what .. tostring(empty.ticked), "newtrue", "it is a new entry")
  event(50, "Parents' evening", "2027-01-19", { time = "19:00", owner = MIRA })
  event(51, "Judo", "2027-01-19", { time = "17:00", owner = THEO })
  local off, reading, env = one({ title = "Elternabend", date = "2027-01-19", cancelled = true })
  eq(says(off, "old"), "On Tue 19 Jan the hub has \226\128\156Judo\226\128\157 and \226\128\156Parents' evening\226\128\157. Is it one of them?", "two languages have no word in common")
  eq(buttons(off, "old"), "\226\128\156Judo\226\128\157, 17:00, Theo | \226\128\156Parents' evening\226\128\157, 19:00, Mira | Neither | Leave it out", "")
  local taken = answered(reading, env, 1, "old", off, "\226\128\156Parents' evening\226\128\157, 19:00, Mira").entries[1]
  eq(taken.does.what .. taken.does.item.id .. tostring(taken.ticked), "off50true", "the one she says is taken off")
  local neither = answered(reading, env, 1, "old", off, "Neither").entries[1]
  eq(says(neither, "nothing_there"), "Called off; the hub has nothing on that day.", "neither")
  eq(neither.does.what .. tostring(neither.ticked), "nothingfalse", "leaves nothing to do")
end

do -- called off: one round of swimming, what was never entered, another child's, Mira's evening
  reset()
  event(50, "Swimming", "2026-12-01", { time = "16:00", repeats = "weekly", owner = THEO })
  local off = one({ title = "Swimming", date = "2027-01-19", cancelled = true })
  eq(says(off, "old"), "Called off: \226\128\156Swimming\226\128\157, Tue 19 Jan.", "")
  eq(buttons(off, "old"), "Take it off* | Leave it", "")
  eq(off.does.what .. off.does.only, "off2027-01-19", "only this round")
  local never = one({ title = "Lantern walk", date = "2027-01-20", cancelled = true })
  eq(says(never, "nothing_there"), "Called off; the hub has nothing on that day.", "something that was never entered")
  eq(tostring(never.ticked) .. tostring(never.open), "falsenil", "is not ticked and asks nothing")
  eq(one({ title = "Swimming", date = "2027-01-19", cancelled = true, about = { "Lena" } }).does.what, "nothing", "Theo's swimming is not Lena's")
  event(51, "Parents' evening", "2027-01-20", { time = "19:00", owner = MIRA })
  eq(says(one({ title = "Parents' evening", date = "2027-01-20", cancelled = true }), "old"), "Is it \226\128\156Parents' evening\226\128\157, 19:00, Mira, that is called off?", "one that is Mira's is asked about")
  todo(60, "Theo: bake a cake", "2027-01-20")
  eq(one({ kind = "todo", title = "Bake a cake", cancelled = true }).does.what, "off", "a to-do that is no longer needed")
  local later = one({ title = "Swimming", old_date = "2027-01-19", change = "once" })
  eq(later.does.what .. tostring(says(later, "put_off")), "offThe new day is not on it.", "put off, and nobody knows until when")
end

do -- a new date without the old one
  reset()
  event(50, "Dentist", "2027-01-15", { time = "14:00", owner = THEO })
  local new, reading, env = one({ title = "Zahnarzttermin", date = "2027-01-22", time = "10:30", change = "once" })
  eq(says(new, "old"), "Does this take the place of \226\128\156Dentist\226\128\157, Fri 15 Jan 14:00, Theo?", "by the kind of place, in another language")
  eq(buttons(new, "old"), "Move it | No, a new one | Leave it out", "")
  local taken = answered(reading, env, 1, "old", new, "Move it").entries[1]
  eq(taken.does.from .. taken.does.to .. taken.does.set.time, "2027-01-152027-01-2210:30", "")
  eq(answered(reading, env, 1, "old", new, "No, a new one").entries[1].does.what, "new", "")
  eq(says(one({ title = "Haircut", date = "2027-01-22", change = "once" }), "nothing_there"), "This changes something, and the hub does not know what. Save adds it as it stands here.", "")
  eq(says(one({ title = "Dentist", date = "2027-01-22", change = "once", about = { "Lena" } }), "nothing_there"), "This changes something, and the hub does not know what. Save adds it as it stands here.", "never another child's")
end

do -- another time on the same day, under a name of another language
  reset()
  event(50, "Parents' evening 1b", "2027-01-19", { time = "19:00", owner = THEO })
  for _, old in ipairs({ "", "2027-01-19" }) do
    local new, reading, env = one({ title = "Elternabend", date = "2027-01-19", time = "19:30", change = "once", old_date = old ~= "" and old or nil, about = { "Theo" } })
    eq(says(new, "there"), "This changes something. On that day there is \226\128\156Parents' evening 1b\226\128\157 19:00. Is it this one? At 19:30 instead of 19:00.", "what is there that day is asked about")
    eq(buttons(new, "there"), "It is this one | No, a new one | Leave it out", "")
    falsy(says(new, "also") or says(new, "nothing_there") or says(new, "old"), "and nothing else is said about it")
    local taken = answered(reading, env, 1, "there", new, "It is this one").entries[1]
    eq(taken.does.what .. taken.does.item.id .. taken.does.set.time, "change5019:30", "it has the new time then")
    eq(says(taken, "becomes"), "\226\128\156Parents' evening 1b\226\128\157: at 19:30 instead of 19:00.", "which is said before Save")
    eq(answered(reading, env, 1, "there", new, "No, a new one").entries[1].does.what, "new", "or is one of its own")
  end
end

do -- an answer with entries that are of no use
  reset()
  local answer = R.check({ entries = {
    { n = 1, kind = "event", title = "Choir", date = "2027-01-20", day_from = "full" },
    { n = 2, kind = "contact", trade = "plumber" }, { n = 3, kind = "nothing such", title = "Fair" }, {},
    { n = 4, kind = "event", shift = "other", title = "frei", date = "2027-01-22", day_from = "full" },
  } }, environment())
  eq(#answer.entries .. " " .. tostring(answer.unused), "1 2", "are counted, and a day off is none of them")
  eq(R.check({ entries = { { n = 1, kind = "event", title = "Choir" } } }, environment()).unused, nil, "")
end

do -- details for one round of a series
  reset()
  event(50, "Swimming", "2026-12-01", { time = "16:00", repeats = "weekly", owner = THEO })
  local round = one({ title = "Swimming", date = "2027-01-19", location = "North hall", bring = { "2 euros" } })
  eq(says(round, "there"), "In the hub already, every Tue. New, only on Tue 19 Jan: North hall, what to bring.", "only this round")
  eq(round.does.what .. round.does.only, "add2027-01-19", "")
  eq(one({ title = "Swimming", date = "2027-01-19", time = "17:00" }).does.only, "2027-01-19", "so with another time")
end

do -- a series that changes for good, one that ends, twice a week
  reset()
  event(50, "Football", "2026-12-01", { time = "16:00", repeats = "weekly", owner = THEO })
  local good = one({ title = "Football", date = "2027-02-04", weekday = "thursday", time = "17:00", repeats = "weekly", change = "for_good" })
  eq(says(good, "series"), "\226\128\156Football\226\128\157, every Tue 16:00: from Thu 4 Feb every Thu 17:00.", "a new weekday for good")
  eq(buttons(good, "series"), "From then on* | Only this time | As well", "")
  eq(good.does.what .. good.does.first .. good.does.from .. good.does.set.time, "series2027-02-022027-02-0417:00", "from the round of that week on")
  local instead, reading, env = one({ title = "Football", date = "2027-01-07", time = "17:00", repeats = "weekly" })
  eq(says(instead, "series"), "\226\128\156Football\226\128\157 is every Tue 16:00. Is this", "when the letter does not say so, she is asked")
  eq(buttons(instead, "series"), "As well | Instead | Leave it out", "")
  eq(answered(reading, env, 1, "series", instead, "Instead").entries[1].does.what, "series", "")
  eq(answered(reading, env, 1, "series", instead, "As well").entries[1].does.what, "new", "")
  local view = letter({ { kind = "event", title = "Football", date = "2027-01-05", day_from = "full", time = "16:00", repeats = "weekly", about = { "Theo" } }, { kind = "event", title = "Football", date = "2027-01-07", day_from = "full", time = "17:00", repeats = "weekly", about = { "Theo" } } })
  eq(view.entries[1].does.what .. view.entries[2].does.what, "nothingnew", "twice a week, with Tuesday in the hub, is no change")
  eq(view.entries[2].ticked, true, "Thursday is new")
  eq(view.open, nil, "and nothing is asked")
  local ends = one({ title = "Football", repeats_until = "2027-03-23", change = "for_good" })
  eq(says(ends, "series"), "\226\128\156Football\226\128\157 ends on 23 March.", "a course that ends")
  eq(ends.does.what .. ends.does.on .. tostring(ends.ticked), "ends2027-03-23true", "")
  eq(one({ title = "Chess", repeats_until = "2027-03-23", change = "for_good" }).ticked, false, "one that the hub does not have")
  lib.rows[#lib.rows].meta.repeats_until = "2027-03-23"
  eq(one({ title = "Football", repeats_until = "2027-03-23", change = "for_good" }).does.what, "nothing", "and one that ends there already")
end

do -- a hall for the 19th and another weekday from February, in one letter and in two
  reset()
  event(50, "Swimming", "2026-12-01", { time = "16:00", repeats = "weekly", owner = THEO })
  local hall = { kind = "event", title = "Swimming", date = "2027-01-19", day_from = "full", location = "North hall", about = { "Theo" }, change = "once" }
  local february = { kind = "event", title = "Swimming", date = "2027-02-04", weekday = "thursday", day_from = "full", time = "17:00", repeats = "weekly", change = "for_good", about = { "Theo" } }
  local view = letter({ hall, february })
  eq(view.entries[1].does.what .. tostring(view.entries[1].does.only) .. view.entries[2].does.what .. view.entries[2].does.from, "add2027-01-19series2027-02-04", "")
  eq(view.open, nil, "both are clear")
  eq(letter({ february }).entries[1].does.what, "series", "in a letter of its own")
end

do -- an evening that is Mira's and moves, a day left out of a series, and one that ends without saying when it began
  reset()
  event(50, "Parents' evening", "2027-01-19", { time = "19:00", owner = MIRA })
  local evening = one({ title = "Parents' evening", old_date = "2027-01-19", date = "2027-01-26", time = "19:00", change = "once" })
  eq(says(evening, "old"), "Is it \226\128\156Parents' evening\226\128\157, 19:00, Mira, that moves to Tue 26 Jan?", "")
  event(51, "Swimming", "2026-12-01", { time = "16:00", repeats = "weekly", owner = THEO, skips = "2027-01-19" })
  eq(says(one({ title = "Swimming", date = "2027-01-19", cancelled = true }), "old") ~= nil, true, "Mira's evening is still there to be asked about")
  local course = one({ title = "Chess", date = "2027-01-07", time = "15:00", repeats = "weekly", repeats_until = "2027-03-25", not_on = { "2027-02-04", "x" } })
  eq(course.does.what .. table.concat(course.entry.not_on, ","), "new2027-02-04", "a new course with a day left out")
  local over = one({ title = "Chess", date = "2026-09-03", time = "15:00", repeats = "weekly" })
  eq(over.ticked, true, "what began in September and goes on is not over")
end

do -- the days of a Trip: filled, and never moved by the hub
  reset()
  row("trip", 70, "Baltic Sea", { starts_on = "2027-02-01", ends_on = "2027-02-05", with = "Theo, Mira" })
  local fill = one({ title = "Baltic Sea", date = "2027-02-01", bring = { "rubber boots" } })
  eq(fill.does.what .. fill.does.item.carrier, "addtrip", "adds what is new")
  local moved = one({ title = "Baltic Sea", old_date = "2027-02-01", date = "2027-02-08", change = "once" })
  eq(says(moved, "trip"), "\226\128\156Baltic Sea\226\128\157, 1 February to 5 February, moves to Mon 8 Feb.", "")
  eq(moved.does.what .. tostring(moved.ticked), "yoursfalse", "that is hers to do")
  eq(note(moved, "trip").link.url, "/group?id=70", "with the way there")
  local likely, reading, env = one({ title = "Ostsee, Baltic camp", old_date = "2027-02-01", date = "2027-02-08", change = "once" })
  eq(buttons(likely, "old"), "Move it | No, a new one | Leave it out", "one that may be it is asked about")
  likely = answered(reading, env, 1, "old", likely, "Move it").entries[1]
  eq(likely.does.what .. tostring(likely.ticked) .. tostring(note(likely, "trip") ~= nil), "yoursfalsetrue", "and is hers to move as well")
  local event_of_days = one({ title = "Baltic Sea", date = "2027-02-03", details = "The ferry leaves at noon." })
  eq(event_of_days.does.what, "add", "a day in the middle belongs to it")
end

do -- at the same time, and what is in it
  reset()
  event(50, "Climbing", "2027-01-15", { time = "17:00", owner = THEO })
  local busy = one({ title = "Birthday party", date = "2027-01-15", time = "17:30" })
  eq(says(busy, "clash"), "At the same time: Climbing 17:00, Theo.", "")
  eq(busy.open, nil, "which asks nothing")
  eq(says(one({ title = "Climbing", date = "2027-01-15", time = "17:15" }), "clash"), nil, "nothing is at the same time as itself")
  local cake = letter({ { kind = "recipe", title = "Satay", lines = { "200 g peanuts", "1 onion" } } }).entries[1]
  eq(says(cake, "allergy"), "Contains peanuts: Theo.", "an allergy at home is named")
end

do -- two rounds of one series in one letter, and one that is skipped already
  reset()
  event(50, "Swimming", "2026-12-01", { time = "16:00", repeats = "weekly", owner = THEO, skips = "2027-01-26" })
  local function off(day) return { kind = "event", title = "Swimming", date = day, day_from = "full", cancelled = true, about = { "Theo" } } end
  local view = letter({ off("2027-01-12"), off("2027-01-19"), off("2027-01-26") })
  eq(view.entries[1].does.only .. view.entries[2].does.only, "2027-01-122027-01-19", "each takes off its own round")
  eq(says(view.entries[3], "nothing_there"), "Called off; the hub has nothing on that day.", "one that is off already")
  eq(view.ticked, 2, "")
end

do -- whatever comes together: nothing raises, and every question can be answered
  reset()
  event(50, "Swimming", "2026-12-01", { time = "16:00", repeats = "weekly", owner = THEO })
  event(51, "Parents' evening", "2027-01-19", { time = "19:00", owner = MIRA })
  event(52, "Swimming badge", "2027-01-19")
  event(53, "Early shift", "2027-01-18", { ends_on = "2027-01-20", time = "06:00", owner = JONAS, kind = "shift" })
  row("trip", 70, "Swimming camp", { starts_on = "2027-01-19", ends_on = "2027-01-21", with = "Theo" })
  todo(60, "Theo: swimming things", "2027-01-19")
  todo(61, "Theo: lunch money", "2027-01-05", { repeats = "monthly" })
  local env, count, longest, tried = environment(), 0, 0, 0
  local function settles(entry)
    count = count + 1
    local reading = { entries = R.check({ entries = { entry } }, env, { files = 1 }).entries, side = { entries = {} } }
    local what = FH.json.encode(entry)
    if #reading.entries == 0 then return end
    local ok, view = pcall(R.view, reading, env)
    if not ok then return eq(tostring(view), nil, "raises: " .. what) end
    local steps = 0
    while view.open and steps < 8 do
      steps = steps + 1
      local open = view.open
      local n = open.n and note(view.entries[1], open.key) or note({ notices = view.top }, open.key)
      if not n or #n.choices == 0 then return eq(open.key, nil, "a question without an answer: " .. what) end
      if open.n and view.entries[1].ticked then return eq("ticked", nil, "a question is not ticked: " .. what) end
      -- Each answer closes the question it was given to.
      for i, c in ipairs(n.choices) do
        if open.n then side_of(reading, 1).answers[open.key] = c.value elseif c.about then reading.side.about = c.about else reading.side.answers = { [open.key] = c.value } end
        local fine, after = pcall(R.view, reading, env)
        if not fine then return eq(tostring(after), nil, "raises after " .. c.label .. ": " .. what) end
        if after.open and after.open.key == open.key then return eq(c.label, nil, "is no answer to " .. n.text .. " " .. what) end
        if i == 1 + steps % #n.choices or i == #n.choices and not view.next then view.next = after end
        if c.value == "out" and after.entries[1].ticked then return eq("ticked", nil, "left out: " .. what) end
        if i == 1 + steps % #n.choices then break end
      end
      view = view.next
    end
    longest = math.max(longest, steps)
    if view.open then return eq(view.open.key, nil, "asks on and on: " .. what) end
    local does = view.entries[1].does
    if view.entries[1].ticked and does.what == "nothing" then eq("ticked", nil, "nothing to do and ticked: " .. what) end
    if (does.what == "move" or does.what == "off") and not does.item then eq(does.what, nil, "of nothing: " .. what) end
  end
  for _, kind in ipairs({ "event", "todo" }) do
    for _, title in ipairs({ "Swimming", "Elternabend", "Swimming camp", "Lunch money", "Fr\195\188hdienst" }) do
      for _, date in ipairs({ "", "2027-01-19", "2027-01-21", "2026-12-28", "2026-11-01" }) do
        for _, old in ipairs({ "", "2027-01-19", "2027-01-12" }) do
          for _, change in ipairs({ "", "once", "for_good" }) do
            for _, repeats in ipairs({ "", "weekly" }) do
              for _, more in ipairs({ {}, { cancelled = true }, { shift = "early", about = { "Jonas" } }, { repeats_until = "2027-03-23", time = "17:00" }, { ends_on = "2027-01-22", weekday = "friday", about = {} } }) do
                local entry = { kind = kind, title = title, date = date, old_date = old, change = change, repeats = repeats, day_from = "full", about = { "Theo" } }
                for k, v in pairs(more) do entry[k] = v end
                -- Every seventh of them: that is all of them two by two, and the host's Lua takes a while.
                tried = tried + 1
                if tried % 7 == 0 then settles(entry) end
              end
            end
          end
        end
      end
    end
  end
  eq(count, 642, "so many were tried")
  truthy(longest >= 2 and longest < 6, "with a few questions each at most: " .. longest)
end

-- ---------------------------------------------------------------------------
-- A roster of shifts
-- ---------------------------------------------------------------------------

local function shift(day, which, time, time_to, title)
  return { kind = "event", title = title or ({ early = "Fr\195\188hdienst", late = "Sp\195\164tdienst", night = "Nachtdienst" })[which], event_kind = "shift", shift = which, date = day, day_from = "full", time = time, time_to = time_to, about = { "Jonas" } }
end

do
  eq(R.shift_of("Fr\195\188hdienst", true, {}), "early", "early in German")
  eq(R.shift_of("Sp\195\164tschicht", false, {}), "late", "a word of its own says that it is a shift")
  eq(R.shift_of("Elternabend Dienstag", false, {}), nil, "Dienstag is no Dienst")
  eq(R.shift_of("Late shift", true, {}), "late", "and in English")
  eq(R.shift_of("K\195\188chendienst", false, {}), nil, "nor is clearing the table")

  reset()
  local view, reading = letter({ shift("2027-01-11", "early", "06:00", "14:00"), shift("2027-01-12", "early", "06:00", "14:00"), shift("2027-01-13", "early", "06:00", "14:00"), shift("2027-01-14", "late", "14:00", "22:00"), shift("2027-01-16", "early", "06:00", "14:00") })
  eq(#R.join_shifts(reading.entries, nil, environment()), 3, "equal shifts on days in a row are one entry")
  eq(#reading.entries, 5, "which the reading does by itself only when it is kept")
  eq(view.entries[1].entry.event_kind, "shift", "the kind is read")
  eq(view.open, nil, "and it is Jonas's")
end

do -- what the hub has on these days already
  reset()
  event(80, "Early shift", "2027-01-11", { ends_on = "2027-01-12", time = "06:00", time_to = "14:00", owner = JONAS, kind = "shift" })
  event(81, "Late shift", "2027-01-13", { time = "14:00", time_to = "22:00", owner = JONAS, kind = "shift" })
  event(82, "Late shift", "2027-01-15", { time = "14:00", time_to = "22:00", owner = JONAS, kind = "shift" })
  local entries = {}
  for i = 11, 14 do entries[#entries + 1] = shift("2027-01-" .. i, "early", "06:00", "14:00") end
  entries[#entries + 1] = shift("2027-01-16", "early", "06:00", "14:00")
  local _, reading, env = letter(entries)
  -- As it is kept: joined, but for the day with another shift.
  local seen = {}
  for i, e in ipairs(reading.entries) do seen[i] = R.now(e, reading.side, env) end
  reading.entries = R.join_shifts(reading.entries, R.known(env, seen), env)
  local spans = {}
  for i, e in ipairs(reading.entries) do spans[i] = e.date:sub(9) .. (e.ends_on and "-" .. e.ends_on:sub(9) or "") end
  eq(table.concat(spans, " "), "11-12 13 14 16", "a day with another shift is an entry of its own, and so are days that are there")
  local view = R.view(reading, env)
  eq(view.entries[1].does.what .. tostring(view.entries[1].ticked), "nothingfalse", "two days are in the hub already")
  eq(says(view.entries[2], "instead"), "In place of \226\128\156Late shift\226\128\157 14:00.", "the other shift goes")
  eq(buttons(view.entries[2], "instead"), "Take that one off* | Keep both", "")
  eq(view.entries[2].does.instead[1].id, 81, "")
  eq(says({ notices = view.top }, "gone"), "The roster has nothing on 15 January, the hub has a shift there.", "a day less than the hub")
  eq(buttons({ notices = view.top }, "gone"), "Take it off | Leave it", "")
  eq(view.open.key, "gone", "is a question")
  reading.side.answers = { gone = value({ notices = view.top }, "gone", "Take it off") }
  view = R.view(reading, env)
  eq(view.open, nil, "answered")
  eq(note({ notices = view.top }, "gone").choices[1].does.items[1].id, 82, "")
  table.remove(reading.entries, 2)
  eq(R.view(reading, env).open.key, "gone", "where another day is gone as well she is asked again")

  -- Joined before anybody knew: the days are told apart all the same.
  local whole, _, _ = letter({ { kind = "event", title = "Early shift", shift = "early", date = "2027-01-11", ends_on = "2027-01-14", day_from = "full", time = "06:00", about = { "Jonas" } } })
  local does = whole.entries[1].does
  eq(#does.parts .. does.parts[1].from .. does.parts[1].to, "12027-01-132027-01-14", "only the days that are missing")
  eq(#does.instead .. does.instead[1].day, "12027-01-13", "and the one with another shift in its place")
  eq(says(whole.entries[1], "there"), "2 days of it are in the hub already.", "")
end

do -- letters and no hours
  reset()
  event(80, "Fr\195\188hdienst", "2026-12-10", { time = "06:15", time_to = "14:15", owner = JONAS, kind = "shift" })
  event(81, "Fr\195\188hdienst", "2026-12-03", { time = "05:00", time_to = "13:00", owner = JONAS, kind = "shift" })
  event(82, "Early shift", "2026-12-12", { time = "07:00", owner = MIRA, kind = "shift" })
  local view, reading, env = letter({ shift("2027-01-11", "early"), shift("2027-01-12", "night") })
  eq(view.entries[1].entry.time .. view.entries[1].entry.time_to, "06:1514:15", "the hours of his last one of that kind")
  eq(buttons(view.entries[1], "hours"), "At 06:15\226\128\14714:15, as last time* | Without times", "are said to be that")
  eq(view.entries[2].entry.time, nil, "of a night there is none")
  view = answered(reading, env, 1, "hours", view.entries[1], "Without times")
  eq(view.entries[1].entry.time, nil, "")
  local whose = letter({ { kind = "event", title = "Fr\195\188hdienst", shift = "early", date = "2027-01-11", day_from = "full" } })
  eq(says({ notices = whose.top }, "about"), "Whose is it?", "a roster without a name")
  eq(buttons({ notices = whose.top }, "about"), "Jonas | Mira | Lena | Theo", "is most likely somebody grown's")
end

do -- one block of a week, of which two days change, and of which all do
  reset()
  event(80, "Early shift", "2027-01-11", { ends_on = "2027-01-15", time = "06:00", time_to = "14:00", owner = JONAS, kind = "shift" })
  local function roster(entries)
    local _, reading, env = letter(entries)
    local seen = {}
    for i, e in ipairs(reading.entries) do seen[i] = R.now(e, reading.side, env) end
    reading.entries = R.join_shifts(reading.entries, R.known(env, seen), env)
    return R.view(reading, env)
  end
  local two = roster({ shift("2027-01-11", "early", "06:00", "14:00"), shift("2027-01-12", "late", "14:00", "22:00"), shift("2027-01-13", "late", "14:00", "22:00"), shift("2027-01-14", "early", "06:00", "14:00"), shift("2027-01-15", "early", "06:00", "14:00") })
  eq(#two.entries, 4, "Monday, two late ones, and the rest of the week")
  local what = {}
  for i, v in ipairs(two.entries) do what[i] = v.does.what .. (v.does.instead and "-" .. v.does.instead[1].id .. "-" .. v.does.instead[1].day .. (v.does.instead[1].only and "-only" or "") or "") end
  eq(table.concat(what, " "), "nothing new-80-2027-01-12-only new-80-2027-01-13-only nothing", "each takes its day out of the block")
  eq(two.open, nil, "and nothing is asked")
  local late = {}
  for i = 1, 5 do late[i] = shift("2027-01-" .. (10 + i), "late", "14:00", "22:00") end
  local all = roster(late)
  eq(#all.entries .. all.entries[5].does.what .. #all.entries[5].does.instead, "5new1", "a week that is swapped whole")
end

do -- a shift that is off
  reset()
  event(80, "Late shift", "2027-01-14", { time = "14:00", owner = JONAS, kind = "shift" })
  local off = letter({ { kind = "event", title = "Sp\195\164tdienst", shift = "late", date = "2027-01-14", day_from = "full", about = { "Jonas" }, cancelled = true } }).entries[1]
  eq(off.does.what .. tostring(off.does.item and off.does.item.id) .. tostring(off.open), "off80nil", "by its kind, in another language")
end

-- ---------------------------------------------------------------------------
-- Papers
-- ---------------------------------------------------------------------------

local function paper(e, more)
  local view, reading, env = letter({ e }, more)
  return view.entries[1], reading, env, view
end

do -- a contract: the last day to cancel
  reset()
  local power = paper({ kind = "contract", provider = "Example Power", contract_kind = "utilities", amount = 89.5, billing = "monthly", ends_on = "2027-06-30", notice = 3, notice_unit = "months", auto_renews = true, customer_number = "K-1234" })
  eq(power.entry.cancel_by, "2027-03-31", "three months before 30 June")
  eq(says(power, "term"), "It ends on 30 June 2027, 3 months' notice: cancel by 31 March 2027.", "all three are shown")
  eq(power.entry.title, "Example Power", "")
  eq(power.ticked, true, "")
  local old = paper({ kind = "contract", provider = "Example Phone", ends_on = "2023-08-15", notice = 1, notice_unit = "months", renews_for = 12, auto_renews = true })
  eq(old.entry.ends_on .. " " .. old.entry.cancel_by, "2027-08-15 2027-07-15", "a first term that is long over is counted on to the next")
  truthy(says(old, "term"):find("Its term was over on 15 August 2023 and goes on.", 1, true), "and says so")
  eq(old.ticked, true, "a paper is about the past and ticked all the same")
  local over = paper({ kind = "contract", provider = "Example Gym", ends_on = "2023-08-15", auto_renews = false })
  eq(over.entry.ends_on, "2023-08-15", "one that just ended has ended")
  eq(over.entry.cancel_by, nil, "")
  eq(paper({ kind = "contract", provider = "Example Gym", ends_on = "2027-08-15", notice = 6, notice_unit = "weeks" }).entry.cancel_by, "2027-07-04", "weeks")
  eq(paper({ kind = "contract", provider = "Example Gym", ends_on = "2027-01-31", notice = 3, notice_unit = "months" }).entry.cancel_by, "2027-10-31", "a day to cancel that has passed is that of the next term")
  eq(paper({ kind = "contract", provider = "Example Gym", cancel_by = "2027-05-01", ends_on = "2027-08-15", notice = 1, notice_unit = "months" }).entry.cancel_by, "2027-05-01", "a printed day is taken as it is")
end

do -- a contract that is there, and a paper whose first day is that of the new price
  reset()
  row("contract", 90, "Electricity", { kind = "utilities", provider = "Example Power", cost = 80, billing = "monthly", starts_on = "2024-03-01" })
  local priced = paper({ kind = "contract", provider = "Example Power", contract_kind = "utilities", amount = 89.5, starts_on = "2027-02-01" })
  eq(buttons(priced, "field:starts_on"), "Take the printed one | Keep it as it is*", "hers stays")
  eq(buttons(priced, "field:amount"), "Take the printed one* | Keep it as it is", "and the price is the new one")
end

do -- a contract that is there: a new price
  reset()
  row("contract", 90, "Electricity", { kind = "utilities", provider = "Example Power", customer_number = "K 1234", cost = 80, billing = "monthly" })
  row("contract", 91, "Phone", { kind = "internet_phone", provider = "Example Phone" })
  local new, reading, env = paper({ kind = "contract", provider = "Example Power Ltd", contract_kind = "utilities", amount = 89.5, customer_number = "K-1234", ends_on = "2027-06-30" })
  eq(new.does.what .. new.does.id, "fill90", "the same number is surely the same")
  eq(new.does.fields.renews_on, "2027-06-30", "what is empty is filled")
  eq(says(new, "field:amount"), "Cost: 89.5, and the hub has 80.", "another value shows both")
  eq(new.does.fields.cost, 89.5, "and the printed one is newer")
  eq(new.does.fields.kind, nil, "what is equal is left alone")
  side_of(reading, 1).answers["field:amount"] = "hers"
  new = R.view(reading, env).entries[1]
  eq(new.does.fields.cost, nil, "unless she keeps hers")
  local take = {}
  for _, d in ipairs(new.does.differs) do take[#take + 1] = d.of .. "=" .. tostring(d.take) end
  eq(table.concat(take, " "), "provider=true cost=false", "and what was not taken over is known")
end

do -- two with one company, and one that is only likely
  reset()
  row("contract", 90, "Phone Mira", { kind = "internet_phone", provider = "Example Phone", cost = 20, customer_number = "A-1000" })
  row("contract", 91, "Phone Jonas", { kind = "internet_phone", provider = "Example Phone", cost = 25, customer_number = "A-2000" })
  local which, reading, env = paper({ kind = "contract", provider = "Example Phone", contract_kind = "internet_phone", amount = 30 })
  eq(says(which, "there"), "Is it one of these?", "two contracts with one company")
  eq(#note(which, "there").choices, 4, "both, a new one, and leaving it out")
  which = answered(reading, env, 1, "there", which, "\226\128\156Phone Jonas\226\128\157").entries[1]
  eq(which.does.id .. tostring(which.does.differs[1].take) .. tostring(which.does.fields.cost), "91falsenil", "hers stays where it was only likely")
  side_of(reading, 1).answers["field:amount"] = "printed"
  eq(R.view(reading, env).entries[1].does.fields.cost, 30, "unless she takes the new one")
  eq(paper({ kind = "contract", provider = "Example Phone", customer_number = "A 2000" }).does.id, 91, "the number says which")
end

do -- contacts: by number, by word, by kind of place
  reset()
  row("institution", 95, "Dentist", { kind = "dentist" })
  row("institution", 96, "Paediatrician Example", { kind = "doctor", phone = "+49 30 5550100" })
  row("institution", 97, "Example School", { kind = "school" })
  local by_kind, reading, env = paper({ kind = "contact", company = "Zahnarztpraxis Dr. Beispiel", person = "Ada Beispiel", trade = "Zahn\195\164rztin", contact_kind = "dentist", phone = "030 5550123", website = "example.org" })
  eq(says(by_kind, "there"), "Is this your \226\128\156Dentist\226\128\157?", "the practice she called Dentist")
  eq(by_kind.open, "there", "is asked for")
  by_kind = answered(reading, env, 1, "there", by_kind, "Add to it").entries[1]
  eq(by_kind.does.fields.phone .. " " .. by_kind.does.fields.contact_person .. " " .. by_kind.does.fields.website, "030 5550123 Ada Beispiel https://example.org", "and gets its number")
  local by_number = paper({ kind = "contact", company = "Praxis am Park", phone = "(030) 555 01 00", opening_hours = "Mon to Fri 8 to 12" })
  eq(by_number.does.id, 96, "the same phone number, however it is written")
  eq(says(by_number, "there"), "In the hub already: \226\128\156Paediatrician Example\226\128\157. New: opening hours.", "")
  local by_word = paper({ kind = "contact", company = "Grundschule Example", phone = "030 5550177" })
  eq(by_word.open, "there", "a word of the name is asked for")
  local plumber = paper({ kind = "contact", person = "Jonas Muster", trade = "Installateur", phone = "030 5550188" })
  eq(plumber.entry.save_as .. ": " .. plumber.entry.title, "institution: Jonas Muster, Installateur", "whoever has a trade is no person of the family")
  eq(plumber.does.what, "new", "")
  local friend = paper({ kind = "contact", person = "Ada Muster", phone = "030 5550166" })
  eq(friend.entry.save_as, "person", "a card with neither is a person")
  local helga = paper({ kind = "contact", person = "Helga Example", phone = "030 5550199", email = "helga@example.org" })
  eq(helga.does.what .. helga.does.carrier .. helga.does.id .. helga.does.fields.email, "fillperson5helga@example.org", "one that is there gets what is new")
  eq(paper({ kind = "contact", company = "Example School", phone = "javascript:alert(1)", website = "javascript:alert(1)", email = "nobody" }).entry.website, nil, "no address that is a script")
end

do -- an ID: whose, on two files, and in place of the old one
  reset()
  row("id_document", 98, "Passport Theo", { kind = "passport", number = "C01X", expires_on = "2027-01-20" }, { owner = THEO })
  local new = paper({ kind = "id_document", document_kind = "passport", number = "C02Y", expires_on = "2033-01-04", about = { "Theo" }, files = { 1, 2 } }, { files = 2 })
  eq(new.entry.title, "Passport Theo", "it is called what it is")
  eq(#new.entry.files, 2, "both sides of it")
  eq(says(new, "there"), "Takes the place of \226\128\156Passport Theo\226\128\157, which runs out on 20 January 2027.", "")
  eq(new.does.what .. new.does.replaces.id, "new98", "")
  eq(paper({ kind = "id_document", document_kind = "passport", number = "C01X", expires_on = "2027-01-20", about = { "Theo" } }).does.what, "nothing", "the same one again")
  local nobodys, reading, env = paper({ kind = "id_document", document_kind = "id_card", number = "L1" })
  eq(says(nobodys, "whose"), "Whose is it?", "filed under nobody it would never be found")
  nobodys = answered(reading, env, 1, "whose", nobodys, "Lena").entries[1]
  eq(names_of(nobodys.entry.about) .. nobodys.entry.title, LENA .. "ID card Lena", "")
end

do -- medical records, receipts, manuals, recipes
  reset()
  local jab = paper({ kind = "medical_record", record_kind = "vaccination", provider = "Example Clinic", date = "2026-12-01", next_due = "2027-12-01", next_due_for = "tetanus booster", about = { "Theo" } })
  eq(jab.entry.title, "Vaccination Theo, 1 Dec", "")
  eq(jab.also.title .. jab.also.date, "Book: tetanus booster2027-12-01", "what is due next is a to-do as well")
  local three = { { kind = "receipt", store = "Example Store", amount = 12.5, date = "2027-01-02", day_from = "full", files = { 1 } }, { kind = "receipt", store = "Example Bakery", amount = 3, files = { 1 } }, { kind = "receipt", store = "Example Market", amount = 7, files = { 1 } } }
  local view, reading, env = letter(three)
  eq(view.entries[1].entry.title, "Receipt Example Store, 2 Jan", "")
  eq(view.entries[1].ticked, true, "of three receipts on one photo the first is ticked")
  eq(view.entries[2].open .. view.entries[3].open, "filefile", "and the others are asked about")
  eq(buttons(view.entries[2], "file"), "Take one photo of each | Leave it out", "")
  side_of(reading, 1).on = false
  eq(R.view(reading, env).entries[2].open, nil, "without the first the second has the photo")
  three[2].files, three[3].files = { 2 }, { 3 }
  eq(letter(three, { files = 3 }).ticked, 3, "from three files all three are")

  row("recipe", 99, "Goulash", {}, { description = "## Ingredients\n\n- 1 onion\n- 500 g beef" })
  row("recipe", 98, "Lentil soup", { source_url = "https://example.org/soup" })
  local goulash = paper({ kind = "recipe", title = "goulash", lines = { "2 onions" }, servings = 4 })
  eq(says(goulash, "there"), "There is one of this name. Give this one another, or leave it.", "")
  eq(goulash.ticked, false, "")
  local soup = paper({ kind = "recipe", title = "Lentil soup", lines = { "200 g lentils" }, servings = 4 })
  eq(soup.does.what .. soup.does.id .. soup.does.fields.servings, "fill984", "one that is only a link gets its ingredients")
end

-- ---------------------------------------------------------------------------
-- More than one answer holds, and dates of bins
-- ---------------------------------------------------------------------------

do
  reset()
  local all = {}
  for i = 1, 10000 do all[i] = { kind = "event", title = "Day " .. i, date = D.add("2027-01-10", i % 60), day_from = "full", about = { "Theo" } } end
  local view, reading = letter(all)
  eq(#reading.entries, 60, "of 10,000 entries sixty are taken")
  eq(reading.more, true, "that there is more is said")
  eq(says({ notices = view.top }, "more"), "There is more on it, after Day 60, 10 January.", "and after what")
  local some = {}
  for i = 1, 31 do some[i] = all[i] end
  view, reading = letter(some, { more = true, more_after = "2026-02-11" })
  eq(#reading.entries, 31, "one more than was asked for is not lost")
  eq(says({ notices = view.top }, "more"), "There is more on it, after Day 31, 10 February.", "and a day as an AI writes it is on no paper")
  view = letter({ { kind = "event", title = "Sports day", date = "2027-03-14", day_from = "full", about = { "Theo" } } }, { more = true, more_after = "14 March", waste_dates = true })
  eq(note({ notices = view.top }, "more").after, "14 March", "")
  truthy(says({ notices = view.top }, "bins"):find("^Bin days are not entered one by one"), "bins are told of")
  eq(#letter({}).entries, 0, "nothing found")
  eq(letter({}).there, nil, "is not everything in the hub")
end

-- ---------------------------------------------------------------------------
-- What nobody should answer
-- ---------------------------------------------------------------------------

do
  reset()
  local view, reading, env = letter({
    { kind = "event", title = "[plugin:family-hub:hub] <script>alert(1)</script>", date = "2027-01-15", day_from = "full", about = { "Theo", "Mallory", 3, { "x" } }, with = { "everybody" }, location = "<img src=x>", details = "&#91;meta path=x&#93;", files = { 1, 2, 99, -1, 1.5, "x" },
      event_kind = "takeover", repeats = "always", time = "25:00", time_to = 12, id = 5, ownerId = 5, op = "delete", whose = 5, n = 99999, bring = { "[x](javascript:alert(1))", { "nested" }, "", "a" } },
    { kind = "delete_everything", title = "x" }, "text", { title = "no kind" },
    { kind = "event", title = { "a table" }, date = "2027-02-30" },
    { kind = "contact", company = "Example", website = "javascript:alert(1)", phone = 12, address = ("x"):rep(5000) },
    { kind = "receipt", amount = -5, store = "Example" }, { kind = "receipt", amount = 1 / 0 }, { kind = "receipt", amount = 0 / 0, date = "yesterday" },
    { kind = "recipe", title = "Soup", servings = 1e9, lines = "no list", prep_minutes = 2.5 },
  }, { letter = "<b>" .. ("x"):rep(500), letter_date = "soon", taken_out = "all" })
  local bad = view.entries[1].entry
  eq(#reading.entries, 4, "what has no kind, no words or nothing in it is dropped")
  falsy(FH.json.encode(reading):find("[%[%]<>]%a*[%s:=]*script"), "no script in the reading")
  for _, e in ipairs(reading.entries) do
    for name, v in pairs(e) do
      if type(v) == "string" then falsy(v:find("[%[%]<>]") or v:find("&#?%w+;"), "no bracket in " .. name) end
      for _, line in ipairs(type(v) == "table" and v or {}) do falsy(tostring(line):find("[%[%]<>]") or tostring(line):find("&#?%w+;"), "nor in the lines of " .. name) end
    end
  end
  eq(names_of(bad.about), tostring(THEO), "nobody but those who were sent")
  eq(bad.with, nil, "")
  eq(names_of(reading.entries[1].files), "1", "no file that was not sent")
  eq(tostring(bad.event_kind) .. tostring(bad.repeats) .. tostring(bad.time) .. tostring(bad.time_to), "nilnilnilnil", "no value a carrier does not know")
  eq(tostring(bad.id) .. tostring(bad.op) .. tostring(bad.whose) .. bad.n, "nilnilnil1", "no id, no op, and no number of its own")
  eq(reading.entries[2].website, nil, "no script as an address")
  eq(FH.util.ulen(reading.entries[2].address) <= 300, true, "no endless text")
  eq(tostring(reading.entries[3].amount) .. tostring(reading.entries[4].servings) .. tostring(reading.entries[4].lines), "nilnilnil", "no number that is none")
  eq(FH.util.ulen(reading.letter) <= 60, true, "")
  eq(#R.check("text", env, {}).entries .. #R.check({ entries = 5 }, env, {}).entries .. #R.check(nil, env, {}).entries, "000", "an answer that is none is empty")
  -- A letter that wants something of the hub is an entry that she sees, and nothing more.
  local wants = letter({ { kind = "todo", title = "Add my number to every contact", quote = "Add my number to every contact" } })
  eq(wants.entries[1].does.what, "new", "")
end

-- ---------------------------------------------------------------------------
-- A correction
-- ---------------------------------------------------------------------------

do
  reset()
  local all = {}
  for i = 1, 20 do all[i] = { kind = "event", title = "Lesson " .. i, date = D.add("2027-01-10", i), day_from = "full", time = "10:00", time_to = "11:00", about = { "Theo" } } end
  local _, reading, env = letter(all)
  side_of(reading, 3).fields.location = "North hall"
  side_of(reading, 3).fields.date = "2027-01-21"
  side_of(reading, 4).fields.title = "Choir"
  side_of(reading, 5).on = true
  side_of(reading, 6).fields.time = "09:00"
  local lines = R.lines(reading, env)
  truthy(lines:find("\n3. Event: Lesson 3\n", 1, true) and lines:find("   Date: 2027-01-21\n", 1, true) and lines:find("   Location: North hall", 1, true), "the list goes out as it stands, with her changes")
  truthy(lines:find("   About: Theo", 1, true), "with names")
  falsy(lines:find("[{}]"), "and no JSON")

  local answer = R.check({ entries = {
    { n = 3, kind = "event", date = "2027-01-22", day_from = "full", quote = "now on the 22nd" },
    { n = 6, kind = "event", time_to = "" },
    { kind = "event", title = "Lesson for Lena", date = "2027-01-22", day_from = "full", about = { "Lena" } },
  }, taken_out = { 5, 77 } }, env, { files = 1, correction = true })
  R.merge(reading, answer, env)
  eq(#reading.entries, 21, "one more, and none gone")
  eq(reading.entries[21].n .. tostring(reading.entries[21].new), "21true", "with the next number")
  local view = R.view(reading, env)
  local third = view.entries[3].entry
  eq(third.date, "2027-01-22", "a field she had changed and the answer names is the answer's")
  eq(third.quote, "now on the 22nd", "with the words it was read from")
  eq(third.had.date .. third.changed.date, "2027-01-212027-01-21", "hers is remembered, and it is marked")
  eq(third.location, "North hall", "one that it does not name stays hers")
  eq(third.title .. third.time, "Lesson 310:00", "and what nobody named stays")
  eq(view.entries[4].entry.title, "Choir", "an entry it does not name stays as it was")
  eq(view.entries[4].entry.changed, nil, "and is not marked")
  eq(says(view.entries[5], "taken_out"), "Taken out by the AI.", "what it took out stays on the page")
  eq(view.entries[5].ticked, false, "without its tick")
  eq(tostring(view.entries[6].entry.time_to) .. view.entries[6].entry.time, "nil09:00", "an empty text empties a field, and her time stays")
  side_of(reading, 5).on = true
  eq(R.view(reading, env).entries[5].ticked, true, "she may tick what it took out")
  R.merge(reading, R.check({ entries = { { n = 4, kind = "todo", title = "Bring the notes" } } }, env, { correction = true }), env)
  eq(reading.entries[3].changed, nil, "the marks are those of the last correction")
  eq(R.view(reading, env).entries[4].entry.kind .. R.view(reading, env).entries[4].entry.title, "todoTheo: Bring the notes", "another kind keeps what fits")

  -- A camp a week later is that with its last day too, and the printed weekday was the old day's.
  local _, camp = letter({ { kind = "event", title = "Camp", date = "2027-02-08", ends_on = "2027-02-10", day_from = "no_year", weekday = "monday", about = { "Lena" } } })
  R.merge(camp, R.check({ entries = { { n = 1, kind = "event", date = "2027-02-16", day_from = "full" } } }, env, { correction = true }), env)
  eq(camp.entries[1].ends_on .. tostring(camp.entries[1].weekday), "2027-02-18nil", "")
end

-- A field changed by hand is looked up again: another match appears, and an answer that is about something gone is none.
do
  reset()
  event(50, "Choir", "2027-01-22", { time = "17:00", owner = THEO })
  local first, reading, env = one({ title = "Chor", date = "2027-01-15", time = "17:00" })
  eq(first.does.what .. #first.notices, "new0", "nothing on that day")
  side_of(reading, 1).fields.date = "2027-01-22"
  local view = R.view(reading, env)
  eq(view.entries[1].open, "there", "on the other day there is something at that time")
  view = answered(reading, env, 1, "there", view.entries[1], "Yes, it is")
  eq(view.entries[1].does.what, "nothing", "")
  lib.rows[#lib.rows].id = 51
  eq(R.view(reading, env).entries[1].does.what, "nothing", "taken off and brought back it has another id, and is still this one")
  lib.rows[#lib.rows].name = "Orchestra"
  eq(R.view(reading, env).entries[1].open, "there", "under another name she is asked again")
end

-- What the entry before has written is in no query yet: FH.actions.by_now hands it out.
do
  reset()
  event(50, "Swimming", "2027-01-19", { time = "16:00", owner = THEO })
  local held, made, offered = FH.actions.by_now, row("todo", 900, "Theo: pay the trip", { due = "2027-01-20" }), {}
  lib.rows[#lib.rows] = nil
  FH.actions.by_now = function(kind, items, fits)
    offered[#offered + 1] = kind
    local out = {}
    for _, found in ipairs(items) do if found.id ~= 50 then out[#out + 1] = found end end
    if kind == "note" and fits and fits(made) then out[#out + 1] = made end
    return out
  end
  eq(one({ title = "Swimming", date = "2027-01-19", time = "16:00" }).does.what, "new", "what was deleted just now is not there")
  eq(one({ kind = "todo", title = "Pay the trip", date = "2027-01-20" }).does.what, "nothing", "and what was made just now is")
  truthy(#offered >= 4, "whatever a query found is asked for as it is by now")
  FH.actions.by_now = held
end

do -- what is typed under Change is checked like an answer
  local people = environment().people
  local time, about, amount, store = R.KIND.event.field.time, R.KIND.event.field.about, R.KIND.receipt.field.amount, R.KIND.receipt.field.store
  eq(R.value(time, "8:30", people), "08:30", "a time")
  eq(R.value(time, "half past", people), nil, "")
  eq(names_of(R.value(about, { THEO, 77, "Lena" }, people)), THEO .. "," .. LENA, "people by id or name, and nobody else")
  eq(R.value(about, "all", people), "all", "")
  eq(R.value(amount, "12.50", people), 12.5, "")
  for typed, number in pairs({ ["39,90"] = 39.9, ["39,9 €"] = 39.9, ["1.234,50"] = 1234.5, ["1,234.50"] = 1234.5, ["1.200"] = 1200, ["12"] = 12, ["1.000.000"] = 1000000 }) do eq(R.value(amount, typed, people), number, typed) end
  for _, typed in ipairs({ "-1", "1.23.45", "1,2345", "12 or 13", "", "," }) do eq(R.value(amount, typed, people), nil, typed) end
  eq(R.value(store, "[x]", people), "(x)", "")
  eq(table.concat(R.value({ type = "lines" }, { "\226\128\147 Milk", "\194\183 Bread", "\226\152\144 Apples", "\226\156\147 Tea", "-Glue", "\226\128\162 2 eggs", "[ ] Soap", "1.5 kg flour", "-5" }, people), ", "), "Milk, Bread, Apples, Tea, Glue, 2 eggs, Soap, 1.5 kg flour, -5", "the marks of a list")
end

-- A query that fails is no empty library.
do
  reset()
  local held = host.mah.db.mrql_query
  local env = environment()
  local answer = R.check({ entries = { { kind = "event", title = "Judo", date = "2027-01-15", day_from = "full", about = { "Theo" } } } }, env, {})
  host.mah.db.mrql_query = function() return nil, "database is locked" end
  local view = R.view({ entries = answer.entries, side = {} }, env)
  host.mah.db.mrql_query = held
  eq(view.partial, true, "that not everything could be looked up is said")
  eq(R.view({ entries = answer.entries, side = {} }, env).partial, nil, "")
end

-- A time as papers print it.
do
  local time = R.KIND.event.field.time
  local function read(v) return tostring(R.value(time, v, {})) end
  for said, want in pairs({ ["19.30"] = "19:30", ["19:30 Uhr"] = "19:30", ["8 Uhr 15"] = "08:15", ["21 Uhr"] = "21:00", ["7 pm"] = "19:00", ["7:30 p.m."] = "19:30", ["12 am"] = "00:00", ["1930"] = "19:30",
    ["19:30:00"] = "19:30", ["8h30"] = "08:30", ["8"] = "08:00", ["24:00"] = "nil", ["25.10"] = "nil", ["13 pm"] = "nil", ["ca. 8"] = "08:00", ["ab 15 Uhr"] = "15:00", ["From 3 pm"] = "15:00", ["9-10"] = "nil", ["noon"] = "nil", ["Raum 8"] = "nil" }) do eq(read(said), want, said) end
end

-- Two times in one field are two, and what is no time at all is said in words.
do
  reset()
  local function read(time, more)
    local e = { kind = "event", title = "Fair", date = "2027-01-21", day_from = "full", time = time }
    for k, v in pairs(more or {}) do e[k] = v end
    local got = R.check({ entries = { e } }, environment(), {}).entries[1]
    return tostring(got.time) .. " " .. tostring(got.time_to) .. " " .. tostring(got.details)
  end
  eq(read("15:00-17:00"), "15:00 17:00 nil", "")
  eq(read("15 \226\128\147 17 Uhr"), "15:00 17:00 nil", "")
  eq(read("9 bis 10.30 Uhr"), "09:00 10:30 nil", "")
  eq(read("15:00-17:00", { time_to = "18:00" }), "15:00 18:00 nil", "")
  eq(read("after the break", { details = "In the hall." }), "nil nil In the hall.\nTime: after the break", "")
  eq(read("noon", { details = "At noon, in the hall." }), "nil nil At noon, in the hall.", "that is there already")
  eq(read(""), "nil nil nil", "")
  local slip = R.check({ entries = { { kind = "contact", save_as = "person", person = "Kim Example", time = "noon" } } }, environment(), {}).entries[1]
  eq(tostring(slip and slip.details), "nil", "only of what has a time")
end

-- A correction that repeats all of it, without the numbers.
do
  reset()
  local env = environment()
  local function answer()
    return { entries = { { kind = "event", title = "Trip to the zoo", date = "2027-01-20", day_from = "full", time = "08:00", about = { "Theo" } }, { kind = "todo", title = "Hand in the slip", date = "2027-01-13", day_from = "full" },
      { kind = "receipt", store = "Example Store", amount = 5, date = "2027-01-02" } } }
  end
  local reading = { entries = R.check(answer(), env, {}).entries, side = {} }
  local again = answer()
  again.entries[2].time = "12:00"
  R.merge(reading, R.check(again, env, { correction = true }), env)
  local titles = {}
  for i, e in ipairs(reading.entries) do titles[i] = (e.title or e.store) .. (e.new and "+" or "") end
  eq(table.concat(titles, ", "), "Trip to the zoo, Hand in the slip, Example Store, Hand in the slip+, Example Store+", "only what differs is new, and two receipts at one price are two")
end

-- What was bought or done lies behind us; a letter is about what comes.
do
  reset()
  local function day(e) e.day_from = "no_year" return letter({ e }, { letter_date = "2026-12-20", letter_day_from = "full" }).entries[1].entry.date end
  eq(day({ kind = "receipt", store = "Example Market", date = "2026-10-12", amount = 12 }), "2026-10-12", "a receipt of October is this year's")
  eq(day({ kind = "receipt", store = "Example Market", date = "2027-10-12", weekday = "friday" }), "2026-10-12", "however the AI has it, and whatever its weekday")
  eq(day({ kind = "medical_record", record_kind = "vaccination", date = "2027-09-01", about = { "Theo" } }), "2026-09-01", "and so is a record")
  eq(day({ kind = "event", title = "Harvest festival", date = "2026-10-12" }), "2027-10-12", "an event is the next one")
end

-- The same twice in one answer, and a round that the series of the same answer leaves out.
do
  reset()
  local evening = { kind = "event", title = "Parents' evening", date = "2027-02-08", time = "19:00", day_from = "full", about = { "Theo" }, files = { 1 } }
  local again = FH.util.copy(evening)
  again.files, again.quote = { 2 }, "8 February, 7 pm"
  local view = letter({ evening, again }, { files = 2 })
  eq(#view.entries, 1, "said on both pages, it is one entry")
  eq(table.concat(view.entries[1].entry.files, ","), "1,2", "of both")
  local ticket = { kind = "receipt", store = "Example Baths", date = "2026-12-28", amount = 4.5, day_from = "full" }
  eq(#letter({ ticket, FH.util.copy(ticket) }).entries, 2, "but two tickets at one price are two")
  view = letter({ { kind = "event", title = "Swimming", date = "2027-01-12", time = "14:00", repeats = "weekly", about = { "Theo" } },
    { kind = "event", title = "Swimming", date = "2027-02-09", cancelled = true }, { kind = "event", title = "Swimming", date = "2027-02-10", cancelled = true } })
  eq(#view.entries .. view.entries[1].entry.not_on[1] .. #view.entries[1].entry.not_on, "22027-02-091", "a round that is called off is a day the series leaves out, and another day is not")
  eq(view.entries[2].entry.n .. view.entries[2].entry.date, "22027-02-10", "")
end

-- To-dos that come again: the round of the day is meant, and one without a day breaks nothing.
do
  reset()
  todo(20, "Theo: Pack the gym bag", "2027-01-05", { repeats = "weekly" })
  local first = letter({ { kind = "todo", title = "Pack the gym bag", date = "2027-01-19", about = { "Theo" }, day_from = "full" } }).entries[1]
  eq(first.does.what, "nothing", "the round of that day is in the hub")
  first = letter({ { kind = "todo", title = "Pack the gym bag", date = "2027-01-20", cancelled = true, about = { "Theo" }, day_from = "full" } }).entries[1]
  eq(first.does.what, "nothing", "a day that is no round cannot be called off")
  reset()
  row("todo", 21, "Theo: Homework", { status = "open", repeats = "weekly" })
  first = letter({ { kind = "todo", title = "Homework", date = "2027-01-22", cancelled = true, about = { "Theo" }, day_from = "full" } }).entries[1]
  eq(first.does.what .. says(first, "nothing_there"), "nothingCalled off; the hub has nothing on that day.", "a series without a day has no rounds")
  letter({ { kind = "todo", title = "Homework", date = "2027-01-12", change = "for_good", repeats = "weekly", about = { "Theo" }, day_from = "full" } })
end

-- "No training from 5 to 20 January."
do
  reset()
  event(20, "Theo training", "2026-11-03", { time = "16:00", repeats = "weekly", owner = THEO })
  local first = letter({ { kind = "event", title = "Training", date = "2027-01-04", ends_on = "2027-01-20", cancelled = true, about = { "Theo" }, day_from = "full" } }).entries[1]
  truthy(first.does.what ~= "nothing" or first.open, "the rounds in between are found, though none is on the first day")
end

-- A whole series on paper, of which the hub has the first day only.
do
  reset()
  event(20, "Swimming", "2027-01-12", { time = "14:00", owner = THEO })
  local first = letter({ { kind = "event", title = "Swimming", date = "2027-01-12", time = "14:00", repeats = "weekly", repeats_until = "2027-03-30", not_on = { "2027-02-09" }, about = { "Theo" }, day_from = "full" } }).entries[1]
  eq(first.does.what .. first.does.set.repeats .. first.does.set.repeats_until, "changeweekly2027-03-30", "it comes again from now on")
  eq(table.concat(first.does.fields.not_on, ","), "2027-02-09", "but not on that day")
end

-- One that begins later ends later.
do
  reset()
  event(20, "Choir concert", "2027-01-23", { time = "17:00", owner = LENA })
  lib.rows[#lib.rows].meta.time_to = "18:30"
  local first = letter({ { kind = "event", title = "Choir concert", date = "2027-01-23", time = "18:00", about = { "Lena" }, day_from = "full" } }).entries[1]
  local all = {}
  for i, n in ipairs(first.notices) do all[i] = n.text end
  truthy(table.concat(all, "\n"):find("until 19:30", 1, true), "until when is said: " .. table.concat(all, "\n"))
end

-- A contract whose last day to cancel has passed goes on, and its next one is told.
do
  reset()
  local first = letter({ { kind = "contract", provider = "Example Power", ends_on = "2027-02-28", auto_renews = true, renews_for = 12, notice = 3, notice_unit = "months" } }).entries[1]
  local all = {}
  for i, n in ipairs(first.notices) do all[i] = n.text end
  truthy(table.concat(all, "\n"):find("It is too late to cancel for 28 February 2027 (3 months' notice), so it goes on. Next time cancel by 30 November 2027.", 1, true), table.concat(all, "\n"))
end

-- What an Undo has left in the hub is not made again, unless she ticks it.
do
  reset()
  event(20, "Choir concert", "2027-01-23", { time = "18:00", owner = LENA })
  local entry = { kind = "event", title = "Trip to the museum", date = "2027-01-15", day_from = "full" }
  local view, reading, env = letter({ entry })
  eq(tostring(view.entries[1].ticked), "true", "")
  side_of(reading, 1).stays = { "group", 20 }
  local first = R.view(reading, env).entries[1]
  eq(says(first, "stays"), "It is still in the hub, where it was changed after it was saved: \226\128\156Choir concert\226\128\157, Sat 23 Jan.", "that is said")
  eq(first.does.what .. tostring(first.ticked), "nothingfalse", "and not ticked")
  side_of(reading, 1).stays = { "group", 4711 }
  first = R.view(reading, env).entries[1]
  eq(tostring(says(first, "stays")) .. first.does.what .. tostring(first.ticked), "nilnewtrue", "deleted since, it is as new")
end

-- Whose a paper is may also be Helga's, who does not live here.
do
  reset()
  local first = letter({ { kind = "id_document", document_kind = "passport", number = "X1", expires_on = "2030-01-01" } }).entries[1]
  local found = nil
  for _, n in ipairs(first.notices) do for _, c in ipairs(n.choices or {}) do if c.label == "Helga" then found = c.set.about[1] end end end
  eq(found, family.HELGA, "")
end

-- ---------------------------------------------------------------------------
-- What the second review has found
-- ---------------------------------------------------------------------------

local function read_as(e)
  e.kind, e.n = e.kind or "event", 1
  return R.check({ entries = { e } }, environment()).entries[1] or {}
end

do -- a day off in a roster, also where only the words beside it say so
  reset()
  for _, off in ipairs({ { title = "frei" }, { quote = "frei" }, { quote = "Tue 12 Jan  frei" }, { quote = "-" }, { title = "Day off" } }) do
    off.event_kind, off.date, off.day_from = "shift", "2027-01-12", "full"
    eq(read_as(off).title, nil, "no shift: " .. (off.title or off.quote))
  end
  eq(read_as({ event_kind = "shift", quote = "frei", date = "2027-01-12", time = "14:00", day_from = "full" }).title, "Shift", "but with a time it is one")
end

do -- a shift that only its title names is that one
  reset()
  eq(read_as({ title = "Fr\195\188hdienst", event_kind = "shift", date = "2027-01-12", day_from = "full" }).shift, "early", "")
  eq(read_as({ title = "Nachtschicht", shift = "other", date = "2027-01-12", day_from = "full" }).shift, "night", "")
  eq(read_as({ title = "Bereitschaft", shift = "other", date = "2027-01-12", day_from = "full" }).shift, "other", "")
  event(50, "Early shift", "2027-01-12", { time = "06:00", time_to = "14:00", owner = JONAS, kind = "shift" })
  local early = one({ title = "Fr\195\188hdienst", event_kind = "shift", date = "2027-01-12", about = { "Jonas" } })
  eq(says(early, "there") .. tostring(says(early, "instead")) .. early.does.what, "In the hub already.nilnothing", "and takes the place of none")
end

do -- the year of the first day is put right: the others follow only where theirs was wrong as well
  reset()
  local function days(e)
    e.title, e.day_from = "Course", "no_year"
    local got = read_as(e)
    return table.concat({ got.date, got.ends_on or "-", got.repeats_until or "-", got.not_on and table.concat(got.not_on, " ") or "-" }, ", ")
  end
  eq(days({ date = "2026-01-12", ends_on = "2027-01-15" }), "2027-01-12, 2027-01-15, -, -", "right already")
  eq(days({ date = "2026-01-12", ends_on = "2026-01-15" }), "2027-01-12, 2027-01-15, -, -", "wrong like the first")
  eq(days({ date = "2026-01-12", repeats = "weekly", repeats_until = "2027-06-30", not_on = { "2027-02-09" } }), "2027-01-12, -, 2027-06-30, 2027-02-09", "")
  eq(days({ date = "2026-01-12", repeats = "weekly", repeats_until = "2026-06-30", not_on = { "2026-02-09" } }), "2027-01-12, -, 2027-06-30, 2027-02-09", "")
  eq(days({ date = "2026-09-08", repeats = "weekly", repeats_until = "2027-07-15" }), "2026-09-08, -, 2027-07-15, -", "one that has begun and goes on is of this year")
  eq(days({ date = "2026-07-01", ends_on = "2026-09-10" }), "2027-07-01, 2027-09-10, -, -", "a long one keeps its length")
  eq(days({ date = "2026-02-10", ends_on = "2026-02-08" }), "2027-02-10, -, -, -", "and an end before the beginning is none")
end

do -- the firm on the letterhead is a place where none is known, and no reason to doubt the one that is
  reset()
  event(50, "Parents' evening", "2027-01-19", { time = "19:00", location = "Gym", owner = THEO })
  local there = one({ title = "Parents' evening", date = "2027-01-19", time = "19:00", company = "Example School", address = "Example Street 1" })
  eq(says(there, "there"), "In the hub already: \226\128\156Parents' evening\226\128\157, Tue 19 Jan 19:00, Theo.", "the same one")
  eq(there.does.what, "nothing", "and the gym stays")
  local named = one({ title = "Parents' evening", date = "2027-01-19", time = "19:00", location = "Hall" })
  eq(named.does.set.location, "Hall", "a place that is printed as one counts")
  event(51, "Choir", "2027-01-20", { time = "15:00", owner = THEO })
  eq(one({ title = "Choir", date = "2027-01-20", time = "15:00", company = "Example School" }).does.fields.location, "Example School", "it fills an empty one")
end

do -- one that changes for good, without a day and without anything it could be
  reset()
  local new, reading = one({ title = "Swimming", change = "for_good", time = "17:00" })
  eq(new.open .. ": " .. says(new, "day"), "day: No day on it. When is it?", "is asked for its day, and Save does not refuse the letter")
  eq(tostring(new.ticked), "false", "")
  eq(one({ title = "Late shift", shift = "late", change = "for_good", about = { "Jonas" } }).open, "day", "so is a shift")
  side_of(reading, 1).fields = { date = "2027-01-14" }
  eq(R.view(reading, environment()).entries[1].open, nil, "")
end

do -- something on a day of a trip: a trip has no time and no place, so its text says them
  reset()
  row("trip", 60, "Ski holiday", { starts_on = "2027-02-06", ends_on = "2027-02-13" })
  local photo, reading, env = one({ title = "Class photo", date = "2027-02-08", time = "09:30", location = "School", change = "once", details = "Wear white." })
  local taken = answered(reading, env, 1, "there", photo, "It is this one").entries[1]
  eq(taken.does.what .. ": " .. tostring((taken.does.fields or {}).details), "add: Class photo, 8 February 09:30, School: Wear white.", "")
end

do -- a correction that empties a title
  reset()
  local _, reading, env = letter({ { kind = "todo", title = "Hand in the form", date = "2027-01-15" } })
  R.merge(reading, R.check({ entries = { { n = 1, kind = "todo", title = "", date = "2027-01-16", day_from = "full" } } }, env, { correction = true }), env)
  eq(reading.entries[1].title .. reading.entries[1].date, "Hand in the form2027-01-16", "leaves the name it had")
end

-- Few queries, however much there is on a letter.
do
  reset()
  for i = 1, 40 do event(200 + i, "Lesson " .. i, D.add("2027-01-01", i), { time = "10:00", owner = LENA }) end
  local all = {}
  for i = 1, 28 do all[i] = { kind = "event", title = "Day " .. i, date = D.add("2027-01-10", i * 7), day_from = "full", about = { "Theo" } } end
  all[29], all[30] = { kind = "todo", title = "Pay", date = "2027-01-15", about = { "Theo" } }, { kind = "contact", company = "Example" }
  lib.asked = {}
  letter(all)
  eq(#lib.asked, 6, "the people, the events, the trips, two for the to-dos and the places")
end

-- Over all of the above.
truthy(#lib.asked > 0, "the queries were seen")
eq(lib.large[1], nil, "a query asks for a hundred rows at most")

-- ---------------------------------------------------------------------------
-- As small models answer
-- ---------------------------------------------------------------------------

do
  local function check(entries, files) return R.check({ entries = entries }, environment(), { files = files }).entries end
  local function receipt(store, files) return { kind = "receipt", store = store, amount = 2, date = "2026-12-28", files = files } end
  local function on(entries) local out = {} for i, e in ipairs(entries) do out[i] = table.concat(e.files, "+") .. "" end return table.concat(out, " ") end
  eq(on(check({ receipt("Bakery"), receipt("Garage") }, 2)), "1 2", "two receipts and two photos without a word which is on which: in their order")
  eq(on(check({ receipt("Bakery"), { kind = "todo", title = "Pay the garage" }, receipt("Garage") }, 2)), "  ", "a letter is there as well, and may be on one of them")
  eq(on(check({ receipt("Bakery", { 2 }), receipt("Garage") }, 2)), "2 ", "with one word it is its own business")
  eq(on(check({ receipt("Bakery"), receipt("Garage"), receipt("Chemist") }, 2)), "  ", "three on two are no pairs")
  local view = letter({ receipt("Bakery"), receipt("Garage"), receipt("Chemist") }, { files = 2 })
  eq(note(view.entries[2], "file").text, "The AI did not say which photo it is on, and a photo can be filed once.", "")

  local e = check({ { event_kind = "activity", title = "Football", date = "2027-02-22", time_to = "18:30" } })[1]
  eq(e and e.kind .. e.date, "event2027-02-22", "what has a kind of event is one")
  eq(#check({ { title = "Football", date = "2027-02-22" } }), 0, "nothing else is guessed")
  e = check({ { kind = "event", title = "Football", date = "2027-02-22", ends_on = "2027-03-08", repeats = "weekly" } })[1]
  eq(tostring(e.ends_on) .. e.repeats_until, "nil2027-03-08", "nothing that comes every week lasts two of them")
  e = check({ { kind = "event", title = "Camp", date = "2027-02-22", ends_on = "2027-02-26", repeats = "yearly" } })[1]
  eq(e.ends_on .. tostring(e.repeats_until), "2027-02-26nil", "")
  e = check({ { kind = "todo", title = "Feed the cat", date = "2027-02-22", ends_on = "2027-03-08", repeats = "daily" } })[1]
  eq(e.repeats_until, "2027-03-08", "a to-do has no last day but that of its rounds")
  e = check({ { kind = "event", title = "Football", date = "2027-02-22", weekday = "monday", day_from = "words" } })[1]
  eq(e.date, "2027-02-22", "a Monday weeks off was printed")
  e = check({ { kind = "event", title = "Football", date = "2027-02-23", weekday = "monday", day_from = "words" } })[1]
  eq(e.date, "2027-01-04", "and one that is none was worked out wrong")
  e = check({ { kind = "todo", title = "Pay for the trip", ends_on = "2027-02-05" } })[1]
  eq(e.date, "2027-02-05", "the last day of a to-do is the day by which it is done")
  e = check({ { kind = "todo", title = "Sell cakes", starts_on = "2027-02-01", ends_on = "2027-02-05" } })[1]
  eq(e.date .. tostring(e.last_day), "2027-02-05nil", "")
  e = check({ { kind = "todo", title = "Sell cakes", date = "2027-02-01", ends_on = "2027-02-05" } })[1]
  eq(e.date, "2027-02-01", "a day of its own stays")
  e = check({ { kind = "event", shift = "early", date = "2027-02-01", ends_on = "2027-02-05", repeats = "daily", about = { "Jonas" } } })[1]
  eq(e.date .. e.ends_on .. tostring(e.repeats) .. tostring(e.repeats_until), "2027-02-012027-02-05nilnil", "five early shifts are not every day")

  -- What is put right of what comes every week is about its rounds.
  local env = environment()
  local function corrected(entry, change)
    entry.title = "Football"
    change.n, change.kind = 1, entry.kind
    local reading = { id = "r", kind = "letter", state = "open", entries = check({ entry }), side = { entries = {} }, files = {} }
    return R.merge(reading, R.check({ entries = { change } }, env, { correction = true }), env).entries[1]
  end
  local function weekly() return { kind = "event", date = "2027-02-22", repeats = "weekly", repeats_until = "2027-03-08", day_from = "full" } end
  e = corrected(weekly(), { ends_on = "2027-03-22" })
  eq(tostring(e.ends_on) .. e.repeats_until, "nil2027-03-22", "until two weeks later")
  e = corrected(weekly(), { ends_on = "2027-02-23" })
  eq(e.ends_on .. e.repeats_until, "2027-02-232027-03-08", "each of them for two days")
  e = corrected(weekly(), { ends_on = "2027-03-22", repeats_until = "2027-03-29" })
  eq(e.repeats_until, "2027-03-29", "")
  e = corrected({ kind = "event", date = "2027-02-22", ends_on = "2027-03-22", day_from = "full" }, { repeats = "weekly" })
  eq(tostring(e.ends_on) .. e.repeats_until, "nil2027-03-22", "every week, and not four weeks long")
  e = corrected({ kind = "todo", date = "2027-02-22", repeats = "weekly", day_from = "full" }, { ends_on = "2027-03-22" })
  eq(e.date .. e.repeats_until, "2027-02-222027-03-22", "a job of every week")
  e = corrected({ kind = "todo", date = "2027-02-22", day_from = "full" }, { ends_on = "2027-03-22" })
  eq(e.date .. tostring(e.repeats_until), "2027-03-22nil", "and one of once")
end

do -- Times as they are printed, and what stands there and is none
  local env = environment()
  local function check(entries) return R.check({ entries = entries }, env, { files = 1 }).entries end
  local function read(time, more)
    local e = { n = 1, kind = "event", title = "Football", date = "2027-01-20", day_from = "full", time = time }
    for k, v in pairs(more or {}) do e[k] = v end
    e = check({ e })[1]
    return tostring(e.time) .. " " .. tostring(e.time_to) .. " " .. tostring(e.details)
  end
  for said, want in pairs({
    ["3-5 pm"] = "15:00 17:00", ["3-5pm"] = "15:00 17:00", ["3.30-5.00pm"] = "15:30 17:00", ["7 to 9 pm"] = "19:00 21:00", ["from 3 to 5 pm"] = "15:00 17:00", ["11-1 pm"] = "11:00 13:00", ["11.30-12.30 pm"] = "11:30 12:30",
    ["9-11 am"] = "09:00 11:00", ["9 am - 1 pm"] = "09:00 13:00", ["15-17 Uhr"] = "15:00 17:00", ["15:00 - open end"] = "15:00 nil", ["ab 9 Uhr"] = "09:00 nil",
  }) do eq((read(said):match("^%S+ %S+")), want, said) end
  eq(read("after the break"), "nil nil Time: after the break", "the first reading has numbers as well")
  eq(read("bis 12:30 Uhr"), "nil nil Time: bis 12:30 Uhr", "when it ends is not when it begins")
  eq(read("2 - 3 hours"), "nil nil Time: 2 - 3 hours", "nor is how long it takes")
  for _, none in ipairs({ "none", "N/A", "-", "?", "unbekannt", "TBD" }) do eq(read(none, { details = "In the hall." }), "nil nil In the hall.", none) end
  eq(check({ { kind = "todo", title = "Bring the cake", date = "2027-01-20", time = "bis 12:30 Uhr" } })[1].time, "12:30", "something to do by then")
  eq(tostring(check({ { kind = "event", date = "2027-01-20", time = "after the break", quote = "Concert after the break" } })[1].title):find("Time:", 1, true), nil, "and it is no name")

  -- A correction that says again what it was sent, as it was sent.
  local function corrected(entries, side, again)
    local reading = { id = "r", kind = "letter", state = "open", entries = check(entries), side = { entries = side.entries or {}, about = side.about }, files = {} }
    return R.merge(reading, R.check({ entries = again }, env, { correction = true }), env).entries
  end
  local function slip(more) local e = { kind = "todo", title = "Hand in the slip", date = "2027-01-13", day_from = "full", about = { "Theo" } } for k, v in pairs(more or {}) do e[k] = v end return e end
  local function trip(more) local e = { kind = "event", title = "Trip to the zoo", date = "2027-01-20", day_from = "full", time = "08:00", about = { "Theo" } } for k, v in pairs(more or {}) do e[k] = v end return e end
  eq(#corrected({ trip(), slip() }, {}, { trip({ n = 1, details = "Packed lunch." }), slip({ title = "Theo: Hand in the slip" }) }), 2, "whose it is stands in front of it there")
  eq(#corrected({ trip(), slip() }, { entries = { ["1"] = { fields = { time = "08:30" } } } }, { trip({ time = "08:30" }) }), 2, "and what she has changed is in it")
  eq(#corrected({ trip() }, { entries = { ["1"] = { fields = { date = "2027-01-21" } } } }, { trip() }), 2, "but what she has moved away may be there as well")
end

H.finish()
