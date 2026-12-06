import Foundation
import SceneKit
import Testing
import GLTFKit

/// Your own models as a regression gate: point `GLTFKIT_CORPUS` at a directory of `.glb` files
/// and every one must build a scene with geometry and real texture images.
///
///     GLTFKIT_CORPUS=~/models swift test --filter Corpus
///
/// Skipped when the variable is unset, so a fresh clone and CI stay green. Real files catch what
/// the sample models cannot: the three gaps this package closed (Draco geometry, meshopt views,
/// the compressed-texture image index) left 324 of 370 real-world models unrenderable, and each
/// failed QUIETLY.
@Suite("Corpus", .enabled(if: ProcessInfo.processInfo.environment["GLTFKIT_CORPUS"] != nil))
struct CorpusTests {
    static var files: [URL] {
        guard let path = ProcessInfo.processInfo.environment["GLTFKIT_CORPUS"] else { return [] }
        let directory = URL(filePath: (path as NSString).expandingTildeInPath)
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)) ?? []
        return contents.filter { $0.pathExtension.lowercased() == "glb" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    @Test func corpusIsNotEmpty() { #expect(!Self.files.isEmpty, "no .glb files in GLTFKIT_CORPUS") }

    @Test(arguments: files)
    func modelRenders(_ url: URL) throws {
        let data = try Data(contentsOf: url)
        let scene = try GLTFSceneLoader.makeScene(fromGLB: data)
        #expect(scene.vertexCount > 0, "\(url.lastPathComponent) built an empty scene")

        let (json, _) = try GLBContainer.parse(data)
        let document = try JSONDecoder().decode(GLTFDocument.self, from: json)
        if let textures = document.textures, !textures.isEmpty {
            #expect(!scene.materialsWithImages.isEmpty,
                    "\(url.lastPathComponent) declares \(textures.count) textures but decoded none")
        }
        if let skins = document.skins, !skins.isEmpty {
            var skinners = 0
            scene.rootNode.enumerateHierarchy { node, _ in if node.skinner != nil { skinners += 1 } }
            #expect(skinners > 0, "\(url.lastPathComponent) is skinned but bound no skinner")
        }
    }
}
