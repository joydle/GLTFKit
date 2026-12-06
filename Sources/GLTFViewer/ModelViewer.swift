import GLTFKit
import SceneKit
import SwiftUI

/// A glTF/GLB model on an interactive 3D stage.
///
/// ```swift
/// ModelViewer(url: Bundle.main.url(forResource: "robot", withExtension: "glb")!)
/// ```
///
/// The bytes are parsed by `GLTFSceneLoader` (Draco, meshopt, KTX2/Basis, WebP, skins and
/// clips all decode natively) and staged by `ModelStage`. Drag to orbit, pinch or scroll to
/// zoom; double-click or double-tap, the Reset button or ⌘0 frames the model again; the axis
/// gizmo looks from any side. A model the loader cannot read shows the `GLTFError`'s message.
public struct ModelViewer: View {
    private let load: @Sendable () async throws -> Data
    private let style: ModelViewerStyle

    @State private var scene: SCNScene?
    @State private var camera: ModelStageCamera?
    @State private var failureMessage: String?

    /// Show a model whose bytes come from `load` (a download, a file, a cache).
    public init(style: ModelViewerStyle = .dark, load: @escaping @Sendable () async throws -> Data) {
        self.load = load
        self.style = style
    }

    /// Show the GLB at a file URL.
    public init(url: URL, style: ModelViewerStyle = .dark) {
        self.init(style: style) { try Data(contentsOf: url) }
    }

    /// Show GLB bytes already in memory.
    public init(data: Data, style: ModelViewerStyle = .dark) {
        self.init(style: style) { data }
    }

    public var body: some View {
        ZStack {
            Color(cgColor: style.ground).ignoresSafeArea()
            if let scene, let camera {
                ModelSceneView(scene: scene, camera: camera)
                    .ignoresSafeArea()
                    // Orbit has no limits, so without a way back you either drag until it
                    // looks right or close and reopen.
                    .onTapGesture(count: 2) { camera.reset() }
            } else if let failureMessage {
                ContentUnavailableView {
                    Label("Can't show this model", systemImage: "cube.transparent")
                } description: {
                    Text(failureMessage)
                }
            } else {
                ProgressView()
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let camera {
                VStack(alignment: .trailing, spacing: 10) {
                    Button { camera.reset() } label: {
                        Label("Reset View", systemImage: "scope")
                            .labelStyle(.iconOnly)
                            .font(.body.weight(.medium))
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .keyboardShortcut("0", modifiers: .command)
                    .help("Frame the model again (⌘0)")
                    if style.showsAxisGizmo { AxisGizmo(camera: camera) }
                }
                .padding(16)
            }
        }
        // Controls and messages drawn on the stage take the stage's appearance, whatever the
        // app's: a light-mode label on the dark studio would be unreadable.
        .environment(\.colorScheme, style.isDark ? .dark : .light)
        .task { await loadModel() }
    }

    private func loadModel() async {
        do {
            let data = try await load()
            // SCNScene isn't Sendable, so the scene is built here, on the actor that shows it.
            let loaded = try GLTFSceneLoader.makeScene(fromGLB: data)
            camera = ModelStage.stage(loaded, style: style)
            scene = loaded
        } catch let error as GLTFError {
            failureMessage = error.userMessage
        } catch {
            failureMessage = "Couldn't load this model."
        }
    }
}
