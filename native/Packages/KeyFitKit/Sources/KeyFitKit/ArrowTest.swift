import Foundation

/// Which four keys the hand reaches best for arrows, with Space held. Each key to press is lit and nothing else is asked, so there is nothing to
/// remember: shown as arrows to look for, three sets one after another tested whose keys were remembered (December 27). Keys come three in a row from
/// one set, since the sets share J, K and L and differ mostly in the moves between keys. The sets are mixed, and which one it is never shows.
///
/// The rule is fixed before the test: the set in use stays unless another is clearly better than it and than the rest. Learning a set comes after.
public enum ArrowTest {
    public struct Choice: Codable, Equatable, Sendable {
        public var name: String
        /// The keys as "row,col": left, down, up, right.
        public var keys: [String]

        public init(name: String, keys: [String]) {
            self.name = name
            self.keys = keys
        }
    }

    public struct Row: Equatable, Sendable {
        public var choice: Int
        public var keys: [String]
        public var counts: Bool
    }

    public struct Press: Codable, Equatable, Sendable {
        public var choice: Int
        /// Which row of three it belongs to, and its place in it; the first is reached from the home key.
        public var row: Int
        public var place: Int
        public var key: String
        public var from: String
        public var counts: Bool
        /// When its light came on, and when it went down.
        public var shownMacMs: Double
        public var doneMacMs: Double
        public var ms: Double
        public var slips: Int
        /// From a headset, a moment later: how far the wrist moved, and the finger that pressed.
        public var wristMm: Double?
        public var finger: String?
    }

    public static let rowsEach = 8, inARow = 3

    public struct Run: Sendable {
        public let choices: [Choice]
        /// Tapped to start each row, and held throughout.
        public let home: String, hold: String
        public let plan: [Row]
        public private(set) var presses: [Press] = []
        /// The wrong key just pressed, until the next.
        public private(set) var slipped: String?
        private var down: Set<String> = []
        private var place = 0
        private var row = 0
        private var shownAt: Double?
        private var homeDown = false
        private var slips = 0

        public init(choices: [Choice], home: String, hold: String, using random: inout some RandomNumberGenerator) {
            self.choices = choices
            self.home = home
            self.hold = hold
            /// Each key of the set as often as the others, and never the one just pressed, the start key included: lit again, it takes a moment to see that it is
            /// asked for a second time (December 27: 0.71 seconds against 0.58).
            func rows(_ choice: Int, _ count: Int) -> [[String]] {
                while true {
                    var left = Array(repeating: choices[choice].keys, count: (count * ArrowTest.inARow + 3) / 4).flatMap { $0 }.shuffled(using: &random)
                    let made = (0 ..< count).map { _ in (0 ..< ArrowTest.inARow).map { _ in left.removeLast() } }
                    if made.allSatisfy({ row in row[0] != home && zip(row, row.dropFirst()).allSatisfy { $0 != $1 } }) { return made }
                }
            }
            // One row of each to begin with, which are not counted.
            var plan = choices.indices.shuffled(using: &random).flatMap { i in rows(i, 1).map { Row(choice: i, keys: $0, counts: false) } }
            plan += choices.indices.flatMap { i in rows(i, ArrowTest.rowsEach).map { Row(choice: i, keys: $0, counts: true) } }.shuffled(using: &random)
            self.plan = plan
        }

        public var current: Row? { plan.indices.contains(row) ? plan[row] : nil }
        public var done: Int { row }
        public var share: Double { Double(row) / Double(max(1, plan.count)) }
        /// What to light: the key to press, and the ones to hold or tap first.
        public var lit: [String] {
            guard let current else { return [] }
            let holds = down.contains(hold) ? [] : [hold]
            return (shownAt == nil ? [home] : [current.keys[place]]) + holds
        }

        /// The keyboard went away: a key held then never says it came up.
        public mutating func releaseAll() {
            down = []
            homeDown = false
        }

