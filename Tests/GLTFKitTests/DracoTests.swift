import Foundation
import SceneKit
import Testing
import GLTFCodecs
@testable import GLTFKit

/// `KHR_draco_mesh_compression`: every size comes from the decoder.
@Suite("Draco")
struct DracoTests {
    /// The Draco payload of the first primitive, sliced straight out of the BIN chunk.
    private func payload(_ fixture: Fixture) throws -> Data {
        let (document, _, binary) = try fixture.parts()
        let primitive = try #require(document.meshes?.first?.primitives.first)
        let draco = try #require(primitive.extensions?.KHR_draco_mesh_compression)
        let view = try #require(document.bufferViews?[draco.bufferView])
        let bin = try #require(binary)
        return bin.subdata(in: bin.startIndex + view.offset ..< bin.startIndex + view.offset + view.byteLength)
    }

    @Test func decoderReportsPointsAndFaces() throws {
        let mesh = try DracoDecoder.decode(payload(.shapesDraco))
        #expect(mesh.pointCount > 0)
        #expect(mesh.faceCount > 0)
        #expect(try mesh.indices().count == mesh.faceCount * 3)
    }

    /// Draco splits points whose attributes disagree across a seam, so its point count can
    /// exceed the sibling accessor's `count`. The loader must size geometry from the decoder.
    /// Here the accessors are made to LIE (count 3) and the mesh must come out whole anyway.
    @Test func geometrySizesComeFromTheDecoderNotTheAccessor() throws {
        let decoded = try DracoDecoder.decode(payload(.shapesDraco))
        let lying = try Fixture.shapesDraco.patched { json in
            guard var accessors = json["accessors"] as? [[String: Any]] else { return }
            for i in accessors.indices where accessors[i]["bufferView"] == nil {
                accessors[i]["count"] = 3   // Draco-backed accessors have no bufferView
            }
            json["accessors"] = accessors
        }
        let scene = try GLTFSceneLoader.makeScene(fromGLB: lying)
        let crate = try #require(scene.node(named: "Crate")?.geometry)
        let positions = try #require(crate.sources(for: .vertex).first)
        #expect(positions.vectorCount == decoded.pointCount)
        #expect(crate.elements.first?.primitiveCount == decoded.faceCount)
        for source in crate.sources {
            #expect(source.vectorCount == decoded.pointCount, "\(source.semantic.rawValue)")
        }
    }

    @Test func dracoSceneMatchesThePlainOne() throws {
        let plain = try #require(SceneBounds.world(of: Fixture.shapes.scene().rootNode))
        let draco = try #require(SceneBounds.world(of: Fixture.shapesDraco.scene().rootNode))
        #expect(simd_distance(plain.min, draco.min) < 0.01)
        #expect(simd_distance(plain.max, draco.max) < 0.01)
    }

    /// Skinning attributes ride inside the Draco payload too.
    @Test func skinnedDracoBindsASkinner() throws {
        let tentacle = try #require(try Fixture.rigDraco.scene().node(named: "Tentacle"))
        let skinner = try #require(tentacle.skinner)
        #expect(skinner.bones.count == 4)
        #expect(skinner.boneIndices.vectorCount == tentacle.geometry?.sources(for: .vertex).first?.vectorCount)
    }

    @Test func corruptPayloadIsADecodeFailureNotACrash() throws {
        #expect(throws: DracoError.self) { try DracoDecoder.decode(Data(repeating: 0xAB, count: 64)) }

        let corrupt = try Fixture.shapesDraco.patched { json in
            guard var views = json["bufferViews"] as? [[String: Any]] else { return }
            // Point the first Draco payload at the image bytes instead.
            let image = (json["images"] as? [[String: Any]])?.first?["bufferView"] as? Int ?? 0
            let meshes = json["meshes"] as? [[String: Any]]
            let primitive = (meshes?.first?["primitives"] as? [[String: Any]])?.first
            let draco = (primitive?["extensions"] as? [String: Any])?["KHR_draco_mesh_compression"]
            if let index = (draco as? [String: Any])?["bufferView"] as? Int {
                views[index] = views[image]
            }
            json["bufferViews"] = views
        }
        #expect {
            try GLTFSceneLoader.makeScene(fromGLB: corrupt)
        } throws: { error in
            if case .dracoDecodeFailed = error as? GLTFError { return true }
            return false
        }
    }
}
