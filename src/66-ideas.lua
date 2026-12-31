-- "Ask an AI for ideas" on the Week page, behind the hub's own row of ideas: a dinner for each empty day she has ticked, by a
-- wish if she has one. The answer is a reading of the kind "ideas" (src/61-read-tasks.lua) and stands in the address as
-- `ideas`: it is a list to tick, and is still there when a dinner is typed beside it. Nothing of it goes into the fields of the
-- plan, which save themselves, before she puts it there.
--
-- The AI gives a dish, how long it takes and a few words why. When it was last had, whether there is a recipe for it and
-- whom it may not agree with, the hub says itself.
--
--   FH.week.ask_ideas_html(view)   the button and the list, or "" where there is nothing to ask and nothing to show

local W, U, A, D = FH.week, FH.ui, FH.actions, FH.dates
local esc = FH.util.esc

W.IDEAS_AHEAD = 59         -- days, as far as the task goes
W.HAD_LATELY = 28          -- days

local function data(name, value) return " " .. name .. '="' .. esc(FH.json.encode(value)) .. '"' end
local PLAN = { name = "picks[]", none = "Put them on the plan", one = "Put 1 on the plan", many = "Put # on the plan" }

-- What the hub knows about a dish: when it was had, and whether there is a recipe.
local function known(view, dish)
    local name, out = dish:lower(), {}
    for _, group in ipairs({ view.recipe_ideas or {}, view.other_ideas or {} }) do
        for _, idea in ipairs(group) do
            if idea.name:lower() == name or idea.name:lower() == W.for_people(dish):lower() then
                if (idea.last or "") ~= "" and (out.last or "") < idea.last then out.last = idea.last end
                if (idea.near or "") >= view.today then out.near = idea.near end
                out.recipe = out.recipe or idea.id
            end
        end
    end
    return out
