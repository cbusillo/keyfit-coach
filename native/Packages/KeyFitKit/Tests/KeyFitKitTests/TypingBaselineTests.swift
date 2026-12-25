@testable import KeyFitKit
import Testing

/// Breaks when the headset's marker drifts from where the typing is after dropped, doubled or wrong letters.
@Test func theMarkerFollowsTheTypingThroughSlips() {
    let passage = Array(TypingBaseline.passage)
    #expect(TypingBaseline.place(typed: [], in: passage) == 0)
    #expect(TypingBaseline.place(typed: passage, in: passage) == passage.count)
    for end in stride(from: 1, to: 1500, by: 37) {
        #expect(TypingBaseline.place(typed: Array(passage[..<end]), in: passage) == end)
    }
    // Every 50th letter dropped for 400 letters, then ten doubled close together, each followed by clean typing.
    let dropped = passage[..<400].enumerated().filter { $0.offset % 50 != 25 }.map(\.element)
    #expect(TypingBaseline.place(typed: dropped, in: passage) == 400)
    let doubled = passage[..<300].enumerated().flatMap { $0.offset % 25 == 10 ? [$0.element, $0.element] : [$0.element] }
    #expect(TypingBaseline.place(typed: doubled, in: passage) == 300)
}

/// Breaks when the baseline's speed or error count stops matching what was typed against the passage.
@Test func theBaselineCountsSpeedAndEachWrongCharacter() {
    let passage = "the cat sat on the mat"
    let clean = TypingBaseline.score(typed: "the cat sat", minutes: 0.5, corrections: 0, passage: passage)
    #expect(clean.errors == 0 && clean.accuracy == 1)
    #expect(abs(clean.wordsPerMinute - 11.0 / 5 / 0.5) < 1e-9)
    let slips = TypingBaseline.score(typed: "teh cat st", minutes: 1, corrections: 2, passage: passage)
    // "teh" is two substitutions; "st" drops a letter, which leaves the passage one character ahead.
    #expect(slips.errors == 3)
    #expect(slips.corrections == 2)
    #expect(TypingBaseline.score(typed: "", minutes: 1, corrections: 0, passage: passage).errors == 0)
}
