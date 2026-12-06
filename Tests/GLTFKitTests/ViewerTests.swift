import CoreGraphics
import Foundation
import Metal
import SceneKit
import Testing
import simd
import GLTFKit
@testable import GLTFViewer

@Suite("Viewer")
@MainActor
struct ViewerTests {
    @Test func stageAddsAFloorAndAFramingCamera() throws {
        let scene = try Fixture.shapes.scene()
        let framing = try #require(SceneBounds.framing(of: scene.rootNode))
        let camera = ModelStage.stage(scene)

        #expect(camera.node.camera != nil)
        #expect(camera.node.parent === scene.rootNode)
        #expect(simd_distance(camera.target, (framing.min + framing.max) / 2) < 0.001)
        let floor = try #require(scene.node(named: "GLTFViewer.floor"))
        #expect(abs(floor.simdPosition.y - framing.min.y) < 0.001, "the floor is at the model's base")
        #expect(scene.background.contents != nil)
        #expect(scene.lightingEnvironment.contents != nil)

        // The camera looks AT the model.
        let toTarget = simd_normalize(camera.target - camera.node.simdWorldPosition)
        #expect(simd_dot(toTarget, camera.node.simdWorldFront) > 0.999)
    }

    /// The rig's camera is framed on the 2 m tentacle, not the 200-unit bind-pose box: a
    /// camera sized for 200 would stand ~100x too far away.
    @Test func rigCameraStandsAtAHumanDistance() throws {
        let scene = try Fixture.rigMeshopt.scene()
        let camera = ModelStage.stage(scene)
        let distance = simd_distance(camera.node.simdWorldPosition, camera.target)
        #expect(distance > 1 && distance < 6, "camera \(distance) m away")
    }

    @Test func floorIsOptional() throws {
        let scene = try Fixture.shapes.scene()
        var style = ModelViewerStyle.light
        style.showsFloor = false
        ModelStage.stage(scene, style: style)
        #expect(scene.node(named: "GLTFViewer.floor") == nil)
    }

    @Test func fieldOfViewSpansTheNarrowerAxis() {
        let camera = SCNCamera()
        ModelStage.fit(camera, to: CGSize(width: 1200, height: 700))
        #expect(camera.projectionDirection == .vertical)
        ModelStage.fit(camera, to: CGSize(width: 390, height: 844))
        #expect(camera.projectionDirection == .horizontal)
    }

    @Test func resetReturnsToTheFraming() throws {
        let camera = ModelStage.stage(try Fixture.shapes.scene())
        let home = camera.node.simdTransform
        camera.look(from: SIMD3(0, 1, 0))
        camera.node.simdTransform = camera.node.simdTransform   // settle the transaction
        camera.reset()
        #expect(simd_distance(camera.node.simdPosition, SIMD3(home.columns.3.x, home.columns.3.y, home.columns.3.z)) < 0.001)
    }

    @Test func gizmoDrawsNearEndsLast() {
        let ends = AxisGizmo.ends(seenFrom: simd_quatf(angle: 0, axis: SIMD3(0, 1, 0)))
        #expect(ends.count == 6)
        #expect(ends.last?.id == "+Z", "looking down -Z, the +Z end is nearest")
        #expect(zip(ends, ends.dropFirst()).allSatisfy { $0.depth <= $1.depth })
    }

    /// The offscreen renderer draws the model, not just the backdrop.
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
    func snapshotDrawsTheModel() throws {
        let image = try #require(try ModelSnapshot.image(glb: Fixture.shapes.data(),
                                                         size: CGSize(width: 160, height: 120), scale: 1))
        #expect(image.width == 160)
        #expect(image.height == 120)
        let empty = try #require(ModelSnapshot.image(of: emptyStage(), camera: emptyCamera,
                                                     size: CGSize(width: 160, height: 120), scale: 1))
        let difference = simd_length(image.averageColor - empty.averageColor)
        #expect(difference > 0.02, "the model changed the picture by \(difference)")
    }

    private let emptyCamera: SCNNode = {
        let node = SCNNode()
        node.camera = SCNCamera()
        node.simdPosition = SIMD3(0, 0.5, 4)
        return node
    }()

    private func emptyStage() -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = ModelStage.backdrop(.dark)
        scene.rootNode.addChildNode(emptyCamera)
        return scene
    }
}
