@testable import KeyFitKit
import Testing

/// Breaks when the hold test counts a press without its key held, or moves a key without clear evidence.
struct HoldTestTests {
    private let question = HoldTest.Question(
        name: "Shift", choices: [HoldTest.Choice(name: "Now", key: "now"), HoldTest.Choice(name: "Other", key: "other")],
        letters: Dictionary(uniqueKeysWithValues: "qwertasdfg".map { (String($0), "key \($0)") })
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

    @Test func aTryNeedsTheKeyHeldAndStartsWithEveryKeyUp() {
        var random = SystemRandomNumberGenerator()
        var run = HoldTest.Run(question: question, at: 0, using: &random)
        #expect(run.plan.count == 40)
        let (choice, letter) = run.current!
        let key = question.letters[letter]!
        #expect(choice.key == "now")
        let early = run.key(key, pressed: true, at: 100)
        #expect(!early)
        _ = run.key(key, pressed: false, at: 150)
        _ = run.key(choice.key, pressed: true, at: 200)
        let held = run.key(key, pressed: true, at: 500)
        #expect(held)
        #expect(run.trials[0].ms == 500 && run.trials[0].slips == 1)
        _ = run.key(key, pressed: false, at: 600)
        #expect(!run.ready)
        _ = run.key(choice.key, pressed: false, at: 700)
        #expect(run.ready)
        _ = run.key(run.current!.choice.key, pressed: true, at: 800)
        let next = question.letters[run.current!.letter]!
        let second = run.key(next, pressed: true, at: 1000)
        #expect(second)
        #expect(run.trials[1].ms == 300 && run.trials[1].slips == 0)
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
}
