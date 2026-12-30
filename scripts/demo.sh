#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
case "$#:${1-}" in
  0:) ;;
  1:--sdk)
    if [ ! -d .git ] && [ ! -f .git ]; then
      echo "Use a Git checkout for the SDK archive check." >&2
      exit 2
    fi
    if [ ! -x .tools/moon/bin/moon ]; then
      ./scripts/bootstrap.sh
    fi ;;
  *) echo "Usage: ./scripts/demo.sh [--sdk]" >&2; exit 2 ;;
esac
. ./scripts/env.sh
moon build --target native --release -j 1 -q >/dev/null
example() {
  expected=$1
  shift
  printf '\n$ turnprobe %s\n' "$*"
  status=0
  "$bin" "$@" || status=$?
  if [ "$status" -ne "$expected" ]; then
    echo "Expected exit $expected, got $status" >&2
    exit 1
  fi
  echo "exit $status"
}
example 1 replay --session cart examples/disconnect.jsonl
example 1 replay --through 5 examples/reconciled.jsonl
example 0 replay examples/reconciled.jsonl
example 1 check examples/damaged.jsonl
example 1 replay --codex --session lab:2 examples/codex.jsonl
example 1 replay --codex examples/receipt-conflict.jsonl
example 0 review --session cart --at 5 examples/reconciled.jsonl
example 0 check examples/retry.jsonl
example 1 review --session cart --at 3 examples/retry.jsonl
example 0 replay --codex examples/codex-retry.jsonl
example 0 review --codex --session retry:1 --at 4 examples/codex-retry.jsonl
if [ "${1-}" = "--sdk" ]; then
  printf '\nChecking the offline source archive and MoonBit consumer...\n'
  report=$(mktemp "$TMPDIR/replay.XXXXXX")
  trap 'rm -f "$report"' EXIT
  ./turnprobe replay --json examples/reconciled.jsonl > "$report"
  cmp "$report" examples/reconciled.expected.json
  echo "Verified ./turnprobe replay against the expected JSON"
  ./scripts/package.sh
fi
