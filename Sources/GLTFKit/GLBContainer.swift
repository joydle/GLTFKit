import Foundation

/// Parser for the GLB binary container (the `.glb` wrapper around glTF 2.0).
///
/// Layout (all little-endian):
/// ```
/// Header (12 bytes):  magic u32 = 0x46546C67 ("glTF") | version u32 | totalLength u32
/// Chunk 0 (JSON):     length u32 | type u32 = 0x4E4F534A ("JSON") | <length bytes of UTF-8 JSON>
/// Chunk 1 (BIN,opt):  length u32 | type u32 = 0x004E4942 ("BIN\0") | <length bytes of binary>
/// ```
/// Additional chunks (unknown types) are ignored per the spec. We validate lengths against the
/// buffer so a truncated/hostile file throws `malformedContainer` rather than reading OOB.
public enum GLBContainer {
    static let magic: UInt32 = 0x4654_6C67       // "glTF"
    static let jsonChunkType: UInt32 = 0x4E4F_534A   // "JSON"
    static let binChunkType: UInt32 = 0x004E_4942    // "BIN\0"
    static let headerLength = 12
    static let chunkHeaderLength = 8

    /// Split a GLB into its JSON chunk (required) and BIN chunk (optional).
    public static func parse(_ data: Data) throws -> (json: Data, binary: Data?) {
        guard data.count >= headerLength else {
            throw GLTFError.malformedContainer("shorter than a GLB header")
        }
        var cursor = 0
        let magicWord = try readUInt32(data, at: &cursor)
        guard magicWord == magic else { throw GLTFError.badMagic }
        let version = try readUInt32(data, at: &cursor)
        guard version == 2 else { throw GLTFError.unsupportedVersion(version) }
        let totalLength = try readUInt32(data, at: &cursor)
        guard Int(totalLength) <= data.count else {
            throw GLTFError.malformedContainer("declared length \(totalLength) exceeds \(data.count) bytes")
        }

        var json: Data?
        var binary: Data?
        // Walk chunks until we run out of the declared total. The first chunk MUST be JSON.
        let end = Int(totalLength)
        var firstChunk = true
        while cursor + chunkHeaderLength <= end {
            let chunkLength = try readUInt32(data, at: &cursor)
            let chunkType = try readUInt32(data, at: &cursor)
            let bodyStart = cursor
            let bodyEnd = bodyStart + Int(chunkLength)
            guard bodyEnd <= end, bodyEnd <= data.count else {
                throw GLTFError.malformedContainer("chunk body overruns the buffer")
            }
            let body = data.subdata(in: bodyStart..<bodyEnd)
            switch chunkType {
            case jsonChunkType:
                guard firstChunk else { throw GLTFError.malformedContainer("JSON chunk out of order") }
                json = body
            case binChunkType:
                if binary == nil { binary = body }   // only the first BIN chunk is buffer 0
            default:
                break   // unknown chunk types are ignored per spec
            }
            firstChunk = false
            cursor = bodyEnd
        }

        guard let jsonData = json else {
            throw GLTFError.malformedContainer("missing required JSON chunk")
        }
        return (jsonData, binary)
    }

    /// Read a little-endian `UInt32` and advance the cursor, bounds-checked.
    private static func readUInt32(_ data: Data, at cursor: inout Int) throws -> UInt32 {
        guard cursor + 4 <= data.count else {
            throw GLTFError.malformedContainer("unexpected end of data")
        }
        // `data` may be a slice with a non-zero startIndex — index relative to that.
        let base = data.startIndex + cursor
        let b0 = UInt32(data[base])
        let b1 = UInt32(data[base + 1])
        let b2 = UInt32(data[base + 2])
        let b3 = UInt32(data[base + 3])
        cursor += 4
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}
