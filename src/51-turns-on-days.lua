-- Taking turns with something that comes on several weekdays: "Lena and Theo take turns walking the dog every Monday and
-- Thursday". Each weekday is an entry of its own, and whoever had Thursday does not have the Monday after it. Two of them on
-- two days have a day each then, which is said; "a week each" gives both days of a week to one of them.

local A, C, D, H, K = FH.actions, FH.capture, FH.dates, FH.hub, FH.asks
local TURNS = FH.rules.TURNS

local function in_turns(with) return type(with) == "string" and with:sub(1, #TURNS) == TURNS end

-- `days` of a read line, the first of each weekday: { [iso] = { person_id, with }, said = "Thu Lena, Mon Theo", fixed },
-- or nil where nobody takes turns by the day.
function A.turn_days(read, days, env)
    if #days < 2 or read.repeats ~= "weekly" or read.week_each or not in_turns(read.with) then return nil end
    local todo, names, ids = read.kind == "todo", {}, {}
    if todo then
        local first = H.person_in(env, read.person_id)
        if not first then return nil end
        names[1], ids[1] = first.short, first.id
    end
    for name in read.with:sub(#TURNS + 1):gmatch("[^,]+") do
        name = FH.util.trim(name)
        names[#names + 1] = name
        local p = C.person_named(env.people, name:lower())
        ids[#names] = p and p.id or nil
        if todo and not p then return nil end
    end
    if #names < 2 then return nil end
    local sorted, out, said = { unpack(days) }, {}, {}
    table.sort(sorted)
    for i, iso in ipairs(sorted) do
        local order, at = {}, (i - 1) % #names
        repeat
            order[#order + 1] = at + 1
            at = (at + #sorted) % #names
        until at == (i - 1) % #names
        local others = {}
        for k, n in ipairs(order) do if k > 1 or not todo and #order > 1 then others[#others + 1] = names[n] end end
        local one = { person_id = todo and ids[order[1]] or read.person_id }
        if #order > 1 then one.with = TURNS .. table.concat(others, ", ") elseif not todo then one.with = names[order[1]] end
        out[iso], said[i], out.fixed = one, D.short(iso):match("^%a+") .. " " .. names[order[1]], #order == 1
    end
    -- Three of them on two days: whose the next one is belongs to it.
    for i = #sorted, #names - 1 do said[#said + 1] = D.short(sorted[i % #sorted + 1]):match("^%a+") .. " " .. names[i % #names + 1] end
    out.said = table.concat(said, ", ")
    return out
end

local preview = K.preview
function K.preview(read, args, env)
    local out = preview(read, args, env)
    if out or not read or read.op or not read.also or not read.date or read.kind ~= "todo" and read.kind ~= "event" then return out end
    local turn = A.turn_days(read, { read.date, unpack(read.also) }, env)
    if not turn then return out end
    return { text = turn.fixed and "So each has a day of their own." or "", choices = { { label = "A week each instead", op = { op = "capture", text = args.text .. ", a week each" }, clears = true } } }
end

-- "Mira and Jonas take Theo to judo in turns": both names are there, and so are the turns.
local parse = C.parse
C.parse = function(text, opts)
    local read = parse(text, opts)
    if type(text) ~= "string" or not read or read.kind ~= "event" and read.kind ~= "todo" or not read.repeats or not read.with or in_turns(read.with) or read.with == FH.rules.ALL_OF_US then return read end
    local low = " " .. text:lower():gsub("[,%.!]", " ") .. " "
    if not low:find("%sin%s+turns%s") and not low:find("%stak[ei]%a*%s+turns%s") then return read end
    if read.kind == "event" and read.with:find(",", 1, true) or read.kind == "todo" and read.person_id then read.with = TURNS .. read.with end
    return read
end
