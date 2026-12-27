import Foundation

/// Which of two ways to use a key with letters is better, such as Shift for capitals: held while the letter is typed,
/// or tapped before it. The thumb test times a tap on its own; a held key also has to leave the hand free to reach.
/// Keys are tried where they are, whatever they do now, so nothing has to move to find out. Every try starts from a
/// tap on F, or the hand never gets back to the home row between tries.
///
/// The rule is fixed before the test: the key in use now stays unless the other one is better on most letters.
public enum HoldTest {
    public struct Choice: Codable, Equatable, Sendable {
        public var name: String
        public var key: String
        /// Held while the letter is typed, rather than tapped before it.
        public var held: Bool

        public init(name: String, key: String, held: Bool = true) {
            self.name = name
            self.key = key
            self.held = held
        }
    }

    /// Two keys to compare, the one in use now first, and the letters to press while holding them.
    public struct Question: Codable, Equatable, Sendable {
        public var name: String
        public var choices: [Choice]
        /// Letter to its key.
        public var letters: [String: String]
        /// Pressed together to start each try, a finger's home key and the thumb's: a thumb left waiting beside its key had a head start in 12 of
        /// 20 tries on December 27.
        public var home: String
        public var thumb: String?

        public init(name: String, choices: [Choice], letters: [String: String], home: String, thumb: String? = nil) {
            self.home = home
            self.thumb = thumb
            self.name = name
            self.choices = choices
            self.letters = letters
        }
    }

    /// Of the letters, the share one key must be better on to win.
    public static let winningShare = 0.8

    public struct Trial: Codable, Equatable, Sendable {
        public var choice: Int
        public var letter: String
        /// When it was shown, when the letter went down with the key held, and the time between.
        public var shownMacMs: Double
        public var doneMacMs: Double
        public var ms: Double
        /// Other keys pressed on the way.
        public var slips: Int
        /// How far the letter's wrist moved meanwhile; nil without a headset.
        public var wristMm: Double?
    }

    public struct Run: Sendable {
        public let question: Question
        public let plan: [(choice: Int, letter: String)]
        public private(set) var trials: [Trial] = []
        private var down: Set<String> = []
        private var shownAt: Double?
        private var slips = 0
        private var started = false
        private var tapped = false
        /// The wrong key just pressed, until the next one.
        public private(set) var slipped: String?

        /// Mixed, each letter twice with each key: only lit keys are followed, so there is nothing to remember and no block to get used to.
        public init(question: Question, using random: inout some RandomNumberGenerator) {
            self.question = question
            let once = question.letters.keys.sorted().flatMap { letter in [(choice: 0, letter: letter), (choice: 1, letter: letter)] }
            // The second half again holds every one, so getting quicker or tired helps neither key.
            let plan = once.shuffled(using: &random) + once.shuffled(using: &random)
            self.plan = plan
        }

        public var current: (choice: Choice, letter: String)? {
            trials.count < plan.count ? (question.choices[plan[trials.count].choice], plan[trials.count].letter) : nil
        }
        /// The try has started from the home key, so its letter is on show and its time runs.
        public var ready: Bool { shownAt != nil }

        /// The first key has taken: tapped and up again, or held down now.
        public var primed: Bool { ready && (current.map { $0.choice.held ? down.contains($0.choice.key) : tapped } ?? false) }
        /// What to light, in the order the keys go down: both home keys, then the first key, then the letter once that has taken.
        public var lit: [String] {
            guard let current else { return [] }
            guard ready else { return [question.home, question.thumb].compactMap { $0 } }
            return primed ? [question.letters[current.letter]!] : [current.choice.key]
        }
        public var share: Double { Double(trials.count) / Double(max(1, plan.count)) }

        /// The keyboard went away: a key held then never says it came up.
        public mutating func releaseAll() { down = [] }

        /// Returns true when a trial is finished.
        public mutating func key(_ key: String, pressed: Bool, at: Double) -> Bool {
            if pressed { down.insert(key) } else { down.remove(key) }
            guard let current else { return false }
            guard let shown = shownAt else {
                if pressed { started = down == Set([question.home, question.thumb].compactMap { $0 }) }
                if started, down.isEmpty { shownAt = at }
                return false
            }
            if !pressed, key == current.choice.key, !current.choice.held { tapped = true }
            guard pressed else { return false }
            slipped = nil
            if key == current.choice.key {
                tapped = false
                return false
            }
            guard key == question.letters[current.letter], primed else {
                slips += 1
                slipped = key
                return false
            }
            trials.append(Trial(choice: plan[trials.count].choice, letter: current.letter, shownMacMs: shown, doneMacMs: at,
                                ms: at - shown, slips: slips))
            slips = 0
            shownAt = nil
            started = false
            tapped = false
            return true
        }
    }

