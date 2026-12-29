-- What the hub asks about who belongs to whom (FH.kin): one question at a time, each answered with
-- a tap, on the page People and, one a day, on Today.
--
-- A question is { id, text, choices = { { label, op } or { label, url } }, skip = { key, ... }, today }.
-- `skip` is what "Don't ask" remembers, and `today` whether it is worth asking on Today. "Who
-- lives here?" has `grown` and `children` in place of choices, the people to tick in either row,
-- and one about more than two grown-ups has `ticks`, with the op `sends`.

local N, U = FH.kin, FH.ui
local int = U.int

N.PATH = U.ROOT .. "/people"

-- Under this age somebody is one of the children, from the other one on none of them.
local GROWN, OLD = 16, 31
-- A couple is hardly further apart, as far as the hub guesses.
local COUPLE_YEARS = 16
local NAMES_SHOWN = 5

-- The panel of somebody on People, with a kind chosen: "Theo's Parent is ...".
function N.panel_url(id, kind)
    return N.PATH .. "?person=" .. int(id) .. (kind and "&tie=" .. kind or "") .. "#do-person-" .. int(id)
end

local function no_role(p) return (p.role or "") == "" end
local function is_grown(p) return p.role == "parent" or p.role == "partner" end

local function select_of(people, fn)
    local out = {}
    for _, p in ipairs(people) do if fn(p) then out[#out + 1] = p end end
    return out
end
local function ids_of(people)
    local out = {}
    for i, p in ipairs(people) do out[i] = p.id end
    return out
end
local function names_of(people)
    local out = {}
    for i, p in ipairs(people) do out[i] = p.short end
    return FH.shopping.names(out)
end
local function keys_of(head, people)
    local out = {}
    for i, p in ipairs(people) do out[i] = head .. ":" .. int(p.id) end
    return out
end

local function no(key) return { label = "No", op = { op = "kin_skip", key = { key } } } end

-- Whether nothing is known of how the two belong together.
local function strangers(g, a, b)
    return not (g.ties[a] and g.ties[a][b]) and not (g.raw[a] and g.raw[a][b])
end

-- 0. Who lives here?
local function who_lives_here(env, asked)
    local open = select_of(env.people, function(p) return no_role(p) and not asked["home:" .. int(p.id)] end)
    if #open == 0 then return nil end
    local grown, children = {}, {}
    for _, p in ipairs(open) do
        local age = N.age(p, env.today)
        if not age or age >= GROWN then grown[#grown + 1] = p end
        if not age or age < OLD then children[#children + 1] = p end
    end
    local q = { id = "home", today = true, skip = keys_of("home", open) }
    if #open > 1 then
        q.text, q.grown, q.children, q.asked = "Who lives here?", grown, children, ids_of(open)
        return q
    end
    local p = open[1]
    local function yes(label, field) return { label = label, op = { op = "kin_home", asked = { p.id }, [field] = { p.id } } } end
    q.text, q.choices = "Does " .. p.short .. " live here?", {}
    if #children > 0 then q.choices[1] = yes("Yes, a son or daughter", "children") end
    if #grown > 0 then q.choices[#q.choices + 1] = yes("Yes, a grown-up", "grown") end
    q.choices[#q.choices + 1] = { label = "No", op = { op = "kin_home", asked = { p.id }, nobody = true } }
    return q
end

-- 1. "You call Helga “Mum”. Is Helga your mother?" Only the reader's own words.
local function you_call(env, g, asked, out)
    local me = env.me
    if not me or not g.by[me.id] then return end
    local own = FH.asks.called_by(me)
    for _, p in ipairs(env.people) do
        for _, word in ipairs(FH.util.sorted_keys(own)) do
            local what = FH.capture.FAMILY[word] == "parent" and N.TYPED[word]
            local key = "calls:" .. int(me.id) .. ":" .. int(p.id)
            if what and tostring(own[word]) == int(p.id) and p.id ~= me.id and not asked[key] and not N.close(g, p.id, me.id) and not N.above(g, me.id, p.id) and N.may_be_parent(p, me, env.today) then
                asked[key] = true
                out[#out + 1] = { id = "calls", today = true, skip = { key }, text = "You call " .. p.short .. " “" .. word:gsub("^%l", string.upper) .. "”. Is " .. p.short .. " your " .. N.word_of(what.form, what.sex) .. "?",
                    choices = { { label = "Yes", op = N.relate_op(N.word_of(what.form, what.sex), p.id, me.id) }, no(key) } }
            end
        end
    end
end

-- 2. The parents of the sons and daughters at home, all at once where they may be the same.
local function parents_of(env, g, asked, out)
    local grown = select_of(env.people, is_grown)
    local function fitting(child)
        return select_of(grown, function(p) return strangers(g, p.id, child.id) and N.could_be_parent(p, child, env.today) end)
    end
    local open = select_of(env.people, function(p) return p.role == "child" and not asked["parents:" .. int(p.id)] and #N.of(g, p.id, "parent") == 0 end)
    local groups, at = {}, {}
    for _, child in ipairs(open) do
        local list = fitting(child)
        if #list > 0 then
            local key = asked["alone:" .. int(child.id)] and "alone:" .. int(child.id) or table.concat(keys_of("p", list), " ")
            if not at[key] then
                at[key] = { children = {}, grown = list }
                groups[#groups + 1] = at[key]
            end
            table.insert(at[key].children, child)
        end
    end
    -- Several at once before one alone.
    for _, many in ipairs({ true, false }) do
        for _, one in ipairs(groups) do
            if (#one.children > 1) == many then
                local ids, list = ids_of(one.children), one.grown
                local q = { id = "parents", today = true, skip = keys_of("parents", one.children),
                    text = many and "Who are the parents of " .. names_of(one.children) .. "?" or "Who are " .. one.children[1].short .. "'s parents?" }
                q.choices = {}
                local function say(label, who) q.choices[#q.choices + 1] = { label = label, op = N.relate_op("parent", ids_of(who), ids) } end
                if #list > 2 then
                    q.ticks, q.sends = list, N.relate_op("parent", nil, ids, { most = 2 })
                elseif #list == 2 then
                    say(names_of(list), list)
                    say("Only " .. list[1].short, { list[1] })
                    say("Only " .. list[2].short, { list[2] })
                else
                    say(list[1].short, list)
                end
                q.choices[#q.choices + 1] = many and { label = "Not the same for " .. (#ids == 2 and "both" or "all"), op = { op = "kin_skip", key = keys_of("alone", one.children), apart = true } }
                    or { label = "Somebody else…", url = N.panel_url(ids[1], "parent") }
                out[#out + 1] = q
            end
        end
    end
end

-- 3. A couple? Only where a child in common says so, or where there are no others.
local function couples(env, g, asked, out)
    local grown = select_of(env.people, is_grown)
    for i, a in ipairs(grown) do
        for k = i + 1, #grown do
            local b, key = grown[k], "couple:" .. N.key(a.id, grown[k].id)
            local common = false
            for _, c in ipairs(N.of(g, a.id, "child")) do common = common or N.tie(g, b.id, c, "parent") ~= nil end
            local x, y = N.age(a, env.today), N.age(b, env.today)
            if (common or #grown == 2) and not asked[key] and strangers(g, a.id, b.id) and #N.of(g, a.id, "partner") == 0 and #N.of(g, b.id, "partner") == 0
                and not (x and y and math.abs(x - y) >= COUPLE_YEARS) then
                out[#out + 1] = { id = "couple", today = true, skip = { key }, text = "Are " .. a.short .. " and " .. b.short .. " a couple?",
                    choices = { { label = "Yes", op = N.relate_op("partner", a.id, b.id) }, no(key) } }
            end
        end
    end
end

-- Whose grandparent, brother, sister or friend somebody outside the home is, as their Role says:
-- { text, choices }, or nil where there is nobody to choose.
function N.whose(env, g, p)
    if next(g.ties[p.id] or {}) then return nil end
    local choices = {}
    local function each(list, kind)
        for i, one in ipairs(list) do if i <= NAMES_SHOWN then choices[i] = { label = one.short, op = N.relate_op(kind, p.id, one.id) } end end
    end
    local grown = select_of(env.people, is_grown)
    if p.role == "grandparent" then
        each(select_of(grown, function(one) return N.could_be_parent(p, one, env.today) and #N.of(g, one.id, "parent", true) < 2 end), "parent")
        if #choices == 0 then return nil end
        choices[#choices + 1] = { label = "Somebody else…", url = N.panel_url(p.id, "child") }
        return { text = "Whose parent is " .. p.short .. "?", choices = choices }
    elseif p.role == "relative" then
        -- A little cousin is no brother of anybody who is grown up.
        if (N.age(p, env.today) or GROWN) < GROWN then return nil end
        each(grown, "sibling")
        if #choices == 0 then return nil end
        choices[#choices + 1] = { label = "Something else…", url = N.panel_url(p.id, "relative") }
        return { text = "Whose brother or sister is " .. p.short .. "?", choices = choices }
    elseif p.role == "friend" then
        local list = select_of(env.people, function(one) return one.role == "child" end)
        for _, one in ipairs(grown) do list[#list + 1] = one end
        each(list, "friend")
        if #choices == 0 then return nil end
        choices[#choices + 1] = { label = "Somebody else…", url = N.panel_url(p.id, "friend") }
        return { text = "Whose friend is " .. p.short .. "?", choices = choices }
    end
    return nil
end

-- 4. Who is that? Everybody outside the home whom nothing ties to anybody.
local function who_is_that(env, g, asked, out)
    local grown = select_of(env.people, is_grown)
    if #select_of(env.people, function(p) return p.home end) == 0 then return end
    local function ask(p)
        local key = "who:" .. int(p.id)
        if p.home or no_role(p) or asked[key] or next(g.ties[p.id] or {}) then return end
        local q = N.whose(env, g, p)
        if not q and (p.role == "other") then
            q = { text = "Who is " .. p.short .. "?", choices = {} }
            for i, one in ipairs(grown) do
                if i <= 3 and N.could_be_parent(p, one, env.today) and #N.of(g, one.id, "parent", true) < 2 then
                    q.choices[#q.choices + 1] = { label = one.short .. "'s parent", op = N.relate_op("parent", p.id, one.id) }
                end
            end
            q.choices[#q.choices + 1] = { label = "A relative", op = { op = "kin_home", person_id = p.id, role = "relative" } }
            q.choices[#q.choices + 1] = { label = "A friend", op = { op = "kin_home", person_id = p.id, role = "friend" } }
            q.choices[#q.choices + 1] = { label = "Something else…", url = N.panel_url(p.id) }
        end
        if q then
            q.id, q.skip, q.today = "who", { key }, p.role == "grandparent" or p.role == "friend"
            out[#out + 1] = q
        end
    end
    -- A grandmother first: most follows from her. The others stay where they are in the row, also
    -- once "A friend" has made another question of it.
    for _, p in ipairs(env.people) do if p.role == "grandparent" then ask(p) end end
    for _, p in ipairs(env.people) do if p.role ~= "grandparent" then ask(p) end end
end

-- Everything that is open, in the order in which it is asked.
function N.questions(env, g)
    if not g or not N.can_edit(env.ctx) or not N.has_type(env, "parent") then return {} end
    local asked, out = FH.util.copy(N.asked()), {}
    out[1] = who_lives_here(env, asked)
    you_call(env, g, asked, out)
    parents_of(env, g, asked, out)
    if N.has_type(env, "partner") then couples(env, g, asked, out) end
    if N.has_type(env, "relative") and N.has_type(env, "friend") then who_is_that(env, g, asked, out) end
    return out
end

-- ---------------------------------------------------------------------------
-- As a card
-- ---------------------------------------------------------------------------

local esc = FH.util.esc

-- One row of names to tick.
local function tick_row(id, legend, name, people)
    local out = {}
    for i, p in ipairs(people) do
        out[i] = '<label class="fh-kind"><input type="checkbox" id="' .. id .. "-" .. int(p.id) .. '" name="' .. name .. '[]" value="' .. int(p.id) .. '"> <span>' .. esc(p.short) .. "</span></label>"
    end
    return '<fieldset class="fh-kinds fh-tickrow"><legend>' .. esc(legend) .. "</legend>" .. table.concat(out) .. "</fieldset>"
end

-- The card of a question. opts.today: on Today, where it can wait; opts.more: how many others are
-- open, which Today leads to and People counts.
function N.question_html(q, opts)
    local today = opts and opts.today
    local function op_of(op)
        if not today then return op end
        local out = FH.util.copy(op)
        out.from = "today"
        return out
    end
    local save = '<div class="fh-actions"><button type="submit" class="fh-btn fh-btn--main">Save</button></div></form>'
    local body = ""
    if q.grown then
        body = U.form("kin-home", "kin_home", op_of({ asked = q.asked })) .. (#q.grown > 0 and tick_row("kin-grown", "Grown-ups", "grown", q.grown) or "")
            .. (#q.children > 0 and tick_row("kin-children", "Sons and daughters, of any age", "children", q.children) or "")
            .. '<p class="fh-muted fh-worked">Whoever is not ticked lives elsewhere.</p>' .. save
    elseif q.ticks then
        body = U.form("kin-parents", "relate", op_of(q.sends)) .. tick_row("kin-parent", "Tick one or two", "person_id", q.ticks) .. save
    end
    local buttons = {}
    for i, one in ipairs(q.choices or {}) do
        buttons[i] = one.op and U.action(one.label, op_of(one.op)) or U.link(one.url, one.label, "fh-btn")
    end
    if #buttons > 0 then body = body .. '<div class="fh-actions">' .. table.concat(buttons) .. "</div>" end
    local quiet = today and U.action("Not now", { op = "kin_skip", today = true }, { class = "fh-link" }) or ""
    quiet = quiet .. U.action("Don't ask", op_of({ op = "kin_skip", key = q.skip }), { class = "fh-link", name = q.text })
    local more = opts and opts.more or 0
    if more > 0 and today then
        quiet = quiet .. U.link(N.PATH, int(more) .. " more on People", "fh-link")
    elseif more > 0 then
        quiet = quiet .. '<span class="fh-muted">' .. int(more) .. (more == 1 and " more question" or " more questions") .. "</span>"
    end
    return '<div class="fh-question" id="kin-question" role="group" aria-labelledby="kin-question-text"><p id="kin-question-text" tabindex="-1">' .. esc(q.text) .. "</p>"
        .. body .. '<div class="fh-quiet">' .. quiet .. "</div></div>"
end

-- The one question of the day, for the end of today's list, or "".
function N.today_html(env)
    -- Who is reading is asked first, as soon as somebody lives here whom she can be.
    local home = false
    for _, p in ipairs(env.people) do home = home or p.home end
    if home and not env.me_known or not N.can_edit(env.ctx) or not N.can_read() or #env.people < 2 or not N.may_ask_today(env) then return "" end
    local g = N.fetch(env)
    local open = N.questions(env, g)
    for _, q in ipairs(open) do
        if q.today then return N.question_html(q, { today = true, more = #open - 1 }) end
    end
    return ""
end
