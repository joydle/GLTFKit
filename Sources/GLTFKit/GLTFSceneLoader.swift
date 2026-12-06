import Foundation
import SceneKit

/// Public entry point: turn `.glb` bytes into a renderable `SCNScene`.
///
/// The whole pipeline is synchronous and pure (no I/O) — the caller supplies the bytes. SceneKit
/// objects aren't `Sendable`, so invoke this on the actor that will present the scene (the viewer's
/// `@MainActor` `.task`); for a single prop or character, parsing on-actor is fine.
public enum GLTFSceneLoader {
    /// Parse GLB bytes → `SCNScene`. Throws `GLTFError` on malformed input or an unsupported feature.
    public static func makeScene(fromGLB data: Data) throws -> SCNScene {
        let (json, binary) = try GLBContainer.parse(data)
        let document = try decodeDocument(json)
        let builder = try SceneBuilder(document: document, binaryChunk: binary)
        return try builder.build()
    }

    private static func decodeDocument(_ json: Data) throws -> GLTFDocument {
        do {
            return try JSONDecoder().decode(GLTFDocument.self, from: json)
        } catch {
            throw GLTFError.malformedJSON(String(describing: error))
        }
    }
}
