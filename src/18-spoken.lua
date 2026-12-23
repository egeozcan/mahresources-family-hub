-- FH.capture, whole sentences: what somebody says rather than writes. "We need to buy milk", "there is no
-- bread", "9 Jan Theo judo 10:00, Lena drums 13:00", "antibiotics 8am and 8pm until 30 Dec". Each is put as
-- the shorter line that says the same, and read once more. Pure, like the rest.

local C, R = FH.capture, FH.when
local words_of, date_at, time_at, set_of = R.words_of, R.date_at, R.time_at, R.set_of

local function with(opts, more)
    local own = {}
    for key, value in pairs(opts) do own[key] = value end
    for key, value in pairs(more) do own[key] = value end
    return own
end

-- ---------------------------------------------------------------------------
-- What there is to buy
-- ---------------------------------------------------------------------------

local NEEDS = { "need to", "have to", "must", "should", "ought to", "gotta", "got to", "want to", "still need to", "still have to", "really need to", "also need to", "also have to", "remember to", "please" }
-- "Buy milk" of "we need to buy milk", or nil.
local function to_buy(text)
    local bare = text:gsub("^%s*[wW][eE]%s+", ""):gsub("^%s*[iI]%s+", "")
    local lower = bare:lower()
    for _, lead in ipairs(NEEDS) do
        local at = lower:match("^%s*" .. lead .. "%s+()[bg][ue][yt]%s+%S")
        if at then return bare:sub(at) end
    end
    return nil
end

local NONE = { "we have no more ", "we have no ", "we've no more ", "we've no ", "we've got no ", "we got no ", "there is no more ", "there is no ", "there's no more ", "there's no ", "there are no more ", "there are no ",
    "we don't have any more ", "we don't have any ", "we dont have any ", "there isn't any more ", "there isn't any ", "there aren't any ", "we haven't any ", "we haven't got any ", "last " }
