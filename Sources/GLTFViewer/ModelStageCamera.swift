import SceneKit
import simd

/// The stage's camera and the moves its controls make.
///
/// SceneKit's camera controller turns this node (`ModelSceneView` hands it over with the free
/// camera swap off), so a move here is a move of what is on screen.
@MainActor
public final class ModelStageCamera {
    /// The camera node `ModelStage` framed.
    public let node: SCNNode
    /// The point the camera orbits and looks at: the framed model's centre.
    public let target: SIMD3<Float>
    private let home: simd_float4x4
    private let homeFieldOfView: CGFloat
    /// The view drawing through this camera, so a move can stop its inertia first.
    weak var view: SCNView?

    public init(node: SCNNode, target: SIMD3<Float>) {
        self.node = node
        self.target = target
        self.home = node.simdTransform
        self.homeFieldOfView = node.camera?.fieldOfView ?? ModelStage.fieldOfView
    }

    /// Back to the framing `ModelStage` chose, at its field of view (a zoom narrows it).
    public func reset() { move(to: home, fieldOfView: homeFieldOfView) }

    /// Look at the model along an axis, as an editor gizmo's click does, keeping the current
    /// distance so a zoom survives the turn. Seen from above or below, the model's front is at
    /// the bottom of the view.
    public func look(from axis: SIMD3<Float>) {
        let distance = simd_distance(node.simdWorldPosition, target)
        let up: SIMD3<Float> = abs(axis.y) > 0.5 ? SIMD3(0, 0, axis.y > 0 ? -1 : 1) : SIMD3(0, 1, 0)
        let probe = SCNNode()
        probe.simdPosition = target + simd_normalize(axis) * distance
        probe.simdLook(at: target, up: up, localFront: SCNNode.simdLocalFront)
        move(to: probe.simdTransform, fieldOfView: nil)
    }

    private func move(to transform: simd_float4x4, fieldOfView: CGFloat?) {
        view?.defaultCameraController.stopInertia()
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.35
        node.simdTransform = transform
        if let fieldOfView { node.camera?.fieldOfView = fieldOfView }
        SCNTransaction.commit()
    }
}
