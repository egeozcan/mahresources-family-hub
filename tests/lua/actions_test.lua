-- Unit tests for the ops behind the hub's buttons, on a small in-memory library.
-- tests/e2e/planning.spec.ts presses the same buttons on a real server.
local H = dofile("tests/lua/harness.lua")
H.load_plugin()
local P = dofile("tests/lua/jsonparse.lua")

local eq, truthy = H.eq, H.truthy
local A = FH.actions
local TODAY = "2026-12-22" -- a Tuesday

local tax = { groups = {}, notes = {}, resources = {}, tags = { to_file = 7 } }
do
  local id = 100
  for _, spec in ipairs(FH.carriers) do
    tax[FH.core.KIND_BUCKET[spec.kind]][spec.key] = id
    id = id + 1
  end
end

-- Tables, not locals: the host's Lua loses what is assigned to an outer local after an error.
local lib, ids = {}, {}
local function reset()
  lib.note, lib.group, lib.resource, ids.next, lib["removed:back"] = {}, {}, {}, 1, nil
  local db = { query_notes = function() return {} end }
  function db.mrql_query(q)
    local kind, id = q:match("^type = (%a+) AND id = (%d+)$")
    if kind then return { items = { lib[kind][tonumber(id)] } } end
    local items = {}
    for _, row in pairs(lib.note) do
      if q:find("meta.bins_of = " .. tostring(row.meta.bins_of) .. " ", 1, true) then items[#items + 1] = row end
    end
    local series = q:match('AND meta.series = "([^"]*)"$')
    for _, rows in ipairs(series and { q:find("noteType", 1, true) and lib.note or lib.group } or {}) do
      for _, row in pairs(rows) do if row.meta.series == series then items[#items + 1] = row end end
    end
    -- The rounds that were put on another day, and what comes every week.
    local whole = q:match(" AND meta.round_of = (%d+)$")
    local weekly = q:find('meta.repeats = "weekly" ORDER', 1, true)
    for _, row in pairs((whole or weekly) and (q:find("noteType", 1, true) and lib.note or lib.group) or {}) do
      if whole and row.meta.round_of == tonumber(whole) or weekly and row.meta.repeats == "weekly" then items[#items + 1] = row end
    end
    -- What is open by that name or nearly.
    local like = q:match('AND name ~ "([^"]*)"$')
    for _, row in pairs(like and lib.note or {}) do if row.noteTypeId == tax.notes.todo and row.meta.status ~= "done" and row.name:lower():find(like:lower(), 1, true) then items[#items + 1] = row end end
    -- The last shifts of a kind, with their hours.
    local shift, shift_too = q:match('AND %(name ~ "([^"]*)" OR name ~ "([^"]*)"%) AND meta%.time != ""')
    for _, row in pairs(shift and lib.group or {}) do
      if row.categoryId == tax.groups.event and row.meta.time and (row.name:lower():find(shift, 1, true) or row.name:lower():find(shift_too, 1, true)) then items[#items + 1] = row end
    end
    -- The other weekday of something: by its name.
    local name = q:match('AND name = "([^"]*)"$')
    for _, row in pairs(name and (q:find("noteType", 1, true) and lib.note or lib.group) or {}) do if row.name:lower() == name:lower() then items[#items + 1] = row end end
    -- What repeats, and the trips: the two that src/51-away.lua and the clashes ask for.
    for _, row in pairs(lib.note) do
      if row.noteTypeId == tax.notes.todo and (row.meta.repeats or row.meta.round_of and q:find("meta.round_of > 0", 1, true)) and row.meta.status ~= "done" and (q:find('meta.repeats != "" AND', 1, true) or q:find('(meta.repeats != "" OR meta.round_of > 0) AND', 1, true) or row.meta.round_of and q:find(" AND meta.round_of > 0 AND", 1, true)) then items[#items + 1] = row end
    end
    -- What was paused.
    for _, row in pairs(q:find('meta.called_off != "" AND', 1, true) and lib.note or {}) do
      if row.noteTypeId == tax.notes.todo and row.meta.called_off and row.meta.status ~= "done" then items[#items + 1] = row end
    end
    for _, row in pairs(lib.group) do
      if row.categoryId == tax.groups.event and (row.meta.repeats or row.meta.round_of) and q:find('(meta.repeats != "" OR meta.yearly = true OR meta.round_of > 0) ORDER', 1, true)
        or row.categoryId == tax.groups.trip and q:find("category = " .. tax.groups.trip .. " ", 1, true) then items[#items + 1] = row end
      if q:find("category = " .. tax.groups.person .. " ", 1, true) and row.categoryId == tax.groups.person then items[#items + 1] = row end
    end
    -- What comes again, by name (src/39-what-rhythm.lua).
    for _, row in pairs(q:find('AND meta.repeats != "" ORDER BY id ASC', 1, true) and lib.group or {}) do
      if row.categoryId == tax.groups.event and row.meta.repeats then items[#items + 1] = row end
    end
    for _, row in pairs(lib.breaks and q:find("meta.ends_on >= ", 1, true) and lib.group or {}) do
      if row.categoryId == tax.groups.event and row.meta.ends_on then items[#items + 1] = row end
    end
    -- Every open to-do, and the documents.
    local all = q:find("ORDER BY id ASC$") and (lib.ask_all and q:find("noteType = " .. tax.notes.todo .. " ", 1, true) and lib.note or q:find("type = resource", 1, true) and lib.resource)
    for _, row in pairs(all or {}) do
      local due = q:match('AND meta%.due = "([^"]*)" ORDER')
      if row.meta.status ~= "done" and (not due or row.meta.due == due) and (not q:find('meta.due != ""', 1, true) or row.meta.due) and (row.noteTypeId == tax.notes.todo or all == lib.resource) then items[#items + 1] = row end
    end
    -- The events around a day, where a test asks for them. A deleted one is still found, as on
    -- the host, until the transaction is through.
    local again = lib.due_that_day and q:match('AND meta%.due = ("[^"]*") AND')
    for _, row in pairs(again and lib.note or {}) do if '"' .. tostring(row.meta.due) .. '"' == again then items[#items + 1] = row end end
    for _, row in pairs(q:find('(meta.due IS NULL OR meta.due = "")', 1, true) and lib.note or {}) do if row.noteTypeId == tax.notes.todo and not row.meta.due and row.meta.status ~= "done" then items[#items + 1] = row end end
    if lib.homes and q:find("category = " .. tax.groups.residence .. " ", 1, true) then items[1] = lib.group[lib.homes] end
    if lib.calendar and q:find('meta.yearly = true OR (meta.date >=', 1, true) then
      for key, row in pairs(lib.calendar) do
        if row.categoryId == tax.groups.event then items[#items + 1] = lib.group[key] or row end
      end
    end
    table.sort(items, function(a, b) return a.name < b.name end)
    return { items = items }
  end
  for _, kind in ipairs({ "note", "group", "resource" }) do
    db["create_" .. kind] = function(o)
      local row = { id = ids.next, name = o.name, description = o.description, entity_type = kind, ownerId = o.owner_id, meta = P.decode(o.meta),
        categoryId = o.category_id, noteTypeId = o.note_type_id, resources = o.resources, tags = {} }
      lib[kind][ids.next] = row
      ids.next = ids.next + 1
      return { id = row.id, name = row.name }
    end
    db["patch_" .. kind] = function(id, o)
      local row = lib[kind][id]
      if o.name then row.name = o.name end
      if o.description then row.description = o.description end
      if o.meta then row.meta = P.decode(o.meta) end
      if o.owner_id then row.ownerId = o.owner_id ~= 0 and o.owner_id or nil end
      return { id = id }
    end
    db["delete_" .. kind] = function(id) lib[kind][id] = nil return true end
  end
  for _, kind in ipairs({ "note", "group" }) do
    db["get_" .. kind] = function(id)
      local row, tags = lib[kind][id], {}
      if not row then return nil end
      for t in pairs(row.tags) do tags[#tags + 1] = { id = t } end
      return { id = id, name = row.name, description = row.description, tags = tags, resources = row.resources or {} }
    end
  end
  H.transactions(db, lib, { "note", "group", "resource", "calendar" })
  function db.add_tags(kind, id, tags) for _, t in ipairs(tags) do lib[kind][id].tags[t] = true end return true end
  function db.remove_tags(kind, id, tags) for _, t in ipairs(tags) do lib[kind][id].tags[t] = nil end return true end
  _G.mah = {
    db = db, kv = { list = function() return {} end, get = function(key) if key == A.ANSWERS then return lib.answers end if key:find("^me:") or key:find("^calls:") or key:find("^away:") or key:find("^changed:") or key:find("^removed:") then return lib[key] end return tax end, delete = function(key) lib[key] = nil end,
      set = function(key, value) if key == A.ANSWERS then lib.answers = value else lib[key] = value end end }, log = function() end,
    util = { today = function() return TODAY end, now = function() return 1766000000.5 end },
    json = { encode = FH.json.encode, decode = P.decode, array = function(t) return FH.json.array(t) end },
  }
end

-- Posts an op the way the browser does. Returns the answer and its status.
local function post(op, principal)
  -- A table: the host's VM forgets what a callback assigned to a local after an error.
  local out = { status = 200 }
  A.run({ body = FH.json.encode(op), principal = principal, status = function(s) out.status = s end, json = function(b) out.body = b end })
  return out.body, out.status
end
local function add(kind, carrier, name, meta, owner)
  local key = kind == "note" and "note_type_id" or "category_id"
  local o = { name = name, owner_id = owner, meta = A.encode_meta(meta or {}) }
  o[key] = FH.core.carrier_id(tax, carrier)
  return mah.db["create_" .. kind](o).id
end

-- Capture ----------------------------------------------------------------------
do
  reset()
  local jonas = add("group", "person", "Jonas Example")
  local r = post({ op = "capture", text = "Jonas: buy cat litter by Friday" })
  eq(r.message, "To-do “buy cat litter” added for Jonas, Fri 25 Dec.", "a line becomes a to-do")
  local note = lib.note[r.undo.id]
  eq(note.ownerId, jonas, "it belongs to whoever does it")
  eq(note.meta.due, "2026-12-25", "with its date")
  eq(note.meta.status, "open", "and is open")
  eq(post(r.undo).message, "Removed again.", "undo takes it back")
  eq(lib.note[note.id], nil, "and it is gone")

  r = post({ op = "capture", text = "climbing every Wednesday 17:00" })
  local group = lib.group[r.undo.id]
  eq(group.meta.repeats, "weekly", "an event repeats")
  eq(group.meta.time, "17:00", "at its time")

  -- What the box showed wins over the line.
  r = post({ op = "capture", text = "dentist Friday 15:30", touched = "kind date time repeats person_id", kind = "event", date = "2026-12-29", time = "08:00",
    repeats = "", person_id = tostring(jonas) })
  group = lib.group[r.undo.id]
  eq(group.meta.date, "2026-12-29", "the date she corrected")
  eq(group.meta.time, "08:00", "the time she corrected")
  eq(group.ownerId, jonas, "the person she chose")
  r = post({ op = "capture", text = "dentist Friday", touched = "kind date person_id", kind = "todo", date = "", person_id = "" })
  eq(lib.note[r.undo.id].meta.due, nil, "a date she cleared stays cleared")

  local answer, status, _ = post({ op = "capture", text = "dentist", touched = "kind date person_id", kind = "event", date = "" })
  eq(status, 400, "an event needs a date")
  eq(answer.error, "When is it? Choose a date.", "and says so")
  answer, status = post({ op = "capture", text = "   " })
  eq(status, 400, "an empty line is refused")
  truthy(answer.error:find("few words", 1, true), "in plain words")
  _, status = post({ op = "capture", text = "x", touched = "kind date person_id", kind = "event", date = "2026-13-01" })
  eq(status, 400, "a broken date is refused")
  _, status = post({ op = "capture", text = "x", touched = "kind date person_id", kind = "nonsense" })
  eq(status, 400, "an unknown kind is refused")
  _, status = post({ op = "capture", text = "x", touched = "kind date person_id", kind = "todo", person_id = "999" })
  eq(status, 400, "a person who is not in the hub is refused")
end

-- Done, again, and undo -----------------------------------------------------------
do
  reset()
  local once = add("note", "todo", "Sign the form", { status = "open", due = "2026-12-20" })
  local r = post({ op = "done", rule = "todo_due", id = once, due = "2026-12-20" })
  eq(lib.note[once].meta.status, "done", "a single job is done")
  eq(lib.note[once].meta.done_on, TODAY, "with the day")
  local again, status, _ = post({ op = "done", rule = "todo_due", id = once, due = "2026-12-20" })
  eq(status, 200, "a second tick finds it done")
  eq(again.message, "Sign the form was ticked off already.", "says so")
  eq(again.undo, nil, "and has nothing to undo")
  post(r.undo)
  eq(lib.note[once].meta.status, "open", "undo opens it again")
  eq(lib.note[once].meta.done_on, nil, "and forgets the day")

  local weekly = add("note", "todo", "Bedding", { status = "open", due = "2026-12-01", repeats = "biweekly" })
  r = post({ op = "done", rule = "todo_due", id = weekly, due = "2026-12-01" })
  eq(lib.note[weekly].meta.due, "2026-12-29", "a late repeating job moves to its next round after today")
  eq(lib.note[weekly].meta.status, "open", "and stays open")
  eq(r.message, "Done: Bedding. Next time Tue 29 Dec.", "and says when")
  post({ op = "done", rule = "todo_due", id = weekly, due = "2026-12-01" })
  eq(lib.note[weekly].meta.due, "2026-12-29", "a double tap does not skip a round")
  post(r.undo)
  eq(lib.note[weekly].meta.due, "2026-12-01", "undo puts the date back")

  local early = add("note", "todo", "Plants", { due = "2026-12-24", repeats = "weekly" })
  post({ op = "done", rule = "todo_due", id = early, due = "2026-12-24" })
  eq(lib.note[early].meta.due, "2026-12-31", "done early, the next round is the one after")

  local visit = add("note", "visit_log", "Dentist", { kind = "dentist", follow_up = "2026-12-20" })
  post({ op = "done", rule = "visit_follow_up", id = visit })
  eq(lib.note[visit].meta.follow_up, nil, "a follow-up is cleared")
  eq(lib.note[visit].meta.followed_up_on, TODAY, "and its day kept")
  eq(lib.note[visit].meta.kind, "dentist", "the other fields stay")
end

-- Renewing and moving ----------------------------------------------------------------
do
  reset()
  local c = add("group", "contract", "Gym", { cancel_by = "2026-10-01", renews_on = "2026-11-01", status = "active" })
  eq(A.renewal_date("contract_cancel_by", "2026-10-01", TODAY), "2027-10-01", "the usual date a year on")
  eq(A.renewal_date("contract_cancel_by", "2020-02-29", TODAY), "2027-02-28", "never one that has passed, or no date at all")
  local r = post({ op = "renew", rule = "contract_cancel_by", id = c, date = "2027-10-01" })
  eq(lib.group[c].meta.cancel_by, "2027-10-01", "the cancel-by date rolls on")
  eq(lib.group[c].meta.renews_on, "2027-11-01", "and the renewal keeps its distance")
  post(r.undo)
  eq(lib.group[c].meta.renews_on, "2026-11-01", "undo restores both")
  local _, status = post({ op = "renew", rule = "contract_cancel_by", id = c, date = "2020-01-01" })
  eq(status, 400, "a date in the past is refused")
  post({ op = "contract_cancelled", id = c })
  eq(lib.group[c].meta.status, "cancelled", "a contract can be marked cancelled")

  local sam, kim = add("group", "person", "Sam Example"), add("group", "person", "Kim Example")
  local t = add("note", "todo", "Call the bank", { due = "2026-12-22" }, sam)
  r = post({ op = "move", rule = "todo_due", id = t, date = "2026-12-26", person_id = tostring(kim) })
  eq(r.message, "Call the bank: moved to Sat 26 Dec, given to Kim.", "a move says what changed")
  eq(lib.note[t].ownerId, kim, "another person")
  post(r.undo)
  eq(lib.note[t].ownerId, sam, "undo gives it back")
  eq(lib.note[t].meta.due, "2026-12-22", "with its date")
  post({ op = "move", rule = "todo_due", id = t, date = "2026-12-23" })
  eq(lib.note[t].ownerId, sam, "a move without a person keeps the person")
  _, status = post({ op = "move", rule = "todo_due", id = t, date = "2026-12-23" })
  eq(status, 400, "a move that changes nothing says so")

  local e = add("group", "event", "Shifts", { date = "2026-12-24", ends_on = "2026-12-26" })
  post({ op = "move", rule = "event_date", id = e, date = "2026-12-30" })
  eq(lib.group[e].meta.ends_on, "2027-01-01", "an event of three days stays three days long")
end

-- One round of something that repeats -----------------------------------------------------
do
  reset()
  local lena = add("group", "person", "Lena Example")
  local climb = add("group", "event", "Climbing", { date = "2026-12-02", time = "17:00", repeats = "weekly" }, lena)
  local r = post({ op = "skip", rule = "event_date", id = climb, date = "2026-12-23" })
  eq(r.message, "Climbing: not on Wed 23 Dec.", "one round is left out")
  eq(FH.dates.next_round("2026-12-02", "weekly", TODAY, lib.group[climb].meta.skips), "2026-12-30", "the next one stays")
  local _, status = post({ op = "skip", rule = "event_date", id = climb, date = "2026-12-23" })
  eq(status, 400, "a second tap is refused")
  post(r.undo)
  eq(lib.group[climb].meta.skips, nil, "undo puts it back")

  r = post({ op = "move", rule = "event_date", id = climb, date = "2026-12-24", only = "2026-12-23", person_id = tostring(lena) })
  eq(r.message, "Climbing: this time on Thu 24 Dec 17:00, instead of Wed 23 Dec.", "one round moves")
  local copy
  for id, row in pairs(lib.group) do if row.name == "Climbing" and id ~= climb then copy = row end end
  eq(copy.meta.date .. " " .. copy.meta.time, "2026-12-24 17:00", "as an event of its own")
  eq(copy.meta.repeats, nil, "that does not repeat")
  eq(copy.ownerId, lena, "and is still hers")
  eq(lib.group[climb].meta.date, "2026-12-02", "the series stays")
  post(r.undo)
  eq(lib.group[copy.id], nil, "undo removes the copy")
  eq(lib.group[climb].meta.skips, nil, "and puts the round back")

  local bins = add("note", "todo", "Bedding", { due = "2026-12-22", repeats = "weekly", done_on = "2026-12-15" })
  post({ op = "skip", rule = "todo_due", id = bins, date = "2026-12-22" })
  eq(lib.note[bins].meta.due, "2026-12-29", "a job skips to its next round")
  eq(lib.note[bins].meta.done_on, "2026-12-15", "without counting as done")
  _, status = post({ op = "skip", rule = "todo_due", id = bins, date = "2026-12-22" })
  eq(status, 400, "a second tap skips no more")
end

-- What a break of several days, a skipped turn and an event with a tick lead to --------------
do
  reset()
  local lena = add("group", "person", "Lena Example", { birthday = "2014-03-01" })
  local jonas = add("group", "person", "Jonas Example", { birthday = "1980-03-01" })
  local climbing = add("group", "event", "Climbing", { date = "2026-12-02", time = "17:00", repeats = "weekly" }, lena)
  add("group", "event", "Choir", { date = "2026-12-03", time = "19:00", repeats = "weekly" }, jonas)
  add("note", "todo", "Pack the climbing kit", { status = "open", due = "2026-12-23", repeats = "weekly" }, lena)
  local bath = add("note", "todo", "Clean the bathroom", { status = "open", due = "2026-12-26", repeats = "weekly", with = "in turns with Jonas" }, lena)
  local r = post({ op = "capture", text = "School holidays 23 December to 6 January" })
  eq(r.offer and r.offer.label, "Skip what repeats then", "a break offers to pause what repeats")
  local page = post(r.offer.op)
  local id = tonumber(page.goto_url:match("#away%-(%d+)$"))
  eq(page.goto_url, "/plugins/family-hub/week?week=2026-12-21&skip=" .. id .. "#away-" .. id, "on the Week page")
  local FH_, env = FH, { tax = FH.core.taxonomy(), today = "2026-12-22", people = FH.ui.people(FH.core.taxonomy()), can_write = true }
  local list, ticked = FH_.away.list(env, lib.group[id]), {}
  for _, one in ipairs(list.rows) do if one.on then ticked[#ticked + 1] = one.row.name end end
  table.sort(ticked)
  eq(table.concat(ticked, ", "), "Climbing, Pack the climbing kit", "the lessons of a child and what is packed for them, no chores and no choir of a grown-up")
  for _, one in ipairs(list.rows) do if one.row.id == bath then eq(one.who, "Lena in turns with Jonas", "who begins, of several rounds") end end
  r = post({ op = "away", carrier = "event", id = id, starts = "2026-12-23", ends = "2027-01-06", items = { "group:" .. climbing } })
  eq(r.message, "Skipped from Wed 23 Dec to Wed 6 Jan: Climbing.", "said with its days")
  eq(lib.group[climbing].meta.skips, "2026-12-23, 2026-12-30, 2027-01-06", "every round of these days")
  eq(lib.group[id].meta.goes_on, "Pack the climbing kit", "what goes on is remembered")
  post(r.undo)
  eq(lib.group[climbing].meta.skips, nil, "undone in one go")
  r = post({ op = "capture", text = "Theatre camp 2 to 5 February" })
  eq(r.offer, nil, "a camp is no break")
  for name, sort in pairs({ ["Winter holidays"] = "school", ["Half-term"] = "school", ["Kita closed"] = "school", ["Holiday in Denmark"] = "away", ["We are away"] = "away", ["Weihnachtsferien"] = "nil", ["Ferien"] = "school", ["Jonas on earlies"] = "nil", ["Lunch break"] = "nil" }) do
    eq(tostring(FH.away.sort_of(name)), sort, "what kind of break: " .. name)
  end

  r = post({ op = "skip", rule = "event_date", id = climbing, date = "2026-12-23" })
  eq(r.offer and r.offer.label, "Skip Pack the climbing kit too", "its bag is not packed either")
  eq(post(r.offer.op).message, "Pack the climbing kit: skipped. Next time Wed 30 Dec.", "in one tap")

  r = post({ op = "skip", rule = "todo_due", id = bath, date = "2026-12-26" })
  eq(r.message .. " " .. r.offer.label, "Clean the bathroom: skipped. Next time Sat 2 Jan, Jonas's turn. Lena does that one", "whose the next one is")
  post(r.offer.op)
  eq(lib.note[bath].ownerId .. " " .. lib.note[bath].meta.with, lena .. " in turns with Jonas", "and Lena may have it all the same")

  r = post({ op = "skip_until", id = climbing, date = "2027-01-11" })
  eq(r.message, "Climbing: not on Wed 30 Dec and Wed 6 Jan. It goes on Wed 13 Jan.", "until a day is every time before it")
  eq(lib.group[climbing].meta.skips, "2026-12-23, 2026-12-30, 2027-01-06", "skipped")

  r = post({ op = "capture", text = "football practice every day 17:00" })
  eq(r.offer and r.offer.label, "Make it a to-do", "what comes every day at a time may want a tick")
  r = post(r.offer.op)
  eq(r.message, "football practice: a to-do now, to be ticked off.", "said")
  local made = tonumber(r.url:match("%d+$"))
  local meta = lib.note[made].meta
  eq(meta.due .. " " .. meta.time .. " " .. meta.repeats .. " " .. meta.status, "2026-12-22 17:00 daily open", "with its time and rhythm")
  r = post({ op = "turn_into", carrier = "todo", id = made })
  eq(r.message, "football practice: on the calendar now, with nothing to tick.", "and back")
  eq(lib.note[made], nil, "it is one entry all along")

  -- One time that was changed and skipped then is called off, and can be put back.
  local chess = add("group", "event", "Chess", { date = "2026-12-23", time = "17:00", repeats = "weekly" }, lena)
  post({ op = "move", rule = "event_date", id = chess, only = "2026-12-23", time = "18:00", span = "once" })
  local once
  for key, row in pairs(lib.group) do if row.meta.round_of == chess then once = key end end
  r = post({ op = "delete", carrier = "event", id = once, once = true })
  eq(r.message, "Chess: not on Wed 23 Dec.", "skipped")
  eq(lib.group[chess].meta.called_off, "2026-12-23", "and the Week page knows")
  local undone = r.undo
  eq(post({ op = "put_back", rule = "event_date", id = chess, date = "2026-12-23" }).message, "Chess: back on Wed 23 Dec.", "put back")
  eq(tostring(lib.group[chess].meta.skips) .. tostring(lib.group[chess].meta.called_off), "nilnil", "as it usually is")
  lib.group[chess].meta.skips, lib.group[chess].meta.called_off = "2026-12-23", "2026-12-23"
  post(undone)
  eq(lib.group[chess].meta.called_off, nil, "undone, it takes place")
  for key, row in pairs(lib.group) do if row.name == "Chess" then lib.group[key] = nil end end
  -- What comes every day and goes to Saturday says that the days before are free. An end the
  -- next day is said.
  local cat = add("note", "todo", "Cat litter", { status = "open", due = "2026-12-23", repeats = "daily" }, lena)
  eq(post({ op = "move", rule = "todo_due", id = cat, date = "2026-12-26" }).message, "Cat litter: moved to Sat 26 Dec, and not on the days before it.", "a daily one")
  lib.note[cat] = nil

  -- One time that was put on another day goes where the series goes.
  local judo = add("group", "event", "Judo", { date = "2026-12-04", time = "15:00", repeats = "weekly" }, lena)
  post({ op = "move", rule = "event_date", id = judo, only = "2027-01-08", date = "2027-01-09", span = "once" })
  local function moved_one() for key, row in pairs(lib.group) do if row.meta.round == "2027-01-08" then return key, row end end end
  truthy(moved_one(), "Saturday, this once")
  r = post({ op = "move", rule = "event_date", id = judo, name = "Judo club" })
  eq(select(2, moved_one()).name, "Judo club", "a new name is for all of them")
  post(r.undo)
  eq(select(2, moved_one()).name, "Judo", "and so is its undo")
  r = post({ op = "move", rule = "event_date", id = judo, only = "2026-12-25", time = "15:30", time_to = "", span = "every" })
  truthy(r.message:find("Sat 9 Jan stays as it is.", 1, true), "another time is not: it says so")
  post(r.undo)
  r = post({ op = "move", rule = "event_date", id = judo, repeats_until = "2027-01-01" })
  eq(r.message, "Judo: until Fri 1 Jan. Sat 9 Jan is off, too.", "to stop takes it along")
  eq(moved_one(), nil, "gone")
  post(r.undo)
  truthy(moved_one(), "and back")
  r = post({ op = "delete", carrier = "event", id = judo })
  eq(r.message, "Removed Judo, also Sat 9 Jan.", "to remove as well")
  eq(moved_one(), nil, "nobody goes there once more")
  post(r.undo)
  local _, again = moved_one()
  eq(lib.group[again.meta.round_of].name, "Judo", "undone, it stands in for the series again, under its new number")

  -- Two days at two times: who goes along on one of them says that the other stays as before.
  local swim_tue = add("group", "event", "Swimming lesson", { date = "2026-12-22", time = "15:30", repeats = "weekly" }, lena)
  local swim_fri = add("group", "event", "Swimming lesson", { date = "2026-12-25", time = "15:00", repeats = "weekly" }, lena)
  r = post({ op = "move", rule = "event_date", id = swim_tue, with = "Mira", span = "every" })
  truthy(r.message:find("Friday stays as before.", 1, true) and r.offer, "said, whatever else is different: " .. r.message)
  r = post({ op = "delete", carrier = "event", id = swim_tue })
  eq(r.message, "Removed Swimming lesson on Tuesday. Friday stays as before.", "and to remove says which day")
  post(r.undo)
  for key, row in pairs(lib.group) do if row.name == "Swimming lesson" and key ~= swim_fri then swim_tue = key end end
  lib.group[swim_fri].meta.series, lib.group[swim_fri].meta.repeats_until = "s9", "2027-01-08"
  local later = add("group", "event", "Swimming lesson", { date = "2027-01-15", time = "16:00", repeats = "weekly", series = "s9" }, lena)
  r = post({ op = "delete", carrier = "event", id = swim_tue })
  eq(r.message, "Removed Swimming lesson on Tuesday. Friday stays as before.", "a Friday in two parts is one Friday")
  lib.group[swim_fri], lib.group[later] = nil, nil

  -- From a later round on it is another day: the moved one follows, and finds its way back.
  local climb = add("group", "event", "Climbing club", { date = "2026-12-02", time = "17:00", repeats = "weekly" }, lena)
  r = post({ op = "move", rule = "event_date", id = climb, only = "2027-01-20", time = "16:00", span = "once" })
  local lone = r.undo.ops[1].id
  r = post({ op = "move", rule = "event_date", id = climb, only = "2027-01-13", date = "2027-01-14", span = "every" })
  truthy(r.message:find("Wed 20 Jan stays as it is.", 1, true), "the one time stays")
  eq(lib.group[lone].meta.round .. " " .. lib.group[lone].meta.usual, "2027-01-21 Thu 17:00", "but its usual day is Thursday now")
  local early
  for key, row in pairs(lib.group) do if row.name == "Climbing club" and row.meta.repeats_until then early = key end end
  local shown = FH.hub.agenda("2026-12-22", { events = { items = { lib.group[early], lib.group[climb] } } }, "2027-01-04", "2027-01-11")
  eq(shown[1].goes_on and shown[1].goes_on.from, "2027-01-14", "the part before the change knows that it goes on")
  eq(FH.hub.is_last(shown[1]), false, "its last round is not the last time")
  r = post({ op = "usual", rule = "event_date", id = lone })
  eq(r.message, "Climbing club: back to Thu 21 Jan 17:00.", "back on the new day")
  eq(lib.group[climb].meta.skips, nil, "where it stands again")
  post(r.undo)
  lib.group[climb].meta.date = "2027-01-15"
  eq(select(2, post({ op = "usual", rule = "event_date", id = lone })), 400, "nothing is lost where it does not come any more")
  lib.group[climb], lib.group[early], lib.group[lone] = nil, nil, nil

  -- Piano on Monday and Thursday: the boxes know both days.
  local monday = add("group", "event", "Piano", { date = "2026-12-07", time = "17:00", repeats = "weekly" }, lena)
  local thursday = add("group", "event", "Piano", { date = "2026-12-10", time = "17:00", repeats = "weekly" }, lena)
  local items = FH.hub.agenda("2026-12-22", { events = { items = { lib.group[monday], lib.group[thursday] } } }, "2026-12-28", "2027-01-04")
  eq(tostring(items[1].also_days[4]) .. tostring(items[2].also_days[1]), "truetrue", "each knows the other")
  local form = FH.hub.move_form(items[1], "x", { today = "2026-12-22", people = {}, can_write = true })
  truthy(form:find('id="x-also-4" value="4" checked', 1, true) and not form:find('id="x-also-5" value="5" checked', 1, true), "Thursday is ticked, Friday is not")
  r = post({ op = "move", rule = "event_date", id = monday, only = "2026-12-28", also = { "4", "5" }, also_was = { 4 } })
  eq(r.message, "Piano: every Fri as well, from Fri 1 Jan.", "what was ticked already is no change")
  post(r.undo)
  r = post({ op = "move", rule = "event_date", id = monday, only = "2026-12-28", also = {}, also_was = { 4 } })
  eq(r.message, "Piano: no longer on Thursday, from Mon 28 Dec on.", "unticked, it ends")
  eq(lib.group[thursday].meta.repeats_until, "2026-12-27", "with its past")
  post(r.undo)
  eq(lib.group[thursday].meta.repeats_until, nil, "and back")

  -- Two weekdays are two entries: after Monday's comes Thursday's.
  local mon = add("note", "todo", "Hoover", { status = "open", due = "2026-12-21", repeats = "weekly" }, jonas)
  add("note", "todo", "Hoover", { status = "open", due = "2026-12-24", repeats = "weekly" }, jonas)
  eq(post({ op = "done", rule = "todo_due", id = mon, due = "2026-12-21" }).message, "Done: Hoover. Next time Thu 24 Dec.", "the nearest of them")
  local shirts = add("note", "todo", "Iron shirts", { status = "open", due = "2026-12-22", repeats = "weekly" }, jonas)
  eq(post({ op = "move", rule = "todo_due", id = shirts, repeats = "biweekly" }).message, "Iron shirts: every 2 weeks. Still due today, then Tue 5 Jan.", "the open one is not skipped over")
  local plants = add("note", "todo", "Water the plants", { status = "open", due = "2026-12-22", repeats = "weekly", repeats_until = "2026-12-22" }, jonas)
  eq(post({ op = "done", rule = "todo_due", id = plants, due = "2026-12-22" }).message, "Done: Water the plants. That was the last time.", "the last one says so")
  truthy(FH.hub.repeat_options("month_weekday", "2026-12-22"):find("Every month on the fourth Tuesday", 1, true), "the rhythm names its day")
end

-- The entry itself: name, rhythm, end, time ------------------------------------------------
do
  reset()
  local lena = add("group", "person", "Lena Example")
  local piano = add("group", "event", "Piano", { date = "2026-12-01", time = "17:00", repeats = "weekly", skips = "2026-12-15" }, lena)
  local r = post({ op = "move", rule = "event_date", id = piano, only = "2026-12-22", name = "Piano lesson", repeats = "weekly", repeats_until = "2027-06-30" })
  eq(r.message, "Piano lesson: until Wed 30 Jun 2027.", "a new name and an end")
  eq(lib.group[piano].name .. " " .. lib.group[piano].meta.repeats_until, "Piano lesson 2027-06-30", "both are kept")
  eq(lib.group[piano].meta.skips, "2026-12-15", "the week that was left out stays out")
  post(r.undo)
  eq(lib.group[piano].name .. " " .. tostring(lib.group[piano].meta.repeats_until), "Piano nil", "undo takes back both")

  r = post({ op = "move", rule = "event_date", id = piano, only = "2026-12-22", name = "Piano", repeats = "biweekly", repeats_until = "" })
  eq(r.message, "Piano: every 2 weeks. Next: today, then Tue 5 Jan.", "another rhythm, and which of the weeks")
  eq(lib.group[piano].meta.date, "2026-12-22", "counted from the round she looked at, when the first would leave it out")
  local _, status = post({ op = "move", rule = "event_date", id = piano, name = "Piano", repeats = "biweekly", repeats_until = "" })
  eq(status, 400, "nothing changed")
  _, status = post({ op = "move", rule = "event_date", id = piano, name = "Piano", repeats = "biweekly", repeats_until = "2026-12-01" })
  eq(status, 400, "an end before the start is refused")
  r = post({ op = "move", rule = "event_date", id = piano, name = "Piano", repeats = "", repeats_until = "" })
  eq(r.message, "Piano: only once.", "and once is possible as well")

  r = post({ op = "capture", text = "call the dentist tomorrow 9:00" })
  local call = r.undo.id
  eq(lib.note[call].meta.due .. " " .. lib.note[call].meta.time, "2026-12-23 09:00", "a to-do has a time")
  r = post({ op = "move", rule = "todo_due", id = call, date = "2026-12-23", time = "11:30" })
  eq(r.message, "call the dentist: now at 11:30.", "that can change")

  r = post({ op = "capture", text = "water the plants every week until 29 December" })
  local plants = r.undo.id
  eq(lib.note[plants].meta.repeats_until, "2026-12-29", "a to-do ends as well")
  post({ op = "done", rule = "todo_due", id = plants, due = "2026-12-22" })
  eq(lib.note[plants].meta.due, "2026-12-29", "one more round")
  post({ op = "done", rule = "todo_due", id = plants, due = "2026-12-29" })
  eq(lib.note[plants].meta.status, "done", "after the last one it is done")

  local visit = add("note", "visit_log", "Dentist Theo", { follow_up = "2026-12-01" }, lena)
  post({ op = "book", rule = "visit_follow_up", id = visit, date = "2027-01-12", time = "14:00" })
  eq(lib.note[visit].meta.booked_for, "2027-01-12", "the check-up is booked")
  local booked
  for _, row in pairs(lib.group) do if row.name == "Dentist Theo" then booked = row end end
  eq(booked.meta.date .. " " .. tostring(booked.ownerId), "2027-01-12 " .. lena, "as an event of the same person")
end

-- No date, no name, twice the same, and the same person twice ---------------------------------
do
  reset()
  local sam = add("group", "person", "Sam Example", { role = "parent" })
  add("group", "person", "Theo Example", { role = "child", birthday = "2019-05-01" })
  local r = post({ op = "capture", text = "call the plumber" })
  eq(r.message, "To-do “call the plumber” added under “To do, no date yet”. Whose job is it?", "it asks, and says where it went")
  eq(#r.offer.choices .. r.offer.choices[1].label, "2Sam", "with those who can do it, and all of us")
  post(r.offer.choices[1].op)
  eq(lib.note[r.undo.id].ownerId, sam, "one tap answers")
  eq(post({ op = "capture", text = "Sam: call the gardener tomorrow" }).offer, nil, "with a name there is nothing to ask")

  local form = add("note", "todo", "Form", { due = "2026-12-23", time = "09:00" }, sam)
  r = post({ op = "move", rule = "todo_due", id = form, date = "", time = "09:00", person_id = tostring(sam) })
  eq(r.message, "Form: no date any more.", "a date can be taken off")
  eq(tostring(lib.note[form].meta.due) .. tostring(lib.note[form].meta.time), "nilnil", "and its time with it")
  post(r.undo)
  eq(lib.note[form].meta.due .. lib.note[form].meta.time, "2026-12-2309:00", "undone")
  local daily = add("note", "todo", "Cat", { due = "2026-12-23", repeats = "daily" })
  eq(select(2, post({ op = "move", rule = "todo_due", id = daily, date = "" })), 400, "what repeats needs a day")

  local dentist = add("group", "event", "Dentist", { date = "2026-12-23", time = "15:30", with = "Sam" })
  r = post({ op = "move", rule = "event_date", id = dentist, date = "2026-12-23", time = "15:45", person_id = tostring(sam), with = "Sam" })
  eq(r.error, "Sam is chosen twice. Choose somebody else under Who or With.", "nobody is dropped without a word")
end

-- One Save, who ticked it, and taking a tick back later --------------------------------------
do
  reset()
  local sam = add("group", "person", "Sam Example")
  local climb = add("group", "event", "Climbing", { date = "2026-12-02", time = "17:00", time_to = "18:30", repeats = "weekly" })
  local r = post({ op = "move", rule = "event_date", id = climb, only = "2026-12-23", date = "2026-12-24", time = "18:00", time_to = "18:30", with = "", person_id = "",
    name = "Climbing club", repeats = "weekly", repeats_until = "", span = "once" })
  eq(r.message, "Climbing: this time on Thu 24 Dec 18:00, instead of Wed 23 Dec. It is “Climbing club” then.", "another name for this round")
  local copy
  for id, row in pairs(lib.group) do if id ~= climb and row.name == "Climbing club" then copy = row end end
  eq(copy.meta.time .. " " .. copy.meta.time_to, "18:00 19:30", "an hour later, and as long as before")
  post(r.undo)
  eq(lib.group[climb].name .. " " .. tostring(lib.group[climb].meta.skips), "Climbing nil", "one undo for both")

  r = post({ op = "move", rule = "event_date", id = climb, only = "2026-12-23", date = "2026-12-23", time = "16:00", span = "every", name = "Club", repeats_until = "2027-01-31" })
  eq(lib.group[climb].name .. " " .. lib.group[climb].meta.time .. " " .. lib.group[climb].meta.repeats_until, "Club 16:00 2027-01-31", "every time")
  post(r.undo)
  local meta = lib.group[climb].meta
  eq(lib.group[climb].name .. " " .. meta.time .. " " .. meta.time_to .. " " .. tostring(meta.repeats_until), "Climbing 17:00 18:30 nil", "undone at once, two changes of one entry")

  local cat = add("note", "todo", "Litter box", { due = "2026-12-22", repeats = "daily" })
  lib["me:3"] = tostring(sam)
  post({ op = "done", rule = "todo_due", id = cat, due = "2026-12-22" }, { role = "editor", userId = 3, username = "home" })
  eq(lib.note[cat].meta.done_by, "Sam Example", "it says who ticked it")
  local at = P.decode(lib.note[cat].meta.done_undo).at
  local _, status = post({ op = "undone", id = cat, at = "1" })
  eq(status, 400, "another tick is not taken back")
  post({ op = "undone", id = cat, at = at })
  meta = lib.note[cat].meta
  eq(meta.due .. " " .. tostring(meta.done_on) .. tostring(meta.done_by) .. tostring(meta.done_undo), "2026-12-22 nilnilnil", "open again as it was")
  -- Each round that was done is kept, and an undone one goes again.
  local bed = add("note", "todo", "Bedding, big", { due = "2026-12-21", repeats = "weekly", rounds = "2026-12-14 Sam Example" }, sam)
  r = post({ op = "done", rule = "todo_due", id = bed, due = "2026-12-21" })
  eq(lib.note[bed].meta.rounds, "2026-12-21 > 2026-12-22 Sam Example, 2026-12-14 Sam Example", "the day it was due, the day it was done, and whose it was")
  local rounds = FH.rules.rounds(lib.note[bed].meta)
  eq(rounds[1].due .. rounds[1].done .. rounds[1].who .. rounds[2].done, "2026-12-212026-12-22Sam Example2026-12-14", "read again")
  post(r.undo)
  eq(lib.note[bed].meta.rounds, "2026-12-14 Sam Example", "without the round that was opened again")
  eq(#FH.rules.rounds({ rounds = "nonsense, 2026-13-40 X" }), 0, "what is no round is left out")
  local many = {}
  for i = 1, FH.rules.ROUNDS do many[i] = "2026-01-01 A" end
  local fish = add("note", "todo", "Fish", { due = "2026-12-22", repeats = "daily", rounds = table.concat(many, ", ") }, sam)
  post({ op = "done", rule = "todo_due", id = fish, due = "2026-12-22" })
  eq(#FH.rules.rounds(lib.note[fish].meta), FH.rules.ROUNDS, "not more than fit")
  -- The round that is due is called off like a later one: it stays in sight, and can come back.
  post({ op = "skip", rule = "todo_due", id = fish, date = "2026-12-23" })
  eq(lib.note[fish].meta.due .. " " .. lib.note[fish].meta.called_off, "2026-12-24 2026-12-23", "skipped, and said so")
  lib.note[bed], lib.note[fish] = nil, nil
  local old = add("note", "todo", "Old", { status = "done", done_on = "2026-12-21" })
  post({ op = "undone", id = old })
  eq(lib.note[old].meta.status, "open", "one that was ticked elsewhere opens as well")
end

-- Bin day is somebody's job ----------------------------------------------------------------
do
  reset()
  local sam = add("group", "person", "Sam Example")
  local home = add("group", "residence", "Main Home", { trash_days = { "tuesday", "friday" } })
  local r = post({ op = "bins", id = home, person_id = tostring(sam) })
  eq(r.message, "Bins out is Sam's job now, every week.", "bin day becomes a chore")
  local days = {}
  for _, row in pairs(lib.note) do days[#days + 1] = row.meta.due .. " " .. row.meta.repeats .. " " .. row.meta.bins_of .. " " .. row.ownerId end
  table.sort(days)
  eq(table.concat(days, "; "), "2026-12-22 weekly " .. home .. " " .. sam .. "; 2026-12-25 weekly " .. home .. " " .. sam, "one for each bin day")
  local _, status = post({ op = "bins", id = home })
  eq(status, 400, "not twice")
  post(r.undo)
  eq(next(lib.note), nil, "undo takes them back")
  post({ op = "bins", id = home, date = TODAY, done = true })
  days = {}
  for _, row in pairs(lib.note) do days[#days + 1] = row.meta.due .. " " .. tostring(row.meta.done_on) end
  table.sort(days)
  eq(table.concat(days, "; "), "2026-12-25 nil; 2026-12-29 2026-12-22", "a tick settles today's")
  r, status = post({ op = "bins", id = home, date = TODAY, done = true })
  truthy(status ~= 400 and r.message:find("ticked off already", 1, true), "the second one to tick is told so")

  -- After a holiday they go out a day later, or not at all, also while they are nobody's.
  local function state()
    local all = {}
    for _, row in pairs(lib.note) do all[#all + 1] = row.meta.due .. " " .. tostring(row.meta.moved) .. " " .. tostring(row.meta.called_off) .. " " .. tostring(row.meta.round_of ~= nil) end
    table.sort(all)
    return table.concat(all, "; ")
  end
  for id in pairs(lib.note) do lib.note[id] = nil end
  r = post({ op = "move", rule = "bin_day 2026-12-25", id = home, only = "2026-12-25", date = "2026-12-26" })
  eq(state(), "2026-12-22 nil nil false; 2026-12-26 2026-12-25 > 2026-12-26 nil false", "this Friday's go out on Saturday")
  post(r.undo)
  eq(next(lib.note), nil, "and nothing is left when that is undone")
  r = post({ op = "skip", rule = "bin_day 2026-12-25", id = home, date = "2026-12-25" })
  eq(state(), "2026-12-22 nil nil false; 2027-01-01 nil 2026-12-25 false", "or are left out")
  post(r.undo)
  r = post({ op = "move", rule = "bin_day 2027-01-01", id = home, only = "2027-01-01", date = "2027-01-02" })
  eq(state(), "2026-12-22 nil nil false; 2026-12-25 nil nil false; 2027-01-02 nil nil true", "a later round as an entry of its own")
  post(r.undo)
  eq(next(lib.note), nil, "which goes as well")

  -- Its menu is the one of every chore: another rhythm, a time and a name from now on, an end.
  local item = { rule = "bin_day", carrier = "residence", id = home, title = "Bins out: Main Home", key = "bin:1:2026-12-25", date = "2026-12-25", days = 3, url = "/group?id=" .. home }
  local menu = FH.hub.item_actions(item, { today = TODAY, people = {}, can_write = true }, "today")
  for _, said in ipairs({ "Skip it this time", "Repeats", "Save from now on", "Stop after this one", "Remove every Friday", "Pause until" }) do truthy(menu:find(said, 1, true), "the menu has: " .. said) end
  r = post({ op = "move", rule = "bin_day 2026-12-25", id = home, only = "2026-12-25", repeats = "biweekly", span = "every" })
  truthy(r.message:find("every 2 weeks", 1, true), "every other week")
  local rhythms = {}
  for _, row in pairs(lib.note) do rhythms[#rhythms + 1] = row.meta.due .. " " .. row.meta.repeats end
  table.sort(rhythms)
  eq(table.concat(rhythms, "; "), "2026-12-22 weekly; 2026-12-25 biweekly", "only on that day")
  post(r.undo)
  r = post({ op = "bins", id = home, date = "2026-12-25", stop = true })
  eq(r.message, "Bins out: Main Home is no longer on Friday.", "or never again")
  post(r.undo)
  -- The chore of somebody ends for good as well: the bin day would bring it back.
  post({ op = "bins", id = home, person_id = tostring(sam) })
  local friday
  for id, row in pairs(lib.note) do if row.meta.due == "2026-12-25" then friday = id end end
  r = post({ op = "delete", carrier = "todo", id = friday })
  eq(table.concat(lib.group[home].meta.trash_days, ","), "tuesday", "with its bin day")
  post(r.undo)
  eq(table.concat(lib.group[home].meta.trash_days, ","), "tuesday,friday", "and back with it")
  for id in pairs(lib.note) do lib.note[id] = nil end
  r = post({ op = "bins", id = home, date = "2026-12-25", stop = true })
  eq(table.concat(lib.group[home].meta.trash_days, ","), "tuesday", "the other day stays")
  post(r.undo)
  eq(table.concat(lib.group[home].meta.trash_days, ","), "tuesday,friday", "with its undo")
end

-- Who is looking ---------------------------------------------------------------------------
do
  reset()
  local sam, kim = add("group", "person", "Sam Example"), add("group", "person", "Kim Example")
  local people = { { id = sam, name = "Sam Example", short = "Sam" }, { id = kim, name = "Kim Example", short = "Kim" } }
  local function me(login, id) return A.me({ principal = { userId = id, username = login } }, people) end
  eq(me("sam", 3).id, sam, "the user name is a first name")
  local p, known = me("family", 4)
  eq(p, nil, "or it is not")
  eq(known, false, "and then the hub asks")
  post({ op = "me", person_id = tostring(kim) }, { role = "admin", userId = 4 })
  eq(me("family", 4).id, kim, "it keeps the answer")
  eq(me("sam", 3).id, sam, "for that account alone")
  post({ op = "me" }, { role = "admin", userId = 4 })
  p, known = me("family", 4)
  eq(p, nil, "none of them")
  eq(known, true, "is an answer too")
end

-- What an op refuses --------------------------------------------------------------------
do
  reset()
  local recipe = add("note", "recipe", "Soup", {})
  local _, status = post({ op = "done", rule = "todo_due", id = recipe })
  eq(status, 400, "a recipe is not a to-do")
  _, status = post({ op = "remove", carrier = "recipe", id = recipe })
  eq(status, 400, "remove only takes back what the box makes")
  _, status = post({ op = "done", rule = "person_birthday", id = 1 })
  eq(status, 400, "a birthday cannot be done")
  _, status = post({ op = "nonsense" })
  eq(status, 400, "an unknown op is refused")
  _, status = post({ op = "capture", text = "x" }, { role = "guest" })
  eq(status, 403, "a guest cannot write")

  local f = add("note", "memory", "Letter", {})
  lib.note[f].tags[7] = true
  local r = post({ op = "filed", kind = "note", id = f })
  eq(lib.note[f].tags[7], nil, "filed drops the tag")
  post(r.undo)
  eq(lib.note[f].tags[7], true, "undo puts it back")
end

-- A repeating to-do keeps its usual day --------------------------------------------------
do
  reset()
  local weekly = add("note", "todo", "Bins", { status = "open", due = "2026-12-22", repeats = "weekly" })
  local r = post({ op = "move", rule = "todo_due", id = weekly, date = "2026-12-24" })
  eq(lib.note[weekly].meta.due, "2026-12-24", "this round moves")
  post({ op = "done", rule = "todo_due", id = weekly, due = "2026-12-24" })
  eq(lib.note[weekly].meta.due, "2026-12-29", "the next one is on its usual Tuesday")
  eq(lib.note[weekly].meta.moved, nil, "and the move is forgotten")
  truthy(r.undo, "a move can be undone")
  local _, status = post(r.undo)
  eq(status, 400, "but not after somebody has ticked it off")
  eq(lib.note[weekly].meta.due, "2026-12-29", "and then nothing changes")

  local rent = add("note", "todo", "Rent", { status = "open", due = "2026-12-31", repeats = "monthly" })
  local seen = {}
  for i = 1, 4 do
    local due = lib.note[rent].meta.due
    post({ op = "done", rule = "todo_due", id = rent, due = due })
    seen[i] = lib.note[rent].meta.due
  end
  eq(table.concat(seen, " "), "2027-01-31 2027-02-28 2027-03-31 2027-04-30", "the 31st stays the last of the month")

  local leap = add("note", "todo", "Leap", { status = "open", due = "2028-02-29", repeats = "yearly" })
  seen = {}
  for i = 1, 4 do
    post({ op = "done", rule = "todo_due", id = leap, due = lib.note[leap].meta.due })
    seen[i] = lib.note[leap].meta.due
  end
  eq(table.concat(seen, " "), "2029-03-01 2030-03-01 2031-03-01 2032-02-29", "and 29 February comes back")

  -- A date somebody edited by hand starts the series anew.
  lib.note[rent].meta.due = "2027-05-12"
  post({ op = "done", rule = "todo_due", id = rent, due = "2027-05-12" })
  eq(lib.note[rent].meta.due, "2027-06-12", "an edited date counts from there")
end

-- One day of an event of several days ---------------------------------------------------
do
  reset()
  local jonas, mira = add("group", "person", "Jonas Example"), add("group", "person", "Mira Example")
  local function nights() return add("group", "event", "Night shifts", { date = "2026-12-25", ends_on = "2026-12-27", time = "21:00", kind = "shift" }, jonas) end
  local function span(id) local m = lib.group[id].meta return m.date .. " " .. tostring(m.ends_on) end
  local function move(id, over)
    local op = { op = "move", rule = "event_date", id = id }
    for k, v in pairs(over) do op[k] = v end
    return post(op)
  end
  local id = nights()
  local r = move(id, { day = "2026-12-26", date = "2026-12-28", span = "once" })
  eq(r.message, "Night shifts: this day on Mon 28 Dec 21:00.", "one night is swapped")
  local moved, rest = lib.group[r.undo.ops[1].id], lib.group[r.undo.ops[2].id]
  eq(span(id) .. " | " .. rest.meta.date .. " " .. tostring(rest.meta.ends_on) .. " " .. rest.meta.time .. " | " .. moved.meta.date .. " " .. tostring(moved.meta.ends_on),
    "2026-12-25 nil | 2026-12-27 nil 21:00 | 2026-12-28 nil", "the nights before and after stay")
  post(r.undo)
  eq(span(id) .. tostring(lib.group[moved.id]) .. tostring(lib.group[rest.id]), "2026-12-25 2026-12-27nilnil", "undo makes it one again")

  move(id, { day = "2026-12-25", person_id = tostring(mira) })
  eq(span(id), "2026-12-26 2026-12-27", "without the first night")
  id = nights()
  post({ op = "skip", rule = "event_date", id = id, date = "2026-12-27" })
  eq(span(id), "2026-12-25 2026-12-26", "the last night is taken out")
  id = nights()
  r = move(id, { day = "2026-12-26", date = "2026-12-27", span = "every" })
  eq(span(id) .. " " .. r.message, "2026-12-26 2026-12-28 Night shifts: moved to Sat 26 Dec until Mon 28 Dec, all days.", "all days move by as much as this one")
  move(id, { day = "2026-12-26", ends_on = "2026-12-30", span = "every" })
  eq(span(id), "2026-12-26 2026-12-30", "another last day")
  local _, status = move(id, { day = "2026-12-27", ends_on = "2026-12-29", span = "once" })
  eq(status, 400, "which is nothing about one day")
  move(id, { day = "2026-12-26", ends_on = "", span = "every" })
  eq(span(id), "2026-12-26 nil", "one day only")
  _, status = move(id, { day = "2026-12-27", date = "2026-12-29", span = "once" })
  eq(status, 200, "a page from before that moves the event as it is now")
end

-- One round of an event, somewhere else -----------------------------------------------------
do
  reset()
  local jonas = add("group", "person", "Jonas Example")
  lib[A.REMOVED] = nil
  local swim = add("group", "event", "Swimming", { date = "2026-12-01", repeats = "weekly", time = "16:00" }, jonas)
  lib.group[swim].description, lib.group[swim].tags[9] = "Bring goggles", true
  local r = post({ op = "move", rule = "event_date", id = swim, only = "2026-12-22", date = "2026-12-23" })
  local copy = lib.group[r.undo.ops[1].id]
  eq(copy.description, "Only this time, in place of Tue 22 Dec. It comes every week.\n\nBring goggles",
    "the moved round keeps its description, and says that there are more")
  eq(copy.tags[9], true, "and its tags")
  post(r.undo)
  eq(lib.group[copy.id], nil, "undo takes the copy away")
  eq(lib.group[swim].meta.skips, nil, "and gives the round back")

  -- A refusal halfway leaves nothing behind.
  mah.db.create_group = function() return nil, "disk full" end
  local _, status = post({ op = "move", rule = "event_date", id = swim, only = "2026-12-22", date = "2026-12-23" })
  eq(status, 400, "a round that cannot be written is refused")
  eq(lib.group[swim].meta.skips, nil, "and the old one stays")
  _, status = post({ op = "move", rule = "event_date", id = swim, date = "2027-01-05", person_id = "999" })
  eq(status, 400, "so is an unknown person")
  eq(lib.group[swim].meta.date, "2026-12-01", "and the date is not moved either")
end

-- Long text, limited accounts, and an undo that comes too late --------------------------------
do
  reset()
  local long = ("Straße "):rep(60) .. "Ende"
  local r = post({ op = "capture", text = long, touched = "kind date person_id", kind = "todo" })
  local note = lib.note[r.undo.id]
  truthy(FH.util.ulen(note.name) <= 120, "a long line gets a short name")
  eq(note.description, long, "and nothing of it is lost")
  local _, status = post({ op = "capture", text = ("x"):rep(1001) })
  eq(status, 400, "more than the box takes is refused, not cut")

  r = post({ op = "capture", text = "water the plants" }, { role = "user", scopeGroupId = 55 })
  eq(lib.note[r.undo.id].ownerId, 55, "an account limited to a group writes into it")
  r = post({ op = "capture", text = "water the herbs" })
  eq(lib.note[r.undo.id].ownerId, nil, "everybody else into the open")

  local id = add("note", "todo", "Form", { status = "open", due = "2026-12-22" })
  r = post({ op = "move", rule = "todo_due", id = id, date = "2026-12-23" })
  post({ op = "move", rule = "todo_due", id = id, date = "2026-12-30" })
  local answer, late = post(r.undo)
  eq(late, 400, "an undo does not overwrite a later change")
  truthy(answer.error:find("in the meantime", 1, true), "and says so")
  eq(lib.note[id].meta.due, "2026-12-30", "which stays")
end

-- Covering for somebody, later rounds, and every time --------------------------------------
do
  reset()
  local jonas, mira = add("group", "person", "Jonas Example"), add("group", "person", "Mira Example")
  local bedding = add("note", "todo", "Bedding", { status = "open", due = "2026-12-22", repeats = "biweekly" }, jonas)
  local r = post({ op = "move", rule = "todo_due", id = bedding, person_id = mira })
  eq(r.message, "Bedding: given to Mira this time.", "one round for somebody else")
  eq(lib.note[bedding].ownerId, mira, "it is hers now")
  r = post({ op = "done", rule = "todo_due", id = bedding, due = "2026-12-22" })
  eq(lib.note[bedding].ownerId, jonas, "and his again next time")
  eq(lib.note[bedding].meta.usually, nil, "with nothing left to remember")
  post(r.undo)
  eq(lib.note[bedding].ownerId, mira, "undo puts her back")
  eq(lib.note[bedding].meta.usually, "Jonas Example", "and that she covers for him")
  post({ op = "move", rule = "todo_due", id = bedding, person_id = jonas })
  eq(lib.note[bedding].meta.usually, nil, "giving it back forgets it too")
  r = post({ op = "move", rule = "todo_due", id = bedding, person_id = mira, span = "every" })
  eq(r.message, "Bedding: given to Mira, from now on.", "or for good")
  post({ op = "done", rule = "todo_due", id = bedding, due = "2026-12-22" })
  eq(lib.note[bedding].ownerId, mira, "and then it stays hers")

  -- A round after the one that is due becomes an entry of its own.
  local kit = add("note", "todo", "Climbing kit", { status = "open", due = "2026-12-23", repeats = "weekly", done_on = "2026-12-16" }, jonas)
  r = post({ op = "move", rule = "todo_due", id = kit, only = "2026-12-30", person_id = mira })
  eq(r.message, "Climbing kit: this time on Wed 30 Dec, Mira.", "a later round for somebody else")
  local copy = lib.note[r.undo.ops[1].id]
  eq(copy.meta.due .. tostring(copy.meta.repeats) .. tostring(copy.meta.done_on), "2026-12-30nilnil", "once, and not done yet")
  eq(copy.ownerId, mira, "hers")
  eq(lib.note[kit].meta.due, "2026-12-23", "the round that is due stays")
  post({ op = "done", rule = "todo_due", id = kit, due = "2026-12-23" })
  eq(lib.note[kit].meta.due, "2027-01-06", "and the next one skips the round she took")
  r = post({ op = "skip", rule = "todo_due", id = kit, date = "2027-01-13" })
  eq(lib.note[kit].meta.skips, "2026-12-30, 2027-01-13", "a later round can be left out")
  post(r.undo)
  eq(lib.note[kit].meta.skips, "2026-12-30", "and put back")

  -- The whole series, from the row of a later round.
  lib[A.REMOVED] = nil
  local swim = add("group", "event", "Swimming", { date = "2026-12-01", repeats = "weekly", time = "16:00" })
  r = post({ op = "move", rule = "event_date", id = swim, only = "2026-12-29", date = "2026-12-30", time = "17:00", with = "Jonas", span = "every" })
  eq(r.message, "Swimming: moved to Wed 30 Dec, now at 17:00, with Jonas, from Wed 30 Dec on.", "that round and the later ones move")
  eq(lib.group[swim].meta.date, "2026-12-30", "the entry goes on from there")
  local before = lib.group[r.undo.ops[1].id]
  eq(before.meta.date .. " " .. before.meta.time .. " " .. before.meta.repeats_until, "2026-12-01 16:00 2026-12-28", "what was before stays as it was")
  post(r.undo)
  eq(lib.group[before.id] == nil and lib.group[swim].meta.date .. " " .. lib.group[swim].meta.time, "2026-12-01 16:00", "undo makes one of the two again")
  -- A round that was moved by itself stays in place of its own, before and after.
  post({ op = "move", rule = "event_date", id = swim, only = "2026-12-29", date = "2026-12-30" })
  post({ op = "move", rule = "event_date", id = swim, only = "2027-01-12", date = "2027-01-14" })
  r = post({ op = "move", rule = "event_date", id = swim, only = "2027-01-05", date = "2027-01-06", span = "every" })
  eq(lib.group[swim].meta.date .. " | " .. lib.group[swim].meta.skips, "2027-01-06 | 2027-01-13", "the later one is left out on its new day")
  eq(lib.group[r.undo.ops[1].id].meta.skips:find("2026-12-29", 1, true) ~= nil, true, "the earlier one on its old day")
  post(r.undo)
  eq(lib.group[swim].meta.skips, "2026-12-29, 2027-01-12", "and both are back")
  r = post({ op = "move", rule = "event_date", id = swim, only = "2027-01-05", repeats = "biweekly", span = "every" })
  eq(lib.group[swim].meta.date .. " " .. lib.group[swim].meta.repeats .. " " .. lib.group[r.undo.ops[1].id].meta.repeats, "2027-01-05 biweekly weekly", "another rhythm from then on")
  post(r.undo)
  r = post({ op = "move", rule = "event_date", id = swim, only = "2027-01-05", name = "Swimming club", span = "every" })
  eq((r.undo.ops and r.undo.ops[1] or r.undo).op, "restore", "a new name needs no second entry")
  post(r.undo)
  lib.group[swim].meta.skips = nil
  r = post({ op = "move", rule = "event_date", id = swim, only = "2026-12-01", date = "2026-12-02", time = "17:00", with = "Jonas", span = "every" })
  eq(r.message, "Swimming: moved to Wed 2 Dec, now at 17:00, with Jonas, from now on. Wed 30 Dec and Thu 14 Jan keep their day and time.", "from the first one on it is every time")
  r = post({ op = "move", rule = "event_date", id = swim, only = "2026-12-30", date = "2026-12-30", time = "18:00", with = "" })
  eq(lib.group[r.undo.ops[1].id].meta.time, "18:00", "one round at another time")
  eq(lib.group[r.undo.ops[1].id].meta.with, nil, "and with nobody else")
  local _, status = post({ op = "move", rule = "event_date", id = swim, only = "2027-01-06", date = "2027-01-06", time = "17:00", with = "Jonas" })
  eq(status, 400, "saving without a change is no change")
  _, status = post({ op = "move", rule = "event_date", id = swim, only = "2027-01-06", time = "25:99" })
  eq(status, 400, "a broken time is refused")
end

-- Counted from the day it was done, another weekday as well, and where it is -----------------
do
  reset()
  local plants = add("note", "todo", "Water the plants", { status = "open", due = "2026-12-14", repeats = "third_day" })
  post({ op = "done", rule = "todo_due", id = plants, due = "2026-12-14" })
  eq(lib.note[plants].meta.due, "2026-12-25", "three days after it was done late")
  local bins = add("note", "todo", "Bins", { status = "open", due = "2026-12-14", repeats = "weekly" })
  post({ op = "done", rule = "todo_due", id = bins, due = "2026-12-14" })
  eq(lib.note[bins].meta.due, "2026-12-28", "a weekday stays that weekday")

  local bag = add("note", "todo", "Swimming bag", { status = "open", due = "2026-12-22", repeats = "weekly", done_on = "2026-12-15" })
  local r = post({ op = "move", rule = "todo_due", id = bag, ["also"] = { "4" }, span = "every" })
  eq(r.message, "Swimming bag: every Thu as well, from Thu 24 Dec.", "every Thursday as well")
  local other = lib.note[r.undo.id].meta
  eq(other.due .. " " .. other.repeats .. " " .. tostring(other.done_on), "2026-12-24 weekly nil", "in an entry of its own")
  post(r.undo)
  eq(lib.note[r.undo.id], nil, "undo removes it")
  local _, status = post({ op = "move", rule = "todo_due", id = plants, also = { "4" }, span = "every" })
  eq(status, 400, "only for what is weekly")

  -- Not ticked for two days: these are over, and today's is skipped.
  local cat = add("note", "todo", "Clean the litter box", { status = "open", due = "2026-12-20", repeats = "daily" })
  eq(select(2, post({ op = "skip", rule = "todo_due", id = cat, date = "2026-12-20" })), 400, "that one is no more")
  r = post({ op = "skip", rule = "todo_due", id = cat, date = "2026-12-22" })
  eq(r.message .. " " .. lib.note[cat].meta.due, "Clean the litter box: skipped. Next time Wed 23 Dec. 2026-12-23", "and then today's")

  -- Yoga on two days: to stop one of them, or to remove it, offers the other, also when it has another time by now.
  local tue = add("group", "event", "Yoga", { date = "2026-12-22", time = "20:00", repeats = "weekly" })
  local fri = add("group", "event", "Yoga", { date = "2026-12-25", time = "19:00", repeats = "weekly" })
  r = post({ op = "move", rule = "event_date", id = tue, repeats_until = "2027-01-05" })
  eq(r.message .. " | " .. r.offer.choices[1].label, "Yoga: until Tue 5 Jan. Friday stays as before. | Stop Friday as well", "the other one is named")
  post(r.offer.choices[1].op)
  eq(lib.group[fri].meta.repeats_until, "2027-01-05", "and stops with it")
  r = post({ op = "delete", carrier = "event", id = tue })
  eq(r.offer.choices[1].label, "Remove Friday as well", "the same for good")

  -- Jazz has another time from some week on: removed from there, nothing of it stays before.
  local jazz = add("group", "event", "Jazz", { date = "2026-12-28", time = "18:00", repeats = "weekly" })
  r = post({ op = "move", rule = "event_date", id = jazz, only = "2027-01-04", time = "19:00", span = "every" })
  local first = r.undo.ops[1].id
  eq(lib.group[first].meta.date .. " " .. lib.group[first].meta.repeats_until, "2026-12-28 2027-01-03", "one time before that")
  r = post({ op = "delete", carrier = "event", id = jazz })
  eq(tostring(lib.group[jazz]) .. tostring(lib.group[first]), "nilnil", "both are gone")
  post(r.undo)
  local left = 0
  for _, g in pairs(lib.group) do if g.name == "Jazz" then left = left + 1 end end
  eq(left, 2, "and back with one undo")

  local dentist = add("group", "event", "Dentist", { date = "2026-12-29", time = "15:30" })
  r = post({ op = "move", rule = "event_date", id = dentist, location = "Example Street 4" })
  eq(r.message, "Dentist: at Example Street 4.", "where it is")
  eq(lib.group[dentist].meta.location, "Example Street 4", "stands in the entry")
  r = post({ op = "move", rule = "event_date", id = dentist, name = ("Dentist "):rep(20) })
  truthy(#r.message < 90, "a long name is short in the message")
end

-- Remove, and an appointment that is booked --------------------------------------------------
do
  reset()
  local id = add("note", "todo", "Old plan", { status = "open", due = "2026-12-22" })
  lib.note[id].tags[9], lib.note[id].description = true, "with words"
  local r = post({ op = "delete", carrier = "todo", id = id })
  eq(lib.note[id], nil, "it is gone")
  post(r.undo)
  local back = lib.note[ids.next - 1]
  eq(back.name .. back.description .. back.meta.due .. tostring(back.tags[9]), "Old planwith words2026-12-22true", "and back with all it had")
  back.resources = { { id = 1 } }
  local answer, status = post({ op = "delete", carrier = "todo", id = back.id })
  eq(status, 400, "what has a photo is not deleted in passing")
  truthy(answer.error:find("Open it", 1, true), "and says where to")
  status = select(2, post({ op = "delete", carrier = "person", id = 1 }))
  eq(status, 400, "people are not deleted here")

  local car = add("group", "vehicle", "Family Car", { next_inspection = "2026-12-18" })
  r = post({ op = "book", rule = "vehicle_inspection", id = car, date = "2027-01-08", time = "10:00" })
  eq(r.message, "Noted. Inspection: Family Car, Fri 8 Jan 10:00.", "the garage has a date")
  eq(lib.group[r.undo.ops[1].id].meta.time, "10:00", "which is an event")
  eq(lib.group[car].meta.booked_for, "2027-01-08", "and the car knows")
  post(r.undo)
  eq(lib.group[car].meta.booked_for, nil, "undo forgets both")
  post({ op = "book", rule = "vehicle_inspection", id = car, date = "2027-01-08" })
  post({ op = "renew", rule = "vehicle_inspection", id = car, date = "2029-01-08" })
  eq(lib.group[car].meta.booked_for, nil, "done is done")
end

-- The same change sent twice counts once ------------------------------------------------------
do
  reset()
  local one = post({ op = "capture", text = "post letter", once = "abc-1" })
  local two = post({ op = "capture", text = "post letter", once = "abc-1" })
  eq(two.undo.id, one.undo.id, "a line sent again after a lost answer is saved once")
  local n = 0
  for _ in pairs(lib.note) do n = n + 1 end
  eq(n, 1, "one entry")
  for i = 1, A.ANSWERS_KEPT + 5 do post({ op = "capture", text = "x", once = "n" .. i }) end
  local with = 0
  for _, a in ipairs(lib.answers) do with = with + (a.result and 1 or 0) end
  eq(with, A.ANSWERS_KEPT, "and not every answer is kept for ever")
  local function notes()
    local count = 0
    for _ in pairs(lib.note) do count = count + 1 end
    return count
  end
  n = notes()
  eq(post({ op = "capture", text = "x", once = "n1" }).message, "That was saved already.", "but which changes were made is known for longer")
  eq(notes(), n, "and none is made again")
  for i = 1, A.TICKETS_KEPT do post({ op = "capture", text = "x", once = "m" .. i }) end
  eq(#lib.answers, A.TICKETS_KEPT, "not for ever either")
  local old = post({ op = "capture", text = "post letter tomorrow", days_ago = 2 })
  eq(lib.note[old.undo.id].meta.due, "2026-12-21", "sent two days late, tomorrow is the day after she wrote it")
end

-- "every Tuesday and Thursday" -----------------------------------------------------------------
do
  reset()
  local r = post({ op = "capture", text = "swimming every Tuesday and Thursday 16:00 until 1 March" })
  eq(r.message, "2 events added, Tue 22 Dec and Thu 24 Dec 16:00, every week until Mon 1 Mar.", "the message says all of it")
  eq(#r.undo.ops, 2, "an entry for each weekday")
  eq(lib.group[r.undo.ops[2].id].meta.date, "2026-12-24", "with its own first day")
  eq(lib.group[r.undo.ops[2].id].meta.repeats_until, "2027-03-01", "and the same end")
  post(r.undo)
  eq(next(lib.group), nil, "one undo for both")
end

-- One time that becomes the rule, and one that is kept --------------------------------------
do
  reset()
  local lena = add("group", "person", "Lena Example")
  local climbing = add("group", "event", "Climbing", { date = "2026-12-09", time = "17:00", repeats = "weekly" }, lena)
  local r = post({ op = "move", rule = "event_date", id = climbing, only = "2026-12-30", date = "2026-12-31", time = "16:00" })
  local once = tonumber(r.url:match("%d+$"))
  eq(lib.group[once].meta.usual, "Wed 17:00", "one time elsewhere remembers when it is as a rule")
  eq(lib.group[once].meta.round, "2026-12-30", "and in place of what")
  r = post({ op = "from_now_on", rule = "event_date", id = once })
  eq(lib.group[once], nil, "from now on: the stand-in goes")
  eq(lib.group[climbing].meta.date, "2026-12-31", "the series goes on from that day")
  eq(lib.group[climbing].meta.time, "16:00", "at the new time")
  eq(lib.group[climbing].meta.skips, nil, "with no gap")
  post(r.undo)
  eq(lib.group[climbing].meta.date, "2026-12-09", "undo puts the series back")
  eq(lib.group[climbing].meta.skips, "2026-12-30", "with its gap")
  local back = 0
  for _, g in pairs(lib.group) do if g.meta.usual == "Wed 17:00" then back = back + 1 end end
  eq(back, 1, "and the one time that differs")

  r = post({ op = "move", rule = "event_date", id = climbing, also = { "5" }, span = "every", only = "2027-01-06" })
  eq(r.message, "Climbing: every Fri as well, from Fri 8 Jan.", "another weekday starts in the week she looks at")
  post(r.undo)
  r = post({ op = "move", rule = "event_date", id = climbing, also = { "1" }, span = "every", only = "2027-01-06" })
  eq(r.message, "Climbing: every Mon as well, from Mon 4 Jan.", "also when it is earlier in that week")
  post(r.undo)
  -- What was typed at the same time holds for both, and one Undo takes all of it back.
  local before = 0
  for _ in pairs(lib.group) do before = before + 1 end
  r = post({ op = "move", rule = "event_date", id = climbing, also = { "1", "5" }, span = "every", only = "2027-01-06", time = "18:45" })
  local at = {}
  for _, g in pairs(lib.group) do if g.name == "Climbing" and g.meta.repeats == "weekly" and g.meta.date >= "2027-01-04" then at[#at + 1] = g.meta.date .. " " .. g.meta.time end end
  table.sort(at)
  eq(table.concat(at, ", "), "2027-01-04 18:45, 2027-01-06 18:45, 2027-01-08 18:45", r.message)
  post(r.undo)
  local after = 0
  for _ in pairs(lib.group) do after = after + 1 end
  eq(after, before, "all back")

  local box = add("note", "todo", "Litter box", { status = "open", due = "2026-12-22", repeats = "daily" })
  local ticked = post({ op = "done", rule = "todo_due", id = box, due = "2026-12-22" })
  post({ op = "move", rule = "todo_due", id = box, only = "2026-12-23", person_id = lena })
  eq(lib.note[box].ownerId, lena, "Lena has tomorrow's")
  post(ticked.undo)
  eq(lib.note[box].ownerId, nil, "taking back today's tick leaves today's with everybody")
  eq(lib.note[box].meta.due, "2026-12-22", "due today")
  eq(lib.note[box].meta.skips, "2026-12-23", "without tomorrow's")
  local hers = 0
  for id, n in pairs(lib.note) do if id ~= box and n.name == "Litter box" and n.ownerId == lena and n.meta.due == "2026-12-23" and not n.meta.repeats then hers = hers + 1 end end
  eq(hers, 1, "which stays with Lena")
end

-- A chore that goes to another weekday from January on leaves December alone.
do
  reset()
  local kit = add("note", "todo", "Pack the kit", { status = "open", due = "2026-12-23", repeats = "weekly" })
  local other = add("note", "todo", "Pack the kit", { status = "open", due = "2026-12-25", repeats = "weekly" })
  local r = post({ op = "move", rule = "todo_due", id = kit, only = "2027-01-06", date = "2027-01-04", span = "every" })
  eq(r.message, "Pack the kit: moved to Mon 4 Jan, from Mon 4 Jan on.", "said as for an event")
  local early
  for id, n in pairs(lib.note) do if id ~= kit and id ~= other then early = n end end
  eq(lib.note[kit].meta.due .. " " .. early.meta.due .. " " .. early.meta.repeats_until, "2027-01-04 2026-12-23 2027-01-03", "two parts of one series")
  post(r.undo)
  eq(lib.note[kit].meta.due, "2026-12-23", "undone")
  r = post({ op = "move", rule = "todo_due", id = kit, name = "Pack the bag" })
  eq(r.offer.choices[1].label, "Friday as well", "the other weekday is offered the new name")
  post(r.offer.choices[1].op)
  eq(lib.note[other].name, "Pack the bag", "and takes it")
  -- Typed again at another rhythm, or on another weekday, which is meant so.
  local again = post({ op = "capture", text = "pack the bag every 2 weeks" })
  truthy(again.message:find("It was there already, every Wed and Fri, so now it is there twice.", 1, true), "said")
  post(again.undo)
  again = post({ op = "capture", text = "pack the bag every Monday" })
  eq(again.message:find("twice", 1, true), nil, "Mondays as well")
  post(again.undo)
  r = post({ op = "delete", carrier = "todo", id = kit })
  eq(r.offer.choices[1].label, "Remove Friday as well", "and goes with it when she says so")
  post(r.offer.choices[1].op)
  eq(next(lib.note), nil, "both gone")
end

-- Changed from a later round on, and then once more from an earlier one: "from now on" and
-- "for good" are true for all of it.
do
  reset()
  local lena = add("group", "person", "Lena Example")
  local judo = add("group", "event", "Judo", { date = "2026-12-22", time = "17:00", repeats = "weekly" })
  post({ op = "move", rule = "event_date", id = judo, only = "2027-01-05", span = "every", with = "Jonas" })
  local early
  for id, g in pairs(lib.group) do if id ~= judo and g.name == "Judo" then early = id end end
  eq(lib.group[early].meta.series, lib.group[judo].meta.series, "the two parts know each other")
  local r = post({ op = "move", rule = "event_date", id = early, only = "2026-12-22", span = "every", time = "17:30" })
  eq(r.message, "Judo: now at 17:30, from now on.", "said")
  eq(lib.group[early].meta.time .. " " .. lib.group[judo].meta.time .. " " .. lib.group[judo].meta.with, "17:30 17:30 Jonas", "and so from January on as well, still with Jonas")
  post(r.undo)
  eq(lib.group[early].meta.time .. " " .. lib.group[judo].meta.time, "17:00 17:00", "undone for both")
  r = post({ op = "move", rule = "event_date", id = early, only = "2026-12-22", span = "every", date = "2026-12-23" })
  eq(lib.group[early].meta.date .. " " .. lib.group[judo].meta.date, "2026-12-23 2027-01-06", "another weekday, too")
  post(r.undo)
  post({ op = "move", rule = "event_date", id = judo, only = "2027-01-05", span = "every", person_id = lena })
  eq(lib.group[early].ownerId, nil, "what comes before stays")
  r = post({ op = "move", rule = "event_date", id = early, repeats_until = "2026-12-22" })
  eq(lib.group[early].meta.repeats_until .. tostring(lib.group[judo]), "2026-12-22nil", "to stop is to stop")
  post(r.undo)
  local left = 0
  for id, g in pairs(lib.group) do if g.name == "Judo" then left, judo = left + 1, id ~= early and id or judo end end
  eq(left, 2, "back")
  r = post({ op = "delete", carrier = "event", id = early })
  left = 0
  for _, g in pairs(lib.group) do if g.name == "Judo" then left = left + 1 end end
  eq(left, 0, "for good is for good")
  post(r.undo)
  for _, g in pairs(lib.group) do if g.name == "Judo" then left = left + 1 end end
  eq(left, 2, "with one undo")
end

-- In turns, for all of us, and called off -----------------------------------------------------
do
  reset()
  local jonas, lena = add("group", "person", "Jonas Example"), add("group", "person", "Lena Example")
  post({ op = "capture", text = "Lena and Jonas take turns emptying the dishwasher every day" })
  local dish, row = nil, nil
  for id, n in pairs(lib.note) do dish, row = id, n end
  eq(row.ownerId .. " " .. row.meta.with, lena .. " in turns with Jonas", "Lena begins")
  local data = { todos = { items = { { id = dish, entity_type = "note", name = row.name, ownerId = row.ownerId, meta = row.meta } } },
    persons = { items = { { id = jonas, name = "Jonas Example" }, { id = lena, name = "Lena Example" } } } }
  local whose = {}
  for _, it in ipairs(FH.hub.agenda(TODAY, data, TODAY, "2026-12-25")) do whose[#whose + 1] = it.owner_id .. " " .. it.with end
  eq(table.concat(whose, "; "), lena .. " in turns with Jonas; " .. jonas .. " in turns with Lena; " .. lena .. " in turns with Jonas", "the days ahead name both by turns")
  local r = post({ op = "done", rule = "todo_due", id = dish, due = TODAY })
  eq(lib.note[dish].ownerId .. " " .. lib.note[dish].meta.with, jonas .. " in turns with Lena", "done: the next one is Jonas's")
  truthy(r.message:find("Next: Jonas, Wed 23 Dec.", 1, true), "and the message says so: " .. r.message)
  post(r.undo)
  eq(lib.note[dish].ownerId .. " " .. lib.note[dish].meta.with, lena .. " in turns with Jonas", "undo gives it back")

  -- From Friday on at another time: the rounds before keep theirs, and whose turn it is goes on.
  r = post({ op = "move", rule = "todo_due", id = dish, only = "2026-12-25", span = "every", time = "19:00" })
  eq(r.message, "emptying the dishwasher: now at 19:00, from Fri 25 Dec on.", "from that round on")
  eq(lib.note[dish].meta.due .. " " .. lib.note[dish].ownerId .. " " .. lib.note[dish].meta.with, "2026-12-25 " .. jonas .. " in turns with Lena", "it is Jonas's by then")
  local early
  for id, n in pairs(lib.note) do if id ~= dish then early = n end end
  eq(early.meta.due .. " " .. early.meta.repeats_until .. " " .. tostring(early.meta.time) .. " " .. early.ownerId, "2026-12-22 2026-12-24 nil " .. lena, "until then as it was")
  post(r.undo)
  eq(lib.note[dish].meta.due .. " " .. lib.note[dish].ownerId .. " " .. lib.note[dish].meta.with, "2026-12-22 " .. lena .. " in turns with Jonas", "undone in one go")
  -- The one round somebody else takes says no turns.
  r = post({ op = "move", rule = "todo_due", id = dish, only = "2026-12-24", person_id = tostring(jonas) })
  local once
  for id, n in pairs(lib.note) do if id ~= dish then once = n end end
  eq(once.ownerId .. " " .. tostring(once.meta.with), jonas .. " nil", "alone")
  post(r.undo)

  -- A round that is skipped was a turn as well: nobody else's changes, and "Put back" gives it
  -- to whoever had it.
  local function turns_of(id)
    local n, out = lib.note[id], {}
    local d = { todos = { items = { { id = id, entity_type = "note", name = n.name, ownerId = n.ownerId, meta = n.meta } } }, persons = data.persons }
    for _, it in ipairs(FH.hub.agenda(TODAY, d, TODAY, "2026-12-27")) do out[#out + 1] = it.date:sub(9) .. (it.owner_id == jonas and "J" or "L") end
    local off = {}
    for _, o in ipairs(FH.hub.called_off(d, TODAY, "2026-12-27", { { id = jonas, name = "Jonas Example" }, { id = lena, name = "Lena Example" } })) do off[#off + 1] = "-" .. o.date:sub(9) .. (o.who == jonas and "J" or "L") end
    return table.concat(out, " ") .. table.concat(off, " ")
  end
  eq(turns_of(dish), "22L 23J 24L 25J 26L", "by turns")
  post({ op = "skip", rule = "todo_due", id = dish, date = TODAY })
  eq(turns_of(dish), "23J 24L 25J 26L-22L", "skipped: it was Lena's, and the others keep theirs")
  post({ op = "skip", rule = "todo_due", id = dish, date = "2026-12-25" })
  eq(turns_of(dish), "23J 24L 26L-22L -25J", "a later one as well")
  post({ op = "put_back", rule = "todo_due", id = dish, date = TODAY })
  eq(turns_of(dish), "22L 23J 24L 26L-25J", "back at hers")
  post({ op = "put_back", rule = "todo_due", id = dish, date = "2026-12-25" })
  eq(turns_of(dish) .. lib.note[dish].meta.with, "22L 23J 24L 25J 26Lin turns with Jonas", "all as it was")
  -- Jonas helps out today: tomorrow is his all the same.
  post({ op = "move", rule = "todo_due", id = dish, only = TODAY, span = "once", person_id = tostring(jonas) })
  eq(turns_of(dish), "22J 23J 24L 25J 26L", "only today's")
  r = post({ op = "not_yet", rule = "todo_due", id = dish, date = "2026-12-24" })
  eq(r.message .. r.offer.label .. r.offer.op.due, "emptying the dishwasher: Thu 24 Dec can be ticked when Tue 22 Dec is done.Tick Tue 22 Dec" .. TODAY, "why, and what can be")
  post({ op = "move", rule = "todo_due", id = dish, only = TODAY, span = "once", person_id = tostring(lena) })
  eq(turns_of(dish), "22L 23J 24L 25J 26L", "hers again")

  -- Four times a year, and seven weeks late: counted from the plan, or from today.
  local freezer = add("note", "todo", "Defrost the freezer", { status = "open", due = "2026-11-10", repeats = "quarterly" })
  r = post({ op = "done", rule = "todo_due", id = freezer, due = "2026-11-10" })
  eq(r.offer and r.offer.label, "Count from today (Mon 22 Mar)", "offered")
  r = post(r.offer.op)
  eq(r.message .. lib.note[freezer].meta.due, "Defrost the freezer: next time Mon 22 Mar.2027-03-22", "from today")
  post(r.undo)
  eq(lib.note[freezer].meta.due, "2027-02-10", "or as planned")

  -- "First" is on the round she looks at: two rounds on it is Jonas, so today is Jonas as well,
  -- and Lena tomorrow means Jonas today.
  local function turns(first_on, who, with, third)
    r = post({ op = "move", rule = "todo_due", id = dish, span = "every", first_on = first_on, person_id = tostring(who), with = "in turns with " .. with, third = third })
    local now = lib.note[dish].ownerId .. " " .. lib.note[dish].meta.with
    post(r.undo)
    return now
  end
  eq(turns("2026-12-24", jonas, "Lena"), jonas .. " in turns with Lena", "two rounds on")
  eq(r.message, "emptying the dishwasher: from now on Jonas in turns with Lena. Jonas has Tue 22 Dec.", "said")
  eq(turns("2026-12-23", lena, "Jonas"), jonas .. " in turns with Lena", "one round on")
  eq(r.message, "emptying the dishwasher: from now on Jonas in turns with Lena. Jonas has Tue 22 Dec, and Lena Wed 23 Dec.", "both named")
  local ada = add("group", "person", "Ada Example")
  eq(turns("2026-12-23", jonas, "Lena", "Ada"), ada .. " in turns with Jonas, Lena", "three of them")
  -- Bin day, nobody's until now.
  local home = add("group", "residence", "Main Home", { trash_days = { "tuesday", "friday" } })
  r = post({ op = "bins", id = home, person_id = tostring(jonas), with = "in turns with Lena", first_on = "2026-12-29" })
  local bins = {}
  for _, n in pairs(lib.note) do if n.meta.bins_of then bins[#bins + 1] = n.meta.due .. " " .. n.ownerId .. " " .. n.meta.with end end
  table.sort(bins)
  eq(bins[1], "2026-12-22 " .. lena .. " in turns with Jonas", "Jonas next Tuesday, so Lena today")
  eq(#bins, 2, "both days")
  eq(r.message, "Bins out: from now on Lena in turns with Jonas. Lena has Tue 22 Dec, and Jonas Tue 29 Dec.", "said")
  post(r.undo)
  eq(select(2, post({ op = "bins", id = home, person_id = tostring(jonas), with = "in turns with Jonas" })), 400, "not with himself")

  local cellar = add("note", "todo", "Tidy the cellar", { status = "open", due = TODAY })
  r = post({ op = "move", rule = "todo_due", id = cellar, person_id = "all" })
  eq(r.message, "Tidy the cellar: for all of us.", "settled for everybody")
  eq(lib.note[cellar].meta.with, "all of us", "and kept")
  r = post({ op = "move", rule = "todo_due", id = cellar, person_id = tostring(jonas) })
  eq(r.message, "Tidy the cellar: given to Jonas.", "or for one after all")
  eq(lib.note[cellar].meta.with, nil, "alone")
  eq(post({ op = "capture", text = "zoo today 16:00", touched = "person_id", person_id = "all" }).message:find("Who goes", 1, true), nil, "a choice by hand is no question")

  local climbing = add("group", "event", "Climbing", { date = "2026-12-09", time = "17:00", repeats = "weekly" }, lena)
  post({ op = "skip", rule = "event_date", id = climbing, date = "2026-12-30" })
  eq(lib.group[climbing].meta.called_off, "2026-12-30", "called off is kept")
  r = post({ op = "put_back", rule = "event_date", id = climbing, date = "2026-12-30" })
  eq(tostring(lib.group[climbing].meta.skips) .. tostring(lib.group[climbing].meta.called_off), "nilnil", "and put back")
  local _, status = post({ op = "put_back", rule = "event_date", id = climbing, date = "2026-12-30" })
  eq(status, 400, "once")
  post(r.undo)
  eq(lib.group[climbing].meta.skips, "2026-12-30", "undo calls it off again")
end

-- What a small child needs is somebody's job --------------------------------------------------
do
  reset()
  add("group", "person", "Sam Example", { role = "parent" })
  add("group", "person", "Theo Example", { role = "child", birthday = "2019-05-01" })
  local r = post({ op = "capture", text = "Theo needs new shoes" })
  eq(r.message, "To-do “Theo needs new shoes” added under “To do, no date yet”. Whose job is it?", "about Theo, and asked whose")
end

-- Away on a trip: what repeats is skipped, once and in one go ---------------------------------
do
  local env, lena, mira, litter, climbing, plants, trip
  local function setup(meta)
    reset()
    mira, lena = add("group", "person", "Mira Example", { role = "parent" }), add("group", "person", "Lena Example", { role = "child" })
    litter = add("note", "todo", "Litter box", { status = "open", due = TODAY, repeats = "daily" })
    climbing = add("group", "event", "Climbing", { date = "2026-12-09", time = "17:00", repeats = "weekly" }, lena)
    add("note", "todo", "Pay the rent", { status = "open", due = "2027-01-01", repeats = "monthly" })
    add("note", "todo", "Bins out", { status = "open", due = "2026-12-30", repeats = "weekly", bins_of = 7 })
    plants = add("note", "todo", "Plants", { status = "open", due = "2026-12-29", repeats = "third_day" }, mira)
    add("group", "event", "Choir", { date = "2026-12-28", repeats = "weekly", with = "Lena" }, mira)
    trip = add("group", "trip", "Lake Holiday", meta or { starts_on = "2026-12-28", ends_on = "2027-01-04" })
    env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  end
  local function listed()
    local out = {}
    for i, one in ipairs(FH.away.list(env, lib.group[trip]).rows) do out[i] = (one.on and "+" or "-") .. one.row.name .. " " .. #one.rounds end
    return table.concat(out, ", ")
  end
  local function go(ticked)
    local meta = lib.group[trip].meta
    return post({ op = "away", id = trip, starts = meta.starts_on, ends = meta.ends_on, items = ticked })
  end
  local function D7(iso) return FH.dates.add(iso, 7) end
  local function week(iso)
    local data = { trips = { items = { lib.group[trip] } }, events = { items = { lib.group[climbing] } }, todos = { items = { lib.note[litter], lib.note[plants] } } }
    local out = {}
    for _, off in ipairs(FH.hub.called_off(data, iso, D7(iso))) do out[#out + 1] = off.row.name .. " " .. off.date:sub(6) end
    return table.concat(out, ", ")
  end

  setup()
  for _, name in ipairs({ "weekend in Berlin", "everyone at Grandma" }) do eq(FH.away.sort_of(name, {}, nil, FH.rules.ALL_OF_US), "away", name) end
  eq(FH.away.sort_of("weekend in March", {}, nil, nil), nil, "and no month")
  for name, on in pairs({ ["water the plants"] = false, ["Recycling bin"] = false, ["Vacuum"] = true }) do
    local id = add("note", "todo", name, { status = "open", due = "2026-12-29", repeats = "weekly" }, mira)
    for _, one in ipairs(FH.away.list(env, lib.group[trip]).rows) do if one.row.id == id then eq(one.on, on, "skipped by itself on a trip: " .. name) end end
    lib.note[id] = nil
  end
  eq(FH.hub.takers_of("Lena feeds the cat", env)[1].id, lena, "whom the chore names comes first")
  eq(FH.hub.does_it("Lena needs new gloves", env), nil, "and not for what she needs")
  local JONAS = { { id = 6, name = "Jonas Example", short = "Jonas", role = "parent" }, { id = 2, name = "Lena Example", short = "Lena", role = "child" } }
  for _, name in ipairs({ "Jonas on a course", "Jonas conference in Hamburg", "not here", "Jonas training in Munich" }) do eq(FH.away.sort_of(name, JONAS, 6), "away", name) end
  eq(FH.away.sort_of("in Italy", JONAS, nil, FH.rules.ALL_OF_US), "away", "all of them")
  for _, name in ipairs({ "in March", "in the garden" }) do eq(FH.away.sort_of(name, JONAS, nil, FH.rules.ALL_OF_US), nil, name) end
  eq(FH.away.sort_of("Lena on a course", JONAS, 2), nil, "a child comes home in the evening")
  eq(listed(), "+Choir 2, +Climbing 1, -Litter box 8, -Plants 3, -Bins out 1, -Pay the rent 1", "a line for each, the routines ticked, the bins, the rent and what comes every day not")
  local html = FH.away.form_html(lib.group[trip], FH.away.list(env, lib.group[trip]))
  truthy(html:find('value="note:' .. litter .. '"> <span>Litter box</span> <span class="fh-muted">every day · 8 times<', 1, true), "a daily chore is one line")
  truthy(html:find("Lena · every Wed · Wed 30 Dec<", 1, true), "and what comes once names its day")

  local before = { litter = lib.note[litter].meta, plants = lib.note[plants].meta, climbing = lib.group[climbing].meta }
  local r = go({ "note:" .. litter, "note:" .. plants, "group:" .. climbing })
  eq(r.message, "Skipped while you are away: Climbing, Litter box and Plants.", "said by name")
  eq(lib.note[litter].meta.due, TODAY, "today's round stays")
  eq(week("2026-12-28"), "Litter box 12-28, Litter box 12-29, Plants 12-29, Climbing 12-30, Litter box 12-30, Litter box 12-31, Litter box 01-01, Plants 01-01, Litter box 01-02, Litter box 01-03", "the week shows what is off")
  eq(lib.note[plants].meta.due, "2027-01-07", "a to-do that is due while they are away waits until they are back")
  eq(lib.group[trip].meta.goes_on, "Choir", "what she unticked is remembered")
  eq(listed(), "-Bins out 1, -Choir 2, -Pay the rent 1", "and not ticked the next time")
  -- Every 3 days, done late: the count shifts, and still nothing is due during the trip.
  eq(A.next_due({ due = "2026-12-26", repeats = "third_day", skips = lib.note[plants].meta.skips }, "2026-12-27"), "2027-01-05", "no round slips in between")
  local again, status = go({ "note:" .. litter })
  eq(status .. again.error, "400That is skipped already. Reload the page.", "twice is refused")
  -- Two days longer: only the new days are left.
  lib.group[trip].meta.ends_on = "2027-01-06"
  eq(listed(), "+Climbing 1, -Litter box 2, -Bins out 2, -Choir 2, -Pay the rent 1", "a longer trip asks for the days that are new")
  lib.group[trip].meta.ends_on = "2027-01-04"
  eq(post(r.undo).message, "Undone.", "one undo")
  eq(FH.json.encode(lib.note[litter].meta) .. FH.json.encode(lib.note[plants].meta) .. FH.json.encode(lib.group[climbing].meta),
    FH.json.encode(before.litter) .. FH.json.encode(before.plants) .. FH.json.encode(before.climbing), "for all of it")
  eq(lib.group[trip].meta.goes_on, nil, "the trip as well")

  -- An undo does not overwrite what somebody changed since.
  r = go({ "note:" .. litter, "group:" .. climbing })
  post({ op = "skip", rule = "event_date", id = climbing, date = "2027-01-06" })
  local late = post(r.undo)
  eq(late.error, "That was changed again in the meantime, so it was not undone.", "a later change is kept")
  eq(lib.note[litter].meta.called_off ~= nil, true, "and nothing is half undone")

  -- Put back, several days at once, and a to-do that had gone on comes back.
  setup()
  go({ "note:" .. litter, "note:" .. plants })
  r = post({ op = "put_back", rule = "todo_due", id = litter, dates = { "2026-12-28", "2026-12-29" } })
  eq(r.message, "Litter box: back on 2 days.", "two days of eight")
  eq(lib.note[litter].meta.called_off, "2026-12-30, 2026-12-31, 2027-01-01, 2027-01-02, 2027-01-03, 2027-01-04", "the others stay off")
  r = post({ op = "put_back", rule = "todo_due", id = plants, dates = { "2026-12-29", "2027-01-01" } })
  eq(lib.note[plants].meta.due, "2026-12-29", "it is due when it was")
  eq(A.next_due(lib.note[plants].meta, "2026-12-29"), "2027-01-01", "and goes on from there")
  post(r.undo)
  eq(lib.note[plants].meta.due, "2027-01-07", "undone")
  -- This week's was moved to another day: it comes back there, and the next is as usual.
  setup()
  local bath = add("note", "todo", "Bath", { status = "open", due = "2026-12-31", repeats = "weekly", moved = "2026-12-29 > 2026-12-31" })
  go({ "note:" .. bath })
  eq(lib.note[bath].meta.due, "2027-01-05", "skipped until after the trip")
  post({ op = "put_back", rule = "todo_due", id = bath, date = "2026-12-31" })
  eq(lib.note[bath].meta.due .. " / " .. lib.note[bath].meta.moved, "2026-12-31 / 2026-12-29 > 2026-12-31", "back on the day it was moved to")
  eq(A.next_due(lib.note[bath].meta, "2026-12-31"), "2027-01-05", "a Tuesday stays a Tuesday")

  -- Its last round lies in the trip.
  setup()
  lib.note[litter].meta.repeats_until, lib.note[litter].meta.due = "2026-12-30", "2026-12-28"
  r = go({ "note:" .. litter })
  eq(lib.note[litter].meta.status, "done", "nothing is left of it")
  post(r.undo)
  eq(lib.note[litter].meta.status, "open", "until it is undone")

  -- Only Lena travels.
  setup({ starts_on = "2026-12-28", ends_on = "2027-01-04", with = "Lena" })
  eq(listed(), "+Climbing 1, -Choir 2", "what is hers is ticked, and where she only goes along is not")
  -- Three weeks of a daily chore.
  setup({ starts_on = "2027-01-01", ends_on = "2027-01-21" })
  go({ "note:" .. litter })
  eq(#lib.note[litter].meta.called_off, 21 * 12 - 2, "three weeks fit")
  truthy(#FH.schema.build(FH.carrier.todo) > 0 and not FH.schema.build(FH.carrier.todo):match('"skips":{[^}]*maxLength'), "and the field has no limit")

  -- Under way, over, and other days than the page showed.
  setup({ starts_on = "2026-12-20", ends_on = "2026-12-24" })
  eq(listed(), "+Climbing 1, -Litter box 3", "from today on")
  eq(select(2, post({ op = "away", id = trip, starts = "2026-12-20", ends = "2026-12-23", items = { "note:" .. litter } })), 400, "the trip has changed")
  eq(post({ op = "away", id = trip, starts = "2026-12-20", ends = "2026-12-24" }).message, "Nothing is skipped. It all goes on.", "nothing ticked")
  setup({ starts_on = "2026-12-10", ends_on = "2026-12-14" })
  eq(go({ "note:" .. litter }).error, "That trip is over.", "over")
  eq(FH.away.week_html({ env = env, monday = "2026-12-07", data = { trips = { items = { lib.group[trip] } } } }), "", "and not offered")

  -- Something in the days of a trip.
  setup()
  r = post({ op = "capture", text = "dentist 30 December 9:00" })
  truthy(r.message:find("You are away that day: Lake Holiday.", 1, true), "says so: " .. r.message)
  eq(post({ op = "capture", text = "dentist 28 December 9:00" }).message:find("away that day", 1, true), nil, "but not on the day they leave")
  eq(post({ op = "capture", text = "dentist 4 January 9:00" }).message:find("away that day", 1, true), nil, "nor on the last one")
  setup({ starts_on = "2026-12-28", ends_on = "2027-01-04", with = "Lena" })
  eq(post({ op = "capture", text = "Mira dentist 30 December 9:00" }).message:find("away", 1, true), nil, "Mira is at home")
  truthy(post({ op = "capture", text = "Lena dentist 30 December 9:00" }).message:find("Lena is away that day: Lake Holiday.", 1, true), "Lena is not")
end

-- The trip is off, or on other days: what was skipped for it comes back --------------------------
do
  local env, lena, mira, helga, climbing, kit, litter, plants, violin, holidays
  local function setup()
    reset()
    lib.breaks = true
    mira, lena, helga = add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" }), add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Helga Example", { role = "grandparent" })
    climbing = add("group", "event", "Climbing", { date = "2026-12-09", time = "17:00", repeats = "weekly" }, lena)
    kit = add("note", "todo", "Pack the climbing kit", { status = "open", due = "2026-12-30", repeats = "weekly" }, lena)
    litter = add("note", "todo", "Litter box", { status = "open", due = TODAY, repeats = "daily" }, mira)
    plants = add("note", "todo", "Plants", { status = "open", due = "2026-12-29", repeats = "weekly" }, mira)
    env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  end
  local function go(id, carrier, items, meanwhile)
    local meta = lib.group[id].meta
    return post({ op = "away", id = id, carrier = carrier, starts = meta.starts_on or meta.date, ends = meta.ends_on, items = items, meanwhile = meanwhile })
  end
  local function state() return FH.json.encode({ lib.group[climbing].meta, lib.note[kit].meta, lib.note[litter].meta, lib.note[plants].meta }) end
  local function off(kind, id) return tostring(lib[kind][id].meta.called_off) end

  setup()
  local before = state()
  holidays = add("group", "event", "School holidays", { date = "2026-12-28", ends_on = "2027-01-08" })
  go(holidays, "event", { "group:" .. climbing, "note:" .. kit })
  eq(lib.group[holidays].meta.skipped, "group:" .. climbing .. " 2026-12-30 2027-01-06; note:" .. kit .. " 2026-12-30 2027-01-06", "the holidays know what was skipped for them")
  local skipped = state()
  local r = post({ op = "delete", carrier = "event", id = holidays })
  eq(r.message, "Removed School holidays. Climbing on Wed 30 Dec and 3 more are back.", "removed: it says what is back")
  eq(state(), before, "and it is, the to-do as well, which is due on its day again")
  eq(post(r.undo).message, "Undone.", "one undo")
  eq(state(), skipped, "skipped as before")
  holidays = nil
  for id, row in pairs(lib.group) do if row.name == "School holidays" then holidays = id end end
  post({ op = "delete", carrier = "event", id = holidays })
  eq(state(), before, "and they come back a second time")

  -- Ends sooner, and later again.
  setup()
  holidays = add("group", "event", "School holidays", { date = "2026-12-28", ends_on = "2027-01-08" })
  go(holidays, "event", { "group:" .. climbing })
  r = post({ op = "move", rule = "event_date", id = holidays, ends_on = "2027-01-05" })
  eq(r.message, "School holidays: until Tue 5 Jan. Climbing on Wed 6 Jan is back.", "shorter")
  eq(tostring(r.offer) .. off("group", climbing) .. lib.group[holidays].meta.skipped, "nil2026-12-30group:" .. climbing .. " 2026-12-30", "only that one, and nothing is offered")
  post(r.undo)
  eq(off("group", climbing) .. lib.group[holidays].meta.ends_on, "2026-12-30, 2027-01-062027-01-08", "undone")
  -- Another week: what fell into the old days is back, and the new days are offered.
  r = post({ op = "move", rule = "event_date", id = holidays, date = "2027-01-11" })
  eq(r.message, "School holidays: moved to Mon 11 Jan until Fri 22 Jan. Climbing on Wed 30 Dec and 1 more are back.", "moved")
  eq(r.offer.label .. off("group", climbing) .. tostring(lib.group[holidays].meta.skipped), "Skip what repeats thennilnil", "with the way to the list")
  post(r.undo)
  eq(off("group", climbing), "2026-12-30, 2027-01-06", "undone as well")
  -- One day taken out of the middle.
  r = post({ op = "skip", rule = "event_date", id = holidays, date = "2026-12-30" })
  eq(r.message, "School holidays: not on Wed 30 Dec. The other days stay. Climbing on Wed 30 Dec is back.", "one day of them")
  local rest
  for id, row in pairs(lib.group) do if row.name == "School holidays" and id ~= holidays then rest = row end end
  eq(tostring(lib.group[holidays].meta.skipped) .. " / " .. rest.meta.skipped, "nil / group:" .. climbing .. " 2027-01-06", "each part knows its own")
  post(r.undo)
  eq(off("group", climbing) .. lib.group[holidays].meta.skipped, "2026-12-30, 2027-01-06group:" .. climbing .. " 2026-12-30 2027-01-06", "undone")

  -- What was changed by hand since then stays as it is: put back, and called off for another reason.
  setup()
  post({ op = "skip", rule = "event_date", id = climbing, date = "2027-01-06" })
  holidays = add("group", "event", "School holidays", { date = "2026-12-28", ends_on = "2027-01-08" })
  go(holidays, "event", { "group:" .. climbing, "note:" .. kit })
  post({ op = "put_back", rule = "todo_due", id = kit, dates = { "2026-12-30", "2027-01-06" } })
  r = post({ op = "delete", carrier = "event", id = holidays })
  eq(r.message, "Removed School holidays. Climbing on Wed 30 Dec is back.", "only what was skipped for them")
  eq(off("group", climbing), "2027-01-06", "the one that was called off before is still off")

  -- A trip in the holidays: the lesson and its kit stay off, and belong to the holidays from then on.
  setup()
  local trip = add("group", "event", "We are away", { date = "2026-12-28", ends_on = "2027-01-02" })
  go(trip, "event", { "group:" .. climbing, "note:" .. kit, "note:" .. plants })
  holidays = add("group", "event", "School holidays", { date = "2026-12-23", ends_on = "2027-01-08" })
  r = post({ op = "delete", carrier = "event", id = trip })
  eq(r.message, "Removed We are away. Plants on Tue 29 Dec is back. Climbing on Wed 30 Dec and 1 more stay off: School holidays.", "both are said")
  eq(off("group", climbing) .. off("note", kit) .. off("note", plants), "2026-12-302026-12-30nil", "and so it is")
  r = post({ op = "delete", carrier = "event", id = holidays })
  eq(r.message, "Removed School holidays. Climbing on Wed 30 Dec and 1 more are back.", "until these are gone, too")

  -- Its last round lay in them.
  setup()
  lib.note[plants].meta.repeats_until = "2026-12-30"
  trip = add("group", "event", "We are away", { date = "2026-12-28", ends_on = "2027-01-02" })
  go(trip, "event", { "note:" .. plants })
  eq(lib.note[plants].meta.status, "done", "nothing is left of it")
  post({ op = "delete", carrier = "event", id = trip })
  eq(lib.note[plants].meta.status .. lib.note[plants].meta.due, "open2026-12-29", "open again")

  -- Changed on the page of the trip itself, which tells the hub nothing.
  setup()
  trip = add("group", "trip", "Lake Holiday", { starts_on = "2026-12-28", ends_on = "2027-01-06" })
  go(trip, nil, { "group:" .. climbing })
  local function week()
    return FH.away.week_html({ env = env, monday = "2026-12-28", data = { trips = { items = { lib.group[trip] } } } })
  end
  eq(week():find("Put back", 1, true) and week():find("away_back", 1, true), nil, "nothing to put back")
  lib.group[trip].meta.ends_on = "2027-01-04"
  truthy(week():find("Its days have changed. ", 1, true) and week():find(">Put back Climbing on Wed 6 Jan<", 1, true), "the week offers it")
  r = post({ op = "away_back", id = trip })
  eq(r.message, "Climbing on Wed 6 Jan is back.", "one tap")
  eq(week():find("away_back", 1, true), nil, "and the offer is gone")
  post(r.undo)
  eq(off("group", climbing), "2026-12-30, 2027-01-06", "undone")

  -- The cat: Helga does it meanwhile.
  setup()
  before = state()
  trip = add("group", "trip", "Lake Holiday", { starts_on = "2026-12-28", ends_on = "2027-01-04" })
  local html = FH.away.form_html(lib.group[trip], FH.away.list(env, lib.group[trip]))
  truthy(html:find('<label for="away-' .. trip .. "-who-" .. litter .. '">Meanwhile<span class="fh-sr-only">, Litter box</span></label>', 1, true), "a daily job asks who does it")
  eq(select(2, html:gsub("<select", "")) .. html:match("<select.-</select>"):gsub("<[^>]+>", "|"), "3||nobody yet||Helga||nobody, skip it||Lena, as usual||", "every chore does, for when it is not ticked, and only those who stay can")
  r = go(trip, nil, { "group:" .. climbing }, { "note:" .. litter .. " " .. helga, "" })
  eq(r.message, "Skipped while you are away: Climbing. Litter box: Helga, Mon 28 Dec to Mon 4 Jan.", "given and not skipped")
  local hers
  for id, row in pairs(lib.note) do if row.name == "Litter box" and id ~= litter then hers = id end end
  local meta = lib.note[hers].meta
  eq(lib.note[hers].ownerId .. " " .. meta.due .. " " .. meta.repeats .. " " .. meta.repeats_until, helga .. " 2026-12-28 daily 2027-01-04", "a job of hers for these days")
  eq(off("note", litter) .. lib.note[litter].meta.skips:sub(1, 10) .. lib.note[litter].meta.due, "nil2026-12-28" .. TODAY, "Mira's goes on around them")
  post(r.undo)
  eq(state() .. tostring(lib.note[hers]), before .. "nil", "undone in one go")
  -- Once that is said it is not asked again.
  r = go(trip, nil, {}, { "note:" .. litter .. " " .. helga })
  local again, asked = FH.away.list(env, lib.group[trip]), 0
  for _, one in ipairs(again.rows) do if one.row.name == "Litter box" then asked = asked + 1 end end
  eq(asked .. again.given[1], "0Litter box (Helga)", "but who does it stands there")
  post(r.undo)
  -- Shorter: the last days are Mira's again. Removed: all of them.
  go(trip, nil, {}, { "note:" .. litter .. " " .. helga })
  for id, row in pairs(lib.note) do if row.name == "Litter box" and id ~= litter then hers = id end end
  lib.group[trip].meta.ends_on = "2027-01-02"
  r = post({ op = "away_back", id = trip })
  eq(r.message .. lib.note[hers].meta.repeats_until, "Litter box on Sun 3 Jan and 1 more are back.2027-01-02", "Helga's end with the trip")
  eq(FH.dates.next_round("2027-01-02", "daily", "2027-01-03", lib.note[litter].meta.skips), "2027-01-03", "and Mira has the day after")
  post(r.undo)
  eq(lib.note[hers].meta.repeats_until, "2027-01-04", "undone")
  lib.group[trip].meta.starts_on, lib.group[trip].meta.ends_on = "2027-02-01", "2027-02-08"
  post({ op = "away_back", id = trip })
  eq(tostring(lib.note[hers]) .. state(), "nil" .. before, "a trip in February: nothing is left of it")

  -- The rent is paid from the beach, and what somebody does all the same is no question any more.
  local function all_the_same()
    setup()
    add("note", "todo", "Dust the piano", { status = "open", due = "2026-12-30", repeats = "biweekly" }, mira)
    local rent, photos = add("note", "todo", "Pay the rent", { status = "open", due = "2027-01-01", repeats = "monthly" }, mira), add("note", "todo", "Sort the photos", { status = "open", due = "2026-12-29", repeats = "weekly" }, mira)
    trip = add("group", "trip", "Lake Holiday", { starts_on = "2026-12-28", ends_on = "2027-01-04" })
    local function open_ones()
      local out = {}
      for _, one in ipairs(FH.away.list(env, lib.group[trip]).rows) do
        if (one.on or one.ask and not one.waits and not one.stays and not one.usual) then out[#out + 1] = one.row.name end
      end
      return table.concat(out, ", ")
    end
    eq(open_ones(), "Climbing, Pack the climbing kit, Sort the photos, Litter box, Plants", "the rent and what waits are no question")
    local page = FH.away.form_html(lib.group[trip], FH.away.list(env, lib.group[trip]))
    truthy(page:find('<option value="note:' .. rent .. ' self" selected>Mira, as usual</option>', 1, true), "she does it from there")
    truthy(page:find("Dust the piano</span> <span class=\"fh-muted\">Mira · every 2 weeks · Wed 30 Dec · waits until you are back", 1, true), "the piano waits")
    local climb, rent_self = { "group:" .. climbing, "note:" .. kit }, "note:" .. rent .. " self"
    local res = go(trip, nil, climb, { rent_self, "note:" .. litter .. " " .. helga, "note:" .. plants .. " " .. helga, "note:" .. photos .. " self" })
    eq(lib.group[trip].meta.as_usual, "Sort the photos; Pay the rent", "who does it anyway is remembered")
    eq(open_ones(), "", "nothing is left to say")
    -- Saved once more, with nothing changed.
    local more = { go(trip, nil, {}, { rent_self, "note:" .. photos .. " self" }), go(trip, nil, {}, { rent_self, "note:" .. photos .. " self" }) }
    eq(open_ones() .. tostring(lib.group[trip].meta.goes_on), "nil", "and it stays like that")
    eq(FH.away.week_html({ env = env, monday = "2026-12-28", data = { trips = { items = { lib.group[trip] } } } }):match("<summary[^>]*>(.-)</summary>"), "2 skipped, 2 given away · See list", "the button counts nothing more")
    for _, one in ipairs({ more[2], more[1], res }) do post(one.undo) end
    eq(lib.group[trip].meta.as_usual, nil, "undone")
    -- Nothing but that.
    res = go(trip, nil, {}, { rent_self, "note:" .. kit .. " self", "note:" .. litter .. " self", "note:" .. plants .. " self", "note:" .. photos .. " self" })
    eq(res.message, "Nothing is skipped. It all goes on.", "all of it as usual")
    eq(open_ones(), "", "that is an answer")
    -- In the school holidays most of it is no question at all.
    holidays = add("group", "event", "School holidays", { date = "2026-12-28", ends_on = "2027-01-08" })
    page = FH.away.form_html(lib.group[holidays], FH.away.list(env, lib.group[holidays]))
    truthy(page:find("Climbing", 1, true) < page:find("Goes on as usual (5)", 1, true) and page:find("Goes on as usual (5)", 1, true) < page:find("Plants", 1, true), "folded")
  end
  all_the_same()

  -- "Violin every Wednesday and Friday" is two entries and one line.
  setup()
  violin = { add("group", "event", "Violin", { date = "2026-12-09", repeats = "weekly" }, lena), add("group", "event", "Violin", { date = "2026-12-11", repeats = "weekly" }, lena) }
  add("group", "event", "Violin", { date = "2026-12-10", repeats = "weekly" }, mira)
  holidays = add("group", "event", "School holidays", { date = "2026-12-28", ends_on = "2027-01-03" })
  html = FH.away.form_html(lib.group[holidays], FH.away.list(env, lib.group[holidays]))
  local both = "group:" .. violin[1] .. "+group:" .. violin[2]
  truthy(html:find('value="' .. both .. '" checked> <span>Violin</span> <span class="fh-muted">Lena · every Wed and Fri · Wed 30 Dec, Fri 1 Jan<', 1, true), "one tick for both days")
  eq(select(2, html:gsub("<span>Violin</span>", "")), 2, "and Mira's is another one")
  r = go(holidays, "event", { both })
  eq(r.message .. off("group", violin[1]) .. off("group", violin[2]), "Skipped from Mon 28 Dec to Sun 3 Jan: Violin.2026-12-302027-01-01", "both are off")
end

-- A series that moves takes along what was left out of it ----------------------------------------
do
  local lena, mira, helga, climbing, bedding, litter, trip
  local function setup()
    reset()
    lib.breaks = true
    mira, lena, helga = add("group", "person", "Mira Example", { role = "parent" }), add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Helga Example", { role = "grandparent" })
    climbing = add("group", "event", "Climbing", { date = "2026-12-10", time = "17:00", repeats = "weekly" }, lena)
    bedding = add("note", "todo", "Bedding", { status = "open", due = "2026-12-26", repeats = "biweekly" }, mira)
    litter = add("note", "todo", "Litter box", { status = "open", due = TODAY, repeats = "daily" }, mira)
    trip = add("group", "trip", "Lake Holiday", { starts_on = "2027-01-22", ends_on = "2027-01-29" })
  end
  local function state() return FH.json.encode({ lib.group[climbing].meta, lib.note[bedding].meta, lib.note[litter].meta, lib.group[trip].meta }) end
  local function move(id, only, date, more)
    local op = { op = "move", rule = lib.group[id] and "event_date" or "todo_due", id = id, only = only, date = date, span = "every" }
    for k, v in pairs(more or {}) do op[k] = v end
    return post(op)
  end
  local function skip(id, date) return post({ op = "skip", rule = lib.group[id] and "event_date" or "todo_due", id = id, date = date }) end
  local function away(items, meanwhile) return post({ op = "away", id = trip, starts = "2027-01-22", ends = "2027-01-29", items = items, meanwhile = meanwhile }) end
  local function off(id) local meta = (lib.group[id] or lib.note[id]).meta return tostring(meta.called_off) .. " | " .. tostring(meta.skips) end
  -- Every change is undone in one go.
  local function undone(r, before, what)
    eq(tostring(post(r.undo).message) .. state(), "Undone." .. before, what .. ", undone")
    local n = 0
    for _ in pairs(lib.group) do n = n + 1 end
    for _ in pairs(lib.note) do n = n + 1 end
    eq(n, 7, what .. ", and nothing is left over")
  end

  -- By hand: in the same week, and still crossed out.
  setup()
  skip(climbing, "2027-01-07")
  local before = state()
  local r = move(climbing, "2026-12-31", "2026-12-29")
  eq(r.message, "Climbing: moved to Tue 29 Dec, from Tue 29 Dec on. Tue 5 Jan is skipped in place of Thu 7 Jan.", "the message says where it went")
  eq(off(climbing), "2027-01-05 | 2027-01-05", "crossed out in its week")
  undone(r, before, "by hand")
  -- A week later or sooner the day is the same one, and three weeks back as well.
  for _, to in ipairs({ "2027-01-07", "2026-12-24" }) do
    setup()
    skip(climbing, "2027-01-28")
    r = move(climbing, to == "2027-01-07" and "2026-12-31" or "2027-01-14", to)
    eq(off(climbing), "2027-01-28 | 2027-01-28", "still the 28th from " .. to)
    truthy(r.message:find(" Thu 28 Jan stays skipped.", 1, true), "and said: " .. r.message)
  end
  -- What was skipped on the way back is still off, and what came before stays with the first part.
  setup()
  skip(climbing, "2026-12-24")
  skip(climbing, "2027-01-07")
  before = state()
  r = move(climbing, "2027-01-21", "2026-12-29")
  eq(off(climbing), "2027-01-05 | 2027-01-05", "a skipped one between the two days")
  local first
  for id, row in pairs(lib.group) do if row.name == "Climbing" and id ~= climbing then first = row end end
  truthy(first.meta.called_off:find("2026-12-24", 1, true) and first.meta.repeats_until == "2026-12-28", "the 24th is crossed out in the part before")
  undone(r, before, "three weeks back")
  -- The day she puts it on takes place.
  setup()
  skip(climbing, "2027-01-07")
  r = move(climbing, "2026-12-31", "2027-01-07")
  eq(off(climbing), "nil | nil", "put on the very day")
  truthy(r.message:find(" Thu 7 Jan takes place.", 1, true), "said: " .. r.message)
  -- Only the time: nothing moves, and nothing is said.
  setup()
  skip(climbing, "2027-01-07")
  r = move(climbing, "2026-12-31", "2026-12-31", { time = "18:00" })
  eq(r.message .. off(climbing), "Climbing: now at 18:00, from Thu 31 Dec on.2027-01-07 | 2027-01-07", "another time")
  -- Everything before it was skipped: that is still seen.
  setup()
  lib.group[climbing].meta.date = "2026-12-24"
  skip(climbing, "2026-12-24")
  move(climbing, "2026-12-31", "2026-12-29")
  first = nil
  for id, row in pairs(lib.group) do if row.name == "Climbing" and id ~= climbing then first = row end end
  eq(first and first.meta.called_off, "2026-12-24", "the first one is crossed out where it was")

  -- A trip: worked out again from its days.
  setup()
  away({ "group:" .. climbing })
  eq(lib.group[trip].meta.skipped, "group:" .. climbing .. " 2027-01-28", "the lesson on the lake")
  before = state()
  r = move(climbing, "2026-12-31", "2026-12-28")
  eq(r.message, "Climbing: moved to Mon 28 Dec, from Mon 28 Dec on. Mon 25 Jan stays skipped: Lake Holiday.", "said with the name of the trip")
  eq(off(climbing) .. lib.group[trip].meta.skipped, "2027-01-25 | 2027-01-25group:" .. climbing .. " 2027-01-25", "and the first of February is on")
  local known = lib.group[climbing]
  undone(r, before, "a trip")
  move(climbing, "2026-12-31", "2026-12-28")
  lib.group[trip].meta.starts_on, lib.group[trip].meta.ends_on = "2027-02-22", "2027-02-26"
  r = post({ op = "away_back", id = trip })
  eq(r.message .. off(climbing), "Climbing on Mon 25 Jan is back.nil | nil", "the trip still knows what is its own")
  truthy(known, "one entry all along")
  -- A Friday lies twice in it, a skip by hand stays one, and one put back is on.
  setup()
  skip(climbing, "2027-01-07")
  away({ "group:" .. climbing })
  r = move(climbing, "2026-12-31", "2027-01-01")
  eq(r.message, "Climbing: moved to Fri 1 Jan, from Fri 1 Jan on. Fri 8 Jan is skipped in place of Thu 7 Jan. Fri 22 Jan and Fri 29 Jan stay skipped: Lake Holiday.", "both kinds")
  eq(off(climbing), "2027-01-08, 2027-01-22, 2027-01-29 | 2027-01-08, 2027-01-22, 2027-01-29", "three of them")
  post({ op = "put_back", rule = "event_date", id = climbing, date = "2027-01-29" })
  move(climbing, "2027-01-15", "2027-01-11")
  eq(off(climbing), "nil | nil", "the one Monday in it takes the place of the one she put back")
  eq(lib.group[trip].meta.skipped:match("2027%-01%-25"), "2027-01-25", "and the trip remembers that")
  -- Two parts of one series in one change, and one undo for the trip.
  setup()
  away({ "group:" .. climbing })
  move(climbing, "2027-01-28", nil, { time = "18:00" })
  setup()
  lib.group[trip].meta.starts_on, lib.group[trip].meta.ends_on = "2027-01-04", "2027-01-24"
  post({ op = "away", id = trip, starts = "2027-01-04", ends = "2027-01-24", items = { "group:" .. climbing } })
  post({ op = "put_back", rule = "event_date", id = climbing, date = "2027-01-14" })
  move(climbing, "2027-01-14", "2027-01-14", { time = "18:00" })
  local early
  for id, row in pairs(lib.group) do if row.name == "Climbing" and id ~= climbing then early = id end end
  before = state() .. FH.json.encode(lib.group[early].meta)
  r = move(early, "2026-12-31", "2026-12-29")
  eq(off(early) .. " / " .. off(climbing), "2027-01-05, 2027-01-21 | 2027-01-05, 2027-01-21 / 2027-01-19 | 2027-01-19", "each part has its own, and the first keeps what lies after its end")
  eq(lib.group[early].meta.repeats_until .. " " .. lib.group[climbing].meta.date, "2027-01-11 2027-01-12", "and they do not overlap")
  eq(r.message:gsub("^.-on%. ", ""), "Tue 5 Jan stays skipped: Lake Holiday. Tue 19 Jan stays skipped: Lake Holiday.", "and both are said")
  eq(tostring(post(r.undo).message) .. state() .. FH.json.encode(lib.group[early].meta), "Undone." .. before, "one undo for both")

  -- A chore: every two weeks, three weeks sooner. What is due in the trip by then waits as well.
  setup()
  lib.note[bedding].meta.due = "2027-01-09"
  away({ "note:" .. bedding })
  eq(lib.group[trip].meta.skipped, "note:" .. bedding .. " 2027-01-23", "the bedding on the lake")
  before = state()
  r = move(bedding, nil, "2026-12-26")
  eq(r.message, "Bedding: moved to Sat 26 Dec, from now on. Sat 23 Jan stays skipped: Lake Holiday.", "two weeks sooner it is the same day")
  undone(r, before, "the bedding")
  r = move(bedding, nil, "2026-12-31")
  eq(off(bedding), "2027-01-28 | 2027-01-28", "a Thursday in the other week")
  post(r.undo)
  r = move(bedding, nil, "2027-01-02")
  eq(r.message, "Bedding: moved to Sat 2 Jan, from now on. Nothing of it is skipped for Lake Holiday any more.", "or none")
  eq(off(bedding) .. tostring(lib.group[trip].meta.skipped), "nil | nilnil", "with nothing left behind")
  undone(r, before, "none in the trip")
  -- By hand, in the week in which it does not come any more.
  setup()
  skip(bedding, "2027-01-23")
  r = move(bedding, nil, "2027-01-02")
  eq(r.message .. off(bedding), "Bedding: moved to Sat 2 Jan, from now on. Sat 23 Jan was skipped, and is not among its days any more.nil | nil", "said, not silent")
  -- Another rhythm.
  setup()
  skip(climbing, "2027-01-07")
  skip(climbing, "2027-01-14")
  away({ "group:" .. climbing })
  before = state()
  r = post({ op = "move", rule = "event_date", id = climbing, only = "2026-12-31", span = "every", repeats = "biweekly" })
  eq(off(climbing), "2027-01-14, 2027-01-28 | 2027-01-14, 2027-01-28", "every two weeks: what is still one of its days")
  truthy(r.message:find("Thu 7 Jan was skipped, and is not among its days any more.", 1, true) and r.message:find("Thu 28 Jan stays skipped: Lake Holiday.", 1, true), "said: " .. r.message)
  undone(r, before, "another rhythm")
  -- The litter box, which Helga does meanwhile, and which is weekly from now on.
  setup()
  away({}, { "note:" .. litter .. " " .. helga })
  post({ op = "move", rule = "todo_due", id = litter, repeats = "weekly" })
  eq(off(litter), "nil | 2027-01-26", "Helga has that one, and it is not called off")
  -- The rent.
  setup()
  local rent = add("note", "todo", "Rent", { status = "open", due = "2026-12-31", repeats = "monthly" })
  skip(rent, "2027-02-28")
  move(rent, nil, "2027-01-15")
  eq(off(rent), "2027-02-15 | 2027-02-15", "the February one is still the February one")
  -- A round on another day belongs to the round of its week.
  setup()
  post({ op = "move", rule = "event_date", id = climbing, only = "2027-01-07", date = "2027-01-08", span = "once" })
  r = move(climbing, "2026-12-31", "2026-12-29")
  eq(r.message .. off(climbing), "Climbing: moved to Tue 29 Dec, from Tue 29 Dec on. Fri 8 Jan stays as it is.nil | 2027-01-05", "that one is in its place")
  local moved
  for _, row in pairs(lib.group) do if row.meta.round_of == climbing then moved = row.meta end end
  eq(moved.round .. " " .. moved.usual, "2027-01-05 Tue 17:00", "and says so")
end

-- One of them is away: what is theirs waits for somebody else, and nothing else is touched ---------
do
  local env, mira, jonas, theo, helga, lunch, vacuum, swimming, away
  local function setup()
    reset()
    lib.breaks = true
    mira, jonas = add("group", "person", "Mira Example", { role = "parent" }), add("group", "person", "Jonas Example", { role = "partner" })
    theo, helga = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" }), add("group", "person", "Helga Example", { role = "grandparent" })
    lunch = add("note", "todo", "Make school lunch", { status = "open", due = "2026-12-23", repeats = "weekdays", with = "in turns with Mira" }, jonas)
    vacuum = add("note", "todo", "Vacuum", { status = "open", due = TODAY, repeats = "weekly" }, jonas)
    swimming = add("group", "event", "Swimming", { date = "2026-12-22", time = "17:00", repeats = "weekly", with = "Jonas" }, theo)
    add("group", "event", "Choir", { date = "2026-12-23", time = "19:00", repeats = "weekly" }, jonas)
    add("note", "todo", "Water the plants", { status = "open", due = "2027-01-12", repeats = "weekly" }, mira)
    add("group", "event", "Yoga", { date = "2026-12-22", time = "20:00", repeats = "weekly" }, mira)
    add("note", "todo", "Litter box", { status = "open", due = TODAY, repeats = "daily" })
    away = add("group", "event", "Jonas away", { date = "2027-01-11", ends_on = "2027-01-13" }, jonas)
    env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  end
  local function rows()
    local out = {}
    for i, one in ipairs(FH.away.list(env, lib.group[away]).rows) do
      out[i] = (one.on and "+" or "-") .. one.row.name .. " (" .. tostring(one.who) .. ") " .. table.concat(one.rounds, " ") .. (one.ask and " " .. one.ask .. ":" .. (one.preset and FH.hub.person_in(env, one.preset).short or "?") or "")
    end
    return table.concat(out, "\n")
  end
  local function form() return FH.away.form_html(lib.group[away], FH.away.list(env, lib.group[away])) end
  local function go(items, meanwhile) return post({ op = "away", carrier = "event", id = away, starts = lib.group[away].meta.date, ends = lib.group[away].meta.ends_on, items = items, meanwhile = meanwhile }) end
  -- What the form sends when nothing is touched.
  local function as_it_is(more)
    local items, meanwhile, html = {}, {}, form()
    for key in html:gmatch('name="items%[%]" value="([^"]*)" checked') do items[#items + 1] = key end
    for value in html:gmatch('<option value="([^"]+)" selected') do meanwhile[#meanwhile + 1] = value end
    for _, value in ipairs(more or {}) do meanwhile[#meanwhile + 1] = value end
    return go(items, meanwhile)
  end
  local function state()
    local out = {}
    for _, kind in ipairs({ "note", "group" }) do for id, row in pairs(lib[kind]) do out[#out + 1] = kind .. id .. row.name .. tostring(row.ownerId) .. FH.json.encode(row.meta) end end
    table.sort(out)
    return table.concat(out, "\n")
  end
  local function named(name, but)
    for _, kind in ipairs({ "note", "group" }) do for id, row in pairs(lib[kind]) do if row.name == name and id ~= but then return row end end end
    return nil
  end

  setup()
  eq(rows(), table.concat({ "+Choir (Jonas) 2027-01-13", "-Make school lunch (Jonas in turns with Mira) 2027-01-12 job:Mira", "-Swimming (Theo, with Jonas) 2027-01-12 child:?", "-Vacuum (Jonas) 2027-01-12 job:?" }, "\n"),
    "only what is his is listed, of the turns only his, and only his own evening is ticked")
  local html = form()
  truthy(html:find("Ticked is what is skipped. For the rest, say who does it meanwhile, or tick what nobody has to do.", 1, true), "and the text says so")
  truthy(html:find('">Who takes Theo?<span class="fh-sr-only">, Swimming</span></label>', 1, true), "Theo is asked for by name")
  local before = state()
  local r = as_it_is({ "group:" .. swimming .. " " .. mira })
  eq(r.message, "Skipped from Mon 11 Jan to Wed 13 Jan: Choir. Make school lunch: Mira, Tue 12 Jan. Swimming: with Mira, Tue 12 Jan.", "saved as it stands")
  eq(tostring(lib.note[lunch].meta.called_off) .. lib.note[lunch].meta.skips, "nil2027-01-12", "nobody's lunch is called off")
  local hers = named("Make school lunch", lunch)
  eq(hers.ownerId .. " " .. hers.meta.due .. " " .. tostring(hers.meta.repeats) .. " " .. hers.meta.usual, mira .. " 2027-01-12 nil Tue", "the one of his turn is Mira's, once")
  local agenda = {}
  local data = { persons = { items = { lib.group[mira], lib.group[jonas] } }, todos = { items = { lib.note[lunch], hers } } }
  for _, item in ipairs(FH.hub.agenda(TODAY, data, "2027-01-11", "2027-01-16")) do agenda[#agenda + 1] = item.date:sub(9) .. FH.hub.person_in(env, item.owner_id).short end
  eq(table.concat(agenda, " "), "11Mira 12Mira 13Mira 14Jonas 15Mira", "Mira's own turns stay hers, and it goes on in turns after that")
  local with_her = named("Swimming", swimming)
  eq(with_her.ownerId .. " " .. with_her.meta.with .. " " .. with_her.meta.time .. " " .. tostring(lib.group[swimming].meta.called_off), theo .. " Mira 17:00 nil", "Theo swims, with Mira")
  eq(rows(), "-Vacuum (Jonas) 2027-01-12 job:?", "only the vacuum is still open")
  eq(table.concat(FH.away.list(env, lib.group[away]).given, ", "), "Make school lunch (Mira), Swimming (Mira)", "and who has the others is said")
  local skipped = lib.group[away].meta.skipped
  -- He stays at home after all.
  local gone = post({ op = "delete", carrier = "event", id = away })
  eq(gone.message, "Removed Jonas away. Make school lunch on Tue 12 Jan and 2 more are back.", "all of it is his again")
  eq(tostring(named("Swimming", swimming)) .. tostring(named("Make school lunch", lunch)) .. tostring(lib.note[lunch].meta.skips), "nilnilnil", "with nothing left over")
  eq(post(gone.undo).message .. named("Jonas away").meta.skipped, "Undone." .. skipped, "and that can be undone")
  setup()
  r = as_it_is({ "group:" .. swimming .. " " .. mira })
  eq(tostring(post(r.undo).message) .. state(), "Undone." .. before, "one undo for all of it")

  -- Two weeks: his turns only, in one entry that leaves hers out.
  setup()
  lib.group[away].meta.ends_on = "2027-01-22"
  r = as_it_is()
  truthy(r.message:find("Make school lunch: Mira, 5 times.", 1, true), "five of ten: " .. r.message)
  hers = named("Make school lunch", lunch)
  eq(hers.meta.due .. " " .. hers.meta.repeats .. " " .. hers.meta.repeats_until .. " / " .. hers.meta.skips, "2027-01-12 weekdays 2027-01-22 / 2027-01-13, 2027-01-15, 2027-01-19, 2027-01-21", "one entry, without the days on which it is hers anyway")
  local count = {}
  data.todos.items = { lib.note[lunch], hers }
  for _, item in ipairs(FH.hub.agenda(TODAY, data, "2027-01-11", "2027-01-23")) do
    count[item.date] = (count[item.date] or 0) + 1
    eq(item.owner_id, mira, "Jonas has none on " .. item.date)
  end
  for _, iso in ipairs(FH.dates.occurrences("2027-01-11", "weekdays", "2027-01-11", "2027-01-23")) do eq(count[iso], 1, "one lunch on " .. iso) end
  -- Shorter: only the turns after it are his again.
  local back = post({ op = "move", rule = "event_date", id = away, ends_on = "2027-01-15" })
  truthy(back.message:find("Make school lunch on ", 1, true), "said: " .. back.message)
  data.todos.items = { lib.note[lunch], named("Make school lunch", lunch) }
  count = {}
  for _, item in ipairs(FH.hub.agenda(TODAY, data, "2027-01-11", "2027-01-23")) do count[#count + 1] = FH.hub.person_in(env, item.owner_id).short:sub(1, 1) end
  eq(table.concat(count), "MMMMMJMJMJ", "his turns are his after that")
  eq(#count, 10, "one lunch a day all the same")

  -- Mira and Jonas take Theo in turns: only the round of his turn is asked for, and hers is preset.
  setup()
  lib.group[swimming].meta.with = "in turns with Mira, Jonas"
  eq(rows():match("%-Swimming[^\n]*"), "-Swimming (Theo, with Jonas) 2027-01-12 child:Mira", "his turn")
  lib.group[away].meta.date, lib.group[away].meta.ends_on = "2027-01-18", "2027-01-20"
  eq(rows():find("Swimming", 1, true), nil, "in the week after it is hers, and no matter of this")
  -- The kit goes with a lesson that is off.
  setup()
  lib.group[away].ownerId, lib.group[away].name = theo, "Theo away"
  lib.group[away].meta.date = "2027-01-10"
  local bag = add("note", "todo", "Pack the swimming bag", { status = "open", due = "2027-01-11", repeats = "weekly" }, theo)
  eq(rows(), "+Pack the swimming bag (Theo) 2027-01-11 job:?\n+Swimming (Theo) 2027-01-12", "also when it is packed the day before")
  r = post({ op = "skip", rule = "event_date", id = swimming, date = "2027-01-12" })
  eq(r.offer.label .. r.offer.op.date .. r.offer.op.id, "Skip Pack the swimming bag too2027-01-11" .. bag, "and by hand it is offered for that day")

  -- Everybody is away: Grandma takes the bins, which were nobody's until then.
  setup()
  local home = add("group", "residence", "Our Flat", { trash_days = { "thursday" } })
  lib.homes = home
  local trip = add("group", "trip", "Lake Holiday", { starts_on = "2027-01-06", ends_on = "2027-01-15" })
  html = FH.away.form_html(lib.group[trip], FH.away.list(env, lib.group[trip]))
  truthy(html:find('<span>Bins out: Our Flat</span> <span class="fh-muted">every Thu · Thu 7 Jan, Thu 14 Jan</span></label>', 1, true), "they stand in the list, with a box like the others")
  before = state()
  r = post({ op = "away", id = trip, starts = "2027-01-06", ends = "2027-01-15", meanwhile = { "bins:" .. home .. " " .. helga } })
  eq(r.message, "Bins out: Our Flat: Helga, Thu 7 Jan, Thu 14 Jan.", "Helga has both")
  local chore
  for _, row in pairs(lib.note) do if row.meta.bins_of == home then chore = row end end
  eq(tostring(chore.ownerId) .. chore.meta.due .. chore.meta.skips, "nil2026-12-242027-01-07, 2027-01-14", "the others are nobody's as before")
  eq(named("Bins out: Our Flat", chore.id).ownerId, helga, "hers")
  eq(tostring(post(r.undo).message) .. state(), "Undone." .. before, "undone, and no chore any more")
  -- Nobody has to: a box like everything else.
  r = post({ op = "away", id = trip, starts = "2027-01-06", ends = "2027-01-15", items = { "bins:" .. home } })
  eq(r.message, "Skipped while you are away: Bins out: Our Flat.", "nobody puts them out")
  chore = named("Bins out: Our Flat")
  eq(chore.meta.due .. " " .. chore.meta.skips .. " " .. chore.meta.called_off, "2026-12-24 2027-01-07, 2027-01-14 2027-01-07, 2027-01-14", "both days")
  truthy(lib.group[trip].meta.skipped:find("note:" .. chore.id, 1, true), "and the trip knows it")
  eq(post(r.undo).error or state(), before, "undone")

  -- Who can have a job on a day on which they are away.
  env.away_rows = { lib.group[trip], lib.group[away] }
  local function free(iso) local out = {} for i, p in ipairs(FH.away.takers(env, iso)) do out[i] = p.short end return table.concat(out, " ") end
  eq(free("2027-01-05") .. "/" .. free("2027-01-07") .. "/" .. free("2027-01-15"), "Jonas Mira/Helga/Jonas Mira", "Helga while they are at the lake")
  env.away_rows = { lib.group[away] }
  eq(free("2027-01-11") .. "/" .. free("2027-01-14"), "Mira/Jonas Mira", "Mira while Jonas is away")
  -- And whoever has one in these days is said to be away, like for an appointment.
  local cat = add("note", "todo", "Feed the cat", { status = "open", due = "2027-01-12" }, helga)
  data = { persons = { items = { lib.group[mira], lib.group[jonas], lib.group[helga] } }, trips = { items = { lib.group[trip] } }, todos = { items = { lib.note[vacuum], lib.note[cat] } } }
  local said = {}
  for _, at in ipairs(FH.hub.spread(FH.hub.agenda(TODAY, data, "2027-01-04", "2027-01-13"), env.people)) do
    if at.item.rule == "todo_due" then said[#said + 1] = at.item.title .. ": " .. table.concat(at.item.clashes or {}, ", ") end
  end
  table.sort(said)
  eq(table.concat(said, "\n"), "Feed the cat: \nVacuum: \nVacuum: Lake Holiday that day", "Jonas's job in the middle of the trip, and not Helga's")
end

-- Two weekdays in one line are two single days, and with one tap every week ------------------------
do
  reset()
  add("group", "person", "Mira Example", { role = "parent" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local r = post({ op = "capture", text = "football Theo Mon and Wed 17:00" })
  eq(r.offer and r.offer.label, "Every Mon and Wed", "offered: " .. r.message)
  local function days()
    local out = {}
    for _, row in pairs(lib.group) do if row.name == "football" or row.name == "football Theo" then out[#out + 1] = row.meta.date .. " " .. tostring(row.meta.repeats) .. " " .. row.ownerId - theo end end
    table.sort(out)
    return table.concat(out, ", ")
  end
  local before = days()
  r = post(r.offer.op)
  eq(days(), (before:gsub("nil", "weekly")), "both are weekly: " .. r.message)
  post(r.undo)
  eq(days(), before, "undone")
  eq(post({ op = "capture", text = "football Theo Mon and Wed next week 17:00" }).offer, nil, "not for one certain week")
end

-- The further weekdays stand in the form of a to-do without a date as well --------------------------
do
  reset()
  local jonas = add("group", "person", "Jonas Example", { role = "partner" })
  local cellar = add("note", "todo", "Sort the cellar", { status = "open" }, jonas)
  local r = post({ op = "move", rule = "todo_due", id = cellar, date = "2026-12-28", repeats = "weekly", also = { "3" } })
  local out = {}
  for _, row in pairs(lib.note) do if row.name == "Sort the cellar" then out[#out + 1] = row.meta.due .. " " .. row.meta.repeats end end
  table.sort(out)
  eq(table.concat(out, ", "), "2026-12-28 weekly, 2026-12-30 weekly", "Monday and Wednesday: " .. r.message)
end

-- A trip is deleted on its own page, where the hub is not asked ------------------------------------
do
  reset()
  lib.breaks = true
  local mira, helga = add("group", "person", "Mira Example", { role = "parent" }), add("group", "person", "Helga Example", { role = "grandparent" })
  local jonas = add("group", "person", "Jonas Example", { role = "partner" })
  local climbing = add("group", "event", "Climbing", { date = "2026-12-24", time = "17:00", repeats = "weekly" }, mira)
  local litter = add("note", "todo", "Litter box", { status = "open", due = TODAY, repeats = "daily" })
  local trip = add("group", "trip", "Lake Holiday", { starts_on = "2027-01-06", ends_on = "2027-01-15" })
  local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  local function week(monday, ctx)
    env.ctx = ctx or {}
    return FH.away.week_html({ env = env, monday = monday, data = { trips = { items = { lib.group[trip] } } } })
  end
  post({ op = "away", id = trip, starts = "2027-01-06", ends = "2027-01-15", items = { "group:" .. climbing }, meanwhile = { "note:" .. litter .. " " .. helga } })
  local r = post({ op = "move", rule = "todo_due", id = litter, span = "every", person_id = tostring(jonas) })
  eq(r.message, "Litter box: given to Jonas, from now on. Helga keeps 6 to 15 Jan.", "a week of hers is not one day")
  post(r.undo)
  r = post({ op = "move", rule = "todo_due", id = litter, span = "every", time = "07:00" })
  local hers
  for _, row in pairs(lib.note) do if row.meta.round_of == litter then hers = row end end
  eq(hers.meta.time, "07:00", "another hour is hers as well: " .. r.message)
  truthy(r.message:find("The same for Helga, 6 to 15 Jan.", 1, true), "and said: " .. r.message)
  post(r.undo)
  eq(hers.meta.time, nil, "undone for both")
  env.away_rows = { lib.group[trip] }
  eq(FH.week.is_away(env, { owner_id = helga, date = "2027-01-08" }), false, "Helga stays at home with the cat")
  eq(FH.week.is_away(env, { owner_id = mira, date = "2027-01-08" }), true, "Mira does not")
  env.away_rows = nil
  eq(week("2027-01-04"):find("was deleted", 1, true), nil, "while it is there, nothing is offered")
  lib.group[trip] = nil
  local html = week("2027-01-04")
  truthy(html:find("<strong>Lake Holiday</strong> was deleted. What was skipped for it is still off.", 1, true), "it is said above its weeks")
  truthy(html:find("Put back Litter box on Wed 6 Jan and 11 more</button>", 1, true), "with one button: " .. html)
  eq(week("2027-01-18"), "", "and not above others")
  local today_env = {}
  for k, v in pairs(env) do today_env[k] = v end
  today_env.can_write = true
  truthy(FH.away.gone_html(today_env):find("was deleted. What was skipped", 1, true), "and on Today, whatever week it is about")
  eq(week("2027-01-04", { principal = { scopeGroupId = 7 } }), "", "nor for somebody who sees only a part")
  r = post({ op = "away_gone", id = trip })
  eq(r.message, "Litter box on Wed 6 Jan and 11 more are back.", "one tap")
  eq(tostring(lib.group[climbing].meta.skips) .. tostring(lib.note[litter].meta.skips), "nilnil", "all of it is back")
  local n = 0
  for _, row in pairs(lib.note) do if row.name == "Litter box" then n = n + 1 end end
  eq(n .. week("2027-01-04"), "1", "Helga's week is gone, and so is the question")
  post(r.undo)
  truthy(week("2027-01-04"):find("Put back Litter box", 1, true), "undone, it is asked again")

  -- One turn is given away: whoever had it can have the next one instead.
  reset()
  mira, jonas = add("group", "person", "Mira Example", { role = "parent" }), add("group", "person", "Jonas Example", { role = "partner" })
  local vacuum = add("note", "todo", "Vacuum", { status = "open", due = TODAY, repeats = "weekly", with = "in turns with Jonas" }, mira)
  local next_one = FH.dates.add(TODAY, 7)
  r = post({ op = "move", rule = "todo_due", id = vacuum, only = TODAY, person_id = tostring(jonas) })
  eq(r.offer and r.offer.label, "Mira takes " .. FH.dates.short(next_one, TODAY) .. " instead", "the swap is offered")
  r = post(r.offer.op)
  truthy(r.message:find("Mira", 1, true), "in one tap: " .. r.message)
  eq(r.offer, nil, "and not back and forth")

  -- He ticks off what was hers: she can have his next one.
  lib.note[vacuum].meta = { status = "open", due = TODAY, repeats = "weekly", with = "in turns with Jonas" }
  lib.note[vacuum].ownerId = mira
  r = post({ op = "done", rule = "todo_due", id = vacuum, due = TODAY }, { userId = 9, username = "jonas" })
  eq(r.offer and r.offer.label, "Mira takes " .. FH.dates.short(next_one, TODAY) .. " instead", "the swap is offered there, too")
  r = post(r.offer.op)
  truthy(r.message:find("Mira", 1, true), "and done: " .. r.message)

  -- What is over ends without this one, and the past ones stay.
  local club = add("group", "event", "Chess club", { date = FH.dates.add(TODAY, -14), time = "15:00", repeats = "weekly" }, mira)
  r = post({ op = "stop_series", rule = "event_date", id = club, date = TODAY })
  eq(r.message .. " " .. tostring(lib.group[club].meta.repeats_until), "Chess club: the last one was " .. FH.dates.short(FH.dates.add(TODAY, -7), TODAY) .. ". " .. FH.dates.add(TODAY, -7), "stopped before today's")
  post(r.undo)
  eq(lib.group[club].meta.repeats_until, nil, "and back")
  -- The rent of January, paid in February, leaves that of February where it is.
  local rent = add("note", "todo", "Pay the rent", { status = "open", due = "2027-01-01", repeats = "monthly" }, mira)
  r = post({ op = "move", rule = "todo_due", id = rent, date = "2027-02-03" })
  eq(r.message .. " " .. lib.note[rent].meta.due, "Pay the rent: this time on Wed 3 Feb, instead of Fri 1 Jan. 2027-02-01", "both are there")
  post(r.undo)
  eq(lib.note[rent].meta.due, "2027-01-01", "undone")
  post({ op = "move", rule = "todo_due", id = rent, date = "2027-01-05" })
  eq(lib.note[rent].meta.due, "2027-01-05", "before the next one it is only moved")
  lib.note[rent] = nil

  -- A lesson that had another hour was one as well, and stays.
  local d = function(days) return FH.dates.add(TODAY, days) end
  lib.breaks = true
  club = add("group", "event", "Pottery", { date = d(7), time = "15:00", repeats = "weekly", skips = d(14) }, mira)
  local moved = add("group", "event", "Pottery", { date = d(15), time = "18:00", round_of = club, round = d(14) }, mira)
  r = post({ op = "stop_series", rule = "event_date", id = club, date = d(21) })
  eq(r.message, "Pottery: the last one is " .. FH.dates.short(d(15), TODAY) .. ".", "the moved one is the last")
  eq(tostring(lib.group[moved] ~= nil) .. " " .. lib.group[club].meta.repeats_until, "true " .. d(14), "and still there")
  post(r.undo)
  lib.group[club].meta.date, lib.group[club].meta.skips = d(14), d(14)
  r = post({ op = "stop_series", rule = "event_date", id = club, date = d(21) })
  eq(r.message, "Pottery: the last one is " .. FH.dates.short(d(15), TODAY) .. ".", "also where it was the very first")
  lib.breaks = nil
  lib.group[moved] = nil
  lib.note[vacuum].meta = { status = "open", due = TODAY, repeats = "weekly", done_on = FH.dates.add(TODAY, -7) }
  r = post({ op = "stop_series", rule = "todo_due", id = vacuum, date = TODAY })
  eq(r.message .. " " .. lib.note[vacuum].meta.status, "Vacuum: the last one was " .. FH.dates.short(FH.dates.add(TODAY, -7), TODAY) .. ". done", "a chore as well")
  post(r.undo)
  eq(lib.note[vacuum].meta.status, "open", "undone, it is open again")
end

-- What a panel of a repeating job offers, and what it does -----------------------------------------
do
  local mira, jonas, lena, theo, env, job
  local function setup()
    reset()
    lib.breaks = true
    mira, jonas = add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" }), add("group", "person", "Jonas Example", { role = "partner" })
    lena, theo = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
    env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  end
  local function item(more)
    local out = { rule = "todo_due", carrier = "todo", id = job, title = "Job", date = "2027-01-07", due = "2027-01-07", days = 16, url = "/x", key = "todo:" .. job, repeats = "weekly", owner_id = mira }
    for k, v in pairs(more or {}) do out[k] = v end
    if out.due == "" then out.due = nil end
    return out
  end
  local function plain_text(html) return (html:gsub("<[^>]+>", "|"):gsub("|+", "|")) end

  -- The days around the round, never before today, and none of another week without its date.
  setup()
  job = add("note", "todo", "Job", { status = "open", due = "2027-01-07", repeats = "weekly" }, mira)
  local html = plain_text(FH.hub.move_form(item(), "x", env))
  truthy(html:find("|Skip it this time|Pause until …|.-|This time, move it to:|Tue 5|Wed 6|Fri 8|Sat 9|Sun 10|Mon 11|") == 1, "to skip it comes first, and then the days as they come")
  html = plain_text(FH.hub.move_form(item({ date = "2026-12-23", due = "2026-12-23" }), "x", env))
  truthy(html:find("|This time, move it to:|Today|Thu 24|Fri 25|Sat 26|Sun 27|", 1, true), "the bins of tomorrow: not yesterday")
  html = plain_text(FH.hub.move_form(item({ date = TODAY, due = "2026-12-18", late = 4 }), "x", env))
  truthy(html:find("|This time, move it to:|Today|Tomorrow|Thu 24|Fri 25|", 1, true), "a late one from today on")
  html = plain_text(FH.hub.move_form(item({ repeats = "" }), "x", env))
  truthy(html:find("|Today|Tomorrow|Saturday|Next Monday|", 1, true), "what comes once has the days it had")

  -- Turns that are there already stand there as they are.
  html = FH.hub.turns_html(item({ with = "in turns with Theo, Jonas" }), env, "x")
  local function chosen(name) return html:match('name="' .. name .. '".-</select>'):match('" selected>([^<]*)<') end
  eq(chosen("person_id") .. " " .. chosen("with") .. " " .. chosen("third"), "Mira Theo Jonas", "in their order, a small child as well")
  truthy(html:find(">Change the turns</button>", 1, true), "and are changed")
  html = FH.hub.turns_html(item({ owner_id = lena, usually = "Mira Example", with = "in turns with Jonas" }), env, "x")
  eq(chosen("person_id") .. " " .. chosen("with") .. " " .. chosen("third"), "Mira Jonas the first again", "whoever has it this once does not take turns")
  html = FH.hub.turns_html(item({ with = "in turns with Theo, Jonas, Lena" }), env, "x")
  eq(chosen("third") .. " " .. chosen("fourth"), "Jonas Lena", "four of them stay four")
  html = FH.hub.turns_html(item(), env, "x")
  eq(chosen("person_id") .. " " .. chosen("with") .. (html:find(">Take turns<", 1, true) and " new" or ""), "Mira Jonas new", "nobody takes turns yet")
  eq(select(2, html:match('name="with".-</select>'):gsub("<option", "")), 4, "everybody at home can")
  post({ op = "move", rule = "todo_due", id = job, span = "every", first_on = "2027-01-07", person_id = tostring(mira), with = "in turns with Theo", third = "Jonas, Lena" })
  eq(lib.note[job].meta.with, "in turns with Theo, Jonas, Lena", "and saved")
  local answer = post({ op = "move", rule = "todo_due", id = job, span = "every", first_on = "2027-01-07", person_id = tostring(mira), with = "in turns with Lena", third = "Jonas, Lena" })
  eq(answer.error, "Lena is chosen twice. Choose somebody else.", "nobody twice")

  -- A later round of a job in turns is whose turn it is, also on another day.
  local r = post({ op = "move", rule = "todo_due", id = job, only = "2027-01-14", date = "2027-01-15" })
  eq(lib.note[r.undo.ops[1].id].ownerId, theo, "Theo's round moves with Theo")
  post(r.undo)
  r = post({ op = "move", rule = "todo_due", id = job, only = "2027-01-14", span = "once", person_id = tostring(mira) })
  eq(r.message, "Job: this time on Thu 14 Jan, Mira.", "and can be given to whoever has the round before it")

  -- What comes every day: the day first.
  setup()
  job = add("note", "todo", "Litter box", { status = "open", due = TODAY, repeats = "daily" })
  html = FH.hub.move_form(item({ repeats = "daily", date = TODAY, due = TODAY, owner_id = false }), "x", env)
  truthy(html:find(">Skip today</button>", 1, true) and not html:find(">Tomorrow</button>", 1, true), "one day: skipped, and not moved to where there is one already")
  local ahead = { { date = TODAY }, { date = "2026-12-23" }, { date = "2026-12-24" } }
  html = FH.hub.move_form(item({ repeats = "daily", date = TODAY, due = TODAY, days_ahead = ahead }), "x", env)
  truthy(html:find('<input type="radio" name="date" value="' .. TODAY .. '" data-fh-name="Tue 22 Dec" checked> Today</label>', 1, true) and html:find('value="2026-12-24" data-fh-name="Thu 24 Dec"> Thu 24</label>', 1, true), "the days still ahead, the first chosen")
  truthy(html:find('name="to" value="skip" aria-label="Skip it: Job">Skip it</button>', 1, true) and html:find('name="to" value="' .. jonas .. '" aria-label="Jonas: Job, this one">Jonas</button>', 1, true) and not html:find(">Skip Tue", 1, true), "and what happens on it")
  r = post({ op = "one_day", rule = "todo_due", id = job, date = "2026-12-24", to = "skip" })
  eq(r.message .. lib.note[job].meta.called_off .. lib.note[job].meta.due, "Litter box: not on Thu 24 Dec.2026-12-24" .. TODAY, "skipped on Thursday")
  r = post({ op = "one_day", rule = "todo_due", id = job, date = "2026-12-25", to = tostring(jonas) })
  eq(r.message, "Litter box: this time on Fri 25 Dec, Jonas.", "and Jonas has Friday")
  post(r.undo)
  -- Late: today is the round that waits.
  lib.note[job].meta.due, lib.note[job].meta.skips, lib.note[job].meta.called_off = "2026-12-20", nil, nil
  r = post({ op = "one_day", rule = "todo_due", id = job, date = TODAY, to = "skip" })
  eq(r.message .. lib.note[job].meta.due, "Litter box: skipped. Next time Wed 23 Dec.2026-12-23", "today's goes with what was missed")
  post(r.undo)
  r = post({ op = "one_day", rule = "todo_due", id = job, date = TODAY, to = tostring(jonas) })
  eq(r.message .. lib.note[job].ownerId, "Litter box: given to Jonas this time." .. jonas, "or Jonas does it")
  post(r.undo)

  -- "From now on" is for a round that was moved as well, not for one that somebody was given.
  setup()
  job = add("note", "todo", "Vacuum", { status = "open", due = "2026-12-26", repeats = "weekly" }, mira)
  local sat = post({ op = "move", rule = "todo_due", id = job, only = "2027-01-02", date = "2027-01-03" }).undo.ops[1].id
  local given = post({ op = "move", rule = "todo_due", id = job, only = "2027-01-09", person_id = tostring(lena), span = "once" }).undo.ops[1].id
  r = post({ op = "move", rule = "todo_due", id = job, only = "2026-12-26", span = "every", person_id = tostring(jonas) })
  eq(r.message, "Vacuum: given to Jonas, from now on. Also on Sun 3 Jan, which was moved. Sat 9 Jan stays as it is.", "it is said")
  eq(lib.note[sat].ownerId .. " " .. lib.note[given].ownerId .. " " .. lib.note[job].ownerId, jonas .. " " .. lena .. " " .. jonas, "Lena keeps hers")
  post(r.undo)
  eq(lib.note[sat].ownerId .. " " .. lib.note[job].ownerId, mira .. " " .. mira, "undone")
  post({ op = "move", rule = "todo_due", id = job, span = "every", first_on = "2026-12-26", person_id = tostring(mira), with = "in turns with Jonas" })
  eq(lib.note[sat].ownerId .. tostring(lib.note[sat].meta.with), jonas .. "nil", "with turns it is whose turn it is")
  local climb = add("group", "event", "Climbing", { date = "2026-12-30", time = "17:00", repeats = "weekly" }, theo)
  local thu = post({ op = "move", rule = "event_date", id = climb, only = "2027-01-06", date = "2027-01-07" }).undo.ops[1].id
  r = post({ op = "move", rule = "event_date", id = climb, only = "2026-12-30", span = "every", with = "Jonas" })
  eq(lib.group[thu].meta.with .. r.message:match("Also.*"), "JonasAlso on Thu 7 Jan, which was moved.", "who goes along as well")
  post(r.undo)
  eq(tostring(lib.group[thu].meta.with), "nil", "undone")

  -- Bin day: Jonas, just this week.
  setup()
  local home = add("group", "residence", "Our Flat", { trash_days = { "wednesday" } })
  html = FH.hub.whose_html({ rule = "bin_day", carrier = "residence", id = home, title = "Bins out: Our Flat", date = "2026-12-23", days = 1 }, env, "x")
  truthy(html:find("<p>Only this time:</p>", 1, true), "both rows, as an event has them")
  local tap = html:match('data%-fh%-do="([^"]*)" aria%-label="Jonas: Bins out: Our Flat, this time"') or "{}"
  r = post(mah.json.decode((tap:gsub("&quot;", '"'))))
  local bins
  for _, row in pairs(lib.note) do bins = row end
  eq(r.message .. bins.ownerId .. bins.meta.usually, "Bins out: Our Flat: given to Jonas this time." .. jonas .. "Everyone", "two taps")

  -- Hardly anything comes on every fifth Friday.
  eq(FH.hub.repeat_options("weekly", "2027-01-29"):find('value="month_weekday" hidden disabled>', 1, true) ~= nil, true, "the fifth Friday is not offered")
  eq(FH.hub.repeat_options("month_weekday", "2027-01-29"):find('value="month_weekday" selected>Every month on the fifth Friday<', 1, true) ~= nil, true, "but stays where it is so")
end

-- Who takes Theo, in turns ---------------------------------------------------------------------------
do
  reset()
  lib.breaks = true
  add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" })
  local jonas = add("group", "person", "Jonas Example", { role = "partner" })
  add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  add("group", "person", "Helga Example", { role = "grandparent" })
  local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  local swim = add("group", "event", "Swimming", { date = "2026-12-02", time = "16:00", repeats = "weekly" }, theo)
  local function items(to)
    local rows, persons = {}, {}
    for _, row in pairs(lib.group) do if row.categoryId == tax.groups.event then rows[#rows + 1] = row end end
    for _, p in ipairs(env.people) do persons[#persons + 1] = lib.group[p.id] end
    return FH.hub.agenda(TODAY, { events = { items = rows }, persons = { items = persons } }, TODAY, to or "2027-02-01")
  end
  local function who()
    local out = {}
    for i, one in ipairs(items()) do out[i] = one.date:sub(6) .. " " .. tostring(one.with) end
    return table.concat(out, ", ")
  end
  local function first() return items()[1] end

  -- It is asked where a small child goes alone.
  local html = FH.hub.item_html(first(), env, "week")
  local ask = html:match("<p>In turns:</p>(.-</form>)")
  truthy(html:find("who takes Theo?", 1, true) and ask, "the popup of the row offers turns")
  eq(ask:match('name="takes">(.-</select>)'):gsub("<[^>]+>", "|"):gsub("|+", "|"), "|Helga|Jonas|Mira|", "the grown-ups, and not the child itself")
  local args = mah.json.decode((ask:match('data%-fh%-args="([^"]*)"'):gsub("&quot;", '"')))
  args.op, args.takes, args.with, args.third = "move", "Mira", "in turns with Jonas", ""
  local r = post(args)
  eq(r.message, "Swimming: from now on Mira in turns with Jonas. Mira has Wed 23 Dec.", "said")
  eq(who(), "12-23 Mira, 12-30 Jonas, 01-06 Mira, 01-13 Jonas, 01-20 Mira, 01-27 Jonas", "one round each")
  eq(lib.group[swim].ownerId, theo, "it is still Theo's")
  eq(#r.undo.ops, 2, "the rounds before today are kept as they were")
  html = FH.hub.item_html(first(), env, "week")
  truthy(html:find("with Mira, in turns with Jonas", 1, true) and not html:find("who takes Theo?", 1, true), "the row says whose turn it is")
  local rows, jonas_has = FH.hub.spread(items("2027-01-02"), env.people), {}
  for _, at in ipairs(rows) do if at.id == jonas then jonas_has[#jonas_has + 1] = at.item.date end end
  eq(table.concat(jonas_has, " "), "2026-12-30", "Jonas has it among his own on his day only")

  -- Skipped: the others keep theirs, as with chores.
  local back = post({ op = "skip", rule = "event_date", id = swim, date = "2026-12-30" }).undo
  eq(who(), "12-23 Mira, 01-06 Mira, 01-13 Jonas, 01-20 Mira, 01-27 Jonas", "a skipped round was Jonas's all the same")
  post(back)
  -- One round by somebody else, on another day, and back.
  html = FH.hub.item_html(first(), env, "week")
  truthy(html:find('aria-label="Jonas: Swimming, this time"', 1, true) and html:find('aria-label="Helga: Swimming, this time"', 1, true) and not html:find('aria-label="Mira: Swimming, this time"', 1, true), "Give this one to")
  local given = post({ op = "move", rule = "event_date", id = swim, with = "Helga", only = "2026-12-30", span = "once" })
  eq(given.message, "Swimming: this time on Wed 30 Dec 16:00, with Helga.", "given")
  local moved = post({ op = "move", rule = "event_date", id = swim, date = "2027-01-07", only = "2027-01-06" })
  eq(who(), "12-23 Mira, 12-30 Helga, 01-07 Mira, 01-13 Jonas, 01-20 Mira, 01-27 Jonas", "only this one changes, and a moved one is still Mira's")
  eq(select(2, post({ op = "move", rule = "event_date", id = swim, with = "Jonas", only = "2027-01-13", span = "once" })), 400, "it is his already")
  -- Another order from a later round on: what comes before stays, and what was given away too.
  r = post({ op = "move", rule = "event_date", id = swim, only = "2027-01-13", span = "every", takes = "Mira", with = "in turns with Jonas", third = "Helga" })
  eq(r.message, "Swimming: from now on Mira in turns with Jonas and Helga. Mira has Wed 13 Jan.", "three of them")
  eq(who(), "12-23 Mira, 12-30 Helga, 01-07 Mira, 01-13 Mira, 01-20 Jonas, 01-27 Helga", "from then on")
  html = FH.hub.item_html(items()[5], env, "week")
  local function chosen(name) return html:match('name="' .. name .. '".-</select>'):match('" selected>([^<]*)<') end
  eq(html:match("<summary>(Change the turns)</summary>") .. ": " .. chosen("takes") .. " " .. chosen("with") .. " " .. chosen("third"), "Change the turns: Jonas Helga Mira", "prefilled from the round she looks at")
  post(r.undo)
  eq(who(), "12-23 Mira, 12-30 Helga, 01-07 Mira, 01-13 Jonas, 01-20 Mira, 01-27 Jonas", "undone")
  -- The same two the other way round.
  r = post({ op = "move", rule = "event_date", id = swim, only = "2026-12-23", span = "every", takes = "Jonas", with = "in turns with Mira", third = "" })
  eq(who(), "12-23 Jonas, 12-30 Helga, 01-07 Jonas, 01-13 Mira, 01-20 Jonas, 01-27 Mira", "Jonas begins, also on the moved day")
  truthy(r.message:find("Also on Thu 7 Jan, which was moved. Wed 30 Dec stays as it is.", 1, true), "and it is said")
  post(r.undo)
  -- Another time from a later round on: nobody's turn changes.
  r = post({ op = "move", rule = "event_date", id = swim, only = "2027-01-13", span = "every", time = "17:00" })
  eq(who(), "12-23 Mira, 12-30 Helga, 01-07 Mira, 01-13 Jonas, 01-20 Mira, 01-27 Jonas", "a new time leaves the turns alone")
  post(r.undo)
  -- One of them from now on: no turns any more.
  r = post({ op = "move", rule = "event_date", id = swim, only = "2027-01-13", span = "every", with = "Mira" })
  eq(who(), "12-23 Mira, 12-30 Helga, 01-07 Mira, 01-13 Mira, 01-20 Mira, 01-27 Mira", "Mira always")
  post(r.undo)
  post(moved.undo)
  post(given.undo)
  eq(select(2, post({ op = "turn_into", carrier = "event", id = swim })), 400, "a to-do counts its turns another way")
  eq(select(2, post({ op = "move", rule = "event_date", id = swim, only = "2026-12-23", span = "every", takes = "Jonas", with = "in turns with Jonas" })), 400, "not with himself")

  -- Whose turn it is, years later.
  for freq, want in pairs({ weekly = "2036-12-24", weekdays = "2036-12-24", daily = "2036-12-24", biweekly = "2036-12-31", monthly = "2036-12-23", month_weekday = "2036-12-23" }) do
    local meta = { date = "2026-12-23", repeats = freq, with = "in turns with Mira, Jonas" }
    local n, at = 0, "2026-12-23"
    while at < want do n, at = n + 1, FH.dates.next_round("2026-12-23", freq, FH.dates.add(at, 1)) end
    eq(FH.rules.rounds_since(meta, at), n, freq .. " is counted, not cut off")
  end
end

-- Done late: the usual day that is close by then is left out ----------------------------------
do
  reset()
  local kettle = add("note", "todo", "Descale the kettle", { status = "open", due = "2026-12-09", repeats = "biweekly" })
  local r = post({ op = "done", rule = "todo_due", id = kettle, due = "2026-12-09" })
  eq(r.message, "Done: Descale the kettle. Next time Wed 23 Dec.", "the next one stays")
  -- Written in February, the last day of the month is the 28th, and then the 31st.
  local real = mah.util.today
  mah.util.today = function() return "2027-02-02" end
  local minder = post({ op = "capture", text = "pay childminder every last day of the month" }).undo.id
  eq(lib.note[minder].meta.due .. " " .. tostring(lib.note[minder].meta.repeat_from), "2027-02-28 2027-01-31", "saved with its count")
  mah.util.today = function() return "2027-02-28" end
  post({ op = "done", rule = "todo_due", id = minder, due = "2027-02-28" })
  eq(lib.note[minder].meta.due, "2027-03-31", "the next one is the 31st")
  mah.util.today = real
  lib.note[minder] = nil
  -- By its own rhythm: a week that is skipped later does not make a weekly chore one of every two weeks.
  local polish = add("note", "todo", "Polish the table", { status = "open", due = "2026-12-18", repeats = "weekly", skips = "2027-01-01" })
  eq(post({ op = "done", rule = "todo_due", id = polish, due = "2026-12-18" }).message, "Done: Polish the table. Next time Fri 25 Dec.", "the next one stays")
  lib.note[polish] = nil
  eq(r.offer.choices[1].label .. " / " .. r.offer.choices[2].label, "Leave out Wed 23 Dec / Count from today (Tue 5 Jan)", "not again tomorrow, or two weeks from now, are offered")
  r = post(r.offer.choices[1].op)
  eq(r.message .. lib.note[kettle].meta.due .. " " .. lib.note[kettle].meta.called_off, "Descale the kettle: skipped. Next time Wed 6 Jan.2027-01-06 2026-12-23", "left out like any other that is skipped")
  local rent = add("note", "todo", "Water filter", { status = "open", due = "2026-11-24", repeats = "monthly" })
  post({ op = "done", rule = "todo_due", id = rent, due = "2026-11-24" })
  eq(lib.note[rent].meta.due, "2026-12-24", "the day after tomorrow")
  local weekly = add("note", "todo", "Bins", { status = "open", due = "2026-12-16", repeats = "weekly" })
  r = post({ op = "done", rule = "todo_due", id = weekly, due = "2026-12-16" })
  eq(lib.note[weekly].meta.due .. tostring(r.offer), "2026-12-23nil", "what is weekly keeps its day")
  local early = add("note", "todo", "Bedding", { status = "open", due = "2026-12-22", repeats = "biweekly" })
  post({ op = "done", rule = "todo_due", id = early, due = "2026-12-22" })
  eq(lib.note[early].meta.due, "2027-01-05", "and what is in time as well")
  local once = add("group", "event", "Climbing", { date = "2026-12-26", usual = "Wed 17:00" })
  eq(post({ op = "delete", carrier = "event", id = once, once = true }).message, "Climbing: not on Sat 26 Dec.", "one time that was moved is skipped, not the series")
end

-- One question at a time, answered with one tap (src/37-asks.lua) ----------------------------------
do
  reset()
  local function parse(text, more)
    local query, body = { text = text }, nil
    for k, v in pairs(more or {}) do query[k] = v end
    A.parse({ query = query, status = function() end, json = function(b) body = b end })
    return body
  end
  add("group", "person", "Mira Example", { role = "parent" })
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2013-05-05" })
  local helga = add("group", "person", "Helga Example", { role = "grandparent", called = "Nana" })
  local climbing = add("group", "event", "Climbing", { date = "2026-12-02", time = "17:00", repeats = "weekly" }, lena)
  -- What is committed when an op starts is what its queries see.
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op)
  end
  lib.calendar = lib.group

  -- Who is Mum?
  local ask = parse("Mum eye clinic Monday 10:15").ask
  eq(ask.text .. " " .. ask.choices[1].label, "Who is “Mum”? Helga", "asked in place, those outside the home first")
  eq(#ask.choices, 2, "and no child")
  eq(parse("ring Mum back").ask, nil, "not where it changes nothing")
  local r = send({ op = "capture", text = "Mum eye clinic Monday 10:15" })
  truthy(r.message:find("Who is “Mum”?", 1, true), "the message asks it, too")
  local event = r.undo.id
  local named = send(r.offer.choices[1].op)
  eq(named.message, "The hub knows now that Mum is Helga.", "one tap")
  eq(lib.group[event].ownerId, helga, "the entry is hers")
  eq(lib.group[helga].meta.called, "Nana, Mum", "a name that was there is kept")
  eq(tonumber(parse("Mum eye clinic Monday 10:15").person_id), helga, "and known from then on")
  send(named.undo)
  eq(tostring(lib.group[event].ownerId) .. lib.group[helga].meta.called, "nilNana", "undone together")
  r = send(ask.choices[1].op)
  lib.group[helga].meta.called = "Granny"
  send(r.undo)
  eq(lib.group[helga].meta.called, "Granny", "an undo leaves what somebody wrote since")

  -- No climbing on Wednesday.
  eq(parse("lenas climbing cancelled Wednesday").says, "Skip Climbing, Wed 23 Dec 17:00, only this time", "without the apostrophe")
  r = send({ op = "capture", text = "climbing cancelled Wednesday" })
  local off = parse("lenas climbing cancelled Wednesday").ask
  eq(off.text .. " " .. off.choices[1].label, "Climbing is off on Wed 23 Dec already. Don't add it again", "typed by the other one as well")
  eq(parse("climbing this week cancelled").hint, "Climbing is off on Wed 23 Dec already.", "with its week")
  eq(parse("polo this week cancelled").hint, "Nothing called that was found on the calendar.", "and what there is none of")
  ask = parse("feed the cat every day at 7").ask
  eq(ask and ask.text .. " " .. ask.choices[1].label, "07:00 or 19:00? Make it 19:00", "every day at seven may be either")
  eq(send(off.choices[1].op).message, "“Climbing” stays as it is. Nothing was added.", "and nothing is")
  send(r.undo)
  eq(parse("Lena climbing cancelled Wednesday").says, "Skip Climbing, Wed 23 Dec 17:00, only this time", "what is on that day")
  for _, text in ipairs({ "no climbing Wednesday", "skip climbing Wednesday", "climbing is off Wednesday", "Lena not climbing Wednesday" }) do
    eq(parse(text).says, "Skip Climbing, Wed 23 Dec 17:00, only this time", text)
  end
  eq(parse("climbing off Wednesday").ask.choices[1].label, "Skip Climbing on Wed 23 Dec", "it may be a job, too")
  eq(parse("no climbing until 11 January").says, "Pause Climbing until Mon 11 Jan: Wed 23 Dec, Wed 30 Dec and Wed 6 Jan", "every time before that day")
  eq(parse("no climbing Thursday").ask.choices[1].label, "Skip it on Wed 23 Dec", "nothing is there on Thursday: which one, then?")
  eq(parse("no judo Wednesday").ask, nil, "and nothing else is meant")
  r = send({ op = "capture", text = "climbing off Wednesday" })
  local todo = r.undo.id
  r = send(r.offer.op)
  eq(tostring(lib.group[todo]) .. lib.group[climbing].meta.skips, "nil2026-12-23", "skipped, and the new entry is gone")
  send(r.undo)
  local back = false
  for _, row in pairs(lib.group) do back = back or row.name == "climbing off" end
  eq(tostring(back) .. tostring(lib.group[climbing].meta.skips), "truenil", "undone together")

  -- A present or a job.
  eq(parse("headphones for Lena").other, "todo", "a present may be a job")
  eq(parse("wool socks for Lena").other, "gift_idea", "and the other way round")
  r = send({ op = "capture", text = "headphones for Lena" })
  eq(r.message .. " " .. r.offer.label, "Gift idea saved for Lena. Make it a to-do", "one tap from the other")
  r = send(r.offer.op)
  local made = lib.note[r.undo.ops[1].id]
  eq(made.name .. tostring(made.ownerId), "headphones for Lenanil", "a job of nobody yet")
  r = send({ op = "capture", text = "buy Lena a chalk bag" })
  eq(r.offer.label .. " " .. r.offer.choices[1].label, "Make it a gift idea Mira", "or whose job it is")
  eq(#r.offer.choices, 1, "never hers, and not everybody's")
  r = send(r.offer.op)
  made = lib.note[r.undo.ops[1].id]
  eq(made.name .. " " .. made.ownerId, "chalk bag " .. lena, "the thing alone")
  eq(made.meta.status, "idea", "an open idea")

  -- Two things in one line.
  r = send({ op = "capture", text = "Lena dentist Monday 9:00, call the plumber Tuesday" })
  eq(r.message, "Event “dentist” added for Lena, Mon 28 Dec 09:00. To-do “call the plumber” added, Tue 29 Dec. Whose job is “call the plumber”?", "both are saved, and the job is asked for")
  eq(#r.undo.ops, 2, "and undone together")
  r = send({ op = "capture", text = "tacos Friday and pizza Saturday" })
  eq(r.message, "Dinner: tacos on Fri 25 Dec, pizza on Sat 26 Dec. No recipe yet: tacos and pizza.", "two dinners of a week")
  local plans = 0
  for _, row in pairs(lib.note) do
    if row.meta.week_of == "2026-12-21" then
      plans = plans + 1
      eq(tostring(row.meta.dinners.friday) .. " " .. tostring(row.meta.dinners.saturday), "tacos pizza", "in one plan")
    end
  end
  eq(plans, 1, "of which there is one")
  eq(parse("tacos Friday and pizza Saturday").says, "Dinner: tacos · Fri 25 Dec. And dinner: pizza · Sat 26 Dec", "the preview shows both")
  ask = parse("Lena dentist, Mira haircut Wednesday 14:00").ask
  eq(ask.text .. " " .. ask.choices[1].label, "Read as two entries. No, it is one", "and may be told otherwise")
  truthy(parse("Lena dentist, Mira haircut Wednesday 14:00").says:find("And event: haircut · Wed 23 Dec 14:00 · Mira", 1, true), "each with its name")
  eq(parse("Lena dentist, Mira haircut Wednesday 14:00", { touched = "both", both = "0" }).says, "Event: dentist, Mira haircut · Wed 23 Dec 14:00 · Lena", "one, if she says so")
  ask = parse("parents evening next week").ask
  eq(ask.text .. " " .. ask.choices[1].label, "Which day next week? It is on Monday until you say. Tue 29 Dec", "no day was named")
  r = send({ op = "capture", text = "parents evening next week" })
  truthy(r.message:find("Which day next week?", 1, true) and r.offer.choices[3].label == "Thu 31 Dec", "asked after saving, too: " .. r.message)
  send(r.undo)
  r = send({ op = "capture", text = "Lena dentist, Mira haircut Wednesday 14:00" })
  eq(r.message, "Event “dentist” added for Lena, Wed 23 Dec 14:00. Event “haircut” added for Mira, Wed 23 Dec 14:00.", "after saving, too, and the first one is no clash")

  -- The week on screen.
  ask = parse("dentist Friday 15:30", { week = "2026-12-28" }).ask
  eq(ask.choices[1].label .. ask.choices[1].set.date, "Fri 1 Jan instead2027-01-01", "its Friday is one tap away")
  eq(parse("dentist 25 December 15:30", { week = "2026-12-28" }).ask, nil, "not for a date")
  eq(parse("dentist Friday 15:30", { week = "2026-12-21" }).ask, nil, "nor on the week it is in")

  -- The Add of a day.
  eq(parse("buy candles", { day = TODAY }).kind, "shopping", "what is to buy goes to the list")
  eq(parse("Lena: why is the moon following us?", { day = TODAY }).kind, "memory", "what somebody said is a memory of the day")
  eq(parse("Lena: why is the moon following us?", { day = "2026-12-25" }).kind, "todo", "but not of a day to come")

  -- In a person's cell of the week.
  local function cell(text, who) return parse(text, { day = "2026-12-30", cell = tostring(who) }).says end
  truthy(cell("museum with Helga 14:00 every month", lena):find("Lena, with Helga", 1, true), "whoever is named after with comes along")
  for line, want in pairs({ ["Helga dentist 14:00"] = "Event: dentist · Wed 30 Dec 14:00 · Lena, with Helga", ["swimming 16:00 Helga"] = "Event: swimming · Wed 30 Dec 16:00 · Lena, with Helga",
    ["Helga picks up 13:00"] = "Event: Helga picks up · Wed 30 Dec 13:00 · Lena, with Helga", ["pick up 15:00 Helga"] = "Event: pick up · Wed 30 Dec 15:00 · Lena, with Helga",
    ["Helga late shift 13:30"] = "Event: Helga late shift · Wed 30 Dec 13:30 · Helga", ["Helga away until 2 January"] = "Event: Helga away · Wed 30 Dec to Sat 2 Jan · Helga",
    ["away until Sunday"] = "Event: away · Wed 30 Dec to Sun 3 Jan · Lena", ["holiday until 3 January"] = "Event: holiday · Wed 30 Dec to Sun 3 Jan · Lena",
    ["finish the report until Friday"] = "To-do: finish the report until Friday · Wed 30 Dec · Lena", ["museum until 17:00"] = "Event: museum until 17:00 · Wed 30 Dec · Lena" }) do
    eq(cell(line, lena), want, "in the row of a child: " .. line)
  end
  for line, want in pairs({ ["Helga picks up"] = "Event: Helga picks up · Wed 30 Dec · Lena, with Helga", ["Ben's after school"] = "Event: Ben's after school · Wed 30 Dec · Lena", ["at Mia's"] = "Event: at Mia's · Wed 30 Dec · Lena",
    ["sick"] = "Event: sick · Wed 30 Dec · Lena", ["tidy room"] = "To-do: tidy room · Wed 30 Dec · Lena", ["homework"] = "To-do: homework · Wed 30 Dec · Lena" }) do
    eq(cell(line, lena), want, "where a child is: " .. line)
  end
  eq(cell("6-14", helga), "Event: work shift · Wed 30 Dec 06:00–14:00 · Helga", "hours alone are a shift")
  eq(cell("working from home", helga), "Event: working from home · Wed 30 Dec · Helga", "in her own words")
  truthy(cell("museum 14:00", lena):find("· Lena", 1, true), "and nobody named is hers")
  truthy(cell("Helga drives her to climbing 9:30", lena):find("Lena, with Helga", 1, true), "she goes, and Helga drives: " .. cell("Helga drives her to climbing 9:30", lena))
  -- One entry over a week of school runs, or each day.
  ask = parse("kita Mon-Fri 7:45").ask
  eq(ask.choices[1].label, "Every weekday", "asked")
  truthy(parse("kita Mon-Fri 7:45", { touched = "repeats", repeats = "weekdays" }).says:find("Mon 28 Dec 07:45, every weekday", 1, true) ~= nil, "each of them is a day")
  r = send(send({ op = "capture", text = "kita Mon-Fri 7:45" }).offer.op)
  made = lib.group[r.undo.ops[1].id]
  eq(made.meta.repeats .. tostring(made.meta.ends_on), "weekdaysnil", "after saving as well")

  -- The way to climbing is no clash with it.
  eq(parse("drive Lena to climbing Wednesday 16:45").hint, "", "the way there")
  truthy(parse("Lena dentist Wednesday 16:45").hint:find("At that time Lena has 17:00 Climbing", 1, true), "anything else is one")
  lib.group[helga].meta.called = nil
  r = send({ op = "capture", text = "Oma picks Lena up tomorrow" })
  truthy(r.message:find(" added for Lena, with Helga, Wed 23 Dec.", 1, true), "the message names who goes")
end

-- What is news, there already or done already ------------------------------------------------------
do
  reset()
  local mira = add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" })
  local jonas = add("group", "person", "Jonas Example", { role = "partner" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2019-05-05" })
  add("group", "person", "Helga Example", { role = "grandparent" })
  lib.ask_all = true
  local ME = { userId = 1, username = "mira" }
  local function parse(text, more)
    local query, body = { text = text }, nil
    for k, v in pairs(more or {}) do query[k] = v end
    lib.calendar = lib.group
    A.parse({ query = query, principal = ME, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  local function labels(ask)
    local out = {}
    for i, c in ipairs(ask and ask.choices or {}) do out[i] = c.label end
    return table.concat(out, " ")
  end
  local clinic = add("group", "event", "Eye clinic, drive Helga", { date = "2026-12-24", time = "10:00" }, mira)
  local dentist = add("group", "event", "Dentist", { date = "2026-12-25", time = "15:30" }, theo)
  add("group", "event", "Bedtime", { date = "2026-12-25", time = "19:30" }, jonas)

  -- Helga can't.
  local r = send({ op = "capture", text = "helga cant pick up theo wednesday" })
  eq(r.message, "Event “Helga can't pick up Theo” added for Helga, Wed 23 Dec. Who picks up Theo on Wed 23 Dec?", "news, and who does it then")
  eq(lib.group[r.undo.id].name, "Helga can't pick up Theo", "as it was meant")
  eq(labels(r.offer), "Jonas Mira", "those of the home, and not whoever cannot")
  r = send(r.offer.choices[1].op)
  local todo = lib.note[r.undo.id]
  eq(todo.name .. " " .. todo.meta.due .. " " .. todo.ownerId, "pick up Theo 2026-12-23 " .. jonas, "one tap makes it a job of that day")
  r = send({ op = "capture", text = "jonas cant do bedtime friday" })
  eq(r.message:match("Who .*$") .. " " .. labels(r.offer), "Who does bedtime on Fri 25 Dec? Mira", "what stands on his calendar")
  eq(r.offer.choices[1].op.time, "19:30", "at its time")
  eq(send({ op = "capture", text = "jonas cant do football friday" }).message:find("Who does", 1, true), nil, "nothing is there")
  eq(parse("theo cant eat nuts").kind, "note", "how somebody is stays a fact")

  -- Is it there already?
  local seen = parse("take helga to eye clinic thursday at 10")
  eq(seen.ask.text .. " " .. labels(seen.ask), "Is this “Eye clinic, drive Helga”, Thu 24 Dec 10:00? Don't add it again", "asked before")
  eq(seen.hint:find("At that time", 1, true), nil, "and it is no clash as well")
  eq(send(seen.ask.choices[1].op).message, "“Eye clinic, drive Helga” stays as it is. Nothing was added.", "nothing is added")
  r = send({ op = "capture", text = "take helga to eye clinic thursday at 10" })
  truthy(r.message:find("Is this “Eye clinic, drive Helga”, Thu 24 Dec 10:00?", 1, true), "and after: " .. r.message)
  local new = r.offer.op.id
  eq(r.offer.label .. " " .. tostring(lib.group[new] ~= nil), "Remove the new one true", "the new one can go")
  send(r.offer.op)
  eq(tostring(lib.group[new]) .. " " .. lib.group[clinic].name, "nil Eye clinic, drive Helga", "and the old one stays")
  for _, text in ipairs({ "yoga thursday at 10", "take helga to the hairdresser thursday at 10", "eye clinic wednesday at 10", "mira dentist friday 15:30" }) do
    eq((parse(text).ask or {}).text, nil, "another one: " .. text)
  end
  eq(parse("theo to the dentist friday 15:30").ask.text, "Is this “Dentist”, Fri 25 Dec 15:30?", "one telling word is enough")

  -- At another time of that day: it may be the same one.
  for text, label in pairs({ ["eye clinic thursday at 11"] = "Move Eye clinic, drive Helga 10:00 → 11:00", ["dentist friday 16:00"] = "Move Dentist 15:30 → 16:00", ["theo dentist friday 16:00"] = "Move Dentist 15:30 → 16:00" }) do
    seen = parse(text)
    eq(seen.ask.text .. " " .. labels(seen.ask), "It is on the calendar. " .. label, "moves instead: " .. text)
  end
  eq(labels(parse("dentist 16:00", { day = "2026-12-25" }).ask), "Move Dentist 15:30 → 16:00", "so does the Add of a day")
  eq(parse("drive helga friday 11:00").ask, nil, "not what only names a part of it")
  r = send({ op = "capture", text = "theo dentist friday 16:00" })
  truthy(r.message:find("It is there at 15:30 too.", 1, true), "said after saving: " .. r.message)
  r = send(r.offer.op)
  eq(lib.group[dentist].meta.time, "16:00", "and the one that was there moves")
  send(r.undo)
  eq(lib.group[dentist].meta.time, "15:30", "undone")
  for id, row in pairs(lib.group) do if row.name == "dentist" then lib.group[id] = nil end end
  eq(parse("eye clinic is at 11 now").says, "Move Eye clinic, drive Helga: Thu 24 Dec 10:00 → Thu 24 Dec 11:00", "is now")
  for _, text in ipairs({ "dentist called, move theo's appointment to monday 9am", "theo's appointment moved to monday 9am", "The dentist rang: Theo's appointment is now Monday 9:00" }) do
    eq(parse(text).says, "Move Dentist: Fri 25 Dec 15:30 → Mon 28 Dec 09:00", "his appointment: " .. text)
  end
  eq(parse("jonas's appointment moved to monday 9am").kind, "event", "he has none")

  -- Under the "Add" of a day, what happened is a memory, unless that day is to come.
  for day, kind in pairs({ ["2026-12-22"] = "memory", ["2026-12-20"] = "memory", ["2026-12-24"] = "todo" }) do
    eq(parse("Theo fell off his bike", { day = day }).kind, kind, "what happened on " .. day)
  end
  eq(parse("call the plumber", { day = "2026-12-22" }).kind, "todo", "and a job is a job")
  -- Lena is eleven and takes the bus, but nobody collects herself.
  add("group", "person", "Nora Example", { role = "child", birthday = "2015-05-02" })
  local lift = send({ op = "capture", text = "collect Nora from school friday 1pm" })
  eq(lift.message:find("Who goes along?", 1, true) ~= nil, true, "a lift: " .. lift.message)
  send(lift.undo)
  lift = send({ op = "capture", text = "Nora guitar friday 1pm" })
  eq(lift.message:find("Who goes along?", 1, true), nil, "and no lift")
  send(lift.undo)
  -- Who goes along.
  seen = parse("jonas takes theo to the dentist")
  eq(labels(seen.ask), "Jonas goes along to Dentist, Fri 25 Dec 15:30", "Jonas goes along")
  r = send({ op = "capture", text = "jonas takes theo to the dentist" })
  local job = r.undo.id
  r = send(r.offer.op)
  eq(tostring(lib.group[dentist].meta.with) .. tostring(lib.note[job]), "Jonasnil", "and there is no job as well")
  eq(parse("jonas takes theo to the dentist").ask, nil, "once is enough")
  send(r.undo)
  eq(lib.group[dentist].meta.with, nil, "undone")
  eq(parse("jonas takes theo to the zoo").ask, nil, "nothing is there")

  -- Called off in other words.
  for text, label in pairs({ ["cancel the dentist"] = "Delete Dentist on Fri 25 Dec", ["theo is not going to the dentist"] = "Delete Dentist on Fri 25 Dec", ["theo isn't going to the dentist friday"] = "Delete Dentist on Fri 25 Dec" }) do
    eq(labels(parse(text).ask), label, "offered: " .. text)
  end
  eq(parse("cancel netflix").ask, nil, "what is no entry is a job")
  local judo = add("group", "event", "Judo", { date = "2026-12-23", time = "17:00", repeats = "weekly" }, theo)
  eq(labels(parse("cancel judo tomorrow").ask), "Skip Judo on Wed 23 Dec", "one round of it")
  eq(parse("no judo next week").says, "Skip Judo, Wed 30 Dec 17:00, only this time", "the one of that week")
  seen = parse("judo wednesday 18:00")
  eq(seen.says .. "|" .. labels(seen.ask), "Move Judo: Wed 23 Dec 17:00 → Wed 23 Dec 18:00, only this time|From now on Make a new entry", "one round moves")
  eq(parse("judo stops at the end of March").says, "Stop Judo after Wed 31 Mar", "its end, as its own word")
  -- For one time, in other words.
  eq(parse("change judo to friday").says, "Move Judo to Fri 25 Dec 17:00, only this time, instead of Wed 23 Dec 17:00", "changed is moved")
  eq(parse("judo on friday this week").says, "Move Judo to Fri 25 Dec 17:00, only this time, instead of Wed 23 Dec 17:00", "on Friday this week")
  eq(parse("judo on friday next week").says, "Move Judo to Fri 1 Jan 17:00, only this time, instead of Wed 30 Dec 17:00", "and of the next one")
  eq(parse("chess on friday this week").title, "chess", "what is not there is new, without the words about the week")
  eq(parse("change the light bulb").kind, "todo", "a job")
  seen = parse("judo is now at 18:00")
  eq(seen.says .. "|" .. labels(seen.ask), "Move Judo: Wed 23 Dec 17:00 → Wed 23 Dec 18:00, from then on|Only Wed 23 Dec Make a new entry", "now is from now on, or once")
  seen = parse("no judo 23 dec and 6 jan")
  eq(seen.says, "Skip Judo on Wed 23 Dec and Wed 6 Jan", "two of them")
  local two = send({ op = "capture", text = "no judo 23 dec and 6 jan" })
  eq(two.message .. " " .. lib.group[judo].meta.skips, "Judo: not on Wed 23 Dec and Wed 6 Jan. 2026-12-23, 2027-01-06", "both are left out")
  send(two.undo)
  eq(lib.group[judo].meta.skips, nil, "and come back")
  eq(parse("no judo 24 dec and 6 jan").says, "Judo is there already, next on Wed 23 Dec: what changes?", "there is none on the first day")
  lib.group[judo] = nil

  -- Bin day, before it is a chore.
  local home = add("group", "residence", "Flat", { trash_days = { "wednesday" } })
  lib.homes = home
  eq(parse("skip bins on 6 january").says, "Skip Bins out on Wed 6 Jan, only this time", "one collection")
  eq(parse("skip bins on 7 january").ask, nil, "not on another day")
  eq(parse("bins on friday this week").says, "Move Bins out to Fri 25 Dec, only this time, instead of Wed 23 Dec", "a collection after a holiday")
  eq(parse("bins moved to friday").says, "Move Bins out to Fri 25 Dec, only this time, instead of Wed 23 Dec", "in the usual words")
  eq(parse("mira does the bins this week").says, "Give “Bins out” on Wed 23 Dec to Mira, only this time", "whose they are this week")
  eq(labels(parse("bins out done").ask), "Tick off Bins out, Wed 23 Dec", "tomorrow's are out")
  lib.homes, lib.group[home] = nil, nil

  -- Cancelled.
  eq(parse("theos dentist moved to 27 december").says, "Move Dentist: Fri 25 Dec 15:30 → Sun 27 Dec 15:30", "a phone leaves the apostrophe out")
  seen = parse("theo dentist cancelled")
  eq(seen.kind .. " " .. seen.says .. " " .. labels(seen.ask), "move Remove Dentist, Fri 25 Dec 15:30 Make a new entry", "read as that")
  r = send({ op = "capture", text = "theo dentist cancelled" })
  eq(r.message .. tostring(lib.group[dentist]), "Removed Dentist, Fri 25 Dec 15:30.nil", "Add does it, and says which")
  send(r.undo)
  local back = nil
  for id, row in pairs(lib.group) do if row.name == "Dentist" then back = id end end
  eq(lib.group[back].meta.time, "15:30", "and Undo brings it back")
  add("group", "event", "Dentist", { date = "2027-01-20", time = "9:00" }, theo)
  seen = parse("theo dentist cancelled")
  eq(seen.says .. " " .. labels(seen.ask), "Which one? Remove Dentist, Fri 25 Dec 15:30 · Theo Remove Dentist, Wed 20 Jan 09:00 · Theo", "with two of them she says which")
  local own = add("group", "event", "dentist", { date = "2026-12-29", time = "09:00" })
  seen = parse("dentist cancelled")
  eq(#seen.ask.choices .. " " .. seen.ask.choices[2].label, "3 Remove dentist, Tue 29 Dec 09:00", "also where one of them is nobody's")
  eq(send({ op = "capture", text = "dentist cancelled" }).error, "Which one?", "Enter removes none")
  lib.group[own] = nil
  eq(parse("judo cancelled").kind, "todo", "with none it is as before")

  -- A job that is there already.
  local vet = add("note", "todo", "Call the vet", { status = "open" })
  eq(parse("call the vet").says .. " " .. labels(parse("call the vet").ask), "“Call the vet” is there already, without a day. Add it anyway", "said before it is there twice")
  r = send({ op = "capture", text = "call the vet" })
  eq(r.message .. " " .. r.offer.label .. " " .. tostring(r.undo), "“Call the vet” stays as it is. Nothing was added. Add it anyway nil", "and Enter adds none")
  r = send(r.offer.op)
  truthy(r.message:find("To-do “call the vet” added", 1, true), "but a tap does: " .. r.message)
  send(r.undo)
  eq(parse("fed the parrot").other, "memory", "done, and nothing like it was to do")
  eq((parse("call the vet about Theo").ask or {}).text, nil, "another job")
  lib.note[vet] = nil

  -- Done already.
  local form = add("note", "todo", "Sign the school form", { status = "open", due = "2026-12-22" }, mira)
  add("note", "todo", "Call the plumber", { status = "open" })
  add("note", "todo", "Pay the kita invoice", { status = "open" })
  for text, label in pairs({ ["school form signed"] = "Sign the school form", ["signed the school form"] = "Sign the school form", ["called the plumber"] = "Call the plumber", ["we have paid the kita invoice"] = "Pay the kita invoice", ["plumber called"] = "Call the plumber" }) do
    eq(parse(text).says, "Tick off " .. label, "done: " .. text)
  end
  for _, text in ipairs({ "signed the lease", "school form", "painted the plumber", "theo painted a form" }) do eq(labels(parse(text).ask):find("Tick off", 1, true), nil, "nothing to tick: " .. text) end
  local before = 0
  for _ in pairs(lib.note) do before = before + 1 end
  r = send({ op = "capture", text = "school form signed" })
  for _ in pairs(lib.note) do before = before - 1 end
  eq(lib.note[form].meta.status .. before, "done0", "ticked off, and no new one")
  send(r.undo)
  eq(lib.note[form].meta.status, "open", "and open again")
  eq(parse("school form signed", { kind = "todo", touched = "kind" }).kind, "todo", "unless she wants a new one")

  -- The day a passport expires.
  eq(parse("passport theo expires 3 march").ask, nil, "no passport is there")
  local key = tax.resources.id_document
  lib.resource[901] = { id = 901, name = "Theo's passport", ownerId = theo, resourceCategoryId = key, meta = { kind = "passport", expires_on = "2026-03-03" } }
  lib.resource[902] = { id = 902, name = "Jonas's passport", ownerId = jonas, resourceCategoryId = key, meta = { kind = "passport" } }
  seen = parse("passport theo expires 3 march")
  eq(seen.ask.text .. " " .. labels(seen.ask), "There is a place for it. Put it on Theo's passport", "offered")
  r = send(seen.ask.choices[1].op)
  eq(r.message .. lib.resource[901].meta.expires_on, "Theo's passport expires on Wed 3 Mar, instead of Tue 3 Mar 2026.2027-03-03", "and written there")
  send(r.undo)
  eq(lib.resource[901].meta.expires_on, "2026-03-03", "undone")
  eq(parse("theo id card expires 3 march").ask, nil, "another paper")
end

-- "Mum" is somebody else for each of them ----------------------------------------------------------
do
  reset()
  local mira = add("group", "person", "Mira Example", { role = "parent" })
  local jonas = add("group", "person", "Jonas Example", { role = "partner" })
  add("group", "person", "Theo Example", { role = "child", birthday = "2019-05-05" })
  local helga = add("group", "person", "Helga Example", { role = "grandparent" })
  local rosa = add("group", "person", "Rosa Example", { role = "relative", called = "Mum" })
  local HER, HIM = { userId = 1, username = "mira" }, { userId = 2, username = "jonas" }
  local function parse(text, who)
    local body = nil
    A.parse({ query = { text = text }, principal = who, status = function() end, json = function(b) body = b end })
    return body
  end
  local function labels(ask)
    local out = {}
    for i, c in ipairs(ask and ask.choices or {}) do out[i] = c.label end
    return table.concat(out, " ")
  end
  local ask = parse("mum birthday 4 feb", HER).ask
  eq(ask.text .. " " .. labels(ask), "Who is “mum”? Helga Rosa Jonas", "what stands on a page does not say whose mum")
  local r = post(ask.choices[1].op, HER)
  eq(r.message, "The hub knows now that mum is Helga, when you say it.", "learned for her")
  eq(tostring(lib.group[helga].meta.called) .. " " .. lib["calls:" .. mira].mum, "nil " .. helga, "and not for the others")
  eq(tonumber(parse("mum birthday 4 feb", HER).person_id), helga, "known when she says it")
  eq(labels(parse("mum birthday 4 feb", HIM).ask), "Helga Rosa Mira", "Jonas is asked anew")
  post({ op = "call_name", person_id = rosa, name = "Mum" }, HIM)
  eq(tonumber(parse("mum birthday 4 feb", HIM).person_id) .. " " .. tonumber(parse("mum birthday 4 feb", HER).person_id), rosa .. " " .. helga, "each has their own")
  for _, text in ipairs({ "mia's mum birthday 4 feb", "theos mum group thursday 8pm", "her mum birthday 4 feb", "mias mum dinner friday 7pm" }) do
    local read = parse(text, HER)
    truthy(tonumber(read.person_id) ~= helga and not read.says:find("Helga", 1, true), "somebody else's: " .. text .. ": " .. read.says)
    eq(read.ask and read.ask.text and read.ask.text:find("Who is", 1, true), nil, "and nobody asks: " .. text)
  end
  local home = { { id = 1, name = "Theo Example" }, { id = 2, name = "Helga Example", role = "grandparent" } }
  eq(FH.capture.not_ours("theo's grandma", home), home, "a child's grandma is the one of the home")
  eq(FH.capture.not_ours("mia's grandma", home).not_ours.grandma, true, "another child's is not")
  local undo = post({ op = "call_name", person_id = rosa, name = "mum" }, HER).undo
  eq(tonumber(parse("mum birthday 4 feb", HER).person_id), rosa, "another answer")
  post(undo, HER)
  eq(tonumber(parse("mum birthday 4 feb", HER).person_id), helga, "and undone")
  -- With an entry that was just saved.
  r = post({ op = "capture", text = "dad dentist friday 9:00" }, HER)
  eq(r.message:match("Who is .*$") .. " " .. labels(r.offer), "Who is “dad”? Rosa Jonas", "who is mum is no dad")
  local event = r.undo.id
  r = post(r.offer.choices[2].op, HER)
  eq(lib.group[event].ownerId, jonas, "the entry is his")
  post(r.undo, HER)
  eq(tostring(lib.group[event].ownerId) .. tostring(lib["calls:" .. mira].dad), "nilnil", "undone together")
  -- A name of everybody's stands on the page.
  lib.group[helga].meta.called = "Granny, Hilde"
  eq(tonumber(parse("hilde birthday 4 feb", HIM).person_id) .. " " .. tonumber(parse("granny birthday 4 feb", HIM).person_id), helga .. " " .. helga, "for all of them")
end

-- What moves, facts and dinners that are there already (src/37-asks.lua) --------------------------
do
  reset()
  local function parse(text, more)
    local query, body = { text = text }, nil
    for k, v in pairs(more or {}) do query[k] = v end
    lib.calendar = lib.group
    A.parse({ query = query, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op)
  end
  local function events()
    local n = 0
    for _, row in pairs(lib.group) do if row.categoryId == tax.groups.event then n = n + 1 end end
    return n
  end
  add("group", "person", "Mira Example", { role = "parent" })
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2013-05-05" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2019-05-05", health = { allergies = "Peanuts", asthma = true }, sizes = { clothing = "116" } })
  local climbing = add("group", "event", "Climbing", { date = "2026-12-02", time = "17:00", repeats = "weekly" }, lena)
  local clinic = add("group", "event", "Eye clinic", { date = "2026-12-24", time = "10:00" })
  local dentist = add("group", "event", "Dentist", { date = "2026-12-29", time = "15:30" }, theo)

  local seen = parse("eye clinic moved to 14 jan")
  eq(seen.kind .. " " .. seen.says, "move Move Eye clinic: Thu 24 Dec 10:00 → Thu 14 Jan 10:00", "the one that is there moves")
  eq(seen.ask.choices[1].label .. seen.ask.choices[1].set.kind, "Make a new entryevent", "unless she means a new one")
  eq(parse("eye clinic moved to 14 jan", { kind = "event", touched = "kind" }).title, "eye clinic", "and that has its name")
  local count = events()
  local r = send({ op = "capture", text = "eye clinic moved to 14 jan" })
  eq(lib.group[clinic].meta.date .. lib.group[clinic].meta.time .. events(), "2027-01-1410:00" .. count, "no second entry")
  send(r.undo)
  eq(lib.group[clinic].meta.date, "2026-12-24", "undone")
  for _, text in ipairs({ "climbing moved to thursday 17:30", "lena climbing training moved to thu 17:30", "climbing moved from wed to thu 17:30", "climbing thursday 17:30 instead of wed" }) do
    eq(parse(text).says, "Move Climbing to Thu 24 Dec 17:30, only this time, instead of Wed 23 Dec 17:00", text)
  end
  eq(parse("can't make climbing tomorrow").says, "Skip Climbing, Wed 23 Dec 17:00, only this time", "off")
  eq(parse("we can\226\128\153t make it to the eye clinic").says, "Remove Eye clinic, Thu 24 Dec 10:00", "too")
  eq(parse("can't make pancakes tomorrow").kind, "todo", "and what is made")
  for _, text in ipairs({ "climbing is at 6 this week", "climbing is at 18:00", "climbing this week at 6pm", "climbing 6pm this week", "climbing at 6 this week" }) do
    eq(parse(text).says, "Move Climbing: Wed 23 Dec 17:00 \226\134\146 Wed 23 Dec 18:00, only this time", text)
  end
  eq(parse("judo at 6 this week").kind, "event", "nothing to move")
  eq(parse("climbing 18:00 instead of wednesday", { day = "2026-12-26" }).says, "Move Climbing to Sat 26 Dec 18:00, only this time, instead of Wed 23 Dec 17:00", "under the Add of a Saturday it is that week's, and goes there")
  eq(parse("climbing instead of wednesday", { day = "2026-12-26" }).says, "Move Climbing to Sat 26 Dec 17:00, only this time, instead of Wed 23 Dec 17:00", "without a time, too")
  post({ op = "capture", text = "climbing moved to thursday 17:30" })
  eq(events(), count + 1, "one round, as an entry of its own")
  truthy(lib.group[climbing].meta.skips:find("2026-12-23", 1, true), "and the series goes on without it")
  eq(parse("move dentist to monday 9:00").says, "Move Dentist: Tue 29 Dec 15:30 → Mon 28 Dec 09:00", "told to move it")
  eq(parse("dentist moved to next week").says, "Dentist is down for Tue 29 Dec 15:30 already.", "it is there")
  for _, text in ipairs({ "dentist called, moved theo's appointment to monday 9:00", "moved theo's dentist to monday 9:00", "the dentist moved theo to monday 9:00" }) do
    eq(parse(text).says, "Move Dentist: Tue 29 Dec 15:30 → Mon 28 Dec 09:00", text)
  end
  for _, text in ipairs({ "Theo's dentist changed, now 12 January 10:30", "dentist changed to 12 Jan 10:30", "Theo's dentist rescheduled, 12 January 10:30", "Dentist new date 12 January 10:30", "dentist postponed, 12 January 10:30" }) do
    eq(parse(text).says, "Move Dentist: Tue 29 Dec 15:30 \226\134\146 Tue 12 Jan 10:30", text)
  end
  eq(parse("judo changed, now friday 16:00").title, "judo", "and none of these words in the name of a new one")
  eq(parse("eye clinic postponed").ask.choices[1].label, "Take it off the calendar", "without the new day it is asked about")
  eq(parse("eye clinic is on monday now").says, "Move Eye clinic: Thu 24 Dec 10:00 → Mon 28 Dec 10:00", "as said by somebody")
  eq(parse("eye clinic starts at 11:00").says, "Move Eye clinic: Thu 24 Dec 10:00 → Thu 24 Dec 11:00", "a new time for what is there")
  eq(parse("judo starts at 11:00").kind, "event", "and a new entry where nothing is")
  seen = parse("lena dentist moved to 8 jan")
  eq(seen.kind .. tostring(seen.ask) .. seen.hint, "eventnilNothing called “lena dentist” was found, so this is a new entry.", "Theo's is not moved for Lena, and not offered")
  local before = events()
  post(post({ op = "capture", text = "lena dentist moved to 8 jan" }).undo)
  eq(lib.group[dentist].meta.date .. events() - before, "2026-12-290", "his stays where it is")
  send({ op = "move", rule = "event_date", id = dentist, date = "2027-01-08" })
  seen = parse("judo moved to friday 16:00")
  eq(seen.kind .. " " .. seen.title .. " " .. seen.hint, "event judo Nothing called “judo” was found, so this is a new entry.", "nothing to move")
  eq(parse("judo moved to friday").kind, "event", "an appointment, also without a time")
  eq(parse("theo moved to the big bed").kind ~= "move", true, "no day, no move")
  add("group", "event", "Dentist", { date = "2027-01-20", time = "9:00" }, theo)
  eq(#parse("theo dentist moved to 9 feb").ask.choices, 2, "which of two")
  seen = parse("move theo dentist to 9 feb")
  eq(seen.kind .. " " .. seen.says .. " " .. #seen.ask.choices, "move Which one? 2", "told to move one, there is nothing to add")
  count = events()
  r = send({ op = "capture", text = "move theo dentist to 9 feb" })
  eq(r.error .. " " .. #r.offer.choices .. " " .. events() - count, "Which one? 2 0", "Enter asks as well")
  add("group", "event", "Theo eye clinic", { date = "2026-12-23", time = "11:00" }, theo)
  eq(parse("eye clinic moved to 14 jan").says, "Move Eye clinic: Thu 24 Dec 10:00 → Thu 14 Jan 10:00", "the one of exactly that name")
  eq(parse("eye clinic cancelled").says, "Remove Eye clinic, Thu 24 Dec 10:00", "cancelled without a day")

  -- Whether "sat" is the day.
  r = send({ op = "capture", text = "swimming sat with Mira" })
  eq(r.offer.label, "Yes, Sat 26 Dec", "asked after saving")
  r = send(r.offer.op)
  eq(r.message:find("Sat 26 Dec", 1, true) ~= nil, true, "one tap: " .. r.message)
  eq(parse("swimming sat with Mira").ask.choices[1].set.sure, "1", "and before")

  -- A fact.
  seen = parse("theo allergic to cashews too")
  eq(seen.kind .. " " .. seen.ask.choices[1].label, "note Add to Theo's allergies", "a note, or where it fits")
  r = send({ op = "capture", text = "theo allergic to cashews too" })
  local note = r.undo.id
  eq(lib.note[note].name .. lib.note[note].ownerId .. tostring(lib.note[note].noteTypeId), "theo allergic to cashews too" .. theo .. "nil", "an ordinary note with him")
  r = send(r.offer.op)
  eq(tostring(lib.note[note]) .. lib.group[theo].meta.health.allergies .. tostring(lib.group[theo].meta.health.asthma), "nilPeanuts, cashewstrue", "on his page, the rest is kept")
  eq(parse("theo allergic to cashews too").ask, nil, "it is there by now")
  send(r.undo)
  eq(lib.group[theo].meta.health.allergies, "Peanuts", "undone")
  r = send({ op = "to_person", person_id = theo, field = "clothing", value = "122" })
  eq(r.message .. lib.group[theo].meta.sizes.clothing, "Theo's clothing size: 122, instead of 116.122", "a size")
  eq(send({ op = "to_person", person_id = theo, field = "role", value = "x" }).error, "That could not be read.", "and nothing but these")
  r = send({ op = "capture", text = "wifi password is sunflower42" })
  truthy(r.message:find("Everybody who can open the hub can read a note.", 1, true), "who can read it: " .. r.message)
  note = r.undo.id
  send(r.undo)
  eq(lib.note[note], nil, "a note is undone")

  -- "Buy" in somebody's cell of the week is a job of theirs, on that day.
  r = send({ op = "capture", text = "dentist 9:00 and football 14:00", day = "2026-12-29", cell = tostring(lena) })
  truthy(r.message:find("football” added for Lena", 1, true), "both are hers")
  send(r.undo)
  r = send({ op = "capture", text = "Jacket still at school" })
  truthy(r.message:find("Whose job is it?", 1, true) and r.offer.label == "Make it a memory" and #r.offer.choices > 1, "whose it is is asked, and it may still be a memory")
  send(r.undo)
  seen = parse("Buy new school shoes", { day = "2026-12-29", cell = tostring(lena) })
  eq(seen.near, "shopping", "and the list is one of the choices")
  eq(seen.kind .. seen.date .. seen.person_id, "todo2026-12-29" .. lena, "a to-do")
  eq(parse("Buy new school shoes", { day = "2026-12-29" }).kind, "shopping", "the Add of the day keeps to the list")
  eq(parse("put school shoes on the list", { day = "2026-12-29", cell = tostring(lena) }).kind, "shopping", "and so does who says so")
  r = send({ op = "capture", text = "Buy new school shoes", day = "2026-12-29", cell = tostring(lena) })
  eq(r.offer.label, "Put it on the shopping list", "one tap away")
  note = r.undo.id
  eq(lib.note[note].ownerId, lena, "hers")
  eq(r.offer.op.op .. r.offer.op.id .. r.offer.op.run.kind, "instead" .. note .. "shopping", "in the place of the to-do")
  -- Three days that are not in a row are three entries.
  count = events()
  r = send({ op = "capture", text = "early shift 4, 5 and 7 January 6:00" })
  eq(events() - count, 3, r.message)
  truthy(r.message:find("Mon 4 Jan, Tue 5 Jan and Thu 7 Jan 06:00", 1, true), "all of them named")

  -- Whose job it is, when it is for a small child.
  r = send({ op = "capture", text = "swimming bag for theo tomorrow" })
  eq(tostring(lib.note[r.undo.id].ownerId), "nil", "not his")
  truthy(r.offer and r.offer.choices, "whose job is asked")

  -- A pasted list: read line by line, saved together, with one Undo.
  local pasted = "milk\n- eggs\n\ndentist lena friday 3pm\ncall gran"
  seen = parse(pasted)
  eq(seen.kind, "lines", "several lines")
  truthy(seen.says:find("4 lines: 2 for shopping, 1 event, 1 to-do", 1, true), seen.says)
  eq(#seen.rows .. " " .. seen.rows[1].kind .. " " .. seen.rows[1].says .. " " .. seen.rows[3].kind .. " " .. seen.rows[3].says, "4 Shopping milk Event dentist · Fri 25 Dec 15:00 · Lena", "and what each of them becomes")
  eq(seen.rows[4].line .. " " .. seen.rows[4].lines[1], "call gran 4", "with its place in the text")

  -- A letter: what it begins and ends with is nothing to do, and what to bring goes with the trip.
  local letter = "Dear parents,\nthe school trip to the zoo is on Friday 8 January at 8:15.\nPlease bring:\n- 12 EUR\n- a packed lunch\n- rain clothes\nKind regards,\nMrs Brandt"
  seen = parse(letter)
  eq(seen.kind .. " " .. seen.says, "event Event: school trip to the zoo · Fri 8 Jan 08:15 · nobody yet · to bring: 12 EUR, a packed lunch, rain clothes", "one thing, read as one")
  r = send({ op = "capture", text = letter })
  local trip = lib.group[r.undo.id]
  eq(trip.name .. " " .. trip.meta.time, "school trip to the zoo 08:15", "saved as one")
  eq(trip.description, "the school trip to the zoo is on Friday 8 January at 8:15.\n\nPlease bring:\n- 12 EUR\n- a packed lunch\n- rain clothes", "with the list in its description")
  -- The list is left out of the description only when the words of the letter have all of it.
  local words = "the school trip to the zoo is on Friday 8 January at 8:15 and all of you need a snack"
  for list, want in pairs({ ["a snack"] = words, ["a snack\n- rain clothes"] = words .. "\n\nPlease bring:\n- a snack\n- rain clothes" }) do
    r = send({ op = "capture", text = "Dear parents,\n" .. words .. "\nPlease bring:\n- " .. list .. "\nKind regards,\nMrs Brandt" })
    eq(lib.group[r.undo.id].description, want, "to bring: " .. list)
    send(r.undo)
  end
  seen = parse("Liebe Eltern,\nAusflug am 8. Januar um 8:15\nBitte mitbringen:\nHausschuhe\nBrotdose\nElternabend am 14.1. 19:00\nViele Grüße\nFrau Brandt")
  eq(#seen.rows .. " " .. seen.rows[1].says .. " | " .. seen.rows[2].says, "2 Ausflug · Fri 8 Jan 08:15 · nobody yet · to bring: Hausschuhe, Brotdose | Elternabend · Thu 14 Jan 19:00 · nobody yet", "in German, and what follows is read on")
  eq(table.concat(seen.rows[1].lines, ","), "2,3,4,5", "the list goes with its entry")
  seen = parse("Dear parents, on Friday 15 January the class 1b goes to the zoo.\nMeeting point 8:15 at the school gate.\nPlease bring 6 euros and a packed lunch.")
  eq(seen.kind .. " " .. seen.says, "event Event: the class 1b goes to the zoo, Meeting point at the school gate · Fri 15 Jan 08:15 · nobody yet · to bring: 6 euros and a packed lunch", "a letter that begins in its first line")
  eq(#parse("milk\nlove hearts\ncall Anna").rows, 3, "an ordinary list keeps every line")
  eq(#parse("Kind regards,\nMrs Brandt").rows, 2, "and nothing but politeness stays what it is")

  -- A message in one line.
  local message = "Hi all, Ben's birthday party is on Sat 9 Jan 2-5pm at Jump House, please rsvp by 3 Jan!"
  seen = parse(message)
  eq(seen.says, "Event: Ben's birthday party · Sat 9 Jan 14:00–17:00 · nobody yet · Jump House. And to-do: rsvp: Ben's birthday party · Sun 3 Jan · nobody yet", "a party and an answer")
  r = send({ op = "capture", text = message })
  local party, answer = nil, nil
  for _, row in pairs(lib.group) do if row.name == "Ben's birthday party" then party = row end end
  for _, row in pairs(lib.note) do if row.name == "rsvp: Ben's birthday party" then answer = row end end
  eq(party.meta.location .. " " .. party.meta.time_to .. " " .. answer.meta.due, "Jump House 17:00 2027-01-03", "both are there")
  eq(party.description, message, "with every word")
  eq(#r.undo.ops, 2, "and one Undo")
  for text, want in pairs({ ["Dear Mira, your parcel arrives on Wed 23 Dec between 9 and 12."] = "your parcel arrives", ["Choir concert friday 6pm. LG Anna"] = "Choir concert", ["hi mira dinner at ours sat 7pm"] = "dinner at ours",
    ["Party is on friday"] = "Party", ["hello kitty bag friday"] = "hello kitty bag", ["the light is on upstairs"] = "the light is on upstairs", ["thank you card for anna"] = "thank you card for anna" }) do
    eq(parse(text).title, want, "without what is written around it: " .. text)
  end

  -- A guess says so, and its other kind is known.
  for text, want in pairs({ ["asdf"] = "true shopping", ["friday"] = "true event", ["bike pump"] = "false shopping", ["tax return"] = "false shopping", ["present for Emil"] = "false shopping", ["Lena got an A in maths"] = "false ", ["we baked cookies with Helga"] = "false ", ["theo's scarf is at school"] = "true note", ["call the plumber"] = "false ", ["dentist lena friday 3pm"] = "false ", ["buy milk"] = "false " }) do
    seen = parse(text)
    eq(tostring(seen.says:find("Not sure: ", 1, true) == 1) .. " " .. seen.other, want, "sure or not: " .. text)
  end
  for text, want in pairs({ ["Theo wrote his name for the first time"] = "false ", ["Theo's face when he saw the snow"] = "false ", ["The zoo was great"] = "false ", ["memory Theo swam a length"] = "false ", ["Oskar slept in the salad bowl"] = "true todo" }) do
    seen = parse(text)
    eq(seen.kind .. " " .. tostring(seen.says:find("Not sure: ", 1, true) == 1) .. " " .. seen.other, "memory " .. want, "a memory, sure or not: " .. text)
  end
  eq(parse("asdf", { touched = "kind", kind = "todo" }).says:find("Not sure", 1, true), nil, "she has said what it is")
  eq(parse("paper crowns for the cake").near .. parse("call the plumber").near, "shopping", "a few words without a verb may be to buy")

  -- The last day of a span.
  seen = parse("lena camp mon-wed")
  eq(seen.date .. " " .. seen.ends_on, "2026-12-28 2026-12-30", "read")
  eq(parse("lena camp mon-wed", { touched = "ends_on", ends_on = "2027-01-01" }).says, "Event: camp · Mon 28 Dec to Fri 1 Jan · Lena", "and changed by hand")
  truthy(parse("lena camp mon-wed", { touched = "ends_on", ends_on = "2026-12-01" }).hint:find("end before it begins", 1, true), "never before the first")
  eq(parse("lena camp mon-wed", { touched = "ends_on", ends_on = "" }).says, "Event: camp · Mon 28 Dec · Lena", "or taken away")

  -- (What is to buy is saved in shopping_test.lua: this host has no lists.)
  eq(parse("call dentist, sign form, book flights").says, "3 entries: 3 to-dos.", "three jobs in one line")
  eq(parse("call dentist, sign form, book flights", { touched = "kind", kind = "todo" }).says:match("^[^·]+"), "To-do: call dentist, sign form, book flights ", "unless she says that it is one")
  pasted = "- dentist lena friday 3pm\n2. call gran\n[ ] lena swam 50 metres"
  local before_notes, before_events = 0, events()
  for _ in pairs(lib.note) do before_notes = before_notes + 1 end
  r = send({ op = "capture", text = pasted })
  eq(r.message, "3 lines: 1 event, 1 to-do, 1 memory. All saved.", "said, without the signs of a list")
  eq(events() - before_events, 1, "the event is there")
  local todo = nil
  for _, row in pairs(lib.note) do if row.name == "call gran" then todo = row end end
  truthy(todo, "and the to-do")
  eq(r.undo.op, "undo_all", "one Undo")
  send(r.undo)
  local after_notes = 0
  for _ in pairs(lib.note) do after_notes = after_notes + 1 end
  eq(events() .. " " .. after_notes, before_events .. " " .. before_notes, "takes all of it back")
  local many = {}
  for i = 1, 41 do many[i] = "call number " .. i end
  truthy(post({ op = "capture", text = table.concat(many, "\n") }).error ~= nil or post({ op = "capture", text = table.concat(many, "\n") }).undo == nil, "too many lines are refused")
  truthy(send({ op = "capture", text = "call gran\ndentist wdnsday 4pm" }).message:find("Which day is", 1, true), "a line with a doubt says so")

  -- A day that could not be read is asked for, and the time is kept once it is picked.
  seen = parse("dentist wdnsday 4pm")
  truthy(seen.hint:find("Which day is \226\128\156wdnsday\226\128\157?", 1, true), seen.hint)
  eq(seen.kind .. (seen.date or ""), "todo", "nothing is taken in silence")
  seen = parse("dentist wdnsday 4pm", { date = "2026-12-23", touched = "date" })
  eq(seen.kind .. seen.date .. seen.time, "event2026-12-2316:00", "the picked day, and the time of the line")
  -- A time without a day is today, and that is said.
  seen = parse("lena choir 23:50")
  truthy(seen.says:find("today, Tue 22 Dec 23:50", 1, true), seen.says)
  truthy(seen.hint:find("No day is named, so it is today.", 1, true), seen.hint)
  eq(parse("lena choir fri 23:50").says:find("today", 1, true), nil, "not with a day")
  -- Several entries of one line are counted.
  truthy(parse("lena late mon tue wed").says:find("^3 events: "), "before it is saved")
  eq(send({ op = "capture", text = "lena late mon tue wed" }).message:match("^3 events added"), "3 events added", "and after")
  -- A name stands once in what the box says.
  truthy(parse("dentist lena fri 3pm").says:find("Event: dentist \194\183 Fri 25 Dec 15:00 \194\183 Lena", 1, true), parse("dentist lena fri 3pm").says)
  for _, text in ipairs({ "lena off fri", "lena would come fri", "lena playing at emils fri" }) do truthy(parse(text).says:lower():find("event: lena ", 1, true) or parse(text).says:lower():find("to-do: lena ", 1, true), "where the name is needed it stays: " .. parse(text).says) end
  -- A blood type goes where it stands on her page.
  r = send({ op = "capture", text = "lena blood type a+" })
  truthy(r.offer, "offered")
  r = send((r.offer.choices and r.offer.choices[1] or r.offer).op)
  eq(lib.group[lena].meta.health.blood_type, "a_pos", r.message)
end

-- Rhythms: the turns, the end, the clock of the phone, the bins ---------------------------------
do
  reset()
  local mira = add("group", "person", "Mira Example", { role = "parent" })
  local jonas = add("group", "person", "Jonas Example", { role = "partner" })
  local lena = add("group", "person", "Lena Example", { role = "child" })
  add("group", "person", "Theo Example", { role = "child" })
  local piano = add("group", "event", "Piano", { date = "2026-12-21", time = "17:00", repeats = "weekly" }, lena)
  local ME = { userId = 1, username = "mira" }
  local function parse(text, more)
    local query, body = { text = text }, nil
    for k, v in pairs(more or {}) do query[k] = v end
    lib.calendar = lib.group
    A.parse({ query = query, principal = ME, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  local function newest()
    local top = 0
    for id in pairs(lib.note) do top = math.max(top, id) end
    for id in pairs(lib.group) do top = math.max(top, id) end
    return lib.note[top] or lib.group[top]
  end
  local function said(text, more) return (parse(text, more).says:gsub(" \194\183 ", " | ")) end

  eq(said("Jonas and I take turns with the bathroom every Saturday"), "To-do: the bathroom | Sat 26 Dec, every week | Jonas, in turns with Mira", "I am one of the two")
  eq(said("swim camp every day from 4 January to 8 January 9:00 Lena"), "Event: swim camp | Mon 4 Jan 09:00, every day until Fri 8 Jan | Lena", "from and to")
  local seen = parse("swimming on Wednesdays 16:00 Theo not in the holidays")
  eq(seen.title .. " " .. seen.hint, "swimming No school holidays are on the calendar yet. Add them, for example “school holidays 29 March to 9 April”, and it is off then.", "what is missing for it is said")
  eq(parse("bins every Wednesday except holidays").hint, "The hub knows no public holidays. Write “school holidays” to leave those out.", "what the hub cannot do is said")
  eq(parse("descale the kettle 6 weeks after last time").title .. " " .. parse("descale the kettle 6 weeks after last time").repeats, "descale the kettle six_weekly", "counted from the last time")
  eq(parse("change the filter a month after the last one").repeats, "monthly", "a month")
  eq(parse("call the bank 2 weeks after new year").repeats, "", "after something else is no rhythm")

  -- The time of day is that of the phone.
  local late, early = { clock = "2026-12-22 18:05" }, { clock = "2026-12-22 09:00" }
  eq(parse("Theo swimming every Tuesday 16:00", late).date, "2026-12-29", "over for today")
  eq(parse("Theo swimming every Tuesday 16:00", early).date, "2026-12-22", "still to come")
  eq(parse("Theo swimming every Tuesday 16:00").date, "2026-12-22", "without a clock as before")
  eq(parse("Theo swimming every Tuesday 17:00-19:00", late).date, "2026-12-22", "it is on right now")
  -- Seven in the morning stays that, also of what is written at six in the evening.
  for _, line in ipairs({ "every morning at 7 feed the cat", "feed the cat every day at 7 am", "feed the cat every day at 7am", "feed the cat every day at 7" }) do
    local fed = parse(line, late)
    eq(fed.date .. " " .. fed.time, "2026-12-23 07:00", line)
    eq(fed.says:find("today", 1, true), nil, "and it is tomorrow: " .. line)
  end
  eq(parse("Mira home at 7 am", late).time, "07:00", "am is am")
  eq(parse("Mira home at 7", late).time, "19:00", "without it the one to come")
  -- Eight weeks are eight evenings, also when the first one is next week.
  for _, at in ipairs({ early, late }) do
    local choir = parse("choir every Tuesday 19:00 for 8 weeks", { clock = at.clock:gsub("18:05", "19:30") })
    eq(#FH.dates.occurrences(choir.date, "weekly", choir.date, "2027-12-31", nil, choir.until_day), 8, "eight of them from " .. choir.date)
  end
  truthy(parse("vacuum", { repeats = "biweekly", touched = "repeats" }).says:find("starting Tue 22 Dec, every 2 weeks", 1, true), "a rhythm chosen by hand says when it starts")
  eq(parse("vacuum", { repeats = "", touched = "repeats" }).date, "", "without one there is no day")
  eq(parse("Theo swimming every Tuesday 16:00", { clock = "2026-12-21 18:05" }).date, "2026-12-22", "a phone on another day says nothing about today")
  eq(parse("Theo swimming today 16:00 every week", late).date, "2026-12-22", "today is what she wrote")
  eq(parse("Theo swimming every Tuesday 16:00", { clock = "2026-12-22 18:05", date = "2026-12-22", touched = "date" }).date, "2026-12-22", "and what she chose")
  eq(parse("Theo swimming every Tuesday", late).date, "2026-12-22", "without a time it is not over")
  seen = parse("Theo swimming every Tuesday and Friday 16:00", late)
  eq(seen.date, "2026-12-25", "of two days the next one")
  send({ op = "capture", text = "Theo swimming every Tuesday 16:00", clock = late.clock })
  eq(newest().meta.date, "2026-12-29", "saved as it was read")

  -- What the box says is what it is called.
  send({ op = "capture", text = "Mira gym every weekday" })
  eq(said("Mira gym every weekday"):match("^To%-do: gym | ") and newest().name, "gym", "the same name before and after")
  eq(newest().ownerId, mira, "and hers")
  send({ op = "capture", text = "party for Theo Saturday 15:00" })
  eq(newest().name, "party for Theo", "where the name is needed it stays")

  -- Theo's and Lena's are two, and hers twice is said.
  lib.due_that_day = true
  send({ op = "capture", text = "Theo: practise reading by Friday" })
  eq(send({ op = "capture", text = "Lena: practise reading by Friday" }).message:find("The same was there", 1, true), nil, "his is not hers")
  truthy(send({ op = "capture", text = "Lena: practise reading by Friday" }).message:find("The same was there already", 1, true), "hers again")
  lib.due_that_day = nil
  -- Before anybody said who writes it, one name is left.
  local me = ME
  ME = { userId = 9, username = "somebody" }
  eq(said("Jonas and I take turns with the bathroom every Saturday"), "To-do: the bathroom | Sat 26 Dec, every week | Jonas", "without a me")
  ME = me
  eq(said("Lena allowed at Mias Friday"):find("Lena allowed", 1, true) ~= nil, true, "who is allowed stays in the name")

  -- A break.
  seen = parse("Lena piano break until 10 January")
  eq(seen.says, "Pause Piano until Sun 10 Jan: Mon 28 Dec and Mon 4 Jan", "read as that, like no piano until")
  eq(parse("Lena piano break until 4 January").says, "Pause Piano until Mon 4 Jan: Mon 28 Dec and Mon 4 Jan", "the 4th is part of the break")
  eq(parse("no piano until 11 January").says, "Pause Piano until Mon 11 Jan: Mon 28 Dec and Mon 4 Jan", "and here the 11th is not")
  eq(parse("Lena maths break until 10 January").ask, nil, "nothing to skip")
  local r = send({ op = "capture", text = "Lena piano break until 10 January" })
  eq(tostring(lib.group[piano].meta.called_off), "2026-12-28, 2027-01-04", r.message)

  -- Two of one name: without a person it is the one that is not somebody else's.
  add("group", "event", "Eye test", { date = "2026-12-23", time = "11:00" }, lena)
  add("group", "event", "Eye test", { date = "2026-12-24", time = "10:15" })
  eq(parse("eye test moved to 4 January 9:00").says, "Move Eye test: Thu 24 Dec 10:15 \226\134\146 Mon 4 Jan 09:00", "nobody's")
  eq(parse("Lena eye test moved to 4 January 9:00").says, "Move Eye test: Wed 23 Dec 11:00 \226\134\146 Mon 4 Jan 09:00", "hers")

  eq(parse("eye test moved to 11").says:find("11:00", 1, true) ~= nil, true, "the hour alone")
  eq(parse("eye test at 11:30 on 24 December instead of 10:15").says, "Move Eye test: Thu 24 Dec 10:15 \226\134\146 Thu 24 Dec 11:30", "the other time first")

  -- A job that is open already, with another day or without one.
  local cellar = add("note", "todo", "Sort the cellar", {})
  local shelf = add("note", "todo", "Fix the shelf", { due = "2026-12-28" })
  seen = parse("sort the cellar saturday").ask
  eq(seen.text .. " " .. seen.choices[1].label, "“Sort the cellar” is there already, without a day. Put it on Sat 26 Dec", "she has only settled when")
  eq(seen.choices[1].op.id .. " " .. seen.choices[1].op.date, cellar .. " 2026-12-26", "that one")
  eq(parse("fix the shelf").says, "“Fix the shelf” is there already, for Mon 28 Dec.", "and typed a second time")
  eq(parse("fix the shelf tomorrow").ask.choices[1].label, "Move it to Wed 23 Dec", "or for another day")
  eq(parse("fix shelf").says, "“Fix the shelf” is there already, for Mon 28 Dec.", "without the small words, too")
  lib.note[cellar], lib.note[shelf] = nil, nil
  -- One that comes back is there already on each of its days.
  local bins = add("note", "todo", "Bins out: Our Flat", { due = "2026-12-24", repeats = "weekly" })
  local litter = add("note", "todo", "Clean the litter box", { due = "2026-12-22", repeats = "daily" })
  eq(parse("bins out thursday").says, "“Bins out: Our Flat” is there already, every Thu.", "by what stands before the colon")
  eq(parse("bins out saturday").ask.choices[1].label, "Move it to Sat 26 Dec", "on another day it may be meant")
  eq(parse("clean the litter box").ask.choices[1].label, "Add it anyway", "nor one without a day")
  lib.note[bins], lib.note[litter] = nil, nil
  -- The name of today.
  seen = parse("yoga class tuesday 18:00").ask
  eq(seen.text .. " " .. seen.choices[1].label .. " " .. seen.choices[1].set.date, "Next Tuesday. Today instead 2026-12-22", "today is a Tuesday, too")
  eq(parse("yoga class next tuesday 18:00").ask, nil, "said")
  -- Another person by hand, and who comes along stays.
  local function along(text, who) local p = parse(text, { touched = "person_id", person_id = who }) return p.says end
  truthy(along("zoo saturday 10:00 with Jonas", lena):find("Lena, with Jonas", 1, true), along("zoo saturday 10:00 with Jonas", lena))
  truthy(not along("zoo saturday 10:00 with Lena", lena):find("with Lena", 1, true), along("zoo saturday 10:00 with Lena", lena))
  eq(parse("eye test 10:15 moved to 11:00").says, "Move Eye test: Thu 24 Dec 10:15 \226\134\146 Thu 24 Dec 11:00", "with the time it had")
  eq(parse("eye test is at 11 not 10:15").says, "Move Eye test: Thu 24 Dec 10:15 \226\134\146 Thu 24 Dec 11:00", "and behind the new one")

  -- The bin day of the hub, and not a second one.
  local home = add("group", "residence", "Our Flat", { trash_days = { "wednesday" } })
  lib.homes = home
  local function chores()
    local out = {}
    for _, row in pairs(lib.note) do if row.name:lower():find("bins") then out[#out + 1] = row.name .. " " .. row.meta.due .. " " .. row.meta.repeats .. (row.ownerId and " " .. row.ownerId or "") end end
    table.sort(out)
    return table.concat(out, "; ")
  end
  r = send({ op = "capture", text = "bins every other Wednesday" })
  eq(r.offer.label, "Change Bins out: Our Flat instead", r.message)
  r = send(r.offer.op)
  eq(chores(), "Bins out: Our Flat 2026-12-23 biweekly", r.message)
  send(r.undo)
  eq(chores(), "bins 2026-12-23 biweekly", "and back")
  lib.note = {}
  eq((send({ op = "capture", text = "clean the bins every other Wednesday" }).offer or {}).label ~= "Change Bins out: Our Flat instead", true, "that is another job")
  lib.note = {}
  send({ op = "bins", id = home, person_id = tostring(jonas) })
  eq(chores(), "Bins out: Our Flat 2026-12-23 weekly " .. jonas, "a chore by now")
  r = send({ op = "capture", text = "take the bins out every other Wednesday" })
  eq(r.offer.label, "Change Bins out: Our Flat instead", r.message)
  r = send(r.offer.op)
  eq(chores(), "Bins out: Our Flat 2026-12-23 biweekly " .. jonas, r.message)
end

-- A series with a round that was moved, and one that pauses ------------------------------------
do
  local ME, lena, theo, climbing, kit, homework, moved
  local function parse(text)
    local body = nil
    lib.calendar = lib.group
    A.parse({ query = { text = text }, principal = ME, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  local function state()
    local out = {}
    for _, kind in ipairs({ "note", "group" }) do for _, row in pairs(lib[kind]) do out[#out + 1] = row.name .. tostring(row.ownerId) .. FH.json.encode(row.meta) end end
    table.sort(out)
    return table.concat(out, "\n")
  end
  local function setup()
    reset()
    ME = { userId = 1, username = "mira" }
    lib.ask_all = true
    add("group", "person", "Mira Example", { role = "parent" })
    lena, theo = add("group", "person", "Lena Example", { role = "child" }), add("group", "person", "Theo Example", { role = "child" })
    climbing = add("group", "event", "Climbing", { date = "2026-12-10", time = "17:00", repeats = "weekly" }, lena)
    kit = add("note", "todo", "Pack the climbing kit", { status = "open", due = "2026-12-24", repeats = "weekly" }, lena)
    homework = add("note", "todo", "Homework check", { status = "open", due = "2026-12-21", repeats = "weekdays" })
    local r = send({ op = "move", rule = "event_date", id = climbing, only = "2027-01-07", date = "2027-01-08", span = "once" })
    moved = r.undo.ops[1].id
  end

  setup()
  local before, seen = state(), parse("climbing is now Fridays")
  eq(seen.says, "Move Climbing: Thu 24 Dec 17:00 → Fri 25 Dec 17:00, from then on", "the series, and not the one that was moved")
  local r, status = send({ op = "capture", text = "climbing is now Fridays" })
  eq(status, 200, "it is saved")
  truthy(r.message:find("Fri 8 Jan stays as it is.", 1, true), "as with Save from now on: " .. tostring(r.message))
  eq(send(r.undo).message .. state(), "Undone." .. before, "and undone")
  -- With rounds that were only left out.
  setup()
  lib.group[moved] = nil
  eq(parse("climbing is now Fridays").says, "Move Climbing: Thu 24 Dec 17:00 → Fri 25 Dec 17:00, from then on", "with one that is skipped")
  eq(select(2, send({ op = "capture", text = "climbing is now Fridays" })), 200, "saved as well")

  -- "Until": the moved one goes with the others, and is called off like them.
  setup()
  before = state()
  eq(parse("no climbing until 10 January").says, "Pause Climbing until Sun 10 Jan: Thu 24 Dec, Thu 31 Dec and Fri 8 Jan", "every one before it")
  r = send({ op = "capture", text = "no climbing until 10 January" })
  eq(r.message, "Climbing: not on Thu 24 Dec, Thu 31 Dec and Fri 8 Jan. It goes on Thu 14 Jan.", "and when it goes on")
  eq(lib.group[climbing].meta.called_off .. tostring(lib.group[moved]), "2026-12-24, 2026-12-31, 2027-01-07nil", "crossed out, with the way back")
  eq(r.offer.label .. " " .. r.offer.op.from .. " " .. r.offer.op.date, "Skip Pack the climbing kit too 2026-12-24 2027-01-08", "its bag for all of them")
  local kit_off = send(r.offer.op)
  eq(kit_off.message, "Pack the climbing kit: not on Thu 24 Dec, Thu 31 Dec and Thu 7 Jan. It goes on Thu 14 Jan.", "in one tap")
  eq(lib.note[kit].meta.due, "2027-01-14", "the to-do waits until then")
  send(kit_off.undo)
  eq(send(r.undo).message .. state(), "Undone." .. before, "undone, the moved one as well")
  eq(select(2, send({ op = "skip_until", id = climbing, date = TODAY })), 400, "not until today")

  -- A to-do of every school day that was not ticked yesterday: that one is over, and it is off from today.
  eq(parse("no homework check until 11 January").says, "Pause Homework check until Mon 11 Jan: 14 times", "a to-do")
  r = send({ op = "capture", text = "no homework check until 11 January" })
  eq(r.message .. " " .. lib.note[homework].meta.due, "Homework check: off from Tue 22 Dec to Fri 8 Jan. It goes on Mon 11 Jan. 2027-01-11", "from today")
  eq(send(r.undo).message .. state(), "Undone." .. before:gsub("2026%-12%-21", TODAY), "undone, and there today")
  seen = parse("no homework until 11 January")
  eq(seen.kind .. " " .. seen.ask.choices[1].label, "todo Pause Homework check until then", "that may be something else, so it is asked")
  -- From the menu of a later round: those before it take place.
  r = send({ op = "skip_until", rule = "todo_due", id = homework, from = "2027-01-04", date = "2027-01-07" })
  eq(r.message .. " " .. lib.note[homework].meta.due, "Homework check: not on Mon 4 Jan, Tue 5 Jan and Wed 6 Jan. It goes on Thu 7 Jan. 2026-12-22", "from the one she looks at")
  send(r.undo)

  -- After a change from some day on it is in two parts, and pauses in both.
  send({ op = "move", rule = "event_date", id = climbing, only = "2026-12-31", time = "18:00", span = "every" })
  r = send({ op = "capture", text = "no climbing until 10 January" })
  eq(r.message, "Climbing: not on Thu 24 Dec, Thu 31 Dec and Fri 8 Jan. It goes on Thu 14 Jan.", "both parts")

  -- The other ways to say it.
  setup()
  local ballet = add("group", "event", "Ballet", { date = "2026-12-21", time = "16:00", repeats = "weekly" }, theo)
  local piano = add("group", "event", "Piano lesson", { date = "2026-12-28", time = "16:00", repeats = "weekly" }, lena)
  for text, says in pairs({
    ["climbing break 24 December to 6 January"] = "Skip Climbing from Thu 24 Dec to Wed 6 Jan: Thu 24 Dec and Thu 31 Dec",
    ["ballet break 11 January to 24 January"] = "Skip Ballet from Mon 11 Jan to Sun 24 Jan: Mon 11 Jan and Mon 18 Jan",
    ["no ballet from 11 to 24 January"] = "Skip Ballet from Mon 11 Jan to Sun 24 Jan: Mon 11 Jan and Mon 18 Jan",
    ["no climbing in January"] = "Skip Climbing in January: Fri 8 Jan, Thu 14 Jan, Thu 21 Jan and Thu 28 Jan",
    ["pause ballet until 24 January"] = "Pause Ballet until Sun 24 Jan: Mon 28 Dec, Mon 4 Jan, Mon 11 Jan and Mon 18 Jan",
    ["climbing break until 14 January"] = "Pause Climbing until Thu 14 Jan: Thu 24 Dec, Thu 31 Dec, Fri 8 Jan and Thu 14 Jan",
    ["climbing paused until 14 January"] = "Pause Climbing until Thu 14 Jan: Thu 24 Dec, Thu 31 Dec and Fri 8 Jan",
    ["Theo's ballet break until 1 January"] = "Pause Ballet until Fri 1 Jan: Mon 28 Dec",
    ["piano moved to Wednesday 17:00 this week"] = "Move Piano lesson to Wed 23 Dec 17:00, only this time, instead of Mon 28 Dec 16:00",
    ["piano lesson tomorrow instead"] = "Move Piano lesson to Wed 23 Dec 16:00, only this time, instead of Mon 28 Dec 16:00",
    ["ballet moved to Thursday this week"] = "Move Ballet to Thu 24 Dec 16:00, only this time, instead of Mon 21 Dec 16:00",
  }) do eq(parse(text).says, says, text) end
  r = send({ op = "capture", text = "no climbing in January" })
  eq(r.message, "Climbing: not on Fri 8 Jan, Thu 14 Jan, Thu 21 Jan and Thu 28 Jan. It goes on Thu 4 Feb.", "a month")
  eq(lib.group[climbing].meta.called_off, "2027-01-14, 2027-01-21, 2027-01-28, 2027-01-07", "and those in December take place")
  for _, text in ipairs({ "winter break 24 December to 6 January", "school break 11 January to 24 January", "no school in January", "judo break 11 January to 24 January", "lunch tomorrow instead", "coffee break 11 January to 14 January" }) do
    truthy(parse(text).kind ~= "move", "nothing of that name: " .. text)
  end
  -- Of two that may be meant she says which.
  add("group", "event", "Ballet rehearsal", { date = "2027-01-12", time = "10:00", repeats = "weekly" }, theo)
  add("group", "event", "Ballet theory", { date = "2027-01-13", time = "10:00", repeats = "weekly" }, theo)
  lib.group[ballet] = nil
  seen = parse("no ballet in January")
  eq(seen.says .. " " .. #seen.ask.choices, "Which one? 2", "asked")
  -- On two weekdays it is one thing.
  add("group", "event", "Piano lesson", { date = "2026-12-23", time = "16:00", repeats = "weekly" }, lena)
  r = send({ op = "capture", text = "no piano until 1 January" })
  eq(r.message, "Piano lesson: not on Wed 23 Dec, Mon 28 Dec and Wed 30 Dec. It goes on Mon 4 Jan.", "both weekdays")
  send(r.undo)
  r = send({ op = "skip_until", id = piano, from = "2026-12-28", date = "2027-01-10" })
  eq(r.message .. " " .. r.offer.label, "Piano lesson: not on Mon 28 Dec and Mon 4 Jan. It goes on Mon 11 Jan. Wednesday stays as before. Wednesday as well", "and from the menu the other one is offered")
  eq(send(r.offer.op).message, "Piano lesson: not on Wed 30 Dec and Wed 6 Jan. It goes on Wed 13 Jan. Monday stays as before.", "from the same day on")
end

-- "No football until March", "stop football": read as what the menu does --------------------------
do
  local ME = { userId = 1, username = "mira" }
  local lena, football
  local function setup()
    reset()
    lib.ask_all = true
    add("group", "person", "Mira Example", { role = "parent" })
    lena = add("group", "person", "Lena Example", { role = "child" })
    football = add("group", "event", "Football", { date = "2026-12-02", time = "16:00", repeats = "weekly" }, lena)
    add("note", "todo", "Water the plants", { status = "open", due = TODAY, repeats = "daily" }, lena)
  end
  local function look(text)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    local out
    FH.actions.parse({ query = { text = text }, userId = 1, username = "mira", json = function(o) out = o end, status = function() end })
    return out
  end
  local function say(text)
    look(text)
    return post({ op = "capture", text = text }, ME)
  end
  setup()
  for _, text in ipairs({ "no football until March", "pause football until March", "stop football until March", "football off until march", "football break until March", "no football for Lena until March", "No football till March." }) do
    eq(look(text).says, "Pause Football until Mon 1 Mar: 10 times", text)
  end
  local r = say("no football until March")
  eq(r.message, "Football: off from Wed 23 Dec to Wed 24 Feb. It goes on Wed 3 Mar.", "paused")
  post(r.undo)
  eq(tostring(lib.group[football].meta.skips), "nil", "undone")
  for text, says in pairs({ ["stop football"] = "Wed 23 Dec", ["Stop football."] = "Wed 23 Dec", ["Lena stops football"] = "Wed 23 Dec", ["no more football"] = "Wed 23 Dec", ["stop football in March"] = "Wed 24 Feb", ["no football from March"] = "Wed 24 Feb", ["stop football on 6 January"] = "Wed 30 Dec" }) do
    -- None at all is meant, and keeping the next one is one tap away.
    local bare = not text:lower():find("march", 1, true) and not text:find("January", 1, true)
    eq(look(text).says, bare and "Stop Football now, without " .. says or "Stop Football after " .. says, text)
    if bare then eq(look(text).ask.choices[1].label, "Keep " .. says .. ", the last one", text) end
  end
  r = say("stop football")
  eq(r.message .. " / " .. lib.group[football].meta.repeats_until, "Football: the last one was Wed 16 Dec. / 2026-12-16", "past weeks stay")
  post(r.undo)
  eq(tostring(lib.group[football].meta.repeats_until), "nil", "undone")
  eq(look("stop water the plants").says, "Stop Water the plants now, without Tue 22 Dec", "a chore")
  -- On two days it is one thing.
  setup()
  local friday = add("group", "event", "Football", { date = "2026-12-04", time = "16:00", repeats = "weekly" }, lena)
  r = say("stop football")
  eq(r.message .. " " .. lib.group[football].meta.repeats_until .. " " .. lib.group[friday].meta.repeats_until, "Football: the last ones were Wed 16 Dec and Fri 18 Dec. 2026-12-16 2026-12-18", "both, before the next one")
  post(r.undo)
  eq(tostring(lib.group[football].meta.repeats_until) .. tostring(lib.group[friday].meta.repeats_until), "nilnil", "undone, both")
  -- What is nothing of the hub's stays a job.
  for _, text in ipairs({ "stop smoking", "stop the newspaper", "stop the football bus", "no more milk", "pause netflix until March", "stop at grandma's" }) do
    truthy(look(text).kind ~= "move", "read as before: " .. text)
  end
end

-- The break of one thing, a journey without the grandmother, and one of them in another town ----
do
  local env, mira, jonas, lena, helga, climbing, gym
  local function setup()
    reset()
    lib.breaks = true
    mira, jonas = add("group", "person", "Mira Example", { role = "parent" }), add("group", "person", "Jonas Example", { role = "partner" })
    lena, helga = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Helga Example", { role = "grandparent" })
    climbing = add("group", "event", "Climbing", { date = "2026-12-10", time = "17:00", repeats = "weekly" }, lena)
    gym = add("group", "event", "Gym", { date = "2026-12-21", time = "19:00", repeats = "weekly" }, mira)
    add("note", "todo", "Pack the gym bag", { status = "open", due = "2026-12-28", repeats = "weekly" }, mira)
    add("note", "todo", "Clean the bathroom", { status = "open", due = "2026-12-26", repeats = "weekly" }, jonas)
    add("note", "todo", "Change the bedding", { status = "open", due = "2026-12-24", repeats = "biweekly", with = "in turns with Jonas" }, mira)
    add("group", "event", "Physio", { date = "2027-01-07", time = "09:30", repeats = "three_weekly" }, helga)
    env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  end
  local function rows(id)
    local out = {}
    for i, one in ipairs(FH.away.list(env, lib.group[id]).rows) do out[i] = (one.on and "+" or "-") .. one.row.name end
    return table.concat(out, ", ")
  end

  setup()
  local r = post({ op = "capture", text = "gym holiday 28 December to 10 January" })
  local holiday = r.undo.id
  eq(rows(holiday):match("^[^-]*"), "+Gym, +Pack the gym bag, ", "the gym and its bag, and no chore of the family")
  eq(r.offer.label, "Skip Gym and Pack the gym bag then", "in one tap")
  r = post(r.offer.op)
  eq(r.message, "Skipped from Mon 28 Dec to Sun 10 Jan: Gym and Pack the gym bag.", "said")
  eq(lib.group[gym].meta.called_off .. tostring(lib.group[climbing].meta.called_off), "2026-12-28, 2027-01-04nil", "and nothing else")
  eq(post({ op = "delete", carrier = "event", id = holiday }).message, "Removed gym holiday. Gym on Mon 28 Dec and 3 more are back.", "it comes back with the holiday")
  -- A name the hub has never heard of, where something is called that.
  setup()
  add("group", "event", "Bouldering course", { date = "2026-12-22", time = "17:00", repeats = "weekly" }, lena)
  r = post({ op = "capture", text = "bouldering course closed 28 December to 10 January" })
  eq(r.offer.label, "Skip Bouldering course then", "that one")
  local other = add("group", "event", "Bouldering holidays", { date = "2026-12-28", ends_on = "2027-01-10" })
  eq(rows(other):match("^[^-]*"), "+Bouldering course, ", "also without the course")
  other = add("group", "event", "Painters in the flat", { date = "2026-12-28", ends_on = "2027-01-10" })
  eq(rows(other):find("+", 1, true), nil, "what is no holiday and no journey starts with nothing ticked")
  other = add("group", "event", "Pool closed", { date = "2026-12-28", ends_on = "2027-01-10" })
  eq(rows(other):find("+", 1, true), nil, "nor does the break of something else")
  other = add("group", "event", "Winter holidays", { date = "2026-12-28", ends_on = "2027-01-10" })
  eq(rows(other):match("^[^-]*"), "+Bouldering course, +Climbing, ", "the holidays are what they were")

  -- Helga does not come along.
  setup()
  local trip = add("group", "trip", "Lake Holiday", { starts_on = "2027-01-05", ends_on = "2027-01-12" })
  eq(rows(trip):find("Physio", 1, true), nil, "and her physiotherapy is not asked about")
  truthy(rows(trip):find("+Climbing", 1, true) and rows(trip):find("+Clean the bathroom", 1, true), "theirs is ticked: " .. rows(trip))
  eq(post({ op = "capture", text = "Physio Helga 8 January 9:30" }).message:find("away that day", 1, true), nil, "nor is she away")
  truthy(post({ op = "capture", text = "Dentist Lena 8 January 9:30" }).message:find("You are away that day: Lake Holiday.", 1, true), "Lena is")

  -- A long list is named.
  local items = { "group:" .. climbing, "group:" .. gym }
  for i, name in ipairs({ "Water the ferns", "Dust the shelves", "Wash the car", "Sort the paper" }) do items[i + 2] = "note:" .. add("note", "todo", name, { status = "open", due = "2027-01-0" .. i + 5, repeats = "weekly" }, mira) end
  eq(post({ op = "away", id = trip, starts = "2027-01-05", ends = "2027-01-12", items = items }).message,
    "Skipped while you are away: Climbing, Dust the shelves, Gym, Sort the paper, Wash the car and Water the ferns.", "all of it")

  -- Jonas is in another town.
  setup()
  r = post({ op = "capture", text = "Jonas in Berlin 4 to 8 January" })
  eq(r.offer and r.offer.label, "Skip or give away what Jonas has then", "his things are offered")
  local berlin = r.undo.id
  eq(rows(berlin):gsub("^%-", ""), "Change the bedding", "his turn")
  eq(FH.away.list(env, lib.group[berlin]).rows[1].preset, mira, "which Mira could have")
  truthy(post({ op = "capture", text = "Jonas: water the ferns 7 January" }).message:find("Jonas is away that day: Jonas in Berlin.", 1, true), "said of a new job as well")
  eq(post({ op = "capture", text = "Mira: water the plants 7 January" }).message:find("away", 1, true), nil, "Mira is there")
  local data = { persons = { items = { lib.group[mira], lib.group[jonas], lib.group[lena], lib.group[helga] } }, events = { items = { lib.group[berlin], lib.group[climbing] } }, todos = { items = {} } }
  for _, note in pairs(lib.note) do if note.name == "Change the bedding" then data.todos.items[1] = note end end
  local marks = {}
  for _, at in ipairs(FH.hub.spread(FH.hub.agenda(TODAY, data, "2027-01-04", "2027-01-11"), env.people)) do
    if at.item.clashes then marks[#marks + 1] = at.item.date .. " " .. at.item.title .. ": " .. table.concat(at.item.clashes) end
  end
  eq(table.concat(marks, "; "), "2027-01-07 Change the bedding: Jonas in Berlin that day", "marked like on a trip, and nothing of the others")
  local people = env.people
  for name, sort in pairs({ ["Jonas in Berlin"] = "away", ["Jonas in the Alps"] = "away", ["jonas in berlin"] = "away", ["Jonas and Mira in Rome"] = "away", ["Jonas in bed"] = "nil", ["Jonas in meetings"] = "nil", ["Jonas in January"] = "nil",
    ["Jonas in school"] = "nil", ["Jonas exams in maths"] = "nil", ["Lena in Berlin"] = "nil", ["Climbing holiday"] = "one", ["Ski holiday"] = "away", ["Lunch break"] = "nil", ["Pool closed"] = "one" }) do
    eq(tostring(FH.away.sort_of(name, people, jonas)), sort, "what kind of days: " .. name)
  end

  -- The turns change from the round she looks at, and not before it.
  setup()
  local bedding = nil
  for id, note in pairs(lib.note) do if note.name == "Change the bedding" then bedding = id end end
  local function turns()
    local out = {}
    data.todos.items = {}
    for _, note in pairs(lib.note) do if note.name == "Change the bedding" then table.insert(data.todos.items, note) end end
    for _, item in ipairs(FH.hub.agenda(TODAY, data, TODAY, "2027-02-20")) do if item.carrier == "todo" then out[#out + 1] = item.date:sub(6) .. FH.hub.person_in(env, item.owner_id).short:sub(1, 1) end end
    return table.concat(out, " ")
  end
  eq(turns(), "12-24M 01-07J 01-21M 02-04J 02-18M", "as it is")
  r = post({ op = "move", rule = "todo_due", id = bedding, span = "every", first_on = "2027-01-07", only = "2027-01-07", person_id = tostring(mira), with = "in turns with Jonas" })
  eq(r.message, "Change the bedding: from Thu 7 Jan on Mira in turns with Jonas. What comes before that stays as it is.", "said")
  eq(turns(), "12-24M 01-07M 01-21J 02-04M 02-18J", "the round before keeps its turn")
  eq(post(r.undo).message .. turns(), "Undone.12-24M 01-07J 01-21M 02-04J 02-18M", "undone")
  eq(select(2, post({ op = "move", rule = "todo_due", id = bedding, span = "every", first_on = "2027-01-07", only = "2027-01-07", person_id = tostring(jonas), with = "in turns with Mira" })), 400, "that is how it is already")
end

-- Small things of what repeats: the bag moves along, and an end is said ---------------------------
do
  reset()
  local lena = add("group", "person", "Lena Example", { role = "child" })
  local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  local climbing = add("group", "event", "Climbing", { date = "2026-12-10", time = "17:00", repeats = "weekly" }, lena)
  local kit = add("note", "todo", "Pack the climbing kit", { status = "open", due = "2026-12-23", repeats = "weekly" }, lena)
  local r = post({ op = "move", rule = "event_date", id = climbing, only = "2026-12-24", date = "2026-12-25", span = "every" })
  eq(r.offer.label, "Move Pack the climbing kit too", "offered with the move for good")
  r = post(r.offer.op)
  eq(lib.note[kit].meta.due .. " " .. r.message, "2026-12-24 Pack the climbing kit: moved to Thu 24 Dec, from now on.", "a day before it, as ever")
  r = post({ op = "move", rule = "event_date", id = climbing, only = "2027-01-01", date = "2027-01-02", span = "once" })
  eq(r.offer.label, "Move Pack the climbing kit too", "for one time as well")
  r = post(r.offer.op)
  eq(r.message, "Pack the climbing kit: this time on Fri 1 Jan, instead of Thu 31 Dec.", "and only that time")
  eq(post({ op = "move", rule = "event_date", id = climbing, only = "2027-01-08", time = "18:00", span = "every" }).offer, nil, "nor for another hour")
  local moved = nil
  for id, row in pairs(lib.group) do if row.meta.round_of then moved = id end end
  r = post({ op = "from_now_on", rule = "event_date", id = moved })
  eq(r.offer and r.offer.label, "Move Pack the climbing kit too", "and when the one time stays like that")
  r = post(r.offer.op)
  eq(r.message, "Pack the climbing kit: moved to Fri 1 Jan, from Fri 1 Jan on.", "with the kit that was moved along")

  -- The menu pauses one series, also from a round that was moved.
  local function menu(row, carrier)
    local data = { persons = { items = { lib.group[lena] } }, events = { items = carrier == "event" and { row } or {} }, todos = { items = carrier == "todo" and { row } or {} } }
    return FH.hub.item_html(FH.hub.agenda(TODAY, data, TODAY, "2027-01-20")[1], env, "week")
  end
  local pausing = menu(lib.group[climbing], "event"):match('<details class="fh%-pause">.-</details>') or ""
  truthy(pausing:find('name="op" value="skip_until"', 1, true) or pausing:find("skip_until", 1, true), "an event: " .. pausing)
  truthy((menu(lib.note[kit], "todo"):match('<details class="fh%-pause">.-</details>') or ""):find("It goes on from", 1, true), "a to-do")
  local single = add("group", "event", "Dentist", { date = "2026-12-28" }, lena)
  eq(menu(lib.group[single], "event"):find("fh-pause", 1, true), nil, "nothing to pause in what comes once")
  local rowing = add("group", "event", "Rowing", { date = "2027-01-08", repeats = "weekly" }, lena)
  post({ op = "move", rule = "event_date", id = rowing, only = "2027-01-15", date = "2027-01-16", span = "once" })
  local other = nil
  for id, row in pairs(lib.group) do if row.meta.round == "2027-01-15" then other = id end end
  truthy(menu(lib.group[other], "event"):find("fh-pause", 1, true), "from the moved one too")
  eq(post({ op = "skip_until", rule = "event_date", id = rowing, from = "2027-01-16", date = "2027-01-25" }).message, "Rowing: not on Sat 16 Jan and Fri 22 Jan. It goes on Fri 29 Jan.", "it and what follows")

  -- Stopped: the rounds before the last one say when it ends.
  local judo = add("group", "event", "Judo", { date = "2026-12-23", repeats = "weekly", repeats_until = "2027-01-06" }, lena)
  local yoga = add("group", "event", "Yoga", { date = "2026-12-23", repeats = "weekly", repeats_until = "2027-06-30" }, lena)
  local function says(id)
    local out = {}
    for _, item in ipairs(FH.hub.agenda(TODAY, { persons = { items = { lib.group[lena] } }, events = { items = { lib.group[id] } } }, TODAY, "2027-01-08")) do
      out[#out + 1] = FH.hub.item_html(item, env, "week"):match("<span>(every [^<]*)</span>")
    end
    return table.concat(out, "; ")
  end
  eq(says(judo), "every Wed, until Wed 6 Jan; every Wed, until Wed 6 Jan; every Wed, for the last time", "until when")
  eq(says(yoga), "every Wed; every Wed; every Wed", "next summer is no news")

  -- Its earlier part ends, and the job does not.
  local litter = add("note", "todo", "Litter box", { status = "open", due = "2026-12-22", repeats = "weekly" }, lena)
  post({ op = "move", rule = "todo_due", id = litter, only = "2026-12-29", date = "2026-12-30", span = "every" })
  local first = nil
  for id, row in pairs(lib.note) do if row.name == "Litter box" and id ~= litter then first = id end end
  eq(post({ op = "done", rule = "todo_due", id = first, due = "2026-12-22" }).message, "Done: Litter box. Next time Wed 30 Dec.", "no last time")
end

-- One night of several, and what a day off leaves standing -----------------------------------------
do
  reset()
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-03" })
  local jonas = add("group", "person", "Jonas Example", { role = "parent" })
  add("group", "person", "Mira Example", { role = "parent" })
  local nights = add("group", "event", "Night shifts", { date = "2026-12-26", ends_on = "2026-12-28", time = "21:00" }, jonas)
  local late = add("group", "event", "Late shift", { date = TODAY, time = "13:30" }, jonas)
  local climbing = add("group", "event", "Climbing", { date = "2026-12-23", time = "17:00", repeats = "weekly" }, lena)
  local function at_nights() local m = lib.group[nights] and lib.group[nights].meta return m and m.date .. ">" .. tostring(m.ends_on) or "gone" end
  local r = post({ op = "capture", text = "Jonas night shift Saturday cancelled" })
  eq(r.message .. " " .. at_nights(), "Night shifts: not on Sat 26 Dec. The other days stay. 2026-12-27>2026-12-28", "only that one")
  post(r.undo)
  eq(at_nights(), "2026-12-26>2026-12-28", "and back")
  for _, text in ipairs({ "Jonas night shift Sunday cancelled", "Jonas nights Sunday cancelled" }) do
    r = post({ op = "capture", text = text })
    eq(r.message, "Night shifts: not on Sun 27 Dec. The other days stay.", text)
    post(r.undo)
  end
  r = post({ op = "capture", text = "Jonas nights cancelled" })
  eq(r.message .. " " .. at_nights(), "Removed Night shifts, Sat 26 Dec to Mon 28 Dec. gone", "all of them, and it says which")
  post(r.undo)
  for text, says in pairs({ ["Jonas off today"] = "Jonas off", ["Jonas sick today"] = "Jonas sick", ["Jonas not working today after all"] = "Jonas off" }) do
    r = post({ op = "capture", text = text })
    truthy(r.message:find("“" .. says .. "”", 1, true) and r.message:find("Late shift 13:30 is still there.", 1, true), text .. ": " .. r.message)
    eq(r.offer.label, "Take off Late shift 13:30", "one tap")
    local off = post(r.offer.op)
    eq(lib.group[late], nil, "it is gone: " .. off.message)
    eq(post(off.undo).message, "Back again.", "and one Undo")
    post(r.undo)
    for id, row in pairs(lib.group) do if row.name == "Late shift" then lib.group[id] = nil end end
    late = add("group", "event", "Late shift", { date = TODAY, time = "13:30" }, jonas)
    lib.calendar = lib.group
  end
  -- What an action writes it cannot read back on the host.
  lib.calendar = {}
  for id, row in pairs(lib.group) do lib.calendar[id] = row end

  -- What stands on that day is said, also of one part of a line.
  r = post({ op = "capture", text = "Lena climbing tomorrow" })
  eq(r.message:match("“Climbing”.*$") .. " " .. r.offer.label, "“Climbing” is there at 17:00 already. Remove the new one", "typed again without its time")
  post(r.undo)
  r = post({ op = "capture", text = "Lena climbing tomorrow, Mira picks her up 18:30" })
  truthy(r.message:find("“Mira picks up Lena” added for Lena, with Mira, Wed 23 Dec 18:30. “Climbing” is there at 17:00 already.", 1, true), "both parts on one day: " .. r.message)
  post(r.undo)

  r = post({ op = "capture", text = "Jonas nights Sunday" })
  eq(r.message:match("“Night shifts”.*$"), "“Night shifts” is there already.", "a shift by its short name")
  post(r.undo)

  -- Half past five is in the afternoon, near where it was.
  r = post({ op = "capture", text = "climbing starts at 5:30 from now on" })
  eq(lib.group[climbing].meta.time, "17:30", r.message)
  post(r.undo)
  eq(post({ op = "capture", text = "climbing moved to 6 tomorrow" }).message, "Climbing: this time on Wed 23 Dec 18:00.", "at six")
  local clinic = add("group", "event", "Eye clinic", { date = "2026-12-29", time = "10:00" })
  lib.calendar[clinic] = lib.group[clinic]
  local out = select(1, post({ op = "capture", text = "eye clinic postponed to January" }))
  eq(out.error, "Eye clinic, Tue 29 Dec 10:00: which day in January?", "a month is no day")
  -- On the Week page the day is given, and a number behind "chapter" is no hour.
  for text, want in pairs({ ["homework chapter 3"] = "homework chapter 3 nil", ["maths test unit 4"] = "maths test unit 4 nil", ["parents evening room 5"] = "parents evening room 5 nil", ["judo 4"] = "judo 16:00" }) do
    r = post({ op = "capture", text = text, day = "2026-12-28" })
    local made = lib.group[r.undo.id] or lib.note[r.undo.id]
    eq(made.name .. " " .. tostring(made.meta.time), want, text)
    post(r.undo)
  end
  truthy(post({ op = "capture", text = "wifi password is kitten42" }).message:find("Search finds it", 1, true), "where a note goes")
end

-- One shift in place of another, and what is off this week ------------------------------------------
do
  reset()
  local mira = add("group", "person", "Mira Example", { role = "parent" })
  local jonas = add("group", "person", "Jonas Example", { role = "partner" })
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-05" })
  local ME = { userId = 1, username = "mira" }
  lib.ask_all = true
  local function parse(text, more)
    local query, body = { text = text }, nil
    for k, v in pairs(more or {}) do query[k] = v end
    lib.calendar = lib.group
    A.parse({ query = query, principal = ME, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  add("group", "event", "Early shift", { date = "2026-12-20", time = "06:00", time_to = "14:00" }, jonas)
  local late = add("group", "event", "Late shift", { date = "2026-12-23", time = "13:30", time_to = "22:00" }, jonas)
  for _, text in ipairs({ "Jonas early shift instead of late tomorrow", "Jonas early tomorrow instead of late", "Jonas late shift changed to early", "late shift changed to early",
    "Jonas swaps late tomorrow for early", "Jonas swapped his late shift for an early one" }) do
    local read = parse(text)
    eq(read.kind .. " " .. read.title .. " " .. read.date .. " " .. read.hint, "event Jonas early shift 2026-12-23 In place of Late shift 13:30.", text)
  end
  local r = send({ op = "capture", text = "Jonas early shift instead of late tomorrow" })
  eq(lib.group[late], nil, "the late one is gone: " .. r.message)
  eq(r.offer.label, "At 06:00\226\128\14714:00, as last time", "its hours are one tap")
  send(r.undo)
  local back = nil
  for id, row in pairs(lib.group) do if row.name == "Late shift" then back = id end end
  truthy(back, "one Undo, and it is back")
  r = send({ op = "capture", text = "Jonas early shift tomorrow" })
  truthy(r.message:find("Late shift 13:30 is there on that day, too.", 1, true), "two shifts on a day: " .. r.message)
  r = send(r.offer.op)
  eq(tostring(lib.group[back]) .. " " .. r.message, "nil Late shift 13:30 is off.", "the other one goes with a tap")
  eq(r.offer.label, "At 06:00\226\128\14714:00, as last time", "and the hours are asked then")
  r = post({ op = "in_place", gone = { op = "undo_all", ops = {} } }, ME)
  truthy(r.error, "nothing else is done by it")

  -- The names of a German roster.
  local kind_of, people = FH.asks.shift_kind, { { id = jonas, name = "Jonas Example", short = "Jonas" } }
  for title, want in pairs({ ["Frühdienst"] = "earl", ["Frühschicht Jonas"] = "earl", ["Spätdienst"] = "late", ["Spät-Schicht"] = "late", ["Jonas spät"] = "late", ["SPÄTDIENST"] = "late", ["Nachtdienst"] = "night", ["Nachtschichten"] = "night", ["Nachtwache"] = "night", ["Jonas Nacht"] = "night",
    ["Early shift"] = "earl", ["Jonas nights"] = "night", ["Frühstück"] = "", ["Jonas Frühstück"] = "", ["Nachtisch"] = "", ["Dienst"] = "", ["Früh"] = "", ["Spät ins Bett"] = "", ["Late"] = "" }) do
    eq(kind_of(title, people) or "", want, "the shift in “" .. title .. "”")
  end
  eq(tostring(kind_of("Früh", people, true)) .. " " .. tostring(kind_of("Late", people, true)) .. " " .. tostring(kind_of("Frühstück", people, true)) .. " " .. tostring(kind_of("Late form", people, true)), "earl late nil nil", "one word will do for what is a shift in any case")
  local env = { tax = tax, today = TODAY, people = people, me = ME }
  local spaet = add("group", "event", "Spätdienst", { date = "2026-12-19", time = "14:15", time_to = "22:15", kind = "shift" }, jonas)
  for id, row in pairs(lib.group) do if row.name == "Late shift" then lib.group[id] = nil end end
  local at = FH.asks.last_hours("Late shift", jonas, env)
  eq(at and at.time .. " " .. at.time_to, "14:15 22:15", "his last one is found by its German name")
  at = FH.asks.last_hours("Spätschicht", jonas, env)
  eq(at and at.time, "14:15", "and by another of them")
  eq(FH.asks.last_hours("Spätschicht", lena, env), nil, "not that of somebody else")
  eq(FH.asks.last_hours("Spätschicht", jonas, env, spaet), nil, "nor its own")
  lib.group[spaet].name = "Spät"
  at = FH.asks.last_hours("Spät", jonas, env, nil, true)
  eq(at and at.time, "14:15", "as the roster calls it")
  eq(FH.asks.shift_hours({ kind = "event", title = "Spätdienst", date = "2026-12-24", ends_on = "2026-12-26", person_id = jonas }, env, 0), nil, "a block of them is not asked about")
  eq(FH.asks.shift_hours({ kind = "event", title = "Spätdienst", date = "2026-12-24", person_id = jonas }, env, 0).offer.label, "At 14:15\226\128\14722:15, as last time", "and one day is, as in the box")
  lib.group[spaet].meta.date = "2026-12-29"
  lib.calendar = lib.group
  local there = FH.asks.shift_there({ kind = "event", title = "Früh", event_kind = "shift", date = "2026-12-29", person_id = jonas }, env)
  eq(there and there.label .. " " .. there.op.op, "Spät 14:15 delete", "an early one is in the place of the late one")
  there = FH.asks.shift_there({ kind = "event", title = "off", date = "2026-12-29", person_id = jonas }, env)
  eq(there and there.label, "Spät 14:15", "and “Jonas off” finds it")
  lib.group[spaet] = nil

  -- What it is called and when says that it is there already, and "für" and "mit" say nothing.
  local talk = add("group", "event", "Gespräch mit der Schule für Lena", { date = "2026-12-29", time = "16:00" })
  for title, want in pairs({ ["Kuchen für das Fest mit Oma"] = false, ["Termin bei der Bank"] = false, ["Schule: Gespräch"] = talk }) do
    lib.calendar = lib.group
    local item = FH.asks.double({ kind = "event", title = title, date = "2026-12-29", time = "16:00" }, env)
    eq(item and item.id or false, want, title)
  end
  lib.group[talk] = nil

  -- The row of a person: a shift, as behind the name.
  for text, want in pairs({ early = "event early shift", Late = "event Late shift", night = "event night shift", free = "event off", work = "event work shift", ["early every weekday"] = "event early shift",
    ["late for school"] = "todo late for school", ["work on the shelf"] = "todo work on the shelf", ["early 6-14"] = "event early shift" }) do
    local read = parse(text, { day = "2026-12-25", cell = tostring(jonas) })
    eq(read.kind .. " " .. read.title, want, "in his row: " .. text)
  end

  -- This week, postponed, and what is not there.
  local climbing = add("group", "event", "Climbing", { date = "2026-12-10", time = "17:00", repeats = "weekly" }, lena)
  add("group", "event", "Eye clinic", { date = "2026-12-28", time = "10:00" }, lena)
  for _, text in ipairs({ "climbing cancelled this week", "no climbing this week", "Lena skips climbing on Thursday", "Lena is missing climbing Thursday" }) do
    eq(parse(text).says, "Skip Climbing, Thu 24 Dec 17:00, only this time", text)
  end
  eq(parse("eye clinic cancelled this week").kind, "todo", "next week's is not meant")
  local seen = parse("climbing starts at 17:30 from now on")
  eq(seen.says, "Move Climbing: Thu 24 Dec 17:00 \226\134\146 Thu 24 Dec 17:30, from then on", "all that are to come")
  send({ op = "capture", text = "climbing starts at 17:30 from now on" })
  local times = {}
  for _, item in ipairs(FH.hub.agenda(TODAY, { events = { items = (function() local out = {} for _, row in pairs(lib.group) do if row.name == "Climbing" then out[#out + 1] = row end end return out end)() } }, TODAY, "2027-01-08")) do times[#times + 1] = item.time end
  eq(table.concat(times, " "), "17:30 17:30 17:30", "on each of them")
  local count = 0
  for _ in pairs(lib.note) do count = count + 1 end
  local asked = send({ op = "capture", text = "eye clinic postponed" })
  eq(asked.offer.choices[1].label, "Take it off the calendar", "Enter asks: " .. tostring(asked.error))
  for _ in pairs(lib.note) do count = count - 1 end
  eq(count, 0, "and writes nothing")
  eq(parse("Theo swimming cancelled").hint, "Nothing called that was found on the calendar.", "and says what it did not find")
  seen = parse("haircut Lena moved from Friday to Monday")
  eq(seen.date .. " " .. seen.title .. " " .. tostring(seen.also), "2026-12-28 haircut Lena nil", "one entry, on the new day")
  eq(climbing > 0 and mira > 0, true, "people and series")
end

-- Whoever is not there for it: ill, in hospital, at somebody's, for one day too ----------------
do
  local env, lena, theo, jonas, climbing
  local function setup()
    reset()
    lib.breaks = true
    add("group", "person", "Mira Example", { role = "parent" })
    jonas = add("group", "person", "Jonas Example", { role = "partner" })
    lena, theo = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
    add("group", "person", "Helga Example", { role = "grandparent", called = "grandma" })
    climbing = add("group", "event", "Climbing", { date = "2026-12-01", time = "17:00", repeats = "weekly" }, lena)
    add("group", "event", "Football", { date = "2026-12-02", repeats = "weekly" }, theo)
    add("note", "todo", "Tidy the toys", { status = "open", due = TODAY, repeats = "daily", with = "in turns with Theo" }, lena)
    add("note", "todo", "Lay the table", { status = "open", due = "2026-12-26", repeats = "weekly" }, theo)
    add("note", "todo", "Vacuum", { status = "open", due = "2026-12-23", repeats = "weekly" }, jonas)
    env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  end
  -- What is offered, and what the box behind it holds.
  local function offered(text)
    setup()
    local r = post({ op = "capture", text = text })
    if not r.offer or not r.offer.op or r.offer.op.op ~= "away_page" then return "-" end
    local out = {}
    for i, one in ipairs(FH.away.list(env, lib.group[r.offer.op.id]).rows) do out[i] = (one.on and "+" or "-") .. one.row.name end
    return r.offer.label:match(" what (.*) then$") .. ": " .. table.concat(out, ", ")
  end
  for text, box in pairs({
    ["Lena sick until Friday"] = "Lena has: +Climbing, -Tidy the toys",
    ["Lena sick today"] = "Lena has: +Climbing, -Tidy the toys",
    ["Theo at grandma's Thursday to Saturday"] = "Theo has: -Tidy the toys, -Lay the table",
    ["kids at grandma Friday to Sunday"] = "Lena and Theo have: -Tidy the toys, -Lay the table",
    ["Theo away tomorrow"] = "Theo has: +Football, -Tidy the toys",
    ["Theo class trip tomorrow 8:00"] = "Theo has: +Football, -Tidy the toys",
    ["Jonas in hospital tomorrow"] = "Jonas has: -Vacuum",
    ["Lena stays at Emma's tomorrow"] = "-", -- Nothing of hers repeats then.
    ["Lena ski camp 4 to 8 January"] = "Lena has: +Climbing, -Tidy the toys",
    ["everybody sick until Friday"] = "repeats: +Climbing, +Football, -Tidy the toys, -Vacuum",
    ["Theo at Emma's tomorrow 15:00"] = "-", ["party at Emma's tomorrow Theo"] = "-", ["Theo away game tomorrow 10:00"] = "-",
    ["Theo boat trip tomorrow 14:00 to 16:00"] = "-", ["Theo trip meeting tomorrow 19:00"] = "-", ["Theo's teacher sick tomorrow"] = "-",
    ["Theo at the dentist tomorrow"] = "-", ["Theo camp fee tomorrow"] = "-",
  }) do eq((offered(text):gsub("Theo and Lena", "Lena and Theo")), box, text) end

  -- On the Week page it is a box of its own, also for the one day, and nothing for one who has nothing then.
  setup()
  local ill = add("group", "event", "Lena sick", { date = TODAY }, lena)
  local quiet = add("group", "event", "Jonas away", { date = "2026-12-24" }, jonas)
  local function week() return FH.away.week_html({ env = env, monday = "2026-12-21", data = { events = { items = { lib.group[ill], lib.group[quiet], lib.group[climbing] } } } }) end
  local html = week()
  truthy(html:find('id="away-' .. ill .. '"', 1, true) and html:find("Skip or give away what Lena has then", 1, true), "Lena's")
  eq(html:find("Jonas away", 1, true), nil, "and no empty box for Jonas")
  local r = post({ op = "away", carrier = "event", id = ill, starts = TODAY, ends = TODAY, items = { "group:" .. climbing } })
  eq(r.message, "Skipped on Tue 22 Dec: Climbing.", "saved")
  eq(post({ op = "delete", carrier = "event", id = ill }).message, "Removed Lena sick. Climbing on Tue 22 Dec is back.", "and back when she is well")

  -- On Today the way there stands on the row, and only where it leads to something.
  ill = add("group", "event", "Lena sick", { date = TODAY }, lena)
  local todos = {}
  for _, row in pairs(lib.note) do todos[#todos + 1] = row end
  FH.hub.leave_away(env, { trips = { items = {} }, events = { items = { lib.group[ill], lib.group[quiet], lib.group[climbing] } }, todos = { items = todos } })
  local function link(id, date) return FH.away.link(env, { rule = "event_date", id = id, title = lib.group[id].name, owner_id = lib.group[id].ownerId, date = date }, "today") end
  truthy((link(ill, TODAY) or ""):find("what Lena has then", 1, true), "for Lena")
  eq(link(quiet, "2026-12-24"), nil, "not for Jonas")
  local free = {}
  for i, p in ipairs(FH.away.takers(env, TODAY)) do free[i] = p.short end
  eq(FH.util.contains(free, "Lena"), false, "nobody gives her a job today")
  -- And what she has all the same says so.
  lib.calendar = lib.group
  local said = post({ op = "capture", text = "Lena: feed the fish today" }).message
  lib.calendar = nil
  truthy(said:find("Lena sick today.", 1, true), said)
end

-- A pause says until when, and can be ended early ----------------------------------------------
do
  local env, lena, theo, cat, football, friday, kit
  local function setup()
    reset()
    lena, theo = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
    cat = add("note", "todo", "Brush the cat", { status = "open", due = TODAY, repeats = "daily", with = "in turns with Theo" }, lena)
    football = add("group", "event", "Football", { date = "2026-12-02", time = "16:00", repeats = "weekly" }, theo)
    friday = add("group", "event", "Football", { date = "2026-12-04", time = "16:00", repeats = "weekly" }, theo)
    kit = add("note", "todo", "Pack the football kit", { status = "open", due = "2026-12-23", repeats = "weekly" }, theo)
    env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  end
  local function state()
    local out = {}
    for _, kind in ipairs({ "note", "group" }) do for id, row in pairs(lib[kind]) do out[#out + 1] = kind .. id .. row.name .. tostring(row.ownerId) .. FH.json.encode(row.meta) end end
    table.sort(out)
    return table.concat(out, "\n")
  end
  -- What a round that is off says on the Week page, and its buttons.
  local function said(rule, id, dates)
    local kind = rule == "todo_due" and "note" or "group"
    local text, back = FH.week.pause_html({ row = lib[kind][id], rule = rule }, dates[#dates], dates, env, { events = { items = { lib.group[football] } }, todos = { items = {} } })
    local names = {}
    for label in back:gmatch(">([^<]+)</button>") do names[#names + 1] = label end
    return tostring(text) .. ": " .. table.concat(names, ", ")
  end

  setup()
  post({ op = "skip_until", rule = "todo_due", id = cat, date = "2027-01-20" })
  local paused = state()
  eq(said("todo_due", cat, { "2026-12-22", "2026-12-23", "2026-12-24" }), "paused until Wed 20 Jan: Do it on these days, Go on now", "until when, and both ways back")
  -- The way it was: these days are back, and the pause goes on after them.
  local r = post({ op = "put_back", rule = "todo_due", id = cat, dates = { "2026-12-22", "2026-12-23" } })
  eq(lib.note[cat].meta.due .. " " .. said("todo_due", cat, { "2026-12-24" }), "2026-12-22 paused until Wed 20 Jan: Do it on Thu 24 Dec, Go on now", "the rest is still off")
  post(r.undo)
  r = post({ op = "end_pause", rule = "todo_due", id = cat, date = "2026-12-24" })
  eq(r.message, "Brush the cat: the pause is over. Next time Tue 22 Dec.", "ended, from today on")
  eq(lib.note[cat].meta.due .. tostring(lib.note[cat].meta.skips) .. tostring(lib.note[cat].meta.called_off) .. lib.note[cat].ownerId, "2026-12-22nilnil" .. lena, "all of it, and it is whose it was")
  eq(post(r.undo).message .. state(), "Undone." .. paused, "one undo")
  eq(select(2, post({ op = "end_pause", rule = "todo_due", id = cat, date = "2027-02-01" })), 400, "there is none in February")

  -- A lesson every week, its Friday and its kit: each of them is offered.
  setup()
  post({ op = "skip_until", rule = "event_date", id = football, date = "2027-03-01", also = { friday } })
  post({ op = "skip_until", rule = "todo_due", id = kit, date = "2027-03-01" })
  eq(said("event_date", football, { "2026-12-30" }), "paused until Wed 3 Mar: It takes place on Wed 30 Dec, Go on from Wed 30 Dec", "of a round in the middle")
  r = post({ op = "end_pause", rule = "event_date", id = football, date = "2026-12-30" })
  eq(r.message .. tostring(lib.group[football].meta.skips), "Football: the pause is over. Next time Wed 23 Dec.nil", "with the one before it")
  local labels = {}
  for i, one in ipairs(r.offer.choices) do labels[i] = one.label end
  table.sort(labels)
  eq(table.concat(labels, ", "), "Also Pack the football kit, Only Wednesdays", "its Friday comes back with it, unless she says so")
  eq(tostring(lib.group[friday].meta.skips), "nil", "it is one lesson")
  post(r.offer.choices[1].op)
  truthy(lib.group[friday].meta.skips, "only that one")
  post(r.offer.choices[2].op)
  eq(tostring(lib.note[kit].meta.skips) .. lib.note[kit].meta.due, "nil2026-12-23", "in one tap")

  -- Skipped once is skipped once; and a round that takes place in between ends a pause.
  setup()
  post({ op = "skip", rule = "event_date", id = football, date = "2026-12-23" })
  eq(said("event_date", football, { "2026-12-23" }), "nil: Put back", "no pause")
  post({ op = "skip", rule = "event_date", id = football, date = "2027-01-06" })
  eq(said("event_date", football, { "2026-12-23" }), "nil: Put back", "nor two with one between them")
  post({ op = "skip", rule = "event_date", id = football, date = "2026-12-30" })
  eq(said("event_date", football, { "2027-01-06" }), "paused until Wed 13 Jan: It takes place on Wed 6 Jan, Go on from Wed 6 Jan", "three in a row are one")

  -- One that was put on another day takes place there, and the pause is over by then.
  setup()
  post({ op = "skip_until", rule = "event_date", id = football, date = "2027-01-13" })
  post({ op = "move", rule = "event_date", id = football, only = "2027-01-13", date = "2027-01-14", span = "once" })
  eq(said("event_date", football, { "2026-12-30" }), "paused until Thu 14 Jan: It takes place on Wed 30 Dec, Go on from Wed 30 Dec", "until the one that was moved")

  -- Changed "from now on" in the middle, it is in two parts and one pause.
  setup()
  post({ op = "move", rule = "event_date", id = football, only = "2027-01-06", time = "17:00", span = "every" })
  local before = state()
  post({ op = "skip_until", rule = "event_date", id = football, date = "2027-02-01" })
  post({ op = "end_pause", rule = "event_date", id = football, date = "2026-12-23" })
  eq((state()), before, "both parts are back")
end

-- What comes every day lapses at midnight, and the turns go on ----------------------------------
do
  local env, lena, theo, mira, toys
  local function setup(more)
    reset()
    mira = add("group", "person", "Mira Example", { role = "parent" })
    lena, theo = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
    -- Three days ago it was Lena's turn, and nobody has ticked it since.
    local meta = { status = "open", due = "2026-12-19", repeats = "daily", with = "in turns with Theo" }
    for k, v in pairs(more or {}) do meta[k] = v end
    toys = add("note", "todo", "Tidy the toys", meta, lena)
    env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  end
  local function data(id) return { persons = { items = { lib.group[mira], lib.group[lena], lib.group[theo] } }, todos = { items = { lib.note[id or toys] } } } end
  -- The days of it as the pages show them: day, whose, and what is said of a missed one.
  local function days(id, today, to)
    local out = {}
    for _, item in ipairs(FH.hub.agenda(today or TODAY, data(id), today or TODAY, to or "2026-12-25")) do
      local who = FH.hub.person_in(env, item.owner_id)
      out[#out + 1] = item.date:sub(9) .. (who and who.short:sub(1, 1) or "-") .. (item.late and "!" or "") .. (item.missed and " (" .. FH.hub.missed_text(item, today or TODAY) .. ")" or "")
    end
    return table.concat(out, " ")
  end
  local function row() return lib.note[toys].meta.due .. " " .. FH.hub.person_in(env, lib.note[toys].ownerId).short .. " " .. lib.note[toys].meta.with end

  setup()
  eq(days(), "22T (not ticked yesterday) 23L 24T", "today's is Theo's, tomorrow's Lena's, and nothing is late")
  eq(row(), "2026-12-19 Lena in turns with Theo", "a look at it writes nothing")
  local model = FH.hub.model(tax, TODAY, data(), {})
  eq(#model.overdue .. " " .. model.coming[1].date, "0 2026-12-22", "nor is it overdue anywhere")
  eq(#FH.hub.agenda(TODAY, data(), "2026-12-14", "2026-12-21"), 0, "last week has nothing left of it")
  local html = FH.hub.item_html(FH.hub.agenda(TODAY, data(), TODAY, "2026-12-23")[1], env, "today")
  truthy(html:find("<span>not ticked yesterday</span>", 1, true) and not html:find("fh-due--overdue", 1, true), "said quietly")
  truthy(html:find(">It was done yesterday</button>", 1, true) and not html:find("what was missed", 1, true), "with the way to say that it was done")

  -- Ticked: today's, by a page that knows it, by one left open overnight, and by the page of the to-do.
  for _, due in ipairs({ TODAY, "2026-12-21", "2026-12-19" }) do
    setup()
    local r = post({ op = "done", rule = "todo_due", id = toys, due = due })
    eq(r.message .. " " .. row() .. " / " .. lib.note[toys].meta.rounds, "Done: Tidy the toys. Next: Lena, Wed 23 Dec. 2026-12-23 Lena in turns with Theo / 2026-12-22 Theo Example", "today's is done, " .. due)
    eq(post({ op = "done", rule = "todo_due", id = toys, due = due }).message, "Tidy the toys was ticked off already.", "once")
    post(r.undo)
    eq(row() .. tostring(lib.note[toys].meta.rounds), "2026-12-22 Theo in turns with Lenanil", "opened again, it is Theo's of today")
  end

  -- Yesterday's was done, and only not ticked: it was Lena's, and today's is still Theo's.
  setup()
  local r = post({ op = "done", rule = "todo_due", id = toys, due = "2026-12-21", on = "2026-12-21" })
  eq(r.message .. " " .. row() .. " / " .. lib.note[toys].meta.rounds, "Tidy the toys: done on Mon 21 Dec. Today's is still to do. 2026-12-22 Theo in turns with Lena / 2026-12-21 Lena Example", "written down")
  eq(days(), "22T 23L 24T", "and no word of it any more")
  eq(post({ op = "done", rule = "todo_due", id = toys, due = "2026-12-21", on = "2026-12-21" }).message, "Tidy the toys was ticked off already on Mon 21 Dec.", "once")
  post(r.undo)
  eq(tostring(lib.note[toys].meta.rounds) .. tostring(lib.note[toys].meta.done_on), "nilnil", "undone")
  setup()
  r = post({ op = "done", rule = "todo_due", id = toys, due = "2026-12-21", days_ago = 1 })
  eq(r.message, "Tidy the toys: done on Mon 21 Dec. Today's is still to do.", "ticked yesterday without a line, and sent today")
  -- Sent late, after somebody has ticked today's.
  post({ op = "done", rule = "todo_due", id = toys, due = TODAY })
  post({ op = "done", rule = "todo_due", id = toys, due = "2026-12-21", on = "2026-12-21" })
  eq(lib.note[toys].meta.rounds .. " " .. lib.note[toys].meta.done_on .. " " .. row(), "2026-12-22 Theo Example, 2026-12-21 Lena Example 2026-12-22 2026-12-23 Lena in turns with Theo", "in their order, and the next is tomorrow's as before")

  -- Whatever else is done to it, the day and the turn it stands on by now are written with it.
  setup()
  post({ op = "move", rule = "todo_due", id = toys, name = "Tidy up" })
  eq(row(), "2026-12-22 Theo in turns with Lena", "a new name")
  setup()
  r = post({ op = "one_day", rule = "todo_due", id = toys, date = TODAY, to = "skip" })
  eq(r.message .. " " .. row(), "Tidy the toys: skipped. Next time Wed 23 Dec, Lena's turn. 2026-12-23 Lena in turns with Theo", "today is skipped")
  setup()
  post({ op = "skip_until", rule = "todo_due", id = toys, date = "2027-01-01" })
  eq(row(), "2027-01-01 Theo in turns with Lena", "paused, and everybody keeps the days they had")
  setup()
  post({ op = "one_day", rule = "todo_due", id = toys, date = TODAY, to = tostring(mira) })
  eq(days(), "22M 23L 24T", "given away for today")

  -- Of what somebody else had for once, the next is as usual again.
  setup({ usually = "Lena Example", with = "" })
  lib.note[toys].ownerId = mira
  eq(days(), "22L (not ticked yesterday) 23L 24L", "Lena's again")

  -- Medicine for some days: its last day stays its last day, and after it nothing is left over.
  setup({ due = "2026-12-20", repeats_until = "2026-12-23", with = "" })
  eq(days(), "22L (not ticked yesterday) 23L", "two are left")
  setup({ due = "2026-12-20", repeats_until = "2026-12-21", with = "" })
  eq(days(), "", "none is left, and none is late")
  eq(#FH.hub.model(tax, TODAY, data(), {}).overdue, 0, "nor overdue")
  eq(post({ op = "done", rule = "todo_due", id = toys, due = "2026-12-20" }).message, "Done: Tidy the toys. That was the last time.", "its page can still end it")

  -- School days: Friday's is over at the weekend, and the next is Monday's.
  setup({ repeats = "weekdays", due = "2026-12-25" })
  eq(days(toys, "2026-12-27", "2026-12-30"), "28T (not ticked last Fri) 29L", "over the weekend")
  -- Nobody ticks the cat: that is no news after a week. A skipped day was not missed either.
  setup({ due = "2026-12-01" })
  eq(days(), "22T 23L 24T", "nothing is said")
  setup({ skips = "2026-12-21" })
  eq(days(), "22T (not ticked last Sun) 23L 24T", "Sunday was the last one")

  -- "Late" stays for the rest.
  setup({ repeats = "weekly", due = "2026-12-20" })
  eq(days(), "22L!", "what comes every week")
  setup({ repeats = "third_day" })
  eq(days(), "22L!", "and every third day, which is counted from the day it is done")
end

-- What the pages say of a round that somebody else has, of a day away, and of what was skipped for a trip ----
do
  reset()
  lib.breaks = true
  local mira = add("group", "person", "Mira Example", { role = "parent" })
  local lena, theo = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local helga = add("group", "person", "Helga Example", { role = "grandparent" })
  local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  local function data()
    local out = { persons = { items = {} }, events = { items = {} }, todos = { items = {} }, trips = { items = {} } }
    for _, row in pairs(lib.group) do
      local key = row.categoryId == tax.groups.person and "persons" or row.categoryId == tax.groups.trip and "trips" or "events"
      table.insert(out[key].items, row)
    end
    for _, row in pairs(lib.note) do table.insert(out.todos.items, row) end
    return out
  end
  -- The row of an entry on a day, as text.
  local function shown(title, date)
    local spread = FH.hub.spread(FH.hub.agenda(TODAY, data(), date, FH.dates.add(date, 1)), env.people)
    for _, at in ipairs(spread) do if at.item.title == title then return (FH.hub.item_html(at.item, env, "week"):gsub("<details.->.-</details>", ""):gsub("<[^>]+>", " "):gsub("%s+", " ")) end end
    return ""
  end

  -- Away for some days: the lesson says so as the chore does, also one without an hour.
  local football = add("group", "event", "Football", { date = "2026-12-23", repeats = "weekly" }, theo)
  local table_job = add("note", "todo", "Lay the table", { status = "open", due = "2026-12-23", repeats = "weekly" }, theo)
  local away = add("group", "event", "Theo away", { date = TODAY, ends_on = "2026-12-24" }, theo)
  for _, name in ipairs({ "Football", "Lay the table" }) do truthy(shown(name, "2026-12-23"):find("Theo away that day", 1, true), name .. ": " .. shown(name, "2026-12-23")) end
  -- A birthday is none of these.
  local party = add("group", "event", "Name day", { date = "2020-12-23", repeats = "yearly" }, theo)
  truthy(not (shown("Name day", "2026-12-23"):find("that day", 1, true)), "what comes once a year is nowhere")
  lib.group[away], lib.group[party] = nil, nil

  -- Given away: instead of whom, as a copy of a later round, and as the one that is due.
  post({ op = "move", rule = "todo_due", id = table_job, only = "2026-12-30", span = "once", person_id = tostring(lena) })
  truthy(shown("Lay the table", "2026-12-30"):find("instead of Theo", 1, true), "a later round: " .. shown("Lay the table", "2026-12-30"))
  truthy(not (shown("Lay the table", "2026-12-30"):find("changed this time", 1, true)), "and not only that it was changed")
  post({ op = "move", rule = "todo_due", id = table_job, person_id = tostring(lena) })
  truthy(shown("Lay the table", "2026-12-23"):find("instead of Theo this time", 1, true), "the one that is due: " .. shown("Lay the table", "2026-12-23"))
  truthy(not (shown("Lay the table", "2027-01-06"):find("instead of", 1, true)), "the one after it is Theo's")
  local cat = add("note", "todo", "Feed the cat", { status = "open", due = "2026-12-23", repeats = "daily" }, theo)
  add("note", "todo", "Feed the cat", { status = "open", due = TODAY, repeats = "daily", repeats_until = TODAY, round_of = cat, round = TODAY }, lena)
  truthy(shown("Feed the cat", TODAY):find(" instead of Theo", 1, true) and not shown("Feed the cat", TODAY):find("every day", 1, true), "one day: " .. shown("Feed the cat", TODAY))
  -- Another hour is still a change and nobody's place.
  post({ op = "move", rule = "event_date", id = football, only = "2026-12-23", span = "once", time = "15:00" })
  truthy(not (shown("Football", "2026-12-23"):find("instead of", 1, true)), "another hour")
  post({ op = "move", rule = "event_date", id = football, span = "every", with = "Mira" })
  post({ op = "move", rule = "event_date", id = football, only = "2026-12-30", span = "once", with = "Helga" })
  truthy(shown("Football", "2026-12-30"):find("instead of Mira", 1, true), "who takes him: " .. shown("Football", "2026-12-30"))

  -- Done today: whose turn it was, and who ticked it.
  local function done(meta, owner)
    local html = FH.hub.done_list({ { id = 1, name = "Dishes", ownerId = owner, meta = meta } }, env, { [lena] = { name = "Lena Example", kind = "persons" }, [theo] = { name = "Theo Example", kind = "persons" } })
    return html:match('fh%-item__meta">(.-)</span>')
  end
  eq(done({ status = "open", repeats = "daily", done_on = TODAY, done_by = "Mira Example", rounds = "2026-12-22 Lena Example, 2026-12-21 Theo Example" }, theo), "Lena, ticked by Mira", "it was Lena's turn, and is Theo's by now")
  eq(done({ status = "open", repeats = "daily", done_on = TODAY, done_by = "Lena Example", rounds = "2026-12-22 Lena Example" }, theo), "Lena", "by herself")
  eq(done({ status = "done", done_on = TODAY, done_by = "Mira Example" }, theo), "Theo, ticked by Mira", "a single one")
  eq(done({ status = "done", done_on = TODAY, done_by = "Mira Example" }), "Mira", "nobody's: who did it")

  -- Under Helga's days stands nothing of what the others skipped for theirs.
  lib.group, lib.note = { [mira] = lib.group[mira], [lena] = lib.group[lena], [theo] = lib.group[theo], [helga] = lib.group[helga] }, {}
  add("group", "event", "Swimming", { date = "2026-12-15", repeats = "weekly", skips = "2026-12-29", called_off = "2026-12-29" }, lena)
  add("group", "event", "Choir", { date = "2026-12-16", repeats = "weekly", skips = "2026-12-30", called_off = "2026-12-30" }, helga)
  add("note", "todo", "Water the plants", { status = "open", due = "2026-12-23", repeats = "weekly", skips = "2026-12-30", called_off = "2026-12-30" }, lena)
  local journey = add("group", "event", "Helga away", { date = "2026-12-28", ends_on = "2026-12-31" }, helga)
  eq(table.concat(FH.away.list(env, lib.group[journey]).off, ", "), "Choir", "only hers")
  journey = add("group", "event", "Lena away", { date = "2026-12-28", ends_on = "2026-12-31" }, lena)
  eq(table.concat(FH.away.list(env, lib.group[journey]).off, ", "), "Swimming, Water the plants", "and Lena's under Lena's")
  -- "Spaghetti" may be what there is tonight --------------------------------------------------
  local r = A.OPS.capture({ text = "spaghetti", touched = "" }, env)
  eq(r.offer.label .. " " .. r.offer.op.op .. " " .. r.offer.op.run.kind, "Make it tonight's dinner instead dinner", "offered beside whose job it is")
  eq(A.OPS[r.offer.op.op](r.offer.op, env).message:match("^Dinner on [^:]+: spaghetti"), "Dinner on Tue 22 Dec: spaghetti", "and one tap plans it")
end

-- Lines about what is there already and comes again (src/38-from-now-on.lua) ------------------------
do
  reset()
  lib.breaks, lib.ask_all = true, true
  local mira = add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" })
  local jonas = add("group", "person", "Jonas Example", { role = "partner", birthday = "1983-03-14" })
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local judo = add("group", "event", "Judo", { date = "2026-12-04", time = "16:00", repeats = "weekly" }, theo)
  local climbing = add("group", "event", "Climbing", { date = "2026-12-03", time = "17:00", repeats = "weekly" }, lena)
  local bins = add("note", "todo", "Take the bins out", { status = "open", due = "2026-12-23", repeats = "weekly", with = "in turns with Lena" }, mira)
  local litter = add("note", "todo", "Clean the litter box", { status = "open", due = TODAY, repeats = "daily" }, mira)
  add("group", "event", "School holidays", { date = "2026-12-21", ends_on = "2027-01-06" })
  local ME = { userId = 1, username = "mira", role = "editor" }
  local function calendar() lib.calendar = {} for id, row in pairs(lib.group) do lib.calendar[id] = row end end
  local function parse(text)
    local body = nil
    calendar()
    A.parse({ query = { text = text }, principal = ME, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op) calendar() return post(op, ME) end
  -- What Add does with a line, and that Undo takes all of it back.
  local function does(text, check, what)
    local r = send({ op = "capture", text = text })
    check(r)
    truthy(r.undo, what .. ": " .. tostring(r.error))
    send(r.undo)
    return r
  end

  -- The time or the day, from now on.
  eq(parse("judo at 17:00 from now on").says, "Move Judo: Fri 25 Dec 16:00 → Fri 25 Dec 17:00, from then on", "the preview")
  does("judo at 17:00 from now on", function() eq(lib.group[judo].meta.time .. " " .. lib.group[judo].meta.date, "17:00 2026-12-25", "from the next one") end, "a new time")
  eq(lib.group[judo].meta.time, "16:00", "and undone")
  eq(parse("judo at 4:30 from now on").says, "Move Judo: Fri 25 Dec 16:00 → Fri 25 Dec 16:30, from then on", "half past four is in the afternoon")
  does("climbing on Wednesdays from now on", function() eq(lib.group[climbing].meta.date, "2026-12-23", "Wednesdays") end, "a new day")
  local same, status = send({ op = "capture", text = "judo at 16:00 from now on" })
  eq(status .. " " .. same.error, "400 Judo is down for Fri 25 Dec 16:00 already.", "it is at that time already")

  -- Its end.
  for _, line in ipairs({ "no more climbing after 4 Feb", "stop climbing after 4 Feb", "Lena stops climbing after 4 February", "last climbing 4 Feb", "climbing ends 4 Feb" }) do eq(parse(line).says, "Stop Climbing after Thu 4 Feb", line) end
  eq(parse("no more climbing from 4 Feb").says, "Stop Climbing after Thu 28 Jan", "from then on there is none")
  eq(parse("no more climbing after February").says, "Stop Climbing after Thu 25 Feb", "the whole month still")
  eq(does("no more climbing after 4 Feb", function() eq(lib.group[climbing].meta.repeats_until, "2027-02-04", "the last one") end, "its end").offer, nil, "she has said which is the last")
  eq(parse("no more milk after Friday").kind, "shopping", "what is no lesson is as before")
  -- "Stop judo" can be now.
  local asked = parse("stop judo").ask
  eq(asked.choices[1].label, "Keep Fri 25 Dec, the last one", "the preview offers it")
  send(parse("stop judo").op or { op = "capture", text = "stop judo" })
  eq(lib.group[judo].meta.repeats_until, "2026-12-18", "last Friday was the last one")
  lib.group[judo].meta.repeats_until = nil

  -- Whose chore it is.
  eq(parse("Lena does the bins from now on").says, "Give “Take the bins out” to Lena, from now on", "proposed")
  does("Lena does the bins from now on", function() eq(lib.note[bins].ownerId .. tostring(lib.note[bins].meta.with), lena .. "nil", "hers alone, and no turns any more") end, "given")
  eq(lib.note[bins].meta.with, "in turns with Lena", "undone")
  asked = parse("Jonas takes the bins out")
  eq(asked.kind .. " " .. asked.ask.text .. " " .. asked.ask.choices[1].label, "todo It is a chore already, every Wed. Give “Take the bins out” to Jonas, from now on", "offered, for it may be meant once")
  asked = parse("Jonas takes the bins out on Wed 6 Jan")
  eq(asked.says .. " " .. asked.ask.choices[1].label, "Give “Take the bins out” on Wed 6 Jan to Jonas, only this time Make a new entry", "one round, with its day")
  local r = send({ op = "capture", text = "Lena cleans the litter box" })
  eq(r.offer.label, "Give “Clean the litter box” to Lena, from now on", "the message offers it as well")
  r = send(r.offer.op)
  eq(lib.note[litter].ownerId, lena, "done")
  truthy(not lib.note[litter + 2] or lib.note[litter + 2].name ~= "Lena cleans the litter box", "and the new entry is gone")
  send(r.undo)
  eq(parse("Mira cleans the litter box").ask.text, "“Clean the litter box” is Mira's already, every day.", "nothing to change")
  eq(parse("Lena brushes the litter box").ask, nil, "another job")
  -- Bin day that is still the residence's.
  lib.note[bins].meta.status = "done"
  local home = add("group", "residence", "Our Flat", { trash_days = { "thursday" } })
  lib.homes = home
  eq((parse("Lena does the bins from now on").says or ""), "Give “Bins out” to Lena, from now on", "bin day becomes hers")
  lib.note[bins].meta.status, lib.homes = "open", nil
  add("note", "todo", "Clean the litter box in the cellar", { status = "open", due = TODAY, repeats = "weekly" }, mira)
  eq(parse("Jonas cleans the litter box").ask, nil, "one of two is not guessed")

  -- Who takes him.
  eq(parse("Jonas takes Theo to judo from now on").says, "Judo: Jonas goes along, from Fri 25 Dec on", "proposed")
  does("Jonas takes Theo to judo from now on", function() eq(tostring(lib.group[judo].meta.with) .. " " .. tostring(lib.group[judo].meta.repeats), "Jonas weekly", "all of them") end, "goes along")
  asked = parse("Jonas takes Theo to judo").ask.choices
  eq(#asked == 2 and asked[2].label .. " " .. tostring(asked[2].op.span), "From now on every", "once, or for good")
  eq(parse("Mira and Jonas take turns taking Theo to judo").says, "Judo: Mira and Jonas in turns, from Fri 25 Dec on", "in turns")
  does("Theo judo Fridays 16:00, me and Jonas take turns", function() eq(lib.group[judo].meta.with, "in turns with Mira, Jonas", "and no second judo") end, "turns")

  -- "Instead of Friday", weeks ahead: the Friday beside it.
  eq(parse("judo on Saturday 16 Jan instead of Friday").says, "Move Judo to Sat 16 Jan 16:00, only this time, instead of Fri 15 Jan 16:00", "the one beside the new day")
  eq(parse("judo on Saturday instead of Friday").says, "Move Judo to Sat 26 Dec 16:00, only this time, instead of Fri 25 Dec 16:00", "without a date the next one")

  -- No school until 6 January.
  asked = parse("Theo swimming every Friday 15:00").ask
  eq(asked.text .. " " .. asked.choices[1].label .. " " .. asked.choices[1].set.date, "School holidays until Wed 6 Jan. Start Fri 8 Jan 2027-01-08", "the first one after them")
  r = send({ op = "capture", text = "Theo swimming every Friday 15:00" })
  eq(r.offer.choices[1].label .. ", " .. r.offer.choices[2].label, "Start Fri 8 Jan, Not in the school holidays", "the message offers it, too")
  send(r.offer.choices[1].op)
  eq(lib.group[r.undo.id].meta.date, "2027-01-08", "and it begins then")
  for _, line in ipairs({ "Jonas choir every Friday 20:00", "Theo swimming Friday 15:00", "Theo swimming every Friday 15:00 from 8 January" }) do
    asked = parse(line).ask
    truthy(not asked or not asked.text:find("holidays", 1, true), "not asked: " .. line)
  end
  eq(jonas > 0, true)
end

-- A series that was removed can come back until the next day (H.removed_html) ------------------------
do
  reset()
  local mira = add("group", "person", "Mira Example", { role = "parent" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  lib[A.REMOVED] = nil
  local swim = add("group", "event", "Swimming", { date = "2026-12-01", time = "16:00", repeats = "weekly", with = "in turns with Mira, Jonas" }, theo)
  local bins = add("note", "todo", "Water the plants", { status = "open", due = TODAY, repeats = "weekly" }, mira)
  local dentist = add("group", "event", "Dentist", { date = "2026-12-23" }, theo)
  local function line(today, more)
    local env = { tax = tax, today = today or TODAY, people = FH.ui.people(tax), can_write = true, ctx = { principal = { role = "editor" } } }
    for k, v in pairs(more or {}) do env[k] = v end
    return FH.hub.removed_html(env)
  end
  eq(line(), "", "nothing was removed")
  local r = post({ op = "delete", carrier = "event", id = swim })
  post({ op = "delete", carrier = "event", id = dentist })
  truthy(line():find("Removed: Swimming, every Tue<", 1, true) and line():find(">Put it back</button>", 1, true), line())
  eq(line():find("Dentist", 1, true), nil, "once is not a series")
  truthy(line("2026-12-23") ~= "", "the next day, too")
  eq(line("2026-12-24"), "", "and no longer")
  eq(line(TODAY, { can_write = false }) .. line(TODAY, { ctx = { principal = { role = "editor", scopeGroupId = 4 } } }), "", "not for who only reads or sees a part")
  local function press() return post({ op = "bring_back", key = lib[A.REMOVED][1].key }) end
  local key = lib[A.REMOVED][1].key
  eq(press().message, "Swimming, every Tue: back again.", "it is back")
  local n, row = 0, nil
  for _, g in pairs(lib.group) do if g.name == "Swimming" then n, row = n + 1, g end end
  eq(n .. row.meta.time .. row.meta.with .. row.ownerId, "116:00in turns with Mira, Jonas" .. theo, "as it was, once")
  eq(line(), "", "and the line is gone")
  eq(select(2, post({ op = "bring_back", key = key })) .. "/" .. select(2, post(r.undo)), "400/400", "it does not come twice, by the line or by the message")
  -- Undo of the message takes the line away.
  r = post({ op = "delete", carrier = "todo", id = bins })
  truthy(line():find("Water the plants, every Tue", 1, true), "a chore as well")
  eq(post(r.undo).ok, true, "undone")
  eq(line(), "", "nothing to put back any more")
  -- What was put in the place of something else was not removed by her.
  local plants = nil
  for id, note in pairs(lib.note) do if note.name == "Water the plants" then plants = id end end
  post({ op = "instead", carrier = "todo", id = plants, run = { op = "capture", text = "water the plants tomorrow" } })
  eq(line(), "", "replaced is not removed")
end

-- Lena is away: whoever takes turns with her has her turns, however young --------------------------------
do
  reset()
  local mira, jonas = add("group", "person", "Mira Example", { role = "parent" }), add("group", "person", "Jonas Example", { role = "partner" })
  local lena, theo = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" }), add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local trip = add("group", "event", "Lena class trip", { date = "2026-12-28", ends_on = "2027-01-01" }, lena)
  local hers = add("note", "todo", "Set the table", { status = "open", due = TODAY, repeats = "daily", with = "in turns with Theo" }, lena)
  local his = add("note", "todo", "Dry the dishes", { status = "open", due = TODAY, repeats = "daily", with = "in turns with Lena" }, theo)
  local alone = add("note", "todo", "Feed the fish", { status = "open", due = TODAY, repeats = "daily" }, lena)
  local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {}, agenda = {}, away_rows = { lib.group[trip] } }
  local html = FH.away.form_html(lib.group[trip], FH.away.list(env, lib.group[trip]))
  local function offers(id)
    local out = {}
    for value, name in html:gmatch('<option value="note:' .. id .. " %d+\"([^>]*)>([^<]+)") do out[#out + 1] = name .. value end
    return table.concat(out, ", ")
  end
  eq(offers(hers), "Theo selected, Jonas, Mira, nobody, skip it", "Theo first, and chosen")
  eq(offers(his), "Theo selected, Jonas, Mira, nobody, skip it", "also when the one that is due now is his")
  eq(offers(alone), "Jonas, Mira, nobody, skip it", "a chore of hers alone is nothing for a child of six")
  local rows, given = { persons = { items = { lib.group[mira], lib.group[jonas], lib.group[lena], lib.group[theo] } }, todos = { items = { lib.note[hers] } } }, {}
  local items = FH.hub.agenda(TODAY, rows, "2026-12-28", "2026-12-30")
  for i, item in ipairs(items) do
    given[i] = ""
    local form = FH.hub.move_form(item, "x", env)
    local buttons = form:match("Give this one to:.-</div>")
    for name in buttons:gmatch(">([^<]+)</button>") do given[i] = given[i] .. name .. " " end
  end
  eq(given[1] .. "/ " .. given[2], "Theo Jonas Mira / Jonas Mira ", "her round, and then his: she is not there to take it")
  eq(FH.week.is_away(env, items[1]), true, "she is away on it")
  eq(FH.week.is_away(env, items[2]), false, "and he is not")
  eq(FH.week.away_html({}, 7) .. FH.week.away_html({ "2026-12-29" }, 1):gsub("<.->", "") .. FH.week.away_html({ "2026-12-29", "2026-12-31" }, 4):gsub("<.->", ""), ", away, away Tue, Thu", "said behind the name")
  eq(FH.week.away_html({ "2026-12-28", "2026-12-29", "2026-12-30" }, 7):gsub("<.->", "") .. "", ", away Mon to Wed", "three in a row")
  eq(post({ op = "away", carrier = "event", id = trip, starts = "2026-12-28", ends = "2027-01-01", items = {}, meanwhile = { "note:" .. his .. " " .. theo } }).message, "Dry the dishes: Theo, Tue 29 Dec, Thu 31 Dec.", "and it is saved")
end

-- What repeats: exceptions, several weekdays, and whoever stands in for somebody --------------------------
do
  reset()
  lib.breaks, lib.ask_all = true, true
  local mira = add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" })
  local jonas = add("group", "person", "Jonas Example", { role = "partner", birthday = "1983-03-14" })
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local ME = { userId = 1, username = "mira", role = "editor" }
  local function parse(text)
    local body = nil
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    A.parse({ query = { text = text }, principal = ME, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  local function say(text) return send({ op = "capture", text = text }) end
  local function named(kind, name)
    local out = {}
    for _, row in pairs(lib[kind]) do if row.name == name then out[#out + 1] = row end end
    table.sort(out, function(a, b) return a.id < b.id end)
    return out
  end

  -- "Except 5 January" is a day without it, and no day to begin on.
  for text, want in pairs({
    ["piano every Monday 15:00 but not 28 december"] = "piano · Mon 4 Jan 15:00, every week, not on Mon 28 Dec",
    ["piano every Monday 15:00 skip 28 december"] = "piano · Mon 4 Jan 15:00, every week, not on Mon 28 Dec",
    ["piano every Monday 15:00, except on 4 January and 11 January"] = "piano · Mon 28 Dec 15:00, every week, not on Mon 4 Jan and Mon 11 Jan",
    ["piano every Monday 15:00 apart from 4-8 January"] = "piano · Mon 28 Dec 15:00, every week, not on Mon 4 Jan",
    ["piano every Monday 15:00 but not in January"] = "piano · Mon 28 Dec 15:00, every week, not on Mon 4 Jan, Mon 11 Jan, Mon 18 Jan and Mon 25 Jan",
    ["piano every Monday 15:00 but not next Monday"] = "piano · Mon 4 Jan 15:00, every week, not on Mon 28 Dec",
  }) do eq(parse(text).says, "Event: " .. want .. " · nobody yet", text) end
  eq(parse("every Tuesday except 5 January Theo judo 17:00").says, "Event: judo · starting Tue 22 Dec 17:00, every week, not on Tue 5 Jan · Theo", "in the middle of a line")
  eq(parse("Theo judo every Mon and Wed 17:00 except 28 December").says, "2 events: judo · Wed 23 Dec and Mon 4 Jan 17:00, every week, not on Mon 28 Dec · Theo", "of two weekdays the one it is about")
  eq(parse("piano every Monday except christmas eve").hint, "It does not come on Thu 24 Dec anyway.", "a day it does not come on")
  eq(parse("early shift every weekday except Wednesday").says:match("%d events"), "4 events", "a weekday is another rhythm, as before")
  local r = say("piano every Monday 15:00 except 4 January")
  local piano = named("group", "piano")[1]
  eq(piano.meta.date .. " " .. piano.meta.skips .. " " .. piano.meta.called_off, "2026-12-28 2027-01-04 2027-01-04", "stored as the series has what is skipped")
  send(r.undo)
  r = say("water the plants every day but not on 22 December")
  local plants = named("note", "water the plants")[1]
  eq(plants.meta.due .. " " .. tostring(plants.meta.skips), "2026-12-23 nil", "a chore does not wait for a day without it")
  send(r.undo)
  r = say("pay rent monthly on the 31st except 31 December")
  local rent = named("note", "pay rent")[1]
  eq(rent.meta.due .. " " .. rent.meta.repeat_from, "2027-01-31 2026-12-31", "the 31st stays the 31st")
  send(r.undo)
  eq(parse("pay rent every month on the last day").says, "To-do: pay rent · Thu 31 Dec, every month · nobody yet", "on the last day")

  -- Three weekdays are three entries: all of them, or one.
  local ball = {}
  for i, iso in ipairs({ "2026-12-21", "2026-12-23", "2026-12-25" }) do ball[i] = add("group", "event", "Handball", { date = iso, time = "16:00", repeats = "weekly" }, theo) end
  local function times() return lib.group[ball[1]].meta.time .. " " .. lib.group[ball[2]].meta.time .. " " .. lib.group[ball[3]].meta.time end
  local ask = parse("handball at 17:00 from now on").ask
  eq(#ask.choices .. " " .. ask.text .. " " .. ask.choices[1].label .. " / " .. ask.choices[2].label, "4 It is on Mon, Wed and Fri: All of them: Mon, Wed and Fri / Only Wednesdays, from Wed 23 Dec on", "asked")
  r = send(ask.choices[1].op)
  eq(r.message .. " " .. times(), "Handball: at 17:00 on Mon, Wed and Fri, from Wed 23 Dec on. 17:00 17:00 17:00", "all")
  send(r.undo)
  eq(times(), "16:00 16:00 16:00", "undone")
  r = send(ask.choices[2].op)
  eq(times(), "16:00 17:00 16:00", "one of them")
  send(r.undo)
  eq(parse("handball on Thursdays from now on").ask.choices[2].label, "Fridays move to Thursday", "another day is for one of them")
  eq(parse("no handball this week").says, "Skip Handball this week: Wed 23 Dec and Fri 25 Dec", "this week")
  r = say("no handball next week")
  eq(r.message, "Handball: not on Mon 28 Dec, Wed 30 Dec and Fri 1 Jan. It goes on Mon 4 Jan.", "next week")
  send(r.undo)
  eq(parse("handball ends in march").says, "Stop Handball after Wed 31 Mar", "its end, with the month")
  eq(parse("handball ends on 28 january").says, "Stop Handball after Wed 27 Jan", "and with the day")

  -- Whose chore it is, without a verb.
  local dishes = add("note", "todo", "Dishes", { status = "open", due = TODAY, repeats = "daily" }, lena)
  for _, text in ipairs({ "dishes Jonas from now on", "Jonas dishes from now on", "the dishes are Jonas's job from now on" }) do eq(parse(text).says, "Give “Dishes” to Jonas, from now on", text) end
  r = say("dishes Jonas from now on")
  eq(lib.note[dishes].ownerId, jonas, "given")
  send(r.undo)
  local table_wed, table_fri = add("note", "todo", "Set the table", { status = "open", due = "2026-12-23", repeats = "weekly" }, lena), add("note", "todo", "Set the table", { status = "open", due = "2026-12-25", repeats = "weekly" }, lena)
  r = say("Jonas sets the table from now on")
  eq(r.message .. lib.note[table_wed].ownerId .. lib.note[table_fri].ownerId, "Set the table: Jonas on Wed and Fri, from Wed 23 Dec on." .. jonas .. jonas, "on each of its days")
  send(r.undo)
  eq(lib.note[table_wed].ownerId .. "" .. lib.note[table_fri].ownerId, lena .. "" .. lena, "undone")

  -- The menu of something with several weekdays says which of them it is about.
  lib.group[ball[3]] = nil
  local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {}, agenda = {} }
  local function shown(from, to)
    local events, todos, persons = {}, {}, {}
    for _, row in pairs(lib.group) do table.insert(row.categoryId == tax.groups.person and persons or events, row) end
    for _, row in pairs(lib.note) do if row.meta.status ~= "done" then todos[#todos + 1] = row end end
    return FH.hub.agenda(TODAY, { persons = { items = persons }, events = { items = events }, todos = { items = todos } }, from, to)
  end
  local function item(title, date)
    for _, one in ipairs(shown(TODAY, "2027-01-20")) do if one.title == title and one.date == date then return one end end
  end
  local function press(html, label)
    local op = html:match('data%-fh%-do="([^"]*)"[^>]*>' .. label:gsub("%p", "%%%0") .. "</button>")
    truthy(op, "a button " .. label)
    return op and send(P.decode((op:gsub("&quot;", '"'):gsub("&#91;", "["):gsub("&#93;", "]"):gsub("&amp;", "&")))) or {}
  end
  local html = FH.hub.move_form(item("Handball", "2026-12-23"), "x", env)
  local more = html:match('<details class="fh%-more"><summary>Stop or remove</summary>.-</details>') or ""
  for _, label in ipairs({ "Stop Mon and Wed after this one", "Stop only Wed after this one", "Remove Mon and Wed", "Remove every Wed" }) do truthy(more:find(">" .. label .. "</button>", 1, true), "folded away: " .. label) end
  truthy(html:find(">Pause Mon and Wed</button>", 1, true) and html:find(">Pause only Wed</button>", 1, true), "both, or one")
  eq(html:find("Remove every one of them", 1, true), nil, "nothing that is not true")
  truthy(html:find("^<div class=\"fh%-actions fh%-first\"><button[^>]*>Skip it this time</button>"), "to skip it stands first")
  r = press(html, "Stop only Wed after this one")
  local function text_of(date) return FH.hub.item_html(item("Handball", date), env, "week"):match("<span>(every [^<]*)</span>") end
  eq(text_of("2026-12-23"), "every Mon and Wed, the last Wed", "Monday goes on")
  eq(text_of("2026-12-28"), "every Mon", "and is alone then")
  send(r.undo)
  r = press(html, "Stop Mon and Wed after this one")
  eq(lib.group[ball[1]].meta.repeats_until .. " " .. lib.group[ball[2]].meta.repeats_until, "2026-12-21 2026-12-23", "both end with this one")
  send(r.undo)
  r = send({ op = "skip_until", rule = "event_date", id = ball[2], from = "2026-12-23", date = "2027-01-04", days = tostring(ball[1]) })
  eq(r.message, "Handball: not on Wed 23 Dec, Mon 28 Dec and Wed 30 Dec. It goes on Mon 4 Jan.", "both are paused")
  send(r.undo)
  r = press(html, "Remove Mon and Wed")
  eq(r.message .. #named("group", "Handball") .. #A.removed(TODAY), "Removed Handball, every Mon and Wed.01", "both are gone, and one line offers them")
  send(r.undo)
  eq(#named("group", "Handball") .. " " .. #A.removed(TODAY), "2 0", "and back")
  -- Of a chore the Monday may have been ticked for good.
  for i, iso in ipairs({ "2026-12-28", "2026-12-23" }) do ball[i] = add("note", "todo", "Swim bag", { status = "open", due = iso, repeats = "weekly", done_on = "2026-12-21" }, theo) end
  r = press(FH.hub.move_form(item("Swim bag", "2026-12-23"), "x", env), "Stop Mon and Wed after this one")
  eq(r.message .. lib.note[ball[1]].meta.status .. lib.note[ball[2]].meta.status, "Swim bag: the last one is Wed 23 Dec.doneopen", "nothing is left of Monday")
  send(r.undo)
  eq(lib.note[ball[1]].meta.status, "open", "undone")
  -- What does not repeat has nothing folded away.
  add("note", "todo", "Sign the form", { status = "open", due = "2026-12-23" }, mira)
  html = FH.hub.move_form(item("Sign the form", "2026-12-23"), "x", env)
  truthy(html:find(">Remove</button>", 1, true) and not html:find("fh-more", 1, true), "Remove stays in sight")

  -- What is skipped today can be put back there.
  local form = add("note", "todo", "Empty the bin", { status = "open", due = TODAY, repeats = "weekly" }, mira)
  send({ op = "skip", rule = "todo_due", id = form, date = TODAY })
  local data = { persons = { items = {} }, events = { items = {} }, todos = { items = { lib.note[form] } } }
  html = FH.hub.skipped_html({ today = TODAY, owners = {} }, data, env)
  truthy(html:find("Skipped today (1)", 1, true) and html:find("<s>Empty the bin</s>", 1, true), "listed under Today")
  press(html, "Put back")
  eq(lib.note[form].meta.due .. FH.hub.skipped_html({ today = TODAY, owners = {} }, data, env), TODAY, "and back")

  -- Whoever stands in for somebody: it is not his to end, and goes on with her.
  local cat = add("note", "todo", "Feed Oskar", { status = "open", due = TODAY, repeats = "daily" }, lena)
  local function gives(starts, ends, id, field)
    local trip = add("group", "event", "Lena away", { date = starts, ends_on = ends }, lena)
    r = send({ op = "away", carrier = "event", id = trip, starts = starts, ends = ends, items = {}, meanwhile = { field .. ":" .. id .. " " .. jonas } })
    truthy(r.undo, "given: " .. tostring(r.error))
    lib.group[trip] = nil
    return r.undo
  end
  gives(TODAY, TODAY, cat, "note")
  local his = item("Feed Oskar", TODAY)
  html = FH.hub.move_form(his, "x", env)
  for _, label in ipairs({ "Stop ", "Keep going", "Make it", "Remove", "Pause until", "from now on", "Repeats" }) do eq(html:find(label, 1, true), nil, "makes no sense for him: " .. label) end
  local row = FH.hub.item_html(his, env, "today")
  truthy(row:find("<span>instead of Lena</span>", 1, true) and not row:find("last time", 1, true), "his row says whose it is")
  local id = his.id
  r = send({ op = "done", rule = "todo_due", id = id, due = TODAY })
  eq(r.message, "Done: Feed Oskar. Tomorrow it is Lena again.", "and so does the tick")
  send(r.undo)
  r = send({ op = "skip", rule = "todo_due", id = id, date = TODAY })
  eq(r.message, "Feed Oskar: skipped. Tomorrow it is Lena again.", "to skip it as well")
  send(r.undo)
  r = press(html, "Back to Lena")
  eq(r.message .. " " .. lib.note[cat].meta.due .. " " .. tostring(lib.note[cat].meta.skips) .. " " .. tostring(lib.note[id]), "Feed Oskar: back to Lena, Tue 22 Dec. 2026-12-22 nil nil", "the day is hers again")
  send(r.undo)
  eq(lib.note[cat].meta.due .. " " .. #named("note", "Feed Oskar"), "2026-12-23 2", "and undone")
  for key, one in pairs(lib.note) do if one.meta.round_of then lib.note[key] = nil end end
  lib.note[cat].meta = { status = "open", due = TODAY, repeats = "daily" }
  -- For three days, the first of them done.
  gives(TODAY, "2026-12-24", cat, "note")
  id = item("Feed Oskar", TODAY).id
  eq(send({ op = "done", rule = "todo_due", id = id, due = TODAY }).message, "Done: Feed Oskar. Next time Wed 23 Dec.", "he has the next one, too")
  r = press(FH.hub.move_form(item("Feed Oskar", "2026-12-23"), "x", env), "Back to Lena")
  eq(r.message .. " " .. lib.note[cat].meta.due .. " " .. lib.note[id].meta.status .. " " .. tostring(lib.note[id].meta.rounds), "Feed Oskar: back to Lena from Wed 23 Dec on. 2026-12-23 done 2026-12-22 Jonas Example", "the rest is hers, and what he did stays")
  -- A single round of something weekly.
  local vacuum = add("note", "todo", "Vacuum", { status = "open", due = "2026-12-23", repeats = "weekly" }, lena)
  gives("2026-12-23", "2026-12-24", vacuum, "note")
  html = FH.hub.move_form(item("Vacuum", "2026-12-23"), "x", env)
  r = press(html, "Back to Lena")
  eq(r.message .. " " .. lib.note[vacuum].meta.due, "Vacuum: back to Lena, Wed 23 Dec. 2026-12-23", "hers again")
  send(r.undo)
  id = item("Vacuum", "2026-12-23").id
  eq(send({ op = "done", rule = "todo_due", id = id, due = "2026-12-23" }).message, "Done: Vacuum. On Wed 30 Dec it is Lena again.", "with its day")
end

-- From now on in any order of the words, one round to another day, and the holidays --------------------------
do
  reset()
  lib.breaks, lib.ask_all = true, true
  add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" })
  add("group", "person", "Jonas Example", { role = "partner", birthday = "1983-03-14" })
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local ME = { userId = 1, username = "mira", role = "editor" }
  local function calendar()
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
  end
  local function parse(text)
    local body = nil
    calendar()
    A.parse({ query = { text = text }, principal = ME, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op)
    calendar()
    return post(op, ME)
  end
  local function count(kind) local n = 0 for _ in pairs(lib[kind]) do n = n + 1 end return n end
  local tue = add("group", "event", "Football", { date = "2026-12-01", time = "17:00", repeats = "weekly" }, theo)
  local thu = add("group", "event", "Football", { date = "2026-12-03", time = "17:00", repeats = "weekly" }, theo)
  local scouts = add("group", "event", "Scouts", { date = "2026-12-07", time = "17:00", repeats = "weekly" }, lena)

  for _, text in ipairs({ "football moved to 18:00 from now on", "from now on football at 18:00", "football from now on at 18:00", "football at 18:00 from now on", "from now on move football to 18:00" }) do
    local read = parse(text)
    eq(read.kind .. " " .. read.says .. " " .. #read.ask.choices, "move Football at 18:00 from now on: which days? 3", text)
  end
  for _, text in ipairs({ "football only on Tuesdays from now on", "from now on football only on Tuesdays", "football only Tuesdays from now on", "no football on Thursdays from now on", "football not on Thursdays from now on" }) do
    eq(parse(text).says, "Football only on Tue from now on, no longer on Thu", text)
  end
  eq(parse("football on Fridays as well from now on").kind ~= "todo", true, "no job for every week")
  local groups, notes = count("group"), count("note")
  local r = send({ op = "capture", text = "football only on Tuesdays from now on" })
  eq(r.message, "Football: only on Tue from now on, next on Tue 22 Dec. No longer on Thu.", "one line")
  eq(tostring(lib.group[thu] and lib.group[thu].meta.repeats_until ~= nil) .. count("group") .. count("note"), "true" .. groups .. notes, "the other day ends, and nothing is new")
  send(r.undo)
  eq(tostring(lib.group[thu].meta.repeats_until) .. " " .. tostring(lib.group[tue].meta.repeats_until), "nil nil", "with one Undo")

  -- Which round, and the other Friday.
  local read = parse("scouts moved to Friday")
  eq(read.says, "Move Scouts to Fri 25 Dec 17:00, only this time, instead of Mon 28 Dec 17:00", "names the round it takes")
  eq(read.ask.text .. " " .. read.ask.choices[1].label, "Or: Fri 1 Jan instead", "and the Friday after it")
  r = send({ op = "capture", text = "scouts moved to Friday" })
  eq(r.message .. " " .. r.offer.label, "Scouts: this time on Fri 25 Dec 17:00, instead of Mon 28 Dec. Fri 1 Jan instead", "said again")
  eq(send(r.offer.op).message, "Scouts: moved to Fri 1 Jan.", "one tap")
  send(r.undo)
  lib.group[scouts].meta.skips = "2026-12-28"
  read = parse("scouts moved to Friday")
  eq(read.says, "Move Scouts to Fri 8 Jan 17:00, only this time, instead of Mon 4 Jan 17:00", "with a round skipped it is the Friday of the next one")
  lib.group[scouts].meta.skips = nil

  -- The school holidays, for several weekdays and for a job as well.
  local free = add("group", "event", "School holidays", { date = "2026-12-21", ends_on = "2027-01-06" })
  read = parse("Theo judo every Tuesday and Thursday 15:00")
  eq(read.ask.text .. " " .. read.ask.choices[1].label, "School holidays until Wed 6 Jan. Start Thu 7 Jan", "two weekdays")
  eq(parse("Lunch box Theo every Monday to Thursday").ask.choices[1].label, "Start Thu 7 Jan", "four")
  eq(parse("Vacuum the hall every Tuesday").ask, nil, "not what is done at home")
  groups = count("group")
  r = send({ op = "capture", text = "Theo judo every Tuesday and Thursday 17:00" })
  r = send(r.offer.choices[1].op)
  truthy(r.message:find("2 events added for Theo, Thu 7 Jan and Tue 12 Jan 17:00, every week", 1, true), "both begin after them")
  eq(count("group"), groups + 2, "in place of the first two")
  eq(r.message:find("judo.*judo"), nil, "which are no clash")
  send(r.undo)
  read = parse("Theo judo every Tuesday 15:00 except school holidays")
  eq(read.ask.text .. " " .. read.ask.choices[1].label, "“judo” is there already, every Tue and Thu at 17:00. Change Tue to 15:00", "another hour on one of its weekdays")
  read = parse("Theo canoeing every Tuesday 15:00 in term time")
  eq(tostring(read.ask) .. " " .. tostring(read.hint), "nil Off while there is no school: until Wed 6 Jan.", "they are on the calendar")
  r = send({ op = "capture", text = "Theo judo every Tuesday 15:00 except school holidays" })
  truthy(r.message:find("Tue 12 Jan 15:00, every week in term time. Off while there is no school: until Wed 6 Jan.", 1, true), "left out: " .. r.message)
  eq(lib.group[r.undo.ops and r.undo.ops[1].id or r.undo.id].meta.school_days, true, "and kept")
  send(r.undo)
  r = send({ op = "capture", text = "Theo judo every Tuesday and Thursday 15:00 except school holidays" })
  truthy(r.message:find("Thu 7 Jan and Tue 12 Jan 15:00", 1, true), "each of its days for itself: " .. r.message)
  send(r.undo)
  lib.group[free] = nil
  truthy(parse("Theo judo every Tuesday 15:00 except school holidays").hint:find("No school holidays are on the calendar yet.", 1, true), "without them that is said")

  -- What it is called.
  for text, want in pairs({
    ["Car wash every 3 months starting in March"] = "To-do: Car wash · Mon 1 Mar, every 3 months · nobody yet",
    ["Car wash every 3 months, next on 15 January"] = "To-do: Car wash · Fri 15 Jan, every 3 months · nobody yet",
    ["evry friday ballett"] = "To-do: ballett · Fri 25 Dec, every week · nobody yet",
    ["Ballett evry friday"] = "To-do: Ballett · Fri 25 Dec, every week · nobody yet",
    ["Grocery run every Saturday Jonas, Mira and Lena in turns"] = "Event: Grocery run · Sat 26 Dec, every week · Jonas, with Mira and Lena in turns",
  }) do eq(parse(text).says, want, text) end

  -- What was skipped, on Today.
  local away = add("group", "event", "Lena away", { date = "2026-12-28", ends_on = "2026-12-30" }, lena)
  local function link()
    local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {}, away_rows = { lib.group[away] }, away_data = FH.away.repeating({ tax = tax, today = TODAY, people = FH.ui.people(tax) }) }
    return tostring(FH.away.link(env, { rule = "event_date", id = away, title = "Lena away", owner_id = lena, date = "2026-12-28" }, "today")):gsub("<[^>]+>", "")
  end
  eq((link()), "Skip or give away what Lena has then", "something to skip")
  send({ op = "away", carrier = "event", id = away, starts = "2026-12-28", ends = "2026-12-30", items = { "group:" .. scouts } })
  eq((link()), "1 skipped · See list", "and then what is done")
  r = send({ op = "move", rule = "event_date", id = away, day = "2026-12-28", ends_on = "2027-01-05", span = "every" })
  eq(r.offer and r.offer.label, "Skip or give away what Lena has then", "longer: the days that are new")
  lib.group[scouts] = nil
  eq((link()), "nil", "nothing falls on these days")

  -- A lesson that Jonas goes along to once, as Mira is away, is named under the school holidays.
  lib.group[free] = { id = free, name = "School holidays", categoryId = tax.groups.event, meta = { date = "2026-12-21", ends_on = "2027-01-06" } }
  lib.group[tue].meta.skips = "2026-12-29"
  add("group", "event", "Football", { date = "2026-12-29", time = "17:00", round_of = tue, round = "2026-12-29", usual = "Tue 17:00", with = "Jonas" }, theo)
  local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} }
  truthy(FH.away.week_html({ env = env, monday = "2026-12-28", data = { events = { items = { lib.group[free] } } } }):find("Changed for one time, and still on: <a href=\"[^\"]+\">Football on Tue 29 Dec %(with Jonas%)</a>%."), "listed")
end

-- Every school day, and a single day without school ---------------------------------------------------------
do
  reset()
  lib.breaks, lib.ask_all = true, true
  local mira = add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" })
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2021-05-02" })
  local ME = { userId = 1, username = "mira", role = "editor" }
  local function calendar() lib.calendar = {} for id, row in pairs(lib.group) do lib.calendar[id] = row end end
  local function parse(text)
    local body = nil
    calendar()
    A.parse({ query = { text = text }, principal = ME, status = function() end, json = function(b) body = b end })
    return body
  end
  local function send(op) calendar() return post(op, ME) end
  local function line(text) return send({ op = "capture", text = text }) end
  local function named(kind, name) for _, row in pairs(lib[kind]) do if row.name == name then return row end end return nil end
  local function env() return { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} } end
  local function rows(id)
    local out = {}
    for i, one in ipairs(FH.away.list(env(), lib.group[id]).rows) do out[i] = (one.on and "+" or "-") .. one.row.name end
    return table.concat(out, ", ")
  end

  -- It is remembered, and said, as what it is.
  eq(parse("homework every school day Lena").says, "To-do: homework · starting Tue 22 Dec, every school day · Lena", "read")
  truthy(line("homework every school day Lena").message:find("Tue 22 Dec, every school day.", 1, true), "said")
  local homework = named("note", "homework")
  eq(tostring(homework.meta.school_days) .. " " .. homework.meta.repeats, "true weekdays", "kept")
  add("note", "todo", "PE bag", { status = "open", due = "2026-12-23", repeats = "weekly" }, theo)
  add("note", "todo", "Water the plants", { status = "open", due = "2026-12-24", repeats = "weekly" }, lena)
  add("note", "todo", "Pack the gym bag", { status = "open", due = "2026-12-24", repeats = "weekly" }, mira)
  add("group", "event", "Climbing", { date = "2026-12-03", time = "17:00", repeats = "weekly" }, lena)

  -- An adult's entry of every school day is off as well, whichever of them was there first.
  local before = line("school run every school day 7:30 Mira")
  local free_before = line("school holidays 24 December to 10 January")
  truthy(free_before.message:find("school run", 1, true) and free_before.message:find("are off then: no school.", 1, true), "whoever drives: " .. free_before.message)
  eq(named("note", "school run").meta.skips:sub(1, 10), "2026-12-24", "from the first day")
  send(free_before.undo)
  eq(named("note", "school run").meta.skips, nil, "and back with the undo")
  send(before.undo)

  -- The holidays: it is off without a question, and what else is for school is ticked.
  local r = line("school holidays 24 December to 10 January")
  truthy(r.message:find("homework is off then: no school.", 1, true), "said: " .. r.message)
  eq(r.offer.label, "Skip what repeats then", "and the rest is asked about")
  local free = named("group", "school holidays")
  eq(homework.meta.skips, "2026-12-24, 2026-12-25, 2026-12-28, 2026-12-29, 2026-12-30, 2026-12-31, 2027-01-01, 2027-01-04, 2027-01-05, 2027-01-06, 2027-01-07, 2027-01-08", "each of the days")
  eq(homework.meta.called_off, homework.meta.skips, "crossed out in the week")
  eq(rows(free.id), "+Climbing, +PE bag, -Pack the gym bag, -Water the plants", "no chore of the house, and not Mira's own gym")
  truthy(FH.away.form_html(free, FH.away.list(env(), free)):find("Ticked is what the children go to, and what is for school.", 1, true), "which is true")
  -- They end sooner, and later again.
  local last = send({ op = "move", rule = "event_date", id = free.id, date = "2026-12-24", ends_on = "2027-01-06", span = "every" })
  truthy(last.message:find("homework on Thu 7 Jan and 1 more are back.", 1, true), "the days they do not have any more: " .. last.message)
  last = send({ op = "move", rule = "event_date", id = free.id, date = "2026-12-28", ends_on = "2027-01-12", span = "every" })
  eq(homework.meta.skips:sub(1, 10) .. " " .. homework.meta.skips:sub(-10), "2026-12-28 2027-01-12", "both at once: " .. last.message)
  send(last.undo)
  eq(homework.meta.skips:sub(1, 10) .. " " .. homework.meta.skips:sub(-10), "2026-12-24 2027-01-06", "with one Undo")
  send({ op = "delete", carrier = "event", id = free.id })
  eq(homework.meta.skips, nil, "and with them it is back")
  -- Undo of the holidays takes all of it back.
  r = line("school holidays 24 December to 10 January")
  truthy(homework.meta.skips, "off again")
  send(r.undo)
  eq(tostring(homework.meta.skips) .. tostring(named("group", "school holidays")), "nilnil", "one Undo")

  -- A lesson that is off in the school holidays, whenever they are added; and from its menu.
  local judo = line("judo every Tuesday 16:00 Theo not in school holidays")
  truthy(judo.message:find("every week in term time", 1, true) and judo.message:find("No school holidays are on the calendar yet", 1, true), "said: " .. judo.message)
  local club = named("group", "judo")
  r = line("school holidays 28 December to 10 January")
  truthy(r.message:find("judo", 1, true) and r.message:find("off then: no school.", 1, true), "off without a question: " .. r.message)
  eq(club.meta.skips, "2026-12-29, 2027-01-05", "on both of its days")
  local all_year = send({ op = "move", rule = "event_date", id = club.id, only = "2026-12-22", term = "", span = "every" })
  eq(all_year.message .. tostring(club.meta.skips) .. tostring(club.meta.school_days), "judo: in the school holidays as well.nilnil", "in the holidays as well")
  local again_off = send({ op = "move", rule = "event_date", id = club.id, only = "2026-12-22", term = "1", span = "every" })
  eq(again_off.message, "judo: not in the school holidays. Off while there is no school: Mon 28 Dec to Sun 10 Jan.", "and off again")
  eq(club.meta.skips .. " " .. named("group", "school holidays").meta.skipped:match("group:" .. club.id .. "[^;]*"), "2026-12-29, 2027-01-05 group:" .. club.id .. " 2026-12-29 2027-01-05", "the holidays know it")
  send(again_off.undo)
  eq(tostring(club.meta.skips) .. tostring((named("group", "school holidays").meta.skipped or ""):find("group:" .. club.id, 1, true)), "nilnil", "one Undo for both")
  -- "Every weekday" becomes "Every school day", and the other way.
  local snack = lib.note[add("note", "todo", "Fruit bowl", { status = "open", due = "2026-12-23", repeats = "weekdays" }, theo)]
  local as_school = send({ op = "move", rule = "todo_due", id = snack.id, only = "2026-12-23", repeats = "school_days", span = "every" })
  truthy(as_school.message:find("Fruit bowl: every school day.", 1, true), as_school.message)
  eq(tostring(snack.meta.school_days) .. " " .. snack.meta.repeats .. " " .. snack.meta.skips:sub(1, 10) .. " " .. snack.meta.skips:sub(-10), "true weekdays 2026-12-28 2027-01-08", "off in them")
  send({ op = "move", rule = "todo_due", id = snack.id, only = "2026-12-23", repeats = "weekdays", span = "every" })
  eq(tostring(snack.meta.school_days) .. snack.meta.repeats .. tostring(snack.meta.skips), "nilweekdaysnil", "every weekday, all year")
  local typed
  calendar()
  A.parse({ query = { text = "tidy the desk Theo", touched = "repeats", repeats = "school_days" }, principal = ME, status = function() end, json = function(b) typed = b end })
  eq(typed.repeats .. " " .. typed.says:match("every school day"), "school_days every school day", "chosen under the box")
  lib.note[snack.id] = nil
  send({ op = "delete", carrier = "event", id = named("group", "school holidays").id })
  eq(tostring(club.meta.skips) .. tostring(homework.meta.skips), "nilnil", "without the holidays they come")
  send({ op = "delete", carrier = "event", id = club.id })

  -- Added without a word about the holidays, which are on the calendar: one tap, for good. And who takes him: nobody.
  line("school holidays 28 December to 10 January")
  local chess = line("chess club Theo every Wednesday 14:00")
  eq(chess.message:match("Who goes along%?"), "Who goes along?", chess.message)
  local by_name = {}
  for _, one in ipairs(chess.offer.choices) do by_name[one.label] = one.op end
  truthy(by_name["Nobody needs to"] and by_name["Not in the school holidays"], "both are there")
  local not_then = send(by_name["Not in the school holidays"])
  eq(not_then.message, "chess club: not in the school holidays. Off while there is no school: Mon 28 Dec to Sun 10 Jan.", "said")
  eq(named("group", "chess club").meta.skips .. tostring(named("group", "chess club").meta.school_days), "2026-12-30, 2027-01-06true", "off")
  send(not_then.undo)
  eq(named("group", "chess club").meta.skips, nil, "and undone")
  local free_of = send(by_name["Nobody needs to"])
  eq(free_of.message, "chess club: nobody needs to take Theo. It is not asked any more.", "the club at school")
  local club_row = named("group", "chess club")
  local function asks(goes_alone) return FH.hub.who_goes({ carrier = "event", rule = "event_date", id = club_row.id, title = club_row.name, date = club_row.meta.date, time = "14:00", days = 6, owner_id = theo, company = {}, repeats = "weekly", goes_alone = goes_alone }, env()) end
  truthy(asks() and not asks(club_row.meta.goes_alone), "not asked again")
  send({ op = "delete", carrier = "event", id = club_row.id })
  local lena_club = line("drama Lena every Tuesday and Wednesday 16:00")
  truthy(lena_club.offer and lena_club.offer.label == "Not in the school holidays" and lena_club.message:find("It comes in the school holidays as well.", 1, true), "on two days: " .. lena_club.message)
  local both = send(lena_club.offer.op)
  eq(#both.undo.ops, 3, "one undo for the holidays, and one for each day")
  local dates = {}
  for _, one in pairs(lib.group) do if one.name == "drama" then dates[#dates + 1] = one.meta.skips end end
  table.sort(dates)
  eq(table.concat(dates, " | "), "2026-12-29, 2027-01-05 | 2026-12-30, 2027-01-06", "each its own days")
  eq(select(2, (named("group", "school holidays").meta.skipped):gsub("group:", "")), 2, "the holidays know both")
  send(both.undo)
  send(lena_club.undo)
  r = line("violin Lena every Monday 16:00")
  eq(r.offer.choices[1].label .. " | " .. r.offer.choices[2].label, "Start Mon 11 Jan | Not in the school holidays", "one that would begin in them")
  send({ op = "delete", carrier = "event", id = named("group", "violin").id })
  eq(line("yoga Mira every Monday 19:00").message:find("school holidays", 1, true), nil, "not for what the grown-ups do")
  send({ op = "delete", carrier = "event", id = named("group", "yoga").id })
  send({ op = "delete", carrier = "event", id = named("group", "school holidays").id })

  -- "Orchestra at 19:00 from 18 January", typed: the same from that day on.
  add("group", "event", "Band", { date = "2026-12-21", time = "18:00", repeats = "weekly" }, lena)
  eq(parse("band at 19:00 from 18 January").says, "Band at 19:00, from Mon 18 Jan on", "from a day")
  eq(parse("from February on band at 19:00").says, "Band at 19:00, from Mon 1 Feb on", "or a month, in front")
  add("group", "event", "Band", { date = "2026-12-23", time = "18:00", repeats = "weekly" }, lena)
  local days = parse("band at 19:00 from 18 January")
  eq(days.says .. " " .. days.ask.choices[1].label .. " | " .. days.ask.choices[2].label, "Band at 19:00 from Mon 18 Jan on: which days? All of them: Mon and Wed | Only Wednesdays, from Wed 20 Jan on", "on two days")
  eq(parse("band now at 19:00").says, "Band at 19:00 from now on: which days?", "not only this time")
  for id, one in pairs(lib.group) do if one.name == "Band" then lib.group[id] = nil end end

  -- How often it comes, typed: of what is there, and not a second one, nor a move to today.
  local function clear(name) for _, all in pairs({ lib.note, lib.group }) do for id, one in pairs(all) do if one.name == name then all[id] = nil end end end end
  local function rounds(name)
    local out = {}
    for _, all in pairs({ lib.note, lib.group }) do for _, one in pairs(all) do if one.name == name then out[#out + 1] = (one.meta.due or one.meta.date) .. " " .. one.meta.repeats .. (one.meta.repeats_until and " to " .. one.meta.repeats_until or "") end end end
    table.sort(out)
    return table.concat(out, ", ")
  end
  add("group", "event", "Fencing", { date = "2026-12-17", time = "17:00", time_to = "18:00", repeats = "weekly" }, theo)
  for _, said in ipairs({ "fencing every two weeks from now on", "from now on fencing every other week", "fencing is now every two weeks", "change fencing to every two weeks", "fencing fortnightly from now on", "fencing every 2 weeks instead", "fencing every 2 weeks instead of every week", "fencing only every other week", "Theo fencing every 2 weeks from now on" }) do
    eq(parse(said).says, "Fencing: every 2 weeks instead of every Thu, from Thu 24 Dec", said)
  end
  eq(parse("fencing every week from now on").says, "Fencing is every Thu already.", "as it is")
  eq(parse("Lena fencing every 2 weeks from now on").says ~= "Fencing: every 2 weeks instead of every Thu, from Thu 24 Dec", true, "not his for hers")
  r = line("fencing every two weeks from January")
  eq(r.message, "Fencing: every 2 weeks, next on Thu 7 Jan.", "from a day on")
  eq(rounds("Fencing"), "2026-12-17 weekly to 2027-01-06, 2027-01-07 biweekly", "what comes before that stays")
  send(r.undo)
  eq(rounds("Fencing"), "2026-12-17 weekly", "one Undo")
  r = line("fencing on Mondays and Thursdays from January")
  eq(rounds("Fencing"), "2026-12-17 weekly, 2027-01-04 weekly", r.message)
  send(r.undo)
  r = line("fencing is on Tuesdays from January")
  eq(rounds("Fencing"), "2026-12-17 weekly to 2027-01-04, 2027-01-05 weekly", r.message)
  send(r.undo)
  eq(parse("fencing every Tuesday from January").kind ~= "move", true, "which may be one more")
  -- Its end: the last day, or the hour.
  eq(parse("fencing until end of June").says, "Stop Fencing after Thu 24 Jun 2027", "no to-do of 30 June")
  send(line("fencing until end of June").undo)
  local when = parse("fencing ends 18:30")
  eq(when.says .. " " .. when.ask.choices[1].label .. ", " .. when.ask.choices[2].label, "Fencing until 18:30: when? Only Thu 24 Dec, From now on", "asked")
  r = line("fencing ends at 6:30 from now on")
  eq(r.message, "Fencing: until 18:30, next on Thu 24 Dec.", "said")
  local late = {}
  for _, one in pairs(lib.group) do if one.name == "Fencing" then late[one.meta.date] = one.meta.time_to end end
  eq(late["2026-12-17"] .. " " .. late["2026-12-24"], "18:00 18:30", "from the next one on, and in the evening")
  send(r.undo)
  eq(parse("homework until Friday").says:find("Stop", 1, true), nil, "a deadline")
  clear("Fencing")
  -- Two weekdays: both every other week, or one of them a month.
  add("group", "event", "Fencing", { date = "2026-12-24", time = "17:00", repeats = "weekly" }, theo)
  add("group", "event", "Fencing", { date = "2026-12-28", time = "17:00", repeats = "weekly" }, theo)
  r = line("fencing every two weeks from now on")
  eq(rounds("Fencing"), "2026-12-24 biweekly, 2026-12-28 biweekly", r.message)
  send(r.undo)
  r = line("fencing on Thursdays from February")
  eq(rounds("Fencing"), "2026-12-24 weekly, 2026-12-28 weekly to 2027-01-25", r.message)
  send(r.undo)
  r = line("fencing every month from now on")
  eq(rounds("Fencing"), "2026-12-24 monthly", r.message)
  send(r.undo)
  eq(rounds("Fencing"), "2026-12-24 weekly, 2026-12-28 weekly", "both are back")
  clear("Fencing")
  -- Chores: with small words or without, and ticked today.
  local plants = add("note", "todo", "Water the ferns", { status = "open", due = "2026-12-24", repeats = "third_day" })
  eq(parse("water the ferns every 4 days instead").says, "Water the ferns: every 4 days instead of every 3 days, from Thu 24 Dec", "a chore")
  local plants_ask = parse("water ferns every Saturday").ask
  eq(plants_ask.text .. " " .. plants_ask.choices[1].label .. ", " .. plants_ask.choices[2].label, "“Water the ferns” is there already, every 3 days. Change it to every Sat, Don't add it again", "asked before there are two")
  r = line("water ferns every Saturday")
  eq(r.offer.label, "Change it to every Sat", r.message)
  r = send(r.offer.op)
  eq(rounds("Water the ferns") .. rounds("water ferns"), "2026-12-26 weekly", r.message)
  send(r.undo)
  eq(rounds("Water the ferns") .. " " .. rounds("water ferns"), "2026-12-24 third_day 2026-12-26 weekly", "and back")
  clear("water ferns")
  lib.note[plants].meta.repeats, lib.note[plants].meta.due, lib.note[plants].meta.done_on = "daily", "2026-12-23", TODAY
  eq(parse("water the ferns every other day from now on").says, "Water the ferns: every other day instead of every day, from Thu 24 Dec", "two days after the tick")
  clear("Water the ferns")
  add("note", "todo", "Change the water filter", { status = "open", due = "2027-02-10", repeats = "quarterly" })
  eq((parse("water filter").ask or {}).text, "“Change the water filter” is there already, every 3 months, next on Wed 10 Feb.", "its name alone")
  eq(parse("water filter every 6 months").ask.choices[1].label, "Change it to every 6 months", "and another rhythm")
  eq((parse("water").ask or {}).text, nil, "not one word of it")
  clear("Change the water filter")
  -- "Now on Fridays" while it is off until school begins: not on Christmas Day.
  add("group", "event", "Fencing", { date = "2026-12-17", time = "17:00", repeats = "weekly", skips = "2026-12-24, 2026-12-31, 2027-01-07", called_off = "2026-12-24, 2026-12-31, 2027-01-07" }, theo)
  r = line("fencing now on Fridays")
  truthy(r.message:find("Fri 15 Jan", 1, true), r.message)
  send(r.undo)
  clear("Fencing")

  -- Orchestra on three days: a new hour is for all of them at once, from the week she looks at.
  local first = add("group", "event", "Orchestra", { date = "2026-12-21", time = "18:00", time_to = "19:00", repeats = "weekly" }, lena)
  local wed, fri = add("group", "event", "Orchestra", { date = "2026-12-23", time = "18:00", time_to = "19:00", repeats = "weekly" }, lena), add("group", "event", "Orchestra", { date = "2026-12-25", time = "18:00", time_to = "19:00", repeats = "weekly" }, lena)
  local function hours() return first and lib.group[first].meta.date .. " " .. lib.group[first].meta.time .. ", " .. lib.group[wed].meta.date .. " " .. lib.group[wed].meta.time .. ", " .. lib.group[fri].meta.date .. " " .. lib.group[fri].meta.time end
  local as_it_was = hours()
  local all = send({ op = "move", rule = "event_date", id = first, only = "2027-01-18", time = "19:00", span = "all", all = { wed, fri } })
  eq(all.message, "Orchestra: at 19:00 on Mon, Wed and Fri, from Mon 18 Jan on.", "said once")
  eq(hours() .. " " .. lib.group[fri].meta.time_to, "2027-01-18 19:00, 2027-01-20 19:00, 2027-01-22 19:00 20:00", "each from its next one on, and as long as before")
  send(all.undo)
  eq(hours(), as_it_was, "one Undo")
  -- Only the Monday: the others are offered from that week on, and the Monday not again.
  local monday = send({ op = "move", rule = "event_date", id = first, only = "2027-01-18", time = "19:00", span = "every" })
  truthy(monday.message:find("Wednesday and Friday stay as before.", 1, true), monday.message)
  eq(monday.offer.choices[1].label .. ", " .. monday.offer.choices[2].label .. ", " .. monday.offer.choices[3].label, "Wed and Fri as well, Wednesday as well, Friday as well", "both, or one of them")
  eq(monday.offer.choices[3].op.only, "2027-01-22", "from the same week on")
  local two = send(monday.offer.choices[3].op)
  eq(two.message:match("%u%l+ stays? as before.") .. " " .. #two.offer.choices, "Wednesday stays as before. 1", "the Monday is changed already")
  eq(send(two.offer.choices[1].op).offer, nil, "and nothing is left")
  eq(hours(), "2027-01-18 19:00, 2027-01-20 19:00, 2027-01-22 19:00", "the same as at once")
  -- Who goes along, of all of them; and not another day.
  eq(send({ op = "move", rule = "event_date", id = first, only = "2027-01-18", with = "Mira", span = "all", all = { wed, fri } }).message, "Orchestra: with Mira on Mon, Wed and Fri, from Mon 18 Jan on.", "who goes along")
  truthy(send({ op = "move", rule = "event_date", id = first, only = "2027-01-18", date = "2027-01-19", span = "all", all = { wed, fri } }).error:find("for that one only", 1, true), "another day is of one of them")
  for id, row in pairs(lib.group) do if row.name == "Orchestra" then lib.group[id] = nil end end
  -- (What was refused was put back as copies.)
  homework = named("note", "homework")

  -- The other way round: the holidays are there first.
  free = lib.group[add("group", "event", "School holidays", { date = "2026-12-21", ends_on = "2027-01-06" })]
  local easter = lib.group[add("group", "event", "Easter holidays", { date = "2027-03-29", ends_on = "2027-04-09" })]
  local read = parse("reading log every school day Lena")
  eq(read.says, "To-do: reading log · Thu 7 Jan, every school day · Lena", "begins after them")
  eq(read.ask.text .. " " .. read.ask.choices[1].label, "Off while there is no school: until Wed 6 Jan and Mon 29 Mar to Fri 9 Apr. Also in the holidays", "says so")
  r = line("reading log every school day Lena")
  truthy(r.message:find("Off while there is no school: until Wed 6 Jan and Mon 29 Mar to Fri 9 Apr.", 1, true), "said again")
  local log = named("note", "reading log")
  eq(log.meta.due .. " " .. log.meta.skips:sub(1, 10) .. " " .. log.meta.skips:sub(-10), "2027-01-07 2027-03-29 2027-04-09", "left out")
  truthy(easter.meta.skipped:find("note:" .. log.id .. " 2027-03-29", 1, true), "and the holidays know it")
  local again = send(r.offer.op)
  truthy(again.message:find("Tue 22 Dec, every weekday.", 1, true), "with the other button it is every weekday: " .. again.message)
  eq(tostring(named("note", "reading log").meta.school_days) .. tostring(named("note", "reading log").meta.skips), "nilnil", "and nothing is left out")
  send(again.undo)
  r = line("pack lunch every school day")
  truthy(r.message:find("9 Apr. Whose job is it?", 1, true), "nobody's: that is asked first")
  send({ op = "delete", carrier = "event", id = easter.id })
  eq(named("note", "pack lunch").meta.skips, nil, "the holidays are cancelled")
  eq(parse("PE bag every Wednesday Theo").ask.choices[1].label, "Start Wed 13 Jan", "what is for school and is no school day is asked about")
  lib.group[free.id] = nil

  -- Every five days, for two people on their days, one after the other, and a month.
  for text, want in pairs({
    ["water the ferns every 5 days"] = "To-do: water the ferns · starting Tue 22 Dec, every 5 days · nobody yet",
    ["set the table every day Lena Mon Wed Fri, Theo Tue Thu"] = "3 to-dos: set the table · Wed 23 Dec, Fri 25 Dec and Mon 28 Dec, every week · Lena. And 2 to-dos: set the table · starting Tue 22 Dec and Thu 24 Dec, every week · Theo",
    ["Set the table: Lena Mon Wed Fri, Theo Tue Thu"] = "3 to-dos: Set the table · Wed 23 Dec, Fri 25 Dec and Mon 28 Dec, every week · Lena. And 2 to-dos: Set the table · starting Tue 22 Dec and Thu 24 Dec, every week · Theo",
    ["Clean bathroom every Saturday, Theo then Mira then Lena"] = "To-do: Clean bathroom · Sat 26 Dec, every week · Theo, in turns with Mira and Lena",
    ["swimming every Saturday in January"] = "Event: swimming · Sat 2 Jan, every week until Sun 31 Jan · nobody yet",
    ["Lena swimming every Saturday in January and February 10:00"] = "Event: swimming · Sat 2 Jan 10:00, every week until Sun 28 Feb · Lena",
    ["pay the rent every month"] = "To-do: pay the rent · starting Tue 22 Dec, every month · nobody yet",
  }) do eq(parse(text).says, want, text) end

  -- One day.
  for text, on in pairs({ ["school closed Friday 15 January"] = "2027-01-15", ["no school Friday 5 March"] = "2027-03-05", ["teacher training day 12 March"] = "2027-03-12", ["public holiday 26 February"] = "2027-02-26",
    ["snow day"] = TODAY, ["snow day tomorrow"] = "2026-12-23", ["inset day 12 March"] = "2027-03-12", ["no school tomorrow"] = "2026-12-23", ["bank holiday 3 May"] = "2027-05-03" }) do
    r = line(text)
    local made = nil
    for _, row in pairs(lib.group) do if row.categoryId == tax.groups.event and row.meta.date == on and not row.meta.repeats then made = row end end
    truthy(made and r.message:find("homework", 1, true) and r.message:find("off then: no school.", 1, true), text .. ": " .. tostring(r.message))
    truthy(tostring(homework.meta.skips):find(on, 1, true), text .. ": that day")
    send(r.undo)
    eq(homework.meta.skips, nil, text .. ": and back")
  end
  r = line("school closed Thursday 14 January")
  eq(r.offer.label, "Skip what repeats then", "of one day as well")
  eq(rows(named("group", "school closed").id), "+Climbing, -Pack the gym bag, -Water the plants", "what is on that day")
  send(r.undo)
  -- "Kindergarten closed" is about the small one, and Theo's day is not Lena's.
  r = line("kindergarten closed 25 February")
  eq(tostring(r.message:find("homework", 1, true)), "nil", "she goes to school")
  send(r.undo)
  r = line("Theo no school Thursday 25 February")
  eq(tostring(r.message:find("homework", 1, true)), "nil", "nor is it hers when it is his")
  send(r.undo)
  for _, text in ipairs({ "Mira teacher training day 12 March", "no school run on Friday", "ask when the school closes", "off to school early on Friday", "school drop off" }) do
    eq(FH.away.absence(text, FH.ui.people(tax), text:find("^Mira") and mira or nil, { date = "2027-03-12" }) == "school" and text or nil, nil, "no day without school")
  end
  eq(FH.away.absence("School closed", FH.ui.people(tax), nil, { date = "2027-01-15", time = "12:00" }), nil, "closed from noon on is a day with school")

  -- Paused: said on its row, and one tap to go on in its menu.
  local cat = lib.note[add("note", "todo", "Brush the cat", { status = "open", due = TODAY, repeats = "daily" }, lena)]
  local function shown(row, scope)
    local data = { persons = { items = { lib.group[lena] } }, events = { items = row.meta.date and { row } or {} }, todos = { items = row.meta.due and { row } or {} } }
    return FH.hub.item_html(FH.hub.agenda(TODAY, data, TODAY, "2027-02-20")[1], env(), scope or "up")
  end
  send({ op = "skip_until", rule = "todo_due", id = cat.id, date = "2027-01-11" })
  local html = shown(cat)
  truthy(html:find("every day, paused until Mon 11 Jan", 1, true), "in the list of what comes")
  truthy(html:find("Off until this one.", 1, true) and html:find(">Go on now</button>", 1, true), "and in its menu")
  truthy(shown(cat, "week"):find(">Go on now</button>", 1, true), "of the week as well")
  truthy(FH.hub.skipped_html({ today = TODAY, owners = {} }, { events = { items = {} }, todos = { items = { cat } } }, env()):find("<span>paused until Mon 11 Jan</span>.*>Do it today</button>.*>Go on now</button>"), "and under what is skipped today")
  -- From the week she looks at, and not from tomorrow on.
  r = send({ op = "end_pause", rule = "todo_due", id = cat.id, date = "2027-01-04", from = "2027-01-04" })
  eq(r.message, "Brush the cat: goes on from Mon 4 Jan.", "from that day")
  eq(cat.meta.due .. " " .. cat.meta.called_off:sub(-10), "2027-01-04 2027-01-03", "the days before it stay off")
  send(r.undo)
  r = send({ op = "end_pause", rule = "todo_due", id = cat.id, date = TODAY })
  eq(r.message .. " " .. cat.meta.due .. tostring(cat.meta.skips), "Brush the cat: the pause is over. Next time Tue 22 Dec. 2026-12-22nil", "or all of it")
  eq(shown(cat):find("aused until", 1, true), nil, "no word of it")
  send({ op = "skip", rule = "todo_due", id = cat.id, date = TODAY })
  eq(shown(cat):find("aused until", 1, true), nil, "nor of one that was skipped once")
  -- Two weekdays are paused together, and go on together.
  local tue = lib.group[add("group", "event", "Judo", { date = "2026-12-22", time = "16:00", repeats = "weekly" }, theo)]
  local thu = lib.group[add("group", "event", "Judo", { date = "2026-12-24", time = "16:00", repeats = "weekly" }, theo)]
  r = send({ op = "skip_until", rule = "event_date", id = tue.id, from = TODAY, stop = "2027-01-11 " .. thu.id })
  eq(r.message, "Judo: off from Tue 22 Dec to Thu 7 Jan. It goes on Tue 12 Jan.", "one press of the menu")
  r = send({ op = "end_pause", rule = "event_date", id = tue.id, date = TODAY, days = tostring(thu.id) })
  eq(tostring(tue.meta.skips) .. tostring(thu.meta.skips) .. " " .. r.message, "nilnil Judo: the pause is over. Next time Tue 22 Dec.", "both")

  -- Theo has Lena's turn this once, and is ill then: it is his, and not in turns with himself.
  local table_id = add("note", "todo", "Set the table", { status = "open", due = "2027-02-03", repeats = "weekly", with = "in turns with Theo", usually = "Lena Example" }, theo)
  r = line("Theo sick 3 to 5 February")
  local ill = nil
  for id, row in pairs(lib.group) do if row.meta.date == "2027-02-03" then ill = id end end
  for _, one in ipairs(FH.away.list(env(), lib.group[ill]).rows) do
    if one.row.id == table_id then eq(one.who .. " " .. tostring(one.preset and one.preset == lena), "Theo true", "and Lena is the one to ask") end
  end
  truthy(FH.away.form_html(lib.group[ill], FH.away.list(env(), lib.group[ill])):find("Theo · every Wed · Wed 3 Feb", 1, true), "said so")
  send(r.undo)
  lib.note[table_id] = nil

  -- For how long: a press for what is usual.
  local function buttons(item, away)
    local e, out = env(), {}
    e.away_rows = away
    for value, label in FH.hub.pauses_html(item, item.date, nil, e):gmatch('value="([^"]+)">([^<]+)<') do out[#out + 1] = label .. " (" .. value .. ")" end
    return table.concat(out, "; ")
  end
  free = lib.group[add("group", "event", "School holidays", { date = "2026-12-24", ends_on = "2027-01-10" })]
  eq(buttons({ date = TODAY, repeats = "daily" }, { free }), "1 week, until Tue 29 Dec (2026-12-29); 2 weeks, until Tue 5 Jan (2027-01-05); After the holidays, on Mon 11 Jan (2027-01-11)", "every day")
  eq(buttons({ date = TODAY, repeats = "weekly" }), "2 weeks, until Tue 5 Jan (2027-01-05); 4 weeks, until Tue 19 Jan (2027-01-19)", "every week")
  eq(buttons({ date = TODAY, repeats = "weekly", until_day = "2026-12-29" }), "", "not after its end")

  -- The bins can be paused before they are anybody's chore.
  local home = add("group", "residence", "Our Flat", { trash_days = { "thursday" } })
  r = send({ op = "skip_until", rule = "bin_day 2026-12-24", id = home, from = "2026-12-24", date = "2027-01-11" })
  eq(r.message, "Bins out: Our Flat: not on Thu 24 Dec, Thu 31 Dec and Thu 7 Jan. It goes on Thu 14 Jan.", "said")
  local bins = named("note", "Bins out: Our Flat")
  eq(bins.meta.due .. " " .. bins.meta.called_off, "2027-01-14 2026-12-24, 2026-12-31, 2027-01-07", "a chore of nobody that is paused")
  send(r.undo)
  eq(named("note", "Bins out: Our Flat"), nil, "one Undo")

  -- One week Lena, one week Theo. Monday the 28th is his.
  r = line("Lay the breakfast table every day, one week Lena, one week Theo")
  truthy(r.message:find("in turns with Theo, a week each", 1, true), "said: " .. r.message)
  local lay = named("note", "Lay the breakfast table")
  eq(lay.meta.turns_by .. " " .. lay.meta.repeats .. " " .. lay.ownerId, "week daily " .. lena, "by the week")
  send({ op = "done", rule = "todo_due", id = lay.id, due = TODAY })
  eq(lay.ownerId .. " " .. lay.meta.due, lena .. " 2026-12-23", "tomorrow it is hers again")
  lay.meta.due = "2026-12-27"
  eq(FH.rules.as_of(lay, "2026-12-28", env().people).ownerId, theo, "from Monday on it is his")
  eq(FH.rules.as_of(lay, "2027-01-03", env().people).ownerId, theo, "until Sunday")
  eq(FH.rules.as_of(lay, "2027-01-04", env().people).ownerId, lena, "and then hers")
  lay.meta.due = TODAY
  lay.ownerId = lena
  r = send({ op = "move", rule = "todo_due", id = lay.id, span = "every", first_on = TODAY, only = TODAY, person_id = tostring(lena), with = "in turns with Theo", turns_by = "" })
  eq(tostring(lay.meta.turns_by) .. " " .. r.message, "nil Lay the breakfast table: from now on Lena in turns with Theo. Lena has Tue 22 Dec.", "every day another one")
  send(r.undo)
  eq(named("note", "Lay the breakfast table").meta.turns_by, "week", "undone")
  send({ op = "move", rule = "todo_due", id = lay.id, span = "every", person_id = tostring(lena), with = "" })
  eq(named("note", "Lay the breakfast table").meta.turns_by, nil, "no turns, no weeks")
  send({ op = "delete", carrier = "todo", id = lay.id })

  -- The bag of a Tuesday that is over is no debt: a day later it is let go, and the next one is up.
  line("Pack the swim bag every Tuesday Lena")
  local bag = named("note", "Pack the swim bag")
  eq(bag.meta.let_go, true, "it is let go")
  eq(FH.rules.as_of(bag, "2026-12-23", env().people), bag, "a day late it may still help")
  local later = FH.rules.as_of(bag, "2026-12-24", env().people)
  eq(later.meta.due .. " " .. later.lapsed.missed, "2026-12-29 2026-12-22", "then it is the next one")
  r = send({ op = "move", rule = "todo_due", id = bag.id, only = TODAY, span = "every", let_go = "" })
  eq(tostring(bag.meta.let_go) .. " " .. r.message, "false Pack the swim bag: stays until it is ticked.", "or not")
  eq(FH.rules.as_of(bag, "2026-12-24", env().people), bag, "late then")
  send({ op = "delete", carrier = "todo", id = bag.id })
  eq(FH.rules.as_of({ ownerId = mira, meta = { due = TODAY, over_after = "2026-12-24" } }, "2026-12-24", {}).meta.status, nil, "what Helga does while they are away")
  eq(FH.rules.as_of({ ownerId = mira, meta = { due = TODAY, over_after = "2026-12-24" } }, "2026-12-25", {}).meta.status, "done", "is over with the trip")

  -- It is there already: it changes hands, and is not there twice.
  local lay2 = lib.note[add("note", "todo", "Lay the breakfast table", { status = "open", due = TODAY, repeats = "daily" }, mira)]
  for text, by in pairs({ ["Lena and Theo take turns laying the breakfast table"] = "nil", ["Lay the breakfast table, one week Lena, one week Theo"] = "week", ["Lena and Theo take turns laying the breakfast table, a week each, from now on"] = "week" }) do
    r = line(text)
    eq(lay2.ownerId .. " " .. tostring(lay2.meta.with) .. " " .. tostring(lay2.meta.turns_by), lena .. " in turns with Theo " .. by, text)
    send(r.undo)
    eq(lay2.ownerId .. " " .. tostring(lay2.meta.with) .. " " .. tostring(lay2.meta.turns_by), mira .. " nil nil", "undone")
  end
  -- The same job in other words is said to be there.
  local lays = FH.capture.parse("Lay breakfast table every day", { today = TODAY, people = env().people, me = env().me })
  truthy(FH.asks.preview(lays, { text = "Lay breakfast table every day" }, env()).text:find("“Lay the breakfast table” is there already, every day.", 1, true), "said before it is there twice")
  send({ op = "delete", carrier = "todo", id = lay2.id })

  -- Who is away for some days goes on another day as a whole, or a day less.
  local gone = lib.group[add("group", "event", "Jonas away", { date = "2027-02-08", ends_on = "2027-02-12" }, mira)]
  r = send({ op = "move", rule = "event_date", id = gone.id, date = "2027-02-09" })
  eq(gone.meta.date .. " " .. gone.meta.ends_on .. " " .. r.message:match("^[^.]+"), "2027-02-09 2027-02-13 Jonas away: moved to Tue 9 Feb until Sat 13 Feb", "all of it")
  send(r.undo)
  r = send({ op = "move", rule = "event_date", id = gone.id, day = "2027-02-10", begins = "2027-02-08", date = "2027-02-09", span = "every" })
  eq(gone.meta.date .. " " .. gone.meta.ends_on, "2027-02-09 2027-02-12", "the first day is another one, and the last one stays")
  send(r.undo)
  local fine, out = pcall(send, { op = "move", rule = "event_date", id = gone.id, day = "2027-02-10", begins = "2027-02-08", date = "2027-02-09", span = "once" })
  truthy(not fine or tostring(out.error or out.message):find("about all of them", 1, true), "not of one day")
  eq(gone.meta.date, "2027-02-08", "nothing was changed")
  lib.group[gone.id] = nil

  -- What was stopped is offered again under Today, like what was removed.
  local pots = lib.group[add("group", "event", "Pottery class", { date = TODAY, time = "18:00", repeats = "weekly" }, mira)]
  send({ op = "move", rule = "event_date", id = pots.id, repeats_until = "2026-12-29", stop = true })
  local kept = A.removed(TODAY)[1]
  eq(kept.text .. " " .. tostring(kept.stopped), "Pottery class, the last one is Tue 29 Dec true", "kept")
  eq(send({ op = "bring_back", key = kept.key }).message .. " " .. tostring(pots.meta.repeats_until), "Pottery class: it goes on. nil", "it goes on")
  r = send({ op = "move", rule = "event_date", id = pots.id, repeats_until = "2026-12-29", stop = true })
  send(r.undo)
  for _, one in ipairs(A.removed(TODAY)) do truthy(not one.text:find("^Pottery class"), "undone, nothing is offered") end
  lib.group[pots.id] = nil

  -- The lesson of that day was skipped before: its bag is for nothing as well, and is said so.
  local judo2 = lib.group[add("group", "event", "Fencing", { date = "2027-03-02", time = "17:00", repeats = "weekly", skips = "2027-03-02", called_off = "2027-03-02" }, theo)]
  local kit = lib.note[add("note", "todo", "Pack the fencing kit", { status = "open", due = "2027-03-02", repeats = "weekly" }, theo)]
  local trip = lib.group[add("group", "event", "Theo class trip", { date = "2027-03-01", ends_on = "2027-03-03" }, theo)]
  for _, one in ipairs(FH.away.list(env(), trip).rows) do if one.row.id == kit.id then eq(tostring(one.on) .. " " .. table.concat(one.rounds, " "), "true 2027-03-02", "ticked at once") end end
  lib.group[judo2.id], lib.note[kit.id], lib.group[trip.id] = nil, nil, nil

  -- Another hour, or another day of the month, of what is there: asked, and one press changes that one.
  send({ op = "capture", text = "Theo kayaking Mondays 17:00" })
  local function kayak() local list = {} for _, row in pairs(lib.group) do if tostring(row.name):lower() == "kayaking" then list[#list + 1] = row.meta.date .. " " .. row.meta.time .. (row.meta.repeats_until and " to " .. row.meta.repeats_until or "") end end table.sort(list) return table.concat(list, ", ") end
  eq(kayak(), "2026-12-28 17:00", "one")
  local boat = parse("kayaking Mondays 17:30")
  eq(boat.says .. " " .. boat.ask.choices[1].label, "kayaking at 17:30 on Mon, from now on, instead of 17:00 Make a new entry", "Add changes it")
  r = line("kayaking Mondays 17:30")
  eq(kayak(), "2026-12-28 17:30", r.message)
  send(r.undo)
  eq(send({ op = "capture", text = "kayaking Mondays 17:30", kind = "event", touched = "kind" }).message:find("Event “kayaking” added", 1, true), 1, "or it is one more")
  clear("kayaking")
  send({ op = "capture", text = "Theo kayaking Mondays 17:00" })
  eq(parse("kayaking Mondays 17:30 from February").says, "kayaking: at 17:30 instead of 17:00, from Mon 1 Feb", "from a day on")
  r = send({ op = "capture", text = "kayaking Mondays 17:30 from February" })
  eq(kayak(), "2026-12-28 17:00 to 2027-01-31, 2027-02-01 17:30", r.message)
  send(r.undo)
  eq((parse("Lena kayaking Mondays 17:30").ask or {}).text, "School holidays until Sun 10 Jan.", "hers is another one")
  clear("kayaking")
  send({ op = "capture", text = "pay the piper on the 1st of every month" })
  local rent = parse("pay the piper on the 3rd of every month").ask
  eq(rent.text .. " " .. rent.choices[1].label, "“pay the piper” is there already, every month on the 1st. Change it to the 3rd", "another day of the month")
  send(rent.choices[1].op)
  eq(rounds("pay the piper"), "2027-01-03 monthly", "that one")
  clear("pay the piper")

  -- A chore that is nobody's, and now said again with whose it is.
  local tray = add("note", "todo", "Clean the litter box", { status = "open", due = TODAY, repeats = "daily" })
  for _, words in ipairs({ "Lena cleans the litter box every day", "Lena empties the litter box every day", "clean the litter box Lena every day" }) do
    local ask = parse(words).ask
    eq(ask and ask.choices[1].label, "Give “Clean the litter box” to Lena, from now on", words)
    eq(ask and ask.choices[2].label, "Don't add it again", words)
  end
  for _, words in ipairs({ "Lena cleans the litter box every Monday", "Lena cleans the shed every day" }) do
    local ask = parse(words).ask
    truthy(not (ask and tostring(ask.choices[1].label):find("Give", 1, true)), words .. " is another one")
  end
  eq(parse("Mira and Lena take turns with the litter box every day").says, "Clean the litter box: Mira and Lena in turns, from Tue 22 Dec on", "in turns")
  send(parse("Lena cleans the litter box every day").ask.choices[1].op)
  eq(lib.note[tray].ownerId, lena, "it is hers")
  eq(parse("Lena cleans the litter box every day").ask.text, "“Clean the litter box” is Lena's already, every day.", "and once more")
  lib.note[tray] = nil

  -- One lesson was moved once: what comes every week is meant all the same.
  send({ op = "capture", text = "Theo kayaking Mondays 17:00" })
  send({ op = "capture", text = "kayaking moves to Tuesday 29 December" })
  eq(parse("kayaking is at 18:00 from now on").kind, "move", "it is read")
  send({ op = "capture", text = "kayaking is at 18:00 from now on" })
  local every, once
  for _, row in pairs(lib.group) do if row.name == "kayaking" then if row.meta.repeats then every = row.meta.time else once = row.meta.time end end end
  eq(tostring(every) .. " " .. tostring(once), "18:00 17:00", "the one that was moved stays")
  clear("kayaking")
  -- The same in other words.
  send({ op = "capture", text = "Theo kayaking Mondays 17:00" })
  eq(parse("pause kayaking for 2 weeks").says, parse("pause kayaking until 5 January").says, "for so long")
  eq(parse("kayaking not this Monday").says, parse("no kayaking this Monday").says, "not then")
  truthy(tostring(parse("kayaking on Wednesdays instead of Mondays").says):find("Wed", 1, true), "instead of")
  truthy(tostring(parse("kayaking starts at 17:30 from February").says):find("17:30, from Mon 1 Feb on", 1, true), tostring(parse("kayaking starts at 17:30 from February").says))
  clear("kayaking")
  -- "Is over" ends it, and what is packed for it may end with it.
  send({ op = "capture", text = "Theo kayaking Mondays 17:00" })
  local sack = add("note", "todo", "Pack the kayaking bag", { status = "open", due = "2026-12-28", repeats = "weekly" })
  truthy(tostring(parse("kayaking is over").says):find("Stop kayaking after Mon 28 Dec", 1, true), tostring(parse("kayaking is over").says))
  r = send({ op = "stop_series", rule = "event_date", id = named("group", "kayaking").id, date = "2027-01-04" })
  eq(r.offer and r.offer.label, "Stop Pack the kayaking bag too", r.message)
  send(r.offer.op)
  eq(lib.note[sack].meta.repeats_until, "2026-12-28", "with the last lesson")
  lib.note[sack] = nil
  clear("kayaking")
  -- Another day, said with the turns.
  local floor = add("note", "todo", "Mop the floor", { status = "open", due = "2026-12-26", repeats = "weekly" }, mira)
  r = send({ op = "capture", text = "mop the floor every Sunday, Mira and Lena take turns" })
  eq(lib.note[floor].meta.due .. " " .. lib.note[floor].meta.with .. " " .. r.message, "2026-12-27 in turns with Lena Mop the floor: from now on Mira in turns with Lena. Mira has Sun 27 Dec.", "both change")
  lib.note[floor] = nil
  -- "Off until" is a pause, and no end.
  send({ op = "capture", text = "Theo kayaking Mondays 17:00" })
  for _, words in ipairs({ "kayaking off until 10 January", "kayaking is off until 10 January" }) do
    truthy(not tostring(parse(words).says):find("Stop", 1, true) and tostring(parse(words).says):find("28 Dec", 1, true), words .. ": " .. tostring(parse(words).says))
  end
  clear("kayaking")
  -- A chore that was ticked late keeps its weekday when it comes less often.
  local paper = add("note", "todo", "Sort the paper", { status = "open", due = "2026-12-28", repeats = "weekly", done_on = TODAY })
  r = send({ op = "capture", text = "sort the paper every 2 weeks instead" })
  eq(lib.note[paper].meta.due .. " " .. lib.note[paper].meta.repeats, "2027-01-04 biweekly", r.message)
  lib.note[paper] = nil
  -- A whole week of a daily job, and only the days that are not his anyway.
  local pans = add("note", "todo", "Scrub the pans", { status = "open", due = TODAY, repeats = "daily", with = "in turns with Theo" }, lena)
  eq(parse("Mira does the pans next week").says, "Give “Scrub the pans” to Mira, Mon 28 Dec to Sun 3 Jan", "all of it")
  eq(parse("Theo does the pans this week").says, "Give “Scrub the pans” to Theo, Tue 22 Dec, Thu 24 Dec and Sat 26 Dec", "what is Lena's")
  r = send({ op = "capture", text = "Mira does the pans next week" })
  eq(r.message, "Scrub the pans: Mira has it Mon 28 Dec to Sun 3 Jan.", "said")
  local stands
  for id, row in pairs(lib.note) do if row.name == "Scrub the pans" and id ~= pans then stands = row end end
  eq(stands.meta.due .. " " .. stands.meta.repeats_until .. " " .. tostring(stands.ownerId == mira) .. " " .. #lib.note[pans].meta.skips, "2026-12-28 2027-01-03 true " .. (7 * 12 - 2), "an entry of its own")
  send(r.undo)
  eq(tostring(lib.note[pans].meta.skips), "nil", "undone")
  clear("Scrub the pans")

  -- On two weekdays in turns: Friday is this week's, and both of the next week are the other one's.
  send({ op = "capture", text = "Beat the rugs Tuesdays and Fridays Mira and Theo take turns, a week each" })
  local rugs = {}
  for _, row in pairs(lib.note) do if row.name == "Beat the rugs" then rugs[#rugs + 1] = row.meta.due .. " " .. (row.ownerId == mira and "Mira" or "Theo") .. " " .. row.meta.with end end
  table.sort(rugs)
  eq(table.concat(rugs, ", "), "2026-12-22 Mira in turns with Theo, 2026-12-25 Mira in turns with Theo", "both in one week")
  clear("Beat the rugs")
  send({ op = "capture", text = "Beat the rugs Mondays and Fridays Mira and Theo take turns, a week each" })
  rugs = {}
  for _, row in pairs(lib.note) do if row.name == "Beat the rugs" then rugs[#rugs + 1] = row.meta.due .. " " .. (row.ownerId == mira and "Mira" or "Theo") .. " " .. row.meta.with end end
  table.sort(rugs)
  eq(table.concat(rugs, ", "), "2026-12-25 Mira in turns with Theo, 2026-12-28 Theo in turns with Mira", "and in two")
  clear("Beat the rugs")
  -- Without that they go one by one: two of them have a day each, and three days go round.
  local function whose(text)
    local listed_as = {}
    r = send({ op = "capture", text = text })
    for _, row in pairs(lib.note) do
      if row.name:find("^Beat the rugs") then listed_as[#listed_as + 1] = row.meta.due .. " " .. FH.hub.person_in(env(), row.ownerId).short .. " " .. tostring(row.meta.with) end
    end
    table.sort(listed_as)
    send(r.undo)
    return table.concat(listed_as, ", ")
  end
  eq(whose("Beat the rugs Tuesdays and Fridays Mira and Theo take turns"), "2026-12-22 Mira nil, 2026-12-25 Theo nil", "a day each")
  eq(r.message:match("Tue Mira, Fri Theo"), "Tue Mira, Fri Theo", r.message)
  eq(whose("Beat the rugs Tuesdays, Thursdays and Saturdays Mira and Theo take turns"), "2026-12-22 Mira in turns with Theo, 2026-12-24 Theo in turns with Mira, 2026-12-26 Mira in turns with Theo", "three days")
  eq(whose("Beat the rugs Tuesdays and Fridays Mira, Theo and Lena take turns"), "2026-12-22 Mira in turns with Lena, Theo, 2026-12-25 Theo in turns with Mira, Lena", "three of them")
  local drives = FH.actions.turn_days({ kind = "event", repeats = "weekly", with = "in turns with Mira, Lena" }, { "2026-12-25", "2026-12-22" }, env())
  eq(drives.said .. " " .. drives["2026-12-22"].with .. " " .. drives["2026-12-25"].with, "Tue Mira, Fri Lena Mira Lena", "of an event")
  eq(parse("Mira and Lena take turns beating the rugs every Tuesday and Friday").ask.choices[1].label, "A week each instead", "or by the week")
  eq(FH.capture.parse("Mira and Lena take Theo to rowing in turns every Monday 16:00", { today = TODAY, people = env().people }).with, "in turns with Mira, Lena", "the turns are not lost")
  -- "Like this from now on" is about what the form says.
  line("Lena rowing every Tuesday 17:00")
  local rowing = named("group", "rowing")
  send({ op = "move", rule = "event_date", id = rowing.id, only = "2026-12-29", span = "once", time = "18:00" })
  local other_hour = nil
  for _, row in pairs(lib.group) do if row.meta.round_of == rowing.id then other_hour = row end end
  r = send({ op = "move", rule = "event_date", id = other_hour.id, span = "always", time = "16:30" })
  eq(rowing.meta.time .. " " .. r.message:match("now at 16:30"), "16:30 now at 16:30", "her last word")
  for id, row in pairs(lib.group) do if row.name == "rowing" then lib.group[id] = nil end end
  -- From one weekday to another, for once or every week.
  for words, want in pairs({ ["homework Lena mon to thu"] = "homework weekly 3", ["school run mon to fri 7:40 Mira"] = "school run weekdays 0", ["gym mon to wed"] = "gym nil 0", ["empty the dishwasher weekdays Lena, weekends Theo"] = "empty the dishwasher weekdays 0", ["Lena does the dishes on weekdays, Theo on weekends"] = "dishes weekdays 0" }) do
    local got = FH.capture.parse(words, { today = TODAY, people = env().people })
    eq(got.title .. " " .. tostring(got.repeats) .. " " .. #(got.also or {}), want, words)
  end
  eq(FH.capture.parse("empty the dishwasher weekdays Lena, weekends Theo", { today = TODAY, people = env().people }).more[1], "empty the dishwasher every saturday and sunday Theo", "and the other two days")
  local gym = parse("gym mon to wed").ask
  eq(gym.choices[1].label .. ": " .. gym.choices[1].op.text, "Every Mon to Wed: gym every monday, tuesday and wednesday", "asked")
  r = send(send({ op = "capture", text = "gym mon to wed" }).offer.op)
  eq(r.message:match("^3 [%a%-]+ added"), "3 events added", "after saving as well: " .. r.message)
  send(r.undo)
  for id, row in pairs(lib.group) do if row.name == "gym" then lib.group[id] = nil end end
  eq((parse("painters mon to wed").ask or {}).text, nil, "painters come once")
  eq((parse("Lena away mon to wed").ask or {}).text, nil, "and so is she away")
  -- One that would be over before its first time.
  local never, refused = post({ op = "capture", text = "Lena guitar every Wednesday 17:00 until 22 December" })
  eq(refused, 400, tostring(never.error))
  -- "Skip" and the name of a chore; and the holiday that took Theo's turn.
  local mop = add("note", "todo", "Mop the hall", { status = "open", due = "2027-01-04", repeats = "weekly", with = "in turns with Theo" }, lena)
  calendar()
  local skip = parse("skip mop the hall").ask.choices[1]
  eq(skip.label .. " " .. skip.op.date, "Skip Mop the hall on Mon 4 Jan 2027-01-04", "the next one")
  send({ op = "capture", text = "Family holiday in Italy 9 to 13 January", person_id = "all" })
  local italy2 = named("group", "Family holiday in Italy")
  r = send({ op = "away", carrier = "event", id = italy2.id, starts = "2027-01-09", ends = "2027-01-13", items = { "note:" .. mop } })
  eq((r.offer or {}).label, "Theo does Mop the hall on Mon 18 Jan instead", r.message)
  r = send(r.offer.op)
  local hall = lib.note[mop]
  eq(tostring(hall.ownerId == theo) .. " " .. hall.meta.due .. " " .. hall.meta.with, "true 2027-01-18 in turns with Lena", r.message)
  lib.group[italy2.id] = nil
  clear("Mop the hall")
  -- No day of its own: done late, the next one is as far off as ever, and the plan is one tap away.
  r = send({ op = "capture", text = "Descale the coffee machine every 6 weeks" })
  local machine = named("note", "Descale the coffee machine")
  eq(tostring(machine.meta.from_done), "true", r.message)
  machine.meta.due = "2026-11-18"
  r = send({ op = "done", rule = "todo_due", id = machine.id, due = "2026-11-18" })
  eq(r.message .. " " .. (r.offer or {}).label .. " " .. machine.meta.due, "Done: Descale the coffee machine. Next time Tue 2 Feb, counted from today. Keep to Wed 30 Dec 2027-02-02", "counted from today")
  eq(send(r.offer.op).message .. machine.meta.due, "Descale the coffee machine: next time Wed 30 Dec.2026-12-30", "or as it was planned")
  machine.meta.due, machine.meta.done_on = "2026-12-21", nil
  eq(send({ op = "done", rule = "todo_due", id = machine.id, due = "2026-12-21" }).message, "Done: Descale the coffee machine. Next time Mon 1 Feb.", "a day late is on time")
  send({ op = "move", rule = "todo_due", id = machine.id, only = machine.meta.due, span = "every", date = "2027-01-30" })
  eq(tostring(machine.meta.from_done), "nil", "put on a day, it keeps that")
  clear("Descale the coffee machine")
  for words, want in pairs({ ["pay the rent every 3 months"] = "nil", ["clean the oven every 3 weeks"] = "true", ["change the bedding every other Saturday"] = "nil", ["vacuum every week"] = "nil" }) do
    eq(tostring(FH.capture.parse(words, { today = TODAY, people = env().people }).from_done), want, words)
  end
  -- Two names without "in turns".
  local pair = parse("Vacuum Mira and Theo every Saturday")
  truthy(pair.says:find("Vacuum · Sat 26 Dec, every week · Mira, with Theo", 1, true), pair.says)
  eq(pair.ask.choices[1].label .. ": " .. pair.ask.choices[1].op.text, "In turns: Vacuum Mira and Theo every Saturday in turns", "asked")
  eq(FH.capture.parse(pair.ask.choices[1].op.text, { today = TODAY, people = env().people }).with, "in turns with Theo", "and understood")
  -- Other words for a rhythm.
  for words, want in pairs({ ["Yoga alternate Mondays 19:30"] = "Yoga biweekly", ["Alternate Thursdays bins"] = "bins biweekly", ["Babysitter first and third Friday"] = "Babysitter month_weekday", ["Music school Theo Tue 16:00 weekly not in the holidays"] = "Music school Theo weekly",
    ["Bath Lena and Theo every Saturday"] = "Bath Lena and Theo weekly", ["Football Theo Tue and Thu 16:00 for 8 weeks"] = "Football Theo weekly", ["Bathroom rota: Mira Theo Lena each week"] = "Bathroom rota weekly" }) do
    local got = FH.capture.parse(words, { today = TODAY, people = env().people })
    eq(got.title .. " " .. tostring(got.repeats), want, words)
  end
  eq(FH.capture.parse("piano Lena Tue 16:00 10 lessons from 12 January", { today = TODAY, people = env().people }).until_day, "2027-03-16", "ten lessons")
  -- Ten lessons are ten when they begin after the holidays.
  send({ op = "capture", text = "Karate Theo Mondays 16:00 10 times", touched = "date", date = "2027-01-11" })
  eq(named("group", "Karate").meta.repeats_until, "2027-03-15", "all ten")
  clear("Karate")
  -- Two of Theo's turns went by, and Mira does it: he can have the next one, which would be hers.
  local mopped = add("note", "todo", "Mop the attic", { status = "open", due = "2026-12-05", repeats = "weekly", with = "in turns with Mira" }, theo)
  calendar()
  r = send({ op = "done", rule = "todo_due", id = mopped, due = "2026-12-05" })
  eq(r.message .. " " .. (r.offer or {}).label, "Done: Mop the attic. Next: you, Sat 26 Dec. Theo takes Sat 26 Dec instead", "the one just named")
  r = send(r.offer.op)
  truthy(r.message:find("given to Theo", 1, true) or r.message:find("Theo", 1, true), r.message)
  clear("Mop the attic")
  -- Nothing is off in the holidays: said once, and not asked again.
  add("group", "event", "Puppet theatre", { date = "2026-12-24", time = "16:00", repeats = "weekly" }, lena)
  local no_school = lib.group[add("group", "event", "Winter break, no school", { date = "2026-12-24", ends_on = "2027-01-06" })]
  calendar()
  r = send({ op = "away", carrier = "event", id = no_school.id, starts = "2026-12-24", ends = "2027-01-06" })
  eq(r.message or r.error, "Nothing is skipped. It all goes on.", "an empty list is an answer")
  truthy(tostring(no_school.meta.goes_on):find("Puppet theatre", 1, true), tostring(no_school.meta.goes_on))
  -- On two days a week, in term time: what is said, and who is asked, is as for one.
  r = send({ op = "capture", text = "Marimba Theo Mondays and Fridays 16:00 during term" })
  truthy(r.message:find("Off while there is no school: until Wed 6 Jan", 1, true) and not r.message:find("No school holidays", 1, true), r.message)
  eq(r.offer.choices[1].op.op .. #r.offer.choices[1].op.ops, "each_day2", "for both days")
  send(r.offer.choices[1].op)
  for _, row in pairs(lib.group) do if row.name == "Marimba" then eq(tostring(row.meta.with), r.offer.choices[1].label, "on each") end end
  clear("Marimba")
  clear("Puppet theatre")
  lib.group[no_school.id] = nil
  -- "Instead of" somebody: the one that is hers, and nothing is written beside it.
  local function meant(text) calendar() return FH.asks.move(text, env()) or {} end
  add("group", "event", "Fetch the twins", { date = "2026-12-23", time = "12:30", repeats = "weekly", with = "Lena" }, theo)
  local story = add("note", "todo", "Read the bedtime story", { status = "open", due = "2026-12-24", repeats = "weekly" }, theo)
  calendar()
  eq(meant("Mira fetches the twins on Wednesday instead of Lena").says, "Mira does “Fetch the twins”, Wed 23 Dec 12:30, instead of Lena, only this time", "who goes along")
  eq(meant("Mira instead of Lena fetches the twins on Wednesday").op.with, "Mira", "the other way round")
  r = meant("Mira reads the bedtime story on Thursday instead of Theo")
  eq((r.says or "nil") .. " " .. tostring((r.op or {}).id == story), "Give “Read the bedtime story” on Thu 24 Dec to Mira, only this time true", "a chore")
  send(r.op)
  eq(lib.note[story].ownerId .. " " .. tostring(lib.note[story].meta.usually), mira .. " Theo Example", "once")
  eq(tostring(meant("Mira reads the bedtime story on Friday instead of Theo").says), "nil", "not on a day that it is not on")
  clear("Fetch the twins")
  clear("Read the bedtime story")
  -- What ends after it was changed on the way ends on the day that was said.
  send({ op = "capture", text = "Lena oboe lesson every Wednesday 17:00" })
  calendar()
  send(meant("oboe lesson moves to Thursday from 1 February").op)
  calendar()
  eq(line("Stop oboe lesson after 24 March").message, "oboe lesson: the last one is Thu 18 Mar.", "the part that runs then")
  local ends = {}
  for _, row in pairs(lib.group) do if row.name == "oboe lesson" then ends[#ends + 1] = tostring(row.meta.repeats_until):sub(1, 10) end end
  table.sort(ends)
  eq(ends[2], "2027-03-18", table.concat(ends, " "))
  eq(line("Stop oboe lesson after 20 January").message, "oboe lesson: the last one is Wed 20 Jan.", "the part that runs now")
  clear("oboe lesson")
  -- A routine of several weekdays: missed is over, and nothing red the day after.
  local grown = { { id = 1, name = "Mira Example" }, { id = 7, name = "Jonas Example" } }
  local function read_as(text) return FH.capture.parse(text, { today = TODAY, people = grown }) end
  send({ op = "capture", text = "Tuck in the bears Tue Thu Mira, Fri Sat Lena" })
  local tucks = {}
  for _, row in pairs(lib.note) do if row.name == "Tuck in the bears" then tucks[#tucks + 1] = tostring(row.meta.let_go) end end
  eq(table.concat(tucks, " "), "true true true true", "on four days, of two of them")
  clear("Tuck in the bears")
  eq(tostring(read_as("Tuck in the twins every Mon, Wed and Fri").let_go), "true", "on three")
  eq(tostring(read_as("Water the ferns every Mon and Thu").let_go), "nil", "on two it waits")
  eq(tostring(read_as("Rent every Mon, Wed and Fri").let_go), "nil", "what is paid waits")
  local soft = FH.hub.item_html({ key = "tuck", chip = "", title = "Tuck in the twins", rule = "todo_due", carrier = "todo", id = 1, days = -1, late = 1, let_go = true, date = "2026-12-21", due = "2026-12-21", repeats = "weekly" }, env(), "today")
  truthy(soft:find("not ticked yesterday", 1, true) and not soft:find("fh-item--late", 1, true), soft)
  -- "After the last time" is no name.
  r = read_as("Change the water filter every 3 months after the last time")
  eq(r.title .. " " .. tostring(r.from_done), "Change the water filter true", "counted from when it was done")
  -- Shifts of several days, and "can't": what they have then is offered.
  send({ op = "capture", text = "Sort the socks every Monday Mira" })
  calendar()
  eq((send({ op = "capture", text = "Mira night shift 4 to 8 January" }).offer or {}).label, "Skip or give away what Mira has then", "shifts")
  eq((send({ op = "capture", text = "Mira can't on 11 January" }).offer or {}).label, "Skip or give away what Mira has then", "one day")
  clear("Sort the socks")
  clear("night shift")
  clear("Mira can't")
  -- What "I" do, and what somebody does every week from now on, is about the entry that is there.
  local fetch_it = add("group", "event", "Pick up Theo", { date = "2026-12-23", time = "15:30", repeats = "weekly", with = "Lena" }, theo)
  local mine = nil
  for _, p in ipairs(env().people) do if p.id == mira then mine = p end end
  local function i_say(text)
    calendar()
    local e = env()
    e.me = mine
    return FH.asks.move(text, e) or {}
  end
  for _, words in ipairs({ "I pick up Theo on Wednesday", "I'll pick up Theo on Wednesday", "I am picking up Theo on Wednesday", "I'm picking up Theo on Wednesday" }) do
    eq(i_say(words).says, "Mira does “Pick up Theo”, Wed 23 Dec 15:30, instead of Lena, only this time", words)
  end
  eq(tostring(i_say("I have a headache on Wednesday").says), "nil", "no job")
  r = i_say("Mira picks up Theo every Wednesday")
  eq(r.says .. " " .. r.op.id .. " " .. r.op.span, "Mira does “Pick up Theo”, instead of Lena, from now on " .. fetch_it .. " every", "no second one")
  eq(tostring(i_say("Mira picks up Theo every Thursday").says), "nil", "on another day it is another one")
  clear("Pick up Theo")
  local beds = add("note", "todo", "Air the beds", { status = "open", due = "2026-12-25", repeats = "weekly" }, theo)
  r = i_say("Mira airs the beds every Friday")
  eq(tostring(r.op and r.op.id) .. " " .. tostring(r.says), beds .. " Give “Air the beds” to Mira, from now on", "a chore as well")
  clear("Air the beds")
  -- Of two Tuesdays only she knows which.
  r = parse("Blue bin liner every other Tuesday")
  eq(r.ask.text .. " " .. r.ask.choices[1].label .. " " .. r.ask.choices[1].set.date, "Is it the other week? Start Tue 29 Dec 2026-12-29", "the other week")
  eq(tostring(parse("Blue bin liner every other Tuesday from 5 January").ask), "nil", "when it is said, it is not asked")
  -- A turn that is skipped ahead of time: whose it was, and who has the next one.
  local stairs = add("note", "todo", "Sweep the stairs", { status = "open", due = "2026-12-26", repeats = "weekly", with = "in turns with Lena" }, theo)
  calendar()
  r = send({ op = "skip", rule = "todo_due", id = stairs, date = "2027-01-02" })
  eq(r.message .. " " .. (r.offer or {}).label, "Sweep the stairs: not on Sat 2 Jan, Lena's turn. Next: Theo, Sat 9 Jan. Lena does Sat 9 Jan", "whose turn is gone")
  calendar()
  eq(send(r.offer.op).error, nil, "and she can have the next one")
  clear("Sweep the stairs")
  -- Off already, said of a whole week.
  local flute = add("group", "event", "Flute", { date = "2026-12-22", time = "16:00", repeats = "weekly", skips = "2026-12-29", called_off = "2026-12-29" }, lena)
  eq(parse("skip flute next week").says .. " " .. parse("no flute next week").says, "Flute is off on Tue 29 Dec already. Flute is off on Tue 29 Dec already.", "and nothing is written")
  lib.group[flute] = nil
  -- What comes every ten days, and is nine days late.
  local filter = add("note", "todo", "Rinse the filter", { status = "open", due = "2026-12-13", repeats = "ten_day" }, mira)
  r = send({ op = "done", rule = "todo_due", id = filter, due = "2026-12-13" })
  eq(r.offer.choices[1].label .. ", " .. r.offer.choices[2].label, "Leave out Wed 23 Dec, Count from today (Fri 1 Jan)", r.message)
  lib.note[filter] = nil
  calendar()

  -- Helga had it for a week, and it is removed.
  local litter = add("note", "todo", "Clean the litter box", { status = "open", due = TODAY, repeats = "daily" }, lena)
  add("note", "todo", "Clean the litter box", { status = "open", due = "2027-01-22", repeats = "daily", repeats_until = "2027-01-29", round_of = litter, round = "2027-01-22" }, mira)
  r = send({ op = "delete", carrier = "todo", id = litter })
  eq(r.message, "Removed Clean the litter box, also the days Mira was doing it (22 to 29 Jan).", "said in full")
  send(r.undo)
  for id, row in pairs(lib.note) do if row.name == "Clean the litter box" and not row.meta.round_of then litter = id end end
  eq(send({ op = "move", rule = "todo_due", id = litter, repeats_until = "2026-12-23" }).message, "Clean the litter box: until Wed 23 Dec. The days Mira was doing it (22 to 29 Jan) are off, too.", "and when it is stopped")

  -- Bin day belongs to the home until somebody has it, and answers the same words either way.
  for id, row in pairs(lib.group) do if type(row.meta) == "table" and row.meta.trash_days then lib.group[id] = nil end end
  for id, row in pairs(lib.note) do if type(row.meta) == "table" and row.meta.bins_of then lib.note[id] = nil end end
  local den = add("group", "residence", "Our Den", { trash_days = { "thursday" } })
  lib.homes = den
  for turn = 1, 2 do
    for words, want in pairs({
      ["skip the bins this week"] = "Skip Bins out on Thu 24 Dec, only this time",
      ["no bins this week"] = "Skip Bins out on Thu 24 Dec, only this time",
      ["no bins next week"] = "Skip Bins out on Thu 31 Dec, only this time",
      ["no rubbish on Thursday"] = "Skip Bins out on Thu 24 Dec, only this time",
      ["skip bins on 24 December"] = "Skip Bins out on Thu 24 Dec, only this time",
      ["pause the bins until March"] = "Pause Bins out until Mon 1 Mar",
      ["no bins until 10 January"] = "Pause Bins out until Sun 10 Jan",
      ["bins are paused until 10 January"] = "Pause Bins out until Sun 10 Jan",
      ["bins Lena from now on"] = "Give “Bins out” to Lena, from now on",
    }) do eq(parse(words).says, want, words .. " " .. turn) end
    r = send({ op = "capture", text = "pause the bins until 10 January" })
    local chore = named("note", "Bins out: Our Den")
    eq(chore and chore.meta.due, "2027-01-14", r.message)
    send(r.undo)
    if turn == 1 then send({ op = "capture", text = "Mira does the bins from now on" }) end
  end
  for id, row in pairs(lib.note) do if row.meta.bins_of == den then lib.note[id] = nil end end
  lib.group[den], lib.homes = nil, nil

  -- What was changed on the way ends with its later part.
  send({ op = "capture", text = "Theo kayaking Thursdays 17:00" })
  send({ op = "capture", text = "kayaking on Tuesdays from January" })
  eq(rounds("kayaking"), "2026-12-24 weekly to 2027-01-04, 2027-01-05 weekly", "two parts")
  r = send({ op = "capture", text = "kayaking until end of January" })
  eq(rounds("kayaking") .. " " .. r.message, "2026-12-24 weekly to 2027-01-04, 2027-01-05 weekly to 2027-01-31 kayaking: until Sun 31 Jan, next on Tue 5 Jan.", "ends")
  clear("kayaking")

  -- Who picks him up this once: the one on the calendar, and no second one.
  send({ op = "capture", text = "pick up Theo every school day 15:00 Mira" })
  for _, words in ipairs({ "Lena picks up Theo tomorrow", "Lena picks Theo up tomorrow", "Lena collects Theo tomorrow", "Lena picks up Theo tomorrow at 15:00" }) do
    local got = parse(words)
    eq(got.says .. " | " .. got.ask.choices[1].label .. ", " .. got.ask.choices[2].label, "Lena does “pick up Theo”, Wed 23 Dec 15:00, instead of Mira, only this time | From now on, Make a new entry", words)
  end
  eq(parse("Lena picks up Theo tomorrow at 18:00").ask, nil, "another hour is another one")
  clear("pick up Theo")
  local fetch = add("note", "todo", "Pick up Theo", { status = "open", due = TODAY, repeats = "weekdays" }, mira)
  r = parse("Lena picks up Theo tomorrow")
  eq(r.ask and r.ask.choices[1].label or "", "Lena does “Pick up Theo”, Wed 23 Dec", "as a job")
  lib.note[fetch] = nil

  eq(parse("dentist next week on Wednesday 10:00").says:match("· ([^·]-) ·"), "Wed 30 Dec 10:00", "the weekday of next week")

  -- Stopping what was not done for weeks takes the open one off, too.
  local vac = add("note", "todo", "Beat the doormats", { status = "open", due = "2026-12-05", repeats = "weekly" }, mira)
  eq(parse("stop beat the doormats").says, "Stop Beat the doormats, and take off the open one of Sat 5 Dec", "said before")
  r = send({ op = "capture", text = "stop beat the doormats" })
  eq(r.message .. " " .. lib.note[vac].meta.status, "Beat the doormats: the last one was Sat 5 Dec. It is no longer open. done", "gone")
  send(r.undo)
  eq(lib.note[vac].meta.status .. tostring(lib.note[vac].meta.repeats_until), "opennil", "and back")

  -- What was paused goes on.
  lib.note[vac].meta = { status = "open", due = "2026-12-26", repeats = "weekly" }
  truthy(parse("resume beat the doormats").says:find("^Beat the doormats is there already"), "nothing is paused")
  send({ op = "skip_until", rule = "todo_due", id = vac, date = "2027-01-31" })
  eq(lib.note[vac].meta.due, "2027-02-06", "paused")
  for words, want in pairs({ ["resume beat the doormats"] = "now", ["beat the doormats starts again"] = "now", ["beat the doormats starts again on 11 January"] = "from Mon 11 Jan", ["beat the doormats is back on from 11 January"] = "from Mon 11 Jan" }) do
    eq(parse(words).says, "Beat the doormats goes on " .. want, words)
  end
  r = send({ op = "capture", text = "beat the doormats starts again on 11 January" })
  eq(lib.note[vac].meta.due, "2027-01-16", r.message)
  lib.note[vac] = nil
  send({ op = "capture", text = "Theo kayaking Thursdays 17:00" })
  send({ op = "skip", rule = "event_date", id = named("group", "kayaking").id, date = "2026-12-24" })
  eq(parse("resume kayaking").says, "kayaking takes place on Thu 24 Dec after all", "one that was skipped")
  send({ op = "capture", text = "resume kayaking" })
  eq(tostring(named("group", "kayaking").meta.called_off), "nil", "is back")
  clear("kayaking")

  -- Whose job it is, for a while.
  local mats = add("note", "todo", "Beat the doormats", { status = "open", due = "2026-12-23", repeats = "weekly" }, mira)
  eq(parse("beat the doormats is Lena's job this week").says, parse("Lena does beat the doormats this week").says, "in other words")
  truthy(tostring(parse("the doormats are Lena's").kind) ~= "move", "and not without a day")
  lib.note[mats] = nil

  -- Holidays by the name they have on the calendar.
  local spring = add("group", "event", "Easter holidays", { date = "2027-03-29", ends_on = "2027-04-09" })
  local summer = add("group", "event", "Summer holidays", { date = "2027-07-22", ends_on = "2027-09-01" })
  for words, want in pairs({
    ["no kayaking during the Easter holidays"] = "no kayaking 29 March to 9 April", ["pause kayaking in the easter holidays"] = "pause kayaking 29 March to 9 April",
    ["kayaking every Monday until the summer holidays"] = "kayaking every Monday until 21 July", ["no kayaking until the summer holidays"] = "no kayaking until 22 July",
    ["Lena swam in the summer holidays"] = "Lena swam in the summer holidays", ["no kayaking during the autumn holidays"] = "no kayaking during the autumn holidays",
  }) do
    calendar()
    eq(FH.asks.on_calendar(words, env()), want, words)
  end
  truthy(parse("rowing every Monday until the summer holidays").says:find("until Wed 21 Jul 2027", 1, true), parse("rowing every Monday until the summer holidays").says)
  lib.group[spring], lib.group[summer] = nil, nil

  -- The lorry has been: bins that were missed are let go a day later.
  truthy(FH.rules.lets_go({ repeats = "weekly", bins_of = 7 }, "Bins out: Main Home"), "bins")
  eq(FH.rules.lets_go({ repeats = "weekly", bins_of = 7, let_go = false }, "Bins out: Main Home"), false, "unless she said that they wait")

  -- Who picks him up every week, and once somebody else.
  r = send({ op = "capture", text = "Mira picks up theo every Wednesday 13:00" })
  local wednesdays = named("group", "Pick up Theo")
  eq(wednesdays and wednesdays.meta.with, "Mira", "it is named after what it is: " .. r.message)
  for _, words in ipairs({ "Mira can't pick up Theo tomorrow", "Mira can not pick up Theo tomorrow", "mira cant collect theo on wednesday" }) do
    local got = parse(words)
    eq(tostring(got.says) .. " " .. (got.ask and got.ask.text or ""), "Pick up Theo, Wed 23 Dec 13:00, without Mira: who does it then? Tap who does it:", words)
  end
  r = parse("Mira can't pick up Theo tomorrow").ask.choices
  eq(r[1].label .. " / " .. r[#r].label, "Lena / Nobody yet", "those who can")
  r = send(r[1].op)
  local by_lena = nil
  for _, row in pairs(lib.group) do if row.name == "Pick up Theo" and row.meta.round then by_lena = row end end
  eq(by_lena and by_lena.meta.with .. " " .. by_lena.meta.date .. " " .. tostring(by_lena.meta.time), "Lena 2026-12-23 13:00", r.message)
  send(r.undo)
  local none = send({ op = "capture", text = "Mira can't pick up Theo tomorrow" })
  eq(tostring(none.error or none.message), "Pick up Theo, Wed 23 Dec 13:00, without Mira: who does it then?", "sent without an answer")
  eq(parse("Lena picks up Theo tomorrow").says, "Lena does “Pick up Theo”, Wed 23 Dec 13:00, instead of Mira, only this time", "in other words")
  for id, row in pairs(lib.group) do if row.name == "Pick up Theo" then lib.group[id] = nil end end

  -- One day of a week of shifts that comes again and again.
  line("Jonas early shift Monday to Friday 6:00 every 3 weeks from 11 January")
  local shifts = named("group", "Jonas early shift")
  eq(shifts.meta.date .. " " .. shifts.meta.ends_on .. " " .. shifts.meta.repeats, "2027-01-11 2027-01-15 three_weekly", "from that Monday on")
  local function blocks()
    local pieces = {}
    for _, one in pairs(lib.group) do if one.name == "Jonas early shift" and one.id ~= shifts.id then pieces[#pieces + 1] = one.meta.date .. ">" .. tostring(one.meta.ends_on) .. " " .. tostring(one.meta.time) .. " " .. tostring(one.meta.round_of == shifts.id) end end
    table.sort(pieces)
    return table.concat(pieces, ", ")
  end
  calendar()
  eq(parse("no early shift on 13 January").says, "Take Jonas early shift off on Wed 13 Jan. The other days stay", "that day")
  r = send({ op = "capture", text = "no early shift on 13 January" })
  eq(r.message, "Jonas early shift: not on Wed 13 Jan. The other days stay.", "said")
  eq(blocks(), "2027-01-11>2027-01-12 06:00 true, 2027-01-14>2027-01-15 06:00 true", "two and two are left")
  eq(shifts.meta.skips, "2027-01-11", "and the series goes on after it")
  send(r.undo)
  eq(blocks() .. tostring(shifts.meta.skips), "nil", "undone")
  r = send({ op = "move", rule = "event_date", id = shifts.id, only = "2027-02-01", day = "2027-02-01", span = "day", date = "2027-02-01", time = "10:00", person_id = tostring(shifts.ownerId or "") })
  eq(r.message, "Jonas early shift: Mon 1 Feb 10:00, only this day. The other days stay.", "at another hour")
  eq(blocks(), "2027-02-01>nil 10:00 true, 2027-02-02>2027-02-05 06:00 true", "the first of them")
  send(r.undo)
  local no, code = post({ op = "block_day", rule = "event_date", id = shifts.id, only = "2027-02-01", day = "2027-02-09", to = "skip" })
  eq(code .. no.error, "400That day was changed already. Reload the page.", "no day of that week")
  r = send({ op = "move", rule = "event_date", id = shifts.id, only = "2027-02-01", day = "2027-02-03", span = "once", date = "2027-02-04" })
  eq(blocks(), "2027-02-02>2027-02-06 06:00 true", "all of them a day later")
  send(r.undo)
  r = send({ op = "skip", rule = "event_date", id = shifts.id, date = "2027-02-01" })
  eq(r.message, "Jonas early shift: not from Mon 1 Feb to Fri 5 Feb.", "all five")
  send(r.undo)
  -- What is left of a week with a day off changes with all of them, and does not go when they end later.
  send({ op = "capture", text = "no early shift on 3 February" })
  r = send({ op = "move", rule = "event_date", id = shifts.id, span = "every", time = "07:00" })
  eq(r.message, "Jonas early shift: now at 07:00, from now on. Mon 1 Feb and Thu 4 Feb as well.", "another hour for all")
  eq(blocks(), "2027-02-01>2027-02-02 07:00 true, 2027-02-04>2027-02-05 07:00 true", "")
  send(r.undo)
  eq(blocks() .. " " .. shifts.meta.time, "2027-02-01>2027-02-02 06:00 true, 2027-02-04>2027-02-05 06:00 true 06:00", "undone")
  r = send({ op = "move", rule = "event_date", id = shifts.id, span = "every", repeats_until = "2027-06-28" })
  eq(r.message .. " " .. blocks(), "Jonas early shift: until Mon 28 Jun 2027. 2027-02-01>2027-02-02 06:00 true, 2027-02-04>2027-02-05 06:00 true", "they end in June")
  send(r.undo)
  r = send({ op = "move", rule = "event_date", id = shifts.id, span = "every", repeats_until = "2027-01-20" })
  eq(blocks(), "", "and before that week: it goes along")
  send(r.undo)
  eq(blocks(), "2027-02-01>2027-02-02 06:00 true, 2027-02-04>2027-02-05 06:00 true", "undone")
  lib.group[shifts.id] = nil
  calendar()

  -- How often they change is a change as well.
  line("Lena and Theo take turns to fold the towels every day")
  local towels = named("note", "fold the towels")
  r = send({ op = "move", rule = "todo_due", id = towels.id, span = "every", first_on = "2027-01-06", only = "2027-01-06", person_id = tostring(FH.rules.turn(towels.meta.with, towels.ownerId, env().people, 15) or towels.ownerId), with = "in turns with Lena", third = "", turns_by = "week" })
  eq(r.message:match("a week each"), "a week each", r.message)
  for id, one in pairs(lib.note) do if one.name == "fold the towels" then lib.note[id] = nil end end

  -- As people say it.
  for words, want in pairs({ ["kids set the table in turns every day"] = "set the table/in turns with Theo/2026-12-22", ["the kids take turns feeding Oskar every day"] = "feeding Oskar/in turns with Theo/2026-12-22", ["feed Oskar every day, kids in turns"] = "feed Oskar/in turns with Theo/2026-12-22",
    ["Lena camp Monday to Friday from 8 February"] = "Lena camp/nil/2027-02-08", ["clean gutters every spring and autumn"] = "clean gutters/nil/2027-03-01", ["water plants every 2 weeks since Monday 14 December"] = "water plants/nil/2026-12-28",
    ["Jonas night shifts Mon 4 to Fri 8 January"] = "Jonas night shifts/nil/2027-01-04" }) do
    local got = FH.capture.parse(words, { today = TODAY, people = env().people })
    eq(got.title .. "/" .. tostring(got.with) .. "/" .. tostring(got.date), want, words)
  end

  -- Who fetches him has no debt a day later, and who bakes with her keeps her.
  r = send({ op = "capture", text = "Pick up Theo every Tuesday Lena" })
  local fetched = named("note", "Pick up Theo")
  eq(fetched.meta.let_go, true, r.message)
  local after = FH.rules.as_of(fetched, "2026-12-23", env().people)
  eq(after.meta.due .. " " .. tostring(after.lapsed.missed), "2026-12-29 nil", "over with its day")
  lib.note[fetched.id] = nil
  for words, want in pairs({ ["Wash PE kit every Friday Lena"] = "nil", ["Pack PE kit every Friday Lena"] = "true", ["Pick up parcel every Friday Lena"] = "nil", ["Drive Theo to football every Tuesday Mira"] = "true" }) do
    eq(tostring(FH.capture.parse(words, { today = TODAY, people = env().people }).let_go), want, words)
  end
  for words, want in pairs({ ["Bake with Lena every Sunday Mira"] = "Bake/Lena", ["Clean the car with Theo on Saturday Lena"] = "Clean the car/Theo", ["Homework with Theo and Lena every day 16:00 Mira"] = "Homework/Mira, Lena", ["Bake with Lena every Sunday"] = "Bake with Lena/nil" }) do
    local got = FH.capture.parse(words, { today = TODAY, people = env().people })
    eq(got.title .. "/" .. tostring(got.with), want, words)
  end
  -- A season that has begun.
  eq(FH.capture.parse("Mow the lawn every 2 weeks from December to March", { today = TODAY, people = {} }).date, TODAY, "from now on")
  -- Italy, and what waits until they are back.
  local italy = parse("Italy 14 to 24 May").ask
  eq(italy.text .. " " .. italy.choices[1].label, "Are you all away then? Yes, all of us", "asked")
  eq((parse("Exams 14 to 24 May").ask or {}).text, nil, "no place")
  r = send({ op = "capture", text = "Italy 14 to 24 May" })
  eq(r.message:match("Are you.*$") .. r.offer.label, "Are you all away then?Yes, all of us", "and after")
  send(r.offer.op)
  local abroad = named("group", "Italy")
  eq(abroad.meta.with, FH.rules.ALL_OF_US, "all of us")
  local rare = add("note", "todo", "Oil the hinges", { status = "open", due = "2027-05-18", repeats = "biweekly" }, mira)
  local often = add("note", "todo", "Sweep the porch", { status = "open", due = "2027-05-18", repeats = "weekly" }, mira)
  calendar()
  local waits = {}
  for _, entry in ipairs(FH.away.list(env(), abroad).rows) do waits[entry.row.id or 0] = tostring(entry.on) .. tostring(entry.waits) end
  eq(waits[rare] .. " " .. waits[often], "falsetrue truenil", "every two weeks: when they are back")
  lib.note[rare], lib.note[often], lib.group[abroad.id] = nil, nil, nil

  -- A chore that is about somebody who is not there: Lena fetches him, and he is ill, or on a journey without her.
  local fetching = add("note", "todo", "Pick up Theo", { status = "open", due = "2027-01-06", repeats = "weekly" }, lena)
  local unwell = add("group", "event", "Theo sick", { date = "2027-01-06" }, theo)
  local far = add("group", "event", "Theo away", { date = "2027-01-12", ends_on = "2027-01-14" }, theo)
  local closed = add("group", "event", "School closed", { date = "2027-01-20" })
  calendar()
  for _, one in ipairs({ { unwell, "2027-01-06" }, { far, "2027-01-13" }, { closed, "2027-01-20" } }) do
    local lift = nil
    for _, entry in ipairs(FH.away.list(env(), lib.group[one[1]]).rows) do if entry.row.id == fetching then lift = entry end end
    eq(lift and tostring(lift.on) .. table.concat(lift.rounds, " "), "true" .. one[2], lib.group[one[1]].name)
  end
  local people = env().people
  eq(FH.away.fetches_nobody("Pick up Theo", { theo }, lena, people), true, "he is away")
  eq(FH.away.fetches_nobody("Pick up Theo", { lena }, lena, people), false, "she is")
  eq(FH.away.fetches_nobody("Pick up Theo and Mira", { theo }, lena, people), false, "one of them is there")
  eq(FH.away.fetches_nobody("Pick up parcel", { theo }, lena, people), false, "a parcel")
  lib.note[fetching], lib.group[unwell], lib.group[far], lib.group[closed] = nil, nil, nil, nil

  -- Off on a day on which there is none, and other words for one time.
  send({ op = "capture", text = "Lena rowing every Thursday 17:00" })
  local off = parse("no rowing on Friday")
  eq(off.says .. " " .. off.ask.choices[1].label .. " / " .. off.ask.choices[2].label, "rowing is not on Fri 25 Dec. Which one is off? Skip it on Thu 24 Dec / Skip it on Thu 31 Dec", "asked")
  eq(parse("rowing cancelled on 6 January").ask.choices[1].label, "Skip it on Thu 7 Jan", "the closer one first")
  eq(parse("no rowing on Thursday").says, "Skip rowing, Thu 24 Dec 17:00, only this time", "on its day as before")
  eq(parse("no meat on Friday").kind, "todo", "nothing of the hub's")
  eq(parse("rowing is on Friday instead next week").says, parse("rowing moves to Friday next week").says, "instead")
  eq(parse("rowing is on Friday instead next week").kind or "", parse("rowing moves to Friday next week").kind or "", "is a move")

  eq(parse("rowing next week at 18:00").says, "Move rowing: Thu 31 Dec 17:00 → Thu 31 Dec 18:00, only this time", "the one of that week")
  eq(parse("next week rowing on Friday").says, parse("rowing moves to Friday next week").says, "the week first")

  -- Stopped, and then it goes on after all: Today does not say any more that it has stopped.
  local weekly_row = named("group", "rowing")
  send({ op = "stop_series", rule = "event_date", id = weekly_row.id })
  eq(#FH.actions.removed(TODAY) > 0 and FH.actions.removed(TODAY)[1].stopped, true, "offered")
  send({ op = "move", rule = "event_date", id = weekly_row.id, repeats_until = "" })
  local still = 0
  for _, one in ipairs(FH.actions.removed(TODAY)) do if one.stopped and one.text:find("rowing", 1, true) then still = still + 1 end end
  eq(still, 0, "and not any more")
  clear("rowing")
  local sweep = add("note", "todo", "Sweep the porch", { status = "open", due = "2026-12-26", repeats = "weekly" }, mira)
  for _, words in ipairs({ "Lena sweeps the porch this Saturday instead of Mira", "swap sweep the porch Saturday to Lena", "Lena sweeps the porch on Saturday" }) do
    eq(tostring(parse(words).says), "Give “Sweep the porch” on Sat 26 Dec to Lena, only this time", words)
  end
  lib.note[sweep] = nil

  -- A second weekday of what is there.
  send({ op = "capture", text = "Lena rowing every Thursday 17:00" })
  local both_days = parse("rowing every Tuesday and Thursday 17:00")
  eq(both_days.ask and both_days.ask.text .. " " .. both_days.ask.choices[1].label .. " / " .. both_days.ask.choices[2].label, "“rowing” is there already, every Thursday at 17:00. Add only Tuesday for Lena / Don't add it again", "said before")
  r = send(both_days.ask.choices[1].op)
  eq(rounds("rowing"), "2026-12-22 weekly, 2026-12-24 weekly", r.message)
  truthy(r.message:find("added for Lena", 1, true), "hers")
  truthy(parse("rowing every Tuesday and Thursday 17:00").ask.text, "both are there")
  r = send({ op = "capture", text = "rowing every Tuesday and Thursday 17:00" })
  truthy(r.message:find("so now it is there twice.", 1, true) and r.offer.label == "Remove the new ones", r.message)
  send(r.offer.op)
  eq(rounds("rowing"), "2026-12-22 weekly, 2026-12-24 weekly", "as before")
  eq((parse("rowing every Monday and Friday 17:00").ask or {}).text, nil, "other days are new")
  clear("rowing")

  -- When it begins does not make a job an event.
  for words, want in pairs({ ["Theo reading practice every day from 15 December"] = "todo", ["Lena reading practice every day from 28 December"] = "todo", ["school lunch money first Monday of the month Mira"] = "todo",
    ["Lena choir every Monday from 11 January"] = "event" }) do eq(parse(words).kind, want, words) end

  -- On two weekdays from one day to another.
  truthy(parse("rowing Theo every Tue and Thu 16:00 from 2 March to 24 June").says:find("Tue 2 Mar and Thu 4 Mar", 1, true), "in their order")
  truthy(parse("rowing Theo every Tue and Thu 16:00 from 2 March to 24 June").says:find("Tue 2 Mar", 1, true) and parse("rowing Theo every Tue and Thu 16:00 from 2 March to 24 June").says:find("Thu 4 Mar", 1, true), parse("rowing Theo every Tue and Thu 16:00 from 2 March to 24 June").says)
  truthy(parse("rowing Tue and Thu 16:00 from March to June").says:find("Tue 2 Mar", 1, true), parse("rowing Tue and Thu 16:00 from March to June").says)
  truthy(parse("pay the piper once a quarter").says:find("every 3 months", 1, true), parse("pay the piper once a quarter").says)

  -- A single thing with the name of what comes back is asked about, however it is worded.
  local sweeping = add("note", "todo", "Vacuum the hall", { status = "open", due = "2026-12-26", repeats = "weekly" }, theo)
  local lute = add("group", "event", "Lute lesson", { date = "2026-12-15", time = "16:00", repeats = "weekly" }, theo)
  calendar()
  local function asks_about(words) local seen = parse(words); return tostring(seen.ask and seen.ask.text) .. " " .. tostring(seen.ask and seen.ask.choices[1].label) end
  for words, want in pairs({
    ["vacuum the hall on Sunday"] = "“Vacuum the hall” is there already, Sat 26 Dec. Move it to Sun 27 Dec",
    ["vacuuming tomorrow"] = "“Vacuum the hall” is there already, Sat 26 Dec. Move it to Wed 23 Dec",
    ["lute on Wednesday 17:00"] = "“Lute lesson” is there already, Tue 22 Dec 16:00. Move it to Wed 23 Dec 17:00",
    ["lute concert on Friday 18:00"] = "nil nil", ["buy a new vacuum on Saturday"] = "nil nil", ["clean the hall cupboard on Saturday"] = "nil nil",
  }) do eq(asks_about(words), want, words) end
  eq(parse("Mira does the vacuuming this week").says, "Give “Vacuum the hall” on Sat 26 Dec to Mira, only this time", "by another form of the word")
  eq(parse("Mira takes the lute lesson on 29 December").says, "Mira goes along to “Lute lesson”, Tue 29 Dec 16:00, only this time", "who goes along")
  r = send({ op = "capture", text = "lute on Wednesday 17:00" })
  truthy(r.message:find("is there already", 1, true), "said when she was faster: " .. r.message)
  send(r.offer.op)
  eq(lib.group[r.undo.id], nil, "and the second one goes")
  lib.note[sweeping], lib.group[lute] = nil, nil
  clear("lute")
  clear("Lute lesson")

  -- Ends that are no date, and two days of a month.
  eq(parse("judo Lena every Thursday 17:00 until Easter").says, "Event: judo · Thu 24 Dec 17:00, every week until Sun 28 Mar · Lena", "Easter")
  local term = parse("judo Lena every Thursday 17:00 until the summer holidays")
  eq(term.ask.choices[1].label, "Until the end of June", "not known, and asked")
  send(term.ask.choices[1].op)
  eq(named("group", "judo").meta.repeats_until, "2027-06-30", "with its end")
  clear("judo")
  local long_break = add("group", "event", "Summer holidays", { date = "2027-07-01", ends_on = "2027-08-13" })
  calendar()
  eq(parse("judo Lena every Thursday 17:00 until the summer holidays").says, "Event: judo · Thu 24 Dec 17:00, every week until Wed 30 Jun 2027 · Lena", "they are on the calendar")
  eq(parse("judo Lena every Thursday 17:00 until end of term").ask.choices[1].label, "Until Wed 30 Jun 2027, before the holidays", "and so is the end of term")
  lib.group[long_break] = nil
  calendar()
  for words, want in pairs({ ["rent every 1st and 15th"] = "To-do: rent · Fri 1 Jan, every month · nobody yet. And to-do: rent · Fri 15 Jan, every month · nobody yet",
    ["pay rent on the 3rd and 17th"] = "2 to-dos: pay rent · Sun 3 Jan and Sun 17 Jan · nobody yet",
    ["check smoke alarms every 1st of January and July"] = "To-do: check smoke alarms · Fri 1 Jan, every 6 months · nobody yet" }) do eq(parse(words).says, want, words) end

  -- One thing that was skipped for a trip goes on after all.
  local dry_pots = add("note", "todo", "Water the pots", { status = "open", due = "2027-01-11", repeats = "daily" }, mira)
  local off_days = add("group", "event", "Mira away", { date = "2027-01-11", ends_on = "2027-01-13" }, mira)
  calendar()
  lib.note[dry_pots].meta.skips, lib.note[dry_pots].meta.called_off = "2027-01-11, 2027-01-12, 2027-01-13", "2027-01-11, 2027-01-12, 2027-01-13"
  calendar()
  local way = FH.away.list(env(), lib.group[off_days]).back[1]
  eq(way.name .. " " .. #way.dates, "Water the pots 3", "each has its way back")
  r = send({ op = "away_put_back", trip = off_days, carrier = "event", rule = way.rule, id = way.id, dates = way.dates })
  eq(tostring(lib.note[dry_pots].meta.skips) .. " " .. tostring(lib.group[off_days].meta.goes_on), "nil Water the pots", "back, and not asked about again")
  send(r.undo)
  eq(tostring(lib.note[dry_pots].meta.called_off) .. " " .. tostring(lib.group[off_days].meta.goes_on), "2027-01-11, 2027-01-12, 2027-01-13 nil", "undone")
  lib.note[dry_pots], lib.group[off_days] = nil, nil

  -- The school run is somebody's job: handed over for a day, for some days, and while she is away.
  line("school run every day 7:40 Mira")
  local by_car = named("note", "school run")
  eq(by_car and by_car.ownerId, mira, "a to-do")
  for words, want in pairs({
    ["Lena does the school run on 6 January"] = "Give “school run” on Wed 6 Jan to Lena, only this time",
    ["Lena does the school run 11 to 15 January"] = "Give “school run” to Lena, Mon 11 Jan to Fri 15 Jan",
    ["Lena does the school run from 11 January to 15 January"] = "Give “school run” to Lena, Mon 11 Jan to Fri 15 Jan",
    ["Lena does the school run until Friday"] = "Give “school run” to Lena, Tue 22 Dec to Fri 25 Dec",
  }) do eq(parse(words).says, want, words) end
  r = line("Lena does the school run 11 to 15 January")
  eq(r.message, "school run: Lena has it Mon 11 Jan to Fri 15 Jan.", "given")
  eq(parse("Lena does the school run 18 to 20 January").says, "Give “school run” to Lena, Mon 18 Jan to Wed 20 Jan", "what she has already is no second one")
  send(r.undo)
  eq(by_car.meta.skips, nil, "undone")
  clear("school run")
  -- On the calendar it goes on without her, too, once somebody has it.
  local ride = add("group", "event", "School run", { date = "2026-12-22", time = "07:40", repeats = "daily" }, mira)
  local without_her = add("group", "event", "Mira away", { date = "2027-01-11", ends_on = "2027-01-13" }, mira)
  calendar()
  local one = nil
  for _, row in ipairs(FH.away.list(env(), lib.group[without_her]).rows) do if row.row.id == ride then one = row end end
  eq(tostring(one and one.on) .. " " .. tostring(one and one.ask), "false job", "somebody has to do it")
  local lent = FH.away.give(one, "2027-01-13", { id = lena, short = "Lena" }, env())
  eq(lib.group[lent.id].ownerId .. " " .. tostring(lib.group[lent.id].meta.with), lena .. " nil", "hers for these days")
  lib.group[lent.id], lib.group[ride], lib.group[without_her] = nil, nil, nil

  -- Lena's Saturday was never ticked: when the next one has come it is Theo's, as Friday said.
  local mop_hall = add("note", "todo", "Mop the hall", { due = "2026-12-15", repeats = "weekly", status = "open", with = "in turns with Theo" }, lena)
  local by_now = FH.rules.as_of(lib.note[mop_hall], TODAY, env().people)
  eq(by_now.meta.due .. " " .. by_now.ownerId .. " " .. by_now.lapsed.missed, TODAY .. " " .. theo .. " 2026-12-15", "his turn, and hers is not ticked")
  eq(FH.rules.as_of(lib.note[mop_hall], "2026-12-21", env().people).ownerId, lena, "until then it is hers")
  r = send({ op = "done", rule = "todo_due", id = mop_hall, due = "2026-12-15", on = "2026-12-15" })
  eq(lib.note[mop_hall].meta.due .. " " .. lib.note[mop_hall].ownerId, TODAY .. " " .. theo, "only the tick was forgotten: " .. r.message)
  send(r.undo)
  r = send({ op = "done", rule = "todo_due", id = mop_hall, due = TODAY })
  eq(lib.note[mop_hall].meta.due .. " " .. lib.note[mop_hall].ownerId, "2026-12-29 " .. lena, "and the next one is hers")
  -- The kettle is counted from the day it was done, and waits.
  lib.note[mop_hall].meta = { due = "2026-12-01", repeats = "weekly", status = "open", with = "in turns with Theo", from_done = true }
  eq(FH.rules.as_of(lib.note[mop_hall], TODAY, env().people).ownerId, lib.note[mop_hall].ownerId, "not what is counted from when it was done")
  lib.note[mop_hall] = nil

  -- Swapping, in one line and with one undo; covering says who has two in a row.
  line("sweep the stairs every Saturday Lena and Theo take turns")
  local stair_job = named("note", "sweep the stairs")
  for _, words in ipairs({ "swap sweep the stairs Lena and Theo", "Lena and Theo swap sweep the stairs", "swap sweeping the stairs Theo with Lena" }) do
    eq(parse(words).says, "Swap “sweep the stairs”: Theo Sat 26 Dec, Lena Sat 2 Jan", words)
  end
  r = line("swap sweep the stairs Lena and Theo")
  eq(r.message, "sweep the stairs: Theo has Sat 26 Dec, and Lena Sat 2 Jan.", "swapped")
  eq(stair_job.ownerId .. " " .. tostring(stair_job.meta.skips), theo .. " 2027-01-02", "Theo has the first, and the second is an entry of its own")
  send(r.undo)
  eq(stair_job.ownerId .. " " .. tostring(stair_job.meta.skips) .. " " .. tostring(stair_job.meta.usually), lena .. " nil nil", "undone")
  r = line("Theo sweeps the stairs on Saturday")
  truthy(r.message:find("Theo has Sat 2 Jan as well.", 1, true) and r.offer, r.message)
  send(r.undo)
  local sick = add("group", "event", "Lena at Helga", { date = "2026-12-26" }, lena)
  calendar()
  for _, row in ipairs(FH.away.list(env(), lib.group[sick]).rows) do if row.row.id == stair_job.id then one = row end end
  eq(tostring(one.ask) .. " " .. one.rounds[1], "job 2026-12-26", "Saturday's is hers")
  r = send({ op = "away", carrier = "event", id = sick, starts = "2026-12-26", ends = "2026-12-26", meanwhile = { FH.away.key(one) .. " " .. theo } })
  truthy(r.message:find("Theo has Sat 2 Jan as well.", 1, true) and r.offer and r.offer.label == "Lena takes Sat 2 Jan instead", r.message)
  send(r.undo)
  lib.group[sick] = nil
  clear("sweep the stairs")

  -- What Lena has not got round to is hers on the day she is ill as well.
  local ferns = add("note", "todo", "Water the ferns", { due = "2026-12-19", repeats = "weekly", status = "open" }, lena)
  local in_bed = add("group", "event", "Lena sick", { date = TODAY }, lena)
  calendar()
  one = nil
  for _, row in ipairs(FH.away.list(env(), lib.group[in_bed]).rows) do if row.row.id == ferns then one = row end end
  eq(tostring(one and one.rounds[1]) .. " " .. tostring(one and one.on) .. " " .. tostring(one and one.ask), "2026-12-19 false job", "and may be given away")
  r = send({ op = "away", carrier = "event", id = in_bed, starts = TODAY, ends = TODAY, meanwhile = { FH.away.key(one) .. " " .. mira } })
  eq(lib.note[ferns].meta.due, "2026-12-26", r.message)
  send(r.undo)
  eq(lib.note[ferns].meta.due, "2026-12-19", "undone")
  lib.note[ferns], lib.group[in_bed] = nil, nil

  -- What a line says of something that is there already changes it.
  local function there_already()
    line("oboe Lena every Tuesday and Thursday 17:00")
    line("archery Theo every Wednesday 16:00")
    line("walking bus every weekday, Mira and Lena take turns weekly")
    local function on_file(name)
      local list = {}
      for _, kind in ipairs({ "group", "note" }) do for _, row in pairs(lib[kind]) do if row.name == name then list[#list + 1] = tostring(row.meta.date or row.meta.due) .. " " .. (row.meta.time or "-") .. (row.meta.repeats and "" or " once") end end end
      table.sort(list)
      return table.concat(list, ", ")
    end
    local at_first = on_file("oboe")
    -- One day, a week, and every one.
    local at_once = parse("archery at 18:00 on Wednesday")
    eq(at_once.says .. "|" .. at_once.ask.choices[1].label .. "|" .. at_once.ask.choices[2].label, "Move archery: Wed 23 Dec 16:00 → Wed 23 Dec 18:00, only this time|From now on|Make a new entry", "Add moves it")
    eq(parse("archery is at 6 on Wednesday").says, "Move archery: Wed 23 Dec 16:00 → Wed 23 Dec 18:00, only this time", "six is in the evening")
    local week = parse("oboe is at 18:00 next week")
    eq(week.says .. "|" .. week.ask.choices[1].label, "oboe at 18:00 on Tue 29 Dec and Thu 31 Dec, only this time|Only Tue 29 Dec", "both of that week")
    local res = line("oboe is at 18:00 next week")
    eq(res.message, "oboe: at 18:00 on Tue 29 Dec and Thu 31 Dec.", "said")
    eq(on_file("oboe"), at_first .. ", 2026-12-29 18:00 once, 2026-12-31 18:00 once", "these two")
    send(res.undo)
    eq(on_file("oboe"), at_first, "undone")
    eq(parse("oboe every Tuesday and Thursday at 18:00").says, "oboe at 18:00 on Tue and Thu, from now on, instead of 17:00", "every one of them")
    eq(parse("oboe every Tuesday at 18:00").says, "oboe at 18:00 on Tue, from now on, instead of 17:00", "one of its days")
    eq(parse("Theo oboe every Tuesday at 18:00").op, nil, "of somebody else it is new")
    eq(parse("oboe concert at 18:00 on Tuesday").title, "oboe concert", "and so is something else")
    -- One more day.
    eq(parse("archery also on Fridays").says, "archery on Fridays as well", "as well")
    res = line("archery on Fridays too")
    eq(on_file("archery"), "2026-12-23 16:00, 2026-12-25 16:00", res.message)
    send(res.undo)
    eq(on_file("archery"), "2026-12-23 16:00", "undone")
    eq(parse("archery also on Fridays at 18:00").says, "Event: archery · Fri 25 Dec 18:00, every week · Theo", "at another hour it is one of its own, of the same child")
    eq(parse("yoga also on Fridays").title, "yoga", "what is not there is new")
    -- What was to end goes on.
    line("archery stops after 6 January")
    eq(parse("archery ends on 30 March").says, "archery goes on after Wed 6 Jan, the last one is Wed 24 Mar", "a later end")
    eq(parse("archery until 30 December").says, "Stop archery after Wed 30 Dec", "an earlier one ends it")
    eq(line("archery goes on").message, "archery: without an end.", "or none")
    eq(named("group", "archery").meta.repeats_until, nil, "gone")
    eq(parse("archery until June").says, "Stop archery after Wed 30 Jun 2027", "with June")
    -- Holidays.
    eq(parse("no archery in the school holidays").ask.choices[1].label, "In all school holidays, from now on", "in those on the calendar, or in all")
    res = line("archery not in the school holidays")
    eq(tostring(named("group", "archery").meta.school_days), "true", res.message)
    eq(parse("archery only in term time").says, "archery is off in the school holidays already.", "said once")
    send(res.undo)
    local hols = add("group", "event", "Easter holidays", { date = "2027-03-29", ends_on = "2027-04-09" })
    local items = {}
    for _, it in ipairs(FH.away.list(env(), lib.group[hols]).rows) do if it.on and it.row.name == "archery" then items[#items + 1] = FH.away.key(it) end end
    res = send({ op = "away", carrier = "event", id = hols, starts = "2027-03-29", ends = "2027-04-09", items = items })
    eq(res.offer and res.offer.label, "Always leave out archery in the school holidays", res.message)
    res = send(res.offer.op)
    eq(tostring(named("group", "archery").meta.school_days), "true", res.message)
    lib.group[hols] = nil
    -- Turns, and a chore that is called like the school.
    eq(parse("walking bus: Lena and Mira take turns, changing every week").says, "walking bus: Lena and Mira in turns, a week each, from Tue 22 Dec on", "who takes turns")
    res = line("Lena and Mira take turns with the walking bus")
    eq(named("note", "walking bus").ownerId .. " " .. named("note", "walking bus").meta.with, lena .. " " .. FH.rules.TURNS .. "Mira", res.message)
    line("school bus every weekday Mira")
    eq(parse("no school bus on Wednesday").says, "Skip school bus, Wed 23 Dec, only this time", "no free day of the school")
    -- Skipped on one page, ticked on another.
    send({ op = "skip", rule = "todo_due", id = named("note", "school bus").id, date = TODAY })
    truthy(send({ op = "done", rule = "todo_due", id = named("note", "school bus").id, due = TODAY }).message:find("was skipped on Tue 22 Dec", 1, true), "it was not done")
    eq(parse("Theo empties the washing basket every day").says:match("[^·]+$"), " Theo", "he does it")
    eq(parse("Theo takes his tablets every day").says:find("for Theo", 1, true) ~= nil, true, "and somebody gives him these")
    local both_ill = parse("Lena is ill today and tomorrow")
    eq(both_ill.says, "Event: Lena is ill · Tue 22 Dec to Wed 23 Dec · Lena", "both days")
    eq(pcall(A.op, "move", function() end), false, "an op has its name for itself")
    for _, name in ipairs({ "oboe", "archery", "walking bus", "school bus" }) do clear(name) end
  end
  there_already()

  local function one_round()
    -- Another hour this time is one of this time, also for the round that is due now.
    line("mop the hall every Thursday Mira")
    local hallway = named("note", "mop the hall")
    local res = send({ op = "move", rule = "todo_due", id = hallway.id, only = "2026-12-24", time = "09:00", span = "once" })
    eq(res.message .. " " .. tostring(hallway.meta.time) .. " " .. hallway.meta.due, "mop the hall: this time on Thu 24 Dec 09:00. nil 2026-12-31", "the next one is at no time")
    local copy = nil
    for _, row in pairs(lib.note) do if row.meta.round_of == hallway.id then copy = row end end
    eq(FH.rules.as_of(copy, "2026-12-30").meta.status .. " " .. FH.rules.as_of(copy, "2026-12-31").meta.status, "open done", "missed, it is over when the next one comes")
    send(res.undo)
    eq(hallway.meta.due, "2026-12-24", "undone")
    res = send({ op = "move", rule = "todo_due", id = hallway.id, only = "2026-12-24", date = "2026-12-26", time = "15:00", span = "once" })
    eq(res.message .. " " .. tostring(hallway.meta.time), "mop the hall: this time on Sat 26 Dec 15:00, instead of Thu 24 Dec. nil", "with its day")
    send(res.undo)
    send({ op = "move", rule = "todo_due", id = hallway.id, only = "2026-12-24", time = "09:00", span = "every" })
    eq(hallway.meta.time .. " " .. hallway.meta.due, "09:00 2026-12-24", "from now on is every one of them")
    clear("mop the hall")

    -- Two weekdays are one chore: the last one that came is the one to do.
    local function put(due) return add("note", "todo", "scrub the steps", { due = due, repeats = "weekly", status = "open" }, mira) end
    local steps_a, steps_b = put("2026-12-19"), put("2026-12-22")
    local function seen_as()
      local list = { lib.note[steps_a], lib.note[steps_b] }
      FH.rules.one_of_days(list, TODAY)
      return list[1].meta.due .. " " .. list[2].meta.due
    end
    eq(seen_as(), "2026-12-26 " .. TODAY, "Saturday's was missed, and today's is there")
    res = send({ op = "done", rule = "todo_due", id = steps_b, due = TODAY })
    eq(res.message .. " " .. seen_as(), "Done: scrub the steps. Next time Sat 26 Dec. 2026-12-26 2026-12-29", "one tick for both")
    send(res.undo)
    eq(lib.note[steps_a].meta.due .. " " .. lib.note[steps_b].meta.due, "2026-12-19 " .. TODAY, "undone")
    lib.note[steps_b].meta.due = "2026-12-29"
    eq(seen_as(), "2026-12-19 2026-12-29", "the last one is late as long as no other came")
    lib.note[steps_a].ownerId = lena
    lib.note[steps_b].meta.due = TODAY
    eq(seen_as(), "2026-12-19 " .. TODAY, "hers and Mira's are two")
    lib.note[steps_a], lib.note[steps_b] = nil, nil

    -- What Grandma had for these days is over when they are back.
    local sheets = add("note", "todo", "Iron the sheets", { due = "2026-12-24", repeats = "weekly", status = "open" }, mira)
    local off_mira = add("group", "event", "Mira away", { date = "2026-12-23", ends_on = "2026-12-26" }, mira)
    for _, here in ipairs({ true, false }) do
      local their = env()
      local who = { id = lena, name = "Lena Example", short = "Lena", home = here }
      for _, row in ipairs(FH.away.list(their, lib.group[off_mira]).rows) do
        if row.row.id == sheets then FH.away.give(row, "2026-12-26", who, their) end
      end
      local top = 0
      for id, row in pairs(lib.note) do if row.meta.round_of == sheets then top = math.max(top, id) end end
      eq(lib.note[top].meta.over_after, here and "2026-12-30" or "2026-12-26", "at home, or elsewhere")
      lib.note[top] = nil
      lib.note[sheets].meta = { due = "2026-12-24", repeats = "weekly", status = "open" }
    end
    lib.note[sheets], lib.group[off_mira] = nil, nil

    -- What is left out once it was missed may be let go by itself.
    local carpets = add("note", "todo", "beat the carpets", { due = "2026-12-17", repeats = "weekly", status = "open" }, mira)
    res = send({ op = "skip", rule = "todo_due", id = carpets, date = "2026-12-17" })
    eq(res.offer.label, "Always let it go when missed", "offered")
    eq(send(res.offer.op).message, "beat the carpets: let go a day after it was missed.", "from now on")
    lib.note[carpets] = nil

    -- The bins were collected, or they were not.
    for name, passes in pairs({ ["Take out trash"] = true, ["paper bin"] = true, ["Recycling out"] = true, ["Put the bins out"] = true, ["Clean the bins"] = false, ["buy bin bags"] = false, ["bin day calendar"] = false }) do eq(FH.capture.puts_out(name), passes, name) end

    -- Words.
    eq(parse("vacuum the loft every Saturday, Lena and me take turns").title, "vacuum the loft", "me is I")
    eq(parse("chess camp Theo Mon Wed Fri 14:00-16:00 except school holidays").says:match("^[^·]+· .-(every week)"), "every week", "every one of them")
    line("dust the loft every Tuesday Mira")
    eq(parse("dust the loft was done yesterday").says, "Tick off dust the loft", "done yesterday")
    send({ op = "delete", carrier = "todo", id = named("note", "dust the loft").id })
    eq(parse("restart dust the loft").says, "dust the loft comes back, as it was", "back again")
    line("dust the loft again")
    truthy(named("note", "dust the loft"), "it is there")
    clear("dust the loft")
  end
  one_round()

  local function days_and_ends()
    -- Whoever stands between two weekdays and the end has both of them.
    for text, want in pairs({
      ["croquet every Tue and Thu 16:30 Lena until July"] = "2 events: croquet · starting Tue 22 Dec and Thu 24 Dec 16:30, every week until Sat 31 Jul 2027 · Lena",
      ["croquet every Monday and Wednesday 17:00-18:00 for Lena until June"] = "2 events: croquet · Wed 23 Dec and Mon 28 Dec 17:00–18:00, every week until Wed 30 Jun 2027 · Lena",
      ["croquet every Mon and Wed 17:00 for Lena"] = "2 events: croquet · Wed 23 Dec and Mon 28 Dec 17:00, every week · Lena",
      ["croquet Mon and Wed 18:00 Theo from 3 May"] = "2 events: croquet · Mon 3 May and Wed 5 May 18:00, every week · Theo",
      ["croquet every Tue 16:30 and Thu 17:00 Lena until July"] = "Event: croquet · starting Tue 22 Dec 16:30, every week until Sat 31 Jul 2027 · Lena. And event: croquet · Thu 24 Dec 17:00, every week until Sat 31 Jul 2027 · Lena",
      ["sweep the hall every 1st and 3rd Friday Mira"] = "2 to-dos: sweep the hall · Fri 1 Jan and Fri 15 Jan, first and third Friday of the month · Mira",
    }) do eq(parse(text).says, want, text) end

    -- A series of which nothing is left is removed, and what took place on another day stays.
    local banjo = add("group", "event", "banjo", { date = "2026-12-16", repeats = "weekly", time = "18:00", skips = "2026-12-16", called_off = "2026-12-16" }, mira)
    local seventeenth = add("group", "event", "banjo", { date = "2026-12-17", round = "2026-12-16", round_of = banjo, time = "18:00" }, mira)
    local res = send({ op = "stop_series", rule = "event_date", id = banjo, date = TODAY })
    eq(res.message .. tostring(lib.group[banjo]) .. " " .. lib.group[seventeenth].meta.date, "Removed banjo.nil 2026-12-17", "removed")
    send(res.undo)
    truthy(named("group", "banjo"), "undone")
    clear("banjo")

    -- The school is closed for a week more.
    local inset = add("group", "event", "Inset days", { date = "2027-03-29", ends_on = "2027-04-09" })
    local longer = parse("inset days until 16 April")
    eq(longer.says .. " " .. longer.ask.choices[1].label, "Inset days until Fri 16 Apr, instead of Fri 9 Apr Make a new entry", "its last day")
    line("inset days until 16 April")
    eq(lib.group[inset].meta.date .. " " .. lib.group[inset].meta.ends_on, "2027-03-29 2027-04-16", "moved")
    truthy(parse("inset days until 30 June").kind ~= "move", "months later are others")
    lib.group[inset] = nil
  end
  days_and_ends()

  local function turns_on_days()
    -- One chore on three days in turns: whoever has the day, the days belong together.
    line("Polish the taps every Mon, Wed and Fri Lena and Mira in turns")
    local by = {}
    for id, row in pairs(lib.note) do if row.name == "Polish the taps" then by[row.meta.due] = id end end
    local on_wed, on_fri, on_mon = by["2026-12-23"], by["2026-12-25"], by["2026-12-28"]
    eq(lib.note[on_wed].ownerId .. " " .. lib.note[on_fri].ownerId .. " " .. lib.note[on_mon].ownerId, lena .. " " .. mira .. " " .. lena, "in turns")
    local res = send({ op = "done", rule = "todo_due", id = on_wed, due = "2026-12-23" })
    eq(res.message, "Done: Polish the taps. Next: you, Fri 25 Dec.", "the next one is another weekday, and hers")
    send(res.undo)
    eq(parse("pause polish the taps until 20 January").says, "Pause Polish the taps until Wed 20 Jan: 12 times", "all three days")
    local ours = env().people
    for id, due in pairs({ [on_wed] = "2026-12-16", [on_fri] = "2026-12-18", [on_mon] = "2026-12-21" }) do lib.note[id].meta.due = due end
    local list = { lib.note[on_wed], lib.note[on_fri], lib.note[on_mon] }
    FH.rules.one_of_days(list, TODAY, ours)
    eq(list[1].meta.due .. " " .. list[2].meta.due .. " " .. list[3].meta.due, "2026-12-23 2026-12-25 2026-12-21", "only Monday's is late")
    eq(list[1].ownerId .. " " .. list[1].meta.with, mira .. " in turns with Lena", "and the turn after the missed one is the other's")
    eq(FH.rules.whose({ with = "in turns with Lena" }, mira, ours), FH.rules.whose({ with = "in turns with Mira" }, lena, ours), "the same two")
    truthy(FH.rules.whose({}, mira, ours) ~= FH.rules.whose({ with = "in turns with Lena" }, mira, ours), "hers alone is another")
    for _, id in ipairs({ on_wed, on_fri, on_mon }) do lib.note[id] = nil end

    -- "Take turns" on one that is late begins with that one.
    local overdue = { id = 77, rule = "todo_due", carrier = "todo", date = TODAY, due = "2026-12-20", late = 2, days = 0, repeats = "weekly", title = "Polish the taps" }
    local turns_form = FH.hub.turns_html(overdue, env(), "x")
    truthy(turns_form:find("2026-12-20", 1, true) and not turns_form:find(TODAY, 1, true), "the day it was due")
  end
  turns_on_days()

  local function one_each()
    -- A chore that two have, each for themselves: an entry and a tick for each.
    local shared = parse("sort the socks every Wednesday Lena and Theo")
    eq(shared.ask.choices[2].label .. ": " .. shared.ask.choices[2].op.text, "Each their own: sort the socks every Wednesday Lena and Theo, each their own", "offered")
    for _, text in ipairs({ "sort the socks every Wednesday Lena and Theo, each their own", "sort the socks every Wednesday Lena, Theo each", "Lena and Theo each sort the socks every Wednesday" }) do
      eq(parse(text).says, "To-do: sort the socks · Wed 23 Dec, every week · Lena. And to-do: sort the socks · Wed 23 Dec, every week · Theo", text)
    end
    line("sort the socks every Wednesday Lena and Theo, each their own")
    local hers, his = nil, nil
    for id, row in pairs(lib.note) do if row.name == "sort the socks" then if row.ownerId == lena then hers = id else his = id end end end
    eq(lib.note[his].meta.with, nil, "his alone")
    local res = line("no sort the socks next week")
    eq(res.message .. " " .. tostring(lib.note[hers].meta.skips) .. " " .. tostring(lib.note[his].meta.skips), "Skipped: sort the socks on Wed 30 Dec for Lena and Theo. 2026-12-30 2026-12-30", "both are off")
    send(res.undo)
    eq(tostring(lib.note[hers].meta.skips) .. tostring(lib.note[his].meta.skips), "nilnil", "one undo")
    local asks_whose = parse("sort the socks done")
    eq(asks_whose.says .. " " .. asks_whose.ask.choices[1].label .. " " .. asks_whose.ask.choices[2].label .. " " .. asks_whose.ask.choices[3].label, "sort the socks: whose is done? Lena Theo All of them", "whose")
    res = send(asks_whose.ask.choices[3].op)
    eq(res.message .. " " .. lib.note[hers].meta.due .. " " .. lib.note[his].meta.due, "Done: sort the socks, all of them. 2026-12-30 2026-12-30", "both at once")
    send(res.undo)
    eq(lib.note[hers].meta.due .. " " .. lib.note[his].meta.due, "2026-12-23 2026-12-23", "undone")
    lib.note[hers], lib.note[his] = nil, nil

    -- Only on Mondays, of what comes on Wednesdays as well.
    line("hockey every Mon and Wed 18:00 Mira")
    for _, text in ipairs({ "hockey only on Mondays", "hockey on Mondays only", "hockey only on Monday" }) do eq(parse(text).says, "hockey only on Mon from now on, no longer on Wed", text) end
    clear("hockey")
    clear("hockey")
    eq(parse("draughts every Monday and Thursday 16:00 Lena until Easter").says:match("^[^·]+"), "2 events: draughts ", "until Easter")

    -- All of a month.
    eq(parse("Lena away in April").says, "Event: Lena away · Thu 1 Apr to Fri 30 Apr · Lena", "all of April")
    eq(parse("Theo is away in December").says:match("· (.-) ·"), "Tue 22 Dec to Thu 31 Dec", "the rest of this one")

    -- What comes once a month and was done weeks late.
    local kettle = add("note", "todo", "scrub the kettle", { due = "2026-11-23", repeats = "monthly", status = "open" }, mira)
    res = send({ op = "done", rule = "todo_due", id = kettle, due = "2026-11-23" })
    eq(res.message .. " " .. res.offer.choices[2].label, "Done: scrub the kettle. Next time Wed 23 Dec. Count from today (Fri 22 Jan)", "not again tomorrow")
    lib.note[kettle].name, lib.note[kettle].meta = "pay the rent", { due = "2026-11-23", repeats = "monthly", status = "open" }
    res = send({ op = "done", rule = "todo_due", id = kettle, due = "2026-11-23" })
    truthy(not A.encode_meta(res.offer or {}):find("Count from today", 1, true), "the rent has its day")
    lib.note[kettle] = nil
    eq(parse("scrub the kettle every month after it is done").says:match("counted.*$"), "counted from the day it was done", "said")
  end
  one_each()

  local function pauses_as_said()
    line("curling every Thursday 16:00 Lena")
    for text, want in pairs({
      ["no curling for two weeks"] = "Pause curling until Tue 5 Jan: Thu 24 Dec and Thu 31 Dec",
      ["curling is off for two weeks"] = "Pause curling until Tue 5 Jan: Thu 24 Dec and Thu 31 Dec",
      ["curling is cancelled this month"] = "Skip curling in December: Thu 24 Dec and Thu 31 Dec",
      ["curling pauses until Easter"] = "Pause curling until Sun 28 Mar: 14 times",
      ["curling takes a break until February"] = "Pause curling until Mon 1 Feb: 6 times",
      ["pause curling for a month"] = "Pause curling until Fri 22 Jan: 5 times",
    }) do eq(parse(text).says, want, text) end
    clear("curling")
    truthy(parse("no telly for two weeks").says:find("To-do", 1, true), "nothing of that name is there")
    eq(parse("luge Mira every Tuesday 8:30 6 times").says, "Event: luge · starting Tue 22 Dec 08:30, every week until Tue 26 Jan · Mira", "it is on its day, whenever the last one was")
    local scoured = add("note", "todo", "scour the pots", { due = "2026-12-22", repeats = "daily", status = "open", with = FH.rules.TURNS .. "Mira" }, lena)
    eq(parse("swap scour the pots with Lena today").says, "Give “scour the pots” on Tue 22 Dec to Mira, only this time", "her turn is mine")
    eq(parse("swap scour the pots with Lena tomorrow").says, "Give “scour the pots” on Wed 23 Dec to Lena, only this time", "and mine is hers")
    lib.note[scoured].meta = { due = "2026-12-22", repeats = "weekly", status = "open", repeats_until = "2026-12-29" }
    for _, text in ipairs({ "scour the pots starts again", "scour the pots is back on" }) do eq(parse(text).says, "scour the pots goes on after Tue 29 Dec", text) end
    lib.note[scoured] = nil
  end
  pauses_as_said()

  local function whose_week()
    -- Who takes a child, a week each. (Lena is the child here.)
    local id = add("group", "event", "Lena ride to school", { date = "2026-12-21", time = "07:30", repeats = "weekdays", with = FH.rules.TURNS .. "Mira, Theo", turns_by = "week" }, lena)
    local trip_row = lib.group[id]
    eq(FH.rules.goes_along(trip_row.meta, "2026-12-25") .. FH.rules.goes_along(trip_row.meta, "2026-12-28") .. FH.rules.goes_along(trip_row.meta, "2027-01-01") .. FH.rules.goes_along(trip_row.meta, "2027-01-04"), "MiraTheoTheoMira", "they change on Mondays")
    eq(parse("Theo does the ride to school next week").says, "Theo goes along to “Lena ride to school” next week already", "it is his week")
    eq(parse("Theo does the ride to school tomorrow").says, "Theo does “Lena ride to school”, Wed 23 Dec 07:30, only this time", "one day")
    local res = line("Mira does the ride to school next week")
    eq(res.message, "Lena ride to school: with Mira Mon 28 Dec to Fri 1 Jan.", "a whole week")
    eq(trip_row.meta.skips, "2026-12-28, 2026-12-29, 2026-12-30, 2026-12-31, 2027-01-01", "those days are hers")
    send(res.undo)
    eq(trip_row.meta.skips, nil, "one undo")
    res = line("ride to school: Theo and Mira take turns")
    eq(trip_row.meta.turns_by, nil, "every time again")
    send(res.undo)
    eq(trip_row.meta.turns_by, "week", "and back")
    lib.group[id] = nil

    -- After a swap the next one is whose it is by now.
    local shelf = add("note", "todo", "polish the shelf", { due = "2026-12-22", repeats = "weekly", status = "open", with = FH.rules.TURNS .. "Theo, Mira" }, lena)
    line("swap polish the shelf Lena and Theo")
    res = send({ op = "done", rule = "todo_due", id = shelf, due = "2026-12-22" })
    eq(res.message .. tostring(res.offer), "Done: polish the shelf. Next: Lena, Tue 29 Dec.nil", "and nothing is offered to be swapped back")
    clear("polish the shelf")
    clear("polish the shelf")

    -- Every day of the week, for both: one write for each.
    line("water the cress every day Lena and Theo, each their own")
    line("no water the cress next week")
    for _, row in pairs(lib.note) do if row.name == "water the cress" then eq(#tostring(row.meta.skips), 7 * 12 - 2, "seven days are off") end end
    clear("water the cress")
    clear("water the cress")

    -- The kit goes with the lesson, and other words for what is there.
    line("Theo rowing every Wednesday 17:00")
    line("pack the rowing bag every Wednesday Theo")
    eq(parse("rowing in term time").says, "rowing: not in the school holidays, from now on", "in term time")
    res = line("rowing not in the school holidays")
    eq(res.offer.label, "“pack the rowing bag” too", "its bag as well")
    eq(send(res.offer.op).message:match("^[^.]+"), "pack the rowing bag: not in the school holidays", "one tap")
    for text, want in pairs({
      ["delete rowing"] = "Stop rowing", ["Theo quit rowing"] = "Stop rowing", ["rowing last time 24 February"] = "Stop rowing after Wed 24 Feb", ["rowing only until end of March"] = "Stop rowing after Wed 31 Mar",
      ["rowing moves to Friday 18:00 next week only"] = "Move rowing to Fri 1 Jan 18:00, only this time", ["dentist Friday 15:30 next week"] = "Event: dentist · Fri 1 Jan 15:30",
      ["Mira gym mon wed fri 7am except holidays"] = "3 events: gym · ",
    }) do eq(parse(text).says:sub(1, #want), want, text) end
    line("no rowing on 13 January")
    eq(parse("rowing on 13 January after all").says, "rowing is on again on Wed 13 Jan, which was skipped", "after all")
    clear("rowing")
    clear("pack the rowing bag")
  end
  whose_week()

  do
  local function a_bad_month()
    -- Glass goes out every other week. Not ticked then, and ticked a few days later: that one was meant.
    local glass = add("note", "todo", "Glass recycling out", { due = "2026-12-18", repeats = "biweekly", status = "open" }, lena)
    local answer = send({ op = "done", rule = "todo_due", id = glass, due = "2027-01-01" })
    eq(answer.message, "Glass recycling out: done on Fri 18 Dec. Next time Fri 1 Jan.", "the one that was missed")
    eq(lib.note[glass].meta.due .. answer.offer.label, "2027-01-01Fri 1 Jan is done too", "and the next one is still to come")
    eq(send(answer.offer.op).message, "Done: Glass recycling out. Next time Fri 15 Jan.", "or that as well")
    lib.note[glass].meta = { due = "2026-12-16", repeats = "weekly", status = "open" }
    eq(send({ op = "done", rule = "todo_due", id = glass, due = "2026-12-23" }).message, "Done for Wed 23 Dec: Glass recycling out. Next time Wed 30 Dec.", "tomorrow's stands at the kerb tonight")
    clear("Glass recycling out")
    for text, puts in pairs({ ["Put out organic bin"] = true, ["Newspaper bin out"] = true, ["Put out organic waste"] = true, ["Cardboard collection"] = true, ["Yellow sack"] = true,
      ["Collection"] = false, ["Stamp collection"] = false, ["Sort the waste"] = false, ["Buy bin bags"] = false }) do eq(FH.capture.puts_out(text), puts, text) end
    truthy(line("cardboard collection every other Friday Lena").message:find("If it is missed, it goes after a day.", 1, true), "it says so")
    clear("cardboard collection")

    -- Three weeks nobody ticked anything.
    local chores = {}
    for i = 1, 7 do chores[i] = add("note", "todo", "chore " .. i, { due = "2026-12-0" .. i, repeats = "weekly", status = "open" }, lena) end
    local single, bill = add("note", "todo", "once", { due = "2026-12-01", status = "open" }, lena), add("note", "todo", "pay the rent", { due = "2026-12-01", repeats = "monthly", status = "open" }, lena)
    local function today_page(can)
      local e = { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = can, ctx = {} }
      local data = { todos = { items = {} }, persons = { items = {} } }
      for _, id in ipairs({ chores[1], chores[2], chores[3], chores[4], chores[5], chores[6], chores[7], single, bill }) do data.todos.items[#data.todos.items + 1] = lib.note[id] end
      local m = { days = FH.hub.agenda(TODAY, data, TODAY, "2026-12-24"), today = TODAY, owners = {}, todos_undated = {} }
      return FH.hub.today_html(m, data, e)
    end
    truthy(today_page(true):find("7 chores that repeat are late.", 1, true), "one line for all of them")
    eq(today_page(false):find("chores that repeat are late", 1, true), nil, "not for who only reads")
    answer = send({ op = "fresh_start", ids = chores })
    eq(answer.message .. lib.note[chores[3]].meta.due .. lib.note[single].meta.due, "7 chores were let go. Each comes again on its next day.2026-12-242026-12-01", "each on its next day")
    eq(today_page(true):find("chores that repeat are late", 1, true), nil, "and the line is gone")
    send(answer.undo)
    eq(lib.note[chores[3]].meta.due, "2026-12-03", "one undo")
    for i = 1, 7 do clear("chore " .. i) end
    clear("once")
    clear("pay the rent")

    -- One time that somebody had, and the series since: late once.
    local bath = add("note", "todo", "scrub the bath", { due = "2026-12-19", repeats = "weekly", status = "open" }, lena)
    local hers = add("note", "todo", "scrub the bath", { due = "2026-12-12", round_of = bath, round = "2026-12-12", status = "open" }, mira)
    local baths = { lib.note[bath], lib.note[hers] }
    FH.rules.come_round(baths, TODAY)
    eq(baths[2].meta.status .. lib.note[hers].meta.status, "doneopen", "it is over")
    lib.note[bath].meta.due = "2026-12-26"
    baths = { lib.note[bath], lib.note[hers] }
    FH.rules.come_round(baths, TODAY)
    eq(baths[2].meta.status, "open", "as long as no other one has come")
    clear("scrub the bath")
    clear("scrub the bath")

    -- Ticked late on Tuesday: Sunday's is no debt either.
    local sun, midweek = add("note", "todo", "fold the towels", { due = "2026-12-20", repeats = "weekly", status = "open" }, lena), add("note", "todo", "fold the towels", { due = "2026-12-23", done_on = TODAY, repeats = "weekly", status = "open" }, lena)
    baths = { lib.note[sun], lib.note[midweek] }
    FH.rules.one_of_days(baths, TODAY, {})
    eq(baths[1].meta.due .. tostring(baths[1].lapsed.missed), "2026-12-27nil", "one tick for both days")
    clear("fold the towels")
    clear("fold the towels")
    eq(parse("take vitamins every day Lena").says, "To-do: take vitamins · starting Tue 22 Dec, every day · Lena", "whose vitamins they are")
  end
  a_bad_month()
  end

  -- (A function of its own: the host's engine has room for so many locals in one.)
  do local function who_cannot()
    local function labels(of) local said = {} for k, each in ipairs(of) do said[k] = each.label end return table.concat(said, ", ") end
    -- Who does it, when Theo cannot: nothing is written beside it.
    line("polish the brass every Saturday, Theo then Mira then Lena")
    local there = parse("Theo can't polish the brass on Saturday")
    eq(there.says, "“polish the brass” on Sat 26 Dec: who does it, when Theo can't?", "it is asked")
    eq(labels(there.ask.choices), "Lena, Mira, Make a new entry", "the others")
    eq(parse("Mira can't do the brass on Saturday").says, "“polish the brass” on Sat 26 Dec is not Mira's, Theo has it", "it is not hers")
    send(there.ask.choices[1].op)
    eq(parse("Theo can't polish the brass on 16 January").ask.choices[1].op.person_id, "2", "and three weeks later")
    for _ = 1, 3 do clear("polish the brass") end

    -- Theo has the ride for a week, and what comes after is still one series.
    local id = add("group", "event", "Lena ride to choir", { date = "2026-12-21", time = "07:30", repeats = "weekdays", with = FH.rules.TURNS .. "Mira, Theo", turns_by = "week" }, lena)
    line("Mira does the ride to choir next week")
    eq(parse("Theo does the ride to choir on 14 January").says, "Theo goes along to “Lena ride to choir” on Thu 14 Jan already", "the stand-in is no series of its own")
    eq(parse("Theo does the ride to choir 4 to 8 January").says, "Theo does “Lena ride to choir”, Mon 4 Jan to Fri 8 Jan", "from day to day")
    eq(parse("Theo does the ride to choir in the week of 6 January").says, "Theo does “Lena ride to choir”, Mon 4 Jan to Fri 8 Jan", "the week of a day")
    eq(labels(parse("Mira can't do the ride to choir 4 to 8 January").ask.choices), "Theo, Make a new entry", "a week of it")
    -- And she cannot after all: the days she had for him go to him.
    local back = line("Theo does the ride to choir next week")
    truthy(back.message:find("with Theo", 1, true), "given back: " .. back.message)
    for key, each in pairs(lib.group) do if key == id or each.name == "Lena ride to choir" then lib.group[key] = nil end end

    -- A change that is planned already.
    line("Lena oboe every Wednesday 17:00")
    line("oboe at 17:30 from 20 January")
    eq(parse("oboe is at 18:00 from 10 February").says, "oboe at 18:00, from Wed 10 Feb on", "the part that is on by then")
    eq(line("oboe at 18:00 from now on").message, "oboe at 18:00, from Wed 23 Dec on.", "all of its parts")
    local o_clock = {}
    for _, each in pairs(lib.group) do if each.name == "oboe" then o_clock[#o_clock + 1] = each.meta.time end end
    eq(table.concat(o_clock, " "), "18:00 18:00", "both")

    -- What is packed for it stops with it.
    line("pack the oboe every Wednesday Lena")
    eq(line("oboe last time 24 February").offer.label, "Stop pack the oboe too", "the bag as well")
    for _ = 1, 2 do clear("oboe") end
    clear("pack the oboe")

    -- She is well before that.
    id = add("group", "event", "Lena fever", { date = "2026-12-20", ends_on = "2026-12-27" }, lena)
    for text, want in pairs({ ["Lena is better"] = "Lena is well again: “Lena fever” until Mon 21 Dec, instead of Sun 27 Dec", ["Lena is well again tomorrow"] = "Lena is well from Wed 23 Dec on: “Lena fever” until Tue 22 Dec, instead of Sun 27 Dec",
        ["Lena is back at school on Thursday"] = "Lena is well from Thu 24 Dec on: “Lena fever” until Wed 23 Dec, instead of Sun 27 Dec" }) do eq(parse(text).says, want, text) end
    lib.group[id].meta.date = "2026-12-22"
    eq(parse("Lena is better").says, "Lena is well: “Lena fever” comes off the calendar", "only today")
    lib.group[id] = nil

    -- Off already, a break with its days, and a course that says how often.
    line("Theo fencing every Monday 17:00")
    line("no fencing next week")
    eq(parse("fencing is cancelled next week").says, "fencing is off on Mon 28 Dec already.", "off already")
    eq(parse("no fencing in the winter break, 15 to 19 February").says, parse("no fencing 15 to 19 February").says, "the days of the break")
    clear("fencing")
    eq(parse("Lena piano lesson 10 times from 12 January").says, "Event: piano lesson · Tue 12 Jan, every week until Tue 16 Mar · Lena", "ten weeks")

    -- Shifts of several days keep their way to the list, and a single one that clashes has it as well.
    eq(select(2, FH.away.shifts({ people = { { id = theo, name = "Theo Example", short = "Theo", role = "parent" } } }, { name = "Theo early shift", ownerId = theo, meta = { date = "2027-01-04", ends_on = "2027-01-08" } })), true, "several days")
    eq(select(2, FH.away.shifts({ people = { { id = theo, name = "Theo Example", short = "Theo", role = "parent" } } }, { name = "Theo early shift", ownerId = theo, meta = { date = "2027-01-04" } })), false, "one day")
  end
  who_cannot() end

  do local function from_then_on()
    local function next_of(name)
      local best = nil
      for key, each in pairs(lib.note) do if each.name == name and each.meta.status == "open" and not (best and lib.note[best].meta.due <= each.meta.due) then best = key end end
      return best
    end
    local function dues(name)
      local out_of = {}
      for _, each in pairs(lib.note) do if each.name == name and each.meta.status == "open" and not each.meta.repeats_until then out_of[#out_of + 1] = each.meta.due:sub(6) .. " " .. tostring(each.ownerId) .. (each.meta.with and " turns" or "") end end
      table.sort(out_of)
      return table.concat(out_of, ", ")
    end

    -- Theo from now on, who takes turns with Mira already: the turns are over, and can be kept.
    line("scrub the tiles every Friday Mira and Theo take turns")
    local key = next_of("scrub the tiles")
    local said = send({ op = "move", rule = "todo_due", id = key, only = "2026-12-25", span = "every", person_id = tostring(theo) })
    eq(said.message .. said.offer.label, "scrub the tiles: only Theo from Fri 25 Dec on, no more turns.Keep the turns, Theo first", "not in turns with himself")
    eq(lib.note[key].meta.with, nil, "his alone")
    eq(send(said.offer.op).message, "scrub the tiles: from now on Theo in turns with Mira. Theo has Fri 25 Dec.", "or he begins")
    clear("scrub the tiles")

    -- A weekday more: all of them are dealt out again.
    line("sweep the steps every Tuesday and Friday Lena and Theo take turns")
    eq(dues("sweep the steps"), "12-22 2, 12-25 3", "a day each")
    said = line("sweep the steps also on Sundays")
    truthy(said.message:find("In turns from Tue 22 Dec on: Tue Lena, Fri Theo, Sun Lena.", 1, true), "said: " .. said.message)
    eq(dues("sweep the steps"), "12-22 2 turns, 12-25 3 turns, 12-27 2 turns", "one after the other")
    send(said.undo)
    eq(dues("sweep the steps"), "12-22 2, 12-25 3", "one undo")
    said = send({ op = "move", rule = "todo_due", id = next_of("sweep the steps"), only = "2026-12-29", span = "every", also = { "5", "0" }, also_was = { 5 } })
    eq(said.message, "sweep the steps: every Sun as well. In turns from Tue 29 Dec on: Tue Lena, Fri Theo, Sun Lena.", "from a later week on")
    eq(dues("sweep the steps"), "01-01 3 turns, 01-03 2 turns, 12-29 2 turns", "all of them")
    send(said.undo)

    -- Two missed days of one chore are late once.
    local rows_of = {}
    for _, each in pairs(lib.note) do if each.name == "sweep the steps" then rows_of[#rows_of + 1] = each end end
    FH.rules.one_of_days(rows_of, "2026-12-26", { { id = mira, name = "Mira Example" }, { id = lena, name = "Lena Example" }, { id = theo, name = "Theo Example" } })
    local due_on = {}
    for _, each in ipairs(rows_of) do due_on[#due_on + 1] = each.meta.due end
    table.sort(due_on)
    eq(table.concat(due_on, " "), "2026-12-25 2026-12-29", "Tuesday's is over")
    for _ = 1, 2 do clear("sweep the steps") end

    -- What was changed from a later week on: once that has come, what was before it is over.
    line("oil the hinges every Monday Mira")
    send({ op = "move", rule = "todo_due", id = next_of("oil the hinges"), only = "2027-01-11", span = "every", person_id = tostring(theo) })
    local function open_on(day)
      local out_of = {}
      for _, each in pairs(lib.note) do if each.name == "oil the hinges" then out_of[#out_of + 1] = each end end
      FH.rules.come_round(out_of, day)
      local n = 0
      for _, each in ipairs(out_of) do if each.meta.status ~= "done" then n = n + 1 end end
      return n
    end
    eq(open_on("2027-01-10") .. " " .. open_on("2027-01-12"), "2 1", "one late row")
    for _ = 1, 2 do clear("oil the hinges") end

    -- Removed and back, it is still what a trip gave away.
    local fish = add("note", "todo", "feed the guppies", { due = "2026-12-24", repeats = "weekly", status = "open", skips = "2026-12-31" }, theo)
    local absent = add("group", "event", "Theo away", { date = "2026-12-28", ends_on = "2027-01-02", skipped = "note>" .. fish .. " 2026-12-31" }, theo)
    said = send({ op = "delete", carrier = "todo", id = fish })
    send(said.undo)
    eq(lib.group[absent].meta.skipped, "note>" .. next_of("feed the guppies") .. " 2026-12-31", "under its new id")
    lib.group[absent] = nil
    clear("feed the guppies")

    -- Lines that made a second entry.
    line("Lena bassoon every Wednesday 17:00")
    eq(parse("bassoon is every Wednesday now").says, "bassoon is on Wed already.", "nothing new")
    eq(parse("bassoon is every Thursday now").says, "bassoon only on Thu from now on, no longer on Wed", "changed")
    clear("bassoon")
    eq(parse("Football training Theo Mon and Wed 16:00-17:30 except holidays").says, parse("Football training Theo every Mon and Wed 16:00-17:30 except holidays").says, "every week")
  end
  from_then_on() end

  do local function as_planned()
    -- "Monday to Friday" is every week, and one week is a tap away.
    local lunch = parse("make lunch boxes Monday to Friday")
    eq(lunch.says, "To-do: make lunch boxes · starting Tue 22 Dec, every weekday · nobody yet", "every weekday")
    eq(lunch.ask.choices[1].label, "Only Mon 28 Dec to Fri 1 Jan", "or one week")
    eq(parse(lunch.ask.choices[1].op.text).says, "To-do: make lunch boxes · Mon 28 Dec, every day until Fri 1 Jan · nobody yet", "on each of its days")
    truthy(parse("make lunch boxes next week Monday to Friday").says:find("every day until", 1, true), "a week that is named is that one")
    -- Who takes her is still open.
    for _, text in ipairs({ "Lena chess every Monday 15:00, Mira or Theo picks her up", "Lena chess every Monday 15:00 with Mira or Theo" }) do
      local open_yet = parse(text)
      eq(open_yet.says, "Event: Lena chess · Mon 28 Dec 15:00, every week · Lena", "one entry: " .. text)
      eq(open_yet.ask.choices[1].label .. open_yet.ask.choices[2].label .. open_yet.ask.choices[3].label, "MiraTheoIn turns", "asked")
    end
    truthy(parse("put the bins out every Thursday evening").says:find("gone after a day", 1, true), "bin day, however it is said")

    line("polish shoes every Tuesday Lena and Theo take turns")
    local shoes = nil
    for key, each in pairs(lib.note) do if each.name == "polish shoes" then shoes = key end end
    truthy(parse("polish shoes: Theo does it this week").says:find("^Give “polish shoes” on Tue 22 Dec to Theo"), "handed over by typing")
    line("scour the pans every Friday Mira and Theo take turns")
    eq(parse("swap scour the pans with Theo this week").says, "Swap “scour the pans”: Theo Fri 25 Dec, Mira Fri 1 Jan", "swapped by typing")
    clear("scour the pans")
    -- Lena's 22nd is still open. She has Theo's 29th too, and he her 5th: the 12th stays his, whatever is ticked.
    send({ op = "move", rule = "todo_due", id = shoes, only = "2026-12-29", person_id = tostring(lena) })
    send({ op = "move", rule = "todo_due", id = shoes, only = "2027-01-05", person_id = tostring(theo), swapped = true })
    eq(lib.note[shoes].meta.given, "2027-01-05 > 2027-01-05, 2026-12-29 > 2026-12-29", "which are entries of their own")
    local all_of = { { id = mira, name = "Mira Example" }, { id = lena, name = "Lena Example" }, { id = theo, name = "Theo Example" } }
    local still_late = FH.rules.as_of(lib.note[shoes], "2026-12-28", all_of)
    eq(still_late.meta.due .. " " .. still_late.ownerId, "2026-12-22 " .. lena, "late until the next one comes")
    local passed_on = FH.rules.as_of(lib.note[shoes], "2026-12-30", all_of)
    eq(passed_on.meta.due .. " " .. passed_on.ownerId .. " " .. passed_on.lapsed.missed, "2027-01-12 " .. theo .. " 2026-12-22", "not late twice, and the turns are as planned")
    -- A chore of one person that was put on another day: the same.
    local plain = FH.rules.as_of({ id = 1, name = "polish it", ownerId = lena, meta = { due = "2026-12-22", repeats = "weekly", status = "open", skips = "2026-12-29", given = "2026-12-29 > 2026-12-31" } }, "2026-12-30", all_of)
    eq(plain.meta.due, "2026-12-22", "until its new day")
    for _ = 1, 3 do clear("polish shoes") end
  end
  as_planned() end

  do local function its_days()
    local function rows_named(name)
      local lines = {}
      for _, each in pairs(lib.note) do if each.name == name and each.meta.status == "open" then lines[#lines + 1] = each.meta.due:sub(6) .. " " .. each.meta.repeats .. " " .. tostring(each.ownerId) .. (each.meta.shares and " (" .. each.meta.shares .. ")" or "") end end
      table.sort(lines)
      return table.concat(lines, ", ")
    end
    line("scour the sink every day Lena")
    local seen = parse("scour the sink only on weekends")
    eq(seen.says, "scour the sink only on Sat and Sun from now on", "of what comes every day")
    eq(parse("scour the sink except Sundays").says, "scour the sink not on Sun from now on", "without one")
    eq(parse("no scour the sink on weekends").says, "scour the sink not on Sat and Sun from now on", "or two")
    local said = line("scour the sink only on weekends")
    eq(said.message, "scour the sink: only on Sat and Sun from now on, next on Sat 26 Dec.", "said")
    eq(rows_named("scour the sink"), "12-26 weekly 2, 12-27 weekly 2", "an entry each")
    send(said.undo)
    eq(rows_named("scour the sink"), "12-22 daily 2", "one undo")
    said = line("scour the sink only on weekdays")
    eq(rows_named("scour the sink"), "12-22 weekdays 2", "the working days are one entry")
    send(said.undo)
    -- One weekday is somebody's for good.
    seen = parse("Theo does scour the sink every Monday")
    eq(seen.says, "“scour the sink” on Mondays: Theo, from now on. Lena the other days", "the others stay")
    said = line("Theo does scour the sink every Monday")
    eq(said.message, "scour the sink: Theo every Mon, the other days as before from now on, next on Tue 22 Dec.", "said")
    local rows_now = rows_named("scour the sink")
    truthy(rows_now:find("12-28 weekly 3 (Lena, Theo)", 1, true) and rows_now:find("12-22 weekly 2 (Lena, Theo)", 1, true) and select(2, rows_now:gsub("weekly", "")) == 7, "as one chore: " .. rows_now)
    send(said.undo)
    eq(rows_named("scour the sink"), "12-22 daily 2", "one undo again")
    -- The boxes of the form.
    local sink = nil
    for key, each in pairs(lib.note) do if each.name == "scour the sink" then sink = key end end
    said = send({ op = "move", rule = "todo_due", id = sink, only = "2026-12-22", span = "every", ["repeats"] = "weekly", also = { "6", "1" }, week_days = "1" })
    eq(rows_named("scour the sink"), "12-26 weekly 2, 12-28 weekly 2", "without its own day: " .. tostring(said.message or said.error))
    clear("scour the sink")
    clear("scour the sink")

    line("Lena ballet every Wednesday 17:00")
    line("wax the floor every Monday Lena")
    eq(parse("Theo does wax the floor on Mondays from now on").says, "Give “wax the floor” on Mondays to Theo, from now on", "with its day")
    clear("wax the floor")
    -- School days stay school days.
    line("spelling practice every school day Theo")
    said = line("no spelling practice on Fridays")
    truthy(said.message:find("no longer on Fri from now on", 1, true) or said.message:find("only on Mon", 1, true), "said: " .. said.message)
    local each_off = 0
    for _, kind in ipairs({ lib.note, lib.group }) do for _, each in pairs(kind) do if each.name == "spelling practice" and each.meta.repeats == "weekly" and each.meta.school_days then each_off = each_off + 1 end end end
    eq(each_off, 4, "each of them has the holidays off")
    for _ = 1, 4 do clear("spelling practice") end
    seen = parse("ballet is paused")
    eq(seen.says .. " " .. seen.ask.choices[1].label .. " " .. seen.ask.choices[4].label, "Pause ballet: until when? Only Wed 23 Dec Until I say so", "asked")
    eq(parse("no ballet for the next 3 weeks").says, parse("no ballet for 3 weeks").says, "however it is said")
    truthy(parse("ballet less often").says:find("^ballet is there already"), "a change that it does not know is no new entry")
    eq(parse("buy new ballet shoes").kind, "shopping", "and what only names it is none")
    local ballet = nil
    for key, each in pairs(lib.group) do if each.name == "ballet" then ballet = key end end
    lib.group[ballet].meta.date, lib.group[ballet].meta.repeats_until = "2026-11-04", "2026-12-02"
    seen = parse("ballet starts again on 13 January")
    eq(seen.says, "ballet goes on as it was, from Wed 13 Jan on", "after its end")
    said = line("ballet starts again on 13 January")
    eq(said.message, "ballet goes on, next on Wed 13 Jan.", "as it was")
    eq(lib.group[ballet].meta.repeats_until, "2026-12-02", "and its past stays")
    clear("ballet")
    clear("ballet")
    said = line("Lena waters the bonsai every Monday")
    truthy(said.message:find("“Water the bonsai”", 1, true) or said.message:find("“water the bonsai”", 1, true), "hers, and not in its name: " .. said.message)
    clear("water the bonsai")
  end
  its_days() end

  -- Whatever is written behind the name of something, nothing breaks on it. (Not what it answers, only that it does.)
  do local function read_at_all()
    line("dust the lamps every day Lena")
    line("Theo fencing every Thursday 17:00")
    local broken = {}
    local function try(text)
      local got = parse(text)
      if not got or got.error == "That could not be read." then broken[#broken + 1] = text end
    end
    for _, name in ipairs({ "dust the lamps", "fencing" }) do
      for _, words in ipairs({ "only on weekends", "on weekends from now on", "except Sundays", "every other day from now on", "with Theo from now on", "at 17:00 from now on", "until June", "is off until March", "starts again on 5 March",
        "is Lena's job on Mondays", "on Mondays Lena from now on", "for the next 3 weeks", "an hour later tomorrow", "during the holidays too", "on Tuesday instead of Thursday", "less often", "5:30", "6:30 tomorrow" }) do try(name .. " " .. words) end
      for _, words in ipairs({ "no ", "Theo does ", "Lena can't do ", "skip ", "pause ", "resume ", "no more ", "from now on " }) do
        for _, day in ipairs({ "", " on Fridays", " next week", " from now on" }) do try(words .. name .. day) end
      end
    end
    -- An hour that may be of the morning or of the evening.
    for _, text in ipairs({ "flight 5:30 Tuesday", "run 6:30 tomorrow", "train to Berlin 6:15 Tuesday", "run with Lena tomorrow 6:30", "chess every Monday 15:00, Lena or Mira picks him up" }) do try(text) end
    eq(table.concat(broken, "; "), "", "each of them is read")
    -- The same change in other words, and what is asked where the words leave something open.
    line("sweep the stairs every Saturday Theo")
    for words, want in pairs({
      ["skip dust the lamps on Fridays"] = "dust the lamps not on Fri from now on", ["delete dust the lamps every Friday"] = "dust the lamps not on Fri from now on",
      ["dust the lamps on weekends from now on"] = "dust the lamps only on Sat and Sun from now on", ["pause fencing next week"] = parse("skip fencing next week").says,
      ["no more fencing from now on"] = parse("stop fencing").says, ["fencing half an hour later from now on"] = parse("fencing at 17:30 from now on").says,
      ["fencing on Thursday an hour earlier"] = parse("fencing at 16:00 on Thursday").says, ["dust the lamps is Theo's job on Mondays"] = "“dust the lamps” on Mondays: Theo, from now on. Lena the other days",
      ["dust the lamps every Monday Theo"] = "“dust the lamps” on Mondays: Theo, from now on. Lena the other days", ["fencing is off"] = "Pause fencing: until when? | Only Thu 24 Dec, 2 weeks, 4 weeks, Until I say so",
      ["sweep the stairs twice a week"] = "sweep the stairs twice a week from now on: on which days? | Wed and Sat, Mon and Thu, Tue and Fri, Make a new entry",
      ["Lena can't do dust the lamps on Fridays"] = "“dust the lamps” on Fridays: who does it, when Lena can't? | Mira, Theo, Leave it out then",
      ["fencing during the holidays too"] = "fencing is there already, next on Thu 24 Dec: what changes? | Make a new entry", ["fencing on Monday an hour later"] = "fencing is there already, next on Thu 24 Dec: what changes? | Make a new entry",
      ["move sweep the stairs"] = "sweep the stairs is there already, next on Sat 26 Dec: what changes? | Make a new entry",
    }) do
      local got, given_labels = parse(words), {}
      for i, choice in ipairs(got.ask and got.ask.choices or {}) do given_labels[i] = choice.label end
      eq(want:find(" | ", 1, true) and tostring(got.says) .. " | " .. table.concat(given_labels, ", ") or tostring(got.says), want, words)
    end
    -- One of them is one tap, and one undo.
    local twice_a = send(parse("sweep the stairs twice a week").ask.choices[1].op)
    truthy(twice_a.message:find("Wed", 1, true), twice_a.message)
    send(twice_a.undo)
    for _, plain in ipairs({ "buy fencing gloves", "wash the fencing jacket tomorrow", "ask about more fencing", "sweep the cellar twice a week" }) do
      truthy(not tostring(parse(plain).says):find("is there already", 1, true) and parse(plain).kind ~= "move", "a thing of its own: " .. plain)
    end
    clear("sweep the stairs")
    clear("dust the lamps")
    clear("fencing")
  end
  read_at_all() end

  -- A weekday and the day it begins, together.
  do local function weekday_and_day()
    for words, want in pairs({
      ["empty the tank every 4 weeks on Tuesday from 5 January"] = "To-do: empty the tank · Tue 5 Jan, every 4 weeks · nobody yet",
      ["empty the tank every 3 weeks on Tuesday from 1 January"] = "To-do: empty the tank · Tue 5 Jan, every 3 weeks · nobody yet",
      ["empty the tank on Tuesdays every 6 weeks starting 5 January"] = "To-do: empty the tank · Tue 5 Jan, every 6 weeks · nobody yet",
      ["Lena drums every four weeks on Friday 15:00 from 8 January"] = "Event: Lena drums · Fri 8 Jan 15:00, every 4 weeks · Lena",
    }) do eq(parse(words).says, want, words) end
  end
  weekday_and_day() end
  do local function for_school()
    local added = line("Theo school crossing every weekday 07:15 Mira")
    local labels_of = {}
    for i, choice in ipairs(added.offer and added.offer.choices or { added.offer }) do labels_of[i] = choice.label end
    truthy(table.concat(labels_of, ", "):find("Not in the school holidays", 1, true), "asked at once: " .. added.message .. " " .. table.concat(labels_of, ", "))
    send(added.undo)
  end
  for_school() end

  -- Lena is away, Mira does it, and it was late before that: one row, and one tick.
  do local function one_row()
    local owed = add("note", "todo", "water the ferns", { status = "open", due = "2026-12-12", repeats = "weekly", skips = "2026-12-22" }, 2)
    local stand = add("note", "todo", "water the ferns", { status = "open", due = "2026-12-22", round_of = owed }, 1)
    local items = { { rule = "todo_due", id = owed, title = "water the ferns", date = "2026-12-22", due = "2026-12-12", late = 10 }, { rule = "todo_due", id = stand, title = "water the ferns", date = "2026-12-22", stands_for = owed },
      { rule = "todo_due", id = 9001, title = "hoover", date = "2026-12-22", due = "2026-12-20", late = 2 } }
    FH.hub.once_only(items)
    eq(#items .. " " .. tostring(items[1].stands_for == owed) .. " " .. tostring(items[1].since), "2 true 2026-12-12", "the late one goes along")
    local ticked = send({ op = "done", rule = "todo_due", id = stand, due = "2026-12-22" })
    eq(lib.note[stand].meta.status .. " " .. lib.note[owed].meta.due, "done 2026-12-26", "both are done")
    send(ticked.undo)
    eq(lib.note[stand].meta.status .. " " .. lib.note[owed].meta.due, "open 2026-12-12", "one undo")
    clear("water the ferns")
    clear("water the ferns")
  end
  one_row() end

  local function some_months()
    -- Somebody takes over the bedding while Jonas is away, and does not get to it: it is late, until its next round comes.
    local bedding = add("note", "todo", "Change the sheets", { due = "2026-12-24", repeats = "biweekly", status = "open" }, mira)
    local gone_for = add("group", "event", "Mira away", { date = "2026-12-23", ends_on = "2026-12-26" }, mira)
    calendar()
    one = nil
    for _, row in ipairs(FH.away.list(env(), lib.group[gone_for]).rows) do if row.row.id == bedding then one = row end end
    r = send({ op = "away", carrier = "event", id = gone_for, starts = "2026-12-23", ends = "2026-12-26", meanwhile = { FH.away.key(one) .. " " .. lena } })
    local cover = nil
    for _, row in pairs(lib.note) do if row.meta.round_of == bedding then cover = row end end
    eq(cover.meta.over_after .. " " .. cover.ownerId, "2027-01-06 " .. lena, "till the day before the next one")
    eq(FH.rules.as_of(cover, "2026-12-29", env().people).meta.status, "open", "home again, and still to do")
    eq(FH.rules.as_of(cover, "2027-01-07", env().people).meta.status, "done", "then the next one is there")
    send(r.undo)
    lib.note[bedding], lib.group[gone_for] = nil, nil

    -- Given to somebody for one time and never ticked: the next one is its owner's again.
    local hoover = add("note", "todo", "Hoover the attic", { due = "2026-12-15", repeats = "weekly", status = "open", usually = lib.group[mira].name }, lena)
    by_now = FH.rules.as_of(lib.note[hoover], TODAY, env().people)
    eq(by_now.meta.due .. " " .. by_now.ownerId .. " " .. tostring(by_now.meta.usually), TODAY .. " " .. mira .. " nil", "hers")
    lib.note[hoover] = nil

    -- A new hour or weekday is meant for the one that Mira takes him to as well, and not for one that was moved itself.
    line("rowing Theo every Tuesday 16:00")
    local rows_on = named("group", "rowing").id
    line("Mira takes Theo to rowing on 29 December")
    send({ op = "move", rule = "event_date", id = rows_on, only = "2027-01-05", date = "2027-01-06", span = "once" })
    local regatta, with_her, by_itself
    for _, row in pairs(lib.group) do
      if row.name == "rowing" and row.meta.repeats then regatta = row elseif row.name == "rowing" and row.meta.date == "2026-12-29" then with_her = row elseif row.name == "rowing" then by_itself = row end
    end
    eq(parse("new time for rowing 16:30").says:match(", from then on.*$"), ", from then on, and Tue 29 Dec as well", "said before")
    r = line("rowing now 16:30")
    eq(tostring(with_her.meta.time) .. " " .. tostring(by_itself.meta.time) .. " " .. regatta.meta.time .. " " .. tostring(with_her.meta.with), "16:30 16:00 16:30 Mira", r.message)
    truthy(r.message:find("Tue 29 Dec as well.", 1, true) and r.message:find("Wed 6 Jan", 1, true), r.message)
    send(r.undo)
    eq(with_her.meta.time .. " " .. regatta.meta.time, "16:00 16:00", "undone")
    r = line("rowing on Thursdays instead of Tuesdays")
    eq(with_her.meta.date .. " " .. with_her.meta.round .. " " .. tostring(with_her.meta.with), "2026-12-31 2026-12-31 Mira", r.message)
    eq(regatta.meta.date > "2026-12-31" or tostring(regatta.meta.skips):find("2026-12-31", 1, true) ~= nil, true, "and there is one that week")
    send(r.undo)
    eq(with_her.meta.date .. " " .. regatta.meta.date .. " " .. tostring(regatta.meta.skips), "2026-12-29 2026-12-22 2026-12-29, 2027-01-05", "undone")
    -- It may be once, too.
    local asked = parse("rowing now 16:30")
    eq(asked.ask.choices[1].label:match("^Only") .. " " .. tostring(asked.ask.choices[1].op.span), "Only nil", "only this time")
    for _, words in ipairs({ "rowing is now always at 16:30", "rowing now always 16:30", "new time for rowing: 16:30", "rowing from now on 16:30" }) do truthy(parse(words).says:find("16:30, from then on", 1, true), words) end
    clear("rowing")
    line("trampoline lesson Lena every Tuesday 17:00")
    send({ op = "move", rule = "event_date", id = named("group", "trampoline lesson").id, only = "2026-12-29", time = "17:30", span = "once" })
    truthy(parse("trampoline lesson from now on 17:30").says:find("17:30, from then on", 1, true), "at the hour that one of them has already")
    clear("trampoline lesson")
    -- "Half past five" is in the afternoon.
    line("handball Lena every Monday 17:00")
    truthy(parse("handball at 5:30 from now on").says:find("17:30, from then on", 1, true), parse("handball at 5:30 from now on").says)
    truthy(parse("handball on Mondays and Wednesdays at 5:30 from now on").says:find("17:30", 1, true), parse("handball on Mondays and Wednesdays at 5:30 from now on").says)
    clear("handball")
    -- Said on a Tuesday: the first one after Thursday's.
    line("fencing Lena every Thursday 17:00")
    truthy(parse("fencing moves to Fridays").says:find("Fri 25 Dec 17:00, from then on", 1, true), parse("fencing moves to Fridays").says)
    send({ op = "skip", rule = "event_date", id = named("group", "fencing").id, date = "2026-12-24" })
    truthy(parse("fencing moves to Tuesdays").says:find("Tue 29 Dec 17:00, from then on", 1, true), parse("fencing moves to Tuesdays").says)
    clear("fencing")

    -- Done, in short words; no chores for some days; and how often without a day.
    line("empty the washing machine every day Theo")
    line("sort the socks every Saturday Lena")
    line("feed the hamster every day Lena")
    for _, words in ipairs({ "washing machine done", "the washing machine is done", "Theo did the washing machine", "I did the washing machine" }) do eq(parse(words).says, "Tick off empty the washing machine", words) end
    eq(parse("Theo did the washing machine").ask.choices[1].set.kind, "memory", "or it is one")
    eq(parse("Theo did a handstand").kind, "memory", "and nothing else is ticked")
    local skipped, left_on = parse("no chores next week").says:match("^Skip Mon 28 Dec to Sun 3 Jan: (.+)%. Still on: (.+)$")
    truthy(tostring(skipped):find("empty the washing machine and sort the socks", 1, true) and left_on:find("feed the hamster", 1, true), "all of them, and the hamster is fed")
    eq(parse("no chores for Lena on Saturday").says:match("^[^.]+"), "Skip what Lena has, Sat 26 Dec: sort the socks", "hers")
    r = line("skip all chores this week")
    eq(tostring(named("note", "sort the socks").meta.due) .. " " .. named("note", "empty the washing machine").meta.due, "2027-01-02 2026-12-28", r.message)
    send(r.undo)
    eq(named("note", "sort the socks").meta.due .. " " .. named("note", "empty the washing machine").meta.due, "2026-12-26 " .. TODAY, "undone")
    clear("empty the washing machine") clear("sort the socks") clear("feed the hamster")
    eq(parse("water the ferns twice a week").ask.choices[1].op.text, "water the ferns every Monday and Thursday", "which days")
    eq(parse("dust every weekend Mira").ask.choices[1].op.text, "dust every Saturday and Sunday Mira", "both of them")
  end
  some_months()

  -- Whom it is for and who does it; one time that meets the next; the turns of who goes along; shifts that come again.
  do local function either_of_two()
    local words = { today = TODAY, people = { { id = 1, name = "Mira Example", short = "Mira", home = true }, { id = 3, name = "Theo Example", short = "Theo", home = true, birthday = "2020-04-09" }, { id = 6, name = "Jonas Example", short = "Jonas", home = true, birthday = "1983-12-31" } } }
    local function understood(text) return FH.capture.parse(text, words) end
    for text, want in pairs({ ["bath Theo every Sunday Mira or Jonas"] = "bath Theo 1 in turns with Jonas", ["bath Theo every Sunday, either Mira or Jonas"] = "bath Theo 1 in turns with Jonas",
        ["drive Theo to football every Saturday 9:00 Mira or Jonas"] = "drive Theo to football 3 in turns with Mira, Jonas", ["bath Theo on Sunday Mira or Jonas"] = "bath Theo nil nil",
        ["wash the curtains every 4 weeks after it was done Mira"] = "wash the curtains 1 nil" }) do
        local said = understood(text)
        eq(said.title .. " " .. tostring(said.person_id) .. " " .. tostring(said.with), want, text)
    end
    eq(understood("clean fish tank every month last Saturday").repeats, "month_last", "the last one")
    eq(understood("Good Friday no school 26 March").title .. " " .. understood("Good Friday no school 26 March").date, "Good Friday no school 2027-03-26", "a feast is no weekday")

    line("oil the gate every Saturday Lena")
    local gate = named("note", "oil the gate").id
    local met = send({ op = "move", rule = "todo_due", id = gate, only = "2027-01-02", date = "2027-01-09" })
    truthy(met.message:find("it is there twice", 1, true) and met.offer.op.op == "skip" and met.offer.op.date == "2027-01-09", met.message)
    send(met.undo)
    clear("oil the gate")

    line("Theo rowing every Thursday 18:00")
    local rowed = named("group", "rowing")
    rowed.meta.with = "in turns with Mira, Lena"
    local along = send({ op = "move", rule = "event_date", id = rowed.id, only = "2026-12-31", with = "Mira", span = "once" })
    truthy(along.message:find("Mira has Thu 7 Jan as well.", 1, true) and along.offer.label == "Lena takes Thu 7 Jan instead", along.message)
    truthy(send(along.offer.op).message:find("with Lena", 1, true), "and they have swapped")
    clear("rowing") clear("rowing") clear("rowing")

    line("Lena recorder every Wednesday 18:00 with Mira")
    local block = line("Mira late shift Mon to Fri 13:30 every 3 weeks from 28 December")
    eq(block.offer and block.offer.label, "Skip or give away what Mira has then", block.message)
    local leads = send(block.offer.op)
    truthy(tostring(leads.goto_url):find("week=2026-12-28&skip=", 1, true), "to the list of that week")
    truthy(send(block.offer.op).error, "and once only")
    clear("Mira late shift") clear("Mira late shift") clear("recorder")
  end
  either_of_two() end

  do local function odd_weeks()
    local for_whom = { today = TODAY, people = { { id = 1, name = "Mira Example", short = "Mira", home = true }, { id = 2, name = "Lena Example", short = "Lena", home = true, birthday = "2015-05-03" }, { id = 6, name = "Jonas Example", short = "Jonas", home = true, birthday = "1983-12-31" } } }
    eq(FH.dates.week_number("2027-01-01") .. " " .. FH.dates.week_number("2027-01-04") .. " " .. FH.dates.week_number("2026-01-01") .. " " .. FH.dates.week_number("2024-12-31"), "53 1 1 1", "weeks as calendars number them")
    for text, want in pairs({ ["Paper bin every Tuesday in odd weeks"] = "Paper bin biweekly 2027-01-05 nil", ["Paper bin every even week on Tuesday"] = "Paper bin biweekly 2027-01-12 nil",
        ["paper bin Tuesdays, odd weeks only"] = "paper bin biweekly 2027-01-05 nil", ["Lena flute Tuesdays 15:00 odd weeks"] = "Lena flute biweekly 2027-01-05 nil",
        ["bathroom every Saturday Lena odd weeks, Mira even weeks"] = "bathroom weekly 2026-12-26 in turns with Mira", ["the oddest week"] = "the oddest week nil nil nil" }) do
        local reads_ = FH.capture.parse(text, for_whom)
        eq(reads_.title .. " " .. tostring(reads_.repeats) .. " " .. tostring(reads_.date) .. " " .. tostring(reads_.with), want, text)
    end
    eq(FH.capture.parse("bathroom every Saturday Lena odd weeks, Mira even weeks", for_whom).person_id, 2, "after week 53 the odd ones are hers")

    -- Turns from the panel of entry_ weekday, for both.
    line("Lena jujitsu every Tuesday and Thursday 17:00")
    local on_tue, on_thu = nil, nil
    for k, e in pairs(lib.group) do if tostring(e.name):find("jujitsu") then if FH.dates.weekday(e.meta.date) == 2 then on_tue = k else on_thu = k end end end
    local shared = send({ op = "move", rule = "event_date", id = on_tue, only = "2026-12-29", span = "every", takes = "Mira", with = "in turns with Theo" })
    eq(shared.offer.choices[1].label .. " / " .. shared.offer.choices[2].label, "Thursday as well, taking turns each time / Thursday as well, a week each", shared.message)
    local dealt = send(shared.offer.choices[1].op)
    eq(dealt.message, "jujitsu: in turns from Tue 29 Dec on, Tue Mira, Thu Theo.", "a day each")
    eq(lib.group[on_tue].meta.with .. " " .. lib.group[on_thu].meta.with, "Mira Theo", "and so it is written")
    send(dealt.undo)
    clear("jujitsu") clear("jujitsu") clear("jujitsu") clear("jujitsu")

    -- It ends now, whichever way it is said.
    line("nanny every Friday 19:00")
    truthy(parse("No more nanny on Fridays").says:find("^Stop nanny now"), parse("No more nanny on Fridays").says)
    truthy(parse("stop nanny now").says:find("^Stop nanny now"), "now")
    truthy(parse("nanny starts again on 6 March").says:find("^Pause nanny until Sat 6 Mar"), parse("nanny starts again on 6 March").says)
    clear("nanny")
    line("Lena vaulting every Tuesday and Thursday 17:00")
    eq(parse("no more vaulting").ask.choices[1].label, "Keep Tue 22 Dec and Thu 24 Dec, the last ones", "both ways")
    clear("vaulting") clear("vaulting")

    for name, lapses in pairs({ ["Walk to school"] = true, ["Take Theo to nursery"] = true, ["School run"] = true, ["Pick up parcel"] = false, ["Drive the car to the wash"] = false }) do eq(FH.capture.no_use_later(name) and true or false, lapses, name) end

    -- A week of shifts, and he is away on two days of it.
    line("Mira late shift Mon to Fri 13:30 every 3 weeks from 28 December")
    line("Lena oboe every Monday 18:00 with Mira")
    line("Mira away 28 to 29 December")
    local leave_of = nil
    for _, e in pairs(lib.group) do if tostring(e.name):find("^Mira away") then leave_of = e end end
    local listed_ = FH.away.list(env(), leave_of, {}, {})
    local block_ = nil
    for _, entry_ in ipairs(listed_.rows) do if tostring(entry_.row.name):find("shift") then block_ = entry_ end end
    eq(tostring(block_ and block_.on) .. " " .. tostring(block_ and block_.past), "false 2027-01-01", "not ticked, and said to go on to Friday")
    -- He is away all week, and it is skipped; then only until Tuesday, and it is there again.
    leave_of.meta.ends_on = "2027-01-01"
    local left_ = send({ op = "away", carrier = "event", id = leave_of.id, starts = "2026-12-28", ends = "2027-01-01", items = { "group:" .. block_.row.id } })
    truthy(tostring(lib.group[block_.row.id].meta.skips):find("2026-12-28", 1, true), left_.message or left_.error)
    local short_ = send({ op = "move", rule = "event_date", id = leave_of.id, ends_on = "2026-12-29", span = "every" })
    truthy(not tostring(lib.group[block_.row.id].meta.skips):find("2026-12-28", 1, true), short_.message or short_.error)
    clear("Mira away") clear("oboe") clear("Mira late shift")
  end odd_weeks() end

  -- One time somewhere else, an illness that lasts longer, a week each, and one tick for each time of the day.
  do local function once_there()
    local function all_named(kind, name)
      local rows_ = {}
      for _, row in pairs(lib[kind]) do if row.name == name then rows_[#rows_ + 1] = row end end
      return rows_
    end
    line("Lena trampoline every Friday 17:00")
    local base = all_named("group", "trampoline")[1]
    local there_ = parse("trampoline this Friday at the Boulder Barn")
    truthy(there_.says:find("at the Boulder Barn, only this time", 1, true), there_.says)
    local wrote = line("trampoline this Friday at the Boulder Barn")
    local copy_ = tonumber(wrote.url:match("id=(%d+)"))
    eq(lib.group[copy_].meta.location .. " " .. lib.group[copy_].meta.date .. " " .. tostring(lib.group[base.id].meta.location), "the Boulder Barn 2026-12-25 nil", "only that one")
    truthy(parse("trampoline this Friday at the Boulder Barn").says:find("there on Fri 25 Dec already", 1, true), "not twice")
    send(wrote.undo)
    truthy(parse("trampoline this Friday at 18:00 at the Boulder Barn").says:find("18:00: at the Boulder Barn", 1, true), "with another hour")
    truthy(not tostring(parse("trampoline on Friday in the evening").says):find("in the evening, only", 1, true), "that is no place")
    local party_ = send({ op = "move", rule = "event_date", id = base.id, only = "2026-12-25", span = "once", name = "Trampoline party", location = "" })
    eq(#all_named("group", "Trampoline party"), 1, party_.message or party_.error)
    send(party_.undo)

    -- From now on, and back days later.
    local later_ = send({ op = "move", rule = "event_date", id = base.id, only = "2027-01-01", span = "every", time = "18:30" })
    local function changed_line() return A.changed_html({ carrier = "event", repeats = "weekly", id = base.id, title = "trampoline" }, env()) end
    truthy(changed_line():find("now at 18:30, from Fri 1 Jan on.", 1, true), later_.message .. changed_line())
    local key_ = changed_line():match('(%d[%w%-%.]*)&quot;,&quot;op') or changed_line():match("&quot;key&quot;:&quot;(.-)&quot;")
    eq(send({ op = "back_to_before", key = key_ }).message, "trampoline: as it was before.", "back")
    eq(lib.group[base.id].meta.time .. " " .. changed_line(), "17:00 ", "and nothing more is offered")
    send({ op = "move", rule = "event_date", id = base.id, only = "2026-12-25", span = "every", time = "18:30" })
    key_ = changed_line():match('(%d[%w%-%.]*)&quot;,&quot;op') or changed_line():match("&quot;key&quot;:&quot;(.-)&quot;")
    lib.group[base.id].meta.time = "19:00"
    truthy(tostring(send({ op = "back_to_before", key = key_ }).error):find("changed again", 1, true), "not over somebody's head")
    clear("trampoline")

    line("Lena sick today")
    for _, words in ipairs({ "Lena sick until Friday", "Lena is still ill until Friday" }) do eq(parse(words).says, "Lena sick: until Fri 25 Dec, instead of only Tue 22 Dec", words) end
    line("Lena sick until Friday")
    eq(#all_named("group", "Lena sick") .. " " .. all_named("group", "Lena sick")[1].meta.ends_on, "1 2026-12-25", "one, and longer")
    truthy(not tostring(parse("Mira sick until Friday").says):find("instead of", 1, true), "somebody else")
    clear("Lena sick")

    -- Mondays that are Tuesdays from the 12th on: before, nothing is said of Tuesday.
    line("Lena korfball every Monday and Wednesday 17:00")
    local mon_ = nil
    for id_, e in pairs(lib.group) do if tostring(e.name):find("korfball") and FH.dates.weekday(e.meta.date) == 1 then mon_ = id_ end end
    send({ op = "move", rule = "event_date", id = mon_, only = "2027-01-11", date = "2027-01-12", span = "every" })
    local rows_ = {}
    for _, id_ in ipairs({ "2026-12-30", "2027-01-13" }) do
      for _, item in ipairs(FH.hub.agenda(TODAY, { events = { items = (function() local all_ = {} for _, e in pairs(lib.group) do if tostring(e.name):find("korfball") then all_[#all_ + 1] = e end end return all_ end)() } }, id_, FH.dates.add(id_, 1))) do
        rows_[#rows_ + 1] = item.also_days and FH.hub.weekdays_of(item) or "alone"
      end
    end
    eq(table.concat(rows_, " / "), "Mon and Wed / Tue and Wed", "each for its own week")
    clear("korfball") clear("korfball") clear("korfball")

    for words, want in pairs({ ["Lay the table every day, Mira and Lena in turns by week"] = "Lay the table daily week", ["Mira cooks one week, Lena the next"] = "cook weekly nil" }) do
      local said_ = FH.capture.parse(words, { today = TODAY, people = env().people })
      eq(said_.title .. " " .. said_.repeats .. " " .. tostring(said_.turns_by), want, words)
    end
    local tables_ = parse("Table setting Lena Mon Wed Fri, Theo Tue Thu")
    truthy(tostring(tables_.says):find("Tue 22 Dec and Thu 24 Dec, every week · Theo", 1, true), tostring(tables_.says))
    local drops = parse("Eye drops Theo 3 times a day for 5 days")
    eq(drops.ask.choices[1].label, "Three of them: morning, noon and evening", "one tick for each")
    send(drops.ask.choices[1].op)
    eq(#all_named("note", "Eye drops Theo (morning)") + #all_named("note", "Eye drops Theo (noon)") + #all_named("note", "Eye drops Theo (evening)"), 3, "three chores")
    clear("Eye drops")
  end once_there() end

  -- The same said in other words.
  for words, want in pairs({ ["piano each Monday 4pm term time only"] = "piano weekly 2026-12-28", ["dishwasher daily Lena weekdays only"] = "dishwasher weekdays 2026-12-22", ["dentist Thursday 15 o clock"] = "dentist nil 2026-12-24" }) do
    local said = FH.capture.parse(words, { today = TODAY, people = env().people })
    eq(said.title .. " " .. tostring(said.repeats) .. " " .. tostring(said.date), want, words)
  end
end

-- What one line wrote, the next one knows --------------------------------------
-- (The library answers a query from before the transaction, as the host does.)
do
  reset()
  lib.breaks, lib.ask_all = true, true
  local jonas = add("group", "person", "Jonas Example", { role = "parent", birthday = "1983-08-30" })
  add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" })
  local lena = add("group", "person", "Lena Example", { role = "child", birthday = "2015-05-02" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local ME = { userId = 1, username = "mira", role = "editor" }
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  -- All there is, to compare before and after. (An entry that was deleted comes back under another id.)
  local function state()
    local out = {}
    for _, kind in ipairs({ "note", "group" }) do
      for _, row in pairs(lib[kind]) do out[#out + 1] = row.name .. "|" .. tostring(row.description) .. "|" .. tostring(row.ownerId) .. "|" .. A.encode_meta(row.meta) end
    end
    table.sort(out)
    return table.concat(out, "\n")
  end
  -- Pastes the lines, looks, and takes them back with the one Undo there is.
  local function pasted(lines, what, check)
    local before = state()
    local r = send({ op = "capture", text = table.concat(lines, "\n") })
    truthy(r.ok, what .. ": " .. tostring(r.message or r.error))
    check(r)
    local seen = {}
    for _, op in ipairs(r.undo.ops) do
      local key = op.op == "restore" and op.kind .. op.id
      truthy(not (key and seen[key]), what .. ": one undo for each entry")
      if key then seen[key] = true end
    end
    local back = send(r.undo)
    eq(tostring(back.message or back.error) .. "\n" .. state(), "Undone.\n" .. before, what .. ": undone")
  end
  -- The entries of a name, by day: "2027-01-04>2027-01-08 06:00".
  local function named(name)
    local out = {}
    for _, row in pairs(lib.group) do
      if row.name == name then out[#out + 1] = row.meta.date .. (row.meta.ends_on and ">" .. row.meta.ends_on or "") .. (row.meta.time and " " .. row.meta.time or "") end
    end
    table.sort(out)
    return table.concat(out, ", ")
  end
  local function env() return { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} } end
  local function one(name) for _, row in pairs(lib.group) do if row.name == name then return row end end end

  local judo = add("group", "event", "Judo", { date = "2026-12-11", time = "15:00", repeats = "weekly", school_days = true }, theo)
  pasted({ "No school on Friday 8 January", "No school on Friday 15 January", "No school on Friday 22 January" }, "three days without school", function(r)
    eq(r.message, "3 lines: 3 events. All saved.", "said")
    eq(lib.group[judo].meta.skips .. " | " .. lib.group[judo].meta.called_off, "2027-01-08, 2027-01-15, 2027-01-22 | 2027-01-08, 2027-01-15, 2027-01-22", "all three are off")
    local days = {}
    for _, row in pairs(lib.group) do if row.name == "No school" then days[#days + 1] = row.meta.skipped end end
    table.sort(days)
    eq(table.concat(days, "; "), "group:5 2027-01-08; group:5 2027-01-15; group:5 2027-01-22", "each knows its own")
  end)

  -- A new series and new holidays know of each other, whichever stands first.
  local choir, holidays = "Theo: Choir every Tuesday, not in the holidays", "School holidays 1 to 12 February"
  for what, lines in pairs({ ["the choir first"] = { choir, holidays }, ["the holidays first"] = { holidays, choir } }) do
    pasted(lines, what, function(r)
      eq(r.message, "2 lines: 2 events. All saved.", "and it is not asked for holidays that are there")
      local song, off = one("Choir"), one("School holidays")
      eq(song.meta.date .. " " .. tostring(song.meta.skips) .. " " .. tostring(song.meta.called_off), "2026-12-22 2027-02-02, 2027-02-09 2027-02-02, 2027-02-09", what .. ": not in them")
      eq(lib.group[judo].meta.skips, "2027-02-05, 2027-02-12", what .. ": and nor is what was there")
      truthy(off.meta.skipped:find("group:" .. song.id .. " 2027-02-02 2027-02-09", 1, true) and off.meta.skipped:find("group:" .. judo .. " 2027-02-05 2027-02-12", 1, true), what .. ": they know both, " .. off.meta.skipped)
    end)
  end
  local autumn = add("group", "event", "School holidays", { date = "2027-01-04", ends_on = "2027-01-08" })
  pasted({ holidays, choir }, "with others on the calendar", function()
    eq(one("Choir").meta.skips, "2027-01-05, 2027-02-02, 2027-02-09", "off in both")
    eq(lib.group[autumn].meta.skipped, "group:" .. one("Choir").id .. " 2027-01-05", "those it had already")
  end)
  lib.group[autumn], lib.group[judo] = nil, nil

  local swim = add("group", "event", "Swimming", { date = "2026-12-22", time = "16:00", repeats = "weekly" }, lena)
  pasted({ "no swimming on 5 January", "no swimming on 12 January" }, "two times off", function()
    eq(lib.group[swim].meta.skips .. " | " .. lib.group[swim].meta.called_off, "2027-01-05, 2027-01-12 | 2027-01-05, 2027-01-12", "both")
  end)
  -- What was changed for one time before the series changes is about the series as it was.
  pasted({ "swimming on Tuesday 19 January at 15:00", "from 4 February swimming at 17:00" }, "another hour once, and another for good", function()
    eq(named("Swimming"), "2026-12-22 16:00, 2027-01-19 15:00, 2027-02-09 17:00", "each at its own")
    eq(lib.group[swim].meta.time .. " " .. tostring(lib.group[swim].meta.skips), "17:00 nil", "the later part has no gap")
  end)
  pasted({ "move swimming on 19 January to 20 January", "swimming is on Thursdays at 17:00 from 4 February" }, "another day once, and another for good", function()
    eq(named("Swimming"), "2026-12-22 16:00, 2027-01-20 16:00, 2027-02-04 17:00", "the Wednesday stays")
  end)
  pasted({ "swimming on 19 January is in the north hall", "swimming is on Thursdays at 17:00 from 4 February" }, "another place once, and another day for good", function()
    eq(named("Swimming"), "2026-12-22 16:00, 2027-01-19 16:00, 2027-02-04 17:00", "the Tuesday in the hall stays a Tuesday")
  end)
  -- The same one after the other, as it was typed until now.
  local once = send({ op = "move", rule = "event_date", id = swim, only = "2027-01-19", time = "17:30", span = "once" })
  local good = send({ op = "move", rule = "event_date", id = swim, only = "2027-02-09", date = "2027-02-11", time = "17:00", span = "every" })
  eq(named("Swimming"), "2026-12-22 16:00, 2027-01-19 17:30, 2027-02-11 17:00", good.message)
  send(good.undo)
  good = send({ op = "move", rule = "event_date", id = swim, only = "2027-01-12", date = "2027-01-14", time = "17:00", span = "every" })
  eq(named("Swimming"), "2026-12-22 16:00, 2027-01-14 17:00, 2027-01-19 17:30", "one after it, at an hour of its own, stays as well: " .. good.message)
  send(good.undo)
  send(once.undo)
  lib.group[swim] = nil

  -- Days taken out of one block of shifts, one line for each: the second is in a part that the first one made.
  local early = add("group", "event", "Jonas early shift", { date = "2027-01-04", ends_on = "2027-01-08", time = "06:00", time_to = "14:00", kind = "shift" }, jonas)
  local function off(...)
    local out = {}
    for i, day in ipairs({ ... }) do out[i] = "no early shift on " .. day .. " January" end
    return out
  end
  pasted(off(5, 6), "two neighbouring days", function(r)
    eq(r.message, "2 lines: 2 changes. All saved.", "said")
    eq(named("Jonas early shift"), "2027-01-04 06:00, 2027-01-07>2027-01-08 06:00", "what is left")
  end)
  pasted(off(8, 7, 5), "from the end", function() eq(named("Jonas early shift"), "2027-01-04 06:00, 2027-01-06 06:00", "what is left") end)
  pasted(off(4, 5, 6, 7, 8), "a whole week", function() eq(named("Jonas early shift"), "", "nothing is left") end)
  for id, row in pairs(lib.group) do if row.name == "Jonas early shift" then early = id end end
  local shift = FH.rules.get("event_date")
  local good_one, moved = H.op("skip", { rule = shift.id, id = early, date = "2027-01-06" }, env())
  truthy(good_one, "one by itself: " .. tostring(moved.message))
  eq(named("Jonas early shift"), "2027-01-04>2027-01-05 06:00, 2027-01-07>2027-01-08 06:00", "two and two")
  post(moved.undo)
  -- And of a week of them that comes again: it leaves the series with the first line.
  lib.group[early] = nil
  early = add("group", "event", "Jonas early shift", { date = "2027-01-11", ends_on = "2027-01-15", time = "06:00", time_to = "14:00", kind = "shift", repeats = "three_weekly" }, jonas)
  pasted(off(12, 13), "two days of a week that comes again", function()
    eq(named("Jonas early shift"), "2027-01-11 06:00, 2027-01-11>2027-01-15 06:00, 2027-01-14>2027-01-15 06:00", "the series, and what is left of that week")
    eq(lib.group[early].meta.skips, "2027-01-11", "which it leaves out")
  end)
  pasted(off(11, 12, 13, 14, 15), "all of such a week", function()
    eq(named("Jonas early shift") .. " " .. lib.group[early].meta.skips, "2027-01-11>2027-01-15 06:00 2027-01-11", "only the series is left")
  end)
  lib.group[early] = nil

  -- By itself: what is written, made and deleted, for whoever looks it up in the same save.
  local first, second = add("group", "event", "Rowing", { date = "2027-01-04" }), add("group", "event", "Rowing", { date = "2027-01-05" })
  local function rowing(e, from)
    local out = {}
    for _, row in ipairs(A.look_up("event", ' AND name = "Rowing"', 20, e, function(row) return row.name == "Rowing" and row.meta.date >= (from or "") end)) do out[#out + 1] = row.meta.date .. (row.meta.time or "") end
    table.sort(out)
    return table.concat(out, " ")
  end
  local fine, said = A.atomic(function(_, e)
    eq(rowing(e), "2027-01-04 2027-01-05", "nothing is written yet")
    eq(FH.so_far.any(), false, "nor noted")
    local row = A.entry("group", first, "event", e.tax)
    A.set_meta("group", row, { time = "09:00" })
    row.meta.time = "10:00"
    eq(A.entry("group", first, "event", e.tax).meta.time, "09:00", "as it was written, and not what became of the table")
    eq(#mah.db.mrql_query('type = group AND name = "Rowing"', {}).items > 0 and lib.group[first].meta.time, "09:00", "it is written")
    A.erase("group", second)
    local new = A.create_group(e.tax, "event", { name = "Rowing", meta = { date = "2027-02-01" } })
    eq(rowing(e), "2027-01-0409:00 2027-02-01", "the first changed, the second gone, and a new one")
    eq(rowing(e, "2027-02-01"), "2027-02-01", "what does not fit any more is left out")
    eq(pcall(A.entry, "group", second, "event", e.tax), false, "it is gone by its id, too")
    -- Of one part that is refused nothing is left, and the rest is known as before.
    local ok = A.atomic(function()
      A.set_meta("group", A.entry("group", first, "event", e.tax), { time = "12:00" })
      A.erase("group", new.id)
      A.create_group(e.tax, "event", { name = "Rowing", meta = { date = "2027-03-01" } })
      eq(rowing(e), "2027-01-0412:00 2027-03-01", "inside")
      A.fail("No.")
    end, {}, e)
    eq(tostring(ok) .. " " .. rowing(e), "false 2027-01-0409:00 2027-02-01", "put back")
    return "through"
  end, {}, env())
  eq(tostring(fine) .. " " .. tostring(said) .. " " .. rowing(env()), "true through 2027-01-0409:00 2027-02-01", "and the notes end with the save")
  eq(FH.so_far.any(), false, "all of them")
  local rows = { { id = first, meta = {} } }
  eq(A.by_now("group", rows, function() return true end) == rows, true, "outside of one nothing is looked at or copied")
end

-- One time of what repeats, with what else is said of it ---------------------------------
do
  reset()
  lib.breaks, lib.ask_all = true, true
  local jonas = add("group", "person", "Jonas Example", { role = "parent", birthday = "1983-08-30" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local function env() return { tax = tax, today = TODAY, people = FH.ui.people(tax), can_write = true, ctx = {} } end
  -- What A.this_time does, and that undoing it leaves nothing of it. (Through a table: see `post`.)
  local function this_time(args, details, check)
    local e, got = env(), {}
    args.op, args.span = "move", "once"
    local fine, err = A.atomic(function() got.out = A.this_time(args, details, e) end, {}, e)
    if not fine then return type(err) == "table" and err.user or err end
    eq(e.details or e.once_there, nil, "the next one has none of it")
    check(got.out, function(i) return lib[args.rule == "event_date" and "group" or "note"][got.out.undo.ops[i or 1].id] end)
    return A.atomic(function() A.OPS[got.out.undo.op](got.out.undo, e) end, {}, e)
  end

  local swim = add("group", "event", "Swimming", { date = "2026-12-01", time = "16:00", repeats = "weekly" }, theo)
  lib.group[swim].description = "Please bring: towel"
  eq(this_time({ rule = "event_date", id = swim, only = "2027-01-19", date = "2027-01-20" }, { place = "North hall", said = "The pool is closed.", text = "Please bring: 2 EUR" }, function(out, made)
    eq(out.message, "Swimming: this time on Wed 20 Jan 16:00, instead of Tue 19 Jan. At North hall. The rest stands with it.", "an event: said")
    eq(made().description, "Only this time, in place of Tue 19 Jan. It comes every week. The pool is closed.\n\nPlease bring: 2 EUR\n\nPlease bring: towel", "and written")
    eq(made().meta.location .. tostring(lib.group[swim].meta.location) .. lib.group[swim].description, "North hallnilPlease bring: towel", "the others know nothing of it")
  end), true, "undone")
  eq(lib.group[swim].meta.skips, nil, "as before")
  eq(this_time({ rule = "event_date", id = swim, only = "2027-01-19" }, { said = "Only the big ones." }, function(_, made)
    eq(made().meta.date .. " " .. made().description, "2027-01-19 Only this time, in place of Tue 19 Jan. It comes every week. Only the big ones.\n\nPlease bring: towel", "nothing else has to change for it")
  end), true, "undone")
  eq(this_time({ rule = "event_date", id = swim, only = "2027-01-20" }, { text = "x" }), "That one was moved or skipped already. Reload the page.", "a day it is not on")

  -- A to-do: a later round, the one that is due now, and the last there is.
  local bag = add("note", "todo", "Pack the sports bag", { status = "open", due = "2026-12-28", repeats = "weekly" }, jonas)
  eq(this_time({ rule = "todo_due", id = bag, only = "2027-01-11" }, { text = "With a racket." }, function(_, made)
    eq(made().meta.due .. " " .. made().meta.round_of .. " " .. made().description, "2027-01-11 " .. bag .. " Only this time, in place of Mon 11 Jan. It comes every week.\n\nWith a racket.", "a later round is a to-do of its own")
    eq(lib.note[bag].meta.due .. " " .. lib.note[bag].meta.skips .. tostring(lib.note[bag].description), "2026-12-28 2027-01-11nil", "and the others are as they were")
  end), true, "undone")
  eq(this_time({ rule = "todo_due", id = bag, only = "2026-12-28" }, { text = "With a racket." }, function(_, made)
    eq(made().meta.due .. " " .. lib.note[bag].meta.due .. tostring(lib.note[bag].description), "2026-12-28 2027-01-04nil", "the one that is due now, and the next has nothing of it")
  end), true, "undone")
  lib.note[bag].meta.repeats_until = "2026-12-29"
  eq(this_time({ rule = "todo_due", id = bag, only = "2026-12-28", date = "2026-12-29" }, { text = "With a racket." }, function(out)
    eq(out.undo.op .. " " .. lib.note[bag].meta.due .. " " .. lib.note[bag].description, "restore 2026-12-29 With a racket.", "no other comes after it, so it is the entry itself, with one undo")
  end), true, "undone")
  eq(lib.note[bag].meta.due .. "|" .. lib.note[bag].description, "2026-12-28|", "as before")
  eq(this_time({ rule = "todo_due", id = bag, only = "2026-12-28" }, { text = "With a racket." }, function(out)
    eq(out.message .. " " .. lib.note[bag].description, "Added to “Pack the sports bag”. With a racket.", "and without another day")
  end), true, "undone")

  -- The undo of a description is folded like the others.
  local ops = { { op = "restore", kind = "group", id = 5, set = {}, unset = { "time" }, now = { time = "09:00" }, description = "a", description_now = "a b" } }
  A.join_undo(ops, { op = "restore", kind = "group", id = 5, description = "a b", description_now = "a b c" })
  eq(#ops .. ops[1].description .. "|" .. ops[1].description_now .. "|" .. ops[1].unset[1], "1a|a b c|time", "back to before the first")
  A.join_undo(ops, { op = "recreate", carrier = "event", was = 5, name = "x", description = "a b c", meta = { time = "09:00" } })
  eq(#ops .. ops[1].op .. ops[1].description, "1recreatea", "also when it was deleted after that")
  eq(A.unchanged({ meta = {}, description = "x" }, { description = "a", description_now = "a b" }), false, "a description that was changed since")
end

-- What a letter says of an entry that is there --------------------------------------
do
  reset()
  lib.breaks, lib.ask_all = true, true
  local jonas = add("group", "person", "Jonas Example", { role = "parent", birthday = "1983-08-30" })
  add("group", "person", "Mira Example", { role = "parent", birthday = "1985-03-14" })
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local ME = { userId = 1, username = "mira", role = "editor" }
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  local function facts(row, ...)
    local out = {}
    for _, k in ipairs({ ... }) do out[#out + 1] = tostring(row.meta[k]) end
    return table.concat(out, " ")
  end

  -- An event: what is empty is filled, what is there stays, and the rest goes under the description.
  local zoo = add("group", "event", "Trip to the zoo", { date = "2027-01-15", time = "08:15" }, theo)
  lib.group[zoo].description = "With class 1b."
  local more = { op = "entry_add", carrier = "event", id = zoo, time = "08:15", time_to = "13:00", location = "School gate", text = "The bus leaves at 8:30.", bring = { "Please bring:", "a snack", "rain clothes" } }
  local r = send(more)
  eq(r.message, "Added to “Trip to the zoo”: until 13:00, School gate, what to bring, the details.", "said")
  eq(facts(lib.group[zoo], "time", "time_to", "location"), "08:15 13:00 School gate", "filled")
  eq(lib.group[zoo].description, "With class 1b.\n\nThe bus leaves at 8:30.\n\nPlease bring:\n- a snack\n- rain clothes", "under what is there")
  eq(r.undo.op, "restore", "one undo for all of it")
  local again = send(more)
  eq(again.message .. tostring(again.undo), "“Trip to the zoo” has all of that already.nil", "the same letter read twice")
  local second = send({ op = "entry_add", carrier = "event", id = zoo, time = "09:00", time_to = "15:00", location = "Car park", bring = { "Bitte mitbringen:", "a snack", "2 EUR" } })
  eq(second.message .. " " .. facts(lib.group[zoo], "time", "time_to", "location"), "Added to “Trip to the zoo”: what to bring. 08:15 13:00 School gate", "what is there is not written over")
  eq(FH.hub.bring_text(lib.group[zoo].description), "Please bring: a snack, rain clothes, 2 EUR", "Today names what both letters ask for")
  eq(send(r.undo).error, "That was changed again in the meantime, so it was not undone.", "the description was changed since")
  eq(send(second.undo).message .. send(r.undo).message .. lib.group[zoo].description .. facts(lib.group[zoo], "time", "time_to", "location"), "Undone.Undone.With class 1b.08:15 nil nil", "one after the other, and it is as before")
  lib.group[zoo].description = nil
  r = send({ op = "entry_add", carrier = "event", id = zoo, text = "Bring a <b>hat</b>.\r\nAnd a scarf." })
  eq(lib.group[zoo].description, "Bring a <b>hat</b>.\nAnd a scarf.", "stored as it is, line by line")
  eq(send(r.undo).message .. lib.group[zoo].description, "Undone.", "and empty again")
  -- An end without a time, or that of another time, is none.
  local fair = add("group", "event", "School fair", { date = "2027-01-22" })
  eq(send({ op = "entry_add", carrier = "event", id = fair, time_to = "18:00", ends_on = "2027-01-21" }).undo, nil, "nor is a last day before the first")
  r = send({ op = "entry_add", carrier = "event", id = fair, time = "14:00", time_to = "18:00", ends_on = "2027-01-23" })
  eq(r.message .. facts(lib.group[fair], "time", "time_to", "ends_on"), "Added to “School fair”: 14:00, until 18:00, until Sat 23 Jan.14:00 18:00 2027-01-23", "time, end and last day")
  -- (The parser of these tests has its own limit on the host's Lua.)
  local most = A.DETAILS_MAX
  A.DETAILS_MAX = 100
  for args, want in pairs({ [{ carrier = "person", id = theo }] = "Nothing can be added to that here.", [{ carrier = "event", id = fair, time = "25:00" }] = "That time could not be read.", [{ carrier = "event", id = fair, text = ("x"):rep(101) }] = "That is too long. Use at most 100 characters.",
    [{ carrier = "event", id = fair, text = { "x" } }] = "That text could not be read.", [{ carrier = "todo", id = fair, text = "x" }] = "That entry is missing. Reload the page." }) do
    args.op = "entry_add"
    local refused = send(args)
    truthy(refused.error == want or want:find("missing") and refused.error, tostring(refused.error))
  end
  A.DETAILS_MAX = most

  -- [Move it] and what is new, in one save: one undo.
  local moved = A.atomic(function()
    local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), me = ME, can_write = true, ctx = {} }
    local out = A.OPS.move({ op = "move", rule = "event_date", id = zoo, date = "2027-01-22", time = "08:30" }, env)
    local undo = A.undo_with(out.undo, { A.OPS.entry_add({ carrier = "event", id = zoo, bring = { "Please bring:", "swimming things" } }, env).undo })
    eq(undo.op .. " " .. facts(lib.group[zoo], "date", "time") .. " " .. lib.group[zoo].description, "restore 2027-01-22 08:30 Please bring: swimming things", "moved, and nothing lost")
    lib.kept = undo
  end, {}, {})
  eq(moved, true, "both")
  eq(send(lib.kept).message .. facts(lib.group[zoo], "date", "time") .. lib.group[zoo].description, "Undone.2027-01-15 08:15", "and back")

  -- What a letter says is saved like what is typed, and it may say what kind of event it is.
  local function letter(kind)
    return A.atomic(function()
      local env = { tax = tax, today = TODAY, people = FH.ui.people(tax), me = ME, can_write = true, ctx = {} }
      local out = {}
      for i, title in ipairs({ "Sports day", "Chess club" }) do
        out[i] = A.save({ kind = "event", title = title, date = "2027-02-10", time = "09:00", location = "Example Park", event_kind = kind, items = {} }, {}, env, false)
      end
      lib.kept = out
    end, {}, {})
  end
  eq(letter("activity"), true, "two in one save")
  for _, one in ipairs(lib.kept) do
    eq(facts(lib.group[one.undo.id], "date", "time", "location", "kind"), "2027-02-10 09:00 Example Park activity", "with the kind")
    eq(send(one.undo).message:sub(1, 7), "Removed", "and an undo of its own")
  end
  local refused, why = letter("nonsense")
  eq(tostring(refused) .. " " .. tostring(why.user), "false That choice could not be read.", "a kind that there is not is refused")

  -- One time of what repeats: an entry of its own, and the others know nothing of it.
  local swim = add("group", "event", "Swimming", { date = "2026-12-01", time = "16:00", repeats = "weekly" }, theo)
  lib.group[swim].description = "Please bring: towel"
  r = send({ op = "entry_add", carrier = "event", id = swim, only = "2027-01-19", time_to = "17:00", location = "North hall", bring = { "Please bring:", "2 EUR" } })
  eq(r.message, "Added to “Swimming”, only on Tue 19 Jan: until 17:00, North hall, what to bring.", "said for that one")
  local copy = lib.group[r.undo.ops[1].id]
  eq(facts(copy, "date", "time", "time_to", "location", "round_of", "repeats"), "2027-01-19 16:00 17:00 North hall " .. swim .. " nil", "an entry of its own")
  eq(copy.description, "Only this time, in place of Tue 19 Jan. It comes every week.\n\nPlease bring: 2 EUR\n\nPlease bring: towel", "with the letter's words in front of its own")
  eq(FH.hub.bring_text(copy.description), "Please bring: 2 EUR, towel", "both on Today")
  eq(facts(lib.group[swim], "location", "time_to", "skips") .. " " .. lib.group[swim].description, "nil nil 2027-01-19 Please bring: towel", "the series is as it was")
  eq(send(r.undo).message .. tostring(lib.group[copy.id]) .. facts(lib.group[swim], "skips"), "Undone.nilnil", "undone")
  eq(send({ op = "entry_add", carrier = "event", id = swim, only = "2027-01-20", location = "North hall" }).error, "That one was moved or skipped already. Reload the page.", "a day it is not on")

  -- A to-do: a later round, the one that is due now, and the last there is.
  local bag = add("note", "todo", "Pack the sports bag", { status = "open", due = "2026-12-28", repeats = "weekly" }, jonas)
  r = send({ op = "entry_add", carrier = "todo", id = bag, only = "2027-01-11", time = "07:30", bring = { "Please bring:", "a racket" } })
  eq(r.message, "Added to “Pack the sports bag”, only on Mon 11 Jan: 07:30, what to bring.", "a later one")
  copy = lib.note[r.undo.ops[1].id]
  eq(facts(copy, "due", "time", "round_of") .. " " .. copy.description, "2027-01-11 07:30 " .. bag .. " Only this time, in place of Mon 11 Jan. It comes every week.\n\nPlease bring: a racket", "a to-do of its own")
  eq(facts(lib.note[bag], "due", "time", "skips"), "2026-12-28 nil 2027-01-11", "the others are as they were")
  eq(send(r.undo).message .. tostring(lib.note[copy.id]) .. facts(lib.note[bag], "due", "skips"), "Undone.nil2026-12-28 nil", "undone")
  r = send({ op = "entry_add", carrier = "todo", id = bag, only = "2026-12-28", bring = { "Please bring:", "a racket" } })
  copy = lib.note[r.undo.ops[1].id]
  eq(facts(copy, "due", "round_of") .. " " .. facts(lib.note[bag], "due") .. tostring(lib.note[bag].description), "2026-12-28 " .. bag .. " 2027-01-04nil", "the one that is due now, and the next one has nothing of it")
  eq(send(r.undo).message .. facts(lib.note[bag], "due", "skips"), "Undone.2026-12-28 nil", "undone")
  lib.note[bag].meta.repeats_until = "2026-12-29"
  r = send({ op = "entry_add", carrier = "todo", id = bag, only = "2026-12-28", text = "The hall is cold." })
  eq(r.undo.op .. " " .. lib.note[bag].description, "restore The hall is cold.", "no other comes after it, so it is the entry itself")
  local form = add("note", "todo", "Return the form", { status = "open" })
  r = send({ op = "entry_add", carrier = "todo", id = form, date = "2027-01-13", time = "08:00", location = "nowhere to put it" })
  eq(r.message .. facts(lib.note[form], "due", "time", "location"), "Added to “Return the form”: Wed 13 Jan, 08:00.2027-01-13 08:00 nil", "a day for one that had none")

  -- A trip fills what is empty.
  local sea = add("group", "trip", "Baltic Sea", { status = "idea", starts_on = "2027-02-01" })
  r = send({ op = "entry_add", carrier = "trip", id = sea, date = "2027-02-08", ends_on = "2027-02-05", location = "Example Island", with = "Mira, Theo", text = "The ferry goes at 10:00." })
  eq(r.message, "Added to “Baltic Sea”: until Fri 5 Feb, Example Island, with Mira, Theo, the details.", "said")
  eq(facts(lib.group[sea], "starts_on", "ends_on", "destination", "with", "status") .. " " .. lib.group[sea].description, "2027-02-01 2027-02-05 Example Island Mira, Theo idea The ferry goes at 10:00.", "and written")
  eq(send(r.undo).message .. facts(lib.group[sea], "ends_on", "destination", "with"), "Undone.nil nil nil", "undone")
end

do -- "Hall 5 from now on": a day that was only moved is there as well, and one that had a place of its own keeps it.
  reset()
  lib.breaks, lib.ask_all = true, true
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local ME = { userId = 1, username = "mira", role = "editor" }
  local ball = add("group", "event", "Football", { date = "2026-12-01", time = "16:00", location = "Hall 1", repeats = "weekly", skips = "2027-01-12, 2027-01-26, 2027-02-02" }, theo)
  local function single(date, round, time, place)
    return add("group", "event", "Football", { date = date, time = time, location = place, round = round, round_of = ball, series = lib.group[ball].meta.series, usual = "Tue 16:00" }, theo)
  end
  local moved, gym, late = single("2027-01-13", "2027-01-12", "16:00", "Hall 1"), single("2027-01-26", "2027-01-26", "16:00", "Gym"), single("2027-02-02", "2027-02-02", "18:30", "Hall 1")
  local function facts(row, ...)
    local out = {}
    for i, key in ipairs({ ... }) do out[i] = tostring(row.meta[key]) end
    return table.concat(out, " ")
  end
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  local function places() return facts(lib.group[moved], "date", "time", "location") .. ", " .. facts(lib.group[gym], "date", "time", "location") .. ", " .. facts(lib.group[late], "date", "time", "location") end
  local before = places()
  local r = send({ op = "move", rule = "event_date", id = ball, location = "Hall 5", span = "every" })
  eq(places(), "2027-01-13 16:00 Hall 5, 2027-01-26 16:00 Gym, 2027-02-02 18:30 Hall 5", "the place goes along where it was the old one")
  truthy(r.message:find("Wed 13 Jan and Tue 2 Feb as well", 1, true), r.message)
  eq(send(r.undo).message .. places(), "Undone." .. before, "and back")
  -- From the 19th on: a new place alone divides nothing, so the day before that has it as all of the series has.
  r = send({ op = "move", rule = "event_date", id = ball, only = "2027-01-19", location = "Hall 5", span = "every" })
  eq(places(), "2027-01-13 16:00 Hall 5, 2027-01-26 16:00 Gym, 2027-02-02 18:30 Hall 5", "from some day on")
  eq(send(r.undo).message .. places(), "Undone." .. before, "and back")
  -- With a new hour, too: that is for the days on which only the place is another one. What is on another day keeps its hour.
  r = send({ op = "move", rule = "event_date", id = ball, time = "17:00", location = "Hall 5", span = "every" })
  eq(places(), "2027-01-13 16:00 Hall 5, 2027-01-26 17:00 Gym, 2027-02-02 18:30 Hall 5", "each of the two by itself")
  eq(send(r.undo).message .. places(), "Undone." .. before, "and back")
  -- At 17:00 from 2 March on, and once at 19:00 after that: a new place of the earlier part is for that day as well.
  send({ op = "move", rule = "event_date", id = ball, only = "2027-03-02", time = "17:00", span = "every" })
  local function its(date) for id, row in pairs(lib.group) do if row.name == "Football" and row.meta.date == date then return id, row end end end
  send({ op = "move", rule = "event_date", id = its("2027-03-02"), only = "2027-03-16", date = "2027-03-16", time = "19:00", span = "once" })
  r = send({ op = "move", rule = "event_date", id = its("2026-12-01"), location = "Hall 5", span = "every" })
  eq(facts(select(2, its("2027-03-02")), "time", "location") .. ", " .. facts(select(2, its("2027-03-16")), "time", "location"), "17:00 Hall 5, 19:00 Hall 5", "the later part, and its day")
  truthy(r.message:find("Tue 16 Mar", 1, true), r.message)
  eq(send(r.undo).message .. facts(select(2, its("2027-03-16")), "time", "location"), "Undone.19:00 Hall 1", "and back")
end

do -- "Room 5 from now on", and nothing else, of a block of days that comes every week and has had a day taken out.
  reset()
  lib.breaks, lib.ask_all = true, true
  local theo = add("group", "person", "Theo Example", { role = "child", birthday = "2020-05-02" })
  local ME = { userId = 1, username = "mira", role = "editor" }
  local care = add("group", "event", "Holiday care", { date = "2026-12-07", ends_on = "2026-12-11", time = "14:00", time_to = "16:00", location = "Room 1", repeats = "weekly" }, theo)
  local function send(op)
    lib.calendar = {}
    for id, row in pairs(lib.group) do lib.calendar[id] = row end
    return post(op, ME)
  end
  local function places()
    local out = {}
    for _, row in pairs(lib.group) do if row.meta.round_of == care then out[#out + 1] = row.meta.date .. " " .. tostring(row.meta.location) end end
    table.sort(out)
    return table.concat(out, ", ")
  end
  eq(select(2, send({ op = "block_day", rule = "event_date", id = care, only = "2027-01-04", day = "2027-01-06", to = "skip" })), 200, "")
  local before = places()
  eq(before, "2027-01-04 Room 1, 2027-01-07 Room 1", "")
  for what, more in pairs({ alone = {}, ["with a new name"] = { name = "Afternoon care" }, ["with a new hour"] = { time = "15:00" } }) do
    local op = { op = "move", rule = "event_date", id = care, span = "every", location = "Room 5" }
    for k, v in pairs(more) do op[k] = v end
    local r, status = send(op)
    eq(status, 200, what)
    eq(places(), "2027-01-04 Room 5, 2027-01-07 Room 5", what .. ": the rest of that week goes along")
    eq(send(r.undo).message .. places(), "Undone." .. before, "and back")
  end
end

-- Metadata survives a round trip through Lua -------------------------------------------------
eq(A.encode_meta({ a = {}, b = { c = {} }, d = { "x" } }), '{"d":["x"]}', "empty tables are dropped, lists stay lists")
eq(A.encode_meta({ a = { {}, "x", false } }), '{"a":[{},"x",false]}', "an empty entry does not break a list")
eq(A.encode_meta({ a = {} }), "{}", "nothing left is an empty object")

H.finish()