        /// Returns the press when one is right.
        public mutating func key(_ key: String, pressed: Bool, at: Double) -> Press? {
            if pressed { down.insert(key) } else { down.remove(key) }
            guard let current, key != hold else { return nil }
            guard let shown = shownAt else {
                if pressed { homeDown = key == home && down.contains(hold) }
                if !pressed, key == home, homeDown, down.contains(hold) {
                    homeDown = false
                    shownAt = at
                }
                return nil
            }
            // Without Space it is only a letter; Space lights again.
            guard pressed, down.contains(hold) else { return nil }
            guard key == current.keys[place] else {
                slips += 1
                slipped = key
                return nil
            }
            let press = Press(choice: current.choice, row: row, place: place, key: key, from: place == 0 ? home : current.keys[place - 1], counts: current.counts,
                              shownMacMs: shown, doneMacMs: at, ms: at - shown, slips: slips)
            presses.append(press)
            (slips, slipped) = (0, nil)
            place += 1
            shownAt = at
            if place == current.keys.count { (place, row, shownAt) = (0, row + 1, nil) }
            return press
        }
    }

    public struct Verdict: Codable, Equatable, Sendable {
        /// Per set: the middle time for a key, keys with no wrong one before them, of how many, the slowest key and its middle time, and the wrist.
        public var ms: [Double]
        public var clean: [Int]
        public var tries: [Int]
        public var worst: [String]
        public var worstMs: [Double]
        public var wristMm: [Double?]
        /// Each key's middle time over every set it is in: for those only one set has, that is what sets it apart.
        public var keys: [String: Double]
        public var winner: Int?
    }

    /// How often a row from one set must be quicker than a row from another.
    static let winningShare = 0.8

    /// The first set is the one in use.
    public static func verdict(_ presses: [Press], choices: Int) -> Verdict? {
        let counted = presses.filter(\.counts), sides = (0 ..< choices).map { side in counted.filter { $0.choice == side } }
        guard choices > 1, sides.allSatisfy({ !$0.isEmpty }) else { return nil }
        func middle(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
        func byKey(_ some: [Press]) -> [String: Double] { Dictionary(grouping: some, by: \.key).compactMapValues { middle($0.map(\.ms)) } }
        let clean = sides.map { $0.filter { $0.slips == 0 }.count }
        let rows = sides.map { side in Dictionary(grouping: side, by: \.row).values.map { row in row.map(\.ms).reduce(0, +) / Double(row.count) } }
        func beats(_ a: Int, _ b: Int) -> Bool {
            let quicker = rows[a].reduce(0) { sum, mine in sum + rows[b].filter { mine < $0 }.count }
            return Double(quicker) >= winningShare * Double(rows[a].count * rows[b].count) && clean[a] * sides[b].count >= clean[b] * sides[a].count
        }
        let worst = sides.map { side in byKey(side).max { ($0.value, $0.key) < ($1.value, $1.key) }! }
        return Verdict(ms: sides.map { middle($0.map(\.ms))! }, clean: clean, tries: sides.map(\.count), worst: worst.map(\.key), worstMs: worst.map(\.value),
                       wristMm: sides.map { middle($0.compactMap(\.wristMm)) }, keys: byKey(counted),
                       winner: (1 ..< choices).first { a in (0 ..< choices).allSatisfy { $0 == a || beats(a, $0) } })
    }
}

extension ArrowTest.Verdict {
    /// The result in words; `name` is what a key types.
    public func line(_ choices: [ArrowTest.Choice], name: (String) -> String) -> String {
        let sides = choices.enumerated().map { i, choice in
            String(format: "%@: %.2f seconds a key, slowest %@ at %.2f, %d of %d with no slip", choice.name, ms[i] / 1000, name(worst[i]), worstMs[i] / 1000, clean[i], tries[i])
                + (wristMm[i].map { String(format: ", wrist moved %.0f mm", $0) } ?? "")
        }
        let own = choices.flatMap { choice in choice.keys.filter { key in choices.filter { $0.keys.contains(key) }.count == 1 } }
        let apart = own.isEmpty ? "" : " Keys only one set has: " + own.compactMap { key in keys[key].map { String(format: "%@ %.2f", name(key), $0 / 1000) } }.joined(separator: ", ") + "."
        return sides.joined(separator: ". ") + "." + apart + " " + (winner.map { "\(choices[$0].name) is clearly better." } ?? "No clear winner, so nothing moves.")
    }
}
