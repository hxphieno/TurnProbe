#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./scripts/env.sh
moon fmt --check
moonfmt examples/consumer_test.mbt | cmp - examples/consumer_test.mbt
moon check --target native --deny-warn -j 1
moon info --frozen
moon test --target native -j 1
moon build --target native --release -j 1
python3 -E tests/cli.py "$bin"
python3 -E tests/state_oracle.py "$bin"
python3 -E tests/adversarial.py "$bin"
python3 -E tests/review.py "$bin"
python3 -E tests/codex_retry.py "$bin"
./turnprobe check --json examples/reconciled.jsonl | python3 -E -c 'import json,sys; assert json.load(sys.stdin)["clean"]'
(cd examples && ../turnprobe check reconciled.jsonl)
./scripts/demo.sh
