-- Reading a letter, a card or a receipt with AI: what is seen of it in the hub.
--
--   /plugins/family-hub/read         photos, a PDF or a pasted text to be read, and what was read lately
--   /plugins/family-hub/read?id=…    what was read: compared, put right and saved
--
--   FH.read.box_html(env)       the line under the photos of the capture box
--   FH.read.way_in_html(env)    the way to the read page, below the box on Today
--   FH.read.list_html(env)      "From a photo, with AI" on the Shopping page
--   FH.read.waiting_html(env)   "1 letter read, not saved yet", at the top of the day
--   FH.read.file_button(env, row)  "Read with AI" for a file of the inbox and of "To file"
--   FH.read.admin_html()        why there is no AI here, for the administrator
--   FH.read.register_pages()    the page and the action on files; called by init()
--
-- What was read is drawn from the reading each time (FH.read.view), what she does on the page goes into the reading at
-- once (api/reading), and public/family-hub-read.js does both. A part of the page has `data-part` and an id, so that the
-- script can put in what is new and leave the field she is in alone.

local R, N, U, H, A, D = FH.read, FH.readings, FH.ui, FH.hub, FH.actions, FH.dates
local esc, int, contains = FH.util.esc, U.int, FH.util.contains

R.PATH = U.ROOT .. "/read"
R.FILES = 6           -- what the host takes at once
local HOME = U.ROOT

local MARK = '<span class="fh-ai__says">read by AI</span>'

local function count(n, one, several) return int(n) .. " " .. (n == 1 and one or several or one .. "s") end
local function quoted(text) return "“" .. text .. "”" end
local function listed(words) return FH.shopping.names(words) end

-- What can be read here, asked once for a page.
local function able(env)
    env.reads_with = env.reads_with or R.status()
    return env.reads_with
end

-- ---------------------------------------------------------------------------
-- The way in
-- ---------------------------------------------------------------------------

-- "a letter, a card or a PDF", by what the model takes.
local function what_goes(can)
    if not can.images then return "a letter or an e-mail" end
    return can.pdf and "a letter, a card or a PDF" or "a letter or a card"
end

-- Without a photo or a long pasted text the line is not to be seen (15-css-hub).
function R.box_html(env)
    local can = able(env)
    if not can.available then return "" end
    env.reads = true
    return '<div class="fh-capture__ai" id="fh-capture-ai"' .. (can.images and " data-images" or "") .. '><button type="button" class="fh-btn" id="fh-capture-read">Read what is on it with AI</button></div>'
end

function R.way_in_html(env)
    local can = able(env)
    if not can.available or not env.can_write then return "" end
    return '<p class="fh-read-way">' .. U.link(R.PATH, "Read " .. what_goes(can) .. " with AI") .. "</p>"
end

-- On the Shopping page: the photo of a list on paper, whose lines are looked over like everything else that was read.
function R.list_html(env)
    if not able(env).images then return "" end
    env.reads = true
    return '<button type="button" class="fh-btn" data-read-list>From a photo, with AI</button><input type="file" hidden multiple tabindex="-1" aria-hidden="true" accept="image/*">'
end

local READABLE = {
    image = { "image/jpeg", "image/png", "image/webp", "image/gif", "image/heic", "image/heif", "image/avif", "image/tiff", "image/bmp" },
    pdf = { "application/pdf" }, text = { "text/plain", "text/markdown" },
}
function R.file_button(env, row)
    local can, kind = able(env), nil
    if not can.available or not env.can_write or row.entity_type ~= "resource" then return "" end
    for key, types in pairs(READABLE) do if contains(types, row.contentType) then kind = key end end
    if not kind or kind == "image" and not can.images or kind == "pdf" and not can.pdf then return "" end
    env.reads = true
    return '<button type="button" class="fh-btn" data-read-library="' .. int(row.id) .. '" aria-label="' .. esc("Read with AI: " .. (row.name or "")) .. '">Read with AI</button>'
end

function R.admin_html()
    local out = {}
    for i, line in ipairs(R.status().lines) do
        out[i] = '<p class="fh-muted" data-read-why>' .. (line.href and U.link(line.href, line.text) or esc(line.text)) .. "</p>"
    end
    return table.concat(out)
end

-- The day something was read on, as one says it within the week: "today", "yesterday", "on Friday".
local function on_day(day, today)
    local ago = D.diff(day, today) or 0
    return ago <= 0 and "today" or ago == 1 and "yesterday" or ago < 7 and "on " .. D.long(day):match("^%a+") or "on " .. D.short(day, today)
end

