import SwiftUI

/// The person's own joints over the live side picture: green where a part is right, orange with an arrow where it is to move, grey where it cannot be
/// told. The same judge as the figure, so the two never disagree.
public struct SeatOverlay: View {
    let body_: BodyPoints
    let hand: [[Double]]?
    let camera: CameraRole
    let off: [SeatFix: Double]

    public init(body: BodyPoints, hand: [[Double]]?, camera: CameraRole, off: [SeatFix: Double]) {
        (body_, self.hand, self.camera, self.off) = (body, hand, camera, off)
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
            line(at[.shoulder], at[.elbow], color(.upperArmForward, .upperArmBack))
            line(at[.elbow], at[.wrist], color(.forearmUp, .forearmDown))
            // The hand is drawn, not judged.
            if let hand, hand.count == 21 {
                line(CGPoint(x: hand[0][0] * area.width, y: hand[0][1] * area.height), CGPoint(x: hand[9][0] * area.width, y: hand[9][1] * area.height), .gray)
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
            case .upperArmForward: (.elbow, CGPoint(x: forward, y: 0))
            case .upperArmBack: (.elbow, CGPoint(x: -forward, y: 0))
            case .forearmDown: (.wrist, CGPoint(x: 0, y: 1))
            case .forearmUp: (.wrist, CGPoint(x: 0, y: -1))
            }
            guard let point = at[joint] else { return }
            let start = CGPoint(x: point.x + way.x * 14, y: point.y + way.y * 14), end = CGPoint(x: start.x + way.x * 36, y: start.y + way.y * 36), neck = CGPoint(x: end.x - way.x * 15, y: end.y - way.y * 15)
            context.stroke(Path { $0.addLines([start, neck]) }, with: .color(.orange), style: StrokeStyle(lineWidth: 8))
            context.fill(Path { $0.addLines([end, CGPoint(x: neck.x - way.y * 12, y: neck.y + way.x * 12), CGPoint(x: neck.x + way.y * 12, y: neck.y - way.x * 12)]) }, with: .color(.orange))
        }
    }
}
