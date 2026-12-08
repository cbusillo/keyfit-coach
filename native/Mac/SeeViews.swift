import AppKit
import KeyFitKit
import SwiftUI

/// Both halves to scale with the tutor's screen on them: the same picture the headset shows (KeyboardPictureView).
struct KeyboardView: View {
    let station: Station

    var body: some View {
        if let drawing = station.drawing {
            KeyboardPictureView(drawing: drawing, screen: station.screen).frame(minHeight: 240)
        } else {
            Text("No keyboard drawing: set the firmware folder with keyfit://settings?firmware=<keyfit-coach checkout>.").foregroundStyle(.secondary)
        }
    }
}

/// One camera's live picture with the tracked hand drawn over it in the finger colors. The picture is only in memory.
struct CameraPictureView: View {
    let row: DeviceRow
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(row.key.name + (row.role.map { " (\($0.rawValue))" } ?? "")).font(.subheadline.bold())
                Spacer()
                Picker("Right hand on the", selection: Binding(
                    get: { row.handSides?.rightHandOn },
                    set: { side in station.setHandSides(side.map { HandSides(rightHandOn: $0) }, for: row) }
                )) {
                    Text("Right hand: not set").tag(HandSides.Side?.none)
                    Text("Right hand on the left of the picture").tag(HandSides.Side?.some(.left))
                    Text("Right hand on the right of the picture").tag(HandSides.Side?.some(.right))
                }
                .labelsHidden()
                .fixedSize()
            }
            ZStack {
                if let jpeg = row.picture, let image = NSImage(data: jpeg) {
                    // The hands drawn are the ones found in this very picture, placed on the fitted image.
                    GeometryReader { view in
                        let fit = PictureGeometry.fitted(imageWidth: image.size.width, imageHeight: image.size.height,
                                                         inWidth: view.size.width, height: view.size.height)
                        ZStack(alignment: .topLeading) {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                                .frame(width: view.size.width, height: view.size.height)
                            Canvas { context, _ in
                                for tracked in row.pictureHands { draw(tracked, in: fit, context: &context) }
                            }
                        }
                    }
                    .aspectRatio(image.size.width / max(image.size.height, 1), contentMode: .fit)
                } else {
                    Rectangle().fill(.black).aspectRatio(16 / 9, contentMode: .fit)
                        .overlay(Text(row.connected ? "Waiting for a picture" : "Not connected").foregroundStyle(.white))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let delay = row.pictureDelayMs {
                    Text(String(format: "%.0f ms behind", delay)).font(.caption.monospacedDigit())
                        .padding(4).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white).padding(4)
                }
            }
            .overlay(alignment: .top) {
                if row.connected, row.camera?.running == true, row.picture != nil, row.pictureHands.isEmpty {
                    Text(" No hand ").font(.headline).foregroundStyle(.white).background(.red, in: RoundedRectangle(cornerRadius: 6)).padding(6)
                }
            }
        }
    }
}

extension CameraPictureView {
    /// One hand: palm, bones and points in the finger colors, tagged R, L or ? by the camera's setup.
    func draw(_ tracked: TrackedHand, in fit: PictureGeometry.Rect, context: inout GraphicsContext) {
        let hand = tracked.landmarks
        guard hand.count == 21 else { return }
        func at(_ p: [Double]) -> CGPoint { let placed = PictureGeometry.place(p, in: fit); return CGPoint(x: placed.x, y: placed.y) }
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
            context.stroke(bones, with: .color(color(finger)), lineWidth: 2)
        }
        for (index, point) in hand.enumerated() {
            let radius = index == HandJoint.thumbTip.rawValue ? 5.0 : 2.5
            let p = at(point)
            context.fill(Path(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)), with: .color(color(Finger.of(joint: index))))
        }
        let tag = row.handSides?.hand(tracked).map { $0 == .right ? "R" : "L" } ?? "?"
        context.draw(Text(tag).font(.headline.bold()).foregroundStyle(.white), at: at(hand[0]).applying(.init(translationX: 0, y: 14)))
    }
}
