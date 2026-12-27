@testable import KeyFitKit
import Testing

/// Breaks when a run cannot be finished, differs from another in what it asks, or the bar lets a set through that did not reach it.
struct ArrowLearningTests {
    private func run(showsKeys: Bool = false) -> ArrowLearning.Run {
        var random = SystemRandomNumberGenerator()
        return ArrowLearning.Run(keyboard: .split, showsKeys: showsKeys, using: &random)
    }

    /// The ways toward the ring from where the dot is.
    private func toward(_ board: ArrowLearning.Board) -> [ArrowLearning.Way] {
        let x = board.ring.x - board.dot.x, y = board.ring.y - board.dot.y
        return (x > 0 ? [.right] : x < 0 ? [.left] : []) + (y > 0 ? [.down] : y < 0 ? [.up] : [])
    }

    @Test func everyRunAsksTheSame() {
        for _ in 0 ..< 20 {
            var run = run(), at = 0.0
            while let way = toward(run.board).first, !run.done {
                at += 300
                let right = run.press(way, at: at)
                #expect(right)
            }
            #expect(run.done && run.share == 1)
            for round in 0 ..< ArrowLearning.rounds {
                let mine = run.presses.filter { $0.round == round }
                #expect(mine.count == 86 && mine.count { $0.kind == .turn } == 12 && mine.count { $0.kind == .first } == 24)
            }
            #expect(ArrowLearning.summary(run.presses)?.moveMs == 300 && ArrowLearning.summary(run.presses)?.wrong == 0)
        }
    }

    /// Breaks when a wrong press, the one that puts it right, or a turn is counted into the time for a move.
    @Test func wrongAndTurningPressesAreApart() throws {
        var run = run(), at = 0.0, slip = true
        while !run.done {
            let ways = toward(run.board), way = ways[0]
            let turns = run.presses.last.map { $0.way != way } ?? true
            if slip, run.presses.count % 10 == 9 {
                at += 50
                slip = false
                let wrong = run.press(ArrowLearning.Way.allCases.first { !ways.contains($0) }!, at: at)
                #expect(!wrong && run.presses.last?.right == false)
                continue
            }
            at += !slip ? 2000 : turns ? 800 : 300
            slip = true
            _ = run.press(way, at: at)
        }
        let found = try #require(ArrowLearning.summary(run.presses))
        #expect(found.moveMs == 300 && found.turnMs == 800 && found.wrong > 5 && run.presses.filter { $0.kind == .recovery }.allSatisfy { $0.ms == 2000 })
    }

    @Test func theKeysAreShownOnceEachAndNotCounted() {
        var run = run(showsKeys: true)
        for way in ArrowLearning.Way.allCases { #expect(run.shown.count { $0 == way } == ArrowLearning.shownEach) }
        while let way = run.shown.first { run.press(way, at: 0) }
        #expect(run.presses.isEmpty && run.share == 0)
    }

    @Test func theBarIsBothDaysAndBothMeasures() {
        func day(_ ms: Double, _ wrong: Double = 1) -> ArrowLearning.Summary { .init(moveMs: ms, turnMs: 0, firstMs: 0, wrong: wrong, presses: 172) }
        let old = [day(200), day(210), day(190)]
        func standing(_ new: [ArrowLearning.Summary]) -> ArrowLearning.Standing { ArrowLearning.standing(old: old, new: new) }
        let slow = Array(repeating: day(400), count: 5)
        #expect(ArrowLearning.standing(old: [], new: slow) == .needsBaseline && standing(slow) == .learning(5, of: 7))
        #expect(standing(slow + [day(250), day(249)]) == .passed)
        #expect(standing(slow + [day(240), day(300)]) == .learning(7, of: 10) && standing(slow + [day(240), day(240, 4)]) == .learning(7, of: 10))
        // No longer getting quicker, more days would not do it.
        #expect(standing(slow + [day(390), day(380)]) == .short)
        #expect(standing(slow + [day(300), day(300), day(280), day(250), day(240)]) == .passed && standing(slow + [day(300), day(300), day(280), day(240), day(260)]) == .short)
    }
}
