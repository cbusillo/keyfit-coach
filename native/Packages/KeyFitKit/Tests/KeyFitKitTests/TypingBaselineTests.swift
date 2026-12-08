@testable import KeyFitKit
import Testing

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
