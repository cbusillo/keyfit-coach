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

/// Finds out whether the head alone tells when the person looks from the words to the keyboard picture, before any lesson
/// relies on it. What to type shows in one place only: a word to type, or a key lit in the picture. So a right press means that is
/// where the person looked. A look with the eyes alone, the head still, is what this can miss.
public enum LookCheck {
    public enum Place: String, Codable, CaseIterable, Sendable {
        case word, picture

        /// Said aloud, since the next place is not where the person is looking.
        public var spoken: String {
            switch self {
            case .word: "Word"
            case .picture: "Picture"
            }
        }

        public var title: String {
            switch self {
            case .word: "Type the word."
            case .picture: "Press the key lit in the picture."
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
    /// Tries at the picture; as many again are words.
    public static let pictureTries = 8
    /// Both kinds of look must be told right at least this often.
    public static let enough = 0.9

    /// The picture and a word by turns, so the head moves for every try. `lit` are the keys that can light up.
    public static func plan(words: [(word: String, keys: [String])], lit: [String], using random: inout some RandomNumberGenerator) -> [Try] {
        guard !words.isEmpty, lit.count > keysATry else { return [] }
        let picked = words.shuffled(using: &random)
        return (0 ..< pictureTries).flatMap { i in
            let word = picked[i % picked.count]
            return [Try(place: .picture, keys: Array(lit.shuffled(using: &random).prefix(keysATry))), Try(place: .word, word: word.word, keys: word.keys)]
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
        /// Presses made looking at the picture and at the words, and how many of each the head told right.
        public var picture = 0, pictureRight = 0
        public var words = 0, wordsRight = 0
        /// Presses with no head reading near them.
        public var unread = 0

        public var works: Bool {
            picture > 0 && words > 0 && Double(pictureRight) >= enough * Double(picture) && Double(wordsRight) >= enough * Double(words)
        }

        public var line: String {
            guard picture + words > 0, unread * 4 <= picture + words + unread else { return "Too few head readings to tell. Try it once more." }
            return (works ? "It works: " : "Not good enough: ")
                + "right for \(pictureRight) of \(picture) looks at the picture, and \(wordsRight) of \(words) at the words."
        }
    }

    /// A reading further from the press than this says nothing about it.
    static let nearMs = 100.0

    /// Judges each try from the others alone: the head angle that best splits their looks decides this one's.
    public static func result(_ tries: [Try], heads: [(macMs: Double, down: Double)]) -> Result {
        let heads = heads.sorted { $0.macMs < $1.macMs }
        var result = Result()
        let read = tries.map { one in
            (atPicture: one.place == .picture, downs: one.pressedMs.compactMap { at in
                heads.min { abs($0.macMs - at) < abs($1.macMs - at) }.flatMap { abs($0.macMs - at) <= nearMs ? $0.down : nil }
            })
        }
        result.unread = tries.map(\.pressedMs.count).reduce(0, +) - read.map(\.downs.count).reduce(0, +)
        for (i, one) in read.enumerated() {
            let others = read.enumerated().filter { $0.offset != i }.map(\.element)
            guard let split = split(picture: others.filter(\.atPicture).flatMap(\.downs), words: others.filter { !$0.atPicture }.flatMap(\.downs)) else { continue }
            let right = one.downs.filter { ($0 > split) == one.atPicture }.count
            if one.atPicture {
                result.picture += one.downs.count
                result.pictureRight += right
            } else {
                result.words += one.downs.count
                result.wordsRight += right
            }
        }
        return result
    }

    /// The angle, halfway between two readings, that puts the largest shares of both on their own sides. The picture is below
    /// the words, so a look at it is further down.
    static func split(picture: [Double], words: [Double]) -> Double? {
        guard !picture.isEmpty, !words.isEmpty else { return nil }
        let all = (picture + words).sorted()
        func score(_ at: Double) -> Double {
            Double(picture.filter { $0 > at }.count) / Double(picture.count) + Double(words.filter { $0 <= at }.count) / Double(words.count)
        }
        return zip(all, all.dropFirst()).map { ($0 + $1) / 2 }.max { score($0) < score($1) }
    }
}
