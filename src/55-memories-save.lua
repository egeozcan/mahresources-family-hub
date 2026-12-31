-- Saving, changing and deleting memories and photos: the ops behind the Memories page
-- and behind a memory from the capture box. src/54-memories.lua reads and shows them.
--
-- Every change has an undo, except for deleting a photo for good. Files are deleted
-- after the op is through (`drop`, see src/36-actions.lua), and only ones that are
-- nowhere else.

local M = FH.memories
local D, U, A = FH.dates, FH.ui, FH.actions
local int = U.int
local flat, person_of, run, ids_of = M.lib.flat, M.lib.person_of, M.lib.run, M.lib.ids_of
local has, photos_text, FIRST_DAY, off = M.lib.has, M.lib.photos_text, M.lib.FIRST_DAY, M.lib.off

local function same_people(a, b)
    for _, p in ipairs(a) do
        if not has(b, p.id) then return false end
    end
    return #a == #b
end

-- The people a form names: person_ids, or the one person_id. Each once.
local function people_arg(args, env)
    local out = {}
    for _, v in ipairs(type(args.person_ids) == "table" and args.person_ids or { args.person_id }) do
        local p = A.person(v, env)
        if p and not has(out, p.id) then out[#out + 1] = p end
    end
    return out
end

-- The one it stands under first stays the first when others are ticked with them.
local function first_stays(before, people)
    for i, p in ipairs(people) do
        if before[1] and p.id == before[1].id then table.insert(people, 1, table.remove(people, i)) break end
    end
    return people
end

-- Files an entry under these people instead of the ones it has. An owner that is no
-- person, a trip for example, stays the owner.
local function file_under(env, kind, row, before, people)
    local owner = row.ownerId
    local keep = owner and owner ~= A.nobody() and not person_of(env, owner)
    local add, drop = {}, {}
    for i = keep and 1 or 2, #people do add[#add + 1] = people[i].id end
    local first = not keep and people[1]
    for _, p in ipairs(before) do
        if not has(people, p.id) or first and first.id == p.id then drop[#drop + 1] = p.id end
    end
    local new = keep and owner or first and first.id or A.nobody() or 0
    if new ~= (owner or 0) then A.write(kind, row, { owner_id = new }) end
    if #drop > 0 then A.must(mah.db.remove_groups(kind, row.id, drop)) end
    if #add > 0 then A.must(mah.db.add_groups(kind, row.id, add)) end
end

local function not_ahead(env, date)
    if date and D.diff(env.today, date) > 1 then A.fail("That day is still to come. Choose today or an earlier day.") end
    return date
end

-- A day a picture says about itself, or nil when it is none that can be right.
local function real_day(env, v)
    if type(v) ~= "string" or #v < 10 then return nil end
    local day = M.day_of(v)
    return day and day >= FIRST_DAY and D.diff(env.today, day) <= 1 and day or nil
end

M.lib.real_day = real_day

-- What tells no event from another, besides what FH.asks.words_for leaves out.
local SAYS_LITTLE = {}
for word in ("at of for to in on from by with party day days morning afternoon evening night week weekend time visit trip school work home first last new big"):gmatch("%a+") do SAYS_LITTLE[word] = true end

-- How well a line names an event: the share of the telling words of its title that it has, or 0.
-- Half of them will do, and so does the one word that says what it is, "dentist" of a check-up.
local function names_event(line, title, people)
    local words, telling, hits, what = FH.asks.words_for(title, people), {}, 0, false
    for _, word in ipairs(words) do if not SAYS_LITTLE[word] then telling[#telling + 1] = word end end
    if #telling > 0 then words = telling end
    for _, word in ipairs(words) do
        -- "party" is in "parties" as well, and "art" is not in "article".
        if line:find("[^%w\128-\255]" .. word .. (#word < 5 and "[^%w\128-\255]" or "")) then hits, what = hits + 1, what or FH.capture.is_event(word) end
    end
    return hits > 0 and (what or hits * 2 >= #words) and hits / #words or 0
end

-- The words that tell where they were, in small letters: "Lena said she wants to be a dentist"
-- was at none. Sentence by sentence, or a story would lose all that comes after a "said".
local function told_of(text, today)
    text = text:gsub('"[^"]*"', " "):gsub("\226\128\156.-\226\128\157", " "):gsub("\226\128\158.-\226\128\156", " ")
    local out = {}
    for sentence in (text .. "\n"):gmatch("([^%.!%?\n]*)[%.!%?\n]") do
        local w, upto = FH.capture.told_part(sentence, today)
        for i = 1, upto do out[#out + 1] = w[i].raw end
    end
    return " " .. table.concat(out, " "):lower() .. " "
end

-- The event of that day which the words name, "very brave at the dentist", as { id, title,
-- people }, or nil when they name none, or two of them alike. Whoever takes a child there is not
-- whom the memory is about. `about` are the people of the memory, or else those its words name:
-- an event that has people and none of these is another story.
function M.event_of(env, text, day, about)
    local query = day and FH.util.trim(text) ~= "" and FH.hub.events_query(env.tax, day, { ahead = 1, grid_from = day, grid_to = D.add(day, 1) })
    if not query then return nil end
    local data, persons = FH.hub.fetch({ { key = "events", query = query, complete = true } }), {}
    for i, p in ipairs(env.people) do persons[i] = { id = p.id, name = p.name } end
    data.persons = { items = persons }
    local function child(p) return p.birthday and D.age_on(p.birthday, day, false) < FH.hub.IS_GROWN end
    local line, named, best, most, alike = told_of(text, env.today), about and #about > 0 and about or FH.capture.all_mentioned(text, env.people), nil, 0, false
    for _, item in ipairs(FH.hub.agenda(day, data, day, D.add(day, 1))) do
        local fits = item.rule == "event_date" and not item.shift and item.id ~= env.gone and names_event(line, item.title, env.people) or 0
        local people, all = { person_of(env, item.owner_id) }, {}
        if fits > 0 then
            local taken = people[1] and child(people[1])
            all[1] = people[1]
            for _, id in ipairs(item.company or {}) do
                local p = person_of(env, id)
                if p and not has(people, id) and not (taken and not child(p)) then people[#people + 1] = p end
                all[#all + 1] = p
            end
            local shared = #named == 0 or #all == 0
            for _, p in ipairs(named) do shared = shared or has(all, p.id) end
            if not shared then fits = 0 end
        end
        if fits > 0 then
            -- Of two the one of somebody the words name.
            for _, p in ipairs(named) do fits = fits + (has(people, p.id) and 1 or 0) end
            if fits > most then best, most, alike = { id = item.id, title = item.title, people = people }, fits, false elseif fits == most then alike = true end
        end
    end
    return not alike and best or nil
end

-- The words for it, in the line above the button and in the message.
function M.event_text(event, saved)
    if not event then return "" end
    return saved and " The event “" .. M.cut(event.title, 40) .. "” leads to it." or "with the event “" .. M.cut(event.title, 40) .. "”"
end

-- "a.jpg is not a picture and was left out.", or nothing.
local function left_out_text(names)
    if #names == 0 then return "" end
    return " " .. table.concat(names, ", ") .. (#names == 1 and " is not a picture and was" or " are not pictures and were") .. " left out."
end

-- The photos a form sent, each once: { row, field, day, fresh }. `day` is the day it
-- was taken: what the library has already, else what the browser read from the file;
-- `fresh` is true for one that was uploaded for this form, `known` for one that was in the
-- album before. Files that are no pictures
-- are left out: their names come second, and third the ids of the fresh ones, which go
-- out of the library again.
local function photos_arg(args, env)
    local photo, keepsake = FH.core.carrier_id(env.tax, "photo"), FH.core.carrier_id(env.tax, "keepsake")
    local taken = type(args.taken) == "table" and args.taken or {}
    local out, seen, fresh, left_out, drop = {}, {}, {}, {}, {}
    for _, id in ipairs(A.resource_ids(args.fresh)) do fresh[id] = true end
    -- What the browser could not read itself and did not send.
    for i, name in ipairs(type(args.left_out) == "table" and args.left_out or {}) do
        if i <= 100 and type(name) == "string" then left_out[#left_out + 1] = M.cut(flat(name), 60) end
    end
    for _, id in ipairs(A.resource_ids(args.resource_ids)) do
        if not seen[id] then
            seen[id] = true
            local row = A.entry("resource", id, nil, env.tax)
            if not tostring(row.contentType or ""):match("^image/") then
                left_out[#left_out + 1] = M.cut(flat(row.name or "A file"), 60)
                if fresh[id] then drop[#drop + 1] = id end
            else
                local category = row.resourceCategoryId
                local field = category == keepsake and "date" or (category == photo or category == env.tax.default_resource_category) and "taken_on" or nil
                local day = field and real_day(env, row.meta[field])
                out[#out + 1] = { row = row, field = field, day = day or real_day(env, taken[int(id)]), fresh = fresh[id],
                    known = not fresh[id] and (category == photo or category == keepsake) }
            end
        end
    end
    return out, left_out, drop
end

-- Refuses a form of which nothing is left, and says which files were none (`none`: the browser
-- has no more to say of them).
local function nothing_left(message, left_out, drop)
    error({ user = FH.util.trim(left_out_text(left_out) .. " " .. message), drop = drop, none = #left_out > 0 or nil }, 0)
end

-- The one rule for the day of a memory that nobody set by hand, for the form that shows
-- it (api/parse) and for the save. days: the days of its photos, as far as they are known.
-- What the words say outright, "yesterday" or "12 August", counts before the photos; "on Sunday"
-- may be any Sunday, and there a photo of another one, or from long ago, knows better. Of "in August"
-- a photo from an August knows the day, and one from another month does not.
-- Returns the day and where it is from:
--   "photos"  more than half of them were taken on it
--   "words"   the text names it
--   "around"  the text names a month, a feast, a season or a year, and this is a day of it
--   "fits"    of photos from several times, those the words fit are from it
--   "most"    more of them were taken on it than on any other day
--   "latest"  as many on each day, and it is the latest: the one she has just come home from is
--             the one she tells about
--   "later"   as many were taken on another day and fewer on the rest: the latest of these
--   nil       nothing says it, so it is today
-- and for "around" what it is called, "Summer 2023", because that is no day.
function M.day_for(text, days, today)
    local count, best = {}, nil
    for _, day in ipairs(days) do count[day] = (count[day] or 0) + 1 end
    for day, n in pairs(count) do
        if not best or n > count[best] or n == count[best] and day > best then best = day end
    end
    -- As much of a long story as the form sends to be read.
    local said, _, _, slack, yearless, about = FH.capture.day_told(M.cut(text, A.LINE_MAX), today)
    if about then
        local inside = {}
        for _, day in ipairs(days) do if FH.capture.fits(about, day) then inside[#inside + 1] = day end end
        if #inside == 0 then return said, said ~= today and "around" or nil, said ~= today and FH.when.about_text(about) or nil end
        if #inside < #days then return (M.day_for("", inside, today)), "fits" end
        said = nil
    end
    if said and slack and best then
        local away = yearless and off(best, said) or math.abs(D.diff(said, best))
        if away > slack then return said, "words" end
        -- "12 August", and the photo knows of which year.
        if yearless and away > 0 then
            local y, there = D.parse(best), nil
            local _, m, d = D.parse(said)
            for year = y - 1, y + 1 do
                local iso = D.fmt(year, m, math.min(d, D.days_in_month(year, m)))
                if math.abs(D.diff(iso, best)) == away and iso <= today then there = iso end
            end
            return there or best, there and "words" or "photos"
        end
        if yearless then return best, "photos" end
    elseif said and best and D.weekday(said) ~= D.weekday(best) and math.abs(D.diff(said, best)) <= 14 then
        -- "on Sunday", with a photo of last Thursday. One from long ago may be of another Sunday.
        return said, "words"
    end
    if best and count[best] * 2 > #days then return best, "photos" end
    if said and said ~= today then return said, "words" end
    if said or not best then return said or today, nil end
    local tied, fewer = false, false
    for day, n in pairs(count) do
        tied = tied or day ~= best and n == count[best] or false
        fewer = fewer or n < count[best]
    end
    return best, not tied and "most" or fewer and "later" or "latest"
end

-- The days the browser read from the files, "2026-12-20,2026-08-18" or a list. What it
-- showed is decided from these alone, and so is what is saved.
local function days_arg(env, v)
    local out = {}
    if type(v) == "string" then
        local list = {}
        for day in v:gmatch("[^,]+") do list[#list + 1] = day end
        v = list
    end
    for i, day in ipairs(type(v) == "table" and v or {}) do
        if i <= 1000 then out[#out + 1] = real_day(env, day) end
    end
    return out
end

M.days_arg = days_arg

-- How many photos come with a line: the browser says it before it has uploaded them.
function M.photo_count(args)
    return U.positive_int(args.photos) or type(args.resource_ids) == "table" and #args.resource_ids or 0
end

-- The day of the picture with this hash, or nil.
function M.day_by_hash(env, hash)
    if not hash:find("^%x+$") or #hash ~= 40 then return nil end
    local row = run('type = resource AND hash = "' .. hash:lower() .. '"', 1).items[1]
    local field = row and (row.resourceCategoryId == FH.core.carrier_id(env.tax, "keepsake") and "date" or "taken_on")
    return row and real_day(env, type(row.meta) == "table" and row.meta[field] or nil)
end

-- The days of a form's photos. A picture that says nothing itself may have a day in the
-- library, but that can be a guess of an earlier save: the browser asks for it (day_by_hash) only
-- when no file has one. What it sent, also nothing, is what it showed, and that is saved.
local function days_of(env, photos, sent)
    if sent ~= nil then return days_arg(env, sent) end
    local days = {}
    for _, p in ipairs(photos) do days[#days + 1] = p.day end
    return days
end

-- Files pictures as the family's photos: the Photo category when they have none yet,
-- their own day, or `date` where they have none, and the people. The browser sends
-- some of it with a new file, but a picture that was in the library already keeps what
-- it had until here, and loses nothing.
-- Returns what it changed on those, for M.unfile.
local function file_photos(env, photos, date, people)
    local photo = FH.core.carrier_id(env.tax, "photo")
    local rows, filed = {}, {}
    for _, p in ipairs(photos) do rows[#rows + 1] = p.row end
    local about = M.people_of(env, "resource", rows)
    for _, p in ipairs(photos) do
        local row, changes, add, was = p.row, {}, {}, { id = p.row.id }
        if photo and row.resourceCategoryId == env.tax.default_resource_category then
            changes.resource_category_id, was.category = photo, row.resourceCategoryId
        end
        if p.field and (row.meta[p.field] == nil or row.meta[p.field] == "") then
            row.meta[p.field] = p.day or date
            changes.meta, was.field, was.day = row.meta, p.field, p.day or date
        end
        for _, person in ipairs(people) do
            if not row.ownerId and not changes.owner_id then
                changes.owner_id, was.owner = person.id, person.id
            elseif not has(about[row.id], person.id) then
                add[#add + 1] = person.id
            end
        end
        if next(changes) then A.write("resource", row, changes) end
        if #add > 0 then
            A.must(mah.db.add_groups("resource", row.id, add))
            was.add = add
        end
        if not p.fresh and (next(changes) or was.add) then filed[#filed + 1] = was end
    end
    return filed
end

-- Takes back what file_photos did to pictures that were in the library before, where
-- nobody changed it since.
local function unfile(env, filed)
    for i, was in ipairs(type(filed) == "table" and filed or {}) do
        if i > 1000 or type(was) ~= "table" then break end
        local row, changes = A.entry("resource", was.id, nil, env.tax), {}
        if type(was.field) == "string" and row.meta[was.field] == was.day then
            row.meta[was.field] = nil
            changes.meta = row.meta
        end
        if was.category and row.resourceCategoryId == FH.core.carrier_id(env.tax, "photo") then changes.resource_category_id = was.category end
        if was.owner and row.ownerId == was.owner then changes.owner_id = A.nobody() or 0 end
        if next(changes) then A.write("resource", row, changes) end
        local add = A.resource_ids(was.add)
        if #add > 0 then A.must(mah.db.remove_groups("resource", row.id, add)) end
    end
end

local function fresh_ids(photos)
    local out = {}
    for _, p in ipairs(photos) do
        if p.fresh then out[#out + 1] = p.row.id end
    end
    return out
end

-- Of these photos the ones that may be deleted: nothing holds them but the notes given (one
-- id, or a set of them) and the events, and nobody has done more with them than the hub does.
-- One that was filed as a receipt or a record since is a paper of its own by now; `filing` is
-- the undo of that filing itself.
local PAPERS = { "receipt", "id_document", "medical_record", "contract_document", "manual", "keepsake" }
local function only_here(env, ids, holder, events, filing)
    local out, own = {}, type(holder) == "table" and holder or { [holder or 0] = true }
    local function a_paper(row)
        for _, carrier in ipairs(PAPERS) do if A.is_a(row, carrier, env.tax) then return true end end
        local owner = row.ownerId
        return owner and owner ~= A.nobody() and not person_of(env, owner) and not (events and events[owner]) or false
    end
    for _, id in ipairs(ids) do
        local full = mah.db.get_resource(id)
        local free = full ~= nil and next(full.tags or {}) == nil
        for _, n in ipairs(full and full.notes or {}) do free = free and own[n.id] == true or false end
        for _, g in ipairs(full and full.groups or {}) do free = free and (events and events[g.id] or person_of(env, g.id) ~= nil) or false end
        if free and (filing or not a_paper(A.entry("resource", id, nil, env.tax))) then out[#out + 1] = id end
    end
    return out
end

M.only_here = only_here

local function row_ids(photos)
    local out = {}
    for _, p in ipairs(photos) do out[#out + 1] = p.row.id end
    return out
end

-- " Dated Sun 20 Dec, from your words.", or nothing for today.
M.AT_ONCE = 300
local FROM = { words = ", from your words", around = ", about when your words say", photos = ", like the photos", fits = ", like the photos your words fit", most = ", the day with the most photos", latest = ", the latest day of the photos",
    later = ", the latest of the days with the most photos" }
local function dated_text(env, day, from, n, about)
    if day == env.today then return "" end
    if about then return " Dated “" .. about .. "”, because your words name no day." end
    return " Dated " .. D.short(day, env.today) .. (n == 1 and from == "photos" and ", like the photo" or FROM[from] or "") .. "."
end

-- "9 Jun 2012"
local function day_text(iso)
    return (D.short(iso):gsub("^%a+ ", "")) .. " " .. iso:sub(1, 4)
end

-- She has set the day of a memory by hand, and some of its photos are from another one: they
-- keep it, a photo of long ago is meant so, and are one tap from the day of the memory.
local function date_offer(photos, date)
    local ids = {}
    for _, p in ipairs(photos) do
        if p.field and p.day and p.day ~= date then ids[#ids + 1] = p.row.id end
    end
    if #ids == 0 or #ids > M.AT_ONCE then return nil end
    return { label = "Also date the " .. (#ids == 1 and "photo" or photos_text(#ids)) .. " " .. day_text(date), op = { op = "photos_edit", ids = ids, date = date } }
end

-- One offer, or several side by side.
local function offers(...)
    local out = {}
    for i = 1, select("#", ...) do out[#out + 1] = (select(i, ...)) or nil end
    return #out > 1 and { choices = out } or out[1]
end

-- "", ", with its photo", ", with 3 photos", ", with 3 photos and a video"
local function with_text(n, videos)
    videos = videos or 0
    local film = videos == 1 and (n == 0 and "its video" or "a video") or videos > 1 and int(videos) .. " videos" or nil
    local photos = n == 1 and "its photo" or n > 1 and photos_text(n) or nil
    if not film and not photos then return "" end
    return ", with " .. (photos or film) .. (film and photos and (" and " .. film) or "")
end

local function listed(ids, id)
    for _, one in ipairs(ids) do if one == id then return true end end
    return false
end

local function is_video(row)
    return tostring(row.contentType or ""):match("^video/") ~= nil
end

-- The videos of the library a form sent. The album is made of pictures, and a memory can
-- have a video with them. One that was taken out of the library again holds up nothing.
local function videos_arg(v)
    local ids = A.resource_ids(v)
    if #ids == 0 then return {} end
    return run("type = resource AND contentType ~ \"video/*\" AND " .. M.lib.any_id("id", ids) .. " ORDER BY id ASC", 100).items or {}
end

-- "Memory about Theo saved, with its photo. Dated Sun 20 Dec, from your words."
local function saved_text(env, people, n, day, from, videos, about, event)
    local who = #people > 0 and M.names(people) or #env.people > 0 and "all of you" or nil
    return "Memory " .. (who and ("about " .. who .. " ") or "") .. "saved" .. with_text(n, videos) .. "." .. dated_text(env, day, from, n, about) .. M.event_text(event, true)
end

-- `own` are the files that were uploaded for it. The memory keeps which these are: only they
-- can go with it when it is removed, and never one that was in the album before. `more`: about, the
-- words for a time that is no day; event, which it stands among the groups of like its people;
-- by_hand, when the photos did not give the day (M.stretch).
local function write_memory(env, text, date, people, photos, videos, own, more)
    local files = row_ids(photos)
    for _, video in ipairs(videos or {}) do files[#files + 1] = video.id end
    local name, description = M.split(FH.capture.unremember(text))
    local others = {}
    for i = 2, #people do others[#others + 1] = people[i].id end
    if more.event then others[#others + 1] = more.event.id end
    return A.create_note(env.tax, "memory", {
        name = name, description = description, owner_id = people[1] and people[1].id,
        meta = { date = date, day_words = more.about, own_day = more.by_hand or nil, own_photos = own and #own > 0 and own or nil },
        groups = #others > 0 and others or nil, resources = #files > 0 and files or nil,
    })
end

-- Saves a memory with its photos. m: { text, date, people, resource_ids, photo_days, taken,
-- fresh, left_out, videos, was_of, event, no_event }; was_of is the event its photos belonged to, event
-- the one it is of (M.event_of), false for none, and no_event the id of one she said it is not of. Returns { id, date, message, drop, undo, offer }.
function M.create(env, m)
    local photos, left_out, drop = photos_arg(m, env)
    -- The event they belonged to is gone, and what was read is from before that.
    for _, p in ipairs(m.was_of and photos or {}) do if p.row.ownerId == m.was_of then p.row.ownerId = nil end end
    local videos = videos_arg(m.videos)
    local date, text, from, about = m.date, m.text, nil, nil
    if not date then
        date, from, about = M.day_for(text, days_of(env, photos, m.photo_days), env.today)
        text = FH.capture.without_day(FH.capture.unremember(text), date, env.today)
    end
    local event = m.event
    if event == nil and not about then event = M.event_of(env, text, date, m.people) end
    if event and event.id == m.no_event then event = false end
    local filed = file_photos(env, photos, date, m.people)
    local note = write_memory(env, text, date, m.people, photos, videos, fresh_ids(photos), { about = about, event = event, by_hand = m.date ~= nil or from == "words" })
    return {
        id = note.id, date = date, message = saved_text(env, m.people, #photos, date, from, #videos, about, event) .. left_out_text(left_out), drop = drop,
        undo = { op = "memory_unsave", id = note.id, fresh = fresh_ids(photos), filed = filed }, offer = m.date and date_offer(photos, date) or nil,
    }
end

-- What the capture box's line is about: the people she ticked, or else everybody it names,
-- after the person chosen under Who, and nobody when she chose Everyone there. photo_days
-- are what the browser read from the photos; read.day is the day they and the words give,
-- whatever she chose, and read.said_day the one the words name. read.full is the line with
-- the day that read.title leaves out, and read.event the event of that day which it names: whom that is
-- about counts when neither she nor the line says it. read.no_event is that event when she has said
-- that the line is not about it.
function M.read_line(read, touched, args, env)
    local ticked = args.person_ids
    if type(ticked) == "string" then
        local list = {}
        for id in ticked:gmatch("%d+") do list[#list + 1] = id end
        ticked = list
    end
    read.about = touched.person_ids and people_arg({ person_ids = type(ticked) == "table" and ticked or {} }, env)
        or { A.person(read.person_id, env) }
    if not touched.person_ids and (not touched.person_id or read.person_id) then
        for _, p in ipairs(FH.capture.all_about(read.title, env.people, env.me)) do
            if not has(read.about, p.id) then read.about[#read.about + 1] = p end
        end
    end
    read.by_hand = touched.date and read.date ~= nil
    read.photo_days, read.photos = days_arg(env, args.photo_days), M.photo_count(args)
    local day, from, words = M.day_for(read.title, read.photo_days, env.today)
    read.day_words = words
    read.day, read.day_from, read.full = day, from, read.title
    local said_day, said, _, _, _, about = FH.capture.day_told(read.title, env.today)
    -- "in August" is no other day than the one in August that the photo gives.
    read.said_day, read.said = not (about and FH.capture.fits(about, day)) and said_day or nil, said
    if not read.by_hand then
        read.date = day
        read.title, read.left_out = FH.capture.without_day(read.title, day, env.today)
    end
    read.event = (read.by_hand or not words) and M.event_of(env, read.title, read.date, read.about) or false
    if read.event and read.event.id == U.positive_int(args.no_event) then read.event, read.no_event = false, read.event end
    if read.event and #read.about == 0 and not touched.person_ids and not touched.person_id then read.about = read.event.people end
end

-- Where the day of a line with photos is from, for the line above the button: the fields that
-- say more about it are folded.
local DAY_FROM = { words = "from your words", around = "from your words", most = "from most of the photos", latest = "the latest day of the photos", later = "the latest day of the photos" }
function M.day_text(read, day)
    if not day or (read.photos or 0) == 0 or read.by_hand then return day end
    local from, one = DAY_FROM[read.day_from], read.photos == 1
    if not from and #read.photo_days > 0 and read.day_from then from = one and "from the photo" or "from the photos" end
    if #read.photo_days == 0 and not from then from = one and "the photo has no date" or "the photos have no date" end
    return (read.day_words and "“" .. read.day_words .. "”" or day) .. (from and ", " .. from or "")
end

-- Photos without a word: how many, and on which day of the album.
function M.photos_text(read, day, today)
    local days, several = read.photo_days, false
    for _, one in ipairs(days) do several = several or one ~= days[1] end
    local undated = #days > 0 and (read.photos or 0) - #days or 0
    if several then day = "each on the day it was taken" elseif days[1] then day = D.short(days[1], today) .. ", " .. (read.photos == 1 and "from the photo" or "from the photos") end
    return (read.photos == 1 and "1 photo" or U.int(read.photos) .. " photos") .. " for the album" .. (day and " · " .. day or "")
        .. (undated > 0 and (", " .. U.int(undated) .. (undated == 1 and " has" or " have") .. " no date") or "")
end

-- Its photos in the library, by id.
local function linked_photos(note_id)
    return run("type = resource AND notes = " .. int(note_id) .. " ORDER BY id ASC", 1000).items or {}
end

local function stay_text(files)
    local n, videos = 0, 0
    for _, file in ipairs(files) do
        if is_video(file) then videos = videos + 1 else n = n + 1 end
    end
    return (n == 0 and "" or n == 1 and " Its photo stays in the album." or " Its photos stay in the album.")
        .. (videos == 0 and "" or videos == 1 and " Its video stays in the library." or " Its videos stay in the library.")
end

local function text_arg(v)
    if v ~= nil and type(v) ~= "string" then A.fail("That text could not be read.") end
    local text = FH.util.trim((tostring(v or ""):gsub("\r\n?", "\n")))
    if #text > M.STORY_MAX then A.fail("That is too long for one memory. Save it in two parts.") end
    return text
end

-- What the panel for several photos needs to know of each. `rest` is the day of those that
-- have none themselves.
function M.photo_facts(photos, people, rest)
    local out = {}
    for i, p in ipairs(photos) do
        out[i] = { id = p.row.id, day = p.day or rest }
        if #people > 0 then out[i].who = ids_of(people) end
    end
    return out
end

-- The form of the memories page. Photos alone are fine: then nothing is written down, unless she
-- came for an event (event_id). Its photos are a memory of that, with its name.
A.op("memory", function(args, env)
    local text = text_arg(args.text)
    local people = people_arg(args, env)
    local no_event, event = U.positive_int(args.no_event), nil
    if args.event_id and U.positive_int(args.event_id) ~= no_event then
        -- Deleted meanwhile: what she wrote is saved all the same.
        local there, row = pcall(A.entry, "group", args.event_id, "event", env.tax)
        event = there and { id = row.id, title = row.name or "" } or nil
        if event and text == "" and #A.resource_ids(args.resource_ids) > 0 then text = event.title end
    end
    local date = not_ahead(env, A.date(args.date))
    local about = #people > 0 and (" for " .. M.names(people)) or ""
    if text == "" then
        local photos, left_out, drop = photos_arg(args, env)
        if #photos == 0 then nothing_left("Write a few words, or choose a photo.", left_out, drop) end
        local rest = date or M.day_for("", days_of(env, photos, args.photo_days), env.today)
        local filed = file_photos(env, photos, rest, people)
        local own, last, known, undated = false, nil, 0, {}
        for _, p in ipairs(photos) do
            local at = p.day or rest
            -- One that was there already is where it was.
            if p.known then known = known + 1
            else
                own = own or at ~= rest
                if not p.day then undated[#undated + 1] = p end
            end
            if not last or at > (last.day or rest) then last = p end
        end
        local message = photos_text(#photos - known) .. " added" .. (known == 0 and " to the album" or "") .. about
            .. (known > 0 and (", " .. int(known) .. (known == 1 and " was" or " were") .. " there already") or "") .. "."
        if #undated > 0 and #undated < #photos then
            -- That one stands on a day it may not be from.
            message = message .. (#undated == 1 and " One has no date" or (" " .. int(#undated) .. " have no date")) .. ": put on "
                .. (rest == env.today and "today" or (D.short(rest, env.today):gsub("^%a+ ", ""))) .. "."
        elseif #undated > 0 and not date then
            message = message .. (#photos == 1 and " It has no date and was put on today." or " They have no date and were put on today.")
        else
            message = message .. (own and " Each stands on the day it was taken." or rest ~= env.today and (" Dated " .. D.short(rest, env.today) .. ".") or "")
        end
        if known == #photos then
            message = (known == 1 and "That photo is" or ("Those " .. photos_text(known) .. " are")) .. " in the album already"
                .. (known == 1 and last.day and (", on " .. D.short(last.day, env.today)) or "") .. "."
                .. (#filed > 0 and about ~= "" and (" Now also" .. about .. ".") or "")
        end
        return {
            message = message .. left_out_text(left_out),
            url = M.place("resource", last.row.id, last.day or rest), drop = drop,
            undo = (known < #photos or #filed > 0) and { op = "memory_unsave", fresh = fresh_ids(photos), filed = filed } or nil,
            offer = offers(date and date_offer(photos, date), #undated > 0 and #undated < #photos and { label = "Change", op = { photos = M.photo_facts(undated, people, rest) } },
                { label = #photos == 1 and "Say more about it" or "Say more about them", op = { photos = M.photo_facts(photos, people, rest) } }),
        }
    end
    local made = M.create(env, {
        text = text, date = date, people = people, resource_ids = args.resource_ids, photo_days = args.photo_days, taken = args.taken, fresh = args.fresh,
        left_out = args.left_out, videos = args.videos, event = event, no_event = no_event,
    })
    local ask = FH.asks.whose_memory(env, made.id, text)
    if ask then
        made.message = made.message .. ask.text
        if made.offer then ask.offer.label, ask.offer.op = made.offer.label, made.offer.op end
        made.offer = ask.offer
    end
    return { message = made.message, undo = made.undo, offer = made.offer, url = M.place("note", made.id, made.date), drop = made.drop, memory = made.id }
end)

-- Photos from the capture box, without a word.
function M.photos_only(env, read, args)
    return A.OPS.memory({
        text = "", date = read.by_hand and read.date or nil, person_ids = ids_of(read.about), resource_ids = args.resource_ids,
        photo_days = args.photo_days, taken = args.taken, fresh = args.fresh, left_out = args.left_out,
    }, env)
end

-- ---------------------------------------------------------------------------
-- Photos that belong to a to-do, an event or a gift idea
-- ---------------------------------------------------------------------------

-- The card with the appointment, the letter from school: a note holds its photo as every
-- note does, and an event owns it. It is no family photo, so a new one has the library's
-- ordinary category and stays out of the album.
local function hold(env, kind, ids, photos)
    local plain = env.tax.default_resource_category
    for _, p in ipairs(photos) do
        local changes, more = {}, {}
        if p.fresh and plain and p.row.resourceCategoryId == FH.core.carrier_id(env.tax, "photo") then changes.resource_category_id = plain end
        if kind == "group" then
            local free = not p.row.ownerId or p.row.ownerId == A.nobody()
            if free then changes.owner_id = ids[1] end
            for i = free and 2 or 1, #ids do more[#more + 1] = ids[i] end
        end
        if next(changes) then A.write("resource", p.row, changes) end
        if #more > 0 then A.must(mah.db.add_groups("resource", p.row.id, more)) end
    end
    for _, id in ipairs(kind == "note" and ids or {}) do A.must(mah.db.add_resources_to_note(id, row_ids(photos))) end
end

-- Puts the photos of a line with the entries it made: { text, after, drop, undo }, or nil
-- when none came along.
function M.keep_with(env, args, carrier, ids)
    local photos, left_out, drop = photos_arg(args, env)
    if #photos == 0 and #left_out == 0 then return nil end
    if #photos > 0 then hold(env, (A.stored_as(carrier)), ids, photos) end
    return {
        text = with_text(#photos), after = left_out_text(left_out), drop = drop,
        undo = #photos > 0 and { op = "entry_unsave", carrier = carrier, ids = ids, fresh = fresh_ids(photos) } or nil,
    }
end

-- What to say of the photos before the line is saved: some things keep none.
function M.photo_hint(kind, count)
    if count == 0 or kind == "memory" then return "" end
    if kind ~= "shopping" and kind ~= "dinner" then return count == 1 and "The photo is kept with it." or "The photos are kept with it." end
    return (kind == "dinner" and "A dinner" or "The shopping list") .. (count == 1 and " keeps no photo, so this one is not saved." or " keeps no photos, so these are not saved.")
        .. " Choose To-do or Memory to keep " .. (count == 1 and "it." or "them.")
end

-- The memories that stand on the page of an event.
function M.memories_of(env, id)
    local memory = FH.core.carrier_id(env.tax, "memory")
    return memory and run("type = note AND noteType = " .. int(memory) .. " AND groups = " .. int(id) .. " ORDER BY id ASC", 1000).items or {}
end

-- Puts memories on the page of an event again, those that are still there.
function M.stand_with(env, id, ids)
    for _, note in ipairs(A.resource_ids(ids)) do
        if pcall(A.entry, "note", note, "memory", env.tax) then A.must(mah.db.add_groups("note", note, { id })) end
    end
end

-- The files that belong to an entry.
function M.held(kind, id)
    return run("type = resource AND " .. (kind == "note" and "notes = " .. int(id) or "(owner = " .. int(id) .. " OR groups = " .. int(id) .. ")")
        .. " ORDER BY id ASC", 1000).items or {}
end

local function rows_of(env, ids)
    local out = {}
    for i, id in ipairs(ids) do out[i] = { row = A.entry("resource", id, nil, env.tax) } end
    return out
end

-- Gives them to the entry again when it was deleted and is written once more.
function M.hold_again(env, kind, id, ids)
    hold(env, kind, { id }, rows_of(env, A.resource_ids(ids)))
end

-- Files that come to an entry which is there already, pictures or papers: what it did not hold yet. `fresh` are those that
-- were uploaded for it. Returns the undo, or nil when it had them all.
function M.put_with(env, carrier, id, ids, fresh)
    local kind, had, new, photos = A.stored_as(carrier), {}, {}, {}
    for _, file in ipairs(M.held(kind, id)) do had[file.id] = true end
    for _, one in ipairs(rows_of(env, ids)) do
        if not had[one.row.id] then
            one.fresh = FH.util.contains(fresh, one.row.id)
            new[#new + 1], photos[#photos + 1] = one.row.id, one
        end
    end
    if #new == 0 then return nil end
    -- The letter about a trip is nothing for the album, which offers what a trip has (M.loose).
    for _, p in ipairs(carrier == "trip" and photos or {}) do
        if p.fresh then
            local meta = FH.util.copy(p.row.meta)
            meta.album = "no"
            A.write("resource", p.row, { meta = meta })
        end
    end
    hold(env, kind, { id }, photos)
    return { op = "entry_unhold", carrier = carrier, id = id, ids = new, fresh = fresh_ids(photos) }
end

-- The photos of a line that says more of an entry (op entry_add): { said, after, drop, undo }. `made` when the entry was
-- only just written, and goes again with its undo.
function M.keep_beside(env, args, carrier, id, made)
    if made then
        local with = M.keep_with(env, args, carrier, { id })
        if with then with.said = with.text:gsub("^, with ", "") end
        return with
    end
    local photos, left_out, drop = photos_arg(args, env)
    local undo = M.put_with(env, carrier, id, row_ids(photos), fresh_ids(photos))
    return { said = undo and (with_text(#undo.ids):gsub("^, with ", "")) or nil, after = left_out_text(left_out), drop = drop, undo = undo }
end

-- Takes a file from an entry, and leaves it in the library.
function M.let_go(kind, id, file, env)
    if kind == "note" then return A.must(mah.db.remove_resources_from_note(id, { file })) end
    local row = A.entry("resource", file, nil, env.tax)
    if row.ownerId == id then A.write("resource", row, { owner_id = A.nobody() or 0 }) else A.must(mah.db.remove_groups("resource", file, { id })) end
end

-- They go from the entry again, and out of the library when they were uploaded for it and nothing else has them by now.
A.op("entry_unhold", function(args, env)
    if args.carrier ~= "todo" and args.carrier ~= "event" and args.carrier ~= "trip" and args.carrier ~= "recipe" then A.fail("That cannot be undone here.") end
    local kind, carrier = A.stored_as(args.carrier)
    local id = A.entry(kind, args.id, carrier, env.tax).id
    local drop = only_here(env, A.resource_ids(args.fresh), kind == "note" and id or nil, kind == "group" and { [id] = true } or nil)
    for _, file in ipairs(A.resource_ids(args.ids)) do
        if not listed(drop, file) and pcall(A.entry, "resource", file, nil, env.tax) then M.let_go(kind, id, file, env) end
    end
    return { message = "Undone.", drop = drop }
end)

-- The undo of a line that came with a photo: the entries go, and with them the photos that
-- were uploaded for them, unless they are used elsewhere by now.
A.op("entry_unsave", function(args, env)
    if args.carrier ~= "todo" and args.carrier ~= "event" and args.carrier ~= "gift_idea" and args.carrier ~= "note" then A.fail("That cannot be undone here.") end
    local kind, carrier = A.stored_as(args.carrier)
    local own = {}
    for _, id in ipairs(type(args.ids) == "table" and args.ids or {}) do own[A.entry(kind, id, carrier, env.tax).id] = true end
    local drop = only_here(env, A.resource_ids(args.fresh), kind == "note" and own or {}, kind == "group" and own or nil)
    for id in pairs(own) do A.erase(kind, id) end
    return { message = "Removed again" .. with_text(#drop) .. ".", drop = drop }
end)

-- An event that has been stays on the calendar, with its photos, which may be a card or a letter. "Make
-- it a memory" on it opens the form of the Memories page (M.form_event reads the address): nothing is
-- saved before she has said something about it. Returns { id, title, day, people }, or nil.
function M.form_event(env)
    local id = env.can_write and U.positive_int(env.query.event)
    local ok, row = pcall(A.entry, "group", id or 0, "event", env.tax)
    if not id or not ok then return nil end
    local day = real_day(env, U.first_value(env.query.day) or row.meta.date)
    if not day or day > env.today then return nil end
    local people = FH.capture.all_mentioned(M.full_text(row.name or "", row.description), env.people)
    if #people == 0 then
        local found = M.event_of(env, row.name or "", day)
        people = found and found.id == row.id and found.people or { person_of(env, row.ownerId) }
    end
    return { id = row.id, title = row.name or "", day = day, people = people }
end

-- A to-do or an event that is none after all: the same words as a memory, about whom they name and whose
-- to-do it was, with its photos. args.text is the line as it was typed; without it the day
-- it was on counts, when that has come. An event is one only by the line that was misread.
A.op("to_memory", function(args, env)
    local carrier = args.carrier == "event" and "event" or "todo"
    if carrier == "event" and not args.text then A.fail("Write a few words first.") end
    local kind = A.stored_as(carrier)
    local row = A.entry(kind, args.id, carrier, env.tax)
    local text = args.text and text_arg(args.text) or M.full_text(row.name or "", row.description)
    local people, photos = FH.capture.all_mentioned(text, env.people), ids_of(M.held(kind, row.id))
    local whose, due = person_of(env, row.ownerId), real_day(env, row.meta.due or row.meta.date)
    if whose and not has(people, whose.id) then table.insert(people, 1, whose) end
    local back = A.OPS.delete({ carrier = carrier, id = row.id, quiet = true }, env).undo
    local made = M.create(env, { text = text, date = not args.text and due and due <= env.today and due or nil, people = people, resource_ids = photos, was_of = kind == "group" and row.id or nil, event = kind == "group" and false or nil })
    return { message = made.message, undo = { op = "undo_all", ops = { made.undo, back } }, url = M.place("note", made.id, made.date) }
end)

-- And the other way round, for a line the hub took for a memory. args.fresh are the photos
-- that came with it, which leave the album with it.
A.op("to_todo", function(args, env)
    local row = A.entry("note", args.id, "memory", env.tax)
    local text, photos = text_arg(args.text), ids_of(linked_photos(row.id))
    local back = A.OPS.memory_remove({ id = row.id }, env).undo
    local made = A.OPS.capture({ text = text, kind = "todo", touched = "kind", resource_ids = photos, fresh = args.fresh }, env)
    made.undo.fresh = nil
    local ops = made.undo.op == "undo_all" and made.undo.ops or { made.undo }
    back.album = args.fresh
    ops[#ops + 1] = back
    made.undo = { op = "undo_all", ops = ops }
    return made
end)

-- The undo of a save: the memory goes, and with it the photos that were uploaded for
-- it, unless they are used elsewhere by now. What was in the library before stays, as
-- it was.
A.op("memory_unsave", function(args, env)
    local id, linked, videos = nil, 0, 0
    local fresh = A.resource_ids(args.fresh)
    if args.id then
        id = A.entry("note", args.id, "memory", env.tax).id
        for _, file in ipairs(linked_photos(id)) do
            if is_video(file) then videos = videos + 1 else linked = linked + 1 end
        end
    end
    local drop = only_here(env, fresh, id)
    if id then A.erase("note", id) end
    unfile(env, args.filed)
    if not id then linked = #fresh + (type(args.filed) == "table" and #args.filed or 0) end
    local stay = linked - #drop
    return {
        message = (id and "Removed again" .. with_text(#drop) or #drop > 0 and photos_text(#drop) .. " removed again" or "Undone") .. "."
            .. (stay > 0 and (" " .. photos_text(stay) .. (stay == 1 and " stays: it was" or " stay: they were") .. " in the library before, or "
                .. (stay == 1 and "is" or "are") .. " used elsewhere.") or "") .. (videos == 1 and " Its video stays in the library." or videos > 1 and " Its videos stay in the library." or ""),
        drop = drop,
    }
end)

-- The words of a memory as one text, the way they were typed: M.split gives back its
-- name and description.
function M.full_text(name, description)
    local title, body = M.words(name, description)
    if not body then return title end
    return title and (title .. "\n" .. body) or body
end

-- The way to be rid of photos that are in no memory any more. Nothing brings them back, so the
-- browser puts the question first (`ask`), as the photo's own Delete does.
-- `files` are the rows they are among; `more` is what else to say.
local function files_text(ids, files)
    local videos = 0
    for _, file in ipairs(files) do videos = videos + (listed(ids, file.id) and is_video(file) and 1 or 0) end
    if videos == 0 then return photos_text(#ids) end
    return int(#ids) .. (videos < #ids and " files" or #ids == 1 and " video" or " videos")
end

local function delete_offer(ids, files, label, more)
    if #ids == 0 then return nil end
    return { label = label, op = { op = "photos_delete", ids = ids, ask = "Delete " .. files_text(ids, files) .. " for good? This cannot be undone." .. (more or "") } }
end

-- Of these files the ones that were uploaded for this memory.
local function its_own(meta, ids)
    local own, out = {}, {}
    for _, id in ipairs(type(meta.own_photos) == "table" and meta.own_photos or {}) do own[#own + 1] = U.positive_int(id) end
    for _, id in ipairs(ids) do
        if listed(own, id) then out[#out + 1] = id end
    end
    return out
end

local function add_own(meta, ids)
    local own = type(meta.own_photos) == "table" and meta.own_photos or {}
    for _, id in ipairs(ids) do own[#own + 1] = id end
    meta.own_photos = own
end

-- What becomes of the files of a to-do or an event that is deleted: what to say, and the offer.
function M.left_behind(env, kind, id, files)
    if #files == 0 then return "", nil end
    for _, f in ipairs(files) do
        if not tostring(f.contentType or ""):match("^image/") then return " What was attached stays in the library.", nil end
    end
    -- One of the album was there before it, and stays.
    local ids = {}
    for _, f in ipairs(files) do
        if f.resourceCategoryId == env.tax.default_resource_category then ids[#ids + 1] = f.id end
    end
    ids = only_here(env, ids, kind == "note" and id or nil, kind == "group" and { [id] = true } or nil)
    return (#files == 1 and " Its photo stays" or " Its photos stay") .. " in the library.",
        delete_offer(ids, files, #ids < #files and "Delete " .. photos_text(#ids) .. " too" or #ids == 1 and "Delete the photo too" or "Delete the photos too", " Then what you removed cannot be brought back either.")
end

-- Whom she has ticked and unticked among the people the page showed (`shown`), and otherwise
-- the ones that are there now: so nobody is lost whom somebody else has added meanwhile.
local function only_changes(before, shown, ticked)
    local people = {}
    for _, person in ipairs(before) do
        if not has(shown, person.id) or has(ticked, person.id) then people[#people + 1] = person end
    end
    for _, person in ipairs(ticked) do
        if not has(shown, person.id) and not has(people, person.id) then people[#people + 1] = person end
    end
    return people
end

-- Refuses words or a day that would go over newer ones: was_text and was_date are what the
-- form was opened with. The browser keeps what she typed, and can fetch the newer ones
-- (`newer`) or send hers again after she has seen them.
local function not_over_newer(row, args)
    local text, day = text_arg(M.full_text(row.name or "", row.description)), M.day_of(tostring(row.meta.date or "")) or ""
    local words = args.text ~= nil and type(args.was_text) == "string" and text_arg(args.was_text) ~= text and text_arg(args.text) ~= text
    local when = args.date ~= nil and type(args.was_date) == "string" and args.was_date ~= day and args.date ~= day
    if not words and not when then return end
    local newer = { form = "change-" .. int(row.id) .. "-form", text = words and text or nil, date = when and day or nil }
    error({
        user = "This memory was changed since you opened it, so yours was not saved."
            .. (words and (" It now reads: “" .. M.cut(flat(text), 160) .. "”.") or "") .. (when and (" It is dated " .. (day ~= "" and day_text(day) or "no day") .. ".") or "")
            .. (words and " Your words are still in the form." or " Your day is still in the form."),
        offer = { choices = { { label = "Load the newer one", op = { newer = newer } }, { label = "Save mine anyway", op = { newer = newer, mine = true } } } },
    }, 0)
end

-- The day of a photo, as far as it is known, with the field it stands in.
local function dated(env, row)
    local field = row.resourceCategoryId == FH.core.carrier_id(env.tax, "keepsake") and "date" or "taken_on"
    return { row = row, field = field, day = real_day(env, row.meta and row.meta[field]) }
end

-- Gives a photo another day. Returns what the undo needs.
local function redate(p, date)
    local was = { id = p.row.id, field = p.field, day = tostring(p.row.meta[p.field] or ""), day_now = date }
    p.row.meta[p.field] = date
    A.write("resource", p.row, { meta = p.row.meta })
    return was
end

-- The panel of a card in the album. The browser sends only what she changed, so that
-- a page that was open for a while takes nothing back that somebody else wrote. The photos
-- that are from the day of the memory move with it to another one.
A.op("memory_edit", function(args, env)
    local row = A.entry("note", args.id, "memory", env.tax)
    not_over_newer(row, args)
    local before = M.people_of(env, "note", { row })[row.id]
    local people, set, now, fields = before, {}, {}, {}
    local old_day = M.day_of(tostring(row.meta.date or ""))
    if args.text ~= nil then
        local text = text_arg(args.text)
        if text == "" then A.fail("Write a few words. To take the memory out, press Remove.") end
        local name, description = M.split(text)
        fields.name, fields.description = name, description or ""
        for _, k in ipairs({ "name", "description" }) do
            set[k], now[k] = row[k] or "", fields[k]
        end
    end
    if args.date ~= nil then
        local date = not_ahead(env, A.need_date(args.date))
        set.date, now.date, set.day_words, set.own_day = row.meta.date or "", date, row.meta.day_words, row.meta.own_day
        row.meta.date, row.meta.day_words, row.meta.own_day = date, nil, true
        fields.meta = row.meta
    end
    if type(args.person_ids) == "table" then
        local ticked = people_arg(args, env)
        if type(args.was_person_ids) == "table" then ticked = only_changes(before, people_arg({ person_ids = args.was_person_ids }, env), ticked) end
        people = first_stays(before, ticked)
    end
    local moved = not same_people(before, people)
    local have, added = linked_photos(row.id), {}
    local photos, left_out, drop = photos_arg(args, env)
    for _, p in ipairs(photos) do
        if not has(have, p.row.id) then added[#added + 1] = p end
    end
    local out = {}
    for _, photo in ipairs(A.resource_ids(args.out)) do
        if has(have, photo) then out[#out + 1] = photo end
    end
    if not next(fields) and not moved and #added == 0 and #out == 0 then nothing_left("Nothing to change yet.", left_out, drop) end

    -- The words name somebody now, or a day, and the ticks and the date were left alone.
    local new_words = nil
    if args.text ~= nil and args.person_ids == nil and args.date == nil then
        local was, text, choices = M.full_text(row.name, row.description), text_arg(args.text), {}
        local known = ids_of(FH.capture.all_about(was, env.people, env.me))
        for _, p in ipairs(FH.capture.all_about(text, env.people, env.me)) do
            if not listed(known, p.id) and not has(before, p.id) then
                local ids = ids_of(before)
                ids[#ids + 1] = p.id
                choices[#choices + 1] = { label = "Add " .. p.short, op = { op = "memory_edit", id = row.id, person_ids = ids } }
            end
        end
        local day, _, _, _, _, about = FH.capture.day_told(text, env.today)
        local old = FH.capture.day_told(was, env.today)
        if day and not about and day ~= old and day ~= old_day then choices[#choices + 1] = { label = "Use " .. day_text(day), op = { op = "memory_edit", id = row.id, date = day } } end
        new_words = #choices > 0 and { choices = choices } or nil
    end

    local undo, dated_now = { op = "memory_back", id = row.id, set = set, now = now }, fields.meta ~= nil
    if #fresh_ids(added) > 0 then
        add_own(row.meta, fresh_ids(added))
        fields.meta = row.meta
    end
    if next(fields) then A.write("note", row, fields) end
    if moved then
        -- A photo that was filed under the same people comes along.
        local about, along = M.people_of(env, "resource", have), {}
        for _, photo in ipairs(have) do
            if same_people(about[photo.id], before) then
                along[#along + 1] = photo.id
                file_under(env, "resource", photo, before, people)
            end
        end
        file_under(env, "note", row, before, people)
        undo.people, undo.people_now, undo.along = ids_of(before), ids_of(people), along
    end
    if #added > 0 then
        undo.filed = file_photos(env, added, real_day(env, row.meta.date) or env.today, people)
        A.must(mah.db.add_resources_to_note(row.id, row_ids(added)))
        undo.photos, undo.fresh = row_ids(added), fresh_ids(added)
    end
    local days, others, deletes = {}, {}, nil
    for _, photo in ipairs(dated_now and have or {}) do
        local p = dated(env, photo)
        if listed(out, photo.id) or is_video(photo) then p = nil end
        if p and p.day and p.day == old_day then days[#days + 1] = redate(p, now.date) else others[#others + 1] = p end
    end
    if #days > 0 then undo.days = days end
    for _, p in ipairs(dated_now and added or {}) do others[#others + 1] = p end
    if #out > 0 then
        deletes = delete_offer(only_here(env, its_own(row.meta, out), row.id), have, #out == 1 and "Delete it for good" or "Delete them for good")
        A.must(mah.db.remove_resources_from_note(row.id, out))
        undo.out = out
    end
    local parts = { (next(now) or moved) and "memory changed" or nil }
    if #added > 0 then parts[#parts + 1] = photos_text(#added) .. " added" end
    local films, shown = 0, 0
    for _, file in ipairs(have) do
        if not is_video(file) then shown = shown + 1 elseif listed(out, file.id) then films = films + 1 end
    end
    local shots = #out - films
    if shots > 0 then parts[#parts + 1] = photos_text(shots) .. " taken out" end
    if films > 0 then parts[#parts + 1] = (films == 1 and "video" or int(films) .. " videos") .. " taken out" end
    return {
        message = (table.concat(parts, ", "):gsub("^%l", string.upper)) .. "."
            .. (#days == 0 and "" or shown == 1 and " Its photo has the new day too." or #days == shown and " Its photos have the new day too." or (" " .. photos_text(#days) .. (#days == 1 and " has" or " have") .. " the new day too."))
            -- After a word about the other photos "it" would be one of these.
            .. (shots == 0 and "" or shots == 1 and films + #days + #added == 0 and " It stays in the album by itself." or shots == 1 and " The one taken out stays in the album by itself."
                or films + #days + #added == 0 and " They stay in the album by themselves." or " The ones taken out stay in the album by themselves.")
            .. (films == 0 and "" or #out == 1 and " It stays in the library." or films == 1 and " The video stays in the library." or " The videos stay in the library.") .. left_out_text(left_out),
        undo = undo, offer = offers(deletes, now.date and date_offer(others, now.date)) or new_words, url = M.place("note", row.id, real_day(env, row.meta.date)), drop = drop,
    }
end)

-- Takes a memory off the page of an event it is not about, or puts it there again (`on`).
A.op("memory_event", function(args, env)
    local row, event = A.entry("note", args.id, "memory", env.tax), A.entry("group", args.event, "event", env.tax)
    A.must(mah.db[args.on and "add_groups" or "remove_groups"]("note", row.id, { event.id }))
    return {
        message = args.on and "Undone." or "Not about “" .. M.cut(event.name or "", 40) .. "” any more.",
        undo = not args.on and { op = "memory_event", id = row.id, event = event.id, on = true } or nil, url = M.place("note", row.id, real_day(env, row.meta.date)),
    }
end)

-- Takes back what memory_edit changed, unless somebody changed it again since.
A.op("memory_back", function(args, env)
    local row = A.entry("note", args.id, "memory", env.tax)
    local set, now = type(args.set) == "table" and args.set or {}, type(args.now) == "table" and args.now or {}
    local function again() A.fail("That was changed again in the meantime, so it was not undone.") end
    local fields = {}
    for _, k in ipairs({ "name", "description" }) do
        if type(set[k]) == "string" then
            if (row[k] or "") ~= now[k] then again() end
            fields[k] = set[k]
        end
    end
    if type(set.date) == "string" then
        if row.meta.date ~= now.date then again() end
        row.meta.date = set.date ~= "" and set.date or nil
        row.meta.day_words, row.meta.own_day = type(set.day_words) == "string" and set.day_words or nil, set.own_day == true or nil
        fields.meta = row.meta
    end
    if type(args.people) == "table" then
        local have = M.people_of(env, "note", { row })[row.id]
        local people, people_now = people_arg({ person_ids = args.people }, env), people_arg({ person_ids = args.people_now }, env)
        if not same_people(have, people_now) then again() end
        file_under(env, "note", row, have, people)
        local photos = {}
        for _, photo in ipairs(linked_photos(row.id)) do
            for _, id in ipairs(type(args.along) == "table" and args.along or {}) do
                if photo.id == id then photos[#photos + 1] = photo end
            end
        end
        local about = M.people_of(env, "resource", photos)
        for _, photo in ipairs(photos) do
            if same_people(about[photo.id], people_now) then file_under(env, "resource", photo, people_now, people) end
        end
    end
    if next(fields) then A.write("note", row, fields) end
    -- The photos that moved with it, unless somebody has given one another day since.
    for i, was in ipairs(type(args.days) == "table" and args.days or {}) do
        local photo = i <= 1000 and type(was) == "table" and (was.field == "taken_on" or was.field == "date") and A.entry("resource", was.id, nil, env.tax)
        if photo and photo.meta[was.field] == was.day_now then
            photo.meta[was.field] = was.day ~= "" and was.day or nil
            A.write("resource", photo, { meta = photo.meta })
        end
    end
    local back = {}
    for _, id in ipairs(A.resource_ids(args.out)) do back[#back + 1] = A.entry("resource", id, nil, env.tax).id end
    if #back > 0 then A.must(mah.db.add_resources_to_note(row.id, back)) end
    local photos, drop = A.resource_ids(args.photos), only_here(env, A.resource_ids(args.fresh), row.id)
    if #photos > 0 then A.must(mah.db.remove_resources_from_note(row.id, photos)) end
    unfile(env, args.filed)
    local stay = #photos - #drop
    return { message = "Undone." .. (stay == 1 and " The photo stays in the album." or stay > 1 and " The photos stay in the album." or ""), drop = drop }
end)

-- ---------------------------------------------------------------------------
-- Photos without words
-- ---------------------------------------------------------------------------

-- The memory a photo belongs to: { name, url }, or nil. The album shows the photo there.
function M.memory_of(env, id)
    local note = run("type = note AND noteType = " .. int(FH.core.carrier_id(env.tax, "memory")) .. " AND resources = " .. int(id) .. " ORDER BY id ASC", 1).items or {}
    if not note[1] then return nil end
    local meta = type(note[1].meta) == "table" and note[1].meta or {}
    return { name = M.cut(M.title({ kind = "memory", name = note[1].name, description = note[1].description }), 60),
        url = M.place("note", note[1].id, real_day(env, meta.date)) }
end

local function id_list(v)
    local ids = A.resource_ids(v)
    if #ids == 0 then A.fail("Choose a photo first.") end
    if #ids > M.AT_ONCE then A.fail("Those are too many at once. Choose up to " .. int(M.AT_ONCE) .. " photos.") end
    return ids
end

-- Changes one photo of the album or several: who is on them, when, and with words they
-- become one memory. args.caption says that the panel showed the words under one photo:
-- then it is these that change, unless they have grown into a story. was_people are the people the panel showed for all of them; only
-- what she ticked and unticked there changes, so that nobody else is lost.
A.op("photos_edit", function(args, env)
    local rows, photos = {}, {}
    for i, id in ipairs(id_list(args.ids)) do
        rows[i] = A.entry("resource", id, nil, env.tax)
        photos[i] = dated(env, rows[i])
    end
    local text = text_arg(args.text)
    local date = args.date ~= nil and not_ahead(env, A.need_date(args.date)) or nil
    local shown = people_arg({ person_ids = args.was_people or {} }, env)
    local ticked = type(args.person_ids) == "table" and people_arg(args, env) or shown
    local caption = args.caption == true and #rows == 1 and args.text ~= nil and not text:find("\n") and FH.util.ulen(text) <= A.TITLE_MAX
    local renamed = nil
    if caption then
        -- A file has to have a name: one that is no caption stands for none.
        renamed, text = text ~= "" and text or "Photo", ""
    end
    local rest, from = nil, nil
    if text ~= "" and not date then
        rest, from = M.day_for(text, days_of(env, photos), env.today)
    end
    local about, changed, dates = M.people_of(env, "resource", rows), {}, 0
    for _, p in ipairs(photos) do
        local row, before = p.row, about[p.row.id]
        local was, people = { id = row.id }, only_changes(before, shown, ticked)
        if not same_people(before, people) then
            file_under(env, "resource", row, before, people)
            was.people, was.people_now = ids_of(before), ids_of(people)
        end
        local day = date or not p.day and rest or nil
        if day and row.meta[p.field] ~= day then
            local moved = redate(p, day)
            was.field, was.day, was.day_now, dates = moved.field, moved.day, day, dates + 1
        end
        if renamed and renamed ~= row.name then
            was.name, was.name_now = row.name, renamed
            A.write("resource", row, { name = renamed })
        end
        if was.people or was.field or was.name then changed[#changed + 1] = was end
    end
    local undo = { op = "photos_back", photos = changed }
    if text ~= "" then
        local event = M.event_of(env, text, date or rest, ticked)
        local note = write_memory(env, text, date or rest, ticked, photos, nil, nil, { event = event, by_hand = date ~= nil or from == "words" })
        undo.id = note.id
        return {
            message = saved_text(env, ticked, #photos, date or rest, from, nil, nil, event),
            undo = undo, url = M.place("note", note.id, date or rest),
        }
    end
    if #changed == 0 then A.fail("Nothing to change yet.") end
    local home = date and M.memory_of(env, rows[1].id)
    return {
        message = photos_text(#photos) .. (dates > 0 and type(args.person_ids) ~= "table" and not renamed and (" dated " .. day_text(date)) or " changed")
            .. (type(args.person_ids) == "table" and #ticked > 0 and (": " .. M.names(ticked)) or "") .. ".",
        undo = undo, url = home and home.url or date and M.place("resource", rows[1].id, date) or nil,
    }
end)

A.op("photos_back", function(args, env)
    if args.id then A.erase("note", A.entry("note", args.id, "memory", env.tax).id) end
    local rows, list = {}, type(args.photos) == "table" and args.photos or {}
    for i, was in ipairs(list) do rows[i] = A.entry("resource", type(was) == "table" and was.id, nil, env.tax) end
    local about = M.people_of(env, "resource", rows)
    for i, was in ipairs(list) do
        local row = rows[i]
        if type(was.name) == "string" then
            if row.name ~= was.name_now then A.fail("That was changed again in the meantime, so it was not undone.") end
            A.write("resource", row, { name = was.name })
        end
        if type(was.people) == "table" then
            local people, now = people_arg({ person_ids = was.people }, env), people_arg({ person_ids = was.people_now or {} }, env)
            if not same_people(about[row.id], now) then A.fail("That was changed again in the meantime, so it was not undone.") end
            file_under(env, "resource", row, now, people)
        end
        if was.field == "taken_on" or was.field == "date" then
            if row.meta[was.field] ~= was.day_now then A.fail("That was changed again in the meantime, so it was not undone.") end
            row.meta[was.field] = was.day ~= "" and was.day or nil
            A.write("resource", row, { meta = row.meta })
        end
    end
    return { message = "Undone." }
end)

-- How many days a photo may be from a memory to be offered it, and how many are offered.
M.NEAR, M.NEAR_SHOWN = 3, 3

-- The memories within a few days of all these photos, closest first: { id, label }.
function M.near(env, days)
    days = days_arg(env, days)
    table.sort(days)
    local from, to = #days > 0 and D.add(days[#days], -M.NEAR), #days > 0 and D.add(days[1], M.NEAR)
    if not from or from > to then return {} end
    local found, middle, out = {}, days[math.ceil(#days / 2)], {}
    for i, row in ipairs(run("type = note AND noteType = " .. int(FH.core.carrier_id(env.tax, "memory")) .. ' AND meta.date >= "' .. from
        .. '" AND meta.date < "' .. D.add(to, 1) .. '" ORDER BY meta.date DESC, id DESC', 100).items or {}) do
        local day = M.day_of(tostring(row.meta and row.meta.date or ""))
        if day then
            found[#found + 1] = { id = row.id, away = math.abs(D.diff(middle, day)), at = i,
                label = M.cut(M.title({ kind = "memory", name = row.name, description = row.description }), 60) .. " (" .. D.short(day, env.today) .. ")" }
        end
    end
    table.sort(found, function(a, b)
        if a.away ~= b.away then return a.away < b.away end
        return a.at < b.at
    end)
    for i = 1, math.min(M.NEAR_SHOWN, #found) do out[i] = { id = found[i].id, label = found[i].label } end
    return out
end

-- Puts photos of the album with a memory that is there already. They keep their own words,
-- people and day.
A.op("photos_join", function(args, env)
    local row = A.entry("note", args.id, "memory", env.tax)
    local have, added = linked_photos(row.id), {}
    for _, p in ipairs(rows_of(env, id_list(args.ids))) do
        if not has(have, p.row.id) and not has(added, p.row.id) then added[#added + 1] = p.row end
    end
    if #added == 0 then A.fail("It stands there already. Reload the page.") end
    A.must(mah.db.add_resources_to_note(row.id, ids_of(added)))
    return {
        message = photos_text(#added) .. " put with “" .. M.cut(flat(row.name), 60) .. "”.",
        undo = { op = "memory_back", id = row.id, photos = ids_of(added) }, url = M.place("note", row.id, real_day(env, row.meta.date)),
    }
end)

-- Videos that the browser has just uploaded, as every file of the library: no photo of the
-- album, but with the memory they came along with (args.note), if there is one.
A.op("videos_add", function(args, env)
    local rows, names, undo = videos_arg(args.ids), {}, { op = "videos_back", ids = {}, fresh = args.fresh }
    if #rows == 0 then A.fail("Choose a video first.") end
    for i, row in ipairs(rows) do names[i], undo.ids[i] = M.cut(flat(row.name or "A video"), 60), row.id end
    local message, url = table.concat(names, ", ") .. (#rows == 1 and " is" or " are") .. " in the library", FH.core.entity_url("resource", int(rows[1].id))
    if args.note then
        local note = A.entry("note", args.note, "memory", env.tax)
        local have, added = linked_photos(note.id), {}
        for _, row in ipairs(rows) do if not has(have, row.id) then added[#added + 1] = row.id end end
        local own = {}
        for _, id in ipairs(A.resource_ids(args.fresh)) do if listed(added, id) then own[#own + 1] = id end end
        if #added > 0 then A.must(mah.db.add_resources_to_note(note.id, added)) end
        if #own > 0 then
            add_own(note.meta, own)
            A.write("note", note, { meta = note.meta })
        end
        message = message .. ", with “" .. M.cut(M.title({ kind = "memory", name = note.name, description = note.description }), 60) .. "”"
        url = M.place("note", note.id, real_day(env, note.meta.date))
        undo.ids = added
        undo.note = note.id
    end
    return { message = message .. "." .. (args.next == true and " It goes with the memory when you save one now." or ""), url = url, undo = undo }
end)

A.op("videos_back", function(args, env)
    local note = args.note and A.entry("note", args.note, "memory", env.tax).id
    local ids, drop = A.resource_ids(args.ids), only_here(env, A.resource_ids(args.fresh), note)
    if note and #ids > 0 then A.must(mah.db.remove_resources_from_note(note, ids)) end
    return { message = (#drop > 0 and (#drop == 1 and "The video is" or "The videos are") .. " out of the library again." or "Undone."), drop = drop }
end)

-- Deletes photos for good, which nothing brings back: the page asks before. One that
-- stands in a memory or another note stays, and the message names it.
A.op("photos_delete", function(args, env)
    local drop, stay, holder, noun = {}, 0, nil, photos_text
    for _, id in ipairs(id_list(args.ids)) do
        local row = A.entry("resource", id, nil, env.tax)
        local category = row.resourceCategoryId
        if category ~= FH.core.carrier_id(env.tax, "photo") and category ~= FH.core.carrier_id(env.tax, "keepsake") and category ~= env.tax.default_resource_category then
            A.fail("That is no photo of the album any more. Reload the page.")
        end
        if is_video(row) then noun = function(n) return int(n) .. (n == 1 and " file" or " files") end end
        local full = A.must(mah.db.get_resource(id))
        local note = (full.notes or {})[1]
        if note then
            stay = stay + 1
            holder = holder or M.memory_of(env, id) or { name = M.cut(flat(note.name), 60), url = FH.core.entity_url("note", int(note.id)), other = true }
        else
            drop[#drop + 1] = id
        end
    end
    local whose = holder and (holder.other and "the note “" or "the memory “") .. holder.name .. "”"
    if #drop == 0 then
        error({
            user = (stay == 1 and "This photo belongs to " or "These photos belong to a memory or a note, the first to ") .. whose .. ", so " .. (stay == 1 and "it was" or "they were")
                .. " not deleted. Take " .. (stay == 1 and "it" or "them") .. " out there first.",
            url = holder.url,
        }, 0)
    end
    return {
        message = noun(#drop) .. " deleted." .. (stay > 0 and (" " .. noun(stay) .. " stayed: " .. (stay == 1 and "it belongs to " or "they belong to a memory or a note, the first to ") .. whose .. ".") or ""),
        drop = drop, url = holder and holder.url,
    }
end)

-- Takes a memory out of the album; its photos stay. The undo writes it again, so one
-- that holds more than words and photos is not removed from here.
A.op("memory_remove", function(args, env)
    local row = A.entry("note", args.id, "memory", env.tax)
    local full = A.must(mah.db.get_note(row.id))
    for i, block in ipairs(type(full.blocks) == "table" and full.blocks or {}) do
        if i > 1 or block.type ~= "text" then A.fail("There is more on its page than words and photos. Open it to delete it there.") end
    end
    local tags = {}
    for _, tag in ipairs(type(full.tags) == "table" and full.tags or {}) do tags[#tags + 1] = tag.id end
    local groups = ids_of(run("type = group AND notes = " .. int(row.id), 1000).items or {})
    local files = linked_photos(row.id)
    local photos = ids_of(files)
    local videos = 0
    for _, file in ipairs(files) do videos = videos + (is_video(file) and 1 or 0) end
    local own = only_here(env, its_own(row.meta, photos), row.id)
    local stay = #photos - #own
    local offer = delete_offer(own, files, stay > 0 and "Delete " .. files_text(own, files) .. " too" or videos > 0 and (#files == 1 and "Delete the video too" or "Delete photos and videos too")
        or #photos == 1 and "Delete the photo too" or "Delete the photos too", " Then the memory cannot be brought back either."
        .. (stay == 0 and "" or stay == 1 and " The other one stays: it was here before the memory, or is used elsewhere."
            or " The other " .. int(stay) .. " stay: they were here before the memory, or are used elsewhere."))
    A.erase("note", row.id)
    return {
        message = "Memory removed." .. stay_text(files), offer = offer,
        undo = { op = "memory_again", name = row.name, description = row.description, owner_id = row.ownerId, meta = row.meta,
            tags = tags, groups = groups, resource_ids = photos },
    }
end)

A.op("memory_again", function(args, env)
    if type(args.name) ~= "string" then A.fail("That cannot be undone here.") end
    local function list(v) return type(v) == "table" and #v > 0 and v or nil end
    local note = A.create_note(env.tax, "memory", {
        name = args.name, description = type(args.description) == "string" and args.description or nil,
        owner_id = U.positive_int(args.owner_id), meta = type(args.meta) == "table" and args.meta or {},
        groups = list(args.groups), resources = list(args.resource_ids),
    })
    if list(args.tags) then A.must(mah.db.add_tags("note", note.id, args.tags)) end
    -- What went to a to-do for a moment is in the album again.
    for _, p in ipairs(rows_of(env, A.resource_ids(args.album))) do
        if p.row.resourceCategoryId == env.tax.default_resource_category then
            A.write("resource", p.row, { resource_category_id = FH.core.carrier_id(env.tax, "photo") })
        end
    end
    return { message = "Back again." }
end)

-- ---------------------------------------------------------------------------
-- What goes on paper
-- ---------------------------------------------------------------------------

local function print_year(v)
    local year = U.positive_int(v)
    if not year or year < D.MIN_YEAR or year >= D.MAX_YEAR then A.fail("That year could not be read.") end
    return year
end

local function print_key(v)
    if type(v) ~= "string" or not v:find("^m?%d+$") or #v > 12 then A.fail("That entry could not be read.") end
    return v
end

-- Whose print it is, nil for the family's.
local function print_person(v)
    if v == nil then return nil end
    return U.positive_int(v) or A.fail("That person could not be read.")
end

-- Leaves one memory or photo out of the printed year, or puts it in. args.now, in an undo, is
-- what it takes back: a later choice of somebody else stays.
A.op("print", function(args)
    local year, key = print_year(args.year), print_key(args.key)
    local choice = (args.choice == "in" or args.choice == "out") and args.choice or nil
    local person = print_person(args.person)
    local was = M.print_choices(year, person)[key]
    if args.now and (was or "") ~= args.now then A.fail("That was changed again in the meantime, so it was not undone.") end
    M.choose_print(year, key, choice, person)
    if args.now then return { message = "Undone." } end
    local name = type(args.name) == "string" and args.name ~= "" and (": " .. args.name) or ""
    return {
        message = not args.on and ("Left out" .. name .. ". It waits below its month.") or ("Put in" .. name .. "."),
        undo = { op = "print", year = year, person = person, key = key, choice = was or "", now = choice or "" },
    }
end)

-- Back to what the hub picks, for these entries.
A.op("print_reset", function(args)
    local year, back = print_year(args.year), {}
    local person = print_person(args.person)
    local choices = M.print_choices(year, person)
    for i, v in ipairs(type(args.keys) == "table" and args.keys or {}) do
        local key = print_key(v)
        if i <= 3000 and choices[key] then
            back[#back + 1] = { key = key, choice = choices[key] }
            M.choose_print(year, key, nil, person)
        end
    end
    return { message = "The hub picks again.", undo = #back > 0 and { op = "print_again", year = year, person = person, back = back } or nil }
end)

-- The undo of that, except for what somebody has chosen anew.
A.op("print_again", function(args)
    local year = print_year(args.year)
    local person = print_person(args.person)
    local choices = M.print_choices(year, person)
    for i, b in ipairs(type(args.back) == "table" and args.back or {}) do
        local key = i <= 3000 and type(b) == "table" and print_key(b.key)
        if key and not choices[key] and (b.choice == "in" or b.choice == "out") then M.choose_print(year, key, b.choice, person) end
    end
    return { message = "Undone." }
end)
