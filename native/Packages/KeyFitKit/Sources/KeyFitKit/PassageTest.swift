import Foundation

/// A few minutes of copying everyday sentences on the split keyboard: the next letter is marked, a wrong key waits for
/// the right one, and at the end a report says which keys the headset saw the wrong finger press. It uses the typing
/// baseline's passage, so its speed sits beside the old keyboard's.
public enum PassageTest {
    public static let minutes = 5.0
    /// The next key lights after this long without the right press, or at once after a wrong one.
    public static let hintMs = 1500.0
    /// Characters in a line on screen, at most.
    public static let lineLength = 44

    /// How a character is typed: its key ("row,col"), and whether Shift is held.
    public struct Stroke: Equatable, Sendable {
        public var key: String
        public var shift: Bool
    }

    /// The passage's sentences, starting at a different one each time so the opening is not learned by heart.
    public static func text(from first: Int, passage: String = TypingBaseline.passage) -> String {
        let sentences = passage.split(separator: ".").map { $0.trimmingCharacters(in: .whitespaces) + "." }
        guard !sentences.isEmpty else { return "" }
        let start = first % sentences.count
        return (sentences[start...] + sentences[..<start]).joined(separator: " ")
    }

    /// How each character of the text is typed, from where each label sits on the base layer. `position` gives
    /// "row,col" for a key's label ("a", ";", "Space"); characters it cannot place are left out.
    public static func strokes(for text: String, position: (String) -> String?) -> [Character: Stroke] {
        var strokes: [Character: Stroke] = [:]
        for character in Set(text) {
            let base = character == " " ? "Space" : character == ":" ? ";" : character.lowercased()
            strokes[character] = position(base).map { Stroke(key: $0, shift: character == ":" || character.isUppercase) }
        }
        return strokes
    }

    /// One right press of a letter or punctuation key, with the finger meant for it and the one the headset saw.
    public struct Press: Equatable, Sendable {
        public var character: Character
        public var key: String
        public var macMs: Double
        public var seen: Finger?
    }

    /// The line being typed: what is done, the character to type now, the rest of it, and the line after.
    public struct Line: Codable, Equatable, Sendable {
        public var done: String
        public var next: String
        public var rest: String
        public var following: String
    }

    /// The line around a place in the text; nil past its end.
    static func line(in text: [Character], lines: [Range<Int>], at index: Int) -> Line? {
        guard let now = lines.firstIndex(where: { $0.contains(index) }) else { return nil }
        let range = lines[now]
        return Line(
            done: String(text[range.lowerBound ..< index]), next: text[index] == " " ? "␣" : String(text[index]),
            rest: String(text[(index + 1) ..< range.upperBound]),
            following: now + 1 < lines.count ? String(text[lines[now + 1]]) : ""
        )
    }

    /// Lines broken after spaces, so the text stays still while a line is typed.
    static func lines(of text: [Character]) -> [Range<Int>] {
        var lines: [Range<Int>] = [], start = 0
        while start < text.count {
            var end = min(start + lineLength, text.count)
            if end < text.count, let space = text[start ..< end].lastIndex(of: " ") { end = space + 1 }
            lines.append(start ..< end)
            start = end
        }
        return lines
    }

    public enum Outcome: Equatable, Sendable { case ignored, right, wrong }

    public struct Run: Sendable {
        public let text: [Character]
        public private(set) var index = 0
        public private(set) var presses: [Press] = []
        /// Characters whose first press was wrong.
        public private(set) var missed = 0
        public private(set) var ended = false
        private let strokes: [Character: Stroke]
        private let shiftKeys: Set<String>
        private let ignoredKeys: Set<String>
        private let lines: [Range<Int>]
        private var shiftsDown: Set<String> = []
        private var missedHere = false
        private var firstAt: Double?
        private var lastAt: Double

        /// `ignoredKeys` are never wrong, such as Backspace: nothing wrong is ever typed, so there is nothing to erase.
        public init(text: String, strokes: [Character: Stroke], shiftKeys: Set<String>, ignoredKeys: Set<String>, at: Double) {
            self.text = text.filter { strokes[$0] != nil }
            self.strokes = strokes
            self.shiftKeys = shiftKeys
            self.ignoredKeys = ignoredKeys
            lines = PassageTest.lines(of: self.text)
            lastAt = at
            ended = self.text.isEmpty
        }

        private var stroke: Stroke? { ended ? nil : strokes[text[index]] }

