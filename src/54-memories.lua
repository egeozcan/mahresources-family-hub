-- Memories: saving one with its photos, "On this day", and the album.
--
-- The album is a merge of five streams, each read newest first and at most a page
-- long: memories, keepsakes and photos by their date, and the ones without a usable
-- date by the day they were added. The link to the next page says how far each stream
-- was read: a dated one by date and id, so it costs the same on every page.
--
-- A photo that belongs to a memory is shown with it and not again on its own, except in
-- the year it was taken when the memory is of another one. The link is the ordinary one
-- between a note and its files.
--
-- A memory or a photo is about one person or several: the first is its owner, the
-- others are among its groups. So each of them finds it on their own page as well.

FH.memories = FH.memories or {}
local M = FH.memories
local D, U = FH.dates, FH.ui
local esc, int = FH.util.esc, U.int

M.PATH = U.ROOT .. "/memories"
M.NAME_MAX = 100
M.STORY_MAX = 20000
-- Entries of one album page, and the photos a month shows before the rest folds.
M.PAGE = 120
M.MONTH_SHOWN = 12
M.CARD_SHOWN = 6
-- Photos without words a month gets in the printed album by itself.
M.PRINT_MONTH = 12
-- How many years "On this day" goes back.
M.YEARS_BACK = 10

local FIRST_DAY, NO_DAY = "1900-01-01", "9999"

-- ---------------------------------------------------------------------------
-- Words
-- ---------------------------------------------------------------------------

local ulen = FH.util.ulen

local function flat(s)
    return FH.util.trim((tostring(s or ""):gsub("%s+", " ")))
end

