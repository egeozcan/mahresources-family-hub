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

local HAPPENS = { "first day at .*school$", "first day at kita$", "first day at nursery$", "first day at work$", "last day at .*school$", "last day of school$", "^back to school$", "^back to kindergarten$" }

-- "Anna and Tom for dinner Saturday", "the neighbours for lunch": who eats, and not what.
local GUESTS = set_of("friends friend neighbours neighbors neighbour neighbor guests visitors family grandparents parents in-laws inlaws cousins colleagues everyone everybody mum mom dad mama papa aunt auntie uncle "
    .. "grandma granny gran nana oma omi grandpa grandad granddad gramps opa")
-- First names as typed without a capital: the common ones, because "bibimbap" has none, either.
local CALLED = set_of("anna tom ben emma mia max paul peter sarah sara laura julia lisa marie sophie sofia lukas lucas felix leon noah finn jan tim nina eva maria martin michael mike chris christian thomas "
    .. "daniel david alex alexander andrea andreas stefan stephan markus mark simon kate katie james john jane jack harry oliver charlie george emily olivia lily ella grace alice lucy hannah hanna johanna katharina "
    .. "claudia susanne sabine petra monika karin birgit heike anja tanja silke frank bernd uwe klaus hans karl fritz otto robert bob bill rob steve sam matt matthew luke adam ali mehmet ayse elif deniz pedro ana joao")
local MEAL = set_of("dinner lunch brunch breakfast supper coffee cake")
local function guests(w, opts)
    for i = 2, #w do
        if w[i].key == "for" and w[i + 1] and MEAL[w[i + 1].key] then
            local last = w[i - 1].key == "over" and i - 2 or i - 1
            if last < 1 or last > 5 then return false end
            local first, sure = (w[1].key == "the" or w[1].key == "our") and 2 or 1, last < i - 1
            if first > last then return false end
            for k = first, last do
                local key = w[k].key
                local known = C.person_named(opts.people, key) or C.FAMILY[key] or GUESTS[key] or CALLED[key] or first == 2 and k == last and w[k].raw:find("^%u%l+s$")
                if not (known or key == "and" or key == "&" or sure and w[k].raw:find("^%u")) then return false end
            end
            return true
        end
    end
    return false
end

