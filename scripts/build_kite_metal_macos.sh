#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Build, ad-hoc sign, verify, and package Apple Silicon (macOS arm64) Metal 3.1 /
# M5 Metal 4 MPP KITE Boltz-2 binaries (`kite-affinity`, `kite-apex-plus-aff`, and
# optionally `kite_affinity_fast`) with optional sidecar MIT `.kaff` weights.
#
# Usage:
#   ./build_kite_metal_macos.sh <output_dist_dir> \
#     [--source-dir <local_kite_affinity_fast_repo>] \
#     [--repo-url https://github.com/zduzgun/kite-affinity-fast.git] \
#     [--git-ref main] \
#     [--affinity-kaff <boltz2_aff_q8_g32.kaff>] \
#     [--unified-kaff <boltz2_unified_q8_g32.kaff>] \
#     [--include-fast]
set -euo pipefail

if [ "$#" -lt 1 ]; then
  echo "Usage: $0 <output_dist_dir> [--source-dir <path>] [--repo-url <url>] [--git-ref <ref>] [--affinity-kaff <path>] [--unified-kaff <path>] [--include-fast]" >&2
  exit 2
fi

OUT_DIR="$1"
shift

SOURCE_DIR=""
REPO_URL="https://github.com/zduzgun/kite-affinity-fast.git"
GIT_REF="main"
AFFINITY_KAFF=""
UNIFIED_KAFF=""
INCLUDE_FAST=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --source-dir) SOURCE_DIR="$2"; shift 2 ;;
    --repo-url) REPO_URL="$2"; shift 2 ;;
    --git-ref) GIT_REF="$2"; shift 2 ;;
    --affinity-kaff) AFFINITY_KAFF="$2"; shift 2 ;;
    --unified-kaff) UNIFIED_KAFF="$2"; shift 2 ;;
    --include-fast) INCLUDE_FAST=1; shift ;;
    *) echo "Unknown argument: $1" >&2; exit 2 ;;
  esac
done

if [ "$(uname -s)" != "Darwin" ] || [ "$(uname -m)" != "arm64" ]; then
  echo "ERROR: build_kite_metal_macos.sh must run on an Apple Silicon (Darwin arm64) host." >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
OUT_DIR="$(cd "$OUT_DIR" && pwd)"

WORK_TMP="$(mktemp -d "${TMPDIR:-/tmp}/kite-metal-pkg.XXXXXX")"
trap 'rm -rf "$WORK_TMP"' EXIT

if [ -z "$SOURCE_DIR" ]; then
  SOURCE_DIR="$WORK_TMP/kite-affinity-fast"
  git clone --depth 1 --branch "$GIT_REF" "$REPO_URL" "$SOURCE_DIR"
else
  SOURCE_DIR="$(cd "$SOURCE_DIR" && pwd)"
fi

if [ ! -f "$SOURCE_DIR/metal/kernels.metal" ] || [ ! -f "$SOURCE_DIR/metal/kernels_mpp.metal" ]; then
  echo "ERROR: $SOURCE_DIR does not contain macOS Metal kernels (metal/kernels*.metal)." >&2
  exit 1
fi

TARGET_DIR="${CARGO_TARGET_DIR:-$WORK_TMP/cargo-target}"
export CARGO_TARGET_DIR="$TARGET_DIR"

BUILD_PKGS=(-p kite-affinity -p kite-apex-plus-aff)
if [ "$INCLUDE_FAST" -eq 1 ]; then
  BUILD_PKGS+=(-p kite_affinity_fast)
fi

echo "[kite-metal] Compiling release binaries (${BUILD_PKGS[*]}) with --locked..."
(
  cd "$SOURCE_DIR"
  cargo build --release --locked "${BUILD_PKGS[@]}"
)

verify_macho_arm64() {
  local bin="$1"
  chmod 0755 "$bin"
  codesign --force --sign - "$bin"
  codesign --verify --strict "$bin"
  lipo -archs "$bin" | grep -qw "arm64"
  # Ensure zero non-system (Homebrew / local) dynamic library dependencies
  local bad_deps
  bad_deps="$(otool -L "$bin" | tail -n +2 | awk '{print $1}' | grep -Ev '^(/System/Library/|/usr/lib/)' || true)"
  if [ -n "$bad_deps" ]; then
    echo "ERROR: non-system dynamic library dependency in $bin:" >&2
    echo "$bad_deps" >&2
    exit 1
  fi
}

