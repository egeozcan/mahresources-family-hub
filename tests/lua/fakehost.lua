-- An in-memory stand-in for the mah host API, enough to run FH.setup end to end
-- without a mahresources binary: taxonomy CRUD, tags, relation types, saved
-- queries, kv, transactions with rollback, and a stable fake sha256.
local P = dofile("tests/lua/jsonparse.lua")

local function deep_copy(v)
  if type(v) ~= "table" then return v end
  local out = {}
  for k, x in pairs(v) do out[k] = deep_copy(x) end
  return out
end

local M = {}

-- opts: without_saved_queries (an old host), without_blocks (one that cannot write
-- note blocks), fail_patch_for (carrier name),
-- mrql (function answering mah.db.mrql_query)
function M.new(opts)
  opts = opts or {}
  local state = {
    next_id = 1,
    stores = { category = {}, note_type = {}, resource_category = {}, tag = {}, relation_type = {}, saved = {}, note = {} },
    kv = {},
    calls = {},
  }
  local function new_id()
    local id = state.next_id
    state.next_id = id + 1
    return id
  end

  local function list(store, filter)
    local rows = {}
    for _, row in pairs(state.stores[store]) do
      if filter.name == nil or row.name:find(filter.name, 1, true) then rows[#rows + 1] = deep_copy(row) end
    end
    table.sort(rows, function(a, b) return a.id < b.id end)
    local out = {}
    local offset, limit = filter.offset or 0, filter.limit or 20
    for i = offset + 1, math.min(#rows, offset + limit) do out[#out + 1] = rows[i] end
    return out
  end

  local mah = { db = {}, kv = {}, util = {}, json = {} }

  function mah.util.sha256(s) return "sha:" .. #s .. ":" .. s end
  function mah.util.now() return 1000 end
  function mah.util.now_iso() return "2026-12-20T10:00:00Z" end
  function mah.util.today() return "2026-12-20" end
  function mah.html_escape(s) return s end
  function mah.log() end
  function mah.get_setting(name) return state.settings and state.settings[name] end
  function mah.json.decode(text) return P.decode(text) end
  function mah.json.encode(v) return FH.json.encode(v) end

  function mah.kv.get(key) return deep_copy(state.kv[key]) end
  function mah.kv.set(key, value) state.kv[key] = deep_copy(value) end
  function mah.kv.delete(key) state.kv[key] = nil end
  function mah.kv.list(prefix)
    local out = {}
    for key in pairs(state.kv) do if key:sub(1, #(prefix or "")) == (prefix or "") then out[#out + 1] = key end end
    table.sort(out)
    return out
  end

  function mah.db.transaction(fn)
    local snapshot = { stores = deep_copy(state.stores), kv = deep_copy(state.kv) }
    local ok, err = pcall(fn)
    if not ok then
      state.stores, state.kv = snapshot.stores, snapshot.kv
      return nil, tostring(err)
    end
    return true
  end

  -- opts.mrql(query, options) overrides the answer, to model a host whose items
  -- do or do not carry the additive category keys.
  function mah.db.mrql_query(query, options)
    if opts.mrql then return opts.mrql(query, options) end
    return { entity_type = "group", mode = "items", items = {} }
  end

  local function carrier_api(singular, plural, store)
    mah.db["list_" .. plural] = function(filter) return list(store, filter or {}) end
    mah.db["get_" .. singular] = function(id) return deep_copy(state.stores[store][id]) end
    mah.db["create_" .. singular] = function(o)
      local id = new_id()
      local row = deep_copy(o)
      row.id = id
      if store == "note_type" then row.apply_templates_to_shares = false end
      state.stores[store][id] = row
      return { id = id, name = row.name }
    end
    mah.db["patch_" .. singular] = function(id, o)
      local row = state.stores[store][id]
      if not row then return nil, "not found" end
      if opts.fail_patch_for and row.name == opts.fail_patch_for then return nil, "boom" end
      for k, v in pairs(o) do
        -- a section config round-trips through JSONB: keys come back sorted
        if k == "section_config" and v ~= "" then v = mah.json.encode(mah.json.decode(v)) end
        row[k] = v
      end
      return { id = id }
    end
  end
  carrier_api("category", "categories", "category")
  carrier_api("note_type", "note_types", "note_type")
  carrier_api("resource_category", "resource_categories", "resource_category")
  carrier_api("tag", "tags", "tag")

  -- A built-in resource category the host ships.
  local default_id = new_id()
  state.stores.resource_category[default_id] = { id = default_id, name = "Default", description = "" }

  mah.db.list_relation_types = function(filter) return list("relation_type", filter or {}) end
  mah.db.get_relation_type = function(id) return deep_copy(state.stores.relation_type[id]) end
  mah.db.create_relation_type = function(o)
    local id = new_id()
    local row = { id = id, name = o.name, from_category_id = o.from_category, to_category_id = o.to_category }
    state.stores.relation_type[id] = row
    if o.reverse_name == o.name then
      row.back_relation_id = id
    else
      local back_id = new_id()
      state.stores.relation_type[back_id] = {
        id = back_id, name = o.reverse_name, from_category_id = o.to_category, to_category_id = o.from_category,
        back_relation_id = id,
      }
      row.back_relation_id = back_id
    end
    return deep_copy(row)
  end

  if not opts.without_saved_queries then
    mah.db.list_saved_mrql_queries = function(filter)
      filter = filter or {}
      local rows = {}
      for _, row in pairs(state.stores.saved) do
        if filter.name == nil or row.name == filter.name then rows[#rows + 1] = deep_copy(row) end
      end
      return rows
    end
    mah.db.get_saved_mrql_query = function(id) return deep_copy(state.stores.saved[id]) end
    mah.db.create_saved_mrql_query = function(o)
      local id = new_id()
      state.stores.saved[id] = { id = id, name = o.name, query = o.query, description = o.description }
      return deep_copy(state.stores.saved[id])
    end
    mah.db.update_saved_mrql_query = function(id, o)
      local row = state.stores.saved[id]
      for k, v in pairs(o) do row[k] = v end
      return deep_copy(row)
    end
    mah.db.delete_saved_mrql_query = function(id) state.stores.saved[id] = nil return true end
  end

  -- Notes with their blocks. updated_at counts writes, so "last changed" is exact.
  local clock = 0
  local function touch(row)
    clock = clock + 1
    row.updated_at = clock
  end
  function mah.json.array(t) return t end
  function mah.db.query_notes(filter)
    local rows = {}
    local id = filter.mrql and tonumber((filter.mrql:match("^id = (%d+)$")))
    -- "id = 3 OR id = 4", without a type.
    local wanted = {}
    for one in (filter.note_type_id and "" or filter.mrql or ""):gmatch("id = (%d+)") do wanted[tonumber(one)] = true end
    for _, row in pairs(state.stores.note) do
      if wanted[row.id] or row.note_type_id == filter.note_type_id and (not id or row.id == id) then rows[#rows + 1] = deep_copy(row) end
    end
    table.sort(rows, function(a, b) return a.updated_at > b.updated_at end)
    return rows
  end
  function mah.db.create_note(o)
    local row = deep_copy(o)
    row.id, row.blocks = new_id(), {}
    touch(row)
    state.stores.note[row.id] = row
    return deep_copy(row)
  end
  function mah.db.patch_note(id, o)
    local row = state.stores.note[id]
    if not row then return nil, "not found" end
    for k, v in pairs(o) do row[k] = v end
    touch(row)
    return deep_copy(row)
  end
  function mah.db.delete_note(id)
    state.stores.note[id] = nil
    return true
  end
  if not opts.without_blocks then
    function mah.db.create_note_block(note_id, o)
      local row = state.stores.note[note_id]
      if not row then return nil, "not found" end
      local block = { id = new_id(), type = o.type, content = deep_copy(o.content), state = deep_copy(o.state) }
      row.blocks[#row.blocks + 1] = block
      return deep_copy(block)
    end
    function mah.db.update_note_block(id, o)
      if state.fail_blocks then return nil, "disk full" end
      for _, row in pairs(state.stores.note) do
        for _, block in ipairs(row.blocks) do
          if block.id == id then
            block.content, block.state = deep_copy(o.content) or block.content, deep_copy(o.state) or block.state
            return deep_copy(block)
          end
        end
      end
      return nil, "not found"
    end
  end

  state.mah = mah
  state.default_resource_category_id = default_id
  return state
end

M.deep_copy = deep_copy
return M
