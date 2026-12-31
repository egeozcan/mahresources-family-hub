-- Dinners that no list of ingredients speaks for: a dish without a recipe, and a recipe nobody has
-- typed the ingredients of. Both ask for the same: buy the dish as it is, write it down, or nothing.
--
--   FH.week.bare_of(view)              those of a week, for the two pages that show them
--   FH.week.bare_html(env, rows, id)   one line for each, with one button and the rest behind the dots
--   FH.week.say_bare(...)              the same behind the message, after several dinners at once
--   FH.week.sized_html(...)            a recipe that is for more or fewer than are at home

local W, D, U = FH.week, FH.dates, FH.ui
local esc = FH.util.esc

-- How many eat at home.
function W.household(env)
    local n = 0
    for _, p in ipairs(env.people or {}) do if p.home then n = n + 1 end end
    return n
end

-- Whether there is something to buy in the words of a dish: "Barbecue" is none.
local function to_buy(env, dish) return FH.shopping.host_ok() and #W.things(dish, env.people) > 0 end

local function put_label(n) return n == 1 and "Put it on the list" or n == 2 and "Put both on the list" or "Put all " .. n .. " on the list" end

-- { week, dish, near, empty }: `empty` is the recipe without ingredients, and `near` the recipes that a
-- dish without one may be meant for.
function W.bare_of(view)
    local out, f = {}, view.food
    for _, dish in ipairs(f and f.other or {}) do
        local read = f.dishes[dish:lower()]
        if read.cooked then out[#out + 1] = { week = view.monday, dish = dish, near = W.meant(dish, read, view.all), view = view } end
    end
    for _, recipe in ipairs(f and f.empty or {}) do out[#out + 1] = { week = view.monday, dish = recipe.name, near = {}, empty = recipe } end
    return out
end

-- Those of these rows that can go on the list as they are called.
function W.by_name_only(env, rows)
    local out = {}
    for _, row in ipairs(rows) do
        if not row.empty and #row.near == 0 and to_buy(env, row.dish) then out[#out + 1] = row end
    end
    return out
end

-- The op that puts one of the recipes in the place of the dish, on all of its days.
local function use(row, near)
    local op, view = { op = "dinners", week = row.week }, row.view
    for _, day in ipairs(view.days) do
        if day.iso >= view.today and (view.dinners[day.iso] or ""):lower() == row.dish:lower() then
            op[day.key], op["was_" .. day.key] = near.dish, view.dinners[day.iso]
        end
    end
    return U.action(near.name, op, { name = "in place of " .. row.dish })
end

-- More of them than this are folded.
W.BARE_SHOWN = 2

-- `rows` as above, `row.later` for one of the next week. `id` begins the ids of the panels.
function W.bare_html(env, rows, id)
    local out, all, empty = {}, {}, true
    for i, row in ipairs(rows) do
        if not row.empty then empty = false end
        local buy = to_buy(env, row.dish) and U.action("Put it on the list", { op = "dish_buy", week = row.week, dish = row.dish }, { name = row.dish }) or nil
        -- What may be a slip for a recipe is asked about by itself.
        if buy and #row.near == 0 then all[#all + 1] = { week = row.week, dish = row.dish } end
        local write = row.empty and W.change_url(row.empty.id, row.week) or W.write_url(row.week, row.dish)
        local choices = {}
        for n = 1, math.min(#row.near, W.IDEAS) do choices[n] = use(row, row.near[n]) end
        local nothing = U.action("Needs nothing", { op = "dish_nothing", dish = row.dish }, { name = row.dish })
        local label = row.empty and "Add the ingredients" or "Write it down"
        local down = '<a class="fh-btn" href="' .. esc(write) .. '" aria-label="' .. label .. ": " .. esc(row.dish) .. '">' .. label .. "</a>"
        -- Written down once, it is never asked about again: that stands in sight.
        if buy then choices[#choices + 1] = buy end
        choices[#choices + 1] = down
        choices[#choices + 1] = nothing
        local main = table.remove(choices, 1)
        local beside = table.remove(choices, 1)
        out[i] = '<li class="fh-bare__two">' .. '<span class="fh-bare__dish">' .. esc(row.dish) .. W.allergy_html(env, { row.dish, named = true }) .. " <small>" .. (row.later and "next week, " or "") .. (row.empty and "no ingredients yet" or "no recipe")
            .. (#row.near > 0 and ". Did you mean:" or "") .. "</small></span>" .. main .. beside
            .. (#choices > 0 and U.pop(id .. "-" .. row.week .. "-" .. row.dish:lower():gsub("[^%w]", function(c) return ("_%x"):format(c:byte()) end), "More for", row.dish, '<div class="fh-ideas">' .. table.concat(choices) .. "</div>", { quiet = true }) or "") .. "</li>"
    end
    if #out == 0 then return "" end
    local names = {}
    for i, row in ipairs(all) do names[i] = W.in_words(row.dish) end
    local fold, says = #out > W.BARE_SHOWN, #out .. (empty and " recipes without ingredients" or " dinners without a recipe")
    local head = #out > 1 and '<div class="fh-bare__head">' .. (fold and "" or "<p>" .. says .. "</p>")
        .. (#all > 1 and U.action(#all == #out and put_label(#all) or "Put " .. FH.shopping.names(names) .. " on the list", { op = "dish_buy", dishes = all }) or "") .. "</div>" or ""
    local rowed = head .. '<ul role="list">' .. table.concat(out) .. "</ul>"
    -- The list to look through has a tick for each of these: said once is enough.
    local class = "fh-bare" .. (#W.by_name_only(env, rows) == #rows and " fh-bare--ticked" or "")
    if fold then return '<details class="fh-fold ' .. class .. '" id="' .. id .. '"><summary id="' .. id .. '-open">' .. says .. "</summary>" .. rowed .. "</details>" end
    return '<div class="' .. class .. '" id="' .. id .. '">' .. rowed .. "</div>"
end

-- After several dinners were typed at once: which of them have nothing to shop by. `changed` are those
-- of plan_week. One alone is asked about by offer_next, with more to choose from.
function W.say_bare(result, env, all, changed)
    local none, empty, buy, told, meant, recipes = {}, {}, {}, {}, {}, W.all_recipes(env.tax)
    for _, c in ipairs(changed) do
        local read, key = all.dishes[c.dish:lower()], c.dish:lower()
        if read and read.cooked and c.dish ~= "" and c.iso >= env.today and not told[key] then
            told[key] = true
            local week = D.week_start(c.iso)
            local near = not read.known and W.meant(c.dish, read, recipes) or {}
            if #near > 0 then meant[#meant + 1] = W.in_words(near[1].name) end
            local function put(into, dish)
                into[#into + 1] = dish
                if #near == 0 and to_buy(env, dish) then buy[#buy + 1] = { week = week, dish = dish } end
            end
            if not read.known then put(none, c.dish) end
            for _, recipe in ipairs(read.empty) do put(empty, recipe.name) end
        end
    end
    if #none > 0 then result.message = result.message:gsub(" No recipe yet%.", "", 1) .. " No recipe yet: " .. FH.shopping.names(none) .. "." end
    if #empty > 0 then result.message = result.message .. " No ingredients yet: " .. FH.shopping.names(empty) .. "." end
    if #meant > 0 then result.message = result.message .. " Did you mean " .. FH.shopping.names(meant) .. "?" end
    if #buy == 0 then return end
    local put = { label = #buy == 1 and "Put " .. W.in_words(buy[1].dish) .. " on the list" or put_label(#buy), op = { op = "dish_buy", dishes = buy } }
    result.offer = result.offer and { choices = { put, unpack(result.offer.choices or { result.offer }) } } or put
end

-- ---------------------------------------------------------------------------
-- A recipe for more, or for fewer, than are at home
-- ---------------------------------------------------------------------------

-- "Goulash" as a dinner for those at home, as the op that says so. `key` is the day.
function W.for_us(env, week, key, dish)
    local n = W.household(env)
    return { label = "Make it for " .. n, op = { op = "dinners", week = week, [key] = dish .. " for " .. n, ["was_" .. key] = dish } }
end

function W.sized_text(read)
    return (#read.rows == 1 and "The recipe" or read.sized.name) .. " is for " .. read.sized.serves .. "."
end

-- Above the ingredients of a week, one line for each such dinner.
function W.sized_html(view)
    local out = {}
    for _, day in ipairs(view.food.days) do
        local read = not day.gone and view.food.dishes[day.name:lower()]
        if read and read.sized then
            local own = W.for_us(view.env, view.monday, W.day_key(day.iso), day.name)
            out[#out + 1] = '<div class="fh-need"><p>' .. esc(D.short(day.iso, view.today) .. ", " .. day.name .. ": " .. W.sized_text(read):gsub("^The", "the")) .. "</p>"
                .. U.action(own.label, own.op, { name = day.name }) .. "</div>"
        end
    end
    return table.concat(out)
end

FH.css.add([[
.fh-bare{margin:0 0 .75rem}
.fh-reveal--short[open]~.fh-bare--ticked{display:none}
.fh-bare__head{display:flex;flex-wrap:wrap;align-items:center;gap:.25rem .75rem;margin:0 0 .25rem}
.fh-hub .fh-bare__head p{flex:1 1 auto;margin:0;font-weight:600}
.fh-bare ul{list-style:none;margin:0;padding:0}
.fh-bare li{display:flex;align-items:center;gap:.35rem;padding:.25rem 0;border-top:1px solid var(--fh-line)}
.fh-bare li:first-child{border-top:0}
.fh-bare__dish{flex:1 1 auto;min-width:0;overflow-wrap:anywhere}
.fh-bare small{display:block;color:var(--fh-muted)}
.fh-bare li>.fh-btn{flex:0 0 auto;max-width:60%}
.fh-bare .fh-pop{flex:none}
.fh-hub .fh-plan__next{margin:.5rem 0}
.fh-bare .fh-bare__two{flex-wrap:wrap}
.fh-bare__two .fh-bare__dish{flex:1 0 100%}
.fh-bare__two .fh-pop{margin-left:auto}
]])
