-- What is no use any more a day after it was due: "pack the climbing bag every Tuesday" is let go when it was missed
-- (meta.let_go, FH.rules.as_of), and nobody has eleven days late on Today for a lesson that is long over.
local C = FH.capture

local THINGS = { bag = true, bags = true, kit = true, kits = true, lunchbox = true, lunchboxes = true, backpack = true, rucksack = true, satchel = true, snack = true, snacks = true }
local PACKS = { pack = true, bring = true, prepare = true, lay = true, packing = true }
local ALONE = { kit = true, lunchbox = true, lunchboxes = true, satchel = true }
function C.no_use_later(title)
    local packs, thing, first = false, false, nil
    for word in tostring(title):lower():gmatch("%a+") do
        packs, thing, first = packs or PACKS[word] or false, thing or THINGS[word] or false, first or word
        if ALONE[word] then return true end
    end
    return first == "pack" or packs and thing
end

local parse = C.parse
C.parse = function(text, opts)
    local read = parse(text, opts)
    if read and read.kind == "todo" and read.repeats and not FH.rules.EVERY_DAY[read.repeats] and C.no_use_later(read.title) then read.let_go = true end
    return read
end
