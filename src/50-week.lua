-- The Week page: seven days by person, the dinners, and what the dinners need
-- from the shop.
--
--   FH.week.dinner_html(env, iso)   the dinner line of a day, for the hub's Today
--   FH.week.food(env, rows, monday) what the dinners of a week need, and what of it is there
--   FH.week.for_dinner(env)         the dishes a thing on the shopping list is for
--   FH.week.unneeded(env)           what stands on the list for dinners that are gone
--   FH.week.bought(env, labels)     notes in the plans that something was bought
--
-- The dinners of a week live in one Week Plan note: meta.week_of is its Monday and
-- meta.dinners.<weekday> the dish as text. The recipes named in it are found again wherever
-- it is shown (src/48-dishes.lua). meta.dinners_by.<weekday> is who put it there.
-- Two notes for one week (made by hand) are read as one; the older note wins.
--
-- meta.on_list is what the whole week needs of each thing that went on the shopping
-- list, or was there already; meta.on_list_stays the part of it that somebody had typed
-- there, and meta.on_list_bought the part that is bought. A changed dinner takes neither
-- of these off again.

FH.week = FH.week or {}
local W = FH.week
local D = FH.dates
local U = FH.ui
local A = FH.actions
local H = FH.hub
local esc = FH.util.esc

W.PATH = U.ROOT .. "/week"
W.DAYS = { "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday" }
W.TRAY_SHOWN = 8
W.IDEAS = 4
-- Dinners without a recipe among them.
W.OTHER_IDEAS = 2
W.LOOK_BACK = 56
-- How far ahead a planned week still counts for what is on the shopping list.
W.PLANS_AHEAD = 56
-- For how many weeks "pizza every Friday" is planned.
W.ROUNDS = 12
-- On how many of these days a dish has to stand to count as one of every week.
W.AGAIN = 3

local TODO = "todo_due"

-- ---------------------------------------------------------------------------
-- Dinners: reading and writing the plan
-- ---------------------------------------------------------------------------

local function fetch(key, query, fits)
    if not query then return { items = {} } end
    return H.fetch({ { key = key, query = query, kind = "items", fits = fits } })[key]
end

-- A plan holds the words of a dinner, and beside them which recipes they name: "12 Fried
-- rice" a line. { [12] = "Fried rice" }.
function W.named_by(row)
    local out, text = {}, type(row.meta) == "table" and row.meta.recipes
    for id, name in (type(text) == "string" and text or ""):gmatch("(%d+) ([^\n]+)") do out[tonumber(id)] = name end
    return out
end

-- When such a recipe has another name now, the words follow it. Changes `rows`; `recipes` are
-- as recipes_named gives them.
function W.follow_names(rows, recipes)
    local now = {}
    for _, recipe in pairs(recipes) do now[recipe.id] = recipe.name end
    for _, row in ipairs(rows) do
        for id, old in pairs(W.named_by(row)) do
            local new = now[id]
            for key, dish in pairs(new and new ~= old and type(row.meta.dinners) == "table" and row.meta.dinners or {}) do
                local from, to = tostring(dish):lower():find(old:lower(), 1, true)
                if from then row.meta.dinners[key] = dish:sub(1, from - 1) .. new .. dish:sub(to + 1) end
            end
        end
    end
    return rows
end

