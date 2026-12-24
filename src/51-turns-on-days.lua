-- Taking turns with something that comes on several weekdays: "Lena and Theo take turns walking the dog every Monday and
-- Thursday". Each weekday is an entry of its own, and whoever had Thursday does not have the Monday after it. Two of them on
-- two days have a day each then, which is said; "a week each" gives both days of a week to one of them.

local A, C, D, H, K, U = FH.actions, FH.capture, FH.dates, FH.hub, FH.asks, { contains = FH.util.contains, trim = FH.util.trim, positive_int = FH.ui.positive_int }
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
    local all = { unpack(names) }
    table.sort(all)
    out.shares = todo and table.concat(all, ", ") or nil
    return out
end

local function short_day(n) return D.short(D.add("2024-01-07", (n or 0) % 7)):match("^%a+") end

-- Another weekday, or one less, of what goes in turns: they are dealt out again over all of its days, from the week
-- she looks at. Returns { [weekday] = { person_id, with }, said, shares, mine, others = { { row, iso }, ... } }, or nil.
local function dealt_again(rule, kind, args, env)
    if args.span == "all" or args.person_id ~= nil or args.with ~= nil or args.third ~= nil or args.takes ~= nil or args.repeats ~= nil and args.repeats ~= "weekly" or type(args.also) ~= "table" then return nil end
    local row, field, plus, less = A.entry(kind, args.id, rule.carrier, env.tax), rule.field, {}, {}
    local meta, chore = row.meta, kind == "note"
    local was, want = type(args.also_was) == "table" and args.also_was or {}, {}
    for _, day in ipairs(args.also) do
        want[tonumber(day) or 9] = true
        if not U.contains(was, tonumber(day)) then plus[#plus + 1] = short_day(tonumber(day)) end
    end
    for _, day in ipairs(was) do if not want[tonumber(day) or 9] then less[#less + 1] = short_day(tonumber(day)) end end
    if #plus + #less == 0 or meta.repeats ~= "weekly" or meta.turns_by or not D.parse(meta[field]) or not (in_turns(meta.with) or meta.shares) then return nil end
    local from = D.parse(args.only) and args.only or meta[field]:sub(1, 10)
    if D.parse(args.date) and args.date ~= from then return nil end
    -- Everything of it there is.
    local whose, group = FH.rules.whose(meta, row.ownerId, env.people), {}
    local found = mah.db.mrql_query(FH.rules.entity_clause(rule.carrier, env.tax) .. ' AND meta.repeats = "weekly" ORDER BY name ASC', { limit = 100, scope = "global" })
    for _, other in ipairs(found and found.items or {}) do
        local at = type(other.meta) == "table" and other.meta or {}
        if other.id ~= row.id and other.name == row.name and not at.round_of and at.status ~= "done" and D.parse(at[field]) and FH.rules.whose(at, other.ownerId, env.people) == whose then
            local begins = chore and FH.rules.todo_series(at) or at.date:sub(1, 10)
            local iso = D.next_round(begins, "weekly", from, at.skips, at.repeats_until)
            local day = D.weekday(begins)
            -- ("Also on Sundays" names only the new one.)
            if type(args.also_was) ~= "table" then want[day] = true end
            if iso and want[day] and not (at.repeats_until and iso >= D.add(from, 7)) then
                if group[day] then return nil end
                group[day] = { row = other, iso = iso }
            end
        end
    end
    want[D.weekday(from)], group[D.weekday(from)] = true, { row = row, iso = from }
    local days = {}
    for i = 0, 6 do if want[D.weekday(D.add(from, i))] then days[#days + 1] = D.add(from, i) end end
    -- Whoever has the one she looks at begins.
    local owner, with = row.ownerId, meta.with
    if not chore then with = select(2, FH.rules.goes_along(meta, from)) or with
    elseif in_turns(with) then
        owner, with = A.whose_round(row, from, env)
        if not in_turns(with) then return nil end
    else
        local first, names = H.person_in(env, owner), {}
        for name in meta.shares:gmatch("[^,]+") do if first and U.trim(name) ~= first.short then names[#names + 1] = U.trim(name) end end
        if #names == 0 then return nil end
        with = TURNS .. table.concat(names, ", ")
    end
    local turn = in_turns(with) and A.turn_days({ kind = rule.carrier, repeats = "weekly", with = with, person_id = owner }, days, env) or nil
    if not turn then return nil end
    local out = { said = turn.said, shares = turn.shares, others = {}, mine = turn[from], name = row.name, from = from }
    out.changed = (#plus > 0 and "every " .. FH.shopping.names(plus) .. " as well" or "") .. (#plus > 0 and #less > 0 and ", " or "") .. (#less > 0 and "no longer on " .. FH.shopping.names(less) or "") .. "."
    for _, iso in ipairs(days) do
        local day = D.weekday(iso)
        out[day] = turn[iso]
        if group[day] and group[day].row ~= row then out.others[#out.others + 1] = { row = group[day].row, iso = group[day].iso, deal = turn[iso] } end
    end
    return out
end

local function join(ops, undo) for _, op in ipairs(undo.op == "undo_all" and undo.ops or { undo }) do ops[#ops + 1] = op end end

-- Mira from now on, of what Jonas and Mira take turns with: she is in there already, so the turns are over. To keep them
-- and let her begin is offered.
local function only_one(rule, args, env)
    if rule.id ~= "todo_due" or args.span ~= "every" or args.with ~= nil or args.third ~= nil or not U.positive_int(args.person_id) or type(args.also) == "table" and #args.also > 0 then return nil end
    local row = A.entry("note", args.id, "todo", env.tax)
    if not in_turns(row.meta.with) or not D.parse(row.meta.due) then return nil end
    local on = D.parse(args.only) and args.only or row.meta.due:sub(1, 10)
    local holder, with = A.whose_round(row, on, env)
    local p, names = H.person_in(env, U.positive_int(args.person_id)), {}
    if not p or holder == p.id or not in_turns(with) then return nil end
    local first = H.person_in(env, holder)
    for name in with:sub(#TURNS + 1):gmatch("[^,]+") do names[#names + 1] = U.trim(name) end
    if not first or not U.contains(names, p.short) then return nil end
    while names[1] ~= p.short do table.insert(names, table.remove(names, 1)) end
    table.remove(names, 1)
    names[#names + 1] = first.short
    return p, { label = "Keep the turns, " .. p.short .. " first", op = { op = "move", rule = rule.id, id = args.id, only = on, first_on = on, span = "every", person_id = tostring(p.id), with = TURNS .. table.concat(names, ", ") } }, row, on
end

local move = A.OPS.move
A.OPS.move = function(args, env)
    local rule = FH.rules.get(args.rule)
    if not rule or rule.id ~= "todo_due" and rule.id ~= "event_date" then return move(args, env) end
    local p, keep, row, on = only_one(rule, args, env)
    if p then
        args.with = ""
        local out = move(args, env)
        if not out.offer then out.offer = keep end
        out.message = A.brief(row.name) .. ": only " .. p.short .. " from " .. D.short(on, env.today) .. " on, no more turns."
        return out
    end
    local kind = rule.id == "todo_due" and "note" or "group"
    local deal = dealt_again(rule, kind, args, env)
    if not deal then return move(args, env) end
    args.with, args.shares = deal.mine.with or "", deal.shares or ""
    if kind == "note" then args.person_id = tostring(deal.mine.person_id) end
    env.deal = deal
    local out = move(args, env)
    local ops = {}
    for _, one in ipairs(deal.others) do
        local fine, more = pcall(move, { op = "move", rule = rule.id, id = one.row.id, only = one.iso, span = "every", with = one.deal.with or "", shares = deal.shares or "", person_id = kind == "note" and tostring(one.deal.person_id) or nil }, env)
        if fine then join(ops, more.undo)
        elseif type(more) ~= "table" or not tostring(more.user):find("^Nothing to change yet") then error(more, 0) end
    end
    if #ops > 0 then
        join(ops, out.undo)
        out.undo = { op = "undo_all", ops = ops }
    end
    -- (Whoever has the others now is said in one line.)
    out.offer = nil
    for _, key in ipairs({ "time", "time_to", "name", "location", "repeats", "repeats_until", "term", "let_go" }) do if args[key] ~= nil then deal.more = true end end
    if deal.more then out.message = out.message:gsub("%s*$", "") .. " In turns: " .. deal.said .. "."
    else out.message = A.brief(deal.name) .. ": " .. deal.changed .. " In turns from " .. D.short(deal.from, env.today) .. " on: " .. deal.said .. "." end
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

FH.css.add([[
.fh-turns-end{margin:.75rem 0}
.fh-again-daily{margin-top:.5rem}
]])
