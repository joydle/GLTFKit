import SceneKit
import SwiftUI

/// SceneKit's own `SCNView`, wrapped for SwiftUI so its camera control can be configured.
///
/// SwiftUI's `SceneView` swaps in a free camera on the first drag (`autoSwitchToFreeCamera`);
/// after that the scene is drawn through a camera nobody holds, and a "reset view" writes the
/// framed camera's transform to a node nothing is looking through. Here the controller turns
/// OUR camera, turntable-style, about the model's centre.
public struct ModelSceneView {
    let scene: SCNScene
    let camera: ModelStageCamera

    public init(scene: SCNScene, camera: ModelStageCamera) {
        self.scene = scene
        self.camera = camera
    }

    @MainActor
    func makeView() -> SCNView {
        let view = FramingSCNView(frame: .zero)
        view.scene = scene
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = true
        view.allowsCameraControl = true
        view.cameraControlConfiguration.autoSwitchToFreeCamera = false
        view.defaultCameraController.interactionMode = .orbitTurntable
        hand(camera, to: view)
        return view
    }

    @MainActor
    func update(_ view: SCNView) {
        if view.scene !== scene { view.scene = scene }
        if view.pointOfView !== camera.node { hand(camera, to: view) }
    }

    @MainActor
    private func hand(_ camera: ModelStageCamera, to view: SCNView) {
        view.pointOfView = camera.node
        view.defaultCameraController.target = SCNVector3(camera.target)
        camera.view = view
    }
}

#if os(macOS)
extension ModelSceneView: NSViewRepresentable {
    public func makeNSView(context: Context) -> SCNView { makeView() }
    public func updateNSView(_ view: SCNView, context: Context) { update(view) }
}
#else
extension ModelSceneView: UIViewRepresentable {
    public func makeUIView(context: Context) -> SCNView { makeView() }
    public func updateUIView(_ view: SCNView, context: Context) { update(view) }
}
#endif

/// Refits the camera's field of view to its own bounds on every layout, so the framing holds
/// through rotation, split view and window resizes. SwiftUI's geometry callbacks can run before
/// the model has loaded, which once left a portrait phone fitting the tall axis.
final class FramingSCNView: SCNView {
    #if os(macOS)
    override func layout() {
        super.layout()
        ModelStage.fit(pointOfView?.camera, to: bounds.size)
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        ModelStage.fit(pointOfView?.camera, to: bounds.size)
    }
    #endif

    override var pointOfView: SCNNode? {
        didSet { ModelStage.fit(pointOfView?.camera, to: bounds.size) }
    }
}
