-- The shopping list: one list that is always there, ticked off with a thumb.
--
-- A list is an ordinary Shopping List note and its items are the note's to-do
-- block, so the note page and a share link show and tick the same list. What
-- the household usually buys is the note's "often" field, a line of text; the way it
-- goes through the shop is "shop_order", learned from the order of the ticks, or "usual". What
-- was never ticked there stands where src/53-shelves.lua guesses it to be.
--
--   FH.shopping.add(env, items, opts)   puts things on the everyday list
--   FH.shopping.change(env, changes)    lowers or removes open lines
--   FH.shopping.find_list(text, lists)  the list that "drugstore: shampoo" names
--   FH.shopping.hub_section(env)        the section of the hub
--
-- An op names the item and the state it should have, never "toggle", so a
-- second tap or a second shopper changes nothing twice.

FH.shopping = FH.shopping or {}
local S = FH.shopping
local A = FH.actions
local U = FH.ui
local esc = FH.util.esc

S.PATH = U.ROOT .. "/shopping"
S.LABEL_MAX = 120
S.ADD_MAX = 100
S.ITEMS_MAX = 300
S.OFTEN_KEPT = 40
S.OFTEN_SHOWN = 12
S.WAY_KEPT = 200
S.HOME_KEPT = 100
S.HUB_SHOWN = 6
S.NAME = "Shopping"
S.SUMMARY = "On this list: "
-- A trip teaches the order of the shop when this many things were ticked, and at least half
-- of what was to buy: three things on the way home say nothing about it.
S.LEARN_FROM = 6
-- What shop_order says when somebody wants the usual order, whatever is ticked.
S.USUAL = "usual"
-- A list longer than this has the names of the aisles in it.
S.AISLES_FROM = 12

