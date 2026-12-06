import Foundation
import GLTFCodecs
import simd

/// Decode a base64 `data:` URI payload to bytes — shared by buffer and image resolution. Returns nil
/// for a non-`data:` or non-base64 URI (an external file reference, which GLB assets never use).
func decodeBase64DataURI(_ uri: String) -> Data? {
    guard uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ","), uri.contains("base64") else { return nil }
    return Data(base64Encoded: String(uri[uri.index(after: comma)...]))
}

/// Resolves glTF `buffers` to raw bytes and `bufferViews` to their FINAL bytes.
///
/// Buffer 0 with no `uri` is the GLB BIN chunk; a `data:` URI is base64-decoded inline;
/// external file URIs are rejected — GLB assets must be self-contained.
///
/// View resolution lives here rather than at each read site because
/// `EXT_meshopt_compression` makes "the bytes of a view" a decode, not a slice — and there
/// are three readers (accessors, images, Draco payloads) that must all see the same
/// answer. Decoded views are cached: a single view commonly backs several accessors, and
/// inflating it once per accessor would decode the same megabytes repeatedly.
///
/// A reference type on purpose — the cache is shared mutable state, and the readers are
/// handed the same instance.
final class BufferStore {
    private let document: GLTFDocument
    private let buffers: [Data]
    private var viewCache: [Int: Data] = [:]

    init(document: GLTFDocument, binaryChunk: Data?) throws {
        self.document = document
        let declared = document.buffers ?? []
        var resolved: [Data] = []
        resolved.reserveCapacity(declared.count)
        for (i, buffer) in declared.enumerated() {
            if let uri = buffer.uri {
                guard let data = decodeBase64DataURI(uri) else {
                    throw GLTFError.unresolvableBuffer("buffer \(i) uses an external or unreadable uri")
                }
                resolved.append(data)
            } else if i == 0, let bin = binaryChunk {
                resolved.append(bin)
            } else if buffer.isMeshoptFallback {
                // Declared empty by the extension. Nothing reads these bytes — every view
                // into a fallback buffer is compressed and resolved from the real one — but
                // the entry must exist so buffer indices stay aligned.
                resolved.append(Data(count: max(0, buffer.byteLength ?? 0)))
            } else {
                throw GLTFError.unresolvableBuffer("buffer \(i) has no uri and no BIN chunk")
            }
        }
        buffers = resolved
    }

    func data(at index: Int) throws -> Data {
        guard buffers.indices.contains(index) else {
            throw GLTFError.indexOutOfRange("buffer \(index)")
        }
        return buffers[index]
    }

    /// The bytes of a buffer view, decompressing `EXT_meshopt_compression` when present.
    ///
    /// The returned `Data` always starts AT the view, so callers offset from 0 — a
    /// compressed view has no meaningful offset into its fallback buffer.
    func viewData(at index: Int) throws -> Data {
        if let cached = viewCache[index] { return cached }
        guard let views = document.bufferViews, views.indices.contains(index) else {
            throw GLTFError.indexOutOfRange("bufferView \(index)")
        }
        let view = views[index]
        let resolved: Data
        if let meshopt = view.extensions?.EXT_meshopt_compression {
            resolved = try decodeMeshopt(meshopt, viewIndex: index)
        } else {
            let buffer = try data(at: view.buffer)
            let start = buffer.startIndex + view.offset
            let end = start + view.byteLength
            guard view.offset >= 0, end <= buffer.endIndex else {
                throw GLTFError.malformedContainer("bufferView \(index) overruns its buffer")
            }
            resolved = buffer.subdata(in: start..<end)
        }
        viewCache[index] = resolved
        return resolved
    }

    private func decodeMeshopt(_ meshopt: GLTFDocument.MeshoptCompression,
                               viewIndex: Int) throws -> Data {
        guard let mode = MeshoptDecoder.Mode(rawValue: meshopt.mode) else {
            throw GLTFError.unsupportedFeature("meshopt mode \(meshopt.mode)")
        }
        // Absent filter means NONE per spec; an unrecognised one is a real gap and must
        // not be silently treated as NONE — that decodes to plausible-looking garbage.
        let filter: MeshoptDecoder.Filter
        if let raw = meshopt.filter {
            guard let parsed = MeshoptDecoder.Filter(rawValue: raw) else {
                throw GLTFError.unsupportedFeature("meshopt filter \(raw)")
            }
            filter = parsed
        } else {
            filter = .none
        }

        let source = try data(at: meshopt.buffer)
        let start = source.startIndex + meshopt.offset
        let end = start + meshopt.byteLength
        guard meshopt.offset >= 0, end <= source.endIndex else {
            throw GLTFError.malformedContainer(
                "meshopt payload for bufferView \(viewIndex) overruns its buffer")
        }
        do {
            return try MeshoptDecoder.decode(
                source.subdata(in: start..<end),
                count: meshopt.count, stride: meshopt.byteStride, mode: mode, filter: filter)
        } catch let error as MeshoptError {
            throw GLTFError.meshoptDecodeFailed(String(describing: error))
        }
    }
}

