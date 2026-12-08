import Foundation

/// The thumb test: each trial lights one thumb key dim, waits for the hand to be in its start position, then lights
/// it bright for Go after a random 0.7 to 1.5 s, and times the press. Rounds alternate right and left, each with its
/// keys shuffled. On the right the thumb starts on the ball (nudging it arms the trial); on the left it starts
/// holding the 10° key, and its move time runs from letting that key go.
public enum ThumbTest {
    public struct Target: Codable, Equatable, Hashable, Sendable {
        public var side: HandSides.Side
        /// "row,col".
        public var key: String
        public var angle: Int

        public init(side: HandSides.Side, key: String, angle: Int) {
            self.side = side
            self.key = key
            self.angle = angle
        }
    }

    /// Presses per key before its rank means anything.
    public static let enoughPresses = 12
    public static let waitRange = 0.7 ... 1.5
    /// The left thumb's resting key: the 10° key on the main web.
    public static let leftRestAngle = 10

    /// `rounds` rounds per side, alternating right and left, each round every key once in a new order, never the same
    /// key twice in a row.
    public static func plan(_ targets: [Target], rounds: Int, using random: inout some RandomNumberGenerator) -> [Target] {
        var plan: [Target] = []
        for _ in 0 ..< rounds {
            for side in [HandSides.Side.right, .left] {
                var round = targets.filter { $0.side == side }.shuffled(using: &random)
                if let last = plan.last, round.first == last, round.count > 1 { round.append(round.removeFirst()) }
                plan += round
            }
        }
        return plan
    }

    /// One trial's outcome, written into the session and the run log.
    public struct Trial: Codable, Equatable, Sendable {
        public var target: Target
        public var goMacMs: Double
        public var pressMacMs: Double
        /// Go to the press of the target key.
        public var reactionMs: Double
        /// Left only: from releasing the 10° key to pressing the target.
        public var moveMs: Double?
        /// Keys pressed after Go before the target, in order.
        public var wrong: [String]
        /// Presses before Go on this trial, each of which restarted it.
        public var tooSoon: Int

        public init(target: Target, goMacMs: Double, pressMacMs: Double, reactionMs: Double, moveMs: Double?, wrong: [String], tooSoon: Int) {
            self.target = target
            self.goMacMs = goMacMs
            self.pressMacMs = pressMacMs
            self.reactionMs = reactionMs
            self.moveMs = moveMs
            self.wrong = wrong
            self.tooSoon = tooSoon
        }
    }

    /// What the screen shows.
    public enum Phase: Equatable, Sendable {
        /// The target is dim; waiting for the hand's start position.
        case arm(tooSoon: Bool)
        /// In position; Go comes at `goAt` (Mac milliseconds).
        case wait(goAt: Double)
        /// The target is bright.
        case go(at: Double)
        case done
    }

    /// The test's state, driven by keyboard events and the clock. Times are Mac milliseconds.
    public struct Run: Sendable {
        public private(set) var plan: [Target]
        public private(set) var index = 0
        public private(set) var phase: Phase = .arm(tooSoon: false)
        public private(set) var trials: [Trial] = []
        private var wrong: [String] = []
        private var tooSoon = 0
        private var restReleasedAt: Double?
        /// The left thumb's resting key, "row,col".
        public let leftRest: String

        public init(plan: [Target], leftRest: String) {
            self.plan = plan
            self.leftRest = leftRest
            if plan.isEmpty { phase = .done }
        }

        public var target: Target? { plan.indices.contains(index) ? plan[index] : nil }

        /// The right thumb nudged the ball. Arms a right-hand trial.
        public mutating func ballMoved(side: HandSides.Side, at: Double, wait: Double) {
            guard case .arm = phase, let target, target.side == .right, side == .right else { return }
            phase = .wait(goAt: at + wait * 1000)
        }

        /// A key went down or up. `wait` is the random delay to Go, in seconds, used when this arms a trial.
        public mutating func key(_ key: String, pressed: Bool, at: Double, wait: Double = 1) {
            guard let target else { return }
            switch phase {
            case .arm:
                // The left hand is in position when its thumb holds the 10° key.
                if target.side == .left, key == leftRest, pressed { phase = .wait(goAt: at + wait * 1000) }
            case .wait:
                if key == leftRest, !pressed, target.side == .left {
                    tooSoon += 1
                    phase = .arm(tooSoon: true)
                } else if pressed, key != leftRest {
                    tooSoon += 1
                    phase = .arm(tooSoon: true)
                }
            case let .go(goAt):
                if key == leftRest, !pressed { restReleasedAt = at; return }
                guard pressed, key != leftRest else { return }
                guard key == target.key else { wrong.append(key); return }
                trials.append(Trial(
                    target: target, goMacMs: goAt, pressMacMs: at, reactionMs: at - goAt,
                    moveMs: target.side == .left ? restReleasedAt.map { at - $0 } : nil, wrong: wrong, tooSoon: tooSoon
                ))
                index += 1
                wrong = []
                tooSoon = 0
                restReleasedAt = nil
                phase = index < plan.count ? .arm(tooSoon: false) : .done
            case .done:
                break
            }
        }

        /// Time passed; Go when the wait is over.
        public mutating func tick(at: Double) {
            if case let .wait(goAt) = phase, at >= goAt { phase = .go(at: goAt) }
        }
    }

    /// One key's standing across every run so far.
    public struct Rank: Equatable, Sendable {
        public var target: Target
        public var presses: Int
        public var medianMs: Double
        /// The middle half of the times: first to third quartile.
        public var middleHalf: ClosedRange<Double>
        /// Share pressed without a wrong key first.
        public var firstTry: Double
        public var enough: Bool
    }

    /// Thumb keys ranked per half, fastest median first; a key with fewer than `enoughPresses` is kept but marked.
    public static func ranks(_ trials: [Trial]) -> [HandSides.Side: [Rank]] {
        let grouped = Dictionary(grouping: trials, by: \.target)
        var bySide: [HandSides.Side: [Rank]] = [:]
        for (target, group) in grouped {
            let times = group.map(\.reactionMs).sorted()
            bySide[target.side, default: []].append(Rank(
                target: target, presses: group.count, medianMs: quantile(times, 0.5),
                middleHalf: quantile(times, 0.25) ... quantile(times, 0.75),
                firstTry: Double(group.filter { $0.wrong.isEmpty }.count) / Double(group.count),
                enough: group.count >= enoughPresses
            ))
        }
        return bySide.mapValues { $0.sorted { ($0.medianMs, $0.target.key) < ($1.medianMs, $1.target.key) } }
    }

    /// Which keys were hit by mistake for which target, with counts.
    public static func wrongKeys(_ trials: [Trial]) -> [Target: [String: Int]] {
        var table: [Target: [String: Int]] = [:]
        for trial in trials {
            for key in trial.wrong { table[trial.target, default: [:]][key, default: 0] += 1 }
        }
        return table
    }

    /// Linear interpolation between order statistics; `sorted` must be sorted and non-empty.
    static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        let position = q * Double(sorted.count - 1)
        let low = Int(position.rounded(.down)), high = Int(position.rounded(.up))
        return sorted[low] + (sorted[high] - sorted[low]) * (position - Double(low))
    }
}
