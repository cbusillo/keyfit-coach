@testable import KeyFitKit
import Testing

struct LookCheckTests {
    private let words = ["all", "ask", "had"].map { word in (word: word, keys: word.map { "\($0)" }) }

    /// A whole run typed one key every 500 ms, with a head reading 10 ms after each press.
    private func run(down: (LookCheck.Place, Int) -> Double) -> (tries: [LookCheck.Try], heads: [(macMs: Double, down: Double)]) {
        var random = LessonsTests.Fixed()
        var run = LookCheck.Run(tries: LookCheck.plan(words: words, lit: ["a", "s", "d", "f", "j"], using: &random))
        var heads: [(macMs: Double, down: Double)] = [], at = 0.0
        while let now = run.current, let key = now.wanted {
            at += 500
            heads.append((at + 10, down(now.place, heads.count)))
            run.press("wrong", at: at)
            run.press(key, at: at)
        }
        return (run.tries, heads)
    }

    /// Breaks when the plan stops moving the head for every try, or leaves the kinds of look uneven.
    @Test func thePlanTakesTurns() {
        let tries = run { _, _ in 0 }.tries
        #expect(tries.count == LookCheck.keyTries * 2)
        #expect(zip(tries, tries.dropFirst()).allSatisfy { ($0.place == .keys) != ($1.place == .keys) })
        #expect(tries.filter { $0.place == .word }.count == tries.filter { $0.place == .picture }.count)
        #expect(tries.allSatisfy { $0.pressedMs.count == $0.keys.count })
    }

    /// Breaks when a head that clearly dips for the keys is not enough, wherever the screen stands.
    @Test(arguments: [0.0, 25.0]) func aHeadThatDipsWorks(screen: Double) {
        let done = run { place, i in (place == .keys ? screen + 15 : screen) + Double(i % 5) }
        let result = LookCheck.result(done.tries, heads: done.heads)
        #expect(result.works)
        #expect(result.keysRight == result.keys && result.screenRight == result.screen && result.unread == 0)
    }

    /// Breaks when a head that does not move, or moves without regard to where the eyes go, passes.
    @Test func aStillHeadFails() {
        let still = run { _, _ in 20 }
        #expect(!LookCheck.result(still.tries, heads: still.heads).works)
        let restless = run { _, i in Double(i * 7 % 11) }
        #expect(!LookCheck.result(restless.tries, heads: restless.heads).works)
    }

    /// Breaks when a run the headset did not see is given a verdict.
    @Test func noReadingsIsNotAVerdict() {
        let done = run { _, _ in 0 }
        let result = LookCheck.result(done.tries, heads: Array(done.heads.prefix(5)))
        #expect(!result.works)
        #expect(result.line.hasPrefix("Too few"))
    }
}
