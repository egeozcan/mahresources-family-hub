-- RULES: the one source of truth for every "coming up / needs attention" date.
-- The hub sections, the list-header overviews and the saved-query texts are all
-- generated from this table, so they cannot drift apart.
--
-- MRQL on meta date strings has two traps: `meta.d < "X"` also matches "" (empty
-- sorts lowest), and a value like 2026-12-20T10:00 falls outside
-- `<= "2026-12-20"`. Every date predicate is therefore
--     meta.x != "" AND meta.x >= "<from>" AND meta.x < "<to, exclusive>"
-- with the quoted ISO literals computed in Lua (FH.dates.lit). A missing key is
-- NULL, which the guard also drops.

FH.rules = FH.rules or {}
FH.RULES = {}

-- A contract with no status counts as active. A plain `!=` would drop NULLs.
FH.rules.CONTRACT_ACTIVE = '(meta.status IS NULL OR meta.status = "" OR meta.status = "active")'
-- A project with no status is still open.
FH.rules.PROJECT_OPEN = '(meta.status IS NULL OR meta.status != "done")'

-- A to-do with no status is still open.
FH.rules.TODO_OPEN = '(meta.status IS NULL OR meta.status != "done")'

-- How often an event comes back, or nil. Events written before 0.2 carry a
-- `yearly` checkbox; setup rewrites it to `repeats`, and until then it counts.
function FH.rules.event_repeats(meta)
    if type(meta.repeats) == "string" and meta.repeats ~= "" then return meta.repeats end
    if meta.yearly == true or meta.yearly == "true" then return "yearly" end
    return nil
end

-- The series behind a repeating to-do: the date its rounds are counted from, and the
-- date of the round that is due. They differ from `due` when that round was moved
-- (`moved` = "2026-12-22 > 2026-12-24"), and when the count started on a day that a
-- shorter month lacks (`repeat_from` = "2026-12-31" with `due` 2027-02-28). A due date
-- somebody edited by hand fits neither, and starts the series anew.
function FH.rules.todo_series(meta)
    local D = FH.dates
    local due = D.parse(meta.due) and meta.due:sub(1, 10) or nil
    if not due then return nil, nil end
    local from, to = tostring(meta.moved or ""):match("^(%S+) > (%S+)$")
    local round = to == due and D.parse(from) and from or due
    local anchor = D.parse(meta.repeat_from) and D.diff(meta.repeat_from, round) > 0
        and D.next_repeat(meta.repeat_from, meta.repeats, round) == round and meta.repeat_from or round
    return anchor, round
end

-- What a repeating to-do keeps of the rounds that were done, the latest first:
-- "2026-12-22 > 2026-12-23 Lena Example, 2026-12-15 Jonas Example". The day after ">" is
-- there when it was done on another day than it was due.
FH.rules.ROUNDS = 100
local D = FH.dates
function FH.rules.round_text(due, done, who)
    return due .. (done ~= due and (" > " .. done) or "") .. (who and (" " .. who:gsub(",", " ")) or "")
