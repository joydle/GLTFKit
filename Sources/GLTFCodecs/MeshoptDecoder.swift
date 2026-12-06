import CMeshopt
import Foundation

/// Swift surface over meshoptimizer's decoders.
///
/// `EXT_meshopt_compression` sits on a BUFFER VIEW, not a primitive: the view's own
/// `buffer`/`byteOffset` point at a *fallback* buffer (usually empty and flagged
/// `fallback: true`), while the extension names the compressed source and the shape to
/// inflate it into. Resolving a view therefore means decoding first and reading second —
/// which is why buffer-view resolution is centralised in `BufferStore` rather than done
/// at each read site.
public enum MeshoptDecoder {
    /// The extension's `mode` — three different codecs, not variants of one.
    public enum Mode: String, Sendable {
        case attributes = "ATTRIBUTES"
        case triangles = "TRIANGLES"
        case indices = "INDICES"
    }

    /// The extension's optional post-decode attribute filter.
    public enum Filter: String, Sendable {
        case none = "NONE"
        case octahedral = "OCTAHEDRAL"
        case quaternion = "QUATERNION"
        case exponential = "EXPONENTIAL"
    }

    /// Inflate one compressed buffer view into `count * stride` bytes.
    ///
    /// - Parameters:
    ///   - data: the compressed bytes the extension points at.
    ///   - count: elements (vertices or indices), from the extension.
    ///   - stride: bytes per element, from the extension.
    public static func decode(_ data: Data, count: Int, stride: Int,
                              mode: Mode, filter: Filter) throws -> Data {
        guard count > 0, stride > 0 else { return Data() }
        var out = [UInt8](repeating: 0, count: count * stride)

        let status: Int32 = data.withUnsafeBytes { source -> Int32 in
            let src = source.bindMemory(to: UInt8.self).baseAddress
            return out.withUnsafeMutableBytes { dst -> Int32 in
                switch mode {
                case .attributes:
                    return Int32(gk_meshopt_decode_vertex_buffer(
                        dst.baseAddress, count, stride, src, source.count))
                case .triangles:
                    return Int32(gk_meshopt_decode_index_buffer(
                        dst.baseAddress, count, stride, src, source.count))
                case .indices:
                    return Int32(gk_meshopt_decode_index_sequence(
                        dst.baseAddress, count, stride, src, source.count))
                }
            }
        }
        guard status == 0 else { throw MeshoptError.decodeFailed(mode: mode, status: Int(status)) }

        // Filters are in-place over the DECODED buffer, and apply to attributes only.
        if mode == .attributes, filter != .none {
            out.withUnsafeMutableBytes { buffer in
                switch filter {
                case .octahedral: gk_meshopt_decode_filter_oct(buffer.baseAddress, count, stride)
                case .quaternion: gk_meshopt_decode_filter_quat(buffer.baseAddress, count, stride)
                case .exponential: gk_meshopt_decode_filter_exp(buffer.baseAddress, count, stride)
                case .none: break
                }
            }
        }
        return Data(out)
    }
}

/// Failures from the meshopt decoder.
public enum MeshoptError: Error, Equatable, Sendable {
    /// meshoptimizer rejected the payload; carries its non-zero status.
    case decodeFailed(mode: MeshoptDecoder.Mode, status: Int)
    /// The extension declared a `mode` or `filter` this build doesn't know.
    case unknownMode(String)
}