-- "Babysitter Friday until 23:00", "Lena at Mia's until 18:00": the line without its end, and those words. nil
-- where it says when it begins, or the end is a day.
local ENDS = set_of("until till til 'til")
local function until_time(w, opts)
    for i = 2, #w - 1 do
        if ENDS[w[i].key] and not date_at(w, i + 1, opts.today) then
            local iso, n = R.time_at(w, i + 1)
            if not iso and w[i + 1].key == "noon" then iso, n = "12:00", 1 end
            if not iso then return nil end
            local rest, words = {}, {}
            for k, word in ipairs(w) do
                local to = k >= i and k < i + 1 + n and words or rest
                to[#to + 1] = word.raw
            end
            return table.concat(rest, " "), (table.concat(words, " "):gsub("[,;%.]+$", ""))
        end
    end
    return nil
end

-- "Gym class Theo on Mondays", "Theo picked up by Helga on Wednesdays": it takes place every week.
local LESSON = set_of("class classes lesson lessons course club training practice rehearsal")
local function regular(title, people)
    local w = words_of(title)
    if #w < 2 or #w > 5 or C.begins_job(w) and not LESSON[w[#w].key] then return false end
    for i = 2, #w - 1 do if w[i].key == "up" and w[i + 1].key == "by" or w[i + 1].key == "by" and (w[i].key == "collected" or w[i].key == "fetched") then return true end end
    while #w > 1 and C.person_named(people, w[#w].key) do table.remove(w) end
    local key = w[#w].key
    return LESSON[key] or C.is_event(key) or C.GOES[key] or C.SPORTS[key] or false
end

-- What needs no "Not sure": "Theo says the moon looks like a banana", "we baked cookies with Helga".
local SAYS = set_of("says said asked thinks thought called told")
local function clear_moment(w, people)
    if not w[3] then return false end
    if C.person_named(people, w[1].key) and SAYS[w[2].key] then return true end
    return w[1].key == "we" and (w[2].key:find("%a%aed$") ~= nil or DID[w[2].key] or w[2].key == "saw" or w[2].key == "went" or w[2].key == "had" or w[2].key == "ate") or false
end

-- "7-10pm" is an evening, "9-5pm" a day at work, and "11-2pm" is around noon: the end says "pm" for
-- the beginning as well wherever that still comes before it.
local TO = { ["-"] = true, ["\226\128\147"] = true, to = true, till = true, ["until"] = true }
local function evening(text)
    local function clock(h, m, plus) return ("%d:%s"):format(h + plus, m == "" and "00" or m) end
    local function read(before, h1, m1, between, h2, m2, sign)
        local a, b = tonumber(h1), tonumber(h2)
        if not TO[FH.util.trim(between):lower()] or a > 12 or b > 12 or a == 0 or b == 0 or #m1 == 1 or #m2 == 1 then return nil end
        local till = b == 12 and 12 or b + 12
        local late = a < 12 and (a + 12) * 60 + (tonumber(m1) or 0) < till * 60 + (tonumber(m2) or 0)
        return before .. clock(a, m1, late and 12 or 0) .. (#between > 1 and " to " or "-") .. clock(till, m2, 0) .. sign:gsub("^%s*[pP]%.?[mM]%.?", "")
    end
    -- "11am-2pm", "7pm to 10pm"
    local function both(before, h1, m1, s1, between, h2, m2, s2, behind)
        local a, b = tonumber(h1), tonumber(h2)
        if not TO[FH.util.trim(between):lower()] or a > 12 or b > 12 or a == 0 or b == 0 or #m1 == 1 or #m2 == 1 then return nil end
        return before .. clock(a % 12, m1, s1:lower() == "p" and 12 or 0) .. (#between > 1 and " to " or "-") .. clock(b % 12, m2, s2:lower() == "p" and 12 or 0) .. behind
    end
    for _, between in ipairs({ "%s*%-%s*", "%s*\226\128\147%s*", "%s+%a+%s+" }) do
        text = (" " .. text .. " "):gsub("([%s%(])(%d%d?)[:%.]?(%d?%d?)%s*([aApP])[mM](" .. between .. ")(%d%d?)[:%.]?(%d?%d?)%s*([aApP])[mM]([%s%.,;:!%)])", both)
        text = text:gsub("([%s%(])(%d%d?)[:%.]?(%d?%d?)(" .. between .. ")(%d%d?)[:%.]?(%d?%d?)(%s*[pP]%.?[mM][%s%.,;:!%)])", read)
        text = FH.util.trim(text)
    end
    return text
end

-- "A loaf of bread" is what "loaf of bread" is.
local PACKS = set_of("loaf bag pint litre liter bottle box pack packet carton jar tin can bunch bar tub tube roll head crate dozen kilo pound punnet net sack slice piece stick block tray")
local function no_article(text)
    return ((" " .. text):gsub("(%s)[aA]n?%s+(%a+)(%s+of%s+%a)", function(space, pack, rest) return PACKS[pack:lower()] and space .. pack .. rest or nil end):gsub("^%s", ""))
end

-- "Shoping: tomatoes", "Einkaufen: Milch"
local HEADS = set_of("shoping shoppping shoppin shopping-list shoppinglist shoppingliste einkauf einkaufen einkaufsliste einkaufszettel groceries grocery")

-- "In two weeks Thursday", "Thursday in 2 weeks": that of the week which is then.
local FEW = { two = 2, three = 3, four = 4, five = 5, six = 6 }
local function weeks_on(text, today)
    local w = words_of(text)
    for i = 1, #w - 2 do
        local n = w[i].key == "in" and w[i + 2].key:find("^weeks?%p*$") and (FEW[w[i + 1].key] or tonumber((w[i + 1].key:match("^%d$"))))
        local behind = n and w[i + 3] and w[i + 3].key == "on" and 4 or 3
        local after, before = n and w[i + behind] and R.WEEKDAYS[w[i + behind].key], n and i > 1 and R.WEEKDAYS[w[i - 1].key]
        if n and n > 1 and (after or before) then
            local day = before or after
            local from, to = before and i - 1 or i, before and i + 2 or i + behind
            if before and i > 2 and w[i - 2].key == "on" then from = from - 1 end
            local iso = FH.dates.add(FH.dates.week_start(today), 7 * n + (day + 6) % 7)
            local out = {}
            for at, word in ipairs(w) do
                if at == from then out[#out + 1] = FH.dates.short(iso, today) end
                if at < from or at > to then out[#out + 1] = word.raw end
            end
            return table.concat(out, " ")
        end
    end
    return text
end

local function tidy(text, today)
    if #text > 200 or text:find("\n") then return text end
    local head, rest = text:match("^%s*([%a%-]+)%s*:%s*(%S.*)$")
    if head and HEADS[head:lower()] then text = "shopping: " .. rest end
    return weeks_on(evening(text), today)
end

-- What somebody does at the pharmacy, and nobody buys there.
local ERRANDS = set_of("collect fetch return exchange ask call drop bring order pick")

local whole = C.parse
function C.parse(text, opts)
    if opts.people and opts.today then text = tidy(tostring(text or ""), opts.today) end
    if not (opts.kind or opts.photos) and opts.people then
        text = tostring(text or "")
        local plain = #text < 200 and no_article(text) or text
        if plain ~= text then
            local bought = C.parse(plain, opts)
            if bought.kind == "shopping" then return bought end
        end
        -- "Theo has swimming on Fridays, bring towel": what to bring says nothing about what it is.
        local lesson, bring = text:match("^([^,\n]+),%s*([bB]ring%s[^,\n]+)$")
        if lesson then
            local seen = C.parse(lesson, opts)
            if seen.kind == "event" and not seen.more then
                seen.title = seen.title .. ", " .. bring
                return seen
            end
        end
        -- It takes place from now on anyway.
        if text:find("%s[fF]rom now on") and #text < 200 then
            local seen = whole((text:gsub("%s[fF]rom now on", "")), opts)
            if seen.kind == "event" and seen.repeats then return seen end
        end
        local shop, errand = text:match("^%s*%a+:%s*((%a+)%s.*)$")
        if shop and ERRANDS[errand:lower()] and not shop:find("[,;\n]") and whole(text, opts).kind == "shopping" then return as("todo", text, opts) end
        -- "We have no milk left", "toilet paper asap"
        text = text:gsub("^[wW]e%s+have%s+no%s+(%S.-%s+left)", "no %1"):gsub("[,%s]+[aA][sS][aA][pP](%p*)$", "%1")
        local w = #text < 200 and not text:find("\n") and words_of(text) or {}
        -- "Friday dentist 9:00", typed under Tuesday.
        if opts.day and #w > 2 and R.WEEKDAYS[w[1].key] and C.says_time(text) then text = text:gsub("^%s*%S+%s+", "") .. " " .. w[1].raw end
        local rest, words = until_time(w, opts)
        local first = rest and rest ~= "" and not C.says_time(rest) and whole(text, opts)
        if first and first.kind == "event" and first.time and not (first.time_to or first.more or first.also) then
            local begun = as("event", rest, opts)
            if not (begun.time or begun.more or begun.also or begun.hint) then
                begun.date = begun.date or opts.today
                begun.title = begun.title .. " " .. words
                begun.hint, begun.unread = "When does it begin? “" .. words .. "” stays in the name until then.", "time"
                return begun
            end
        end
    end
    local read = whole(text, opts)
    if opts.kind or opts.photos or not opts.people or read.explicit or read.more or not read.title then return read end
    text = tostring(text or "")
    local w, lower = words_of(text), text:lower():gsub("[%s%.!]+$", "")
    if #w == 0 or lower:find("%?") then return read end
    if read.kind == "event" and read.time and not (read.person_id or read.with) and (" " .. lower .. " "):find("%sfor the kids%s") then
        local seen = whole("kids " .. text:gsub("%s[fF]or the [kK]ids", ""), opts)
        if seen.kind == "event" and seen.person_id then
            seen.title = read.title
            return seen
        end
    end
    -- "Vaccination Theo next week" has no day yet.
    if read.kind == "event" and read.date and not (read.time or read.repeats or read.hint or read.ends_on) and (" " .. lower .. " "):find("%snext week%s") and FH.dates.weekday(read.date) == 1 and not lower:find("mon") then
        read.hint = "No day is said, so it is on the Monday of that week for now."
    end
    if (read.kind == "dinner" or read.kind == "todo") and not read.repeats and guests(w, opts) then
        local seen = as("event", text, opts)
        if not seen.title:lower():find("for%s+%a+$") then
            local meal = lower:match("%sfor%s+(%a+)")
            seen.title = (seen.title:gsub("%s+[fF]or$", "")) .. " for " .. meal
        end
        seen.date = seen.date or opts.today
        return seen
    end
    -- A letter in one breath: the day in it is no rhythm of anything.
    if #text > 150 and not text:find("\n") and (read.kind == "todo" or read.kind == "event") and read.repeats and select(2, text:gsub("%s", "")) > 25 then
        local seen = as("note", text, opts)
        seen.guess = true
        return seen
    end
    if read.kind == "memory" then
        if read.guess and (clear_moment(w, opts.people) or told(w, opts.people)) then read.sure = true end
        return read
    end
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
        if #title > 0 and #title < 4 and not C.begins_job(title) and (C.HELPS[title[#title].key]) or not read.time and read.repeats ~= "daily" and read.repeats ~= "weekdays" and regular(read.title, opts.people) then return as("event", text, opts) end
        return read
    end
    if read.date then
        local title = read.title:lower():gsub("%p+$", "")
        if title:find("^swimming pool") or title:find("^ice rink") or title:find("^the pool") or title:find("^pool with ") then return as("event", text, opts) end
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
    if told(w, opts.people) and not (read.date and read.date > opts.today) then
        local seen = as("memory", text, opts)
        seen.guess, seen.sure = true, true
        return seen
    end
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
