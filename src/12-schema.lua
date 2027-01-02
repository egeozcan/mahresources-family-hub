-- MetaSchema and SectionConfig generation from carrier specs.
--
-- Properties are written in field order (the meta form renders them in the order
-- they appear in the JSON text), through the order-preserving encoder in
-- FH.json. Date fields are plain {"type":"string","format":"date"} so the form
-- stores YYYY-MM-DD; enums are labeled (`oneOf` of const and title) so the
-- detail view shows pills; money is a non-negative number.
--
-- Both also say how the host's own create and edit form is laid out: `x-form` in the
-- schema folds, pairs and hides the meta fields, `readOnly` shows what the hub writes as
-- text, `x-editor` names a control of src/32-editors.lua, and `form` in the section
-- config names, folds and leaves out the form's own fields. A host that does not know
-- one of them leaves it out and shows the field as it always did.

local J = FH.json

local function enum_one_of(options)
    local list = {}
    for _, o in ipairs(options) do
        local item = J.object()
        J.set(item, "const", o.value)
        J.set(item, "title", o.label)
        J.set(item, "x-color", o.color)
        list[#list + 1] = item
    end
    return J.array(list)
end

local property

-- What the hub writes stands together at the end of the form.
local HUB_GROUP = { "hub", "Filled in by the hub" }

-- How one top-level field stands in the form, or nil.
local function form_bits(f)
    local bits = J.object()
    J.set(bits, "group", f.by_hub and HUB_GROUP[1] or f.form_group)
    J.set(bits, "width", f.half and "half" or nil)
    J.set(bits, "hidden", f.internal)
    return #bits.keys > 0 and bits or nil
end

local function properties_of(fields)
    local props = J.object()
    for _, f in ipairs(fields) do J.set(props, f.key, property(f)) end
    return props
end

-- The JSON Schema node for one field spec, as an ordered object.
function property(f)
    local node = J.object()
    local t = f.type
    if t == "string" then
        J.set(node, "type", "string")
    elseif t == "date" then
        J.set(node, "type", "string")
        J.set(node, "format", "date")
    elseif t == "uri" then
        J.set(node, "type", "string")
        J.set(node, "format", "uri")
    elseif t == "email" then
        J.set(node, "type", "string")
        J.set(node, "format", "email")
    elseif t == "boolean" then
        J.set(node, "type", "boolean")
    elseif t == "number" then
        J.set(node, "type", "number")
    elseif t == "integer" then
        J.set(node, "type", "integer")
    elseif t == "enum" then
        J.set(node, "type", "string")
    elseif t == "array_enum" then
        J.set(node, "type", "array")
    elseif t == "object" then
        J.set(node, "type", "object")
    elseif t == "array_object" then
        J.set(node, "type", "array")
    else
        error("unknown field type " .. tostring(t) .. " for " .. tostring(f.key))
    end

    J.set(node, "title", f.label)
    J.set(node, "description", f.description)
    J.set(node, "minimum", f.min)
    J.set(node, "maximum", f.max)
    J.set(node, "maxLength", f.max_length)
    J.set(node, "readOnly", f.by_hub)
    J.set(node, "x-editor", f.editor and "plugin:" .. FH.NAME .. ":" .. f.editor or nil)
    J.set(node, "x-form", form_bits(f))

    if t == "enum" then
        J.set(node, "oneOf", enum_one_of(f.options))
    elseif t == "array_enum" then
        J.set(node, "uniqueItems", true)
        local items = J.object()
        J.set(items, "type", "string")
        J.set(items, "oneOf", enum_one_of(f.options))
        J.set(node, "items", items)
    elseif t == "object" then
        J.set(node, "properties", properties_of(f.fields))
    elseif t == "array_object" then
        local items = J.object()
        J.set(items, "type", "object")
        J.set(items, "properties", properties_of(f.fields))
        J.set(node, "items", items)
    end
    return node
end

-- The carrier's MetaSchema as JSON text.
function FH.schema.build(spec)
    local groups, by_hub = {}, false
    local function group(one)
        local node = J.object()
        J.set(node, "key", one[1])
        J.set(node, "title", one[2])
        groups[#groups + 1] = node
    end
    for _, one in ipairs(spec.form.groups or {}) do group(one) end
    for _, f in ipairs(spec.fields) do by_hub = by_hub or f.by_hub end
    if by_hub then group(HUB_GROUP) end
    local form = J.object()
    if #groups > 0 then J.set(form, "groups", J.array(groups)) end
    -- What no field names stays, and is folded away.
    J.set(form, "extra", "more")

    local root = J.object()
    J.set(root, "type", "object")
    J.set(root, "x-form", form)
    J.set(root, "properties", properties_of(spec.fields))
    return J.encode(root)
end

-- How the form's own fields stand: what matters is called what it means here, and the rest is under
-- "More fields". Where something is filled in, the host shows it there even when it is "off".
local function form_config(spec)
    local form, more, off = spec.form, { state = "more" }, { state = "off" }
    local fields = {
        owner = { label = form.owner, state = form.owner_state },
        groups = form.others and { label = form.others } or more,
        tags = more, category = more,
    }
    if spec.kind == "group" then
        fields.url = off
    elseif spec.kind == "note" then
        if not form.dates then fields.startDate, fields.endDate = off, off end
    else
        fields.notes, fields.series = more, more
    end
    return { title = "Details", fields = fields }
end

-- The carrier's SectionConfig as JSON text.
function FH.schema.section_config(spec)
    local config = FH.util.copy(spec.section_config or {})
    config.form = form_config(spec)
    return J.encode(config)
end
