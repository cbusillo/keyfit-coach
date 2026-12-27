@testable import KeyFitKit
import Testing

/// Breaks when the hold test counts a press without its key held, or moves a key without clear evidence.
struct HoldTestTests {
    private let question = HoldTest.Question(
        name: "Shift", choices: [HoldTest.Choice(name: "Now", key: "now"), HoldTest.Choice(name: "Other", key: "other", held: false)],
        letters: Dictionary(uniqueKeysWithValues: "qwertasdfg".map { (String($0), "key \($0)") }), home: "home", thumb: "rest"
    )

    /// Every trial done, taking `ms(choice, index of the letter)` with the wrist moving `wrist` millimetres.
    private func trials(_ ms: (Int, Int) -> Double, wrist: (Int, Int) -> Double? = { _, _ in nil }, slips: Int = 0) -> [HoldTest.Trial] {
        [0, 1, 1, 0].flatMap { choice in
            question.letters.keys.sorted().enumerated().map { i, letter in
                HoldTest.Trial(choice: choice, letter: letter, shownMacMs: 0, doneMacMs: 0, ms: ms(choice, i),
                               slips: choice == 1 ? slips : 0, wristMm: wrist(choice, i))
            }
        }
    }

    /// The start of a try: both home keys down together, then up.
    private func start(_ run: inout HoldTest.Run, at: Double) {
        for (key, pressed) in [("rest", true), ("home", true), ("home", false), ("rest", false)] { _ = run.key(key, pressed: pressed, at: at) }
    }

    /// Taps keys one after another, a tenth of a second each; returns whether the last one finished a try.
    private func tap(_ run: inout HoldTest.Run, _ keys: [String], from: Double) -> Bool {
        var done = false
        for (i, key) in keys.enumerated() {
            done = run.key(key, pressed: true, at: from + Double(i) * 100)
            _ = run.key(key, pressed: false, at: from + Double(i) * 100 + 50)
        }
        return done
    }

    /// Does whatever is lit until the next try is for `choice`.
    private func skip(_ run: inout HoldTest.Run, to choice: String) {
        while run.current?.choice.name != choice, let now = run.current {
            start(&run, at: 0)
            _ = run.key(now.choice.key, pressed: true, at: 1)
            if !now.choice.held { _ = run.key(now.choice.key, pressed: false, at: 2) }
            let letter = question.letters[now.letter]!
            #expect(run.lit == [letter])
            _ = run.key(letter, pressed: true, at: 3)
            _ = run.key(letter, pressed: false, at: 4)
            _ = run.key(now.choice.key, pressed: false, at: 5)
        }
    }

    @Test func aHeldKeyMustBeDownAndEveryTryStartsFromHome() {
        var random = SystemRandomNumberGenerator()
        var run = HoldTest.Run(question: question, using: &random)
        #expect(run.plan.count == 40 && !run.ready)
        skip(&run, to: "Now")
        let letter = question.letters[run.current!.letter]!, before = run.trials.count
        // Before the start nothing counts, not even a slip, and the finger alone does not start it: the thumb has to be home too.
        #expect(run.lit == ["home", "rest"])
        let early = tap(&run, ["now", letter, "home"], from: 0)
        #expect(!early && !run.ready)
        start(&run, at: 1000)
        #expect(run.ready && run.lit == ["now"])
        // Pressed and let go again it is no slip, and does not pass for being held.
        let tapped = tap(&run, ["now", letter], from: 1100)
        #expect(!tapped && run.slipped == letter)
        _ = run.key("now", pressed: true, at: 1300)
        #expect(run.lit == [letter])
        let held = run.key(letter, pressed: true, at: 1500)
        #expect(held && !run.ready)
        #expect(run.trials[before].ms == 500 && run.trials[before].slips == 1)
    }

