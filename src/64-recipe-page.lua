-- A recipe out of a web page. Most recipe sites describe theirs for search engines (application/ld+json, a "Recipe" of
-- schema.org): that is read here, without an AI. Of any other page an AI can have the plain text.
--
--   FH.recipe_page.read(html, link)  { recipe, also, text, title }: an entry of the kind "recipe" as FH.read has it, and the
--                                    names of others on the page; without one the text of the page
--   FH.recipe_page.fetch(links)      { [link] = { html } or { error = sentence } }; the only thing here that goes out
--
-- What a page says is a stranger's text: every value goes through FH.read.value, like that of an AI.

FH.recipe_page = {}
local P = FH.recipe_page
local R, trim = FH.read, FH.util.trim

P.SECONDS = 8            -- for all links of one request: the hub has one VM, and everybody waits
P.LINKS = 3
P.BYTES = 2 * 1024 * 1024
P.JSON = 400000                -- bytes of it that are looked at as JSON, everybody waits meanwhile
P.TEXT = 60000           -- characters of a page that go to an AI
P.LINES = 300              -- steps, and lines of ingredients: no recipe has more, and a page may say it a hundred thousand times
local DEPTH = 8

-- ---------------------------------------------------------------------------
-- Text of a page
-- ---------------------------------------------------------------------------

local function utf8_of(n)
    if not n or n < 32 and n ~= 9 and n ~= 10 or n > 0x10FFFF or n >= 0xD800 and n < 0xE000 then return " " end
    if n < 0x80 then return string.char(n) end
    if n < 0x800 then return string.char(192 + math.floor(n / 64), 128 + n % 64) end
    if n < 0x10000 then return string.char(224 + math.floor(n / 4096), 128 + math.floor(n / 64) % 64, 128 + n % 64) end
    return string.char(240 + math.floor(n / 262144), 128 + math.floor(n / 4096) % 64, 128 + math.floor(n / 64) % 64, 128 + n % 64)
end

local NAMED = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'", hellip = "\226\128\166", ndash = "\226\128\147", mdash = "\226\128\148", lsquo = "\226\128\152", rsquo = "\226\128\153",
    ldquo = "\226\128\156", rdquo = "\226\128\157", bdquo = "\226\128\158", sbquo = "\226\128\154", bull = "\226\128\162", euro = "\226\130\172", thinsp = " ", ensp = " ", emsp = " ", zwnj = "", shy = "",
    frac13 = "\226\133\147", frac23 = "\226\133\148", frac18 = "\226\133\155", oelig = "\197\147", OElig = "\197\146" }
-- Those of Latin-1 have the numbers from 160 on, in this order.
local function latin()
    local n = 160
    for name in ([[nbsp iexcl cent pound curren yen brvbar sect uml copy ordf laquo not - reg macr deg plusmn sup2 sup3 acute micro para middot cedil sup1 ordm raquo frac14 frac12 frac34 iquest
        Agrave Aacute Acirc Atilde Auml Aring AElig Ccedil Egrave Eacute Ecirc Euml Igrave Iacute Icirc Iuml ETH Ntilde Ograve Oacute Ocirc Otilde Ouml times Oslash Ugrave Uacute Ucirc Uuml Yacute THORN szlig
        agrave aacute acirc atilde auml aring aelig ccedil egrave eacute ecirc euml igrave iacute icirc iuml eth ntilde ograve oacute ocirc otilde ouml divide oslash ugrave uacute ucirc uuml yacute thorn yuml]]):gmatch("%S+") do
        NAMED[name] = NAMED[name] or n == 160 and " " or utf8_of(n)
        n = n + 1
    end
end
latin()

local function decode(text)
    if not text:find("&", 1, true) then return text end
    return (text:gsub("&(#?)([%w]+);", function(number, name)
        if number == "" then return NAMED[name] end
        local hex = name:match("^[xX](%x+)$")
        return utf8_of(tonumber(hex or name, hex and 16 or 10))
    end))
end

