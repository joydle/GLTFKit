import Foundation
import GLTFCodecs
import SceneKit
import simd

/// Walks a decoded `GLTFDocument` (+ its binary buffer) into an `SCNScene`: an `SCNNode` tree with
/// per-primitive `SCNGeometry` and `.physicallyBased` materials.
///
/// Compressed geometry is decoded natively via `GLTFCodecs`: `KHR_draco_mesh_compression`
/// here in the geometry path, `EXT_meshopt_compression` one level down in `BufferStore`. Skinned meshes bind an `SCNSkinner` and glTF animations become
/// `CAAnimation`s. Features still outside scope (morph targets, sparse accessors) are thrown as
/// `unsupportedFeature` so the viewer shows a legible message instead of rendering garbage.
final class SceneBuilder {
    private let document: GLTFDocument
    private let decoder: AccessorDecoder
    private let materials: MaterialBuilder
    private let store: BufferStore

    init(document: GLTFDocument, binaryChunk: Data?) throws {
        self.document = document
        let store = try BufferStore(document: document, binaryChunk: binaryChunk)
        self.store = store
        self.decoder = AccessorDecoder(document: document, store: store)
        self.materials = MaterialBuilder(document: document, store: store)
    }

    func build() throws -> SCNScene {
        let gltfNodes = document.nodes ?? []

        // Every node is materialised BEFORE anything is attached. A skin's joints are node
        // indices that routinely point outside the subtree being visited — and forward of it
        // — so the recursive build this replaced could not resolve them at all.
        let nodes = gltfNodes.map { _ in SCNNode() }
        for (index, gltfNode) in gltfNodes.enumerated() {
            nodes[index].name = gltfNode.name
            applyTransform(gltfNode, to: nodes[index])
        }
        for (index, gltfNode) in gltfNodes.enumerated() {
            for child in gltfNode.children ?? [] {
                guard nodes.indices.contains(child) else {
                    throw GLTFError.indexOutOfRange("node \(child)")
                }
                nodes[index].addChildNode(nodes[child])
            }
        }

        let scene = SCNScene()
        let sceneIndex = document.scene ?? 0
        let rootNodeIndices: [Int]
        if let scenes = document.scenes, scenes.indices.contains(sceneIndex) {
            rootNodeIndices = scenes[sceneIndex].nodes ?? []
        } else {
            // No `scenes` array — render every node as a root (some minimal exporters do this).
            rootNodeIndices = Array(gltfNodes.indices)
        }
        for index in rootNodeIndices {
            guard nodes.indices.contains(index) else {
                throw GLTFError.indexOutOfRange("node \(index)")
            }
            // A node already parented via `children` is not a root, whatever `scenes` claims.
            if nodes[index].parent == nil { scene.rootNode.addChildNode(nodes[index]) }
        }

        // Geometry last: SceneKit resolves a skinner's bones through the LIVE node tree, so
        // the joints must already sit in their final hierarchy before the skinner is built.
        var built = false
        for (index, gltfNode) in gltfNodes.enumerated() {
            guard let meshIndex = gltfNode.mesh else { continue }
            try attachMesh(meshIndex, to: nodes[index], skin: gltfNode.skin,
                           nodes: nodes, built: &built)
        }
        guard built else { throw GLTFError.emptyScene }

        try AnimationBuilder(document: document, decoder: decoder).attach(to: nodes)
        return scene
    }

