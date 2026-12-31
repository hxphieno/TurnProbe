#!/bin/sh
# Build a self-contained local page. No server, credentials or npm dependencies.
set -eu
cd "$(dirname "$0")/.."
. ./scripts/env.sh
# A fresh pinned install may only have the native core bundle.
if [ -x .tools/moon/bin/moon ] && [ ! -f .tools/moon/lib/core/_build/js/release/bundle/builtin/builtin.mi ]; then
  moon -C "$MOON_HOME/lib/core" bundle --warn-list -a --target js -j 1
fi
moon build --target js --release --deny-warn -j 1 studio
python3 -E scripts/studio.py
