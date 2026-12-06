import CoreGraphics
import Foundation
import SceneKit
import Testing
import GLTFCodecs
@testable import GLTFKit

/// Textures: the image index, the compressed formats, and that what reaches SceneKit is a real
/// `CGImage` (never just "non-nil": a failed decode falls back to a flat colour, which is).
@Suite("Textures")
struct TextureTests {
    // MARK: Texture.imageSource, not Texture.source

    /// `EXT_texture_webp` / `KHR_texture_basisu` put the image index under the extension and
    /// routinely omit plain `source`. Reading `source` alone once dropped the texture on 307 of
    /// 370 real models, silently.
    @Test func imageIndexComesFromTheExtensionWhenSourceIsAbsent() throws {
        let json = #"{"extensions":{"EXT_texture_webp":{"source":7}}}"#
        let texture = try JSONDecoder().decode(GLTFDocument.Texture.self, from: Data(json.utf8))
        #expect(texture.source == nil)
        #expect(texture.imageSource == 7)
    }

    @Test func basisuExtensionNamesTheImageToo() throws {
        let json = #"{"extensions":{"KHR_texture_basisu":{"source":3}}}"#
        let texture = try JSONDecoder().decode(GLTFDocument.Texture.self, from: Data(json.utf8))
        #expect(texture.imageSource == 3)
    }

    /// Plain `source` is the spec's uncompressed fallback and wins when both are present.
    @Test func plainSourceWinsOverTheExtension() throws {
        let json = #"{"source":2,"extensions":{"KHR_texture_basisu":{"source":9}}}"#
        let texture = try JSONDecoder().decode(GLTFDocument.Texture.self, from: Data(json.utf8))
        #expect(texture.imageSource == 2)
    }

    /// The real file: gltf-transform's WebP output has NO plain `source`.
    @Test func webpTextureWithoutSourceDecodesToACGImage() throws {
        let (document, _, _) = try Fixture.shapesWebP.parts()
        let texture = try #require(document.textures?.first)
        #expect(texture.source == nil, "the fixture must exercise the extension path")
        #expect(texture.imageSource != nil)

        let crate = try #require(try Fixture.shapesWebP.scene().node(named: "Crate"))
        #expect(crate.geometry?.firstMaterial?.diffuse.contents.isCGImage == true)
    }

    // MARK: KTX2 / Basis Universal

    @Test func ktx2IsSniffedByMagicNotMimeType() {
        var ktx2 = Data(BasisTranscoder.ktx2Magic)
        ktx2.append(contentsOf: [0, 0, 0, 0])
        #expect(BasisTranscoder.isKTX2(ktx2))
        #expect(!BasisTranscoder.isKTX2(Data([0x89, 0x50, 0x4E, 0x47])))   // PNG
        #expect(!BasisTranscoder.isKTX2(Data()))
    }

    @Test func ktx2TextureDecodesToACGImage() throws {
        let crate = try #require(try Fixture.shapesKTX2.scene().node(named: "Crate"))
        #expect(crate.geometry?.firstMaterial?.diffuse.contents.isCGImage == true)
    }

    /// A broken transcode still produces AN image, so compare colours with the PNG original:
    /// the tiles must still be the tiles.
    @Test func ktx2TranscodeKeepsTheColours() throws {
        func crateImage(_ fixture: Fixture) throws -> CGImage {
            let crate = try #require(try fixture.scene().node(named: "Crate"))
            let contents = try #require(crate.geometry?.firstMaterial?.diffuse.contents)
            #expect(CFGetTypeID(contents as CFTypeRef) == CGImage.typeID)
            return contents as! CGImage   // swiftlint:disable:this force_cast
        }
        let png = try crateImage(.shapes).averageColor
        let ktx2 = try crateImage(.shapesKTX2).averageColor
        let webp = try crateImage(.shapesWebP).averageColor
        for channel in 0..<3 {
            #expect(abs(png[channel] - ktx2[channel]) < 0.06, "KTX2 \(ktx2) vs PNG \(png)")
            #expect(abs(png[channel] - webp[channel]) < 0.04, "WebP \(webp) vs PNG \(png)")
        }
        #expect(png.max() - png.min() > 0.1, "the tiles are coloured, not grey")
    }

    @Test func garbageKTX2Throws() {
        var bytes = Data(BasisTranscoder.ktx2Magic)
        bytes.append(Data(repeating: 0xFF, count: 64))
        #expect(throws: BasisError.self) { try BasisTranscoder.decodeKTX2(bytes) }
    }

    // MARK: Samplers

    /// glTF's default wrap is REPEAT; SceneKit's is clamp, which tears tiled UVs.
    @Test func samplerWrapIsRepeat() throws {
        let crate = try #require(try Fixture.shapes.scene().node(named: "Crate"))
        let diffuse = try #require(crate.geometry?.firstMaterial?.diffuse)
        #expect(diffuse.wrapS == .repeat)
        #expect(diffuse.wrapT == .repeat)
    }
}
