#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
. ./scripts/env.sh
moon build --target native --release -q >/dev/null
python3 -E tests/scale.py "$bin"
