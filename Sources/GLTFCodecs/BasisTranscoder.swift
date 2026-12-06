import CBasisu
import CoreGraphics
import Foundation

/// Swift surface over the Basis Universal transcoder, for `KHR_texture_basisu` images.
///
/// These are KTX2 containers wrapping a Basis payload; ImageIO has no idea what they are.
/// Output is RGBA8 — see the header comment on `gk_basisu.h` for why not a GPU format.
public enum BasisTranscoder {
    /// The KTX2 file identifier: `«KTX 20»\r\n\x1A\n`.
    ///
    /// Callers sniff this rather than trusting the glTF `mimeType`, which is routinely
    /// absent — and a wrong guess here is invisible, since a texture that fails to decode
    /// looks exactly like a material that never had one.
    public static let ktx2Magic: [UInt8] = [
        0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A,
    ]

    /// Whether these bytes are a KTX2 container.
    public static func isKTX2(_ data: Data) -> Bool {
        guard data.count >= ktx2Magic.count else { return false }
        return data.prefix(ktx2Magic.count).elementsEqual(ktx2Magic)
    }

    /// Transcode a KTX2/Basis image to a `CGImage`.
    public static func decodeKTX2(_ data: Data) throws -> CGImage {
        var image = GKBasisuImage(pixels: nil, width: 0, height: 0)
        let ok = data.withUnsafeBytes { raw in
            gk_basisu_transcode_rgba(raw.baseAddress, raw.count, &image) == 1
        }
        guard ok, let pixels = image.pixels else {
            throw BasisError.transcodeFailed(String(cString: gk_basisu_last_error()))
        }
        defer { gk_basisu_free(&image) }

        let width = Int(image.width)
        let height = Int(image.height)
        let bytesPerRow = width * 4
        // Copy: the CGImage must outlive the transcoder's malloc, which `defer` frees.
        let pixelData = Data(bytes: pixels, count: bytesPerRow * height)

        guard let provider = CGDataProvider(data: pixelData as CFData) else {
            throw BasisError.transcodeFailed("could not wrap transcoded pixels")
        }
        // `.last`, NOT `.premultipliedLast` — Basis emits straight alpha, and declaring it
        // premultiplied darkens every semi-transparent texel.
        guard let cgImage = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else {
            throw BasisError.transcodeFailed("could not build a CGImage from RGBA8")
        }
        return cgImage
    }
}

/// Failures from the Basis transcoder.
public enum BasisError: Error, Equatable, Sendable {
    /// The container could not be read or transcoded; carries the transcoder's message.
    case transcodeFailed(String)
}
