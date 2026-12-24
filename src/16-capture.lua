-- Quick capture: one typed line to a dated, assigned entry.
--
--   FH.capture.parse(text, { today = "YYYY-MM-DD", people = { { id, name } }, me = nil, kind = nil })
--     -> { kind, title, date, ends_on, time, repeats, until_day, also, person_id,
--          person_name, with, items, hint, said, unsure }
--   also: first dates of further rounds ("every Tuesday and Thursday" is two entries);
--   with: the name of a person who comes along; hint: what the line says and the hub
--   cannot do.
--   said: the words of a memory that name its day.
--   unsure: a to-do that nothing in the line speaks for, so it may be a memory;
--   guess: a memory that was only told from the way the line is put, so it may be a to-do.
--   sure: that way leaves little doubt, and the box says so without a "Not sure".
--   opts.day is a day already chosen: words like "before Friday" then stay in the title.
--   opts.photos: photos come with the line. It is a memory then, unless it is clearly a plan, a
--   job or a paper (C.is_plan).
--   opts.photo_days are the days they were taken on, as far as they are known.
--
-- Pure. The capture box shows the result before anything is saved and lets the
-- reader change the kind, so a wrong guess costs one tap. The parser prefers
-- leaving a word in the title over removing one it is not sure about.
--
-- kind: "todo", "event", "dinner", "shopping", "memory", "gift_idea" or "note", a fact.
-- Dates are read day first ("14.1.", "14/1/2027"), as the hub's users write them.

FH.capture = FH.capture or {}
local C = FH.capture
local D = FH.dates

C.KINDS = {
    { key = "todo", label = "To-do" },
    { key = "event", label = "Event" },
    { key = "dinner", label = "Dinner" },
    { key = "shopping", label = "Shopping" },
    { key = "memory", label = "Memory" },
    { key = "gift_idea", label = "Gift idea" },
    { key = "note", label = "Note" },
}

local R = FH.when
local MONTHS, WEEKDAYS, AMBIGUOUS_DAY, NUMBERS, LEAD_WORDS = R.MONTHS, R.WEEKDAYS, R.AMBIGUOUS_DAY, R.NUMBERS, R.LEAD_WORDS
local first_word, squeeze, words_of, ymd, full_year = R.first_word, R.squeeze, R.words_of, R.ymd, R.full_year
local date_at, UNTIL, range_at, more_days, time_at = R.date_at, R.UNTIL, R.range_at, R.more_days, R.time_at
local starts_at, clock_at, PARTS, repeat_at, unknown_repeat = R.starts_at, R.clock_at, R.PARTS, R.repeat_at, R.unknown_repeat
local unread_day, hour_at, month_at = R.unread_day, R.hour_at, R.month_at

-- Words that start something to be done.
local VERBS = {}
for word in ("answer arrange ask bake book bring build buy call cancel change check clean clear collect cook cut drop email empty feed fetch "
    .. "fill find finish fix get hang hoover install invite iron mend mow order organise organize pack paint pay phone pick plan post prepare print "
    .. "put register remind renew repair reply return ring schedule send set sew sign sort start submit swap talk tell text thank tidy update "
    .. "upload vacuum wash water wrap write"):gmatch("%S+") do VERBS[word] = true end

-- "book club" and "paint class" are places to be, not jobs.
-- A name after one of ABOUT is not the one who does it: "visit Jonas", "a card for Jonas".
local OUTING, ABOUT = { club = true, class = true, course = true, group = true, fair = true, lesson = true, party = true, workshop = true, sale = true, with = true, night = true }, {}
for word in ("with for to and of from at about by the & up off than like is visit meet see drive help wake bathe dress hug marry birthday present gift "
    .. "card party photo photos letter school hello"):gmatch("%S+") do ABOUT[word] = true end
local function starts_job(w, i) return w[i] ~= nil and VERBS[w[i].key] == true and not (w[i + 1] and OUTING[w[i + 1].key]) end

-- More of them, which decide nothing by themselves: a to-do with one of these in front, or
-- with a word of need anywhere, is a job for sure and not perhaps a memory.
local LIKE_A_JOB = { need = "anywhere", needs = "anywhere", must = "anywhere", should = "anywhere" }
for word in ("add assemble borrow brush charge choose close collect compare confirm copy decide defrost deliver descale do donate download "
    .. "drive dry dust enter exchange file finalise find follow give glue go help inflate keep label learn leave let load lock look make "
    .. "measure mix mop mount move open peel plant please polish pull pump read recycle refill remove replace request research rinse sand save "
    .. "scan scrub search sell service settle sharpen shop shorten show solve speak stop sweep switch take teach test throw tighten translate "
    .. "trim try turn unblock unpack use vaccinate visit walk warm watch weed wipe work new more another spare"):gmatch("%S+") do
    LIKE_A_JOB[word] = true
end
-- Whether these words begin with something to do.
function C.begins_job(w) return starts_job(w, 1) or w[1] ~= nil and LIKE_A_JOB[w[1].key] ~= nil end

-- Who takes somebody somewhere, and what may follow the name then: "drive Helga to the
-- station", "take Theo home", and not "bring Theo a jumper". FETCH[verb] is true when
-- anything may follow.
local FETCH, WAY = {}, {}
for word in ("pick picks picking collect collects fetch fetches drop drops"):gmatch("%S+") do FETCH[word] = true end
for word in ("drive drives take takes bring brings accompany accompanies visit visits"):gmatch("%S+") do FETCH[word] = "way" end
for word in ("to from home at off in back up out there after for"):gmatch("%S+") do WAY[word] = true end

-- What is eaten for dinner, when a line has nothing but this and a day.
local DISHES = {}
for word in ("pizza pasta spaghetti lasagne lasagna tacos taco burritos curry risotto soup stew chilli chili burgers burger noodles "
    .. "ramen sushi pancakes omelette omelettes quiche goulash gnocchi ravioli tortellini schnitzel casserole paella fajitas "
    .. "raclette fondue wraps quesadillas quesadilla nuggets kebab kebabs frittata shakshuka gyros salad roast leftovers takeaway falafel dumplings meatballs moussaka gulasch enchiladas couscous stroganoff carbonara bolognese bolognaise"):gmatch("%S+") do DISHES[word] = true end

-- What stands on a shopping list when it is typed alone. The list itself knows more.
local STAPLES = {}
local PACKS = { pint = true, pints = true, litre = true, litres = true, liter = true, liters = true, carton = true, cartons = true, tub = true, tubs = true, punnet = true, punnets = true, slices = true, pack = true, packs = true, packet = true, packets = true, tin = true, tins = true, bottle = true, bottles = true, bag = true, bags = true, box = true, boxes = true, jar = true, jars = true, loaf = true, loaves = true, bunch = true, roll = true, rolls = true }
for _, name in ipairs({ "milk", "butter", "bread", "eggs", "cheese", "yoghurt", "yogurt", "cream", "flour", "sugar", "salt", "oil", "olive oil",
    "vinegar", "rice", "potatoes", "onions", "garlic", "tomatoes", "carrots", "apples", "bananas", "lemons", "oranges", "cucumber", "coffee",
    "tea", "juice", "orange juice", "beer", "wine", "chocolate", "biscuits", "crisps", "cereal", "honey", "jam", "ketchup", "mustard", "ham",
    "sausages", "tuna", "toothpaste", "toothbrushes", "shampoo", "soap", "deodorant", "tissues", "toilet paper", "toilet roll", "kitchen roll",
    "washing powder", "washing-up liquid", "detergent", "dishwasher tablets", "bin bags", "nit comb", "rolls", "sponges", "washing up sponges", "pasta sauce", "tomato sauce", "lightbulbs", "lightbulb", "nappies", "batteries", "light bulbs", "plasters",
    "parmesan", "chicken", "fish fingers", "spinach", "broccoli", "satsumas", "clementines", "mandarins", "sun cream", "peppers", "mushrooms", "pasta", "noodles", "lentils", "water", "ice cream", "sunscreen", "cat food", "cat litter", "dog food", "cling film", "baking paper", "tin foil",
    "wrapping paper", "tape", "sticky tape", "candles", "napkins", "wipes", "wet wipes", "washing up liquid", "washing-up liquid", "dish soap", "fabric softener", "rinse aid",
    "hoover bags", "vacuum bags", "bin liners", "dishwasher salt", "toast", "mince", "bacon", "salami", "eggs", "cream cheese", "sour cream", "oat milk", "almond milk", "cottage cheese", "egg noodles", "rice noodles", "brown sugar",
    "apple juice", "apple sauce", "tomato sauce", "tomato puree", "tomato paste", "vegetable stock", "chicken stock", "stock cubes", "chicken breast", "chicken nuggets", "garlic bread",
    "brown bread", "white bread", "rye bread", "sweet potatoes", "spring onions", "kidney beans", "baked beans", "chopped tomatoes", "tinned tomatoes", "dark chocolate", "hot chocolate",
    "milk chocolate", "chocolate milk", "chocolate biscuits", "green tea", "black tea", "sparkling water", "red wine", "white wine", "rice cakes", "baby food", "baby milk", "formula milk",
    "snacks", "treats", "cotton pads", "cotton buds", "nail varnish", "hairspray", "hair ties", "mouthwash", "toothbrush", "toothpicks", "matches", "firelighters", "rubber gloves", "birthday napkins", "paper napkins", "party bags", "greaseproof paper", "freezer bags", "sandwich bags",
    "stamps", "printer ink", "ink cartridges", "printer paper", "a4 paper", "nappy bags", "wraps", "cough medicine", "envelopes", "glue", "glue sticks", "superglue", "sellotape", "calpol", "nurofen", "ibuprofen", "paracetamol", "aspirin", "painkillers", "cough syrup", "nose spray", "vitamins", "bandages", "tick tweezers", "band aids", "band-aids", "vitamin c", "vitamin d", "birthday candles", "coffee filters", "coffee filter", "tea filters", "dishwasher salt", "food colouring", "sprinkles" }) do STAPLES[name] = true end

-- What a family calls its grandparents. It means somebody when there is only one of them;
-- every other name stands on the person's page, under "Also called".
local FAMILY = { mum = "parent", mummy = "parent", mom = "parent", mama = "parent", dad = "parent", daddy = "parent", papa = "parent" }
for word in ("grandma granny gran nana oma omi grandpa grandad granddad gramps opa grandmother grandfather"):gmatch("%S+") do FAMILY[word] = "grandparent" end

-- "Lena wants to go home", "Theo wants more", and what is made for a birthday, not given.
local NO_WISH = {}
for word in ("to out in off up back us me him her them it that this more nothing help invitation invitations balloons candles decoration decorations table food snacks "
    .. "cakes muffins cookies biscuits guests list time money ready"):gmatch("%S+") do NO_WISH[word] = true end

-- Whether what somebody is also called settles what the children say: Helga, who is "Mum",
-- is still the only "Oma", and one who is "Nana" is not.
local function named_as_grandparent(p)
    for word in pairs(p.called or {}) do if FAMILY[word] == "grandparent" then return true end end
    return false
end

-- The person whose name starts with this word, or who is also called that, when it is
-- exactly one.
local function person_named(people, key)
    key = key:gsub("^@", ""):gsub("'s$", ""):gsub("\226\128\153s$", "")
    if #key < 2 or people and people.not_ours and people.not_ours[key] then return nil end
    local hit = nil
    for _, p in ipairs(people or {}) do
        local first = tostring(p.name or ""):match("^%S+")
        if first and first:lower() == key then
            if hit then return nil end
            hit = p
        end
    end
    for _, p in ipairs(not hit and people or {}) do
        if p.called and p.called[key] then
            if hit then return nil end
            hit = p
        end
    end
    for _, p in ipairs(not hit and FAMILY[key] == "grandparent" and people or {}) do
        if p.role == "grandparent" and not named_as_grandparent(p) then
            if hit then return nil end
            hit = p
        end
    end
    return hit
end
C.person_named = person_named

-- { [id] = { "helga", "oma" } }: every word that means one of them, for the script, which
-- ticks who a memory names.
function FH.capture.words_for(people)
    local out, words = {}, {}
    for word in pairs(FAMILY) do words[word] = true end
    for _, p in ipairs(people) do
        out[p.id] = {}
        words[tostring(p.name or ""):match("^%S*"):lower()] = true
        for word in pairs(p.called or {}) do words[word] = true end
    end
    for _, word in ipairs(FH.util.sorted_keys(words)) do
        local p = person_named(people, word)
        if p then table.insert(out[p.id], word) end
    end
    return out
end

-- Who has to do it. Only forms that hand a job over count and are taken out of
-- the title: "Jonas: ...", "... (Jonas)", "@Jonas", "Jonas has to ...". A name
-- inside the sentence ("call Theo's teacher") is part of what has to be done.
local HANDOVER = { ["to"] = 1, ["should"] = 1, ["must"] = 1 }
-- "me" is whoever types (`me`, when the hub knows who that is).
local function assignee(w, people, me)
    if #w > 3 and w[1].key == "remind" and w[2].key == "me" and w[3].key == "to" then return me, 1, 3 end
    if #w > 3 and w[1].key == "i" and (w[2].key == "have" or w[2].key == "need") and w[3].key == "to" then return me, 1, 3 end
    if #w > 2 and w[1].key == "i" and w[2].key == "must" then return me, 1, 2 end
    -- "We need to fix the tap", "someone has to call the plumber": still nobody's.
    if #w > 3 and (w[1].key == "we" or w[1].key == "someone" or w[1].key == "somebody") and (w[2].key == "need" or w[2].key == "needs" or w[2].key == "have" or w[2].key == "has") and w[3].key == "to" then return nil, 1, 3 end
    if #w > 2 and (w[1].key == "we" or w[1].key == "someone" or w[1].key == "somebody") and (w[2].key == "must" or w[2].key == "should") then return nil, 1, 2 end
    if #w > 1 and w[1].raw:lower() == "me:" then return me, 1, 1 end
    for i, word in ipairs(w) do
        if word.raw:match("^@") or word.raw:match("^%(.+%)[%.,]?$") then
            local p = person_named(people, word.key)
            if p then return p, i, 1 end
        end
    end
    if #w > 3 and (w[1].key == "remind" or w[1].key == "tell") and w[3].key == "to" then
        local p = person_named(people, w[2].key)
        -- Helga does not live here: telling her is the job.
        if p and (w[1].key == "remind" or p.home) then return p, 1, 3 end
    end
    if w[1] and #w > 1 then
        local p = person_named(people, w[1].key)
        if p and w[1].raw:match(":$") then return p, 1, 1 end
        -- "Theo to Helga" is where he goes.
        if p and HANDOVER[w[2].key] and #w > 2 and not person_named(people, w[3].key) and (w[2].key ~= "to" or VERBS[w[3].key] or LIKE_A_JOB[w[3].key] or not w[1].raw:find("^%l")) then return p, 1, 2 end
        if p and #w > 3 and (w[2].key == "has" or w[2].key == "needs") and w[3].key == "to" then return p, 1, 3 end
    end
    return nil
end

-- "Helga picks up Theo", "drive Lena to climbing", "Theo pickup", "Theo to Helga":
-- who is taken along, and by whom when the line says so.
local function fetching(w, people)
    local function named(i) return w[i] and not w[i].key:find("['\226]") and person_named(people, w[i].key) or nil end
    for i = 1, #w do
        local how, who, by = FETCH[w[i].key], nil, nil
        if w[i].key == "who" then return nil end
        if how then
            local at = w[i + 1] and w[i + 1].key == "up" and i + 2 or i + 1
            who = named(at)
            if how == "way" and who and w[at + 1] and not WAY[w[at + 1].key] then who = nil end
        elseif w[i].key == "pickup" or w[i].key == "pick-up" then
            who = named(i - 1) or named(i + 1)
            -- "Jonas pickup Theo"
            if named(i - 1) and named(i + 1) and not w[i + 1].behind then who, by = named(i + 1), named(i - 1) end
        elseif w[i].key == "to" and i == 2 then
            who, by = named(1), named(3)
            if not by then who = nil end
        end
        for k = 1, who and not by and i - 1 or 0 do
            local p = named(k)
            if p and p.id ~= who.id then by = p end
        end
        -- "Jonas pick up Theo" is said to somebody, "Helga picks up Theo" is settled.
        if who then return who, by, not how or w[i].key:match("s$") ~= nil end
    end
    return nil
end

C.fetching = function(text, people) return fetching(words_of(text), people) end

-- The first person mentioned anywhere, and left in the text.
local function mentioned(w, people)
    for _, word in ipairs(w) do
        local p = person_named(people, word.key)
        if p then return p end
    end
    return nil
end
C.mentioned = function(text, people) return mentioned(words_of(text), people) end

