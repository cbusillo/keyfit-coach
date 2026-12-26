import AppKit
import KeyFitKit
import SwiftUI

/// Both halves to scale with the tutor's screen on them: the same picture the headset shows (KeyboardPictureView).
struct KeyboardView: View {
    let station: Station

    var body: some View {
        if let drawing = station.drawing {
            KeyboardPictureView(drawing: drawing, screen: station.screen).frame(minHeight: 400)
        } else {
            Text("No keyboard drawing: set the firmware folder with keyfit://settings?firmware=<keyfit-coach checkout>.").foregroundStyle(.secondary)
        }
    }
}

/// The headset sends where the joints of the hands are and no picture: this draws them as seen from above.
struct HeadsetHandsView: View {
    let row: DeviceRow
    /// The part of the room shown, in metres across.
    private static let across = 0.7

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                let seen = row.connected ? row.handsInView : []
                Canvas { context, size in
                    let hands = row.handJoints.filter { seen.contains($0.key) && $0.value.count == 21 }
                    guard !hands.isEmpty else { return }
                    let wrists = hands.values.map { $0[0] }
                    let middle = [0, 2].map { axis in wrists.map { $0[axis] }.reduce(0, +) / Double(wrists.count) }
                    // Turned so the hands are side by side, whichever way the person faces.
                    let yaw = hands[.left].flatMap { left in hands[.right].flatMap { PicturePlace(left: left[0], right: $0[0])?.yaw } } ?? 0
                    let scale = size.width / Self.across
                    func at(_ p: [Double]) -> CGPoint {
                        let x = p[0] - middle[0], z = p[2] - middle[1]
                        return CGPoint(x: size.width / 2 + (x * cos(yaw) - z * sin(yaw)) * scale, y: size.height * 0.7 + (x * sin(yaw) + z * cos(yaw)) * scale)
                    }
                    for hand in hands.values { drawHand(hand, at: at, context: &context) }
                }
                .background(.black)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(alignment: .top) {
                    Text(words(seen)).font(.caption).foregroundStyle(.white).padding(6)
                }
            }
        }
    }

    private func words(_ seen: Set<HandSides.Side>) -> String {
        guard row.connected else { return "Not connected: " + row.status }
        let hands = seen.count == 2 ? "both hands" : seen.first.map { "your \($0.rawValue) hand" } ?? "no hand"
        return "Hand positions, no picture. Sees \(hands)."
    }
}

/// Palm, bones and points of one hand, in the finger colours.
private func drawHand(_ hand: [[Double]], at: ([Double]) -> CGPoint, context: inout GraphicsContext) {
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
}

/// One camera's live picture with the tracked hand drawn over it in the finger colors. The picture is only in memory.
struct CameraPictureView: View {
    let row: DeviceRow
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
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
                                for tracked in row.role?.watchesHands ?? true ? row.pictureHands : [] { draw(tracked, in: fit, context: &context) }
                            }
                        }
                    }
                    .aspectRatio(image.size.width / max(image.size.height, 1), contentMode: .fit)
                } else {
                    Rectangle().fill(.black).aspectRatio(16 / 9, contentMode: .fit)
                        .overlay(Text(!row.connected ? "Not connected" : row.camera?.running == true ? "Waiting for a picture" : "Camera off").foregroundStyle(.white))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if let delay = row.pictureDelayMs {
                    Text(String(format: "%.0f ms behind", delay)).font(.caption.monospacedDigit())
                        .padding(4).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(.white).padding(4)
                }
            }
            .overlay(alignment: .top) {
                if row.connected, row.camera?.running == true, row.picture != nil, row.pictureHands.isEmpty, row.role?.watchesHands ?? true {
                    Text(" No hand ").font(.headline).foregroundStyle(.white).background(.red, in: RoundedRectangle(cornerRadius: 6)).padding(6)
                }
            }
            if row.role?.watchesHands ?? true {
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
        }
    }
}

extension CameraPictureView {
    /// One hand: palm, bones and points in the finger colors, tagged R, L or ? by the camera's setup.
    func draw(_ tracked: TrackedHand, in fit: PictureGeometry.Rect, context: inout GraphicsContext) {
        let hand = tracked.landmarks
        guard hand.count == 21 else { return }
        func at(_ p: [Double]) -> CGPoint { let placed = PictureGeometry.place(p, in: fit); return CGPoint(x: placed.x, y: placed.y) }
        drawHand(hand, at: at, context: &context)
        let tag = row.handSides?.hand(tracked).map { $0 == .right ? "R" : "L" } ?? "?"
        context.draw(Text(tag).font(.headline.bold()).foregroundStyle(.white), at: at(hand[0]).applying(.init(translationX: 0, y: 14)))
    }
}

/// Each device with what it sees, its state and its controls.
struct CamerasView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if station.rows.isEmpty {
                Text("No camera approved yet. Connect an iPhone or iPad, then use Look for devices at the top.").foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 440), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                ForEach(station.rows) { row in
                    VStack(alignment: .leading, spacing: 8) {
                        if row.role == .headset { HeadsetHandsView(row: row) } else { CameraPictureView(row: row, station: station) }
                        DeviceView(row: row, station: station)
                    }
                }
            }
            if !station.candidates.isEmpty {
                Divider()
                Text("Waiting for approval").font(.headline)
                ForEach(station.candidates) { candidate in
                    HStack {
                        Text(candidate.model)
                        Spacer()
                        Button("Approve") { Task { await station.approve(candidate) } }
                    }
                }
            }
        }
        .font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