    /// How the two keys did, and which wins, if either does.
    public struct Verdict: Codable, Equatable, Sendable {
        public var ms: [Double]
        public var wristMm: [Double?]
        /// Tries with no other key pressed on the way, of how many.
        public var clean: [Int]
        public var tries: [Int]
        /// Letters the second key was quicker on, and moved the wrist less on, of the letters compared.
        public var quicker: Int
        public var steadier: Int
        public var letters: Int
        public var steadyLetters: Int
        /// 0 or 1, or nil when neither is clearly better.
        public var winner: Int?
        /// By key: the letters that need the very finger holding it. A fault of its own, whatever the times say.
        public var clashes: [[String]]?
    }

    /// The middle time and the slips for some of the letters, by key: those typed by the finger that holds the first key, say, which an average over
    /// all of them hides.
    public static func part(_ trials: [Trial], letters: Set<String>) -> [(ms: Double, slips: Int, tries: Int)?] {
        [0, 1].map { choice in
            let some = trials.filter { $0.choice == choice && letters.contains($0.letter) }
            return some.isEmpty ? nil : (some.map(\.ms).sorted()[some.count / 2], some.map(\.slips).reduce(0, +), some.count)
        }
    }

    /// The second key wins when it is better on enough letters in time or wrist movement and not clearly worse in the
    /// other, with no more slips; the first wins the same way. Letters are compared with themselves, so a hard letter
    /// counts against neither.
    ///
    /// A key that makes one finger do both halves of a shortcut cannot win over one that does not: speed over the easy letters does not outvote it.
    public static func verdict(_ trials: [Trial], clashes: [[String]] = [[], []]) -> Verdict? {
        let sides = [0, 1].map { side in trials.filter { $0.choice == side } }
        guard sides.allSatisfy({ !$0.isEmpty }) else { return nil }
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        func median(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }
        /// Letters the second key is lower on, letters it is higher on, and letters with both: equal ones speak for neither.
        func lower(_ value: (Trial) -> Double?) -> (Int, Int, Int) {
            let pairs = Set(trials.map(\.letter)).compactMap { letter -> (Double, Double)? in
                let means = sides.map { side in mean(side.filter { $0.letter == letter }.compactMap(value)) }
                return means[0].flatMap { a in means[1].map { (a, $0) } }
            }
            return (pairs.filter { $0.1 < $0.0 }.count, pairs.filter { $0.1 > $0.0 }.count, pairs.count)
        }
        let (quicker, slower, letters) = lower { $0.ms }, (steadier, wilder, steadyLetters) = lower { $0.wristMm }
        let clean = sides.map { $0.filter { $0.slips == 0 }.count }
        func clearly(_ count: Int, of all: Int) -> Bool { all >= 5 && Double(count) >= winningShare * Double(all) }
        func wins(time: (better: Int, worse: Int), wrist: (better: Int, worse: Int), fewerSlips: Bool) -> Bool {
            fewerSlips && (clearly(time.better, of: letters) && !clearly(wrist.worse, of: steadyLetters)
                || clearly(wrist.better, of: steadyLetters) && !clearly(time.worse, of: letters))
        }
        let second = wins(time: (quicker, slower), wrist: (steadier, wilder), fewerSlips: clean[1] * sides[0].count >= clean[0] * sides[1].count)
        let first = wins(time: (slower, quicker), wrist: (wilder, steadier), fewerSlips: clean[0] * sides[1].count >= clean[1] * sides[0].count)
        var winner = second == first ? nil : second ? 1 : 0
        if let won = winner, !clashes[won].isEmpty, clashes[1 - won].isEmpty { winner = nil }
        return Verdict(ms: sides.map { median($0.map(\.ms)) ?? 0 }, wristMm: sides.map { median($0.compactMap(\.wristMm)) },
                       clean: clean, tries: sides.map(\.count), quicker: quicker, steadier: steadier, letters: letters,
                       steadyLetters: steadyLetters, winner: winner, clashes: clashes)
    }
}

extension HoldTest.Verdict {
    /// The result in words.
    public func line(_ question: HoldTest.Question) -> String {
        let sides = question.choices.enumerated().map { i, choice in
            let wrist = wristMm[i].map { String(format: ", wrist moved %.0f mm", $0) } ?? ""
            return String(format: "%@: %.1f seconds%@, %d of %d with no slip", choice.name, ms[i] / 1000, wrist, clean[i], tries[i])
        }
        let end = switch winner {
        case 1: "\(question.choices[1].name) is clearly better."
        case 0: "\(question.choices[0].name) is clearly better, so it stays."
        default: "No clear winner, so nothing moves."
        }
        let faults = (clashes ?? []).enumerated().filter { !$0.element.isEmpty }.map { i, letters in
            " \(question.choices[i].name) needs one finger for both keys of \(letters.joined(separator: ", ")). That counts against it, whatever its speed."
        }
        return sides.joined(separator: ". ") + ". " + end + faults.joined()
    }
}