local function letters(env, day)
    local out = {}
    for _, one in ipairs(N.list(env, day)) do if one.kind == "letter" then out[#out + 1] = one end end
    return out
end

-- What waits to be saved stands on Today, and can be cleared from there: a reminder that stays for ever is one too many.
function R.waiting_html(env)
    if not env.can_write then return "" end
    local open, rows = {}, {}
    for _, one in ipairs(letters(env, true)) do if one.state == "open" and not one.quiet then open[#open + 1] = one end end
    if #open == 0 then return "" end
    for i, one in ipairs(open) do
        if i > 3 then break end
        local name = one.label .. ", read " .. on_day(one.day, env.today)
        rows[i] = '<li class="fh-read-wait__row" data-key="reading:' .. esc(one.id) .. '">' .. (#open > 1 and "<span>" .. esc(name) .. "</span> " or "")
            .. (one.last and '<span class="fh-muted">kept until ' .. esc(D.long(one.until_day):match("^%a+")) .. "</span> " or "")
            .. '<span class="fh-read-wait__do"><a class="fh-btn" href="' .. esc(N.PAGE .. one.id) .. '" aria-label="' .. esc("Check it: " .. name) .. '">Check it</a> '
            .. U.action("Discard", { op = "read_discard", id = one.id }, { name = name }) .. "</span></li>"
    end
    return '<div class="fh-read-wait" id="read-waiting"><p>' .. count(#open, "letter") .. " read, not saved yet</p>"
        .. '<ul role="list">' .. table.concat(rows) .. "</ul>" .. (#open > 3 and U.link(R.PATH .. "#lately", "All that was read") or "") .. "</div>"
end

local function lately_html(env)
    local rows = {}
    for i, one in ipairs(letters(env)) do
        if i > 20 then break end
        local state
        if one.state == "saved" then state = one.saved .. " saved" .. ((one.left or 0) > 0 and ", " .. one.left .. " left out" or "")
        elseif one.state == "discarded" then state = "discarded"
        elseif one.count == 0 then state = "nothing in it for the hub"
        elseif one.quiet then state = "all in the hub already"
        else state = "not saved yet" .. (one.last and ", kept until " .. D.long(one.until_day):match("^%a+") or "") end
        rows[#rows + 1] = '<li class="fh-item" data-key="reading:' .. esc(one.id) .. '"><span class="fh-item__main">' .. U.link(N.PAGE .. one.id, one.label .. ", " .. on_day(one.day, env.today):gsub("^on ", "")) .. "</span>"
            .. '<span class="fh-item__meta">' .. (one.state == "open" and not one.quiet and '<span class="fh-pill fh-pill--warn">' .. esc(state) .. "</span>" or esc(state)) .. "</span></li>"
    end
    if #rows == 0 then return "" end
    return U.section("lately", "Read lately", '<ul class="fh-list" role="list">' .. table.concat(rows) .. '</ul><p class="fh-muted fh-read-small">What was read is kept for a week, for you alone.</p>')
end

local function back_html() return '<p class="fh-read-back">' .. U.link(HOME, "‹ Today") .. "</p>" end

-- The read page without a reading: what is to be read, and what was read lately.
local function start_html(env)
    local can = able(env)
    if not env.can_write then return back_html() .. U.notice("Your account can only read the hub.") end
    if not can.available then
        local why = {}
        for i, line in ipairs(env.is_admin and can.lines or {}) do why[i] = "<p>" .. (line.href and U.link(line.href, line.text) or esc(line.text)) .. "</p>" end
        return back_html() .. U.section("read-start", "Read with AI", "<p>Reading with AI is not possible here at the moment. What was read stays, and can be checked and saved.</p>" .. table.concat(why)) .. lately_html(env)
    end
    env.reads = true
    local files = ""
    if can.images then
        local what = can.pdf and "Photos or PDF" or "Photos"
        files = '<div class="fh-file fh-read-pick"><input class="fh-file__input" id="read-files" type="file" accept="image/*' .. (can.pdf and ",application/pdf,.pdf" or "") .. '" multiple data-fh-photos data-fh-files data-read-max="' .. R.FILES .. '" aria-describedby="read-files-hint">'
            .. '<label class="fh-btn" for="read-files"><span aria-hidden="true">&#128247;</span> ' .. what .. "</label></div>"
            .. '<p class="fh-muted fh-read-small" id="read-files-hint">' .. R.FILES .. " at most. Several pages of one letter go together.</p>"
            .. '<p class="fh-muted fh-chosen__count" id="read-files-count" role="status"></p><ul class="fh-chosen" id="read-files-chosen" role="list" aria-label="Chosen files"></ul>'
    end
    return back_html() .. U.section("read-start", "Read " .. what_goes(can) .. " with AI",
        '<p class="fh-muted">The AI makes a list of what is on it. You compare it, and only then is anything saved. Before anything goes out you see what, and to whom.</p>'
        .. "<noscript>" .. U.notice("This page needs JavaScript. Without it nothing can be read.") .. "</noscript>"
        -- (method="dialog": before its script is there, a form that is sent would put the letter into the address.)
        .. '<form id="read-form" method="dialog" autocomplete="off"' .. (can.link and " data-link" or "") .. ">" .. files
        .. '<div class="fh-field"><label for="read-text">' .. (can.images and "Or paste the text of an e-mail" or "Paste the text") .. '</label><textarea class="fh-input" id="read-text" name="text" rows="' .. (can.images and 3 or 8) .. '" maxlength="' .. N.TYPED .. '"></textarea></div>'
        .. U.field("read-note", "Anything to add?", U.input("read-note", "note", "text", "", 'maxlength="300" aria-describedby="read-note-hint" enterkeyhint="done"'))
        .. '<p class="fh-muted fh-read-small" id="read-note-hint">For example <em>this is for Theo</em></p>'
        .. '<p class="fh-read-wrong" id="read-form-says" role="alert" hidden></p>'
        .. '<div class="fh-actions"><button type="submit" class="fh-btn fh-btn--main">Read with AI</button><button type="button" class="fh-btn" id="read-first" hidden>Read only the first part with AI</button></div></form>')
        .. lately_html(env)
end

-- ---------------------------------------------------------------------------
-- One entry: what it says
-- ---------------------------------------------------------------------------

local function names_of(env, ids)
    local out = {}
    for _, id in ipairs(type(ids) == "table" and ids or {}) do
        local p = H.person_in(env, id)
        if p then out[#out + 1] = p.short end
    end
    return out
end

local function when_text(v, env)
    if not v.date then return nil end
    local day, today = D.short(v.date, env.today), env.today
    local text = day
    if v.repeats then text = (H.repeats_label(v.repeats, v.date) or "again and again") .. (v.ends_on and ", " .. D.diff(v.date, v.ends_on) + 1 .. " days each time" or "") .. ", from " .. day
    elseif v.ends_on then text = day .. " to " .. D.short(v.ends_on, today)
    elseif v.kind == "todo" then text = "by " .. day end
    if v.time then text = text .. ", " .. v.time .. (v.time_to and " to " .. v.time_to or "") elseif v.time_to then text = text .. ", until " .. v.time_to end
    if v.repeats and v.repeats_until then text = text .. ", until " .. D.short(v.repeats_until, today) end
    local off, block = FH.read.parts.days_off(v), v.kind == "event" and v.ends_on ~= nil
    if #off > 0 then text = text .. ", not " .. FH.read.parts.days_text(off)
    elseif v.repeats and v.not_on and not block then
        local days = {}
        for i, one in ipairs(v.not_on) do days[i] = D.day_month(one) end
        text = text .. ", not on " .. listed(days)
    end
    return text
end

local function value_text(f, value, env)
    if f.type == "people" then return listed(names_of(env, value)) end
    if f.type == "person" then return (H.person_in(env, value) or {}).short end
    if type(value) == "boolean" then return value and "yes" or "no" end
    if type(value) == "table" then return table.concat(value, ", ") end
    for _, o in ipairs(f.options or {}) do if o.value == value then return o.label end end
    if f.type == "date" then return D.day_month(value) .. " " .. value:sub(1, 4) end
    if f.name == "amount" then return ("%.2f"):format(value) .. " " .. FH.CURRENCY end
    return tostring(value)
end

local DATED = { event = true, todo = true }
local function facts_html(v, env)
    -- What stands on the entry in a field of its own, or in its heading.
    local APART = { title = true, lines = true, steps = true, details = true, bring = true }
    if DATED[v.kind] then
        local out = { when_text(v, env) or v.kind == "todo" and "no day" or "no day yet" }
        local about, with = names_of(env, v.about), names_of(env, v.with)
        -- (Of a to-do whose job it is stands below.)
        if v.all then out[#out + 1] = "everyone" elseif #about > 0 then out[#out + 1] = (v.kind == "todo" and "for " or "") .. listed(about) end
        if #with > 0 then out[#out + 1] = "with " .. listed(with) end
        if v.location then out[#out + 1] = v.location end
        if v.cancelled then out[#out + 1] = "called off" end
        for i, one in ipairs(out) do out[i] = "<span>" .. esc(one) .. "</span>" end
        return '<p class="fh-read-facts">' .. table.concat(out, " · ") .. "</p>"
    end
    local out = {}
    for _, f in ipairs(R.KIND[v.kind].fields) do
        local value = v[f.name]
        if value ~= nil and not APART[f.name] and not (f.name == "document_kind" or f.name == "record_kind" or f.name == "notice_unit" and v.notice) then
            local text = f.name == "about" and v.all and "everyone" or value_text(f, value, env)
            if f.name == "notice" and v.notice_unit then text = count(value, (v.notice_unit:gsub("s$", ""))) end
            if text and text ~= "" then out[#out + 1] = "<div><dt>" .. esc(f.label) .. "</dt><dd>" .. esc(text) .. "</dd></div>" end
        end
    end
    return #out > 0 and '<dl class="fh-read-dl">' .. table.concat(out) .. "</dl>" or ""
end

-- ---------------------------------------------------------------------------
-- One entry: its fields
-- ---------------------------------------------------------------------------

-- What is asked for first. The others are there when the letter has them, else behind "More".
local FIRST = {
    event = { title = true, date = true, ends_on = true, time = true, time_to = true, location = true, about = true, bring = true, details = true },
    todo = { title = true, date = true, about = true, bring = true, details = true },
}
-- What is worth the whole width; the others stand two by two.
local WIDE = { title = true, location = true, about = true, with = true, whose = true, bring = true, details = true, lines = true, steps = true, not_on = true, address = true, opening_hours = true, website = true, kind = true, no_school = true, away = true, cancelled = true, for_tax = true, auto_renews = true }

-- (`f`, since an entry has a heading and a panel of its own, which are called as fields are.)
local function field_id(n, name) return "read-" .. int(n) .. "-f-" .. name end

-- Its value as the page sends it back, and what it is called in the page.
local function group(n, f, control, opts)
    opts = opts or {}
    local by_ai = opts.by_ai
    return '<div class="fh-field' .. (WIDE[f.name] and " fh-read-wide" or "") .. (by_ai and " fh-ai" or "") .. '" data-read-field="' .. f.name .. '" data-read-type="' .. f.type .. '"'
        .. (opts.group and ' role="group" aria-labelledby="' .. opts.group .. '"' or "") .. ">" .. control .. '<p class="fh-read-wrong" id="' .. field_id(n, f.name) .. '-wrong" hidden></p></div>'
end

local function label_html(id, f, by_ai, text)
    return '<label for="' .. id .. '">' .. esc(text or f.label) .. (by_ai and " " .. MARK or "") .. "</label>"
end

-- Names to tap, one or several of them.
local function names_html(id, name, kind, people, chosen, first)
    local out = {}
    for i, c in ipairs(first or {}) do out[i] = c end
    for _, p in ipairs(people) do out[#out + 1] = { value = int(p.id), label = p.short, on = chosen(p.id) } end
    for i, c in ipairs(out) do
        out[i] = '<label class="fh-kind"><input type="' .. kind .. '" id="' .. id .. "-" .. esc(c.value ~= "" and c.value or "none") .. '" name="' .. name .. '" value="' .. esc(c.value) .. '"' .. (c.on and " checked" or "") .. "> <span>" .. esc(c.label) .. "</span></label>"
    end
    return table.concat(out)
end

local INPUT = { date = "date", number = "text", integer = "text", uri = "text", email = "email", string = "text" }
local EXTRA = { number = ' inputmode="decimal"', integer = ' inputmode="numeric"', uri = ' inputmode="url" autocapitalize="off"', email = ' autocapitalize="off"' }

local function field_html(e, v, f, env)
    local n = int(v.n)
    local id, value = field_id(n, f.name), v[f.name]
    -- (What the hub has worked out, or she has changed, is not the AI's.)
    local by_ai = value ~= nil and not v.hers[f.name] and e[f.name] ~= nil and not f.hub and not (v.worked and v.worked[f.name])
    if f.type == "people" then
        local all = f.name == "about" and (v.kind == "event" or v.kind == "todo") and { { value = "all", label = "Everyone", on = v.all } } or nil
        if v.by_letter then by_ai = false end
        return group(n, f, '<fieldset class="fh-kinds"><legend>' .. esc(f.label) .. (by_ai and " " .. MARK or "") .. "</legend>"
            .. names_html(id, f.name, "checkbox", env.people, function(p) return type(value) == "table" and contains(value, p) end, all) .. "</fieldset>", { by_ai = by_ai })
    elseif f.type == "person" then
        return group(n, f, label_html(id, f) .. U.select(id, f.name, U.people_options(env.people, value)))
    elseif f.type == "boolean" then
        return group(n, f, '<label class="fh-check"><input type="checkbox" id="' .. id .. '" name="' .. f.name .. '"' .. (value == true and " checked" or "") .. "> <span>" .. esc(f.label) .. (by_ai and " " .. MARK or "") .. "</span></label>", { by_ai = by_ai })
    elseif f.type == "enum" then
        local options = {}
        if f.name ~= "save_as" then options[1] = U.option("", "–", value == nil) end
        for _, o in ipairs(f.options) do options[#options + 1] = U.option(o.value, o.label, o.value == value) end
        return group(n, f, label_html(id, f, by_ai) .. U.select(id, f.name, table.concat(options)), { by_ai = by_ai })
    elseif f.type == "lines" or f.type == "text" then
        local text = f.type == "lines" and table.concat(value or {}, "\n") or value or ""
        local rows = 1
        for line in (text .. "\n"):gmatch("(.-)\n") do rows = rows + math.max(1, math.ceil(#line / 60)) end
        return group(n, f, label_html(id, f, by_ai, f.type == "lines" and f.label .. ", one thing per line") .. '<textarea class="fh-input" id="' .. id .. '" name="' .. f.name .. '" rows="' .. math.max(2, math.min(rows, 24)) .. '" maxlength="' .. int(f.max or 12000) .. '">' .. esc("\n" .. text) .. "</textarea>", { by_ai = by_ai })
    elseif f.type == "days" then
        local out = {}
        for i = 1, #(value or {}) + 1 do
            out[i] = '<input class="fh-input" type="date" id="' .. id .. "-" .. i .. '" name="' .. f.name .. '" value="' .. esc(value and value[i] or "") .. '" aria-label="' .. esc((value and value[i]) and f.label .. ", day " .. i or f.label .. ", one more day") .. '">'
        end
        return group(n, f, '<span class="fh-read-label" id="' .. id .. '-h">' .. esc(f.label) .. (by_ai and " " .. MARK or "") .. '</span><div class="fh-read-days">' .. table.concat(out) .. "</div>", { by_ai = by_ai, group = id .. "-h" })
    end
    local time = f.name == "time" or f.name == "time_to"
    if f.name == "amount" and value then value = ("%.2f"):format(value) end
    return group(n, f, label_html(id, f, by_ai) .. U.input(id, f.name, time and "time" or INPUT[f.type] or "text", value and tostring(value) or "", (EXTRA[f.type] or "") .. (f.type == "string" and not time and ' maxlength="' .. int(f.max or 300) .. '"' or "")), { by_ai = by_ai })
end

local function kind_html(v)
    local id, options = field_id(v.n, "kind"), {}
    for i, k in ipairs(R.KINDS) do options[i] = U.option(k.key, k.label, k.key == v.kind) end
    return group(int(v.n), { name = "kind", type = "enum" }, '<label for="' .. id .. '">This is</label>' .. U.select(id, "kind", table.concat(options)))
end

-- A recipe and a shopping list stand open: there it is the amounts that have to be compared.
local OPEN = { recipe = { lines = true, steps = true }, shopping = { lines = true } }

-- The panel behind Change. A field that the letter has said something about stays where it is when she empties it.
local function change_html(e, one, env)
    local v, first, more = one.entry, {}, {}
    local open, said_more = OPEN[v.kind] or {}, false
    for _, f in ipairs(R.KIND[v.kind].fields) do
        if not open[f.name] and f.name ~= "whose" then
            local early = not FIRST[v.kind] or FIRST[v.kind][f.name] or e[f.name] ~= nil
            table.insert(early and first or more, field_html(e, v, f, env))
            if not early and v.hers[f.name] and v[f.name] ~= nil then said_more = true end
        end
    end
    local also = ""
    for _, note in ipairs(one.notices) do
        if note.key == "also" and not note.answer then also = '<div class="fh-read-also">' .. FH.read.note_html(v.n, note) .. "</div>" end
    end
    local id = "read-" .. int(v.n)
    return kind_html(v) .. also .. '<div class="fh-read-fields">' .. table.concat(first) .. "</div>"
        .. (#more > 0 and '<details class="fh-in" id="' .. id .. '-more"' .. (said_more and " open" or "") .. '><summary>More</summary><div class="fh-read-fields">' .. table.concat(more) .. "</div></details>" or "")
end

-- ---------------------------------------------------------------------------
-- What the hub notices and asks
-- ---------------------------------------------------------------------------

local function choice_html(id, c, pressed, what, class)
    return '<button type="button" class="fh-btn' .. (class or "") .. '" id="' .. id .. '" aria-pressed="' .. tostring(pressed) .. '" ' .. what .. ">" .. esc(c.label) .. "</button>"
end

-- One notice, with the way out as buttons. `n` is nil for what is asked once for all of it.
function R.note_html(n, note, side)
    local id, out = "read-" .. (n and int(n) or "top") .. "-" .. note.key:gsub("[^%w]", "-"), {}
    for i, c in ipairs(note.choices or {}) do
        local pressed = note.answer ~= nil and note.answer == c.value or note.answer == nil and c.chosen == true
        local what
        if c.about and not n then
            local about = side and side.about
            pressed = about ~= nil and (about == c.about or type(about) == "table" and type(c.about) == "table" and #about == 1 and about[1] == c.about[1]) or false
            what = 'data-read-about="' .. esc(FH.json.encode(c.about)) .. '"'
        elseif note.key == "file" and c.value == "photo" then
            what = nil
            out[i] = '<span class="fh-file"><input class="fh-file__input" type="file" accept="image/*" id="' .. id .. "-" .. i .. '" data-read-own="' .. int(n) .. '"><label class="fh-btn" for="' .. id .. "-" .. i .. '"><span aria-hidden="true">&#128247;</span> ' .. esc(c.label) .. "</label></span>"
        else
            what = 'data-read-answer="' .. esc(FH.json.encode({ n = n, key = note.key, value = c.value, calm = note.calm })) .. '"'
        end
        if what then out[i] = choice_html(id .. "-" .. i, c, pressed, what) end
    end
    if note.key == "day" and n then
        table.insert(out, 1, '<span class="fh-field" data-read-field="date" data-read-type="date"><label class="fh-sr-only" for="' .. id .. '-date">The day</label>' .. U.input(id .. "-date", "date", "date", "") .. "</span>")
    end
    if note.link then out[#out + 1] = U.link(note.link.url, note.link.label, "fh-btn") end
    local asks = note.question and note.answer == nil
    if #out == 0 then return '<p class="fh-read-note' .. (note.calm and " fh-read-note--calm" or "") .. '" data-read-note="' .. esc(note.key) .. '">' .. esc(note.text) .. "</p>" end
    return '<div class="fh-read-note' .. (asks and " fh-read-note--asks" or note.calm and " fh-read-note--calm" or "") .. '" data-read-note="' .. esc(note.key) .. '" role="group" aria-labelledby="' .. id .. '"' .. (asks and " data-read-open" or "") .. ">"
        .. '<p id="' .. id .. '" tabindex="-1">' .. (asks and '<strong class="fh-read-asks">Question</strong> ' or "") .. esc(note.text) .. '</p><div class="fh-actions">' .. table.concat(out) .. "</div></div>"
end

-- "Changed now: day, time." with what she had before, and the way back to it.
local function changed_html(e, v, env)
    if not e.changed and not e.had and not e.new then return "" end
    local n, words, back = int(v.n), {}, {}
    local k = R.KIND[v.kind]
    if e.changed and e.changed.kind then words[1] = "what it is" end
    for _, f in ipairs(k.fields) do
        local had, was = e.had and e.had[f.name], e.changed and e.changed[f.name]
        if was then
            words[#words + 1] = f.name == "about" and "whom it is about" or f.label:gsub("^%u%l", string.lower)
            if had == nil and type(was) == "string" and was ~= "" then words[#words] = words[#words] .. " (it was " .. (f.type == "date" and D.short(was, env.today) or was) .. ")" end
        end
        if had ~= nil and v[f.name] ~= had then
            local text = had == "" and "nothing there" or f.type == "date" and D.short(had, env.today) or value_text(f, had, env)
            back[#back + 1] = '<p class="fh-read-had">You had ' .. esc(text) .. '. <button type="button" class="fh-btn" id="read-' .. n .. "-" .. f.name .. '-back" data-read-back="' .. esc(FH.json.encode({ n = v.n, field = f.name, value = had })) .. '">' .. esc("Take back " .. (had == "" and "“nothing”" or text)) .. "</button></p>"
        end
    end
    return '<p class="fh-read-now"><span class="fh-pill fh-pill--info">' .. (e.new and "new now" or "changed now") .. "</span>" .. (#words > 0 and " " .. esc(listed(words)) or "") .. "</p>" .. table.concat(back)
end

-- ---------------------------------------------------------------------------
-- The check page
-- ---------------------------------------------------------------------------

local function file_name(reading, n)
    local file = reading.files[n]
    if not file then return "" end
    if file.kind ~= "image" then return file.name ~= "" and file.name or file.kind == "pdf" and "PDF" or "Text" end
    local images, at = 0, 0
    for i, one in ipairs(reading.files) do if one.kind == "image" then images = images + 1 if i <= n then at = images end end end
    return images > 1 and "Photo " .. at or "Photo"
end

-- "1 photo", "2 photos and a PDF", "a pasted text".
local function files_text(reading)
    local n, out = { image = 0, pdf = 0, text = 0 }, {}
    for _, file in ipairs(reading.files) do n[file.kind] = (n[file.kind] or 0) + 1 end
    if n.image > 0 then out[#out + 1] = count(n.image, "photo") end
    if n.pdf > 0 then out[#out + 1] = n.pdf == 1 and (n.image > 0 and "a PDF" or "1 PDF") or n.pdf .. " PDFs" end
    if n.text > 0 then out[#out + 1] = count(n.text, "text file") end
    if reading.pasted then out[#out + 1] = "a pasted text" end
    return listed(out)
end

local function label_of(reading) return (reading.letter or "") ~= "" and reading.letter or "Letter" end

-- The pictures are on the device she took them with, and the script puts them in. A file of the library is there already.
local function files_html(reading)
    local out = {}
    for n, file in ipairs(reading.files) do
        if file.kind ~= "text" then
            local name = file_name(reading, n)
            local picture = file.resource and file.kind == "image" and '<img src="/v1/resource/preview?id=' .. int(file.resource) .. '&amp;height=1200" alt="" decoding="async">' or ""
            out[#out + 1] = '<figure class="fh-read-file fh-read-file--' .. file.kind .. '" data-read-file="' .. n .. '" id="read-file-' .. n .. '">'
                .. (file.kind == "pdf" and file.resource and '<a class="fh-read-file__open" href="/v1/resource/view?id=' .. int(file.resource) .. '" target="_blank" rel="noopener"><span aria-hidden="true">&#128196;</span> ' .. esc(name) .. '<span class="fh-sr-only">, opens in a new tab</span></a>'
                    or '<button type="button" class="fh-read-file__open" id="read-large-' .. n .. '" data-read-large="' .. n .. '" aria-label="' .. esc((file.kind == "pdf" and "Open " or "See large: ") .. name) .. '"' .. (picture == "" and " hidden" or "") .. ">" .. picture .. "</button>")
                .. '<figcaption><span class="fh-read-file__name">' .. (file.kind == "pdf" and not file.resource and '<span aria-hidden="true">&#128196;</span> ' or "") .. esc(name) .. '</span><span class="fh-read-file__says" data-read-says></span>'
                .. (not file.resource and '<span class="fh-file" data-read-missing hidden><input class="fh-file__input" type="file" id="read-again-' .. n .. '" accept="' .. (file.kind == "pdf" and "application/pdf,.pdf" or "image/*") .. '" data-read-again="' .. n .. '"><label class="fh-btn" for="read-again-' .. n .. '">' .. (file.kind == "pdf" and "Choose the PDF again" or "Choose the photo again") .. "</label></span>" or "")
                .. "</figcaption></figure>"
        end
    end
    return #out > 0 and '<div class="fh-read__files" id="read-pictures" aria-label="What was read" role="group">' .. table.concat(out) .. "</div>" or ""
end

local function part(id, html, class) return '<div id="' .. id .. '" data-part' .. (class and ' class="' .. class .. '"' or "") .. ">" .. html .. "</div>" end

-- What it says, compared with the letter: title, facts, what to bring, and the words it was read from.
local function words_html(e, v)
    local out = {}
    if v.bring and v.kind ~= "shopping" then out[#out + 1] = '<p class="fh-read-line">To bring: ' .. esc(table.concat(v.bring, ", ")) .. "</p>" end
    if v.details then out[#out + 1] = '<p class="fh-read-line fh-read-details">' .. esc(v.details) .. "</p>" end
    if (e.quote or "") ~= "" then out[#out + 1] = '<blockquote class="fh-read-quote">' .. esc(quoted(e.quote)) .. "</blockquote>" end
    return table.concat(out)
end

local function whose_html(v, env)
    local home = {}
    for _, p in ipairs(env.people) do if p.home then home[#home + 1] = p end end
    if #home == 0 then home = env.people end
    if v.whose and not contains((function() local ids = {} for i, p in ipairs(home) do ids[i] = p.id end return ids end)(), v.whose) then home[#home + 1] = H.person_in(env, v.whose) end
    if #home == 0 then return "" end
    local id = field_id(v.n, "whose")
    return '<fieldset class="fh-kinds fh-read-whose" data-read-field="whose" data-read-type="person"><legend>Whose job?</legend>'
        .. names_html(id, "whose", "radio", home, function(p) return p == v.whose end, { { value = "", label = "Nobody yet", on = v.whose == nil } }) .. "</fieldset>"
end

local function thumbs_html(reading, v)
    if #reading.files < 2 then return "" end
    local out = {}
    for _, n in ipairs(v.files or {}) do
        local file = reading.files[n]
        if file and file.kind == "image" and #out < 3 then
            out[#out + 1] = '<button type="button" class="fh-read-thumb" id="read-' .. int(v.n) .. "-thumb-" .. n .. '" data-read-large="' .. n .. '" aria-label="' .. esc("See large: " .. file_name(reading, n)) .. '">'
                .. (file.resource and '<img src="/v1/resource/preview?id=' .. int(file.resource) .. '&amp;height=300" alt="">' or "") .. "</button>"
        end
    end
    return table.concat(out)
end

-- (A list has no name of its own.)
local function title_of(v)
    return v.kind == "shopping" and count(#(v.lines or {}), "thing") .. " for the shopping list" or v.title
end

local function entry_html(e, one, reading, env)
    local v = one.entry
    local n = int(v.n)
    local id, kind = "read-" .. n, R.KIND[v.kind].label
    local title = title_of(v)
    if v.kind == "event" and v.shift then kind = "Shift" end
    local notes, calm = {}, {}
    for _, note in ipairs(one.notices) do
        if note.key ~= "also" or note.answer then notes[#notes + 1] = R.note_html(v.n, note)
        else calm[#calm + 1] = '<p class="fh-read-note fh-read-note--calm" data-read-note="also">' .. esc(note.text) .. "</p>" end
    end
    local tick
    if one.open then tick = '<span class="fh-read-tick fh-read-tick--asks" aria-hidden="true">?</span>'
    elseif one.no_tick or one.yours then tick = '<span class="fh-read-tick" aria-hidden="true">–</span>'
    else tick = '<label class="fh-read-tick"><input type="checkbox" id="' .. id .. '-on" data-read-on' .. (one.ticked and " checked" or "") .. ' aria-labelledby="' .. id .. "-kind " .. id .. '-title"></label>' end
    local off = not one.ticked and not one.open
    local head = tick .. '<div class="fh-read-entry__top"><span class="fh-read-kind" id="' .. id .. '-kind">' .. esc(kind) .. "</span>"
        .. (one.open and '<span class="fh-pill fh-pill--warn">Question</span>' or off and not one.yours and not v.out and '<span class="fh-muted">' .. (one.does.what == "nothing" and "nothing to add" or "left out") .. "</span>" or "")
        .. "</div>"
        .. '<div class="fh-read-entry__body"><h3 class="fh-read-title" id="' .. id .. '-title" tabindex="-1">' .. esc(title) .. "</h3>"
        .. facts_html(v, env) .. changed_html(e, v, env) .. words_html(e, v) .. table.concat(notes) .. table.concat(calm)
        .. (v.kind == "todo" and not v.cancelled and not (v.out and v.on ~= true) and whose_html(v, env) or "") .. "</div>" .. thumbs_html(reading, v)
    local open = {}
    for _, f in ipairs(R.KIND[v.kind].fields) do if (OPEN[v.kind] or {})[f.name] then open[#open + 1] = field_html(e, v, f, env) end end
    return '<li class="fh-read-entry fh-ai' .. (one.open and " fh-read-entry--asks" or off and " fh-read-entry--off" or "") .. '" id="' .. id .. '" data-key="' .. id .. '" data-read-entry="' .. n .. '">'
        .. '<form id="' .. id .. '-form" autocomplete="off" aria-labelledby="' .. id .. '-title">' .. part(id .. "-head", head, "fh-read-entry__head")
        .. (#open > 0 and part(id .. "-open", table.concat(open), "fh-read-entry__open") or "")
        .. '<details class="fh-in fh-read-change" id="' .. id .. '-change"><summary>Change<span class="fh-sr-only">: ' .. esc(title) .. "</span></summary>" .. part(id .. "-fields", change_html(e, one, env)) .. "</details></form></li>"
end

-- With which entry each photo is kept. What is a receipt is the photo itself, and there is nothing to choose.
local function keep_html(reading, view, env)
    local files, out, titles, owners = R.files_to(reading, view), {}, {}, {}
    for _, one in ipairs(view.entries) do
        local v = one.entry
        titles[v.n], owners[v.n] = title_of(v), type(v.about) == "table" and v.about[1] or v.whose
    end
    -- Two of one name: their days tell them apart.
    local named = {}
    for _, title in pairs(titles) do named[title] = (named[title] or 0) + 1 end
    for _, one in ipairs(view.entries) do
        local v = one.entry
        if named[titles[v.n]] > 1 and v.date then titles[v.n] = FH.memories.cut(titles[v.n], 45) .. ", " .. D.short(v.date, env.today) end
    end
    for _, file in ipairs(files) do
        local name = #files > 1 and file_name(reading, file.n) or nil
        local id = "read-keep-" .. file.n
        -- (An account that may only upload for somebody has to name one.)
        local owner = file.to and owners[file.to] and ' data-owner="' .. int(owners[file.to]) .. '"' or ""
        if file.paper then
            out[#out + 1] = '<p class="fh-read-keep" data-read-keeps="' .. file.n .. '" data-paper' .. owner .. ">" .. esc(name or (file.kind == "pdf" and "The PDF" or "The photo")) .. " will be filed as " .. esc(quoted(titles[file.to])) .. ".</p>"
        elseif #file.choices > 0 then
            local options = {}
            for i, n in ipairs(file.choices) do options[i] = U.option(int(n), "with " .. quoted(FH.memories.cut(titles[n], 60)), n == file.to) end
            options[#options + 1] = U.option("none", file.resource and "with none of them" or "do not keep it", file.to == nil)
            out[#out + 1] = '<div class="fh-read-keep" data-read-keeps="' .. file.n .. '"' .. owner .. '><label for="' .. id .. '">Keep ' .. esc(name and name:gsub("^Photo", "photo") or (file.kind == "pdf" and "the PDF" or "the photo")) .. "</label>"
                .. '<select class="fh-input" id="' .. id .. '" data-read-keep="' .. file.n .. '">' .. table.concat(options) .. "</select></div>"
        end
    end
    return table.concat(out)
end

-- The buttons at the thumb: how much will be saved, or what is still to be answered, or why there is nothing to save.
local function bar_html(reading, view)
    local open = 0
    for _, note in ipairs(view.top) do if note.question then open = open + 1 end end
    for _, one in ipairs(view.entries) do if one.open then open = open + 1 end end
    local main, says
    if open > 0 then
        local all = view.ticked
        for _, one in ipairs(view.entries) do if one.open then all = all + 1 end end
        main = '<button type="button" class="fh-btn fh-btn--main" id="read-go">Go to the ' .. (open == 1 and "open question" or "next question") .. "</button>"
        says = (open == 1 and "1 question is open. " or open .. " questions are open. ") .. "Then " .. (all > 0 and count(all, "entry", "entries") or "it") .. " can be saved"
    elseif view.there then main, says = U.link(HOME, "Back to Today", "fh-btn fh-btn--main"), "Everything here is in the hub already"
    elseif view.ticked == 0 then says = "Nothing is ticked"
    else main = '<button type="button" class="fh-btn fh-btn--main" id="read-save">Save ' .. count(view.ticked, "entry", "entries") .. "</button>" end
    return part("read-bar", (says and '<p id="read-bar-says">' .. says .. "</p>" or "") .. '<div class="fh-actions">' .. (main or "") .. U.action("Discard", { op = "read_discard", id = reading.id }) .. "</div>", "fh-read-bar__in")
end

-- "There is more on it, after 14 March": a request of its own, and its own page.
local function more_html(reading, env)
    if not reading.more then return "" end
    for _, one in ipairs(N.list(env)) do
        if one.rest_of == reading.id then return U.notice("What comes after that has been read as well. " .. U.link(N.PAGE .. one.id, "Open it")) end
    end
    return U.notice("<p>There is more on it" .. (reading.more_after and ", after " .. esc(reading.more_after) or "") .. ".</p>"
        .. (able(env).available and '<div class="fh-actions"><button type="button" class="fh-btn" id="read-rest" data-read-rest="' .. esc(reading.more_after or "the last of these entries") .. '">Read the rest with AI</button></div>' or ""), true)
end

local function tell_html(reading, env)
    if not able(env).available then return "" end
    return '<details class="fh-in fh-read-tell" id="read-tell"><summary>Something wrong or missing? Tell the AI</summary><form id="read-fix-form" method="dialog" autocomplete="off">'
        .. '<label for="read-fix">What is wrong or missing?</label><textarea class="fh-input" id="read-fix" name="fix" rows="2" maxlength="1000" aria-describedby="read-fix-hint"></textarea>'
        .. '<p class="fh-muted fh-read-small" id="read-fix-hint">For example <em>the trip is on the 22nd, and Lena has one too</em>. What you have changed stays.</p>'
        .. '<div class="fh-actions"><button type="submit" class="fh-btn"' .. (reading.conversation and "" or " data-read-anew") .. ">" .. (reading.conversation and "Tell the AI" or "Let the AI read it again with this") .. "</button></div></form></details>"
end

local function memory_html(reading)
    for _, file in ipairs(reading.files) do
        if file.kind == "image" and not file.resource then return '<button type="button" class="fh-link" id="read-memory">Keep it as a memory instead</button>' end
    end
    return ""
end

-- What the script has to know of a reading.
local function data_attrs(reading, env)
    local files, copies = {}, N.copies(env, reading)
    for n, file in ipairs(reading.files) do files[n] = { n = n, kind = file.kind, name = file.name, resource = file.resource, copy = copies[n] or nil } end
    return ' data-read-id="' .. esc(reading.id) .. '" data-state="' .. esc(reading.state) .. '" data-device="' .. esc(reading.key or "") .. '" data-conversation="' .. esc(reading.conversation or "") .. '"'
        .. (reading.pasted and " data-pasted" or "") .. ' data-hint="' .. esc(reading.hint or "") .. '" data-files="' .. esc(#files > 0 and FH.json.encode(files) or "[]") .. '"'
end

local function wrap(reading, env, title, html)
    return back_html() .. '<section class="fh-read" id="read" aria-labelledby="read-title"' .. data_attrs(reading, env) .. '><h2 class="fh-read__title" id="read-title" tabindex="-1">' .. esc(title) .. "</h2>" .. html .. "</section>"
end

local function another_html(env, class)
    return able(env).available and U.link(R.PATH, "Read another with AI", class or "fh-btn") or ""
end

-- Nothing on it: a photo of a birthday cake is a memory, and a letter in small print is read again.
local function nothing_html(reading, env)
    local again = able(env).available and '<form id="read-again-form" method="dialog" autocomplete="off">' .. U.field("read-hint", "Is there something on it? Say what to look for", U.input("read-hint", "note", "text", reading.hint or "", 'maxlength="300"'))
        .. '<div class="fh-actions"><button type="submit" class="fh-btn">Read it again with AI</button></div></form>' or ""
    return wrap(reading, env, "Nothing here for the hub", '<p class="fh-muted fh-read__sub">' .. esc(label_of(reading) .. (files_text(reading) ~= "" and ", " .. files_text(reading) or "")) .. ". The AI has found no date, no job and nothing else to keep.</p>"
        .. '<div class="fh-read__cols">' .. files_html(reading) .. '<div class="fh-read__main">' .. again .. '<div class="fh-actions">' .. memory_html(reading):gsub('"fh%-link"', '"fh-btn"') .. another_html(env) .. "</div></div></div>")
end

local function open_html(reading, env)
    if #reading.entries == 0 then return nothing_html(reading, env) end
    local view, rows, top = R.view(reading, env), {}, {}
    for i, one in ipairs(view.entries) do rows[i] = entry_html(reading.entries[i], one, reading, env) end
    for _, note in ipairs(view.top) do if note.key ~= "more" then top[#top + 1] = R.note_html(nil, note, reading.side) end end
    if reading.stays then
        top[#top + 1] = U.notice('<p>What was changed after it was saved has stayed in the hub.</p><div class="fh-actions">' .. U.action("Take it back too", { op = "read_undo", id = reading.id, anyway = true }) .. "</div>", true)
    end
    if reading.unused then top[#top + 1] = U.notice((reading.unused == 1 and "One more entry" or U.int(reading.unused) .. " more entries") .. " could not be used. Compare with the letter.", true) end
    if view.partial then top[#top + 1] = U.notice("There is so much in the hub on these days that not all of it could be looked through. Something of this may be in it already.") end
    local open = 0
    for _, one in ipairs(view.entries) do if one.open then open = open + 1 end end
    for _, note in ipairs(view.top) do if note.question then open = open + 1 end end
    local files = files_text(reading)
    local rest = reading.rest_of and N.get(env, reading.rest_of)
    return wrap(reading, env, "Check what was read", '<p class="fh-muted fh-read__sub">' .. esc(label_of(reading) .. (files ~= "" and ", " .. files or "")) .. ". Read by AI, which can be wrong: compare."
        .. (rest and " " .. U.link(N.PAGE .. rest.id, "The first part of it") or "") .. "</p>"
        .. '<div class="fh-read__cols">' .. files_html(reading) .. '<div class="fh-read__main" data-read-count="' .. #view.entries .. '" data-read-questions="' .. open .. '">'
        .. part("read-top", more_html(reading, env) .. table.concat(top)) .. '<ul class="fh-read__list" role="list">' .. table.concat(rows) .. "</ul>"
        .. part("read-keep", keep_html(reading, view, env)) .. '<div class="fh-read__after">' .. tell_html(reading, env) .. memory_html(reading) .. "</div>"
        .. '<div class="fh-read-bar"><p class="fh-read-lost" id="read-lost" hidden></p>' .. bar_html(reading, view) .. "</div></div></div>")
end

-- The other parts of a long one that wait to be saved.
local function parts_html(reading, env)
    local out = {}
    for _, one in ipairs(N.list(env)) do
        local before = one.id == reading.rest_of
        if (before or one.rest_of == reading.id) and one.state == "open" and not one.quiet then
            out[#out + 1] = U.notice(esc(before and "What comes before this is not saved yet: " or "What comes after this is not saved yet: ") .. count(one.count, "entry", "entries") .. ". " .. U.link(N.PAGE .. one.id, "Check it"), true)
        end
    end
    return table.concat(out)
end

-- After Save, for as long as the reading is kept: what became of each, what was left out, and the way back.
local function saved_html(reading, env)
    local saved, rows, left, by = type(reading.saved) == "table" and reading.saved or {}, {}, {}, {}
    -- (Number 0 is what was done about a question above the entries: a line, and no entry.)
    local done = N.saved_of(reading)
    for i, one in ipairs(saved) do
        by[one.n or 0] = true
        local more = {}
        if one.text then more[1] = '<p class="fh-read-line">' .. esc(one.text) .. "</p>" end
        for _, note in ipairs(type(one.notes) == "table" and one.notes or {}) do more[#more + 1] = '<p class="fh-read-note" data-read-note="saved">' .. esc(note) .. "</p>" end
        for k, offer in ipairs(type(one.offers) == "table" and one.offers or {}) do
            more[#more + 1] = '<div class="fh-actions">' .. (offer.text and "<span>" .. esc(offer.text) .. "</span> " or "") .. (offer.taken and '<span class="fh-muted">' .. esc(offer.label) .. ": done</span>"
                or U.action(offer.label, { op = "read_save", id = reading.id, only = one.n, also = k })) .. "</div>"
        end
        rows[i] = '<li class="fh-read-done" data-key="saved-' .. i .. '"><span class="fh-read-done__tick" aria-hidden="true">✓</span><div><p class="fh-read-title">' .. (one.url and U.link(one.url, one.title or "Saved") or esc(one.title or "Saved")) .. "</p>" .. table.concat(more) .. "</div></li>"
    end
    local view = done < #reading.entries and R.view(reading, env) or { entries = {} }
    for _, one in ipairs(view.entries) do
        local v = one.entry
        if not by[v.n] and not one.yours then
            local id, notes, add = "read-" .. int(v.n), {}, one.does.what == "nothing" and "Add it anyway" or "Add it"
            for _, note in ipairs(one.notices) do if note.key ~= "also" and (note.question or not note.choices) then notes[#notes + 1] = R.note_html(v.n, note) end end
            left[#left + 1] = '<li class="fh-read-left" id="' .. id .. '" data-key="' .. id .. '" data-read-entry="' .. int(v.n) .. '"><form id="' .. id .. '-form" autocomplete="off"><div class="fh-read-left__row"><div><span class="fh-read-kind">' .. esc(R.KIND[v.kind].label) .. (one.does.what == "nothing" and ", in the hub already" or "") .. '</span><p class="fh-read-title" id="' .. id .. '-title">' .. esc(title_of(v)) .. "</p>" .. (DATED[v.kind] and facts_html(v, env) or "") .. "</div>"
                .. (not one.open and '<button type="button" class="fh-btn" data-read-add="' .. int(v.n) .. '" id="' .. id .. '-add" aria-label="' .. esc(add .. ": " .. title_of(v)) .. '">' .. add .. "</button>" or "") .. "</div>" .. table.concat(notes) .. "</form></li>"
        elseif one.yours then
            for _, note in ipairs(one.notices) do if note.key == "trip" then rows[#rows + 1] = '<li class="fh-read-done" data-key="yours-' .. int(v.n) .. '"><span class="fh-read-done__tick" aria-hidden="true">→</span><div><p class="fh-read-title">Yours to change</p>' .. R.note_html(v.n, note) .. "</div></li>" end end
        end
    end
    -- A list on paper: what counts is the things, and the list is where she was.
    local things = 0
    if done == 1 and #reading.entries == 1 then
        local v = R.view(reading, env).entries[1].entry
        things = v.kind == "shopping" and #(v.lines or {}) or 0
    end
    local title = things > 0 and count(things, "thing", "things") .. (things == 1 and " is" or " are") .. " on the list" or done == 1 and "1 entry is saved" or done .. " entries are saved"
    return wrap(reading, env, title, '<p class="fh-muted fh-read__sub">' .. esc(label_of(reading) .. ", read " .. on_day(reading.made_on, env.today)) .. "</p>"
        .. parts_html(reading, env) .. '<ul class="fh-read__list" role="list">' .. table.concat(rows) .. "</ul>" .. (#left > 0 and '<h3 class="fh-section__sub">Left out</h3><ul class="fh-read__list" role="list">' .. table.concat(left) .. "</ul>" or "")
        .. '<div class="fh-actions fh-read__end">' .. (things > 0 and U.link(FH.shopping.PATH, "Back to Shopping", "fh-btn fh-btn--main") .. another_html(env) or another_html(env, "fh-btn fh-btn--main")) .. U.link(HOME, "Back to Today", "fh-btn") .. U.action(done == 1 and "Undo it" or "Undo all " .. done, { op = "read_undo", id = reading.id }) .. "</div>"
        .. more_html(reading, env)
        .. '<p class="fh-muted fh-read-small">Undo opens it again as it was, with what you have changed.</p>')
end

local function discarded_html(reading, env)
    return wrap(reading, env, "This one is discarded", '<p class="fh-muted fh-read__sub">' .. esc(label_of(reading)) .. ", read " .. esc(on_day(reading.made_on, env.today)) .. ". Nothing of it was saved.</p>"
        .. '<div class="fh-actions">' .. U.action("Bring it back", { op = "read_reopen", id = reading.id }) .. another_html(env) .. U.link(HOME, "Back to Today", "fh-btn") .. "</div>")
end

local function gone_html(env)
    return back_html() .. '<section class="fh-read" id="read" aria-labelledby="read-title"><h2 class="fh-read__title" id="read-title" tabindex="-1">This reading is no longer kept</h2>'
        .. '<p class="fh-muted fh-read__sub">What was read is kept for a week, for the one who had it read. What was saved from it is in the hub.</p><div class="fh-actions">' .. another_html(env) .. U.link(HOME, "Back to Today", "fh-btn") .. "</div></section>"
end

function R.page_body(env)
    local id = U.first_value(env.query.id)
    if id == nil or id == "" then return start_html(env) end
    local reading = N.get(env, id)
    if not env.can_write or not reading or reading.kind ~= "letter" then return gone_html(env) end
    env.reads = true
    if reading.state == "saved" then return saved_html(reading, env) end
    if reading.state == "discarded" then return discarded_html(reading, env) end
    return open_html(reading, env)
end

-- ---------------------------------------------------------------------------
-- Put away, and brought back
-- ---------------------------------------------------------------------------

local function own(env, id)
    return N.get(env, id) or A.fail("This reading is no longer kept.")
end

A.op("read_discard", function(args, env)
    local reading = own(env, args.id)
    if reading.state == "saved" then A.fail("This one is saved already. Undo that first.") end
    reading.state = "discarded"
    N.save(env, reading)
    -- (`fresh` was uploaded for a save that never got through.)
    return { message = "Discarded: " .. label_of(reading) .. ".", drop = N.left_behind(env, reading, args.fresh), undo = { op = "read_reopen", id = reading.id } }
end)

A.op("read_reopen", function(args, env)
    local reading = own(env, args.id)
    if reading.state == "saved" then A.fail("This one is saved already.") end
    reading.state = "open"
    N.save(env, reading)
    return { message = label_of(reading) .. " is there again.", url = N.PAGE .. reading.id, url_text = "Check it" }
end)

-- ---------------------------------------------------------------------------
-- How it looks: on this page alone, since no other has any of it
-- ---------------------------------------------------------------------------

R.PAGE_CSS = [[
.fh-read-back{margin:0}.fh-read-back a{display:inline-flex;align-items:center;min-height:2.75rem;padding-right:1rem}
.fh-read__title{font-size:1.25rem;font-weight:700;margin:0;scroll-margin-top:7rem}.fh-read [tabindex="-1"]:focus{outline:2px solid transparent}.fh-hub .fh-read [tabindex="-1"]:focus-visible{outline:2px solid var(--fh-link);outline-offset:2px}
.fh-read__sub{margin:.15rem 0 .75rem}.fh-read-small{font-size:.8125rem;margin:.25rem 0 .6rem}
.fh-read__cols{display:grid;grid-template-columns:minmax(0,1fr);gap:.75rem}.fh-read__main{min-width:0}
.fh-read__files{display:flex;gap:.5rem;overflow-x:auto;padding:.15rem}
.fh-read-file{margin:0;flex:0 0 8.5rem;min-width:0;font-size:.8125rem}.fh-read-file:only-child{flex:1 1 100%}
.fh-read-file__open{display:block;width:100%;border:1px solid var(--fh-line);border-radius:.375rem;padding:0;background:var(--fh-soft);cursor:pointer;overflow:hidden;min-height:2.75rem;color:var(--fh-link);font:inherit;box-sizing:border-box}
.fh-read-file__open[hidden]{display:none}a.fh-read-file__open{display:flex;align-items:center;gap:.35rem;padding:.25rem .6rem;overflow-wrap:anywhere}
.fh-read-file img{display:block;width:100%;height:9rem;object-fit:cover;object-position:top}.fh-read__cols>.fh-read__files img{height:6.5rem}
.fh-read-file figcaption{color:var(--fh-muted);padding:.25rem 0 0;overflow-wrap:anywhere;display:flex;flex-wrap:wrap;gap:.25rem .5rem;align-items:center}.fh-read-file--pdf:has(a) figcaption{display:none}
.fh-hub .fh-read .fh-file .fh-btn{min-height:2.75rem;padding-inline:.75rem;font-size:.875rem;font-weight:400}.fh-read [data-read-missing][hidden]{display:none}
.fh-hub .fh-read-pick .fh-btn{flex:1;min-height:4rem;font-size:1.125rem;border:2px dashed var(--fh-link)}
#read-form{display:grid;gap:.6rem;margin:.75rem 0 0;max-width:40rem}#read-form p{margin:0}#read-form .fh-actions{margin:0}
.fh-read__list{list-style:none;margin:0;padding:0}
.fh-hub .fh-read-entry{background:var(--fh-surface);border:1px solid var(--fh-line);border-left:4px solid #7c3aed;border-radius:0 .5rem .5rem 0;padding:.25rem .75rem .25rem .6rem;margin:0 0 .75rem}
.fh-hub .fh-read-entry--off{background:var(--fh-soft)}.fh-read-entry--off .fh-read-title,.fh-read-entry--off .fh-read-facts{color:var(--fh-muted)}
.fh-read-entry form{margin:0}.fh-read-entry__head{display:grid;grid-template-columns:auto minmax(0,1fr) auto;gap:0 .35rem;align-items:center}
.fh-read-tick{display:inline-flex;align-items:center;justify-content:center;width:2.75rem;height:2.75rem;margin-left:-.6rem;cursor:pointer}.fh-read-tick input{width:1.5rem;height:1.5rem;margin:0;border-color:#57534e;cursor:pointer}span.fh-read-tick{color:var(--fh-muted);cursor:default}
.fh-read-tick--asks{color:var(--fh-warn-ink);font-weight:700;font-size:1.25rem}
.fh-read-entry__top{display:flex;flex-wrap:wrap;align-items:center;gap:.1rem .6rem;font-size:.875rem}.fh-read-kind{font-weight:600;font-size:.875rem;color:var(--fh-muted)}.fh-read-entry__top .fh-ai__says{margin-left:auto}
.fh-read-entry__body{grid-column:1/-1;min-width:0}.fh-read-title{font-size:1.0625rem;font-weight:700;margin:0;overflow-wrap:anywhere}
.fh-hub .fh-read-entry__body>p,.fh-read-line{margin:.2rem 0 0;overflow-wrap:anywhere}.fh-read-details{white-space:pre-line}
.fh-read-quote{margin:.35rem 0 0;padding:0;border:0;font-style:italic;color:var(--fh-muted);font-size:.9375rem;overflow-wrap:anywhere}
.fh-read-dl{display:grid;grid-template-columns:minmax(0,1fr);gap:.15rem;margin:.25rem 0 0}.fh-read-dl div{display:grid;grid-template-columns:minmax(6rem,9rem) minmax(0,1fr);gap:.5rem;align-items:baseline}.fh-read-dl dt{color:var(--fh-muted);font-size:.875rem;line-height:1.5}.fh-read-dl dd{margin:0;overflow-wrap:anywhere}
.fh-hub .fh-read-note{border-left:4px solid var(--fh-plans);background:var(--fh-warn-bg);color:var(--fh-warn-ink);padding:.4rem .6rem;margin:.5rem 0 0;font-size:.9375rem;overflow-wrap:anywhere}.fh-hub .fh-read-note p{margin:0}.fh-hub .fh-read-note .fh-actions{margin:.4rem 0 .1rem}
.fh-hub .fh-read-note--asks{border:2px solid var(--fh-plans);border-left-width:6px}.fh-hub .fh-read-note--calm{border:0;background:none;color:var(--fh-muted);padding:0;font-size:.875rem}
#read-top>.fh-read-note,#read-top>.fh-notice{margin:0 0 .75rem}
.fh-read-asks{display:inline-block;margin-right:.25rem}
.fh-read-note .fh-btn[aria-pressed=true],.fh-read-also .fh-btn[aria-pressed=true]{background:var(--fh-info-bg);color:var(--fh-info-ink);border-color:var(--fh-info-ink);font-weight:700}.fh-read-note .fh-btn[aria-pressed=true]::before,.fh-read-also .fh-btn[aria-pressed=true]::before{content:"\2713";content:"\2713" / "";margin-right:.35rem}
.fh-hub .fh-read-now{margin:.35rem 0 0;font-size:.875rem}.fh-hub .fh-read-had{display:flex;flex-wrap:wrap;gap:.25rem .5rem;align-items:center;margin:.25rem 0 0;font-size:.875rem}
.fh-hub .fh-read-whose{margin:.5rem 0 .25rem}
.fh-read-thumb{grid-column:3;grid-row:1;width:2.75rem;height:2.75rem;padding:0;border:1px solid var(--fh-line);border-radius:.25rem;overflow:hidden;background:var(--fh-soft);cursor:pointer}.fh-read-thumb img{display:block;width:100%;height:100%;object-fit:cover;object-position:top}.fh-read-thumb~.fh-read-thumb{grid-column:3;grid-row:auto}
.fh-read-entry__open{display:grid;gap:.6rem;margin:.6rem 0 .25rem}
.fh-hub .fh-read-change>summary{color:var(--fh-link);justify-content:flex-start;width:fit-content;padding-right:1rem}
.fh-read-fields{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:.75rem .6rem;padding:.6rem 0}.fh-read-wide{grid-column:1/-1}.fh-read-fields .fh-kinds{margin:0}.fh-read-fields .fh-field{min-width:0}
.fh-read-label{display:block;font-size:.8125rem;color:var(--fh-muted);margin:0 0 .15rem}.fh-read-days{display:grid;grid-template-columns:repeat(auto-fill,minmax(9rem,1fr));gap:.4rem}
.fh-hub .fh-read-wrong{margin:.25rem 0 0;color:var(--fh-bad-ink);font-size:.875rem}.fh-read-wrong[hidden]{display:none}.fh-hub .fh-input[aria-invalid=true]{border:2px solid #b91c1c}.fh-link#read-memory{padding-left:0}
.fh-read-keep{margin:0 0 .75rem}.fh-read-keep label{display:block;font-size:.875rem;margin:0 0 .15rem}.fh-read-keep .fh-input{max-width:26rem}
.fh-read-bar{position:sticky;bottom:0;z-index:5;background:var(--fh-surface);border-top:1px solid var(--fh-line);margin:0 -.75rem;padding:.5rem .75rem max(.5rem,env(safe-area-inset-bottom))}
.fh-hub .fh-read-bar p{margin:0 0 .35rem;font-size:.9375rem}.fh-read-bar .fh-actions{margin:0;flex-wrap:nowrap}.fh-hub .fh-read-bar .fh-btn{overflow-wrap:normal}.fh-hub .fh-read-bar .fh-btn--main{flex:1 1 auto;max-width:26rem;min-height:3rem;font-size:1rem}
.fh-read-lost{color:var(--fh-warn-ink)}.fh-read-lost[hidden]{display:none}
.fh-read__main :is(input,select,textarea,button,summary),.fh-read__main .fh-read-note{scroll-margin-top:4rem}
html:has(.fh-read-bar){scroll-padding-bottom:8rem}
.fh-read__after{padding:.25rem 0 0}.fh-read-tell textarea{display:block}.fh-hub .fh-read-tell>summary{font-size:1rem;color:var(--fh-link)}.fh-read-tell form{padding:0 0 .75rem;max-width:40rem}.fh-read-tell label{display:block;font-size:.875rem}
.fh-read-done,.fh-read-left{border-top:1px solid var(--fh-line);padding:.5rem 0}.fh-read-done{display:grid;grid-template-columns:1.75rem minmax(0,1fr)}.fh-read-done__tick{color:var(--fh-ok-ink);font-weight:700}.fh-read-left__row{display:flex;gap:.75rem;align-items:center;justify-content:space-between}.fh-hub .fh-read-left form{margin:0}.fh-hub .fh-read-left__row .fh-btn{flex:none}
.fh-hub .fh-read-done a{display:inline-flex;align-items:center;min-height:2rem}.fh-read__end{padding:.5rem 0}
.fh-read-large{border:0;padding:0;margin:0;width:100vw;height:100dvh;max-width:none;max-height:none;background:#1c1917;color:#fff}.fh-read-large::backdrop{background:#1c1917}
.fh-read-large[open]{display:grid;grid-template-rows:auto minmax(0,1fr)}.fh-read-large__bar{display:flex;gap:.5rem;align-items:center;justify-content:space-between;padding:.5rem}.fh-read-large__bar p{margin:0;overflow-wrap:anywhere}.fh-read-large__in{overflow:auto;touch-action:pan-x pan-y pinch-zoom}.fh-read-large img{display:block;max-width:100%;max-height:100%;margin:auto}.fh-read-large .fh-read-large__near img{max-width:none;max-height:none;width:250%}
@media (max-width:22rem){.fh-read-fields{grid-template-columns:minmax(0,1fr)}}
@media (min-width:64rem){.fh-read__cols:has(.fh-read-file){grid-template-columns:minmax(0,5fr) minmax(0,6fr);gap:1.5rem;align-items:start}
.fh-read__files{position:sticky;top:2.75rem;display:block;max-height:calc(100vh - 3.25rem);overflow:auto}.fh-read-file{margin:0 0 .75rem}.fh-read__cols>.fh-read__files img{height:auto;object-fit:contain}}
@media (forced-colors:active){.fh-read-note .fh-btn[aria-pressed=true]{outline:2px solid CanvasText}}
]]

-- ---------------------------------------------------------------------------
-- Register
-- ---------------------------------------------------------------------------

function R.register_pages()
    mah.page("read", function(ctx)
        return U.page(ctx, { key = "read", before = function() return "<style>" .. R.PAGE_CSS .. "</style>" end, body = R.page_body })
    end, {
        title = "Read with AI", description = "What stands on a letter, a card or a receipt, to be checked and saved.",
        menu = false, parent = "index", hide_sidebar = true,
    })
    if mah.agent and mah.action then
        local types = {}
        for _, kind in ipairs({ "image", "pdf", "text" }) do for _, one in ipairs(READABLE[kind]) do types[#types + 1] = one end end
        mah.action({ id = "read", label = "Read into the Family hub with AI", entity = "resource", agent = "read", filters = { content_types = types } })
    end
end
