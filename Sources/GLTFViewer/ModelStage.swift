import CoreGraphics
import GLTFKit
import SceneKit
import simd

/// Stages a loaded model like a 3D editor's viewport: a lit backdrop, image-based lighting, a
/// grid floor at the model's base that fades into the backdrop, and a camera framed on what the
/// model DRAWS (`SceneBounds.framing`, so a skinned mesh is framed through its bones, not by
/// its bind-pose box).
///
/// Every texture is drawn with Core Graphics, not shipped: a few hundred bytes of gradient is
/// all PBR lighting needs, and the same code runs on iOS and macOS.
@MainActor
public enum ModelStage {
    /// The camera's field of view, in degrees, across the stage's narrower axis.
    public static let fieldOfView: CGFloat = 45

    /// Add the backdrop, lighting, floor and a framing camera to `scene`.
    @discardableResult
    public static func stage(_ scene: SCNScene, style: ModelViewerStyle = .dark) -> ModelStageCamera {
        let (lo, hi) = SceneBounds.framing(of: scene.rootNode).map { ($0.min, $0.max) }
            ?? (SIMD3<Float>(repeating: -0.5), SIMD3<Float>(repeating: 0.5))
        let center = (lo + hi) / 2
        let ext = hi - lo
        // Framing radius: between the circumscribed sphere (never clips at any orbit angle) and
        // the largest half-extent (fills the stage), so the model reads large with room to orbit.
        let diagonal = 0.5 * simd_length(ext)
        let longestSide = 0.5 * max(ext.x, max(ext.y, ext.z))
        let radius = max(0.01, (diagonal + longestSide) / 2)

        scene.background.contents = backdrop(style)
        // IMAGE-BASED LIGHTING: `.physicallyBased` materials are lit by what they can reflect;
        // with no environment metal reads black and everything else flat.
        scene.lightingEnvironment.contents = studioEnvironment()
        scene.lightingEnvironment.intensity = style.environmentIntensity

        if style.showsFloor {
            scene.rootNode.addChildNode(floor(radius: radius, center: center, base: lo.y, style: style))
        }

        // The camera, framed on the WHOLE model from a slightly raised 3/4 view, at a distance
        // computed from the field of view so the framing sphere fits with margin.
        let camera = SCNCamera()
        camera.fieldOfView = fieldOfView
        camera.zNear = max(0.001, Double(radius) * 0.01)
        camera.zFar = Double(radius) * 100
        // Tone mapping so the bright end of a lit PBR model rolls off instead of clipping;
        // exposure adaptation off so the image does not drift while you orbit.
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        let halfFOV = Float(fieldOfView / 2 * .pi / 180)
        let distance = radius / tanf(halfFOV) * 1.15
        let direction = simd_normalize(SIMD3<Float>(0.5, 0.38, 1))
        let node = SCNNode()
        node.name = "GLTFViewer.camera"
        node.camera = camera
        node.simdPosition = center + direction * distance
        node.simdLook(at: center)
        scene.rootNode.addChildNode(node)
        return ModelStageCamera(node: node, target: center)
    }

    /// Span the field of view across the narrower axis of a stage of `size`, so the framed
    /// sphere fits both ways at any shape: vertical in a landscape pane, horizontal on a
    /// portrait phone (left `.automatic`, SceneKit fits the tall axis and a standing character
    /// is cropped at the head and feet in a wide window).
    public static func fit(_ camera: SCNCamera?, to size: CGSize) {
        guard let camera, size.width > 0, size.height > 0 else { return }
        camera.projectionDirection = size.width >= size.height ? .vertical : .horizontal
    }

    // MARK: Floor

