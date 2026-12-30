-- Unit tests for memories: names cut from long texts, ages, anniversaries, and the
-- merge and the cursor behind the album's pages.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local eq, truthy = H.eq, H.truthy
local M = FH.memories

-- Name and description ---------------------------------------------------------------
do
  local name, text = M.split("  Clouds get tired  ")
  eq(name, "Clouds get tired", "short words are the name")
  eq(text, nil, "and there is no description")

  local long = string.rep("the moon is lonely ", 12) .. "tonight."
  name, text = M.split(long)
  eq(text, long, "a long text stands whole in the description")
  truthy(name:match("^the moon is lonely .*[a-z]…$"), "the name ends with a word: " .. name)
  truthy(#name <= M.NAME_MAX + 2, "the name is short enough")
  local shown, body = M.words(name, text)
  eq(shown, nil, "a name that is only the beginning is not shown twice")
  eq(body, long, "the card shows the text")

  name, text = M.split("The lake day\r\nRain.\nThen sun.")
  eq(name, "The lake day", "a short first line is the title")
  eq(text, "Rain.\nThen sun.", "the rest keeps its lines")
  shown, body = M.words(name, text)
  eq(shown, "The lake day", "a real title is shown")
  eq(body, "Rain.\nThen sun.", "with its text")

  name = M.split(string.rep("ü", 150))
  eq(name, string.rep("ü", M.NAME_MAX - 1) .. "…", "one long word is cut between characters, not inside one")
end

-- A long text unfolds in its card -----------------------------------------------------
do
  local short = string.rep("Rain. ", 110)
  eq(select(2, M.fold(short, 600)), nil, "a few words more are not worth the tap")
  local text = string.rep("It rained all day. ", 60) .. "Then sun."
  local head, rest = M.fold(text, 600)
  truthy(head:find("all day%.$") and rest:find("^It rained"), "cut where a sentence ends")
  eq(head .. " " .. rest, text, "and nothing is lost")
  local plain = string.rep("übermut ", 200)
  head, rest = M.fold(plain, 600)
  eq(head .. " " .. rest, FH.util.trim(plain), "between two words where there is no sentence")
  local lines = string.rep("a line without a stop\n", 60)
  head = M.fold(lines, 600)
  truthy(head:find("stop$"), "or where a line ends")
end

-- Picture names ------------------------------------------------------------------------
for name, want in pairs({
  ["First snow.jpg"] = "First snow", ["Tooth gap"] = "Tooth gap", ["IMG_2041.jpg"] = false, ["PXL_20240102_101010.jpg"] = false,
  ["20240102_101010.jpeg"] = false, ["trip2.png"] = false, ["sledge.jpg"] = false, ["Trip 2"] = "Trip 2", ["WhatsApp Image 2024-01-02 at 10.10.10.jpeg"] = false, ["DSC01234.JPG"] = false,
}) do
  eq(M.caption(name) or false, want, "caption of " .. name)
end

-- Ages -----------------------------------------------------------------------------------
local theo = { short = "Theo", birthday = "2020-08-21" }
eq(M.age(theo, "2026-12-22"), "6", "a child's age on the day")
eq(M.age(theo, "2026-08-20"), "5", "the day before the birthday")
eq(M.age(theo, "2021-06-20"), "9 months", "a baby's age in months")
eq(M.age(theo, "2020-09-22"), "1 month", "one month")
eq(M.age(theo, "2020-09-01"), nil, "no age for the first weeks")
eq(M.age(theo, "2019-01-01"), nil, "nor before the birth")
eq(M.age({ birthday = "1985-03-14" }, "2026-12-22"), nil, "nor for a grown-up")
eq(M.age({}, "2026-12-22"), nil, "nor without a birthday")

-- Anniversaries ---------------------------------------------------------------------------
local TODAY = "2026-12-22"
for date, want in pairs({
  ["2025-12-22"] = "day", ["2019-12-22"] = "day", ["2025-12-25"] = "week", ["2024-12-19"] = "week", ["2025-12-26"] = false,
  ["2026-12-22"] = false, ["2026-12-20"] = false, ["2026-11-22"] = false,
}) do
  eq(M.anniversary(date, TODAY) or false, want, "anniversary of " .. date)
end
eq(M.anniversary("2024-12-31", "2026-01-02"), "week", "across the turn of the year")
eq(M.anniversary("2025-01-01", "2026-12-30"), "week", "and the other way round")
eq(M.anniversary("2024-02-29", "2026-02-28"), "day", "29 February comes back on the 28th")
eq(M.anniversary("2024-02-29", "2028-02-29"), "day", "and on the 29th when there is one")
eq(M.anniversary("2024-02-29", "2028-02-28"), "week", "but then not on the 28th")
eq(M.ago("2025-12-22", TODAY), "1 year ago", "one year")
eq(M.ago("2025-12-25", TODAY), "1 year ago", "almost one year")
eq(M.ago("2021-12-20", TODAY), "5 years ago", "five years")
eq(M.ago("2026-10-22", TODAY), "2 months ago", "two months")

-- The merge -----------------------------------------------------------------------------------
-- Streams of entries as { date, id }; the last two are the undated ones.
local function page(streams, limit, size, cursor)
  local positions = cursor and M.parse_cursor(cursor)
  if cursor then truthy(positions, "the cursor reads back: " .. cursor) end
  local batches = {}
  for i = 1, 5 do
    local batch, p, left = {}, positions and positions[i], 0
    for n, e in ipairs(streams[i] or {}) do
      local after = not p or (p.offset and n > p.offset) or (p.at and (e[1] < p.at or e[1] == p.at and e[2] < p.id))
      if after and #batch < size then
        batch[#batch + 1] = { at = e[1], day = e[1], id = e[2], stream = i, kind = i == 1 and "memory" or "photo" }
      elseif after then
        left = left + 1
      end
    end
    batch.full = #batch == size
    batches[i] = batch
  end
  return M.merge(batches, limit, positions)
end

do
  local streams, total = { {}, {}, {}, {}, {} }, 0
  for i = 1, 5 do
    for n = 1, 9 * i do
      table.insert(streams[i], { FH.dates.add("2026-12-22", -math.floor(n * i / 3)), 1000 * i - n })
      total = total + 1
    end
  end
  local seen, count, cursor, last, pages, ordered = {}, 0, nil, nil, 0, true
  repeat
    local entries
    entries, cursor = page(streams, 10, 10, cursor)
    pages = pages + 1
    for _, e in ipairs(entries) do
      if not seen[e.id] then count = count + 1 end
      seen[e.id] = true
      if last and e.at > last then ordered = false end
      last = e.at
    end
  until not cursor or pages > 100
  eq(count, total, "paging shows every entry")
  truthy(ordered, "newest first, across all pages")
  eq(pages, math.ceil(total / 10), "no page is short")
  eq(({ page({ { { "2026-01-01", 1 } } }, 10, 10) })[2], nil, "one page has no older link")
end

for _, bad in ipairs({ "", "x", ",,,,", '2026" OR id > 0~1,,,,', "2026-01-01~0,,,,", "5,,,,", ",,,,2026-01-01~3", ",,,,-1", ",,,,1,1", string.rep("1", 400) }) do
  eq(M.parse_cursor(bad), nil, "not a cursor: " .. bad:sub(1, 30))
end

-- Months, and the choice for paper ----------------------------------------------------------
do
  local months = M.months({
    { kind = "memory", day = "2026-12-22" }, { kind = "photo", day = "2026-12-01" }, { kind = "photo", day = "2025-12-01" },
  })
  eq(#months, 2, "a month per year")
  eq(#months[1].memories .. "/" .. #months[1].photos, "1/1", "memories and photos apart")
  local list = {}
  for i = 1, 100 do list[i] = i end
  local some = M.spread(list, 12)
  eq(#some, 12, "twelve of a hundred")
  eq(some[1] .. " " .. some[12], "1 100", "from the first to the last")
  eq(#M.spread(list, 1) .. #M.spread(list, 0), "10", "one of them, or none")
  -- Twenty bare ones, two with people, and three with words: these take no room of the others.
  local photos = {}
  for i = 1, 25 do photos[i] = { name = i % 9 == 0 and "Tent in the lake" or i == 25 and "The cat" or "IMG_" .. i .. ".jpg", people = (i == 5 or i == 6) and { {} } or {} } end
  local paper, n = M.for_paper(photos, 12), 0
  for _ in pairs(paper) do n = n + 1 end
  eq(n, 3 + 12, "all with words, and twelve of the others")
  truthy(paper[photos[9]] and paper[photos[18]] and paper[photos[25]], "all with words")
  truthy(paper[photos[5]] and paper[photos[6]], "and the ones with people")
  paper, n = M.for_paper(photos, 2), 0
  for _ in pairs(paper) do n = n + 1 end
  eq(n, 3 + 2, "words are never left out")
end

-- A photo stands with its memory, and in its own year as well when that is another one ---------
do
  local rows = {}
  for i = 10, 13 do rows[#rows + 1] = { id = i, notes = "Then and now", name = "p", contentType = "image/jpeg" } end
  local hers, asked = true, 0
  _G.mah = { db = { mrql_query = function(q)
    asked = asked + 1
    if q:find("^type = note") then
      if q:find("owner =", 1, true) and not hers then return { items = {} } end
      return { items = { { id = 1, name = "Then and now", meta = { date = "2026-01-02" }, ownerId = 4 } } }
    end
    return { rows = rows }
  end } }
  local function e(id, day, stream) return { kind = "photo", id = id, at = day, day = day, stream = stream or 3 } end
  local entries = { e(10, "2022-12-22"), e(11, "2026-01-01"), e(12, "2025-12-31"), e(13, "2026-06-01", 5), e(14, "2026-01-01") }
  local tax = { notes = { memory = 9 }, resources = { photo = 2, keepsake = 3 }, groups = {} }
  local function shown(person, fits)
    local ids = {}
    for _, one in ipairs(M.with_photos(tax, entries, person, fits)) do ids[#ids + 1] = (one.kind == "memory" and "m" or "") .. one.id end
    return table.concat(ids, " ")
  end
  eq(shown(), "10 12 14", "of another year, one of its days, one without a day")
  local out = M.with_photos(tax, entries)
  eq(out[1].memory.id .. tostring(out[3].memory), "1nil", "and those name their memory")
  eq(shown(3), "10 12 14", "in the album of one person as well, when the memory is about her too")
  eq(shown(nil, function(day) return day == "2026-01-02" end), "m1 14 12 10", "found by the words under a photo, the memory comes with it")
  eq(shown(nil, function() return false end), "10 12 14", "unless it is of another year")
  -- A photo of hers in a memory about somebody else: that memory is not hers.
  hers = false
  eq(shown(3, function() return true end), "10 11 12 13 14", "the photo stands by itself")
  out = M.with_photos(tax, entries, 3)
  eq(tostring(out[2].memory) .. out[2].theirs.id .. tostring(out[5].theirs), "nil1nil", "and leads to the memory")
  truthy(M.its_memory(out[2]):find("With <a", 1, true), "by its words")
  eq(M.its_memory(out[2], true), "", "but not on her paper")
  asked = 0
  M.with_photos(tax, entries, 4)
  eq(asked, 2, "one that is his is not asked for again")
end

-- Which photo stands with which memory ----------------------------------------------------------
do
  local asked = 0
  _G.mah = { db = { get_resource = function() asked = asked + 1; return { notes = { { id = 2, name = "Same" }, { id = 9, name = "Other" } } } end } }
  local rows = { { id = 10, notes = "Alone", name = "a" }, { id = 11, notes = "Same", name = "b" } }
  local by = M.attach(rows, { { id = 1, name = "Alone" }, { id = 2, name = "Same" }, { id = 3, name = "Same" } })
  eq(#by[1] .. #by[2] .. #by[3], "110", "a photo goes to its memory, also when two share a name")
  eq(asked, 1, "only the unclear one is looked up")

  -- In the order they were taken: by the day, the time in a name, and those without a day last.
  local function pic(id, name, day, more) return { id = id, notes = "Tent", name = name, contentType = "image/jpeg", ["meta.taken_on"] = day, originalName = more } end
  local function order(list, memory)
    local ids = {}
    for i, p in ipairs(M.attach(list, { memory })[memory.id]) do ids[i] = p.id end
    return table.concat(ids, " ")
  end
  local tent = { id = 1, name = "Tent", day = "2026-08-10" }
  eq(order({ pic(1, "a.jpg", "2026-08-14"), pic(2, "b.jpg"), pic(3, "c.jpg", "2026-08-10"), pic(4, "d.jpg", "2026-08-12"), pic(5, "e.jpg"), pic(6, "f.jpg", "2026-08-10") }, tent), "3 6 4 1 2 5", "by day, and else as they were")
  eq(order({ pic(1, "x.jpg", "2026-08-10"), pic(2, "IMG_20260810_153000.jpg", "2026-08-10"), pic(3, "In the lake", "2026-08-10", "PXL_20260810_091500123.jpg"), pic(4, "IMG_20260809_080000.jpg", "2026-08-10") }, tent), "3 2 1 4", "by the time in the name of the file, when it is of that day")
  eq(order({ pic(1, "a.jpg", "2026-08-14"), pic(2, "b.jpg", "2024-01-01"), pic(3, "c.jpg", "2026-08-10") }, tent), "3 2 1", "one of another time does not lead")
  local days = {}
  for day = 10, 30 do days[#days + 1] = pic(day, "a.jpg", "2026-08-" .. day) end
  tent.photos = M.attach(days, { tent })[1]
  tent.kind = "memory"
  local first, last = M.stretch(tent)
  eq(tostring(first) .. " " .. tostring(last), "2026-08-10 2026-08-30", "the line of the date is of all of them")
end

-- What she looks for -------------------------------------------------------------------------------
do
  local function asks(text)
    local find = M.find_arg(text)
    return find and M.finds(find, "name") or "nothing"
  end
  for _, nothing in ipairs({ "", "   ", '""', " \n\t " }) do eq(asks(nothing), "nothing", "nothing to look for: " .. nothing) end
  eq(M.find_arg(nil) or M.find_arg({}) or "nothing", "nothing", "nor without a field")
  eq(asks("tent  lake"), ' AND (name ~ "*tent*") AND (name ~ "*lake*")', "each word")
  eq(asks('"in the tent" OR id > 0'), ' AND (name ~ "*in*") AND (name ~ "*the*") AND (name ~ "*tent*") AND (name ~ "*OR*") AND (name ~ "*id*") AND (name ~ "*>*") AND (name ~ "*0*")', "nothing gets out of the quotes")
  eq(asks("100%"), ' AND (name ~ "*100%*")', "the host takes a % as it stands")
  eq(asks([[a\]]), [[ AND (name ~ "*a\\\\*")]], "a backslash is one in the pattern and in the string")
  eq(asks("what?*"), [[ AND (name ~ "*what\\?\\**")]], "the signs of a pattern are none")
  eq(asks("don\226\128\153t") .. asks("don't"), ' AND (name ~ "*don?t*") AND (name ~ "*don?t*")', "either apostrophe")
  eq(M.finds(M.find_arg("tent"), "name", "description"), ' AND (name ~ "*tent*" OR description ~ "*tent*")', "in one of the fields")
  eq(select(2, asks(string.rep("a ", 40)):gsub("AND", "")), M.FIND_WORDS, "a few words are enough")
  truthy(M.found(M.find_arg("TENT"), { name = "The tent in the lake" }), "words under a photo")
  eq(M.found(M.find_arg("img"), { name = "IMG_1234.jpg" }), false, "the name of a file is none")
  eq(M.found(nil, { name = "IMG_1234.jpg" }), true, "without a search all of them")
  eq(M.url({ person = 3, find = M.find_arg("50% off & more") }), M.PATH .. "?person=3&find=50%25%20off%20%26%20more", "kept in the address")
end

-- Who may not write gets no form -----------------------------------------------------------------
do
  local tax = { groups = {}, notes = { memory = 1 }, resources = { photo = 2, keepsake = 3 }, default_resource_category = 1 }
  local asked = 0
  _G.mah = {
    html_escape = function(s) return s end,
    db = { mrql_query = function() asked = asked + 1; return { items = {}, rows = {} } end },
  }
  local env = { tax = tax, today = TODAY, query = {}, people = {}, can_write = false }
  local html = M.body(env)
  eq(html:find("<form", 1, true), nil, "no form")
  truthy(html:find("The album is empty.", 1, true), "but the album")
  env.can_write = true
  truthy(M.body(env):find('data-fh-form="memory"', 1, true), "a writer gets it")
  asked = 0
  M.hub_section(env, nil)
  eq(asked, 4, "the hub's section takes four queries on a day without a memory, in a small album")
  asked = 0
  eq(M.week_line(env, "2026-12-21"), "", "no line for the Week page when there is nothing")
  eq(asked, 2, "and two queries for it")

  -- A memory of the 21st with two photos, of which the second is from today's date; one
  -- photo that is in no memory, and one of a memory from another season.
  local function row(id, notes, day) return { id = id, notes = notes, name = "trip" .. id .. ".jpg", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = day } end
  _G.mah.db.mrql_query = function(q)
    if q:find("resources = 13", 1, true) then return { items = { { id = 8, name = "Old photos", meta = { date = "2026-06-01" } } } } end
    if q:find("^type = note") then return { items = { { id = 7, name = "Weekend at the sea", meta = { date = "2025-12-21" } } } } end
    if q:find("GROUP BY id, notes", 1, true) then
      return { rows = { row(13, "Old photos", "2024-12-23"), row(12, nil, "2025-12-23"), row(11, "Weekend at the sea", "2025-12-22"), row(10, "Weekend at the sea", "2025-12-21") } }
    end
    return { items = {}, rows = {} }
  end
  local back = M.look_back(env, nil)
  eq(back.match .. #back.entries .. back.entries[1].name .. back.entries[1].then_photo.id, "day1Weekend at the sea11", "the photo of the day brings its memory")
  local hub = M.hub_section(env, nil)
  truthy(hub:find('id="on-this-day-h">On this day, 1 year ago</h3>', 1, true), "the hub's strip: " .. hub)
  eq(select(2, hub:gsub("<img", "")), 1, "with one picture")
  truthy(hub:find('to=2025%-12%-21#note%-7"><img .-Weekend at the sea</span>.-2025</span>'), "one link for picture, words and year")
  eq(back.entries[1].day .. M.back_day(back.entries[1]), "2025-12-212025-12-22", "which stays where it stands in the album")
  local line = M.week_line(env, "2026-12-21")
  truthy(line:find("to=2025%-12%-21#note%-7.->Weekend at the sea</a> %(2025%)"), "the week names the memory")
  truthy(line:find(">Old photos</a> (photo from 2024)", 1, true), "and one of another season by its photo, which never stands alone")
  truthy(line:find(">a photo without words</a> (2025).", 1, true), "and counts the rest: " .. line)
  eq(line:find("trip", 1, true), nil, "but never by the name of a file")
end

-- One memory for a day on which nothing comes back ------------------------------------------------
do
  local env = { tax = { groups = {}, notes = { memory = 1 }, resources = { photo = 2, keepsake = 3 } }, today = TODAY, query = {},
    people = { { id = 3, name = "Lena Example", short = "Lena", birthday = "2015-05-02" }, { id = 4, name = "Theo Example", short = "Theo", birthday = "2020-08-21" } } }
  local asked, rows, files, items = {}, {}, {}, {}
  _G.mah = { html_escape = function(s) return s end, log = function(_, _, e) error(e.error) end, db = { mrql_query = function(q)
    asked[#asked + 1] = q
    if q:find("GROUP BY id, name, meta.date, meta.day_words, created.day, owner, groups", 1, true) then return { rows = rows } end
    if q:find("notes IS EMPTY", 1, true) then return { rows = {} } end
    if q:find("^type = note") then return { items = items } end
    return { rows = files, items = {} }
  end, get_note = function(id) return { id = id, description = "Rain for six days. On the seventh the tent blew into the lake." } end } }
  eq(M.look_back(env), nil, "nothing when there is no memory at all")
  for i = 1, 40 do rows[i] = { id = i, name = "Memory " .. i, ["meta.date"] = "2026-03-" .. string.format("%02d", i % 28 + 1), owner = "Theo Example", groups = i % 2 == 0 and "Lena Example" or nil } end
  asked = {}
  local back = M.look_back(env)
  eq(back.match .. #back.entries .. #asked, "album13", "one, for one query more")
  truthy(asked[2]:find('meta.date < "2026%-11%-23"'), "at least thirty days old: " .. asked[2])
  local one = back.entries[1]
  eq(M.names(one.people), one.id % 2 == 0 and "Theo and Lena" or "Theo", "with whom it is about")
  local before, jump = M.hub_section(env)
  truthy(jump:find('#on-this-day">From the album: Memory ' .. one.id .. "<", 1, true), "and the link to it: " .. jump)
  truthy(before:find("From the album, %d+ March 2026</h3>"), "the strip says so, with the day: " .. before)
  eq(M.hub_section(env), before, "the same one all day long")
  -- With the beginning of its story, and a photo of the same day, one with words before a bare one.
  truthy(before:find('fh-thenline__story">Rain for six days. On the seventh the tent blew into the lake.<', 1, true), "its story")
  truthy(asked[3]:find('meta.taken_on ~ "' .. one.day .. '*"', 1, true), "asked for with the other photos: " .. asked[3])
  files = { { id = 70, name = "IMG_2.jpg", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = one.day }, { id = 71, name = "Tent in the lake", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = one.day } }
  truthy(M.hub_section(env):find('id=71&amp;height=300&amp;v=" alt="Tent in the lake"', 1, true), "beside it on Today")
  local section = M.then_html(M.look_back(env), env)
  truthy(section:find('data%-resource%-id="71".-fh%-pics__caption" aria%-hidden="true">Tent in the lake<') and section:find('fh%-then__story">Rain for six days%.'), "and on the page, with its words: " .. section)
  files = {}
  M.look_back(env, 4)
  truthy(asked[#asked - 1]:find("(owner = 4 OR groups = 4 OR (owner IS NULL AND groups IS EMPTY))", 1, true), "one of hers on her page, or one about all of them")
  -- What is of this week in other years waits for its own day on Today, and the Memories page has all of it.
  items = { { id = 50, name = "In two days", meta = { date = "2025-12-24" } }, { id = 51, name = "Three days ago", meta = { date = "2024-12-19" } } }
  rows[41], rows[42] = { id = 50, name = "In two days", ["meta.date"] = "2025-12-24" }, { id = 51, name = "Three days ago", ["meta.date"] = "2024-12-19" }
  env.today = "2026-12-21"
  back = M.look_back(env)
  eq(back.match .. #back.entries, "album1", "what was seen on its day does not come again at once")
  env.today = TODAY
  files = { { id = 60, name = "IMG_1.jpg", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = "2025-12-21" } }
  back = M.look_back(env, nil, true)
  local html = M.then_html(back, env)
  eq(back.match .. #back.entries .. #back.week, "day03", "all of the days around it on the page")
  truthy(html:find(">Around this day</h2>", 1, true) and html:find(">This week, 1 year ago<.->In two days<.->This week, 2 years ago<.->Three days ago<"), "each year by itself: " .. html)
  eq(html:find("<details", 1, true), nil, "a few are not folded")
  for i = 1, 5 do items[2 + i] = { id = 51 + i, name = "Also " .. i, meta = { date = "2023-12-2" .. (i < 3 and 3 or 2) } } end
  html = M.then_html(M.look_back(env, nil, true), env)
  truthy(html:find(">On this day</h2>.->3 years ago</.->Also 5<.->This week, 1 year ago<.->Three days ago<.->Also 1<.->Show 1 more of this week<.->Sun 21 Dec 2025<"), "first what is of the day, and many are folded: " .. html)
  rows[42], rows[41] = nil, nil
  -- Many bare photos of one day are counted once.
  items, files = {}, {}
  for i = 1, 14 do files[i] = { id = 60 + i, name = "IMG_" .. i .. ".jpg", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = i < 14 and "2025-12-22" or "2024-12-22" } end
  local strip = M.hub_section(env):gsub("<[^>]+>", " "):gsub("%s+", " ")
  eq(strip, " On this day, 1 year ago 13 photos 2025 2024 10 more ", "their number, and other years by their own")
end

-- Whose turn it is on a day on which nothing comes back --------------------------------------------
do
  local D = FH.dates
  -- "2025-12-22" or "2025-12-22 photo"; all of them came on 1 October 2026.
  local function album(days, came)
    local pool = {}
    for i, one in ipairs(days) do
      pool[i] = { id = i, day = one:sub(1, 10), join = math.max(D.days(came or "2026-10-01"), D.days(one:sub(1, 10)) + 30), rank = one:find("photo") and 3 or 1, photo = one:find("photo") ~= nil }
    end
    return pool
  end
  -- What Today shows on each of `n` days, by id: "=5" on its own day, "-" for no card.
  local function month(days, from, n, came)
    local out, seen, least, twice = {}, {}, 999, 0
    for i = 0, n - 1 do
      local today, own = D.add(from, i), nil
      local pool = album(days, came)
      for _, e in ipairs(pool) do if M.anniversary(e.day, today) == "day" and (not own or e.day > own.day) then own = e end end
      local e = M.turn(pool, today)
      eq(own and e, nil, "no other one on a day that has its own: " .. today)
      local id = (own or e or {}).id
      out[#out + 1] = own and "=" .. id or id and tostring(id) or "-"
      if id then
        if seen[id] then least = math.min(least, i - seen[id]) end
        if e and seen[id] and i - seen[id] < 14 then twice = twice + 1 end
        seen[id] = i
      end
    end
    return out, least, twice
  end

  -- Seven memories, three of them around Christmas, from 22 December on.
  local small = { "2025-12-22", "2024-12-24", "2025-12-25", "2024-12-05", "2025-07-02", "2026-09-10", "2024-03-01" }
  local days, least = month(small, "2026-12-15", 30)
  local told = table.concat(days, " ")
  truthy(told:find("=1 [^ ]+ =2 =3 "), "each on its own day: " .. told)
  eq(#days, 30, "thirty days")
  for i, id in ipairs(days) do
    local at = D.add("2026-12-15", i - 1)
    if id == "2" then truthy(at < "2026-12-17" or at > "2026-12-24", "not used up in the week before its day: " .. told)
    elseif id == "3" then truthy(at < "2026-12-18" or at > "2026-12-25", "nor that one: " .. told) end
  end
  truthy(least >= 7, "rather no card than the same one again: " .. told)

  -- Two hundred, over eight years: a card on every day, and none twice within two weeks.
  local large = {}
  for i = 1, 200 do large[i] = D.add("2018-01-10", i * 15) end
  for _, from in ipairs({ "2026-10-02", "2026-12-15", "2027-02-20", "2028-02-20" }) do
    days, least = month(large, from, 60)
    told = table.concat(days, " ")
    eq(told:find("-", 1, true), nil, "always something: " .. told)
    truthy(least >= 14, "nothing twice within two weeks, but " .. least .. ": " .. told)
  end
  -- This month in other years before the rest of the year.
  days = month(large, "2026-12-01", 8)
  for i, id in ipairs(days) do eq(large[tonumber((id:gsub("=", "")))]:sub(6, 7), "12", "December on day " .. i) end

  -- One that is written down changes nothing about today, or about the days before it.
  local before = M.turn(album(large), "2026-12-23").id
  for _, day in ipairs({ "2026-08-01", "2025-12-05", "2019-05-05" }) do
    local more = album(large)
    more[#more + 1] = { id = 900, day = day, join = D.days("2026-12-23"), rank = 1 }
    eq(M.turn(more, "2026-12-23").id, before, "still the same one after one of " .. day)
  end
  -- One of yesterday that could not be shown yesterday, as it was not there yet.
  local late = album(large)
  late[#late + 1] = { id = 901, day = "2024-12-21", join = D.days("2026-12-22"), rank = 1 }
  eq(M.turn(late, "2026-12-23").id, 901, "comes a little late")
  -- Five of one day: the strip has room for four, and the fifth is there on the next day.
  local many = album({ "2025-12-22", "2025-12-22", "2025-12-22", "2025-12-22", "2025-12-22" })
  eq(M.turn(many, "2026-12-23").id .. tostring(M.turn(many, "2026-12-22")), "1nil", "one that had no room")
  -- The link at the top of Today and the card say the same.
  for match, want in pairs({ day = "On this day, 1 year ago", week = "This week, 1 year ago", month = "In December, 1 year ago", album = "From the album" }) do
    eq(M.back_title(match, "2025-12-20", "2026-12-22"), want, "called " .. match)
  end
  eq(M.back_title("month", "2025-12-31", "2026-12-01"), "In December, 1 year ago", "by the years, and not by the months")
  -- 29 February.
  eq(M.turn(album({ "2024-02-29" }), "2027-02-28"), nil, "its day is the 28th in other years")
  eq(M.turn(album({ "2024-02-29" }), "2027-02-20"), nil, "for which it waits")

  -- Hers first, then what is about all of them, then photos with words, then those without.
  eq(M.turn(album({ "2024-03-01" }), "2026-10-02"), nil, "and one alone does not come daily")
  local mixed = album({ "2026-05-01", "2026-05-02", "2026-05-03", "2026-05-04" })
  for i, e in ipairs(mixed) do e.rank = 5 - i end
  local order = {}
  for n = 1, 6 do local e = M.turn(mixed, D.add("2026-09-30", n)) order[n] = e and e.id or "-" end
  eq(table.concat(order, " "), "4 3 2 1 - -", "one after the other")
  -- A photo that stood beside the memory of its day does not come by itself on the next one.
  local pair = album({ "2026-05-01", "2026-05-01 photo" })
  eq(M.turn(pair, "2026-10-01").id .. tostring(M.turn(pair, "2026-10-02")), "1nil", "seen with it")
  eq(M.turn({}, "2026-10-02"), nil, "nothing in an empty album")
end

-- "Summer 2023" has no day to come back on, also not through a photo that got its day from it.
do
  local env = { tax = { groups = {}, notes = { memory = 1 }, resources = { photo = 2, keepsake = 3 } }, today = "2026-07-15", query = {}, people = {} }
  local about = "Summer 2023"
  _G.mah = { html_escape = function(s) return s end, log = function(_, _, e) error(e.error) end, db = { mrql_query = function(q)
    if q:find("^type = note") and not q:find("groups COUNT", 1, true) then return { items = { { id = 8, name = "Boats", meta = { date = "2023-07-15", day_words = about } } } } end
    if q:find("GROUP BY id, notes", 1, true) then return { rows = { { id = 80, notes = "Boats", name = "a.jpg", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = "2023-07-15" } } } end
    return { items = {}, rows = {} }
  end } }
  eq(M.look_back(env), nil, "it does not come back on 15 July")
  about = "Christmas 2023"
  eq(#M.look_back(env).entries, 1, "a feast does")
end

-- What is of this day stands before what a photo of it brings back, and how old they were is told of that photo.
do
  local env = { tax = { groups = {}, notes = { memory = 1 }, resources = { photo = 2, keepsake = 3 } }, today = TODAY, query = {}, people = { { id = 4, name = "Theo Example", short = "Theo", birthday = "2020-08-21" } } }
  _G.mah = { html_escape = function(s) return s end, log = function(_, _, e) error(e.error) end, db = { mrql_query = function(q)
    if q:find("resources = 80", 1, true) then return { items = { { id = 9, name = "Then and now", ownerId = 4, meta = { date = "2026-12-01" } } } } end
    if q:find("^type = note") and not q:find("groups COUNT", 1, true) then return { items = { { id = 8, name = "The moon follows us", ownerId = 4, meta = { date = "2023-12-22" } } } } end
    if q:find("GROUP BY id, notes", 1, true) then
      return { rows = { { id = 80, notes = "Then and now", name = "a.jpg", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = "2025-12-22" },
        { id = 81, name = "First snow", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = "2024-12-22" } } }
    end
    return { items = {}, rows = {} }
  end } }
  local back, names = M.look_back(env), {}
  for i, e in ipairs(back.entries) do names[i] = e.name end
  eq(table.concat(names, ", "), "First snow, The moon follows us, Then and now", "its own years first")
  local section = M.then_html(back, env)
  truthy(section:find("Then and now</a></p><p class=\"fh-memory__by\"><span class=\"fh-memory__who\">Theo, 5</span> <span aria-hidden=\"true\">·</span> <span>photo from Mon 22 Dec 2025</span>", 1, true), "five on the photo, and six on the day of the memory: " .. section)
  truthy(M.hub_section(env):find('alt="" loading="lazy" decoding="async"><span class="fh%-thenline__words">Then and now</span><span>2025</span>'), "the small pictures have their words: " .. M.hub_section(env))
end

-- The days of a holiday, when its day is one of its photos' --------------------------------------
do
  local function trip(day, taken, more)
    local m = { kind = "memory", stream = 1, id = 1, day = day, name = "By the lake", photos = {} }
    for i, d in ipairs(taken) do m.photos[i] = { id = i, taken = d, content_type = "image/jpeg" } end
    for k, v in pairs(more or {}) do m[k] = v end
    return m
  end
  local function told(m, today)
    local first, last = M.stretch(m)
    return first and (M.stretch_html(first, last, today or TODAY):gsub("<[^>]+>", "")) or "one day"
  end
  eq(told(trip("2025-08-09", { "2025-08-09", "2025-08-04", "2025-08-06" })), "4 to 9 Aug 2025", "of a month")
  eq(told(trip("2025-08-09", { "2025-08-09", "2025-07-27" })), "27 Jul to 9 Aug 2025", "of two")
  eq(told(trip("2025-01-02", { "2024-12-28", "2025-01-02" })), "28 Dec 2024 to 2 Jan 2025", "over New Year")
  eq(told(trip("2025-08-09", { "2025-08-04", "2025-08-09" }), "2025-08-09"), "4 to 9 Aug", "without the year where the others have none")
  eq(told(trip("2025-08-09", { "2025-08-09", "2025-08-09" })), "one day", "all from one day")
  eq(told(trip("2025-08-10", { "2025-08-04", "2025-08-09" })), "one day", "a day that no photo has is hers")
  eq(told(trip("2025-08-09", { "2025-08-04", "2025-08-09" }, { own_day = true })), "one day", "and so is one she gave it")
  eq(told(trip("2025-08-09", { "2012-08-09", "2025-08-08", "2025-08-09" })), "8 to 9 Aug 2025", "an old photo is no part of it")
  -- Three weeks away: the first of its days is no other time.
  local long = trip("2025-08-25", { "2025-08-01", "2025-08-12", "2025-08-25" })
  eq(told(long) .. tostring(M.other_time(long.photos[1], long)), "1 to 25 Aug 2025nil", "no photo of it is from another time")
end

-- On this day: a year stands once, in its place, and a day of a holiday is no other day -----------
do
  local env = { tax = { groups = {}, notes = { memory = 1 }, resources = { photo = 2, keepsake = 3 } }, today = TODAY, query = {}, people = {} }
  local asked = 0
  _G.mah = { html_escape = function(s) return s end, log = function(_, _, e) error(e.error) end, db = { mrql_query = function(q)
    asked = asked + 1
    if q:find("resources = 80", 1, true) then return { items = { { id = 9, name = "In the snow", meta = { date = "2025-12-27" } } } } end
    if q:find("^type = note") then return { items = {} } end
    local function shot(id, notes, day) return { id = id, notes = notes, name = "a" .. id .. ".jpg", contentType = "image/jpeg", category = 2, ["meta.taken_on"] = day } end
    -- All photos of the holiday are asked for once it is known which one it is.
    if q:find("notes = 9", 1, true) then return { rows = { shot(82, "In the snow", "2025-12-27"), shot(80, "In the snow", "2025-12-22"), shot(83, "In the snow", "2025-12-18") } } end
    if q:find("GROUP BY id, notes", 1, true) then return { rows = { shot(80, "In the snow", "2025-12-22"), shot(81, nil, "2023-12-22"), shot(84, nil, "2024-12-22") } } end
    return { items = {}, rows = {} }
  end } }
  local back = M.look_back(env)
  eq(back.entries[#back.entries].name, "In the snow", "what a photo brings back is the last entry")
  local text = M.then_html(back, env):gsub("<[^>]+>", " "):gsub("%s+", " ")
  local one, two, three = text:find("1 year ago", 1, true), text:find("2 years ago", 1, true), text:find("3 years ago", 1, true)
  truthy(one and two and three and one < two and two < three, "the newest year first: " .. text)
  truthy(text:find("18 to 27 Dec 2025", 1, true), "its days: " .. text)
  eq(text:find("photo from", 1, true), nil, "and no second date beside them")
end

-- The line on the Week page leaves nothing out without a word ------------------------------------
do
  local env = { tax = { groups = {}, notes = { memory = 1 }, resources = { photo = 2, keepsake = 3 } }, today = TODAY, query = {}, people = {} }
  local items = {}
  _G.mah = { html_escape = function(s) return s end, log = function(_, _, e) error(e.error) end, db = { mrql_query = function(q)
    return { items = q:find("^type = note") and items or {}, rows = {} }
  end } }
  for i, day in ipairs({ "2021-12-24", "2025-12-22", "2023-12-24", "2022-12-21", "2024-12-23" }) do items[i] = { id = i, name = "Told " .. i, meta = { date = day } } end
  local line = M.week_line(env, "2026-12-21")
  eq((line:gsub("<[^>]+>", "")), "From this week in other years: Told 2 (2025), Told 5 (2024), Told 3 (2023) and 2 more.", "the newest first, and how many more")
  truthy(line:find("to=2022%-12%-21#note%-4\">2 more</a>"), "which lead to the first of them: " .. line)
  items[5], items[4] = nil, nil
  eq(M.week_line(env, "2026-12-21"):find("more", 1, true), nil, "three have room")
end

-- Rows of pictures on paper ------------------------------------------------------------------------
do
  local function shape(kinds, lead)
    local photos, out = {}, {}
    for i = 1, #kinds do
      local k = kinds:sub(i, i)
      photos[i] = k == "l" and { width = 4000, height = 3000, k = k } or k == "p" and { width = 3000, height = 4000, k = k } or { k = k }
    end
    for i, row in ipairs(M.rows(photos, lead)) do
      out[i] = ""
      for _, p in ipairs(row) do out[i] = out[i] .. p.k end
    end
    return table.concat(out, " ")
  end
  eq(shape("", true) .. shape("l", true) .. shape("p"), "lp", "none, or one alone")
  eq(shape("lpl", true), "l pl", "a wide one large, then both beside each other")
  eq(shape("ppppp", true), "pp ppp", "two upright ones for one wide one")
  eq(shape("pl", true) .. " " .. shape("ll", true) .. " " .. shape("lp"), "pl ll lp", "two stand side by side")
  eq(shape("ppp", true) .. " " .. shape("plpl", true) .. " " .. shape("llll", true), "p pp pl pl ll ll", "up to four take two rows")
  eq(shape("lpplplll"), "lp pl pl ll", "no row with a hole")
  eq(shape("??"), "??", "a size nobody knows is an ordinary one")
  local many, seen = string.rep("lpp", 20), 0
  local rows = shape(many, true)
  for row in rows:gmatch("%a+") do seen = seen + #row end
  eq(seen, 60, "each of them once")
end

-- The pictures beside the words on Today: other years first, each year once, then the rest ----------
do
  local function photo(id, day) return { kind = "photo", id = id, day = day, name = "p" .. id .. ".jpg", content_type = "image/jpeg", stream = 2 } end
  local main = { kind = "memory", id = 1, day = "2023-12-21", name = "A saying", stream = 1 }
  local list = { main, photo(2, "2023-12-21"), photo(3, "2022-12-21"), photo(4, "2022-12-21"), photo(5, "2020-12-21"),
    { kind = "photo", id = 6, day = "2019-12-21", name = "a.pdf", content_type = "application/pdf", stream = 2 } }
  local ids = {}
  for _, e in ipairs(M.beside(list, main)) do ids[#ids + 1] = e.id end
  eq(table.concat(ids, ","), "3,5,4", "one of each other year, then a second one; no file without a picture")
  eq(#M.beside({ main }, main), 0, "nothing beside a single entry")
  -- Beside a picture one place is for what somebody said.
  ids = {}
  for _, e in ipairs(M.beside({ photo(2, "2023-12-21"), photo(3, "2022-12-21"), photo(4, "2021-12-21"), photo(5, "2020-12-21"), main }, photo(9, "2024-12-21"))) do ids[#ids + 1] = e.id end
  eq(table.concat(ids, ","), "2,3,1", "two pictures and the saying")
end

-- Saving and changing, on a small library ---------------------------------------------------------
do
  local P = dofile("tests/lua/jsonparse.lua")
  local tax = { groups = { person = 1 }, notes = { memory = 9 }, resources = { photo = 2, keepsake = 3 }, default_resource_category = 1 }
  local people = {
    { id = 3, name = "Lena Example", short = "Lena", birthday = "2015-05-02" }, { id = 4, name = "Theo Example", short = "Theo", birthday = "2020-08-21" },
  }
  local env = { tax = tax, today = TODAY, people = people }
  -- Tables, not locals: the host's Lua loses what is assigned to an outer local after an error.
  local lib, ids = { note = {}, resource = {}, group = {} }, { next = 100 }
  local db = {}
  local function named(id)
    for _, p in ipairs(env.people) do if p.id == id then return p.name end end
    return "Lake Holiday"
  end
  local function linked(row)
    local out = {}
    for id in pairs(row.groups) do out[#out + 1] = id end
    table.sort(out)
    return out
  end
  function db.mrql_query(q)
    local kind = q:match("^type = (%a+)")
    local note = tonumber((q:match(" AND notes = (%d+)")))
    local items, rows = {}, {}
    if note then
      if kind == "group" then
        for _, id in ipairs(linked(lib.note[note])) do items[#items + 1] = { id = id } end
      else
        for _, id in ipairs(lib.note[note].resources) do items[#items + 1] = lib.resource[id] end
      end
      return { items = items }
    end
    local owner = tonumber((q:match("%(owner = (%d+)")))
    if owner then
      for _, one in pairs(lib.resource) do if one.ownerId == owner then items[#items + 1] = one end end
      return { items = items }
    end
    local holds = tonumber((q:match("^type = note AND noteType = 9 AND resources = (%d+)")))
    if holds then
      for _, one in pairs(lib.note) do
        for _, id in ipairs(one.noteTypeId == 9 and one.resources or {}) do if id == holds then items[#items + 1] = one end end
      end
      table.sort(items, function(a, b) return a.id < b.id end)
      return { items = items }
    end
    -- The calendar, where a test asks for it.
    if lib.calendar and kind == "group" and q:find("category = 5", 1, true) and not q:find("id = ", 1, true) then
      for _, one in pairs(lib.group) do if one.categoryId == 5 then items[#items + 1] = one end end
      return { items = items }
    end
    local hash = q:match('^type = resource AND hash = "(%x+)"$')
    if hash then
      for _, one in pairs(lib.resource) do if one.hash == hash then items[#items + 1] = one end end
      return { items = items }
    end
    local film = q:find("contentType ~ \"video/*\"", 1, true)
    local group = tonumber((q:match(" groups = (%d+)")))
    for id in q:gmatch("id = (%d+)") do
      local row = lib[kind][tonumber(id)]
      local category = tonumber((q:match("^type = resource AND category = (%d+)")))
      if row and (not film or row.contentType:find("^video/")) and (not category or row.resourceCategoryId == category) and (not group or row.groups[group]) then
        items[#items + 1] = row
        for _, g in ipairs(linked(row)) do rows[#rows + 1] = { id = row.id, groups = named(g) } end
      end
    end
    return { items = items, rows = rows }
  end
  local function patch(kind)
    return function(id, o)
      local row = lib[kind][id]
      if o.meta then row.meta = P.decode(o.meta) end
      if o.owner_id then row.ownerId = o.owner_id ~= 0 and o.owner_id or nil end
      row.name, row.description = o.name or row.name, o.description or row.description
      row.resourceCategoryId = o.resource_category_id or row.resourceCategoryId
      return { id = id }
    end
  end
  db.patch_note, db.patch_resource, db.patch_group = patch("note"), patch("resource"), patch("group")
  function db.create_note(o)
    ids.next = ids.next + 1
    local groups = {}
    for _, id in ipairs(o.groups or {}) do groups[id] = true end
    lib.note[ids.next] = { id = ids.next, noteTypeId = o.note_type_id, name = o.name, description = o.description, ownerId = o.owner_id,
      meta = P.decode(o.meta), groups = groups, resources = o.resources or {} }
    return { id = ids.next }
  end
  function db.create_group(o)
    ids.next = ids.next + 1
    lib.group[ids.next] = { id = ids.next, categoryId = o.category_id, name = o.name, ownerId = o.owner_id, meta = P.decode(o.meta), groups = {} }
    return { id = ids.next }
  end
  function db.get_group(id) return { id = id } end
  function db.delete_group(id) lib.group[id] = nil return true end
  function db.get_resource(id)
    local row, notes, groups = lib.resource[id], {}, {}
    for n, one in pairs(lib.note) do
      for _, r in ipairs(one.resources) do if r == id then notes[#notes + 1] = { id = n, name = one.name } end end
    end
    for g in pairs(row.groups) do groups[#groups + 1] = { id = g } end
    return { id = id, tags = row.tags, notes = #notes > 0 and notes or nil, groups = #groups > 0 and groups or nil }
  end
  function db.delete_note(id) lib.note[id] = nil return true end
  function db.get_note(id) return { id = id, blocks = lib.note[id].blocks or {}, tags = {} } end
  function db.add_groups(kind, id, more) for _, g in ipairs(more) do lib[kind][id].groups[g] = true end return true end
  function db.remove_groups(kind, id, more) for _, g in ipairs(more) do lib[kind][id].groups[g] = nil end return true end
  function db.add_resources_to_note(id, more) for _, r in ipairs(more) do table.insert(lib.note[id].resources, r) end return true end
  function db.remove_resources_from_note(id, more)
    local keep = {}
    for _, r in ipairs(lib.note[id].resources) do
      local out = false
      for _, x in ipairs(more) do out = out or x == r end
      if not out then keep[#keep + 1] = r end
    end
    lib.note[id].resources = keep
    return true
  end
  H.transactions(db, lib, { "note", "resource", "group" })
  local no_kv = { get = function() end, list = function() return {} end, set = function() end, delete = function() end }
  _G.mah = { db = db, kv = no_kv, html_escape = function(s) return s end, json = { encode = FH.json.encode, decode = P.decode } }
  local function photo(id, o)
    o.id, o.contentType, o.groups, o.meta = id, o.contentType or "image/jpeg", o.groups or {}, o.meta or {}
    o.resourceCategoryId, o.name = o.resourceCategoryId or 2, o.name or "IMG_1"
    lib.resource[id] = o
    return o
  end
  local function run(op, args)
    local ok, result = H.op(op, args, env)
    if ok then return result end
    return { error = type(result) == "table" and result.user or tostring(result) }
  end
  local function who(row) return tostring(row.ownerId) .. ":" .. table.concat(linked(row), ",") end
  local function note_of(result) return lib.note[tonumber((result.url:match("#note%-(%d+)$")))] end

  -- The day of the photos, which the browser read from the files.
  photo(10, {}) photo(11, {}) photo(12, {}) photo(13, {})
  local r = run("memory", { text = "Baking, Lena and Theo made a mess", person_ids = { "3", "4" }, resource_ids = { 10, 11, 12, 13 },
    taken = { ["10"] = "2024-12-03", ["11"] = "2024-12-05", ["12"] = "2024-12-05", ["13"] = "2030-01-01" } })
  local note = note_of(r)
  eq(r.message, "Memory about Lena and Theo saved, with 4 photos. Dated Thu 5 Dec 2024, like the photos.", "says whose, and the day of the photos")
  eq(note.meta.date, "2024-12-05", "the day of most of the photos")
  eq(lib.resource[10].meta.taken_on, "2024-12-03", "a photo keeps its own day")
  eq(lib.resource[13].meta.taken_on, "2024-12-05", "one from the future gets the memory's")
  eq(who(note) .. " " .. who(lib.resource[10]), "3:4 3:4", "the first person owns them, the other is among their groups")

  -- By hand wins for the memory only; an old picture of the library brings its day along.
  photo(14, { meta = { taken_on = "2023-07-01" }, ownerId = 3 })
  r = run("memory", { text = "By the sea", date = "2023-07-04", person_ids = { "4" }, resource_ids = { 14 } })
  eq(note_of(r).meta.date .. lib.resource[14].meta.taken_on, "2023-07-042023-07-01", "her day for the memory, its own for the photo")
  eq(who(lib.resource[14]), "3:4", "a second person joins the first")
  r = run("memory", { text = "By the sea again", resource_ids = { 14 } })
  eq(note_of(r).meta.date, "2023-07-01", "the day the library has, not today")
  eq(note_of(run("memory", { text = "Now" })).meta.date, TODAY, "without a photo it is today")
  eq(run("memory", { text = "x", date = "2027-02-01" }).error, "That day is still to come. Choose today or an earlier day.", "not in the future")
  -- One rule for the day, for the form and for the save.
  local function day(text, ...) return table.concat({ M.day_for(text, { ... }, TODAY) }, " ") end
  eq(day("", "2024-01-02", "2024-01-02", "2023-01-01"), "2024-01-02 photos", "the day of more than half of them")
  eq(day("", "2024-01-02", "2024-05-01"), "2024-05-01 latest", "split evenly: the latest")
  eq(day("", "2024-05-01", "2024-05-01", "2024-01-02", "2024-01-02", "2026-01-01"), "2024-05-01 later", "the latest of the two days with most, which is not the latest day")
  eq(day("", "2024-01-02", "2024-01-02", "2024-05-01", "2024-05-02"), "2024-01-02 most", "half of them, and no other day has as many")
  eq(day("Rain on Sunday", "2024-01-02", "2024-05-01"), "2026-12-20 words", "words settle what the photos do not")
  eq(day("Rain on Sunday", "2024-01-02"), "2024-01-02 photos", "but one photo knows better")
  eq(day("This morning in the rain", "2024-01-02", "2024-05-01"), TODAY .. " words", "today is a day as well")
  eq(day("We skated yesterday", "2024-01-02"), "2026-12-21 words", "a day said outright is not another year's photo")
  eq(day("We skated yesterday", "2026-12-20") .. day("We skated last Sunday", "2026-12-21"), "2026-12-21 words2026-12-20 words", "nor one of the day before")
  eq(day("We skated last night", TODAY), TODAY .. " photos", "a night has two days")
  eq(day("We skated today", "2026-12-21") .. day("We skated on 12.8.2025", "2025-08-13"), TODAY .. " words2025-08-12 words", "what is said counts")
  eq(day("Rain on Sunday", "2026-12-17") .. day("Rain on Sunday", "2026-12-13"), "2026-12-20 words2026-12-13 photos", "and of these weeks another day is no Sunday")
  eq(day("Fair on 12 August", "2024-08-12"), "2024-08-12 photos", "and the year")
  eq(day("Fair on 12 August", "2024-08-13") .. day("Fair on 31 December", "2025-01-01"), "2024-08-12 words2024-12-31 words", "of which the words say the day")
  eq(day("Fair on 12 August", "2024-02-02"), "2026-08-12 words", "not the season")
  eq(day("Beach day in August"), "2026-08-15 around August 2026", "a day of the last August")
  eq(day("Beach day in August", "2024-08-03"), "2024-08-03 photos", "and the photo's, when it is from one")
  eq(day("Beach day in August", "2024-08-03", "2024-08-04", "2026-10-01"), "2024-08-04 fits", "of several those that are, and it says so")
  eq(day("Beach day in August", "2026-10-01"), "2026-08-15 around August 2026", "and not one from October")
  eq(day("Christmas 2024 at Helga's", "2024-12-26") .. day("Christmas 2024 at Helga's", "2025-12-25"), "2024-12-26 photos2024-12-25 around Christmas 2024", "the year in the words counts")
  eq(day("summer 2023", "2023-06-30") .. day("2019", "2019-02-03"), "2023-06-30 photos2019-02-03 photos", "a season and a year")
  photo(17, {}) photo(18, {})
  local apart = { ["17"] = "2023-05-01", ["18"] = "2024-05-01" }
  r = run("memory", { text = "Now", resource_ids = { 17, 18 }, taken = apart })
  eq(r.message, "Memory about all of you saved, with 2 photos. Dated Wed 1 May 2024, the latest day of the photos.", "photos of different days: the latest, and it says so")
  eq(lib.resource[17].meta.taken_on .. lib.resource[18].meta.taken_on, "2023-05-012024-05-01", "and keep their own")
  -- What the form showed is what is saved: a day that the library only guessed for an undated
  -- picture does not outvote the one the browser read.
  photo(40, { meta = { taken_on = TODAY } }) photo(41, {})
  local mixed = { text = "One of the two knows", resource_ids = { 41, 40 }, taken = { ["41"] = "2026-08-17" }, photo_days = { "2026-08-17" } }
  local shown = { title = mixed.text, date = TODAY }
  M.read_line(shown, {}, { photo_days = "2026-08-17" }, env)
  r = run("memory", mixed)
  eq(shown.date .. " " .. note_of(r).meta.date, "2026-08-17 2026-08-17", "the date of the form is the date that is saved")
  eq(run("memory", { text = "x", date = "2026-08-01" }).message, "Memory about all of you saved. Dated Sat 1 Aug.", "a day set by hand is named as well")
  -- The browser looked and found no day: then today was shown, and that is saved.
  eq(note_of(run("memory", { text = "Nobody knows when", resource_ids = { 14 }, photo_days = {} })).meta.date, TODAY, "what was shown, and not what only the library knows")
  lib.resource[14].hash = ("ab"):rep(20)
  eq(M.day_by_hash(env, ("AB"):rep(20)) .. tostring(M.day_by_hash(env, ("cd"):rep(20))) .. tostring(M.day_by_hash(env, '" OR id > 0')), "2023-07-01nilnil", "which the form can ask for")
  r = run("memory", { text = "Skiing in February 2024" })
  eq(note_of(r).name .. "|" .. r.message, "Skiing in February 2024|Memory about all of you saved. Dated “February 2024”, because your words name no day.", "the words stay, and nobody is told a day that is not known")
  eq(note_of(r).meta.day_words .. " " .. note_of(r).meta.date, "February 2024 2024-02-15", "with one that puts it in its place")
  -- Her own day takes the place of it, and Undo brings it back.
  local skiing = r.memory
  r = run("memory_edit", { id = skiing, date = "2024-02-11" })
  eq(tostring(lib.note[skiing].meta.day_words) .. " " .. lib.note[skiing].meta.date, "nil 2024-02-11", "her own day")
  run(r.undo.op, r.undo)
  eq(lib.note[skiing].meta.day_words, "February 2024", "undone")
  for words, want in pairs({ ["in summer 2023"] = "Summer 2023", ["last summer"] = "Summer 2026", ["2019"] = "2019", ["Easter 2024"] = "Easter 2024", ["at the weekend"] = "nil" }) do
    eq(tostring(select(3, M.day_for("Boats " .. words, {}, TODAY))), want, "called so: " .. words)
  end

  -- The words name the day, unless a photo or she does.
  r = run("memory", { text = "Remember when Theo rode without stabilisers on Sunday" })
  eq(note_of(r).name .. " " .. note_of(r).meta.date, "Theo rode without stabilisers 2026-12-20", "the day in her words, which goes to the card, and all of them but the remember")
  eq(r.message, "Memory about all of you saved. Dated Sun 20 Dec, from your words.", "and says so")
  eq(note_of(run("memory", { text = "Rain on Sunday", resource_ids = { 17 } })).meta.date, "2023-05-01", "a photo knows better")
  eq(note_of(run("memory", { text = "Rain on Sunday", date = "2026-12-01", resource_ids = { 17 } })).meta.date, "2026-12-01", "and she best")

  -- A file that is no picture is left out, the rest is saved, and it goes again if it is new.
  photo(15, { contentType = "text/plain", name = "notes.txt" }) photo(19, { contentType = "application/octet-stream", name = "broken.jpg" }) photo(21, {})
  r = run("memory", { text = "x", resource_ids = { 15, 19, 21 }, fresh = { 19, 21 }, left_out = { "bad.png" } })
  eq(r.message, "Memory about all of you saved, with its photo. bad.png, notes.txt, broken.jpg are not pictures and were left out.", "the good one is saved")
  eq(table.concat(r.drop, " ") .. "", "19", "only what this save brought is deleted")
  local ok, refused = H.op("memory", { text = "", resource_ids = { 19 }, fresh = { 19 } }, env)
  eq(ok, false, "nothing is left of it")
  eq(refused.user .. " " .. refused.drop[1], "broken.jpg is not a picture and was left out. Write a few words, or choose a photo. 19", "says why, and deletes it")

  -- The undo of a save: new photos go, old ones are as they were, used ones stay.
  photo(22, {}) photo(23, { resourceCategoryId = 1, name = "Old" }) photo(24, {}) photo(25, { ownerId = 4, meta = { taken_on = "2020-01-01" } })
  r = run("memory", { text = "Wrong photo", person_ids = { "3" }, resource_ids = { 22, 23, 24, 25 }, fresh = { 22, 24 } })
  eq(who(lib.resource[23]) .. lib.resource[23].resourceCategoryId .. lib.resource[23].meta.taken_on, "3:22020-01-01", "an old picture is filed")
  table.insert(lib.note[note.id].resources, 24)
  r = run("memory_unsave", r.undo)
  eq(table.concat(r.drop, " ") .. "", "22", "only the new one that is nowhere else")
  eq(r.message, "Removed again, with its photo. 3 photos stay: they were in the library before, or are used elsewhere.", "and says what stays")
  eq(who(lib.resource[23]) .. lib.resource[23].resourceCategoryId .. tostring(lib.resource[23].meta.taken_on), "nil:1nil", "the old picture is as it was")
  eq(who(lib.resource[25]) .. lib.resource[25].meta.taken_on, "4:2020-01-01", "and so is the one that had its own")
  db.remove_resources_from_note(note.id, { 24 })
  photo(26, {})
  r = run("memory", { text = "", resource_ids = { 26 }, fresh = { 26 } })
  eq(r.offer.op.photos[1].id, 26, "photos alone offer to say more")
  r = run("memory_unsave", r.undo)
  eq(r.message .. r.drop[1], "1 photo removed again.26", "photos alone can be undone")

  -- The capture box.
  local read = { title = "Lena and Theo built a boat", date = TODAY, person_id = 3 }
  M.read_line(read, {}, { photo_days = "2024-05-01" }, env)
  eq(M.names(read.about) .. " " .. read.date, "Lena and Theo 2024-05-01", "everybody named, on the photo's day")
  read = { title = "Lena and Theo built a boat", date = TODAY }
  M.read_line(read, { person_id = true }, {}, env)
  eq(#read.about, 0, "nobody when she chose Everyone")

  read = { title = "Lena and Theo built a boat yesterday", date = TODAY }
  M.read_line(read, { person_ids = true }, { person_ids = "4,3", photo_days = "2024-05-01" }, env)
  eq(M.names(read.about) .. " " .. read.date .. " " .. read.title .. "|" .. read.left_out .. "|" .. read.full, "Theo and Lena 2026-12-21 Lena and Theo built a boat|yesterday|Lena and Theo built a boat yesterday",
    "whom she ticked, and the day she names")
  read = { title = "Lena and Theo built a boat" }
  M.read_line(read, { person_ids = true }, { person_ids = "" }, env)
  eq(#read.about, 0, "nobody is ticked")

  -- From the capture box: photos without a word, and a to-do that is a memory after all.
  photo(42, {})
  local wordless = { text = "", resource_ids = { 42 }, fresh = { 42 }, photo_days = { "2024-05-01" }, taken = { ["42"] = "2024-05-01" } }
  r = run("capture", wordless)
  eq(r.message .. r.offer.label, "1 photo added to the album. Dated Wed 1 May 2024.Say more about it", "words are not needed")
  wordless.fresh = nil
  r = run("capture", wordless)
  eq(r.message .. tostring(r.undo), "That photo is in the album already, on Wed 1 May 2024.nil", "one that is there already is not added")
  photo(43, {})
  r = run("capture", { text = "", resource_ids = { 42, 43 }, fresh = { 43 } })
  eq(r.message, "1 photo added, 1 was there already. One has no date: put on 1 May 2024.", "and is told from a new one")
  -- What is there already has its day, and is not counted once more.
  photo(45, { meta = { taken_on = "2025-07-01" } }) photo(46, {}) photo(47, {})
  r = run("capture", { text = "", resource_ids = { 45, 46, 47 }, fresh = { 46, 47 }, photo_days = { "2025-07-01", "2026-12-20" }, taken = { ["46"] = "2026-12-20" } })
  eq(r.message .. r.offer.choices[1].label .. #r.offer.choices[1].op.photos, "2 photos added, 1 was there already. One has no date: put on 20 Dec.Change1", "each photo once")
  -- A time in the words is when it was, and no event of today.
  photo(44, {})
  r = run("capture", { text = "School play 18:00", resource_ids = { 44 }, fresh = { 44 }, photo_days = { "2024-05-01" }, taken = { ["44"] = "2024-05-01" } })
  eq(note_of(r).name .. note_of(r).meta.date .. r.offer.label, "School play 18:002024-05-01Make it a to-do", "a memory of the photo's day")
  eq(run("capture", { text = "", kind = "memory", touched = "kind" }).error, "Type a few words first.", "but something is")
  tax.notes.todo = 10
  r = run("capture", { text = "Theo has a small robot" })
  eq(r.message .. " " .. r.offer.label, "To-do “Theo has a small robot” added under “To do, no date yet”. Make it a memory", "offered")
  local todo = ids.next
  r = run("to_memory", r.offer.op)
  eq(lib.note[todo], nil, "the to-do is gone")
  eq(note_of(r).name .. who(note_of(r)) .. r.message, "Theo has a small robot4:Memory about Theo saved.", "the same words, as a memory of his")
  local made = ids.next
  run("undo_all", r.undo)
  eq(lib.note[made], nil, "the undo takes the memory")
  eq(lib.note[ids.next].name .. lib.note[ids.next].noteTypeId .. tostring(lib.note[ids.next].ownerId), "Theo has a small robot10nil", "and brings the to-do back")
  eq(run("capture", { text = "Sort the cellar" }).offer, nil, "a job is not asked")
  -- With a day that may be the one that has been, too: then the memory has that one.
  r = run("capture", { text = "snow castle in the garden Sunday" })
  eq(r.offer and r.offer.label, "Make it an event", "a dated one may take place")
  local moment = r.offer.choices[#r.offer.choices]
  eq(moment.label, "Make it a memory", "or have been")
  r = run("to_memory", moment.op)
  eq(note_of(r).name .. note_of(r).meta.date, "snow castle in the garden Sunday2026-12-20", "with the words as they were typed")
  -- From the menu of a to-do: its name and notes, whose it was, and its day when that has come.
  local menu = {}
  for i, due in ipairs({ "2026-12-19", "2026-12-30" }) do
    ids.next = ids.next + 1
    lib.note[ids.next] = { id = ids.next, name = "Second tooth is out", description = "In an apple.", noteTypeId = 10, ownerId = 4, groups = {}, resources = {}, meta = { due = due, status = "open" } }
    local id = ids.next
    r = run("to_memory", { id = id })
    menu[i] = note_of(r).name .. "|" .. note_of(r).description .. "|" .. who(note_of(r)) .. "|" .. note_of(r).meta.date .. "|" .. tostring(lib.note[id])
    run("undo_all", r.undo)
    eq(lib.note[ids.next].name .. lib.note[ids.next].noteTypeId .. lib.note[ids.next].meta.due, "Second tooth is out10" .. due, "and back")
  end
  eq(menu[1], "Second tooth is out|In an apple.|4:|2026-12-19|nil", "on the day it was on")
  eq(menu[2], "Second tooth is out|In an apple.|4:|" .. TODAY .. "|nil", "and today, when that is still to come")

  -- The photo of a card or a letter goes with the entry, and not into the album.
  photo(50, {})
  r = run("capture", { text = "Sort the cellar", resource_ids = { 50 }, fresh = { 50 } })
  todo = ids.next
  eq(r.message .. #lib.note[todo].resources .. lib.resource[50].resourceCategoryId, "To-do “Sort the cellar” added under “To do, no date yet”, with its photo.11", "a to-do holds it, as a file and not as a family photo")
  eq(tostring(run("photos_delete", { ids = { 50 } }).error), "This photo belongs to the note “Sort the cellar”, so it was not deleted. Take it out there first.", "safe there")
  local gone = run("delete", { carrier = "todo", id = todo })
  eq(gone.message .. gone.offer.label, "Removed Sort the cellar. Its photo stays in the library.Delete the photo too", "the to-do goes without it")
  truthy(gone.offer.op.ask:find("^Delete 1 photo for good%?"), "asked before that")
  run("recreate", gone.undo)
  eq(lib.note[ids.next].resources[1], 50, "and has it again after the undo")
  r.undo.ids = { ids.next }
  r = run("entry_unsave", r.undo)
  eq(r.message .. r.drop[1] .. tostring(lib.note[ids.next]), "Removed again, with its photo.50nil", "the undo takes both")
  photo(51, { ownerId = 3 })
  r = run("capture", { text = "Sort the cellar", resource_ids = { 51 } })
  eq(#run("entry_unsave", r.undo).drop .. lib.resource[51].resourceCategoryId .. lib.resource[51].ownerId, "023", "one of the album stays there")
  photo(52, {}) tax.groups.event = 5
  r = run("capture", { text = "Dentist Friday 15:30", kind = "event", touched = "kind", resource_ids = { 52 }, fresh = { 52 } })
  local event = lib.resource[52].ownerId
  eq(r.message, "Event “Dentist” added, Fri 25 Dec 15:30, with its photo.", "an event owns it")
  eq(lib.group[event].name .. lib.resource[52].resourceCategoryId, "Dentist1", "")
  eq(#run("entry_unsave", r.undo).drop .. tostring(lib.group[event]), "1nil", "and takes it along")
  -- What else the line changed is undone together with the photo, and the photo is deleted then as well.
  do
    lib.calendar = true
    -- (Every request reads the calendar anew.)
    local function read_anew() env.free_days, env.away_rows = nil, nil end
    read_anew()
    lib.group[90] = { id = 90, categoryId = 5, name = "School holidays", meta = { date = "2027-02-01", ends_on = "2027-02-05" }, groups = {} }
    lib.group[91] = { id = 91, categoryId = 5, name = "Judo", ownerId = 4, meta = { date = "2026-12-25", repeats = "weekly", school_days = true }, groups = {} }
    photo(57, {}) photo(58, {})
    r = run("capture", { text = "Theo: Choir 15:00", kind = "event", repeats = FH.actions.SCHOOL_DAYS, touched = "kind repeats", resource_ids = { 57 }, fresh = { 57 } })
    local choir = lib.resource[57].ownerId
    eq(tostring(r.message or r.error):match("with its photo") .. " " .. tostring(lib.group[90].meta.skipped), "with its photo group:" .. choir .. " 2027-02-01 2027-02-02 2027-02-03 2027-02-04 2027-02-05", "the holidays remember it")
    r = run("undo_all", r.undo)
    eq(tostring(r.message or r.error) .. table.concat(r.drop or {}) .. tostring(lib.group[choir]) .. tostring(lib.group[90].meta.skipped), "Undone.57nilnil", "and forget it, and the new photo goes")
    read_anew()
    r = run("capture", { text = "No school on Friday 15 January", resource_ids = { 58 }, fresh = { 58 } })
    eq(lib.group[91].meta.skips, "2027-01-15", tostring(r.message or r.error))
    r = run("undo_all", r.undo)
    eq(tostring(r.message or r.error) .. table.concat(r.drop or {}) .. tostring(lib.group[91].meta.skips), "Undone.58nil", "the lesson is on again")
    lib.group[90], lib.group[91], lib.calendar = nil, nil, nil
    read_anew()
  end
  -- A photo that comes to an entry which is there already (op entry_add), and goes from it again.
  do
    lib.group[92] = { id = 92, categoryId = 5, name = "Zoo", meta = { date = "2026-12-25" }, groups = {} }
    lib.note[93] = { id = 93, noteTypeId = 10, name = "Pay the trip", meta = { status = "open" }, groups = {}, resources = {} }
    photo(59, {}) photo(60, { ownerId = 3 }) photo(61, {}) photo(62, { contentType = "application/pdf", name = "letter.pdf" }) photo(63, { ownerId = 92 })
    r = run("entry_add", { carrier = "event", id = 92, resource_ids = { 59, 60, 62, 63 }, fresh = { 59, 62 } })
    eq(r.message, "Added to “Zoo”: 2 photos. letter.pdf is not a picture and was left out.", "said, without the one it had")
    eq(lib.resource[59].ownerId .. " " .. lib.resource[60].ownerId .. " " .. tostring(lib.resource[60].groups[92]), "92 3 true", "the new one is its own, and that of somebody else stays with them")
    local none = run("entry_add", { carrier = "event", id = 92, resource_ids = { 63 } })
    eq(none.message .. tostring(none.undo), "“Zoo” has all of that already.nil", "it has that one")
    r = run("entry_unhold", r.undo)
    eq(table.concat(r.drop, ",") .. " " .. lib.resource[60].ownerId .. " " .. tostring(lib.resource[60].groups[92]) .. " " .. lib.resource[63].ownerId .. " " .. lib.group[92].name, "59 3 nil 92 Zoo", "the new one is deleted, the others are as before, and the entry stays")
    r = run("entry_add", { carrier = "todo", id = 93, text = "8 EUR.", resource_ids = { 61 }, fresh = { 61 } })
    eq(r.message .. #r.undo.ops .. r.undo.ops[2].op, "Added to “Pay the trip”: the details, its photo.2restore", "a to-do, the description behind it")
    lib.resource[61].tags = { { id = 1 } }
    r = run("undo_all", r.undo)
    eq(#(r.drop or {}) .. tostring(lib.note[93].description) .. tostring(mah.db.get_resource(61).notes), "0nil", "one that somebody has used since stays in the library")
    -- One letter about two things: what the first has got in this save stays with it.
    lib.group[92].categoryId, env.tax.groups.trip = 6, 6
    photo(65, {}) photo(66, { ownerId = 3 })
    M.put_with(env, "trip", 92, { 65, 66 }, { 65 })
    eq(tostring(lib.resource[65].meta.album) .. " " .. tostring(lib.resource[66].meta.album), "no nil", "the letter about a trip is not offered for the album")
    lib.group[92].categoryId, env.tax.groups.trip = 5, nil
    photo(64, {})
    FH.actions.atomic(function()
      M.put_with(env, "event", 92, { 64 }, { 64 })
      lib.group[94] = { id = 94, categoryId = 5, name = "Elternabend", meta = { date = "2026-12-28" }, groups = {} }
      M.put_with(env, "event", 94, { 64 }, { 64 })
    end, {}, env)
    eq(lib.resource[64].ownerId .. tostring(lib.resource[64].groups[94]), "92true", "and the second has it, too")
    -- Papers are no pictures: they are given to the entry as they are.
    local undo = M.put_with(env, "event", 92, { 62 }, { 62 })
    eq(lib.resource[62].ownerId .. tostring(M.put_with(env, "event", 92, { 62 }, {})), "92nil", "once")
    eq(run("entry_unhold", undo).drop[1], 62, "and taken again")
    eq(run("entry_unhold", { carrier = "person", id = 3, ids = { 60 } }).error, "That cannot be undone here.", "of nothing else")
    lib.group[92], lib.group[94], lib.note[93] = nil, nil, nil
  end
  -- The photo of a page of a cookbook is a recipe, and no memory.
  photo(54, {}) tax.notes.recipe, tax.notes.week_plan = 11, 12
  mah.db.query_notes = function(q) return { lib.note[tonumber((q.mrql:match("id = (%d+)")))] } end
  r = run("capture", { text = "Recipe lasagne", resource_ids = { 54 }, fresh = { 54 }, photo_days = { "2026-12-18" } })
  local cooked = ids.next
  eq(r.message, "Recipe saved: lasagne, with its photo. No ingredients yet.", "said with its photo")
  eq(lib.note[cooked].noteTypeId .. " " .. lib.note[cooked].resources[1] .. " " .. lib.resource[54].resourceCategoryId, "11 54 1", "which it holds, outside of the album")
  r = run("recipe_undo", r.undo)
  eq(r.message .. r.drop[1] .. tostring(lib.note[cooked]), "Removed again, with its photo.54nil", "the undo takes both")
  photo(55, {})
  r = run("capture", { text = "Recipe for apple pie: 4 apples, 200 g flour", resource_ids = { 55 } })
  eq(r.message:match("^[^:]+: [^.]+%.") .. #run("recipe_undo", r.undo).drop, "Recipe saved: apple pie, with its photo.0", "with ingredients, and a photo of the library stays there")
  photo(56, {})
  eq(note_of(run("capture", { text = "Recipe swap with the whole street in our little garden", resource_ids = { 56 } })).noteTypeId, 9, "a sentence is a memory")
  -- A photo that was taken for an appointment is one tap from the album, and back.
  photo(53, { meta = { taken_on = "2026-12-18" } })
  r = run("capture", { text = "Dentist Friday 15:30, Theo", resource_ids = { 53 }, fresh = { 53 }, photo_days = { "2026-12-18" } })
  event = lib.resource[53].ownerId
  local offered = {}
  for _, one in ipairs(r.offer.choices or { r.offer }) do offered[one.label] = one.op end
  truthy(offered["Make it a memory"], "offered beside who goes along")
  local as_memory = run("to_memory", offered["Make it a memory"])
  local row = note_of(as_memory)
  eq(row.meta.date .. who(row) .. tostring(lib.group[event]) .. lib.resource[53].resourceCategoryId .. who(lib.resource[53]), "2026-12-184:nil24:", "the event is a memory on the photo's day, and the photo one of the family's")
  run("undo_all", as_memory.undo)
  eq(tostring(lib.note[row.id]) .. lib.group[ids.next].name .. lib.group[ids.next].meta.date, "nilDentist2026-12-25", "and an event again")
  eq(run("entry_unsave", { carrier = "person", ids = { 3 } }).error, "That cannot be undone here.", "nothing else goes this way")
  eq(M.photo_hint("shopping", 1), "The shopping list keeps no photo, so this one is not saved. Choose To-do or Memory to keep it.", "said before it is saved")
  eq(M.photo_hint("event", 1) .. M.photo_hint("shopping", 0) .. M.photo_hint("memory", 1), "The photo is kept with it.", "and where it goes")

  -- A moment that was a job after all, and back.
  photo(53, {})
  r = run("capture", { text = "Theo built a boat", resource_ids = { 53 }, fresh = { 53 } })
  local boat = ids.next
  eq(lib.note[boat].noteTypeId .. " " .. r.offer.label, "9 Make it a to-do", "read as a moment, and asked")
  r = run("to_todo", r.offer.op)
  eq(tostring(lib.note[boat]) .. lib.note[ids.next].noteTypeId .. lib.note[ids.next].resources[1] .. lib.resource[53].resourceCategoryId, "nil10531", "its photo goes along")
  local job = ids.next
  run("undo_all", r.undo)
  eq(tostring(lib.note[job]) .. lib.note[ids.next].noteTypeId .. lib.note[ids.next].resources[1] .. lib.resource[53].resourceCategoryId, "nil9532", "and is in the album again")

  -- A photo joins a memory that is there, and keeps its own words.
  photo(54, { name = "Tooth gap", meta = { taken_on = "2026-12-19" } })
  local tooth = note_of(run("memory", { text = "Theo lost his first tooth", date = "2026-12-20" }))
  r = run("photos_join", { id = tooth.id, ids = { 54 } })
  eq(r.message .. #tooth.resources .. lib.resource[54].name, "1 photo put with “Theo lost his first tooth”.1Tooth gap", "one tap")
  truthy(run("photos_join", { id = tooth.id, ids = { 54 } }).error, "not twice")
  run("memory_back", r.undo)
  eq(#tooth.resources, 0, "undone")

  -- The panel: only what was sent changes, and its undo.
  local id = note.id
  photo(16, {})
  r = run("memory_edit", { id = id, resource_ids = { 16 }, taken = { ["16"] = "2024-12-04" } })
  eq(r.message, "1 photo added.", "says so")
  eq(#note.resources, 5, "a photo is added later")
  eq(note.meta.date .. lib.resource[16].meta.taken_on .. who(lib.resource[16]), "2024-12-052024-12-043:4", "with its own day and the memory's people")
  run("memory_back", r.undo)
  eq(#note.resources, 4, "and taken off again")

  r = run("memory_edit", { id = id, text = "Baking\nTheo made a mess", person_ids = { "4" }, date = "2024-12-06" })
  eq(note.name .. "|" .. note.description .. "|" .. note.meta.date .. "|" .. who(note), "Baking|Theo made a mess|2024-12-06|4:", "all of it changed")
  eq(who(lib.resource[10]), "4:", "a photo filed with it comes along")
  eq(M.full_text(note.name, note.description), "Baking\nTheo made a mess", "the panel shows what was typed")
  local undo = r.undo
  note.name = "Baking day"
  eq(run("memory_back", undo).error, "That was changed again in the meantime, so it was not undone.", "somebody was faster")
  note.name = "Baking"
  eq(run("memory_back", undo).error, nil, "otherwise it is undone")
  eq(note.name .. "|" .. note.description .. "|" .. note.meta.date .. "|" .. who(note), "Baking, Lena and Theo made a mess||2024-12-05|3:4", "as it was")
  eq(who(lib.resource[10]), "3:4", "the photo too")
  eq(run("memory_edit", { id = id }).error, "Nothing to change yet.", "nothing to do")
  eq(run("memory_edit", { id = id, text = " " }).error, "Write a few words. To take the memory out, press Remove.", "not without words")

  -- A photo is taken out, and put back. Only one that was uploaded for it can be deleted with it.
  eq(run("memory_edit", { id = id, out = { 10 } }).offer, nil, "one that was in the album before is not")
  run("memory_back", { id = id, out = { 10 } })
  note.meta.own_photos = { 10 }
  r = run("memory_edit", { id = id, out = { 10 } })
  eq(#note.resources .. r.message, "31 photo taken out. It stays in the album by itself.", "one less")
  eq(r.offer.op.op .. r.offer.op.ids[1] .. r.offer.op.ask, "photos_delete10Delete 1 photo for good? This cannot be undone.", "and the way to be rid of it, which asks first")
  run("memory_back", r.undo)
  eq(#note.resources, 4, "it is back")
  eq(run("photos_delete", { ids = { 10 } }).error, "This photo belongs to the memory “Baking, Lena and Theo made a mess”, so it was not deleted. Take it out there first.", "and safe there")

  -- Another day for a memory: the photos of its day move with it in the same save, one of
  -- another day is a tap away, and the undo takes back only what nobody has changed since.
  do
    photo(60, { meta = { taken_on = "2025-03-01" } }) photo(61, { meta = { taken_on = "2025-03-01" } }) photo(62, { meta = { taken_on = "2012-06-09" } })
    local kite = note_of(run("memory", { text = "The kite", date = "2025-03-01", resource_ids = { 60, 61, 62 } }))
    local function days() return lib.resource[60].meta.taken_on .. " " .. lib.resource[61].meta.taken_on .. " " .. lib.resource[62].meta.taken_on end
    r = run("memory_edit", { id = kite.id, date = "2025-03-08" })
    eq(days(), "2025-03-08 2025-03-08 2012-06-09", "the photos of the day move with it")
    eq(r.message, "Memory changed. 2 photos have the new day too.", "and it says so")
    eq(r.offer.label .. r.offer.op.ids[1] .. r.offer.op.date, "Also date the photo 8 Mar 2025622025-03-08", "one tap for the other")
    lib.resource[61].meta.taken_on = "2025-04-01"
    run("memory_back", r.undo)
    eq(days() .. " " .. kite.meta.date, "2025-03-01 2025-04-01 2012-06-09 2025-03-01", "back, but not over somebody's own day")
    r = run("photos_edit", r.offer.op)
    eq(r.message .. days(), "1 photo dated 8 Mar 2025.2025-03-01 2025-04-01 2025-03-08", "the tap")
    truthy(r.url:find("#note%-" .. kite.id .. "$"), "leads to the memory, where the photo stands: " .. r.url)
    run("photos_back", r.undo)
    eq(lib.resource[62].meta.taken_on, "2012-06-09", "and its undo")
    r = run("memory_edit", { id = kite.id, date = "2025-03-08", out = { 62 } })
    eq(r.message, "Memory changed, 1 photo taken out. 1 photo has the new day too. The one taken out stays in the album by itself.", "two photos, and which one stays")
    run("memory_back", r.undo)
    -- In the add form nothing is moved unasked.
    r = run("memory", { text = "The kite again", date = "2025-03-09", resource_ids = { 62 } })
    eq(r.offer.label .. lib.resource[62].meta.taken_on, "Also date the photo 9 Mar 20252012-06-09", "offered after adding, too")
    eq(run("memory", { text = "No day chosen", resource_ids = { 62 } }).offer, nil, "not when the memory has the photo's day")

    -- Two tabs: the later save does not go over the earlier one unseen, and nothing typed is lost.
    local opened = M.full_text(kite.name, kite.description)
    kite.name = "The red kite"
    local passed, no = H.op("memory_edit", { id = kite.id, text = "The kite, broken", was_text = opened }, env)
    eq(passed, false, "refused")
    truthy(no.user:find("It now reads: “The red kite”", 1, true), "it shows the newer words: " .. no.user)
    eq(no.offer.choices[1].label .. no.offer.choices[1].op.newer.text .. ", " .. no.offer.choices[2].label, "Load the newer oneThe red kite, Save mine anyway", "and both ways on")
    eq(kite.name, "The red kite", "untouched")
    eq(run("memory_edit", { id = kite.id, text = "The kite, broken", was_text = "The red kite" }).error, nil, "with the newer words known it is saved")
    eq(run("memory_edit", { id = kite.id, date = "2025-03-02", was_date = "2025-02-01" }).error, "This memory was changed since you opened it, so yours was not saved. It is dated 1 Mar 2025. Your day is still in the form.", "the same for the day")
    -- Whom somebody else has added meanwhile is not lost.
    kite.ownerId = 4
    run("memory_edit", { id = kite.id, person_ids = { "3" }, was_person_ids = {} })
    eq(who(kite), "4:3", "ticks are added to what is there now")
  end

  -- A video goes into the library as it is, with the memory it came along with.
  do
    lib.resource[70] = { id = 70, name = "clip.mp4", contentType = "video/mp4", resourceCategoryId = 1, groups = {}, meta = {} }
    r = run("videos_add", { ids = { 70 }, fresh = { 70 } })
    eq(r.message .. r.url, "clip.mp4 is in the library./resource?id=70", "by itself")
    eq(run("videos_back", r.undo).drop[1], 70, "its undo deletes what was uploaded for it")
    r = run("memory", { text = "He sang", videos = { 70 } })
    eq(r.message .. #note_of(r).resources .. lib.resource[70].resourceCategoryId, "Memory about all of you saved, with its video.11", "saved with a memory, and no photo of the album")
    run("memory_unsave", r.undo)
    local sang = note_of(run("memory", { text = "He sang" }))
    r = run("videos_add", { ids = { 70 }, fresh = { 70 }, note = sang.id })
    eq(r.message .. #sang.resources, "clip.mp4 is in the library, with “He sang”.1", "or joins it afterwards")
    eq(note_of(r), sang, "and the message leads there")
    local out = run("memory_edit", { id = sang.id, out = { 70 } })
    eq(out.message, "Video taken out. It stays in the library.", "it is no photo of the album")
    run("memory_back", out.undo)
    eq(#sang.resources, 1, "and is back")
    eq(run("memory_edit", { id = sang.id, date = "2026-12-01" }).offer, nil, "its day is not asked about")
    r = run("videos_back", r.undo)
    eq(#sang.resources .. #r.drop, "01", "undone")
    truthy(run("videos_add", { ids = { 10 } }).error, "a photo is no video")
  end

  do
    photo(71, {})
    local film = run("memory", { text = "He danced", videos = { 70 }, resource_ids = { 71 } })
    eq(film.message, "Memory about all of you saved, with its photo and a video.", "both are told")
    eq(#(note_of(film).meta.own_photos or {}), 0, "both were there before")
    eq(run("memory_remove", { id = note_of(film).id }).message, "Memory removed. Its photo stays in the album. Its video stays in the library.", "and what stays where")
  end

  -- What a memory brought along is kept with it: what comes later too, and through a removal.
  do
    photo(80, {}) photo(81, {}) photo(82, {})
    local owl = note_of(run("memory", { text = "The owl", resource_ids = { 80, 81 }, fresh = { 80 } }))
    eq(table.concat(owl.meta.own_photos, ",") .. "", "80", "the new one, and not the one of the album")
    r = run("memory_edit", { id = owl.id, resource_ids = { 82 }, fresh = { 82 } })
    eq(r.message .. table.concat(owl.meta.own_photos, ","), "1 photo added.80,82", "one that is added later")
    local film = { name = "owl.mp4", contentType = "video/mp4", resourceCategoryId = 1 }
    photo(83, film)
    run("videos_add", { ids = { 83 }, fresh = { 83 }, note = owl.id })
    r = run("memory_remove", { id = owl.id })
    eq(r.offer.label .. "|" .. r.offer.op.ask, "Delete 3 files too|Delete 3 files for good? This cannot be undone. Then the memory cannot be brought back either."
      .. " The other one stays: it was here before the memory, or is used elsewhere.", "a video as well")
    run("memory_again", r.undo)
    eq(#run("memory_remove", { id = ids.next }).offer.op.ids, 3, "it knows them still when it is back")
  end

  -- A photo without a day among dated ones: the message says where it was put.
  photo(63, {}) photo(64, {}) photo(65, {})
  r = run("memory", { text = "", resource_ids = { 63, 64, 65 }, fresh = { 63, 64, 65 }, taken = { ["63"] = "2022-12-22", ["64"] = "2022-12-22" } })
  eq(r.message, "3 photos added to the album. One has no date: put on 22 Dec 2022.", "not that it was taken there")
  eq(r.offer.choices[1].label .. #r.offer.choices[1].op.photos .. r.offer.choices[1].op.photos[1].id .. r.offer.choices[2].label, "Change165Say more about them", "one tap to change it")

  -- Photos without words: several at once, nobody else is lost, and the undo.
  photo(30, { ownerId = 3, meta = { taken_on = "2025-07-01" } }) photo(31, { meta = { taken_on = "2025-07-03" } })
  r = run("photos_edit", { ids = { 30, 31 }, was_people = {}, person_ids = { "4" } })
  eq(who(lib.resource[30]) .. " " .. who(lib.resource[31]) .. " " .. r.message, "3:4 4: 2 photos changed: Theo.", "Theo joins")
  run("photos_back", r.undo)
  eq(who(lib.resource[30]) .. " " .. who(lib.resource[31]), "3: nil:", "and is gone again")
  r = run("photos_edit", { ids = { 30 }, was_people = { "3" }, person_ids = {}, date = "2025-07-02" })
  eq(who(lib.resource[30]) .. lib.resource[30].meta.taken_on, "nil:2025-07-02", "nobody, and another day")
  lib.resource[30].meta.taken_on = "2025-07-05"
  truthy(run("photos_back", r.undo).error, "not over somebody's head")
  lib.resource[30].meta.taken_on = "2025-07-02"
  r = run("photos_edit", { ids = { 30, 31 }, was_people = {}, person_ids = { "3" }, text = "By the lake" })
  eq(note_of(r).name .. note_of(r).meta.date .. who(note_of(r)) .. #note_of(r).resources, "By the lake2025-07-033:2", "words make them one memory, on their last day")
  local lake = note_of(r).id
  run("photos_back", r.undo)
  eq(lib.note[lake], nil, "undone")
  eq(run("photos_edit", { ids = { 30 } }).error, "Nothing to change yet.", "nothing to do")
  -- The words under one photo are put right, not told again.
  photo(32, { name = "First snow.jpg", meta = { taken_on = "2024-12-22" } })
  local count = ids.next
  r = run("photos_edit", { ids = { 32 }, was_people = {}, caption = true, text = "First snow in the yard" })
  eq(lib.resource[32].name .. r.message .. ids.next - count, "First snow in the yard1 photo changed.0", "the caption is corrected, and no memory made")
  run("photos_back", r.undo)
  eq(lib.resource[32].name, "First snow.jpg", "undone")
  run("photos_edit", { ids = { 32 }, was_people = {}, caption = true, text = "" })
  eq(M.caption(lib.resource[32].name), nil, "cleared")
  r = run("photos_edit", { ids = { 32 }, was_people = {}, caption = true, text = "First snow\nWe stayed out until dark." })
  eq(note_of(r).name .. #note_of(r).resources, "First snow1", "a story is a memory after all")
  r = run("photos_delete", { ids = { 30, 31 } })
  eq(r.message .. #r.drop, "2 photos deleted.2", "deleted after the page asked")

  -- Somebody who is added comes after the one it stands under, wherever the ticks are.
  note.ownerId, note.groups = 4, {}
  r = run("memory_edit", { id = id, person_ids = { "3", "4" } })
  eq(who(note), "4:3", "the first one stays")
  run("memory_back", r.undo)
  eq(who(note), "4:", "and is alone again")
  run("memory_edit", { id = id, person_ids = { "3" } })
  eq(who(note), "3:", "unless taken off")

  -- A memory that a trip owns stays the trip's.
  note.ownerId, note.groups = 77, { [3] = true }
  run("memory_edit", { id = id, person_ids = { "4" } })
  eq(who(note), "77:4", "the owner that is no person stays")

  -- Remove, and back again.
  r = run("memory_remove", { id = id })
  eq(lib.note[id], nil, "removed")
  eq(r.message, "Memory removed. Its photos stay in the album.", "and says what stays")
  eq(r.offer.label .. #r.offer.op.ids .. r.offer.op.ask, "Delete 1 photo too1Delete 1 photo for good? This cannot be undone. Then the memory cannot be brought back either."
    .. " The other 3 stay: they were here before the memory, or are used elsewhere.", "only the one that came with it")
  run("memory_again", r.undo)
  local again = lib.note[ids.next]
  eq(again.name .. "|" .. again.meta.date .. "|" .. who(again) .. "|" .. #again.resources, "Baking, Lena and Theo made a mess|2024-12-05|77:4|4", "whole again")
  again.blocks = { { type = "text" }, { type = "gallery" } }
  truthy(run("memory_remove", { id = again.id }).error:find("more on its page", 1, true), "not one that holds more")

  -- Photos of the ordinary upload form: the day of the file, once, and never over somebody's own.
  photo(50, { createdAt = "2026-12-22T10:00:00Z" }) photo(51, { createdAt = "2026-12-22T10:00:00Z", meta = { place = "Lake" } })
  photo(52, { meta = { taken_on = "2020-02-02" } }) photo(53, { createdAt = "2026-12-22T10:00:00Z" }) photo(54, { resourceCategoryId = 1, createdAt = "2026-12-22T10:00:00Z" })
  local function day_of(photo_id)
    local meta = lib.resource[photo_id].meta
    return tostring(meta.taken_on) .. " " .. tostring(meta.day_unknown)
  end
  r = run("photo_days", { found = { ["50"] = "2022-12-22", ["51"] = "", ["52"] = "2011-01-01", ["53"] = "2026-12-22", x = "2020-01-01" } })
  eq(r.message, "1 photo moved to the day it was taken, Thu 22 Dec 2022.", "says what moved, and not what stays where it was")
  eq(day_of(50) .. ", " .. day_of(51) .. ", " .. day_of(52) .. ", " .. day_of(53), "2022-12-22 nil, nil true, 2020-02-02 nil, 2026-12-22 nil", "and marks the one that says nothing")
  eq(lib.resource[51].meta.place, "Lake", "the rest of it stays")
  eq(run("photo_days", { found = { ["51"] = "2022-12-22" } }).message, nil, "a marked one is done")
  local undo_days = r.undo
  run("photo_days_back", undo_days)
  eq(day_of(50), "nil true", "the undo takes the day back, and the file is not asked again")
  lib.resource[50].meta.taken_on = "2021-01-01"
  run("photo_days_back", undo_days)
  eq(day_of(50), "2021-01-01 true", "but not one that was set since")
  photo(55, {})
  eq(run("photo_days", { found = { ["55"] = "2031-01-01" } }).message, nil, "a camera from the future says nothing")
  eq(day_of(55), "nil true", "and is not asked again")

  -- A picture nobody filed goes into the album, or stays out for good.
  photo(56, { resourceCategoryId = 1, createdAt = "2026-12-22T10:00:00Z" })
  r = run("album_add", { ids = { "54", "56" }, found = { ["54"] = "2021-05-05", ["56"] = "" } })
  eq(r.message, "2 photos added to the album. The day of 1 is not known.", "both are in it")
  eq(lib.resource[54].resourceCategoryId .. day_of(54) .. " " .. lib.resource[56].resourceCategoryId .. day_of(56), "22021-05-05 nil 2nil true", "with the day of the file")
  eq(r.offer.op.photos[1].day .. tostring(r.offer.op.photos[2].day), "2021-05-05nil", "and more can be said about them")
  lib.resource[56].resourceCategoryId = 3
  run("album_back", r.undo)
  eq(lib.resource[54].resourceCategoryId .. day_of(54) .. lib.resource[56].resourceCategoryId, "1nil true3", "undone, except for the one somebody has filed since")
  r = run("album_add", { ids = { 54 }, leave = "1" })
  eq(lib.resource[54].meta.album .. lib.resource[54].resourceCategoryId, "no1", "kept out")
  run("album_back", r.undo)
  eq(lib.resource[54].meta.album, nil, "and offered again")
  eq(run("album_add", {}).error, "Tick a picture first.", "nothing ticked")
  eq(run("album_add", { ids = { 52 } }).error, "They are filed already. Reload the page.", "nor what is in it")

  -- The line above the button says the day of photos and where it is from.
  do
    local function told(text, some, days)
      local seen = { title = text }
      M.read_line(seen, {}, { photos = some, photo_days = days }, env)
      return text == "" and M.photos_text(seen, seen.date and M.day_text(seen, FH.dates.short(seen.date, TODAY)), TODAY) or M.day_text(seen, FH.dates.short(seen.date, TODAY))
    end
    eq(told("Flour everywhere", 0, ""), "Tue 22 Dec", "without photos as ever")
    eq(told("Flour everywhere", 1, "2025-06-01"), "Sun 1 Jun 2025, from the photo", "one photo")
    eq(told("Flour everywhere", 3, "2025-06-01,2025-06-01,2025-06-02"), "Sun 1 Jun 2025, from the photos", "most are from it")
    eq(told("Flour everywhere", 2, "2025-06-01,2025-06-02"), "Mon 2 Jun 2025, the latest day of the photos", "as many on each")
    eq(told("Flour everywhere", 1, ""), "Tue 22 Dec, the photo has no date", "a photo that says nothing")
    eq(told("Flour everywhere yesterday", 1, ""), "Mon 21 Dec, from your words", "the words do")
    eq(told("Skiing in February 2024", 1, ""), "“February 2024”, from your words", "about then")
    eq(told("", 1, "2025-06-01"), "1 photo for the album · Sun 1 Jun 2025, from the photo", "no word at all")
    eq(told("", 2, "2025-06-01,2025-06-02"), "2 photos for the album · each on the day it was taken", "from several days")
    eq(told("", 3, "2025-06-01,2025-06-02"), "3 photos for the album · each on the day it was taken, 1 has no date", "but for one")
    eq(told("", 5, "2025-06-01,2025-06-02"), "5 photos for the album · each on the day it was taken, 3 have no date", "or several")
    eq(told("", 2, ""), "2 photos for the album · Tue 22 Dec, the photos have no date", "and from none")
  end

  -- A memory of an event: whom that is about, and each leads to the other.
  do
    tax.groups.event = 5
    local plain = db.mrql_query
    local function add_event(at, name, meta, owner) lib.group[at] = { id = at, categoryId = 5, name = name, ownerId = owner, meta = meta, groups = {} } end
    function db.mrql_query(q, ...)
      local items = {}
      if q:find('^type = group AND category = 5 AND %(meta.repeats') then
        for _, one in pairs(lib.group) do if one.categoryId == 5 then items[#items + 1] = one end end
        table.sort(items, function(x, y) return x.id < y.id end)
        return { items = items }
      end
      local of = tonumber((q:match("^type = note AND noteType = 9 AND groups = (%d+)")))
      if of then
        for _, one in pairs(lib.note) do if one.noteTypeId == 9 and one.groups[of] then items[#items + 1] = one end end
        table.sort(items, function(x, y) return x.id < y.id end)
        return { items = items }
      end
      return plain(q, ...)
    end
    local jonas = { id = 6, name = "Jonas Example", short = "Jonas", birthday = "1984-01-01" }
    env.people = { people[1], people[2], jonas }
    add_event(900, "Dentist", { date = TODAY, with = "Jonas" }, 4)
    add_event(901, "Party of the climbing club", { date = "2026-12-20" })
    add_event(902, "Climbing", { date = "2026-12-01", repeats = "weekly", with = "Theo" }, 3)
    local function named_by(text, date, about)
      local found = M.event_of(env, text, date or TODAY, about)
      if not found then return "none" end
      local found_ids = {}
      for i, p in ipairs(found.people) do found_ids[i] = p.id end
      return found.id .. ":" .. table.concat(found_ids, ",")
    end
    eq(named_by("Very brave at the dentist"), "900:4", "the child, and not who takes him there")
    eq(named_by("Very brave at the party of ours"), "none", "\"at\" and \"party of\" say nothing")
    eq(named_by("Very brave at the dentist", "2026-12-21"), "none", "nor an event of another day")
    eq(named_by("She got to the top, climbing"), "902:3,4", "a round of something weekly, for both children")
    eq(named_by("The club had cake", "2026-12-20"), "901:", "half of its words will do, and it is nobody's own")
    -- An event of Theo's is nothing of Lena's, and a word that somebody says is no place.
    eq(named_by("Lena was very brave at the dentist"), "none", "another child")
    eq(named_by("Lena and Theo were brave at the dentist"), "900:4", "one of them is enough")
    eq(named_by("Jonas fainted at the dentist"), "900:4", "or who takes him there")
    eq(named_by("Very brave at the dentist", nil, { people[1] }), "none", "whom she ticked counts")
    eq(named_by("Lena was very brave at the dentist", nil, { people[2] }), "900:4", "and not whom the words name then")
    for _, text in ipairs({ "Lena said she wants to be a dentist", "Theo said he wants to be a dentist", 'Theo: "I want to be a dentist"', "Theo told Jonas that the dentist is a pirate", "Theo asked if the dentist has teeth", "\226\128\156Is the dentist a pirate?\226\128\157 Theo" }) do
      eq(named_by(text), "none", "only said: " .. text)
    end
    eq(named_by("Theo said nothing at all. Later he was very brave at the dentist"), "900:4", "a sentence after it tells again")
    eq(named_by("Climbers everywhere, and dents in the car"), "none", "a word inside another is none")

    local brave = run("capture", { text = "Very brave at the dentist", kind = "memory", touched = "kind" })
    eq(brave.message, "Memory about Theo saved. The event “Dentist” leads to it.", "whom it is about, and where it stands")
    eq(who(note_of(brave)), "4:900", "an ordinary link")
    local lena = run("capture", { text = "Lena was very brave at the dentist", kind = "memory", touched = "kind" })
    eq(who(note_of(lena)), "3:", "the line names somebody else")
    eq(who(note_of(run("memory", { text = "Very brave at the dentist", date = TODAY, person_ids = { "3" } }))), "3:", "and so does a tick")
    local all = run("memory", { text = "Very brave at the dentist", date = TODAY })
    eq(all.message .. who(note_of(all)), "Memory about all of you saved. The event “Dentist” leads to it.nil:900", "the form has ticks, and none is all of them")

    -- "Not about Dentist": in the box, in the form, and on the card, where Undo ties it again.
    local free = run("capture", { text = "Very brave at the dentist", kind = "memory", touched = "kind", no_event = "900" })
    eq(free.message .. who(note_of(free)), "Memory about all of you saved.nil:", "in the box")
    free = run("memory", { text = "Very brave at the dentist", date = TODAY, no_event = "900" })
    eq(who(note_of(free)), "nil:", "in the form")
    eq(who(note_of(run("memory", { text = "Very brave at the dentist", date = TODAY, no_event = "901" }))), "nil:900", "another event is not meant")
    local untied = run("memory_event", { id = note_of(brave).id, event = 900 })
    eq(untied.message .. who(note_of(brave)), "Not about “Dentist” any more.4:", "on the card, and it stays about Theo")
    eq(run("memory_event", untied.undo).message .. who(note_of(brave)), "Undone.4:900", "and back")

    -- She comes from the event of today: the form has it, and nothing is saved by that.
    local before = 0
    for _ in pairs(lib.note) do before = before + 1 end
    env.can_write, env.query = true, { event = "900", day = TODAY }
    local from = M.form_event(env)
    eq(from.id .. from.title .. from.day .. #from.people .. from.people[1].id, "900Dentist" .. TODAY .. "14", "its day, name and people")
    env.query = { event = "902", day = "2026-12-29" }
    eq(M.form_event(env), nil, "not before it was")
    env.query = { event = "902", day = "2026-12-15" }
    eq(M.form_event(env).day .. #M.form_event(env).people, "2026-12-152", "one day of something weekly")
    for _, bad in ipairs({ "9999", "3", "x", "" }) do
      env.query = { event = bad }
      eq(M.form_event(env), nil, "no event: " .. bad)
    end
    env.query, env.can_write = { event = "900" }, false
    eq(M.form_event(env), nil, "nor for who may not write")
    env.query, env.can_write = {}, nil
    local after = 0
    for _ in pairs(lib.note) do after = after + 1 end
    eq(after, before, "nothing is written")
    truthy(run("to_memory", { carrier = "event", id = 900, date = TODAY }).error, "nor by the old button of a page that is still open")
    r = run("memory", { text = "Not one tear", date = TODAY, person_ids = { "4" }, event_id = 900 })
    eq(r.message .. who(note_of(r)) .. note_of(r).name, "Memory about Theo saved. The event “Dentist” leads to it.4:900Not one tear", "tied, whatever the words are")
    eq(who(note_of(run("memory", { text = "Not a tear", date = TODAY, person_ids = { "4" }, event_id = 900, no_event = "900" }))), "4:", "unless she says that it is not")
    truthy(run("memory", { text = "", date = TODAY, event_id = 900 }).error, "an empty form is no memory")
    photo(40, {})
    eq(note_of(run("memory", { text = "", date = TODAY, event_id = 900, resource_ids = { 40 } })).name, "Dentist", "photos alone have the name of the event")
    eq(who(note_of(run("memory", { text = "He was brave", date = TODAY, person_ids = { "4" }, event_id = 999 }))), "4:", "an event that is gone takes no words with it")
    -- A line that was misread is no event at all.
    r = run("to_memory", { carrier = "event", id = 900, text = "Dentist was fun" })
    eq(lib.group[900], nil, "typed as a memory: the event goes")
    eq(who(note_of(r)):find("900", 1, true), nil, "and is not linked")
    env.people, tax.groups.event, db.mrql_query = people, nil, plain
  end

  -- Two people of the same name are told apart.
  env.people = { people[1], people[2], { id = 5, name = "Theo Example", short = "Theo Example" } }
  photo(20, { ownerId = 3, groups = { [5] = true } })
  local about = M.people_of(env, "resource", { lib.resource[20] })[20]
  eq(#about .. " " .. about[2].id, "2 5", "the right Theo")
end

-- What goes on paper: one key for each choice, kept for everybody ---------------------------------
do
  local store = {}
  _G.mah.kv = {
    set = function(k, v) store[k] = v end, delete = function(k) store[k] = nil end,
    list = function(prefix)
      local out = {}
      for k in pairs(store) do if k:sub(1, #prefix) == prefix then out[#out + 1] = k end end
      return out
    end,
  }
  local function run(op, args)
    local ok, result = H.op(op, args, {})
    return ok and result or { error = type(result) == "table" and result.user or tostring(result) }
  end
  local function chosen(year, person)
    local out = {}
    for k, v in pairs(M.print_choices(year, person)) do out[#out + 1] = k .. "=" .. v end
    table.sort(out)
    return table.concat(out, " ")
  end
  local one = run("print", { year = 2025, key = "12", choice = "out", name = "First snow" })
  run("print", { year = 2025, key = "m7", choice = "out" })
  eq(run("print", { year = 2025, key = "13", choice = "in", on = true }).message, "Put in.", "and in")
  run("print", { year = 2024, key = "12", choice = "in" })
  eq(chosen(2025), "12=out 13=in m7=out", "each by itself, and by the year")
  eq(one.message, "Left out: First snow. It waits below its month.", "said")
  run("print", one.undo)
  eq(chosen(2025), "13=in m7=out", "the undo takes back one, and what others chose stays")
  local back = run("print", { year = 2025, key = "m7", on = true })
  eq(chosen(2025), "13=in", "back to what the hub does by itself is no choice")
  run("print", back.undo)
  local two = run("print", { year = 2025, key = "13", choice = "out" })
  run("print", { year = 2025, key = "13", choice = "in" })
  eq(run("print", two.undo).error, "That was changed again in the meantime, so it was not undone.", "not over a later choice")
  local reset = run("print_reset", { year = 2025, keys = { "13", "m7", "99" } })
  eq(chosen(2025) .. "/" .. chosen(2024), "/12=in", "all of them, of that year")
  run("print", { year = 2025, key = "13", choice = "out" })
  run("print_again", reset.undo)
  eq(chosen(2025), "13=out m7=out", "back, except where somebody chose anew")
  -- The print of one person has its own, and nobody loses what the family chose before there were any.
  eq(chosen(2025, 4), "", "it starts with none")
  local hers = run("print", { year = 2025, person = 4, key = "m8", choice = "out" })
  run("print", { year = 2025, person = 41, key = "5", choice = "in" })
  eq(chosen(2025, 4) .. "/" .. chosen(2025, 41) .. "/" .. chosen(2025), "m8=out/5=in/13=out m7=out", "each print by itself")
  run("print", hers.undo)
  eq(chosen(2025, 4) .. "/" .. chosen(2025), "/13=out m7=out", "and its undo")
  run("print", { year = 2025, person = 4, key = "m7", choice = "in" })
  local forgot = run("print_reset", { year = 2025, person = 4, keys = { "m7" } })
  eq(chosen(2025, 4) .. "/" .. chosen(2025), "/13=out m7=out", "forgotten for her only")
  run("print_again", forgot.undo)
  eq(chosen(2025, 4) .. "/" .. chosen(2025), "m7=in/13=out m7=out", "and back for her only")
  eq(run("print", { year = 2025, person = "4:out", key = "7", choice = "out" }).error, "That person could not be read.", "nor anything else for a person")
  eq(run("print", { year = 2025, key = "7:in", choice = "out" }).error, "That entry could not be read.", "nothing else gets into the key")
  eq(run("print", { year = "x", key = "7", choice = "out" }).error, "That year could not be read.", "nor there")
end

-- One place for a memory, whatever was added since --------------------------------------------------
eq(M.place("note", 7, "2024-12-05", 4), M.PATH .. "?person=4&to=2024-12-05#note-7", "the album from that day back")
do
  local tax = { groups = {}, notes = { memory = 1 }, resources = { photo = 2, keepsake = 3 } }
  local streams = M.streams(tax, { person = 4, to = "2024-12-05" })
  truthy(streams[1].query:find('meta.date < "2024-12-06"', 1, true), "that day included")
  truthy(streams[4].query:find('created < "2024-12-06"', 1, true), "and no undated ones that are newer")
  truthy(streams[3].query:find("(owner = 4 OR groups = 4)", 1, true), "hers whether she owns it or is among its groups")
end

-- What belongs to an entry ----------------------------------------------------------------------------
do
  local tax = { groups = { event = 5, institution = 7 }, notes = { todo = 10 } }
  eq(M.loose({ groups = {} }), " AND notes IS EMPTY", "loose pictures before the setup")
  eq(M.loose(tax), " AND notes IS EMPTY AND (owner IS NULL OR (owner.category != 5 AND owner.category != 7))", "neither an appointment card nor a business card is one")

  -- A photo opens in the viewer, a PDF in the browser.
  local asked = {}
  local files = { { id = 21, ownerId = 3, name = "card.jpg", contentType = "image/jpeg", hash = "aa" }, { id = 22, ownerId = 3, name = "letter.pdf", contentType = "application/pdf", hash = "bb" },
    { id = 23, ownerId = 4, name = "one.pdf", contentType = "application/pdf", hash = "cc" }, { id = 24, ownerId = 4, name = "two.pdf", contentType = "application/pdf", hash = "dd" } }
  _G.mah = { log = function(_, _, about) error(about.error) end, db = {
    mrql_query = function(q)
      asked[#asked + 1] = q
      if q:find("^type = note") then return { items = { { id = 8 } } } end
      return { items = q:find("owner.category = 5", 1, true) and files or { files[2] } }
    end,
    get_resource = function() return { notes = { { id = 8 } } } end } }
  local env = { tax = tax }
  local both = M.photo_link(env, { carrier = "event", id = 3, title = "Zoo <trip>" })
  truthy(both:find('data-resource-id="21"', 1, true) and both:find('>photo</a></span> <a class="fh-seen" href="/v1/resource/view?id=22&amp;v=bb" aria-label="PDF: Zoo &lt;trip&gt;">PDF</a>', 1, true), both)
  eq(select(2, both:gsub("data%-lightbox%-item", "")), 1, "the PDF is not for the viewer")
  local two = M.photo_link(env, { carrier = "event", id = 4, title = "Fair" })
  truthy(two:find('aria-label="PDF: Fair">PDF</a>', 1, true) and two:find('aria-label="PDF 2: Fair">PDF 2</a>', 1, true) and not two:find("lightbox", 1, true), two)
  truthy(M.photo_link(env, { carrier = "todo", id = 8, title = "Return the form" }):find(">PDF</a>", 1, true), "that of a to-do as well")
  eq(M.photo_link(env, { carrier = "event", id = 99, title = "x" }), "", "nothing for one that has none")
  eq(#asked, 3, "read once for the page")
  truthy(asked[1]:find('(contentType ~ "image/*" OR contentType = "application/pdf") AND owner.category = 5', 1, true), asked[1])
end

H.finish()
