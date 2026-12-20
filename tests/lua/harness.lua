-- Minimal assertion helpers shared by the plain-Lua tests. Run from the repo
-- root: `lua tests/lua/<name>_test.lua`.
local H = { passed = 0, failed = 0 }

local function show(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end

function H.eq(got, want, name)
  if got == want then
    H.passed = H.passed + 1
  else
    H.failed = H.failed + 1
    io.stderr:write(string.format("FAIL %s\n  got:  %s\n  want: %s\n", name, show(got), show(want)))
  end
end

function H.truthy(v, name)
  H.eq(not not v, true, name)
end

function H.falsy(v, name)
  H.eq(not not v, false, name)
end

-- Loads the built plugin.lua into the current global environment with a stub
-- `mah` that fails loudly when top-level code touches it: top-level code must be
-- pure, because the host runs plugin.lua at discovery and again at load.
function H.load_plugin(path)
  rawset(_G, "mah", setmetatable({}, {
    __index = function(_, k)
      error("top-level code touched mah." .. tostring(k), 2)
    end,
  }))
  local chunk, err = loadfile(path or "plugin.lua")
  if not chunk then error(err) end
  chunk()
end

function H.finish()
  io.write(string.format("%d passed, %d failed\n", H.passed, H.failed))
  if H.failed > 0 then os.exit(1) end
end

return H
