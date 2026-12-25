import Foundation

/// The typing test, the same on the old keyboard and the split one so the two compare: read a short sentence, type
/// it, press Enter, for a fixed number of sentences. The method is the one of Dhakal, Feit, Kristensson and
/// Oulasvirta's study of 168,960 typists (CHI 2018): time runs from a sentence's first key to its last, so reading
/// it costs nothing. Mistakes are scored as Soukoreff and MacKenzie do (CHI 2003): what was fixed and what was left
/// in are counted apart, and their sum does not depend on whether a mistake was fixed.
public enum TypingTest {
    /// Sentences scored in a test, after the unscored warm-up.
    public static let scored = 15
    public static let warmUps = 3
    /// This many wrong letters in a row look like a hand resting on the wrong keys.
    public static let shiftedHand = 4

    /// The sentences for a test: the ones typed least often so far, in random order. `earlier` lists the sentence
    /// numbers of every test before it.
    public static func pick(earlier: [Int], using random: inout some RandomNumberGenerator) -> [Int] {
        let times = Dictionary(earlier.map { ($0, 1) }, uniquingKeysWith: +)
        return Array(sentences.indices.shuffled(using: &random).sorted { times[$0, default: 0] < times[$1, default: 0] }
            .prefix(warmUps + scored))
    }

    /// The character a split-keyboard key types, from its base-layer label; nil for keys that type none.
    public static func character(label: String, shift: Bool) -> Character? {
        if label == "Space" { return " " }
        guard label.count == 1, let base = label.lowercased().first else { return nil }
        guard shift else { return base }
        let plain = Array("1234567890-;',./"), shifted = Array("!@#$%^&*()_:\"<>?")
        return plain.firstIndex(of: base).map { shifted[$0] } ?? Character(base.uppercased())
    }

    /// A stretch of the sentence on screen.
    public struct Piece: Codable, Equatable, Sendable {
        public enum State: String, Codable, Sendable {
            /// Typed right; typed wrong, or one letter too many; skipped; to type now; still to come.
            case done, wrong, skipped, next, rest
        }
        public var text: String
        public var state: State

        public init(text: String, state: State) {
            self.text = text
            self.state = state
        }
    }

    /// The sentence as shown: what to type, marked in place, and under each wrong letter the one that was typed.
    public struct Line: Codable, Equatable, Sendable {
        public var pieces: [Piece]
        public var below: String
        /// Something to notice before typing on, such as Caps Lock.
        public var warning: String?
    }

    /// Marks what was typed. Words line up at spaces, so one slip does not turn the rest of the sentence wrong.
    /// `right` says for each typed letter, in order, whether it was.
    static func marked(_ target: String, typed: [Character]) -> (line: Line, right: [Bool]) {
        var line = Line(pieces: [], below: ""), right: [Bool] = []
        func add(_ character: Character, _ state: Piece.State, typed: Character = " ") {
            if line.pieces.last?.state == state { line.pieces[line.pieces.count - 1].text.append(character) } else {
                line.pieces.append(Piece(text: String(character), state: state))
            }
            line.below.append(typed)
        }
        let words = target.split(separator: " ").map(Array.init)
        let given = typed.split(separator: " ").map(Array.init)
        let current = typed.isEmpty || typed.last == " " ? given.count : given.count - 1
        for (i, word) in words.enumerated() {
            let mine = i < given.count ? given[i] : []
            for (j, letter) in word.enumerated() {
                if j < mine.count {
                    right.append(mine[j] == letter)
                    if mine[j] == letter { add(letter, .done) } else { add(letter, .wrong, typed: mine[j]) }
                } else {
                    add(letter, i < current ? .skipped : i == current && j == mine.count ? .next : .rest)
                }
            }
            for extra in mine.dropFirst(word.count) {
                right.append(false)
                add(extra, .wrong, typed: extra)
            }
            let isLast = i == words.count - 1, due = i == current && mine.count >= word.count || isLast && i < current
            if i < current, !isLast {
                right.append(true)
                add(" ", .done)
            } else {
                add(isLast ? "⏎" : due ? "␣" : " ", due ? .next : .rest)
            }
        }
        for extra in given.dropFirst(words.count).joined() {
            right.append(false)
            add(extra, .wrong, typed: extra)
        }
        return (line, right)
    }

    /// One sentence as it was typed.
    public struct Sentence: Codable, Equatable, Sendable {
        public var number: Int
        public var typed: String
        /// First key to last, without the Enter.
        public var ms: Double
        /// Mistakes left in, characters erased, and characters right in the end.
        public var left: Int
        public var erased: Int
        public var right: Int
        /// Letters typed with Caps Lock on. Their case is not counted as a mistake.
        public var capsLock: Int

        public var wordsPerMinute: Double { ms > 0 ? Double(max(0, typed.count - 1)) / 5 / (ms / 60000) : 0 }
    }

    /// A right press on a split-keyboard key, with the finger the headset saw.
    struct Press: Equatable, Sendable {
        var character: Character
        var key: String
        var macMs: Double
        var seen: Finger?
    }

