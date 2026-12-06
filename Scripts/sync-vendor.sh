#!/usr/bin/env bash
# Refresh the vendored decoders in Sources/C*/vendor from upstream checkouts.
#
#   Scripts/sync-vendor.sh --draco ~/src/draco --meshopt ~/src/meshoptimizer --basisu ~/src/basis_universal
#   Scripts/sync-vendor.sh --check --draco … --meshopt … --basisu …
#
# Pass any subset of the three. Each one is a plain git checkout of the upstream repository at
# the tag you want (see docs/VENDOR.md for the versions currently vendored).
#
# The copy is filtered, not whole: GLTFKit only decodes, so every encoder translation unit is
# dropped, along with Draco's io/ readers and its transcoder-only trees (scene/, material/,
# texture/, animation/), which are #ifdef'd out without DRACO_TRANSCODER_SUPPORTED anyway.
# `--check` copies into a scratch tree and diffs it against the committed one (added and removed
# files included), so a green run proves the committed vendor tree is exactly that upstream subset.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
check_only=0
draco_repo="" meshopt_repo="" basisu_repo=""
while [ $# -gt 0 ]; do
  case "$1" in
    --check) check_only=1 ;;
    --draco) draco_repo="$2"; shift ;;
    --meshopt) meshopt_repo="$2"; shift ;;
    --basisu) basisu_repo="$2"; shift ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
  shift
done
if [ -z "$draco_repo$meshopt_repo$basisu_repo" ]; then
  echo "usage: $0 [--check] [--draco DIR] [--meshopt DIR] [--basisu DIR]" >&2
  exit 2
fi

pkg="$root/Sources"
actual="$pkg"
if [ "$check_only" = 1 ]; then
  pkg="$(mktemp -d)/Sources"
  trap 'rm -rf "$(dirname "$pkg")"' EXIT
  mkdir -p "$pkg"
fi
targets=()

# ── Draco ────────────────────────────────────────────────────────────────────
if [ -n "$draco_repo" ]; then
  draco_src="$draco_repo/src/draco"
  draco_dst="$pkg/CDraco/vendor/draco"
  targets+=(CDraco/vendor)
  # Subtrees the decoder needs. compression/ carries both halves; encoder units are
  # filtered by name below.
  keep=(core attributes compression mesh point_cloud metadata)
  echo "==> draco: $draco_src"
  rm -rf "$draco_dst"
  mkdir -p "$draco_dst"
  # Every header of the kept subtrees: the include graph reaches sideways (mesh/ → attributes/),
  # so filtering headers by name only produces missing-include failures.
  for d in "${keep[@]}"; do
    (cd "$draco_src" && find "$d" -name '*.h' ! -name '*_test*') | while read -r f; do
      mkdir -p "$draco_dst/$(dirname "$f")"
      cp "$draco_src/$f" "$draco_dst/$f"
    done
  done
  for d in "${keep[@]}"; do
    (cd "$draco_src" && find "$d" -name '*.cc' ! -name '*_test*') | while read -r f; do
      case "$f" in
        # `*encod*` takes encoder/encode/encoding in one rule; decode-side files all spell it
        # "decod". A narrower pattern let entropy/symbol_encoding.cc through, which then failed
        # to link against the EncoderBuffer this build drops.
        *encod*) continue ;;
        # Not on the decode path, and they include draco/texture/ and draco/scene/, which only
        # exist under DRACO_TRANSCODER_SUPPORTED.
        mesh/mesh_are_equivalent.cc|mesh/mesh_splitter.cc) continue ;;
      esac
      mkdir -p "$draco_dst/$(dirname "$f")"
      cp "$draco_src/$f" "$draco_dst/$f"
    done
  done
  # draco_features.h is normally emitted by Draco's CMake. The committed one is hand-written
  # (vendor/gen/draco/draco_features.h) and kept as is.
  mkdir -p "$pkg/CDraco/vendor/gen/draco"
  if [ "$check_only" = 1 ]; then
    cp "$actual/CDraco/vendor/gen/draco/draco_features.h" "$pkg/CDraco/vendor/gen/draco/"
  fi
  cp "$draco_repo/LICENSE" "$pkg/CDraco/vendor/LICENSE"
  echo "    $(find "$draco_dst" -name '*.cc' | wc -l | tr -d ' ') sources, $(find "$draco_dst" -name '*.h' | wc -l | tr -d ' ') headers"
fi

# ── meshoptimizer ────────────────────────────────────────────────────────────
if [ -n "$meshopt_repo" ]; then
  mo_dst="$pkg/CMeshopt/vendor"
  targets+=(CMeshopt/vendor)
  echo "==> meshoptimizer: $meshopt_repo"
  # The NOTICE names the version, which this script cannot know: keep the committed one.
  notice="$(cat "$actual/CMeshopt/vendor/NOTICE")"
  rm -rf "$mo_dst"
  mkdir -p "$mo_dst"
  for f in meshoptimizer.h vertexcodec.cpp indexcodec.cpp vertexfilter.cpp; do
    cp "$meshopt_repo/src/$f" "$mo_dst/$f"
  done
  cp "$meshopt_repo/LICENSE.md" "$mo_dst/LICENSE"
  printf '%s\n' "$notice" > "$mo_dst/NOTICE"
fi

# ── Basis Universal (transcoder only) + zstd ─────────────────────────────────
if [ -n "$basisu_repo" ]; then
  bu_dst="$pkg/CBasisu/vendor"
  targets+=(CBasisu/vendor)
  echo "==> basis_universal: $basisu_repo"
  rm -rf "$bu_dst"
  mkdir -p "$bu_dst/transcoder" "$bu_dst/zstd"
  cp "$basisu_repo/transcoder/basisu_transcoder.cpp" "$bu_dst/transcoder/"
  cp "$basisu_repo/transcoder/"*.h "$basisu_repo/transcoder/"*.inc "$bu_dst/transcoder/"
  # KTX2 allows Zstd supercompression (UASTC files use it); without zstd those files fail.
  cp "$basisu_repo/zstd/zstd.c" "$basisu_repo/zstd/zstd.h" "$basisu_repo/zstd/LICENSE" "$bu_dst/zstd/"
  cp "$basisu_repo/LICENSE" "$bu_dst/LICENSE"
  # Two small local fixes (docs/VENDOR.md says what and why); a failed apply means upstream
  # changed those lines: check whether the fix is still needed before refreshing the patch.
  patch -s -p1 -d "$bu_dst" < "$root/Scripts/vendor-patches/basisu.patch"
fi

if [ "$check_only" = 1 ]; then
  status=0
  for target in "${targets[@]}"; do
    if ! diff -r -q "$actual/$target" "$pkg/$target" >/dev/null 2>&1; then
      echo "DRIFT in $target:"
      diff -r -q "$actual/$target" "$pkg/$target" 2>&1 | sed 's/^/    /'
      status=1
    fi
  done
  [ "$status" = 0 ] && echo "==> in sync" || echo "==> run without --check to refresh"
  exit "$status"
fi

echo "==> done: run swift build && swift test, then update docs/VENDOR.md and THIRD_PARTY_NOTICES.md"
