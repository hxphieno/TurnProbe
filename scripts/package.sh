#!/bin/sh
# Offline only. Refuse to ship untracked material or stale contents.
set -eu
cd "$(dirname "$0")/.."
. ./scripts/env.sh
if [ ! -d .git ] && [ ! -f .git ]; then
  echo "Run package.sh in a Git checkout for manifest verification." >&2
  exit 2
fi
moon package --frozen --list
python3 -E tests/package.py