        public mutating func key(_ key: String, pressed: Bool, at: Double) -> Outcome {
            if shiftKeys.contains(key) {
                if pressed { shiftsDown.insert(key) } else { shiftsDown.remove(key) }
                return .ignored
            }
            guard pressed, let stroke, !ignoredKeys.contains(key) else { return .ignored }
            if firstAt == nil { firstAt = at }
            guard key == stroke.key, stroke.shift == !shiftsDown.isEmpty else {
                if !missedHere { missed += 1 }
                missedHere = true
                return .wrong
            }
            presses.append(Press(character: text[index], key: key, macMs: at))
            missedHere = false
            lastAt = at
            index += 1
            if index == text.count { ended = true }
            return .right
        }

        /// Ends the run once its time is up. Time counts from the first key.
        public mutating func tick(at: Double) {
            if let firstAt, at - firstAt >= PassageTest.minutes * 60000 { ended = true }
        }

        public mutating func stop() { ended = true }

        /// The key to light now, if its hint is due: Shift first when the character needs it.
        public func hint(at: Double, shiftKey: String?) -> String? {
            guard let stroke, missedHere || at - lastAt >= PassageTest.hintMs else { return nil }
            return stroke.shift && shiftsDown.isEmpty ? shiftKey : stroke.key
        }

        /// The finger the headset saw press a key; it arrives a little after the press.
        public mutating func saw(_ finger: Finger, key: String, macMs: Double) -> Press? {
            guard let at = presses.lastIndex(where: { $0.key == key && abs($0.macMs - macMs) <= 50 }) else { return nil }
            presses[at].seen = finger
            return presses[at]
        }

        public var line: Line? {
            ended ? nil : PassageTest.line(in: text, lines: lines, at: index)
        }

        /// The result so far. `meant` gives the finger a key belongs to. Thumb keys are left out of the finger check:
        /// the headset's finger call has only been measured on finger keys.
        public func result(meant: (String) -> Finger?) -> Result {
            let minutes = firstAt.map { max(0, lastAt - $0) / 60000 } ?? 0
            let fingerPresses = presses.filter { meant($0.key) != nil && meant($0.key) != .thumb }
            var wrong: [Mistake] = []
            for press in fingerPresses {
                guard let seen = press.seen, let owner = meant(press.key), seen != owner else { continue }
                let key = press.character.lowercased() == ":" ? ";" : press.character.uppercased()
                if let at = wrong.firstIndex(where: { $0.key == key && $0.seen == "\(seen)" }) {
                    wrong[at].times += 1
                } else {
                    wrong.append(Mistake(key: key, seen: "\(seen)", meant: "\(owner)", times: 1))
                }
            }
            return Result(
                characters: index, minutes: minutes, wordsPerMinute: minutes > 0 ? Double(index) / 5 / minutes : 0,
                missed: missed, accuracy: index > 0 ? Double(max(0, index - missed)) / Double(index) : 0,
                fingerPresses: fingerPresses.count, fingersSeen: fingerPresses.filter { $0.seen != nil }.count,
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
        public var characters: Int
        public var minutes: Double
        public var wordsPerMinute: Double
        /// Characters whose first press was wrong, and the share right the first time.
        public var missed: Int
        public var accuracy: Double
        /// Right presses on finger keys, and how many of them the headset saw a finger on clearly.
        public var fingerPresses: Int
        public var fingersSeen: Int
        /// Which keys the wrong finger seemed to press, most often first.
        public var wrongFingers: [Mistake]

        public var speedLine: String {
            String(format: "%.0f words a minute, %.0f%% right the first time.", wordsPerMinute, accuracy * 100)
        }

        /// What the headset saw, never surer than it was: its finger calls are not proven on wrong fingers yet.
        public var fingerLine: String {
            guard fingersSeen > 0 else { return "Fingers were not checked: the headset did not see any press clearly." }
            let checked = "The headset saw \(fingersSeen) of \(fingerPresses) letter presses clearly"
            guard !wrongFingers.isEmpty else { return checked + ", all with the right finger." }
            let shown = wrongFingers.prefix(5).map { "\($0.key) with your \($0.seen) finger \($0.times)× (meant for \($0.meant))" }
            let more = wrongFingers.count > 5 ? ", and \(wrongFingers.count - 5) more" : ""
            return checked + ". It thinks you pressed " + shown.joined(separator: ", ") + more + "."
        }
    }
}
