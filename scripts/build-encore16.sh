#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Build px86-dev/Encore-Lite 0.5.7 in a fresh temporary checkout on Apple silicon.
# Requires Xcode 27, Git, Python 3.12 and arm64 Opus (brew install python@3.12 opus).
# Usage: bash build-encore16.sh /path/to/dyld_shared_cache_arm64 [new-output-directory]
# Use an authorized iPhone X iOS 16 cache with its numbered subcaches beside it.
# Git and pip fetch public dependencies. No cache files leave this computer.
set -euo pipefail
umask 077
fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
if [[ $# -lt 1 || $# -gt 2 ]]; then
  printf 'Usage: bash %s /path/to/dyld_shared_cache_arm64 [new-output-directory]\n' "$0" >&2
  exit 2
fi
[[ "$(uname -s)/$(uname -m)" == Darwin/arm64 ]] || fail "Run in a native Apple silicon Mac terminal."
[[ -f "$1" && ! -L "$1" && "${1##*/}" == dyld_shared_cache_arm64 ]] || fail "Select the main arm64 cache file."
cache="$(cd "$(dirname "$1")" && pwd -P)/dyld_shared_cache_arm64"
out="${2:-EncoreApps16-299a9d6}"
[[ "$out" == /* ]] || out="$PWD/$out"
[[ ! -e "$out" && ! -L "$out" ]] || fail "Choose a new output directory. Nothing was overwritten."
for name in git python3.12 xcrun xcodebuild lipo codesign shasum otool; do
  command -v "$name" >/dev/null || fail "Missing tool: $name"
done
[[ "$(xcrun --sdk macosx --show-sdk-version)" == 27.* ]] || fail "Select Xcode 27 with the macOS 27 SDK."
export ENCORE_OPUS_PREFIX="${ENCORE_OPUS_PREFIX:-/opt/homebrew/opt/opus}"
[[ -s "$ENCORE_OPUS_PREFIX/include/opus/opus.h" ]] || fail "Install Opus or set ENCORE_OPUS_PREFIX."
lipo "$ENCORE_OPUS_PREFIX/lib/libopus.a" -verify_arch arm64
python3.12 - "$cache" <<'PY'
import re, struct, sys
from pathlib import Path
main = Path(sys.argv[1])
parts = [p for p in main.parent.glob(main.name + '.*')
         if re.fullmatch(r'\.\d+(?:\..+)?', p.name[len(main.name):])]
for path in [main, *parts]:
    if path.is_symlink() or not path.is_file() or path.stat().st_size < 4096:
        raise SystemExit(f'Invalid cache file: {path.name}')
    with path.open('rb') as f:
        header = f.read(512)
    if header[:16].rstrip(b'\0 ').split() != [b'dyld_v1', b'arm64']:
        raise SystemExit(f'Unexpected cache header: {path.name}')
    if path == main:
        count = struct.unpack_from('<I', header, 0x18c)[0]
        if not count or count != len(parts):
            raise SystemExit(f'Expected {count} subcaches, found {len(parts)}')
        if struct.unpack_from('<I', header, 0x16c)[0] >> 16 != 16:
            raise SystemExit('An iOS 16 cache is required')
PY
readonly baseline=299a9d6605dbff9cf04c24a26c7b33092bcaa374
work="$(mktemp -d /tmp/encore16.XXXXXXXX)"
readonly work
trap 'rm -rf -- "$work"' EXIT
git init -q "$work/source"
cd "$work/source"
git fetch --depth 1 https://github.com/px86-dev/Encore-Lite.git "$baseline"
git checkout -q --detach FETCH_HEAD
[[ "$(git rev-parse HEAD)" == "$baseline" ]] || fail "Unexpected source revision."
python3.12 -m venv "$work/venv"
export PATH="$work/venv/bin:$PATH"
python3 -m pip install --only-binary=:all: numpy==2.2.6
python3 -u scripts/build_lite.py --cache "$cache"
file=build/mobile/EncoreApps16.dylib
[[ -s "$file" && ! -L "$file" ]] || fail "Missing library."
codesign --verify --strict --verbose=2 "$file"
[[ "$(lipo -archs "$file")" == arm64 ]] || fail "Expected a thin arm64 library."
xcrun vtool -show-build "$file" > "$work/target.txt"
grep -Eq '^[[:space:]]*platform[[:space:]]+IOS[[:space:]]*$' "$work/target.txt" || fail "Wrong platform."
grep -Eq '^[[:space:]]*minos[[:space:]]+16\.0(\.0)?[[:space:]]*$' "$work/target.txt" || fail "Wrong deployment target."
{
  echo "px86-dev/Encore-Lite $baseline"
  xcodebuild -version
  xcrun --sdk macosx --show-sdk-version
  xcrun swiftc --version
  python3 --version
  python3 -c 'import numpy; print("NumPy", numpy.__version__)'
  shasum -a 256 "$ENCORE_OPUS_PREFIX/lib/libopus.a" | cut -d ' ' -f 1 | sed 's/^/Opus SHA256 /'
  cat "$work/target.txt"
  otool -L "$file"
} > "$work/BUILD.txt"
mkdir "$out"
cp "$file" "$work/BUILD.txt" "$out/"
cd "$out"
shasum -a 256 EncoreApps16.dylib > SHA256SUMS
shasum -a 256 -c SHA256SUMS
printf 'Verified build in %s\n' "$out"
