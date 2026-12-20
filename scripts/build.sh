#!/bin/sh
# Concatenate src/*.lua, in file-name order, into the committed plugin.lua.
#
# Lua in the mahresources plugin sandbox has no require, load or dofile, so the
# plugin ships as one file. Git install needs the built file in the repository,
# which is why plugin.lua is committed and why CI runs this script with --check.
#
#   scripts/build.sh           rewrite plugin.lua
#   scripts/build.sh --check   exit 1 when plugin.lua is not what a build gives
set -eu

LC_ALL=C
export LC_ALL

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

mode=build
case "${1:-}" in
  "") ;;
  --check) mode=check ;;
  *)
    echo "usage: scripts/build.sh [--check]" >&2
    exit 2
    ;;
esac

tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT

{
  echo "-- GENERATED FILE: do not edit. Edit src/*.lua and run scripts/build.sh."
  echo "-- Family Hub, a mahresources plugin. AGPL-3.0-or-later, see LICENSE."
  for f in src/*.lua; do
    echo
    echo "-- ===== $f ====="
    # Each file is its own block, so its top-level locals never collide with a
    # sibling's and never add up against the VM's 200-locals-per-function cap.
    echo "do"
    cat "$f"
    echo "end"
  done
} > "$tmp"

if [ "$mode" = check ]; then
  if cmp -s "$tmp" plugin.lua; then
    echo "plugin.lua is up to date"
    exit 0
  fi
  echo "plugin.lua is stale: run scripts/build.sh and commit the result" >&2
  exit 1
fi

cp "$tmp" plugin.lua
echo "wrote plugin.lua from $(ls src/*.lua | wc -l | tr -d ' ') files"
