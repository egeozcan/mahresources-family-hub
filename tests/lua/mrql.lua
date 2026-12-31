-- Answers an MRQL query from rows in memory, as far as the hub's own queries go: comparisons with AND, OR and brackets,
-- IS NULL, "~" for a part of a text, ORDER BY, LIMIT and OFFSET. So a test asks the query that is sent, and a wrong one
-- finds nothing here either. Rows are those of mah.db.mrql_query.
local M = {}

local FIELDS = { noteType = "noteTypeId", owner = "ownerId", parent = "ownerId", type = "entity_type", created = "createdAt" }

local function tokens(text)
  local out, i = {}, 1
  while i <= #text do
    local space = text:match("^%s+", i)
    if space then i = i + #space else
      local c = text:sub(i, i)
      if c == '"' then
        local j, word = i + 1, {}
        while text:sub(j, j) ~= '"' do
          if j > #text then error("no end of a text in " .. text) end
          if text:sub(j, j) == "\\" then j = j + 1 end
          word[#word + 1] = text:sub(j, j)
          j = j + 1
        end
        out[#out + 1] = { value = table.concat(word) }
        i = j + 1
      else
        local word = text:match("^[<>!]=", i) or text:match("^[=<>~%(%),]", i) or text:match("^%-?[%w_%.]+", i)
        if not word then error("cannot read " .. text:sub(i)) end
        if word:find("^%-?%d+$") then out[#out + 1] = { value = tonumber(word) } elseif word == "true" or word == "false" then out[#out + 1] = { value = word == "true" } else out[#out + 1] = { word = word } end
        i = i + #word
      end
    end
  end
  return out
end

local function field_of(row, name)
  local key = name:match("^meta%.(.+)$")
  if key then return (row.meta or {})[key] end
  if name == "category" then return row.categoryId or row.resourceCategoryId end
  -- (What a row is linked to, in a library that can be written to: tests/lua/writable.lua.)
  if row.linked and row.linked[name] then return row.linked[name] end
  return row[FIELDS[name] or name]
end

local function compare(has, op, want)
  if type(has) == "table" and op == "=" then return has[want] == true end
  if op == "~" then return has ~= nil and tostring(has):lower():find(tostring(want):lower(), 1, true) ~= nil end
  if op == "=" then return type(has) == "string" and type(want) == "string" and has:lower() == want:lower() or has == want end
  -- Nothing is neither equal nor unequal, as in SQL.
  if has == nil then return false end
  if op == "!=" then return has ~= want end
  if type(has) ~= type(want) then return false end
  if op == "<" then return has < want elseif op == ">" then return has > want elseif op == "<=" then return has <= want else return has >= want end
end

function M.run(query, rows)
  local t, at = tokens(query), 1
  local function word(w) if t[at] and t[at].word == w then at = at + 1 return true end return false end
  local either
  local function one()
    if word("(") then
      local fn = either()
      if not word(")") then error("a bracket is open in " .. query) end
      return fn
    end
    local name = t[at] and t[at].word or error("no field in " .. query)
    -- As on the host: what a note or a file calls its owner is the parent of a group.
    if (name == "owner") == (query:find("^type = group") ~= nil) and (name == "owner" or name == "parent") then error("no field " .. name .. " in " .. query) end
    at = at + 1
    if word("IS") then
      local no = word("NOT")
      if not word("NULL") then error("IS what, in " .. query) end
      return function(row) return (field_of(row, name) == nil) ~= no end
    end
    local op, want = t[at].word, t[at + 1].value
    if want == nil and t[at + 1].word then want = t[at + 1].word end
    at = at + 2
    return function(row) return compare(field_of(row, name), op, want) end
  end
  local function both()
    local list = { one() }
    while word("AND") do list[#list + 1] = one() end
    return function(row) for _, fn in ipairs(list) do if not fn(row) then return false end end return true end
  end
  function either()
    local list = { both() }
    while word("OR") do list[#list + 1] = both() end
    return function(row) for _, fn in ipairs(list) do if fn(row) then return true end end return false end
  end
  local fits, out = either(), {}
  for _, row in pairs(rows) do if fits(row) then out[#out + 1] = row end end
  local by, down, limit, offset = "id", false, nil, 0
  if word("ORDER") then
    if not word("BY") then error("ORDER what, in " .. query) end
    by = t[at].word
    at = at + 1
    if word("DESC") then down = true else word("ASC") end
  end
  if word("LIMIT") then limit = t[at].value at = at + 1 end
  if word("OFFSET") then offset = t[at].value at = at + 1 end
  if t[at] then error("too much behind " .. query) end
  table.sort(out, function(a, b)
    local x, y = field_of(a, by), field_of(b, by)
    if x == y or x == nil or y == nil then return (x == nil) == (y == nil) and a.id < b.id or y == nil and x ~= nil end
    if down then return x > y end
    return x < y
  end)
  local page = {}
  for i = offset + 1, math.min(#out, offset + (limit or 100)) do page[#page + 1] = out[i] end
  return page
end

return M
