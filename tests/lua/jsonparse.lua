-- A small strict JSON parser for the Lua tests. decode(text) returns the value
-- and, with track_order, a parallel list of each object's key order under the
-- hidden field __order, so a test can assert that a schema keeps its field order.
local M = {}

local function skip(s, i)
  return s:find("[^ \t\r\n]", i) or #s + 1
end

local parse_value
local TRACK = false

-- (Lua 5.1 and the host's engine have no utf8.char.)
local function utf8_char(n)
  if n < 0x80 then return string.char(n) end
  if n < 0x800 then return string.char(192 + math.floor(n / 64), 128 + n % 64) end
  return string.char(224 + math.floor(n / 4096), 128 + math.floor(n / 64) % 64, 128 + n % 64)
end

local function parse_string(s, i)
  local out = {}
  i = i + 1
  while true do
    local c = s:sub(i, i)
    if c == "" then error("unterminated string") end
    if c:byte() < 32 then error("a line end inside a string") end
    if c == '"' then return table.concat(out), i + 1 end
    if c == "\\" then
      local n = s:sub(i + 1, i + 1)
      local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
      if n == "u" then
        out[#out + 1] = utf8_char(tonumber(s:sub(i + 2, i + 5), 16))
        i = i + 6
      elseif map[n] then
        out[#out + 1] = map[n]
        i = i + 2
      else
        error("bad escape at " .. i)
      end
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
end

function parse_value(s, i)
  i = skip(s, i)
  local c = s:sub(i, i)
  if c == "{" then
    local obj = TRACK and { __order = {} } or {}
    i = skip(s, i + 1)
    if s:sub(i, i) == "}" then return obj, i + 1 end
    while true do
      i = skip(s, i)
      if s:sub(i, i) ~= '"' then error("expected key at " .. i) end
      local key
      key, i = parse_string(s, i)
      i = skip(s, i)
      if s:sub(i, i) ~= ":" then error("expected : at " .. i) end
      local value
      value, i = parse_value(s, i + 1)
      obj[key] = value
      if TRACK then obj.__order[#obj.__order + 1] = key end
      i = skip(s, i)
      local d = s:sub(i, i)
      if d == "}" then return obj, i + 1 end
      if d ~= "," then error("expected , or } at " .. i) end
      i = i + 1
    end
  elseif c == "[" then
    local arr = {}
    i = skip(s, i + 1)
    if s:sub(i, i) == "]" then return arr, i + 1 end
    while true do
      local value
      value, i = parse_value(s, i)
      arr[#arr + 1] = value
      i = skip(s, i)
      local d = s:sub(i, i)
      if d == "]" then return arr, i + 1 end
      if d ~= "," then error("expected , or ] at " .. i) end
      i = i + 1
    end
  elseif c == '"' then
    return parse_string(s, i)
  elseif s:sub(i, i + 3) == "true" then
    return true, i + 4
  elseif s:sub(i, i + 4) == "false" then
    return false, i + 5
  elseif s:sub(i, i + 3) == "null" then
    return nil, i + 4
  end
  local num = s:match("^-?%d+%.?%d*[eE]?[+-]?%d*", i)
  if not num or num == "" then error("unexpected character at " .. i) end
  return tonumber(num), i + #num
end

function M.decode(text, track_order)
  TRACK = track_order and true or false
  local value, i = parse_value(text, 1)
  i = skip(text, i)
  if i <= #text then error("trailing data at " .. i) end
  return value
end

return M