U.PAGES[#U.PAGES + 1] = { key = "shopping", path = S.PATH, label = "Shopping", order = 20 }

-- Whether this host lets a plugin write the blocks of a note.
function S.host_ok()
    return type(mah.db.create_note_block) == "function" and type(mah.db.update_note_block) == "function"
end

-- ---------------------------------------------------------------------------
-- Text
-- ---------------------------------------------------------------------------

local function norm(label)
    return FH.util.trim((tostring(label):gsub("%s+", " "))):lower()
end

-- What a line is about, whatever its amount: "2 l milk" and "Milk" are both "milk".
local function key_of(label)
    return (FH.week.split_amount(norm(label)).key:gsub(";", ","))
end

-- "milk", "milk and eggs", "milk, eggs, bread and 4 more".
function S.names(labels)
    local n = #labels
    if n > 4 then return table.concat(labels, ", ", 1, 3) .. " and " .. (n - 3) .. " more" end
    if n < 2 then return labels[1] or "" end
    return table.concat(labels, ", ", 1, n - 1) .. " and " .. labels[n]
end

-- What is usually bought, as the note keeps it: with semicolons, because "2 carrots,
-- chopped" is one thing.
function S.often(text)
    local out = {}
    for part in (type(text) == "string" and text or ""):gmatch("[^;\n]+") do
        part = FH.util.trim(part)
        if part ~= "" then out[#out + 1] = part end
    end
    return out
end

-- What a thing is called when it is bought again: "2 cauliflowers" is cauliflowers. A bare
-- number behind it may be part of the name, as in "Aptamil 2".
function S.plain(label)
    return FH.week.bare_number(label) and label or FH.amounts.read(label).plain
end

local function is_in(labels, label)
    local bare, key = FH.week.bare_number(label), key_of(label)
    for i, have in ipairs(labels) do
        if norm(have) == norm(label) or not bare and not FH.week.bare_number(have) and key_of(have) == key then return i end
    end
end

-- "Pizza for dinner" was for one evening.
local function one_evening(label) return norm(label):find("%sfor%s+dinner$") ~= nil end

-- What is bought most, first. A thing that is bought again moves halfway to the
-- front, so the weekly things settle there and a one-off stays at the end.
function S.often_after(often, bought)
    local out = {}
    for _, label in ipairs(often) do out[#out + 1] = label end
    for _, label in ipairs(bought) do
        local at = is_in(out, label)
        if at then
            table.insert(out, math.max(1, math.floor(at / 2)), S.plain(table.remove(out, at)))
        else
            if #out >= S.OFTEN_KEPT then table.remove(out) end
            out[#out + 1] = label
        end
    end
    return out
end

-- The way through the shop, as keys of things, after one more trip. The things of the
-- trip take the places they had among themselves in the order they were ticked now; one
-- that is new comes behind the one ticked before it. Pure.
function S.way_after(way, ticked)
    local out, trip, today, known = {}, {}, {}, {}
    local on_way = {}
    for _, key in ipairs(way) do on_way[key] = true end
    for _, key in ipairs(ticked) do
        if key ~= "" and not today[key] then
            today[key], trip[#trip + 1] = true, key
            if on_way[key] then known[#known + 1] = key end
        end
    end
    local next_known = 0
    for _, key in ipairs(way) do
        if today[key] then
            next_known = next_known + 1
            key = known[next_known]
        end
        out[#out + 1] = key
    end
    local function place(key)
        for i, have in ipairs(out) do if have == key then return i end end
    end
    for i, key in ipairs(trip) do
        if not on_way[key] then
            local at = i > 1 and place(trip[i - 1]) + 1 or known[1] and place(known[1]) or #out + 1
            table.insert(out, at, key)
        end
    end
    while #out > S.WAY_KEPT do table.remove(out) end
    return out
end

-- ---------------------------------------------------------------------------
-- Reading and writing a list
-- ---------------------------------------------------------------------------

local function meta_of(row)
    if type(row.meta) == "table" then return row.meta end
    local ok, meta = pcall(mah.json.decode, row.meta or "")
    return ok and type(meta) == "table" and meta or {}
end

S.meta_of = meta_of

-- Whether a list note, as query_notes returns it, is put away.
function S.put_away(note)
    return meta_of(note).archived == true
end

-- A note as a list: { id, name, store, meta, archived, blocks, open, ticked, often, once, way, home, ready, nothing }.
-- `once` are the things of `often` that were bought a single time so far.
-- `usual` says that the order of the ticks is not wanted, and `aisles` that the open things
-- stand by aisle, with enough of them for headings.
-- An item is { id, label, checked, nth, block }, nth being the place of its tick among
-- the ticks. A note may hold several to-do blocks: all of them are shown, and new items
-- go to the first. `open` stands in the order of the shop.
function S.read(row)
    local meta = meta_of(row)
    local list = {
        id = row.id, name = row.name or "", meta = meta, archived = meta.archived == true,
        store = type(meta.store) == "string" and meta.store or "", description = row.description or "",
        often = S.often(meta.often), once = S.often(meta.often_once), way = S.often(meta.shop_order), home = S.often(meta.at_home),
        ready = S.often(meta.ready_made), nothing = S.often(meta.needs_nothing), usual = meta.shop_order == S.USUAL,
        blocks = {}, open = {}, ticked = {},
    }
    if list.usual then list.way = {} end
    for _, block in ipairs(row.blocks or {}) do
        if block.type == "text" then list.has_text = true end
        if block.type == "todos" then
            local content = type(block.content) == "table" and block.content or {}
            local state = type(block.state) == "table" and block.state or {}
            local b, checked = { id = block.id, items = {} }, {}
            for i, id in ipairs(type(state.checked) == "table" and state.checked or {}) do checked[tostring(id)] = i end
            for _, item in ipairs(type(content.items) == "table" and content.items or {}) do
                local entry = { id = tostring(item.id), label = tostring(item.label or ""), block = b }
                entry.nth = checked[entry.id]
                entry.checked = entry.nth ~= nil
                b.items[#b.items + 1] = entry
                if norm(entry.label) ~= "" then
                    local group = entry.checked and list.ticked or list.open
                    group[#group + 1] = entry
                end
            end
            list.blocks[#list.blocks + 1] = b
        end
    end
    local keys, at, shelves, labels = {}, {}, {}, {}
    for i, item in ipairs(list.open) do keys[i], labels[i] = key_of(item.label), item.label end
    local places = FH.shelves.places(keys, list.way, labels)
    for i, item in ipairs(list.open) do
        at[item], item.shelf = { places[keys[i]][1], places[keys[i]][2], i }, places[keys[i]][2]
        shelves[item.shelf] = true
    end
    -- With what is ticked: the headings stay until the shop is done.
    list.aisles = #list.way == 0 and #list.open + #list.ticked > S.AISLES_FROM and #FH.util.sorted_keys(shelves) > 1
    table.sort(list.open, function(a, b)
        for n = 1, 3 do
            if at[a][n] ~= at[b][n] then return at[a][n] < at[b][n] end
        end
        return false
    end)
    return list
end

-- The lists, the last changed one first. `id` reads only that one.
function S.lists(tax, id)
    local type_id = FH.core.carrier_id(tax, "shopping_list")
    if not type_id then return {} end
    local rows = A.must(mah.db.query_notes({
        note_type_id = type_id, include_blocks = true, limit = 100, sort_by = { "updated_at desc" },
        mrql = id and ("id = " .. U.int(id)) or nil,
    }))
    local out = {}
    for _, row in ipairs(rows) do out[#out + 1] = S.read(row) end
    return out
end

-- The lists as a page shows them, read once per render. An op reads them itself, because
-- it changes them.
function S.all(env)
    env.shop_lists = env.shop_lists or S.lists(env.tax)
    return env.shop_lists
end

-- The everyday list, where "buy milk" goes: the last used one without a store,
-- so a visit to the drugstore's own list does not redirect the milk; else the
-- last used one. Nil when there is none.
function S.standing(lists)
    local other
    for _, list in ipairs(lists) do
        if not list.archived then
            if list.store == "" then return list end
            other = other or list
        end
    end
    return other
end

function S.title(list)
    if list.store == "" or list.name:lower():find(list.store:lower(), 1, true) then return list.name end
    return list.name .. " (" .. list.store .. ")"
end

-- The list a line names, and the rest of the line: "drugstore: shampoo", "shampoo at the
-- drugstore", "shampoo from the drugstore". Only the whole name of a list or of its store
-- counts, in any case. Without one, nil and the text as it is. Pure.
function S.find_list(text, lists)
    text = FH.util.trim(tostring(text or ""))
    local lower = text:lower()
    local best, rest, size = nil, text, 0
    for _, list in ipairs(lists) do
        for _, name in ipairs({ list.name, list.store }) do
            name = norm(name)
            local front, tail = lower:sub(1, #name), lower:gsub("[%s%.!]+$", "")
            local said
            if #name > size and front == name and lower:find("^%s*:", #name + 1) then
                said = text:sub(#name + 1):gsub("^%s*:", "")
            elseif #name > size and tail:sub(-#name) == name then
                local before = tail:sub(1, #tail - #name)
                local at = before:find("%s+at%s+the%s+$") or before:find("%s+from%s+the%s+$") or before:find("%s+at%s+$") or before:find("%s+from%s+$")
                said = at and text:sub(1, at - 1) or nil
            end
            said = said and FH.util.trim(said) or nil
            if said and said ~= "" then best, rest, size = list, said, #name end
        end
    end
    return best, rest
end

local function list_url(list)
    return S.PATH .. "?list=" .. U.int(list.id)
end

-- Runs what changes a list, on a host that lets a plugin do so. The op around it is
-- one transaction (FH.actions.run).
local function locked(fn)
    if not S.host_ok() then
        A.fail("Mahresources has to be updated before the shopping list can be changed here.")
    end
    return fn()
end

local function one(env, id)
    id = U.positive_int(id)
    local list = id and S.lists(env.tax, id)[1]
    return list or A.fail("That list is gone. Reload the page.")
end

local function find(list, item_id)
    for _, block in ipairs(list.blocks) do
        for i, item in ipairs(block.items) do
            if item.id == item_id then return item, block, i end
        end
    end
end

local function same_label(list, label)
    for _, block in ipairs(list.blocks) do
        for _, item in ipairs(block.items) do
            if norm(item.label) == norm(label) then return item end
        end
    end
end

-- What is still open of these things, on the first list that has any of them: that list and its
-- items, or nil.
function S.open_of(lists, labels)
    for _, list in ipairs(S.active(lists)) do
        local out = {}
        for _, label in ipairs(labels) do
            for _, item in ipairs(list.open) do
                if key_of(item.label) == key_of(label) then
                    out[#out + 1] = item
                    break
                end
            end
        end
        if #out > 0 then return list, out end
    end
    return nil
end

-- Whether a line is a thing that stands on one of the lists, or is often bought.
function S.knows(lists, text)
    local key = key_of(text)
    for _, list in ipairs(lists) do
        for _, label in ipairs(list.often) do if key_of(label) == key then return true end end
        for _, block in ipairs(list.blocks) do
            for _, item in ipairs(block.items) do if key_of(item.label) == key then return true end end
        end
    end
    return false
end

-- "Aptamil 2" is a name where the list knows it like that, and knows no other amount of it.
local function named_so(list, label)
    if not FH.week.bare_number(label) then return false end
    local key, as_name, as_amount = key_of(label), false, false
    local function look(known)
        if norm(known) == norm(label) then as_name = true
        elseif key_of(known) == key and not FH.week.bare_number(known) then as_amount = true end
    end
    for _, known in ipairs(list.often) do look(known) end
    for _, block in ipairs(list.blocks) do for _, item in ipairs(block.items) do look(item.label) end end
    return as_name and not as_amount
end

-- What a block stores: its items, and the ids of the ticked ones.
local function stored(block)
    local items, ticks, checked = {}, {}, {}
    for i, item in ipairs(block.items) do
        items[#items + 1] = { id = item.id, label = item.label }
        -- In the order they were ticked, the one ticked now behind the others.
        if item.checked then ticks[#ticks + 1] = { id = item.id, nth = item.nth or 1000 + i } end
    end
    table.sort(ticks, function(a, b) return a.nth < b.nth end)
    for i, tick in ipairs(ticks) do checked[i] = tick.id end
    return { items = mah.json.array(items) }, { checked = mah.json.array(checked) }
end

-- The search of mahresources reads a note's name and description, not its
-- blocks, so the description names the items. A description somebody wrote stays.
local function summarize(list)
    local own = list.description:sub(1, #S.SUMMARY) == S.SUMMARY
    if list.has_text or not (own or list.description == "") then return end
    local labels = {}
    for _, block in ipairs(list.blocks) do
        for _, item in ipairs(block.items) do
            local label = FH.util.trim((item.label:gsub("[%[%]<>@]", "")))
            if label ~= "" then labels[#labels + 1] = label end
        end
    end
    local text = #labels > 0 and (S.SUMMARY .. table.concat(labels, ", ") .. ".") or ""
    if text ~= list.description then A.write("note", list, { description = text }) end
end

-- Writes the blocks fn changed. `items_too` also writes which items there are.
local function save(list, items_too)
    for _, block in ipairs(list.blocks) do
        local content, state = stored(block)
        if not block.id then
            block.id = A.must(mah.db.create_note_block(list.id, { type = "todos", content = content, state = state })).id
        else
            A.must(mah.db.update_note_block(block.id, { content = items_too and content or nil, state = state }))
        end
    end
    if items_too then summarize(list) end
end

local seq = 0
local function new_id(list)
    local id
    repeat
        seq = seq + 1
        id = "fh-" .. U.int(math.floor(mah.util.now())) .. "-" .. U.int(seq)
    until not find(list, id)
    return id
end

local function count_items(list)
    local n = 0
    for _, block in ipairs(list.blocks) do n = n + #block.items end
    return n
end

-- ---------------------------------------------------------------------------
-- Ops
-- ---------------------------------------------------------------------------

local function create_list(env, name, store)
    local note = A.create_note(env.tax, "shopping_list", { name = name, meta = { store = store } })
    return S.read({ id = note.id, name = name, meta = { store = store } })
end

-- "Another 2 lemons", "one more lemon" and "another lemon" go on top of what is there: the
-- label without that, and true. "More milk" is milk.
local function on_top(label)
    local rest = label:match("^[aA]nother%s+(.+)$")
    if rest then return FH.week.is_unit(rest:match("^%S+")) and ("1 " .. rest) or rest, true end
    local n, name = (label:gsub("^[oO]ne%s+more%s", "1 more ")):match("^(%d[%d%.,/]*)%s+more%s+(.+)$")
    if n then return n .. " " .. name, true end
    return (label:gsub("^[sS]ome%s+more%s+", ""):gsub("^[mM]ore%s+", "")), false
end

-- Second, which of them go on top; third, the beginning of one that is too long to be a thing.
local function clean(items)
    local out, seen, extra, long = {}, {}, {}, nil
    for _, raw in ipairs(type(items) == "table" and items or {}) do
        if #items > 1 and type(raw) == "string" and FH.util.ulen(raw) > S.LABEL_MAX then long, raw = FH.memories.cut(raw, 40), "" end
        local label, more = on_top(A.text(type(raw) == "string" and raw:gsub(";", ",") or raw, S.LABEL_MAX))
        if label ~= "" and not seen[norm(label)] then
            seen[norm(label)] = true
            out[#out + 1], extra[label] = label, more
        end
    end
    if #out == 0 then A.fail("Type what you need first.") end
    if #out > S.ADD_MAX then A.fail("That is too much at once. Add at most " .. S.ADD_MAX .. " things.") end
    return out, extra, long
end

-- An open line and what is wanted besides, as one quantity: "milk" and another one are two.
local function with_more(label, new)
    local Q, have = FH.amounts, FH.amounts.read(label)
    if #new.parts == 0 then new = Q.read("1 " .. new.name) end
    if #have.parts == 0 and #new.parts == 1 and new.parts[1].dim == "count" then have = Q.read("1 " .. have.name) end
    return Q.join(have, new, true)
end

-- The items as the undo keeps them: enough to put each one back where it was.
local function kept(item, at)
    return { id = item.id, label = item.label, checked = item.checked, nth = item.nth, block = item.block.id, at = at }
end

local function put_back(list, items)
    if #items > S.ITEMS_MAX then A.fail("That could not be read.") end
    list.blocks[1] = list.blocks[1] or { items = {} }
    for _, item in ipairs(items) do
        local id, label = A.text(item.id, 100), A.text(item.label, S.LABEL_MAX)
        if id ~= "" and label ~= "" and not find(list, id) then
            local block = list.blocks[1]
            for _, b in ipairs(list.blocks) do
                if b.id == item.block then block = b end
            end
            local at = math.min(U.positive_int(item.at) or 1, #block.items + 1)
            table.insert(block.items, at, { id = id, label = label, checked = item.checked == true, nth = U.positive_int(item.nth) })
        end
    end
end

-- Puts items on a list: the everyday one, or opts.list. Something still open is not
-- added twice: of "2 l milk" and "milk" the line with the amount stays. With "4 eggs" on the
-- list and "6 eggs" typed the line stays as it is, and she is asked: only she knows whether
-- that is six or ten. With opts.sum both are added up, as for the dinners and for "another 2
-- eggs", and with opts.larger the larger amount counts. Something ticked is needed
-- again, on a line of its own where it adds up. What another list has as well is said, with a
-- button that leaves it on this one.
function S.add(env, items, opts)
    local labels, extra, long = clean(items)
    opts = opts or {}
    return locked(function()
        local Q, lists = FH.amounts, S.active(S.lists(env.tax))
        local list
        if opts.list then
            list = one(env, opts.list)
            if list.archived then A.fail("That list is put away. Bring it back first.") end
        else
            list = S.standing(lists) or create_list(env, S.NAME)
        end
        list.blocks[1] = list.blocks[1] or { items = {} }
        -- What stood there for all of these leaves the list.
        local stood, from, place = nil, nil, nil
        if opts.gone then stood, from, place = find(list, tostring(opts.gone)) end
        local back = stood and not stood.checked and { { id = stood.id, label = stood.label, block = from.id, at = place, nth = stood.nth } } or nil
        if back then table.remove(from.items, place) end
        local block, added, there, again, changed = list.blocks[1], {}, {}, {}, {}
        -- What each touched line was before, by its id; "" for one that is new.
        local lines, ids, asks = {}, {}, {}
        for _, label in ipairs(labels) do
            local new, open, joined = Q.read(label), nil, nil
            local sum = opts.sum or extra[label]
            for _, b in ipairs(named_so(list, label) and {} or list.blocks) do
                for _, item in ipairs(b.items) do
                    if not joined and not item.checked and key_of(item.label) == key_of(label) then
                        local line = Q.read(item.label)
                        open = item
                        -- "2 lemons, 3 lemons" in one go are five.
                        joined = extra[label] and with_more(item.label, new) or Q.join(line, new, sum or lines[item.id] == "")
                        if joined and not (sum or opts.larger or lines[item.id] == "" or Q.vague(line) or Q.vague(new)) then
                            asks[#asks + 1] = { label = label, larger = joined.label ~= line.label and joined, sum = Q.join(line, new, true) }
                            joined = line
                        end
                    end
                end
            end
            local have = not joined and same_label(list, label)
            if have and have.checked and sum then have = nil end
            if joined and joined.label ~= open.label then
                if not lines[open.id] then
                    lines[open.id], ids[#ids + 1] = open.label, open.id
                    changed[#changed + 1] = open
                end
                open.label = joined.label
            elseif joined then
                there[#there + 1] = open.label
            elseif have and have.checked then
                have.checked, have.nth = false, nil
                again[#again + 1], added[#added + 1] = have.id, have
            elseif have then
                there[#there + 1] = have.label
            else
                -- On top, in the order they were given: that is where she looks.
                local item = { id = new_id(list), label = label, checked = false }
                local at = 1
                for _, id in ipairs(ids) do if lines[id] == "" then at = at + 1 end end
                table.insert(block.items, at, item)
                lines[item.id], ids[#ids + 1] = "", item.id
                added[#added + 1] = item
            end
        end
        if count_items(list) > S.ITEMS_MAX then A.fail("The list is full. Clear the ticked things first.") end

        local where = list.store == "" and "the shopping list" or ("the list " .. S.title(list))
        local grown, undo = {}, {}
        for _, item in ipairs(changed) do
            grown[#grown + 1] = item.label .. " instead of " .. lines[item.id]
        end
        local elsewhere, gather = S.elsewhere(lists, list, labels)
        local choices = S.ask(list, asks)
        choices[#choices + 1] = gather
        local offer = #choices > 1 and { choices = choices } or choices[1]
        if long then elsewhere = elsewhere .. ' Too long for the list, so it was left out: "' .. long .. '".' end
        if #ids == 0 and #again == 0 then
            for i, label in ipairs(there) do there[i] = Q.for_shop(label) end
            return { message = "Already on " .. where .. ": " .. S.names(there) .. "." .. elsewhere, url = list_url(list), offer = offer }
        end
        -- A line can have grown once more since it was added: "milk, 2 l milk".
        for i, item in ipairs(added) do added[i] = Q.for_shop(item.label) end
        for i, label in ipairs(there) do there[i] = Q.for_shop(label) end
        for i, id in ipairs(ids) do undo[i] = { id = id, now = find(list, id).label, was = lines[id] } end
        save(list, #ids > 0)
        local said = {}
        if #added > 0 then said[1] = "Added " .. S.names(added) .. " to " .. where .. "." end
        if #grown > 0 then said[#said + 1] = (#added > 0 and "Now " or "On " .. where .. " now: ") .. S.names(grown) .. "." end
        if #there > 0 then said[#said + 1] = "Already there: " .. S.names(there) .. "." end
        return {
            message = table.concat(said, " ") .. elsewhere,
            undo = { op = "shop_take_back", list = list.id, lines = undo, tick = again, items = back },
            url = list_url(list), offer = offer,
        }
    end)
end

-- The buttons for amounts that were typed for something on the list: "Make it 8".
function S.ask(list, asks)
    local out, items = {}, {}
    for i, ask in ipairs(asks) do items[i] = ask.label end
    local function put(label, how) out[#out + 1] = { label = label, op = { op = "shop_add", list = list.id, items = items, [how] = true } } end
    if #asks == 1 then
        if asks[1].larger then put("Make it " .. FH.amounts.for_shop(asks[1].larger.label), "larger") end
        put("Make it " .. FH.amounts.for_shop(asks[1].sum.label), "sum")
    elseif #asks > 1 then
        put("Add them up", "sum")
    end
    return out
end

-- What of these is open on another list too, as " Butter is on Drugstore, too." and the offer
-- to have it on `list` alone.
function S.elsewhere(lists, list, labels)
    local keys, found, names, where = {}, {}, {}, {}
    for _, label in ipairs(labels) do keys[key_of(label)] = true end
    for _, other in ipairs(lists) do
        for _, item in ipairs(other.id ~= list.id and other.open or {}) do
            if keys[key_of(item.label)] then
                found[#found + 1], names[#names + 1] = { list = other.id, item = item.id }, item.label
                if not FH.util.contains(where, S.title(other)) then where[#where + 1] = S.title(other) end
            end
        end
    end
    if #found == 0 then return "" end
    return " On " .. S.names(where) .. " as well: " .. S.names(names) .. ".",
        { label = "Only on " .. S.title(list), op = { op = "shop_gather", to = list.id, items = found } }
end

-- Lowers or removes open lines. `changes` are { list, item, to }, `to` being the new
-- label, or "" to take the line off. Returns the ops that put them back.
function S.change(env, changes)
    return locked(function()
        local by_list, undo = {}, {}
        for _, c in ipairs(changes) do
            by_list[c.list] = by_list[c.list] or {}
            table.insert(by_list[c.list], c)
        end
        for _, id in ipairs(FH.util.sorted_keys(by_list)) do
            local list, lines, gone = one(env, id), {}, {}
            -- From the end, so that each one's place is where it stands now.
            for _, block in ipairs(list.blocks) do
                for at = #block.items, 1, -1 do
                    local item = block.items[at]
                    for _, c in ipairs(by_list[id]) do
                        if c.item == item.id and c.to == "" then
                            table.insert(gone, 1, kept(item, at))
                            table.remove(block.items, at)
                        elseif c.item == item.id then
                            lines[#lines + 1] = { id = item.id, now = c.to, was = item.label }
                            item.label = c.to
                        end
                    end
                end
            end
            save(list, true)
            undo[#undo + 1] = { op = "shop_take_back", list = list.id, lines = lines, items = gone }
        end
        return undo
    end)
end

-- What she writes out of habit in front of a thing. In the capture box the same words say
-- that it is shopping.
local HABIT = { "^buy%s+", "^get%s+", "^need%s+", "^we%s+need%s+", "^we%s+are%s+out%s+of%s+", "^out%s+of%s+" }

-- A form sends `text`, a chip `items`.
A.op("shop_add", function(args, env)
    local items = args.items
    if type(args.text) == "string" then
        if #args.text > 2000 then A.fail("That is too much at once.") end
        local needs = FH.week.shop_line(env, args.text, { list = args.list })
        if needs then
            needs.url = nil
            return needs
        end
        items = FH.capture.items(args.text)
        for i, item in ipairs(items) do
            item = FH.capture.spoken_thing(item)
            items[i] = item
            for _, words in ipairs(HABIT) do
                local _, last = item:lower():find(words)
                if last then
                    items[i] = item:sub(last + 1)
                    break
                end
            end
        end
    end
    local result = S.add(env, items, { list = args.list, sum = args.sum == true, larger = args.larger == true })
    result.url = nil
    if type(args.text) == "string" and #items == 1 and not result.offer and result.undo then
        result.offer = FH.week.shop_instead(env, FH.util.trim(items[1]), result.undo.list, result.undo.lines)
    end
    return result
end)

local function id_list(v)
    local out = {}
    for _, id in ipairs(type(v) == "table" and v or {}) do out[#out + 1] = tostring(id) end
    return out
end

-- Undoes what S.add and S.change did: `lines` get the label they had, or leave the list
-- when they were new; `tick` is ticked again; `items` come back.
A.op("shop_take_back", function(args, env)
    return locked(function()
        local list = one(env, args.list)
        for _, line in ipairs(type(args.lines) == "table" and args.lines or {}) do
            local item, block, at = find(list, tostring(line.id))
            local was = A.text(line.was, S.LABEL_MAX)
            if item and item.label ~= line.now then
                A.fail("That was changed again in the meantime, so it was not undone.")
            elseif item and was == "" then
                table.remove(block.items, at)
            elseif item then
                item.label = was
            end
        end
        put_back(list, type(args.items) == "table" and args.items or {})
        for _, id in ipairs(id_list(args.tick)) do
            local item = find(list, id)
            if item then item.checked = true end
        end
        save(list, true)
        return { message = "Undone." }
    end)
end)

A.op("shop_set", function(args, env)
    if type(args.checked) ~= "boolean" then A.fail("That could not be read. Reload the page.") end
    return locked(function()
        local list = one(env, args.list)
        local item = find(list, tostring(args.item))
        if not item then
            -- The other shopper cleared it: a tick has nothing left to do.
            if args.checked then return { message = "That is off the list already." } end
            A.fail("That is not on the list any more. Add it again.")
        end
        if item.checked ~= args.checked then
            item.checked, item.nth = args.checked, nil
            save(list)
        end
        return {
            message = (args.checked and "In the basket: " or "Back on the list: ") .. FH.amounts.for_shop(item.label) .. ".",
            undo = { op = "shop_set", list = list.id, item = item.id, checked = not args.checked },
        }
    end)
end)

-- Several at once, for "bought milk and eggs": the list is written only once.
A.op("shop_tick", function(args, env)
    if type(args.checked) ~= "boolean" then A.fail("That could not be read. Reload the page.") end
    return locked(function()
        local list, names, ids = one(env, args.list), {}, {}
        for _, id in ipairs(id_list(args.items)) do
            local item = find(list, id)
            if item and item.checked ~= args.checked then
                item.checked, item.nth = args.checked, nil
                names[#names + 1], ids[#ids + 1] = FH.amounts.for_shop(item.label), item.id
            end
        end
        if #ids == 0 then return { message = "That is off the list already." } end
        save(list)
        return { message = (args.checked and "In the basket: " or "Back on the list: ") .. S.names(names) .. ".",
            undo = { op = "shop_tick", list = list.id, items = ids, checked = not args.checked } }
    end)
end)

A.op("shop_rename", function(args, env)
    local label = A.text(type(args.label) == "string" and args.label:gsub(";", ",") or nil, S.LABEL_MAX)
    if label == "" then A.fail("Type a name, or remove it from the list.") end
    return locked(function()
        local list = one(env, args.list)
        local item, block, at = find(list, tostring(args.item))
        if not item then A.fail("That is not on the list any more.") end
        local old = item.label
        if args.expect ~= nil and args.expect ~= old then A.fail("That was changed again in the meantime, so it was not undone.") end
        -- Now it is called like another line: both were to be bought, so one line has it all.
        for _, b in ipairs(args.expect == nil and not item.checked and list.blocks or {}) do
            for _, other in ipairs(b.items) do
                local joined = other ~= item and not other.checked and key_of(other.label) == key_of(label)
                    and FH.amounts.join(FH.amounts.read(other.label), FH.amounts.read(label), true)
                if joined then
                    local was, back = other.label, { kept(item, at) }
                    other.label = joined.label
                    table.remove(block.items, at)
                    save(list, true)
                    return { message = "That is one line with " .. was .. " now: " .. other.label .. ".",
                        undo = { op = "shop_take_back", list = list.id, lines = { { id = other.id, now = other.label, was = was } }, items = back } }
                end
            end
        end
        item.label = label
        save(list, true)
        return { message = "Changed to " .. label .. ".",
            undo = { op = "shop_rename", list = list.id, item = item.id, label = old, expect = label } }
    end)
end)

A.op("shop_remove", function(args, env)
    return locked(function()
        local list = one(env, args.list)
        local item, block, at = find(list, tostring(args.item))
        if not item then return { message = "That is off the list already." } end
        table.remove(block.items, at)
        save(list, true)
        return { message = "Removed " .. item.label .. ".",
            undo = { op = "shop_put_back", list = list.id, items = { kept(item, at) } } }
    end)
end)

-- Puts an item on another list. There it is to buy, also when it was ticked here.
A.op("shop_move", function(args, env)
    return locked(function()
        local list, to = one(env, args.list), one(env, args.to)
        if to.id == list.id or to.archived then A.fail("That list is put away. Reload the page.") end
        local item, block, at = find(list, tostring(args.item))
        if not item then A.fail("That is not on the list any more.") end
        local back = { op = "shop_put_back", list = list.id, items = { kept(item, at) } }
        table.remove(block.items, at)
        save(list, true)
        local put = S.add(env, { item.label }, { list = to.id, sum = true })
        return { message = item.label .. " moved to " .. S.title(to) .. ".",
            undo = { op = "undo_all", ops = put.undo and { put.undo, back } or { back } } }
    end)
end)

-- Takes things off the other lists that are on this one as well. The larger amount stays.
A.op("shop_gather", function(args, env)
    return locked(function()
        local to, labels, off = one(env, args.to), {}, {}
        for _, it in ipairs(type(args.items) == "table" and args.items or {}) do
            local list = one(env, type(it) == "table" and it.list)
            local item = list.id ~= to.id and find(list, tostring(it.item))
            if item and not item.checked and #off < S.ADD_MAX then
                labels[#labels + 1], off[#off + 1] = item.label, { list = list.id, item = item.id, to = "" }
            end
        end
        if #off == 0 then A.fail("That is on one list only by now.") end
        local ops = S.change(env, off)
        local put = S.add(env, labels, { list = to.id, larger = true })
        if put.undo then table.insert(ops, 1, put.undo) end
        return { message = "Only on " .. S.title(to) .. " now: " .. S.names(labels) .. ".", undo = { op = "undo_all", ops = ops } }
    end)
end)

-- Remembers on the everyday list that some dishes are bought as they are, or with `nothing` that they
-- need nothing at all. Returns the op that forgets it again.
local function dishes_kept(list, dishes, nothing)
    local out, seen = {}, {}
    for _, group in ipairs({ dishes, nothing and list.nothing or list.ready }) do
        for _, name in ipairs(group) do
            if not seen[norm(name)] and #out < S.HOME_KEPT then out[#out + 1], seen[norm(name)] = name:gsub(";", ","), true end
        end
    end
    return table.concat(out, "; ")
end
function S.mark_dish(env, dishes, nothing)
    local list = S.standing(S.lists(env.tax)) or create_list(env, S.NAME)
    return A.set_meta("note", list, { [nothing and "needs_nothing" or "ready_made"] = dishes_kept(list, dishes, nothing) })
end

-- Notes on the everyday list what is usually at home, the newest first, and forgets the
-- things of `needed`, a set of keys. `dishes` are marked in the same go, as in S.mark_dish: a list is
-- written once in an action. Returns the op that takes it back.
function S.keep_at_home(env, names, needed, dishes)
    local list = S.standing(S.lists(env.tax)) or create_list(env, S.NAME)
    local out, seen = {}, {}
    for _, group in ipairs({ names, list.home }) do
        for _, name in ipairs(group) do
            local key = key_of(name)
            if not needed[key] and not seen[key] and #out < S.HOME_KEPT then
                seen[key] = true
                out[#out + 1] = (name:gsub(";", ","))
            end
        end
    end
    return A.set_meta("note", list, { at_home = #out > 0 and table.concat(out, "; ") or A.NONE,
        ready_made = dishes and #dishes > 0 and dishes_kept(list, dishes) or nil })
end

-- The shop is done: the ticked things leave the list and are remembered, with the way
-- they were found in the shop. The plans of the dinners hear of it, too.
A.op("shop_clear", function(args, env)
    return locked(function()
        local list = one(env, args.list)
        local gone, bought, left = {}, {}, 0
        for _, block in ipairs(list.blocks) do
            local stay = {}
            for at, item in ipairs(block.items) do
                if item.checked then
                    gone[#gone + 1] = kept(item, at)
                    if norm(item.label) ~= "" then bought[#bought + 1] = item.label end
                else
                    stay[#stay + 1] = item
                    if norm(item.label) ~= "" then left = left + 1 end
                end
            end
            block.items = stay
        end
        if #gone == 0 then A.fail("Nothing is ticked. Somebody may have cleared it already.") end
        save(list, true)
        local function before(key) return type(list.meta[key]) == "string" and list.meta[key] or "" end
        local undo = { op = "shop_put_back", list = list.id, items = gone, often = before("often"), often_once = before("often_once") }
        local ticks, way = {}, {}
        for i, item in ipairs(gone) do ticks[i] = item end
        table.sort(ticks, function(a, b) return a.nth < b.nth end)
        for i, item in ipairs(ticks) do way[i] = key_of(item.label) end
        if not list.usual and #bought >= S.LEARN_FROM and #bought >= left then
            undo.shop_order, undo.learned = before("shop_order"), table.concat(S.way_after(list.way, way), "; ")
        end
        local said, names, once = {}, {}, {}
        for i, label in ipairs(bought) do
            said[i] = FH.amounts.for_shop(label)
            if not one_evening(label) then names[#names + 1] = S.plain(label) end
        end
        for _, name in ipairs(list.once) do if not is_in(names, name) then once[#once + 1] = name end end
        for _, name in ipairs(names) do if not is_in(list.often, name) and not is_in(once, name) then once[#once + 1] = name end end
        local often = S.often_after(list.often, names)
        A.set_meta("note", list, { often = #often > 0 and table.concat(often, "; ") or A.NONE, often_once = #once > 0 and table.concat(once, "; ") or A.NONE,
            shop_order = undo.learned })
        undo.plans = FH.week.bought(env, bought)
        return { message = "Cleared " .. S.names(said) .. ".", undo = undo }
    end)
end)

A.op("shop_put_back", function(args, env)
    return locked(function()
        local list = one(env, args.list)
        put_back(list, type(args.items) == "table" and args.items or {})
        save(list, true)
        local remembered = {}
        for _, key in ipairs({ "often", "often_once", "shop_order" }) do
            local text = args[key] ~= nil and A.text(args[key], 20000)
            if text then remembered[key] = text ~= "" and text or A.NONE end
        end
        -- Another order was chosen or learned since.
        if remembered.shop_order and list.meta.shop_order ~= args.learned then remembered.shop_order = nil end
        if next(remembered) then A.set_meta("note", list, remembered) end
        -- A plan that was changed since keeps its note: the things come back all the same.
        for _, op in ipairs(type(args.plans) == "table" and args.plans or {}) do pcall(A.OPS.restore, op, env) end
        return { message = "Back on the list." }
    end)
end)

-- The order of the list, `to`: the usual one of a shop, S.USUAL, which stays until she says
-- otherwise, or "" to learn hers from the ticks. The undo has a learned one.
A.op("shop_order", function(args, env)
    local list, to = one(env, args.list), A.text(args.to, 20000)
    local was = type(list.meta.shop_order) == "string" and list.meta.shop_order or ""
    if args.expect ~= nil and args.expect ~= was then A.fail("The order was changed again in the meantime, so it was not undone.") end
    if to == was then return { message = "The list stands in that order already." } end
    A.set_meta("note", list, { shop_order = to ~= "" and to or A.NONE })
    return {
        message = args.expect ~= nil and "Undone." or to == S.USUAL and "Now in the usual order of a shop." or "The list learns your order, the next time you tick most of it.",
        undo = { op = "shop_order", list = list.id, to = was, expect = to },
    }
end)

-- A list for one store. Naming one that exists opens it, put away or not.
A.op("shop_list_new", function(args, env)
    local name = A.text(args.name, 80)
    if name == "" then A.fail("Which store is it for?") end
    return locked(function()
        for _, list in ipairs(S.lists(env.tax)) do
            if norm(list.name) == norm(name) then
                if list.archived then A.set_meta("note", list, { archived = A.NONE }) end
                return { goto_url = list_url(list) }
            end
        end
        return { goto_url = list_url(create_list(env, name, name)) }
    end)
end)

A.op("shop_list_away", function(args, env)
    local list = one(env, args.list)
    A.set_meta("note", list, { archived = args.away == true or A.NONE })
    return { goto_url = args.away == true and (S.PATH .. "?away=" .. U.int(list.id)) or list_url(list) }
end)

-- ---------------------------------------------------------------------------
-- Markup
-- ---------------------------------------------------------------------------

local TOO_OLD = "This list is read only here until mahresources is updated. "
    .. "To change it, open it as a note and press Edit Blocks."

-- button: { hint, value, main }
local function form(id, list, label, button)
    return '<form class="fh-capture__line" id="' .. id .. '" data-fh-form="shop_add" data-fh-queue autocomplete="off">'
        .. (list and ('<input type="hidden" name="list" value="' .. U.int(list.id) .. '">') or "")
        .. '<input class="fh-input" id="' .. id .. '-text" name="text" maxlength="1000" required aria-label="' .. esc(label)
        .. '" value="' .. esc(button.value or "") .. '" placeholder="' .. esc(button.hint) .. '" enterkeyhint="enter">'
        .. '<button type="submit" class="fh-btn' .. (button.main and " fh-btn--main" or "") .. '"'
        .. ' aria-label="Add to the shopping list">Add</button></form>'
end

-- One item. The whole row is the tick box; the dots hold what is seldom needed. `more`
-- is { others, dinners, unneeded, env }: the other lists it can go to, the dishes an item is
-- for, what no dinner needs any more, and whose allergies to look for. Without it, there are
-- no dots.
local function row(list, item, may_write, key, more)
    -- How many spoons of it a dish takes stands in the panel behind the dots.
    local shown = FH.amounts.for_shop(item.label)
    local whose = more and more.dinners and more.dinners[item] or {}
    local dishes, over = {}, more and more.unneeded and more.unneeded[U.int(list.id) .. "/" .. item.id]
    for _, dish in ipairs(whose) do dishes[#dishes + 1] = dish end
    local text = '<span class="fh-buy__box" aria-hidden="true"></span><span class="fh-buy__text"><span class="fh-buy__label">' .. esc(shown) .. "</span>"
        .. (#dishes > 0 and ('<span class="fh-sr-only">, ' .. (whose.tonight and "" or "for ") .. '</span><span class="fh-buy__for">' .. (whose.tonight and esc(whose.tonight) .. " for tonight · " or "") .. S.names(dishes) .. "</span>") or "")
        .. (over and ('<span class="fh-sr-only">, </span><span class="fh-buy__for">' .. esc(over[1]) .. "</span>") or "")
        .. (more and more.env and FH.week.allergy_html(more.env, { item.label }) or "") .. "</span>"
    local main
    if may_write then
        main = '<button type="button" class="fh-buy__tick" role="checkbox" aria-checked="' .. tostring(item.checked)
            .. '" data-fh-set="' .. esc(FH.json.encode({ op = "shop_set", list = list.id, item = item.id })) .. '">' .. text .. "</button>"
    else
        main = '<span class="fh-buy__tick"' .. (item.checked and ' data-ticked' or "") .. ">" .. text
            .. (item.checked and '<span class="fh-sr-only"> (in the basket)</span>' or "") .. "</span>"
    end
    local menu = ""
    if may_write and more then
        local moves = {}
        for i, other in ipairs(more.others) do
            moves[i] = U.action("Move to " .. S.title(other), { op = "shop_move", list = list.id, item = item.id, to = other.id }, { name = item.label })
        end
        menu = U.pop(key .. "-more", "Change", shown,
            '<form id="' .. key .. '-form" data-fh-form="shop_rename"><input type="hidden" name="list" value="' .. U.int(list.id) .. '">'
            .. '<input type="hidden" name="item" value="' .. esc(item.id) .. '">'
            .. U.field(key .. "-label", "Name", U.input(key .. "-label", "label", "text", item.label, 'maxlength="' .. S.LABEL_MAX .. '" required'))
            .. '<button type="submit" class="fh-btn">Save</button></form>'
            .. (over and U.action("Keep it all the same", over.keep, { name = item.label }) or "")
            .. U.action("Remove from the list", { op = "shop_remove", list = list.id, item = item.id }, { name = item.label })
            .. table.concat(moves),
            { quiet = true })
    end
    return '<li class="fh-buy" data-key="' .. key .. '">' .. main .. menu .. "</li>"
end

local function rows(list, items, may_write, prefix, more, aisles)
    local out, shelf = {}, nil
    -- The id of an item is free text from the block; its characters that cannot
    -- stand in an HTML id are spelled out.
    for _, item in ipairs(items) do
        local key = prefix .. item.id:gsub("[^%w%-]", function(c) return "_" .. c:byte() end)
        if aisles and item.shelf ~= shelf then
            shelf = item.shelf
            out[#out + 1] = (#out > 0 and "</ul>" or "") .. '<h3 class="fh-aisle" id="aisle-' .. U.int(shelf) .. '">' .. esc(FH.shelves.NAMES[shelf])
                .. '</h3><ul class="fh-buys" role="list" aria-labelledby="aisle-' .. U.int(shelf) .. '">'
        end
        out[#out + 1] = row(list, item, may_write, key, more)
    end
    if aisles then return table.concat(out) .. "</ul>" end
    return '<ul class="fh-buys" role="list">' .. table.concat(out) .. "</ul>"
end

local function count_of(items)
    return #items > 0 and (" (" .. #items .. ")") or ""
end

-- A long name is cut to the end of its line, so that the day is seen: it stands under each ingredient.
local function dish_html(dish)
    return #dish > 24 and '<span class="fh-buy__dish" title="' .. esc(dish) .. '">' .. esc(dish) .. "</span>" or esc(dish)
end

-- { [item] = { "Vegetable curry Thu" } }, as markup. Of two lines of milk one is for the dinner: that with an
-- amount like the one it waits for, or else the first. Of 400 ml and two tins each says its own dinners.
-- `tonight` beside the dishes says how much of it is for today, where the rest is for later.
local function for_dinners(env, open)
    local dishes, amounts, days, tonight, later, each = FH.week.for_dinner(env)
    local at, out = {}, {}
    for _, item in ipairs(open) do
        local key = key_of(item.label)
        local fits = FH.amounts.alike(FH.amounts.read(item.label), amounts[key])
        if dishes[key] and (not at[key] or fits and not at[key].fits) then at[key] = { item = item, fits = fits } end
    end
    for key, line in pairs(at) do
        local said, elsewhere = {}, false
        out[line.item] = said
        for _, dish in ipairs(dishes[key]) do
            local into, need = said, each[key] and each[key][dish]
            if need and not FH.amounts.alike(FH.amounts.read(line.item.label), need) then
                for _, item in ipairs(open) do
                    if into == said and item ~= line.item and key_of(item.label) == key and FH.amounts.alike(FH.amounts.read(item.label), need) then
                        out[item] = out[item] or {}
                        into, elsewhere = out[item], true
                    end
                end
            end
            -- "Fish fingers, for Fish fingers" says nothing but the day.
            into[#into + 1] = (norm(dish) ~= norm(line.item.label) and (dish_html(dish) .. " ") or "") .. esc(days[key][dish] or "")
        end
        if later[key] and #said > 1 then said[#said + 1] = "later" end
        said.tonight = not elsewhere and tonight[key] or nil
    end
    return out
end

function S.active(lists)
    local out = {}
    for _, list in ipairs(lists) do
        if not list.archived then out[#out + 1] = list end
    end
    return out
end

-- The section of the hub: the first things to buy and a line to add more.
function S.hub_section(env)
    if not FH.core.carrier_id(env.tax, "shopping_list") then return nil end
    -- A list that cannot be read must not take the rest of the hub with it.
    local ok, lists = pcall(S.all, env)
    if not ok then
        mah.log("error", "family-hub shopping list failed", { error = tostring(type(lists) == "table" and lists.user or lists) })
        return U.section("shopping", "Shopping list", U.notice("The shopping list could not be read. Reload the page.", true))
    end
    lists = S.active(lists)
    local list = S.standing(lists)
    local may_write = env.can_write and S.host_ok()
    local open = list and list.open or {}
    local parts = {}
    if #open == 0 then
        parts[#parts + 1] = '<p class="fh-muted">Nothing to buy' .. (may_write and ". Add what runs out, as you notice it.</p>" or ".</p>")
    else
        local first = {}
        for i = 1, math.min(#open, S.HUB_SHOWN) do first[i] = open[i] end
        parts[#parts + 1] = rows(list, first, may_write, "hub-buy-")
    end
    if may_write then
        parts[#parts + 1] = form("hub-shop", list, "Add to the shopping list", { hint = "Milk, eggs" })
    elseif env.can_write then
        parts[#parts + 1] = '<p class="fh-muted">' .. esc(TOO_OLD) .. "</p>"
    end
    local links = { U.link(list and list_url(list) or S.PATH, #open > S.HUB_SHOWN and ("Open all " .. #open) or "Open the list", "fh-btn") }
    for _, other in ipairs(lists) do
        if other ~= list and #other.open > 0 then
            links[#links + 1] = U.link(list_url(other), S.title(other) .. ": " .. #other.open, "fh-btn")
        end
    end
    parts[#parts + 1] = '<div class="fh-actions">' .. table.concat(links) .. "</div>"
    return U.section("shopping", (list and list.store ~= "" and S.title(list) or "Shopping list") .. count_of(open), table.concat(parts))
end

-- ---------------------------------------------------------------------------
-- The page
-- ---------------------------------------------------------------------------

-- The lists and the one the address asks for. Read once per render.
local function view(env)
    if env.shop then return env.shop end
    local lists = S.all(env)
    local v = { lists = S.active(lists) }
    v.standing = S.standing(lists)
    local want = U.positive_int(env.query.list)
    local away = U.positive_int(env.query.away)
    for _, list in ipairs(lists) do
        if list.id == want then v.list = list end
        if list.id == away and list.archived then v.away = list end
    end
    if want and not v.list then v.list = S.lists(env.tax, want)[1] end
    v.gone = want and not v.list
    v.list = v.list or v.standing
    v.may_write = env.can_write and S.host_ok()
    env.shop = v
    return v
end

-- Above the live part, so it is not redrawn under her thumbs: the keyboard stays
-- open while she types one thing after the other.
function S.head_html(env)
    local v = view(env)
    local out = {}
    if #v.lists > 1 then
        local links = {}
        table.sort(v.lists, function(a, b)
            if a == v.standing or b == v.standing then return a == v.standing and b ~= v.standing end
            return a.name:lower() < b.name:lower()
        end)
        for _, list in ipairs(v.lists) do
            links[#links + 1] = '<li><a class="fh-btn"' .. (list == v.list and ' aria-current="true"' or "") .. ' href="'
                .. esc(list_url(list)) .. '">' .. esc(S.title(list)) .. "</a></li>"
        end
        out[#out + 1] = '<nav class="fh-people-filter" aria-label="Shopping lists"><ul role="list">' .. table.concat(links) .. "</ul></nav>"
    end
    local several = #v.lists > 1 and v.list
    if v.may_write and not (v.list and v.list.archived) then
        out[#out + 1] = '<div class="fh-capture fh-shop__add">' .. form("shop-add", v.list,
            several and ("Add to " .. S.title(v.list)) or "What do you need?",
            { main = true, hint = several and ("Add to " .. S.title(v.list)) or "Milk, eggs, bread",
            -- Enter before the script had loaded sends the form to this page: keep what was typed.
            value = FH.util.trim(tostring(U.first_value(env.query.text) or "")) })
            -- What recipes need goes on the everyday list, as that of the dinners.
            .. (several and v.list ~= v.standing and "" or FH.from_recipes.link_html(env)) .. "</div>"
    end
    return table.concat(out)
end

local function suggestions(list)
    local out, seen = {}, {}
    for _, item in ipairs(list.open) do seen[key_of(item.label)] = true end
    -- What was bought again before what was bought once.
    local ranked, last = {}, {}
    for _, label in ipairs(list.often) do
        label = S.plain(label)
        local group = is_in(list.once, label) and last or ranked
        group[#group + 1] = not one_evening(label) and label or nil
    end
    for _, label in ipairs(last) do ranked[#ranked + 1] = label end
    for _, label in ipairs(ranked) do
        local key = key_of(label)
        if #out < S.OFTEN_SHOWN and not seen[key] and not same_label(list, label) then
            seen[key] = true
            out[#out + 1] = '<li><button type="button" class="fh-btn" data-fh-queue data-fh-do="'
                .. esc(FH.json.encode({ op = "shop_add", list = list.id, items = { label } })) .. '" aria-label="' .. esc("Add " .. label) .. '">'
                .. '<span aria-hidden="true">+&nbsp;</span>' .. esc(label) .. "</button></li>"
        end
    end
    return out
end

-- Making another list, and what can be done with this one.
local function options_html(v)
    local list, parts = v.list, {}
    if v.may_write then
        parts[#parts + 1] = '<form class="fh-shop__new" id="shop-new" data-fh-form="shop_list_new">'
            .. U.field("shop-new-name", "A separate list for a store", '<span class="fh-capture__line">'
                .. U.input("shop-new-name", "name", "text", "", 'maxlength="80" required placeholder="Drugstore"')
                .. '<button type="submit" class="fh-btn">Make list</button></span>') .. "</form>"
    end
    if list then
        if list.usual and v.may_write then
            parts[#parts + 1] = '<p class="fh-muted">' .. esc(S.title(list)) .. " stands in the usual order of a shop.</p>"
                .. '<div class="fh-actions">' .. U.action("Learn the order I tick in", { op = "shop_order", list = list.id, to = "" }) .. "</div>"
        end
        parts[#parts + 1] = '<div class="fh-actions">'
            .. U.link(FH.core.entity_url("note", U.int(list.id)), "Open " .. S.title(list) .. " as a note, to share or rename it", "fh-btn")
            .. (v.may_write and #v.lists > 1 and U.action("Put this list away", { op = "shop_list_away", list = list.id, away = true },
                { name = S.title(list) }) or "") .. "</div>"
    end
    if #parts == 0 then return "" end
    return U.section("shop-lists", "Lists", table.concat(parts), { fold = true, wide = true })
end

function S.body_html(env)
    local v = view(env)
    local list, may_write = v.list, v.may_write
    local out = {}
    if v.gone then out[#out + 1] = U.notice("That list is gone. This is the everyday one.", true) end
    out[#out + 1] = FH.from_recipes.html(env)
    if v.away then
        out[#out + 1] = U.notice("<p>" .. esc(S.title(v.away)) .. " is put away. Its things are kept.</p>"
            .. (may_write and U.action("Bring it back", { op = "shop_list_away", list = v.away.id }, { name = S.title(v.away) }) or ""))
    end
    if env.can_write and not S.host_ok() then out[#out + 1] = U.notice(esc(TOO_OLD), true) end
    if list and list.archived then
        out[#out + 1] = U.notice("<p>This list is put away.</p>"
            .. (may_write and U.action("Bring it back", { op = "shop_list_away", list = list.id }, { name = S.title(list) }) or ""))
    end

    -- The dinners put their things on the everyday list, so only that one speaks of them.
    local dinner, bare = "", ""
    if not list or list == v.standing then dinner, bare = FH.week.shop_html(env) end
    local open, ticked = list and list.open or {}, list and list.ticked or {}
    local more = { others = {}, dinners = for_dinners(env, open), unneeded = may_write and FH.week.unneeded(env) or nil, env = env }
    for _, other in ipairs(v.lists) do
        if list and other.id ~= list.id then more.others[#more.others + 1] = other end
    end
    local body
    if #open > 0 then
        local learned = #list.way > 0 and #open > 1
        body = (learned and ('<div class="fh-shop__order">' .. U.sub("In the order you go through the shop")
            .. (may_write and U.action("Usual order", { op = "shop_order", list = list.id, to = S.USUAL }) or "") .. "</div>") or "")
            .. rows(list, open, may_write, "buy-", more, list.aisles)
    elseif #ticked > 0 then
        body = "<p>Everything is in the basket." .. (may_write and " Clear the ticked things when you are done.</p>" or "</p>")
    else
        body = '<p class="fh-muted">' .. ((dinner .. bare):find("fh-need", 1, true) and "Nothing is on the list yet." or "Nothing to buy.") .. (may_write and " Type what you need above: several things at once, with commas.</p>" or "</p>")
    end
    local main = U.section("to-buy", "To buy" .. count_of(open), (dinner ~= "" and ('<div class="fh-shop__dinner">' .. dinner .. "</div>") or "")
        .. (may_write and more.unneeded and next(more.unneeded) and (not list or list == v.standing) and FH.week.leftovers_html(env) or "") .. body
        .. (bare ~= "" and ('<div class="fh-shop__bare">' .. bare .. "</div>") or ""))
    if #ticked > 0 then
        main = main .. U.section("in-basket", "In the basket" .. count_of(ticked), rows(list, ticked, may_write, "buy-", { others = more.others, env = env })
            .. (may_write and U.action("Clear ticked", { op = "shop_clear", list = list.id }, { class = "fh-btn fh-btn--main fh-shop__clear" }) or ""))
    end
    local side = ""
    local chips = list and may_write and suggestions(list) or {}
    if #chips > 0 then
        side = U.section("bought-before", "Bought before", '<ul class="fh-actions" role="list">' .. table.concat(chips) .. "</ul>")
    end
    side = side .. options_html(v)
    out[#out + 1] = '<div class="fh-cols fh-shop" data-fh-watch><div>' .. main .. "</div><div>" .. side .. "</div></div>"
    return table.concat(out)
end

FH.css.add([[
.fh-buys{list-style:none;margin:0 0 .5rem;padding:0}
.fh-buy{display:flex;align-items:stretch;border-top:1px solid var(--fh-line)}
.fh-buy:first-child{border-top:0}
.fh-buy__tick{flex:1 1 auto;min-width:0;min-height:3.25rem;display:flex;align-items:center;gap:.75rem;border:0;background:none;padding:.35rem .25rem;font:inherit;font-size:1.0625rem;line-height:1.3;color:var(--fh-ink);text-align:left}
button.fh-buy__tick{cursor:pointer;touch-action:manipulation;-webkit-tap-highlight-color:transparent}
button.fh-buy__tick:hover{background:var(--fh-soft)}
.fh-buy__box{flex:none;width:1.6rem;height:1.6rem;border:2px solid #57534e;border-radius:.4rem;background:var(--fh-surface);box-sizing:border-box;display:inline-flex;align-items:center;justify-content:center}
.fh-buy__text{flex:1;min-width:0;overflow-wrap:anywhere}
.fh-buy--waits .fh-buy__box{border-style:dashed}
.fh-buy--new{animation:fh-buy-new 6s ease-in}
@keyframes fh-buy-new{from{background:var(--fh-info-bg)}}
.fh-buy__tick:disabled{cursor:default}
.fh-buy__for{display:block;font-size:.8125rem;color:var(--fh-muted)}.fh-buy__dish{display:inline-block;max-width:calc(100% - 5.5rem);overflow:hidden;text-overflow:ellipsis;white-space:nowrap;vertical-align:bottom}
.fh-buy__tick:is([aria-checked=true],[data-ticked]) .fh-buy__label{text-decoration:line-through;color:var(--fh-muted)}
.fh-buy__tick:is([aria-checked=true],[data-ticked]) .fh-buy__box{background:var(--fh-ok-ink);border-color:var(--fh-ok-ink)}
.fh-buy__tick:is([aria-checked=true],[data-ticked]) .fh-buy__box::after{content:"";width:.4rem;height:.8rem;margin-top:-.15rem;border:solid #fff;border-width:0 .2rem .2rem 0;transform:rotate(45deg)}
.fh-buy .fh-pop{display:flex;align-items:center}
.fh-buy .fh-pop__body{top:100%}
.fh-hub button[aria-disabled=true]{opacity:.55}
.fh-shop{padding-bottom:4.5rem}
#in-basket>p{margin-bottom:.75rem}
.fh-shop__bare{margin-top:.5rem;border-top:1px solid var(--fh-line);padding-top:.5rem}
.fh-shop .fh-section__sub{margin:.25rem 0}
.fh-shop__order{display:flex;align-items:center;justify-content:space-between;gap:.25rem .75rem}
.fh-shop__order .fh-btn{flex:none}
.fh-aisle{font-size:.8125rem;font-weight:700;color:var(--fh-muted);margin:.75rem 0 0;break-after:avoid}
.fh-toast--brief{padding-block:0;font-size:.875rem}
.fh-toast--brief p{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fh-hub .fh-toast--brief .fh-btn{border-color:transparent}
.fh-shop__clear{width:100%}
.fh-shop__new{margin:0 0 .75rem}
.fh-shop__new .fh-btn{white-space:nowrap}
#shopping .fh-buy__tick{min-height:2.75rem}
@media (forced-colors:active){.fh-buy__tick:is([aria-checked=true],[data-ticked]) .fh-buy__box{background:CanvasText}.fh-buy__tick:is([aria-checked=true],[data-ticked]) .fh-buy__box::after{border-color:Canvas}}
@media print{.fh-buy .fh-pop,.fh-shop__add,.fh-shop__clear,.fh-shop__order .fh-btn,#shop-lists,#bought-before{display:none}}
]])

function S.register()
    mah.page("shopping", function(ctx)
        return U.page(ctx, { key = "shopping", before = S.head_html, body = S.body_html })
    end, {
        title = "Shopping", description = "What to buy, to tick off in the shop.",
        menu = false, parent = "index", hide_sidebar = true,
    })
end
