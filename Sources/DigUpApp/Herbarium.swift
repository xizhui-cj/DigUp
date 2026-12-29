import SwiftUI

/// A small printer's ornament drawn at its final point size.
struct Herbarium: View {
    var body: some View {
        Canvas { context, _ in
            let ink = SearchInk.accent
            var stem = Path()
            stem.move(to: CGPoint(x: 3, y: 61))
            stem.addCurve(to: CGPoint(x: 84, y: 18), control1: CGPoint(x: 25, y: 44),
                          control2: CGPoint(x: 56, y: 38))
            stem.addCurve(to: CGPoint(x: 3, y: 62.5), control1: CGPoint(x: 56, y: 39),
                          control2: CGPoint(x: 25, y: 46))
            stem.closeSubpath()
            context.fill(stem, with: .color(ink))

            // Each blade has a bent midrib and a bank of fine strokes on the shaded side.
            func leaf(_ x: CGFloat, _ y: CGFloat, _ dx: CGFloat, _ dy: CGFloat,
                      width: CGFloat, bend: CGFloat) {
                var plate = context
                plate.translateBy(x: x, y: y)
                plate.rotate(by: .radians(atan2(dy, dx)))
                let length = hypot(dx, dy)
                func point(_ t: CGFloat, _ side: CGFloat = 0) -> CGPoint {
                    CGPoint(x: length * t, y: 4 * t * (1 - t) * (bend + side * width))
                }

                var blade = Path()
                blade.move(to: .zero)
                blade.addQuadCurve(to: point(1), control: CGPoint(x: length / 2, y: 2 * (bend - width)))
                blade.addQuadCurve(to: .zero, control: CGPoint(x: length / 2, y: 2 * (bend + width)))
                plate.fill(blade, with: .color(ink.opacity(0.09)))
                plate.stroke(blade, with: .color(ink), lineWidth: 0.75)
                var veins = Path()
                veins.move(to: .zero)
                veins.addQuadCurve(to: point(1), control: CGPoint(x: length / 2, y: 2 * bend))
                for t in stride(from: CGFloat(0.08), through: 0.80, by: 1.6 / length) {
                    veins.move(to: point(t))
                    veins.addQuadCurve(to: point(t + 0.16, 1), control: point(t + 0.10, 0.35))
                }
                plate.stroke(veins, with: .color(ink.opacity(0.85)), lineWidth: 0.5)
            }

            leaf(19, 51, 4, -31, width: 3.8, bend: -2)
            leaf(24, 49, 33, 5, width: 4.1, bend: 2.8)
            leaf(37, 43, 10, -36, width: 4.5, bend: -3)
            leaf(47, 38, 36, 3, width: 4.3, bend: -1.5)
            leaf(56, 34, 12, -32, width: 3.8, bend: -2.8)
            leaf(67, 29, 36, -2, width: 3.8, bend: -2)
            leaf(73, 25, 13, -22, width: 2.9, bend: -1.8)
            leaf(82, 19, 28, -13, width: 3.6, bend: -1.8)
        }
        .frame(width: 112, height: 64)
        .accessibilityHidden(true)
    }
}