-- "Butter" of "we have no more butter", or nil. "There is no school on Friday" is nothing to buy.
local function gone(text)
    local line = text:gsub("\226\128\153", "'"):gsub("[%.!%s]+$", "")
    local lower = line:lower()
    for _, lead in ipairs(NONE) do
        if lower:sub(1, #lead) == lead then
            local thing = line:sub(#lead + 1):gsub("%s+[lL]eft$", ""):gsub("%s+[aA]ny%s?more$", ""):gsub("%s+[aA]t home$", "")
            if lead == "last " then
                -- "Last roll of toilet paper", "last of the milk"
                thing = thing:match("^%a+%s+of%s+(.+)$") or thing:match("^of%s+(.+)$") or ""
                thing = thing:gsub("^[tT]he%s+", "")
            end
            return thing ~= "" and #thing < 40 and thing or nil
        end
    end
    return nil
end

-- What is to buy in such a sentence, for a field that is about nothing else; other words as they are.
function C.spoken_thing(text)
    local buy, none = to_buy(text), gone(text)
    return buy and buy:gsub("^%a+%s+", "") or none or text
end

-- ---------------------------------------------------------------------------
-- Two things on one day
-- ---------------------------------------------------------------------------

local function raw_of(w, from, to)
    local out = {}
    for i = from, to do out[#out + 1] = w[i].raw end
    return table.concat(out, " ")
end

-- "9 Jan Theo judo 10:00, Lena drums 13:00": the parts, each with the day, or nil. A bare number counts as
-- a time where it ends the part, and somebody is named in front.
local function same_day(text, opts)
    if #text > 160 or text:find('[%?!"\n:;]%s') or text:find("\226\128[\156\158]") or not (text:find(",", 1, true) or text:lower():find("%sand%s")) then return nil end
    local parts = {}
    local list = text:gsub("%s+[aA][nN][dD]%s+", ",") .. ","
    for piece in list:gmatch("%s*([^,]*)%s*,") do
        if piece ~= "" then parts[#parts + 1] = piece end
    end
    if #parts < 2 or #parts > 4 then return nil end
    local day, lines, bare = nil, {}, false
    for n, part in ipairs(parts) do
        local w, rest = words_of(part), {}
        local i = 1
        while w[i] do
            local iso, long = date_at(w, i, opts.today)
            if iso and not time_at(w, i) then
                -- Each on a day of its own is read elsewhere.
                if day then return nil end
                day = iso
                if #rest > 0 and (rest[#rest].key == "on" or rest[#rest].key == "at") then table.remove(rest) end
                i = i + long
            else
                rest[#rest + 1] = w[i]
                i = i + 1
            end
        end
        if #rest < 2 then return nil end
        local timed = false
        for k = 1, #rest do timed = timed or time_at(rest, k) ~= nil end
        local named = C.person_named(opts.people, rest[1].key)
        if not timed then
            local hour = tonumber((rest[#rest].key:match("^%d%d?$")))
            if not named or not hour or hour < 7 or hour > 21 or #rest < 3 then return nil end
            bare = true
            rest[#rest] = { raw = hour .. ":00", key = hour .. ":00" }
        elseif not (named or n > 1 and #rest < 4) and not C.is_event(rest[#rest].key) then
            local known = false
            for _, word in ipairs(rest) do known = known or C.SPORTS[word.key] or C.is_event(word.key) or C.person_named(opts.people, word.key) ~= nil end
            if not known then return nil end
        end
        lines[n] = raw_of(rest, 1, #rest)
    end
    if not day and not opts.day and bare then return nil end
    local out = {}
    for n, line in ipairs(lines) do
        out[n] = C.parse((day and FH.dates.short(day, opts.today) .. " " or "") .. line, with(opts, { single = true }))
        local read = out[n]
        if (read.kind ~= "event" and read.kind ~= "todo") or not read.time or not read.date or read.more or read.also or read.repeats or read.hint or read.unread then return nil end
        if read.kind == "todo" and n > 1 and out[1].kind == "event" and not read.person_id then return nil end
    end
    local first = table.remove(out, 1)
    first.more = out
    return first
end

-- ---------------------------------------------------------------------------
-- Medicine
-- ---------------------------------------------------------------------------

local DAYTIMES = { "morning and evening", "mornings and evenings", "morning, noon and evening", "morning, noon and night", "morning and night", "morning, lunch and evening", "before breakfast", "with meals", "after meals", "before bed", "at bedtime", "in the morning", "in the evening" }
-- "Theo antibiotics 8am and 8pm until 30 Dec": every day until then, one for each time.
local function doses(text, opts)
    local w = words_of(text)
    if #text > 120 or text:find("\n") or not C.takes_medicine(w) then return nil end
    local lower = " " .. text:lower()
    if lower:find("%severy") or lower:find("%sdaily") or lower:find("%stwice") or lower:find("%stimes") or lower:find("%sonce") then return nil end
    local till = nil
    for i = 2, #w - 1 do
        if (w[i].key == "until" or w[i].key == "till" or w[i].key == "til" or w[i].key == "for" and w[i + 1].key:find("^%d+$") and w[i + 2] and w[i + 2].key:find("^days?$")) then till = till or i end
    end
    if not till or w[till].key ~= "for" and not date_at(w, till + 1, opts.today) then return nil end
    local what, times, i = {}, {}, 1
    while i < till do
        local iso, long = time_at(w, i)
        if iso then
            times[#times + 1] = iso
            i = i + long
        else
            what[#what + 1] = w[i]
            i = i + 1
        end
    end
    while #what > 1 and (what[#what].key == "and" or what[#what].key == "at" or what[#what].key == "&") do table.remove(what) end
    local head, tail = raw_of(what, 1, #what):gsub(",%s*$", ""), raw_of(w, till, #w)
    if #times < 2 then
        for _, words in ipairs(#times == 0 and DAYTIMES or {}) do
            if lower:find(" " .. words .. " ", 1, true) then
                local read = C.parse(head .. " every day " .. tail, opts)
                return read.repeats and read or nil
            end
        end
        return nil
    end
    if #times > 4 or head:find("%sand%s") then return nil end
    local out = {}
    for n, time in ipairs(times) do
        out[n] = C.parse(head .. " every day at " .. time .. " " .. tail, with(opts, { single = true }))
        if not out[n].repeats or not out[n].time then return nil end
    end
    local first = table.remove(out, 1)
    first.more = out
    return first
end

-- ---------------------------------------------------------------------------

-- Who comes to lunch: "Kellers for lunch Sunday". For dinner it may be a dish, and is asked, see `may_be_guests`.
local function by_name(w)
    local first = w[1] and (w[1].key == "the" or w[1].key == "our") and 2 or 1
    return w[first] and w[first].raw:find("^%u%l+s$") and not (C.is_dish(w[first].key) or C.is_dish((w[first].key:gsub("s$", ""))) or C.staple(w[first].key)) and w[first + 1] and w[first + 1].key == "for" and w[first + 2] and w[first + 2].key or nil
end
local LUNCH = set_of("lunch brunch breakfast coffee cake tea")

local whole = C.parse
function C.parse(text, opts)
    if opts.photos or not opts.people or not opts.today or opts.single and not opts.kind then return whole(text, opts) end
    text = tostring(text or "")
    if #text > 200 or text:find("\n") or text == "" then return whole(text, opts) end
    if not opts.kind or opts.kind == "shopping" then
        local buy, none = to_buy(text), gone(text)
        local short = buy or none and "buy " .. none
        if short then
            local seen = whole(short, opts)
            -- "There is no school" is not sold anywhere, and "we have no plans" neither.
            if seen.kind == "shopping" and not (none and not opts.kind and not seen.job and not C.all_goods(seen.items)) then return seen end
        end
    end
    if opts.kind then return whole(text, opts) end
    local several = doses(text, opts)
    if several then return several end
    -- "Idea: scooter for Theo's birthday"
    local thing, who = text:gsub("\226\128\153", "'"):match("^%s*[iI]deas?%s*:%s*(.-%S)%s+for%s+(%S+)")
    local p = thing and C.person_named(opts.people, (who:lower():gsub("'s?$", "")))
    if p then return whole("gift idea for " .. who:gsub("'s?$", "") .. ": " .. thing, opts) end
    -- "Phone number plumber 030 1234567"
    if text:lower():find("^%s*phone%s+number%s") and text:find("%d%d%d") or text:lower():find("^%s*phone%s+%a+%s+[%d%+]") then
        local seen = whole(text, with(opts, { kind = "note" }))
        seen.guess = true
        return seen
    end
    local read = whole(text, opts)
    local two = not (read.more or read.also or read.repeats or read.explicit) and (read.kind == "event" or read.kind == "todo") and same_day(text, opts) or nil
    if two then return two end
    if (read.kind == "todo" or read.kind == "dinner") and not read.explicit then
        local meal = by_name(words_of(text))
        if meal and LUNCH[meal] and read.date then return whole(text, with(opts, { kind = "event" })) end
        if meal == "dinner" and read.kind == "dinner" then read.may_be_guests = true end
    end
    if read.kind == "todo" and not (read.date or read.time or read.repeats) then
        local w = words_of(text)
        -- "Theo's juice": whoever drinks it, it is bought.
        local owner = w[1] and w[1].key:gsub("\226\128\153", "'"):match("^(.+)'s$")
        if owner and #w > 1 and #w < 4 and C.person_named(opts.people, owner) and C.all_goods({ raw_of(w, 2, #w) }) then return { kind = "shopping", items = { text }, title = text } end
        if (#w == 2 or #w == 3) and C.is_dish(text:lower()) and not C.begins_job(w) and not read.person_id then read.dish = true end
    end
    -- "Theo and Lena tidy their room" is a job of both.
    if read.kind == "todo" and read.person_id and not read.with then
        local w = words_of(text)
        local a, b = w[2] and w[2].key == "and" and C.person_named(opts.people, w[1].key), w[3] and C.person_named(opts.people, w[3].key)
        if a and b and a ~= b and (read.person_id == a.id or read.person_id == b.id) and w[4] and C.begins_job({ w[4], w[5] }) then
            read.person_id, read.person_name, read.with = a.id, a.name, b.short or b.name:match("^%S+")
        end
    end
    -- The list is everybody's.
    if read.kind == "shopping" and not read.hint and read.items and not read.job then
        local w = words_of(text)
        local buyer = w[2] and (w[2].key == "buy" or w[2].key == "get") and C.person_named(opts.people, w[1].key)
        if buyer then read.hint = "The list is for everybody: that " .. (buyer.short or buyer.name:match("^%S+")) .. " buys it is not noted." end
    end
    return read
end

-- Whether all of these are sold in a shop, by what they are called.
function C.all_goods(items)
    for _, item in ipairs(items or {}) do if not C.goods(item) then return false end end
    return #(items or {}) > 0
end
