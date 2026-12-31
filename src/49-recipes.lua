-- Recipes: reading their ingredients, writing them down, and one shopping line per
-- ingredient of several dishes. The dinners of a week (src/50-week.lua) are built on it.
--
--   FH.week.ingredients(note)       { "2 carrots", ... } from { description, blocks }
--   FH.week.ingredients_typed(note) the same as text, one per line, to be corrected
--   FH.week.recipe_parts(note)      a recipe as the fields of the form that changes it
--   FH.week.combine(recipes)        one shopping line per ingredient
--
-- A recipe is an ordinary note. Its words stay as they are: only the list is replaced.

FH.week = FH.week or {}
local W = FH.week
local U = FH.ui
local A = FH.actions

-- ---------------------------------------------------------------------------
-- Reading a recipe
-- ---------------------------------------------------------------------------

local ING_HEAD = { "ingredient", "zutat" }
local STEP_HEAD = { "step", "method", "instruction", "direction", "preparation", "zubereitung", "anleitung", "how to" }

local function heading_kind(text)
    local lower = text:lower()
    for _, w in ipairs(STEP_HEAD) do
        if lower:find(w, 1, true) then return "steps" end
    end
    for _, w in ipairs(ING_HEAD) do
        if lower:find(w, 1, true) then return "ingredients" end
    end
    return "other"
end

local ENTITY = { ["&amp;"] = "&", ["&lt;"] = "<", ["&gt;"] = ">", ["&quot;"] = '"', ["&#39;"] = "'", ["&nbsp;"] = " " }

-- One line of a recipe without its Markdown.
local function plain(s)
    s = s:gsub("!?%[([^%]]*)%]%([^%)]*%)", "%1"):gsub("</?%a[^>]*>", ""):gsub("&#?%w+;", ENTITY)
    s = s:gsub("%*%*", ""):gsub("__", ""):gsub("`", ""):gsub("^%*(.-)%*$", "%1")
    return FH.util.trim((s:gsub("%s+", " ")))
end

-- "For the bechamel" on a line of its own names a group, with a colon or without. With an
-- amount or a comma it says more than that. Returns the name.
local function group_name(text)
    local name = text:gsub("%s*:$", "")
    local lower = name:lower()
    local group = lower:find("^for the %S") or lower:find("^f\195\188r d[aei][ens] %S") or lower == "for serving" or lower == "to serve"
    return group and #name <= 40 and not name:find("[%d,;:%.%(]") and name or nil
end

-- "Serves 4" is no ingredient.
local function serves(text)
    local lower = text:lower()
    return lower:find("^serves:? %d+") or lower:find("^makes:? %d+") or lower:find("^servings?:? %d+") or lower:find("^%d+ servings?$") or lower:find("^%d+ portion%a*$")
        or lower:find("^f\195\188r %d+ person")
end

-- For how many a recipe is, or nil where it does not say: its field, or a line of its text. "Makes 12"
-- are pancakes, and no people.
function W.servings(note)
    local n = tonumber(FH.shopping.meta_of(note).servings)
    if n and n > 0 then return n end
    local all = tostring(note.description or "")
    for _, block in ipairs(type(note.blocks) == "table" and note.blocks or {}) do
        if block.type == "text" and type(block.content) == "table" then all = all .. "\n" .. tostring(block.content.text or "") end
    end
    for line in all:gmatch("[^\r\n]+") do
        local lower = plain(line:gsub("^[%s#]+", "")):lower()
        local many = lower:match("^serves:? (%d+)") or lower:match("^servings?:? (%d+)") or lower:match("^(%d+) servings?$") or lower:match("^(%d+) portion%a*$")
            or lower:match("^f\195\188r (%d+) person") or lower:match("^%a+ for (%d+) people:?$") or lower:match("^%a+ for (%d+) persons:?$") or lower:match("^for (%d+) people:?$")
            or lower:match("^zutaten f\195\188r (%d+) person")
        n = tonumber(many)
        if n and n > 0 then return n end
    end
    return nil
end

local BULLET = { "^%s*[%-%*%+]%s+(.+)$", "^%s*\226\128\162%s*(.+)$", "^%s*\226\128\147%s+(.+)$" }

