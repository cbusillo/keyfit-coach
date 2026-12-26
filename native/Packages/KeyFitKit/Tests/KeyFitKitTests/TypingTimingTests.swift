@testable import KeyFitKit
import Foundation
import Testing

struct TypingTimingTests {
    /// Types text, "<" being Backspace, waiting `gap(before, this)` for each key and holding each for `held(this)`.
    private func timing(_ text: String, held: (Character) -> Double = { _ in 40 }, gap: (Character, Character) -> Double = { _, _ in 100 }) -> TypingTiming {
        var events: [TypingLog.Event] = [], at = 0.0, before: Character = " "
        for key in text {
            at += gap(before, key)
            let usage = key == " " ? 0x2C : key == "<" ? 0x2A : 4 + Int(key.asciiValue! - 97)
            events.append(.init(ms: at, keyboard: "k", usage: usage, down: true))
            events.append(.init(ms: at + held(key), keyboard: "k", usage: usage, down: false))
            before = key
        }
        return TypingSlips.count(events.sorted { $0.ms < $1.ms })["k"]!.timing!
    }

    /// Breaks when a slow key or pair is missed, or an ordinary one is called slow.
    @Test func slowKeysAndPairsStandOut() {
        let timing = timing(String(repeating: "abcabd ", count: 30), gap: { $0 == "b" && $1 == "d" ? 300 : 100 })
        #expect(timing.usual.ms == 100)
        #expect(timing.keys["d"] == TypingTiming.Spot(presses: 30, ms: 300, ofUsual: 3))
        #expect(timing.keys["b"]?.ofUsual == 1)
        #expect(Set(timing.slowPairs.keys) == ["bd"])
    }

    /// Breaks when a key or pair typed only a few times is shown: too little to judge by, and it could tell what was typed.
    @Test func rareOnesAreLeftOut() {
        let timing = timing(String(repeating: "ab ", count: 30) + "zqx ", gap: { _, key in "zqx".contains(key) ? 900 : 100 })
        #expect(Set(timing.keys.keys) == ["b"])
        #expect(timing.slowPairs.isEmpty)
    }

    /// Breaks when waiting before a word is taken for a slow letter, or waiting before a correction is missed.
    @Test func waitsAreKeptApart() {
        let timing = timing(String(repeating: "ab ", count: 25) + "ax<b ", gap: { before, key in before == " " ? 400 : key == "<" ? 700 : before == "<" ? 250 : 100 })
        #expect(timing.intoWord?.ms == 400 && timing.wordsPausedAt == timing.intoWord?.presses)
        #expect(timing.intoSpace?.ms == 100 && timing.usual.ms == 100)
        #expect(timing.beforeFixing == TypingTiming.Spot(presses: 1, ms: 700, ofUsual: 7))
        #expect(timing.afterFixing?.ms == 250)
    }

    /// Breaks when keys that run into each other are not seen, or for how long.
    @Test func overlapsAreMeasured() {
        let timing = timing(String(repeating: "ab ", count: 10), held: { $0 == "b" ? 130 : 40 })
        #expect(timing.letterThenSpace == TypingTiming.Overlap(pairs: 10, overlapped: 10, ms: 30))
        #expect(timing.letters.overlapped == 0 && timing.spaceThenLetter.overlapped == 0)
        // Up and down in the same moment is not an overlap, whichever is listed first.
        let events = [(4, true, 0.0), (5, true, 100), (4, false, 100), (5, false, 140)].map { TypingLog.Event(ms: $0.2, keyboard: "k", usage: $0.0, down: $0.1) }
        #expect(TypingSlips.count(events)["k"]?.timing?.letters == TypingTiming.Overlap(pairs: 1, overlapped: 0))
    }

    /// Breaks when a Space slip is put down to the wrong order.
    @Test func spaceSlipsAreSortedByOrder() {
        #expect(timing("th ecat<<<<<e cat ").spaceTooSoon == 1)
        #expect(timing("thec at<<<<" + " cat ").spaceTooLate == 1)
        #expect(timing("thecat<<<" + " cat ").spaceLeftOut == 1)
        #expect(timing("wor <d a").spaceThenMore == 1)
        #expect(timing("wo rd<<<rd and").spaceExtra == 1)
        let quick = timing("thec at<<<< cat ", held: { $0 == "c" ? 60 : 20 }, gap: { before, key in before == "c" && key == " " ? 25 : 100 })
        #expect(quick.spaceSlipGap?.ms == 25 && quick.spaceSlipsOverlapped == 1)
    }
}
