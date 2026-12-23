-- Two things around a dinner: who cooks it, and the ingredients of a recipe without a day.
--   FH.week.who_cooks(dish, people)      "Jonas cooks curry" -> "curry (Jonas cooks)", "Jonas"
--   FH.week.cook_html(view, day, dish)   "Who cooks?", in the menu of a dinner
--   FH.week.shop_for(env, items, opts)   puts them on the list, without what is always at home
--   op recipe_shop { id, gone, list }    the ingredients of one recipe
local W, A, U, C = FH.week, FH.actions, FH.ui, FH.capture

-- ---------------------------------------------------------------------------
-- Who cooks. It stands behind the dish, "Fish curry (Jonas cooks)", where W.for_people leaves it out.
-- ---------------------------------------------------------------------------

local COOKS = { "cooks", "makes", "is cooking", "is making", "will cook", "cook", "can cook" }

-- Who is meant by one word, of those at home.
local function at_home(people, word)
    local p = word and C.person_named(people or {}, word:lower()) or nil
    return p and p.home and p or nil
end

-- "Jonas cooks lentil soup", "lentil soup, Jonas cooks" and "lentil soup (Jonas)": the dish with the cook in
-- brackets, and the name. Any other dish as it is, and nil.
function W.who_cooks(dish, people)
    local text = FH.util.trim(dish)
    local head, inside = text:match("^(.*%S)%s*%(([^%(%)]+)%)[%s%.!]*$")
    local p = head and at_home(people, (inside:gsub("%s+cooks?$", ""):gsub("%s+is%s+cooking$", "")))
    if p then return head .. " (" .. p.short .. " cooks)", p.short end
    for _, verb in ipairs(COOKS) do
        local first, rest = text:match("^%s*(%S+)%s+" .. verb .. "%s+(.*%S)")
        p = at_home(people, first)
        -- "Jonas cooks for the team", "Jonas cooks dinner": no dish is named.
        if p and rest and rest:find("%a") and not (" for with at on in dinner lunch something us himself herself "):find(" " .. rest:lower():match("^%S+") .. " ", 1, true) then
            return rest .. " (" .. p.short .. " cooks)", p.short
        end
        local before, last = text:match("^(.*%S)[%s,;:%-]+(%S+)%s+" .. verb .. "[%s%.!]*$")
        p = at_home(people, last)
        if p and before and not before:lower():find("%sand$") and not before:find("&$") then return (before:gsub("[%s,;:%-]+$", "")) .. " (" .. p.short .. " cooks)", p.short end
    end
    return dish, nil
end

-- Why somebody can hardly cook that evening: "13:30 Late shift", "17:00 Judo", "away", or nil. `items` are the
-- entries of the page, which reads some around the day.
local FROM, UNTIL = "17:00", "19:00"
function W.busy_cook(env, items, iso, p)
    if (FH.away.gone(env, iso))[p.id] then return "away" end
    for _, item in ipairs(items or {}) do
        local going = item.rule == "event_date" and item.date == iso and not item.skipped and item.owner_id
            and FH.hub.travellers({ with = item.company_text or item.with }, item.owner_id, env.people)
        if going and FH.util.contains(going, p.id) then
            local at, to = item.time, item.time_to
            local shift = C.only_shift(FH.when.words_of(item.title), env.people)
            -- One local each: the host's Lua keeps an old value where one is set to false.
            local all_day = not at and shift and item.title:lower():find("late", 1, true)
            local from_to = at and to and at < UNTIL and (to > FROM or to < at)
            local open_end = at and not to and at < UNTIL and (at >= FROM or shift and at >= "11:00")
            if all_day or from_to or open_end then return (at and at .. " " or "") .. A.brief(item.title) end
        end
    end
    return nil
end

