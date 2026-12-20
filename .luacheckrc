-- The plugin runs on gopher-lua (Lua 5.1 semantics) inside the mahresources
-- sandbox. `mah`, `plugin` and `init` are the host's globals; `FH` is this
-- plugin's one module table.
std = "lua51"
max_line_length = false
globals = { "plugin", "init", "FH" }
read_globals = { "mah" }

exclude_files = { "node_modules/**" }

files["tests/lua/**"] = {
  globals = { "mah", "plugin", "init", "FH" },
  read_globals = { "arg", "utf8" },
}
