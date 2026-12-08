@testable import KeyFitKit
import Testing

struct ThumbTestTests {
    typealias Target = ThumbTest.Target
    let right = [Target(side: "right", key: "13,0", angle: 0), Target(side: "right", key: "13,1", angle: 60)]
    let left = [Target(side: "left", key: "6,0", angle: 40), Target(side: "left", key: "6,1", angle: 80)]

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

    @Test func aLeftTrialTimesFromGoAndFromLettingTheRestKeyGo() {
        var run = ThumbTest.Run(plan: [left[0]], leftRest: "5,6")
        run.key("5,6", pressed: true, at: 1000, wait: 1)
        run.tick(at: 2000)
        #expect(run.phase == .go(at: 2000))
        run.key("5,6", pressed: false, at: 2250)
        run.key("6,1", pressed: true, at: 2350)
        run.key("6,0", pressed: true, at: 2400)
        #expect(run.phase == .done)
        let trial = run.trials[0]
        #expect(trial.reactionMs == 400)
        #expect(trial.moveMs == 150)
        #expect(trial.wrong == ["6,1"])
    }

    /// Breaks when a nudge of the right ball, as the keyboard's console reports it, does not start a right-hand trial:
    /// the console says "R", and on December 7 the trial waited for "right" and never started.
    @Test func aConsoleBallNudgeStartsARightHandTrial() throws {
        var run = ThumbTest.Run(plan: [right[0]], leftRest: "5,6")
        guard case let .move(side, _, _, boardMs)? = KeyboardLine("MOVE R 3 -2 1000") else { throw CancellationError() }
        run.ballMoved(side: KeyboardLine.half(ofBall: side), at: boardMs, wait: 1)
        #expect(run.phase == .wait(goAt: 2000))
    }

    @Test func pressingBeforeGoRestartsTheTrial() {
        var run = ThumbTest.Run(plan: [right[0]], leftRest: "5,6")
        run.ballMoved(side: "right", at: 0, wait: 1)
        run.key("13,0", pressed: true, at: 500, wait: 1)
        #expect(run.phase == .arm(tooSoon: true))
        run.ballMoved(side: "right", at: 600, wait: 1)
        run.tick(at: 1600)
        run.key("13,0", pressed: true, at: 1900, wait: 1)
        #expect(run.trials.first?.tooSoon == 1)
        #expect(run.trials.first?.reactionMs == 300)
    }

    @Test func ranksNeedTwelvePressesAndOrderByMedian() {
        func trials(_ target: Target, _ times: [Double]) -> [ThumbTest.Trial] {
            times.map { ThumbTest.Trial(target: target, goMacMs: 0, pressMacMs: $0, reactionMs: $0, moveMs: nil, wrong: [], tooSoon: 0) }
        }
        let ranks = ThumbTest.ranks(trials(right[0], Array(repeating: 300, count: 12)) + trials(right[1], [200, 220, 240]))
        #expect(ranks["right"]?.map(\.target) == [right[1], right[0]])
        #expect(ranks["right"]?.first?.enough == false)
        #expect(ranks["right"]?.last?.enough == true)
        #expect(ranks["right"]?.first?.middleHalf == 210 ... 230)
    }
}
