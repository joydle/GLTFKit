import SwiftUI
import simd

/// An editor's orientation gizmo: the world's X, Y and Z as the camera sees them (red, green,
/// blue), each positive end a labelled disc and each negative end a ring, turning as you orbit.
/// Clicking an end looks at the model from that side.
public struct AxisGizmo: View {
    let camera: ModelStageCamera
    private static let size: CGFloat = 84
    private static let reach: CGFloat = 30

    public init(camera: ModelStageCamera) { self.camera = camera }

    struct End: Identifiable {
        let id: String
        let axis: SIMD3<Float>
        let point: CGPoint
        let depth: Float
        let color: Color
        let label: String?
    }

    private static let sides = ["+X": "right", "-X": "left", "+Y": "top", "-Y": "bottom",
                                "+Z": "front", "-Z": "back"]

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            let ends = Self.ends(seenFrom: camera.node.presentation.simdWorldOrientation)
            ZStack {
                Color.clear.glassEffect(.regular, in: Circle())
                Canvas { context, size in
                    let centre = CGPoint(x: size.width / 2, y: size.height / 2)
                    for end in ends where end.label != nil {
                        var line = Path()
                        line.move(to: centre)
                        line.addLine(to: end.point)
                        context.stroke(line, with: .color(end.color.opacity(0.85)), lineWidth: 1.5)
                    }
                }
                ForEach(ends) { end in
                    let side = Self.sides[end.id] ?? end.id
                    Button { camera.look(from: end.axis) } label: { disc(end) }
                        .buttonStyle(.plain)
                        .position(end.point)
                        .help("View from the \(side)")
                        .accessibilityLabel("View from the \(side)")
                }
            }
            .frame(width: Self.size, height: Self.size)
        }
    }

    @ViewBuilder private func disc(_ end: End) -> some View {
        if let label = end.label {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(end.color, in: Circle())
        } else {
            Circle()
                .strokeBorder(end.color.opacity(0.85), lineWidth: 1.5)
                .background(Circle().fill(.background.opacity(0.6)))
                .frame(width: 11, height: 11)
        }
    }

    /// Where each axis end falls on the gizmo, the farthest first so the near ends draw on top.
    static func ends(seenFrom orientation: simd_quatf) -> [End] {
        let toCamera = orientation.inverse
        let axes: [(SIMD3<Float>, Color, String)] = [
            (SIMD3(1, 0, 0), Color(red: 0.92, green: 0.3, blue: 0.32), "X"),
            (SIMD3(0, 1, 0), Color(red: 0.42, green: 0.78, blue: 0.32), "Y"),
            (SIMD3(0, 0, 1), Color(red: 0.25, green: 0.6, blue: 0.95), "Z"),
        ]
        var out: [End] = []
        for (axis, color, name) in axes {
            for sign: Float in [1, -1] {
                let seen = toCamera.act(axis * sign)
                out.append(End(id: (sign > 0 ? "+" : "-") + name, axis: axis * sign,
                               point: CGPoint(x: size / 2 + CGFloat(seen.x) * reach,
                                              y: size / 2 - CGFloat(seen.y) * reach),
                               depth: seen.z, color: color, label: sign > 0 ? name : nil))
            }
        }
        return out.sorted { $0.depth < $1.depth }
    }
}
