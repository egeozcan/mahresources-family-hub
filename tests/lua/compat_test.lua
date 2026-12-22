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

for _, path in ipairs(files) do
  local code = code_only(read(path))
  for _, rule in ipairs(banned) do
    local at = code:find(rule[1])
    H.eq(at, nil, path .. " must not use " .. rule[2])
  end
  -- Top-level locals per source file stay well under the VM's 200 cap.
  local top_locals = 0
  for line in code:gmatch("[^\n]+") do
    if line:match("^local ") then top_locals = top_locals + 1 end
  end
  -- plugin.lua is the sum of the source files, but each file is its own do-block,
  -- so only the largest block is live at once; the whole file just stays under 200.
  local cap = path == "plugin.lua" and 190 or 60
  H.truthy(top_locals < cap, path .. " has few top-level locals (" .. top_locals .. ")")
end

-- Every source file is wrapped in a block in the built file.
local built = read("plugin.lua")
local _, blocks = built:gsub("\ndo\n", "\ndo\n")
H.eq(blocks, #files - 1, "each source file is its own block in plugin.lua")

H.finish()
