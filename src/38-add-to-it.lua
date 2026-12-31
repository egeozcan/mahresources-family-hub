-- FH.actions, what a letter says about an entry that is there already: "please also bring swimming things" stands under
-- its description, and its empty time, end and place are filled. What has something else in it is changed by the op `move`.
--
--   op entry_add { carrier, id, only, date, time, time_to, ends_on, location, with, text, bring, and the photos of a line }
--                                               `only`: the round of what repeats that it is about; `bring` as in `read.bring`
--   FH.actions.this_time(args, details, env)    the op `move` for one time (`only`), whose copy has `details` as well:
--                                               { place, said, text }, a sentence behind "Only this time …" and what stands below

local A, D, U = FH.actions, FH.dates, FH.ui

A.DETAILS_MAX = 4000
local function lines_arg(v)
    if v ~= nil and type(v) ~= "string" then A.fail("That text could not be read.") end
    local text = FH.util.trim((tostring(v or ""):gsub("\r\n?", "\n")))
    if FH.util.ulen(text) > A.DETAILS_MAX then A.fail("That is too long. Use at most " .. A.DETAILS_MAX .. " characters.") end
    return text
end

-- What of the details is not in the description yet, as `text` and the list of what to bring.
local function news(args, there)
    local text, bring = lines_arg(args.text), {}
    if text == "" or there:find(text, 1, true) then text = nil end
    for i, one in ipairs(type(args.bring) == "table" and args.bring or {}) do
        one = A.text(one)
        if i == 1 or one ~= "" and not there:find(one, 1, true) then bring[#bring + 1] = one end
    end
    return text, #bring > 1 and bring or nil
end

-- Whether `iso` is the last round of a to-do: it is the entry itself, and no other comes after it.
local function last_round(row, iso)
    return D.parse(row.meta.due) and row.meta.due:sub(1, 10) == iso and D.next_round(FH.rules.todo_series(row.meta), row.meta.repeats, D.add(iso, 1), row.meta.skips, row.meta.repeats_until) == nil
end

-- Writes `text` under the description of an entry and returns the undo.
local function put_under(kind, row, text)
    local was = type(row.description) == "string" and row.description or ""
    local now = (was ~= "" and was .. "\n\n" or "") .. text
    A.write(kind, row, { description = now })
    row.description = now
    return { op = "restore", kind = kind, id = row.id, description = was, description_now = now }
end

function A.this_time(args, details, env)
    local kind = args.rule == "event_date" and "group" or "note"
    local row = A.entry(kind, args.id, kind == "group" and "event" or "todo", env.tax)
    local text = FH.util.trim((details.said or "") .. "\n\n" .. (details.text or ""))
    if kind == "note" and last_round(row, A.need_date(args.only)) and text ~= "" then
        local undo = put_under(kind, row, text)
        local fine, out = pcall(A.OPS.move, args, env)
        if fine then
            out.undo = A.undo_with(undo, out.undo.op == "undo_all" and out.undo.ops or { out.undo })
            return out
        end
        if type(out) ~= "table" or not tostring(out.user):find("^Nothing to change yet") then error(out, 0) end
        return { message = "Added to “" .. A.brief(row.name) .. "”.", undo = undo, url = FH.core.entity_url(kind, U.int(row.id)) }
    end
    env.details = details
    local fine, out = pcall(A.OPS.move, args, env)
    env.details = nil
    if not fine then error(out, 0) end
    return out
end

-- What is empty in an entry and said now: { changes, said }. A field that has something in it stays.
local function fills(carrier, meta, args)
    local changes, said = {}, {}
    local function fill(field, v)
        if v == nil or v == "" or (meta[field] or "") ~= "" then return false end
        changes[field] = v
        return true
    end
    if carrier == "trip" then
        local from, to = A.date(args.date), A.date(args.ends_on)
        if fill("starts_on", from) then said[1] = "from " .. D.short(from) end
        from = changes.starts_on or meta.starts_on
        if to and (not D.parse(from) or to >= from) and fill("ends_on", to) then said[#said + 1] = "until " .. D.short(to) end
        local place, with = A.text(args.location), A.text(args.with)
        if fill("destination", place) then said[#said + 1] = place end
        if fill("with", with) then said[#said + 1] = "with " .. with end
        return changes, said
    end
    local time, till = A.clock(args.time), A.clock(args.time_to)
    if carrier == "todo" and fill("due", A.date(args.date)) then said[1] = D.short(changes.due) end
    if (carrier == "event" or changes.due or D.parse(meta.due)) and fill("time", time) then said[#said + 1] = time end
    if carrier ~= "event" then return changes, said end
    -- The end belongs to the time that was said with it.
    local from = changes.time or meta.time
    if from and (time == nil or time == from) and fill("time_to", till) then said[#said + 1] = FH.hub.until_text(from, till) end
    local last, place = A.date(args.ends_on), A.text(args.location)
    if last and D.parse(meta.date) and last > meta.date and not FH.rules.event_repeats(meta) and fill("ends_on", last) then said[#said + 1] = "until " .. D.short(last) end
    if fill("location", place) then said[#said + 1] = place end
    return changes, said
end

A.op("entry_add", function(args, env)
    local carrier = args.carrier
    if carrier ~= "event" and carrier ~= "todo" and carrier ~= "trip" then A.fail("Nothing can be added to that here.") end
    local kind = A.stored_as(carrier)
    local row = A.entry(kind, args.id, carrier, env.tax)
    local there = type(row.description) == "string" and row.description or ""
    local text, bring = news(args, there)
    local changes, said = fills(carrier, row.meta, args)
    local more = A.in_full({ note = text, bring = bring })
    if bring then said[#said + 1] = "what to bring" end
    if text then said[#said + 1] = "the details" end
    local round = A.date(args.only)
    if round and (carrier == "todo" and ((row.meta.repeats or "") == "" or last_round(row, round)) or carrier == "event" and not FH.rules.event_repeats(row.meta) or carrier == "trip") then round = nil end
    local photos, nothing = FH.memories.photo_count(args) > 0, "“" .. A.brief(row.name) .. "” has all of that already."
    if #said == 0 and not photos then return { message = nothing } end
    local id, out = row.id
    if round then
        -- What is said of one time is not true of the others.
        out = A.this_time({ op = "move", rule = kind == "group" and "event_date" or "todo_due", id = row.id, only = round, span = "once", time = changes.time, time_to = changes.time_to },
            { place = changes.location, text = more }, env)
        id = out.undo.ops[1].id
    else
        local undo = next(changes) and A.set_meta(kind, row, changes) or nil
        local under = more and put_under(kind, row, more) or nil
        out = { undo = undo and under and A.one_undo(undo, under) or undo or under }
        -- What was changed for one time takes place there as well, where it has no place of its own.
        local along = {}
        local first, freq = row.meta.date, carrier == "event" and changes.location and FH.rules.event_repeats(row.meta)
        for _, one in ipairs(freq and A.stand_ins_of_part({ carrier = "event", field = "date" }, kind, row, { repeats = freq, date = first, meta = row.meta }, env) or {}) do
            -- (Those of an earlier part of the series name this one as theirs.)
            if (one.meta.location or "") == "" and (not row.meta.series or tostring(one.meta.round or one.meta.date) >= tostring(first)) then along[#along + 1] = A.set_meta(kind, one, { location = changes.location }) end
        end
        if #along > 0 then out.undo = A.undo_with(out.undo, along, true) end
    end
    local kept = photos and FH.memories.keep_beside(env, args, carrier, id, round ~= nil) or nil
    if kept and kept.undo then
        said[#said + 1] = kept.said
        if round then out.undo.ops[1] = kept.undo else out.undo = out.undo and { op = "undo_all", ops = { kept.undo, out.undo } } or kept.undo end
    end
    return {
        message = #said == 0 and nothing .. (kept and kept.after or "") or "Added to “" .. A.brief(row.name) .. "”" .. (round and ", only on " .. D.short(round, env.today) or "") .. ": " .. table.concat(said, ", ") .. "." .. (kept and kept.after or ""),
        undo = out.undo, offer = out.offer, drop = kept and kept.drop or nil, url = FH.core.entity_url(kind, U.int(id)),
    }
end)
