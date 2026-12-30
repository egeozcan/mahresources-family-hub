-- FH.capture, what is written to people and not to the hub: the greeting and the sign-off of a
-- pasted message, what is to be brought along, and the one appointment in a friendly sentence.
-- Pure, like the rest of FH.capture.

local C, R = FH.capture, FH.when
local trim = FH.util.trim

-- "Dear parents,", "Hi all!", "Liebe Eltern,", "Good morning": the words a message begins with, and
-- whom it speaks to where no comma says how long that is.
local HELLO = { "^hi", "^hello", "^hallo", "^hey", "^dear", "^liebe[rs]?", "^good%s+morning", "^good%s+afternoon", "^good%s+evening", "^guten%s+tag", "^guten%s+morgen", "^guten%s+abend", "^sehr%s+geehrter?", "^moin" }
local EVERYBODY = {}
for word in ("all everyone everybody zusammen folks parents there team together guys both ihr eltern families"):gmatch("%a+") do EVERYBODY[word] = true end

-- "Kind regards", "Thanks", "Viele Grüße", "LG": how it ends. Whole words, as they stand alone in
-- their line or before a name.
local BYE = {}
for _, words in ipairs({ "kind regards", "best regards", "warm regards", "regards", "best wishes", "many thanks", "thanks", "thanks a lot", "thank you", "thank you very much", "thanks in advance", "cheers", "yours sincerely",
    "sincerely", "yours", "love", "lots of love", "all the best", "best", "see you there", "see you soon", "see you", "have a nice day", "have a good week", "viele grüße", "viele gruesse", "viele grüsse", "liebe grüße", "liebe grüsse", "liebe gruesse",
    "herzliche grüße", "herzliche grüsse", "beste grüße", "beste grüsse", "schöne grüße", "mit freundlichen grüßen", "mit freundlichen grüssen", "freundliche grüße", "vielen dank", "danke", "lieben dank", "lg", "vg", "mfg", "bis bald", "tschüss" }) do BYE[words] = true end

-- Where the greeting of `text` ends, or nil.
local function after_hello(text)
    local lower = text:lower()
    for _, words in ipairs(HELLO) do
        local _, stop = lower:find(words)
        if stop and not lower:find("^[%a\128-\255]", stop + 1) then
            -- Up to five words and then a comma: "Dear Mr and Mrs Example,"
            local _, comma = lower:find("^[%a\128-\255%s'&%.]-[,!]+%s*", stop + 1)
            local said = comma and lower:sub(stop + 1, comma) or ""
            if comma and select(2, said:gsub("%S+", "")) <= 6 and not said:find("%.%s+%a+%s+%a+%s") then return comma + 1 end
            local word, last = lower:match("^%s+(%a+)()", stop + 1)
            if word and EVERYBODY[word] then return last end
            if lower:find("^%s*$", stop + 1) then return #text + 1 end
        end
    end
    return nil
end

-- A line of nothing but a greeting: "Dear parents," and "Hello Lena" too.
function C.is_hello(line)
    local stop = after_hello(line)
    if stop then return trim(line:sub(stop)) == "" end
    local lower = trim(line:lower():gsub("[%p%s]+$", ""))
    for _, words in ipairs(HELLO) do
        if lower:find(words .. "%s+[%a\128-\255]+$") or lower:find(words .. "%s+[%a\128-\255]+%.?%s+[%a\128-\255]+$") and not words:find("^%^h") then return true end
    end
    return false
end

local function plain(text) return trim(text:lower():gsub("[%p%s]+$", ""):gsub("^[%p%s]+", "")) end

-- Whether a line begins with a greeting, whatever follows it.
function C.greets(line) return after_hello(line) ~= nil end

function C.without_hello(line) return trim((line:sub(after_hello(line) or 1))) end

-- A line of nothing but a sign-off, "Kind regards," or "Thanks, Mrs Brandt": true, and whether the
-- name is in it.
function C.is_bye(line)
    if BYE[plain(line)] or plain(line):find("^x+$") then return true, false end
    -- "LG Anna"
    local short, whose = line:match("^(%a+)%s+(%u.*)$")
    if short and (" lg vg mfg thanks danke cheers love "):find(" " .. short:lower() .. " ", 1, true) and C.is_name(whose) and not whose:find("%s") then return true, true end
    local front, name = line:match("^([^,!%.]+)[,!%.]+%s*(.+)$")
    return front ~= nil and BYE[plain(front)] == true and C.is_name(name), true
end

