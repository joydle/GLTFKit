# How GLTFKit works

## Layers

```
CDraco · CMeshopt · CBasisu   upstream C/C++, decode halves only, each behind a small C ABI (gk_*)
        │
GLTFCodecs                    Swift over the shims: DracoDecoder, MeshoptDecoder, BasisTranscoder.
        │                     Nothing C++ crosses this line.
GLTFKit                       GLB container → glTF document → SCNScene. Foundation, SceneKit,
        │                     ImageIO only: no UI framework, so it runs headless and in tests.
GLTFViewer                    SwiftUI: ModelViewer, the stage (backdrop, floor, lights, camera),
                              the axis gizmo, offscreen snapshots.
```

### Loading a file

`GLTFSceneLoader.makeScene(fromGLB:)`:

1. **`GLBContainer.parse`** splits the file into its JSON and BIN chunks. Bad magic, a version
   other than 2, and chunks that overrun the file all throw before anything else runs.
2. The JSON decodes into **`GLTFDocument`**, a `Decodable` model of exactly the parts GLTFKit
   uses. A feature it cannot render (morph targets, sparse accessors) is decoded far enough to
   detect and then refused with `GLTFError.unsupportedFeature`. A wrong render would be worse.
3. **`BufferStore`** resolves buffers and buffer views: the BIN chunk, `data:` URIs, and
   meshopt-compressed views, which are decoded on first use and cached.
4. **`SceneBuilder`** walks the default scene. Each primitive becomes an `SCNGeometry`: from
   accessors (`AccessorDecoder`) or from a Draco payload. Materials come from
   **`MaterialBuilder`**: PBR, with textures decoded to `CGImage` (PNG/JPEG/WebP through ImageIO,
   KTX2 through Basis). Skins become `SCNSkinner`, and clips come from **`AnimationBuilder`**.

### Showing it

`ModelStage.stage(_:style:)` adds what a model needs to look right outside an editor:

- an image-based light and a backdrop, both drawn in code;
- a grid floor at the model's base that fades out;
- a camera framed on `SceneBounds.framing`.

It returns a `ModelStageCamera` that can reset to that framing or look from an axis.
`ModelViewer` puts the staged scene in a `ModelSceneView` (an `SCNView`) and overlays the reset
button and the gizmo. `ModelSnapshot` renders the same staging offscreen with `SCNRenderer`.

## Bugs the tests guard against

Each of these once shipped and rendered real files wrong without an error. Each has a test that
fails if the fix is reverted.

### Textures named by an extension

When `EXT_texture_webp` or `KHR_texture_basisu` is required, a texture usually has **no plain
`source`**: the image index sits under the extension. Reading `source` alone dropped the texture
silently. In one real-world corpus that rendered 307 of 370 models untextured. The fix is
`Texture.imageSource`, which reads the plain `source` first (the spec's fallback), then the
extensions.

*Tests:* `TextureTests` (`imageIndexComesFromTheExtensionWhenSourceIsAbsent`,
`webpTextureWithoutSourceDecodesToACGImage`, `ktx2TextureDecodesToACGImage`) and the fixture matrix,
which asserts that every material's decoded texture is a `CGImage`, not just that something is
there.

### Draco sizes come from the decoder

A Draco primitive still lists accessors, but their `count` describes the uncompressed mesh. Draco
splits points where attributes disagree across a seam, so its point count can legitimately be
larger. Sizing buffers from the accessor and filling them from the decoder gives a mesh that
renders as garbage. GLTFKit takes every count from the decoded mesh.

*Tests:* `DracoTests.geometrySizesComeFromTheDecoderNotTheAccessor` patches a fixture's accessor
counts to lie and checks the geometry still matches the plain file.

### meshopt views go through `BufferStore.viewData(at:)`

An `EXT_meshopt_compression` view keeps its compressed bytes in one buffer and points at a
*fallback* buffer for the uncompressed layout. The fallback is often all zeros or missing. Any
code that slices `buffer[view.offset…]` directly reads that fallback, so every vertex lands at
the origin. All view access goes through `viewData(at:)`, which returns decoded bytes starting
at the view (callers then offset by `accessor.byteOffset` alone).

*Tests:* `MeshoptTests.viewDataInflatesACompressedView` checks the decoded view against the
fallback's zeros, and `meshoptSceneMatchesThePlainOne` compares the scene with the uncompressed one.

### Skinned meshes are framed through their bones

A skinned vertex is drawn at Σ wᵢ · (boneWorldᵢ · inverseBindᵢ) · v. Neither shortcut bounds that:

- The bind-pose box can be a hundredth of the drawn mesh. `rig.glb` is stored in centimetres
  and scaled by its inverse bind matrices, so the camera opened inside the model.
- Pushing the geometry box through every bone balloons when the bones spread wide.

`SceneBounds` skins the vertices on the CPU once, which costs a few milliseconds for tens of
thousands of vertices. `SceneBounds.framing` also sets aside a stray sliver: a few vertices left
at a far IK target would otherwise frame the model as a speck.

*Tests:* `SkinningTests.skinnedMeshIsBoundedWhereItsBonesDrawIt` (synthetic), the rig fixtures
in all three encodings (about 2 m tall), `framingSetsAStraySliverAside`, and
`ViewerTests.rigCameraStandsAtAHumanDistance`.

### The camera fits the narrower side

SceneKit's field of view spans one axis. On a portrait phone a horizontal field of view cropped
a wide model. `ModelStage.fit` points the field of view at the narrower axis on every layout, so
the model fits in portrait and landscape.

*Tests:* `ViewerTests.fieldOfViewSpansTheNarrowerAxis`.

## Concurrency

SceneKit objects are not `Sendable`. `makeScene` is synchronous and pure, so you build the scene
on the actor that shows it. `ModelViewer` loads bytes with your async closure, then parses on the
main actor. The decoders in `GLTFCodecs` are value-in, value-out and safe from any thread. The
Basis transcoder's one-time global init is guarded by `std::call_once`.

## Package rules

- No `unsafeFlags`: SwiftPM refuses them in a versioned dependency. Upstream warnings are
  silenced per target with SE-0480 `.disableWarning`, so warnings in GLTFKit's own code still
  show.
- The Basis transcoder is built for RGBA32 output only. The unused targets are compiled out with
  `BASISD_SUPPORT_*`, which roughly halves its size. zstd stays in, because UASTC files need it.
- Tests use only the generated fixtures in `Tests/GLTFKitTests/Fixtures`. `GLTFKIT_CORPUS`
  points the corpus test at a folder of your own files.
