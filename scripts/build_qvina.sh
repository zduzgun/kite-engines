#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Builds portable QuickVina 2.1 (qvina2) and QuickVina-W 1.2 (qvina-w) with statically linked
# Boost libraries on Linux x86_64 or macOS (arm64 / x86_64), compatible with Boost 1.74..1.90+.
set -euo pipefail

TARGET="${1:?Usage: build_qvina.sh <linux-x86_64|macos-arm64|macos-x86_64> <out_dir>}"
OUT_DIR="${2:?Usage: build_qvina.sh <target> <out_dir>}"
mkdir -p "$OUT_DIR"

WORK_DIR="$(mktemp -d)"
trap 'wait 2>/dev/null || true; rm -rf "$WORK_DIR"' EXIT

# Pin exact upstream branches: qvina2 (QuickVina 2.1) and qvina-w (QuickVina-W 1.2)
git clone --depth 1 -b qvina2 https://github.com/QVina/qvina.git "$WORK_DIR/qvina2"
git clone --depth 1 -b qvina-w https://github.com/QVina/qvina.git "$WORK_DIR/qvina-w"

patch_modern_boost() {
  local src_dir="$1"
  # Boost 1.85+ removed <boost/filesystem/convenience.hpp>
  sed -i.bak 's|#include <boost/filesystem/convenience.hpp>|#include <boost/filesystem.hpp>|g' "$src_dir/src/main/main.cpp"
  rm -f "$src_dir/src/main/main.cpp.bak"
  # Apple Clang 21+ libc++ no longer transitively exposes std::swap before Boost 1.84's
  # boost/move/adl_move_swap.hpp (pulled in via qvina-w's boost/container/stable_vector.hpp).
  if [ -f "$src_dir/src/lib/visited.h" ]; then
    { echo '#include <utility>'; cat "$src_dir/src/lib/visited.h"; } > "$src_dir/src/lib/visited.h.tmp"
    mv "$src_dir/src/lib/visited.h.tmp" "$src_dir/src/lib/visited.h"
  fi
  # Boost 1.85+ removed <boost/progress.hpp>; use self-contained 51-star Vina progress bar
  cat > "$src_dir/src/lib/parallel_progress.h" <<'EOF'
#ifndef VINA_PARALLEL_PROGRESS_H
#define VINA_PARALLEL_PROGRESS_H

#include <iostream>
#include <boost/thread/mutex.hpp>
#include "incrementable.h"

// Boost 1.85+ removed <boost/progress.hpp>; this self-contained 51-star progress bar
// matches AutoDock Vina's exact stdout format across all Boost versions.
struct parallel_progress : public incrementable {
	parallel_progress() : expected(0), count(0), stars_printed(0) {}
	void init(unsigned long n) {
		boost::mutex::scoped_lock lk(self);
		expected = n;
		count = 0;
		stars_printed = 0;
		std::cout << "\n0%   10   20   30   40   50   60   70   80   90   100%\n"
		          << "|----|----|----|----|----|----|----|----|----|----|\n"
		          << std::flush;
	}
	void operator++() {
		boost::mutex::scoped_lock lk(self);
		++count;
		unsigned long target = expected > 0 ? (count * 51) / expected : 51;
		if (target > 51) target = 51;
		while (stars_printed < target) {
			std::cout << '*' << std::flush;
			++stars_printed;
		}
		if (expected > 0 && count == expected) {
			std::cout << '\n' << std::flush;
		}
	}
	virtual ~parallel_progress() {}
private:
	boost::mutex self;
	unsigned long expected;
	unsigned long count;
	unsigned long stars_printed;
};

#endif
EOF
}

resolve_boost_static_libs() {
  local lib_dir="$1"
  local libs=()
  for stem in boost_program_options boost_filesystem boost_thread boost_serialization boost_chrono boost_system boost_atomic; do
    if [ -f "${lib_dir}/lib${stem}-mt.a" ]; then
      libs+=("${lib_dir}/lib${stem}-mt.a")
    elif [ -f "${lib_dir}/lib${stem}.a" ]; then
      libs+=("${lib_dir}/lib${stem}.a")
    fi
  done
  printf '%s\n' "${libs[@]}"
}

