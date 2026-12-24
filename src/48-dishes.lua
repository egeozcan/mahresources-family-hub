-- What the words of a dinner mean: "Lentil soup and bread" is the recipe Lentil soup, and
-- bread to buy. The plan keeps only her words; this reads them again wherever they are
-- shown, so a dinner that is moved, swapped or undone needs nothing beside them.
--
--   FH.week.spans(dish)                  the names a recipe in it could have
--   FH.week.read_dish(dish, known)       the recipes in it, and the rest
--   FH.week.cooked(dish, had)            false for leftovers and eating out
--   FH.week.for_people(dish)             "Lentil soup" and 8 of "Lentil soup for 8"
--   FH.week.meant(dish, read, recipes)   the recipes it may have been meant for
--   FH.week.other_dishes(dinners, known) what was had without a recipe, to be offered again
--
-- All of this is pure.

FH.week = FH.week or {}
local W = FH.week

local JOINS = {}
for word in ("and with plus und mit dazu w/ + & /"):gmatch("%S+") do JOINS[word] = true end
local WITH = { with = true, mit = true, ["w/"] = true, dazu = true }

-- "2x lentil soup", "Lentil soup x2" and "Lentil soup (double)" are the soup, twice. Returns how many letters of a
-- part stand before and behind its name, and how often it is meant.
local DOUBLE = { double = 2, doubled = 2, twice = 2, doppelt = 2, triple = 3, tripled = 3 }
local function times(text)
    local n, before = text:match("^([2-9])%s*[xX]%s+()%S")
    if not n then n, before = text:match("^([2-9])%s*\195\151%s*()%S") end
    if n then return before - 1, 0, tonumber(n) end
    -- The bracket behind it is cut off already.
    local name, word = text:match("^(.-%S)%s*%(([%w\195\151]+)$")
    if not name then
        -- "Chili con carne x2"
        name, n = text:match("^(.-%S)%s+[xX]%s?([2-9])$")
        if not n then name, n = text:match("^(.-%S)%s+([2-9])%s?[xX]$") end
        if n then return 0, #text - #name, tonumber(n) end
    end
    word = (word or ""):lower()
    n = DOUBLE[word] or tonumber((word:match("^([2-9])x$") or word:match("^x([2-9])$")))
    if n then return 0, #text - #name, n end
    return 0, 0, nil
end

-- "Potato pancakes for 8", "(for eight people)" and "für 8 Personen": the dish without that, and how
-- many eat it. "For Theo" and "for 2 days" say something else: the dish as it is, and nil.
local EATERS, EIGHT = { [""] = true }, {}
for word in ("people persons person guests adults of_us personen leute"):gmatch("%S+") do EATERS[word:gsub("_", " ")] = true end
for i, word in ipairs({ "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve" }) do EIGHT[word] = i end
-- "Fish curry (Jonas cooks)": who sees to it is no part of the dish.
local function remark(dish) return dish:match("()%s*%([^%(%)]*%s[cC]ooks?[%s%.!]*%)[%s%.!]*$") end
function W.for_people(dish)
    local at = remark(dish)
    if at and at > 1 then dish = dish:sub(1, at - 1) end
    for _, word in ipairs({ "[fF][oO][rR]", "[fF]\195\188r" }) do
        local bare, many = dish:match("^(.*%S)%s+%(?" .. word .. "%s+([^%(%)]-)[%s%)%.!]*$")
        local first, rest = (many or ""):lower():match("^(%w+)%s*(.*)$")
        local n = first and EATERS[rest] and (EIGHT[first] or tonumber((first:match("^%d%d?$"))))
        if n and n > 0 then return bare, n end
    end
    return dish, nil
end

