import Foundation

/// Whether a headset is on a head, from how it moves: visionOS does not tell apps, and one left on a desk went on reporting a hand. A head
/// is never still: over ten seconds the stillest one recorded moved 4 mm and turned 1.2 degrees.
public struct WornSignal: Sendable {
    public static let moveMm = 1.5
    public static let turnDegrees = 0.4
    public static let stillMs = 10_000.0
    /// Moves within that time before it counts as put on: a knock on the desk or a slow drift is one or two.
    public static let movesToStart = 4

    public private(set) var worn = false
    private var from: (position: [Double], forward: [Double])?
    private var moves: [Double] = []

    public init() {}

    /// `position` in metres; `forward` of length 1. Without a position nothing has moved, so it is soon no longer worn.
    public mutating func add(ms: Double, position: [Double]?, forward: [Double]?) {
        if let position, let forward {
            if let from {
                let mm = zip(position, from.position).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot() * 1000
                let turn = acos(min(1, max(-1, zip(forward, from.forward).map(*).reduce(0, +)))) * 180 / .pi
                if mm > Self.moveMm || turn > Self.turnDegrees {
                    moves.append(ms)
                    self.from = (position, forward)
                }
            } else { from = (position, forward) }
        }
        moves.removeAll { ms - $0 > Self.stillMs }
        worn = moves.count >= (worn ? 1 : Self.movesToStart)
    }
}