-- What may stand below it: "Mrs Brandt", "Anna and Tom", "Klasse 2b". Nothing with a day.
function C.is_name(line)
    local words = 0
    for word in line:gmatch("%S+") do
        words = words + 1
        if words > 5 or not (word:find("^%u") or word:find("^[\195]") or word == "and" or word == "und" or word == "&" or word:find("^%d%a$") or word == "from" or word == "x") then return false end
    end
    local w = R.words_of(line)
    for i = 1, #w do if R.date_at(w, i, "2026-01-01") then return false end end
    return words > 0
end

-- "Please bring:", "What to bring", "Bitte mitbringen: Hausschuhe": the heading and what is behind it
-- on the same line, or nil. Without a colon it has to stand in a letter, since "bring the car to the
-- garage" is a job, and "you need milk" something to buy.
local BRING = { "^please%s+bring", "^please%s+also%s+bring", "^please%s+pack", "^kindly%s+bring", "^pls%s+bring", "^what%s+to%s+bring", "^bitte%s+mitbringen", "^bitte%s+mitgeben", "^mitbringen", "^mitzubringen" }
local BRING_LIST = { "^to%s+bring%s*:", "^bring%s*:", "^bring%s+along%s*:", "^pack%s*:", "^things%s+to%s+bring%s*:", "^they%s+need%s*:", "^you%s+need%s*:", "^you%s+will%s+need%s*:", "^the%s+children%s+need%s*:", "^children%s+need%s*:", "^your%s+child%s+needs%s*:" }
function C.to_bring(line, letter)
    local lower, stop = line:lower(), nil
    for _, words in ipairs(BRING) do
        local _, last = lower:find(words)
        if last and not lower:find("^[%a\128-\255]", last + 1) and (letter or lower:find("^[^:]*:", last + 1)) then stop = stop or last end
    end
    for _, words in ipairs(BRING_LIST) do
        local _, last = lower:find(words)
        stop = stop or last
    end
    if not stop then return nil end
    local rest = trim((line:sub(stop + 1):gsub("^[^:]*:%s*$", ""):gsub("^[%s:%-]+", "")))
    -- "Please bring the form back by Friday" has a day of its own.
    local w = R.words_of(rest)
    for i = 1, #w do if R.date_at(w, i, "2026-01-01") then return nil end end
    return trim((line:sub(1, stop):gsub(":%s*$", ""))) .. ":", (rest:gsub("(%a%a)%.$", "%1"))
end