    public struct Run: Sendable {
        public let numbers: [Int]
        public private(set) var finished: [Sentence] = []
        public private(set) var ended = false
        /// Caps Lock was on for the latest character.
        public private(set) var capsLock = false
        /// Enter was pressed before the sentence's last word.
        public private(set) var early = false
        private var typed: [(character: Character, capsLock: Bool)] = []
        private var erased = 0
        private var firstAt: Double?
        private var lastAt = 0.0
        private var presses: [Press] = []

        public init(numbers: [Int]) {
            self.numbers = numbers
            ended = numbers.isEmpty
        }

        public var target: String { ended ? "" : TypingTest.sentences[numbers[finished.count]] }
        public var warmingUp: Bool { finished.count < TypingTest.warmUps }
        private var right: [Bool] { TypingTest.marked(target, typed: typed.map(\.character)).right }
        public var line: Line? { ended ? nil : TypingTest.marked(target, typed: typed.map(\.character)).line }
        public var handLooksShifted: Bool {
            !ended && !capsLock && right.reversed().prefix { !$0 }.count >= TypingTest.shiftedHand
        }

        private mutating func touched(at: Double) {
            if firstAt == nil { firstAt = at }
            lastAt = at
            early = false
        }

        /// `key` is the split keyboard's key, for the finger report.
        public mutating func type(_ character: Character, capsLock: Bool = false, key: String? = nil, at: Double) {
            guard !ended else { return }
            touched(at: at)
            self.capsLock = capsLock
            typed.append((character, capsLock))
            if let key, !warmingUp, right.last == true {
                presses.append(Press(character: character, key: key, macMs: at))
            }
        }

        /// Backspace, or with `word` the whole last word.
        public mutating func erase(word: Bool = false, at: Double) {
            guard !ended, !typed.isEmpty else { return }
            touched(at: at)
            let before = typed.count
            if word {
                while typed.last?.character == " " { typed.removeLast() }
                while let last = typed.last, last.character != " " { typed.removeLast() }
            } else {
                typed.removeLast()
            }
            erased += before - typed.count
        }

        /// Ends the sentence, once its last word is begun; an early Enter does nothing.
        public mutating func enter() {
            guard !ended else { return }
            let words = { (text: String) in text.split(separator: " ").count }
            guard let firstAt, words(String(typed.map(\.character))) >= words(target) else {
                early = true
                return
            }
            // Caps Lock is one slip, not one per letter: compare the letters as they would have been without it.
            let meant = String(typed.map { one in
                guard one.capsLock else { return one.character }
                return Character(one.character.isUppercase ? one.character.lowercased() : one.character.uppercased())
            })
            let left = TypingTest.distance(Array(meant), Array(target))
            finished.append(Sentence(
                number: numbers[finished.count], typed: String(typed.map(\.character)), ms: lastAt - firstAt, left: left, erased: erased,
                right: max(meant.count, target.count) - left, capsLock: typed.filter { $0.capsLock && $0.character.isLetter }.count
            ))
            typed = []
            erased = 0
            self.firstAt = nil
            early = false
            if finished.count == numbers.count { ended = true }
        }

        public mutating func stop() { ended = true }

        /// The finger the headset saw press a key; it arrives a little after the press.
        public mutating func saw(_ finger: Finger, key: String, macMs: Double) {
            guard let at = presses.lastIndex(where: { $0.key == key && abs($0.macMs - macMs) <= 50 }) else { return }
            presses[at].seen = finger
        }

        /// The result over the scored sentences; nil before any. `meant` gives the finger a key belongs to. Thumb
        /// keys are left out of the finger report: the headset's finger call has only been measured on finger keys.
        public func result(meant: (String) -> Finger? = { _ in nil }) -> Result? {
            let sentences = Array(finished.dropFirst(TypingTest.warmUps))
            guard !sentences.isEmpty else { return nil }
            let fingerPresses = presses.filter { meant($0.key) != nil && meant($0.key) != .thumb }
            var wrong: [Mistake] = []
            for press in fingerPresses {
                guard let seen = press.seen, let owner = meant(press.key), seen != owner else { continue }
                let key = press.character.uppercased()
                if let at = wrong.firstIndex(where: { $0.key == key && $0.seen == "\(seen)" }) {
                    wrong[at].times += 1
                } else {
                    wrong.append(Mistake(key: key, seen: "\(seen)", meant: "\(owner)", times: 1))
                }
            }
            return Result(
                sentences: sentences, fingerPresses: fingerPresses.count, fingersSeen: fingerPresses.filter { $0.seen != nil }.count,
                wrongFingers: wrong.sorted { ($1.times, $0.key) < ($0.times, $1.key) }
            )
        }
    }

    public struct Mistake: Codable, Equatable, Sendable {
        public var key: String
        public var seen: String
        public var meant: String
        public var times: Int
    }

    public struct Result: Codable, Equatable, Sendable {
        public var sentences: [Sentence]
        /// Right presses on finger keys, and how many of them the headset saw a finger on clearly.
        public var fingerPresses: Int
        public var fingersSeen: Int
        /// Which keys the wrong finger seemed to press, most often first.
        public var wrongFingers: [Mistake]

