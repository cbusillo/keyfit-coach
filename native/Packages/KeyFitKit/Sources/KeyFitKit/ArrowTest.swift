import Foundation

/// Which four keys should be the arrows while Space is held. The keys are tried where they are, in practice mode, so nothing has
/// to move to find out. Every try starts from a tap on F, as in HoldTest. Each set gets a few tries with its key lit first, since
/// none of them is known yet; those are not counted.
///
/// The rule is fixed before the test: the set in use now stays unless another is clearly better than it and than the rest.
public enum ArrowTest {
    public enum Arrow: String, Codable, CaseIterable, Sendable {
        case left = "←", down = "↓", up = "↑", right = "→"
    }

    public struct Choice: Codable, Equatable, Sendable {
        public var name: String
        /// The key for each arrow, as "row,col", in the order left, down, up, right.
        public var keys: [String]

        public init(name: String, keys: [String]) {
            self.name = name
            self.keys = keys
        }

        public func key(_ arrow: Arrow) -> String { keys[Arrow.allCases.firstIndex(of: arrow)!] }
    }

    public struct Try: Equatable, Sendable {
        public var choice: Int
        /// Which turn of the test it belongs to, from 0.
        public var turn: Int
        public var arrow: Arrow
        public var counts: Bool
    }

    public struct Trial: Codable, Equatable, Sendable {
        public var choice: Int
        public var turn: Int
        public var arrow: Arrow
        public var counts: Bool
        public var shownMacMs: Double
        public var doneMacMs: Double
        public var ms: Double
        public var slips: Int
    }

    public struct Run: Sendable {
        public let choices: [Choice]
        /// Pressed together to start each try, the hand and the thumb at home; the second is then held for the arrows.
        public let home: String, hold: String
        public let plan: [Try]
        public private(set) var trials: [Trial] = []
        private var down: Set<String> = []
        private var shownAt: Double?
        private var started = false
        private var slips = 0

        /// Each set has two turns, the second in the opposite order, so getting quicker or tired helps none of them.
        public init(choices: [Choice], home: String, hold: String, using random: inout some RandomNumberGenerator) {
            self.choices = choices
            self.home = home
            self.hold = hold
            var plan: [Try] = []
            let order = Array(choices.indices).shuffled(using: &random)
            for (turn, choice) in (order + order.reversed()).enumerated() {
                for counts in [false, true, true] {
                    plan += Arrow.allCases.shuffled(using: &random).map { Try(choice: choice, turn: turn, arrow: $0, counts: counts) }
                }
            }
            self.plan = plan
        }

        public var current: Try? { trials.count < plan.count ? plan[trials.count] : nil }
        /// The try has started from the home key: its arrow is on show and its time runs.
        public var ready: Bool { shownAt != nil }
        public var share: Double { Double(trials.count) / Double(max(1, plan.count)) }

        /// The keyboard went away: a key held then never says it came up.
        public mutating func releaseAll() { down = [] }

        /// Returns true when a try is finished.
        public mutating func key(_ key: String, pressed: Bool, at: Double) -> Bool {
            if pressed { down.insert(key) } else { down.remove(key) }
            guard let current else { return false }
            guard let shown = shownAt else {
                if pressed { started = down == [home, hold] }
                if started, down.isEmpty { shownAt = at }
                return false
            }
            guard pressed, key != hold else { return false }
            guard key == choices[current.choice].key(current.arrow), down.contains(hold) else {
                slips += 1
                return false
            }
            trials.append(Trial(choice: current.choice, turn: current.turn, arrow: current.arrow, counts: current.counts,
                                shownMacMs: shown, doneMacMs: at, ms: at - shown, slips: slips))
            slips = 0
            shownAt = nil
            started = false
            return true
        }
    }

    public struct Verdict: Codable, Equatable, Sendable {
        /// Per set: the middle time, and tries with no wrong key, of how many.
        public var ms: [Double]
        public var clean: [Int]
        public var tries: [Int]
        /// Sets clearly better than the one in use, and the one that is also clearly better than the others.
        public var better: [Int]
        public var winner: Int?
    }

    /// Of an arrow's times in each turn, the share one set must be quicker on.
    static let winningShare = 0.8

    /// The first set is the one in use.
    public static func verdict(_ trials: [Trial], choices: Int) -> Verdict? {
        let sides = (0 ..< choices).map { side in trials.filter { $0.counts && $0.choice == side } }
        guard choices > 1, sides.allSatisfy({ !$0.isEmpty }) else { return nil }
        let clean = sides.map { $0.filter { $0.slips == 0 }.count }
        /// Each arrow's mean time in the set's first turn, then in its second: compared like with like.
        let times = sides.map { side -> [Double?] in
            let turns = Set(side.map(\.turn)).sorted()
            return turns.flatMap { turn in
                Arrow.allCases.map { arrow in
                    let ms = side.filter { $0.turn == turn && $0.arrow == arrow }.map(\.ms)
                    return ms.isEmpty ? nil : ms.reduce(0, +) / Double(ms.count)
                }
            }
        }
        func beats(_ a: Int, _ b: Int) -> Bool {
            let pairs = zip(times[a], times[b]).compactMap { x, y in x.flatMap { x in y.map { (x, $0) } } }
            return pairs.count >= 5 && Double(pairs.filter { $0.0 < $0.1 }.count) >= winningShare * Double(pairs.count)
                && clean[a] * sides[b].count >= clean[b] * sides[a].count
        }
        let better = (1 ..< choices).filter { beats($0, 0) }
        return Verdict(ms: sides.map { side in side.map(\.ms).sorted()[side.count / 2] }, clean: clean, tries: sides.map(\.count), better: better,
                       winner: better.first { a in (0 ..< choices).allSatisfy { $0 == a || beats(a, $0) } })
    }
}

extension ArrowTest.Verdict {
    public func line(_ choices: [ArrowTest.Choice]) -> String {
        let sides = choices.enumerated().map { i, choice in String(format: "%@: %.1f seconds, %d of %d right first time", choice.name, ms[i] / 1000, clean[i], tries[i]) }
        let end = winner.map { "\(choices[$0].name) is clearly better." }
            ?? "No clear winner, so nothing moves."
        return sides.joined(separator: ". ") + ". " + end
    }
}