    /// A floor with grid lines at the model's base, running past the framed view and fading
    /// into the backdrop. A plane that simply ended drew its far edge as a line across the
    /// gradient. The fade is the `transparent` channel's own image, once over the plane.
    private static func floor(radius: Float, center: SIMD3<Float>, base: Float,
                              style: ModelViewerStyle) -> SCNNode {
        let planeSize = CGFloat(radius) * 16
        let plane = SCNPlane(width: planeSize, height: planeSize)
        let material = SCNMaterial()
        material.diffuse.contents = gridTexture(style)
        material.diffuse.wrapS = .repeat
        material.diffuse.wrapT = .repeat
        let tiles = Float(planeSize / CGFloat(radius))   // ~16 cells across the model radius
        material.diffuse.contentsTransform = SCNMatrix4MakeScale(.init(tiles), .init(tiles), 1)
        material.lightingModel = .constant
        material.transparent.contents = floorFade()
        material.transparencyMode = .aOne
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.name = "GLTFViewer.floor"
        node.simdEulerAngles.x = -.pi / 2
        node.simdPosition = SIMD3<Float>(center.x, base, center.z)
        node.castsShadow = false
        return node
    }

    // MARK: Textures

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static func draw(width: Int, height: Int, _ body: (CGContext) -> Void) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        body(context)
        return context.makeImage()
    }

    /// One grid cell: the ground with a line on two edges; `.repeat` tiles it into the floor.
    static func gridTexture(_ style: ModelViewerStyle) -> CGImage? {
        let cell = 128
        return draw(width: cell, height: cell) { context in
            context.setFillColor(style.ground)
            context.fill(CGRect(x: 0, y: 0, width: cell, height: cell))
            context.setStrokeColor(style.gridLine)
            context.setLineWidth(4)   // straddles the edge: 2 px shows in each tile
            context.move(to: .zero); context.addLine(to: CGPoint(x: cell, y: 0))
            context.move(to: .zero); context.addLine(to: CGPoint(x: 0, y: cell))
            context.strokePath()
        }
    }

    /// The floor's opacity: solid under and around the model, gone at the plane's edge.
    static func floorFade() -> CGImage? {
        let side = 256
        return draw(width: side, height: side) { context in
            let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
            let clear = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0)
            guard let gradient = CGGradient(colorsSpace: sRGB, colors: [white, white, clear] as CFArray,
                                            locations: [0, 0.3, 1]) else { return }
            let middle = CGPoint(x: side / 2, y: side / 2)
            context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0,
                                       endCenter: middle, endRadius: CGFloat(side) / 2, options: [])
        }
    }

    /// A tiny equirectangular studio environment: cool sky overhead, a warm bounce at the
    /// horizon, a dark floor below. Enough for PBR materials to have something to reflect.
    static func studioEnvironment() -> CGImage? {
        let (width, height) = (16, 256)
        return draw(width: width, height: height) { context in
            let colors = [
                CGColor(srgbRed: 0.82, green: 0.86, blue: 0.95, alpha: 1),   // sky
                CGColor(srgbRed: 0.55, green: 0.55, blue: 0.58, alpha: 1),   // horizon
                CGColor(srgbRed: 0.28, green: 0.26, blue: 0.24, alpha: 1),   // warm bounce
                CGColor(srgbRed: 0.07, green: 0.07, blue: 0.08, alpha: 1),   // floor
            ]
            guard let gradient = CGGradient(colorsSpace: sRGB, colors: colors as CFArray,
                                            locations: [0, 0.48, 0.56, 1]) else { return }
            // Core Graphics' origin is the bottom-left: draw from the top (sky) down.
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: height),
                                       end: .zero, options: [])
        }
    }

    /// The backdrop: a soft light a little above the middle, where the framed model stands,
    /// falling off to the ground colour at every edge, so the stage has no box of its own.
    /// Drawn square and stretched to the view, which makes the light an ellipse its shape.
    static func backdrop(_ style: ModelViewerStyle) -> CGImage? {
        let side = 512
        return draw(width: side, height: side) { context in
            context.setFillColor(style.ground)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            guard let gradient = CGGradient(
                colorsSpace: sRGB, colors: [style.glow, style.midtone, style.ground] as CFArray,
                locations: [0, 0.4, 1]) else { return }
            let light = CGPoint(x: CGFloat(side) / 2, y: CGFloat(side) * 0.58)   // bottom-left origin
            context.drawRadialGradient(gradient, startCenter: light, startRadius: 0,
                                       endCenter: light, endRadius: CGFloat(side) * 0.62,
                                       options: [.drawsAfterEndLocation])
        }
    }
}
