-- Save for what an AI has read, second part: what the box cannot save. A paper is the file itself, with its category, its
-- fields and its owner; a contact is an institution or a person, and a contract has its paper beside it.
--
--   op file_paper { id, kind, fields, name, fresh }   files a file of the library as a receipt, an ID, a record or a manual
--   op file_back                                      its undo
--
-- `fresh` says that the file was uploaded for this: it gets a name that says what it is, and goes again with the undo. One
-- of the library keeps the name she gave it, and goes back to where it was.

local S, R = FH.read.saving, FH.read
local A, M, U, H = FH.actions, FH.memories, FH.ui, FH.hub
local P, NEW, DO, BACK = R.parts, S.NEW, S.DO, S.BACK
local contains, copy = FH.util.contains, FH.util.copy
local quoted, url_of, below, has, join, ids_of = S.quoted, S.url_of, S.below, S.has, S.join, S.ids_of

-- ---------------------------------------------------------------------------
-- Papers: the file itself is the entry
-- ---------------------------------------------------------------------------

-- What a file is by now, and what of it changes: { carrier, name, owner_id, description, set, tags = { ids to have } }. The
-- "to-file" tag goes. With `to.anew` it is written over another paper, of which nothing stays. Returns its undo.
local function file_as(file, to, env)
    local row = A.entry("resource", file.id, nil, env.tax)
    local category = FH.core.carrier_id(env.tax, to.carrier)
    if not category then A.fail("Setup has to run again before this works. Ask an administrator.") end
    local undo = { op = "file_back", id = row.id, fresh = file.fresh or nil }
    if row.resourceCategoryId ~= category then
        undo.category, undo.category_now = row.resourceCategoryId or env.tax.default_resource_category, category
        A.write("resource", row, { resource_category_id = category })
    end
    undo.back = A.set_meta("resource", row, to.set or {})
    if to.name and to.name ~= row.name then
        undo.back.name, undo.back.name_now = row.name, to.name
        A.write("resource", row, { name = to.name })
    end
    local was = row.description or ""
    local text = to.anew and FH.util.trim((was:gsub("Next due: [^\n]*", ""))) or was
    if to.description and not text:find(to.description, 1, true) then text = below(text, to.description) end
    if text ~= was then
        undo.back.description, undo.back.description_now = was, text
        A.write("resource", row, { description = text })
    end
    if to.owner_id and to.owner_id ~= row.ownerId then
        -- An event that has it keeps it, as one of its files.
        local held = row.ownerId and pcall(A.entry, "group", row.ownerId, "event", env.tax)
        if held then
            A.must(mah.db.add_groups("resource", row.id, { row.ownerId }))
            undo.held = row.ownerId
        end
        undo.back.owner_id, undo.back.owner_now = row.ownerId or 0, to.owner_id
        A.write("resource", row, { owner_id = to.owner_id })
    end
    local tags, there = env.tax.tags or {}, {}
    for _, tag in ipairs(A.must(mah.db.get_resource(row.id)).tags or {}) do there[tag.id] = true end
    if tags.to_file and there[tags.to_file] then
        A.must(mah.db.remove_tags("resource", row.id, { tags.to_file }))
        undo.back.tags = { tags.to_file }
    end
    if to.anew and not to.tax and tags.tax and there[tags.tax] then
        A.must(mah.db.remove_tags("resource", row.id, { tags.tax }))
        undo.back.tags = { tags.tax, unpack(undo.back.tags or {}) }
    end
    if to.tax and tags.tax and not there[tags.tax] then
        A.must(mah.db.add_tags("resource", row.id, { tags.tax }))
        undo.untag = { tags.tax }
    end
    return undo
end

