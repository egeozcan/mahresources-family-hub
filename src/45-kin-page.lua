-- The page People: who belongs to whom (FH.kin), changed there and nowhere else. A person's own
-- page and the hub show it and lead here.
--
--   /plugins/family-hub/people                                    the page
--   /plugins/family-hub/people?person=5&tie=parent#do-person-5    with that panel open, "Parent" chosen

local N, U = FH.kin, FH.ui
local H, D = FH.hub, FH.dates
local esc, int = FH.util.esc, U.int

-- From so many people on there is a field to find one.
local FIND_FROM = 8
-- With more than so many ties the form of a panel is behind "Add somebody".
local TIES_OPEN = 4

-- What can be chosen in a panel, in three groups. Each has its other side in the list, so that the
-- sentence can be read from every row. Exact words come after it, or are typed.
local CHOICES = {
    { "Close family", { "parent", "child", "partner", "sibling" } },
    { "Wider family", { "grandparent", "grandchild", "aunt", "niece", "cousin", "godparent", "godchild", "relative" } },
    { "Others", { "friend", "neighbour", "babysitter", "minded" } },
}

local SAYS = { sibling = "Brother or sister", relative = "Other relative" }

local ROLES = { { "parent", "Parent" }, { "partner", "Partner" }, { "child", "Child" }, { "grandparent", "Grandparent" }, { "relative", "Relative" }, { "friend", "Friend" }, { "other", "Other" } }
local ROLE_WORD = {}
for _, r in ipairs(ROLES) do ROLE_WORD[r[1]] = r[2]:lower() end

-- "6, birthday 3 May (in 125 days)", or "" without a birthday.
function N.birthday_text(p, today)
    if not p.born then return "" end
    local nxt = D.next_birthday(p.born, today, p.year_unknown)
    if not nxt then return "" end
    local days, age = D.diff(today, nxt), N.age(p, today)
    return (age and int(age) .. ", " or "") .. "birthday " .. D.day_month(nxt) .. " (" .. (days == 0 and "today" or days == 1 and "tomorrow" or "in " .. int(days) .. " days") .. ")"
end

-- The ties of somebody on one flowing line: "Partner Jonas · Children Lena, Theo". `name` makes the
-- name of each, from an id.
function N.lines_html(lines, name)
    if #lines == 0 then return "" end
    local out = {}
    for i, line in ipairs(lines) do
        local names = {}
        for k, id in ipairs(line.ids) do names[k] = name(id) end
        out[i] = "<li><span>" .. esc(line.label) .. "</span> " .. table.concat(names, ", ") .. "</li>"
    end
    return '<ul class="fh-kin" role="list">' .. table.concat(out) .. "</ul>"
end

-- For the header of a person's page.
function N.header_html(env, id)
    local g = N.fetch(env)
    local p = g and g.by[id]
    if not p then return "" end
    return N.lines_html(N.lines(g, id, true), function(other) return U.link(FH.core.entity_url("group", int(other)), g.by[other].short) end)
        .. (N.can_edit(env.ctx) and U.link(N.PATH .. "?person=" .. int(id) .. "#do-person-" .. int(id), "Who belongs to whom", "fh-btn fh-btn--tap") or "")
end

-- "Paul's mother", for somebody outside the home, or nil.
function N.outside(env, id)
    for _, p in ipairs(env.people) do
        if p.id == id then
            local g = not p.home and N.fetch(env) or nil
            return g and N.phrase(g, id) or nil
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- The panel
-- ---------------------------------------------------------------------------

