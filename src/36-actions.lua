-- What the hub's buttons do: one op per action, posted to api/do.
--
--   FH.actions.op(name, function(args, env) ... return { message, undo, goto_url } end)
--
-- An op runs as the person who pressed the button and writes the same fields the
-- ordinary forms write, so an entry stays an ordinary note or group. It refuses
-- by calling FH.actions.fail("a sentence the reader sees"). `undo` is the op that
-- puts back what this one changed. The host runs one request of a plugin at a
-- time, so an op may read an entry and write it back without losing another op's
-- change.

FH.actions = FH.actions or {}
local A = FH.actions
local D = FH.dates
local U = FH.ui

A.OPS = {}
A.TITLE_MAX = 200
A.LINE_MAX = 1000
A.ANSWERS = "answers"
A.ANSWERS_KEPT = 30
-- Of older ones only the ticket is kept: a phone may send a change again days later.
A.TICKETS_KEPT = 300

function A.op(name, fn)
    -- Two files with the same name in mind: the second would take the place of the first without a word.
    if A.OPS[name] then error("The op " .. name .. " is there already.", 2) end
    A.OPS[name] = fn
end

-- A number that is another one after every change made in the hub. A page asks for it, to
-- know whether it has to be drawn again.
A.CHANGES = "changes"
function A.version()
    return U.int(tonumber(mah.kv.get(A.CHANGES)) or 0)
end

function A.fail(message)
    error({ user = message }, 0)
end

-- Passes a host result through, and turns `nil, error` into a refusal.
function A.must(result, err)
    if result == nil then A.fail("That did not work: " .. tostring(err or "unknown error")) end
    return result
end

-- ---------------------------------------------------------------------------
-- Reading and writing entries
-- ---------------------------------------------------------------------------

local WRITERS = { note = "patch_note", group = "patch_group", resource = "patch_resource" }

