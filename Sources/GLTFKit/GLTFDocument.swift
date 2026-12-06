import Foundation

/// The glTF 2.0 object model, decoded from the container's JSON chunk. Only the fields the
/// SceneKit builder reads are modelled; unknown keys are ignored (synthesized `Decodable`).
/// Spec defaults are exposed as computed accessors so the raw fields can stay optional and keep the
/// free synthesized decoder (missing key → nil → default).
public struct GLTFDocument: Decodable, Sendable {
    public var scene: Int?
    public var scenes: [Scene]?
    public var nodes: [Node]?
    public var meshes: [Mesh]?
    public var accessors: [Accessor]?
    public var bufferViews: [BufferView]?
    public var buffers: [Buffer]?
    public var materials: [Material]?
    public var textures: [Texture]?
    public var images: [Image]?
    public var samplers: [Sampler]?
    public var skins: [Skin]?
    public var animations: [Animation]?
    public var extensionsRequired: [String]?

    public struct Scene: Decodable, Sendable {
        public var nodes: [Int]?
    }

    public struct Node: Decodable, Sendable {
        public var name: String?
        public var children: [Int]?
        public var mesh: Int?
        public var skin: Int?
        public var matrix: [Float]?         // 16, column-major
        public var translation: [Float]?    // 3
        public var rotation: [Float]?       // 4, quaternion (x,y,z,w)
        public var scale: [Float]?          // 3
    }

    public struct Mesh: Decodable, Sendable {
        public var primitives: [Primitive]
    }

    public struct Primitive: Decodable, Sendable {
        public var attributes: [String: Int]
        public var indices: Int?
        public var material: Int?
        public var mode: Int?
        /// Morph targets — not supported yet (presence → `unsupportedFeature`).
        public var targets: [[String: Int]]?
        public var extensions: PrimitiveExtensions?
        /// Default primitive mode is 4 (TRIANGLES).
        public var primitiveMode: Int { mode ?? 4 }
    }

    public struct PrimitiveExtensions: Decodable, Sendable {
        public var KHR_draco_mesh_compression: DracoCompression?
    }

    /// `KHR_draco_mesh_compression`: the primitive's geometry lives in one Draco
    /// payload rather than in per-attribute buffer views.
    ///
    /// `attributes` maps a glTF semantic to a Draco *unique id*, NOT to an accessor —
    /// and the decoded point count may exceed the sibling accessors' `count`, because
    /// Draco splits points whose attributes disagree across a seam. So the accessors
    /// are used only for their declared type; every size comes from the decoder.
    public struct DracoCompression: Decodable, Sendable {
        public var bufferView: Int
        public var attributes: [String: Int]
    }

    public struct Accessor: Decodable, Sendable {
        public var bufferView: Int?
        public var byteOffset: Int?
        public var componentType: Int
        public var normalized: Bool?
        public var count: Int
        public var type: String            // SCALAR / VEC2 / VEC3 / VEC4 / MAT4 …
        public var sparse: AnyIgnored?     // presence → `unsupportedFeature`
        public var offset: Int { byteOffset ?? 0 }
        public var isNormalized: Bool { normalized ?? false }
    }

    public struct BufferView: Decodable, Sendable {
        public var buffer: Int
        public var byteOffset: Int?
        public var byteLength: Int
        public var byteStride: Int?
        public var extensions: BufferViewExtensions?
        public var offset: Int { byteOffset ?? 0 }
    }

    public struct BufferViewExtensions: Decodable, Sendable {
        public var EXT_meshopt_compression: MeshoptCompression?
    }

    /// `EXT_meshopt_compression` on a buffer view.
    ///
    /// The enclosing view's own `buffer`/`byteOffset`/`byteLength` describe a slot in the
    /// *fallback* buffer — which carries no bytes — while THIS names the compressed source
    /// and the shape to inflate it into. So a compressed view's bytes come from here and
    /// the view's own fields are ignored; resolving one means decoding, not slicing.
    public struct MeshoptCompression: Decodable, Sendable {
        public var buffer: Int
        public var byteOffset: Int?
        public var byteLength: Int
        public var byteStride: Int
        public var count: Int
        public var mode: String            // ATTRIBUTES / TRIANGLES / INDICES
        public var filter: String?         // NONE (default) / OCTAHEDRAL / QUATERNION / EXPONENTIAL
        public var offset: Int { byteOffset ?? 0 }
    }

    public struct Buffer: Decodable, Sendable {
        public var uri: String?
        public var byteLength: Int?
        public var extensions: BufferExtensions?

        /// A meshopt FALLBACK buffer carries no bytes at all: every view into it is
        /// compressed and resolved from the real buffer instead. It must still be
        /// materialised (as zeros) so view indices line up.
        public var isMeshoptFallback: Bool {
            extensions?.EXT_meshopt_compression?.fallback ?? false
        }
    }

