import Foundation

/// Whether one set of arrows on the split keyboard, I J K L with Space held, is good enough to keep: a dot is moved to a ring with it, and with the old
/// keyboard's own arrow keys, which years of use have made the measure. Memory, not reach: after the keys have been shown once nothing lights. Only
/// one set is learned at a time. H J K L is tried only if this one falls short of the bar below, which was written before the first run with it.
public enum ArrowLearning {
    public enum Way: String, Codable, CaseIterable, Sendable {
        case left, down, up, right

        public var step: (x: Int, y: Int) {
            switch self {
            case .left: (-1, 0)
            case .down: (0, 1)
            case .up: (0, -1)
            case .right: (1, 0)
            }
        }
        public var sign: String {
            switch self {
            case .left: "←"
            case .down: "↓"
            case .up: "↑"
            case .right: "→"
            }
        }
    }

    public enum Keyboard: String, Codable, Sendable { case logi, split }

    /// What is on show: a dot, and a ring to bring it to, in squares from the top left.
    public struct Board: Codable, Equatable, Sendable {
        public static let across = 11, down = 7

        public struct Square: Codable, Equatable, Sendable {
            public var x: Int, y: Int
            public init(x: Int, y: Int) { (self.x, self.y) = (x, y) }

            func moved(_ way: Way, _ by: Int = 1) -> Square? {
                let to = Square(x: x + way.step.x * by, y: y + way.step.y * by)
                return (0 ..< Board.across).contains(to.x) && (0 ..< Board.down).contains(to.y) ? to : nil
            }
        }

        public var dot: Square
        public var ring: Square
    }

    /// One way to the next ring: straight, or with a turn.
    struct Trip: Equatable { var legs: [(Way, Int)]; static func == (a: Trip, b: Trip) -> Bool { a.legs.elementsEqual(b.legs) { $0 == $1 } } }

    /// Every round has these, in another order: three straight runs each way, and every turn between them.
    static let trips: [Trip] = {
        var all: [Trip] = []
        for way in [Way.left, .right] { for n in [3, 4, 5] { all.append(Trip(legs: [(way, n)])) } }
        for way in [Way.up, .down] { for n in [2, 3, 4] { all.append(Trip(legs: [(way, n)])) } }
        for side in [Way.left, .right] { for height in [Way.up, .down] { for (x, y) in [(2, 2), (3, 1), (2, 1)] { all.append(Trip(legs: [(side, x), (height, y)])) } } }
        return all
    }()

    public static let rounds = 3
    /// The first round warms up.
    static let warmUp = 1
    /// Shown once, before the first run with a set: each key this often.
    static let shownEach = 3

