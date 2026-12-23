-- Where a thing probably stands in the shop, by its word. For what the household has not
-- ticked off in a shop before: the way that was learned there counts more.
--
--   FH.shelves.of(label)            1 to 7, or nil for a word that says nothing
--   FH.shelves.word(name)          whether the word is something from a shop
--   FH.shelves.fresh(name)          whether it is something that may be fresh
--   FH.shelves.places(keys, way)    a place among the learned ones for each key
--
-- Pure.

FH.shelves = {}
local L = FH.shelves

L.NAMES = { "Fruit and vegetables", "Bread", "Fridge", "Dry goods, tins and the rest", "Frozen", "Drinks", "Household" }

local SHELF = {}
local function shelf(n, words) for word in words:gmatch("%S+") do SHELF[word] = n end end
-- Fruit and vegetables.
shelf(1, [[apple pear banana orange lemon lime grape berry strawberry raspberry blueberry cherry peach plum apricot melon mango kiwi pineapple avocado fig
    grapefruit tangerine clementine fruit vegetable veg salad lettuce rocket spinach cabbage kale broccoli cauliflower carrot potato tomato cucumber
    peppers courgette zucchini aubergine eggplant onion shallot leek garlic ginger mushroom celery celeriac fennel beetroot radish parsnip turnip swede
    pumpkin squash corn chard asparagus sprout pea herb parsley basil coriander cilantro dill mint chive thyme rosemary sage chilli chili lemongrass
    flowers blumen apfel äpfel birne birnen banane bananen orangen zitrone zitronen limette traube trauben beere beeren erdbeere erdbeeren himbeeren heidelbeeren kirsche kirschen
    pfirsich pflaume pflaumen melone ananas obst gemüse salat gurke gurken karotte karotten möhre möhren kartoffel kartoffeln tomate tomaten paprika zwiebel zwiebeln
    knoblauch ingwer lauch porree kohl kohlrabi blumenkohl brokkoli spinat pilz pilze champignon champignons kürbis sellerie fenchel spargel rettich
    erbsen petersilie basilikum schnittlauch kräuter avocados mandarinen mangold rucola]])
-- Bread.
shelf(2, [[bread toast baguette bun bagel croissant ciabatta pitta pita naan tortilla wrap brot brötchen semmel semmeln brezel brezeln breze roll scone pie torte kuchen cake muffin]])
-- Chilled: dairy, eggs, meat and fish.
shelf(3, [[milk butter cream cheese yoghurt yogurt quark egg margarine mozzarella parmesan feta cheddar ricotta mascarpone halloumi tofu hummus ham salami bacon
    sausage chicken beef pork lamb turkey mince meat steak fish salmon tuna prawn shrimp milch sahne käse joghurt ei eier schinken speck wurst würste würstchen fleisch
    hackfleisch hack hähnchen huhn pute rind schwein fisch lachs garnelen aufschnitt schmand crème buttermilk hefe brust filet]])
-- Dry goods, tins and jars. What is not known stands here, too.
shelf(4, [[flour sugar salt pepper rice pasta spaghetti penne noodle macaroni lasagne couscous bulgur quinoa lentil lentils beans bean chickpea chickpeas oat muesli cereal
    cornflakes granola oil vinegar sauce ketchup mustard mayonnaise mayo pesto stock broth bouillon soup spice cinnamon cumin curry oregano nutmeg vanilla
    yeast baking honey jam marmalade syrup nutella chocolate biscuit cookie crisps crackers nut walnut almond peanut hazelnut cashew raisin seed tahini passata puree paste
    tin tea coffee cocoa crumbs breadcrumbs capers olive olives popcorn sweets gum mehl zucker salz pfeffer reis nudeln linsen bohnen kichererbsen haferflocken müsli öl olivenöl
    essig soße sosse senf brühe suppe gewürz gewürze zimt honig marmelade schokolade kekse chips nüsse mandeln rosinen tee kaffee kakao dose dosen backpulver oliven mark mus sauerkraut]])
-- Frozen.
shelf(5, "frozen pizza ice eis tiefk\195\188hl fischst\195\164bchen pommes fries")
-- Drinks.
shelf(6, [[water juice wine beer lemonade cola coke soda prosecco gin cider wasser mineralwasser saft wein bier limonade limo sekt sprudel]])
-- Household and drugstore.
shelf(7, [[soap shampoo conditioner toothpaste toothbrush floss deodorant deo tissues tissue nappy nappies towel paper papier spray tablet tab card wipes wipe detergent softener bleach cleaner sponge foil
    battery batteries bulb candle candles litter napkin napkins plasters plaster paracetamol ibuprofen tampons pads razor sunscreen lotion bag bags
    seife zahnpasta zahnbürste taschentücher windeln waschmittel weichspüler klarspüler spülmittel reiniger schwamm alufolie batterien kerzen toilettenpapier küchenrolle klopapier
    servietten pflaster duschgel sonnencreme müllbeutel katzenstreu katzenfutter hundefutter]])

