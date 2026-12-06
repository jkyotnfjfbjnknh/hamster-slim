#!/usr/bin/env bash
# Build the CI rime_deployer from the pinned librime XCFramework's macOS
# slice. The deployer links the exact librime build the app ships
# (ghostflyby librime-static 1.17.0), so the .bin files it produces are
# loadable by the app/keyboard at runtime via prebuilt_data_dir.
# Usage: build-deployer.sh OUTPUT_PATH
# Requires: prepare-rime-framework.sh has already populated Frameworks/.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
out="${1:?usage: build-deployer.sh OUTPUT_PATH}"
slice="$root/Frameworks/librime-static.xcframework/macos-arm64_x86_64"

[ "$(uname -s)" = Darwin ] || { echo "build-deployer: macOS required" >&2; exit 1; }
[ -f "$slice/librime.a" ] || { echo "build-deployer: missing macOS slice: $slice/librime.a (run prepare-rime-framework.sh first)" >&2; exit 1; }
[ -d "$slice/Headers" ] || { echo "build-deployer: missing headers in slice: $slice/Headers" >&2; exit 1; }

mkdir -p "$(dirname "$out")"
xcrun clang++ -std=c++17 -O2 \
  -I"$slice/Headers" \
  "$root/ci_scripts/rime_deployer_main.cc" \
  "$slice/librime.a" \
  -o "$out" \
  -framework CoreFoundation \
  -framework Foundation \
  -liconv
chmod +x "$out"
echo "Built rime_deployer: $out"
file "$out"
# Usage-error exit (2) proves the binary at least loads and runs.
if "$out" 2>/dev/null; then
  echo "build-deployer: deployer unexpectedly exited 0 with no args" >&2
  exit 1
else
  status=$?
  [ "$status" -eq 2 ] || { echo "build-deployer: deployer smoke run exited $status, expected 2 (usage)" >&2; exit 1; }
fi
echo "Deployer smoke check passed (usage exit 2)."