-- Puts a file back to what it was before it was filed, or takes it out of the library when it was uploaded for this and
-- nobody has done more with it.
A.op("file_back", function(args, env)
    local row, back = A.entry("resource", args.id, nil, env.tax), type(args.back) == "table" and copy(args.back) or {}
    if not A.unchanged(row, back) or args.category_now and args.category_now ~= row.resourceCategoryId then A.fail("That was changed again in the meantime, so it was not undone.") end
    if type(args.untag) == "table" then A.must(mah.db.remove_tags("resource", row.id, args.untag)) end
    local drop = args.fresh and M.only_here(env, { row.id }, nil, nil, true) or {}
    if #drop > 0 then return { message = "Undone.", drop = drop } end
    if U.positive_int(args.category) then A.write("resource", row, { resource_category_id = args.category }) end
    -- (The entry it belonged to may have been taken back before.)
    if U.positive_int(back.owner_id) and not pcall(A.entry, "group", back.owner_id, nil, env.tax) then back.owner_id = 0 end
    back.kind, back.id = "resource", row.id
    A.OPS.restore(back, env)
    if U.positive_int(args.held) then A.must(mah.db.remove_groups("resource", row.id, { args.held })) end
    return { message = "Undone." }
end)

local function all_of(carrier, env)
    return A.look_up(carrier, " ORDER BY id ASC", 100, env, function() return true end)
end

-- The home of the family: the one they moved into last, and a holiday home only where there is no other.
local function home(env)
    local best, points = nil, nil
    for _, row in ipairs(all_of("residence", env)) do
        local at = (row.meta.kind == "holiday_home" and "0" or "1") .. (P.day_of(row.meta.moved_in) or "")
        if not best or at > points then best, points = row, at end
    end
    return best
end

