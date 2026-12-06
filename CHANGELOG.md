# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [Unreleased]

Nothing yet.

## [1.0.0] - 2026-12-06

The first release.

### Added

- **GLTFKit**: GLB to `SCNScene`. It covers node hierarchies, metallic-roughness PBR materials,
  skins, and LINEAR, STEP and CUBICSPLINE animation. `SceneBounds` frames what is actually drawn,
  through skins.
- **GLTFCodecs**: native decoders for `KHR_draco_mesh_compression` (Draco 1.5.7),
  `EXT_meshopt_compression` (meshoptimizer 0.25) and `KHR_texture_basisu` (Basis Universal
  1.16.4, with zstd). `EXT_texture_webp` decodes through ImageIO.
- **GLTFViewer**: `ModelViewer`, a SwiftUI view for iOS and macOS with a studio stage, a floor,
  an orbit camera, a reset button and an axis gizmo, in dark and light styles. `ModelSnapshot`
  renders offscreen.
- A demo app for iPhone, iPad and Mac, built from shared SwiftUI code.
- License-free sample models, which double as the test fixtures.
- `Scripts/sync-vendor.sh`, which refreshes the vendored codecs and checks them against upstream.

[Unreleased]: https://github.com/joydle/GLTFKit/compare/1.0.0...HEAD
[1.0.0]: https://github.com/joydle/GLTFKit/releases/tag/1.0.0