-- What is no text of the recipe, or would be of no use without the page.
local SKIP, BLOCK = {}, {}
for name in ("script style noscript template svg nav footer iframe button select textarea dialog"):gmatch("%S+") do SKIP[name] = true end
for name in ("p br div li ul ol dl dt dd tr table section article header main aside h1 h2 h3 h4 h5 h6 blockquote pre figure figcaption form hr title"):gmatch("%S+") do BLOCK[name] = true end

-- One text out of many pieces. (The host's table.concat puts all of them on its stack at once, which is full at some thousand.)
local function joined(list, between)
    while #list > 500 do
        local out = {}
        for i = 1, #list, 500 do out[#out + 1] = table.concat(list, between, i, math.min(i + 499, #list)) end
        list = out
    end
    return table.concat(list, between)
end

-- Where a tag ends its element, from `at` on. (A lower-case copy of the page has other lengths in the host's Lua. `none`
-- keeps the names that are never closed, or a page of open tags would be read to its end for each of them.)
local function closing(html, name, at, none)
    local from = at
    while not none[name] do
        local found = html:find("</", from, true)
        if not found then none[name] = true
        elseif html:sub(found + 2, found + 1 + #name):lower() == name then return found
        else from = found + 2 end
    end
    return nil
end

-- A page as lines of plain text, `max` bytes of it or a little more; `each` is what every piece goes through. It goes
-- from tag to tag with plain finds and works on short pieces: a pattern over two megabytes holds the host up.
local function plain(html, max, each, keeps_lines)
    local lines, state, none = {}, { now = {}, size = 0 }, {}
    local function flush()
        local line = trim((joined(state.now, ""):gsub("  +", " ")))
        if line ~= "" then lines[#lines + 1] = line end
        state.now = {}
    end
    local function piece(text)
        text = each(decode(text)):gsub("\194\160", " ")
        state.now[#state.now + 1] = text:gsub(keeps_lines and "[ \t\r]+" or "%s+", " ")
        state.size = state.size + #text
    end
    local function add(from, to)
        while from <= to and state.size < max do
            local last = math.min(from + 1999, to)
            local space = last < to and html:sub(from, last):match("^.*()%s") or nil
            if space and space > 1 then last = from + space - 1 end
            piece(html:sub(from, last))
            from = last + 1
        end
    end
    local at = 1
    while at <= #html and state.size < max do
        local open = html:find("<", at, true)
        add(at, (open or #html + 1) - 1)
        if not open then break end
        if html:sub(open, open + 3) == "<!--" then
            local _, last = html:find("-->", open, true)
            at = (last or #html) + 1
        else
            local name = html:sub(open + 1, open + 20):lower():match("^[/!%?]?(%a%w*)")
            if name then
                local last = html:find(">", open, true) or #html
                at = last + 1
                if SKIP[name] and html:sub(open + 1, open + 1) ~= "/" and html:sub(last - 1, last - 1) ~= "/" then
                    at = closing(html, name, at, none) or name == "script" and #html + 1 or at
                end
                if BLOCK[name] then flush() elseif name == "td" or name == "th" then piece(" ") end
            else
                add(open, open)
                at = open + 1
            end
        end
    end
    flush()
    return joined(lines, "\n")
end
local function as_it_is(text) return text end

-- One value as text: entities, which some sites write twice, and tags are taken out.
local function text_of(v)
    if type(v) == "number" then return tostring(v) end
    if type(v) ~= "string" then return "" end
    -- (Cut before anything looks at it: a replacement in the host's Lua copies all of the text.)
    if #v > 40000 then v = v:sub(1, 40000):gsub("[\192-\255][\128-\191]*$", "") end
    v = decode(decode(v))
    if v:find("<", 1, true) then v = plain(v, 20000, as_it_is, true) end
    return trim(v)
end

local function list_of(v)
    if v == nil then return {} end
    if type(v) ~= "table" or v[1] == nil and next(v) ~= nil then return { v } end
    return v
end

-- ---------------------------------------------------------------------------
-- The recipe that a page has for search engines
-- ---------------------------------------------------------------------------

local function is_recipe(node)
    for _, name in ipairs(list_of(node["@type"])) do
        if type(name) == "string" and name:lower():match("(%a+)$") == "recipe" then return true end
    end
    return false
end

-- Where sites put it. In an order of its own: that of a Lua table is another one each time.
local INSIDE = { "@graph", "mainEntity", "mainEntityOfPage", "itemListElement", "item", "hasPart" }
local function collect(node, out, depth)
    if type(node) ~= "table" or depth > DEPTH or #out > 20 then return end
    for i = 1, math.min(#node, 200) do collect(node[i], out, depth + 1) end
    if is_recipe(node) then out[#out + 1] = node end
    for _, key in ipairs(INSIDE) do collect(node[key], out, depth + 1) end
end

-- JSON as sites write it: with line ends inside a text, a comma behind the last value, in a comment or in entities.
local function parsed(json)
    local function try(text)
        local ok, value = pcall(mah.json.decode, text)
        return ok and type(value) == "table" and value or nil
    end
    local value = try(json)
    if value then return value end
    -- What stands around it: <!-- -->, CDATA, a semicolon.
    local first, last = json:find("[%[{]"), nil
    local head = json:sub(1, 60):find("<!%[CDATA%[")
    if head then first = json:find("[%[{]", head + 9) end
    local tail = json:sub(-60)
    for i = #tail, 1, -1 do
        local c = tail:sub(i, i)
        if not last and (c == "}" or c == "]") and tail:sub(i, i + 2) ~= "]]>" and tail:sub(i - 1, i + 1) ~= "]]>" then last = #json - #tail + i end
    end
    if not first or not last or last < first then return nil end
    local out, at = {}, first
    -- Line ends become spaces, and a comma before a bracket goes.
    while at <= last do
        local comma = json:find(",", at, true)
        if not comma or comma > last then comma = nil end
        out[#out + 1] = json:sub(at, (comma or last + 1) - 1)
        if not comma then break end
        if not json:sub(comma + 1, comma + 40):find("^%s*[}%]]") then out[#out + 1] = "," end
        at = comma + 1
    end
    for i, piece in ipairs(out) do if piece:find("[%z\1-\31]") then out[i] = piece:gsub("[%z\1-\31]+", " ") end end
    local mended = joined(out, "")
    value = try(mended)
    if not value and #mended < 100000 and mended:find("&quot;", 1, true) then value = try(decode(mended)) end
    return value
end

local function recipes_in(html)
    local out, at, none, seen, left = {}, 1, {}, 0, P.JSON
    -- (A page that says it a thousand times, or has a megabyte of it, has no recipe for us, only work.)
    while #out <= 20 and seen < 200 do
        seen = seen + 1
        local said = html:find("ld+json", at, true)
        if not said then break end
        at = said + 7
        if html:sub(math.max(1, said - 300), said):find("<[sS][cC][rR][iI][pP][tT]%s[^<>]*$") then
            local from = html:find(">", said, true) or #html
            local close = closing(html, "script", from, none)
            local json = html:sub(from + 1, (close or #html + 1) - 1)
            local value = #json <= left and parsed(json)
            left = value ~= false and left - #json or left
            if value then collect(value, out, 1) end
            if not close then break end
            at = close + 8
        end
    end
    return out
end

-- "PT1H30M", "P0DT0H90M", "PT5400S", and "1 hour 20 minutes", as minutes.
local function minutes(v)
    if type(v) == "number" then return v > 0 and math.floor(v + 0.5) or nil end
    -- (No time is longer, and a page may have a thousand digits there: the patterns below try each of them.)
    v = text_of(v):sub(1, 100):upper():gsub(",", ".")
    local date, time = v:match("^P([^T]*)T?(.*)$")
    local total = 0
    local function part(text, pattern, each)
        local n = tonumber((text:match("(%d+%.?%d*)%s*" .. pattern)))
        if n then total = total + n * each end
    end
    if date then
        part(date, "D", 1440)
        part(time, "H", 60)
        part(time, "M", 1)
        part(time, "S", 1 / 60)
    else
        part(v, "[HS]T?[DOUR]", 60)
        part(v, "M", 1)
        if total == 0 then total = tonumber((v:match("^%d+$"))) or 0 end
    end
    return total > 0 and total < 100000 and math.max(1, math.floor(total + 0.5)) or nil
end

local PEOPLE = { "", "serving", "portion", "people", "person", "serve", "personen", "pax" }
-- "4", "Serves 4-6", { value = 4 }: for how many. "12 cookies" is none, and is said as it is.
local function yield(v)
    local said = nil
    for _, one in ipairs(list_of(v)) do
        if type(one) == "table" then one = one.value or one.name end
        local text = text_of(one)
        local n, unit = text:match("(%d+)(.*)$")
        local rest = trim(((unit or ""):lower():gsub("^%s*[%-\226\128\147to]+%s*%d+", ""):gsub("[%.%(%)]", "")))
        for _, word in ipairs(n and PEOPLE or {}) do
            if rest == word or word ~= "" and rest:find(word, 1, true) == 1 then return tonumber(n), nil end
        end
        if text ~= "" then said = said or text end
    end
    return nil, said
end

local COURSES = {
    { "dessert", "dessert", "nachtisch", "nachspeise", "pudding" }, { "baking", "baking", "cake", "cookie", "biscuit", "bread", "pastry", "kuchen", "backen", "geb\195\164ck", "brot", "pl\195\164tzchen", "torte" },
    { "breakfast", "breakfast", "brunch", "fr\195\188hst\195\188ck" }, { "starter", "starter", "appetizer", "appetiser", "soup course", "vorspeise" }, { "side", "side", "beilage" },
    { "drink", "drink", "beverage", "cocktail", "smoothie", "getr\195\164nk" }, { "snack", "snack" }, { "main", "main", "dinner", "lunch", "entree", "hauptgericht", "hauptspeise", "abendessen", "mittagessen" },
}
local function course(v)
    for _, one in ipairs(list_of(v)) do
        local text = text_of(one):lower()
        for _, words in ipairs(COURSES) do for i = 2, #words do if text:find(words[i], 1, true) then return words[1] end end end
    end
    return nil
end

-- The steps one below the other, with a number each and a line above those of a part ("For the sauce:").
local function steps_of(v)
    local out, n = {}, 0
    local function step(text)
        text = text .. "\n"
        for line in text:gmatch("([^\n]*)\n") do
            if n >= P.LINES then break end
            line = trim(line):gsub("^%d+[%.%)]%s+", ""):gsub("^[%-%*\226][\128\162]*%s+", "")
            if line ~= "" then
                n = n + 1
                out[#out + 1] = n .. ". " .. line
            end
        end
    end
    local function walk(one, depth)
        if n >= P.LINES then return end
        if type(one) ~= "table" then return step(text_of(one)) end
        if depth > DEPTH then return end
        if one[1] ~= nil then
            for i = 1, math.min(#one, 200) do walk(one[i], depth + 1) end
            return
        end
        local name, said = text_of(one.name), text_of(one.text)
        if one.itemListElement ~= nil then
            if name ~= "" and depth > 1 then
                n = 0
                out[#out + 1] = (#out > 0 and "\n" or "") .. name:gsub(":$", "") .. ":\n"
            end
            walk(one.itemListElement, depth + 1)
        else step(said ~= "" and said or name ~= "" and name or text_of(one.description)) end
    end
    walk(v, 1)
    if n == 1 and #out == 1 then return (out[1]:gsub("^1%. ", "")) end
    return joined(out, "\n")
end

local function name_of(node) return R.tame(text_of(node.name) ~= "" and text_of(node.name) or text_of(node.headline), 200) end

local function lines_of(node)
    local out, from = {}, node.recipeIngredient or node.ingredients
    for _, one in ipairs(list_of(from)) do
        local text = text_of(type(one) == "table" and (one.name or one.text) or one) .. "\n"
        for line in text:gmatch("([^\n]*)\n") do
            line = trim(line):gsub("^[%-%*]%s+", ""):gsub("^\226[\128-\159][\128-\191]%s+", "")
            if line ~= "" then out[#out + 1] = line end
        end
        if #out >= P.LINES then break end
    end
    return out
end

-- `which` is the name of the one she wants, of several.
function P.read(html, link, which)
    local out, names, best, best_lines = { also = {} }, {}, nil, {}
    local found = recipes_in(html)
    for _, node in ipairs(found) do
        local lines = lines_of(node)
        local wanted = which and name_of(node):lower() == which:lower()
        if #lines > 0 and (#best_lines == 0 or wanted) then best, best_lines = node, lines end
        if wanted and best == node then break end
    end
    if best then
        local fields, many, makes = R.KIND.recipe.field, yield(best.recipeYield or best.yield)
        local prep, cook, total = minutes(best.prepTime), minutes(best.cookTime), minutes(best.totalTime)
        if not cook and total and total > (prep or 0) then cook = total - (prep or 0) end
        local steps = steps_of(best.recipeInstructions)
        if makes then steps = steps .. (steps ~= "" and "\n\n" or "") .. "Makes: " .. makes end
        out.recipe = { kind = "recipe", n = 1, title = name_of(best), quote = "", files = {}, website = R.link(link or "") }
        for name, value in pairs({ lines = best_lines, servings = many, prep_minutes = prep, cook_minutes = cook, course = course(best.recipeCategory), steps = steps }) do
            out.recipe[name] = R.value(fields[name], value, {})
        end
        if out.recipe.title == "" then out.recipe.title = nil end
        names[(out.recipe.title or ""):lower()] = true
    end
    for _, node in ipairs(best and found or {}) do
        local name = name_of(node)
        if name ~= "" and not names[name:lower()] and #lines_of(node) > 0 then
            names[name:lower()] = true
            out.also[#out.also + 1] = name
        end
    end
    if not best then
        local at = html:find("<title", 1, true)
        local from = at and html:find(">", at, true)
        out.title = from and R.tame(decode(html:sub(from + 1, (html:find("<", from, true) or from + 1) - 1)), 200) or ""
        out.text = R.parts.cut(plain(html, P.TEXT * 2, R.parts.disarm), P.TEXT)
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Fetching
-- ---------------------------------------------------------------------------

-- Pages in Latin-1, of which there are some with old recipes: the hub knows UTF-8 only.
local function in_utf8(html, content_type)
    local said = (tostring(content_type or ""):lower():match("charset=[\"']?([%w%-_]+)") or html:sub(1, 2048):lower():match("charset=[\"']?([%w%-_]+)") or "utf-8")
    if not (said:find("^iso%-8859%-1") or said == "latin1" or said == "windows-1252") then return html end
    local BELOW = { [128] = 8364, [130] = 8218, [132] = 8222, [133] = 8230, [145] = 8216, [146] = 8217, [147] = 8220, [148] = 8221, [150] = 8211, [151] = 8212 }
    return (html:gsub("[\128-\255]", function(c) return utf8_of(BELOW[c:byte()] or c:byte()) end))
end

local function one_page(link, seconds)
    local got = mah.http.get_sync(link, { timeout = seconds, headers = { Accept = "text/html,application/xhtml+xml" } })
    if type(got) ~= "table" or got.error or not got.status_code then return { error = "The page did not answer." } end
    if got.status_code == 401 or got.status_code == 403 or got.status_code == 429 then return { error = "The page does not let the hub in." } end
    if got.status_code == 404 or got.status_code == 410 then return { error = "There is no page at that address." } end
    if got.status_code < 200 or got.status_code > 299 then return { error = "The page did not answer." } end
    local kind = tostring((got.headers or {})["content-type"] or ""):lower()
    if kind ~= "" and not kind:find("html", 1, true) and not kind:find("text/plain", 1, true) then return { error = "That is a file and no page." } end
    if got.truncated or #(got.body or "") > P.BYTES then return { error = "That page is too large to look into." } end
    if (got.body or "") == "" then return { error = "The page is empty." } end
    return { html = in_utf8(got.body, kind) }
end

function P.fetch(links)
    local out, began, asked = {}, mah.util.now(), 0
    for _, link in ipairs(links) do
        local left = P.SECONDS - (mah.util.now() - began)
        if out[link] then left = nil end
        if left and not R.link(link) then out[link] = { error = "That is no web address." }
        elseif left and (asked >= P.LINKS or left < 1) then out[link] = { error = "There was no time left for this one." }
        elseif left then
            asked = asked + 1
            out[link] = one_page(R.link(link), left)
        end
    end
    return out
end
