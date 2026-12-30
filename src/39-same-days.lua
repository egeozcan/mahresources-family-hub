-- FH.asks, three more things a line can mean about what is there already: "Jonas night shift 26-28 Dec" while his
-- night shifts are there, "Lake holiday 22 January" while the trip is, and "delete haircut". "At 15:00 not 16:00" and
-- "Jonas swapped, works Saturday instead of Sunday" go the way of the words that everything else knows.
local K, C, A, D = FH.asks, FH.capture, FH.actions, FH.dates
local move, cancelled, untimed, untimed_text = K.move, K.cancelled, K.untimed, K.untimed_text

local function plainly(text)
    local out = C.not_that(tostring(text)):gsub("^(%S+)%s+swapped[^,;:]*[,;:]%s*(works%s)", "%1 %2")
    return out
end

function K.move(text, env, day, office, this_week)
    return move(plainly(text), env, day, office, this_week)
end

-- "Delete haircut" is that it is off, where there is one. Where there is none it is something to do.
function K.cancelled(read, env, text)
    local there = cancelled(read, env, text)
    local what = not there and read.kind == "todo" and tostring(text):match("^%s*[dD]elete%s+(.+)$") or not there and read.kind == "todo" and tostring(text):match("^%s*[rR]emove%s+(.+)$") or nil
    if not what or #what > 80 or what:find("%sfrom%s") then return there end
    local line = what:gsub("^[tT]he%s+", ""):gsub("^[mM]y%s+", ""):gsub("[%s%.!]+$", "") .. " cancelled"
    return cancelled(C.parse(line, { today = env.today, people = env.people, me = env.me }), env, line)
end

-- The event of several days that this one is, day for day or a day of it; or the trip of that name.
local TRIP = FH.when.set_of("holiday holidays trip weekend camping vacation urlaub")
local function of_several(read, env, id)
    if read.kind ~= "event" or not read.date or read.time or read.date < env.today or read.also or read.more or read.repeats or read.cannot or read.moves then return nil end
    local trips = false
    for _, word in ipairs(FH.when.words_of(read.title)) do trips = trips or TRIP[word.key] or false end
    local head = trips and FH.rules.entity_clause("trip", env.tax)
    if head then
        for _, row in ipairs(mah.db.mrql_query(head .. " AND meta.ends_on >= " .. D.lit(read.date) .. " AND name ~ " .. FH.week.quoted(read.title), { limit = 20, scope = "global" }).items or {}) do
            local from, to = D.parse(row.meta.starts_on) and row.meta.starts_on, D.parse(row.meta.ends_on) and row.meta.ends_on
            if from and to and from <= read.date and A.bare_words(row.name) == A.bare_words(read.title) then return { id = row.id, title = row.name, from = from, to = to } end
        end
    end
    if not read.ends_on then return nil end
    local whose, shift = FH.hub.person_in(env, read.person_id), nil
    if whose then shift = K.shift_kind(read.title, env.people, read.event_kind == "shift") end
    local words = K.words_for(read.title, env.people)
    if #words == 0 and not shift then return nil end
    local named = whose and { whose } or {}
    local all, theirs = K.find(shift and { "" } or words, named, env, read.date, D.add(read.date, 1), nil, true)
    for _, one in ipairs(theirs and all or {}) do
        local item = one.item
        local same = shift and item.owner_id == whose.id and K.shift_kind(item.title, env.people, item.shift) == shift
            or table.concat(K.words_for(item.title, env.people), " ") == table.concat(words, " ")
        if same and item.rule == "event_date" and item.id ~= id and item.id ~= env.gone and item.last and item.last >= read.ends_on then
            return { id = item.id, title = item.title, from = item.first or item.date, to = item.last }
        end
    end
    return nil
end

-- "Bins out Thursday", once, on the day they are out every week.
local bin_day = K.bin_day
function K.bin_day(read, env)
    if read.repeats then return bin_day(read, env) end
    local there = bin_day(setmetatable({ repeats = "weekly" }, { __index = read }), env)
    return there and there.there and there or nil
end

function K.untimed(read, env, id)
    return untimed(read, env, id) or of_several(read, env, id)
end

function K.untimed_text(item)
    if not item.from then return untimed_text(item) end
    return "“" .. A.brief(item.title) .. "” is there already, " .. D.short(item.from) .. (item.to ~= item.from and " to " .. D.short(item.to) or "") .. "."
end

-- ---------------------------------------------------------------------------
-- The same to-do, typed a second time
-- ---------------------------------------------------------------------------

-- "Return the library books" while just that is open: nothing is added, unless she says so. With a name, a time
-- or a rhythm of its own it may be another one, and the hub only asks.
function K.there_already(read, env, text)
    if read.kind ~= "todo" or read.time or read.repeats or read.person_id or read.with or read.more or read.also or read.hint then return nil end
    local ask = K.other_day(read, env, true)
    local op = ask and ask.choices[1].op or nil
    if not op or op.op ~= "keep_old" then return nil end
    return { kind = "move", title = read.title, says = ask.text, op = { op = "keep_old", name = op.name, again = text },
        asks = "Enter adds nothing.", choices = { { label = "Add it anyway", op = { op = "capture", text = text, kind = "todo", touched = "kind" }, clears = true } } }
end
