-- A family in memory for the tests of what an AI has read: the people, and whatever a test puts beside them. It answers the
-- queries that are sent (tests/lua/mrql.lua), so a query that asks for the wrong thing finds nothing here either.
local M = {}
local fakehost = dofile("tests/lua/fakehost.lua")
local mrql = dofile("tests/lua/mrql.lua")

M.MIRA, M.JONAS, M.THEO, M.LENA, M.HELGA = 1, 2, 3, 4, 5

M.tax = { groups = {}, notes = {}, resources = {}, tags = { to_file = 7 } }
local id = 100
for _, spec in ipairs(FH.carriers) do
  M.tax[FH.core.KIND_BUCKET[spec.kind]][spec.key] = id
  id = id + 1
end

-- Tables, not locals: the host's Lua loses what is assigned to an outer local after an error.
local lib = { rows = {}, today = "2026-12-30", asked = {}, large = {} } -- a Wednesday
M.lib = lib
M.host = fakehost.new({ mrql = function(q, options)
  lib.asked[#lib.asked + 1] = q
  -- Kept and not raised, since the hub catches the error of a query. The tests ask at their end that there are none.
  if not (options and options.limit and options.limit <= 100) then lib.large[#lib.large + 1] = tostring(options and options.limit) .. ": " .. q end
  return { items = mrql.run(q, lib.rows) }
end })
_G.mah = M.host.mah
M.host.mah.util.today = function() return lib.today end
M.host.kv[FH.KV_TAXONOMY] = M.tax

-- Puts an entry into the library. `more` has its description, owner and content type.
function M.row(carrier, row_id, name, meta, more)
  local kind = FH.carrier[carrier].kind
  more = more or {}
  local out = { id = row_id, entity_type = kind, name = name, meta = meta or {}, description = more.description or "", ownerId = more.owner, contentType = more.content_type, notes = more.notes, resources = {} }
  out[kind == "group" and "categoryId" or kind == "note" and "noteTypeId" or "resourceCategoryId"] = M.tax[FH.core.KIND_BUCKET[kind]][carrier]
  lib.rows[#lib.rows + 1] = out
  return out
end

-- The library with the family alone, on a day.
function M.reset(today)
  lib.rows, lib.asked, lib.today = {}, {}, today or "2026-12-30"
  M.row("person", M.MIRA, "Mira Example", { role = "parent", birthday = "1988-04-02" })
  M.row("person", M.JONAS, "Jonas Example", { role = "partner", birthday = "1986-08-19" })
  M.row("person", M.THEO, "Theo Example", { role = "child", birthday = "2019-05-11", health = { allergies = "peanuts", blood_type = "0" } })
  M.row("person", M.LENA, "Lena Example", { role = "child", birthday = "2014-09-30" })
  M.row("person", M.HELGA, "Helga Example", { role = "grandparent", birthday = "1954-02-03", phone = "030 5550199", address = "Example Street 5" })
end

function M.env(principal)
  return FH.readings.env({ principal = principal })
end

return M
