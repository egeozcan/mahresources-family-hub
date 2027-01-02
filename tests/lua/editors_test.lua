-- FH.editors: what the controls of the forms are registered as, and what each gets from the server. What they do in a
-- browser is in tests/e2e/edit-forms.spec.ts.
local H = dofile("tests/lua/harness.lua")
local P = dofile("tests/lua/jsonparse.lua")
H.load_plugin()
local W = dofile("tests/lua/writable.lua")
local eq, truthy = H.eq, H.truthy
local mah, E = W.host.mah, FH.editors

-- Registration --------------------------------------------------------------------
E.register() -- a host without them: nothing happens
local made = {}
mah.meta_editor = function(def) made[def.type] = def end
E.register()

local used = {}
for _, spec in ipairs(FH.carriers) do
  for _, f in ipairs(spec.fields) do
    if f.editor then
      used[f.editor] = true
      truthy(made[f.editor], spec.key .. "." .. f.key .. " names a control that is there: " .. f.editor)
      truthy(not f.by_hub and not f.internal, spec.key .. "." .. f.key .. " is changed by people")
    end
  end
end
for type, def in pairs(made) do
  truthy(used[type], "the control " .. type .. " is used")
  eq(def.match, nil, type .. " matches nothing by itself: no other category gets it")
  truthy(def.label ~= "" and def.description ~= "", type .. " says what it is")
end

-- Help ------------------------------------------------------------------------------
eq(E.hint("Leave empty when any time will do. (Written 09:00.)"), "Leave empty when any time will do.", "the way to write it is left out")
eq(E.hint("Who comes along (or takes them)."), "Who comes along (or takes them).", "other brackets stay")
eq(E.hint(nil), "", "no help")

-- What a control gets ------------------------------------------------------------------
local function data_of(html) return P.decode(html:match("data%-fh='(.-)'")) end
W.reset()
local tax = FH.core.taxonomy()
local function render(type, more)
  local ctx = { entity_type = "note", category_id = tax.notes.todo, editor_id = "pme_1", schema = {} }
  for k, v in pairs(more or {}) do ctx[k] = v end
  return made[type].render(ctx)
end
eq(data_of(render("day")).today, mah.util.today(), "today is the server's")
eq(render("clock", { schema = { description = "Any time. (Written 09:00.)" } }), '<div class="fh-ed"></div><p class="fh-ed__hint" id="pme_1-hint">Any time.</p>', "a control and its help")

local people = data_of(render("people"))
eq(people.of, "todo", "which form it is")
eq(data_of(render("people", { entity_type = "group", category_id = tax.groups.trip })).of, "trip", "a trip")
eq(people.turns, FH.rules.TURNS, "the words for turns")
eq(people.everybody, FH.rules.ALL_OF_US, "the words for all")
truthy(#people.home > 0, "somebody lives here")
truthy(#people.all >= #people.home, "and everybody is known")

-- More names than fit, and nobody at home.
local all = FH.ui.people
FH.ui.people = function()
  local out = {}
  for i = 1, 20 do out[i] = { id = i, short = "P" .. i } end
  return out
end
local many = data_of(render("people"))
eq(#many.home, E.NAMES, "so many to tap when nobody is said to live here")
eq(#many.all, 20, "and the others to choose from")
-- Before setup there is nobody, and the control works.
FH.ui.people = all
local was = mah.kv.get
mah.kv.get = function() return nil end
local none = data_of(render("people"))
eq(#none.home + #none.all, 0, "nobody before setup")
eq(none.of, nil, "and no type")
mah.kv.get = was

H.finish()
