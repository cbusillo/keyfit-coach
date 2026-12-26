import Foundation

/// Counts how often the left ball scrolls in the middle of typing, for the trial of it as a scroll wheel. A scroll with a key just before it
/// and another just after was hardly meant. Counts only, by day.
public struct StrayScrolls: Codable, Equatable, Sendable {
    /// A key this close on both sides makes a scroll a stray one.
    public static let nearMs = 1000.0
    /// Reports of one roll come closer together than this.
    public static let gapMs = 600.0

    public private(set) var rolls = 0
    public private(set) var strays = 0

    private var lastKeyMs: Double?
    private var roll: (startMs: Double, endMs: Double, afterKey: Bool)?
    private enum CodingKeys: CodingKey { case rolls, strays }

    public init() {}

    public static func == (a: Self, b: Self) -> Bool { a.rolls == b.rolls && a.strays == b.strays }

    public mutating func scrolled(ms: Double) {
        if let now = roll, ms - now.endMs < Self.gapMs {
            roll!.endMs = ms
        } else {
            rolls += 1
            roll = (ms, ms, lastKeyMs.map { ms - $0 < Self.nearMs } ?? false)
        }
    }

    public mutating func pressed(ms: Double) {
        if let done = roll, done.afterKey, ms - done.endMs < Self.nearMs { strays += 1 }
        roll = nil
        lastKeyMs = ms
    }
}
