// swift-tools-version:6.2
import PackageDescription

// GLTFKit: glTF 2.0 / GLB → SceneKit for iOS and macOS, with native decoders for the
// compressed extensions real-world files use (Draco, meshopt, KTX2/Basis Universal).
//
// Layering, bottom up:
//   CDraco / CMeshopt / CBasisu  vendored upstream C/C++ (decode halves only) + a C ABI shim each
//   GLTFCodecs                   safe Swift surface over the shims; nothing C++ crosses it
//   GLTFKit                      GLB container, glTF document, SceneKit scene builder, SceneBounds
//   GLTFViewer                   SwiftUI model viewer (SCNView, framing camera, axis gizmo)
//
// No `unsafeFlags` anywhere: SwiftPM refuses a package that uses them as a versioned
// dependency. Upstream warnings are silenced with SE-0480 warning-control settings instead.

/// Upstream warnings on sources this package deliberately does not patch. Hundreds of them
/// would bury any warning that is ours.
let upstreamQuiet: [CXXSetting] = [
    "unused-parameter", "unused-variable", "unused-function", "sign-compare",
    "deprecated-declarations", "deprecated-copy", "ignored-qualifiers",
    "unused-local-typedef", "unused-but-set-variable", "implicit-const-int-float-conversion",
    "nontrivial-memcall", "shorten-64-to-32",
].map { .disableWarning($0) }

let package = Package(
    name: "GLTFKit",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "GLTFKit", targets: ["GLTFKit"]),
        .library(name: "GLTFViewer", targets: ["GLTFViewer"]),
        .library(name: "GLTFCodecs", targets: ["GLTFCodecs"]),
    ],
    targets: [
        // Google Draco, decoder half only (KHR_draco_mesh_compression).
        .target(
            name: "CDraco",
            exclude: ["vendor/LICENSE"],
            publicHeadersPath: "include",
            cxxSettings: [
                // Draco's own includes are rooted at the dir ABOVE `draco/`, and
                // draco_features.h is hand-written in gen/ because it is normally emitted by
                // Draco's CMake (which this build does not run).
                .headerSearchPath("vendor"),
                .headerSearchPath("vendor/gen"),
            ] + upstreamQuiet),

        // meshoptimizer, decoder half only (EXT_meshopt_compression).
        .target(
            name: "CMeshopt",
            exclude: ["vendor/NOTICE"],
            publicHeadersPath: "include",
            cxxSettings: [.headerSearchPath("vendor")] + upstreamQuiet),

        // Binomial Basis Universal, transcoder half only (KHR_texture_basisu).
        .target(
            name: "CBasisu",
            exclude: ["vendor/LICENSE", "vendor/zstd/LICENSE"],
            publicHeadersPath: "include",
            cxxSettings: [
                .headerSearchPath("vendor"),
                // Transcode targets never asked for. Each drags in its own lookup tables (the
                // `.inc` files dominate this target), and the shim only requests RGBA32.
                // Measured on an arm64 Release link map: 281 KB → 134 KB. A broken transcode
                // still produces AN image, so check the colours, not just that tests pass.
                //
                // KTX2 Zstd supercompression is deliberately KEPT (~33 KB): it is what stands
                // between this package and every UASTC file failing.
                // Apple clang reports __GNUC__ 4, which sends upstream to the deprecated
                // `__has_trivial_copy`; Scripts/vendor-patches/basisu.patch honours this instead.
                .define("BASISU_HAVE_STD_TRIVIALLY_COPYABLE"),
                .define("BASISD_SUPPORT_ASTC", to: "0"),
                .define("BASISD_SUPPORT_ATC", to: "0"),
                .define("BASISD_SUPPORT_FXT1", to: "0"),
                .define("BASISD_SUPPORT_PVRTC1", to: "0"),
                .define("BASISD_SUPPORT_PVRTC2", to: "0"),
                .define("BASISD_SUPPORT_BC7_MODE5", to: "0"),
                .define("BASISD_SUPPORT_DXT1", to: "0"),
                .define("BASISD_SUPPORT_DXT5A", to: "0"),
                .define("BASISD_SUPPORT_ETC2_EAC_A8", to: "0"),
                .define("BASISD_SUPPORT_ETC2_EAC_RG11", to: "0"),
            ] + upstreamQuiet),

        // Safe Swift surface over the C shims.
        .target(
            name: "GLTFCodecs",
            dependencies: ["CDraco", "CMeshopt", "CBasisu"]),

        // Foundation + SceneKit + ImageIO only: no SwiftUI/UIKit/AppKit, so the loader runs
        // anywhere SceneKit does, including headless tests.
        .target(
            name: "GLTFKit",
            dependencies: ["GLTFCodecs"]),

        .target(
            name: "GLTFViewer",
            dependencies: ["GLTFKit"]),

        .testTarget(
            name: "GLTFKitTests",
            dependencies: ["GLTFKit", "GLTFCodecs", "GLTFViewer"],
            resources: [.copy("Fixtures")]),
    ],
    cxxLanguageStandard: .cxx17)
