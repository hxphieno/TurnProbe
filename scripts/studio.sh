#!/bin/sh
# Build a self-contained local page. No server, credentials or npm dependencies.
set -eu
cd "$(dirname "$0")/.."
. ./scripts/env.sh
moon build --target js --release --deny-warn -j 1 studio
python3 -E scripts/studio.py
