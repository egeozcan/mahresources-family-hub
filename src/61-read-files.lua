-- Which entry each file of a reading is kept with: the one rule for the check page, which draws it, and for Save.
--
--   FH.read.files_to(reading, view)   { { n, kind, name, resource, to, paper, choices = { numbers of entries } }, ... }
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

function R.files_to(reading, view)
    local out, answers = {}, (reading.side or {}).answers or {}
    for n, file in ipairs(reading.files or {}) do
        -- (A text that came as a file has nothing on it that the entry does not say.)
        if file.kind ~= "text" then
            local one, first = { n = n, kind = file.kind, name = file.name, resource = file.resource, choices = {} }, nil
            for _, e in ipairs(view.entries) do
                local v = e.entry
                if e.ticked and WRITES[e.does.what] and v.kind ~= "shopping" then
                    if R.PAPERS[v.kind] then
                        if not one.paper and stands_on(v, n) then one.paper, one.to = true, v.n end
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
