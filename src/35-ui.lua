-- The shared shell of the hub's pages, and the pieces of markup they are built of.
--
-- Every page is FH.ui.page(ctx, page): the setup gate, the page strip, the
-- capture box, a live part that is rendered again after each action, and one
-- status line with Undo. The browser half is public/family-hub.js. Its contract:
--
--   [data-fh-do='{"op":...}']    a button that posts the op to api/do
--   form[data-fh-form="op"]      a form that posts its named fields as that op, with
--                                the values of its data-fh-args='{...}'
--   [data-fh-change='{"op":...}'] a checkbox or select that posts the op with `value`
--   input[type=file][data-fh-photos]  photos, uploaded first and sent as resource_ids, with
--                                the days they were taken on as `taken` and `photo_days`, and
--                                the ones that are new in the library as `fresh`
--                                (#memory-photos and #fh-capture-photos also keep them on the
--                                device until they are saved, a day at most)
--   [data-fh-photos][data-fh-when="id"]  sets the date field with that id to the photos' day, as
--                                long as she has not set it, and says so in "<id>-from"
--   input[data-fh-auto]          a date that is sent only once she has set it herself
--                                Photos she adds are added to the ones chosen before; under
--                                the field they stand small, each with a way out (U.photos_input)
--   form[data-fh-partial]        sends only the fields that were changed
--   [data-fh-set='{"op":...}']   a role=checkbox button that posts the op with the
--                                `checked` it should have; shown at once, sent in order
--   form[data-fh-queue], button[data-fh-do][data-fh-queue]
--                                sent like that too: the form empties itself at once.
--                                What waits to be sent is kept on the device, for the
--                                user in the script's data-user, until it has arrived.
--                                So does an op "dinners" that lost its line; the fields of
--                                its days then say "not sent yet"
--   [data-fh-watch]              in #fh-live: look for other people's changes
--                                every so many seconds, 15 by default; with
--                                data-fh-version (A.version) only when that has changed
--   [data-fh-ideas="day"]        buttons for one day of the form #plan-form
--   form[data-fh-closes]         folds away the details around it once it is saved
--   form[data-fh-start]          goes to its first empty field when the page opens
--   form[data-fh-autosave]       each field is saved on its own when she leaves it, with
--                                what stood there before as was_<name>
--   input[data-fh-find="id"]     shows of the list with that id only what has its words
--   button[data-fh-fill="id"]    writes its text into the field with that id
--   [data-fh-uncovered]          is scrolled up when a message would lie over it
--   textarea[data-fh-names="id"]  ticks the people named in the text in the fieldset
--                                with that id, until she ticks one herself
--   textarea[data-fh-day="id"]   sets the date field with that id to the day the text names
--   button[data-fh-photo='{"id":...}']  opens the panel of the photos without words
--   button[data-fh-set-day]      in the same item: opens it at the date
--   input[data-fh-file='{"id","v","names"}']  a picture of the library to tick; its day is
--                                read from the file and sent as `found`
--   button[data-fh-tick-all]     ticks all of these in its form, or none
--   [data-lightbox-item]         a picture, opened in the host's viewer
--   [data-fh-print]              a button that prints the page once its pictures are there
--   button[data-fh-google="client"]  sends the recipes that are ticked in its form, or the one of its
--                                data-fh-google-recipe, to Google Tasks (public/family-hub-google.js)
--   #fh-live                     replaced by a fresh render after a successful op
--
-- The ops are in FH.actions (src/36-actions.lua and the page files). Pages read
-- fine without JavaScript; changing something from them needs it.

FH.ui = FH.ui or {}
local U = FH.ui
local D = FH.dates
local esc = FH.util.esc

U.ROOT = "/plugins/" .. FH.NAME
U.API = "/v1/plugins/" .. FH.NAME .. "/api"

function U.int(n)
    return string.format("%d", n)
end

