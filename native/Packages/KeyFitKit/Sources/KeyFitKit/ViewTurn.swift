import Foundation

/// Whether the camera above the keys is mounted the other way round: the hands then come in from the top of its picture and point down it. The camera
/// turns its picture, before anything looks at it, so left and right and every point are as they should be.
public struct ViewTurn: Sendable {
    /// Both hands for this long; one alone, which may be a hand reaching for the phone, for longer.
    static let bothMs = 1500.0, oneMs = 4000.0
    /// Seen less often than this, it begins anew.
    static let gapMs = 500.0

    private var since: Double?
    private var last = 0.0

    public init() {}

    /// A hand's points in the picture, across and down: it points down it, more than to a side.
    public static func pointsDown(_ hand: [[Double]], aspect: Double) -> Bool {
        guard hand.count == 21 else { return false }
        let down = hand[9][1] - hand[0][1], across = (hand[9][0] - hand[0][0]) * aspect
        return down > abs(across)
    }

    /// One look at the hands. True once the picture is the wrong way up for certain; it then begins anew.
    public mutating func add(_ hands: [[[Double]]], aspect: Double, ms: Double) -> Bool {
        guard !hands.isEmpty else { return false }
        guard hands.allSatisfy({ Self.pointsDown($0, aspect: aspect) }) else {
            since = nil
            return false
        }
        if ms - last > Self.gapMs { since = nil }
        last = ms
        since = since ?? ms
        guard ms - since! >= (hands.count > 1 ? Self.bothMs : Self.oneMs) else { return false }
        since = nil
        return true
    }
}
