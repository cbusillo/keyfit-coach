import Foundation

/// Which finger pressed a key, seen by the headset: the fingertip nearest the pressed key on the placed keyboard, in
/// the pose the headset shows the hand `KeyboardPlacement.handLagMs` after the press. The keyboard says which key;
/// this says which finger.
///
/// Measured on December 7's recordings, each press judged against a placement it did not help make: the nearest
/// fingertip was the column's finger on 48 of 48 finger-key presses where the half was placed, and the next fingertip
/// was at least 8 mm farther on 43 of them. Those presses were made with the column's finger, so a wrong-finger
/// press has not been seen yet; until one has, a call that differs from the column's finger is a note, not a miss.
public struct FingerCall: Codable, Equatable, Sendable {
    public var key: String
    /// The press on the headset's clock; the Mac's recorder adds its Mac time.
    public var wallMs: Double
    public var finger: Finger
    /// The called fingertip's distance from the key, and the next nearest fingertip's.
    public var distanceMm: Double
    public var nextMm: Double

    /// From 0 to 1: 0 when no fingertip was on the key (within 20 mm), rising with how much farther the next
    /// fingertip was, 1 at 10 mm or more.
    public var confidence: Double { distanceMm <= 20 ? min(1, max(0, nextMm - distanceMm) / 10) : 0 }
    /// The fingertip was on the key, and the next one at least 8 mm farther.
    public var clear: Bool { confidence >= 0.8 }

    public init(key: String, wallMs: Double, finger: Finger, distanceMm: Double, nextMm: Double) {
        self.key = key
        self.wallMs = wallMs
        self.finger = finger
        self.distanceMm = distanceMm
        self.nextMm = nextMm
    }

    /// `points` are one hand's world points (21, MediaPipe order, metres) at the press; `spot` is the key's centre in
    /// the same world, from the placed keyboard.
    public static func call(key: String, wallMs: Double, points: [[Double]], spot: [Double]) -> FingerCall {
        func gap(_ finger: Finger) -> Double {
            let tip = points[finger.joints.last!]
            var sum = 0.0
            for axis in 0 ..< 3 { sum += (tip[axis] - spot[axis]) * (tip[axis] - spot[axis]) }
            return sum.squareRoot() * 1000
        }
        let near = Finger.allCases.map { ($0, gap($0)) }.sorted { $0.1 < $1.1 }
        return FingerCall(key: key, wallMs: wallMs, finger: near[0].0, distanceMm: near[0].1, nextMm: near[1].1)
    }
}

extension Finger: Codable {}