        /// Speed over the whole test, time spent fixing included.
        public var wordsPerMinute: Double {
            let ms = sentences.map(\.ms).reduce(0, +)
            return ms > 0 ? Double(sentences.map { max(0, $0.typed.count - 1) }.reduce(0, +)) / 5 / (ms / 60000) : 0
        }

        private func share(_ count: Int) -> Double {
            let all = sentences.map { $0.right + $0.left + $0.erased }.reduce(0, +)
            return all > 0 ? Double(count) / Double(all) : 0
        }

        /// Of everything typed, the share left wrong and the share erased. Their sum is the total error rate.
        public var leftWrong: Double { share(sentences.map(\.left).reduce(0, +)) }
        public var erased: Double { share(sentences.map(\.erased).reduce(0, +)) }
        public var capsLock: Int { sentences.map(\.capsLock).reduce(0, +) }

        public var line: String {
            String(format: "%.0f words a minute. Mistakes: %.1f%% left in, %.1f%% erased.", wordsPerMinute, leftWrong * 100, erased * 100)
                + (capsLock > 0 ? " Caps Lock was on for \(capsLock) letters; those are not counted as mistakes." : "")
        }

        /// What the headset saw, never surer than it was: its finger calls are not proven on wrong fingers yet.
        public var fingerLine: String {
            guard fingerPresses > 0 else { return "" }
            guard fingersSeen > 0 else { return "Fingers were not checked: the headset did not see any press clearly." }
            let checked = "The headset saw \(fingersSeen) of \(fingerPresses) letter presses clearly"
            guard !wrongFingers.isEmpty else { return checked + ", all with the right finger." }
            let shown = wrongFingers.prefix(5).map { "\($0.key) with your \($0.seen) finger \($0.times)× (meant for \($0.meant))" }
            let more = wrongFingers.count > 5 ? ", and \(wrongFingers.count - 5) more" : ""
            return checked + ". It thinks you pressed " + shown.joined(separator: ", ") + more + "."
        }
    }

    /// Characters to insert, drop or change to turn one text into the other.
    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0 ... b.count)
        for (i, x) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (x == y ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }

    /// Everyday sentences written for this test, each short enough for one line in the headset.
    public static let sentences = [
        "The bus was late again this morning.", "Please call me when you get home.", "We had soup and bread for lunch.",
        "Can you send me the file by noon?", "My brother fixed the kitchen sink.", "The dog slept by the door all day.",
        "I left my keys on the front seat.", "They moved to a small town last year.", "Her train gets in just after nine.",
        "The store closes early on Sundays.", "We should plan a trip for the spring.", "He forgot to water the plants again.",
        "Thanks for your help with the move.", "The meeting ran longer than expected.", "I can't find my other blue glove.",
        "Snow covered the road by midnight.", "She plays the violin every evening.", "Let me know if the time works for you.",
        "The kids built a fort in the yard.", "Our flight was moved to gate twelve.", "It rained, so we stayed in and read.",
        "Did you lock the back door last night?", "The coffee here is better than ours.", "Mark brought a pie to the picnic.",
        "I need a new pair of running shoes.", "The museum is free on the first Friday.", "We watched the boats from the bridge.",
        "Please leave the box by the garage.", "The soup needs a little more salt.", "Jack will pick you up at the station.",
        "She wrote a long letter to her aunt.", "The quiz was easier than I thought.", "We painted the fence over the weekend.",
        "His old truck still runs quite well.", "The baby finally went back to sleep.", "I'll be there in about ten minutes.",
        "The lights went out during the storm.", "Our team won the last game of the year.", "What time does the movie start?",
        "The library has a quiet room upstairs.", "Grandpa told us a story about the sea.", "They grow apples and corn on that farm.",
        "The phone rang twice and then stopped.", "I would like a window seat, please.", "Someone left a jacket in the hall.",
        "The bread is still warm from the oven.", "We took the long way around the lake.", "Emma is learning to drive this summer.",
        "The new office is close to the park.", "Don't forget to bring your passport.", "The cat jumped onto the kitchen table.",
        "I read that book in a single day.", "The river was too cold for a swim.", "He asked a question no one could answer.",
        "Dinner will be ready in half an hour.", "The mail came early, just before ten.", "We need more boxes for the kitchen.",
        "She keeps a map of the city in her bag.", "The fog lifted by the time we left.", "Paul lost his hat on the ferry.",
        "Turn left at the second traffic light.", "The band played until after midnight.", "I will finish the report tomorrow.",
        "The bakery sells out of rolls by eight.", "Could you turn the music down a bit?", "Our neighbors have a very loud parrot.",
        "The garden looks best in early June.", "We met at a wedding five years ago.", "The elevator is broken, so take the stairs.",
        "He cooks on Mondays, and I wash up.", "The lake freezes over most winters.", "Lisa found a coin from her birth year.",
        "The printer is out of paper again.", "They walked home under one umbrella.", "I think we've met somewhere before.",
        "The show was funny, but a bit too long.", "Keep the receipt in case it doesn't fit.", "The road follows the coast for miles.",
        "We saved you a piece of the cake.", "The clock in the hall is five minutes fast.",
    ]
}