/// Decodes glTF accessors into flat Swift arrays suitable for `SCNGeometrySource` / `SCNGeometryElement`.
/// Honors component type, element type, `byteOffset`, interleaving `byteStride`, and normalization.
struct AccessorDecoder {
    let document: GLTFDocument
    let store: BufferStore

    /// glTF `componentType` constants.
    enum ComponentType: Int {
        case byte = 5120, unsignedByte = 5121, short = 5122, unsignedShort = 5123
        case unsignedInt = 5125, float = 5126
        var size: Int {
            switch self {
            case .byte, .unsignedByte: return 1
            case .short, .unsignedShort: return 2
            case .unsignedInt, .float: return 4
            }
        }
    }

    static func componentCount(of type: String) -> Int? {
        switch type {
        case "SCALAR": return 1
        case "VEC2": return 2
        case "VEC3": return 3
        case "VEC4": return 4
        case "MAT2": return 4
        case "MAT3": return 9
        case "MAT4": return 16
        default: return nil
        }
    }

    /// Read a float-valued accessor (positions/normals/tangents/texcoords/colors) as a tightly-packed
    /// `[Float]` of `count * componentsPerElement`. Normalized integer accessors are converted per spec.
    func floats(accessorIndex: Int) throws -> (values: [Float], componentsPerElement: Int) {
        let accessor = try accessor(accessorIndex)
        guard accessor.sparse == nil else {
            throw GLTFError.unsupportedFeature("sparse accessors")
        }
        guard let comps = Self.componentCount(of: accessor.type) else {
            throw GLTFError.unsupportedAccessor("type \(accessor.type)")
        }
        guard let ct = ComponentType(rawValue: accessor.componentType) else {
            throw GLTFError.unsupportedAccessor("componentType \(accessor.componentType)")
        }
        let (bytes, base, stride) = try layout(for: accessor, componentSize: ct.size, components: comps)
        var out = [Float]()
        out.reserveCapacity(accessor.count * comps)
        bytes.withUnsafeBytes { raw in
            for i in 0..<accessor.count {
                let elementStart = base + i * stride
                for c in 0..<comps {
                    let at = elementStart + c * ct.size
                    out.append(Self.readFloat(raw, at: at, type: ct, normalized: accessor.isNormalized))
                }
            }
        }
        return (out, comps)
    }

    /// Read an index accessor as `[UInt32]` (indices are always scalar unsigned integers).
    func indices(accessorIndex: Int) throws -> [UInt32] {
        let accessor = try accessor(accessorIndex)
        guard accessor.sparse == nil else { throw GLTFError.unsupportedFeature("sparse accessors") }
        guard accessor.type == "SCALAR" else {
            throw GLTFError.unsupportedAccessor("index type \(accessor.type)")
        }
        guard let ct = ComponentType(rawValue: accessor.componentType) else {
            throw GLTFError.unsupportedAccessor("componentType \(accessor.componentType)")
        }
        let (bytes, base, stride) = try layout(for: accessor, componentSize: ct.size, components: 1)
        var out = [UInt32]()
        out.reserveCapacity(accessor.count)
        bytes.withUnsafeBytes { raw in
            for i in 0..<accessor.count {
                out.append(Self.readUInt(raw, at: base + i * stride, type: ct))
            }
        }
        return out
    }

    /// Read an integer-valued accessor as `[UInt32]` keeping its component count — for
    /// JOINTS_0, where `floats` would be lossy above 2^24 and `indices` rejects non-SCALAR.
    func unsignedInts(accessorIndex: Int) throws -> (values: [UInt32], componentsPerElement: Int) {
        let accessor = try accessor(accessorIndex)
        guard accessor.sparse == nil else { throw GLTFError.unsupportedFeature("sparse accessors") }
        guard let comps = Self.componentCount(of: accessor.type) else {
            throw GLTFError.unsupportedAccessor("type \(accessor.type)")
        }
        guard let ct = ComponentType(rawValue: accessor.componentType) else {
            throw GLTFError.unsupportedAccessor("componentType \(accessor.componentType)")
        }
        let (bytes, base, stride) = try layout(for: accessor, componentSize: ct.size, components: comps)
        var out = [UInt32]()
        out.reserveCapacity(accessor.count * comps)
        bytes.withUnsafeBytes { raw in
            for i in 0..<accessor.count {
                let elementStart = base + i * stride
                for c in 0..<comps {
                    out.append(Self.readUInt(raw, at: elementStart + c * ct.size, type: ct))
                }
            }
        }
        return (out, comps)
    }