-- The text cut to at most `max` characters, at the end of a word.
function M.cut(text, max)
    if ulen(text) <= max then return text end
    local out, n = {}, 0
    for char in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        n = n + 1
        if n >= max then break end
        out[#out + 1] = char
    end
    local short = table.concat(out)
    -- Not inside a word, unless one word fills the whole line.
    short = short:match("^(.*%S)%s+%S*$") or short
    return (short:gsub("[%s,;:%-]+$", "")) .. "…"
end

-- A memory's name and description: short words are the name, a longer text gets a
-- name cut from its beginning and stands whole in the description, and a first line
-- that is short enough is a title of its own.
function M.split(text)
    text = FH.util.trim((tostring(text or ""):gsub("\r\n?", "\n")))
    local first, rest = text:match("^([^\n]*)\n(.*)$")
    local name = flat(first or text)
    if ulen(name) <= M.NAME_MAX then
        rest = FH.util.trim(rest)
        return name, rest ~= "" and rest or nil
    end
    return M.cut(name, M.NAME_MAX), text
end

-- The beginning of a long text and the rest of it, cut where a line or a sentence ends,
-- else between two words. nil for the rest when all of it is as good as in sight.
function M.fold(text, max)
    if ulen(text) <= max * 1.25 then return text, nil end
    local head = M.cut(text, max):gsub("…$", "")
    local whole = head:match("^(.*)\n") or ""
    if #whole < #head / 2 then whole = head:match('^(.*[%.!%?]["”»]*)%s') or "" end
    if #whole >= #head / 2 then head = whole end
    return head, FH.util.trim(text:sub(#head + 1))
end

-- What to show of a memory: its name and its text, without the name when that is
-- only the beginning of the text.
function M.words(name, description)
    description = FH.util.trim(description)
    if description == "" then return name or "", nil end
    local start = tostring(name or ""):match("^(.*)…$")
    if start and flat(description):sub(1, #start) == start then return nil, description end
    return name or "", description
end

-- Names that cameras and phones give, which say nothing about the picture.
local CAMERA = { [""] = true, img = true, dsc = true, dscn = true, dscf = true, pxl = true, image = true, photo = true,
    mvimg = true, dji = true, gopr = true, imgwa = true, screenshot = true, signal = true, vid = true, picture = true,
    whatsappimageat = true, imgjpg = true }
function M.caption(name)
    name = FH.util.trim(name)
    local file = name:match("^(.*)%.%a%a%w%w?$")
    -- "trip2.jpg" is what the file is called, "First snow.jpg" what somebody called it.
    if file and (file:find("%d") or not file:find("%S%s+%S")) then return nil end
    name = file or name
    if CAMERA[(name:lower():gsub("[^%a\128-\255]", ""))] then return nil end
    return name
end

-- "6" for a child of six on that day, "8 months" for a baby, nil for a grown-up or
-- without a birthday, and on a day that nobody knows.
function M.age(person, iso)
    local years = person and iso and D.age_on(person.birthday, iso)
    if not years or years >= 18 then return nil end
    if years >= 2 then return int(years) end
    local by, bm, bd = D.parse(person.birthday)
    local y, m, d = D.parse(iso)
    local months = (y - by) * 12 + m - bm - (d < bd and 1 or 0)
    if months < 1 then return nil end
    return int(months) .. (months == 1 and " month" or " months")
end

local function person_of(env, id)
    for _, p in ipairs(env.people) do
        if p.id == id then return p end
    end
    return nil
end

-- "Lena", "Lena and Theo", "Lena, Mira and Theo"; "" for nobody.
function M.names(people)
    local out = {}
    for i, p in ipairs(people or {}) do
        out[#out + 1] = (i == 1 and "" or i == #people and " and " or ", ") .. p.short
    end
    return table.concat(out)
end

local function who_html(person, iso)
    local age = M.age(person, iso)
    return '<span class="fh-memory__who">' .. (person.emoji and ('<span aria-hidden="true">' .. esc(person.emoji) .. "</span> ") or "")
        .. esc(person.short .. (age and (", " .. age) or "")) .. "</span>"
end

-- "1 year ago" for a date near an anniversary, "5 months ago" for a nearer one.
function M.ago(iso, today)
    local days = D.diff(iso, today)
    local years = math.floor(days / 365.25 + 0.5)
    if days >= 350 then return int(years) .. (years == 1 and " year ago" or " years ago") end
    local months = math.max(1, math.floor(days / 30.44 + 0.5))
    return int(months) .. (months == 1 and " month ago" or " months ago")
end

-- ---------------------------------------------------------------------------
-- Reading: queries
-- ---------------------------------------------------------------------------

local function run(query, limit)
    local result, err = mah.db.mrql_query(query, { limit = limit, scope = "global" })
    if not result then error("the album could not be read: " .. tostring(err), 0) end
    return result
end

local function any_id(field, ids)
    local parts = {}
    for _, id in ipairs(ids) do parts[#parts + 1] = field .. " = " .. int(id) end
    return "(" .. table.concat(parts, " OR ") .. ")"
end

local function ids_of(rows)
    local out = {}
    for _, row in ipairs(rows) do out[#out + 1] = row.id end
    return out
end

-- What is about this person, or everything. A memory that is about nobody in particular is about
-- all of them, and so about this one too (`memory`).
local function of_person(person, memory)
    return person and (" AND (owner = " .. int(person) .. " OR groups = " .. int(person) .. (memory and " OR (owner IS NULL AND groups IS EMPTY)" or "") .. ")") or ""
end

local function between(field, from, to)
    return field .. ' >= "' .. from .. '" AND ' .. field .. ' < "' .. to .. '"'
end

local function undated(field)
    return "(" .. field .. " IS NULL OR " .. field .. ' < "' .. FIRST_DAY .. '" OR ' .. field .. ' >= "' .. NO_DAY .. '")'
end

-- The carriers of the album: category clause, and the meta key of the date.
local function carriers(tax)
    local memory, photo, keepsake = FH.core.carrier_id(tax, "memory"), FH.core.carrier_id(tax, "photo"),
        FH.core.carrier_id(tax, "keepsake")
    if not memory or not photo or not keepsake then
        error("setup has to run again before the album works", 0)
    end
    return "type = note AND noteType = " .. int(memory), "category = " .. int(photo), "category = " .. int(keepsake)
end

-- What she looks for in the album: { text, words }, or nil for nothing. Quotation marks are around
-- the words, not in them.
M.FIND_WORDS = 8
function M.find_arg(v)
    v = U.first_value(v)
    if type(v) ~= "string" then return nil end
    local text, words = FH.util.trim((M.cut(flat((v:gsub("%c", " "))), M.NAME_MAX):gsub("…$", ""))), {}
    local bare = text:gsub('"', " "):gsub("\226\128[\156-\158]", " ")
    for word in bare:gmatch("%S+") do if #words < M.FIND_WORDS then words[#words + 1] = word end end
    return #words > 0 and { text = text, words = words } or nil
end

-- Each of the words has to be in one of the fields. As a pattern of the host: its own signs are
-- taken as they stand, first those of the pattern and then those of the text in quotes. A phone
-- writes "don’t" where a laptop writes "don't".
function M.finds(find, ...)
    if not find then return "" end
    local out = {}
    for i, word in ipairs(find.words) do
        local pattern = word:gsub("[\\%*%?]", "\\%0"):gsub("\226\128\153", "?"):gsub("'", "?"):gsub("\\", "\\\\"):gsub('"', '\\"')
        local any = {}
        for k, field in ipairs({ ... }) do any[k] = field .. ' ~ "*' .. pattern .. '*"' end
        out[i] = " AND (" .. table.concat(any, " OR ") .. ")"
    end
    return table.concat(out)
end

-- Whether the words under a photo have all of them: its name can also be that of a file.
function M.found(find, e)
    local words = not find and "" or (M.caption(e.name) or ""):lower():gsub("\226\128\153", "'")
    for _, word in ipairs(find and find.words or {}) do
        if not words:find(word:lower():gsub("\226\128\153", "'"), 1, true) then return false end
    end
    return true
end

-- The five streams, for a person and a year when they are given; opts.to is the last
-- day of them, and opts.find what their words have to say (M.find_arg).
function M.streams(tax, opts)
    local note, photo, keepsake = carriers(tax)
    local owner, about = of_person(opts.person) .. M.finds(opts.find, "name"), of_person(opts.person, true) .. M.finds(opts.find, "name", "description")
    local from = opts.year and int(opts.year) .. "-01-01"
    local to = opts.to and D.add(opts.to, 1) or opts.year and int(opts.year + 1) .. "-01-01"
    local function dated(field) return between(field, from or FIRST_DAY, to or NO_DAY) .. owner end
    local added = to and (" AND " .. between("created", from or FIRST_DAY, to)) or ""
    return {
        { kind = "memory", field = "meta.date", query = note .. " AND " .. between("meta.date", from or FIRST_DAY, to or NO_DAY) .. about },
        { kind = "keepsake", field = "meta.date", query = "type = resource AND " .. keepsake .. " AND " .. dated("meta.date") },
        { kind = "photo", field = "meta.taken_on", query = "type = resource AND " .. photo .. " AND " .. dated("meta.taken_on") },
        { kind = "memory", field = "created", query = note .. " AND " .. undated("meta.date") .. added .. about },
        { kind = "photo", field = "created", query = "type = resource AND (" .. photo .. " AND " .. undated("meta.taken_on")
            .. " OR " .. keepsake .. " AND " .. undated("meta.date") .. ")" .. added .. owner },
    }
end

-- The cursor has one part per stream, separated by commas: "<date>~<id>" of the last
-- entry shown in a dated stream, how many were shown in an undated one, and nothing
-- where nothing was shown yet. Returns { [stream] = { at, id } | { offset } } or nil.
function M.parse_cursor(v)
    v = U.first_value(v)
    if type(v) ~= "string" or #v > 300 then return nil end
    local out, index = {}, 0
    for part in (v .. ","):gmatch("([^,]*),") do
        index = index + 1
        local at, id = part:match("^([%w%-:%.%+ ]+)~(%d+)$")
        if at then
            out[index] = { at = at, id = U.positive_int(id) }
            if not out[index].id then return nil end
        elseif part:match("^%d+$") then
            out[index] = { offset = U.positive_int(part) }
            if not out[index].offset then return nil end
        elseif part ~= "" then
            return nil
        end
    end
    if index ~= 5 or next(out) == nil then return nil end
    for i, position in pairs(out) do
        if (position.offset ~= nil) ~= (i > 3) then return nil end
    end
    return out
end

function M.cursor_text(positions)
    local parts = {}
    for i = 1, 5 do
        local p = positions[i]
        parts[i] = p and (p.offset and int(p.offset) or (p.at .. "~" .. int(p.id))) or ""
    end
    return table.concat(parts, ",")
end

-- Newest first; on one date in stream order, then the newest entry first.
local function newer(a, b)
    if a.at ~= b.at then return a.at > b.at end
    if a.stream ~= b.stream then return a.stream < b.stream end
    return a.id > b.id
end

-- The day of a stored date: also "2025:08:03", as cameras write it, and a bare year.
function M.day_of(at)
    local day = at:sub(1, 10):gsub("[:/]", "-")
    if D.parse(day) then return day end
    local year = at:match("^%d%d%d%d")
    return year and year .. "-01-01" or nil
end

-- A row of a stream as an album entry. A date nobody can read counts as the day the
-- entry was added.
local function entry_of(stream, index, row)
    local created = tostring(row.createdAt or "")
    local at = stream.field ~= "created" and row.meta and row.meta[stream.field:sub(6)] or created
    at = tostring(at)
    return {
        kind = stream.kind, stream = index, id = row.id, at = at, day = M.day_of(at) or M.day_of(created) or FIRST_DAY,
        name = row.name, description = row.description, owner = row.ownerId, content_type = row.contentType, hash = row.hash,
        about = stream.kind == "memory" and row.meta and type(row.meta.day_words) == "string" and row.meta.day_words ~= "" and row.meta.day_words or nil,
        place = row.meta and type(row.meta.place) == "string" and row.meta.place ~= "" and row.meta.place or nil,
        own_day = row.meta and row.meta.own_day == true or nil, width = row.width, height = row.height,
    }
end

-- A photo that nobody gave a day stands on the day it was added, and says so.
function M.undated(e) return e.stream == 5 end
function M.known_day(e) return not M.undated(e) and e.day or nil end

-- Merges the streams to one page of entries, newest first. Each batch holds its
-- stream in order; `full` says that there is more behind it, and then the merge stops
-- where the batch ends. Returns the entries and the cursor of the next page, or nil.
function M.merge(batches, limit, positions)
    local out, at, shown = {}, {}, {}
    for i, p in pairs(positions or {}) do shown[i] = p end
    while #out < limit do
        local best
        for i, batch in ipairs(batches) do
            local head = batch[(at[i] or 0) + 1]
            if not head and batch.full then return out, M.cursor_text(shown) end
            if head and (not best or newer(head, best)) then best = head end
        end
        if not best then return out, nil end
        local i = best.stream
        at[i] = (at[i] or 0) + 1
        if i > 3 then
            shown[i] = { offset = (shown[i] and shown[i].offset or 0) + 1 }
        else
            -- Only plain characters go into the link, and from there into a query.
            shown[i] = { at = best.at:match("^[%w%-:%.%+ ]+") or FIRST_DAY, id = best.id }
        end
        out[#out + 1] = best
    end
    for i, batch in ipairs(batches) do
        if batch.full or batch[(at[i] or 0) + 1] then return out, M.cursor_text(shown) end
    end
    return out, nil
end

-- The host reads no further than this into a list without a date to start from.
M.MAX_OFFSET = 10000

function M.entries(tax, opts, limit, positions)
    local batches = {}
    for i, stream in ipairs(M.streams(tax, opts)) do
        local p, batch = positions and positions[i], {}
        local query, field = stream.query, stream.field
        if p and p.at then
            query = query .. " AND (" .. field .. ' < "' .. p.at .. '" OR ' .. field .. ' = "' .. p.at .. '" AND id < ' .. int(p.id) .. ")"
        end
        query = query .. " ORDER BY " .. field .. " DESC, id DESC"
        if p and p.offset then query = query .. " LIMIT " .. int(limit) .. " OFFSET " .. int(p.offset) end
        if not (p and p.offset and p.offset > M.MAX_OFFSET) then
            local rows = run(query, limit).items or {}
            for _, row in ipairs(rows) do batch[#batch + 1] = entry_of(stream, i, row) end
            batch.full = #rows == limit
        end
        batches[i] = batch
    end
    return M.merge(batches, limit, positions)
end

-- ---------------------------------------------------------------------------
-- Which photos belong to which memory
-- ---------------------------------------------------------------------------

local LINK_KEYS = "id, notes, name, contentType, hash, width, height, meta.taken_on, meta.date, originalName"

-- Whether a file is an "image" or a "video".
local function is_kind(p, kind)
    return tostring(p.content_type or ""):sub(1, #kind + 1) == kind .. "/"
end

function M.row_day(row)
    local at = row["meta.taken_on"]
    if at == nil or at == "" then at = row["meta.date"] end
    return M.day_of(tostring(at or ""))
end

-- "2026-12-03 10:15", for the order in which photos were taken. The time is that of its date or of the
-- name a phone gives, IMG_20261203_101500.jpg; without one it comes after the others of its day.
function M.row_time(row)
    local day = M.row_day(row)
    if not day then return nil end
    local h, min = tostring(row["meta.taken_on"] or ""):match("^%d%d%d%d.%d%d.%d%d[T ](%d%d):(%d%d)")
    for _, name in ipairs({ row.name or "", row.originalName or "" }) do
        for _, gap in ipairs({ "[_%-T ]", " at " }) do
            local y, m, d, hour, minute = name:match("(%d%d%d%d)[%-_%.]?(%d%d)[%-_%.]?(%d%d)" .. gap .. "(%d%d)[%-_%.:]?(%d%d)")
            if not h and y and y .. "-" .. m .. "-" .. d == day and tonumber(hour) < 24 and tonumber(minute) < 60 then h, min = hour, minute end
        end
    end
    return day .. " " .. (h and h .. ":" .. min or "99")
end

-- Hands the resource rows of a query grouped by LINK_KEYS to the memories they are
-- linked with: { [note id] = { photo, ... } }. A row names the note, not its id, so
-- where a name does not settle it (two memories of the same name, a photo in two
-- notes) the photo is asked for its notes. They stand in the order they were taken in, and those
-- without a day last.
function M.attach(rows, memories)
    local by_name, by_id, notes_of, whose = {}, {}, {}, {}
    for _, m in ipairs(memories) do
        by_id[m.id], whose[m.id] = {}, m
        local key = tostring(m.name or "")
        by_name[key] = by_name[key] and false or (by_name[key] == nil and m.id)
    end
    for _, row in ipairs(rows) do notes_of[row.id] = (notes_of[row.id] or 0) + 1 end
    local done = {}
    for _, row in ipairs(rows) do
        local photo = { id = row.id, name = row.name, content_type = row.contentType, hash = row.hash, taken = M.row_day(row), at = M.row_time(row), width = row.width, height = row.height }
        local note = by_name[tostring(row.notes or "")]
        if note and notes_of[row.id] == 1 then
            table.insert(by_id[note], photo)
        elseif row.notes ~= nil and not done[row.id] and (note ~= nil or notes_of[row.id] > 1) then
            done[row.id] = true
            local full = mah.db.get_resource(row.id)
            for _, n in ipairs(full and full.notes or {}) do
                if by_id[n.id] then table.insert(by_id[n.id], photo) end
            end
        end
    end
    -- The first one stands large: that is a picture, and a video or a letter comes after them.
    for id, list in pairs(by_id) do
        local pictures, files, place = {}, {}, {}
        for i, p in ipairs(list) do place[p] = i end
        table.sort(list, function(a, b)
            if a.at ~= b.at then return a.at ~= nil and (b.at == nil or a.at < b.at) end
            return place[a] < place[b]
        end)
        for _, p in ipairs(list) do table.insert(is_kind(p, "image") and pictures or files, p) end
        -- One of another time, which was in the hub before, does not lead.
        local m, own = whose[id], nil
        local first, last = M.stretch({ kind = "memory", day = m.day, about = m.about, own_day = m.own_day, photos = pictures })
        local function apart(p)
            return p.taken and D.parse(m.day) and math.abs(D.diff(p.taken, m.day)) > M.SAME_TIME and not (first and first <= p.taken and p.taken <= last)
        end
        for i, p in ipairs(pictures) do if not own and p.taken and not apart(p) then own = i end end
        if own and own > 1 and apart(pictures[1]) then table.insert(pictures, 1, table.remove(pictures, own)) end
        for _, p in ipairs(files) do pictures[#pictures + 1] = p end
        by_id[id] = pictures
    end
    return by_id
end

local function in_chunks(list, size, fn)
    for i = 1, #list, size do
        local part = {}
        for j = i, math.min(i + size - 1, #list) do part[#part + 1] = list[j] end
        fn(part)
    end
end

local function apart(m, e)
    return math.abs(D.diff(m.day, e.day))
end

-- Gives every memory of the entries its photos, and takes the photos out that belong to a
-- memory: they stand with it. One of another year stays in its own as well, or that year
-- would lack it, and names the memory (`memory`). In the album of
-- one person a photo of hers can belong to a memory about somebody else. That one is not hers: the
-- photo stands by itself and leads to it (`theirs`). `fits`, for what was found by the words under a
-- photo: its memory then stands there with it, when its day is one of these.
function M.with_photos(tax, entries, person, fits)
    local note = carriers(tax)
    local memories, files, known, out = {}, {}, {}, {}
    for _, e in ipairs(entries) do
        if e.kind == "memory" then
            memories[#memories + 1], known[e.id] = e, true
        else
            files[#files + 1] = e
        end
    end
    local others, unsure, theirs = {}, {}, {}
    in_chunks(ids_of(files), 200, function(ids)
        for _, row in ipairs(run(note .. " AND " .. any_id("resources", ids), 1000).items or {}) do
            if not known[row.id] then
                known[row.id] = true
                others[#others + 1] = entry_of({ kind = "memory", field = "meta.date" }, 1, row)
                if person and row.ownerId ~= person then unsure[#unsure + 1], theirs[row.id] = row.id, true end
            end
        end
    end)
    in_chunks(unsure, 200, function(ids)
        for _, row in ipairs(run(note .. " AND " .. any_id("id", ids) .. of_person(person, true), 1000).items or {}) do theirs[row.id] = nil end
    end)
    local with, elsewhere, all = {}, {}, {}
    local function year_of(e) return e.day:sub(1, 4) end
    for _, list in ipairs({ memories, others }) do
        for _, m in ipairs(list) do all[#all + 1] = m end
    end
    in_chunks(all, 200, function(part)
        local rows = run("type = resource AND " .. any_id("notes", ids_of(part)) .. " GROUP BY " .. LINK_KEYS
            .. " COUNT() ORDER BY id ASC", 5000).rows or {}
        local photos = M.attach(rows, part)
        for _, m in ipairs(part) do
            m.photos = photos[m.id]
            for _, p in ipairs(m.photos) do
                if theirs[m.id] then
                    elsewhere[p.id] = elsewhere[p.id] or m
                else
                    with[p.id] = with[p.id] or { memory = m }
                    with[p.id][year_of(m)] = true
                end
            end
        end
    end)
    for _, e in ipairs(entries) do
        local its = e.kind ~= "memory" and with[e.id]
        if its and not M.undated(e) and not its[year_of(e)] then e.memory, its = its.memory, nil end
        if e.kind ~= "memory" and not its and not e.memory then e.theirs = elsewhere[e.id] end
        if not its then out[#out + 1] = e end
    end
    local found = #out
    for _, m in ipairs(fits and others or {}) do
        if not theirs[m.id] and fits(m.day) then out[#out + 1] = m end
    end
    if #out > found then table.sort(out, newer) end
    return out
end

-- ---------------------------------------------------------------------------
-- On this day
-- ---------------------------------------------------------------------------

-- "*-12-22*" patterns of the days around today: the three before and after it as well.
local function day_patterns(field, today)
    local parts = {}
    local function add(md) parts[#parts + 1] = field .. ' ~ "????-' .. md .. '*"' end
    for n = -3, 3 do add(D.add(today, n):sub(6, 10)) end
    -- In a year without one, 29 February is remembered on the 28th.
    if today:sub(6, 10) == "02-28" and not D.is_leap(D.parse(today)) then add("02-29") end
    return "(" .. table.concat(parts, " OR ") .. ")"
end

-- How many days the anniversary of a date is away from today.
local function off(iso, today)
    local _, m, d = D.parse(iso)
    local ty, tm, td = D.parse(today)
    if m == 2 and d == 29 and not D.is_leap(ty) then d = 28 end
    if m == tm and d == td then return 0 end
    local best = 366
    for _, y in ipairs({ ty - 1, ty, ty + 1 }) do
        best = math.min(best, math.abs(D.diff(D.fmt(y, m, math.min(d, D.days_in_month(y, m))), today)))
    end
    return best
end

-- How a past date relates to today: "day", "week" (within three days), or nil.
-- Dates of the last months are not anniversaries.
function M.anniversary(iso, today)
    local days = D.diff(iso, today)
    if not days or days < 350 then return nil end
    local away = off(iso, today)
    return away == 0 and "day" or away <= 3 and "week" or nil
end

-- "Summer 2023" has no day to come back on, and "Christmas 2024" has.
function M.no_day(e)
    if not e.about then return false end
    local around = FH.when.around(FH.when.words_of(e.about), "9999-12-31")
    return not (around and around.near)
end

-- The day an entry comes back for: a memory's own, or that of its photo.
function M.back_day(e)
    return e.then_day or e.day
end

-- What is of the day itself stands before what only a photo brings back.
local function later(a, b)
    if (a.then_photo ~= nil) ~= (b.then_photo ~= nil) then return b.then_photo ~= nil end
    local da, db = M.back_day(a), M.back_day(b)
    if da ~= db then return da > db end
    return newer(a, b)
end

-- Which of several entries that came on one day is first: a number of its own for each.
function M.lot(id, day)
    local n = (id * 48271 + day * 69621) % 2147483647
    n = n * (n % 65521 + 1) % 2147483647
    return n * (n % 65519 + 1) % 2147483647
end

M.OLD_ENOUGH = 30
-- Days until one may come again, and how long before its own day one waits for that.
M.REST = { month = 60, usual = 14, least = 7 }

-- The one entry for a day on which nothing comes back. All days since the first entry came are
-- gone through, so that what was shown yesterday is known without being written down, and it is
-- the same all day and for everybody. The one that was not seen for the longest time is next:
--   1. one of the last three days that had to stand back on its own day
--   2. one of this month in an earlier year
--   3. any other
-- each time those of a lower `rank` before the rest. One whose own day is near waits for it.
-- `pool`: { id, day, join (number of the day it came), rank, no_day, photo }.
function M.turn(pool, today)
    local now, start, joins, own, same, queues = D.days(today), nil, {}, {}, {}, {}
    local function add(to, key, e)
        to[key] = to[key] or {}
        table.insert(to[key], e)
    end
    for _, e in ipairs(pool) do
        if e.join <= now then
            local y, m, d = D.parse(e.day)
            e.at, e.year, e.month, e.of_month, e.stamp, e.last, e.next = D.to_days(y, m, d), y, m, d, 0, nil, nil
            start = math.min(start or e.join, e.join)
            add(joins, e.join, e)
            add(same, e.at, e)
            if not e.no_day then add(own, m * 32 + d, e) end
        end
    end
    if not start then return nil end
    for _, list in pairs(own) do
        table.sort(list, function(a, b) return a.at > b.at or a.at == b.at and a.id > b.id end)
    end

    -- An entry goes to the end of its queues each time it is shown; where it stood before
    -- its number is an old one.
    local function wait(name, e)
        local q = queues[name] or { first = 1, n = 0 }
        queues[name], q.n = q, q.n + 1
        q[q.n] = { e, e.stamp }
    end
    local function line_up(e)
        e.stamp = e.stamp + 1
        wait(e.rank, e)
        if not e.no_day then wait(e.rank .. "/" .. e.month, e) end
    end
    local function show(e, x)
        e.last = x
        line_up(e)
        -- A photo stands beside a memory of its day.
        for _, other in ipairs(same[e.at]) do if other.photo or e.photo then other.last = x end end
    end
    local function own_day(e, y)
        return D.to_days(y, e.month, math.min(e.of_month, D.days_in_month(y, e.month)))
    end
    -- Whether its own day comes in the next `ahead` days.
    local function soon(e, x, year, ahead)
        if e.no_day then return false end
        if not e.next or e.next < x then
            e.next = own_day(e, year)
            if e.next < x then e.next = own_day(e, year + 1) end
        end
        return e.next - x <= ahead and e.next - e.at >= 350
    end
    local function first(name, x, year, rest, ahead)
        local q = queues[name]
        for i = q and q.first or 1, q and q.n or 0 do
            local e = q[i] and q[i][1]
            if e and q[i][2] ~= e.stamp then q[i], e = false, nil end
            if not e and i == q.first then
                q.first = i + 1
            elseif e and (not e.last or x - e.last >= rest) and not soon(e, x, year, ahead)
                and (rest ~= M.REST.month or e.year < year) then
                return e
            end
        end
        return nil
    end
    -- Those whose day it is, the newest first.
    local days = {}
    local function of_day(x, came)
        local list = days[x]
        if not list then
            local y, m, d = D.from_days(x)
            list = own[m * 32 + d] or {}
            if m == 2 and d == 28 and not D.is_leap(y) and own[2 * 32 + 29] then
                local both = {}
                for _, some in ipairs({ list, own[2 * 32 + 29] }) do for _, e in ipairs(some) do both[#both + 1] = e end end
                list = both
            end
            days[x], days[x - 4] = list, nil
        end
        local out = {}
        for _, e in ipairs(list) do if e.join <= came and x - e.at >= 350 then out[#out + 1] = e end end
        return out
    end
    local function choose(x, year, month, known)
        for back = 1, 3 do
            for _, e in ipairs(of_day(x - back, known)) do
                if not e.last or x - e.last >= M.REST.usual then return e end
            end
        end
        for rank = 1, 4 do
            local e = first(rank .. "/" .. month, x, year, M.REST.month, M.REST.usual) or first(rank, x, year, M.REST.usual, M.REST.usual)
            if e then return e end
        end
        for rank = 1, 4 do
            local e = first(rank, x, year, M.REST.least, M.REST.least)
            if e then return e end
        end
    end
    for x = start, now do
        local year, month = D.from_days(x)
        local day, came, e = of_day(x, x), joins[x], nil
        -- One that is written down today is for tomorrow, unless there is no other.
        if #day == 0 then e = choose(x, year, month, x - 1) end
        if came then
            table.sort(came, function(a, b)
                local la, lb = M.lot(a.id, x), M.lot(b.id, x)
                return la > lb or la == lb and a.id < b.id
            end)
            for _, new in ipairs(came) do line_up(new) end
        end
        if #day > 0 then
            if x == now then return nil end
            -- As many as the strip on Today has room for.
            for i = 1, math.min(#day, 1 + M.STRIP_PICTURES) do show(day[i], x) end
        else
            if not e and came then e = choose(x, year, month, x) end
            if x == now then return e end
            if e then show(e, x) end
        end
    end
end

-- With fewer memories than this, photos that are in none take their turn as well.
M.FEW = 30
function M.from_the_album(env, person)
    local note, photo = carriers(env.tax)
    local old = D.add(env.today, 1 - M.OLD_ENOUGH)
    local rows = run(note .. of_person(person, true) .. " AND " .. between("meta.date", FIRST_DAY, old)
        .. " GROUP BY id, name, meta.date, meta.day_words, created.day, owner, groups COUNT()", 5000).rows or {}
    -- Known from the day it was written down on, and when it is old enough.
    local function join(day, created)
        local since, now = D.days(day) + M.OLD_ENOUGH, D.days(env.today)
        local made = D.days(tostring(created or ""):sub(1, 10))
        -- The day of the server can be ahead of hers.
        return made and made <= now + 1 and math.max(math.min(made, now), since) or since
    end
    local pool, by_id = {}, {}
    for _, row in ipairs(rows) do
        local at, about = tostring(row["meta.date"] or ""), row["meta.day_words"]
        local day = M.day_of(at)
        if day and not by_id[row.id] then
            about = type(about) == "string" and about ~= "" and about or nil
            local e = { id = row.id, day = day, about = about, name = row.name, own_at = at, join = join(day, row["created.day"]), row = row, rank = 1 }
            e.no_day = M.no_day(e)
            -- One that is about her comes before those about all of them.
            if person and row.owner == nil and row.groups == nil then e.rank = 2 end
            pool[#pool + 1], by_id[row.id] = e, e
        end
    end
    if #pool < M.FEW then
        local bare = {}
        for _, row in ipairs(run("type = resource AND " .. photo .. of_person(person) .. " AND notes IS EMPTY AND " .. between("meta.taken_on", FIRST_DAY, old)
            .. " GROUP BY id, name, meta.taken_on, contentType, hash, created.day COUNT() ORDER BY id ASC", 1000).rows or {}) do
            local at = tostring(row["meta.taken_on"] or "")
            local day, words = M.day_of(at), M.caption(row.name) ~= nil
            -- Of a day of photos without words one is enough.
            if day and tostring(row.contentType or ""):match("^image/") and (words or not bare[day]) then
                if not words then bare[day] = true end
                pool[#pool + 1] = { id = row.id, day = day, name = row.name, own_at = at, join = join(day, row["created.day"]), row = row, rank = words and 3 or 4, photo = true }
            end
        end
    end
    local best = M.turn(pool, env.today)
    if not best then return nil end
    if best.photo then
        return { kind = "photo", stream = 3, id = best.id, at = best.own_at, day = best.day, name = best.name, content_type = best.row.contentType, hash = best.row.hash }
    end
    local linked = {}
    for _, row in ipairs(rows) do
        if row.id == best.id and row.groups then linked[row.groups] = true end
    end
    -- The rows name the people. Two of the same name are not told apart here, and left out.
    local owner, people, count = nil, {}, {}
    for _, p in ipairs(env.people) do count[p.name] = (count[p.name] or 0) + 1 end
    for _, p in ipairs(env.people) do
        if count[p.name] == 1 and p.name == best.row.owner then owner = p
        elseif count[p.name] == 1 and linked[p.name] then people[#people + 1] = p end
    end
    if owner then table.insert(people, 1, owner) end
    -- Its story is too long for the rows of all of them.
    local full = mah.db.get_note(best.id)
    return { kind = "memory", stream = 1, id = best.id, at = best.own_at, about = best.about, day = best.day, name = best.name, description = full and full.description, people = people }
end

-- What happened around this day of the year: { day, week } of entries, and the one entry
-- that stands in for them (`album`): with `quiet` = "day" when no memory is of the day itself, and
-- with "week" when none is of the seven days. Two queries: the memories
-- of the seven days, then their photos together with the other photos and keepsakes of the
-- seven days; `quiet` takes one more, or two in a small album. A photo that belongs to
-- a memory of another day brings that memory back, with one more query for one from further
-- away: `then_day` and `then_photo` are the photo's. It comes back without its memory only on the
-- page of one person, when that memory is about somebody else.
-- `day_photo` of a memory without photos is one of its day that is in no memory.
local function around(env, person, day, quiet)
    local tax = env.tax
    local note, photo, keepsake = carriers(tax)
    local owner = of_person(person)
    local memories, known = {}, {}
    for _, row in ipairs(run(note .. of_person(person, true) .. " AND " .. between("meta.date", FIRST_DAY, D.add(day, -349)) .. " AND "
        .. day_patterns("meta.date", day) .. " ORDER BY meta.date DESC, id DESC", 300).items or {}) do
        local e = entry_of({ kind = "memory", field = "meta.date" }, 1, row)
        e.when = not M.no_day(e) and M.anniversary(e.day, day) or nil
        if e.when then memories[#memories + 1], known[e.id] = e, true end
    end
    local stands = quiet == "week" and #memories > 0
    for _, m in ipairs(quiet == "day" and memories or {}) do stands = stands or m.when == "day" end
    local spare = quiet and not stands and M.from_the_album(env, person) or nil
    local with_photos = {}
    for _, m in ipairs(memories) do
        with_photos[#with_photos + 1] = m
        if spare and spare.kind == "memory" and m.id == spare.id then m.people, spare = spare.people, m end
    end
    if spare and spare.kind == "memory" and not known[spare.id] then with_photos[#with_photos + 1] = spare end

    local function on(category, field)
        return category .. " AND " .. between(field, FIRST_DAY, D.add(day, -349)) .. " AND " .. day_patterns(field, day) .. owner
    end
    local files = run("type = resource AND (" .. (#with_photos > 0 and (any_id("notes", ids_of(with_photos)) .. " OR ") or "")
        .. (spare and spare.kind == "memory" and photo .. ' AND meta.taken_on ~ "' .. spare.day .. '*"' .. owner .. " OR " or "")
        .. on(photo, "meta.taken_on") .. " OR " .. on(keepsake, "meta.date") .. ") GROUP BY " .. LINK_KEYS
        .. ", owner, category COUNT() ORDER BY meta.taken_on DESC, id DESC", 1000).rows or {}
    local shown = {}
    local function link(some)
        local photos = M.attach(files, some)
        for _, m in ipairs(some) do
            m.photos = photos[m.id]
            for _, p in ipairs(m.photos) do
                shown[p.id] = shown[p.id] or {}
                table.insert(shown[p.id], m)
            end
        end
    end
    -- The memory a photo belongs to, the nearest of them.
    local function its_memory(e)
        local best = nil
        for _, m in ipairs(shown[e.id] or {}) do
            if not best or apart(m, e) < apart(best, e) then best = m end
        end
        return best
    end
    link(with_photos)
    local alone, in_a_note, seen = {}, {}, {}
    for _, row in ipairs(files) do
        local is_photo = row.category == FH.core.carrier_id(tax, "photo")
        local at = tostring((is_photo and row["meta.taken_on"] or row["meta.date"]) or "")
        local iso = M.day_of(at)
        local when = iso and M.anniversary(iso, day)
        local plain = row.notes == nil and tostring(row.contentType or ""):match("^image/")
        for _, m in ipairs(plain and with_photos or {}) do
            if iso == m.day and #(m.photos or {}) == 0 and (not m.day_photo or M.caption(row.name) and not M.caption(m.day_photo.name)) then
                m.day_photo = { kind = "photo", stream = 3, id = row.id, day = iso, name = row.name, content_type = row.contentType, hash = row.hash }
            end
        end
        if when and not seen[row.id] then
            local whose = nil
            for _, p in ipairs(env.people) do
                if p.name == row.owner then whose = p.id end
            end
            seen[row.id] = true
            local e = { kind = is_photo and "photo" or "keepsake", stream = 3, id = row.id, at = at, day = iso, when = when,
                name = row.name, owner = whose, content_type = row.contentType, hash = row.hash }
            alone[#alone + 1] = e
            if row.notes ~= nil and not its_memory(e) then in_a_note[#in_a_note + 1] = row.id end
        end
    end
    if #in_a_note > 0 then
        local others = {}
        for _, row in ipairs(run(note .. " AND " .. any_id("resources", in_a_note) .. of_person(person, true), 300).items or {}) do
            if not known[row.id] then others[#others + 1] = entry_of({ kind = "memory", field = "meta.date" }, 1, row) end
        end
        -- All their photos: those of these days alone do not say how long a holiday was.
        if #others > 0 then
            files = run("type = resource AND " .. any_id("notes", ids_of(others)) .. " GROUP BY " .. LINK_KEYS .. " COUNT() ORDER BY meta.taken_on DESC, id DESC", 5000).rows or {}
        end
        link(others)
    end
    local entries = {}
    for _, m in ipairs(memories) do entries[#entries + 1] = m end
    for _, e in ipairs(alone) do
        local m = its_memory(e)
        if not m then
            entries[#entries + 1] = e
        elseif e.day == m.day and M.no_day(m) then
            -- The photo has its day from the memory, and nobody knows that one.
            known[m.id] = true
        elseif not m.when or m.when ~= "day" and e.when == "day" then
            if not known[m.id] then entries[#entries + 1], known[m.id] = m, true end
            m.when, m.then_day, m.then_photo = e.when, e.day, e
        end
    end
    local found = { day = {}, week = {}, album = spare }
    for _, e in ipairs(entries) do table.insert(found[e.when], e) end
    for _, match in ipairs({ "day", "week" }) do table.sort(found[match], later) end
    return found
end

-- Whether it comes with words, or is only a picture.
local function has_words(m)
    return m.kind == "memory" or M.caption(m.name) ~= nil
end

-- What there is to look back on today: { match = "day", entries }, newest first. When nothing
-- happened on this day the one whose turn it is stands in its place (M.turn): of the days before
-- it ("week"), of this month ("month"), or from anywhere in the album ("album"). The Memories
-- page (`whole`) has all of the days around this one below those of the day, as `week`. nil
-- when there is no such thing either.
function M.look_back(env, person, whole)
    local found = around(env, person, env.today, whole and "week" or "day")
    local week = whole and found.week or {}
    if #found.day + #week > 0 then
        M.add_people(env, found.day)
        M.add_people(env, week)
        return { match = "day", entries = found.day, week = week }
    end
    local e = found.album
    if not e then return nil end
    if e.kind ~= "memory" then M.add_people(env, { e }) end
    local day, match = M.back_day(e), "album"
    if not M.no_day(e) then
        if M.anniversary(day, env.today) then match = "week"
        elseif day:sub(6, 7) == env.today:sub(6, 7) and day:sub(1, 4) < env.today:sub(1, 4) then match = "month" end
    end
    return { match = match, entries = { e }, week = week }
end

-- "This week, 1 year ago", "In December, 2 years ago": the same words wherever it is announced.
function M.back_title(match, day, today)
    if match == "album" then return "From the album" end
    if match ~= "month" then return (match == "day" and "On this day, " or "This week, ") .. M.ago(day, today) end
    local years = tonumber(today:sub(1, 4)) - tonumber(day:sub(1, 4))
    return "In " .. D.MONTH_NAMES[tonumber(day:sub(6, 7))] .. ", " .. int(years) .. (years == 1 and " year ago" or " years ago")
end

M.WEEK_NAMES = 3
-- One line for the Week page: what happened in this week of other years, or "".
function M.week_line(env, monday)
    local ok, found = pcall(around, env, nil, D.add(monday, 3))
    if not ok then
        mah.log("error", "family-hub look back failed", { error = tostring(found) })
        return ""
    end
    -- What has words is named, the bare photos are counted.
    local entries, bare, out = {}, {}, {}
    for _, match in ipairs({ "day", "week" }) do
        for _, e in ipairs(found[match]) do table.insert((e.kind == "memory" or M.caption(e.name)) and entries or bare, e) end
    end
    local function newest(a, b)
        if M.back_day(a) ~= M.back_day(b) then return M.back_day(a) > M.back_day(b) end
        return newer(a, b)
    end
    table.sort(entries, newest)
    table.sort(bare, newest)
    local function line(e, text)
        out[#out + 1] = U.link(M.place(e.kind == "memory" and "note" or "resource", e.id, e.day), text)
            .. " (" .. (M.back_day(e):sub(1, 4) ~= e.day:sub(1, 4) and "photo from " or "") .. M.back_day(e):sub(1, 4) .. ")"
    end
    for i = 1, math.min(M.WEEK_NAMES, #entries) do line(entries[i], M.cut(M.title(entries[i]), 70)) end
    if #bare > 0 then line(bare[1], (#bare == 1 and "a photo" or int(#bare) .. " photos") .. " without words") end
    if #out == 0 then return "" end
    -- What has no room is one tap away.
    local more, text = entries[M.WEEK_NAMES + 1], table.concat(out, ", ")
    if more then text = text .. " and " .. U.link(M.place(more.kind == "memory" and "note" or "resource", more.id, more.day), int(#entries - M.WEEK_NAMES) .. " more") end
    return '<p class="fh-lookback">From this week in other years: ' .. text .. ".</p>"
end

-- What an entry is called in a line of text.
function M.title(e)
    if e.kind == "memory" then
        local name, body = M.words(e.name, e.description)
        return flat(name or body)
    end
    return M.caption(e.name) or (e.kind == "keepsake" and "A keepsake" or "A photo")
end

-- ---------------------------------------------------------------------------
-- Who they are about
-- ---------------------------------------------------------------------------

-- Who these notes or files are about: { [id] = { person, ... } }, the owner first. A
-- grouped row names the group, not its id, so people who share their whole name are
-- asked for one by one. The second value has the ids of those that stand with a group that is no
-- person: an event.
function M.people_of(env, kind, rows)
    local linked, by_name, twins, others = {}, {}, {}, {}
    for _, p in ipairs(env.people) do
        if by_name[p.name] ~= nil then by_name[p.name] = false else by_name[p.name] = p end
    end
    for _, p in ipairs(env.people) do
        if not by_name[p.name] then twins[#twins + 1] = p end
    end
    for _, row in ipairs(rows) do linked[row.id] = {} end
    in_chunks(#env.people > 0 and ids_of(rows) or {}, 200, function(ids)
        local query = "type = " .. kind .. " AND " .. any_id("id", ids)
        for _, row in ipairs(run(query .. " AND groups IS NOT EMPTY GROUP BY id, groups COUNT()", 5000).rows or {}) do
            local p = by_name[row.groups]
            if p then linked[row.id][p.id] = true elseif p == nil then others[row.id] = true end
        end
        for _, p in ipairs(twins) do
            for _, row in ipairs(run(query .. " AND groups = " .. int(p.id), 1000).items or {}) do linked[row.id][p.id] = true end
        end
    end)
    local out = {}
    for _, row in ipairs(rows) do
        local owner = row.owner or row.ownerId
        local list = { person_of(env, owner) }
        for _, p in ipairs(env.people) do
            if linked[row.id][p.id] and p.id ~= owner then list[#list + 1] = p end
        end
        out[row.id] = list
    end
    return out, others
end

-- The event that each of these memories is of: { [id] = { id, name } }. One query; a memory whose
-- name another one has as well is asked by itself.
function M.events_of(env, memories)
    local event, out, by_name = FH.core.carrier_id(env.tax, "event"), {}, {}
    if not event or #memories == 0 then return out end
    for _, m in ipairs(memories) do
        local key = tostring(m.name or "")
        by_name[key] = by_name[key] == nil and m.id or false
    end
    local events = {}
    in_chunks(ids_of(memories), 200, function(ids)
        for _, row in ipairs(run("type = group AND category = " .. int(event) .. " AND " .. any_id("notes", ids) .. " GROUP BY id, name, notes COUNT()", 5000).rows or {}) do
            events[row.id] = { id = row.id, name = row.name }
            local m = by_name[tostring(row.notes or "")]
            if m then out[m] = out[m] or events[row.id] end
        end
    end)
    for _, m in ipairs(next(events) and memories or {}) do
        local full = by_name[tostring(m.name or "")] == false and mah.db.get_note(m.id)
        for _, g in ipairs(full and full.groups or {}) do out[m.id] = out[m.id] or events[g.id] end
    end
    return out
end

-- Puts who they are about into the entries of the album: `people`.
function M.add_people(env, entries)
    for kind, wanted in pairs({ note = true, resource = false }) do
        local rows = {}
        for _, e in ipairs(entries) do
            if (e.kind == "memory") == wanted then rows[#rows + 1] = e end
        end
        local about, others = M.people_of(env, kind, rows)
        for _, e in ipairs(rows) do e.people, e.in_event = about[e.id], wanted and others[e.id] or nil end
    end
end

local function has(people, id)
    for _, p in ipairs(people) do
        if p.id == id then return true end
    end
    return false
end

local function photos_text(n)
    return n == 1 and "1 photo" or (int(n) .. " photos")
end

-- For src/55-memories-save.lua, which writes what is read here.
M.lib = { off = off, any_id = any_id, flat = flat, person_of = person_of, run = run, ids_of = ids_of, has = has, photos_text = photos_text, FIRST_DAY = FIRST_DAY }

-- ---------------------------------------------------------------------------
-- Markup
-- ---------------------------------------------------------------------------

function M.url(opts)
    local params = {}
    for _, key in ipairs({ "person", "year", "find", "to", "print", "before", "event", "day", "from" }) do
        local v = opts[key]
        if key == "find" then v = v and v.text or false end
        if v then params[#params + 1] = key .. "=" .. FH.util.url_encode(type(v) == "number" and int(v) or v) end
    end
    return M.PATH .. (#params > 0 and ("?" .. table.concat(params, "&")) or "")
end

-- Where a memory or a photo stands in the album: the album from its day back, so that
-- it is on the page however much was added since.
function M.place(kind, id, day, person)
    return M.url({ person = person, to = day }) .. "#" .. kind .. "-" .. int(id)
end

local function date_text(iso)
    local y = D.parse(iso)
    return (D.long(iso):gsub("^%a+ ", "")) .. " " .. y
end

local function alt_text(p)
    local who = M.names(p.people)
    return (is_kind(p, "video") and M.caption(p.name) and "Video: " or "") .. (M.caption(p.name) or (p.kind == "keepsake" and "Keepsake" or is_kind(p, "video") and "Video" or "Photo") .. (who ~= "" and (" of " .. who) or "")
        .. (M.known_day(p) and (", " .. date_text(p.day)) or M.undated(p) and (", added " .. date_text(p.day)) or ""))
end

-- A picture: a link to the file, which the script opens in the host's viewer. `size`
-- is the height of the thumbnail; 300 is what the host's own cards ask for. The viewer
-- shows the name and the owner it finds here: the day and the words, and who it is about,
-- those of the memory (opts.of) when it belongs to one.
local function picture(p, opts)
    local id = int(p.id)
    local alt = alt_text(p)
    local e = opts and opts.of or p
    local words, who = e.kind == "memory" and M.title(e) or M.caption(p.name), e.people or {}
    -- A photo of a holiday was taken on its own day.
    local taken = p ~= e and p.taken or nil
    local title = (e.day and (e.about and (not taken or taken == e.day) and e.about or (M.undated(e) and not taken and "Added " or "") .. date_text(taken or e.day)) or "") .. (e.day and words and ": " or "") .. (words and M.cut(words, 160) or "")
    -- Of a video the host has a picture, and its viewer plays it.
    local video = is_kind(p, "video")
    if not video and not is_kind(p, "image") then
        return '<a class="fh-pic fh-pic--file" href="' .. FH.core.entity_url("resource", id) .. '"><span aria-hidden="true">'
            .. FH.carrier.keepsake.emoji .. "</span> <span>" .. esc(p.name ~= "" and p.name or alt) .. "</span></a>"
    end
    local hash = esc(p.hash or "")
    return '<a class="fh-pic' .. (video and " fh-pic--video" or "") .. '" href="/v1/resource/view?id=' .. id .. "&amp;v=" .. hash .. '" data-lightbox-item data-resource-id="' .. id
        .. '" data-content-type="' .. esc(p.content_type) .. '" data-resource-hash="' .. hash .. '" data-resource-name="' .. esc(title)
        .. (who[1] and ('" data-owner-name="' .. esc(M.names(who)) .. '" data-owner-id="' .. int(who[1].id)) or "") .. '"><img src="/v1/resource/preview?id=' .. id .. "&amp;height=" .. int(opts and opts.size or 300) .. "&amp;v=" .. hash
        .. '" alt="' .. esc(alt) .. '" ' .. (opts and opts.eager and "" or 'loading="lazy" ') .. 'decoding="async">'
        .. (video and '<span class="fh-pic__play" aria-hidden="true"></span>' or "") .. "</a>"
end

-- "photo from Sat 9 Jun 2012"
function M.photo_from(day, noun)
    return (noun or "photo") .. " from " .. D.short(day) .. " " .. day:sub(1, 4)
end

-- The day of a picture that is of another time than its memory, or nil. Those of a holiday
-- are from all of its days, and nobody wonders about that.
M.SAME_TIME = 14
function M.other_time(p, m)
    if M.undated(m) or not p.taken or math.abs(D.diff(p.taken, m.day)) <= M.SAME_TIME then return nil end
    local first, last = M.stretch(m)
    return not (first and first <= p.taken and p.taken <= last) and p.taken or nil
end

-- The first and the last day of a holiday: the memory stands on one day of its photos, and those
-- taken around it without a longer gap are of the same time. nil when they are all from that day,
-- and when somebody gave the memory its day.
function M.stretch(m)
    if m.kind ~= "memory" or m.own_day or m.about or M.undated(m) then return nil end
    local days, at = {}, nil
    -- Not a nil: the host's Lua keeps it in the list and cannot sort that.
    for _, p in ipairs(m.photos or {}) do if p.taken then days[#days + 1] = p.taken end end
    table.sort(days)
    for i, day in ipairs(days) do at = at or day == m.day and i or nil end
    if not at then return nil end
    local first, last = at, at
    while days[first - 1] and D.diff(days[first - 1], days[first]) <= M.SAME_TIME do first = first - 1 end
    while days[last + 1] and D.diff(days[last], days[last + 1]) <= M.SAME_TIME do last = last + 1 end
    if days[first] == days[last] then return nil end
    return days[first], days[last]
end

-- "4 to 9 Aug 2025", "27 Jul to 9 Aug 2025"; the year as with any other date (D.short).
function M.stretch_html(first, last, today)
    local y1, m1, d1 = D.parse(first)
    local y2, m2, d2 = D.parse(last)
    local function month(m) return " " .. D.MONTH_NAMES[m]:sub(1, 3) end
    local year = (y1 ~= y2 or math.abs(D.diff(last, today)) > 180) and " " .. int(y2) or ""
    return '<time datetime="' .. first .. '">' .. int(d1) .. ((m1 ~= m2 or y1 ~= y2) and month(m1) or "") .. (y1 ~= y2 and " " .. int(y1) or "")
        .. '</time> to <time datetime="' .. last .. '">' .. int(d2) .. month(m2) .. year .. "</time>"
end

-- Under a picture: its words and who is on it. What the alt text says already is for the
-- eye only. A photo that belongs to no memory says its day as well, and so does one of another
-- time than its memory, unless the memory says it for all of them (`from`).
-- `same`: the picture before it says the same day, which is then only read out.
local function under(p, of, same)
    local words, who = M.caption(p.name), {}
    if of and words == of.name then words = nil end
    for _, person in ipairs(p.people or {}) do who[#who + 1] = who_html(person, M.known_day(p)) end
    local day = not of and M.known_day(p)
    local older = of and not of.from and M.other_time(p, of)
    if older then
        local from = '<span class="fh-pics__from">' .. M.photo_from(older, is_kind(p, "video") and "video") .. "</span>"
        return '<p class="fh-pics__caption">' .. (words and ('<span aria-hidden="true">' .. esc(words) .. "</span> ") or "") .. from .. "</p>"
    end
    if not words and #who == 0 and not day then return "" end
    local names = table.concat(who, ", ")
    if day then
        who[#who + 1] = true
        names = names .. (names ~= "" and ' <span aria-hidden="true">·</span> ' or "") .. '<span class="fh-pics__day' .. (same and " fh-sr-only" or "") .. '">' .. D.short(day) .. "</span>"
    end
    if not words then return '<p class="fh-pics__caption" aria-hidden="true">' .. names .. "</p>" end
    return '<p class="fh-pics__caption"><span aria-hidden="true">' .. esc(words) .. "</span>" .. (#who > 0 and (" " .. names) or "") .. "</p>"
end

-- The memory of another year, or about somebody else, that a photo belongs to: a link in the album, words on paper.
function M.its_memory(p, paper)
    -- The paper of one person has no word of what is about others.
    local m = p.memory or not paper and p.theirs
    if not m then return "" end
    local words = "“" .. M.cut(M.title(m), 40) .. "”, " .. m.day:sub(1, 4)
    return '<p class="fh-pics__caption fh-pics__with">With ' .. (paper and esc(words) or U.link(M.place("note", m.id, m.day), words)) .. "</p>"
end

-- The photos and PDFs that belong to open to-dos and to events, by the id of these: read once for a
-- page, with the first row that asks.
local function held_photos(env)
    local out = { todo = {}, event = {} }
    local function put(kind, id, row)
        out[kind][id] = out[kind][id] or {}
        table.insert(out[kind][id], 1, row)
    end
    local todo, event = FH.core.carrier_id(env.tax, "todo"), FH.core.carrier_id(env.tax, "event")
    local files = 'type = resource AND (contentType ~ "image/*" OR contentType = "application/pdf") AND '
    for _, row in ipairs(event and run(files .. "owner.category = " .. int(event) .. " ORDER BY id DESC", 300).items or {}) do put("event", row.ownerId, row) end
    local notes = todo and ids_of(run("type = note AND noteType = " .. int(todo) .. " AND " .. FH.rules.TODO_OPEN .. " AND resources IS NOT EMPTY", 100).items or {}) or {}
    for _, row in ipairs(#notes > 0 and run(files .. any_id("notes", notes) .. " ORDER BY id DESC", 100).items or {}) do
        local full = mah.db.get_resource(row.id)
        for _, note in ipairs(full and full.notes or {}) do put("todo", note.id, row) end
    end
    return out
end

-- "photo" behind the title of a row that has one: the card or the letter opens in the viewer. A PDF is opened by the browser.
function M.photo_link(env, item)
    if not env or item.carrier ~= "todo" and item.carrier ~= "event" then return "" end
    if not env.held then
        local ok, found = pcall(held_photos, env)
        if not ok then mah.log("error", "family-hub photos of the plan failed", { error = tostring(found) }) end
        env.held = ok and found or { todo = {}, event = {} }
    end
    local photos, papers, out = {}, {}, {}
    for _, p in ipairs(env.held[item.carrier][item.id] or {}) do table.insert(p.contentType == "application/pdf" and papers or photos, p) end
    for i, p in ipairs(papers) do
        local nth = i > 1 and " " .. i or ""
        papers[i] = ' <a class="fh-seen" href="/v1/resource/view?id=' .. int(p.id) .. "&amp;v=" .. esc(p.hash or "") .. '" aria-label="' .. esc("PDF" .. nth .. ": " .. item.title) .. '">PDF' .. nth .. "</a>"
    end
    for i, p in ipairs(photos) do
        out[i] = '<a class="fh-seen" href="/v1/resource/view?id=' .. int(p.id) .. "&amp;v=" .. esc(p.hash or "") .. '" data-lightbox-item data-resource-id="' .. int(p.id)
            .. '" data-content-type="' .. esc(p.contentType) .. '" data-resource-hash="' .. esc(p.hash or "") .. '" data-resource-name="' .. esc(item.title) .. '"'
            .. (i == 1 and (' aria-label="' .. esc((#photos == 1 and "Photo: " or photos_text(#photos) .. ": ") .. item.title) .. '">' .. (#photos == 1 and "photo" or photos_text(#photos))) or " hidden>") .. "</a>"
    end
    return (#out > 0 and (' <span data-lightbox-scope>' .. table.concat(out) .. "</span>") or "") .. table.concat(papers)
end

-- opts.lead: the first one stands large above the others, as on paper.
local function picture_list(photos, class, opts)
    local out = {}
    for i, p in ipairs(photos) do
        local caption, dots = opts and opts.captions and under(p, opts.of, i > 1 and #(p.people or {}) == 0 and not M.undated(photos[i - 1]) and photos[i - 1].day == p.day) or "", ""
        if opts and opts.dots then
            -- One panel, below the album, is there for all of them.
            local facts = { id = p.id, day = M.known_day(p), who = #(p.people or {}) > 0 and ids_of(p.people) or nil, words = M.caption(p.name) }
            dots = '<button type="button" class="fh-pics__dots" data-fh-photo="' .. esc(FH.json.encode(facts)) .. '" aria-haspopup="dialog" title="Change" aria-label="'
                .. esc("Change: " .. alt_text(p)) .. '"><span aria-hidden="true">&#8943;</span></button>'
        end
        -- The dots stand below the picture and not on it.
        if opts and opts.captions and not opts.of and M.undated(p) then
            local added = "added " .. D.short(p.day) .. ", day not known"
            caption = caption .. (dots == "" and ('<p class="fh-pics__caption fh-pics__day">' .. added .. "</p>")
                or ('<button type="button" class="fh-link fh-pics__set" data-fh-set-day aria-haspopup="dialog" aria-label="' .. esc("Set the day: " .. alt_text(p)) .. '">' .. added .. "</button>"))
        end
        if dots ~= "" then caption = '<div class="fh-pics__foot">' .. (caption ~= "" and ("<div>" .. caption .. "</div>") or "<span></span>") .. dots .. "</div>" end
        out[#out + 1] = (opts and opts.row and M.row_item(p) .. ">" or opts and opts.anchors and ('<li id="resource-' .. int(p.id) .. '">') or "<li>") .. picture(p, i == 1 and opts and opts.lead and { of = opts.of, size = 600 } or opts) .. caption .. (opts and opts.captions and M.its_memory(p) or "") .. (opts and opts.leave and opts.leave(p) or "") .. "</li>"
    end
    return '<ul class="fh-pics' .. class .. '" role="list">' .. table.concat(out) .. "</ul>"
end

-- A grid of pictures; what goes beyond `shown` waits behind a button. A remainder of
-- one or two is not worth the tap.
local function pictures(photos, id, shown, opts)
    if #photos == 0 then return "" end
    local class = opts and opts.class or ""
    if #photos <= shown + 2 then return picture_list(photos, class, opts) end
    local first, rest = {}, {}
    for i, p in ipairs(photos) do table.insert(i <= shown and first or rest, p) end
    local small, others = class, opts
    if opts and opts.lead then small, others = "", { captions = opts.captions, of = opts.of } end
    return picture_list(first, class, opts) .. '<details class="fh-more" id="more-' .. id .. '"><summary class="fh-btn"><span class="fh-more__open">'
        .. photos_text(#rest):gsub(" ", " more ") .. '</span><span class="fh-more__close">Show fewer photos</span></summary>' .. picture_list(rest, small, others) .. "</details>"
end

-- The page of the note itself. A card shows all there is, so this waits behind its dots.
local function open_link(m)
    return '<a class="fh-btn" href="' .. FH.core.entity_url("note", int(m.id)) .. '" aria-label="' .. esc("Open as a note: " .. M.cut(flat(m.name), 60)) .. '">Open as a note</a>'
end

-- "photo from Sat 9 Jun 2012", when a memory of another day comes back through it. A day of a
-- holiday is no other one.
local function from_photo(m)
    if not m.then_day or m.then_day == m.day then return nil end
    local first, last = M.stretch(m)
    if first and first <= m.then_day and m.then_day <= last then return nil end
    return M.photo_from(m.then_day, m.then_photo.kind ~= "photo" and "keepsake")
end

-- `open` is the tag of a link around it, for a picture that has no words to tap.
-- How old they were is told of the day of the memory: a photo with it can be older, and its
-- date can be wrong.
local function by_line(m, today, place, open)
    local parts, back = {}, from_photo(m)
    for _, p in ipairs(m.people or {}) do parts[#parts + 1] = who_html(p, not M.undated(m) and (back and m.then_day or m.day) or nil) end
    if m.kind == "memory" and m.people and #m.people == 0 then parts[1] = "<span>all of you</span>" end
    -- One that comes back through a photo shows them as they were on it, as the album does there.
    if back then parts[#parts + 1] = "<span>" .. back .. "</span>" end
    local first, last = M.stretch(m)
    -- The year of the memory stands beside that of the photo when it is another one.
    parts[#parts + 1] = m.about and esc(m.about) or first and M.stretch_html(first, last, today) or (M.undated(m) and "added " or back and "memory of " or "") .. (back and m.day:sub(1, 4) ~= m.then_day:sub(1, 4)
        and '<time datetime="' .. m.day .. '">' .. D.short(m.day) .. " " .. m.day:sub(1, 4) .. "</time>" or U.time(m.day, today))
    local from = m.from
    if from then parts[#parts + 1] = "<span>" .. from .. "</span>" end
    if place and m.place then parts[#parts + 1] = "<span>" .. esc(m.place) .. "</span>" end
    if place and m.event then parts[#parts + 1] = "<span>Event: " .. U.link(FH.core.entity_url("group", int(m.event.id)), M.cut(m.event.name, 40)) .. "</span>" end
    return '<p class="fh-memory__by">' .. (open or "") .. table.concat(parts, ' <span aria-hidden="true">·</span> ') .. (open and "</a>" or "") .. "</p>"
end

-- A tick for each person. Nobody ticked is all of them, as in the album's own words.
local function who_field(id, env, chosen)
    if #env.people == 0 then return "" end
    local out, words = {}, FH.capture.words_for(env.people)
    for _, p in ipairs(env.people) do
        out[#out + 1] = '<label class="fh-kind"><input type="checkbox" id="' .. id .. "-" .. int(p.id) .. '" name="person_ids[]" value="' .. int(p.id)
            .. '" data-fh-name="' .. esc(p.short) .. '" data-fh-words="' .. esc(table.concat(words[p.id], " ")) .. '"' .. (env.me and env.me.id == p.id and " data-fh-me" or "") .. (has(chosen, p.id) and " checked" or "") .. "> <span>" .. esc(p.short) .. "</span></label>"
    end
    return '<fieldset class="fh-kinds fh-whom" id="' .. id .. '" aria-describedby="' .. id .. '-hint"><legend>Who</legend>' .. table.concat(out)
        .. '<p class="fh-muted" id="' .. id .. '-hint">Tick nobody when it is about all of you.</p>'
        .. '<p class="fh-muted fh-from" id="' .. id .. '-from" role="status"></p></fieldset>'
end

M.who_field = who_field

-- When, and the photos with it: the script reads the day out of the photos and says
-- under When where it is from. `days` are those of the photos that are with it already: the
-- script says which of them move along.
local function when_field(id, value, env, auto, days)
    return U.field(id, "When", U.input(id, "date", "date", value, 'max="' .. D.add(env.today, 1) .. '" aria-describedby="' .. id .. '-from"'
        .. (auto and " data-fh-auto" or "") .. (days and #days > 0 and (' data-fh-days="' .. table.concat(days, ",") .. '"') or "")))
        .. '<p class="fh-muted fh-from fh-when" id="' .. id .. '-from" role="status"></p>'
end

local function photos_field(id, when)
    return '<div class="fh-field">' .. U.photos_input(id, when) .. "</div>"
end

-- The photos of a memory, small, each with a tick to take it out.
local function take_out_field(photos)
    if #photos == 0 then return "" end
    local out = {}
    for i, p in ipairs(photos) do
        local name = M.caption(p.name) or ("photo " .. int(i))
        local image = is_kind(p, "image") or is_kind(p, "video")
        out[i] = '<li><label class="fh-tickpic">' .. (image and ('<img src="/v1/resource/preview?id=' .. int(p.id) .. "&amp;height=300&amp;v=" .. esc(p.hash or "")
            .. '" alt="' .. esc(name) .. '" loading="lazy" decoding="async">') or ("<span>" .. esc(name) .. "</span>"))
            .. '<span><input type="checkbox" name="out[]" value="' .. int(p.id) .. '"> Take out</span></label></li>'
    end
    return '<fieldset class="fh-tickpics"><legend>' .. (#photos > 1 and "Its photos" or is_kind(photos[1], "video") and "Its video" or "Its photo") .. '</legend><ul role="list">' .. table.concat(out) .. "</ul></fieldset>"
end

-- "Not about “Dentist”": the way to untie a memory from the event of that day which its words name.
-- The script shows it with that event; it is there from the start where she came for one (`event`).
function M.event_field(id, event)
    local name = event and M.cut(event.title, 40) or ""
    return '<div class="fh-event" id="' .. id .. '"' .. (event and "" or " hidden") .. '><p class="fh-muted fh-from">' .. (event and "Goes with the event “" .. esc(name) .. "”." or "")
        .. '</p><label class="fh-kind"><input type="checkbox" name="no_event" value="' .. (event and int(event.id) or "") .. '" data-fh-event="' .. esc(name) .. '"> <span>' .. (event and "Not about “" .. esc(name) .. "”" or "") .. "</span></label></div>"
end

-- Behind the dots of an event that has been: to the form, with the event in it.
function M.event_link(env, item)
    return '<a class="fh-btn" href="' .. esc(M.url({ event = item.id, day = item.date, from = env.page == "week" and "week" or nil })) .. '#memory-text" aria-label="' .. esc("Make it a memory: " .. item.title) .. '">Make it a memory</a>'
end

-- Behind the dots of a card: everything about the memory, and the way to take it out.
local function change_panel(m, env)
    local id, days = "change-" .. int(m.id), {}
    for _, p in ipairs(m.photos or {}) do days[#days + 1] = not is_kind(p, "video") and p.taken or nil end
    return U.pop(id, "Change", M.cut(flat(m.name), 60), U.form(id .. "-form", "memory_edit", { id = m.id }):gsub(">$", " data-fh-partial data-fh-guard>")
        .. U.field(id .. "-text", "Words", '<textarea class="fh-input" id="' .. id .. '-text" name="text" rows="4">\n'
            .. esc(M.full_text(m.name, m.description)) .. "</textarea>")
        .. who_field(id .. "-who", env, m.people)
        .. when_field(id .. "-date", m.stream == 1 and m.day or "", env, false, days)
        .. take_out_field(m.photos or {}) .. photos_field(id .. "-photos", id .. "-date")
        .. '<button type="submit" class="fh-btn fh-btn--main">Save</button></form>'
        .. '<p class="fh-pop__foot">' .. (m.event and U.action("Not about “" .. M.cut(m.event.name, 40) .. "”", { op = "memory_event", id = m.id, event = m.event.id }, { name = M.cut(flat(m.name), 60) }) .. " " or "")
        .. U.action("Remove", { op = "memory_remove", id = m.id }, { name = M.cut(flat(m.name), 60) }) .. " " .. open_link(m) .. "</p>", { quiet = true })
end

-- How wide a picture is for its height. The host knows it of the file as it is stored: one that a
-- phone has turned is the other way round, which the script puts right when it is there.
function M.ratio(p)
    local w, h = tonumber(p.width) or 0, tonumber(p.height) or 0
    return w > 0 and h > 0 and w / h or 4 / 3
end
function M.row_item(p) return '<li style="--r:' .. string.format("%.3f", M.ratio(p)) .. '"' end

-- Pictures for paper in rows as wide as the column, those of a row as high as each other: how many
-- stand in one is what comes nearest to M.ROW, their widths together for one height. `lead`: the
-- first row is a large one. Two stand in one row, three as one and two, and four as two and two:
-- so the memory has room in one column. Returns { { picture, ... } }.
M.ROW, M.LEAD_ROW = 2.1, 1.4
function M.rows(photos, lead)
    local out, from = {}, 1
    if lead and (#photos == 2 or #photos == 4) then
        for i = 1, #photos, 2 do out[#out + 1] = { photos[i], photos[i + 1] } end
        return out
    end
    if lead and #photos > 0 then
        local one = M.ratio(photos[1])
        local two = photos[2] and one + M.ratio(photos[2])
        out[1] = { photos[1], two and #photos > 3 and math.abs(two - M.LEAD_ROW) < math.abs(one - M.LEAD_ROW) and photos[2] or nil }
        from = #out[1] + 1
    end
    -- The cheapest rows from each picture to the end.
    local cost, length = { [#photos + 1] = 0 }, {}
    for i = #photos, from, -1 do
        local sum = 0
        for n = 1, math.min(5, #photos - i + 1) do
            sum = sum + M.ratio(photos[i + n - 1])
            local all = (sum - M.ROW) ^ 2 + cost[i + n]
            if not cost[i] or all < cost[i] then cost[i], length[i] = all, n end
        end
    end
    while from <= #photos do
        local row = {}
        for i = from, from + length[from] - 1 do row[#row + 1] = photos[i] end
        out[#out + 1], from = row, from + #row
    end
    return out
end

-- On paper: the first photo large, with the words, and the others in rows below it. A page can end
-- between two rows when there are more than M.TOGETHER. `open` closes the block that the words began.
M.TOGETHER = 4
function M.print_pictures(photos, m, leave, open)
    local out = {}
    for i, row in ipairs(M.rows(photos, true)) do
        out[i] = picture_list(row, " fh-row", { row = true, size = 600, eager = true, captions = true, of = m, leave = leave }) .. (i == 1 and open and "</div>" or "")
    end
    return table.concat(out)
end

-- A memory in the album. opts.print: the whole text, larger pictures, no controls.

local function memory_card(m, env, opts)
    opts = opts or {}
    local name, body = M.words(m.name, m.description)
    local rest = nil
    if body and not opts.print then body, rest = M.fold(body, 600) end
    local photos = m.photos or {}
    -- Said once when it is true of all of them.
    local other = photos[1] and M.other_time(photos[1], m)
    for _, p in ipairs(photos) do other = other and p.taken == other and other or nil end
    m.from = other and M.photo_from(other, #photos > 1 and "photos" or is_kind(photos[1], "video") and "video") or nil
    local class = #photos == 1 and " fh-pics--one" or #photos == 2 and " fh-pics--two" or ""
    -- The first one whole and large, the others below it in rows that are full.
    local lead, small = not opts.print and #photos > 2 and is_kind(photos[1], "image"), #photos - 1
    if lead then class = " fh-pics--lead" .. ((small == 2 or small == 4) and " fh-pics--pairs" or "") end
    -- On paper one that is long or has many photos may go on in the next column.
    local long = opts.print and (#(body or "") > 600 or #photos > M.TOGETHER)
    -- Its words never stand alone at the foot of a page.
    local whole = opts.print and #photos > 0 and #(body or "") <= 600
    return '<li class="fh-memory' .. (long and " fh-memory--long" or "") .. '"' .. (opts.print and "" or ' id="note-' .. int(m.id) .. '" tabindex="-1"') .. ' data-key="note-' .. int(m.id) .. '">' .. (whole and '<div class="fh-book__first">' or "")
        .. (name and ('<p class="fh-memory__text">' .. esc(name) .. "</p>") or "")
        .. (body and ('<p class="' .. (name and "fh-memory__body" or "fh-memory__text fh-memory__text--long") .. '">' .. esc(body) .. (rest and '<span class="fh-memory__cut" aria-hidden="true"> …</span>' or "") .. "</p>") or "")
        .. (rest and ('<details class="fh-more fh-memory__rest" id="rest-' .. int(m.id) .. '"><summary class="fh-btn"><span class="fh-more__open">Read all of it</span><span class="fh-more__close">Show less</span></summary><p class="'
            .. (name and "fh-memory__body" or "fh-memory__text fh-memory__text--long") .. '">' .. esc(rest) .. "</p></details>") or "")
        .. (opts.print and M.print_pictures(photos, m, opts.leave, whole) or pictures(photos, "note-" .. int(m.id), M.CARD_SHOWN + 1,
            { class = class, lead = lead, size = #photos <= 2 and 600 or 300, captions = true, of = m }))
        .. '<div class="fh-memory__foot">' .. by_line(m, opts.print and m.day or env.today, true) .. (opts.print and "" or env.can_write and change_panel(m, env) or open_link(m)) .. "</div>" .. (opts.leave and opts.leave(m) or "") .. "</li>"
end

-- The entries of consecutive months: { { year, month, entries, memories, photos } }.
function M.months(entries)
    local out = {}
    for _, e in ipairs(entries) do
        local y, m = D.parse(e.day)
        local last = out[#out]
        if not last or last.year ~= y or last.month ~= m then
            last = { year = y, month = m, entries = {}, memories = {}, photos = {} }
            out[#out + 1] = last
        end
        table.insert(last.entries, e)
        table.insert(e.kind == "memory" and last.memories or last.photos, e)
    end
    return out
end

-- Where there is room, two short months after each other share a row: `short` has the place
-- of each in `parts`, and whether it is words only. One that is left over takes the whole
-- row, best one without a photo.
function M.pair_months(parts, short)
    local alone = #short % 2 == 1 and #short or nil
    for i = 1, alone and #short or 0, 2 do
        if short[i].words then alone = i break end
    end
    for i, month in ipairs(short) do
        parts[month.at] = parts[month.at]:gsub('^<div class="fh%-month', "%0 fh-month--" .. (i == alone and "alone" or "short"), 1)
    end
end

local function album_html(entries, env, person, find)
    local parts, year, short = {}, nil, {}
    for _, month in ipairs(M.months(entries)) do
        if month.year ~= year then
            M.pair_months(parts, short)
            year, short = month.year, {}
            parts[#parts + 1] = '<div class="fh-album__year"><h3>' .. int(year) .. "</h3>"
                -- The print is of the whole year, and not of what was looked for.
                .. (find and "" or U.link(M.url({ person = person, year = year, print = 1 }), "Print " .. int(year), "fh-btn")) .. "</div>"
        end
        -- Day by day: the photos between two memories stand together.
        local items, loose = {}, {}
        local function place_loose()
            if #loose == 0 then return end
            local id = int(month.year) .. "-" .. int(month.month) .. "-" .. int(#items + 1)
            -- One or two are as large as the photos of a memory, and more are a grid.
            local few = #loose == 1 and " fh-pics--one" or #loose == 2 and " fh-pics--two" or nil
            items[#items + 1] = '<li class="fh-loose' .. (few and " fh-loose--few" or "") .. '">'
                .. pictures(loose, id, M.MONTH_SHOWN, { captions = true, anchors = true, dots = env.can_write, class = few, size = few and 600 or 300 }) .. "</li>"
            loose = {}
        end
        for _, e in ipairs(month.entries) do
            if e.kind == "memory" then
                place_loose()
                items[#items + 1] = memory_card(e, env)
            else
                loose[#loose + 1] = e
            end
        end
        place_loose()
        parts[#parts + 1] = '<div class="fh-month"><h4 class="fh-album__month" id="month-' .. int(month.year) .. "-" .. int(month.month) .. '">'
            .. D.MONTH_NAMES[month.month] .. '</h4><ul class="fh-memories" role="list" data-fh-photos-of="' .. D.MONTH_NAMES[month.month] .. " " .. int(month.year) .. '">'
            .. table.concat(items) .. "</ul></div>"
        if #items == 1 and (#month.memories == 1 or #month.photos < 3) then
            local memory = month.memories[1]
            short[#short + 1] = { at = #parts, words = memory ~= nil and #(memory.photos or {}) == 0 }
        else
            M.pair_months(parts, short)
            short = {}
        end
    end
    M.pair_months(parts, short)
    return table.concat(parts)
end

-- One entry of "On this day": its picture beside it, and only the beginning of a text.
-- It leads to its place in the album, where the rest of that day is.
local function then_place(m, person)
    -- One about all of them names nobody.
    return M.place(m.kind == "memory" and "note" or "resource", m.id, m.day, person and has(m.people or {}, person) and person or nil)
end

local function then_photo(m)
    if m.kind ~= "memory" then return m end
    return m.then_photo or m.photos and m.photos[1]
end

-- `beside`: a photo of its day may stand with a memory that has none, under its own words. On
-- the day itself it is an entry of its own.
local function then_item(m, env, person, beside)
    local photo, other = then_photo(m), beside and m.day_photo
    local title, body = M.words(m.name, m.description)
    local open = '<a href="' .. esc(then_place(m, person)) .. '">'
    local words = has_words(m) and ('<p class="fh-memory__text">' .. open .. esc(M.cut(M.title(m), 180)) .. "</a></p>"
            .. (m.kind == "memory" and title and body and ('<p class="fh-then__story">' .. esc(M.cut(flat(body), 180)) .. "</p>") or "") .. by_line(m, env.today, false))
        or by_line(m, env.today, false, open)
    return '<li class="fh-then" data-key="then-' .. (m.kind == "memory" and "note" or "resource") .. "-" .. int(m.id) .. '">' .. (photo and picture(photo, { of = m }) or other and ('<div class="fh-then__pic">' .. picture(other) .. (M.caption(other.name) and '<p class="fh-pics__caption" aria-hidden="true">' .. esc(M.caption(other.name)) .. "</p>" or "") .. "</div>") or "")
        .. '<div class="fh-then__main">' .. words .. "</div></li>"
end

-- The entries of one year: what has words stands by itself, with who it is about. Bare
-- photos of the same people on the same day share one line.
local function then_group(entries, env, person, beside)
    local items, bare, by_key = {}, {}, {}
    for _, e in ipairs(entries) do
        if has_words(e) then
            items[#items + 1] = e
        else
            local key = M.back_day(e) .. table.concat(ids_of(e.people or {}), ",")
            if not by_key[key] then
                by_key[key] = {}
                bare[#bare + 1] = by_key[key]
            end
            table.insert(by_key[key], e)
        end
    end
    local rows, groups = {}, {}
    for _, e in ipairs(items) do rows[#rows + 1] = then_item(e, env, person, beside) end
    for _, photos in ipairs(bare) do
        if #photos == 1 then
            rows[#rows + 1] = then_item(photos[1], env, person)
        else
            local first = photos[1]
            groups[#groups + 1] = pictures(photos, "then-" .. int(first.id), M.CARD_SHOWN + 2, { class = " fh-pics--small" })
                .. by_line(first, env.today, false, '<a href="' .. esc(then_place(first, person)) .. '">')
        end
    end
    return (#rows > 0 and ('<ul class="fh-thens" role="list">' .. table.concat(rows) .. "</ul>") or "") .. table.concat(groups)
end

-- The section of the Memories page, each year by itself and the newest first, also where only a
-- photo is of this day. The days around it come below, and more than a few of them are folded.
M.WEEK_SHOWN = 4
function M.then_html(back, env, person)
    local function blocks(entries, match)
        local groups, by_label = {}, {}
        for _, e in ipairs(entries) do
            local label = match == "day" and M.ago(M.back_day(e), env.today) or M.back_title(match, M.back_day(e), env.today)
            local g = by_label[label]
            if not g then
                g = { label = label }
                groups[#groups + 1], by_label[label] = g, g
            end
            g[#g + 1] = e
        end
        table.sort(groups, function(a, b) return M.back_day(a[1]) > M.back_day(b[1]) end)
        local parts = {}
        for i, g in ipairs(groups) do
            if i <= M.YEARS_BACK then parts[i] = '<div class="fh-ago">' .. (match == "album" and "" or U.sub(g.label)) .. then_group(g, env, person, match ~= "day") .. "</div>" end
        end
        return #parts > 0 and ('<div class="fh-agos">' .. table.concat(parts) .. "</div>") or ""
    end
    -- What has words is in sight before the bare photos.
    local first, rest, seen, n = {}, {}, {}, 0
    for pass = 1, 2 do
        for _, e in ipairs(back.week or {}) do
            if n < M.WEEK_SHOWN and has_words(e) == (pass == 1) then seen[e], n = true, n + 1 end
        end
    end
    for _, e in ipairs(back.week or {}) do table.insert(seen[e] and first or rest, e) end
    local title = back.match ~= "day" and "From the album" or #back.entries > 0 and "On this day" or "Around this day"
    return U.section("on-this-day", title, '<div data-lightbox-scope>' .. blocks(back.entries, back.match) .. blocks(first, "week")
        .. (#rest > 0 and ('<details class="fh-more" id="this-week"><summary class="fh-btn"><span class="fh-more__open">Show ' .. int(#rest) .. ' more of this week</span><span class="fh-more__close">Show fewer</span></summary>'
            .. blocks(rest, "week") .. "</details>") or "") .. "</div>")
end

-- What goes beside the entry the strip on Today tells of: other entries of the same look back
-- that have a picture, those of other years before the rest and each year once first. What
-- somebody said seldom has one, so beside a picture the last place is for the first of these.
M.STRIP_PICTURES = 3
function M.pictured(e)
    local photo = then_photo(e)
    return photo and tostring(photo.content_type or ""):match("^image/") and photo or nil
end
function M.beside(entries, main)
    local year, said = M.back_day(main):sub(1, 4), nil
    for _, e in ipairs(M.pictured(main) and entries or {}) do said = said or e ~= main and has_words(e) and not M.pictured(e) and e or nil end
    local used, out, taken = { [year] = true }, {}, {}
    for pass = 1, 3 do
        for _, e in ipairs(entries) do
            local own = M.back_day(e):sub(1, 4)
            local fits = pass == 1 and not used[own] or pass == 2 and own ~= year or pass == 3
            if #out < M.STRIP_PICTURES - (said and 1 or 0) and e ~= main and not taken[e] and fits and M.pictured(e) then
                out[#out + 1], taken[e], used[own] = e, true, true
            end
        end
    end
    out[#out + 1] = said
    return out
end

-- The strip on Today, below what is to do today: the words, whose they are and how old they
-- were, with a small picture, and pictures of other years beside it. Each leads to its place
-- in the album. Of a day with nothing but bare photos it says how many there are, once.
-- "" when there is nothing to look back on.
function M.hub_section(env, person)
    local ok, back = pcall(M.look_back, env, person)
    if not ok then
        mah.log("error", "family-hub look back failed", { error = tostring(back) })
        return ""
    end
    if not back then return "" end
    -- Words say more than a picture alone.
    local e = back.entries[1]
    for i = #back.entries, 1, -1 do
        if has_words(back.entries[i]) then e = back.entries[i] end
    end
    local function thumb(photo, alt)
        return '<img src="/v1/resource/preview?id=' .. int(photo.id) .. "&amp;height=300&amp;v=" .. esc(photo.hash or "") .. '" alt="' .. esc(alt or "") .. '" loading="lazy" decoding="async">'
    end
    local day, photo, by = M.back_day(e), then_photo(e), {}
    local title, body = M.words(e.name, e.description)
    local story = e.kind == "memory" and title and body and ('<span class="fh-thenline__story">' .. esc(M.cut(flat(body), 160)) .. "</span>") or ""
    local own, text, bare = day:sub(1, 4), M.cut(M.title(e), e.kind == "memory" and not title and 160 or 90), 0
    for _, one in ipairs(has_words(e) and {} or back.entries) do
        if M.back_day(one):sub(1, 4) == own then bare = bare + 1 end
    end
    if bare > 1 then text = photos_text(bare) end
    for _, p in ipairs(bare > 1 and {} or e.people or {}) do by[#by + 1] = who_html(p, day) end
    if from_photo(e) then by[#by + 1] = from_photo(e) elseif back.match ~= "album" then by[#by + 1] = own end
    -- A photo of its day stands for one of its own, and not once more beside it.
    local with, entries = not photo and e.day_photo or nil, back.entries
    if with then
        entries = {}
        for _, one in ipairs(back.entries) do if one.kind == "memory" or one.id ~= with.id then entries[#entries + 1] = one end end
    end
    local others, beside = {}, M.beside(entries, e)
    for i, one in ipairs(beside) do
        local year, seen = M.back_day(one):sub(1, 4), M.pictured(one)
        others[i] = '<li' .. (seen and "" or ' class="fh-thenline__said"') .. '><a href="' .. esc(then_place(one, person)) .. '" aria-label="' .. esc(year .. ": " .. (has_words(one) and M.cut(M.title(one), 90) or alt_text(one))) .. '">'
            .. (seen and thumb(seen) or "") .. (has_words(one) and ('<span class="fh-thenline__words">' .. esc(M.cut(M.title(one), seen and 40 or 90)) .. "</span>") or "")
            .. (year ~= own and ("<span>" .. year .. "</span>") or "") .. "</a></li>"
    end
    local more = #entries - 1 - #beside
    if more > 0 then
        others[#others + 1] = '<li><a class="fh-btn" href="' .. esc(M.url({ person = person })) .. '#on-this-day" aria-label="' .. int(more) .. ' more from this time of the year">'
            .. int(more) .. " more</a></li>"
    end
    local when = M.back_title(back.match, day, env.today)
    -- One line on a phone.
    local jump = '<p class="fh-ago-line"><a class="fh-link" href="#on-this-day">' .. when .. ": " .. esc(M.cut(text, 46 - #when)) .. "</a></p>"
    return '<section class="fh-thenline" id="on-this-day" aria-labelledby="on-this-day-h"><h3 class="fh-thenline__title" id="on-this-day-h">' .. when
        .. (back.match == "album" and ", " .. (e.about and esc(e.about) or date_text(day)) or "") .. '</h3><div class="fh-thenline__row"><a class="fh-thenline__main" href="' .. esc(then_place(e, person)) .. '">'
        .. (photo and M.pictured(e) and thumb(photo) or with and thumb(with, alt_text(with)) or "")
        .. '<span><span class="fh-thenline__text">' .. esc(text) .. "</span> " .. story .. ' <span class="fh-thenline__by">'
        .. table.concat(by, ' <span aria-hidden="true">·</span> ') .. "</span></span></a>"
        .. (#others > 0 and ('<ul role="list">' .. table.concat(others) .. "</ul>") or "") .. "</div></section>", jump
end

-- ---------------------------------------------------------------------------
-- The page
-- ---------------------------------------------------------------------------

-- `open`: on a phone the form is one line until it is tapped, unless there is nothing else.
-- `event`: she came from it to write down how it was (M.form_event), and goes back there. The way back
-- is still in the address when that is saved: `from`, and the week.
function M.way_back(env, event)
    local from, day = env.query.from, event and event.day or U.first_value(env.query.week)
    if from == "week" and type(day) == "string" and D.days(day) then
        local week = D.week_start(day)
        return FH.week.PATH .. "?week=" .. week, "Back to the week", "from=week&week=" .. week
    end
    if event or from == "today" then return U.ROOT, "Back to Today", "from=today" end
end

local function form_html(env, person, open, event)
    local short = '<div class="fh-compose__bar"><button type="button" class="fh-btn" id="memory-open">Add a memory</button>'
        .. '<button type="button" class="fh-btn" id="memory-open-photos" aria-label="Add photos" title="Add photos"><span aria-hidden="true">&#128247;</span></button></div>'
    local back, back_text, from = M.way_back(env, event)
    return '<div class="fh-compose' .. (open and ' fh-compose--open" data-open="1' or "") .. '" id="memory-compose">' .. U.section("new-memory", "Keep a memory", short .. '<form class="fh-remember" id="memory-form" data-fh-form="memory" autocomplete="off"'
        .. (event and (' data-fh-args="' .. esc(FH.json.encode({ event_id = event.id })) .. '" data-fh-then="' .. esc(M.PATH .. "?" .. from) .. '"') or "") .. ">"
        .. U.field("memory-text", "What happened, or what did they say?",
            '<textarea class="fh-input" id="memory-text" name="text" rows="3" data-fh-names="memory-who" data-fh-day="memory-date"></textarea>')
        .. '<div class="fh-draft" id="memory-draft" hidden><p role="status"></p><button type="button" class="fh-btn" id="memory-draft-discard">Discard</button></div>'
        .. photos_field("memory-photos", "memory-date")
        .. '<div class="fh-remember__end">' .. who_field("memory-who", env, event and event.people or { person_of(env, person) }) .. M.event_field("memory-event", event)
        .. when_field("memory-date", event and event.day or env.today, env, not event)
        .. '<div class="fh-remember__save"><button type="submit" class="fh-btn fh-btn--main" id="memory-save" data-fh-uncovered>Save</button>'
        .. (event and " " .. U.link(back, back_text, "fh-btn")
            or open and "" or ' <button type="button" class="fh-btn" id="memory-cancel">Cancel</button>') .. '</div></div></form>') .. "</div>"
end

-- The panel behind the dots of a loose photo, once for all of them: the script fills
-- it with the photo, and with the others of that month to tick as well.
function M.photos_dialog(env)
    return '<dialog class="fh-dialog" id="photos-panel" aria-labelledby="photos-title"><form class="fh-remember" id="photos-form" data-fh-form="photos_edit" data-fh-partial autocomplete="off">'
        .. '<h2 class="fh-section__title" id="photos-title" tabindex="-1">1 photo</h2>'
        .. '<fieldset class="fh-tickpics" id="photos-chosen"><legend></legend><ul role="list"></ul></fieldset>'
        .. '<p class="fh-actions"><button type="button" class="fh-btn" id="photos-all" hidden></button></p>'
        .. '<div class="fh-near" id="photos-near" role="group" aria-label="Memories of these days" hidden></div>'
        .. U.field("photos-text", "Words", '<textarea class="fh-input" id="photos-text" name="text" rows="2" data-fh-names="photos-who" aria-describedby="photos-text-hint"></textarea>'
            .. '<p class="fh-muted fh-from" id="photos-text-hint">With a few words this becomes a memory.</p>')
        .. who_field("photos-who", env, {}) .. when_field("photos-date", "", env)
        .. '<p class="fh-actions"><button type="submit" class="fh-btn fh-btn--main">Save</button><button type="button" class="fh-btn" id="photos-close">Close</button></p></form>'
        .. '<details class="fh-reveal" id="photos-delete"><summary class="fh-btn">Delete</summary><p><span id="photos-delete-text"></span> This cannot be undone.</p>'
        .. '<button type="button" class="fh-btn" id="photos-delete-now">Delete for good</button></details></dialog>'
end

local function chips(label, items, class)
    local out = {}
    for _, c in ipairs(items) do
        out[#out + 1] = '<li><a class="fh-btn" href="' .. esc(c.url) .. '"' .. (c.on and ' aria-current="true"' or "") .. (c.name and ' aria-label="' .. esc(c.name) .. '"' or "") .. ">" .. esc(c.label)
            .. (c.on and ' <span class="fh-sr-only">(selected)</span>' or "") .. "</a></li>"
    end
    return '<nav class="fh-people-filter' .. (class or "") .. '" aria-label="' .. label .. '"><ul role="list">' .. table.concat(out) .. "</ul></nav>"
end

-- The years that have something, of this person or at all, newest first: one query for each
-- stream of the album. With `of` also the months of that year, as a set: a photo that belongs to a
-- memory stands with it, and makes no month.
local function years_of(tax, person, of)
    local seen, out, months = {}, {}, {}
    for _, stream in ipairs(M.streams(tax, { person = person })) do
        local undated_one = stream.field == "created"
        local key, photo = undated_one and "created.month" or stream.field, stream.kind ~= "memory"
        -- One without a day that belongs to a memory stands with that alone.
        for _, row in ipairs(run(stream.query .. (photo and undated_one and " AND notes IS EMPTY" or "") .. " GROUP BY " .. key .. (of and photo and not undated_one and ", notes" or "") .. " COUNT()", 10000).rows or {}) do
            local at = tostring(row[key] or "")
            local year, month = tonumber((at:match("^%d%d%d%d"))), tonumber((at:match("^%d%d%d%d[%-:/](%d%d)")))
            if year and not seen[year] then
                seen[year] = true
                out[#out + 1] = year
            end
            if year and year == of and not (photo and row.notes) then months[month or 1] = true end
        end
    end
    table.sort(out, function(a, b) return a > b end)
    return out, months
end

-- "Jan  Mar  Aug", the months of the chosen year that have something. On a page that has all of the
-- year they lead down it, and else to the album from the end of that month back.
function M.months_nav(view, months, whole)
    local items, n = {}, 0
    for month = 1, 12 do
        if months[month] then
            local last, anchor = D.fmt(view.year, month, D.days_in_month(view.year, month)), "#month-" .. int(view.year) .. "-" .. int(month)
            n = n + 1
            items[n] = { label = D.MONTH_NAMES[month]:sub(1, 3), name = D.MONTH_NAMES[month] .. " " .. int(view.year), on = view.to == last,
                url = (whole and "" or M.url({ person = view.person, year = view.year, find = view.find, to = last })) .. anchor }
        end
    end
    return n > 1 and chips("Jump to a month", items, " fh-months") or ""
end

-- One field, for the words of the memories and those under the photos. It keeps the person and the
-- year, and works without the script.
function M.find_form(view)
    local function kept(name, v) return v and ('<input type="hidden" name="' .. name .. '" value="' .. int(v) .. '">') or "" end
    return '<form class="fh-find" id="album-search" role="search" method="get" action="' .. M.PATH .. '">' .. kept("person", view.person) .. kept("year", view.year)
        .. '<label class="fh-sr-only" for="album-find">Find in the album</label>'
        .. U.input("album-find", "find", "search", view.find and view.find.text, 'maxlength="100" placeholder="Find in the album" enterkeyhint="search" autocomplete="off"')
        .. '<button type="submit" class="fh-btn">Find</button></form>'
end

-- "3 memories and 1 photo with “tent”.", and the way back to all of them.
function M.found_html(env, view, entries, more)
    local n = { memory = 0, photo = 0 }
    for _, e in ipairs(entries) do
        local kind = e.kind == "memory" and "memory" or "photo"
        n[kind] = n[kind] + 1
    end
    local what = {}
    if n.memory > 0 then what[1] = n.memory == 1 and "1 memory" or int(n.memory) .. " memories" end
    if n.photo > 0 then what[#what + 1] = photos_text(n.photo) end
    local who = person_of(env, view.person)
    return '<p class="fh-found"><span role="status">' .. (#what == 0 and "Nothing" or table.concat(what, " and ")) .. (more and " on this page" or "") .. " with “" .. esc(view.find.text) .. "”"
        .. (who and (" in the album of " .. esc(who.short)) or "") .. (view.year and (" from " .. int(view.year)) or "") .. ".</span> "
        .. (#what == 0 and (who or view.year) and (U.link(M.url({ find = view.find }), "Look in the whole album", "fh-btn") .. " ") or "")
        .. U.link(M.url({ person = view.person, year = view.year }), "Show all", "fh-btn") .. "</p>"
end

-- Not what belongs to an entry: the photo of an appointment card is where it should be, and so is the card of a plumber.
function M.loose(tax)
    local others = {}
    for _, key in ipairs({ "event", "institution" }) do
        local id = FH.core.carrier_id(tax, key)
        if id then others[#others + 1] = "owner.category != " .. int(id) end
    end
    return " AND notes IS EMPTY" .. (#others > 0 and (" AND (owner IS NULL OR (" .. table.concat(others, " AND ") .. "))") or "")
end

local function year_of(v)
    local year = U.positive_int(v)
    return year and year >= D.MIN_YEAR and year < D.MAX_YEAR and year or nil
end

local function day_of(v)
    v = U.first_value(v)
    return type(v) == "string" and #v == 10 and D.parse(v) and year_of(v:sub(1, 4)) and v or nil
end

local function album_section(env, view)
    local tax = env.tax
    local cursor = M.parse_cursor(env.query.before)
    local newest = cursor == nil and not view.to
    local entries, older = {}, nil
    -- A page can be all photos that stand with a memory elsewhere: then look further.
    for _ = 1, 5 do
        local batch
        batch, older = M.entries(tax, view, M.PAGE, cursor)
        local right = {}
        for _, e in ipairs(batch) do if e.kind == "memory" or M.found(view.find, e) then right[#right + 1] = e end end
        entries = M.with_photos(tax, right, view.person, view.find and function(day)
            return (not view.year or day:sub(1, 4) == int(view.year)) and (not view.to or day <= view.to)
        end)
        if #entries > 0 or not older then break end
        cursor = M.parse_cursor(older)
    end
    M.add_people(env, entries)
    local of_event = {}
    for _, e in ipairs(entries) do if e.in_event then of_event[#of_event + 1] = e end end
    local events = M.events_of(env, of_event)
    for _, e in ipairs(of_event) do e.event = events[e.id] end

    local this_year = D.parse(env.today)
    -- All of the chosen year is on this page: its months are those that stand here.
    local whole = newest and not older
    local years, found, months = {}, years_of(tax, view.person, not whole and view.year or nil)
    if #found > 1 or view.year or found[1] and found[1] ~= this_year then
        years[1] = { label = "All years", url = M.url({ person = view.person, find = view.find }), on = not view.year }
        for _, y in ipairs(found) do
            years[#years + 1] = { label = int(y), url = M.url({ person = view.person, year = y, find = view.find }), on = view.year == y }
        end
    end
    if whole then for _, month in ipairs(M.months(entries)) do months[month.month] = true end end
    -- Of a search that goes on after this page nobody knows them.
    local jump = view.year and (whole or not view.find) and M.months_nav(view, months, whole) or ""

    local body
    if view.find and #entries == 0 and newest then
        body = ""
    elseif #entries > 0 then
        body = (view.to and ('<p class="fh-muted">From ' .. date_text(view.to) .. " back. " .. U.link(M.url({ person = view.person, year = view.year, find = view.find }), "Show newer ones") .. "</p>") or "") .. album_html(entries, env, view.person, view.find)
    elseif not newest then
        body = '<p class="fh-muted">There is nothing older.</p>'
    elseif view.year or view.person then
        local person = person_of(env, view.person)
        body = '<p class="fh-muted">Nothing' .. (person and (" of " .. esc(person.short)) or "") .. (view.year and (" from " .. int(view.year)) or "")
            .. " yet. " .. (view.year and person and (U.link(M.url({ person = person.id }), "Everything of " .. person.short) .. " or " .. U.link(M.url({ year = view.year }), "everyone in " .. int(view.year)))
                or U.link(M.url({}), "Show everything")) .. "</p>"
    elseif env.can_write then
        body = '<p class="fh-muted">The album is empty. Write down the last thing that made you laugh, or add a photo above. '
            .. "Everything you keep here comes back a year later, on the same day.</p>"
    else
        body = '<p class="fh-muted">The album is empty.</p>'
    end
    local far = cursor and cursor[5]
    if far and far.offset > M.MAX_OFFSET then
        body = body .. '<p class="fh-muted">Photos without a date are listed up to here. Give a photo the day it was taken, and it moves to its year.</p>'
    end
    local foot = {}
    if older then
        -- Not "Older", which could be taken for more of the month above it.
        local last = entries[#entries]
        foot[#foot + 1] = U.link(M.url({ person = view.person, year = view.year, find = view.find, to = view.to, before = older }), last and "Before " .. date_text(last.day) or "Older months", "fh-btn")
    end
    if not newest then foot[#foot + 1] = U.link(M.url({ person = view.person, year = view.year, find = view.find }), "Back to the newest", "fh-btn") end
    local unfiled, n = "", 0
    if not view.year and not view.person and not view.find and newest then unfiled, n = M.unfiled_html(env) end
    -- They stand below the album, which may be long.
    local hint = n > 0 and #entries > 3 and '<p class="fh-unfiled__hint">' .. M.unfiled_text(n) .. ". " .. U.link("#unfiled", n == 1 and "Look at it" or "Look at them", "fh-btn") .. "</p>" or ""
    local back, back_text = M.way_back(env)
    if back and not env.query.event then hint = '<p id="way-back">' .. U.link(back, back_text, "fh-btn") .. "</p>" .. hint end
    return U.section("album", "Album", hint .. (#years > 0 and chips("Jump to a year", years) or "") .. jump .. (view.find and M.found_html(env, view, entries, not whole) or "") .. '<div class="fh-album" data-lightbox-scope>' .. body .. "</div>"
        .. (#foot > 0 and ('<p class="fh-actions">' .. table.concat(foot, " ") .. "</p>") or "")
        .. unfiled), #entries > 0
end

-- n of the entries, spread evenly over them.
function M.spread(list, n)
    if #list <= n then return list end
    if n <= 1 then return { n == 1 and list[1] or nil } end
    local out = {}
    for i = 1, n do out[i] = list[math.floor((i - 1) * (#list - 1) / (n - 1) + 0.5) + 1] end
    return out
end

-- The photos of a month that go on paper, as a set: all that have words, then the ones that
-- say who is on them, then the rest, up to `room` of these two.
function M.for_paper(photos, room)
    local kinds, out, n = { {}, {}, {} }, {}, 0
    for _, p in ipairs(photos) do table.insert(kinds[M.caption(p.name) and 1 or #(p.people or {}) > 0 and 2 or 3], p) end
    for i, list in ipairs(kinds) do
        for _, p in ipairs(i == 1 and list or M.spread(list, math.max(0, room - n))) do
            out[p] = true
            if i > 1 then n = n + 1 end
        end
    end
    return out
end

-- What she has chosen for the printed year, over what the hub picks: one key for each entry,
-- "print:2025:out:m7" or "print:2025:in:12", so that two people choosing at once lose nothing.
-- "m7" is the memory 7, "12" the photo 12. Returns { key = "out" or "in" }.
-- The print of one person has its own, "print:2025:p4:out:m7": what the family leaves out may
-- be just the page of the one it is about.
local function print_head(year, person)
    return "print:" .. int(year) .. ":" .. (person and ("p" .. int(person) .. ":") or "")
end
function M.print_choices(year, person)
    local out, head = {}, print_head(year, person)
    for _, k in ipairs(mah.kv.list(head) or {}) do
        local choice, key = k:sub(#head + 1):match("^(%a+):(m?%d+)$")
        if choice and out[key] ~= "out" then out[key] = choice end
    end
    return out
end

function M.choose_print(year, key, choice, person)
    local head = print_head(year, person)
    for _, c in ipairs({ "in", "out" }) do
        if c == choice then mah.kv.set(head .. c .. ":" .. key, true) else mah.kv.delete(head .. c .. ":" .. key) end
    end
end

-- One year from January to December, for paper, day by day: every memory with its photos,
-- and of the other photos of each month a choice. Any of it can be left out, and what is not
-- on paper waits below its month. The choice of the hub does not move with hers.
local function print_html(env, view)
    local choices = M.print_choices(view.year, view.person)
    -- What of this page was chosen by hand, for the line on top.
    local gone, put, by_hand, counted = { photo = 0, memory = 0 }, 0, {}, {}
    local function key(e) return (e.kind == "memory" and "m" or "") .. int(e.id) end
    local function count(e)
        local choice = choices[key(e)]
        -- A photo can belong to two memories.
        if not choice or counted[key(e)] then return end
        counted[key(e)] = true
        by_hand[#by_hand + 1] = key(e)
        if choice == "in" then put = put + 1 else
            local kind = e.kind == "memory" and "memory" or "photo"
            gone[kind] = gone[kind] + 1
        end
    end
    local found, cut = M.entries(env.tax, view, 3000)
    local person = person_of(env, view.person)
    local entries = M.with_photos(env.tax, found, view.person)
    M.add_people(env, entries)
    local months, parts, memories, photos, picked, rows = M.months(entries), {}, 0, 0, false, 0
    local function name_of(e) return e.kind == "memory" and M.cut(M.title(e), 90) or alt_text(e) end
    -- `own` is whether the hub would have it on paper by itself: going back to that is no choice.
    local function button(on, own, e, name, label)
        if not env.can_write then return "" end
        return U.action(label or on and "Put in" or "Leave out", { op = "print", year = view.year, person = view.person, key = key(e), on = on, choice = on ~= own and (on and "in" or "out") or nil, name = M.cut(name, 60) },
            { class = "fh-book__leave", name = name })
    end
    for i = #months, 1, -1 do
        local month, items, last, others = months[i], {}, nil, {}
        local some, chosen = M.for_paper(month.photos, M.PRINT_MONTH), {}
        local function other(e, name, own, day)
            others[#others + 1] = '<li data-key="print-' .. key(e) .. '">'
                .. (e.kind == "memory" and ('<p class="fh-memory__text">' .. esc(name) .. "</p>") or picture(e))
                .. (e.kind ~= "memory" and M.caption(e.name) and ('<p class="fh-pics__caption" aria-hidden="true">' .. esc(M.caption(e.name)) .. "</p>") or "")
                .. '<p class="fh-memory__by">' .. U.time(day or e.day, day or e.day) .. "</p>" .. button(true, own, e, name) .. "</li>"
        end
        for _, e in ipairs(month.entries) do
            local choice = choices[key(e)]
            count(e)
            if choice ~= "out" and (e.kind == "memory" or some[e] or choice == "in") then
                chosen[#chosen + 1] = e
            else
                picked = picked or not choice
                other(e, name_of(e), e.kind == "memory" or some[e] == true)
            end
        end
        local function by_day(a, b)
            if a.day ~= b.day then return a.day < b.day end
            if a.kind ~= b.kind then return a.kind == "memory" or b.kind ~= "memory" and a.kind < b.kind end
            return a.id < b.id
        end
        table.sort(chosen, by_day)
        -- The photos between two memories stand in rows of their own: small enough to fill a page
        -- to its end.
        local loose, html = {}, {}
        local function place_loose()
            for _, row in ipairs(M.rows(loose)) do
                local cells = {}
                for j, p in ipairs(row) do cells[j] = M.row_item(p) .. html[p] .. "</li>" end
                items[#items + 1] = '<li><ul class="fh-pics fh-row" role="list">' .. table.concat(cells) .. "</ul></li>"
            end
            loose, last = {}, nil
        end
        for _, e in ipairs(chosen) do
            if e.kind == "memory" then
                place_loose()
                local own, names, still = {}, {}, {}
                for _, p in ipairs(e.photos or {}) do if not is_kind(p, "video") then still[#still + 1] = p end end
                -- Of the forty of one holiday as many as of a month.
                local few = M.for_paper(still, M.PRINT_MONTH)
                for n, p in ipairs(e.photos or {}) do
                    if is_kind(p, "video") then break end
                    -- Several photos of one memory have the same words: they are told apart by number.
                    names[p] = M.caption(p.name) or "photo " .. int(n) .. " of " .. M.cut(M.title(e), 90)
                    count(p)
                    local choice, hub = choices[key(p)], few[p] == true
                    if choice == "out" or not hub and choice ~= "in" then
                        picked = picked or not choice
                        other(p, names[p], hub, e.day)
                    else own[#own + 1] = p end
                end
                e.photos, memories, photos = own, memories + 1, photos + #own
                items[#items + 1] = memory_card(e, env, { print = true, leave = function(one)
                    return button(false, one == e or few[one] == true, one, names[one] or name_of(one), one == e and #own > 0 and "Leave out the memory" or nil)
                end })
            else
                photos = photos + 1
                -- The day and the people once, not under each photo of an afternoon.
                local line, caption = by_line(e, e.day), M.caption(e.name)
                loose[#loose + 1] = e
                html[e] = ' data-key="print-' .. key(e) .. '">' .. picture(e, { eager = true, size = 600 })
                    .. (caption and ('<p class="fh-pics__caption" aria-hidden="true">' .. esc(caption) .. "</p>") or "") .. (line ~= last and line or "") .. M.its_memory(e, true)
                    .. button(false, some[e] == true, e, name_of(e))
                last = line
            end
        end
        place_loose()
        rows = rows + #items
        local id = int(month.month)
        parts[#parts + 1] = '<section class="fh-book__month' .. (#items == 0 and " fh-book__month--none" or "") .. '" id="print-' .. id .. '"><h3 class="fh-album__month">' .. D.MONTH_NAMES[month.month] .. "</h3>"
            .. (#items > 0 and ('<ul class="fh-book__days" role="list">' .. table.concat(items) .. "</ul>") or '<p class="fh-muted">Nothing of this month is on paper.</p>')
            .. (#others > 0 and ('<details class="fh-more fh-book__others" id="others-' .. id .. '"><summary class="fh-btn"><span class="fh-more__open">Show the others (' .. #others
                .. ')</span><span class="fh-more__close">Hide the others</span></summary><ul class="fh-pics" role="list">' .. table.concat(others) .. "</ul></details>") or "") .. "</section>"
    end
    local function memories_text(n) return n == 1 and "1 memory" or (int(n) .. " memories") end
    local hint = memories_text(memories) .. ", " .. photos_text(photos) .. "."
    if picked or cut then
        hint = hint .. " Extra photos wait below each month."
    end
    local hers = {}
    if gone.memory + gone.photo > 0 then
        hers[1] = "left out " .. (gone.memory > 0 and memories_text(gone.memory) or "") .. (gone.memory > 0 and gone.photo > 0 and " and " or "") .. (gone.photo > 0 and photos_text(gone.photo) or "")
    end
    if put > 0 then hers[#hers + 1] = "put in " .. photos_text(put):gsub(" ", " more ") end
    return '<div class="fh-print"><div class="fh-print__bar"><p>' .. esc(hint) .. "</p>"
        .. (#hers > 0 and ('<p id="print-hers">You ' .. table.concat(hers, " and ") .. ". This is kept, for " .. (person and "this print of " .. esc(person.short) .. " only" or "all of you") .. ".</p>") or "") .. '<p class="fh-actions">'
        .. (#months > 0 and '<button type="button" class="fh-btn fh-btn--main" data-fh-print>Print or save as PDF</button><span class="fh-sr-only" id="print-wait" role="status"></span>' or "")
        .. (#hers > 0 and env.can_write and U.action("Forget these choices", { op = "print_reset", year = view.year, person = view.person, keys = by_hand }) or "")
        .. U.link(M.url({ person = view.person, year = view.year }), "Back to the album", "fh-btn") .. "</p></div>"
        .. '<article class="fh-book" data-lightbox-scope><h2 class="fh-book__title">' .. (person and (esc(person.short) .. ", ") or "Our ") .. int(view.year) .. "</h2>"
        .. (#months > 0 and ('<div class="fh-book__year' .. (rows == 1 and " fh-book__year--one" or "") .. '">' .. table.concat(parts) .. "</div>") or '<p class="fh-muted">Nothing from this year yet.</p>') .. "</article></div>"
end

function M.body(env)
    local person = person_of(env, U.positive_int(env.query.person))
    local view = { person = person and person.id, year = year_of(env.query.year), to = day_of(env.query.to) }
    if view.year and U.first_value(env.query.print) == "1" then return print_html(env, view) end

    view.find = M.find_arg(env.query.find)
    local browsing = view.year or view.to or view.find or M.parse_cursor(env.query.before)
    local album, filled = album_section(env, view)
    local event = env.query.event and M.form_event(env) or nil
    -- In one year the phone has the button all the same: there the form is one line.
    local parts, form = {}, env.can_write and not browsing
    if form then parts[#parts + 1] = form_html(env, view.person, not filled or event, event)
    elseif env.can_write and view.year then parts[1] = '<div class="fh-narrow">' .. form_html(env, view.person) .. "</div>" end
    local filter = ""
    if #env.people > 0 then
        local items = { { label = "Everyone", url = M.url({ year = view.year, find = view.find }), on = not person } }
        for _, p in ipairs(env.people) do
            items[#items + 1] = { label = p.short, url = M.url({ person = p.id, year = view.year, find = view.find }), on = p.id == view.person }
        end
        filter = chips("Filter by person", items)
    end
    -- An album with nothing in it has nothing to find.
    if filled or browsing then filter = '<div class="fh-look">' .. filter .. M.find_form(view) .. "</div>" end
    parts[#parts + 1] = filter
    if not browsing then
        local back = M.look_back(env, view.person, true)
        if back then
            parts[#parts + 1] = M.then_html(back, env, view.person)
            -- On a laptop they stand side by side, or the form pushes it out of sight.
            if form then parts = { '<div class="fh-beside">' .. table.concat(parts) .. "</div>" } end
        end
    end
    parts[#parts + 1] = album
    return table.concat(parts)
end

U.PAGES[#U.PAGES + 1] = { key = "memories", path = M.PATH, label = "Memories", order = 30 }

function M.register()
    mah.page("memories", function(ctx)
        return U.page(ctx, { key = "memories", body = M.body, after = function(env) return env.can_write and M.photos_dialog(env) or "" end })
    end, {
        title = "Memories", description = "Sayings, stories and photos, and what happened on this day.",
        menu = false, parent = "index", hide_sidebar = true,
    })
    -- GET api/near?photo_days=2026-12-20,2026-12-21: the memories a photo of these days can join.
    mah.api("GET", "api/near", function(ctx)
        FH.begin()
        local env = { tax = FH.core.taxonomy(), today = mah.util.today() }
        local ok, near = pcall(M.near, env, U.first_value((ctx.query or {}).photo_days))
        ctx.json({ ok = ok, memories = ok and #near > 0 and near or nil })
    end)
    -- GET api/known?hash=...: the day a picture has in the album, when it is there already.
    mah.api("GET", "api/known", function(ctx)
        FH.begin()
        local env, hash = { tax = FH.core.taxonomy(), today = mah.util.today() }, U.first_value((ctx.query or {}).hash)
        local ok, day = pcall(M.day_by_hash, env, tostring(hash or ""))
        ctx.json({ ok = ok, day = ok and day or nil })
    end)
    -- GET api/undated?n=20: photos of the album whose day nobody has looked for yet.
    mah.api("GET", "api/undated", function(ctx)
        FH.begin()
        local ok, answer = pcall(M.day_wanted, FH.core.taxonomy(), U.can_write(ctx), U.positive_int(U.first_value((ctx.query or {}).n)))
        if not ok then mah.log("error", "family-hub photos without a day failed", { error = tostring(answer) }) end
        ctx.json(ok and answer or { ok = false })
    end)
end

FH.css.add([[
.fh-hub textarea.fh-input{min-height:5.5rem;resize:vertical;line-height:1.45}
.fh-remember{display:grid;grid-template-columns:minmax(0,1fr);gap:.6rem;margin:0}
.fh-remember .fh-btn--main{justify-self:start;padding-inline:1.5rem}
.fh-file{position:relative;display:flex;align-items:center;gap:.75rem;font-size:.8125rem}
.fh-hub .fh-file .fh-btn{min-height:3.25rem;padding-inline:1.5rem;font-size:1rem;font-weight:600;gap:.5rem}
.fh-file__input{position:absolute;inset:0;width:100%;height:100%;margin:0;opacity:0;cursor:pointer;font-size:0}
.fh-file__input:hover+.fh-btn{background:var(--fh-soft)}
.fh-file__input:focus-visible+.fh-btn{outline:3px solid var(--fh-link);outline-offset:2px}
.fh-remember .fh-field{min-width:0}
.fh-hub .fh-capture__line>.fh-btn{flex:none;min-width:2.75rem}
.fh-compose__bar,.fh-hub #memory-cancel{display:none}
.fh-chosen__count{font-size:.8125rem;margin:.35rem 0 0}
.fh-chosen{list-style:none;margin:.35rem 0 0;padding:.1rem;display:flex;flex-wrap:wrap;gap:.4rem;max-height:12rem;overflow:auto}
.fh-chosen{scroll-margin:5rem 0 4.5rem}
.fh-chosen:empty,.fh-chosen__count:empty{display:none}
.fh-chosen li{position:relative;width:5rem;height:5rem;border-radius:.375rem;overflow:hidden;background:var(--fh-soft);font-size:.6875rem;line-height:1.2;overflow-wrap:anywhere}
.fh-chosen img{display:block;width:100%;height:100%;object-fit:cover}
.fh-chosen li>span{display:block;padding:.3rem;margin-top:1.75rem}
.fh-hub .fh-chosen button{position:absolute;top:0;right:0;width:2.75rem;height:2.75rem;padding:0;border:0;background:none;color:inherit;font:inherit;cursor:pointer;display:flex;justify-content:flex-end;align-items:flex-start}
.fh-chosen button span{width:1.5rem;height:1.5rem;line-height:1.4rem;margin:.15rem;border-radius:50%;text-align:center;font-size:1.125rem;background:var(--fh-surface);color:var(--fh-ink);box-shadow:0 0 0 1px var(--fh-line)}
.fh-hub .fh-chosen button:focus-visible{outline:3px solid var(--fh-link);outline-offset:-3px;border-radius:.375rem}
[data-lightbox-media]~* a:is([x-text$="getCurrentItem()?.name"],[x-text$="getCurrentItem()?.ownerName"]):not([style*="none"]){display:block;max-width:min(40rem,92vw);white-space:normal;overflow-wrap:anywhere}
.fh-near .fh-btn{display:block;width:100%;text-align:left;white-space:normal;margin:0 0 .35rem}
.fh-seen{display:inline-flex;align-items:center;min-height:2.75rem;padding:0 .4rem;font-size:.8125rem}
.fh-remember__end{display:flex;flex-wrap:wrap;align-items:flex-end;gap:.6rem}.fh-remember__end .fh-whom{flex:1 0 100%;min-width:0}
.fh-remember__end .fh-field{flex:0 1 13rem}
.fh-hub .fh-remember__end>.fh-when{order:1;flex:1 0 100%;margin:0}
.fh-hub .fh-kinds .fh-muted,.fh-hub .fh-from,.fh-draft p{font-size:.8125rem;margin:.15rem 0 0}
.fh-hub .fh-whom{margin:0;min-width:0}
.fh-whom .fh-muted{flex:1 0 100%}
.fh-whom input:checked+span::before{content:"\2713\00a0";content:"\2713\00a0"/""}
.fh-from:empty{display:none}
.fh-draft{display:flex;align-items:center;gap:.75rem;justify-content:space-between;background:var(--fh-soft);border-radius:.375rem;padding:.25rem .25rem .25rem .75rem}
.fh-draft[hidden]{display:none}
.fh-draft p{margin:0}
.fh-draft .fh-btn{flex:none}
.fh-album__year{display:flex;align-items:center;justify-content:space-between;gap:1rem;margin:1.5rem 0 0;padding-top:.75rem;border-top:1px solid var(--fh-line)}
.fh-album__year:first-child{margin-top:0;padding-top:0;border-top:0}
.fh-album__year h3{font-size:1.75rem;font-weight:700;line-height:1.2;margin:0}
.fh-pics__caption{font-size:.8125rem;line-height:1.3;color:var(--fh-muted);margin:.15rem 0 .25rem;overflow-wrap:anywhere}
.fh-pics__caption>span:first-child:not(.fh-memory__who,.fh-pics__day){display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;overflow:hidden}
.fh-month{min-width:0}
.fh-album__month{font-size:1rem;font-weight:600;color:var(--fh-muted);margin:.9rem 0 .5rem;scroll-margin-top:5rem}
.fh-find{display:flex;gap:.4rem;margin:0 0 .75rem}
.fh-find .fh-input{flex:1;min-width:0}
.fh-find .fh-btn{flex:none}
.fh-hub .fh-months a{border:0;background:none;color:var(--fh-link);min-width:2.75rem;padding-inline:.4rem;justify-content:center;text-decoration:underline}
.fh-months ul{gap:0;margin-top:-.5rem}
.fh-found{display:flex;flex-wrap:wrap;align-items:center;gap:.25rem .75rem;margin:0 0 .75rem}
.fh-event[hidden]{display:none}
.fh-capture .fh-event{margin-top:.4rem}
#memory-text{scroll-margin-top:7rem}
.fh-remember__end .fh-event{flex:1 0 100%;min-width:0}
.fh-hub .fh-event p{margin:0 0 .35rem}
.fh-event:has(:checked)>p{display:none}
.fh-event input:checked+span::before{content:"\2713\00a0";content:"\2713\00a0"/""}
.fh-loose{min-width:0}
.fh-pics li{position:relative}
.fh-pics__foot{display:flex;justify-content:space-between;align-items:flex-start;min-height:2.75rem}
.fh-pics__foot .fh-pics__caption{flex:1;min-width:0;padding-top:.3rem;margin:0 0 .25rem}
.fh-hub .fh-pics__dots{flex:none;width:2.75rem;height:2.75rem;margin:0 -.35rem 0 -.6rem;padding:0;border:0;background:none;color:var(--fh-muted);font:inherit;font-size:1.25rem;line-height:1;cursor:pointer;border-radius:.375rem}
.fh-hub .fh-pics__dots:hover{background:var(--fh-soft);color:var(--fh-ink)}
.fh-pics__day{white-space:nowrap}
@media (max-width:23.99rem){.fh-pics__foot .fh-pics__day{white-space:normal}}
.fh-hub .fh-pics__with{line-height:1.5;margin:0 0 .5rem}
.fh-hub p.fh-pics__day{white-space:normal}
.fh-hub .fh-pics__set{display:block;min-height:2.75rem;padding:.3rem 0;font-size:.8125rem;line-height:1.3;text-align:left}
.fh-pics__foot>div{flex:1;min-width:0}
.fh-memory__rest{margin:0}.fh-memory__rest .fh-memory__body,.fh-memory__rest .fh-memory__text{margin-top:.25rem}
.fh-memory__rest[open]{position:relative;padding-bottom:3.25rem}.fh-hub .fh-memory__rest[open]>summary{position:absolute;bottom:0;left:0;margin:0}
.fh-memory p:has(+.fh-memory__rest[open]) .fh-memory__cut{display:none}
.fh-unfiled__box{margin-top:1rem;padding-top:.75rem;border-top:1px solid var(--fh-line)}.fh-unfiled__box>p{margin:0 0 .35rem}
.fh-unfiled .fh-tickpics ul{grid-template-columns:repeat(auto-fill,minmax(6.5rem,8rem));max-height:28rem}
.fh-unfiled .fh-tickpic:has(:checked) img{outline:3px solid var(--fh-link);outline-offset:-1px}
.fh-hub .fh-pics__dots:focus-visible{outline:3px solid var(--fh-link);outline-offset:-3px;border-radius:.375rem}
.fh-tickpics{border:0;margin:0;padding:0;min-width:0}
.fh-tickpics legend{font-size:.8125rem;color:var(--fh-muted);padding:0;margin:0 0 .25rem}
.fh-tickpics ul{list-style:none;margin:0;padding:.2rem;display:grid;grid-template-columns:repeat(auto-fill,minmax(5rem,1fr));gap:.4rem;max-height:15rem;overflow:auto}
.fh-tickpics li{min-width:0}
.fh-tickpic{display:block;cursor:pointer;font-size:.8125rem;overflow-wrap:anywhere}
.fh-tickpic img{display:block;width:100%;aspect-ratio:1;object-fit:cover;border-radius:.375rem;background:var(--fh-soft)}
.fh-tickpic>span:last-child{display:flex;align-items:center;gap:.3rem;min-height:1.75rem;white-space:nowrap}
.fh-tickpic input{width:1.25rem;height:1.25rem;margin:0;flex:none;border-color:#57534e}
.fh-pop .fh-tickpic:has(:checked) img{opacity:.35}
.fh-dialog .fh-tickpic:has(:checked) img{outline:3px solid var(--fh-link);outline-offset:-1px}
.fh-dialog{border:1px solid var(--fh-line);border-radius:.75rem;background:var(--fh-surface);color:var(--fh-ink);width:min(34rem,calc(100vw - 1rem));max-height:calc(100dvh - 1rem);box-sizing:border-box;padding:1rem;margin:auto;overflow:auto}
.fh-dialog::backdrop{background:rgb(0 0 0/.45)}
.fh-dialog h2:focus{outline:none}
.fh-dialog .fh-actions,.fh-dialog .fh-reveal{margin:0}
.fh-dialog>.fh-reveal{margin-top:.75rem;padding-top:.75rem;border-top:1px solid var(--fh-line)}
.fh-lookback{margin:0 0 .75rem}
.fh-unfiled__hint{display:flex;flex-wrap:wrap;align-items:center;gap:.25rem .75rem;margin:0 0 .75rem}
.fh-lookback a{display:inline-block;padding:.3rem 0}
.fh-memories,.fh-thens{list-style:none;margin:0 0 .75rem;padding:0;display:grid;gap:.75rem}
.fh-memory{border:1px solid var(--fh-line);border-left:4px solid var(--fh-people);border-radius:0 .5rem .5rem 0;background:var(--fh-surface);padding:.75rem .9rem;min-width:0;display:flex;flex-direction:column;gap:.5rem}
.fh-memory{scroll-margin-top:5rem}
.fh-memory:target,.fh-pics li:target{outline:3px solid var(--fh-link);outline-offset:2px}
.fh-pics li{scroll-margin-top:5rem}
.fh-memory p{margin:0;overflow-wrap:anywhere}
.fh-memory__text{font-size:1.1875rem;line-height:1.4;font-weight:500}
.fh-memory__text--long,.fh-memory__body{white-space:pre-line}
.fh-memory__text--long{font-size:1.0625rem;font-weight:400;line-height:1.55}
.fh-memory__body{line-height:1.55}
.fh-memory__foot{display:flex;align-items:center;gap:.5rem;justify-content:space-between;margin-top:auto}
.fh-memory__foot .fh-memory__by{flex:1;min-width:0}
.fh-memory__foot .fh-pop summary{min-height:2.75rem}
.fh-hub .fh-memory__by{font-size:.875rem;color:var(--fh-muted);margin:0}
.fh-memory__who{color:var(--fh-ink);font-weight:600}
.fh-pics{list-style:none;margin:0;padding:0;display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:.35rem}
.fh-pics li{min-width:0}
.fh-pics--one{grid-template-columns:minmax(0,1fr)}
:is(.fh-pics--two,.fh-pics--pairs){grid-template-columns:repeat(2,minmax(0,1fr))}
.fh-memory .fh-pics--two{grid-template-columns:minmax(0,1fr)}
.fh-pics--small{grid-template-columns:repeat(4,minmax(0,1fr));max-width:24rem}
.fh-hub .fh-pic{display:block;aspect-ratio:1;border-radius:.375rem;overflow:hidden;background:var(--fh-soft);color:var(--fh-muted);font-size:.75rem;text-decoration:none}
.fh-pic img{display:block;width:100%;height:100%;object-fit:cover;object-position:50% 20%}
.fh-pics--lead>li:first-child{grid-column:1/-1}
.fh-pic--video{position:relative}
.fh-hub .fh-toast #fh-undo{flex:none}
.fh-pic__play{position:absolute;inset:0;margin:auto;width:2.75rem;height:2.75rem;border-radius:50%;background:rgb(0 0 0/.6)}
.fh-pic__play::after{content:"";position:absolute;left:1.05rem;top:.8rem;border:.6rem solid transparent;border-left:1rem solid #fff;border-right:0}
.fh-hub :is(.fh-pics--one,.fh-memory .fh-pics--two,.fh-pics--lead>li:first-child) .fh-pic{aspect-ratio:auto}
:is(.fh-pics--one,.fh-memory .fh-pics--two,.fh-pics--lead>li:first-child) .fh-pic img{height:auto;aspect-ratio:auto 4/3;max-height:min(34rem,75vh);object-fit:contain}
.fh-hub .fh-pic--file{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:.25rem;padding:.4rem;box-sizing:border-box;border:1px solid var(--fh-line);text-align:center;overflow-wrap:anywhere;color:var(--fh-link)}
.fh-pic--file span:first-child{font-size:1.75rem;line-height:1}
.fh-more{margin:.35rem 0 .75rem}
.fh-more>summary{list-style:none}
.fh-more>summary::-webkit-details-marker{display:none}
.fh-more[open]>summary{margin-bottom:.35rem}
.fh-more[open] .fh-more__open,.fh-more:not([open]) .fh-more__close{display:none}
.fh-agos{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,18rem),1fr));gap:.75rem 1.5rem}
.fh-ago .fh-section__sub{margin-top:0}
.fh-ago .fh-thens{margin-bottom:.35rem}
.fh-then{display:flex;gap:.75rem;align-items:flex-start}
.fh-hub .fh-then>.fh-pic{flex:0 0 6rem;width:6rem}
.fh-then__main{min-width:0;flex:1}
.fh-then .fh-memory__text{font-size:1.0625rem;margin:0}
.fh-hub .fh-then .fh-memory__text a{display:block;color:var(--fh-ink);text-decoration:none;padding:.35rem 0}
.fh-hub .fh-then .fh-memory__text a:hover{text-decoration:underline}
.fh-hub .fh-ago .fh-memory__by a{display:inline-block;padding:.65rem 0;color:var(--fh-ink)}
.fh-thenline{margin:.75rem 0;padding:.6rem .75rem;border-radius:.5rem;border-left:4px solid var(--fh-people);background:var(--fh-soft)}
.fh-hub .fh-thenline__title{font-size:.8125rem;font-weight:600;color:var(--fh-muted);margin:0 0 .35rem}
.fh-thenline__row{display:flex;flex-wrap:wrap;gap:.6rem .9rem;align-items:center}
.fh-hub .fh-thenline a{color:var(--fh-ink);text-decoration:none}
.fh-hub .fh-thenline a:not(.fh-btn):hover{text-decoration:underline}
.fh-hub .fh-thenline .fh-thenline__main{display:flex;gap:.75rem;align-items:center;flex:1 1 15rem;min-width:0;min-height:2.75rem}
.fh-hub .fh-thenline .fh-thenline__main:not(:has(img)){flex-basis:10rem}
.fh-thenline img{display:block;flex:none;width:4rem;height:4rem;object-fit:cover;border-radius:.375rem;background:var(--fh-line)}
.fh-thenline__main>span{min-width:0;overflow-wrap:anywhere}
.fh-thenline__text{font-weight:600;line-height:1.35}
.fh-thenline__text,.fh-thenline__story,.fh-thenline__words,.fh-then__story{display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:2;overflow:hidden}
.fh-thenline__text{-webkit-line-clamp:3}
.fh-thenline__story{font-size:.875rem;line-height:1.35;margin-top:.1rem}
.fh-hub .fh-then__story{margin:0 0 .25rem;line-height:1.45;-webkit-line-clamp:3}
.fh-then__pic{flex:0 0 6rem;width:6rem}
.fh-thenline__by{display:block;font-size:.8125rem;color:var(--fh-muted);margin-top:.15rem}
.fh-thenline ul{list-style:none;margin:0;padding:0;display:flex;flex-wrap:wrap;gap:.5rem;align-items:flex-start;min-width:0}
.fh-thenline li:not(:has(.fh-btn)){flex:1 1 4rem;max-width:5.5rem;min-width:0}
.fh-thenline li a:not(.fh-btn){display:block;overflow-wrap:anywhere;text-align:center;font-size:.75rem;line-height:1.3}
.fh-thenline li.fh-thenline__said{flex:1 1 9rem;max-width:16rem}
.fh-hub .fh-thenline .fh-thenline__said a{display:flex;flex-direction:column;justify-content:center;min-height:3.25rem;text-align:left}
.fh-thenline .fh-thenline__said .fh-thenline__words{font-size:.8125rem;font-weight:600}
.fh-thenline li img{width:3.25rem;height:3.25rem;margin:0 auto .15rem}
.fh-hub .fh-book__leave{display:block;min-height:2.75rem;margin:0;padding:0 .5rem 0 0;border:0;background:none;color:var(--fh-link);font:inherit;font-size:.8125rem;text-align:left;text-decoration:underline;cursor:pointer}
.fh-hub .fh-book__leave:focus-visible{outline:3px solid var(--fh-link);outline-offset:-3px;border-radius:.375rem}
.fh-hub .fh-book__others .fh-pics{grid-template-columns:repeat(auto-fill,minmax(7rem,1fr))!important;gap:.6rem;margin-top:.5rem}
.fh-book__others .fh-memory__text{font-size:.9375rem;margin:0}
.fh-print__bar{border:1px solid var(--fh-line);border-radius:.5rem;padding:.5rem 1rem .75rem;margin:0 0 1rem;background:var(--fh-soft)}
.fh-print__bar p{margin:0 0 .25rem}
.fh-book{max-width:46rem;margin:0 auto}
.fh-book__title{font-size:2.25rem;font-weight:700;line-height:1.1;margin:1.5rem 0 1rem;text-align:center}
.fh-book .fh-album__month{font-size:1.375rem;color:var(--fh-ink);margin:1.5rem 0 .6rem;break-after:avoid}
.fh-book__month:first-child .fh-album__month{margin-top:0}
.fh-book__days{list-style:none;margin:0;padding:0;columns:19rem 2;column-gap:1.25rem}
.fh-book__days>li{margin:0 0 1rem;break-inside:avoid}
.fh-book .fh-memory{border:0;border-left:4px solid var(--fh-people);border-radius:0;padding:.1rem 0 .1rem .8rem}
.fh-hub .fh-book .fh-pics .fh-pic{aspect-ratio:auto}
.fh-book .fh-pic img{height:auto;aspect-ratio:auto 4/3;max-height:26rem;object-fit:contain}
.fh-hub .fh-book .fh-pics .fh-pic{background:none}
/* As high for the width of a column as on paper: what she sees is what is printed. */
.fh-book .fh-row{--h:23.5rem;display:flex;align-items:flex-start}
.fh-book .fh-row>li{flex:calc(var(--r)*100) 1 0;min-width:0;max-width:calc(var(--h)*var(--r))}
.fh-hub .fh-book .fh-row .fh-pic:not(.fh-pic--file){aspect-ratio:var(--r)}
.fh-book .fh-row .fh-pic img{height:100%;aspect-ratio:auto;max-height:none}
.fh-book .fh-memory{position:relative}
@media (min-width:48rem){.fh-narrow{display:none}.fh-look{display:flex;flex-wrap:wrap;column-gap:1.5rem;align-items:flex-start}.fh-look .fh-people-filter{max-width:100%}.fh-look .fh-find{flex:1 0 16rem;max-width:26rem}.fh-pics{grid-template-columns:repeat(6,minmax(0,1fr))}.fh-loose:only-child:not(.fh-loose--few){grid-column:1/-1}.fh-loose:not(:only-child):not(.fh-loose--few) .fh-pics{grid-template-columns:repeat(3,minmax(0,1fr))}.fh-pics--small{grid-template-columns:repeat(4,minmax(0,1fr))}.fh-memory .fh-pics{grid-template-columns:repeat(3,minmax(0,1fr))}:is(.fh-memory,.fh-loose) .fh-pics--one{grid-template-columns:minmax(0,1fr)}:is(.fh-memory,.fh-loose) :is(.fh-pics--two,.fh-pics--pairs){grid-template-columns:repeat(2,minmax(0,1fr))}.fh-album .fh-memories{grid-template-columns:repeat(2,minmax(0,1fr));align-items:start}.fh-album .fh-memories--stacked{grid-auto-rows:1px;row-gap:0}}
@media (min-width:64rem){.fh-beside{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));grid-template-rows:auto 1fr;column-gap:1rem;align-items:start}.fh-beside>.fh-compose{grid-row:1/3}.fh-album{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));column-gap:.75rem}.fh-album>*{grid-column:1/-1}.fh-album>.fh-month--short{grid-column:auto}.fh-album :is(.fh-month--short,.fh-month--alone) .fh-memories{grid-template-columns:minmax(0,1fr)}
.fh-month--alone .fh-loose .fh-pics--one>li{display:grid;grid-template-columns:3fr 2fr;column-gap:1.25rem;align-items:center;border:1px solid var(--fh-line);border-radius:.5rem;background:var(--fh-surface);padding:.75rem}
.fh-month--alone .fh-loose .fh-pics--one .fh-pics__caption{font-size:1.0625rem;line-height:1.5}
.fh-month--alone .fh-memory:has(>.fh-pics){display:grid;grid-template-columns:repeat(2,minmax(0,1fr));grid-template-rows:repeat(4,auto) 1fr;column-gap:1rem}
.fh-month--alone .fh-memory>*{grid-column:1}.fh-month--alone .fh-memory>.fh-pics{grid-column:2;grid-row:1/6}}
@media (max-width:47.99rem){.fh-chosen{flex-wrap:nowrap}.fh-chosen li{flex:none}.fh-file .fh-btn{flex:1}.fh-remember__save{order:2;flex:1 0 100%;position:sticky;bottom:0;z-index:1;background:var(--fh-surface);padding:.4rem 0;box-shadow:0 -1px 0 var(--fh-line)}.fh-remember__save--free,.fh-hub:has(>.fh-toast:not([hidden])) .fh-remember__save{position:static}#memory-form .fh-remember__end :is(input,label){scroll-margin-bottom:4.5rem}.fh-compose{scroll-margin-top:4rem}.fh-compose:not(.fh-compose--open) :is(form,.fh-section__title){display:none}.fh-compose:not(.fh-compose--open) .fh-compose__bar{display:flex;gap:.5rem}.fh-hub #memory-cancel{display:inline-flex;margin-left:.5rem}.fh-compose__bar .fh-btn:first-child{flex:1;text-align:left}.fh-compose:not(.fh-compose--open) .fh-section{padding:.5rem}}
/* On a phone Save stays in sight, and no more than that. Its row ends where Who begins, so it never
   lies over the words or the photos; the script lets go of it where it would lie over a name. */
@media (forced-colors:active){.fh-memory,.fh-pic{border:1px solid CanvasText}}
@page fh-album{margin:1.5cm}
@media print{
.fh-book{page:fh-album}
body:has(.fh-print) :is(.header,.title,.footer,.overlays,#sidebar-disclosure,.fh-print__bar,.fh-book__leave,.fh-book__others,.fh-book__month--none,.fh-notice){display:none!important}
body:has(.fh-print),body:has(.fh-print) :is(.content,.main,.fh-hub){display:block!important;padding:0!important;margin:0!important;background:#fff!important}
.fh-book{max-width:none}
.fh-book__title{margin-top:0}
.fh-book .fh-album__month{break-after:avoid;margin-top:.8cm}
.fh-book__month:first-child .fh-album__month{margin-top:0}
.fh-book__year{columns:2;column-gap:.8cm;column-fill:balance}
.fh-book__year--one{columns:1;max-width:12cm;margin:0 auto}
.fh-book__days{columns:auto}
.fh-book__days>li{margin:0 0 .5cm}
.fh-book .fh-memory{display:block;border:0;padding:0}
.fh-book .fh-memory--long{break-inside:auto}
/* Each part has its piece of the bar: where the next one goes to another column, it ends with this one. */
.fh-book .fh-memory>*{margin:0;padding:0 0 .2cm .35cm;border-left:3px solid #be185d}
.fh-book .fh-memory>:last-child,.fh-book .fh-memory__foot{padding-bottom:0}
.fh-book__first>:not(:last-child){margin-bottom:.2cm}
.fh-book .fh-memory p{orphans:3;widows:3}
.fh-book .fh-memory__text:not(.fh-memory__text--long){break-inside:avoid;break-after:avoid}
.fh-book .fh-memory__foot{break-inside:avoid;break-before:avoid}
.fh-book .fh-pics{gap:.2cm}
.fh-book__first{break-inside:avoid}
.fh-book .fh-pics,.fh-book .fh-pics li{break-inside:avoid}
.fh-book .fh-row{--h:9cm}
}
]])
