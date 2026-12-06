import CoreGraphics

/// How the stage around a model looks: the backdrop, the floor and the lighting.
///
/// The colours describe ONE space: `ground` is where the backdrop ends at every edge and the
/// colour of the floor, so where the floor fades out nothing changes but the grid lines; `glow`
/// is the soft light behind the model, falling off through `midtone` to `ground`.
public struct ModelViewerStyle: Sendable {
    /// The page behind the model, the backdrop's edges and the floor.
    public var ground: CGColor
    /// The light behind and above the framed model.
    public var glow: CGColor
    /// Between `glow` and `ground`.
    public var midtone: CGColor
    /// The floor's grid lines.
    public var gridLine: CGColor
    /// Draw a grid floor at the model's base.
    public var showsFloor: Bool
    /// Show the orientation gizmo in the corner.
    public var showsAxisGizmo: Bool
    /// Strength of the image-based lighting `.physicallyBased` materials reflect.
    public var environmentIntensity: CGFloat

    public init(ground: CGColor, glow: CGColor, midtone: CGColor, gridLine: CGColor,
                showsFloor: Bool = true, showsAxisGizmo: Bool = true,
                environmentIntensity: CGFloat = 1.6) {
        self.ground = ground
        self.glow = glow
        self.midtone = midtone
        self.gridLine = gridLine
        self.showsFloor = showsFloor
        self.showsAxisGizmo = showsAxisGizmo
        self.environmentIntensity = environmentIntensity
    }

    /// Whether the stage is dark, by the ground colour's luminance: controls on it follow.
    public var isDark: Bool {
        guard let rgb = ground.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         intent: .defaultIntent, options: nil)?.components,
              rgb.count >= 3 else { return true }
        return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2] < 0.5
    }

    /// A dark studio: near-black ground, a cool grey light behind the model.
    public static let dark = ModelViewerStyle(
        ground: CGColor(srgbRed: 0.055, green: 0.058, blue: 0.066, alpha: 1),
        glow: CGColor(srgbRed: 0.22, green: 0.23, blue: 0.26, alpha: 1),
        midtone: CGColor(srgbRed: 0.12, green: 0.125, blue: 0.14, alpha: 1),
        gridLine: CGColor(srgbRed: 0.2, green: 0.21, blue: 0.23, alpha: 1))

    /// A light studio: pale grey ground, a white light behind the model.
    public static let light = ModelViewerStyle(
        ground: CGColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1),
        glow: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
        midtone: CGColor(srgbRed: 0.93, green: 0.935, blue: 0.945, alpha: 1),
        gridLine: CGColor(srgbRed: 0.74, green: 0.75, blue: 0.78, alpha: 1))
}
