#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./scripts/env.sh
moon build --target native --release -q >/dev/null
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
