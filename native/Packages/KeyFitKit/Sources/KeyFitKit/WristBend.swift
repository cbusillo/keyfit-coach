import Foundation

/// How far a wrist is bent, from the headset's hand points and forearm: sideways from the forearm's line, and up or
/// down. Straight is where the middle knuckle, the wrist and the forearm line up. How true the headset's forearm is has
/// to be checked against a wrist held straight before the numbers are trusted.
public struct WristBend: Codable, Equatable, Sendable {
    /// Degrees toward the little finger; negative toward the thumb.
    public var outward: Double
    /// Degrees the hand is bent back; negative when it is bent down.
    public var up: Double

    /// `points` are the hand's 21 world points (MediaPipe order), `forearm` the forearm's wrist end and elbow end.
    public init?(side: HandSides.Side, points: [[Double]], forearm: [[Double]]) {
        guard points.count == 21, forearm.count == 2 else { return nil }
        func minus(_ a: [Double], _ b: [Double]) -> [Double] { zip(a, b).map(-) }
        func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map(*).reduce(0, +) }
        func cross(_ a: [Double], _ b: [Double]) -> [Double] {
            [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
        }
        func unit(_ a: [Double]) -> [Double]? {
            let length = dot(a, a).squareRoot()
            return length > 1e-6 ? a.map { $0 / length } : nil
        }
        // The hand's own directions: along it, out of its back, and toward the little finger.
        guard let along = unit(minus(points[9], points[0])),
              let palmUp = unit(cross(minus(points[17], points[5]), along)),
              let arm = unit(minus(forearm[0], forearm[1])) else { return nil }
        let back = side == .right ? palmUp : palmUp.map { -$0 }
        guard let little = unit(side == .right ? cross(along, back) : cross(back, along)) else { return nil }
        outward = atan2(-dot(arm, little), dot(arm, along)) * 180 / .pi
        up = atan2(-dot(arm, back), dot(arm, along)) * 180 / .pi
    }

    init(outward: Double, up: Double) {
        self.outward = outward
        self.up = up
    }

    /// The middle of several readings, so a flicker of the tracking does not show.
    public static func middle(_ bends: [WristBend]) -> WristBend? {
        guard !bends.isEmpty else { return nil }
        func median(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        return WristBend(outward: median(bends.map(\.outward)), up: median(bends.map(\.up)))
    }

    public var words: String {
        String(format: "%.0f° %@, %.0f° %@", abs(outward), outward >= 0 ? "out" : "in", abs(up), up >= 0 ? "up" : "down")
    }
}