build_one() {
  local src_dir="$1"
  local bin_name="$2"
  local stage_dir="$WORK_DIR/stage_${bin_name}"
  local obj_dir="$WORK_DIR/obj_${bin_name}"
  mkdir -p "$stage_dir" "$obj_dir"

  patch_modern_boost "$src_dir"

  local cxx="g++"
  local boost_inc="${BOOST_INC_OVERRIDE:-/usr/include}"
  local boost_lib="${BOOST_LIB_OVERRIDE:-/usr/lib/x86_64-linux-gnu}"
  local extra_cxx_flags=()
  local extra_ld_flags=("-pthread")

  if [[ "$TARGET" == macos-* ]]; then
    cxx="clang++"
    if [ -z "${BOOST_INC_OVERRIDE:-}" ] || [ -z "${BOOST_LIB_OVERRIDE:-}" ]; then
      local brew_boost
      brew_boost="$(brew --prefix boost)"
      boost_inc="${brew_boost}/include"
      boost_lib="${brew_boost}/lib"
    fi
    local mac_arch="${TARGET#macos-}"
    extra_cxx_flags+=("-arch" "$mac_arch" "-mmacosx-version-min=12.0" "-include" "utility")
    extra_ld_flags+=("-arch" "$mac_arch" "-mmacosx-version-min=12.0")
  fi

  local boost_libs=()
  while IFS= read -r lib_path; do
    [ -n "$lib_path" ] && boost_libs+=("$lib_path")
  done < <(resolve_boost_static_libs "$boost_lib")

  if [ "${#boost_libs[@]}" -eq 0 ]; then
    echo "ERROR: No static Boost libraries found in $boost_lib" >&2
    ls -la "$boost_lib" | head -n 30 >&2
    exit 1
  fi
  echo "[$bin_name] Linking static Boost libs: ${boost_libs[*]}"

  local srcs=(
    src/lib/visited.cpp
    src/lib/cache.cpp
    src/lib/coords.cpp
    src/lib/current_weights.cpp
    src/lib/everything.cpp
    src/lib/grid.cpp
    src/lib/szv_grid.cpp
    src/lib/manifold.cpp
    src/lib/model.cpp
    src/lib/monte_carlo.cpp
    src/lib/mutate.cpp
    src/lib/my_pid.cpp
    src/lib/naive_non_cache.cpp
    src/lib/non_cache.cpp
    src/lib/parallel_mc.cpp
    src/lib/parse_pdbqt.cpp
    src/lib/pdb.cpp
    src/lib/quasi_newton.cpp
    src/lib/quaternion.cpp
    src/lib/random.cpp
    src/lib/ssd.cpp
    src/lib/terms.cpp
    src/lib/weighted_terms.cpp
    src/main/main.cpp
  )

  local objs=()
  local ncpu
  ncpu="$(nproc 2>/dev/null || sysctl -n hw.ncpu || echo 4)"

  # Compile all translation units in parallel
  pushd "$src_dir" >/dev/null
  local pids=()
  for src in "${srcs[@]}"; do
    local base
    base="$(basename "$src" .cpp)"
    local obj="${obj_dir}/${base}.o"
    objs+=("$obj")
    "$cxx" -O3 -DNDEBUG -std=c++14 -pthread \
      "${extra_cxx_flags[@]}" \
      -Isrc/lib -I"$boost_inc" \
      -c "$src" -o "$obj" &
    pids+=("$!")
    if [ "${#pids[@]}" -ge "$ncpu" ]; then
      wait "${pids[0]}"
      pids=("${pids[@]:1}")
    fi
  done
  for p in "${pids[@]}"; do
    wait "$p"
  done

  "$cxx" "${extra_ld_flags[@]}" -o "$stage_dir/$bin_name" "${objs[@]}" "${boost_libs[@]}"
  popd >/dev/null

  chmod 0755 "$stage_dir/$bin_name"

  # Verify zero external Homebrew/Boost dynamic dependencies
  if [[ "$TARGET" == macos-* ]]; then
    echo "[$bin_name] otool -L:"
    otool -L "$stage_dir/$bin_name"
    if otool -L "$stage_dir/$bin_name" | grep -E '/opt/homebrew|/usr/local|libboost'; then
      echo "ERROR: $bin_name has non-portable dynamic library dependencies!" >&2
      exit 1
    fi
  else
    echo "[$bin_name] ldd:"
    ldd "$stage_dir/$bin_name"
    if ldd "$stage_dir/$bin_name" | grep -i 'libboost'; then
      echo "ERROR: $bin_name dynamically links libboost!" >&2
      exit 1
    fi
  fi

  if [[ "$TARGET" == macos-* ]] && [ "$(uname -m)" != "${TARGET#macos-}" ]; then
    echo "[$bin_name] Cross-compiled slice ($TARGET on $(uname -m)); skipping direct execution until lipo."
  else
    "$stage_dir/$bin_name" --help | head -n 6
  fi

  if [ "$TARGET" = "linux-x86_64" ]; then
    tar -czf "$OUT_DIR/${bin_name}-linux-x86_64.tar.gz" -C "$stage_dir" "$bin_name"
  else
    cp "$stage_dir/$bin_name" "$OUT_DIR/$bin_name"
  fi
}

build_one "$WORK_DIR/qvina2" "qvina2"
build_one "$WORK_DIR/qvina-w" "qvina-w"