-- Two words that say something else than the last of them.
local PAIRS = {}
for pair, n in pairs({
    ["ice cream"] = 5, ["fish finger"] = 5, ["peanut butter"] = 4, ["almond butter"] = 4, ["coconut milk"] = 4, ["coconut cream"] = 4, ["condensed milk"] = 4, ["cocoa butter"] = 4,
    ["toilet paper"] = 7, ["kitchen paper"] = 7, ["baking paper"] = 7, ["kitchen roll"] = 7, ["toilet roll"] = 7, ["hand cream"] = 7, ["sun cream"] = 7, ["shaving cream"] = 7,
    ["cat food"] = 7, ["dog food"] = 7, ["baby food"] = 7, ["washing powder"] = 7, ["green bean"] = 1, ["french bean"] = 1, ["runner bean"] = 1, ["black pepper"] = 4,
    ["red pepper"] = 1, ["yellow pepper"] = 1, ["green pepper"] = 1, ["sweet corn"] = 1, ["ground pepper"] = 4, ["white pepper"] = 4, ["spring roll"] = 5,
    ["sausage roll"] = 3, ["corn flake"] = 4, ["rice cake"] = 4, ["gift wrap"] = 7, ["egg noodle"] = 4, ["washing up"] = 7, ["dish soap"] = 7, ["tomato sauce"] = 4, ["bread crumb"] = 4, ["red curry"] = 4, ["bin bag"] = 7, ["tea bag"] = 4,
}) do PAIRS[pair] = n end

local TINNED = { tin = true, tins = true, can = true, cans = true, dose = true, dosen = true, tinned = true, canned = true, dried = true, passierte = true, jar = true, jars = true }

local function known(word)
    local n = SHELF[word] or SHELF[FH.week.singular(word)]
    -- "Apfelsaft" and "Vollkornbrot": the end of a German word says what it is.
    for from = 2, not n and #word - 3 or 0 do
        n = n or SHELF[word:sub(from)]
    end
    return n
end

-- Whether a word, or two that belong together, are something from a shop.
function L.word(name)
    local one = FH.week.singular(name)
    return (SHELF[name] or SHELF[one] or PAIRS[name] or PAIRS[one]) ~= nil
end

local function by_name(name)
    local words, found = {}, nil
    -- Two statements: the gmatch of an expression with a gsub in it crashes the VM.
    name = name:gsub("%b()", " "):gsub("%s+with%s.*$", ""):gsub("%s+mit%s.*$", "")
    for word in name:gmatch("[%a\128-\255]+") do words[#words + 1] = word end
    for _, word in ipairs(words) do
        if word == "frozen" or word == "tk" or word:find("^tiefk") or word:find("^gefroren") then return 5 end
        if TINNED[word] then return 4 end
    end
    for i = #words, 1, -1 do
        found = found or words[i - 1] and PAIRS[words[i - 1] .. " " .. FH.week.singular(words[i])] or known(words[i])
    end
    return found
end

function L.of(label)
    local split = FH.week.split_amount((FH.week.lower(label):gsub("[,;].*$", "")))
    if split.unit and TINNED[split.unit:match("^%a+")] then return 4 end
    -- By weight they are what is in the tins.
    if split.name:find("chopped tomato", 1, true) then return 4 end
    return by_name(split.name)
end

-- Vegetables, bread, meat, and a word that nobody knows.
function L.fresh(name)
    return (by_name(name) or 1) <= 3
end

-- The places of things on the way through the shop: { [key] = { place, shelf } }, the lower
-- first. A key that is on the way has its number there. Any other goes into the middle of its
-- shelf as the way has it, or between the shelves around it; with nothing to go by, what is
-- frozen, to drink or for the household comes at the end, as in most shops.
-- `labels` are the lines as she wrote them: "2 peppers" are no spice.
function L.places(keys, way, labels)
    local out, at, on = {}, {}, {}
    for i, key in ipairs(way) do
        at[key] = i
        local n = L.of(key)
        if n then
            on[n] = on[n] or {}
            table.insert(on[n], i)
        end
    end
    for i, key in ipairs(keys) do
        local n, place = labels and L.of(labels[i]) or L.of(key) or 4, at[key]
        if not place and on[n] then place = on[n][math.ceil(#on[n] / 2)] + 0.5 end
        for below = n - 1, 1, -1 do
            if not place and n < 5 and on[below] then place = on[below][#on[below]] + 0.5 end
        end
        for above = n + 1, 7 do
            if not place and n < 5 and on[above] then place = on[above][1] - 0.5 end
        end
        out[key] = { place or #way + 1, n }
    end
    return out
end
