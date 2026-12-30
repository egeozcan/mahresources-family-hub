-- The page of what an AI has read, the ways to it, and what is kept with which entry: FH.read.page_body and what stands
-- beside it in src/62-read-page.lua, FH.read.files_to.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local family = dofile("tests/lua/family.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local R, N, A = FH.read, FH.readings, FH.actions
local lib, host, row, reset = family.lib, family.host, family.row, family.reset
local THEO = family.THEO
local agent, mah = host.agent, host.mah

local MIRAS = { userId = 11, username = "mira", role = "editor" }
local JONASES = { userId = 12, username = "jonas", role = "editor" }

-- The host keeps a value as JSON.
local set = mah.kv.set
mah.kv.set = function(key, value) set(key, key:find("^reading") and mah.json.decode(FH.json.encode(value)) or value) end

local HTML = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#39;", ["["] = "&#91;", ["]"] = "&#93;" }
mah.html_escape = function(s) return (s:gsub("[&<>\"'%[%]]", HTML)) end

local pages, actions, endpoints = {}, {}, {}
mah.api = function(method, path, fn) endpoints[method .. " " .. path] = fn end
mah.page = function(name, fn, opts) pages[name] = { fn = fn, opts = opts } end
mah.action = function(spec) actions[#actions + 1] = spec end
R.register()
R.register_pages()

local function env(query, more)
  local out = N.env({ principal = more and more.principal or MIRAS })
  out.query, out.can_write, out.is_admin = query or {}, not (more and more.guest), more and more.admin or false
  return out
end
local function fresh(today)
  reset(today)
  for _, key in ipairs(mah.kv.list("reading")) do mah.kv.delete(key) end
  agent.status = { available = true, images = true, pdf = true }
end
local function has(html, words, name) truthy(html:find(words, 1, true), (name or "") .. ": " .. words) end
local function lacks(html, words, name) falsy(html:find(words, 1, true), (name or "") .. ": " .. words) end
-- The words of a page as one reads them.
local function words(html)
  local text = html:gsub("<style.-</style>", ""):gsub("<[^>]+>", " "):gsub("&#39;", "'"):gsub("&#9[13];", ""):gsub("&quot;", '"'):gsub("&amp;", "&")
  return (text:gsub("%s+", " "):gsub(" ([%.,:])", "%1"))
end
local function call(body)
  local out = { status = 200 }
  endpoints["POST api/reading"]({ principal = MIRAS, body = FH.json.encode(body), status = function(code) out.status = code end, json = function(data) out.json = data end })
  return out.status, out.json
end
local PHOTO = { name = "IMG_1.jpg", kind = "image" }
local function reading(entries, more)
  local out = { kind = "letter", letter = "School letter", letter_date = "2026-12-29", key = "reading-k1", conversation = "conv7", files = { PHOTO }, entries = entries }
  for i, e in ipairs(entries) do e.n = i end
  for k, v in pairs(more or {}) do out[k] = v end
  return N.create(env(), out)
end
local function page(id, more) return R.page_body(env({ id = id }, more)) end
local function names(ids) return type(ids) == "table" and tostring(table.concat(ids, ",")) or tostring(ids) end

local function trip() return { kind = "event", title = "Trip to the museum", date = "2027-01-15", day_from = "full", time = "08:00", about = { THEO }, bring = { "lunch box" }, quote = "Friday, 15 January", files = { 1 } } end
local function form() return { kind = "todo", title = "Hand in the form", date = "2027-01-13", day_from = "full", about = { THEO }, files = { 1 } } end

-- ---------------------------------------------------------------------------
-- The ways in, and where there is none
-- ---------------------------------------------------------------------------

do
  fresh()
  eq(pages.read.opts.parent, "index", "the page is one of the hub's")
  eq(#actions, 1, "one action on files")
  eq(actions[1].agent .. actions[1].entity .. actions[1].label, "readresourceRead into the Family hub with AI", "which opens the host's window for the task")
  truthy(FH.util.contains(actions[1].filters.content_types, "application/pdf") and FH.util.contains(actions[1].filters.content_types, "image/jpeg"), "on what can be read")
  for _, name in ipairs({ "agent", "action" }) do
    local held = mah[name]
    mah[name] = nil
    R.register_pages()
    mah[name] = held
    eq(#actions, 1, "none without mah." .. name)
  end

  local e = env()
  has(R.box_html(e), 'data-images', "the box")
  eq(e.reads, true, "and the page loads the script")
  has(R.way_in_html(e), "Read a letter, a card or a PDF with AI")
  has(R.file_button(e, { id = 5, entity_type = "resource", contentType = "image/heic", name = "<b>x" }), 'data-read-library="5" aria-label="Read with AI: &lt;b&gt;x"')
  eq(R.file_button(e, { id = 5, entity_type = "resource", contentType = "video/mp4" }), "", "a film is not read")
  eq(R.file_button(e, { id = 5, entity_type = "note", contentType = "image/heic" }), "", "nor a note")
  eq(R.file_button(env(nil, { guest = true }), { id = 5, entity_type = "resource", contentType = "image/heic" }), "", "nobody who may not write")
  eq(R.way_in_html(env(nil, { guest = true })), "", "")
  eq(R.admin_html(), "", "and the administrator is told nothing")

  agent.status = { available = true, images = true, pdf = false }
  has(R.way_in_html(env()), "Read a letter or a card with AI", "a model without PDF")
  eq(R.file_button(env(), { id = 5, entity_type = "resource", contentType = "application/pdf" }), "", "")
  lacks(page(), "pdf", "the read page")
  agent.status = { available = true, images = false, pdf = false }
  lacks(R.box_html(env()), "data-images", "a model that reads only text")
  has(R.way_in_html(env()), "Read a letter or an e-mail with AI")
  lacks(page(), "read-files", "has no field for photos")
  has(page(), "read-text")

  agent.status = { available = false, reason = "off" }
  e = env()
  eq(R.box_html(e) .. R.way_in_html(e) .. R.file_button(e, { id = 5, entity_type = "resource", contentType = "image/png" }), "", "without AI there is nothing")
  eq(e.reads, nil, "and no script")
  has(R.admin_html(), "Turn it on in the settings", "the administrator is told why")
  lacks(page(), "Turn it on in the settings", "she is not")
  has(page(nil, { admin = true }), "Turn it on in the settings", "but for her who can")
  has(words(page()), "Reading with AI is not possible here at the moment.")
  has(words(page(nil, { guest = true })), "Your account can only read the hub.")
end

do -- the box and the line stand on Today, and nowhere without AI
  fresh()
  has(FH.ui.capture_box({}, "<i>here</i>"), "<i>here</i>", "the line is in the box")
  lacks(FH.ui.capture_box({}), "fh-capture__ai", "and not without it")
end

-- ---------------------------------------------------------------------------
-- The check page
-- ---------------------------------------------------------------------------

do
  fresh()
  local r = reading({ trip(), form() })
  local html = page(r.id)
  local text = words(html)
  has(text, "School letter, 1 photo. Read by AI, which can be wrong: compare.", "what it is")
  has(html, 'data-read-id="' .. r.id .. '" data-state="open" data-device="reading-k1" data-conversation="conv7"', "what the script has to know")
  has(text, "Fri 15 Jan, 08:00 · Theo", "when and who")
  has(text, "To bring: lunch box")
  has(text, "“Friday, 15 January”", "the words it was read from")
  has(text, "by Wed 13 Jan · for Theo", "a to-do is due by a day")
  has(text, "Whose job? Nobody yet Jonas Lena Mira Theo", "one tap says whose job it is, among those who live here")
  has(html, 'id="read-save">Save 2 entries</button>', "how many are saved")
  has(html, 'id="read-1-on" data-read-on checked', "what is sure is ticked")
  has(text, "Keep the photo with “Trip to the museum” with “Theo: Hand in the form” do not keep it", "and the photo goes with one of them")
  eq(select(2, html:gsub("read by AI", "")) >= 2, true, "the mark is on each of its fields")
  has(html, "Something wrong or missing? Tell the AI")
  has(html, 'id="read-memory"')
  -- Everything that is asked for is asked for by name, and no id comes twice.
  local seen = {}
  for id in html:gmatch(' id="([^"]+)"') do
    eq(seen[id], nil, "one id once: " .. id)
    seen[id] = true
  end
  for id in html:gmatch('<label for="([^"]+)"') do truthy(seen[id], "a label is of a field: " .. id) end
  for id in html:gmatch('aria%-labelledby="([^" ]+)') do truthy(seen[id], "named by what is there: " .. id) end
end

do -- a question
  fresh()
  local e = trip()
  e.weekday = "saturday"
  local r = reading({ e, form() })
  local html = page(r.id)
  has(html, 'id="read-go">Go to the open question</button>', "is what the button leads to")
  lacks(html, 'id="read-save"', "and Save waits")
  has(words(html), "Then 2 entries can be saved")
  has(html, 'data-read-questions="1"')
  has(html, " data-read-open>", "it stands where it is asked")
  lacks(html, 'id="read-1-on"', "and there is no tick yet")
  local key, value = html:match('data%-read%-answer="[^"]-&quot;key&quot;:&quot;([%w_]+)&quot;[^"]-&quot;value&quot;:&quot;([^&]+)')
  truthy(key and value, "an answer is a button that says what it does")
  local status, json = call({ op = "change", id = r.id, changes = { { n = 1, answers = { [key] = value } } } })
  eq(status .. tostring(json.open) .. json.ticked, "200nil2", "answered")
  html = page(r.id)
  has(html, "Save 2 entries")
  has(html, 'aria-pressed="true" data-read-answer', "the answer stays to be seen")
  -- Left out, and ticked again after that: the later word counts.
  call({ op = "change", id = r.id, changes = { { n = 1, answers = { [key] = "out" } } } })
  has(page(r.id), "Save 1 entry<")
  json = select(2, call({ op = "change", id = r.id, changes = { { n = 1, on = true } } }))
  eq(json.ticked == 2 or json.open ~= nil, true, "ticked after it was left out")
end

do -- asked once for all of it, and what is changed for all of it
  fresh()
  local a, b = trip(), form()
  a.about, b.about = nil, nil
  local r = reading({ a, b })
  local html = page(r.id)
  has(words(html), "Question Who is this letter about? Lena Theo Jonas Mira Everyone")
  has(html, 'data-read-about="&#91;' .. THEO .. '&#93;"')
  eq(call({ op = "change", id = r.id, changes = { { about = { THEO } } } }), 200, "")
  html = page(r.id)
  has(html, 'aria-pressed="true" data-read-about="&#91;' .. THEO .. '&#93;"', "the answer stays and can be another")
  lacks(html, "data-read-open", "but asks nothing more")
  has(words(html), "Theo: Hand in the form")
  has(html, 'id="read-1-f-about-' .. THEO .. '" name="about" value="' .. THEO .. '" checked', "it is in the entry as well")
  local group = html:match('data%-read%-field="about".-</div>')
  lacks(group, "read by AI", "and is hers, not the AI's")
end

do -- what a letter says is text, whatever it says
  fresh()
  local bad = '<img src=x onerror="a()">[mrql query="x"]\'&'
  local e = trip()
  e.title, e.location, e.quote, e.bring, e.details = bad, bad, bad, { bad }, bad
  local r = reading({ e, { kind = "recipe", title = bad, lines = { bad }, steps = bad }, { kind = "contact", title = bad, company = bad, phone = "030", website = "https://example.org/" } }, { letter = bad, hint = bad, more = true, more_after = bad, files = { { name = bad, kind = "pdf" } } })
  for _, state in ipairs({ "open", "discarded", "saved" }) do
    r.state, r.saved = state, state == "saved" and { { n = 1, title = bad, url = "/note?id=1", text = bad, notes = { bad }, offers = { { label = bad, text = bad, op = { op = "x", y = bad } } } } } or nil
    N.save(env(), r)
    local html = page(r.id)
    lacks(html, "<img src=x", state)
    lacks(html, "[mrql", state .. ", no shortcode")
    lacks(html, 'onerror="', state)
    eq(page():find("<img", 1, true), nil, state .. ", in the list")
    eq(R.waiting_html(env()):find("<img", 1, true), nil, state .. ", on Today")
  end
end

do -- the kinds, each with its fields
  fresh()
  local entries = {
    { kind = "receipt", title = "Receipt", date = "2026-12-29", day_from = "full", amount = 12.5, store = "Example Drugstore" },
    { kind = "contract", title = "Example Mobile", provider = "Example Mobile", amount = 20, billing = "monthly" },
    { kind = "id_document", title = "Passport", document_kind = "passport", number = "X1", expires_on = "2031-05-01" },
    { kind = "medical_record", title = "Vaccination", record_kind = "vaccination", date = "2026-12-01", day_from = "full" },
    { kind = "contact", title = "Example Clinic", company = "Example Clinic", phone = "030 5550100" },
    { kind = "recipe", title = "Soup", lines = { "1 onion" }, steps = "Cook it." },
    { kind = "shopping", title = "Party", lines = { "candles", "cake" } },
  }
  local r = reading(entries)
  local html = page(r.id)
  lacks(html, "could not render")
  for i in ipairs(entries) do has(html, 'id="read-' .. i .. '-title"') end
  has(words(html), "12.50 " .. FH.CURRENCY)
  has(words(html), "2 things for the shopping list", "a list has no name of its own")
  has(html, 'id="read-6-open" data-part', "the amounts of a recipe stand open")
  has(html, 'id="read-7-open" data-part', "and a list")
  for _, kind in ipairs(R.KINDS) do has(html, '<option value="' .. kind.key .. '"', "it can be made another kind") end
end

do -- two fields that are one thing to read
  fresh()
  local html = page(reading({ { kind = "contract", title = "Example Mobile", provider = "Example Mobile", ends_on = "2028-03-01", notice = 1, notice_unit = "months" } }).id)
  has(html, "<dt>Notice period</dt><dd>1 month</dd>")
  lacks(html, "<dt>Days, weeks or months</dt>")
end

do -- what is there already, asked about and sure
  fresh()
  row("event", 50, "Parents' evening 1b", { date = "2027-01-15", time = "19:00" }, { owner = THEO })
  local r = reading({ { kind = "event", title = "Parents' evening", date = "2027-01-15", day_from = "full", time = "19:00", about = { THEO } } })
  local html = page(r.id)
  has(words(html), "Question Is this your “Parents' evening 1b”")
  lacks(html, "At the same time", "what is asked about is not named as something else")
  local note = R.view(N.get(env(), r.id), env()).entries[1].notices[1]
  call({ op = "change", id = r.id, changes = { { n = 1, answers = { [note.key] = note.choices[1].value } } } })
  html = page(r.id)
  has(words(html), "Event nothing to add", "she sees why it has no tick")
  r = N.get(env(), r.id)
  r.state, r.saved = "saved", {}
  N.save(env(), r)
  has(words(page(r.id)), "Event, in the hub already Parents' evening Fri 15 Jan, 19:00 · Theo Add it anyway", "and after Save it is not something she has left out")
end

do -- a shopping list that was left out is still known by what it holds
  fresh()
  local r = reading({ trip(), { kind = "shopping", title = "Party", lines = { "candles", "balloons" } } })
  r.state, r.saved = "saved", { { n = 1, title = "Trip to the museum" } }
  N.save(env(), r)
  local html = page(r.id)
  has(words(html), "To buy 2 things for the shopping list Add it")
  has(html, 'aria-label="Add it: 2 things for the shopping list"')
end

do -- opened again, but for what others have changed since
  fresh()
  local r = reading({ trip() }, { stays = { { n = 1 } } })
  has(words(page(r.id)), "What was changed after it was saved has stayed in the hub. Take it back too")
  has(page(r.id), "&quot;anyway&quot;:true")
end

do -- telling the AI: what is new, and what she had
  fresh()
  local e = trip()
  e.changed, e.had = { location = true, time = true }, { time = "07:45" }
  e.location = "Example Hall"
  local r = reading({ e, form() })
  local html = page(r.id)
  has(words(html), "changed now time and location")
  has(words(html), "You had 07:45. Take back 07:45")
  r.entries[1].had, r.entries[1].changed = nil, { date = "2027-01-14", time = "07:45", about = true }
  N.save(env(), r)
  has(words(page(r.id)), "whom it is about", "in words")
  has(words(page(r.id)), "(it was Thu 14 Jan)", "and with what was there")
  has(words(page(r.id)), "(it was 07:45)")
  r.conversation = nil
  N.save(env(), r)
  has(page(r.id), 'data-read-anew>Let the AI read it again with this</button>', "without its conversation it is read again")
  agent.status = { available = false, reason = "off" }
  html = page(r.id)
  lacks(html, "Tell the AI", "and not at all without AI")
  has(html, "Save 2 entries", "but it can be saved")
end

do -- nothing to save, and nothing found
  fresh()
  row("event", 50, "Trip to the museum", { date = "2027-01-15", time = "08:00" }, { owner = THEO, description = "Please bring:\nlunch box" })
  local r = reading({ trip() })
  local html = page(r.id)
  has(html, "Everything here is in the hub already")
  lacks(html, "read-save")
  has(html, "Discard")
  call({ op = "change", id = reading({ form() }).id, changes = { { n = 1, on = false } } })
  r = reading({ form() })
  call({ op = "change", id = r.id, changes = { { n = 1, on = false } } })
  has(page(r.id), "Nothing is ticked")
  r = reading({}, { hint = "Theo made this" })
  html = page(r.id)
  has(words(html), "Nothing here for the hub")
  has(html, 'id="read-hint" name="note" type="text" value="Theo made this"', "with what she had said")
  has(html, 'class="fh-btn" id="read-memory"')
end

do -- a part of it, and its rest
  fresh()
  local r = reading({ trip() }, { more = true, more_after = "14 March" })
  has(words(page(r.id)), "There is more on it, after 14 March. Read the rest with AI")
  local rest = reading({ form() }, { rest_of = r.id })
  has(words(page(r.id)), "What comes after that has been read as well. Open it")
  lacks(page(r.id), "read-rest", "it is not read twice")
  has(page(rest.id), 'read?id=' .. r.id .. '">The first part of it')
  local called = {}
  for _, one in ipairs(N.list(env())) do called[one.id] = one.label end
  eq(called[r.id] .. " | " .. called[rest.id], "School letter, part 1 | School letter, part 2", "in a list each has a name of its own")
  has(words(R.waiting_html(env())), "School letter, part 2, read today")
  rest.state, rest.saved = "saved", { { n = 1, title = "Hand in the form" } }
  N.save(env(), rest)
  has(words(page(rest.id)), "What comes before this is not saved yet: 1 entry. Check it", "and one that waits is not forgotten")
  r.state, r.saved = "saved", { { n = 1, title = "Trip" } }
  N.save(env(), r)
  lacks(words(page(rest.id)), "not saved yet")
end

do -- entries nothing could be made of, and a list on paper
  fresh()
  has(words(page(reading({ trip() }, { unused = 1 }).id)), "One more entry could not be used. Compare with the letter.")
  has(words(page(reading({ trip() }, { unused = 2 }).id)), "2 more entries could not be used.")
  local list = reading({ { kind = "shopping", lines = { "2 l milk", "bread", "rice" } } })
  list.state, list.saved = "saved", { { n = 1, title = "To buy", text = "Added 2 l milk, bread and rice." } }
  N.save(env(), list)
  has(words(page(list.id)), "3 things are on the list", "what counts is the things")
  has(page(list.id), '<a class="fh-btn fh-btn--main" href="' .. FH.shopping.PATH .. '">Back to Shopping</a>')
end

-- ---------------------------------------------------------------------------
-- What is kept with which entry
-- ---------------------------------------------------------------------------

do
  fresh()
  local function to(r)
    local out = {}
    for i, one in ipairs(R.files_to(N.get(env(), r.id), R.view(N.get(env(), r.id), env()))) do out[i] = one.n .. (one.paper and "!" or "") .. ">" .. tostring(one.to) .. "(" .. table.concat(one.choices, ",") .. ")" end
    return table.concat(out, " ")
  end
  local a, b = trip(), form()
  b.files = { 2 }
  local r = reading({ a, b }, { files = { PHOTO, PHOTO } })
  eq(to(r), "1>1(1,2) 2>2(1,2)", "each photo with what stands on it")
  call({ op = "change", id = r.id, changes = { { answers = { ["keep:1"] = "2", ["keep:2"] = "none" } } } })
  eq(to(r), "1>2(1,2) 2>nil(1,2)", "or where she says")
  has(page(r.id), '<option value="2" selected>', "which the page shows")
  call({ op = "change", id = r.id, changes = { { n = 2, on = false } } })
  eq(to(r), "1>1(1) 2>nil(1)", "but with nothing that is left out")
  r = reading({ { kind = "receipt", title = "Receipt", amount = 2, date = "2026-12-29", day_from = "full" }, trip() })
  eq(to(r), "1!>1()", "a receipt is the photo itself")
  has(words(page(r.id)), "The photo will be filed as “Receipt, 29 Dec”.")
  r = reading({ { kind = "shopping", title = "List", lines = { "milk" } } })
  eq(to(r), "1>nil()", "the shopping list keeps none")
  r = reading({ { kind = "contact", title = "Paula Sample", person = "Paula Sample", phone = "030 5550100", save_as = "person" } })
  eq(to(r), "1>nil(1)", "nor a person, unless she says so")
  r = reading({ trip() }, { files = { { name = "a.txt", kind = "text", resource = 4 }, { name = "b.pdf", kind = "pdf", resource = 5 } } })
  eq(to(r), "2>nil(1)", "a text is all in the entry, and a file no entry stands on is not kept by itself")

  -- Two receipts, one photo.
  local function receipt(title) return { kind = "receipt", title = title, amount = 2, date = "2026-12-29", day_from = "full", files = { 1 } } end
  r = reading({ receipt("One"), receipt("Two") })
  has(page(r.id), 'data-read-own="2"', "a photo of its own can be chosen for the second")
  local status, json = call({ op = "own_photo", id = r.id, n = 2, name = "IMG_2.jpg" })
  eq(status .. json.file, "2002", "and is the next file")
  eq(to(r), "1!>1() 2!>2()", "it is filed as that one")
  lacks(page(r.id), 'data-read-open', "nothing is asked any more")
  status, json = call({ op = "own_photo", id = r.id, n = 2, name = "IMG_3.jpg" })
  eq(status .. json.file .. #N.get(env(), r.id).files, "20022", "another one takes the place of that, and leaves no empty one behind")
  eq(call({ op = "own_photo", id = r.id, n = 9, name = "x" }), 400, "there is no such entry")
end

-- ---------------------------------------------------------------------------
-- Saved, discarded, gone
-- ---------------------------------------------------------------------------

do
  fresh()
  local bad_day = trip()
  bad_day.title, bad_day.weekday = "Sports day", "saturday"
  local r = reading({ trip(), form(), { kind = "todo", title = "Bake a cake", date = "2027-01-20", day_from = "full", about = { THEO } }, bad_day })
  r.state = "saved"
  r.saved = {
    { n = 1, title = "Trip to the museum", url = "/group?id=77", text = "Fri 15 Jan, 08:00", notes = { "Football is that afternoon." }, offers = { { label = "Leave football out", op = { op = "x" } }, { label = "Put it on the list", op = { op = "y" }, taken = true } } },
    { n = 2, title = "Theo: Hand in the form", url = "/note?id=78" }, { n = 0, title = "Two shifts are off" },
  }
  N.save(env(), r)
  local html = page(r.id)
  local text = words(html)
  has(text, "2 entries are saved", "the line without a number is no entry")
  has(html, '<a href="/group?id=77">Trip to the museum</a>', "each leads to its page")
  has(text, "Football is that afternoon.")
  has(html, '{&quot;also&quot;:1,&quot;id&quot;:&quot;' .. r.id .. '&quot;,&quot;only&quot;:1,&quot;op&quot;:&quot;read_save&quot;}', "an offer goes through the reading, so that it can be undone with it")
  has(text, "Put it on the list: done")
  has(text, "Two shifts are off")
  has(text, "Undo all 2")
  has(text, "Left out")
  has(html, 'data-read-add="3"', "what was left out can be added")
  lacks(html, 'data-read-add="4"', "but for one with a question, which is asked here")
  has(html, " data-read-open>")
  lacks(html, 'data-read-add="1"')
  eq(call({ op = "change", id = r.id, changes = { { n = 3, on = true } } }), 200, "what is asked about it can be answered")
  eq(call({ op = "change", id = r.id, changes = { { n = 1, on = false } } }), 409, "what is saved does not change here")
  eq(call({ op = "change", id = r.id, changes = { { about = "all" } } }), 409, "")
  eq(N.list(env())[1].saved .. N.list(env())[1].left, "22", "")
  has(words(page()), "School letter, today 2 saved, 2 left out", "and in the list")
  eq(R.waiting_html(env()), "", "Today says nothing of it")
  local ok, err = pcall(A.OPS.read_discard, { id = r.id }, env())
  eq(tostring(ok) .. tostring(type(err) == "table" and err.user), "falseThis one is saved already. Undo that first.", "")
end

do
  fresh()
  local r = reading({ trip() })
  local html = R.waiting_html(env())
  has(words(html), "1 letter read, not saved yet Check it Discard")
  has(html, 'href="/plugins/family-hub/read?id=' .. r.id .. '"')
  eq(R.waiting_html(env(nil, { principal = JONASES })), "", "nobody else is told")
  eq(R.waiting_html(env(nil, { guest = true })), "", "")
  lib.today = "2027-01-04"
  has(words(R.waiting_html(env())), "kept until Wednesday", "towards the end of the week it says until when")
  lib.today = "2027-01-07"
  eq(R.waiting_html(env()), "", "and after it there is nothing")
  has(words(page(r.id)), "This reading is no longer kept")
  fresh()
  for i = 1, 5 do reading({ trip() }, { letter = "Letter " .. i }) end
  html = R.waiting_html(env())
  has(words(html), "5 letters read, not saved yet")
  eq(select(2, html:gsub(">Check it</a>", "")), 3, "three of them")
  has(html, "All that was read")

  r = N.list(env())[1]
  local out = A.OPS.read_discard({ id = r.id }, env())
  eq(out.message .. out.undo.op, "Discarded: " .. r.label .. ".read_reopen", "")
  has(words(page(r.id)), "This one is discarded")
  has(words(page(r.id)), "Nothing of it was saved. Bring it back Read another with AI")
  A.OPS.read_reopen(out.undo, env())
  eq(N.get(env(), r.id).state, "open", "brought back")
  has(words(page(r.id)), "Check what was read")
  for _, op in ipairs({ "read_discard", "read_reopen" }) do
    local ok, err = pcall(A.OPS[op], { id = r.id }, env(nil, { principal = JONASES }))
    eq(tostring(ok) .. tostring(type(err) == "table" and err.user), "falseThis reading is no longer kept.", op .. " is for her alone")
  end
  has(words(page(r.id, { principal = JONASES })), "This reading is no longer kept", "and so is the page")
  has(words(page("x' OR 1")), "This reading is no longer kept")
  has(words(page(N.create(env(), { kind = "recipe" }).id)), "This reading is no longer kept", "a recipe has a page of its own")
end

-- Whose it is: the button of the page is what the hub takes for an answer.
do
  fresh()
  local r = reading({ { kind = "event", title = "Trip to the museum", date = "2027-01-15", day_from = "full" }, { kind = "id_document", document_kind = "passport", number = "X1", expires_on = "2030-01-01" } })
  -- As public/family-hub-read.js sends it.
  local function press(label, from)
    local html = page(r.id)
    for which, args, text in html:sub((html:find(from, 1, true))):gmatch('<button[^>]-data%-read%-(a[bn]%l+)="([^"]*)"[^>]*>(.-)</button>') do
      if words(text):find(label, 1, true) then
        args = mah.json.decode((args:gsub("&quot;", '"'):gsub("&#91;", "["):gsub("&#93;", "]")))
        return call({ op = "change", id = r.id, changes = { which == "about" and { about = args } or { n = args.n, answers = { [args.key] = args.value } } } })
      end
    end
    error("no button " .. label .. ": " .. words(html))
  end
  eq(press("Theo", "<div"), 200, "of the whole letter")
  eq(names(N.get(env(), r.id).side.about), tostring(THEO), "Theo's")
  local whose = R.view(N.get(env(), r.id), env()).entries[2].notices[1]
  truthy(whose and whose.question, "the passport is asked about by itself")
  eq(press("Mira", 'id="read-2"'), 200, "")
  eq(names(R.view(N.get(env(), r.id), env()).entries[2].entry.about), "1", "it is Mira's")
  eq(names(N.get(env(), r.id).side.about), tostring(THEO), "and the letter is still Theo's")
  eq(press("Helga", 'id="read-2"'), 200, "or of somebody who does not live here")
  eq(names(R.view(N.get(env(), r.id), env()).entries[2].entry.about), tostring(family.HELGA), "")
end

-- Two of one name have their days beside them where the photo is given to one, and what is there already has a way back.
do
  fresh()
  local r = reading({ { kind = "event", title = "Vaccination", date = "2027-01-15", day_from = "full", about = { THEO }, files = { 1 } }, { kind = "event", title = "Vaccination", date = "2027-02-15", day_from = "full", about = { THEO }, files = { 1 } } })
  has(words(page(r.id)), "with “Vaccination, Fri 15 Jan” with “Vaccination, Mon 15 Feb”")
  fresh()
  row("event", 50, "Trip to the museum", { date = "2027-01-15", time = "08:00" }, { owner = THEO, description = "lunch box" })
  r = reading({ trip() })
  has(words(page(r.id)), "Everything here is in the hub already")
  has(page(r.id), '>Back to Today</a>')
end

eq(lib.large[1], nil, "no query for more than a hundred rows")
H.finish()
