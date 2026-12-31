-- The family of tests/lua/family.lua in a library that ops can write to, with the transactions of the host: what a letter
-- is saved into, and taken out of again. It answers through FH.actions.run, as the host does.
local H = dofile("tests/lua/harness.lua")
local P = dofile("tests/lua/jsonparse.lua")
local mrql = dofile("tests/lua/mrql.lua")
local M = dofile("tests/lua/family.lua")

local lib, host, tax = M.lib, M.host, M.tax
local db, kv, A = host.mah.db, host.mah.kv, FH.actions
local RESOURCE = { default = 90 }
M.DEFAULT = RESOURCE.default
tax.default_resource_category = RESOURCE.default
tax.tags = { to_file = 7, tax = 8 }

-- The host keeps a value as JSON, so whoever asks for it has a copy.
kv.set = function(key, value) host.kv[key] = P.decode(FH.json.encode(value)) end
kv.get = function(key) return H.deep_copy(host.kv[key]) end

local function find(kind, id)
  for i, row in ipairs(lib.rows) do if row.entity_type == kind and row.id == id then return row, i end end
  return nil
end
M.find = find

-- The host names an entry by its id, over all kinds, only in these tests: so a mistake of one for the other shows.
lib.ids = { last = 1000 }
-- (An id that was rolled back is given again, as SQLite does.)
local function new_id() lib.ids.last = lib.ids.last + 1 return lib.ids.last end
local OWN = { group = "categoryId", note = "noteTypeId", resource = "resourceCategoryId" }
local GIVEN = { group = "category_id", note = "note_type_id", resource = "resource_category_id" }
local function set_of(list) local out = {} for _, id in ipairs(list or {}) do out[id] = true end return out end

-- A file as the browser uploads it (a reading here is made at 00:16:40, by the clock of the host), or as it lies in the library.
function M.file(name, more)
  more = more or {}
  local id = more.id or new_id()
  lib.rows[#lib.rows + 1] = { id = id, entity_type = "resource", name = name, originalName = more.original or name, createdAt = more.created or "1970-01-01T01:20:00.25+01:00", description = "", meta = more.meta or {}, ownerId = more.owner,
    contentType = more.type or name:find("%.pdf$") and "application/pdf" or "image/jpeg", resourceCategoryId = more.category or RESOURCE.default, tags = set_of(more.tags), linked = { notes = {}, groups = {} } }
  return id
end

