import CryptoKit
import Foundation
@testable import KeyFitKit
import Testing

struct TypingLogTests {
    private static let usage: [Character: Int] = {
        var keys: [Character: Int] = [" ": 0x2C, "<": 0x2A, "\n": 0x28, ".": 0x37, "3": 0x20]
        for (i, letter) in "abcdefghijklmnopqrstuvwxyz".enumerated() { keys[letter] = 4 + i }
        return keys
    }()

    /// Types text at 100 ms a key, "<" being Backspace. Shift comes up `margin` ms before the next key.
    private func type(_ text: String, margin: Double = 60, keyboard: String = "Logi", from: Double = 0) -> [TypingLog.Event] {
        var events: [TypingLog.Event] = [], at = from
        func add(_ usage: Int, _ down: Bool, _ ms: Double) { events.append(.init(ms: ms, keyboard: keyboard, usage: usage, down: down)) }
        for character in text {
            let key = Self.usage[Character(character.lowercased())]!
            if character.isUppercase { add(0xE1, true, at - 20) }
            add(key, true, at)
            add(key, false, at + 15)
            if character.isUppercase { add(0xE1, false, at + 100 - margin) }
            at += 100
        }
        return events.sorted { $0.ms < $1.ms }
    }

    private func slips(_ text: String, margin: Double = 60) -> TypingSlips { TypingSlips.count(type(text, margin: margin))["Logi"]! }

    /// Breaks when a log cannot be read back, opens with another key, or shows its text on disk.
    @Test func whatIsSealedOpensOnlyWithItsKey() throws {
        let key = SymmetricKey(size: .bits256), first = type("hello there"), second = type("again")
        let file = try TypingLog.seal(first, key: key) + TypingLog.seal(second, key: key)
        #expect(try TypingLog.open(file, key: key) == first + second)
        #expect(try TypingLog.open(file.dropLast(3), key: key) == first)
        #expect(throws: (any Error).self) { try TypingLog.open(file, key: SymmetricKey(size: .bits256)) }
        #expect(file.range(of: Data("Logi".utf8)) == nil)
    }

    /// Breaks when a log is deleted early or kept past its days.
    @Test func logsExpire() {
        let today = Date(timeIntervalSince1970: 1_798_300_000), calendar = Calendar(identifier: .gregorian)
        func day(_ ago: Int) -> String { TypingLog.day(today.addingTimeInterval(Double(-ago) * 86400), calendar: calendar) }
        #expect(TypingLog.expired([day(TypingLog.keptDays + 1), day(TypingLog.keptDays), day(0)], today: today, calendar: calendar) == [day(TypingLog.keptDays + 1)])
    }

    /// Breaks when Shift held into the second letter is missed, or an abbreviation or a clean capital counts as one.
    @Test func shiftHeldTooLong() {
        #expect(slips("THe cat").shiftTooLong == 1)
        #expect(slips("The cat").shiftTooLong == 0)
        #expect(slips("The cat").shiftClose == 0)
        #expect(slips("The cat", margin: 10).shiftClose == 1)
        #expect(slips("The PR is on USB now").shiftTooLong == 0)
    }

    /// Breaks when a correction is put down to the wrong cause, or a change of mind counts as one.
    @Test func correctionsAreSortedByCause() {
        #expect(slips("rhe<<<the ").letterFixes == ["r for t": 1])
        #expect(slips("th3<e cat ").letterFixes == ["3 for e": 1])
        #expect(slips("in<<on ").letterFixes == ["i for o": 1])
        #expect(slips("teh<<he ").swapFixes == 1)
        #expect(slips("th ecat<<<<<e cat ").spaceFixes == 1)
        #expect(slips("THe<<he ").caseFixes == 1)
        #expect(slips("the<<<the ").fixes == 0)
        #expect(slips("cat<<<dog ").letterFixes.isEmpty)
        let held = [TypingLog.Event(ms: 1000, keyboard: "Logi", usage: 0x2A, down: true), .init(ms: 2000, keyboard: "Logi", usage: 0x2A, down: false)]
        #expect(TypingSlips.count(type("abcdefg") + held + type("xyz ", from: 2100))["Logi"]!.fixes == 0)
    }

    /// Breaks when a word deleted at once is missed, or older counts can no longer be read.
    @Test func wholeWordsDeletedAreCounted() throws {
        let option = 0xE2, control = 0xE0
        let keys = [(option, true), (0x2A, true), (0x2A, false), (option, false), (control, true), (0x1A, true), (0x1A, false), (control, false), (0x2A, true), (0x2A, false)]
        let events = keys.enumerated().map { TypingLog.Event(ms: Double($0.offset) * 50, keyboard: "Logi", usage: $0.element.0, down: $0.element.1) }
        let slips = TypingSlips.count(events)["Logi"]!
        #expect(slips.wordsErased == 2 && slips.erased == 1)
        var old = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(slips)) as? [String: Any])
        old["wordsErased"] = nil
        var timing = try #require(old["timing"] as? [String: Any])
        timing["spaceExtra"] = nil
        timing["spaceThenMore"] = nil
        old["timing"] = timing
        #expect(try JSONDecoder().decode(TypingSlips.self, from: JSONSerialization.data(withJSONObject: old)).erased == 1)
    }

    /// Breaks when typing on both sides of a pause is read as one run, or two keyboards are mixed.
    @Test func pausesAndKeyboardsAreKeptApart() {
        let pause = TypingLog.Event(ms: 350, keyboard: "", usage: nil, down: false)
        #expect(TypingSlips.count(type("rhe") + [pause] + type("<<<the ", from: 400))["Logi"]!.fixes == 0)
        let both = (type("abc") + type("def", keyboard: "Thumb Fit", from: 50)).sorted { $0.ms < $1.ms }
        #expect(TypingSlips.count(both).mapValues(\.presses) == ["Logi": 3, "Thumb Fit": 3])
    }
}
