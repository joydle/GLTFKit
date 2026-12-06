import CDraco
import Foundation

/// Swift surface over the vendored Draco mesh decoder.
///
/// `KHR_draco_mesh_compression` replaces a primitive's buffer views with one
/// Draco payload: the extension names an attribute by its Draco *unique id*,
/// not by an accessor, and the decoded point count can differ from the glTF
/// accessor's `count` (Draco splits points whose attributes disagree across a
/// seam). So callers must take geometry sizes from `pointCount` here, never
/// from the accessor they would have read.
public enum DracoDecoder {
    /// A decoded Draco mesh: triangle indices plus attributes fetched on demand.
    ///
    /// Holds a C++ allocation, so it is a `final class` with a `deinit` rather
    /// than a struct — a copied struct would double-free.
    public final class Mesh {
        private let handle: OpaquePointer

        /// Decoded points. Every attribute has one value per point.
        public let pointCount: Int
        /// Decoded triangles.
        public let faceCount: Int

        fileprivate init(handle: OpaquePointer) {
            self.handle = handle
            self.pointCount = Int(gk_draco_num_points(handle))
            self.faceCount = Int(gk_draco_num_faces(handle))
        }

        deinit { gk_draco_free(handle) }

        /// Triangle indices, `faceCount * 3` of them.
        public func indices() throws -> [UInt32] {
            let count = faceCount * 3
            guard count > 0 else { return [] }
            var out = [UInt32](repeating: 0, count: count)
            let ok = out.withUnsafeMutableBufferPointer {
                gk_draco_copy_indices(handle, $0.baseAddress, count) == 1
            }
            guard ok else { throw DracoError.decodeFailed(Self.lastError()) }
            return out
        }

        /// Components per value for `uniqueID`, or nil when the attribute is absent.
        public func components(ofAttribute uniqueID: UInt32) -> Int? {
            let n = gk_draco_attribute_components(handle, uniqueID)
            return n >= 0 ? Int(n) : nil
        }

        /// An attribute as floats, tightly packed `pointCount * components`.
        public func floats(ofAttribute uniqueID: UInt32) throws -> (values: [Float], components: Int) {
            guard let comps = components(ofAttribute: uniqueID) else {
                throw DracoError.missingAttribute(uniqueID)
            }
            let count = pointCount * comps
            guard count > 0 else { return ([], comps) }
            var out = [Float](repeating: 0, count: count)
            let ok = out.withUnsafeMutableBufferPointer {
                gk_draco_copy_attribute_f32(handle, uniqueID, $0.baseAddress, count) == 1
            }
            guard ok else { throw DracoError.decodeFailed(Self.lastError()) }
            return (out, comps)
        }

        /// An attribute as unsigned integers — for JOINTS_0, where a float
        /// round-trip would silently lose joint indices above 2^24.
        public func integers(ofAttribute uniqueID: UInt32) throws -> (values: [UInt32], components: Int) {
            guard let comps = components(ofAttribute: uniqueID) else {
                throw DracoError.missingAttribute(uniqueID)
            }
            let count = pointCount * comps
            guard count > 0 else { return ([], comps) }
            var out = [UInt32](repeating: 0, count: count)
            let ok = out.withUnsafeMutableBufferPointer {
                gk_draco_copy_attribute_u32(handle, uniqueID, $0.baseAddress, count) == 1
            }
            guard ok else { throw DracoError.decodeFailed(Self.lastError()) }
            return (out, comps)
        }

        fileprivate static func lastError() -> String {
            String(cString: gk_draco_last_error())
        }
    }

    /// Decode a Draco payload (the bytes of the extension's `bufferView`).
    public static func decode(_ data: Data) throws -> Mesh {
        let handle: OpaquePointer? = data.withUnsafeBytes { raw in
            gk_draco_decode(raw.baseAddress, raw.count)
        }
        guard let handle else { throw DracoError.decodeFailed(Mesh.lastError()) }
        return Mesh(handle: handle)
    }
}

/// Failures from the Draco decoder.
public enum DracoError: Error, Equatable, Sendable {
    /// The payload could not be decoded; carries Draco's own message.
    case decodeFailed(String)
    /// The glTF extension named a Draco attribute the payload doesn't contain.
    case missingAttribute(UInt32)
}