function U.link(url, text, class)
    return '<a' .. (class and (' class="' .. class .. '"') or "") .. ' href="' .. esc(url) .. '">' .. esc(text) .. "</a>"
end

function U.notice(html, warn, role)
    return '<div class="fh-notice' .. (warn and " fh-notice--warn" or "") .. '"'
        .. (role and (' role="' .. role .. '"') or "") .. ">" .. html .. "</div>"
end

-- The way back to what an AI had found when she left the page. Which address that is, the device knows
-- (goOn in public/family-hub-read.js), and until then there is nothing to see.
function U.go_on_html(what, label)
    return '<p class="fh-go-on" data-fh-go-on="' .. what .. '" hidden><a class="fh-btn" href="#">' .. esc(label) .. "</a></p>"
end

-- A page section. opts.fold puts the body behind the heading, closed at first;
-- opts.count shows how many entries wait there, and opts.wide lets the script open
-- it where there is room: on a laptop, or from the width it names ("40rem").
function U.section(id, title, body, opts)
    opts = opts or {}
    local head = '<h2 class="fh-section__title" id="' .. id .. '-h">' .. esc(title) .. "</h2>"
    local open = '<section class="fh-section" id="' .. id .. '" aria-labelledby="' .. id .. '-h">'
    if not opts.fold then return open .. head .. body .. "</section>" end
    local count = opts.count and (' <span class="fh-count">' .. U.int(opts.count)
        .. '<span class="fh-sr-only"> entries</span></span>') or ""
    return open .. '<details class="fh-fold" id="' .. id .. '-fold"' .. (opts.wide and (' data-fh-wide="' .. (opts.wide == true and "64rem" or opts.wide) .. '"') or "") .. "><summary>" .. head .. count .. "</summary>"
        .. '<div class="fh-fold__body">' .. body .. "</div></details></section>"
end

function U.sub(text)
    return '<h3 class="fh-section__sub">' .. esc(text) .. "</h3>"
end

function U.list(items)
    if #items == 0 then return "" end
    return '<ul class="fh-list" role="list">' .. table.concat(items) .. "</ul>"
end

-- A button that runs one op. `name` completes the accessible name when the
-- visible label is the same on every row ("Done" -> "Done: Sign the form").
function U.action(label, op, opts)
    opts = opts or {}
    return '<button type="button" class="' .. (opts.class or "fh-btn") .. '" data-fh-do="' .. esc(FH.json.encode(op)) .. '"'
        .. (opts.queue and " data-fh-queue" or "")
        .. (opts.name and (' aria-label="' .. esc(label .. ": " .. opts.name) .. '"') or "")
        .. (opts.pressed ~= nil and (' aria-pressed="' .. tostring(opts.pressed) .. '"') or "") .. ">"
        .. (opts.html or esc(label)) .. "</button>"
end

-- The opening tag of a form that posts an op. `args` go along with its fields;
-- they are no hidden inputs, because an input named "id" would hide the form's own.
function U.form(id, op, args, class)
    return '<form id="' .. id .. '" data-fh-form="' .. op .. '"' .. (class and (' class="' .. class .. '"') or "")
        .. (args and (' data-fh-args="' .. esc(FH.json.encode(args)) .. '"') or "") .. ">"
end

-- The round tick box in front of a to-do.
function U.tick(op, name)
    return U.action("Done", op, { class = "fh-tick", queue = true, name = name, html = '<span aria-hidden="true"></span>' })
end

-- A small panel behind a button. `id` must be unique on the page: the panel is
-- found by it when the page renders again. opts.quiet shows three dots in place
-- of the label.
function U.pop(id, label, name, body, opts)
    local quiet, class = opts and opts.quiet, opts and opts.class or "fh-btn"
    return '<details class="fh-pop' .. (quiet and " fh-pop--quiet" or "") .. '" id="' .. id .. '"><summary class="'
        .. (quiet and "fh-dots" or class) .. '" aria-label="' .. esc(label .. ": " .. name) .. '" title="' .. esc(label) .. '">'
        .. (quiet and '<span aria-hidden="true">&#8943;</span>' or esc(label)) .. '</summary><div class="fh-pop__body"' .. (quiet and ' data-fh-of="' .. esc(name) .. '"' or "") .. ">" .. body .. "</div></details>"