pack_tarball() {
  local stage_dir="$1"
  local archive_path="$2"
  (
    cd "$stage_dir"
    # Pack top-level files without leading './' so archive paths match binary_rel_path verbatim.
    COPYFILE_DISABLE=1 tar -czf "$archive_path" *
  )
  if tar -tzf "$archive_path" | grep -E '(^/|\.\.)'; then
    echo "ERROR: unsafe path inside $archive_path" >&2
    exit 1
  fi
  shasum -a 256 "$archive_path"
}

# 1. Pure Apache-2.0 + MIT Boltz-2 GPU Affinity universal rescorer (`kite-affinity`)
STAGE_AFF="$WORK_TMP/stage-affinity"
mkdir -p "$STAGE_AFF"
cp "$TARGET_DIR/release/kite-affinity" "$STAGE_AFF/kite-affinity"
verify_macho_arm64 "$STAGE_AFF/kite-affinity"
"$STAGE_AFF/kite-affinity" --help | head -n 5
for doc in LICENSE NOTICE THIRD_PARTY_NOTICES.md; do
  [ -f "$SOURCE_DIR/$doc" ] && cp "$SOURCE_DIR/$doc" "$STAGE_AFF/$doc"
done
if [ -n "$AFFINITY_KAFF" ]; then
  cp "$AFFINITY_KAFF" "$STAGE_AFF/kite-affinity.kaff"
fi
pack_tarball "$STAGE_AFF" "$OUT_DIR/kite-affinity-macos-aarch64.tar.gz"

# 2. Full KITE Apex+ (5-engine + KITE2 Diffusion + 3-CNN + Boltz-2 GPU Affinity)
STAGE_APEX="$WORK_TMP/stage-apex-plus"
mkdir -p "$STAGE_APEX"
cp "$TARGET_DIR/release/kite-apex-plus-aff" "$STAGE_APEX/kite-apex-plus-aff"
verify_macho_arm64 "$STAGE_APEX/kite-apex-plus-aff"
"$STAGE_APEX/kite-apex-plus-aff" --version
for doc in LICENSE NOTICE THIRD_PARTY_NOTICES.md RELINKING.md MODELS.md; do
  [ -f "$SOURCE_DIR/$doc" ] && cp "$SOURCE_DIR/$doc" "$STAGE_APEX/$doc"
done
if [ -n "$UNIFIED_KAFF" ]; then
  cp "$UNIFIED_KAFF" "$STAGE_APEX/kite-apex-plus-aff.kaff"
fi
pack_tarball "$STAGE_APEX" "$OUT_DIR/kite-apex-plus-aff-macos-aarch64.tar.gz"

# 3. Optional standalone KITE-Affinity-Fast (`kite_affinity_fast`, Apache-2.0 + MIT weights)
if [ "$INCLUDE_FAST" -eq 1 ]; then
  STAGE_FAST="$WORK_TMP/stage-fast"
  mkdir -p "$STAGE_FAST"
  cp "$TARGET_DIR/release/kite_affinity_fast" "$STAGE_FAST/kite_affinity_fast"
  verify_macho_arm64 "$STAGE_FAST/kite_affinity_fast"
  "$STAGE_FAST/kite_affinity_fast" license | head -n 4
  for doc in LICENSE NOTICE THIRD_PARTY_NOTICES.md; do
    [ -f "$SOURCE_DIR/$doc" ] && cp "$SOURCE_DIR/$doc" "$STAGE_FAST/$doc"
  done
  if [ -n "$AFFINITY_KAFF" ]; then
    cp "$AFFINITY_KAFF" "$STAGE_FAST/kite_affinity_fast.kaff"
  fi
  pack_tarball "$STAGE_FAST" "$OUT_DIR/kite_affinity_fast-macos-aarch64.tar.gz"
fi

echo "[kite-metal] Packaged macOS arm64 Metal release archives in $OUT_DIR:"
ls -lh "$OUT_DIR"/*.tar.gz
