-- FH.capture, last look: short everyday lines that the reader takes for something else because
-- nothing in them says what they are. "Fish fingers for dinner", "spaghetti", "dentist", "the
-- cellar key is in the blue box", "Theo called broccoli tiny trees". Pure, like the rest.

local C, R = FH.capture, FH.when
local words_of, date_at, set_of = R.words_of, R.date_at, R.set_of

local function again(text, opts, more)
    local own = {}
    for key, value in pairs(opts) do own[key] = value end
    for key, value in pairs(more or {}) do own[key] = value end
    return own, text
end
local function as(kind, text, opts) return C.parse(text, (again(text, opts, { kind = kind }))) end

-- What is done around the house, and in no shop.
local CHORES = set_of("dishes laundry vacuum hoover bins washing ironing dusting cooking cleaning homework tidying gardening mowing recycling")
-- "Dentist", "swimming": it takes place, once somebody says when.
local PLACES = set_of("playdate appointment checkup check-up haircut hairdresser dentist orthodontist doctor paediatrician pediatrician optician vet physio party concert")

-- To buy and to cook, all of them.
local COOKED = set_of("pasta noodles sausages salmon steak fish chicken")

-- "Restaurant tip: Trattoria Roma", "idea for summer: camping", "book recommendation The Hobbit".
local KEEPS = set_of("idea ideas tip tips recommendation recommendations")
local NO_IDEA = set_of("for need find any got no gift present christmas birthday dinner")
local function to_keep(w)
    for i = 1, math.min(#w - 1, 3) do
        if KEEPS[w[i].key:gsub(":$", "")] then
            local colon = false
            for k = i, #w - 1 do colon = colon or w[k].raw:find(":$") ~= nil end
            if i > 1 and NO_IDEA[w[i - 1].key] then return false end
            return colon or i > 1 and w[i + 1].raw:find("^%u") ~= nil
        end
    end
    return false
end

-- "Cellar key is in the blue box", "the passports are in the top drawer", "neighbour has our spare key".
local WHERE = set_of("in on at under behind with next inside above below by")
local THINGS = set_of("key keys passport passports box folder charger torch papers certificate card cards remote manual drill ladder")
local function where_it_is(w, people)
    for i = 2, math.min(#w - 2, 6) do
        if w[i].key == "is" or w[i].key == "are" then
            if not WHERE[w[i + 1].key] then return false end
            for k = 1, i - 1 do if C.person_named(people, w[k].key) and k == i - 1 then return false end end
            local place = w[i + 2].key
            return (place == "the" or place == "a" or place == "my" or place == "our" or w[i + 1].key == "with" or THINGS[w[i - 1].key] == true) and w[i + 3] ~= nil or THINGS[w[i - 1].key] == true
        end
        if (w[i].key == "has" or w[i].key == "have") and THINGS[w[#w].key] then return true end
    end
    return false
end

-- "New wifi password sunflower22": the word itself has a digit.
local function a_code(w)
    for i = 1, #w - 1 do
        local key = w[i].key:gsub(":$", "")
        if (key == "password" or key == "passcode" or key == "code" or key == "pin") and w[#w].raw:find("%d") and (w[1].key == "new" or not C.begins_job(w)) then return true end
    end
    return false
end

-- "Theo called broccoli tiny trees", "quote Theo: …", "Lena got a B in maths", "Oskar caught a mouse today".
local DID = set_of("caught found won learned learnt made built drew climbed scored rode swam baked laughed said called named sang danced invented passed")
local function told(w, people)
    local first = w[1].key
    if (first == "quote" or first == "quotes") and w[2] and C.person_named(people, w[2].key:gsub(":$", "")) and #w > 3 then return true end
    for i = 1, #w - 1 do if w[i].raw:find("[,;]$") then return false end end
    if #w < 4 or w[2].raw:find(":$") then return false end
    -- "Oskar caught a mouse": who is not in the list may be the cat, and "Car made a noise" is not.
    if not C.person_named(people, first) then return w[2].key == "caught" and w[1].raw:find("^%u%l+$") ~= nil end
    -- "Helga called about Saturday", "Jonas called the dentist" are news and work.
    if w[2].key == "called" or w[2].key == "named" then return #w > 4 and not C.person_named(people, w[3].key) and w[3].key ~= "about" and w[3].key ~= "the" and w[3].key ~= "for" and w[3].key ~= "to" and w[3].key ~= "and" end
    if w[2].key == "got" then return (w[3].key == "a" or w[3].key == "an") and (w[4].raw:find("^%u[%+%-]?$") or w[4].raw:find("^%d$")) and w[5] ~= nil and w[5].key == "in" end
    return DID[w[2].key] == true
end

local HAPPENS = { "first day at .*school$", "first day at kita$", "first day at nursery$", "first day at work$", "last day at .*school$", "last day of school$" }

local whole = C.parse
function C.parse(text, opts)
    local read = whole(text, opts)
    if opts.kind or opts.photos or not opts.people or read.explicit or read.more or not read.title then return read end
    text = tostring(text or "")
    local w, lower = words_of(text), text:lower():gsub("[%s%.!]+$", "")
    if #w == 0 or lower:find("%?") then return read end
    if read.kind == "shopping" then
        -- "Fish fingers for dinner" is tonight's; "buy fish for dinner" and "rolls, cheese for dinner" are not.
        local dish = lower:match("^(.+)%s+for%s+dinner$")
        if dish and not dish:find("[,&;:\n]") and not (" " .. dish .. " "):find(" and ") and #(read.items or {}) == 1 and #w < 7
            and not C.begins_job(w) and not dish:find("^buy%s") and not dish:find("^get%s") and not dish:find("need") and not dish:find("^more%s") and not dish:find("^some%s") and not dish:find("%d") then
            return { kind = "dinner", title = text:gsub("%s+[fF]or%s+[dD]inner[%s%.!]*$", ""), date = opts.day or opts.today }
        end
        -- "Pick up cake Saturday 10": nobody buys "cake Saturday 10".
        local n = #w
        if n > 3 and w[1].key == "pick" and w[n].raw:find("^%d%d?$") and date_at(w, n - 1, opts.today) then
            local parts = {}
            for i, word in ipairs(w) do parts[i] = i == n and "at " .. word.raw or word.raw end
            local seen = whole(table.concat(parts, " "), opts)
            if seen.date and seen.time then return seen end
        end
        -- Under a day of the plan "pasta" is what there is that day; on the hub it is on the list.
        if opts.day and #w == 1 and COOKED[lower] then return { kind = "dinner", title = text:gsub("[%s%.!]+$", ""), date = opts.day } end
        return read
    end
    if read.kind ~= "todo" then return read end
    -- "Christmas Eve at Helga's", typed under any day of that week.
    if opts.day and not (read.time or read.repeats) and R.feast_at(w, 1, opts.today, true) then
        local own = again(text, opts)
        own.day = nil
        local seen = C.parse(text, own)
        if seen.kind == "event" and seen.date then return seen end
    end
    local bare = not (read.date or read.time or read.repeats or read.person_id or read.with)
    if #w == 1 and bare then
        local key = lower:gsub("%p+$", "")
        if CHORES[key] then read.thing, read.short = nil, nil
        elseif PLACES[key] or C.is_event(key) or C.GOES[key] then read.thing, read.short, read.books = nil, nil, true
        elseif C.is_dish(key) then read.dish = true end
        return read
    end
    if read.repeats then
        -- "Cleaning lady every other Tuesday" comes; nobody ticks that.
        local title = words_of(read.title)
        if #title > 0 and #title < 4 and not C.begins_job(title) and C.HELPS[title[#title].key] then return as("event", text, opts) end
        return read
    end
    if read.date then
        local title = read.title:lower():gsub("%p+$", "")
        for _, ending in ipairs(HAPPENS) do
            if title:find(ending) then
                local seen = as("event", text, opts)
                seen.title, seen.person_id, seen.person_name = read.title, read.person_id, read.person_name
                return seen
            end
        end
    end
    -- "Theo has a temperature", "Jonas off work Friday": how it is with somebody that day, like "Theo is sick".
    if not (read.time or read.also) and C.person_named(opts.people, w[1].key) then
        local rest = {}
        for i, word in ipairs(words_of(read.title)) do if not (i == 1 and C.person_named(opts.people, word.key)) then rest[#rest + 1] = word.key end end
        rest = table.concat(rest, " "):gsub("^is ", ""):gsub("%p+$", "")
        if C.UNWELL[rest] or C.UNWELL[(rest:gsub("^at ", ""))] then
            local seen = as("event", text, opts)
            seen.date = seen.date or opts.today
            return seen
        end
    end
    if opts.day and read.date ~= opts.today then return read end
    if told(w, opts.people) and not (read.date and read.date > opts.today) then return as("memory", text, opts) end
    if read.date or read.time then return read end
    if to_keep(w) or where_it_is(w, opts.people) or a_code(w) then
        local seen = as("note", text, opts)
        seen.guess = true
        return seen
    end
    return read
end
C.HELPS = set_of("babysitter sitter nanny lady cleaner childminder gardener tutor visitors guests au-pair")
C.UNWELL = {}
for state in ("has a temperature,has temperature,has a fever,has fever,has the flu,has a cold,has a stomach bug,has chickenpox,has a tummy bug,off school,off work,off nursery,off kita,home from school"):gmatch("[^,]+") do C.UNWELL[state] = true end