-- One tap says who it is, and one on the same name that it is open again.
function W.cook_html(view, day, dish)
    local env, bare = view.env, (dish:gsub("%s*%([^%(%)]*%s[cC]ooks?[%s%.!]*%)[%s%.!]*$", ""))
    local home, out = FH.hub.takers(env), {}
    if day.iso < env.today or #home < 2 or #home > 6 or bare == "" or W.link_of(dish) or W.cooked(bare) == false then return "" end
    local _, now = W.who_cooks(dish, env.people)
    for i, p in ipairs(home) do
        local busy = W.busy_cook(env, view.items or env.day_items, day.iso, p)
        out[i] = U.action(p.short, { op = "dinners", week = view.monday, [day.key] = p.short == now and bare or bare .. " (" .. p.short .. " cooks)", ["was_" .. day.key] = dish }, {
            name = "cooks " .. bare, pressed = p.short == now,
            html = FH.util.esc(p.short) .. (busy and " <small>" .. FH.util.esc(busy) .. "</small>" or "") })
    end
    return '<div class="fh-ideas fh-cooks" role="group" aria-label="Who cooks?"><p class="fh-muted">Who cooks?</p>' .. table.concat(out) .. "</div>"
end

-- ---------------------------------------------------------------------------
-- What a recipe needs, onto the list
-- ---------------------------------------------------------------------------

-- Amounts that are on the list already are asked about, see S.add: only she knows whether what is there is
-- for something else.
function W.shop_for(env, items, opts)
    local home, want, kept = W.home_of(env), {}, {}
    for _, item in ipairs(items) do
        local q = FH.amounts.read(item)
        if W.at_home({ home = home }, { text = item, key = q.key }) then kept[#kept + 1] = q.plain else want[#want + 1] = item end
    end
    if #want == 0 then return { message = "Nothing to buy: " .. FH.shopping.names(kept) .. (#kept == 1 and " is" or " are") .. " usually at home." } end
    local out = FH.shopping.add(env, want, opts)
    if #kept > 0 then out.message = out.message .. " Usually at home: " .. FH.shopping.names(kept) .. "." end
    return out
end

function W.shop_action(id, label, name, main)
    return U.action(label, { op = "recipe_shop", id = id }, { name = name, class = main and "fh-btn fh-btn--main" or nil })
end

A.op("recipe_shop", function(args, env)
    local row = A.entry("note", args.id, "recipe", env.tax)
    local note = mah.db.query_notes({ mrql = "id = " .. U.int(row.id), limit = 1, include_blocks = true })[1]
    local items = note and W.ingredients(note) or {}
    if #items == 0 then A.fail(row.name .. " has no ingredients yet.") end
    return W.shop_for(env, items, { list = args.list, gone = args.gone })
end)

-- "Ingredients for vegetable curry", typed on the Shopping page: what the recipe needs, or nil for any other line.
function W.shop_line(env, text, opts)
    local read = not text:find("\n", 1, true) and FH.asks.ingredients(text, env) or nil
    if not read then return nil end
    if read.recipe then
        local out = W.shop_for(env, read.items, opts)
        out.message = out.message .. (read.hint and " " .. read.hint or "")
        return out
    end
    if read.kind == "shopping" then return nil end
    local choices = {}
    for i = 1, math.min(#(read.near or {}), 2) do choices[i] = { label = read.near[i].name, op = { op = "shop_add", list = opts.list, text = "ingredients for " .. read.near[i].dish }, clears = true } end
    if read.bare then choices[1] = { label = "Write them down", op = { op = "dinner_page", week = env.today, change = read.bare } } end
    choices[#choices + 1] = { label = "Put the words on the list", op = { op = "shop_add", list = opts.list, items = { text } }, clears = true }
    return { message = read.says .. (#choices > 1 and not read.bare and " Did you mean one of these?" or "") .. " Nothing was added.", offer = { choices = choices } }
end

-- "Vegetable curry", typed there: the button that puts its ingredients in the place of the name, or nil. `lines`
-- are the ones that were just added, { id, was }.
function W.shop_instead(env, name, list, lines)
    local row = #name <= 100 and not name:find("%d") and W.recipes_named(env.tax, { name })[name:lower()] or nil
    local note = row and mah.db.query_notes({ mrql = "id = " .. U.int(row.id), limit = 1, include_blocks = true })[1]
    local n = note and #W.ingredients(note) or 0
    if n == 0 then return nil end
    local line = #(lines or {}) == 1 and lines[1].was == "" and lines[1].id or nil
    return { label = n == 1 and "Add its ingredient instead" or "Add its " .. n .. " ingredients instead", op = { op = "recipe_shop", id = row.id, list = list, gone = line } }
end
