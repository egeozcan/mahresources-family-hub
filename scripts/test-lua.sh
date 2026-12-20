#!/bin/sh
# Runs the plain-Lua tests against the built plugin.lua. Needs `lua` (5.1 to 5.5).
# Run from anywhere; the tests expect the repo root as the working directory.
set -eu
cd "$(dirname "$0")/.."

lua_bin=${LUA:-lua}
status=0
for t in tests/lua/*_test.lua; do
  echo "== $t"
  "$lua_bin" "$t" || status=1
done
exit $status
