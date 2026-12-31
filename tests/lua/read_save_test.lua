-- FH.actions `read_save`, `read_undo` and `file_paper`: what was read from a letter, saved into a library that keeps it, and
-- taken out again. What the box can save is compared with the same thing typed into it.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local W = dofile("tests/lua/writable.lua")

local eq, truthy, falsy = H.eq, H.truthy, H.falsy
local A, R, N = FH.actions, FH.read, FH.readings
local lib, post, reset, dump, file = W.lib, W.post, W.reset, W.dump, W.file
local MIRA, JONAS, THEO, HELGA, LENA = W.MIRA, W.JONAS, W.THEO, W.HELGA, W.LENA
local MIRAS = W.MIRAS
local JONASES = { userId = 12, username = "jonas", role = "editor" }

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

local function env_of(principal) return N.env({ principal = principal or MIRAS }) end

-- A reading as the task keeps it, of an answer with these entries. `more` has `files`, a number of photos or a list of
-- files, and whatever else the answer says.
local function letter(entries, more)
  more = more or {}
  local reply = { entries = entries, more = more.more, more_after = more.more_after, letter = "School letter" }
  for i, e in ipairs(entries) do e.n, e.kind, e.day_from = e.n or i, e.kind or "event", e.day_from or "full" end
  local files = more.files or 0
  if type(files) == "number" then
    local n = files
    files = {}
    for i = 1, n do files[i] = { name = "IMG_" .. i .. ".jpg", kind = "image" } end
  end
  local env = env_of(more.principal)
  local answer = R.check(reply, env, { files = #files })
  local reading = N.create(env, { kind = "letter", files = files, entries = answer.entries, letter = answer.letter, more = answer.more, rest_of = more.rest_of })
  if more.side then
    for n, mine in pairs(more.side) do reading.side.entries[tostring(n)] = mine end
    reading.side.about, reading.side.answers = more.side.about, more.side.answers
    reading.side.entries.about, reading.side.entries.answers = nil, nil
    N.save(env, reading)
  end
  return reading.id
end
local function reading_of(id, principal) return N.get(env_of(principal), id) end
local function view_of(id)
  local view = R.view(reading_of(id), env_of())
  -- (An answer is kept by its value, so no question may have two of one.)
  for _, one in ipairs(view.entries) do for _, note in ipairs(one.notices) do
    local seen = {}
    for _, c in ipairs(note.choices or {}) do
      if seen[c.value] then eq(c.label, seen[c.value], "two answers are the same one: " .. note.text) end
      seen[c.value] = c.label
    end
  end end
  return view
end

-- Presses the button with this label under a question of entry n, or of the letter with n nil.
local function press(id, n, key, label)
  local reading, view, labels = reading_of(id), view_of(id), {}
  for _, note in ipairs(n and view.entries[n].notices or view.top) do
    for _, c in ipairs(note.key == key and note.choices or {}) do
      labels[#labels + 1] = c.label
      if c.label == label then
        eq(#N.change(env_of(), reading, { { n = n, answers = { [key] = c.value } } }), 0, "the answer can be used")
        N.save(env_of(), reading)
        return
      end
    end
  end
  error("no " .. label .. " under " .. key .. ": " .. table.concat(labels, " | "), 2)
end
local function change(id, changes)
  local reading = reading_of(id)
  local refused = N.change(env_of(), reading, changes)
  N.save(env_of(), reading)
  return refused
end

-- Saves as the page does: asks first, uploads what is to be kept, and sends that along. `more` goes into the op.
local function save(id, more, principal)
  local op = { op = "read_save", id = id }
  for k, v in pairs(more or {}) do op[k] = v end
  if not (more and more.photos) then
    op.check = true
    local first = post(op, principal)
    op.check = nil
    if not first.ok or next(first.open) then return first, 400 end
    local files = reading_of(id, principal).files
    op.photos, op.fresh = {}, {}
    for _, n in ipairs(first.keep) do
      op.photos[tostring(n)] = file(files[n].name)
      op.fresh[#op.fresh + 1] = op.photos[tostring(n)]
    end
  end
  return post(op, principal)
end
local function undo(id, more, principal)
  local op = { op = "read_undo", id = id }
  for k, v in pairs(more or {}) do op[k] = v end
  return post(op, principal)
end
local function saved(id) return reading_of(id).saved or {} end

local function event(id, name, date, more)
  more = more or {}
  local meta = { date = date }
  for _, key in ipairs({ "time", "time_to", "location", "ends_on", "repeats", "repeats_until", "skips", "with", "kind", "series", "round_of", "round", "called_off" }) do meta[key] = more[key] end
  local row = W.row("event", id, name, meta, more)
  row.tags, row.linked = {}, { notes = {}, groups = {} }
  return row
end
local function todo(id, name, due, more)
  more = more or {}
  local row = W.row("todo", id, name, { due = due, status = "open", time = more.time, repeats = more.repeats, school_days = more.school_days, with = more.with }, more)
  row.tags, row.linked = {}, { notes = {}, groups = {} }
  return row
end
local function group(carrier, id, name, meta, more)
  local row = W.row(carrier, id, name, meta, more)
  row.tags, row.linked = {}, { notes = {}, groups = {} }
  return row
end
-- The same entry with more in it.
local function plus(entry, more)
  for key, value in pairs(more or {}) do entry[key] = value end
  return entry
end
local function find(name)
  local out = nil
  for _, row in ipairs(lib.rows) do if row.name == name then out = row end end
  return out
end
local function count(kind) local n = 0 for _, row in ipairs(lib.rows) do if row.entity_type == kind then n = n + 1 end end return n end
local function category(carrier) return W.tax.resources[carrier] or W.tax.groups[carrier] or W.tax.notes[carrier] end
local q = function(name) return "\226\128\156" .. name .. "\226\128\157" end

-- Saves a letter and takes it back: nothing may be left of it. What was saved is looked at in between.
local function there_and_back(what, entries, more, look)
  local before = dump()
  local id = letter(entries, more)
  local out, status = save(id)
  eq(status, 200, what .. ": saved" .. (out.error and ", " .. out.error or ""))
  if status ~= 200 then return end
  eq(reading_of(id).state, "saved", what .. ": the reading is saved")
  look(out, id)
  local back = undo(id)
  eq(back.message, "Undone.", what .. ": undone")
  eq(dump(), before, what .. ": and nothing is left of it")
  eq(reading_of(id).state, "open", what .. ": the letter is open again")
  eq(reading_of(id).saved, nil, what .. ": with nothing saved")
end

-- ---------------------------------------------------------------------------
-- What the box can save: typed and read give the same
-- ---------------------------------------------------------------------------

-- Everything there is to see of what was written, and the undo with it. (Both begin with the same ids.)
local function typed(lines, setup)
  reset()
  if setup then setup() end
  local out, ops = {}, {}
  for i, line in ipairs(lines) do
    local answer, status = post({ op = "capture", text = line, touched = "kind", kind = lines.kind })
    eq(status, 200, "typed: " .. line .. (answer.error and ", " .. answer.error or ""))
    out[i], ops[i] = answer.message:gsub(" Who [%w ]+%?$", ""):gsub(" It stands under %a+%.", ""):gsub(" Whose job is it%?", ""), answer.undo
  end
  return dump(), table.concat(out, "\n"), FH.json.encode(ops)
end
local function read(entries, setup)
  reset()
  if setup then setup() end
  local id = letter(entries)
  local out, status = save(id)
  eq(status, 200, "read" .. (out.error and ", " .. out.error or ""))
  local said, ops = {}, {}
  for i, line in ipairs(saved(id)) do
    said[i] = line.text
    ops[i] = #line.steps[1].ops == 1 and line.steps[1].ops[1] or { op = "undo_all", ops = line.steps[1].ops }
  end
  return dump(), table.concat(said, "\n"), FH.json.encode(ops), id
end
local function same(what, lines, entries, setup)
  local rows, said, ops = typed(lines, setup)
  local before = dump()
  local r_rows, r_said, r_ops = read(entries, setup)
  eq(r_rows, rows, what .. ": the same entries")
  eq(r_said, said, what .. ": in the same words")
  -- (The lines of a list have a number of their own, which goes on.)
  eq((r_ops:gsub("fh%-%d+%-%d+", "")), (ops:gsub("fh%-%d+%-%d+", "")), what .. ": with the same undo")
  reset()
  if setup then setup() end
  local was = dump()
  local id = letter(entries)
  save(id)
  truthy(dump() ~= was and before ~= was, what .. ": something is there")
  eq(undo(id).message, "Undone.", what .. ": undone")
  return was, dump()
end

do
  local was, now = same("an event with a companion", { "Museum trip Theo and Lena Friday 15 January 8:00-15:30" },
    { { title = "Museum trip", date = "2027-01-15", time = "08:00", time_to = "15:30", about = { "Theo", "Lena" } } })
  eq(now, was, "and gone")
  same("an event of everybody", { "Museum trip Fri 15 January 8:00 all of us" }, { { title = "Museum trip", date = "2027-01-15", time = "08:00", about = "all" } })
  same("what comes every week until a day", { "Football Theo every Monday 16:00 from 11 January until 29 March" },
    { { title = "Football", date = "2027-01-11", time = "16:00", repeats = "weekly", repeats_until = "2027-03-29", about = { "Theo" } } })
  same("a shift", { "Late shift Jonas 14 January 14:00-22:00" }, { { title = "Late shift", shift = "late", date = "2027-01-14", time = "14:00", time_to = "22:00", about = { "Jonas" } } })
  same("a to-do", { "Return the form of Theo by Wednesday 13 January" }, { { kind = "todo", title = "Return the form of Theo", date = "2027-01-13", about = { "Theo" } } })
  same("a note", { kind = "note", "The code of the shed is under the mat" }, { { kind = "note", title = "The code of the shed is under the mat" } })
  local list, left = same("a shopping list", { "buy 2 eggs, milk" }, { { kind = "shopping", title = "To buy", lines = { "2 eggs", "milk" } } })
  eq(left:gsub("\nnote | %d+ | Shopping |  | {} | nil | {} |  | $", ""), list, "of which only the empty list stays, as after typing")
end

do -- "Herbstferien" leaves out the homework, and Undo brings it back
  local function homework()
    todo(60, "Theo homework", "2027-01-04", { repeats = "weekdays", school_days = true })
    event(61, "Swimming", "2027-01-05", { repeats = "weekly", owner = THEO })
  end
  local was, now = same("holidays", { "Herbstferien (no school) Theo 4 to 8 January" }, { { title = "Herbstferien", date = "2027-01-04", ends_on = "2027-01-08", no_school = true, about = { "Theo" } } }, homework)
  eq(now, was, "the homework is asked for again")
  reset()
  homework()
  local id = letter({ { title = "Herbstferien", date = "2027-01-04", ends_on = "2027-01-08", no_school = true, about = { "Theo" } } })
  save(id)
  eq(find("Theo homework").meta.due, "2027-01-11", "left out until they are over")
end

do -- a recipe is what recipe_add makes of the same fields
  local fields = { name = "Waffles", ingredients = "2 eggs\n250 g flour", how = "Mix.\nBake.", servings = "4", prep_minutes = "10", cook_minutes = "15", meal = "breakfast", week = "2026-12-30" }
  reset()
  local by_hand = { op = "recipe_add" }
  for k, v in pairs(fields) do by_hand[k] = v end
  local out = post(by_hand)
  local rows = dump()
  local r_rows, said, ops = read({ { kind = "recipe", title = "Waffles", lines = { "2 eggs", "250 g flour" }, steps = "Mix.\nBake.", servings = 4, prep_minutes = 10, cook_minutes = 15, course = "breakfast" } })
  eq(r_rows, rows, "a recipe: the same note")
  eq(said, out.message, "in the same words")
  eq(ops, FH.json.encode({ out.undo }), "with the same undo")
end

-- ---------------------------------------------------------------------------
-- Every kind, saved and undone
-- ---------------------------------------------------------------------------

reset()
there_and_back("a trip with its photo", { { title = "Trip to the museum", date = "2027-01-15", time = "08:00", about = { "Theo" }, bring = { "lunch box", "rain jacket" }, details = "Main entrance.", location = "Example Museum" } }, { files = 1 }, function(out, id)
  local trip = find("Trip to the museum")
  eq(trip.description, "Main entrance.\n\nPlease bring:\n- lunch box\n- rain jacket", "with what the letter says beside it")
  eq(trip.meta.location .. trip.ownerId, "Example Museum" .. THEO, "and where, and whose it is")
  eq(find("IMG_1.jpg").ownerId, trip.id, "its photo is its own")
  eq(out.message, "Event " .. q("Trip to the museum") .. " added for Theo, Fri 15 Jan 08:00, with its photo.", "one entry says what happened itself")
  eq(out.saved .. out.url, "1/group?id=" .. trip.id, "with the way to it")
  eq(FH.json.encode(out.undo), '{"id":"' .. id .. '","op":"read_undo"}', "and its undo")
  local line = saved(id)[1]
  eq(line.n .. line.title .. line.text .. line.url, 1 .. "Trip to the museum" .. out.message .. out.url, "the reading remembers it")
  eq(line.files["1"], find("IMG_1.jpg").id, "with what became of the photo")
end)

there_and_back("a job for two children", { { kind = "todo", title = "Order the class photo", date = "2027-01-13", about = { "Theo", "Lena" }, details = "8 euros each." } }, { files = 1, side = { [1] = { fields = { whose = MIRA } } } }, function()
  local job = find("Order the class photo")
  eq(job.description, "8 euros each.\n\nAbout Theo and Lena.", "says whom it is about")
  eq(job.ownerId, MIRA, "and is whose job it is")
  truthy(find("IMG_1.jpg").linked.notes[job.id], "with its photo")
end)

there_and_back("a note", { { kind = "note", title = "The wifi password", details = "Sunflower 12", about = { "Theo" } } }, nil, function(out)
  eq(find("The wifi password").description, "Sunflower 12", "with all of it")
  eq(find("The wifi password").ownerId, THEO, "and whom it is about")
  truthy(out.message:find(FH.capture.READ_BY_ALL, 1, true), "a password is read by everybody, which is said as in the box")
end)

group("residence", 70, "Example Street 5", { kind = "house", moved_in = "2020-03-01" })
group("residence", 71, "The cabin", { kind = "holiday_home", moved_in = "2024-03-01" })
there_and_back("a receipt", { { kind = "receipt", store = "Example Shop", amount = 39.9, date = "2026-12-28", warranty_until = "2028-12-28", for_tax = true } }, { files = 1 }, function(out)
  local paper = find("Receipt Example Shop, 28 Dec")
  eq(paper.resourceCategoryId, category("receipt"), "is filed as one")
  eq(paper.meta.store .. paper.meta.amount .. paper.meta.purchased_on .. paper.meta.warranty_until, "Example Shop39.92026-12-282028-12-28", "with its fields")
  eq(paper.ownerId, 70, "under the home, and not under the holiday home they have for less long")
  truthy(paper.tags[8], "with the tag for the tax")
  eq(out.message, "Receipt filed: " .. q("Receipt Example Shop, 28 Dec") .. ", under Example Street 5.", "in words")
end)

there_and_back("a passport on two photos", { { kind = "id_document", document_kind = "passport", number = "C01X", expires_on = "2031-01-01", about = { "Theo" } } }, { files = 2 }, function(out)
  local first, second = find("Passport Theo"), find("Passport Theo, page 2")
  eq(first.meta.number .. first.meta.expires_on .. first.meta.kind .. first.ownerId, "C01X2031-01-01passport" .. THEO, "the first has the fields and is Theo's")
  eq(second.resourceCategoryId .. second.ownerId, category("id_document") .. "" .. THEO, "and so is the second page")
  eq(next(second.meta), nil, "which has none, so that the hub asks once and not twice")
  eq(out.message, "ID filed: " .. q("Passport Theo") .. ", under Theo, 2 pages.", "")
end)

there_and_back("a vaccination with the next one", { { kind = "medical_record", record_kind = "vaccination", provider = "Dr Example", date = "2026-12-20", next_due = "2027-06-20", next_due_for = "Tetanus", about = { "Theo" } } }, { files = 1 }, function()
  local paper = nil
  for _, row in ipairs(lib.rows) do if row.resourceCategoryId == category("medical_record") then paper = row end end
  eq(paper.ownerId .. paper.meta.next_due, THEO .. "2027-06-20", "Theo's, with the day")
  eq(paper.description, "Next due: Tetanus", "and what it is for, which has no field")
end)

there_and_back("a manual", { { kind = "manual", product = "Kettle", model = "K1", serial_number = "SN1" } }, { files = { { name = "kettle.pdf", kind = "pdf" } } }, function()
  local paper = find("Manual Kettle")
  eq(paper.resourceCategoryId .. paper.meta.model .. paper.meta.serial_number .. paper.ownerId, category("manual") .. "K1SN170", "a PDF like a photo")
end)

there_and_back("a contract", { { kind = "contract", provider = "Example Energy", contract_kind = "utilities", amount = 80, billing = "monthly", starts_on = "2026-01-01", notice = 1, notice_unit = "months", renews_for = 12, details = "Green power." } }, { files = 2 }, function(out)
  local made = find("Example Energy")
  eq(made.categoryId .. made.meta.status .. made.meta.cost .. made.meta.kind .. made.meta.provider, category("contract") .. "active80utilitiesExample Energy", "with its fields")
  eq(made.description, "Notice period: 1 month. It goes on for 12 months each time.\n\nGreen power.", "and in words what has none")
  local paper = find("Contract Example Energy")
  eq(paper.resourceCategoryId .. paper.meta.provider .. paper.ownerId, category("contract_document") .. "Example Energy" .. made.id, "its paper lies with it")
  eq(find("Contract Example Energy, page 2").ownerId, made.id, "all of it")
  eq(out.message, "Contract saved: " .. q("Example Energy") .. ". The files are kept with it.", "")
end)

there_and_back("a contact", { { kind = "contact", company = "Example Plumbing", trade = "Plumber", person = "Mia Muster", phone = "030 5550123", address = "Example Road 1", customer_number = "K-1", details = "Comes on Saturdays." } }, { files = 1 }, function(out)
  local made = find("Example Plumbing")
  eq(made.categoryId .. made.meta.phone .. made.meta.contact_person .. made.meta.address .. made.meta.client_number, category("institution") .. "030 5550123Mia MusterExample Road 1K-1", "a place with its fields")
  eq(made.description, "Plumber\n\nComes on Saturdays.", "and what it is, which has none")
  eq(find("IMG_1.jpg").ownerId, made.id, "the card lies with it")
  eq(out.message, "Contact saved: " .. q("Example Plumbing") .. ". Its photo is kept with it.", "")
end)

there_and_back("a person", { { kind = "contact", company = "Music School", person = "Mia Muster", phone = "030 5550123", address = "Example Road 1" } }, { files = 1, side = { [1] = { fields = { save_as = "person" } } } }, function(out)
  local made = find("Mia Muster")
  eq(made.categoryId .. made.meta.phone .. made.meta.role, category("person") .. "030 5550123other", "somebody with a number, who is none of the family")
  eq(made.description, "Music School\nExample Road 1", "and the rest in words")
  eq(find("IMG_1.jpg"), nil, "the picture of the card stays out of the album")
  eq(out.message, "Person saved: " .. q("Mia Muster") .. ". The number is on their page.", "")
end)

there_and_back("a recipe with its photo and a PDF", { { kind = "recipe", title = "Waffles", lines = { "2 eggs" }, steps = "Bake.", files = { 1, 2 } } }, { files = { { name = "IMG_1.jpg", kind = "image" }, { name = "waffles.pdf", kind = "pdf" } } }, function(_, id)
  local note = find("Waffles")
  truthy(find("IMG_1.jpg").linked.notes[note.id] and find("waffles.pdf").linked.notes[note.id], "both are kept with it")
  eq(saved(id)[1].offers[1].label, "Plan it", "and what comes next is offered beside it")
end)

there_and_back("an event with a PDF", { { title = "Parents' evening", date = "2027-01-19", time = "19:00", about = { "Theo" } } }, { files = { { name = "letter.pdf", kind = "pdf" } } }, function(out)
  eq(find("letter.pdf").ownerId, find("Parents' evening").id, "which is kept with it")
  truthy(out.message:find("The PDF is kept with it.", 1, true), "and said")
end)

-- ---------------------------------------------------------------------------
-- What is in the hub already
-- ---------------------------------------------------------------------------

reset()
event(50, "Trip to the museum", "2027-01-15", { time = "08:00", owner = THEO, description = "Hers." })
there_and_back("more about a trip", { { title = "Trip to the museum", date = "2027-01-15", about = { "Theo" }, bring = { "rain jacket" }, details = "Main entrance." } }, { files = 1 }, function(out, id)
  eq(find("Trip to the museum").description, "Hers.\n\nMain entrance.\n\nPlease bring: rain jacket", "stands under what was there")
  eq(find("IMG_1.jpg").ownerId, 50, "the photo is kept with it")
  eq(out.message, "Added to " .. q("Trip to the museum") .. ": what to bring, the details. The photo is kept with it.", "")
  eq(saved(id)[1].url, "/group?id=50", "with the way to it")
end)
there_and_back("a trip that has moved", { { title = "Trip to the museum", date = "2027-01-22", old_date = "2027-01-15", change = "once", time = "08:30", about = { "Theo" }, bring = { "a pen" } } }, nil, function(out)
  local trip = find("Trip to the museum")
  eq(trip.meta.date .. trip.meta.time .. trip.description, "2027-01-2208:30Hers.\n\nPlease bring: a pen", "to its day, with what is new")
  eq(count("group"), 6, "and it is still the same one")
  eq(out.message, "Trip to the museum: moved to Fri 22 Jan, now at 08:30. Added to " .. q("Trip to the museum") .. ": what to bring.", "")
end)
there_and_back("a trip that is off", { { title = "Trip to the museum", date = "2027-01-15", cancelled = true, about = { "Theo" } } }, { files = 1 }, function(out, id)
  eq(find("Trip to the museum"), nil, "is gone")
  eq(find("IMG_1.jpg"), nil, "and no photo is kept with what is not there")
  eq(out.message, "Removed Trip to the museum, Fri 15 Jan 08:00.", "")
  eq(tostring(saved(id)[1].url) .. saved(id)[1].title, "nilTrip to the museum", "it has no page any more, but a name")
end)
eq(find("Trip to the museum").description, "Hers.", "and is back with all it had")

do -- one round of a series elsewhere, and a new weekday from February on, in one letter
  local entries = { { title = "Swimming", date = "2027-01-19", location = "Hall B", about = { "Theo" }, bring = { "goggles" } }, { title = "Swimming", date = "2027-02-04", time = "17:00", repeats = "weekly", about = { "Theo" } } }
  reset()
  event(50, "Swimming", "2027-01-05", { time = "16:00", owner = THEO, repeats = "weekly", location = "Pool" })
  todo(60, "Pack the swimming bag for Theo", "2027-01-05", { repeats = "weekly" })
  local before = dump()
  local id = letter(entries)
  local open = save(id)
  eq(FH.json.encode(open), '{"ok":true,"open":[{"key":"series","n":2}]}', "what is open is asked")
  eq(dump(), before, "and nothing was saved")
  press(id, 2, "series", "Instead")
  eq(save(id).message, "2 saved.", "both are saved")
  local rounds = {}
  for _, row in ipairs(lib.rows) do if row.name == "Swimming" then rounds[#rounds + 1] = row.meta.date .. " " .. tostring(row.meta.time) .. " " .. tostring(row.meta.location) .. " " .. tostring(row.meta.repeats) .. " " .. tostring(row.meta.repeats_until) .. " " .. row.description end end
  table.sort(rounds)
  eq(table.concat(rounds, " | "), "2027-01-05 16:00 Pool weekly 2027-02-01 Until Mon 1 Feb. From then on: [Swimming](/group?id=50). | "
    .. "2027-01-19 16:00 Hall B nil nil Only this time, in place of Tue 19 Jan. It comes every week.\n\nPlease bring: goggles | 2027-02-04 17:00 Pool weekly nil ", "one round of its own, and two halves")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "one Undo takes it all back")
end

do -- two entries about the same round: the second goes to the one that the first has made
  reset()
  event(50, "Swimming", "2027-01-05", { time = "16:00", owner = THEO, repeats = "weekly" })
  local before = dump()
  local id = letter({ { title = "Swimming", date = "2027-01-19", bring = { "goggles" }, about = { "Theo" } }, { title = "Swimming", date = "2027-01-19", details = "Parents may watch.", about = { "Theo" } } })
  eq(save(id).message, "2 saved.", "")
  eq(count("group"), 7, "one entry for that day beside the series")
  eq(find("Swimming").description, "Only this time, in place of Tue 19 Jan. It comes every week.\n\nPlease bring: goggles\n\nParents may watch.", "with both")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
end

do -- a round is called off, with what hangs on it as an offer
  reset()
  event(50, "Swimming", "2027-01-08", { time = "16:00", owner = THEO, repeats = "weekly" })
  todo(60, "Pack the swimming bag for Theo", "2027-01-15", { repeats = "weekly" })
  local before = dump()
  local id = letter({ { title = "Swimming", date = "2027-01-15", cancelled = true, about = { "Theo" } } })
  eq(save(id).message, "Swimming: not on Fri 15 Jan.", "only that one")
  local only_off = dump()
  local line = saved(id)[1]
  eq(line.offers[1].label .. tostring(line.offers[1].taken), "Skip Pack the swimming bag for Theo toonil", "the bag is offered")
  local out = post({ op = "read_save", id = id, only = 1, also = 1 })
  eq(find("Pack the swimming bag for Theo").meta.due, "2027-01-22", "and skipped when she says so")
  eq(FH.json.encode(out.undo), '{"also":1,"id":"' .. id .. '","only":1,"op":"read_undo"}', "with an undo of its own")
  eq(saved(id)[1].offers[1].taken, true, "the page knows that it is done")
  eq(post({ op = "read_save", id = id, only = 1, also = 1 }).error, "That was done already. Reload the page.", "once")
  eq(post(out.undo).message, "Undone.", "")
  eq(dump(), only_off, "that alone is taken back")
  eq(tostring(saved(id)[1].offers[1].taken) .. reading_of(id).state, "nilsaved", "and may be taken again")
  post({ op = "read_save", id = id, only = 1, also = 1 })
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "the undo of the letter takes it along")
end

do -- a series ends
  reset()
  event(50, "Swimming", "2027-01-05", { time = "16:00", owner = THEO, repeats = "weekly" })
  there_and_back("a course that ends", { { title = "Swimming", repeats_until = "2027-02-02", change = "for_good", about = { "Theo" } } }, nil, function() eq(find("Swimming").meta.repeats_until, "2027-02-02", "has a last day") end)
end

do -- called off: days of a trip, weeks of a course, and jobs
  local T = { "Theo" }
  reset()
  event(50, "Class trip", "2027-01-18", { ends_on = "2027-01-20", owner = THEO })
  local before = dump()
  for label, want in pairs({ ["All of it"] = "Removed Class trip, Mon 18 Jan to Wed 20 Jan.", ["Only Mon 18 Jan"] = "Class trip: not on Mon 18 Jan. The other days stay." }) do
    local id = letter({ { title = "Class trip", date = "2027-01-18", cancelled = true, about = T } })
    eq(view_of(id).entries[1].notices[1].text, q("Class trip") .. " is from 18 January to 20 January. Is all of it called off?", "its first day says no more")
    press(id, 1, "old", label)
    eq(save(id).message, want, label)
    undo(id)
    eq(dump(), before, label .. ": and back")
  end
  there_and_back("all its days", { { title = "Class trip", date = "2027-01-18", ends_on = "2027-01-20", cancelled = true, about = T } }, nil, function(out) eq(out.message, "Removed Class trip, Mon 18 Jan to Wed 20 Jan.", "is off as a whole") end)
  there_and_back("the first and the last", { { title = "Class trip", date = "2027-01-18", cancelled = true, about = T }, { title = "Class trip", date = "2027-01-20", cancelled = true, about = T } }, nil, function() eq(find("Class trip").meta.date .. tostring(find("Class trip").meta.ends_on), "2027-01-19nil", "are off, and not all of it") end)
  there_and_back("a day of it", { { title = "Class trip", date = "2027-01-19", cancelled = true, about = T } }, nil, function(out) eq(out.message, "Class trip: not on Tue 19 Jan. The other days stay.", "alone") end)
  there_and_back("a trip that moves", { { title = "Class trip", date = "2027-01-25", old_date = "2027-01-18", change = "once", about = T } }, nil, function() eq(find("Class trip").meta.date .. find("Class trip").meta.ends_on, "2027-01-252027-01-27", "with all of its days") end)
  reset()
  event(50, "Football", "2027-01-05", { time = "16:00", owner = THEO, repeats = "weekly" })
  todo(60, "Pack the football bag for Theo", "2027-01-12", { repeats = "weekly" })
  there_and_back("a course is off for two weeks", { { title = "Football", date = "2027-01-12", ends_on = "2027-01-19", cancelled = true, about = T } }, nil, function(out, id)
    eq(out.message, "Football: not on Tue 12 Jan. Football: not on Tue 19 Jan.", "on both")
    eq(saved(id)[1].offers[2].label, "Skip Pack the football bag for Theo too, Tue 19 Jan", "with the bag of each")
    post({ op = "read_save", id = id, only = 1, also = 1 })
    post({ op = "read_save", id = id, only = 1, also = 2 })
    eq(find("Pack the football bag for Theo").meta.due, "2027-01-26", "and both can be taken")
  end)
  reset()
  todo(60, "Theo: Hand in the form", "2027-01-13")
  there_and_back("a job", { { kind = "todo", title = "Hand in the form", date = "2027-01-13", cancelled = true, about = T } }, nil, function(out) eq(out.message, "Removed Theo: Hand in the form.", "is off") end)
  there_and_back("a job that moves", { { kind = "todo", title = "Hand in the form", date = "2027-01-15", old_date = "2027-01-13", change = "once", about = T, bring = { "a pen" } } }, nil, function()
    eq(find("Theo: Hand in the form").meta.due .. find("Theo: Hand in the form").description, "2027-01-15Please bring: a pen", "")
  end)
end

do -- a new course and new holidays in one letter know of each other, in either order
  local course = { title = "Theo homework club (school days)", date = "2027-01-11", repeats = "weekly", about = { "Theo" }, time = "14:00" }
  local off = { title = "Half term", date = "2027-01-18", ends_on = "2027-01-22", no_school = true, about = { "Theo" } }
  local results = {}
  for i, entries in ipairs({ { course, off }, { off, course } }) do
    reset()
    todo(60, "Theo homework", "2027-01-04", { repeats = "weekdays", school_days = true })
    local before = dump()
    local id = letter(H.deep_copy(entries))
    eq(save(id).message, "2 saved.", "")
    results[i] = dump()
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, "nothing is left of either")
  end
  eq(results[2], results[1], "the order does not matter")
end

do -- the next appointment of a record, as a to-do beside it
  reset()
  there_and_back("a vaccination", { { kind = "medical_record", record_kind = "vaccination", date = "2026-12-20", next_due = "2027-06-20", next_due_for = "Tetanus", about = { "Theo" } } }, { files = 1 }, function(out)
    eq(out.message, "Medical record filed: " .. q("Vaccination Theo, 20 Dec") .. ", under Theo. To-do " .. q("Book: Tetanus for Theo") .. " added, Sun 20 Jun.", "is saved with it, and undone with it")
    eq(find("Book: Tetanus for Theo").meta.due, "2027-06-20", "")
  end)
  local id = letter({ { kind = "medical_record", record_kind = "vaccination", date = "2026-12-20", next_due = "2027-06-20", about = { "Theo" } } }, { files = 1 })
  press(id, 1, "book", "No to-do")
  save(id)
  eq(count("note"), 0, "unless she does not want it")
end

-- ---------------------------------------------------------------------------
-- A roster
-- ---------------------------------------------------------------------------

local function days_of(name)
  local out = {}
  for _, row in ipairs(lib.rows) do if row.name == name then out[#out + 1] = row.meta.date:sub(6) .. (row.meta.ends_on and "-" .. row.meta.ends_on:sub(6) or "") .. (row.meta.repeats and " " .. row.meta.repeats .. (row.meta.skips and " not " .. row.meta.skips or "") or "") end end
  table.sort(out)
  return table.concat(out, ", ")
end
local function late(from, to) return { title = "Late shift", shift = "late", date = from, ends_on = to, time = "14:00", time_to = "22:00", about = { "Jonas" } } end
local function early(id, from, to, more)
  more = more or {}
  return event(id, "Early shift", from, { ends_on = to, time = "06:00", time_to = "14:00", owner = JONAS, kind = "shift", repeats = more.repeats, repeats_until = more.repeats_until })
end

do -- two neighbouring days of a week, each an entry of its own on the roster; a whole week; the last day of a block
  reset()
  early(50, "2027-01-11", "2027-01-15")
  there_and_back("two days of a block", { late("2027-01-12"), late("2027-01-13") }, nil, function()
    eq(days_of("Early shift") .. " / " .. days_of("Late shift"), "01-11, 01-14-01-15 / 01-12, 01-13", "the block is cut around them, though the first cut has changed it")
  end)
  local said = {}
  there_and_back("late on one of them", { { title = "Late shift", shift = "late", date = "2027-01-15", time = "13:00", time_to = "21:00", about = { "Jonas" } } }, nil, function(_, id) said.text = saved(id)[1].text end)
  truthy(said.text:find("In place of Early shift 06:00.", 1, true) and not said.text:find("At that time", 1, true), "what goes is not in its way: " .. said.text)
  there_and_back("a whole week", { late("2027-01-11", "2027-01-15") }, nil, function()
    eq(days_of("Early shift") .. " / " .. days_of("Late shift"), " / 01-11-01-15", "takes the place of all of it")
  end)
  there_and_back("the last day", { late("2027-01-15") }, nil, function()
    eq(days_of("Early shift") .. " / " .. days_of("Late shift"), "01-11-01-14 / 01-15", "is cut off")
  end)
  there_and_back("the first day", { late("2027-01-11") }, nil, function()
    eq(days_of("Early shift") .. " / " .. days_of("Late shift"), "01-12-01-15 / 01-11", "is cut off as well")
  end)
end

do -- one that comes every week keeps its other weeks
  reset()
  early(50, "2027-01-04", nil, { repeats = "weekly" })
  there_and_back("one Monday", { late("2027-01-11") }, nil, function() eq(days_of("Early shift"), "01-04 weekly not 2027-01-11", "is off that week") end)
  reset()
  early(50, "2027-01-04", "2027-01-08", { repeats = "biweekly" })
  there_and_back("one day of a block that repeats", { late("2027-01-19") }, nil, function()
    eq(days_of("Late shift"), "01-19", "is late")
    truthy(days_of("Early shift"):find("01-20", 1, true) and days_of("Early shift"):find("biweekly", 1, true), "the rest of that week stays, and the other weeks: " .. days_of("Early shift"))
  end)
end

do -- a day less than the hub has, which is asked about above the entries
  reset()
  early(50, "2027-01-11", "2027-01-15")
  local before = dump()
  local id = letter({ { title = "Early shift", shift = "early", date = "2027-01-11", ends_on = "2027-01-12", time = "06:00", time_to = "14:00", about = { "Jonas" } }, { title = "Early shift", shift = "early", date = "2027-01-14", ends_on = "2027-01-15", time = "06:00", time_to = "14:00", about = { "Jonas" } }, late("2027-01-18") })
  eq(FH.json.encode(save(id).open), '[{"key":"gone"}]', "Save asks for it")
  press(id, nil, "gone", "Take it off")
  local out = save(id)
  eq(days_of("Early shift") .. " / " .. days_of("Late shift"), "01-11-01-12, 01-14-01-15 / 01-18", "the 13th is free")
  local lines = saved(id)
  eq(lines[#lines].n .. " " .. lines[#lines].title .. ": " .. lines[#lines].text, "0 Early shift: Not on the roster, and taken off: Early shift 06:00, Wed 13 Jan.", "with a line of its own")
  eq(out.saved .. " " .. out.message, "1 Event " .. q("Late shift") .. " added for Jonas, Mon 18 Jan 14:00\226\128\14722:00. 2 left out.", "which is none of the entries")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "and undone with the others")
end

-- ---------------------------------------------------------------------------
-- Papers
-- ---------------------------------------------------------------------------

local function receipt(store, files) return { kind = "receipt", store = store, amount = 5, date = "2026-12-28", files = files } end

do -- three receipts from three photos, and three from one
  reset()
  there_and_back("three receipts", { receipt("Bakery", { 1 }), receipt("Chemist", { 2 }), receipt("Market", { 3 }) }, { files = 3 }, function(out)
    eq(find("Receipt Bakery, 28 Dec").originalName .. find("Receipt Chemist, 28 Dec").originalName .. find("Receipt Market, 28 Dec").originalName, "IMG_1.jpgIMG_2.jpgIMG_3.jpg", "each has its own photo")
    eq(out.message, "3 saved.", "and one message is for all")
  end)
  local id = letter({ receipt("Bakery", { 1 }), receipt("Chemist", { 1 }), receipt("Market", { 1 }) }, { files = 1 })
  local open = save(id).open
  eq(FH.json.encode(open), '[{"key":"file","n":2},{"key":"file","n":3}]', "three on one photo are asked about, since a file is one of them")
  -- "Take one photo of each": the page puts a new one into the reading, for two of them.
  local reading = reading_of(id)
  for n = 2, 3 do reading.files[n], reading.entries[n].files = { name = "own_" .. n .. ".jpg", kind = "image" }, { n } end
  N.save(env_of(), reading)
  local before = dump()
  eq(save(id).message, "3 saved.", "with a photo of each")
  eq(find("Receipt Market, 28 Dec").originalName, "own_3.jpg", "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
end

do -- a photo holds one paper, and the second on it is never written over the first without a word
  reset()
  local function garage(files) return { kind = "receipt", store = "Garage", amount = 890, date = "2026-12-28", warranty_until = "2028-12-01", files = files } end
  local function field(id) for _, note in ipairs(view_of(id).entries[1].notices) do if note.key == "file" then return note.text end end return nil end
  -- The AI seldom says on which file a paper is: then it is on all of them.
  local id = letter({ receipt("Baker"), garage() }, { files = 1 })
  eq(FH.json.encode(save(id).open), '[{"key":"file","n":2}]', "she is asked about the second")
  change(id, { { n = 2, on = false } })
  eq(save(id).message, "Receipt filed: " .. q("Receipt Baker, 28 Dec") .. ". 1 left out.", "")
  local before = dump()
  eq(FH.json.encode(post({ op = "read_save", id = id, only = 2, check = true }).open), '[{"key":"file","n":2}]', "\"Add it\" asks as well")
  eq(FH.json.encode(post({ op = "read_save", id = id, only = 2 }).open), '[{"key":"file","n":2}]', "")
  eq(dump(), before, "and the first is as it was")
  -- She means it.
  press(id, 2, "file", "Write this over it")
  eq(post({ op = "read_save", id = id, only = 2 }).ok, true, "")
  local row = find("Receipt Garage, 28 Dec")
  eq(row.meta.store .. row.meta.amount .. row.meta.warranty_until, "Garage8902028-12-01", "")
  eq(undo(id, { only = 2 }).ok, true, "")
  eq(dump(), before, "one tap brings the first back")

  -- The same photo is chosen again next week, and the library has it: that is known when it has been uploaded.
  local there = row.id
  id = letter({ garage() }, { files = 1 })
  eq(#post({ op = "read_save", id = id, check = true }).keep, 1, "")
  local out = post({ op = "read_save", id = id, photos = { ["1"] = there }, fresh = {} })
  eq(out.again, "Nothing is saved yet: that photo is in the library already, filed as " .. q("Receipt Baker, 28 Dec") .. ". Look at it once more, and save then.", "")
  eq(dump(), before, "nothing is written")
  eq(field(id), q("Receipt Baker, 28 Dec") .. " is filed on this photo already, and a photo can be filed once.", "the page asks from then on")
  eq(FH.json.encode(save(id).open), '[{"key":"file","n":1}]', "")
  -- Another way round: nothing of the warranty is left on a receipt that has none.
  press(id, 1, "file", "Write this over it")
  eq(save(id).ok, true, "")
  id = letter({ receipt("Chemist") }, { files = { { name = "IMG_1.jpg", kind = "image", resource = there } } })
  press(id, 1, "file", "Write this over it")
  eq(save(id).ok, true, "")
  eq(W.find("resource", there).name .. tostring(W.find("resource", there).meta.warranty_until), "Receipt Chemist, 28 Decnil", "")
  -- The very same receipt read twice is there already, and one with more on it is added to.
  id = letter({ receipt("Chemist") }, { files = { { name = "IMG_1.jpg", kind = "image", resource = there } } })
  eq(tostring(view_of(id).entries[1].ticked) .. field(id), "falseIn the hub already: " .. q("Receipt Chemist, 28 Dec") .. ".", "")
  local more = receipt("Chemist")
  more.warranty_until = "2029-01-31"
  id = letter({ more }, { files = { { name = "IMG_1.jpg", kind = "image", resource = there } } })
  eq(tostring(view_of(id).entries[1].ticked) .. field(id), "trueIn the hub already: " .. q("Receipt Chemist, 28 Dec") .. ". New: warranty until.", "")
  eq(save(id).ok, true, "")
  eq(W.find("resource", there).meta.warranty_until, "2029-01-31", "")
end

do -- what is filed on a photo belongs to somebody
  reset()
  group("residence", 70, "Example Street 5", { kind = "house" })
  group("vehicle", 80, "The blue car", {})
  local pic = file("IMG_1.jpg", {})
  local on_it = { files = { { name = "IMG_1.jpg", kind = "image", resource = pic } } }
  local function record(child) return { kind = "medical_record", record_kind = "vaccination", date = "2026-12-20", about = { child }, day_from = "full" } end
  eq(save(letter({ record("Theo") }, on_it)).ok, true, "")
  local row = W.find("resource", pic)
  eq(row.ownerId, THEO, "")
  local with_more = record("Lena")
  with_more.provider = "Practice Example"
  local id = letter({ with_more }, on_it)
  local note = view_of(id).entries[1].notices[1]
  eq(note.text .. tostring(note.answer), q(row.name) .. " is filed on this photo already, and a photo can be filed once.nil", "the record of one child is not that of the other")
  eq(row.ownerId, THEO, "")
  with_more = record("Theo")
  with_more.provider = "Practice Example"
  id = letter({ with_more }, on_it)
  eq(view_of(id).entries[1].notices[1].text, "In the hub already: " .. q(row.name) .. ". New: provider.", "the same one with more on it is added to")

  -- A receipt that she has put with the car, and one more thing about it.
  reset()
  group("residence", 70, "Example Street 5", { kind = "house" })
  group("vehicle", 80, "The blue car", {})
  pic = file("IMG_1.jpg", { tags = { 9 } })
  on_it.files[1].resource = pic
  local garage = { kind = "receipt", store = "Example Garage", amount = 12.5, date = "2026-12-28", for_tax = true }
  eq(save(letter({ garage }, on_it)).ok, true, "")
  row = W.find("resource", pic)
  eq(tostring(row.tags[FH.core.taxonomy().tags.tax]), "true", "it is for the tax")
  row.ownerId, row.description = 80, "Her own note\nNext due: tyres"
  garage.warranty_until = "2029-01-31"
  local out = save(letter({ garage }, on_it))
  eq(out.ok, true, out.error)
  eq(row.ownerId .. row.meta.warranty_until .. row.description, "802029-01-31Her own note\nNext due: tyres", "it stays with the car")
  local before = dump()
  id = letter({ { kind = "receipt", store = "Baker", amount = 3, date = "2026-12-28" } }, on_it)
  press(id, 1, "file", "Write this over it")
  eq(save(id).ok, true, "")
  eq(row.ownerId .. tostring(row.tags[FH.core.taxonomy().tags.tax]) .. tostring(row.tags[9]) .. row.description, "70niltrueHer own note", "of the one before nothing stays but what she wrote")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
end

do -- who is in it was added by hand: the photo is the album's by now
  reset()
  local id = letter({ { title = "Zoo", date = "2027-01-16", about = { "Theo" } } }, { files = 1 })
  eq(save(id).ok, true, "")
  local row = lib.rows[#lib.rows]
  for _, one in ipairs(lib.rows) do if one.entity_type == "resource" then row = one end end
  row.linked.groups[HELGA] = true
  eq(undo(id).ok, true, "")
  truthy(W.find("resource", row.id), "it is not taken out of the library again")
end

do -- a contract can do without the photo that a receipt needs
  reset()
  local contract = { kind = "contract", provider = "Northern Power", title = "Northern Power", amount = 80, billing = "monthly" }
  local id = letter({ contract, receipt("Northern Power") }, { files = 1 })
  eq(save(id).message, "2 saved.", "")
  eq(find("Receipt Northern Power, 28 Dec").resourceCategoryId, category("receipt"), "the photo is the receipt")
  eq(find("Northern Power").categoryId, category("contract"), "")
  -- One that has only its category is waiting to be read.
  local scan = file("scan14.pdf", { original = "scan14.pdf", category = category("receipt") })
  id = letter({ receipt("Florist") }, { files = { { name = "scan14.pdf", kind = "pdf", resource = scan } } })
  eq(save(id).ok, true, "")
  eq(W.find("resource", scan).name, "Receipt Florist, 28 Dec", "")
  -- A second contract with the same company.
  group("contract", 71, "Example Phone", { provider = "Example Phone", customer_number = "A-1000", kind = "internet_phone" })
  local function phone(number) return view_of(letter({ { kind = "contract", provider = "Example Phone", contract_kind = "internet_phone", customer_number = number, amount = 15 } })).entries[1] end
  eq(tostring(phone("A-2000").open) .. tostring(phone("A 1000").open), "therenil", "with another number it is asked about")
end

-- ---------------------------------------------------------------------------
-- A series that changes from a day on
-- ---------------------------------------------------------------------------

do
  local function held(id) for _, one in ipairs(lib.rows) do if one.entity_type == "resource" and (one.ownerId == id or one.linked.groups[id]) then return true end end return false end
  local function parts(name)
    local out = {}
    for _, row in ipairs(lib.rows) do
      if row.name == name and row.meta.repeats then
        out[#out + 1] = (row.meta.date or row.meta.due) .. (row.meta.repeats_until and " to " .. row.meta.repeats_until or "") .. " " .. row.meta.repeats .. " " .. (row.meta.time or "-") .. (row.meta.time_to and "-" .. row.meta.time_to or "") .. " " .. (row.meta.location or "-")
          .. ((row.description or ""):find("indoor shoes", 1, true) and " shoes" or "") .. (row.meta.skips and not row.meta.repeats_until and " not " .. row.meta.skips or "") .. (held(row.id) and " photo" or "")
      end
    end
    table.sort(out)
    return table.concat(out, "\n")
  end
  local function text(id, key) for _, note in ipairs(view_of(id).entries[1].notices) do if note.key == key then return note.text end end return "nothing" end
  -- What becomes of football, Mondays at 17:00 in the gym since October, with an entry of a letter.
  local function football(what, entry, notice, want, press_after)
    reset()
    event(101, "Football", "2026-10-05", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO, skips = "2027-03-22, 2027-04-05" })
    local before = dump()
    entry.title, entry.about = "Football", { "Theo" }
    local id = letter({ entry }, { files = 1 })
    eq(text(id, "series"), notice, what)
    if press_after then press(id, 1, press_after == "From then on" and "series" or "after", press_after) end
    eq(view_of(id).entries[1].ticked, true, "")
    local out = save(id)
    eq(out.ok, true, out.error)
    eq(parts("Football"), want, what .. ": what stands there")
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, what .. ": and back")
    return out, id
  end
  local was = "2026-10-05 to 2027-02-21 weekly 17:00 Gym"
  local NOT = " not 2027-03-22, 2027-04-05"
  local out = football("another place", { date = "2027-02-22", location = "Hall 2", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb Hall 2 instead of Gym.", was .. "\n2027-02-22 weekly 17:00 Hall 2" .. NOT .. " photo")
  eq(out.message, "From Mon 22 Feb on: Football: at Hall 2. The photo is kept with it.", "")
  football("another place, with its rhythm", { date = "2027-02-22", location = "Hall 2", change = "for_good", repeats = "weekly", time = "17:00" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb Hall 2 instead of Gym.", was .. "\n2027-02-22 weekly 17:00 Hall 2" .. NOT .. " photo")
  football("another place in a list of training times", { date = "2027-02-22", location = "Hall 2", repeats = "weekly", time = "17:00" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb Hall 2 instead of Gym.", was .. "\n2027-02-22 weekly 17:00 Hall 2" .. NOT .. " photo")
  football("an end", { date = "2027-02-22", time = "17:00", time_to = "18:30", change = "for_good", repeats = "weekly" }, q("Football") .. ", every Mon 17:00. New from Mon 22 Feb on: until 18:30.", was .. "\n2027-02-22 weekly 17:00-18:30 Gym" .. NOT .. " photo")
  out = football("something to bring", { date = "2027-02-22", bring = { "indoor shoes" }, change = "for_good" }, q("Football") .. ", every Mon 17:00. New from Mon 22 Feb on: what to bring.", was .. "\n2027-02-22 weekly 17:00 Gym shoes" .. NOT .. " photo")
  eq(out.message, "From Mon 22 Feb on: Added to " .. q("Football") .. ": what to bring. The photo is kept with it.", "")
  football("time and place", { date = "2027-02-22", time = "16:30", location = "Hall 2", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb every Mon 16:30, Hall 2 instead of Gym.", was .. "\n2027-02-22 weekly 16:30 Hall 2" .. NOT .. " photo")

  -- "From 22 February until 8 March": what comes after that is as before.
  local after = "\n2027-03-15 weekly 17:00 Gym" .. NOT
  for _, how in ipairs({ { repeats = "weekly", repeats_until = "2027-03-10", change = "for_good" }, { repeats = "weekly", repeats_until = "2027-03-10", change = "once" }, { repeats_until = "2027-03-10", change = "for_good" }, { ends_on = "2027-03-10", change = "once" } }) do
    local entry = H.deep_copy(how)
    entry.date, entry.time = "2027-02-22", "16:00"
    local _, id = football("for a while", entry, q("Football") .. ", every Mon 17:00: from Mon 22 Feb every Mon 16:00.", was .. "\n2027-02-22 to 2027-03-14 weekly 16:00 Gym photo" .. after)
    eq(text(id, "after"), "That is until Wed 10 Mar. And then?", "she sees that it does not end")
  end
  -- The same letters as two real models have answered them: the end is an `ends_on`, or a contract's day; the weekday was
  -- "in words", and that it is a change is not always said.
  local moved = was .. "\n2027-02-22 to 2027-03-14 weekly 17:00 hall 2 photo" .. after
  for _, how in ipairs({ { date = "2027-02-22", ends_on = "2027-03-08", weekday = "monday" }, { starts_on = "2027-02-22", ends_on = "2027-03-08", repeats = "weekly", weekday = "monday" },
    { date = "2027-02-22", day_from = "no_year", ends_on = "2027-03-08" }, { date = "2027-02-22", day_from = "no_year", ends_on = "2027-03-08", repeats = "weekly", change = "once" },
    { date = "2027-02-22", day_from = "words", ends_on = "2027-03-08", weekday = "monday", change = "for_good" }, { date = "2027-02-22", old_date = "2027-02-22", ends_on = "2027-03-08", change = "once" } }) do
    how.location = "hall 2"
    football("as " .. FH.json.encode(how), how, q("Football") .. ", every Mon 17:00: from Mon 22 Feb hall 2 instead of Gym.", moved)
  end
  out = football("a place for a while, and shoes for it", { date = "2027-02-22", location = "Hall 2", bring = { "indoor shoes" }, repeats = "weekly", repeats_until = "2027-03-08", change = "once" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb Hall 2 instead of Gym. New: what to bring.",
    was .. "\n2027-02-22 to 2027-03-14 weekly 17:00 Hall 2 shoes photo" .. after)
  eq(out.message:gsub(" The photo.*", "") .. "", "From Mon 22 Feb on: Football: at Hall 2. Added to " .. q("Football") .. ": what to bring. From Mon 15 Mar on it is as before.", "")
  football("another weekday for a while", { date = "2027-02-25", weekday = "thursday", time = "16:00", repeats = "weekly", repeats_until = "2027-03-11", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Thu 25 Feb every Thu 16:00.",
    was .. "\n2027-02-25 to 2027-03-14 weekly 16:00 Gym photo" .. after)
  football("every other week for a while", { date = "2027-02-22", repeats = "biweekly", repeats_until = "2027-03-10", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb every 2 weeks 17:00.",
    was .. "\n2027-02-22 to 2027-03-14 biweekly 17:00 Gym photo" .. after)
  football("she says that it ends", { date = "2027-02-22", time = "16:00", repeats = "weekly", repeats_until = "2027-03-10", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb every Mon 16:00.",
    was .. "\n2027-02-22 to 2027-03-10 weekly 16:00 Gym photo", "It ends then")

  -- A day that is no round, and no weekday with it: the round after that. She has to say so where it is another weekday.
  for _, how in ipairs({ { location = "Hall 2" }, { location = "Hall 2", repeats = "weekly" }, { location = "Hall 2", repeats = "weekly", time = "17:00" } }) do
    how.date, how.change = "2027-02-17", "for_good"
    football("from a Wednesday on", how, q("Football") .. ", every Mon 17:00: from Mon 22 Feb Hall 2 instead of Gym.", was .. "\n2027-02-22 weekly 17:00 Hall 2" .. NOT .. " photo")
  end
  football("from a Wednesday until a Friday", { date = "2027-02-17", repeats_until = "2027-03-12", location = "Hall 2", change = "once", repeats = "weekly" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb Hall 2 instead of Gym.", was .. "\n2027-02-22 to 2027-03-14 weekly 17:00 Hall 2 photo" .. after)
  football("nothing but the day is new, and she says so", { date = "2027-02-25", repeats = "weekly", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Thu 25 Feb every Thu 17:00.",
    was .. "\n2027-02-25 weekly 17:00 Gym not 2027-03-25, 2027-04-08 photo", "From then on")
  football("a first day that is called off", { date = "2027-03-22", location = "Hall 2", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Mon 29 Mar Hall 2 instead of Gym.", "2026-10-05 to 2027-03-28 weekly 17:00 Gym\n2027-03-29 weekly 17:00 Hall 2 not 2027-04-05 photo")

  -- That all is as ever in that time is no end of it. A week of its own with the same name stays one.
  reset()
  event(101, "Football", "2026-10-05", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
  for _, how in ipairs({ { ends_on = "2027-03-08", location = "Gym" }, { ends_on = "2027-03-08", repeats = "weekly", change = "once", time = "17:00" } }) do
    how.title, how.about, how.date = "Football", { "Theo" }, "2027-02-22"
    local one = view_of(letter({ how })).entries[1]
    eq(one.notices[1].text .. tostring(one.ticked), "In the hub already, every Mon: " .. q("Football") .. ", 17:00, Theo.false", "")
  end
  local camp = view_of(letter({ { title = "Football", about = { "Theo" }, date = "2027-02-22", ends_on = "2027-03-05", time = "09:00", location = "Stadium" } })).entries[1]
  eq(tostring(camp.entry.repeats) .. camp.entry.ends_on, "nil2027-03-05", "")

  -- A second letter about a series that is several entries by now: all of them are the one football.
  local function twice(what, first, second, notice, want, ticked)
    reset()
    event(101, "Football", "2026-10-05", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO, repeats_until = "2027-06-28" })
    local before = dump()
    first.title, first.about, second.title, second.about = "Football", { "Theo" }, "Football", { "Theo" }
    local one = letter({ first })
    eq(save(one).ok, true, what)
    local between = dump()
    local two = letter({ second })
    local there = view_of(two).entries[1]
    eq((there.notices[1] or {}).text, notice, what)
    eq(there.ticked, ticked ~= false, what)
    if ticked ~= false then
      local done = save(two)
      eq(done.ok, true, done.error)
      eq(parts("Football"), want, what .. ": what stands there")
      eq(undo(two).message, "Undone.", what)
    end
    eq(dump(), between, what .. ": and back")
    eq(undo(one).message, "Undone.", what)
    eq(dump(), before, what .. ": and all of it")
  end
  local function hall(more)
    local entry = { date = "2027-02-22", repeats_until = "2027-03-08", repeats = "weekly", location = "Hall 2", change = "once" }
    for k, v in pairs(more or {}) do entry[k] = v end
    return entry
  end
  local TWO, REST = was .. "\n2027-02-22 to 2027-03-14 weekly 17:00 Hall 2\n", " to 2027-06-28 weekly 17:00 Gym"
  twice("the same letter again", hall(), hall(), "In the hub already, every Mon: " .. q("Football") .. ", 17:00, Theo.", nil, false)
  twice("the same letter, with an end between two rounds", hall(), hall({ repeats_until = "2027-03-12" }), "In the hub already, every Mon: " .. q("Football") .. ", 17:00, Theo.", nil, false)
  twice("it takes longer", hall(), hall({ repeats_until = "2027-03-22" }), q("Football") .. ", every Mon 17:00: from Mon 15 Mar Hall 2 instead of Gym.", TWO .. "2027-03-15 to 2027-03-28 weekly 17:00 Hall 2\n2027-03-29" .. REST)
  twice("another hour, over the end of the hall", hall(), { date = "2027-03-01", repeats_until = "2027-03-22", repeats = "weekly", time = "16:00", change = "once" }, q("Football") .. ", every Mon 17:00: from Mon 1 Mar every Mon 16:00.",
    was .. "\n2027-02-22 to 2027-02-28 weekly 17:00 Hall 2\n2027-03-01 to 2027-03-14 weekly 16:00 Hall 2\n2027-03-15 to 2027-03-28 weekly 16:00 Gym\n2027-03-29" .. REST)
  twice("another hour from then on", hall(), { date = "2027-03-01", repeats = "weekly", time = "16:00", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Mon 1 Mar every Mon 16:00.",
    was .. "\n2027-02-22 to 2027-02-28 weekly 17:00 Hall 2\n2027-03-01 to 2027-03-14 weekly 16:00 Hall 2\n2027-03-15 to 2027-06-28 weekly 16:00 Gym")
  twice("the end of all of it", hall(), { repeats_until = "2027-05-24", change = "for_good" }, q("Football") .. " ends on 24 May.", TWO .. "2027-03-15 to 2027-05-24 weekly 17:00 Gym")
  twice("the end of all of it, while it is in the hall", hall(), { repeats_until = "2027-03-01", change = "for_good" }, q("Football") .. " ends on 1 March.", was .. "\n2027-02-22 to 2027-03-01 weekly 17:00 Hall 2")
  twice("the end of all of it, with the hall", hall(), { repeats_until = "2027-03-14", change = "for_good" }, q("Football") .. " ends on 14 March.", was .. "\n2027-02-22 to 2027-03-14 weekly 17:00 Hall 2")
  twice("the end that it has", hall(), { repeats_until = "2027-07-02", change = "for_good" }, "In the hub already: " .. q("Football") .. " ends on 2 July.", nil, false)
  twice("how it is anyway", hall(), { date = "2027-01-11", repeats = "weekly", weekday = "monday", time = "17:00", location = "Gym", repeats_until = "2027-06-28" }, q("Football") .. ", every Mon 17:00: from Mon 22 Feb Gym instead of Hall 2.", nil, false)
  twice("on another weekday, over the end of the hall", hall(), { date = "2027-03-04", weekday = "thursday", repeats_until = "2027-03-25", repeats = "weekly", change = "for_good" }, q("Football") .. ", every Mon 17:00: from Thu 4 Mar every Thu 17:00.",
    was .. "\n2027-02-22 to 2027-02-28 weekly 17:00 Hall 2\n2027-03-04 to 2027-03-14 weekly 17:00 Hall 2\n2027-03-18 to 2027-03-28 weekly 17:00 Gym\n2027-03-29" .. REST)

  -- Theo and Lena water in turns, so that the part that comes after it may be Lena's.
  reset()
  local plants = { repeats = "weekly", time = "17:00", with = "in turns with Lena", due = "2027-01-04" }
  todo(102, "Water the plants", "2027-01-04", plants)
  local function watering(until_day, hour) return { { kind = "todo", title = "Water the plants", about = { "Theo" }, date = "2027-01-11", time = hour, repeats = "weekly", repeats_until = until_day, change = "for_good" } } end
  eq(save(letter(watering("2027-01-25", "09:00"))).ok, true, "")
  local shown = view_of(letter(watering("2027-02-08", "09:00"))).entries[1]
  eq(shown.notices[1].text .. tostring(shown.does.back), q("Water the plants") .. ", every Mon 17:00: from Mon 1 Feb every Mon 09:00.true", "it goes on after that")
  eq(view_of(letter(watering("2027-01-25", "09:00"))).entries[1].ticked, false, "")

  -- Two changes in one letter, the later one first.
  reset()
  event(101, "Football", "2026-10-05", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
  local both, was_so = letter({ { title = "Football", about = { "Theo" }, date = "2027-04-05", location = "Hall 3", change = "for_good" }, { title = "Football", about = { "Theo" }, date = "2027-02-22", location = "Hall 2", change = "for_good" } }), dump()
  eq(save(both).ok, true, "")
  eq(parts("Football"), was .. "\n2027-02-22 to 2027-04-04 weekly 17:00 Hall 2\n2027-04-05 weekly 17:00 Hall 3", "both of them, each from its day on")
  eq(undo(both).message, "Undone.", "")
  eq(dump(), was_so, "")

  -- The rest of it was deleted by hand: there is nothing its first rounds could go back into, so they stay.
  local function in_the_hall()
    reset()
    event(101, "Football", "2026-10-05", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
    local id = letter({ { title = "Football", about = { "Theo" }, date = "2027-02-22", location = "Hall 2", change = "for_good" } })
    eq(save(id).ok, true, "")
    return id, post({ op = "delete", carrier = "event", id = 101, part = true })
  end
  local gone = in_the_hall()
  truthy(undo(gone).message:find(q("Football") .. ", which was changed since", 1, true), "")
  eq(parts("Football"), was, "October to February are still there")
  post({ op = "read_undo", id = gone, anyway = true })
  eq(parts("Football"), was, "also when she says so all the same")
  -- Deleted by hand and brought back by hand: it is another entry, and the same football.
  local again, removed = in_the_hall()
  eq(post(removed.undo).ok, true, "")
  eq(undo(again).message, "Undone.", "")
  eq(parts("Football"), "2026-10-05 weekly 17:00 Gym", "")

  -- Who takes turns goes on as if nothing had been between.
  for _, how in ipairs({ { date = "2027-02-22", repeats_until = "2027-03-22", repeats = "biweekly", change = "once" }, { date = "2027-02-22", repeats_until = "2027-03-08", repeats = "weekly", location = "Hall 2", change = "once" } }) do
    reset()
    event(101, "Football", "2026-10-05", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO, with = "in turns with Lena, Jonas" })
    local as_ever = {}
    local function who() for _, row in ipairs(lib.rows) do if row.name == "Football" and not row.meta.repeats_until then return FH.rules.goes_along(row.meta, "2027-04-12") end end end
    as_ever[1] = who()
    how.title, how.about = "Football", { "Theo" }
    eq(save(letter({ how })).ok, true, "")
    eq(who(), as_ever[1], "whose turn it is after that")
  end

  -- A job of every week, too; and what ends before that has nothing after it.
  reset()
  todo(102, "Water the plants", "2027-01-05", { repeats = "weekly", time = "17:00" })
  local before = dump()
  local id = letter({ { kind = "todo", title = "Water the plants", about = { "Theo" }, date = "2027-01-19", time = "09:00", repeats = "weekly", repeats_until = "2027-02-03", change = "for_good" } })
  local watered = save(id)
  eq(watered.ok, true, watered.error)
  eq(parts("Water the plants"), "2027-01-05 to 2027-01-18 weekly 17:00 -\n2027-01-19 to 2027-02-08 weekly 09:00 -\n2027-02-09 weekly 17:00 -", "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
  reset()
  event(101, "Football", "2026-10-05", { repeats = "weekly", time = "17:00", owner = THEO, repeats_until = "2027-03-08" })
  id = letter({ { title = "Football", about = { "Theo" }, date = "2027-02-22", time = "16:00", repeats = "weekly", repeats_until = "2027-03-15", change = "for_good" } })
  eq(text(id, "after"), "That is until Mon 15 Mar.", "")
  eq(save(id).ok, true, "")
  eq(parts("Football"), "2026-10-05 to 2027-02-21 weekly 17:00 -\n2027-02-22 to 2027-03-15 weekly 16:00 -", "")
end

do -- a file of the library is filed where it lies, and goes back there
  reset()
  group("residence", 70, "Example Street 5", { kind = "house" })
  local scan = file("Scan 12 from the hall", { original = "scan12.jpg", tags = { 7, 9 }, owner = HELGA, meta = { width = 3 } })
  local before = dump()
  local id = letter({ receipt("Bakery") }, { files = { { name = "scan12.jpg", kind = "image", resource = scan } } })
  local first = post({ op = "read_save", id = id, check = true })
  eq(#first.keep, 0, "it is there already, so nothing is uploaded")
  eq(post({ op = "read_save", id = id }).ok, true, "")
  local row = W.find("resource", scan)
  eq(row.resourceCategoryId .. row.name .. row.ownerId .. row.meta.store .. row.meta.width, category("receipt") .. "Scan 12 from the hall" .. 70 .. "Bakery3", "a receipt under the home, with the name she gave it")
  eq(tostring(row.tags[7]) .. tostring(row.tags[9]), "niltrue", "filed, and her own tag stays")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "all of it as it was, and the file still there")

  local plain = file("scan13.jpg", { owner = nil })
  id = letter({ receipt("Bakery") }, { files = { { name = "scan13.jpg", kind = "image", resource = plain } } })
  before = dump()
  post({ op = "read_save", id = id })
  eq(W.find("resource", plain).name, "Receipt Bakery, 28 Dec", "one that is called like its file gets a name")
  undo(id)
  eq(dump(), before, "")

  -- Uploaded once already, with an event: the same id again, and not `fresh`.
  local trip = event(50, "Market day", "2026-12-28", {})
  local known = file("IMG_9.jpg", { owner = 50 })
  id = letter({ receipt("Bakery") }, { files = 1 })
  before = dump()
  save(id, { photos = { ["1"] = known }, fresh = {} })
  eq(W.find("resource", known).ownerId, 70, "a photo that was in the library before")
  truthy(W.find("resource", known).linked.groups[trip.id], "stays with the event it was with")
  undo(id)
  eq(dump(), before, "and is its own again")
end

do -- whose a receipt is
  reset()
  local function filed(e, name)
    local id = letter({ e }, { files = 1, side = { [1] = { fields = { belongs_to = e.belongs } } } })
    local out = save(id)
    local row = find(name or "Receipt Example Garage, 28 Dec")
    local owner, notes = row and row.ownerId, saved(id)[1].notes
    undo(id)
    return owner, notes and notes[1], out
  end
  eq(filed(receipt("Example Garage")), nil, "nobody's, with no home in the hub")
  local e = receipt("Example Garage")
  e.belongs = "vehicle"
  local owner, says = filed(e)
  eq(owner, nil, "")
  eq(says, "There is no vehicle in the hub yet. Open it to choose another owner.", "which is said")
  group("residence", 70, "The cabin", { kind = "holiday_home" })
  eq(select(2, filed(e)), "There is no vehicle in the hub yet, so it is filed under The cabin. Open it to choose another owner.", "")
  group("vehicle", 80, "The blue car", {})
  eq(filed(e), 80, "the only car")
  group("vehicle", 81, "The old van", {})
  eq(filed(e), 70, "with two of them nobody knows which")
  group("contract", 90, "Phone", { provider = "Example Garage" })
  e.belongs = "contract"
  eq(filed(e), 90, "a contract is known by its provider")
end

do -- a new passport
  reset()
  group("id_document", 80, "Passport Theo", { kind = "passport", number = "OLD1", expires_on = "2027-01-20" }, { owner = THEO })
  local before = dump()
  local id = letter({ { kind = "id_document", document_kind = "passport", number = "NEW2", expires_on = "2033-01-01", about = { "Theo" } } }, { files = 1 })
  eq(save(id).message, "ID filed: " .. q("Passport Theo") .. ", under Theo. The hub does not ask for the old one any more.", "takes the place of the old one")
  eq(tostring(W.find("resource", 80).meta.expires_on) .. W.find("resource", 80).meta.number, "nilOLD1", "which stays, without its day")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "and has it again")
  press(id, 1, "there", "Keep both")
  save(id)
  eq(W.find("resource", 80).meta.expires_on, "2027-01-20", "unless both count")
end

do -- the other side of an ID, or a better scan, joins the one that is there
  reset()
  group("id_document", 80, "Passport Theo", { kind = "passport", number = "C01X" }, { owner = THEO })
  there_and_back("the same passport once more", { { kind = "id_document", document_kind = "passport", number = "C01X", expires_on = "2033-01-01", issued_by = "Example Town", about = { "Theo" } } }, { files = 1 }, function(out)
    eq(W.find("resource", 80).meta.expires_on .. W.find("resource", 80).meta.issued_by, "2033-01-01Example Town", "fills what was empty")
    eq(find("Passport Theo, page 2").ownerId .. find("Passport Theo, page 2").resourceCategoryId, THEO .. "" .. category("id_document"), "the photo is one more page of it")
    eq(out.message, "Added to " .. q("Passport Theo") .. ": expires on, issued by and the photo.", "")
  end)
end

do -- file_paper by itself: for a file that lies in the library
  reset()
  group("residence", 70, "Example Street 5", { kind = "house" })
  local scan = file("IMG_7.jpg", { tags = { 7 } })
  local before = dump()
  local out = post({ op = "file_paper", id = scan, kind = "receipt", fields = { store = "Bakery", amount = "39.90", date = "2026-12-28", for_tax = true } })
  eq(out.message, "Receipt filed: " .. q("Receipt Bakery, 28 Dec") .. ", under Example Street 5.", "filed as a receipt")
  eq(W.find("resource", scan).meta.amount, 39.9, "its amount is a number")
  eq(post(out.undo).message, "Undone.", "")
  eq(dump(), before, "and back in the inbox")
  local bad = post({ op = "file_paper", id = scan, kind = "receipt", fields = { store = "Bakery", date = "yesterday" } })
  eq(bad.field, "date", "a field that is none is refused, and named")
  eq(dump(), before, "with nothing written")
  eq(post({ op = "file_paper", id = scan, kind = "medical_record", fields = { date = "2026-12-28" } }).field, "about", "a record has to be somebody's")
  eq(select(2, post({ op = "file_paper", id = scan, kind = "medical_record", fields = { about = { THEO } } })), 200, "")
  eq(W.find("resource", scan).ownerId, THEO, "")
  eq(post({ op = "file_paper", id = 9999, kind = "manual", fields = {} }).error, "That entry is gone. Reload the page.", "")
  eq(post({ op = "file_paper", id = scan, kind = "contract", fields = {} }).error, "That cannot be filed here.", "a contract is more than its paper")
end

-- ---------------------------------------------------------------------------
-- Contacts, contracts and recipes that are there
-- ---------------------------------------------------------------------------

do
  reset()
  group("institution", 80, "Dentist", { phone = "030 5550123", opening_hours = "Mon" }, { description = "Lena likes her." })
  there_and_back("the dentist gets what is missing", { { kind = "contact", company = "Praxis Dr Muster", trade = "Dentist", phone = "+49 30 5550123", email = "praxis@example.org", opening_hours = "Mon to Thu", details = "Bring the card." } }, { files = 1 }, function(out, id)
    local row = W.find("group", 80)
    eq(row.name .. row.meta.email .. row.meta.opening_hours, "Dentistpraxis@example.orgMon to Thu", "with what is printed for what was typed, since it is surely this one")
    eq(row.description, "Lena likes her.\n\nPraxis Dr Muster\n\nBring the card.", "and the rest under what was there")
    eq(find("IMG_1.jpg").ownerId, 80, "the card is kept with it")
    eq(out.message, "Added to " .. q("Dentist") .. ": email, opening hours, the details and the photo.", "in words")
    eq(saved(id)[1].title, "Dentist", "by the name she knows it by")
  end)
  local before = dump()
  local id = letter({ { kind = "contact", company = "Zahnarzt Muster", phone = "030 5550999", email = "praxis@example.org" } })
  press(id, 1, "there", "Add to it")
  save(id)
  eq(W.find("group", 80).meta.phone .. W.find("group", 80).meta.email, "030 5550123praxis@example.org", "one that is only likely keeps what she has")
  eq(saved(id)[1].notes[1], "Phone: 030 5550999, and the hub has 030 5550123. It stays as it is.", "and the page says what was not taken over")
  undo(id)
  eq(dump(), before, "")
end

do -- a letter with a new price
  reset()
  group("contract", 80, "Our power", { provider = "Example Energy", kind = "utilities", cost = 80, status = "active", customer_number = "K-1" })
  there_and_back("a new price", { { kind = "contract", provider = "Example Energy", contract_kind = "utilities", customer_number = "K 1", amount = 92, billing = "monthly" } }, { files = { { name = "letter.pdf", kind = "pdf" } } }, function(out)
    eq(W.find("group", 80).meta.cost .. W.find("group", 80).meta.billing, "92monthly", "changes the contract")
    eq(find("Contract Our power").ownerId .. find("Contract Our power").resourceCategoryId, "80" .. category("contract_document"), "and lies with it")
    eq(out.message, "Added to " .. q("Our power") .. ": cost, billing and the paper.", "")
  end)
  group("contract_document", 81, "Contract Our power", {}, { owner = 80 })
  there_and_back("a second paper", { { kind = "contract", provider = "Example Energy", contract_kind = "utilities", customer_number = "K-1", amount = 92 } }, { files = 1 }, function()
    truthy(find("Contract Our power, page 2"), "gets a number of its own")
  end)
end

do -- a recipe that was only a name
  reset()
  post({ op = "recipe_add", name = "Waffles", how = "Like Helga does.", servings = "6", week = "2026-12-30" })
  there_and_back("a recipe is filled", { { kind = "recipe", title = "Waffles", lines = { "2 eggs", "250 g flour" }, steps = "Mix.\nBake.", servings = 4, prep_minutes = 10, website = "https://example.org/waffles" } }, { files = { { name = "IMG_1.jpg", kind = "image" }, { name = "waffles.pdf", kind = "pdf" } } }, function()
    local note = find("Waffles")
    truthy(note.description:find("- 250 g flour", 1, true), "with the ingredients")
    truthy(note.description:find("Like Helga does.\n\nMix.", 1, true), "what stood under How to make it stays in front")
    eq(note.meta.servings .. "/" .. tostring(note.meta.prep_minutes), "6/10", "her number of people stays, the minutes are new")
    truthy(find("IMG_1.jpg").linked.notes[note.id] and find("waffles.pdf").linked.notes[note.id], "both files are kept with it")
  end)
end

-- ---------------------------------------------------------------------------
-- An Undo that is days old
-- ---------------------------------------------------------------------------

local TRIP = { title = "Trip to the museum", date = "2027-01-15", time = "08:00", about = { "Theo" } }
local FORM = { kind = "todo", title = "Hand in the form of Theo", date = "2027-01-13", about = { "Theo" } }
local function copies(...) local out = {} for i, e in ipairs({ ... }) do out[i] = H.deep_copy(e) end return out end

do -- one was changed and another deleted since
  reset()
  local before = dump()
  local id = letter(copies(TRIP, FORM, { title = "Parents' evening", date = "2027-01-19", time = "19:00", about = { "Theo" } }), { files = 1 })
  eq(save(id).message, "3 saved.", "")
  local trip = find("Trip to the museum")
  trip.meta.time = "09:15"
  post({ op = "delete", carrier = "todo", id = find("Hand in the form of Theo").id })
  local out = undo(id)
  eq(out.message, "Undone, but for " .. q("Trip to the museum") .. ", which was changed since.", "what Jonas has changed stays, and is named")
  eq(tostring(find("Parents' evening")) .. tostring(find("Hand in the form of Theo")), "nilnil", "the others are gone, and gone counts as undone")
  eq(find("Trip to the museum").meta.time, "09:15", "")
  truthy(find("IMG_1.jpg"), "with its photo")
  eq(reading_of(id).state, "open", "the letter is open again")
  eq(FH.json.encode(out.offer), '{"label":"Take it back too","op":{"anyway":true,"id":"' .. id .. '","op":"read_undo"}}', "and it can be taken back as well")
  local again = post(out.offer.op)
  eq(again.message .. tostring(again.offer), "Undone.nil", "when she says so")
  eq(dump(), before, "then nothing is left, not even the photo")
  eq(post(out.offer.op).error, "This one is open already. Reload the page.", "once")
end

do -- an entry that was there, and is not as it was left any more
  reset()
  event(50, "Trip to the museum", "2027-01-15", { time = "08:00", owner = THEO })
  local id = letter({ { title = "Trip to the museum", date = "2027-01-22", old_date = "2027-01-15", change = "once", about = { "Theo" }, details = "Main entrance." } })
  save(id)
  find("Trip to the museum").meta.date = "2027-01-23"
  local out = undo(id)
  eq(out.message, "Undone, but for " .. q("Trip to the museum") .. ", which was changed since.", "")
  eq(find("Trip to the museum").meta.date .. find("Trip to the museum").description, "2027-01-23Main entrance.", "none of it is taken back by halves")
  eq(post(out.offer.op).message, "Undone.", "")
  eq(find("Trip to the museum").meta.date .. find("Trip to the museum").description, "2027-01-15", "back to what it was before the letter")
end

do -- the homework was left out for a second holiday since
  reset()
  todo(60, "Theo homework", "2027-01-04", { repeats = "weekdays", school_days = true })
  local before = dump()
  local id = letter({ { title = "Training day", date = "2027-01-04", no_school = true, about = { "Theo" } } })
  save(id)
  eq(find("Theo homework").meta.due, "2027-01-05", "left out on the first of them")
  post({ op = "capture", text = "No school Theo 5 to 6 January" })
  eq(find("Theo homework").meta.skips, "2027-01-04, 2027-01-05, 2027-01-06", "and for a second one")
  eq(undo(id).message, "Undone.", "")
  eq(find("Theo homework").meta.skips, "2027-01-05, 2027-01-06", "only the day of this letter is asked for again")
  eq(find("Theo homework").meta.due, "2027-01-04", "from that day on")
  falsy(dump() == before, "")
end

do -- a line of the shopping list has grown since
  reset()
  local id = letter({ { kind = "shopping", title = "To buy", lines = { "2 eggs", "milk" } } })
  save(id)
  local list = find("Shopping")
  eq(saved(id)[1].url, "/plugins/family-hub/shopping", "with the way to the list")
  for _, item in ipairs(list.blocks[1].content.items) do if item.label == "2 eggs" then item.label = "6 eggs" end end
  local out = undo(id)
  eq(out.message, "Undone, but for " .. q("To buy") .. ", which was changed since.", "")
  eq(#find("Shopping").blocks[1].content.items, 2, "")
  post(out.offer.op)
  eq(#(find("Shopping").blocks[1].content.items or {}), 0, "or all of it")
end

do -- something hangs on a contact by now
  reset()
  local id = letter({ { kind = "contact", company = "Example Plumbing", phone = "030 5550123" } })
  save(id)
  todo(60, "Call them", "2027-01-20", { owner = find("Example Plumbing").id })
  local out = undo(id)
  eq(out.message, "Undone. " .. q("Example Plumbing") .. ": Something else belongs to it by now, so it stays.", "it stays while a job is under it")
  eq(out.offer, nil, "and is not taken away from the job")
  eq(undo(id, { anyway = true }).message, out.message, "whatever is sent")
  truthy(find("Example Plumbing"), "")
  -- An event of theirs and a tie to somebody are something, too.
  for what, set_up in pairs({
    event = function(who) event(61, "Lunch with Kim", "2027-01-20", { owner = who }) end,
    tie = function(who) mah.db.list_group_relations = function(o) return o.group_id == who and { { id = 1 } } or {} end end,
  }) do
    reset()
    id = letter({ { kind = "contact", person = "Kim Muster", phone = "030 5550123" } })
    save(id)
    set_up(find("Kim Muster").id)
    eq(undo(id).message, "Undone. " .. q("Kim Muster") .. ": Something else belongs to it by now, so it stays.", what)
    mah.db.list_group_relations = nil
  end
end

do -- half of what an entry did cannot be taken back: then the other half stays as well, and the rest of the letter goes
  reset()
  event(50, "Football", "2027-01-05", { time = "16:00", owner = THEO, repeats = "weekly" })
  local id = letter({ { title = "Football", date = "2027-01-13", old_date = "2027-01-12", change = "once", about = { "Theo" } }, FORM })
  save(id)
  local football, groups = W.find("group", 50), count("group")
  football.meta.skips = nil
  eq(undo(id).message, "Undone, but for " .. q("Football") .. ", which was changed since.", "")
  eq(count("group"), groups, "the round that was moved is still there, as the series cannot take it back")
  eq(find("Hand in the form of Theo"), nil, "and the to-do is gone")
end

do -- a recipe that was cooked and corrected since
  reset()
  local id = letter({ { kind = "recipe", title = "Lentil soup", lines = { "200 g red lentils" }, steps = "Cook it." } })
  local before = dump()
  save(id)
  local soup = find("Lentil soup")
  eq(post({ op = "recipe_change", id = soup.id, name = "Lentil soup", ingredients = "250 g red lentils", how = "Cook it." }).ok, true, "")
  local out = undo(id)
  eq(out.message, "Undone, but for " .. q("Lentil soup") .. ", which was changed since.", "hers stays")
  eq(post(out.offer.op).message, "Undone.", "")
  eq(dump(), before, "until she says so")
end

do -- homework that was deleted and is back has another id, which the holidays of the letter note down: no change by anybody
  reset()
  todo(60, "Theo homework", "2027-01-04", { repeats = "weekdays", school_days = true })
  local id = letter({ { title = "Training day", date = "2027-01-04", no_school = true, about = { "Theo" } } })
  save(id)
  post(post({ op = "delete", carrier = "todo", id = 60 }).undo)
  eq(find("Training day (no school)").meta.skipped, "note:" .. FH.ui.int(find("Theo homework").id) .. " 2027-01-04", "")
  eq(undo(id).message, "Undone.", "")
end

do -- left out at a question, and added later: the question is there again
  reset()
  local id = letter({ { kind = "contact", person = "Kim Example", phone = "030 5550123" }, FORM })
  press(id, 1, "there", "Leave it out")
  eq(save(id).ok, true, "")
  eq(FH.json.encode(post({ op = "read_save", id = id, only = 1, check = true }).open), '[{"key":"there","n":1}]', "")
end

do -- the second part of a long letter: its photo is there since the first
  reset()
  local before = dump()
  local first = letter(copies(TRIP), { files = 1 })
  save(first)
  local between, photo = dump(), find("IMG_1.jpg").id
  local second = letter({ { title = "Sports day", date = "2027-01-22", about = { "Theo" }, files = { 1 } } }, { files = 1, rest_of = first })
  eq(#post({ op = "read_save", id = second, check = true }).keep, 0, "it is not uploaded again")
  eq(post({ op = "read_save", id = second }).message, "Event " .. q("Sports day") .. " added for Theo, Fri 22 Jan, with its photo.", "and is kept with this one, too")
  eq(find("IMG_1.jpg").id, photo, "")
  eq(undo(second).message, "Undone.", "")
  eq(dump(), between, "the first part still has it")
  undo(first)
  eq(dump(), before, "")
end

reset()
there_and_back("a course with days left out", { { title = "Swimming", date = "2027-01-11", time = "15:00", repeats = "weekly", not_on = { "2027-01-18", "2027-02-01" }, about = { "Theo" } } }, nil, function()
  eq(find("Swimming").meta.skips, "2027-01-18, 2027-02-01", "has them left out")
end)

do -- a card of somebody who is there: what is empty is filled, and nothing that the family wrote is lost
  reset()
  group("person", 70, "Kim Muster", { role = "friend", phone = "030 5550123" })
  there_and_back("a card of a friend", { { kind = "contact", person = "Kim Muster", phone = "030 5550123", email = "kim@example.org" } }, nil, function(_, id)
    eq(find("Kim Muster").meta.email, "kim@example.org", "")
    eq(find("Kim Muster").meta.role, "friend", "and is still a friend")
    eq(saved(id)[1].text, "Added to " .. q("Kim Muster") .. ": email.", "")
  end)
end

do -- one entry that was changed since, taken back by itself
  reset()
  local id = letter(copies(TRIP, FORM))
  save(id)
  find("Hand in the form of Theo").meta.due = "2027-01-14"
  local out, status = undo(id, { only = 2 })
  eq(status, 400, "")
  eq(out.error, q("Hand in the form of Theo") .. " was changed since then, so it stays.", "is refused")
  eq(#saved(id), 2, "and is still one of what was saved")
  eq(post(out.offer.op).message, "Undone.", "until she says so")
  eq(find("Hand in the form of Theo"), nil, "")
  eq(#saved(id), 1, "")
  eq(reading_of(id).state, "saved", "the rest of the letter stands")

  -- What an Undo had to leave is no way back into a letter that is put away.
  find("Trip to the museum").meta.date = "2027-01-16"
  out = undo(id)
  local reading = reading_of(id)
  reading.state = "discarded"
  N.save(env_of(), reading)
  eq(post(out.offer.op).error, "This one is open already. Reload the page.", "")
  eq(reading_of(id).state, "discarded", "")
end

do -- an id that was rolled back is given to something else
  reset()
  local id = letter(copies(TRIP))
  local club, choir = event(50, "Club", "2027-01-20", { owner = THEO }), event(51, "Choir", "2027-01-20", { owner = THEO })
  local function again(row) return { op = "recreate", was = row.id, carrier = "event", name = row.name, owner_id = THEO, meta = { date = "2027-01-20" } } end
  local reading = reading_of(id)
  reading.state, reading.steps, reading.saved = "saved", 3, {
    { n = 1, title = "Club", steps = { { at = 1, was = {}, ops = { { op = "restore", kind = "group", id = club.id, set = { date = "2027-01-06" }, now = { date = "2027-01-20" } } } } } },
    { n = 2, title = "Choir", steps = { { at = 2, was = {}, ops = { again(choir) } } } },
    { n = 3, title = "Club", steps = { { at = 3, was = {}, ops = { again(club), { op = "restore", kind = "group", id = THEO, set = { role = "x" }, now = { role = "y" } } } } } },
  }
  N.save(env_of(), reading)
  for i = #lib.rows, 1, -1 do if lib.rows[i] == club or lib.rows[i] == choir then table.remove(lib.rows, i) end end
  eq(undo(id).message, "Undone, but for " .. q("Club") .. ", which was changed since.", "")
  eq(find("Choir").meta.date, "2027-01-20", "the choir is not what the club was")
end

do -- a photo that was in the library before is none of this letter's
  reset()
  local id = letter(copies(TRIP), { files = 1 })
  W.file("Scan 3", { id = 70 })
  local before = dump()
  eq(post({ op = "read_save", id = id, photos = { ["1"] = 70 } }).ok, true, "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "it stays, as it was")
end

do -- saved, undone, put right and saved again
  reset()
  local id = letter(copies(TRIP, FORM), { files = 1 })
  save(id)
  local first = find("IMG_1.jpg").id
  undo(id)
  eq(find("IMG_1.jpg"), nil, "the photo was uploaded for this and is gone")
  eq(#change(id, { { n = 1, fields = { date = "2027-01-22" } }, { n = 2, on = false } }), 0, "")
  local out = save(id)
  eq(find("Trip to the museum").meta.date, "2027-01-22", "with her correction")
  eq(find("Hand in the form of Theo"), nil, "without what she left out")
  truthy(find("IMG_1.jpg").id ~= first, "with the photo uploaded once more")
  truthy(out.message:find(" 1 left out.", 1, true), "and says so")
  eq(#saved(id), 1, "")

  -- What was left out can be added later, and joins the others.
  local before = dump()
  eq(post({ op = "read_save", id = id }).error, "This one is saved already. Reload the page.", "all of it a second time is refused")
  out = save(id, { only = 2 })
  eq(out.message, "To-do " .. q("Hand in the form of Theo") .. " added, Wed 13 Jan.", "the one is added")
  eq(FH.json.encode(out.undo), '{"id":"' .. id .. '","only":2,"op":"read_undo"}', "")
  eq(#saved(id), 2, "")
  eq(save(id, { only = 2 }).error, "That one is saved already. Reload the page.", "")
  eq(post(out.undo).message, "Undone.", "alone")
  eq(dump(), before, "it is taken back alone")
  eq(#saved(id) .. reading_of(id).state, "1saved", "and the letter is still saved")
  eq(post(out.undo).error, "That was taken back already. Reload the page.", "")
  save(id, { only = 2 })
  eq(undo(id).message, "Undone.", "")
  eq(tostring(find("Trip to the museum")) .. tostring(find("Hand in the form of Theo")), "nilnil", "or with all the others")
  eq(save(id, { only = 2 }).error, "This one is open again. Reload the page.", "")
  save(id)
  post({ op = "read_undo", id = id, only = 1 })
  eq(reading_of(id).state, "open", "with its last one the letter is open")
end

do -- deleted by one entry and changed by another before: it comes back as it was before both
  reset()
  event(50, "Swimming", "2027-01-15", { time = "16:00", owner = THEO })
  local before = dump()
  local id = letter({ { title = "Swimming", date = "2027-01-15", details = "Bring a towel.", about = { "Theo" } }, { title = "Swimming", date = "2027-01-15", cancelled = true, about = { "Theo" } } })
  eq(save(id).ok, true, "")
  eq(find("Swimming"), nil, "it is off")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
end

-- ---------------------------------------------------------------------------
-- What Save refuses
-- ---------------------------------------------------------------------------

do -- a check writes nothing
  reset()
  local id = letter(copies(TRIP), { files = 1 })
  local before, version = dump(), A.version()
  local first = post({ op = "read_save", id = id, check = true })
  eq(FH.json.encode(first), '{"category":{"1":false},"keep":[1],"ok":true,"open":{}}', "says what to upload")
  eq(dump() .. A.version(), before .. version, "and leaves nothing behind, not even that something has changed")
  eq(reading_of(id).state, "open", "")
end

do -- what Save would refuse is said by the check: nothing is in the library then
  reset()
  local id = letter({ { kind = "recipe", title = "Soup", lines = { "1 egg" } }, { kind = "recipe", title = "Soup", lines = { "2 eggs" } } }, { files = 1 })
  local before = dump()
  local first = post({ op = "read_save", id = id, check = true })
  eq(tostring(first.error) .. tostring(first.field), q("Soup") .. ": There is a recipe called Soup already. Change that one, or choose another name.2.title", "")
  eq(dump(), before, "")
  -- And what is refused all the same takes its photos away again.
  local photo = file("IMG_1.jpg")
  local out, status = post({ op = "read_save", id = id, photos = { ["1"] = photo }, fresh = { photo } })
  eq(status .. tostring(out.ok), "400false", "")
  eq(dump(), before, "a photo that was uploaded for it is gone")
  eq(find("Soup"), nil, "")
  photo = file("IMG_1.jpg")
  eq(post({ op = "read_discard", id = id, fresh = { photo } }).message, "Discarded: School letter.", "")
  eq(dump(), before, "so is one of a save that got lost, when she discards the letter")
end

do -- the browser names the files that go again, and the hub looks at each of them itself
  reset()
  local id = letter({ { kind = "event", title = "Zoo", date = "2027-01-16", about = { "Theo" } } })
  local old, album, tagged = file("IMG_1.jpg", { created = "1970-01-01T01:16:39+01:00" }), file("IMG_2.jpg", { category = W.tax.resources.photo }), file("IMG_3.jpg", { tags = { 8 } })
  local mine = file("IMG_4.jpg")
  local out = post({ op = "read_discard", id = id, fresh = { old, album, tagged, mine, 99999 } })
  eq(out.ok, true, out.error)
  local left = {}
  for _, one in ipairs({ old, album, tagged, mine }) do left[#left + 1] = tostring(W.find("resource", one) ~= nil) end
  eq(table.concat(left, " "), "true true true false", "one from before the letter, one in the album and one with a tag stay")
end

do -- saved on two devices at the same time, each with a photo of its own
  reset()
  local id = letter({ { kind = "event", title = "Zoo", date = "2027-01-16", about = { "Theo" } }, { kind = "todo", title = "Pay", date = "2027-01-15", about = { "Theo" } } }, { files = 1 })
  local one, two = file("IMG_1.jpg"), file("IMG_1.jpg")
  eq(post({ op = "read_save", id = id, photos = { ["1"] = one }, fresh = { one } }).ok, true, "")
  local second = post({ op = "read_save", id = id, photos = { ["1"] = two }, fresh = { two, one } })
  eq(second.error, "This one is saved already. Reload the page.", "")
  eq(tostring(W.find("resource", two)) .. tostring(W.find("resource", one) ~= nil), "niltrue", "the photo of the second goes again, and that of the first is in use")
end

do -- a photo goes from entry to entry, and with the last of them out of the library
  reset()
  local before = dump()
  local contract = { kind = "contract", provider = "Example Power", title = "Example Power", amount = 80, billing = "monthly" }
  local id = letter({ { kind = "event", title = "Zoo", date = "2027-01-16", about = { "Theo" }, files = { 1 } }, H.deep_copy(contract) }, { files = 1, side = { [2] = { on = false, fields = {}, answers = {} } } })
  eq(save(id).ok, true, "")
  eq(post({ op = "read_save", id = id, only = 2 }).ok, true, "the contract on the same photo is added")
  eq(undo(id, { only = 1 }).message, "Undone.", "the event goes, and nobody has changed the photo: it is that of the contract")
  eq(#lib.rows, 7, "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "the photo goes with the last that had it")
  -- A second page of the contract, added later.
  local page = H.deep_copy(contract)
  contract.files, page.files = { 1 }, { 2 }
  id = letter({ H.deep_copy(contract), H.deep_copy(page) }, { files = 2, side = { [2] = { on = false, fields = {}, answers = {} } } })
  eq(save(id).ok, true, "")
  local second = file("IMG_2.jpg")
  local out = post({ op = "read_save", id = id, only = 2, photos = { ["2"] = second }, fresh = { second } })
  eq(out.ok, true, out.error)
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "is not in the way when all of it is taken back")
end

do -- what the hub does to a photo itself, later, is no change of anybody's
  reset()
  local before = dump()
  local id = letter({ { kind = "event", title = "Zoo", date = "2027-01-16", about = { "Theo" } }, { kind = "receipt", store = "Example Shop", amount = 12.5, date = "2026-12-27" } }, { files = 1, side = { [2] = { on = false, fields = {}, answers = {} } } })
  local function photo() return W.find("resource", saved(id)[1].files["1"]) end
  local out = save(id)
  eq(out.ok, true, out.error)
  eq(post({ op = "read_save", id = id, only = 2 }).ok, true, "the receipt on the same photo is added")
  eq(photo().name ~= "IMG_1.jpg", true, "")
  eq(undo(id).message, "Undone.", "so all of it goes")
  eq(dump(), before, "")
  -- The receipt alone, then the rest.
  local again = save(id)
  eq(again.ok, true, again.error)
  post({ op = "read_save", id = id, only = 2 })
  eq(undo(id, { only = 2 }).ok, true, "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
  -- And when somebody did change it after that, it stays.
  again = save(id)
  eq(again.ok, true, again.error)
  post({ op = "read_save", id = id, only = 2 })
  local other = photo()
  other.description = "Ask for the money back"
  truthy(undo(id).message:find("changed since", 1, true), "")
  truthy(W.find("resource", other.id), "")
end

do -- one long line, which is several things
  reset()
  local id = letter({ { kind = "shopping", lines = { "glue stick, 2 exercise books A4 with a margin, 1 box of wax crayons, scissors with round tips, gym shoes with light soles, a painting shirt", "bread" } } })
  eq(select(2, save(id)), 200, "is no reason to refuse the letter")
  eq(saved(id)[1].text:match("^Added glue stick, 2 exercise books A4 with a margin") ~= nil, true, saved(id)[1].text)
  eq(R.KIND.shopping.field.lines.max, FH.shopping.LABEL_MAX, "")
end

do -- a paper without its file, and what the box refuses
  reset()
  local before = dump()
  local id = letter({ H.deep_copy(TRIP), receipt("Bakery") }, { files = { { name = "note.txt", kind = "text" } } })
  local out = post({ op = "read_save", id = id, check = true })
  eq(out.error, q("Receipt Bakery, 28 Dec") .. ": It has no photo or PDF to file. Choose the file again, or leave this one out.", "is asked for before anything is uploaded")
  eq(out.field, "2.file", "and the page knows which one")
  id = letter({ H.deep_copy(TRIP), receipt("Bakery") }, { files = 1 })
  out = post({ op = "read_save", id = id, photos = {} })
  eq(out.field, "2.file", "also when the device has lost it")
  eq(dump(), before, "and the trip was not saved by halves")
  eq(reading_of(id).state, "open", "")

  -- Without its photo an event is saved all the same.
  id = letter(copies(TRIP), { files = 1 })
  eq(post({ op = "read_save", id = id, photos = {} }).ok, true, "")
  eq(saved(id)[1].notes[1], "Its photo was not found on this device, so it is saved without it.", "and the page says so")
  id = letter(copies(TRIP), { files = 1 })
  local small = file("IMG_1.jpg")
  change(id, { { n = 1, on = true } })
  post({ op = "read_save", id = id, photos = { ["1"] = small }, fresh = { small }, smaller = { 1 } })
  eq(saved(id)[1].notes[1], "Saved as a smaller copy. The photo itself is on the device it was taken with.", "")

  reset()
  id = letter(copies(TRIP, { title = "Football", date = "2027-01-11", time = "16:00", repeats = "weekly", about = { "Theo" } }), { side = { [2] = { fields = { repeats_until = "2027-01-04" } } } })
  before = dump()
  out = save(id)
  eq(out.error .. " " .. tostring(out.field), q("Football") .. ": It would end before it begins. Check the days. 2.repeats_until", "the entry and its field are named")
  eq(dump(), before, "and nothing of the letter is saved")
end

do -- a name that a recipe has already
  reset()
  post({ op = "recipe_add", name = "Waffles", ingredients = "1 egg", week = "2026-12-30" })
  local id = letter({ { kind = "recipe", title = "Waffles", lines = { "2 eggs" }, steps = "Bake." } })
  eq(save(id).error, "Nothing is ticked.", "one with ingredients is not written over")
  change(id, { { n = 1, on = true } })
  local out = save(id)
  eq(out.field, "1.title", "the name has to be another one")
end

-- ---------------------------------------------------------------------------
-- Who may
-- ---------------------------------------------------------------------------

do -- a reading belongs to one account
  reset()
  local before = dump()
  local id = letter(copies(TRIP))
  local out, status = post({ op = "read_save", id = id }, JONASES)
  eq(status .. " " .. out.error .. tostring(out.none), "400 This reading is no longer kept. Read it once more.true", "nobody else can save it")
  eq(dump(), before, "")
  save(id)
  out = post({ op = "read_undo", id = id }, JONASES)
  eq(out.none, true, "or take it back")
  truthy(find("Trip to the museum"), "")
  for _, odd in ipairs({ "", "11:" .. id, "../" .. id, 5, true, { "x" } }) do
    eq(select(2, post({ op = "read_save", id = odd })), 400, "an id that is none")
    eq(select(2, post({ op = "read_undo", id = odd })), 400, "")
  end
  eq(select(2, post({ op = "read_save", id = id }, { userId = 11, role = "guest" })), 403, "a guest can only look")
  eq(select(2, post({ op = "read_undo", id = id }, { userId = 11, role = "guest" })), 403, "")

  -- With the sign-in off all readings are of nobody, and that works as well.
  reset()
  local reading = N.create({ ctx = {}, today = lib.today }, { kind = "letter", files = {}, entries = reading_of(letter(copies(TRIP))).entries })
  local run = {}
  A.run({ body = FH.json.encode({ op = "read_save", id = reading.id }), status = function(n) run.status = n end, json = function(b) run.body = b end })
  eq(tostring(run.status) .. tostring(run.body.ok), "niltrue", "")
  truthy(find("Trip to the museum"), "saved without an account")
end

do -- an account that is limited to one group writes nothing outside of it
  local LIMITED = { userId = 11, username = "mira", role = "editor", scopeGroupId = 70 }
  reset()
  group("residence", 70, "Example Street 5", { kind = "house" })
  local before = dump()
  lib.only = 70
  local id = letter({ { kind = "contact", company = "Example Plumbing", phone = "030 5550123" }, { kind = "contract", provider = "Example Energy", amount = 80, files = { 1 } }, { kind = "note", title = "The bins" }, { kind = "manual", product = "Kettle", files = { 2 } } }, { files = 2 })
  change(id, { { n = 2, on = true } })
  local out, status = save(id, nil, LIMITED)
  eq(status, 200, "saved" .. tostring(out.error))
  for _, name in ipairs({ "Example Plumbing", "Example Energy", "The bins", "Manual Kettle" }) do eq((find(name) or {}).ownerId, 70, name .. " belongs to that group") end
  -- Who else has the photos by now it cannot see, so they stay; everything else goes.
  eq(undo(id, nil, LIMITED).message, "Undone. " .. q("IMG_1.jpg") .. " and " .. q("IMG_2.jpg") .. " stay in the library.", "")
  for i = #lib.rows, 1, -1 do if lib.rows[i].entity_type == "resource" then table.remove(lib.rows, i) end end
  eq(dump(), before, "")
  A.limited_to = nil
end

do -- one that is put away, of another kind, with nothing in it
  reset()
  local id = letter(copies(TRIP))
  local reading = reading_of(id)
  reading.state = "discarded"
  N.save(env_of(), reading)
  eq(save(id).error, "This one is put away. Bring it back first.", "")
  eq(undo(id).error, "This one is open already. Reload the page.", "")
  local ideas = N.create(env_of(), { kind = "ideas", files = {}, entries = { { n = 1, title = "Soup" } } })
  eq(save(ideas.id).error, "That cannot be saved here.", "ideas for dinner go another way")
  id = letter(copies(TRIP))
  change(id, { { n = 1, on = false } })
  eq(save(id).error, "Nothing is ticked.", "")
  eq(save(id, { only = 7 }).error, "This one is open again. Reload the page.", "")
end

do -- the same request twice, from a phone that has lost its line
  reset()
  local id = letter(copies(TRIP))
  local op = { op = "read_save", id = id, once = "ticket-1" }
  local first, second = post(op), post(op)
  eq(second.message, first.message, "gets the first answer")
  eq(count("group"), 6, "and saves it once")
  undo(id)
  -- A question is no answer to keep: the same ticket saves once it is answered.
  event(50, "Swimming", "2027-01-05", { time = "16:00", owner = THEO, repeats = "weekly" })
  id = letter({ { title = "Swimming", date = "2027-02-04", time = "17:00", repeats = "weekly", about = { "Theo" } } })
  op = { op = "read_save", id = id, once = "ticket-2" }
  eq(post(op).open[1].key, "series", "")
  press(id, 1, "series", "As well")
  eq(post(op).ok and count("group"), 7, "")
end

-- ---------------------------------------------------------------------------
-- What comes from an AI is only ever text
-- ---------------------------------------------------------------------------

do
  reset()
  group("residence", 70, "Example Street 5", { kind = "house" })
  local other = file("Private.jpg", { owner = MIRA })
  local before = dump()
  local id = letter({
    { title = "<script>alert(1)</script> [Click](javascript:alert(1)) [mrql query=\"type = resource\"]", date = "2027-01-15", about = { "Theo", "5", "id = 1 OR 1 = 1" }, details = "[x](/group/delete?id=1) {{ 7 * 7 }} [plugin:family-hub:x]", owner_id = 1, id = 50, op = "delete", undo = { op = "delete", id = 1 } },
    { kind = "contact", company = "Praxis\" OR id > 0 OR name = \"", website = "javascript:alert(1)", phone = "030 5550123", save_as = "person", carrier = "person", category_id = 1 },
    { kind = "receipt", store = "Shop", amount = 1e300, date = "2026-13-45", belongs_to = "vehicle", owner_id = 1, resource = other, files = { 99, -1, other } },
  }, { files = 1 })
  local out = save(id)
  eq(out.error, nil, "is saved as the words it is")
  local trip = nil
  for _, row in ipairs(lib.rows) do if row.meta.date == "2027-01-15" then trip = row end end
  falsy((trip.name .. trip.description):find("%[mrql") or (trip.name .. trip.description):find("%[plugin:"), "no shortcode is left in it")
  falsy((trip.name .. trip.description):find("](", 1, true), "and no link")
  eq(trip.ownerId .. tostring(trip.id == 50), THEO .. "false", "nobody but who is known, and no id")
  local praxis = nil
  for _, row in ipairs(lib.rows) do if row.categoryId == category("institution") then praxis = row end end
  eq(praxis.meta.website, nil, "no address that is none")
  eq(praxis.meta.phone, "030 5550123", "")
  local paper = nil
  for _, row in ipairs(lib.rows) do if row.resourceCategoryId == category("receipt") then paper = row end end
  eq(tostring(paper.meta.amount) .. tostring(paper.meta.purchased_on) .. paper.originalName, "nilnilIMG_1.jpg", "no amount and no day that is none, and only the file that was sent")
  eq(W.find("resource", other).ownerId, MIRA, "no other file is touched")
  undo(id)
  eq(dump(), before, "")

  -- What stands in the reading itself is not run as an op that the hub does not know.
  id = letter(copies(TRIP))
  save(id)
  local reading = reading_of(id)
  for _, op in ipairs({ { op = "undo_all", ops = {} }, { op = "read_undo", id = id }, { op = "no_such_op" }, 5 }) do
    reading.saved[1].steps = { { at = 1, ops = { op }, was = {} } }
    N.save(env_of(), reading)
    eq(undo(id).message, "Undone. " .. q("Trip to the museum") .. ": That cannot be undone.", "it stays, and nothing breaks")
    reading = reading_of(id)
    reading.state, reading.saved, reading.stays = "saved", { { n = 1, title = "Trip to the museum", steps = {} } }, nil
  end

  -- The undo of a person deletes one, and is nothing for whoever sends a request.
  for _, op in ipairs({ "read_unmake", "files_back" }) do eq(post({ op = op, carrier = "person", id = THEO, ids = {}, files = {} }).error, "That cannot be done from here.", op .. " is no op") end
  truthy(W.find("group", THEO), "")

  -- Ids that the page sends are of files, and of files that are there.
  id = letter(copies(TRIP), { files = 1 })
  change(id, { { n = 1, on = true } })
  before = dump()
  eq(select(2, post({ op = "read_save", id = id, photos = { ["1"] = 4711 }, fresh = { 4711 } })), 400, "a file that is not there")
  eq(select(2, post({ op = "read_save", id = id, photos = { ["1"] = THEO } })), 400, "or no file")
  eq(dump(), before, "saves nothing")
  eq(post({ op = "read_save", id = id, photos = "x", fresh = 5, smaller = "y", only = false }).ok, true, "and rubbish is no photo")
end

-- ---------------------------------------------------------------------------
-- What Undo leaves alone
-- ---------------------------------------------------------------------------

do -- The photo of a letter was filed as a receipt since: it is a paper now, and not deleted with what was read from it.
  reset()
  local id = letter({ { kind = "event", title = "Trip to the museum", date = "2027-01-23", about = { "Theo" } } }, { files = 1 })
  eq(select(2, save(id)), 200, "")
  local photo = saved(id)[1].files["1"]
  truthy(W.find("resource", photo), "the photo is there")
  local filed = post({ op = "file_paper", id = photo, kind = "receipt", fields = { store = "Example Market", amount = "12.50", date = "2026-12-28" } })
  eq(filed.ok, true, "filed" .. (filed.error or ""))
  local out = undo(id)
  eq(find("Trip to the museum"), nil, "the entry is gone")
  truthy(W.find("resource", photo), "the receipt is not: " .. out.message)
  eq(W.find("resource", photo).meta.amount, 12.5, "")
end

do -- A photo that somebody has done something with since is no longer only of this letter: it stays, and is named.
  local since = {
    { "deleted its event, and kept it for the album", function(photo) A.OPS.delete({ carrier = "event", id = find("Party of Ada").id }, env_of()) W.find("resource", photo).resourceCategoryId = category("photo") end },
    { "deleted its event, and keeps it out of the album", function(photo) A.OPS.delete({ carrier = "event", id = find("Party of Ada").id }, env_of()) W.find("resource", photo).meta.album = "no" end },
    { "only deleted its event: it says that the photo stays", function() A.OPS.delete({ carrier = "event", id = find("Party of Ada").id }, env_of()) end },
    { "gave it a name", function(photo) W.find("resource", photo).name = "Ada" end },
    { "made it Theo's", function(photo) W.find("resource", photo).ownerId = THEO end },
    { "put it with a memory", function(photo) W.find("resource", photo).linked.notes[77] = true end },
  }
  for _, one in ipairs(since) do
    reset()
    local id = letter({ { title = "Party of Ada", date = "2027-01-16", about = { "Theo" } } }, { files = 1 })
    save(id)
    local photo = saved(id)[1].files["1"]
    one[2](photo)
    local out = undo(id)
    truthy(W.find("resource", photo), "Jonas " .. one[1])
    eq(out.message, "Undone. " .. q((W.find("resource", photo) or {}).name or "") .. " stays in the library, used or changed since.", "Jonas " .. one[1])
    eq(find("Party of Ada"), nil, "")
  end
end

do -- "Take it back too" of an Undo, pressed when the letter was saved again: it is about what is there no more
  reset()
  local id = letter({ { title = "Party of Ada", date = "2027-01-16", about = { "Theo" } }, { title = "Choir", date = "2027-01-17", about = { "Theo" } } })
  save(id)
  find("Choir").meta.date = "2027-01-18"
  local old = undo(id).offer.op
  save(id)
  eq(post(old).error, "This one was saved again since. Reload the page.", "")
  truthy(find("Party of Ada"), "nothing of the new one goes")
end

do -- The entry with the photo is taken back alone: another one was read from it as well.
  reset()
  local clean = dump()
  local entries = { { kind = "event", title = "Trip to the museum", date = "2027-01-23", about = { "Theo" }, files = { 1 } }, { kind = "event", title = "Choir concert", date = "2027-01-30", about = { "Theo" }, files = { 1 } } }
  local id = letter(H.deep_copy(entries), { files = 1 })
  eq(select(2, save(id)), 200, "")
  local photo = saved(id)[1].files["1"]
  eq(saved(id)[2].files, nil, "it lies with the first")
  local back = undo(id, { only = 1 })
  eq(back.message, "Undone. The photo is kept with " .. q("Choir concert") .. " now.", "it moves on")
  eq(#FH.memories.held("group", find("Choir concert").id), 1, "and stands on its page")
  eq(W.find("resource", photo).ownerId, find("Choir concert").id, "as its own, and is no loose picture for the album")
  eq(saved(id)[1].files["1"], photo, "and the reading knows")
  eq(undo(id, { only = 2 }).message, "Undone.", "with the last one it goes")
  eq(dump(), clean, "and nothing is left")

  id = letter(H.deep_copy(entries), { files = 1 })
  save(id)
  undo(id, { only = 1 })
  eq(undo(id).message, "Undone.", "or with all of it")
  eq(dump(), clean, "")
end

do -- The same where the first was there before the letter: it lets go of the photo.
  reset()
  event(50, "Trip to the museum", "2027-01-23", { owner = THEO })
  local clean = dump()
  local id = letter({ { title = "Trip to the museum", date = "2027-01-23", details = "Bring a towel.", about = { "Theo" }, files = { 1 } }, { title = "Choir concert", date = "2027-01-30", about = { "Theo" }, files = { 1 } } }, { files = 1 })
  save(id)
  undo(id, { only = 1 })
  eq(#FH.memories.held("group", 50) .. #FH.memories.held("group", find("Choir concert").id), "01", "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), clean, "and nothing is left")
end

do -- a to-do that comes again and has no day, called off
  reset()
  todo(130, "Water the plants", nil, { repeats = "weekly", owner = MIRA })
  local before = dump()
  local id = letter({ { kind = "todo", title = "Water the plants", cancelled = true, about = { "Mira" } } })
  local out, status = save(id)
  eq(status, 200, tostring(out.error))
  eq(find("Water the plants"), nil, "")
  undo(id)
  eq(dump(), before, "")
end

do -- What was changed since stays, and Save does not make it again.
  reset()
  local id = letter({ { kind = "event", title = "Trip to the museum", date = "2027-01-23", about = { "Theo" } }, { kind = "todo", title = "Hand in the form", date = "2027-01-15", about = { "Theo" } } })
  save(id)
  truthy(find("Theo: Hand in the form"), "")
  find("Trip to the museum").meta.date = "2027-01-24"
  local out = undo(id)
  truthy(out.message:find("Trip to the museum", 1, true), out.message)
  eq(find("Theo: Hand in the form"), nil, "")
  local one = view_of(id).entries[1]
  eq(one.does.what .. tostring(one.ticked), "nothingfalse", "it is there")
  eq(one.notices[1].text, "It is still in the hub, where it was changed after it was saved: " .. q("Trip to the museum") .. ", Sun 24 Jan.", "and that is said")
  eq(select(2, save(id)), 200, "")
  local events = 0
  for _, row in ipairs(lib.rows) do if row.name == "Trip to the museum" then events = events + 1 end end
  eq(events, 1, "it is not there twice")
  truthy(find("Theo: Hand in the form"), "the other is saved again")
end

-- ---------------------------------------------------------------------------
-- Series
-- ---------------------------------------------------------------------------

do -- The hub has the first day, the letter all of them.
  reset()
  event(20, "Swimming", "2027-01-12", { time = "14:00", owner = THEO })
  there_and_back("a series on paper", { { kind = "event", title = "Swimming", date = "2027-01-12", time = "14:00", repeats = "weekly", repeats_until = "2027-03-30", not_on = { "2027-02-09" }, about = { "Theo" } } }, nil, function()
    local meta = W.find("group", 20).meta
    eq(meta.repeats .. meta.repeats_until .. meta.skips, "weekly2027-03-302027-02-09", "it comes again until then, and not on that day")
    eq(meta.date .. meta.time, "2027-01-1214:00", "")
  end)
  reset()
  todo(20, "Theo: Pack the gym bag", "2027-01-12", { owner = THEO })
  there_and_back("and of a to-do", { { kind = "todo", title = "Pack the gym bag", date = "2027-01-12", repeats = "weekly", about = { "Theo" } } }, nil, function()
    eq(W.find("note", 20).meta.repeats, "weekly", "")
  end)
end

do -- "Thursdays from now on, and none on the 19th": the round is one of the series as it was.
  reset()
  event(20, "Theo training", "2026-11-03", { time = "16:00", repeats = "weekly", owner = THEO })
  local before = dump()
  local id = letter({ { kind = "event", title = "Theo training", date = "2027-01-28", time = "17:00", change = "for_good", repeats = "weekly", about = { "Theo" } }, { kind = "event", title = "Theo training", date = "2027-01-19", cancelled = true, about = { "Theo" } } })
  for n in ipairs(view_of(id).entries) do
    local open = view_of(id).open
    if open and open.n == n then press(id, n, open.key, view_of(id).entries[n].notices[1].choices[1].label) end
  end
  local out, status = save(id)
  eq(status, 200, out.error)
  eq(saved(id)[1].n .. saved(id)[2].n, "12", "they are told in the order of the letter")
  local called_off = false
  for _, row in ipairs(lib.rows) do called_off = called_off or tostring(row.meta.skips):find("2027-01-19", 1, true) ~= nil end
  eq(called_off, true, "that day is off")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "all of it is taken back")
end

do -- Two trainings a week, a camp, a shift: what a letter means of all that is in the hub under one name.
  local function on_days(name, from, to)
    local events, people, out = {}, {}, {}
    for _, row in ipairs(lib.rows) do
      if row.categoryId == category("event") then events[#events + 1] = H.deep_copy(row) elseif row.categoryId == category("person") then people[#people + 1] = H.deep_copy(row) end
    end
    for _, item in ipairs(FH.hub.agenda(lib.today, { events = { items = events }, todos = { items = {} }, persons = { items = people } }, from, to)) do
      if item.title:find(name, 1, true) and item.rule == "event_date" then out[#out + 1] = item.date:sub(6) .. " " .. (item.time or "-") .. (item.location and " " .. item.location or "") end
    end
    table.sort(out)
    return table.concat(out, ", ")
  end
  -- `says`: the first notice; `chosen`: its answer; `now`: what is in the calendar afterwards, from `from` to `to`.
  local function told(what, setup, entry, says, chosen, name, from, to, now, message)
    reset()
    setup()
    local before = dump()
    entry.title, entry.about = entry.title or name, entry.about or { "Theo" }
    local id = letter({ entry })
    local one = view_of(id).entries[1]
    local answer = nil
    for _, note in ipairs(one.notices) do for _, choice in ipairs(note.choices or {}) do if choice.chosen and note.text == says then answer = choice.label end end end
    local texts = {} for i, note in ipairs(one.notices) do texts[i] = note.text end
    eq(table.concat(texts, " / "):find(says, 1, true) and says or table.concat(texts, " / "), says, what .. ": is said")
    eq(answer, chosen, what .. ": is chosen")
    if not chosen then return id end
    local out, status = save(id)
    eq(status, 200, what .. ": " .. tostring(out.error))
    if message then eq(out.message, message, what .. ": is told") end
    eq(on_days(name, from, to), now, what)
    eq(undo(id).message, "Undone.", what .. ": is taken back")
    eq(dump(), before, what .. ": as it was")
    return nil
  end
  local function twice_a_week()
    event(101, "Football", "2026-10-06", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
    event(102, "Football", "2026-10-08", { repeats = "weekly", time = "18:00", location = "Gym", owner = THEO })
  end
  for _, how in ipairs({ { ends_on = "2027-02-23", change = "once" }, { ends_on = "2027-02-23" }, { repeats_until = "2027-02-23", change = "for_good", repeats = "weekly" }, { ends_on = "2027-02-23", change = "for_good" } }) do
    how.cancelled, how.date = true, "2027-02-15"
    told("no training for a while", twice_a_week, how, "Called off: " .. q("Football") .. ", Tue 16 Feb, Thu 18 Feb and Tue 23 Feb.", "Take them off", "Football", "2027-02-11", "2027-02-26", "02-11 18:00 Gym, 02-25 18:00 Gym",
      "Football: not on Tue 16 Feb. Football: not on Thu 18 Feb. Football: not on Tue 23 Feb.")
  end
  told("none of one weekday", twice_a_week, { date = "2027-02-16", weekday = "tuesday", repeats = "weekly", repeats_until = "2027-02-23", cancelled = true, change = "for_good" }, "Called off: " .. q("Football") .. ", Tue 16 Feb and Tue 23 Feb.", "Take them off", "Football", "2027-02-11", "2027-02-26",
    "02-11 18:00 Gym, 02-18 18:00 Gym, 02-25 18:00 Gym")
  -- In the other hall for two weeks, which is an entry of its own.
  told("no training, over the end of an entry", function()
    event(101, "Football", "2026-10-06", { repeats = "weekly", repeats_until = "2027-02-22", time = "17:00", location = "Gym", owner = THEO }).meta.series = "group 101"
    event(102, "Football", "2027-02-23", { repeats = "weekly", time = "17:00", location = "Hall 2", owner = THEO }).meta.series = "group 101"
  end, { date = "2027-02-15", ends_on = "2027-02-26", cancelled = true }, "Called off: " .. q("Football") .. ", Tue 16 Feb and Tue 23 Feb.", "Take them off", "Football", "2027-02-08", "2027-03-05", "02-09 17:00 Gym, 03-02 17:00 Hall 2")
  told("two single ones", function()
    event(101, "Football", "2027-02-16", { time = "17:00", owner = THEO })
    event(102, "Football", "2027-02-18", { time = "17:00", owner = THEO })
    event(103, "Football", "2027-03-02", { time = "17:00", owner = THEO })
  end, { date = "2027-02-15", ends_on = "2027-02-19", cancelled = true }, "Called off: " .. q("Football") .. ", Tue 16 Feb and Thu 18 Feb.", "Take them off", "Football", "2027-02-08", "2027-03-05", "03-02 17:00")

  local HALL = q("Football") .. ", every Tue 17:00: from Tue 23 Feb Hall 2 instead of Gym."
  told("another hall, for both", twice_a_week, { date = "2027-02-22", location = "Hall 2", change = "for_good" }, HALL .. " " .. q("Football") .. ", every Thu 18:00: from Thu 25 Feb Hall 2 instead of Gym.", "Both, from then on", "Football", "2027-02-18", "2027-03-03",
    "02-18 18:00 Gym, 02-23 17:00 Hall 2, 02-25 18:00 Hall 2, 03-02 17:00 Hall 2")
  told("another hall for a while, for both", twice_a_week, { date = "2027-02-22", location = "Hall 2", change = "for_good", repeats_until = "2027-03-03" }, HALL .. " " .. q("Football") .. ", every Thu 18:00: from Thu 25 Feb Hall 2 instead of Gym.", "Both, from then on",
    "Football", "2027-02-18", "2027-03-10", "02-18 18:00 Gym, 02-23 17:00 Hall 2, 02-25 18:00 Hall 2, 03-02 17:00 Hall 2, 03-04 18:00 Gym, 03-09 17:00 Gym")
  for _, how in ipairs({ { ends_on = "2027-03-03" }, { repeats_until = "2027-03-03" }, { repeats_until = "2027-03-03", repeats = "weekly" } }) do
    how.date, how.location, how.change = "2027-02-22", "Hall 2", "once"
    told("however it is said", twice_a_week, how, HALL .. " " .. q("Football") .. ", every Thu 18:00: from Thu 25 Feb Hall 2 instead of Gym.", "Both, from then on", "Football", "2027-02-25", "2027-03-05", "02-25 18:00 Hall 2, 03-02 17:00 Hall 2, 03-04 18:00 Gym")
  end
  told("another hall on Tuesdays", twice_a_week, { date = "2027-02-23", weekday = "tuesday", location = "Hall 2", change = "for_good" }, HALL, "From then on", "Football", "2027-02-18", "2027-03-03", "02-18 18:00 Gym, 02-23 17:00 Hall 2, 02-25 18:00 Gym, 03-02 17:00 Hall 2")
  told("and Thursdays are not forgotten", twice_a_week, { date = "2027-02-23", weekday = "tuesday", location = "Hall 2", change = "for_good" }, q("Football") .. ", every Thu 18:00, stays as it is.", nil, "Football")
  -- Thursdays end on their own in March, and a letter about both does not make that later.
  local function one_ends()
    twice_a_week()
    W.find("group", 102).meta.repeats_until = "2027-03-05"
  end
  told("a hall for longer than one of them goes", one_ends, { date = "2027-03-01", location = "Hall 2", change = "for_good", repeats_until = "2027-03-17" }, q("Football") .. ", every Tue 17:00: from Tue 2 Mar Hall 2 instead of Gym. " .. q("Football")
    .. ", every Thu 18:00: from Thu 4 Mar Hall 2 instead of Gym.", "Both, from then on", "Football", "2027-02-25", "2027-03-24", "02-25 18:00 Gym, 03-02 17:00 Hall 2, 03-04 18:00 Hall 2, 03-09 17:00 Hall 2, 03-16 17:00 Hall 2, 03-23 17:00 Gym")

  for _, how in ipairs({ { ends_on = "2027-02-19", change = "for_good" }, { repeats_until = "2027-02-19", change = "for_good" }, { cancelled = true, date = "2027-02-20", change = "for_good" } }) do
    told("both end", twice_a_week, how, "Football ends on 19 February. Which one is it?", "Both", "Football", "2027-02-15", "2027-03-05", "02-16 17:00 Gym, 02-18 18:00 Gym", "Football: until Fri 19 Feb. Football: until Fri 19 Feb.")
  end
  told("the one ends that has no end", one_ends, { repeats_until = "2027-03-31", change = "for_good" }, "Football ends on 31 March. Which one is it?", q("Football") .. ", every Tue 17:00", "Football", "2027-03-02", "2027-04-20",
    "03-02 17:00 Gym, 03-04 18:00 Gym, 03-09 17:00 Gym, 03-16 17:00 Gym, 03-23 17:00 Gym, 03-30 17:00 Gym")
  told("they end then already", function()
    one_ends()
    W.find("group", 101).meta.repeats_until = "2027-03-05"
  end, { repeats_until = "2027-03-07", change = "for_good" }, "In the hub already: " .. q("Football") .. " ends on 7 March.", nil, "Football")
  -- "We stay in the gym until the 19th" is no end of it.
  told("it is there already", twice_a_week, { date = "2027-02-01", location = "Gym", change = "for_good", repeats_until = "2027-02-19" }, "Football is like that already. Does it end on 19 February?", nil, "Football")
  told("and with one of them", function() event(101, "Football", "2026-10-06", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO }) end, { date = "2027-02-02", location = "Gym", change = "for_good", repeats_until = "2027-02-19" },
    q("Football") .. " is like that already. Does it end on 19 February?", nil, "Football")

  local function camp() event(101, "Football camp", "2027-02-01", { ends_on = "2027-02-05", time = "09:00", location = "Gym", owner = THEO }) end
  told("a camp that begins a day earlier", camp, { date = "2027-01-31", ends_on = "2027-02-05" }, "Moves " .. q("Football camp") .. ", 1 February to 5 February, to 31 January to 5 February.", "Move it", "Football camp", "2027-01-25", "2027-02-10",
    "01-31 09:00 Gym, 02-01 - Gym, 02-02 - Gym, 02-03 - Gym, 02-04 - Gym, 02-05 - Gym")
  local id = told("one that has changed, and may be this one", camp, { date = "2027-01-31", ends_on = "2027-02-05", change = "once" }, "Does this take the place of " .. q("Football camp") .. ", Mon 1 Feb 09:00, Theo?", nil, "Football camp")
  press(id, 1, "old", "Move it")
  eq(select(2, save(id)), 200, "")
  eq(find("Football camp").meta.date .. " " .. find("Football camp").meta.ends_on, "2027-01-31 2027-02-05", "goes until the same day")
  told("a camp in another week", camp, { date = "2027-02-08", ends_on = "2027-02-12", old_date = "2027-02-01", change = "once" }, "Moves " .. q("Football camp") .. ", 1 February to 5 February, to 8 February to 12 February.", "Move it", "Football camp", "2027-01-25", "2027-02-20",
    "02-08 09:00 Gym, 02-09 - Gym, 02-10 - Gym, 02-11 - Gym, 02-12 - Gym")
  told("one day of a camp has a time of its own", camp, { date = "2027-02-03", time = "13:00", location = "Pool", details = "Bring a towel." }, "In the hub already: " .. q("Football camp") .. ", Theo. New: 3 February 13:00, Pool, more about it.", "Add to it", "Football camp", "2027-02-02", "2027-02-05",
    "02-02 - Gym, 02-03 - Gym, 02-04 - Gym")
end

do -- A series and what changes in it, in one letter: the second is about the first, which is not in the hub yet.
  local function choir(more)
    local out = { title = "Choir", about = { "Theo" } }
    for k, v in pairs(more) do out[k] = v end
    return out
  end
  local WEEKLY = { date = "2027-01-05", repeats = "weekly", time = "17:00", location = "Hall 1" }
  local function days(from, to) local out = {} for _, row in ipairs(lib.rows) do if row.categoryId == category("event") then
    for i = 0, FH.dates.diff(from, to) do
      local day, m = FH.dates.add(from, i), row.meta
      if day >= m.date and FH.dates.next_round(m.date, m.repeats, day, m.skips, m.repeats_until) == day then out[#out + 1] = day:sub(6) .. " " .. tostring(m.time) .. " " .. tostring(m.location) end
    end
  end end table.sort(out) return table.concat(out, ", ") end
  local function both(what, more, says, now, from, to, begins_as)
    for _, first in ipairs({ true, false }) do
      reset()
      WEEKLY.change = begins_as
      local entries = first and { choir(WEEKLY), choir(more) } or { choir(more), choir(WEEKLY) }
      there_and_back(what .. (first and "" or ", the other way round"), entries, nil, function(_, id)
        eq(days(from, to), now, what .. ": is in the calendar")
        eq(#saved(id), 2, what .. ": both are saved")
      end)
      local id = letter(entries)
      local texts = {}
      for i, note in ipairs(view_of(id).entries[first and 2 or 1].notices) do texts[i] = note.text end
      eq(table.concat(texts, " / "), says, what .. ": is said")
    end
    WEEKLY.change = nil
  end
  both("another hour from February on", { date = "2027-02-02", repeats = "weekly", time = "18:00", change = "for_good" }, q("Choir") .. ", every Tue 17:00: from Tue 2 Feb every Tue 18:00.",
    "01-26 17:00 Hall 1, 02-02 18:00 Hall 1, 02-09 18:00 Hall 1", "2027-01-26", "2027-02-10")
  both("another hall for one of them", { date = "2027-01-19", location = "Hall 2", change = "once" }, "In this letter, every Tue. New, only on Tue 19 Jan: Hall 2 instead of Hall 1.",
    "01-12 17:00 Hall 1, 01-19 17:00 Hall 2, 01-26 17:00 Hall 1", "2027-01-12", "2027-01-26")
  both("none for two weeks", { date = "2027-02-01", ends_on = "2027-02-12", cancelled = true }, "Called off: " .. q("Choir") .. ", Tue 2 Feb and Tue 9 Feb.", "01-26 17:00 Hall 1, 02-16 17:00 Hall 1", "2027-01-26", "2027-02-16")
  both("the last one", { date = "2027-02-09", cancelled = true, change = "for_good" }, q("Choir") .. " ends on 8 February.", "01-26 17:00 Hall 1, 02-02 17:00 Hall 1", "2027-01-26", "2027-02-16")
  both("one on another day", { date = "2027-01-21", old_date = "2027-01-19", time = "16:00", change = "once" }, "Moves " .. q("Choir") .. ", Tue 19 Jan, to Thu 21 Jan, 16:00.", "01-12 17:00 Hall 1, 01-21 16:00 Hall 1, 01-26 17:00 Hall 1", "2027-01-12", "2027-01-26")

  -- Two weekdays are two trainings, and the week off is about both.
  reset()
  there_and_back("twice a week, and a week without", { choir(WEEKLY), choir({ date = "2027-01-07", repeats = "weekly", time = "18:00", location = "Hall 2" }), choir({ date = "2027-02-01", ends_on = "2027-02-05", cancelled = true }) }, nil, function()
    eq(days("2027-01-26", "2027-02-11"), "01-26 17:00 Hall 1, 01-28 18:00 Hall 2, 02-09 17:00 Hall 1, 02-11 18:00 Hall 2", "")
  end)

  -- Each is said to be a change, and the hub knows of neither: the first one begins it.
  both("a course that is new to the hub", { date = "2027-02-02", repeats = "weekly", time = "18:00", change = "for_good" }, q("Choir") .. ", every Tue 17:00: from Tue 2 Feb every Tue 18:00.",
    "01-26 17:00 Hall 1, 02-02 18:00 Hall 1, 02-09 18:00 Hall 1", "2027-01-26", "2027-02-10", "for_good")

  -- Without the series there is nothing to change.
  local id = letter({ choir(WEEKLY), choir({ date = "2027-02-02", repeats = "weekly", time = "18:00", change = "for_good" }) })
  change(id, { { n = 1, on = false } })
  eq(view_of(id).entries[2].does.what, "new", "the series is left out")
  eq(select(2, save(id)), 200, "")
  eq(view_of(id).entries[1].does.what, "new", "and stays an entry of its own when the other is saved")

  -- Either of them is taken back by itself.
  reset()
  local before = dump()
  id = letter({ choir(WEEKLY), choir({ date = "2027-02-02", repeats = "weekly", time = "18:00", change = "for_good" }) })
  save(id)
  local out = undo(id, { only = 1 })
  eq(out.error, q("Choir") .. " was changed since then, so it stays.", "the series, which was changed")
  eq(undo(id, { only = 2 }).message, "Undone.", "the change goes first")
  eq(days("2027-02-02", "2027-02-02"), "02-02 17:00 Hall 1", "")
  eq(save(id, { only = 2, photos = {} }).message:find("^Choir: now at 18:00") ~= nil, true, "and is saved again by itself, for what is in the hub now")
  undo(id, { only = 2 })
  eq(undo(id, { only = 1 }).message, "Undone.", "")
  eq(dump(), before, "nothing is left")
end

do -- The letter says "Football training", and the hub has "Football" twice a week.
  local ON = { "Tue 16 Feb", "Thu 18 Feb", "Tue 23 Feb", "Thu 25 Feb" }
  local function twice(more)
    reset()
    event(101, "Football", "2026-10-06", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
    event(102, "Football", "2026-10-08", { repeats = "weekly", time = "18:00", location = "Gym", owner = THEO })
    local before, entry = dump(), { title = "Football training", about = { "Theo" } }
    for k, v in pairs(more) do entry[k] = v end
    return letter({ entry }), before
  end
  local function skips() return tostring(find("Football") and W.find("group", 101).meta.skips) .. " " .. tostring(W.find("group", 102).meta.skips) end
  local function labels(note) local out = {} for i, c in ipairs(note.choices) do out[i] = c.label end return table.concat(out, " | ") end

  local id, before = twice({ date = "2027-02-15", ends_on = "2027-02-26", cancelled = true })
  local note = view_of(id).entries[1].notices[1]
  eq(note.text, "Is it " .. q("Football") .. ", " .. ON[1] .. ", " .. ON[2] .. ", " .. ON[3] .. " and " .. ON[4] .. ", that is called off?", "all of it is asked about")
  eq(labels(note), "Take them off | No | Leave it out", "")
  press(id, 1, "old", "Take them off")
  eq(select(2, save(id)), 200, "")
  eq(skips(), "2027-02-16, 2027-02-23 2027-02-18, 2027-02-25", "and all of it is off")
  undo(id)
  eq(dump(), before, "")

  -- Two that may be meant: each with its days, and she says which.
  id = twice({ title = "Training", date = "2027-02-15", ends_on = "2027-02-26", cancelled = true })
  event(103, "Swim training", "2026-10-09", { repeats = "weekly", time = "15:00", owner = THEO })
  event(104, "Band training", "2026-10-05", { repeats = "weekly", time = "15:00", owner = THEO })
  note = view_of(id).entries[1].notices[1]
  eq(note.text, "In that time the hub has " .. q("Band training") .. " and " .. q("Swim training") .. ". Is it one of them?", "")
  eq(labels(note), q("Band training") .. ", Mon 15 Feb and Mon 22 Feb | " .. q("Swim training") .. ", Fri 19 Feb and Fri 26 Feb | Neither | Leave it out", "")

  -- With an hour it is about those.
  for _, title in ipairs({ "Football", "Football training" }) do
    id = twice({ title = title, date = "2027-02-15", ends_on = "2027-02-26", time = "17:00", cancelled = true })
    note = view_of(id).entries[1].notices[1]
    local has = note.text:find(ON[1] .. " and " .. ON[3], 1, true) and not note.text:find("Thu", 1, true)
    truthy(has, title .. " at 17:00: " .. note.text)
    if title ~= "Football" then press(id, 1, "old", "Take them off") end
    eq(select(2, save(id)), 200, "")
    eq(skips(), "2027-02-16, 2027-02-23 nil", "the other weekday stays")
  end

  -- What goes on in another hall, and what ends, may be both.
  id, before = twice({ date = "2027-02-22", location = "Hall 2", change = "for_good" })
  note = view_of(id).entries[1].notices[1]
  eq(note.text, "From Mon 22 Feb on: Hall 2. Which one changes?", "")
  eq(labels(note), "Both | " .. q("Football") .. ", every Tue 17:00 | " .. q("Football") .. ", every Thu 18:00 | As well | Leave it out", "")
  press(id, 1, "series", "Both")
  eq(select(2, save(id)), 200, "")
  local halls = {}
  for _, row in ipairs(lib.rows) do if row.name == "Football" then halls[#halls + 1] = row.meta.date .. " " .. row.meta.location .. " " .. tostring(row.meta.repeats_until) end end
  table.sort(halls)
  eq(table.concat(halls, ", "), "2026-10-06 Gym 2027-02-22, 2026-10-08 Gym 2027-02-24, 2027-02-23 Hall 2 nil, 2027-02-25 Hall 2 nil", "each from its own next day on")
  undo(id)
  eq(dump(), before, "")
  id = twice({ date = "2027-03-19", cancelled = true, change = "for_good" })
  note = view_of(id).entries[1].notices[1]
  eq(labels(note), "Both | " .. q("Football") .. ", every Tue 17:00 | " .. q("Football") .. ", every Thu 18:00 | Leave it | Leave it out", note.text)
  press(id, 1, "series", "Both")
  eq(select(2, save(id)), 200, "")
  eq(W.find("group", 101).meta.repeats_until .. " " .. W.find("group", 102).meta.repeats_until, "2027-03-18 2027-03-18", "both end")

  -- A round that moves to a day that has one of its own: both are said, and the one it was on goes.
  id, before = twice({ title = "Football", date = "2027-02-18", old_date = "2027-02-16", time = "17:00", change = "once" })
  eq(view_of(id).entries[1].notices[1].text, "Moves " .. q("Football") .. ", Tue 16 Feb, to Thu 18 Feb.", "from Tuesday to Thursday")
  eq(select(2, save(id)), 200, "")
  eq(skips(), "2027-02-16 nil", "Thursday's own stays")
  undo(id)
  eq(dump(), before, "")
  id, before = twice({ title = "Football", date = "2027-02-23", old_date = "2027-02-16", change = "once" })
  eq(view_of(id).entries[1].notices[1].text, q("Football") .. " is on Tue 23 Feb anyway, at 17:00. What about Tue 16 Feb?", "to the next Tuesday")
  eq(select(2, save(id)), 200, "")
  eq(skips(), "2027-02-16 nil", "")
  undo(id)
  eq(dump(), before, "")
end

do -- "Choir is in the gym until 15 February, and not on the 8th", which the hub knows but for the 8th.
  local function choir(more)
    local out = { title = "Choir", about = { "Theo" }, date = "2027-02-01", location = "Gym", repeats = "weekly", change = "for_good", repeats_until = "2027-02-15" }
    for k, v in pairs(more) do out[k] = v or nil end
    return out
  end
  local OFF = { title = "Choir", about = { "Theo" }, date = "2027-02-08", cancelled = true }
  local function hub(until_day)
    reset()
    event(101, "Choir", "2027-01-04", { repeats = "weekly", repeats_until = until_day, time = "16:00", location = "Gym", owner = THEO })
    return dump()
  end
  local function now() local m = W.find("group", 101).meta return tostring(m.repeats_until) .. ", not on " .. tostring(m.skips) end
  local function texts(id) local out = {} for i, note in ipairs(view_of(id).entries[1].notices) do out[i] = note.text end return table.concat(out, " / ") end

  local before = hub("2027-02-15")
  for _, entries in ipairs({ { choir({}), OFF }, { choir({ not_on = { "2027-02-08" } }) } }) do
    local id = letter(entries)
    eq(texts(id), "In the hub already: " .. q("Choir") .. " ends on 15 February. / New: not on 8 February.", "the day off is said")
    eq(save(id).message, "Choir: not on Mon 8 Feb.", "")
    eq(now(), "2027-02-15, not on 2027-02-08", "and is off")
    undo(id)
    eq(dump(), before, "")
  end
  before = hub()
  for _, case in ipairs({ { "End it then", "2027-02-15" }, { "Leave it", "nil" } }) do
    local id = letter({ choir({}), OFF })
    eq(texts(id), q("Choir") .. " is like that already, but not on 8 February. Does it end on 15 February?", "")
    press(id, 1, "series", case[1])
    eq(select(2, save(id)), 200, "")
    eq(now(), case[2] .. ", not on 2027-02-08", case[1] .. ": it is off either way")
    undo(id)
    eq(dump(), before, "")
  end
  -- What else the letter says about its end stands with it.
  local last = letter({ choir({ repeats_until = "2027-02-15", repeats = false, date = false, location = false, details = "Parents may watch the last one.", bring = { "a cake" } }) })
  eq(texts(last), q("Choir") .. " ends on 15 February.", "")
  eq(save(last).message:find("until Mon 15 Feb", 1, true) ~= nil, true, "")
  local text = W.find("group", 101).description
  truthy(text:find("Parents may watch the last one.", 1, true) and text:find("a cake", 1, true), "stands with it: " .. text)
  undo(last)
  eq(dump(), before, "")
  -- In another place once, and the day off is another one.
  local id = letter({ choir({ location = "Pool", repeats_until = false }), OFF })
  press(id, 1, "series", "Only this time")
  eq(select(2, save(id)), 200, "")
  eq(now(), "nil, not on 2027-02-01, 2027-02-08", "only this time")
  undo(id)
  eq(dump(), before, "")
  -- And of a series that the letter itself begins.
  reset()
  before = dump()
  id = letter({ choir({ date = "2027-01-04", time = "16:00", change = false, repeats_until = false }), choir({}), OFF })
  press(id, 2, "series", "End it then")
  eq(select(2, save(id)), 200, "")
  eq(find("Choir").meta.repeats_until .. ", not on " .. find("Choir").meta.skips, "2027-02-15, not on 2027-02-08", "")
  undo(id)
  eq(dump(), before, "")
end

do -- Moved to a day where it is already.
  local function dentist() event(103, "Dentist", "2027-02-16", { time = "09:00", owner = THEO }) end
  local function moved(more)
    local out = { title = "Dentist", about = { "Theo" }, date = "2027-02-23", old_date = "2027-02-16", change = "once" }
    for k, v in pairs(more) do out[k] = v end
    local id = letter({ out })
    return id, view_of(id).entries[1]
  end
  local function chosen(one) for _, c in ipairs(one.notices[1].choices) do if c.chosen then return c.label end end return nil end

  -- Jonas has written the new one down and left the old one.
  reset()
  dentist()
  event(104, "Dentist", "2027-02-23", { time = "11:00", owner = THEO })
  local before = dump()
  for _, time in ipairs({ false, "11:00" }) do
    local id, one = moved({ time = time or nil })
    eq(one.notices[1].text, q("Dentist") .. " is on Tue 23 Feb already, at 11:00. What about Tue 16 Feb?", "")
    eq(chosen(one), "Take it off", "")
    eq(select(2, save(id)), 200, "")
    eq(W.find("group", 103), nil, "the old one goes")
    truthy(W.find("group", 104), "and the new one stays")
    undo(id)
    eq(dump(), before, "")
  end
  -- At another hour it is one more.
  local _, one = moved({ time = "15:00" })
  eq(one.notices[1].text, "Moves " .. q("Dentist") .. ", Tue 16 Feb, to Tue 23 Feb, 15:00.", "")
  -- He has moved it himself: nothing is left to do.
  reset()
  event(103, "Dentist", "2027-02-23", { time = "09:00", owner = THEO })
  _, one = moved({})
  eq(one.does.what .. " " .. tostring(one.ticked), "nothing false", "")

  -- Tuesday's is on Thursday, where there is one anyway: it may be both.
  reset()
  event(101, "Football", "2026-10-06", { repeats = "weekly", time = "17:00", owner = THEO })
  event(102, "Football", "2026-10-08", { repeats = "weekly", time = "18:00", owner = THEO })
  local id
  id, one = moved({ title = "Football", date = "2027-02-18" })
  eq(one.notices[1].text, q("Football") .. " is on Thu 18 Feb anyway, at 18:00. What about Tue 16 Feb?", "")
  eq(chosen(one), nil, "is asked")
  eq(one.open, "old", "")
  press(id, 1, "old", "Move it there too")
  eq(select(2, save(id)), 200, "")
  eq(W.find("group", 101).meta.skips .. " " .. tostring(W.find("group", 102).meta.skips), "2027-02-16 nil", "")
  eq(find("Football").meta.date .. " " .. find("Football").meta.time, "2027-02-18 17:00", "at its own hour")
end

do -- The name of a series stands in a link when it is divided, and signs are taken out of it for that.
  local EVIL = "Choir &\\#91;property path=x default=\"&\\#60;img src=x onerror=alert(1)&\\#62;\" raw=true&\\#93;"
  for _, kind in ipairs({ "event", "todo" }) do
    reset()
    local id = letter({ { kind = kind, title = EVIL, date = "2027-01-05", repeats = "weekly", time = "17:00", about = { "Theo" } } })
    eq(select(2, save(id)), 200, "")
    id = letter({ { kind = kind, title = EVIL, date = "2027-02-02", repeats = "weekly", time = "18:00", change = "for_good", about = { "Theo" } } })
    eq(select(2, save(id)), 200, "")
    local seen = 0
    for _, row in ipairs(lib.rows) do
      local text = tostring(row.description or "")
      if text:find("From then on", 1, true) then seen = seen + 1 end
      falsy(text:find("&\\?#") or text:find("&%a+;"), kind .. ": no entity in " .. text)
    end
    eq(seen, 1, kind .. " was divided")
  end
  -- Also one that was typed.
  reset()
  event(101, "Choir &\\#91;x&\\#93; [y] <b>", "2026-10-06", { repeats = "weekly", time = "17:00", owner = THEO })
  local out, status = post({ op = "move", id = 101, rule = "event_date", only = "2027-02-02", span = "every", date = "2027-02-02", time = "18:00" })
  eq(status, 200, tostring(out.error))
  local text
  for _, row in ipairs(lib.rows) do text = tostring(row.description or ""):match("From then on: (.*)$") or text end
  eq(text, "[Choir & #91;x& #93; (y) \226\128\185b\226\128\186](/group?id=101).", "a name of the hub's own")
end

do -- A shift on another day now: only that one goes, and the new one has its hours.
  reset()
  early(101, "2027-01-04", "2027-01-08")
  there_and_back("a shift that is moved", { { title = "Early shift", shift = "early", date = "2027-01-09", old_date = "2027-01-06", change = "once", about = { "Jonas" } } }, nil, function()
    eq(days_of("Early shift"), "01-04-01-05, 01-07-01-08, 01-09", "one day of five")
    for _, row in ipairs(lib.rows) do if row.name == "Early shift" then eq(row.meta.time .. row.meta.time_to, "06:0014:00", "with its hours") end end
  end)
  local id = letter({ { title = "Early shift", shift = "early", date = "2027-01-10", old_date = "2027-01-09", change = "once", about = { "Jonas" } } })
  eq(view_of(id).entries[1].notices[1].text, "Moved from Sat 9 Jan; the hub has no such shift on that day.", "one that the hub does not have is said")
end

do -- "New training times", several weekdays in one letter, and what else goes with what is there.
  local function football(more)
    local out = { title = "Football", about = { "Theo" } }
    for k, v in pairs(more) do out[k] = v or nil end
    return out
  end
  local function days(from, to) local out = {} for _, row in ipairs(lib.rows) do if row.categoryId == category("event") then
    for i = 0, FH.dates.diff(from, to) do
      local day, m = FH.dates.add(from, i), row.meta
      if m.repeats and day >= m.date and FH.dates.next_round(m.date, m.repeats, day, m.skips, m.repeats_until) == day or not m.repeats and m.date == day then out[#out + 1] = day:sub(6) .. " " .. tostring(m.time) .. (m.location and " " .. m.location or "") end
    end
  end end table.sort(out) return table.concat(out, ", ") end
  local function texts(id, n) local out = {} for i, note in ipairs(view_of(id).entries[n or 1].notices) do out[i] = note.text end return table.concat(out, " / ") end
  local function labels(id, n, key)
    for _, note in ipairs(view_of(id).entries[n].notices) do if note.key == key then local out = {} for i, c in ipairs(note.choices) do out[i] = c.label .. (c.chosen and "*" or "") end return table.concat(out, " | ") end end
    return nil
  end
  -- Saves an entry list, says what is there then, and takes it back.
  local function then_there(what, entries, from, to, want, before_save)
    local before = dump()
    local id = letter(entries)
    if before_save then before_save(id) end
    local out, status = save(id)
    eq(status, 200, what .. ": " .. tostring(out.error))
    eq(days(from, to), want, what)
    undo(id)
    eq(dump(), before, what .. ": and back")
    return id
  end
  local function tuesday(more) return event(101, "Football", "2026-10-06", more) end

  -- Tuesday and Thursday, each called a change or not, and the hub knows Tuesday, Thursday, both or none: both are there.
  local TWO = "01-12 16:30, 01-14 18:00, 01-19 16:30, 01-21 18:00"
  for marks = 0, 3 do
    for known = 0, 3 do
      for order = 1, 2 do
        reset()
        if known % 2 == 1 then event(101, "Football", "2026-10-06", { repeats = "weekly", time = "16:30", owner = THEO }) end
        if known >= 2 then event(102, "Football", "2026-10-08", { repeats = "weekly", time = "18:00", owner = THEO }) end
        local tue = football({ date = "2027-01-12", weekday = "tuesday", repeats = "weekly", time = "16:30", change = marks % 2 == 1 and "for_good" })
        local thu = football({ date = "2027-01-14", weekday = "thursday", repeats = "weekly", time = "18:00", change = marks >= 2 and "for_good" })
        local id = letter(order == 1 and { tue, thu } or { thu, tue })
        local what = "marks " .. marks .. ", known " .. known .. ", order " .. order
        falsy(view_of(id).open, what .. ": nothing to ask")
        if known < 3 then eq(select(2, save(id)), 200, what) end
        eq(days("2027-01-10", "2027-01-22"), TWO, what)
      end
    end
  end
  -- Another hour on Tuesdays, and Thursday is new.
  reset()
  tuesday({ repeats = "weekly", time = "17:00", owner = THEO })
  local TUE, THU = football({ date = "2027-01-12", weekday = "tuesday", repeats = "weekly", time = "16:30", change = "for_good" }), football({ date = "2027-01-14", weekday = "thursday", repeats = "weekly", time = "18:00", change = "for_good" })
  then_there("new times", copies(TUE, THU), "2027-01-10", "2027-01-22", TWO)
  -- (Also where the letter leaves out that Thursday is every week.)
  local short = copies(TUE, THU)
  short[2].repeats = nil
  then_there("new times, said shortly", short, "2027-01-10", "2027-01-22", TWO)
  -- Both have other hours: each entry is about its own weekday.
  event(102, "Football", "2026-10-08", { repeats = "weekly", time = "17:00", owner = THEO })
  then_there("both at another hour", copies(TUE, THU), "2027-01-10", "2027-01-22", TWO)
  then_there("only Thursday's", copies(THU), "2027-01-10", "2027-01-22", "01-12 17:00, 01-14 18:00, 01-19 17:00, 01-21 18:00")
  -- What is there and not in the letter may be what goes: she says so.
  reset()
  event(103, "Football", "2026-10-09", { repeats = "weekly", time = "17:00", owner = THEO })
  local id = letter(copies(TUE, THU))
  for n = 1, 2 do eq(labels(id, n, "series"), "From then on | Only this time | As well | Leave it out", "Friday's is not taken for one of them") end
  -- "Tuesdays, and from February on Thursdays": instead, or as well?
  reset()
  local LATER = football({ date = "2027-02-04", weekday = "thursday", repeats = "weekly", time = "18:00", change = "for_good" })
  id = letter(copies(football({ date = "2027-01-12", weekday = "tuesday", repeats = "weekly", time = "16:30" }), LATER))
  eq(texts(id, 2), q("Football") .. ", every Tue 16:30: from Thu 4 Feb every Thu 18:00.", "")
  eq(labels(id, 2, "series"), "From then on | Only this time | As well | Leave it out", "that is for her to say")
  press(id, 2, "series", "From then on")
  eq(select(2, save(id)), 200, "")
  eq(days("2027-01-25", "2027-02-12"), "01-26 16:30, 02-04 18:00, 02-11 18:00", "instead")

  -- In another hall for three weeks, and one is every week and the other every two: each keeps its own.
  reset()
  event(101, "Football", "2026-10-05", { repeats = "biweekly", time = "17:00", location = "Gym", owner = THEO })
  event(102, "Football", "2026-10-07", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
  local HALL = football({ date = "2027-02-08", ends_on = "2027-02-26", location = "Hall 2", change = "once" })
  then_there("two rhythms", copies(HALL), "2027-02-01", "2027-03-08",
    "02-03 17:00 Gym, 02-08 17:00 Hall 2, 02-10 17:00 Hall 2, 02-17 17:00 Hall 2, 02-22 17:00 Hall 2, 02-24 17:00 Hall 2, 03-03 17:00 Gym, 03-08 17:00 Gym")
  HALL.title = "Football training"
  then_there("two rhythms, by another name", copies(HALL), "2027-02-01", "2027-03-03",
    "02-03 17:00 Gym, 02-08 17:00 Gym, 02-10 17:00 Hall 2, 02-17 17:00 Hall 2, 02-22 17:00 Gym, 02-24 17:00 Hall 2, 03-03 17:00 Gym", function(one) press(one, 1, "series", q("Football") .. ", every Wed 17:00") end)

  -- Thursday's goes to Fridays, and two weeks are off, in whatever order.
  reset()
  tuesday({ repeats = "weekly", time = "17:00", owner = THEO })
  event(102, "Football", "2026-10-08", { repeats = "weekly", time = "17:00", owner = THEO })
  local FRIDAYS, OFF = football({ date = "2027-01-29", old_date = "2027-01-28", weekday = "friday", repeats = "weekly", time = "17:00", change = "for_good" }), football({ date = "2027-02-08", ends_on = "2027-02-19", cancelled = true })
  for _, entries in ipairs({ copies(FRIDAYS, OFF), copies(OFF, FRIDAYS) }) do
    then_there("another weekday and two weeks off", entries, "2027-01-25", "2027-02-26", "01-26 17:00, 01-29 17:00, 02-02 17:00, 02-05 17:00, 02-23 17:00, 02-26 17:00")
  end
  -- And what is off is also what the letter begins further down.
  reset()
  tuesday({ repeats = "weekly", time = "17:00", owner = THEO })
  then_there("off before it begins", { football({ date = "2027-02-01", ends_on = "2027-02-12", cancelled = true }), football({ date = "2027-01-07", weekday = "thursday", repeats = "weekly", time = "17:00" }) }, "2027-01-25", "2027-02-18",
    "01-26 17:00, 01-28 17:00, 02-16 17:00, 02-18 17:00", function(one) press(one, 2, "series", "As well") end)

  -- The letter says Tuesday, and 6 January is a Wednesday. What changes in it goes by what she has answered.
  reset()
  local BEGIN = football({ date = "2027-01-06", weekday = "tuesday", repeats = "weekly", time = "17:00", location = "Hall 1" })
  then_there("the day that she has chosen", copies(BEGIN, football({ date = "2027-02-01", location = "Hall 2", change = "for_good" })), "2027-01-26", "2027-02-10", "01-26 17:00 Hall 1, 02-02 17:00 Hall 2, 02-09 17:00 Hall 2",
    function(one) press(one, 1, "weekday", "Tue 5 Jan") end)
  then_there("and a week off", copies(BEGIN, football({ date = "2027-02-01", ends_on = "2027-02-05", cancelled = true })), "2027-01-26", "2027-02-10", "01-26 17:00 Hall 1, 02-09 17:00 Hall 1",
    function(one) press(one, 1, "weekday", "Tue 5 Jan") end)

  -- Moved to a day where it is already: what else the letter says goes with that one.
  reset()
  event(103, "Dentist", "2027-02-16", { time = "09:00", owner = THEO })
  event(104, "Dentist", "2027-02-23", { time = "11:00", owner = THEO })
  local before = dump()
  local MOVED = { title = "Dentist", about = { "Theo" }, date = "2027-02-23", old_date = "2027-02-16", change = "once", time = "11:00", location = "Example Street 9", bring = { "insurance card" }, details = "Second floor, ring twice." }
  for _, case in ipairs({ { "Take it off", 1 }, { "Leave it", 2 } }) do
    id = letter(copies(MOVED))
    eq(texts(id):match("^[^/]*%?"), q("Dentist") .. " is on Tue 23 Feb already, at 11:00. New: Example Street 9, what to bring, more about it. What about Tue 16 Feb?", "")
    press(id, 1, "old", case[1])
    eq(select(2, save(id)), 200, "")
    local row = W.find("group", 104)
    eq(row.meta.location, "Example Street 9", case[1])
    truthy(row.description:find("ring twice", 1, true) and row.description:find("insurance card", 1, true), case[1] .. ": " .. tostring(row.description))
    local dentists = 0
    for _, one in ipairs(lib.rows) do if one.name == "Dentist" then dentists = dentists + 1 end end
    eq(dentists, case[2], case[1] .. ": the old one")
    undo(id)
    eq(dump(), before, "")
  end

  -- "From Thursday 28 January", which is off anyway: that is Thursday's from the next one on, and never Friday's.
  reset()
  tuesday({ repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
  event(102, "Football", "2026-10-08", { repeats = "weekly", time = "17:00", location = "Gym", skips = "2027-01-28", owner = THEO })
  event(103, "Football", "2026-10-09", { repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
  then_there("a Thursday that is off", { football({ date = "2027-01-28", weekday = "thursday", location = "Hall 2", change = "for_good" }) }, "2027-01-26", "2027-02-05",
    "01-26 17:00 Gym, 01-29 17:00 Gym, 02-02 17:00 Gym, 02-04 17:00 Hall 2, 02-05 17:00 Gym")
  then_there("the same, said by its time", { football({ date = "2027-01-28", repeats = "weekly", time = "17:00", location = "Hall 2", change = "for_good" }) }, "2027-01-26", "2027-02-05",
    "01-26 17:00 Gym, 01-29 17:00 Gym, 02-02 17:00 Gym, 02-04 17:00 Hall 2, 02-05 17:00 Gym")
  -- By a name that is only similar she is asked about Thursday's, and in a time in which Friday's is not at all nobody asks for it.
  id = letter({ { title = "Football training", about = { "Theo" }, date = "2027-02-04", weekday = "thursday", location = "Hall 2", change = "for_good" } })
  eq(texts(id), q("Football") .. ", every Thu 17:00: from Thu 4 Feb Hall 2 instead of Gym.", "Thursday's")
  eq(labels(id, 1, "series"), "From then on | Only this time | As well | Leave it out", "and it is a question")
  id = letter({ { title = "Football training", about = { "Theo" }, date = "2027-02-02", ends_on = "2027-02-11", location = "Hall 2", change = "once" } })
  eq(labels(id, 1, "series"), "All of them | " .. q("Football") .. ", every Tue 17:00 | " .. q("Football") .. ", every Thu 17:00 | " .. q("Football") .. ", every Fri 17:00 | As well | Leave it out", "")
  W.find("group", 103).meta.skips = "2027-02-05"
  id = letter({ { title = "Football training", about = { "Theo" }, date = "2027-02-02", ends_on = "2027-02-11", location = "Hall 2", change = "once" } })
  eq(labels(id, 1, "series"), "Both | " .. q("Football") .. ", every Tue 17:00 | " .. q("Football") .. ", every Thu 17:00 | As well | Leave it out", "")
  -- "In hall 2 from Thursday on, and not on that day": only this time is no contradiction to be refused.
  reset()
  tuesday({ repeats = "weekly", time = "17:00", location = "Gym", owner = THEO })
  id = letter({ football({ date = "2027-01-12", repeats = "weekly", location = "Hall 2", change = "for_good", not_on = { "2027-01-12", "2027-01-19" } }) })
  press(id, 1, "series", "Only this time")
  eq(select(2, save(id)), 200, "")
  eq(days("2027-01-10", "2027-01-27"), "01-12 17:00 Hall 2, 01-26 17:00 Gym", "")

  -- For Lena, and Theo is there with her.
  reset()
  tuesday({ repeats = "weekly", time = "17:00", owner = THEO, with = "Lena" })
  id = letter({ { title = "Football", about = { "Lena" }, date = "2027-01-12", cancelled = true } })
  eq(texts(id), "Called off: " .. q("Football") .. ", Tue 12 Jan. / That takes it off for Theo as well.", "it is off for both")
  id = letter({ { title = "Football", about = { "Lena" }, date = "2027-01-12", weekday = "tuesday", repeats = "weekly", time = "18:00", change = "for_good" } })
  truthy(texts(id):find("That changes it for Theo as well.", 1, true), texts(id))
  id = letter({ { title = "Football", about = { "Lena", "Theo" }, date = "2027-01-12", cancelled = true } })
  falsy(texts(id):find("as well", 1, true), "nobody else")
  -- Begun for both in the same letter, and changed for one.
  reset()
  id = letter({ { title = "Rowing", about = { "Theo", "Lena" }, date = "2027-01-05", weekday = "tuesday", repeats = "weekly", time = "17:00" }, { title = "Rowing", about = { "Lena" }, date = "2027-01-19", cancelled = true } })
  eq(texts(id, 2), "Called off: " .. q("Rowing") .. ", Tue 19 Jan. / That takes it off for Theo as well.", "Lena goes along there")

  -- "No football training for two weeks", and there is a football of that name and one that is only football.
  reset()
  tuesday({ repeats = "weekly", time = "17:00", owner = THEO })
  event(102, "Football training", "2026-10-08", { repeats = "weekly", time = "17:00", owner = THEO })
  id = letter({ { title = "Football training", about = { "Theo" }, date = "2027-02-08", ends_on = "2027-02-19", cancelled = true } })
  eq(texts(id), "Called off: " .. q("Football training") .. ", Thu 11 Feb and Thu 18 Feb. / " .. q("Football") .. ", 17:00, Theo, stays as it is.", "what is not meant is said")
end

do -- A roster that has changed, over one block of days: some of it goes, and some of it has another shift now.
  local function shift(kind, from, to) local at = ({ early = { "06:00", "14:00" }, late = { "14:00", "22:00" }, night = { "22:00", "06:00" } })[kind] return { title = kind:gsub("^%l", string.upper) .. " shift", shift = kind, date = from, ends_on = to, time = at[1], time_to = at[2], about = { "Jonas" } } end
  local function nights() return event(150, "Night shift", "2027-01-15", { ends_on = "2027-01-17", time = "22:00", time_to = "06:00", kind = "shift", owner = JONAS }) end
  local before
  local function changed(what, entries, want)
    reset()
    nights()
    before = dump()
    local id = letter(entries)
    for _, note in ipairs(view_of(id).top) do if note.question then press(id, nil, note.key, note.choices[1].label) end end
    local out, status = save(id)
    eq(status, 200, what .. ": " .. tostring(out.error))
    eq(days_of("Early shift") .. " | " .. days_of("Late shift") .. " | " .. days_of("Night shift"), want, what)
    undo(id)
    eq(dump(), before, what .. ": and back")
  end
  for order = 1, 2 do
    local list = { shift("early", "2027-01-11", "2027-01-13"), shift("late", "2027-01-16"), shift("late", "2027-01-19") }
    if order == 2 then list[1], list[3] = list[3], list[1] end
    changed("the middle day is another one, order " .. order, list, "01-11-01-13 | 01-16, 01-19 | ")
  end
  changed("only the middle day stays", { shift("early", "2027-01-11", "2027-01-13"), shift("night", "2027-01-16"), shift("late", "2027-01-19") }, "01-11-01-13 | 01-19 | 01-16")

  -- The same with what a letter calls off: the middle of a week first, then its beginning, then its end.
  reset()
  event(160, "Holiday care", "2027-02-01", { ends_on = "2027-02-05", time = "08:00", owner = THEO })
  local function off(from, to) return { title = "Holiday care", about = { "Theo" }, date = from, ends_on = to, cancelled = true } end
  there_and_back("three times a part of one week", { off("2027-02-03"), off("2027-02-01", "2027-02-02"), off("2027-02-05") }, nil, function()
    eq(days_of("Holiday care"), "02-04", "one day is left")
  end)

  -- The late shift goes to a day that has one already: then only the old one goes.
  reset()
  event(151, "Late shift", "2027-01-11", { time = "14:00", time_to = "22:00", kind = "shift", owner = JONAS })
  event(152, "Late shift", "2027-01-12", { time = "14:00", time_to = "22:00", kind = "shift", owner = JONAS })
  local moved = shift("late", "2027-01-12")
  moved.old_date, moved.change = "2027-01-11", "once"
  there_and_back("moved to where one is", { moved }, nil, function() eq(days_of("Late shift"), "01-12", "one is left") end)
  local id = letter({ moved })
  local notices = view_of(id).entries[1].notices
  eq(notices[1].text .. " " .. #notices, q("Late shift") .. " is on Tue 12 Jan already. What about Mon 11 Jan? 1", "and it is not at the same time as itself")
  press(id, 1, "old", "Leave it")
  eq(view_of(id).entries[1].ticked, false, "nothing to do then")
end

do -- One time of a to-do that comes again: what the letter says is about that time.
  reset()
  todo(170, "Pack the gym bag", "2027-01-05", { repeats = "weekly", owner = MIRA })
  local e = { kind = "todo", title = "Pack the gym bag", date = "2027-01-12", details = "With swimming things this time.", about = { "Theo" } }
  local id = letter({ e })
  eq(view_of(id).entries[1].notices[1].text, "In the hub already, every Tue. New, only on Tue 12 Jan: more about it.", "")
  there_and_back("only that time", { e }, nil, function()
    falsy(tostring(W.find("note", 170).description):find("swimming", 1, true), "not every week")
    local seen = 0
    for _, row in ipairs(lib.rows) do if row.name == "Pack the gym bag" and tostring(row.description):find("swimming", 1, true) then seen, e.on = seen + 1, row.meta.due end end
    eq(seen .. " " .. tostring(e.on), "1 2027-01-12", "but that week")
  end)
end

do -- Days of one block that are called off: any of them, of one that is there once and of one that comes every week.
  local HOURS = { care = {}, shift = { shift = "late" } }
  -- The days of February on which it takes place, as the calendar shows them.
  local function on(name)
    local known, out = R.known(env_of(), { { kind = "event", date = "2027-02-01", ends_on = "2027-02-28", cancelled = true } }), {}
    for i = 1, 28 do
      local day = ("2027-02-%02d"):format(i)
      for _, item in ipairs(known.on[day] or {}) do if item.name == name then out[#out + 1] = ("%d"):format(i) end end
    end
    return table.concat(out, " ")
  end
  local function block(what, repeats)
    reset()
    local name = what == "shift" and "Late shift" or "Holiday care"
    event(300, name, "2027-02-01", { ends_on = "2027-02-05", time = "14:00", time_to = "22:00", owner = what == "shift" and JONAS or THEO, kind = what == "shift" and "shift" or nil, repeats = repeats })
    return name
  end
  local function off(what, name, from, to)
    return { title = name, shift = HOURS[what].shift, about = { what == "shift" and "Jonas" or "Theo" }, date = ("2027-02-%02d"):format(from), ends_on = to ~= from and ("2027-02-%02d"):format(to) or nil, cancelled = true }
  end
  local function left(repeats, ...)
    local gone, out = {}, {}
    for _, one in ipairs({ ... }) do for day = one[1], one[2] do gone[day] = one.new and "new" or "gone" end end
    for day = 1, repeats and 28 or 7 do if gone[day] == "new" or not gone[day] and (day - 1) % 7 < 5 then out[#out + 1] = ("%d"):format(day) end end
    return table.concat(out, " ")
  end
  for _, what in ipairs({ "care", "shift" }) do
    for _, repeats in ipairs({ false, "weekly" }) do
      local name = block(what, repeats or nil)
      local before, tag = dump(), what .. (repeats and ", every week, " or ", ")
      -- (One day alone of a camp, its first one, may be all of it: she is asked.)
      for from = 1, 5 do
        for to = from, repeats and 12 or 5 do
          if to ~= 6 and to ~= 7 then
            local id = letter({ off(what, name, from, to) })
            if view_of(id).open then press(id, 1, "old", "Only Mon 1 Feb") end
            local out, status = save(id)
            eq(status, 200, tag .. from .. " to " .. to .. ": " .. tostring(out.error))
            eq(on(name), left(repeats, { from, to }), tag .. from .. " to " .. to)
            undo(id)
            eq(dump(), before, tag .. from .. " to " .. to .. ": and back")
          end
        end
      end
      -- In the order of the days, and in any other.
      for _, parts in ipairs({ { { 1, 2 }, { 3, 3 }, { 5, 5 } }, { { 3, 3 }, { 1, 2 }, { 5, 5 } }, { { 4, 5 }, { 1, 2 } }, { { 3, 3 }, { 1, 5 } } }) do
        local entries = {}
        for i, one in ipairs(parts) do entries[i] = off(what, name, one[1], one[2]) end
        local id = letter(entries)
        local out, status = save(id)
        eq(status, 200, tag .. "in parts: " .. tostring(out.error))
        eq(on(name), left(repeats, unpack(parts)), tag .. "in parts")
        undo(id)
        eq(dump(), before, tag .. "in parts: and back")
      end
    end
  end
  block("care", "weekly")
  local id = letter({ off("care", "Holiday care", 1, 12) })
  eq(view_of(id).entries[1].notices[1].text, "Called off: " .. q("Holiday care") .. ", 10 times from Mon 1 Feb to Fri 12 Feb.", "")
  eq(save(id).message, "Holiday care: not from Mon 1 Feb to Fri 5 Feb. Holiday care: not from Mon 8 Feb to Fri 12 Feb.", "two weeks, and not ten days")

  -- Other things that a letter says of one day in the middle of such a week.
  local function wednesday(more) local e = { title = "Holiday care", about = { "Theo" }, date = "2027-02-03", change = "once" } for k, v in pairs(more) do e[k] = v end return e end
  for _, repeats in ipairs({ false, "weekly" }) do
    local name = block("care", repeats or nil)
    there_and_back("in hall 2 on Wednesday", { wednesday({ location = "Hall 2" }) }, nil, function()
      eq(on(name), left(repeats), "it takes place as before")
      local said = 0
      for _, row in ipairs(lib.rows) do
        if tostring(row.description):find("3 February, Hall 2", 1, true) then said = said + 1 end
        eq(row.name == name and row.meta.location or nil, nil, "the other days are not in hall 2")
      end
      eq(said, 1, "and says where it is that day")
    end)
    id = letter({ wednesday({ date = "2027-02-06", old_date = "2027-02-03" }) })
    eq(view_of(id).entries[1].open, "old", "one of its days goes to Saturday: all of it is asked about")
  end
  id = letter({ wednesday({ bring = { "Swimming things" } }) })
  eq(view_of(id).entries[1].notices[1].text, "In the hub already, every weekday. New, only from Mon 1 Feb to Fri 5 Feb: what to bring.", "")
  -- The early shift takes the place of one day, whichever that is.
  for _, repeats in ipairs({ false, "weekly" }) do
    for day = 1, 5 do
      local name = block("shift", repeats or nil)
      there_and_back("an early one on the " .. day, { { title = "Early shift", shift = "early", about = { "Jonas" }, date = "2027-02-0" .. day, time = "06:00", time_to = "14:00" } }, nil, function()
        eq(on(name) .. " | " .. on("Early shift"), left(repeats, { day, day }) .. " | " .. day, "")
      end)
      block("shift", repeats or nil)
      there_and_back("the late one of the " .. day .. " goes to Saturday", { { title = "Late shift", shift = "late", about = { "Jonas" }, date = "2027-02-06", old_date = "2027-02-0" .. day, change = "once" } }, nil, function()
        eq(on(name), left(repeats, { day, day }, { 6, 6, new = true }), "")
      end)
    end
  end
  -- Monday's goes to a Saturday that has one.
  block("shift")
  event(301, "Late shift", "2027-02-06", { time = "14:00", time_to = "22:00", kind = "shift", owner = JONAS })
  there_and_back("to where one is", { { title = "Late shift", shift = "late", about = { "Jonas" }, date = "2027-02-06", old_date = "2027-02-01", change = "once" } }, nil, function()
    eq(on("Late shift"), "2 3 4 5 6", "only Monday's goes")
  end)
  -- A roster that has nothing on the first day of such a week.
  block("shift", "weekly")
  local function roster(kind, from, to) return { title = kind .. " shift", shift = kind:lower(), about = { "Jonas" }, date = from, ends_on = to, time = kind == "Late" and "14:00" or "06:00", time_to = kind == "Late" and "22:00" or "14:00" } end
  id = letter({ roster("Early", "2027-01-26", "2027-01-29"), roster("Late", "2027-02-02", "2027-02-05"), roster("Early", "2027-02-06") })
  press(id, nil, "gone", "Take it off")
  local out, status = save(id)
  eq(status, 200, "a free Monday: " .. tostring(out.error))
  eq(on("Late shift"), left(true, { 1, 1 }), "is free")
end

do -- A job in turns, on a day on which somebody's turn is due: the hub makes two of it, the one of this time and the rest.
  for _, turns in ipairs({ { JONAS, "in turns with Mira" }, { MIRA, "in turns with Jonas" }, { MIRA, "in turns with Jonas, a week each" } }) do
    reset()
    todo(170, "Take out the paper", "2027-01-05", { repeats = "weekly", owner = turns[1], with = turns[2] })
    local e = { kind = "todo", title = "Take out the paper", date = "2027-01-05", details = "The cardboard as well this time.", about = { "Mira" } }
    there_and_back(turns[2] .. ": more about this time", { e }, nil, function()
      falsy(tostring(W.find("note", 170).description):find("cardboard", 1, true), "and not every week")
      eq(W.find("note", 170).meta.due, "2027-01-12", "")
    end)
    there_and_back(turns[2] .. ": this time at another hour", { { kind = "todo", title = "Take out the paper", date = "2027-01-05", time = "08:00", change = "once", about = { "Mira" } } }, nil, function() end)
  end
  -- A day that is none of its days, or on which another entry of the letter has it already.
  reset()
  todo(170, "Pack the gym bag", "2027-01-05", { repeats = "weekly", owner = MIRA })
  local id = letter({ { kind = "todo", title = "Pack the gym bag", date = "2027-01-14", details = "With swimming things this time.", about = { "Theo" } } })
  eq(view_of(id).entries[1].notices[1].text, q("Pack the gym bag") .. " is there already, every Tue, and not on Thu 14 Jan. Is it the same? New: more about 14 January.", "")
  eq(view_of(id).entries[1].open, "there", "")
  reset()
  todo(171, "Hand in the slip", "2027-01-08", { owner = MIRA })
  local function slip(day) return { kind = "todo", title = "Hand in the slip", date = day, about = { "Theo" } } end
  id = letter({ slip("2027-01-08"), slip("2027-01-11") })
  local second = view_of(id).entries[2]
  eq(second.does.what .. ": " .. tostring(second.open) .. ": " .. second.notices[1].text, "new: nil: " .. q("Hand in the slip") .. " in the hub is the one for Fri 8 Jan. This is a new one.", "two slips in one letter, and one of them is there")
  eq(view_of(letter({ slip("2027-01-11") })).entries[1].open, nil, "one slip, three days later")
end

do -- What ends before it has begun.
  reset()
  event(300, "Swimming", "2027-02-02", { time = "15:00", owner = THEO, repeats = "weekly" })
  event(301, "Swimming", "2027-01-07", { time = "16:00", owner = THEO, repeats = "weekly" })
  local over = { title = "Swimming", about = { "Theo" }, change = "for_good", cancelled = true, date = "2027-02-01" }
  there_and_back("one runs, and one would begin", { over }, nil, function()
    eq(W.find("group", 300), nil, "it does not begin")
    eq(W.find("group", 301).meta.repeats_until, "2027-01-31", "and the other one ends")
  end)
  reset()
  event(300, "Swimming", "2027-02-02", { time = "15:00", owner = THEO, repeats = "weekly" })
  eq(view_of(letter({ over })).entries[1].notices[1].text, q("Swimming") .. " does not take place at all.", "")
  there_and_back("none of it", { over }, nil, function() eq(W.find("group", 300), nil, "") end)
end

do -- Two entries of one letter that fit one entry of the hub: each finds its own, and neither is lost.
  -- What is there of a name: its day, hour and place, one after the other.
  local function there(name)
    local out = {}
    for _, row in ipairs(lib.rows) do
      local m = row.meta
      if (row.name or ""):gsub("^Theo: ", "") == name then
        out[#out + 1] = (m.phone or (m.date or m.due or "-"):sub(6) .. (m.ends_on and ".." .. m.ends_on:sub(6) or "")) .. (m.time and " " .. m.time or "") .. (m.location and " " .. m.location or "")
      end
    end
    table.sort(out)
    return table.concat(out, ", ")
  end
  local THERE = "In the hub already: "
  local function two(what, setup, entries, says, name, want)
    reset()
    setup()
    local id = letter(entries)
    for n, text in pairs(says) do eq(view_of(id).entries[n].notices[1].text, text, what .. ": " .. n) end
    reset()
    setup()
    there_and_back(what, entries, nil, function(out)
      eq(there(name), want, what .. ": both are there")
      falsy(FH.json.encode(out):find("twice", 1, true), what .. ": and no word of the same being there twice")
      for i, one in ipairs(view_of(letter(entries)).entries) do eq(one.does.what .. tostring(one.open), "nothingnil", what .. ": read once more, " .. i .. " is there") end
    end)
  end
  local function play(more) return plus({ title = "Nativity play", date = "2027-01-23", about = { "Lena" } }, more) end
  two("a play, twice on one day", function() event(300, "Nativity play", "2027-01-23", { owner = LENA }) end, { play({ time = "11:00" }), play({ time = "16:00" }) },
    { THERE .. q("Nativity play") .. ", Lena. New: 11:00.", q("Nativity play") .. " in the hub is the one at 11:00. This is a new one." }, "Nativity play", "01-23 11:00, 01-23 16:00")
  two("the second is there", function() event(300, "Nativity play", "2027-01-23", { time = "16:00", owner = LENA }) end, { play({ time = "11:00" }), play({ time = "16:00" }) },
    { q("Nativity play") .. " in the hub is the one at 16:00. This is a new one.", THERE .. q("Nativity play") .. ", Sat 23 Jan 16:00, Lena." }, "Nativity play", "01-23 11:00, 01-23 16:00")
  two("typed for nobody", function() event(300, "Nativity play", "2027-01-23", { time = "16:00" }) end, { play({ time = "11:00" }), play({ time = "16:00" }) },
    { q("Nativity play") .. " in the hub is the one at 16:00. This is a new one." }, "Nativity play", "01-23 11:00, 01-23 16:00")
  two("in two places", function() event(300, "Nativity play", "2027-01-23", { owner = LENA }) end, { play({ location = "Church" }), play({ location = "Hall 2" }) },
    { [2] = q("Nativity play") .. " in the hub is the one Church. This is a new one." }, "Nativity play", "01-23 Church, 01-23 Hall 2")
  two("every week, and one week twice", function() event(300, "Nativity play", "2027-01-02", { owner = LENA, repeats = "weekly" }) end, { play({ time = "11:00" }), play({ time = "16:00" }) },
    {}, "Nativity play", "01-02, 01-23 11:00, 01-23 16:00")
  local function pay(day, more) return plus({ kind = "todo", title = "Pay the instalment", date = day, about = { "Theo" } }, more) end
  two("three instalments, and a job without a day", function() todo(300, "Pay the instalment", nil, { owner = MIRA }) end, { pay("2027-02-01"), pay("2027-03-01"), pay("2027-04-01") },
    { q("Pay the instalment") .. " is there already, without a day.", q("Pay the instalment") .. " in the hub is the one for Mon 1 Feb. This is a new one." }, "Pay the instalment", "02-01, 03-01, 04-01")
  two("a day before and a day after", function() todo(300, "Pay the instalment", "2027-02-03", { owner = MIRA }) end, { pay("2027-02-02"), pay("2027-02-05") }, {}, "Pay the instalment", "02-02, 02-05")
  local function school(phone, details) return { kind = "contact", company = "Example School", phone = phone, details = details } end
  two("two numbers of one school", function() group("institution", 300, "Example School", { kind = "school" }) end, { school("030 5550101", "Office"), school("030 5550102", "After-school care") },
    { [2] = q("Example School") .. " in the hub is the one with 030 5550101. This is a new one." }, "Example School", "030 5550101, 030 5550102")
  -- What only adds to it goes into the same one.
  reset()
  event(300, "Nativity play", "2027-01-23", { owner = LENA })
  local id = letter({ play({ time = "16:00" }), play({ bring = { "Costume" } }) })
  eq(select(2, save(id)), 200, "")
  eq(there("Nativity play") .. " " .. tostring(find("Nativity play").description:find("Costume", 1, true) ~= nil), "01-23 16:00 true", "one play, and what to bring")
  -- "Not at 16:00 but at 17:00", as two entries.
  for _, repeats in ipairs({ false, "weekly" }) do
    reset()
    event(300, "Nativity play", repeats and "2027-01-02" or "2027-01-23", { time = "16:00", owner = LENA, repeats = repeats or nil })
    there_and_back("off at four, on at five", { play({ time = "16:00", cancelled = true }), play({ time = "17:00" }) }, nil, function() eq(there("Nativity play"), repeats and "01-02 16:00, 01-23 17:00" or "01-23 17:00", "") end)
  end
  -- Two that call one job off, and two that move it to the same day.
  reset()
  todo(300, "Pay the instalment", nil, { owner = MIRA })
  id = letter({ pay("2027-02-01", { cancelled = true }), pay("2027-03-01", { cancelled = true }) })
  press(id, 1, "old", "Take it off")
  press(id, 2, "old", "Take it off")
  eq(select(2, save(id)), 200, "one job is called off twice")
  eq(there("Pay the instalment"), "", "")
  reset()
  todo(300, "Pay the instalment", "2027-02-03", { owner = MIRA })
  id = letter({ pay("2027-02-02"), pay("2027-02-02", { details = "In cash." }) })
  eq(select(2, save(id)), 200, "moved twice to the same day")
  eq(there("Pay the instalment"), "02-02", "")
  -- "The camp moves", and one of its days as it was is off.
  reset()
  event(300, "Football camp", "2027-02-01", { ends_on = "2027-02-04", owner = THEO })
  id = letter({ { title = "Football camp", about = { "Theo" }, date = "2027-02-04", cancelled = true }, { title = "Football camp", about = { "Theo" }, date = "2027-02-11", old_date = "2027-02-01", change = "once" } })
  eq(view_of(id).entries[1].notices[1].text, q("Football camp") .. " goes to another day in this letter.", "")
  eq(view_of(id).entries[2].notices[1].text, "Moves " .. q("Football camp") .. ", 1 February to 4 February, to 11 February to 14 February.", "all that moves is named")
  eq(select(2, save(id)), 200, "")
  eq(there("Football camp"), "02-11..02-14", "")
end

do -- What is said of some days of a camp, and of all of it.
  local function camp(repeats) reset() event(300, "Holiday care", "2027-02-01", { ends_on = "2027-02-05", time = "08:00", location = "School", owner = THEO, repeats = repeats or nil }) end
  local function care(more) return plus({ title = "Holiday care", about = { "Theo" }, change = "once" }, more) end
  local function line(id) return (tostring(W.find("group", id or 300).description):match("Holiday care, .*$")) end
  for what, case in pairs({
    ["two in the middle"] = { { date = "2027-02-02", ends_on = "2027-02-03", location = "Museum" }, "2 February to 3 February, Museum" },
    ["one in the middle"] = { { date = "2027-02-03", location = "Museum" }, "3 February, Museum" },
  }) do
    camp()
    there_and_back(what, { care(case[1]) }, nil, function(_, id)
      eq(line(), "Holiday care, " .. case[2], what)
      eq(W.find("group", 300).meta.time .. W.find("group", 300).meta.location .. W.find("group", 300).meta.ends_on, "08:00School2027-02-05", what .. ": and all of it stays as it was")
      eq(view_of(id).entries[1].does.what, "nothing", "")
    end)
    eq(view_of(letter({ care(case[1]) })).entries[1].notices[1].text, "In the hub already: " .. q("Holiday care") .. ", Theo. New: " .. case[2] .. ".", what .. ": is said")
  end
  -- "Now from the 3rd to the 5th at 10:00" may be all of it by now, and it may be about these three days.
  for label, want in pairs({ ["Begin it then"] = "2027-02-03 to 2027-02-05 10:00", ["It is about these days"] = "2027-02-01 to 2027-02-05 08:00" }) do
    camp()
    local id, before = letter({ care({ date = "2027-02-03", ends_on = "2027-02-05", time = "10:00" }) }), dump()
    eq(view_of(id).entries[1].open, "begins", "it is asked")
    eq(view_of(id).entries[1].notices[1].text, q("Holiday care") .. " begins on Mon 1 Feb in the hub, and on Wed 3 Feb in the letter.", "")
    press(id, 1, "begins", label)
    eq(select(2, save(id)), 200, label)
    local m = W.find("group", 300).meta
    eq(m.date .. " to " .. m.ends_on .. " " .. m.time, want, label)
    eq(line(), label == "It is about these days" and "Holiday care, 3 February to 5 February, 10:00" or nil, "")
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, label .. ": and back")
  end
  -- The first day may be all of it, and it may not.
  for _, repeats in ipairs({ false, "weekly" }) do
    for label, want in pairs({ ["All of it"] = "Museum", ["Only Mon 1 Feb"] = "School" }) do
      camp(repeats)
      local id = letter({ care({ date = "2027-02-01", location = "Museum" }) })
      eq(view_of(id).entries[1].notices[1].text, q("Holiday care") .. ", 08:00, Theo, is from 1 February to 5 February. Museum instead of School. Is that for all of it?", "")
      eq(view_of(id).entries[1].open, "there", "")
      press(id, 1, "there", repeats and label == "All of it" and "All of these days" or label)
      eq(select(2, save(id)), 200, label)
      local row = nil
      for _, one in ipairs(lib.rows) do if one.name == "Holiday care" and (not repeats or one.meta.round_of) then row = one end end
      eq(row.meta.location, want, label)
      eq(line(row.id), want == "School" and "Holiday care, 1 February, Museum" or nil, label)
    end
  end
  camp()
  local id = letter({ care({ date = "2027-02-01", ends_on = "2027-02-02", time = "10:00" }) })
  press(id, 1, "there", "Only 1 February to 2 February")
  eq(select(2, save(id)), 200, "the first two days")
  eq(line(), "Holiday care, 1 February to 2 February, 10:00", "")
  -- Called off under another name, or for two children: all of it, or that day?
  for _, title in ipairs({ "Care in the holidays", "Ferienbetreuung" }) do
    for label, left in pairs({ ["All of it"] = "", ["Only Mon 1 Feb"] = "2027-02-02 to 2027-02-05" }) do
      camp()
      id = letter({ { title = title, about = { "Theo" }, date = "2027-02-01", cancelled = true } })
      press(id, 1, "old", label)
      eq(select(2, save(id)), 200, title)
      local row = find("Holiday care")
      eq(row and row.meta.date .. " to " .. row.meta.ends_on or "", left, title .. ": " .. label)
    end
  end
  for label, left in pairs({ ["All of that"] = 0, ["Only Mon 1 Feb"] = 2 }) do
    camp()
    event(301, "Holiday care", "2027-02-01", { ends_on = "2027-02-05", owner = LENA })
    id = letter({ { title = "Holiday care", about = { "Theo", "Lena" }, date = "2027-02-01", cancelled = true } })
    eq(view_of(id).entries[1].notices[1].text, q("Holiday care") .. ", Lena, 1 February to 5 February; " .. q("Holiday care") .. ", Theo, 1 February to 5 February. Is all of that called off?", "")
    press(id, 1, "old", label)
    eq(select(2, save(id)), 200, "")
    local n = 0
    for _, row in ipairs(lib.rows) do if row.name == "Holiday care" then n = n + 1 eq(row.meta.date, "2027-02-02", "") end end
    eq(n, left, "of two children: " .. label)
  end
  -- One day of a week is off, and there is something to bring on another one.
  for _, repeats in ipairs({ false, "weekly" }) do
    for _, turned in ipairs({ false, true }) do
      camp(repeats)
      local off, bring = care({ date = "2027-02-02", cancelled = true }), care({ date = "2027-02-04", bring = { "Swimming things" } })
      there_and_back("a day off and a day to bring something", turned and { bring, off } or { off, bring }, nil, function()
        local with = {}
        for _, row in ipairs(lib.rows) do if tostring(row.description):find("Swimming things", 1, true) then with[#with + 1] = row.meta.date .. " to " .. row.meta.ends_on end end
        eq(table.concat(with, ", "), "2027-02-03 to 2027-02-05", "stands with the part that has this day")
      end)
    end
  end
  -- "None from Wednesday on" leaves Monday and Tuesday of that week.
  camp("weekly")
  there_and_back("it ends in the middle of a week", { { title = "Holiday care", about = { "Theo" }, date = "2027-02-10", change = "for_good", cancelled = true } }, nil, function(out)
    eq(out.message, "Holiday care: until Tue 9 Feb.", "")
    local days = {}
    for _, row in ipairs(lib.rows) do if row.name == "Holiday care" then
      for i = 0, FH.dates.diff(row.meta.date, row.meta.ends_on) do
        for _, at in ipairs(row.meta.repeats and FH.dates.occurrences(row.meta.date, row.meta.repeats, "2027-02-01", "2027-03-01", row.meta.skips, row.meta.repeats_until) or { row.meta.date }) do days[#days + 1] = FH.dates.add(at, i):sub(9) end
      end
    end end
    table.sort(days)
    eq(table.concat(days, " "), "01 02 03 04 05 08 09", "")
  end)
end

do -- What is called off for good and is no series, what ends where an earlier part ended, and a job that is off without a day.
  local function off(more) return plus({ title = "Swimming", about = { "Theo" }, change = "for_good", cancelled = true }, more) end
  reset()
  event(300, "Swimming", "2027-02-05", { time = "15:00", owner = THEO })
  there_and_back("one event", { off({ date = "2027-02-05" }) }, nil, function() eq(find("Swimming"), nil, "") end)
  reset()
  todo(300, "Swimming", "2027-02-05", { owner = MIRA })
  there_and_back("one job", { off({ kind = "todo", date = "2027-02-05" }) }, nil, function() eq(find("Swimming"), nil, "") end)
  reset()
  event(300, "Swimming", "2027-02-02", { time = "15:00", owner = THEO, repeats = "weekly" })
  eq(select(2, save(letter({ { title = "Swimming", about = { "Theo" }, date = "2027-03-09", change = "for_good", repeats = "weekly", location = "Hall 1" } }))), 200, "in the other hall from March on")
  local id = letter({ off({ date = "2027-03-09" }) })
  eq(view_of(id).entries[1].notices[1].text, q("Swimming") .. " ends on 8 March.", "it was there before that")
  there_and_back("the second part does not come", { off({ date = "2027-03-09" }) }, nil, function()
    eq(find("Swimming").meta.date .. " " .. find("Swimming").meta.repeats_until, "2027-02-02 2027-03-08", "")
    eq(find("Swimming").meta.location, nil, "")
  end)
  there_and_back("neither of its parts comes", { off({ date = "2027-02-01" }) }, nil, function() eq(find("Swimming"), nil, "") end)
  for label, due in pairs({ ["Only Tue 5 Jan"] = "2027-01-12", ["From now on"] = "gone" }) do
    reset()
    todo(300, "Water the plants", "2027-01-05", { repeats = "weekly", owner = MIRA })
    id = letter({ { kind = "todo", title = "Water the plants", cancelled = true, about = { "Theo" } } })
    eq(view_of(id).entries[1].notices[1].text, q("Water the plants") .. ", every Tue, is called off.", "")
    press(id, 1, "old", label)
    eq(select(2, save(id)), 200, label)
    eq((find("Water the plants") or { meta = { due = "gone" } }).meta.due, due, label)
  end
  -- Monday's is done, and the letter has Monday's and Wednesday's.
  reset()
  local done = todo(300, "Practise spelling", "2027-01-04", { owner = MIRA })
  done.meta.status, done.meta.done_on = "done", "2026-12-30"
  local function practise(day) return { kind = "todo", title = "Practise spelling", date = day, about = { "Theo" } } end
  local view = view_of(letter({ practise("2027-01-04"), practise("2027-01-06") }))
  eq(view.entries[1].does.what .. " " .. view.entries[2].does.what, "nothing new", "")
  eq(view_of(letter({ practise("2027-01-06") })).entries[1].does.what, "nothing", "alone it may be the same slip")
  -- One of two is chosen: it goes to the letter's day, and that is said.
  reset()
  todo(300, "Practise spelling", "2027-01-04", { owner = MIRA })
  todo(301, "Practise spelling", "2027-01-05", { owner = MIRA })
  id = letter({ plus(practise("2027-01-07"), { time = "18:00" }) })
  press(id, 1, "there", q("Practise spelling") .. ", Tue 5 Jan, Mira")
  eq(view_of(id).entries[1].notices[2].text, q("Practise spelling") .. ": to Thu 7 Jan, new: 18:00.", "")
  eq(select(2, save(id)), 200, "")
  eq(W.find("note", 301).meta.due .. " " .. W.find("note", 301).meta.time .. " " .. W.find("note", 300).meta.due, "2027-01-07 18:00 2027-01-04", "")
  -- A weekly job, and one on another day: the hour of that one is not the hour of all.
  reset()
  todo(300, "Practise spelling", "2027-01-05", { repeats = "weekly", owner = MIRA })
  id = letter({ plus(practise("2027-01-07"), { time = "18:00" }) })
  eq(view_of(id).entries[1].notices[1].text, q("Practise spelling") .. " is there already, every Tue, and not on Thu 7 Jan. Is it the same? New: 7 January 18:00.", "")
  press(id, 1, "there", "Add to it")
  eq(select(2, save(id)), 200, "")
  eq(tostring(find("Practise spelling").meta.time), "nil", "")
end

-- Every day of what has this name, as "02-09 16:00 Hall 1".
local function calendar(name, from, to)
  local out = {}
  for _, row in ipairs(lib.rows) do
    local m = row.meta
    if row.name == name and (m.date or m.due) then
      local first = m.date or m.due
      for _, at in ipairs(m.repeats and FH.dates.occurrences(first, m.repeats, from, FH.dates.add(to, 1), m.skips, m.repeats_until) or { first }) do
        for i = 0, m.ends_on and FH.dates.diff(first, m.ends_on) or 0 do
          local day = FH.dates.add(at, i)
          if day >= from and day <= to then out[#out + 1] = day:sub(6) .. (m.time and " " .. m.time or "") .. (m.time_to and "-" .. m.time_to or "") .. (m.location and " " .. m.location or "") end
        end
      end
    end
  end
  table.sort(out)
  return table.concat(out, ", ")
end

do -- When a day of a camp ends, what is said of one of its days, and the same on another one.
  local function camp(more) reset() event(300, "Holiday care", "2027-02-01", plus({ ends_on = "2027-02-05", time = "08:00", time_to = "16:00", owner = THEO }, more)) end
  local function care(more) return plus({ title = "Holiday care", about = { "Theo" } }, more) end
  local function text() return tostring(W.find("group", 300).description) end
  for _, case in ipairs({
    { { date = "2027-02-05", time_to = "12:00" }, "5 February until 12:00", "Holiday care, 5 February until 12:00" },
    { { date = "2027-02-05", time = "08:00", time_to = "12:00" }, "5 February 08:00\226\128\14712:00", "Holiday care, 5 February 08:00\226\128\14712:00" },
    { { date = "2027-02-03", details = "Trip to the forest." }, "more about 3 February", "Holiday care, 3 February: Trip to the forest." },
    { { date = "2027-02-03", time = "09:00", details = "Trip to the forest." }, "3 February 09:00, more about it", "Holiday care, 3 February 09:00: Trip to the forest." },
    { { date = "2027-02-03", bring = { "Boots" } }, "what to bring", "Please bring: Boots (3 February)" },
    { { date = "2027-02-03", ends_on = "2027-02-04", bring = { "Boots" } }, "what to bring", "Please bring: Boots (3 February to 4 February)" },
  }) do
    camp()
    eq(view_of(letter({ care(case[1]) })).entries[1].notices[1].text, "In the hub already: " .. q("Holiday care") .. ", Theo. New: " .. case[2] .. ".", "")
    there_and_back(case[2], { care(case[1]) }, nil, function(_, id)
      eq(text(), case[3], case[2])
      eq(W.find("group", 300).meta.time_to, "16:00", "all of it stays as it was")
      eq(view_of(id).entries[1].does.what, "nothing", case[2] .. ": is there now")
    end)
  end
  -- On another day it is not there yet, and the 3rd is not the 13th.
  camp({ ends_on = "2027-02-19" })
  eq(select(2, save(letter({ care({ date = "2027-02-13", bring = { "Boots" }, details = "Trip to the forest." }) }))), 200, "")
  for _, more in ipairs({ { bring = { "Boots" } }, { details = "Trip to the forest." } }) do
    eq(view_of(letter({ care(plus({ date = "2027-02-13" }, more)) })).entries[1].does.what, "nothing", "")
    eq(view_of(letter({ care(plus({ date = "2027-02-03" }, more)) })).entries[1].does.what, "add", "")
    eq(view_of(letter({ care(plus({ date = "2027-02-15" }, more)) })).entries[1].does.what, "add", "")
  end
  -- Several days in one letter.
  camp()
  there_and_back("three days of one camp", { care({ date = "2027-02-02", time = "10:00" }), care({ date = "2027-02-03", time = "11:00", location = "Gym" }), care({ date = "2027-02-05", time_to = "12:00" }) }, nil, function()
    for _, line in ipairs({ "2 February 10:00", "3 February 11:00, Gym", "5 February until 12:00" }) do truthy(text():find("Holiday care, " .. line, 1, true), line) end
  end)
  -- The first day alone: its end is asked about as well, and what the text says for that day is no question.
  camp()
  local id = letter({ care({ date = "2027-02-01", time_to = "12:00" }) })
  eq(view_of(id).entries[1].open, "there", "")
  press(id, 1, "there", "Only Mon 1 Feb")
  eq(select(2, save(id)), 200, "")
  eq(text(), "Holiday care, 1 February until 12:00", "")
  id = letter({ care({ date = "2027-02-01", time_to = "12:00" }) })
  eq(tostring(view_of(id).entries[1].open) .. " " .. view_of(id).entries[1].does.what, "nil nothing", "")
end

do -- One thing in several stretches of days, and what comes after an end.
  local function care(from, to, more) return plus({ title = "Holiday care", about = { "Theo" }, date = from, ends_on = to }, more) end
  local both = { care("2027-02-01", "2027-02-05"), care("2027-02-08", "2027-02-12") }
  reset()
  event(300, "Holiday care", "2027-02-01", { ends_on = "2027-02-12", owner = THEO })
  local view = view_of(letter(both))
  eq(view.entries[1].does.what .. " " .. view.entries[2].does.what, "nothing nothing", "two weeks, and only a weekend between them")
  for _, turned in ipairs({ false, true }) do
    reset()
    event(300, "Holiday care", "2027-02-01", { ends_on = "2027-02-12", owner = THEO })
    local one, two = care("2027-02-01", "2027-02-03"), care("2027-02-08", "2027-02-12")
    local id = letter(turned and { two, one } or { one, two })
    eq(view_of(id).entries[turned and 2 or 1].notices[1].text, "In the hub already: " .. q("Holiday care") .. ", Theo. New: not from 4 February to 7 February.", "")
    there_and_back("days in between", turned and { two, one } or { one, two }, nil, function(out)
      eq(out.message:match("Not from[^.]+"), "Not from 4 February to 7 February", "")
      eq(calendar("Holiday care", "2027-02-01", "2027-02-28"), "02-01, 02-02, 02-03, 02-08, 02-09, 02-10, 02-11, 02-12", "")
    end)
  end
  local function ball(more) return plus({ title = "Football", about = { "Theo" } }, more) end
  local function series(more) reset() event(300, "Football", "2027-01-05", plus({ time = "16:00", location = "Hall 1", repeats = "weekly", owner = THEO }, more)) end
  local first = ball({ date = "2027-01-05", repeats = "weekly", repeats_until = "2027-01-19" })
  series()
  there_and_back("two terms", { first, ball({ date = "2027-02-09", repeats = "weekly", repeats_until = "2027-02-16", time = "16:00" }) }, nil, function(_, id)
    eq(calendar("Football", "2027-01-01", "2027-06-01"), "01-05 16:00 Hall 1, 01-12 16:00 Hall 1, 01-19 16:00 Hall 1, 02-09 16:00 Hall 1, 02-16 16:00 Hall 1", "")
    eq(view_of(id).entries[1].does.what .. " " .. view_of(id).entries[2].does.what, "nothing nothing", "")
  end)
  series()
  there_and_back("from the second term on in another hall", { first, ball({ date = "2027-02-09", location = "Hall 5", change = "for_good" }) }, nil, function()
    eq(calendar("Football", "2027-01-15", "2027-02-20"), "01-19 16:00 Hall 1, 02-09 16:00 Hall 5, 02-16 16:00 Hall 5", "")
  end)
  -- Said to end, or listed until then and only one day after that: what comes later is another one, as before in all that the letter does not say.
  local ends = ball({ repeats_until = "2027-01-19", change = "for_good" })
  for what, case in pairs({
    ["one day"] = { { date = "2027-02-09", time = "18:00" }, "02-09 18:00 Hall 1" },
    ["one that moves"] = { { date = "2027-02-10", old_date = "2027-02-09", change = "once" }, "02-10 16:00 Hall 1" },
    ["again and again"] = { { date = "2027-02-09", location = "Hall 5", change = "for_good" }, "02-09 16:00 Hall 5, 02-16 16:00 Hall 5" },
  }) do
    for i, before in ipairs({ ends, first }) do
      for _, turned in ipairs({ false, true }) do
        if i == 1 or what ~= "again and again" then
          series()
          local after = ball(case[1])
          local new = view_of(letter(turned and { after, before } or { before, after })).entries[turned and 1 or 2]
          eq(new.does.what .. ": " .. new.notices[1].text:match("^[^,]+"), "new: " .. q("Football") .. " ends on 19 January in this letter. This is a new one", what)
          there_and_back(what .. " after the end", turned and { after, before } or { before, after }, nil, function(out)
            eq(calendar("Football", "2027-01-15", "2027-02-20"), "01-19 16:00 Hall 1, " .. case[2], what)
            falsy(tostring(out.message):find("At that time", 1, true), "it is not in the way of what has ended")
            for _, line in ipairs(out.lines or {}) do falsy(tostring(line.text):find("At that time", 1, true), "") end
          end)
        end
      end
    end
  end
  -- Read again after that, the one that begins later is not what ends.
  series()
  local again = ball({ date = "2027-02-09", location = "Hall 5", change = "for_good" })
  eq(select(2, save(letter({ ends, again }))), 200, "")
  view = view_of(letter({ ends, again }))
  eq(view.entries[1].does.what .. " " .. view.entries[2].does.what, "nothing nothing", "")
end

do -- A series changes from some day on, and one of its days is another one in the same letter.
  local function ball(more) return plus({ title = "Football", about = { "Theo" } }, more) end
  local function series() reset() event(300, "Football", "2027-01-05", { time = "16:00", location = "Hall 1", repeats = "weekly", owner = THEO }) end
  local now = ball({ date = "2027-01-26", time = "17:00", location = "Hall 5", bring = { "Indoor shoes" }, change = "for_good" })
  for what, case in pairs({
    ["another hour"] = { { date = "2027-02-09", time = "18:30", change = "once" }, "02-09 18:30 Hall 5", "Hall 5 and what to bring" },
    ["another day"] = { { date = "2027-02-10", old_date = "2027-02-09", change = "once" }, "02-10 17:00 Hall 5", "17:00, Hall 5 and what to bring" },
    ["another place"] = { { date = "2027-02-09", location = "Gym", change = "once" }, "02-09 17:00 Gym", "17:00 and what to bring" },
    ["something to bring"] = { { date = "2027-02-09", bring = { "2 euros" } }, "02-09 17:00 Hall 5", "17:00, Hall 5 and what to bring" },
    ["as ever"] = { { date = "2027-02-09", time = "16:00", location = "Hall 1" }, "02-09 16:00 Hall 1" },
  }) do
    for _, turned in ipairs({ false, true }) do
      series()
      local day = ball(case[1])
      local list = turned and { day, now } or { now, day }
      local one = view_of(letter(list)).entries[turned and 1 or 2]
      eq(one.notices[#one.notices].text, case[3] and "As the others from Tue 26 Jan on: " .. case[3] .. "." or "Only on Tue 9 Feb: 16:00, and not as the others from Tue 26 Jan on.", what)
      there_and_back(what, list, nil, function()
        eq(calendar("Football", "2027-01-19", "2027-02-20"), "01-19 16:00 Hall 1, 01-26 17:00 Hall 5, 02-02 17:00 Hall 5, " .. case[2] .. ", 02-16 17:00 Hall 5", what)
        for _, row in ipairs(lib.rows) do if row.meta.round == "2027-02-09" then truthy(row.description:find("Indoor shoes", 1, true), what .. ": brings the shoes as well") end end
      end)
    end
  end
  -- One that is as ever is unticked, and stays so.
  series()
  local id = letter({ now, ball({ date = "2027-02-09", time = "16:00" }) })
  change(id, { { n = 2, on = false } })
  eq(view_of(id).entries[2].ticked, false, "")
  change(id, { { n = 2, on = true } })
  eq(view_of(id).entries[2].does.what, "change", "and is no second one when it is ticked again")
  -- What had a place of its own keeps it after some weeks in another one.
  series()
  eq(select(2, save(letter({ ball({ date = "2027-02-16", location = "Gym", change = "once" }) }))), 200, "")
  there_and_back("some weeks in the gym", { ball({ date = "2027-02-02", repeats_until = "2027-02-16", location = "Gym", change = "for_good" }) }, nil, function()
    eq(calendar("Football", "2027-01-26", "2027-02-23"), "01-26 16:00 Hall 1, 02-02 16:00 Gym, 02-09 16:00 Gym, 02-16 16:00 Gym, 02-23 16:00 Hall 1", "")
  end)
end

do -- Two contacts of one place, a job that moves from another day, and a shift of which only the end is printed.
  for name, two in pairs({ person = { "Ms Alder", "Mr Birch" }, opening_hours = { "Mon 8-12", "Tue 14-18" }, address = { "Garden Road 1, 10115 Example Town", "Mill Road 5, 10115 Example Town" } }) do
    reset()
    group("institution", 400, "Example School", { kind = "school" })
    local list = {}
    for i, value in ipairs(two) do list[i] = { kind = "contact", save_as = "institution", title = "Example School", company = "Example School", [name] = value } end
    local view = view_of(letter(list))
    eq(view.entries[1].does.what .. " " .. view.entries[2].does.what, "fill new", name .. ": two of them are two contacts")
    there_and_back(name, list, nil, function(_, id) eq(view_of(id).entries[1].does.what .. " " .. view_of(id).entries[2].does.what, "nothing nothing", name .. ": both are there now") end)
  end
  for name, two in pairs({ amount = { 10, 12 }, starts_on = { "2027-01-01", "2027-02-01" }, ends_on = { "2027-12-31", "2028-01-31" } }) do
    reset()
    group("contract", 410, "Example Power", { kind = "utilities", provider = "Example Power" })
    local list = {}
    for i, value in ipairs(two) do list[i] = { kind = "contract", provider = "Example Power", title = "Power", [name] = value } end
    local view = view_of(letter(list))
    eq(view.entries[1].does.what .. " " .. view.entries[2].does.what, "fill new", name .. ": two contracts")
  end
  reset()
  todo(300, "Pay lunch", "2027-01-18", { owner = MIRA })
  local function moved(from) return { kind = "todo", title = "Pay lunch", date = "2027-01-08", old_date = from or "2027-01-03", change = "once", about = { "Theo" } } end
  local id = letter({ moved() })
  eq(view_of(id).entries[1].notices[1].text, "Moves " .. q("Pay lunch") .. ", Mon 18 Jan, to Fri 8 Jan. Is it that one?", "")
  eq(view_of(id).entries[1].open, "old", "")
  press(id, 1, "old", "No, a new one")
  eq(tostring(view_of(id).entries[1].open) .. " " .. view_of(id).entries[1].does.what, "nil new", "and it is asked once")
  eq(view_of(letter({ moved("2027-01-18") })).entries[1].open, nil, "from its own day it moves")
  local view = view_of(letter({ { kind = "todo", title = "Pay lunch", date = "2027-01-18", about = { "Theo" } }, moved() }))
  eq(view.entries[1].does.what .. " " .. view.entries[2].does.what, "nothing new", "the letter has that one as well")
  reset()
  event(300, "Early shift", "2027-01-11", { ends_on = "2027-01-15", time = "06:00", time_to = "14:00", kind = "shift", owner = JONAS })
  there_and_back("only until noon", { { title = "Early shift", about = { "Jonas" }, shift = "early", date = "2027-01-14", time_to = "12:00", change = "once" } }, nil, function()
    eq(calendar("Early shift", "2027-01-13", "2027-01-15"), "01-13 06:00-14:00, 01-14 06:00-12:00, 01-15 06:00-14:00", "")
  end)
end

-- What the thirteenth review found.
local function how_many(name) local n = 0 for _, row in ipairs(lib.rows) do if row.name == name then n = n + 1 end end return n end
do -- Called off at another hour than the one in the hub.
  local function talk(day, time, off) return { title = "Parents' evening", about = { "Theo" }, date = day, time = time, cancelled = off } end
  local list = function() return { talk("2027-01-20", "17:00", true), talk("2027-01-20", "19:00") } end
  reset()
  event(300, "Parents' evening", "2027-01-20", { owner = THEO, time = "17:00" })
  eq(select(2, save(letter(list()))), 200, "")
  eq(calendar("Parents' evening", "2027-01-01", "2027-02-01"), "01-20 19:00", "")
  local view = view_of(letter(list()))
  eq(view.entries[1].does.what .. " " .. tostring(view.entries[1].ticked) .. " " .. view.entries[2].does.what, "nothing false nothing", "read again, the one at 19:00 is not what is off")
  eq(view.entries[1].notices[1].text, "Called off at 17:00; the hub has only the one at 19:00, which is in this letter as well.", "")
  view = view_of(letter({ talk("2027-01-20", "17:00", true) }))
  eq(view.entries[1].open, "old", "and by itself that is a question")
  truthy(view.entries[1].notices[1].text:find("19:00", 1, true), "which names the hour of the hub")
  reset()
  event(300, "Football", "2027-01-05", { owner = THEO, time = "16:00", repeats = "weekly" })
  local ball = function() return { { title = "Football", about = { "Theo" }, date = "2027-02-09", time = "16:00", cancelled = true }, { title = "Football", about = { "Theo" }, date = "2027-02-09", time = "18:00" } } end
  eq(select(2, save(letter(ball()))), 200, "")
  view = view_of(letter(ball()))
  eq(view.entries[1].does.what .. " " .. view.entries[2].does.what, "nothing nothing", "nor the single one beside a series")
end

do -- Two weeks without football at 18:00, and the hub has it at 17:00, twice a week: one question for all of it.
  reset()
  event(300, "Football", "2027-01-05", { owner = THEO, time = "17:00", repeats = "weekly" })
  event(301, "Football", "2027-01-07", { owner = THEO, time = "17:00", repeats = "weekly" })
  local function off() return { { title = "Football", about = { "Theo" }, date = "2027-02-10", ends_on = "2027-02-19", time = "18:00", cancelled = true } } end
  local id = letter(off())
  eq(view_of(id).entries[1].notices[1].text, "Is it " .. q("Football") .. ", Thu 11 Feb, Tue 16 Feb and Thu 18 Feb, that is called off?", "")
  press(id, 1, "old", "Take them off")
  eq(select(2, save(id)), 200, "")
  eq(calendar("Football", "2027-02-08", "2027-02-24"), "02-09 17:00, 02-23 17:00", "")
  event(302, "Football", "2027-03-11", { owner = THEO, time = "10:00" })
  id = letter({ { title = "Football", about = { "Theo" }, date = "2027-03-10", ends_on = "2027-03-19", time = "18:00", cancelled = true } })
  eq(view_of(id).entries[1].notices[1].text, "In that time the hub has " .. q("Football") .. " 17:00 and " .. q("Football") .. " 10:00. Is it one of them?", "and one for each hour")
end

do -- An event of which only the end is printed has it in its text.
  local function ends(more) return plus({ title = "School ends early", about = { "Theo" }, date = "2027-01-29", time_to = "11:00" }, more) end
  local function text() for _, row in ipairs(lib.rows) do if row.name == "School ends early" or row.name == "Early shift" then return row.description end end return nil end
  reset()
  there_and_back("only its end", { ends() }, nil, function() eq(text(), "Until 11:00.", "a new one") end)
  reset()
  there_and_back("only its end, and more", { ends({ details = "No lunch." }) }, nil, function() eq(text(), "Until 11:00.\n\nNo lunch.", "with the rest") end)
  reset()
  event(300, "School ends early", "2027-01-29", { owner = THEO })
  there_and_back("one that is there", { ends() }, nil, function() eq(text(), "Until 11:00.", "one without an hour") end)
  local view = view_of(letter({ ends() }))
  eq(view.entries[1].notices[1].text, "In the hub already: " .. q("School ends early") .. ", Theo. New: until 11:00.", "")
  reset()
  event(300, "School ends early", "2027-01-29", { owner = THEO, time = "08:00", time_to = "13:00" })
  there_and_back("one with its hours", { ends() }, nil, function() eq(calendar("School ends early", "2027-01-29", "2027-01-30"), "01-29 08:00-11:00", "has it as its end") end)
  local function shift() return { title = "Early shift", about = { "Jonas" }, shift = "early", date = "2027-01-25", time_to = "12:00" } end
  reset()
  event(300, "Early shift", "2027-01-18", { owner = JONAS, kind = "shift", time = "06:00", time_to = "14:00" })
  local id = letter({ shift() })
  press(id, 1, "hours", "Only until 12:00")
  eq(select(2, save(id)), 200, "")
  local made = nil
  for _, row in ipairs(lib.rows) do if row.meta.date == "2027-01-25" then made = row end end
  eq(tostring(made.meta.time) .. " " .. tostring(made.description), "nil Until 12:00.", "a shift that has no other hours")
  reset()
  event(300, "Early shift", "2027-01-25", { owner = JONAS, kind = "shift" })
  there_and_back("a shift without hours", { shift() }, nil, function() eq(text(), "Until 12:00.", "one that is there") end)
end

do -- A day of the second stretch, and some first days of a camp.
  local function camp(more) return plus({ title = "Holiday camp", about = { "Theo" } }, more) end
  local function one() return camp({ date = "2027-02-01", ends_on = "2027-02-05", time = "09:00", time_to = "16:00" }) end
  local function two() return camp({ date = "2027-02-08", ends_on = "2027-02-12", time = "09:00", time_to = "16:00" }) end
  local function hub(last) reset() event(300, "Holiday camp", "2027-02-01", { owner = THEO, time = "09:00", time_to = "16:00", ends_on = last }) end
  local function text() return find("Holiday camp").description end
  for _, turned in ipairs({ false, true }) do
    hub("2027-02-12")
    local pool = camp({ date = "2027-02-10", bring = { "Swimming things" } })
    local id = letter(turned and { pool, two(), one() } or { one(), two(), pool })
    local entry = view_of(id).entries[turned and 1 or 3]
    eq(entry.does.what .. ": " .. entry.notices[1].text, "add: In the hub already: " .. q("Holiday camp") .. ", Theo. New: what to bring.", "the 10th is in the second week")
    there_and_back("a day of the second week", turned and { pool, two(), one() } or { one(), two(), pool }, nil, function() eq(text(), "Please bring: Swimming things (10 February)", "") end)
    hub("2027-02-05")
    local bike = camp({ date = "2027-02-01", ends_on = "2027-02-02", bring = { "Bike" } })
    there_and_back("the first two days", turned and { bike, one() } or { one(), bike }, nil, function()
      eq(text(), "Please bring: Bike (1 February to 2 February)", "are said of these days")
      eq(how_many("Holiday camp"), 1, "")
      eq(find("Holiday camp").meta.ends_on, "2027-02-05", "and the camp is as long as it was")
    end)
    -- The same in a letter that begins the camp.
    reset()
    there_and_back("a new camp and its first days", turned and { bike, one() } or { one(), bike }, nil, function()
      eq(how_many("Holiday camp"), 1, "one entry")
      eq(text(), "Please bring: Bike (1 February to 2 February)", "")
    end)
  end
  hub("2027-02-05")
  eq(view_of(letter({ camp({ date = "2027-02-01", ends_on = "2027-02-02", bring = { "Bike" } }) })).entries[1].open, "there", "by itself that is a question")
  -- A camp of which a day is off, whoever began it, and the same letter again.
  for off, left in pairs({ ["2027-02-01"] = "02-02 09:00-16:00, 02-03, 02-04, 02-05", ["2027-02-03"] = "02-01 09:00-16:00, 02-02, 02-04, 02-05", ["2027-02-05"] = "02-01 09:00-16:00, 02-02, 02-03, 02-04" }) do
    for _, new in ipairs({ false, true }) do
      if new then reset() else hub("2027-02-05") end
      there_and_back("without " .. off, { one(), camp({ date = off, cancelled = true }) }, nil, function()
        eq(calendar("Holiday camp", "2027-01-30", "2027-02-10"):gsub(" 09:00%-16:00", ""), left:gsub(" 09:00%-16:00", ""), off)
        local again = view_of(letter({ one(), camp({ date = off, cancelled = true }) }))
        eq(again.entries[1].does.what .. " " .. again.entries[2].does.what, "nothing nothing", off .. ": it is all there")
      end)
    end
  end
end

do -- Jobs in two stretches, and what changes twice.
  local function water(from, to) return { kind = "todo", title = "Water the plants", about = { "Theo" }, date = from, repeats = "weekly", repeats_until = to, time = "16:00" } end
  for _, turned in ipairs({ false, true }) do
    reset()
    todo(300, "Water the plants", "2027-01-05", { repeats = "weekly", time = "16:00", owner = THEO })
    local a, b = water("2027-01-05", "2027-02-09"), water("2027-03-02", "2027-03-30")
    there_and_back("a job in two stretches", turned and { b, a } or { a, b }, nil, function()
      eq(how_many("Water the plants"), 1, "stays one entry")
      local m = find("Water the plants").meta
      eq(tostring(m.skips) .. " " .. tostring(m.repeats_until), "2027-02-16, 2027-02-23 2027-03-30", "")
    end)
  end
  local function ball(more) return plus({ title = "Football", about = { "Theo" }, change = "for_good" }, more) end
  local function series() reset() event(300, "Football", "2027-01-05", { time = "16:00", location = "Hall 1", repeats = "weekly", owner = THEO }) end
  local function both() return { ball({ date = "2027-02-02", location = "Gym" }), ball({ date = "2027-03-02", location = "Hall 3" }) } end
  local want = "01-26 16:00 Hall 1, 02-02 16:00 Gym, 02-09 16:00 Gym, 02-16 16:00 Gym, 02-23 16:00 Gym, 03-02 16:00 Hall 3, 03-09 16:00 Hall 3"
  series()
  there_and_back("two changes", both(), nil, function()
    eq(calendar("Football", "2027-01-26", "2027-03-10"), want, "")
    local again = view_of(letter(both()))
    eq(again.entries[1].does.what .. " " .. again.entries[2].does.what, "nothing nothing", "read again, the first one is not about the time of the second")
  end)
  -- The second one is there already: the first does not take it back.
  series()
  eq(select(2, save(letter({ both()[2] }))), 200, "")
  eq(select(2, save(letter(both()))), 200, "")
  eq(calendar("Football", "2027-01-26", "2027-03-10"), want, "")
  -- The day it begins with was changed by itself: what is as it was goes along.
  series()
  eq(select(2, save(letter({ ball({ date = "2027-02-16", location = "Gym", change = "once" }) }))), 200, "")
  there_and_back("from a day that was changed", { ball({ date = "2027-02-16", time = "17:00", location = "Hall 5" }) }, nil, function(out)
    eq(calendar("Football", "2027-02-09", "2027-03-01"), "02-09 16:00 Hall 1, 02-16 17:00 Gym, 02-23 17:00 Hall 5", "")
    truthy(out.message:find("Tue 16 Feb as well.", 1, true), out.message)
  end)
  -- Of a change for some weeks only the days in them are told.
  series()
  eq(select(2, save(letter({ ball({ date = "2027-02-09", time = "18:00", change = "once" }), ball({ date = "2027-03-09", time = "18:00", change = "once" }) }))), 200, "")
  local out = save(letter({ ball({ date = "2027-02-02", repeats_until = "2027-02-23", location = "Gym" }) }))
  truthy(out.message:find("Tue 9 Feb as well.", 1, true), out.message)
  falsy(out.message:find("9 Mar", 1, true), out.message)
end

do -- Two people of one school, the new one first; and one instead of the other.
  local function person(name, more) return plus({ kind = "contact", save_as = "institution", title = "Oak School", company = "Oak School", person = name }, more) end
  local function hub() reset() group("institution", 400, "Oak School", { contact_person = "Ms Berg", phone = "030 1111111" }) end
  for _, turned in ipairs({ false, true }) do
    hub()
    local tal, berg = person("Mr Tal", { phone = "030 2222222" }), person("Ms Berg", { address = "Garden Road 1" })
    local id = letter(turned and { berg, tal } or { tal, berg })
    local view = view_of(id)
    local new, old = view.entries[turned and 2 or 1], view.entries[turned and 1 or 2]
    eq(old.does.what .. " " .. tostring(old.does.id), "fill 400", "hers is the one of the hub")
    eq(tostring(new.open) .. " " .. new.does.what, "nil new", "and he is a new one, without a question")
    eq(select(2, save(id)), 200, "")
    eq(W.find("group", 400).meta.contact_person .. " " .. W.find("group", 400).meta.phone .. " " .. tostring(W.find("group", 400).meta.address), "Ms Berg 030 1111111 Garden Road 1", "his number does not go over hers")
  end
  hub()
  local id = letter({ person("Mr Tal", { phone = "030 2222222" }) })
  local one = view_of(id).entries[1]
  eq(one.open .. ": " .. one.notices[1].text, "there: " .. q("Oak School") .. " in the hub is the one with Ms Berg. This is Mr Tal.", "")
  press(id, 1, "there", "Mr Tal instead of Ms Berg")
  eq(select(2, save(id)), 200, "")
  eq(W.find("group", 400).meta.contact_person .. " " .. W.find("group", 400).meta.phone, "Mr Tal 030 2222222", "")
end

do -- What is called off in the letter and ticked all the same is a new one; and two stretches are not there twice.
  local function ball(more) return plus({ title = "Football", about = { "Theo" } }, more) end
  reset()
  event(300, "Football", "2027-01-05", { owner = THEO, time = "16:00", repeats = "weekly" })
  local id = letter({ ball({ date = "2027-01-26", cancelled = true }), ball({ date = "2027-01-26", bring = { "Ball" } }) })
  eq(view_of(id).entries[2].ticked, false, "")
  change(id, { { n = 2, on = true } })
  local one = view_of(id).entries[2]
  eq(tostring(one.ticked) .. " " .. one.does.what, "true new", "the tick stands")
  reset()
  id = letter({ ball({ date = "2027-03-02", repeats = "weekly", repeats_until = "2027-03-30" }), ball({ date = "2027-01-05", repeats = "weekly", repeats_until = "2027-02-09" }) })
  eq(select(2, save(id)), 200, "")
  eq(#saved(id), 2, "")
  for _, line in ipairs(saved(id)) do falsy(line.text:find("twice", 1, true), "the second begins behind the first") end
end

do -- Both days of a block are called off, each by a line of its own: the first line cannot be taken back alone.
  local function camp(day) return { title = "Holiday camp", about = { "Theo" }, date = day, cancelled = true } end
  local function hub() reset() event(300, "Holiday camp", "2027-01-26", { owner = THEO, time = "09:00", ends_on = "2027-01-27" }) end
  hub()
  local before = dump()
  local id = letter({ camp("2027-01-26"), camp("2027-01-27") })
  eq(select(2, save(id)), 200, "")
  eq(how_many("Holiday camp"), 0, "")
  local out = undo(id, { only = 1 })
  eq(out.error, q("Holiday camp") .. ": Another line of this letter took the rest of it off. Take that back first.", "")
  eq(#saved(id), 2, "and it is not said to be undone")
  eq(undo(id, { only = 2 }).message, "Undone.", "")
  eq(calendar("Holiday camp", "2027-01-20", "2027-01-31"), "01-27 09:00", "")
  eq(undo(id, { only = 1 }).message, "Undone.", "")
  eq(dump(), before, "")
end

do -- The same paper photographed once more: it is there, and filed again only when she ticks it.
  local function again(entry, other)
    reset()
    local function one(more) local e = {} for k, v in pairs(entry) do e[k] = v end for k, v in pairs(more or {}) do e[k] = v end return { e } end
    eq(select(2, save(letter(one(), { files = 1 }))), 200, "")
    local before = dump()
    local id = letter(one(), { files = 1 })
    local view = view_of(id)
    eq(view.entries[1].does.what .. " " .. tostring(view.entries[1].ticked) .. " " .. tostring(view.there), "nothing false true", entry.kind .. " is there")
    eq(view.entries[1].notices[1].text:match("^In the hub already: ") ~= nil, true, "and it says so")
    eq(#view.entries[1].notices, 1, "and no to-do for what is due next")
    change(id, { { n = 1, on = true } })
    eq(select(2, save(id)), 200, "she wants it all the same")
    eq(dump() ~= before, true, "")
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, "")
    eq(view_of(letter(one(other), { files = 1 })).entries[1].does.what, "new", "another one is new")
  end
  again({ kind = "receipt", store = "Bakery", amount = 5.5, date = "2026-12-28" }, { amount = 7 })
  again({ kind = "receipt", store = "Bakery", date = "2026-12-28" }, { date = "2026-12-27" })
  again({ kind = "manual", product = "Kettle", model = "K 100" }, { model = "K 200" })
  again({ kind = "medical_record", record_kind = "vaccination", date = "2026-12-20", next_due = "2027-06-20", about = { "Theo" } }, { about = { "Lena" } })
  -- An ID of which no number could be read, and one that runs out on another day.
  reset()
  group("id_document", 80, "Passport Theo", { kind = "passport", number = "C01X", expires_on = "2031-01-01" }, { owner = THEO })
  local function passport(expires_on) return view_of(letter({ { kind = "id_document", document_kind = "passport", expires_on = expires_on, about = { "Theo" } } }, { files = 1 })).entries[1] end
  eq(passport("2031-01-01").does.what, "nothing", "")
  eq(passport().does.what, "nothing", "")
  eq(passport("2036-01-01").notices[1].text, "Takes the place of " .. q("Passport Theo") .. ", which runs out on 1 January 2031.", "")
end

do -- Two receipts of one day in one letter, on a photo each, are two.
  reset()
  local function bakery(amount, n) return { kind = "receipt", store = "Bakery", amount = amount, date = "2026-12-28", files = { n } } end
  local id = letter({ bakery(5, 1), bakery(5, 2) }, { files = 2 })
  eq(view_of(id).ticked, 2, "")
  eq(select(2, save(id)), 200, "")
  eq(#saved(id), 2, "")
end

do -- Both children swim on that day, and nobody's name is on the letter: each of them can be meant, or both.
  local function hub(time)
    reset()
    event(300, "Swimming", "2027-01-05", { owner = THEO, time = "16:00", repeats = "weekly" })
    event(301, "Swimming", "2027-01-05", { owner = LENA, time = time or "17:00", repeats = "weekly" })
  end
  local function off() return { { title = "Swimming", date = "2027-02-02", cancelled = true } } end
  local function answered(about) return letter(off(), { side = { about = about, answers = {} } }) end
  local function left() return calendar("Swimming", "2027-01-30", "2027-02-10") end
  hub()
  local before = dump()
  local id = letter(off())
  local note = view_of(id).entries[1].notices[1]
  eq(note.text, "On Tue 2 Feb the hub has " .. q("Swimming") .. ", 16:00, Theo and " .. q("Swimming") .. ", 17:00, Lena. Is it one of them?", "")
  local labels = {}
  for i, choice in ipairs(note.choices) do labels[i] = choice.label end
  eq(table.concat(labels, " | "), q("Swimming") .. ", 16:00, Theo | " .. q("Swimming") .. ", 17:00, Lena | Both | Neither | Leave it out", "")
  for label, after in pairs({ ["Both"] = "02-09 16:00, 02-09 17:00", [q("Swimming") .. ", 17:00, Lena"] = "02-02 16:00, 02-09 16:00, 02-09 17:00" }) do
    id = letter(off())
    press(id, 1, "old", label)
    local reading = reading_of(id)
    reading.side.about = {}
    N.save(env_of(), reading)
    eq(select(2, save(id)), 200, label)
    eq(left(), after, "")
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, "")
  end
  -- "Everyone" says that it is both.
  hub("16:00")
  id = answered("all")
  eq(view_of(id).entries[1].notices[1].text, "Called off: " .. q("Swimming") .. ", Theo, Tue 2 Feb; " .. q("Swimming") .. ", Lena, Tue 2 Feb.", "")
  eq(select(2, save(id)), 200, "")
  eq(left(), "02-09 16:00, 02-09 16:00", "")
end

do -- What changes for both children: an hour, a day, for good. Each keeps what is not said to change, and read again it is there.
  local function hub()
    reset()
    event(300, "Swimming", "2027-01-05", { owner = THEO, time = "16:00", repeats = "weekly" })
    event(301, "Swimming", "2027-01-05", { owner = LENA, time = "17:00", repeats = "weekly" })
  end
  local function both(more) return { plus({ title = "Swimming", date = "2027-02-02", about = { "Theo", "Lena" } }, more) } end
  for _, one in ipairs({
    { { time = "15:00", change = "once" }, "there", "02-02 15:00, 02-02 15:00, 02-09 16:00, 02-09 17:00" },
    { { location = "Lake", change = "once" }, "there", "02-02 16:00 Lake, 02-02 17:00 Lake, 02-09 16:00, 02-09 17:00" },
    { { old_date = "2027-02-02", date = "2027-02-04", change = "once" }, "old", "02-04 16:00, 02-04 17:00, 02-09 16:00, 02-09 17:00" },
    { { time = "15:00", change = "for_good", repeats = "weekly" }, "series", "02-02 15:00, 02-02 15:00, 02-09 15:00, 02-09 15:00" },
  }) do
    hub()
    local before = dump()
    local id = letter(both(one[1]))
    press(id, 1, one[2], "Both")
    eq(select(2, save(id)), 200, one[3])
    eq(calendar("Swimming", "2027-01-30", "2027-02-10"), one[3], "")
    eq(view_of(letter(both(one[1]))).entries[1].does.what, "nothing", "read again it is there")
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, "")
  end
  hub()
  local id = letter(both({ time = "15:00", change = "for_good", repeats = "weekly" }))
  local labels = {}
  for i, choice in ipairs(view_of(id).entries[1].notices[1].choices) do labels[i] = choice.label end
  eq(labels[1] .. " | " .. labels[2], q("Swimming") .. ", Theo, every Tue 16:00 | " .. q("Swimming") .. ", Lena, every Tue 17:00", "whose it is stands there")
end

-- An entry with other fields, and without those that are NIL.
local NIL = {}
local function mix(entry, more)
  for key, value in pairs(more or {}) do if value == NIL then entry[key] = nil else entry[key] = value end end
  return entry
end

do -- "Holiday care from 29 March to 9 April, not on 5 April": the days that something of several days leaves out.
  local function care(more) return mix({ title = "Holiday care", about = { "Theo" }, date = "2027-03-29", ends_on = "2027-04-02", time = "08:00", time_to = "16:00" }, more) end
  local function days() return calendar("Holiday care", "2027-03-22", "2027-04-20") end
  local ALL = "03-29 08:00-16:00, 03-30 08:00-16:00, 03-31 08:00-16:00, 04-01 08:00-16:00, 04-02 08:00-16:00"
  local LEFT = "03-29 08:00-16:00, 03-31 08:00-16:00, 04-01 08:00-16:00, 04-02 08:00-16:00"
  -- New: each part is an entry with its hours, and read again it is all there.
  local function new(entries, left, text)
    reset()
    local before = dump()
    local id = letter(entries())
    eq(select(2, save(id)), 200, text)
    eq(days(), left, text)
    local again = view_of(letter(entries()))
    for i, one in ipairs(again.entries) do eq(one.does.what, "nothing", text .. ": there again, " .. i) end
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, "")
  end
  new(function() return { care({ not_on = { "2027-03-30" } }) } end, LEFT, "a day in the middle")
  new(function() return { care({ not_on = { "2027-03-29", "2027-04-02" } }) } end, "03-30 08:00-16:00, 03-31 08:00-16:00, 04-01 08:00-16:00", "the first and the last")
  new(function() return { care({ not_on = { "2027-03-30" } }), care({ date = "2027-03-31", ends_on = NIL, time = NIL, time_to = NIL, bring = { "Boots" } }) } end, LEFT, "and what one day needs")
  new(function() return { care({ date = "2027-03-29", ends_on = "2027-03-31", repeats = "weekly", repeats_until = "2027-04-14", not_on = { "2027-04-06" } }) } end,
    "03-29 08:00-16:00, 03-30 08:00-16:00, 03-31 08:00-16:00, 04-05 08:00-16:00, 04-07 08:00-16:00, 04-12 08:00-16:00, 04-13 08:00-16:00, 04-14 08:00-16:00", "a block that comes every week")
  new(function() return { care({ shift = "early", about = { "Jonas" }, not_on = { "2027-03-31" } }) } end, "03-29 08:00-16:00, 03-30 08:00-16:00, 04-01 08:00-16:00, 04-02 08:00-16:00", "a shift")
  -- The hub has all of these days: it says which one the letter leaves out, and takes it off.
  reset()
  event(300, "Holiday care", "2027-03-29", { owner = THEO, time = "08:00", time_to = "16:00", ends_on = "2027-04-02" })
  local before = dump()
  local id = letter({ care({ not_on = { "2027-03-30" } }) })
  local said = nil
  for _, note in ipairs(view_of(id).entries[1].notices) do if note.key == "days" then said = note.text end end
  eq(said, q("Holiday care") .. " is there on 30 March as well, and the letter leaves that day out.", "")
  eq(select(2, save(id)), 200, "")
  eq(days(), LEFT, "")
  eq(W.find("group", 300).meta.time_to, "16:00", "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
  id = letter({ care({ not_on = { "2027-03-30" } }) })
  press(id, 1, "days", "Leave it")
  eq(view_of(id).entries[1].does.what, "nothing", "and it may stay")
  eq(days(), ALL, "")
  -- No day is left.
  reset()
  id = letter({ care({ ends_on = "2027-03-30", not_on = { "2027-03-29", "2027-03-30" } }) })
  eq(select(2, save(id)), 400, "")
end

do -- "Tuesdays until 16 March", and the last day stands in both fields: it is no block of days.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, date = "2027-02-16", time = "16:00" }, more) end
  reset()
  local before = dump()
  local id = letter({ ball({ repeats = "weekly", ends_on = "2027-03-16", repeats_until = "2027-03-16" }) })
  eq(select(2, save(id)), 200, "")
  eq(calendar("Football", "2027-02-10", "2027-04-10"), "02-16 16:00, 02-23 16:00, 03-02 16:00, 03-09 16:00, 03-16 16:00", "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
  -- Without a rhythm the last day is not kept, and it says so.
  id = letter({ ball({ repeats_until = "2027-03-31" }) })
  local one = view_of(id).entries[1]
  eq(one.notices[1].text, "“Until 31 March” is not kept: the letter does not say how often it comes. Fill in “Repeats” if it does.", "")
  eq(R.KIND.event.field.repeats.label, "Repeats", "the field has that name")
end

do -- One series ends, and one of that name begins again, with changes of its own: they go to the new one, each once.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, change = "for_good" }, more) end
  for text, one in pairs({
    ["a day"] = { { date = "2027-02-23", time = "18:00", change = "once" }, "02-16 17:00, 02-23 18:00, 03-02 17:00, 03-09 17:00" },
    ["a day that moves"] = { { old_date = "2027-02-23", date = "2027-02-25", change = "once" }, "02-16 17:00, 02-25 17:00, 03-02 17:00, 03-09 17:00" },
    ["from then on"] = { { date = "2027-03-02", time = "18:00" }, "02-16 17:00, 02-23 17:00, 03-02 18:00, 03-09 18:00" },
  }) do
    local function entries()
      return { ball({ repeats_until = "2027-01-26" }), ball({ date = "2027-02-16", repeats = "weekly", time = "17:00", change = NIL }), ball(one[1]) }
    end
    reset()
    event(300, "Football", "2027-01-05", { owner = THEO, time = "16:00", repeats = "weekly" })
    local before = dump()
    local id = letter(entries())
    eq(select(2, save(id)), 200, text)
    eq(calendar("Football", "2027-01-25", "2027-03-15"), "01-26 16:00, " .. one[2], text)
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, "")
  end
end

do -- From Tuesdays to Mondays, back to Tuesdays, and then at another hour: all of it is there when the letter is read again.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, repeats = "weekly" }, more) end
  local function entries()
    return {
      ball({ date = "2027-02-01", weekday = "monday", time = "16:00", change = "for_good" }),
      ball({ date = "2027-02-23", weekday = "tuesday", place = "Hall 1", change = "for_good" }),
      ball({ date = "2027-03-09", weekday = "tuesday", place = "Gym", time = "18:00" }),
    }
  end
  reset()
  event(300, "Football", "2026-11-03", { owner = THEO, time = "16:00", place = "Hall 1", repeats = "weekly" })
  local id = letter(entries())
  for i = 1, 2 do press(id, i, "series", "From then on") end
  eq(select(2, save(id)), 200, "")
  local text = calendar("Football", "2027-01-25", "2027-03-17")
  eq(text, "01-26 16:00, 02-01 16:00, 02-08 16:00, 02-15 16:00, 02-23 16:00, 03-02 16:00, 03-09 18:00, 03-16 18:00", "")
  for i, one in ipairs(view_of(letter(entries())).entries) do eq(one.does.what, "nothing", "it is all there, " .. i) end
end

do -- A course that goes on at another hour from a day on: its end is that of the later part, and the hour of that stays.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, date = "2027-02-16", time = "16:00", repeats = "weekly" }, more) end
  local later = { date = "2027-03-02", time = "17:00", repeats = NIL, change = "for_good" }
  local function days() return calendar("Football", "2027-02-10", "2027-04-10") end
  local function hub() reset() eq(select(2, save(letter({ ball({ repeats_until = "2027-03-16" }), ball(later) }))), 200, "") end
  hub()
  eq(days(), "02-16 16:00, 02-23 16:00, 03-02 17:00, 03-09 17:00, 03-16 17:00", "")
  for i, one in ipairs(view_of(letter({ ball({ repeats_until = "2027-03-16" }), ball(later) })).entries) do eq(one.does.what, "nothing", "it is all there, " .. i) end
  eq(view_of(letter({ ball({ repeats_until = "2027-03-16" }) })).entries[1].does.what, "nothing", "")
  for _, entries in ipairs({ { ball({ repeats_until = "2027-03-30" }) }, { ball({ repeats_until = "2027-03-30" }), ball(later) } }) do
    hub()
    eq(select(2, save(letter(entries))), 200, "")
    eq(days(), "02-16 16:00, 02-23 16:00, 03-02 17:00, 03-09 17:00, 03-16 17:00, 03-23 17:00, 03-30 17:00", "two weeks more")
  end
end

do -- Two changes for good, of which the first is about one day only: read again both are there.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, change = "for_good" }, more) end
  local function entries()
    return { ball({ date = "2027-01-12", location = "Hall 5" }), ball({ date = "2027-01-19", location = "Hall 6" }), ball({ date = "2027-01-12", time = "19:00", change = "once" }) }
  end
  reset()
  event(300, "Football", "2027-01-05", { owner = THEO, time = "16:00", location = "Hall 1", repeats = "weekly" })
  local before = dump()
  local id = letter(entries())
  eq(select(2, save(id)), 200, "")
  eq(calendar("Football", "2027-01-10", "2027-01-30"), "01-12 19:00 Hall 5, 01-19 16:00 Hall 6, 01-26 16:00 Hall 6", "")
  for i, one in ipairs(view_of(letter(entries())).entries) do eq(one.does.what, "nothing", "there again, " .. i) end
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
  -- That day is off, and the second change says only the hour: the hall is that of the first.
  local function hour() return { ball({ date = "2027-01-12", location = "Hall 5" }), ball({ date = "2027-01-19", time = "17:30" }) } end
  reset()
  event(300, "Football", "2027-01-05", { owner = THEO, time = "16:00", location = "Hall 1", repeats = "weekly", skips = "2027-01-12" })
  eq(select(2, save(letter(hour()))), 200, "")
  eq(calendar("Football", "2027-01-10", "2027-01-30"), "01-19 17:30 Hall 5, 01-26 17:30 Hall 5", "")
end

do -- The letter has a week from which the hub has taken a day out before, and says something of its Monday.
  local function care(more) return mix({ title = "Holiday care", about = { "Theo" }, date = "2027-02-01" }, more) end
  reset()
  event(300, "Holiday care", "2027-02-01", { owner = THEO, time = "08:00", time_to = "16:00", location = "School", ends_on = "2027-02-03" })
  event(301, "Holiday care", "2027-02-05", { owner = THEO, time = "08:00", time_to = "16:00", location = "School" })
  local id = letter({ care({ ends_on = "2027-02-05", time = "08:00", time_to = "16:00" }), care({ time = "09:30" }), care({ date = "2027-02-04", cancelled = true }) })
  local one = view_of(id).entries[2]
  eq(one.does.what .. " " .. tostring(one.does.item and one.does.item.id), "add 300", "it is about that Monday, and no second entry")
  -- No hour in the hub, and one of the letter for the first of these days: for all of them, or only that one?
  reset()
  event(300, "Holiday care", "2027-02-01", { owner = THEO, ends_on = "2027-02-03" })
  id = letter({ care({ time = "10:00" }) })
  one = view_of(id).entries[1]
  eq(one.open, "there", "she is asked")
  press(id, 1, "there", "Only Mon 1 Feb")
  eq(select(2, save(id)), 200, "")
  falsy(W.find("group", 300).meta.time, "the other days have no hour")
end

do -- "The camp goes on until the 9th now", and on the 8th bring a bike: that day is one of it by then.
  local function care(more) return mix({ title = "Holiday care", about = { "Theo" }, date = "2027-02-01" }, more) end
  local function entries() return { care({ ends_on = "2027-02-09" }), care({ date = "2027-02-08", bring = { "Bike" } }) } end
  reset()
  event(300, "Holiday care", "2027-02-01", { owner = THEO, time = "08:00", ends_on = "2027-02-05" })
  local before = dump()
  local id = letter(entries())
  eq(select(2, save(id)), 200, "")
  eq(how_many("Holiday care"), 1, "no second one")
  eq(calendar("Holiday care", "2027-02-08", "2027-02-20"), "02-08 08:00, 02-09 08:00", "")
  truthy(tostring(W.find("group", 300).description):find("Bike", 1, true), "")
  for i, one in ipairs(view_of(letter(entries())).entries) do eq(one.does.what, "nothing", "there again, " .. i) end
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
end

do -- A second contract with one company is no new version of the first.
  local function policy(more) return mix({ kind = "contract", provider = "Example Insurance", contract_kind = "insurance", amount = 9.9, starts_on = "2025-07-01", details = "Household insurance" }, more) end
  local function look(more)
    reset()
    eq(select(2, save(letter({ policy() }, { files = 1 }))), 200, "")
    return view_of(letter({ policy(more) }, { files = 1 })).entries[1]
  end
  local one = look({ amount = 6.5, starts_on = "2027-02-01", details = "Liability insurance" })
  eq(one.open .. ": " .. one.notices[1].text, "there: Is this your " .. q("Example Insurance") .. "?", "she is asked")
  eq(look({ amount = 10.9, starts_on = "2027-02-01" }).does.what, "fill", "a new price from a day on is the one that is there")
  eq(look({ amount = 10.9, starts_on = "2027-02-01", details = NIL }).does.what, "fill", "")
  eq(look().does.what, "nothing", "")
end

do -- "Ms Berg" says less than the name that is there.
  local function name(hers, printed)
    reset()
    group("institution", 400, "Oak School", { contact_person = hers, phone = "030 1234567" })
    local id = letter({ { kind = "contact", company = "Oak School", person = printed, phone = "030 1234567" } })
    eq(select(2, save(id)), 200, "")
    return W.find("group", 400).meta.contact_person
  end
  eq(name("Anna Berg", "Ms Berg"), "Anna Berg", "")
  eq(name("Ms Berg", "Anna Berg"), "Anna Berg", "")
end

do -- A change that goes back later on: in hall 2 from 2 February, and in hall 1 again from 2 March.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, change = "for_good" }, more) end
  local function hub() reset() event(300, "Football", "2027-01-05", { owner = THEO, time = "16:00", location = "Hall 1", repeats = "weekly" }) end
  local function there_and_there_again(what, entries, want)
    hub()
    local before = dump()
    local id = letter(entries())
    eq(select(2, save(id)), 200, what)
    eq(calendar("Football", "2027-01-24", "2027-03-14"), want, what)
    for i, one in ipairs(view_of(letter(entries())).entries) do eq(one.does.what, "nothing", what .. ", read again, " .. i) end
    eq(undo(id).message, "Undone.", what)
    eq(dump(), before, what)
  end
  there_and_there_again("the hall", function() return { ball({ date = "2027-02-02", location = "Hall 2" }), ball({ date = "2027-03-02", location = "Hall 1" }) } end,
    "01-26 16:00 Hall 1, 02-02 16:00 Hall 2, 02-09 16:00 Hall 2, 02-16 16:00 Hall 2, 02-23 16:00 Hall 2, 03-02 16:00 Hall 1, 03-09 16:00 Hall 1")
  there_and_there_again("the hour", function() return { ball({ date = "2027-02-23", time = "18:30" }), ball({ date = "2027-03-02", time = "16:00" }) } end,
    "01-26 16:00 Hall 1, 02-02 16:00 Hall 1, 02-09 16:00 Hall 1, 02-16 16:00 Hall 1, 02-23 18:30 Hall 1, 03-02 16:00 Hall 1, 03-09 16:00 Hall 1")
  there_and_there_again("listed as every Tuesday", function() return { ball({ date = "2027-02-23", time = "18:30" }), ball({ date = "2027-03-02", time = "16:00", repeats = "weekly", change = NIL }) } end,
    "01-26 16:00 Hall 1, 02-02 16:00 Hall 1, 02-09 16:00 Hall 1, 02-16 16:00 Hall 1, 02-23 18:30 Hall 1, 03-02 16:00 Hall 1, 03-09 16:00 Hall 1")
end

do -- Theo's and Lena's are two entries that are the same but for whose they are.
  local both = { "Theo", "Lena" }
  local function two(name, date, more)
    reset()
    for i, id in ipairs({ THEO, LENA }) do
      local one = H.deep_copy(more or {})
      one.owner = id
      event(300 + i, name, date, one)
    end
  end
  local function hours() return tostring(W.find("group", 301).meta.time) .. " " .. tostring(W.find("group", 302).meta.time) end
  for _, who in ipairs({ "Theo", "Lena" }) do
    two("Swimming", "2027-01-12", { repeats = "weekly", time = "16:00" })
    local id = letter({ { title = "Swimming", about = both, date = "2027-02-09", change = "for_good", time = "17:00" } })
    press(id, 1, "series", q("Swimming") .. ", " .. who .. ", every Tue 16:00")
    eq(select(2, save(id)), 200, "")
    eq(hours(), who == "Theo" and "17:00 16:00" or "16:00 17:00", who .. "'s is changed, and not the other one")
  end
  -- "Not on 5 April", for both.
  local function care(more) return mix({ title = "Holiday care", about = both, date = "2027-03-29", ends_on = "2027-04-09", not_on = { "2027-04-05" }, time = "08:00", time_to = "16:00" }, more) end
  for _, about in ipairs({ both, "all" }) do
    two("Holiday care", "2027-03-29", { ends_on = "2027-04-09", time = "08:00", time_to = "16:00" })
    local before = dump()
    local id = letter({ care({ about = about }) })
    eq(select(2, save(id)), 200, "")
    eq(calendar("Holiday care", "2027-04-04", "2027-04-06"), "04-04 08:00-16:00, 04-04 08:00-16:00, 04-06 08:00-16:00, 04-06 08:00-16:00", "it is off for both")
    eq(view_of(letter({ care({ about = about }) })).entries[1].does.what, "nothing", "")
    eq(undo(id).message, "Undone.", "")
    eq(dump(), before, "")
  end
  two("Holiday care", "2027-03-29", { ends_on = "2027-04-09" })
  local before = dump()
  local id = letter({ care() })
  press(id, 1, "there", "Both")
  eq(select(2, save(id)), 200, "")
  eq(calendar("Holiday care", "2027-04-04", "2027-04-06"), "04-04 08:00-16:00, 04-04 08:00-16:00, 04-06 08:00-16:00, 04-06 08:00-16:00", "the hours are new on all days, also behind the one that is off")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
  two("Swimming", "2027-01-12", { repeats = "weekly", time = "16:00" })
  id = letter({ { title = "Swimming", about = both, date = "2027-01-12", repeats = "weekly", time = "16:00", not_on = { "2027-02-09" } } })
  eq(select(2, save(id)), 200, "")
  eq(calendar("Swimming", "2027-02-02", "2027-02-17"), "02-02 16:00, 02-02 16:00, 02-16 16:00, 02-16 16:00", "every week, too")
  -- The hub has it for Theo only.
  for _, repeats in ipairs({ "weekly", NIL }) do
    local function trip() return mix({ title = "Museum trip", about = both, date = "2027-01-15", time = "08:00" }, { repeats = repeats }) end
    reset()
    event(300, "Museum trip", "2027-01-15", { owner = THEO, time = "08:00", repeats = repeats ~= NIL and repeats or nil })
    id = letter({ trip() })
    local one, note = view_of(id).entries[1], nil
    for _, it in ipairs(one.notices) do if it.key == "who_has_it" then note = it end end
    eq(tostring(one.ticked) .. " " .. note.text, "false In the hub it is for Theo only, and the letter is for Lena as well.", "she is told")
    press(id, 1, "who_has_it", "Add it for Lena")
    eq(select(2, save(id)), 200, "")
    eq(how_many("Museum trip"), 2, "")
    eq(lib.rows[#lib.rows].ownerId, LENA, "")
    eq(view_of(letter({ trip() })).entries[1].does.what, "nothing", "both have it now")
    eq(#view_of(letter({ trip() })).entries[1].notices, 1, "and nothing is asked")
  end
end

do -- A camp whose days change, and one of them is off as well.
  local function care(more) return mix({ title = "Holiday care", about = { "Theo" }, date = "2027-02-01", ends_on = "2027-02-10", not_on = { "2027-02-05" } }, more) end
  local function camp(what, from, to, entries, want)
    reset()
    event(300, "Holiday care", from, { owner = THEO, ends_on = to })
    local before = dump()
    local id = letter(entries())
    eq(select(2, save(id)), 200, what)
    eq(calendar("Holiday care", "2027-01-20", "2027-02-28"), want, what)
    for i, one in ipairs(view_of(letter(entries())).entries) do eq(one.does.what, "nothing", what .. ", read again, " .. i) end
    eq(undo(id).message, "Undone.", what)
    eq(dump(), before, what)
  end
  local ten = "02-01, 02-02, 02-03, 02-04, 02-06, 02-07, 02-08, 02-09, 02-10"
  camp("it ends sooner", "2027-02-01", "2027-02-12", function() return { care() } end, ten)
  camp("it goes on for longer", "2027-02-01", "2027-02-08", function() return { care() } end, ten)
  camp("it begins sooner", "2027-02-03", "2027-02-10", function() return { care() } end, ten)
  camp("it has moved", "2027-01-20", "2027-01-29", function() return { care({ old_date = "2027-01-20" }) } end, ten)
  camp("it goes on for longer, and the first day is off", "2027-02-01", "2027-02-04", function() return { care({ change = "once", not_on = { "2027-02-01" }, ends_on = "2027-02-05" }) } end, "02-02, 02-03, 02-04, 02-05")
  camp("the day is called off in an entry of its own", "2027-02-01", "2027-02-12", function() return { care({ not_on = NIL }), { title = "Holiday care", about = { "Theo" }, date = "2027-02-05", cancelled = true } } end, ten)
  camp("the first day is", "2027-02-01", "2027-02-12", function() return { care({ not_on = NIL }), { title = "Holiday care", about = { "Theo" }, date = "2027-02-01", cancelled = true } } end,
    "02-02, 02-03, 02-04, 02-05, 02-06, 02-07, 02-08, 02-09, 02-10")
  -- That day is off in the hub already, and what is left behind it ends sooner.
  reset()
  event(300, "Holiday care", "2027-02-01", { owner = THEO, ends_on = "2027-02-04" })
  event(301, "Holiday care", "2027-02-06", { owner = THEO, ends_on = "2027-02-12" })
  eq(select(2, save(letter({ care() }))), 200, "")
  eq(calendar("Holiday care", "2027-01-20", "2027-02-28"), ten, "the last part of it ends then")
  -- "Until the 10th", and the 11th is called off: that is one and the same.
  reset()
  event(300, "Holiday care", "2027-02-01", { owner = THEO, ends_on = "2027-02-12" })
  eq(select(2, save(letter({ care({ not_on = NIL }), { title = "Holiday care", about = { "Theo" }, date = "2027-02-11", cancelled = true } }))), 200, "")
  eq(calendar("Holiday care", "2027-02-09", "2027-02-28"), "02-09, 02-10", "")
  -- The camp itself stands behind what the letter says of it.
  reset()
  eq(select(2, save(letter({ { title = "Holiday care", about = { "Theo" }, date = "2027-02-02", change = "once", repeats_until = "2027-02-10", location = "Gym" }, care({ not_on = NIL, ends_on = "2027-02-04" }) }))), 200, "")
  eq(calendar("Holiday care", "2027-02-03", "2027-02-28"), "02-03 Gym, 02-04 Gym, 02-05 Gym, 02-06 Gym, 02-07 Gym, 02-08 Gym, 02-09 Gym, 02-10 Gym", "")
  -- Theo's ends before that day, and Lena's does not.
  reset()
  for i, who in ipairs({ THEO, LENA }) do event(300 + i, "Holiday care", "2027-02-01", { owner = who, ends_on = "2027-02-12" }) end
  local id = letter({ care({ not_on = NIL, ends_on = "2027-02-09" }), { title = "Holiday care", about = { "Theo", "Lena" }, date = "2027-02-11", cancelled = true } })
  eq(select(2, save(id)), 200, "")
  eq(calendar("Holiday care", "2027-02-09", "2027-02-28"), "02-09, 02-09, 02-10, 02-12", "hers is off all the same")
end

do -- A shift that comes every week.
  local function shift(more) return mix({ title = "Early shift", shift = "early", about = { "Jonas" }, date = "2027-02-01", ends_on = "2027-02-05", repeats = "weekly", repeats_until = "2027-02-12", time = "06:00", time_to = "14:00" }, more) end
  local function weeks(what, more, want, setup)
    reset()
    if setup then setup() end
    local before = dump()
    local id = letter({ shift(more) })
    eq(select(2, save(id)), 200, what)
    eq((calendar("Early shift", "2027-02-01", "2027-02-28"):gsub(" 06:00%-14:00", "")), want, what)
    eq(view_of(letter({ shift(more) })).entries[1].does.what, "nothing", what .. ", read again")
    eq(undo(id).message, "Undone.", what)
    eq(dump(), before, what)
  end
  weeks("a day of the first week is off", { not_on = { "2027-02-03" } }, "02-01, 02-02, 02-04, 02-05, 02-08, 02-09, 02-10, 02-11, 02-12")
  weeks("the first day", { not_on = { "2027-02-01", "2027-02-10" } }, "02-02, 02-03, 02-04, 02-05, 02-08, 02-09, 02-11, 02-12")
  weeks("one day a week, and the first one is off", { ends_on = NIL, not_on = { "2027-02-01" }, repeats_until = "2027-02-15" }, "02-08, 02-15")
  weeks("every day, and the first one is off", { ends_on = NIL, repeats = "daily", not_on = { "2027-02-01" }, repeats_until = "2027-02-04" }, "02-02, 02-03, 02-04")
  weeks("all of the first week", { not_on = { "2027-02-01", "2027-02-02", "2027-02-03", "2027-02-04", "2027-02-05" } }, "02-08, 02-09, 02-10, 02-11, 02-12")
  weeks("Saturdays, and the last one is in both fields", { date = "2027-02-06", ends_on = "2027-02-27", repeats_until = "2027-02-27" }, "02-06, 02-13, 02-20, 02-27")
  weeks("Saturdays, and the last one stands as the end", { date = "2027-02-06", ends_on = "2027-02-27", repeats_until = NIL, not_on = { "2027-02-13" } }, "02-06, 02-20, 02-27")
  local function one(date, more) return function() event(300, "Early shift", date, mix({ kind = "shift", owner = JONAS, time = "06:00", time_to = "14:00" }, more or {})) end end
  weeks("one of the days is there", {}, "02-01, 02-02, 02-03, 02-04, 02-05, 02-08, 02-09, 02-10, 02-11, 02-12", one("2027-02-02"))
  weeks("the first week is there", {}, "02-01, 02-02, 02-03, 02-04, 02-05, 02-08, 02-09, 02-10, 02-11, 02-12", one("2027-02-01", { ends_on = "2027-02-05" }))
  weeks("the first Saturday is there", { date = "2027-02-06", ends_on = NIL, repeats_until = "2027-02-20" }, "02-06, 02-13, 02-20", one("2027-02-06"))
  -- And one of which the AI does not say that it is a shift.
  reset()
  local function plain() return { title = "Early shift", about = { "Jonas" }, date = "2027-02-01", time = "06:00", time_to = "14:00" } end
  eq(select(2, save(letter({ plain() }))), 200, "")
  eq(view_of(letter({ plain() })).entries[1].does.what, "nothing", "it is there")
end

do -- A course that is at another hour since 16 February, and the letter says something of all of it.
  local function course(more) return mix({ title = "Football", about = { "Theo" }, date = "2027-01-12", repeats = "weekly", repeats_until = "2027-03-09", time = "16:00" }, more) end
  local function later(more) return mix({ title = "Football", about = { "Theo" }, date = "2027-02-16", change = "for_good", time = "17:00" }, more) end
  local function look(what, entries, want)
    reset()
    eq(select(2, save(letter({ course(), later() }))), 200, "")
    local before = dump()
    local id = letter(entries())
    eq(select(2, save(id)), 200, what)
    eq(calendar("Football", "2027-02-02", "2027-03-20"), want, what)
    for i, one in ipairs(view_of(letter(entries())).entries) do eq(one.does.what, "nothing", what .. ", read again, " .. i) end
    eq(undo(id).message, "Undone.", what)
    eq(dump(), before, what)
  end
  for _, all in ipairs({ true, false }) do
    look("off on two days", function() return { course({ not_on = { "2027-02-09", "2027-03-02" } }), all and later() or nil } end, "02-02 16:00, 02-16 17:00, 02-23 17:00, 03-09 17:00")
    look("in a hall", function() return { course({ location = "Hall 2" }), all and later() or nil } end,
      "02-02 16:00 Hall 2, 02-09 16:00 Hall 2, 02-16 17:00 Hall 2, 02-23 17:00 Hall 2, 03-02 17:00 Hall 2, 03-09 17:00 Hall 2")
  end
  look("the later part is somewhere else", function() return { course({ location = "Hall 2" }), later({ location = "Hall 3" }) } end,
    "02-02 16:00 Hall 2, 02-09 16:00 Hall 2, 02-16 17:00 Hall 3, 02-23 17:00 Hall 3, 03-02 17:00 Hall 3, 03-09 17:00 Hall 3")
  -- Another hour for all of it, and the later line is only about the hall.
  reset()
  eq(select(2, save(letter({ course({ location = "Gym" }), later({ time = NIL, location = "Hall 2" }) }))), 200, "")
  local id = letter({ course({ location = "Gym", time = "14:00" }), later({ time = NIL, location = "Hall 2" }) })
  press(id, 1, "series", "Instead")
  eq(select(2, save(id)), 200, "")
  eq(calendar("Football", "2027-02-02", "2027-02-24"), "02-02 14:00 Gym, 02-09 14:00 Gym, 02-16 14:00 Hall 2, 02-23 14:00 Hall 2", "")
end

do -- Two insurances of one company that say little, and two vaccinations on one day.
  local function policy(more) return mix({ kind = "contract", provider = "Example Insurance", contract_kind = "insurance", amount = 60, ends_on = "2027-06-01" }, more) end
  local function look(first, second)
    reset()
    eq(select(2, save(letter({ first }, { files = 1 }))), 200, "")
    return view_of(letter({ second }, { files = 1 })).entries[1]
  end
  eq(look(policy(), policy({ amount = 90, ends_on = "2027-09-01" })).open, "there", "another price and another last day")
  eq(look(policy({ starts_on = "2027-01-01", details = "Liability insurance" }), policy({ starts_on = "2027-01-01", amount = 90, details = "Household insurance" })).open, "there", "of the same day")
  eq(look(policy(), policy({ amount = 65, ends_on = "2028-06-01" })).does.what, "fill", "the next term of the same one")
  eq(look(policy({ customer_number = "K 77" }), policy({ customer_number = "K77", amount = 90, ends_on = "2027-09-01" })).does.what, "fill", "the same customer number")
  local function shot(more) return mix({ kind = "medical_record", record_kind = "vaccination", date = "2026-12-10", provider = "Dr Example", about = { "Theo" }, next_due = "2027-06-10" }, more) end
  eq(look(shot(), shot()).does.what, "nothing", "")
  eq(look(shot(), shot({ next_due = "2027-03-10" })).open, "there", "it may be another one, with a reminder of its own")
end

do -- A day that was changed for one time, in the first part of a course that is somewhere else later on.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, date = "2027-01-12" }, more) end
  reset()
  eq(select(2, save(letter({ ball({ repeats = "weekly", time = "16:00", location = "Hall 1" }), ball({ date = "2027-02-02", change = "for_good", time = "15:00", location = "Hall 2" }), ball({ date = "2027-02-09", change = "for_good", time = "17:00" }),
    ball({ date = "2027-01-19", change = "once", time = "19:15" }) }))), 200, "")
  local before = dump()
  local id = letter({ ball({ change = "for_good", location = "Gym" }) })
  eq(select(2, save(id)), 200, "")
  eq(calendar("Football", "2027-01-10", "2027-02-10"), "01-12 16:00 Gym, 01-19 19:15 Gym, 01-26 16:00 Gym, 02-02 15:00 Gym, 02-09 17:00 Gym", "the new place is for that day, too")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
end

do -- The same where the hub has no place for that part, and one for the later part.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, date = "2027-01-12" }, more) end
  reset()
  eq(select(2, save(letter({ ball({ repeats = "weekly", time = "16:00" }), ball({ date = "2027-02-02", change = "for_good", time = "15:00" }), ball({ date = "2027-01-19", change = "once", time = "19:15" }),
    ball({ date = "2027-02-09", change = "once", time = "19:15" }) }))), 200, "")
  local before = dump()
  local id = letter({ ball({ repeats = "weekly", repeats_until = "2027-01-26", time = "16:00", location = "Gym" }), ball({ date = "2027-02-02", time = "15:00", repeats = "weekly", location = "Hall 2" }) })
  for i, one in ipairs(view_of(id).entries) do if one.open then press(id, i, one.open, "Leave it") end end
  eq(select(2, save(id)), 200, "")
  eq(calendar("Football", "2027-01-10", "2027-02-10"), "01-12 16:00 Gym, 01-19 19:15 Gym, 01-26 16:00 Gym, 02-02 15:00 Hall 2, 02-09 19:15 Hall 2", "each in the place of its part")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
end

do -- Read again with another hour for the first part, and all days of the second part are off or changed for one time: nothing is left of that change.
  local function ball(more) return mix({ title = "Football", about = { "Theo" }, date = "2027-01-15" }, more) end
  local function entries(hour)
    return { ball({ repeats = "weekly", repeats_until = "2027-03-12", time = hour, location = "Hall 1", not_on = { "2027-02-05" } }), ball({ date = "2027-02-05", change = "for_good", time = "16:00" }),
      ball({ date = "2027-02-19", change = "for_good", time = "15:00" }), ball({ date = "2027-02-12", change = "once", time = "19:15" }) }
  end
  reset()
  eq(select(2, save(letter(entries("17:00")))), 200, "")
  local id = letter(entries("14:00"))
  press(id, 1, "series", "Instead")
  eq(select(2, save(id)), 200, "")
  eq(calendar("Football", "2027-01-15", "2027-03-20"), "01-15 14:00 Hall 1, 01-22 14:00 Hall 1, 01-29 14:00 Hall 1, 02-12 19:15 Hall 1, 02-19 15:00 Hall 1, 02-26 15:00 Hall 1, 03-05 15:00 Hall 1, 03-12 15:00 Hall 1", "")
end

do -- Theo's swimming, and the hub has one of that name for Jonas: he may take him there, or swim himself.
  local function look(entry, more)
    reset()
    event(300, "Swimming", "2027-01-05", { owner = JONAS, time = "16:00", repeats = "weekly" })
    if more then event(301, "Swimming", "2027-01-05", { owner = THEO, time = "16:00", repeats = "weekly" }) end
    return view_of(letter({ mix({ title = "Swimming", about = { "Theo" }, change = "for_good" }, entry) })).entries[1]
  end
  local ends, later = { repeats_until = "2027-02-09" }, { date = "2027-02-09", time = "17:00" }
  local one = look(ends)
  eq(one.open .. ": " .. one.notices[1].text, "series: " .. q("Swimming") .. ", Jonas ends on 9 February.", "she is asked, and told whose it is")
  one = look({ date = "2027-02-09", cancelled = true })
  eq(one.open, "series", "")
  one = look(later)
  eq(one.open .. ": " .. one.notices[1].text, "series: " .. q("Swimming") .. ", Jonas, every Tue 16:00: from Tue 9 Feb every Tue 17:00.", "")
  for _, entry in ipairs({ ends, later }) do
    one = look(entry, true)
    eq(tostring(one.open) .. " " .. tostring(one.ticked) .. " " .. tostring(one.does.item.id), "nil true 301", "Theo has one of his own")
  end
  one = look({ date = "2027-01-12", time = "16:00", repeats = "weekly", change = NIL })
  eq(tostring(one.open) .. " " .. one.does.what, "nil nothing", "it is there")
end

do -- "The castle visit is a week later", months ahead, and nobody says from when: that is the one which is there, before what only
  -- shares a word with it.
  reset()
  for i = 1, 6 do event(310 + i, "Castle book " .. i, "2027-01-1" .. i, { owner = THEO }) end
  event(300, "Castle visit", "2027-05-10", { owner = THEO, ends_on = "2027-05-12", location = "Lake house" })
  local id = letter({ { title = "Castle visit", about = { "Theo" }, date = "2027-05-17", ends_on = "2027-05-19", change = "once" } })
  local mine = q("Castle visit") .. ", Mon 10 May, Theo"
  eq(view_of(id).entries[1].notices[1].choices[1].label, mine, "")
  press(id, 1, "old", mine)
  eq(select(2, save(id)), 200, "")
  eq(calendar("Castle visit", "2027-05-01", "2027-05-31"), "05-17 Lake house, 05-18 Lake house, 05-19 Lake house", "")
  -- The same for two children, there once for each of them.
  reset()
  event(300, "Sports day", "2027-06-11", { owner = THEO, time = "09:00" })
  event(301, "Sports day", "2027-06-11", { owner = LENA, time = "09:00" })
  id = letter({ { title = "Sports day", about = { "Theo", "Lena" }, date = "2027-06-18", change = "once" } })
  press(id, 1, "old", "Both")
  eq(select(2, save(id)), 200, "")
  eq(calendar("Sports day", "2027-06-01", "2027-06-30"), "06-18 09:00, 06-18 09:00", "")
end

do -- "Chess club ends, and Robotics club begins", read a second time: the new one is not what ends.
  reset()
  event(300, "Chess club", "2026-09-10", { owner = THEO, time = "14:00", repeats = "weekly" })
  local function both()
    return letter({ { title = "Chess club", about = { "Theo" }, date = "2027-01-28", cancelled = true, change = "for_good" },
      { title = "Robotics club", about = { "Theo" }, date = "2027-02-04", time = "14:00", repeats = "weekly" } })
  end
  eq(select(2, save(both())), 200, "")
  local again = view_of(both())
  eq(again.entries[1].does.what .. " " .. again.entries[2].does.what, "nothing nothing", "")
end

do -- A match in place of the training, read a second time: the match is not what is called off.
  reset()
  event(300, "Football", "2027-01-07", { owner = THEO, time = "17:00", repeats = "weekly" })
  local function match()
    return letter({ { title = "Match against Blue Stars", about = { "Theo" }, date = "2027-01-14", time = "17:00" }, { title = "Football", about = { "Theo" }, date = "2027-01-14", cancelled = true } })
  end
  eq(select(2, save(match())), 200, "")
  local again = view_of(match())
  eq(again.entries[1].does.what .. " " .. again.entries[2].does.what, "nothing nothing", "")
end

do -- With another beginning the end moves along, and the page says so.
  reset()
  event(300, "Judo", "2027-01-05", { owner = THEO, time = "15:00", time_to = "16:00", repeats = "weekly" })
  local one = view_of(letter({ { title = "Judo", about = { "Theo" }, date = "2027-02-02", time = "17:00", repeats = "weekly", change = "for_good" } })).entries[1]
  eq(one.notices[1].text, q("Judo") .. ", every Tue 15:00: from Tue 2 Feb every Tue 17:00, until 18:00.", "")
end

do -- A second training that the letter begins has the place that is printed for it, whatever it says of the first one.
  reset()
  event(300, "Football", "2027-01-05", { owner = THEO, time = "16:00", location = "Hall 1", repeats = "weekly" })
  local id = letter({ { title = "Football", about = { "Theo" }, date = "2027-02-02", change = "for_good", location = "Hall 2" },
    { title = "Football", about = { "Theo" }, date = "2027-02-04", repeats = "weekly", time = "17:00", location = "Hall 3" } })
  press(id, 2, "series", "As well")
  eq(select(2, save(id)), 200, "")
  eq(calendar("Football", "2027-01-25", "2027-02-10"), "01-26 16:00 Hall 1, 02-02 16:00 Hall 2, 02-04 17:00 Hall 3, 02-09 16:00 Hall 2", "")
end

-- ---------------------------------------------------------------------------
-- Series that go there and back, two children with one training, camps in parts
-- ---------------------------------------------------------------------------

do
  local NAMES = { [THEO] = "Theo", [LENA] = "Lena", [JONAS] = "Jonas" }
  -- What is on the calendar, by what it is: "16:00 Hall 1 Theo: 01-26 02-02; 17:00 Hall 2 Theo: 02-09".
  local function days(name, from, to)
    local by, order = {}, {}
    for _, row in ipairs(lib.rows) do
      local m = row.meta
      if row.name == name and m.date then
        -- (The hour of a camp is the one it begins at, on its first day.)
        local what = table.concat({ name == "Holiday care" and "all day" or name == "Day care" and m.time .. "-" .. m.time_to or m.time or "all day", m.location or "-", NAMES[row.ownerId] or "nobody" }, " ")
        for _, at in ipairs(m.repeats and FH.dates.occurrences(m.date, m.repeats, from, FH.dates.add(to, 1), m.skips, m.repeats_until) or { m.date }) do
          for i = 0, m.ends_on and FH.dates.diff(m.date, m.ends_on) or 0 do
            local day = FH.dates.add(at, i)
            if day >= from and day <= to then
              if not by[what] then by[what], order[#order + 1] = {}, what end
              table.insert(by[what], day:sub(6))
            end
          end
        end
      end
    end
    for _, list in pairs(by) do table.sort(list) end
    table.sort(order, function(a, b) return by[a][1] .. a < by[b][1] .. b end)
    for i, what in ipairs(order) do order[i] = what .. ": " .. table.concat(by[what], " ") end
    return table.concat(order, "; ")
  end
  -- One letter: the answers she gives, or the first one to each question that comes with "first", what is there then, and
  -- that all of it can be taken back. With `again` the same letter has nothing new after that.
  local function case(what, hub, entries, answers, name, from, to, want, again)
    reset()
    hub()
    local before = dump()
    local id = letter(entries())
    for _, one in ipairs(answers ~= "first" and answers or {}) do press(id, one[1], one[2], one[3]) end
    for _ = 1, answers == "first" and 6 or 0 do
      local open = view_of(id).open
      for _, note in ipairs(open and view_of(id).entries[open.n].notices or {}) do if note.key == open.key then press(id, open.n, open.key, note.choices[1].label) end end
    end
    eq(tostring(view_of(id).open and view_of(id).open.key), "nil", what .. ": nothing is open")
    local out, status = save(id)
    eq(status, 200, what .. ": saved " .. tostring(out.error))
    eq(days(name, from, to), want, what)
    if again then
      for i, one in ipairs(view_of(letter(entries())).entries) do eq(one.does.what, "nothing", what .. ": again, entry " .. i) end
    end
    eq(undo(id).message, "Undone.", what .. ": undone")
    eq(dump(), before, what .. ": and nothing is left of it")
  end

  -- On Tuesdays, from February on Thursdays, and from March on Tuesdays again.
  local function ball(more) return plus({ title = "Football", about = { "Theo" }, repeats = "weekly", change = "for_good" }, more) end
  local function tuesdays() event(300, "Football", "2026-11-03", { owner = THEO, time = "16:00", repeats = "weekly", location = "Hall 1" }) end
  case("there and back", tuesdays, function() return { ball({ date = "2027-02-04", weekday = "thursday", time = "17:00" }), ball({ date = "2027-03-02", weekday = "tuesday", time = "16:00" }) } end,
    "first", "Football", "2027-01-25", "2027-03-10",
    "16:00 Hall 1 Theo: 01-26 03-02 03-09; 17:00 Hall 1 Theo: 02-04 02-11 02-18 02-25", true)

  -- "Mondays at 15:00 from 1 February, from the 22nd at 16:00 again": the first is a change too, also when it says nothing.
  local function mondays() event(300, "Football", "2026-11-02", { owner = THEO, time = "16:00", repeats = "weekly" }) end
  case("as before from some day on", mondays, function() return { ball({ date = "2027-02-01", time = "15:00", change = false }), ball({ date = "2027-02-22", time = "16:00" }) } end,
    {}, "Football", "2027-01-20", "2027-03-02", "16:00 - Theo: 01-25 02-22 03-01; 15:00 - Theo: 02-01 02-08 02-15", true)
  -- A list of halls, read a second time.
  local function halls()
    local out = {}
    for i, one in ipairs({ { "2027-02-02", "Hall 2" }, { "2027-03-02", "Hall 1" }, { "2027-03-16", "Gym" } }) do out[i] = ball({ date = one[1], location = one[2], time = "16:00", change = false }) end
    return out
  end
  case("a list of halls", tuesdays, halls, {}, "Football", "2027-01-25", "2027-03-20",
    "16:00 Hall 1 Theo: 01-26 03-02 03-09; 16:00 Hall 2 Theo: 02-02 02-09 02-16 02-23; 16:00 Gym Theo: 03-16", true)

  -- On Tuesdays from 26 January, and one of these Tuesdays is different, is off or is moved: it is a day of it by then.
  local function thursdays() event(300, "Football", "2026-11-05", { owner = THEO, time = "16:00", repeats = "weekly", location = "Hall 1" }) end
  local function tuesday(more) return function() return { ball({ date = "2027-01-26", weekday = "tuesday" }), ball(plus({ repeats = false, change = "once" }, more)) } end end
  local new_days = "16:00 Hall 1 Theo: 03-02 03-16"
  case("a day of the new weekday in the pool", thursdays, tuesday({ date = "2027-03-09", location = "Pool" }), {}, "Football", "2027-03-01", "2027-03-18", new_days .. "; 16:00 Pool Theo: 03-09", true)
  case("one that moves", thursdays, tuesday({ old_date = "2027-03-09", date = "2027-03-10" }), {}, "Football", "2027-03-01", "2027-03-18", "16:00 Hall 1 Theo: 03-02 03-10 03-16", true)
  case("what to bring on it", thursdays, tuesday({ date = "2027-03-09", change = false, bring = { "Ball" } }), {}, "Football", "2027-03-01", "2027-03-18", "16:00 Hall 1 Theo: 03-02 03-09 03-16", true)
  -- "On Monday 8 March", of what comes on Thursdays, is about the one of that week.
  case("once on another weekday", thursdays, function() return { ball({ repeats = false, date = "2027-03-08", time = "19:00", change = "once" }) } end, { { 1, "old", "Move it" } }, "Football", "2027-03-01", "2027-03-18",
    "16:00 Hall 1 Theo: 03-04 03-18; 19:00 Hall 1 Theo: 03-08", true)

  -- From Fridays to Mondays, from Monday the 8th on: Friday the 5th is of the week before, and stays.
  case("Mondays instead of Fridays", function() event(300, "Football", "2026-11-06", { owner = THEO, time = "16:00", repeats = "weekly", location = "Hall 1" }) end,
    function() return { ball({ date = "2027-02-08", weekday = "monday" }) } end, {}, "Football", "2027-01-28", "2027-02-20", "16:00 Hall 1 Theo: 01-29 02-05 02-08 02-15", true)
  -- Two halls, one after the other, and no word of a change: until then the hub has none.
  case("two halls in turn", function() event(300, "Football", "2026-11-05", { owner = THEO, time = "16:00", repeats = "weekly" }) end,
    function() return { ball({ change = false, date = "2027-01-21", location = "Hall 2" }), ball({ change = false, date = "2027-02-11", location = "Hall 3" }) } end, {}, "Football", "2027-01-14", "2027-02-20",
    "16:00 - Theo: 01-14; 16:00 Hall 2 Theo: 01-21 01-28 02-04; 16:00 Hall 3 Theo: 02-11 02-18", true)

  do
    -- Two weeks of holiday care, or the modules of a course: when one of them moves or changes, the others stay.
    local function care(more) return plus({ title = "Holiday care", about = { "Theo" }, change = "once" }, more) end
    local function weeks(n, length) return function()
      for k = 0, n - 1 do event(301 + k, "Holiday care", FH.dates.add("2027-04-05", 7 * k), { owner = THEO, ends_on = FH.dates.add("2027-04-05", 7 * k + length - 1), time = "08:00", location = "Hort" }) end
    end end
    case("the first of two weeks moves", weeks(2, 5), function() return { care({ old_date = "2027-04-05", date = "2027-04-19", ends_on = "2027-04-23" }) } end, {}, "Holiday care", "2027-04-01", "2027-05-30",
      "all day Hort Theo: 04-12 04-13 04-14 04-15 04-16 04-19 04-20 04-21 04-22 04-23", true)
    case("and without its new end", weeks(3, 3), function() return { care({ old_date = "2027-04-12", date = "2027-05-10" }) } end, {}, "Holiday care", "2027-04-01", "2027-05-30",
      "all day Hort Theo: 04-05 04-06 04-07 04-19 04-20 04-21 05-10 05-11 05-12", true)
    case("the first in the gym", weeks(2, 5), function() return { care({ date = "2027-04-05", ends_on = "2027-04-09", location = "Gym" }) } end, {}, "Holiday care", "2027-04-01", "2027-05-30",
      "all day Gym Theo: 04-05 04-06 04-07 04-08 04-09; all day Hort Theo: 04-12 04-13 04-14 04-15 04-16", true)
    -- (Both weeks at once, as long as both are.)
    case("both weeks move", weeks(2, 5), function() return { care({ old_date = "2027-04-05", date = "2027-05-03", ends_on = "2027-05-14" }) } end, {}, "Holiday care", "2027-04-01", "2027-04-30", "")
    -- No old day: each of them may be the one.
    reset() weeks(3, 3)()
    local open = view_of(letter({ care({ date = "2027-05-10", ends_on = "2027-05-12" }) })).entries[1].notices[1]
    eq(#open.choices, 5, "each module, a new one, or left out")
    -- (And of three appointments of one name and hour it is the one that she chooses.)
    reset()
    for k = 0, 2 do event(301 + k, "Physio", FH.dates.add("2027-01-12", 7 * k), { owner = THEO, time = "15:00" }) end
    local put_off = letter({ { title = "Physio", about = { "Theo" }, date = "2027-02-04", time = "15:00", change = "once" } })
    press(put_off, 1, "old", view_of(put_off).entries[1].notices[1].choices[2].label)
    save(put_off)
    eq(days("Physio", "2027-01-01", "2027-03-01"), "15:00 - Theo: 01-12 01-26 02-04", "the second one moves")
    -- "Now only from 5 to 9 April", and nothing else is new: the second week goes when she says so.
    reset() weeks(2, 5)()
    local id = letter({ care({ date = "2027-04-05", ends_on = "2027-04-09" }) })
    eq(view_of(id).entries[1].does.what .. " " .. tostring(view_of(id).there), "nothing nil", "nothing goes by itself, and the page does not say that all of it is there")
    press(id, 1, "last", "End it then")
    eq(select(2, save(id)), 200, "saved")
    eq(days("Holiday care", "2027-04-10", "2027-05-30"), "", "the second week is off")
  end

  -- "Small gym" is not "Gym", and "Hall 12" is not "Hall 1".
  for has, says in pairs({ Gym = "Small gym", ["Hall 1"] = "Hall 12", Hall = "Hall 2", ["Sports hall"] = "Old sports hall", ["Example School"] = "Example School, gym", ["Room 3"] = "Room 3a", Turnhalle = "in der kleinen Turnhalle", ["Practice"] = "Practice (small)" }) do
    case("from " .. has .. " to " .. says, function() event(300, "Football", "2026-11-03", { owner = THEO, time = "16:00", repeats = "weekly", location = has }) end,
      function() return { ball({ date = "2027-02-02", weekday = "tuesday", location = says }) } end, {}, "Football", "2027-01-26", "2027-02-09", "16:00 " .. has .. " Theo: 01-26; 16:00 " .. says .. " Theo: 02-02 02-09", true)
  end
  for has, says in pairs({ ["Gym, Example School"] = "the gym", ["Example School, gym"] = "Gym", ["Gym of the Example School"] = "gym", ["Practice Dr. Sample"] = "Dr. Sample", ["Kleine Turnhalle"] = "in der kleinen Turnhalle" }) do
    reset()
    event(300, "Football", "2026-11-03", { owner = THEO, time = "16:00", repeats = "weekly", location = has })
    eq(view_of(letter({ ball({ date = "2027-02-02", weekday = "tuesday", location = says }) })).entries[1].does.what, "nothing", says .. " is " .. has)
  end

  -- "Every Tuesday, until 9 February", without a first day.
  for _, kind in ipairs({ "event", "todo" }) do
    for _, more in ipairs({ {}, { weekday = "tuesday" }, { change = "for_good" } }) do
      reset()
      save(letter({ { kind = kind, title = "Judo", about = { "Theo" }, date = "2027-01-12", repeats = "weekly" } }))
      local id = letter({ plus({ kind = kind, title = "Judo", about = { "Theo" }, repeats = "weekly", repeats_until = "2027-02-09" }, more) })
      eq(select(2, save(id)), 200, kind .. ": it ends")
      local ends
      ends = dump():match('repeats_until[^%d]*(%d%d%d%d%-%d%d%-%d%d)')
      eq(ends, "2027-02-09", kind .. ": on 9 February")
    end
  end

  -- Theo and Lena have the same swimming: a letter about both is about both.
  local function swim(more) return plus({ title = "Swimming", about = { "Theo", "Lena" } }, more) end
  local function two() for i, who in ipairs({ THEO, LENA }) do event(300 + i, "Swimming", "2026-11-03", { owner = who, time = "15:00", repeats = "weekly", location = "Pool" }) end end
  local gym = function() return { swim({ date = "2027-01-26", repeats = "weekly", time = "15:00", location = "Gym", change = "for_good" }) } end
  reset()
  two()
  local one = view_of(letter(gym())).entries[1]
  truthy(FH.json.encode(one.does):find("301") and FH.json.encode(one.does):find("302"), "both are named: " .. one.notices[1].text)
  case("both children", two, gym, {}, "Swimming", "2027-01-18", "2027-02-03",
    "15:00 Pool Lena: 01-19; 15:00 Pool Theo: 01-19; 15:00 Gym Lena: 01-26 02-02; 15:00 Gym Theo: 01-26 02-02", true)
  case("it ends for both", two, function() return { swim({ date = "2027-01-26", repeats_until = "2027-01-26", repeats = "weekly", time = "15:00", change = "for_good" }) } end, { { 1, "series", "End it then" } }, "Swimming", "2027-01-18", "2027-02-10",
    "15:00 Pool Lena: 01-19 01-26; 15:00 Pool Theo: 01-19 01-26")
  case("the last day alone, for both", two, function() return { swim({ repeats_until = "2027-01-26", change = "for_good" }) } end, {}, "Swimming", "2027-01-18", "2027-02-10",
    "15:00 Pool Lena: 01-19 01-26; 15:00 Pool Theo: 01-19 01-26", true)

  -- The same of a trip that the hub has once for each of them: nothing is asked.
  local function trips() for i, who in ipairs({ THEO, LENA }) do event(300 + i, "Class trip", "2027-02-04", { owner = who, time = "09:00" }) end end
  local boots = function() return { swim({ title = "Class trip", date = "2027-02-04", time = "08:00", bring = { "Boots" } }) } end
  case("a trip of both", trips, boots, {}, "Class trip", "2027-02-01", "2027-02-10", "08:00 - Lena: 02-04; 08:00 - Theo: 02-04", true)
  reset()
  trips()
  one = view_of(letter({ swim({ title = "Class trip", about = {}, date = "2027-02-04", bring = { "Boots" } }) })).entries[1]
  truthy(one.open, "and with nobody's name on it she is asked")

  -- A course that this letter begins, and an entry that says when it ends, without another day.
  case("it begins and ends", function() end, function()
    return { swim({ about = { "Theo" }, date = "2027-01-12", repeats = "weekly", time = "15:00", weekday = "tuesday" }), swim({ about = { "Theo" }, change = "for_good", repeats_until = "2027-02-02" }) }
  end, {}, "Swimming", "2027-01-01", "2027-03-01", "15:00 - Theo: 01-12 01-19 01-26 02-02")

  -- Theo's is off on that day already: Jonas's own one is not asked about.
  reset()
  event(301, "Swimming", "2027-01-05", { owner = THEO, time = "15:00", repeats = "weekly" })
  event(302, "Swimming", "2027-01-05", { owner = JONAS, time = "15:00", repeats = "weekly" })
  local off = function() return { swim({ about = { "Theo" }, date = "2027-01-19", cancelled = true }) } end
  eq(select(2, save(letter(off()))), 200, "")
  one = view_of(letter(off())).entries[1]
  eq(tostring(one.open) .. " " .. one.does.what, "nil nothing", "it is off already")
  one = view_of(letter({ plus(off()[1], { time = "15:00" }) })).entries[1]
  eq(tostring(one.open) .. " " .. one.does.what, "nil nothing", "also with its hour")

  -- A camp of two weeks in two entries: a second letter that has it in one is about both of them.
  local function care(more) return plus({ title = "Holiday care", about = { "Theo" } }, more) end
  local function parts(second, last) return function()
    event(301, "Holiday care", "2027-03-29", { owner = THEO, time = "09:00", ends_on = "2027-04-02" })
    event(302, "Holiday care", second or "2027-04-05", { owner = THEO, time = "09:00", ends_on = last or "2027-04-09" })
  end end
  local first_week, both_weeks = "03-29 03-30 03-31 04-01 04-02", "03-29 03-30 03-31 04-01 04-02 04-05 04-06 04-07 04-08 04-09"
  case("a camp in two parts", parts(), function() return { care({ date = "2027-03-29", ends_on = "2027-04-09", bring = { "Bike" } }) } end, {}, "Holiday care", "2027-03-20", "2027-04-20", "all day - Theo: " .. both_weeks, true)
  case("its end is later", parts(), function() return { care({ date = "2027-03-29", ends_on = "2027-04-11", change = "for_good" }) } end, {}, "Holiday care", "2027-03-20", "2027-04-20", "all day - Theo: " .. both_weeks .. " 04-10 04-11", true)
  case("its end is sooner, and two days are off", parts("2027-04-06"), function() return { care({ date = "2027-03-29", ends_on = "2027-04-08", not_on = { "2027-04-01", "2027-04-05" }, change = "for_good" }) } end, {}, "Holiday care", "2027-03-20", "2027-04-20",
    "all day - Theo: 03-29 03-30 03-31 04-02 04-06 04-07 04-08", true)
  -- A trip that begins a day later is not "in the hub already".
  local function trip() event(301, "Class trip", "2027-03-08", { owner = THEO, ends_on = "2027-03-12", time = "08:00" }) end
  case("a trip begins later", trip, function() return { care({ title = "Class trip", date = "2027-03-09", ends_on = "2027-03-12", change = "for_good" }) } end, {}, "Class trip", "2027-03-01", "2027-03-20", "08:00 - Theo: 03-09 03-10 03-11 03-12", true)
  reset()
  trip()
  one = view_of(letter({ care({ title = "Class trip", date = "2027-03-09", ends_on = "2027-03-12" }) })).entries[1]
  eq(tostring(one.open), "begins", "and without a word of a change she is asked")
  -- A camp that is a week later, and an entry of its own for the day that is off in it.
  local function camp() event(301, "Holiday care", "2027-03-29", { owner = THEO, time = "09:00", ends_on = "2027-04-09" }) end
  case("a camp moves, and a day in it is off", camp, function() return { care({ old_date = "2027-03-29", date = "2027-04-05", ends_on = "2027-04-16", change = "once" }), care({ date = "2027-04-12", cancelled = true }) } end, {},
    "Holiday care", "2027-03-20", "2027-04-20", "all day - Theo: 04-05 04-06 04-07 04-08 04-09 04-10 04-11 04-13 04-14 04-15 04-16", true)
  case("a camp begins sooner, and a day in it is off", camp, function() return { care({ date = "2027-03-25", ends_on = "2027-04-09", change = "for_good" }), care({ date = "2027-04-05", cancelled = true }) } end, {},
    "Holiday care", "2027-03-20", "2027-04-20", "all day - Theo: 03-25 03-26 03-27 03-28 " .. first_week .. " 04-03 04-04 04-06 04-07 04-08 04-09", true)

  -- "Until 12:15 now, and on the last day until 15:00": the hub has 15:00 for all days, and what it has is not what it will have.
  local function week() event(301, "Holiday care", "2027-03-29", { owner = THEO, time = "09:00", time_to = "15:00", ends_on = "2027-04-02", location = "School" }) end
  local function changed(last) return function()
    return { care({ date = "2027-03-29", ends_on = "2027-04-02", time = "09:00", time_to = "12:15", location = "Hall 2" }), care(plus({ date = "2027-04-02" }, last)) }
  end end
  for last, text in pairs({ [{ time_to = "15:00" }] = "2 April until 15:00", [{ location = "School" }] = "2 April, School" }) do
    reset()
    week()
    local id = letter(changed(last)())
    eq(select(2, save(id)), 200, text)
    eq(W.find("group", 301).meta.time_to .. " " .. W.find("group", 301).meta.location, "12:15 Hall 2", text)
    truthy(tostring(W.find("group", 301).description):find(text, 1, true), text .. ": " .. tostring(W.find("group", 301).description))
    for i, again in ipairs(view_of(letter(changed(last)())).entries) do eq(again.does.what, "nothing", text .. ": again, entry " .. i) end
    -- The same where a day was taken out before: the last one is an entry of its own, and stays as the letter says.
    reset()
    week()
    eq(select(2, save(letter({ care({ date = "2027-04-01", cancelled = true }) }))), 200, "")
    id = letter(changed({ location = "School", time_to = "15:00" })())
    eq(select(2, save(id)), 200, text)
    local first, second = W.find("group", 301).meta, nil
    for _, row in ipairs(lib.rows) do if row.meta.date == "2027-04-02" then second = row.meta end end
    eq(table.concat({ first.time_to, first.location, second.time_to, second.location }, " "), "12:15 Hall 2 15:00 School", text)
    for i, again in ipairs(view_of(letter(changed({ location = "School", time_to = "15:00" })())).entries) do eq(again.does.what, "nothing", text .. ": in parts, again, entry " .. i) end
  end

  -- After-school care on every weekday, and a day of two weeks that is off: said once, and saved.
  case("a day off within what comes on weekdays", function() event(301, "After-school care", "2027-01-04", { owner = THEO, time = "13:00", repeats = "weekdays" }) end,
    function() return { care({ title = "After-school care", date = "2027-02-15", ends_on = "2027-02-26", not_on = { "2027-02-22" } }) } end, {}, "After-school care", "2027-02-17", "2027-02-25",
    "13:00 - Theo: 02-17 02-18 02-19 02-23 02-24 02-25", true)

  do -- Day care on every weekday, and a letter that is about its Fridays. The other days stay as they are.
    local function day(more) return plus({ title = "Day care", about = { "Lena" } }, more) end
    local function friday(more) return day(plus({ date = "2027-02-05", weekday = "friday", repeats = "weekly" }, more)) end
    local function weekdays(more) return function() event(301, "Day care", "2026-11-02", plus({ owner = LENA, time = "08:00", time_to = "16:00", repeats = "weekdays" }, more)) end end
    local function block() event(301, "Day care", "2026-11-02", { owner = LENA, time = "08:00", time_to = "16:00", repeats = "weekly", ends_on = "2026-11-06" }) end
    local function five() for i = 1, 5 do event(300 + i, "Day care", "2026-11-0" .. i + 1, { owner = LENA, time = "08:00", time_to = "16:00", repeats = "weekly" }) end end
    local function cares(what, hub, entries, answers, want, again) case(what, hub, entries, answers, "Day care", "2027-02-01", "2027-02-12", want, again ~= false) end
    local MON_TO_THU, BEFORE = "02-01 02-02 02-03 02-04 02-08 02-09 02-10 02-11", "02-01 02-02 02-03 02-04 02-05"
    local FRIDAYS = "08:00-16:00 - Lena: " .. MON_TO_THU .. "; 08:00-14:00 - Lena: 02-05 02-12"
    for what, hub in pairs({ weekdays = weekdays(), ["a block"] = block, five = five }) do
      cares("Fridays until 14:00: " .. what, hub, function() return { friday({ time_to = "14:00", change = "for_good" }) } end, {}, FRIDAYS)
      cares("without a word of a change: " .. what, hub, function() return { friday({ time_to = "14:00" }) } end, {}, FRIDAYS)
      cares("from 1 February on: " .. what, hub, function() return { friday({ date = "2027-02-01", time_to = "14:00", change = "for_good" }) } end, {}, FRIDAYS)
      cares("the new hours of all days: " .. what, hub, function()
        return { day({ date = "2027-02-01", ends_on = "2027-02-04", repeats = "weekly", time = "08:00", time_to = "16:00", change = "for_good" }), friday({ time = "08:00", time_to = "14:00", change = "for_good" }) }
      end, {}, FRIDAYS)
      cares("not on Fridays: " .. what, hub, function() return { friday({ cancelled = true, change = "for_good" }) } end, {}, "08:00-16:00 - Lena: " .. MON_TO_THU)
      cares("Monday to Thursday until 15:00: " .. what, hub, function() return { day({ date = "2027-02-01", ends_on = "2027-02-04", repeats = "weekly", time_to = "15:00", change = "for_good" }) } end, {},
        "08:00-15:00 - Lena: " .. MON_TO_THU .. "; 08:00-16:00 - Lena: 02-05 02-12")
      cares("all of it until 15:00: " .. what, hub, function() return { day({ date = "2027-02-08", repeats = "weekdays", time_to = "15:00", change = "for_good" }) } end, {},
        "08:00-16:00 - Lena: " .. BEFORE .. "; 08:00-15:00 - Lena: 02-08 02-09 02-10 02-11 02-12")
      cares("a week as a block until 15:00: " .. what, hub, function() return { day({ date = "2027-02-08", ends_on = "2027-02-12", repeats = "weekly", time_to = "15:00", change = "for_good" }) } end, {},
        "08:00-16:00 - Lena: " .. BEFORE .. "; 08:00-15:00 - Lena: 02-08 02-09 02-10 02-11 02-12")
      cares("Fridays, and from the 8th on all days, of which one is off: " .. what, hub, function()
        return { friday({ time_to = "14:00", change = "for_good" }), day({ date = "2027-02-08", time_to = "15:00", repeats = "weekdays", change = "for_good" }), day({ date = "2027-02-10", cancelled = true }) }
      end, {}, "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04; 08:00-14:00 - Lena: 02-05; 08:00-15:00 - Lena: 02-08 02-09 02-11 02-12", false)
      cares("from 9 to 15, and on Fridays until 13:00: " .. what, hub, function()
        return { day({ date = "2027-02-08", ends_on = "2027-02-12", repeats = "weekly", time = "09:00", time_to = "15:00", change = "for_good" }), friday({ date = "2027-02-12", time_to = "13:00", change = "for_good" }) }
      end, {}, "08:00-16:00 - Lena: " .. BEFORE .. "; 09:00-15:00 - Lena: 02-08 02-09 02-10 02-11; 09:00-13:00 - Lena: 02-12")
      -- "Closed on Wednesdays" may be the next one, or all of them: she says so.
      local function closed() return { day({ date = "2027-02-03", weekday = "wednesday", repeats = "weekly", cancelled = true }) } end
      cares("closed on Wednesdays: " .. what, hub, closed, { { 1, "series", "From then on" } }, "08:00-16:00 - Lena: 02-01 02-02 02-04 02-05 02-08 02-09 02-11 02-12")
      cares("closed on one Wednesday: " .. what, hub, closed, { { 1, "series", "Only Wed 3 Feb" } }, "08:00-16:00 - Lena: 02-01 02-02 02-04 02-05 02-08 02-09 02-10 02-11 02-12", false)
    end
    -- (Also where it has other hours by then anyway.)
    case("from 9 to 15, on Fridays until 13:00 from the 19th on, and it is until 17:00 by then", function()
      weekdays({ repeats_until = "2027-02-12", skips = "2027-02-12" })()
      event(302, "Day care", "2027-02-15", { owner = LENA, repeats = "weekdays", time = "08:00", time_to = "17:00" })
    end, function()
      return { day({ date = "2027-02-08", ends_on = "2027-02-12", repeats = "weekly", time = "09:00", time_to = "15:00", change = "for_good" }), friday({ date = "2027-02-19", time_to = "13:00", change = "for_good" }) }
    end, {}, "Day care", "2027-02-17", "2027-02-26", "09:00-15:00 - Lena: 02-17 02-18 02-22 02-23 02-24 02-25; 09:00-13:00 - Lena: 02-19 02-26", true)
    reset()
    weekdays()()
    local got = view_of(letter({ friday({ time_to = "14:00" }) })).entries[1]
    eq(got.notices[1].text .. " " .. got.notices[2].text, q("Day care") .. ", every Fri 08:00: from Fri 5 Feb until 14:00 instead of 16:00. On Mon, Tue, Wed and Thu it stays as it is.", "and that is what she reads")

    -- What was changed or skipped of it before stays with its weekday, and so do whose turn it is and its last day.
    cares("with days of their own", function()
      weekdays({ skips = "2027-02-09, 2027-02-10, 2027-02-12", called_off = "2027-02-09" })()
      event(302, "Day care", "2027-02-10", { owner = LENA, time = "10:00", time_to = "12:00", round_of = 301, round = "2027-02-10" })
      event(303, "Day care", "2027-02-12", { owner = LENA, time = "09:00", time_to = "12:00", round_of = 301, round = "2027-02-12" })
    end, function() return { friday({ time_to = "14:00", change = "for_good" }) } end, {}, "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04 02-08 02-11; 08:00-14:00 - Lena: 02-05; 10:00-12:00 - Lena: 02-10; 09:00-12:00 - Lena: 02-12")
    cares("not on Fridays, and one of them was changed", function()
      weekdays({ skips = "2027-02-12" })()
      event(303, "Day care", "2027-02-12", { owner = LENA, time = "09:00", time_to = "12:00", round_of = 301, round = "2027-02-12" })
    end, function() return { friday({ cancelled = true, change = "for_good" }) } end, {}, "08:00-16:00 - Lena: " .. MON_TO_THU)
    cares("it ends on the 9th", weekdays({ repeats_until = "2027-02-09" }), function() return { friday({ time_to = "14:00", change = "for_good" }) } end, {}, "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04 02-08 02-09; 08:00-14:00 - Lena: 02-05")
    cares("it begins on the 8th", function() event(301, "Day care", "2027-02-08", { owner = LENA, time = "08:00", time_to = "16:00", repeats = "weekdays" }) end, function() return { friday({ time_to = "14:00", change = "for_good" }) } end, {},
      "08:00-16:00 - Lena: 02-08 02-09 02-10 02-11; 08:00-14:00 - Lena: 02-12")
    cares("a later part of it", function()
      weekdays({ repeats_until = "2027-02-05", series = "group 301" })()
      event(302, "Day care", "2027-02-08", { owner = LENA, time = "09:00", time_to = "16:00", repeats = "weekdays", series = "group 301" })
    end, function() return { friday({ time_to = "14:00", change = "for_good" }) } end, {}, "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04; 08:00-14:00 - Lena: 02-05; 09:00-16:00 - Lena: 02-08 02-09 02-10 02-11; 09:00-14:00 - Lena: 02-12")
    cares("until the 5th only", weekdays(), function() return { friday({ time_to = "14:00", repeats_until = "2027-02-05", change = "once" }) } end, "first", "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04 02-08 02-09 02-10 02-11 02-12; 08:00-14:00 - Lena: 02-05", false)
    cares("two children", function()
      weekdays()()
      event(311, "Day care", "2026-11-02", { owner = THEO, time = "08:00", time_to = "16:00", repeats = "weekdays" })
    end, function() return { friday({ time_to = "14:00", change = "for_good", about = { "Lena", "Theo" } }) } end, {},
      "08:00-16:00 - Lena: " .. MON_TO_THU .. "; 08:00-16:00 - Theo: " .. MON_TO_THU .. "; 08:00-14:00 - Lena: 02-05 02-12; 08:00-14:00 - Theo: 02-05 02-12")

    -- Several of its days in one letter: each has its own, and none of them takes that of another.
    local ALL = "08:00-16:00 - Lena: "
    local function on(date, weekday, more) return day(plus({ date = date, weekday = weekday, repeats = "weekly", change = "for_good" }, more)) end
    for what, hub in pairs({ weekdays = weekdays(), ["a block"] = block, five = five }) do
      cares("Mondays and Wednesdays: " .. what, hub, function() return { on("2027-02-01", "monday", { time_to = "13:00" }), on("2027-02-01", "wednesday", { time_to = "13:00" }) } end, {},
        "08:00-13:00 - Lena: 02-01 02-03 02-08 02-10; " .. ALL .. "02-02 02-04 02-05 02-09 02-11 02-12")
      cares("Wednesdays until 14:00, and later not on Tuesdays: " .. what, hub, function() return { on("2027-02-03", "wednesday", { time_to = "14:00" }), on("2027-02-08", "tuesday", { cancelled = true }) } end, {},
        ALL .. "02-01 02-02 02-04 02-05 02-08 02-11 02-12; 08:00-14:00 - Lena: 02-03 02-10")
      cares("Mondays off, and later Wednesdays until 14:00: " .. what, hub, function() return { on("2027-02-01", "monday", { cancelled = true }), on("2027-02-10", "wednesday", { time_to = "14:00" }) } end, {},
        ALL .. "02-02 02-03 02-04 02-05 02-09 02-11 02-12; 08:00-14:00 - Lena: 02-10")
      cares("one week on Mondays, and Fridays for good: " .. what, hub, function() return { on("2027-02-01", "monday", { change = "once", repeats_until = "2027-02-07", time_to = "13:00" }), on("2027-02-05", "friday", { time_to = "14:00" }) } end, {},
        "08:00-13:00 - Lena: 02-01; " .. ALL .. "02-02 02-03 02-04 02-08 02-09 02-10 02-11; 08:00-14:00 - Lena: 02-05 02-12", false)
    end
    cares("all days, and one of them otherwise for a while", weekdays({ skips = "2027-02-03" }), function()
      return { day({ date = "2027-02-01", repeats = "weekdays", time_to = "15:00", change = "for_good" }), on("2027-02-05", "friday", { change = "once", repeats_until = "2027-02-07", time_to = "13:00" }) }
    end, {}, "08:00-15:00 - Lena: 02-01 02-02 02-04 02-08 02-09 02-10 02-11 02-12; 08:00-13:00 - Lena: 02-05", false)
    cares("one week of it, in which one of the days is off", weekdays({ skips = "2027-02-03" }), function() return { day({ date = "2027-02-01", repeats = "weekdays", time_to = "15:00", change = "once", repeats_until = "2027-02-05" }) } end, {},
      "08:00-15:00 - Lena: 02-01 02-02 02-04 02-05; " .. ALL .. "02-08 02-09 02-10 02-11 02-12", false)
    -- What is changed from the first day of a later part on is no change of what was before.
    local function parted(more)
      return function()
        weekdays({ repeats_until = "2027-02-05", series = "group 301" })()
        event(302, "Day care", "2027-02-08", plus({ owner = LENA, time = "08:00", time_to = "17:00", repeats = "weekdays", series = "group 301" }, more))
      end
    end
    cares("Mondays from the first day of a later part on", parted(), function() return { on("2027-02-08", "monday", { time_to = "14:00" }) } end, {},
      ALL .. BEFORE .. "; 08:00-14:00 - Lena: 02-08; 08:00-17:00 - Lena: 02-09 02-10 02-11 02-12")
    cares("Fridays, and all days from the first day of a later part on", parted(), function() return { on("2027-02-05", "friday", { time_to = "14:00" }), day({ date = "2027-02-08", repeats = "weekdays", time_to = "13:00", change = "for_good" }) } end, {},
      ALL .. "02-01 02-02 02-03 02-04; 08:00-14:00 - Lena: 02-05; 08:00-13:00 - Lena: 02-08 02-09 02-10 02-11 02-12")
    cares("for one week, and one of its days for good from the next one on", weekdays(), function() return { day({ date = "2027-02-01", repeats = "weekdays", time_to = "15:00", change = "once", repeats_until = "2027-02-07" }), on("2027-02-08", "monday", { time_to = "14:00" }) } end, {},
      "08:00-15:00 - Lena: " .. BEFORE .. "; 08:00-14:00 - Lena: 02-08; " .. ALL .. "02-09 02-10 02-11 02-12", false)
    -- (Read a second time, and that day was off: the first one of them comes later, and that is what the letter is about.)
    cares("the first one is off", weekdays({ skips = "2027-02-02" }), function() return { on("2027-02-01", "tuesday", { time_to = "14:00" }), on("2027-02-01", "friday", { time_to = "14:00" }) } end, {},
      ALL .. "02-01 02-03 02-04 02-08 02-10 02-11; 08:00-14:00 - Lena: 02-05 02-09 02-12")
    -- Read a second time: what the letter itself says of a later time is no reason to change it back.
    for what, hub in pairs({ weekdays = weekdays(), ["a block"] = block, five = five }) do
      cares("Fridays, and then all days: " .. what, hub, function() return { on("2027-02-05", "friday", { time_to = "14:00" }), day({ date = "2027-02-08", ends_on = "2027-02-12", repeats = "weekly", time_to = "12:30", change = "for_good" }) } end, {},
        ALL .. "02-01 02-02 02-03 02-04; 08:00-14:00 - Lena: 02-05; 08:00-12:30 - Lena: 02-08 02-09 02-10 02-11 02-12")
      cares("all days, and Fridays otherwise for two weeks: " .. what, hub, function() return { day({ date = "2027-01-25", ends_on = "2027-01-29", repeats = "weekly", time_to = "14:00", change = "for_good" }), on("2027-02-05", "friday", { time_to = "12:30", change = "once", repeats_until = "2027-02-14" }) } end, {},
        "08:00-14:00 - Lena: " .. MON_TO_THU .. "; 08:00-12:30 - Lena: 02-05 02-12")
      cares("Mondays, and not on Wednesdays, and not on Thursdays: " .. what, hub, function() return { on("2027-02-01", "monday", { time_to = "14:00" }), on("2027-02-03", "wednesday", { cancelled = true }), on("2027-02-04", "thursday", { cancelled = true }) } end, {},
        "08:00-14:00 - Lena: 02-01 02-08; " .. ALL .. "02-02 02-05 02-09 02-12")
    end
    cares("the first Tuesday is off, and the next one is in the week of the next change", weekdays({ skips = "2027-02-02" }), function()
      return { on("2027-02-01", nil, { ends_on = "2027-02-04", time_to = "14:00" }), on("2027-02-08", nil, { ends_on = "2027-02-12", time = "09:00", time_to = "15:00" }) }
    end, {}, "08:00-14:00 - Lena: 02-01 02-03 02-04; " .. ALL .. "02-05; 09:00-15:00 - Lena: 02-08 02-09 02-10 02-11 02-12")
    cares("all days, and all of them once more, without a word of how often", weekdays({ skips = "2027-02-08" }), function()
      return { day({ date = "2027-02-01", repeats = "weekdays", time_to = "14:00", change = "for_good" }), day({ date = "2027-02-08", time = "09:00", time_to = "15:00", change = "for_good" }), on("2027-02-10", "wednesday", { cancelled = true }) }
    end, {}, "08:00-14:00 - Lena: " .. BEFORE .. "; 09:00-15:00 - Lena: 02-09 02-11 02-12")
    case("Tuesdays, and then until 12:30, without a word of which days", function()
      weekdays({ repeats_until = "2027-02-05", series = "group 301" })()
      event(302, "Day care", "2027-02-08", { owner = LENA, time = "08:00", time_to = "17:00", repeats = "weekdays", series = "group 301" })
    end, function()
      return { on("2027-02-02", "tuesday", { time = "09:00", time_to = "15:00" }), day({ date = "2027-02-15", time_to = "12:30", change = "for_good" }) }
    end, {}, "Day care", "2027-02-01", "2027-02-17", ALL .. "02-01 02-03 02-04 02-05; 09:00-15:00 - Lena: 02-02 02-09; 08:00-17:00 - Lena: 02-08 02-10 02-11 02-12; 08:00-12:30 - Lena: 02-15 02-17; 09:00-12:30 - Lena: 02-16", true)
    cares("not on Tuesdays, of which only a later part has some", function()
      weekdays({ repeats_until = "2027-02-05", series = "group 301", skips = "2027-02-02" })()
      event(302, "Day care", "2027-02-08", { owner = LENA, time = "08:00", time_to = "17:00", repeats = "weekdays", series = "group 301" })
    end, function() return { on("2027-02-02", "tuesday", { cancelled = true }) } end, {}, ALL .. "02-01 02-03 02-04 02-05; 08:00-17:00 - Lena: 02-08 02-10 02-11 02-12")
    -- "Every weekday from 7:30 to 15:30, and on Fridays …": what the line for Fridays does not say is as on the other days.
    for what, hub in pairs({ weekdays = weekdays(), ["a block"] = block, five = five }) do
      for how, all in pairs({ weekdays = { repeats = "weekdays" }, ["a block"] = { ends_on = "2027-02-05", repeats = "weekly" }, ["no word of which days"] = {} }) do
        local function every_day(more) return day(plus(plus({ date = "2027-02-01", time = "07:30", time_to = "15:30", change = "for_good" }, all), more)) end
        local text = how .. ", " .. what
        cares("until 13:00: " .. text, hub, function() return { every_day(), on("2027-02-05", "friday", { time_to = "13:00" }) } end, {}, "07:30-15:30 - Lena: " .. MON_TO_THU .. "; 07:30-13:00 - Lena: 02-05 02-12")
        cares("until 13:00, and Friday first: " .. text, hub, function() return { on("2027-02-05", "friday", { time_to = "13:00" }), every_day() } end, {}, "07:30-15:30 - Lena: " .. MON_TO_THU .. "; 07:30-13:00 - Lena: 02-05 02-12")
        cares("in the forest: " .. text, hub, function() return { every_day(), on("2027-02-05", "friday", { location = "Forest" }) } end, {}, "07:30-15:30 - Lena: " .. MON_TO_THU .. "; 07:30-15:30 Forest Lena: 02-05 02-12")
        cares("closed: " .. text, hub, function() return { every_day(), on("2027-02-05", "friday", { cancelled = true }) } end, {}, "07:30-15:30 - Lena: " .. MON_TO_THU)
        cares("only until 14:00, and Mondays in the forest: " .. text, hub, function() return { every_day({ time = NIL, time_to = "14:00" }), on("2027-02-01", "monday", { location = "Forest" }) } end, {},
          "08:00-14:00 Forest Lena: 02-01 02-08; 08:00-14:00 - Lena: 02-02 02-03 02-04 02-05 02-09 02-10 02-11 02-12")
      end
    end
    -- The same for two children, each with an entry of their own: both are named.
    reset()
    weekdays()()
    event(302, "Day care", "2026-11-02", { owner = THEO, time = "08:00", time_to = "15:00", repeats = "weekdays" })
    one = view_of(letter({ on("2027-02-05", "friday", { cancelled = true, about = { "Lena", "Theo" } }) })).entries[1]
    eq(one.notices[1].text, q("Day care") .. ", Lena and Theo, every Fri, ends on 4 February.", "")
    -- Lunch from Monday to Thursday, and a letter that has it on Fridays too: a day more, and never a block that begins on Fridays.
    local MON_TO_FRI, FOUR = "02-01 02-02 02-03 02-04 02-05 02-08 02-09 02-10 02-11 02-12", "02-01 02-02 02-03 02-04 02-08 02-09 02-10 02-11"
    local function four(more) return function() event(301, "Day care", "2026-11-02", plus({ owner = LENA, time = "08:00", time_to = "16:00", repeats = "weekly", ends_on = "2026-11-05" }, more)) end end
    for how, all in pairs({ weekdays = { repeats = "weekdays" }, ["a block"] = { ends_on = "2027-02-05", repeats = "weekly" } }) do
      for _, word in ipairs({ "for_good", NIL }) do
        cares("Fridays too: " .. how, four(), function() return { day(plus({ date = "2027-02-01", change = word }, all)) } end, {}, "08:00-16:00 - Lena: " .. MON_TO_FRI)
      end
      cares("Fridays too, and until 14:00: " .. how, four(), function() return { day(plus({ date = "2027-02-01", time_to = "14:00", change = "for_good" }, all)) } end, {}, "08:00-14:00 - Lena: " .. MON_TO_FRI)
      cares("Fridays too, and it is over on 5 February: " .. how, four({ repeats_until = "2027-02-05" }), function() return { day(plus({ date = "2027-02-01", change = "for_good" }, all)) } end, {}, "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04 02-05")
    end
    local function fridays(more) return { day(plus({ date = "2027-02-05", weekday = "friday", repeats = "weekly", change = "for_good" }, more)) } end
    for _, word in ipairs({ "for_good", NIL }) do
      reset()
      four()()
      local id = letter(fridays({ change = word }))
      one = view_of(id).entries[1]
      eq(one.notices[1].text .. " " .. tostring(one.ticked), q("Day care") .. " is every Mon, Tue, Wed and Thu 08:00. Is this false", "")
    end
    cares("on Fridays, as well", four(), fridays, { { 1, "series", "As well" } }, "08:00-16:00 - Lena: " .. MON_TO_FRI)
    cares("on Fridays until 13:00, as well", four(), function() return fridays({ time = "08:00", time_to = "13:00" }) end, { { 1, "series", "As well" } }, "08:00-16:00 - Lena: " .. FOUR .. "; 08:00-13:00 - Lena: 02-05 02-12")
    cares("on Fridays, instead", four(), fridays, { { 1, "series", "Instead" } }, "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04 02-05 02-12")
    -- (And of what is every weekday the Friday before stays.)
    cares("on Saturdays, instead", weekdays(), function() return { day({ date = "2027-02-06", weekday = "saturday", repeats = "weekly", change = "for_good" }) } end, { { 1, "series", "Instead" } }, "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04 02-05 02-06")
    reset()
    weekdays()()
    local on_saturdays = letter({ day({ date = "2027-02-06", weekday = "saturday", repeats = "weekly", change = "for_good" }) })
    press(on_saturdays, 1, "series", "As well")
    eq(save(on_saturdays).message, "Event " .. q("Day care") .. " added for Lena, Sat 6 Feb 08:00\226\128\14716:00, every week.", "it is not there twice")
    -- "From February on Mondays and Tuesdays": whether it is over on the others is asked.
    local function two_days() return { day({ date = "2027-02-01", ends_on = "2027-02-02", repeats = "weekly", change = "for_good" }) } end
    reset()
    four()()
    local asked = view_of(letter(two_days())).entries[1]
    eq(asked.does.what .. ": " .. asked.notices[1].text .. " " .. (asked.notices[2] or {}).text, "nothing: In the hub already, every Mon and Tue: " .. q("Day care") .. ". In the letter it is not on Wed and Thu.", "")
    eq(asked.open, "others", "")
    eq(asked.notices[2].choices[1].label .. " | " .. asked.notices[2].choices[2].label, "Not any more, from Wed 3 Feb on | It stays as it is", "")
    local over = "08:00-16:00 - Lena: 02-01 02-02 02-08 02-09"
    cares("on Mondays and Tuesdays, of four", four(), two_days, { { 1, "others", "Not any more, from Wed 3 Feb on" } }, over)
    cares("on Mondays and Tuesdays, of a block", block, two_days, { { 1, "others", "Not any more, from Wed 3 Feb on" } }, over)
    cares("on Mondays and Tuesdays, of every weekday", weekdays(), two_days, { { 1, "others", "Not any more, from Wed 3 Feb on" } }, over)
    reset()
    four()()
    local as_it_is = letter(two_days())
    press(as_it_is, 1, "others", "It stays as it is")
    eq(select(2, save(as_it_is)), 400, "there is nothing to save then")
    -- (Nor when a letter that gives these two days other hours is read a second time.)
    local function until_two() return { day({ date = "2027-02-01", ends_on = "2027-02-02", repeats = "weekly", time_to = "14:00", change = "for_good" }) } end
    reset()
    four()()
    eq(save(letter(until_two())).ok, true, "")
    asked = view_of(letter(until_two())).entries[1]
    eq(asked.does.what .. " " .. tostring(asked.open), "nothing nil", "")
    -- (Not where the letter says something of the others itself.)
    local with_the_others = two_days()
    with_the_others[2] = day({ date = "2027-02-03", ends_on = "2027-02-05", repeats = "weekly", time = "08:00", time_to = "12:00", change = "for_good" })
    reset()
    weekdays()()
    asked = view_of(letter(with_the_others)).entries
    eq(tostring(asked[1].open) .. " " .. tostring(asked[2].open) .. " " .. #asked[1].notices .. " " .. #asked[2].notices, "nil nil 1 1", "")
    -- What the hub has begins weeks after what the letter tells of: it is not the same, and nothing of it changes.
    for what, more in pairs({ weekdays = { "2027-02-22", { repeats = "weekdays" } }, ["one weekday"] = { "2027-02-24", { repeats = "weekly" } }, ["a block"] = { "2027-02-22", { ends_on = "2027-02-26", repeats = "weekly" } } }) do
      for how, said in pairs({ none = { change = NIL }, once = { change = "once" } }) do
        reset()
        event(301, "Day care", more[1], plus({ owner = LENA, time = "08:00", time_to = "16:00" }, more[2]))
        local text = what .. ", " .. how
        local id = letter({ on("2027-02-03", "wednesday", plus({ time = "08:00", time_to = "14:00", repeats_until = "2027-02-17" }, said)) })
        if view_of(id).entries[1].open then press(id, 1, "old", "No, a new one") end
        eq(select(2, save(id)), 200, text)
        eq(calendar("Day care", "2027-02-01", "2027-02-21"), "02-03 08:00-14:00, 02-10 08:00-14:00, 02-17 08:00-14:00", text)
        for _, row in ipairs(lib.rows) do if row.id == 301 and row.entity_type == "group" then eq(tostring(row.meta.repeats_until) .. " " .. row.meta.time_to, "nil 16:00", text .. ": the other one is as it was") end end
      end
      reset()
      event(301, "Day care", more[1], plus({ owner = LENA, time = "08:00", time_to = "16:00" }, more[2]))
      eq(view_of(letter({ on("2027-02-03", "wednesday", { change = NIL }) })).entries[1].open, "series", what .. ": it is not there on 3 February yet, she says what it is")
    end
    -- The last of its Tuesdays is off, and the letter changes the Tuesdays from then on: there is none left.
    reset()
    event(301, "Day care", "2026-11-03", { owner = LENA, time = "08:00", time_to = "16:00", repeats = "weekly", repeats_until = "2027-02-09", skips = "2027-02-09" })
    got = view_of(letter({ on("2027-02-09", "tuesday", { time_to = "14:00" }) })).entries[1]
    eq(got.does.what .. ": " .. got.notices[1].text, "new: " .. q("Day care") .. ", every Tue, is over by then.", "nothing of what was before changes")
    cares("not on Tuesdays, and the first one is off", weekdays({ skips = "2027-02-02", repeats_until = "2027-02-10" }), function() return { on("2027-02-02", "tuesday", { cancelled = true }) } end, {}, ALL .. "02-01 02-03 02-04 02-05 02-08 02-10")

    -- The first letter of all: Friday is not there twice, and it says nothing new when it is read again.
    cares("nothing is there yet", function() end, function() return { day({ date = "2027-02-01", repeats = "weekdays", time = "08:00", time_to = "16:00" }), friday({ time = "08:00", time_to = "14:00" }) } end, {}, FRIDAYS)
    -- Which of its days is not said: she is asked, and each answer does what it says.
    local function no_weekday() return { friday({ time_to = "14:00", change = "for_good", weekday = false }) } end
    cares("only that weekday", weekdays(), no_weekday, { { 1, "series", "Only on Fri, from then on" } }, FRIDAYS, false)
    cares("each weekday", weekdays(), no_weekday, { { 1, "series", "Every weekday, from then on" } }, "08:00-16:00 - Lena: 02-01 02-02 02-03 02-04; 08:00-14:00 - Lena: 02-05 02-08 02-09 02-10 02-11 02-12", false)

    -- A chore is one entry on all of its days, and none of them goes without a word.
    for _, more in ipairs({ { details = "Twice" }, { cancelled = true } }) do
      reset()
      todo(301, "Feed the cat", "2026-12-31", { repeats = "weekdays" })
      got = view_of(letter({ plus({ kind = "todo", title = "Feed the cat", date = "2027-01-08", weekday = "friday", repeats = "weekly", change = "for_good" }, more) })).entries[1]
      eq(tostring(got.open) .. ": " .. got.notices[#got.notices].text, "series: " .. q("Feed the cat") .. " is one to-do, every weekday. A change is for all of its days.", "a chore")
    end
  end

  do -- A course that the hub has as single dates.
    local function lesson(more) return plus({ title = "Swimming course", about = { "Theo" } }, more) end
    local function lessons(more) return lesson(plus({ weekday = "tuesday", repeats = "weekly" }, more)) end
    local function dates(...)
      local all = { ... }
      return function() for i, at in ipairs(all) do event(300 + i, "Swimming course", "2027-" .. at, { owner = THEO, time = "16:00", time_to = "17:00", location = "Pool" }) end end
    end
    local FIVE = dates("01-12", "01-19", "01-26", "02-02", "02-09")
    local function course(what, hub, entries, answers, want, again) case(what, hub, entries, answers, "Swimming course", "2027-01-01", "2027-03-01", want, again ~= false) end
    reset()
    FIVE()
    for _, entry in ipairs({ lessons({ date = "2027-01-12", repeats_until = "2027-02-09", time = "16:00" }), lessons({ date = "2027-01-12", repeats_until = "2027-02-09" }), lessons({ repeats_until = "2027-02-09" }) }) do
      local got = view_of(letter({ entry })).entries[1]
      eq(got.does.what .. ": " .. got.notices[1].text, "nothing: In the hub already: " .. q("Swimming course") .. ", Theo, 5 times from Tue 12 Jan to Tue 9 Feb.", "it is there")
    end
    course("a later hour from then on", FIVE, function() return { lesson({ date = "2027-01-26", time = "17:00", change = "for_good" }) } end, {}, "16:00 Pool Theo: 01-12 01-19; 17:00 Pool Theo: 01-26 02-02 02-09")
    course("the same as a series", FIVE, function() return { lessons({ date = "2027-01-26", time = "17:00", change = "for_good" }) } end, {}, "16:00 Pool Theo: 01-12 01-19; 17:00 Pool Theo: 01-26 02-02 02-09")
    course("another place", FIVE, function() return { lessons({ date = "2027-02-02", location = "Hall 2", change = "for_good" }) } end, {}, "16:00 Pool Theo: 01-12 01-19 01-26; 16:00 Hall 2 Theo: 02-02 02-09")
    course("it lasts longer, and one is off", dates("01-12", "01-19", "01-26"), function() return { lessons({ date = "2027-01-12", repeats_until = "2027-02-09", not_on = { "2027-02-02" } }) } end, {}, "16:00 Pool Theo: 01-12 01-19 01-26 02-09")
    course("it ends sooner", FIVE, function() return { lesson({ repeats_until = "2027-01-26", change = "for_good" }) } end, {}, "16:00 Pool Theo: 01-12 01-19 01-26", false)
    course("off for good", FIVE, function() return { lesson({ date = "2027-01-26", cancelled = true, change = "for_good" }) } end, {}, "16:00 Pool Theo: 01-12 01-19", false)
    course("on Thursdays from then on", FIVE, function() return { lesson({ date = "2027-01-28", weekday = "thursday", repeats = "weekly", change = "for_good" }) } end, {}, "16:00 Pool Theo: 01-12 01-19 01-28 02-04 02-11", false)
    -- One of them has an hour of its own: from that one on it is about the others as well, and what is added is as the letter has it.
    local function own_hour(at) return function() FIVE() for _, row in ipairs(lib.rows) do if row.meta and row.meta.date == "2027-" .. at and row.name == "Swimming course" then row.meta.time, row.meta.time_to = "15:00", "16:00" end end end end
    course("from the one with its own hour on", own_hour("01-26"), function() return { lesson({ date = "2027-01-26", time = "17:00", change = "for_good" }) } end, {}, "16:00 Pool Theo: 01-12 01-19; 17:00 Pool Theo: 01-26 02-02 02-09")
    course("another place, also for the one with its own hour", own_hour("02-02"), function() return { lesson({ date = "2027-01-26", location = "Lake", change = "for_good" }) } end, {}, "16:00 Pool Theo: 01-12 01-19; 16:00 Lake Theo: 01-26 02-09; 15:00 Lake Theo: 02-02")
    course("it lasts longer, and the last one has its own hour", own_hour("02-09"), function() return { lessons({ date = "2027-01-12", repeats_until = "2027-02-16", time = "16:00" }) } end, {}, "16:00 Pool Theo: 01-12 01-19 01-26 02-02 02-16; 15:00 Pool Theo: 02-09")
    course("one date alone", FIVE, function() return { lesson({ date = "2027-01-26", time = "17:00", change = "once" }) } end, {}, "16:00 Pool Theo: 01-12 01-19 02-02 02-09; 17:00 Pool Theo: 01-26")
    course("and then every week", FIVE, function() return { lessons({ date = "2027-01-12", time = "16:00" }) } end, { { 1, "after", "Every Tue after that" } }, "16:00 Pool Theo: 01-12 01-19 01-26 02-02 02-09 02-16 02-23")

    -- "Emma's party is cancelled", without its day: the hub has one.
    local function party(more) return plus({ title = "Emma's party", about = { "Lena" } }, more) end
    local function hub() event(301, "Emma's party", "2027-01-23", { owner = LENA, time = "14:00" }) end
    case("called off without a day", hub, function() return { party({ cancelled = true }) } end, {}, "Emma's party", "2027-01-01", "2027-03-01", "")
    reset()
    hub()
    event(302, "Emma's party", "2027-01-30", { owner = LENA, time = "14:00" })
    eq(view_of(letter({ party({ cancelled = true }) })).entries[1].open, "day", "of two she is asked")
  end

  do -- Two trainings a week, and a day that is not printed; holidays with a training of their own; two letters in another order.
    local function training_on(more) return plus({ title = "Football", about = { "Theo" } }, more) end
    local function twice_a_week()
      event(301, "Football", "2026-11-03", { owner = THEO, time = "16:00", repeats = "weekly", location = "Hall 1" })
      event(302, "Football", "2026-11-05", { owner = THEO, time = "17:00", repeats = "weekly", location = "Hall 1" })
    end
    local function on_tuesday(more) return training_on(plus({ weekday = "tuesday", repeats = "weekly", change = "for_good" }, more)) end
    local function on_thursday(more) return training_on(plus({ weekday = "thursday", repeats = "weekly", change = "for_good" }, more)) end
    local function training(what, entries, want, again) case(what, twice_a_week, entries, {}, "Football", "2027-01-04", "2027-01-15", want, again ~= false) end
    training("a hall for each", function() return { on_tuesday({ location = "Hall 2" }), on_thursday({ location = "Hall 3" }) } end, "16:00 Hall 2 Theo: 01-05 01-12; 17:00 Hall 3 Theo: 01-07 01-14")
    training("a hall for one", function() return { on_tuesday({ location = "Hall 2" }) } end, "16:00 Hall 2 Theo: 01-05 01-12; 17:00 Hall 1 Theo: 01-07 01-14")
    training("an hour for each", function() return { on_tuesday({ time = "16:30" }), on_thursday({ time = "18:00" }) } end, "16:30 Hall 1 Theo: 01-05 01-12; 18:00 Hall 1 Theo: 01-07 01-14")

    local function weekly() event(301, "Football", "2026-11-03", { owner = THEO, time = "16:00", repeats = "weekly", location = "Hall 1" }) end
    local function no_training() return training_on({ date = "2027-03-29", ends_on = "2027-04-09", cancelled = true }) end
    local function extra(day, more) return training_on(plus({ date = day, time = "10:00", weekday = FH.dates.weekday_name(day) }, more)) end
    local function holidays(what, entries, answers, want, again) case(what, weekly, entries, answers, "Football", "2027-03-22", "2027-04-14", want, again ~= false) end
    holidays("two extra ones", function() return { no_training(), extra("2027-03-31"), extra("2027-04-07") } end, {}, "16:00 Hall 1 Theo: 03-23 04-13; 10:00 - Theo: 03-31 04-07")
    holidays("they are named first", function() return { extra("2027-03-31"), extra("2027-04-07"), no_training() } end, {}, "16:00 Hall 1 Theo: 03-23 04-13; 10:00 - Theo: 03-31 04-07")
    holidays("one on its own weekday", function() return { no_training(), extra("2027-03-30") } end, {}, "16:00 Hall 1 Theo: 03-23 04-13; 10:00 - Theo: 03-30")
    holidays("another weekday for so long", function() return { no_training(), extra("2027-03-31", { repeats = "weekly", repeats_until = "2027-04-09" }) } end, { { 2, "series", "As well" } }, "16:00 Hall 1 Theo: 03-23 04-13; 10:00 - Theo: 03-31 04-07", false)
    holidays("on another day instead", function() return { no_training(), extra("2027-03-31", { change = "once" }) } end, "first", "16:00 Hall 1 Theo: 03-23 04-13; 10:00 - Theo: 03-31")
    holidays("a camp of that name in it", function() return { no_training(), training_on({ date = "2027-04-06", ends_on = "2027-04-08", time = "09:00", time_to = "15:00" }) } end, "first", "16:00 Hall 1 Theo: 03-23 04-13; 09:00 - Theo: 04-06 04-07 04-08")

    -- An older letter that is read after a newer one is no change of the newer one.
    reset()
    weekly()
    local function from(day, hour) return { on_tuesday({ date = day, time = hour }) } end
    for _, entries in ipairs({ from("2027-01-26", "17:00"), from("2027-03-02", "18:00") }) do eq(select(2, save(letter(entries))), 200, "") end
    local again = view_of(letter(from("2027-01-26", "17:00"))).entries[1]
    eq(again.does.what, "nothing", "the older letter again: " .. again.notices[1].text)

    -- "Add to it" says what it adds before she says yes, and what is moved says to which hour.
    reset()
    event(301, "PE", "2026-11-03", { owner = THEO, time = "10:00", repeats = "weekly" })
    local pe = view_of(letter({ training_on({ title = "Swimming lessons", weekday = "tuesday", repeats = "weekly", date = "2027-02-02", repeats_until = "2027-03-09", time = "10:00", time_to = "11:30" }) })).entries[1]
    eq(pe.notices[1].text, "Is this your " .. q("PE") .. ", 10:00, Theo, every Tue? New: until 11:30, until 9 March.", "")
  end
end

do -- Shifts: one of every week in place of another one of every week, and one of which the letter leaves out all days.
  local function shift(more) return plus({ title = "Late shift", shift = "late", about = { "Jonas" }, date = "2027-01-28", time = "14:00", time_to = "22:00", repeats = "weekly" }, more) end
  reset()
  event(301, "Early shift", "2027-01-07", { owner = JONAS, time = "06:00", time_to = "14:00", repeats = "weekly", kind = "shift" })
  local before = dump()
  local id = letter({ shift({ repeats_until = "2027-02-11" }) })
  eq(select(2, save(id)), 200, "")
  eq(calendar("Early shift", "2027-01-20", "2027-02-20"), "01-21 06:00-14:00, 02-18 06:00-14:00", "each of the weeks is off")
  eq(calendar("Late shift", "2027-01-20", "2027-02-20"), "01-28 14:00-22:00, 02-04 14:00-22:00, 02-11 14:00-22:00", "")
  eq(undo(id).message, "Undone.", "")
  eq(dump(), before, "")
  -- Without an end only the first week is meant to be sure, and it says so.
  local one = view_of(letter({ shift() })).entries[1]
  eq(one.notices[1].text, "In place of " .. q("Early shift") .. " 06:00, Thu 28 Jan. In the weeks after it both are there.", "")
  -- (What was read, and paid for, is not lost.)
  reset()
  one = view_of(letter({ shift({ repeats_until = "2027-02-04", not_on = { "2027-01-28", "2027-02-04" } }) })).entries[1]
  eq(one.does.what .. ": " .. one.notices[1].text, "nothing: The letter leaves out all of its days.", "")
end

do -- One customer number may stand on two contracts.
  local function phone(more) return plus({ kind = "contract", provider = "Example Telecom", contract_kind = "internet_phone", customer_number = "1234567", amount = 40, starts_on = "2025-03-01", details = "Internet at home" }, more) end
  reset()
  eq(select(2, save(letter({ phone() }, { files = 1 }))), 200, "")
  local one = view_of(letter({ phone({ amount = 15, starts_on = "2027-01-01", details = "Mobile phone for Lena" }) }, { files = 1 })).entries[1]
  eq(tostring(one.open), "there", "she is asked")
  one = view_of(letter({ phone({ amount = 42, starts_on = "2027-01-01" }) }, { files = 1 })).entries[1]
  eq(one.does.what, "fill", "a new price is no new contract")
end

do -- Letters about some of the weekdays, about something that has another name in the hub, and what is called off for good.
  local function at(day, fn)
    local today = mah.util.today
    mah.util.today = function() return day end
    fn()
    mah.util.today = today
  end
  local function first(entries) return view_of(letter(entries)).entries[1] end
  local function said(one, key) for _, note in ipairs(one.notices) do if note.key == key then return note end end return {} end
  local function labels(one, key)
    local out = {}
    for _, c in ipairs(said(one, key).choices or {}) do out[#out + 1] = c.label .. (c.chosen and "*" or "") end
    return table.concat(out, " | ")
  end
  -- Reads it, presses what is given, saves, looks, and takes it back.
  local function goes(what, entries, answers, look)
    local before = dump()
    local id = letter(entries)
    for _, one in ipairs(answers) do press(id, one[1], one[2], one[3]) end
    local out, status = save(id)
    eq(status, 200, what .. ": saved " .. tostring(out.error))
    look(out, id)
    eq(undo(id).message, "Undone.", what .. ": undone")
    eq(dump(), before, what .. ": and nothing is left of it")
  end
  local function care(more) return plus({ title = "Day care", about = { "Theo" }, change = "for_good" }, more) end
  local function every_weekday() event(301, "Day care", "2026-09-07", { owner = THEO, repeats = "weekdays", time = "08:00", time_to = "16:00" }) end

  do -- After its last round, and before the day until which it goes.
    reset()
    event(301, "Swimming course", "2026-11-03", { owner = LENA, repeats = "weekly", time = "16:00", repeats_until = "2027-01-31" })
    local next_one = { title = "Swimming course", date = "2027-01-29", weekday = "friday", repeats = "weekly", repeats_until = "2027-03-26", time = "16:00", about = { "Lena" } }
    local fine, one = pcall(first, { next_one })
    truthy(fine, "it can be read: " .. tostring(one))
    if fine then
      eq(labels(one, "series"), "As well | Instead | Leave it out", "")
      goes("the next course", { next_one }, { { 1, "series", "As well" } }, function()
        eq(calendar("Swimming course", "2027-01-20", "2027-02-10"), "01-26 16:00, 01-29 16:00, 02-05 16:00", "")
      end)
    end
  end

  -- Called off for good, and taken back three days later: also more of them than the list of what was removed keeps.
  reset()
  for i = 0, 5 do event(301 + i, "Holiday club", FH.dates.add("2027-02-01", i), { owner = LENA, repeats = "weekly", time = "09:00" }) end
  local before = dump()
  local id = letter({ { title = "Holiday club", date = "2027-02-01", cancelled = true, change = "for_good", about = { "Lena" } } })
  eq(select(2, save(id)), 200, "")
  eq(find("Holiday club"), nil, "all six are off")
  at("2027-01-03", function()
    eq(undo(id).message, "Undone.", "days later")
    eq(dump(), before, "each of them is back")
    eq(#(calendar("Holiday club", "2027-02-01", "2027-02-07"):gsub("[^,]", "")), 5, "and only once")
  end)

  do -- "Sunflower day care" is the day care, or not: she is asked, and one answer goes for all of that title.
    local function sunflower(more) return care(plus({ title = "Sunflower day care", weekday = "friday", repeats = "weekly", date = "2027-02-05", time_to = "14:00" }, more)) end
    reset()
    every_weekday()
    local one = first({ sunflower() })
    eq(one.open, "called", "")
    eq(said(one, "called").text, "Is this your " .. q("Day care") .. ", Theo, every weekday 08:00?", "")
    eq(labels(one, "called"), "Yes, it is | No, something else | Leave it out", "")
    goes("it is", { sunflower(), sunflower({ weekday = "wednesday", date = "2027-02-03", time_to = "15:00" }) }, { { 1, "called", "Yes, it is" } }, function()
      eq(calendar("Day care", "2027-02-01", "2027-02-05"), "02-01 08:00-16:00, 02-02 08:00-16:00, 02-03 08:00-15:00, 02-04 08:00-16:00, 02-05 08:00-14:00", "")
      eq(find("Sunflower day care"), nil, "nothing of the other name is there")
    end)
    goes("it is not", { sunflower() }, { { 1, "called", "No, something else" } }, function()
      eq(calendar("Day care", "2027-02-04", "2027-02-05"), "02-04 08:00-16:00, 02-05 08:00-16:00", "")
      eq(calendar("Sunflower day care", "2027-02-01", "2027-02-12"), "02-05, 02-12", "")
      eq(find("Sunflower day care").description, "Until 14:00.", "the end that has no beginning is in its text")
    end)
    -- Dates of a course are the course.
    reset()
    for i = 0, 5 do event(301 + i, "Swimming course", FH.dates.add("2027-01-12", 7 * i), { owner = LENA, time = "15:00" }) end
    local course = { title = "Swimming course for beginners", date = "2027-01-12", weekday = "tuesday", repeats = "weekly", repeats_until = "2027-02-16", time = "15:00", about = { "Lena" } }
    one = first({ course })
    eq(one.open .. ": " .. said(one, "called").text, "called: Is this your " .. q("Swimming course") .. ", Lena, 6 times from Tue 12 Jan to Tue 16 Feb?", "")
    id = letter({ course })
    press(id, 1, "called", "Yes, it is")
    eq(view_of(id).entries[1].does.what, "nothing", "all of it is there")
  end

  do -- "Class trip to the Baltic Sea" is most likely the class trip of these days.
    reset()
    event(301, "Class trip", "2027-05-10", { owner = LENA, ends_on = "2027-05-14" })
    local one = first({ { title = "Class trip to the Baltic Sea", date = "2027-05-10", ends_on = "2027-05-14", about = { "Lena" } } })
    eq(tostring(one.open), "there", "it is not there twice without a word")
    eq(said(one, "there").text, "Is this your " .. q("Class trip") .. ", Lena?", "")
  end

  do -- "The maths test is now on Thursday": the one that is moved is the one of that name, also with something else on Thursday.
    reset()
    event(301, "Maths test", "2027-01-15", { owner = LENA })
    event(302, "English test", "2027-01-21", { owner = LENA })
    local one = first({ { title = "Maths test", date = "2027-01-21", change = "once", about = { "Lena" } } })
    eq(tostring(one.open), "old", "")
    truthy(said(one, "old").text:find(q("Maths test") .. ", Fri 15 Jan", 1, true), said(one, "old").text)
    goes("it is moved", { { title = "Maths test", date = "2027-01-21", change = "once", about = { "Lena" } } }, { { 1, "old", "Move it" } }, function()
      eq(calendar("Maths test", "2027-01-01", "2027-02-01") .. " and " .. calendar("English test", "2027-01-01", "2027-02-01"), "01-21 and 01-21", "")
    end)
    -- A to-do that is a new one is asked about once.
    reset()
    todo(401, "Hand in the registration form", "2027-01-15", { owner = LENA })
    id = letter({ { kind = "todo", title = "Hand in the registration form", date = "2027-01-29", change = "once", about = { "Lena" } } })
    press(id, 1, "old", "No, a new one")
    eq(tostring(view_of(id).entries[1].open), "nil", "")
    eq(view_of(id).entries[1].does.what, "new", "")
  end

  do -- "The parents' evening is cancelled. New date: 28 January", in two entries, and read again.
    local evening = { { title = "Parents' evening", cancelled = true, about = { "Theo" } }, { title = "Parents' evening", date = "2027-01-28", time = "19:00", about = { "Theo" } } }
    reset()
    event(301, "Parents' evening", "2027-01-21", { owner = THEO, time = "19:00" })
    local one = first(evening)
    truthy(one.ticked and one.does.what ~= "new", "the first is about the old day")
    reset()
    event(301, "Parents' evening", "2027-01-28", { owner = THEO, time = "19:00" })
    one = first(evening)
    eq(one.does.what .. ": " .. one.notices[1].text, "nothing: In the hub already: " .. q("Parents' evening") .. " is on Thu 28 Jan, the new day in this letter.", "the new day is not called off")
    -- Put off with no new day yet: when it is off already, there is nothing to ask.
    reset()
    one = first({ { title = "Theatre trip", change = "once", cancelled = true, about = { "Theo" }, details = "A new date will follow." } })
    eq(tostring(one.open) .. ": " .. one.does.what .. ": " .. one.notices[1].text, "nil: nothing: Called off; the hub does not have it.", "")
  end

  do -- A timetable, read a second time.
    local days, ends = { "monday", "tuesday", "wednesday", "thursday", "friday" }, { "13:10", "15:00", "13:10", "15:00", "12:20" }
    local function timetable()
      local out = {}
      for k = 1, 5 do out[k] = { title = "School", date = FH.dates.add("2027-02-01", k - 1), weekday = days[k], repeats = "weekly", time = "07:55", time_to = ends[k], about = { "Lena" } } end
      return out
    end
    reset()
    event(301, "School", "2026-09-07", { owner = LENA, repeats = "weekdays", time = "07:55", time_to = "13:10" })
    goes("the timetable", timetable(), {}, function()
      eq(calendar("School", "2027-02-08", "2027-02-12"), "02-08 07:55-13:10, 02-09 07:55-15:00, 02-10 07:55-13:10, 02-11 07:55-15:00, 02-12 07:55-12:20", "")
      for i, one in ipairs(view_of(letter(timetable())).entries) do eq(one.does.what .. ": " .. tostring(one.open), "nothing: nil", "again, " .. days[i]) end
    end)
  end

  do -- One child's course is there as single dates, and the letter is for both.
    reset()
    for i = 0, 5 do event(301 + i, "Swimming course", FH.dates.add("2027-01-12", 7 * i), { owner = LENA, time = "15:00" }) end
    local one = first({ { title = "Swimming course", date = "2027-01-12", weekday = "tuesday", repeats = "weekly", repeats_until = "2027-02-16", time = "15:00", about = { "Theo", "Lena" } } })
    local offers = {}
    for _, note in ipairs(one.notices) do offers[#offers + 1] = labels(one, note.key) end
    truthy(table.concat(offers, " | "):find("Add it for Theo", 1, true), table.concat(offers, " | "))
  end

  do -- "Not on Wednesdays any more, but on Fridays", of a club from Monday to Thursday.
    local function club(more) return plus({ title = "Homework club", repeats = "weekly", change = "for_good", about = { "Lena" } }, more) end
    reset()
    event(301, "Homework club", "2026-09-07", { owner = LENA, repeats = "weekly", ends_on = "2026-09-10", time = "14:00", location = "Room 4" })
    goes("another weekday instead", { club({ date = "2027-02-03", weekday = "wednesday", cancelled = true }), club({ date = "2027-02-05", weekday = "friday" }) }, {}, function()
      eq(calendar("Homework club", "2027-02-01", "2027-02-07"), "02-01 14:00 Room 4, 02-02 14:00 Room 4, 02-04 14:00 Room 4, 02-05 14:00 Room 4", "")
    end)
    -- "Now also on Fridays", of four that come every week: at their hour.
    reset()
    for i = 0, 3 do event(301 + i, "Day care", FH.dates.add("2026-09-07", i), { owner = THEO, repeats = "weekly", time = "08:00", time_to = "16:00" }) end
    local friday = { care({ change = false, date = "2027-02-05", weekday = "friday", repeats = "weekly" }) }
    eq(said(first(friday), "series").text, q("Day care") .. " is every Mon, Tue, Wed and Thu 08:00. Is this", "")
    goes("one day more", friday, { { 1, "series", "As well" } }, function()
      eq(calendar("Day care", "2027-02-01", "2027-02-05"), "02-01 08:00-16:00, 02-02 08:00-16:00, 02-03 08:00-16:00, 02-04 08:00-16:00, 02-05 08:00-16:00", "")
    end)
  end

  do -- Day care ends, after a letter has divided it by its weekdays: with the end of the month, and before the change begins.
    for _, ends in ipairs({ "2027-01-31", "2027-03-31" }) do
      reset()
      every_weekday()
      eq(select(2, save(letter({ care({ date = "2027-02-05", weekday = "friday", repeats = "weekly", time_to = "14:00" }) }))), 200, "")
      goes("it ends on " .. ends, { care({ date = ends, repeats = "weekdays", repeats_until = ends }) }, {}, function(out)
        truthy(calendar("Day care", FH.dates.add(ends, -6), ends) ~= "", "it is there until then")
        eq(calendar("Day care", FH.dates.add(ends, 1), "2027-06-30"), "", "and no longer")
        falsy(tostring(out.message):find("stay as before", 1, true), "none of them stays: " .. tostring(out.message))
      end)
    end
  end

  do -- "Cooking duty on 26 January: Mira", and in the hub it is Jonas's.
    local duty = { { kind = "todo", title = "Cooking duty", date = "2027-01-26", about = { "Mira" }, change = "once" } }
    reset()
    todo(401, "Cooking duty", "2027-01-26", { owner = JONAS })
    eq(said(first(duty), "there").text, "In the hub already: " .. q("Cooking duty") .. ", Jonas. In the letter it is Mira's.", "")
    eq(labels(first(duty), "there"), "Leave it | Give it to Mira* | A new one", "")
    goes("it is hers", duty, {}, function(out)
      eq(W.find("note", 401).ownerId, MIRA, "")
      eq(out.message, "Cooking duty: given to Mira.", "")
    end)
    -- Both may be at the dentist on one day.
    reset()
    event(301, "Dentist", "2027-01-26", { owner = JONAS, time = "15:00" })
    eq(tostring(first({ { title = "Dentist", date = "2027-01-26", time = "10:00", about = { "Mira" } } }).open), "there", "she is asked")
    eq(find("Dentist").ownerId, JONAS, "")
  end

  do -- The number in a title is another one now.
    reset()
    todo(401, "Pay 62 euros lunch money", "2027-01-01", { owner = LENA, repeats = "monthly" })
    id = letter({ { kind = "todo", title = "Pay 68 euros lunch money", date = "2027-02-01", repeats = "monthly", change = "for_good", about = { "Lena" } } })
    press(id, 1, "there", "Yes, it is")
    eq(said(view_of(id).entries[1], "title").text, "Its title stays " .. q("Pay 62 euros lunch money") .. ". Change that in the hub.", "")
  end

  do -- The next vaccination has its appointment in the same letter.
    local shot = { kind = "medical_record", record_kind = "vaccination", title = "Vaccination", date = "2026-12-15", next_due = "2027-02-10", next_due_for = "Second vaccination", about = { "Lena" } }
    reset()
    eq(labels(view_of(letter({ shot }, { files = 1 })).entries[1], "book"), "Add the to-do " .. q("Book: Second vaccination") .. "* | No to-do", "")
    eq(labels(view_of(letter({ shot, { title = "Second vaccination", date = "2027-02-10", time = "09:30", about = { "Lena" } } }, { files = 1 })).entries[1], "book"), "Add the to-do " .. q("Book: Second vaccination") .. " | No to-do*", "")
  end

  do -- The end that a letter prints stays, also where it is the one that was there; without one a training is as long as before.
    local function football(more) return { plus({ title = "Football", date = "2027-02-02", time = "16:30", time_to = "18:00", about = { "Theo" } }, more) } end
    local function weekly() event(301, "Football", "2026-09-01", { owner = THEO, repeats = "weekly", time = "17:00", time_to = "18:00" }) end
    for what, one in pairs({
      ["from then on"] = { football({ weekday = "tuesday", repeats = "weekly", change = "for_good" }), "02-02 16:30-18:00, 02-09 16:30-18:00", "every Tue 16:30, until 18:00 as before" },
      ["one time"] = { football({ change = "once" }), "02-02 16:30-18:00, 02-09 17:00-18:00", "at 16:30 instead of 17:00, until 18:00 as before" },
      ["on another day"] = { football({ change = "once", old_date = "2027-02-02", date = "2027-02-04" }), "02-04 16:30-18:00, 02-09 17:00-18:00", "to Thu 4 Feb, 16:30" },
      ["no end is printed"] = { football({ change = "once", time_to = false }), "02-02 16:30-17:30, 02-09 17:00-18:00", "at 16:30 instead of 17:00, until 17:30" },
    }) do
      if one[1][1].time_to == false then one[1][1].time_to = nil end
      reset()
      weekly()
      truthy(first(one[1]).notices[1].text:find(one[3], 1, true), what .. ": it says so: " .. first(one[1]).notices[1].text)
      goes(what, one[1], {}, function() eq(calendar("Football", "2027-02-01", "2027-02-10"), one[2], what) end)
    end
    -- And in the box.
    for _, line in ipairs({ "football now 16:30-18:00", "football on Tuesdays from now on 16:30-18:00", "football every Tuesday 16:30 to 18:00", "from now on football at 16:30-18:00" }) do
      reset()
      weekly()
      eq(select(2, post({ op = "capture", text = line })), 200, line)
      eq(calendar("Football", "2027-01-05", "2027-01-05"), "01-05 16:30-18:00", line)
    end
    -- School that begins with the third lesson is over when it always is.
    reset()
    event(301, "School", "2026-09-07", { owner = LENA, repeats = "weekdays", time = "07:55", time_to = "13:10" })
    goes("a late start", { { title = "School", date = "2027-01-29", time = "09:40", change = "once", about = { "Lena" } } }, {}, function()
      eq(calendar("School", "2027-01-28", "2027-01-29"), "01-28 07:55-13:10, 01-29 09:40-13:10", "")
    end)
    local lessons = { { title = "Lessons begin later", date = "2027-01-29", time = "09:40", change = "once", about = { "Lena" } } }
    eq(said(first(lessons), "there").text, "This changes something. On that day there is " .. q("School") .. " 07:55. Is it this one? At 09:40 instead of 07:55, until 13:10 as before.", "")
    goes("under another name", lessons, { { 1, "there", "It is this one" } }, function() eq(calendar("School", "2027-01-29", "2027-01-29"), "01-29 09:40-13:10", "") end)
  end

  do -- A week in which day care or school has other hours, without the word "change".
    local function week(more) return { plus({ title = "Day care", date = "2027-02-08", ends_on = "2027-02-12", time = "09:00", time_to = "11:00", about = { "Theo" } }, more) } end
    local want = "02-05 08:00-16:00, 02-08 09:00-11:00, 02-09 09:00-11:00, 02-10 09:00-11:00, 02-11 09:00-11:00, 02-12 09:00-11:00, 02-15 08:00-16:00"
    reset()
    every_weekday()
    goes("other hours for a week", week(), {}, function() eq(calendar("Day care", "2027-02-05", "2027-02-15"), want, "all of its days") end)
    eq(first(week({ title = "Day care settling-in" })).open, "called", "under another name she is asked")
    goes("under another name", week({ title = "Day care settling-in" }), { { 1, "called", "Yes, it is" } }, function() eq(calendar("Day care", "2027-02-05", "2027-02-15"), want, "") end)
    -- Also where it is one entry for each weekday.
    reset()
    for i, stop in ipairs({ "13:10", "15:00", "13:10", "15:00", "12:20" }) do event(300 + i, "School", FH.dates.add("2026-09-07", i - 1), { owner = LENA, repeats = "weekly", time = "07:55", time_to = stop }) end
    goes("a week of tests", week({ title = "School", time = "07:55", about = { "Lena" } }), {}, function()
      eq(calendar("School", "2027-02-08", "2027-02-16"), "02-08 07:55-11:00, 02-09 07:55-11:00, 02-10 07:55-11:00, 02-11 07:55-11:00, 02-12 07:55-11:00, 02-15 07:55-13:10, 02-16 07:55-15:00", "")
    end)
    -- A camp of the club's name is one of its own.
    reset()
    event(301, "Football", "2026-09-01", { owner = THEO, repeats = "weekly", time = "17:00" })
    eq(first(week({ title = "Football" })).does.what, "new", "")
  end

  do -- "Football training, Tuesdays at 17:30 from 2 February", and football is on Tuesdays at 17:00: from that day on, and not today.
    local training = { { title = "Football training", date = "2027-02-02", weekday = "tuesday", repeats = "weekly", time = "17:30", about = { "Theo" } } }
    reset()
    event(301, "Football", "2026-09-01", { owner = THEO, repeats = "weekly", time = "17:00" })
    eq(first(training).open, "called", "")
    goes("from February on", training, { { 1, "called", "Yes, it is" } }, function() eq(calendar("Football", "2027-01-25", "2027-02-10"), "01-26 17:00, 02-02 17:30, 02-09 17:30", "") end)
  end

  do -- "Day care closed", which an AI may give as an event of that name, or as "Day care" without school: day care is off then.
    local function closed(more) return { plus({ title = "Day care closed", date = "2027-02-15", about = { "Theo" } }, more) } end
    local there = "02-12 08:00-16:00, 02-16 08:00-16:00"
    for what, one in pairs({
      ["in the title"] = closed(),
      ["and no school"] = closed({ no_school = true }),
      ["no school alone"] = closed({ title = "Day care", no_school = true }),
      ["no day care"] = closed({ title = "No day care" }),
      ["a closing day"] = closed({ title = "Day care: closing day" }),
      ["in German"] = closed({ title = "Day care Schließtag" }),
    }) do
      reset()
      every_weekday()
      eq(first(one).notices[1].text, "Called off: " .. q("Day care") .. ", Mon 15 Feb.", what)
      goes(what, one, {}, function() eq(calendar("Day care", "2027-02-12", "2027-02-16"), there, what) end)
    end
    -- Some days, and under another name, which is a question.
    local weeks = closed({ title = "Sunflower day care closed", date = "2027-08-02", ends_on = "2027-08-13", no_school = true })
    reset()
    every_weekday()
    eq(first(weeks).open, "old", "")
    goes("another name", weeks, { { 1, "old", "Take them off" } }, function() eq(calendar("Day care", "2027-07-30", "2027-08-16"), "07-30 08:00-16:00, 08-16 08:00-16:00", "") end)
    -- The other parent reads it as well.
    local again = letter(weeks)
    press(again, 1, "old", "Take them off")
    save(again)
    eq(said(first(weeks), "old").text, q("Day care") .. " is off already, Mon 2 Aug 2027. Is that it?", "")
    reset()
    every_weekday()
    save(letter(closed()))
    eq(first(closed()).does.what .. ": " .. first(closed()).notices[1].text, "nothing: " .. q("Day care") .. " is off already, Mon 15 Feb.", "")
    -- "No, a new one" asks nothing more.
    reset()
    every_weekday()
    goes("a new one", weeks, { { 1, "old", "No, a new one" } }, function()
      eq(calendar("Sunflower day care closed (no school)", "2027-08-01", "2027-08-02"), "08-02", "")
      eq(calendar("Day care", "2027-08-02", "2027-08-02"), "08-02 08:00-16:00", "")
    end)
    -- A closing day without a name: what is there on that day can be taken off instead. A day without school is what it always was.
    reset()
    every_weekday()
    goes("a closing day of something", { { title = "Closing day", date = "2027-02-15", no_school = true, about = { "Theo" } } }, { { 1, "also", "Only take " .. q("Day care") .. " 08:00 off" } }, function()
      eq(calendar("Day care", "2027-02-12", "2027-02-16") .. calendar("Closing day (no school)", "2027-02-12", "2027-02-16"), there, "")
    end)
    reset()
    event(301, "School", "2026-09-07", { owner = LENA, repeats = "weekdays", time = "07:55" })
    eq(first({ { title = "School closed", date = "2027-02-15", no_school = true, about = { "Lena" } } }).does.what, "new", "")
    -- Closed for some hours, on a weekday from some day on, and for good.
    for what, one in pairs({
      ["from noon on"] = { closed({ time = "12:00", no_school = true }), "02-12 08:00-16:00, 02-15 08:00-12:00, 02-16 08:00-16:00" },
      ["from noon to its end"] = { closed({ time = "12:00", time_to = "16:00" }), "02-12 08:00-16:00, 02-15 08:00-12:00, 02-16 08:00-16:00" },
      ["at its hours"] = { closed({ time = "08:00", time_to = "16:00" }), there },
      ["on Mondays from then on"] = { closed({ weekday = "monday", repeats = "weekly", change = "for_good" }), there },
      ["for good"] = { closed({ change = "for_good" }), "02-12 08:00-16:00" },
    }) do
      reset()
      every_weekday()
      goes(what, one[1], {}, function() eq(calendar("Day care", "2027-02-12", "2027-02-16"), one[2], what) end)
      eq(calendar("Day care", "2027-02-22", "2027-02-22"), "02-22 08:00-16:00", what .. ": undone, and the next one is there")
    end
    -- Nobody's name on it, and it is about nobody in particular.
    reset()
    every_weekday()
    local nobodys = letter(closed({ about = {} }), { side = { about = {} } })
    press(nobodys, 1, "old", "Take it off")
    save(nobodys)
    eq(calendar("Day care", "2027-02-12", "2027-02-16"), there, "")
  end

  do -- A year's closing days are three or more of one title, and each is a day off.
    reset()
    event(301, "Day care", "2026-09-07", { owner = THEO, repeats = "weekdays", time = "08:00", time_to = "16:00" })
    local function closed(day, why, last) return { title = "Day care closed", date = day, ends_on = last, details = why, about = { "Theo" } } end
    goes("a list of closing days", { closed("2027-02-08", "Rose Monday"), closed("2027-05-07", "Bridge day"), closed("2027-08-02", "Summer", "2027-08-13") }, {}, function()
      eq(calendar("Day care", "2027-02-05", "2027-02-09"), "02-05 08:00-16:00, 02-09 08:00-16:00", "")
      eq(calendar("Day care", "2027-05-06", "2027-05-10"), "05-06 08:00-16:00, 05-10 08:00-16:00", "")
      eq(calendar("Day care", "2027-07-30", "2027-08-16"), "07-30 08:00-16:00, 08-16 08:00-16:00", "")
    end)
  end

  do -- "Kindergarten", "Training" and "Project week" at the hour of "Day care", "Football" and "School": the same question
    -- as for a name that is nearly the hub's, and then the days of the letter, from its day on.
    local function day_care() event(301, "Day care", "2026-09-07", { owner = THEO, repeats = "weekdays", time = "08:00", time_to = "16:00" }) end
    local function yes(tag, e, hub, check)
      reset()
      hub()
      local one = { e }
      eq(first(one).open, "called", tag)
      goes(tag, one, { { 1, "called", "Yes, it is" } }, check)
    end
    yes("Fridays", { title = "Kindergarten", date = "2027-02-05", weekday = "friday", repeats = "weekly", time = "08:00", time_to = "14:00", about = { "Theo" } }, day_care, function()
      eq(calendar("Day care", "2027-01-29", "2027-02-01"), "01-29 08:00-16:00, 02-01 08:00-16:00", "")
      eq(calendar("Day care", "2027-02-04", "2027-02-09"), "02-04 08:00-16:00, 02-05 08:00-14:00, 02-08 08:00-16:00, 02-09 08:00-16:00", "")
    end)
    local function football() event(301, "Football", "2026-09-01", { owner = THEO, repeats = "weekly", time = "17:00", time_to = "18:00", location = "Hall 1" }) end
    yes("from a day on", { title = "Training", date = "2027-02-02", weekday = "tuesday", repeats = "weekly", time = "17:00", time_to = "18:30", about = { "Theo" } }, football, function()
      eq(calendar("Football", "2027-01-26", "2027-02-09"), "01-26 17:00-18:00 Hall 1, 02-02 17:00-18:30 Hall 1, 02-09 17:00-18:30 Hall 1", "")
    end)
    yes("all of its days", { title = "Project week", date = "2027-02-01", ends_on = "2027-02-05", time = "08:00", time_to = "12:00", about = { "Theo" } }, day_care, function()
      eq(calendar("Day care", "2027-01-29", "2027-02-08"), "01-29 08:00-16:00, 02-01 08:00-12:00, 02-02 08:00-12:00, 02-03 08:00-12:00, 02-04 08:00-12:00, 02-05 08:00-12:00, 02-08 08:00-16:00", "")
    end)
    -- At another hour the page says what is there, and has no button that would change it from now on.
    local function also(e, hub)
      reset()
      hub()
      local note = said(first({ e }), "also")
      return note and note.text .. " " .. (note.choices and note.choices[1].label or "-") or "nothing"
    end
    local there = "On that day there is also: " .. q("Football") .. " 17:00. "
    local training = { title = "Training", date = "2027-02-02", repeats = "weekly", time = "17:30", about = { "Theo" } }
    eq(also(training, football), there .. "-", "")
    training.date = "2027-01-05"
    eq(also(training, football), there .. "It is this one", "from the next one on")
    -- And of a week of days it says that this is about the first.
    local week = { title = "Project week", date = "2027-02-01", ends_on = "2027-02-05", time = "08:30", time_to = "12:00", about = { "Theo" } }
    eq(also(week, day_care), "On that day there is also: " .. q("Day care") .. " 08:00. Change only Mon 1 Feb", "")
    reset()
    football()
    eq(said(first({ { title = "Sports camp", date = "2027-02-02", ends_on = "2027-02-06", time = "17:00", time_to = "19:00", about = { "Theo" } } }), "there").choices[1].label, "Change only Tue 2 Feb", "")
  end

  -- "No school" is said once.
  reset()
  eq(select(2, save(letter({ { title = "No school (instead of open day)", date = "2027-02-01", no_school = true, about = { "Lena" } } }))), 200, "")
  truthy(find("Instead of open day (no school)"), "")
end

H.finish()
