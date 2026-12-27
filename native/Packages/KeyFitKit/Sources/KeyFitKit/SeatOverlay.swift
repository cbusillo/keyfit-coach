import SwiftUI

/// The person's own joints over the live side picture, each line with its angle beside it: green where it is right, orange where it is not, with one
/// arrow for the first thing to move. A line stands for its own angle and nothing else. The dot at the shoulder stands for how high they sit and whether
/// the shoulders are raised, and is grey while that is not known.
public struct SeatOverlay: View {
    let body_: BodyPoints
    let hand: [[Double]]?
    let camera: CameraRole
    let marks: SeatMarks
    let off: [SeatFix: Double]

    public init(body: BodyPoints, hand: [[Double]]?, camera: CameraRole, marks: SeatMarks, off: [SeatFix: Double] = [:]) {
        (body_, self.hand, self.camera, self.marks, self.off) = (body, hand, camera, marks, off)
    }

    private func color(_ part: SeatMarks.Part) -> Color { marks.sides[part].map { $0 == .right ? .green : .orange } ?? .gray }
    private var height: SeatFix? { [SeatFix.sitTaller, .shouldersDown].first { (off[$0] ?? 0) >= 1 } }

    public var body: some View {
        Canvas { context, area in
            let at = body_.points.mapValues { CGPoint(x: $0[0] * area.width, y: $0[1] * area.height) }, forward = camera == .left ? -1.0 : 1.0
            // On a small picture the numbers have to stay readable.
            let size = max(13, area.width / 42)
            func line(_ a: CGPoint?, _ b: CGPoint?, _ color: Color) {
                guard let a, let b else { return }
                context.stroke(Path { $0.addLines([a, b]) }, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                context.stroke(Path { $0.addLines([a, b]) }, with: .color(color), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
            }
            func dot(_ point: CGPoint?, _ color: Color) {
                guard let point else { return }
                context.fill(Path(ellipseIn: CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16)), with: .color(.white))
                context.fill(Path(ellipseIn: CGRect(x: point.x - 5.5, y: point.y - 5.5, width: 11, height: 11)), with: .color(color))
            }
            func number(_ part: SeatMarks.Part, _ point: CGPoint) {
                guard let degrees = marks.degrees[part] else { return }
                let whole = Int(degrees.rounded()), text = context.resolve(Text("\(whole)°").font(.system(size: size, weight: .bold, design: .rounded)).foregroundStyle(color(part)))
                let room = text.measure(in: area)
                context.fill(Path(roundedRect: CGRect(x: point.x - room.width / 2 - 5, y: point.y - room.height / 2 - 1, width: room.width + 10, height: room.height + 2), cornerRadius: 6), with: .color(.black.opacity(0.6)))
                context.draw(text, at: point)
            }
            func arrow(from point: CGPoint, _ way: CGPoint) {
                let start = CGPoint(x: point.x + way.x * 14, y: point.y + way.y * 14), end = CGPoint(x: start.x + way.x * 36, y: start.y + way.y * 36), neck = CGPoint(x: end.x - way.x * 15, y: end.y - way.y * 15)
                context.stroke(Path { $0.addLines([start, neck]) }, with: .color(.orange), style: StrokeStyle(lineWidth: 8))
                context.fill(Path { $0.addLines([end, CGPoint(x: neck.x - way.y * 12, y: neck.y + way.x * 12), CGPoint(x: neck.x + way.y * 12, y: neck.y - way.x * 12)]) }, with: .color(.orange))
            }
            func middle(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }

            // Straight up from the shoulder, where the ear would be at 0.
            if let shoulder = at[.shoulder], let ear = at[.ear] {
                context.stroke(Path { $0.addLines([shoulder, CGPoint(x: shoulder.x, y: ear.y - 26)]) }, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
            line(at[.ear], at[.shoulder], color(.head))
            line(at[.shoulder], at[.elbow], color(.upperArm))
            line(at[.elbow], at[.wrist], color(.forearm))
            if let hand, hand.count == 21 {
                let points = hand.map { CGPoint(x: $0[0] * area.width, y: $0[1] * area.height) }, side = marks.sides[.wrist]
                line(points[0], points[9], color(.wrist))
                number(.wrist, CGPoint(x: middle(points[0], points[9]).x, y: min(points[0].y, points[9].y) - size * 1.2))
                // Put right with the furniture, never by holding the hand differently: so the keys get the arrow, not the hand.
                if let side, side != .right {
                    let tips = [8, 12, 16, 20].map { points[$0] }, keys = CGPoint(x: tips.map(\.x).reduce(0, +) / 4 + forward * 46, y: tips.map(\.y).max()! + 8)
                    let board = Path(roundedRect: CGRect(x: keys.x - 32, y: keys.y - 7, width: 64, height: 14), cornerRadius: 4)
                    context.fill(board, with: .color(.orange))
                    context.stroke(board, with: .color(.black.opacity(0.35)), lineWidth: 1.5)
                    for x in stride(from: -23.0, through: 23, by: 11.5) { context.fill(Path(CGRect(x: keys.x + x - 3.5, y: keys.y - 3.5, width: 7, height: 7)), with: .color(.black.opacity(0.55))) }
                    arrow(from: keys, CGPoint(x: 0, y: side == .over ? 1 : -1))
                }
            }
            dot(at[.ear], color(.head))
            dot(at[.shoulder], height != nil ? .orange : off[.sitTaller] == nil || off[.shouldersDown] == nil ? .gray : .green)
            dot(at[.elbow], color(.elbow))
            dot(at[.wrist], color(.wrist))
            // Behind the back and under the arm, clear of the body's own lines.
            if let ear = at[.ear], let shoulder = at[.shoulder] { number(.head, CGPoint(x: min(ear.x, shoulder.x) * (forward > 0 ? 1 : 0) + max(ear.x, shoulder.x) * (forward > 0 ? 0 : 1) - forward * size * 1.9, y: middle(ear, shoulder).y)) }
            if let shoulder = at[.shoulder], let elbow = at[.elbow] {
                number(.upperArm, CGPoint(x: middle(shoulder, elbow).x - forward * size * 1.9, y: middle(shoulder, elbow).y))
                number(.elbow, CGPoint(x: elbow.x - forward * size * 1.3, y: elbow.y + size * 1.4))
            }
            if let elbow = at[.elbow], let wrist = at[.wrist] { number(.forearm, CGPoint(x: middle(elbow, wrist).x, y: middle(elbow, wrist).y + size * 1.4)) }
            guard let (joint, way) = first(forward), let point = at[joint] else { return }
            arrow(from: point, way)
        }
    }

    /// The first thing to move and which way: the body, then the arms.
    private func first(_ forward: Double) -> (BodyPoints.Joint, CGPoint)? {
        let back = CGPoint(x: -forward, y: 0), up = CGPoint(x: 0, y: -1), down = CGPoint(x: 0, y: 1), upper = marks.degrees[.upperArm] ?? 0
        // Shoulders ahead of the elbows, with the hands on the keys: it is the body that moves, and the head comes with it.
        if marks.sides[.upperArm] == .under || marks.sides[.elbow] == .under && upper < 0 { return (.shoulder, back) }
        if marks.sides[.head] == .over { return (.ear, back) }
        if height == .sitTaller { return (.ear, up) }
        if height == .shouldersDown { return (.shoulder, down) }
        if marks.sides[.upperArm] == .over || marks.sides[.elbow] == .over && upper > 0 { return (.elbow, back) }
        if marks.sides[.forearm] == .over || marks.sides[.elbow] == .under { return (.wrist, down) }
        if marks.sides[.forearm] == .under || marks.sides[.elbow] == .over { return (.wrist, up) }
        return nil
    }
}