-- What follow_names reads, for the dinners of one plan; `known` as for read_dish.
function W.recipes_line(dinners, known)
    local out, seen = {}, {}
    for _, key in ipairs(W.DAYS) do
        for _, row in ipairs(dinners[key] and W.read_dish(dinners[key], known).rows or {}) do
            if not seen[row.id] then out[#out + 1] = U.int(row.id) .. " " .. row.name end
            seen[row.id] = true
        end
    end
    return #out > 0 and table.concat(out, "\n") or nil
end

-- A dinner that was planned before its recipe was written has only the words. From here on
-- the plans of today and later also hold which recipe `id`, called `name`, they mean, so that
-- they follow when it gets another name. `written` is the week that has it already.
function W.tie(env, id, name, written)
    local now = D.week_start(env.today)
    local known = { recipes = { [name:lower()] = { id = id, name = name } } }
    for _, row in ipairs(W.read_plans(env.tax, now, D.add(now, 371)).items) do
        local line = not W.named_by(row)[id] and type(row.meta) == "table" and row.meta.week_of ~= written and type(row.meta.dinners) == "table" and W.recipes_line(row.meta.dinners, known)
        if line then
            local there = type(row.meta.recipes) == "string" and row.meta.recipes ~= "" and row.meta.recipes .. "\n" or ""
            A.set_meta("note", row, { recipes = there .. line })
        end
    end
end

-- Before recipe `id`, called `name`, is deleted: the plans that knew it by an earlier name get this one,
-- as nothing tells them of it any more.
function W.untie(env, id, name)
    local now = D.week_start(env.today)
    for _, row in ipairs(W.read_plans(env.tax, D.add(now, -W.LOOK_BACK), D.add(now, 371)).items) do
        local old = W.named_by(row)[id]
        if old and old ~= name then
            W.follow_names({ row }, { { id = id, name = name } })
            A.set_meta("note", row, { dinners = row.meta.dinners })
        end
    end
end

-- The Week Plan notes of the weeks in [from, to), or nil when setup is older than
-- the plan type.
function W.plans_query(tax, from, to)
    local head = FH.rules.entity_clause("week_plan", tax)
    if not head then return nil end
    return head .. ' AND meta.week_of != "" AND meta.week_of >= ' .. D.lit(from) .. " AND meta.week_of < " .. D.lit(to)
        .. " ORDER BY meta.week_of ASC"
end

-- What that finds, as FH.hub.fetch gives it: { items, err }.
function W.read_plans(tax, from, to)
    return fetch("plans", W.plans_query(tax, from, to), function(row)
        local week = A.is_a(row, "week_plan", tax) and tostring(row.meta.week_of or "") or ""
        return week ~= "" and week >= from and week < to
    end)
end

local function by_id(rows)
    table.sort(rows, function(a, b) return a.id < b.id end)
    return rows
end

local function dinners_of(row)
    local meta = type(row.meta) == "table" and row.meta or {}
    return type(meta.dinners) == "table" and meta.dinners or {}
end

-- The ingredients of the week that were put on the shopping list, or with the key
-- "on_list_stays" or "on_list_bought" that part of them.
function W.put_on_list(row, key)
    local out, text = {}, type(row) == "table" and type(row.meta) == "table" and row.meta[key or "on_list"]
    for item in (type(text) == "string" and text or ""):gmatch("[^;]+") do out[#out + 1] = FH.util.trim(item) end
    return out
end

-- { ["2026-12-22"] = "Lentil soup" } from Week Plan rows. Pure.
function W.dinners(rows)
    local out = {}
    for _, row in ipairs(by_id(rows)) do
        local monday = D.week_start(type(row.meta) == "table" and row.meta.week_of or nil)
        for i, key in ipairs(monday and W.DAYS or {}) do
            local dish, iso = dinners_of(row)[key], D.add(monday, i - 1)
            if type(dish) == "string" and FH.util.trim(dish) ~= "" and not out[iso] then out[iso] = FH.util.trim(dish) end
        end
    end
    return out
end

local function quoted(text)
    return '"' .. text:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end
W.quoted = quoted

-- The recipes named in these dishes: { [lower-case name] = { id, name, description } }.
-- With them those that the plans `rows` name, whatever they are called now.
function W.recipes_named(tax, dishes, rows)
    local head = FH.rules.entity_clause("recipe", tax)
    local any, seen = {}, {}
    for _, dish in ipairs(dishes) do
        for _, name in ipairs(W.spans(dish)) do
            local key = name:lower()
            if name ~= "" and not seen[key] then
                seen[key] = true
                any[#any + 1] = "name = " .. quoted(name)
            end
        end
    end
    for _, row in ipairs(rows or {}) do
        for _, id in ipairs(FH.util.sorted_keys(W.named_by(row))) do
            if not seen[id] then any[#any + 1] = "id = " .. U.int(id) end
            seen[id] = true
        end
    end
    if not head or #any == 0 then return {} end
    return W.by_name(fetch("recipes", head .. " AND (" .. table.concat(any, " OR ") .. ") ORDER BY id ASC", function(row)
        return A.is_a(row, "recipe", tax) and (seen[row.id] or seen[tostring(row.name):lower()]) and true or false
    end).items)
end

function W.by_name(rows)
    local out = {}
    for _, row in ipairs(rows) do
        local key = (row.name or ""):lower()
        if not out[key] or row.id < out[key].id then out[key] = row end
    end
    return out
end

-- Every recipe, for the suggestions, 100 at a time.
local function all_recipes(tax)
    local head = FH.rules.entity_clause("recipe", tax)
    local out = {}
    for page = 0, head and 4 or -1 do
        local rows = fetch("recipes", head .. " ORDER BY name ASC LIMIT 100 OFFSET " .. U.int(page * 100)).items
        for _, row in ipairs(rows) do out[#out + 1] = row end
        if #rows < 100 then break end
    end
    table.sort(out, function(a, b)
        local one, two = (a.name or ""):lower(), (b.name or ""):lower()
        if one ~= two then return one < two end
        return a.id < b.id
    end)
    return out
end

W.all_recipes = all_recipes

-- What the days it was or is for dinner say of an idea: `last`, the latest before the days to
-- plan, and `near`, the day that speaks against it now, which is in the week before these days or
-- in the two weeks of `view`: the next one that is planned, or the last one it was had.
function W.recall(idea, days, view)
    local first = view.monday > view.today and view.monday or view.today
    local from, to = D.add(first, -14), D.add(first, 15)
    table.sort(days)
    idea.last, idea.near, idea.off = "", nil, 0
    for _, iso in ipairs(days) do
        if iso < first then idea.last = iso end
        -- What is planned in this very week says so, and "planned tonight" is for the others.
        local off = math.abs(D.diff(first, iso)) - (iso >= view.monday and iso < D.add(view.monday, 7) and 100 or 0)
        if iso >= from and iso < to and (not idea.near or idea.near < view.today or off < idea.off) then idea.near, idea.off = iso, off end
    end
    return idea
end

-- First what is neither planned nor was had lately, the longest ago first. Of the others the
-- further away, the better. Banana bread is a recipe, and no dinner before the others.
function W.by_turn(ideas)
    table.sort(ideas, function(a, b)
        if (a.sweet or false) ~= (b.sweet or false) then return not a.sweet end
        if (a.near == nil) ~= (b.near == nil) then return a.near == nil end
        if a.off ~= b.off then return a.off > b.off end
        if not a.near and a.last ~= b.last then return a.last < b.last end
        if (a.turn or 0) ~= (b.turn or 0) then return (a.turn or 0) < (b.turn or 0) end
        return a.name < b.name
    end)
    return ideas
end

-- Whether a recipe is baked, sweet or a drink: by its course, or without one by its name.
W.NO_DINNER = { dessert = true, baking = true, breakfast = true, drink = true, snack = true }
W.SWEET = {}
for word in ("cake cakes cupcakes muffins muffin cookies biscuits brownies brownie flapjack flapjacks scones cheesecake crumble pudding smoothie jam granola lemonade gingerbread bread rolls kuchen torte "
    .. "kekse pl\195\164tzchen marmelade brot muesli frosting icing buns tiramisu trifle mousse pavlova custard panna sorbet gelato fudge doughnuts donuts macarons meringues lemonade lebkuchen stollen"):gmatch("%S+") do W.SWEET[word] = true end
W.FRUIT = {}
for word in ("apple cherry berry blueberry blackberry strawberry raspberry plum rhubarb lemon lime peach pear banoffee pecan pumpkin custard treacle jam"):gmatch("%S+") do W.FRUIT[word] = true end
function W.is_sweet(row)
    local course = row.meta and FH.shopping.meta_of(row).course
    if course then return W.NO_DINNER[course] or false end
    local name = tostring(row.name or ""):lower()
    -- An apple pie, and not a fish pie.
    local fruit = name:match("(%a+)%s+pies?%s*$") or name:match("(%a+)%s+tarts?%s*$")
    return W.SWEET[name:match("(%S+)%s*$") or ""] or fruit and W.FRUIT[fruit] or false
end

W.MANY = 12
-- Every recipe as an idea for the days of `view`, { id, name, last, near }, in the order of
-- by_turn. Pure.
function W.ideas(recipes, dinners, view)
    local days, out, known = {}, {}, { recipes = W.by_name(recipes) }
    for iso, dish in pairs(dinners) do
        for _, row in ipairs(W.read_dish(dish, known).rows) do
            local key = row.name:lower()
            days[key] = days[key] or {}
            table.insert(days[key], iso)
        end
    end
    -- Of many that were never had it is not the beginning of the alphabet every week.
    local week = math.floor(D.diff("2024-01-01", view.monday) / 7)
    local function turn(id) return #recipes > W.MANY and (id * 31 + week * 17) % 101 or 0 end
    for i, row in ipairs(recipes) do out[i] = W.recall({ id = row.id, name = row.name or "", sweet = W.is_sweet(row), turn = turn(row.id) }, days[(row.name or ""):lower()] or {}, view) end
    return W.by_turn(out)
end

-- The plans of one week, the one that counts first, or a refusal. With `stop` those of all weeks
-- before that day.
local function plans_of(env, monday, stop)
    if not FH.rules.entity_clause("week_plan", env.tax) then A.fail("Setup has to run again before this works. Ask an administrator.") end
    local plans = W.read_plans(env.tax, monday, stop or D.add(monday, 7))
    if plans.err then A.fail("The dinners could not be read. Reload the page and try again.") end
    return by_id(W.follow_names(plans.items, W.recipes_named(env.tax, {}, plans.items)))
end
W.plans_of = plans_of

-- What the lines of the shopping list were put there for goes with a dinner: the fields
-- of a plan that an undo may put back together with it.
W.RECORD = { "on_list", "on_list_stays", "on_list_bought", "left_out" }

-- Writes the dinners of one week. args: week, any of monday..sunday (empty clears),
-- and was_monday..was_sunday, what the form showed: a day she did not touch is left
-- as it is now, so a page opened an hour ago cannot undo someone else's plan. One she did
-- change in the meantime of somebody else's change has `since`, who that was. With
-- `moved_to` that is a refusal instead. Returns { monday, rows, changed, dropped, undo }. `rows`
-- are its plans where they are read already.
function W.plan_week(env, args, rows)
    local monday = D.week_start(A.need_date(args.week))
    rows = rows or plans_of(env, monday)
    local have, w = W.dinners(rows), { monday = monday, rows = rows, changed = {}, dropped = {} }

    local names, touched = {}, {}
    for i, key in ipairs(W.DAYS) do
        local dish = args[key] ~= nil and A.text(args[key])
        if dish and dish ~= args["was_" .. key] then
            touched[#touched + 1] = { key = key, iso = D.add(monday, i - 1), dish = dish }
            names[#names + 1] = dish
        end
    end
    for _, row in ipairs(rows) do for _, dish in pairs(dinners_of(row)) do names[#names + 1] = dish end end
    local recipes, new = W.recipes_named(env.tax, names), {}
    local undo = { op = "dinners", week = monday, expect = {} }
    local expect = type(args.expect) == "table" and args.expect or {}
    local by = {}
    for key, name in pairs(rows[1] and type(rows[1].meta) == "table" and type(rows[1].meta.dinners_by) == "table" and rows[1].meta.dinners_by or {}) do by[key] = name end
    for _, c in ipairs(touched) do
        local recipe, old = recipes[c.dish:lower()], have[c.iso] or ""
        if args.moved_to and args["was_" .. c.key] ~= old then A.fail("Those dinners were changed in the meantime. Reload the page.") end
        -- "Lentil soup for 8" is that recipe, and keeps the number.
        local bare = W.for_people(c.dish)
        recipe = recipe or recipes[bare:lower()]
        if recipe then c.dish = recipe.name .. (recipe.name:lower() == c.dish:lower() and "" or c.dish:sub(#bare + 1)) end
        if expect[c.key] and expect[c.key] ~= old then A.fail("That was changed again in the meantime, so it was not undone.") end
        if c.dish ~= old then
            c.old = old
            -- Any case: her words may have been written in the recipe's spelling since.
            if old ~= "" and args["was_" .. c.key] ~= nil and A.text(args["was_" .. c.key]):lower() ~= old:lower() then
                c.since = by[c.key] == nil and "somebody" or env.me and env.me.short == by[c.key] and "you" or by[c.key]
            end
            by[c.key] = c.dish ~= "" and env.me and env.me.short or nil
            new[c.key], undo[c.key], undo.expect[c.key], w.changed[#w.changed + 1] = c.dish, old, c.dish, c
            if old ~= "" then w.dropped[#w.dropped + 1] = old end
        end
    end
    if #w.changed == 0 then return w end
    w.undo = undo

    if not rows[1] then
        rows[1] = { id = nil, meta = { week_of = monday } }
    end
    for i, row in ipairs(rows) do
        local dinners, write = {}, i == 1
        for k, v in pairs(dinners_of(row)) do dinners[k] = v end
        for key, dish in pairs(new) do
            write = write or dinners[key] ~= nil
            dinners[key] = i == 1 and dish ~= "" and dish or nil
        end
        if not row.id then
            local _, month, day = D.parse(monday)
            row.meta.dinners, row.meta.dinners_by, row.meta.recipes = dinners, next(by) and by or nil, W.recipes_line(dinners, { recipes = recipes })
            row.id = A.create_note(env.tax, "week_plan", {
                name = "Week of " .. day .. " " .. D.MONTH_NAMES[month] .. " " .. monday:sub(1, 4), meta = row.meta,
            }).id
        elseif write then
            if type(row.meta) ~= "table" then row.meta = {} end
            local changes = { dinners = next(dinners) and dinners or A.NONE, recipes = W.recipes_line(dinners, { recipes = recipes }) or A.NONE }
            if i == 1 then changes.dinners_by = next(by) and by or A.NONE end
            -- In the same write.
            local back = i == 1 and type(args.record) == "table" and args.record or {}
            local before, after = type(back.was) == "table" and back.was or {}, type(back.now) == "table" and back.now or {}
            for _, key in ipairs(W.RECORD) do
                local now, was = after[key], before[key]
                if now ~= was and row.meta[key] == now then changes[key] = was or A.NONE end
            end
            A.set_meta("note", row, changes)
        end
    end
    return w
end

-- " Contains peanuts: Theo." for the dishes that were just planned. Only their words are
-- compared, so what is not said is not free of anything.
function W.warning(env, all, changed)
    local out = ""
    for _, c in ipairs(changed) do
        local found, check = nil, nil
        if c.dish ~= "" then found, check = W.contains(env, W.texts(c.dish, all.items[c.dish:lower()], (all.items[c.dish:lower()] or {}).said)) end
        local maybe = found and found:match("^maybe (.+)$")
        if found then out = out .. " " .. (#changed == 1 and (maybe and "May contain " or "Contains ") or c.dish .. (maybe and " may contain " or " contains ")) .. (maybe or found) .. "." end
        if check then out = out .. " " .. check .. "." end
    end
    return out
end

-- The answer to a changed plan: what is said, its undo, and what may be done next, for the
-- first of the weeks that has something to do, or only for that of `monday`. `new` are the dishes
-- to warn about.
function W.planned(env, message, weeks, new, monday)
    local result, ops = { message = message }, {}
    local all, undo = W.settle(env, weeks)
    local unsized = nil
    for _, c in ipairs(new or {}) do
        local read = all.dishes[c.dish:lower()]
        if read and read.unsized then message = message .. " " .. W.unsized_text(read.unsized.name) unsized = read.unsized break end
    end
    result.message = message .. W.warning(env, all, new or {})
    for i, w in ipairs(weeks) do ops[i] = w.undo end
    for _, op in ipairs(undo) do ops[#ops + 1] = op end
    result.undo = #ops == 1 and ops[1] or { op = "undo_all", ops = ops }
    for _, w in ipairs(weeks) do
        if not result.offer and (not monday or w.monday == monday) then W.offer_next(result, env, all, w) end
    end
    if #(new or {}) > 1 then W.say_bare(result, env, all, new) end
    if unsized then result.url, result.url_text = W.change_url(unsized.id, monday or weeks[1] and weeks[1].monday, "servings"), "Say for how many" end
    return result
end

-- The days on which a dinner that comes back is planned: those of the next W.ROUNDS weeks, or
-- until it ends. `read` is what the capture box makes of "every Friday".
function W.rounds(read, env)
    local out, first, step = {}, read.date or env.today, D.REPEAT_DAYS[read.repeats]
    if not step or step % 7 ~= 0 then step = 7 end
    local stop = D.add(first, W.ROUNDS * 7 - 1)
    if D.parse(read.until_day) and read.until_day < stop then stop = read.until_day end
    for _, start in ipairs({ first, unpack(read.also or {}) }) do
        local iso = start
        while iso <= stop do
            if not FH.util.contains(read.left_out or {}, iso) then out[#out + 1] = iso end
            iso = D.add(iso, step)
        end
    end
    if #out == 0 then A.fail("Those days are over already.") end
    table.sort(out)
    return out
end

-- "every Friday", "every other Tuesday and Thursday", "every 3 weeks on Friday".
function W.every(read)
    local days, start = {}, D.week_start(read.date)
    for i, iso in ipairs({ read.date, unpack(read.also or {}) }) do days[i] = D.add(start, D.diff(D.week_start(iso), iso)) end
    table.sort(days)
    for i, iso in ipairs(days) do days[i] = D.long(iso):match("^%a+") end
    local often = read.repeats == "biweekly" and "every other " or D.REPEAT_DAYS[read.repeats] ~= 7 and D.REPEAT_DAYS[read.repeats] and "every " .. D.REPEAT_DAYS[read.repeats] / 7 .. " weeks on " or "every "
    return often .. FH.shopping.names(days)
end

-- "Fri 8 Jan keeps Lentil soup." for the days, { iso, dish }, of which a dinner that comes back
-- takes nothing away.
function W.keeping(days, env)
    if #days == 0 then return nil end
    local out = {}
    for i, day in ipairs(days) do
        out[i] = D.short(day.iso, env.today) .. (#days > W.NAMED and "" or (i == 1 and " keeps " or " ") .. A.brief(day.dish))
    end
    return #days > W.NAMED and #days .. " days keep their dinner: " .. FH.shopping.names(out) .. "." or FH.shopping.names(out) .. "."
end

-- The same before it is saved, or nil.
function W.kept(env, read)
    local rounds, out = W.rounds(read, env), {}
    local have = W.dinners(plans_of(env, D.week_start(rounds[1]), D.add(rounds[#rounds], 1)))
    for _, iso in ipairs(rounds) do
        if have[iso] and have[iso]:lower() ~= read.title:lower() then out[#out + 1] = { iso = iso, dish = have[iso] } end
    end
    return W.keeping(out, env)
end

-- "Pizza every Friday": the dish goes on that day of the next weeks, a plan each. `list` holds
-- { title, date, also, repeats, until_day } as the capture box reads them; one without
-- `repeats` is for its day alone. A day with another dinner keeps it, but for `own`, the day in
-- whose field she wrote (`was` is what that showed), and for those that have the dish of that
-- field, `over`, where it is on W.AGAIN of these days or more: tacos every Friday take the place of
-- the pizza of every Friday, and not of a soup that is on two of them. `all` is for every `over`.
function W.plan_rounds(env, list)
    local first, last = nil, nil
    for _, d in ipairs(list) do
        d.rounds = d.repeats and W.rounds(d, env) or { d.date }
        first, last = first and first < d.rounds[1] and first or d.rounds[1], last and last > d.rounds[#d.rounds] and last or d.rounds[#d.rounds]
    end
    local start = D.week_start(first)
    local rows = plans_of(env, start, D.add(D.week_start(last), 7))
    local have, args, by_week, weeks = W.dinners(rows), {}, {}, {}
    for _, row in ipairs(rows) do
        local monday = D.week_start(row.meta.week_of)
        by_week[monday] = by_week[monday] or {}
        table.insert(by_week[monday], row)
    end
    -- What is for one day first: it is not in the way of what comes back.
    table.sort(list, function(a, b) return not a.repeats and b.repeats ~= nil end)
    for _, d in ipairs(list) do
        d.keep, d.took = {}, 0
        local again = 0
        for _, iso in ipairs(d.rounds) do again = again + (d.over and (have[iso] or ""):lower() == d.over:lower() and 1 or 0) end
        for _, iso in ipairs(d.rounds) do
            local monday, key = D.week_start(iso), W.day_key(iso)
            local week = args[monday] or { week = monday }
            local dish = week[key] or have[iso] or ""
            local over = (d.all or again >= W.AGAIN) and dish:lower() == (d.over or ""):lower() and dish ~= ""
            if dish == "" or iso == d.own or not d.repeats or over then
                week[key], args[monday] = d.title, week
                if iso == d.own then week["was_" .. key] = d.was end
                if over then d.took = d.took + 1 end
            elseif dish:lower() ~= d.title:lower() then
                d.keep[#d.keep + 1] = { iso = iso, dish = dish }
            end
        end
    end
    local old, new = {}, {}
    for _, monday in ipairs(FH.util.sorted_keys(args)) do
        local w = W.plan_week(env, args[monday], by_week[monday] or {})
        if #w.changed > 0 then weeks[#weeks + 1] = w end
        for _, c in ipairs(w.changed) do old[c.iso] = c end
    end
    local said = {}
    for _, d in ipairs(list) do
        local c, on = old[d.own or d.rounds[1]], D.short(d.own or d.rounds[1], env.today)
        local since = c and (c.since or d.took == 0 and c.old ~= "" and c.old:lower() ~= d.title:lower())
            and (" On " .. on .. " it takes the place of " .. c.old .. (c.since and ", which " .. c.since .. " just added." or ".")) or ""
        if d.repeats then
            said[#said + 1] = d.title .. " is the dinner " .. W.every(d) .. " until " .. D.day_month(d.rounds[#d.rounds]) .. (#d.rounds >= W.IN_A_ROW and not D.parse(d.until_day) and " (you are asked before it ends)" or "")
                .. (d.took > 0 and ", in place of " .. d.over or "") .. "." .. since
            said[#said + 1] = W.keeping(d.keep, env)
        elseif c then
            said[#said + 1] = d.title == "" and "No dinner planned for " .. on .. " any more." or "Dinner on " .. on .. ": " .. d.title .. (c.old ~= "" and " instead of " .. c.old or "") .. "."
        end
        for _, iso in ipairs(d.rounds) do
            if old[iso] and old[iso].dish:lower() == d.title:lower() then
                -- Said once, and offered for all of these days.
                old[iso].every, new[#new + 1] = d.repeats and d or nil, old[iso]
                break
            end
        end
    end
    local message = table.concat(said, " ")
    if #weeks == 0 then return { message = message .. " It was planned already." } end
    return W.planned(env, message, weeks, new, start)
end

-- The dinners of `args` when one of them comes back, as a list for plan_rounds, or nil. An undo
-- puts back what was there, whatever it was.
function W.coming_back(env, args)
    if args.expect or args.moved_to then return nil end
    local list, any, monday = {}, false, D.week_start(A.need_date(args.week))
    for i, key in ipairs(W.DAYS) do
        local dish, was, iso = args[key] ~= nil and A.text(args[key]), args["was_" .. key], D.add(monday, i - 1)
        if dish and dish ~= was then
            -- "Every Thursday" counts from this week on, and "every week" from the day of the field.
            local read = FH.capture.by_weeks(dish, monday > env.today and monday or env.today)
            if read and read.any_day then read.date = iso >= env.today and iso or D.add(iso, 7) end
            local d = read and { title = W.eats_out(read.words, env.today) and W.EATING_OUT or read.words, date = read.date, also = read.also, repeats = read.repeats, until_day = read.until_day } or { title = dish, date = iso }
            local mine = d.date == iso
            for _, day in ipairs(d.also or {}) do mine = mine or day == iso end
            local before = was ~= nil and A.text(was) or ""
            d.own, d.was = mine and iso or nil, was
            d.over = read and mine and before ~= "" and before:lower() ~= d.title:lower() and before or nil
            any = any or read ~= nil
            list[#list + 1] = d
        end
    end
    return any and list or nil
end

-- The way to the form for a recipe whose link was typed as the dinner of a day: what the dish is
-- called is asked there, and then it is planned. The message is for a link that was sent only later,
-- when the page has the line back.
function W.ask_name(env, date, text)
    return { message = "For " .. D.short(date, env.today) .. " you gave a link: what is the dish called?",
        offer = { label = "Write down the recipe", op = { op = "dinner_link", date = date, link = text } }, goto_url = W.PATH .. "?week=" .. D.week_start(date) .. "&day=" .. date .. "&write=" .. FH.util.url_encode(FH.util.trim(text)) .. "#week-recipe" }
end

-- Plans a dish whose recipe was just written, and returns the undo and what was there.
function W.plan_new(env, day, name)
    local was = W.dinners(plans_of(env, D.week_start(day)))[day]
    return W.set_dinners(env, { week = D.week_start(day), [W.day_key(day)] = name }).undo, was ~= name and was or nil
end

function W.set_dinners(env, args, instead)
    for i, key in ipairs(not args.expect and not args.moved_to and W.DAYS or {}) do
        local text = type(args[key]) == "string" and args[key] or ""
        if W.link_of(text) and text ~= args["was_" .. key] then
            local date, others, any = D.add(D.week_start(A.need_date(args.week)), i - 1), {}, false
            for k, v in pairs(args) do others[k] = v end
            others[key] = nil
            for _, other in ipairs(W.DAYS) do any = any or others[other] ~= nil and others[other] ~= (others["was_" .. other] or false) or false end
            local ask = W.ask_name(env, date, text)
            if not any then return ask end
            -- The other days are saved first, and nothing of that is lost on the way to the form.
            local out = W.set_dinners(env, others, instead)
            if out.goto_url then return out end
            out.message, out.offer = out.message .. " " .. ask.message, ask.offer
            return out
        end
    end
    -- "No more pizza fridays", in the field of a day.
    for i, key in ipairs(not args.expect and not args.moved_to and W.DAYS or {}) do
        local text = args[key] ~= nil and A.text(args[key])
        local stop = text and text ~= args["was_" .. key] and W.stopping(text)
        if stop then return W.stop_rounds(env, stop, D.add(D.week_start(A.need_date(args.week)), i - 1)) end
    end
    -- "Jonas cooks lentil soup" is lentil soup, and he cooks.
    for _, key in ipairs(W.DAYS) do
        local text = args[key] ~= nil and not args.expect and A.text(args[key]) or ""
        if text ~= "" and text ~= args["was_" .. key] then args[key] = W.who_cooks(text, env.people) end
    end
    -- "No dinner" and "we eat out", in such a field.
    for i, key in ipairs(not args.expect and not args.moved_to and not instead and W.DAYS or {}) do
        local text = args[key] ~= nil and A.text(args[key]) or ""
        if text ~= "" and text ~= args["was_" .. key] then
            local dish, done = W.said_in_field(env, text, D.add(D.week_start(A.need_date(args.week)), i - 1))
            if done then return done end
            args[key] = dish or args[key]
        end
    end
    local rounds = W.coming_back(env, args)
    if rounds then return W.plan_rounds(env, rounds) end
    local w = W.plan_week(env, args)
    local changed = w.changed
    if #changed == 0 then return { message = "Nothing to change: the dinners are saved." } end
    local message = #changed .. " dinners saved."
    if #changed == 1 then
        local dish, old, since = changed[1].dish, changed[1].old, changed[1].since
        local day = D.short(changed[1].iso, env.today)
        message = dish == "" and ("No dinner planned for " .. day .. " any more." .. (since and (" " .. old .. ", which " .. since .. " just added, is gone.") or "")) or
            ("Dinner on " .. day .. ": " .. dish .. ((instead or since) and old ~= "" and (" instead of " .. old) or "")
                .. (since and (", which " .. since .. " just added") or "") .. ".")
    end
    for _, c in ipairs(changed) do
        if c.key == args.moved_to then
            local other = changed[1] == c and changed[2] or changed[1]
            message = c.dish .. " moved to " .. D.short(c.iso, env.today)
                .. (other.dish ~= "" and (", and " .. other.dish .. " to " .. D.short(other.iso, env.today)) or "") .. "."
        end
    end
    -- An undo leads back, not on.
    if type(args.expect) == "table" and next(args.expect) then return { message = #changed == 1 and message or "The dinners are back as they were.", undo = w.undo } end
    local result = W.planned(env, message, { w }, not args.moved_to and changed or nil)
    local later = #changed == 1 and W.later_rounds(env, changed[1], result.undo)
    if later then
        -- First, and with it as much of the rest as a phone has room for.
        local others = result.offer and (result.offer.choices or { result.offer }) or {}
        result.message = result.message .. " " .. changed[1].old .. " stays on the later days."
        result.offer = { choices = { later, others[1], others[2] } }
    end
    return result
end

-- Sets the dinners of one week: see plan_week. With `moved_to`, one of the days, a dinner
-- moves there, and the one of that day comes back in exchange. "Pizza every Friday" in one of
-- them is for the weeks to come as well: see plan_rounds.
A.op("dinners", function(args, env) return W.set_dinners(env, args) end)

-- The recipe that "pasta every Friday" was meant for, on all of these days.
A.op("dinner_every", function(args, env)
    local read = { title = A.text(args.title), over = A.text(args.over), all = true, date = A.need_date(args.date), repeats = args.repeats, until_day = args.until_day, also = {} }
    if read.title == "" or not D.REPEAT_DAYS[read.repeats] then A.fail("That could not be read. Reload the page.") end
    for _, iso in ipairs(type(args.also) == "table" and args.also or {}) do table.insert(read.also, A.need_date(iso)) end
    return W.plan_rounds(env, { read })
end)

function W.day_key(iso)
    return W.DAYS[D.diff(D.week_start(iso), iso) + 1]
end

-- Moves the dinner `dish` from one week to another, in exchange for `there`.
A.op("dinner_move", function(args, env)
    local from, to, dish, there = A.need_date(args.from), A.need_date(args.to), A.text(args.dish), A.text(args.there)
    if D.week_start(from) == D.week_start(to) then A.fail("Choose a day of another week.") end
    local function put(iso, new, was)
        local w = W.plan_week(env, { week = iso, moved_to = true, [W.day_key(iso)] = new, ["was_" .. W.day_key(iso)] = was })
        return #w.changed > 0 and w or A.fail("That is the dinner on both days.")
    end
    local b, a = put(to, dish, there), put(from, there, dish)
    return W.planned(env, dish .. " moved to " .. D.short(to, env.today)
        .. (there ~= "" and (", and " .. there .. " to " .. D.short(from, env.today)) or "") .. ".", from < to and { a, b } or { b, a })
end)

A.op("dinner_link", function(args, env)
    local date, text = A.need_date(args.date), A.text(args.link, 2000)
    if not W.link_of(text) then A.fail("That link could not be read.") end
    return W.ask_name(env, date, text)
end)

-- One dinner from the capture box, "dinner Thursday: lasagne".
function W.plan_dinner(env, date, dish)
    local result = W.set_dinners(env, { week = date, [W.day_key(date)] = dish }, true)
    if not result.undo and not result.goto_url then result.message = "That is the dinner on " .. D.short(date, env.today) .. " already." end
    return result
end

-- ---------------------------------------------------------------------------
-- What the week needs, and what of it is there
-- ---------------------------------------------------------------------------

-- The blocks of the planned recipes, in one read.
local function read_recipes(rows)
    local any, out = {}, {}
    for id in pairs(rows) do any[#any + 1] = "id = " .. U.int(id) end
    if #any == 0 then return out end
    for _, note in ipairs(mah.db.query_notes({ mrql = table.concat(any, " OR "), limit = 100, include_blocks = true }) or {}) do
        out[note.id] = note
    end
    return out
end
W.read_recipes = read_recipes

local function week_of(row)
    return type(row.meta) == "table" and D.week_start(row.meta.week_of) or nil
end

-- What the plan of a week has on record about the list.
local function recorded(w)
    local Q, row = FH.amounts, w.rows[1]
    w.put, w.stays, w.got = Q.index(W.put_on_list(row)), Q.index(W.put_on_list(row, "on_list_stays")), Q.index(W.put_on_list(row, "on_list_bought"))
    w.left = Q.index(W.put_on_list(row, "left_out"))
    return w
end

-- What the dinners of one week need. `rows` are its plans.
--   days     its dinners that are recipes, { iso, gone, name, items }
--   lines    one per ingredient of the days still to come, as W.combine gives them
--   total    { [key] = quantity } of the whole week, and `past` of the days gone by
--   put      what the plan has on record, `stays` and `got` the parts of it that were
--            typed by hand and bought (see the top)
--   left     { [key] = quantity } she unticked, because it was at home that week
--   empty    planned recipes without ingredients, and `other` the dishes that are none
--   away     { iso, dish, trip } of the coming dinners that count for nothing, because everybody is away
local function one_week(env, rows, monday, all_dishes)
    local Q, dinners = FH.amounts, W.dinners(rows)
    local w = { monday = monday, rows = rows, days = {}, empty = {}, other = {}, away = {}, off = all_dishes.away or {} }
    local past, coming, all, told, items = {}, {}, {}, {}, all_dishes.items
    for i = 0, 6 do
        local iso = D.add(monday, i)
        local dish = dinners[iso]
        local key = dish and dish:lower()
        local read, gone = dish and all_dishes.dishes[key], iso < env.today
        -- Nobody shops for a dinner that nobody is there to eat.
        if dish and FH.away.eats_out(all_dishes.away[iso], dish) then
            if not gone then w.away[#w.away + 1] = { iso = iso, dish = dish, trip = all_dishes.away[iso].trip } end
            dish = nil
        end
        if dish then read.cooked = read.cooked or W.cooked(dish, W.had_before(all_dishes.had, iso)) end
        if dish and #items[key] > 0 then
            local day = { iso = iso, gone = gone, name = dish, items = items[key] }
            for _, list in ipairs({ w.days, all, gone and past or coming }) do list[#list + 1] = day end
        end
        if dish and not gone and not told[key] then
            told[key] = true
            if not read.known then w.other[#w.other + 1] = dish end
            for _, recipe in ipairs(read.cooked and read.empty or {}) do
                if not FH.util.contains(w.empty, recipe) then w.empty[#w.empty + 1] = recipe end
            end
        end
    end
    local function quantities(lines)
        local out = {}
        for _, line in ipairs(lines) do out[line.key] = Q.read(line.text) end
        return out
    end
    w.lines, w.past = W.combine(coming), quantities(W.combine(past))
    w.total = quantities(#past > 0 and W.combine(all) or w.lines)
    for key, q in pairs(w.total) do w.total[key] = Q.whole(q) end
    return recorded(w)
end

-- What a week still waits for of a thing: what was put on the list for it and is not
-- bought or eaten, or with `all` also what was never put there. What a dropped dinner left
-- on the list is for whoever needs it, and only counts with `dropped`.
local function wants(w, key, all, dropped)
    local Q = FH.amounts
    local need, had = w.put[key], Q.max(w.past[key], w.got[key])
    if all then need = Q.max(need, w.total[key]) end
    if not dropped then need = Q.least(need, w.total[key]) end
    if not need then return nil end
    if Q.vague(need) then return not had and need or nil end
    return Q.minus(need, had)
end

-- What was put on the list for dinners that are eaten, and is not noted as bought: the basket
-- was not cleared yet. That part of it is gone.
function W.eaten(w, key)
    local Q, part = FH.amounts, FH.amounts.least(w.put[key], w.past[key])
    if not part or not w.got[key] then return part end
    return not Q.vague(part) and Q.minus(part, w.got[key]) or nil
end

-- Every planned week from this one on, and the shopping lists:
--   weeks    { [monday] = one_week }
--   lists    the shopping lists, `open` what is still to buy on them, `basket` what is
--            ticked there and not cleared yet, and `stock` both together. What was for dinners
--            that are eaten is not in the basket any more
--   last     the record of the week before, or nil
--   home     { [key] = true } of what is usually at home
--   dishes   { [lower-case dish] = W.read_dish }, with `empty`, its recipes without ingredients, `unsized`,
--            a recipe that does not say for how many it is, where she does, `sized`, one that is not for as
--            many as are at home, where she does not, and `cooked`, false for what is left of the dinners in `had` or needs no cook
--   items    what each of these dishes needs, by the same name
--   unread   true when the plans could not be read
-- opts.plans are weeks as the caller has them, { [monday] = rows }, opts.recipes the recipes
-- by lower-case name where they are read already, env.ready the set of dishes that are bought from now on, and opts.also names dishes to read besides
-- the planned ones. With opts.shown the lists are those the page has read, and `before` has the
-- plans of the weeks gone by, for what was not had lately.
local function read_weeks(env, opts)
    local Q, now = FH.amounts, D.week_start(env.today)
    local all, rows, ids = { today = env.today, weeks = {}, dishes = {}, items = {}, home = {} }, {}, {}
    local ok, lists = pcall(function() return opts.shown and FH.shopping.all(env) or FH.shopping.lists(env.tax) end)
    all.lists = ok and FH.shopping.active(lists) or {}
    local everyday = FH.shopping.standing(all.lists)
    all.before = {}
    local plans_read = W.read_plans(env.tax, opts.shown and D.add(now, -W.LOOK_BACK) or D.add(now, -7), D.add(now, opts.shown and W.FAR or W.PLANS_AHEAD))
    all.unread = plans_read.err ~= nil
    for _, row in ipairs(by_id(plans_read.items)) do
        local week = week_of(row)
        if week and week < now then
            table.insert(all.before, row)
            if week == D.add(now, -7) and not all.last and not (opts.plans or {})[week] then
                all.last = recorded({ rows = { row } })
                all.last.past = all.last.put
            end
        elseif week and week < D.add(now, W.PLANS_AHEAD) then
            rows[week] = rows[week] or {}
            table.insert(rows[week], row)
        end
    end
    for monday, plans in pairs(opts.plans or {}) do rows[monday] = plans end
    local function dishes()
        local out = {}
        for _, plans in pairs(rows) do
            for _, dish in pairs(W.dinners(plans)) do out[#out + 1] = dish end
        end
        for _, dish in ipairs(opts.also or {}) do out[#out + 1] = dish end
        return out
    end
    local recipes = opts.recipes or W.recipes_named(env.tax, dishes(), plans_read.items)
    W.follow_names(plans_read.items, recipes)
    if opts.shown then all.series = W.series(W.dinners(plans_read.items), env.today) end
    local names = dishes()
    local known = { recipes = recipes, people = env.people, ready = {}, nothing = {} }
    for name in pairs(env.ready or {}) do known.ready[name] = true end
    for _, name in ipairs(everyday and everyday.ready or {}) do known.ready[name:lower()] = true end
    for _, name in ipairs(everyday and everyday.nothing or {}) do known.nothing[name:lower()] = true end
    for _, name in ipairs(names) do
        local read = all.dishes[name:lower()] or W.read_dish(name, known)
        all.dishes[name:lower()] = read
        for _, recipe in ipairs(read.rows) do ids[recipe.id] = true end
    end
    local notes, at_home = read_recipes(ids), W.household(env)
    -- Ingredients that were found for a recipe without any, and are not written into it yet.
    all.filled = {}
    for id, e in pairs(opts.with or {}) do
        if notes[id] and #W.ingredients(notes[id]) == 0 then all.filled[id], notes[id] = notes[id], FH.from_recipes.with_lines(notes[id], e) end
    end
    for key, read in pairs(all.dishes) do
        local items = {}
        read.empty, read.unsized, read.sized = {}, nil, nil
        for _, recipe in ipairs(read.rows) do
            local its, unsized, serves = W.needed(notes[recipe.id], read)
            local name = (recipe.name or ""):lower()
            for _, item in ipairs(its) do items[#items + 1] = item end
            if notes[recipe.id] then items.said = (items.said or "") .. "\n" .. W.said_in(notes[recipe.id]) end
            -- A recipe that is only a name is bought as a dish without one is, or needs nothing.
            if #its == 0 and known.ready[name] then items[#items + 1] = W.in_words(recipe.name)
            elseif #its == 0 and not known.nothing[name] then read.empty[#read.empty + 1] = recipe end
            if unsized then read.unsized = recipe end
            if serves and at_home > 0 and serves ~= at_home then read.sized = { name = recipe.name, serves = serves } end
        end
        for _, thing in ipairs(read.things) do items[#items + 1] = thing end
        all.items[key] = items
    end
    -- And those of the week before, to know what is left of them.
    local around = {}
    for _, row in ipairs(all.before) do around[1 + #around] = row end
    for _, plans in pairs(rows) do for _, row in ipairs(plans) do around[1 + #around] = row end end
    all.had = W.dinners(around)
    all.away = #names > 0 and FH.away.no_dinner(env) or {}
    for monday, plans in pairs(rows) do all.weeks[monday] = one_week(env, plans, monday, all) end
    all.notes = notes

    local open, basket = {}, {}
    for _, list in ipairs(all.lists) do
        for _, item in ipairs(list.open) do open[#open + 1] = item.label end
        for _, item in ipairs(list.ticked) do basket[#basket + 1] = item.label end
    end
    all.open, all.basket, all.stock = Q.index(open, true), Q.index(basket, true), {}
    for _, w in ipairs({ all.weeks[now] or false, all.last }) do
        for key in pairs(w and w.put or {}) do all.basket[key] = Q.used(all.basket[key], W.eaten(w, key)) end
    end
    for _, part in ipairs({ all.open, all.basket }) do
        for key, q in pairs(part) do all.stock[key] = Q.sum(all.stock[key], q) end
    end
    for _, name in ipairs(everyday and everyday.home or {}) do all.home[Q.read(name).key] = true end
    return all
end
W.read_weeks = read_weeks

-- One of these weeks with all the lists have. Besides the fields of one_week and
-- read_weeks:
--   free     { [key] = quantity } still to buy or in the basket, and not meant for another week
--   picked   { [key] = quantity } the part of it that is in the basket for this week
--   others   { [key] = { amount, day, more } } what is, the day of the first dinner for it, and
--            whether there are more of them
local function week_among(all, monday)
    local Q, f, own = FH.amounts, { free = {}, others = {}, picked = {} }, all.weeks[monday]
    for k, v in pairs(all) do f[k] = v end
    for k, v in pairs(own) do f[k] = v end
    for key, there in pairs(all.stock) do
        local left, firm, day, more = there, there, nil, false
        -- One line will do for two dinners as long as it is to buy. What was bought is theirs.
        -- Only "pizza", noted for a dinner of the next days, does for one before that as well: the list
        -- said that it is for both.
        local function without(q, theirs, both)
            if not q or not theirs then return q end
            return (not Q.vague(q) or all.open[key] or both) and Q.minus(q, theirs) or nil
        end
        f.picked[key] = all.basket[key]
        for _, other in ipairs(FH.util.sorted_keys(all.weeks)) do
            -- What was put there for a week is that week's. What nobody put there, because
            -- she typed it herself, goes to the first week that needs it.
            local w = other ~= monday and all.weeks[other]
            local theirs = w and wants(w, key, other < monday and not all.home[key])
            local rest = without(left, theirs, other > monday and other <= D.add(D.week_start(all.today), 7) and w and w.put[key] ~= nil)
            if theirs and other < monday then f.picked[key] = Q.used(f.picked[key], Q.least(f.picked[key], theirs)) end
            if theirs then firm = without(firm, wants(w, key)) end
            if theirs and left and (not rest or rest.label ~= left.label) then
                left = rest
                for _, d in ipairs(w.days) do
                    for _, item in ipairs(not d.gone and d.items or {}) do
                        if Q.read(item).key == key then
                            more = day ~= nil
                            day = day or d.iso
                        end
                    end
                end
                f.others[key] = { day = day, more = more }
            end
        end
        -- An earlier week that needs more now takes nothing of what was put there for this one.
        local mine = Q.least(firm, wants(own, key))
        if mine and not (left and Q.vague(left)) then left = Q.max(left, mine) end
        f.free[key] = left
        if f.others[key] then f.others[key].amount = Q.minus(there, left) or Q.vague(there) and there end
        if f.others[key] and not f.others[key].amount then f.others[key] = nil end
    end
    return f
end
W.week_among = week_among

-- The food of one week, as an op or the Week page sees it: see one_week, read_weeks and
-- week_among for what it holds. `rows` are its plans as they are now, because a query
-- does not see what the op around it has written.
function W.food(env, rows, monday, recipes, also)
    return week_among(read_weeks(env, { plans = { [monday] = rows }, recipes = recipes, also = also }), monday)
end

-- The same for a page that only shows it, read once per render. The week is nil when
-- nothing is planned in it.
local function weeks_shown(env)
    if not env.week_food then
        -- Who may change a dinner is offered other recipes for it.
        env.recipes = env.can_write and all_recipes(env.tax) or nil
        env.week_food = read_weeks(env, { shown = true, recipes = env.recipes and W.by_name(env.recipes) })
    end
    return env.week_food
end
W.weeks_shown = weeks_shown
local function food_shown(env, monday)
    local all = weeks_shown(env)
    all.seen = all.seen or {}
    all.seen[monday] = all.seen[monday] or all.weeks[monday] and week_among(all, monday)
    return all.seen[monday]
end
W.food_shown = food_shown

-- What there is of an ingredient for the days still to come: bought and not used up by
-- the days gone by, and with that what is on the list or in the basket, or was put there. The second
-- value is what is still missing for `line` and has to be bought, or nil.
local function supply(f, line)
    local Q, key = FH.amounts, line.key
    local bought = f.got[key] and Q.minus(f.got[key], f.past[key])
    local waits = f.put[key] and Q.minus(f.put[key], Q.max(f.past[key], f.got[key]))
    local have = Q.sum(bought, Q.max(f.free[key], waits))
    return have, Q.whole(Q.missing(Q.read(line.text), Q.sum(have, f.left[key])))
end
W.supply = supply

-- "2 carrots" twice are "4 carrots". Salt is salt.
function W.multiplied(item, times)
    local Q = FH.amounts
    local q = Q.read(item)
    if not times or #q.parts == 0 then return item end
    local all = q
    for _ = 2, times do all = Q.sum(all, q) end
    return all.label
end

-- The ingredients of a recipe as a dish takes them, `read` being its W.read_dish: twice for "2x lentil
-- soup", and more or less for "lentil soup for 8". Second, whether she says for how many and the recipe
-- does not: then the amounts are as they are written. Third, for how many it is where only the recipe says so.
function W.needed(note, read)
    local items, eaters = note and W.ingredients(note) or {}, note and read.eaters[note.id]
    local serves = eaters and W.servings(note)
    for i, item in ipairs(items) do
        local Q = FH.amounts
        -- "1 onion for the gravy" is bought with the other onion.
        item = item:find("^[%d\194\226]") and item:gsub("%s+for%s+the%s+[^,%d]+$", "") or item
        local q = serves and Q.read(item)
        items[i] = q and (#q.parts > 0 and serves ~= eaters and Q.scaled(q, eaters / serves).label or item) or W.multiplied(item, read.times[note.id])
    end
    return items, eaters ~= nil and not serves and #items > 0, note and #items > 0 and not eaters and not read.times[note.id] and W.servings(note) or nil
end

-- On the page of a recipe that is planned "for 8" today or in the next days: what it takes then.
W.COOKS_AHEAD = 21
function W.planned_for(tax, note, today)
    local plans = W.read_plans(tax, D.week_start(today), D.add(today, W.COOKS_AHEAD))
    local dinners = not plans.err and W.dinners(W.follow_names(plans.items, W.recipes_named(tax, {}, plans.items))) or {}
    for ahead = 0, W.COOKS_AHEAD - 1 do
        local iso = D.add(today, ahead)
        local read = dinners[iso] and W.read_dish(dinners[iso], { recipes = { [tostring(note.name):lower()] = note } })
        local eaters, often = read and read.eaters[note.id], read and read.times[note.id]
        -- What is cooked first is what she reads the recipe for.
        if read and #read.rows > 0 and not eaters and not often then return "" end
        if eaters or often then
            local when, items = ahead == 0 and "Tonight" or "On " .. D.short(iso, today), W.needed(note, read)
            local serves, rows = W.servings(note), {}
            if #items == 0 or eaters and eaters == serves then return "" end
            for i, item in ipairs(items) do rows[i] = "<li>" .. esc(item) .. "</li>" end
            local head = "<p><strong>" .. when .. " it is " .. (eaters and "for " .. eaters or often .. " times") .. "."
            if eaters and not serves then return '<div style="margin:.75rem 0">' .. head .. "</strong> The recipe does not say for how many it is, so its amounts are as written.</p></div>" end
            return '<div style="margin:.75rem 0">' .. head .. "</strong> " .. (serves and "The recipe below is for " .. U.int(serves) .. ". " or "") .. "It takes:</p>"
                .. '<ul style="list-style:disc;padding-left:1.25rem">' .. table.concat(rows) .. "</ul>" .. W.steps_html(note) .. "</div>"
        end
    end
    return ""
end

-- The steps right below the amounts she cooks with: else those of the recipe, for another number, stand
-- between the two.
function W.steps_html(note)
    local out, how = {}, W.recipe_parts(note).how or ""
    -- Read before the loop: the VM of the host loses the text otherwise.
    for line in how:gmatch("[^\n]+") do
        line = FH.util.trim((line:gsub("^%s*#+%s*", ""):gsub("%*%*", "")))
        if line ~= "" then out[#out + 1] = '<p style="margin:.35rem 0">' .. esc(line) .. "</p>" end
    end
    return #out > 0 and '<p style="margin:.75rem 0 0"><strong>How to make it</strong></p>' .. table.concat(out) or ""
end

-- "Potato pancakes does not say for how many it is, so the amounts stay as written."
function W.unsized_text(name) return name .. " does not say for how many it is, so the amounts stay as written." end

local WATER = {}
for word in ("water wasser cold warm lukewarm hot boiling tap ice iced salted"):gmatch("%S+") do WATER[word] = true end
local OIL = {}
for word in ("oil olive sunflower rapeseed canola vegetable neutral cooking extra virgin for frying of a some little \195\182l oliven\195\182l sonnenblumen\195\182l raps\195\182l pflanzen\195\182l brat\195\182l zum braten"):gmatch("%S+") do OIL[word] = true end
local SEASONING = {}
for word in ("salt pepper salz pfeffer sea black white ground freshly fine coarse and und a pinch of some to taste"):gmatch("%S+") do SEASONING[word] = true end

-- What stands dried in the cupboard for months: of these a teaspoon is no reason to go shopping.
W.SPICES = {}
for word in ("cumin turmeric paprika coriander cinnamon nutmeg oregano thyme rosemary marjoram basil sage mint dill parsley cayenne cardamom allspice saffron sumac zaatar za'atar fenugreek "
    .. "caraway aniseed anise curry chilli chili garam masala five spice mixed herbs herbs italian provence clove cloves ginger garlic onion mustard fennel seed seeds powder powdered flakes "
    .. "ground dried smoked sweet hot mild whole black white pepper pepper bay "
    .. "kreuzk\195\188mmel kurkuma paprikapulver zimt muskat currypulver chilipulver chiliflocken kardamom safran k\195\188mmel majoran thymian rosmarin gemahlen gemahlener getrocknet getrockneter"):gmatch("%S+") do W.SPICES[word] = true end
-- Of ginger, garlic and the like a teaspoon may be fresh: only these words say that it is not.
W.DRY = {}
for word in ("powder powdered flakes ground dried seed seeds"):gmatch("%S+") do W.DRY[word] = true end
W.FRESH = {}
for word in ("ginger garlic onion mustard fennel chilli chili mint dill parsley basil sage"):gmatch("%S+") do W.FRESH[word] = true end

local function only_words(text, set)
    local any = false
    for word in text:lower():gmatch("[^%s,&]+") do
        if not set[word] then return false end
        any = true
    end
    return any
end

-- "1/2 tsp cumin", and "1 tsp ground ginger", but not "1 tsp grated ginger".
function W.dry_spice(q)
    for _, p in ipairs(q.parts) do if p.dim ~= "tsp" and p.dim ~= "pinch" then return false end end
    if #q.parts == 0 or q.tail or not only_words(q.name, W.SPICES) then return false end
    local fresh, dry = false, false
    for word in q.name:lower():gmatch("%S+") do fresh, dry = fresh or W.FRESH[word] or false, dry or W.DRY[word] or false end
    return dry or not fresh
end

-- { [key] = true } for what is usually at home.
function W.home_of(env)
    local f = food_shown(env, D.week_start(env.today))
    return f and f.home or {}
end

-- Why nobody has to buy an ingredient, in words, or nil: water, a pinch of salt, a spoon of
-- oil or of a dried spice, and what she left out the last time.
function W.at_home(f, line)
    local q = FH.amounts.read(line.text)
    if only_words(q.name, WATER) then return "from the tap" end
    local oil = only_words(q.name, OIL) and (q.name:lower():find("oil", 1, true) or q.name:find("\195\182l", 1, true))
    if f.home[line.key] or FH.amounts.vague(q) and (oil or only_words(q.name, SEASONING) or W.dry_spice(q)) then return "usually at home" end
end

-- What the dinners of the days from..to still need, as { key, label, q, have }: neither on
-- a list nor bought nor usually at home, and without what the days before `from` lack. With `days`, a set of them, only
-- these are asked about, and it is without what the others up to the last of them lack.
function W.short(f, from, to, days)
    local Q, out, before, range, earlier = FH.amounts, {}, {}, {}, {}
    local function asked(day) return day.iso >= from and (not days or days[day.iso] == true) end
    for _, day in ipairs(f.days) do
        if not day.gone and day.iso <= to then
            before[#before + 1] = not asked(day) and day or nil
            range[#range + 1] = day
        end
    end
    for _, line in ipairs(W.combine(before)) do earlier[line.key] = select(2, supply(f, line)) end
    local needed = {}
    for _, day in ipairs(range) do
        for _, item in ipairs(asked(day) and day.items or {}) do needed[Q.read(item).key] = true end
    end
    for _, line in ipairs(W.combine(range)) do
        local have, missing = supply(f, line)
        missing = missing and Q.minus(missing, earlier[line.key]) or nil
        -- "onions" in the basket or in the kitchen will do. On the list it does not say how many
        -- to buy: that line gets the amount.
        local free = f.free[line.key]
        local there = not f.open[line.key] and (have and #have.parts == 0 or free and #free.parts == 0)
        if needed[line.key] and missing and not there and not W.at_home(f, line) then
            out[#out + 1] = { key = line.key, label = missing.label, q = missing, have = have }
        end
    end
    return out
end

local function record(quantities)
    local out = {}
    for _, key in ipairs(FH.util.sorted_keys(quantities)) do out[#out + 1] = (quantities[key].label:gsub(";", ",")) end
    return #out > 0 and table.concat(out, "; ") or A.NONE
end

local function keep_record(row, f)
    if type(row.meta) ~= "table" then row.meta = {} end
    return A.set_meta("note", row, { on_list = record(f.put), on_list_stays = record(f.stays), on_list_bought = record(f.got), left_out = record(f.left) })
end
W.keep_record = keep_record

-- What was put on the list, or bought, for a dinner that is not planned any more goes to
-- the weeks that lack it, and what she left out for one is at home: nobody shops twice for a postponed dinner. Those in the set
-- `first` come first, because the dinner went there. Changes the records in all.weeks,
-- and returns the set of those weeks.
function W.hand_on(all, first)
    local Q, touched, mondays = FH.amounts, {}, FH.util.sorted_keys(all.weeks)
    table.sort(mondays, function(a, b)
        if (first[a] ~= nil) ~= (first[b] ~= nil) then return first[a] ~= nil end
        return a < b
    end)
    for _, from in ipairs(mondays) do
        local a = all.weeks[from]
        for _, key in ipairs(FH.util.sorted_keys(a.put)) do
            local kept = Q.max(a.total[key], a.stays[key])
            for _, to in ipairs(mondays) do
                local b = all.weeks[to]
                local over = Q.beyond(a.put[key], kept)
                local bought = Q.least(over, a.got[key] and Q.beyond(a.got[key], kept))
                -- What she has taken off the list herself is not there for anybody.
                local open = over and (bought and Q.beyond(over, bought) or not bought and over) or nil
                -- What is still to buy waits for a dinner of these days: "Pizza every Friday" has one in
                -- three weeks, too. Nor does she buy today for one that was put off for so long.
                if to > from and (not first[to] or to > D.add(from, 7)) then open = nil end
                open = Q.least(open, all.stock[key])
                local had = Q.max(b.past[key], b.got[key])
                local lack = to ~= from and b.total[key] and Q.missing(b.total[key], Q.sum(Q.max(b.put[key], had), b.left[key]))
                local have = Q.sum(bought, open)
                local take = lack and have and (Q.vague(lack) and have or Q.least(have, lack))
                if take then
                    local mine = Q.least(bought, take)
                    b.put[key] = Q.sum(Q.max(b.put[key], had), take)
                    a.put[key] = Q.beyond(a.put[key], take)
                    if mine then b.got[key], a.got[key] = Q.sum(had, mine), Q.beyond(a.got[key], mine) end
                    touched[from], touched[to] = true, true
                end
            end
        end
    end
    return touched
end

-- After the plans of some weeks were written: the food of all weeks, and the ops that take
-- back what hand_on changed. That of the weeks themselves goes along with their own undo.
function W.settle(env, weeks)
    local plans, also, mine, undo = {}, {}, {}, {}
    for _, w in ipairs(weeks) do
        plans[w.monday], mine[w.monday] = w.rows, w
        for _, dish in ipairs(w.dropped) do also[#also + 1] = dish end
    end
    local all = read_weeks(env, { plans = plans, also = also })
    for _, monday in ipairs(FH.util.sorted_keys(W.hand_on(all, mine))) do
        local row, was, now = all.weeks[monday].rows[1], {}, {}
        for _, key in ipairs(W.RECORD) do was[key] = row.meta[key] end
        local op = keep_record(row, all.weeks[monday])
        for _, key in ipairs(W.RECORD) do now[key] = row.meta[key] end
        if mine[monday] then mine[monday].undo.record = { was = was, now = now } else undo[#undo + 1] = op end
    end
    return all, undo
end

-- The part of a thing that no change of a dinner takes off the list.
local function keeps(f, key)
    return FH.amounts.max(f.total[key], FH.amounts.max(f.stays[key], f.got[key]))
end

-- What stands on the list for dinners that are not planned any more, as changes for
-- FH.shopping.change with { key, text } besides. Only what the plan put there: a part
-- that somebody typed, or that another dish needs, stays. So does what the dinners of another
-- week wait for: "garlic" is one line for two of them.
function W.leftover(f)
    local Q, out, done = FH.amounts, {}, {}
    -- "Pizza every Friday" is no reason to keep this week's mozzarella: only the week after counts.
    local function later(key)
        for monday, w in pairs(f.weeks) do if monday > D.add(f.monday, 7) and wants(w, key, not w.left[key] and not f.home[key]) then return true end end
        return false
    end
    local function spare(key)
        local put, theirs = f.put[key], nil
        -- Also what they need and nobody put there: the Shopping page names them for it (for_dinner).
        for monday, w in pairs(f.weeks) do theirs = Q.sum(theirs, monday ~= f.monday and wants(w, key, not w.left[key] and not f.home[key] and monday <= D.add(f.monday, 7)) or nil) end
        if not put or not theirs or not f.stock[key] then return put end
        return not Q.vague(theirs) and not Q.vague(f.stock[key]) and Q.least(put, Q.minus(f.stock[key], theirs)) or nil
    end
    -- Two tins and 400 ml of coconut milk are two lines: what stays and stands on the other one is
    -- not written on this one.
    local function stays(line, at)
        local keep, more = keeps(f, line.key), nil
        for _, list in ipairs(keep and f.lists or {}) do
            for _, item in ipairs(list.open) do
                local q = Q.read(item.label)
                if q.key == line.key and not (item.id == at.item and list.id == at.list) then more = Q.sum(more, q) end
            end
        end
        if not more or #line.parts == 0 or Q.alike(line, keep) or not Q.alike(more, keep) then return keep end
        return nil
    end
    for _, list in ipairs(f.lists) do
        for _, item in ipairs(list.open) do
            local line = Q.read(item.label)
            local put = not done[line.key] and spare(line.key)
            local to, text
            if put then to, text = Q.lower(line, put, stays(line, { item = item.id, list = list.id })) end
            -- Garlic is bought by the bulb: one clove less is no news.
            if to and to ~= "" and line.label:find("clove", 1, true) then to = nil end
            if to then
                done[line.key] = true
                out[#out + 1] = { list = list.id, item = item.id, to = to, key = line.key, text = text, later = later(line.key) }
            end
        end
    end
    return out
end

local function texts(changes)
    local out, keys = {}, {}
    for i, c in ipairs(changes) do out[i], keys[i] = c.text, c.key end
    return out, keys
end

-- Short, because on a phone the message lies over the days she plans.
local function lacking(n) return n .. " ingredients missing" end

-- Up to three are named, as they will stand on the list: "1 onion and milk". Nil for more, or
-- for none.
-- What is on the list for another dinner, or was bought for it, is no lie: of that it is not
-- enough, and of what stands there without an amount, how much it is. `lead` stands in front:
-- "Friday to Sunday, not on the list: rice."
W.NAMED = 3
local function named(short, lead, when)
    local none, more, bare, out = {}, {}, {}, {}
    if #short == 0 or #short > W.NAMED then return nil end
    for _, need in ipairs(short) do
        local into = not need.have and none or #need.have.parts == 0 and bare or more
        into[#into + 1] = A.brief(FH.amounts.for_shop(need.label))
    end
    local function say(words, things, after)
        if #things == 0 then return end
        out[#out + 1] = (#out == 0 and lead and (lead .. ", " .. words:gsub("^%u", string.lower)) or words) .. (#out == 0 and when or "")
            .. ": " .. FH.shopping.names(things) .. (after or "") .. "."
    end
    say("Not on the list", none)
    say("On the list without the amount", bare)
    say("Not enough yet", more, " more")
    return table.concat(out, " ")
end

-- "Put fish fingers on the list" for a dish that is bought as it is, as a label and its op,
-- or nil where there is nothing to buy.
function W.buy_offer(env, monday, dish)
    local things = W.things(dish, env.people)
    if #things == 0 or not FH.shopping.host_ok() then return nil end
    for i, thing in ipairs(things) do things[i] = W.in_words(thing) end
    return { label = "Put " .. FH.shopping.names(things) .. " on the list", op = { op = "dish_buy", week = monday, dish = dish } }
end

-- More of them than the message names are looked through first: some are at home.
function W.look_through(monday, label, op, all)
    return { choices = { { label = all or "Look through them", op = { op = "dinner_page", week = monday, shop = true } }, { label = label, op = op } } }
end

-- After a dinner was planned: what is missing for it can go on the list. After one was
-- changed: what only the old dish needed can leave the list. A dish that is no recipe has
-- no ingredients: it may be meant for one, is bought as it is, or needs nothing. The box has room for one button; the page
-- keeps saying the rest.
function W.offer_next(result, env, all, w)
    local f, monday = week_among(all, w.monday), w.monday
    local function keys_of(dishes)
        local out = {}
        for _, dish in ipairs(dishes) do
            for _, item in ipairs(f.items[dish:lower()] or {}) do out[FH.amounts.read(item).key] = true end
        end
        return out
    end
    local planned_now, one = {}, #w.changed == 1 and w.changed[1].dish ~= "" and w.changed[1] or nil
    for _, c in ipairs(w.changed) do planned_now[#planned_now + 1] = c.dish ~= "" and c.dish or nil end
    if one and not FH.core.carrier_id(env.tax, "recipe") then one = nil end
    local read = one and f.dishes[one.dish:lower()]
    local near = one and (#read.things > 0 or not read.known and read.cooked) and W.meant(one.dish, read, all_recipes(env.tax)) or {}
    if #near > 0 and one.every then
        local names, every = {}, one.every
        result.offer = { choices = {} }
        for i = 1, math.min(#near, W.NAMED) do
            names[i] = near[i].name
            result.offer.choices[i] = { label = #near == 1 and "Use that recipe" or near[i].name,
                op = { op = "dinner_every", title = near[i].dish, over = one.dish, date = every.date, also = every.also, repeats = every.repeats, until_day = every.until_day } }
        end
        result.message = result.message .. (#near == 1 and " Did you mean " .. names[1] .. "?" or " There are recipes like it: " .. FH.shopping.names(names) .. ".")
        return
    elseif #near == 1 then
        result.message = result.message .. " Did you mean " .. near[1].name .. "?"
        result.offer = { choices = { { label = "Use that recipe", op = { op = "dinners", week = monday, [one.key] = near[1].dish } },
            not read.known and { label = "Write it down", op = { op = "dinner_page", week = monday, write = one.dish } } or nil } }
        return
    elseif #near > 1 then
        local names = {}
        for i, to in ipairs(near) do names[i] = to.name end
        result.message = result.message .. " There are recipes like it: " .. FH.shopping.names(names) .. "."
        result.offer = { label = "Choose", op = { op = "dinner_page", week = monday } }
        return
    end
    -- A recipe that is only a name, a link or a photo has no ingredients either.
    local empty, only = one and read.cooked and read.empty[1] or nil, one
    if one and not empty and (read.known or not read.cooked) then one = nil end
    local of_old, of_new, mine = keys_of(w.dropped), keys_of(planned_now), {}
    for _, c in ipairs(W.leftover(f)) do
        if of_old[c.key] then mine[#mine + 1] = c end
    end
    if #mine > 0 then
        local out, keys = texts(mine)
        result.message = result.message .. " Still on the shopping list: " .. FH.shopping.names(out) .. "."
        result.offer = { label = #mine == 1 and "Take it off" or "Take them off", op = { op = "week_take_off", week = monday, keys = keys } }
    end
    local assumed = W.assumed(f, of_new)
    -- The button adds what the whole week lacks, so that it can wait for the last dish.
    local from, to = monday > env.today and monday or env.today, D.add(monday, 6)
    local short, new, others = W.short(f, from, to), false, false
    for _, need in ipairs(short) do
        if of_new[need.key] then new = true else others = true end
    end
    -- Whoever says what is for dinner tonight shops for tonight, and for the others if she likes.
    local is_tonight = #w.changed == 1 and w.changed[1].iso == env.today and new
    local tonight = is_tonight and W.short(f, env.today, env.today) or {}
    if is_tonight and #tonight == 0 and FH.shopping.host_ok() then
        local which = named(short, nil, " for the other dinners of this week")
        result.message = result.message .. " Nothing is missing for tonight. " .. (which or lacking(#short) .. " for the other dinners of this week.")
        local add = { op = "week_add", from = from, to = to }
        result.offer = which and { label = #short == 1 and "Add it" or "Add all " .. #short, op = add } or W.look_through(monday, "Add all " .. #short, add)
    elseif (others or #tonight < #short) and #tonight > 0 and FH.shopping.host_ok() then
        local which = named(tonight, nil, " for tonight")
        -- Tonight's takes what was there for a later one: the page says the same two numbers.
        result.message = result.message .. " " .. (which or lacking(#tonight) .. " for tonight.")
            .. (#short > #tonight and " " .. (#short - #tonight) .. " more for the other dinners of this week." or "")
        result.offer = not which and W.look_through(monday, "Add those for tonight", { op = "week_add", from = env.today, to = env.today }, "Look through the week's") or { choices = { { label = "Add ingredients", op = { op = "week_add", from = env.today, to = env.today } },
            { label = "Add all of this week", op = { op = "week_add", from = from, to = to } } } }
    elseif new and FH.shopping.host_ok() then
        local when = others and " this week" or ""
        local which = named(short, nil, when)
        result.message = result.message .. " " .. (which or lacking(#short) .. when .. ".")
        local add = { op = "week_add", from = from, to = to }
        result.offer = which and { label = others and "Add all " .. #short or "Add ingredients", op = add } or W.look_through(monday, "Add all " .. #short, add)
    end
    if assumed and next(of_new) then result.message = result.message .. " Usually at home: " .. assumed .. "." end
    if empty then
        result.message = result.message .. (#read.rows == 1 and #read.things == 0 and " No ingredients yet." or " " .. empty.name .. " has no ingredients yet.")
    end
    if one and not new and not result.offer then
        local dish = empty and empty.name or one.dish
        local buy = W.buy_offer(env, monday, dish)
        -- Two at the most: the message stands over the next days. The page has all of them below the plan.
        local choices = { not buy and { label = "Needs nothing", op = { op = "dish_nothing", dish = dish } } or nil }
        if buy then table.insert(choices, 1, { label = "Put it on the list", op = buy.op }) end
        if empty then
            table.insert(choices, 1, { label = "Add them", op = { op = "dinner_page", week = monday, change = empty.id } })
        else
            result.message = result.message .. " No recipe yet."
            table.insert(choices, buy and 2 or 1, { label = "Write it down", op = { op = "dinner_page", week = monday, write = dish } })
        end
        result.offer = { choices = choices }
    end
    if one and not empty and not new and #mine > 0 then
        result.message = result.message .. " No recipe yet."
        result.offer = { choices = { result.offer, { label = "Write it down", op = { op = "dinner_page", week = monday, write = one.dish } } } }
    end
    if only and not only.every and read.sized and w.monday == D.week_start(only.iso) then
        result.message = result.message .. " " .. W.sized_text(read)
        local choices = result.offer and (result.offer.choices or { result.offer }) or {}
        choices[#choices + 1] = W.for_us(env, monday, only.key, only.dish)
        result.offer = { choices = choices }
    end
end

-- After the recipe `name` was written down for a dinner of a week. The button adds what the others
-- lack as well, and says so; how much that is in all, no query can see yet.
function W.add_offer(env, week, name)
    if not FH.shopping.host_ok() then return nil end
    local monday = D.week_start(week)
    local from, to, rows = monday > env.today and monday or env.today, D.add(monday, 6), plans_of(env, monday)
    local f, own, others = W.food(env, rows, monday), {}, false
    for _, day in ipairs(f.days) do
        local its = #W.read_dish(day.name, { recipes = { [name:lower()] = { name = name } } }).rows > 0
        for _, item in ipairs(its and day.items or {}) do own[FH.amounts.read(item).key] = true end
    end
    for _, need in ipairs(W.short(f, from, to)) do others = others or not own[need.key] end
    return W.look_through(monday, others and (monday > env.today and "Add all of that week" or "Add all of this week") or "Add ingredients", { op = "week_add", from = from, to = to })
end

-- Gives the dinners of a week that are `was` another name, and returns the undo.
function W.name_dinner(env, week, was, name)
    local args, any = { week = week }, false
    for iso, dish in pairs(W.dinners(plans_of(env, D.week_start(week)))) do
        if dish == was then
            args[W.day_key(iso)] = name
            args["was_" .. W.day_key(iso)] = was
            any = true
        end
    end
    return any and W.set_dinners(env, args).undo or nil
end

-- "Raclette" that the plan put on the list by its name, as a change that takes it off: now there is a
-- recipe for it. Nil where another thing or another week is meant with it as well.
function W.stand_in(env, week, name)
    local monday = D.week_start(type(week) == "string" and D.parse(week) and week >= env.today and week or env.today)
    local rows, things = plans_of(env, monday), W.things(name, env.people)
    if not rows[1] or #things ~= 1 or not FH.shopping.host_ok() then return nil end
    local f, key = W.food(env, rows, monday), FH.amounts.read(W.in_words(things[1])).key
    if not f.put[key] then return nil end
    for other, w in pairs(f.weeks) do
        for _, day in ipairs(w.days) do
            for _, item in ipairs(day.gone and {} or day.items) do
                if FH.amounts.read(item).key == key and (other ~= monday or W.for_people(day.name):lower() ~= name:lower()) then return nil end
            end
        end
    end
    for _, list in ipairs(f.lists) do
        for _, item in ipairs(list.open) do
            if FH.amounts.read(item.label).key == key then return { list = list.id, item = item.id, to = "", label = item.label } end
        end
    end
    return nil
end

-- After the recipe of a planned dish was written down, its ingredients are next. What is
-- missing is only counted when she presses: a query does not see the new recipe yet.
function W.offer_saved(env, week, name, id)
    local monday = D.week_start(type(week) == "string" and D.parse(week) and week >= env.today and week or env.today)
    local from, to = monday > env.today and monday or env.today, D.add(monday, 6)
    for iso, dish in pairs(W.dinners(plans_of(env, monday))) do
        if iso >= from and iso <= to and #W.read_dish(dish, { recipes = { [name:lower()] = { name = name } } }).rows > 0 then
            return W.add_offer(env, monday, name)
        end
    end
    return { label = "Plan it", op = { op = "dinner_page", week = monday, recipe = id } }
end

-- ---------------------------------------------------------------------------
-- Ops of the page
-- ---------------------------------------------------------------------------

-- Puts the ticked ingredients on the list: as much of each as is missing. The week's
-- plan keeps what it has now, so that nothing is offered again once it was bought. What
-- she unticked of the `shown` ones is at home, and stays unticked the next time; where a
-- part of it is on the list, that part will do for this week.
-- Of what she left out, the tick adds what the list does not have: 3 onions are needed, she had 2
-- of them after all, and 1 is on the list. nil where all of it is to be added.
function W.once_more(f, line)
    local listed = f.left[line.key] and FH.amounts.least(f.free[line.key], f.open[line.key])
    return listed and FH.amounts.missing(FH.amounts.read(line.text), listed) or nil
end

A.op("week_shop", function(args, env)
    local Q, items = FH.amounts, {}
    for _, v in ipairs(type(args.items) == "table" and args.items or {}) do
        local text = A.text(v, 300)
        if text ~= "" and #items < 200 then items[#items + 1] = text end
    end
    if args.plan == nil then
        if #items == 0 then A.fail("Nothing is ticked, so nothing was added.") end
        return FH.shopping.add(env, items)
    end

    local monday = D.week_start(A.entry("note", args.plan, "week_plan", env.tax).meta.week_of)
    if not monday then A.fail("That plan has lost its week. Reload the page.") end
    local rows = plans_of(env, monday)
    -- Dinners without a recipe, ticked among the ingredients: from now on each is its own ingredient.
    local by_name = {}
    for _, dish in ipairs(type(args.dishes) == "table" and args.dishes or {}) do
        dish = W.for_people(A.text(dish, 300))
        if dish ~= "" and #by_name < 7 then by_name[#by_name + 1] = dish end
    end
    env.ready = {}
    for _, dish in ipairs(by_name) do env.ready[dish:lower()] = true end
    local f, asked, add, there = W.food(env, rows, monday), {}, {}, {}
    for _, day in ipairs(f.days or {}) do
        for _, item in ipairs(not day.gone and env.ready[W.for_people(day.name):lower()] and day.items or {}) do items[#items + 1] = item end
    end
    local shown, at_home, needed, settled = {}, {}, {}, false
    for _, item in ipairs(items) do asked[Q.read(item).key] = item end
    for _, key in ipairs(type(args.shown) == "table" and args.shown or {}) do shown[tostring(key)] = true end
    for _, line in ipairs(f.lines) do
        local key, free = line.key, f.free[line.key]
        local listed = Q.least(free, f.open[key])
        local _, missing = supply(f, line)
        local need = Q.read(line.text)
        local declined = missing and shown[key] and not asked[key] and not W.at_home(f, line)
        if asked[key] and not missing and listed and not Q.missing(need, listed) then
            there[#there + 1] = listed.label
        elseif asked[key] then
            add[#add + 1] = (missing or W.once_more(f, line) or Q.whole(need)).label
        end
        if asked[key] and f.home[key] then needed[key] = true end
        -- What there is will do, or it is in the fridge today. That says nothing about the next
        -- time, so she is told and asked, also when a part of it is on the list.
        if declined then
            f.left[key], settled = Q.sum(f.left[key], missing), true
            at_home[#at_home + 1] = need.plain
        end
        if asked[key] then f.left[key] = nil end
        if asked[key] or not missing and not f.left[key] then
            if not f.put[key] then f.stays[key] = free end
            f.put[key] = Q.max(f.put[key], f.total[key])
        end
        asked[key] = nil
    end
    -- Somebody has changed the dinners since the page was drawn: she gets what she ticked.
    for _, item in ipairs(items) do
        if asked[Q.read(item).key] then add[#add + 1] = Q.whole(Q.read(item)).label end
    end
    if #items == 0 and not settled then A.fail("Nothing is ticked, so nothing was added.") end
    local out = #add > 0 and FH.shopping.add(env, add, { sum = true })
        or { message = #there > 0 and ("Already on the shopping list: " .. FH.shopping.names(there) .. ".") or "Nothing was added." }
    if #at_home > 0 then
        out.message = out.message .. " Left out this time: " .. FH.shopping.names(at_home) .. "."
        local always = W.always_offer(at_home)
        out.offer = out.offer and { choices = { always.label and always or always.choices[1], unpack(out.offer.choices or { out.offer }) } } or always
    end
    out.undo = { op = "undo_all", ops = { keep_record(rows[1], f), out.undo } }
    if next(needed) then table.insert(out.undo.ops, FH.shopping.keep_at_home(env, {}, needed, by_name))
    elseif #by_name > 0 then table.insert(out.undo.ops, FH.shopping.mark_dish(env, by_name)) end
    return out
end)

-- Of two or three things each has a button: the onions were for this week, and the parmesan is always there.
function W.always_offer(names)
    if #names > 3 then return { label = "Usually at home", op = { op = "at_home", names = names } } end
    local choices = {}
    for i, name in ipairs(names) do
        local rest = {}
        for _, other in ipairs(names) do rest[#rest + 1] = other ~= name and other or nil end
        choices[i] = { label = #names == 1 and "Usually at home" or "Usually at home: " .. FH.amounts.read(name).plain, op = { op = "at_home", names = { name }, rest = #rest > 0 and rest or nil } }
    end
    return #choices == 1 and choices[1] or { choices = choices }
end

-- What is always in the cupboard, and stays unticked from now on.
A.op("at_home", function(args, env)
    local names = {}
    for _, v in ipairs(type(args.names) == "table" and args.names or {}) do
        local name = A.text(v, 120)
        if name ~= "" and #names < 50 then names[#names + 1] = name end
    end
    if #names == 0 then A.fail("Nothing was chosen.") end
    local rest = {}
    for _, v in ipairs(type(args.rest) == "table" and args.rest or {}) do if #rest < 3 and A.text(v, 120) ~= "" then rest[#rest + 1] = A.text(v, 120) end end
    return { offer = #rest > 0 and W.always_offer(rest) or nil, message = "Usually at home from now on: " .. FH.shopping.names(names) .. ". Tick it among the ingredients when it is used up.",
        undo = FH.shopping.keep_at_home(env, names, {}) }
end)

-- What she once said is always there, among the ingredients that these keys need: named, or
-- she finds out at the stove. Salt and water go without saying.
function W.assumed(f, keys)
    local out = {}
    for _, line in ipairs(f.lines) do
        local have, missing = supply(f, line)
        if f.home[line.key] and missing and not have and (not keys or keys[line.key]) then out[#out + 1] = FH.amounts.read(line.text).plain end
    end
    return #out > 0 and #out <= W.NAMED and FH.shopping.names(out) or #out > 0 and (#out .. " things") or nil
end

-- What the dinners from..to of a week still lack, or of that only the keys of the set `only`, noted as
-- put on the list. `days` as in W.short.
function W.take_missing(f, from, to, only, days)
    local Q, labels = FH.amounts, {}
    for _, need in ipairs(W.short(f, from, to, days)) do
        local key = need.key
        if not only or only[key] then
            labels[#labels + 1] = need.label
            if not f.put[key] then f.stays[key] = f.free[key] end
            f.put[key] = Q.sum(Q.sum(f.past[key], need.have), need.q)
        end
    end
    return labels
end

-- Puts it there. Nil when it is nothing. Looked through, `keys` are what stayed ticked of `shown`:
-- the others are at home this time, and what was not shown to her stays missing.
local function add_missing(env, rows, f, from, to, shown, keys, days)
    local ticked, at_home, seen = nil, {}, {}
    if type(shown) == "table" then
        ticked = {}
        for _, key in ipairs(type(keys) == "table" and keys or {}) do ticked[tostring(key)] = true end
        for _, key in ipairs(shown) do seen[tostring(key)] = true end
        for _, need in ipairs(W.short(f, from, to, days)) do
            if seen[need.key] and not ticked[need.key] then
                f.left[need.key] = FH.amounts.sum(f.left[need.key], need.q)
                at_home[#at_home + 1] = FH.amounts.read(need.label).plain
            end
        end
    end
    local labels = W.take_missing(f, from, to, ticked, days)
    if #labels + #at_home == 0 then return nil end
    local out = #labels > 0 and FH.shopping.add(env, labels, { sum = true }) or { message = "Nothing was added." }
    if #at_home > 0 then
        out.message = out.message .. " Left out this time: " .. FH.shopping.names(at_home) .. "."
        out.offer = W.always_offer(at_home)
    end
    out.undo = { op = "undo_all", ops = { keep_record(rows[1], f), out.undo } }
    return out
end

-- args.from and args.to, or args.days, single ones of a week.
A.op("week_add", function(args, env)
    local from, to, days = args.from, args.to, nil
    if type(args.days) == "table" then
        from, to, days = nil, nil, {}
        for i, iso in ipairs(args.days) do
            iso = i <= 7 and A.need_date(iso) or A.fail("Those are too many days.")
            from, to, days[iso] = not (from and from <= iso) and iso or from, not (to and to >= iso) and iso or to, true
        end
    end
    from, to = A.need_date(from), A.need_date(to)
    local monday = D.week_start(from)
    if days and D.week_start(to) ~= monday then A.fail("Those days are not in one week.") end
    local rows = plans_of(env, monday)
    if not rows[1] then A.fail("Those dinners are not planned any more. Reload the page.") end
    return add_missing(env, rows, W.food(env, rows, monday), from, to, args.shown, args.keys, days) or A.fail("Nothing is missing any more. Somebody was faster.")
end)

-- The days of this week and the next on which a recipe is what is for dinner: "Thu 24 Dec and Tue 29 Dec",
-- and the Monday of the first. nil without one.
function W.planned_on(env, id)
    local days, first = {}, nil
    for _, monday in ipairs({ D.week_start(env.today), D.add(D.week_start(env.today), 7) }) do
        local f = food_shown(env, monday)
        for _, day in ipairs(f and f.days or {}) do
            for _, recipe in ipairs(not day.gone and f.dishes[day.name:lower()].rows or {}) do
                if recipe.id == id and days[#days] ~= D.short(day.iso, env.today) then days[#days + 1], first = D.short(day.iso, env.today), first or monday end
            end
        end
    end
    if #days == 0 then return nil end
    return FH.shopping.names(days), first
end

-- Dishes that are bought ready made: from now on each is its own ingredient, this week and
-- whenever it is planned again. One, or `dishes`, { week, dish }, which go on the list together.
A.op("dish_buy", function(args, env)
    local wanted, plans, mondays, names = type(args.dishes) == "table" and args.dishes or { args }, {}, {}, {}
    if #wanted == 0 or #wanted > 14 then A.fail("That could not be read. Reload the page.") end
    env.ready = {}
    for i, one in ipairs(wanted) do
        if type(one) ~= "table" then A.fail("That could not be read. Reload the page.") end
        local monday = D.week_start(A.need_date(one.week))
        names[i] = W.for_people(A.text(one.dish))
        env.ready[names[i]:lower()] = true
        if not plans[monday] then plans[monday], mondays[#mondays + 1] = plans_of(env, monday), monday end
    end
    local all, there, labels, undo, seen = read_weeks(env, { plans = plans }), {}, {}, { op = "undo_all", ops = {} }, {}
    table.sort(mondays)
    for _, monday in ipairs(mondays) do
        local f, only = all.weeks[monday] and plans[monday][1] and week_among(all, monday), {}
        for _, day in ipairs(f and f.days or {}) do
            local bought = {}
            for _, item in ipairs(not day.gone and env.ready[W.for_people(day.name):lower()] and day.items or {}) do bought[#bought + 1] = item end
            for _, recipe in ipairs(not day.gone and f.dishes[day.name:lower()].rows or {}) do
                if #W.ingredients(f.notes[recipe.id] or {}) > 0 then
                    if env.ready[W.for_people(day.name):lower()] then A.fail("There is a recipe for it now. Reload the page.") end
                elseif env.ready[(recipe.name or ""):lower()] then
                    bought[#bought + 1] = W.in_words(recipe.name)
                end
            end
            for _, item in ipairs(bought) do only[FH.amounts.read(item).key], there[#there + 1] = true, item end
        end
        local more = next(only) and W.take_missing(f, monday > env.today and monday or env.today, D.add(monday, 6), only) or {}
        -- One line will do for the pizza of both weeks.
        for _, label in ipairs(more) do
            if not seen[label:lower()] then labels[#labels + 1], seen[label:lower()] = label, true end
        end
        if #more > 0 then undo.ops[#undo.ops + 1] = keep_record(plans[monday][1], f) end
    end
    if #there == 0 then A.fail((#wanted == 1 and "That dinner is" or "Those dinners are") .. " not planned any more. Reload the page.") end
    local out = #labels > 0 and FH.shopping.add(env, labels, { sum = true }) or { message = "That is on the shopping list already: " .. there[1] .. "." }
    undo.ops[#undo.ops + 1] = out.undo
    undo.ops[#undo.ops + 1] = FH.shopping.mark_dish(env, names)
    out.undo = undo
    return out
end)

-- "Fondue" that Jonas sees to: nobody is asked for a recipe or for something to buy, now and
-- whenever it is planned again.
A.op("dish_nothing", function(args, env)
    local dish = W.for_people(A.text(args.dish))
    if dish == "" then A.fail("Which dinner needs nothing?") end
    return { message = dish .. " needs nothing, from now on.", undo = FH.shopping.mark_dish(env, { dish }, true) }
end)

-- Takes off the list what the dinners do not need any more, or with `leave` notes that
-- it stays there. `keys` are the things she was shown.
-- `weeks` are several of these, in one go: the list is written once. From the form with a tick for each
-- come `shown` and `picks`, "2026-12-21 onion": what is not ticked stays on the list.
A.op("week_take_off", function(args, env)
    local mine, back, taken, picked, held = {}, {}, {}, {}, 0
    if type(args.shown) == "table" then
        local weeks, at = {}, {}
        for _, pick in ipairs(type(args.picks) == "table" and args.picks or {}) do picked[tostring(pick)] = true end
        for _, one in ipairs(args.shown) do
            local week, key = tostring(one):match("^(%d%d%d%d%-%d%d%-%d%d) (.+)$")
            if week and not at[week] then
                at[week] = { week = week, keys = {} }
                weeks[#weeks + 1] = at[week]
            end
            if week then table.insert(at[week].keys, key) end
        end
        args = { weeks = weeks, ticks = true }
    end
    for n, one in ipairs(type(args.weeks) == "table" and args.weeks or { args }) do
        if type(one) ~= "table" or n > 12 then break end
        local monday, shown, any = D.week_start(A.need_date(one.week)), {}, false
        local rows = plans_of(env, monday)
        local f = W.food(env, rows, monday)
        for _, key in ipairs(type(one.keys) == "table" and one.keys or {}) do shown[tostring(key)] = true end
        for _, c in ipairs(W.leftover(f)) do
            -- What is left of one line for two weeks is asked about again.
            local line = c.list .. "/" .. c.item
            if shown[c.key] and not taken[line] then
                local stays = args.leave == true or args.ticks and not picked[monday .. " " .. c.key]
                any, taken[line] = true, true
                if stays and args.ticks then held = held + 1 else mine[#mine + 1] = c end
                if stays then
                    f.stays[c.key] = f.put[c.key]
                else
                    f.put[c.key] = keeps(f, c.key)
                end
            end
        end
        if any then back[#back + 1] = keep_record(rows[1], f) end
    end
    if #mine + held == 0 then A.fail("That is off the list already, or a dinner needs it again.") end
    if args.leave == true or #mine == 0 then
        return { message = #mine + held == 1 and "It stays on the list." or "They stay on the list.", undo = #back == 1 and back[1] or { op = "undo_all", ops = back } }
    end
    for _, op in ipairs(FH.shopping.change(env, mine)) do back[#back + 1] = op end
    return { message = "Off the list: " .. FH.shopping.names((texts(mine))) .. "." .. (held > 0 and " The rest stays." or ""), undo = { op = "undo_all", ops = back } }
end)

-- What was bought is not offered again for the dinners it was meant for, also when she had
-- typed it herself. The first week takes what it waits for, and the rest goes on to the
-- next. Returns the ops that take the notes back.
function W.bought(env, labels)
    local Q, all, undo, touched, past = FH.amounts, read_weeks(env, {}), {}, {}, {}
    local mondays, near = FH.util.sorted_keys(all.weeks), D.add(D.week_start(env.today), 7)
    for key, q in pairs(Q.index(labels, true)) do
        local rest, first = q, nil
        -- Some of it was bought for dinners that are eaten.
        for i, w in ipairs({ all.last or false, all.weeks[mondays[1]] or false }) do
            local part = w and Q.least(rest, W.eaten(w, key))
            if part then
                w.got[key] = Q.sum(w.got[key], part)
                rest = Q.used(rest, part)
                past[i] = w
            end
        end
        for _, monday in ipairs(mondays) do
            local w = all.weeks[monday]
            -- Somebody who buys carrots thinks of this week and the next, not of all.
            local want = rest and wants(w, key, monday <= near, true)
            if want then
                local after = Q.used(rest, want)
                local take = after and not Q.vague(after) and Q.minus(rest, after)
                -- What cannot be compared, "onions", a bottle for two spoons or the garlic for two
                -- cloves, is there for the week.
                if not take then take, after = rest, nil end
                if #take.parts == 0 then take = want end
                w.got[key] = Q.sum(Q.max(w.past[key], w.got[key]), take)
                -- Not what is bought beyond that: nobody planned it.
                w.put[key] = Q.max(w.put[key], Q.least(w.got[key], w.total[key]))
                rest, first, touched[monday] = after, first or w, true
            end
        end
        -- "Pizza" was on the list for a dinner of next week, too.
        for _, monday in ipairs(Q.vague(q) and first and not all.open[key] and mondays or {}) do
            local w = all.weeks[monday]
            if monday <= near and w.put[key] and not w.got[key] and Q.vague(w.put[key]) and wants(w, key) then w.got[key], touched[monday] = q, true end
        end
        -- More than anybody needed: the first week has it, should one more dinner come.
        if rest and first then first.got[key] = Q.sum(first.got[key], rest) end
    end
    for _, w in pairs(past) do
        if not touched[w.monday or ""] then undo[#undo + 1] = keep_record(w.rows[1], w) end
    end
    for _, monday in ipairs(FH.util.sorted_keys(touched)) do undo[#undo + 1] = keep_record(all.weeks[monday].rows[1], all.weeks[monday]) end
    return undo
end

function W.write_url(monday, dish)
    return W.PATH .. "?week=" .. monday .. "&write=" .. FH.util.url_encode(dish) .. "#week-recipe"
end

-- Leads to the dinners of a week, with `write` to the form for the recipe of that dish, with
-- `recipe` to the days to choose from for that one, with `change` to the form that changes it, and
-- with `day` to the field of that day, and with `shop` to the ingredients to look through. `read` beside `change` has the
-- recipe read from its link there.
A.op("dinner_page", function(args)
    local week, dish, recipe = D.week_start(A.need_date(args.week)), A.text(args.write), U.positive_int(args.recipe)
    if recipe then return { goto_url = W.url(week, "pick", recipe) } end
    if U.positive_int(args.change) then return { goto_url = args.read and W.PATH .. "?change=" .. U.int(args.change) .. "&from=link#change" or W.change_url(args.change, week) } end
    if args.shop then return { goto_url = W.url(week, "week-shop") } end
    if args.day then return { goto_url = W.url(week, "plan-" .. W.day_key(A.need_date(args.day))) } end
    return { goto_url = dish ~= "" and W.write_url(week, dish) or W.PATH .. "?week=" .. week .. "#dinners" }
end)

-- Puts several open to-dos on one day. Each is checked again: one that was ticked
-- off or moved meanwhile is left alone.
A.op("carry", function(args, env)
    local date, back = A.need_date(args.date), {}
    for i, one in ipairs(type(args.items) == "table" and args.items or {}) do
        if i > H.LIMIT or type(one) ~= "table" then break end
        local row = A.entry("note", one.id, "todo", env.tax)
        if row.meta.status ~= "done" and row.meta.due == one.due and one.due ~= date then
            back[#back + 1] = A.set_meta("note", row, A.reschedule(row.meta, date))
        end
    end
    if #back == 0 then A.fail("Those are done or moved already. Reload the page.") end
    return {
        message = #back .. (#back == 1 and " to-do" or " to-dos") .. " moved to " .. D.short(date, env.today) .. ".",
        undo = { op = "undo_all", ops = back },
    }
end)


-- ---------------------------------------------------------------------------
-- Pieces of the page
-- ---------------------------------------------------------------------------

local function day_label(iso)
    local _, _, day = D.parse(iso)
    return D.short(iso):sub(1, 3) .. " " .. day
end

-- Her words, with a link on each recipe in them.
local function dish_html(dish, f)
    local read, out = f and f.dishes[dish:lower()], {}
    for i, part in ipairs(read and read.parts or {}) do
        out[i] = part.row and U.link(FH.core.entity_url("note", U.int(part.row.id)), part.text) or esc(part.text)
    end
    local url, host = W.link_of(dish)
    if url then return '<a href="' .. esc(url) .. '" rel="noopener noreferrer">' .. esc(host) .. "</a>" end
    return read and table.concat(out) or esc(dish)
end

function W.url(iso, hash, recipe, person)
    return W.PATH .. "?week=" .. iso .. (person and ("&person=" .. U.int(person)) or "") .. (recipe and ("&recipe=" .. U.int(recipe)) or "") .. (hash and ("#" .. hash) or "")
end

-- The page that changes a recipe, with the way back to the week she plans.
function W.change_url(id, monday, field)
    return W.PATH .. "?change=" .. U.int(id) .. (monday and "&week=" .. monday or "") .. (field and "#recipe-" .. U.int(id) .. "-" .. field or "#change")
end

local function hidden(name, value)
    return '<input type="hidden" name="' .. name .. '" value="' .. esc(value) .. '">'
end

-- "Not on the list: 1 onion and milk." with a button that adds them, for the dinners of some
-- days of one week. Of more than three it is the number, and a form that opens right there to look
-- through these, and no others. Nothing when all of it is there. `whose` names the dinners, and
-- `days` stands in front where a line speaks of other days than those around it.
local function need_html(env, from, to, whose, days)
    if not env.can_write or not FH.shopping.host_ok() then return "" end
    local f = food_shown(env, D.week_start(from))
    local short = f and W.short(f, from, to) or {}
    if #short == 0 then return "" end
    local which = named(short, days)
    local add = { op = "week_add", from = from, to = to }
    if which then return '<div class="fh-need"><p>' .. esc(which) .. "</p>" .. U.action("Add", add, { name = "what is missing for " .. whose }) .. "</div>" end
    local rows, id = {}, "need-" .. from
    for i, need in ipairs(short) do
        rows[i] = '<li><label class="fh-check"><input type="checkbox" id="' .. id .. "-" .. need.key:gsub("[^%w]", function(c) return string.format("_%x", c:byte()) end) .. '" name="keys[]" value="' .. esc(need.key) .. '" checked> '
            .. esc(FH.amounts.uncut(FH.amounts.for_shop(need.label))) .. W.allergy_html(env, { need.label }) .. "</label>" .. hidden("shown[]", need.key) .. "</li>"
    end
    return '<div class="fh-need"><p>' .. (days and (esc(days) .. ": ") or "") .. lacking(#short) .. '</p><div class="fh-actions">'
        .. '<details class="fh-reveal fh-need__look" id="' .. id .. '"><summary class="fh-btn" id="' .. id .. '-open">Look through them<span class="fh-sr-only">, what is missing for ' .. esc(whose) .. "</span></summary>"
        .. '<form id="' .. id .. '-form" data-fh-form="week_add" data-fh-closes data-fh-args="' .. esc(FH.json.encode({ from = from, to = to })) .. '"><p>Untick what you have at home.</p><ul class="fh-list" role="list">' .. table.concat(rows)
        .. '</ul><button type="submit" class="fh-btn fh-btn--main">Add the ticked ones to the list</button></form></details>'
        .. U.action("Add all", add, { name = "what is missing for " .. whose }) .. "</div></div>"
end

local function days_of(monday)
    local out = {}
    for i, key in ipairs(W.DAYS) do out[i] = { key = key, iso = D.add(monday, i - 1) } end
    return out
end

-- What there is to suggest, for a view of a week with its `all` recipes and the `dinners` around
-- it. What is in them is read only where somebody at home has to know.
local function add_ideas(view)
    local env = view.env
    view.recipe_ideas = W.ideas(view.all, view.dinners, view)
    view.other_dishes = W.other_dishes(view.dinners, { recipes = W.by_name(view.all), people = env.people })
    view.other_ideas = {}
    for i, dish in ipairs(view.other_dishes) do view.other_ideas[i] = W.recall({ name = dish.name }, dish.days, view) end
    W.by_turn(view.other_ideas)
    env.allergies = env.allergies or W.allergies(env.people)
    if not env.can_write or #env.allergies == 0 then return end
    -- 100 at a time, once per page.
    env.idea_notes = env.idea_notes or {}
    for from = 1, #view.recipe_ideas, 100 do
        local ids = {}
        for i = from, math.min(from + 99, #view.recipe_ideas) do
            local id = view.recipe_ideas[i].id
            if not env.idea_notes[id] then ids[id] = true end
        end
        for id, note in pairs(read_recipes(ids)) do env.idea_notes[id] = note end
    end
    for _, group in ipairs({ view.recipe_ideas, view.other_ideas }) do
        for _, idea in ipairs(group) do
            local note = env.idea_notes[idea.id or 0]
            idea.allergy = W.allergy_html(env, W.texts(idea.name, note and (W.ingredients(note)) or {}, note and W.said_in(note) or nil))
        end
    end
end

-- The ideas for one day: a few, and all the other recipes. First what is not planned and was
-- not had lately, then, where that is not enough, the others, and last what somebody at home may
-- not eat. What stands on that day already is no idea. The third value says that all of the few
-- were not had lately.
function W.ideas_for(view, day)
    local few, more, taken, fresh = {}, {}, {}, true
    local dish = (view.dinners[day.iso] or ""):lower()
    local function put(group, most, wanted)
        for _, idea in ipairs(group) do
            if #few < most and not taken[idea] and idea.near ~= day.iso and idea.name:lower() ~= dish and wanted(idea) then
                few[#few + 1], taken[idea] = idea, true
                fresh = fresh and not idea.near or false
            end
        end
    end
    local function fine(idea) return (idea.allergy or "") == "" end
    local function new(idea) return fine(idea) and not idea.near and not idea.sweet end
    put(view.recipe_ideas, W.IDEAS, new)
    put(view.other_ideas, #few + W.OTHER_IDEAS, new)
    for _, wanted in ipairs({ function(idea) return fine(idea) and not idea.sweet end, function(idea) return not idea.sweet end, fine }) do
        put(view.recipe_ideas, W.IDEAS, wanted)
        put(view.other_ideas, W.IDEAS, wanted)
    end
    for _, marked in ipairs({ false, true }) do
        for _, idea in ipairs(view.recipe_ideas) do
            if not taken[idea] and fine(idea) ~= marked and idea.name:lower() ~= dish then more[#more + 1] = idea end
        end
    end
    return few, more, fresh
end

-- What the panel of a dinner needs to know of its week, on a page that shows only one or two
-- of its days. Read once per render.
local function week_view(env, monday)
    env.week_views = env.week_views or {}
    local view, rows = env.week_views[monday], {}
    if view then return view end
    local all = weeks_shown(env)
    for _, row in ipairs(all.before) do rows[#rows + 1] = row end
    for _, w in pairs(all.weeks) do for _, row in ipairs(w.rows) do rows[#rows + 1] = row end end
    view = { env = env, today = env.today, monday = monday, days = days_of(monday), dinners = W.dinners(rows), all = env.recipes or {}, food = food_shown(env, monday) }
    add_ideas(view)
    env.week_views[monday] = view
    return view
end

-- The names a dinner can be chosen from, once per page: the recipes, and what was had without one.
local function recipe_names(env, view)
    if env.named_recipes or #view.all + #view.other_dishes == 0 then return "" end
    env.named_recipes = true
    local out = {}
    for _, group in ipairs({ view.all, view.other_dishes }) do
        for _, row in ipairs(group) do out[#out + 1] = '<option value="' .. esc(row.name or "") .. '"></option>' end
    end
    return '<datalist id="fh-recipes">' .. table.concat(out) .. "</datalist>"
end

-- At the weekend it is the next week she plans: a way to its dinners until its working days have some.
function W.next_link(env)
    local monday = D.week_start(env.today)
    if not env.can_write or D.diff(monday, env.today) < 5 then return "" end
    monday = D.add(monday, 7)
    local f, open = food_shown(env, monday), false
    local dinners = f and W.dinners(f.rows) or {}
    for i = 0, 4 do open = open or not dinners[D.add(monday, i)] end
    return open and '<p class="fh-dinner__next">' .. U.link(W.url(monday, "dinners"), "Plan next week's dinners") .. "</p>" or ""
end

-- The dinner line of a day with its panel, for the hub and the Shopping page. All days cost
-- two queries together, and one for the ingredients. `lead` is for need_html.
function W.dinner_html(env, iso, lead)
    if not env or not W.plans_query(env.tax, iso, iso) then return "" end
    if weeks_shown(env).unread then return "" end
    local monday = D.week_start(iso)
    local f = food_shown(env, monday)
    local dish = f and W.dinners(f.rows)[iso]
    if not dish and (iso ~= env.today or not env.can_write) then return "" end
    local next_week = iso == env.today and W.next_link(env) or ""
    local line = dish and ('<p class="fh-dinner"><span class="fh-dinner__label">Dinner</span> ' .. dish_html(dish, f) .. W.again_html(env.week_food.series, iso) .. W.dish_hints(env, dish, f.items) .. "</p>")
        or '<p class="fh-dinner fh-muted">No dinner planned tonight.' .. (next_week == "" and " " .. U.link(W.url(iso, "dinners"), "Plan dinners") or "") .. "</p>"
    local pop = ""
    if env.can_write then
        local view = week_view(env, monday)
        pop = W.dinner_pop(view, view.days[D.diff(monday, iso) + 1]) .. recipe_names(env, view)
    end
    return '<div class="fh-dinnerline">' .. line .. pop .. "</div>" .. next_week .. (dish and need_html(env, iso, iso, dish, lead) or "") .. (iso == env.today and W.ending_html(env, env.week_food.series, iso) or "")
end

-- What the Shopping page says about the dinners: tonight's and what is missing for it; and, to stand
-- below the list, what the rest of the week and the next one lack, and which dinners have no recipe
-- to shop for.
function W.shop_html(env)
    local today, sunday = env.today, D.add(D.week_start(env.today), 6)
    local tonight = W.dinner_html(env, today, "Tonight")
    if tonight == "" then return "", "" end
    local rest = ""
    if today < sunday then
        local from = D.add(today, 1)
        local days = (from < sunday and (D.long(from):match("^%S+") .. " to ") or "") .. "Sunday"
        rest = need_html(env, from, sunday, days, days)
    end
    local later = need_html(env, D.add(sunday, 1), D.add(sunday, 7), "next week", "Next week")
    local bare, next_week, told = {}, {}, {}
    for i, monday in ipairs(env.can_write and { D.week_start(today), D.add(sunday, 1) } or {}) do
        for _, row in ipairs(food_shown(env, monday) and W.bare_of(week_view(env, monday)) or {}) do
            row.later = i == 2
            -- "pizza" this week and "Pizza" next week are one line.
            local into = i == 2 and next_week or bare
            if not told[row.dish:lower()] then into[#into + 1], told[row.dish:lower()] = row, true end
        end
    end
    -- In the shop those of next week are only a line.
    local folded = #next_week > 0 and '<details class="fh-reveal" id="shop-next"><summary class="fh-more" id="shop-next-open">Next week: ' .. #next_week
        .. (#next_week == 1 and " dinner" or " dinners") .. " to shop for by name</summary>" .. W.bare_html(env, next_week, "shop-bare-next") .. "</details>" or ""
    return tonight, rest .. later .. W.bare_html(env, bare, "shop-bare") .. folded
end

-- What stands on the shopping list for a dinner that is not planned any more, by list and
-- item: { "no dinner needs this now", keep = the op that lets it stay }.
function W.unneeded(env)
    local out, weeks = {}, weeks_shown(env).weeks
    for _, monday in ipairs(FH.util.sorted_keys(weeks)) do
        for _, c in ipairs(W.leftover(food_shown(env, monday))) do
            out[U.int(c.list) .. "/" .. c.item] = {
                c.to == "" and (c.later and "no dinner needs this soon" or "no dinner needs this now") or "more than the dinners need now: " .. c.text,
                keep = { op = "week_take_off", week = monday, keys = { c.key }, leave = true },
            }
        end
    end
    return out
end

-- The dishes of the coming days of a week that `have` of a thing is not enough for. The first
-- dinner takes its part first, and with `want`, what is on the list for them, those are named that it
-- reaches. Second, the days of each, and third, how much each day lacks.
function W.lacking(w, line, have, want)
    local Q, out, days, short, lack = FH.amounts, {}, {}, {}, {}
    local shared = want and not Q.vague(want) and Q.alike(want, Q.read(line.text)) and want or nil
    local gone = false
    for _, day in ipairs(w.days) do
        local need = nil
        for _, item in ipairs(day.gone and {} or day.items) do
            local q = Q.read(item)
            if q.key == line.key then need = Q.sum(need, q) end
        end
        if need then
            days[day.name] = days[day.name] or { day.iso }
            lack[day.iso] = Q.missing(need, have)
            -- What there is goes to the first of them.
            if lack[day.iso] and shared and Q.alike(shared, need) then
                lack[day.iso] = not gone and Q.least(shared, lack[day.iso]) or nil
                local rest = lack[day.iso] and Q.minus(shared, lack[day.iso])
                shared, gone = rest or shared, not rest
            end
            if lack[day.iso] then
                if not short[day.name] then out[#out + 1], days[day.name], short[day.name] = day.name, {}, true end
                table.insert(days[day.name], day.iso)
            end
            have = have and Q.minus(have, need) or nil
        end
    end
    return #out > 0 and out or line.from, days, lack
end

-- { [key] = { "Vegetable curry" } }: which dinners a thing on the list is for, and
-- { [key] = quantity }, how much of it they wait for. What is in the basket is there for the
-- first of them. Third, which day that is: { [key] = { ["Vegetable curry"] = "Thu" } }. Fourth,
-- how much of it is for tonight, where the rest is for later: { [key] = "1" }. Fifth, whether there
-- are later dinners than those named: { [key] = true }. Sixth, how much each dinner lacks:
-- { [key] = { ["Vegetable curry"] = quantity } }.
function W.for_dinner(env)
    local Q, all = FH.amounts, weeks_shown(env)
    local out, amounts, weeks, basket, at, when = {}, {}, all.weeks, FH.util.copy(all.basket), {}, {}
    local tonight, each = {}, {}
    for _, monday in ipairs(FH.util.sorted_keys(weeks)) do
        local w = weeks[monday]
        for _, line in ipairs(w.lines) do
            local key = line.key
            -- What she had typed herself and is enough is for the dinner, too.
            local f = not w.put[key] and food_shown(env, monday)
            local free = f and not w.left[key] and f.open[key] and f.free[key] or nil
            local want = wants(w, key, free and not select(2, supply(f, line)) or false)
            -- Or enough for the first of these dinners.
            if free and not want and not Q.vague(free) then want = Q.least(free, w.total[key]) end
            local ticked = Q.least(basket[key], want)
            if ticked then
                want = not Q.vague(ticked) and Q.minus(want, ticked) or nil
                basket[key] = Q.used(basket[key], ticked)
            end
            amounts[key] = Q.sum(amounts[key], want)
            local have = Q.sum(Q.sum(w.got[key] and Q.minus(w.got[key], w.past[key]), w.left[key]), ticked)
            local dishes, days, lack = nil, nil, {}
            if want then dishes, days, lack = W.lacking(w, line, have, want) end
            if lack[env.today] then tonight[key] = Q.whole(lack[env.today]) end
            for _, dish in ipairs(dishes or {}) do
                out[key], at[key] = out[key] or {}, at[key] or {}
                each[key] = each[key] or {}
                for _, iso in ipairs(days[dish] or {}) do each[key][dish] = Q.sum(each[key][dish], lack[iso]) end
                if not at[key][dish] then table.insert(out[key], dish) end
                -- The same dish in two weeks is for two days.
                at[key][dish] = at[key][dish] or {}
                for _, iso in ipairs(days[dish] or {}) do table.insert(at[key][dish], iso) end
            end
        end
    end
    -- In the shop the dinners of this week and the next will do, or else the first one after them.
    local later = {}
    for key, dishes in pairs(at) do
        when[key] = {}
        local first, stop = nil, D.add(D.week_start(env.today), 14)
        for _, days in pairs(dishes) do for _, iso in ipairs(days) do first = first and first < iso and first or iso end end
        if first and first >= stop then stop = D.add(first, 1) end
        for i = #out[key], 1, -1 do
            local days, any = dishes[out[key][i]], false
            for j = #days, 1, -1 do
                if days[j] >= stop then later[key], any = true, table.remove(days, j) end
            end
            if any and #days == 0 then table.remove(out[key], i) end
        end
        for dish, days in pairs(dishes) do
            for i, iso in ipairs(days) do
                days[i] = iso == env.today and "tonight" or D.diff(env.today, iso) < 7 and D.short(iso):match("^%a+") or D.short(iso, env.today)
            end
            if later[key] and #out[key] == 1 and #days > 0 then days[#days + 1] = "later" end
            when[key][dish] = #days > 0 and FH.shopping.names(days) or nil
        end
    end
    for key, q in pairs(tonight) do
        tonight[key] = amounts[key] and Q.alike(q, amounts[key]) and Q.minus(amounts[key], q) and Q.amounts(q) or nil
    end
    return out, amounts, when, tonight, later, each
end

local function dinner_input(id, name, value, about, off)
    return U.input(id, name, "text", value, (about and 'aria-describedby="' .. about .. '" ' or "") .. (off and 'data-fh-away="1" ' or "") .. 'list="fh-recipes" maxlength="2000" autocomplete="off" enterkeyhint="done"')
end

-- An idea to choose for a day, with whom it may not agree with, and why it is not among the first:
-- "had Thu", "planned Fri 1 Jan". For a week to come, "Mon" alone would be the one of that week.
function W.idea_html(view, idea, day)
    local near, said = idea.near, ""
    if near then
        local when = math.abs(D.diff(view.today, near)) < 7 and (view.monday <= view.today or near >= view.monday) and D.short(near):match("^%a+") or D.short(near, view.today)
        said = " <small>" .. (near < view.today and "had " or "planned ") .. (near == view.today and "tonight" or when) .. "</small>"
    end
    return U.action(idea.name, { op = "dinners", week = view.monday, [day.key] = idea.name, ["was_" .. day.key] = view.dinners[day.iso] or "" },
        { html = esc(idea.name) .. said .. (idea.allergy or "") })
end

-- All the other recipes, in one fold.
function W.more_ideas(view, day, more, id)
    if #more == 0 then return "" end
    local out = {}
    for i, idea in ipairs(more) do out[i] = i <= W.MANY and W.idea_html(view, idea, day) or nil end
    -- The others are found by name or ingredient on the page of all.
    local rest = #more > W.MANY and U.link(W.PATH .. "?recipes=1", "All " .. #view.all .. " recipes", "fh-btn") or nil
    if rest then out[#out + 1] = rest end
    return '<details class="fh-reveal" id="' .. id .. '"><summary class="fh-btn">' .. (rest and "More recipes" or #out .. (#out == 1 and " more recipe" or " more recipes")) .. '</summary><div class="fh-ideas">' .. table.concat(out) .. "</div>" .. W.no_guarantee(view.env) .. "</details>"
end

-- The small panel that sets the dinner of one day, wherever that dinner stands.
function W.dinner_pop(view, day)
    local env, dish = view.env, view.dinners[day.iso]
    local pop = ""
    if env.can_write and (dish or day.iso >= env.today) then
        local id = "dinner-" .. day.key
        local few, more, fresh = W.ideas_for(view, day)
        local ideas = {}
        for i, idea in ipairs(few) do ideas[i] = W.idea_html(view, idea, day) end
        -- The Week page has all of them once, below the days, and not in each of seven panels.
        if view.plans and #more > 0 then
            ideas[#ideas + 1] = '<a class="fh-btn" href="#plan-more" data-fh-ideas-for="' .. esc(FH.json.encode({ name = day.key, day = D.long(day.iso):match("^%S+"), was = dish or "" })) .. '">More ideas</a>'
        end
        -- The day stays in one piece beside a long dish.
        local function move_label(iso, there)
            return '<span class="fh-day">' .. esc(day_label(iso)) .. "</span>" .. (there ~= "" and (' <small class="fh-swap">swap with ' .. esc(there) .. "</small>") or "")
        end
        local days = {}
        for _, other in ipairs(dish and view.days or {}) do
            local there = view.dinners[other.iso] or ""
            if other ~= day and other.iso >= env.today then
                days[#days + 1] = U.action(day_label(other.iso), {
                    op = "dinners", week = view.monday, moved_to = other.key,
                    [day.key] = there, ["was_" .. day.key] = dish, [other.key] = dish, ["was_" .. other.key] = there,
                }, {
                    name = there ~= "" and (dish .. " in exchange for " .. there) or dish,
                    html = move_label(other.iso, there),
                })
            end
        end
        -- And to a day of the week before or after, behind one button each.
        for _, off in ipairs(dish and { -7, 7 } or {}) do
            local other, others = D.add(view.monday, off), {}
            for i = 0, 6 do
                local iso = D.add(other, i)
                local there = view.dinners[iso] or ""
                if iso >= env.today and there ~= dish then
                    others[#others + 1] = U.action(day_label(iso), { op = "dinner_move", from = day.iso, to = iso, dish = dish, there = there }, {
                        name = there ~= "" and (dish .. " in exchange for " .. there) or dish,
                        html = move_label(iso, there),
                    })
                end
            end
            if #others > 0 then
                local which = D.diff(D.week_start(env.today), other)
                days[#days + 1] = '<details class="fh-otherweek"><summary class="fh-btn">' .. (which == 0 and "This week" or which == 7 and "Next week" or "Week of " .. D.short(other))
                    .. '</summary><div class="fh-ideas">' .. table.concat(others) .. "</div></details>"
            end
        end
        local body = '<form id="' .. id .. '-form" data-fh-form="dinners">' .. hidden("week", view.monday) .. hidden("was_" .. day.key, dish or "")
            .. U.field(id .. "-text", "Dinner on " .. D.long(day.iso), dinner_input(id .. "-text", day.key, dish))
            .. '<button type="submit" class="fh-btn fh-btn--main">Save</button></form>'
            .. (dish and U.action("No dinner", { op = "dinners", week = view.monday, [day.key] = "", ["was_" .. day.key] = dish }) or "")
            .. (dish and W.cook_html(view, day, dish) or "")
            .. (#days > 0 and ('<div class="fh-ideas" role="group" aria-label="Move to another day"><p class="fh-muted">Move to</p>' .. table.concat(days) .. "</div>") or "")
            .. (#ideas > 0 and ('<div class="fh-ideas" role="group" aria-label="Ideas for dinner"><p class="fh-muted">' .. (fresh and "Not had lately" or "Ideas") .. "</p>"
                .. table.concat(ideas) .. (view.plans and "" or W.more_ideas(view, day, more, id .. "-more")) .. "</div>") or "")
        pop = U.pop(id, dish and "Change dinner" or "Dinner", D.long(day.iso), body, { quiet = dish ~= nil })
    end
    return pop
end

local function dinner_cell(view, day)
    local dish, pop = view.dinners[day.iso], W.dinner_pop(view, day)
    local shown = dish and ('<span class="fh-dinner__label">Dinner</span> <span class="fh-dinner__dish">' .. dish_html(dish, view.food) .. W.again_html(view.series, day.iso)
        .. W.dish_hints(view.env, dish, view.items_of) .. "</span>") or ""
    if shown == "" and pop == "" then return "" end
    return '<div class="fh-dinner fh-week__dinner' .. (dish and "" or " fh-week__dinner--none") .. '" style="grid-row:2">' .. shown .. pop .. "</div>"
end

-- "Add" on a day: the entry lands on that very day.
local function add_pop(view, day)
    if not view.env.can_write or day.iso < view.env.today then return "" end
    local id = "add-" .. day.iso
    local body = '<form id="' .. id .. '-form" data-fh-form="capture" data-fh-reads autocomplete="off" data-who="' .. (view.person and U.int(view.person) or "") .. '">' .. hidden("day", day.iso) .. hidden("cell", view.person and U.int(view.person) or "")
        .. U.field(id .. "-text", "What happens on " .. D.long(day.iso) .. "?",
            U.input(id .. "-text", "text", "text", "", 'required maxlength="1000" enterkeyhint="done" data-fh-first aria-describedby="' .. id .. '-hint"'))
        .. '<p class="fh-muted" id="' .. id .. '-hint">For example <em>dentist 15:30</em> or <em>choir every ' .. esc(D.long(day.iso):match("^%S+")) .. " 19:00</em></p>"
        -- What it is read as stands at the line, where a phone's keyboard does not cover it.
        .. '<div class="fh-reads" hidden><p class="fh-capture__says" data-says role="status"></p><p class="fh-muted" data-note></p>'
        .. '<div class="fh-capture__ask" role="group" aria-labelledby="' .. id .. '-ask" hidden><p id="' .. id .. '-ask" role="status"></p></div></div>'
        .. '<fieldset class="fh-kinds"><legend>What is it?</legend>'
        .. '<label class="fh-kind"><input type="radio" name="kind" value="todo" checked> <span>To-do</span></label>'
        .. '<label class="fh-kind"><input type="radio" name="kind" value="event"> <span>Event</span></label>'
        .. '<label class="fh-kind"><input type="radio" name="kind" value="dinner"> <span>Dinner</span></label>'
        -- Only where the line is for the list, which has none of the fields below.
        .. '<label class="fh-kind" data-shop hidden><input type="radio" name="kind" value="shopping"> <span>Shopping</span></label></fieldset>'
        .. '<div class="fh-fields">'
        .. U.field(id .. "-who", "Who", U.select(id .. "-who", "person_id", U.people_options(view.env.people, view.person, true)))
        .. U.field(id .. "-time", "Time", U.input(id .. "-time", "time", "time"))
        .. U.field(id .. "-repeats", "Repeats", U.select(id .. "-repeats", "repeats", H.repeat_options(nil, day.iso)))
        .. '</div><button type="submit" class="fh-btn fh-btn--main">Add</button></form>'
    return '<div class="fh-week__add">' .. U.pop(id, "Add", D.long(day.iso), body) .. "</div>"
end

function W.every_day(repeats) return FH.rules.EVERY_DAY[repeats or ""] == true end
-- Said once above the week, and not on each of its days. Who picks Theo up is said there as well, when it is the same
-- person every day; a day on which that clashes, or on which nobody knows who does, stands in the grid.
function W.said_once(rule, repeats, title, with)
    if not W.every_day(repeats) then return false end
    return rule ~= "event_date" or tostring(with):find(FH.rules.TURNS, 1, true) ~= 1 and ((with or "") ~= "" or not H.is_lift(title))
end

-- "Thu 21 Jan to Sun 24 Jan" for days without a gap, or each of them.
function W.days_text(dates)
    local out = {}
    for i, iso in ipairs(dates) do out[i] = D.short(iso) end
    if #dates > 2 and D.diff(dates[1], dates[#dates]) == #dates - 1 then return out[1] .. " to " .. out[#out] end
    return table.concat(out, ", ")
end

-- The rounds of a daily chore that were called off this week: one line, and one way back for
-- those that are still to come.
function W.back_html(off, env, data)
    local dates = {}
    for _, iso in ipairs(off.dates) do if iso >= env.today then dates[#dates + 1] = iso end end
    local until_text, back = W.pause_html(off, off.dates[#off.dates], dates, env, data)
    return back, until_text
end
function W.daily_off(off, env, data)
    local back, until_text = W.back_html(off, env, data)
    return '<span class="fh-week__what"><s>' .. esc(off.row.name or "") .. '</s> <span class="fh-muted">not ' .. esc(W.days_text(off.dates)) .. (until_text and ", " .. esc(until_text) or "") .. "</span></span> " .. back
end

-- What a round that was called off says, "paused until Tue 2 Mar" when more than that one is off (else nil),
-- and the ways back: only the rounds `dates`, those of it on this page that are still to come, or all of it.
function W.pause_html(off, date, dates, env, data)
    local note = off.rule == TODO
    local pause, left, first = FH.asks.pause_at(note and "note" or "group", H.parts_of(off.row, data[note and "todos" or "events"]), date, env), 0, nil
    for _, round in ipairs(pause and pause.rounds or {}) do
        if round.iso >= env.today then left, first = left + 1, first or round.iso end
    end
    local name = off.row.name or ""
    local function button(label, op) return U.action(label, op, { name = name, class = "fh-link" }) end
    local only, back = { op = "put_back", rule = off.rule, id = off.row.id, dates = dates }, {}
    if env.can_write and #dates > 0 then
        if left <= #dates then back[1] = button("Put back", only)
        else
            -- What the press brings: these rounds, and the rest stays paused.
            back[1] = button((note and "Do it" or "It takes place") .. (#dates == 1 and (dates[1] == env.today and " today" or " on " .. D.short(dates[1], env.today)) or " on these days"), only)
            -- From the days she looks at, and not from tomorrow on.
            local from = dates[1] > first and dates[1] or nil
            back[2] = button(from and "Go on from " .. D.short(from, env.today) or "Go on now", { op = "end_pause", rule = off.rule, id = off.row.id, date = dates[1], from = from })
        end
    end
    return pause and pause.on and #pause.rounds > 1 and pause.on > env.today and "paused until " .. D.short(pause.on, env.today) or nil, table.concat(back, " ")
end

-- The school holidays stand above the week with their days, so of the days only their first and their last say it again.
function W.without_holidays(items, env, banner)
    local out = {}
    for _, item in ipairs(items) do
        local between = item.rule == "event_date" and item.first and item.last and item.date < item.last and banner:find('id="away-' .. U.int(item.id) .. '"', 1, true)
        if not between or FH.away.sort_of(item.title, env.people, item.owner_id, item.with) ~= "school" then out[#out + 1] = item end
    end
    return out
end

-- Whether whoever has this round is not there on its day.
function W.is_away(env, item)
    if not item.owner_id or item.date < env.today then return false end
    local gone, whole = FH.away.gone(env, item.date)
    -- Helga feeds the cat meanwhile: she does not come along.
    local p = whole and H.person_in(env, item.owner_id)
    return whole and not (p and not p.home) or gone[item.owner_id] or false
end

-- ", away" behind somebody who is away on all of `n` days, ", away Tue, Thu" or ", away Mon to Fri" on some of them.
function W.away_html(dates, n)
    if #dates == 0 then return "" end
    local days = {}
    for i, iso in ipairs(dates) do days[i] = D.short(iso):match("^%a+") end
    local run = #days > 2 and D.diff(dates[1], dates[#dates]) == #dates - 1 and days[1] .. " to " .. days[#days] or table.concat(days, ", ")
    return '<strong class="fh-week__gone">, away' .. (#dates < n and " " .. run or "") .. "</strong>"
end

-- What happens every day, or every day but the weekend, is said once above the week, with
-- the tick of the round that is due. Returns the items of the grid, the others, and by key the
-- days of each of these.
function W.daily_apart(items)
    local out, daily, at, days, apart = {}, {}, {}, {}, {}
    local function once(item) return W.said_once(item.rule, item.repeats, item.title, item.turns and FH.rules.TURNS or item.company_text or item.with) end
    -- What somebody has of it while the other one is away is said once only where the rest of it is, or where it is the
    -- whole week. Of a job in turns the rest stands on its days, and so do these.
    local above, stands = {}, {}
    for _, item in ipairs(items) do
        if item.rule == "event_date" and item.stands_for then stands[item.key] = (stands[item.key] or 0) + 1
        elseif item.rule == "event_date" and above[item.id] ~= false then above[item.id] = once(item) end
    end
    local function on_its_day(item)
        if item.rule ~= "event_date" or not item.stands_for then return false end
        if above[item.stands_for] == nil then return stands[item.key] < 5 end
        return not above[item.stands_for]
    end
    for _, item in ipairs(items) do
        local plan = item.rule == "event_date" and (item.company_text or item.with or "") ~= "" and (item.company_text or item.with) ~= H.ALL_OF_US
        if plan and (item.clashes or item.may_be_away) or on_its_day(item) or not once(item) then
            out[#out + 1] = item
            -- Done by somebody else that day, or in the way of something: the line of the others points to it.
            if item.rule == "event_date" and (plan or item.stands_for) then
                local whose = "event" .. U.int(item.stands_for or item.id)
                apart[whose] = apart[whose] or {}
                table.insert(apart[whose], D.short(item.date):match("^%a+"))
            end
        elseif not at[item.key] then
            daily[#daily + 1] = item
            at[item.key], days[item.key] = #daily, { item }
        else
            table.insert(days[item.key], item)
            if item.rule == TODO and not item.projected then daily[at[item.key]] = item end
        end
    end
    -- Who has some of its days while somebody is away stands in the line of the job. The line is for the one that is due
    -- first, and `meanwhile` is the other.
    for i = #daily, 1, -1 do
        local stand, whose = daily[i], nil
        for k, one in ipairs(stand.stands_for and daily or {}) do if one.id == stand.stands_for and one.rule == stand.rule and one.time == stand.time then whose = k end end
        if whose then
            local usual = daily[whose]
            local all = {}
            for _, key in ipairs({ usual.key, stand.key }) do for _, one in ipairs(days[key]) do all[#all + 1] = one end end
            table.sort(all, function(a, b) return a.date < b.date end)
            local first, other = usual, stand
            if not stand.projected and (usual.projected or stand.date < usual.date) then first, other = stand, usual end
            days[first.key], first.meanwhile, daily[whose] = all, other, first
            table.remove(daily, i)
        end
    end
    return out, daily, days, apart
end

-- Where the days are stacked: Monday to Sunday as links, which stay in reach above them.
-- `counts` says how many things a day has, so that a full one is seen before she goes there.
function W.jump_html(view, counts)
    local out = {}
    for i, day in ipairs(view.days) do
        local name, number = day_label(day.iso):match("^(%S+) (%S+)$")
        local n = counts[day.iso] or 0
        out[i] = '<li><a href="#day-' .. day.iso .. '"' .. (day.iso == view.env.today and ' aria-current="date"' or "") .. "><span>" .. name .. "</span> <span>" .. number .. "</span>"
            .. '<span class="fh-jump__dots" aria-hidden="true">' .. ("\226\128\162"):rep(math.min(n, 4)) .. "</span>" .. (n > 0 and ('<span class="fh-sr-only">, ' .. n .. (n == 1 and " thing" or " things") .. "</span>") or "") .. "</a></li>"
    end
    return '<nav class="fh-jump" aria-label="Days of this week"><ul role="list">' .. table.concat(out) .. "</ul></nav>"
end

-- On a phone what comes every day is one line, which opens; on a laptop it stands open.
-- `tally` counts the rounds of today: open, done.
function W.daily_html(lines, tally)
    if #lines == 0 then return "" end
    -- Whose job waits for somebody else is seen without opening it: "Empty the dishwasher (Lena away Tue, Thu)".
    local names, waits = {}, {}
    for i, name in ipairs(tally.names) do
        local gone = tally.away and tally.away[name]
        -- Skipped on some days, which nobody has to do then: "make the beds (off Tue to Sat)".
        local off = tally.off and tally.off[name]
        if off then gone = { "off " .. off } end
        names[i] = name .. (gone and " (" .. table.concat(gone, "; ") .. ")" or "")
        -- Whose week it is is what she plans with.
        local whose = not gone and tally.weeks and tally.weeks[name]
        if whose then names[i] = name .. " (" .. whose .. ")" end
        if gone or whose then waits[#waits + 1] = names[i] end
    end
    local all, said = tally.open + tally.done, table.concat(names, ", ")
    if all > 0 then
        said = tally.open == 0 and (all == 1 and "done for today" or "all " .. all .. " done for today") or tally.open .. " of " .. all .. " open"
        if #waits > 0 then said = said .. " · " .. table.concat(waits, ", ") end
    end
    -- What pauses all week would be nowhere to be seen while the line is closed.
    if #(tally.paused or {}) > 0 then said = said .. (said ~= "" and ", " or "") .. "paused: " .. table.concat(tally.paused, ", ") end
    return '<details class="fh-everyday" id="week-every" data-fh-wide="64rem"><summary><strong>Every day:</strong> <span>' .. esc(said) .. "</span>"
        .. "</summary>"
        .. '<div class="fh-week__daily"><strong>Every day:</strong> <ul role="list"><li>' .. table.concat(lines, "</li><li>") .. "</li></ul></div></details>"
end

-- On a phone the days of five people are long: a look at one of them. On a laptop everybody
-- has a row, and the choice is only seen when there is one.
function W.people_html(view)
    local out, env = {}, view.env
    local function chip(name, id)
        out[#out + 1] = '<li><a class="fh-btn" href="' .. esc(W.url(view.monday, "weeks", nil, id)) .. '"' .. (view.person == id and ' aria-current="true"' or "") .. ">" .. esc(name)
            .. (view.person == id and ' <span class="fh-sr-only">(selected)</span>' or "") .. "</a></li>"
    end
    chip("Everyone", nil)
    for _, p in ipairs(env.people) do
        if p.home then chip(p.short, p.id) end
        if env.me and env.me.id == p.id and p.home then table.insert(out, 2, table.remove(out)) end
    end
    if #out < 3 then return "" end
    return '<nav class="fh-people-filter fh-week__people' .. (view.person and " fh-week__people--one" or "") .. '" aria-label="Filter by person"><ul role="list">' .. table.concat(out) .. "</ul></nav>"
end

-- The week as one block per day. On a laptop the blocks are columns that share
-- their rows (dinner, one row per person, Add), so a row reads as one person's
-- week; on a phone they are stacked, with the days gone by folded away.
local function grid_html(view)
    local env, groups, order, everyone = view.env, {}, {}, { key = "all", name = "Everyone", used = false }
    order[1] = everyone
    -- With one person chosen: what is theirs, and what is nobody's in particular.
    local function shown(id) return not view.person or not id or id == view.person end
    for _, p in ipairs(env.people) do
        -- Whoever lives here has a row in any case: an empty one says who is free.
        local g = { key = U.int(p.id), name = p.short, emoji = p.emoji, used = p.home and shown(p.id) }
        table.insert(order, env.me and env.me.id == p.id and 1 or #order + 1, g)
        groups[p.id] = g
    end
    local cells = {}
    local banner = FH.away.week_html(view)
    -- What clashes is known once all of them are spread, and decides what stands on its day.
    local week_items = W.without_holidays(view.items, env, banner)
    env.agenda = H.spread(week_items, env.people, view.person)
    local daily, daily_days, daily_apart = select(2, W.daily_apart(week_items))
    local above_days = {}
    for _, item in ipairs(daily) do
        for _, one in ipairs(daily_days[item.key]) do above_days[one.rule .. U.int(one.id) .. " " .. one.date] = true end
    end
    for _, at in ipairs(env.agenda) do
        local item, g = at.item, at.id and groups[at.id] or everyone
        if shown(at.id) and not above_days[item.rule .. U.int(item.id) .. " " .. item.date] then
            g.used = true
            local cell = item.date .. g.key
            cells[cell] = cells[cell] or {}
            cells[cell][#cells[cell] + 1] = H.item_html(item, env, "week")
        end
    end
    -- Called off, and not forgotten: what comes every day in one line above, like its rounds.
    local daily_off, paused, crossed = {}, {}, {}
    for _, off in ipairs(H.called_off(view.data, view.monday, D.add(view.monday, 7), env.people)) do
        local g, name = groups[off.who] or everyone, off.row.name or ""
        local here = shown(groups[off.who] and off.who)
        if here and W.said_once(off.rule, off.row.meta.repeats, name, off.row.meta.with) then
            local key = off.rule .. off.row.id
            if not daily_off[key] then
                daily_off[key] = { row = off.row, rule = off.rule, dates = {} }
                daily_off[#daily_off + 1] = daily_off[key]
            end
            table.insert(daily_off[key].dates, off.date)
        elseif here then
        g.used = true
        local cell = off.date .. g.key
        cells[cell] = cells[cell] or {}
        local until_text, back = W.pause_html(off, off.date, off.date >= env.today and { off.date } or {}, env, view.data)
        local html = '<li class="fh-item fh-item--off"><span class="fh-item__main"><s>' .. esc(name) .. '</s></span><span class="fh-item__meta"><span>'
            .. esc(until_text or "not this time") .. "</span>" .. back .. "</span></li>"
        if until_text then
            if not paused[cell] then
                paused[cell] = { cell = cell, id = "paused-" .. off.date .. "-" .. g.key, names = {}, rows = {} }
                paused[#paused + 1] = paused[cell]
            end
            table.insert(paused[cell].names, name)
            table.insert(paused[cell].rows, html)
        else
            cells[cell][#cells[cell] + 1] = html
            crossed[cell] = crossed[cell] or {}
            table.insert(crossed[cell], html)
        end
        end
    end
    -- Everybody is away, and a day would be nothing but crossed-out lines: one that opens.
    for cell, rows in pairs(crossed) do
        if #rows > 2 then
            local left = {}
            for _, html in ipairs(cells[cell]) do if not FH.util.contains(rows, html) then left[#left + 1] = html end end
            left[#left + 1] = '<li class="fh-paused"><details class="fh-reveal" id="off-' .. cell .. '"><summary>Skipped: ' .. #rows .. '</summary><ul role="list">' .. table.concat(rows) .. "</ul></details></li>"
            cells[cell] = left
        end
    end
    -- What is paused for weeks is one quiet line for each day of a person, and says more on a tap.
    for _, one in ipairs(paused) do
        table.insert(cells[one.cell], '<li class="fh-paused"><details class="fh-reveal" id="' .. one.id .. '"><summary>Off: ' .. esc(table.concat(one.names, ", ")) .. '</summary><ul role="list">' .. table.concat(one.rows) .. "</ul></details></li>")
    end
    -- What is done stays where it was, ticked: otherwise the week looks as if nobody did
    -- anything. What comes every day is said once above, with the days and whose they were.
    -- Kept apart from the list: gopher-lua takes a table with the key 60 for 60 entries long.
    local daily_done, done_of = {}, {}
    for _, one in ipairs(H.done_rounds(view.data.done.items, view.owners, view.monday)) do
        local row, g = one.row, everyone
        local whose = nil
        for _, p in ipairs(env.people) do if one.who == p.name then g, whose = groups[p.id], p.id end end
        if shown(whose) and W.every_day(row.meta.repeats) then
            local all = done_of[row.id] or { row = row }
            if one.latest and one.done == env.today then all.today = one end
            if not done_of[row.id] then
                done_of[row.id] = all
                daily_done[#daily_done + 1] = all
            end
            local last, day = all[#all], D.short(one.date):match("^%a+")
            if last and last.who == g.name then last[#last + 1] = day else all[#all + 1] = { day, who = g.name } end
        elseif shown(whose) then
            g.used = true
            local cell, facts = one.date .. g.key, {}
            for _, p in ipairs(env.people) do if one.by == p.name and one.who ~= p.name then facts[1] = "ticked by " .. p.short end end
            if one.done ~= one.date then facts[#facts + 1] = "on " .. (D.week_start(one.done) == view.monday and D.short(one.done):match("^%a+") or D.short(one.done)) end
            cells[cell] = cells[cell] or {}
            cells[cell][#cells[cell] + 1] = '<li class="fh-item fh-item--ticked" data-key="done:' .. U.int(row.id) .. '">'
                .. (one.latest and H.untick(row, env) or '<span class="fh-done" aria-hidden="true">&#10003;</span>')
                .. '<span class="fh-item__main"><span class="fh-sr-only">Done: </span>' .. U.link(FH.core.entity_url("note", U.int(row.id)), row.name or "") .. "</span>"
                .. (#facts > 0 and ('<span class="fh-item__meta">' .. esc(table.concat(facts, ", ")) .. "</span>") or "") .. "</li>"
        end
    end
    -- "done Mon, Tue Lena, Wed Jonas", or "done today": a single day of the one who has it.
    local function days_done(all)
        local out = {}
        if all.today and #all == 1 and #all[1] == 1 then return "done today" end
        for i, run in ipairs(all) do out[i] = table.concat(run, ", ") .. (run.who ~= everyone.name and (" " .. run.who) or "") end
        return "done " .. table.concat(out, "; ")
    end
    local labels, line, any = { '<div class="fh-week__who" style="grid-row:2">Dinner</div>' }, 3, {}
    for _, g in ipairs(order) do
        if g.used then
            g.line = line
            line = line + 1
            g.html = (g.emoji and ('<span aria-hidden="true">' .. esc(g.emoji) .. "</span> ") or "") .. esc(g.name)
            labels[#labels + 1] = '<div class="fh-week__who" style="grid-row:' .. g.line .. '">' .. g.html .. "</div>"
            for _, day in ipairs(view.days) do
                local rows = cells[day.iso .. g.key]
                any[day.iso] = rows and (any[day.iso] or 0) + #rows or any[day.iso]
            end
        end
    end
    -- Without anything to do yet, one empty row keeps the columns a week.
    if line == 3 then line = 4 end
    local out, past = {}, 0
    for i, day in ipairs(view.days) do
        local parts, gone = {}, day.iso < env.today
        if gone then past = past + 1 end
        local name = D.long(day.iso)
        -- Over all rows of its column, because a heading sticks only within its own ones.
        parts[1] = '<h3 class="fh-week__day" style="grid-row:1/-1">' .. (day.iso == env.today and '<span class="fh-pill fh-pill--info">Today</span> ' or "")
            .. '<time datetime="' .. day.iso .. '"><span>' .. esc(name:match("^%S+")) .. "</span> <span>" .. esc(name:match("^%S+%s+(%d+)")) .. '<span class="fh-week__month"> ' .. esc(name:match("(%S+)$")) .. "</span></span></time></h3>"
        parts[2] = dinner_cell(view, day)
        for _, g in ipairs(order) do
            local rows = cells[day.iso .. g.key]
            if rows then
                parts[#parts + 1] = '<div class="fh-who" style="grid-row:' .. g.line .. '"><h4 class="fh-who__name">' .. g.html .. "</h4>"
                    .. U.list(rows) .. "</div>"
            end
            if g.used and env.can_write and not gone then
                -- For the mouse: opens "Add" right here. The keyboard has that button and its "Who".
                parts[#parts + 1] = '<button type="button" class="fh-week__plus' .. (rows and " fh-week__plus--more" or "") .. '" tabindex="-1" aria-hidden="true" style="grid-row:' .. g.line
                    .. '" data-fh-add="add-' .. day.iso .. '" data-who="' .. (g == everyone and "" or g.key) .. '" title="Add for ' .. esc(g.name) .. '">+</button>'
            end
        end
        if not any[day.iso] then parts[#parts + 1] = '<p class="fh-muted fh-week__none">' .. (gone and "Nothing." or "Nothing yet.") .. "</p>" end
        local add = add_pop(view, day)
        if add ~= "" then parts[#parts + 1] = (add:gsub("^<div ", '<div style="grid-row:' .. line .. '" ')) end
        out[#out + 1] = '<div class="fh-week__col' .. (gone and " fh-week__col--past" or "") .. (day.iso == env.today and " fh-week__col--today" or "")
            .. (i <= 3 and " fh-week__col--left" or "") .. '" id="day-' .. day.iso .. '" data-date="' .. day.iso .. '" style="grid-row:1/span ' .. line .. ";grid-column:" .. (i + 1) .. '">'
            .. table.concat(parts) .. "</div>"
    end
    local earlier = past > 0 and past < 7 and ('<details class="fh-fold fh-week__earlier" id="week-earlier"><summary>Earlier this week</summary></details>') or ""
    local always, tally = {}, { open = 0, done = 0, names = {}, away = {}, weeks = {}, off = {} }
    for i = view.person and #daily or 0, 1, -1 do
        local theirs = FH.util.contains(daily[i].company or {}, view.person)
        for _, one in ipairs(daily_days[daily[i].key]) do theirs = theirs or shown(one.owner_id) end
        if not theirs then table.remove(daily, i) end
    end
    for _, item in ipairs(daily) do
        local who = groups[item.owner_id]
        local mine = env.can_write and item.rule == TODO and not item.projected
        local due = mine and D.diff(item.date, env.today) >= 0
        local said = {}
        -- Somebody covers the next round: named with its day, or it would read as the rule.
        if item.usually then
            for _, p in ipairs(env.people) do if p.name == item.usually then said[1] = esc(p.short) end end
            said[#said + 1] = esc((who or everyone).name) .. " on " .. D.short(item.date):match("^%a+")
        elseif who then
            said[1] = esc(who.name)
        end
        -- In turns: who has which day of this week. `off` are the days on which whoever has it is not there.
        local days, by, order_of, off = daily_days[item.key], {}, {}, {}
        for _, one in ipairs(days) do
            local whom = (groups[one.owner_id] or everyone).name
            if not by[whom] then
                by[whom] = {}
                order_of[#order_of + 1] = whom
                off[whom] = {}
            end
            if item.rule == TODO and W.is_away(env, one) then table.insert(off[whom], one.date) end
            table.insert(by[whom], D.short(one.date):match("^%a+"))
        end
        for _, whom in ipairs(order_of) do
            local gone = W.away_html(off[whom], #by[whom]):gsub("<[^>]*>", ""):gsub("^, ", " ")
            if gone ~= "" then
                if #order_of > 1 and #off[whom] == #by[whom] then gone = gone .. " " .. table.concat(by[whom], ", ") end
                tally.away[item.title] = tally.away[item.title] or {}
                table.insert(tally.away[item.title], whom .. gone)
            end
        end
        if item.by_week and #order_of == 1 and order_of[1] ~= everyone.name then tally.weeks[item.title] = order_of[1] end
        if #order_of > 1 then
            said = {}
            for _, whom in ipairs(order_of) do
                -- A chore of nobody, which Helga has meanwhile: only hers are named.
                if not (item.meanwhile and whom == everyone.name) then said[#said + 1] = esc(whom .. " " .. table.concat(by[whom], ", ")) .. W.away_html(off[whom], #by[whom]) end
            end
            said = { table.concat(said, " · ") }
        else
            if #said > 0 and order_of[1] then said[#said] = said[#said] .. W.away_html(off[order_of[1]], #days) end
            if item.with then said[#said + 1] = esc(H.goes_text(item)) end
        end
        -- Which of its days is meant is said in its panel.
        for _, one in ipairs(days) do
            if one.date >= env.today and one.id == item.id then
                item.days_ahead = item.days_ahead or {}
                table.insert(item.days_ahead, { date = one.date, short = #order_of > 1 and (groups[one.owner_id] or everyone).name or nil })
            end
        end
        -- It begins in the middle of the week.
        local first = days[1].date
        if first > env.today and first > view.monday and (item.starts or D.diff(env.today, first) > 1) and not (item.repeats == "weekdays" and D.diff(env.today, first) < 4 and not item.starts) then said[#said + 1] = "from " .. D.short(first):match("^%a+") end
        local whose = not item.usually and H.whose_html(item, env, "every-" .. U.int(item.id)) or ""
        if item.repeats == "weekdays" then said[#said + 1] = item.school_days and "school days" or "weekdays" end
        local see = item.rule == "event_date" and daily_apart["event" .. U.int(item.id)]
        if see then said[#said + 1] = "but see " .. esc(table.concat(see, ", ")) end
        local other = item.meanwhile
        local stand = other and (other.stands_for and other or item)
        if stand then
            said[#said + 1] = U.link(stand.url, "meanwhile " .. (H.stops(stand, env.today) or (groups[stand.owner_id] or everyone).name))
        elseif H.stops(item, env.today) then said[#said + 1] = H.stops(item, env.today) end
        -- Off on some of these days: that stands with it, and is no pause.
        local partly, back = daily_off[item.rule .. item.id], ""
        if partly then
            local ways, until_text = W.back_html(partly, env, view.data)
            -- Off until the end of this week, and longer.
            local on = until_text and D.weekday(partly.dates[#partly.dates]) == 0 and ", " .. esc(until_text) or ""
            said[#said + 1] = "not " .. esc(W.days_text(partly.dates)) .. on
            partly.said = true
            tally.off[item.title] = (W.days_text(partly.dates):gsub("%s%d+%s%u%l%l", ""))
            back = '<span class="fh-week__back">' .. ways .. "</span>"
        end
        local did = item.rule == TODO and done_of[item.id] or nil
        if other and done_of[other.id] and did then
            for _, run in ipairs(done_of[other.id]) do did[#did + 1] = run end
            did.today, done_of[other.id].shown = did.today or done_of[other.id].today, true
        end
        did = did or other and done_of[other.id] or nil
        if did then
            said[#said + 1] = esc(days_done(did))
            did.shown = true
        end
        -- Lena's and Grandma's week of the same job are two lines and one name.
        if not FH.util.contains(tally.names, item.title) then tally.names[#tally.names + 1] = item.title end
        if due then
            tally.open = tally.open + 1
        elseif did and did.today then
            tally.done = tally.done + 1
        end
        always[#always + 1] = (did and did.today and not due and ('<span class="fh-item--ticked">' .. H.untick(did.today.row, env) .. "</span>") or due and U.tick({ op = "done", rule = TODO, id = item.id, due = item.due }, item.title) or "") .. '<span class="fh-week__what">' .. (item.time and (esc(item.time) .. " ") or "") .. (env.can_write and item.rule ~= "bin_day" and H.name_link(item.url, item.title, "daily-" .. (item.projected and (item.date .. "-") or "") .. item.key:gsub("[^%w]", "-")) or U.link(item.url, item.title)) .. (#said > 0 and (" (" .. table.concat(said, ", ") .. ")") or "")
            .. (due and item.missed and ' <span class="fh-muted">' .. esc(H.missed_text(item, env.today)) .. "</span>" or "") .. "</span>" .. whose .. H.item_actions(item, env, "daily") .. back
    end
    for _, all in ipairs(daily_done) do
        if not all.shown then always[#always + 1] = U.link(FH.core.entity_url("note", U.int(all.row.id)), all.row.name or "") .. " (" .. esc(days_done(all)) .. ")" end
    end
    tally.paused = {}
    local off_lines, off_names = {}, {}
    for _, off in ipairs(daily_off) do
        if not off.said then off_lines[#off_lines + 1] = W.daily_off(off, env, view.data) end
        if not off.said and not FH.util.contains(off_names, off.row.name) then off_names[#off_names + 1] = off.row.name end
        if off.row.name and not FH.util.contains(tally.names, off.row.name) then tally.paused[#tally.paused + 1] = off.row.name end
    end
    -- In the holidays that may be all of them: one line, which opens.
    if #off_lines > 1 then
        off_lines = { '<div class="fh-paused"><details class="fh-reveal" id="week-off"><summary>Off: ' .. esc(table.concat(off_names, ", ")) .. '</summary><ul role="list"><li>' .. table.concat(off_lines, "</li><li>") .. "</li></ul></details></div>" }
    end
    if off_lines[1] then always[#always + 1] = off_lines[1] end
    local above = W.daily_html(always, tally)
    return W.jump_html(view, any) .. W.people_html(view) .. banner .. above .. earlier .. '<div class="fh-week"><div class="fh-week__labels" aria-hidden="true"><span class="fh-week__corner" style="grid-row:1/span ' .. line .. '"></span>' .. table.concat(labels) .. "</div>"
        .. table.concat(out) .. "</div>"
end

local function owner_name(row, owners)
    local owner = owners[row.ownerId]
    return owner and (owner.kind == "persons" and U.first_name(owner.name) or owner.name) or nil
end

-- A to-do outside the grid: tick, name, whose it is, and one panel that puts it on
-- a day or gives it to somebody. `quick` is a day offered as a button of its own.
local function todo_row(view, row, scope, about, quick)
    local env, meta = view.env, type(row.meta) == "table" and row.meta or {}
    local due = D.parse(meta.due) and meta.due or nil
    local name = row.name ~= "" and row.name or "(unnamed)"
    local item = { rule = TODO, carrier = "todo", id = row.id, title = name, due = due, owner_id = row.ownerId, repeats = due and meta.repeats, undated = not due,
        url = FH.core.entity_url("note", U.int(row.id)) }
    H.with_of(item, meta, view.owners)
    local actions = ""
    if env.can_write then
        local id = scope .. "-" .. U.int(row.id)
        actions = '<span class="fh-item__actions">'
            .. (quick and U.action(quick[1], { op = "move", rule = TODO, id = row.id, date = quick[2] }, { name = name }) or "")
            .. U.pop(id, "Put on a day", name, H.move_form(item, id, env) .. H.page_link(item.url)) .. "</span>"
    end
    local said = {}
    said[#said + 1] = owner_name(row, view.owners) or item.with
    said[#said + 1] = about
    local whose = H.whose_html(item, env, scope .. "-" .. U.int(row.id))
    return '<li class="fh-item" data-key="todo:' .. U.int(row.id) .. '">'
        .. (env.can_write and U.tick({ op = "done", rule = TODO, id = row.id, due = due }, name) or "")
        .. '<span class="fh-item__main">' .. (env.can_write and H.name_link(item.url, name, scope .. "-" .. U.int(row.id)) or U.link(item.url, name)) .. "</span>"
        .. ((#said > 0 or whose) and ('<span class="fh-item__meta">' .. (#said > 0 and ("<span>" .. esc(table.concat(said, ", ")) .. "</span>") or "") .. (whose or "") .. "</span>") or "") .. actions .. "</li>"
end

-- To-dos a week left open. For a past week: what was due in it. For the coming
-- week: what is late now, and on a weekend also what is due today.
function W.left_open(rows, view)
    local out, today = {}, view.today
    local from, to
    if view.monday < D.week_start(today) then
        from, to = view.monday, view.monday < today and D.add(view.monday, 7) or nil
    elseif view.monday == D.add(D.week_start(today), 7) then
        from, to = "", view.weekend and D.add(today, 1) or today
    else
        return out
    end
    for _, row in ipairs(rows) do
        local due = type(row.meta) == "table" and type(row.meta.due) == "string" and row.meta.due:sub(1, 10) or ""
        if D.parse(due) and due >= from and due < to and row.meta.status ~= "done" then out[#out + 1] = row end
    end
    return out
end

-- What the weeks after hold and may need something done now. What comes every week or two is
-- left out, and so are bins and the second day of a trip.
W.AHEAD, W.AHEAD_SHOWN = 28, 12
function W.later_html(view)
    -- What needs work now first; what only takes place below it.
    local rows, dates, seen, count = {}, {}, {}, 0
    for _, item in ipairs(view.later) do
        local often = D.REPEAT_DAYS[item.repeats or ""] or item.repeats == "weekdays"
        if often and item.starts then
            often = false
            item.reason = "Next"
        end
        if not often and item.rule ~= "bin_day" and not seen[item.key] and not item.late and not (item.first and item.first ~= item.date) then
            seen[item.key], count = true, count + 1
            if count <= W.AHEAD_SHOWN then
                local list = (item.rule == "event_date" or item.starts) and dates or rows
                list[#list + 1] = H.item_html(item, view.env, "up")
            end
        end
    end
    if count == 0 then return "" end
    return U.section("later", "The four weeks after", (#rows > 0 and U.list(rows) or "")
        .. (#dates > 0 and (#rows > 0 and U.sub("Dates") or "") .. U.list(dates) or "")
        .. '<p>' .. U.link(H.UPCOMING_PATH, count > W.AHEAD_SHOWN and "See all, for 12 months" or "See the next 12 months") .. "</p>",
        { fold = true, count = count })
end

function W.left_html(view)
    local rows = W.left_open(view.data.todos.items, view)
    if #rows == 0 then return "" end
    local past = view.monday < view.today
    local to = past and view.today or view.monday
    local quick, items, ids = { past and "Today" or D.long(to):match("^%S+"), to }, {}, {}
    for _, row in ipairs(rows) do
        items[#items + 1] = todo_row(view, row, "left", "was due " .. D.short(row.meta.due, view.today), quick)
        ids[#ids + 1] = { id = row.id, due = row.meta.due }
    end
    local all = view.env.can_write and #rows > 1
        and ('<p class="fh-actions">' .. U.action("Move all to " .. (past and "today" or quick[1]), { op = "carry", date = to, items = ids }) .. "</p>") or ""
    return U.section("left", past and "Left undone that week" or "Still open", U.list(items) .. all, { fold = true, count = #rows })
end

-- The car and the doctor's follow-up, which are nobody's to-do and late all the same: with
-- the buttons they have under Needs attention.
function W.late_html(view)
    local now, rows = D.week_start(view.today), {}
    if view.monday ~= now and view.monday ~= D.add(now, 7) then return "" end
    for i, item in ipairs(H.late(view.today, view.data)) do rows[i] = H.item_html(item, view.env, "due") end
    return #rows > 0 and U.section("late", "Overdue", U.list(rows), { fold = true, count = #rows }) or ""
end

function W.tray_html(view)
    local entry = view.data.todos_undated
    local items = {}
    for _, row in ipairs(entry.items) do
        -- With one person chosen: theirs, and what is nobody's.
        if not view.person or not H.person_in(view.env, row.ownerId) or row.ownerId == view.person then items[#items + 1] = todo_row(view, row, "tray") end
    end
    local body = H.section_error(view.data, { "todos_undated" }) or ""
    if #items == 0 and body == "" then
        body = '<p class="fh-muted">Nothing is waiting. A to-do without a date shows up here, ready for a day.</p>'
    end
    local first = U.list({ unpack(items, 1, W.TRAY_SHOWN) })
    if #items > W.TRAY_SHOWN then
        first = first .. '<details class="fh-fold" id="tray-more"><summary>' .. (#items - W.TRAY_SHOWN) .. " more</summary>"
            .. U.list({ unpack(items, W.TRAY_SHOWN + 1) }) .. "</details>"
    end
    return U.section("tray", "To do, no date yet", body .. first
        .. H.truncation(view.data, { "todos_undated" }, { todos_undated = "to-dos" }))
end

-- ---------------------------------------------------------------------------
-- Dinners and what they need
-- ---------------------------------------------------------------------------

-- The grey line of an ingredient. What its tick adds stands above it, so here is only whom
-- that is for, and what there is already: "for Vegetable curry, besides the 2 on the list".
local function standing(f, line, have, missing, home)
    local Q, key = FH.amounts, line.key
    local free, other = f.free[key], f.others[key]
    local bought = f.got[key] and Q.minus(f.got[key], f.past[key])
    -- Where so much of it is, by itself and behind "besides the 2". Its own come first: what is on
    -- the list may be for the next dinner.
    local function where(q)
        if bought and not Q.missing(q, bought) then return "bought already", "you bought" end
        if f.picked[key] and not Q.missing(q, f.picked[key]) then return "in the basket", "in the basket" end
        local listed = Q.least(free, f.open[key])
        if listed and not Q.missing(q, listed) then return "already on the list", "on the list" end
        if free and not Q.missing(q, free) then
            local at = listed and "on the list and in the basket" or "in the basket"
            return at, at
        end
        if f.got[key] and not Q.missing(q, f.got[key]) then return "bought already", "you bought" end
        if f.home[key] then return "usually at home", "at home" end
        if f.got[key] and free then return "partly bought, partly on the list", "you bought or have on the list" end
        return "left out", "you left out"
    end
    -- What she left out because she has it is there for the first dinner, too.
    local there = Q.sum(have, f.left[key])
    local whom = FH.shopping.names(missing and there and (W.lacks_just(f, missing) or W.lacking(f, line, there)) or line.from)
    if home then return home .. ", for " .. whom end
    if not missing then
        local once_more = W.once_more(f, line)
        return where(Q.read(line.text)) .. (once_more and Q.amounts(Q.least(free, f.open[key])) ~= "" and ", besides the " .. Q.amounts(Q.least(free, f.open[key])) .. " on the list" or "") .. ", for " .. whom
    end
    local besides = ""
    if have and #have.parts == 0 then
        besides = ", " .. where(have) .. " without an amount"
    elseif have then
        besides = ", besides the " .. Q.amounts(have) .. " " .. select(2, where(have))
    elseif other then
        local amount = Q.amounts(other.amount)
        besides = ", besides " .. (amount == "" and "what is" or "the " .. amount) .. " for " .. (other.more and "other dinners" or other.day and D.short(other.day) or "another week")
    end
    return "for " .. whom .. besides
end
W.standing = standing

local INGREDIENTS_HINT = 'rows="6" required maxlength="8000" placeholder="250 g red lentils&#10;2 carrots&#10;1 onion"'

local function text_area(id, name, extra, value)
    return '<textarea class="fh-input" id="' .. id .. '" name="' .. name .. '" ' .. extra .. ">" .. esc(value or "") .. "</textarea>"
end

-- The courses of a recipe in words; "dinner" is the main one, or none that was chosen.
W.WHAT_IT_IS = { { "dinner", "A dinner" }, { "starter", "A starter" }, { "side", "A side dish" }, { "dessert", "A dessert" }, { "baking", "A cake or other baking" },
    { "breakfast", "A breakfast" }, { "drink", "A drink" }, { "snack", "A snack" } }

-- The fields besides the name and the texts, which a new recipe and a changed one share. `parts` are those of
-- W.recipe_parts, or what is known of a new one.
function W.recipe_fields(id, parts, part)
    local link, servings, meal = parts.link, parts.servings, parts.meal or "dinner"
    local link_field = link and U.field(id .. "-link", "Link (optional)", U.input(id .. "-link", "link", "text", link, 'inputmode="url" maxlength="2000" autocapitalize="off" spellcheck="false" placeholder="https://"')) or ""
    if part == "link" then return link_field end
    local many = U.field(id .. "-servings", "For how many (optional)", U.input(id .. "-servings", "servings", "text", servings, 'inputmode="numeric" maxlength="20"'))
    if part == "many" then return many end
    local function minutes(name, label)
        return U.field(id .. "-" .. name, label, U.input(id .. "-" .. name, name .. "_minutes", "text", parts[name .. "_minutes"], 'inputmode="numeric" maxlength="20"'))
    end
    local kinds = {}
    for i, kind in ipairs(W.WHAT_IT_IS) do kinds[i] = U.option(kind[1], kind[2], meal == kind[1]) end
    -- Its name says so, and nobody has yet.
    if meal == "other" then table.insert(kinds, 1, U.option("other", "No dinner", true)) end
    return (part == "meal" and "" or many)
        .. minutes("prep", "Minutes to prepare it (optional)") .. minutes("cook", "Minutes to cook it (optional)")
        .. U.field(id .. "-meal", "What it is", U.select(id .. "-meal", "meal", table.concat(kinds)))
end

-- A new recipe with just what the shopping list needs. The dinners of the week that are
-- no recipe yet are one tap away.
local function recipe_form(view, other)
    if view.recipe_type == 0 then return "" end
    local dishes = {}
    for _, dish in ipairs(other) do
        local plain, many = W.for_people(dish)
        dishes[#dishes + 1] = '<button type="button" class="fh-btn" data-fh-fill="recipe-name"' .. (many and ' data-fh-many="' .. many .. '"' or "") .. ">" .. esc(plain) .. "</button>"
    end
    -- Somebody came to write down this one.
    local wanted = U.first_value(view.env.query.write)
    local link, _, words = W.link_of(wanted or "")
    -- Its link was typed as the dinner of this day.
    local day = link and D.parse(view.env.query.day) and U.first_value(view.env.query.day) or nil
    local write = (day or FH.util.contains(other, wanted)) and wanted
    if not write then link = nil end
    local guessed = link and words == ""
    if guessed then words = W.name_in_link(link) end
    local name, many = link and words or "", nil
    if write and not link then name, many = W.for_people(write) end
    -- "Goulash for 6" is written down for six, and any other for those at home. What a pasted recipe
    -- says about itself goes before a number nobody chose.
    local guess = many or write and not link and W.household(view.env) > 1 and W.household(view.env) or nil
    local line = W.read_line(view.env)
    -- Its address was pasted where an AI reads, which cannot open one.
    local ways = W.read_ways(view.env, { id = "recipe", link = link or (W.link_of(U.first_value(view.env.query.link) or "")) })
    return '<details class="fh-reveal" id="week-recipe"' .. ((write or line ~= "") and " open" or "") .. '><summary id="week-recipe-open" class="fh-btn">Write down a recipe</summary>' .. ways
        .. '<form id="recipe-form" data-fh-form="recipe_add" autocomplete="off"' .. (write and " data-fh-start" or "") .. " data-fh-closes data-fh-draft>" .. hidden("week", view.monday) .. (day and hidden("day", day) or link and hidden("dinner", write) or "") .. (guess and hidden("guess", guess) or "")
        .. '<div class="fh-draft" id="recipe-draft" hidden><p role="status">You had begun this one. It is not saved yet.</p><button type="button" class="fh-btn" data-fh-discard>Discard it</button></div>' .. line
        .. (#dishes > 0 and ('<div class="fh-ideas" role="group" aria-label="Take the name of a dinner"><p class="fh-muted">Dinners without a recipe:</p>'
            .. table.concat(dishes) .. "</div>") or "")
        .. U.field("recipe-name", "Name of the dish", U.input("recipe-name", "name", "text", name, 'required maxlength="200"' .. (guessed and " data-fh-guessed" or "") .. (day and ' aria-describedby="recipe-day"' or "")))
        .. (day and '<p class="fh-muted" id="recipe-day">It becomes the dinner on ' .. esc(D.short(day, view.today)) .. ".</p>" or "")
        .. (link and W.recipe_fields("recipe", { link = link }, "link") or "")
        -- Where the hub may open the page itself, it says so when that did not work.
        .. (link and not ways:find("data-fh-read-link", 1, true) and '<p class="fh-muted">Copy the ingredients from that page and paste them here, all at once.</p>' or "")
        .. W.read_seen(ways)
        .. U.field("recipe-ingredients", "Ingredients, one per line (now or later)", text_area("recipe-ingredients", "ingredients", (INGREDIENTS_HINT:gsub(" required", ""))))
        .. W.read_more("recipe", view.env, true)
        .. W.recipe_fields("recipe", { servings = guess and U.int(guess) }, "many")
        -- What can wait is folded: on a phone the button stands right below.
        .. '<details class="fh-fold" id="recipe-more"><summary id="recipe-more-open">' .. (link and "More: steps, photos, or a cake" or "More: steps, link, photos, or a cake") .. "</summary>"
        .. U.field("recipe-how", "How to make it (optional)", text_area("recipe-how", "how", 'rows="3" maxlength="15000"'))
        .. (link and "" or W.recipe_fields("recipe", { link = "" }, "link"))
        .. '<div class="fh-field">' .. U.photos_input("recipe-photos", "") .. "</div>"
        .. W.recipe_fields("recipe", {}, "meal") .. "</details>"
        .. '<button type="submit" class="fh-btn fh-btn--main" id="recipe-save">Save the recipe</button></form></details>' .. W.read_next(view.env)
end

-- With 2 tins on the list for the pasta and a chili that takes one more, the one is for the chili,
-- whichever comes first: the only dish that needs just as much as is missing, or nil.
function W.lacks_just(f, missing)
    local Q, found = FH.amounts, nil
    for _, day in ipairs(f.days) do
        for _, item in ipairs(day.gone and {} or day.items) do
            local q = Q.read(item)
            if q.key == missing.key and Q.alike(q, missing) and not Q.missing(q, missing) and not Q.missing(missing, q) then
                if found and found ~= day.name then return nil end
                found = day.name
            end
        end
    end
    return found and not W.others_add_up(f, missing, found) and { found } or nil
end

-- Whether some of the other dinners lack just as much together: 2 onions may be those of the pasta, or
-- the one of the soup and the one of the curry. Then all are named.
function W.others_add_up(f, missing, found)
    local Q, sums = FH.amounts, {}
    for _, day in ipairs(f.days) do
        for _, item in ipairs((day.gone or day.name == found) and {} or day.items) do
            local q = Q.read(item)
            if q.key == missing.key and Q.alike(q, missing) then
                for i = 1, math.min(#sums, 64) do sums[#sums + 1] = Q.sum(sums[i], q) end
                sums[#sums + 1] = q
            end
        end
    end
    for _, sum in ipairs(sums) do if not Q.missing(sum, missing) and not Q.missing(missing, sum) then return true end end
    return false
end

-- More than three of them have a tick each: "2 limes, juiced, ½ bunch coriander" is no sentence to decide by.
W.OFF_TICKS = 3
function W.ticks_off(id, names, picks, soon)
    local out = {}
    for i, name in ipairs(names) do
        out[i] = '<li><label class="fh-check"><input type="checkbox" id="' .. id .. "-" .. picks[i]:gsub("[^%w]", function(c) return string.format("_%x", c:byte()) end) .. '" name="picks[]" value="' .. esc(picks[i]) .. '" checked> '
            .. esc(name) .. "</label>" .. hidden("shown[]", picks[i]) .. "</li>"
    end
    return '<form class="fh-notice" id="' .. id .. '" data-fh-form="week_take_off"><p id="' .. id .. '-says">On the shopping list, but no dinner needs it ' .. (soon and "soon" or "any more") .. '. Untick what stays:</p>'
        .. '<ul class="fh-list" role="list" aria-labelledby="' .. id .. '-says">' .. table.concat(out) .. '</ul><button type="submit" class="fh-btn">Take the ticked ones off</button></form>'
end

-- What the old dinners left on the shopping list. It stands here until she decides.
local function leftover_html(view, f)
    local spare, later = W.leftover(f), false
    local out, keys = texts(spare)
    for _, c in ipairs(spare) do later = later or c.later end
    if #out == 0 then return "" end
    if #out > W.OFF_TICKS then
        for i, key in ipairs(keys) do keys[i] = view.monday .. " " .. key end
        return W.ticks_off("week-leftover", out, keys, later)
    end
    local op = { op = "week_take_off", week = view.monday, keys = keys }
    local leave = { op = "week_take_off", week = view.monday, keys = keys, leave = true }
    local list = #out > 1 and (table.concat(out, ", ", 1, #out - 1) .. " and " .. out[#out]) or out[1]
    return '<div class="fh-notice" id="week-leftover"><p>On the shopping list, but no dinner needs it ' .. (later and "soon" or "any more") .. ': ' .. esc(list) .. ".</p>"
        .. '<div class="fh-actions">' .. U.action(#out == 1 and "Take it off" or "Take them off", op) .. U.action("Leave on the list", leave) .. "</div></div>"
end

-- The same on the Shopping page, for this week and the next, as one line until it is opened: those
-- boxes mean "take it off", and the ones of the list "it is in the basket".
-- Of both together it is one notice.
function W.leftovers_html(env)
    local out, weeks = {}, weeks_shown(env).weeks
    local all, off, soon = {}, {}, true
    for _, monday in ipairs(FH.util.sorted_keys(weeks)) do
        local spare = W.leftover(food_shown(env, monday))
        local names, keys = texts(spare)
        for _, c in ipairs(spare) do soon = soon and c.later or false end
        for _, name in ipairs(names) do all[#all + 1] = name end
        if #names > 0 then
            off[#off + 1] = { week = monday, keys = keys }
        end
    end
    if #all == 0 then return "" end
    local function folded(html)
        return '<details class="fh-fold" id="shop-leftover"><summary id="shop-leftover-open">' .. #all
            .. (#all == 1 and " thing" or " things") .. " no dinner needs " .. (soon and "soon" or "any more") .. "</summary>" .. html .. "</details>"
    end
    if #off > 1 and #all > W.OFF_TICKS then
        local picks = {}
        for _, one in ipairs(off) do for _, key in ipairs(one.keys) do picks[#picks + 1] = one.week .. " " .. key end end
        return folded(W.ticks_off("shop-leftover-1", all, picks, soon))
    end
    if #off > 1 then
        return folded('<div class="fh-notice" id="shop-leftover-1"><p>On the shopping list, but no dinner needs it ' .. (soon and "soon" or "any more") .. ": " .. esc(FH.shopping.names(all)) .. ".</p>"
            .. '<div class="fh-actions">' .. U.action("Take them off", { op = "week_take_off", weeks = off }) .. U.action("Leave on the list", { op = "week_take_off", weeks = off, leave = true }) .. "</div></div>")
    end
    for i, monday in ipairs(FH.util.sorted_keys(weeks)) do
        local html = leftover_html({ monday = monday }, food_shown(env, monday))
        out[#out + 1] = html ~= "" and html:gsub('id="week%-leftover"', 'id="shop-leftover-' .. i .. '"') or nil
    end
    return folded(table.concat(out))
end

-- A recipe in the form that writes one, to be put right. What stands in several places of
-- it is changed on its own page. `open` is for somebody who came to do just that.
local function change_form(recipe, open, env)
    local id = (open and "recipe-" or "ing-") .. U.int(recipe.id)
    local parts, form, own = W.recipe_parts(recipe), id .. "-form", {}
    if not parts.ingredients then own[1] = "ingredients" end
    if not parts.how then own[#own + 1] = "steps" end
    -- One that has no ingredients yet can be read, on the page that is there to change it.
    local bare = open and parts.ingredients == ""
    local ways = bare and W.read_ways(env, { id = id, link = parts.link, note = recipe }) or ""
    return ways .. '<details class="fh-reveal" id="' .. id .. '"' .. (open and " open" or "") .. '><summary id="' .. id .. '-open" class="fh-btn">' .. (open and "Change " or "") .. esc(recipe.name) .. "</summary>"
        .. '<form id="' .. form .. '" aria-label="Change ' .. esc(recipe.name) .. '" data-fh-form="recipe_change" autocomplete="off" data-fh-args="' .. esc(FH.json.encode({ id = recipe.id, form = form })) .. '" data-fh-partial data-fh-guard data-fh-closes' .. (open and " data-fh-draft>" or ">")
        .. (open and '<div class="fh-draft" id="' .. id .. '-draft" hidden><p role="status">Your changes are not saved yet.</p><button type="button" class="fh-btn" data-fh-discard>Discard them</button></div>' .. FH.from_recipes.back_fields(env) or "") .. (bare and W.read_line(env) or "")
        .. U.field(id .. "-name", "Name of the dish", U.input(id .. "-name", "name", "text", recipe.name, 'required maxlength="200"'))
        .. (parts.ingredients == "" and W.recipe_photos(recipe.id, recipe.name) or "") .. W.read_seen(ways)
        .. (parts.ingredients and U.field(id .. "-text", "Ingredients, one per line", text_area(id .. "-text", "ingredients", parts.ingredients ~= "" and INGREDIENTS_HINT or INGREDIENTS_HINT:gsub(" required", ""), parts.ingredients)) or "") .. (bare and W.read_more(id, env, parts.link == "" and #FH.memories.held("note", recipe.id) == 0) or "")
        .. W.recipe_fields(id, parts, "rest")
        .. (parts.how and U.field(id .. "-how", "How to make it (optional)", text_area(id .. "-how", "how", 'rows="' .. (open and 8 or 3) .. '" maxlength="15000"', parts.how)) or "")
        .. W.recipe_fields(id, parts, "link")
        .. '<div class="fh-field">' .. U.photos_input(id .. "-photos", "") .. "</div>"
        .. (#own > 0 and ('<p class="fh-muted">Its ' .. table.concat(own, " and ") .. " stand in several places: " .. U.link(FH.core.entity_url("note", U.int(recipe.id)), "change them on the page of the recipe") .. ".</p>") or "")
        .. '<button type="submit" class="fh-btn fh-btn--main">Save the recipe</button></form></details>'
end

-- The page of one recipe that is changed. She came from its own page or from a message, and once it
-- is saved the ways on are there, and not a week she did not ask for.
function W.change_html(env, id)
    local version = A.version()
    local head = FH.rules.entity_clause("recipe", env.tax)
    local note = head and fetch("recipes", head .. " AND id = " .. U.int(id)).items[1] and read_recipes({ [id] = true })[id] or nil
    local week = D.parse(env.query.week) and D.week_start(env.query.week) or nil
    local list = FH.from_recipes.way_back(env)
    local back = note and U.link(FH.core.entity_url("note", U.int(id)), "Back to the recipe", "fh-btn") or ""
    local ways = (list and U.link(list, "Back to the shopping list", "fh-btn fh-btn--main") or "") .. (week and "" or back) .. U.link(W.url(week or env.today, "dinners"), week and week ~= D.week_start(env.today) and "Back to the dinners of " .. W.span(week, env.today) or "Dinners of the week", week and "fh-btn fh-btn--main" or "fh-btn")
        .. (week and back or "") .. U.link(W.PATH .. "?recipes=1", "All recipes", "fh-btn")
        .. (note and U.action("Delete this recipe", { op = "delete", carrier = "recipe", id = note.id }, { name = note.name }) or "")
    return '<div data-fh-watch data-fh-version="' .. version .. '">' .. U.section("change", "Change a recipe",
        W.read_next(env) .. (note and change_form(note, true, env) or '<p class="fh-muted">That recipe is gone.</p>') .. '<div class="fh-actions">' .. ways .. "</div>") .. "</div>"
end

local function corrections_html(f)
    local out, seen = {}, {}
    for _, day in ipairs(f.days) do
        for _, recipe in ipairs(not day.gone and f.dishes[day.name:lower()].rows or {}) do
            local note = not seen[recipe.id] and f.notes[recipe.id]
            seen[recipe.id] = true
            if note and #W.ingredients(note) > 0 then out[#out + 1] = change_form(note) end
        end
    end
    return #out > 0 and ('<div class="fh-correct"><p class="fh-muted">An ingredient is wrong or missing? Correct the recipe:</p>' .. table.concat(out) .. "</div>") or ""
end

-- "Lentil soup / pasta" is planned, and "Pasta with tomato sauce" is among the recipes.
function W.near_html(view, dish)
    local read = view.food.dishes[dish:lower()]
    if not read.known then return "" end
    local near, out = W.meant(dish, read, view.all), {}
    for i = 1, math.min(#near, W.IDEAS) do
        local op = { op = "dinners", week = view.monday }
        for _, day in ipairs(view.days) do
            if day.iso >= view.today and (view.dinners[day.iso] or ""):lower() == dish:lower() then
                op[day.key], op["was_" .. day.key] = near[i].dish, view.dinners[day.iso]
            end
        end
        out[i] = U.action(near[i].name, op, { name = "in place of " .. dish })
    end
    if #out == 0 then return "" end
    return '<div class="fh-ideas fh-ideas--row" role="group" aria-label="Recipes like ' .. esc(dish) .. '"><p class="fh-muted">' .. esc(dish) .. ". Did you mean:</p>" .. table.concat(out) .. "</div>"
end

-- The recipes that do not say for how many they are, where a dinner does, with the way to the form.
function W.unsized_html(f)
    local out, told = {}, {}
    for _, day in ipairs(f.days) do
        local recipe = not day.gone and f.dishes[day.name:lower()].unsized
        if recipe and not told[recipe.id] then
            -- Said right here, and the plan stays in sight.
            local id = "unsized-" .. U.int(recipe.id)
            out[#out + 1] = '<form class="fh-unsized" id="' .. id .. '" data-fh-form="recipe_change" autocomplete="off" data-fh-args="' .. esc(FH.json.encode({ id = recipe.id, was_servings = "" })) .. '"><p>' .. esc(W.unsized_text(recipe.name))
                .. '</p><label for="' .. id .. '-n">For how many is it?<span class="fh-sr-only"> ' .. esc(recipe.name) .. "</span></label> "
                .. U.input(id .. "-n", "servings", "text", nil, 'inputmode="numeric" required maxlength="20"') .. '<button type="submit" class="fh-btn">Save</button></form>'
            told[recipe.id] = true
        end
    end
    return table.concat(out)
end

local function shopping_html(view)
    local f = view.food
    -- What is missing, and what is settled one way or the other.
    local out, rows, rest = { leftover_html(view, f) }, {}, {}
    local assumed = W.assumed(f)
    -- What no list of ingredients can speak for has its own lines below.
    local bare, names, told = W.bare_of(view), {}, {}
    for _, row in ipairs(bare) do if not row.empty then names[#names + 1] = row.dish end end
    for _, line in ipairs(f.lines) do
        -- Named after the ingredient: when the dinners change, a box she unticked is
        -- found again, not the one that took its place.
        local box = "shop-" .. line.key:gsub("[^%w]", function(c) return string.format("_%x", c:byte()) end)
        local have, missing = supply(f, line)
        local home = missing and W.at_home(f, line)
        -- What the tick adds.
        local label = FH.amounts.uncut((missing or W.once_more(f, line) or FH.amounts.whole(FH.amounts.read(line.text))).label)
        local into = missing and not home and rows or rest
        into[#into + 1] = '<li><label class="fh-check"><input type="checkbox" id="' .. box .. '" name="items[]" value="' .. esc(label) .. '"'
            .. (into == rows and " checked" or "") .. "> <strong>" .. esc(label) .. '</strong> <span class="fh-muted">' .. esc(standing(f, line, have, missing, home)) .. "</span>"
            .. W.allergy_html(view.env, { line.text }) .. "</label>"
            .. hidden("shown[]", line.key) .. "</li>"
    end
    -- The pizza is shopped for in the same go, by its name. Not ticked: the button counts what is ticked,
    -- and "raclette with grandma" is nothing to buy.
    local ready = {}
    for i, row in ipairs(#rows + #rest > 0 and W.by_name_only(view.env, bare) or {}) do
        ready[i] = '<li><label class="fh-check"><input type="checkbox" id="shop-dish-' .. row.dish:lower():gsub("[^%w]", function(c) return string.format("_%x", c:byte()) end) .. '" name="dishes[]" value="' .. esc(row.dish) .. '"> <strong>'
            .. esc(row.dish) .. '</strong> <span class="fh-muted">by its name</span>' .. W.allergy_html(view.env, { row.dish, named = true }) .. "</label></li>"
    end
    local named_only = #ready > 0 and '<p id="week-shop-named">' .. (#ready == 1 and "A dinner without a recipe. Tick it to buy it as it is:" or "Dinners without a recipe. Tick what you buy as it is:")
        .. '</p><ul class="fh-list" role="list" id="week-shop-dishes" aria-labelledby="week-shop-named">' .. table.concat(ready) .. "</ul>" or ""
    local away = {}
    for i, one in ipairs(f.away) do away[i] = D.short(one.iso, view.today) .. " " .. A.brief(one.dish) end
    away = #away > 0 and '<p class="fh-muted" id="week-shop-away">Not counted, because nobody is at home: ' .. esc(FH.shopping.names(away)) .. ".</p>" or ""
    if #rows + #rest == 0 then out[#out + 1] = away end
    if #rows + #rest > 0 then
        local short, settled = #rows, '<ul class="fh-list" role="list">' .. table.concat(rest) .. "</ul>"
        -- Seventeen rows are no list to look three things up in.
        if short > 0 and #rest > 0 then
            settled = '<ul class="fh-list" role="list">' .. table.concat(rows) .. '</ul><details class="fh-fold" id="week-shop-rest"><summary>' .. #rest
                .. " already on the list or at home</summary>" .. settled .. "</details>"
        elseif short > 0 then
            settled = '<ul class="fh-list" role="list">' .. table.concat(rows) .. "</ul>"
        end
        out[#out + 1] = '<details class="fh-reveal' .. (short > 0 and " fh-reveal--short" or "") .. '" id="week-shop"><summary id="week-shop-open" class="fh-btn" data-fh-uncovered>'
            .. (short > 0 and ("Check ingredients (" .. short .. " missing)") or #bare > 0 and "Check ingredients" or "Ingredients: nothing is missing") .. (assumed and short == 0 and esc(" (usually at home: " .. assumed .. ")") or "") .. "</summary>"
            .. W.unsized_html(f) .. '<form id="week-shop-form" data-fh-form="week_shop" data-fh-closes>'
            .. (view.plan and hidden("plan", U.int(view.plan.id)) or "")
            .. (short > 0 and "<p>Untick what you have at home.</p>" or "<p>Tick what you need once more.</p>")
            .. away .. W.sized_html(view) .. W.no_guarantee(view.env) .. settled .. named_only
            .. '<button type="submit" class="fh-btn fh-btn--main">Add the ticked ones to the list</button></form>'
            .. corrections_html(f) .. "</details>"
    end
    out[#out + 1] = W.bare_html(view.env, bare, "week-bare")
    for _, day in ipairs(f.days) do
        if not day.gone and not told[day.name] then out[#out + 1] = W.near_html(view, day.name) end
        told[day.name] = true
    end
    out[#out + 1] = recipe_form(view, names)
    return table.concat(out)
end

-- What else there is that evening, in the words of the grid above: "17:00 Climbing (Lena)", a shift,
-- or the trip they are on. "" for a free one.
W.EVENING, W.EVENING_SHOWN = "15:00", 3
function W.evening_text(view, iso)
    local off = view.food and view.food.off[iso]
    if off then return off.trip end
    local out, more = {}, 0
    for _, item in ipairs(view.items) do
        local late = item.rule == "event_date" and item.date == iso and not item.skipped
            and (not item.time or item.time >= W.EVENING or (item.time_to or "") > W.EVENING or item.time_to and item.time_to < item.time or item.time >= "12:00" and FH.capture.only_shift(FH.when.words_of(item.title), view.env.people))
        if late and #out < W.EVENING_SHOWN then
            local who = H.person_in(view.env, item.owner_id)
            local in_it = who and item.title:lower():find(who.short:lower(), 1, true)
            out[#out + 1] = (item.time and item.time .. " " or "") .. A.brief(item.title) .. (who and not in_it and " (" .. who.short .. ")" or "")
        elseif late then
            more = more + 1
        end
    end
    return table.concat(out, ", ") .. (more > 0 and " and " .. more .. " more" or "")
end

local function dinners_html(view)
    local rows, last, empty = {}, 0, nil
    for i, day in ipairs(view.days) do
        if day.iso >= view.today then
            last = i
            local id, dish = "plan-" .. day.key, view.dinners[day.iso]
            local off = view.food and view.food.off[day.iso] ~= nil
            empty = empty or not dish and not off and day or nil
            local evening = W.evening_text(view, day.iso)
            local long = D.long(day.iso)
            rows[#rows + 1] = '<div class="fh-plan__day"><label for="' .. id .. '"><span aria-hidden="true">' .. esc(day_label(day.iso)) .. '</span><span class="fh-sr-only">' .. esc(long) .. "</span></label>"
                .. dinner_input(id, day.key, dish, evening ~= "" and id .. "-evening" or nil, off) .. (evening ~= "" and '<small class="fh-muted fh-plan__evening" id="' .. id .. '-evening">' .. esc(evening) .. "</small>" or "") .. W.again_html(view.series, day.iso) .. (dish and view.food and W.dish_hints(view.env, dish, view.items_of) or "") .. "</div>"
        end
    end
    if last == 0 or not view.env.can_write then return "" end
    -- A few recipes for the first day without a dinner, or the one she goes to. With a dinner on
    -- every day they wait for the panel of one of them, and are all there then: it leads here for
    -- what it does not show.
    local target, ideas = empty or view.days[last], {}
    local few, more, fresh = W.ideas_for(view, empty or { iso = "" })
    for i, idea in ipairs(few) do ideas[i] = W.idea_html(view, idea, target):gsub("^<button", '<button id="plan-idea-' .. i .. '"') end
    ideas = #ideas > 0 and ('<div class="fh-ideas fh-ideas--row" role="group" aria-labelledby="plan-ideas" data-fh-ideas="' .. target.key .. '"' .. (empty and "" or " hidden") .. '><p class="fh-muted" id="plan-ideas">Ideas for <span>'
        .. D.long(target.iso):match("^%S+") .. "</span>" .. (fresh and ", not had lately" or "") .. ":</p>" .. table.concat(ideas)
        .. W.more_ideas(view, target, more, "plan-more") .. "</div>") or ""
    -- Every day is saved as she leaves it. The button is there for Enter, which a form
    -- of several fields only knows with one.
    return U.section("dinners", view.is_now and "Dinners" or "Dinners, " .. W.span(view.monday, view.today), '<p class="fh-muted fh-plan__hint">' .. (#view.all == 0
            and "Any words will do, and each day is saved as you go. A dish with a recipe can put its ingredients on the shopping list."
            or "Each day is saved as you go. “Pizza every Friday” and “Lentil soup for 8” work, too.") .. "</p>" .. (#view.all > 0 and '<p class="fh-plan__all">' .. U.link(W.PATH .. "?recipes=1", "All recipes (" .. #view.all .. ")", "fh-btn") .. "</p>" or "") .. (view.monday >= D.week_start(view.today) and W.ending_html(view.env, view.series, nil, view.monday) or "") .. ideas .. W.ask_ideas_html(view)
        .. '<form class="fh-plan" id="plan-form" data-fh-form="dinners" data-fh-autosave data-fh-args="'
        .. esc(FH.json.encode({ week = view.monday })) .. '">' .. table.concat(rows) .. '<button type="submit" hidden>Save</button></form>'
        .. '<p class="fh-plan__next">' .. U.link(W.url(D.add(view.monday, 7), "dinners"), (view.is_now and "Dinners of next week" or "Dinners of " .. W.span(D.add(view.monday, 7), view.today))):gsub("^<a", '<a id="plan-next"') .. "</p>"
        .. shopping_html(view))
end

-- Came from a recipe: one tap puts it on a day.
local function pick_html(view)
    local id = view.env.can_write and U.positive_int(view.env.query.recipe)
    if not id then return "" end
    local row = nil
    for _, r in ipairs(view.all) do row = r.id == id and r or row end
    if not row then return "" end
    local days = {}
    for _, day in ipairs(view.days) do
        if day.iso >= view.today then
            local dish = view.dinners[day.iso]
            days[#days + 1] = U.action(day_label(day.iso), { op = "dinners", week = view.monday, [day.key] = row.name, ["was_" .. day.key] = dish or "" }, {
                name = dish and (row.name .. " in place of " .. dish) or row.name, pressed = dish ~= nil and dish:lower() == row.name:lower(),
                html = "<span>" .. esc(day_label(day.iso)) .. "</span>" .. (dish and (" <small>" .. (dish:lower() ~= row.name:lower() and "instead of " or "") .. esc(dish) .. "</small>") or ""),
            })
        end
    end
    days[#days + 1] = '<a class="fh-btn" href="' .. esc(W.url(D.add(view.monday, 7), "pick", row.id)) .. '">Next week</a>'
    local mark = ""
    for _, group in ipairs({ view.recipe_ideas or {}, view.other_ideas or {} }) do
        for _, idea in ipairs(group) do if idea.id == id and idea.allergy ~= "" then mark = idea.allergy or "" end end
    end
    local shop = W.shop_action(row.id, "Put its ingredients on the list", row.name)
    return U.section("pick", "Which day for " .. row.name .. "?", (mark ~= "" and '<p class="fh-actions">' .. mark .. "</p>" or "")
        .. '<div class="fh-actions" role="group" aria-label="Day">' .. table.concat(days) .. "</div>"
        .. '<p class="fh-muted">Or without a day:</p><p class="fh-actions">' .. shop .. FH.from_recipes.google_html(view.env, row.id) .. "</p>")
end

-- ---------------------------------------------------------------------------
-- The page
-- ---------------------------------------------------------------------------

function W.monday_of(v, today)
    v = U.first_value(v)
    local year = type(v) == "string" and #v == 10 and D.parse(v)
    if not year or year <= D.MIN_YEAR or year >= D.MAX_YEAR then v = today end
    return D.week_start(v)
end

-- "21 to 27 December"
function W.span(monday, today)
    local sunday = D.add(monday, 6)
    local y1, m1, d1 = D.parse(monday)
    local y2, m2, d2 = D.parse(sunday)
    local span = d1 .. (m1 ~= m2 and (" " .. D.MONTH_NAMES[m1]) or "") .. " to " .. d2 .. " " .. D.MONTH_NAMES[m2]
        .. ((y1 ~= y2 or y1 ~= D.parse(today)) and (" " .. y2) or "")
    return span
end

-- "This week, 21 to 27 December".
function W.title(monday, today)
    local off = D.diff(D.week_start(today), monday)
    local name = off == 0 and "This week" or off == 7 and "Next week" or off == -7 and "Last week" or "Week"
    return name .. ", " .. W.span(monday, today)
end

local DATED = { "persons", "events", "trips", "contracts", "vehicles", "projects", "id_documents", "receipts", "itineraries",
    "visit_logs", "todos", "residences" }

-- All the recipes, to read through: what they need, for how many, and whom they do not agree with.
W.FIND_FROM = 12
function W.recipes_html(env)
    local out, all, version = {}, all_recipes(env.tax), A.version()
    env.allergies = env.allergies or W.allergies(env.people)
    for from = 1, #all, 100 do
        local ids = {}
        for i = from, math.min(from + 99, #all) do ids[all[i].id] = true end
        local notes = read_recipes(ids)
        for i = from, math.min(from + 99, #all) do
            local note = notes[all[i].id] or all[i]
            local items, serves, words = W.ingredients(note), W.servings(note), {}
            for n, item in ipairs(items) do words[n] = FH.amounts.read(item).plain end
            out[i] = '<li><p class="fh-recipe__name">' .. U.link(FH.core.entity_url("note", U.int(note.id)), note.name) .. (serves and ' <span class="fh-muted">for ' .. U.int(serves) .. "</span>" or "")
                .. W.allergy_html(env, W.texts(note.name, items, W.said_in(note))) .. '</p><p class="fh-muted">' .. (#words > 0 and esc(table.concat(words, ", ")) or "No ingredients yet") .. "</p>"
                .. (env.can_write and '<div class="fh-recipe__do">' .. (#items > 0 and W.is_sweet(note) and W.shop_action(note.id, "Onto the list", "the ingredients of " .. note.name) or "")
                    .. U.link(W.PATH .. "?recipe=" .. U.int(note.id) .. "#pick", "Plan it", "fh-btn")
                    .. (#items == 0 and U.link(W.change_url(note.id), "Add ingredients", "fh-btn") or "") .. "</div>" or "") .. "</li>"
        end
    end
    return '<div data-fh-watch data-fh-version="' .. version .. '">' .. U.section("recipes", "Recipes (" .. #all .. ")", '<div class="fh-actions">' .. U.link(W.url(env.today, "dinners"), "Back to the dinners", "fh-btn")
        .. "</div>" .. (env.can_write and recipe_form({ env = env, today = env.today, monday = D.week_start(env.today), all = {}, recipe_type = FH.core.carrier_id(env.tax, "recipe") or 0 }, {}) or "")
        .. (#all > W.FIND_FROM and U.field("recipes-find", "Find a recipe, by name or ingredient", U.input("recipes-find", "find", "search", "", 'data-fh-find="recipes-list" autocomplete="off" maxlength="60"'))
            .. '<p class="fh-muted" id="recipes-find-says" role="status"></p>' or "")
        .. (#all > 0 and '<ul class="fh-recipes" role="list" id="recipes-list">' .. table.concat(out) .. "</ul>" .. W.no_guarantee(env) or '<p class="fh-muted">No recipe yet.</p>')) .. "</div>"
end

function W.body(env)
    if U.first_value(env.query.recipes) then return W.recipes_html(env) end
    local change = env.can_write and U.positive_int(env.query.change)
    if change then return W.change_html(env, change) end
    -- Read before anything else, so that a change in between is noticed the next time.
    local tax, today, version = env.tax, env.today, A.version()
    local monday = W.monday_of(env.query.week, today)
    local stop, now = D.add(monday, 7), D.week_start(today)
    local only = { todos_undated = true }
    for _, key in ipairs(DATED) do only[key] = true end
    only.bin_chores = true
    local ahead = monday >= now and D.add(stop, W.AHEAD) or stop
    local list = H.queries(tax, today, { only = only, ahead = 1, grid_from = monday, grid_to = ahead })
    local todo_head = FH.rules.entity_clause("todo", tax)
    -- Done early or late, up to two weeks, a job still stands in the week it was due.
    list[#list + 1] = { key = "done", kind = "items", query = (todo_head or "type = note AND id = 0")
        .. ' AND meta.done_on != "" AND meta.done_on >= ' .. D.lit(D.add(monday, -14)) .. " AND (meta.done_on < " .. D.lit(D.add(stop, 14)) .. ' OR meta.repeats != "") ORDER BY meta.done_on ASC' }
    -- The days around today say what was had lately, or will be soon. A dinner can move to
    -- the week after.
    local soon = D.add(today, 8)
    local after = D.add(stop, 7)
    local far = D.add(now, W.FAR)
    after = soon > after and soon or after
    local plans = W.plans_query(tax, D.add(monday, -W.LOOK_BACK), far > after and far or after)
    if plans then list[#list + 1] = { key = "plans", kind = "items", query = plans } end
    -- A to-do whose rounds of this week were called off may be due long after it by now.
    for _, q in ipairs(list) do
        if q.key == "todos" and todo_head then
            q.query = q.query:gsub(" AND meta%.due < (%S+)", ' AND (meta.due < %1 OR meta.called_off != "")', 1)
        end
    end
    local data = H.fetch(list)
    H.leave_away(env, data)
    for _, key in ipairs({ "todos", "todos_undated", "plans" }) do data[key] = data[key] or { items = {} } end
    local all = all_recipes(tax)
    W.follow_names(data.plans.items, W.by_name(all))

    -- Beyond those only what comes back counts.
    local dinners_near = W.dinners(data.plans.items)
    local series = W.series(dinners_near, today)
    for iso in pairs(dinners_near) do if iso >= after then dinners_near[iso] = nil end end

    local view = {
        env = env, data = data, today = today, monday = monday, days = days_of(monday), is_now = monday == now, weekend = D.diff(now, today) >= 5,
        owners = H.owners(data), items = H.agenda(today, data, monday, stop), later = ahead > stop and H.agenda(today, data, stop, ahead) or {}, dinners = dinners_near, series = series,
        all = all, recipe_type = FH.core.carrier_id(tax, "recipe") or 0,
    }
    view.plans = {}
    for _, row in ipairs(by_id(data.plans.items)) do
        if type(row.meta) == "table" and D.week_start(row.meta.week_of) == monday then view.plans[#view.plans + 1] = row end
    end
    view.plan = view.plans[1]
    local person = H.person_in(env, U.positive_int(env.query.person))
    view.person = person and person.home and person.id or nil
    view.skip = U.positive_int(env.query.skip)
    view.recipes = W.by_name(view.all)
    view.food = (view.plan or env.can_write) and W.food(env, view.plans, monday, view.recipes)
    view.items_of = view.food and view.food.items or {}
    add_ideas(view)
    -- "Put on a day" and the Change panels offer the days on screen, from today on.
    env.move_days = {}
    local first = monday > today and monday or today
    for i = 0, 6 do
        local iso = D.add(first, i)
        env.move_days[i + 1] = { iso == today and "Today" or iso == D.add(today, 1) and "Tomorrow" or day_label(iso), iso }
    end

    local recipe = U.positive_int(env.query.recipe)
    local before = D.add(monday, -7)
    local planning = view.is_now and view.weekend
    -- Another week opens at its days, and not at the top of the page again.
    local function to_week(iso, label, class) return U.link(W.url(iso, "weeks", recipe, view.person), label, class) end
    local nav = {
        to_week(before, before == now and "This week" or "Previous week", "fh-btn"),
        not view.is_now and before ~= now and stop ~= now and to_week(now, "This week", "fh-btn") or "",
        to_week(stop, planning and "Plan next week" or view.is_now and "Next week" or stop == now and "This week"
            or "Following week", planning and "fh-btn fh-btn--main" or "fh-btn"),
        env.can_write and stop > today and U.link("#dinners", "Dinners", "fh-btn fh-week__jump") or "",
    }
    local tray = env.can_write and W.tray_html(view) or ""
    local dinners = dinners_html(view)
    local side = (tray ~= "" and dinners ~= "") and ('<div class="fh-cols"><div>' .. tray .. "</div><div>" .. dinners .. "</div></div>") or (tray .. dinners)
    return '<div class="fh-week__top" id="weeks"><nav class="fh-actions fh-week__nav" aria-label="Choose a week" data-fh-watch data-fh-version="' .. version .. '">' .. table.concat(nav) .. "</nav>"
        .. '<div class="fh-week__open">' .. W.late_html(view) .. W.left_html(view) .. "</div></div>" .. pick_html(view)
        .. U.section("week", W.title(monday, today), (H.section_error(data, DATED) or H.section_error(data, { "plans" }) or "") .. grid_html(view)
            .. H.truncation(data, { "todos" }, { todos = "to-dos" }) .. H.removed_html(env, D.diff(now, monday) > 7))
        .. FH.memories.week_line(env, monday) .. side .. W.later_html(view)
        .. (env.can_write and recipe_names(env, view) or "")
end

FH.css.add([[
.fh-shop__off{margin:.25rem 0 .5rem}
.fh-week__nav{margin:0 0 .75rem}
.fh-dinner{margin:.15rem 0 .35rem}
.fh-dinner a:not(.fh-btn){display:inline-block;padding:.55rem 0}
.fh-dinner__label{font-size:.75rem;font-weight:600;color:var(--fh-warn-ink);background:var(--fh-warn-bg);border-radius:.375rem;padding:.1rem .45rem;margin-right:.25rem;flex:none;white-space:nowrap}
.fh-week__dinner{display:flex;align-items:center;gap:.25rem;margin:0}
.fh-week__dinner .fh-pop--quiet{margin-left:auto;flex:none}.fh-week__dinner .fh-dinner__dish{min-width:0;overflow-wrap:anywhere}.fh-week__dinner .fh-allergy{white-space:normal}
.fh-dinner{overflow-wrap:anywhere}
.fh-dinnerline{display:flex;align-items:center;gap:.25rem}
.fh-dinnerline .fh-dinner{flex:1 1 auto;min-width:0}
.fh-need{display:flex;align-items:center;gap:.75rem;margin:0 0 .5rem}
.fh-need p{margin:0;min-width:0;overflow-wrap:anywhere}
.fh-need:has(.fh-actions){flex-wrap:wrap;row-gap:.35rem}.fh-need:has(.fh-actions) p{flex:1 1 100%}.fh-need .fh-actions{margin:0}
.fh-need .fh-btn{flex:none}
.fh-need__look[open]{flex:1 0 100%}.fh-need .fh-need__look{margin:0}.fh-need__look form p{flex:none;margin:.5rem 0}.fh-need__look[open]+*{display:none}
.fh-hub input[name=servings],.fh-hub input[name$=_minutes]{max-width:7rem}
.fh-correct{display:flex;flex-wrap:wrap;gap:0 .35rem;margin:.75rem 0 0}
.fh-unsized{display:flex;flex-wrap:wrap;align-items:center;gap:.35rem .5rem;margin:.5rem 0}
.fh-unsized p{flex:1 0 100%;margin:0}
.fh-unsized .fh-input{width:5rem}
.fh-correct p{flex:1 0 100%;margin:0 0 .35rem;font-size:.8125rem}
.fh-correct .fh-reveal[open]{flex:1 0 100%}
.fh-ideas{display:flex;flex-wrap:wrap;align-items:flex-start;gap:.35rem;scroll-margin-top:9rem}.fh-ideas[hidden]{display:none}
.fh-ideas[data-fh-ideas]:not([hidden]){display:grid;grid-template-columns:repeat(auto-fill,minmax(min(9.5rem,100%),1fr))}.fh-ideas[data-fh-ideas]>:is(p,details){grid-column:1/-1}.fh-ideas[data-fh-ideas]>.fh-btn{height:100%;box-sizing:border-box;flex-direction:column;justify-content:center;gap:0;padding-inline:.5rem}
.fh-ideas p{flex:1 0 100%;min-width:0;margin:0;font-size:.8125rem;overflow-wrap:anywhere}
.fh-hub :is(.fh-ideas,.fh-actions,.fh-correct,.fh-reveal,.fh-pop__body,.fh-toast) .fh-btn{max-width:100%;overflow-wrap:anywhere}
.fh-hub .fh-btn .fh-day,.fh-ideas .fh-btn>small:not(.fh-swap){white-space:nowrap}
.fh-recipes{list-style:none;margin:0;padding:0}.fh-recipes li{display:grid;grid-template-columns:minmax(0,1fr) auto;align-items:center;gap:0 .75rem;padding:.5rem 0;border-top:1px solid var(--fh-line)}
.fh-hub .fh-recipes p{margin:0;grid-column:1;overflow-wrap:anywhere}.fh-recipe__do{grid-column:2;grid-row:1/3;display:grid;gap:.35rem}.fh-hub #recipes .fh-reveal{margin-top:.5rem}.fh-recipe__name a{display:inline-block;padding:.35rem 0;font-weight:600}.fh-recipe__name .fh-allergy{margin-left:.4rem}
.fh-week__labels,.fh-week__plus{display:none}
#late .fh-count{background:var(--fh-bad-bg);color:var(--fh-bad-ink)}
.fh-jump{position:sticky;top:2.25rem;z-index:10;background:var(--fh-surface);border-bottom:1px solid var(--fh-line);margin:0 0 .5rem}
.fh-jump ul{display:grid;grid-template-columns:repeat(7,minmax(0,1fr));list-style:none;margin:0;padding:0}
.fh-jump a{display:flex;flex-direction:column;align-items:center;justify-content:center;min-height:2.75rem;box-sizing:border-box;text-decoration:none;font-size:.8125rem;line-height:1.2;border:0;border-radius:0;border-bottom:3px solid transparent}
.fh-jump a span+span{font-size:.9375rem;font-weight:600}
.fh-jump a[aria-current]{color:var(--fh-info-ink);border-bottom-color:var(--fh-info-ink);font-weight:700}
.fh-jump a.fh-jump--here{background:var(--fh-info-bg)}
.fh-jump a .fh-jump__dots{height:.6rem;font-size:.75rem;line-height:.6rem;letter-spacing:-.05em;color:var(--fh-muted)}
.fh-week__daily{display:flex;flex-wrap:wrap;align-items:center;gap:0 .75rem;margin:0 0 .75rem}.fh-week__daily ul{display:contents;list-style:none}.fh-week__daily li{display:inline-flex;align-items:center;flex-wrap:wrap;gap:0 .35rem;min-height:2.75rem}
.fh-everyday{margin:0 0 .5rem}.fh-everyday>summary{display:flex;align-items:center;gap:.35rem;min-height:2.75rem;cursor:pointer}.fh-everyday>summary::before{content:"▸";content:"▸" / "";color:var(--fh-muted)}.fh-everyday[open]>summary::before{content:"▾";content:"▾" / ""}
.fh-everyday>summary::-webkit-details-marker{display:none}.fh-everyday>summary>span:not(.fh-due){min-width:0;overflow-wrap:anywhere}.fh-everyday>summary>*{flex:none}.fh-everyday>summary>span:not(.fh-due){flex:0 1 auto}
@media (max-width:63.99rem){.fh-everyday .fh-week__daily{margin:0}.fh-everyday .fh-week__daily>strong{display:none}}
@media (min-width:64rem){.fh-everyday{margin:0}.fh-everyday[open]>summary{display:none}}
@media (max-width:63.99rem){.fh-week__daily{display:block}.fh-week__daily ul{display:block;margin:0;padding:0}.fh-week__daily li:not(:has(>.fh-reveal,s)){display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:0}.fh-week__daily .fh-tick{grid-row:1;margin-right:.35rem}.fh-week__what{grid-column:2;padding:.6rem 0}.fh-week__daily li>.fh-item__actions,.fh-week__daily li>.fh-pop{grid-row:1;grid-column:3}.fh-week__daily li>.fh-tick{grid-column:1}.fh-week__daily li>.fh-week__what{grid-column:2}.fh-week__daily li:has(>.fh-pop>.fh-whose):not(:has(>.fh-reveal)){grid-template-columns:auto minmax(0,1fr) auto auto}.fh-week__daily li:has(>.fh-pop>.fh-whose)>.fh-item__actions,.fh-week__daily li:has(>.fh-pop>.fh-whose)>.fh-pop--quiet{grid-column:4}
.fh-week .fh-item{display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:0}.fh-week .fh-tick{grid-column:1;grid-row:1;margin-right:.35rem}.fh-week .fh-item__main{grid-column:2;grid-row:1}.fh-hub .fh-week .fh-item__meta.fh-item__meta{grid-column:2;grid-row:2;max-width:none;justify-content:flex-start;margin-top:-.4rem;padding-bottom:.4rem}.fh-week .fh-item__actions{grid-column:3;grid-row:1}}
@media (min-width:64rem){.fh-week__people:not(.fh-week__people--one){display:none}}
.fh-otherweek>summary{list-style:none}
.fh-otherweek>summary::-webkit-details-marker{display:none}
.fh-otherweek[open]{flex:1 0 100%}
.fh-otherweek .fh-ideas{margin:.35rem 0 0}
.fh-ideas--row{margin:0 0 .75rem}
.fh-allergy{white-space:nowrap;vertical-align:middle}
.fh-btn>.fh-allergy{margin-left:.4rem}
.fh-week__col{border-top:2px solid var(--fh-line);padding:.75rem 0}
.fh-week__col:first-of-type{border-top:0}
.fh-week__day{font-size:1.0625rem;font-weight:700;margin:0 0 .25rem}
.fh-week__none{margin:.35rem 0}
.fh-week__add{margin:.25rem 0 0}
.fh-pop__body .fh-kinds{margin:0}
.fh-pop__body .fh-fields{grid-template-columns:repeat(2,minmax(0,1fr))}
.fh-week__add .fh-pop__body,.fh-week__dinner>.fh-pop:not(.fh-pop--quiet) .fh-pop__body{right:auto;left:0}
.fh-done{color:var(--fh-ok-ink);font-weight:700;min-width:1.5rem;text-align:center}
.fh-plan{display:grid;gap:.4rem;margin:0 0 .75rem}
.fh-plan__day{display:grid;grid-template-columns:4rem minmax(0,1fr);align-items:center;gap:.5rem}
.fh-hub .fh-plan__all{margin:0 0 .75rem}
.fh-plan__evening{grid-column:2;margin-top:-.35rem;font-size:.8125rem;overflow-wrap:anywhere}
.fh-plan__day .fh-allergy{grid-column:2;justify-self:start}
.fh-ideas>[open]>.fh-ideas{margin-top:.4rem}
.fh-waits{font-size:.8125rem;color:var(--fh-muted)}
.fh-plan__day .fh-waits,.fh-plan__day .fh-due{grid-column:2;margin-top:-.35rem;justify-self:start}
.fh-reveal>summary{list-style:none}
.fh-reveal>summary::-webkit-details-marker{display:none}
.fh-reveal form{border:1px solid var(--fh-line);border-radius:.5rem;padding:.75rem;margin:.5rem 0}
.fh-reveal form p{margin:0 0 .35rem}
.fh-reveal .fh-btn--main{margin-top:.5rem}
.fh-plan__hint{margin:0 0 .5rem}
.fh-reveal{margin:0 0 .5rem}
.fh-reveal .fh-field{margin:0 0 .6rem}
.fh-reveal .fh-ideas{margin:0 0 .6rem}
.fh-reveal textarea{display:block;resize:vertical;field-sizing:content;min-height:5.5rem;max-height:70vh}
.fh-toast:has(#fh-offer:not([hidden])){flex-wrap:wrap}
@media (max-width:40rem){.fh-toast:is(:has(#fh-offer:not([hidden])),:has(#fh-choices:not([hidden]))){gap:.25rem .35rem;padding:.4rem .75rem;font-size:.9375rem;line-height:1.35}.fh-toast:is(:has(#fh-offer:not([hidden])),:has(#fh-choices:not([hidden]))) p{flex:1 0 100%}.fh-toast .fh-choices:not([hidden]){display:contents}.fh-toast:has(#fh-choices:not([hidden])) p{padding-right:2.25rem}.fh-toast:not(.fh-toast--tucked):has(#fh-choices:not([hidden])) #fh-toast-close{position:absolute;top:.1rem;right:.25rem}.fh-hub .fh-toast .fh-btn{padding-inline:.6rem}}
.fh-hub:has(#plan-form){padding-bottom:7rem}
.fh-week__daily s+span{margin-left:.35rem}
.fh-week__back{grid-column:2/-1}@media (min-width:64rem){.fh-week__daily ul li+li{border-left:1px solid var(--fh-line);padding-left:.75rem}}.fh-week__daily .fh-paused ul{display:block}.fh-week__daily .fh-paused li{display:flex}
@media (max-width:29.99rem){.fh-week__month{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}}
.fh-check{display:flex;flex-wrap:wrap;align-items:center;gap:0 .6rem;min-height:2.75rem;cursor:pointer}
.fh-check input{width:1.35rem;height:1.35rem;margin:0;flex:none;border-color:#57534e}
.fh-check .fh-muted{font-size:.8125rem}
#week-shop .fh-check{display:grid;grid-template-columns:auto minmax(0,1fr);padding:.35rem 0;box-sizing:border-box}
#week-shop .fh-check .fh-muted,#week-shop .fh-check .fh-allergy{grid-column:2;justify-self:start}
#pick small,.fh-ideas small{margin-left:.35rem;color:var(--fh-muted)}
:is(#pick,.fh-cooks) [aria-pressed=true]{background:var(--fh-info-bg);color:var(--fh-info-ink);border-color:var(--fh-info-ink);font-weight:700}
/* What sticks above the days must not cover what is jumped to. */
/* On a phone "Dinner" and "Add" stand on the line of the day, so that an empty one is one line. */
@media (max-width:63.99rem){.fh-week__col{position:relative;display:flex;flex-wrap:wrap;align-items:center;column-gap:.35rem;padding:.4rem 0}.fh-week__col>*{flex:1 0 100%;order:3;min-width:0}
.fh-week__col>.fh-week__day{flex:1 1 0;order:0;margin:0;display:flex;align-items:center;gap:.4rem;white-space:nowrap}.fh-week__col>.fh-week__dinner--none{flex:none;order:1;margin:0}.fh-week__col>.fh-week__add{flex:none;order:2;margin:0}
:is(.fh-week__add,.fh-week__dinner--none)>.fh-pop.fh-pop{position:static}:is(.fh-week__add,.fh-week__dinner--none) .fh-pop__body.fh-pop__body.fh-pop__body{left:auto;right:0;top:3rem}
.fh-week__none{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%)}#late{padding-top:.25rem;padding-bottom:.25rem}.fh-week__earlier>summary{min-height:2rem}
.fh-week__earlier:not([open])~.fh-week .fh-week__col--past{display:none}html:has(.fh-jump){scroll-padding-top:5.5rem}}
/* The days begin on the first screen: the box is one line, and its examples lie over the
   page while she is in it, so that nothing moves away under her thumb. */
.fh-hub:has(.fh-week__nav) .fh-capture{position:relative;padding:.35rem .5rem}
.fh-hub:has(.fh-week__nav) .fh-capture__label{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
.fh-hub:has(.fh-week__nav) .fh-capture__line .fh-input::placeholder{color:var(--fh-muted)}
.fh-hub:has(.fh-week__nav) #fh-capture-hint{position:absolute;top:100%;left:-4px;right:-1px;z-index:15;margin:0;padding:.35rem .75rem;background:var(--fh-surface);border:1px solid var(--fh-line);border-radius:0 0 .5rem .5rem}
.fh-hub:has(.fh-week__nav) .fh-capture:not(:focus-within) #fh-capture-hint{display:none}
@media (min-width:64rem){
.fh-hub .fh-week__jump,.fh-week__earlier,.fh-week__none,.fh-jump{display:none}
html:has(.fh-week){scroll-padding-top:7.25rem}
.fh-week .fh-who__name{position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap}
.fh-week{display:grid;grid-template-columns:4.75rem repeat(7,minmax(0,1fr));grid-template-rows:4.5rem}
.fh-week__add{padding-top:.6rem}
.fh-week__plus{display:block;min-height:2.75rem;border:0;background:none;color:#a8a29e;font-size:1.25rem;cursor:pointer;border-radius:.375rem}
.fh-week__plus:hover{background:var(--fh-info-bg);color:var(--fh-info-ink)}
.fh-week__plus--more{align-self:end;justify-self:end;min-height:1.25rem;width:1.75rem;line-height:1}
.fh-week .fh-whose{min-height:1.5rem}
.fh-week__plus[hidden]{display:none}
@media (prefers-reduced-motion:no-preference){.fh-item--new{animation:fh-new 2.5s ease-out}@keyframes fh-new{from{background:var(--fh-info-bg)}}}
/* A strip of its own, or the dots of the last row lie over it. */
.fh-week__col .fh-who:has(+.fh-week__plus--more){padding-bottom:1rem}
#weeks{scroll-margin-top:-4.25rem}
.fh-week__top,.fh-week__open{display:flex;align-items:flex-start;gap:0 1rem}
.fh-week__top>nav{flex:none;padding-top:.35rem}.fh-week__open{flex:1 1 0;min-width:0;justify-content:flex-end}.fh-week__open>*{flex:0 1 20rem;min-width:0;padding-block:0}
.fh-week__top:has(details[open]),.fh-week__open:has(details[open]){flex-wrap:wrap}.fh-week__open:has(details[open]),.fh-week__open>:has(>details[open]){flex:1 0 100%}
.fh-week .fh-item__main a{display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:4;overflow:hidden}
.fh-week__labels{display:contents}
.fh-week__corner{grid-column:1;position:sticky;top:2.25rem;z-index:9;height:4.5rem;align-self:start;background:var(--fh-surface);box-shadow:0 1px 0 var(--fh-line)}
.fh-week__who{grid-column:1/-1;border-top:1px solid var(--fh-line);font-size:.8125rem;font-weight:700;padding:.6rem 0;overflow-wrap:anywhere}
.fh-week__col{display:grid;grid-template-rows:subgrid;align-content:start;border:0;border-left:1px solid var(--fh-line);padding:0 .35rem}
.fh-week__col>*{grid-column:1;min-width:0}
.fh-week__col--today{background:color-mix(in srgb,var(--fh-info-bg) 35%,transparent)}
.fh-week__day{position:sticky;top:2.25rem;z-index:10;box-sizing:border-box;height:4.5rem;align-self:start;display:flex;flex-direction:column;justify-content:flex-end;align-items:flex-start;font-size:.9375rem;line-height:1.35;margin:0 -.35rem;padding:.25rem .35rem;background:var(--fh-surface);box-shadow:0 1px 0 var(--fh-line)}
.fh-week__col--today .fh-week__day{background:color-mix(in srgb,var(--fh-info-bg) 35%,var(--fh-surface))}
.fh-week__day time>span{display:block}
.fh-week__day time>span+span{font-weight:400;font-size:.8125rem;color:var(--fh-muted)}
.fh-week .fh-who{border:0;padding:0}
.fh-week__dinner .fh-dinner__label{display:none}
.fh-week .fh-item{display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:0;align-items:start;font-size:.875rem}
.fh-week .fh-item__main{grid-column:2;line-height:1.3;padding:.6rem 0 .2rem}
.fh-week .fh-item__main a,.fh-week__dinner a:not(.fh-btn){min-height:0;padding:0}
.fh-week .fh-clock{display:block}
.fh-week .fh-tick{width:2rem;min-height:2.25rem;margin:0 .1rem 0 -.35rem;grid-column:1;grid-row:1/span 2}
.fh-week .fh-tick span{width:1.25rem;height:1.25rem}
.fh-hub .fh-week .fh-item__meta.fh-item__meta{grid-row:2;grid-column:2/span 2;font-size:.75rem;line-height:1.3;gap:0 .4rem;padding-bottom:.25rem}
.fh-week .fh-item__actions{grid-column:3;grid-row:1/span 2}
.fh-week .fh-dots{min-width:1.5rem;font-size:1.125rem}
.fh-week__dinner{font-size:.875rem;align-items:start;line-height:1.3}
.fh-week__dinner .fh-dinner__dish{padding:.6rem 0;font-weight:600}
.fh-week__col--left .fh-pop .fh-pop__body{right:auto;left:0}
.fh-week__col:not(.fh-week__col--left) .fh-pop .fh-pop__body{left:auto;right:0}
}
/* An empty week is its days, and not two rows of buttons. A finger gets them with their border. */
@media (min-width:64rem) and (hover:hover){.fh-hub .fh-week__add>.fh-pop:not([open])>summary:not(:hover,:focus-visible),.fh-hub .fh-week__dinner>.fh-pop:not(.fh-pop--quiet,[open])>summary:not(:hover,:focus-visible){background:none;border-color:transparent;color:var(--fh-muted)}.fh-hub .fh-week__add>.fh-pop>summary,.fh-hub .fh-week__dinner>.fh-pop:not(.fh-pop--quiet)>summary{padding-inline:.4rem;min-height:2.25rem}}
@media print{.fh-week__nav,.fh-week__add,.fh-week .fh-pop,#tray,#dinners,#left{display:none}}
]])

U.PAGES[#U.PAGES + 1] = { key = "week", path = W.PATH, label = "Week", order = 10 }

function W.register()
    mah.page("week", function(ctx)
        return U.page(ctx, { key = "week", capture = true, body = W.body })
    end, {
        title = "Week", description = "Who does what, and what is for dinner.",
        menu = false, parent = "index", hide_sidebar = true,
    })
end
