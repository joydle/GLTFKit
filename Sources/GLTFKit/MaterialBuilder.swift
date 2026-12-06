import Foundation
import GLTFCodecs
import SceneKit
import CoreGraphics
import ImageIO
import simd

/// Maps a glTF material to a SceneKit `.physicallyBased` `SCNMaterial`. Embedded images are decoded
/// once (cached by image index) from the BIN chunk / data URIs via ImageIO → `CGImage`, which
/// SceneKit accepts as texture contents. Every texture slot routes through `apply(_:to:…)`, which
/// also honors the referenced sampler's wrap/filter (glTF's default wrap is REPEAT — SceneKit's is
/// clamp, which would visibly tear tiled UVs) and any `KHR_texture_transform`. A missing material →
/// a neutral default so geometry still shows.
final class MaterialBuilder {
    private let document: GLTFDocument
    private let store: BufferStore
    private var imageCache: [Int: CGImage] = [:]

    init(document: GLTFDocument, store: BufferStore) {
        self.document = document
        self.store = store
    }

    func material(at index: Int?) throws -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased

        guard let index, let materials = document.materials, materials.indices.contains(index) else {
            m.diffuse.contents = CGColor(red: 0.8, green: 0.8, blue: 0.8, alpha: 1)   // neutral
            return m
        }
        let mat = materials[index]

        if let pbr = mat.pbrMetallicRoughness {
            if let tex = pbr.baseColorTexture,
               try apply(tex.index, to: m.diffuse, transform: tex.extensions?.KHR_texture_transform) {
                // texture applied
            } else {
                m.diffuse.contents = cgColor(pbr.baseColorFactor ?? [1, 1, 1, 1])
            }
            if let tex = pbr.metallicRoughnessTexture {
                // glTF packs metalness in B, roughness in G of one texture.
                let xform = tex.extensions?.KHR_texture_transform
                let m0 = try apply(tex.index, to: m.metalness, transform: xform, channel: .blue)
                let r0 = try apply(tex.index, to: m.roughness, transform: xform, channel: .green)
                if !m0 { m.metalness.contents = NSNumber(value: pbr.metallicFactor ?? 1) }
                if !r0 { m.roughness.contents = NSNumber(value: pbr.roughnessFactor ?? 1) }
            } else {
                m.metalness.contents = NSNumber(value: pbr.metallicFactor ?? 1)
                m.roughness.contents = NSNumber(value: pbr.roughnessFactor ?? 1)
            }
        } else {
            m.diffuse.contents = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
            m.metalness.contents = NSNumber(value: 1.0)
            m.roughness.contents = NSNumber(value: 1.0)
        }

        if let n = mat.normalTexture { _ = try apply(n.index, to: m.normal, transform: nil) }
        if let o = mat.occlusionTexture, try apply(o.index, to: m.ambientOcclusion, transform: nil),
           let strength = o.strength {
            m.ambientOcclusion.intensity = CGFloat(strength)
        }

        // Emission (+ KHR_materials_emissive_strength → emission.intensity).
        if let e = mat.emissiveTexture {
            _ = try apply(e.index, to: m.emission, transform: e.extensions?.KHR_texture_transform)
        } else if let f = mat.emissiveFactor, f.count >= 3, (f[0] + f[1] + f[2]) > 0 {
            m.emission.contents = CGColor(red: CGFloat(f[0]), green: CGFloat(f[1]), blue: CGFloat(f[2]), alpha: 1)
        }
        if let strength = mat.extensions?.KHR_materials_emissive_strength?.emissiveStrength {
            m.emission.intensity = CGFloat(strength)
        }