for kind, own in pairs(OWN) do
  db["create_" .. kind] = function(o)
    if type(o.meta) ~= "string" and o.meta ~= nil then return nil, "meta is no text" end
    if (o.name or "") == "" then return nil, "a name is needed" end
    if lib.only and o.owner_id ~= lib.only then return nil, "outside of what this account may write" end
    local row = { id = new_id(), entity_type = kind, name = o.name, description = o.description or "", meta = P.decode(o.meta or "{}"), ownerId = o.owner_id ~= 0 and o.owner_id or nil, tags = {}, linked = { notes = {}, groups = {} }, blocks = {} }
    row[own] = o[GIVEN[kind]]
    lib.rows[#lib.rows + 1] = row
    lib.wrote = lib.wrote + 1
    return { id = row.id, name = row.name }
  end
  db["patch_" .. kind] = function(id, o)
    local row = find(kind, id)
    if not row then return nil, "record not found" end
    if type(o.meta) ~= "string" and o.meta ~= nil then return nil, "meta is no text" end
    lib.wrote = lib.wrote + 1
    row.name, row.description = o.name or row.name, o.description or row.description
    if o.meta then row.meta = P.decode(o.meta) end
    if o.owner_id then row.ownerId = o.owner_id ~= 0 and o.owner_id or nil end
    row[own] = o[GIVEN[kind]] or row[own]
    return { id = id }
  end
  db["delete_" .. kind] = function(id)
    local _, at = find(kind, id)
    if not at then return nil, "record not found" end
    if kind == "resource" and lib.open then return nil, "a file cannot be deleted in a transaction" end
    lib.wrote = lib.wrote + 1
    table.remove(lib.rows, at)
    for _, row in ipairs(lib.rows) do
      if kind == "group" and row.ownerId == id then row.ownerId = nil end
      if row.linked then
        if kind == "group" then row.linked.groups[id] = nil elseif kind == "note" then row.linked.notes[id] = nil end
      end
    end
    return true
  end
  -- As the host answers: an empty list is not there, and a note or a group does not say which files it has.
  db["get_" .. kind] = function(id)
    local row = find(kind, id)
    if not row then return nil end
    local function list(set) local out = {} for other in pairs(set or {}) do out[#out + 1] = { id = other } end return #out > 0 and out or nil end
    return { id = id, name = row.name, description = row.description, meta = FH.json.encode(row.meta), owner_id = row.ownerId, original_filename = row.originalName, content_type = row.contentType, tags = list(row.tags),
      notes = kind == "resource" and list(row.linked.notes) or nil, groups = kind == "resource" and list(row.linked.groups) or nil, blocks = kind == "note" and H.deep_copy(row.blocks) or nil }
  end
end
function db.add_tags(kind, id, tags) local row = find(kind, id) row.tags = row.tags or {} for _, t in ipairs(tags) do row.tags[t] = true end lib.wrote = lib.wrote + 1 return true end
function db.remove_tags(kind, id, tags) local row = find(kind, id) for _, t in ipairs(tags) do (row.tags or {})[t] = nil end lib.wrote = lib.wrote + 1 return true end
local function link(id, to, others, on)
  local row = find("resource", id)
  for _, other in ipairs(others) do row.linked[to][other] = on end
  lib.wrote = lib.wrote + 1
  return true
end
function db.add_groups(kind, id, groups) if kind == "resource" then return link(id, "groups", groups, true) end return true end
function db.remove_groups(kind, id, groups) if kind == "resource" then return link(id, "groups", groups, nil) end return true end
function db.add_resources_to_note(note, ids) for _, id in ipairs(ids) do link(id, "notes", { note }, true) end return true end
function db.remove_resources_from_note(note, ids) for _, id in ipairs(ids) do link(id, "notes", { note }, nil) end return true end

function db.query_notes(filter)
  local out, wanted, any = {}, {}, false
  for id in (filter.mrql or ""):gmatch("id = (%d+)") do wanted[tonumber(id)], any = true, true end
  for _, row in ipairs(lib.rows) do
    if row.entity_type == "note" and (not filter.note_type_id or row.noteTypeId == filter.note_type_id) and (not any or wanted[row.id]) then
      out[#out + 1] = { id = row.id, name = row.name, description = row.description, meta = FH.json.encode(row.meta), owner_id = row.ownerId, note_type_id = row.noteTypeId, blocks = H.deep_copy(row.blocks or {}) }
    end
  end
  return out
end
function db.create_note_block(note, o)
  local row = find("note", note)
  if not row then return nil, "record not found" end
  row.blocks = row.blocks or {}
  row.blocks[#row.blocks + 1] = { id = new_id(), type = o.type, content = H.deep_copy(o.content), state = H.deep_copy(o.state) }
  lib.wrote = lib.wrote + 1
  return { id = row.blocks[#row.blocks].id }
end
function db.update_note_block(id, o)
  for _, row in ipairs(lib.rows) do
    for _, block in ipairs(row.blocks or {}) do
      if block.id == id then
        block.content, block.state = H.deep_copy(o.content) or block.content, H.deep_copy(o.state) or block.state
        lib.wrote = lib.wrote + 1
        return { id = id }
      end
    end
  end
  return nil, "record not found"
end

-- The rows and what the plugin keeps go back together when a transaction is refused.
function db.mrql_query(q, options)
  lib.asked[#lib.asked + 1] = q
  if not (options and options.limit and options.limit <= 1000) then lib.large[#lib.large + 1] = tostring(options and options.limit) .. ": " .. q end
  return { items = H.deep_copy(mrql.run(q, lib.rows)) }
end
local both = setmetatable({}, { __index = function(_, name) return name == "kv" and host.kv or lib[name] end, __newindex = function(_, name, v) if name == "kv" then host.kv = v else lib[name] = v end end })
H.transactions(db, both, { "rows", "kv", "ids" })
local transaction = db.transaction
function db.transaction(fn)
  local was = lib.open
  lib.open = true
  local ok, err = transaction(fn)
  lib.open = was
  return ok, err
end

M.MIRAS = { userId = 11, username = "mira", role = "editor" }
local reset = M.reset
function M.reset(today)
  reset(today)
  for _, row in ipairs(lib.rows) do row.tags, row.linked = {}, { notes = {}, groups = {} } end
  for key in pairs(host.kv) do if key ~= FH.KV_TAXONOMY then host.kv[key] = nil end end
  lib.wrote, lib.only, lib.ids = 0, nil, { last = 1000 }
end

-- What the browser posts, and the answer to it. The status comes second.
function M.post(op, principal)
  local out = { status = 200 }
  A.run({ body = FH.json.encode(op), principal = principal or M.MIRAS, status = function(s) out.status = s end, json = function(b) out.body = P.decode(FH.json.encode(b)) end })
  return out.body, out.status
end

-- All of the library as one text, without the ids and the order of what was written: two of them are equal when nobody
-- could tell the entries apart. `but` leaves out some fields of the meta.
function M.dump(but)
  local out, names = {}, {}
  for _, row in ipairs(lib.rows) do names[row.id] = row.name end
  local function said(v)
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k, x in pairs(v) do if not (but and but[k]) then keys[#keys + 1] = tostring(k) .. "=" .. said(x) end end
    table.sort(keys)
    return "{" .. table.concat(keys, ";") .. "}"
  end
  for _, row in ipairs(lib.rows) do
    local linked = {}
    for _, to in ipairs({ "notes", "groups" }) do for id in pairs(row.linked and row.linked[to] or {}) do linked[#linked + 1] = to .. ":" .. tostring(names[id]) end end
    table.sort(linked)
    local blocks = {}
    for i, block in ipairs(row.blocks or {}) do
      for k, item in ipairs(block.content.items or {}) do blocks[#blocks + 1] = i .. "." .. k .. " " .. item.label end
    end
    out[#out + 1] = table.concat({ row.entity_type, tostring(row[OWN[row.entity_type]]), row.name, row.description or "", said(row.meta), tostring(names[row.ownerId or 0]), said(row.tags or {}), table.concat(linked, ","), table.concat(blocks, ",") }, " | ")
  end
  table.sort(out)
  return table.concat(out, "\n")
end

return M
