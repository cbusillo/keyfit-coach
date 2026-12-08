import KeyFitKit
import SwiftUI

/// Both halves to scale, as the tutor shows them on the Mac and in the headset: each key labelled for the current
/// layer, held keys green, the instruction's target orange (dim before it is due), and a second set blue.
struct KeyboardPictureView: View {
    let drawing: KeyboardDrawing
    let screen: TutorScreen

    private static var keyColor: Color {
        #if os(macOS)
        Color(nsColor: .controlBackgroundColor)
        #else
        Color.white.opacity(0.12)
        #endif
    }

    var body: some View {
        Canvas { context, size in
            let points = drawing.keys.flatMap(\.points) + drawing.balls.flatMap { ball in
                [[ball.center[0] - ball.radius, ball.center[1] - ball.radius], [ball.center[0] + ball.radius, ball.center[1] + ball.radius]]
            }
            let minX = points.map { $0[0] }.min() ?? 0, maxX = points.map { $0[0] }.max() ?? 1
            let minY = points.map { $0[1] }.min() ?? 0, maxY = points.map { $0[1] }.max() ?? 1
            let scale = min(size.width / (maxX - minX), size.height / (maxY - minY)) * 0.96
            let offsetX = (size.width - (maxX - minX) * scale) / 2, offsetY = (size.height - (maxY - minY) * scale) / 2
            // y grows toward the number row, which is up on screen.
            func at(_ p: [Double]) -> CGPoint { CGPoint(x: offsetX + (p[0] - minX) * scale, y: offsetY + (maxY - p[1]) * scale) }

            for ball in drawing.balls {
                let center = at(ball.center), radius = ball.radius * scale
                context.stroke(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                               with: .color(.secondary), lineWidth: 1.5)
            }
            let targets = Set(screen.targets), dim = Set(screen.dimTargets), others = Set(screen.otherTargets), pressed = Set(screen.pressed)
            for key in drawing.keys {
                var outline = Path()
                outline.addLines(key.points.map(at))
                outline.closeSubpath()
                let lit = screen.targetColors?[key.id].map { rgb in
                    Color(red: Double(rgb >> 16 & 0xFF) / 255, green: Double(rgb >> 8 & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
                } ?? .orange
                let fill: Color = targets.contains(key.id) ? lit : dim.contains(key.id) ? .orange.opacity(0.3)
                    : others.contains(key.id) ? .blue : pressed.contains(key.id) ? .green : Self.keyColor
                context.fill(outline, with: .color(fill))
                context.stroke(outline, with: .color(targets.contains(key.id) ? lit : .secondary), lineWidth: targets.contains(key.id) ? 3 : 1)
                if let label = screen.labels[key.id] {
                    context.draw(Text(label).font(.system(size: max(8, 4 * scale))).foregroundStyle(.primary), at: at(key.center))
                }
            }
        }
        .overlay(alignment: .topLeading) {
            Text(screen.layer).font(.headline).padding(6)
        }
    }
}
