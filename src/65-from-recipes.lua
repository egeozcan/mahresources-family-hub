-- "From recipes" on the Shopping page: she ticks some recipes, sees in one list what they need, and puts it on the
-- shopping list in one go. What a dinner of this or the next week needs is what the Week page says (W.short), and is noted
-- in its plan, so that it is struck off again when the dinner is dropped. Everything else is added up here, and what is
-- on the list already is told and never taken for covered: only she knows what that is for.
--
-- None of it needs an AI. A recipe without ingredients can be read from its link, or read or suggested by one: the lines
-- are a reading of the kind "ingredients" (src/61-read-tasks.lua), and come into the same list with their mark.
--
-- What she has ticked stands in the address, so that the list is there again after a reload and on the way back from the
-- page of a recipe:  ?needs=2026-12-24.12x4.15   a planned dinner, recipe 12 for 4, recipe 15 as it is written
--                    &got=a.b                    the readings with ingredients for some of them
--                    &flip=15                    those of which the tick for writing them into their recipe is not as it came
--
--   FH.from_recipes.link_html(env)       the way there, below the field of the page, and beside it that for a list on paper
--   FH.from_recipes.html(env)            the panel, or ""
--   FH.from_recipes.read(text), .text(picks), .url(picks, got)
--   FH.from_recipes.sum_up(env, picks, o)   what they need, as { rows, dishes, bare, found }
--   FH.from_recipes.google_html(env, id)    the button that sends what is ticked, or the recipe with this id, to Google Tasks

FH.from_recipes = {}
local F = FH.from_recipes
local W, S, U, A, D = FH.week, FH.shopping, FH.ui, FH.actions, FH.dates
local esc = FH.util.esc

F.MOST = 20               -- recipes in one go, as many as the task takes
F.PHOTOS = 10             -- photos in one request, the limit of the host

local function first(env, name) return tostring(U.first_value((env.query or {})[name]) or "") end
local function data(name, value) return " " .. name .. '="' .. esc(FH.json.encode(value)) .. '"' end
local function hidden(name, value) return '<input type="hidden" name="' .. name .. '" value="' .. esc(value) .. '">' end
local function box_id(key) return "need-" .. key:gsub("[^%w]", function(c) return string.format("_%x", c:byte()) end) end
local function eaters(v)
    local n = U.positive_int(v)
    return n and n < 100 and n or nil
end

-- ---------------------------------------------------------------------------
-- What is ticked
-- ---------------------------------------------------------------------------