end
local function facts(view, e)
    local out, it = {}, known(view, e.dish)
    if e.minutes then out[1] = U.int(e.minutes) .. " minutes" end
    if (e.reason or "") ~= "" then out[#out + 1] = e.reason end
    if it.near then out[#out + 1] = "planned for " .. D.short(it.near, view.today) .. " as well"
    elseif it.last then
        local lately = D.diff(it.last, view.today) < W.HAD_LATELY
        out[#out + 1] = (lately and "had " or "not had since ") .. D.short(it.last, view.today)
    end
    if not it.recipe then out[#out + 1] = "no recipe yet" end
    return table.concat(out, " · "), it.recipe
end

local function list_html(view, reading)
    local env, rows, ticked, open = view.env, {}, 0, 0
    for _, day in ipairs(view.days) do
        for _, e in ipairs(reading.entries) do
            local dish = view.dinners[day.iso]
            if e.day == day.iso and day.iso >= view.today and (dish or ""):lower() ~= e.dish:lower() then
                local side = reading.side.entries[tostring(e.n)] or {}
                local name = D.long(day.iso):match("^%S+")
                if dish then
                    rows[#rows + 1] = '<li><p class="fh-muted">' .. esc(D.short(day.iso, view.today)) .. ": " .. esc(A.brief(dish)) .. " is planned by now, and not " .. esc(e.dish) .. ".</p></li>"
                else
                    local says, recipe = facts(view, e)
                    local note = recipe and env.idea_notes and env.idea_notes[recipe] or nil
                    local texts = W.texts(e.dish, note and (W.ingredients(note)) or {}, note and W.said_in(note) or nil)
                    -- What somebody at home may not eat is ticked by her, if at all.
                    local on = side.on
                    if on == nil then on = not W.contains(env, texts) end
                    open, ticked = open + 1, ticked + (on and 1 or 0)
                    rows[#rows + 1] = '<li><label class="fh-check"><input type="checkbox" id="idea-' .. day.iso .. '" name="picks[]" value="' .. U.int(e.n) .. '"' .. (on and " checked" or "") .. "> <span><span>" .. esc(D.short(day.iso, view.today)) .. "</span> <strong>" .. esc(e.dish)
                        .. "</strong>" .. (says ~= "" and ' <span class="fh-muted">' .. esc(says) .. "</span>" or "") .. W.allergy_html(env, texts) .. "</span></label>"
                        .. (FH.read.status().available and '<button type="button" class="fh-btn"' .. data("data-fh-ideas-ask", { days = { day.iso }, reading = reading.id, wish = reading.wish }) .. ">Another one with AI<span class=\"fh-sr-only\"> for " .. esc(name) .. "</span></button>" or "") .. "</li>"
                end
            end
        end
    end
    if open == 0 then return "" end
    for _, iso in ipairs(reading.none or {}) do
        if not view.dinners[iso] and D.diff(view.monday, iso) >= 0 and D.diff(view.monday, iso) < 7 then rows[#rows + 1] = '<li><p class="fh-muted">No idea came back for ' .. esc(D.short(iso, view.today)) .. ".</p></li>" end
    end
    return '<form id="plan-ideas-form" class="fh-ai" data-fh-form="ideas_plan"' .. data("data-fh-args", { id = reading.id }) .. ' autocomplete="off"><p id="plan-ideas-found" tabindex="-1">Suggested by an AI. Nothing of it is on the plan yet.</p>' .. W.no_guarantee(env)
        .. '<ul class="fh-list fh-ideas__days" role="list">' .. table.concat(rows) .. '</ul><div class="fh-actions"><button type="submit" class="fh-btn fh-btn--main"' .. data("data-fh-count", PLAN) .. ">" .. (ticked == 0 and PLAN.none or ticked == 1 and PLAN.one or (PLAN.many:gsub("#", tostring(ticked)))) .. "</button>"
        .. '<a class="fh-btn" href="' .. esc(W.url(view.monday, "dinners")) .. '" data-fh-never-mind="ideas">Never mind</a></div></form>'
end

function W.ask_ideas_html(view)
    local env = view.env
    if not env.can_write then return "" end
    local id = U.first_value((env.query or {}).ideas)
    local reading = id and FH.readings.get(env, id) or nil
    if reading and reading.kind ~= "ideas" then reading = nil end
    local can, days = FH.read.status().available, {}
    for _, day in ipairs(can and view.days or {}) do
        local off = view.food and view.food.off[day.iso] ~= nil
        if day.iso >= view.today and D.diff(view.today, day.iso) <= W.IDEAS_AHEAD and not view.dinners[day.iso] and not off then
            days[#days + 1] = '<label class="fh-check"><input type="checkbox" id="ask-' .. day.iso .. '" name="days[]" value="' .. day.iso .. '" checked> ' .. esc(D.short(day.iso, view.today)) .. "</label>"
        end
    end
    local list = reading and list_html(view, reading) or ""
    if #days == 0 and list == "" then return "" end
    env.reads = true
    return '<div class="fh-from fh-ask-ideas" data-fh-from="plan-ideas-form">' .. (#days > 0 and '<details class="fh-reveal" id="plan-ask"><summary class="fh-btn" id="plan-ask-open">Ask an AI for ideas</summary>'
            .. '<form id="plan-ask-form" data-fh-ask-ideas autocomplete="off">' .. U.field("plan-ask-wish", "A wish (optional)", U.input("plan-ask-wish", "wish", "text", reading and reading.wish or "", 'maxlength="500" placeholder="quick on Tuesday, use up the pumpkin"'))
            .. '<fieldset class="fh-ask-ideas__days"><legend>For these days</legend>' .. table.concat(days) .. '</fieldset><button type="submit" class="fh-btn fh-btn--main">Ask the AI</button></form></details>' or "")
        .. FH.ui.go_on_html("ideas", "Back to the ideas from before") .. '<div class="fh-from__says"><p role="status"></p><div class="fh-actions" hidden></div></div>' .. list .. "</div>"
end

-- Puts the ticked ones on the plan, `picks` being their numbers in the reading. A day that has got a dinner in the meantime
-- keeps it and is named. What the AI wrote is the name of a dish and nothing else: "every Friday" in it plans no Fridays.
A.op("ideas_plan", function(args, env)
    local reading, picked = FH.readings.get(env, args.id), {}
    if not reading or reading.kind ~= "ideas" then A.fail("These ideas are not kept any more. Ask again.") end
    for _, n in ipairs(type(args.picks) == "table" and args.picks or {}) do picked[tostring(n)] = true end
    local plans, given, keep, mondays, any = {}, {}, {}, {}, false
    for _, e in ipairs(reading.entries) do
        if picked[tostring(e.n)] and e.day >= env.today then
            local monday = D.week_start(e.day)
            any = true
            if not plans[monday] then
                plans[monday] = W.plans_of(env, monday)
                given[monday], mondays[#mondays + 1] = { week = monday, expect = {} }, monday
            end
            local there = W.dinners(plans[monday])[e.day]
            local key = W.DAYS[D.diff(monday, e.day) + 1]
            if there then keep[#keep + 1] = { iso = e.day, dish = there } else given[monday][key], given[monday]["was_" .. key] = e.dish, "" end
        end
    end
    if not any then A.fail("Tick an idea first.") end
    local kept = W.keeping(keep, env)
    table.sort(mondays)
    local weeks, changed, names = {}, {}, {}
    for _, monday in ipairs(mondays) do
        local w = W.plan_week(env, given[monday], plans[monday])
        if #w.changed > 0 then weeks[#weeks + 1] = w end
        for _, c in ipairs(w.changed) do
            changed[#changed + 1] = c
            names[#names + 1] = c.dish .. " on " .. D.short(c.iso, env.today)
        end
    end
    if #changed == 0 then A.fail(kept .. " Nothing else was ticked.") end
    return W.planned(env, "On the plan: " .. FH.shopping.names(names) .. "." .. (kept and " " .. kept or ""), weeks, changed)
end)

FH.css.add([[
.fh-ask-ideas .fh-ai{margin:.5rem 0 1rem}.fh-hub .fh-ask-ideas__days{border:0;margin:0 0 .75rem;padding:0;display:flex;flex-wrap:wrap;gap:0 1.25rem;min-width:0}.fh-ask-ideas__days legend{padding:0;font-size:.875rem;color:var(--fh-muted)}
.fh-ideas__days>li{display:flex;flex-wrap:wrap;align-items:center;gap:0 .75rem;border-top:1px solid var(--fh-line);padding:.35rem 0}.fh-ideas__days>li:first-child{border-top:0}.fh-ideas__days .fh-check{flex:1 1 15rem;min-width:0}.fh-ideas__days .fh-check>span{flex:1;min-width:0}.fh-ideas__days p{margin:.5rem 0}
.fh-ideas__days .fh-btn{margin-left:auto}#plan-ideas-found{margin:0 0 .25rem}
]])
