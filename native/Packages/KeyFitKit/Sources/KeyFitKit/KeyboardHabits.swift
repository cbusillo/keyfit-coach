import Foundation

/// Tap-hold misfires, counted from the keyboard's own console. A layer-tap key types its key when tapped and turns
/// its layer on when held. The firmware sets no tap-hold options, so QMK's default applies: held past the tapping
/// term (200 ms) it is a hold, otherwise a tap. The board's LAYER lines say which it decided.
public enum TapHold {
    /// What one press of a layer-tap key turned out to be.
    public enum Outcome: String, Codable, Sendable {
        /// Tapped, nothing else pressed while it was down: its key was typed.
        case tap
        /// Held, and another key pressed and still down when it was let go: the layer was meant.
        case hold
        /// Held past the tapping term with no other key: the layer turned on and nothing was typed. A lost tap.
        case heldTooLong
        /// Held past the tapping term while rolling into the next key: that key got the layer, the tap was lost.
        case rollReadAsHold
        /// Let go before the tapping term with a whole key press inside: typed as a tap and a base-layer key, when
        /// the layer was probably meant.
        case quickHoldReadAsTap

        public var isMisfire: Bool { self == .heldTooLong || self == .rollReadAsHold || self == .quickHoldReadAsTap }
    }

    public struct Press: Equatable, Sendable {
        /// "row,col".
        public var key: String
        public var downMs: Double
        public var upMs: Double
        public var outcome: Outcome
        /// Other keys pressed while this one was down, in order.
        public var during: [String]
    }

    /// QMK's default tapping term.
    public static let defaultTappingTermMs = 200.0

    /// Every press of the layer-tap keys in `layers` ("row,col" to the layer each turns on), in board time order.
    public static func presses(_ lines: [KeyboardLine], layers: [String: Int]) -> [Press] {
        var mask: UInt32 = 1
        var open: [String: (downMs: Double, layerSeen: Bool, during: [String], released: [String: Double])] = [:]
        var otherDown: [String: Double] = [:]
        var presses: [Press] = []
        for line in lines {
            switch line {
            case let .layer(_, newMask, _):
                mask = newMask
                for (key, state) in open where mask & (1 << UInt32(layers[key]!)) != 0 && !state.layerSeen {
                    open[key]!.layerSeen = true
                }
            case let .key(row, col, pressed, at):
                let key = "\(row),\(col)"
                if layers[key] != nil {
                    if pressed {
                        open[key] = (at, mask & (1 << UInt32(layers[key]!)) != 0, [], [:])
                    } else if let state = open.removeValue(forKey: key) {
                        presses.append(Press(
                            key: key, downMs: state.downMs, upMs: at,
                            outcome: outcome(state.layerSeen, during: state.during, released: state.released, otherDown: otherDown),
                            during: state.during
                        ))
                    }
                } else if pressed {
                    otherDown[key] = at
                    for held in open.keys { open[held]!.during.append(key) }
                } else {
                    otherDown[key] = nil
                    for held in open.keys where open[held]!.during.contains(key) { open[held]!.released[key] = at }
                }
            default:
                break
            }
        }
        return presses.sorted { $0.downMs < $1.downMs }
    }

    private static func outcome(_ layerSeen: Bool, during: [String], released: [String: Double], otherDown: [String: Double]) -> Outcome {
        if layerSeen {
            guard !during.isEmpty else { return .heldTooLong }
            // A key still down when the layer key is let go was rolled into, not chorded with.
            let rolled = during.contains { otherDown[$0] != nil && released[$0] == nil }
            return rolled ? .rollReadAsHold : .hold
        }
        // A whole press inside a tap: the layer was probably wanted.
        return during.contains { released[$0] != nil } ? .quickHoldReadAsTap : .tap
    }

    public struct Count: Equatable, Sendable {
        public var presses = 0
        public var byOutcome: [Outcome: Int] = [:]
        public var misfires: Int { byOutcome.filter(\.key.isMisfire).map(\.value).reduce(0, +) }
        public var misfireRate: Double { presses == 0 ? 0 : Double(misfires) / Double(presses) }
    }

    /// Outcomes per key.
    public static func counts(_ presses: [Press]) -> [String: Count] {
        var counts: [String: Count] = [:]
        for press in presses {
            counts[press.key, default: Count()].presses += 1
            counts[press.key]!.byOutcome[press.outcome, default: 0] += 1
        }
        return counts
    }
}

/// Ball brushes: the ball nudged by accident while typing. The console sums each ball's motion over 50 ms (MOVE
/// lines). A brush is a short, small burst of motion close to a typing press, with no pointer button near it.
public enum BallBrush {
    public struct Burst: Equatable, Sendable {
        /// "L" or "R".
        public var side: HandSides.Side
        public var startMs: Double
        public var endMs: Double
        /// Summed |x| + |y| ball counts.
        public var counts: Int
    }

    /// First values, from about 170 recorded bursts on December 6: the median burst moved 15 (left) to 26 (right)
    /// counts. To be tuned on real typing sessions.
    public struct Limits: Sendable {
        public var gapMs = 100.0
        public var maxCounts = 30
        public var maxDurationMs = 250.0
        /// A typing press this close before or after makes a small burst a brush.
        public var nearPressMs = 400.0

        public init() {}
    }

    /// Bursts of motion per ball: MOVE lines no more than `gapMs` apart.
    public static func bursts(_ lines: [KeyboardLine], limits: Limits = Limits()) -> [Burst] {
        var bursts: [Burst] = []
        var current: [HandSides.Side: Burst] = [:]
        for line in lines {
            guard case let .move(side, x, y, at) = line else { continue }
            if var burst = current[side], at - burst.endMs <= limits.gapMs {
                burst.endMs = at
                burst.counts += abs(x) + abs(y)
                current[side] = burst
            } else {
                if let done = current[side] { bursts.append(done) }
                current[side] = Burst(side: side, startMs: at, endMs: at, counts: abs(x) + abs(y))
            }
        }
        bursts += current.values
        return bursts.sorted { $0.startMs < $1.startMs }
    }

    /// The bursts that look like brushes. `pointerKeys` are the "row,col" positions of mouse buttons and other
    /// pointer keys; a burst near one of those is pointing, not a brush.
    public static func brushes(_ lines: [KeyboardLine], pointerKeys: Set<String>, limits: Limits = Limits()) -> [Burst] {
        var typing: [Double] = [], pointing: [Double] = []
        for line in lines {
            guard case let .key(row, col, true, at) = line else { continue }
            if pointerKeys.contains("\(row),\(col)") { pointing.append(at) } else { typing.append(at) }
        }
        func near(_ times: [Double], _ burst: Burst) -> Bool {
            times.contains { $0 >= burst.startMs - limits.nearPressMs && $0 <= burst.endMs + limits.nearPressMs }
        }
        return bursts(lines, limits: limits).filter { burst in
            burst.counts <= limits.maxCounts && burst.endMs - burst.startMs <= limits.maxDurationMs
                && near(typing, burst) && !near(pointing, burst)
        }
    }
}
