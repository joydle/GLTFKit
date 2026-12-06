# Vendored codecs

GLTFKit compiles the decode halves of three upstream projects into its own targets. SwiftPM
can't build them as dependencies (their builds are CMake), so their sources are copied in and
filtered to what decoding needs.

| Target | Upstream | Version | What is vendored | License |
|---|---|---|---|---|
| `CDraco` | [google/draco](https://github.com/google/draco) | 1.5.7 | `src/draco/{core,attributes,compression,mesh,point_cloud,metadata}`, every encoder unit removed | Apache-2.0 |
| `CMeshopt` | [zeux/meshoptimizer](https://github.com/zeux/meshoptimizer) | 0.25 | `meshoptimizer.h`, `vertexcodec.cpp`, `indexcodec.cpp`, `vertexfilter.cpp` | MIT |
| `CBasisu` | [BinomialLLC/basis_universal](https://github.com/BinomialLLC/basis_universal) | 1.16.4 | `transcoder/` (no encoder) | Apache-2.0 |
| `CBasisu` | zstd, as shipped inside basis_universal | 1.4.9 | `zstd/zstd.c`, `zstd.h` (single-file build) | BSD-3-Clause |

Each target's own code is the `shim/` and `include/` C ABI (`gk_draco_*`, `gk_meshopt_*`,
`gk_basisu_*`). The upstream license files sit in each `vendor/` directory and ship with the
sources.

## Local changes

The vendor trees match upstream, with these exceptions:

- **`CDraco/vendor/gen/draco/draco_features.h`**: hand-written. Draco's CMake normally
  generates it. It turns on mesh and point-cloud compression and leaves the transcoder off.
- **`Scripts/vendor-patches/basisu.patch`**: two lines in the Basis transcoder headers.
  - `basisu_containers.h`: honour `BASISU_HAVE_STD_TRIVIALLY_COPYABLE`. Apple clang reports
    `__GNUC__ 4`, which sends upstream to the deprecated `__has_trivial_copy` builtin.
    `Package.swift` defines the macro.
  - `basisu_transcoder_internal.h`: `get_lookup()` and `get_tree()` return a const reference
    instead of copying a vector for every Huffman table lookup.

## Refreshing

Check out each upstream repository at the tag you want, then run:

```bash
Scripts/sync-vendor.sh --draco ~/src/draco --meshopt ~/src/meshoptimizer --basisu ~/src/basis_universal
swift build && swift test
```

You can pass any one of the three. With `--check` the script copies into a scratch tree and
diffs it against the committed one, added and removed files included. A clean run proves the
vendor tree is exactly that upstream subset plus the patch above.

After a bump, update the versions here, in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md),
in `CMeshopt/vendor/NOTICE` and in the README. Then run the KTX2 colour test
(`TextureTests.ktx2TranscodeKeepsTheColours`): a broken transcode still produces *an* image.
