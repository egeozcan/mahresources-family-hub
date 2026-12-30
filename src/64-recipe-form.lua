-- What the form of a recipe has for reading one: from a link, which needs no AI, from a photo or a PDF, from a pasted
-- text and from its name alone. public/family-hub-read.js asks and fills in the form. What was read is a reading of
-- src/61-read-tasks.lua, and its id stands in the address as `read`; so its line, the marks and what else is on the page
-- are there again after a reload. The line is drawn here and hands the fields over as data (data-fh-reading): the
-- script sets values with it, and nothing that was read is ever markup.
--
--   FH.week.read_ways(env, o)   the buttons above a form: o = { id, link, note, parts }
--   FH.week.read_line(env)      the line in the form, about what was read
--   FH.week.read_seen(ways)     where the photos stand that are read, above the ingredients
--   FH.week.read_more(id, env)  what stands below the ingredients: a name alone, a text the hub cannot use
--   FH.week.read_next(env)      after the save, what else was on the page
--   FH.week.read_used(env, id)  for an op: the reading is saved with it. Returns the undo, or nil

local W, U, A = FH.week, FH.ui, FH.actions
local esc = FH.util.esc

W.NEXT_SHOWN = 4
W.LINE_READS = 90          -- bytes of the longest line that is still taken for an ingredient

local function data(name, value) return " " .. name .. '="' .. esc(FH.json.encode(value)) .. '"' end
local function button(label, more) return '<button type="button" class="fh-btn"' .. more .. ">" .. esc(label) .. "</button>" end
local function is_pdf(file) return tostring(file.contentType or ""):find("^application/pdf") ~= nil end

-- The reading the address names, when it is a recipe, or nil.
local function asked(env)
    if env.recipe_reading == nil then
        local id = env.can_write and env.query and U.first_value(env.query.read) or nil
        local reading = id and FH.readings.get(env, id) or nil
        env.recipe_reading = reading and reading.kind == "recipe" and reading.entries[1] and reading or false
    end
    return env.recipe_reading or nil
end