-- The lines of a text as { kind = heading|bullet|number|text|blank, text, level }, with
-- its number `nth` in the text `from`: the id of a block, or "description".
local function lines_of(text, out, from)
    -- Two statements: the gmatch of an expression that ends in a gsub crashes the VM.
    local all = tostring(text or ""):gsub("\r\n?", "\n")
    all = all .. "\n"
    local nth = 0
    for line in all:gmatch("(.-)\n") do
        nth = nth + 1
        local entry
        local hashes, title = line:match("^%s?%s?%s?(#+)%s*(.-)%s*#*%s*$")
        if hashes then entry = { kind = "heading", text = plain(title), level = #hashes } end
        for _, pattern in ipairs(BULLET) do
            local item = not entry and line:match(pattern)
            if item then entry = { kind = "bullet", text = plain((item:gsub("^%[[ xX]?%]%s*", ""))) } end
        end
        local group = entry and entry.kind == "bullet" and group_name(entry.text)
        if group then entry = { kind = "heading", text = group, level = 7 } end
        if not entry and line:match("^%s*%d+[%.%)]%s+%S") then entry = { kind = "number", text = plain(line) } end
        if not entry then
            local bare = plain(line)
            local bold = line:match("^%s*%*%*(.+)%*%*:?%s*$") or line:match("^%s*__(.+)__:?%s*$")
            local label = #bare <= 60 and bare:match("^(.+):$")
            -- "Ingredients" alone on a line is a heading whatever it looks like.
            local alone = #bare <= 24 and heading_kind(bare) ~= "other" and not bare:find("[%.,]")
            if bare == "" then
                entry = { kind = "blank" }
            elseif bold or label or alone or group_name(bare) then
                entry = { kind = "heading", text = label or bare, level = 7 }
            else
                entry = { kind = "text", text = bare }
            end
        end
        entry.nth, entry.from = nth, from
        out[#out + 1] = entry
    end
end

-- The ingredients of a recipe note, { description, blocks }, in its own words: the
-- bullets under a heading "Ingredients" (or "Zutaten"), else the first list that
-- comes before the steps. The items of a to-do block count as bullets. The second value
-- are the lines they stand on, and the third all lines, as lines_of gives them. Pure.
function W.ingredients(note)
    local lines, has_text = {}, false
    local blocks = type(note.blocks) == "table" and note.blocks or {}
    local function content(block) return type(block.content) == "table" and block.content or {} end
    for _, block in ipairs(blocks) do
        has_text = has_text or (block.type == "text" and plain(tostring(content(block).text or "")) ~= "")
    end
    -- The host mirrors the first text block in the description.
    if not has_text then lines_of(note.description, lines, "description") end
    for _, block in ipairs(blocks) do
        local c = content(block)
        if block.type == "text" then
            lines_of(c.text, lines, block.id)
        elseif block.type == "heading" then
            lines[#lines + 1] = { kind = "heading", text = plain(tostring(c.text or "")), level = tonumber(c.level) or 2 }
        elseif block.type == "todos" then
            for _, item in ipairs(type(c.items) == "table" and c.items or {}) do
                lines[#lines + 1] = { kind = "bullet", text = plain(tostring(type(item) == "table" and item.label or "")) }
            end
        end
    end

    local out, loose, at = {}, {}, {}
    local function keep(list, line)
        -- "For the sauce:" only names a group.
        if line.text == "" or line.text:find("://", 1, true) or line.text:find("^www%.") or line.text:match(":$") or group_name(line.text) or serves(line.text) or #list >= 100 then return end
        list[#list + 1] = FH.memories.cut((line.text:gsub("%s+", " ")), 110)
        at[list] = at[list] or {}
        table.insert(at[list], line)
    end

    local level = nil
    for _, line in ipairs(lines) do
        if line.kind == "heading" then
            local kind = heading_kind(line.text)
            if kind == "ingredients" then
                level = line.level
            elseif level and (kind == "steps" or line.level < 7 and line.level <= level) then
                level = nil
            end
        elseif level and line.kind == "bullet" then
            keep(out, line)
        elseif level and line.kind == "text" and #line.text <= 60 and not line.text:match("%.$") then
            keep(loose, line)
        end
    end
    if #out > 0 then return out, at[out], lines end
    -- Ingredients typed one per line, without bullets.
    if #loose > 0 then return loose, at[loose], lines end

    for _, line in ipairs(lines) do
        if line.kind == "bullet" then
            keep(out, line)
        elseif line.kind == "number" or line.kind == "heading" and heading_kind(line.text) == "steps" then
            break
        elseif #out > 0 and (line.kind == "text" or line.kind == "heading" and line.level < 7) then
            break
        end
    end
    if #out > 0 then return out, at[out], lines end
    -- "300 g rice", "1 onion" on top of the text, and then how it is made.
    local counted = 0
    for _, line in ipairs(lines) do
        if line.kind == "text" and #line.text <= 60 and not line.text:match("%.$") then
            keep(out, line)
            counted = counted + (line.text:find("^[%d\194\226]") and 1 or 0)
        elseif #out > 0 or line.kind ~= "blank" and line.kind ~= "heading" then
            break
        end
    end
    if #out < 2 or counted * 2 < #out then out = {} end
    return out, at[out], lines
end

-- The ingredients of a recipe as she would type them, one per line with the names of
-- groups between them, and { from, first, last }, the lines of the text they stand on.
-- Nil when they are not one piece of one text: such a recipe is changed on its own page.
function W.ingredients_typed(note)
    local found, at, lines = W.ingredients(note)
    if #found == 0 then return nil end
    local first, last, used, out = at[1], at[#at], {}, {}
    for _, line in ipairs(at) do used[line] = true end
    for _, line in ipairs(lines) do
        if used[line] and (not line.from or line.from ~= first.from) then return nil end
        if line.from == first.from and line.nth >= first.nth and line.nth <= last.nth then
            if used[line] then
                out[#out + 1] = line.text
            elseif line.kind == "heading" then
                out[#out + 1] = "\n" .. (line.text:gsub(":$", "")) .. ":"
            elseif line.kind ~= "blank" then
                return nil
            end
        end
    end
    return table.concat(out, "\n"), { from = first.from, first = first.nth, last = last.nth }
end

-- ---------------------------------------------------------------------------
-- Writing a recipe
-- ---------------------------------------------------------------------------

W.HOW = "## How to make it"

local function long_text(v)
    if v == nil then return "" end
    if type(v) ~= "string" then A.fail("That text could not be read.") end
    if #v > 20000 then A.fail("That text is too long.") end
    return FH.util.trim((v:gsub("\r\n?", "\n")))
end

-- "Finely chopped", "to taste", "cut into cubes": what is done with an ingredient, and none itself.
local DONE, HOW = {}, {}
for word in ([[chopped diced sliced minced grated peeled crushed cubed halved quartered beaten whisked shredded melted softened drained rinsed
    washed trimmed toasted cooked juiced zested seeded deseeded pitted crumbled mashed soaked sifted thawed divided separated optional boneless
    skinless gehackt gewürfelt geschnitten gerieben geschält gepresst zerdrückt halbiert geviertelt gekocht]]):gmatch("%S+") do DONE[word] = true end
for word in ("finely roughly thinly coarsely freshly very well lightly fein grob to for cut at or if in into about plus as und nach zum"):gmatch("%S+") do HOW[word] = true end
-- "1 bag" and "2" are how much there is of what stands before them.
local function amount_only(part)
    local unit = part:match("^%d[%d%s%.,/%-]*%s?(%a*)$") or part:match("^%d*%s?[\194\226][\128-\191]+%s?(%a*)$")
    return unit and (unit == "" or W.is_unit(unit))
end
local function preparation(part)
    local words = {}
    for word in part:lower():gmatch("[%a\128-\255]+") do words[#words + 1] = word end
    local first, last = words[1], words[#words]
    if not first then return true end
    return HOW[first] or DONE[last] and (#words == 1 or DONE[first]) or DONE[first] and (words[2] == "and" or HOW[words[2]]) or false
end

-- "¾ finely chopped and the rest left whole", behind a comma, is still about the basil.
local function rest_of_it(part)
    local words, bare = {}, part:gsub("^[%d%s%.,/%-]+", ""):gsub("^[\194\226][\128-\191]+%s*", "")
    for word in bare:lower():gmatch("[%a\128-\255]+") do words[#words + 1] = word end
    local i = 1
    while words[i] and HOW[words[i]] do i = i + 1 end
    return bare ~= part and words[i] ~= nil and DONE[words[i]] ~= nil and (words[i + 1] == nil or words[i + 1] == "and" or HOW[words[i + 1]] ~= nil)
end

-- "1 cucumber, mozzarella and basil" as three: a vegetable that is counted, and then only things
-- that the shop has. "1 onion, peeled and chopped" and "1 lemon, juice and zest" are one, or nil.
local function salad(parts)
    local first = #parts == 2 and W.split_amount(parts[1])
    if not first or not first.amount or first.unit or FH.shelves.of(first.name) ~= 1 then return nil end
    local out = { parts[1] }
    for _, thing in ipairs(FH.capture.items(parts[2])) do
        local shelf = not thing:find("%d") and not preparation(thing) and FH.shelves.of(thing)
        if not shelf or shelf > 5 then return nil end
        out[#out + 1] = thing
    end
    return #out > 2 and out or nil
end

-- One typed line as its ingredients: "500 g pasta, 2 tins tomatoes, garlic (2 cloves)" are
-- three, while "1 onion, finely chopped" and "frozen peas, 1 bag" are one. A comma before a
-- number begins the next one; any other does only among several, where no part says what is
-- done with it. Pure.
function W.typed_items(line)
    -- The commas that separate nothing: "1,5 l", "(2 tins, drained)".
    local safe = line:gsub("%b()", function(s) return (s:gsub("[,;]", { [","] = "\1", [";"] = "\2" })) end):gsub("(%d),(%d)", "%1\1%2")
    local parts, out, all = {}, {}, true
    for part in safe:gmatch("[^,;]+") do
        part = FH.util.trim(part)
        if #parts > 0 and amount_only(part) then parts[#parts] = parts[#parts] .. "\1 " .. part
        elseif part ~= "" then parts[#parts + 1] = part end
    end
    for i, part in ipairs(parts) do all = all and not (i > 1 and preparation(part)) or false end
    all = all and #parts > 2 or safe:find(";", 1, true) ~= nil
    local several = salad(parts)
    if several then parts, all = several, true end
    for i, part in ipairs(parts) do
        local number = part:find("^%d") or part:find("^\194[\188-\190]") or part:find("^\226\133")
        -- "Carrots, 2 cm thick" is about the carrots.
        if i == 1 or all or number and not rest_of_it(part) and not (part .. " "):find("^[%d%s%-/]+[cm]m%s") then
            out[#out + 1] = part
        else
            out[#out] = out[#out] .. ", " .. part
        end
    end
    for i, item in ipairs(out) do out[i] = item:gsub("\1", ","):gsub("\2", ";") end
    return out
end

-- What she typed, one per line, as { group = "For the sauce" } and { item = "2 onions" }. Pure.
-- "▢", "□", "☐", "☑", "▪", "◦" and "·", which the pages of recipes print before a line.
local BOXES = { "\226\150\162", "\226\150\161", "\226\152\144", "\226\152\145", "\226\150\170", "\226\151\166", "\194\183" }
-- "Topping" alone, above something with an amount, is no thing to buy.
local PART = {}
for word in ("topping toppings sauce dressing dough filling marinade glaze garnish base crust icing frosting batter crumble pastry teig so\195\159e f\195\188llung bel\195\164g glasur"):gmatch("%S+") do PART[word] = true end
local function part_name(line, following)
    local word = line:lower():gsub("^the%s+", "")
    return PART[word] and FH.util.trim(following or ""):find("^[^%a]*%d") and line or nil
end
local function typed_lines(typed)
    local out, following = {}, {}
    local all = typed .. "\n"
    for line in all:gmatch("(.-)\n") do if line:find("%S") then following[#following + 1] = line end end
    local nth = 0
    for line in all:gmatch("(.-)\n") do
        if line:find("%S") then nth = nth + 1 end
        -- Pasted lists bring their own bullets, numbers and heading.
        for _, box in ipairs(BOXES) do line = line:gsub("^%s*" .. box .. "%s*", "") end
        line = line:gsub("^%s*#+%s*", ""):gsub("^%s*[%-%*%+]%s+", ""):gsub("^%s*\226\128\162%s*", ""):gsub("^%s*%d+[%.%)]%s+", "")
        line = line:gsub("^%s*[%-%*%+]%s*$", "")
        line = FH.util.trim((line:gsub("^[iI]ngredients:%s*(%S)", "%1"):gsub("^[zZ]utaten:%s*(%S)", "%1")))
        local group = group_name(line) or heading_kind(line) ~= "ingredients" and line:match("^(.*):$") or part_name(line, following[nth + 1])
        if group then
            out[#out + 1] = { group = group }
        elseif line ~= "" and not (#line <= 24 and heading_kind(line) == "ingredients") then
            for _, item in ipairs(W.typed_items(line)) do out[#out + 1] = { item = item } end
        end
    end
    return out
end

-- The same as the list of a recipe, or nil, and the ingredients. Pure.
local function bullets(typed)
    local out, items = {}, {}
    for _, line in ipairs(typed_lines(typed)) do
        if line.group then
            out[#out + 1] = (#out > 0 and "\n" or "") .. line.group .. ":\n"
        else
            out[#out + 1] = "- " .. line.item
            if not serves(line.item) then items[#items + 1] = line.item end
        end
    end
    return #items > 0 and table.concat(out, "\n") or nil, items
end

-- Ingredients that were read, as the text of a recipe that has nothing else. Pure.
function W.list_of(lines) return "## Ingredients\n\n" .. (bullets(table.concat(lines, "\n")) or "") end

local function need_bullets(v)
    local text, items = bullets(long_text(v))
    if not text then A.fail("Write at least one ingredient, each on a line of its own.") end
    return text, items
end

-- The same with the heading that W.ingredients looks for.
-- A whole recipe, copied from its page into the field for the ingredients: what comes under "Method" is how
-- to make it, and "Serves 4" for how many it is. Returns the ingredients, the steps or nil, and the number
-- or nil. Pure.
local METHOD = {}
for _, words in ipairs({ "method", "directions", "instructions", "preparation", "steps", "how to make it", "how to cook it", "cooking instructions", "cooking method", "zubereitung", "anleitung", "so geht's", "so gehts" }) do METHOD[words] = true end
local TIMES = { "prep", "cook", "total", "bake", "baking", "zubereitungszeit", "kochzeit", "gesamtzeit" }
-- "Prep time: 10 mins", and not "cooking oil: 2 tbsp".
local function is_time(bare)
    if #bare > 60 or not (bare:find("%d%s*min") or bare:find("%d%s*h") or bare:find("%d%s*std")) then return false end
    for _, word in ipairs(TIMES) do
        if bare:find("^" .. word .. "[%s%a]*:") or bare:find("^" .. word .. "%a*%s+time") or bare:find("^" .. word .. "%a*%s+%d+%s*%a+$") then return true end
    end
    return bare:find("^ready in") ~= nil
end
function W.pasted(typed)
    local items, steps, times, number, below = {}, {}, {}, nil, false
    for line in (typed .. "\n"):gmatch("(.-)\n") do
        local bare = plain((line:gsub("^%s*#+%s*", ""))):lower()
        local said = bare:gsub("%s*:$", "")
        -- "Ingredients for 4 people:", "Zutaten für 4 Personen", "Ingredients (serves 4)"
        for _, head in ipairs({ "ingredients", "zutaten" }) do bare = bare:gsub("^" .. head .. "[,:]?%s*%(?([sf][e\195][r\188].-%d.-)%)?:?$", "%1"):gsub("^" .. head .. "[,:]?%s*%(?(for%s+%d.-)%)?:?$", "%1") end
        local many = not below and (bare:match("^serves:?%s+(%d+)") or bare:match("^servings?:?%s+(%d+)") or bare:match("^makes:?%s+(%d+)%s+servings") or bare:match("^makes:?%s+(%d+)%s+portions")
            or bare:match("^(%d+)[%s%d%-]*%s+servings?$") or bare:match("^(%d+)%s+portion%a*$") or bare:match("^yield:?%s+(%d+)") or bare:match("^for%s+(%d+)[%s%d%-]*%s+people:?$") or bare:match("^f\195\188r%s+(%d+)%s+person%a*:?$"))
        local time = not below and is_time(bare)
        local n = tonumber(many or nil)
        many = n and n > 0 and n < 100 and many or nil
        if METHOD[said] and #items > 0 then
            below = true
        elseif below then
            steps[#steps + 1] = line
        elseif many then
            number = number or many
        elseif time then
            times[#times + 1] = plain(line)
        else
            items[#items + 1] = line
        end
    end
    local how = FH.util.trim(table.concat(steps, "\n"))
    if #times > 0 then how = FH.util.trim(how .. "\n\n" .. table.concat(times, "\n")) end
    return FH.util.trim(table.concat(items, "\n")), how ~= "" and how or nil, number
end

local function need_ingredients(v)
    local text, items = need_bullets(v)
    return "## Ingredients\n\n" .. text, items
end

-- Where a recipe is from, as she typed it: an address, with "https://" or without, or nil for an
-- empty field. Only a web address becomes a link on the page of the recipe.
local function need_link(v)
    local text = A.text(v, 2000)
    if text == "" then return nil end
    local bare = not text:find("[%s:@]") or text:find("^[%w%-%.]+%.%a+:%d+/")
    local url = W.link_of(text) or bare and (text:find("^[%w%-%.\128-\255]+%.%a%a+$") or text:find("^[%w%-%.\128-\255]+%.%a%a+[/%?#:]")) and "https://" .. text
    return url or A.fail("That is no web address: those begin with https://. Write the page of a cookbook under “How to make it”.")
end

-- "For how many" as she typed it, "4" or "4 people": the number, or nil for an empty field.
local function need_servings(v)
    local text = A.text(v, 40)
    if text == "" then return nil end
    text = text:lower():gsub("\226\128\147", "-"):gsub("^serves%s+", ""):gsub("^for%s+", "")
    -- "4-6 people", as many a page says: the amounts are taken as those for 4.
    local n, rest = text:match("^(%d%d?)(.*)$")
    local range = rest and (rest:match("^%s*%-%s*%d%d?(.*)$") or rest:match("^%s+to%s+%d%d?(.*)$") or rest:match("^%s+or%s+%d%d?(.*)$"))
    n, rest = tonumber(n), range or rest
    if n and n > 0 and (rest == "" or rest:match("^%s+%a+$")) then return n, range ~= nil end
    error({ user = "For how many is it? Write a number, like 4.", field = "servings" }, 0)
end

-- How long it takes, as she typed it, "20", "20 min" or "1 h 30": the minutes, or nil for an empty field.
local function need_minutes(v, field)
    local text = A.text(v, 40):lower():gsub("%.%s*$", "")
    if text == "" then return nil end
    local hours, rest = text:match("^(%d%d?)%s*[hs]%a*%.?%s*(.*)$")
    if not hours then hours, rest = text:match("^(%d%d?):(%d%d)$") end
    local n = (rest or text):match("^(%d%d?%d?%d?)$") or (rest or text):match("^(%d%d?%d?%d?)%s*m[%a%.]*$")
    if n or hours and rest == "" then return (tonumber(hours) or 0) * 60 + (tonumber(n) or 0) end
    error({ user = "How long does that take? Write the minutes, like 20.", field = field }, 0)
end
W.MINUTES = { "prep_minutes", "cook_minutes" }

-- What a recipe is, as its form says it: "dinner", "other" for no dinner, or one of the courses. The course to
-- store, or nil for a new dinner, which goes without. What it was, `was`, changes only when it is said to be another.
local function course_of(meal, was)
    if was and meal == "main" then meal = "dinner" end
    if type(meal) ~= "string" or meal == was then return nil end
    if meal == "dinner" then return was and "main" or nil end
    if meal == "other" then return not W.NO_DINNER[was] and "baking" or nil end
    for _, kind in ipairs(W.WHAT_IT_IS) do if kind[1] == meal then return meal end end
    return meal == "main" and meal or nil
end

-- Takes the lines that are only an address out of the ingredients: "https://...", "Source: www...".
-- Returns the others, and that address. `link` is the one she gave already.
local function take_link(typed, link)
    local out, all = {}, typed .. "\n"
    for line in all:gmatch("(.-)\n") do
        local text = FH.util.trim(line):gsub("^[%-%*]%s+", "")
        local word, rest = text:match("^(%a+):?%s+(%S+)$")
        if word and (" from source link recipe see rezept quelle von "):find(" " .. word:lower() .. " ", 1, true) then text = rest end
        text = text:gsub("^<(.*)>$", "%1")
        if text:find("^https?://%S+$") or text:find("^www%.%S+$") then
            local url = need_link(text)
            if link and link ~= url then A.fail("A recipe has one link. Write the other one under “How to make it”.") end
            link = url
        else
            out[#out + 1] = line
        end
    end
    return FH.util.trim(table.concat(out, "\n")), link
end

-- The line of a recipe that says where it is from. Only the host is read, or a long address would
-- make the page wider than a phone; and nothing in the address ends the link early.
local function from_link(url)
    local _, host = W.link_of(url)
    host = host:gsub("^.*@", ""):gsub("[^%w%.%-:\128-\255]", "")
    return "From [" .. host .. "](" .. url:gsub("[%[%]%(%)<>\\`|{}^]", function(c) return ("%%%02X"):format(c:byte()) end) .. ")"
end

-- Such a line in the text of a recipe: its address.
local function linked(line)
    return line:match("^%s*From %[[^%]]*%]%((https?://[^%s%)]+)%)%s*$")
end

-- "3 ingredients: pasta, tomatoes and garlic.", so that she sees how her lines were read.
local function counted(items)
    return #items .. (#items == 1 and " ingredient: " or " ingredients: ") .. FH.shopping.names(items) .. "."
end

local function warned(env, name, items, said)
    local found, check = W.contains(env, W.texts(name, items, said))
    return (found and ((" Contains " .. found .. "."):gsub("^ Contains maybe ", " May contain ")) or "") .. (check and " " .. check .. "." or "")
end

A.op("recipe_add", function(args, env)
    local name = A.text(args.name)
    if name == "" then A.fail("What is the dish called?") end
    local known = W.recipes_named(env.tax, { name })[name:lower()]
    if known then
        error({ user = "There is a recipe called " .. known.name .. " already. Change that one, or choose another name.",
            url = FH.core.entity_url("note", U.int(known.id)) }, 0)
    end
    local typed, link = take_link(long_text(args.ingredients), need_link(args.link))
    local rest, steps, many = W.pasted(typed)
    typed = rest
    local how, text, items, servings, range = long_text(args.how), "", {}, need_servings(args.servings)
    if many and (not servings or A.text(args.guess) ~= "" and A.text(args.guess) == A.text(args.servings)) then servings = need_servings(many) end
    if steps then how = FH.util.trim(how .. "\n\n" .. steps) end
    if typed ~= "" then text, items = need_ingredients(typed) end
    if link then how = from_link(link) .. (how ~= "" and "\n\n" .. how or "") end
    -- A recipe that is a link says nothing else.
    if how ~= "" then text = (text ~= "" and text .. "\n\n" or "") .. (link and #items == 0 and A.text(args.how, 15000) == "" and not steps and "" or W.HOW .. "\n\n") .. how end
    local meta = { servings = servings, course = course_of(args.meal) }
    for _, key in ipairs(W.MINUTES) do meta[key] = need_minutes(args[key], key) end
    local note = A.create_note(env.tax, "recipe", { name = name, description = text, meta = next(meta) and meta or nil })
    env.written = { id = note.id, name = name, meta = meta }
    local with = FH.memories.keep_with(env, args, "recipe", { note.id })
    local papers, papers_back = W.keep_papers(env, args, note.id)
    local undo, offer = { op = "recipe_undo", id = note.id, now = text, fresh = with and with.undo and with.undo.fresh or nil }, nil
    local written = nil
    local planned = ""
    if A.text(args.dinner) ~= "" and FH.dates.parse(args.week) then
        -- The dinner was only the address of this recipe: now it has a name.
        local back = W.name_dinner(env, args.week, A.text(args.dinner), name)
        written = back and FH.dates.week_start(args.week) or nil
        if back then
            undo = { op = "undo_all", ops = { back, undo } }
            offer = W.add_offer(env, args.week, name)
        end
    elseif (args.day or "") ~= "" then
        -- She typed the link as the dinner of that day.
        local day = A.need_date(args.day)
        local back, was = W.plan_new(env, day, name)
        planned = " It is the dinner on " .. FH.dates.short(day, env.today) .. (was and " instead of " .. was or "") .. "."
        if back then undo = { op = "undo_all", ops = { back, undo } } end
        written = back and FH.dates.week_start(day) or nil
        offer = W.add_offer(env, FH.dates.week_start(day), name)
    end
    -- The week that was written just now has it already.
    W.tie(env, note.id, name, written)
    offer = offer or W.offer_saved(env, args.week, name, note.id)
    -- Its name was on the list in place of what it takes.
    local shops = offer ~= nil and offer.choices ~= nil
    local stand_in = #items > 0 and shops and W.stand_in(env, args.week, name) or nil
    if stand_in then
        undo = { op = "undo_all", ops = { FH.shopping.change(env, { stand_in })[1], undo } }
        planned = planned .. " “" .. stand_in.label .. "” is off the shopping list, for its ingredients can go there now."
    end
    -- A cake is not planned for a dinner, but its ingredients are bought.
    if #items > 0 and W.NO_DINNER[meta.course] and offer and not shops then offer = { label = "Put its ingredients on the list", op = { op = "recipe_shop", id = note.id } } end
    -- There is nothing to put on the list yet.
    if #items == 0 and shops then offer = nil end
    if #items == 0 and link and FH.read.status().link then
        local read = { label = "Read it from its link", op = { op = "dinner_page", week = FH.dates.week_start(env.today), change = note.id, read = "link" } }
        offer = offer and { choices = { read, unpack(offer.choices or { offer }) } } or read
    end
    undo = W.undo_beside(undo, papers_back, W.read_used(env, args.read))
    return {
        message = "Recipe saved: " .. name .. (with and with.text or "") .. (papers and (with and with.text ~= "" and " and " or ", with ") .. papers or "") .. ". " .. (#items > 0 and counted(items) or "No ingredients yet.") .. ((range or many) and servings and " It is for " .. servings .. "." or "") .. (steps and " The steps are under “How to make it”." or "") .. (with and with.after or "") .. planned .. warned(env, name, items, how),
        url = FH.core.entity_url("note", U.int(note.id)), undo = undo, offer = offer, drop = with and with.drop,
    }
end)

-- The text that holds the words of a recipe: that of its first text block, which the host
-- copies to the description, or the description.
local function own_text(note)
    local first
    for _, block in ipairs(type(note.blocks) == "table" and note.blocks or {}) do
        local text = block.type == "text" and type(block.content) == "table" and tostring(block.content.text or "")
        if text and (not first or first.text == "" and text ~= "") then first = { id = block.id, content = block.content, text = text } end
    end
    return first or { text = tostring(note.description or "") }
end

-- All a recipe says, without its addresses.
function W.said_in(note)
    local text = own_text(note).text:gsub("https?://%S+", " ")
    return text
end

-- One recipe with its blocks, and that text.
local function recipe_text(env, id)
    local row = A.entry("note", id, "recipe", env.tax)
    local note = A.must(mah.db.query_notes({ mrql = "id = " .. U.int(row.id), limit = 1, include_blocks = true }))[1]
    if not note then A.fail("That recipe is gone. Reload the page.") end
    note.meta = FH.shopping.meta_of(note)
    return note, own_text(note)
end

local function write_recipe(note, at, text)
    if not at.id then
        A.write("note", note, { description = text })
        return
    end
    if not FH.shopping.host_ok() then A.fail("Mahresources has to be updated before this recipe can be changed here. Open it to change it.") end
    local content = FH.util.copy(at.content)
    content.text = text
    A.must(mah.db.update_note_block(at.id, { content = content }))
end

-- Takes back a recipe that was written above, unless it was changed since.
A.op("recipe_undo", function(args, env)
    local note, at = recipe_text(env, args.id)
    if FH.util.trim(at.text) ~= FH.util.trim(tostring(args.now)) or #(note.blocks or {}) > 0 then
        A.fail("That recipe was changed in the meantime, so it was not undone.")
    end
    -- With the photos that came with it, unless they are used elsewhere by now.
    local drop = FH.memories.only_here(env, A.resource_ids(args.fresh), note.id)
    A.erase("note", note.id)
    return { message = "Removed again" .. (#drop > 0 and (#drop == 1 and ", with its photo" or ", with its photos") or "") .. ".", drop = drop }
end)

-- ---------------------------------------------------------------------------
-- Changing a recipe
-- ---------------------------------------------------------------------------

-- A recipe in the fields of the form that writes one, { name, link, servings, prep_minutes, cook_minutes, meal,
-- ingredients, how }. The link
-- is the line that says where it is from, and stands with `how`; `said` has both. A field
-- is nil where the words do not stand in one piece of its own text: they are changed on the page
-- of the recipe. `place` has the lines of each, `raw` all lines of the text as they are written, and
-- `read` what lines_of says about them. Whatever else the text says is in no field, and stays. Pure.
function W.recipe_parts(note)
    local at, found, _, lines = own_text(note), W.ingredients(note)
    local from = at.id or "description"
    local out = { name = note.name or "", servings = tostring(W.servings(note) or ""), at = at, raw = {}, read = {}, place = {} }
    local meta = FH.shopping.meta_of(note)
    out.meal = meta.course ~= "main" and course_of(meta.course) or W.is_sweet(note) and "other" or "dinner"
    for _, key in ipairs(W.MINUTES) do out[key] = tonumber(meta[key]) and U.int(meta[key]) or "" end
    local all, whole = at.text:gsub("\r\n?", "\n") .. "\n", true
    for line in all:gmatch("(.-)\n") do out.raw[#out.raw + 1] = line end
    for _, line in ipairs(lines) do
        if line.from == from then out.read[line.nth] = line elseif line.kind ~= "blank" then whole = false end
    end
    local typed, place = W.ingredients_typed(note)
    if #found == 0 then
        out.ingredients = ""
    elseif typed and place.from == from then
        out.ingredients, out.place.ingredients = typed, place
    end

    -- How to make it: what stands under a heading that says so, or else behind the ingredients.
    local list, first, head = out.place.ingredients, nil, nil
    for nth, line in ipairs(out.read) do
        if not head and line.kind == "heading" and heading_kind(line.text) == "steps" and not (list and nth >= list.first and nth <= list.last) then head = line end
    end
    if head then first = head.nth + 1 elseif list then first = list.last + 1 elseif #found == 0 and whole then first = 1 end
    if first then
        local last = first - 1
        for nth = first, #out.read do
            local line = out.read[nth]
            if list and nth == list.first or line.kind == "heading" and (heading_kind(line.text) == "ingredients" or line.level < 7 and (not head or line.level <= head.level)) then break end
            if line.kind ~= "blank" then last = nth end
        end
        while first <= last and out.read[first].kind == "blank" do first = first + 1 end
        if head or first <= last then out.place.how = { first = first, last = last, head = head and head.nth } end
        -- In the VM of the host a range that begins behind the last line is that line.
        out.said = first <= last and table.concat(out.raw, "\n", first, last) or ""
        local others = {}
        for nth = first, last do
            local url = not out.link and linked(out.raw[nth])
            if url then out.link = url else others[#others + 1] = out.raw[nth] end
        end
        out.how = out.link and FH.util.trim((table.concat(others, "\n"):gsub("\n%s*\n%s*\n", "\n\n"))) or out.said
    end
    if out.said == "" and not whole then out.how = nil end
    if out.how then out.link = out.link or "" end
    return out
end

-- The lines of the list with what she typed in place of it. A line she left as it was
-- keeps the way it is written, with its links and its bullet.
local function relisted(parts, typed)
    local place, old, out, items = parts.place.ingredients, {}, {}, 0
    local loose = false
    for nth = place.first, place.last do
        local line, raw = parts.read[nth], parts.raw[nth]
        local bullet = line.kind == "bullet" and (raw:match("^%s*[%-%*%+]%s+%[[ xX]?%]%s+") or raw:match("^%s*[%-%*%+]%s+") or raw:match("^%s*\226\128[\147\162]%s*"))
        if line.kind ~= "blank" then
            old[#old + 1] = { raw = raw, text = line.kind == "heading" and line.text:gsub(":$", "") .. ":" or line.text, heading = line.kind == "heading",
                bullet = bullet and bullet:gsub("%[[xX]%]", "[ ]"), before = nth > place.first and parts.read[nth - 1].kind == "blank", after = parts.read[nth + 1] and parts.read[nth + 1].kind == "blank" }
            loose = loose or line.kind == "text"
        end
    end
    local at, gap = 0, false
    local function put(text, before)
        if #out > 0 and (before or gap) and out[#out] ~= "" then out[#out + 1] = "" end
        out[#out + 1], gap = text, false
    end
    local all = typed .. "\n"
    for line in all:gmatch("(.-)\n") do
        line = FH.util.trim(line)
        local same = nil
        for i, entry in ipairs(old) do
            if not same and not entry.kept and line ~= "" and entry.text == line then same, at, entry.kept = entry, i, true end
        end
        if same then
            -- Bare lines beside a bullet would not be read any more.
            put(loose and not same.heading and "- " .. FH.util.trim(same.raw) or same.raw, same.before)
            gap, items = same.heading and same.after or nil, items + (same.heading and 0 or 1)
        end
        for _, new in ipairs(same and {} or typed_lines(line)) do
            if new.group then
                put(new.group .. ":", true)
                gap = true
            else
                local like = nil
                for i, entry in ipairs(old) do if entry.bullet and not entry.kept and i > at then like = like or entry end end
                for _, entry in ipairs(old) do if entry.bullet and entry.kept then like = like or entry end end
                put((like and like.bullet or "- ") .. new.item)
                items = items + 1
            end
        end
    end
    if items == 0 then A.fail("Write at least one ingredient, each on a line of its own.") end
    return table.concat(out, "\n")
end

-- The text of a recipe with other ingredients or another way to make it; nil is as it was.
local function rewritten(parts, typed, how)
    local list, making, new = parts.place.ingredients, parts.place.how, {}
    local out, top, tail = {}, nil, nil
    if typed and list then new[list.first] = { last = list.last, text = relisted(parts, typed) } end
    if typed and not list then top = need_ingredients(typed) end
    if how and making and how == "" then
        local last = making.last
        while (parts.raw[last + 1] or "-"):match("^%s*$") do last = last + 1 end
        new[making.head or making.first] = { last = last }
    elseif how and making then
        -- Under a heading of its own: "- Whisk" would be one more ingredient.
        new[making.first] = { last = making.last, text = (making.head and "" or (W.HOW .. "\n\n")) .. how }
    elseif how and how ~= "" then
        tail = W.HOW .. "\n\n" .. how
    elseif top and making and not making.head then
        new[making.first] = { last = making.last, text = W.HOW .. "\n\n" .. parts.said }
    end
    local nth = 1
    while nth <= #parts.raw + 1 do
        local change = new[nth]
        if change and change.text then out[#out + 1] = change.text end
        -- A heading with nothing below it yet has no line to be replaced.
        if change and change.last >= nth then
            nth = change.last + 1
        else
            out[#out + 1], nth = parts.raw[nth], nth + 1
        end
    end
    local text = FH.util.trim(table.concat(out, "\n"))
    if top then text = top .. (text ~= "" and "\n\n" .. text or "") end
    return text .. (tail and (text ~= "" and "\n\n" or "") .. tail or "")
end

-- Refuses words that would go over newer ones, as the memories do: `was_name` and so on are what
-- the form was opened with. The browser keeps what she typed.
local function not_over_newer(parts, args)
    local newer, any = { form = A.text(args.form) }, false
    for _, key in ipairs({ "name", "link", "servings", "prep_minutes", "cook_minutes", "meal", "ingredients", "how" }) do
        local now, was, mine = FH.util.trim(parts[key] or ""), args["was_" .. key], args[key]
        if mine ~= nil and type(was) == "string" and long_text(was) ~= now and long_text(mine) ~= now then newer[key], any = now, true end
    end
    if not any then return end
    error({
        user = parts.name .. " was changed since you opened it, so yours was not saved. Your words are still in the form.",
        offer = { choices = { { label = "Load the newer one", op = { newer = newer } }, { label = "Save mine anyway", op = { newer = newer, mine = true } } } },
    }, 0)
end

-- Changes a recipe from the form. The browser sends only the fields that she changed.
A.op("recipe_change", function(args, env)
    local note, at = recipe_text(env, args.id)
    local parts = W.recipe_parts(note)
    not_over_newer(parts, args)
    local function given(key)
        local text = args[key] ~= nil and long_text(args[key]) or nil
        if text and text == FH.util.trim(parts[key] or "") then return nil end
        if text and not parts[key] then A.fail("Open this recipe to change that.") end
        return text
    end
    local typed, how, name = given("ingredients"), given("how"), args.name ~= nil and A.text(args.name) or parts.name
    if name == "" then A.fail("What is the dish called?") end
    -- The line of a link she left alone stays as it is written.
    local new = given("link")
    local link, own = new and need_link(new) or nil, not new and parts.link ~= "" and parts.link or nil
    if typed then
        local found
        typed, found = take_link(typed, link)
        link = found ~= own and found or link
        if typed == FH.util.trim(parts.ingredients or "") then typed = nil end
    end
    local steps = nil
    if typed and parts.how then
        local rest, below, many = W.pasted(typed)
        typed, steps = rest, { many = many }
        if below then how = FH.util.trim((how or parts.how) .. "\n\n" .. below) end
    end
    if link and not parts.how then A.fail("Open this recipe to add the link.") end
    if how or new or link then
        how = how or parts.how
        link = link or own
        if link then how = FH.util.trim(from_link(link) .. "\n\n" .. how) end
        if parts.how and how == FH.util.trim(parts.said or "") then how = nil end
    end
    local many = steps and steps.many
    local servings = args.servings ~= nil and (need_servings(args.servings) or A.NONE) or many and (parts.servings or "") == "" and need_servings(many) or nil
    if servings == (tonumber(parts.servings) or A.NONE) then servings = nil end
    local facts = { servings = servings, course = course_of(args.meal, parts.meal) }
    for _, key in ipairs(W.MINUTES) do
        local minutes = args[key] ~= nil and (need_minutes(args[key], key) or A.NONE) or nil
        if minutes ~= (tonumber(parts[key]) or A.NONE) then facts[key] = minutes end
    end
    local photos, there, files = A.resource_ids(args.resource_ids), {}, A.resource_ids(args.file_ids)
    local known = name:lower() ~= parts.name:lower() and W.recipes_named(env.tax, { name })[name:lower()]
    if known and known.id ~= note.id then
        error({ user = "There is a recipe called " .. known.name .. " already. Choose another name.", url = FH.core.entity_url("note", U.int(known.id)) }, 0)
    end
    local text = (typed or how) and rewritten(parts, typed, how) or at.text
    if name == parts.name and text == at.text and next(facts) == nil and #photos + #files == 0 then return { message = "Nothing to change." } end
    local undo = { op = "recipe_back", id = note.id }
    for _, row in ipairs(#photos > 0 and FH.memories.held("note", note.id) or {}) do there[row.id] = true end
    local with = FH.memories.keep_with(env, args, "recipe", { note.id })
    if with and with.undo then
        undo.photos, undo.fresh = {}, with.undo.fresh
        for _, id in ipairs(photos) do if not there[id] then undo.photos[#undo.photos + 1] = id end end
    end
    if next(facts) then undo.facts = A.set_meta("note", note, facts) end
    if text ~= at.text then
        write_recipe(note, at, text)
        undo.text = { was = at.text, now = text }
    end
    if name ~= parts.name then
        W.tie(env, note.id, parts.name)
        A.write("note", note, { name = name })
        undo.name = { was = parts.name, now = name }
    end
    local papers, papers_back = W.keep_papers(env, args, note.id)
    local back = W.undo_beside(undo, papers_back, W.read_used(env, args.read))
    local items = W.ingredients({ description = text })
    -- What is planned with it may lack something now, which the page finds once this is saved.
    local on, monday = nil, nil
    if typed or servings then on, monday = W.planned_on(env, note.id) end
    local offer = on and { label = "Check what is missing", op = { op = "dinner_page", week = monday, shop = true } } or nil
    -- She came from the list of what several recipes need, and her ticks are there still.
    if args.needs then offer = { label = "Back to the shopping list", op = { op = "recipes_need", needs = args.needs, got = args.got } } end
    return {
        offer = offer,
        message = (undo.name and parts.name .. " is called " .. name .. " now" or name .. " saved") .. (with and with.text or "") .. (papers and (with and with.text ~= "" and " and " or ", with ") .. papers or "") .. "."
            .. (servings and servings ~= A.NONE and " It is for " .. servings .. "." or "") .. (with and with.after or "") .. (typed and " " .. counted(items) or "") .. ((typed or undo.name or args.how) and warned(env, name, items, args.how and A.text(args.how, 15000) or nil) or "")
            .. (on and " It is planned for " .. on .. "." or ""),
        url = FH.core.entity_url("note", U.int(note.id)), undo = back, drop = with and with.drop,
        -- She came from its page to change it.
        url_text = tostring(args.form):find("^recipe%-") and "Back to the recipe" or nil,
    }
end)

-- Its undo, unless somebody has changed the same since.
A.op("recipe_back", function(args, env)
    local note, at = recipe_text(env, args.id)
    local function back(key, now)
        local change = type(args[key]) == "table" and args[key] or nil
        if not change then return nil end
        if type(change.was) ~= "string" or FH.util.trim(tostring(change.now)) ~= FH.util.trim(now) then A.fail("That recipe was changed in the meantime, so it was not undone.") end
        return change.was
    end
    local text, name = back("text", at.text), back("name", note.name or "")
    if text then write_recipe(note, at, text) end
    if name then A.write("note", note, { name = name }) end
    if type(args.facts) == "table" then A.OPS.restore({ kind = "note", id = note.id, set = args.facts.set, unset = args.facts.unset, now = args.facts.now }, env) end
    local photos = A.resource_ids(args.photos)
    local drop = FH.memories.only_here(env, A.resource_ids(args.fresh), note.id)
    if #photos > 0 then A.must(mah.db.remove_resources_from_note(note.id, photos)) end
    return { message = "Undone.", drop = drop }
end)

-- The photos of a recipe whose ingredients nobody has typed yet, large enough to be read: they stand
-- above the field they are typed into, and first on its page. "" when there are none.
W.PHOTOS_SHOWN = 4
function W.recipe_photos(id, name)
    local out, esc = {}, FH.util.esc
    for _, row in ipairs(FH.memories.held("note", id)) do
        if tostring(row.contentType):find("^image/") and #out < W.PHOTOS_SHOWN then
            local at = U.int(row.id) .. "&amp;v=" .. esc(row.hash or "")
            out[#out + 1] = '<a href="/v1/resource/view?id=' .. at .. '" data-lightbox-item data-resource-id="' .. U.int(row.id) .. '" data-content-type="' .. esc(row.contentType)
                .. '" data-resource-hash="' .. esc(row.hash or "") .. '" data-resource-name="' .. esc(name) .. '"><img src="/v1/resource/preview?id=' .. at:gsub("&amp;v=", "&amp;height=1000&amp;v=", 1)
                .. '" alt="Photo of ' .. esc(name) .. (#out > 0 and ", " .. #out + 1 or "") .. '" style="display:block;max-width:100%;max-height:70vh;border-radius:.375rem"></a>'
        end
    end
    -- The page of a recipe has not the styles of the hub.
    return #out > 0 and '<div style="display:grid;gap:.5rem;margin:.75rem 0">' .. table.concat(out) .. "</div>" or ""
end

-- ---------------------------------------------------------------------------
-- One shopping line per ingredient
-- ---------------------------------------------------------------------------

local UNITS = {}
for word in ([[g kg mg ml cl dl l el tl tbsp tsp cup cups tin tins can cans jar jars pack packs packet packets
    pinch pinches clove cloves slice slices bunch bunches piece pieces stick sticks handful handfuls tablespoon
    tablespoons teaspoon teaspoons litre litres liter liters gram grams oz lb lbs bag bags bottle bottles head heads
    ball balls block blocks tub tubs punnet punnets box boxes carton cartons sachet sachets tube tubes bulb bulbs sprig sprigs stalk stalks knob knobs splash dash drizzle glug
    kugel kugeln beutel stange stangen zweig zweige knolle knollen dose dosen prise prisen zehe zehen packung packungen becher bund glas scheibe scheiben]]):gmatch("%S+") do
    UNITS[word] = true
end
function W.is_unit(word) return UNITS[word:lower()] == true end
local A_BIT = { knob = true, splash = true, dash = true, drizzle = true, glug = true, pinch = true, handful = true, clove = true }
local TIN = { tin = true, tins = true, can = true, cans = true, dose = true, dosen = true }
local FRACTION = { ["\194\188"] = true, ["\194\189"] = true, ["\194\190"] = true, ["\226\133\147"] = true, ["\226\133\148"] = true }

local ENDS_IN_I = { zucchinis = true, kiwis = true, chillis = true, paninis = true, salamis = true }
local function singular(word)
    if ENDS_IN_I[word:lower()] then return word:sub(1, -2) end
    if word:lower() == "chillies" or word:lower() == "chilies" then return word:sub(1, -3) end
    if #word < 4 or word:match("[siu]s$") then return word end
    if word:match("ies$") then return (word:gsub("ies$", "y")) end
    if word:match("[osx]es$") or word:match("[cs]hes$") then return (word:gsub("es$", "")) end
    return (word:gsub("s$", ""))
end
-- Without the second value of a gsub, so that it can be a replacement itself.
function W.singular(word) return singular(word) end
function W.plural(name) return name:gsub("(%S+)$", singular) ~= name end

-- Things that are counted, whose plural is no riddle: { onion = "onions" }.
local COUNTED = {}
for word in ("onion carrot egg pepper leek apple banana lemon lime orange cucumber courgette aubergine mushroom avocado shallot parsnip turnip beetroot pear peach plum "
    .. "tortilla wrap roll bun sausage burger steak fillet lettuce cabbage cauliflower radish"):gmatch("%S+") do COUNTED[word] = word .. "s" end
COUNTED.potato, COUNTED.tomato, COUNTED.mango, COUNTED.radish = "potatoes", "tomatoes", "mangoes", "radishes"

-- "red onions" for "red onion", and nil for a word it does not know.
function W.several(name)
    local before, last = name:match("^(.-)(%S+)$")
    return last and COUNTED[last] and before .. COUNTED[last]
end

-- "tin" or "tins of" as it stands behind that many.
function W.unit_for(n, unit)
    local word, rest = unit:match("^(%a+)(.*)$")
    if not word then return unit end
    local one = singular(word)
    if n == 1 then return (UNITS[one:lower()] and one or word) .. rest end
    for _, ending in ipairs(n > 1 and { "s", "es" } or {}) do
        if UNITS[word:lower() .. ending] then return word .. ending .. rest end
    end
    return unit
end

local PREP = { "chopped", "diced", "sliced", "minced", "grated", "peeled", "crushed", "finely", "roughly", "to taste", "boiled", "cooked", "cubed", "melted", "softened", "beaten", "drained", "rinsed", "trimmed",
    "optional", "cut into", "cut in ", "to serve", "for serving", "to garnish", "for garnish", "for decoration", "halved", "quartered", "deseeded", "shredded", "torn", "crumbled", "mashed", "thawed", "toasted", "washed", "juiced", "zested",
    "plus extra", "at room temperature", "gehackt", "zum servieren", "zum garnieren", "halbiert", "in streifen", "in scheiben", "gew\195\188rfelt", "geschnitten", "gerieben" }

-- An amount behind the name: "500g", "3 kg", "x2", "2x". Not milligrams, which say how
-- strong a medicine is. A bare number, "eggs 6", counts when it is small and stands behind an
-- ordinary word: not in "vitamin B 12", "WD 40", "flour type 405". Returns the name, the
-- number and the unit, or nil.
local BELONGS = {}
for word in ("type typ no nr number size grade factor faktor spf stage step stufe phase pre level part vol omega vitamin formula gr\195\182\195\159e"):gmatch("%S+") do
    BELONGS[word] = true
end
function W.bare_number(text)
    local name, n = text:match("^(.-%a.-),?%s+(%d%d?)$")
    local word = name and name:match("([%a\128-\255]+)$")
    if not word or #word < 3 or #word == 3 and word == word:upper() or BELONGS[word:lower()] or tonumber(n) < 1 or tonumber(n) > 24 then return nil end
    return name, n
end
local function amount_behind(text)
    local name, word = text:match("^(.-%a.-),?%s+(%S+)$")
    if not name then return nil end
    local times = word:match("^[xX](%d+)$") or word:match("^(%d+)[xX]$")
    if times then return name, times end
    local number, unit = word:match("^(%d[%d%.,/]*)(%a+)$")
    if not number and W.bare_number(text) then return W.bare_number(text) end
    if not number then
        local front, before = name:match("^(.-%a.-),?%s+(%S+)$")
        if not front then return nil end
        if before:lower() == "x" and word:match("^%d+$") then return front, word end
        number = (FRACTION[before] or before:match("^%d[%d%.,/%-]*$")) and before or nil
        name, unit = front, word:match("^%a+$")
    end
    if number and unit and UNITS[unit:lower()] and unit:lower() ~= "mg" then return name, number, unit end
end

-- Tomatoes from a tin are not the ones from the scales: they are bought, counted and found
-- apart, and so are frozen and dried things where she says so. "2 tins of tomatoes", "tinned
-- tomatoes" and "tomatoes (tinned)" are one thing. Chickpeas are chickpeas either way: only what
-- can be fresh makes a difference. Sets out.state, out.key, and out.plain, what the thing is
-- called without its amount.
local STATE = { tinned = "tinned", canned = "tinned", frozen = "frozen", tk = "frozen", gefroren = "frozen", gefrorene = "frozen", ["tiefgek\195\188hlt"] = "frozen",
    ["tiefgek\195\188hlte"] = "frozen", dried = "dried", getrocknet = "dried", getrocknete = "dried" }
local function set_key(out, remark)
    local tin, name = out.unit and TIN[out.unit:lower():match("^%a+")], out.name
    for _, amount in ipairs(out.front) do tin = tin or TIN[amount:lower():match("%a*$")] end
    out.plain = name
    if tin then out.plain = (out.unit or ""):lower():find("^dose") and "Dosen" .. name:lower() or "tinned " .. name end
    -- "Tins of tomatoes", "Dosentomaten".
    local lower = name:lower()
    local inside = lower:match("^tins?%s+of%s+(.+)$") or lower:match("^cans?%s+of%s+(.+)$") or lower:match("^a%s+tin%s+of%s+(.+)$")
        or lower:match("^a%s+can%s+of%s+(.+)$") or lower:match("^dosen?%s+(.+)$") or lower:match("^dosen(%a%a%a+)$")
    local bare = (inside or lower):gsub("[%a\128-\255]+", function(word)
        if not STATE[word] or word == lower then return nil end
        out.state = out.state or STATE[word]
        return ""
    end)
    if remark and STATE[remark] then out.state, out.remarked = out.state or STATE[remark], true end
    bare = FH.util.trim((bare:gsub("%s+", " "):gsub("^[%s,]+", ""):gsub("[%s,]+$", "")))
    -- "1 large onion" is an onion, as the "3 onions" of another recipe are.
    bare = bare:gsub("^large%s+(%S)", "%1"):gsub("^medium%-?s?i?z?e?d?%s+(%S)", "%1"):gsub("^small%s+(%S)", "%1")
    if tin or inside then out.state = "tinned" end
    if out.state == "tinned" and not FH.shelves.fresh(bare) then
        -- No difference: "tinned chickpeas".
        out.state = nil
        if tin then out.plain = name end
    end
    out.key = (out.state and (out.state .. " ") or "") .. bare:gsub("(%S+)$", singular)
end

-- Also reads what W.combine writes: "2 × onion", "flour (200 g + 2 tbsp)", "200 g and 4
-- carrots" and "3 onions and some more".
-- "2 tins of tomatoes" as { amount = "2", unit = "tins of", name = "tomatoes", key }.
-- `front` has the amounts before an "and", in words. See set_key for `state` and `plain`.
function W.split_amount(text)
    -- "2–3 cloves" with a dash is "2-3 cloves".
    text = text:gsub("^(%d+)%s*\226\128\147%s*(%d)", "%1-%2")
    local remark = text:lower():match("%s%(([^()]*)%)$")
    -- "(chopped)" is what becomes of it at home.
    if remark and preparation(remark) then remark = nil end
    local rest, amount, front = text:gsub("%s+%([^()]*%)$", ""):gsub("%s+and some more$", ""), {}, {}
    while true do
        local head, tail = rest:match("^(%d[^%a]*%a*) and ([%d\194\226].*)$")
        local unit = head and head:match("%a*$")
        if not head or unit ~= "" and not UNITS[unit:lower()] then break end
        front[#front + 1], rest = head, tail
    end
    -- "200 g/7 oz butter" says it twice.
    rest = rest:gsub("^(%d[%d%.,]*%s*k?[gG])%s*/%s*%d[^/%a]*%a+%s+", "%1 "):gsub("^(%d[%d%.,]*%s*[mcd]?[lL])%s*/%s*%d[^/%a]*%a+%s+", "%1 ")
    -- "1 tin (400 g) chopped tomatoes" is a tin.
    rest = rest:gsub("^(%d+%s+)(%a+)%s+%(%d+%s*m?[gGlL]%)%s+", function(n, unit) return TIN[unit:lower()] and (n .. unit .. " ") or nil end)
    -- The juice of a lemon is a lemon in the shop.
    for _, part in ipairs({ "juice", "zest" }) do
        local whole = rest:lower():match("^" .. part .. " of ()") or rest:lower():match("^juice and zest of ()") or rest:lower():match("^zest and juice of ()")
        if whole then rest = rest:sub(whole):gsub("^an?%s", "1 ") end
    end
    for _, word in ipairs({ "heaped", "level", "rounded", "scant", "generous" }) do rest = rest:gsub("^([%d%./\194-\195\226\128-\191]+)%s+" .. word .. "%s+", "%1 ") end
    -- "A knob of butter" is an amount, and "3 garlic cloves" are three cloves of garlic.
    rest = rest:gsub("^[aA]n?%s+(%a+)%s+of%s+", function(unit) return A_BIT[unit:lower()] and ("1 " .. unit .. " of ") or nil end)
    local many, behind = rest:lower():match("^([^%a]*)garlic%s+cloves?()")
    if many and not rest:sub(behind):find("^%a") then rest = many .. (many:find("%S") and "cloves of " or "") .. "garlic" .. rest:sub(behind) end
    rest = rest:gsub("^(%d+) and a half%s", "%1.5 "):gsub("^([%d%.,]+)%s*\195\151%s+", "%1 "):gsub("^(%d+)%s*[xX]%s+", "%1 ")
    -- "2 x 400 g tins of tomatoes" are two tins, and "400 g tin of tomatoes" is one.
    rest = rest:gsub("^(%d+)%s+%d+%s*m?[gGlL]%s+(%a+%s)", function(n, unit) return TIN[unit:lower():sub(1, -2)] and (n .. " " .. unit) or nil end)
    rest = rest:gsub("^%d+%s*m?[gGlL]%s+(%a+%s)", function(unit) return TIN[unit:lower():sub(1, -2)] and ("1 " .. unit) or nil end)
    while true do
        local word, after = rest:match("^(%S+)%s+(.+)$")
        if not word then break end
        local number, stuck = word:match("^([%d%.,/%-]*%d)(%a*)$")
        if number and (stuck == "" or UNITS[stuck:lower()]) then
            amount[#amount + 1] = number
            rest = stuck ~= "" and (stuck .. " " .. after) or after
        elseif FRACTION[word] or word:match("^%d+[\194\226][\128-\191]+$") then
            amount[#amount + 1], rest = word, after
        else
            break
        end
    end
    if #amount == 0 then
        local name, number, unit = amount_behind(rest)
        if name then amount[1], rest = number, (unit and (unit .. " ") or "") .. name end
    end
    local out = { amount = #amount > 0 and table.concat(amount, " ") or nil, name = rest, front = front }
    local unit, name = rest:match("^(%a+)%.?%s+(.+)$")
    if out.amount and unit and UNITS[unit:lower()] then
        local of = name:match("^of%s+(.+)$")
        out.unit, out.name = unit .. (of and " of" or ""), of or name
    end
    local head, tail = out.name:match("^(.-),%s*(.+)$")
    for _, word in ipairs(tail and PREP or {}) do
        if tail:lower():find(word, 1, true) then
            out.name, out.tail = head, tail
            break
        end
    end
    set_key(out, remark)
    return out
end

-- recipes: { { name, items = { "1 onion", ... } } }. Returns { { text, from = { names } } }
-- in the order met. An ingredient two dishes share is one line with every amount: "500 g
-- flour" where they add up, "200 g and 4 carrots" where they do not. Pure.
function W.combine(recipes)
    local Q, out, seen = FH.amounts, {}, {}
    for _, recipe in ipairs(recipes) do
        for _, item in ipairs(recipe.items) do
            local q = Q.read(item)
            local line = seen[q.key]
            if not line then
                line = { key = q.key, from = {}, text = item }
                seen[q.key], out[#out + 1] = line, line
            else
                line.text = nil
            end
            line.q = line.q and Q.sum(line.q, q) or q
            line.bare = line.bare or #q.parts == 0
            if not FH.util.contains(line.from, recipe.name) then line.from[#line.from + 1] = recipe.name end
        end
    end
    for _, line in ipairs(out) do
        -- One recipe says how much and the other does not: neither is lost.
        line.text = line.text or line.q.label .. (line.bare and #line.q.parts > 0 and " and some more" or "")
        line.q, line.bare = nil, nil
    end
    return out
end

-- ---------------------------------------------------------------------------
-- The recipe a dish may be meant for
-- ---------------------------------------------------------------------------

-- How many letters two words are apart.
function W.apart(a, b)
    local n, m = #a, #b
    local before, row = nil, {}
    for j = 0, m do row[j] = j end
    for i = 1, n do
        local new = { [0] = i }
        for j = 1, m do
            local same = a:byte(i) == b:byte(j)
            new[j] = math.min(row[j] + 1, new[j - 1] + 1, row[j - 1] + (same and 0 or 1))
            -- Two letters that changed places.
            if i > 1 and j > 1 and a:byte(i) == b:byte(j - 1) and a:byte(i - 1) == b:byte(j) then new[j] = math.min(new[j], before[j - 2] + 1) end
        end
        before, row = row, new
    end
    return row[m]
end
-- Whether two words are one but for a slip: one letter, or two in a long word.
local function slip(a, b, least)
    local n, m = #a, #b
    local most = math.min(n, m) >= 8 and 2 or 1
    if math.min(n, m) < (least or 4) or math.abs(n - m) > most or a:sub(1, 1) ~= b:sub(1, 1) then return false end
    return W.apart(a, b) <= most
end
W.slip = slip

-- The recipes a dish may be meant for: those whose name has all of its words, "pasta" in
-- "Pasta with tomato sauce", or else all of them but for a slip, or else those named in full
-- in it, as "Lentil soup" is in "Grandma's lentil soup". Pure.
local SMALL = { with = true, ["and"] = true, the = true, a = true, some = true, of = true }
function W.near(dish, recipes)
    local words, exact, close, within = {}, {}, {}, {}
    for _, word in ipairs(W.stems(dish)) do if not SMALL[word] and #word > 2 then words[#words + 1] = word end end
    if #words == 0 then return exact end
    for _, row in ipairs(recipes) do
        local have, all, almost = W.stems(row.name or ""), true, true
        for _, word in ipairs(words) do
            local slipped = false
            if not FH.util.contains(have, word) then
                all = false
                for _, other in ipairs(almost and #exact == 0 and have or {}) do slipped = slipped or slip(word, other, #words > 1 and 3 or nil) end
                almost = almost and slipped or false
            end
        end
        local named, inside = 0, true
        for _, word in ipairs(have) do
            if not SMALL[word] then named, inside = named + 1, inside and FH.util.contains(words, word) or false end
        end
        if all then exact[#exact + 1] = row elseif almost then close[#close + 1] = row elseif inside and named > 1 then within[#within + 1] = row end
    end
    if #exact + #close + #within > 0 or #words > 1 then return #exact > 0 and exact or #close > 0 and close or within end
    -- "Pas", where one recipe alone begins so.
    local begun = {}
    for _, row in ipairs(recipes) do
        if (row.name or ""):lower():sub(1, #words[1]) == words[1] then begun[#begun + 1] = row end
    end
    return #begun == 1 and begun or within
end

-- Whom a dinner may not agree with, from its name and its ingredients.
function W.dish_hints(env, dish, items)
    return W.allergy_html(env, W.texts(dish, items[dish:lower()], (items[dish:lower()] or {}).said))
end