-- Everybody a text names, in the order they come up.
function C.all_mentioned(text, people)
    local out, seen = {}, {}
    for _, word in ipairs(words_of(text)) do
        local p = person_named(people, word.key)
        if p and not seen[p.id] then
            seen[p.id] = true
            out[#out + 1] = p
        end
    end
    return out
end

-- The same for a memory, with whoever writes it: "Papa and me on the ferry", "Lena and I baked".
-- "Theo told me" is about Theo.
function C.all_about(text, people, me)
    local out, w = C.all_mentioned(text, people), words_of(text)
    for i, word in ipairs(w) do
        local before, after = w[i - 1] and w[i - 1].key or "", w[i + 1] and w[i + 1].key or ""
        if me and (word.key == "me" or word.key == "i") and (before == "and" or before == "&" or before == "with" or i == 1 and (after == "and" or after == "&")) then
            for _, p in ipairs(out) do if p.id == me.id then return out end end
            out[#out + 1] = me
            return out
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- Days gone by, for memories
-- ---------------------------------------------------------------------------

-- Words before a day that make it another one than the day it happened.
local NOT_THAT_DAY = {}
for word in ("next every each coming by before until till for due about since than after"):gmatch("%S+") do NOT_THAT_DAY[word] = true end
local AGO = { day = 1, days = 1, week = 7, weeks = 7 }

-- The day n months before, the last one of a shorter month.
local function months_back(today, n)
    local y, m, d = D.parse(today)
    local index = y * 12 + m - 1 - n
    y, m = math.floor(index / 12), index % 12 + 1
    return y >= D.MIN_YEAR and D.fmt(y, m, math.min(d, D.days_in_month(y, m))) or nil
end

-- A day and month as the last one that has been, or of the year that stands there.
local function latest(year, m, d, today)
    local y = D.parse(today)
    if year then
        local iso = ymd(year, m, d)
        return iso and D.diff(iso, today) >= 0 and iso or nil
    end
    for back = 0, 4 do
        local iso = ymd(y - back, m, d)
        if iso and D.diff(iso, today) >= 0 then return iso end
    end
    return nil
end

-- The day at position i: iso, the words used, and whether it can only be a past one. Where
-- the words say outright which day it was, and not only "Sunday", also by how many days they
-- may be off, and whether they leave the year open.
local function past_at(w, i, today)
    local key, lead = w[i].key, w[i - 1] and w[i - 1].key or ""
    local k2, k3 = w[i + 1] and w[i + 1].key or "", w[i + 2] and w[i + 2].key or ""
    key = key:gsub("%.+$", "")
    k2 = k2:gsub("%.+$", "")
    k3 = k3:gsub("%.+$", "")
    if key == "day" and k2 == "before" and k3 == "yesterday" then return D.add(today, -2), 3, true, 0 end
    if key == "yesterday" then return D.add(today, -1), 1, true, 0 end
    if key == "last" and k2 == "night" then return D.add(today, -1), 2, true, 1 end
    if key == "last" and k2 == "week" then return D.add(today, -7), 2, true, 7 end
    if key == "last" and k2 == "weekend" then
        local back = (D.weekday(today) - 6) % 7
        return D.add(today, -(back < 2 and back + 7 or back)), 2, true, 3
    end
    if key == "today" or key == "tonight" or key == "this" and (k2 == "morning" or k2 == "afternoon" or k2 == "evening") then
        return today, key == "this" and 2 or 1, false, 0
    end
    if k3 == "ago" then
        local n = tonumber((key:match("^%d+$"))) or NUMBERS[key] or key == "an" and 1
        if n and n <= 5000 then
            if AGO[k2] then return D.add(today, -n * AGO[k2]), 3, true, AGO[k2] == 7 and 7 or 3 end
            if k2:match("^months?$") then return months_back(today, n), 3, true, 31 end
            if k2:match("^years?$") then return months_back(today, n * 12), 3, true, 366 end
        end
    end
    local at = key == "last" and 1 or 0
    local day = WEEKDAYS[at == 1 and k2 or key]
    if day and (at == 1 or lead == "on" or R.short_day(w, i) == true) then
        local back = (D.weekday(today) - day) % 7
        return D.add(today, back == 0 and -7 or -back), 1 + at, at == 1, at == 1 and 0 or nil
    end
    if key:match("^%d%d%d%d%-%d%d%-%d%d$") and D.parse(key) then
        return D.diff(key, today) >= 0 and key or nil, 1, true, 0
    end
    -- "12.8.", "12/8/2025". Without a year a number needs the "on": "3/4 of the cake".
    local d, m, y = key:match("^(%d%d?)[%./](%d%d?)[%./](%d%d%d?%d?)$")
    if d and full_year(y) then return latest(full_year(y), tonumber(m), tonumber(d), today), 1, true, 0 end
    d, m = key:match("^(%d%d?)[%./](%d%d?)$")
    if d and lead == "on" then return latest(nil, tonumber(m), tonumber(d), today), 1, false, 3, true end
    -- "12 August", "the 12th of August 2024", "August 12"
    d = key:match("^(%d%d?)$") or key:match("^(%d%d?)[snrt][tdh]$")
    local used, name = 2, w[i + 1]
    if d and k2 == "of" then used, name = 3, w[i + 2] end
    if not d then
        d = k2:match("^(%d%d?)$") or k2:match("^(%d%d?)[snrt][tdh]$")
        name = w[i]
    end
    local month = d and name and MONTHS[(name.key:gsub("%.+$", ""))]
    -- "2 may come" is no day.
    if not month or not name.raw:match("^%p*%u") then return nil end
    y = w[i + used] and w[i + used].key:match("^([12]%d%d%d)%.*$") or nil
    return latest(y and tonumber(y), month, tonumber(d), today), used + (y and 1 or 0), y ~= nil, y and 0 or 3, y == nil
end

-- Where what somebody says begins, in words, or nil: a day in it is part of the saying.
-- "Theo says tomorrow is made of yesterday", "Lena: on Monday I am a horse". The day of the
-- telling itself is none of it: "Theo said yesterday that ...", "what Theo said on Sunday".
C.SPEAKS = " says said asks asked thinks thought tells told believes whispers whispered explains explained announces announced "
function C.saying_from(w, today)
    if w[1] and w[1].raw:find("^%u%a+:$") and not WEEKDAYS[w[1].key] and not MONTHS[w[1].key] then return 2 end
    for i = 1, #w do
        local wish = w[i].key == "wants" and w[i + 1] and w[i + 1].key == "to"
        if wish or C.SPEAKS:find(" " .. w[i].key .. " ", 1, true) then
            local at = i + 1
            if w[at] and (" us me him her them everybody everyone "):find(" " .. w[at].key .. " ", 1, true) then at = at + 1 end
            if w[at] and w[at].key == "on" then at = at + 1 end
            local iso, used = nil, nil
            if w[at] and not wish and not w[i].key:find("s$") then iso, used = past_at(w, at, today) end
            local after = iso and w[at + used]
            if iso and (not after or w[at + used - 1].raw:find("[,:]$") or (" that if why whether how what where when who because "):find(" " .. after.key .. " ", 1, true)) then
                return at + used
            end
            return i + 1
        end
    end
    return nil
end

-- The day a memory tells of: "on Sunday" is the last one that has been. Returns the
-- day, the words that say so, whether they can only mean a past day, and what past_at says
-- of how sure they are; nil without one. What somebody says or asks is no date (C.saying_from),
-- in quotes or without them.
function C.past_day(text, today)
    local w, before = C.told_part(text, today)
    for i = 1, before do
        local lead = w[i - 1] and w[i - 1].key or ""
        if lead == "the" and w[i - 2] then lead = w[i - 2].key end
        local iso, used, past, slack, yearless = past_at(w, i, today)
        -- "Finish the soup from yesterday" is no day, "from Friday to Sunday" is one.
        if iso and not NOT_THAT_DAY[lead] and not (past and lead == "from") then
            local said = {}
            if w[i - 1] and w[i - 1].key == "on" then said[1] = "on" end
            for k = i, i + used - 1 do said[#said + 1] = k == i + used - 1 and w[k].raw:gsub("[%p]+$", "") or w[k].raw end
            return iso, table.concat(said, " "), past, slack, yearless
        end
    end
    return nil
end

-- The words of a text that can name its day, and up to which they do: not what is said in it.
function C.told_part(text, today)
    text = tostring(text or ""):gsub('"[^"]*"', " \1 "):gsub("\226\128\156.-\226\128\157", " \1 ")
    local w = words_of(text)
    return w, (C.saying_from(w, today) or #w + 1) - 1
end

-- The same for what is kept as a memory, also where the words name no single day: "Christmas
-- 2024 at Helga's", "in August". The last value is then what R.around says of it. Not for
-- telling whether a line is a memory: "in August" is as often the next one.
function C.day_told(text, today)
    local iso, said, past, slack, yearless = C.past_day(text, today)
    if slack and not yearless then return iso, said, past, slack end
    local w, before = C.told_part(text, today)
    while #w > before do table.remove(w) end
    local about = R.around(w, today)
    if not about or iso and not about.year then return iso, said, past, slack, yearless end
    -- "12 August at the lake, 2024"
    if yearless then
        local _, m, d = D.parse(iso)
        local there = ymd(about.year, m, d)
        if there and there <= today then return there, said, true, 3 end
        return iso, said, past, slack, yearless
    end
    return about.day, about.said, false, nil, nil, about
end

-- Whether a day is one of the time that R.around found.
function C.fits(about, day)
    local y, m, d = D.parse(day)
    if about.near then
        local there = about.year and day or ymd((D.parse(about.day)), m, d) or day
        return math.abs(D.diff(there, about.day)) <= about.near
    end
    return (not about.year or y == about.year) and (not about.months or about.months[m] == true)
end

-- Words in front of a day at the end of a line that need it: "better than yesterday".
local HOLDS_DAY = {}
for word in ("from than like since until till by before after of as for about and or & next every each was is are were be not only"):gmatch("%S+") do HOLDS_DAY[word] = true end

-- "baked cookies yesterday" reads oddly in an album years later, where the day stands beside
-- it: the text without a relative day at its very end or start, when that is the day it is
-- kept under, and the words that went. What somebody said, a story of several lines and a
-- line that would not read any more keep theirs.
function C.without_day(text, date, today)
    if text:find('["\n]') or text:find("\226\128[\152\156]") or text:find("^%s*%S+:%s") then return text end
    local w = words_of(text)
    for _, word in ipairs(w) do if C.SPEAKS:find(" " .. word.key .. " ", 1, true) then return text end end
    -- The last word of the day that starts at i, or nil.
    local function relative(i)
        local iso, used = past_at(w, i, today)
        if iso ~= date then return nil end
        local key, lead = w[i].key:gsub("%.+$", ""), w[i - 1] and w[i - 1].key
        local named = key == "yesterday" or key == "today" or key == "day" or used == 3 and w[i + 2].key:find("^ago")
            or WEEKDAYS[key] and lead == "on" or key == "last" and WEEKDAYS[(w[i + 1].key:gsub("%.+$", ""))]
        return named and i + used - 1 or nil
    end
    local function without(from, to)
        local kept, said = {}, {}
        for i, word in ipairs(w) do table.insert(i >= from and i <= to and said or kept, word.raw) end
        return kept, (table.concat(said, " "):gsub("[%p]+$", ""))
    end
    for i = math.max(3, #w - 2), #w do
        local first = i
        if w[i - 1].key == "on" or w[i - 1].key == "the" then first = i - 1 end
        if relative(i) == #w and first > 2 and w[i].raw:find("^%w") then
            if HOLDS_DAY[w[first - 1].key] then return text end
            local kept, said = without(first, #w)
            kept[#kept] = kept[#kept]:gsub("[,;%-]+$", "") .. w[#w].raw:match("[%.!%?]*$")
            return table.concat(kept, " "), said
        end
    end
    local at = w[1] and (w[1].key == "on" or w[1].key == "the") and 2 or 1
    local last = w[at] and relative(at)
    local nxt = last and w[last + 1]
    -- "Today is his birthday" needs its day, "Yesterday we baked" does not.
    if nxt and #w - last > 1 and w[last].raw:find("^%a") and (w[last].raw:find(",$") or nxt.raw:find("^%u")
        or (" we i he she they the our my his her a an everybody everyone "):find(" " .. nxt.key .. " ", 1, true)) then
        local kept, said = without(1, last)
        local rest = table.concat(kept, " ")
        return text:find("^%u") and (rest:gsub("^%l", string.upper)) or rest, said
    end
    return text
end

-- Verbs that tell a story. The regular ones end in -ed, and so do a few other words.
local TOLD = {}
for word in ("was were had went came saw ran swam rode ate drank slept fell made got gave took brought built broke caught drew drove "
    .. "flew found forgot grew heard hid hit held kept knew learnt lost met put read sang sat sold spoke spent stood stole swept "
    .. "led beat dug blew shook taught threw told thought understood woke won wore wrote did danced said"):gmatch("%S+") do TOLD[word] = true end
local NOT_TOLD = {}
for word in ("need feed bed red seed weed speed shed sled invited booked planned scheduled expected supposed hundred naked wicked allowed"):gmatch("%S+") do NOT_TOLD[word] = true end
local function told(key)
    return TOLD[key] or #key > 3 and key:match("ed$") ~= nil and not NOT_TOLD[key]
end
local TELLERS = { we = true, i = true, he = true, she = true, they = true, kids = true, children = true, everybody = true, everyone = true }
for word in ("grandma grandpa granny grandad nana nan mum mom mama dad daddy papa oma opa omi opi auntie aunt uncle"):gmatch("%S+") do TELLERS[word] = "family" end

-- Whether a line without a kind tells of something that has been: "Lena swam 25 metres
-- yesterday", and with a day that could be a coming one only when somebody did
-- something then: "Theo rode without stabilisers on Sunday", not "Theo dentist Friday".
local function tells(w, text, people, today)
    -- "fri dentist jonas cancelled" is about the day to come.
    if w[#w] and w[#w].key:find("^cancell?ed%p*$") then return false end
    -- "Theo packed lunch Friday" is what he needs then.
    for i = 2, #w - 1 do if w[i].key == "packed" and w[i + 1].key:find("^lunch") then return false end end
    local _, said, past = C.past_day(text, today)
    if not said then return false end
    if past then
        if mentioned(w, people) then return true end
        for _, word in ipairs(w) do if told(word.key) then return true end end
        return false
    end
    for i = 2, #w do
        -- "we all went to the lake 3 August"
        local who = i - 1
        while who > 1 and C.ADVERBS[w[who].key] do who = who - 1 end
        if told(w[i].key) and R.short_day(w, i) ~= true and (TELLERS[w[who].key] or person_named(people, w[who].key)) then return true end
    end
    return false
end

-- The same without a day: "Lena and Theo built a snowman", "We had pancakes on the balcony".
-- A wrong to-do costs a tap and a wrong memory a missed appointment, so what can be read as
-- a job, or as news that asks for one, stays a to-do and gets the offer.
local set_of = R.set_of
-- The same in the present, or news to be seen to: "Theo left his jacket at school".
local UNCLEAR = set_of("read put hit cut set let shut left lost broke forgot brought sold spent told said sent paid took got needed used wanted missed "
    .. "called phoned rang emailed texted mailed cancelled canceled ordered agreed promised offered borrowed lent returned signed packed finished "
    .. "moved changed closed ended expired failed leaked allowed tired bored worried scared excited interested injured enrolled registered confirmed "
    .. "accepted approved rejected referred required recommended reminded asked named hired rented reserved arranged posted delivered collected "
    .. "vaccinated infected swollen bed-ridden related")
-- What only the living do, for a name the hub does not know: Oskar is the cat.
C.LIVELY = set_of("slept sang danced swam ate drank rode caught stole hid drew snored licked crawled climbed jumped chased laughed giggled smiled "
    .. "cried hugged kissed cuddled purred played splashed barked whispered shouted yawned sneezed ran woke visited watched learned helped loved enjoyed invented discovered")
-- A verb and what must not come after it: "had to", "ran out of milk", "was invited".
local NOT_AFTER = { had = set_of("to"), did = set_of("not"), ran = set_of("out"), grew = set_of("out"), went = set_of("missing off down"),
    was = set_of("to out due late off missing"), were = set_of("to out due late off missing") }
-- "Theo climbed trees" tells what he did; "Lena lined paper" and "Theo coloured pencils" are things.
C.MADE_SO = set_of("lined ruled squared coloured colored striped padded hooded quilted insulated fitted framed wrapped labelled labeled laminated printed "
    .. "sharpened recycled iced dried boiled peeled grated cooked sliced smoked roasted salted toasted stuffed minced canned tinned pickled shredded chopped ironed washed")
-- After such a word one of these says that it is a verb all the same.
C.AFTER_ED = set_of("a an the his her their our my its this that all every both some so very too up down off out over under in into on onto at "
    .. "through across around along to with without for from like and again twice alone together himself herself themselves until when while because as after him them us me it")
C.ADVERBS = set_of("just finally really even also almost nearly suddenly both all secretly proudly quietly always never")
-- What somebody did just then, said behind the rest: "Lena's first lead climb, she laughed".
C.MOVED = set_of("laughed giggled smiled cried grinned beamed cheered danced sang jumped hugged screamed squealed whispered")
C.MILESTONES = set_of("day days tooth step steps word words snow smile laugh time night goal swim ride climb haircut sentence crawl route")

-- "Lena's first lead climb today!", and not "Lena's first swimming lesson today" or one at 15:00.
function C.first_today(w, people)
    if not w[#w].key:find("^today%p*$") or #w > 7 or not person_named(people, w[1].key) or w[2].key ~= "first" or #w < 4 then return false end
    for i = 3, #w - 1 do
        local key = w[i].key
        if OUTING[key] and key ~= "with" or VERBS[key] and i < #w - 1 or LIKE_A_JOB[key] == "anywhere" or time_at(w, i)
            or (" lesson class course appointment practice training match session check-up checkup shift exam test payment instalment "):find(" " .. key .. " ", 1, true) then return false end
    end
    return true
end

-- "Theo tooth fell out": something of theirs, and what became of it by itself.
function C.fell_out(w, from)
    for i = from + 1, math.min(from + 2, #w) do
        local key, nxt = w[i].key, w[i + 1] and w[i + 1].key or ""
        if key == "tooth" and nxt == "out" and i + 1 == #w then return true end
        if (key == "fell" or key == "came" or key == "popped") and (nxt == "out" or nxt == "through") or key == "hatched" or key == "melted" then return true end
    end
    return false
end

-- "Today was the best day of the holidays", "Sunday was lovely", and not "today was supposed to be bin day" or "today was
-- fun, call Helga".
function C.day_was(w, today)
    local at = (w[1].key == "today" or WEEKDAYS[w[1].key]) and 2 or w[1].key == "this" and w[2] and (" morning afternoon evening weekend week "):find(" " .. w[2].key .. " ", 1, true) and 3 or nil
    if not at or not w[at] or w[at].key ~= "was" or not w[at + 1] then return false end
    local nxt = w[at + 1].key
    if NOT_AFTER.was[nxt] or NOT_TOLD[nxt] or UNCLEAR[nxt] or nxt == "meant" then return false end
    for i = at + 1, #w do
        if time_at(w, i) or repeat_at(w, i, today) or LIKE_A_JOB[w[i].key] == "anywhere" or w[i].key == "please" or w[i].key == "don't"
            or VERBS[w[i].key] and (w[i - 1].raw:find("[,;:%.%-!]$") or w[i - 1].key == "and" or w[i - 1].key == "so" or w[i - 1].key == "then") then return false end
    end
    return true
end

-- "Theo reads his first book on his own", "theo first word read alone today": what somebody does
-- for the first time or alone, with no day to come, no time and no appointment in it.
C.ALONE = set_of("own alone himself herself")
C.FIRSTS = set_of("tooth teeth step steps word words smile goal")
function C.first_time(w, people, today)
    -- "theo first wobbly tooth", "lena got into the choir"
    if #w > 2 and #w < 6 and person_named(people, w[1].key) then
        if w[2].key == "first" and C.FIRSTS[w[#w].key:gsub("%p+$", "")] then return true end
        if w[2].key == "got" and w[3].key == "into" and w[5] and not C.TROUBLE[w[#w].key] and w[#w].key ~= "fight" and w[#w].key ~= "trouble" then return true end
    end
    if #w < 4 or not person_named(people, w[1].key) or VERBS[w[2].key] or LIKE_A_JOB[w[2].key] then return false end
    -- "lena lead climbed for the first time without falling"
    local time = false
    for i = 3, #w - 3 do time = time or w[i].key == "for" and w[i + 1].key == "the" and w[i + 2].key == "first" and w[i + 3].key:find("^time%p*$") ~= nil or false end
    local first, alone, said = time, false, w[2].key:find("[^s]s$") ~= nil or told(w[2].key) or time and told(w[3].key)
    for i = 2, #w do
        local key, iso = w[i].key, date_at(w, i, today)
        if iso and iso ~= today or time_at(w, i) or MONTHS[key] and key ~= "may" or C.TROUBLE[key] or LIKE_A_JOB[key] == "anywhere" or OUTING[key] and key ~= "with" and key ~= "night"
            or (" lesson appointment dentist doctor practice training match session shift exam test payment wants asks gets must can wants "):find(" " .. key .. " ", 1, true)
            or VERBS[key] and w[i - 1].raw:find("[,;:%.!]$") then return false end
        first = first or (key == "first" or key == "1st") and i < 6 and w[i + 1] ~= nil or false
        alone = alone or C.ALONE[key] and (key ~= "own" or w[i - 1].key == "his" or w[i - 1].key == "her") or false
    end
    -- "theo first day no stabilisers!!"
    return said and (first or alone) or first and (alone or w[#w].raw:find("!!$") ~= nil or #w == 4 and w[3].key == "day")
end

-- News that is only a joy, though its verb can be news to be seen to: "Lena got her orange belt",
-- "Lena broke her own record", "Theo finished the puzzle", and not "Theo finished the milk".
C.EARNED = set_of("belt badge medal prize certificate trophy award diploma record star sticker solo role")
function C.joy(w, at)
    local verb, last = w[at].key, w[#w].key:gsub("%p+$", "")
    if verb == "got" or verb == "broke" then
        for i = at + 1, math.min(#w, at + 4) do
            if C.EARNED[(w[i].key:gsub("%p+$", ""))] and (i == #w or w[i].raw:find("%p$") or C.AFTER_ED[w[i + 1].key] or w[i + 1].key == "today") then
                return (verb == "broke") == (w[i].key:find("^record") ~= nil)
            end
        end
        return false
    end
    return verb == "finished" and not C.staple(last) and not C.MEDICINE[last]
end

-- "So proud of Lena today", "Theo cooked pancakes himself", "Theo first day without training
-- wheels", "Theo's first swimming badge": a proud moment, whatever else is in the line.
C.SELF = set_of("himself herself themselves myself ourselves")
function C.proud(w, people, today)
    if starts_job(w, 1) or LIKE_A_JOB[w[1].key] then return false end
    local of, own, first = false, false, #w > 2 and person_named(people, w[1].key) and w[2].key == "first" and w[#w]
    for i = 1, #w do
        local key, iso = w[i].key, date_at(w, i, today)
        if iso and iso ~= today or time_at(w, i) or C.TROUBLE[key] or LIKE_A_JOB[key] == "anywhere" or C.NO_START[key] and key == "later" or i > 1 and VERBS[key] and w[i - 1].raw:find("[,;:%.!]$") then return false end
        of = of or key == "proud" and w[i + 1] ~= nil and w[i + 1].key == "of" or false
        own = own or i > 3 and C.SELF[key] and (told(w[2].key) or told(w[3].key)) and (person_named(people, w[1].key) or TELLERS[w[1].key]) and true or false
    end
    if first and (first.key == "today" or first.key == "yesterday") and #w > 3 then first = w[#w - 1] end
    -- "Theo first time on a horse"
    if w[2] and w[2].key == "first" and w[3] and w[3].key == "time" and w[4] and person_named(people, w[1].key) then return true end
    return of or own or first and (C.EARNED[first.key] or first.key:find("^%d[abc]%+?$") or C.MILESTONES[w[3].key] and w[4] and w[4].key == "without") and true or false
end

local function happened(w, text, people, today)
    -- "theos first tooth fell out"
    if #w > 3 and w[1].key:find("%as$") and w[2].key == "first" and not person_named(people, w[1].key) and person_named(people, w[1].key:sub(1, -2)) and C.fell_out(w, 3) then return true end
    if #w == 0 then return false end
    if text:lower():find("i love you", 1, true) then return true end
    -- "jonas burnt the pancakes and we laughed", "lena taller than helga now!"
    if #w > 3 and (w[#w].key:find("^laughed") and w[#w - 1].key == "we" or w[1].key == "we" and text:lower():find("%sand%s+laughed") and not C.dated(w) or w[#w - 1].key == "so" and w[#w].key:find("^happy%p*$") and not starts_job(w, 1)
        or person_named(people, w[1].key) and w[2].key == "proud" and (" he she of that they "):find(" " .. w[3].key .. " ", 1, true) or person_named(people, w[1].key) and C.PROUD[w[2].key] and w[3].key == "than") then return true end
    -- "mia and lena giggling all night"
    for i = 2, math.min(#w, 4) do if C.MERRY[w[i].key] and (i > 2 or person_named(people, w[1].key) or w[1].key == "kids") and not C.dated(w) and not starts_job(w, 1) then return true end end
    -- "theo named the snowman kevin"
    if w[4] and person_named(people, w[1].key) and w[2].key == "named" and (" the his her a my our "):find(" " .. w[3].key .. " ", 1, true) then return true end
    -- "oskar asleep in the laundry basket", "theos word of the day: snozzle"
    for i = 2, math.min(#w - 1, 4) do if w[i].key == "asleep" and (" in on under behind at next "):find(" " .. w[i + 1].key .. " ", 1, true) and not starts_job(w, 1) then return true end end
    if text:lower():find("word of the day%p?%s+%S") then return true end
    if #w < 2 or text:find("%?%s*$") or not w[1].raw:find("%a[,']?") or w[1].raw:find(":$") then return false end
    if C.day_was(w, today) or C.first_today(w, people) or C.proud(w, people, today) or C.first_time(w, people, today) then return true end
    local first, booked = false, false
    for i = 1, #w do
        local iso, _, certain = date_at(w, i, today)
        if iso and (certain or LEAD_WORDS[w[i - 1] and w[i - 1].key or ""]) or time_at(w, i) or repeat_at(w, i, today) then return false end
        if LIKE_A_JOB[w[i].key] == "anywhere" or w[i].key == "please" or w[i].key == "remember" or w[i].key == "don't" then return false end
        -- "Theo fell, call Helga"
        local before = w[i - 1]
        if before and VERBS[w[i].key] and (before.raw:find("[,;:%.%-!]$") or before.key == "and" or before.key == "so" or before.key == "then") then return false end
        first = first or w[i].key == "first"
        booked = booked or OUTING[w[i].key] and w[i].key ~= "with" or false
    end
    local one = w[1].key
    if C.wonders(w) then return true end
    -- "such a nice evening", "funny day", "lena is reading to theo so sweet"
    if one == "such" and w[2].key == "a" and #w > 2 or #w == 2 and (" funny lovely nice great perfect wonderful good crazy beautiful "):find(" " .. one .. " ", 1, true) and (" day evening weekend morning afternoon "):find(" " .. w[2].key:gsub("%p+$", "") .. " ", 1, true)
        or #w > 3 and w[#w - 1].key == "so" and (" sweet cute funny lovely proud nice "):find(" " .. w[#w].key:gsub("%p+$", "") .. " ", 1, true) and not starts_job(w, 1) then return true end
    -- "Best pancakes ever"
    if (" best worst funniest loveliest biggest longest silliest nicest "):find(" " .. one .. " ", 1, true) and #w > 2 and w[#w].key:find("^ever%p*$") then return true end
    -- "First day of school for Theo", "Theo's first tooth"
    local whose = person_named(people, one) and w[1].raw:find("s$") and 2 or 1
    if w[whose].key == "first" and w[whose + 1] and C.MILESTONES[w[whose + 1].key] then return not booked end
    -- "Theo first word was ball", with the 's left out, and not "Theo first swim was moved"
    if person_named(people, one) and w[2].key == "first" and w[3] and C.MILESTONES[w[3].key] and w[4] and w[4].key == "was" and w[5]
        and not UNCLEAR[w[5].key] and not NOT_AFTER.was[w[5].key] then return not booked end
    -- "Lena's first lead climb"
    if w[whose].key == "first" and w[whose + 2] and C.MILESTONES[w[whose + 2].key] and (#w == whose + 2 or w[whose + 2].raw:find("[%.,!]$")) then return not booked end
    if not starts_job(w, 1) and not LIKE_A_JOB[one] then
        for i = 2, #w - 1 do
            if TELLERS[w[i].key] == true and w[i - 1].raw:find("[%.,!:;%-]$") and C.MOVED[w[i + 1].key] then return true end
        end
    end
    if #w < 3 then return false end

    -- Who did it, and where that ends: "Lena and Theo", "the kids", "Oskar".
    local pronoun, known, last = TELLERS[one] == true, person_named(people, one) ~= nil and not w[1].key:find("['\226]"), 1
    if (one == "the" or one == "my" or one == "our") and w[2] then
        last, known = 2, TELLERS[w[2].key] ~= nil
    elseif TELLERS[one] == "family" and w[1].raw:find("%a$") then
        -- "Oma Helga"
        known, last = true, w[2].raw:find("^%u%l+$") and 2 or 1
    elseif not pronoun and not known and (not w[1].raw:find("^%u") or VERBS[one] or LIKE_A_JOB[one] or told(one)) then
        return false
    end
    while w[last + 2] and (w[last + 1].key == "and" or w[last + 1].key == "&" or w[last].raw:find(",$")) do
        last = last + (w[last].raw:find(",$") and w[last + 1].key ~= "and" and 1 or 2)
    end
    while w[last + 1] and C.ADVERBS[w[last + 1].key] do last = last + 1 end
    local verb, nxt, third = w[last + 1], w[last + 2], w[last + 3]
    if known and verb and nxt and third then
        -- "Theo wants to be a bin man", and not "to be picked up" or "to be at the party".
        if verb.key == "wants" and nxt.key == "to" and w[last + 4]
            and (third.key == "marry" or third.key == "be" and (" a an the like as "):find(" " .. w[last + 4].key .. " ", 1, true)) then return true end
        -- "Oma told us how she met grandpa", and not "how to get there"
        if verb.key == "told" and (" us me them everybody "):find(" " .. nxt.key .. " ", 1, true) then
            local story, more = third.key, w[last + 4] and w[last + 4].key or ""
            return (story == "how" or story == "why") and more ~= "to" and more ~= "much" and more ~= "many" and more ~= ""
                or (story == "story" or story == "stories" or more == "story" or more == "stories")
        end
        -- "Theo called the hospital Papas hotel" gives it a name.
        local name = w[last + 4]
        if verb.key == "called" and (" the a an his her our my it me us him "):find(" " .. nxt.key .. " ", 1, true) and verb.raw:find("%a$") then
            if (" it me us him "):find(" " .. nxt.key .. " ", 1, true) then name = third end
            return name ~= nil and not WEEKDAYS[name.key] and not MONTHS[name.key] and (name.raw:find("^%u") or name.key == "a" or name.key == "an") and true or false
        end
    end
    if person_named(people, one) and (C.fell_out(w, last + 1) or C.fell_out(w, last)) then return true end
    -- "Theo has invented a word: snoodle", and not "Theo has lost his jacket"
    if (known or pronoun) and verb and verb.key == "has" and nxt and C.LIVELY[nxt.key] and third then return true end
    if verb and nxt and C.feels(w, last + 1, text, people, known or pronoun) then return true end
    if not verb or not told(verb.key) then return false end
    -- "Theo lost his first tooth"
    if (known or pronoun) and first then return true end
    if known and nxt and C.joy(w, last + 1) then return true end
    if UNCLEAR[verb.key] or nxt and NOT_AFTER[verb.key] and (NOT_AFTER[verb.key][nxt.key] or NOT_TOLD[nxt.key]) then return false end
    -- Oskar fell into the bathtub, and a shelf falls off the wall.
    if verb.key == "fell" and w[1].raw:find("^%u%l+$") and nxt and (nxt.key == "into" or nxt.key == "asleep" or nxt.key == "over" or nxt.key == "in") and #w > last + 2
        and not (" shelf picture tree lamp fence roof tile plate phone key keys branch ladder tv mirror cup glass bike "):find(" " .. one .. " ", 1, true) then return true end
    -- "Theo coloured pencils" are things of his; "Helga and Theo coloured pencils" did it. A name the
    -- hub does not know is not taken for somebody so easily.
    if not pronoun and not (known and (last > 1 or not C.MADE_SO[verb.key])) and not C.LIVELY[verb.key] and not TOLD[verb.key] and nxt and not verb.raw:find("[%.!,]$") and not (C.AFTER_ED[nxt.key] or nxt.key:find("^%d") or nxt.key:find("ly$")) then
        return false
    end
    return known or pronoun or C.LIVELY[verb.key] == true
end

-- "Theo's face when he saw the snow", "The zoo was great", and not "Party was great, thank Emma".
function C.moment(w, text, today)
    local lower = text:lower()
    if not lower:find("%sface%s+when%s+%S") and not lower:find("%swas%s+great[%.!]*$") and not lower:find("%swas%s+great%s+%a") or lower:find("%?%s*$") or starts_job(w, 1) then return false end
    for i = 2, #w do
        local iso = date_at(w, i, today)
        if iso and iso > today or time_at(w, i) or LIKE_A_JOB[w[i].key] == "anywhere" or w[i].key == "please" or w[i].key == "but"
            or VERBS[w[i].key] and (w[i - 1].raw:find("[,;:%.%-!]$") or w[i - 1].key == "and" or w[i - 1].key == "so" or w[i - 1].key == "then") then return false end
    end
    return true
end

-- Whether a memory that was told from its words leaves little doubt: "Theo wrote his name", which
-- somebody of the family did, and not "Theo broke his glasses yesterday", which may be a job.
function C.is_sure(w, text, people, today)
    if C.moment(w, text, today) then return true end
    if not w[1] or not person_named(people, w[1].key) or w[1].key:find("['\226]") then return false end
    local at = 2
    while w[at + 1] and (w[at].key == "and" or w[at].key == "&" or w[at - 1].raw:find(",$")) do at = at + ((w[at].key == "and" or w[at].key == "&") and 2 or 1) end
    while w[at] and C.ADVERBS[w[at].key] do at = at + 1 end
    local verb = w[at]
    if not verb or not told(verb.key) then return false end
    return not UNCLEAR[verb.key] or verb.key == "said" or text:lower():find("%sfirst%s") ~= nil
end

C.LATER_DAY = set_of("today tonight tomorrow next this")
-- "Remember when Theo fell asleep in the soup": what is kept is what comes after it.
function C.unremember(text)
    local lower = text:lower()
    local _, stop = lower:find("^remember,?:?%s+when%s+")
    if not stop then _, stop = lower:find("^remember,?:?%s+that%s+") end
    if not stop then
        _, stop = lower:find("^remember:?%s+")
        local nxt = stop and lower:match("^%a+", stop + 1)
        if not nxt or ({ me = 1, us = 1, him = 1, her = 1, them = 1, it = 1, this = 1, to = 1, how = 1 })[nxt] then return text end
    end
    local rest = text:sub(stop + 1)
    if rest == "" then return text end
    return text:match("^%u") and (rest:gsub("^%l", string.upper)) or rest
end

function C.starts_job(w) return starts_job(w, 1) end
-- Whether a line has a day or a time in it.
function C.says_when(text)
    local w = words_of(R.mend(text))
    for i = 1, #w do if date_at(w, i, "2026-01-01") or w[i].key:find("^%d%d?:%d%d") then return true end end
    return false
end
local EVENT_WORDS = {
    appointment = true, party = true, concert = true, meeting = true, birthday = true, dentist = true,
    doctor = true, checkup = true, ["check-up"] = true, practice = true, training = true, lesson = true,
    appt = true, appts = true, mot = true, orthodontist = true, zahnarzt = true, kinderarzt = true, arzt = true, elternabend = true, impfung = true, vaccination = true, schulfrei = true, ferien = true, anniversary = true, carnival = true, parade = true,
    stitches = true, jab = true, gyn = true, ergo = true, orthopaedist = true, dermatologist = true, physio = true,
    rehearsal = true, gig = true, massage = true, funeral = true, nightshift = true, nightshifts = true, bloods = true, ["logop\195\164die"] = true, therapy = true,
    visit = true, dinner = true, lunch = true, brunch = true, wedding = true, holiday = true, holidays = true,
    comp = true, bday = true, tournament = true, bbq = true, barbecue = true, market = true, movie = true, zoo = true, recital = true, sleepover = true, match = true, competition = true, shift = true, shifts = true, nights = true, earlies = true, lates = true, playdate = true,
}
-- What a week has every week, when it says that it repeats.
C.SPORTS = {}
for word in ("football soccer swimming climbing gymnastics piano guitar violin flute drums karate ballet judo choir yoga dancing tennis hockey handball chess office"):gmatch("%S+") do C.SPORTS[word] = true end
-- Whether the word alone says what an event is.
function C.is_event(word) return EVENT_WORDS[word] == true or C.BOOKED[word] == true or C.SPORTS[word] == true end
-- "cinema sat", "football sat lena", "swimming with the kids sun": where one goes that day. Not
-- "swimming bag" and not "museum tickets"; "swimming for Friday" and "Theo: judo Monday" have to be
-- seen to, and what is today is there to be ticked off.
C.GOES = set_of("cinema theatre theater museum sauna gym spa sledging skiing skating hiking hike picnic playground aquarium planetarium climbing football swimming gymnastics piano ballet judo choir yoga dancing tennis hockey handball chess office rehearsal swim park walk stroll run hike")
function C.goes(w, i, people)
    if not C.GOES[w[i].key] or i > 3 then return false end
    for k = 1, i - 1 do if not (person_named(people, w[k].key) or (" ice skate water theme trampoline indoor adventure "):find(" " .. w[k].key .. " ", 1, true)) then return false end end
    for k = i + 1, #w do
        if w[k].key == "with" or w[k].key == "at" or w[k].key == "bring" then return true end
        if not (person_named(people, w[k].key) or w[k].key == "+" or w[k].key == "and" or w[k].key == "&" or w[k].key == "early" or w[k].key == "late" or w[k - 1].key == "+" or w[k - 1].key == "and") then return false end
    end
    return true
end
-- "school closed 4 January", "Helga here on Wednesday", "Jonas home late": how it is that day,
-- and nothing to be ticked off. `w` are the words without the day.
C.MEALS = { ["fish"] = true, ["fish pie"] = true, ["jacket spuds"] = true, ["shepherds pie"] = true, ["shepherd's pie"] = true, ["cottage pie"] = true, ["chicken pie"] = true, ["veggie pie"] = true, ["chicken"] = true, ["sausages"] = true, ["fish fingers"] = true, ["beans on toast"] = true, ["cheese on toast"] = true, ["scrambled eggs"] = true, ["fried rice"] = true, ["egg fried rice"] = true,
    ["jacket potatoes"] = true, ["baked potatoes"] = true, ["roast chicken"] = true, ["stir fry"] = true, ["hot dogs"] = true, ["sausages and mash"] = true, ["spag bol"] = true, ["fish and chips"] = true, ["mac and cheese"] = true, ["macaroni and cheese"] = true, ["bangers and mash"] = true }
C.UNITS = set_of("km kg cm eur euro euros min mins minutes days weeks months years pages")
C.OPEN_BY_DAY = set_of("dentist doctor dr vet haircut hairdresser clinic checkup orthodontist physio optician lesson choir party")
-- "Heating engineer tomorrow", "plumber coming Friday", "vet Monday", "haircut Lena Friday": somebody
-- is expected, or goes there. Not "plumber invoice" and "oven cleaner".
C.TRADES = set_of("plumber electrician engineer engineers handwerker installateur elektriker roofer decorator carpenter joiner locksmith builder builders gardener glazier technician repairman fitter movers surveyor inspector tiler cleaner sweep "
    .. "vet haircut hairdresser optician opticians physio orthodontist paediatrician pediatrician gp dentist")
C.CLEANS = set_of("oven toilet floor drain vacuum bathroom glass kitchen carpet")
function C.expected(w, i, people)
    if not C.TRADES[w[i].key] or i > 3 or i > 1 and C.CLEANS[w[i - 1].key] then return false end
    for k = 1, i - 1 do if VERBS[w[k].key] or LIKE_A_JOB[w[k].key] or ABOUT[w[k].key] or LEAD_WORDS[w[k].key] then return false end end
    for k = i + 1, #w do if not (person_named(people, w[k].key) or C.COMES[w[k].key] or w[k].key == "here") then return false end end
    return true
end
-- "Helga cant pick up Theo", "the babysitter can't come", "Jonas cannot do bedtime": the place of
-- that word, or nil. Nothing that begins with a job.
C.CANNOT = set_of("cant can't cannot won't wont")
C.DUTY = set_of("do cover run host feed walk cook clean make take drive bring fetch collect pick drop watch mind babysit")
function C.cannot(w, mine)
    if not w[2] or starts_job(w, 1) or LIKE_A_JOB[w[1].key] then return nil end
    for i = mine and 1 or 2, math.min(4, #w - 1) do
        local key = w[i].key:gsub("\226\128\153", "'")
        if C.CANNOT[key] then return i end
        if key == "can" and w[i + 1].key == "not" and w[i + 2] then
            w[i].raw, w[i].key = "can't", "can't"
            table.remove(w, i + 1)
            return i
        end
    end
    return nil
end
-- Whether these words are about picking somebody up or bringing them somewhere.
function C.fetches(text)
    local w = words_of(text)
    return w[1] ~= nil and FETCH[w[1].key] ~= nil and w[1].key ~= "visit"
end
C.AT_HOUR = set_of("pickup tea lunch dinner early late coming comes home school here back arrives closes opens starts ends leaves")
C.PLENTY = set_of("people guests kids children persons friends eggs boxes bags")
C.COMES = set_of("comes come coming arrives arrive arriving visits visiting stays staying leaves")
C.EXAMS = set_of("test tests exam exams quiz")
-- "Pyjama day kita", "class trip Lena", "kita shut", "haircut Lena after school": a day on the
-- calendar, unless the line begins with something to do ("pay the class trip").
C.DAY_OF = set_of("pyjama pyjamas pajama hair costume book photo toy culture activity training field fun snow swimming carnival")
C.PLACES = set_of("school kita nursery kindergarten daycare creche library office pool surgery")
C.WITH_CLASS = set_of("class school nursery kita kindergarten field scout scouts choir")
function C.that_day(w, i)
    local key, nxt, before = w[i].key, w[i + 1] and w[i + 1].key, w[i - 1] and w[i - 1].key or ""
    if VERBS[w[1].key] or LIKE_A_JOB[w[1].key] or before == "the" then return false end
    return key == "day" and C.DAY_OF[before] or key == "trip" and C.WITH_CLASS[before] and #w < 7 and nxt ~= "money" and nxt ~= "form" and nxt ~= "fee"
        or (key == "shut" or key == "closed" or key == "closes") and C.PLACES[before]
        or C.OPEN_BY_DAY[key] and (w[i + 1] and nxt == "after" and w[i + 2] or w[i + 2] and w[i + 2].key == "after" and w[i + 3]) and true or false
end
C.OF_BIRTHDAY = set_of("cake card cards present presents gift candles napkins balloons invitations invites party-bags crown banner decorations")
function C.is_so(w, i, people)
    local key, nxt = w[i].key, w[i + 1] and w[i + 1].key
    if i == 1 or LIKE_A_JOB[w[1].key] and not C.EXAMS[key] and not (w[1].key == "new" and C.COMES[key]) then return false end
    -- "Theo at Helga's", "the kids at Oma's", "Jonas away"
    local who = person_named(people, w[1].key) ~= nil or w[i - 1].key == "kids" and i <= 5
    if who and ((key == "at" and nxt or key == "in" and nxt == "hospital") and (i == 2 or w[i - 1].key == "kids") or key == "away" and i == #w and i <= 3) then return true end
    -- "lena sleeps at mias", "mia here for tea", "lena drama club starts", "last day of school"
    if key == "sleeps" and nxt == "at" or i <= 3 and key == "here" and nxt == "for" or (key == "starts" or key == "ends") and i == #w or key == "of" and nxt == "school" and w[i - 1].key == "day" then return true end
    if who and i == 2 and key == "to" and nxt and not VERBS[nxt] and not LIKE_A_JOB[nxt] or key == "looks" and nxt == "after" then return true end
    if who and key == "back" and i == 2 and i == #w then return true end
    if who and i == 2 and key:find("^babysit") then return true end
    if who and key == "out" and i == 2 and (nxt == nil or nxt == "with" or nxt == "for" or nxt == "at") then return true end
    if who and key == "playing" and nxt == "at" and i == 2 then return true end
    -- "Theo nursery trip", and not "snacks for the trip"
    if (key == "trip" or key == "grading") and i <= 3 and (nxt == nil or VERBS[nxt]) and w[i - 1].key ~= "the" and w[i - 1].key ~= "for" and not starts_job(w, 1) then return true end
    if key == "call" and w[i - 1].key == "on" and i == #w then return true end
    -- "Lena home alone", "Jonas works", "Mia sleeps over", "sports day", "date night", "bake sale"
    if who and i == 2 and (key == "home" and (nxt == nil or nxt == "alone") or (key == "works" or key == "working") and (nxt == nil or nxt == "from" and w[i + 2] and w[i + 2].key == "home")) or key:find("^sleep") and nxt == "over" and i <= 3 then return true end
    -- "Helga kids overnight"
    if key == "overnight" and i == #w and i <= 4 then return true end
    if (key == "closes" or key == "opens" or key == "finishes") and C.OF_SCHOOL[w[i - 1].key] or who and i == 2 and (key == "finishes" or key == "finish") and nxt == "school" then return true end
    -- "crazy hair day", "theo reading day"
    if key == "day" and i == #w and not (" the a an one per all every that this birthday good bin rubbish rest "):find(" " .. w[i - 1].key .. " ", 1, true) then return true end
    if key == "show" and nxt == "and" and w[i + 2] and w[i + 2].key == "tell" then return true end
    local pair = w[i - 1].key .. " " .. key
    if C.DAYS_OUT[pair] and w[i - 1].key ~= "for" and not (i > 2 and (w[i - 2].key == "for" or w[i - 2].key == "the")) then return true end
    if key == "moved" and i == #w and i <= 3 and not person_named(people, w[1].key) then return true end
    return key == "closed" and (i == #w or C.NO_CLASS[w[i - 1].key] == true) or key == "here" and (i == 2 or i == 3) and i == #w
        or C.COMES[key] and i <= 3 and (person_named(people, w[1].key) ~= nil or i == #w and key ~= "leaves")
        or C.EXAMS[key] or key == "late" and (nxt == nil or nxt == "shift") and (w[i - 1].key == "home" or w[i - 1].key:find("^works?$") or w[i - 1].key == "working") and true or false
end
C.DAYS_OUT = {}
for _, pair in ipairs({ "sports day", "half day", "farm trip", "spa day", "book fair", "swim meet", "all day", "baby shower", "girls night", "boys night", "eat out", "open day", "inset day", "wedding day", "date night", "movie night", "film night", "game night", "games night", "quiz night", "bake sale", "garage sale", "flea market", "school fair", "school play", "class photo", "school photos", "home office" }) do C.DAYS_OUT[pair] = true end
C.NO_CLASS = { school = true, kindergarten = true, nursery = true, work = true, class = true, classes = true, daycare = true }
local SAID = { said = true, says = true, told = true, asked = true, asks = true, laughed = true, whispered = true, shouted = true, thinks = true }

-- A family's moments that name nobody: "the moon is following us because it is lonely",
-- "Snowball fight in the yard", "What a day". What is broken or on paper is none.
C.TROUBLE = set_of("broken leaks leaking drips dripping off cold noise stuck closed ill sick fever late missing expired full empty due wrong invoice bill "
    .. "contract order booking payment appointment appointments form passport insurance size allergic boiler heating")
C.MERRY = set_of("napping giggling laughing singing dancing cuddling snoring")
C.PLAY = set_of("sunset sunrise fireworks snowman snowmen rainbow rainbows sandcastle sandcastles")
C.FIGHTS = set_of("snowball pillow water tickle food mud")
function C.wonders(w)
    if #w < 3 then return false end
    local because, is = nil, false
    for i = 1, #w do
        local key = w[i].key
        if C.TROUBLE[key] or EVENT_WORDS[key] then return false end
        if not because then is = is or i > 1 and (key == "is" or key == "are" or key == "was" or key == "were") or false end
        if key == "because" then because = i end
    end
    if starts_job(w, 1) or LIKE_A_JOB[w[1].key] then return false end
    if w[1].key == "what" and (w[2].key == "a" or w[2].key == "an") then return true end
    -- "best day at the lake"
    if w[1].key == "best" and (" day evening weekend morning afternoon holiday picnic hug birthday party "):find(" " .. w[2].key .. " ", 1, true) then return true end
    local after = because and w[because + 1]
    if is and after and (" it he she they we i the his her their my our "):find(" " .. after.key .. " ", 1, true) then return true end
    -- Something that is somewhere, and not "snowman costume" or "rainbow for the wall".
    local at = (w[1].key == "a" or w[1].key == "the" or w[1].key == "our" or w[1].key == "two" or w[1].key == "double") and 2 or 1
    if C.FIGHTS[w[at].key] and w[at + 1].key:find("^fights?$") then at = at + 1 elseif not C.PLAY[w[at].key] then return false end
    return w[at + 1] ~= nil and (" in on at over above behind under before after with during by "):find(" " .. w[at + 1].key .. " ", 1, true) ~= nil
end

-- "Theo hates peas now", "Theo can tie his shoes", "Theo calls spaghetti basketti": how
-- somebody is, with the verb at `at`. What calls for something, "Theo needs new boots" or
-- "Jonas can pick up Theo", is not among it. `family`: whether the hub knows who it is.
C.FEELS = set_of("hates hate loves love adores adore believes believe thinks think dreams dream pretends pretend insists insist refuses refuse knows know "
    .. "laughs laugh giggles giggle sings sing dances dance scored enjoys enjoy imagines wishes")
C.PROUD = set_of("proud happy funny brave silly afraid scared jealous curious taller bigger stronger faster braver")
C.NO_TRICK = set_of("stay come go have help drive start use join bring sleep keep borrow stop wait leave do make take get pick be give see eat only not still")
function C.feels(w, at, text, people, family)
    local verb, nxt, third = w[at].key, w[at + 1].key, w[at + 2] and w[at + 2].key or ""
    for _, word in ipairs(w) do
        if C.TROUBLE[word.key] or EVENT_WORDS[word.key] or word.key == "until" or word.key == "christmas" then return false end
    end
    if verb == "thinks" or verb == "pretends" or verb == "dreams" or verb == "believes" then return true end
    if not family then return false end
    if verb == "lost" or verb == "has" then return (" " .. text:lower() .. " "):find("%Atooth%A") ~= nil and (verb == "lost" or nxt == "a") and not text:find("ache") end
    if verb == "is" or verb == "are" then
        if nxt == "so" or nxt == "very" or nxt == "really" then nxt = third end
        return C.PROUD[nxt] == true or nxt == "in" and third == "love"
            or nxt == "a" and w[at + 2] ~= nil and not (" bit little guest member vegetarian vegan patient witness size no "):find(" " .. third .. " ", 1, true)
    end
    if verb == "can" then return not VERBS[nxt] and not C.NO_TRICK[nxt] and not LIKE_A_JOB[nxt] end
    if verb == "cannot" or verb:find("^can.*t$") then return nxt == "say" or nxt == "pronounce" or nxt == "stop" or nxt == "believe" or nxt == "wait" end
    -- "lena read theo a story in bed"
    if verb == "read" then return w[at + 3] ~= nil and (person_named(people, nxt) ~= nil or nxt == "to" and person_named(people, third) ~= nil) end
    if verb == "likes" then return true end
    if verb == "let" then return person_named(people, nxt) ~= nil and w[at + 3] ~= nil and third ~= "know" and third ~= "in" and third ~= "out" end
    -- "Jonas call plumber tmr" asks him to, "the kids call it" does not.
    if verb == "call" and at == 2 and person_named(people, w[1].key) then return false end
    if verb == "calls" or verb == "call" or verb == "called" and not (" back sick in off out up round "):find(" " .. third .. " ", 1, true) and #w == at + 2 and family and not C.OF_SCHOOL[nxt] then
        if TELLERS[nxt] or person_named(people, nxt) or not w[at + 2] then return false end
        if text:find('%s"[^"]+"%p*$') or text:find("%s\226\128[\156\158][^\226]+\226\128[\156\157]%p*$") then return true end
        local the = nxt == "the" or nxt == "a" or nxt == "his" or nxt == "her" or nxt == "our" or nxt == "my"
        if the then return #w > at + 2 and w[#w].raw:find("^%u") ~= nil and not WEEKDAYS[w[#w].key] and not person_named(people, w[#w].key) end
        return #w == at + 2 and not (" back again later first now soon daily weekly tonight today tomorrow twice about for at on "):find(" " .. third .. " ", 1, true)
    end
    return C.FEELS[verb] == true
end

-- Whether the line's day is part of what somebody says: "School says Friday is off".
function C.says_day(w, today)
    local from = C.saying_from(w, today)
    for i = from or #w + 1, #w do
        local iso, used = date_at(w, i, today)
        local after = iso and w[i + used]
        if after and (" is isn't are was were has he she it they we i the "):find(" " .. after.key .. " ", 1, true) then return true end
    end
    return false
end

-- "what a lovely evening at the lake 14 July 2024": a full date that is over.
function C.long_past(w, text, today)
    for _, word in ipairs(w) do if C.TROUBLE[word.key] or word.key == "pay" or word.key == "tax" then return false end end
    if starts_job(w, 1) or LIKE_A_JOB[w[1] and w[1].key or ""] or w[1] and w[1].raw:find(":$") then return false end
    local day, said, past = C.past_day(text, today)
    return day ~= nil and past == true and day < today and (said:find("%d%d%d%d") or said:find("%d[%./]%d%d?[%./]%d") or said:find("ago$")) ~= nil
end

-- "Theo: the moon is following us because it is lonely": what stands behind the name says
-- something. "Jonas: the bins", "Lena: homework is due" and "Jonas: Theo has football" do not.
local SAYS = " is isn't are aren't was wasn't were weren't has hasn't have haven't had can can't cannot will won't would does doesn't don't looks "
local SAYS_AT_ONCE = " i i'm i've i'll it's he's she's we're they're that's there's "
local TO_SEE_TO = " due full empty broken dirty leaking ready late missing expired over open closed locked "
local function states(w, from, people)
    local says = false
    for i = from, #w do
        local key = " " .. w[i].key:gsub("\226\128\153", "'") .. " "
        if LIKE_A_JOB[w[i].key] == "anywhere" or w[i].key == "please" or TO_SEE_TO:find(key, 1, true) then return false end
        says = says or w[i].key == "because" or i == from and SAYS_AT_ONCE:find(key, 1, true) ~= nil or i > from and i < #w and SAYS:find(key, 1, true) ~= nil or false
    end
    return says and not LIKE_A_JOB[w[from].key] and not person_named(people, w[from].key)
end

-- Whether a line keeps what somebody said, or a picture: "Theo: why is the moon following
-- us", a whole sentence in quotation marks, "photo of Theo with his snowman". Not with a
-- day to come outside of the quotation marks, and not when it starts with a job.
local function keeps(w, text, people, today)
    local from = w[1] and w[1].raw:match(":$") and person_named(people, w[1].key) and 2 or 1
    local first, second = w[from] and w[from].key or "", w[from + 1] and w[from + 1].key or ""
    local quote, bare = nil, text
    for _, marks in ipairs({ '"([^"]+)"', "\226\128\156(.-)\226\128\157", "\226\128\158(.-)\226\128\156" }) do
        quote = quote or text:match(marks)
        bare = bare:gsub(marks, " ")
    end
    if starts_job(w, from) or person_named(people, first) and starts_job(w, from + 1) then return false end
    if from == 2 and first:gsub("\226\128\153", "'") == "why" then return true end
    local rest = words_of(bare)
    for i = 1, #rest do
        local iso, _, certain = date_at(rest, i, today)
        if iso and iso ~= today and (certain or LEAD_WORDS[rest[i - 1] and rest[i - 1].key or ""]) then return false end
    end
    if quote then
        -- The whole line, or a sentence of somebody the line names; one word in quotation
        -- marks is the name of something.
        local whole = #rest == from - 1
        return whole or #words_of(quote) > 2 and mentioned(rest, people) ~= nil
    end
    if from == 2 then
        -- Words a question starts with, and what somebody says about themselves. "Jonas: can
        -- you buy milk" and "Theo: what to pack" are jobs all the same.
        local asks = " why what what's who who's where when how which whose is are am does did can will i i'm "
        first = first:gsub("\226\128\153", "'")
        if second == "you" or second == "to" then return false end
        -- "theo: do cats have birthdays", and not "Jonas: do the dishes"
        if first == "do" and rest[from + 2] and (" have like eat know sleep dream swim feel get live need want see hear die cry think love grow talk "):find(" " .. rest[from + 2].key .. " ", 1, true) then return true end
        return (asks:find(" " .. first .. " ", 1, true) or text:find("%?$")) ~= nil or states(rest, from, people)
    end
    local lower = text:lower()
    -- "photo of Lena for the passport" is something to get.
    return (lower:find("^a?%s?photos?%s+of%s") or lower:find("^a?%s?pictures?%s+of%s") or lower:find("^a?%s?video%s+of%s")) ~= nil and not lower:find("%sfor%s")
end

-- What a line is, from its first words. Returns the kind and the text without
-- the words that only said what it is.
-- "Theo would love a headlamp for Christmas", "Lego set for Theo's birthday": whose wish it
-- is, and what for. Nothing with a day or a time, and nothing that somebody has to make.
function C.wish(w, people, today)
    local p, from = person_named(people, w[1].key), 0
    if p and w[1].key:find("['\226]") then p = nil end
    if p and (w[2] and (w[2].key == "wants" or w[2].key == "want" or w[2].key == "fancies" or w[2].key == "fancy")) then from = 3 end
    if p and w[3] and ((w[2].key == "would" and (w[3].key == "love" or w[3].key == "like")) or ((w[2].key == "wishes" or w[2].key == "asks") and w[3].key == "for")) then from = 4 end
    if p and w[4] and (w[2].key == "dreaming" or w[2].key == "dreams") and w[3].key == "of" then from = 4 end
    if p and w[4] and w[2].key == "is" and w[3].key == "wishing" and w[4].key == "for" then from = 5 end
    -- "Jonas would love that coffee grinder"
    if from > 0 and w[from + 1] and #w > from and (" that this those these the "):find(" " .. w[from].key .. " ", 1, true) and not (" would is was one too so when if "):find(" " .. w[from + 1].key .. " ", 1, true) then from = from + 1 end
    if from > 0 and (not w[from] or NO_WISH[w[from].key]) then return nil end
    -- What it is for, off the end.
    local last, feast = #w, false
    if last > 2 and (w[last].key == "christmas" or w[last].key == "xmas") and w[last - 1].key == "for" then last, feast = last - 2, true end
    if last > 3 and (w[last].key == "birthday" or w[last].key == "bday") and w[last - 2].key == "for" then
        local whom = person_named(people, w[last - 1].key)
        if from > 0 or whom then p, last, feast = from > 0 and p or whom, last - 3, from > 0 or whom ~= nil end
    end
    if from == 0 then
        if last > 2 and feast and w[last - 1].key == "for" and person_named(people, w[last].key) then p, last = person_named(people, w[last].key), last - 2
        elseif w[#w].key == "christmas" then return nil end
        if not feast or not p or starts_job(w, 1) and not (w[1].key == "book" and w[2].key == "about") or LIKE_A_JOB[w[1].key] and w[1].key ~= "new" then return nil end
        for i = 1, last do if C.GIFTS[w[i].key] or NO_WISH[w[i].key] or person_named(people, w[i].key) then return nil end end
        from = 1
    end
    local thing, name = {}, ""
    for i = from, last do
        if date_at(w, i, today) or time_at(w, i) or w[i].key == "dinner" or w[i].key == "lunch" or w[i].key == "to" then return nil end
        thing[#thing + 1] = w[i]
        name = squeeze(name .. " " .. w[i].key)
    end
    if thing[2] and (thing[1].key == "a" or thing[1].key == "an" or thing[1].key == "some") then table.remove(thing, 1) end
    -- "Theo wants pizza" is a matter of dinner.
    if not thing[1] or from > 1 and (C.staple(name) or DISHES[thing[#thing].key]) then return nil end
    return p, thing
end

-- "Painted eggs" and "used nappies" are no goods; these are.
C.PREPARED = { chopped = true, smoked = true, dried = true, skimmed = true, tinned = true, minced = true, peeled = true, pickled = true, frozen = true, canned = true, salted = true, roasted = true, grated = true, sliced = true, ground = true }
-- What the shelves know, and what is no line of a shopping list by itself: a dish, or a word
-- with another meaning.
C.NOT_ALONE = set_of("soup suppe pizza curry lasagne spaghetti couscous chilli chili salad salat sauce stock cake pie torte kuchen muffin roll wrap spray tablet card paper papier bag towel lotion pad pads "
    .. "tin dose dosen mark mus hack paste sage mint dill lime rocket squash swede fig berry gum filet brust baking spice sprout flower flowers blumen orange ice eis crumb ginger")
function C.good(name)
    if STAPLES[name] or STAPLES[name .. "s"] then return true end
    return not C.NOT_ALONE[name] and not C.NOT_ALONE[FH.week.singular(name)] and not VERBS[name] and FH.shelves.word(name)
end
-- "2", "2 kg", "500g", "2x": the amount in front.
function C.without_amount(text)
    local unit, rest = text:match("^%d[%d%.,/]*%s*([%a\128-\255]*)%s+(.+)$")
    -- "6 bread rolls", and not "3 pm milk"
    -- "Tomatoes 1kg", "flour 500 g"
    local name, behind = text:match("^(%D-)%s+%d[%d%.,/]*%s?(%a+)$")
    if name and #name > 1 and FH.week.is_unit(behind) then return name end
    if unit and unit ~= "" and unit ~= "x" and not FH.week.is_unit(unit) and not MONTHS[unit] and not C.UNITS[unit] and not (" am pm uhr h hour hours day week month year x "):find(" " .. unit .. " ", 1, true) and C.staple(unit .. " " .. rest) then return unit .. " " .. rest end
    if not unit or unit ~= "" and unit ~= "x" and not FH.week.is_unit(unit) then return text end
    return (rest:gsub("^of%s+", ""))
end
C.SOME = { "^plus%s+", "^more%s+", "^new%s+", "^another%s+", "^some%s+", "^extra%s+", "^fresh%s+", "^any%s+", "^the%s+", "^an?%s+" }
-- Without the pictures of a phone's keyboard.
function C.without_emoji(text)
    text = text:gsub("[\240-\247][\128-\191]+", " "):gsub("\226[\152-\158][\128-\191]", " "):gsub("\239\184\143", "")
    return squeeze(text)
end

-- "milk", "oat milk", "2 milk", "more cat litter", "batteries AA x8": something from the
-- shop, whatever kind of it.
function C.staple(text)
    if STAPLES[text] then return true end
    -- "Theo allergic nuts" must never land on the list.
    -- "Bought milk" is done already.
    if text:find("^bought%s") or text:find("^got%s") then return false end
    -- "Oskar food": whoever eats it, it is bought.
    local whose, feed = text:match("^([%a\128-\255']+)%s+(%a+)$")
    if whose and (feed == "food" or feed == "treats" or feed == "litter") and not (VERBS[whose] or LIKE_A_JOB[whose] or told(whose) or C.NO_CLASS[whose] or ABOUT[whose] or LEAD_WORDS[whose]) then return true end
    if text:find("allerg", 1, true) or text:find("^%a+%s+likes%s") or text:find("^%a+%s+loves%s") or text:find("^%a+%s+hates%s") then return false end
    text = C.without_emoji(text):gsub("[!%?]+$", "")
    -- "butter x2" is butter.
    local plain = C.without_amount(text):gsub("^%a+%s+of%s+", function(unit) return PACKS[unit:match("^%a+")] and "" or nil end):gsub("%s+x%s?%d+$", ""):gsub("%s+%d+%s?x$", ""):gsub("%s+a?aa$", ""):gsub("(%a%a)%s+%d$", "%1"):gsub("%s+%a%a?%d+$", "")
    if plain:find("^nappies%s") then plain = plain:gsub("%s+size%s*%d*%+?$", "") end
    plain = plain:gsub("%s+again$", ""):gsub("%s+kids$", ""):gsub("%s+tinned$", ""):gsub("%s+frozen$", ""):gsub("^semi%s+", "")
    for _, some in ipairs(C.SOME) do plain = plain:gsub(some, "") end
    if STAPLES[plain] then return true end
    local words = {}
    for word in plain:gmatch("%S+") do words[#words + 1] = word end
    local last, two = words[#words], #words > 1 and words[#words - 1] .. " " .. words[#words] or ""
    if #words < 1 or #words > 3 or not last or not (C.good(last) or two ~= "" and C.good(two)) then return false end
    for i, word in ipairs(words) do
        if not word:find("^[%a\128-\255%-]+$") or i < #words and (VERBS[word] or LIKE_A_JOB[word] and word ~= "fresh" or ABOUT[word] or LEAD_WORDS[word] or told(word) and not C.PREPARED[word] or word == "in" or C.NO_CLASS[word] or WEEKDAYS[word] or word:find("'") or word:find("ed$") and not C.PREPARED[word] or C.NEWS[word] or word == "tonight" or word == "today" or word == "tomorrow") then return false end
    end
    return true
end

-- "eggs milk butter", "nappies wipes": things that stand side by side without a comma, each of
-- them known, or nil. "Chicken noodles" and "milk chocolate biscuits" may be one.
C.FLAVOUR = set_of("chocolate garlic orange lemon ginger honey vanilla chicken tomato fruit")
function C.pieces(part)
    local w = words_of(C.without_emoji(part))
    if #w < 2 or part:find('[%("%-/]') then return nil end
    local out, i, plural, flavour = {}, 1, false, false
    while w[i] do
        local from = i
        if w[i].key:find("^%d") and w[i + 1] then
            i = i + 1
            if FH.week.is_unit(w[i].key) and w[i + 1] then i = i + 1 end
            if w[i].key == "of" and w[i + 1] then i = i + 1 end
        elseif (w[i].key == "more" or w[i].key == "new" or w[i].key == "some") and w[i + 1] then
            i = i + 1
        end
        local long, name = nil, ""
        for n = 1, 3 do
            name = w[i + n - 1] and squeeze(name .. " " .. w[i + n - 1].key) or "?"
            if n == 1 and C.good(name) or n > 1 and (STAPLES[name] or FH.shelves.word(name)) then long = n end
        end
        if not long then return nil end
        -- "6 bread rolls" are rolls, "ham cheese rolls" three things.
        if i > from and long == 1 and w[i + 1] and w[i + 1].key == "rolls" and not w[i].key:find("s$") then long = 2 end
        local said = {}
        for k = from, i + long - 1 do said[#said + 1] = w[k].raw end
        out[#out + 1] = table.concat(said, " ")
        if #out == 1 then plural = i > from or w[i + long - 1].key:find("[^su]s$") ~= nil end
        i = i + long
        flavour = flavour or w[i] ~= nil and C.FLAVOUR[w[i - 1].key] or false
    end
    if #out < 2 or #out == 2 and not plural or #out == 3 and flavour and not plural then return nil end
    return out
end

-- "milk and dishwasher salt" behind "get", and not "Theo from school", "a haircut", "the car
-- washed": every part is something a shop has, and says nothing more.
C.SHOPS = set_of("bakery baker baker's butcher butcher's market supermarket shop store drugstore chemist pharmacy deli greengrocer greengrocer's grocer")
-- "Milk on the way home" without where she is then.
function C.on_the_way(text)
    local lower = text:lower():gsub("[%.!]+$", "")
    for _, tail in ipairs({ " on the way home", " on my way home", " on your way home", " on the way back", " on the way", " after work" }) do
        if lower:sub(-#tail) == tail then return text:sub(1, #lower - #tail) end
    end
    return text
end
-- What is behind "get", "grab", "fetch" and "pick up", or nil.
function C.errand(text)
    local lower = text:lower()
    local from = lower:match("^get%s+()%S") or lower:match("^grab%s+()%S") or lower:match("^fetch%s+()%S") or lower:match("^pick%s+up%s+()%S")
    return from and text:sub(from) or nil
end

local function goods(text)
    local items = C.items(text)
    for _, item in ipairs(items) do
        local name = FH.week.split_amount(item:lower():gsub("^some%s+", ""):gsub("^more%s+", ""):gsub("^an?%s+", ""):gsub("^the%s+", "")).name
        local words = words_of(name)
        for i, word in ipairs(words) do
            if #words > 3 or i > 1 and VERBS[word.key] or LEAD_WORDS[word.key] or ABOUT[word.key]
                or word.key:find("'") or word.key:find("ed$") and not C.PREPARED[word.key] then return false end
        end
        local last = words[#words] and words[#words].key
        if not last or not (C.staple(name) or FH.shelves.of((#words > 1 and words[#words - 1].key .. " " or "") .. last)) then return false end
    end
    return #items > 0
end

C.goods = goods
-- "We are out of town" is nothing to buy.
C.IDEAS = set_of("xmas christmas birthday bday gift present")
-- "idea theo drum", "theo xmas idea train set", "helga scarf idea": as "gift idea for ...", or nil.
function C.idea(text, people)
    local w, at = words_of(text), nil
    if #w < 3 or #w > 8 or text:find("[%?:]") then return nil end
    local who, thing = nil, {}
    for i, word in ipairs(w) do
        if (word.key == "idea" or word.key == "ideas") and not at then at = i end
        if not who and i < 3 and not word.key:find("['\226]") and person_named(people, word.key) then who = i end
    end
    -- "helga candle or tea as a gift"
    if who == 1 and #w > 4 and w[#w - 2].key == "as" and w[#w - 1].key == "a" and (w[#w].key == "gift" or w[#w].key == "present") then
        local said = {}
        for i = 2, #w - 3 do said[#said + 1] = w[i].raw end
        return "gift idea for " .. w[1].raw .. ": " .. table.concat(said, " ")
    end
    -- "jonas bday headphones maybe"
    if #w > 2 and w[#w].key == "maybe" then table.remove(w) end
    if who == 1 and w[2] and C.IDEAS[w[2].key] and #w == 3 and C.GIFTABLE[w[3].key] then return "gift idea for " .. w[1].raw .. ": " .. w[3].raw end
    -- "for helga xmas slippers"
    if w[1].key == "for" and who == 2 and w[3] and C.IDEAS[w[3].key] and w[3].key ~= "present" and w[3].key ~= "gift" and w[4] then
        local said = {}
        for i = 4, #w do
            if VERBS[w[i].key] or LEAD_WORDS[w[i].key] or w[i].key == "is" or w[i].key == "dinner" or w[i].key == "party" then return nil end
            said[#said + 1] = w[i].raw
        end
        return "gift idea for " .. w[2].raw .. ": " .. table.concat(said, " ")
    end
    if not at or not who or at > 3 and at ~= #w then return nil end
    for i, word in ipairs(w) do if i ~= at and i ~= who and not (C.IDEAS[word.key] and i < 4) and not (word.key == "for" and i < 4) then thing[#thing + 1] = word.raw end end
    if #thing == 0 or #thing > 5 or at == #w and #thing > 2 or VERBS[thing[1]:lower()] or (" has had is was no any good bad had "):find(" " .. thing[1]:lower() .. " ", 1, true) then return nil end
    return "gift idea for " .. w[who].raw .. ": " .. table.concat(thing, " ")
end
-- "memory card", "memory stick": things, and no memory.
C.MEMORY_THINGS = set_of("card cards stick sticks foam game games box boxes book books module modules mattress pillow test training verse lane chip chips usage loss is full spielen")
C.OUT_OF = set_of("town office house country hospital school time order here range sight touch")
local function classify(text)
    local lower = text:lower()
    -- "memory Lena swam a length", "memory of the lake"
    local told_as = lower:match("^memory%s+of%s+()%S") or lower:match("^memory%s+()%S")
    if told_as and not C.MEMORY_THINGS[lower:match("^%a+", told_as) or ""] then return "memory", text:sub(told_as), true end
    -- "ice cream to the shopping list", "put ice cream on the list"
    local first = lower:match("^%a*")
    local put = (first == "put" or first == "add" or first == "buy") and #first + 2 or not VERBS[first] and 1
    local to = put and (lower:find("%s+[ot]%a+%s+%a+%s+shopping%s+list[%.!]*$") or put > 1 and (lower:find("%s+[ot]%a+%s+the%s+list[%.!]*$") or lower:find("%s+[ot]%a+%s+list[%.!]*$")))
    if to and to > put then return "shopping", text:sub(put, to - 1), true end
    for _, p in ipairs({
        { "^shopping:%s*", "shopping" }, { "^shopping%s+list:?%s+", "shopping" }, { "^wir%s+brauchen%s+", "shopping" }, { "^we%s+r%s+out%s+of%s+", "shopping" }, { "^memory:%s*", "memory" }, { "^gift ideas? for%s+", "gift_idea" }, { "^gift idea:?%s*", "gift_idea" },
        { "^gift:%s*", "gift_idea" }, { "^gift for%s+", "gift_idea" }, { "^present for%s+", "gift_idea" },
        { "^to%-?do:%s*", "todo" }, { "^event:%s*", "event" }, { "^dinner:%s*", "dinner" },
        { "^ran%s+out%s+of%s+", "shopping" }, { "^we%s+ran%s+out%s+of%s+", "shopping" }, { "^we%s+have%s+run%s+out%s+of%s+", "shopping" }, { "^we've%s+run%s+out%s+of%s+", "shopping" },
        { "^we%s+are%s+out%s+of%s+", "shopping" }, { "^we're%s+out%s+of%s+", "shopping" }, { "^were%s+out%s+of%s+", "shopping" }, { "^we\226\128\153re%s+out%s+of%s+", "shopping" }, { "^all%s+out%s+of%s+", "shopping" },
        { "^out%s+of%s+", "shopping" }, { "^we%s+need%s+", "shopping" }, { "^need%s+", "shopping" }, { "^buy%s+", "shopping" },
    }) do
        local _, stop = lower:find(p[1])
        -- "we need to talk" is nothing to buy.
        if stop and stop < #text and not (p[1]:find("need", 1, true) and lower:find("^to%s", stop + 1)) and not (p[1]:find("out%s", 1, true) and C.OUT_OF[lower:match("^the%s+(%a+)", stop + 1) or lower:match("^%a+", stop + 1) or ""]) then
            return p[2], p[1]:find("out%s", 1, true) and text:sub(stop + 1):gsub("%s+[aA]gain%p*$", "") or text:sub(stop + 1), true
        end
    end
    -- "stuff for packed lunch: ham, rolls"
    local head, listed = lower:match("^(%a+)%s+f?o?r?%s*[^:]-:%s+()%S")
    if (head == "stuff" or head == "things" or head == "food" or head == "ingredients" or head == "groceries") and goods(text:sub(listed)) then return "shopping", text:sub(listed), true end
    local fetch = C.errand(text)
    if fetch and goods(C.on_the_way(fetch)) then return "shopping", C.on_the_way(fetch), true end
    -- "Bread from the bakery" is bread, and where from stays with it.
    local sort, shop = (fetch or ""):match("^(.-)%s+from%s+(.+)$")
    if sort and C.SHOPS[shop:lower():match("([%a']+)%.?$") or ""] and goods(sort) then return "shopping", fetch, true end
    local gone = lower:match("^no%s+more%s+(.+)$") or lower:match("^no%s+(.+)%s+left$") or lower:match("almost%s+out%s+of%s+(.+)$") or lower:match("nearly%s+out%s+of%s+(.+)$")
        or lower:match("^low%s+on%s+(.+)$") or lower:match("^the%s+(.+)'s%s+gone$") or lower:match("^(.+)'s%s+gone$")
        or lower:match("running%s+out%s+of%s+(.+)$") or lower:match("running%s+low%s+on%s+(.+)$")
    if gone and #gone < 30 and (not lower:find("'s%s+gone$") or C.staple(gone)) then
        local from = lower:find(gone, 1, true)
        return "shopping", text:sub(from, from + #gone - 1), true
    end
    local bare = lower:gsub("[%.!%?]+$", "")
    -- "brot kaufen"
    local bought = bare:match("^(.+)%s+kaufen$") or bare:match("^(.+)%s+besorgen$")
    if bought and goods(bought) then return "shopping", text:sub(1, #bought), true end
    local off = bare:match("^(.+)%s+has%s+gone%s+off$") or bare:match("^(.+)%s+gone%s+off$")
    if off and C.staple(off) then return "shopping", text:sub(1, #off), true end
    local none = bare:match("^no%s+(.+)$")
    if none and C.staple(none) then return "shopping", text:sub(#bare - #none + 1, #bare), true end
    local empty, state = bare:gsub("^the%s+", ""):match("^(.+)%s+[ia][sr]e?%s+(%a+)$")
    if state ~= "empty" and state ~= "gone" and state ~= "out" then empty = nil end
    -- "Toilet paper out", "coffee almost gone"
    for _, words in ipairs(empty and {} or { "nearly out", "running low", "running out", "almost gone", "nearly gone", "almost empty", "nearly empty", "almost out", "all gone", "finished", "gone", "empty", "out", "alle", "leer" }) do
        local thing = not empty and bare:sub(-#words - 1) == " " .. words and bare:sub(1, #bare - #words - 1):gsub("%s+is$", ""):gsub("%s+are$", "") or nil
        empty = thing and C.staple(thing) and thing or empty
    end
    if empty and C.staple(empty) then
        local from = lower:find(empty, 1, true)
        return "shopping", text:sub(from, from + #empty - 1), true
    end
    if C.staple(bare) then return "shopping", text, false end
    -- "Milk. Bread. Bananas."
    local commas, stops = bare:gsub("%.%s+", ", ")
    if stops > 0 then
        local other = 0
        for _, part in ipairs(C.items(commas)) do if not C.staple(part) then other = other + 1 end end
        if other == 0 then return "shopping", (text:gsub("%.%s+", ", "):gsub("%.$", "")), false end
    end
    -- "bread and butter", "oat milk, cat food"
    local parts = C.items(bare)
    local all = #parts > 1 and #parts <= 12
    for _, part in ipairs(parts) do all = all and C.staple(part) or false end
    if all then return "shopping", text, false end
    return nil, text, false
end

-- What is one thing although it has an "and" in it.
local PAIRS = {
    ["salt pepper"] = true, ["salt vinegar"] = true, ["mac cheese"] = true, ["macaroni cheese"] = true, ["fish chips"] = true,
    ["half half"] = true, ["sweet sour"] = true, ["cheese onion"] = true, ["cookies cream"] = true,
}

-- "recipe pancakes: 200 g flour, 2 eggs": the name and the ingredients, or nil. A pair of two
-- plain words, "bread, cheese", is two of them here. One thing without a number is no list:
-- "recipe for the cake: ask Helga" is something to do.
function C.recipe(text)
    local name, rest = squeeze(text):match("^[rR]ecipe%s*:?%s+([^:]-)%s*:%s*(.*%a.*)$")
    name = name and name:gsub("^for%s+", "") or nil
    if not name or name == "" then return nil end
    local items = FH.week.typed_items(rest)
    if #items < 2 then items = C.items(rest) end
    if #items < 2 and not rest:find("%d") then return nil end
    return name, items
end

-- "milk, eggs and bread" to three items. Every line of shopping she types comes through
-- here; the ingredients of a recipe do not, they are one per line already.
function C.items(text)
    -- "get milk on the way home" that she put on the list herself.
    text = C.on_the_way(C.errand(text) or text)
    local out, kept, from, inside = {}, {}, 1, {}
    -- What is in brackets says more about one thing: "gift for Lena (chalk, size M)".
    text = text:gsub("%b()", function(s)
        inside[#inside + 1] = s
        return "\2" .. #inside .. "\2"
    end)
    while true do
        local first, last = text:find("%s+[aA][nN][dD]%s+", from)
        local german, stop = text:find("%s+[uU][nN][dD]%s+", from)
        if not first then first, last = text:find("%s+[%+&]%s+", from) end
        if german and (not first or german < first) then first, last = german, stop end
        if not first then break end
        local before = (text:sub(1, first - 1):match("([^%s,;]+)$") or ""):lower()
        local after = (text:sub(last + 1):match("^[%w%-]+") or ""):lower()
        -- "2 and a half kg" is a number.
        local half = after == "a" and text:sub(last + 1):lower():find("^a%s+half") ~= nil
        kept[#kept + 1] = text:sub(from, first - 1) .. ((half or PAIRS[before .. " " .. after]) and " and " or ",")
        from = last + 1
    end
    text = table.concat(kept) .. text:sub(from)
    -- A comma inside a number is a decimal: "1,5 l milk".
    text = text:gsub("(%d),(%d)", "%1\1%2"):gsub("[;\n]", ",")
    for part in text:gmatch("[^,]+") do
        part = part:gsub("\1", ","):gsub("\2(%d+)\2", function(n) return inside[tonumber(n)] end)
        part = squeeze(part):gsub("%.$", ""):gsub("^[aA]lso%s+", ""):gsub("^[sS]ome%s+more%s+(%a)", "%1"):gsub("^[mM]ore%s+(%a)", "%1")
        local several = part ~= "" and C.pieces(part)
        -- "Eggs milk butter for pancakes": the last one keeps what it is for.
        local side, use = part:match("^(.-)(%s+for%s.+)$")
        if not several and side then
            several = C.pieces(side)
            if several then several[#several] = several[#several] .. use end
        end
        several = several or { part }
        for _, one in ipairs(several) do if one ~= "" then out[#out + 1] = one end end
    end
    return out
end

local function cut(w, i, used)
    -- Take the word that introduced the date with it, unless that empties the line.
    local first = i
    if i > 1 and LEAD_WORDS[w[i - 1].key] then first = i - 1 end
    -- "parents evening Thursday 19:00, bring a pen" keeps its comma.
    -- So does "haircut Friday 15:30. Bring the card", whose full stop is no part of the time.
    local last = w[i + used - 1]
    local comma = first > 1 and w[i + used] and (last.raw:match(",$") or last.raw:match("[%dm]%.$") and not last.key:match("%.$") and #last.key + 1 == #last.raw) and not w[first - 1].raw:match("%p$")
    for _ = first, i + used - 1 do table.remove(w, first) end
    if comma then w[first - 1].raw = w[first - 1].raw .. "," end
    -- "call back tmr am", "coming fri eve"
    if w[first] then w[first].key = ({ am = "morning", eve = "evening", pm = "afternoon" })[w[first].key] or w[first].key end
    -- "Friday morning": kept for the title when no time says it better.
    if w[first + 2] and PARTS[w[first].key] and w[first + 1].key == "and" and PARTS[w[first + 2].key] then
        w.part = w[first].key .. " and " .. w[first + 2].key
        for _ = 1, 3 do table.remove(w, first) end
    elseif w[first] and PARTS[w[first].key] then w.part = table.remove(w, first).key end
    -- "hoover Saturday Jonas": what stands behind a day is not part of the job.
    if w[first] then w[first].behind = true end
    return first
end

-- "buy a present for Helga by Thursday" has a day, and a shopping list has none: that
-- is a to-do. So is any present.
-- "Need 5 euros for Theo Thursday", "need a babysitter", "need an appointment": in no shop.
C.NO_GOODS = set_of("babysitter babysitters sitter childminder nanny plumber electrician handyman carpenter painter gardener mechanic cleaner tutor doctor vet dentist hairdresser haircut driver volunteer volunteers "
    .. "someone somebody anyone help lift ride appointment appt cash money euro euros eur dollars pounds change signature permission")
function C.no_goods(rest)
    local w = words_of(rest)
    for _, word in ipairs(w) do
        if word.key == "for" or word.key == "from" or word.key == "of" then break end
        if C.NO_GOODS[word.key] then return true end
    end
    return rest:find("^%d+[%.,]?%d*%s?\226\130\172") ~= nil or rest:find("^\226\130\172%s?%d") ~= nil or rest:find("^[%$]%d") ~= nil or rest:find("%s%d%d?:%d%d") ~= nil
end
local function errand(text, today)
    local need = text:lower():match("^need%s+(.+)$") or text:lower():match("^we%s+need%s+(.+)$")
    if need and C.no_goods(need) then return true end
    if not need and not text:lower():find("^buy%s") and not text:lower():find("^get%s") then return false end
    -- Tickets are in no shop with a list.
    if text:lower():find("^%a+%s.*tickets?$") or text:lower():find("^%a+%s.*tickets?%s+for%s") then return true end
    if text:lower():find("^buy%s+an?%s+present") or text:lower():find("^buy%s+an?%s+gift") then return true end
    local w = words_of(text)
    for i = 3, #w do
        -- "buy milk and call the plumber"
        if w[i].key == "every" and w[i + 1] then return true end
        if w[i - 1].key == "and" and VERBS[w[i].key] and not C.ERRANDS[w[i].key] then return true end
        local iso, _, certain = date_at(w, i, today)
        -- "Need milk for tomorrow"
        if iso and need and w[i - 1].key == "for" then return false end
        if iso and (certain or LEAD_WORDS[w[i - 1].key]) then return true end
    end
    return false
end

-- With a photo of it "sort the cellar" and "return this" are jobs, and "Paint everywhere, also
-- on Theo" and "Walk in the snow" are not: what is to be done has its thing behind it.
local PLAYFUL, THING = set_of("bake build clean cook cut drop feed hang mend mow paint pack pick print put set sew sing swap wash water wrap write"),
    set_of("a an the this that these those it them my our his her their your for to new more")
local function plain_job(w)
    -- "Sun evening" is all day and time.
    if not w[1] then return false end
    local i = VERBS[w[1].key] and 1 or starts_job(w, 2) and 2 or 1
    local verb, nxt = w[i].key, w[i + 1] and w[i + 1].key or ""
    for _, word in ipairs(w) do if LIKE_A_JOB[word.key] == "anywhere" then return true end end
    if verb == "new" and nxt:find("^year") then return false end
    return VERBS[verb] and starts_job(w, i) and not PLAYFUL[verb] or (VERBS[verb] or LIKE_A_JOB[verb]) and (THING[nxt] or nxt:find("'s$")) and true or false
end

-- "Clean the litter box, Oskar helped" was done, and "Call me Captain Theo" is no call.
C.JOINED = set_of("helped helps loved laughed laughs giggled cheered smiled enjoyed watched sang danced")
C.CALLED = set_of("me him her us them")
function C.no_job(w)
    for i = 3, #w - 1 do
        if C.JOINED[w[i + 1].key] and (w[i - 1].raw:find("[,;%.!:]$") or w[i - 1].key == "and" or w[i - 1].key == "while") and (w[i].raw:find("^%u") or TELLERS[w[i].key]) then return true end
    end
    return w[1].key == "call" and w[3] ~= nil and C.CALLED[w[2].key] == true and w[3].raw:find("^%u") ~= nil
end

-- What is on paper, and what is only written down when it is still to come.
C.PAPERS = set_of("ticket tickets invitation invitations invite letter appointment appointments voucher vouchers form forms slip flyer leaflet timetable "
    .. "schedule prescription referral reminder registration deadline bill invoice receipt contract booking reservation permission notice")
C.BOOKED = set_of("dentist doctor orthodontist paediatrician pediatrician vet check-up checkup check-ups meeting choir rehearsal exam surgery vaccination flight interview")
C.SHOWS = set_of("play show trip performance fair festival assembly class course ceremony")
C.LED = set_of("at after during from before")
-- "Visit from Helga", "Walk to the lake": the thing, and no job.
C.OUT_THERE = set_of("visit walk drive ride hike climb swim trip")
C.WHITHER = set_of("from to with in on along around through by at up down")

-- "Call me captain, said Theo to the horse": the end of a line says whose words they are.
function C.said_behind(w, people)
    for i = 3, #w - 1 do
        if C.SPEAKS:find(" " .. w[i].key .. " ", 1, true) and w[i - 1].raw:find("[,%.!%?\"\157]$") and (TELLERS[w[i + 1].key] or person_named(people, w[i + 1].key)) then return true end
        if C.SPEAKS:find(" " .. w[i + 1].key .. " ", 1, true) and w[i - 1].raw:find("[,%.!%?\"\157]$") and (TELLERS[w[i].key] or person_named(people, w[i].key)) then return true end
    end
    return false
end

-- "Every Sunday we walk to the lake", "Oskar only eats fish on Tuesdays": a story, and
-- "Choir every Monday 16:00" is what stands on the paper in the photo.
C.IN_A_STORY = set_of("is was are were has had does did who that because where so but then only always never my our")
function C.story(w, people)
    if #w > 16 then return true end
    local clock = false
    for i = 1, #w do clock = clock or time_at(w, i) ~= nil end
    for i, word in ipairs(w) do
        local nxt = w[i + 1] and w[i + 1].key or ""
        -- "Every morning the same: porridge", and "Oskar eats snow every winter" but "Oskar classes every Monday".
        if word.key == "every" and PARTS[nxt] and not clock then return true end
        if i == 1 and not clock and person_named(people, word.key) and nxt:find("[^s]s$") and not nxt:find("['\226]") and not (EVENT_WORDS[nxt] or C.BOOKED[nxt] or C.SHOWS[nxt] or C.PAPERS[nxt]
            or EVENT_WORDS[nxt:sub(1, -2)] or C.BOOKED[nxt:sub(1, -2)] or C.SHOWS[nxt:sub(1, -3)] or C.MEDICINE[nxt]) then return true end
        if TELLERS[word.key] and word.key ~= "kids" and word.key ~= "children" or C.IN_A_STORY[word.key] or C.SPEAKS:find(" " .. word.key .. " ", 1, true)
            or told(word.key) and not UNCLEAR[word.key] then return true end
    end
    return false
end

-- Whether a line that comes with photos is a plan or shows a paper all the same. It is a memory
-- unless the words clearly say otherwise, and a memory's days are read backwards: "Lena and
-- Jonas at the zoo on Sunday", "Theo lost another tooth at 7:30". `days` are those of the photos.
function C.is_plan(text, days, today, people)
    local w = words_of(text)
    if #w == 0 then return false end
    if C.said_behind(w, people) then return false end
    if select(3, assignee(w, people)) then return true end
    local first = person_named(people, w[1].key) and w[2] and 2 or 1
    if plain_job(w) and not C.no_job(w) and not (C.OUT_THERE[w[first].key] and w[first + 1] and C.WHITHER[w[first + 1].key]) then return true end
    -- "Theo wrote a letter to the moon", "Helga with her invitation": somebody is in the picture.
    local deed = first == 2 and (w[2].key == "with" or w[2].key == "and" and w[4] ~= nil and w[4].key == "with")
    for i = 2, #w do
        deed = deed or told(w[i].key) and not UNCLEAR[w[i].key] and R.short_day(w, i) ~= true and (TELLERS[w[i - 1].key] or person_named(people, w[i - 1].key)) and true or false
    end
    local told_day, _, _, _, yearless = C.past_day(text, today)
    local earlier = #(days or {}) > 0
    for _, iso in ipairs(days or {}) do
        earlier = earlier and iso < today or false
        -- "Trip to the lake on 14 January", with a photo from then.
        if told_day and yearless and iso <= today and iso:sub(6) == told_day:sub(6) then return false end
    end
    local story = C.story(w, people)
    R.tidy(w, today)
    local day, booked, event, clock, posted = nil, false, false, false, false
    for i = 1, #w do
        local key, lead, nxt = w[i].key, w[i - 1] and w[i - 1].key or "", w[i + 1] and w[i + 1].key or ""
        if not (story or deed) and (key == "every" or repeat_at(w, i, today)) or key:find("^20[2-9]%d$") and key > today:sub(1, 4) then return true end
        if C.PAPERS[key] and not deed and not (key == "letter" and nxt == "to") then return true end
        local iso, used, certain = date_at(w, i, today)
        if iso and iso >= today and not (AMBIGUOUS_DAY[key] and R.short_day(w, i) ~= true) then
            -- Said of a day to come and of no other.
            if iso > today and (key == "tomorrow" or key == "next" or key == "in" or key == "day" or w[i + used - 1].key:find("^20%d%d$") or key:find("^%d%d%d%d%-") or key:find("%d[%./]%d+[%./]%d"))
                or certain and (lead == "by" or lead == "until" or lead == "till" or lead == "due") then return true end
            day = day or { iso = iso, near = WEEKDAYS[key] ~= nil or D.diff(today, iso) <= 182, week = WEEKDAYS[key] ~= nil }
            posted = posted or lead ~= "at" and time_at(w, i + used, true) ~= nil and nxt ~= "at" and w[i + used].key ~= "at" or false
            -- "Lasagne for dinner Friday"
            if WEEKDAYS[key] and lead == "dinner" and w[i - 2] and w[i - 2].key == "for" then return true end
        end
        if time_at(w, i) or starts_at(w, i) then clock = true end
        -- "at the dentist" is where they were, and "dentist Friday" when they go.
        local led = C.LED[lead] or lead == "the" and w[i - 2] and C.LED[w[i - 2].key]
        if not led then
            booked = booked or C.BOOKED[key] or lead == "no" and C.NO_CLASS[key] or key == "closed" or key == "cancelled" or key == "canceled" or false
            event = event or EVENT_WORDS[key] or C.SHOWS[key] or false
        end
    end
    if deed then return false end
    if clock and (booked or event) and (day ~= nil or not earlier) then return true end
    if not day then return false end
    return posted or booked and (day.week or day.near) or event and day.near and not day.week and day.iso > today or false
end

C.ERRANDS = set_of("post call phone ring book sign pay ask email text renew cancel")
-- Said of somebody, and nothing that is bought.
C.NEWS = { called = true, rang = true, phoned = true, wrote = true, asked = true, said = true, says = true, wants = true, cancelled = true,
    canceled = true, confirmed = true, emailed = true, needs = true, has = true, is = true, are = true, was = true }

C.CARED_FOR = set_of("walk wake teach help watch brush comb")
C.DOSES = set_of("tablet pill vitamins vitamin")
C.MEDICINE = set_of("antibiotics antibiotic medicine drops tablets pills ointment syrup inhaler")
C.FEAST_WITH = set_of("in party dinner lunch brunch breakfast")
-- How somebody is, from today on.
-- "Class 9", "size 9"
C.COUNTED = set_of("class grade year size room platform chapter chapters unit units exercise exercises question questions part volume step task group stage door page pages level number no nr gate bus line x age aged")
C.SICK = set_of("sick ill fever cough coughing vomiting temperature chickenpox lice nits unwell poorly flu conjunctivitis tonsillitis")
C.GIFTS = {}
for word in ("present presents gift gifts card cards cake party surprise letter call idea ideas flowers"):gmatch("%S+") do C.GIFTS[word] = true end

-- Whether a line is about getting a present that it does not name: "buy a birthday present for
-- Jonas", "present for Emma". That is a to-do, nobody's yet, and nothing for the shopping list.
C.WRAPS = set_of("wrap wrapping paper bag bags card cards box boxes tag tags ribbon")
function C.present(w)
    for i, word in ipairs(w) do
        if C.PRESENT[word.key] and not (w[i + 1] and C.WRAPS[w[i + 1].key]) then return true end
    end
    return false
end
C.PRESENT = set_of("present presents gift gifts")
C.FEASTS = set_of("christmas xmas birthday easter")

-- What is given with pleasure, and no errand: "headphones for Jonas". Any other thing for
-- somebody may be needed, so it stays a to-do that offers to be a gift idea.
C.GIFTABLE = set_of("lego duplo playmobil book books novel comic comics atlas headphones headphone earphones earbuds speaker headlamp headtorch torch lamp "
    .. "game games boardgame puzzle puzzles jigsaw toy toys doll dolls teddy plush dinosaur dinosaurs robot drone kite marbles yoyo "
    .. "scarf perfume jewellery jewelry necklace bracelet earrings ring watch camera guitar ukulele drum drums keyboard microphone "
    .. "skateboard scooter bike skates sledge sled football basketball racket trampoline voucher vouchers mug poster telescope microscope binoculars "
    .. "paints crayons easel journal diary sketchbook hammock tent slippers record vinyl console playstation nintendo switch kindle subscription")
-- What a person needs, or somebody does: never offered as a gift.
C.NO_GIFT = set_of("antibiotics antibiotic medicine drops tablets pills ointment syrup inhaler plasters prescription bag bags kit lunch lunchbox snack snacks food "
    .. "form forms passport ticket tickets appointment photo photos letter card cards cake cakes party surprise call money fee fees nappies homework test "
    .. "babysitter taxi lift ride haircut dentist doctor paediatrician vet lesson lessons class course school time room bed help costume invitation invitations "
    .. "balloons decoration decorations dinner breakfast soup milk water uniform size nothing something day days swim place table order parcel post key keys pass")

-- A thing for a person: "headphones for Jonas", "buy Lena a chalk bag", "Christmas present
-- Jonas: headphones", "gift Jonas headphones". Returns the person, the words of the thing
-- alone, and how it was said: "named" when the line calls it a present, true for what is given
-- with pleasure, "perhaps" for what may as well be needed. nil when it is none of these.
function C.gift(w, people)
    local function named(i) return w[i] and not w[i].key:find("['\226]") and person_named(people, w[i].key) or nil end
    local function from(i, last)
        local out = {}
        for k = i, last or #w do out[#out + 1] = w[k] end
        while out[2] and (out[1].key == "a" or out[1].key == "an" or out[1].key == "some") do table.remove(out, 1) end
        return out
    end
    -- "theo present for kita friend" is one he gives.
    if #w < 3 or named(1) and C.PRESENT[w[2].key] and w[3].key == "for" then return nil end
    -- The line says that it is a present: "gift idea Lena: chalk bag", "Lena's present: headlamp".
    local i = 1
    local p = person_named(people, w[1].key)
    if p then i = 2 end
    while w[i] and C.FEASTS[w[i].key] do i = i + 1 end
    local idea = w[i] and (w[i].key == "idea" or w[i].key == "ideas")
    if w[i] and (C.PRESENT[w[i].key] or idea) then
        i = i + 1
        if not idea and w[i] and (w[i].key == "idea" or w[i].key == "ideas") then i = i + 1 end
        if w[i] and w[i].key == "for" then
            i = i + 1
            if named(i) then p = nil end
        end
        local whole = p and w[1].key:find("['\226]")
        if not p then
            p = named(i)
            i = i + 1
        end
        if w[i] and w[i].key == "for" and w[i + 1] and C.FEASTS[w[i + 1].key] then i = i + 2 end
        local colon = i > 1 and w[i - 1].raw:find(":$") ~= nil
        -- "Gift for Jonas parents" is nothing for Jonas.
        if not p or not w[i] or C.NOT_MINE[w[i].key] then return nil end
        -- "gift Jonas headphones", and not "present Jonas by Friday" or "Lena's present is ready".
        for k = i, colon and 0 or #w do
            local key = w[k].key
            if whole or idea or WEEKDAYS[key] or MONTHS[key] or LEAD_WORDS[key] or key:find("^%d") or key == "tomorrow" or key == "today" or key == "tonight"
                or k == i and (ABOUT[key] or VERBS[key] or C.NEWS[key] or C.COMES[key] or key == "still" or key == "ready") then return nil end
        end
        return p, from(i), "named"
    end
    -- "buy Lena a chalk bag", "get Theo a new lunchbox"
    local verb = w[1].key
    if (verb == "buy" or verb == "order" or verb == "get") and named(2) and not WAY[w[3].key] and not LEAD_WORDS[w[3].key] and not ABOUT[w[3].key]
        and (verb ~= "get" or w[4] and (w[3].key == "a" or w[3].key == "an" or w[3].key == "some" or w[3].key == "new" or w[3].key == "the")) then
        for k = 3, #w do if C.NO_GIFT[w[k].key] and k < #w or C.NO_GIFT[w[k].key] and w[k].key ~= "bag" then return nil end end
        return named(2), from(3), "perhaps"
    end
    -- "headphones for Jonas", "buy headphones for Jonas", "book about whales for Theo"
    local at = nil
    for k = 2, #w - 1 do if w[k].key == "for" and named(k + 1) then at = k end end
    local first = (verb == "buy" or verb == "get" or verb == "order") and 2 or 1
    if not at or at <= first or at - first > 5 or at + 1 < #w and not (w[at + 2].key == "for" or w[at + 2].key == "size") then return nil end
    local book = first == 1 and verb == "book" and (at == 2 or w[2].key == "about")
    if first == 1 and not book and (VERBS[verb] or LIKE_A_JOB[verb] and verb ~= "new" and verb ~= "another") then return nil end
    local good = "perhaps"
    for k = first, at - 1 do
        local key = w[k].key
        if C.NO_GIFT[key] or C.GIFTS[key] or C.TROUBLE[key] or C.EXAMS[key] or C.SPORTS[key] and k == at - 1 or w[k].raw:find("[:,]$") or key == "and" or C.staple(key) or k > first and (VERBS[key] and key ~= "set" and key ~= "book" or C.NEWS[key]) then return nil end
        if C.GIFTABLE[key] then good = true end
    end
    local thing = from(first, at - 1)
    -- "trainers for Theo size 32" keeps its size.
    for k = at + 2, w[at + 2] and w[at + 2].key == "size" and #w or 0 do thing[#thing + 1] = w[k] end
    return named(at + 1), thing, good
end

-- "milk, bread, 2 kg flour" is a shopping list, and "call Helga, pack" is not.
local function list_of_things(text, today, people)
    if text:find("[:%?!\"]") then return false end
    local items = C.items(text)
    -- "Milk and glue stick" has one thing in it that everybody buys.
    if not text:find(",") then
        local known = false
        for _, item in ipairs(#items > 1 and items or {}) do
            local key = item:lower()
            for _, word in ipairs(words_of(key)) do if OUTING[word.key] or EVENT_WORDS[word.key] or DISHES[word.key] or LIKE_A_JOB[word.key] or C.SPORTS[word.key] then return false end end
            known = known or C.staple(key)
            if #words_of(key) > 2 and not C.staple(key) then return false end
        end
        if not known then return false end
    end
    for _, item in ipairs(items) do
        local w = words_of(item)
        -- "Card for Helga" between sellotape and wrapping paper.
        local meant = #items > 2 and #w > 2 and #w < 5 and w[#w - 1].key == "for" and not LIKE_A_JOB[w[1].key] and person_named(people, w[#w].key)
        if #w > 4 or VERBS[w[1].key] or not meant and mentioned(w, people) then return false end
        for i = 1, #w do
            -- "paediatrician called, vaccination in March" is a phone call.
            if C.NEWS[w[i].key] or #w > 1 and MONTHS[w[i].key] and w[i].key ~= "may" then return false end
            if date_at(w, i, today) or time_at(w, i) or repeat_at(w, i, today) then return false end
        end
    end
    return #items > 1
end

-- "dinner Thursday: lasagne", "Thursday dinner lasagne" and "lasagne for dinner Thursday" are what is cooked:
-- returns the dish and the day, or nil. "Dinner Friday at Helga's", "dinner with Jonas"
-- and "invite Helga for dinner" are not. `sure` when the reader said that it is one.
local NO_DISH = {}
for word in ("with at out party invitation invite ask book reserve reservation table meet meeting call order pick get plan "
    .. "shop guests friends visitors dress every each what what's who need thaw defrost bring wait leave home late idea ideas"):gmatch("%S+") do
    NO_DISH[word] = true
end
local COOKING = { cook = true, make = true, have = true }
-- "dinner lasagne thu", "tea fish fingers wed": the meal in front and what there is. What
-- else begins like that, "dinner money", "dinner plates", is none.
C.NO_DINNER = set_of("money plate plates table tables jacket lady duty date dates club box boxes set service cruise restaurant reservation canteen colleagues team office work neighbours neighbors family kids "
    .. "everyone everybody all us parents school class for is are was who whose when where how why together cancelled canceled off no not menu menus plans list tray trays delivery")
C.FOOD = set_of("sausages mash rice beans toast potatoes chips sandwiches sandwich steak salmon pie bake gratin veg veggies wings ribs mince pesto eggs suppe nudeln")
-- "Tea milk" may be two things to buy: behind that word only what is cooked counts.
function C.eats(w, tea)
    local names = {}
    for _, word in ipairs(w) do
        local key = word.key:gsub("[%.!%?]+$", "")
        if DISHES[key] or C.FOOD[key] then return true end
        names[#names + 1] = key
    end
    local name = table.concat(names, " ")
    return C.MEALS[name] or not tea and (FH.shelves.of(name) or 6) < 6 or false
end
local function dinner(w, today, people, sure)
    local rest, date, from = {}, nil, nil
    for i = 1, #w do
        if w[i].key == "dinner" and (i == 1 or w[i - 1].key == "for" and i > 2) then from = i break end
    end
    -- The day may stand anywhere behind the dish then.
    local leads = not sure and w[2] ~= nil and (from == 1 or w[1].key == "tea" or w[1].key == "supper")
    if leads then from = 1 end
    for i = 2, leads and #w or 0 do
        if w[i].key:find("^%d%d?$") and not date_at(w, i, today) or repeat_at(w, i, today) then return nil end
    end
    local skip, first = {}, w[1] and LEAD_WORDS[w[1].key] and 2 or 1
    -- "Friday dinner: raclette", "on 5 January dinner raclette"
    local begins, long = nil, 0
    if w[first] then begins, long = date_at(w, first, today) end
    if not from and begins and w[first + long] and w[first + long].key == "dinner" then
        date, from = begins, first + long
        for k = 1, from do skip[k] = true end
    elseif not from and not sure then
        return nil
    elseif from then
        skip[from] = true
        if from > 1 then skip[from - 1] = true end
    end
    -- "Friday lentil soup for dinner", "lentil soup on Friday for dinner"
    for i = 1, from and not date and not sure and from > 1 and from - 2 or 0 do
        local iso, n = date_at(w, i, today)
        local lead = i > 1 and LEAD_WORDS[w[i - 1].key]
        if iso and not date and #w > n + 2 and (i == 1 or i == 2 and lead or i + n == from - 1) then
            date = iso
            for k = lead and i - 1 or i, i + n - 1 do skip[k] = true end
        end
    end
    for i = from and from + 1 or 1, #w do
        local iso, n, certain = date_at(w, i, today)
        if iso and not certain and AMBIGUOUS_DAY[w[i].key] and not LEAD_WORDS[w[i - 1] and w[i - 1].key or ""] then iso = nil end
        if iso and not date and (sure or i == from + 1 or i == from + 2 and LEAD_WORDS[w[i - 1].key] or leads and (certain or i + n > #w)) then
            date = iso
            for k = i, i + n - 1 do skip[k] = true end
            if i > 1 and LEAD_WORDS[w[i - 1].key] then skip[i - 1] = true end
        end
        if not sure and time_at(w, i, true) then return nil end
    end
    for i, word in ipairs(w) do
        if not skip[i] then rest[#rest + 1] = word end
    end
    if #rest > 1 and COOKING[rest[1].key] then table.remove(rest, 1) end
    if #rest == 0 then return nil end
    if not sure then
        -- "dinner ideas" has no day, "dinner Bergers sat" is no dish, and "pizza for dinner" is tonight.
        local eaten = leads and C.eats(rest, w[1].key ~= "dinner")
        if leads and not eaten and (not date or w[1].key ~= "dinner") then return nil end
        -- "dinner tacos sat with the Bergers" has guests.
        -- "sat raclette with bergers 6"
        if #rest > 3 and rest[#rest].raw:find("^%d%d?$") and not leads then return nil end
        for i, word in ipairs(leads and rest or {}) do if word.key == "with" and not (rest[i + 1] and C.eats({ rest[i + 1] })) then return nil end end
        for i, word in ipairs(leads and not eaten and rest or {}) do
            if C.NO_DINNER[word.key:gsub("'s$", "")] or FAMILY[word.key:gsub("'s$", "")] or i > 1 and word.raw:find("^%u") or i == 1 and w[1].raw:find("^%l") and word.raw:find("^%u") then return nil end
        end
        for i, word in ipairs(rest) do
            -- "Lentil soup with salad" is a dish; "with friends" has the friends in it.
            if NO_DISH[word.key] and not (word.key == "with" and i > 1) or person_named(people, word.key) then return nil end
        end
    end
    return rest, date or today
end

local function join(w)
    local parts = {}
    for _, word in ipairs(w) do parts[#parts + 1] = word.raw end
    return (squeeze(table.concat(parts, " ")):gsub("[%s,;:%-]+$", ""):gsub("^[%s,;:%-]+", ""))
end

-- "dentist Friday 15:30 and buy milk": the second thing, which has to be a line of its own.
function C.second(text, today)
    local w = words_of(text)
    local dated = false
    for i = 1, #w - 2 do
        dated = dated or date_at(w, i, today) ~= nil or w[i].key:find("^%d%d?:%d%d$") ~= nil
        if dated and i > 1 and w[i].key == "and" and VERBS[w[i + 1].key] then
            local rest = {}
            for k = i + 1, #w do rest[#rest + 1] = w[k].raw end
            return table.concat(rest, " ")
        end
    end
    return nil
end

-- "Lena and Jonas take turns emptying the dishwasher", "dishwasher in turns, Lena and
-- Jonas": { first, with }, taken out of the words. Without two names only that it was said.
C.HOLIDAYS = "The hub knows no public holidays. Write “school holidays” to leave those out."
function C.in_turns(w, people, me)
    local at, n = nil, 0
    for i, word in ipairs(w) do
        local nxt = w[i + 1] and w[i + 1].key
        if nxt == "turns" and (word.key == "take" or word.key == "taking" or word.key == "in" or word.key == "by") then at, n = i, 2 end
        -- "Jonas and Lena alternate bins"
        if not at and word.key == "alternate" and i > 3 and person_named(people, w[i - 1].key) and person_named(people, w[i - 3].key) then at, n = i, 1 end
        -- "Lena or Jonas vacuum every Saturday"
        local again = nxt and word.key == "or" and i > 1 and person_named(people, w[i - 1].key) and person_named(people, nxt)
        for _, other in ipairs(again and w or {}) do
            if not at and (other.key == "every" or other.key == "each" or other.key == "daily" or other.key == "weekly" or R.plural_day(other.key)) then at, n = i, 1 end
        end
        if not at and (word.key == "alternating" or word.key == "alternately") then at, n = i, 1 end
    end
    if not at then return nil end
    for _ = 1, n do table.remove(w, at) end
    if w[at] and (w[at].key == "with" or w[at].key == "at" or w[at].key == "to") and #w > at then table.remove(w, at) end
    local names, from = {}, nil
    -- "Jonas and I take turns"
    local function is_me(word) return me ~= nil and word.key == "i" end
    -- "Take Theo to swimming with Jonas and Mira in turns": those two.
    local begin = 1
    if at > 4 and w[at - 4].key == "with" and person_named(people, w[at - 3].key) and w[at - 2].key == "and" and person_named(people, w[at - 1].key) then
        table.remove(w, at - 4)
        begin = at - 4
    end
    for i, word in ipairs({ unpack(w, begin) }) do
        local p = is_me(word) and me or person_named(people, word.key)
        if p then
            from = from or i + begin - 1
            names[#names + 1] = p
        elseif from and not (word.key == "and" or word.key == "&") then
            break
        end
    end
    -- "Bins every Wednesday in turns with Lena": the other one is who writes it.
    if #names == 1 and me and me.id ~= names[1].id then table.insert(names, 1, me) end
    -- Nobody knows yet who writes it: one name is left.
    if not me and #names == 1 and #w > 3 and w[from + 1] and w[from + 1].key == "and" and w[from + 2] and w[from + 2].key == "i" then
        for _ = 0, 2 do table.remove(w, from) end
        return { first = names[1] }
    end
    if #names < 2 or #w <= 2 * #names - 1 then return {} end
    while w[from] and (is_me(w[from]) or person_named(people, w[from].key) or w[from].key == "and" or w[from].key == "&") do table.remove(w, from) end
    local others = {}
    for i = 2, #names do others[#others + 1] = first_word(names[i].name) end
    return { first = names[1], with = FH.rules.TURNS .. table.concat(others, ", ") }
end

-- "Everyone tidy up today", "zoo Saturday, all of us": settled, and takes those words out.
-- "Dinner at 8" is in the evening, and so is anything "tonight at 8".
C.PARTY_OF = set_of("leaving work office xmas christmas")
C.EVENINGS = set_of("dinner drinks movie film cinema concert theatre theater opera pub gig party disco eve")
function C.late(w, text)
    if (text:lower() .. " "):find("%d%s*[ap]m%A") then return nil end
    local late = nil
    for i, word in ipairs(w) do
        if word.key == "morning" or word.key == "early" or word.key == "breakfast" then return nil end
        if word.key == "tonight" or word.key == "evening" or word.key == "night" and i > 1 and (WEEKDAYS[w[i - 1].key] or w[i - 1].key == "tomorrow") or (word.key == "eve" and i > 1 and w[i - 1].key:find("^parent")) then
            late = "said"
        elseif C.EVENINGS[word.key] or word.key == "guests" or word.key == "band" or i > 1 and (word.key == "over" or word.key == "do" and C.PARTY_OF[w[i - 1].key] or word.key == "club" and w[i - 1].key == "book") then
            late = late or "likely"
        elseif C.AFTER_WORK[word.key] and (word.key ~= "home" or i > 1 and i <= 3) or word.key == "night" and i > 1 and w[i - 1].key == "date" then
            late = late or "maybe"
        end
    end
    return late
end
-- A babysitter, a choir and "Jonas home thu 7" are mostly for the evening, up to 8.
C.AFTER_WORK = set_of("babysitter babysitting sitter choir rehearsal home")
-- What begins at 7 or 8 in the morning, if at that hour.
C.BY_DAY = set_of("school kita kindergarten work office train flight airport taxi breakfast run running bins shower blood plumber electrician builder builders")
-- "19:00" for "yoga Friday 7", which is read as 07:00. nil where the line leaves no doubt.
function C.other_half(text, read)
    local h = read.time and read.time:match("^0([678]):00$")
    if not h or read.time_to then return nil end
    local bare = false
    for _, word in ipairs(words_of(text)) do
        if word.key == h then bare = true end
        if word.key == "morning" or word.key == "early" or word.key == "am" or C.OPEN_BY_DAY[word.key] or C.TRADES[word.key] or C.BY_DAY[word.key] then return nil end
    end
    return bare and string.format("%02d:00", tonumber(h) + 12) or nil
end
-- "07:00" to "19:00", when the line did not say 07:00 itself.
function C.to_evening(time, late, text)
    local h = time and tonumber(time:sub(1, 2)) or 0
    if h < 5 or h > (late == "said" and 11 or late == "maybe" and 8 or 9) or (" " .. text):find("%D" .. time) and h < 10 then return time end
    return string.format("%02d", h + 12) .. time:sub(3)
end

-- "Theo piano 5:15 Tuesday", "collect Lena at 5:30": what children do is in the afternoon. A train, a
-- shift and "Jonas swimming 5:30" may as well be in the morning, and that is said.
C.FETCHES = set_of("pick picks collect collects fetch fetches")
function C.afternoon(text, people, today)
    local child, grown, does, fetched = false, false, false, false
    for _, word in ipairs(words_of(text)) do
        if C.BY_DAY[word.key] or C.TRAVELS[word.key] or word.key == "morning" or word.key == "early" or word.key == "am" then return false end
        local p = person_named(people, (word.key:gsub("['\226].*$", "")))
        local old = p and (p.birthday and FH.dates.age_on(p.birthday, today, false) >= 16 or not p.birthday and p.role and p.role ~= "child")
        if p and not old then child = true elseif p then grown = true end
        fetched = fetched or C.FETCHES[word.key] or false
        does = does or C.is_event(word.key) or false
    end
    return fetched and (child or grown) or does and (child or not grown)
end
C.TRAVELS = set_of("fly plane ferry bus boat coach leave leaving departure departs alarm shift jog jogging holiday sunrise ward")

-- What the writer calls his own: "my dentist", "dentist for me", "I have yoga". Returns true
-- and takes out the words that only say so. "My mum" is somebody else.
C.BRINGS = set_of("give gives show shows bring brings let lets help helps make makes leave leaves ask asks tell tells")
C.NOT_MINE = set_of("mum mom dad mother father parents son daughter kids children sister brother husband wife boss family in-laws aunt uncle cousin cousins nephew niece "
    .. "mummy daddy mama papa grandma granny grandpa grandad grandmother grandfather partner friend friends colleague neighbour neighbours")
function C.mine(w, dated)
    -- "me yoga wed", "haircut me fri 5"
    if dated and #w == 1 and w[1].key == "off" then return true end
    if dated and #w > 1 and w[1].key == "me" and w[2].key ~= "and" then
        table.remove(w, 1)
        return true
    elseif dated and #w > 1 and w[#w].key == "me" and not (ABOUT[w[#w - 1].key] or VERBS[w[#w - 1].key] or C.BRINGS[w[#w - 1].key]) then
        table.remove(w)
        return true
    end
    for i = 1, #w - 1 do
        if w[i].key == "for" and w[i + 1].key == "me" and #w > 2 then
            table.remove(w, i)
            table.remove(w, i)
            return true
        end
    end
    if dated and w[1] and (w[1].key == "i" and w[2] and (w[2].key == "have" or w[2].key == "got") or w[1].key == "i've" and w[2] and w[2].key == "got") and #w > 2 then
        table.remove(w, 1)
        table.remove(w, 1)
        if #w > 1 and (w[1].key == "a" or w[1].key == "an" or w[1].key == "my" or w[1].key == "the") then table.remove(w, 1) end
        return true
    end
    for i = 1, #w - 1 do
        if w[i].key == "my" and not C.NOT_MINE[w[i + 1].key:gsub("'s$", "")] then
            if i == 1 then table.remove(w, 1) end
            return true
        end
    end
    return false
end

-- "Jonas and I theatre Saturday", "me and Jonas", and with a day "I work late Thursday", "I am at
-- the dentist Friday 9:00": the writer is in it. Takes out the words that say so, and returns
-- whether it is so and the names of the others.
C.WISHES = set_of("have need must want would could should think hope wish forgot might got can't cannot don't promised")
function C.writer(w, people, dated)
    local names, mine, i = {}, false, 1
    while w[i] do
        local p = not w[i].key:find("['\226]") and person_named(people, w[i].key)
        if not p and w[i].key ~= "i" and w[i].key ~= "me" then
            if i > 1 then return false end
            break
        end
        mine = mine or not p
        if p then names[#names + 1] = first_word(p.name) end
        i = i + 1
        if w[i] and (w[i].key == "and" or w[i].key == "&") then i = i + 1 elseif not w[i - 1].raw:find(",$") then break end
    end
    if mine and #names > 0 and w[i] and w[1].raw:find("[%a,]$") then
        for _ = 1, i - 1 do table.remove(w, 1) end
        return true, table.concat(names, ", ")
    end
    local one = w[1] and w[1].key:gsub("\226\128\153", "'")
    if not dated or not (one == "i" or one == "i'm" or one == "i'll") or not w[2] or C.WISHES[w[2].key] or #w < 3 and w[2].key ~= "away" then return false end
    table.remove(w, 1)
    while #w > 1 and (w[1].key == "am" or w[1].key == "will" or w[1].key == "be") do table.remove(w, 1) end
    if w[1].key == "at" and #w > 2 and (w[2].key == "the" or w[2].key == "a") then for _ = 1, 2 do table.remove(w, 1) end end
    return true
end

-- "tacos Friday and pizza Saturday", "Lena dentist Monday 9:00, Theo haircut Tuesday 14:00",
-- "physio Thu 8am, Tue 9am": things that each have a day of their own, as lines. nil when that
-- is in doubt. Three at the most, and a week of dinners. The second result is what may be meant
-- with "Lena dentist, Theo haircut Wednesday 14:00": both of them on that day.
C.BY_WEEKS = set_of("weekly biweekly three_weekly four_weekly five_weekly six_weekly eight_weekly")
C.NO_START = set_of("back home then again afterwards later until return from to at with")
function C.parts(text, opts)
    if text:find('[%?!"\n]') or text:find("\226\128[\156\158]") or not (text:find("[,;]") or text:lower():find("%sand%s")) then return nil end
    -- "Jonas: ..." and "dinner: ..." stand for all of them.
    local lead, body = text:match("^(%a+:)%s+(.+)$")
    if not lead or WEEKDAYS[lead:sub(1, -2):lower()] then lead, body = nil, text end
    local items = C.items(body)
    if #items < 2 or #items > 7 then return nil end
    local own = { today = opts.today, people = opts.people, me = opts.me, single = true }
    local out, days, served, before, timed, dinners, undated, dated, whose = {}, {}, 0, nil, false, true, nil, nil, nil
    for _, item in ipairs(items) do if C.parse(item, own).kind == "dinner" then served = served + 1 end end
    served = served > #items / 2
    for n, item in ipairs(items) do
        local w = words_of(item)
        local at, used = nil, 0
        for k = 1, #w do
            local iso, long, certain = date_at(w, k, opts.today)
            if iso and not at and (certain or w[k].raw:find("^%u") or LEAD_WORDS[w[k - 1] and w[k - 1].key or ""]) then at, used = k, long end
        end
        -- What stands beside the day and the time.
        local others, when, front, clock = {}, {}, {}, false
        local k = 1
        while w[k] do
            local span = k == at and used or 0
            if span == 0 then
                local t, long = time_at(w, k, at ~= nil and k == at + used)
                if not t then t, long = starts_at(w, k) end
                if t then span, clock = long, true end
            end
            if span == 0 and (LEAD_WORDS[w[k].key] or w[k].key == "at") and w[k + 1] and (k + 1 == at or time_at(w, k + 1)) then span = 1 end
            if at and k < at and span == 0 then front[#front + 1] = w[k].raw end
            for j = k, k + math.max(span, 1) - 1 do table.insert(span > 0 and when or others, w[j]) end
            k = k + math.max(span, 1)
        end
        local first = others[1] and others[1].key or ""
        -- "Monday, Tuesday, Wednesday" are days in a row, though today is Tuesday.
        if served and at and days[#days] and WEEKDAYS[w[at].key] then
            local iso = date_at(w, at, opts.today)
            local later = days[#days]
            if iso < later and D.diff(iso, later) < 7 and D.weekday(iso) > D.weekday(later) then
                local said, new = {}, D.add(iso, 7)
                w[at] = { raw = new, key = new }
                for _, word in ipairs(w) do said[#said + 1] = word.raw end
                item = table.concat(said, " ")
            end
        end
        if at then days[#days + 1] = (date_at(w, at, opts.today)) end
        -- "Football every Mon and Wed 17:00 Lena": the name says who, and is nothing by itself.
        local whom = at and #others > 0
        for _, word in ipairs(others) do whom = whom and (person_named(own.people, word.key) ~= nil or word.key == "&" or word.key == "with") or nil end
        if whom and n > 1 then return nil end
        if at and #others == 0 then
            if not before or not timed or not clock then return nil end
            item = before .. " " .. item
        elseif at then
            before, timed = #front > 0 and table.concat(front, " ") or nil, clock
        end
        if #others > 0 then
            local r = C.parse((lead and (lead .. " ") or "") .. item, own)
            local w1 = person_named(own.people, first) and 2 or 1
            -- "fish Friday" among tacos and pizza is dinner, too.
            if served and r.kind == "todo" and at and #others < 4 and not r.person_id and not starts_job(others, 1) then item, r.kind = "dinner: " .. item, "dinner" end
            -- "Theo swimming Tuesday and football Thursday": both are his.
            if n == 1 and w1 == 2 then whose = others[1].raw end
            if n > 1 and whose and #others == 1 and C.SPORTS[first] and not r.person_id then item = whose .. " " .. item end
            local job = r.kind == "todo" and at and (C.SPORTS[others[w1] and others[w1].key or ""] or starts_job(others, w1) or LIKE_A_JOB[first] == true or #others > 1 and not C.COMES[first])
            -- "Tidy the cellar Saturday and the attic Sunday": the attic is no entry by itself.
            if n > 1 and r.kind == "todo" and at and not (C.SPORTS[others[w1] and others[w1].key or ""] or starts_job(others, w1) and #others > w1) then return nil end
            if n > 1 and (C.NO_START[first] or C.COMES[first]) or r.hint or not (r.kind == "dinner" or r.kind == "event" or job or not at and r.kind == "todo") then return nil end
            dinners = dinners and r.kind == "dinner" or false
            if not at then
                if undated or #others < 2 or not person_named(own.people, first) or starts_job(others, 2) then return nil end
                undated = { n = n, line = item, who = first }
            elseif #items == 2 then
                local said = {}
                for _, word in ipairs(when) do said[#said + 1] = word.raw end
                dated = { line = item, who = first, when = table.concat(said, " "), kind = r.kind }
            end
        end
        out[n] = (lead and (lead .. " ") or "") .. item
    end
    if undated then
        if not dated or dated.kind ~= "event" or dated.who == undated.who or not person_named(own.people, dated.who) or lead then return nil end
        out[undated.n] = undated.line .. " " .. dated.when
        return nil, out
    end
    return (#out <= 3 or dinners) and out or nil
end

-- "buy milk, call the dentist tomorrow", "call the dentist, buy milk and eggs": what is to buy
-- in one piece, and one job before or behind it. Returns the things and the job.
function C.mixed(text, opts)
    if not text:find("[,;]") and not text:lower():find("%sand%s") or text:find(":%s") or text:find("[%?!\"]") then return nil end
    local things, job, last, bought = {}, nil, nil, false
    local said = C.items(text)
    if #said < 2 then return nil end
    for _, part in ipairs(said) do
        local w = words_of(part)
        local buys = (w[1].key == "buy" or w[1].key == "get") and #w > 1
        local bare = buys and squeeze(part:match("^%S+%s+(.*)$")) or part
        bought = bought or buys
        -- "Buy birthday candles" is for the list here, where it is by itself.
        if (buys or not VERBS[w[1].key]) and (goods(bare) or buys and opts and #w < 5 and C.parse(part, { today = opts.today, people = opts.people, me = opts.me, single = true }).kind == "shopping") then
            if last == "job" and #things > 0 then return nil end
            things[#things + 1] = bare
            last = "thing"
        else
            local timed = false
            for i = 1, #w do timed = timed or time_at(w, i) ~= nil end
            local does = #w > 1 and VERBS[w[1].key] and (not buys and (C.ERRANDS[w[1].key] or THING[w[2].key] or w[1].key == "pick" and w[2].key == "up" and #w > 2) or C.present(w))
            if job or not does and not (timed and #w > 1 and not C.staple(w[1].key)) then return nil end
            job, last = part, "job"
        end
    end
    -- "Milk and call the plumber"
    if not job or #things == 0 or not bought and #things < 2 and not C.staple(things[1]:lower()) then return nil end
    return things, job
end

C.ABOUT_ALL = {}
for word in ("is are was were has had loves likes says said else wants knows got went"):gmatch("%S+") do C.ABOUT_ALL[word] = true end
function C.for_all(w)
    local first, nxt = w[1] and w[1].key, w[2] and w[2].key
    if (first == "everyone" or first == "everybody") and #w > 1 and not C.ABOUT_ALL[nxt] then
        table.remove(w, 1)
        return true
    end
    if first == "all" and nxt == "of" and w[3] and w[3].key == "us" and #w > 3 and not C.ABOUT_ALL[w[4].key] then
        for _ = 1, 3 do table.remove(w, 1) end
        return true
    end
    local n = #w
    if n > 3 and w[n].key == "us" and w[n - 1].key == "of" and w[n - 2].key == "all" then
        for _ = 1, 3 do table.remove(w) end
        if (w[#w].key == "with" or w[#w].key == "for") and #w > 1 then table.remove(w) end
        return true
    end
    return false
end

-- "We go to Helga Sunday", "kids to Helga's Saturday", "family dinner at Helga's": all of them
-- are there, and it is not Helga's. Takes out the "we".
C.TOWARDS = set_of("to at in")
C.ALL_GO = set_of("go going drive driving visit fly travel meet are leave stay")
C.FAMILY_DO = set_of("dinner lunch brunch breakfast trip day outing holiday photo photos walk picnic party meeting time weekend evening afternoon")
function C.all_going(w)
    local at = w[1] and (w[1].key == "the" or w[1].key == "our") and 2 or 1
    local first, nxt = w[at] and w[at].key or "", w[at + 1] and w[at + 1].key or ""
    -- "We are having curry" is dinner, and "we're eating at Helga's" an outing.
    local meal = first == "we're" and nxt or nxt == "are" and w[at + 2] and w[at + 2].key
    local eaten = false
    for i = at, (meal == "having" or meal == "eating") and #w or 0 do
        eaten = w[i].key ~= "with" and not w[i].key:find("%d:%d") and (eaten or C.is_dish(w[i].key)) or false
        if eaten == false and (w[i].key == "with" or w[i].key:find("%d:%d")) then break end
    end
    if eaten then
        for _ = 1, first == "we're" and 2 or 3 do table.remove(w, at) end
        return false
    end
    if (first == "we" or first == "we're") and w[at + 2] and (first == "we're" or C.ALL_GO[nxt]) then
        table.remove(w, at)
        if w[at].key == "are" then table.remove(w, at) end
        return true
    end
    return (first == "kids" or first == "children") and C.TOWARDS[nxt] == true and w[at + 2] ~= nil or first == "family" and C.FAMILY_DO[nxt] == true
end

-- "Theo antibiotics", "give Oskar his tablet": nobody goes there, it is to be done.
function C.takes_medicine(w)
    -- (Who takes vitamins does so without help.)
    if w[1] and w[1].key == "take" and w[2] and w[2].key:find("^vitamins?$") then return false end
    for i, word in ipairs(w) do if C.MEDICINE[word.key] or C.DOSES[word.key] or word.key == "give" and i == 1 then return true end end
    return false
end

-- A time long gone in front, and no job: "Easter 2024 at the lake", "last weekend at the zoo",
-- "the day we got Oskar, May 2021". "Tax return 2023" is still to be done.
C.THEN = set_of("easter christmas xmas halloween summer winter autumn spring holiday holidays weekend")
C.STILL_TO_DO = set_of("photo photos book album tax taxes return form report bill invoice receipts papers present presents gift gifts card cards tickets booking")
function C.long_ago(w, today)
    if #w < 3 or starts_job(w, 1) or LIKE_A_JOB[w[1].key] then return false end
    for i, word in ipairs(w) do if C.STILL_TO_DO[word.key] or C.PAPERS[word.key] or starts_job(w, i) and i > 2 and w[i - 1].raw:find("[,:]$") then return false end end
    if w[1].key == "last" and C.THEN[w[2].key] then return w[2].key ~= "holiday" and w[2].key ~= "holidays" end
    local day = w[1].key == "the" and w[2].key == "day" and (w[3].key == "we" or w[3].key == "he" or w[3].key == "she" or w[3].key == "they" or w[3].key == "i")
    if not (day or C.THEN[w[1].key] or w[1].key == "our" and C.THEN[w[2].key]) then return false end
    local around = R.around(w, today)
    return around ~= nil and around.year ~= nil and around.day < today:sub(1, 7)
end

-- Whom a present is for, by id: nobody asks them to get it.
function C.receivers(read, people)
    local out = {}
    if read.may_be_gift or C.present(words_of(read.title)) then
        -- One for his parents is no secret from him.
        local title = read.title:gsub("%S+%s+(%a+)", function(word) return C.NOT_MINE[word:lower()] and "" or nil end)
        for _, p in ipairs(C.all_mentioned(title, people)) do out[p.id] = true end
    end
    return out
end

-- How many nights a line speaks of: "3 nights", "two nights". nil without.
C.FEW = { one = 1, two = 2, three = 3, four = 4, five = 5, six = 6, seven = 7 }
function C.nights(text)
    local n = (" " .. text:lower() .. " "):match("%s(%w+)%s+nights?%s")
    n = n and (tonumber(n) or C.FEW[n]) or nil
    return n and n > 0 and n < 60 and math.floor(n) == n and n or nil
end

-- The people a line names after "with" and nowhere else, "museum with Oma": they come along,
-- and whose it is was not said.
function C.companions(text, people)
    local w, out, with = words_of(text), {}, false
    for i, word in ipairs(w) do
        local p = person_named(people, word.key)
        with = word.key == "with" or with and (p ~= nil or (word.key == "and" or word.key == "&") and w[i + 1] ~= nil) or false
        if p and (not with or word.key:find("['\226]")) then return {} end
        if p then out[#out + 1] = p end
    end
    return out
end

-- Whether a line speaks of Mum or Grandpa, who may well live elsewhere.
function C.says_family(text)
    for _, word in ipairs(words_of(text)) do if FAMILY[(word.key:gsub("'s$", ""))] then return true end end
    return false
end

-- Whether a line has its day from the name of a weekday alone, "dentist Friday", and not from
-- "Friday 1 January" or "next Friday".
function C.bare_weekday(text, date, today)
    local w = words_of(R.mend(text))
    for i = 1, #w do
        local iso, n = date_at(w, i, today)
        if iso == date then return n == 1 and WEEKDAYS[w[i].key] ~= nil and (i == 1 or w[i - 1].key ~= "this") end
    end
    return false
end

-- "Mum" in a line, when nobody here is called that: as it was typed, or nil. "Emma's mum" is
-- somebody else.
function C.unknown(w, people)
    for i, word in ipairs(w) do
        local key = word.key:gsub("'s$", ""):gsub("\226\128\153s$", "")
        local before = w[i - 1] and w[i - 1].key or ""
        if FAMILY[key] and not (people.not_ours and people.not_ours[key]) and not person_named(people, key) and not before:find("s$") and before ~= "her" and before ~= "their" and before ~= "the" then
            for _, p in ipairs(people) do if p.called and p.called[key] then return nil end end
            return (word.raw:gsub("^[%p]+", ""):sub(1, #key))
        end
    end
    return nil
end

C.FAMILY = FAMILY
-- "Mia's mum", "theos dad", "her gran": somebody else's, whom the hub does not know by that word.
-- The people as they are, or a copy that says so in `not_ours`. The grandma of a child of this
-- home is the one of the hub.
C.WHOSE = set_of("her his their the your")
C.DOES_IT = set_of("visits calls takes drives brings picks meets sees helps rings asks tells is was xmas christmas thanks yes")
function C.not_ours(text, people)
    local w, out = words_of(text), nil
    for i = 2, #w do
        local before, key = w[i - 1].key, w[i].key:gsub("'s$", ""):gsub("\226\128\153s$", "")
        local owner = FAMILY[key] and (before:match("^(.+)'s$") or before:match("^(.+)\226\128\153s$") or before:match("^(%a%a+)s$"))
        local named = owner and (person_named(people, owner) or person_named(people, before))
        if FAMILY[key] and (C.WHOSE[before] or owner and not C.DOES_IT[before] and (named or before:find("'s$") or before:find("\153s$") or i == 2)) and not (named and FAMILY[key] == "grandparent") then
            if not out then
                out = { not_ours = {} }
                for k, p in ipairs(people or {}) do out[k] = p end
            end
            out.not_ours[key] = true
        end
    end
    return out or people
end

-- "Playdate with Emil 15:00 with Mira": what stands behind the time says who comes along and is
-- no part of the name.
function C.without_company(text, title, people, today)
    local w, from = words_of(text), nil
    for i = 2, #w - 1 do if w[i].key == "with" then from = i end end
    if not from then return title end
    local tail = {}
    for i = from, #w do
        if i > from and w[i].key ~= "and" and w[i].key ~= "&" and not person_named(people, w[i].key) then return title end
        tail[#tail + 1] = w[i].raw
    end
    local behind = time_at(w, from - 1, true) ~= nil or w[from - 1].key:find("^%d%d?:?%d*%-%d")
    for i = math.max(1, from - 3), from - 1 do
        local iso, n = date_at(w, i, today)
        behind = behind or iso ~= nil and i + n == from or false
    end
    tail = " " .. table.concat(tail, " ")
    return behind and #title > #tail and title:sub(-#tail) == tail and title:sub(1, #title - #tail) or title
end

-- Two of them with a sign between: "theo + lena swimming", "theo/lena".
function C.together(text, people)
    return (text:gsub("([%a\128-\255]+)%s*[%+/]%s*([%a\128-\255]+)", function(a, b)
        return person_named(people, a:lower()) and person_named(people, b:lower()) and a .. " and " .. b or nil
    end))
end

-- "jonas nights next week", "helga here this weekend", "theo sick this week": how it is all
-- that time, and not on its first day. School is closed on Saturday in any case. "Dentist next
-- week" and "call the bank next week" are one thing. Returns the first and the last day, the
-- place and number of the words.
C.SHIFTS = set_of("oncall nights lates earlies shift shifts nightshift nightshifts")
C.LASTS = set_of("away camp off holiday holidays vacation leave here stays staying stay visiting quarantine urlaub ferien krank")
C.ONE_THING = set_of("dentist doctor doctors dr drs optician vet haircut hairdresser clinic checkup check-up appointment meeting party concert match tournament interview exam test lunch brunch dinner "
    .. "form forms list packing money fee fees deposit letter booking bookings photos tickets ticket shopping present plan plans planning swap cover sitter babysitter uniform bag")
C.OF_SCHOOL = set_of("school kindergarten nursery kita schule class daycare work office")
C.BESIDE_SHIFT = set_of("late early night nights off lates earlies shift shifts on duty home call oncall and dienst")
-- "jonas late", "early shift", "late home jonas": nothing but a shift and whose it is.
function C.only_shift(w, people)
    local shift, who = false, false
    for i, word in ipairs(w) do
        local p = not word.key:find("['\226]") and person_named(people, word.key)
        if p then who = true elseif not C.BESIDE_SHIFT[word.key] then return false end
        shift = shift or not p and (word.key ~= "home" and word.key ~= "and" and word.key ~= "on" and word.key ~= "call" or word.key == "call" and i > 1 and w[i - 1].key == "on") or false
    end
    return shift and (who or #w > 1 or C.SHIFTS[w[1].key]) or false
end
function C.lasts(w, people)
    if starts_job(w, 1) or LIKE_A_JOB[w[1].key] and w[1].key ~= "work" then return false end
    local person, lasts, school = person_named(people, w[1].key) ~= nil, C.only_shift(w, people), false
    for i, word in ipairs(w) do
        local key, nxt = word.key, w[i + 1] and w[i + 1].key
        if C.ONE_THING[key] or LIKE_A_JOB[key] == "anywhere" or i == 2 and person and starts_job(w, 2) or key == "for" then return false end
        lasts = lasts or C.SHIFTS[key] or C.LASTS[key] or C.SICK[key] or person and i == 2 and (key == "at" or key == "in") and nxt ~= nil or key == "closed" or key == "no" and C.NO_CLASS[nxt or ""] or false
        school = school or C.OF_SCHOOL[key] or false
    end
    return lasts, school
end
function C.whole(w, people, today)
    for i = 1, #w do
        local at, n = i, 1
        while w[at] and (w[at].key == "all" or w[at].key == "the" or w[at].key == "whole" or w[at].key == "of" or w[at].key == "during" or w[at].key == "over") do at = at + 1 end
        local lead, said = w[at] and w[at].key or "", w[at + 1] and w[at + 1].key or ""
        local kind = (lead == "this" or lead == "next") and (said == "week" or said == "weekend") and said
        -- "jonas on call weekend"
        if i == #w and i > 1 and lead == "weekend" and w[i - 1].key ~= "every" then return C.whole((function()
            local again = {}
            for k = 1, i - 1 do again[k] = w[k] end
            again[i], again[i + 1] = { raw = "this", key = "this" }, w[i]
            return again
        end)(), people, today) end
        if kind then n = at + 2 - i elseif at > i and (lead == "week" or lead == "weekend") then kind, n, lead = lead, at + 1 - i, "this" end
        if kind and not (w[i + n] and WEEKDAYS[w[i + n].key]) and not (i > 1 and (LEAD_WORDS[w[i - 1].key] and w[i - 1].key ~= "on" or w[i - 1].key == "of" or WEEKDAYS[w[i - 1].key])) then
            local rest = {}
            for k, word in ipairs(w) do if k < i or k >= i + n then rest[#rest + 1] = word end end
            local lasts, school = false, false
            if #rest > 0 then lasts, school = C.lasts(rest, people) end
            if not lasts then return nil end
            local monday = D.add(D.week_start(today), lead == "next" and 7 or 0)
            local first, last = kind == "week" and monday or D.add(monday, 5), D.add(monday, kind == "week" and school and 4 or 6)
            if first < today then first = today end
            if last < first then return nil end
            return first, last, i, n
        end
    end
    return nil
end

-- The bare hour behind a day, also with a name after it: "haircut sat 11 jonas".
function C.hour(w, i, people)
    local start, n, stop = hour_at(w, i)
    if start or not w[i] then return start, n, stop end
    local head = {}
    for k = i, math.min(#w, i + 3) do
        if #head > 0 and not w[k].key:find("['\226]") and person_named(people, w[k].key) then return hour_at(head, 1) end
        head[#head + 1] = w[k]
    end
    return nil
end

-- "Jonas can you get milk", "jonas pls call the plumber", "mira says call the bank": asked of
-- somebody, and nothing that was said to be kept. Returns the line as a job of his, or of nobody
-- where it was only passed on, or nil. What the children say stays theirs.
C.GROWN = set_of("pay sign renew register book order buy enrol transfer")
C.TAKES = set_of("take bring fetch get drive pick do make")
C.PLEASE = set_of("pls plz please")
C.NO_REQUEST = set_of("imagine believe see hear guess feel remember")
function C.request(text, people, today)
    if text:find('["\n:]') or text:find("\226\128[\156\158]") then return nil end
    local w, changed = words_of(text), false
    while #w > 2 and C.PLEASE[w[#w].key] do
        table.remove(w)
        changed = true
    end
    -- "descale kettle pls jonas"
    if #w > 3 and (w[#w - 1].key == "pls" or w[#w - 1].key == "plz") and person_named(people, w[#w].key) then
        table.remove(w, #w - 1)
        changed = true
    end
    while #w > 1 and (w[1].key == "pls" or w[1].key == "plz") do
        table.remove(w, 1)
        changed = true
    end
    local p = w[1] and not w[1].key:find("['\226]") and person_named(people, w[1].key) or nil
    local at = p and 2 or 1
    local function key(i) return w[i] and w[i].key or "" end
    local modal = key(at) == "can" or key(at) == "could" or key(at) == "will" or key(at) == "would"
    local asks = modal and (key(at + 1) == "you" or key(at + 1) == "u" or not p and (key(at + 1) == "someone" or key(at + 1) == "somebody"))
    local from = asks and at + 2 or at
    while p and C.PLEASE[key(from)] or asks and C.PLEASE[key(from)] do
        from = from + 1
        asks = true
    end
    -- "can jonas take the bins out"
    local whose = not p and modal and w[2] and not w[2].key:find("['\226]") and person_named(people, w[2].key)
    if whose and w[4] and (starts_job(w, 3) or C.TAKES[w[3].key]) then
        local job = {}
        for i = 3, #w do job[#job + 1] = w[i].raw end
        return w[2].raw .. ": " .. table.concat(job, " "):gsub("%?+$", "")
    end
    local forget = p and (key(at) == "don't" or key(at) == "dont" or key(at) == "don\226\128\153t") and key(at + 1) == "forget"
    if forget then from, asks = key(at + 2) == "to" and at + 3 or at + 2, true end
    local passed = false
    if p and not asks and (key(2) == "says" or key(2) == "said") then
        from = key(3) == "to" and 4 or 3
        local child = p.birthday and D.age_on(p.birthday, today, false) < 14
        local rest = {}
        for i = from, #w do rest[#rest + 1] = w[i].raw end
        local bought = select(3, classify(table.concat(rest, " ")))
        passed = not child and #w > from and (bought or starts_job(w, from) and (C.ERRANDS[key(from)] or key(from) == "pick" or (" the a an some our his her "):find(" " .. key(from + 1) .. " ", 1, true) ~= nil)) or false
    end
    local buys = p and not asks and (key(2) == "get" or key(2) == "buy") and #w > 2
    if not (asks or passed or buys or changed) or not w[from] or C.NO_REQUEST[key(from)] then return nil end
    local job = {}
    for i = from, #w do job[#job + 1] = w[i].raw end
    local said = asks and table.concat(job, " "):gsub("%?+$", "") or table.concat(job, " ")
    if not p then return said end
    if passed then return said end
    if key(from) == "get" or key(from) == "buy" then
        local dated, all = false, words_of(said)
        for i = 1, #all do dated = dated or date_at(all, i, today) ~= nil or month_at(all, i, today) ~= nil end
        if not dated and classify(said) == "shopping" and not C.present(all) then return said end
        if buys and not changed then return nil end
    end
    if asks then return w[1].raw:gsub("%p+$", "") .. ": " .. said end
    return w[1].raw .. " " .. said
end

-- A laugh in front or behind: "haha theo called the vacuum a floor elephant".
function C.laughs(w, people, today)
    if #w < 4 or not (w[1].key:find("^haha") or w[#w].key:find("^haha") or (" hehe lol lmao omg aww awww "):find(" " .. w[1].key .. " ", 1, true) or w[#w].key == "lol") then return false end
    for i = 1, #w do
        local iso, _, certain = date_at(w, i, today)
        if iso and iso ~= today and certain or time_at(w, i) or LIKE_A_JOB[w[i].key] == "anywhere" then return false end
    end
    return mentioned(w, people) ~= nil or not starts_job(w, 2)
end

C.FORGET = { "^don't%s+forget%s+", "^dont%s+forget%s+", "^don\226\128\153t%s+forget%s+", "^do%s+not%s+forget%s+" }

-- The "sat" or "sun" of a line that may be the day: the text with that day written out.
function C.surely(text)
    local w = words_of(text)
    for i, word in ipairs(w) do
        if R.short_day(w, i) == "perhaps" then
            word.raw = word.key == "sat" and "Saturday" or "Sunday"
            local said = {}
            for k, one in ipairs(w) do said[k] = one.raw end
            return table.concat(said, " ")
        end
    end
    return text
end
-- The day itself, while nobody has said so.
function C.maybe_day(text, today)
    local w = words_of(text)
    for i = 1, #w do if R.short_day(w, i) == "perhaps" then return (date_at(w, i, today)) end end
    return nil
end

-- Whether a name ends in a dish: "vegetable lasagne".
function C.is_dish(name) return DISHES[name:match("(%S+)$") or ""] == true or C.MEALS[name] == true end

-- "Theos teacher" is Theo's: the apostrophe that a phone needs two taps for.
function C.owners(text, people)
    local w, changed = words_of(text), false
    for i = 1, #w - 1 do
        local name = w[i].raw:match("^(%a%a%a+)s$")
        if name and not person_named(people, w[i].key) and person_named(people, name:lower()) and not (i > 1 and C.TOWARDS[w[i - 1].key] or w[i + 1].raw:find("^%d") or WEEKDAYS[w[i + 1].key]) then
            w[i].raw, changed = name .. "'s", true
        end
    end
    if not changed then return text end
    local said = {}
    for i, word in ipairs(w) do said[i] = word.raw end
    return table.concat(said, " ")
end

-- "mon risotto tue pasta wed soup", "tacos fri pizza sat": the same with commas, or nil. Only
-- what is all dinners is taken apart.
function C.menu(text, opts)
    if text:find("[,;:%d\n]") or #text > 200 then return nil end
    local w, days = words_of(text), {}
    for i, word in ipairs(w) do if WEEKDAYS[word.key] then days[#days + 1] = i end end
    if #days < 2 or days[1] ~= 1 and days[#days] ~= #w then return nil end
    local said, first = {}, days[1] == 1
    for i, word in ipairs(w) do said[i] = word.raw end
    for k, at in ipairs(days) do
        if (days[k + 1] or (first and #w + 1 or at + 2)) - at < 2 then return nil end
        if first and k > 1 then said[at - 1] = said[at - 1] .. "," elseif not first and k < #days then said[at] = said[at] .. "," end
    end
    local line = table.concat(said, " ")
    for _, item in ipairs(C.items(line)) do
        if C.parse(item, { today = opts.today, people = opts.people, me = opts.me, single = true }).kind ~= "dinner" then return nil end
    end
    return line
end

-- "Toothpaste for Lena", "milk for the pancakes", "cheese for lasagne wed": from the shop,
-- whomever or whatever it is for. Not with a day, unless it is a dish of that day, and not
-- what is given with pleasure.
C.TREATS = set_of("chocolate chocolates wine beer candles sweets treats")
function C.goods_for(text, people, today)
    local thing, use = text:lower():match("^(.-)%s+for%s+(.+)$")
    if not thing or text:find("[,:;%?]") or not C.staple(thing) then return false end
    local w, eaten = words_of(use), false
    if VERBS[words_of(thing)[1].key] then return false end
    for _, word in ipairs(w) do eaten = eaten or DISHES[word.key] or false end
    if person_named(people, w[1].key) and C.TREATS[words_of(thing)[#words_of(thing)].key] then return false end
    for i = 1, #w do
        if time_at(w, i) or repeat_at(w, i, today) or w[i].key == "every" or i > 1 and w[i - 1].key == "and" and VERBS[w[i].key] then return false end
        local iso, _, certain = date_at(w, i, today)
        if iso and certain and not eaten then return false end
    end
    return true
end

-- A fact, which has no day and is nothing to do: "Theo allergic to cashews too", "paediatrician
-- number 030 12345", "Theo's teacher is called Frau Lindner", "Theo jacket size 122". `place` is
-- the field on the person's page it would fit into: { person_id, field, value }.
C.READ_BY_ALL = "Everybody who can open the hub can read a note."
C.SECRETS = set_of("password passwords passcode pin iban login")
function C.secret(text)
    local lower = text:lower()
    for _, word in ipairs(words_of(text)) do if C.SECRETS[word.key] then return true end end
    return (" " .. lower):find("[%s%-]code%s+is%s") ~= nil or (" " .. lower):find("[%s%-]code:?%s.*%d%d%d") ~= nil
end
-- "cashews too" is cashews.
function C.allergen(said)
    said = said:gsub("[%.!]+$", ""):gsub("%s+too$", ""):gsub("%s+as%s+well$", ""):gsub("%s+also$", "")
    return said
end
function C.dialled(text, lower)
    if text:find("%d%d?[%./]%d%d?[%./]") or text:find("%d:%d%d") then return nil end
    for _, pattern in ipairs({ "phone:?%s+(%d[%d%s/%-]*%d)", "number:?%s+(%d[%d%s/%-]*%d)", "number:?%s+is%s+(%d[%d%s/%-]*%d)", "tel%.?:?%s+(%d[%d%s/%-]*%d)", "%s([%+0]%d[%d%s/%-]*%d)" }) do
        local number = lower:match(pattern)
        local digits = number and number:gsub("%D", "") or ""
        if #digits >= 5 then return number end
    end
    return nil
end
C.OFFICES = set_of("teacher school kita nursery kindergarten doctor dentist landlord garage coach plumber boss")
C.ARRANGED = set_of("late needs need cant can't bring closed sick coming home cancelled")
C.MEASURED = set_of("collar waist chest hips neck inseam head foot trousers jeans jacket coat shirt tights dress")
C.NUMBERED = set_of("locker reg registration serial policy plate wifi wlan")
C.TITLES = set_of("frau herr mr mrs ms miss dr")
function C.dated(w)
    for i = 1, #w do if (" today tomorrow tonight week weekend yesterday "):find(" " .. w[i].key .. " ", 1, true) or w[i].key:find("^%d%d%d%d%-%d%d%-%d%d$") or w[i].key:find("^%d%d?[%./:]%d") or w[i].key:find("^%d+[ap]m$") or WEEKDAYS[w[i].key] or MONTHS[w[i].key] then return true end end
    return false
end
C.SHOES = set_of("shoe shoes boot boots trainers sandals slippers wellies skates")
function C.fact(text, people)
    local w, lower = words_of(text), text:lower()
    local where = lower:find("^spare%s+keys?%s+at%s+%a") or lower:find("^spare%s+keys?%s+is%s+%a") or lower:find("^spare%s+keys?%s+with%s+%a") or lower:find("^spare%s+keys?%s+under%s+%a")
    if where and not C.dated(w) then return { kind = "note", title = text, guess = true } end
    if #w < 2 or starts_job(w, 1) or LIKE_A_JOB[w[1].key] or w[1].raw:find("^%a+:$") or text:find("%?%s*$") then return nil end
    for i, word in ipairs(w) do
        if LIKE_A_JOB[word.key] == "anywhere" or word.key == "please" or C.SPEAKS:find(" " .. word.key .. " ", 1, true) or i > 1 and VERBS[word.key] and (w[i - 1].raw:find("[,;%.]$") or w[i - 1].key == "and" or i == 2 and word.key ~= "book" and not (word.key == "phone" and w[3] and w[3].key:find("^[%+%d]")) and person_named(people, w[1].key)) then return nil end
    end
    -- A table and no locals: the host's VM loses what is assigned to them between the matches.
    local p, fact = mentioned(w, people), {}
    local to = lower:match("allergic%s+to%s+(.+)$") or p and lower:match("^%S+%s+allergic%s+(%S+)%p*$")
    -- "Lena's friend Emma is allergic to nuts" is about Emma.
    if to and p and (lower:find("%sfriend%s") or lower:find("%sfriends%s") or lower:find("%scousin%s") or lower:find("%sclassmate%s")) then to = false end
    if to then fact.place = { field = "allergies", value = C.allergen(to) } end
    -- A number that is dialled. "Helga 0176 5551234", and not "Theo's doctor 0176 5551234".
    local number = C.dialled(text, lower)
    if number then
        fact.number = true
        local own = p and #w - #words_of(number) <= 2 and not w[1].key:find("['\226]")
        if own then fact.place = { field = "phone", value = number } end
    end
    -- "Jonas's ward 4B ext 221", "Theo blood type A+", "Theo 118cm"
    if lower:find("%sext%.?:?%s*%d+") or lower:find("%sextension%s+%d+") or p and lower:find("%sward%s+%d+%a?%p*$") then fact.number = true end
    local nut = p and lower:match("(%a+)%s+allergy%p*$")
    if nut and person_named(people, w[1].key) == p and #w < 6 and nut ~= "an" and nut ~= "the" and not person_named(people, nut) then fact.place = { field = "allergies", value = nut } end
    -- "lena height 153", "helga birthday 5 may 1950", "bergers address rosenweg 4"
    if p and lower:find("%s[hw]eigh?t:?%s+%d+[%.,]?%d*%p*$") or p and (lower:find("%sbirthday%s") or lower:find("%sbday%s") or lower:find("%sborn%s")) and lower:find("%s19%d%d%p*$")
        or p and lower:find("%sroom%s+%d+%p*$") and #w > 3 and not C.dated(w) or lower:find("^%S+%s+address:?%s+%a.*%d+%a?%p*$") and not C.dated(w) then fact.number = true end
    local blood = p and (lower:match("%sblood%s+type:?%s+(%S+)$") or lower:match("%sblood%s+group:?%s+(%S+)$"))
    blood = blood and blood:gsub("%s*positive$", "+"):gsub("%s*negative$", "-"):gsub("^o", "0"):upper() or nil
    if blood and blood:find("^[AB0]B?[%+%-]$") then fact.place = { field = "blood", value = blood } end
    if p and person_named(people, w[1].key) == p and #w < 6 and lower:find("%s%d+[%.,]?%d*%s?[ck][mg]%s*%a*%p*$") then fact.number = true end
    lower = lower:gsub("%s+now%p*$", ""):gsub("%s+now(%s+%d+)", "%1")
    local size = lower:match("%ssize:?%s+(%d+%a?%d*)%p*$") or lower:match("%ssize:?%s+is%s+(%d+%a?%d*)%p*$") or lower:match("%ssize:?%s+(x?x?[sml])%p*$")
    if not size then size = lower:match("%sshoes?:?%s+(%d%d)%p*$") end
    if size and p and person_named(people, w[1].key) == p then
        fact.place = { field = "clothing", value = size:upper() }
        for _, word in ipairs(w) do if C.SHOES[word.key] then fact.place.field = "shoe" end end
    end
    -- "lena locker 118", "car reg B-AB 1234", "insurance no 5566778", "helga cant eat dairy"
    for i = 1, #w - 1 do
        local key, rest = w[i].key, #w - i
        if C.NUMBERED[key] and rest < 3 and w[#w].key:find("%d") and not C.dated(w) or (key == "no" or key == "nr") and i > 1 and rest == 1 and w[#w].key:find("^%w*%d%d%w*$") and #w[#w].key > 3
            or p and i == 2 and #w == 4 and (key == "can't" or key == "cant" or key == "cannot") and w[3].key == "eat" and w[4].key ~= "it" then fact.number = true end
    end
    -- "lena bus pass 77120", "car insurance ab-123456": a number nobody can add up. "jonas shirt collar 41"
    if not C.dated(w) and (w[#w].key:find("%d%d%d%d") and not w[#w].key:find("^20%d%d$") and not w[#w].key:find("[%.,]%d%d?$") or p and C.MEASURED[w[#w - 1].key] and w[#w].key:find("^%d%d%d?$")) then fact.number = true end
    -- "jonas ring size 62", "theo not allowed peanuts", "bergers house number 14", "parking spot 23"
    if #w < 6 and not C.dated(w) and (p and lower:find("%sring%s+size%s+%d+%p*$") or lower:find("^%S+%s+not%s+allowed%s+%a") and p and not lower:find("%sallowed%s+to%s") or lower:find("%shouse%s+number%s+%d+%a?$") or lower:find("^parking%s+%a+%s+%d+$")
        or p and lower:find("%s%d+%s+puffs?$")) then fact.number = true end
    -- "theo cant have honey melon"
    if p and #w < 6 and (lower:find("^%S+%s+can[no']*t%s+have%s+%a") or lower:find("^%S+%s+can[no']*t%s+swallow%s+%a")) and not lower:find("%svisitor") then fact.number = true end
    -- "Theo's teacher Frau Lindner", "lena teacher mr klein"
    local called = p and #w < 6 and w[#w - 1] and C.TITLES[(w[#w - 1].key:gsub("%.$", ""))] and #w > 3 and not C.dated(w)
    local named = called or lower:find("%sis%s+called%s+%S") or lower:find("%sare%s+called%s+%S") or lower:find("'s%s+name%s+is%s")
    local secret = C.secret(text) or w[#w - 1].key == "wifi" or w[#w - 1].key == "wlan"
    -- "Party at Ben's Saturday 2-5pm, Ben's mum 0170 1234567" is that day, with a number to call.
    local timed = false
    for i = 2, C.dated(w) and not fact.place and #w or 0 do timed = timed or time_at(w, i) ~= nil or w[i].key:find("^%d%d?[:%.]?%d*%-%d%d?[:%.]?%d*[ap]m$") ~= nil end
    if timed then return nil end
    if to == false then return { kind = "note", title = text, person_id = p.id, person_name = p.name, guess = true } end
    if not (fact.place or fact.number or named or secret and (lower:find("%sis%s") or text:find("[:%d]"))) then return nil end
    if fact.place then fact.place.person_id = p and p.id end
    return { kind = "note", title = text, person_id = p and p.id, person_name = p and p.name, guess = true, place = p and fact.place or nil, hint = secret and C.READ_BY_ALL or nil }
end

-- "Pizza for dinner every Friday until March": when it comes back, as C.parse reads that, with
-- `words`, the rest of the line, and `once`, the same line for the first of these days, "pizza for
-- dinner 2026-12-25". "Every week" names no day (`any_day`), so there is none in it. Nil where
-- nothing comes back by the week.
C.NO_RHYTHM = set_of("family families child kid parent person room window class bit thing toy book drawer shelf")
C.PART_OF_DAY = set_of("evening evenings night nights")
function C.by_weeks(text, today)
    local w = words_of(text)
    for i = 1, #w do
        local key = w[i].key
        local begins = key == "every" or key == "each" or key == "weekly" or key == "biweekly" or key == "fortnightly" or R.plural_day(key)
        for j = begins and #w or 0, i, -1 do
            local said = { "x" }
            for k = i, j do said[#said + 1] = w[k].raw end
            local function from(day) return C.parse(table.concat(said, " "), { today = day, kind = "todo", single = true }) end
            local read = from(today)
            if read.title == "x" and read.repeats and not read.time and (D.REPEAT_DAYS[read.repeats] or 1) % 7 == 0 then
                if w[j + 1] and C.PART_OF_DAY[w[j + 1].key] then j = j + 1 end
                if i > 1 and w[i - 1].key == "on" then i = i - 1 end
                local words, once = {}, {}
                read.any_day = true
                for n = 0, 6 do read.any_day = read.any_day and from(D.add(today, n)).date == D.add(today, n) or nil end
                for k, word in ipairs(w) do
                    if k < i or k > j then words[#words + 1], once[#once + 1] = word, word.raw end
                    if k == i and not read.any_day then once[#once + 1] = read.date end
                end
                read.words, read.once = join(words), table.concat(once, " ")
                return read.words ~= "" and read or nil
            end
        end
    end
    return nil
end

-- Of several weekdays the one that comes first is said first, once they begin on another day.
function C.first_first(out)
    if not out.date or not out.also then return end
    local days = { out.date, unpack(out.also) }
    table.sort(days)
    out.date = table.remove(days, 1)
    out.also = days
end

function C.parse(text, opts)
    local today = opts.today
    text = R.mend(squeeze(tostring(text or "")))
    -- "Elternabend am 14.1. um 19:00"
    text = text:gsub("(%a) am (%d%d?%.)", "%1 on %2"):gsub("([%a%.]) um (%d)", "%1 at %2")
    -- "Pay rent on the last day of the month", "book club 20:00 Mira until 22:00"
    text = text:gsub("%s[oO]n the last day of (%a+ ?month)", " at the end of %1"):gsub("(%d%d?:%d%d) (%a+) until (%d%d?:%d%d)", "%1-%3 %2")
    local people = C.not_ours(text, opts.people or {})
    if opts.kind ~= "memory" then
        text = C.together(text, people)
        -- "Is that Sat 26 Dec?" was answered.
        if opts.sure then text = C.surely(text) end
        -- "olive oil n pasta", "milk + call vet"
        text = text:gsub("(%a%a) [nN] (%a%a)", "%1 and %2"):gsub(" %+ (%a+ %a)", function(rest) return VERBS[rest:match("^%a+"):lower()] and " and " .. rest or nil end)
        -- "Remember milk" is milk to buy.
        local thing = not opts.kind and text:match("^[rR]emember:?%s+(.+)$")
        if thing and C.staple(thing:lower()) then text = thing:gsub("^the%s+", "") end
        -- "remind me call mum"
        local _, me = text:lower():find("^remind%s+me%s+")
        if me and starts_job(words_of(text:sub(me + 1)), 1) then text = text:sub(1, me) .. "to " .. text:sub(me + 1) end
        -- "soup tmr dinner" is "dinner soup tmr".
        local eaten = text:lower():match("^%a+") and text:match("^(.+)%s+[dD]inner%s*$")
        if eaten and not opts.kind and DISHES[eaten:lower():match("^%a+")] and #words_of(eaten) < 5 and not eaten:lower():find("%sfor$") then text = "dinner " .. eaten end
        -- "got the 24th off", "me nights 28th to 30th"
        text = text:gsub("^[gG]ot%s+(.+)%s+off$", "I'm off on %1")
        text = text:gsub("(%d%d?)[snrt][tdh]%s+to%s+(%d%d?)[snrt][tdh]$", function(first, last)
            local y, m, d = D.parse(today)
            if tonumber(first) >= tonumber(last) or tonumber(last) > 30 then return nil end
            if tonumber(first) < d then m = m % 12 + 1 end
            return y and first .. "-" .. last .. " " .. ({ "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" })[m]
        end)
        -- "im on call sun"
        text = text:gsub("^[iI]m%s+", "I'm ")
        for _, words in ipairs(C.FORGET) do
            local _, stop = text:lower():find(words)
            if stop and stop < #text then text = squeeze((text:sub(stop + 1):gsub("^[tT]o%s+", ""))) end
        end
    end
    if not (opts.kind == "memory" or opts.kind == "note" or opts.kind == "gift_idea" or opts.photos) then text = C.request(text, people, today) or text end
    if not (opts.kind or opts.photos or opts.day) then text = C.idea(text, people) or text end
    local out = { title = text }
    if not (opts.kind or opts.photos or opts.day) and C.laughs(words_of(text), people, today) then
        local memory = C.parse(text, { today = today, people = people, me = opts.me, kind = "memory" })
        memory.guess = true
        return memory
    end
    local kind, rest, explicit = classify(text)
    if not (kind or opts.kind or opts.photos or opts.day) then
        local fact = C.fact(C.owners(text, people), people)
        if fact then return fact end
    end
    if opts.kind == "note" then
        local p = mentioned(words_of(text), people)
        return { kind = "note", title = text, person_id = p and p.id, person_name = p and p.name, hint = C.secret(text) and C.READ_BY_ALL or nil }
    end
    if not kind and not opts.photos and C.goods_for(text, people, today) then kind = "shopping" end
    -- "shampoo lena"
    local thing, whom = text:lower():match("^(.+)%s+(%S+)$")
    if not kind and not opts.kind and not opts.photos and not opts.day and thing and person_named(people, whom) and not whom:find("['\226]") and C.staple(thing) and not VERBS[thing:match("^%S+")] then kind = "shopping" end
    -- The reader's own choice wins, and then "buy milk" is a title, not a prefix.
    if opts.kind and opts.kind ~= kind then kind, rest, explicit = opts.kind, text, true end
    -- "Raspberries!" under a photo says what is on it. To buy them she says so.
    if kind == "shopping" and not opts.kind and opts.photos and not explicit then kind = nil end
    -- "Buy me a dragon, Theo said", with a photo of him.
    if kind == "shopping" and not opts.kind and opts.photos and C.said_behind(words_of(text), people) then kind, rest, explicit = nil, text, false end
    if kind == "shopping" and not opts.kind and errand(text, today) then kind, rest, explicit = "todo", text:gsub("^[wW]e%s+([nN]eed%s)", "%1"), false end
    -- "Lunch money 20.00 Monday" is no lunch.
    if not kind and not opts.photos and text:lower():find("^%a+%s+money%s") then kind = "todo" end
    local opener = text:lower():match("^%a+")
    -- "Buy a birthday present for Jonas" is somebody's job, and Jonas reads the shopping list.
    if kind == "shopping" and not opts.kind and (opener == "buy" or opener == "get" or opener == "need" or opener == "we") and C.present(words_of(rest)) then kind, rest, explicit = nil, text, false end
    -- "Gift ideas for Lena" names none either.
    if kind == "gift_idea" and not opts.kind and not words_of(rest)[2] and person_named(people, (rest:lower():gsub("%p+$", ""))) then kind, rest, explicit = nil, text, false end
    -- "Present for Theo by Friday" names no present: somebody has to get one.
    if kind == "gift_idea" and not opts.kind and text:lower():find("^%a+ for ") then
        local w = words_of(rest)
        if not w[2] or LEAD_WORDS[w[2].key] or date_at(w, 2, today) then kind, rest, explicit = nil, text, false end
    end
    local things, left = nil, nil
    if not opts.photos and (not opts.kind or opts.kind == "shopping") then things, left = C.mixed(text, opts) end
    if things then return { kind = "shopping", items = things, job = left, title = table.concat(things, ", ") } end
    if not (opts.kind or opts.photos or opts.day or opts.single) and kind ~= "shopping" and kind ~= "gift_idea" and kind ~= "memory" then
        local lines, both = C.parts(C.menu(text, opts) or text, opts)
        if opts.both and both then lines, both = both, nil end
        if lines then
            local read = C.parse(table.remove(lines, 1), { today = today, people = people, me = opts.me, single = true })
            read.more = lines
            return read
        end
        out.both = both
    end
    -- "headphones for Jonas", "Christmas present Jonas: headphones", "buy Lena a chalk bag"
    local receiver, gift, sure
    if (not kind or kind == "gift_idea" or kind == "shopping" and not opts.kind) and not (opts.day and not kind) then
        receiver, gift, sure = C.gift(words_of(text), people)
        if not receiver and kind == "gift_idea" then receiver, gift, sure = C.gift(words_of(rest), people) end
        for i = 1, gift and sure ~= "named" and #gift or 0 do if date_at(gift, i, today) or time_at(gift, i) then receiver = nil end end
        local buys = (opener == "buy" or opener == "get" or opener == "order") and sure ~= "named"
        if receiver and (kind == "gift_idea" or not buys and sure ~= "perhaps") then
            return { kind = "gift_idea", title = join(gift), person_id = receiver.id, person_name = receiver.name, wished = not explicit or nil }
        end
        -- "Buy new shoes for Theo" is shopping, "buy headphones for Jonas" and "buy Lena new shoes" are not.
        -- "Present for Emma's party Saturday" is something to get, and no idea what.
        if not receiver and kind == "gift_idea" and not opts.kind and explicit and (opener == "present" or opener == "gift") and text:lower():find("^%a+%s+for%s") and not text:find(":") then
            local of, dated = words_of(rest), false
            for i = 1, #of do dated = dated or date_at(of, i, today) ~= nil end
            if dated or #of == 1 or of[1].key:find("['\226]") or C.NOT_MINE[of[2].key] then kind, rest, explicit = nil, text, false end
        end
        if receiver and buys and kind == "shopping" and (sure == true or person_named(people, words_of(text)[2].key)) then kind, rest, explicit = nil, text, false end
    end
    local guess = nil
    local wisher, wish = nil, nil
    if (kind == "gift_idea" or not kind and not opts.photos and not opts.day) and words_of(rest)[2] then wisher, wish = C.wish(words_of(rest), people, today) end
    if wisher then
        out.kind, out.title, out.person_id, out.person_name, out.wished = "gift_idea", join(wish), wisher.id, wisher.name, true
        return out
    end
    -- "Lena got an A in maths", and not "Lena got a letter from school"
    if not kind and rest:find("^%S+ got an? ") and person_named(people, words_of(rest)[1].key) then
        local mark = rest:match("^%S+ got an? ([%a%d%+%-]+)")
        if mark:find("^[A1][%+%-]?$") or mark:find("^a[%+%-]?$") and rest:find("^%S+ got an a%S? [io]n ") or C.EARNED[mark:lower()] then kind, guess = "memory", true end
    end
    if not kind and rest:lower():find("^funny:%s") then kind, rest = "memory", squeeze((rest:gsub("^%a+:%s*", ""))) end
    -- "photo of the broken lamp" that comes with one may be a job.
    if not kind and keeps(words_of(rest), rest, people, today) then kind, guess = "memory", opts.photos and true or nil end
    if not kind and not opts.day and C.long_ago(words_of(rest), today) then kind, guess = "memory", true end
    if not kind and not opts.day and happened(words_of(rest), rest, people, today) then kind, guess = "memory", true end
    if not kind and not opts.day and C.moment(words_of(rest), rest, today) then kind, guess = "memory", true end
    if not kind and opts.photos and not opts.day and not C.is_plan(rest, opts.photo_days, today, people) then kind, guess = "memory", true end
    if not kind and not opts.photos and list_of_things(text, today, people) then kind = "shopping" end
    -- "Milk, eggs, call the plumber"
    local parts = kind == nil and text:find(",", 1, true) and C.items(text) or {}
    local bought = #parts > 1 and C.ERRANDS[parts[#parts]:lower():match("^%a+") or ""] and parts[#parts]:find("%s") ~= nil
    for i = 1, #parts - 1 do bought = bought and C.staple(parts[i]:lower()) or false end
    if bought and not opts.photos and not opts.day then kind = "shopping" end
    -- "remember when Theo ..." is a memory, "remember to call Helga" a to-do.
    if not kind and rest:lower():find("^remember,?:?%s+when%s") then kind = "memory" end
    -- "Remember Lena laughing at the ferry on 5 August" looks back, unless a day to come stands in it.
    local recalled = not kind and rest:lower():match("^remember,?:?%s+(%S+)%s+%a%a%a+ing%s")
    if recalled and C.person_named(people, recalled) then
        local ahead = false
        for _, one in ipairs(words_of(rest)) do ahead = ahead or R.WEEKDAYS[one.key] or C.LATER_DAY[one.key] or false end
        if not ahead then kind = "memory" end
    end
    if kind == "memory" or not kind then
        rest = C.unremember(rest)
        if not kind then rest = rest:gsub("^[rR]emember%s+to%s+", "") end
    end
    local all = words_of(rest)
    local says_day = C.says_day(all, today)

    -- A memory keeps every word: "yesterday" and "14:00" are part of the story.
    local quoted = rest:find('"', 1, true) or rest:find("\226\128\156", 1, true)
    local speaks = false
    for i = 1, math.min(3, #all) do speaks = speaks or SAID[all[i].key] or false end
    -- "Mira told Jonas to buy milk", "Jonas told us how much it costs"
    if speaks and all[2] and all[2].key == "told" and (all[4] and all[4].key == "to" or all[5] and all[5].key == "to" or rest:find("%show%s+m")) then speaks = false end
    -- "jonas says hes late tonight", "teacher says theo needs indoor shoes": word of a grown-up
    -- about what is to come, and no saying.
    if speaks and all[2] and (all[2].key == "says" or all[2].key == "said") and not quoted then
        local p = person_named(people, all[1].key)
        local grown = p and p.birthday and D.age_on(p.birthday, today, false) >= 18 or C.OFFICES[all[1].key]
        for i = 3, grown and math.min(#all, 6) or 0 do if C.ARRANGED[all[i].key] then speaks = false end end
    end
    -- "Doctor said Theo check-up on 14 January 15:30"
    if speaks and not TELLERS[all[1].key] and not person_named(people, all[1].key) then
        for i = 1, #all do if time_at(all, i) then speaks = false end end
    end
    if not kind and not opts.day and C.long_past(all, rest, today) then kind, guess = "memory", true end
    if kind == "memory" or (not kind and speaks and mentioned(all, people)) or (not kind and quoted and speaks)
        or (not kind and not opts.day and not select(2, assignee(all, people, opts.me)) and tells(all, rest, people, today)) then
        local day, said = C.day_told(rest, today)
        out.guess = guess or not kind or nil
        out.sure = out.guess and C.is_sure(all, rest, people, today) or nil
        out.kind, out.title, out.date, out.said = "memory", rest, day or today, day ~= today and said or nil
        local p = mentioned(all, people)
        if p then out.person_id, out.person_name = p.id, p.name end
        -- What a child says to its mum names nobody in the picture.
        out.whois = not speaks and C.unknown(all, people) or nil
        return out
    end
    if kind == "shopping" then
        out.kind, out.items = "shopping", C.items(rest)
        for i, item in ipairs(out.items) do out.items[i] = item:gsub("%s*[!%?]+$", "") end
        for i = opts.kind and 0 or #out.items, 1, -1 do
            local part = words_of(out.items[i])
            -- "Milk for tomorrow" is milk.
            if #part > 2 and part[#part - 1].key == "for" and date_at(part, #part, today) then
                table.remove(part)
                table.remove(part)
                out.items[i] = join(part)
            end
            if #out.items > 1 and #part > 1 and VERBS[part[1].key] and (C.ERRANDS[part[1].key] or THING[part[2].key]) then out.job = table.remove(out.items, i) end
        end
        out.title = table.concat(out.items, ", ")
        return out
    end
    if kind == "gift_idea" then
        local p = mentioned(all, people)
        if p then
            out.person_id, out.person_name = p.id, p.name
            if all[1] and person_named(people, all[1].key) == p and #all > 1 then table.remove(all, 1) end
        else
            out.whois = C.unknown(all, people)
            if out.whois and #all > 1 and FAMILY[all[1].key:gsub(":$", "")] then table.remove(all, 1) end
        end
        out.kind, out.title = "gift_idea", join(all)
        return out
    end

    local again = (kind == "dinner" or not kind) and C.by_weeks(rest, opts.day or today)
    local once = again and C.parse(again.once, { today = today, people = people, me = opts.me, photos = opts.photos, kind = kind, single = true })
    if once and once.kind == "dinner" then
        once.also, once.repeats, once.until_day, once.explicit = again.also, again.repeats, again.until_day, kind and explicit or nil
        return once
    end
    if kind == "dinner" or not kind then
        local dish, date = dinner(all, today, people, kind == "dinner")
        -- A photo of tonight's pizza is no plan.
        if dish and not kind and opts.photos and date == today then dish = nil end
        if dish or kind then
            out.kind, out.title, out.date = "dinner", dish and join(dish) or rest, opts.day or date or today
            out.explicit = kind and explicit or nil
            return out
        end
    end

    local w = all
    local late = C.late(w, rest)
    -- "Dentist Friday 15:30, Example Street 4": where it is, with a number and no verb.
    for i = 2, (not kind or kind == "event") and #w - 1 or 0 do
        if not out.location and w[i - 1].raw:match(",$") and #w - i < 5 and w[#w].key:match("^%d%d?%d?%a?$") and w[i].raw:match("^%u") then
            local plain = not VERBS[w[i].key] and not person_named(people, w[i].key)
            for k = i, #w do plain = plain and not date_at(w, k, today) and not MONTHS[w[k].key] and not WEEKDAYS[w[k].key] and not w[k].key:find(":", 1, true) or false end
            if plain and w[#w - 1].key ~= "at" then
                local place = {}
                for _ = i, #w do place[#place + 1] = table.remove(w, i).raw end
                out.location, out.placed = table.concat(place, " "), rest
            end
        end
    end
    R.plain_rhythm(w)
    R.tidy(w, today)
    local both, turns = false, C.in_turns(w, people, opts.me)
    local who, at, used = assignee(w, people, opts.me)
    if turns then who, out.with, both = turns.first, turns.with, turns.with ~= nil end
    local dated, writes = opts.day ~= nil, false
    for i = 1, #w do dated = dated or date_at(w, i, today) ~= nil or range_at(w, i, today) ~= nil end
    if not turns and not who and not used and opts.me then
        local others
        writes, others = C.writer(w, people, dated)
        if writes then who = opts.me end
        if others then out.with, both = others, true end
    end
    local going = false
    if not turns and not who then
        if C.for_all(w) then out.with, both, going = FH.rules.ALL_OF_US, true, C.TOWARDS[w[1].key] == true end
        -- "Everyone to the lake" needs its first word.
        if going then table.insert(w, 1, R.words_of("everyone")[1]) end
        if not going and dated and C.all_going(w) then out.with, both, going = FH.rules.ALL_OF_US, true, true end
    end
    for _ = 1, used or 0 do table.remove(w, at) end
    if who then out.person_id, out.person_name = who.id, who.name end
    -- An early shift is no guess.
    for _, word in ipairs(w) do w.early = w.early or word.key == "early" or word.key == "morning" end

    local first_round, feast, until_then = nil, nil, false
    -- The repeat first: "every Tuesday" holds a weekday that is not a single date.
    for i = 1, #w do
        -- Under Tuesday's "Add", "violin every Friday" is the first Friday from that day on.
        local freq, n, first, also = repeat_at(w, i, opts.day or today)
        if freq and #w > n then
            out.repeats, out.date, out.also = freq, first, also
            local pos = cut(w, i, n)
            first_round = first
            -- "Piano every other Thu 16"
            local start, used_up, stop = nil, 0, nil
            if first and pos > 1 and w[pos] then start, used_up, stop = C.hour(w, pos, people) end
            if start then
                out.time, out.time_to = start, stop
                for _ = 1, used_up do table.remove(w, pos) end
            end
            if first and w[pos - 1] and w[pos - 1].key == "the" then
                table.remove(w, pos - 1)
                if w[pos - 2] and w[pos - 2].key == "on" then table.remove(w, pos - 2) end
            end
            break
        end
    end
    -- "antibiotics 3 times a day until Friday": once a day on the list, and the words stay.
    for i = 1, not out.repeats and #w - 2 or 0 do
        local many = w[i].key == "once" or w[i].key == "twice"
        local a = many and i + 1 or (w[i + 1].key == "times" or w[i + 1].key == "x") and i + 2 or w[i].key:find("^%dx$") and i + 1 or #w + 1
        if w[a + 1] and (w[a].key == "a" or w[a].key == "per") and w[a + 1].key == "day" then
            out.repeats, out.often = "daily", w[i].raw
            break
        end
    end
    for i = 2, not out.repeats and #w or 0 do if w[i].key == "until" and C.MEDICINE[w[i - 1].key] then out.repeats = "daily" end end
    -- "Antibiotics Theo until Tuesday", "water the neighbour's plants until 3 January": day after day.
    for i = 3, not out.repeats and #w - 1 or 0 do
        if w[i].key == "until" and (w[1].key == "water" or w[1].key == "feed" or C.MEDICINE[w[1].key] and i == 3 and person_named(people, w[2].key)) then out.repeats = "daily" end
    end
    -- "swim camp every day from 4 January to 8 January" says both.
    for i = 2, (out.repeats and not opts.day) and #w or 0 do
        local first, last, n = range_at(w, i, today)
        if first and w[i].raw:find("%d") and #w > n then
            out.date = out.date and C.BY_WEEKS[out.repeats] and D.next_repeat(out.date, "weekly", first) or first
            for k, iso in ipairs(C.BY_WEEKS[out.repeats] and out.also or {}) do out.also[k] = D.next_repeat(iso, "weekly", first) end
            C.first_first(out)
            out.until_day = last
            cut(w, i, n)
            break
        end
    end
    -- "swim every Monday until 1 March" says when it ends, not when it starts.
    for i = 2, out.repeats and #w or 0 do
        local iso, n = date_at(w, i, today)
        local month = MONTHS[w[i].key]
        if not iso and month then
            local y = D.parse(today)
            iso, n = D.fmt(y, month, D.days_in_month(y, month)), 1
            if D.diff(today, iso) < 0 then iso = D.fmt(y + 1, month, D.days_in_month(y + 1, month)) end
        end
        if iso and UNTIL[w[i - 1].key] and w[i - 1].key ~= "to" and #w > n + 1 then
            out.until_day = iso
            for _ = 1, n + 1 do table.remove(w, i - 1) end
            break
        end
    end
    -- "every Tuesday from January"
    for i = 2, out.repeats and #w or 0 do
        local lead, month = w[i - 1].key, MONTHS[w[i].key]
        if month and (lead == "from" or lead == "starting" or lead == "since" or lead == "in") and not (w[i + 1] and w[i + 1].key:find("^%d")) then
            local y = D.parse(today)
            local start = D.fmt(y, month, 1)
            -- Said in May, "from May" is from now on.
            if start:sub(1, 7) == today:sub(1, 7) then start = today end
            if D.diff(today, start) < 0 and lead ~= "since" then start = D.fmt(y + 1, month, 1) end
            if D.diff(today, start) > 0 then
                local weekly = out.repeats == "weekly" or out.repeats == "biweekly"
                out.date = out.date and weekly and D.next_repeat(out.date, "weekly", start) or not out.date and start or out.date
                for k, iso in ipairs(weekly and out.also or {}) do out.also[k] = D.next_repeat(iso, "weekly", start) end
                C.first_first(out)
            end
            table.remove(w, i - 1)
            table.remove(w, i - 1)
            break
        end
    end
    -- "for 10 weeks", "10 times"
    local rounds = nil
    for i = 2, out.repeats and #w or 0 do
        local n
        rounds, n = R.rounds_at(w, i, true)
        if rounds and w[i + n] and w[i + n].key == "a" then rounds = nil end
        if rounds then
            for _ = 1, n do table.remove(w, i) end
            break
        end
    end
    local deadline, after, aim = false, nil, nil
    -- A night away: one that ends the next morning, or a stretch of days.
    for i = 1, (opts.day or out.repeats) and 0 or #w do
        local stay = R.stay_at(w, i, today)
        if stay and #w > stay.used then
            out.date, out.time = stay.first, stay.from
            if D.diff(stay.first, stay.last) == 1 and stay.to and stay.to <= stay.from then
                out.time_to = stay.to
            else
                out.ends_on, out.leaves = stay.last, stay.to
            end
            after = cut(w, i, stay.used)
            break
        end
    end
    if opts.day then out.date = out.repeats and out.date or opts.day end
    local later = opts.day and out.date ~= opts.day and out.date
    -- "every Tuesday except holidays": the hub knows no holidays but those on the calendar.
    local but = nil
    for i = 2, out.repeats and #w - 1 or 0 do
        if w[i].key == "not" and (w[i + 1].key == "in" or w[i + 1].key == "during" or w[i + 1].key == "on") then
            local k = i + 2
            while w[k] and (w[k].key == "the" or w[k].key == "school" or w[k].key == "public" or w[k].key == "bank") do k = k + 1 end
            if w[k] and w[k].key:find("^holidays?$") then
                but = C.HOLIDAYS
                for _ = i, k do table.remove(w, i) end
                break
            end
        end
        if w[i].key == "except" or w[i].key == "but" and w[i + 1].key == "not" then
            local free, last = {}, i
            for k = i + 1, #w do
                local day = R.WEEKDAYS[w[k].key] or R.plural_day(w[k].key)
                if w[k].key:find("^weekends?$") then day, free[6], free[0] = 6, true, true end
                if day then free[day], last = true, k elseif w[k].key ~= "on" and w[k].key ~= "and" and w[k].key ~= "&" then break end
            end
            -- "every weekday except Wednesday" is every Monday, Tuesday, Thursday and Friday.
            if last > i and (out.repeats == "weekdays" or out.repeats == "daily") then
                local days = {}
                for k = 0, 6 do
                    local iso = D.add(out.date or today, k)
                    local day = D.weekday(iso)
                    if not free[day] and (out.repeats == "daily" or day ~= 0 and day ~= 6) then days[#days + 1] = iso end
                end
                if #days == 5 and free[0] and free[6] then
                    out.repeats, out.date, but = "weekdays", days[1], ""
                elseif #days > 0 and #days < 6 then
                    out.repeats, out.date, but = "weekly", table.remove(days, 1), ""
                    out.also = #days > 0 and days or nil
                elseif #days == 6 then
                    but = D.long(D.add("2024-01-07", next(free))):match("^%S+") .. "s are not left out by themselves. Skip those days one by one."
                end
                for _ = i, but and last or i - 1 do table.remove(w, i) end
            end
            for k = i + 1, but and 0 or math.min(#w, i + 6) do
                if w[k].key:find("^holidays?$") then
                    but = C.HOLIDAYS
                    for _ = i, k do table.remove(w, i) end
                    break
                end
            end
            break
        end
    end
    -- Under Thursday's "Add", "on 5 January" still means 5 January, and "babysitter Monday
    -- 18:00" the Monday of that week.
    for i = 1, opts.day and #w or 0 do
        local iso, n = date_at(w, i, today)
        local lead = i > 1 and w[i - 1].key or ""
        if iso and AMBIGUOUS_DAY[w[i].key] and not LEAD_WORDS[lead] and not R.short_day(w, i) then iso = nil end
        local exact = iso and (w[i].key .. (w[i + 1] and MONTHS[w[i].key] and w[i + 1].key or "")):find("%d")
        local named = not exact and n == 1 and WEEKDAYS[w[i].key]
        if named and i > 1 and (lead == "on" or not LEAD_WORDS[lead]) and lead ~= "next" and lead ~= "last" and lead ~= "the" and (not w[i + 1] or clock_at(w, i + 1, true) or PARTS[w[i + 1].key]) then
            exact, iso = true, D.add(D.week_start(opts.day), (named + 6) % 7)
            if D.diff(today, iso) < 0 and D.diff(today, opts.day) >= 0 then iso = D.add(iso, 7) end
        end
        -- "Next Monday" is the same day wherever it is typed.
        if iso and w[i].key == "next" and n == 2 then exact = true end
        -- "Pack bags for Monday" is what the tapped day is for.
        if exact and lead ~= "by" and lead ~= "before" and lead ~= "for" and #w > n then
            out.date = iso
            after = cut(w, i, n)
            break
        end
    end
    for i = 1, (out.repeats or out.time) and 0 or #w do
        -- Under a day's "Add", "Mon-Fri" are the days of that week.
        local first, last, n = range_at(w, i, opts.day and D.add(D.week_start(opts.day), -1) or today)
        if first and opts.day then first = not w[i].raw:find("%d") and (first < today and today or first) or nil end
        if first and #w > n then
            out.date, out.ends_on = first, last
            out.week = not w[i].raw:find("%d") and D.weekday(first) == 1 and D.weekday(last) == 5 and D.diff(first, last) == 4 and "weekdays"
                or not w[i].raw:find("%d") and D.diff(first, last) < 7 and not (w[i + 1] and w[i + 1].raw:find("%d") and MONTHS[w[i].key]) and "days" or nil
            after = cut(w, i, n)
            break
        end
    end
    -- "jonas nights next week"
    if not (opts.day or out.date or out.repeats or out.time) and (not kind or kind == "event") then
        local first, last, i, n = C.whole(w, people, today)
        if first then
            out.date, out.ends_on = first, last ~= first and last or nil
            kind = "event"
            after = cut(w, i, n)
        end
    end
    -- "New year's eve at the Bergers", "Christmas with Helga": the feast is what it is called.
    local eve, span = nil, 0
    if w[1] and not (kind and kind ~= "event" or opts.day or out.date or out.repeats) then eve, span = R.feast_at(w, 1, today, true) end
    local beside = eve and w[span + 2] and w[span + 1].key
    if beside and (beside == "at" or beside == "with" or R.feast_at(w, 1, today) and C.FEAST_WITH[beside]) and not (w[1].key == "new" and span == 2) then out.date, feast = eve, true end
    for i = 1, (opts.day or out.ends_on or out.time or feast) and 0 or #w do
        local iso, n, certain = date_at(w, i, today)
        local lead = i > 1 and w[i - 1].key or ""
        -- "The end of next month" is not its first day; see month_at.
        if lead == "of" and i > 2 and w[i - 2].key == "end" or lead == "since" then iso, n, certain = nil, nil, nil end
        -- "sat 10:00" and "climbing Sat" name a day, "we sat in the sun" does not.
        -- "dentist yesterday 15:30" is written down late; "the soup from yesterday" is no date.
        if not iso and w[i].key == "yesterday" and clock_at(w, i + 1, true) then iso, n, certain = D.add(today, -1), 1, true end
        if iso and not certain and #w > n then certain = i + n > #w and w[i].raw:match("^[%u%d]") and lead ~= "the" or w[i + n] ~= nil and PARTS[w[i + n].key] or clock_at(w, i + n, true) ~= nil or more_days(w, i, iso) ~= nil or w[i + n] ~= nil and C.hour(w, i + n, people) ~= nil or (w[i + n] ~= nil and (w[i + n].key == "at" or w[i + n].key == "from")) end
        if iso and (certain or LEAD_WORDS[lead]) and #w > n then
            -- "every day from 18.12.", typed on the 22nd: it is running, and not a year away.
            local back = out.repeats and D.diff(today, iso) > 300 and D.add(iso, -365) or nil
            if back and not (w[i].raw .. (w[i + 2] and w[i + 2].raw or "")):find("%d%d%d%d") and D.diff(back, today) <= 60 then
                local y, m, d = D.parse(iso)
                iso = D.next_repeat(ymd(y - 1, m, d) or back, out.repeats, today) or iso
                w.begun = back
            end
            local weekday = n == 1 and WEEKDAYS[w[i].key]
            local starts = lead == "from" or lead == "starting" or lead == "beginning" or lead == "since"
            if first_round and not weekday then
                -- "every Wed from 7 January", which is a Thursday: the weekday she wrote stays, and
                -- the first one is on that date or after it.
                local begin, freq = iso, C.BY_WEEKS[out.repeats] and "weekly" or out.repeats
                iso = D.next_repeat(first_round, freq, begin) or iso
                for k, day in ipairs(out.also or {}) do out.also[k] = D.next_repeat(day, freq, begin) end
                for k, day in ipairs(out.also or {}) do
                    if day < iso then
                        out.also[k] = iso
                        iso = day
                    end
                end
            elseif weekday and out.repeats and not starts and w[i].key ~= "next" and D.diff(today, iso) == 7 then
                -- "choir tue 19:00 every week", typed on a Tuesday, begins today like "every tue".
                iso = today
            end
            out.date = iso
            local others, more, nearest = more_days(w, i, iso, today)
            if others then out.also, n = others, more end
            if nearest then
                iso = nearest
                out.date = iso
            end
            -- "before new year", "before 7 jan": the day before is the last one.
            if lead == "before" and not out.also and D.diff(today, iso) > 0 then out.date = D.add(iso, -1) end
            until_then = lead == "until" or lead == "till" or lead == "til"
            deadline = lead == "by" or lead == "before" or lead == "until" or lead == "till" or lead == "til" or lead == "due"
            -- "book a babysitter for 9 Jan": that is the evening, not the day she has to call.
            if lead == "for" and kind ~= "event" and (starts_job(w, 1) or person_named(people, w[1].key) and starts_job(w, 2)) then
                out.date, out.also, aim = nil, nil, "For " .. w[i].raw .. (n > 1 and w[i + 1] and (" " .. w[i + 1].raw) or "")
                break
            end
            -- "Dentist called, move Theo to Monday": that is the new day, not the one she has to call.
            local moves = false
            for k = 1, lead == "to" and kind ~= "event" and i - 1 or 0 do moves = moves or (" move reschedule postpone shift "):find(" " .. w[k].key .. " ", 1, true) ~= nil and (k == 1 or w[k - 1].key ~= "shift") or false end
            -- "Ring Helga about Sunday" is not to wait until then.
            local about = lead == "about" and i > 2 and kind ~= "event"
            if moves or about then
                out.date, out.also, aim = nil, nil, (about and "About " or "To ") .. w[i].raw .. (n > 1 and w[i + 1] and (" " .. w[i + 1].raw) or "")
                break
            end
            if lead == "for" and #w > n + 1 then i, n = i - 1, n + 1 end
            after = cut(w, i, n)
            break
        end
    end
    -- "renew the passport in March"
    for i = 1, (out.date or out.repeats or opts.day or aim or #w < 3) and 0 or #w do
        local iso, n = month_at(w, i, today)
        if iso then
            out.date, deadline = iso, true
            if w[i].key == "end" then
                local from = i
                if from > 1 and w[from - 1].key == "the" then from = from - 1 end
                if from > 1 and LEAD_WORDS[w[from - 1].key] then from = from - 1 end
                n = n + i - from
                i = from
            end
            for _ = 1, n do table.remove(w, i) end
            break
        end
    end
    -- "swimming Monday 17:00 until March" is every Monday.
    for i = 3, (out.date and not out.repeats and not out.ends_on and not opts.day and after) and #w or 0 do
        local month = w[i - 1].key ~= "to" and UNTIL[w[i - 1].key] and MONTHS[w[i].key]
        local iso, n = date_at(w, i, today)
        if month and not iso then iso, n = month_at({ { key = "in" }, w[i] }, 1, today), 1 end
        if month and iso == today then month = nil end
        if UNTIL[w[i - 1].key] and w[i - 1].key ~= "to" and iso and D.diff(out.date, iso) > 7 and #w > n + 1 then
            if month and n == 1 then
                local y, m = D.parse(iso)
                iso = D.fmt(y, m, D.days_in_month(y, m))
            end
            out.repeats, out.until_day = "weekly", iso
            for _ = 1, n + 1 do table.remove(w, i - 1) end
            break
        end
    end
    local unsure = nil
    local hour = after and not out.time and w[after]
    -- "jonas home 6 tmr", "plumber coming 8 tmr"
    local one = after and after > 2 and not out.time and w[after - 1]
    if one and #w > 2 and one.raw:find("^%d%d?$") and C.AT_HOUR[w[after - 2].key] and not starts_job(w, 1) then
        out.time = hour_at({ table.remove(w, after - 1) }, 1)
        hour = nil
    end
    if hour and hour.raw:find("^%d%d?$") and w[after + 1] and tonumber(hour.raw) > 6 and tonumber(hour.raw) < 21
        and (after > 1 and (VERBS[w[after + 1].key] or EVENT_WORDS[w[after - 1].key] and not (" to till til until bis - and or o'clock am pm "):find(" " .. w[after + 1].key .. " ", 1, true) and not C.PLENTY[w[after + 1].key] and not C.UNITS[w[after + 1].key]) or EVENT_WORDS[w[after + 1].key]) then
        -- "BBQ Sat 16 bring salad", "Sat 9 dentist"
        out.time = hour_at({ hour }, 1)
        table.remove(w, after)
    elseif after == 1 and #w > 1 and not starts_job(w, 1) and not opts.day and w[#w].raw:find("^%d%d?$") and tonumber(w[#w].raw) > (DISHES[w[1].key] and #w > 2 and 4 or 6) and tonumber(w[#w].raw) < 21 and not C.COUNTED[w[#w - 1].key] and not out.time then
        -- "Sun swimming with kids 11"
        out.time = hour_at({ table.remove(w) }, 1)
    elseif after and w[after] and not out.time and (after > 1 or w[after + 1] and person_named(people, w[after + 1].key)) then
        local start, n, stop = C.hour(w, after, people)
        if start then
            out.time, out.time_to = start, stop
            for _ = 1, n do table.remove(w, after) end
            if w[after] then w[after].behind = true end
        end
    end
    for i = 1, out.time and 0 or #w do
        local start, words, stop = nil, nil, nil
        if out.date or w[i].key:find(":") then start, words, stop = starts_at(w, i, out.date and (not w[i + 3] or w[i + 3].behind or i == 1 and after == 1 and not C.PLENTY[w[i + 3].key])) end
        if start and #w > words then
            out.time, out.time_to = start, stop
            cut(w, i, words)
            break
        end
        -- "doctor 16.30 Thursday" is a time, "pay 16.30 Thursday" an amount. "Fri theo zahnarzt 8.30"
        local seen = i == #w and out.date and w[i].key:find("^[012]?%d%.[0-5]%d$") ~= nil and (EVENT_WORDS[w[i - 1] and w[i - 1].key or ""] or EVENT_WORDS[w[1].key] or w[2] and EVENT_WORDS[w[2].key]) and tonumber((w[i].key:match("^%d+"))) > 6
        -- "thurs lena eye test 1430"
        local four = i == #w and i > 1 and out.date and w[i].key:match("^([012]%d)[0-5]%d$")
        if four and tonumber(four) > 6 and tonumber(four) < 24 and not w[i].key:find("^20[2-4]") and (EVENT_WORDS[w[i - 1].key] or C.EXAMS[w[i - 1].key]) then
            out.time = four .. ":" .. w[i].key:sub(3)
            table.remove(w)
            break
        end
        local dotted = seen or i == after or after and i == after - 1 and i > 1 and w[i - 1].key ~= "pay" and w[i - 1].key ~= "size"
        local t, n, either = time_at(w, i, dotted)
        if t and #w > n then
            out.time, unsure = t, either and w[i].key or nil
            -- No doctor and no vet is there at 5:15 in the morning.
            for _, word in ipairs(either and w or {}) do
                if unsure and C.OPEN_BY_DAY[word.key] then out.time, unsure = string.format("%02d", tonumber(t:sub(1, 2)) + 12) .. t:sub(3), nil end
            end
            -- And no child at the piano.
            if unsure and C.afternoon(rest, people, today) then out.time, unsure = string.format("%02d", tonumber(t:sub(1, 2)) + 12) .. t:sub(3), nil end
            cut(w, i, n)
            break
        end
    end
    out.either = unsure and true or nil

    if late and out.time then
        local start = C.to_evening(out.time, late, rest)
        if start ~= out.time then
            local ends = out.time_to
            if ends and ends > out.time and tonumber(ends:sub(1, 2)) < 12 then ends = string.format("%02d", tonumber(ends:sub(1, 2)) + 12) .. ends:sub(3) end
            out.time, out.time_to, unsure = start, ends, nil
        end
    end

    local lost = not out.date and not out.repeats and not aim and unread_day(w, out.time ~= nil) or out.repeats and not out.until_day and unread_day(w, false, true)
    -- "tacos sat with the bergers 6pm": with a time that is the day.
    if not lost and (out.time or C.EVENINGS[w[1] and w[1].key or ""] or w[1] and w[1].key == "lunch" or w[3] and not w[2].key:find("^sat") and not person_named(people, w[1].key) and not TELLERS[w[1].key] and rest:lower():find("%a%ssat%s+with%s")) and not out.date and not (opts.day or opts.sure or out.repeats) and C.maybe_day(rest, today) then
        local settled = { sure = "1" }
        for k, v in pairs(opts) do settled[k] = v end
        return C.parse(text, settled)
    end
    if not lost and out.time and not out.date and not opts.day then out.strange = R.like_day(words_of(rest), function(key) return person_named(people, key) ~= nil end) end
    if out.strange then
        lost = out.strange
        out.hint, out.unread = "Which day is “" .. lost:gsub("%p+$", "") .. "”?", "date"
    elseif lost then
        out.hint = "“" .. lost .. "” could not be read as a date."
        out.unread = out.repeats and "until_day" or "date"
    else
        out.hint = not out.repeats and unknown_repeat(w) or nil
        out.unread = out.hint and "repeats"
    end
    -- "15.45h30": something with the look of a time that is left in the name.
    for i = 1, not out.time and not out.hint and out.date and #w or 0 do
        if not out.hint and w[i].key:match("^%d%d?[:h]%d%d%a*$") then
            out.hint, out.unread = "“" .. w[i].raw .. "” could not be read as a time.", "time"
        end
    end
    if out.often and not out.hint then out.hint = "It stands on each day once, with these words." end
    out.often = nil
    if w.odd and not out.hint then
        out.hint, out.unread = w.odd, "date"
    end
    if aim and not out.hint then
        out.hint, out.unread = "“" .. aim .. "” stays in the name. Set a day for doing it, if you like.", "date"
    end
    if unsure and not out.hint then
        out.hint = "“" .. unsure .. "” is read as the morning. For the evening write " .. string.format("%02d", tonumber(out.time:sub(1, 2)) + 12) .. out.time:sub(3) .. "."
        out.unread = "time"
    end
    if out.time and w.half and not out.hint then
        out.hint, out.unread = "“" .. w.half.half .. "” is read as " .. out.time .. ", half an hour before. For " .. string.format("%02d", (tonumber(out.time:sub(1, 2)) + 1) % 24) .. ":30 write it like that.", "time"
    end
    -- "Theo dentist Friday 15:30 with Mira": hers to take along. "Dinner with Jonas" is
    -- about Jonas himself.
    for i = 2, #w - 1 do
        local p = w[i].key == "with" and person_named(people, w[i + 1].key)
        -- "maths test Thursday, practise with Jonas" is a second thought.
        for k = 1, p and i - 2 or 0 do if w[k].raw:find(",$") then p = nil end end
        -- "Swimming with Theo and Lena" is for the two of them, and "Mira swimming with Theo and
        -- Lena" for her with both.
        local both_of = p and w[i + 3] and w[i + 2].key == "and" and person_named(people, w[i + 3].key)
        if both_of and kind ~= "todo" and not out.with then
            local before = out.person_id and out or mentioned({ unpack(w, 1, i - 1) }, people)
            if before then
                out.with = first_word(p.name) .. ", " .. first_word(both_of.name)
            else
                out.person_id, out.person_name, out.with = p.id, p.name, first_word(both_of.name)
            end
            for _ = 1, 4 do table.remove(w, i) end
            break
        end
        if p and kind ~= "todo" and not out.with then
            local other = {}
            for pos, word in ipairs(w) do if pos ~= i + 1 then other[#other + 1] = word end end
            local about = out.person_id and out or mentioned(other, people)
            if about and (about.person_id or about.id) ~= p.id then
                out.with = first_word(p.name)
                table.remove(w, i)
                table.remove(w, i)
            end
            break
        end
    end

    if not who and not out.with and opts.me and w[1] and not mentioned(w, people) and C.mine(w, out.date ~= nil) then
        out.person_id, out.person_name = opts.me.id, opts.me.name
    end

    -- "Jonas and Lena climbing Saturday": it is about both.
    if not out.with and kind ~= "todo" and #w > 3 and (w[2].key == "and" or w[2].key == "&") and person_named(people, w[1].key) then
        local p = person_named(people, w[3].key)
        if p then out.with, both = first_word(p.name), true end
    end

    -- Who is picked up, and who does it: it stands in both their days.
    local child, by, settled = nil, nil, nil
    -- What somebody cannot do is news of that day, and no job that says the opposite.
    local cannot = not (kind or opts.photos or deadline or out.repeats) and out.date and C.cannot(w, out.person_id ~= nil)
    if cannot then
        kind = "event"
        local p = person_named(people, w[1].key)
        if p and not out.person_id then out.person_id, out.person_name = p.id, p.name end
        w[cannot].raw = w[cannot].key:find("^wo") and "won't" or "can't"
        local does = {}
        for i, word in ipairs(w) do
            local named = not word.key:find("['\226]") and person_named(people, word.key)
            if named and first_word(named.name):lower() == word.key then word.raw = first_word(named.name) end
            if i > cannot then does[#does + 1] = word.raw:gsub("[%.,!]+$", "") end
        end
        out.cannot = C.DUTY[w[cannot + 1].key] and table.concat(does, " ") or nil
    elseif (not kind or kind == "event") and not deadline then
        child, by, settled = fetching(w, people)
    end
    if child and (kind or out.time or out.date and settled) then
        local last = #w > 1 and w[#w].behind and person_named(people, w[#w].key)
        if last and last.id ~= child.id and not by then
            by = last
            table.remove(w)
        end
        by = by or who and who.id ~= child.id and who or nil
        -- Whoever is grown and goes by himself is somebody's job, as it stands there.
        local small = child.birthday and D.age_on(child.birthday, today, false)
        -- "Drive Helga to the clinic at 17:30" is the writer's own drive. Who takes a child is asked.
        if not by and out.time and FETCH[w[1].key] and (small and small >= 16 or child.home == false) and opts.me and opts.me.id ~= child.id then by = opts.me end
        if by or small and small < 16 then
            kind = "event"
            out.person_id, out.person_name, out.with, both = child.id, child.name, by and (by.short or first_word(by.name)), true
        end
    end

    -- "lesson moved to Thursday"
    if out.date and #w > 2 and w[#w].key == "now" and w[#w - 1].key == "is" then table.remove(w) end
    if out.date and #w > 1 and (w[#w].key == "to" or w[#w].key == "is") then table.remove(w) end
    out.title = join(w)
    if out.title == "" then out.title = rest end
    -- Not today either: better no day than a wrong one. Without a day it is a to-do, and
    -- keeps every word.
    if lost and not out.repeats then
        out.time, out.time_to, out.title, w.part = nil, nil, rest, nil
        kind = kind or "todo"
    end
    if not kind then
        local ill = false
        -- "call the dentist tomorrow 9:00" is ticked off, "dentist tomorrow 9:00" is not.
        local job = starts_job(w, 1) or w[1] and person_named(people, w[1].key) and starts_job(w, 2)
        -- "Give Oskar his tablet every day at 7:00" wants a tick every day.
        if FH.hub.DAILY[out.repeats] and w[1] and (VERBS[w[1].key] or LIKE_A_JOB[w[1].key] == true or C.takes_medicine(w)) then job = true end
        -- "Theo needs a packed lunch", "School called, sign the form": something to do, whatever else is in it.
        local news = false
        for i, word in ipairs(w) do
            job = job or word.key == "needs" or word.key == "need"
                or news and w[i - 1].raw:find(",$") and (VERBS[word.key] or LIKE_A_JOB[word.key] == true) and not (word.key == "new" and w[i + 1] and EVENT_WORDS[w[i + 1].key]) or false
            news = news or word.key == "called" or word.key == "rang" or word.key == "phoned" or word.key == "wrote" or word.key == "emailed"
        end
        local eventful = out.date ~= nil and not deadline and C.only_shift(w, people) or out.time ~= nil and not deadline and not job or out.ends_on ~= nil or feast or going and out.date ~= nil and not deadline
        -- "Helga sat", "Theo has a fever since this morning"
        local person = w[1] and person_named(people, w[1].key)
        if person and out.date and not deadline and #w == 1 then eventful = true end
        for i = 2, person and not (out.repeats or deadline and out.time or job) and #w or 0 do
            if C.SICK[w[i].key] and i <= 5 then ill = true end
            if (w[i].key == "off" or i == 2 and (w[i].key == "at" or w[i].key == "away" or w[i].key == "here" or w[i].key == "staying")) and deadline and until_then then ill = true end
        end
        if ill and until_then and out.date then
            if out.date > today then out.date, out.ends_on = today, out.date end
            deadline = false
        elseif ill and not out.date and (rest:lower():find("%ssince%s") or #w == 2 or #w == 3 and (w[2].key == "is" or w[3].key:find("^3[789]") or w[3].key:find("^4[012]"))) then
            -- "Lena sick" is how it is today.
            out.date = today
        end
        eventful = eventful or ill and out.date ~= nil and not deadline or false
        if out.date and not deadline and not eventful and not job then
            -- "Theo and Lena haircut Saturday" is what "Theo haircut Saturday" is.
            local line = w
            if w[4] and w[2].key == "and" and person_named(people, w[1].key) and person_named(people, w[3].key) then
                line = { w[1] }
                for k = 4, #w do line[#line + 1] = w[k] end
            end
            for i, word in ipairs(line) do
                -- "Jonas off Friday", "Theo no school Friday"
                local nxt = line[i + 1] and line[i + 1].key
                -- "Cake for the school party" has to be made, whatever the party is.
                if word.key == "for" and i > 1 then break end
                if word.key == "party" and nxt and nxt:find("^bags?$") or word.key == "birthday" and C.OF_BIRTHDAY[nxt or ""] then break end
                eventful = eventful or not opts.photos and not out.repeats and C.that_day(line, i) or not (opts.photos or out.repeats) and out.date > today and not text:find("^%a+:") and not rest:lower():find("%sfor%s") and C.goes(line, i, people) or word.key == "off" and #line == 1 or writes and LIKE_A_JOB[line[1].key] ~= true or writes and line[1].key == "work" or C.is_so(line, i, people) or C.expected(line, i, people) or EVENT_WORDS[word.key] or i > 1 and (i == #line or line[i - 1].key == "day") and word.key == "off" or word.key == "no" and C.NO_CLASS[nxt or ""]
                    or i == 1 and (word.key == "guests" or DISHES[word.key] and nxt == "at" or (word.key == "tea" or word.key == "coffee" or word.key == "cake" or word.key == "breakfast" or word.key == "supper") and (nxt == "at" or nxt == "with") or (word.key == "fly" or word.key == "flying") and nxt == "to" or word.key == "bday" and #line == 1 or (word.key == "drinks" or word.key == "wine") and (nxt == "after" or nxt == "with" or nxt == "at")) or i > 1 and i == #line and word.key == "bday" or false
            end
        end
        -- "Theo football every Saturday until March", and not "swimming bag every Friday".
        if out.repeats and not job and not deadline and w[1] then
            eventful = eventful or #w < 4 and (C.SPORTS[w[#w].key] or #w == 2 and C.SPORTS[w[1].key] and person_named(people, w[2].key) ~= nil) or false
        end
        -- "Helga turns 73 on 14 February every year"
        for i = 1, out.date and #w or 0 do if w[i].key == "turns" and w[i + 1] and w[i + 1].key:find("^%d+$") and person_named(people, w[1].key) then eventful = true end end
        kind = eventful and not turns and "event" or "todo"
        -- "pizza tonight", "vegetable curry Thursday"
        local dish = not opts.photos and kind == "todo" and out.date and not (out.repeats or out.also or out.time or deadline or job or who) and #w < 6
        local eaten = false
        -- "ramen thu lena cooks": the dish of that day, and who cooks stays with it.
        local cook = dish and #w > 2 and w[#w].key == "cooks" and person_named(people, w[#w - 1].key) and w[#w - 1]
        for _, word in ipairs(dish and w or {}) do
            if word == cook then break end
            -- "Lentil soup with bread", and not "coffee with Helga".
            if NO_DISH[word.key] and not (word.key == "with" and word ~= w[1]) or VERBS[word.key] and not (word.key == "bake" and #w > 1 and word == w[#w]) or LIKE_A_JOB[word.key] or person_named(people, word.key) then dish = false end
            -- "Cheese for lasagne" is none.
            if word.key == "for" and not eaten then dish = false end
            eaten = eaten or DISHES[word.key] or (word.key == "bake" or word.key == "gratin") and word == w[#w] and #w > 1 or false
        end
        eaten = eaten or C.MEALS[out.title:lower()] or false
        -- "Friday we eat pasta"
        if dish and eaten then
            local bare = out.title:gsub("^[Ww]e%s+", ""):gsub("^are%s+", ""):gsub("^%l+%s+", { ["eat "] = "", ["eating "] = "", ["have "] = "", ["having "] = "", ["cook "] = "" })
            if bare ~= "" then out.title = bare end
        end
        if dish and (eaten or #w > 0 and D.diff(today, out.date) == 0 and rest:lower():find("tonight", 1, true) and C.staple(out.title:lower())) then return { kind = "dinner", title = out.title, date = out.date } end
        -- "Lake on Sunday": the coming one, or the last.
        out.may_be_past = kind == "todo" and out.date and D.diff(today, out.date) <= 7 and not (who or out.repeats or plain_job(w))
            and not opts.photos and #w > 3 and not (deadline or job or LIKE_A_JOB[w[1].key]) and C.past_day(rest, today) ~= nil or nil
        -- Three words are a job, unless they say what somebody did: "Theo painted eggs".
        local long = #w > 3 or #w == 3 and person_named(people, w[1].key) and told(w[2].key)
        local gets = C.present(w)
        out.may_be_gift = kind == "todo" and receiver and not (who or out.date or out.repeats or out.hint or opts.day or opts.photos) or nil
        out.unsure = kind == "todo" and long and not (gets or out.may_be_gift or who or out.date or out.repeats or out.hint or opts.day or job or LIKE_A_JOB[w[1].key]) or nil
        -- "Fennel", "bike pump": a thing, which may as well be something to buy.
        out.thing = kind == "todo" and #w > 0 and #w < 3 and not (who or out.date or out.time or out.repeats or out.hint or opts.day or opts.photos or job or LIKE_A_JOB[w[1].key] or mentioned(w, people)) or nil
        -- A few words without a verb and a day, "birthday candles for the cake", may be to buy as well.
        out.short = kind == "todo" and #w > 0 and #w < 6 and not (who or out.date or out.time or out.repeats or out.hint or opts.day or job or LIKE_A_JOB[w[1].key] or not receiver and mentioned(w, people)) or nil
        for i = 2, out.unsure and #w or 0 do
            if LIKE_A_JOB[w[i].key] == "anywhere" or i == 2 and (w[1].raw:match(":$") or person_named(people, w[1].key)) and (starts_job(w, 2) or LIKE_A_JOB[w[2].key] and not TOLD[w[2].key]) then out.unsure = nil end
        end
    end
    out.kind = kind
    if out.date and not out.repeats and says_day then out.title = rest end
    if out.placed and kind ~= "event" then out.title, out.location = out.title .. ", " .. out.location, nil end
    out.placed = nil
    if out.leaves then
        out.title = out.title .. " (until " .. out.leaves .. ")"
        out.leaves = nil
    end
    -- Nobody said that it is today: the box says so in words.
    if out.time and not out.date and not lost then out.date, out.no_day = today, true end
    if out.repeats and not out.date then out.date, out.no_own_day = today, true end
    if rounds and not out.until_day then
        out.counted = true
        local last = out.date
        if rounds.rounds then
            for _ = 2, rounds.rounds do last = D.next_repeat(out.date, out.repeats, D.add(last, 1)) end
        elseif rounds.months then
            local y, m, d = D.parse(out.date)
            m = m + rounds.months
            y, m = y + math.floor((m - 1) / 12), (m - 1) % 12 + 1
            last = D.add(D.fmt(y, m, math.min(d, D.days_in_month(y, m))), -1)
        else
            last = D.add(out.date, rounds.days - 1)
        end
        out.until_day = last
    end
    -- "Jonas and Lena clean the bikes" is a job of both.
    if out.with and kind ~= "event" and not both then
        out.title, out.with = out.title .. " with " .. out.with, nil
    end
    -- "vacuum every Saturday Lena and Theo"
    local pair = #w > 3 and not out.person_id and not out.with and w[#w - 2].behind and w[#w - 1].key == "and" and person_named(people, w[#w].key)
    local first = pair and person_named(people, w[#w - 2].key)
    if first and first.id ~= pair.id then
        out.person_id, out.person_name, out.with = first.id, first.name, pair.short or first_word(pair.name)
        for _ = 1, 3 do table.remove(w) end
        out.title = join(w)
    end
    -- "Jonas 3 nights from Friday", "Theo and Lena at Helga's 2 nights from Sat"
    local nights = C.nights(out.title)
    if nights and out.date and not (out.ends_on or out.time or out.repeats or out.also) and not opts.kind and (kind == "todo" or kind == "event") then
        kind, out.kind, out.ends_on = "event", "event", D.add(out.date, nights)
    end
    -- "swimming Theo and Lena sat 10" is for both, as "Theo and Lena swimming" is.
    for i = 2, (kind == "event" and not (out.person_id or out.with)) and #w - 2 or 0 do
        local first_one, other = person_named(people, w[i].key), person_named(people, w[i + 2].key)
        if first_one and other and first_one.id ~= other.id and (w[i + 1].key == "and" or w[i + 1].key == "&" or w[i + 1].key == "+") and w[i - 1].key ~= "with" and w[i - 1].key ~= "at" and not out.person_id then
            out.person_id, out.person_name, out.with = first_one.id, first_one.name, other.short or first_word(other.name)
            if i + 2 == #w then
                for _ = 1, 3 do table.remove(w) end
                out.title = join(w)
            end
            break
        end
    end
    -- An event is about someone, so a name in it says whose it is. A to-do is for the
    -- person it starts with: "Jonas pick up Theo", and not "Jonas's bike".
    if not out.person_id and out.with ~= FH.rules.ALL_OF_US then
        local p, full = nil, out.title
        if kind == "event" then
            -- "Lunch at Helga's" is where it is, and nobody said who goes.
            local others = {}
            for i, word in ipairs(w) do
                if not (i > 1 and (w[i - 1].key == "at" or w[i - 1].key == "to") and word.key:find("['\226]s?$")) then others[#others + 1] = word end
            end
            p = mentioned(others, people)
        elseif #w > 1 and not w[1].key:find("['\226]") then
            p = person_named(people, w[1].key)
            if p and C.present(w) and not starts_job(w, 2) then p = nil end
            -- His row says "Jonas" already.
            if p and starts_job(w, 2) then
                table.remove(w, 1)
                out.title = join(w)
            end
        end
        -- "Lunch with Helga": the writer is there, too.
        for i = 2, p and kind == "event" and not out.with and opts.me and opts.me.id ~= p.id and #w or 0 do
            if w[i - 1].key == "with" and person_named(people, w[i].key) == p then out.with = opts.me.short or first_word(opts.me.name) end
        end
        local last = w[#w]
        -- "laundry Jonas" is his to do, "call Jonas" is about him.
        -- "Theo piano 15:00 Helga": she goes with him.
        local too = p and kind == "event" and #w > 2 and last.behind and not last.key:find("['\226]") and person_named(people, last.key)
        if too and too.id ~= p.id and not out.with then
            out.with = too.short or first_word(too.name)
            table.remove(w)
            out.title = join(w)
        end
        -- "choir every Thursday 19:00 Mira": his row says the name.
        if p and kind == "event" and #w > 1 and last.behind and last.raw:lower() == first_word(p.name):lower() then
            table.remove(w)
            out.title = join(w)
        end
        if not p and kind == "todo" and #w > 1 and not last.key:find("['\226]") then
            local before = w[#w - 1].key
            p = person_named(people, last.key)
            if p and not last.behind and (p.home == false or VERBS[before] or ABOUT[before] or C.CARED_FOR[before]) then p = nil end
            if p then
                table.remove(w)
                out.title = join(w)
            end
        end
        -- "Theo needs new boots" says who they are for, and he does not buy them himself. Nor is
        -- anything else a job of a small child, unless the line hands it over: "Theo: tidy up".
        local small = p and p.birthday and D.age_on(p.birthday, today, false) < FH.hub.GOES_ALONE
        -- "Feed the fish every day Theo" does hand it over; his antibiotics it does not.
        if small and kind == "todo" and out.repeats and last.behind and (starts_job(w, 1) or LIKE_A_JOB[w[1].key] == true) and not C.takes_medicine(w) then small = false end
        -- "Theo empties the dishwasher every day": so he does.
        local does = small and kind == "todo" and out.repeats and w[2] and #w > 2 and person_named(people, w[1].key) == p and FH.asks.plain_verb(w[2].key)
        if does and (VERBS[does] or LIKE_A_JOB[does] == true) and not C.takes_medicine(w) then small = false end
        -- "Pay school trip Lena" is about her: a child pays, signs and books nothing.
        if p and kind == "todo" and #w > 1 and C.GROWN[w[1].key] and person_named(people, last.key) == p and p.birthday and D.age_on(p.birthday, today, false) < 16 then small = true end
        local about = p and w[2] and person_named(people, w[1].key) == p and (w[2].key == "needs" or small and (w[2].key == "has" or w[2].key == "is"))
        if p and kind == "todo" and w[2] and w[2].key == "or" then p = nil end
        if kind == "todo" and (about or small) then
            out.title = full
            p = nil
            -- "Theo and Jonas packing Friday" is for Jonas to do, and of two children nobody's yet.
            local partner = out.with and #w > 3 and w[2].key == "and" and person_named(people, w[3].key) or nil
            if out.with and not (partner and partner.birthday and D.age_on(partner.birthday, today, false) < FH.hub.GOES_ALONE) then p = partner end
            out.with = nil
        end
        -- "Trip to Grandma" is where they go, all of them as far as it says.
        for i = 3, p and out.ends_on and #w or 0 do
            if w[i - 1].key == "to" and i == 3 and person_named(people, w[i].key) == p then p = nil end
        end
        if p and out.ends_on and w[1].key == "visit" then p = nil end
        if p then out.person_id, out.person_name = p.id, p.name end
    end
    if out.with == FH.rules.ALL_OF_US and out.title == "away" then out.title = "We are away" end
    -- "I need a haircut Friday"
    if kind == "todo" and out.date and not out.person_id and not out.with and opts.me and w[1] and w[1].key == "i" then out.person_id, out.person_name = opts.me.id, opts.me.name end
    out.whois = (kind == "todo" or kind == "event") and C.unknown(w, people) or nil
    if turns and not out.hint then
        if not turns.with then
            out.hint = "Who takes turns? For example “Jonas and Lena take turns: bins every week”."
        elseif not out.repeats then
            out.hint = "How often? Choose it under Repeats, and they take turns."
        end
    end
    if out.until_day and out.date and D.diff(out.date, out.until_day) < 0 and not out.hint then
        out.hint, out.unread = "It would end before it begins. Check the days.", "until_day"
    end
    for i = 2, (kind == "todo" or kind == "event") and not out.hint and #w or 0 do
        local nxt = w[i + 1] and w[i + 1].key
        if not out.hint and w[i].key == "every" and nxt and nxt ~= "one" and nxt ~= "single" and not C.NO_RHYTHM[nxt] then
            out.hint, out.unread = "“Every " .. w[i + 1].raw .. "” was not read as a rhythm. Choose one under Repeats.", "repeats"
        end
    end
    -- A day that nobody read stays in the name. Say so, before it is missed.
    for i = 2, (kind == "todo" or kind == "event") and out.date and not out.hint and not says_day and #w or 0 do
        if not out.hint and WEEKDAYS[w[i].key] and not R.AMBIGUOUS_DAY[w[i].key] and w[i - 1].key ~= "for" then out.hint = "“" .. w[i].raw .. "” was not read as a day. It stays in the name." end
    end
    if (kind == "todo" or kind == "event") and not out.hint and not says_day and not aim and not opts.kind then
        local left_word, what = R.left_over(w, out.date ~= nil)
        if not left_word and not out.date then left_word, what = R.like_day(w, function(key) return person_named(people, key) ~= nil end), "day" end
        if left_word then out.hint, out.unread = "“" .. left_word .. "” was not read as a " .. what .. ". It stays in the name.", what == "time" and "time" or "date" end
    end
    if (kind == "todo" or kind == "event") and not out.hint then
        if but then
            out.hint = but ~= "" and but or nil
        elseif out.week and out.time and out.ends_on then
            out.hint, out.unread = "That is one entry over " .. D.diff(out.date, out.ends_on) + 1 .. " days. For every week choose it under Repeats.", "repeats"
        elseif w.begun and out.repeats and out.date and D.diff(today, out.date) >= 0 then
            out.hint = D.short(w.begun, today) .. " is over, so it starts " .. (out.date == today and "today" or "on " .. D.short(out.date, today)) .. "."
        elseif later and out.date == later and out.repeats ~= "daily" then
            local plural = out.repeats:find("weekly", 1, true) and not out.also
            out.hint = (plural and D.weekday_name(later):gsub("^%l", string.upper) .. "s, so from " or "It starts on ") .. D.short(later, today) .. "."
        end
    end
    if kind == "event" and (out.with or out.person_id) then out.title = C.without_company(text, out.title, people, today) end
    if (kind == "todo" or kind == "event") and not (out.date or opts.sure or opts.day) then out.maybe_day = C.maybe_day(out.title, today) end
    -- "Theo's scarf is at school" may be worth a note.
    for i = 2, out.unsure and not out.title:find("[,;]") and math.min(4, #w - 1) or 0 do out.states = out.states or w[i].key == "is" or w[i].key == "are" or w[i].key == "likes" or nil end
    -- What has no field of its own stays with the words.
    if out.time_to and kind ~= "event" then out.title, out.time_to = out.title .. " until " .. out.time_to, nil end
    if w.part and not out.time then out.title = out.title .. " (" .. w.part .. ")" end
    out.explicit = explicit or nil
    return out
end

-- "Theo, Lena and Mira to the dentist": the line with the first two of them and an "and", how
-- those two and all of them are written, and the short names of the others. nil without such a run.
function C.several(text, people, me)
    local w = words_of(text)
    local function one(i)
        local word = w[i]
        if not word or word.key:find("['\226]") then return nil end
        return person_named(people, word.key) or i > 1 and (word.key == "i" or word.key == "me") and me or nil
    end
    for i = 1, #w - 1 do
        local names, last, comma = {}, i, false
        local k = i
        while one(k) do
            names[#names + 1] = one(k)
            last = k
            local listed = w[k].raw:find(",$") ~= nil
            comma = comma or listed and one(k + 1) ~= nil or false
            local joined = w[k + 1] and (w[k + 1].key == "and" or w[k + 1].key == "&")
            k = joined and k + 2 or listed and k + 1 or #w + 1
        end
        if #names > 2 or #names == 2 and comma then
            local before, run, behind, others = {}, {}, {}, {}
            for n, word in ipairs(w) do table.insert(n < i and before or n > last and behind or run, word.raw) end
            for n = 3, #names do others[#others + 1] = names[n].short or first_word(names[n].name) end
            local pair = w[i].raw:gsub(",$", "") .. " and " .. first_word(names[2].name)
            before[#before + 1] = pair
            for _, raw in ipairs(behind) do before[#before + 1] = raw end
            return table.concat(before, " "), pair, table.concat(run, " "):gsub("[,:]$", ""), others
        end
    end
    return nil
end

-- What is said of several of them is read as of two, and is about all.
local parse = C.parse
function C.parse(text, opts)
    local line, pair, run, others = nil, nil, nil, nil
    if opts.people and opts.kind ~= "memory" and opts.kind ~= "note" then line, pair, run, others = C.several(tostring(text or ""), opts.people, opts.me) end
    local read = line and parse(line, opts)
    if not read or read.kind ~= "event" and read.kind ~= "todo" or not read.with or read.with:find(FH.rules.TURNS, 1, true) or read.with == FH.rules.ALL_OF_US then return parse(text, opts) end
    for _, name in ipairs(others) do read.with = read.with .. ", " .. name end
    local from, to = read.title:find(pair, 1, true)
    if from then read.title = read.title:sub(1, from - 1) .. run .. read.title:sub(to + 1) end
    return read
end
