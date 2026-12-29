# Source from the repository root. A private toolchain takes precedence.
if [ -x "$PWD/.tools/moon/bin/moon" ]; then
  export MOON_HOME="$PWD/.tools/moon" MOON_TOOLCHAIN_ROOT="$PWD/.tools/moon"
  export PATH="$MOON_HOME/bin:$PATH"
fi
if ! command -v moon >/dev/null 2>&1; then
  echo 'Install MoonBit first. On Apple Silicon or Linux x86_64 use ./scripts/bootstrap.sh' >&2
  exit 2
fi
mkdir -p .tools/tmp
export TMPDIR="$PWD/.tools/tmp" CLANG_MODULE_CACHE_PATH="$PWD/.tools/clang"
export RUST_LOG=error
bin=_build/native/release/build/cmd/turnprobe/turnprobe.exe
