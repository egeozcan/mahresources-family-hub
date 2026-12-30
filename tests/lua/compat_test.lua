-- The plugin runs on gopher-lua (Lua 5.1 semantics) with base, table, string,
-- math and coroutine only. The tests run on a newer Lua, so this scan keeps the
-- source to the subset both accept: no goto, no integer division, no bitwise
-- operators, no attribs, and none of the libraries or functions the sandbox lacks.
local H = dofile("tests/lua/harness.lua")

local function read(path)
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  return text
end

-- The scan needs %f, which the host's own Lua does not have (scripts/host-lua).
if not pcall(string.find, "a b", "%f[%w]b") or ("a b"):find("%f[%w]b") ~= 3 then
  print("skipped: a scan of the source, not a run of it")
  return
end

-- Removes comments and string contents so the scan sees only code.
local function code_only(text)
  local out, i, n = {}, 1, #text
  while i <= n do
    local c = text:sub(i, i)
    local two = text:sub(i, i + 1)
    if two == "--" then
      local level = text:match("^%-%-%[(=*)%[", i)
      if level then
        local close = "]" .. level .. "]"
        local _, e = text:find(close, i, true)
        i = (e or n) + 1
      else
        local e = text:find("\n", i, true)
        i = e or n + 1
      end
    elseif c == "[" and text:match("^%[=*%[", i) then
      local level = text:match("^%[(=*)%[", i)
      local close = "]" .. level .. "]"
      local _, e = text:find(close, i, true)
      i = (e or n) + 1
      out[#out + 1] = '""'
    elseif c == '"' or c == "'" then
      local j = i + 1
      while j <= n do
        local d = text:sub(j, j)
        if d == "\\" then
          j = j + 2
        elseif d == c then
          break
        else
          j = j + 1
        end
      end
      i = j + 1
      out[#out + 1] = '""'
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  return table.concat(out)
end

local files = { "plugin.lua" }
local p = io.popen("ls src/*.lua")
for line in p:lines() do files[#files + 1] = line end
p:close()

local banned = {
  { "%f[%w_]goto%f[^%w_]", "goto" },
  { "//", "integer division" },
  { "<const>", "<const>" },
  { "<close>", "<close>" },
  { "%f[%w_]utf8%f[^%w_]", "utf8" },
  { "table%.unpack", "table.unpack (gopher-lua spells it unpack)" },
  { "table%.pack", "table.pack" },
  { "math%.type", "math.type" },
  { "math%.tointeger", "math.tointeger" },
  { "string%.pack", "string.pack" },
  { "bit32", "bit32" },
  { "%f[%w_]os%.", "os library" },
  { "%f[%w_]io%.", "io library" },
  { "%f[%w_]debug%.", "debug library" },
  { "%f[%w_]require%f[^%w_]", "require" },
  { "%f[%w_]loadstring%f[^%w_]", "loadstring" },
  { "%f[%w_]dofile%f[^%w_]", "dofile" },
  { "%f[%w_]loadfile%f[^%w_]", "loadfile" },
  { "%f[%w_]load%s*%(", "load" },
  { "%f[%w_]setfenv%f[^%w_]", "setfenv" },
  { "[^~=<>]~[^=]", "bitwise not" },
  { "%s&%s", "bitwise and" },
  { "<<", "shift" },
  { ">>", "shift" },
}

-- `x = f() and y` leaves the old value in the local `x` when f() gives nothing: in this VM such an
-- assignment has to end with `or nil` or `or false`. (`local x = ...` and `t.x = ...` are fine.)
local function keeps_old(line)
  local bare = line:gsub("%b{}", "T"):gsub("%b()", "()"):gsub("%f[%w]local%s+function", "")
  -- A field in a table over several lines, or the first line of a longer expression.
  local _, opened = bare:gsub("%(", "")
  local _, closed = bare:gsub("%)", "")
  if opened ~= closed or bare:find("[,}]%s*$") or bare:find("%s$") or bare:find("%sor$") or bare:find("%sand$") then return nil end
  bare = bare:gsub("^%s*", "then "):gsub("%s+else%s", " then "):gsub("%s+elseif%s", " end if "):gsub("%f[%w]do%s", "then ") .. " end"
  for name, value in bare:gmatch("then ([%a_][%w_]*) = ([^=].-)%s+end%f[%W]") do
    local last = value:match("^.*%sor%s+(.*)$") or value
    if last:find("%sand%s") and not last:find("[^=~<>]=[^=]") then return name end
  end
  return nil
end
H.eq(keeps_old('  if a then x = f(a) and "z" end'), "x", "the rule finds one")
H.eq(keeps_old('  x = f(a) and "z" or nil'), nil, "and not one with an end")
H.eq(keeps_old('  local x = f(a) and "z"'), nil, "nor a new local")

-- `a, b = b, a` leaves the old b in both: this VM sets the first local before it reads the next
-- value. The first target that a later value of the same assignment reads, or nil.
local function reads_new(line)
  -- The brackets of a table are left: a value in one reads the local as well.
  local bare = line:gsub("^%s*", "then "):gsub("%s+else%s", " then "):gsub("%s+elseif%s", " end if "):gsub("%f[%w]do%s", "then ") .. " end "
  for names, values in bare:gmatch("%f[%w]then ([%a_][%w_%.%[%]#+]*, [%w_%.%[%]#+, ]-) = ([^=].-)%s+end%f[^%w_]") do
    local list, depth, from = {}, 0, 1
    for i = 1, #values do
      local c = values:sub(i, i)
      if c:find("[%(%[{]") then depth = depth + 1 elseif c:find("[%)%]}]") then depth = depth - 1 end
      if c == "," and depth == 0 then
        list[#list + 1] = values:sub(from, i - 1)
        from = i + 1
      end
    end
    list[#list + 1] = values:sub(from)
    local n = 0
    for name in names:gmatch("[^,%s]+") do
      n = n + 1
      for k = n + 1, #list do
        -- Neither a field of that name nor a key in a table.
        local value = (" " .. list[k]):gsub("[%.:]%s*[%a_][%w_]*", "."):gsub("[%a_][%w_]* =", "")
        if name:find("^[%a_][%w_]*$") and value:find("%f[%w_]" .. name .. "%f[^%w_]") then return name end
      end
    end
  end
  return nil
end
H.eq(reads_new("  if x then a, b = b, a end"), "a", "the rule finds a swap")
H.eq(reads_new("  a, b = f(b, 1), a + 1"), "a", "and a value made of the old one")
H.eq(reads_new("  a, b = swap(a, b)"), nil, "but no single call")
H.eq(reads_new("  local a, b = b, a"), nil, "nor new locals")
H.eq(reads_new("  t.a, t.b = t.b, t.a"), nil, "nor fields")
H.eq(reads_new("  best, at = part, round"), nil, "nor other values")

-- `for line in (f(x) .. "\n"):gmatch(p) do` raises: the text has to be in a local first. (`(x .. "\n")` is fine.)
local function joins_a_call(line)
  return line:find("%f[%w]for [%w_, ]+ in %(.-[%w_]%b()%s*%.%..*%):gmatch%(") ~= nil
end
H.eq(joins_a_call('for a in (tostring(b):gsub("", "") .. ""):gmatch("") do'), true, "the rule finds one")
H.eq(joins_a_call('for a in (b .. ""):gmatch("") do'), false, "and no plain text")
H.eq(joins_a_call('for a in ((c and "" or b) .. ""):gmatch("") do'), false, "in brackets or not")

for _, path in ipairs(files) do
  local code = code_only(read(path))
  for _, rule in ipairs(banned) do
    local at = code:find(rule[1])
    H.eq(at, nil, path .. " must not use " .. rule[2])
  end
  -- `a, t.field = call(), b` with a local `b` leaves `a` nil in this VM.
  for line in code:gmatch("[^\n]+") do
    local second = line:match("^%s*[%a_][%w_]*, [%a_][%w_%.]*[%.%[][^=,]* = [%a_][%w_%.]*%b()%s*,%s*([%a_][%w_]*)%s*$")
    H.truthy(not second or second == "nil" or second == "true" or second == "false", path .. " assigns a call and a local at once: " .. line)
  end
  for line in code:gmatch("[^\n]+") do
    H.eq(keeps_old(line), nil, path .. " may keep an old value: " .. line)
    H.eq(joins_a_call(line), false, path .. " loops over a call and more: " .. line)
    H.eq(reads_new(line), nil, path .. " reads a local after setting it in one assignment (FH.util.swap): " .. line)
  end
  -- The VM allows 200 live locals. Each source file is its own do-block in
  -- plugin.lua, so only one file's are live at once: count the largest block.
  local top_locals, largest = 0, 0
  for line in code:gmatch("[^\n]+") do
    if line:match("^do%s*$") then top_locals = 0 end
    if line:match("^local ") then top_locals = top_locals + 1 end
    largest = math.max(largest, top_locals)
  end
  H.truthy(largest < 60, path .. " has few top-level locals (" .. largest .. ")")
end

-- Every source file is wrapped in a block in the built file.
local built = read("plugin.lua")
local _, blocks = built:gsub("\ndo\n", "\ndo\n")
H.eq(blocks, #files - 1, "each source file is its own block in plugin.lua")

-- The host's Lua passes no argument at all where a match finds nothing, and tonumber
-- then raises: tonumber((s:match(p))) passes nil.
do
  local f = assert(io.open("plugin.lua"))
  local source, line = f:read("*a"), 0
  f:close()
  local bad, frontier, heads = {}, {}, {}
  for text in source:gmatch("([^\n]*)\n") do
    line = line + 1
    if text:find("tonumber%([^%(][^%(]*:match%(") then bad[#bad + 1] = line end
    if text:find("for [%w_, ]+ in .-%)%.[%w_]+:g?match") then heads[#heads + 1] = line end
    if text:find("%f[", 1, true) then frontier[#frontier + 1] = line end
  end
  H.eq(table.concat(frontier, " "), "", "no %f in a pattern: the host's Lua does not know it and finds nothing")
  H.eq(table.concat(heads, " "), "", "no loop over f(x).y:gmatch(): the host's Lua raises there")
  H.eq(table.concat(bad, " "), "", "tonumber() never gets a bare match")
end

H.finish()
