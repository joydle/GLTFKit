import Foundation
import SceneKit
import simd

/// Turns glTF `animations` into `CAAnimation`s attached to the scene's nodes.
///
/// glTF models an animation as loose *channels* — each one binding a sampler (keyframe times
/// plus values) to a single node property. SceneKit has no equivalent container, so channels
/// are attached individually and kept in sync by sharing ONE duration per animation: the
/// longest input time across its samplers. Normalising each channel to its own length instead
/// would let a 1-second arm and a 2-second leg drift apart within the same clip.
///
/// ONE clip loops on load, an idle one when the file has it and otherwise the first that moves:
/// the viewer is a preview surface, and a rigged model frozen in bind pose reads as broken
/// rather than as static. Every clip drives the same bones and Core Animation lets the LAST
/// one added win each key path, so attaching them all played whichever came last — a Walk or a
/// Death — under a comment that promised the first.
struct AnimationBuilder {
    let document: GLTFDocument
    let decoder: AccessorDecoder

    /// The glTF property a channel targets, and the SceneKit key path it drives.
    private enum Path: String {
        case translation, rotation, scale

        var keyPath: String {
            switch self {
            case .translation: return "position"
            case .rotation: return "orientation"
            case .scale: return "scale"
            }
        }

        /// Components per keyframe value: a quaternion is 4, a vector 3.
        var components: Int { self == .rotation ? 4 : 3 }
    }

    func attach(to nodes: [SCNNode]) throws {
        guard let animations = document.animations, !animations.isEmpty else { return }
        let order = animations.indices.sorted { a, b in
            let idleA = Self.isIdle(animations[a].name), idleB = Self.isIdle(animations[b].name)
            return idleA != idleB ? idleA : a < b
        }
        for index in order {
            let animation = animations[index]
            if try attach(animation, named: animation.name ?? "animation-\(index)", to: nodes) > 0 { return }
        }
    }

    private static func isIdle(_ name: String?) -> Bool {
        name?.lowercased().contains("idle") ?? false
    }

    private func attach(_ animation: GLTFDocument.Animation, named name: String,
                        to nodes: [SCNNode]) throws -> Int {
        // One duration for the whole clip — see the type comment.
        var duration: TimeInterval = 0
        var times: [Int: [Float]] = [:]
        for sampler in animation.samplers {
            let input = try decoder.floats(accessorIndex: sampler.input).values
            times[sampler.input] = input
            if let last = input.last { duration = max(duration, TimeInterval(last)) }
        }
        guard duration > 0 else { return 0 }

        var attached = 0
        for channel in animation.channels {
            guard let nodeIndex = channel.target.node,
                  nodes.indices.contains(nodeIndex),
                  let path = Path(rawValue: channel.target.path),
                  animation.samplers.indices.contains(channel.sampler)
            else { continue }   // `weights` (morph targets) and untargeted channels are skipped

            let sampler = animation.samplers[channel.sampler]
            guard let input = times[sampler.input], !input.isEmpty else { continue }
            let (output, comps) = try decoder.floats(accessorIndex: sampler.output)
            guard comps == path.components else { continue }

            guard let animation = keyframeAnimation(
                path: path, mode: sampler.mode, times: input, values: output,
                components: comps, duration: duration)
            else { continue }
            nodes[nodeIndex].addAnimation(animation, forKey: "\(name)-\(path.rawValue)")
            attached += 1
        }
        return attached
    }

    private func keyframeAnimation(path: Path, mode: String, times: [Float], values: [Float],
                                   components: Int, duration: TimeInterval) -> CAKeyframeAnimation? {
        // CUBICSPLINE stores three values per keyframe — in-tangent, value, out-tangent — so
        // its output array is 3x as long and reading it like LINEAR would render the tangents
        // as poses. Only the middle element is the actual keyframe value; the tangents are
        // dropped, which degrades the curve to linear rather than corrupting it.
        let stride: Int
        let valueOffset: Int
        switch mode {
        case "CUBICSPLINE": stride = components * 3; valueOffset = components
        default: stride = components; valueOffset = 0
        }
        // A single keyframe is a static POSE, not motion — exporters emit these as one-frame
        // "baselayer" clips (dex_runner.glb is 23 channels at a single t=0.3 key). There is
        // nothing to interpolate, so attach nothing rather than a zero-motion animation.
        let frameCount = min(times.count, values.count / stride)
        guard frameCount > 1 else { return nil }

        var keyValues: [NSValue] = []
        var keyTimes: [NSNumber] = []
        keyValues.reserveCapacity(frameCount)
        keyTimes.reserveCapacity(frameCount)
        for frame in 0..<frameCount {
            let base = frame * stride + valueOffset
            switch path {
            case .translation, .scale:
                keyValues.append(NSValue(scnVector3: SCNVector3(
                    values[base], values[base + 1], values[base + 2])))
            case .rotation:
                // glTF quaternions are (x, y, z, w) — the same order SCNQuaternion uses.
                keyValues.append(NSValue(scnVector4: SCNVector4(
                    values[base], values[base + 1], values[base + 2], values[base + 3])))
            }
            // CAKeyframeAnimation wants each key time as a FRACTION of the duration, not as
            // the seconds glTF stores.
            keyTimes.append(NSNumber(value: Double(times[frame]) / duration))
        }

        let animation = CAKeyframeAnimation(keyPath: path.keyPath)
        animation.values = keyValues
        animation.keyTimes = keyTimes
        animation.duration = duration
        animation.repeatCount = .greatestFiniteMagnitude
        animation.calculationMode = mode == "STEP" ? .discrete : .linear
        animation.isRemovedOnCompletion = false
        animation.fillMode = .forwards
        return animation
    }
}