    private func applyTransform(_ gltfNode: GLTFDocument.Node, to node: SCNNode) {
        // SIMD (always `Float`) sidesteps SceneKit's macOS-CGFloat / iOS-Float divergence.
        if let m = gltfNode.matrix, m.count == 16 {
            node.simdTransform = simd_float4x4(               // glTF is column-major → columns map 1:1
                SIMD4<Float>(m[0], m[1], m[2], m[3]),
                SIMD4<Float>(m[4], m[5], m[6], m[7]),
                SIMD4<Float>(m[8], m[9], m[10], m[11]),
                SIMD4<Float>(m[12], m[13], m[14], m[15]))
            return
        }
        if let t = gltfNode.translation, t.count == 3 { node.simdPosition = SIMD3<Float>(t[0], t[1], t[2]) }
        if let r = gltfNode.rotation, r.count == 4 { node.simdOrientation = simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3]) }
        if let s = gltfNode.scale, s.count == 3 { node.simdScale = SIMD3<Float>(s[0], s[1], s[2]) }
    }

    // MARK: - meshes / geometry

    /// A primitive's renderable geometry plus the bone bindings a skin needs. The bone
    /// sources are deliberately NOT in `geometry.sources` — SceneKit takes them through
    /// `SCNSkinner`, and leaving them in the geometry makes SceneKit render them as data.
    private struct PrimitiveGeometry {
        let geometry: SCNGeometry
        let boneIndices: SCNGeometrySource?
        let boneWeights: SCNGeometrySource?
    }

    private func attachMesh(_ meshIndex: Int, to node: SCNNode, skin skinIndex: Int?,
                            nodes: [SCNNode], built: inout Bool) throws {
        guard let meshes = document.meshes, meshes.indices.contains(meshIndex) else {
            throw GLTFError.indexOutOfRange("mesh \(meshIndex)")
        }
        let primitives = meshes[meshIndex].primitives
        for (i, primitive) in primitives.enumerated() {
            let built_ = try geometry(for: primitive)
            built = true
            // One primitive renders on the node itself; several need a child each, and the
            // skinner binds per geometry, so it is attached to whichever node carries it.
            let target: SCNNode
            if primitives.count == 1 {
                target = node
            } else {
                target = SCNNode()
                target.name = (node.name ?? "mesh") + "-prim\(i)"
                node.addChildNode(target)
            }
            target.geometry = built_.geometry
            if let skinIndex {
                target.skinner = try skinner(skinIndex, for: built_, nodes: nodes)
            }
        }
    }

    // MARK: - skinning

    /// Bind a primitive to its joints.
    ///
    /// Returns nil rather than throwing when the primitive lacks JOINTS_0/WEIGHTS_0: a
    /// skinned node may legitimately carry an unskinned primitive, and refusing the whole
    /// model over it would lose every other mesh in the file.
    private func skinner(_ skinIndex: Int, for primitive: PrimitiveGeometry,
                         nodes: [SCNNode]) throws -> SCNSkinner? {
        guard let skins = document.skins, skins.indices.contains(skinIndex) else {
            throw GLTFError.indexOutOfRange("skin \(skinIndex)")
        }
        guard let boneIndices = primitive.boneIndices, let boneWeights = primitive.boneWeights else {
            return nil
        }
        let skin = skins[skinIndex]
        var bones: [SCNNode] = []
        bones.reserveCapacity(skin.joints.count)
        for joint in skin.joints {
            guard nodes.indices.contains(joint) else {
                throw GLTFError.indexOutOfRange("joint node \(joint)")
            }
            bones.append(nodes[joint])
        }

        // Absent inverseBindMatrices means identity for every joint, per spec.
        let inverseBind: [SCNMatrix4]
        if let accessor = skin.inverseBindMatrices {
            inverseBind = try decoder.matrices(accessorIndex: accessor).map { SCNMatrix4($0) }
            guard inverseBind.count >= bones.count else {
                throw GLTFError.unsupportedAccessor(
                    "skin \(skinIndex) has \(inverseBind.count) inverse bind matrices for \(bones.count) joints")
            }
        } else {
            inverseBind = Array(repeating: SCNMatrix4Identity, count: bones.count)
        }

        let skinner = SCNSkinner(
            baseGeometry: primitive.geometry,
            bones: bones,
            boneInverseBindTransforms: inverseBind.prefix(bones.count).map { NSValue(scnMatrix4: $0) },
            boneWeights: boneWeights,
            boneIndices: boneIndices)
        // `skeleton` is where SceneKit starts resolving bones. glTF's own `skeleton` is
        // optional and often absent, in which case the joints' common ancestor is the right
        // answer — the first joint's top-most ancestor reaches it without a tree walk.
        if let declared = skin.skeleton, nodes.indices.contains(declared) {
            skinner.skeleton = nodes[declared]
        } else {
            skinner.skeleton = bones.first.map { node in
                var root = node
                while let parent = root.parent { root = parent }
                return root
            }
        }
        return skinner
    }

    /// Optional vertex attributes, in the order SceneKit likes to receive them. POSITION is
    /// handled separately — it is the one attribute a primitive cannot omit.
    private static let optionalAttributes: [(semantic: String, scn: SCNGeometrySource.Semantic)] = [
        ("NORMAL", .normal), ("TANGENT", .tangent), ("TEXCOORD_0", .texcoord), ("COLOR_0", .color),
    ]

    private func geometry(for primitive: GLTFDocument.Primitive) throws -> PrimitiveGeometry {
        if primitive.targets != nil {
            throw GLTFError.unsupportedFeature("morph targets")
        }
        let sources: [SCNGeometrySource]
        let element: SCNGeometryElement
        let bones: (indices: SCNGeometrySource, weights: SCNGeometrySource)?
        if let draco = primitive.extensions?.KHR_draco_mesh_compression {
            (sources, element, bones) = try dracoGeometryData(primitive, draco)
        } else {
            (sources, element, bones) = try plainGeometryData(primitive)
        }
        let geometry = SCNGeometry(sources: sources, elements: [element])
        geometry.materials = [try materials.material(at: primitive.material)]
        return PrimitiveGeometry(geometry: geometry,
                                 boneIndices: bones?.indices, boneWeights: bones?.weights)
    }

    /// SceneKit wants bone indices as tightly packed integers and weights as floats, both
    /// 4-per-vertex. glTF agrees on the shape but not the storage: JOINTS_0 is ubyte or
    /// ushort and WEIGHTS_0 may be normalised, so both are re-packed here.
    private static func boneSources(joints: [UInt32], jointComponents: Int,
                                    weights: [Float], weightComponents: Int)
        -> (indices: SCNGeometrySource, weights: SCNGeometrySource)? {
        guard jointComponents > 0, weightComponents > 0, !joints.isEmpty, !weights.isEmpty
        else { return nil }
        let vertexCount = joints.count / jointComponents
        guard vertexCount > 0, weights.count / weightComponents == vertexCount else { return nil }

        let packed = joints.map { UInt16(truncatingIfNeeded: $0) }
        let indexData = packed.withUnsafeBytes { Data($0) }
        let indexSource = SCNGeometrySource(
            data: indexData, semantic: .boneIndices, vectorCount: vertexCount,
            usesFloatComponents: false, componentsPerVector: jointComponents,
            bytesPerComponent: MemoryLayout<UInt16>.size, dataOffset: 0,
            dataStride: jointComponents * MemoryLayout<UInt16>.size)

        let weightData = weights.withUnsafeBytes { Data($0) }
        let weightSource = SCNGeometrySource(
            data: weightData, semantic: .boneWeights, vectorCount: vertexCount,
            usesFloatComponents: true, componentsPerVector: weightComponents,
            bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
            dataStride: weightComponents * MemoryLayout<Float>.size)
        return (indexSource, weightSource)
    }

    /// Uncompressed path: every attribute is its own accessor over a buffer view.
    private func plainGeometryData(_ primitive: GLTFDocument.Primitive)
        throws -> ([SCNGeometrySource], SCNGeometryElement,
                   (indices: SCNGeometrySource, weights: SCNGeometrySource)?) {
        guard let positionAccessor = primitive.attributes["POSITION"] else {
            throw GLTFError.unsupportedAccessor("primitive without POSITION")
        }
        var sources: [SCNGeometrySource] = []
        let (position, vertexCount) = try source(positionAccessor, .vertex)
        sources.append(position)
        for (semantic, scn) in Self.optionalAttributes {
            if let a = primitive.attributes[semantic] { sources.append(try source(a, scn).0) }
        }

        var bones: (indices: SCNGeometrySource, weights: SCNGeometrySource)?
        if let jointsAccessor = primitive.attributes["JOINTS_0"],
           let weightsAccessor = primitive.attributes["WEIGHTS_0"] {
            let (joints, jointComps) = try decoder.unsignedInts(accessorIndex: jointsAccessor)
            let (weights, weightComps) = try decoder.floats(accessorIndex: weightsAccessor)
            bones = Self.boneSources(joints: joints, jointComponents: jointComps,
                                     weights: weights, weightComponents: weightComps)
        }
        return (sources, try element(for: primitive, vertexCount: vertexCount), bones)
    }

    /// `KHR_draco_mesh_compression`: one Draco payload carries every attribute AND the indices.
    ///
    /// The sibling accessors are deliberately NOT read for sizes — Draco splits points whose
    /// attributes disagree across a seam, so its point count legitimately exceeds the accessors'
    /// `count`, and mixing the two produces a mesh that renders as garbage rather than failing.
    private func dracoGeometryData(_ primitive: GLTFDocument.Primitive,
                                   _ draco: GLTFDocument.DracoCompression)
        throws -> ([SCNGeometrySource], SCNGeometryElement,
                   (indices: SCNGeometrySource, weights: SCNGeometrySource)?) {
        let payload = try store.viewData(at: draco.bufferView)
        let mesh: DracoDecoder.Mesh
        do {
            mesh = try DracoDecoder.decode(payload)
        } catch let error as DracoError {
            throw GLTFError.dracoDecodeFailed(Self.describe(error))
        }

        guard let positionID = draco.attributes["POSITION"] else {
            throw GLTFError.unsupportedAccessor("Draco primitive without POSITION")
        }
        var sources: [SCNGeometrySource] = []
        sources.append(try dracoSource(mesh, uniqueID: positionID, semantic: .vertex))
        for (semantic, scn) in Self.optionalAttributes {
            guard let id = draco.attributes[semantic] else { continue }
            // A named attribute the payload doesn't carry is the file's problem, not a
            // reason to fail the whole model — skip it and keep the geometry.
            guard mesh.components(ofAttribute: UInt32(truncatingIfNeeded: id)) != nil else { continue }
            sources.append(try dracoSource(mesh, uniqueID: id, semantic: scn))
        }

        // Skinning attributes ride inside the Draco payload too, not in sibling accessors.
        var bones: (indices: SCNGeometrySource, weights: SCNGeometrySource)?
        if let jointsID = draco.attributes["JOINTS_0"],
           let weightsID = draco.attributes["WEIGHTS_0"] {
            do {
                let (joints, jointComps) =
                    try mesh.integers(ofAttribute: UInt32(truncatingIfNeeded: jointsID))
                let (weights, weightComps) =
                    try mesh.floats(ofAttribute: UInt32(truncatingIfNeeded: weightsID))
                bones = Self.boneSources(joints: joints, jointComponents: jointComps,
                                         weights: weights, weightComponents: weightComps)
            } catch let error as DracoError {
                throw GLTFError.dracoDecodeFailed(Self.describe(error))
            }
        }

        let indices = try mesh.indices()
        let (primitiveType, primitiveCount) = try Self.topology(
            mode: primitive.primitiveMode, indexCount: indices.count)
        let data = indices.withUnsafeBytes { Data($0) }
        let element = SCNGeometryElement(
            data: data, primitiveType: primitiveType, primitiveCount: primitiveCount,
            bytesPerIndex: MemoryLayout<UInt32>.size)
        return (sources, element, bones)
    }

    private func dracoSource(_ mesh: DracoDecoder.Mesh, uniqueID: Int,
                             semantic: SCNGeometrySource.Semantic) throws -> SCNGeometrySource {
        let values: [Float]
        let comps: Int
        do {
            // Draco applies the spec's normalised-integer scaling itself (ConvertComponentValue
            // takes the attribute's `normalized` flag), so these floats are final — do NOT
            // re-scale them against the glTF accessor or normals come out 255x too long.
            (values, comps) = try mesh.floats(ofAttribute: UInt32(truncatingIfNeeded: uniqueID))
        } catch let error as DracoError {
            throw GLTFError.dracoDecodeFailed(Self.describe(error))
        }
        return Self.makeSource(values: values, components: comps, semantic: semantic)
    }

    private static func describe(_ error: DracoError) -> String {
        switch error {
        case .decodeFailed(let message): return message
        case .missingAttribute(let id): return "payload has no attribute with unique id \(id)"
        }
    }

    private func source(_ accessorIndex: Int, _ semantic: SCNGeometrySource.Semantic)
        throws -> (SCNGeometrySource, vertexCount: Int) {
        let (values, comps) = try decoder.floats(accessorIndex: accessorIndex)
        let vectorCount = comps > 0 ? values.count / comps : 0
        return (Self.makeSource(values: values, components: comps, semantic: semantic), vectorCount)
    }

    private static func makeSource(values: [Float], components comps: Int,
                                   semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
        let vectorCount = comps > 0 ? values.count / comps : 0
        let data = values.withUnsafeBytes { Data($0) }
        return SCNGeometrySource(
            data: data, semantic: semantic, vectorCount: vectorCount,
            usesFloatComponents: true, componentsPerVector: comps,
            bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
            dataStride: comps * MemoryLayout<Float>.size)
    }

    private func element(for primitive: GLTFDocument.Primitive, vertexCount: Int) throws -> SCNGeometryElement {
        let indices: [UInt32]
        if let indexAccessor = primitive.indices {
            indices = try decoder.indices(accessorIndex: indexAccessor)
        } else {
            indices = Array(0..<UInt32(vertexCount))
        }
        let (primitiveType, primitiveCount) = try Self.topology(mode: primitive.primitiveMode, indexCount: indices.count)
        let data = indices.withUnsafeBytes { Data($0) }
        return SCNGeometryElement(
            data: data, primitiveType: primitiveType, primitiveCount: primitiveCount,
            bytesPerIndex: MemoryLayout<UInt32>.size)
    }

    /// Map a glTF primitive `mode` to a SceneKit primitive type + primitive count.
    static func topology(mode: Int, indexCount n: Int) throws -> (SCNGeometryPrimitiveType, Int) {
        switch mode {
        case 0: return (.point, n)                       // POINTS
        case 1: return (.line, n / 2)                    // LINES
        case 4: return (.triangles, n / 3)               // TRIANGLES
        case 5: return (.triangleStrip, max(0, n - 2))   // TRIANGLE_STRIP
        default:
            // LINE_LOOP(2), LINE_STRIP(3), TRIANGLE_FAN(6) have no direct SceneKit equivalent.
            throw GLTFError.unsupportedFeature("primitive mode \(mode)")
        }
    }
}
