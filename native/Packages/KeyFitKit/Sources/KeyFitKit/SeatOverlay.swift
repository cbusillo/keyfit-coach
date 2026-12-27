import SwiftUI

/// The person's own joints over the live side picture: green where a part is right, orange with an arrow where it is to move, grey where it cannot be
/// told. The same judge as the figure, so the two never disagree.
public struct SeatOverlay: View {
    let body_: BodyPoints
    let hand: [[Double]]?
    let camera: CameraRole
    let off: [SeatFix: Double]
    let wrist: WristMark.Way?

    public init(body: BodyPoints, hand: [[Double]]?, camera: CameraRole, off: [SeatFix: Double], wrist: WristMark.Way? = nil) {
        (body_, self.hand, self.camera, self.off, self.wrist) = (body, hand, camera, off, wrist)
    }

    public var body: some View {
        Canvas { context, area in
            let at = body_.points.mapValues { CGPoint(x: $0[0] * area.width, y: $0[1] * area.height) }, forward = camera == .left ? -1.0 : 1.0
            func color(_ fixes: SeatFix...) -> Color { fixes.contains { (off[$0] ?? 0) >= 1 } ? .orange : fixes.allSatisfy { off[$0] == nil } ? .gray : .green }
            func line(_ a: CGPoint?, _ b: CGPoint?, _ color: Color) {
                guard let a, let b else { return }
                context.stroke(Path { $0.addLines([a, b]) }, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                context.stroke(Path { $0.addLines([a, b]) }, with: .color(color), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
            }
            line(at[.ear], at[.shoulder], color(.headBack, .sitTaller, .shouldersDown))
            line(at[.shoulder], at[.elbow], color(.moveBack, .upperArmBack))
            line(at[.elbow], at[.wrist], color(.forearmUp, .forearmDown))
            func arrow(from point: CGPoint, _ way: CGPoint) {
                let start = CGPoint(x: point.x + way.x * 14, y: point.y + way.y * 14), end = CGPoint(x: start.x + way.x * 36, y: start.y + way.y * 36), neck = CGPoint(x: end.x - way.x * 15, y: end.y - way.y * 15)
                context.stroke(Path { $0.addLines([start, neck]) }, with: .color(.orange), style: StrokeStyle(lineWidth: 8))
                context.fill(Path { $0.addLines([end, CGPoint(x: neck.x - way.y * 12, y: neck.y + way.x * 12), CGPoint(x: neck.x + way.y * 12, y: neck.y - way.x * 12)]) }, with: .color(.orange))
            }
            if let hand, hand.count == 21 {
                let points = hand.map { CGPoint(x: $0[0] * area.width, y: $0[1] * area.height) }
                line(points[0], points[9], wrist == nil ? .gray : wrist == .straight ? .green : .orange)
                // Put right with the furniture, never by holding the hand differently: so the keys get the arrow, not the hand.
                if let wrist, wrist != .straight {
                    let down = wrist == .up ? 1.0 : -1.0, tips = [8, 12, 16, 20].map { points[$0] }, low = tips.map(\.y).max()!
                    let keys = CGPoint(x: tips.map(\.x).reduce(0, +) / 4 + forward * 46, y: low + 8)
                    let board = Path(roundedRect: CGRect(x: keys.x - 32, y: keys.y - 7, width: 64, height: 14), cornerRadius: 4)
                    context.fill(board, with: .color(.orange))
                    context.stroke(board, with: .color(.black.opacity(0.35)), lineWidth: 1.5)
                    for x in stride(from: -23.0, through: 23, by: 11.5) { context.fill(Path(CGRect(x: keys.x + x - 3.5, y: keys.y - 3.5, width: 7, height: 7)), with: .color(.black.opacity(0.55))) }
                    arrow(from: keys, CGPoint(x: 0, y: down))
                }
            }
            for joint in [BodyPoints.Joint.ear, .shoulder, .elbow, .wrist] {
                guard let point = at[joint] else { continue }
                let dot = Path(ellipseIn: CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14))
                context.fill(dot, with: .color(.white))
            }
            guard let worst = off.filter({ $0.value >= 1 }).max(by: { ($0.key.isBody ? 1 : 0, $0.value) < ($1.key.isBody ? 1 : 0, $1.value) })?.key else { return }
            let (joint, way): (BodyPoints.Joint, CGPoint) = switch worst {
            case .headBack: (.ear, CGPoint(x: -forward, y: 0))
            case .sitTaller: (.ear, CGPoint(x: 0, y: -1))
            case .shouldersDown: (.shoulder, CGPoint(x: 0, y: 1))
            case .moveBack: (.shoulder, CGPoint(x: -forward, y: 0))
            case .upperArmBack: (.elbow, CGPoint(x: -forward, y: 0))
            case .forearmDown: (.wrist, CGPoint(x: 0, y: 1))
            case .forearmUp: (.wrist, CGPoint(x: 0, y: -1))
            }
            guard let point = at[joint] else { return }
            arrow(from: point, way)
        }
    }
}
