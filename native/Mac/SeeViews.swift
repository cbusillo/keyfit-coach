import AppKit
import KeyFitKit
import SwiftUI

/// Both halves to scale, labelled from the keymap on the keyboard for the current layer. A held key lights green;
/// the instruction's target lights orange.
struct KeyboardView: View {
    let station: Station

    var body: some View {
        if let drawing = station.drawing {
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
                for key in drawing.keys {
                    var outline = Path()
                    outline.addLines(key.points.map(at))
                    outline.closeSubpath()
                    let fill: Color = station.targets.contains(key.id) ? .orange : station.pressedKeys.contains(key.id) ? .green : Color(nsColor: .controlBackgroundColor)
                    context.fill(outline, with: .color(fill))
                    context.stroke(outline, with: .color(station.targets.contains(key.id) ? .orange : .secondary), lineWidth: station.targets.contains(key.id) ? 3 : 1)
                    let label = station.label(row: key.row, col: key.col)
                    if !label.isEmpty {
                        context.draw(Text(label).font(.system(size: max(8, 4 * scale))).foregroundStyle(.primary), at: at(key.center))
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                Text(layerName).font(.headline).padding(6)
            }
            .frame(minHeight: 240)
        } else {
            Text("No keyboard drawing: start the Mac app with -firmware <keyfit-coach checkout>.").foregroundStyle(.secondary)
        }
    }

    private var layerName: String {
        ["Base", "Nav", "Sym", "Mouse"].indices.contains(station.currentLayer)
            ? ["Base", "Nav", "Sym", "Mouse"][station.currentLayer] + " layer" : "Layer \(station.currentLayer)"
    }
}

/// One camera's live picture with the tracked hand drawn over it in the finger colors. The picture is only in memory.
struct CameraPictureView: View {
    let row: DeviceRow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.key.name + (row.role.map { " (\($0.rawValue))" } ?? "")).font(.subheadline.bold())
            ZStack {
                if let jpeg = row.picture, let image = NSImage(data: jpeg) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Rectangle().fill(.black).aspectRatio(16 / 9, contentMode: .fit)
                        .overlay(Text(row.connected ? "Waiting for a picture" : "Not connected").foregroundStyle(.white))
                }
                Canvas { context, size in
                    guard let hand = row.hand, hand.count == 21 else { return }
                    func at(_ p: [Double]) -> CGPoint { CGPoint(x: p[0] * size.width, y: p[1] * size.height) }
                    func color(_ finger: Finger?) -> Color {
                        guard let finger else { return .white }
                        return Color(red: Double(finger.rgb >> 16 & 0xFF) / 255, green: Double(finger.rgb >> 8 & 0xFF) / 255, blue: Double(finger.rgb & 0xFF) / 255)
                    }
                    var palm = Path()
                    for (a, b) in Finger.palmBones { palm.move(to: at(hand[a])); palm.addLine(to: at(hand[b])) }
                    context.stroke(palm, with: .color(.white.opacity(0.8)), lineWidth: 2)
                    for finger in Finger.allCases {
                        var bones = Path()
                        for (a, b) in finger.bones { bones.move(to: at(hand[a])); bones.addLine(to: at(hand[b])) }
                        context.stroke(bones, with: .color(color(finger)), lineWidth: 3)
                    }
                    for (index, point) in hand.enumerated() {
                        let radius = index == HandJoint.thumbTip.rawValue ? 6.0 : 3.0
                        let p = at(point)
                        context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)),
                                     with: .color(color(Finger.of(joint: index))))
                    }
                }
            }
            .overlay(alignment: .top) {
                if row.connected, row.camera?.running == true, row.hand == nil {
                    Text(" No hand ").font(.headline).foregroundStyle(.white).background(.red, in: RoundedRectangle(cornerRadius: 6)).padding(6)
                }
            }
        }
    }
}

/// The mapping run's screen: it holds the keyboard focus so presses type nothing anywhere else.
struct LEDMappingView: View {
    let mapping: LEDMapping
    let station: Station

    var body: some View {
        VStack(spacing: 24) {
            Text("Press the glowing key").font(.largeTitle.bold())
            Text("If no key glows, wait: the next light comes in a few seconds.").foregroundStyle(.secondary)
            Text("Light \(mapping.index + 1) of \(LEDSender.count), \(mapping.found.count) keys found")
                .font(.title3.monospacedDigit())
            if !mapping.lastPress.isEmpty { Text("Last key: row and column \(mapping.lastPress)").foregroundStyle(.secondary) }
            Button("Stop") { mapping.stop(station) }
        }
        .padding(40)
        .frame(minWidth: 600, minHeight: 360)
    }
}
