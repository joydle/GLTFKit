#!/usr/bin/env bash
# Regenerate the sample models in Tests/GLTFKitTests/Fixtures.
#
# The committed files are enough to build, test and run the demo: run this only after changing
# make-fixtures.py. Needs python3 and gltf-transform (`npm i -g @gltf-transform/cli`). The KTX2
# variant also needs a Basis Universal encoder: KTX-Software's `toktx` on PATH (used through
# `gltf-transform etc1s`), or BASIS_OPTIMIZER pointing at a tool that rewrites every .glb in a
# directory in place with KHR_texture_basisu textures.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out="$root/Tests/GLTFKitTests/Fixtures"
mkdir -p "$out"

python3 "$root/Scripts/make-fixtures.py" "$out"

for model in shapes rig; do
  gltf-transform draco "$out/$model.glb" "$out/$model.draco.glb"
  gltf-transform meshopt "$out/$model.glb" "$out/$model.meshopt.glb"
done
gltf-transform webp "$out/shapes.glb" "$out/shapes.webp.glb"

if command -v toktx >/dev/null 2>&1; then
  gltf-transform etc1s "$out/shapes.glb" "$out/shapes.ktx2.glb"
elif [ -n "${BASIS_OPTIMIZER:-}" ]; then
  scratch="$(mktemp -d)"
  trap 'rm -rf "$scratch"' EXIT
  cp "$out/shapes.glb" "$scratch/shapes.ktx2.glb"
  "$BASIS_OPTIMIZER" "$scratch"
  cp "$scratch/shapes.ktx2.glb" "$out/shapes.ktx2.glb"
else
  echo "skipping shapes.ktx2.glb: no toktx on PATH and BASIS_OPTIMIZER unset" >&2
fi

ls -l "$out"/*.glb
