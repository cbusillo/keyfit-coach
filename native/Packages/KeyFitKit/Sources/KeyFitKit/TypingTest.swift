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
    public static func pick(earlier: [Int], short isShort: Bool = false, using random: inout some RandomNumberGenerator) -> [Int] {
        let times = Dictionary(earlier.map { ($0, 1) }, uniquingKeysWith: +)
        let all = isShort ? short.indices.map { $0 + shortFrom } : Array(sentences.indices)
        return Array(all.shuffled(using: &random).sorted { times[$0, default: 0] < times[$1, default: 0] }
            .prefix(isShort ? shortWarmUps + shortScored : warmUps + scored))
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
            case right, wrong
        }
        public var text: String
        public var state: State

        public init(text: String, state: State) {
            self.text = text
            self.state = state
        }
    }

    /// What is on screen: the sentence, which never changes, and right under it what has been typed, as a text box
    /// shows it. Marking the sentence itself was tried first: after a Backspace nothing disappeared, and it was hard to
    /// tell what had been typed from what was still to type.
    public struct Line: Codable, Equatable, Sendable {
        public var target: String
        public var typed: [Piece]
        /// Something to notice before typing on, such as Caps Lock.
        public var warning: String?
    }

    /// Whether each typed character was right. Words line up at spaces, so one slip does not turn the rest of the
    /// sentence wrong.
    static func rightness(_ target: String, typed: [Character]) -> [Bool] {
        let words = target.split(separator: " ").map(Array.init)
        var word = 0, place = 0
        return typed.map { character in
            let wanted = word < words.count ? words[word] : []
            if character == " " {
                let ended = place > 0 && place >= wanted.count
                if place > 0 { word += 1 }
                place = 0
                return ended
            }
            defer { place += 1 }
            return place < wanted.count && wanted[place] == character
        }
    }

    static func line(_ target: String, typed: [Character]) -> Line {
        var pieces: [Piece] = []
        for (character, right) in zip(typed, rightness(target, typed: typed)) {
            let state: Piece.State = right ? .right : .wrong
            // A wrong space would show as nothing.
            let shown = !right && character == " " ? "␣" : character
            if pieces.last?.state == state { pieces[pieces.count - 1].text.append(shown) } else {
                pieces.append(Piece(text: String(shown), state: state))
            }
        }
        return Line(target: target, typed: pieces)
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

        public init(numbers: [Int]) {
            self.numbers = numbers
            ended = numbers.isEmpty
        }

        public var target: String { ended ? "" : TypingTest.sentence(numbers[finished.count]) }
        public var isShort: Bool { (numbers.first ?? 0) >= TypingTest.shortFrom }
        public var warmUps: Int { isShort ? TypingTest.shortWarmUps : TypingTest.warmUps }
        public var scored: Int { numbers.count - warmUps }
        public var warmingUp: Bool { finished.count < warmUps }
        private var right: [Bool] { TypingTest.rightness(target, typed: typed.map(\.character)) }
        /// With the key that ends it as its last character, as a lesson's words show theirs.
        public var line: Line? {
            guard !ended else { return nil }
            var line = TypingTest.line(target, typed: typed.map(\.character))
            line.target += isShort ? "␣" : "⏎"
            return line
        }
        public var handLooksShifted: Bool {
            !ended && !capsLock && right.reversed().prefix { !$0 }.count >= TypingTest.shiftedHand
        }

        private mutating func touched(at: Double) {
            if firstAt == nil { firstAt = at }
            lastAt = at
            early = false
        }

        /// The short test's last word is typed, whatever spaces went missing or came twice on the way.
        private var atEnd: Bool {
            let text = String(typed.map(\.character)), words = text.split(separator: " "), wanted = target.split(separator: " ")
            guard !text.hasSuffix(" "), let last = words.last, let end = wanted.last else { return false }
            return words.count == wanted.count && last.count >= end.count && text.count > target.count - end.count
                || last.hasSuffix(end) && text.count >= target.count - 2
        }

        public mutating func type(_ character: Character, capsLock: Bool = false, at: Double) {
            guard !ended else { return }
            // Its last word as long as it should be, right or wrong: the space after it is the end.
            if isShort, character == " ", atEnd { return enter() }
            touched(at: at)
            self.capsLock = capsLock
            typed.append((character, capsLock))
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
            guard let firstAt, words(String(typed.map(\.character))) >= words(target) || isShort && atEnd else {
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

        /// The result over the scored sentences; nil before any.
        public var result: Result? {
            let sentences = Array(finished.dropFirst(warmUps))
            return sentences.isEmpty ? nil : Result(sentences: sentences)
        }
    }

    public struct Result: Codable, Equatable, Sendable {
        public var sentences: [Sentence]
        /// Which fingers were used, from the headset.
        public var fingers: FingerReview.Result?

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
            String(format: "%.0f WPM, %.0f%% accuracy.", wordsPerMinute, (1 - leftWrong - erased) * 100)
                + (capsLock > 0 ? " Caps Lock was on for \(capsLock) letters; those are not counted as mistakes." : "")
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
