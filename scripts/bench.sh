#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./scripts/env.sh
moon build --target native --release -j 1 -q >/dev/null
python3 -E tests/bench.py "$bin" "$@"
