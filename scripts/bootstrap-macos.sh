#!/bin/sh
# Only installs the verified toolchain under this checkout.
set -eu
cd "$(dirname "$0")/.."
if [ "$(uname -sm)" != "Darwin arm64" ]; then
  echo "This bootstrap is for Apple Silicon macOS. See README for other systems." >&2
  exit 2
fi
if [ -e .tools/moon ]; then
  echo ".tools/moon exists. Leaving it untouched." >&2
  exit 0
fi
mkdir -p .tools/tmp
version=1.0.0-rc3%2B59b6157b9
base=https://cli.moonbitlang.com
fetch() {
  if [ ! -f "$2" ]; then
    curl --fail --location --retry 2 --proto '=https' --output "$2.part" "$1"
    mv "$2.part" "$2"
  fi
  printf '%s  %s\n' "$3" "$2" | shasum -a 256 -c -
}
fetch "$base/binaries/$version/moonbit-darwin-aarch64.tar.gz" .tools/compiler.tar.gz a9cd546ac6b2580eb84a897d47e4796089521678b9ff52c2a1f753619238bcda
fetch "$base/cores/core-$version.tar.gz" .tools/core.tar.gz 29b5deb23d0deee17dfac59f71a68e74df41d5c6fc3a94a8029a50404c88c5e8
mkdir -p .tools/moon/lib
tar -xzf .tools/compiler.tar.gz -C .tools/moon
tar -xzf .tools/core.tar.gz -C .tools/moon/lib
chmod +x .tools/moon/bin/* .tools/moon/bin/internal/tcc
. ./scripts/env.sh
moon version --all
moon -C "$MOON_HOME/lib/core" bundle --warn-list -a --target native