-- The parts of a dish between the words and signs that join them, as { text, from, to, with, times, eaters, full },
-- `with` telling one that stands behind that very word, and `full` with what `times` was read from. "Soup
-- and pancakes for 8" are both for 8.
-- "Mac and cheese" is one part, and so is "1/2 chicken".
function W.pieces(dish)
    local mask, words = dish, {}
    local at = remark(dish)
    if at and at > 1 then mask = dish:sub(1, at - 1) .. ("\1"):rep(#dish - at + 1) end
    for from, word, to in dish:gmatch("()(%S+)()") do words[#words + 1] = { from, word, to - 1 } end
    for i, w in ipairs(words) do
        -- Also "(with bread)".
        local join = i > 1 and JOINS[(w[2]:lower():gsub("^%(", ""))]
        if join and words[i + 1] and w[2]:lower() == "and" then
            join = #FH.capture.items(words[i - 1][2] .. " and " .. words[i + 1][2]) > 1
        end
        if join then mask = mask:sub(1, w[1] - 1) .. ("\1"):rep(#w[2]) .. mask:sub(w[3] + 1) end
    end
    mask = mask:gsub("(%d)([,/])(%d)", "%1\2%3"):gsub("[,;+&/]", "\1")
    local out = {}
    for from, text, to in mask:gmatch("()([^\1]+)()") do
        local before, after = #text:match("^[%s%(%)]*"), #text:match("[%s%(%)%.!]*$")
        if before < #text then
            local first, last = from + before, to - 1 - after
            local said, eaters = W.for_people(dish:sub(first, last))
            last = eaters and first + #said - 1 or last
            local ahead, behind, n = times(said)
            out[#out + 1] = { from = first + ahead, to = last - behind, text = dish:sub(first + ahead, last - behind), times = n, eaters = eaters, full = said,
                with = WITH[(dish:sub(1, from + before - 1):lower():match("([^%s%(]+)[%s%(]*$"))] or false }
        end
    end
    local all = out[1] and out[#out].eaters
    for _, piece in ipairs(all and out or {}) do piece.eaters = piece.eaters or all end
    -- A dish that is bought as it is stands on the list with its number: "pizza for 8".
    if all and #out == 1 then out[1].full = dish:sub(out[1].from):gsub("[%s%.!]+$", "") end
    return out
end

W.PIECES_MAX = 6

-- Every name a recipe in this dish could have: its parts, and neighbours together, because
-- a recipe may be called "Pasta with tomato sauce".
function W.spans(dish)
    local pieces, out = W.pieces(dish), { dish }
    for i = 1, math.min(#pieces, W.PIECES_MAX) do
        for j = i, math.min(#pieces, W.PIECES_MAX) do
            local text = dish:sub(pieces[i].from, pieces[j].to)
            if text ~= dish then out[#out + 1] = text end
        end
    end
    return out
end

-- Dinners that nobody writes a recipe for, nor shops for.
local NOT_COOKED = {}
for word in ("takeaway takeout take-away out restaurant delivery delivered ordered canteen barbecue nothing none "
    .. "invited lieferdienst bestellt eingeladen"):gmatch("%S+") do
    NOT_COOKED[word] = true
end
-- "Lentil soup" of "Lentil soup from Sunday", "leftover lentil soup" and "rest of the lentil soup",
-- "" of "Leftovers", and nil for a dish that is not made of what is left.
local DAYS = { yesterday = true }
for _, name in ipairs(FH.dates.WEEKDAYS) do DAYS[name], DAYS[name:sub(1, 3)] = true, true end
function W.rest_of(dish)
    local text = FH.util.trim(dish:gsub("[%.!]+%s*$", ""))
    local before, day = (" " .. text):gsub("(%s[fF]rom%s+)last%s+", "%1"):match("^(.-)%s[fF]rom%s+(%S+)$")
    before = DAYS[(day or ""):lower()] and FH.util.trim(before) or nil
    text = before or text
    local lower, of = text:lower(), nil
    if lower == "leftover" or lower == "leftovers" or lower == "rest" or lower == "reste" or lower == "the rest" or lower:find("^leftovers%s+from%s") or lower:find("^leftovers[%s,]+and%s")
        or lower:find("^leftovers%s+with%s") or lower:find("^leftovers%s+or%s") or lower:find("^leftovers%s*[,&/+]") then return "" end
    for _, head in ipairs({ "^leftovers?%s+()", "^the%s+rest%s+of%s+()", "^rest%s+of%s+()", "^reste?%s+vo[nm]%s+()" }) do of = of or lower:match(head) end
    if of then return (text:sub(of):gsub("^[tT]he%s+", "")) end
    local to = lower:match("()%s*%(?leftovers?%)?$")
    return to and to > 1 and (text:sub(1, to - 1):gsub("[%s,]+$", "")) or before
end

-- `had` are the dinners of the seven days before: "Beef stew from Sunday" needs nothing when beef
-- stew was one of them. "Beef stew and the good gravy from Sunday" is a dish when it was not.
function W.cooked(dish, had)
    if (remark(dish) or 0) > 1 then dish = dish:sub(1, remark(dish) - 1) end
    local rest = W.rest_of(dish)
    if rest then
        local words = W.stems(rest)
        -- Whoever writes "leftover" has it in the fridge; "from Sunday" may be how it is made.
        if #words == 0 or dish:lower():find("leftover") then return false end
        for _, other in ipairs(had or {}) do
            local have, all = W.stems(other), true
            for _, word in ipairs(words) do all = all and FH.util.contains(have, word) or false end
            if all then return false end
        end
        dish = rest
    end
    local lower = " " .. dish:lower() .. " "
    lower = lower:gsub("%sout of%s", " "):gsub("take away", "takeaway")
    for word in lower:gmatch("[%a%-]+") do if NOT_COOKED[word] then return false end end
    -- "Pizza from Luigi", "Lena cooks", "Lena and Theo cook": somebody else sees to it.
    local said = " " .. dish
    -- "Grandma's slow braised beef with dumplings and gravy from Thuringia" is a long name.
    local before = said:match("^(.-)%sfrom%s+%u") or said:match("^(.-)%sfrom%s+\195[\128-\158]") or said:match("^(.-)%sfrom%s+the%s+%u")
    if before and select(2, before:gsub("%S+", "")) < 6 or lower:find("%S%s+cooks?[%s%.!]*$") then return false end
    -- "Pizza at Helga's", "at Grandma's", "Helga's".
    return lower:find("%a") ~= nil and not lower:find(" at ", 1, true) and not lower:find("^%s%S+'s%s$") and not lower:find("^%s%S+\226\128\153s%s$")
end

-- The dinners of the seven days before one.
function W.had_before(dinners, iso)
    local out = {}
    for i = 1, 7 do out[#out + 1] = dinners[FH.dates.add(iso, -i)] end
    return out
end

-- "Lentil soup with Helga" and "with friends" say who eats it.
local COMPANY, CROWD = {}, {}
for word in ("friends guests visitors family everyone everybody us me kids children grandma grandpa the some my our"):gmatch("%S+") do COMPANY[word] = true end
for word in ("friends guests visitors parents grandparents family neighbours neighbors kids children colleagues cousins "
    .. "freunden eltern großeltern familie nachbarn kindern kollegen"):gmatch("%S+") do CROWD[word] = true end
-- Behind "with" one word is enough, as in "Jonas's parents" and "the neighbours from upstairs",
-- and so is a name: "the Müllers", "Ben's mother".
local function company(text, people, with)
    local all, any = true, text:find("^the%s+%u") or text:find("^the%s+\195[\128-\158]") or text:find("^%u%S*'s?%s") or text:find("^%u%S*\226\128\153s?%s")
    for word in text:lower():gmatch("%S+") do
        word = word:gsub("[%.!%?]+$", "")
        local whose = word:gsub("'s?$", ""):gsub("\226\128\153s?$", "")
        local known = false
        for _, p in ipairs(people or {}) do known = known or p.short and (p.short:lower() == word or with and p.short:lower() == whose) or false end
        any = any or known or CROWD[word] or COMPANY[whose] and whose ~= word or false
        all = all and (known or COMPANY[word]) or false
    end
    return all or with and any and true or false
end

-- A dinner that is the address of a recipe: that address, where it is, and the other words.
function W.link_of(dish)
    local from, to = tostring(dish):find("https?://[^%s<>\"]+")
    if not from then
        -- "www.example.org/satay", as a word of its own.
        from, to = (" " .. tostring(dish)):find("%swww%.[^%s<>\"]+%.[^%s<>\"]+")
        to = to and to - 1 or nil
    end
    if not from then return nil end
    local url = dish:sub(from, to)
    if not url:find("^https?://") then url = "https://" .. url end
    local host = url:match("^https?://([^/?#]+)")
    if not host then return nil end
    return url, (host:gsub("^www%.", "")), FH.util.trim((dish:sub(1, from - 1) .. " " .. dish:sub(to + 1)):gsub("%s+", " "))
end

-- "Chicken tikka masala" of ".../recipes/chicken-tikka-masala-8812.html", or "" where the address has
-- no words for it.
function W.name_in_link(url)
    local last = tostring(url):gsub("[?#].*$", ""):gsub("/+$", ""):match("^https?://[^/]+/.-([^/]+)$") or ""
    if last:find("%%") then return "" end
    local words = {}
    for word in last:gsub("%.%a+$", ""):gmatch("[^%-_+]+") do
        word = word:gsub("[^%w\128-\255']+", "")
        local lower = word:lower()
        if #word > 0 and not word:find("%d") and lower ~= "recipe" and lower ~= "recipes" and lower ~= "rezept" and #words < 10 then words[#words + 1] = lower end
    end
    local name = table.concat(words, " ")
    return (#words > 1 or #name > 3) and name:find("%a%a%a") and name:sub(1, 1):upper() .. name:sub(2) or ""
end

-- What there is to buy in the words of a dish, one thing per part.
function W.things(text, people)
    local out, along = {}, false
    for _, piece in ipairs(W.pieces(text)) do
        -- "With Jonas's parents and the Müllers", but not in "with potatoes and Ben's ketchup".
        along = piece.with or along
        local eats = company(piece.full, people, along)
        along = along and eats or false
        local thing = piece.full:gsub("^[sS]ome%s+", ""):gsub("^[aA]n?%s+", "")
        if thing:find("%(") and not thing:find("%)") then thing = thing .. ")" end
        if W.cooked(thing) and not W.rest_of(thing) and not eats and not W.link_of(thing) then out[#out + 1] = thing end
        -- "Oven-baked potato and leek gratin with extra cheese": one dish that is described,
        -- and no list of things.
        if not eats and select(2, thing:gsub("%S+", "")) > 4 then return { text } end
    end
    return out
end

-- The words as they stand in the middle of a sentence or on the list: "Fish fingers" is
-- "fish fingers", while "Pizza Margherita" and "Fischstäbchen" keep their capital.
function W.in_words(dish)
    return (dish:gsub("^(%u)(%l+%s+%l)", function(first, rest) return first:lower() .. rest end))
end

-- `known.recipes` are recipes by lower-case name, `known.ready` the names of dishes that are
-- bought as they are, `known.nothing` of those that need nothing, and `known.people` who may come
-- along. Returns
--   known   whether there is a recipe in it, or it is bought ready made, or needs nothing
--   rows    its recipes, `times`, { [id] = 2 } for "2x lentil soup", and `eaters`, { [id] = 8 } for
--           "lentil soup for 8"
--   things  what is to buy besides
--   parts   all of the words, as { text, row }, to be shown with their links
-- The longest name wins: "Pasta with tomato sauce" is not "Pasta" and a sauce.
function W.read_dish(dish, known)
    local ready, nothing = known.ready or {}, known.nothing or {}
    local whole = known.recipes[dish:lower()]
    if whole then return { known = true, rows = { whole }, times = {}, eaters = {}, things = {}, parts = { { text = dish, row = whole } } } end
    local pieces, out = W.pieces(dish), { known = false, rows = {}, times = {}, eaters = {}, things = {}, parts = {} }
    local at, rest, i = 1, {}, 1
    while i <= #pieces do
        local row, bought, none, last = nil, nil, false, i
        for j = math.min(#pieces, W.PIECES_MAX), i, -1 do
            local text = dish:sub(pieces[i].from, pieces[j].to)
            row = known.recipes[text:lower()]
            bought, none, last = ready[text:lower()] and text or nil, nothing[text:lower()] or false, j
            if row or bought or none then break end
        end
        if row then
            if pieces[i].from > at then out.parts[#out.parts + 1] = { text = dish:sub(at, pieces[i].from - 1) } end
            out.parts[#out.parts + 1] = { text = dish:sub(pieces[i].from, pieces[last].to), row = row }
            at = pieces[last].to + 1
            if not FH.util.contains(out.rows, row) then out.rows[#out.rows + 1] = row end
            out.times[row.id or 0], out.eaters[row.id or 0] = pieces[i].times, pieces[last].eaters
        elseif not none then
            rest[#rest + 1] = bought and not (#pieces == 1 and pieces[1].eaters) and bought or pieces[i].full
        end
        out.known = out.known or row ~= nil or bought ~= nil or none
        i = (row or bought or none) and last + 1 or i + 1
    end
    if at <= #dish then out.parts[#out.parts + 1] = { text = dish:sub(at) } end
    for _, text in ipairs(out.known and rest or {}) do
        for _, thing in ipairs(W.things(text, known.people)) do out.things[#out.things + 1] = ready[(W.for_people(text)):lower()] and W.in_words(thing) or thing end
    end
    return out
end

-- The recipes a dish may be meant for, as { name, dish }: the recipe, and her words with its
-- name in them. `read` is what read_dish says. Of "Lentil soup / Pasta" the pasta is asked
-- about when a recipe is called "Pasta with ...", and nothing else: bread is no bread pudding.
function W.meant(dish, read, recipes)
    local out, pieces = {}, W.pieces(dish)
    local function put(piece, rows)
        for _, row in ipairs(rows) do out[#out + 1] = { name = row.name, dish = dish:sub(1, piece.from - 1) .. row.name .. dish:sub(piece.to + 1) } end
    end
    if not read.known then
        local one = #pieces == 1 and (pieces[1].times or pieces[1].eaters) and pieces[1]
        put(one or { from = 1, to = #dish }, W.near(one and one.text or dish, recipes))
        if #out == 0 and #pieces > 1 then put(pieces[1], W.near(pieces[1].text, recipes)) end
        return out
    end
    for _, piece in ipairs(#out == 0 and pieces or {}) do
        local rows = {}
        for _, row in ipairs(FH.util.contains(read.things, piece.text) and recipes or {}) do
            local name = W.pieces(row.name or "")
            if #name > 1 and name[1].text:lower() == piece.text:lower() then rows[#rows + 1] = row end
        end
        if #out == 0 then put(piece, rows) end
    end
    return out
end

-- One letter away from the name of a recipe: "Lentil suop". That is no other dish.
function W.misspelt(dish, recipes)
    local key = W.for_people(dish):lower()
    for name in pairs(#key > 3 and recipes or {}) do
        if math.abs(#name - #key) < 2 and name:byte(1) == key:byte(1) and W.apart(name, key) == 1 then return true end
    end
    return false
end

-- The dinners among { [iso] = dish } that are cooked or bought and have no recipe, "Tacos", as
-- { name, days }, the latest first. Another case or number of a word is the same dish, and is
-- called as she wrote it last.
function W.other_dishes(dinners, known)
    local out, seen, days = {}, {}, FH.util.sorted_keys(dinners)
    for i = #days, 1, -1 do
        local dish = W.for_people(dinners[days[i]])
        local key = table.concat(W.stems(dish), " ")
        if seen[key] == nil then
            seen[key] = W.cooked(dish, W.had_before(dinners, days[i])) and not W.misspelt(dish, known.recipes) and #W.read_dish(dish, known).rows == 0 and { name = dish, days = {} }
            out[#out + 1] = seen[key] or nil
        end
        if seen[key] then table.insert(seen[key].days, days[i]) end
    end
    return out
end
