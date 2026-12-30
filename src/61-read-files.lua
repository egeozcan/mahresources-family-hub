-- Which entry each file of a reading is kept with: the one rule for the check page, which draws it, and for Save.
--
--   FH.read.files_to(reading, view)   { { n, kind, name, resource, to, paper, choices = { numbers of entries } }, ... }
--   FH.read.filed(reading, env)       the files that are a paper in the library already: { [number] = { name, carrier, row, by } }
--   FH.read.paper_of(id, env)         the same of one file of the library, nil when it is none
--
-- `view` is what FH.read.view answers. `to` is the number of the entry, nil for a file that is not kept. With `paper` the
-- file is that entry, a receipt or a passport, and there is nothing to choose. What she chose is kept in side.answers as
-- "keep:<number of the file>", the number of an entry or "none"; an answer whose entry is not ticked any more counts as none.

local R = FH.read
local contains = FH.util.contains

local WRITES = { new = true, add = true, change = true, move = true, series = true, ends = true, fill = true }

-- Without a word from the AI, an entry stands on all of them.
local function stands_on(v, n) return not (v.files and v.files[1]) or contains(v.files, n) end
R.stands_on = stands_on

-- A receipt or a passport is the file itself: what is filed on the same photo once more would be written over it.
local PAPERS = { "receipt", "id_document", "medical_record", "manual", "contract_document" }
function R.paper_of(id, env)
    local fine, row = pcall(FH.actions.entry, "resource", id, nil, env.tax)
    for _, carrier in ipairs(fine and PAPERS or {}) do
        if FH.actions.is_a(row, carrier, env.tax) then
            -- (One that has its category and nothing else is waiting to be read. A paper of a contract is that one's.)
            local said = false
            if carrier == "contract_document" then said = row.ownerId and pcall(FH.actions.entry, "group", row.ownerId, "contract", env.tax) or false
            else
                for _, f in ipairs(FH.carrier[carrier].fields) do said = said or tostring((row.meta or {})[f.key] or "") ~= "" end
                said = said or row.name ~= ((mah.db.get_resource(row.id) or {}).original_filename or row.name)
            end
            return said and { name = row.name, carrier = carrier, row = row } or nil
        end
    end
    return nil
end

function R.filed(reading, env)
    local out, kept = {}, FH.read.saving.kept_before(reading, env)
    for n, file in ipairs(reading.files or {}) do
        local id = file.resource or kept[n] and kept[n].id
        out[n] = id and R.paper_of(id, env) or nil
        if out[n] then out[n].by = kept[n] and kept[n].by or nil end
    end
    return out
end

function R.files_to(reading, view)
    local out, answers, filed = {}, (reading.side or {}).answers or {}, view.filed or {}
    for n, file in ipairs(reading.files or {}) do
        -- (A text that came as a file has nothing on it that the entry does not say.)
        if file.kind ~= "text" then
            local one, first = { n = n, kind = file.kind, name = file.name, resource = file.resource, choices = {} }, nil
            for _, e in ipairs(view.entries) do
                local v = e.entry
                if e.ticked and WRITES[e.does.what] and v.kind ~= "shopping" then
                    if R.PAPERS[v.kind] then
                        -- (A contract can do without its paper, and a receipt cannot.)
                        local free = not filed[n] or filed[n].by == v.n or e.does.over ~= nil
                        if free and stands_on(v, n) and (not one.paper or one.contract and v.kind ~= "contract") then
                            one.paper, one.to, one.contract = true, v.n, v.kind == "contract" or nil
                        end
                    else
                        one.choices[#one.choices + 1] = v.n
                        -- The pictures of a person are the album's: a card is kept with one only when she says so.
                        if not first and stands_on(v, n) and not (v.kind == "contact" and v.save_as == "person") then first = v.n end
                    end
                end
            end
            if one.paper then one.choices = {} else
                local said = answers["keep:" .. n]
                one.to = first
                if said == "none" then one.to = nil elseif contains(one.choices, tonumber(said)) then one.to = tonumber(said) end
            end
            out[#out + 1] = one
        end
    end
    return out
end