-- { days = { iso }, others = { { id, eat } } }. Pure.
function F.read(text)
    local out, seen, n = { days = {}, others = {} }, {}, 0
    text = tostring(text or "")
    for one in text:gmatch("[^%.]+") do
        local id, eat = one:match("^(%d+)x(%d+)$")
        id = U.positive_int(id or one)
        if n < F.MOST and not seen[id or one] then
            if id then out.others[#out.others + 1] = { id = id, eat = eaters(eat) }
            elseif one:find("^%d%d%d%d%-%d%d%-%d%d$") and D.parse(one) then out.days[#out.days + 1] = one
            else n = n - 1 end
            seen[id or one], n = true, n + 1
        end
    end
    return out
end
function F.text(picks)
    local out = {}
    for _, iso in ipairs(picks.days) do out[#out + 1] = iso end
    for _, one in ipairs(picks.others) do out[#out + 1] = U.int(one.id) .. (one.eat and "x" .. U.int(one.eat) or "") end
    return table.concat(out, ".")
end
local function readings_in(text)
    local out = {}
    text = tostring(text or "")
    for id in text:gmatch("%w+") do if #out < F.MOST then out[#out + 1] = id end end
    return out
end
function F.url(picks, got)
    got = table.concat(readings_in(got), ".")
    return S.PATH .. "?needs=" .. F.text(picks) .. (got ~= "" and "&got=" .. got or "") .. "#recipe-needs"
end
local function back_to_ticks(picks, got)
    return S.PATH .. "?from=recipes&picked=" .. F.text(picks) .. (got ~= "" and "&got=" .. table.concat(readings_in(got), ".") or "") .. "#from-recipes"
end

-- The dinners of this week and the next that have a recipe: { iso, dish, read, monday }, `read` as W.read_dish has it.
local function planned(env, all)
    local out, monday = {}, D.week_start(env.today)
    for i = D.diff(monday, env.today), 13 do
        local iso = D.add(monday, i)
        local week = D.week_start(iso)
        local dish = all.weeks[week] and W.dinners(all.weeks[week].rows)[iso] or nil
        local read = dish and all.dishes[dish:lower()] or nil
        -- Nobody shops for a dinner that nobody is there to eat.
        if read and #read.rows > 0 and not FH.away.eats_out(all.away[iso], dish) then
            out[#out + 1] = { iso = iso, dish = dish, read = read, monday = week }
        end
    end
    return out
end

-- ---------------------------------------------------------------------------
-- The list of recipes
-- ---------------------------------------------------------------------------

function F.link_html(env)
    local ways = (FH.core.carrier_id(env.tax, "recipe") and U.link(S.PATH .. "?from=recipes#from-recipes", "From recipes", "fh-btn") or "") .. FH.read.list_html(env)
    return ways ~= "" and '<div class="fh-actions fh-from-recipes">' .. ways .. "</div>" .. U.go_on_html("needs", "Go on with the recipes from before") or ""
end

local function count_button(id, label, words, more)
    return '<div class="fh-stay"><button type="submit" class="fh-btn fh-btn--main" id="' .. id .. '"' .. data("data-fh-count", words) .. ">" .. esc(label) .. "</button>" .. (more or "") .. "</div>"
end
-- Her browser sends it, with her own account at Google (public/family-hub-google.js). Nothing of that account gets here.
function F.google_html(env, id)
    local client = FH.util.trim(tostring(mah.get_setting("google_client_id") or ""))
    if client == "" or not env.can_write then return "" end
    env.google = true
    return '<button type="button" class="fh-btn" data-fh-google="' .. esc(client) .. '"' .. (id and ' data-fh-google-recipe="' .. U.int(id) .. '"' or "") .. ">Send to Google Tasks</button>"
end
local PICKED = { name = "picks[]", none = "Show what they need", one = "Show what it needs", many = "Show what the # need" }
local LISTED = { name = "keys[]", none = "Put them on the list", one = "Put 1 thing on the list", many = "Put # things on the list" }
local function counted(words, n) return (n == 0 and words.none or n == 1 and words.one or words.many):gsub("#", U.int(n)) .. "" end

local function pick_row(id, value, on, name, says, more)
    return '<li><label class="fh-check"><input type="checkbox" id="' .. id .. '" name="picks[]" value="' .. value .. '"' .. (on and " checked" or "") .. "> <span><strong>" .. esc(name) .. "</strong>"
        .. (says ~= "" and ' <span class="fh-muted">' .. esc(says) .. "</span>" or "") .. "</span></label>" .. (more or "") .. "</li>"
end

local function picker_html(env)
    local all, picks, got = W.weeks_shown(env), F.read(first(env, "picked")), first(env, "got")
    local on, eat, at_home, taken = {}, {}, W.household(env), {}
    for _, iso in ipairs(picks.days) do on[iso] = true end
    for _, one in ipairs(picks.others) do on[one.id], eat[one.id] = true, one.eat end

    local rows, others, ticked = {}, {}, 0
    for i, one in ipairs(planned(env, all)) do
        local f, says = W.food_shown(env, one.monday), D.short(one.iso, env.today)
        for _, recipe in ipairs(one.read.rows) do
            taken[recipe.id] = true
            local serves = #one.read.rows == 1 and not one.read.eaters[recipe.id] and not one.read.times[recipe.id] and all.notes[recipe.id] and W.servings(all.notes[recipe.id])
            if serves then says = says .. ", for " .. U.int(serves) end
        end
        if #one.read.empty > 0 then says = says .. " · no ingredients yet"
        elseif f and #all.items[one.dish:lower()] > 0 and #W.short(f, one.iso, one.iso) == 0 then says = says .. " · nothing is missing" end
        ticked = ticked + (on[one.iso] and 1 or 0)
        rows[i] = pick_row("pick-" .. one.iso, one.iso, on[one.iso], one.dish, says)
    end

    -- What was cooked lately comes first: that is what is cooked again.
    local recipes, last = env.recipes or W.all_recipes(env.tax), {}
    for _, idea in ipairs(W.ideas(recipes, all.had or {}, { monday = D.week_start(env.today), today = env.today })) do last[idea.id] = idea.last end
    local list = {}
    for _, row in ipairs(recipes) do if not taken[row.id] then list[#list + 1] = row end end
    table.sort(list, function(a, b)
        local one, two = last[a.id] or "", last[b.id] or ""
        if one ~= two then return one > two end
        one, two = (a.name or ""):lower(), (b.name or ""):lower()
        if one ~= two then return one < two end
        return a.id < b.id
    end)
    for from = 1, #list, 100 do
        local ids = {}
        for i = from, math.min(from + 99, #list) do ids[list[i].id] = true end
        local notes = W.read_recipes(ids)
        for i = from, math.min(from + 99, #list) do
            local note = notes[list[i].id] or list[i]
            local id, says, bare, serves = U.int(note.id), {}, #W.ingredients(note) == 0, W.servings(note)
            if (last[note.id] or "") ~= "" then says[1] = "had " .. D.short(last[note.id], env.today) end
            if bare then says[#says + 1] = "no ingredients yet" elseif not serves then says[#says + 1] = "does not say for how many" end
            local many = eat[note.id] or at_home > 0 and at_home or serves
            ticked = ticked + (on[note.id] and 1 or 0)
            others[i] = pick_row("pick-" .. id, id, on[note.id], note.name or "", table.concat(says, " · "), (bare or serves)
                and '<span class="fh-pick__many"><label for="eat-' .. id .. '">for<span class="fh-sr-only"> how many, ' .. esc(note.name or "") .. "</span></label>"
                    .. '<input class="fh-input" type="number" inputmode="numeric" min="1" max="99" id="eat-' .. id .. '" name="eat_' .. id .. '" value="' .. (many and U.int(many) or "") .. '"><span aria-hidden="true">people</span></span>'
                or '<span class="fh-pick__many fh-muted">as it is written</span>')
        end
    end

    local close = '<div class="fh-actions">' .. U.link(S.PATH, "Never mind", "fh-btn") .. "</div>"
    if #rows + #others == 0 then
        return U.section("from-recipes", "From recipes", '<p>There is no recipe yet.</p><div class="fh-actions">' .. U.link(W.PATH .. "?recipes=1#week-recipe", "Write down a recipe", "fh-btn") .. U.link(S.PATH, "Never mind", "fh-btn") .. "</div>")
    end
    local lists = (#rows > 0 and "picks-planned" or "") .. (#rows > 0 and #others > 0 and " " or "") .. (#others > 0 and "picks-others" or "")
    local function part(id, title, inside)
        return #inside > 0 and '<section aria-labelledby="' .. id .. '-h"><h3 class="fh-section__sub" id="' .. id .. '-h">' .. title .. '</h3><ul class="fh-list fh-pick" role="list" id="' .. id .. '">' .. table.concat(inside) .. "</ul></section>" or ""
    end
    return U.section("from-recipes", "From recipes", "<p>Tick what you want to cook. You see what is needed before anything goes on the list.</p>"
        .. '<form id="from-recipes-form" data-fh-form="recipes_need" autocomplete="off">' .. (got ~= "" and hidden("got", got) or "")
        .. (#rows + #others > W.FIND_FROM and U.field("picks-find", "Find a recipe", U.input("picks-find", "find", "search", "", 'data-fh-find="' .. lists .. '" autocomplete="off" maxlength="60"')) .. '<p class="fh-muted" id="picks-find-says" role="status"></p>' or "")
        .. part("picks-planned", "Planned", rows) .. part("picks-others", #rows > 0 and "Other recipes" or "Recipes", others)
        .. count_button("from-recipes-go", counted(PICKED, ticked), PICKED, F.google_html(env)) .. "</form>" .. close)
end

-- What is ticked: `picks` with days and ids, and `eat_12` for how many that one is.
local function ticked_in(args)
    local picks = {}
    for _, one in ipairs(type(args.picks) == "table" and args.picks or {}) do
        one = tostring(one)
        local eat = eaters(args["eat_" .. one])
        picks[#picks + 1] = one .. (eat and "x" .. U.int(eat) or "")
    end
    if #picks > F.MOST then A.fail("Twenty recipes at most in one go.") end
    picks = F.read(table.concat(picks, "."))
    if #picks.days + #picks.others == 0 then A.fail("Tick a recipe first.") end
    return picks
end

-- What is ticked, or `needs` as in the address. Leads to the list.
A.op("recipes_need", function(args)
    return { goto_url = F.url(args.needs and F.read(args.needs) or ticked_in(args), args.got) }
end)

-- What is ticked, for Google Tasks: { tasks = { { title, items } }, bare = { names } }. All that a recipe says, each recipe on
-- its own: what is at home or on the list is a matter of the hub's own list, which stays as it is.
A.op("recipes_tasks", function(args, env)
    local picks, all, tasks, bare = ticked_in(args), W.weeks_shown(env), {}, {}
    local function put(title, items)
        local lines = {}
        for i, item in ipairs(items) do lines[i] = FH.amounts.uncut(item) end
        if #lines > 0 then tasks[#tasks + 1] = { title = title, items = lines } end
    end
    local function lacks(name) if not FH.util.contains(bare, name) then bare[#bare + 1] = name end end
    for _, one in ipairs(planned(env, all)) do
        if FH.util.contains(picks.days, one.iso) then
            put(one.dish, all.items[one.dish:lower()])
            for _, recipe in ipairs(one.read.empty) do lacks(recipe.name) end
        end
    end
    local ids = {}
    for _, one in ipairs(picks.others) do ids[one.id] = true end
    local notes = W.read_recipes(ids)
    for _, one in ipairs(picks.others) do
        local note = notes[one.id]
        if note and note.note_type_id == FH.core.carrier_id(env.tax, "recipe") then
            local items = W.needed(note, { eaters = { [note.id] = one.eat }, times = {} })
            put(note.name, items)
            if #items == 0 then lacks(note.name) end
        end
    end
    if #tasks == 0 and #bare > 0 then A.fail(S.names(bare) .. (#bare == 1 and " has" or " have") .. " no ingredients yet.") end
    if #tasks == 0 then A.fail("These are not planned any more, or the recipes are gone. Reload the page.") end
    return { tasks = tasks, bare = #bare > 0 and bare or nil, unwritten = true }
end)

-- ---------------------------------------------------------------------------
-- What they need
-- ---------------------------------------------------------------------------

-- The recipe as it is with the ingredients that were found for it.
function F.with_lines(note, e)
    local meta = FH.util.copy(FH.shopping.meta_of(note))
    meta.servings = e.servings or W.servings(note)
    return { id = note.id, name = note.name, meta = meta, description = W.list_of(e.lines) }
end

-- The ingredients that were found, by recipe, the newest reading last, and what could not be read the last time.
local function found_in(env, got)
    local out, missed = {}, {}
    for _, id in ipairs(readings_in(got)) do
        local reading = FH.readings.get(env, id)
        if reading and reading.kind == "ingredients" then
            for _, e in ipairs(reading.entries) do if e.recipe_id and #(e.lines or {}) > 0 then out[e.recipe_id] = e end end
            missed = reading.missed or {}
        end
    end
    return out, missed
end

-- Of all that was read, a copy in which can be tried what goes where.
local function to_try(all)
    local out = {}
    for k, v in pairs(all) do out[k] = v end
    out.weeks = {}
    for monday, week in pairs(all.weeks) do
        local w = {}
        for k, v in pairs(week) do w[k] = v end
        for _, part in ipairs({ "put", "stays", "left" }) do
            w[part] = {}
            for key, q in pairs(week[part] or {}) do w[part][key] = q end
        end
        out.weeks[monday] = w
    end
    return out
end

-- Goes through the weeks, the earliest first, and then through what is not planned. `decide(key)` says whether it is taken
-- (true), was looked at and is at home (false), or neither (nil), and the weeks in `all` are noted to have it. Returns the rows
-- { key, from, want, spare, parts, home, other }: `want` is what is missing, `spare` what a tick adds of the rest.
local function go_through(all, asked, decide)
    local Q, rows, by_key, weeks = FH.amounts, {}, {}, {}
    local function row(line)
        local r = by_key[line.key]
        if not r then
            r = { key = line.key, from = {}, parts = {}, names = {} }
            by_key[line.key], rows[#rows + 1] = r, r
        end
        for _, name in ipairs(line.from) do if not FH.util.contains(r.from, name) then r.from[#r.from + 1] = name end end
        return r
    end
    for _, monday in ipairs(FH.util.sorted_keys(asked.days)) do
        local days, mine, short, take = asked.days[monday], {}, {}, {}
        local f = all.weeks[monday] and W.week_among(all, monday) or nil
        for _, day in ipairs(f and f.days or {}) do if days[day.iso] and not day.gone then mine[#mine + 1] = day end end
        if #mine > 0 then
            local from, to = mine[1].iso, mine[#mine].iso
            for _, need in ipairs(W.short(f, from, to, days)) do short[need.key] = need end
            for _, line in ipairs(W.combine(mine)) do
                local r, need, going = row(line), short[line.key], decide(line.key)
                local have, missing = W.supply(f, line)
                local home = missing and not need and W.at_home(f, line) or nil
                r.parts[#r.parts + 1] = { f = f, monday = monday, line = line, have = have, missing = missing, home = home }
                if need then
                    r.want = Q.sum(r.want, need.q)
                    if going then take[need.key], weeks[monday] = true, f
                    elseif going == false then f.left[need.key], weeks[monday] = Q.sum(f.left[need.key], need.q), f end
                else
                    r.home = r.home or home
                    r.spare = Q.sum(r.spare, missing or W.once_more(f, line) or Q.whole(Q.read(line.text)))
                end
            end
            W.take_missing(f, from, to, take, days)
        end
    end
    for _, line in ipairs(W.combine(asked.others)) do
        local r, q, home = row(line), Q.whole(Q.read(line.text)), W.at_home({ home = all.home }, line)
        r.other = true
        if home then r.home, r.spare = home, Q.sum(r.spare, q) else r.want = Q.sum(r.want, q) end
    end
    return rows, weeks
end

-- For whom the plan has put it on the list: " for Pasta (Fri 25 Dec)", or "".
local function put_there_for(all, key, today)
    for _, monday in ipairs(FH.util.sorted_keys(all.weeks)) do
        local w = all.weeks[monday]
        for _, day in ipairs(w.put[key] and w.days or {}) do
            for _, item in ipairs(not day.gone and day.items or {}) do
                if FH.amounts.read(item).key == key then return " for " .. A.brief(day.name) .. " (" .. D.short(day.iso, today) .. ")" end
            end
        end
    end
    return ""
end

-- The grey words of a row. For a dinner alone those of "Check ingredients" on the Week page.
local function standing(all, r, today)
    local Q, part = FH.amounts, r.parts[1]
    if part and (not r.want and not r.home or #r.parts == 1 and not r.other) then
        return W.standing(part.f, { key = r.key, text = part.line.text, from = r.from }, part.have, part.missing, part.home)
    end
    local whom = "for " .. S.names(r.from)
    if not r.want then return r.home .. ", " .. whom end
    local there, at = all.open[r.key], "on the list"
    if not there then there, at = all.basket[r.key], "in the basket" end
    if not there then return whom end
    local amount = Q.amounts(there)
    return whom .. ", besides " .. (amount == "" and "what is " or "the " .. amount .. " ") .. at .. (at == "on the list" and put_there_for(all, r.key, today) or "")
end

-- What was ticked, and all it needs. o: `got` and `flip` as in the address, or instead of `flip` for an op `write`, the ids
-- whose recipes get their ingredients, and `plans` by their Monday as they are now. Returns
--   rows     see go_through, with `label` and `says`, first what is missing
--   dishes   { name, says, unsized } of what she has ticked
--   bare     { id, name, eat, link, photos, pdf } of those without ingredients
--   found    { id, name, e, write, can_write } of those whose ingredients were found
--   all, asked   for the op, which goes through them once more
function F.sum_up(env, picks, o)
    local out = { dishes = {}, bare = {}, found = {}, marks = {}, texts = {} }
    local entries, missed = found_in(env, o.got)
    local write, flip, with, on, told = {}, {}, {}, {}, {}
    for _, id in ipairs(readings_in(o.flip)) do flip[U.positive_int(id) or 0] = true end
    for id, e in pairs(entries) do
        -- What was read goes into the recipe as well, and what was only suggested does not.
        if o.write then write[id] = o.write[id] or false else write[id] = (e.from ~= "suggested") ~= (flip[id] or false) end
        if write[id] then with[id] = e end
    end
    for _, iso in ipairs(picks.days) do on[iso] = true end
    local all = o.plans and W.read_weeks(env, { plans = o.plans, with = with })
        or #picks.days > 0 and next(with) and W.read_weeks(env, { with = with, recipes = env.recipes and W.by_name(env.recipes) or nil })
        or W.weeks_shown(env)
    local asked = { days = {}, others = {} }

    -- Those without ingredients: what was found for them, or the ways to find it.
    local function nothing_in(note, eat, name, apart)
        local e, parts = entries[note.id], W.recipe_parts(note)
        if e then
            if not told[note.id] then
                out.found[#out.found + 1] = { id = note.id, name = note.name, e = e, write = write[note.id] or false, can_write = parts.ingredients == "" }
                for _, line in ipairs(e.lines) do out.marks[FH.amounts.read(line).key] = e end
            end
            if apart then asked.others[#asked.others + 1] = { name = name, items = (W.needed(F.with_lines(note, e), { eaters = { [note.id] = eat }, times = {} })) } end
        elseif not told[note.id] then
            local one = { id = note.id, name = note.name, eat = eat, link = (parts.link or "") ~= "" and parts.link or FH.read.link(FH.shopping.meta_of(note).source_url or ""), photos = {} }
            for _, file in ipairs(FH.memories.held("note", note.id)) do
                if tostring(file.contentType):find("^image/") then one.photos[#one.photos + 1] = file.id
                elseif tostring(file.contentType):find("^application/pdf") then one.pdf = true end
            end
            one.missed = FH.util.contains(missed, FH.read.tame(note.name, 200))
            out.bare[#out.bare + 1] = one
        end
        told[note.id] = true
    end

    for _, one in ipairs(#picks.days > 0 and planned(env, all) or {}) do
        if on[one.iso] then
            local note = #one.read.rows == 1 and all.notes[one.read.rows[1].id] or nil
            local serves = note and not one.read.eaters[note.id] and not one.read.times[note.id] and W.servings(note)
            out.dishes[#out.dishes + 1] = { name = one.dish, says = D.short(one.iso, env.today) .. (serves and ", for " .. U.int(serves) or ""), id = note and note.id or nil, unsized = one.read.unsized and one.read.unsized.name or nil }
            asked.days[one.monday] = asked.days[one.monday] or {}
            asked.days[one.monday][one.iso] = true
            for _, recipe in ipairs(one.read.rows) do
                local empty = FH.util.contains(one.read.empty, recipe)
                local bare = empty and all.notes[recipe.id] or all.filled[recipe.id]
                local eat = one.read.eaters[recipe.id] or W.household(env)
                if bare then nothing_in(bare, eat > 0 and eat or nil, one.dish, empty) end
            end
        end
    end
    local ids = {}
    for _, one in ipairs(picks.others) do ids[one.id] = true end
    local notes = next(ids) and W.read_recipes(ids) or {}
    for _, one in ipairs(picks.others) do
        local note = notes[one.id]
        if note and note.note_type_id == FH.core.carrier_id(env.tax, "recipe") then
            local serves = W.servings(note)
            if #W.ingredients(note) == 0 then
                if not serves and entries[note.id] then serves = entries[note.id].servings end
                nothing_in(note, one.eat, note.name, true)
            else
                asked.others[#asked.others + 1] = { name = note.name, items = (W.needed(note, { eaters = { [note.id] = one.eat }, times = {} })) }
            end
            local empty = #W.ingredients(note) == 0 and not entries[note.id]
            out.dishes[#out.dishes + 1] = { name = note.name, id = note.id, says = one.eat and (serves or empty) and "for " .. U.int(one.eat) or "as it is written", unsized = one.eat and not serves and not empty and note.name or nil }
        end
    end

    out.all, out.asked, out.with = all, asked, with
    local trying, rest = to_try(all), {}
    out.rows = {}
    for _, r in ipairs((go_through(trying, asked, function() return true end))) do
        r.label = FH.amounts.uncut(FH.amounts.whole(r.want or r.spare).label)
        r.says, r.mark = standing(all, r, env.today), out.marks[r.key]
        local into = r.want and out.rows or rest
        into[#into + 1] = r
    end
    out.missing = #out.rows
    for _, r in ipairs(rest) do out.rows[#out.rows + 1] = r end
    return out
end

-- ---------------------------------------------------------------------------
-- The list of what they need
-- ---------------------------------------------------------------------------

local function mark_text(e)
    return e.from == "suggested" and "suggested by AI" or e.from == "photo" and "read from its photo by AI" or e.by_hub and "from its page" or "read from its page by AI"
end
local function button(label, more, name)
    return '<button type="button" class="fh-btn"' .. more .. ">" .. esc(label) .. (name and '<span class="fh-sr-only">, ' .. esc(name) .. "</span>" or "") .. "</button>"
end
local function add_url(id, back)
    return (W.change_url(id, nil, "text"):gsub("#", "&needs=" .. back.needs .. (back.got ~= "" and "&got=" .. back.got or "") .. "#", 1))
end

-- "2 have no ingredients yet", each with what can be done for it, and one button for all that an AI can read or suggest.
local function bare_html(sum, back)
    if #sum.bare == 0 then return "" end
    local can, rows, ask, photos = FH.read.status(), {}, { recipes = {}, eat = {}, resources = {} }, 0
    local kinds, left = { read = 0, suggested = 0 }, {}
    for i, one in ipairs(sum.bare) do
        local has = {}
        if one.link then has[1] = "a link" end
        if #one.photos > 0 then has[#has + 1] = #one.photos == 1 and "a photo" or #one.photos .. " photos" end
        if one.pdf then has[#has + 1] = "a PDF" end
        local ways = { one.link and can.link and button("Read it from its link", data("data-fh-need-link", { link = one.link, recipe = one.id }), one.name) or nil }
        ways[#ways + 1] = '<a class="fh-btn" href="' .. esc(add_url(one.id, back)) .. '">Add them<span class="fh-sr-only">, ' .. esc(one.name) .. "</span></a>"
        rows[i] = '<li class="fh-need__bare"><p>' .. U.link(FH.core.entity_url("note", U.int(one.id)), one.name) .. (#has > 0 and ' <span class="fh-muted">(' .. S.names(has) .. ")</span>" or "") .. '</p><div class="fh-actions">' .. table.concat(ways) .. "</div></li>"
        -- What has a page or a photo is read from it, and never made up from its name.
        local fits = can.images and #one.photos > 0 and photos + #one.photos <= F.PHOTOS
        if one.missed then left[#left + 1] = one.name end
        if can.available and (one.link and can.link or fits or not one.link and #one.photos == 0 and not one.pdf) then
            ask.recipes[#ask.recipes + 1], ask.eat[#ask.eat + 1] = one.id, one.eat or 0
            for _, id in ipairs(fits and one.photos or {}) do ask.resources[#ask.resources + 1], photos = id, photos + 1 end
            local kind = (one.link or fits) and "read" or "suggested"
            kinds[kind] = kinds[kind] + 1
        end
    end
    local label = kinds.suggested == 0 and "Read " or kinds.read == 0 and "Suggest " or "Read or suggest "
    return '<div class="fh-from fh-need__none" data-fh-from="recipe-needs-form"><p>' .. (#rows == 1 and "One has" or #rows .. " have") .. ' no ingredients yet:</p><ul class="fh-list" role="list">' .. table.concat(rows) .. "</ul>"
        .. (#left > 0 and "<p>Not read this time: " .. esc(S.names(left)) .. ".</p>" or "")
        .. (#ask.recipes > 0 and '<div class="fh-actions">' .. button(label .. (#ask.recipes == 1 and "its ingredients" or "their ingredients") .. " with AI", data("data-fh-need-read", ask)) .. "</div>" or "")
        .. '<div class="fh-from__says"><p role="status"></p><div class="fh-actions" hidden></div></div></div>'
end

-- What was found goes into the recipes as well, if she wants it to.
local function found_html(sum)
    local rows = {}
    for i, one in ipairs(sum.found) do
        local id = U.int(one.id)
        rows[i] = "<li>" .. (one.can_write and '<label class="fh-check"><input type="checkbox" id="write-' .. id .. '" name="write[]" value="' .. id .. '"' .. (one.write and " checked" or "") .. "> <span><strong>" .. esc(one.name)
                .. '</strong> <span class="fh-muted">' .. esc(one.e.from == "suggested" and FH.readings.TRIED or mark_text(one.e)) .. "</span></span></label>" or "<p>" .. esc(one.name) .. ' <span class="fh-muted">' .. esc(mark_text(one.e)) .. "</span></p>")
            .. (one.e.from == "photo" and '<details class="fh-fold" id="need-photo-' .. id .. '"><summary>Compare with its photo<span class="fh-sr-only">, ' .. esc(one.name) .. "</span></summary><p>Read there" .. (one.e.servings and ", for " .. U.int(one.e.servings) or "") .. ": " .. esc(table.concat(one.e.lines, ", ")) .. ".</p>" .. W.recipe_photos(one.id, one.name) .. "</details>" or "") .. "</li>"
    end
    if #rows == 0 then return "" end
    return '<fieldset class="fh-need__write"><legend>Write the ingredients into the recipe, too</legend>' .. '<ul class="fh-list" role="list">' .. table.concat(rows) .. "</ul></fieldset>"
end

-- Says what has come, once: the script goes there.
local function found_line(sum)
    local names, by_ai, read = {}, false, false
    for i, one in ipairs(sum.found) do names[i], by_ai, read = one.name, by_ai or not one.e.by_hub, read or one.e.from ~= "suggested" end
    if #names == 0 then return "" end
    return '<p class="fh-notice' .. (by_ai and " fh-ai" or "") .. '" id="recipe-needs-found" tabindex="-1">Ingredients found for ' .. esc(S.names(names)) .. "." .. (by_ai and (read and " An AI can be wrong: compare the amounts." or " An AI thought of them: see whether they fit your recipe.") or "") .. "</p>"
end

local function needs_html(env)
    local picks, got = F.read(first(env, "needs")), table.concat(readings_in(first(env, "got")), ".")
    local sum = F.sum_up(env, picks, { got = got, flip = first(env, "flip") })
    local dishes, unsized, rows, rest = {}, {}, {}, {}
    for i, one in ipairs(sum.dishes) do
        dishes[i] = "<li>" .. (one.id and U.link(FH.core.entity_url("note", U.int(one.id)), one.name) or esc(one.name)) .. ' <span class="fh-muted">' .. esc(one.says) .. "</span></li>"
        if one.unsized and not FH.util.contains(unsized, one.unsized) then unsized[#unsized + 1] = one.unsized end
    end
    local again = '<div class="fh-actions">' .. U.link(back_to_ticks(picks, got), "Choose others", "fh-btn") .. '<a class="fh-btn" href="' .. S.PATH .. '" data-fh-never-mind="needs">Never mind</a></div>'
    if #dishes == 0 then return U.section("recipe-needs", "What they need", "<p>These are not planned any more, or the recipes are gone.</p>" .. again) end
    local ticked = 0
    for _, r in ipairs(sum.rows) do
        local id = box_id(r.key)
        -- What somebody here must not eat, and an AI has thought of: hers to tick.
        local ticks = r.want and not (r.mark and r.mark.from == "suggested" and W.contains(env, { r.label }))
        ticked = ticked + (ticks and 1 or 0)
        local into = r.want and rows or rest
        into[#into + 1] = '<li' .. (r.mark and not r.mark.by_hub and ' class="fh-ai"' or "") .. '><label class="fh-check"><input type="checkbox" id="' .. id .. '" name="keys[]" value="' .. esc(r.key) .. '"' .. (ticks and " checked" or "") .. "> <span><strong>" .. esc(r.label) .. "</strong>"
            .. (r.mark and (r.mark.by_hub and ' <span class="fh-muted">' .. mark_text(r.mark) .. "</span>" or ' <span class="fh-ai__says">' .. mark_text(r.mark) .. "</span>") or "")
            .. ' <span class="fh-muted">' .. esc(r.says) .. "</span>" .. W.allergy_html(env, { r.label }) .. "</span></label>" .. (ticks and hidden("shown[]", r.key) or "") .. "</li>"
    end
    local settled = '<ul class="fh-list" role="list">' .. table.concat(rows) .. "</ul>"
    if #rest > 0 then
        local inside = '<ul class="fh-list" role="list">' .. table.concat(rest) .. "</ul>"
        settled = #rows == 0 and inside or settled .. '<details class="fh-fold" id="recipe-needs-rest"><summary>' .. #rest .. " already on the list or at home</summary>" .. inside .. "</details>"
    end
    for i, name in ipairs(unsized) do unsized[i] = '<p class="fh-muted">' .. esc(W.unsized_text(name)) .. "</p>" end
    return U.section("recipe-needs", "What they need", '<ul class="fh-need__for" aria-label="For these">' .. table.concat(dishes) .. "</ul>" .. again .. table.concat(unsized)
        .. '<form id="recipe-needs-form" data-fh-form="recipes_shop" data-fh-then="' .. S.PATH .. '" autocomplete="off">' .. hidden("needs", F.text(picks)) .. (got ~= "" and hidden("got", got) or "")
        .. found_line(sum) .. (#rows > 0 and "<p>Untick what you have at home.</p>" or #rest > 0 and "<p>Nothing is missing. Tick what you need once more.</p>" or "")
        .. (#rows + #rest > 0 and W.no_guarantee(env) .. settled or "")
        .. bare_html(sum, { needs = F.text(picks), got = got }) .. found_html(sum)
        .. (#rows + #rest > 0 and count_button("recipe-needs-go", counted(LISTED, ticked), LISTED) or "") .. "</form>")
end

function F.html(env)
    if not env.can_write or not S.host_ok() or not FH.core.carrier_id(env.tax, "recipe") then return "" end
    local needs = first(env, "needs") ~= ""
    if not needs and first(env, "from") ~= "recipes" then return "" end
    env.reads = true
    if W.weeks_shown(env).unread then return U.notice("The dinners could not be read. Reload the page and try again.", true) end
    return needs and needs_html(env) or picker_html(env)
end

-- On the page that changes a recipe: the way back to the list she came from, or nil.
function F.way_back(env)
    local picks = F.read(first(env, "needs"))
    return #picks.days + #picks.others > 0 and F.url(picks, first(env, "got")) or nil
end

-- The same in its form, for the message that it is saved.
function F.back_fields(env)
    if not F.way_back(env) then return "" end
    local function field(name, value) return value ~= "" and '<input type="hidden" name="' .. name .. '" value="' .. esc(value) .. '" data-fh-keep>' or "" end
    return field("needs", F.text(F.read(first(env, "needs")))) .. field("got", table.concat(readings_in(first(env, "got")), "."))
end

-- ---------------------------------------------------------------------------
-- Onto the list
-- ---------------------------------------------------------------------------

-- `needs` and `got` as in the address, `keys` what is ticked, `shown` what was ticked when she saw it, and `write` the
-- recipes that get their ingredients. The dinners come first, the earliest week first, then the others, all of it from one reading of the
-- weeks and with one line for each thing: 3 onions for the plan and 2 beside it are 5.
A.op("recipes_shop", function(args, env)
    local Q, picks = FH.amounts, F.read(args.needs)
    local ticked, shown, plans, write = {}, {}, {}, {}
    for _, key in ipairs(type(args.keys) == "table" and args.keys or {}) do ticked[tostring(key)] = true end
    for _, key in ipairs(type(args.shown) == "table" and args.shown or {}) do shown[tostring(key)] = true end
    for _, id in ipairs(type(args.write) == "table" and args.write or {}) do write[U.positive_int(id) or 0] = true end
    for _, iso in ipairs(picks.days) do
        local monday = D.week_start(iso)
        plans[monday] = plans[monday] or W.plans_of(env, monday)
    end
    local sum = F.sum_up(env, picks, { got = args.got, write = write, plans = plans })
    if #sum.dishes == 0 then A.fail("These are not planned any more, or the recipes are gone. Reload the page.") end

    local undo, labels, at_home, needed, wrote = {}, {}, {}, {}, {}
    for _, one in ipairs(sum.found) do
        if one.write and one.can_write then
            local parts, e = W.recipe_parts(W.read_recipes({ [one.id] = true })[one.id]), one.e
            local change = { id = one.id, ingredients = table.concat(e.lines, "\n") }
            if e.servings then change.servings = U.int(e.servings) end
            if e.from == "suggested" and parts.how and not parts.how:find(FH.readings.TRIED, 1, true) then change.how = FH.util.trim(FH.readings.TRIED .. "\n\n" .. parts.how) end
            local out = A.OPS.recipe_change(change, env)
            undo[#undo + 1], wrote[#wrote + 1] = out.undo, one.name
        end
    end

    local wanted = {}
    for _, r in ipairs(sum.rows) do wanted[r.key] = r.want ~= nil end
    local function decide(key)
        if wanted[key] and ticked[key] then return true end
        if wanted[key] and shown[key] then return false end
        return nil
    end
    local rows, weeks = go_through(sum.all, sum.asked, decide)
    for _, r in ipairs(rows) do
        if ticked[r.key] then
            labels[#labels + 1] = Q.whole(wanted[r.key] and r.want or r.spare or r.want).label
            if sum.all.home[r.key] then needed[r.key] = true end
            -- She wants what is there already, or usually at home: the plan has it from now on.
            for _, part in ipairs(wanted[r.key] and {} or r.parts) do
                local f = part.f
                if not f.put[r.key] then f.stays[r.key] = f.free[r.key] end
                f.put[r.key] = Q.max(f.put[r.key], f.total[r.key])
                f.left[r.key] = nil
                weeks[part.monday] = f
            end
        elseif decide(r.key) == false then at_home[#at_home + 1] = Q.whole(r.want).plain end
    end
    if #labels == 0 and #wrote == 0 and not next(weeks) then A.fail("Nothing is ticked, so nothing was added.") end

    local out = #labels > 0 and S.add(env, labels, { sum = true }) or { message = "Nothing was added." }
    for _, monday in ipairs(FH.util.sorted_keys(weeks)) do table.insert(undo, 1, W.keep_record(plans[monday][1], weeks[monday])) end
    if next(needed) then table.insert(undo, 1, S.keep_at_home(env, {}, needed)) end
    for i, op in ipairs(out.undo and (out.undo.op == "undo_all" and out.undo.ops or { out.undo }) or {}) do table.insert(undo, i, op) end
    if #at_home > 0 then
        out.message = out.message .. " Left out this time: " .. S.names(at_home) .. "."
        local always = W.always_offer(at_home)
        out.offer = out.offer and { choices = { always.label and always or always.choices[1], unpack(out.offer.choices or { out.offer }) } } or always
    end
    if #wrote > 0 then out.message = out.message .. " Written into " .. (#wrote == 1 and "the recipe" or "the recipes") .. ": " .. S.names(wrote) .. "." end
    out.undo = #undo == 1 and undo[1] or { op = "undo_all", ops = undo }
    return out
end)

-- What went wrong stays in view at the lower edge. The button that goes on from there stands above it then.
FH.css.add([[
.fh-from-recipes{margin:.5rem 0 0}
.fh-pick>li{display:flex;align-items:center;gap:.25rem .75rem;flex-wrap:wrap;border-top:1px solid var(--fh-line)}.fh-pick>li:first-child{border-top:0}.fh-pick>li[hidden]{display:none}.fh-pick .fh-check{flex:1 1 12rem;min-width:0}
.fh-pick__many{display:flex;align-items:center;gap:.4rem;margin:0 0 .35rem 2rem}.fh-hub .fh-pick__many .fh-input{width:4.25rem;margin:0}.fh-pick>li:not(:has(:checked)) .fh-pick__many{display:none}
.fh-stay{position:sticky;bottom:0;z-index:2;background:var(--fh-surface);padding:.5rem 0;margin:.5rem 0 0;border-top:1px solid var(--fh-line)}.fh-stay .fh-btn{width:100%}@media (min-width:40rem){.fh-stay .fh-btn{width:auto}}form:has(>.fh-stay) :is(input,a,button,summary){scroll-margin-bottom:5rem}
.fh-stay:has(>[data-fh-google]){display:flex;flex-wrap:wrap;gap:.5rem}.fh-stay:has(>[data-fh-google]) .fh-btn{flex:1 1 auto}@media (min-width:40rem){.fh-stay:has(>[data-fh-google]) .fh-btn{flex:none}}form:has([data-fh-google]) :is(input,a,button,summary){scroll-margin-bottom:8rem}
.fh-hub:has(.fh-toast--bad:not([hidden])) .fh-stay:has(>[data-fh-google]){bottom:7rem}
#from-recipes .fh-check>span,#recipe-needs-form .fh-check>span{flex:1;min-width:0}#recipe-needs>.fh-actions{margin:0 0 .75rem}
.fh-hub .fh-need__for{margin:0 0 .5rem;padding:0;list-style:none}.fh-need__for li{display:inline}.fh-need__for .fh-muted{white-space:nowrap}.fh-need__for li:not(:last-child)::after{content:" · "}
.fh-hub .fh-need__none{border-top:1px solid var(--fh-line);padding-top:.5rem;margin-bottom:.75rem}.fh-hub .fh-need__none p{margin:.25rem 0;font-size:1rem}.fh-need__bare{display:flex;flex-wrap:wrap;align-items:center;justify-content:space-between;gap:.25rem .75rem;padding:.25rem 0}.fh-need__bare .fh-actions{margin:0}.fh-need__none>.fh-actions{margin:.6rem 0 0}
.fh-hub .fh-need__write{border:0;border-top:1px solid var(--fh-line);margin:.75rem 0 0;padding:.5rem 0 0;min-width:0}.fh-need__write legend{float:left;width:100%;padding:0;font-weight:600}.fh-need__write legend+*{clear:both}
#recipe-needs-form .fh-check .fh-ai__says{margin-left:.15rem;white-space:normal}#recipe-needs-form li:has(>.fh-check){padding:.2rem 0}#recipe-needs-form li.fh-ai{padding-left:.4rem;margin-bottom:2px}
]])
