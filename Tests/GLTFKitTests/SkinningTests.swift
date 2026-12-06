import Foundation
import SceneKit
import Testing
import simd
import GLTFKit

/// Skins, clips, and `SceneBounds`: a skinned mesh is framed where its BONES draw it.
@Suite("Skinning and bounds")
@MainActor
struct SkinningTests {
    // MARK: Synthetic

    /// Each vertex through its own bones, weighted. A quantized rig carries its scale in the
    /// bones (the bind-pose box is a hundredth of the drawn mesh), and a vertex shared by two
    /// bones lands between them.
    @Test func skinnedMeshIsBoundedWhereItsBonesDrawIt() throws {
        // A triangle: (-1,0,0) on the left bone, (1,0,0) on the right, (0,1,0) half on each.
        let positions: [Float] = [-1, 0, 0, 1, 0, 0, 0, 1, 0]
        let joints: [UInt16] = [0, 0, 1, 1, 0, 1]
        let weights: [Float] = [1, 0, 1, 0, 0.5, 0.5]

        let vertices = SCNGeometrySource(data: bytes(positions), semantic: .vertex, vectorCount: 3,
                                         usesFloatComponents: true, componentsPerVector: 3,
                                         bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let geometry = SCNGeometry(sources: [vertices],
                                   elements: [SCNGeometryElement(indices: [UInt16(0), 1, 2], primitiveType: .triangles)])
        let jointSource = SCNGeometrySource(data: bytes(joints), semantic: .boneIndices, vectorCount: 3,
                                            usesFloatComponents: false, componentsPerVector: 2,
                                            bytesPerComponent: 2, dataOffset: 0, dataStride: 4)
        let weightSource = SCNGeometrySource(data: bytes(weights), semantic: .boneWeights, vectorCount: 3,
                                             usesFloatComponents: true, componentsPerVector: 2,
                                             bytesPerComponent: 4, dataOffset: 0, dataStride: 8)

        // The rig's scale lives in the bones: ×100, and the two bones 400 apart.
        let root = SCNNode(), left = SCNNode(), right = SCNNode()
        left.simdScale = SIMD3(repeating: 100); left.simdPosition = SIMD3(-200, 0, 0)
        right.simdScale = SIMD3(repeating: 100); right.simdPosition = SIMD3(200, 0, 0)
        root.addChildNode(left); root.addChildNode(right)
        let identity = NSValue(scnMatrix4: SCNMatrix4Identity)
        let mesh = SCNNode(geometry: geometry)
        mesh.skinner = SCNSkinner(baseGeometry: geometry, bones: [left, right],
                                  boneInverseBindTransforms: [identity, identity],
                                  boneWeights: weightSource, boneIndices: jointSource)
        root.addChildNode(mesh)

        let bounds = try #require(SceneBounds.world(of: root))
        // Left: -1 × 100 - 200. Right: 1 × 100 + 200. Top: the mean of (-200, 100, 0) and
        // (200, 100, 0). The box pushed through every bone would put y = 100 at x = ±300; the
        // bind-pose box says ±1.
        #expect(abs(bounds.min.x - -300) < 0.001)
        #expect(abs(bounds.max.x - 300) < 0.001)
        #expect(abs(bounds.min.y) < 0.001)
        #expect(abs(bounds.max.y - 100) < 0.001)
    }

    @Test func plainNodeIsItsBoxInTheWorld() throws {
        let root = SCNNode()
        let box = SCNNode(geometry: SCNBox(width: 2, height: 4, length: 2, chamferRadius: 0))
        box.simdPosition = SIMD3(10, 2, 0)
        root.addChildNode(box)

        let bounds = try #require(SceneBounds.world(of: root))
        #expect(abs(bounds.min.x - 9) < 0.001)
        #expect(abs(bounds.max.y - 4) < 0.001)
        #expect(SceneBounds.world(of: SCNNode()) == nil)
    }

    /// A body of 1,000 vertices in a unit cube and five a hundred units off, a rig's leftover
    /// at its IK target. The exact extent reaches them; the framing does not.
    @Test func framingSetsAStraySliverAside() throws {
        var coords: [Float] = []
        for i in 0..<1000 {
            coords += [Float(i) / 999, Float((i * 7) % 1000) / 999, Float((i * 13) % 1000) / 999]
        }
        for _ in 0..<5 { coords += [100, 0.5, 0.5] }
        let count = coords.count / 3
        let source = SCNGeometrySource(data: bytes(coords), semantic: .vertex, vectorCount: count,
                                       usesFloatComponents: true, componentsPerVector: 3,
                                       bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
        let points = SCNGeometryElement(indices: Array(0..<UInt32(count)), primitiveType: .point)
        let root = SCNNode()
        root.addChildNode(SCNNode(geometry: SCNGeometry(sources: [source], elements: [points])))

        let exact = try #require(SceneBounds.world(of: root))
        let framed = try #require(SceneBounds.framing(of: root))
        #expect(abs(exact.max.x - 100) < 0.001)
        #expect(abs(framed.max.x - 1) < 0.01)
        #expect(abs(framed.min.x) < 0.01)
    }

    // MARK: The rig fixture

    /// rig.glb stores centimetres and its inverse bind matrices scale to metres: the geometry's
    /// own box is 200 units tall, the drawn tentacle 2 m. Framing must say 2.
    @Test(arguments: [Fixture.rig, .rigDraco, .rigMeshopt])
    func rigIsFramedThroughItsBones(_ fixture: Fixture) throws {
        let scene = try fixture.scene()
        let tentacle = try #require(scene.node(named: "Tentacle"))
        #expect(tentacle.skinner != nil)

        let bounds = try #require(SceneBounds.world(of: scene.rootNode))
        let height = bounds.max.y - bounds.min.y
        #expect(abs(height - 2) < 0.02, "drawn height \(height) m")
        #expect(abs(bounds.min.y) < 0.02)
        #expect(bounds.max.x - bounds.min.x < 0.4, "width \(bounds.max.x - bounds.min.x)")

        if fixture == .rig {   // the stored geometry really is in centimetres
            let box = try #require(tentacle.geometry?.boundingBox)
            #expect(Float(box.max.y - box.min.y) > 150)
        }
    }

    /// Clips on one rig drive the same bones and the last one added wins each key path, so
    /// exactly ONE clip is attached: the idle one when the file has it, though it is listed
    /// second.
    @Test(arguments: [Fixture.rig, .rigDraco, .rigMeshopt])
    func idleClipIsTheOneThatLoops(_ fixture: Fixture) throws {
        let scene = try fixture.scene()
        var keys: [String] = []
        scene.rootNode.enumerateHierarchy { node, _ in keys += node.animationKeys }
        #expect(!keys.isEmpty)
        #expect(keys.allSatisfy { $0.hasPrefix("Idle-") }, "\(keys)")
        #expect(keys.count == 4, "one rotation channel per joint")
    }

    private func bytes<T>(_ values: [T]) -> Data { values.withUnsafeBufferPointer { Data(buffer: $0) } }
}