    /// Breaks when one key gets its turns bunched together, or not each letter twice in each half of the test.
    @Test func theTwoKeysAreMixed() {
        var random = SystemRandomNumberGenerator()
        for _ in 0 ..< 10 {
            let plan = HoldTest.Run(question: question, using: &random).plan
            for half in [plan.prefix(20), plan.suffix(20)] { #expect(Set(half.map { "\($0.choice)\($0.letter)" }).count == 20) }
        }
    }

    @Test func aKeyMovesOnlyOnClearEvidence() throws {
        // Better on every letter; better on 6 of 10; and better on every letter but with a slip each time.
        #expect(try #require(HoldTest.verdict(trials { c, i in 900 + Double(i) * 50 - Double(c) * 100 })).winner == 1)
        #expect(try #require(HoldTest.verdict(trials { c, i in 900 + (i < 6 ? -1 : 1) * Double(c) * 100 })).winner == nil)
        #expect(try #require(HoldTest.verdict(trials({ c, _ in 900 - Double(c) * 100 }, slips: 1))).winner == nil)
        #expect(try #require(HoldTest.verdict(trials { c, _ in 900 + Double(c) * 100 })).winner == 0)
    }

    @Test func quickerButLessSteadyIsNotAWin() throws {
        let mixed = try #require(HoldTest.verdict(trials({ c, _ in 900 - Double(c) * 100 }, wrist: { c, _ in 10 + Double(c) * 10 })))
        #expect(mixed.winner == nil && mixed.line(question).contains("nothing moves"))
        // As quick, and steadier on every letter.
        let calm = try #require(HoldTest.verdict(trials({ c, i in 900 + (i < 5 ? -1 : 1) * Double(c) }, wrist: { c, _ in 20 - Double(c) * 10 })))
        #expect(calm.winner == 1 && calm.wristMm == [20, 10])
    }

    /// Breaks when equal times count as a win for the key in use.
    @Test func equalIsNotBetter() throws {
        #expect(try #require(HoldTest.verdict(trials { _, i in Double(500 + i) })).winner == nil)
        #expect(try #require(HoldTest.verdict(trials({ choice, _ in choice == 1 ? 400 : 600 }, wrist: { _, _ in 5 }))).winner == 1)
    }

    /// Breaks when a key held down passes for a tap, as it did in all 20 tries on December 27.
    @Test func aTapHasToComeUp() {
        var random = SystemRandomNumberGenerator()
        var run = HoldTest.Run(question: question, using: &random)
        skip(&run, to: "Other")
        start(&run, at: 0)
        let letter = question.letters[run.current!.letter]!, before = run.trials.count
        _ = run.key("other", pressed: true, at: 200)
        #expect(run.lit == ["other"])
        let held = run.key(letter, pressed: true, at: 250)
        #expect(!held && run.trials.count == before)
        _ = run.key(letter, pressed: false, at: 260)
        _ = run.key("other", pressed: false, at: 270)
        #expect(run.lit == [letter])
        let done = run.key(letter, pressed: true, at: 280)
        #expect(done && run.trials.count == before + 1)
    }

    /// Breaks when a few hard letters disappear in the average of them all.
    @Test func someLettersAreReportedOnTheirOwn() throws {
        let part = HoldTest.part(trials { c, i in c == 0 && i < 2 ? 3000 : 1000 }, letters: Set(question.letters.keys.sorted().prefix(2)))
        #expect(try #require(part[0]).ms == 3000 && #require(part[1]).ms == 1000 && part[0]!.tries == 4)
    }

    /// Breaks when a key that needs one finger twice wins on speed, or its fault goes unsaid.
    @Test func oneFingerForBothKeysIsNotOutvoted() throws {
        let quick = trials { c, _ in 900 + Double(c) * 200 }
        #expect(try #require(HoldTest.verdict(quick)).winner == 0)
        let fault = try #require(HoldTest.verdict(quick, clashes: [["a", "q"], []]))
        #expect(fault.winner == nil && fault.line(question).contains("one finger for both keys of a, q"))
        // The other still has to earn it.
        #expect(try #require(HoldTest.verdict(trials { c, _ in 900 - Double(c) * 200 }, clashes: [["a", "q"], []])).winner == 1)
    }
}
