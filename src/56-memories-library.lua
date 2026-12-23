-- Photos that came into the library another way than through the hub: the ordinary upload
-- form asks for no day, and files a picture as no photo unless somebody says so.
--
-- The day stands in the file, which only the browser reads. A page asks api/undated for a
-- few photos that nobody has looked at yet, reads the beginning of each file, and sends what
-- it found (op `photo_days`). One that says nothing is marked (`day_unknown`) and not read
-- again. A day somebody has set is never touched.

local M = FH.memories
local D, U, A = FH.dates, FH.ui, FH.actions
local esc, int = FH.util.esc, U.int
local run, photos_text, real_day = M.lib.run, M.lib.photos_text, M.lib.real_day

-- How many files a page reads by itself, and how many when somebody asks for the others.
M.DAYS_READ, M.DAYS_MORE = 20, 100
-- So many pictures outside of the album stand there with their ticks set; more wait behind a button.
M.HANDFUL = 12

local IMAGES = ' AND contentType ~ "image/*"'
local MOST = 100

-- What the browser needs to find the day of a picture: the file, and the names it had.
local function file_of(row)
    return { id = row.id, v = row.hash or "", names = { row.originalName or "", row.name or "" } }
end

local function dayless(meta)
    return meta.taken_on == nil or meta.taken_on == ""
end