end
function FH.rules.rounds(meta)
    local out = {}
    for one in (type(meta.rounds) == "string" and meta.rounds or ""):gmatch("[^,]+") do
        local due, rest = one:match("^%s*(%d%d%d%d%-%d%d%-%d%d)(.*)$")
        if D.parse(due) then
            local done, who = rest:match("^ > (%d%d%d%d%-%d%d%-%d%d)(.*)$")
            who = FH.util.trim(done and who or rest)
            out[#out + 1] = { due = due, done = D.parse(done) and done or due, who = who ~= "" and who or nil }
        end
    end
    return out
end

-- The people named in an event's "With" field, as the ids of `people` ({ { id, name } }).
FH.rules.TURNS = "in turns with "
FH.rules.ALL_OF_US = "all of us"
function FH.rules.company(with, people)
    local out = {}
    if type(with) ~= "string" or with == "" or with:sub(1, #FH.rules.TURNS) == FH.rules.TURNS then return out end
    local text = " " .. with:lower():gsub("[,;&/]+", " ") .. " "
    for _, p in ipairs(people) do
        local first = tostring(p.name):lower():match("^%S+")
        if first and text:find(" " .. first .. " ", 1, true) then out[#out + 1] = p.id end
    end
    return out
end

-- How many turns lie after `from` up to `to`. A round that was skipped or given away was
-- somebody's all the same: whoever has the others keeps them.
-- With `turns_by` "week" what comes several times a week changes hands on Mondays: "one week Lena, one week Theo".
local OFTEN = { daily = true, weekdays = true, other_day = true, third_day = true, four_day = true, five_day = true, six_day = true }
function FH.rules.by_week(meta) return meta.turns_by == "week" and OFTEN[meta.repeats or ""] or false end
local function weeks_between(from, to) return math.floor(D.diff(D.week_start(from), D.week_start(to)) / 7) end
function FH.rules.turns_between(meta, first, from, to)
    if FH.rules.by_week(meta) then return weeks_between(from, to) end
    return #D.occurrences(first, meta.repeats, D.add(from, 1), D.add(to, 1), nil, meta.repeats_until)
end

-- Who has the round `k` rounds after one of `holder`'s when they take turns ("in turns with
-- Lena"), and what stands under With then. nil for everything else.
function FH.rules.turn(with, holder, people, k)
    if type(with) ~= "string" or with:sub(1, #FH.rules.TURNS) ~= FH.rules.TURNS then return nil end
    local order = {}
    for _, p in ipairs(people) do if p.id == holder then order[1] = p end end
    if not order[1] then return nil end
    for name in with:sub(#FH.rules.TURNS + 1):gmatch("[^,]+") do
        name = FH.util.trim(name):lower()
        for _, p in ipairs(people) do
            if name ~= "" and tostring(p.name):lower():match("^%S+") == name then order[#order + 1] = p end
        end
    end
    if #order < 2 then return nil end
    k = (k % #order + #order) % #order
    local others = {}
    for n = 1, #order - 1 do others[n] = tostring(order[(k + n) % #order + 1].name):match("^%S+") end
    return order[k % #order + 1].id, FH.rules.TURNS .. table.concat(others, ", ")
end

-- What takes place stays whose it is, and whoever goes along may take turns: "in turns with Mira,
-- Jonas" on an event that repeats names all of them, the first one for its first date. An event is
-- not ticked, so whose turn a later round is follows from the count of rounds since then.
function FH.rules.rounds_since(meta, date)
    local freq, first = FH.rules.event_repeats(meta), D.parse(meta.date) and meta.date:sub(1, 10) or nil
    if not freq or not first or not D.parse(date) then return nil end
    if meta.turns_by == "week" and OFTEN[freq] then return weeks_between(first, date) end
    local step, days = D.REPEAT_DAYS[freq], D.diff(first, date)
    if step then return math.floor(days / step) end
    -- Five in every week, and the rest one by one.
    local weeks = freq == "weekdays" and math.max(0, math.floor(days / 7)) or 0
    first = D.add(first, 7 * weeks)
    return 5 * weeks + #D.occurrences(first, freq, D.add(first, 1), D.add(date, 1))
end

-- Who is next after `k` turns, and the list as it goes on from there. nil without two of them.
function FH.rules.turned(with, k)
    local names, out = {}, {}
    if type(with) ~= "string" or with:sub(1, #FH.rules.TURNS) ~= FH.rules.TURNS or not k then return nil end
    for name in with:sub(#FH.rules.TURNS + 1):gmatch("[^,]+") do names[#names + 1] = FH.util.trim(name) end
    if #names < 2 then return nil end
    for i = 1, #names do out[i] = names[(k + i - 1) % #names + 1] end
    return out[1], FH.rules.TURNS .. table.concat(out, ", ")
end

-- What comes every day waits until midnight and no longer: yesterday's table was laid or it was not. So a round of an
-- earlier day that nobody ticked is over, and the one of today is there, for whoever's turn today is. That is
-- worked out here whenever a to-do is read, and nothing is written for it. Returns the row as it stands
-- `today`, or the row itself when nothing has lapsed. `lapsed` in the copy keeps what is written down:
-- { due, owner, missed }, with the last round that was missed, unless that is a week ago already. After the last
-- of its rounds it is over: its status is "done" then. `people` ({ { id, name } }, or a function that
-- returns them) are only asked for where they take turns.
FH.rules.EVERY_DAY = { daily = true, weekdays = true }
-- The same, a day later, for what is let go when it is missed (let_go): the climbing bag of last Tuesday helps nobody
-- any more. And what somebody did for a family that was away is over with the trip (over_after).
-- Where nobody has said it (let_go is nil), the name of the chore does.
function FH.rules.lets_go(meta, name)
    if (meta.repeats or "") == "" or meta.let_go == false then return false end
    return meta.let_go == true or (meta.bins_of or FH.capture.no_use_later(name)) and not (FH.hub.DAILY[meta.repeats] or meta.round_of) or false
end
function FH.rules.passes(meta, name) return FH.rules.EVERY_DAY[meta.repeats or ""] or FH.rules.lets_go(meta, name) end
-- Whether such a to-do was there on a day, however long ago (counted from that Monday).
function FH.rules.was_on(meta, iso)
    if FH.rules.EVERY_DAY[meta.repeats or ""] then return D.next_round(D.week_start(iso), meta.repeats, iso, meta.skips) == iso end
    local _, round = FH.rules.todo_series(meta)
    return round ~= nil and iso <= round and D.next_repeat(iso, meta.repeats, round) == round and not tostring(meta.skips):find(iso, 1, true)
end

-- Whose something is as a whole, to compare: of what goes in turns everybody who takes them, whoever has it now, and of
-- a round that somebody has this once whoever has the others. "Lena and Theo in turns every Mon, Wed and Fri" is Lena's on
-- Monday and Theo's on Wednesday, and one chore. (An event stays whose it is, whoever takes turns going along.)
function FH.rules.whose(meta, owner, people)
    local id, turns = owner or 0, type(meta.with) == "string" and meta.with:sub(1, #FH.rules.TURNS) == FH.rules.TURNS
    if meta.date then return tostring(id) end
    -- (Two of them on two days have a day each, and it is one chore.)
    if type(meta.shares) == "string" and meta.shares ~= "" then return "shares " .. meta.shares end
    if not turns and (meta.usually or "") == "" then return tostring(id) end
    people = type(people) == "function" and people() or people or {}
    if meta.usually == "Everyone" then id = 0 end
    for _, p in ipairs((meta.usually or "") ~= "" and people or {}) do if p.name == meta.usually then id = p.id end end
    if not turns then return tostring(id) end
    local all = { tostring(id) }
    for name in meta.with:sub(#FH.rules.TURNS + 1):gmatch("[^,]+") do
        name = FH.util.trim(name):lower()
        for _, p in ipairs(people) do if tostring(p.name):lower():match("^%S+") == name then all[#all + 1] = tostring(p.id) end end
    end
    table.sort(all)
    return "turns " .. table.concat(all, " ")
end

-- What goes in turns, or was given to somebody for one time, and has its own days: when the next one has come, it is
-- whose it is then, as the days before have said all along, whether or not the last one was ticked. Returns the round that counts now and
-- the last one before it, or nil. What is counted from the day it was done waits for whoever has it.
local COUNTED = { other_day = true, third_day = true, four_day = true, five_day = true, six_day = true }
function FH.rules.changes_hands(meta) return type(meta.with) == "string" and meta.with:sub(1, #FH.rules.TURNS) == FH.rules.TURNS or (meta.usually or "") ~= "" end
function FH.rules.turned_over(meta, today)
    local hands = FH.rules.changes_hands(meta)
    if not hands and (meta.given or "") == "" or COUNTED[meta.repeats or ""] or meta.from_done or (meta.repeats or "") == "" then return nil end
    local anchor, round = FH.rules.todo_series(meta)
    if not anchor then return nil end
    local now, before = nil, round
    -- A round that somebody else had, or that was on another day, is an entry of its own. Once its day has come,
    -- what was before it is over just the same (meta.given, "2027-04-11 > 2027-04-13").
    local given = nil
    for iso, on in tostring(meta.given or ""):gmatch("(%d%d%d%d%-%d%d%-%d%d) > (%d%d%d%d%-%d%d%-%d%d)") do
        if iso > round and on <= today and tostring(meta.skips):find(iso, 1, true) and not (given and given > iso) then given = iso end
    end
    if not hands then return given, given and before end
    for _, iso in ipairs(D.occurrences(anchor, meta.repeats, D.add(round, 1), D.add(today, 1), meta.skips, meta.repeats_until)) do
        if now then before = now end
        now = iso
    end
    if given and not (now and now > given) then return given, now or before end
    return now, before
end

-- Whose the round `nxt` is, written into a copy of the row whose round was `round`.
local function handed_on(copy, now, meta, round, nxt, people)
    local usually, turns = (meta.usually or "") ~= "", type(meta.with) == "string" and meta.with:sub(1, #FH.rules.TURNS) == FH.rules.TURNS
    if usually or turns then
        people = type(people) == "function" and people() or people or {}
        -- Whoever had that one round instead has no other.
        if usually then
            now.usually = nil
            if meta.usually == "Everyone" then copy.ownerId = nil end
            for _, p in ipairs(people) do if p.name == meta.usually then copy.ownerId = p.id end end
        end
        local id, with = FH.rules.turn(meta.with, copy.ownerId, people, FH.rules.by_week(meta) and weeks_between(round, nxt) or FH.rules.rounds_since({ repeats = meta.repeats, date = round }, nxt))
        if id then copy.ownerId, now.with = id, with end
    end
end

function FH.rules.as_of(row, today, people)
    local meta = row.meta
    if type(meta) ~= "table" or meta.status == "done" or not D.parse(meta.due) or meta.due:sub(1, 10) >= today then return row end
    local over = D.parse(meta.over_after) and meta.over_after:sub(1, 10) < today
    local passes = FH.rules.passes(meta, row.name)
    local over_to, before = nil, nil
    if not over and not passes then
        over_to, before = FH.rules.turned_over(meta, today)
        if not over_to then return row end
    end
    -- The bag of Monday evening may still be packed on Tuesday morning.
    -- Whoever was picked up yesterday is at home, and nobody ticks that off.
    local lift = meta.let_go == true and FH.hub.is_lift(row.name) or FH.capture.is_run(row.name)
    local from = not FH.rules.EVERY_DAY[meta.repeats or ""] and not over and not lift and D.add(today, -1) or today
    if over_to then from = over_to end
    if meta.due:sub(1, 10) >= from then return row end
    local now, copy, due = {}, {}, meta.due:sub(1, 10)
    for k, v in pairs(meta) do now[k] = v end
    for k, v in pairs(row) do copy[k] = v end
    copy.meta, copy.lapsed = now, { due = due, owner = row.ownerId }
    local anchor, round = FH.rules.todo_series(meta)
    local nxt = not over and D.next_round(anchor, meta.repeats, from, meta.skips, meta.repeats_until) or nil
    if not nxt then
        now.status = "done"
        return copy
    end
    for i = 1, D.diff(due, today) <= 7 and not lift and 7 or 0 do
        local iso = D.add(today, -i)
        if not copy.lapsed.missed and iso >= due and iso < nxt and FH.rules.was_on(meta, iso) then copy.lapsed.missed = iso end
    end
    if over_to then copy.lapsed.missed, copy.lapsed.turn = before, true end
    now.due, now.moved, now.repeat_from = nxt, nil, nil
    handed_on(copy, now, meta, round, nxt, people)
    return copy
end

-- "Take out the trash on Mondays and Thursdays" is an entry for each day and one chore: on Thursday nobody takes out
-- Monday's any more, and on Friday Thursday's is the one that is late. Of the rows of one name, hour and person that come
-- every week on different days, the last one that has come stays, and the others are at their next day. What was
-- ticked on a day covers all that were due before it. Changes `rows` in place, with copies.
function FH.rules.one_of_days(rows, today, people)
    local groups, order = {}, {}
    for i, row in ipairs(rows) do
        local meta = type(row.meta) == "table" and row.meta or {}
        if meta.repeats == "weekly" and meta.status ~= "done" and D.parse(meta.due) and not meta.round_of and not meta.from_done then
            local key = (row.name or "") .. "\0" .. FH.rules.whose(meta, row.ownerId, people) .. "\0" .. (meta.time or "")
            if not groups[key] then groups[key], order[#order + 1] = {}, key end
            local anchor = FH.rules.todo_series(meta)
            table.insert(groups[key], { at = i, row = row, meta = meta, anchor = anchor, due = meta.due:sub(1, 10), day = D.weekday(anchor) })
        end
    end
    for _, key in ipairs(order) do
        local group, last, days, n, ticked = groups[key], nil, {}, 0, ""
        for _, one in ipairs(group) do
            if not days[one.day] then days[one.day], n = true, n + 1 end
            local on = one.due
            if on <= today then
                local all = D.occurrences(one.anchor, "weekly", D.add(on, 1), D.add(today, 1), one.meta.skips, one.meta.repeats_until)
                on = all[#all] or on
                one.now = on
            else on = nil end
            local did = D.parse(one.meta.done_on) and one.meta.done_on:sub(1, 10) or nil
            if did and not (last and last >= did) then last = did end
            if did and did > ticked then ticked = did end
            if on and not (last and last >= on) then last = on end
        end
        -- (Two at the same weekday are two chores.)
        for _, one in ipairs(last and n > 1 and n == #group and group or {}) do
            local due = one.now
            if due and due < last then due = D.next_round(one.anchor, "weekly", D.add(last, 1), one.meta.skips, one.meta.repeats_until) end
            if due and due ~= one.due then
                local copy, now = {}, {}
                for k, v in pairs(one.row) do copy[k] = v end
                for k, v in pairs(one.meta) do now[k] = v end
                now.due, now.moved = due, nil
                handed_on(copy, now, one.meta, select(2, FH.rules.todo_series(one.meta)), due, people)
                copy.meta, copy.lapsed = now, one.row.lapsed or { due = one.due, owner = one.row.ownerId, missed = one.now ~= due and one.now or nil }
                rows[one.at] = copy
            end
            local lapsed = rows[one.at].lapsed
            if lapsed and lapsed.missed and lapsed.missed <= ticked then lapsed.missed = nil end
        end
    end
end

-- Mira's one time of cleaning the bathroom was never ticked, and since then it was Lena's turn: that is one chore, and
-- not late twice. The bill that was put off is still to be paid. Changes `rows` in place, with copies.
-- It is the same with what was changed from some day on: once that day has come, the part before it is over.
function FH.rules.come_round(rows, today)
    local series, parts = {}, {}
    for _, row in ipairs(rows) do if type(row.meta) == "table" and (row.meta.repeats or "") ~= "" then series[FH.ui.int(row.id)] = row end end
    for _, row in ipairs(rows) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local begins = meta.series and not meta.round_of and (meta.repeats or "") ~= "" and FH.rules.todo_series(meta) or nil
        if begins and begins <= today and not (parts[meta.series] and parts[meta.series] >= begins) then parts[meta.series] = begins end
    end
    for i, row in ipairs(rows) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local ended = meta.series and not meta.round_of and (meta.repeats or "") ~= "" and meta.status ~= "done" and D.parse(meta.repeats_until) and D.parse(meta.due) and meta.due:sub(1, 10) < today
        if ended and parts[meta.series] and parts[meta.series] > meta.repeats_until:sub(1, 10) and not FH.capture.has_its_day(row.name) then
            local copy, now = {}, {}
            for k, v in pairs(row) do copy[k] = v end
            for k, v in pairs(meta) do now[k] = v end
            now.status, copy.meta = "done", now
            rows[i] = copy
        end
        local due = meta.round_of and (meta.repeats or "") == "" and meta.status ~= "done" and D.parse(meta.due) and meta.due:sub(1, 10) or nil
        local whole = due and due < today and series[FH.ui.int(meta.round_of)]
        if whole and not whole.meta.from_done and not COUNTED[whole.meta.repeats] and not FH.capture.has_its_day(row.name) then
            local since = D.parse(whole.meta.done_on) and whole.meta.done_on:sub(1, 10) > due
            for iso in tostring(whole.meta.skips or ""):gmatch("%d%d%d%d%-%d%d%-%d%d") do if iso > due and iso <= today then since = true end end
            local anchor = FH.rules.todo_series(whole.meta)
            if since or anchor and #D.occurrences(anchor, whole.meta.repeats, D.add(due, 1), D.add(today, 1), whole.meta.skips, whole.meta.repeats_until) > 0 then
                local copy, now = {}, {}
                for k, v in pairs(row) do copy[k] = v end
                for k, v in pairs(meta) do now[k] = v end
                now.status, copy.meta = "done", now
                rows[i] = copy
            end
        end
    end
end

function FH.rules.goes_along(meta, date) return FH.rules.turned(meta.with, FH.rules.rounds_since(meta, date)) end

-- Rule fields:
--   id, carrier        stable id; carrier key from FH.carrier
--   source             "meta" (a meta key in `field`) or "start_date" (the
--                      note's native StartDate)
--   field              meta key (source = "meta")
--   label              short human name of the date, for section rows
--   ahead_days         Coming up window, in days from today
--   attention          nil, or { back_days = n|nil, label = "..." }: dates that
--                      have passed belong under Needs attention; back_days limits
--                      how far back (nil = no limit)
--   filter             extra MRQL conjunct, or nil
--   recurring          "birthday" or "event": next occurrence is computed in
--                      Lua from rows fetched whole, so no window query exists
--   saved              key of the saved query generated from this rule, or nil
--   overview_only      true for a rule only the list-header overview reads: the
--                      hub has no section for it (the hub stays at 26 queries)
--   fold_into          id of another rule of the same carrier and filter whose
--                      overview query also fetches this rule's rows, so the two
--                      cost one query together (see FH.rules.folded_query)
local function rule(r)
    FH.RULES[#FH.RULES + 1] = r
end

rule({ id = "person_birthday", carrier = "person", source = "meta", field = "birthday",
    label = "Birthday", ahead_days = 60, recurring = "birthday" })
rule({ id = "event_date", carrier = "event", source = "meta", field = "date",
    label = "Event", ahead_days = 60, recurring = "event" })
rule({ id = "todo_due", carrier = "todo", source = "meta", field = "due",
    label = "Due", ahead_days = 60,
    attention = { label = "To-do overdue" }, filter = FH.rules.TODO_OPEN, saved = "todos_open" })
rule({ id = "trip_start", carrier = "trip", source = "meta", field = "starts_on",
    label = "Trip starts", ahead_days = 60, saved = "trips_start" })
rule({ id = "contract_cancel_by", carrier = "contract", source = "meta", field = "cancel_by",
    label = "Cancel by", ahead_days = 60,
    attention = { back_days = 30, label = "Cancel-by date passed" },
    filter = FH.rules.CONTRACT_ACTIVE, saved = "contracts_cancel_by" })
rule({ id = "vehicle_inspection", carrier = "vehicle", source = "meta", field = "next_inspection",
    label = "Inspection", ahead_days = 60,
    attention = { label = "Inspection overdue" }, saved = "vehicles_inspection" })
rule({ id = "vehicle_service", carrier = "vehicle", source = "meta", field = "next_service",
    label = "Service", ahead_days = 60,
    attention = { label = "Service overdue" } })
rule({ id = "project_due", carrier = "project", source = "meta", field = "due",
    label = "Due", ahead_days = 60,
    attention = { label = "Project overdue" }, filter = FH.rules.PROJECT_OPEN })
rule({ id = "id_expiry", carrier = "id_document", source = "meta", field = "expires_on",
    label = "Expires", ahead_days = 180,
    attention = { label = "Expired" }, saved = "id_documents_expiry" })
rule({ id = "warranty_end", carrier = "receipt", source = "meta", field = "warranty_until",
    label = "Warranty ends", ahead_days = 90, saved = "receipts_warranty" })
rule({ id = "visit_follow_up", carrier = "visit_log", source = "meta", field = "follow_up",
    label = "Follow-up", ahead_days = 60,
    attention = { label = "Follow-up passed" } })
rule({ id = "itinerary_start", carrier = "itinerary", source = "start_date",
    label = "Itinerary starts", ahead_days = 60 })
-- Overview-only rules: the list headers show them, the hub does not.
rule({ id = "contract_renewal", carrier = "contract", source = "meta", field = "renews_on",
    label = "Renews", ahead_days = 60, filter = FH.rules.CONTRACT_ACTIVE,
    overview_only = true, fold_into = "contract_cancel_by" })
rule({ id = "medical_next_due", carrier = "medical_record", source = "meta", field = "next_due",
    label = "Next due", ahead_days = 60,
    attention = { back_days = 90, label = "Follow-up overdue" }, overview_only = true })

function FH.rules.get(id)
    for _, r in ipairs(FH.RULES) do
        if r.id == id then return r end
    end
    return nil
end

-- All rules of one carrier, in table order.
function FH.rules.for_carrier(key)
    local out = {}
    for _, r in ipairs(FH.RULES) do
        if r.carrier == key then out[#out + 1] = r end
    end
    return out
end

local function int(n)
    return string.format("%d", n)
end

-- "type = group AND category = 5": the entity-type and carrier prefix of every
-- query. `tax` is the cfg_taxonomy table. Returns nil when the carrier has no id
-- yet (setup has not run).
function FH.rules.entity_clause(carrier_key, tax)
    local spec = FH.carrier[carrier_key]
    local id = FH.core.carrier_id(tax, carrier_key)
    if not spec or not id then return nil end
    if spec.kind == "group" then return "type = group AND category = " .. int(id) end
    if spec.kind == "note" then return "type = note AND noteType = " .. int(id) end
    return "type = resource AND category = " .. int(id)
end

-- The MRQL operand that reads a rule's date.
local function date_operand(r)
    if r.source == "start_date" then return "startDate" end
    return "meta." .. r.field
end

-- The text of a rule's date predicate. With `from` and `to_exclusive` (ISO
-- strings) it is a window; with either nil that side is open. The empty-string
-- guard applies to meta dates only: a native StartDate is a real datetime or
-- NULL, and NULL fails every comparison.
local function date_clause(r, from, to_exclusive)
    local op = date_operand(r)
    local parts = {}
    if r.source == "meta" then parts[#parts + 1] = op .. ' != ""' end
    if from then
        local lit = FH.dates.lit(from)
        if not lit then error("bad window start: " .. tostring(from)) end
        parts[#parts + 1] = op .. " >= " .. lit
    end
    if to_exclusive then
        local lit = FH.dates.lit(to_exclusive)
        if not lit then error("bad window end: " .. tostring(to_exclusive)) end
        parts[#parts + 1] = op .. " < " .. lit
    end
    if r.source ~= "meta" and #parts == 0 then parts[1] = op .. " IS NOT NULL" end
    return table.concat(parts, " AND ")
end

local function compose(r, tax, from, to_exclusive, order)
    local head = FH.rules.entity_clause(r.carrier, tax)
    if not head then return nil end
    local parts = { head }
    if r.filter then parts[#parts + 1] = r.filter end
    parts[#parts + 1] = date_clause(r, from, to_exclusive)
    return table.concat(parts, " AND ") .. " ORDER BY " .. date_operand(r) .. " " .. (order or "ASC")
end

-- Items of the rule whose date falls in [from, to_exclusive), soonest first.
function FH.rules.window_query(r, tax, from, to_exclusive)
    return compose(r, tax, from, to_exclusive)
end

-- Items of the rule due in its Coming up window starting today.
function FH.rules.coming_up_query(r, tax, today)
    local from, to = FH.dates.window(today, r.ahead_days)
    return compose(r, tax, from, to)
end

-- The earliest date a rule's overdue reach includes, as an ISO string, or nil
-- when the reach is unbounded (an attention rule with no back_days). A rule with
-- no attention behavior reaches back no further than today. The hub, the
-- overdue query and the list overviews all read the reach from here.
function FH.rules.reach_from(r, today)
    if not r.attention then return today end
    if r.attention.back_days == nil then return nil end
    return FH.dates.add(today, -r.attention.back_days)
end

-- True when `date` (ISO) lies in the rule's overview window: from its overdue
-- reach (or today) up to, not including, today plus ahead_days.
function FH.rules.in_window(r, date, today)
    local from = FH.rules.reach_from(r, today)
    if from and date < from then return false end
    return date < FH.dates.add(today, r.ahead_days)
end

-- The rules whose rows one query fetches: the host rule, then every rule folded
-- into it, in table order.
function FH.rules.fold_group(host)
    local group = { host }
    for _, r in ipairs(FH.RULES) do
        if r.fold_into == host.id then group[#group + 1] = r end
    end
    return group
end

-- One query for a group of rules (FH.rules.fold_group) of the same carrier and
-- filter: items that fall in the overview window of ANY of them. The caller sorts
-- the rows into the rules' own sections with FH.rules.in_window. nil before setup.
function FH.rules.folded_query(group, tax, today)
    local head = FH.rules.entity_clause(group[1].carrier, tax)
    if not head then return nil end
    local parts = { head }
    if group[1].filter then parts[#parts + 1] = group[1].filter end
    local alts = {}
    for _, r in ipairs(group) do
        if r.carrier ~= group[1].carrier or r.filter ~= group[1].filter then
            error("folded rules must share a carrier and a filter: " .. r.id)
        end
        alts[#alts + 1] = "(" .. date_clause(r, FH.rules.reach_from(r, today), FH.dates.add(today, r.ahead_days)) .. ")"
    end
    parts[#parts + 1] = "(" .. table.concat(alts, " OR ") .. ")"
    return table.concat(parts, " AND ") .. " ORDER BY name ASC"
end

-- Items whose date has passed, within the rule's attention reach, most overdue
-- first. nil for a rule with no attention behavior.
function FH.rules.overdue_query(r, tax, today)
    if not r.attention then return nil end
    return compose(r, tax, FH.rules.reach_from(r, today), today)
end

-- Every item with a date, soonest first: the text of the rule's saved query.
function FH.rules.all_query(r, tax)
    return compose(r, tax, nil, nil)
end

-- A carrier fetched whole, for the rules whose next occurrence Lua computes.
function FH.rules.fetch_all_query(r, tax)
    local head = FH.rules.entity_clause(r.carrier, tax)
    if not head then return nil end
    return head .. " ORDER BY name ASC"
end

-- ---------------------------------------------------------------------------
-- Saved queries. Names are prefixed "Family: ". None takes params: an unquoted
-- ISO date param is coerced to a date and silently matches no meta string.
-- A saved query names exactly one entity type, because MRQL needs one.
-- ---------------------------------------------------------------------------

FH.SAVED_PREFIX = "Family: "

FH.SAVED_QUERIES = {
    { key = "todos_open", name = "Open to-dos by due date", rule = "todo_due",
        description = "To-dos that are not done and have a due date, soonest first." },
    { key = "contracts_cancel_by", name = "Contracts by cancel-by date", rule = "contract_cancel_by",
        description = "Active contracts that have a cancel-by date, soonest first." },
    { key = "id_documents_expiry", name = "ID documents by expiry", rule = "id_expiry",
        description = "ID documents that have an expiry date, soonest first." },
    { key = "receipts_warranty", name = "Receipts by warranty end", rule = "warranty_end",
        description = "Receipts that have a warranty end date, soonest first." },
    { key = "vehicles_inspection", name = "Vehicles by next inspection", rule = "vehicle_inspection",
        description = "Vehicles that have a next-inspection date, soonest first." },
    { key = "trips_start", name = "Trips by start date", rule = "trip_start",
        description = "Trips that have a start date, soonest first." },
    { key = "to_file_resources", name = "Things to file: resources", entity = "resource", tag = "to-file",
        description = "Resources tagged to-file." },
    { key = "to_file_notes", name = "Things to file: notes", entity = "note", tag = "to-file",
        description = "Notes tagged to-file." },
    { key = "tax_resources", name = "Tax documents: resources", entity = "resource", tag = "tax",
        description = "Resources tagged tax." },
}

function FH.rules.saved_name(def)
    return FH.SAVED_PREFIX .. def.name
end

-- The MRQL text of a saved query, or nil when the carrier it needs has no id yet.
function FH.rules.saved_text(def, tax)
    if def.rule then
        return FH.rules.all_query(FH.rules.get(def.rule), tax)
    end
    return "type = " .. def.entity .. ' AND tags = "' .. def.tag .. '" ORDER BY created DESC'
end
