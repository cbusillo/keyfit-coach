import Foundation

/// How one keyboard's typing is timed, as totals: which keys and pairs come slowly, where the hands wait, and how presses run into
/// each other. Nothing longer than a pair of letters is kept, and only pairs typed often, so no text can be read back from it.
public struct TypingTiming: Codable, Equatable, Sendable {
    /// How often something was timed, and its middle time in milliseconds.
    public struct Spot: Codable, Equatable, Sendable {
        public var presses: Int
        public var ms: Int
        /// How much of the keyboard's usual time that is: 1.5 is half as long again.
        public var ofUsual: Double?
    }

    public struct Overlap: Codable, Equatable, Sendable {
        public var pairs: Int
        /// The second key went down before the first came up, and for how long both were down, in the middle.
        public var overlapped: Int
        public var ms: Int?
    }

    /// The middle time from one letter to the next inside a word: what everything else is compared with.
    public var usual = Spot(presses: 0, ms: 0)
    /// Letters inside words, by the letter reached for, and the slowest pairs of letters.
    public var keys: [String: Spot] = [:]
    public var slowPairs: [String: Spot] = [:]
    /// From a word's last letter to Space, from Space to the next word, from the last key to the first Backspace of a correction, and
    /// from the last Backspace to the next key.
    public var intoSpace: Spot?
    public var intoWord: Spot?
    public var beforeFixing: Spot?
    public var afterFixing: Spot?
    /// Words begun only after three times the usual time or more, of all begun.
    public var wordsPausedAt = 0
    /// Two letters, a letter then Space, and Space then a letter.
    public var letters = Overlap(pairs: 0, overlapped: 0)
    public var letterThenSpace = Overlap(pairs: 0, overlapped: 0)
    public var spaceThenLetter = Overlap(pairs: 0, overlapped: 0)
    /// Corrections of a Space: pressed one key too soon, one too late, left out, put in where none belonged, or pressed though the word
    /// went on (which can also be a change of mind); and anything else.
    public var spaceTooSoon = 0
    public var spaceTooLate = 0
    public var spaceLeftOut = 0
    /// These two are nil in totals from before they were told apart; days whose log is gone keep the totals they had.
    public var spaceExtra: Int?
    public var spaceThenMore: Int?
    public var spaceOther = 0
    /// For a Space too soon or too late: the time between the two presses that came in the wrong order, and how many of them overlapped.
    public var spaceSlipGap: Spot?
    public var spaceSlipsOverlapped = 0
    /// The same for two letters in the wrong order.
    public var letterSlipGap: Spot?
    public var letterSlipsOverlapped = 0

    /// A key or pair timed fewer times than this is left out: it would say little, and rare pairs could tell what was typed.
    public static let enoughForAKey = 20, enoughForAPair = 15
    static let slowPairsKept = 12, slow = 1.25

    /// One press as the text keeps it: the time since the character before it, and whether that one was still down.
    struct Moment {
        var gap: Double?
        var overlapped = false
    }

    enum Join: Hashable { case letters, letterThenSpace, spaceThenLetter }

    /// The times themselves, only ever in memory.
    struct Samples {
        var keys: [Character: [Double]] = [:]
        var pairs: [String: [Double]] = [:]
        var intoSpace: [Double] = [], intoWord: [Double] = [], beforeFixing: [Double] = [], afterFixing: [Double] = []
        var joins: [Join: (pairs: Int, overlapped: Int, ms: [Double])] = [:]
        var tooSoon = 0, tooLate = 0, leftOut = 0, extra = 0, thenMore = 0, other = 0
        var spaceSlips: [Moment] = [], letterSlips: [Moment] = []

        /// Space put right: `old` was erased and `new` typed instead, and they first differ at `at`.
        mutating func spaceFixed(old: [Character], new: [Character], at: Int, moments: [Moment]) {
            let swapped = at + 1 < old.count && old[at] == new[at + 1] && old[at + 1] == new[at]
            if swapped {
                if old[at] == " " { tooSoon += 1 } else { tooLate += 1 }
                spaceSlips.append(moments[at + 1])
            } else if new[at] == " ", at + 1 == old.count || old[at] == new[at + 1] {
                leftOut += 1
            } else if old[at] == " ", at + 1 == old.count {
                thenMore += 1
            } else if old[at] == " ", new[at...].starts(with: old[(at + 1)...]) {
                extra += 1
            } else { other += 1 }
        }

        func totals() -> TypingTiming {
            func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
            var all = TypingTiming()
            let inside = keys.values.flatMap { $0 }
            let usual = inside.isEmpty ? nil : middle(inside)
            func spot(_ values: [Double], least: Int = 1) -> Spot? {
                guard values.count >= least else { return nil }
                let ms = middle(values)
                return Spot(presses: values.count, ms: Int(ms.rounded()), ofUsual: usual.map { (ms / $0 * 100).rounded() / 100 })
            }
            if let usual { all.usual = Spot(presses: inside.count, ms: Int(usual.rounded())) }
            for (key, values) in keys { all.keys[String(key)] = spot(values, least: enoughForAKey) }
            let pairs = pairs.compactMap { pair, values in spot(values, least: enoughForAPair).map { (pair, $0) } }.filter { ($0.1.ofUsual ?? 0) >= slow }
            for (pair, spot) in pairs.sorted(by: { ($1.1.ofUsual ?? 0, $0.0) < ($0.1.ofUsual ?? 0, $1.0) }).prefix(slowPairsKept) { all.slowPairs[pair] = spot }
            all.intoSpace = spot(intoSpace)
            all.intoWord = spot(intoWord)
            all.beforeFixing = spot(beforeFixing)
            all.afterFixing = spot(afterFixing)
            all.wordsPausedAt = usual.map { usual in intoWord.filter { $0 >= 3 * usual }.count } ?? 0
            func overlap(_ join: Join) -> Overlap {
                let found = joins[join] ?? (0, 0, [])
                return Overlap(pairs: found.pairs, overlapped: found.overlapped, ms: found.ms.isEmpty ? nil : Int(middle(found.ms).rounded()))
            }
            all.letters = overlap(.letters)
            all.letterThenSpace = overlap(.letterThenSpace)
            all.spaceThenLetter = overlap(.spaceThenLetter)
            (all.spaceTooSoon, all.spaceTooLate, all.spaceLeftOut) = (tooSoon, tooLate, leftOut)
            (all.spaceExtra, all.spaceThenMore, all.spaceOther) = (extra, thenMore, other)
            all.spaceSlipGap = spot(spaceSlips.compactMap(\.gap))
            all.spaceSlipsOverlapped = spaceSlips.filter(\.overlapped).count
            all.letterSlipGap = spot(letterSlips.compactMap(\.gap))
            all.letterSlipsOverlapped = letterSlips.filter(\.overlapped).count
            return all
        }
    }
}
