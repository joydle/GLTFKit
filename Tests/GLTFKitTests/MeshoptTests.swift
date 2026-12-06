import Foundation
import SceneKit
import Testing
import GLTFCodecs
@testable import GLTFKit

/// `EXT_meshopt_compression` sits on a BUFFER VIEW: its own `buffer`/`byteOffset` point into an
/// empty fallback buffer, and the real bytes are a decode. Every reader (accessors, images,
/// Draco payloads) must get a view's bytes from `BufferStore.viewData(at:)`.
@Suite("meshopt")
struct MeshoptTests {
    private func compressedViews(_ document: GLTFDocument) -> [(Int, GLTFDocument.MeshoptCompression)] {
        (document.bufferViews ?? []).enumerated().compactMap { index, view in
            view.extensions?.EXT_meshopt_compression.map { (index, $0) }
        }
    }

    @Test func viewDataInflatesACompressedView() throws {
        let (document, _, binary) = try Fixture.shapesMeshopt.parts()
        let store = try BufferStore(document: document, binaryChunk: binary)
        let views = compressedViews(document)
        #expect(!views.isEmpty)

        for (index, meshopt) in views {
            let view = try #require(document.bufferViews?[index])
            let bytes = try store.viewData(at: index)
            #expect(bytes.count == meshopt.count * meshopt.byteStride)
            // The view's OWN slot is in the fallback buffer: all zeros. Slicing it, as a
            // plain view is sliced, would read zeros as geometry.
            let fallback = try store.data(at: view.buffer)
            #expect(document.buffers?[view.buffer].isMeshoptFallback == true)
            let slot = fallback.subdata(in: view.offset ..< view.offset + view.byteLength)
            #expect(slot.allSatisfy { $0 == 0 })
            #expect(bytes.contains { $0 != 0 }, "bufferView \(index) decoded to zeros")
        }
    }

    /// Positions decoded through the store land where the plain file puts them. The meshopt
    /// file is also quantized (KHR_mesh_quantization), so this covers normalized int16 reads
    /// and the dequantizing node transforms too.
    @Test func meshoptSceneMatchesThePlainOne() throws {
        let plain = try #require(SceneBounds.world(of: Fixture.shapes.scene().rootNode))
        let packed = try #require(SceneBounds.world(of: Fixture.shapesMeshopt.scene().rootNode))
        #expect(simd_distance(plain.min, packed.min) < 0.01)
        #expect(simd_distance(plain.max, packed.max) < 0.01)
        #expect(try Fixture.shapesMeshopt.scene().materialsWithImages.count == 1)
    }

    /// An unknown filter is a real gap: treating it as NONE decodes to plausible garbage.
    @Test func unknownFilterIsRefused() throws {
        let glb = try Fixture.shapesMeshopt.patched { json in
            guard var views = json["bufferViews"] as? [[String: Any]] else { return }
            for i in views.indices {
                guard var ext = views[i]["extensions"] as? [String: Any],
                      var meshopt = ext["EXT_meshopt_compression"] as? [String: Any],
                      meshopt["mode"] as? String == "ATTRIBUTES" else { continue }
                meshopt["filter"] = "SPIRAL"
                ext["EXT_meshopt_compression"] = meshopt
                views[i]["extensions"] = ext
                break
            }
            json["bufferViews"] = views
        }
        #expect(throws: GLTFError.unsupportedFeature("meshopt filter SPIRAL")) {
            try GLTFSceneLoader.makeScene(fromGLB: glb)
        }
    }

    @Test func garbageIsADecodeFailure() {
        #expect(throws: MeshoptError.self) {
            try MeshoptDecoder.decode(Data(repeating: 0x5A, count: 32), count: 16, stride: 12,
                                      mode: .attributes, filter: .none)
        }
    }
}