    public struct BufferExtensions: Decodable, Sendable {
        public var EXT_meshopt_compression: MeshoptFallback?

        public struct MeshoptFallback: Decodable, Sendable {
            public var fallback: Bool?
        }
    }

    public struct Material: Decodable, Sendable {
        public var pbrMetallicRoughness: PBRMetallicRoughness?
        public var normalTexture: NormalTextureInfo?
        public var occlusionTexture: OcclusionTextureInfo?
        public var emissiveTexture: TextureInfo?
        public var emissiveFactor: [Float]?    // 3, default [0,0,0]
        public var alphaMode: String?          // OPAQUE / MASK / BLEND
        public var doubleSided: Bool?
        public var extensions: MaterialExtensions?
    }

    public struct MaterialExtensions: Decodable, Sendable {
        public var KHR_materials_emissive_strength: EmissiveStrength?
        public struct EmissiveStrength: Decodable, Sendable {
            public var emissiveStrength: Float?
        }
    }

    public struct PBRMetallicRoughness: Decodable, Sendable {
        public var baseColorFactor: [Float]?   // 4, default [1,1,1,1]
        public var baseColorTexture: TextureInfo?
        public var metallicFactor: Float?      // default 1
        public var roughnessFactor: Float?     // default 1
        public var metallicRoughnessTexture: TextureInfo?
    }

    public struct TextureInfo: Decodable, Sendable {
        public var index: Int
        public var extensions: TextureInfoExtensions?
    }

    public struct TextureInfoExtensions: Decodable, Sendable {
        public var KHR_texture_transform: TextureTransform?
        public struct TextureTransform: Decodable, Sendable {
            public var offset: [Float]?    // 2
            public var rotation: Float?
            public var scale: [Float]?     // 2
        }
    }

    public struct NormalTextureInfo: Decodable, Sendable {
        public var index: Int
    }

    public struct OcclusionTextureInfo: Decodable, Sendable {
        public var index: Int
        public var strength: Float?
    }

    public struct Texture: Decodable, Sendable {
        public var source: Int?
        public var sampler: Int?
        public var extensions: TextureExtensions?

        /// The image index to actually load.
        ///
        /// When `EXT_texture_webp` / `KHR_texture_basisu` is in `extensionsRequired`
        /// there is usually NO plain `source` — the image index sits under the
        /// extension. Reading `source` alone silently dropped the texture on 307 of
        /// the 370 models in a real-world corpus, which rendered them untextured
        /// rather than failing. Plain `source` still wins when present: it is the
        /// spec's uncompressed fallback.
        public var imageSource: Int? {
            source ?? extensions?.KHR_texture_basisu?.source ?? extensions?.EXT_texture_webp?.source
        }
    }

    public struct TextureExtensions: Decodable, Sendable {
        public var EXT_texture_webp: TextureSource?
        public var KHR_texture_basisu: TextureSource?

        public struct TextureSource: Decodable, Sendable {
            public var source: Int
        }
    }

    public struct Image: Decodable, Sendable {
        public var uri: String?
        public var mimeType: String?
        public var bufferView: Int?
    }

    public struct Sampler: Decodable, Sendable {
        public var magFilter: Int?
        public var minFilter: Int?
        public var wrapS: Int?
        public var wrapT: Int?
    }

    public struct Skin: Decodable, Sendable {
        /// Accessor of MAT4 inverse bind matrices, one per joint. Optional per spec —
        /// absent means every bind matrix is identity.
        public var inverseBindMatrices: Int?
        /// Node indices of the joints, in the order the vertex JOINTS_0 indices reference.
        public var joints: [Int]
        /// Common root of the joint hierarchy, when the exporter names one.
        public var skeleton: Int?
    }

    public struct Animation: Decodable, Sendable {
        public var name: String?
        public var channels: [Channel]
        public var samplers: [AnimationSampler]

        public struct Channel: Decodable, Sendable {
            public var sampler: Int
            public var target: Target

            public struct Target: Decodable, Sendable {
                /// Absent means the channel targets nothing and is skipped per spec.
                public var node: Int?
                public var path: String    // translation / rotation / scale / weights
            }
        }

        public struct AnimationSampler: Decodable, Sendable {
            public var input: Int          // accessor of keyframe times (SCALAR float)
            public var output: Int         // accessor of values (VEC3 / VEC4 / SCALAR)
            public var interpolation: String?   // LINEAR (default) / STEP / CUBICSPLINE
            public var mode: String { interpolation ?? "LINEAR" }
        }
    }
}

/// A stand-in for a JSON object/value we deliberately don't model — decodes anything, carries
/// nothing. Lets us detect the *presence* of an unsupported feature (sparse accessor, Draco
/// extension) without modelling its full shape.
public struct AnyIgnored: Decodable, Sendable {
    public init(from decoder: Decoder) throws {
        // Consume whatever is there without inspecting it.
        _ = try? decoder.singleValueContainer()
    }
}