-- One line for each word that somebody said, with a button that takes it away.
local function ties_html(g, p)
    local out = {}
    for _, line in ipairs(N.lines(g, p.id, false, "stored")) do
        for _, id in ipairs(line.ids) do
            local other, form = g.by[id], line.form
            local sex = N.sex(g, { id = id, tie = { kind = form.kind, variant = form.variant } }) or line.sex
            local op, name = { op = "unrelate", kind = form.n, person_id = id, of = p.id }, p.short .. "'s " .. N.word_of(form, sex) .. " " .. other.short
            if form.kind == "minded" then op, name = { op = "unrelate", kind = "babysitter", person_id = p.id, of = id }, other.short .. "'s babysitter " .. p.short end
            out[#out + 1] = '<li><span><span class="fh-muted">' .. esc(N.label(form, sex)) .. "</span> " .. esc(other.short) .. "</span>" .. U.action("Remove", op, { name = name }) .. "</li>"
        end
    end
    return #out > 0 and '<ul class="fh-ties" role="list">' .. table.concat(out) .. "</ul>" or "", #out
end

-- "Worked out from these: sister Lena, grandparents Karl and Ute."
local function worked_html(g, p)
    local out = {}
    for _, line in ipairs(N.lines(g, p.id, true, "worked")) do
        local word = N.word_of(line.form, line.sex)
        out[#out + 1] = (#line.ids > 1 and N.plural(word) or word) .. " " .. N.names(g, line.ids)
    end
    return #out > 0 and '<p class="fh-muted fh-worked">Worked out from these: ' .. esc(table.concat(out, ", ")) .. ".</p>" or ""
end

-- "Mira is Lena and Theo's [mother] [father]", for as long as nobody has said which.
local function which_html(g, p)
    local one = N.unsaid(g, p.id)
    if not one then return "" end
    local names, buttons = N.names(g, one.ids), {}
    for i, word in ipairs({ one.form.f, one.form.m }) do
        buttons[i] = U.action(word, N.relate_op(word, p.id, one.ids), { name = "what " .. p.short .. " is to " .. names })
    end
    return '<p class="fh-which">' .. esc(p.short .. " is " .. names .. "'s ") .. "<span>" .. table.concat(buttons) .. "</span></p>"
end

-- "Theo's [Friend] is [Paul]".
local function add_form(env, g, p, tie)
    local id = "kin-add-" .. int(p.id)
    local kinds, people = {}, { U.option("", "Choose…", true) }
    local chosen = tie or (p.role == "child" and #N.of(g, p.id, "parent") == 0 and "parent") or "friend"
    for _, group in ipairs(CHOICES) do
        local options = {}
        for _, kind in ipairs(group[2]) do
            if N.has_type(env, kind) then
                local form = N.form(kind)
                options[#options + 1] = U.option(form.n, SAYS[kind] or (form.n:gsub("^%l", string.upper)), kind == chosen)
            end
        end
        if #options > 0 then kinds[#kinds + 1] = '<optgroup label="' .. group[1] .. '">' .. table.concat(options) .. "</optgroup>" end
    end
    for _, one in ipairs(env.people) do if one.id ~= p.id then people[#people + 1] = U.option(int(one.id), one.short) end end
    people[#people + 1] = U.option("new", "Somebody new…")
    local who = '<select class="fh-input" id="' .. id .. '-who" name="person_id"' .. (tie and " data-fh-first" or "") .. ">" .. table.concat(people) .. "</select>"
    return U.form(id, "relate", { of = p.id }) .. '<div class="fh-says"><label for="' .. id .. '-kind">' .. esc(p.short) .. '\'s<span class="fh-sr-only"> relation</span></label>'
        .. U.select(id .. "-kind", "kind", table.concat(kinds)) .. '<label for="' .. id .. '-who">is<span class="fh-sr-only"> who</span></label>' .. who
        .. '<label class="fh-says__new" for="' .. id .. '-name">called</label>' .. '<input class="fh-input fh-says__new" id="' .. id .. '-name" name="name" type="text" autocomplete="off" maxlength="100">'
        .. '</div><p class="fh-muted fh-worked">For mother or father, step-, half- or in-law type it above: <em>Ben is Jonas\'s stepson</em>.</p>'
        .. '<div class="fh-actions"><button type="submit" class="fh-btn fh-btn--main">Add</button></div></form>'
end

-- "Lives here: child", with the Role to change behind it.
local function home_html(p)
    local id, options, role = "kin-role-" .. int(p.id), {}, p.role or ""
    if role == "" then options[1] = U.option("", "Choose…", true) end
    for _, r in ipairs(ROLES) do options[#options + 1] = U.option(r[1], r[2], r[1] == role) end
    return '<details class="fh-pop__foot fh-in" id="' .. id .. '-more"><summary>' .. (not ROLE_WORD[role] and "Lives here or elsewhere: not said yet" or (p.home and "Lives here: " or "Lives elsewhere: ") .. ROLE_WORD[role]) .. "</summary>"
        .. U.form(id, "kin_home", { person_id = p.id }) .. U.field(id .. "-role", p.short .. "'s role. Parent, partner and child live here.", U.select(id .. "-role", "role", table.concat(options)))
        .. '<div class="fh-actions"><button type="submit" class="fh-btn">Save</button></div></form></details>'
end

local function panel_html(env, g, p)
    local wanted = U.positive_int(U.first_value(env.query.person)) == p.id
    local tie = wanted and U.first_value(env.query.tie) or nil
    if tie and not (N.form(tie) and N.has_type(env, tie)) then tie = nil end
    local ties, count = ties_html(g, p)
    local form = add_form(env, g, p, tie)
    if count > TIES_OPEN then
        form = '<details class="fh-pop__foot fh-in" id="kin-more-' .. int(p.id) .. '"' .. (tie and " open" or "") .. "><summary>Add somebody</summary>" .. form .. "</details>"
    elseif count > 0 then
        form = '<div class="fh-pop__foot">' .. form .. "</div>"
    end
    return U.pop("kin-person-" .. int(p.id), "Who belongs to them", p.short, ties .. worked_html(g, p) .. which_html(g, p) .. form .. home_html(p)
        .. H.page_link(FH.core.entity_url("group", int(p.id)), "Open " .. p.short .. "'s page"), { quiet = true })
end

-- ---------------------------------------------------------------------------
-- The page
-- ---------------------------------------------------------------------------

local function row_html(env, g, p, edits)
    local url, pop = FH.core.entity_url("group", int(p.id)), "kin-person-" .. int(p.id)
    local when = N.birthday_text(p, env.today)
    local more = (when ~= "" and '<span class="fh-item__meta">' .. esc(when) .. "</span>" or "")
        .. (g and N.lines_html(N.lines(g, p.id), function(id) return esc(g.by[id].short) end) or "")
    return '<li class="fh-item fh-person" data-key="person:' .. int(p.id) .. '"><span class="fh-avatar" aria-hidden="true">' .. esc(p.emoji or H.first_char(p.name)) .. "</span>"
        .. '<span class="fh-item__main">' .. (edits and H.name_link(url, p.name, pop) or U.link(url, p.name)) .. "</span>"
        .. '<div class="fh-person__more">' .. more .. "</div>"
        .. (edits and '<span class="fh-item__actions">' .. panel_html(env, g, p) .. "</span>" or "") .. "</li>"
end

-- The first number in "030 5550123, Mon to Thu", as a phone dials it, or nil. The 0 of "+49 (0)30" is only for whoever
-- dials without the +49.
local function dials(phone)
    local digits = tostring(phone or ""):match("%+?%d[%d%s%-/%.%(%)]*") or ""
    -- (With two numbers it is the first: "030 5550123 / 0170 5550124".)
    digits = digits:gsub("%s/%s.*$", "")
    if digits:sub(1, 1) == "+" then digits = digits:gsub("%(0%)", "") end
    digits = digits:gsub("[^%d+]", "")
    return #digits > 2 and digits or nil
end

-- The dentist, the school, the plumber: each with its number to tap.
local function places_html(env)
    local clause = FH.rules.entity_clause("institution", env.tax)
    if not clause then return "" end
    local places = H.fetch({ { key = "places", query = clause .. " ORDER BY name ASC", complete = true } }).places
    if places.err then return U.notice("The places and practices could not be read: " .. esc(places.err) .. ". Reload the page to try again.", true, "alert") end
    local rows = {}
    for i, row in ipairs(places.items) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local phone, to = tostring(meta.phone or ""), dials(meta.phone)
        rows[i] = '<li class="fh-item" data-key="place:' .. int(row.id) .. '"><span class="fh-item__main">' .. U.link(FH.core.entity_url("group", int(row.id)), row.name or "") .. "</span>"
            .. (to and '<a class="fh-btn fh-btn--tap" href="tel:' .. to .. '" aria-label="' .. esc("Call " .. (row.name or "") .. ", " .. phone) .. '">' .. esc(phone) .. "</a>"
                or phone ~= "" and '<span class="fh-item__meta">' .. esc(phone) .. "</span>" or "") .. "</li>"
    end
    if #rows == 0 then return "" end
    return U.section("places", "Places and practices", '<ul class="fh-list" role="list">' .. table.concat(rows) .. "</ul>")
end

function N.page_body(env)
    local spec, tax = FH.carrier.person, env.tax
    local id = FH.core.carrier_id(tax, "person")
    local foot = '<p class="fh-actions">' .. (env.can_write and U.link(FH.core.new_url(spec, id), "Add " .. spec.name:lower(), "fh-btn") or "")
        .. (#env.people > 0 and U.link(FH.core.list_url(spec, id), "All details of everyone", "fh-btn") or "") .. "</p>"
    if #env.people == 0 then return '<p class="fh-muted">No people yet.</p>' .. foot .. places_html(env) end
    local parts = {}
    local g, err = N.fetch(env)
    if N.can_read() then
        if err then parts[1] = U.notice("Who belongs to whom could not be read: " .. esc(err) .. ". Reload the page to try again.", true, "alert") end
    else
        parts[1] = '<p class="fh-muted">This mahresources cannot tell the hub yet who belongs to whom. Update it to see and change it here.</p>'
    end
    local edits = g ~= nil and N.can_edit(env.ctx)
    local open = N.questions(env, g)
    local q = open[1]
    if q then parts[#parts + 1] = N.question_html(q, { more = #open - 1 }) end
    if edits then parts[#parts + 1] = "<p class=\"fh-muted fh-type-it\">You can also type it: <em>Paul is Theo's friend</em>.</p>" end

    local home, family, others = {}, {}, {}
    for _, p in ipairs(env.people) do
        local to = p.home and home or (p.role == "grandparent" or p.role == "relative" or g and N.is_family(g, p)) and family or others
        to[#to + 1] = row_html(env, g, p, edits)
    end
    if #env.people >= FIND_FROM then
        parts[#parts + 1] = '<div class="fh-find">' .. U.field("kin-find", "Find somebody", U.input("kin-find", "find", "search", "", 'data-fh-find="people-home people-family people-others" autocomplete="off" maxlength="60"')
            .. '<p class="fh-muted" id="kin-find-says" role="status"></p>') .. "</div>"
    end
    local function part(key, title, rows, opts)
        return #rows > 0 and U.section(key, title, '<ul class="fh-list" id="people-' .. key .. '" role="list">' .. table.concat(rows) .. "</ul>", opts) or ""
    end
    if #home == 0 then
        -- Nobody is said to live here yet: then "Family" and "Others" say nothing either.
        for _, row in ipairs(others) do family[#family + 1] = row end
        parts[#parts + 1] = part("others", "Everybody", family, q and q.id == "home" and { fold = true, count = #family } or nil)
    else
        parts[#parts + 1] = '<div class="fh-kins"><div>' .. part("home", "At home", home) .. "</div><div>" .. part("family", "Family", family)
            .. part("others", "Friends and others", others) .. "</div></div>"
    end
    if #env.people >= 100 then parts[#parts + 1] = '<p class="fh-muted">The hub knows the first 100 people by name. “All details of everyone” has them all.</p>' end
    parts[#parts + 1] = foot
    parts[#parts + 1] = places_html(env)
    return table.concat(parts)
end

U.PAGES[#U.PAGES + 1] = { key = "people", path = N.PATH, label = "People", order = 40 }

function N.register()
    mah.page("people", function(ctx)
        return U.page(ctx, { key = "people", capture = true, body = N.page_body, after = function(env) return env.can_write and FH.memories.photos_dialog(env) or "" end })
    end, {
        title = "People", description = "Who belongs to whom: family, friends and everybody else.",
        menu = false, parent = "index", hide_sidebar = true,
    })
end

FH.css.add([[
.fh-hub #places{margin-top:1rem}
@media (min-width:64rem){.fh-kins{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:0 1rem;align-items:start}}
.fh-type-it{margin:0 0 .75rem;font-size:.9375rem}.fh-find{max-width:30rem;margin:0 0 .75rem}.fh-find p{margin:0}
.fh-hub .fh-person{display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:0 .75rem;align-items:start;padding:.5rem 0}.fh-hub .fh-person[hidden]{display:none}
.fh-person>.fh-avatar{grid-row:1/3;margin-top:.15rem}.fh-hub .fh-person>.fh-item__main{grid-column:2;grid-row:1;font-weight:600}.fh-hub .fh-person>.fh-item__main a{padding:.2rem 0;min-height:0}
.fh-person__more{grid-column:2/4;grid-row:2}.fh-hub .fh-person__more .fh-item__meta{display:block;text-align:left;max-width:none;margin:0}
.fh-hub .fh-person>.fh-item__actions{grid-column:3;grid-row:1;margin:-.5rem 0 -.6rem auto}
.fh-hub .fh-question{border:1px solid var(--fh-line);border-left:.25rem solid var(--fh-link);background:var(--fh-surface);border-radius:.5rem;padding:.75rem;margin:0 0 .75rem}
.fh-question>p{margin:0;font-weight:600}.fh-hub .fh-question .fh-actions{margin:.6rem 0 0;align-items:center;gap:.35rem .5rem}
.fh-hub .fh-question .fh-quiet{display:flex;flex-wrap:wrap;align-items:center;gap:0 1rem;margin:.25rem 0 -.5rem}.fh-hub .fh-question .fh-link{background:none;border:0;padding:0;margin:0;display:inline-flex;align-items:center;font:inherit;font-size:.9375rem;color:var(--fh-muted);text-decoration:underline;min-height:2.75rem;cursor:pointer}
.fh-hub .fh-question .fh-btn[disabled]{opacity:1}.fh-section .fh-question{margin-top:.75rem}.fh-hub .fh-tickrow{margin:.6rem 0 0}
.fh-ties{list-style:none;margin:0;padding:0}.fh-ties li{display:flex;align-items:center;gap:.5rem;padding:.2rem 0;border-top:1px solid var(--fh-line)}.fh-ties li:first-child{border-top:0}.fh-ties li>span{flex:1 1 auto;min-width:0;overflow-wrap:anywhere}
.fh-ties .fh-btn{flex:none}.fh-hub .fh-worked{margin:.4rem 0;font-size:.875rem}
.fh-which>span{display:inline-flex;gap:.5rem}.fh-hub .fh-which{display:flex;flex-wrap:wrap;align-items:center;gap:.35rem .5rem;margin:.4rem 0;font-size:.9375rem}
.fh-says{display:grid;grid-template-columns:fit-content(40%) minmax(0,1fr);gap:.4rem .6rem;align-items:center}.fh-hub .fh-says label{margin:0;font-size:.9375rem;overflow-wrap:anywhere}
.fh-says:not(:has(option[value=new]:checked)) .fh-says__new{display:none}
.fh-in>summary{min-height:2.75rem;display:flex;align-items:center;gap:.4rem;cursor:pointer;font-size:.9375rem;list-style:none}.fh-in>summary::-webkit-details-marker{display:none}
.fh-in>summary::before{content:"";border:.3rem solid transparent;border-left-color:currentColor;border-right:0}.fh-in[open]>summary::before{transform:rotate(90deg)}
]])
