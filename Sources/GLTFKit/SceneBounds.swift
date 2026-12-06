import SceneKit
import simd

/// Where a scene's geometry is DRAWN, for putting a camera on it: every vertex through its
/// node's world transform, and a SKINNED node's vertices where SceneKit puts them.
///
/// A skinned vertex lands at Σ wᵢ·(boneWorldᵢ·invBindᵢ)·v. Neither shortcut bounds that: the
/// bind-pose box can be a hundredth of the drawn mesh on a quantized rig (the camera opens
/// inside the model), and the geometry box pushed through EVERY bone balloons on a rig whose
/// bones spread wide (a crouching character framed as a small figure over a huge floor). So
/// the vertices are skinned here, on the CPU, once — tens of thousands of them cost a few
/// milliseconds.
public enum SceneBounds {
    /// The exact extent of what is drawn. A node whose positions are not floats counts as its
    /// bounding box.
    public static func world(of root: SCNNode) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let points = drawnPoints(of: root)
        guard var lo = points.first else { return nil }
        var hi = lo
        for p in points {
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        return (lo, hi)
    }

    /// The extent a camera should FRAME: the exact one, less a stray sliver. On each axis and
    /// side, the outermost 1% of the vertices is set aside only when it stretches the box by
    /// more than everything else does — a few dozen vertices a rig leaves at a runtime IK
    /// target (one real creature had 82 of 12,800, a hundred units from the body, drawn so by
    /// every renderer) framed the creature as a speck at the end of a line. A model without
    /// such a sliver keeps its exact box; a knight's scabbard is not a sliver.
    public static func framing(of root: SCNNode) -> (min: SIMD3<Float>, max: SIMD3<Float>)? {
        let points = drawnPoints(of: root)
        guard !points.isEmpty else { return nil }
        let k = points.count / 100
        var lo = SIMD3<Float>(), hi = SIMD3<Float>()
        for axis in 0..<3 {
            let sorted = points.map { $0[axis] }.sorted()
            let (first, last) = (sorted[0], sorted[sorted.count - 1])
            let (inner, outer) = (sorted[k], sorted[sorted.count - 1 - k])
            let rest = outer - inner
            lo[axis] = inner - first > rest ? inner : first
            hi[axis] = last - outer > rest ? outer : last
        }
        return (lo, hi)
    }

    /// Every vertex of the scene where it is drawn.
    static func drawnPoints(of root: SCNNode) -> [SIMD3<Float>] {
        var out: [SIMD3<Float>] = []
        root.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry else { return }
            let world = node.simdWorldTransform
            if let skinner = node.skinner, let skinned = skinnedPositions(geometry, skinner, fallback: world) {
                out += skinned
            } else if let local = positions(geometry) {
                out += local.map { transform(world, $0) }
            } else {
                let (bmin, bmax) = node.boundingBox
                for x in [Float(bmin.x), Float(bmax.x)] {
                    for y in [Float(bmin.y), Float(bmax.y)] {
                        for z in [Float(bmin.z), Float(bmax.z)] {
                            out.append(transform(world, SIMD3(x, y, z)))
                        }
                    }
                }
            }
        }
        return out
    }

    /// A geometry's vertex positions in its own space, or nil when they are not floats or do
    /// not span the geometry's own box — a parametric shape (`SCNBox`) hands out a unit
    /// primitive's vertices, whatever size it is drawn at.
    static func positions(_ geometry: SCNGeometry) -> [SIMD3<Float>]? {
        guard let source = geometry.sources(for: .vertex).first, source.usesFloatComponents,
              source.bytesPerComponent == 4, source.componentsPerVector >= 3
        else { return nil }
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(source.vectorCount)
        source.data.withUnsafeBytes { raw in
            for v in 0..<source.vectorCount {
                let o = source.dataOffset + v * source.dataStride
                guard o + 12 <= raw.count else { return }
                out.append(SIMD3(raw.loadUnaligned(fromByteOffset: o, as: Float.self),
                                 raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self),
                                 raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self)))
            }
        }
        guard var lo = out.first else { return nil }
        var hi = lo
        for p in out {
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        let (bmin, bmax) = geometry.boundingBox
        let boxLo = SIMD3<Float>(Float(bmin.x), Float(bmin.y), Float(bmin.z))
        let boxHi = SIMD3<Float>(Float(bmax.x), Float(bmax.y), Float(bmax.z))
        let tolerance = max(1e-4, simd_length(boxHi - boxLo) * 0.01)
        guard simd_length(lo - boxLo) <= tolerance, simd_length(hi - boxHi) <= tolerance else { return nil }
        return out
    }

    /// Every vertex of a skinned geometry where it is drawn, or nil when the sources are not
    /// the loader's (float positions, 16-bit joint indices, float weights) — the caller then
    /// reads the geometry as if it were not skinned.
    static func skinnedPositions(_ geometry: SCNGeometry, _ skinner: SCNSkinner,
                                 fallback: simd_float4x4) -> [SIMD3<Float>]? {
        let joints = skinner.boneIndices, weights = skinner.boneWeights
        guard let local = positions(geometry),
              !joints.usesFloatComponents, joints.bytesPerComponent == 2,
              weights.usesFloatComponents, weights.bytesPerComponent == 4,
              joints.componentsPerVector == weights.componentsPerVector
        else { return nil }

        let inverseBind = skinner.boneInverseBindTransforms ?? []
        let matrices: [simd_float4x4] = skinner.bones.enumerated().map { index, bone in
            let inverse = index < inverseBind.count
                ? simd_float4x4(inverseBind[index].scnMatrix4Value)
                : matrix_identity_float4x4
            return bone.simdWorldTransform * inverse
        }
        let count = min(local.count, joints.vectorCount, weights.vectorCount)
        let influences = joints.componentsPerVector
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(count)

        joints.data.withUnsafeBytes { jb in
            weights.data.withUnsafeBytes { wb in
                for v in 0..<count {
                    let jo = joints.dataOffset + v * joints.dataStride
                    let wo = weights.dataOffset + v * weights.dataStride
                    var sum = SIMD3<Float>(repeating: 0)
                    var total: Float = 0
                    for k in 0..<influences {
                        let wOffset = wo + k * 4, jOffset = jo + k * 2
                        guard wOffset + 4 <= wb.count, jOffset + 2 <= jb.count else { break }
                        let w = wb.loadUnaligned(fromByteOffset: wOffset, as: Float.self)
                        guard w > 0 else { continue }
                        let j = Int(jb.loadUnaligned(fromByteOffset: jOffset, as: UInt16.self))
                        guard j < matrices.count else { continue }
                        sum += w * transform(matrices[j], local[v])
                        total += w
                    }
                    out.append(total > 0 ? sum / total : transform(fallback, local[v]))
                }
            }
        }
        return out
    }

    private static func transform(_ m: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> {
        let q = m * SIMD4<Float>(p, 1)
        return SIMD3(q.x, q.y, q.z)
    }
}