    /// Read a MAT4 accessor as column-major matrices — inverse bind matrices, and nothing
    /// else in this parser. glTF stores matrices column-major, which is `simd_float4x4`'s
    /// own layout, so the 16 floats map straight onto its columns.
    func matrices(accessorIndex: Int) throws -> [simd_float4x4] {
        let (values, comps) = try floats(accessorIndex: accessorIndex)
        guard comps == 16 else {
            throw GLTFError.unsupportedAccessor("expected MAT4, got \(comps) components")
        }
        return stride(from: 0, to: values.count, by: 16).map { i in
            simd_float4x4(
                SIMD4<Float>(values[i], values[i + 1], values[i + 2], values[i + 3]),
                SIMD4<Float>(values[i + 4], values[i + 5], values[i + 6], values[i + 7]),
                SIMD4<Float>(values[i + 8], values[i + 9], values[i + 10], values[i + 11]),
                SIMD4<Float>(values[i + 12], values[i + 13], values[i + 14], values[i + 15]))
        }
    }

    // MARK: - internals

    private func accessor(_ index: Int) throws -> GLTFDocument.Accessor {
        guard let accessors = document.accessors, accessors.indices.contains(index) else {
            throw GLTFError.indexOutOfRange("accessor \(index)")
        }
        return accessors[index]
    }

    /// Returns the backing bytes, the byte offset of element 0, and the per-element stride.
    private func layout(for accessor: GLTFDocument.Accessor, componentSize: Int, components: Int)
        throws -> (bytes: Data, base: Int, stride: Int) {
        guard let bvIndex = accessor.bufferView else {
            // No bufferView = all-zero accessor (only valid with sparse, which we reject above).
            throw GLTFError.unsupportedAccessor("accessor without a bufferView")
        }
        guard let bufferViews = document.bufferViews, bufferViews.indices.contains(bvIndex) else {
            throw GLTFError.indexOutOfRange("bufferView \(bvIndex)")
        }
        let bv = bufferViews[bvIndex]
        // Resolved view bytes, so a meshopt-compressed view reads like any other. These
        // start AT the view, hence `accessor.offset` alone rather than `bv.offset + …`.
        let bytes = try store.viewData(at: bvIndex)
        let elementSize = componentSize * components
        let stride = bv.byteStride ?? elementSize
        let base = accessor.offset
        let lastElementEnd = base + (accessor.count - 1) * stride + elementSize
        guard accessor.count == 0 || lastElementEnd <= bytes.count else {
            throw GLTFError.malformedContainer("accessor overruns its bufferView/buffer")
        }
        return (bytes, base, stride)
    }

    private static func readFloat(_ raw: UnsafeRawBufferPointer, at offset: Int,
                                  type: ComponentType, normalized: Bool) -> Float {
        switch type {
        case .float:
            return raw.loadUnaligned(fromByteOffset: offset, as: Float.self)
        case .unsignedByte:
            let v = raw[offset]
            return normalized ? Float(v) / 255.0 : Float(v)
        case .byte:
            let v = Int8(bitPattern: raw[offset])
            return normalized ? max(Float(v) / 127.0, -1.0) : Float(v)
        case .unsignedShort:
            let v = raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self)
            return normalized ? Float(v) / 65535.0 : Float(v)
        case .short:
            let v = raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)
            return normalized ? max(Float(v) / 32767.0, -1.0) : Float(v)
        case .unsignedInt:
            let v = raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
            return Float(v)
        }
    }

    private static func readUInt(_ raw: UnsafeRawBufferPointer, at offset: Int, type: ComponentType) -> UInt32 {
        switch type {
        case .unsignedByte, .byte: return UInt32(raw[offset])
        case .unsignedShort, .short: return UInt32(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
        case .unsignedInt: return raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
        case .float: return UInt32(raw.loadUnaligned(fromByteOffset: offset, as: Float.self))
        }
    }
}
