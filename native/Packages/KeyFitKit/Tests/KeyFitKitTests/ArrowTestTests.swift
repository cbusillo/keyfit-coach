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
            for (key, pressed) in [("space", true), ("home", true), ("home", false), ("space", false)] { _ = run.key(key, pressed: pressed, at: at) }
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
        for (key, pressed) in [("home", true), ("space", true), ("home", false), ("space", false)] { _ = run.key(key, pressed: pressed, at: 3) }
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

    @Test func onlyAClearWinnerMoves() throws {
        #expect(verdict { choice, _ in choice == 2 ? 600 : 900 }.winner == 2)
        #expect(verdict { choice, _ in choice == 0 ? 600 : 900 }.winner == nil)
        #expect(verdict { _, i in Double(600 + i * 37 % 90) }.winner == nil)
        // Quicker, but with more wrong keys.
        #expect(verdict({ choice, _ in choice == 2 ? 600 : 900 }, slip: { $0 == 2 }).winner == nil)
        // Two that both beat the set in use, and tie.
        let tie = verdict { choice, i in choice == 0 ? 900 : Double(600 + i * 37 % 90) }
        #expect(tie.winner == nil && tie.better == [1, 2])
        // The second set beats the one in use, on 7 of 8. The third is quicker than it on only 6, so it is not in the running; but
        // the second has not beaten the third either, so it is not clearly the best.
        let now = [Double](repeating: 900, count: 8), second = [Double](repeating: 800, count: 7) + [950]
        let third = [Double](repeating: 700, count: 6) + [950, 960]
        let made = [now, second, third].enumerated().flatMap { choice, times in
            times.enumerated().map { i, ms in
                ArrowTest.Trial(choice: choice, turn: i / 4, arrow: ArrowTest.Arrow.allCases[i % 4], counts: true, shownMacMs: 0, doneMacMs: 0,
                                ms: ms, slips: 0)
            }
        }
        let odd = try #require(ArrowTest.verdict(made, choices: 3))
        #expect(odd.better == [1] && odd.winner == nil)
    }
}
