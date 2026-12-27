import Foundation

/// Asks for flicks of the left ball, ten up and ten down, and keeps how each one went, whichever way that was: it is for finding how the thumb's
/// up lies against the ball's (cbusillo/keyfit-coach#46). It goes on by itself once a flick is over.
public struct BallFlicks: Sendable {
    public enum Way: String, Codable, Sendable { case up, down }

    public struct Flick: Codable, Equatable, Sendable {
        public var asked: Way
        /// Ball counts, as the keyboard reports them, up being minus.
        public var x: Int
        public var y: Int
        public var fromMs: Double
        public var toMs: Double
    }

    public static let each = 10
    static let plan = Array(repeating: Way.up, count: each) + Array(repeating: Way.down, count: each)
    /// Less than about 2 mm of roll is a thumb coming to rest.
    static let least = 120
    /// The ball has stopped, and the thumb has gone back for the next.
    static let quietMs = 450.0

    public private(set) var flicks: [Flick] = []
    private var now: Flick?

    public init() {}

    /// nil once all are done.
    public var asked: Way? { flicks.count < Self.plan.count ? Self.plan[flicks.count] : nil }
    public var share: Double { Double(flicks.count) / Double(Self.plan.count) }

    public mutating func moved(x: Int, y: Int, ms: Double) {
        settle(ms: ms)
        guard let asked else { return }
        var flick = now ?? Flick(asked: asked, x: 0, y: 0, fromMs: ms, toMs: ms)
        flick.x += x
        flick.y += y
        flick.toMs = ms
        now = flick
    }

    /// Called now and then, so the last flick ends without another.
    public mutating func settle(ms: Double) {
        guard let flick = now, ms - flick.toMs > Self.quietMs else { return }
        now = nil
        if hypot(Double(flick.x), Double(flick.y)) >= Double(Self.least) { flicks.append(flick) }
    }
}