-- { photos = { { id, v, names } }, more = true when there are others }
function M.day_wanted(tax, can_write, n)
    local category = tax and can_write and FH.core.carrier_id(tax, "photo")
    if not category then return { ok = true } end
    n = math.min(n or M.DAYS_READ, M.DAYS_MORE)
    local photos = {}
    local rows = run("type = resource AND category = " .. int(category) .. ' AND (meta.taken_on IS NULL OR meta.taken_on = "") AND meta.day_unknown IS NULL'
        .. IMAGES .. " ORDER BY id DESC", n + 1).items or {}
    for i = 1, math.min(n, #rows) do photos[i] = file_of(rows[i]) end
    return { ok = true, photos = #photos > 0 and photos or nil, more = #rows > n or nil }
end

-- What the browser found, { ["12"] = "2022-12-22", ["13"] = "" }, as { [12] = "2022-12-22", [13] = "" }.
local function found_arg(v)
    local out, ids = {}, {}
    for key, day in pairs(type(v) == "table" and v or {}) do
        local id = U.positive_int(key)
        if id and type(day) == "string" and #ids < MOST then
            ids[#ids + 1], out[id] = id, day
        end
    end
    table.sort(ids)
    return out, ids
end

local function rows_by_id(ids, category)
    if #ids == 0 then return {} end
    local parts = {}
    for i, id in ipairs(ids) do parts[i] = "id = " .. int(id) end
    return run("type = resource AND category = " .. int(category) .. " AND (" .. table.concat(parts, " OR ") .. ") ORDER BY id ASC", MOST).items or {}
end

-- Puts the day of its file into the meta of a row that has none, or the mark that the file
-- does not say it. Returns the day, or nil.
local function put_day(env, meta, found)
    if found == nil or not dayless(meta) then return nil end
    local day = real_day(env, found)
    if day then meta.taken_on = day else meta.day_unknown = true end
    return day
end

-- Takes such days back, except where somebody has set another one since. The mark stays, or
-- the next page would read the file again.
local function take_back(meta, day)
    if type(day) ~= "string" or meta.taken_on ~= day then return end
    meta.taken_on, meta.day_unknown = nil, true
end

local function meta_of(row)
    return type(row.meta) == "table" and row.meta or {}
end

A.op("photo_days", function(args, env)
    local found, ids = found_arg(args.found)
    local photo = FH.core.carrier_id(env.tax, "photo")
    local days, moved, newest, changed = {}, 0, nil, nil
    for _, row in ipairs(photo and rows_by_id(ids, photo) or {}) do
        local meta = meta_of(row)
        local open = dayless(meta) and not meta.day_unknown
        local day = open and put_day(env, meta, found[row.id])
        if open then A.must(mah.db.patch_resource(row.id, { meta = A.encode_meta(meta) })) end
        if day then
            days[int(row.id)], changed = day, true
            -- One of today that was added today stands where it stood.
            if day ~= tostring(row.createdAt or ""):sub(1, 10) then
                moved = moved + 1
                if not newest or day > newest.day then newest = { id = row.id, day = day } end
            end
        end
    end
    if moved == 0 then return { changed = changed } end
    local home = M.memory_of(env, newest.id)
    return {
        changed = true,
        message = photos_text(moved) .. " moved to the day " .. (moved == 1 and "it was taken, " .. D.short(newest.day, env.today) or "they were taken") .. ".",
        url = home and home.url or M.place("resource", newest.id, newest.day), undo = { op = "photo_days_back", days = days },
    }
end)

A.op("photo_days_back", function(args, env)
    local days, ids = found_arg(args.days)
    for _, row in ipairs(rows_by_id(ids, FH.core.carrier_id(env.tax, "photo"))) do
        local meta = meta_of(row)
        if meta.taken_on == days[row.id] then
            take_back(meta, days[row.id])
            A.must(mah.db.patch_resource(row.id, { meta = A.encode_meta(meta) }))
        end
    end
    return { message = "Undone." }
end)

-- ---------------------------------------------------------------------------
-- Pictures that are not in the album
-- ---------------------------------------------------------------------------

function M.unfiled_text(n)
    return int(n) .. (n == 1 and " picture" or " pictures") .. " of the library " .. (n == 1 and "is" or "are") .. " not in the album"
end

-- Second, how many there are. Pictures of the library that nobody filed: small ones to tick, and the way into the album.
-- A receipt that somebody has photographed is kept out of it, and not offered again.
function M.unfiled_html(env)
    local default = env.tax.default_resource_category
    if not default or not env.can_write then return "", 0 end
    local query = "type = resource AND category = " .. int(default) .. IMAGES .. " AND meta.album IS NULL" .. M.loose(env.tax)
    local counted = run(query .. " COUNT()").rows or {}
    local n = counted[1] and tonumber(counted[1].count) or 0
    if n == 0 then return "", 0 end
    local few, out = n <= M.HANDFUL, {}
    for i, row in ipairs(run(query .. " ORDER BY id DESC", MOST).items or {}) do
        local label = M.caption(row.name) or "Picture added " .. D.short(M.day_of(tostring(row.createdAt or "")) or env.today, env.today)
        out[i] = '<li><label class="fh-tickpic"><img src="/v1/resource/preview?id=' .. int(row.id) .. "&amp;height=300&amp;v=" .. esc(row.hash or "") .. '" alt="' .. esc(label)
            .. '" loading="lazy" decoding="async"><span><input type="checkbox" name="ids[]" value="' .. int(row.id) .. '" data-fh-file="' .. esc(FH.json.encode(file_of(row))) .. '"'
            .. (few and " checked" or "") .. "> Choose</span></label></li>"
    end
    local form = U.form("unfiled-form", "album_add", nil, "fh-unfiled") .. '<fieldset class="fh-tickpics"><legend>'
        .. (n > #out and "The newest " .. int(#out) .. ". The others follow when these are done." or "Tick the family's photos") .. '</legend><ul role="list">' .. table.concat(out) .. "</ul></fieldset>"
        .. '<p class="fh-actions"><button type="submit" class="fh-btn fh-btn--main">Add to the album</button>'
        .. '<button type="submit" class="fh-btn" name="leave" value="1">Keep out of the album</button>'
        .. (#out > 1 and '<button type="button" class="fh-btn" data-fh-tick-all>' .. (few and "Tick none" or "Tick all") .. "</button>" or "") .. "</p></form>"
    local told = M.unfiled_text(n)
    return few and '<div class="fh-unfiled__box" id="unfiled"><p>' .. told .. ".</p>" .. form .. "</div>"
        or '<details class="fh-more fh-unfiled__box" id="unfiled"><summary class="fh-btn">' .. told .. "</summary>" .. form .. "</details>", n
end

-- The ticked ones. args.found are the days the browser read from the files, as above.
A.op("album_add", function(args, env)
    local found, ids = found_arg(args.found), A.resource_ids(args.ids)
    if #ids == 0 then A.fail("Tick a picture first.") end
    if #ids > MOST then A.fail("Those are too many at once. Choose up to " .. int(MOST) .. " pictures.") end
    local rows, undo, own = rows_by_id(ids, env.tax.default_resource_category), {}, 0
    if #rows == 0 then A.fail("They are filed already. Reload the page.") end
    local n = #rows
    if args.leave then
        for i, row in ipairs(rows) do
            local meta = meta_of(row)
            meta.album, undo[i] = "no", { id = row.id }
            A.must(mah.db.patch_resource(row.id, { meta = A.encode_meta(meta) }))
        end
        return {
            message = (n == 1 and "1 picture stays" or int(n) .. " pictures stay") .. " out of the album. " .. (n == 1 and "It is" or "They are") .. " in the library as before.",
            undo = { op = "album_back", rows = undo, leave = true },
        }
    end
    local photos, last = {}, nil
    for i, row in ipairs(rows) do
        local meta = meta_of(row)
        local day = put_day(env, meta, found[row.id])
        A.must(mah.db.patch_resource(row.id, { resource_category_id = FH.core.carrier_id(env.tax, "photo"), meta = A.encode_meta(meta) }))
        undo[i] = { id = row.id, day = day }
        photos[i] = { row = row, day = real_day(env, meta.taken_on) }
        if photos[i].day then own = own + 1 end
        local at = photos[i].day or M.day_of(tostring(row.createdAt or "")) or env.today
        if not last or at > last.day then last = { id = row.id, day = at } end
    end
    return {
        message = photos_text(n) .. " added to the album." .. (own == n and (n == 1 and " It stands on the day it was taken." or " Each stands on the day it was taken.")
            or (n == 1 and " Its day is not known." or " The day of " .. int(n - own) .. " is not known.")),
        url = M.place("resource", last.id, last.day), undo = { op = "album_back", rows = undo },
        offer = { label = n == 1 and "Say more about it" or "Say more about them", op = { photos = M.photo_facts(photos, {}) } },
    }
end)

-- Undoes that for each picture that is still where it was put.
A.op("album_back", function(args, env)
    local photo, default = FH.core.carrier_id(env.tax, "photo"), env.tax.default_resource_category
    for i, was in ipairs(type(args.rows) == "table" and args.rows or {}) do
        if i > MOST or type(was) ~= "table" then break end
        local row = A.entry("resource", was.id, nil, env.tax)
        if args.leave and row.resourceCategoryId == default then
            row.meta.album = nil
            A.must(mah.db.patch_resource(row.id, { meta = A.encode_meta(row.meta) }))
        elseif not args.leave and row.resourceCategoryId == photo then
            take_back(row.meta, was.day)
            A.must(mah.db.patch_resource(row.id, { resource_category_id = default, meta = A.encode_meta(row.meta) }))
        end
    end
    return { message = "Undone." }
end)