    public struct Press: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            /// The first toward a new ring; one the same way as the last; one that turns; and the one after a wrong press.
            case first, run, turn, recovery
        }

        public var round: Int
        public var way: Way
        /// Toward the ring.
        public var right: Bool
        public var kind: Kind
        /// Since the press before it, or since the ring came up; nil for the very first.
        public var ms: Double?
        public var atMacMs: Double
        public var key: String?
        /// From a headset or the camera above, a moment later.
        public var wristMm: Double?
        public var finger: String?
    }

    public struct Run: Sendable {
        public let keyboard: Keyboard
        public private(set) var board: Board
        public private(set) var presses: [Press] = []
        /// The ways still to be shown with their key lit, before the board comes up.
        public private(set) var shown: [Way]
        private var rings: [(round: Int, at: Board.Square)]
        private let of: Int
        private var lastWay: Way?
        private var slipped = false
        private var lastMs: Double?
        private var fresh = true

        public init(keyboard: Keyboard, showsKeys: Bool, using random: inout some RandomNumberGenerator) {
            self.keyboard = keyboard
            var at = Board.Square(x: Board.across / 2, y: Board.down / 2), rings: [(Int, Board.Square)] = []
            let start = at
            for round in 0 ..< ArrowLearning.rounds {
                let (made, end) = Self.round(from: at, using: &random)
                rings += made.map { (round, $0) }
                at = end
            }
            self.rings = rings.map { (round: $0.0, at: $0.1) }
            of = rings.count
            board = Board(dot: start, ring: rings[0].1)
            shown = []
            guard showsKeys else { return }
            // Never the same twice in a row: it would not be seen to be asked again.
            repeat { shown = Array(repeating: Way.allCases, count: ArrowLearning.shownEach).flatMap { $0 }.shuffled(using: &random) } while zip(shown, shown.dropFirst()).contains { $0 == $1 }
        }

        /// Where each ring goes: all the trips, in an order that stays on the board.
        private static func round(from start: Board.Square, using random: inout some RandomNumberGenerator) -> ([Board.Square], Board.Square) {
            while true {
                var left = ArrowLearning.trips, at = start, made: [Board.Square] = []
                while !left.isEmpty {
                    let fits = left.indices.compactMap { i in
                        left[i].legs.reduce(Optional(at)) { place, leg in place.flatMap { $0.moved(leg.0, leg.1) } }.map { (i, $0) }
                    }
                    guard let (i, to) = fits.randomElement(using: &random) else { break }
                    left.remove(at: i)
                    made.append(to)
                    at = to
                }
                if left.isEmpty { return (made, at) }
            }
        }

        public var done: Bool { rings.isEmpty }
        public var share: Double { Double(of - rings.count) / Double(of) }

        /// Someone pressed an arrow. True when it was right.
        @discardableResult public mutating func press(_ way: Way, key: String? = nil, at: Double) -> Bool {
            if let next = shown.first {
                guard way == next else { return false }
                shown.removeFirst()
                return true
            }
            guard let ring = rings.first else { return false }
            let near = { (a: Board.Square) in abs(a.x - ring.at.x) + abs(a.y - ring.at.y) }, to = board.dot.moved(way)
            let right = to.map { near($0) < near(board.dot) } ?? false
            let kind: Press.Kind = slipped ? .recovery : fresh ? .first : way == lastWay ? .run : .turn
            presses.append(Press(round: ring.round, way: way, right: right, kind: kind, ms: lastMs.map { at - $0 }, atMacMs: at, key: key))
            lastMs = at
            slipped = !right
            // At the edge it stays where it is, which shows that it was wrong as well.
            if let to { board.dot = to }
            guard right else { return false }
            (lastWay, fresh) = (way, false)
            if board.dot == ring.at {
                rings.removeFirst()
                fresh = true
                if let next = rings.first { board.ring = next.at }
            }
            return true
        }
    }

    public struct Summary: Codable, Equatable, Sendable {
        /// Milliseconds, the middle of each: from one press to the next the same way; to a press that turns; and to the first toward a new ring.
        public var moveMs: Double
        public var turnMs: Double
        public var firstMs: Double
        /// Per 100 presses.
        public var wrong: Double
        public var presses: Int

        public init(moveMs: Double, turnMs: Double, firstMs: Double, wrong: Double, presses: Int) {
            (self.moveMs, self.turnMs, self.firstMs, self.wrong, self.presses) = (moveMs, turnMs, firstMs, wrong, presses)
        }
    }

    public static func summary(_ presses: [Press]) -> Summary? {
        let counted = presses.filter { $0.round >= warmUp }
        func middle(_ kind: Press.Kind) -> Double? {
            let values = counted.filter { $0.kind == kind && $0.right }.compactMap(\.ms).sorted()
            return values.isEmpty ? nil : values[values.count / 2]
        }
        guard let move = middle(.run), let turn = middle(.turn), let first = middle(.first) else { return nil }
        return Summary(moveMs: move, turnMs: turn, firstMs: first, wrong: 100 * Double(counted.count { !$0.right }) / Double(counted.count), presses: counted.count)
    }

    // MARK: The bar, written on December 27, 2026, before the first run on the split keyboard. Judgement, not taken from data.

    /// At most this many times the old keyboard's time for a move, and this many more wrong presses in a hundred.
    static let slower = 1.25, moreWrong = 2.0
    /// Days of practice before it is judged; the last two of them count, and both have to be within the bar.
    public static let days = 7, moreDays = 3
    /// Falling short, it gets the extra days, once, only if a move still got this much quicker from the two days before the last two.
    static let stillImproving = 0.10

    public enum Standing: Equatable, Sendable {
        case needsBaseline
        /// Days done, of how many.
        case learning(Int, of: Int)
        case passed, short
    }

    /// `old`: the runs on the old keyboard. `new`: one for each day on the split one, in order.
    public static func standing(old: [Summary], new: [Summary]) -> Standing {
        guard !old.isEmpty else { return .needsBaseline }
        guard new.count >= days else { return .learning(new.count, of: days) }
        func middle(_ values: [Double]) -> Double { let v = values.sorted(); return (v[v.count / 2] + v[(v.count - 1) / 2]) / 2 }
        let move = middle(old.map(\.moveMs)) * slower, wrong = middle(old.map(\.wrong)) + moreWrong
        func within(_ some: ArraySlice<Summary>) -> Bool { some.allSatisfy { $0.moveMs <= move && $0.wrong <= wrong } }
        if within(new[(days - 2) ..< days]) { return .passed }
        let before = middle(new[(days - 4) ..< (days - 2)].map(\.moveMs)), last = middle(new[(days - 2) ..< days].map(\.moveMs))
        guard last <= before * (1 - stillImproving) else { return .short }
        guard new.count >= days + moreDays else { return .learning(new.count, of: days + moreDays) }
        return within(new[(days + moreDays - 2) ..< (days + moreDays)]) ? .passed : .short
    }
}