-- The entry with this id when it is one of `carrier`'s, or a refusal. `carrier`
-- may be nil for ops that take any note, group or file. What comes every day is as it stands today
-- (FH.rules.as_of), but not with `raw`, nor once its last round has passed.
function A.entry(kind, id, carrier, tax, raw)
    id = U.positive_int(id)
    if not id or not WRITERS[kind] then A.fail("That entry is missing. Reload the page.") end
    local result = mah.db.mrql_query("type = " .. kind .. " AND id = " .. U.int(id), { limit = 1, scope = "global" })
    local row = A.by_now(kind, result and result.items or {}, function(one) return one.id == id end)[1]
    if not row then A.fail("That entry is gone. Reload the page.") end
    if carrier then
        local have = kind == "group" and row.categoryId or kind == "note" and row.noteTypeId or row.resourceCategoryId
        if have ~= FH.core.carrier_id(tax, carrier) then
            A.fail("That entry is not a " .. FH.carrier[carrier].name .. " any more. Reload the page.")
        end
    end
    if type(row.meta) ~= "table" then row.meta = {} end
    if carrier == "todo" and not raw and (FH.rules.passes(row.meta, row.name) or row.meta.over_after or FH.rules.changes_hands(row.meta) or row.meta.given) then
        local now = FH.rules.as_of(row, mah.util.today(), function() return U.people(tax) end)
        if now.meta.status == row.meta.status then row = now end
    end
    -- "Mondays and Thursdays" are two entries, of which one counts (FH.rules.one_of_days).
    if carrier == "todo" and not raw and row.meta.repeats == "weekly" and row.meta.status ~= "done" and D.parse(row.meta.due) and row.meta.due < mah.util.today() and not (row.name or ""):find('["\\]') then
        local list = { row }
        for _, other in ipairs(A.of_name("todo", row.name, 20, { tax = tax })) do if other.id ~= row.id then list[#list + 1] = other end end
        FH.rules.one_of_days(list, mah.util.today(), function() return U.people(tax) end)
        row = list[1]
    end
    return row
end

function A.encode_meta(meta)
    local clean = FH.so_far.prune(meta)
    return clean and mah.json.encode(clean) or "{}"
end

-- What a query found, as it is by now (src/34-so-far.lua).
A.by_now = FH.so_far.by_now

-- Whether a row is one of `carrier`'s.
function A.is_a(row, carrier, tax)
    return (row.noteTypeId or row.categoryId or row.resourceCategoryId) == FH.core.carrier_id(tax, carrier)
end

-- The entries of a carrier that a query finds, as they are by now. `clause` is what it asks beside the carrier, from " AND"
-- on, and `fits(row)` asks the same of what this op has written.
function A.look_up(carrier, clause, limit, env, fits)
    local head = FH.rules.entity_clause(carrier, env.tax)
    local result = head and mah.db.mrql_query(head .. clause, { limit = limit, scope = "global" })
    return A.by_now((A.stored_as(carrier)), result and result.items or {}, function(row) return A.is_a(row, carrier, env.tax) and fits(row) end)
end

-- Those of a name, and of the to-dos the open ones.
function A.of_name(carrier, name, limit, env)
    local todo = carrier == "todo"
    return A.look_up(carrier, (todo and " AND " .. FH.rules.TODO_OPEN or "") .. ' AND name = "' .. name .. '"', limit, env,
        function(row) return tostring(row.name):lower() == name:lower() and not (todo and row.meta.status == "done") end)
end

-- Writes to an entry. `fields` are the host's own, and `meta` a table.
function A.write(kind, row, fields)
    local sent = FH.util.copy(fields)
    if fields.meta then sent.meta = A.encode_meta(fields.meta) end
    A.must(mah.db[WRITERS[kind]](row.id, sent))
    FH.so_far.note_down(kind, row, fields)
end

-- Deletes an entry.
function A.erase(kind, id)
    A.must(mah.db["delete_" .. kind](id))
    FH.so_far.gone(kind, id)
end

-- Changes meta keys of an entry. `changes` maps a key to its new value, or to
-- A.NONE to clear it. Returns the op that undoes it.
A.NONE = {}
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do if not same(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

function A.set_meta(kind, row, changes)
    local meta, set, unset, now = {}, {}, {}, {}
    for k, v in pairs(row.meta) do meta[k] = v end
    for k, v in pairs(changes) do
        if meta[k] == nil then unset[#unset + 1] = k else set[k] = meta[k] end
        if v == A.NONE then meta[k] = nil else meta[k], now[k] = v, v end
    end
    A.write(kind, row, { meta = meta })
    row.meta = meta
    -- With the day it stands on by now goes whose turn that is.
    if row.lapsed and row.lapsed.owner ~= row.ownerId then A.write(kind, row, { owner_id = row.ownerId or A.nobody() or 0 }) end
    row.lapsed = nil
    if kind == "group" and changes.skipped ~= nil then FH.away.remember(row.id, row.name, meta) end
    return { op = "restore", kind = kind, id = row.id, set = set, unset = unset, now = now }
end

-- Who owns an entry that is nobody's: no one, or, for an account that is limited to
-- one group, that group, since it may not write outside of it.
function A.nobody()
    return A.limited_to
end

-- A name short enough for a list, and the whole text when it had to be cut.
function A.name_of(text)
    if FH.util.ulen(text) <= A.TITLE_MAX then return text, nil end
    return FH.memories.cut(text, 120), text
end

local function create(kind, fields)
    local sent = FH.util.copy(fields)
    sent.meta = A.encode_meta(fields.meta)
    local row = A.must(mah.db["create_" .. kind](sent))
    FH.so_far.note_down(kind, { id = row.id, entity_type = kind }, fields)
    return row
end

-- `carrier` is nil for an ordinary note, which has no type.
function A.create_note(tax, carrier, fields)
    local id = carrier and FH.core.carrier_id(tax, carrier)
    if carrier and not id then A.fail("Setup has to run again before this works. Ask an administrator.") end
    fields = { name = fields.name, description = fields.description, owner_id = fields.owner_id or A.nobody(), note_type_id = id, meta = fields.meta or {}, resources = fields.resources, groups = fields.groups }
    return create("note", fields)
end

function A.create_group(tax, carrier, fields)
    local id = FH.core.carrier_id(tax, carrier)
    if not id then A.fail("Setup has to run again before this works. Ask an administrator.") end
    local row = create("group", { name = fields.name, description = fields.description, owner_id = fields.owner_id or A.nobody(), category_id = id, meta = fields.meta or {} })
    if fields.meta and fields.meta.skipped then FH.away.remember(row.id, fields.name, fields.meta) end
    return row
end

-- ---------------------------------------------------------------------------
-- Reading what a form sent
-- ---------------------------------------------------------------------------

function A.text(v, max)
    if v == nil then return "" end
    if type(v) ~= "string" then A.fail("That text could not be read.") end
    v = FH.util.trim((v:gsub("%s+", " ")))
    if FH.util.ulen(v) > (max or A.TITLE_MAX) then
        A.fail("That is too long. Use at most " .. (max or A.TITLE_MAX) .. " characters.")
    end
    return v
end

-- An ISO date, nil when empty, a refusal when it is neither.
function A.date(v)
    if v == nil or v == "" then return nil end
    if type(v) ~= "string" or #v ~= 10 or not D.parse(v) then A.fail("That date could not be read.") end
    local year = D.parse(v)
    if year < D.MIN_YEAR or year > D.MAX_YEAR then A.fail("That date is too far away.") end
    return v
end

-- A name for a message, which has a line or two.
function A.brief(name)
    name = tostring(name or "")
    if #name <= 60 then return name end
    return (name:sub(1, 56):gsub("[\128-\255]+$", ""):gsub("%s+%S*$", "")) .. "…"
end

function A.need_date(v)
    return A.date(v) or A.fail("Choose a date first.")
end

local function one_of(v, options)
    if v == nil or v == "" then return nil end
    for _, o in ipairs(options) do
        if o.value == v or o.key == v then return v end
    end
    A.fail("That choice could not be read.")
end

-- The person a form names, checked against the people of the hub, or nil.
function A.person(v, env)
    local id = U.positive_int(v)
    if not id then return nil end
    for _, p in ipairs(env.people) do
        if p.id == id then return p end
    end
    A.fail("That person is not in the hub any more. Reload the page.")
end

-- The name that `usually` keeps for an owner: a person's, or "Everyone". nil for an
-- owner that is no person.
function A.person_named(id, env)
    if not id or id == A.nobody() then return "Everyone" end
    for _, p in ipairs(env.people) do
        if p.id == id then return p.name end
    end
    return nil
end

-- The ids of photos the browser uploaded for this form.
function A.resource_ids(v)
    local out = {}
    for _, id in ipairs(type(v) == "table" and v or {}) do
        out[#out + 1] = U.positive_int(id) or A.fail("The photos could not be read.")
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Capture
-- ---------------------------------------------------------------------------

-- A time from a form, nil for an empty field.
local function clock(v)
    if v == nil or v == "" then return nil end
    if not FH.hub.event_time({ time = v }) then A.fail("That time could not be read.") end
    return v
end

A.clock = clock

-- "Theo dentist 9" under Thursday's "Add" is what "Theo dentist Thursday 9" is in the box: the
-- day is chosen already, and the hour is one all the same. nil without such a number.
local function on_the_day(text, read, opts)
    if not opts.day or read.time or read.unread == "time" or read.repeats or read.also or read.date ~= opts.day or read.kind ~= "todo" and read.kind ~= "event" then return nil end
    for before, hour, behind in text:gmatch("()(%d%d?)()") do
        local alone = (before == 1 or text:sub(before - 1, before - 1) == " ") and (behind > #text or text:sub(behind, behind) == " ") and tonumber(hour) < 24
        -- "Homework chapter 3" is no three o'clock.
        if alone and not FH.capture.COUNTED[(text:sub(1, before - 1):lower():match("(%a+)%s+$")) or ""] then
            local there = { day = false, today = D.add(opts.day, -1) }
            for k, v in pairs(opts) do if there[k] == nil then there[k] = v end end
            there.day = nil
            local again = FH.capture.parse(text:sub(1, before - 1) .. D.weekday_name(opts.day) .. " " .. text:sub(before), there)
            if again.time and again.date == opts.day and (again.kind == "todo" or again.kind == "event") and not again.repeats and not again.also then return again end
        end
    end
    return nil
end

-- What a line means: the parser's reading, and over it the fields somebody set by
-- hand (args.touched names them, "date person_id"). A form for one day (args.day)
-- keeps that day. What belongs on a list goes there all the same, and what somebody said is a
-- memory, unless that day is still to come.
function A.read_line(args, env)
    local touched = {}
    for name in tostring(args.touched or ""):gmatch("[%a_]+") do touched[name] = true end
    local kind = one_of(touched.kind and args.kind or nil, FH.capture.KINDS)
    -- Typed into a row of the week it is that person's, unless the line names another one.
    local cell = (args.cell or "") ~= "" and not touched.person_id and A.person(args.cell, env) or nil
    local opts = { today = env.today, people = env.people, me = cell or env.me, kind = kind, day = A.date(args.day), both = touched.both and args.both ~= "0", one = touched.both and args.both == "0", cell = cell }
    local text = A.text(args.text, A.LINE_MAX)
    if cell and not kind then text = FH.capture.in_row(text, env.today) end
    -- "6-14" in the row of a grown-up is a shift.
    if cell and not kind and text:gsub("\226\128\147", "-"):find("^%s*%d%d?[:%.]?%d*%s*%-%s*%d%d?[:%.]?%d*%s*$") and not (cell.birthday and D.age_on(cell.birthday, env.today, false) < FH.hub.IS_GROWN) then text = "work shift " .. text end
    if FH.memories.photo_count(args) > 0 then
        opts.photos, opts.photo_days = true, FH.memories.days_arg(env, args.photo_days)
        -- Photos can go without a word.
        if text == "" and not kind then opts.kind = "memory" end
    end
    local recipe = not (kind or opts.day) and FH.week.recipe_line(text, env)
    if recipe then return recipe end
    -- "No more pizza fridays", where pizza is the dinner on Fridays.
    local stop = not opts.photos and (not kind or kind == "dinner") and FH.week.stop_line(env, text)
    if stop then return stop end
    -- "No dinner on Friday", "swap dinner Friday and Saturday", "pizza instead of lasagne".
    local said = not opts.photos and (not kind or kind == "dinner") and FH.week.said(env, text, opts.day)
    if said then return said end
    opts.sure = touched.sure
    -- "Hi all, Ben's party is on Saturday, please rsvp by 3 Jan": what it says, without what it is
    -- written around. What she made a memory or a note stays the message it was.
    text = FH.asks.on_calendar(text, env)
    if not kind and not opts.photos and not opts.day then text = FH.asks.in_plain_words(text, env) or text end
    local letter = not opts.photos and (not kind or kind == "event" or kind == "todo") and FH.capture.message(text, env.people, env.today) or nil
    local typed = text
    if letter then text = letter.line end
    -- "Dentist moved to Monday": the one that is there moves, and no second one is made.
    local moves = not opts.photos and (not kind or kind == "event" or kind == "todo") and (FH.asks.move(typed, env, opts.day) or letter and FH.asks.move(text, env, opts.day)) or nil
    if moves and moves.kind and not kind then return moves end
    -- What was moved is an appointment, also when the hub did not have it.
    if moves and moves.hint then opts.kind = opts.kind or "event" end
    local read = FH.capture.parse(moves and moves.text or text, opts)
    if opts.in_place then read = FH.asks.in_place(read, opts, env) end
    read = FH.week.for_many(on_the_day(moves and moves.text or text, read, opts) or read, text, opts, env)
    -- "Haircut Saturday 11", under Sunday: as in the box, the hour goes with the day that is named.
    if opts.day and not kind and read.hint and read.hint:find("not read as a day", 1, true) and text:find("%s%d%d?$") then
        local hub = FH.capture.parse(text, { today = env.today, people = env.people, me = opts.me })
        if hub.date and hub.time and not hub.hint then read = FH.capture.parse(text:gsub("%d%d?$", hub.time, 1), opts) end
    end
    if cell and not kind then read = FH.capture.in_cell(read, text, cell, opts) end
    -- "Away until Sunday", under Friday: these days.
    local what, last_day = nil, nil
    if opts.day and not kind and not (read.ends_on or read.also or read.more or read.turns or read.time) then what, last_day = FH.capture.from_the_day(text, opts.day) end
    if what then
        local these = {}
        for k, v in pairs(opts) do these[k] = v end
        these.kind = "event"
        read = FH.capture.parse(what, these)
        read.date, read.ends_on = opts.day, last_day
    end
    -- "Theo fell off his bike", under today: what happened is a memory there, too.
    if opts.day and opts.day <= env.today and not kind and read.kind == "todo" and not (opts.photos or read.also or read.more or read.time) then
        local told = FH.capture.parse(text, { today = opts.day, people = env.people, me = opts.me })
        if told.kind == "memory" and told.date == opts.day then read = told end
    end
    read.moves = moves
    -- "Swimming every Tuesday 16:00", written on a Tuesday at 18:00: that begins next week. The
    -- time of day is hers, and the page sends it; the server may be somewhere else.
    local clock_day, now = tostring(args.clock):match("^(%d%d%d%d%-%d%d%-%d%d) (%d%d:%d%d)$")
    if clock_day == env.today and (read.repeats == "weekly" or read.repeats == "biweekly" or read.repeats == "daily" or read.repeats == "weekdays") and read.date == env.today and read.time and (read.time_to or read.time) <= now
        and (read.time_to or read.time) >= read.time and not (opts.day or touched.date) and not (" " .. text:lower() .. " "):find("%Wtoday%W") then
        opts.today = D.add(env.today, 1)
        local later = FH.capture.parse(text, opts)
        opts.today = env.today
        -- Not where the line names the date itself.
        if later.repeats == read.repeats and later.date and D.diff(env.today, later.date) <= 7 then
            -- "For 8 weeks" ends a week later as well.
            read.date, read.also, read.until_day, read.skips = later.date, later.also, later.until_day, later.skips
            read.no_day = nil
        end
    end
    -- "Jonas home at 9", written at ten in the morning: the evening is still to come.
    -- Not where she says "am" or "in the morning", nor of what is every day: seven is seven then.
    local line = " " .. text:lower() .. " "
    local said_morning = read.repeats or line:find("%Wmornings?%W") or line:find("%d%s*a%.?m%W")
    if read.no_day and not said_morning and clock_day == env.today and not touched.time and read.time and not read.time_to and read.time <= now and read.time < "12:00" and (" " .. text:lower() .. " "):find("%sat%s+%d%d?%s") then
        local evening = string.format("%02d", tonumber(read.time:sub(1, 2)) + 12) .. read.time:sub(3)
        if evening > now then read.time = evening end
    end
    -- "Theo dentist cancelled", and there is only one: it goes, and nothing is written.
    local off = not (moves or kind or opts.photos) and FH.asks.cancelled(read, env, text)
    if off then return off end
    if not (moves or kind or opts.photos or read.hint) and read.kind == "todo" and FH.asks.is_off_nothing(read, env) then
        local gone = FH.asks.off_already(read, env, tostring(text):lower():find("%sweek%W") and 7 or 1)
        read.hint = gone and A.brief(gone.row.name) .. " is off on " .. D.short(gone.date, env.today) .. " already." or "Nothing called that was found on the calendar."
    end
    local done = not (moves or kind or opts.photos or opts.day) and FH.asks.done(read, env, text)
    if done then return done end
    local there = not (moves or kind or opts.photos or opts.day or args.touched and args.touched ~= "") and FH.asks.there_already(read, env, text)
    if there then return there end
    -- A change of something that is there, in words the hub does not know: it asks, before that is there twice.
    if not (moves or kind or opts.photos or opts.day or args.touched and args.touched ~= "") and (not read.repeats or FH.asks.said_as_change(text)) and (read.kind == "todo" or read.kind == "event" or read.kind == "note") then
        local known = FH.asks.not_understood(text, env)
        if known and not FH.asks.preview(read, args, env) then return known end
    end
    if not (kind or opts.photos or opts.day) and FH.asks.sounds_done(read, text) then read.may_be_past = true end
    if moves and not read.hint then read.hint = moves.hint end
    if opts.day and read.kind == "memory" and opts.day > env.today then
        opts.kind = "todo"
        read = FH.capture.parse(text, opts)
    end
    if not (kind or opts.day or opts.photos or read.explicit) and read.kind == "todo" and not (read.date or read.person_id or read.repeats or read.more) then
        read = FH.asks.dinner(text, env) or read
    end
    if not (kind or opts.day or opts.photos) and (read.kind == "todo" or read.kind == "dinner" or read.kind == "shopping") then read = FH.asks.ingredients(text, env) or read end
    -- "Buy new school shoes" in her row of a day is a job of hers on that day.
    if cell and not kind and read.kind == "shopping" and not text:lower():find("%Wlist") then
        opts.kind = "todo"
        read = FH.capture.parse(text, opts)
        read.may_buy = true
    end
    -- "drugstore: shampoo", "buy shampoo at the drugstore": the list of that store.
    if not opts.day and (not kind or kind == "shopping") and (text:find(":", 1, true) or text:find(" at ", 1, true) or text:find(" from ", 1, true)) then
        local list, rest = FH.shopping.find_list(text, FH.shopping.active(FH.shopping.lists(env.tax)))
        if list then
            local first = text:sub(-#rest) == rest or kind
            local items = FH.capture.parse(rest, { today = env.today, people = env.people, kind = first and "shopping" or nil })
            if items.kind == "shopping" then
                items.list, items.list_name = list.id, FH.shopping.title(list)
                read = items
            end
        end
    end
    -- "cat food", when that is what stands on the list or was bought before.
    if not opts.day and not kind and read.kind == "todo" and not (read.date or read.person_id or read.repeats or read.explicit) and #text < 40 then
        -- "Get cat food" is as much of one.
        local thing = text:gsub("^[gG]et%s+", "")
        if FH.shopping.knows(FH.shopping.lists(env.tax), thing) then
            opts.kind = "shopping"
            read = FH.capture.parse(thing, opts)
        end
    end
    if touched.date or touched.repeats then read.from_done = nil end
    -- "10 times" are as many when they begin later.
    if touched.date and read.counted and read.until_day and read.date and A.date(args.date) then read.until_day = D.add(read.until_day, D.diff(read.date, A.date(args.date))) end
    if touched.date then
        local date = A.date(args.date)
        -- She has said which day "wdnsday" is: the line is read once more with it.
        local from, to = text:find(read.strange or "\1", 1, true)
        if date and from then
            local before = text:sub(1, from - 1):gsub("%d+%.?%s+$", "")
            read = FH.capture.parse(before .. date .. text:sub(to + 1), opts)
        end
        read.evenings, read.no_day = nil, nil
        local length = D.diff(read.date, read.ends_on)
        read.date, read.also, read.ends_on = date, nil, date and length and D.add(date, length) or nil
    end
    if touched.ends_on then
        local last = A.date(args.ends_on)
        read.ends_on = last and read.date and last > read.date and last or nil
        if last and read.date and last < read.date then read.hint = "It would end before it begins. Check the days." end
    end
    if touched.time then read.time = args.time ~= "" and args.time or nil end
    if touched.time_to then read.time_to = args.time_to ~= "" and args.time_to or nil end
    if touched.repeats then
        read.school_days = args.repeats == A.SCHOOL_DAYS or nil
        read.repeats = args.repeats == A.SCHOOL_DAYS and "weekdays" or args.repeats ~= "" and args.repeats or nil
        if not read.repeats then read.also, read.until_day = nil, nil end
        -- "School run Mon-Fri", on every weekday: each of them is one day.
        if read.week and read.repeats then read.ends_on = nil end
        -- A job begins today, like one that is typed that way.
        if read.kind == "todo" and read.repeats and not touched.date then read.date = read.date or env.today end
    end
    -- What could not be read was filled in by hand.
    if read.unread and touched[read.unread] then read.hint = nil end
    if touched.until_day and read.repeats then read.until_day = A.date(args.until_day) end
    if read.left_out and (touched.date or touched.repeats or touched.until_day) then FH.capture.leave_out(read) end
    FH.asks.without_holidays(read, args, env)
    if touched.person_id then
        local all = args.person_id == "all"
        local person = not all and A.person(args.person_id, env) or nil
        read.person_id, read.person_name = person and person.id, person and person.name
        if all then read.with = FH.rules.ALL_OF_US elseif read.with == FH.rules.ALL_OF_US then read.with = nil end
        -- "Swimming with Jonas" is for Theo, she says: with Jonas, and not with her who writes it.
        local along = person and read.kind == "event" and FH.capture.companions(text, env.people) or {}
        if #along > 0 and not read.turns then
            local names = {}
            for _, p in ipairs(along) do if p.id ~= person.id then names[#names + 1] = p.short end end
            read.with = #names > 0 and table.concat(names, ", ") or nil
        elseif person and read.with == person.short then
            read.with = nil
        end
    end
    -- "Museum with Oma" in her row is hers, with Oma.
    local along = cell and read.kind == "event" and FH.capture.companions(text, env.people) or {}
    if #along > 0 and not read.turns then
        local names = {}
        for _, p in ipairs(along) do if p.id ~= cell.id then names[#names + 1] = p.short end end
        read.person_id, read.person_name, read.with = cell.id, cell.name, #names > 0 and table.concat(names, ", ") or nil
    end
    -- "Jonas drives her to climbing" in her row: she goes, and he with her.
    if cell and read.kind == "event" and read.person_id and read.person_id ~= cell.id and not read.with and not read.turns then
        local lower = " " .. text:lower():gsub("[%p]", " ") .. " "
        if lower:find("%sher%s") or lower:find("%shim%s") or lower:find("%s" .. cell.short:lower():gsub("%p", "%%%0") .. "%s") then
            read.person_id, read.person_name, read.with = cell.id, cell.name, (FH.hub.person_in(env, read.person_id) or {}).short
        end
    end
    FH.capture.goes_with(read, cell, env)
    -- "Bring Theo to Helga" in his row is for him, and somebody else's job.
    local for_child = cell and read.kind == "todo" and not read.person_id and FH.capture.mentioned(text, { cell }) and cell.birthday and D.age_on(cell.birthday, env.today, false) < FH.hub.IS_GROWN
    if cell and not read.person_id and not read.with and not for_child then
        read.person_id, read.person_name = cell.id, cell.name
        -- "Dentist 9:00 and football 14:00" in his row: both are his.
        for i, more in ipairs(read.more or {}) do
            local part = type(more) == "table" and more or FH.capture.parse(more, { today = env.today, people = env.people, me = env.me, single = true })
            -- "..., buy a present", in the row of a child, is somebody else's job.
            local grown = not (cell.birthday and D.age_on(cell.birthday, env.today, false) < FH.hub.IS_GROWN)
            if (part.kind == "event" or part.kind == "todo" and grown) and not part.person_id and not part.with and not part.turns then part.person_id, part.person_name = cell.id, cell.name end
            read.more[i] = part
        end
    elseif cell and read.kind == "event" and read.person_id ~= cell.id and not read.with then
        -- "Theo dentist" in her row: she takes him.
        local child = FH.hub.person_in(env, read.person_id)
        if child and child.birthday and D.age_on(child.birthday, env.today, false) < FH.hub.IS_GROWN then read.with = cell.short end
    end
    if read.kind == "memory" then FH.memories.read_line(read, touched, args, env) end
    if read.kind == "event" or read.kind == "todo" then
        letter = letter or {}
        read.note, read.location = letter.note, read.location or letter.location
        read.bring = args.bring or letter.bring and { "Please bring:", letter.bring } or nil
        if read.kind == "todo" and letter.location then read.title, read.location = read.title .. ", " .. letter.location, nil end
        if letter.job then
            local job = FH.capture.parse(letter.job, { today = env.today, people = env.people, me = env.me, kind = "todo", single = true })
            if job.title:lower() == "rsvp" then job.title = "rsvp: " .. read.title end
            read.more = { job }
        end
        if read.note and not read.hint and not args.one_of then read.hint = "The whole message is in its description." end
    end
    read.gone = env.gone
    -- Under the "Add" of a day the job is one of that day.
    if read.job then read.day = opts.day end
    return read
end

-- The same, and "Mum" is who the hub knows as her mother.
local function reading(args, env)
    FH.kin.unanswer(env)
    local read = A.read_line(args, env)
    if not FH.kin.answer(env, read, A.text(args.text, A.LINE_MAX)) then return read end
    local again = A.read_line(args, env)
    -- "Theo and Mama in the snow" is no job of hers, and may be a memory.
    if again.unsure or again.may_be_past and not again.date then
        FH.kin.unanswer(env)
        return read
    end
    return again
end

-- "Fri 25 Dec 15:30", "Mon 20 Jul 2027 to Mon 27 Jul 2027", "Tue 22 Dec and Thu 24 Dec,
-- every week until Mon 1 Mar 2027".
local function when_text(read, env)
    if not read.date then return "" end
    local days = { D.short(read.date, env.today) }
    for _, iso in ipairs(read.also or {}) do days[#days + 1] = D.short(iso, env.today) end
    local out = #days > 2 and table.concat(days, ", ", 1, #days - 1) .. " and " .. days[#days] or table.concat(days, " and ")
    if read.no_day then out = "today, " .. out end
    if read.ends_on then out = out .. " to " .. D.short(read.ends_on, env.today) end
    if read.time then out = out .. " " .. read.time .. (read.time_to and ("–" .. read.time_to .. (read.time_to <= read.time and " the next day" or "")) or "") end
    local again = read.repeats and FH.hub.repeats_label(read.repeats, read.repeats:find("^month_") and read.date, read.school_days)
    -- "The first and third Friday of the month" are two entries, and one line says both.
    if again and read.repeats == "month_weekday" and #days > 1 then
        local nth = {}
        for i, iso in ipairs({ read.date, unpack(read.also) }) do nth[i] = D.weekday(iso) == D.weekday(read.date) and math.ceil(tonumber(iso:sub(9, 10)) / 7) or nil end
        table.sort(nth)
        for i, n in ipairs(nth) do nth[i] = FH.hub.NTH[n] end
        if #nth == #days then again = again:gsub("^%a+", function() return FH.shopping.names(nth) end) end
    end
    if again then out = out .. ", " .. again .. (read.until_day and (" until " .. D.short(read.until_day, env.today)) or "") end
    if again and read.skips and not read.school_off then out = out .. ", " .. FH.capture.skips_text(read, env.today) end
    return out
end

-- Who the line is for: a memory can be about several people.
local function who_text(read, env)
    if read.about then return FH.memories.names(read.about) end
    local person = A.person(read.person_id, env)
    return person and person.short or ""
end

-- The description of an entry: what of a long line did not fit into its name, the message it was
-- taken from, and what is to be brought along.
local function in_full(read, text)
    local out = {}
    if read.note or text then out[1] = read.note or text end
    -- (The words of a letter may name all of it, or only the first.)
    local there = read.note ~= nil
    for i = 2, #(read.bring or {}) do if not (read.note and read.note:find(read.bring[i], 1, true)) then there = false end end
    if read.bring and not there then
        out[#out + 1] = #read.bring == 2 and read.bring[1] .. " " .. read.bring[2] or read.bring[1] .. "\n- " .. table.concat(read.bring, "\n- ", 2)
    end
    return #out > 0 and table.concat(out, "\n\n") or nil
end

A.in_full = in_full

local CREATE = {}

-- "Every school day" among the rhythms of a form: every weekday, with `school_days` in the meta.
A.SCHOOL_DAYS = "school_days"

-- The days that a new series leaves out ("except 5 January"), of the rounds of this entry: crossed out in the week like
-- any that is skipped.
function A.left_out(read, repeats)
    local days = {}
    for _, iso in ipairs(repeats and read.date and read.skips or {}) do if iso > read.date and D.next_round(read.date, repeats, iso, nil, read.until_day) == iso or iso == read.date then days[#days + 1] = iso end end
    return #days > 0 and table.concat(days, ", ") or nil
end

function CREATE.note(read, _, env)
    read.date, read.also, read.with = nil, nil, nil
    local name, text = A.name_of(read.title)
    return "note", A.create_note(env.tax, nil, { name = name, description = in_full(read, text), owner_id = read.person_id }), "Note saved"
end

function CREATE.todo(read, _, env)
    local repeats = one_of(read.repeats, FH.REPEAT_OPTIONS)
    if repeats and not read.date then read.date = env.today end
    read.time = clock(read.time)
    if read.time and not read.date then read.date = env.today end
    if not repeats then read.until_day = nil end
    local name, text = A.name_of(read.title)
    read.ends_on = nil
    -- "The last day of every month", written in February: the count begins with a 31st.
    local skips, due, from = A.left_out(read, repeats), read.date, repeats == "monthly" and read.short == read.date and read.counts_from or nil
    -- What is left out is never the one that waits.
    if skips and skips:find(due, 1, true) then
        from = due
        due = D.next_round(from, repeats, from, skips, read.until_day)
        if not due then A.fail("Nothing is left of it. Check the days.") end
    end
    return "note", A.create_note(env.tax, "todo", {
        name = name, description = in_full(read, text), owner_id = read.person_id,
        meta = { status = "open", due = due, time = read.time, with = read.with, turns_by = read.turns_by and tostring(read.with):find(FH.rules.TURNS, 1, true) == 1 and FH.rules.by_week({ turns_by = "week", repeats = repeats }) and "week" or nil, repeats = repeats, repeats_until = read.until_day, repeat_from = from, skips = skips, called_off = skips, school_days = read.school_days or nil,
            shares = repeats and read.shares or nil, let_go = read.let_go and repeats and not FH.hub.DAILY[repeats] or nil, from_done = repeats and read.from_done or nil },
    }), "To-do added"
end

function CREATE.event(read, _, env)
    if not read.date then A.fail("When is it? Choose a date.") end
    read.time = clock(read.time)
    read.time_to = read.time and clock(read.time_to)
    local name, text = A.name_of(read.title)
    local skips = A.left_out(read, read.repeats)
    read.made = { date = read.date, time = read.time, time_to = read.time_to, ends_on = read.ends_on, with = read.with, turns_by = read.turns_by and tostring(read.with):find(FH.rules.TURNS, 1, true) == 1 and FH.rules.by_week({ turns_by = "week", repeats = read.repeats }) and "week" or nil, location = read.location, repeats_until = read.until_day, repeats = one_of(read.repeats, FH.REPEAT_OPTIONS), skips = skips, called_off = skips, school_days = read.school_days or nil,
        -- (A letter says what it is; of what is typed only a shift is known.)
        kind = read.event_kind and one_of(read.event_kind, FH.carrier.event.fields[1].options) or read.title:lower():find("shift", 1, true) and "shift" or nil }
    return "group", A.create_group(env.tax, "event", { name = name, description = in_full(read, text), owner_id = read.person_id, meta = read.made }), "Event added"
end

function CREATE.memory(read, args, env)
    read.time, read.ends_on, read.also, read.repeats, read.until_day = nil, nil, nil, nil, nil
    local made = FH.memories.create(env, {
        text = read.full or read.title, date = read.by_hand and read.date or nil, people = read.about, event = read.event, photo_days = args.photo_days,
        resource_ids = args.resource_ids, taken = args.taken, fresh = args.fresh, left_out = args.left_out, videos = args.videos,
    })
    read.date, read.message, read.undo, read.drop, read.offer = made.date, made.message, made.undo, made.drop, made.offer
    return "note", made
end

function CREATE.gift_idea(read, _, env)
    read.date, read.also = nil, nil
    local name, text = A.name_of(read.title)
    local note = A.create_note(env.tax, "gift_idea", {
        name = name, description = text, owner_id = read.person_id, meta = { status = "idea" },
    })
    return "note", note, "Gift idea saved"
end

-- A name without its small words, to know it again: "the library books" are "my library books".
function A.bare_words(name)
    local out = {}
    for word in tostring(name):lower():gmatch("[%w\128-\255']+") do
        if not (" the a an my our "):find(" " .. word .. " ", 1, true) then out[#out + 1] = word end
    end
    return table.concat(out, " ")
end

-- Whether the same is down for the same day: typed twice, or by both of them.
local function entered_already(read, env)
    local todo = read.kind == "todo"
    local day = read.date and D.lit(read.date)
    if not todo and (read.kind ~= "event" or not day) then return false end
    -- (A letter that has two of that name on that day: FH.read.one_each.)
    if env.one_more then return false end
    -- "Dentist" of Theo and "Dentist" of Lena are two. (`env.instead`: what this one takes the place of.)
    local function alike(row)
        for _, one in ipairs(env.instead or {}) do if one.id == row.id then return false end end
        return not FH.asks.is_gone(env, row.id) and tostring(row.name):lower() == read.title:lower() and not (row.ownerId and read.person_id and row.ownerId ~= read.person_id)
    end
    local clause = day and ((todo and "meta.due = " or "meta.date = ") .. day) or '(meta.due IS NULL OR meta.due = "")'
    local field, open = todo and "due" or "date", todo and " AND " .. FH.rules.TODO_OPEN or ""
    local function is_open(row) return not (todo and row.meta.status == "done") end
    for _, row in ipairs(A.look_up(read.kind, " AND " .. clause .. open, 100, env, function(row) return is_open(row) and (row.meta[field] or "") == (read.date or "") end)) do
        if alike(row) then return " The same was there already, so now it is there twice.", row end
    end
    -- What repeats may be due on another day by now, or come at another rhythm. Mondays and
    -- Thursdays are two entries on purpose, and so are weekdays and Saturdays.
    local function other_days(meta, at)
        local days = read.repeats == "weekly" and FH.read.parts.weekdays_of(meta.repeats, at) or nil
        return days ~= nil and not days[D.weekday(read.date)]
    end
    for _, row in ipairs(read.repeats and day and A.look_up(read.kind, ' AND meta.repeats != ""' .. open .. " ORDER BY name ASC", 100, env, function(row) return is_open(row) and (row.meta.repeats or "") ~= "" end) or {}) do
        local meta = row.meta
        local at = (todo and meta.due or meta.date)
        if alike(row) and D.parse(at) and not (D.parse(meta.repeats_until) and D.diff(read.date, meta.repeats_until) < 0)
            and not (D.parse(read.until_day) and read.until_day < at)
            and not other_days(meta, at) then
            return " It was there already, " .. (FH.hub.repeats_label(meta.repeats, at, meta.school_days) or "again and again") .. ", so now it is there twice.", row
        end
    end
    return false
end
A.entered_already = entered_already

-- The job in "buy milk, call the dentist tomorrow", read like a line of its own.
local function job_of(read, env)
    local opts = { today = env.today, people = env.people, me = env.me, day = read.day }
    local job = FH.capture.parse(read.job, opts)
    if job.kind == "event" then return job end
    opts.kind = "todo"
    return FH.capture.parse(read.job, opts)
end

-- What else the line says, "tacos Friday and pizza Saturday", each part read like a line of its
-- own. Dinners come first and together, since those of one week stand in one note.
local function parts_of(read, env)
    local dinners, others = {}, {}
    for i = 0, #read.more do
        local part = i == 0 and read or type(read.more[i]) == "table" and read.more[i] or FH.capture.parse(read.more[i], { today = env.today, people = env.people, me = env.me, single = true })
        table.insert(part.kind == "dinner" and dinners or others, part)
    end
    if #others > 1 then FH.capture.a_routine(others) end
    return dinners, others
end

-- Saves one line. `alone` is false for one of several, which ask nothing.
-- The name that stands behind it is not said twice: "Event: dentist · Fri 25 Dec 15:00 · Theo",
-- in front or at the end of the line. The entry is called what the box said.
local function bare_title(read, env)
    local who = (read.kind == "event" or read.kind == "todo") and who_text(read, env) or ""
    local words = {}
    for word in read.title:gmatch("%S+") do words[#words + 1] = word end
    if who == "" or #words < 2 then return read.title end
    local name, before = who:lower(), words[#words - 1]:lower()
    -- "Jonas off", "Theo has a fever", "Helga comes", "Lena would love a headlamp" need theirs.
    if words[1]:lower() == name and not words[2]:lower():find("s$") and not (" and & + or in at on to from with away here home off out late early sick ill alone "
        .. "would can can't could will won't should must may might have had need want said told got lost left broke forgot fell grew went came turned back playing going coming allowed "):find(" " .. words[2]:lower() .. " ", 1, true) and not words[2]:find("^%d") then
        table.remove(words, 1)
    elseif words[#words]:lower() == name and not (" for with to from of at by and & or about on in visit meet see call the drive fetch collect get take bring pick up "):find(" " .. before .. " ", 1, true) and not before:find("s$") then
        table.remove(words)
    end
    return table.concat(words, " ")
end

-- The buttons with who may do it, or nil.
function A.may_do(id, read, env)
    local whose, gets, takers = {}, FH.capture.receivers(read, env.people), FH.hub.takers(env)
    -- Who types it is asked for first.
    for i, p in ipairs(takers) do if env.me and p.id == env.me.id then table.insert(takers, 1, table.remove(takers, i)) end end
    local named = FH.hub.does_it(read.title, env)
    for _, p in ipairs(FH.hub.takers_of(read.title, env, takers)) do
        if not gets[p.id] or named and named.id == p.id then whose[#whose + 1] = { label = p.short, op = { op = "move", rule = "todo_due", id = id, person_id = p.id, span = "every" } } end
    end
    if #whose == 0 then return nil end
    if not next(gets) then whose[#whose + 1] = { label = "All of us", op = { op = "move", rule = "todo_due", id = id, with = FH.rules.ALL_OF_US, span = "every" } } end
    return whose
end

-- "Football Theo Mondays and Fridays 16:00": who goes along, asked once for all of its days.
function A.goes_on_all(read, days, made, env)
    local item = { carrier = "event", rule = "event_date", id = made[1], title = read.title, date = days[1], time = read.time, time_to = read.time_to, days = D.diff(env.today, days[1]), owner_id = read.person_id, repeats = read.repeats }
    local names, child = FH.hub.who_goes(item, env)
    if not names or not child then return nil end
    local said, out = {}, {}
    for i, iso in ipairs(days) do said[i] = D.short(iso):match("^%a+") end
    for i, one in ipairs(names) do
        local op = one.op
        if op.op == "goes_alone" then op = { op = "goes_alone", id = made[1], also = { unpack(made, 2) } }
        else
            local ops = {}
            for k, id in ipairs(made) do ops[k] = { op = "move", rule = "event_date", id = id, with = op.with, only = days[k], span = "every" } end
            op = { op = "each_day", ops = ops, days = FH.shopping.names(said) }
        end
        -- (Busy on the first of the days says nothing about the others.)
        out[i] = { label = one.label:gsub("%s*%(.*$", ""), op = op }
    end
    return out
end

local function save(read, args, env, alone)
    if read.title == "" and read.kind == "memory" and #A.resource_ids(args.resource_ids) > 0 then return FH.memories.photos_only(env, read, args) end
    if read.title == "" then A.fail(read.kind == "recipe" and "What is the dish called? Write its name behind “recipe”." or "Type a few words first.") end
    if read.kind == "move" then return read.op and A.OPS[read.op.op](read.op, env) or error({ user = read.says, offer = read.choices and { choices = read.choices } }, 0) end
    if read.stop then return FH.week.stop_rounds(env, read.stop) end
    if read.kind == "recipe" then
        return A.OPS.recipe_add({ name = read.title, ingredients = table.concat(read.items, "\n"), link = read.link, how = read.from, week = env.today,
            resource_ids = args.resource_ids, taken = args.taken, fresh = args.fresh, photo_days = args.photo_days, left_out = args.left_out }, env)
    end
    if read.kind == "shopping" or read.kind == "dinner" then
        if read.kind == "shopping" and read.job and #read.items == 0 then A.fail("Give “" .. read.job .. "” a line of its own.") end
        if read.kind == "dinner" and FH.week.link_of(read.title) then return FH.week.ask_name(env, read.date or env.today, read.title) end
        local out = read.kind == "shopping" and FH.shopping.add(env, read.items, { list = read.list, sum = read.recipe ~= nil }) or read.repeats and FH.week.plan_rounds(env, { read }) or FH.week.plan_dinner(env, read.date or env.today, read.title)
        -- Under the "Add" of a day: the list has no days, and she may have meant that one.
        local on = read.kind == "shopping" and not (read.job or out.offer) and (A.date(args.day) or read.on_day) or nil
        if on and on >= env.today then out.offer = { label = "Also as a to-do on " .. D.short(on, env.today), op = { op = "capture", text = args.text, kind = "todo", touched = "kind", day = not read.on_day and on or nil } } end
        local evening = read.kind == "dinner" and read.evenings and FH.asks.saved(read, args, env)
        if evening then
            out.message, out.offer = out.message .. evening.text, out.offer or {}
            out.offer.choices = evening.offer.choices
        end
        if read.kind == "shopping" and read.hint and not (read.job or read.list) then out.message = out.message .. " " .. read.hint end
        if read.may_be_guests and alone and out.undo and out.undo.op == "dinners" and not tostring(args.touched or ""):find("kind", 1, true) then
            local others = out.offer and (out.offer.choices or { out.offer }) or {}
            out.offer = { choices = { { label = "They are guests", op = { op = "to_guests", back = out.undo, text = A.text(args.text, A.LINE_MAX) } }, others[1], others[2] } }
        end
        local photos = FH.memories.photo_count(args)
        if photos > 0 then out.message = out.message .. (photos == 1 and " The photo was not kept." or " The photos were not kept.") end
        -- "We are out of milk, call the plumber"
        if read.job then
            local job = job_of(read, env)
            local entity, row = CREATE[job.kind](job, args, env)
            local gone = { op = "remove", kind = entity, id = row.id, carrier = job.kind }
            out.message = out.message .. " And " .. (job.kind == "event" and "an event: " or "a to-do: ") .. job.title .. (job.date and (", " .. when_text(job, env)) or "") .. "."
            out.undo = { op = "undo_all", ops = { gone, out.undo } }
        end
        return out
    end
    -- "every Tuesday and Thursday" is one entry for each.
    local title, first, also, undo = bare_title(read, env), read.date, read.also, {}
    local days = { first or false }
    for _, iso in ipairs((read.kind == "todo" or read.kind == "event") and also or {}) do days[#days + 1] = iso end
    local entity, row, message, with, other
    local made = {}
    read.title = title
    if #days == 1 then
        -- The line before this one may have been the holidays.
        if read.unspared and FH.so_far.any() then read.date, read.skips, read.school_off = read.unspared.date, read.unspared.skips, nil end
        FH.away.leave_out(read, args, env)
        first, days[1] = read.date, read.date or false
    end
    local twice = #days == 1 and entered_already(read, env)
    -- Of several weekdays each leaves out its own days without school.
    local each, own_skips, begins, off = #days > 1 and read.school_days and read.repeats and true or false, read.skips, nil, {}
    for i, iso in ipairs(days) do
        read.title, read.date = title, iso or nil
        if each then
            read.also, read.school_off, read.skips = nil, nil, own_skips
            FH.away.leave_out(read, args, env)
            days[i] = read.date
            if not begins or read.date < begins then begins = read.date end
        end
        -- Tuesdays and Fridays in turns: both of a week are the same person's, also when it begins on a Friday.
        local whose, along = read.person_id, read.with
        local turn = #days > 1 and iso and A.turn_days(read, days, env) or nil
        if turn then
            if turn[iso] then read.with, read.person_id, read.shares = turn[iso].with, turn[iso].person_id, turn.shares end
        elseif #days > 1 and iso and read.repeats == "weekly" then
            local k = 0
            for _, day in ipairs(days) do k = math.max(k, math.floor(D.diff(D.week_start(day), D.week_start(iso)) / 7)) end
            local next_one, others = nil, nil
            if k > 0 and read.kind == "todo" then next_one, others = FH.rules.turn(along, whose, env.people, k)
            elseif k > 0 then next_one, others = FH.rules.turned(along, k) end
            if others then read.with = others end
            if others and read.kind == "todo" then read.person_id = next_one end
        end
        if (read.kind == "event" or read.kind == "todo") and read.repeats and read.until_day and read.date and read.until_day < read.date then
            A.fail("It would end before it begins, so there would be none. Check the days.")
        end
        entity, row, message = CREATE[read.kind](read, args, env)
        read.person_id, read.with = whose, along
        undo[#undo + 1] = read.undo or { op = "remove", kind = entity, id = row.id, carrier = read.kind }
        made[#made + 1] = row.id
        read.saved_as = #days == 1 and row.id or nil
        off[#off + 1] = { op = "undo_all", ops = FH.away.remember_off(read, entity, row.id) }
    end
    -- The holidays that remember it: one undo for each, whatever the number of its days.
    for _, op in ipairs(off) do A.join_undo(undo, op) end
    if begins then
        first, also = begins, {}
        for _, iso in ipairs(days) do if iso ~= begins then also[#also + 1] = iso end end
        read.also = also
    end
    -- "Early instead of late": the late shift goes, and one Undo brings it back.
    local was = read.shift_there
    if was then undo[#undo + 1] = A.OPS[was.op.op](was.op, env).undo end
    if read.kind ~= "memory" then
        with = FH.memories.keep_with(env, args, read.kind, made)
        read.drop = with and with.drop
        -- Its undo takes the entries along, and what else was changed is put back as without a photo.
        if with and with.undo then
            local rest = { with.undo }
            for _, op in ipairs(undo) do if op.op ~= "remove" or op.carrier ~= read.kind or not FH.util.contains(made, op.id) then rest[#rest + 1] = op end end
            undo = rest
        end
    end
    -- What was only guessed is one tap from the other: a moment, or a job.
    local typed = A.text(args.text, A.LINE_MAX)
    if (args.touched or "") ~= "" then
        other = nil
    elseif read.kind == "todo" and (read.unsure or #days == 1 and read.may_be_past) then
        other = { label = "Make it a memory", op = { op = "to_memory", id = row.id, text = typed } }
        -- What has a day still to come takes place, sooner than it is a memory.
        if read.date and read.date > env.today and #days == 1 then other = { label = "Make it an event", op = { op = "turn_into", carrier = "todo", id = row.id }, choices = { other } } end
    elseif read.kind == "event" and #days == 1 and FH.hub.DAILY[read.repeats] and alone then
        other = { label = "Make it a to-do", op = { op = "turn_into", carrier = "event", id = row.id } }
    elseif read.guess then
        other = { label = "Make it a to-do", op = { op = "to_todo", id = row.id, text = typed, fresh = undo[1].fresh } }
    end
    if read.kind == "note" and read.guess and (args.touched or "") == "" and not with then
        other = { label = "Make it a to-do", op = FH.asks.instead("note", row.id, { op = "capture", text = typed, kind = "todo", touched = "kind" }) }
    elseif read.kind == "todo" and read.states and (args.touched or "") == "" and not with then
        other = { label = "Make it a note", op = FH.asks.instead("todo", row.id, { op = "capture", text = typed, kind = "note", touched = "kind" }) }
    end
    if read.may_buy and not with then other = { label = "Put it on the shopping list", op = FH.asks.instead("todo", row.id, { op = "capture", text = typed, kind = "shopping", touched = "kind" }) } end
    -- "Chalk for Lena" may be a job or a present. What came with a photo stays what it is.
    if not alone then
        other = nil
    elseif read.kind == "gift_idea" and read.wished and (args.touched or "") == "" and not with then
        other = { label = "Make it a to-do", op = FH.asks.instead("gift_idea", row.id, { op = "capture", text = typed, kind = "todo", touched = "kind" }) }
    end
    if #days > 1 then
        read.date = first
        message = #days .. (read.kind == "event" and " events added" or " to-dos added")
    end
    if #days == 1 and (message == "To-do added" or message == "Event added") then message = message:sub(1, 6):gsub("%s.*", "") .. " “" .. A.brief(title) .. "” added" end
    local when, who = when_text(read, env), who_text(read, env)
    local whose = nil
    -- "Jacket still at school" was sent as a to-do, so whose it is is asked beside the memory.
    local told = (read.unsure or read.may_be_past) and not with and other and (other.op.op == "to_memory" or other.op.op == "turn_into") and other or nil
    if alone and read.kind == "todo" and #days == 1 and not read.person_id and not read.with and (not other or told) and not tostring(args.touched or ""):find("person_id", 1, true) then
        whose = A.may_do(row.id, read, env)
        if whose and read.no_verb and not (told and told.op.op == "turn_into") and not (read.thing or read.may_be_gift or with) and (args.touched or "") == "" then
            whose[#whose + 1] = { label = "Make it an event", op = { op = "turn_into", carrier = "todo", id = row.id } }
        end
        -- "fennel", "bike pump": a thing and no job, so it may as well be bought.
        -- "Beer for Jonas" may be a present besides.
        local gift = read.may_be_gift and { label = "Make it a gift idea", op = FH.asks.instead("todo", row.id, { op = "capture", text = typed, kind = "gift_idea", touched = "kind" }) } or nil
        if told then
            if whose and told.choices then whose[#whose + 1] = told.choices[1] end
            told.choices = whose or told.choices
        elseif read.dish and (args.touched or "") == "" and not with then
            other = { label = "Make it tonight's dinner", op = FH.asks.instead("todo", row.id, { op = "capture", text = typed, kind = "dinner", touched = "kind" }), choices = whose }
        elseif (read.thing or read.short) and (args.touched or "") == "" and not with then
            other = { label = "Put it on the shopping list", op = { op = "to_shopping", id = row.id }, choices = whose }
            if gift and whose then table.insert(whose, gift) end
        elseif gift and (args.touched or "") == "" and not with then
            gift.choices = whose
            other = gift
        end
    end
    -- An appointment of a small child, or of nobody.
    local asks = whose and " Whose job is it?" or ""
    local kid = whose and read.date and FH.hub.about_child(read.title, env.people)
    if kid then asks = " It stands under " .. kid.short .. "." .. asks end
    local ask = alone and #days == 1 and not with and FH.asks.saved(read, args, env, row.id) or alone and #days > 1 and not with and (FH.asks.half_saved(read, args, env, made) or FH.asks.after_holidays(read, args, env, made)) or nil
    if ask then
        other, asks = ask.offer, ask.text
        if ask.double then twice = nil end
    elseif alone and read.kind == "event" and #days == 1 and not other and not twice then
        local item = { carrier = "event", rule = "event_date", id = row.id, title = read.title, date = read.date, time = read.time, time_to = read.time_to, days = D.diff(env.today, read.date),
            owner_id = read.person_id, with = read.with, company = FH.rules.company(read.with, env.people), repeats = read.repeats }
        local names, child = FH.hub.who_goes(item, env)
        if names and not tostring(args.touched or ""):find("person_id", 1, true) or child and names then
            whose, asks = { unpack(names) }, child and " Who goes along?" or FH.capture.comes_home(read.title) and " Who is at home?" or " Who goes?"
        end
    elseif alone and read.kind == "event" and #days > 1 and read.repeats == "weekly" and read.time and read.person_id and not read.with and not other and not twice and not with then
        whose = A.goes_on_all(read, days, made, env)
        if whose then asks = " Who goes along?" end
    end
    -- A lesson comes in the school holidays, too, unless she says so: for good, with one tap.
    local kind_too = other and not ask and not whose and other.op and other.op.op == "turn_into"
    local term = alone and not twice and not with and (not other or whose or kind_too or ask and ask.begins) and FH.away.term_offer(read, made, first, env) or nil
    if term and ask then other = { choices = { other, term } } elseif term and kind_too then other, asks = { choices = { term, other } }, (asks or "") .. term.text elseif term and whose then whose[#whose + 1] = term elseif term then other, asks = term, term.text end
    if term then term.text = nil end
    local weekly = alone and #days > 1 and not other and not with and A.each_week({ kind = read.kind, date = first, also = also, repeats = read.repeats }, args) or nil
    if weekly then other = { label = weekly, op = { op = "each_week", carrier = read.kind, ids = made } } end
    local event = read.kind == "event" and #days == 1 and { id = row.id, name = read.title, ownerId = read.person_id, meta = read.made } or nil
    -- No school then: what is every school day needs no question.
    local pauses, no_school, by_now = nil, "", nil
    if event then pauses, no_school, by_now = FH.away.no_school(env, event) end
    if pauses then A.join_undo(undo, { op = "undo_all", ops = pauses }) end
    local pause = alone and event and not ask and not other and FH.away.offer(env, event, nil, by_now)
    if pause then other, asks = pause, "" end
    local offer = other or read.offer or whose and { choices = whose } or nil
    -- What came with a photo may as well be what the photo shows.
    if with and with.undo and alone and #days == 1 and (read.kind == "event" or read.kind == "todo") and not tostring(args.touched or ""):find("kind", 1, true)
        and not (offer and offer.op and offer.op.op == "to_memory") then
        local memory = { label = "Make it a memory", op = { op = "to_memory", carrier = read.kind, id = row.id, text = typed } }
        if not offer then offer = memory elseif offer.choices then table.insert(offer.choices, memory) else offer = { choices = { offer, memory } } end
    end
    -- What sounded like a dinner or a recipe may as well be one.
    local planned = nil
    if alone and not with and #days == 1 and not tostring(args.touched or ""):find("kind", 1, true) then offer, planned = FH.week.or_eaten(env, read, typed, row.id, offer) end
    asks = (asks or "") .. (planned or "")
    return {
        message = read.message or message .. (who ~= "" and (" for " .. who) or "") .. (read.with and read.kind == "todo" and ((read.with == FH.rules.ALL_OF_US and " for " or who ~= "" and #FH.rules.company(read.with, env.people) > 0 and " and " or ", ") .. read.with .. (read.turns_by and ", a week each" or "")) or "")
            .. (read.with and read.kind == "event" and (read.with == FH.rules.ALL_OF_US and " for all of us" or ", " .. FH.hub.along_text(read.with) .. (read.turns_by and ", a week each" or "")) or "")
            .. (when ~= "" and (", " .. when) or read.kind == "todo" and #days == 1 and " under “To do, no date yet”" or "") .. (with and with.text or "") .. "." .. (#days > 1 and read.date and (A.turn_days(read, days, env) or {}).said and " In turns: " .. A.turn_days(read, days, env).said .. "." or "") .. (with and with.after or "")
            .. (read.hint and read.hint ~= "" and (" " .. read.hint) or "")
            .. ((read.kind == "event" or read.kind == "todo") and FH.hub.clash_text(env, read) or "")
            .. (twice or "") .. (no_school or "") .. (alone and read.kind == "todo" and read.let_go and not read.routine and read.repeats and FH.capture.puts_out(read.title) and " If it is missed, it goes after a day." or "") .. asks .. (read.kind == "note" and asks == "" and " Search finds it, and it stands under “Recently added”." or ""), drop = read.drop,
        undo = #undo == 1 and undo[1] or { op = "undo_all", ops = undo },
        offer = offer,
        memory = read.kind == "memory" and row.id or nil,
        url = read.kind == "memory" and FH.memories.place("note", row.id, read.date) or FH.core.entity_url(entity, U.int(row.id)),
    }
end
-- For whoever has several of them to save in one transaction (`alone` is false there): what a letter says is read like that, too.
A.save = save

-- Saves several things that were typed in one go: the dinners first and together. Returns what
-- the last of them would have answered, the undos, what to say and the files that are deleted after it.
local function save_all(dinners, others, env)
    local out, ops, said, drop = nil, {}, {}, {}
    local function add(one)
        out = out or one
        said[#said + 1] = one.message
        if one.undo then A.join_undo(ops, one.undo) end
        for _, id in ipairs(one.drop or {}) do drop[#drop + 1] = id end
    end
    for _, part in ipairs(dinners) do if FH.week.link_of(part.title) then A.fail("Give the dinner that is a link to the box alone: the hub asks what it is called.") end end
    if #dinners > 0 then add(FH.asks.plan_dinners(env, dinners)) end
    for _, part in ipairs(others) do add(save(part, { text = part.typed, touched = "kind" }, env, false)) end
    return out, #ops > 0 and { op = "undo_all", ops = ops } or nil, said, #drop > 0 and drop or nil
end

-- A pasted list: each line is read as if it was typed alone. What goes on one shopping list goes
-- there at once, since a list that was just written cannot be read back. nil for a single line;
-- else { dinners, others, head, hints, rows }, where the head counts the lines, and a row is one of
-- them with the reading of it and `lines`, its places in the text.
A.LINES_MAX = 40
local COUNTS = { { "shopping", " for shopping", " for shopping" }, { "dinner", " dinner", " dinners" }, { "event", " event", " events" }, { "todo", " to-do", " to-dos" }, { "memory", " memory", " memories" },
    { "gift_idea", " gift idea", " gift ideas" }, { "note", " note", " notes" }, { "recipe", " recipe", " recipes" }, { "move", " change", " changes" }, { "there", " is there already", " are there already" } }
-- The lines of a pasted text that say something, { text, lines, bring }. What a letter begins and
-- ends with is none of them, nor is what it asks to bring along: that goes with the entry before it.
local function said_in(text)
    local C, raw, letter = FH.capture, {}, false
    for line in text:gmatch("[^\r\n]+") do
        line = FH.util.trim(line)
        if line ~= "" then
            -- Without the signs a list has in front: "- milk", "1. milk", "[ ] milk".
            local bare = line:gsub("^[%-%*]%s+", ""):gsub("^\226\128\162%s*", ""):gsub("^%[[ xX]?%]%s*", ""):gsub("^%d%d?[%.%)]%s+", "")
            raw[#raw + 1] = { text = bare, sign = bare ~= line }
            letter = letter or C.is_hello(bare) or C.is_bye(bare) or C.greets(bare)
        end
    end
    local out, into, after_bye, signs = {}, nil, 0, false
    for i, line in ipairs(raw) do
        local bye, named = C.is_bye(line.text)
        local last = out[#out]
        local head, rest = C.to_bring(line.text, letter)
        if line.text == "" or C.is_hello(line.text) then
            into = nil
        elseif bye then
            into, after_bye = nil, named and 0 or 2
        elseif after_bye > 0 and not line.sign and C.is_name(line.text) then
            after_bye = after_bye - 1
        elseif head and last and last.dated then
            last.bring, into, signs = last.bring or { head }, rest == "" and last or nil, false
            if rest ~= "" then last.bring[#last.bring + 1] = rest end
            last.lines[#last.lines + 1] = i
        elseif letter and last and last.dated and not line.sign and #line.text < 80 and not C.names_day(line.text, "2026-01-01") and C.says_when(line.text) and not C.says_time(last.text) then
            -- "Meeting point 8:15 at the school gate": of the day in the line before.
            last.text, last.lines[#last.lines + 1] = last.text:gsub("[%s%.!]+$", "") .. ", " .. line.text:gsub("[%s%.!]+$", ""), i
            into = nil
        elseif into and (line.sign or not signs and not C.says_when(line.text) and #line.text < 40) then
            signs = signs or line.sign
            into.bring[#into.bring + 1] = line.text
            into.lines[#into.lines + 1] = i
        else
            into, after_bye = nil, 0
            -- "Dear parents, on Friday 15 January the class goes to the zoo."
            if C.greets(line.text) and C.names_day(line.text, "2026-01-01") then line.text = C.without_hello(line.text) end
            out[#out + 1] = { text = line.text, lines = { i }, dated = C.says_when(line.text) }
        end
    end
    -- Nothing but politeness is what it is.
    if #out == 0 then for i, line in ipairs(raw) do out[i] = { text = line.text, lines = { i } } end end
    return out
end

local says
local KIND_LABEL = { move = "Change", recipe = "Recipe" }
for _, k in ipairs(FH.capture.KINDS) do KIND_LABEL[k.key] = k.label end

local function lines_of(args, env)
    -- A story has lines, and is one memory.
    if type(args.text) ~= "string" or args.kind == "memory" then return nil end
    -- "Get milk, call dentist and sign form" are three, as long as she chose nothing for the one.
    local apart = nil
    if not args.text:find("\n") and (args.kind or "") == "" and (args.touched or "") == "" and (args.day or "") == "" then
        apart = FH.capture.apart(args.text, { today = env.today, people = env.people, me = env.me })
    end
    if not apart and not args.text:find("%S%s*\n%s*%S") then return nil end
    local all = { dinners = {}, others = {}, hints = {}, rows = {} }
    local lines, lists, count = said_in(apart and table.concat(apart, "\n") or args.text), {}, {}
    -- A letter about one thing is that one thing, with its fields and its question.
    if #lines == 1 then
        args.text, args.bring, args.one_of = lines[1].text, lines[1].bring, true
        return nil
    end
    if #lines > A.LINES_MAX then A.fail("Those are too many lines. Paste at most " .. A.LINES_MAX .. " at once.") end
    local function add(read)
        if read.job then add(job_of(read, env)) end
        if read.kind == "event" and not read.date then read.kind = "todo" end
        if read.hint and read.hint ~= "" then all.hints[#all.hints + 1] = read.hint end
        local list = read.kind == "shopping" and lists[read.list or 0]
        if list then
            for _, item in ipairs(read.items) do list.items[#list.items + 1] = item end
            list.title, list.job = table.concat(list.items, ", "), nil
            return
        end
        if read.kind == "shopping" then lists[read.list or 0], read.job = read, nil end
        all.stop = all.stop or read.stop and read.typed or nil
        table.insert(read.kind == "dinner" and not read.stop and all.dinners or all.others, read)
    end
    for _, line in ipairs(lines) do
        local read = reading({ text = line.text, bring = line.bring, one_of = true, week = args.week, clock = args.clock }, env)
        read.typed = line.text
        local one = read.kind == "move" and read.op and read.op.op == "keep_old" and "there" or read.kind
        count[one] = (count[one] or 0) + 1
        local dinners, others = {}, { read }
        if read.more then dinners, others = parts_of(read, env) end
        if read.dinners then dinners, others = read.dinners, {} end
        -- `says` takes the parts apart, and so it comes last.
        local more = read.more
        if args.rows then
            local said = says(read, env):gsub("^[^:]+: ", "", 1)
            all.rows[#all.rows + 1] = { kind = KIND_LABEL[read.kind] or "", says = said, line = line.text, lines = line.lines }
        end
        read.more = more
        for _, part in ipairs(dinners) do add(part) end
        for _, part in ipairs(others) do
            part.typed = line.text
            add(part)
        end
    end
    -- Both would write into the plan of one week.
    if all.stop and #all.dinners > 0 then A.fail("Give “" .. all.stop .. "” to the box alone, and the dinners after it.") end
    local said = {}
    for _, c in ipairs(COUNTS) do if count[c[1]] then said[#said + 1] = count[c[1]] .. (count[c[1]] == 1 and c[2] or c[3]) end end
    all.apart = apart and table.concat(apart, "\n") or nil
    all.head = #lines .. (apart and " entries: " or " lines: ") .. table.concat(said, ", ")
    return all
end

A.op("capture", function(args, env)
    -- Written on a phone that had no line until days later: "tomorrow" is the day after that.
    local ago = tonumber(args.days_ago)
    if ago and ago >= 1 and ago <= 31 and ago % 1 == 0 then env.today = D.add(env.today, -ago) end
    args.bring, args.rows, args.one_of = nil, nil, nil
    local lines = FH.memories.photo_count(args) == 0 and lines_of(args, env)
    if lines then
        local _, undo, _, drop = save_all(lines.dinners, lines.others, env)
        -- (The holidays were in one of the other lines.)
        for i = #lines.hints, 1, -1 do if lines.hints[i] == FH.away.NO_HOLIDAYS and #FH.away.free_days(env, env.today) > 0 then table.remove(lines.hints, i) end end
        return { message = lines.head .. ". All saved." .. (#lines.hints > 0 and (" " .. table.concat(lines.hints, " ")) or ""), undo = undo, drop = drop }
    end
    local read = reading(args, env)
    if not read.more then return save(read, args, env, true) end
    local dinners, others = parts_of(read, env)
    for _, part in ipairs(others) do
        part.typed = args.text
        part.there = entered_already(part, env) ~= false
    end
    local out, undo, said, drop = save_all(dinners, others, env)
    local offer = #others == 0 and out.offer or nil
    for _, part in ipairs(others) do
        local ask = not offer and part.saved_as and FH.asks.already(part, env, part.saved_as) or nil
        if ask then said[#said + 1], offer = FH.util.trim(ask.text), ask.offer end
    end
    -- "Theo ill, call school": the one job among them is asked for as it is when it stands alone.
    local jobs = {}
    for _, part in ipairs(others) do if part.kind == "todo" and part.saved_as and not part.person_id and not part.with then jobs[#jobs + 1] = part end end
    local whose = not offer and #jobs == 1 and A.may_do(jobs[1].saved_as, jobs[1], env) or nil
    if whose then said[#said + 1], offer = "Whose job is “" .. A.brief(jobs[1].title) .. "”?", { choices = whose } end
    return { message = FH.util.trim(table.concat(said, " ")), undo = undo, offer = offer, drop = drop }
end)

-- A to-do that was something to buy.
A.op("to_shopping", function(args, env)
    local row = A.entry("note", args.id, "todo", env.tax)
    local gone = A.OPS.delete({ carrier = "todo", id = row.id }, env).undo
    local out = FH.shopping.add(env, FH.capture.items(row.name or ""), {})
    local ops = out.undo and (out.undo.op == "undo_all" and out.undo.ops or { out.undo }) or {}
    ops[#ops + 1] = gone
    out.undo = { op = "undo_all", ops = ops }
    return out
end)

-- What an entry of the capture box is for the host, and the type it has to have: a note that
-- keeps a fact is an ordinary one, without a type.
function A.stored_as(carrier)
    if carrier == "note" then return "note", nil end
    return FH.carrier[carrier].kind, carrier
end
-- The entry behind args.id as one of these, and its kind for the host.
local function own_entry(args, tax)
    local kind, carrier = A.stored_as(args.carrier)
    local row = A.entry(kind, args.id, carrier, tax)
    for _, spec in ipairs(carrier and {} or FH.carriers) do
        if spec.kind == "note" and row.noteTypeId and FH.core.carrier_id(tax, spec.key) == row.noteTypeId then A.fail("That entry is not a note any more. Reload the page.") end
    end
    return row, kind, carrier
end

-- Takes back an entry the capture box just made.
A.op("remove", function(args, env)
    if not CREATE[args.carrier] then A.fail("That cannot be undone here.") end
    local row, kind = own_entry(args, env.tax)
    A.erase(kind, row.id)
    return { message = "Removed again." }
end)

-- When the chore of a bin day ends, the residence's bin day does too: else it would come back as
-- nobody's. The undo, or nil.
function A.end_bin_day(row, env)
    local id = U.positive_int(row.meta.bins_of)
    if not id then return nil end
    local fine, home = pcall(A.entry, "group", id, "residence", env.tax)
    local _, round = FH.rules.todo_series(row.meta)
    if not fine or not round then return nil end
    local gone, left, set = D.weekday_name(round), {}, home.meta.trash_days
    for _, day in ipairs(type(set) == "table" and set or {}) do if day ~= gone then left[#left + 1] = day end end
    if type(set) ~= "table" or #left == #set then return nil end
    return A.set_meta("group", home, { trash_days = #left > 0 and left or A.NONE })
end

-- One round of `row` that was put on another day is an entry of its own (`round_of`). Those that
-- are still to come, and the ids of the others.
function A.stand_ins(carrier, kind, row, env)
    local freq = kind == "group" and FH.rules.event_repeats(row.meta) or kind == "note" and row.meta.repeats or ""
    local ahead, past, field = {}, {}, kind == "group" and "date" or "due"
    for _, one in ipairs((freq or "") ~= "" and A.look_up(carrier, " AND meta.round_of = " .. U.int(row.id), 100, env, function(one) return tonumber(one.meta.round_of) == row.id end) or {}) do
        local meta = type(one.meta) == "table" and one.meta or {}
        if tonumber(meta.round_of) == row.id and one.id ~= row.id then
            if D.parse(meta[field]) and meta[field] >= env.today and meta.status ~= "done" then ahead[#ahead + 1] = one else past[#past + 1] = one.id end
        end
    end
    table.sort(ahead, function(x, y) return x.meta[field] < y.meta[field] end)
    return ahead, past
end

-- The same of a part of a series: when it was divided, those of its earlier part stayed with the later one, which has the id
-- that all of them name.
function A.stand_ins_of_part(rule, kind, row, before, env)
    local out = A.stand_ins(rule.carrier, kind, { id = row.id, meta = { repeats = before.repeats } }, env)
    local head, last = U.positive_int(tostring(row.meta.series or ""):match("^%a+ (%d+)$")), before.meta and before.meta.repeats_until
    if not head or head == row.id or not D.parse(last) or not D.parse(before.date) then return out end
    for _, one in ipairs(A.stand_ins(rule.carrier, kind, { id = head, meta = { repeats = before.repeats } }, env)) do
        local its = tostring(one.meta.round or one.meta[rule.field])
        if its >= before.date and its <= last then out[#out + 1] = one end
    end
    return out
end

-- "Sat 9 Jan and Sat 16 Jan", and of a week that is somebody else's "the days Helga was doing it (22 to 29 Jan)". The second
-- value is true for more than one day.
function A.days_of(rows, env)
    local out, many = {}, #rows > 1
    for i, one in ipairs(rows) do
        local span, who = A.span_of(one, env), one.meta.due and FH.hub.person_in(env, one.ownerId)
        out[i] = span and who and "the days " .. who.short .. " was doing it (" .. span .. ")" or span or D.short(one.meta.date or one.meta.due, env.today)
        many = many or span ~= nil
    end
    return FH.shopping.names(out), many
end

-- "22 to 29 Jan", of one that stands in for a week of them; nil for a single round.
function A.span_of(one, env)
    local first, last = one.meta.date or one.meta.due, one.meta.repeats and D.parse(one.meta.repeats_until) and one.meta.repeats_until or nil
    if not last or not D.parse(first) or first >= last then return nil end
    local from, to = D.short(first, env.today):match("^%a+ (.+)$"), D.short(last, env.today):match("^%a+ (.+)$")
    if not from or not to then return nil end
    return (first:sub(1, 7) == last:sub(1, 7) and from:match("^%d+") or from) .. " to " .. to
end

-- The lesson is off on `round`: what is packed for it need not be. nil when there is nothing.
function A.skip_too(event, round, env)
    local too, iso = FH.away.left_over(event, round, env)
    return too and { label = "Skip " .. A.brief(too.name) .. " too", op = { op = "skip", rule = "todo_due", id = too.id, date = iso } } or nil
end

-- The lesson is over from `from` on: what is packed for it is over as well.
function A.stop_too(event, from, env)
    local freq = FH.rules.event_repeats(event.meta)
    local round = freq and D.parse(event.meta.date) and D.next_round(event.meta.date, freq, from > env.today and from or env.today, event.meta.skips) or nil
    local too, iso = nil, nil
    if round then too, iso = FH.away.left_over(event, round, env) end
    if not too then return nil end
    -- One that nobody has packed for yet has no last time.
    local had = too.meta.done_on or tostring(too.meta.due):sub(1, 10) < iso
    return { label = "Stop " .. A.brief(too.name) .. " too", op = had and { op = "stop_series", rule = "todo_due", id = too.id, date = iso } or { op = "delete", carrier = "todo", id = too.id } }
end

-- `one` beside what is offered already.
function A.and_offer(offer, one)
    if not one or not offer then return offer or one end
    local choices = {}
    for _, other in ipairs(offer.choices or { offer }) do
        if other.label == one.label then return offer end
        choices[#choices + 1] = other
    end
    choices[#choices + 1] = one
    return { choices = choices }
end

-- It comes in another rhythm from `round` on: so does what is packed for it. `event` is as it was before.
function A.rhythm_too(event, round, freq, env)
    if not FH.rules.event_repeats(event.meta) or FH.hub.DAILY[freq] or not D.REPEAT_DAYS[freq] then return nil end
    local too, iso = FH.away.left_over(event, round, env)
    if not too or too.meta.repeats == freq then return nil end
    local due = tostring(too.meta.due):sub(1, 10)
    return { label = A.brief(too.name) .. ": " .. FH.hub.repeats_label(freq, iso) .. " too", op = { op = "move", rule = "todo_due", id = too.id, only = due, date = iso ~= due and iso or nil, repeats = freq, span = "every" } }
end

-- It is on another weekday from `round` on, `shift` days later: what is packed for it may go along. Adds that to
-- `offer`. `event` is as it was before. With `once` only this time.
function A.move_too(offer, event, round, shift, env, once)
    local too, iso = nil, nil
    if shift ~= 0 and FH.rules.event_repeats(event.meta) then too, iso = FH.away.left_over(event, round, env) end
    if not too then return offer end
    local date = D.add(iso, shift)
    if date < env.today then date = env.today end
    if date == iso then return offer end
    local one = { label = "Move " .. A.brief(too.name) .. " too", op = { op = "move", rule = "todo_due", id = too.id, only = iso, date = date, span = not once and "every" or nil } }
    if not offer then return one end
    local choices = { one }
    for _, other in ipairs(offer.choices or { offer }) do choices[#choices + 1] = other end
    return { choices = choices }
end

-- The one that was moved along for that one time, as it goes on like this as well (op "from_now_on"), or nil.
function A.moved_along(event, now, env)
    for _, row in ipairs(A.look_up("todo", " AND meta.round_of > 0 AND " .. FH.rules.TODO_OPEN, 100, env, function(row) return U.positive_int(row.meta.round_of) and row.meta.status ~= "done" end)) do
        local apart = D.parse(row.meta.due) and D.diff(row.meta.due, now.meta.date) or -1
        if apart >= 0 and apart <= 3 and FH.away.goes_with(row.name, event.name) then return { label = "Move " .. A.brief(row.name) .. " too", op = { op = "from_now_on", rule = "todo_due", id = row.id } } end
    end
    return nil
end

-- The parts of the series that `id` is the first of, itself in front.
function A.parts_from(rule, kind, id, env)
    local first = A.entry(kind, id, rule.carrier, env.tax)
    local parts = A.later_parts(rule.carrier, kind, first, env.today, env, true)
    table.insert(parts, 1, first)
    return parts
end

-- "Tomorrow it is Lena again.", behind the last round of a chore that somebody else had for her. nil when it is no
-- such chore, or hers is up before that.
function A.whose_again(row, env)
    local id, nxt = U.positive_int(row.meta.round_of), nil
    local fine, parts = pcall(A.parts_from, FH.rules.get("todo_due"), "note", id, env)
    for _, part in ipairs(id and fine and parts or {}) do
        local due = part.meta.status ~= "done" and (part.meta.repeats or "") ~= "" and D.parse(part.meta.due) and part.meta.due or nil
        if due and not (nxt and nxt.meta.due <= due) then nxt = part end
    end
    if not nxt or nxt.meta.due <= env.today then return nil end
    local who, on = FH.hub.person_in(env, nxt.ownerId), D.short(nxt.meta.due, env.today)
    if not who or nxt.ownerId == row.ownerId then return "Next time " .. on .. "." end
    return (nxt.meta.due == D.add(env.today, 1) and "Tomorrow" or "On " .. on) .. " it is " .. (env.me and env.me.id == who.id and "you" or who.short) .. " again."
end

-- "That was the last time", unless it goes on in another way (A.later_parts): then when.
local function last_said(row, said, env)
    if row.meta.round_of then return A.whose_again(row, env) or "" end
    local nxt = nil
    for _, part in ipairs(row.meta.series and A.later_parts("todo", "note", row, row.meta.due, env) or {}) do if part.meta.status ~= "done" then nxt = nxt or part.meta.due end end
    return nxt and "Next time " .. D.short(nxt, env.today) .. "." or said
end

-- The series that were removed today or yesterday, the newest first: { { key, date, text, undo } }. Its message is
-- gone with the next page, and a year of lessons with it; until the next day one line offers it again.
A.REMOVED, A.REMOVED_KEPT = "removed:series", 5
function A.removed(today)
    local out, kept = {}, mah.kv.get(A.REMOVED)
    for _, one in ipairs(type(kept) == "table" and kept or {}) do
        if type(one) == "table" and type(one.undo) == "table" and D.parse(one.date) and D.diff(one.date, today) <= 1 then out[#out + 1] = one end
    end
    return out
end
local function keep_removed(list) if #list > 0 then mah.kv.set(A.REMOVED, list) else mah.kv.delete(A.REMOVED) end end
-- `back` is the op of `undo` that names the entry in the list, so that it can only come back once.
local function remember_removed(id, text, back, undo, env, stopped)
    local list = A.removed(env.today)
    back.removed = U.int(id) .. "-" .. A.version()
    table.insert(list, 1, { key = back.removed, date = env.today, text = text, undo = undo, stopped = stopped })
    while #list > A.REMOVED_KEPT do table.remove(list) end
    keep_removed(list)
end
A.remember_removed = remember_removed
-- What was stopped is offered again in the same way: "Stopped: Football, the last one is on Wed 6 Jan · Let it go on".
function A.remember_stopped(id, text, undo, env)
    local ops = undo and (undo.op == "undo_all" and undo.ops or { undo }) or {}
    local back = ops[1]
    for i = #ops, 1, -1 do if ops[i].op == "restore" then back = ops[i] end end
    if back then remember_removed(id, text, back, undo, env, true) end
end
-- Its end was changed since, so that line offers nothing any more.
function A.not_stopped(id, env)
    local list, left = A.removed(env.today), {}
    for _, one in ipairs(list) do if not (one.stopped and tostring(one.key):match("^(%d+)%-") == U.int(id)) then left[#left + 1] = one end end
    if #left < #list then keep_removed(left) end
end
-- The keys of those that are back, the newest first. The Undo of a letter stands for weeks, and only this tells whether what it
-- removed came back by another way; that list above has forgotten it by then.
A.BROUGHT, A.BROUGHT_KEPT = "removed:back", 300
function A.brought_back()
    local kept = mah.kv.get(A.BROUGHT)
    return type(kept) == "table" and kept or {}
end
local function came_back(key, env)
    if type(key) ~= "string" then return end
    local left, back = {}, { key }
    for _, one in ipairs(A.removed(env.today)) do if one.key ~= key then left[#left + 1] = one end end
    for _, one in ipairs(A.brought_back()) do if #back < A.BROUGHT_KEPT then back[#back + 1] = one end end
    mah.kv.set(A.BROUGHT, back)
    keep_removed(left)
end
A.op("bring_back", function(args, env)
    for _, one in ipairs(A.removed(env.today)) do
        if one.key == args.key and A.OPS[one.undo.op] then
            A.OPS[one.undo.op](one.undo, env)
            return { message = one.stopped and one.text:match("^(.-), the last ") .. ": it goes on." or one.text .. ": back again." }
        end
    end
    A.fail("That is back already, or it was removed too long ago. Reload the page.")
end)

-- Deletes a to-do or an event from its panel. The undo writes it again, so only an
-- entry that holds nothing more than that can be deleted here.
local PLAIN = { todo = true, event = true, gift_idea = true, note = true, recipe = true }
A.op("delete", function(args, env)
    if not PLAIN[args.carrier] then A.fail("That cannot be removed here.") end
    local row, kind, carrier = own_entry(args, env.tax)
    local full = A.must(mah.db["get_" .. kind](row.id))
    -- The memories of an event stay, and are its own again when it comes back.
    local memories = args.carrier == "event" and FH.memories.memories_of(env, row.id) or {}
    for _, key in ipairs({ "resources", "groups", "notes", "own_notes", "own_resources", "own_groups", "blocks" }) do
        if type(full[key]) == "table" and next(full[key]) ~= nil then
            A.fail("Something is attached to it. Open it to delete it.")
        end
    end
    local tags = {}
    for _, tag in ipairs(type(full.tags) == "table" and full.tags or {}) do tags[#tags + 1] = tag.id end
    local files = FH.memories.held(kind, row.id)
    local photos, stay, offer = FH.memories.lib.ids_of(files), FH.memories.left_behind(env, kind, row.id, files)
    if args.carrier == "recipe" then
        local on = FH.week.planned_on(env, row.id)
        if on then stay = " It was planned for " .. on .. ". The dinner stays, without ingredients." .. stay end
        FH.week.untie(env, row.id, row.name)
    end
    A.erase(kind, row.id)
    -- "For good" is all of it, also the parts before and after some round it was changed from.
    local parts = {}
    for _, other in ipairs((args.once or args.part or not carrier) and {} or A.later_parts(args.carrier, kind, row, row.meta.date or row.meta.due, env, true)) do
        parts[#parts + 1] = A.OPS.delete({ carrier = args.carrier, id = other.id, part = true }, env).undo
    end
    -- The same thing on its other weekday.
    local also = ""
    if not offer and not args.once and not args.part and not args.among and carrier then
        local rule = FH.rules.get(kind == "group" and "event_date" or "todo_due")
        offer, also = A.same_elsewhere(rule, row, { name = row.name or "", owner = row.ownerId, repeats = row.meta.repeats, time = row.meta.time, date = row.meta[rule.field] }, { gone_for_good = true }, env)
    end
    local back = { op = "recreate", was = row.id, resource_ids = #photos > 0 and photos or nil, carrier = args.carrier, name = row.name, description = full.description,
        owner_id = row.ownerId, meta = row.meta, tags = #tags > 0 and tags or nil, memories = #memories > 0 and FH.memories.lib.ids_of(memories) or nil }
    table.insert(parts, 1, back)
    -- A round that was changed first and skipped then is one that was called off, like any
    -- other: crossed out on the Week page, with the way back. (`along`: it goes with its series.)
    if args.once and not args.along and D.parse(row.meta.round) then
        local fine, series = pcall(A.entry, kind, row.meta.round_of, carrier, env.tax)
        local round, off = row.meta.round, fine and type(series.meta.called_off) == "string" and series.meta.called_off or ""
        if fine and tostring(series.meta.skips):find(round, 1, true) and not off:find(round, 1, true) then
            parts[#parts + 1] = A.set_meta(kind, series, { called_off = (off ~= "" and off .. ", " or "") .. round })
            if not offer and kind == "group" then offer = A.skip_too(series, round, env) end
        end
    end
    -- The holidays are cancelled: what they had skipped takes place.
    local back_on = kind == "group" and row.meta.skipped and FH.away.settle(env, row, {}) or nil
    for _, op in ipairs(back_on and back_on.ops or {}) do parts[#parts + 1] = op end
    if back_on then FH.away.remember(row.id) end
    local bins = carrier and not args.once and A.end_bin_day(row, env)
    if bins then parts[#parts + 1] = bins end
    -- The club is cancelled: the one time that was moved to Saturday is, too. Their undo needs
    -- the new id of the series.
    local with = ""
    if carrier and not args.once then
        local ahead, past = A.stand_ins(args.carrier, kind, row, env)
        for _, one in ipairs(ahead) do
            back.stand_ins = back.stand_ins or {}
            table.insert(back.stand_ins, A.OPS.delete({ carrier = args.carrier, id = one.id, once = true, along = true }, env).undo)
        end
        back.relink = #past > 0 and past or nil
        with = #ahead > 0 and ", also " .. A.days_of(ahead, env) or ""
    end
    local undo = #parts > 1 and { op = "undo_all", ops = parts } or back
    local freq = kind == "group" and FH.rules.event_repeats(row.meta) or kind == "note" and row.meta.repeats or ""
    if carrier and freq ~= "" and not (args.once or args.part or args.quiet) then
        remember_removed(row.id, A.brief(row.name) .. ", " .. (FH.hub.repeats_label(freq, row.meta.date or row.meta.due, row.meta.school_days) or "again and again"), back, undo, env)
    end
    if #memories > 0 then stay = (#memories == 1 and " Its memory stays" or " Its memories stay") .. " in the album." .. stay end
    return {
        message = (args.once and (A.brief(row.name) .. ": not on " .. D.short(row.meta.date or row.meta.due, env.today)) or ("Removed " .. (row.name or "") .. (args.dated and D.parse(row.meta.ends_on) and ", " .. D.short(row.meta.date, env.today) .. " to " .. D.short(row.meta.ends_on, env.today) or args.dated and ", " .. D.short(row.meta.date, env.today) .. (row.meta.time and " " .. row.meta.time or "") or "") .. ((also or "") ~= "" and " on " .. D.long(row.meta.date or row.meta.due):match("^%a+") or "") .. with)) .. "." .. (also or "") .. (back_on and back_on.said or "") .. stay, offer = offer,
        undo = undo,
    }
end)

-- "Give Oskar his tablet every day at 7:00" went on the calendar and wants a tick; or the other
-- way round. The entry goes on as the other kind, with its day, time, rhythm and people.
A.op("turn_into", function(args, env)
    local event = args.carrier == "event"
    local row = A.entry(event and "group" or "note", args.id, event and "event" or "todo", env.tax)
    local old, to = row.meta, event and "todo" or "event"
    local date = event and old.date or old.due
    if not D.parse(date) or event and D.parse(old.ends_on) or old.round_of or old.bins_of or event and FH.rules.goes_along(old, date) then A.fail("That cannot be changed from here.") end
    date = date:sub(1, 10)
    local freq = event and FH.rules.event_repeats(old) or not event and old.repeats or nil
    if event and freq and date < env.today then date = D.next_round(date, freq, env.today, old.skips, old.repeats_until) or date end
    if not event and freq then
        local _, round = FH.rules.todo_series(old)
        date = round or date
    end
    local meta = { time = old.time, with = old.with, repeats = freq, repeats_until = freq and old.repeats_until, skips = freq and old.skips, called_off = freq and old.called_off }
    meta[event and "due" or "date"] = date
    if event then meta.status = "open" end
    local kind = event and "note" or "group"
    local full, tags = A.must(mah.db["get_" .. (event and "group" or "note")](row.id)), {}
    local text = type(full.description) == "string" and full.description or ""
    if event and old.location then text = "Where: " .. old.location .. (text ~= "" and "\n\n" .. text or "") end
    local made = A["create_" .. kind](env.tax, to, { name = row.name, description = text ~= "" and text or nil, owner_id = row.ownerId, meta = meta })
    for _, tag in ipairs(type(full.tags) == "table" and full.tags or {}) do tags[#tags + 1] = tag.id end
    if #tags > 0 then A.must(mah.db.add_tags(kind, made.id, tags)) end
    local photos = FH.memories.lib.ids_of(FH.memories.held(event and "group" or "note", row.id))
    if #photos > 0 then FH.memories.hold_again(env, kind, made.id, photos) end
    local back = A.OPS.delete({ carrier = event and "event" or "todo", id = row.id, once = true, along = true }, env).undo
    local rule = FH.rules.get(event and "event_date" or "todo_due")
    local offer, stays = A.same_elsewhere(rule, row, { name = row.name or "", owner = row.ownerId, repeats = old.repeats, time = old.time, date = old[rule.field] }, { turned = true }, env)
    return { message = A.brief(row.name) .. (event and ": a to-do now, to be ticked off." or ": on the calendar now, with nothing to tick.") .. (stays or ""), offer = offer,
        undo = { op = "undo_all", ops = { { op = "remove", carrier = to, id = made.id }, back } }, url = FH.core.entity_url(kind, U.int(made.id)) }
end)

A.op("recreate", function(args, env)
    if not PLAIN[args.carrier] or type(args.name) ~= "string" then A.fail("That cannot be undone here.") end
    if FH.util.contains(A.brought_back(), args.removed) then A.fail("That is back already. Reload the page.") end
    local kind, carrier = A.stored_as(args.carrier)
    local row = A["create_" .. kind](env.tax, carrier, {
        name = args.name, description = type(args.description) == "string" and args.description or nil,
        owner_id = U.positive_int(args.owner_id), meta = type(args.meta) == "table" and args.meta or {},
    })
    if type(args.tags) == "table" then A.must(mah.db.add_tags(kind, row.id, args.tags)) end
    if U.positive_int(args.was) and (args.carrier == "todo" or args.carrier == "event") then FH.away.known_as(kind, U.positive_int(args.was), row.id, env) end
    if U.positive_int(args.was) then FH.readings.known_as(kind, U.positive_int(args.was), row.id) end
    if type(args.resource_ids) == "table" and #args.resource_ids > 0 then FH.memories.hold_again(env, kind, row.id, args.resource_ids) end
    for _, one in ipairs(type(args.stand_ins) == "table" and args.stand_ins or {}) do
        if one.carrier ~= args.carrier or type(one.meta) ~= "table" then A.fail("That cannot be undone here.") end
        one.meta.round_of = row.id
        A.OPS.recreate(one, env)
    end
    for _, id in ipairs(type(args.relink) == "table" and args.relink or {}) do
        local ok, one = pcall(A.entry, kind, id, carrier, env.tax)
        if ok then A.set_meta(kind, one, { round_of = row.id }) end
    end
    if kind == "group" and type(args.memories) == "table" then FH.memories.stand_with(env, row.id, args.memories) end
    -- The dinners that meant this recipe mean it again.
    if args.carrier == "recipe" then FH.week.tie(env, row.id, args.name) end
    came_back(args.removed, env)
    return { message = "Back again.", back_as = row.id }
end)

local function put_back(row, args)
    local changes = {}
    -- What was changed again since then is not undone over somebody's head.
    local now = type(args.now) == "table" and args.now or {}
    local function still(k)
        if not same(row.meta[k], now[k]) then A.fail("That was changed again in the meantime, so it was not undone.") end
    end
    for _, k in ipairs(type(args.unset) == "table" and args.unset or {}) do still(k) end
    for k in pairs(type(args.set) == "table" and args.set or {}) do still(k) end
    if type(args.owner_now) == "number" and args.owner_now ~= (row.ownerId or 0) then
        A.fail("That was changed again in the meantime, so it was not undone.")
    end
    if type(args.name) == "string" and args.name_now ~= row.name then
        A.fail("That was changed again in the meantime, so it was not undone.")
    end
    if type(args.description) == "string" and args.description_now ~= (row.description or "") then
        A.fail("That was changed again in the meantime, so it was not undone.")
    end
    for _, k in ipairs(type(args.unset) == "table" and args.unset or {}) do changes[tostring(k)] = A.NONE end
    for k, v in pairs(type(args.set) == "table" and args.set or {}) do changes[k] = v end
    A.set_meta(args.kind, row, changes)
    if type(args.name) == "string" then A.write(args.kind, row, { name = args.name }) end
    if type(args.description) == "string" then A.write(args.kind, row, { description = args.description }) end
    if type(args.owner_id) == "number" then
        A.write(args.kind, row, { owner_id = args.owner_id })
    end
    if type(args.tags) == "table" then
        A.must(mah.db.add_tags(args.kind, row.id, args.tags))
    end
end

-- Whether what an undo would put back is as it left it.
function A.unchanged(row, op)
    local now = type(op.now) == "table" and op.now or {}
    for _, k in ipairs(type(op.unset) == "table" and op.unset or {}) do if not same(row.meta[k], now[k]) then return false end end
    for k in pairs(type(op.set) == "table" and op.set or {}) do if not same(row.meta[k], now[k]) then return false end end
    return not (type(op.owner_now) == "number" and op.owner_now ~= (row.ownerId or 0)) and not (type(op.name) == "string" and op.name_now ~= row.name)
        and not (type(op.description) == "string" and op.description_now ~= (row.description or ""))
end

A.op("restore", function(args, env)
    -- It was stopped, and goes on: one line less under Today.
    if type(args.removed) == "string" then
        local left = {}
        for _, one in ipairs(A.removed(env.today)) do if one.key ~= args.removed then left[#left + 1] = one end end
        keep_removed(left)
    end
    put_back(A.entry(args.kind, args.id, nil, env.tax), args)
    return { message = "Undone." }
end)

-- Takes back a tick, at once or days later from the list of what was done. What the
-- to-do was before stands in the note (`done_undo`); args.at says which tick is meant.
A.op("undone", function(args, env)
    -- As it was written down: Monday's tick may be taken back on Wednesday.
    local row = A.entry("note", args.id, "todo", env.tax, true)
    local ok, before = pcall(mah.json.decode, row.meta.done_undo or "")
    if ok and type(before) == "table" and type(before.undo) == "table" then
        if args.at ~= before.at then A.fail("That was changed again in the meantime, so it was not undone.") end
        before.undo.kind = "note"
        A.keep_cover(row, before.undo, env)
        put_back(row, before.undo)
        -- The round it stood for was not done after all.
        local rest = (row.meta.rounds or ""):match("^[^,]*, (.+)$")
        if row.meta.done_undo then A.set_meta("note", row, { done_undo = A.NONE, rounds = row.meta.rounds and (rest or A.NONE) }) end
    elseif row.meta.status == "done" then
        A.set_meta("note", row, { status = "open", done_on = A.NONE, done_by = A.NONE })
    else
        A.fail("That was changed again in the meantime, so it was not undone.")
    end
    return { message = (row.name or "") .. " is open again." }
end)

-- Several undos that belong together.
A.op("undo_all", function(args, env)
    local stays, drop = {}, {}
    for i, one in ipairs(type(args.ops) == "table" and args.ops or {}) do
        local run = i <= 100 and type(one) == "table" and one.op ~= "undo_all" and A.OPS[one.op]
        if not run then A.fail("That cannot be undone.") end
        local back = run(one, env)
        -- "Paul stays in the hub": that is worth a word, also among others.
        if type(back) == "table" and back.stays then stays[#stays + 1] = back.stays end
        -- The photos that came with one of them.
        for _, id in ipairs(type(back) == "table" and back.drop or {}) do drop[#drop + 1] = id end
    end
    return { message = "Undone." .. table.concat(stays), drop = #drop > 0 and drop or nil }
end)

-- ---------------------------------------------------------------------------
-- Clearing a date where it is shown
-- ---------------------------------------------------------------------------

local function plus_years(iso, n)
    local y, m, d = D.parse(iso)
    return D.fmt(y + n, m, math.min(d, D.days_in_month(y + n, m)))
end

-- What "done" and "renewed" mean for each date rule. A rule missing here has
-- nothing to clear: a trip or a birthday passes on its own.
--   done(row, today)     the changes that settle it, and what to say
--   renew                { label, years, also }: a new date in place of the old
--                        one, `years` later by default; `also` moves with it
--   move                 true offers another date for the same thing
--   book                 what the appointment for it is called; a booked one stops
--                        asking until that day
A.RULES = {
    todo_due = { move = true, done = function(row, today)
        local nxt, changes = A.next_due(row.meta, today)
        if nxt then changes.done_on = today return changes, "Done. Next time " .. D.short(nxt, today) .. "." end
        return { status = "done", done_on = today }, "Done."
    end },
    project_due = { move = true, done = function() return { status = "done" }, "Project done." end },
    visit_follow_up = { move = true, done = function(_, today)
        return { follow_up = A.NONE, followed_up_on = today }, "Follow-up done."
    end, book = "%s" },
    id_expiry = { renew = { label = "Renewed", years = 10 }, book = "Renew %s" },
    vehicle_inspection = { renew = { label = "Done", years = 2 }, book = "Inspection: %s" },
    vehicle_service = { renew = { label = "Done", years = 1 } },
    contract_cancel_by = { renew = { label = "Keep it", years = 1, also = "renews_on" } },
    event_date = { move = true },
}

-- The round of a repeating to-do after the one that is due, and the changes that
-- make it the due one. nil when it does not repeat.
-- (`name`: a month is well off its plan as well, but for the rent.)
function A.well_off(repeats, name)
    if name and FH.capture.has_its_day(name) then return 1e6 end
    if D.REPEAT_MONTHS[repeats] == 1 and name then return 9 end
    return (D.REPEAT_MONTHS[repeats] or 0) > 1 and 13 or (D.REPEAT_DAYS[repeats] or 0) > 9 and 4 or 1e6
end
A.EVERY_N = { other_day = true, third_day = true, four_day = true, five_day = true, six_day = true }
function A.next_due(meta, today)
    if not meta.repeats or meta.repeats == "" then return nil end
    local anchor, round = FH.rules.todo_series(meta)
    if not anchor then return nil end
    local after = today
    for _, iso in ipairs({ meta.due:sub(1, 10), round }) do
        if D.diff(after, iso) > 0 then after = iso end
    end
    -- "Every 3 days" is counted from the day it was done; "every Tuesday" stays a Tuesday.
    if A.EVERY_N[meta.repeats] and D.diff(anchor, after) > 0 then anchor = after end
    -- So is the kettle, which has no day of its own, when it was well off its plan.
    if meta.from_done and D.diff(meta.due:sub(1, 10), today) > A.well_off(meta.repeats, "") then anchor = today end
    local nxt = D.next_round(anchor, meta.repeats, D.add(after, 1), meta.skips, meta.repeats_until)
    if not nxt then return nil end
    -- Done two weeks late, and the next one is close by then: it stays, for the rent does not wait. That it may be
    -- left out, as with the bedding, is offered (`near`).
    -- How close is said by its own rhythm: a skipped week does not make a weekly chore one of every two weeks.
    local near, step = nil, D.next_round(anchor, meta.repeats, D.add(nxt, 1), meta.skips, meta.repeats_until)
    local usual = step and D.next_round(anchor, meta.repeats, D.add(nxt, 1))
    local gap = usual and D.diff(nxt, usual) or 0
    if gap > 9 and gap < 200 and D.diff(round, today) > 0 and D.diff(today, nxt) * 2 < gap then
        near = nxt
    end
    -- The first day of the count is kept only where the due date alone would lose it.
    local _, _, first = D.parse(anchor)
    local _, _, day = D.parse(nxt)
    local keep = (D.REPEAT_MONTHS[meta.repeats] or meta.repeats == "yearly") and first ~= day
    return nxt, { due = nxt, moved = A.NONE, repeat_from = keep and anchor or A.NONE }, near
end

-- Writes the changes that lead to the next round of a repeating to-do, and gives it
-- back to whoever usually does it.
local function next_round(kind, row, changes, env)
    local usually, owner = row.meta.usually, nil
    if type(usually) == "string" and usually ~= "" then
        changes.usually = A.NONE
        owner = usually == "Everyone" and (A.nobody() or 0) or nil
        for _, p in ipairs(env.people) do if p.name == usually then owner = p.id end end
    end
    -- Who takes turns: the next round is the other one's.
    if kind == "note" and changes.due then
        local meta, from, k = row.meta, row.meta.due, 1
        -- What has its days goes by them, however late the tick is, as the plan has said. The rest waits for whoever has it.
        local by_days = not A.EVERY_N[meta.repeats] and not meta.from_done and D.next_repeat(FH.rules.todo_series(meta), meta.repeats, changes.due) == changes.due
        if D.diff(from, env.today) > 0 and not by_days then from = env.today end
        -- Every skipped round on the way was a turn, too.
        local anchor = A.EVERY_N[meta.repeats] and from or FH.rules.todo_series(meta)
        local skips = changes.skips ~= A.NONE and changes.skips or meta.skips
        if D.diff(from, changes.due) > 1 and type(skips) == "string" then
            local kept = #D.occurrences(anchor, meta.repeats, D.add(from, 1), changes.due, skips, meta.repeats_until)
            k = k + FH.rules.turns_between(meta, anchor, from, D.add(changes.due, -1)) - kept
        end
        if by_days and D.diff(from, changes.due) > 0 then k = FH.rules.turns_between(meta, anchor, select(2, FH.rules.todo_series(meta)), changes.due) end
        if FH.rules.by_week(meta) then k = FH.rules.turns_between(meta, anchor, from, changes.due) end
        local turn, with = FH.rules.turn(meta.with, owner or row.ownerId, env.people, k)
        if turn then
            owner = turn
            changes.with = with
        end
    end
    local undo = A.set_meta(kind, row, changes)
    if owner and owner ~= (row.ownerId or 0) then
        undo.owner_id, undo.owner_now = row.ownerId or 0, owner
        A.write(kind, row, { owner_id = owner })
    end
    return undo, changes.with and owner or nil
end
A.next_round = next_round

-- The changes that put a to-do on another day. Of a repeating one only this round
-- moves: the next keeps its usual day.
function A.reschedule(meta, date)
    if not meta.repeats or meta.repeats == "" or not D.parse(meta.due) then return { due = date } end
    local _, round = FH.rules.todo_series(meta)
    return { due = date, moved = round ~= date and (round .. " > " .. date) or A.NONE }
end

local function rule_of(args, what)
    local rule, spec = FH.rules.get(args.rule), A.RULES[args.rule]
    if not rule or not spec or not spec[what] then A.fail("That cannot be done from here.") end
    return rule, spec, FH.carrier[rule.carrier].kind
end

-- "Hoover every Monday and Thursday" is two entries: after Monday's comes Thursday's. The day
-- of the other one if it is due before `nxt`.
local function sooner(row, nxt, env)
    for _, one in ipairs(nxt and A.stand_ins("todo", "note", row, env) or {}) do
        if one.meta.due < nxt and one.meta.due >= env.today then nxt = one.meta.due:sub(1, 10) end
    end
    if row.meta.repeats ~= "weekly" or not nxt or (row.name or ""):find('["\\]') then return nil end
    local whose, gets = FH.rules.whose(row.meta, row.ownerId, env.people), nil
    for _, other in ipairs(A.of_name("todo", row.name, 20, env)) do
        local due = type(other.meta) == "table" and other.meta.due
        if other.id ~= row.id and other.meta.repeats == "weekly" and D.parse(due) and FH.rules.whose(other.meta, other.ownerId, env.people) == whose then
            if due < env.today then due = D.next_round(FH.rules.todo_series(other.meta), "weekly", D.add(env.today, 1), other.meta.skips, other.meta.repeats_until) end
            if due and due < nxt then nxt, gets = due:sub(1, 10), (A.whose_round(other, due:sub(1, 10), env)) end
        end
    end
    return nxt, gets
end

-- Ticks a row off, and returns what to say and the undo.
local function tick(row, rule_id, env)
    local kind = FH.carrier[FH.rules.get(rule_id).carrier].kind
    local changes, message = A.RULES[rule_id].done(row, env.today)
    message = message:gsub("^Done%.", function() return "Done: " .. A.brief(row.name) .. "." end)
    if rule_id ~= "todo_due" then return message, next_round(kind, row, changes, env) end
    if row.meta.repeats and row.meta.repeats_until and changes.status == "done" or row.meta.round_of and changes.status == "done" then message = FH.util.trim(message .. " " .. last_said(row, "That was the last time.", env)) end
    local login = type(env.ctx.principal) == "table" and env.ctx.principal.username or nil
    changes.done_by = env.me and env.me.name or login or row.meta.done_by and A.NONE or nil
    local at = tostring(mah.util.now())
    local rounds = nil
    if changes.due and D.parse(row.meta.due) then
        -- Whose it was, and of what is nobody's in particular, who did it.
        local who = A.person_named(row.ownerId, env) or changes.done_by ~= A.NONE and changes.done_by or nil
        rounds = { FH.rules.round_text(row.meta.due:sub(1, 10), env.today, who) }
        for one in tostring(row.meta.rounds or ""):gmatch("[^,]+") do
            if #rounds < FH.rules.ROUNDS then rounds[#rounds + 1] = FH.util.trim(one) end
        end
        rounds = table.concat(rounds, ", ")
    end
    local undo, whose = next_round(kind, row, changes, env)
    A.set_meta(kind, row, { rounds = rounds, done_undo = FH.json.encode({ at = at, undo = undo }) })
    local next_id = whose
    whose = whose and FH.hub.person_in(env, whose) or nil
    if whose then message = message:gsub("Next time ", function() return "Next: " .. (env.me and env.me.id == whose.id and "you" or whose.short) .. ", " end, 1) end
    return message, { op = "undone", id = row.id, at = at }, next_id
end

-- A round of an earlier day of what comes every day, which was done and not ticked: it is written down, and
-- today's is still to do.
local function done_before(row, on, env)
    local meta, rounds = row.meta, FH.rules.rounds(row.meta)
    for _, one in ipairs(rounds) do if one.due == on then return { message = A.brief(row.name) .. " was ticked off already on " .. D.short(on, env.today) .. "." } end end
    local whose = FH.rules.turn(meta.with, A.person_id_of(meta.usually, env) or row.ownerId, env.people, -(FH.rules.by_week(meta) and FH.rules.turns_between(meta, on, on, meta.due) or FH.rules.rounds_since({ repeats = meta.repeats, date = on }, meta.due)))
    local text, out = FH.rules.round_text(on, on, A.person_named(whose or row.ownerId, env) or env.me and env.me.name or nil), {}
    for one in tostring(meta.rounds or ""):gmatch("[^,]+") do
        one = FH.util.trim(one)
        if text and one < on then
            out[#out + 1] = text
            text = nil
        end
        out[#out + 1] = one
    end
    out[#out + 1] = text
    if #out > FH.rules.ROUNDS then out[#out] = nil end
    local changes = { rounds = table.concat(out, ", ") }
    if not D.parse(meta.done_on) or meta.done_on < on then
        changes.done_on, changes.done_by, changes.done_undo = on, env.me and env.me.name or meta.done_by and A.NONE or nil, meta.done_undo and A.NONE or nil
    end
    return { message = A.brief(row.name) .. ": done on " .. D.short(on, env.today) .. ". " .. (meta.due == env.today and "Today's is still to do." or "Next time " .. D.short(meta.due, env.today) .. "."),
        undo = A.set_meta("note", row, changes) }
end

A.op("done", function(args, env)
    local rule, _, kind = rule_of(args, "done")
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    if rule.id == "todo_due" and (row.lapsed or FH.rules.passes(row.meta, row.name)) and row.meta.status ~= "done" and D.parse(args.due) and D.parse(row.meta.due) and args.due < row.meta.due then
        -- "It was done yesterday" (args.on), or a tap of yesterday that is only sent now.
        local ago, on, late = tonumber(args.days_ago), D.parse(args.on) and args.on < env.today and args.on or nil, row.lapsed
        if not on and ago and ago >= 1 and ago <= 30 then on = D.add(env.today, -math.floor(ago)) end
        -- On Saturday, Friday's is the one that is meant.
        if not on and late and row.meta.due > env.today then on = late.missed end
        if on and FH.rules.was_on(row.meta, on) then return done_before(row, on, env) end
        -- A page that was left open overnight, or the page of the to-do: today's.
        if late and args.due >= late.due then args.due = row.meta.due end
    end
    -- "Not ticked last Mon", with the next one far off: a tap means the one that is nearer.
    local skipped_one = rule.id == "todo_due" and row.lapsed and row.meta.status ~= "done" and args.due == row.meta.due and not args.next and args.due > env.today and row.lapsed.missed or nil
    local ahead = skipped_one and D.diff(env.today, args.due) or 0
    if skipped_one and ahead > 1 and D.diff(skipped_one, env.today) <= ahead and FH.rules.was_on(row.meta, skipped_one) then
        local out = done_before(row, skipped_one, env)
        out.offer = { label = D.short(args.due, env.today) .. " is done too", op = { op = "done", rule = "todo_due", id = row.id, due = args.due, next = "1" } }
        return out
    end
    -- A second tap, or a second person, on the same job or the same occurrence of one: it is
    -- done, which is good news.
    if row.meta.status == "done" or args.due and row.meta.due ~= args.due then
        local by, who = row.meta.done_by, ""
        for _, p in ipairs(env.people) do if p.name == by then who = " by " .. (env.me and env.me.id == p.id and "you" or p.short) end end
        if args.due and tostring(row.meta.skips):find(args.due, 1, true) then return { message = A.brief(row.name) .. " was skipped on " .. D.short(args.due, env.today) .. ". Next time " .. D.short(row.meta.due, env.today) .. "." } end
        return { message = A.brief(row.name) .. " was ticked off already" .. who .. "." }
    end
    -- (As it was: what is written changes the row.)
    local due, repeats, from_done = row.meta.due, row.meta.repeats, row.meta.from_done
    local nxt, _, near = A.next_due(args.rule == "todo_due" and row.meta or {}, env.today)
    local first, gets = sooner(row, nxt, env)
    -- A round before that one which was moved, or which somebody has this once, is an entry of its own, and comes sooner.
    local apart = nil
    if args.rule == "todo_due" and nxt and tostring(row.meta.skips):find("%d") then
        for _, one in ipairs((A.stand_ins("todo", "note", row, env))) do
            local on = D.parse(one.meta.due) and one.meta.due:sub(1, 10)
            if on and on > tostring(due):sub(1, 10) and on >= env.today and on <= (first or nxt) and (not apart or on < apart.on) then apart = { on = on, who = one.ownerId and FH.hub.person_in(env, one.ownerId) } end
        end
    end
    -- It was his turn, and she did it: then he can have her next one. (Not of a round that was swapped or given away.)
    local swap = args.rule == "todo_due" and (row.meta.usually or "") == "" and env.me and nxt and A.swap(FH.rules.get("todo_due"), row, { only = tostring(row.meta.due):sub(1, 10), person_id = env.me.id }, env) or nil
    local had = swap and FH.hub.person_in(env, (A.whose_round(row, tostring(row.meta.due):sub(1, 10), env))) or nil
    local message, undo, next_id = tick(row, args.rule, env)
    -- Counted from the round that is next now: with some that were missed, it is not the one that it was before.
    if had and next_id then swap = A.turn_back(FH.rules.get("todo_due"), { id = row.id, meta = row.meta, ownerId = next_id }, had, env.me.id, D.add(nxt, -1), env) end
    if first and first ~= nxt then message = message:gsub("Next time .-%.$", function() return "Next time " .. D.short(first, env.today) .. "." end)
        -- In turns the other weekday is somebody else's.
        local who = gets and FH.hub.person_in(env, gets)
        if who then message = message:gsub("Next: .-%.$", function() return "Next: " .. (env.me and env.me.id == who.id and "you" or who.short) .. ", " .. D.short(first, env.today) .. "." end) end
    end
    if skipped_one then message = message:gsub("^Done: ", function() return "Done for " .. D.short(args.due, env.today) .. ": " end) end
    if apart then
        local said = (apart.who and "Next: " .. (env.me and env.me.id == apart.who.id and "you" or apart.who.short) .. ", " or "Next time ") .. D.short(apart.on, env.today) .. "."
        message = message:gsub("Next time .-%.$", function() return said end):gsub("Next: .-%.$", function() return said end)
    end
    -- It was late, and the usual day is close.
    local offer = near and { label = "Leave out " .. D.short(near, env.today), op = { op = "skip", rule = "todo_due", id = row.id, date = near } } or nil
    -- The freezer is defrosted three months from now, whatever the plan was; the rent is not.
    -- So is the bedding, when it was a week late; the bins that went out a day later are not.
    local off = D.parse(due) and args.rule == "todo_due" and math.abs(D.diff(due, env.today)) or 0
    local again = off > A.well_off(repeats, row.name) and D.next_round(env.today, repeats, D.add(env.today, 1), row.meta.skips, row.meta.repeats_until)
    if again and again ~= nxt then
        local count = { label = "Count from today (" .. D.short(again, env.today) .. ")", op = { op = "count_from", id = row.id, date = again } }
        offer = offer and { choices = { offer, count } } or count
    elseif again and from_done and due < env.today then
        -- Counted from today, as its rhythm is; the plan had another day.
        message = message:gsub("%.$", "") .. ", counted from today."
        local planned = D.next_round(due, repeats, D.add(env.today, 1), row.meta.skips, row.meta.repeats_until)
        if planned and planned ~= again then offer = { label = "Keep to " .. D.short(planned, env.today), op = { op = "count_from", id = row.id, date = planned, was = due } } end
    end
    if swap and not offer then offer = swap elseif swap then
        if offer.choices then offer.choices[#offer.choices + 1] = swap else offer = { choices = { offer, swap } } end
    end
    return { message = message, undo = undo, offer = offer }
end)

-- The next round is counted from the day it was done.
A.op("count_from", function(args, env)
    local row, date = A.entry("note", args.id, "todo", env.tax), A.need_date(args.date)
    -- `was`: the day it was due, when the plan is to stay.
    local from = A.date(args.was) or env.today
    if row.meta.done_on ~= env.today or D.next_round(from, row.meta.repeats, D.add(env.today, 1)) ~= date then A.fail("That was changed meanwhile. Reload the page.") end
    return { message = A.brief(row.name) .. ": next time " .. D.short(date, env.today) .. ".", undo = A.set_meta("note", row, { due = date, moved = A.NONE, repeat_from = A.NONE }) }
end)

-- The date proposed for a renewal: the old one plus the usual years, and never
-- one that has passed as well.
function A.renewal_date(rule_id, old, today)
    local years = A.RULES[rule_id].renew.years
    local iso = old
    repeat iso = plus_years(iso, years) until D.diff(today, iso) > 0
    return iso
end

A.op("renew", function(args, env)
    local rule, spec, kind = rule_of(args, "renew")
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    local date = A.need_date(args.date)
    if D.diff(env.today, date) < 0 then A.fail("That date has already passed.") end
    local changes = { [rule.field] = date, booked_for = row.meta.booked_for and A.NONE or nil }
    local also = spec.renew.also
    local old, linked = row.meta[rule.field], also and row.meta[also]
    if D.parse(old) and D.parse(linked) then changes[also] = D.add(date, D.diff(old:sub(1, 10), linked:sub(1, 10))) end
    return { message = "Noted. " .. rule.label .. " " .. D.short(date, env.today) .. ".", undo = A.set_meta(kind, row, changes) }
end)

-- The garage has a date for it: an ordinary event on that day, and until then the row
-- in Needs attention is quiet.
A.op("book", function(args, env)
    local rule, spec, kind = rule_of(args, "book")
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    local owner = A.person_named(row.ownerId, env) and row.ownerId or nil
    local goes = A.person(args.person_id, env)
    local read = { title = string.format(spec.book, row.name or ""), person_id = goes and goes.id or owner, date = A.need_date(args.date), time = args.time }
    if D.diff(env.today, read.date) < 0 then A.fail("That date has already passed.") end
    local _, event = CREATE.event(read, args, env)
    return {
        message = "Noted. " .. read.title .. ", " .. when_text(read, env) .. ".",
        undo = { op = "undo_all", ops = { { op = "remove", carrier = "event", id = event.id }, A.set_meta(kind, row, { booked_for = read.date }) } },
        url = FH.core.entity_url("group", U.int(event.id)),
    }
end)

-- The form has a field for the third and one for the fourth who takes turns: both as one.
function A.third(args)
    local fourth = A.text(args.fourth, 100)
    if fourth ~= "" then args.third = (args.third or "") ~= "" and args.third .. ", " .. fourth or fourth end
    args.fourth = nil
end

-- Bin day becomes a chore: a weekly to-do for each day the bins go out, for one person or
-- everybody, and from then on it stands where bin day stood. args.date with args.done
-- ticks that round off at once, with args.skip leaves it out, and args.change is what the
-- menu of the chore says ("move"), as another day after a public holiday. args.stop takes the
-- weekday out of the bin days.
A.op("bins", function(args, env)
    local home = A.entry("group", args.id, "residence", env.tax)
    local set, person, ops = home.meta.trash_days, A.person(args.person_id, env), {}
    if args.stop then
        local gone, left = D.weekday_name(A.need_date(args.date)), {}
        for _, day in ipairs(type(set) == "table" and set or {}) do if day ~= gone then left[#left + 1] = day end end
        if type(set) ~= "table" or #left == #set then A.fail("That is gone already. Reload the page.") end
        return { message = "Bins out: " .. (home.name or "") .. " is no longer on " .. D.long(args.date):match("^%S+") .. ".", undo = A.set_meta("group", home, { trash_days = #left > 0 and left or A.NONE }) }
    end
    local turns = tostring(args.with):find(FH.rules.TURNS, 1, true) == 1
    A.third(args)
    if turns and (args.third or "") ~= "" then args.with = args.with .. ", " .. A.text(args.third, 100) end
    local taken = A.look_up("todo", " AND meta.bins_of = " .. U.int(home.id) .. " AND " .. FH.rules.TODO_OPEN, 1, env, function(row) return tonumber(row.meta.bins_of) == home.id and row.meta.status ~= "done" end)
    if #taken > 0 then
        if not args.done then A.fail("That is a chore already. Reload the page.") end
        -- The page still shows bin day, and somebody was faster.
        local chore = taken[1]
        for _, row in ipairs(taken) do
            local due = type(row.meta) == "table" and D.parse(row.meta.due) and row.meta.due
            if due and D.weekday(due) == D.weekday(args.date or due) then chore = row end
        end
        return A.OPS.done({ rule = "todo_due", id = chore.id, due = args.date }, env)
    end
    local done, begins, rows = nil, nil, {}
    for i = 0, type(set) == "table" and 6 or -1 do
        local due = D.add(env.today, i)
        if FH.util.contains(set, D.weekday_name(due)) then
            local name, meta = "Bins out: " .. (home.name or ""), { status = "open", due = due, repeats = "weekly", bins_of = home.id, with = (turns or args.with == FH.rules.ALL_OF_US) and args.with or nil }
            local holder = person
            if turns and person and FH.util.contains(FH.rules.company(args.with:sub(#FH.rules.TURNS + 1), env.people), person.id) then A.fail(person.short .. " is chosen twice. Choose somebody else.") end
            if turns and person then
                local id, with, said = A.first_on(meta, person, { with = args.with, first_on = args.first_on or due, person_id = args.person_id }, env)
                -- One by one: the VM loses the first value of `local, t.field = call(), local`.
                holder = A.person(id, env)
                meta.with = with
                if not begins and D.weekday(args.first_on or due) == D.weekday(due) then begins = said end
            end
            local note = A.create_note(env.tax, "todo", { name = name, owner_id = holder and holder.id, meta = meta })
            local row = { id = note.id, name = name, meta = meta, ownerId = holder and holder.id }
            rows[#rows + 1] = row
            if args.done and args.date == due then
                done = tick(row, "todo_due", env)
            elseif (args.skip or args.change) and D.weekday(A.need_date(args.date)) == D.weekday(due) then
                local rule = FH.rules.get("todo_due")
                local out = args.skip and A.skip_item(rule, "note", row, args.date, env) or A.moved(rule, "note", row, args.change, env)
                if not out then A.fail("Nothing to change yet: choose another date.") end
                done = out.message
                -- What stands in for that round goes with the chore when this is undone.
                for _, one in ipairs(out.undo.op == "undo_all" and out.undo.ops or {}) do if one.op == "remove" then ops[#ops + 1] = one end end
            end
            ops[#ops + 1] = { op = "remove", carrier = "todo", id = note.id }
        end
    end
    if #ops == 0 then A.fail("That residence has no bin days.") end
    return {
        message = done or begins and "Bins out: " .. begins or
            ("Bins out" .. (person and (" is " .. person.short .. "'s job") or " is a chore") .. " now, every week."),
        undo = { op = "undo_all", ops = ops },
    }, rows
end)

-- Where the answer to "who are you?" is kept, one per account. nil without a login.
function A.me_key(ctx)
    local p = type(ctx) == "table" and ctx.principal
    local id = type(p) == "table" and U.positive_int(p.userId)
    return id and ("me:" .. U.int(id)) or nil
end

-- The person behind this account: whom they said they are, or else the one whose first
-- name is the user name. The second value is false when it was never said nor found.
function A.me(ctx, people)
    local key = A.me_key(ctx)
    if not key then return nil, true end
    local said = mah.kv.get(key)
    if said == "none" then return nil, true end
    local login, hits = tostring(ctx.principal.username or ""):lower(), {}
    for _, p in ipairs(people) do
        if said and U.int(p.id) == tostring(said) then return p, true end
        if U.first_name(p.name):lower() == login then hits[#hits + 1] = p end
    end
    return #hits == 1 and hits[1] or nil, #hits == 1
end

-- Which person this account belongs to, so that the hub starts with what is theirs.
A.op("me", function(args, env)
    local person = A.person(args.person_id, env)
    local key = A.me_key(env.ctx)
    if not key then A.fail("You are not signed in.") end
    mah.kv.set(key, person and U.int(person.id) or "none")
    return { message = person and ("Hello " .. person.short .. ". Your day comes first now.") or "All right, everybody's day in the usual order." }
end)

-- What a chore keeps of the rounds that are entries of their own: which one, and the day it is on. The last few will do.
function A.given(meta, round, on)
    local out = { round .. " > " .. on }
    for one in tostring(meta.given or ""):gmatch("[^,]+") do if #out < 6 then out[#out + 1] = FH.util.trim(one) end end
    return table.concat(out, ", ")
end

-- Leaves out one round of a repeating event, or a later one of a to-do. Returns the
-- op that puts it back.
local function skip_round(kind, row, round, off, on)
    local meta = row.meta
    local freq, first = FH.rules.event_repeats(meta), meta.date
    if kind == "note" then freq, first = meta.repeats, FH.rules.todo_series(meta) end
    if not freq or not first or D.next_round(first, freq, round, meta.skips, meta.repeats_until) ~= round then
        A.fail("That one was moved or skipped already. Reload the page.")
    end
    local skips = type(meta.skips) == "string" and meta.skips ~= "" and (meta.skips .. ", ") or ""
    -- `off`: it does not take place at all, which the Week page says.
    local called = off and (type(meta.called_off) == "string" and meta.called_off ~= "" and (meta.called_off .. ", ") or "") .. round or nil
    return A.set_meta(kind, row, { skips = skips .. round, called_off = called, given = on and kind == "note" and A.given(meta, round, on) or nil })
end

A.skip_round = skip_round

-- A second entry like `row`, with its description and tags. `said` goes above the text.
local function copy_of(kind, row, meta, owner, env, said)
    local event, full = kind == "group", mah.db["get_" .. kind](row.id) or {}
    local text = type(full.description) == "string" and full.description or ""
    if said then text = said .. (text ~= "" and ("\n\n" .. text) or "") end
    local copy = A["create_" .. kind](env.tax, event and "event" or "todo", { name = row.name, description = text ~= "" and text or nil, owner_id = owner, meta = meta })
    local tags = {}
    for _, tag in ipairs(type(full.tags) == "table" and full.tags or {}) do tags[#tags + 1] = tag.id end
    if #tags > 0 then A.must(mah.db.add_tags(kind, copy.id, tags)) end
    return copy
end
A.copy_of = copy_of

-- Takes one day out of an event of several days, whose rest stays where it is, in two
-- parts when the day was in the middle. Returns the undo ops, that of the row itself last, and what
-- comes back on that day (FH.away.settle).
local function cut_day(row, day, env)
    local meta = row.meta
    local first, last = meta.date, meta.ends_on
    if not D.parse(first) or not D.parse(last) or D.diff(first, day) < 0 or D.diff(day, last) < 0 or D.diff(first, last) < 1 then
        A.fail("That day was changed already. Reload the page.")
    end
    local undo, changes = {}
    if day == first then
        changes = { date = D.add(first, 1) }
        if changes.date == last then changes.ends_on = A.NONE end
    else
        local stop = D.add(day, -1)
        changes = { ends_on = stop == first and A.NONE or stop }
        if day ~= last then
            local rest = {}
            for k, v in pairs(meta) do rest[k] = v end
            rest.date = D.add(day, 1)
            rest.ends_on = rest.date ~= last and last or nil
            -- A shift begins every day anew, a journey only once. (`each_day`: and holiday care from 8 to 4.)
            if meta.kind ~= "shift" and not env.each_day then rest.time, rest.time_to = nil, nil end
            rest.skipped = FH.away.of_its_days(meta.skipped, rest)
            undo[1] = { op = "remove", carrier = "event", id = copy_of("group", row, rest, row.ownerId, env).id }
        end
    end
    A.cut_off(row.id, undo[1] and { undo[1].id } or {}, env)
    if not meta.skipped then
        undo[#undo + 1] = A.set_meta("group", row, changes)
        return undo, ""
    end
    local now = { date = changes.date or first, ends_on = changes.ends_on ~= A.NONE and (changes.ends_on or last) or nil }
    local parts = { { id = row.id, meta = now } }
    if day ~= first and day ~= last then parts[2] = { id = row.id, meta = { date = D.add(day, 1), ends_on = last } } end
    local back = FH.away.settle(env, row, parts)
    for _, op in ipairs(back.ops) do undo[#undo + 1] = op end
    changes.skipped = FH.away.of_its_days(back.skipped, now) or A.NONE
    undo[#undo + 1] = A.set_meta("group", row, changes)
    return undo, back.said
end

-- "Not this time", for a repeating event or to-do. `today_too`: it is late, and the round of today
-- goes with what was missed.
function A.skip_item(rule, kind, row, round, env)
    if rule.id == "event_date" and not FH.rules.event_repeats(row.meta) and (D.parse(row.meta.ends_on) or env.cut and env.cut[row.id]) then
        row = A.part_on(row, round, env) or row
        -- The last day that is left of it.
        if row.meta.date == round and not D.parse(row.meta.ends_on) then
            local gone = A.OPS.delete({ carrier = "event", id = row.id, once = true, along = true }, env)
            return { message = A.brief(row.name) .. ": not on " .. D.short(round, env.today) .. ".", undo = gone.undo }
        end
        local ops, back = cut_day(row, round, env)
        return { message = A.brief(row.name) .. ": not on " .. D.short(round, env.today) .. ". The other days stay." .. back, undo = { op = "undo_all", ops = ops } }
    end
    if rule.id == "event_date" or (rule.id == "todo_due" and D.parse(row.meta.due) and D.diff(row.meta.due, round) > 0) then
        local out = { message = A.brief(row.name) .. ": not on " .. D.short(round, env.today) .. ".", undo = skip_round(kind, row, round, true) }
        if rule.id == "event_date" then out.offer = A.skip_too(row, round, env) end
        -- They take turns: whose it was, who may have the one after it.
        local had = rule.id == "todo_due" and tostring(row.meta.with):find(FH.rules.TURNS, 1, true) == 1 and not FH.rules.by_week(row.meta) and FH.hub.person_in(env, (A.whose_round(row, round, env))) or nil
        local nxt = had and D.next_round(FH.rules.todo_series(row.meta), row.meta.repeats, D.add(round, 1), row.meta.skips, row.meta.repeats_until) or nil
        local gets = nxt and FH.hub.person_in(env, (A.whose_round(row, nxt, env))) or nil
        if had then out.message = A.brief(row.name) .. ": not on " .. D.short(round, env.today) .. ", " .. had.short .. "'s turn." .. (gets and gets.id ~= had.id and " Next: " .. gets.short .. ", " .. D.short(nxt, env.today) .. "." or "") end
        if gets and gets.id ~= had.id then out.offer = { label = had.short .. " does " .. D.short(nxt, env.today), op = { op = "move", rule = "todo_due", id = row.id, person_id = tostring(had.id), only = nxt, span = "once" } } end
        return out
    end
    local nxt, changes
    if rule.id == "todo_due" and row.meta.due == round then
        -- What was missed is left out, and today's is still to do.
        local late = D.diff(round, env.today) > 0 and not A.EVERY_N[row.meta.repeats]
        nxt, changes = A.next_due(row.meta, late and D.add(env.today, -1) or env.today)
        if nxt then
            local function with(list) return (type(list) == "string" and list ~= "" and (list .. ", ") or "") .. round end
            changes.skips, changes.called_off = with(row.meta.skips), with(row.meta.called_off)
        end
        if not nxt and row.meta.repeats_until then
            return { message = FH.util.trim(A.brief(row.name) .. ": skipped. " .. last_said(row, "That was the last one.", env)), undo = A.set_meta(kind, row, { status = "done" }) }
        end
    end
    if not nxt then A.fail("That one was moved or skipped already. Reload the page.") end
    local mine, with = FH.hub.person_in(env, row.ownerId), row.meta.with
    local undo = next_round(kind, row, changes, env)
    -- They take turns: whose the next one is, and that it may as well be who was spared this one.
    local turns = tostring(with):find(FH.rules.TURNS, 1, true) == 1 and mine and not row.meta.usually
    local whose = turns and (undo.owner_now and FH.hub.person_in(env, undo.owner_now) or mine) or nil
    local pass = whose and whose.id ~= mine.id and { label = mine.short .. " does that one", op = { op = "move", rule = rule.id, id = row.id, span = "every", first_on = nxt, person_id = tostring(mine.id), with = with } } or nil
    -- What she leaves out once it was missed may be let go by itself, from now on.
    local often = D.REPEAT_DAYS[row.meta.repeats] or 0
    local lets = not pass and kind == "note" and D.diff(round, env.today) > 0 and often > 6 and often < 28 and not row.meta.from_done and row.meta.let_go == nil and not FH.rules.passes(row.meta, row.name)
    lets = lets and { label = "Always let it go when missed", op = { op = "move", rule = "todo_due", id = row.id, span = "every", let_go = "1" } } or nil
    return { message = nxt == env.today and A.brief(row.name) .. ": what was missed is skipped. Today's is still to do." or A.brief(row.name) .. ": skipped. Next time " .. D.short(nxt, env.today) .. (pass and (", " .. whose.short .. "'s turn") or whose and (", " .. whose.short .. "'s turn again") or "") .. ".", undo = undo,
        offer = pass or lets }
end
-- The rule "bin_day 2026-12-23" is that day of bins which are no chore yet.
function A.bin_round(args) return tostring(args.rule):match("^bin_day (%d%d%d%d%-%d%d%-%d%d)$") end

A.op("skip", function(args, env)
    if A.bin_round(args) then return A.OPS.bins({ id = args.id, date = A.bin_round(args), skip = true }, env) end
    local rule, _, kind = rule_of(args, "move")
    local id, date = U.positive_int(args.id), A.need_date(args.date)
    -- (Of a block of days that this save has cut, what is left under its own id may be gone by now, and another part has the day.)
    local part = rule.id == "event_date" and env.cut and env.cut[id] and A.part_on({ id = id, meta = {} }, date, env) or nil
    return A.skip_item(rule, kind, part or A.entry(kind, args.id, rule.carrier, env.tax), date, env)
end)

-- One day of what comes every day: skipped, or given to somebody (args.to).
A.op("one_day", function(args, env)
    local date, rule, _, kind = A.need_date(args.date), rule_of(args, "move")
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    if args.to == "skip" then return A.skip_item(rule, kind, row, date, env) end
    -- Who takes Theo that day.
    if kind == "group" then return A.OPS.move({ rule = rule.id, id = row.id, only = date, span = "once", with = A.person(args.to, env).short }, env) end
    return A.OPS.move({ rule = rule.id, id = row.id, only = date, span = "once", person_id = args.to }, env)
end)

-- The time and the company a form sends, or what the entry has already.
local function time_and_company(args, meta)
    local time, with, stop = meta.time, meta.with, meta.time_to
    -- An event that moves to another hour keeps its length. (A form sends its end along, whoever has changed it or not. With
    -- `end_said` it was said: "from 16:30 to 18:00".)
    if args.time ~= nil and args.time ~= "" and args.time ~= time and stop and (args.time_to == nil or args.time_to == stop and not args.end_said) then
        stop = FH.hub.shifted(stop, time, clock(args.time))
    elseif args.time_to ~= nil then
        stop = clock(args.time_to)
    end
    if args.time ~= nil then
        time = clock(args.time)
    end
    if args.with ~= nil then
        with = A.text(args.with, 100)
        if with == "" then with = nil end
    end
    return time, with, time and stop or nil
end

A.time_and_company = time_and_company

-- Whose a later round of a to-do is, and who has the others then: whoever has one of them this
-- once has only that one, and with turns it goes round.
local function whose_round(row, round, env)
    local meta, holder = row.meta, row.ownerId
    if (meta.usually or "") ~= "" then holder = A.person_id_of(meta.usually, env) end
    local first = FH.rules.todo_series(meta)
    local turn, with = FH.rules.turn(meta.with, holder, env.people, first and FH.rules.turns_between(meta, first, meta.due, round) or 0)
    return turn or holder, with
end
A.whose_round = whose_round

-- `had` had this turn, and `taker` does it: then he can have the next one of hers after `round`. nil when it was hers, or she has none.
function A.turn_back(rule, row, had, taker, round, env)
    local next_one = round
    for _ = 1, had and had.id ~= taker and 9 or 0 do
        next_one = D.next_round(FH.rules.todo_series(row.meta), row.meta.repeats, D.add(next_one, 1), row.meta.skips, row.meta.repeats_until)
        if not next_one then return nil end
        if next_one >= env.today and whose_round(row, next_one, env) == taker then
            return { label = had.short .. " takes " .. D.short(next_one, env.today) .. " instead", op = { op = "move", rule = rule.id, id = row.id, person_id = tostring(had.id), only = next_one, swapped = true } }
        end
    end
    return nil
end

-- The same of who goes along: "Mira takes Theo this time" in turns with Jonas, who takes him another time instead.
function A.turn_back_along(row, taker, round, env)
    local meta = row.meta
    local function goes(iso) return FH.rules.company(FH.rules.goes_along(meta, iso) or "", env.people) end
    local had = goes(round)
    if #had ~= 1 or had[1] == taker then return nil end
    local by, next_one = FH.hub.person_in(env, had[1]), round
    for _ = 1, by and 9 or 0 do
        next_one = D.next_round(meta.date, meta.repeats, D.add(next_one, 1), meta.skips, meta.repeats_until)
        if not next_one then return nil end
        local who = goes(next_one)
        if next_one >= env.today and #who == 1 and who[1] == taker then
            return { label = by.short .. " takes " .. D.short(next_one, env.today) .. " instead", taker = taker, op = { op = "move", rule = "event_date", id = row.id, with = by.short, only = next_one, span = "once", swapped = true } }
        end
    end
    return nil
end

function A.has_next(swap, taker, row, round, env)
    local p = FH.hub.person_in(env, U.positive_int(swap.taker or taker))
    if not p or D.next_round(round, row.meta.repeats, D.add(round, 1), row.meta.skips) ~= swap.op.only then return "" end
    return " " .. p.short .. " has " .. D.short(swap.op.only, env.today) .. " as well."
end

-- One round on another day, at another time or for somebody else: that round is left
-- out, and an entry of its own takes its place. The same for one day (args.day) of an
-- event that takes several.
local function move_round(kind, row, args, env)
    local event, field = kind == "group", kind == "group" and "date" or "due"
    local night = args.day and A.need_date(args.day)
    local round = night or A.need_date(args.only)
    local date = A.date(args.date) or round
    local mine, person = row.ownerId, nil
    if not event then mine = whose_round(row, round, env) end
    local owner = mine
    if args.person_id ~= nil then
        person = A.person(args.person_id, env)
        owner = person and person.id or nil
    end
    local meta = {}
    for k, v in pairs(row.meta) do meta[k] = v end
    local last = meta.ends_on
    meta[field] = date
    for _, k in ipairs({ "repeats", "yearly", "called_off", "skips", "repeats_until", "repeat_from", "from_done", "moved", "usually", "done_on", "rounds", "bins_of", "given", "series", "skipped", "turns_by" }) do meta[k] = nil end
    meta.time, meta.with, meta.time_to = time_and_company(args, meta)
    -- Whoever takes this one round takes no turns in it.
    local turns = tostring(meta.with):find(FH.rules.TURNS, 1, true) == 1
    if turns then meta.with = event and FH.rules.goes_along(row.meta, round) or nil end
    local usual_with = event and FH.rules.goes_along(row.meta, round) or row.meta.with
    if night then
        meta.ends_on = nil
    elseif event then
        if D.parse(last) and D.parse(row.meta.date) then meta.ends_on = D.add(date, D.diff(row.meta.date, last)) end
    end
    -- (Another place or name for this one, and what else is said of it: src/51-your-weeks.lua.)
    local there = env.once_there
    if there and there.place and event then meta.location = there.place ~= "" and there.place or nil end
    if not there and date == round and owner == mine and meta.time == row.meta.time and (turns or meta.with == usual_with) and meta.time_to == row.meta.time_to then
        return nil
    end
    local often = FH.hub.repeats_label(event and FH.rules.event_repeats(row.meta) or row.meta.repeats, nil, row.meta.school_days)
    if often then
        meta.round_of, meta.round = row.id, round
        meta.usual = D.short(round):match("^%a+") .. (row.meta.time and (" " .. row.meta.time) or "")
    end
    -- When the next one of them has come, nobody asks for this one any more.
    if often and not event then
        local anchor = FH.rules.todo_series(row.meta)
        local nxt = anchor and D.next_round(anchor, row.meta.repeats, D.add(date > round and date or round, 1), nil, row.meta.repeats_until)
        meta.over_after = nxt and D.add(nxt, -1) or nil
    end
    local undo, back
    if night then undo, back = cut_day(row, night, env)
    elseif not event and row.meta.due == round then
        -- The one that is due now: the entry goes on with the next.
        local nxt, changes = A.next_due(row.meta, env.today)
        if not nxt then A.fail("That one was moved or skipped already. Reload the page.") end
        changes.skips = (type(row.meta.skips) == "string" and row.meta.skips ~= "" and (row.meta.skips .. ", ") or "") .. round
        undo = { (next_round(kind, row, changes, env)) }
    else undo = { skip_round(kind, row, round, nil, date) } end
    -- On its own page nothing else would say that there are more of these.
    local front = often and ("Only this time, in place of " .. D.short(round, env.today) .. ". It comes " .. often .. ".") or nil
    if there and there.said then front = (front and front .. " " or "") .. there.said end
    if there and there.text then front = (front and front .. "\n\n" or "") .. there.text end
    local copy = copy_of(kind, row, meta, owner, env, front)
    table.insert(undo, 1, { op = "remove", carrier = event and "event" or "todo", id = copy.id })
    if there and there.name and there.name ~= row.name then A.write(kind, copy, { name = there.name }) end
    -- What is packed for it goes along, and the other Friday is one tap away.
    local offer = event and often and A.move_too(nil, row, round, D.diff(round, date), env, true) or nil
    local other = args.or_on and { label = D.short(A.need_date(args.or_on), env.today) .. " instead", op = { op = "move", rule = event and "event_date" or "todo_due", id = copy.id, date = args.or_on } }
    if other then offer = offer and { choices = { other, offer } } or other end
    return {
        message = A.brief(row.name) .. (night and ": this day on " or ": this time on ") .. D.short(date, env.today) .. (meta.time and (" " .. meta.time) or "")
            .. (meta.time and meta.time_to and meta.time_to <= meta.time and meta.time_to ~= row.meta.time_to and (", " .. FH.hub.until_text(meta.time, meta.time_to)) or "")
            .. (person and owner ~= mine and (", " .. person.short) or "") .. (args.with ~= nil and (meta.with or "") ~= (row.meta.with or "") and (", " .. (meta.with and FH.hub.with_text(meta.with) or "with nobody else")) or "")
            .. (often and date ~= round and ", instead of " .. D.short(round, env.today) or "") .. "." .. (back or ""),
        offer = offer,
        undo = { op = "undo_all", ops = undo },
        url = FH.core.entity_url(kind, U.int(copy.id)),
    }
end

-- The tick of today's round is taken back after somebody took over the next one: that stays
-- hers, as an entry of its own, and today's is whose it was.
function A.keep_cover(row, undo, env)
    local usually, due = row.meta.usually, row.meta.due
    if not usually or not D.parse(due) or (undo.set or {}).usually ~= nil or undo.owner_id then return end
    for _, k in ipairs(undo.unset or {}) do if k == "usually" then return end end
    local owner = nil
    for _, p in ipairs(env.people) do if p.name == usually then owner = p.id end end
    if not owner and usually ~= "Everyone" then return end
    local meta = {}
    for k, v in pairs(row.meta) do meta[k] = v end
    for _, k in ipairs({ "repeats", "called_off", "skips", "repeats_until", "repeat_from", "from_done", "moved", "usually", "done_on", "done_by", "done_undo", "rounds", "bins_of", "given", "series" }) do meta[k] = nil end
    copy_of("note", row, meta, row.ownerId, env)
    A.set_meta("note", row, { usually = A.NONE, skips = (row.meta.skips and (row.meta.skips .. ", ") or "") .. due })
    A.write("note", row, { owner_id = owner or A.nobody() or 0 })
end

-- The days of `skips` after `from`.
local function skips_after(skips, from)
    local out = {}
    for iso in (type(skips) == "string" and skips or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do
        if D.parse(iso) and D.diff(from, iso) > 0 then out[#out + 1] = iso end
    end
    return #out > 0 and table.concat(out, ", ") or nil
end

-- An event or a to-do that changes from one round on: what took place before is history, and
-- what comes sooner stays. The entry itself goes on from that round, with all that hangs on
-- it; a copy keeps the earlier rounds. nil when there are none, or nothing would change.
-- What is to be done again and again.
function A.chores(env)
    return A.look_up("todo", ' AND meta.repeats != "" AND ' .. FH.rules.TODO_OPEN .. " ORDER BY name ASC", 100, env, function(row) return (row.meta.repeats or "") ~= "" and row.meta.status ~= "done" end)
end

-- What comes every week.
function A.weekly(carrier, env)
    return A.look_up(carrier, ' AND meta.repeats = "weekly" ORDER BY name ASC', 100, env, function(row) return row.meta.repeats == "weekly" end)
end

-- What takes place on Tuesdays takes place on Thursdays as well: an entry of its own.
local function also_on(rule, kind, row, weekday, seen, env)
    local day, meta, first = tonumber(weekday), {}, row.meta[rule.field]
    if row.meta.repeats ~= "weekly" or not D.parse(first) or not day or day < 0 or day > 6 or day % 1 ~= 0 then A.fail("Only what comes every week can come on another day as well.") end
    for k, v in pairs(row.meta) do meta[k] = v end
    for _, k in ipairs({ "skips", "called_off", "repeat_from", "from_done", "moved", "usually", "done_on", "done_by", "done_undo", "rounds", "ends_on", "bins_of", "given", "series" }) do meta[k] = nil end
    -- Not before the week she looks at.
    local from = D.diff(first, env.today) > 0 and env.today or first
    seen = A.date(seen)
    if seen and D.diff(from, D.week_start(seen)) > 0 then from = D.week_start(seen) end
    local date = D.add(from, (day - D.weekday(from)) % 7)
    meta[rule.field] = date
    local weekly = A.weekly(rule.carrier, env)
    -- The entry itself may have left that weekday in the same form.
    if D.weekday(row.now) == day then A.fail("It is on " .. D.long(date):match("^%S+") .. " already.") end
    for _, other in ipairs(weekly) do
        local at = other.meta and other.meta[rule.field]
        if other.id ~= row.id and other.name == row.name and D.parse(at) and D.weekday(at) == day and FH.rules.whose(other.meta, other.ownerId, env.people) == FH.rules.whose(row.meta, row.ownerId, env.people) and (other.meta.status or "") ~= "done"
            and not (D.parse(other.meta.repeats_until) and D.diff(date, other.meta.repeats_until) < 0) then
            A.fail("It is on " .. D.long(date):match("^%S+") .. " already.")
        end
    end
    return copy_of(kind, row, meta, row.ownerId, env), date
end


function A.person_id_of(name, env)
    for _, p in ipairs(env.people) do if p.name == name then return p.id end end
    return nil
end

local function split_series(kind, row, args, env)
    local event = kind == "group"
    local field = event and "date" or "due"
    local meta, round = row.meta, A.need_date(args.only)
    local freq, first = FH.rules.event_repeats(meta), meta.date
    if not event then freq, first = meta.repeats, FH.rules.todo_series(meta) end
    if not freq or freq == "" or not D.parse(first) or D.diff(first, round) < 1 or not event and D.diff(meta.due, round) < 1 then return nil end
    if D.next_round(first, freq, round, meta.skips, meta.repeats_until) ~= round then A.fail("That one was moved or skipped already. Reload the page.") end
    local target = A.date(args.date) or round
    local time, with, stop = time_and_company(args, meta)
    local person = args.person_id ~= nil and A.person(args.person_id, env)
    -- Who goes along by then, and the others after that.
    local on, holder = event and select(2, FH.rules.goes_along(meta, round)) or nil, row.ownerId
    if not event then holder, on = whose_round(row, round, env) end
    -- (args.split: of a letter, where the place alone may be another one from that round on.)
    if not args.split and target == round and time == meta.time and with == (args.with ~= nil and on or meta.with) and stop == meta.time_to
        and (args.person_id == nil or (person and person.id) == holder) and (args.repeats == nil or args.repeats == freq)
        and (args.turns_by == nil or (args.turns_by == "week") == FH.rules.by_week(meta)) then
        return nil
    end
    local last = D.add(D.diff(target, round) > 0 and target or round, -1)
    local changes, owner = { [field] = round, skips = skips_after(meta.skips, round) or A.NONE }, nil
    if event and on then changes.with = on end
    if not event then
        changes.moved, changes.repeat_from, changes.usually = A.NONE, A.NONE, A.NONE
        -- Whose it is by then: whoever is covered this once, or has the turn.
        holder = A.person_id_of(meta.usually, env) or row.ownerId
        local turn, turned = FH.rules.turn(meta.with, holder, env.people, event and 0 or FH.rules.turns_between(meta, first, meta.due, round))
        owner = A.person_id_of(meta.usually, env)
        if meta.usually == "Everyone" then owner = A.nobody() or 0 end
        if turn then changes.with, owner = turned, turn end
    end
    if D.parse(meta.ends_on) then changes.ends_on = D.add(round, D.diff(first, meta.ends_on)) end
    local before = D.next_round(first, freq, event and first or meta.due, meta.skips, last)
    -- Of those before it only skipped ones may be left: these stay crossed out, with the way back.
    for iso in tostring(event and not before and meta.called_off or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do
        if iso >= first and iso <= last then before = iso end
    end
    if event and not before then return { undo = A.set_meta(kind, row, changes) } end
    -- What is changed from an earlier part on goes for this one as well (A.later_parts).
    local old = {}
    for k, v in pairs(meta) do old[k] = v end
    old.repeats_until, old.series = last, meta.series or kind .. " " .. U.int(row.id)
    changes.series = old.series
    -- The rounds that were done stay with the entry that goes on.
    -- When it was done last holds for these rounds too; what was ticked today stands in the list of today once.
    local ticked = D.parse(old.done_on) and old.done_on:sub(1, 10) < env.today
    for _, k in ipairs(event and {} or ticked and { "rounds", "done_undo" } or { "rounds", "done_on", "done_by", "done_undo" }) do old[k] = nil end
    local copy = copy_of(kind, row, old, row.ownerId, env, "Until " .. D.short(last, env.today) .. ". From then on: ["
        .. FH.read.parts.disarm(((row.name or ""):gsub("\\", ""))) .. "](" .. FH.core.entity_url(kind, U.int(row.id)) .. ").")
    local undo = A.set_meta(kind, row, changes)
    if owner and owner ~= (row.ownerId or 0) then
        undo.owner_id, undo.owner_now = row.ownerId or 0, owner
        A.write(kind, row, { owner_id = owner })
        row.ownerId = owner ~= 0 and owner or nil
    end
    return { undo = undo, copy = { op = "remove", carrier = event and "event" or "todo", id = copy.id, part_of = row.id }, from = target }
end

A.split_series = split_series

-- Another date, time, person or company. Of something that repeats only the round
-- `only` names changes, unless args.span is "every".
local function move(rule, kind, row, args, env)
    local event, every = rule.carrier == "event", args.span == "every"
    if args.date == "" and (event or rule.carrier == "todo" and row.meta.repeats and row.meta.repeats ~= "") then
        A.fail(event and "An event needs a day." or "A to-do that repeats needs a day.")
    end
    -- The due round of a to-do is the entry itself; a later one becomes one of its own.
    local later = args.only and (event or (D.parse(row.meta.due) and D.diff(row.meta.due, A.need_date(args.only)) > 0))
    -- "First day" and "Last day" of who is away: these two, and not the one she looks at.
    local stays = nil
    if event and args.begins then
        if every then
            args.day = nil
            stays = D.parse(args.date) and D.parse(row.meta.ends_on) and args.date <= row.meta.ends_on and (args.ends_on or row.meta.ends_on) or nil
        elseif (args.date or args.begins) ~= args.begins then A.fail("The first day is about all of them. Save it with the button for all days.") end
    end
    -- So does one day of several.
    local night = event and args.day and not args.only and D.parse(row.meta.ends_on) and A.need_date(args.day) or nil
    -- (args.exact: said with the new day and not only left in its field, also where it is the same as before.)
    local ends_on = event and args.ends_on ~= nil and (args.exact or args.ends_on ~= (row.meta.ends_on or "")) and (A.date(args.ends_on) or "") or stays
    if night and ends_on and not every then A.fail("The last day is about all of them. Save it with the button for all days.") end
    -- The rent of January that goes to the 3rd of February does not take that of February along.
    local target = not event and not every and not later and args.date and args.date ~= "" and row.meta.repeats and row.meta.repeats ~= "" and D.parse(row.meta.due) and A.date(args.date)
    if target and row.meta.due >= env.today and not FH.hub.DAILY[row.meta.repeats] and not A.EVERY_N[row.meta.repeats] and not row.meta.bins_of then
        local nxt = D.next_round(FH.rules.todo_series(row.meta), row.meta.repeats, D.add(row.meta.due, 1), row.meta.skips, row.meta.repeats_until)
        if nxt and nxt <= target then
            args.only = row.meta.due
            return move_round(kind, row, args, env)
        end
    end
    -- Another hour is one of this round as well, and the next one is at its own.
    local again = not event and not every and not later and args.only and (row.meta.repeats or "") ~= "" and D.parse(row.meta.due) and args.date ~= ""
    local at_time, _, till = time_and_company({ time = args.time, time_to = args.time_to, end_said = args.end_said }, row.meta)
    if again and (env.once_there or at_time ~= row.meta.time or till ~= row.meta.time_to) and D.next_round(FH.rules.todo_series(row.meta), row.meta.repeats, D.add(row.meta.due, 1), row.meta.skips, row.meta.repeats_until) then
        args.only = row.meta.due:sub(1, 10)
        local once = move_round(kind, row, args, env)
        if once then return once end
    end
    if (later or night) and not every then return move_round(kind, row, args, env) end
    local parts, changes = {}, {}
    local meta, date = row.meta, A.date(args.date)
    local series = every and (event and FH.rules.event_repeats(meta) or not event and (meta.repeats or "") ~= "")
    local from = later and args.only or night or meta[rule.field]
    if date and date ~= from then
        -- One that comes every day and goes to Saturday is not due on Thursday and Friday either.
        local none = not event and not every and FH.hub.DAILY[meta.repeats] and D.diff(from, date) > 1
        parts[#parts + 1] = "moved to " .. D.short(date, env.today) .. (none and ", and not on the days before it" or "")
        if later or night then
            -- The whole series shifts by as many days as this round.
            date = D.add(meta[rule.field], D.diff(from, date))
        end
        if rule.id == "todo_due" and not every then changes = A.reschedule(meta, date) else changes[rule.field] = date end
        if rule.id == "todo_due" and every then changes.moved, changes.repeat_from, changes.from_done = A.NONE, A.NONE, meta.from_done and date ~= meta.due and A.NONE or nil end
        -- An event of several days keeps its length.
        local last = event and meta.ends_on
        if D.parse(last) and D.parse(meta.date) then
            changes.ends_on = D.add(date, D.diff(meta.date, last))
            if not ends_on and changes.ends_on > date and not later then parts[#parts] = "moved to " .. D.short(date, env.today) .. " until " .. D.short(changes.ends_on, env.today) end
        end
    end
    if ends_on then
        local first = changes.date or meta.date
        if ends_on ~= "" and D.diff(first, ends_on) < 0 then A.fail("The last day is before the first.") end
        changes.ends_on = ends_on ~= "" and ends_on ~= first and ends_on or A.NONE
        parts[#parts + 1] = changes.ends_on == A.NONE and "one day only" or "until " .. D.short(ends_on, env.today)
    end
    if args.date == "" and rule.id == "todo_due" and D.parse(meta.due) then
        changes.due, parts[1] = A.NONE, "no date any more"
        if meta.time then changes.time = A.NONE end
        args.time = nil
    end
    if event or rule.carrier == "todo" then
        local time, with, stop = time_and_company(args, meta)
        if time ~= meta.time then
            changes.time, parts[#parts + 1] = time or A.NONE, time and ("now at " .. time) or event and "all day" or "at any time"
        end
        if stop ~= meta.time_to then
            changes.time_to, parts[#parts + 1] = stop or A.NONE, stop and FH.hub.until_text(time, stop) or nil
            if time == meta.time and not stop then parts[#parts + 1] = "without an end" end
        end
        -- "Changes every week" goes with the turns, and ends with them.
        local by, turns = meta.turns_by, tostring(with):find(FH.rules.TURNS, 1, true) == 1
        if args.turns_by ~= nil then by = args.turns_by == "week" and "week" or nil end
        if not turns then by = nil end
        if by ~= meta.turns_by and (by or meta.turns_by == "week") then
            changes.turns_by = by or A.NONE
            if turns then parts[#parts + 1] = by and "a week each" or "changing every time" end
        end
        -- Whoever has a day of their own shares it with the others, until it is said anew who does it.
        if args.shares ~= nil then
            if args.shares ~= (meta.shares or "") then changes.shares = args.shares ~= "" and args.shares or A.NONE end
        elseif with ~= meta.with and meta.shares then changes.shares = A.NONE end
        if with ~= meta.with then
            changes.with = with or A.NONE
            if with or meta.with ~= FH.rules.ALL_OF_US then
                parts[#parts + 1] = with and ((with == FH.rules.ALL_OF_US and "for " or "") .. FH.hub.with_text(with)) or "with nobody else"
            end
        end
    end
    local owner = nil
    if args.person_id ~= nil then
        local person = A.person(args.person_id, env)
        if (person and person.id) ~= row.ownerId then
            owner = person and person.id or A.nobody() or 0
            local was = person and every and args.with == nil and tostring(meta.with):find(FH.rules.TURNS, 1, true) == 1 and FH.hub.person_in(env, row.ownerId)
            parts[#parts + 1] = was and (person.short .. " takes " .. was.short .. "'s place, " .. FH.hub.with_text(meta.with)) or person and ("given to " .. person.short) or "nobody's yet"
            -- Covering one round: the next one goes back.
            if rule.id == "todo_due" and meta.repeats and meta.repeats ~= "" then
                local before, usual = A.person_named(row.ownerId, env), meta.usually
                if every or usual == (person and person.name or "Everyone") then
                    changes.usually = usual and A.NONE or nil
                elseif not usual and before then
                    changes.usually = before
                end
                if changes.usually and changes.usually ~= A.NONE then parts[#parts] = parts[#parts] .. " this time" end
            end
        end
    end
    -- (That a weekday is somebody else's from now on is written on the others, too, and said by whoever asked for it.)
    if #parts == 0 and not (changes.shares and changes.shares ~= A.NONE) then return nil end
    if changes.time and changes.time ~= A.NONE and rule.carrier == "todo" and not D.parse(meta.due) and not changes.due then changes.due = env.today end
    -- Holidays that take place on other days, or end sooner.
    local back = nil
    if event and meta.skipped and (changes.date or changes.ends_on) then
        local last = changes.ends_on or meta.ends_on
        back = FH.away.settle(env, row, { { id = row.id, meta = { date = changes.date or meta.date, ends_on = last ~= A.NONE and last or nil } } })
        changes.skipped = back.skipped
    end
    local undo = (next(changes) or row.lapsed) and A.set_meta(kind, row, changes) or { op = "restore", kind = kind, id = row.id, set = {}, unset = {}, now = {} }
    if owner then
        undo.owner_id, undo.owner_now = row.ownerId or 0, owner
        A.write(kind, row, { owner_id = owner })
        row.ownerId = owner ~= 0 and owner or nil
    end
    if back and #back.ops > 0 then
        back.ops[#back.ops + 1] = undo
        undo = { op = "undo_all", ops = back.ops }
    end
    return { message = A.brief(row.name) .. ": " .. table.concat(parts, ", ") .. (night and ", all days" or series and (args.starts and ", from " .. D.short(args.starts, env.today) .. " on" or ", from now on") or "") .. "." .. (back and back.said or ""), undo = undo }
end

A.move_item = move

-- The name of an event or a to-do, how often it comes and until when. These belong to the
-- whole entry, whichever round (args.only) the form was opened on. nil without a change.
local function about(rule, kind, row, args, env)
    local meta, parts, changes = row.meta, {}, {}
    local name = args.name ~= nil and A.text(args.name) or row.name
    if name == "" then A.fail("It needs a name.") end
    local freq = FH.rules.event_repeats(meta)
    -- "Every school day" is every weekday, and none in the holidays.
    local term, on_school_days = nil, FH.away.on_school_days(meta)
    if args.repeats == A.SCHOOL_DAYS then term, args.repeats = true, "weekdays"
    elseif args.term == "1" then term = true
    elseif args.term ~= nil then term = false
    -- "Every weekday" is no school day any more; every Tuesday in term time is one also every other week.
    elseif args.repeats ~= nil and on_school_days then
        term = true
        if freq == "weekdays" then term = false end
    end
    if args.repeats ~= nil and args.repeats ~= (freq or "") then
        if meta.round_of and args.repeats ~= "" then A.fail("This stands in for one time of something that repeats. Change how often it comes on another of its days.") end
        freq = one_of(args.repeats, FH.REPEAT_OPTIONS)
        if args.repeats ~= "" and not freq then A.fail("The hub cannot repeat that often.") end
        for _, k in ipairs({ "yearly", "skips", "moved", "repeat_from", "from_done", "usually" }) do
            if meta[k] ~= nil then changes[k] = A.NONE end
        end
        changes.repeats = freq or A.NONE
        local first = D.parse(meta[rule.field]) and meta[rule.field]:sub(1, 10) or env.today
        -- The round she looked at is one of the new ones as well.
        local seen = A.date(args.only)
        if freq and seen and D.next_repeat(first, freq, seen) ~= seen then
            if D.parse(meta.ends_on) then changes.ends_on = D.add(seen, D.diff(first, meta.ends_on)) end
            first = seen
        end
        if first ~= meta[rule.field] then changes[rule.field] = first end
        -- Once is no turn: whoever has that one goes.
        local once = not freq and rule.carrier == "event" and FH.rules.goes_along(meta, seen or first) or nil
        if once then changes.with = once end
        parts[1] = freq and FH.hub.repeats_label(freq, freq:find("^month_") and first) .. (not D.parse(meta[rule.field]) and (", first " .. D.short(first, env.today)) or "") or "only once"
    end
    -- What helps nobody the day after.
    if rule.id == "todo_due" and args.let_go ~= nil and (args.let_go == "1") ~= FH.rules.lets_go(meta, row.name) then
        changes.let_go = args.let_go == "1"
        parts[#parts + 1] = args.let_go == "1" and "let go a day after it was missed" or "stays until it is ticked"
    end
    local last = args.repeats_until ~= nil and A.date(args.repeats_until) or nil
    if args.repeats_until == nil then last = meta.repeats_until end
    if not freq then
        if last and last ~= meta.repeats_until then A.fail("Choose how often it repeats as well.") end
        last = nil
    end
    local first = changes[rule.field] or meta[rule.field]
    if last and D.parse(first) and D.diff(first, last) < 0 then A.fail("The last day is before the first.") end
    if args.location ~= nil and rule.carrier == "event" then
        local place = A.text(args.location, 200)
        if place ~= (meta.location or "") then
            changes.location = place ~= "" and place or A.NONE
            parts[#parts + 1] = place ~= "" and ("at " .. place) or "no place any more"
        end
    end
    if last ~= meta.repeats_until then
        changes.repeats_until = last or A.NONE
        if freq then parts[#parts + 1] = last and ("until " .. D.short(last, env.today)) or "without an end" end
    end
    local off, free = nil, ""
    if freq and term ~= nil and (term ~= on_school_days or changes.repeats) then
        if term ~= on_school_days then
            if freq ~= "weekdays" then parts[#parts + 1] = term and "not in the school holidays" or "in the school holidays as well"
            elseif #parts > 0 then parts[1] = term and "every school day" or parts[1]
            else parts[1] = term and "every school day" or "every weekday" end
        end
        off, free = FH.away.set_term(kind, row, term, changes, env)
    elseif not freq and on_school_days then
        off = FH.away.set_term(kind, row, false, changes, env)
    end
    if #parts == 0 and name == row.name then return nil end
    -- Of "every 2 weeks" nobody knows which week.
    local nxt = freq and changes.repeats and freq ~= "daily" and freq ~= "weekdays" and D.parse(meta[rule.field]) and D.parse(first)
        and D.next_round(first:sub(1, 10), freq, D.add(env.today, 1), nil, last)
    -- The one of today, or a late one, is still there.
    local open = nxt and rule.id == "todo_due" and D.diff(first, env.today) >= 0 and D.short(first, env.today)
    local undo = (next(changes) or row.lapsed) and A.set_meta(kind, row, changes) or { op = "restore", kind = kind, id = row.id }
    if name ~= row.name then
        undo.name, undo.name_now = row.name, name
        A.write(kind, row, { name = name })
        row.name = name
    end
    return { message = A.brief(name) .. ": " .. (#parts > 0 and table.concat(parts, ", ") or "renamed") .. "." .. (open and (" " .. (first:sub(1, 10) == env.today and "Still due today" or open .. " is still open") .. ", then " .. D.short(nxt, env.today) .. ".")
        or nxt and (" Next: " .. (first:sub(1, 10) == env.today and "today, then " or "") .. D.short(nxt, env.today) .. ".") or "") .. free, undo = undo, off = off }
end

-- Two changes of one row, one after the other, are one undo, back to how it was before the first.
local function one_undo(first, second)
    local later = {}
    for _, k in ipairs(second.unset or {}) do later[k] = A.NONE end
    for k, v in pairs(second.set or {}) do later[k] = v end
    local known = {}
    for _, k in ipairs(first.unset or {}) do known[k] = true end
    for k in pairs(first.set or {}) do known[k] = true end
    if second.name then
        first.name = first.name or second.name
        first.name_now = second.name_now
    end
    if second.description then
        first.description = first.description or second.description
        first.description_now = second.description_now
    end
    first.set, first.unset, first.now = first.set or {}, first.unset or {}, first.now or {}
    for k, v in pairs(later) do
        first.now[k] = (second.now or {})[k]
        if not known[k] and v == A.NONE then first.unset[#first.unset + 1] = k elseif not known[k] then first.set[k] = v end
    end
    first.owner_id, first.owner_now = first.owner_id or second.owner_id, second.owner_now or first.owner_now
    first.tags = first.tags or second.tags
    return first
end
A.one_undo = one_undo

-- They take turns, and `who` has the round of args.first_on: whose the one is that is due now,
-- the others behind it, and that in words.
function A.first_on(meta, who, args, env)
    local on, first = A.need_date(args.first_on), FH.rules.todo_series(meta)
    local due = D.parse(meta.due) and meta.due or on
    local by = args.turns_by
    if by == nil then by = meta.turns_by end
    local rounds = D.diff(due, on) > 0 and D.parse(first) and FH.rules.turns_between({ repeats = meta.repeats, repeats_until = meta.repeats_until, turns_by = by }, first, due, on) or 0
    local id, with = FH.rules.turn(args.with, who.id, env.people, -rounds)
    if not id then return args.person_id, args.with, nil end
    local now = FH.hub.person_in(env, id)
    return tostring(id), with, "from now on " .. now.short .. " " .. FH.hub.with_text(with) .. (FH.rules.by_week({ turns_by = by, repeats = meta.repeats }) and ", a week each. " or ". ") .. now.short .. " has " .. D.short(due, env.today)
        .. (now.id ~= who.id and ", and " .. who.short .. " " .. D.short(on, env.today) or "") .. "."
end

-- One form changes both: the entry as a whole, and this round of it.
local function moved(rule, kind, row, args, env)
    -- "All of us" stands under With, because it is nobody's in particular.
    if args.person_id == "all" then
        args.with = FH.rules.ALL_OF_US
        args.person_id = ""
    elseif args.person_id ~= nil and args.with == nil and row.meta.with == FH.rules.ALL_OF_US then
        args.with = ""
    end
    -- Of an event all who take turns stand under With, whoever has this round first.
    local takes = rule.carrier == "event" and args.with and args.takes and A.text(args.takes, 100) or nil
    if takes then args.with = FH.rules.TURNS .. takes .. ", " .. (args.with:gsub("^" .. FH.rules.TURNS, "")) end
    args.takes = nil
    -- Three or four can take turns as well.
    A.third(args)
    if (args.third or "") ~= "" then args.with = (args.with or "") .. ", " .. A.text(args.third, 100) end
    args.third = nil
    -- Nobody goes along with himself: better a question than one of the two gone.
    local turns, begins = tostring(args.with):find(FH.rules.TURNS, 1, true) == 1, nil
    local later = false
    if (rule.carrier == "event" or turns) and args.with ~= nil then
        local goes = args.person_id ~= nil and U.positive_int(args.person_id) or args.person_id == nil and row.ownerId
        local who = goes and FH.hub.person_in(env, goes)
        if who and FH.util.contains(FH.rules.company(turns and args.with:sub(#FH.rules.TURNS + 1) or args.with, env.people), who.id) then
            A.fail(who.short .. " is chosen twice. Choose somebody else" .. (turns and "." or " under Who or With."))
        end
        local seen = {}
        for name in (turns and args.with:sub(#FH.rules.TURNS + 1) or ""):gmatch("[^,]+") do
            name = FH.util.trim(name)
            if seen[name] then A.fail(name .. " is chosen twice. Choose somebody else.") end
            seen[name] = true
        end
        -- On the page of a later week the new order starts there, and what comes before it stays as it is.
        later = turns and args.first_on and who and rule.id == "todo_due" and args.only and D.parse(row.meta.due) and args.only > row.meta.due or false
        if later then
            begins = "from " .. D.short(args.only, env.today) .. " on " .. who.short .. " " .. FH.hub.with_text(args.with) .. (args.turns_by == "week" and ", a week each" or "") .. ". What comes before that stays as it is."
        elseif turns and args.first_on and who then args.person_id, args.with, begins = A.first_on(row.meta, who, args, env)
            -- It moves in the same step.
            if D.parse(args.date) and D.parse(row.meta.due) and args.only == row.meta.due then begins = begins:gsub(" has " .. D.short(args.only, env.today), " has " .. D.short(args.date, env.today), 1) end
        end
    end
    -- From this round on, or, for how often it comes, wherever that is said.
    local was = row.meta
    local split = (rule.carrier == "event" or rule.id == "todo_due") and args.only and args.span == "every" and split_series(kind, row, args, env) or nil
    if later and not split then A.fail("They take turns like that already.") end
    args.starts = split and split.from
    if takes then
        local _, all = FH.rules.turned(args.with, 0)
        local weeks = FH.rules.by_week({ repeats = row.meta.repeats, turns_by = args.turns_by == nil and row.meta.turns_by or args.turns_by })
        begins = "from now on " .. takes .. " " .. FH.hub.with_text(FH.rules.TURNS .. all:sub(#FH.rules.TURNS + #takes + 3)) .. (weeks and ", a week each" or "") .. ". " .. takes .. " has " .. D.short(args.only, env.today) .. "."
        -- They are counted from its first date.
        if not split then
            local by = row.meta.turns_by
            if args.turns_by ~= nil then by = args.turns_by end
            _, all = FH.rules.turned(args.with, -(FH.rules.rounds_since({ date = row.meta.date, repeats = row.meta.repeats, yearly = row.meta.yearly, turns_by = by }, args.only) or 0))
            args.with = all
        end
    end
    local whole = (rule.carrier == "event" or rule.carrier == "todo") and about(rule, kind, row, args, env) or nil
    local out = move(rule, kind, row, args, env)
    if not out and not whole then
        -- (Nothing but what stands with it is new from then on, and that is written by whoever asks for this.)
        if args.split then return { message = "", undo = { op = "undo_all", ops = split and { split.copy or split.undo, split.copy and split.undo or nil } or {} } } end
        A.fail("Nothing to change yet: choose another date" .. ((rule.carrier == "event" or rule.carrier == "todo") and ", time or person." or "."))
    end
    if out and whole then
        local undo = out.undo
        if undo.op == "undo_all" then undo.ops[#undo.ops] = one_undo(whole.undo, undo.ops[#undo.ops]) else undo = one_undo(whole.undo, undo) end
        whole = { message = whole.message .. " " .. out.message, undo = undo, url = out.url, off = whole.off }
    end
    out = whole or out
    if begins then out.message = A.brief(row.name) .. ": " .. begins end
    -- It is a part of a series that moves as a whole: the next part begins sooner or later as well.
    if type(args.shifts) == "number" and D.parse(row.meta.repeats_until) then
        local ops = out.undo.op == "undo_all" and out.undo.ops or { out.undo }
        one_undo(ops[#ops], A.set_meta(kind, row, { repeats_until = D.add(row.meta.repeats_until, args.shifts) }))
    end
    -- It comes on other days from now on: what was left out goes along.
    local from, to = args.span == "every" and A.date(args.only) or was[rule.field], args.span == "every" and A.date(args.date) or nil
    local trips = nil
    if D.parse(from) and (to and to ~= from or (FH.rules.event_repeats(was) or "") ~= (FH.rules.event_repeats(row.meta) or "")) then
        local left = FH.away.carry(kind, row, was, from, split and split.copy, env)
        if left then
            local ops = out.undo.op == "undo_all" and out.undo.ops or { out.undo }
            one_undo(ops[#ops], left.undo)
            trips, out.kept, out.message = left.ops, left.said, out.message .. left.said
        end
    end
    if split then
        out.undo = one_undo(split.undo, out.undo)
        if split.copy then out.undo = { op = "undo_all", ops = { split.copy, out.undo } } end
    end
    -- The holidays remember what they leave out.
    if out.off then out.undo = A.undo_with(out.undo, out.off) end
    out.off = nil
    -- That of the entry itself is the last one: more may be put into it.
    if trips then out.undo = A.undo_with(out.undo, trips) end
    if rule.id == "event_date" or rule.id == "todo_due" and (args.time or row.meta.time) then
        local at = { id = row.id, kind = rule.carrier, shift = row.meta.kind == "shift", date = A.date(args.date) or args.only or args.day or row.meta[rule.field], time = row.meta.time, time_to = row.meta.time_to, owner_id = row.ownerId, with = row.meta.with }
        at.gone = args.gone
        if args.time ~= nil then at.time, at.with, at.time_to = time_and_company(args, row.meta) end
        if args.with ~= nil then at.with = args.with end
        at.with = FH.rules.turned(at.with, rule.carrier == "event" and FH.rules.rounds_since(row.meta, args.only or at.date)) or at.with
        if args.person_id ~= nil then at.owner_id = U.positive_int(args.person_id) end
        -- A new end or name moves nothing.
        if (args.date ~= nil or args.time ~= nil or args.time_to ~= nil or args.person_id ~= nil or args.with ~= nil) then out.message = out.message .. FH.hub.clash_text(env, at) end
    end
    return out
end

-- Rounds that were called off take place after all: args.date, or several of them as
-- args.dates.
A.op("put_back", function(args, env)
    local rule, _, kind = rule_of(args, "move")
    local row, days = A.entry(kind, args.id, rule.carrier, env.tax), {}
    local meta = row.meta
    for _, date in ipairs(type(args.dates) == "table" and args.dates or { args.date or "" }) do
        date = A.need_date(date)
        if tostring(meta.called_off):find(date, 1, true) then
            days[#days + 1] = date
        end
    end
    if #days == 0 then A.fail("That one is back already. Reload the page.") end
    local undo = A.bring_back(kind, row, days, env)
    return { message = A.brief(row.name) .. ": back on " .. (#days == 1 and D.short(days[1], env.today) or (#days .. " days")) .. ".",
        undo = undo }
end)

-- Puts the rounds `days` of an entry back, in one write. Returns its undo.
function A.bring_back(kind, row, days, env)
    local meta, back = row.meta, {}
    for _, date in ipairs(days) do back[date] = true end
    table.sort(days)
    local function without(list, stretch)
        local out = {}
        for iso in (type(list) == "string" and list or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do
            if not back[iso] and not (stretch and iso > days[1] and iso < days[#days] and not tostring(meta.called_off):find(iso, 1, true)) then out[#out + 1] = iso end
        end
        return #out > 0 and table.concat(out, ", ") or A.NONE
    end
    -- Of "every 3 days" the days between its rounds were left out as well (src/51-away.lua).
    local owner = nil
    local changes = { skips = without(meta.skips, kind == "note" and A.EVERY_N[meta.repeats]), called_off = without(meta.called_off) }
    -- Its last rounds were skipped, and that was the end of it.
    if kind == "note" and meta.status == "done" and D.parse(meta.due) and back[meta.due:sub(1, 10)] then changes.status = "open" end
    -- A to-do that went on to a later round comes back to this one, and is counted on from
    -- the same day as before: a moved Tuesday stays a Tuesday.
    if kind == "note" and D.parse(meta.due) and days[1] < meta.due and days[1] >= env.today then
        local _, round = FH.rules.todo_series(meta)
        local at = nil
        for i = 0, 30 do
            for _, date in ipairs({ D.add(days[1], -i), D.add(days[1], i) }) do
                if not at and (A.EVERY_N[meta.repeats] or D.next_repeat(date, meta.repeats, round) == round) then at = date end
            end
        end
        changes.due, changes.repeat_from = days[1], A.NONE
        changes.moved = at and at ~= days[1] and (at .. " > " .. days[1]) or A.NONE
        -- And it is whose it was.
        local turn, with = FH.rules.turn(meta.with, A.person_id_of(meta.usually, env) or row.ownerId, env.people, -FH.rules.turns_between(meta, at or days[1], days[1], meta.due))
        if turn then owner, changes.with = turn, with end
        if turn and meta.usually then changes.usually = A.NONE end
    end
    local undo = A.set_meta(kind, row, changes)
    if owner and owner ~= row.ownerId then
        undo.owner_id, undo.owner_now = row.ownerId or 0, owner
        A.write(kind, row, { owner_id = owner })
    end
    return undo
end

-- The dashed circle of a round that cannot be ticked yet says why, and offers the one that can.
A.op("not_yet", function(args, env)
    if args.rule == "bin_day" then return { message = "Bins are ticked off in the week before they go out, not yet." } end
    local rule, _, kind = rule_of(args, "move")
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    local due, on = row.meta.due, A.need_date(args.date)
    if not D.parse(due) then A.fail("That cannot be done from here.") end
    if row.meta.done_on and row.meta.done_on:sub(1, 10) == env.today then
        return { message = A.brief(row.name) .. " is done for today. " .. D.short(on, env.today) .. " can be ticked when it comes." }
    end
    return { message = A.brief(row.name) .. ": " .. D.short(on, env.today) .. " can be ticked when " .. D.short(due, env.today) .. " is done.",
        offer = { label = "Tick " .. D.short(due, env.today), op = { op = "done", rule = rule.id, id = row.id, due = due } } }
end)

-- One time that stands on another day goes back to its usual one, and what somebody has for a while to whoever has it
-- as a rule: all of its rounds that are still to come.
A.op("usual", function(args, env)
    local rule, _, kind = rule_of(args, "move")
    local copy, field = A.entry(kind, args.id, rule.carrier, env.tax), rule.field
    local own, id = copy.meta, U.positive_int(copy.meta.round_of)
    if not id or not D.parse(own.round) then A.fail("That one has no usual day. Reload the page.") end
    local rounds = { own.round }
    if (own.repeats or "") ~= "" then
        local from = kind == "note" and own.due or own.date
        rounds = own.status ~= "done" and D.occurrences(from, own.repeats, from > env.today and from or env.today, D.add(own.repeats_until or from, 1), own.skips) or {}
        if #rounds == 0 then A.fail("That one is over already. Reload the page.") end
    end
    -- The series may be in parts by now: the one that has these rounds.
    local row, days = nil, {}
    for _, one in ipairs(A.parts_from(rule, kind, id, env)) do
        local meta, mine, rest = one.meta, {}, {}
        for iso in tostring(meta.skips or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do if not FH.util.contains(rounds, iso) then rest[#rest + 1] = iso end end
        local freq, begins = FH.rules.event_repeats(meta), meta.date
        if kind == "note" then freq, begins = meta.repeats, FH.rules.todo_series(meta) end
        for _, iso in ipairs((freq or "") ~= "" and D.parse(begins) and rounds or {}) do
            local first = begins:sub(1, 10)
            -- A to-do that has gone on counts from its next round: this one may be before it.
            if D.next_round(first, freq, iso, table.concat(rest, ", "), meta.repeats_until) == iso or kind == "note" and iso < first and iso >= env.today and tostring(meta.skips):find(iso, 1, true) then mine[#mine + 1] = iso end
        end
        if not row and #mine > 0 then row, days = one, mine end
    end
    if not row then A.fail("It does not come on " .. D.short(rounds[1], env.today) .. " any more. Leave this one, move it, or skip it.") end
    if kind == "note" and D.parse(row.meta.due) and days[1] < row.meta.due and days[1] < env.today then A.fail("The one after it is up already. Move this one, or skip it.") end
    local undo = A.bring_back(kind, row, days, env)
    -- What was done of it stays in the weeks gone by.
    local kept = (own.repeats or "") ~= "" and (own.rounds or own[field] < env.today)
    local gone
    if kept then
        gone = A.set_meta(kind, copy, { repeats_until = D.add(days[1], -1), status = kind == "note" and "done" or nil })
    else
        gone = A.OPS.delete({ carrier = rule.carrier, id = copy.id, once = true, along = true }, env).undo
    end
    local whose = FH.hub.person_in(env, kind == "note" and (undo.owner_now or row.ownerId) or nil)
    local other = whose and whose.id ~= copy.ownerId and whose or nil
    return { message = A.brief(row.name) .. ": back to " .. (other and (env.me and env.me.id == other.id and "you" or other.short) .. (#days > 1 and " from " or ", ") or "") .. D.short(days[1], env.today)
            .. (#days > 1 and " on" or "") .. (row.meta.time and (" " .. row.meta.time) or "") .. ".",
        undo = { op = "undo_all", ops = { gone, undo } } }
end)

-- "Piano every Monday and Thursday" is two entries. What changed for one of them from now on
-- is offered for the other: one button for each.
local function same_elsewhere(rule, row, before, args, env)
    -- (args.among: a letter that is about all of its weekdays, and changes each.)
    if args.among then return nil end
    local timed = args.span == "every" and args.time ~= nil and args.time ~= (before.time or "")
    local named = args.name ~= nil and A.text(args.name) ~= before.name
    local given = args.span == "every" and ((row.ownerId or 0) ~= (before.owner or 0) or (row.meta.with or "") ~= (before.with or ""))
    -- To stop, or to remove, is offered for the other day also when that has another time by now.
    local stops = D.parse(args.repeats_until) and not timed and not named and not given and args.repeats_until or nil
    local ends = args.gone_for_good or stops or args.turned or args.paused
    if before.repeats ~= "weekly" or not timed and not named and not given and not ends or before.name:find('["\\]') then return nil end
    local day = D.parse(before.date) and D.weekday(before.date)
    local offers, stays = {}, {}
    -- A Thursday that has another time from March on is two entries of one series: the later one
    -- stands for both (to remove it takes both, see "delete").
    local others, parts = {}, {}
    for _, other in ipairs(A.look_up(rule.carrier, ' AND name = "' .. before.name .. '"', 20, env, function(other) return other.name == before.name end)) do
        local meta = type(other.meta) == "table" and other.meta or {}
        local key = (meta.series or "") ~= "" and meta.series .. "/" .. tostring(D.parse(meta[rule.field]) and D.weekday(meta[rule.field])) or nil
        local at = key and parts[key]
        if not at then
            others[#others + 1] = other
            if key then parts[key] = #others end
        elseif tostring(others[at].meta[rule.field]) < tostring(meta[rule.field]) then
            others[at] = other
        end
    end
    for _, other in ipairs(others) do
        local meta = type(other.meta) == "table" and other.meta or {}
        local at = D.parse(meta[rule.field]) and D.weekday(meta[rule.field])
        if other.id ~= row.id and other.name == before.name and meta.repeats == "weekly" and (not meta.series or meta.series ~= row.meta.series) and at and at ~= day
            and ((other.ownerId or 0) == (before.owner or 0) or not given and FH.rules.whose(other.meta, other.ownerId, env.people) == FH.rules.whose({ with = before.with or row.meta.with, usually = row.meta.usually }, before.owner, env.people)) then
            -- From the same week on as this one.
            local since = A.date(args.since) or A.date(args.only)
            local from = (timed or given) and since and since > env.today and since or env.today
            local round = D.next_round(meta[rule.field]:sub(1, 10), "weekly", from, meta.skips, meta.repeats_until)
            local change = { time = timed and args.time or nil, time_to = timed and args.time_to or nil, person_id = given and args.person_id or nil, with = given and args.with or nil, third = given and args.third or nil, name = named and A.text(args.name) or nil }
            local so = not ends and A.is_so(other, change)
            if round and not so and not (stops and D.parse(meta.repeats_until) and D.diff(meta.repeats_until, stops) >= 0) then
                offers[#offers + 1] = { round = round, label = (args.gone_for_good and "Remove " or stops and "Stop " or "") .. D.long(round):match("^%S+") .. " as well",
                    op = args.paused and { op = "skip_until", rule = rule.id, id = other.id, date = args.paused.date, from = args.paused.from } or args.turned and { op = "turn_into", carrier = rule.carrier, id = other.id } or args.gone_for_good and { op = "delete", carrier = rule.carrier, id = other.id } or
                        stops and { op = "move", rule = rule.id, id = other.id, repeats_until = D.diff(round, stops) >= 0 and stops or round }
                        or { op = "move", rule = rule.id, id = other.id, only = (timed or given) and round or nil, span = (timed or given) and "every" or nil, person_id = change.person_id, with = change.with, third = change.third, time = change.time, time_to = change.time_to, end_said = args.end_said, name = change.name, since = from ~= env.today and from or nil } }
            end
        end
    end
    table.sort(offers, function(a, b) return a.round < b.round end)
    for i, one in ipairs(offers) do stays[i], one.round = D.long(one.round):match("^%S+"), nil end
    -- Those at once, and then one by one.
    if #offers > 1 and not ends then
        local ops, short = {}, {}
        for i, one in ipairs(offers) do ops[i], short[i] = one.op, stays[i]:sub(1, 3) end
        table.insert(offers, 1, { label = FH.shopping.names(short) .. " as well", op = { op = "each_day", ops = ops, days = FH.shopping.names(short) } })
    end
    -- Second, so that nobody believes both have changed.
    return #offers > 0 and { choices = offers } or nil, #stays > 0 and (" " .. FH.shopping.names(stays) .. (#stays == 1 and " stays" or " stay") .. " as before.") or ""
end

A.same_elsewhere = same_elsewhere

-- A series that was changed from some round on is several entries, one after the other.
-- Those that come after this one, by the day they begin, and with `ahead` also those before it
-- that have a time still to come.
function A.later_parts(carrier, kind, row, from, env, ahead)
    local field, series = kind == "group" and "date" or "due", row.meta.series
    if type(series) ~= "string" or series:find('["\\]') or not D.parse(from) then return {} end
    local out = {}
    for _, other in ipairs(A.look_up(carrier, ' AND meta.series = "' .. series .. '"', 50, env, function(other) return other.meta.series == series end)) do
        local at = type(other.meta) == "table" and other.meta[field]
        if carrier == "todo" then
            other = FH.rules.as_of(other, env.today, env.people)
            at = other.meta[field]
        end
        if other.id ~= row.id and other.meta.series == series and D.parse(at) and (D.diff(from, at) > 0
            or ahead and other.meta.status ~= "done" and not (D.parse(other.meta.repeats_until) and D.diff(env.today, other.meta.repeats_until) < 0)) then out[#out + 1] = other end
    end
    table.sort(out, function(a, b) return a.meta[field] < b.meta[field] end)
    return out
end

-- "From now on" said of an earlier part goes for the later ones, too, and to stop there is
-- to stop. `now` are the args as they came.
local function onwards(out, rule, kind, parts, shift, now, env)
    for i, other in ipairs(parts) do
        local done, more
        if D.parse(now.repeats_until) then
            done, more = pcall(A.OPS.delete, { carrier = rule.carrier, id = other.id, part = true }, env)
        else
            local args = { op = "move", rule = rule.id, id = other.id, span = "every", date = shift ~= 0 and D.add(other.meta[rule.field], shift) or nil, shifts = shift ~= 0 and i < #parts and shift or nil }
            for _, k in ipairs(now.span == "every" and { "time", "time_to", "person_id", "takes", "with", "third", "name", "location", "repeats", "term", "let_go" } or { "name", "location", "repeats", "term", "let_go" }) do args[k] = now[k] end
            other.after = A.entry(kind, other.id, rule.carrier, env.tax)
            done, more = pcall(moved, rule, kind, other.after, args, env)
        end
        if done then
            out.undo, out.message = A.undo_with(out.undo, more.undo.op == "undo_all" and more.undo.ops or { more.undo }, true), out.message .. (more.kept or "")
        elseif type(more) ~= "table" or not tostring(more.user):find("^Nothing to change yet") then
            error(more, 0)
        end
    end
end

-- Whose a round of something that repeats is, and with whom: with turns, whoever has that one.
local function whose(kind, row, round, env)
    local with = (row.meta.with or "") ~= "" and row.meta.with or nil
    if kind == "group" then return row.ownerId, FH.rules.goes_along(row.meta, round) or with end
    local owner = whose_round(row, round, env)
    if with and with:find(FH.rules.TURNS, 1, true) == 1 then return owner, nil end
    return owner, with
end

-- What was changed for one time stands beside the series, and a new hour or weekday is meant for it as well where only the
-- person differs: Mira takes Theo on 5 January, at the new time. The day it gets, or nil; one that was moved stays.
function A.goes_along(one, field, time, shift, env)
    local meta, on = one.meta, one.meta[field]:sub(1, 10)
    local date = shift % 7 ~= 0 and D.add(D.week_start(on), (D.diff(D.week_start(on), on) + shift) % 7) or on
    return (meta.repeats or "") == "" and not meta.ends_on and meta.round == on and (meta.time or "") == (time or "") and date >= env.today and date or nil
end

-- The rounds that were put on another day, when the series they stand in for changes: what ends
-- before them takes them along, a new name is theirs as well, and so is a new place, where they were in the old one. Of the
-- rest it is said that they stay as they are. (`env.apart`: { time, location }, each with the ids of those that had one of
-- their own before an earlier step of the same change; `env.on`: until when it is
-- meant.)
-- (`later`: the parts that come after this one and were changed with it, { row, before, now } each.)
local function follow(out, rule, kind, first, old, said, env, later)
    local undo, gone, stay, along, timed, moves = {}, {}, {}, {}, {}, {}
    local own = env.apart or { time = {}, location = {} }
    local function of_part(row, before, now)
        -- The usual day of a round goes along when the series moves to another weekday.
        local shift = now.span == "every" and D.parse(now.date) and D.diff(now.only or before.date, now.date) or 0
        local renamed = now.name ~= nil and A.text(now.name) ~= before.name
        if (before.repeats or "") == "" or not (renamed or D.parse(now.repeats_until) or now.span == "every") then return end
        local new_time = now.span == "every" and now.time ~= nil and now.time ~= (before.time or "")
        local new_place = now.span == "every" and now.location ~= nil and (row.meta.location or "") ~= (before.meta.location or "")
        local ones = A.stand_ins_of_part(rule, kind, row, before, env)
        -- (Those of the parts before the one that was changed are not meant.)
        for i = row ~= first and #ones or 0, 1, -1 do
            if tostring(ones[i].meta.round or ones[i].meta[rule.field]) < before.date then table.remove(ones, i) end
        end
        for _, one in ipairs(ones) do
            -- What was changed for one time before the round this begins with is about the series as it was.
            -- (What is left of a week with a day taken out has no `round` of its own: it is about the days it is on.)
            local its = tostring(one.meta.round or one.meta[rule.field])
            local sooner_one = D.parse(now.only) and its < now.only
            -- (Of a change for a while only what lies in it is said.)
            local told = not (env.on and its > env.on)
            local goes = not sooner_one and (new_time or shift % 7 ~= 0) and not now.gone and not renamed and now.person_id == nil and now.with == nil and now.repeats_until == nil and not own.time[one.id] and A.goes_along(one, rule.field, before.time, shift, env)
            -- (A new place alone divides nothing: all days of this part have it, those before that day as well. Those of an
            -- earlier part do not, also where they name this one.)
            local there = new_place and (D.parse(now.only) and not sooner_one or its >= (D.parse(row.meta[rule.field]) and row.meta[rule.field] or before.date)) and not own.location[one.id] and (one.meta.location or "") == (before.meta.location or "") and (row.meta.location or A.NONE) or nil
            if goes then
                local changes, was = { location = there }, one.meta[rule.field]
                if new_time then changes.time, changes.time_to = row.meta.time or A.NONE, row.meta.time_to or one.meta.time_to and A.NONE or nil end
                changes[rule.field], changes.round, changes.usual = goes, goes, D.short(goes):match("^%a+") .. (row.meta.time and " " .. row.meta.time or "")
                -- Its day of the series is the new one.
                local skips = tostring(row.meta.skips or "")
                if goes ~= was and goes >= (row.meta[rule.field] or "") and not skips:find(goes, 1, true) then A.join_undo(undo, A.set_meta(kind, row, { skips = (skips ~= "" and skips .. ", " or "") .. goes })) end
                A.join_undo(undo, A.set_meta(kind, one, changes))
                if told then moves[#moves + 1] = D.short(goes, env.today) end
            elseif D.parse(now.repeats_until) and its > now.repeats_until then
                A.join_undo(undo, A.OPS.delete({ carrier = rule.carrier, id = one.id, once = true, along = true }, env).undo)
                gone[#gone + 1] = one
            else
                if renamed and one.name == before.name then
                    A.write(kind, one, { name = A.text(now.name) })
                    A.join_undo(undo, { op = "restore", kind = kind, id = one.id, set = {}, unset = {}, now = {}, name = before.name, name_now = A.text(now.name) })
                end
                -- Where its round is by now (FH.away.carry), or false when there is none any more.
                local at = row.carried and row.carried[one.meta.round]
                local concerns = now.span == "every" and (now.time ~= nil or now.date ~= nil or now.person_id ~= nil or now.with ~= nil) and (at ~= nil or its >= (now.only or env.today))
                if (concerns or there) and not one.meta.round then
                    -- (Of a week with a day taken out only that day is another one: a new hour and place are for the others, too.)
                    local changes = { location = there }
                    if new_time and shift == 0 and not own.time[one.id] and (one.meta.time or "") == (before.time or "") then changes.time, changes.time_to = row.meta.time or A.NONE, row.meta.time_to or one.meta.time_to and A.NONE or nil end
                    if next(changes) then
                        A.join_undo(undo, A.set_meta(kind, one, changes))
                        if told then moves[#moves + 1] = D.short(its, env.today) end
                    else stay[#stay + 1] = one end
                elseif concerns or there then
                    local round, changes, owner = at or at == nil and D.add(one.meta.round, shift) or one.meta.round, { location = there }, nil
                    -- Only its day was changed: whoever has the others from now on has this one, too.
                    -- Not where it was given to somebody by hand.
                    if now.person_id ~= nil or now.with ~= nil then
                        local was, was_with = whose(kind, { ownerId = before.owner, meta = before.meta }, one.meta.round, env)
                        local is, is_with = whose(kind, row, round, env)
                        if was == one.ownerId and was_with == one.meta.with and (is ~= was or is_with ~= was_with) then
                            along[#along + 1] = one
                            if is_with ~= was_with then changes.with = is_with or A.NONE end
                            if is ~= was then owner = is or A.nobody() or 0 end
                        end
                    end
                    -- Grandma feeds the cat this week, at the hour it is fed: that one is hers, too.
                    if now.time ~= nil and now.date == nil and kind == "note" and one.meta.repeats and one.meta.time == before.meta.time and row.meta.time ~= before.meta.time and FH.hub.person_in(env, one.ownerId) then
                        changes.time = row.meta.time or A.NONE
                        timed[#timed + 1] = one
                    end
                    -- (What is like that already does not stay behind.)
                    local same_now = shift == 0 and now.person_id == nil and now.with == nil and now.repeats == nil and (not new_time or one.meta.time == row.meta.time) and (not new_place or there or one.meta.location == row.meta.location)
                    if there and same_now then moves[#moves + 1] = told and D.short(one.meta[rule.field], env.today) or nil
                    elseif there and not FH.util.contains(along, one) then along[#along + 1] = one end
                    if not same_now and not FH.util.contains(along, one) and not FH.util.contains(timed, one) then stay[#stay + 1] = one end
                    local usual = D.short(round):match("^%a+") .. (row.meta.time and (" " .. row.meta.time) or "")
                    if usual ~= one.meta.usual or shift ~= 0 then
                        changes.round = round
                        changes.usual = usual
                    end
                    if next(changes) or owner then
                        local back = A.set_meta(kind, one, changes)
                        if owner then
                            back.owner_id, back.owner_now = one.ownerId or 0, owner
                            A.write(kind, one, { owner_id = owner })
                        end
                        A.join_undo(undo, back)
                    end
                end
            end
        end
    end
    of_part(first, old, said)
    for _, part in ipairs(later or {}) do of_part(part.row, part.before, part.now) end
    local now = said
    if #undo > 0 then out.undo = A.undo_with(out.undo, undo, true) end
    if #moves > 0 then out.message = out.message .. " " .. FH.shopping.names(moves) .. " as well." end
    if #gone > 0 then
        local days, many = A.days_of(gone, env)
        out.message = out.message .. " " .. days:gsub("^%l", string.upper) .. (many and " are" or " is") .. " off, too."
    end
    if #along > 0 then
        local days, one = A.days_of(along, env), #along == 1
        out.message = out.message .. ((now.time ~= nil or now.date ~= nil) and " " .. days .. (one and " keeps its" or " keep their") .. " day and time." or " Also on " .. days .. (one and ", which was moved." or ", which were moved."))
    end
    for _, one in ipairs(timed) do
        out.message = out.message .. " The same for " .. FH.hub.person_in(env, one.ownerId).short .. ", " .. (A.span_of(one, env) or D.short(one.meta.due, env.today)) .. "."
    end
    -- Grandma has the cat for a week: that is not one day that stays as it is.
    for i = #stay, 1, -1 do
        local span, who = A.span_of(stay[i], env), FH.hub.person_in(env, stay[i].ownerId)
        if span and who and kind == "note" then
            out.message = out.message .. " " .. who.short .. " keeps " .. span .. "."
            table.remove(stay, i)
        end
    end
    if #stay > 0 then out.message = out.message .. " " .. A.days_of(stay, env) .. (#stay == 1 and not A.span_of(stay[1], env) and " stays as it is." or " stay as they are.") end
end

-- What is ticked off among the further weekdays of something weekly ends before this week.
local function not_on(rule, kind, row, weekday, seen, env)
    local from = D.week_start(D.parse(seen) and seen > env.today and seen or env.today)
    if from < env.today then from = env.today end
    local weekly = A.weekly(rule.carrier, env)
    for _, other in ipairs(weekly) do
        local at = other.meta and other.meta[rule.field]
        if other.id ~= row.id and other.name == row.name and D.parse(at) and D.weekday(at) == weekday and FH.rules.whose(other.meta, other.ownerId, env.people) == row.whose and (other.meta.status or "") ~= "done"
            and not (D.parse(other.meta.repeats_until) and other.meta.repeats_until < from) then
            if at >= from then return A.OPS.delete({ carrier = rule.carrier, id = other.id, part = true }, env).undo, from end
            local out = { undo = A.set_meta(kind, other, { repeats_until = D.add(from, -1) }), message = "" }
            follow(out, rule, kind, other, { name = other.name, repeats = "weekly" }, { repeats_until = D.add(from, -1) }, env)
            return out.undo, from
        end
    end
    return nil
end

A.moved = moved

-- "Jonas takes this one" of a job that goes in turns: then Lena can have the next one of his.
-- nil when the round was hers to begin with, or he has none.
function A.swap(rule, row, args, env)
    local round, taker = D.parse(args.only) and args.only or nil, U.positive_int(args.person_id)
    if rule.id == "event_date" and round and type(args.with) == "string" and args.span ~= "every" and args.span ~= "all" and not args.swapped and (row.meta.repeats or "") ~= "" and not FH.rules.by_week(row.meta) and tostring(row.meta.with):find(FH.rules.TURNS, 1, true) == 1 then
        local along = FH.rules.company(args.with, env.people)
        return #along == 1 and args.with:find(FH.rules.TURNS, 1, true) ~= 1 and A.turn_back_along(row, along[1], round, env) or nil
    end
    if rule.id ~= "todo_due" or not round or not taker or args.span == "every" or args.swapped or FH.rules.by_week(row.meta) or not row.meta.repeats or A.EVERY_N[row.meta.repeats] or tostring(row.meta.with):find(FH.rules.TURNS, 1, true) ~= 1 then return nil end
    return A.turn_back(rule, row, FH.hub.person_in(env, (whose_round(row, round, env))), taker, round, env)
end

A.op("move", function(args, env)
    if A.bin_round(args) then return A.OPS.bins({ id = args.id, date = A.bin_round(args), change = args }, env) end
    local rule, _, kind = rule_of(args, "move")
    if args.span == "all" then return A.on_all_days(rule, kind, args, env) end
    local stop = args.stop and D.parse(args.repeats_until) and args.repeats_until or nil
    -- (`deal`: whose each weekday is, from src/51-turns-on-days.lua and from nowhere else.)
    local deal = env.deal
    args.all, args.stop, env.deal = nil, nil, nil
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    if args.repeats_until ~= nil and args.repeats_until ~= (row.meta.repeats_until or "") then A.not_stopped(row.id, env) end
    local now, from, old = {}, row.meta[rule.field], row.meta
    for k, v in pairs(args) do now[k] = v end
    local before = { name = row.name, owner = row.ownerId, whose = FH.rules.whose(row.meta, row.ownerId, env.people), repeats = row.meta.repeats, time = row.meta.time, with = row.meta.with, date = row.meta[rule.field], meta = row.meta }
    -- "And on Friday": an entry of its own for each, with what was changed at the same time.
    -- args.also_was are the days that were ticked when the form was drawn.
    local ticked, was, also, off = type(args.also) == "table" and args.also or nil, type(args.also_was) == "table" and args.also_was or {}, {}, {}
    for _, day in ipairs(ticked or {}) do if not FH.util.contains(was, tonumber(day)) then also[#also + 1] = day end end
    for _, day in ipairs(ticked and was or {}) do if not FH.util.contains(ticked, tostring(day)) then off[#off + 1] = math.floor(tonumber(day) or 0) end end
    args.also, args.also_was = nil, nil
    -- "From now on" goes for the parts that come after this one, too (onwards).
    local shift = now.span == "every" and D.parse(now.date) and D.diff(now.only or from, now.date) or 0
    local parts = row.meta.series and not now.day and not now.alone and (now.span == "every" or now.name ~= nil or now.repeats ~= nil or now.repeats_until ~= nil) and A.later_parts(rule.carrier, kind, row, from, env) or {}
    args.shifts = shift ~= 0 and #parts > 0 and shift or nil
    local swap = A.swap(rule, row, args, env)
    local fine, out = true
    if #also == 0 and #off == 0 then
        out = moved(rule, kind, row, args, env)
    else
        args.span = "every"
        fine, out = pcall(moved, rule, kind, row, args, env)
        if not fine and (type(out) ~= "table" or not tostring(out.user):find("^Nothing to change yet")) then error(out, 0) end
        local like = { id = row.id, name = args.name ~= nil and A.text(args.name) or row.name, ownerId = row.ownerId, meta = {}, now = row.meta[rule.field] }
        for k, v in pairs(row.meta) do like.meta[k] = v end
        -- One without a date begins with the one it has just been given.
        like.meta[rule.field] = from or row.meta[rule.field]
        like.meta.time, like.meta.with, like.meta.time_to = time_and_company(args, like.meta)
        if args.person_id ~= nil then
            local person = A.person(args.person_id, env)
            like.ownerId = person and person.id
        end
        if args.location ~= nil then like.meta.location = A.text(args.location) ~= "" and A.text(args.location) or nil end
        if args.repeats ~= nil then like.meta.repeats = args.repeats end
        if args.repeats_until ~= nil then like.meta.repeats_until = A.date(args.repeats_until) end
        local ops, days, since, url = {}, {}, nil, nil
        for _, weekday in ipairs(also) do
            local dealt = deal and deal[tonumber(weekday)]
            if dealt then like.ownerId, like.meta.with, like.meta.shares = dealt.person_id, dealt.with, deal.shares end
            local copy, date = also_on(rule, kind, like, weekday, args.only, env)
            ops[#ops + 1] = { op = "remove", carrier = rule.carrier, id = copy.id }
            days[#days + 1] = D.short(date, env.today):match("^%a+")
            if not since or date < since then since = date end
            url = FH.core.entity_url(kind, U.int(copy.id))
        end
        local ends, less = {}, nil
        for _, weekday in ipairs(off) do
            local undo, since_day = not_on(rule, kind, { id = row.id, name = like.name, whose = before.whose }, weekday, args.only, env)
            if undo then
                ops[#ops + 1] = undo
                ends[#ends + 1], less = D.long(D.add("2024-01-07", weekday)):match("^%a+"), since_day
            end
        end
        if #ops == 0 then A.fail("Nothing to change yet. Reload the page.") end
        local said = (since and "every " .. FH.shopping.names(days) .. " as well, from " .. D.short(since, env.today) .. "." or "")
            .. (less and (since and " And no" or "no") .. " longer on " .. FH.shopping.names(ends) .. ", from " .. D.short(less, env.today) .. " on." or "")
        if fine then
            for _, op in ipairs(out.undo.op == "undo_all" and out.undo.ops or { out.undo }) do ops[#ops + 1] = op end
            out.message, out.undo = out.message .. " And " .. said, { op = "undo_all", ops = ops }
        else
            out = { message = A.brief(like.name) .. ": " .. said, undo = #ops == 1 and ops[1] or { op = "undo_all", ops = ops }, url = url }
        end
    end
    if fine and #parts > 0 then onwards(out, rule, kind, parts, shift, now, env) end
    if fine then
        local later = {}
        for _, part in ipairs(parts) do
            if part.after then
                local its = FH.util.copy(now)
                local day = part.meta[rule.field]
                its.only, its.date = day, shift ~= 0 and D.add(day, shift) or nil
                later[#later + 1] = { row = part.after, now = its, before = { name = part.name, owner = part.ownerId, repeats = part.meta.repeats, time = part.meta.time, with = part.meta.with, date = day, meta = part.meta } }
            end
        end
        follow(out, rule, kind, row, before, now, env, later)
    end
    if fine and D.parse(now.repeats_until) and rule.id == "todo_due" then
        local bins = A.end_bin_day(row, env)
        if bins then
            local ops = out.undo.op == "undo_all" and out.undo.ops or { out.undo }
            ops[#ops + 1] = bins
            out.undo = { op = "undo_all", ops = ops }
        end
    end
    if rule.carrier == "event" or rule.carrier == "todo" then
        local offer, stays = same_elsewhere(rule, row, before, args, env)
        if offer and not out.offer then out.offer, out.message = offer, out.message .. stays end
    end
    -- Theo stands in for Lena, and the next one is his own.
    if fine and swap and not out.offer then out.message = out.message .. A.has_next(swap, args.person_id, row, now.only or from, env) end
    out.offer = out.offer or fine and swap or nil
    if fine and rule.id == "event_date" and shift ~= 0 then out.offer = A.move_too(out.offer, { name = before.name, meta = before.meta }, now.only or from, shift, env) end
    if fine and rule.id == "event_date" and not out.offer and D.parse(now.repeats_until) then out.offer = A.stop_too({ name = before.name, meta = before.meta }, D.add(now.repeats_until, 1), env) end
    -- The holidays were moved: what repeats on the days they have now is offered like at first.
    if fine and rule.id == "event_date" and (not args.day or args.span == "every") and (row.meta.date ~= old.date or row.meta.ends_on ~= old.ends_on) then
        local undos, said, by_now = FH.away.no_school(env, row, old)
        if undos then out.undo, out.message = A.undo_with(out.undo, undos), out.message .. said end
        out.offer = out.offer or FH.away.offer(env, row, old, by_now)
    end
    if fine and stop then A.remember_stopped(row.id, A.brief(row.name) .. ", the last " .. (stop < env.today and "one was " or "one is ") .. FH.asks.days_text({ stop }, env), out.undo, env) end
    return out
end)

-- What was changed for one time stays like that: the series goes on so from that round, and
-- the entry that stood in for it is not needed any more.
A.op("from_now_on", function(args, env)
    local rule, _, kind = rule_of(args, "move")
    local row = A.entry(kind, args.id, rule.carrier, env.tax)
    local round, id, event = row.meta.round, U.positive_int(row.meta.round_of), kind == "group"
    if not id or not D.parse(round) then A.fail("That cannot be done from here.") end
    local series, skips = A.entry(kind, id, rule.carrier, env.tax), {}
    local before = { name = series.name, meta = series.meta }
    -- What she has just changed in the form goes for all of them.
    local own, owner = row.meta, args.person_id
    local date, time = D.parse(args.date) and args.date or own[rule.field], args.time or own.time or ""
    local stop, with = args.time_to or own.time_to or "", args.with or own.with or ""
    if args.time and not args.time_to and args.time ~= "" and own.time and own.time_to then stop = FH.hub.shifted(own.time_to, own.time, args.time) or "" end
    if owner == nil and A.person_named(row.ownerId, env) then owner = row.ownerId or "" end
    for iso in (series.meta.skips or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do if iso ~= round then skips[#skips + 1] = iso end end
    local back = A.set_meta(kind, series, { skips = #skips > 0 and table.concat(skips, ", ") or A.NONE })
    local out = moved(rule, kind, series, { rule = rule.id, id = series.id, gone = row.id, only = round, span = "every", date = date, time = time,
        time_to = event and stop or nil, with = event and FH.rules.goes_along(series.meta, round) ~= with and with or nil, person_id = owner }, env)
    local undo = out.undo.op == "undo_all" and out.undo.ops or { out.undo }
    undo[#undo] = one_undo(back, undo[#undo])
    undo[#undo + 1] = A.OPS.delete({ carrier = rule.carrier, id = row.id }, env).undo
    return { message = out.message, undo = { op = "undo_all", ops = undo }, url = FH.core.entity_url(kind, U.int(series.id)),
        offer = event and (A.move_too(nil, before, round, D.diff(round, date), env) or A.moved_along(series, row, env)) or nil }
end)

-- "Who takes Theo?" - nobody needs to: a club at school, or one he walks to with a friend. It is not asked any more.
A.op("goes_alone", function(args, env)
    local ops, first = {}, nil
    for i, id in ipairs({ args.id, unpack(type(args.also) == "table" and args.also or {}) }) do
        if i > 7 then A.fail("That cannot be done from here.") end
        local row = A.entry("group", id, "event", env.tax)
        -- What it is by now, when it was changed on the way.
        for _, part in ipairs((row.meta.series or "") ~= "" and A.parts_from(FH.rules.get("event_date"), "group", row.id, env) or { row }) do
            ops[#ops + 1] = A.set_meta("group", part, { goes_alone = true })
        end
        first = first or row
    end
    local who = FH.hub.person_in(env, first.ownerId)
    return { message = A.brief(first.name) .. ": nobody needs to take " .. (who and who.short or "anybody") .. ". It is not asked any more.", undo = #ops == 1 and ops[1] or { op = "undo_all", ops = ops } }
end)

A.op("contract_cancelled", function(args, env)
    local row = A.entry("group", args.id, "contract", env.tax)
    return { message = "Marked as cancelled.", undo = A.set_meta("group", row, { status = "cancelled" }) }
end)

A.op("filed", function(args, env)
    if args.kind ~= "note" and args.kind ~= "resource" then A.fail("That cannot be done from here.") end
    local row = A.entry(args.kind, args.id, nil, env.tax)
    local tag = env.tax.tags and env.tax.tags.to_file
    if not tag then A.fail("The to-file tag is missing. Ask an administrator to run setup again.") end
    A.must(mah.db.remove_tags(args.kind, row.id, { tag }))
    return { message = "Filed.", undo = { op = "restore", kind = args.kind, id = row.id, tags = { tag } } }
end)

-- ---------------------------------------------------------------------------
-- Endpoints
-- ---------------------------------------------------------------------------

local function answer(ctx, status, body)
    if status ~= 200 then ctx.status(status) end
    ctx.json(body)
end

-- An op happens as a whole or not at all: what it wrote before it was refused, or
-- before the host refused it, is taken back. One inside of another takes back only its own. Returns whether it
-- went through, and what `fn` answered or refused with.
local function atomic(fn, args, env)
    -- A table, not two locals: the host's VM forgets what a callback assigned to the
    -- locals around it once that callback raises.
    local out, before = {}, FH.so_far.open()
    local ok, err = mah.db.transaction(function()
        local good, value = pcall(fn, args, env)
        out.good = good
        out.value = value
        if not good then error("rolled back", 0) end
    end)
    FH.so_far.close(before, out.good and ok)
    if out.good == nil or (out.good and not ok) then return false, tostring(err) end
    return out.good, out.value
end
A.atomic = atomic

-- Deletes the files an op wants gone (`drop`), once everything else is written: the host
-- cannot bring a file back, so it deletes none inside of a transaction.
local function drop_files(result)
    local left = 0
    for _, id in ipairs(type(result) == "table" and result.drop or {}) do
        if not mah.db.delete_resource(id) then left = left + 1 end
    end
    if left > 0 and result.message then
        result.message = result.message .. (left == 1 and " One photo" or (" " .. U.int(left) .. " photos")) .. " could not be deleted."
    end
    if type(result) == "table" then result.drop = nil end
end

-- Runs one op for the viewer and answers { ok, message, undo, url }.
function A.run(ctx)
    FH.begin()
    if not U.can_write(ctx) then
        return answer(ctx, 403, { ok = false, error = "Your account can only read the hub." })
    end
    local ok, args = pcall(mah.json.decode, ctx.body or "")
    if not ok or type(args) ~= "table" then
        return answer(ctx, 400, { ok = false, error = "The request could not be read." })
    end
    local fn = A.OPS[args.op]
    if not fn then return answer(ctx, 400, { ok = false, error = "That cannot be done from here." }) end
    local tax = FH.core.taxonomy()
    if not tax then return answer(ctx, 409, { ok = false, error = "Family hub has not been set up yet." }) end
    local env = { ctx = ctx, tax = tax, today = mah.util.today(), people = U.people(tax) }
    env.me = A.me(ctx, env.people)
    FH.asks.own_names(env)
    -- A phone that lost its line sends the same change again: it gets the first answer.
    local once = type(args.once) == "string" and args.once:match("^[%w%-]+$") and #args.once <= 64 and args.once or nil
    local answers = once and mah.kv.get(A.ANSWERS) or nil
    if type(answers) ~= "table" then answers = {} end
    for _, a in ipairs(answers) do
        if once and a.once == once then
            return answer(ctx, 200, type(a.result) == "table" and a.result or { ok = true, message = "That was saved already." })
        end
    end
    local p = ctx.principal
    A.limited_to = type(p) == "table" and U.positive_int(p.scopeGroupId) or nil
    local good, result = atomic(fn, args, env)
    drop_files(result)
    -- It has only looked, and has something to ask first: no page has to be drawn again, and the ticket is still good.
    if good and result.unwritten then
        result.unwritten, result.ok = nil, true
        return answer(ctx, 200, result)
    end
    if good then
        mah.kv.set(A.CHANGES, (tonumber(mah.kv.get(A.CHANGES)) or 0) + 1)
        result.ok = true
        if once then
            table.insert(answers, 1, { once = once, result = result })
            if answers[A.ANSWERS_KEPT + 1] then answers[A.ANSWERS_KEPT + 1].result = nil end
            while #answers > A.TICKETS_KEPT do table.remove(answers) end
            mah.kv.set(A.ANSWERS, answers)
        end
        return answer(ctx, 200, result)
    end
    if type(result) == "table" and result.user then
        return answer(ctx, 400, { ok = false, error = result.user, url = result.url, offer = result.offer, none = result.none, field = result.field })
    end
    mah.log("error", "family-hub action failed", { op = tostring(args.op), error = tostring(result) })
    return answer(ctx, 500, { ok = false, error = "Something went wrong. The change was not saved." })
end

-- What will be saved, in one line: "To-do: water the plants. Thu 24 Dec, every week.
-- Jonas."
function says(read, env)
    if read.kind == "shopping" then return (read.list and ("On the list " .. read.list_name) or "On the shopping list") .. ": " .. table.concat(read.items or {}, ", ") .. (read.job and (" · And " .. (job_of(read, env).kind == "event" and "an event: " or "a to-do: ") .. read.job) or "") end
    if read.kind == "move" then return read.says end
    if read.stop then return read.title end
    if read.kind == "recipe" then return "Recipe: " .. (read.title ~= "" and read.title or "what is the dish called?") .. " · " .. (read.link and "from " .. select(2, FH.week.link_of(read.link)) .. " · " or "") .. (read.from and read.from:gsub("^F", "f") .. " · " or "") .. (#read.items > 0 and table.concat(read.items, ", ") or "no ingredients yet") end
    if read.more then
        local dinners, others = parts_of(read, env)
        for _, part in ipairs(others) do dinners[#dinners + 1] = part end
        for i, part in ipairs(dinners) do
            part.more = nil
            local one = says(part, env)
            dinners[i] = i == 1 and one or "And " .. one:gsub("^%u", string.lower)
        end
        return table.concat(dinners, ". ")
    end
    local several = (read.kind == "event" or read.kind == "todo") and #(read.also or {}) or 0
    local out = { (several > 0 and several + 1 .. (read.kind == "event" and " events" or " to-dos") or KIND_LABEL[read.kind]) .. ": " .. bare_title(read, env) }
    local shown = read
    if read.kind == "todo" then
        shown = { date = read.date, time = read.time, also = read.also, repeats = read.repeats, until_day = read.until_day, no_day = read.no_day, skips = read.skips, school_days = read.school_days, school_off = read.school_off }
    elseif read.kind ~= "event" then
        shown = { date = (read.kind == "memory" or read.kind == "dinner") and read.date or nil }
        if read.kind == "dinner" and read.repeats then
            local rounds = FH.week.rounds(read, env)
            shown = { date = rounds[1], also = read.also, repeats = read.repeats, until_day = rounds[#rounds], skips = read.skips }
        end
    end
    local day = shown.date and when_text(shown, env) or read.kind == "event" and "No date yet" or nil
    if read.kind == "memory" then
        day = FH.memories.day_text(read, day)
        if read.title == "" and read.photos > 0 then
            local who = who_text(read, env)
            return FH.memories.photos_text(read, day, env.today) .. (who ~= "" and " · " .. who or "")
        end
    end
    out[#out + 1] = day
    if read.repeats and shown.date == env.today then out[#out] = "starting " .. out[#out] end
    if read.kind == "dinner" then return table.concat(out, " · ") end
    local who = who_text(read, env)
    local with = read.with and (read.kind == "event" and FH.hub.along_text or FH.hub.with_text)(read.with)
    if with and (read.turns_by or read.week_each) then with = with .. ", a week each" end
    local turn = with and read.also and read.date and A.turn_days(read, { read.date, unpack(read.also) }, env) or nil
    if turn then with = with .. ": " .. turn.said end
    local child = who == "" and not with and read.kind == "todo" and FH.hub.about_child(read.title, env.people)
    if read.with == FH.rules.ALL_OF_US then out[#out + 1] = with else out[#out + 1] = (who ~= "" and who or read.kind == "memory" and #env.people > 0 and "about all of you" or child and "for " .. child.short .. ", nobody’s job yet" or "nobody yet") .. (with and (", " .. with) or "") end
    if read.kind == "event" and read.location then out[#out + 1] = read.location end
    if read.let_go and read.repeats and not read.routine then out[#out + 1] = FH.hub.is_lift(read.title) and "over after its day, ticked or not" or "gone after a day if missed" end
    if read.since_done then out[#out + 1] = "counted from the day it was done" end
    if read.bring then out[#out + 1] = "to bring: " .. table.concat(read.bring, ", ", 2) end
    if read.event then out[#out + 1] = FH.memories.event_text(read.event) end
    return table.concat(out, " · ")
end

-- How the capture box reads a line, before it is saved.
function A.parse(ctx)
    FH.begin()
    local query, args = ctx.query or {}, {}
    for _, key in ipairs({ "text", "touched", "kind", "day", "cell", "date", "time", "time_to", "repeats", "until_day", "ends_on", "person_id", "person_ids", "photo_days", "photos", "no_event", "both", "sure", "week", "clock" }) do args[key] = U.first_value(query[key]) end
    local tax = FH.core.taxonomy()
    local env = { ctx = ctx, tax = tax, today = mah.util.today(), people = U.people(tax) }
    env.me = A.me(ctx, env.people)
    FH.asks.own_names(env)
    local good, read, line, ask = pcall(function()
        args.rows = true
        local lines = U.positive_int(args.photos) == nil and (args.day or "") == "" and lines_of(args, env)
        if lines then return { kind = "lines", title = "", hint = table.concat(lines.hints, " "), rows = lines.rows, apart = lines.apart }, lines.head .. "." end
        local r = reading(args, env)
        -- `says` takes the parts apart.
        local more = r.more
        local line = says(r, env)
        r.more = more
        local ask, weekly = FH.asks.preview(r, args, env), A.each_week(r, args)
        if weekly and not ask then ask = { text = "These are " .. (#r.also + 1) .. " single days.", choices = { { label = weekly, set = { repeats = "weekly" } } } } end
        -- Asked already, with a button.
        if ask and r.week then r.hint = nil end
        if r.kind == "event" or r.kind == "todo" then
            local second = not r.note and FH.capture.second(A.text(args.text, A.LINE_MAX), env.today)
            r.hint = FH.util.trim((r.hint or "")
                .. (second and (" “" .. second .. "” only goes along in the name. Give it a line of its own.") or "")
                .. (r.also and not r.repeats and r.date and not (weekly and ask) and (" These are " .. (#r.also + 1) .. " single days. For every week choose it under Repeats.") or "")
                .. (r.no_day and " No day is named, so it is today." or "")
                .. (r.repeats and r.until_day and r.date and r.until_day < r.date and not tostring(r.hint):find("before it begins", 1, true) and " It would end before it begins. Check the days." or "")
                .. FH.hub.clash_text(env, r))
        end
        if r.kind == "dinner" and not r.stop then r.hint = FH.asks.taken(r, env) end
        r.hint = FH.util.trim((r.hint or "") .. " " .. FH.memories.photo_hint(r.kind, FH.memories.photo_count(args)))
        return r, line, ask
    end)
    if not good then
        if type(read) ~= "table" then mah.log("error", "family-hub could not read a line", { error = tostring(read) }) end
        return answer(ctx, 400, { ok = false, error = type(read) == "table" and read.user or "That could not be read." })
    end
    -- What is only guessed is asked before it is saved: the other thing it may be.
    local other = (read.kind == "note" and read.guess) and "todo" or read.kind == "todo" and read.states and "note" or read.kind == "todo" and (read.unsure or read.may_be_past) and "memory" or read.kind == "memory" and read.guess and not read.sure and "todo" or read.kind == "gift_idea" and read.wished and "todo" or read.may_be_gift and "gift_idea" or read.dish and "dinner" or read.books and "event" or (read.thing or read.short) and "shopping" or ""
    if tostring(args.touched or ""):find("kind", 1, true) then other = "" end
    -- "Friday" is a day and says nothing yet.
    if read.kind == "todo" and read.thing and FH.when.WEEKDAYS[read.title:lower():gsub("%p+$", "")] then other = "event" end
    -- A fact and a wish said in so many words are what they are, whatever else is offered.
    local lower = tostring(args.text):lower()
    local plain = read.kind == "note" or read.kind == "gift_idea" and (lower:find("%swould%s") or lower:find("%swants?%s") or lower:find("%swish") or lower:find("%sdream"))
    -- "Tax return", "present for Emil": the job is by far the likelier one, and the other kind stays marked.
    if read.kind == "todo" and (other == "gift_idea" or other == "shopping" and read.title:find("%S%s+%S")) then plain = true end
    if other ~= "" and not plain and not U.positive_int(args.photos) then line = "Not sure: " .. line end
    local ticked = {}
    for i, p in ipairs(read.about or {}) do ticked[i] = U.int(p.id) end
    ctx.json({
        ok = true, kind = read.kind, other = other, near = read.dish and "dinner" or read.books and "event" or (read.short or read.may_buy) and "shopping" or "", ask = ask, title = read.title, date = read.date or "", time = read.time or "", time_to = read.time_to or "",
        unread = read.unread or "", repeats = read.repeats == "weekdays" and read.school_days and A.SCHOOL_DAYS or read.repeats or "", until_day = read.until_day or "", ends_on = read.kind == "event" and read.ends_on or "", person_id = read.with == FH.rules.ALL_OF_US and "all" or read.person_id and U.int(read.person_id) or "",
        says = line, hint = read.hint or "", rows = read.rows, apart = read.apart or "", person_ids = table.concat(ticked, ","), said_day = read.said_day or "", left_out = read.left_out or "", day = read.day or "", day_from = read.day_from or "", day_words = read.day_words or "", said = read.said or "",
        event = (read.event or read.no_event or {}).title or "", event_id = (read.event or read.no_event) and U.int((read.event or read.no_event).id) or nil, event_off = read.no_event and true or nil,
    })
end

function A.register()
    mah.api("POST", "api/do", A.run)
    mah.api("GET", "api/parse", A.parse)
    mah.api("GET", "api/version", function(ctx)
        FH.begin()
        ctx.json({ version = A.version() })
    end)
end