-- What there is to bring, out of the description of an entry: { heading, thing, ... } like `read.bring`, or nil. The things
-- stand behind the heading, or below it with a sign in front or a few words each, up to the next empty line. A second
-- letter may have added a list of its own (op entry_add).
function C.bring_in(text)
    local out, into, signs, n = {}, false, false, 0
    local function add(thing)
        if not FH.util.contains(out, thing) then out[#out + 1] = thing end
    end
    -- (The host's Lua fails when this stands inside of the `for`.)
    local all = tostring(text or ""):gsub("\r\n?", "\n") .. "\n"
    for line in all:gmatch("([^\n]*)\n") do
        line = trim(line)
        local bare = line:gsub("^[%-%*]%s+", ""):gsub("^\226\128\162%s*", "")
        local head, rest = C.to_bring(bare, true)
        local sign = bare ~= line
        if head then
            into, signs, n = rest == "", false, 0
            if #out == 0 then out[1] = head end
            if rest ~= "" then add(rest) end
        elseif line == "" then
            if n > 0 then into = false end
        elseif into and not sign and (signs or #line >= 40 or C.says_when(line)) then into = false
        elseif into then
            signs, n = signs or sign, n + 1
            add(bare)
        end
    end
    return #out > 1 and out or nil
end

-- "... is on Friday" says no more than "... on Friday".
local IS_ON = { "%s+is%s+on%s+()", "%s+will%s+be%s+on%s+()", "%s+takes%s+place%s+on%s+()", "%s+will%s+take%s+place%s+on%s+()", "%s+is%s+taking%s+place%s+on%s+()" }
-- "..., please rsvp by 3 Jan!"
local PLEASE = { "[,%.;!]%s+please%s+()", "[,%.;!]%s+pls%s+()", "[,%.;!]%s+bitte%s+()", "[,%.;!]%s+kindly%s+()", "[,%.;!]%s+()rsvp%s" }
local WITH_THEM = { bring = true, pack = true, wear = true }

local function has_day(text, today)
    local w = R.words_of(text)
    for i = 1, #w do if R.date_at(w, i, today) then return true end end
    return false
end

-- "On 14 January the first grade visits the fire station. Please give them a packed lunch. Return the slip by 8
-- January.": the first sentence is what it is called, and the one with a day of its own what is to do. nil for less.
local function by_sentence(line, today)
    local all, from = {}, 1
    for at, stop in line:gmatch("%a%a()[%.!]+%s+()%u") do
        all[#all + 1] = line:sub(from, at - 1)
        from = stop
    end
    all[#all + 1] = line:sub(from)
    if #all < 2 or #line < 90 or not has_day(all[1], today) or select(2, all[1]:gsub("%S+", "")) < 5 then return nil end
    local out = { line = all[1] }
    for i = 2, #all do
        local bare = trim((all[i]:gsub("^[pP]lease%s+", ""):gsub("[%s!%.]+$", "")))
        local w = R.words_of(bare)
        if w[2] and WITH_THEM[w[1].key] and not has_day(bare, today) then
            out.bring = out.bring or (w[1].key == "wear" and "wear " or "") .. bare:gsub("^%a+%s+", "")
        elseif not out.job and w[2] and has_day(bare, today) and (C.starts_job(w) or w[1].key == "return" or w[1].key == "rsvp" or w[1].key == "hand") then
            out.job = bare
        end
    end
    return out
end

-- What a message in one line says: { line, note, job, bring, location }, the line to read in its
-- place, the whole message for the description, what is asked for besides, what to bring and where
-- it is. nil when it is an ordinary line.
function C.message(text, people, today)
    text = trim((tostring(text or ""):gsub("%s+", " ")))
    local rest, stop, out = text, after_hello(text), {}
    -- "Hi Jonas, can you fetch Theo" and "hi jonas can you" are for him.
    local who, asks = text:match("^[hH][%a]+%s+(%a+)[,%s]%s*(%a.*)$")
    local p = who and text:lower():find("^h[iae][yl]*o?%s") and C.mentioned(who, people)
    if p and (asks:lower():find("^can%s+y?o?u%s") or asks:lower():find("^could%s+y?o?u%s") or asks:lower():find("^will%s+y?o?u%s")) then return { line = who .. " " .. asks } end
    if stop and trim(text:sub(stop)) ~= "" then
        rest = trim(text:sub(stop):gsub("^[%s,!]+", ""))
    elseif p then
        rest = asks
    end
    -- "..., thanks Anna", "... Kind regards, Mrs Brandt"
    for at, tail in rest:gmatch("()[,!%.]+%s+()") do
        if at > 3 and C.is_bye(rest:sub(tail)) then
            rest = rest:sub(1, at - 1)
            break
        end
    end
    local greeted, line = rest ~= text, rest
    local parts = by_sentence(rest, today)
    if parts then line, out.job, out.bring = parts.line, parts.job, parts.bring end
    for _, words in ipairs(parts and {} or PLEASE) do
        local from, _, to = line:lower():find(words)
        local job = from and from > 3 and not out.job and not out.bring and trim((line:sub(to):gsub("[%s!%.]+$", ""))) or ""
        local w = R.words_of(job)
        local dated = false
        for i = 1, #w do dated = dated or R.date_at(w, i, today) ~= nil end
        if w[2] and WITH_THEM[w[1].key] and not dated then
            out.bring, line = job:gsub("^%a+%s+", ""), trim(line:sub(1, from - 1))
            if w[1].key == "wear" then out.bring = "wear " .. out.bring end
        elseif w[1] and (C.starts_job(w) or w[1].key == "rsvp" or w[1].key == "let" or w[1].key == "return") then
            out.job, line = job, trim(line:sub(1, from - 1))
        end
    end
    for _, words in ipairs(IS_ON) do
        local from, _, to = line:lower():find(words)
        if from and from > 3 and R.date_at(R.words_of(line:sub(to)), 1, today) then
            line = line:sub(1, from - 1) .. " on " .. line:sub(to)
            break
        end
    end
    if line ~= rest or greeted then
        -- The place stands behind the day: "on Sat 9 Jan 2-5pm at Jump House".
        local head, place = line:match("^(.+)%s+at%s+([^,%.!;%d]+)[%.!]*$")
        if not head then head, place = line:match("^(.+)%s+in%s+(the%s+[^,%.!;%d]+)[%.!]*$") end
        local w, dated = R.words_of(head or ""), false
        for i = 2, #w do dated = dated or R.date_at(w, i, today) ~= nil end
        if dated and select(2, place:gsub("%S+", "")) < 6 and not C.mentioned(place, people) then line, out.location = head, trim(place) end
        line = line:gsub("^[tT]he%s+", ""):gsub("^[oO]ur%s+", "")
    end
    if line == text then return nil end
    out.line = line
    if select(2, text:gsub("%S+", "")) > 8 then out.note = text end
    return out
end
