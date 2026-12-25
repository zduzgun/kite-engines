#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Builds fully static Windows x86_64 QuickVina 2.1 (qvina2.exe) and QuickVina-W 1.2 (qvina-w.exe)
# under MSYS2 UCRT64 with zero external DLL dependencies.
set -euo pipefail

OUT_DIR="${1:?Usage: build_qvina_win.sh <out_dir>}"
mkdir -p "$OUT_DIR"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

git clone --depth 1 -b qvina2 https://github.com/QVina/qvina.git "$WORK_DIR/qvina2"
git clone --depth 1 -b qvina-w https://github.com/QVina/qvina.git "$WORK_DIR/qvina-w"

patch_modern_boost() {
  local src_dir="$1"
  sed -i 's|#include <boost/filesystem/convenience.hpp>|#include <boost/filesystem.hpp>|g' "$src_dir/src/main/main.cpp"
  cat > "$src_dir/src/lib/parallel_progress.h" <<'EOF'
#ifndef VINA_PARALLEL_PROGRESS_H
#define VINA_PARALLEL_PROGRESS_H

#include <iostream>
#include <boost/thread/mutex.hpp>
#include "incrementable.h"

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

resolve_win_boost_static_libs() {
  local lib_dir="/ucrt64/lib"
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

build_win_one() {
  local src_dir="$1"
  local bin_stem="$2"
  local stage_dir="$WORK_DIR/stage_${bin_stem}"
  local obj_dir="$WORK_DIR/obj_${bin_stem}"
  mkdir -p "$stage_dir" "$obj_dir"

  patch_modern_boost "$src_dir"

  local boost_libs=()
  while IFS= read -r lib_path; do
    [ -n "$lib_path" ] && boost_libs+=("$lib_path")
  done < <(resolve_win_boost_static_libs)
  echo "[$bin_stem] Linking static Boost libs: ${boost_libs[*]}"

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
  ncpu="$(nproc 2>/dev/null || echo 4)"
  pushd "$src_dir" >/dev/null
  local pids=()
  for src in "${srcs[@]}"; do
    local base
    base="$(basename "$src" .cpp)"
    local obj="${obj_dir}/${base}.o"
    objs+=("$obj")
    g++ -O3 -DNDEBUG -std=c++14 -DWIN32 -DBOOST_ALL_NO_LIB -DBOOST_THREAD_USE_LIB \
      -Isrc/lib -I/ucrt64/include \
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

  g++ -static -static-libgcc -static-libstdc++ \
    -o "$stage_dir/${bin_stem}.exe" \
    "${objs[@]}" \
    "${boost_libs[@]}" \
    -lpthread -lws2_32 -lbcrypt
  popd >/dev/null

  "$stage_dir/${bin_stem}.exe" --help | head -n 6
  (cd "$stage_dir" && zip -q -9 "$OUT_DIR/${bin_stem}-windows-x86_64.zip" "${bin_stem}.exe")
}

build_win_one "$WORK_DIR/qvina2" "qvina2"
build_win_one "$WORK_DIR/qvina-w" "qvina-w"