-- Whose a receipt is: the home, unless she says a car or a contract; and what there is to say about it.
local function belongs(v, env)
    local rows, words = v.belongs_to == "vehicle" and all_of("vehicle", env) or v.belongs_to == "contract" and all_of("contract", env) or {}, v.title .. " " .. (v.store or "")
    local found = nil
    for _, row in ipairs(rows) do
        local name = row.name .. " " .. tostring(row.meta.provider or row.meta.make_model or "")
        if v.store and P.low(row.meta.provider) == P.low(v.store) then return row end
        if R.shares(words, name, env.people) then found = found or row end
    end
    if found or v.belongs_to == "vehicle" and #rows == 1 then return found or rows[1] end
    local at = home(env)
    if #(v.belongs_to or "") == 0 or v.belongs_to == "home" then return at end
    local what = v.belongs_to == "vehicle" and "vehicle" or "contract"
    return at, (#rows == 0 and "There is no " .. what .. " in the hub yet" or "The hub does not know which " .. what .. " it is for") .. (at and ", so it is filed under " .. at.name or "") .. ". Open it to choose another owner."
end

-- What the fields of an entry are for a carrier, and in words what the carrier has no field for.
local function split(v, carrier)
    local takes, set, words = {}, {}, {}
    for _, f in ipairs(FH.carrier[carrier].fields) do takes[f.key] = true end
    for _, f in ipairs(R.KIND[v.kind].fields) do
        local value = v[f.name]
        if value ~= nil and type(value) ~= "table" and not (f.hub or f.name == "title" or f.name == "details" or f.name == "belongs_to" or f.name == "for_tax") then
            if f.of and takes[f.of] then set[f.of] = value else words[f.name] = value end
        end
    end
    return set, words
end

local function no_file()
    error({ user = "It has no photo or PDF to file. Choose the file again, or leave this one out.", field = "file" }, 0)
end

-- Files the first of them with the fields and the others as its further pages. `name` nil leaves the names alone.
local function file_all(files, to, env, first_page, over)
    local ops = {}
    for i, file in ipairs(files) do
        local page = i - 1 + (first_page or 1)
        local row, one = A.entry("resource", file.id, nil, env.tax), copy(to)
        -- A name that she gave a file of the library stays.
        local hers = not over and not file.fresh and row.name ~= (A.must(mah.db.get_resource(file.id)).original_filename or row.name)
        one.name = not hers and (page > 1 and M.cut(to.name, A.TITLE_MAX - 12) .. ", page " .. U.int(page) or to.name) or nil
        one.anew = over
        if page > 1 then one.set, one.tax, one.description, one.anew = {}, nil, nil, nil end
        table.insert(ops, 1, file_as(file, one, env))
    end
    return #ops == 1 and ops[1] or { op = "undo_all", ops = ops }
end

local FILED = { receipt = "Receipt", id_document = "ID", medical_record = "Medical record", manual = "Manual" }
local function paper(v, does, files, env)
    if #files == 0 then no_file() end
    local carrier = R.KIND[v.kind].carrier
    local set, words = split(v, carrier)
    local owner, says
    if v.kind == "receipt" then owner, says = belongs(v, env)
    elseif v.kind == "manual" then owner = home(env)
    else owner = type(v.about) == "table" and H.person_in(env, v.about[1]) or nil end
    -- What is only added to one that is filed leaves it where she has put it.
    local at = does.over == "" and A.entry("resource", files[1].id, nil, env.tax).ownerId or nil
    if at then owner, says = A.must(mah.db.get_group(at)), nil end
    -- Of what stood there and is written over nothing stays, as the warranty of another receipt.
    local over = (does.over or "") ~= "" and FH.carrier[does.over] or nil
    for _, f in ipairs(over and over.fields or {}) do if set[f.key] == nil then set[f.key] = A.NONE end end
    local out = { undo = file_all(files, { carrier = carrier, name = M.cut(v.title, A.TITLE_MAX), set = set, owner_id = owner and owner.id or A.nobody(), tax = v.for_tax, description = words.next_due_for and "Next due: " .. words.next_due_for or nil }, env, nil, over ~= nil),
        url = url_of("resource", files[1].id), notes = says and { says } or nil }
    local name = A.entry("resource", files[1].id, nil, env.tax).name
    out.message = FILED[v.kind] .. " filed: " .. quoted(name) .. (owner and ", under " .. (owner.short or owner.name) or "") .. (#files > 1 and ", " .. U.int(#files) .. " pages" or "") .. "."
    -- The passport it takes the place of is not asked for any more.
    if does.replaces then
        local old = A.entry("resource", does.replaces.id, does.replaces.carrier, env.tax)
        join(out, { undo = A.set_meta("resource", old, { expires_on = A.NONE }), message = "The hub does not ask for the old one any more." })
    end
    return out
end
NEW.receipt, NEW.id_document, NEW.medical_record, NEW.manual = paper, paper, paper, paper

A.op("file_paper", function(args, env)
    local k, v = R.PAPERS[args.kind] and args.kind ~= "contract" and R.KIND[args.kind], { kind = args.kind }
    if not k then A.fail("That cannot be filed here.") end
    for _, f in ipairs(k.fields) do
        local given = type(args.fields) == "table" and args.fields[f.name]
        if given ~= nil and given ~= "" then
            v[f.name] = R.value(f, given, env.people)
            if v[f.name] == nil and given ~= false and given ~= "false" then error({ user = f.label .. ": that could not be read.", field = f.name }, 0) end
        end
    end
    if (v.kind == "id_document" or v.kind == "medical_record") and type(v.about) ~= "table" then error({ user = "Whose is it?", field = "about" }, 0) end
    local name = A.text(args.name)
    v.title = name ~= "" and name or P.paper_title(v, env)
    return paper(v, {}, { { id = A.entry("resource", args.id, nil, env.tax).id, fresh = args.fresh == true } }, env)
end)

-- ---------------------------------------------------------------------------
-- Contacts and contracts
-- ---------------------------------------------------------------------------

-- (The undos in BACK are no ops: only a reading runs them, and nobody who sends a request. They delete people and contracts.)

-- Whether something hangs on a group beside the files given: a job of the new person, a second paper of the contract, a tie
-- to somebody.
local function hangs_on(id, but)
    for _, query in ipairs({ "type = note AND (owner = %s OR groups = %s)", "type = group AND parent = %s", "type = resource AND (owner = %s OR groups = %s)" }) do
        local found = A.must(mah.db.mrql_query((query:gsub("%%s", U.int(id))) .. " ORDER BY id ASC", { limit = 100, scope = "global" }))
        for _, row in ipairs(found.items or {}) do if not (query:find("resource", 1, true) and contains(but, row.id)) then return true end end
    end
    return FH.kin.can_read() and #A.must(mah.db.list_group_relations({ group_id = id, limit = 1 })) > 0
end

-- Takes back a contact or a contract that was made from a card or a letter, with the files that came with it.
function BACK.read_unmake(args, env)
    local row = A.entry("group", args.id, args.carrier, env.tax)
    local fresh, files = A.resource_ids(args.fresh), A.resource_ids(args.files)
    -- (Its second page came later and goes with this Undo, when all of it is written: until then it is there.)
    for _, id in ipairs(env.dropping or {}) do files[#files + 1] = id end
    if hangs_on(row.id, files) then A.fail("Something else belongs to it by now, so it stays.") end
    local drop = M.only_here(env, fresh, nil, { [row.id] = true })
    A.erase("group", row.id)
    return { message = "Removed again.", drop = drop }
end

-- "Notice period: 3 months. It goes on for 12 months each time."
local function terms(v)
    local out, unit = {}, v.notice_unit or "months"
    if v.notice then out[1] = "Notice period: " .. U.int(v.notice) .. " " .. (v.notice == 1 and unit:gsub("s$", "") or unit) .. "." end
    if v.renews_for then out[#out + 1] = "It goes on for " .. U.int(v.renews_for) .. (v.renews_for == 1 and " month" or " months") .. " each time." end
    return table.concat(out, " ")
end

-- What a card says and no field holds, a line for each. `name` is what the contact is called: nothing is said twice.
local WORDS = { { "trade" }, { "company" }, { "person", "Contact: " }, { "address" }, { "website" }, { "opening_hours", "Open: " }, { "customer_number", "Customer number: " } }
local function card_lines(words, name)
    local out = {}
    for _, one in ipairs(WORDS) do
        local value = words[one[1]]
        if value and not P.low(name):find(P.low(value), 1, true) then out[#out + 1] = (one[2] or "") .. tostring(value) end
    end
    return table.concat(out, "\n")
end

local LABEL = { institution = "Contact", person = "Person", contract = "Contract" }

-- The signed paper lies with its contract.
local function contract_papers(v, row_id, files, env, first_page)
    return file_all(files, { carrier = "contract_document", name = M.cut("Contract " .. v.title, A.TITLE_MAX), set = { provider = v.provider }, owner_id = row_id }, env, first_page)
end

local function make(v, _, files, env)
    local carrier = v.kind == "contact" and v.save_as or v.kind
    local set, words = split(v, carrier)
    if carrier == "person" then set.role = "other" end
    if carrier == "contract" then set.status = "active" end
    local name = M.cut(carrier == "person" and not v.hers.title and v.person or v.title, A.TITLE_MAX)
    local row = A.create_group(env.tax, carrier, { name = name, description = below(carrier == "contract" and terms(v) or card_lines(words, name), v.details or ""), meta = set })
    local ids, fresh = ids_of(files)
    local out = { message = LABEL[carrier] .. " saved: " .. quoted(name) .. ".", url = url_of("group", row.id) }
    local filed = nil
    if #files > 0 and carrier == "contract" then filed = contract_papers(v, row.id, files, env)
    elseif #files > 0 then M.hold_again(env, "group", row.id, ids) end
    -- (The papers first: what is put back into the library does not belong to a contract that is gone.)
    out.undo = { op = "read_unmake", carrier = carrier, id = row.id, fresh = not filed and #fresh > 0 and fresh or nil, files = #ids > 0 and ids or nil }
    if filed then out.undo = { op = "undo_all", ops = { filed, out.undo } } end
    if #files > 0 then out.message = out.message .. (#files == 1 and (files[1].image and " Its photo is kept with it." or " The PDF is kept with it.") or " The files are kept with it.") end
    if carrier == "person" and set.phone then out.message = out.message .. " The number is on their page." end
    return out
end
NEW.contact, NEW.contract = make, make

-- Writes into what is empty there. A field that says something else was asked about: `take` is what she said.
function DO.fill(v, does, files, env)
    local kind = FH.carrier[does.carrier].kind
    if does.carrier == "recipe" then return DO.fill_recipe(v, does, files, env) end
    local row = A.entry(kind, does.id, does.carrier, env.tax)
    local set, said, notes = {}, {}, {}
    for _, f in ipairs(R.KIND[v.kind].fields) do
        if f.of and does.fields[f.of] ~= nil then
            set[f.of] = does.fields[f.of]
            said[#said + 1] = f.label:gsub("^%u%l", string.lower)
        end
    end
    for _, d in ipairs(does.differs or {}) do if not d.take then notes[#notes + 1] = d.text .. " It stays as it is." end end
    local out = { undo = has(set) and A.set_meta(kind, row, set) or nil, url = url_of(kind, row.id), notes = #notes > 0 and notes or nil }
    local _, words = split(v, does.carrier)
    local was, more = row.description or "", {}
    for _, text in ipairs({ kind == "group" and (v.kind == "contract" and terms(v) or card_lines(words, row.name)) or "", does.fields.details or "" }) do
        if text ~= "" and not was:find(text, 1, true) then more[#more + 1] = text end
    end
    if #more > 0 then
        local now = below(was, unpack(more))
        A.write(kind, row, { description = now })
        join(out, { undo = { op = "restore", kind = kind, id = row.id, description = was, description_now = now } })
        said[#said + 1] = "the details"
    end
    if #files > 0 and v.kind == "contract" then
        local there = 0
        for _, file in ipairs(M.held("group", row.id)) do if A.is_a(file, "contract_document", env.tax) then there = there + 1 end end
        v.title = row.name
        join(out, { undo = contract_papers(v, row.id, files, env, there > 0 and there + 1 or 1) })
        said[#said + 1] = "the paper"
    elseif #files > 0 and kind == "group" then
        local ids, fresh = ids_of(files)
        for _, file in ipairs(M.held("group", row.id)) do for i = #ids, 1, -1 do if ids[i] == file.id then table.remove(ids, i) end end end
        if #ids > 0 then
            M.hold_again(env, "group", row.id, ids)
            join(out, { undo = { op = "files_back", id = row.id, ids = ids, fresh = fresh } })
            said[#said + 1] = "the photo"
        end
    elseif #files > 0 then
        -- Scanned once more: a further page of the one that is there, unless it is that very file.
        local pages = {}
        for _, file in ipairs(files) do if file.id ~= row.id then pages[#pages + 1] = file end end
        if #pages > 0 then join(out, { undo = file_all(pages, { carrier = does.carrier, name = row.name, owner_id = row.ownerId }, env, 2) }) end
        said[#said + 1] = #pages > 0 and "the photo" or nil
    end
    out.message = #said > 0 and "Added to " .. quoted(row.name) .. ": " .. FH.shopping.names(said) .. "." or quoted(row.name) .. " has all of that already."
    return out
end

-- They go from a contact again that was there before.
function BACK.files_back(args, env)
    local id = A.entry("group", args.id, nil, env.tax).id
    local drop = M.only_here(env, A.resource_ids(args.fresh), nil, { [id] = true })
    for _, file in ipairs(A.resource_ids(args.ids)) do
        if not contains(drop, file) and pcall(A.entry, "resource", file, nil, env.tax) then M.let_go("group", id, file, env) end
    end
    return { message = "Undone.", drop = drop }
end

-- A recipe that was only a name, a photo or a link gets what the page says. What stands under "How to make it" stays there.
function DO.fill_recipe(v, does, files, env)
    local note = A.must(mah.db.query_notes({ mrql = "id = " .. U.int(does.id), limit = 1, include_blocks = true }))[1] or A.fail("That recipe is gone. Reload the page.")
    note.meta = FH.shopping.meta_of(note)
    local parts, args = FH.week.recipe_parts(note), S.recipe_args(v, files, env)
    args.op, args.id, args.name, args.week = nil, note.id, nil, nil
    for _, key in ipairs({ "servings", "prep_minutes", "cook_minutes" }) do if (parts[key] or "") ~= "" then args[key] = nil end end
    if (parts.link or "") ~= "" then args.link = nil end
    if does.fields.course == nil then args.meal = nil end
    if (args.how or "") == "" then args.how = nil elseif (parts.how or "") ~= "" then args.how = parts.how .. "\n\n" .. args.how end
    if (args.ingredients or "") == "" then args.ingredients = nil end
    local out = A.OPS.recipe_change(args, env)
    local ids, fresh = ids_of(files, false)
    if #ids > 0 and out.undo then
        M.hold_again(env, "note", note.id, ids)
        out.undo.photos, out.undo.fresh = out.undo.photos or {}, out.undo.fresh or {}
        for _, id in ipairs(ids) do table.insert(out.undo.photos, id) end
        for _, id in ipairs(fresh) do table.insert(out.undo.fresh, id) end
        out.message = out.message .. " The PDF is kept with it."
    end
    return out
end

S.no_file = no_file
