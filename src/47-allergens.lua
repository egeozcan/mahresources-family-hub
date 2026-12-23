-- What somebody at home is allergic to, and whether the words of a dish name it. It compares
-- words, in English and German: a mark is a reminder, and no mark says nothing.
--
--   FH.week.allergies(people)           what the people at home are allergic to
--   FH.week.allergy_hints(all, texts)   { "Peanuts: Theo" } for what the texts name
--   FH.week.allergy_html(env, texts)    the same as marks
--   FH.week.contains(env, texts)        the same in a sentence, "peanuts: Theo"
--   FH.week.recipe_allergies(ctx)       the marks on the page of a recipe
--
-- All but the last three are pure.

FH.week = FH.week or {}
local W = FH.week

local function set(words)
    local out = {}
    for word in words:gmatch("%S+") do out[word] = true end
    return out
end

-- "Peanuts, severe allergy to eggs" names peanuts and eggs. These words name nothing.
local NO_FOOD = set("and all any the none not known raw cooked fresh with very mild severe strong slight allergy allergic allergen intolerance "
    .. "intolerant sensitive sensitivity reaction anaphylaxis anaphylactic protein product food tree cow goat sheep white yolk red "
    .. "green yellow black brown trace kind und oder gegen alle keine nicht bekannt stark leicht roh allergie allergisch intoleranz unvertr\195\164glichkeit")

-- What a word stands for. First the thing itself, then what it is a kind of: who must not
-- have milk must not have cream, and "nuts" on somebody's page may well mean peanuts. Then
-- the words, in the form W.singular gives them ("lach"), and last the beginnings ("mehl-")
-- and endings ("-mehl") of German compounds.
local FOODS = {
    { "peanut nut", "peanut groundnut satay sate monkeynut", "erdnuss- erdn\195\188ss- sat\195\169-" },
    { "hazelnut nut", "hazelnut", "haselnuss- haseln\195\188ss-" },
    { "almond nut", "almond marzipan", "mandel-" },
    { "walnut nut", "walnut", "walnuss- waln\195\188ss-" },
    { "cashew nut", "cashew", "cashew-" },
    { "pistachio nut", "pistachio", "pistazie-" },
    { "pecan nut", "pecan", "pekann-" },
    { "nut", "nut", "nuss- n\195\188ss-" },
    { "milk", "milk dairy lactose whey buttermilk", "milch- -milch laktose- molke-" },
    { "cream milk", "cream", "sahne- -sahne rahm-" },
    { "cheese milk", "cheese mozzarella parmesan feta cheddar ricotta mascarpone", "k\195\164se- -k\195\164se quark-" },
    { "butter milk", "butter", "" },
    { "yoghurt milk", "yoghurt yogurt", "joghurt- -joghurt" },
    { "egg", "egg ei mayonnaise", "eier- eigelb- eiwei\195\159-" },
    { "wheat gluten", "wheat flour semolina couscous bulgur seitan", "weizen- mehl- -mehl grie\195\159-" },
    { "gluten", "gluten rye barley spelt", "roggen- gersten- gerste- dinkel-" },
    { "soy", "soy soya tofu", "soja-" },
    { "sesame", "sesame tahini", "sesam-" },
    { "fish", "fish salmon tuna cod trout anchovy sardine", "fisch- lach- -lach thunfisch- forelle- kabeljau-" },
    { "crustacean shellfish", "crustacean prawn shrimp crab lobster", "garnele- kreb- krabbe- hummer- krustentier-" },
    { "shellfish", "shellfish mussel oyster clam squid", "muschel- -muschel miesmuschel-" },
    { "celery", "celery celeriac", "sellerie- -sellerie" },
    { "mustard", "mustard", "senf- -senf" },
    { "lupin", "lupin lupine", "lupine-" },
}
for _, food in ipairs(FOODS) do food[2] = set(food[2]) end

-- "Coconut milk" is no milk, "peanut butter" no butter, and rice flour no wheat.
local PLANT = set("coconut oat soy soya almond rice hazelnut cashew pea hemp peanut nut cocoa vegan corn maize chickpea buckwheat potato")
local PLANT_START = { "kokos", "hafer", "soja", "mandel", "reis", "cashew", "erbsen", "mais", "kartoffel", "buchweizen", "kichererbsen", "vegan" }

