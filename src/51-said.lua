-- Sentences about dinners: "no dinner on Friday", "we eat out tonight", "swap dinner Friday and
-- Saturday", "pizza on Friday instead of lasagne", "cook lentil soup tomorrow", "what is for dinner". Typed into the box or into the field of
-- a day they do what the panel of that day does.
--
--   FH.week.said(env, text, day)                what such a line does, or nil for any other
--   FH.week.for_many(read, text, opts, env)     "Friday lentil soup for 8", read as a dinner
--   FH.week.recipe_line(text, env)              "recipe ramen https://...", as a recipe
--   FH.week.needs_of(env, name, asks)           "ingredients for ...", of one dish or several
--   FH.week.as_dinner(env, read, text, id)      "Make it the dinner", for what became something else
--   FH.week.as_recipe(read, text)               "Save as recipe", the same for a recipe

local W, D, A = FH.week, FH.dates, FH.actions

local function set_of(words)
    local out = {}
    for word in words:gmatch("%S+") do out[word:gsub("_", " ")] = true end
    return out
end

-- What the line says without its days and these small words.
local SMALL = set_of("on for this the and & please evening evenings night nights at from our we we're were we'll are is it's there's will have having need want thanks then - let's lets und am")
local NONE = set_of("no_dinner no_dinners no_cooking no_dinner_needed don't_dinner dont_dinner without_dinner skip_dinner")
local OFF = set_of("cancel_dinner cancel_dinners dinner_cancelled dinner_canceled dinners_cancelled dinners_canceled call_off_dinner dinner_called_off dinner_off")
local OUT = set_of("eat_out eating_out eats_out dine_out dining_out dinner_out out_dinner go_out_dinner going_out_dinner go_out_to_eat going_out_to_eat eat_out_dinner eating_out_dinner "
    .. "dinner_eat_out dinner_eating_out")
local SWAP = set_of("swap_dinner swap_dinners switch_dinner switch_dinners swap_dinner_with switch_dinner_with swap_with_dinner switch_with_dinner swap_dinner_dinner switch_dinner_dinner "
    .. "swap_dinner_with_dinner switch_dinner_with_dinner swap_dinners_of swap_dinners_with")
W.EATING_OUT = "Eating out"

