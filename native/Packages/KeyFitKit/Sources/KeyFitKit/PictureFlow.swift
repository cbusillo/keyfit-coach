import Foundation

/// Keeps a slow link from filling with old pictures. A picture is made only once the Mac has the last one, so none ever waits and the hand points,
/// sent as they come, are never far behind one. Left to queue, an iPhone's pictures once put everything it sent twelve seconds behind. While
/// pictures take long to arrive they are made smaller, and grow back once they do not.
public struct PictureFlow: Sendable {
    /// Of the width asked for. Each step is about half the data.
    static let sizes = [1.0, 0.7, 0.5, 0.36]
    static let slowMs = 150.0, slowInARow = 5
    /// Room for the next size up, which takes about twice as long.
    static let quickMs = 60.0
    /// So many more quick ones than late, at fifteen a second, before a larger size is tried; more each time that was too much. A late one takes
    /// back two: on a busy Mac there is always one now and then.
    static let quickNeeded = [100, 300, 1200]
    static let grewLatelyMs = 10_000.0
    /// No word of a picture in this time: a Mac from before it gave any, or one lost on the way.
    static let lostMs = 2000.0

    private var out: (captureS: Double, ms: Double)?
    private var size = 0
    private var slow = 0
    private var quick = 0
    private var grewMs: Double?
    private var wait = 0

    public init() {}

    public var scale: Double { Self.sizes[size] }

    public func isFree(ms: Double) -> Bool { out.map { ms - $0.ms > Self.lostMs } ?? true }

    public mutating func sent(captureS: Double, ms: Double) {
        // Still no word of the last one: lost, or far too large for the link.
        if out != nil { shrink(ms: ms) }
        out = (captureS, ms)
    }

    /// The Mac has it.
    public mutating func arrived(captureS: Double, ms: Double) {
        guard let last = out, last.captureS == captureS else { return }
        out = nil
        let took = ms - last.ms
        slow = took > Self.slowMs ? slow + 1 : 0
        quick = took < Self.quickMs ? quick + 1 : max(0, quick - 2)
        if slow >= Self.slowInARow { shrink(ms: ms) } else if quick >= Self.quickNeeded[wait], size > 0 {
            (size, quick, grewMs) = (size - 1, 0, ms)
        }
    }

    private mutating func shrink(ms: Double) {
        (slow, quick) = (0, 0)
        guard size < Self.sizes.count - 1 else { return }
        // Too much right after growing: the next try waits longer.
        if let grewMs, ms - grewMs < Self.grewLatelyMs { wait = min(wait + 1, Self.quickNeeded.count - 1) }
        size += 1
    }

    /// The link is gone, and what was on it.
    public mutating func forget() { out = nil }
}

/// Whether a device has fallen so far behind that starting its connection afresh is quicker: what waits on it goes with the old one.
struct LinkLag {
    static let behindMs = 500.0, inARow = 4
    /// Not at once again, and hardly ever while it does not help.
    static let restMs = 15_000.0, longRestMs = 120_000.0

    private var behind = 0
    private var lastMs = -Double.infinity
    private var tries = 0

    /// `roundTripMs`: how long a question took to be answered, or has waited so far. True when the connection should start afresh.
    mutating func add(roundTripMs: Double, ms: Double) -> Bool {
        guard roundTripMs > Self.behindMs else {
            behind = 0
            // Well again for a while: a later fault is a new one.
            if ms - lastMs > Self.restMs { tries = 0 }
            return false
        }
        behind += 1
        guard behind >= Self.inARow, ms - lastMs > (tries < 2 ? Self.restMs : Self.longRestMs) else { return false }
        (behind, lastMs) = (0, ms)
        tries += 1
        return true
    }
}
