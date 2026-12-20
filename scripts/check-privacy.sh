#!/bin/sh
# Fails when tracked files (or history) hold things that identify a real
# person or machine: non-example e-mail addresses, private IPs, tailnet or
# .local hostnames, and home-directory paths.
set -u
cd "$(dirname "$0")/.." || exit 2
fail=0
files=$(git ls-files | grep -v -e '^package-lock.json$' -e '^scripts/check-privacy.sh$')

check() {
  label=$1
  pattern=$2
  hits=$(printf '%s\n' "$files" | xargs grep -nIE "$pattern" 2>/dev/null | grep -v -e 'example\.org' -e '127\.0\.0\.1' -e '0\.0\.0\.0' || true)
  if [ -n "$hits" ]; then
    echo "privacy check failed: $label"
    printf '%s\n' "$hits"
    fail=1
  fi
}

# History: scan the content of every commit's diff (added and removed lines),
# not author metadata, so a value removed from the tree still fails.
history_check() {
  label=$1
  pattern=$2
  hits=$(git log -p --no-color --format= 2>/dev/null | grep -E '^[+-]' | grep -v -e '^+++' -e '^---' | grep -E "$pattern" | grep -v -e 'example\.org' -e '127\.0\.0\.1' -e '0\.0\.0\.0' | head -20 || true)
  if [ -n "$hits" ]; then
    echo "privacy check failed (history): $label"
    printf '%s\n' "$hits"
    fail=1
  fi
}

check 'e-mail address' '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
check 'IPv4 address' '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b'
check 'tailnet host' '\.ts\.net'
check '.local host' '[A-Za-z0-9-]+\.local\b'
check 'home path' '/(Users|home)/[A-Za-z0-9_.-]+/'

history_check 'e-mail address' '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
history_check 'IPv4 address' '\b([0-9]{1,3}\.){3}[0-9]{1,3}\b'
history_check 'tailnet host' '\.ts\.net'
history_check '.local host' '[A-Za-z0-9-]+\.local\b'
history_check 'home path' '/(Users|home)/[A-Za-z0-9_.-]+/'

exit $fail
