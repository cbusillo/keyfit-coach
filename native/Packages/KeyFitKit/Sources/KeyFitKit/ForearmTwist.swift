import Foundation

/// How far a forearm is turned about its own length, from the headset: 0 with the palm facing in, as for a handshake, 90 with the palm flat down.
/// The turn happens along the whole forearm and shows at the hand: it is the line across the knuckles, seen along the forearm, against upright. The
/// hand's bend to the side or back does not change it, since only what lies across the forearm counts. An elbow lifted to the side tips the palm as well.
/// Not shown until it has been checked against known angles (cbusillo/keyfit-coach#43).
public struct ForearmTwist: Codable, Equatable, Sendable {
    public var degrees: Double
    /// The forearm's own slope, up toward the hand: past some 60 upright says nothing of a turn about it.
    public var slope: Double

    static let steepest = 60.0

    /// `points` are the hand's 21 world points (y up), `forearm` the forearm's wrist end and elbow end.
    public init?(side: HandSides.Side, points: [[Double]], forearm: [[Double]]) {
        guard points.count == 21, forearm.count == 2 else { return nil }
        func minus(_ a: [Double], _ b: [Double]) -> [Double] { zip(a, b).map(-) }
        func dot(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map(*).reduce(0, +) }
        func unit(_ a: [Double], atLeast: Double) -> [Double]? {
            let length = dot(a, a).squareRoot()
            return length > atLeast ? a.map { $0 / length } : nil
        }
        guard let arm = unit(minus(forearm[0], forearm[1]), atLeast: 0.05) else { return nil }
        /// What of it lies across the forearm.
        func across(_ a: [Double]) -> [Double] { zip(a, arm).map { $0 - $1 * dot(a, arm) } }
        slope = asin(min(1, max(-1, arm[1]))) * 180 / .pi
        guard abs(slope) < Self.steepest, let knuckles = unit(across(minus(points[17], points[5])), atLeast: 0.02), let down = unit(across([0, -1, 0]), atLeast: 0.1) else { return nil }
        let level = [down[1] * arm[2] - down[2] * arm[1], down[2] * arm[0] - down[0] * arm[2], down[0] * arm[1] - down[1] * arm[0]]
        degrees = atan2(dot(knuckles, level) * (side == .right ? 1 : -1), dot(knuckles, down)) * 180 / .pi
    }

    /// Over a lesson: the middle, and the range that holds half of the readings. nil for too few.
    public struct Usual: Codable, Equatable, Sendable {
        public var degrees: Double
        public var from: Double
        public var to: Double
        static let enough = 100

        public init?(_ readings: [Double]) {
            guard readings.count >= Self.enough else { return nil }
            let sorted = readings.sorted()
            (degrees, from, to) = (sorted[sorted.count / 2], sorted[sorted.count / 4], sorted[sorted.count * 3 / 4])
        }
    }
}
