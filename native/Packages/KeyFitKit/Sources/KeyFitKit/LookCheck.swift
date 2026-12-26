import Foundation

/// Where the headset's front points, in its own world: sent only while the looking check runs. Eyes are never known.
public struct HeadPose: Codable, Equatable, Sendable {
    public var wallMs: Double
    /// The way the head faces, a unit vector with y up, and where the head is, in metres.
    public var forward: [Double]
    public var position: [Double]

    public init(wallMs: Double, forward: [Double], position: [Double]) {
        self.wallMs = wallMs
        self.forward = forward
        self.position = position
    }

    /// Degrees below level.
    public var down: Double { -asin(max(-1, min(1, forward[1]))) * 180 / .pi }
}

/// Finds out whether the head alone tells when the person looks at the real keys, before any lesson relies on it. What to
/// type shows in one place only: a word on the screen, a lit key in the picture, or a lit key on the keyboard itself. So a
/// right press means that is where the person looked. A look with the eyes alone, the head still, is what this can miss.
public enum LookCheck {
    public enum Place: String, Codable, CaseIterable, Sendable {
        case word, picture, keys

        /// Said aloud, since the next place is not where the person is looking.
        public var spoken: String {
            switch self {
            case .word: "Word"
            case .picture: "Picture"
            case .keys: "Keys"
            }
        }

        public var title: String {
            switch self {
            case .word: "Type the word."
            case .picture: "Press the lit key in the picture."
            case .keys: "Press the lit key on your keyboard."
            }
        }
    }

    public struct Try: Codable, Equatable, Sendable {
        public var place: Place
        /// The word to type; empty when keys light up instead.
        public var word: String
        /// The keys to press, as "row,col", and when each went down.
        public var keys: [String]
        public var pressedMs: [Double] = []

        public init(place: Place, word: String = "", keys: [String]) {
            self.place = place
            self.word = word
            self.keys = keys
        }

        public var wanted: String? { pressedMs.count < keys.count ? keys[pressedMs.count] : nil }
    }

    public static let keysATry = 3
    /// Tries on the real keys; as many again are on the screen, half of them words.
    public static let keyTries = 8
    /// Both kinds of look must be told right at least this often.
    public static let enough = 0.9

    /// The real keys and the screen by turns, so the head moves for every try. `lit` are the keys that can light up.
    public static func plan(words: [(word: String, keys: [String])], lit: [String], using random: inout some RandomNumberGenerator) -> [Try] {
        guard !words.isEmpty, lit.count > keysATry else { return [] }
        let picked = words.shuffled(using: &random)
        let screens = (0 ..< keyTries).map { $0 % 2 == 0 ? Place.word : .picture }.shuffled(using: &random)
        var nextWord = 0
        return screens.flatMap { place -> [Try] in
            func keys() -> [String] { Array(lit.shuffled(using: &random).prefix(keysATry)) }
            let first = Try(place: .keys, keys: keys())
            guard place == .word else { return [first, Try(place: .picture, keys: keys())] }
            defer { nextWord += 1 }
            let word = picked[nextWord % picked.count]
            return [first, Try(place: .word, word: word.word, keys: word.keys)]
        }
    }

    public struct Run: Sendable {
        public private(set) var tries: [Try]
        public private(set) var index = 0

        public init(tries: [Try]) { self.tries = tries }

        public var current: Try? { index < tries.count ? tries[index] : nil }
        public var share: Double { tries.isEmpty ? 1 : Double(index) / Double(tries.count) }

        /// A key went down; only the wanted one counts.
        public mutating func press(_ key: String, at: Double) {
            guard current?.wanted == key else { return }
            tries[index].pressedMs.append(at)
            if tries[index].wanted == nil { index += 1 }
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        /// Presses made looking at the real keys and at the screen, and how many of each the head told right.
        public var keys = 0, keysRight = 0
        public var screen = 0, screenRight = 0
        /// Presses with no head reading near them.
        public var unread = 0

        public var works: Bool {
            keys > 0 && screen > 0 && Double(keysRight) >= enough * Double(keys) && Double(screenRight) >= enough * Double(screen)
        }

        public var line: String {
            guard keys + screen > 0, unread * 4 <= keys + screen + unread else { return "Too few head readings to tell. Try it once more." }
            return (works ? "It works: " : "Not good enough: ")
                + "right for \(keysRight) of \(keys) looks at the keys, and \(screenRight) of \(screen) at the screen."
        }
    }

    /// A reading further from the press than this says nothing about it.
    static let nearMs = 100.0

    /// Judges each try from the others alone: the head angle that best splits their looks decides this one's.
    public static func result(_ tries: [Try], heads: [(macMs: Double, down: Double)]) -> Result {
        let heads = heads.sorted { $0.macMs < $1.macMs }
        var result = Result()
        let read = tries.map { one in
            (atKeys: one.place == .keys, downs: one.pressedMs.compactMap { at in
                heads.min { abs($0.macMs - at) < abs($1.macMs - at) }.flatMap { abs($0.macMs - at) <= nearMs ? $0.down : nil }
            })
        }
        result.unread = tries.map(\.pressedMs.count).reduce(0, +) - read.map(\.downs.count).reduce(0, +)
        for (i, one) in read.enumerated() {
            let others = read.enumerated().filter { $0.offset != i }.map(\.element)
            guard let split = split(keys: others.filter(\.atKeys).flatMap(\.downs), screen: others.filter { !$0.atKeys }.flatMap(\.downs)) else { continue }
            let right = one.downs.filter { ($0 > split) == one.atKeys }.count
            if one.atKeys {
                result.keys += one.downs.count
                result.keysRight += right
            } else {
                result.screen += one.downs.count
                result.screenRight += right
            }
        }
        return result
    }

    /// The angle, halfway between two readings, that puts the largest shares of both on their own sides. The keys are below
    /// the screen, so a look at them is further down.
    static func split(keys: [Double], screen: [Double]) -> Double? {
        guard !keys.isEmpty, !screen.isEmpty else { return nil }
        let all = (keys + screen).sorted()
        func score(_ at: Double) -> Double {
            Double(keys.filter { $0 > at }.count) / Double(keys.count) + Double(screen.filter { $0 <= at }.count) / Double(screen.count)
        }
        return zip(all, all.dropFirst()).map { ($0 + $1) / 2 }.max { score($0) < score($1) }
    }
}