local function starts(word, with) return word:sub(1, #with) == with end

local function plant(word, before)
    if PLANT[before] or before and starts(before, "vegan") then return true end
    for _, start in ipairs(PLANT_START) do if starts(word, start) then return true end end
    return false
end

local function look_up(word, before)
    if word:find("frei%a*$") then return {} end
    local out, german
    for _, food in ipairs(FOODS) do
        local hit = food[2][word]
        for part in food[3]:gmatch("%S+") do
            local front, back = part:match("^(.+)%-$"), part:match("^%-(.+)$")
            if front and starts(word, front) or back and #word > #back and word:sub(-#back) == back then hit, german = true, true end
        end
        if hit then
            out = out or {}
            local dairy = food[1]:find("milk", 1, true) or food[1]:find("^wheat")
            for kind in (dairy and plant(word, before) and "" or food[1]):gmatch("%S+") do out[#out + 1] = kind end
        end
    end
    return out, german
end

-- The kinds a word stands for, the thing itself first, or nil. The second value says that
-- the word is German. The recipes of a page say the same few words again and again, and
-- looking one up goes through every food: what was found is kept.
local looked_up, many = {}, 0
local function kinds_of(word, before)
    local key = word .. " " .. (before or "")
    if not looked_up[key] then
        if many >= 5000 then looked_up, many = {}, 0 end
        looked_up[key], many = { look_up(word, before) }, many + 1
    end
    return looked_up[key][1], looked_up[key][2]
end

-- In small letters, the umlauts too.
function W.lower(text)
    return (text:lower():gsub("\195([\132\150\156])", function(c) return "\195" .. string.char(c:byte() + 32) end))
end

-- The words of a text, in the singular, with the bytes of umlauts as letters.
function W.stems(text)
    local out = {}
    local lower = W.lower(text):gsub("\226\128\153", "'")
    for word in lower:gmatch("[%a\128-\255]+") do out[#out + 1] = W.singular(word) end
    return out
end

-- What the people who live here are allergic to, as { name, who = { "Theo" }, words, kinds,
-- german }. Only what the viewer's own query of the people has (FH.ui.people).
function W.allergies(people)
    local out, seen = {}, {}
    for _, p in ipairs(people or {}) do
        for name in (p.home and p.allergies or ""):gmatch("[^,;/\n]+") do
            name = FH.util.trim((name:gsub("%b()", " "):gsub("%s+", " "):gsub("%.$", "")))
            local words, kinds, german, key = {}, {}, false, name:lower()
            for _, word in ipairs(key:match("^not ") and {} or W.stems(name)) do
                if (#word > 2 or word == "ei") and not NO_FOOD[word] then
                    local of, is_german = kinds_of(word)
                    words[word], german = true, german or is_german
                    if of and of[1] then kinds[of[1]] = true end
                end
            end
            if next(words) then
                if not seen[key] then
                    seen[key] = { name = FH.memories.cut((name:gsub("^%l", string.upper)), 40), who = {}, words = words, kinds = kinds, german = german }
                    out[#out + 1] = seen[key]
                end
                if not FH.util.contains(seen[key].who, p.short) then table.insert(seen[key].who, p.short) end
            end
        end
    end
    return out
end

-- "Mixed nuts" and "trail mix" may have peanuts in them, and pine nuts have not.
local NUTS = set("peanut hazelnut almond walnut cashew pistachio pecan")
local ONE_NUT = set("pine brazil macadamia tiger chest wing")
local function any_nut(words, i)
    return words[i + 1] ~= "free" and (words[i] == "nut" and not ONE_NUT[words[i - 1]] or words[i] == "trail" and words[i + 1] == "mix"
        or words[i] == "studentenfutter" or words[i] == "nuss" or words[i] == "n\195\188sse" or words[i]:find("^nussm") ~= nil)
end

-- The words of a text that it says are not in it: "peanut-free", "without peanuts", "no nuts".
local NOT_IN = set("without no ohne")
local function denied(words)
    local out = {}
    for i, word in ipairs(words) do
        local bare = word:match("^(.+)frei%a?%a?$")
        if words[i + 1] == "free" or NOT_IN[words[i - 1]] and word ~= "free" then out[word] = i elseif bare and #bare > 2 then out[bare] = i end
    end
    return out
end

-- Which of these somebody would find in some texts, "Peanuts: Theo". Whole words, or the
-- parts of a German one: nutmeg is no nut. It is a hint: what it does not find is not said
-- to be free of it. Where the first text is the name of a dish (`texts.named`) and that says "peanut-free",
-- it is "Check: peanuts (Theo)": nobody should read a warning there, nor a promise. The second value are the
-- allergies themselves, and the third those to check, by their place.
function W.allergy_hints(allergies, texts)
    local out, which, checks = {}, {}, {}
    for _, a in ipairs(allergies) do
        local found, maybe, nutty, check = false, false, false, false
        for kind in pairs(a.kinds) do nutty = nutty or NUTS[kind] or false end
        local first = texts.named and W.stems(texts[1]) or {}
        for word in pairs(denied(first)) do
            for _, kind in ipairs(kinds_of(word) or { word }) do check = check or a.kinds[kind] or a.words[kind] or a.words[word] or false end
        end
        local steps = false
        for n, text in ipairs(texts) do
            if n == texts.steps then
                -- "Serve with peanut sauce" is said nowhere but in the steps.
                if found or maybe or check then break end
                steps = true
            end
            local words = n == 1 and check and {} or W.stems(text)
            -- "Serve without nuts", and nuts may still stand elsewhere in the steps.
            for i = #words, 2, -1 do
                if steps and NOT_IN[words[i - 1]] then words[i] = "" end
            end
            for i, word in ipairs(words) do
                maybe = maybe or nutty and any_nut(words, i) or false
                local kinds = words[i + 1] ~= "free" and (kinds_of(word, words[i - 1]) or a.words[word] and { word }) or {}
                for _, kind in ipairs(kinds) do found = found or a.kinds[kind] or a.words[kind] or false end
            end
        end
        if found or maybe then
            out[#out + 1] = (found and a.name or "May have " .. a.name:gsub("^%u%l", string.lower)) .. ": " .. FH.shopping.names(a.who) .. (steps and " (in the steps)" or "")
            which[#which + 1] = a
        elseif check then
            out[#out + 1] = "Check: " .. (a.german and a.name or a.name:gsub("^%u%l", string.lower)) .. " (" .. FH.shopping.names(a.who) .. ")"
            which[#which + 1], checks[#out] = a, true
        end
    end
    return out, which, checks
end

-- What to look through for a dish: its name, its ingredients, and what its recipe says besides.
function W.texts(name, items, said)
    local out = { name, named = true }
    for _, item in ipairs(items or {}) do out[#out + 1] = item end
    if said and said ~= "" then
        out.steps = #out + 1
        out[out.steps] = said
    end
    return out
end

local function at_home(env)
    env.allergies = env.allergies or W.allergies(env.people)
    return env.allergies
end

function W.allergy_html(env, texts)
    local out = {}
    for i, hint in ipairs(W.allergy_hints(at_home(env), texts)) do
        out[i] = ' <span class="fh-pill fh-pill--warn fh-allergy"><span class="fh-sr-only">Allergy, </span>' .. FH.util.esc(hint) .. "</span>"
    end
    return table.concat(out)
end

-- "peanuts: Theo and eggs: Lena" for a message, or nil, and what is only to check, as it is marked.
function W.contains(env, texts)
    local all, whose, checks = W.allergy_hints(at_home(env), texts)
    local hints, which, check = {}, {}, {}
    for i, hint in ipairs(all) do
        if checks[i] then check[#check + 1] = hint else hints[#hints + 1], which[#which + 1] = hint, whose[i] end
    end
    for i, hint in ipairs(hints) do
        -- "Severe allergy to eggs" is written on Theo's page, and eggs are in the dish.
        local soft = hint:find("^May have ") and "maybe " or ""
        hint = hint:gsub("^May have ", ""):gsub("^.-[aA]llerg%a* to ", ""):gsub("^.-[aA]llerg%a* gegen ", ""):gsub("^(.-) [aA]llergy:", "%1:"):gsub("^(.-) [iI]ntolerance:", "%1:")
        hints[i] = soft .. (which[i].german and hint or hint:gsub("^%u%l", string.lower))
    end
    return #hints > 0 and table.concat(hints, ", ") or nil, #check > 0 and table.concat(check, ". ") or nil
end

-- For the page of a recipe: the marks for its name and its ingredients. The people are read
-- as the viewer, so nobody is told about a person they may not see. A recipe that is only a photo
-- shows that first: the page would begin with "no content".
function W.recipe_allergies(ctx)
    local tax, id = FH.core.taxonomy(), FH.ui.positive_int(ctx.entity_id)
    local env = tax and ctx.entity_type == "note" and id and { people = FH.ui.people(tax) }
    if not env then return "" end
    local notes = mah.db.query_notes({ mrql = "id = " .. FH.ui.int(id), limit = 1, include_blocks = true })
    local note = notes and notes[1]
    if not note then return "" end
    -- A photographed card says what is not written down: she cooks from it, so it is on top.
    local parts = W.recipe_parts(note)
    local photos = #W.ingredients(note) > 0 and (parts.how or ""):find("%S") and "" or W.recipe_photos(id, note.name or "")
    local html = #at_home(env) == 0 and "" or W.allergy_html(env, W.texts(note.name, (W.ingredients(note)), W.said_in(note)))
    return photos .. W.planned_for(tax, note, mah.util.today()) .. (html ~= "" and ('<p class="fh-actions">' .. html .. ' <span class="fh-muted">Found by comparing words: no guarantee.</span></p>') or "")
end

-- Where the ingredients are looked through: that no mark is no promise.
function W.no_guarantee(env)
    local who = {}
    env.allergies = env.allergies or W.allergies(env.people)
    for _, one in ipairs(env.allergies) do
        for _, name in ipairs(one.who) do if not FH.util.contains(who, name) then who[#who + 1] = name end end
    end
    return #who > 0 and '<p class="fh-muted">What ' .. FH.util.esc(FH.shopping.names(who)) .. " must not have is found by comparing words: no mark is no guarantee.</p>" or ""
end
