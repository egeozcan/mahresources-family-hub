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
local BASE64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

-- opts: without_saved_queries (an old host), without_blocks (one that cannot write
-- note blocks), fail_patch_for (carrier name),
-- mrql (function answering mah.db.mrql_query)
-- state.agent.run(task, given, answer) runs a task of mah.agent as the host does; state.pages is what mah.http finds.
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
  function mah.util.now() return state.clock or 1000 end
  function mah.util.now_iso() return "2026-12-20T10:00:00Z" end
  function mah.util.today() return "2026-12-20" end
  mah.util.base64 = {
    encode = function(s)
      local out = {}
      for i = 1, #s, 3 do
        local a, b, c = s:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        for k = 3, 0, -1 do
          local at = math.floor(n / 64 ^ k) % 64 + 1
          out[#out + 1] = (k == 1 and not b or k == 0 and not c) and "=" or BASE64:sub(at, at)
        end
      end
      return table.concat(out)
    end,
    decode = function(s)
      if #s % 4 ~= 0 or s:find("[^%w%+/=]") then return nil, "illegal base64 data" end
      local out = {}
      for i = 1, #s, 4 do
        local n = 0
        for k = 0, 3 do n = n * 64 + (BASE64:find(s:sub(i + k, i + k), 1, true) or 1) - 1 end
        out[#out + 1] = string.char(math.floor(n / 65536), math.floor(n / 256) % 256, n % 256)
      end
      local pad = #s:match("=*$")
      local all = table.concat(out)
      return all:sub(1, #all - pad)
    end,
  }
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

  -- mah.agent, mah.http, mah.action and mah.abort, as a host has them that allowed all of it. A test takes one away by
  -- setting mah.agent = nil, and says what the agent is able to in state.agent.status.
  state.agent = { tasks = {}, status = { available = true, provider = "Example AI", model = "example-1", images = true, pdf = true } }
  state.actions, state.pages, state.asked = {}, {}, {}
  mah.agent = {
    task = function(task) state.agent.tasks[task.id] = task end,
    status = function() return deep_copy(state.agent.status) end,
  }
  mah.http = {
    -- state.pages: address to { status_code, body, headers, truncated, seconds } or { error = ... }. What it takes passes on the clock.
    get_sync = function(url, options)
      if state.in_transaction then error("mah.http is not available in a transaction") end
      state.asked[#state.asked + 1] = { url = url, timeout = options and options.timeout }
      local page = state.pages[url] or { status_code = 404, body = "" }
      state.clock = (state.clock or 1000) + math.min(page.seconds or 0, options and options.timeout or 10)
      if page.error or (page.seconds or 0) > (options and options.timeout or 10) then return { error = page.error or "timeout", url = url, method = "GET" } end
      return { status_code = page.status_code or 200, status = "", body = page.body or "", truncated = page.truncated or false, headers = page.headers or { ["content-type"] = "text/html; charset=utf-8" }, url = url, method = "GET" }
    end,
  }
  function mah.action(action) state.actions[#state.actions + 1] = action end
  function mah.abort(reason) error({ aborted = reason }, 0) end
  mah.json.array = mah.json.array or function(t) return t end

  local LIMIT = { instructions = 8000, schema = 24 * 1024, state = 64 * 1024, text = 200000, files = 10 }
  -- A callback of a task may read, use kv and fetch, and gets nothing that writes to the library.
  local function reading(fn, ctx)
    local held = {}
    for name, was in pairs(mah.db) do
      if type(was) == "function" and not (name:find("^get_") or name:find("^list_") or name == "mrql_query") then
        held[name] = was
        mah.db[name] = function() error("mah.db." .. name .. " is not available in an agent task: return the result to your page and save it from your own endpoint", 2) end
      end
    end
    local ok, result = pcall(fn, ctx)
    for name, was in pairs(held) do mah.db[name] = was end
    if ok then return result end
    if type(result) == "table" and result.aborted then return nil, result.aborted end
    error(result, 0)
  end
  local function length(text) local _, rest = text:gsub("[\128-\191]", "") return #text - rest end

  -- What the host does with a request before the window shows it: refuses what is not allowed, and puts the parts one
  -- behind the other. The words that go out are `sent.text`, the files by name `sent.files`.
  local function check_request(request, ctx, follows)
    if type(request) ~= "table" then error("prepare has to return a table") end
    local sent = { text = "", files = {}, material = {}, instructions = request.instructions, reply = request.reply }
    if follows and (request.instructions ~= nil or request.reply ~= nil) then error("a follow-up keeps its instructions and its schema") end
    if not follows and (type(request.instructions) ~= "string" or request.instructions == "") then error("instructions are required") end
    if request.instructions and length(request.instructions) > LIMIT.instructions then error("instructions are too long") end
    if request.reply then
      if request.reply.type ~= "object" then error("reply needs an object at its root") end
      if #FH.json.encode(request.reply) > LIMIT.schema then error("reply is too large") end
    end
    if request.state and #FH.json.encode(request.state) > LIMIT.state then error("state is too large") end
    local content, words = request.content, {}
    if type(content) == "string" then content = { content } end
    local function file(one, what)
      if not one then error("there is no such " .. what) end
      sent.files[#sent.files + 1] = one.name
    end
    for _, part in ipairs(content or {}) do
      if type(part) == "string" then words[#words + 1] = part
      elseif part.attached then
        for _, one in ipairs(ctx.files) do file(one) end
        for _, one in ipairs(ctx.resources) do file(one) end
      elseif part.file then file(ctx.files[part.file], "file")
      elseif part.resource then
        local found = nil
        for _, one in ipairs(ctx.resources) do if one.id == part.resource then found = one end end
        file(found, "resource")
      elseif type(part.text) == "string" then
        words[#words + 1] = part.text
        sent.material[#sent.material + 1] = part
      else error("a part that is none") end
    end
    sent.text = table.concat(words, "\n")
    if sent.text == "" and #sent.files == 0 then error("there is nothing to send") end
    if length(sent.text) > LIMIT.text then error("too much text") end
    if #sent.files > LIMIT.files then error("too many files") end
    return sent
  end

  local FILES = { image = "image/", pdf = "application/pdf", text = "text/" }
  -- Runs a task as the host does. `given` has params, files, resources, entity, principal and, for a follow-up,
  -- `conversation` with the `previous` answer and the `state` of the message before. `answer` is what the AI says, or a
  -- function of what was sent. Returns the result of `done` and what was sent; nil and the sentence where it was refused.
  function state.agent.run(id, given, answer)
    local task = state.agent.tasks[id] or error("no task " .. id)
    if not state.agent.status.available then return nil, nil, state.agent.status.reason end
    local ctx = { params = given.params or {}, files = given.files or {}, resources = given.resources or {}, entity = given.entity, principal = given.principal, previous = given.previous, state = given.state }
    local count = #ctx.files + #ctx.resources
    if count > (task.files and task.files.max or 0) then error("too many files for " .. id) end
    for _, one in ipairs(ctx.files) do
      local fits = false
      for _, kind in ipairs(task.files.accept or { "image" }) do fits = fits or one.kind == kind end
      if not fits then error(one.kind .. " is not accepted by " .. id) end
    end
    for _, one in ipairs(ctx.resources) do
      local fits = false
      for _, kind in ipairs(task.files.accept or { "image" }) do fits = fits or one.content_type:sub(1, #FILES[kind]) == FILES[kind] end
      if not fits then error(one.content_type .. " is not accepted by " .. id) end
    end
    local request, refused = reading(task.prepare, deep_copy(ctx))
    if not request then return nil, nil, refused end
    local sent = check_request(request, ctx, given.previous ~= nil)
    local reply = type(answer) == "function" and answer(sent) or answer
    ctx.previous, ctx.reply, ctx.state, ctx.conversation = nil, deep_copy(reply), deep_copy(request.state), given.conversation or "c1"
    local result, why = reading(task.done, ctx)
    return result, sent, why
  end

  state.mah = mah
  state.default_resource_category_id = default_id
  return state
end

M.deep_copy = deep_copy
return M
