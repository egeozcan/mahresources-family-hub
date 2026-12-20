-- MetaSchema and SectionConfig generation from carrier specs.
--
-- Properties are written in field order (the meta form renders them in the order
-- they appear in the JSON text), through the order-preserving encoder in
-- FH.json. Date fields are plain {"type":"string","format":"date"} so the form
-- stores YYYY-MM-DD; enums are labeled (`oneOf` of const and title) so the
-- detail view shows pills; money is a non-negative number.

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
    local root = J.object()
    J.set(root, "type", "object")
    J.set(root, "properties", properties_of(spec.fields))
    return J.encode(root)
end

-- The carrier's SectionConfig as JSON text, or "" when it has none.
function FH.schema.section_config(spec)
    if spec.section_config == nil then return "" end
    return J.encode(spec.section_config)
end
