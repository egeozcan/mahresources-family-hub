-- FH.readings and the tasks for the host's agent: what goes out, what is kept of the answer and for whom, and where there is
-- no agent. The fake host runs a task as the real one does: with its limits, and with nothing that writes in reach.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local family = dofile("tests/lua/family.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local R, N, D = FH.read, FH.readings, FH.dates
local lib, host, row, reset = family.lib, family.host, family.row, family.reset
local THEO, LENA = family.THEO, family.LENA
local agent, mah = host.agent, host.mah

local MIRAS = { userId = 11, username = "mira", role = "editor" }
local JONASES = { userId = 12, username = "jonas", role = "editor" }
local GUEST = { userId = 13, username = "guest", role = "guest" }
local PHOTO = { name = "IMG_1.jpg", kind = "image", size = 1000, width = 100, height = 100 }

-- The host keeps a value as JSON.
local set = mah.kv.set
mah.kv.set = function(key, value) set(key, key:find("^reading") and mah.json.decode(FH.json.encode(value)) or value) end

local endpoints = {}
mah.api = function(method, path, fn) endpoints[method .. " " .. path] = fn end
R.register()

local function env(principal) return N.env({ principal = principal or MIRAS }) end
local function call(path, body, principal)
  local out = { status = 200 }
  endpoints["POST " .. path]({ principal = principal or MIRAS, body = type(body) == "string" and body or FH.json.encode(body), status = function(code) out.status = code end, json = function(data) out.json = data end })
  return out.status, out.json
end
local function readings() return #mah.kv.list("reading:") end
local function run(id, given, answer)
  given.principal = given.principal or MIRAS
  return agent.run(id, given, answer)
end
local function fresh(today)
  reset(today)
  for _, key in ipairs(mah.kv.list("reading")) do mah.kv.delete(key) end
  host.pages, host.asked = {}, {}
end

-- ---------------------------------------------------------------------------
-- What is registered, and where it is not
-- ---------------------------------------------------------------------------

do
  eq(plugin.optional_capabilities[1] .. plugin.optional_capabilities[2] .. plugin.optional_capabilities[3], "agenthttpactions", "what the hub can do without")
  for _, name in ipairs(plugin.capabilities) do falsy(name == "agent" or name == "http" or name == "actions", "is nothing it needs: " .. name) end
  local count = 0
  for id, task in pairs(agent.tasks) do
    count = count + 1
    truthy(id:find("^[a-z0-9_%-]+$") and task.label ~= "" and task.purpose ~= "", id .. " has a title and says what it is for")
  end
  eq(count, 4, "four tasks")
  eq(agent.tasks.read.files.max .. agent.tasks.recipe.files.max .. agent.tasks.ingredients.files.max .. tostring(agent.tasks.dinners.files), "6410nil", "with so many files")

  local held = { mah.agent, mah.http, mah.action }
  mah.agent, mah.http, mah.action = nil, nil, nil
  local before = FH.util.copy(endpoints)
  R.register()
  truthy(before["POST api/reading"], "a host without the agent has the endpoints all the same")
  local status = R.status()
  eq(tostring(status.available) .. tostring(status.link) .. tostring(status.images), "falsefalsefalse", "and offers nothing")
  eq(#status.lines, 1, "one line for the administrator")
  truthy(status.lines[1].text:find("older than it", 1, true) and status.lines[1].href == "/plugins/manage", "with what may be the reason, and the way")
  mah.agent, mah.http, mah.action = unpack(held)

  local function lines()
    local out = {}
    for i, line in ipairs(R.status().lines) do out[i] = line.text end
    return table.concat(out, " ")
  end
  eq(lines(), "", "where all is allowed nothing is said")
  eq(tostring(R.status().library) .. tostring(R.status().link), "truetrue", "")
  mah.http = nil
  truthy(lines():find("“http” is not allowed", 1, true), "http alone withheld")
  eq(R.status().available, true, "does not stop the rest")
  mah.http, mah.action = held[2], nil
  truthy(lines():find("“actions” is not allowed", 1, true), "actions alone withheld")
  mah.action = held[3]
  local was = agent.status
  for reason, words in pairs({ off = "Turn it on in the settings", not_configured = "not set up yet", plain_http = "tick “Also over plain HTTP” in the settings" }) do
    agent.status = { available = false, reason = reason, images = true, pdf = true }
    truthy(lines():find(words, 1, true), "the reason " .. reason)
    eq(R.status().images, false, "and no button for photos")
  end
  agent.status = { available = false, reason = "not_allowed" }
  eq(lines(), "", "a guest is told nothing")
  agent.status = { available = true, images = false, pdf = false }
  eq(tostring(R.status().available) .. tostring(R.status().images) .. tostring(R.status().pdf), "truefalsefalse", "a model that reads only text")
  truthy(lines():find("reads text only, so photos and PDFs cannot be read", 1, true), "which the administrator is told")
  eq(R.status().lines[1].href, "/admin/settings#ai-plugin", "with the way to where it is chosen")
  agent.status = was
end

-- ---------------------------------------------------------------------------
-- What goes out
-- ---------------------------------------------------------------------------

local LETTER = { letter = "School letter", letter_date = "2026-12-29", entries = {
  { n = 1, kind = "event", title = "Trip to the museum", date = "2027-01-15", day_from = "no_year", weekday = "friday", time = "08:00", about = { "Theo" }, bring = { "lunch box" }, quote = "Friday, 15 January", files = { 1 } },
  { n = 2, kind = "todo", title = "Hand in the form", date = "2027-01-13", day_from = "no_year", weekday = "wednesday", about = { "Theo" } },
} }

-- Whatever a task sends, in one text.
local function all_of(sent) return FH.json.encode({ sent.instructions or "", sent.text, sent.material }) end
local PRIVATE = { "1988", "1986", "2019", "2014", "1954", "04%-02", "08%-19", "05%-11", "09%-30", "02%-03", "Example Street", "5550199", "blood", "birthday", "allerg", "health" }
local function keeps_private(sent, what, but)
  local text = all_of(sent):lower()
  for _, word in ipairs(PRIVATE) do if word ~= but then falsy(text:find(word:lower()), what .. " sends nothing like " .. word) end end
end

do
  fresh()
  row("event", 50, "Theo at the doctor", { date = "2027-01-15" })
  local _, sent = run("read", { files = { PHOTO }, params = { note = "this is for Theo", text = "Dear parents", key = "k-1" } }, LETTER)
  eq(#sent.files, 1, "the photo goes along")
  eq(sent.material[1].text .. sent.material[1].name, "Dear parentsThe pasted text", "what was pasted goes as material")
  truthy(sent.text:find("The family says about it: this is for Theo", 1, true), "her hint in words")
  truthy(sent.instructions:find("Theo (child)", 1, true), "first names and roles")
  falsy(all_of(sent):find("Theo Example", 1, true), "and not the whole name")
  falsy(all_of(sent):find("doctor", 1, true), "nor what is in the hub")
  falsy(all_of(sent):lower():find("peanut"), "nor what he cannot eat")
  keeps_private(sent, "read")
  eq(#lib.asked > 0, true, "")

  local _, _, why = run("read", { params = { note = "only a hint" } }, LETTER)
  eq(why, "There is nothing to read yet. Choose a photo or a PDF, or paste the text.", "nothing to read is refused with a sentence")
  _, _, why = run("read", { params = { text = ("word "):rep(5000) } }, LETTER)
  eq(why, "That text is too long. 20000 characters can be read at once.", "and so is a book")
  _, sent = run("read", { files = { PHOTO }, params = { after = "14 March", first = "1" } }, LETTER)
  truthy(sent.text:find("Only what comes after “14 March”", 1, true), "the rest of a year planner")
  truthy(sent.text:find("Only the first part of it", 1, true), "or its first part")
end

-- ---------------------------------------------------------------------------
-- A letter, kept
-- ---------------------------------------------------------------------------

do
  fresh()
  local result = run("read", { files = { PHOTO }, resources = { { id = 5, name = "scan.pdf", content_type = "application/pdf" } }, params = { key = "k-1", note = "for Theo" }, conversation = "conv7" }, LETTER)
  eq(result.redirect, "/plugins/family-hub/read?id=" .. result.id, "the answer is the address of its page")
  local r = N.get(env(), result.id)
  eq(r.kind .. " " .. r.state .. " " .. r.letter .. " " .. r.letter_date, "letter open School letter 2026-12-29", "what it is")
  eq(r.conversation .. " " .. r.key .. " " .. r.hint, "conv7 k-1 for Theo", "with what belongs to it")
  eq(r.files[1].kind .. r.files[2].kind .. r.files[2].resource, "imagepdf5", "the files by their numbers, those of the device first")
  eq(#r.entries .. tostring(r.quiet), "2nil", "")
  falsy(FH.json.encode(r):find("museum\",\"url", 1, true), "")
  eq(N.get(env(JONASES), result.id), nil, "nobody else can open it")
  eq(#N.list(env(JONASES)), 0, "nor see it in his list")
  eq(N.get(env(), "../" .. result.id), nil, "an id is letters and digits")
  eq(N.get(env(), nil), nil, "")
  local off = N.create(N.env({}), { kind = "letter" })
  eq(N.get(N.env({}), off.id).id, off.id, "with the sign-in off all of them are one account")
  eq(N.get(env(), off.id), nil, "which is not hers")
  eq(N.get(N.env({ principal = { role = "editor" } }), off.id), nil, "and not that of one without a number")
  local many = {}
  for _ = 1, 50 do many[N.create(env(), { kind = "letter" }).id] = true end
  eq(#FH.util.sorted_keys(many), 50, "no two have one id")
end

do -- nothing found, and everything there already
  fresh()
  local none = run("read", { files = { PHOTO } }, { entries = {} })
  eq(N.get(env(), none.id).quiet, true, "nothing found is nothing to be reminded of")
  row("event", 50, "Trip to the museum", { date = "2027-01-15", time = "08:00" }, { owner = THEO, description = "Please bring:\nlunch box" })
  row("todo", 60, "Theo: hand in the form", { due = "2027-01-13" })
  local there = run("read", { files = { PHOTO } }, LETTER)
  eq(N.get(env(), there.id).quiet, true, "and neither is a letter that is in the hub")
  local status, json = call("api/reading", { op = "change", id = there.id, changes = { { n = 1, on = true } } })
  eq(status .. tostring(json.ticked), "2001", "but for one she has ticked something on")
  eq(N.get(env(), there.id).quiet, nil, "")
end

do -- a week, counted from the last time she did something
  fresh()
  local id = run("read", { files = { PHOTO }, params = {} }, LETTER).id
  local e = env()
  truthy(N.keep_photo(e, N.get(e, id), 1, mah.util.base64.encode("\255\216\255\224abc")), "")
  lib.today = "2027-01-02"
  eq(N.list(env())[1].last, nil, "on the fourth day nothing is said")
  lib.today = "2027-01-03"
  local one = N.list(env())[1]
  eq(tostring(one.last) .. one.until_day, "true2027-01-06", "from the fifth it says until when")
  eq(one.label .. one.day .. one.count .. one.state, "School letter2026-12-302open", "what a line about it needs")
  eq(call("api/reading", { op = "change", id = id, changes = { { n = 1, fields = { time = "8:30" } } } }), 200, "")
  lib.today = "2027-01-10"
  truthy(N.get(env(), id), "a change makes it a week again")
  lib.today = "2027-01-11"
  eq(N.get(env(), id), nil, "after the week it is gone")
  eq(#mah.kv.list("reading"), 0, "and its photo with it")
  local status, json = call("api/reading", { op = "change", id = id, changes = {} })
  eq(status .. json.error .. tostring(json.gone), "404This reading is no longer kept.true", "which is said")
  N.create(env(JONASES), { kind = "letter" })
  lib.today = "2027-02-11"
  N.list(env())
  eq(readings(), 0, "whoever looks takes away what others have left")
end

do -- "3 saved, 1 left out"
  fresh()
  local e = env()
  local r = N.create(e, { kind = "letter", letter = "School letter", entries = { { n = 1 }, { n = 2 }, { n = 3 }, { n = 4 } } })
  r.state, r.saved = "saved", { { n = 1 }, { n = 2 }, { n = 4 } }
  N.save(e, r)
  local one = N.list(e)[1]
  eq(one.state .. one.saved .. one.left, "saved31", "")
  local status = call("api/reading", { op = "change", id = r.id, changes = {} })
  eq(status, 409, "one that is saved does not change under the page")
end

-- ---------------------------------------------------------------------------
-- Her side of it
-- ---------------------------------------------------------------------------

do
  fresh()
  local id = run("read", { files = { PHOTO } }, LETTER).id
  local function change(changes, principal) return call("api/reading", { op = "change", id = id, changes = changes }, principal) end
  local status, json = change({ { n = 1, on = false }, { n = 2, fields = { title = "Hand in [the form]", time = "25:00", date = "2027-01-14", about = { LENA, 77 }, id = 5 }, answers = { there = "new" } } })
  eq(status, 200, "")
  local refused = {}
  for i, one in ipairs(json.refused) do refused[i] = one.n .. one.field end
  table.sort(refused)
  eq(table.concat(refused, " "), "2id 2time", "what cannot be used comes back")
  eq(json.ticked, 1, "with how many will be saved")
  local side = N.get(env(), id).side.entries
  eq(tostring(side["1"].on), "false", "a tick that was taken away")
  eq(side["2"].fields.title .. side["2"].fields.date .. #side["2"].fields.about .. side["2"].answers.there, "Hand in (the form)2027-01-141new", "her fields, checked like those of an AI")
  eq(N.get(env(), id).entries[2].title, "Hand in the form", "and what was read stays beside them")
  change({ { n = 2, fields = { time = "", kind = "event" }, answers = { there = "" } } })
  side = N.get(env(), id).side.entries
  eq(side["2"].fields.time .. side["2"].fields.kind .. tostring(side["2"].answers and side["2"].answers.there), "eventnil", "an emptied field, another kind, an answer taken back")
  change({ { n = 2, fields = { kind = "receipt", store = "Example Store", amount = "12.50" } } })
  local view = R.view(N.get(env(), id), env())
  eq(view.entries[2].entry.kind .. view.entries[2].entry.store .. view.entries[2].entry.amount, "receiptExample Store12.5", "the fields are those of the new kind")
  change({ { n = 2, fields = { kind = "todo" } } })
  eq(N.get(env(), id).side.entries["2"].fields.kind, nil, "back to what it was")
  change({ { about = { THEO }, answers = { gone = "x" } } })
  eq(N.get(env(), id).side.about[1] .. N.get(env(), id).side.answers.gone, "3x", "what goes for all of it")
  change({ { about = "all" } })
  eq(N.get(env(), id).side.about, "all", "")
  change({ { about = "" }, "text", { n = 99, on = true }, { n = "1", on = "yes" } })
  eq(N.get(env(), id).side.about, nil, "")
  eq(change({}, GUEST), 403, "a guest changes nothing")
  eq(change({}, JONASES), 404, "nor does another account")
  eq(call("api/reading", "no json"), 400, "")
  eq(call("api/reading", { op = "else", id = id }), 400, "")
end

do -- a copy of a photo
  fresh()
  local id = run("read", { files = { PHOTO, { name = "a.pdf", kind = "pdf", size = 5 } } }, LETTER).id
  local jpeg = mah.util.base64.encode("\255\216\255\224" .. ("x"):rep(100))
  local function keep(n, data) return (call("api/reading", { op = "keep_photo", id = id, n = n, jpeg = data })) end
  eq(keep(1, jpeg), 200, "is kept")
  local status, json = call("api/reading", { op = "photo", id = id, n = 1 })
  eq(status .. tostring(json.jpeg == jpeg), "200true", "and handed out")
  eq(call("api/reading", { op = "photo", id = id, n = 1 }, JONASES), 404, "to her alone")
  eq(call("api/reading", { op = "photo", id = id, n = 2 }), 404, "")
  eq(keep(2, jpeg), 400, "of a PDF there is none")
  eq(keep(3, jpeg), 400, "nor of what was not sent")
  eq(keep(1, mah.util.base64.encode("<svg onload=x>")), 400, "nothing but a JPEG")
  eq(keep(1, "no base64!"), 400, "")
  eq(keep(1, ("A"):rep(1000000)), 400, "nothing too large")
end

-- ---------------------------------------------------------------------------
-- A correction
-- ---------------------------------------------------------------------------

do
  fresh()
  local id = run("read", { files = { PHOTO } }, LETTER).id
  call("api/reading", { op = "change", id = id, changes = { { n = 2, fields = { time = "09:00" } }, { n = 1, on = false } } })
  local fix = { entries = { { n = 1, kind = "event", date = "2027-01-22", day_from = "full" }, { kind = "todo", title = "Bring cake", about = { "Lena" }, files = { 1, 2 } } } }
  local result, sent = run("read", { params = { reading = id, fix = "The trip is on the 22nd, and Lena brings cake" }, previous = LETTER, conversation = "c1" }, fix)
  eq(result.id, id, "it stays the same reading")
  eq(sent.instructions, nil, "a follow-up keeps its instructions")
  eq(sent.material[1].name, "The list as it stands", "the list goes along as material")
  truthy(sent.material[1].text:find("Time: 09:00", 1, true), "with her changes")
  truthy(sent.material[1].text:find("(left out)", 1, true), "and what she left out")
  truthy(sent.text:find("What is wrong or missing: The trip is on the 22nd", 1, true), "")
  keeps_private(sent, "a correction")
  local r = N.get(env(), id)
  eq(#r.entries .. r.entries[1].date .. r.entries[3].n .. #r.entries[3].files, "32027-01-2231", "the differences are put in")
  eq(r.side.entries["2"].fields.time .. tostring(r.side.entries["1"].on), "09:00false", "her side stays")
  eq(readings(), 1, "and there is no second one")

  -- The host has forgotten the conversation: the same as a new request, with the photo and without.
  local again, whole = run("read", { params = { reading = id, fix = "No cake" }, files = { PHOTO }, conversation = "c2" }, { taken_out = { 3 }, entries = {} })
  eq(again.id, id, "a new request goes into the same reading")
  truthy(whole.instructions and whole.reply, "with instructions and schema")
  eq(#whole.files, 1, "and with its photo")
  r = N.get(env(), id)
  eq(tostring(r.entries[3].out) .. r.conversation, "truec2", "")
  local _, bare = run("read", { params = { reading = id, fix = "The trip is at 9" }, conversation = "c3" }, { entries = { { n = 1, kind = "event", time = "09:00" } } })
  eq(#bare.files, 0, "without the photo only the list goes")
  eq(N.get(env(), id).entries[1].time, "09:00", "and is enough")

  local _, _, why = run("read", { params = { reading = id, fix = " " }, previous = LETTER }, fix)
  eq(why, "Write what is wrong or missing first.", "")
  _, _, why = run("read", { params = { reading = id, fix = "x" }, principal = JONASES }, fix)
  eq(why, "This reading is no longer kept. Read the letter again.", "another account corrects nothing")
  r = N.get(env(), id)
  r.state = "saved"
  N.save(env(), r)
  _, _, why = run("read", { params = { reading = id, fix = "x" } }, fix)
  eq(why, "This one is saved or put away already. Take that back first, then it can be corrected.", "nor does she one that is saved")
end

do -- the rest of a year planner is a reading of its own
  fresh()
  local first = run("read", { files = { PHOTO }, params = { note = "for Theo, 1b" } }, { more = true, more_after = "14 March", entries = { { kind = "event", title = "Sports day", date = "2027-03-14", day_from = "full", about = { "Theo" } } } })
  local begun = N.get(env(), first.id)
  N.change(env(), begun, { { about = "all" } })
  N.save(env(), begun)
  local rest, sent = run("read", { files = { PHOTO }, params = { after = "14 March", rest_of = first.id } }, { entries = { { kind = "event", title = "Sports day", date = "2027-03-20", day_from = "full", about = { "Theo" } } } })
  eq(readings(), 2, "")
  eq(N.get(env(), rest.id).rest_of, first.id, "that knows the first")
  truthy(sent.text:find("The family says about it: for Theo, 1b", 1, true) and sent.text:find("Only what comes after \226\128\15614 March", 1, true), "and is asked for with what she said about the first")
  eq(N.get(env(), rest.id).hint, "for Theo, 1b", "as a third one would be")
  eq(N.get(env(), rest.id).side.about, "all", "whom it is about is not asked twice")
  eq(#N.get(env(), first.id).entries, 1, "which does not grow")
end

do -- a roster is joined, but for a day with another shift
  fresh()
  row("event", 81, "Late shift", { date = "2027-01-13", time = "14:00", kind = "shift" }, { owner = family.JONAS })
  local entries = {}
  for i = 11, 14 do entries[#entries + 1] = { kind = "event", title = "Early shift", shift = "early", date = "2027-01-" .. i, day_from = "full", time = "06:00", about = { "Jonas" } } end
  local r = N.get(env(), run("read", { files = { PHOTO } }, { entries = entries }).id)
  local spans = {}
  for i, e in ipairs(r.entries) do spans[i] = e.n .. ":" .. e.date:sub(9) .. (e.ends_on and "-" .. e.ends_on:sub(9) or "") end
  eq(table.concat(spans, " "), "1:11-12 2:13 3:14", "")
end

do -- an answer that is none of the kind
  fresh()
  local r = N.get(env(), run("read", { files = { PHOTO } }, { letter = "[plugin:x]", entries = { { kind = "event", title = "<script>[meta path=x]", files = { 1, 9 }, date = "2027-01-15", about = { "Mallory" } } } }).id)
  falsy(FH.json.encode(r):find("[<>]"), "what is kept has no HTML")
  eq(r.letter .. #r.entries[1].files .. tostring(r.entries[1].about), "(plugin:x)1nil", "")
end

-- ---------------------------------------------------------------------------
-- A recipe
-- ---------------------------------------------------------------------------

local SOUP = { title = "Lentil soup", lines = { "200 g red lentils", "2 carrots" }, steps = "Cook it.", servings = 4, cook_minutes = 30, course = "main", also = { "Potato salad", "[x]" } }
do
  fresh()
  lib.rows[3].meta.health.allergies = "severe peanut allergy (since 2021); hay fever, penicillin; carrots"
  local got, sent = run("recipe", { files = { PHOTO }, params = { key = "k-2" } }, SOUP)
  eq(got.fields.name .. "|" .. got.fields.ingredients .. "|" .. got.fields.how .. "|" .. got.fields.servings .. "|" .. got.fields.cook_minutes .. "|" .. got.fields.course, "Lentil soup|200 g red lentils\n2 carrots|Cook it.|4|30|main", "the fields of the form")
  eq(got.also[1] .. got.also[2], "Potato salad(x)", "what else is on the page")
  eq(got.warning, "Contains carrots: Theo.", "an allergy at home is named at once")
  eq(N.get(env(), got.id).kind .. N.get(env(), got.id).key, "recipek-2", "and the reading is there after a reload")
  eq(sent.text, "", "with a photo nothing else goes out")
  keeps_private(sent, "a recipe from a photo")
  eq(run("recipe", { files = { PHOTO } }, { title = "A cat" }).found, false, "a photo of something else")
  eq(run("recipe", { files = { PHOTO }, params = { which = "Potato salad" } }, function(out) return { title = out.text:match("Read only this one: (.+)$"), lines = { "1 kg potatoes" } } end).fields.name, "Potato salad", "the other one on the page")

  -- Only a name.
  got, sent = run("recipe", { params = { name = "Satay noodles", eat = "3" } }, SOUP)
  truthy(sent.text:find("A recipe for: Satay noodles\nFor 3 people.", 1, true), "what goes out for a suggestion")
  truthy(sent.text:find("not eaten here: peanut.", 1, true), "what to leave out, by the thing")
  keeps_private(sent, "a suggestion")
  falsy(all_of(sent):find("Theo", 1, true) or all_of(sent):find("severe", 1, true) or all_of(sent):find("2021", 1, true) or all_of(sent):find("hay", 1, true) or all_of(sent):find("penicillin", 1, true), "and never whose it is, how bad, or what is no food")
  eq(got.fields.how, "Suggested by an AI, not tried yet\n\nCook it.", "it says that nobody has tried it")
  eq(got.fields.name .. tostring(got.suggested), "Satay noodlestrue", "under the name she gave")
  sent = select(2, run("recipe", { params = { name = "Pie" } }, SOUP))
  eq(run("recipe", { params = { name = "Pie" } }, { lines = { "3 apples" } }).fields.how, "Suggested by an AI, not tried yet", "also where it has no steps")
  truthy(sent.text:find("For 4 people.", 1, true), "for as many as live here")
  local _, _, why = run("recipe", { params = {} }, SOUP)
  eq(why, "Write the name of the dish first, or choose a photo.", "")
  local _, _, long = run("recipe", { params = { text = ("egg "):rep(6000) } }, SOUP)
  eq(long, "That text is too long. 20000 characters can be read at once.", "nothing is cut off without a word")
  _, sent = run("recipe", { params = { text = "Take 3 eggs" } }, SOUP)
  eq(sent.material[1].text, "Take 3 eggs", "a pasted text is material")
end

do -- from a link
  fresh()
  host.pages["https://example.org/soup"] = { body = '<script type="application/ld+json">{"@type":"Recipe","name":"Lentil soup","recipeIngredient":["200 g lentils"],"recipeYield":4}</script>' }
  host.pages["https://example.org/words"] = { body = "<title>Pie</title><h1>Pie</h1><p>Take 3 eggs [x].</p>" }
  local asked = agent.status
  agent.status = { available = false, reason = "plain_http" }
  local status, json = call("api/recipe-page", { link = "example.org/soup", key = "k-3" })
  eq(status .. json.fields.name .. json.fields.ingredients .. json.fields.servings .. json.fields.link, "200Lentil soup200 g lentils4https://example.org/soup", "without an AI, where there is none too")
  eq(N.get(env(), json.id).entries[1].title .. tostring(N.get(env(), json.id).conversation), "Lentil soupnil", "the reading is kept")
  status, json = call("api/recipe-page", { link = "https://example.org/words" })
  eq(status .. tostring(json.found) .. tostring(json.ai) .. json.message, "200falsefalseThis page does not say its ingredients in a way the hub can read. Copy the ingredients from there and paste them here.", "a page without it")
  agent.status = asked
  json = select(2, call("api/recipe-page", { link = "https://example.org/words" }))
  eq(json.ai, true, "which an AI may read, where there is one")
  json = select(2, call("api/recipe-page", { link = "https://example.org/none" }))
  eq(json.message, "There is no page at that address. Copy the ingredients from there and paste them here.", "no page")
  eq(json.ai, false, "is nothing for an AI")
  eq(call("api/recipe-page", { link = "javascript:alert(1)" }), 400, "")
  eq(call("api/recipe-page", { link = "https://example.org/soup" }, GUEST), 403, "a guest fetches nothing")
  local before = #host.asked
  local got, sent = run("recipe", { params = { link = "https://example.org/words" } }, { title = "Pie", lines = { "3 eggs" } })
  eq(#host.asked, before + 1, "the task fetches the page again")
  eq(sent.material[1].text .. "|" .. sent.material[1].name, "Pie\nPie\nTake 3 eggs (x).|The page of the recipe", "and sends its words as material")
  eq(got.fields.link, "https://example.org/words", "the link is kept")
  local _, _, why = run("recipe", { params = { link = "https://example.org/none" } }, SOUP)
  eq(why, "There is no page at that address. Copy the ingredients from there and paste them into the form.", "")
  local held = mah.http
  mah.http = nil
  eq(call("api/recipe-page", { link = "https://example.org/soup" }), 409, "a host that lets nobody out")
  local _, _, shut = run("recipe", { params = { link = "https://example.org/words" } }, SOUP)
  truthy(shut:find("may not open web pages", 1, true), "")
  mah.http = held
end

-- ---------------------------------------------------------------------------
-- The ingredients of several recipes
-- ---------------------------------------------------------------------------

do
  fresh()
  row("recipe", 90, "Goulash")
  row("recipe", 91, "Helga's stew")
  row("recipe", 92, "Pie", {}, { description = "From [example.org](https://example.org/pie)" })
  row("recipe", 93, "Pasta", {}, { description = "## Ingredients\n\n- 500 g pasta" })
  row("recipe", 94, "Dumplings")
  row("recipe", 95, "Waffles", { source_url = "https://example.org/gone" })
  row("photo", 70, "stew.jpg", {}, { content_type = "image/jpeg", notes = 91 })
  row("photo", 71, "dumplings.jpg", {}, { content_type = "image/jpeg", notes = 94 })
  host.pages["https://example.org/pie"] = { body = "<p>Take 3 apples.</p>" }
  local got, sent = run("ingredients", { params = { recipes = { "90", "91", "92", "93", "94", "95", "x" }, eat = { "4", "6", "2" } }, resources = { { id = 70, name = "stew.jpg", content_type = "image/jpeg" } } },
    { recipes = { { n = 1, lines = { "1 kg beef", "[x]" } }, { n = 2, lines = { "2 onions" }, servings = 8 }, { n = 9, lines = { "nothing" } }, { n = 1, lines = { "twice" } } } })
  eq(sent.text:match("^[^\n]+"), "Recipe 1: Goulash. Only the name, for 4 people.", "one that has only a name")
  truthy(sent.text:find("Recipe 2: Helga's stew. Its photo:", 1, true), "one with its photo")
  truthy(sent.text:find("Recipe 3: Pie. Its page:\nTake 3 apples.", 1, true), "one with its page")
  falsy(sent.text:find("Pasta", 1, true), "one that has its ingredients is left out")
  eq(#sent.files .. sent.files[1], "1stew.jpg", "")
  truthy(sent.text:find("not eaten here: peanuts.", 1, true), "")
  keeps_private(sent, "ingredients")
  local r = N.get(env(), got.id)
  -- Its page comes before its photo, and the photo where the page is gone. Three pages at once, and no fourth.
  host.pages["https://example.org/stew"] = { body = '<script type="application/ld+json">{"@type":"Recipe","name":"Stew","recipeIngredient":["2 onions"],"recipeYield":8}</script>' }
  row("recipe", 96, "Stew", { source_url = "https://example.org/stew" })
  row("photo", 72, "stew-2.jpg", {}, { content_type = "image/jpeg", notes = 96 })
  row("recipe", 97, "Pancakes", { source_url = "https://example.org/gone-2" })
  row("photo", 73, "pancakes.jpg", {}, { content_type = "image/jpeg", notes = 97 })
  local both = { { id = 72, name = "stew-2.jpg", content_type = "image/jpeg" }, { id = 73, name = "pancakes.jpg", content_type = "image/jpeg" } }
  local _, second = run("ingredients", { params = { ["recipes[]"] = { "96", "97" } }, resources = both }, { recipes = {} })
  truthy(second.text:find("Recipe 1: Stew. Its page:\nStew\nFor 8 people\n2 onions", 1, true), "the page of one that has both, with for how many it is")
  truthy(second.text:find("Recipe 2: Pancakes. Its photo:", 1, true), "the photo of one whose page is gone")
  eq(table.concat(second.files, ","), "pancakes.jpg", "and no photo that is not needed")
  local ids = {}
  for i = 1, 4 do
    host.pages["https://example.org/p" .. i] = { body = "<p>Take " .. i .. " eggs.</p>" }
    row("recipe", 200 + i, "Pie " .. i, { source_url = "https://example.org/p" .. i })
    ids[i] = tostring(200 + i)
  end
  local many, third = run("ingredients", { params = { recipes = ids } }, { recipes = { { n = 1, lines = { "1 egg" } }, { n = 2, lines = { "2 eggs" } }, { n = 3, lines = { "3 eggs" } } } })
  falsy(third.text:find("Pie 4", 1, true), "a fourth page")
  eq(table.concat(N.get(env(), many.id).missed, ","), "Pie 4", "waits for the next press")
  eq(r.entries[1].recipe_id .. table.concat(r.entries[1].lines, ",") .. r.entries[1].from .. r.entries[1].servings, "901 kg beef,(x)suggested4", "a suggestion is marked, and is for as many as was asked")
  eq(r.entries[2].title .. r.entries[2].from .. r.entries[2].servings .. r.entries[2].eat, "Helga's stewphoto86", "what was read says for how many it is")
  eq(table.concat(r.missed, ", "), "Dumplings, Waffles, Pie", "one with a photo or a page that did not go is never made up, and neither is one without an answer")
  local why, _
  _, _, why = run("ingredients", { params = { recipes = "93" } }, {})
  eq(why, "These recipes have their ingredients already.", "")
  _, _, why = run("ingredients", { params = { recipes = { "94" } } }, {})
  eq(why, "Not read this time: Dumplings. Open the recipe and paste the ingredients there.", "")
end

-- ---------------------------------------------------------------------------
-- Ideas for the empty days
-- ---------------------------------------------------------------------------

do
  fresh()
  row("recipe", 90, "Goulash", {}, { description = "## Ingredients\n\n- 1 kg beef" })
  row("week_plan", 80, "Week", { week_of = "2026-12-28", dinners = { monday = "Pasta", tuesday = "https://example.org/lentil-soup" } })
  row("week_plan", 81, "Week", { week_of = "2026-11-02", dinners = { monday = "Long ago" } })
  local got, sent = run("dinners", { params = { days = { "2026-12-31", "2027-01-01", "2026-12-01", "x" }, wish = "use up the pumpkin" } },
    { ideas = { { day = "2027-01-01", dish = "Pumpkin risotto", reason = "uses up the pumpkin", minutes = 40 }, { day = "2026-12-31", dish = "[Goulash]" }, { day = "2027-01-05", dish = "Not asked" }, { day = "2027-01-01", dish = "Second" } } })
  truthy(sent.text:find("A dinner for: 2026-12-31 (Thursday 31 December), 2027-01-01 (Friday 1 January).\nFor 4 people.\nThe family's wish: use up the pumpkin", 1, true), "the days, how many and the wish")
  truthy(sent.text:find("Mon 28 Dec: Pasta\nTue 29 Dec: Lentil soup", 1, true), "what there was lately, a link by its name")
  falsy(sent.text:find("Long ago", 1, true), "and not what was longer ago")
  truthy(sent.text:find("The family's recipes:\nGoulash", 1, true), "")
  keeps_private(sent, "ideas")
  falsy(all_of(sent):find("Theo", 1, true) or all_of(sent):find("Mira", 1, true), "no name goes out")
  local r = N.get(env(), got.id)
  eq(#r.entries .. r.entries[1].day .. r.entries[1].dish .. r.entries[2].dish .. r.entries[2].reason .. r.entries[2].minutes, "22026-12-31(Goulash)Pumpkin risottouses up the pumpkin40", "one idea for each day that was asked, in their order")
  call("api/reading", { op = "change", id = got.id, changes = { { n = 1, on = false }, { n = 2, on = true } } })
  -- Another one for that day.
  local again, more = run("dinners", { params = { ["days[]"] = { "2026-12-31" }, reading = got.id } }, { ideas = { { day = "2026-12-31", dish = "Omelette" } } })
  truthy(more.text:find("so something else: (Goulash), Pumpkin risotto.", 1, true), "")
  r = N.get(env(), again.id)
  eq(again.id == got.id and r.entries[1].dish .. r.entries[2].dish, "OmelettePumpkin risotto", "takes the place of the first in the same list")
  eq(tostring(r.side.entries["1"]) .. tostring(r.side.entries["2"].on), "niltrue", "and the tick of the other stays")
  local _, _, why = run("dinners", { params = { days = { "2020-01-01" } } }, {})
  eq(why, "Tick a day first.", "")
end

-- ---------------------------------------------------------------------------
-- Not without the hub, and never into the library
-- ---------------------------------------------------------------------------

do
  fresh()
  local held = host.kv[FH.KV_TAXONOMY]
  host.kv[FH.KV_TAXONOMY] = nil
  local _, _, why = run("read", { files = { PHOTO } }, LETTER)
  eq(why, "Family hub has not been set up yet.", "")
  eq(call("api/recipe-page", { link = "https://example.org/soup" }), 409, "")
  host.kv[FH.KV_TAXONOMY] = held
  agent.status = { available = false, reason = "not_allowed" }
  local _, _, reason = run("read", { files = { PHOTO }, principal = GUEST }, LETTER)
  eq(reason, "not_allowed", "the host lets no guest in")
  agent.status = { available = true, images = true, pdf = true }
  local task = agent.tasks.dinners
  local prepare = task.prepare
  task.prepare = function() mah.db.create_note({ name = "x" }) end
  local ok, err = pcall(run, "dinners", { params = {} }, {})
  task.prepare = prepare
  eq(tostring(ok) .. tostring(tostring(err):find("not available in an agent task", 1, true) ~= nil), "falsetrue", "and the fake host refuses what the real one refuses")
  eq(D.parse(lib.today) ~= nil, true, "")
end

-- Over all of the above: a hundred rows at most, but for the files of one recipe, which FH.memories.held lists for everybody.
for _, q in ipairs(lib.large) do truthy(q:find("^1000: type = resource AND notes = %d+ ORDER BY id ASC$"), "a query asks for a hundred rows at most: " .. q) end

H.finish()
