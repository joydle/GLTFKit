import Foundation
import SceneKit
import Testing
import GLTFKit

/// Every sample model, every codec: it builds, it has geometry, and every texture it declares
/// decodes to a real `CGImage`.
@Suite("Fixture matrix")
struct FixtureMatrixTests {
    @Test(arguments: Fixture.allCases)
    func rendersWithGeometry(_ fixture: Fixture) throws {
        let scene = try fixture.scene()
        #expect(scene.vertexCount > 0)
        let expected = fixture.isRig ? ["Tentacle"] : ["Crate", "Gold", "Plastic", "Ring"]
        for name in expected { #expect(scene.node(named: name)?.geometry != nil, "\(name)") }
    }

    @Test(arguments: Fixture.allCases)
    func declaredTexturesDecodeToImages(_ fixture: Fixture) throws {
        let (document, _, _) = try fixture.parts()
        let declared = document.textures?.count ?? 0
        #expect(declared == 1)
        #expect(try fixture.scene().materialsWithImages.count >= declared)
    }

    @Test(arguments: Fixture.allCases)
    func usesTheCodecItsNameSays(_ fixture: Fixture) throws {
        let (_, json, _) = try fixture.parts()
        let used = json["extensionsUsed"] as? [String] ?? []
        let name = fixture.rawValue
        #expect(used.contains("KHR_draco_mesh_compression") == (name.contains("draco") || name.contains("ktx2")))
        #expect(used.contains("EXT_meshopt_compression") == name.contains("meshopt"))
        #expect(used.contains("EXT_texture_webp") == name.contains("webp"))
        #expect(used.contains("KHR_texture_basisu") == name.contains("ktx2"))
    }

    /// Materials keep their PBR values through every codec.
    @Test(arguments: [Fixture.shapes, .shapesDraco, .shapesMeshopt, .shapesKTX2])
    func goldIsMetal(_ fixture: Fixture) throws {
        let gold = try #require(try fixture.scene().node(named: "Gold")?.geometry?.firstMaterial)
        #expect(gold.lightingModel == .physicallyBased)
        #expect((gold.metalness.contents as? NSNumber)?.doubleValue == 1)
        #expect(abs(((gold.roughness.contents as? NSNumber)?.doubleValue ?? 0) - 0.25) < 0.001)
    }
}