end

function U.option(value, label, selected)
    return '<option value="' .. esc(value) .. '"' .. (selected and " selected" or "") .. ">" .. esc(label) .. "</option>"
end

-- <option>s for the people, after one for nobody yet. With `all`, "All of us" is a choice
-- too, which is settled: nobody is asked for any more.
function U.people_options(people, selected, all)
    local out = { U.option("", "Nobody yet", not selected) }
    if all then out[2] = U.option("all", "All of us", selected == "all") end
    for _, p in ipairs(people) do out[#out + 1] = U.option(U.int(p.id), p.short, p.id == selected) end
    return table.concat(out)
end

-- A labelled control. `control` is the markup of the input that carries `id`.
function U.field(id, label, control)
    return '<div class="fh-field"><label for="' .. id .. '">' .. esc(label) .. "</label>" .. control .. "</div>"
end

function U.input(id, name, kind, value, extra)
    return '<input class="fh-input" id="' .. id .. '" name="' .. name .. '" type="' .. kind .. '" value="' .. esc(value or "") .. '"'
        .. (extra and (" " .. extra) or "") .. ">"
end

function U.select(id, name, options)
    return '<select class="fh-input" id="' .. id .. '" name="' .. name .. '">' .. options .. "</select>"
end

-- True when the viewer may change things. With auth off there is no principal.
function U.can_write(ctx)
    local p = ctx and ctx.principal
    return p == nil or p.role ~= "guest"
end

-- { { id, name, short, emoji, birthday, home } } sorted by name, for selects and the
-- capture parser. `short` is the first name, or the whole name when two share the
-- first; `birthday` is left out when its year is not known; `home` is true for parents
-- and children, and `allergies` is what the viewer may read of theirs.
function U.people(tax)
    local head = FH.rules.entity_clause("person", tax)
    if not head then return {} end
    local result = mah.db.mrql_query(head .. " ORDER BY name ASC", { limit = 100, scope = "global" })
    local out, seen = {}, {}
    for _, row in ipairs(result and result.items or {}) do
        local meta = type(row.meta) == "table" and row.meta or {}
        local p = { id = row.id, name = row.name or "", emoji = type(meta.emoji) == "string" and meta.emoji ~= "" and meta.emoji or nil }
        p.short = U.first_name(p.name)
        p.allergies = type(meta.health) == "table" and type(meta.health.allergies) == "string" and meta.health.allergies or nil
        p.role = meta.role
        -- As it stands on the page, for everybody the same: `called` is changed for each reader.
        p.page_called = type(meta.called) == "string" and meta.called or nil
        p.born, p.year_unknown = D.parse(meta.birthday) and meta.birthday or nil, meta.year_unknown == true
        if type(meta.called) == "string" and meta.called ~= "" then
            p.called = {}
            for word in meta.called:lower():gmatch("[^%s,;/]+") do p.called[word] = true end
        end
        p.home = meta.role == "parent" or meta.role == "partner" or meta.role == "child"
        if meta.year_unknown ~= true and D.parse(meta.birthday) then p.birthday = meta.birthday end
        seen[p.short] = (seen[p.short] or 0) + 1
        out[#out + 1] = p
    end
    for _, p in ipairs(out) do
        if seen[p.short] > 1 or p.short == "" then p.short = p.name end
    end
    return out
end

function U.first_name(name)
    return tostring(name or ""):match("^%S+") or ""
end

-- The pages of the strip, in order. Page files append theirs at load.
U.PAGES = { { key = "hub", path = U.ROOT, label = "Today", order = 0 } }

function U.pages()
    table.sort(U.PAGES, function(a, b) return a.order < b.order end)
    return U.PAGES
end

function U.strip(active)
    local out = {}
    for _, p in ipairs(U.pages()) do
        out[#out + 1] = '<li><a href="' .. p.path .. '"' .. (p.key == active and ' aria-current="page"' or "") .. ">"
            .. esc(p.label) .. "</a></li>"
    end
    return '<nav class="fh-strip" aria-label="Family hub pages"><ul role="list">' .. table.concat(out) .. "</ul></nav>"
end

-- A field for photos: how many are chosen is told, and the script lists them below it.
-- opts.unseen leaves the file field out of sight, for a button elsewhere that opens it. Else a
-- large button is its label: the field itself lies over it unseen, so that it is what is
-- tapped, tabbed to and read out, and files can be dropped on it.
function U.photos_input(id, when, opts)
    local unseen = opts and opts.unseen
    local input = '<input class="' .. (unseen and "fh-input" or "fh-file__input") .. '" id="' .. id .. '" type="file" accept="image/*" multiple data-fh-photos data-fh-when="' .. when .. '"'
        .. (unseen and " hidden" or ' aria-describedby="' .. id .. '-hint"') .. ">"
    if not unseen then
        input = '<div class="fh-file">' .. input .. '<label class="fh-btn" for="' .. id .. '"><span aria-hidden="true">&#128247;</span> Add photos</label>'
            .. '<span class="fh-muted" id="' .. id .. '-hint">No videos</span></div>'
    end
    return input
        .. '<p class="fh-muted fh-chosen__count" id="' .. id .. '-count" role="status"></p><ul class="fh-chosen" id="' .. id .. '-chosen" role="list" aria-label="Chosen photos"></ul>'
end

-- The capture box: one line, and under it what the line was understood as. The
-- script asks api/parse while she types and fills the fields; without an answer
-- yet, the server reads the line itself when it is added.
function U.capture_box(people, read)
    local kinds, repeats = {}, { U.option("", "No", true) }
    for _, k in ipairs(FH.capture.KINDS) do
        kinds[#kinds + 1] = '<label class="fh-kind"><input type="radio" name="kind" value="' .. k.key .. '"> <span>'
            .. esc(k.label) .. "</span></label>"
    end
    for _, o in ipairs(FH.REPEAT_OPTIONS) do
        repeats[#repeats + 1] = U.option(o.value, o.label)
        if o.value == "weekdays" then repeats[#repeats + 1] = U.option("school_days", "Every school day") end
    end
    return '<form class="fh-capture" id="fh-capture" data-fh-form="capture" autocomplete="off">'
        .. '<label class="fh-capture__label" for="fh-capture-text">What do you want to remember?</label>'
        .. '<div class="fh-capture__line"><input class="fh-input" id="fh-capture-text" name="text" maxlength="1000" required '
        .. 'aria-describedby="fh-capture-hint" enterkeyhint="done" placeholder="What to remember?">'
        .. '<button type="button" class="fh-btn" id="fh-capture-photo" aria-label="Add photos" title="Add photos (no videos)"><span aria-hidden="true">&#128247;</span></button>'
        .. '<button type="submit" class="fh-btn fh-btn--main">Add</button></div>'
        .. '<p class="fh-muted fh-capture__hint" id="fh-capture-hint">For example <em>dentist Friday 15:30</em> or '
        .. '<em>bins every other Thursday</em><span class="fh-wide">, <em>buy milk and eggs</em>, <em>water the plants every week</em>, <em>Theo: why is the moon following us?</em></span></p>'
        .. '<div class="fh-capture__photos">' .. U.photos_input("fh-capture-photos", "fh-capture-date", { unseen = true }) .. "</div>" .. (read or "")
        .. '<div class="fh-draft" id="fh-capture-draft" hidden><p role="status"></p><button type="button" class="fh-btn" id="fh-capture-discard">Discard</button></div>'
        .. '<div class="fh-capture__more" id="fh-capture-more" hidden>'
        .. '<div class="fh-capture__read"><p class="fh-capture__says" id="fh-capture-says" role="status"></p></div>' .. FH.memories.event_field("fh-capture-event")
        .. '<ul class="fh-rows" id="fh-capture-rows" role="list" aria-labelledby="fh-capture-says" hidden></ul>'
        .. '<div class="fh-capture__ask" id="fh-capture-ask" role="group" aria-labelledby="fh-capture-ask-text" hidden><p id="fh-capture-ask-text" role="status"></p></div>'
        .. '<input type="hidden" name="both"><input type="hidden" name="sure"><p class="fh-capture__hint" id="fh-capture-note" hidden></p>'
        .. '<div class="fh-capture__as"><fieldset class="fh-kinds" id="fh-capture-kinds"><legend>Save as</legend>' .. table.concat(kinds)
        .. '<button type="button" class="fh-btn" id="fh-capture-kinds-more" aria-expanded="false" aria-controls="fh-capture-kinds">More</button></fieldset>'
        .. '<button type="button" class="fh-btn" id="fh-capture-change" aria-expanded="false" aria-controls="fh-capture-fields">Change<span> who or when</span></button></div>'
        .. '<div class="fh-fields" id="fh-capture-fields" hidden>'
        .. '<div class="fh-fields__wide" data-for="memory">' .. FH.memories.who_field("fh-capture-whom", { people = people }, {}) .. "</div>"
        .. '<div data-for="todo event gift_idea">' .. U.field("fh-capture-who", "Who",
            U.select("fh-capture-who", "person_id", U.people_options(people, nil, true))) .. "</div>"
        .. '<div data-for="todo event memory dinner">' .. U.field("fh-capture-date", "When", U.input("fh-capture-date", "date", "date", nil, 'data-fh-auto aria-describedby="fh-capture-date-from"')) .. "</div>"
        .. '<div data-for="event" data-fh-with="ends_on">' .. U.field("fh-capture-last", "Last day", U.input("fh-capture-last", "ends_on", "date")) .. "</div>"
        .. '<p class="fh-muted fh-from fh-fields__wide" id="fh-capture-date-from" data-for="memory" role="status"></p>'
        .. '<div data-for="todo event">' .. U.field("fh-capture-time", "Time", U.input("fh-capture-time", "time", "time")) .. "</div>"
        .. '<div data-for="event" data-fh-with="time">' .. U.field("fh-capture-time-to", "Ends at", U.input("fh-capture-time-to", "time_to", "time")) .. "</div>"
        .. '<div data-for="todo event">' .. U.field("fh-capture-repeats", "Repeats",
            U.select("fh-capture-repeats", "repeats", table.concat(repeats))) .. "</div>"
        .. '<div data-for="todo event" data-fh-with="repeats">' .. U.field("fh-capture-until", "Until", U.input("fh-capture-until", "until_day", "date")) .. "</div>"
        .. "</div></div></form>"
end

local style = nil
local function css()
    style = style or ("<style>" .. FH.css.build() .. FH.css.hub() .. "</style>")
    return style
end

-- The status line of a page, and the script. The line is outside #fh-live, so a
-- message survives the render that follows an action.
local function foot(photo_category, principal, reads, google)
    local user = principal and U.positive_int(principal.userId)
    return '<div class="fh-toast" id="fh-toast" hidden><p id="fh-status" role="status" aria-live="polite"></p>'
        .. '<span id="fh-choices" class="fh-choices" hidden></span><button type="button" class="fh-btn" id="fh-offer" hidden></button>'
        .. '<button type="button" class="fh-btn" id="fh-undo" aria-describedby="fh-status" hidden>Undo</button>'
        .. '<button type="button" class="fh-btn" id="fh-toast-close" aria-label="Dismiss message">'
        .. '<span aria-hidden="true">&times;</span></button></div>'
        .. '<script src="' .. U.ROOT .. "/public/family-hub.js?v=" .. FH.VERSION .. '" data-api="' .. U.API .. '"'
        .. (photo_category and (' data-photo-category="' .. U.int(photo_category) .. '"') or "") .. (principal and U.positive_int(principal.scopeGroupId) and ' data-limited="' .. U.int(U.positive_int(principal.scopeGroupId)) .. '"' or "")
        .. (user and (' data-user="' .. U.int(user) .. '"') or "") .. " defer></script>"
        .. (reads and '<script src="' .. U.ROOT .. "/public/family-hub-read.js?v=" .. FH.VERSION .. '" defer></script>' or "")
        .. (google and '<script src="' .. U.ROOT .. "/public/family-hub-google.js?v=" .. FH.VERSION .. '" defer></script>' or "")
end

-- Renders one page. page:
--   key       its key in U.PAGES
--   capture   true shows the capture box
--   before    function(env) -> html between the strip and the live part, rendered once
--   body      function(env) -> html of the live part
--   after     function(env) -> html after the live part, rendered once
-- env: { ctx, tax, today, query, people, can_write, is_admin, status }
-- Whatever shows a button that asks an AI, or something that was read, sets env.reads: the page then loads
-- public/family-hub-read.js. So does env.google with the button for Google Tasks.
function U.page(ctx, page)
    FH.begin()
    local function wrap(html) return css() .. '<div class="fh-hub">' .. html .. "</div>" end
    local ok, status = pcall(FH.setup.status, ctx)
    if not ok then
        return wrap(U.notice("Family hub could not check its setup: " .. esc(status), true, "alert"))
    end
    local is_admin = FH.core.is_admin(ctx)
    local gate = FH.hub.gate_html(status, is_admin)
    if gate then return wrap(gate) end

    local tax = status.taxonomy or FH.core.taxonomy()
    local env = {
        ctx = ctx, tax = tax, today = mah.util.today(), query = ctx.query or {}, people = U.people(tax), page = page.key,
        can_write = U.can_write(ctx), is_admin = is_admin, status = status,
    }
    env.me, env.me_known = FH.actions.me(ctx, env.people)
    FH.asks.own_names(env)
    local head = ""
    local good, html = pcall(function()
        head = page.before and page.before(env) or ""
        return page.body(env)
    end)
    if not good then
        mah.log("error", "family-hub page failed", { error = tostring(html) })
        html = U.notice("Family hub could not render: " .. esc(html), true, "alert")
    end
    return wrap(FH.hub.problems_html(status, is_admin) .. FH.hub.outdated_html(status, is_admin)
        .. U.strip(page.key)
        .. (page.capture and env.can_write and U.capture_box(env.people, FH.read.box_html(env)) .. (page.key == "hub" and FH.read.way_in_html(env) or "") or "")
        .. head
        .. '<div id="fh-live">' .. html .. "</div>"
        .. (page.after and page.after(env) or "")
        .. foot(FH.core.carrier_id(tax, "photo"), ctx and type(ctx.principal) == "table" and ctx.principal or nil, env.reads, env.google))
end

-- A positive whole number from a query parameter or a form value, or nil.
function U.positive_int(v)
    if type(v) == "table" then v = v[1] end
    if type(v) == "number" then v = v == math.floor(v) and U.int(v) or nil end
    if v == nil then return nil end
    local n = tonumber((tostring(v):match("^%d+$")))
    return n and n > 0 and n or nil
end

function U.first_value(v)
    if type(v) == "table" then return v[1] end
    return v
end

-- A date a person can read, with the machine's form in the attribute.
function U.time(iso, today)
    return '<time datetime="' .. iso .. '">' .. esc(D.short(iso, today)) .. "</time>"
end
