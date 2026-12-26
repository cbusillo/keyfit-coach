@testable import KeyFitKit
import Testing

/// Breaks when an arrow counts without Space held, or a set of arrows is moved without clear evidence.
struct ArrowTestTests {
    private let choices = ["now", "slid", "shaped"].map { name in ArrowTest.Choice(name: name, keys: ["l", "d", "u", "r"].map { "\(name) \($0)" }) }

    private func start() -> ArrowTest.Run {
        var random = LessonsTests.Fixed()
        return ArrowTest.Run(choices: choices, home: "home", hold: "space", using: &random)
    }

    /// A whole run with each try taking `ms(choice, index)`.
    private func verdict(_ ms: (Int, Int) -> Double, slip: (Int) -> Bool = { _ in false }) -> ArrowTest.Verdict {
        var run = start(), at = 0.0
        while let now = run.current {
            _ = run.key("home", pressed: true, at: at)
            _ = run.key("home", pressed: false, at: at)
            _ = run.key("space", pressed: true, at: at + 1)
            if slip(now.choice) { _ = run.key("other", pressed: true, at: at + 2); _ = run.key("other", pressed: false, at: at + 3) }
            let key = choices[now.choice].key(now.arrow)
            at += ms(now.choice, run.trials.count)
            _ = run.key(key, pressed: true, at: at)
            _ = run.key(key, pressed: false, at: at)
            _ = run.key("space", pressed: false, at: at)
            at += 100
        }
        return ArrowTest.verdict(run.trials, choices: 3)!
    }

    @Test func spaceMustBeHeldAndEachTryStartsFromHome() throws {
        var run = start()
        let now = try #require(run.current), key = choices[now.choice].key(now.arrow)
        _ = run.key("space", pressed: true, at: 0)
        #expect(!run.ready)
        _ = run.key("space", pressed: false, at: 1)
        _ = run.key("home", pressed: true, at: 2)
        _ = run.key("home", pressed: false, at: 3)
        #expect(run.ready)
        _ = run.key(key, pressed: true, at: 4)
        #expect(run.trials.isEmpty)
        _ = run.key(key, pressed: false, at: 5)
        _ = run.key("space", pressed: true, at: 6)
        _ = run.key(key, pressed: true, at: 7)
        #expect(run.trials.map(\.slips) == [1])
    }

    @Test func everySetGetsTheSameTurns() {
        let plan = start().plan
        for choice in 0 ..< 3 { #expect(plan.filter { $0.choice == choice && $0.counts }.count == 16) }
        #expect(plan.first?.choice == plan.last?.choice)
    }

    @Test func onlyAClearWinnerMoves() {
        #expect(verdict { choice, _ in choice == 2 ? 600 : 900 }.winner == 2)
        #expect(verdict { choice, _ in choice == 0 ? 600 : 900 }.winner == nil)
        #expect(verdict { _, i in Double(600 + i * 37 % 90) }.winner == nil)
        // Quicker, but with more wrong keys.
        #expect(verdict({ choice, _ in choice == 2 ? 600 : 900 }, slip: { $0 == 2 }).winner == nil)
        // Two that both beat the set in use, and tie.
        let tie = verdict { choice, i in choice == 0 ? 900 : Double(600 + i * 37 % 90) }
        #expect(tie.winner == nil && tie.better == [1, 2])
        // The second beats the one in use, but loses to the third, which slips too often to beat it itself.
        var odd: [ArrowTest.Trial] = []
        for (choice, ms) in [(0, 900.0), (1, 800.0), (2, 700.0)] {
            for turn in 0 ..< 2 { for arrow in ArrowTest.Arrow.allCases {
                odd.append(.init(choice: choice, turn: turn, arrow: arrow, counts: true, shownMacMs: 0, doneMacMs: 0, ms: ms,
                                 slips: choice == 1 && turn == 0 || choice == 2 && turn == 0 && arrow != .left ? 0 : choice == 0 ? 0 : 1))
            } }
        }
        #expect(ArrowTest.verdict(odd, choices: 3)?.winner == nil)
    }
}