        m.isDoubleSided = mat.doubleSided ?? false
        if mat.alphaMode == "BLEND" { m.blendMode = .alpha; m.writesToDepthBuffer = false }
        return m
    }

    // MARK: - texture slot

    /// Resolve + assign a texture to a material property, applying sampler wrap/filter and any
    /// `KHR_texture_transform`. Returns whether an image was actually set (so the caller can fall back
    /// to a scalar/color factor).
    private func apply(_ textureIndex: Int, to prop: SCNMaterialProperty,
                       transform: GLTFDocument.TextureInfoExtensions.TextureTransform?,
                       channel: SCNColorMask? = nil) throws -> Bool {
        guard let img = try image(forTexture: textureIndex) else { return false }
        prop.contents = img
        if let channel { prop.textureComponents = channel }
        applySampler(forTexture: textureIndex, to: prop)
        if let transform { prop.contentsTransform = SCNMatrix4(transformMatrix(transform)) }
        return true
    }

    // MARK: - images

    private func image(forTexture textureIndex: Int) throws -> CGImage? {
        guard let textures = document.textures, textures.indices.contains(textureIndex) else {
            throw GLTFError.indexOutOfRange("texture \(textureIndex)")
        }
        // `imageSource`, not `source`: with EXT_texture_webp / KHR_texture_basisu the
        // image index lives under the extension and plain `source` is absent.
        guard let source = textures[textureIndex].imageSource else { return nil }
        if let cached = imageCache[source] { return cached }
        guard let images = document.images, images.indices.contains(source) else {
            throw GLTFError.indexOutOfRange("image \(source)")
        }
        let image = images[source]
        let data: Data
        if let bvIndex = image.bufferView {
            data = try store.viewData(at: bvIndex)
        } else if let uri = image.uri, let decoded = decodeBase64DataURI(uri) {
            data = decoded
        } else {
            return nil   // external image uri — skipped, geometry still renders
        }
        guard let cg = Self.decodeCGImage(data) else { return nil }
        imageCache[source] = cg
        return cg
    }

    /// Decode embedded image bytes.
    ///
    /// KTX2 is checked FIRST, by magic bytes rather than by the glTF `mimeType` (routinely
    /// absent): ImageIO cannot read a Basis payload, and its failure is silent — the
    /// material just falls back to a flat colour, which looks like an untextured model
    /// rather than an error. WebP, PNG and JPEG all go through ImageIO natively.
    private static func decodeCGImage(_ data: Data) -> CGImage? {
        if BasisTranscoder.isKTX2(data) {
            return try? BasisTranscoder.decodeKTX2(data)
        }
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return img
    }

    // MARK: - sampler / transform / color

    private func applySampler(forTexture textureIndex: Int, to prop: SCNMaterialProperty) {
        let sampler = self.sampler(forTexture: textureIndex)
        prop.wrapS = wrapMode(sampler?.wrapS)
        prop.wrapT = wrapMode(sampler?.wrapT)
        if let mag = sampler?.magFilter { prop.magnificationFilter = (mag == 9728) ? .nearest : .linear }
        if let min = sampler?.minFilter {
            // 9728 NEAREST, 9984/9986 NEAREST_MIPMAP_* → nearest; the LINEAR family → linear.
            prop.minificationFilter = (min == 9728 || min == 9984 || min == 9986) ? .nearest : .linear
        }
    }

    private func sampler(forTexture textureIndex: Int) -> GLTFDocument.Sampler? {
        guard let textures = document.textures, textures.indices.contains(textureIndex),
              let samplerIndex = textures[textureIndex].sampler,
              let samplers = document.samplers, samplers.indices.contains(samplerIndex) else { return nil }
        return samplers[samplerIndex]
    }

    /// glTF wrap constants → `SCNWrapMode`. Default (nil / 10497 REPEAT) → `.repeat`.
    private func wrapMode(_ v: Int?) -> SCNWrapMode {
        switch v {
        case 33071: return .clamp    // CLAMP_TO_EDGE
        case 33648: return .mirror   // MIRRORED_REPEAT
        default: return .repeat      // 10497 REPEAT (glTF default)
        }
    }

    /// KHR_texture_transform → translation · rotation · scale, built in SIMD (Float on both platforms).
    private func transformMatrix(_ t: GLTFDocument.TextureInfoExtensions.TextureTransform) -> simd_float4x4 {
        let o = t.offset ?? [0, 0], sc = t.scale ?? [1, 1], rot = t.rotation ?? 0
        let sx = sc.first ?? 1, sy = sc.count > 1 ? sc[1] : 1
        let tx = o.first ?? 0, ty = o.count > 1 ? o[1] : 0
        let cr = cos(rot), sr = sin(rot)
        let S = simd_float4x4(SIMD4<Float>(sx, 0, 0, 0), SIMD4<Float>(0, sy, 0, 0),
                              SIMD4<Float>(0, 0, 1, 0), SIMD4<Float>(0, 0, 0, 1))
        let R = simd_float4x4(SIMD4<Float>(cr, sr, 0, 0), SIMD4<Float>(-sr, cr, 0, 0),
                              SIMD4<Float>(0, 0, 1, 0), SIMD4<Float>(0, 0, 0, 1))
        let T = simd_float4x4(SIMD4<Float>(1, 0, 0, 0), SIMD4<Float>(0, 1, 0, 0),
                              SIMD4<Float>(0, 0, 1, 0), SIMD4<Float>(tx, ty, 0, 1))
        return T * R * S
    }

    private func cgColor(_ f: [Float]) -> CGColor {
        let r = CGFloat(f.count > 0 ? f[0] : 1), g = CGFloat(f.count > 1 ? f[1] : 1)
        let b = CGFloat(f.count > 2 ? f[2] : 1), a = CGFloat(f.count > 3 ? f[3] : 1)
        return CGColor(red: r, green: g, blue: b, alpha: a)
    }
}
