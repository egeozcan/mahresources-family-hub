-- FH.editors: the controls of the create and edit forms (mah.meta_editor).
--
-- A field gets one by naming it in the taxonomy (`editor`), which the schema passes on as "x-editor":
-- "plugin:family-hub:<type>". None has a `match`, so no other category ever gets one. What a field stores is what it
-- always stored: the rest of the hub, and the plain text field of a host without these, read the same values.
--
-- The host asks render() for the markup of each control and then runs its script. What only the server knows is written
-- here as data (today, the people); public/family-hub-editors.js builds the control from that and the value.

FH.editors = FH.editors or {}

local E = FH.editors
local J, esc = FH.json, FH.util.esc

-- At most so many names to tap; everybody else is suggested in the text field beside them.
E.NAMES = 12

-- The help of a field without the part that tells how to write its value by hand.
function E.hint(description)
    return type(description) == "string" and FH.util.trim((description:gsub("%s*%(Written [^%)]*%)%s*$", ""))) or ""
end

-- Which carrier the form is for, or nil.
function E.carrier_of(ctx, tax)
    local bucket = tax and tax[tostring(ctx.entity_type) .. "s"]
    for key, id in pairs(type(bucket) == "table" and bucket or {}) do
        if tonumber(id) == tonumber(ctx.category_id) then return key end
    end
end

-- The names for "With": those who live here to tap, and everybody to choose from while typing. Read as whoever is
-- signed in, so nobody is offered a name they may not see. One query.
function E.people(ctx)
    local tax = FH.core.taxonomy()
    local home, all = {}, {}
    for _, p in ipairs(tax and FH.ui.people(tax) or {}) do
        all[#all + 1] = p.short
        if p.home and #home < E.NAMES then home[#home + 1] = p.short end
    end
    if #home == 0 then for i = 1, math.min(#all, E.NAMES) do home[i] = all[i] end end
    return { of = E.carrier_of(ctx, tax), home = J.array(home), all = J.array(all), turns = FH.rules.TURNS, everybody = FH.rules.ALL_OF_US }
end

local function today() return { today = mah.util.today() } end

-- { type, label, description, what the script gets besides the value }
E.LIST = {
    { "day", "Day", "A date, with Today, Tomorrow, Saturday and In a week to tap.", today },
    { "clock", "Time of day", "A time as HH:MM, and a word when something ends on the next day." },
    { "people", "With whom", "The people at home to tap, all of us, taking turns, and anybody else as text.", E.people },
    { "days", "Several days", "Days to add and take out, stored as 2026-12-23, 2026-12-30.", today },
    { "weekdays", "Weekdays", "Seven weekdays to switch on and off." },
    { "stars", "Stars", "One to five stars, or none." },
    { "lines", "A list", "One thing on each line, stored with semicolons." },
}

function E.render(ctx, data)
    local hint = E.hint(type(ctx.schema) == "table" and ctx.schema.description)
    local id = tostring(ctx.editor_id or "fh-ed") .. "-hint"
    return '<div class="fh-ed"' .. (data and " data-fh='" .. esc(J.encode(data)) .. "'" or "") .. "></div>"
        .. (hint ~= "" and '<p class="fh-ed__hint" id="' .. esc(id) .. '">' .. esc(hint) .. "</p>" or "")
end

-- Called from init(). A host without mah.meta_editor shows its own fields.
function E.register()
    if not mah.meta_editor then return end
    for _, one in ipairs(E.LIST) do
        mah.meta_editor({
            type = one[1], label = one[2], description = one[3],
            -- The help stands below the control, and a value that a control cannot read stays in it as text, so the way
            -- back to the plain field is not needed.
            ui = { layout = "inline", hide_description = true, allow_raw_toggle = false },
            scripts = { "family-hub-editors.js" }, styles = { "family-hub-editors.css" },
            render = function(ctx)
                FH.begin()
                return E.render(ctx, one[4] and one[4](ctx))
            end,
        })
    end
end
