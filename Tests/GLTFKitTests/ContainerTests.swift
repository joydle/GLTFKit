import Foundation
import SceneKit
import Testing
import GLTFKit

/// The GLB container and the whole pipeline on a hand-built triangle: no file on disk, so a
/// failure here is the parser's, not a fixture's.
@Suite("GLB container and scene build")
struct ContainerTests {
    @Test func splitsJSONAndBIN() throws {
        let (json, binary) = try GLBContainer.parse(GLBWriter.triangle())
        #expect(!json.isEmpty)
        #expect(binary?.count == 44, "36 position bytes + 6 index bytes, padded to 4")
        let document = try JSONDecoder().decode(GLTFDocument.self, from: json)
        #expect(document.meshes?.count == 1)
        #expect(document.accessors?.count == 2)
    }

    @Test func rejectsBadMagic() {
        var bytes = GLBWriter.triangle()
        bytes[0] = 0
        #expect(throws: GLTFError.badMagic) { try GLBContainer.parse(bytes) }
    }

    @Test func rejectsTruncatedInput() {
        #expect {
            try GLBContainer.parse(Data([0x67, 0x6C, 0x54]))
        } throws: { error in
            if case .malformedContainer = error as? GLTFError { return true }
            return false
        }
    }

    @Test func rejectsAChunkThatOverrunsTheFile() {
        var bytes = GLBWriter.triangle()
        bytes.replaceSubrange(12..<16, with: GLBWriter.le(UInt32.max / 2))   // JSON length
        #expect(throws: GLTFError.self) { try GLBContainer.parse(bytes) }
    }

    @Test func buildsTriangleGeometry() throws {
        let scene = try GLTFSceneLoader.makeScene(fromGLB: GLBWriter.triangle())
        #expect(scene.rootNode.childNodes.count == 1)
        let geometry = try #require(scene.rootNode.childNodes.first?.geometry)

        let vertices = try #require(geometry.sources(for: .vertex).first)
        #expect(vertices.vectorCount == 3)
        #expect(vertices.componentsPerVector == 3)
        let positions = vertices.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        #expect(Array(positions.prefix(9)) == [0, 0, 0, 1, 0, 0, 0, 1, 0])

        let element = try #require(geometry.elements.first)
        #expect(element.primitiveCount == 1)
        #expect(element.primitiveType == .triangles)
        #expect(geometry.materials.first?.lightingModel == .physicallyBased)
    }

    /// A skinned node may legitimately hold an unskinned primitive; refusing the document over
    /// it would lose every other mesh in the file.
    @Test func skinWithoutBoneAttributesStillRenders() throws {
        let glb = GLBWriter.triangle(extraJSON: "\"skins\":[{\"joints\":[0]}],")
        let node = try #require(try GLTFSceneLoader.makeScene(fromGLB: glb).rootNode.childNodes.first)
        #expect(node.geometry != nil)
        #expect(node.skinner == nil)
    }

    /// Out of scope, and it must say so rather than render silently wrong.
    @Test func morphTargetsThrow() {
        let glb = GLBWriter.triangle(primitiveExtra: ",\"targets\":[{\"POSITION\":0}]")
        #expect(throws: GLTFError.unsupportedFeature("morph targets")) {
            try GLTFSceneLoader.makeScene(fromGLB: glb)
        }
    }

    @Test func errorsHaveAUserFacingSentence() {
        #expect(GLTFError.unsupportedFeature("morph targets").userMessage
                == "This model uses morph targets, which isn't supported yet.")
        #expect(GLTFError.badMagic.userMessage == "This file isn't a readable 3D model.")
    }
}
