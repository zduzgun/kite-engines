#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Builds smina on Linux x86_64 or macOS (arm64 / x86_64) from upstream SourceForge git.
set -euo pipefail

TARGET="${1:?Usage: build_smina.sh <linux-x86_64|macos-arm64|macos-x86_64> <out_dir>}"
OUT_DIR="${2:?Usage: build_smina.sh <target> <out_dir>}"
mkdir -p "$OUT_DIR"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

git clone --depth 1 https://git.code.sf.net/p/smina/code "$WORK_DIR/smina"
mkdir -p "$WORK_DIR/smina/build" "$WORK_DIR/stage"

pushd "$WORK_DIR/smina/build" >/dev/null
cmake .. -DCMAKE_BUILD_TYPE=Release
cmake --build . --target smina -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu)"
cp smina "$WORK_DIR/stage/smina"
popd >/dev/null

chmod 0755 "$WORK_DIR/stage/smina"
"$WORK_DIR/stage/smina" --help | head -n 5

if [ "$TARGET" = "linux-x86_64" ]; then
  tar -czf "$OUT_DIR/smina-linux-x86_64.tar.gz" -C "$WORK_DIR/stage" smina
else
  cp "$WORK_DIR/stage/smina" "$OUT_DIR/smina"
fi
