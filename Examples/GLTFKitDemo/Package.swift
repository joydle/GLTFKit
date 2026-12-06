// swift-tools-version:6.2
import PackageDescription

// The GLTFKit demo: ONE model-browser app for iOS and macOS on shared SwiftUI code. Run it with
// `swift run gltfkit-demo` on a Mac, or as a multiplatform Xcode app from `project.yml` (XcodeGen).
// `swift run render-screenshots` renders the README's pictures.
let package = Package(
    name: "GLTFKitDemo",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "DemoUI", targets: ["DemoUI"])],
    dependencies: [.package(path: "../..")],
    targets: [
        // The browser's views, shared by the Mac executable and the iOS app.
        .target(
            name: "DemoUI",
            dependencies: [
                .product(name: "GLTFKit", package: "GLTFKit"),
                .product(name: "GLTFViewer", package: "GLTFKit"),
            ]),
        // Named apart from the Xcode app target, so its scheme stays the app's.
        .executableTarget(name: "gltfkit-demo", dependencies: ["DemoUI"], path: "Sources/GLTFKitDemo"),
        .executableTarget(
            name: "render-screenshots",
            dependencies: [
                "DemoUI",
                .product(name: "GLTFViewer", package: "GLTFKit"),
            ]),
    ])
