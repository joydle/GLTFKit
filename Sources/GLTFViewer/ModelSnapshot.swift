import CoreGraphics
import GLTFKit
import Metal
import SceneKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Renders a model offscreen to an image: thumbnails, previews, share cards, golden tests.
///
/// The model is staged exactly as `ModelViewer` stages it, so a snapshot is what the viewer
/// opens on.
@MainActor
public enum ModelSnapshot {
    /// Render GLB bytes at `size` points (`scale` pixels per point).
    ///
    /// - Parameter time: the animation time to render, in seconds; a skinned model's idle clip
    ///   is posed at this moment.
    /// - Returns: nil when no Metal device is available.
    public static func image(glb data: Data, size: CGSize, scale: CGFloat = 2,
                             style: ModelViewerStyle = .dark, time: TimeInterval = 0) throws -> CGImage? {
        let scene = try GLTFSceneLoader.makeScene(fromGLB: data)
        let camera = ModelStage.stage(scene, style: style)
        driveAnimationsBySceneTime(scene)
        return image(of: scene, camera: camera.node, size: size, scale: scale, time: time)
    }

    /// Make every clip in `scene` follow the renderer's time rather than the wall clock, so a
    /// snapshot `atTime:` poses the model at that moment. The loader's clips run on the wall
    /// clock, which is what a live view wants and an offscreen render does not.
    public static func driveAnimationsBySceneTime(_ scene: SCNScene) {
        scene.rootNode.enumerateHierarchy { node, _ in
            for key in node.animationKeys {
                // The player's `animation` is a copy: re-add one that follows scene time.
                guard let player = node.animationPlayer(forKey: key) else { continue }
                let animation = player.animation
                animation.usesSceneTimeBase = true
                node.removeAnimation(forKey: key)
                node.addAnimationPlayer(SCNAnimationPlayer(animation: animation), forKey: key)
                node.animationPlayer(forKey: key)?.play()
            }
        }
    }

    /// Render an already staged scene through `camera`.
    public static func image(of scene: SCNScene, camera: SCNNode, size: CGSize, scale: CGFloat = 2,
                             time: TimeInterval = 0) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = camera
        renderer.autoenablesDefaultLighting = true
        renderer.sceneTime = time
        ModelStage.fit(camera.camera, to: size)
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        let snapshot = renderer.snapshot(atTime: time, with: pixels, antialiasingMode: .multisampling4X)
        #if os(macOS)
        return snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        return snapshot.cgImage
        #endif
    }
}
