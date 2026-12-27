import SwiftUI

/// Where each joint may be, against the person's saved position, and whether it is there now: for the live side picture. The ear and shoulder keep the
/// live cue's own limits, so with both in their zones the cue has nothing to say. The elbow and wrist are held to where they were.
public struct SeatZones: Equatable, Sendable {
    public enum Part: CaseIterable, Sendable { case ear, shoulder, elbow, wrist }

    /// How far outside, across and down, in upper arms, toward where it should not be; zero inside. nil when it cannot be judged.
    public private(set) var off: [Part: [Double]] = [:]
    /// Across and down in widths of the picture: least across, most across, least down, most down.
    public let ear: [Double], shoulder: [Double]
    public let elbow: [Double]?, wrist: [Double]
    /// The wrist is bent out of the setup's range.
    public private(set) var bent = false

    /// Behind the saved place and above it nothing is wrong; a zone has to end somewhere.
    static let behind = 0.15, above = 0.12
    /// How far the elbow and wrist may be from where they were; and from where on the hand is simply doing something else, such as using the mouse.
    static let armAcross = 0.14, armDown = 0.1, elsewhere = 0.5

    public init(good: GoodSeat, camera: CameraRole, body: BodyPoints?, wristUp: Double?) {
        let forward = camera == .left ? -1.0 : 1.0, arm = good.view.upperArm, lean = good.limit(.leaning)
        func across(_ x: Double) -> [Double] { [x - Self.behind * arm * forward, x + lean * arm * forward].sorted() }
        ear = across(good.view.ear) + [good.view.earDown - Self.above * arm, good.view.earDown + good.limit(.slouching) * arm]
        shoulder = across(good.view.shoulder) + [good.view.shoulderDown - good.limit(.shouldersUp) * arm, good.view.shoulderDown + Self.above * arm]
        func about(_ p: [Double]) -> [Double] { [p[0] - Self.armAcross * arm, p[0] + Self.armAcross * arm, p[1] - Self.armDown * arm, p[1] + Self.armDown * arm] }
        elbow = good.elbow.map(about)
        wrist = about(good.hand)
        guard let body else { return }
        func outside(_ point: [Double], _ zone: [Double]) -> [Double] {
            let x = point[0], y = point[1] * body.tall
            return [x < zone[0] ? x - zone[0] : max(0, x - zone[1]), y < zone[2] ? y - zone[2] : max(0, y - zone[3])].map { $0 / arm }
        }
        // Behind and above are never faults, only the edge of what is drawn.
        if let point = body.points[.ear], good.trusts(ear: body.earSureness ?? 0) {
            let away = outside(point, ear)
            off[.ear] = [away[0] * forward > 0 ? away[0] : 0, max(0, away[1])]
        }
        if let point = body.points[.shoulder] {
            let away = outside(point, shoulder), taller = body.points[.ear].map { (good.view.earDown - $0[1] * body.tall) / arm >= SeatCue.tallerIsFine } ?? false
            off[.shoulder] = [away[0] * forward > 0 ? away[0] : 0, taller ? 0 : min(0, away[1])]
        }
        if let point = body.points[.elbow], let elbow { off[.elbow] = outside(point, elbow) }
        if let point = body.points[.wrist] {
            let away = outside(point, wrist)
            if hypot(away[0], away[1]) < Self.elsewhere { off[.wrist] = away }
        }
        bent = off[.wrist] != nil && (wristUp.map { !SeatGuide.Target.wrist.range!.contains($0) } ?? false)
    }

    /// The body first: an arm out of place mostly follows from it.
    public var arrows: [Part] {
        let body = [Part.ear, .shoulder].filter(isOff)
        return body.isEmpty ? [Part.elbow, .wrist].filter(isOff) : body
    }

    public func isOff(_ part: Part) -> Bool { off[part].map { $0 != [0, 0] } ?? false }
}

/// The zones as soft bands, the person's own joints over them, green inside and orange outside with an arrow for the way back.
public struct SeatZonesOverlay: View {
    let zones: SeatZones
    let body_: BodyPoints
    let hand: [[Double]]?

    public init(zones: SeatZones, body: BodyPoints, hand: [[Double]]?) {
        self.zones = zones
        body_ = body
        self.hand = hand
    }

    public var body: some View {
        Canvas { context, area in
            let at = body_.points.mapValues { CGPoint(x: $0[0] * area.width, y: $0[1] * area.height) }
            func band(_ zone: [Double], _ part: SeatZones.Part) {
                let box = CGRect(x: zone[0] * area.width, y: zone[2] / body_.tall * area.height, width: (zone[1] - zone[0]) * area.width, height: (zone[3] - zone[2]) / body_.tall * area.height)
                let shape = Path(roundedRect: box, cornerRadius: min(box.width, box.height) * 0.45)
                context.fill(shape, with: .color(.green.opacity(0.28)))
                context.stroke(shape, with: .color(.green.opacity(0.7)), lineWidth: 1.5)
            }
            band(zones.ear, .ear)
            band(zones.shoulder, .shoulder)
            if let elbow = zones.elbow { band(elbow, .elbow) }
            band(zones.wrist, .wrist)
            func color(_ parts: SeatZones.Part...) -> Color { parts.contains(where: zones.isOff) ? .orange : parts.allSatisfy { zones.off[$0] == nil } ? .gray : .green }
            func line(_ a: CGPoint?, _ b: CGPoint?, _ color: Color) {
                guard let a, let b else { return }
                context.stroke(Path { $0.addLines([a, b]) }, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                context.stroke(Path { $0.addLines([a, b]) }, with: .color(color), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
            }
            line(at[.ear], at[.shoulder], color(.ear, .shoulder))
            line(at[.shoulder], at[.elbow], color(.shoulder, .elbow))
            line(at[.elbow], at[.wrist], color(.elbow, .wrist))
            if let hand, hand.count == 21 {
                let points = [0, 9].map { CGPoint(x: hand[$0][0] * area.width, y: hand[$0][1] * area.height) }
                line(points[0], points[1], zones.bent ? .orange : color(.wrist))
            }
            for (part, joint) in [(SeatZones.Part.ear, BodyPoints.Joint.ear), (.shoulder, .shoulder), (.elbow, .elbow), (.wrist, .wrist)] {
                guard let point = at[joint] else { continue }
                let dot = Path(ellipseIn: CGRect(x: point.x - 7, y: point.y - 7, width: 14, height: 14))
                context.fill(dot, with: .color(color(part)))
                context.stroke(dot, with: .color(.white), lineWidth: 2)
                guard zones.arrows.contains(part), let off = zones.off[part] else { continue }
                // Straight to the zone. The one way that is out counts double, so a head that has dropped is sent up more than back, as the figure does.
                let up = off[1] * 2, length = max(0.0001, hypot(off[0], up)), way = CGPoint(x: -off[0] / length, y: -up / length)
                let start = CGPoint(x: point.x + way.x * 14, y: point.y + way.y * 14), end = CGPoint(x: start.x + way.x * 36, y: start.y + way.y * 36)
                let neck = CGPoint(x: end.x - way.x * 15, y: end.y - way.y * 15)
                context.stroke(Path { $0.addLines([start, neck]) }, with: .color(.orange), style: StrokeStyle(lineWidth: 8))
                context.fill(Path { $0.addLines([end, CGPoint(x: neck.x - way.y * 12, y: neck.y + way.x * 12), CGPoint(x: neck.x + way.y * 12, y: neck.y - way.x * 12)]) }, with: .color(.orange))
            }
        }
    }
}