function W.read_ways(env, o)
    local can = FH.read.status()
    if not (can.link or can.available) then return "" end
    env.reads = true
    local id, ways, own, pdfs = o.id, {}, {}, 0
    -- A recipe that is only a photo, and there are some.
    for _, file in ipairs(o.note and can.images and FH.memories.held("note", o.note.id) or {}) do
        local pdf = is_pdf(file)
        if #own < 4 and (pdf and can.pdf or tostring(file.contentType):find("^image/")) then
            own[#own + 1], pdfs = file.id, pdfs + (pdf and 1 or 0)
        end
    end
    if #own > 0 then
        local from = pdfs == #own and "its PDF" or #own == 1 and "its photo" or "its photos"
        ways[1] = button("Read it from " .. from .. " with AI", data("data-fh-read", { resources = own }))
    end
    if can.link and o.note and (o.link or "") ~= "" then
        -- Asked for already, in the message that the recipe is saved.
        local now = env.query and U.first_value(env.query.from) == "link" and not asked(env)
        ways[#ways + 1] = button("Read it from its link", data("data-fh-read", { link = o.link }) .. (now and " data-fh-read-now" or ""))
    elseif can.link then
        ways[#ways + 1] = '<details class="fh-reveal fh-from__link" id="' .. id .. '-from-link"' .. ((o.link or "") ~= "" and " open" or "") .. '><summary class="fh-btn">From a link</summary>'
            .. '<form id="' .. id .. '-link-form" data-fh-read-link autocomplete="off" novalidate>'
            .. U.field(id .. "-from-address", "Address of the page", U.input(id .. "-from-address", "address", "text", o.link, 'inputmode="url" maxlength="2000" autocapitalize="off" spellcheck="false" placeholder="https://" enterkeyhint="go"'))
            .. '<button type="submit" class="fh-btn fh-btn--main">Read the page</button></form></details>'
    end
    if can.images and #own == 0 then
        ways[#ways + 1] = button(can.pdf and "From a photo or PDF, with AI" or "From a photo, with AI", ' data-fh-read-files id="' .. id .. '-from-files"')
            .. '<input type="file" hidden multiple tabindex="-1" aria-hidden="true" accept="image/*' .. (can.pdf and ",application/pdf" or "") .. '">'
    end
    -- The answer to a tap is said here, beside the buttons, and what can be done next stands under it.
    return '<div class="fh-from" data-fh-from="' .. (o.note and "recipe-" .. U.int(o.note.id) .. "-form" or "recipe-form") .. '">' .. (#ways > 0 and '<div class="fh-actions">' .. table.concat(ways) .. "</div>" or "")
        .. '<div class="fh-from__says"><p role="status"></p><div class="fh-actions" hidden></div></div></div>'
end

-- "your photo", "your 2 photos", "your PDF"
local function from_files(files)
    local pdfs, own = 0, false
    for _, file in ipairs(files) do
        if file.kind == "pdf" then pdfs = pdfs + 1 end
        own = own or file.resource ~= nil
    end
    local whose = own and "its " or "your "
    local what = pdfs == #files and "PDF" or pdfs == 0 and "photo" or "file"
    return whose .. (#files > 1 and #files .. " " .. what .. "s" or what)
end

-- The others on the page of which there is no recipe yet.
local function others(env, reading)
    local out, also = {}, reading.also or {}
    local known = #also > 0 and W.recipes_named(env.tax, also) or {}
    for _, name in ipairs(also) do if not known[name:lower()] and #out < W.NEXT_SHOWN then out[#out + 1] = name end end
    return out
end

function W.read_line(env)
    local reading = asked(env)
    if not reading or reading.state ~= "open" then return "" end
    env.reads = true
    local e, files = reading.entries[1], reading.files
    local fields = FH.readings.recipe_form(e)
    -- The form calls the main course a dinner.
    fields.meal, fields.course = fields.course == "main" and "dinner" or fields.course, nil
    for _, key in ipairs({ "servings", "prep_minutes", "cook_minutes" }) do fields[key] = fields[key] and U.int(fields[key]) or nil end
    local says
    if reading.suggested then says = "Suggested by an AI, not tried yet. Look it over, then save."
    elseif reading.from_page then says = "Filled in from the page. Look it over, then save."
    else says = "Read by AI from " .. (#files > 0 and from_files(files) or fields.link and "the page" or "the text you pasted") .. ". Compare the amounts, then save." end
    if not e.lines then says = says .. " There were no ingredients to be read." end
    if not fields.servings and not reading.suggested then says = says .. " It does not say for how many it is." end
    local texts = W.texts(e.title, e.lines, e.steps)
    local allergy = W.allergy_html(env, texts)
    local also = others(env, reading)
    local here = #files > 0 and not files[1].resource
    return '<div class="fh-notice fh-from__read' .. (reading.from_page and "" or " fh-ai") .. '" id="recipe-read" tabindex="-1" role="group" aria-label="What was read"' .. data("data-fh-reading", {
            id = reading.id, key = here and reading.key or nil, files = here and #files or nil, fields = fields,
            says = reading.suggested and "suggested by AI" or not reading.from_page and "read by AI" or nil, suggested = reading.suggested or nil,
        }) .. "><p>" .. esc(says) .. "</p>"
        .. (allergy ~= "" and "<p>" .. FH.util.trim(allergy) .. "</p>" or "") .. W.no_guarantee(env)
        .. (#also > 0 and "<p>Also on it: " .. esc(FH.shopping.names(also)) .. ". You can read " .. (#also == 1 and "that one" or "those") .. " once this one is saved.</p>" or "")
        .. '<div class="fh-actions" hidden><button type="button" class="fh-btn" data-fh-read-back></button></div>'
        .. '<input type="hidden" name="read" value="' .. esc(reading.id) .. '" data-fh-keep disabled></div>'
end

-- The photos that are read stand above the ingredients, large enough to compare the amounts. The script puts them there.
function W.read_seen(ways)
    return ways:find("data-fh-read-files", 1, true) and '<div class="fh-seen" data-fh-seen hidden></div>' or ""
end

function W.read_more(id, env, only_name)
    if not FH.read.status().available then return "" end
    env.reads = true
    return '<div class="fh-actions fh-from__more" data-fh-read-more hidden>'
        .. (only_name and '<button type="button" class="fh-btn" data-fh-read-name hidden>Suggest a recipe with AI</button>' or "")
        .. '<p class="fh-muted" id="' .. id .. '-read-text" hidden>This does not look like a list of ingredients.</p><button type="button" class="fh-btn" data-fh-read-text aria-describedby="' .. id .. '-read-text" hidden>Read it with AI</button></div>'
end

function W.read_next(env)
    local reading = asked(env)
    if not reading or reading.state ~= "saved" then return "" end
    local names, can, link, files = others(env, reading), FH.read.status(), reading.entries[1].website, reading.files
    if #names == 0 then return "" end
    local how = nil
    if reading.from_page then how = can.link and link and { link = link } or nil
    elseif #files > 0 and can.images then
        local ids = {}
        for _, file in ipairs(files) do ids[#ids + 1] = file.resource end
        how = #ids > 0 and { resources = ids } or reading.key and { key = reading.key } or nil
    elseif can.available and can.link and link then how = { link = link, ai = true } end
    local out = {}
    for i, name in ipairs(how and names or {}) do
        how.which = name
        out[i] = button("Read " .. name .. (reading.from_page and "" or " with AI"), data("data-fh-read", how))
    end
    if how then env.reads = true end
    -- Its answer goes into the form for a new one, which may be on another page.
    return '<div class="fh-notice" id="recipe-next" data-fh-from="recipe-form"><p>Also on it: ' .. esc(FH.shopping.names(names)) .. ".</p>"
        .. (how and '<div class="fh-actions">' .. table.concat(out) .. "</div>" or "")
        .. '<div class="fh-from__says"><p role="status"></p><div class="fh-actions" hidden></div></div></div>'
end

function W.read_used(env, id)
    local reading = type(id) == "string" and id ~= "" and FH.readings.get(env, id) or nil
    if not reading or reading.kind ~= "recipe" or reading.state ~= "open" then return nil end
    reading.state = "saved"
    FH.readings.save(env, reading)
    return { op = "recipe_unread", id = reading.id }
end

-- With the recipe gone again, what was read is there to be put right and saved once more.
A.op("recipe_unread", function(args, env)
    local reading = FH.readings.get(env, args.id)
    if reading and reading.kind == "recipe" and reading.state == "saved" then
        reading.state = "open"
        FH.readings.save(env, reading)
    end
    return { message = "Undone." }
end)

-- Whether the hub finds its way in what was pasted: a list, maybe with the steps below it under a heading. A page in one
-- piece, or a message that tells how it is made, would become ingredients that nobody can buy. Pure.
function W.paste_reads(typed)
    local rest, items = W.pasted(tostring(typed or "")), {}
    local all = rest .. "\n"
    for line in all:gmatch("(.-)\n") do
        for _, item in ipairs(W.typed_items(line)) do items[#items + 1] = item end
    end
    for _, item in ipairs(items) do
        -- "Fry the onions. Add the lentils."
        if #item > W.LINE_READS or item:find("%l%l[%.!]%s+%u") then return false end
        local _, words = item:gsub("%S+", "")
        if not item:find("^%d") and (words > 9 or words > 5 and item:find("[%.!]$")) then return false end
    end
    return #items > 0
end

-- The files that come with a recipe and are no pictures: a PDF stands on its page by its name. Returns the words for the
-- message and the undo, or nothing.
function W.keep_papers(env, args, id)
    local ids = A.resource_ids(args.file_ids)
    local undo = #ids > 0 and FH.memories.put_with(env, "recipe", id, ids, A.resource_ids(args.fresh_files)) or nil
    if not undo then return nil end
    return #undo.ids == 1 and "its PDF" or #undo.ids .. " files", undo
end

-- The undo of a recipe with those of its papers, which go first while it is still there, and of the reading it is from.
function W.undo_beside(undo, papers, reading)
    if not papers and not reading then return undo end
    local ops = {}
    ops[1] = papers
    for _, op in ipairs(undo.op == "undo_all" and undo.ops or { undo }) do ops[#ops + 1] = op end
    ops[#ops + 1] = reading
    return { op = "undo_all", ops = ops }
end

FH.css.add([[
.fh-hub .fh-from{margin:.5rem 0}.fh-from .fh-actions{align-items:flex-start;margin:0}.fh-hub #recipes .fh-from__link,.fh-from .fh-from__link{margin:0}.fh-from__link[open]{flex:1 0 100%}
.fh-from__says p{margin:0}.fh-from__says p:not(:empty){margin:.35rem 0}
.fh-ai .fh-ai__says{margin-left:.4rem}
.fh-from__read p{margin:0 0 .35rem}.fh-from__read .fh-pill{white-space:normal}.fh-from__read .fh-actions{margin:.35rem 0 .15rem}.fh-from__read:focus-visible{outline:2px solid var(--fh-link);outline-offset:2px}
.fh-seen{display:grid;gap:.5rem;margin:.5rem 0 .75rem}.fh-seen[hidden]{display:none}.fh-seen img{display:block;max-width:100%;max-height:70vh;border-radius:.375rem}
.fh-seen__paper{display:flex;align-items:center;gap:.5rem;min-height:2.75rem}.fh-seen__paper a{display:inline-flex;align-items:center;min-height:2.75rem;overflow-wrap:anywhere;min-width:0}.fh-hub .fh-seen__paper .fh-btn{flex:none;min-width:2.75rem;font-size:1.25rem}
.fh-from__more{align-items:center;margin:0 0 .6rem}.fh-reveal .fh-from__more p{margin:0;font-size:.875rem}.fh-from__more[hidden],.fh-from__more>[hidden]{display:none}
]])