-- The days in a line, and the words around them: { days, keys, raw, bare }. `bare` holds those that are
-- the name of a weekday alone. Nil for a line with a time, a rhythm, or a week as a whole.
local function days_in(text, today)
    local R = FH.when
    text = (text .. " "):gsub("\226\128\153", "'"):gsub("(%a+)'s(%s)", function(day, gap) return R.WEEKDAYS[day:lower()] and day .. gap or nil end)
    local w = R.words_of(R.mend(text))
    local out, i, seen = { days = {}, keys = {}, raw = {}, bare = {} }, 1, {}
    local function add(iso)
        if not seen[iso] then out.days[#out.days + 1] = iso end
        seen[iso] = true
    end
    while i <= #w do
        local first, last, n = R.range_at(w, i, today)
        local iso, certain = first, true
        if not first then iso, n, certain = R.date_at(w, i, today) end
        local span = " "
        for k = i, i + (iso and n or 0) - 1 do span = span .. w[k].key .. " " end
        if iso and (first or certain or n > 1 or R.WEEKDAYS[w[i].key]) then
            if span:find(" week ", 1, true) and n < 3 or span:find(" month ", 1, true) then return nil end
            if not last and span:find("weekend", 1, true) then last = D.add(iso, 1) end
            if last and D.diff(iso, last) > 13 then return nil end
            for k = 0, last and D.diff(iso, last) or 0 do add(D.add(iso, k)) end
            if n == 1 and R.WEEKDAYS[w[i].key] then out.bare[iso] = true end
            i = i + n
        else
            local key = w[i].key
            if R.time_at(w, i, true) or R.repeat_at(w, i, today) or key == "every" or key == "each" then return nil end
            if not SMALL[key] and key ~= "" then out.keys[#out.keys + 1] = key end
            out.raw[#out.raw + 1] = { w[i].raw, key, last = #out.days }
            i = i + 1
        end
    end
    table.sort(out.days)
    out.said = table.concat(out.keys, " ")
    return out
end

-- The dish among the words that are left of such a line: "pizza" of "pizza on".
local LEADS = set_of("on for this at by am")
local function dish_in(line)
    local words = {}
    for i, word in ipairs(line.raw) do words[i] = word end
    while #words > 0 and LEADS[words[#words][2]] do table.remove(words) end
    while #words > 0 and LEADS[words[1][2]] do table.remove(words, 1) end
    for i, word in ipairs(words) do words[i] = word[1] end
    return (table.concat(words, " "):gsub("[%s,;:%.!]+$", ""):gsub("^[%s,;:]+", ""))
end

local function plans_between(env, first, last)
    local monday = D.week_start(first)
    if not W.plans_query(env.tax, monday, monday) then return nil end
    return W.dinners(W.plans_of(env, monday, D.add(D.week_start(last), 7)))
end

-- "Friday", written on a Friday, is this one where a dinner is planned for it.
local function on_this_day(line, dinners, today)
    local later = D.add(today, 7)
    for i, iso in ipairs(line.days) do
        if iso == later and line.bare[iso] and dinners[today] then line.days[i] = today end
    end
    table.sort(line.days)
end

local function days_text(days, env)
    local out = {}
    for i, iso in ipairs(days) do out[i] = D.short(iso, env.today) end
    return FH.shopping.names(out)
end

local function change(title, op, says, days) return { kind = "move", title = title, op = op, says = says, dinners = days } end

local function no_dinner(env, line, cancels)
    local dinners = plans_between(env, env.today < line.days[1] and env.today or line.days[1], line.days[#line.days])
    if not dinners then return nil end
    on_this_day(line, dinners, env.today)
    local gone, parts, planned = {}, {}, {}
    for _, iso in ipairs(line.days) do
        if dinners[iso] then gone[#gone + 1], planned[#planned + 1] = dinners[iso], iso end
        parts[#parts + 1] = { kind = "dinner", title = "", date = iso }
    end
    -- "Dinner with the Bergers" is what is called off then.
    local day = cancels and #line.days == 1 and line.days[1]
    local off = day and FH.asks.cancelled({ kind = "event", title = "dinner cancelled", date = day }, env, "dinner cancelled")
    if off then return off end
    local op = { op = "dinner_off", dates = line.days }
    if #gone == 0 then return change("No dinner", op, "No dinner is planned for " .. days_text(line.days, env) .. ".", parts) end
    return change("No dinner", op, "No dinner on " .. days_text(planned, env) .. ", instead of " .. FH.shopping.names(gone), parts)
end

-- What the button "No dinner" does, for the days of a line.
A.op("dinner_off", function(args, env)
    local days, set, gone = type(args.dates) == "table" and args.dates or {}, {}, {}
    if #days == 0 or #days > 14 then A.fail("That could not be read. Reload the page.") end
    for i, iso in ipairs(days) do days[i] = A.need_date(iso) end
    table.sort(days)
    local dinners = plans_between(env, days[1], days[#days]) or {}
    for _, iso in ipairs(days) do
        if dinners[iso] then set[iso], gone[#gone + 1] = "", iso end
    end
    if #gone == 0 then return { message = "No dinner is planned for " .. days_text(days, env) .. ". Nothing has changed." } end
    if #gone > 1 then return W.set_days(env, "No dinner planned for " .. days_text(gone, env) .. " any more.", set) end
    local key = W.day_key(gone[1])
    return W.set_dinners(env, { week = D.week_start(gone[1]), [key] = "", ["was_" .. key] = dinners[gone[1]] })
end)

-- The two days change their dinners, as "Move to" in the panel of a day does it.
local function swap(env, line)
    local dinners = plans_between(env, line.days[1], line.days[2])
    if not dinners then return nil end
    local a, b = line.days[1], line.days[2]
    if not dinners[a] then a, b = FH.util.swap(a, b) end
    local dish, there = dinners[a], dinners[b] or ""
    if not dish then return change("Swap", nil, "No dinner is planned for " .. days_text(line.days, env) .. ".") end
    local parts = { { kind = "dinner", title = there, date = a }, { kind = "dinner", title = dish, date = b } }
    local says = "Move " .. dish .. " to " .. D.short(b, env.today) .. (there ~= "" and ", and " .. there .. " to " .. D.short(a, env.today) or "")
    if D.week_start(a) ~= D.week_start(b) then return change("Swap", { op = "dinner_move", from = a, to = b, dish = dish, there = there }, says, parts) end
    local from, to = W.day_key(a), W.day_key(b)
    return change("Swap", { op = "dinners", week = D.week_start(a), moved_to = to, [from] = there, ["was_" .. from] = dish, [to] = dish, ["was_" .. to] = there }, says, parts)
end

-- "Lasagne" is "Lasagne with salad" as well.
local function called(words, dish)
    local have, want = W.stems(dish), W.stems(words)
    for _, word in ipairs(want) do if not FH.util.contains(have, word) then return false end end
    return #want > 0
end

-- "Pizza on Friday instead of lasagne": what stands behind it has to be the dinner of that day or a
-- dish, for in "quiche with ham instead of bacon" it is not.
local function in_place(env, text, day)
    local from, to = text:lower():find("%s+instead%s+of%s+")
    local front = days_in(from and text:sub(1, from - 1) or text:gsub("%s+[iI]nstead[%.!%s]*$", ""), env.today)
    local back = from and days_in(text:sub(to + 1), env.today)
    if not front or from and not back or #front.days + (back and #back.days or 0) > 1 then return nil end
    local line, old, new = #front.days > 0 and front or back or front, back and dish_in(back), dish_in(front)
    if new == "" or old == "" then return nil end
    local iso = line.days[1] or day
    local dinners = plans_between(env, env.today, iso and iso > env.today and iso or D.add(env.today, 13))
    if not dinners then return nil end
    if line.days[1] then
        on_this_day(line, dinners, env.today)
        iso = line.days[1]
    end
    for i = 0, not iso and 13 or -1 do
        local other = D.add(env.today, i)
        iso = iso or dinners[other] and called(old or "", dinners[other]) and other or nil
    end
    if not iso then return nil end
    if old and not (dinners[iso] and called(old, dinners[iso])) then
        if new:lower():find("%swith%s") or not (FH.capture.is_dish(old:lower()) or W.recipes_named(env.tax, { old })[old:lower()]) then return nil end
    end
    if OUT[front.said] then return { kind = "dinner", title = W.EATING_OUT, date = iso } end
    -- Without the dish behind it, the line has to be a dinner by itself.
    local opts = { today = env.today, people = env.people, kind = old and "dinner" or nil }
    local read = W.for_many(FH.capture.parse(new .. " on " .. iso, opts), new .. " on " .. iso, opts, env)
    return read.kind == "dinner" and read.title ~= "" and { kind = "dinner", title = read.title, date = iso } or nil
end

-- "We eat out", without a day.
function W.eats_out(words, today)
    local line = days_in(words, today)
    return line and #line.days == 0 and OUT[line.said] or false
end

-- What a line about dinners does: { kind = "move", op, says } for one that takes a dinner away or moves
-- one, { kind = "dinner", title, date } for one that sets one, and nil for any other line. `day` is that of
-- the field or the form it was typed into.
function W.said(env, text, day)
    local lower = " " .. text:lower() .. " "
    local words = W.dinner_words(env, text, day)
    if words then return words end
    if lower:find("%sinstead[%.!%s]") then return in_place(env, text, day) end
    if not (lower:find("dinner", 1, true) or lower:find("cooking", 1, true) or lower:find("%sout[%s%.!,]")) then return nil end
    local line = days_in(text, env.today)
    if not line then
        local often = lower:find("%sout[%s%.!,]") and FH.capture.by_weeks(text, env.today)
        if not often or not W.eats_out(often.words, env.today) then return nil end
        return { kind = "dinner", title = W.EATING_OUT, date = often.date, also = often.also, repeats = often.repeats, until_day = often.until_day }
    end
    if SWAP[line.said] then return #line.days == 2 and swap(env, line) or nil end
    if #line.days == 0 then line.days[1] = day or env.today end
    if NONE[line.said] or OFF[line.said] then return no_dinner(env, line, OFF[line.said] ~= nil) end
    if not OUT[line.said] then return nil end
    local out = { kind = "dinner", title = W.EATING_OUT, date = line.days[1] }
    for i = 2, #line.days do
        out.more = out.more or {}
        out.more[i - 1] = { kind = "dinner", title = W.EATING_OUT, date = line.days[i] }
    end
    return out
end

-- The same for the field of the day `iso`: the dish it is to have, "" for none, or nil and the answer of
-- a line that was about other days, which is done then. One of every week is read by coming_back.
function W.said_in_field(env, text, iso)
    local line = W.said(env, text, iso)
    if not line or line.repeats then return nil end
    if line.kind == "dinner" and not line.more and line.date == iso then return line.title end
    local op = line.op
    if op and op.op == "dinner_off" and #op.dates == 1 and op.dates[1] == iso then return "" end
    if line.kind == "dinner" then return nil, FH.asks.plan_dinners(env, { line, unpack(line.more or {}) }) end
    return nil, op and A.OPS[op.op](op, env) or A.fail(line.says)
end

-- ---------------------------------------------------------------------------
-- "For 8"
-- ---------------------------------------------------------------------------

-- The line without its first "for 8", "for 8 people" or "for 8 of us", and these words; not of "for 8.30".
local function without_number(text)
    local from, to = text:lower():find("%s+for%s+%w+", 1)
    while from do
        for _, more in ipairs({ "^%s+%a+%s+%a+", "^%s+%a+", "" }) do
            local tail = text:sub(to + 1):match(more)
            local said = tail and text:sub(from, to) .. tail
            local rest = said and text:sub(to + #tail + 1)
            if said and select(2, W.for_people("x" .. said)) and (rest == "" or rest:find("^[%s,!]") or rest:find("^%.%D") or rest == ".") then return text:sub(1, from - 1) .. rest, said end
        end
        from, to = text:lower():find("%s+for%s+%w+", to)
    end
    return nil
end

-- "Friday lentil soup for 8" is a dinner like "Friday lentil soup", and no soup at eight. `read` is what
-- the parser makes of the whole line; it stays where the line is no dinner without the number either.
-- A dish with a number is called as its recipe is.
function W.for_many(read, text, opts, env)
    local bare, said = nil, nil
    if read.kind ~= "dinner" and (not opts.kind or opts.kind == "dinner") and not opts.photos then bare, said = without_number(text) end
    local other = bare and FH.capture.parse(bare, opts)
    if other and other.kind == "dinner" and not other.more then
        read = other
        read.title = read.title .. said
    end
    -- "Satay on Saturday" is no job where satay is a recipe.
    if read.kind == "todo" and not (opts.kind or opts.day or opts.photos) and read.date and read.date >= env.today
        and not (read.time or read.repeats or read.also or read.more or read.ends_on or read.person_id or read.with) then
        local dish = W.for_people(read.title)
        local recipe = W.recipes_named(env.tax, { dish })[dish:lower()]
        if recipe then return { kind = "dinner", title = recipe.name .. read.title:sub(#dish + 1), date = read.date } end
    end
    for i = 0, #(read.more or {}) do
        local one = i == 0 and read or read.more[i]
        local dish, n = W.for_people(type(one) == "table" and one.kind == "dinner" and one.title or "")
        local named = n and W.recipes_named(env.tax, { one.title, dish }) or {}
        if named[dish:lower()] and not named[one.title:lower()] then one.title = named[dish:lower()].name .. one.title:sub(#dish + 1) end
    end
    return read
end

-- ---------------------------------------------------------------------------
-- "Recipe goulash", "ingredients for goulash"
-- ---------------------------------------------------------------------------

-- "Recipe book back to the library" and "recipe: ask Helga" are something to do.
local NO_NAME = set_of("book books box boxes card cards folder binder collection club idea ideas swap exchange app ask get find print send copy look buy bring give return write scan search order")

-- A line that begins with "recipe", as { kind = "recipe", title, items, link, from }, or nil. The link is where it
-- is from, and so is somebody at home or in the family: "recipe for goulash from Helga".
function W.recipe_line(text, env)
    local rest = text:match("^%s*[rR]ecipe%s*:?%s+(.*%S)")
    if not rest then return nil end
    local link, _, words = W.link_of(rest)
    local name, items = FH.capture.recipe("recipe " .. (words or rest))
    if name then return { kind = "recipe", title = name, items = items, link = link } end
    name = (words or rest):gsub("^for%s+", ""):gsub("^the%s+", ""):gsub("[%s%.!,;:]+$", "")
    local first = name:match("^[%a\128-\255]+")
    if name:find(":", 1, true) or #name > 60 or select(2, name:gsub("%S+", "")) > 7 or first and NO_NAME[first:lower()] then return nil end
    local dish, from = name:match("^(.-%S)%s+[fF]rom%s+(%S+)$")
    local whose = nil
    for _, p in ipairs(env.people) do
        local function is(word) return word and (word:lower() == p.short:lower() or p.called and p.called[word:lower()]) end
        if is(name) then return nil end
        whose = whose or is(from) and from or nil
    end
    if not name:find("%a") and not link then return nil end
    return { kind = "recipe", title = whose and dish or name, items = {}, link = link, from = whose and "From " .. whose or nil }
end

-- What stands behind "ingredients for": the recipes in it with all they need as one shopping line per
-- ingredient; or what is asked about it, { kind = "move", says, near }, `near` as W.meant gives them; or
-- nil for a dish without a recipe. `asks` is for a line that can be about nothing but a dish: "stuff for
-- school" is no recipe that was misspelt.
function W.needs_of(env, name, asks)
    local known = { recipes = W.recipes_named(env.tax, { name }), people = env.people }
    local read, all, ids, hints = W.read_dish(name, known), {}, {}, {}
    for _, row in ipairs(read.rows) do ids[#ids + 1] = "id = " .. FH.ui.int(row.id) end
    local notes = {}
    for _, note in ipairs(#ids > 0 and mah.db.query_notes({ mrql = table.concat(ids, " OR "), limit = 100, include_blocks = true }) or {}) do notes[note.id] = note end
    local names, bare = {}, nil
    for _, row in ipairs(read.rows) do
        local items, unsized = W.needed(notes[row.id], read)
        if #items == 0 then
            bare = bare or row
        else
            all[#all + 1], names[#names + 1] = { name = row.name, items = items }, row.name
            if unsized then hints[#hints + 1] = W.unsized_text(row.name) end
        end
    end
    if bare then
        local says = bare.name .. " has no ingredients yet."
        if #all == 0 then return { kind = "move", says = says, bare = bare.id } end
        hints[#hints + 1] = says
    end
    local sides = {}
    local function no_recipe(what, near) return { kind = "move", says = "There is no recipe for " .. W.for_people(what) .. ".", near = near } end
    for _, thing in ipairs(read.things) do
        local near = asks and W.near(thing, W.all_recipes(env.tax)) or {}
        local from, to = name:lower():find(thing:lower(), 1, true)
        for i, row in ipairs(near) do near[i] = from and { name = row.name, dish = name:sub(1, from - 1) .. row.name .. name:sub(to + 1) } or nil end
        if #near > 0 then return no_recipe(thing, near) end
        if FH.capture.is_dish(thing:lower()) then hints[#hints + 1] = "There is no recipe for " .. thing .. " yet." else sides[#sides + 1] = thing end
    end
    if #all == 0 then
        local near = asks and W.meant(name, read, W.all_recipes(env.tax)) or {}
        return #near > 0 and no_recipe(name, near) or nil
    end
    if #sides > 0 then all[#all + 1] = { name = "", items = sides } end
    local items = all[1].items
    if #all > 1 then
        items = {}
        for i, line in ipairs(W.combine(all)) do items[i] = line.text end
    end
    return { kind = "shopping", items = items, title = FH.shopping.names(names), recipe = read.rows[1].id, hint = #hints > 0 and table.concat(hints, " ") or nil }
end

-- "Ingredients for lentil soup" while some of them are on the list already: what to do instead of adding
-- them once more, for the preview of the box, or nil.
function W.listed_already(env, items)
    local Q, labels, rest = FH.amounts, {}, {}
    local ok, lists = pcall(FH.shopping.lists, env.tax)
    for _, list in ipairs(ok and FH.shopping.active(lists) or {}) do
        for _, item in ipairs(list.open) do labels[#labels + 1] = item.label end
    end
    local open = Q.index(labels, true)
    for _, item in ipairs(items) do
        local q = Q.read(item)
        if not open[q.key] or Q.missing(q, open[q.key]) then rest[#rest + 1] = Q.for_shop(item) end
    end
    if #rest == #items then return nil end
    if #rest == 0 then return { text = "All of it is on the shopping list already.", choices = { { label = "Don't add it again", op = { op = "keep_old", name = "The list" }, clears = true } } } end
    return { text = #items - #rest .. " of the " .. #items .. (#items - #rest == 1 and " is" or " are") .. " on the shopping list already.", choices = { { label = "Add only the other" .. (#rest > 1 and "s" or ""), op = { op = "shop_add", text = table.concat(rest, ", ") }, clears = true } } }
end

-- ---------------------------------------------------------------------------
-- "For dinner on Thursday: fish", "cook lentil soup tomorrow", "what is for dinner?"
-- ---------------------------------------------------------------------------

local COOKS = set_of("cook make prepare bake")
-- "Dinner is ready", "dinner is at Helga's": what stands behind it is no dish.
local NO_DISH = set_of("ready late later early cancelled canceled off at on in served over done postponed moved not nearly almost with for from by after before going being so very too great good delicious lovely "
    .. "what when where who how up out here there")
-- Nor is "bring wine", "3 guests" or "the Bergers come" behind "dinner Friday:".
local NOT_EATEN = set_of("guest guests visitors people friends booked reserved ordered invited")
local function no_dish(dish)
    local w, C = FH.when.words_of(dish), FH.capture
    if C.starts_job(w) then return true end
    for _, word in ipairs(w) do if NOT_EATEN[word.key] or C.COMES[word.key] or C.NO_DINNER[word.key] then return true end end
    return false
end

W.no_dish = no_dish

-- days_in for a line in which "tomorrow's" and "for 8" may stand. Second, that "for 8".
local function words_in(text, env)
    local bare, said = without_number(" " .. text)
    local line = days_in((bare or text):gsub("\226\128\153", "'"):gsub("([tT]o%a+)'s(%s)", "%1%2"), env.today)
    return line, said or ""
end

local function names_somebody(text, env)
    for word in text:gmatch("[%a\128-\255']+") do if FH.capture.person_named(env.people, word:lower()) then return true end end
    return false
end

-- "Thursday: fish curry (Jonas cooks)" and "is pasta tomorrow": the dish and its day. `behind` tells what
-- stands between: ":" or "is".
local function dish_of(env, head, tail, behind, day)
    local line = words_in(head, env)
    if not line or line.said ~= "dinner" or #line.days > 1 or (" " .. tail:lower()):find("%sdinner") then return nil end
    local remark = tail:match("%s*%([^%(%)]*%)[%s%.!]*$") or ""
    local rest, many = words_in(tail:sub(1, #tail - #remark), env)
    if not rest or #rest.days + #line.days > 1 or behind == ":" and #rest.days > 0 then return nil end
    local dish = dish_in(rest)
    -- "Dinner Sunday: raclette with Helga" is a dinner with a guest.
    local eaten = behind == ":" and dish:match("^(.-%S)%s+[wW]ith%s") or dish
    if eaten ~= dish and not (FH.capture.is_dish(eaten:lower()) or W.recipes_named(env.tax, { eaten })[eaten:lower()]) then eaten = dish end
    if dish == "" or names_somebody(eaten, env) or no_dish(dish) then return nil end
    if behind == "is" and (NO_DISH[rest.raw[1][2]] or not (day or rest.days[1] or line.days[1]) and not FH.capture.is_dish(dish:lower())) then return nil end
    return { kind = "dinner", title = dish .. many .. remark:gsub("[%s%.!]+$", ""), date = line.days[1] or rest.days[1] or day or env.today }
end

-- "Cook lentil soup tomorrow" is that day's dinner, where lentil soup is a recipe or a dish by its name and
-- nobody is named: "Jonas cooks lentil soup" and "make soup for Helga" are jobs.
local function to_cook(env, text)
    local line, many = words_in(text, env)
    if not line or #line.days == 0 or not COOKS[line.keys[1]] or line.days[1] < env.today or names_somebody(text, env) then return nil end
    while not COOKS[line.raw[1][2]] do table.remove(line.raw, 1) end
    local verb = table.remove(line.raw, 1)[2]
    if #line.days > 1 then
        -- "Make pizza on Saturday and lasagne on Sunday"
        local read = FH.capture.parse(text:gsub("^.-" .. verb .. "%s+", "", 1), { today = env.today, people = env.people })
        for i = 0, #(read.more or {}) do
            local one = i == 0 and read or read.more[i]
            one = type(one) == "table" and one or FH.capture.parse(one, { today = env.today, people = env.people, single = true })
            if one.kind ~= "dinner" then return nil end
        end
        return read
    end
    local dish = dish_in(line):gsub("^[tT]he%s+", "")
    if dish == "" or not (W.recipes_named(env.tax, { dish })[dish:lower()] or verb ~= "bake" and FH.capture.is_dish(dish:lower())) then return nil end
    return { kind = "dinner", title = dish .. many, date = line.days[1] }
end

-- The two days change their dinners. `there` may be "".
local function trade(a, b, dish, there)
    if D.week_start(a) ~= D.week_start(b) then return { op = "dinner_move", from = a, to = b, dish = dish, there = there } end
    local from, to = W.day_key(a), W.day_key(b)
    return { op = "dinners", week = D.week_start(a), moved_to = to, [from] = there, ["was_" .. from] = dish, [to] = dish, ["was_" .. to] = there }
end

-- "Move lentil soup to Thursday", "move Friday's dinner to Saturday": the planned one goes there. Nil where
-- no such dinner is planned: it may be an appointment.
local function moves(env, text)
    local what, where = text:match("^%s*[mM]ove%s+(.+)%s+to%s+(.-)[%s%.!]*$")
    local line, to = what and words_in(what, env), what and days_in(where, env.today)
    if not line or not to or #to.days ~= 1 or #to.keys > 0 or #line.days > 1 then return nil end
    local iso, dish = to.days[1], dish_in(line):gsub("^[tT]he%s+", ""):gsub("%s+[fF]rom$", "")
    local plain = dish:lower() == "dinner"
    local first = line.days[1] or env.today
    local dinners = iso >= env.today and dish ~= "" and first >= env.today and plans_between(env, env.today, D.diff(env.today, iso) > 20 and iso or D.add(env.today, 20))
    if not dinners then return nil end
    if line.days[1] then on_this_day(line, dinners, env.today) end
    local at = nil
    for i = 0, (line.days[1] or plain) and 0 or 20 do
        local day = D.add(line.days[1] or env.today, i)
        if not at and dinners[day] and (plain or called(dish, dinners[day])) then at = day end
    end
    if not at then return nil end
    dish = dinners[at]
    local there = dinners[iso] or ""
    if at == iso or there:lower() == dish:lower() then return change("Move", { op = "dinner_answer", date = iso }, dish .. " is planned for " .. D.short(iso, env.today) .. " already.") end
    if there == "" then return change("Move", trade(at, iso, dish, ""), "Move " .. dish .. " from " .. D.short(at, env.today) .. " to " .. D.short(iso, env.today)) end
    -- What is there is hers as well: she says whether the two swap.
    local out = change("Move", { op = "dinner_answer", date = iso, from = at }, D.short(iso, env.today) .. " has " .. there .. " already.")
    out.ask = { text = "Swap the two?", choices = { { label = "Swap them", op = trade(at, iso, dish, there), clears = true } } }
    return out
end

-- "What is for dinner on Friday?" The answer stands below the box, and nothing is added.
local ASKS = { "^what'?s%s+", "^what%s+is%s+", "^what%s+are%s+we%s+", "^what%s+do%s+we%s+" }
local function asked(env, text, day)
    local lower, rest = text:lower():gsub("\226\128\153", "'"):gsub("[%?%.!%s]+$", ""), nil
    for _, lead in ipairs(ASKS) do rest = rest or lower:find(lead) and lower:gsub(lead, "", 1) or nil end
    local line = rest and words_in(rest, env)
    local said = line and line.said:gsub("^eating%s+", ""):gsub("^eat%s+", ""):gsub("^planned%s+", "")
    if said ~= "dinner" or #line.days > 1 then return nil end
    local iso = line.days[1] or day or env.today
    local dinners = plans_between(env, iso, iso)
    if not dinners then return nil end
    local out = change("Dinner", { op = "dinner_answer", date = iso }, W.answer(env, iso, dinners))
    out.ask = not dinners[iso] and iso >= env.today and { text = "", choices = { W.choose_one(iso) } } or false
    return out
end
function W.choose_one(iso) return { label = "Choose one", op = { op = "dinner_page", week = D.week_start(iso), day = iso }, clears = true } end
function W.answer(env, iso, dinners)
    local on = iso == env.today and "tonight" or D.short(iso, env.today)
    return dinners[iso] and "Dinner " .. (iso == env.today and "" or "on ") .. on .. ": " .. dinners[iso] .. "." or "No dinner is planned for " .. on .. "."
end

-- What is planned for a day, and with `from` whether it may swap with the dinner of that one. Changes nothing.
A.op("dinner_answer", function(args, env)
    local iso, from = A.need_date(args.date), A.date(args.from)
    local dinners = plans_between(env, from and from < iso and from or iso, from and from > iso and from or iso) or {}
    if from and dinners[iso] and dinners[from] then
        return { message = D.short(iso, env.today) .. " has " .. dinners[iso] .. " already. Nothing has changed.", offer = { label = "Swap them", op = trade(from, iso, dinners[from], dinners[iso]) } }
    end
    return { message = W.answer(env, iso, dinners), offer = not dinners[iso] and iso >= env.today and W.choose_one(iso) or nil }
end)

function W.dinner_words(env, text, day)
    local lower = text:lower()
    if lower:find("dinner", 1, true) then
        local head, tail = text:match("^([^:]+):%s+(%S.*)$")
        local out = asked(env, text, day) or head and dish_of(env, head, tail, ":", day)
        -- "Dinner tomorrow Jonas cooks curry"
        local said, who, what = text:match("^%s*([dD]inner.-)[%s,:]+(%S+)%s+cooks%s+(%S.*)$")
        local meant, cook = W.who_cooks(who and who .. " cooks " .. what or "", env.people)
        if not out and cook then
            out = dish_of(env, said, (meant:gsub("%s*%([^%(%)]*%)$", "")), ":", day)
            if out then out.title = out.title .. " (" .. cook .. " cooks)" end
        end
        for _, is in ipairs(out and {} or { "%s+is%s+", "%s+will%s+be%s+" }) do
            local from, to = lower:find(is)
            out = out or from and dish_of(env, text:sub(1, from - 1), text:sub(to + 1), "is", day) or nil
        end
        if out then return out end
    end
    if lower:find("^%s*move%s") then return moves(env, text) end
    for verb in pairs(COOKS) do if (" " .. lower):find("%s" .. verb .. "%s") then return to_cook(env, text) end end
    return nil
end

-- ---------------------------------------------------------------------------
-- One tap from what a line became to what it may have been
-- ---------------------------------------------------------------------------

-- "Make it the dinner", for an entry with "dinner" or the name of a recipe in it. In "before dinner" and "set
-- the table for dinner" it is a time of the day, or a job.
function W.as_dinner(env, read, text, id)
    local lower = " " .. text:lower():gsub("[^%w\128-\255%-']+", " ") .. " "
    if (read.kind ~= "event" and read.kind ~= "todo" and read.kind ~= "note") or read.also or read.ends_on or read.date and read.date < env.today then return nil end
    local dish = nil
    for _, row in ipairs(W.all_recipes(env.tax)) do
        local name = (row.name or ""):lower():gsub("[^%w\128-\255%-']+", " ")
        if #name > 2 and #name > #(dish or "") and lower:find(" " .. name .. " ", 1, true) then dish = row.name end
    end
    if not dish then
        local w = FH.when.words_of(text)
        if not lower:find(" dinner ", 1, true) or FH.capture.starts_job(w) or lower:find(" before dinner ", 1, true) or lower:find(" after dinner ", 1, true) or lower:find(" until dinner ", 1, true) then return nil end
        for _, word in ipairs(w) do if FH.capture.NO_DINNER[word.key] then return nil end end
        local again = FH.capture.parse(text, { today = env.today, people = env.people, kind = "dinner" })
        dish = again.kind == "dinner" and (read.time and again.title:gsub("%s+%d%d?[:%.]%d%d.*$", "") or again.title) or ""
        if dish == "" or dish:lower() == "dinner" then return nil end
    end
    local when = read.repeats and D.REPEAT_DAYS[read.repeats] == 7 and read.date and " every " .. D.weekday_name(read.date) or " on " .. (read.date or env.today)
    return { label = "Make it the dinner", op = FH.asks.instead(read.kind, id, { op = "capture", text = dish .. when, kind = "dinner", touched = "kind" }) }
end

-- "Save as recipe", for "pasta bake: pasta, cheese, cream" and for the address of a page with a recipe.
local PAGE = { "recipe", "rezept", "cook", "koch", "food", "kitchen", "baking", "backen" }
function W.as_recipe(read, text)
    if read.kind ~= "todo" and read.kind ~= "note" or read.date or read.person_id or read.repeats then return nil end
    local link, host, words = W.link_of(text)
    if link then
        -- Nothing but an address may be a recipe wherever it leads.
        local there = words == "" and FH.util.trim(text) == link
        for _, word in ipairs(words == "" and PAGE or {}) do there = there or link:lower():find(word, 1, true) ~= nil end
        if not there then return nil end
        -- "/recipes/lentil-dal.html" is called "Lentil dal"; without such a name she gives it one later.
        local path, name = link:gsub("[%?#].*$", ""):gsub("^https?://[^/]+", ""), nil
        for part in path:gmatch("[^/]+") do name = part end
        name = (name or ""):gsub("%.%a+$", ""):gsub("[^%a\128-\255]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
        for _, word in ipairs(PAGE) do if name:lower() == word or name:lower() == word .. "s" then name = "" end end
        if #name < 3 or #name > 60 or path:find("%", 1, true) then name = "Recipe from " .. host end
        return { label = "Save as recipe", op = { op = "capture", text = "recipe " .. name:gsub("^%l", string.upper) .. " " .. link }, clears = true }
    end
    local name, rest = text:match("^%s*([^:]-)%s*:%s+(.*%S)")
    if not name or name == "" or #name > 60 or not FH.capture.recipe("recipe " .. text) then return nil end
    local items, food = FH.capture.items(rest), 0
    for _, item in ipairs(items) do food = food + (FH.capture.staple(item:lower()) and 1 or 0) end
    local dish = FH.capture.is_dish(name:lower()) or name:lower():find("%Sbake$") or name:lower():find("%sbake$") or name:lower():find("%sgratin$") or name:lower():find("%spie$") or name:lower():find("%sroast$")
    if #items < 2 or not dish and (food < 3 or food < #items) then return nil end
    return { label = "Save as recipe", op = { op = "capture", text = "recipe " .. text }, clears = true }
end

-- "Friday dinner at Helga's", and there is pizza every Friday: the way to call that off, or nil.
local MOVES_TO, GOING = 14, { " dinner at ", " dinner in ", " dinner with ", " dinner out ", " restaurant ", " eat out ", " eating out ", " eating at ", " eat at ", " invited to dinner " }
function W.eaten_out(env, read)
    if read.kind ~= "event" or not read.date or read.date < env.today or read.repeats or read.also or read.ends_on or not W.plans_query(env.tax, read.date, read.date) then return nil end
    local title = " " .. read.title:lower():gsub("[^%w]+", " ") .. " "
    local out = false
    for _, words in ipairs(GOING) do out = out or title:find(words, 1, true) ~= nil end
    if not out then return nil end
    local monday = D.week_start(read.date)
    local dinners = W.dinners(W.plans_of(env, monday, D.add(monday, MOVES_TO)))
    local dish = dinners[read.date]
    local key, choices = W.day_key(read.date), {}
    -- Nothing is planned: then that is the dinner, and the plan does not ask for one.
    if not dish then
        if read.time and read.time < "16:00" then return nil end
        local at = read.title:match("%sat%s+(.+)$")
        return { choices = { { label = "Also " .. D.long(read.date):match("^%a+") .. "'s dinner", op = { op = "dinners", week = monday, [key] = at and "Eating at " .. at or "Eating out", ["was_" .. key] = "" } } } }, ""
    end
    if W.no_dish((W.for_people(dish))) then return nil end
    choices[1] = { label = "No " .. FH.actions.brief(dish) .. " on " .. D.short(read.date, env.today), op = { op = "dinners", week = monday, [key] = "", ["was_" .. key] = dish } }
    for i = 1, 6 do
        local to = D.add(read.date, i)
        if not choices[2] and not dinners[to] and D.week_start(to) == monday then
            choices[2] = { label = "Have it on " .. D.short(to, env.today), op = { op = "dinners", week = monday, [key] = "", ["was_" .. key] = dish, [W.day_key(to)] = dish, ["was_" .. W.day_key(to)] = "" } }
        end
    end
    return { choices = choices }, " " .. FH.actions.brief(dish) .. " is the dinner planned for that day."
end

-- Both, behind what the message of the new entry offers already.
function W.or_eaten(env, read, text, id, offer)
    local recipe = W.as_recipe(read, text)
    local out, says = W.eaten_out(env, read)
    if out and offer then
        for _, one in ipairs(offer.choices or { offer }) do out.choices[#out.choices + 1] = one end
    end
    if out then return out, says end
    local one = recipe and { label = recipe.label, op = FH.asks.instead(read.kind, id, recipe.op) } or W.as_dinner(env, read, text, id)
    -- "Also Thursday's dinner" is the better question for "Lena cooks lentil soup Thursday".
    if not one or offer and offer.op and offer.op.kind == "dinner" then return offer end
    if not offer then return one end
    local choices = offer.choices or { offer }
    if offer.choices and offer.op then choices = { { label = offer.label, op = offer.op }, unpack(offer.choices) } end
    choices[#choices + 1] = one
    return { choices = choices }
end
