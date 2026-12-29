#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./scripts/env.sh
moon fmt --check
moon check --target native --deny-warn
moon test --target native
moon build --target native --release
python3 tests/cli.py "$bin"
./turnprobe check --json examples/reconciled.jsonl | python3 -c 'import json,sys; assert json.load(sys.stdin)["clean"]'
(cd examples && ../turnprobe check reconciled.jsonl)
./scripts/demo.sh
