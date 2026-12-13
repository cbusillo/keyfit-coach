@testable import KeyFitKit
import Testing

struct ThumbTestTests {
    typealias Target = ThumbTest.Target
    let right = [Target(side: .right, key: "13,0", angle: 0), Target(side: .right, key: "13,1", angle: 60)]
    let left = [Target(side: .left, key: "6,0", angle: 40), Target(side: .left, key: "6,1", angle: 80)]

    struct Fixed: RandomNumberGenerator {
        var state: UInt64 = 7
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    @Test func roundsAlternateSidesAndCoverEveryKey() {
        var random = Fixed()
        let plan = ThumbTest.plan(right + left, rounds: 3, using: &random)
        #expect(plan.count == 12)
        for round in 0 ..< 3 {
            #expect(Set(plan[(round * 4) ..< (round * 4 + 2)]) == Set(right))
            #expect(Set(plan[(round * 4 + 2) ..< (round * 4 + 4)]) == Set(left))
        }
        for (a, b) in zip(plan, plan.dropFirst()) { #expect(a != b) }
    }

    @Test func aLeftTrialStartsFromItsBallAndTimesFromGo() {
        var run = ThumbTest.Run(plan: [left[0]])
        run.ballMoved(side: .left, at: 1000, wait: 1)
        run.tick(at: 2000)
        #expect(run.phase == .go(at: 2000))
        run.key("6,1", pressed: true, at: 2350)
        run.key("6,0", pressed: true, at: 2400)
        #expect(run.phase == .done)
        let trial = run.trials[0]
        #expect(trial.reactionMs == 400)
        #expect(trial.wrong == ["6,1"])
    }

    /// Breaks when the balls, as the keyboard's console prints them, stop reaching the thumb test as their halves, or
    /// when one hand's ball can start the other hand's trial: on December 7 the console's "R" was passed on as text and
    /// compared with "right", so no right-hand trial could start. The lines are the Director's own, recorded that
    /// evening (session 2026-12-08T02-12-47Z). Each ball starts its own hand's trial and only that.
    @Test func recordedBallLinesStartTheirOwnHandsTrial() throws {
        for (line, own) in [("MOVE R -12 -4 122648853", right[0]), ("MOVE L 57 -65 122648803", left[0])] {
            guard case let .move(side, _, _, boardMs)? = KeyboardLine(line) else {
                Issue.record("\(line) did not parse")
                continue
            }
            for target in [right[0], left[0]] {
                var run = ThumbTest.Run(plan: [target])
                run.ballMoved(side: side, at: boardMs, wait: 1)
                #expect((run.phase == .wait(goAt: boardMs + 1000)) == (target == own), "\(line) on a \(target.side) trial")
            }
        }
    }

    @Test func pressingBeforeGoRestartsTheTrial() {
        var run = ThumbTest.Run(plan: [right[0]])
        run.ballMoved(side: .right, at: 0, wait: 1)
        run.key("13,0", pressed: true, at: 500, wait: 1)
        #expect(run.phase == .arm(tooSoon: true))
        run.ballMoved(side: .right, at: 600, wait: 1)
        run.tick(at: 1600)
        run.key("13,0", pressed: true, at: 1900, wait: 1)
        #expect(run.trials.first?.tooSoon == 1)
        #expect(run.trials.first?.reactionMs == 300)
    }

    @Test func ranksNeedTwelvePressesAndOrderByMedian() {
        func trials(_ target: Target, _ times: [Double]) -> [ThumbTest.Trial] {
            times.map { ThumbTest.Trial(target: target, goMacMs: 0, pressMacMs: $0, reactionMs: $0, wrong: [], tooSoon: 0) }
        }
        let ranks = ThumbTest.ranks(trials(right[0], Array(repeating: 300, count: 12)) + trials(right[1], [200, 220, 240]))
        #expect(ranks[.right]?.map(\.target) == [right[1], right[0]])
        #expect(ranks[.right]?.first?.enough == false)
        #expect(ranks[.right]?.last?.enough == true)
        #expect(ranks[.right]?.first?.middleHalf == 210 ... 230)
    }

    /// Breaks when a finished run's line stops giving the numbers the Director reads in the headset, or miscounts how
    /// many more runs until the keys rank (December 7: a full run looked like it had no results at all).
    @Test func aFinishedRunSaysItsNumbersAndHowManyRunsUntilRanking() {
        func trial(_ target: Target, _ ms: Double, wrong: [String] = []) -> ThumbTest.Trial {
            ThumbTest.Trial(target: target, goMacMs: 0, pressMacMs: ms, reactionMs: ms, wrong: wrong, tooSoon: 0)
        }
        let run = [trial(right[0], 500), trial(right[1], 600), trial(left[0], 700), trial(left[1], 800, wrong: ["6,0"])]
        let line = ThumbTest.summary(of: run, all: run)
        #expect(line.contains("Done: 4 presses. Median right 550 ms, left 750 ms; first try 3 of 4."))
        #expect(line.contains("Fastest right 0° key (500 ms), slowest left 80° key (800 ms)."))
        #expect(line.contains("11 more runs like this"))
        let many = Array(repeating: run, count: 12).flatMap { $0 }
        #expect(ThumbTest.summary(of: run, all: many).contains("Every key has enough presses to rank"))
    }

    /// Breaks when a key shows a rank before every key has enough presses to rank, or when the places on a half are
    /// not fastest first: these labels are what the Director picks his thumb keys from.
    @Test func keysShowTheirRankOnlyOnceEveryKeyCanRank() {
        func trials(_ target: Target, _ ms: Double, _ count: Int) -> [ThumbTest.Trial] {
            Array(repeating: ThumbTest.Trial(target: target, goMacMs: 0, pressMacMs: ms, reactionMs: ms, wrong: [], tooSoon: 0), count: count)
        }
        let full = trials(right[0], 500, 12) + trials(right[1], 450, 12) + trials(left[0], 600, 12) + trials(left[1], 700, 12)
        #expect(ThumbTest.rankLabels(full) == ["13,1": "#1 450 ms", "13,0": "#2 500 ms", "6,0": "#1 600 ms", "6,1": "#2 700 ms"])
        #expect(ThumbTest.rankLabels(full.dropLast()).isEmpty)
    }
}
