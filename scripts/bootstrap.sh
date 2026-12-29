#!/bin/sh
# Fetch one pinned compiler and core without modifying the user's shell.
set -eu
cd "$(dirname "$0")/.."
case "$(uname -sm)" in
  'Darwin arm64')
    target=darwin-aarch64
    checksum=a9cd546ac6b2580eb84a897d47e4796089521678b9ff52c2a1f753619238bcda ;;
  'Linux x86_64')
    target=linux-x86_64
    checksum=578dae6dfa7abb5d2a3e7c5072457daeacfeb0ae025623a987a576d43cc10e74 ;;
  *)
    echo "No pinned archive for this platform. Supply a compatible MoonBit on PATH." >&2
    exit 2 ;;
esac
version=1.0.0-rc3%2B59b6157b9
base=https://cli.moonbitlang.com
mkdir -p .tools/tmp
fetch() {
  if [ ! -f "$2" ]; then
    curl --fail --location --retry 2 --proto '=https' --output "$2.part" "$1"
    mv "$2.part" "$2"
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    printf '%s  %s\n' "$3" "$2" | sha256sum -c -
  else
    printf '%s  %s\n' "$3" "$2" | shasum -a 256 -c -
  fi
}
if [ ! -e .tools/moon ]; then
  fetch "$base/binaries/$version/moonbit-$target.tar.gz" .tools/compiler.tar.gz "$checksum"
  fetch "$base/cores/core-$version.tar.gz" .tools/core.tar.gz 29b5deb23d0deee17dfac59f71a68e74df41d5c6fc3a94a8029a50404c88c5e8
  staging=$(mktemp -d "$PWD/.tools/unpack.XXXXXX")
  mkdir -p "$staging/lib"
  tar -xzf .tools/compiler.tar.gz -C "$staging"
  tar -xzf .tools/core.tar.gz -C "$staging/lib"
  chmod +x "$staging"/bin/*
  if [ -f "$staging/bin/internal/tcc" ]; then chmod +x "$staging/bin/internal/tcc"; fi
  mv "$staging" .tools/moon
fi
if [ ! -x .tools/moon/bin/moon ] || [ ! -f .tools/moon/lib/core/moon.mod ]; then
  echo "Incomplete .tools/moon. Preserve it and retry in a clean checkout." >&2
  exit 2
fi
. ./scripts/env.sh
moon version --all
if ! moon version --all | grep -F 'moonc v1.0.0-rc3+59b6157b9' >/dev/null; then
  echo "Existing local compiler differs from the pin. Use a fresh checkout." >&2
  exit 2
fi
moon -C "$MOON_HOME/lib/core" bundle --warn-list -a --target native -j 1
