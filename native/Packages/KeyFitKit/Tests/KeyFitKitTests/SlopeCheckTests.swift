import Foundation
@testable import KeyFitKit
import Testing

/// Made-up hands lying on known slopes, played through the whole check.
struct SlopeCheckTests {
    /// A hand on a slope, pointing `heading` to the right: its knuckles stand unevenly and run aslant, as real ones do.
    private func hand(_ side: HandSides.Side, slope: Double, heading: Double = 0) -> [[Double]] {
        let s = slope * .pi / 180, h = heading * .pi / 180, inward = side == .left ? 1.0 : -1.0
        /// Toward the index finger's side, out of the back of the hand, and toward the fingers.
        func point(_ u: Double, _ up: Double, _ v: Double) -> [Double] {
            let across = inward * (u * cos(s) - up * sin(s))
            return [across * cos(h) + v * sin(h), u * sin(s) + up * cos(s), across * sin(h) - v * cos(h)]
        }
        var points = Array(repeating: point(0, 0, 0.09), count: 21)
        (points[0], points[5], points[9], points[17]) = (point(0, 0.03, 0), point(0.03, 0.01, 0.10), point(0.01, 0.01, 0.10), point(-0.04, 0, 0.075))
        return points
    }

    /// The person: what each hand reads during a step, by how long the step has lasted; nil is out of sight.
    private typealias Person = (SlopeCheck.Step, HandSides.Side, Double) -> (slope: Double, heading: Double)?

    private func run(_ person: Person, seconds: Double = 90, next: Bool = false) -> (check: SlopeCheck, said: [String]) {
        var check = SlopeCheck(), said: [String] = [], step = SlopeCheck.Step.flat, since = 0.0
        for tick in 0 ..< Int(seconds * 50) {
            let ms = Double(tick) * 20
            if check.step != step { (step, since) = (check.step, ms) }
            for side in HandSides.Side.allCases {
                guard let now = person(check.step, side, (ms - since) / 1000), let look = SlopeCheck.Look(ms: ms, points: hand(side, slope: now.slope + sin(ms) * 0.5, heading: now.heading)) else { continue }
                check.add(side, look)
            }
            var events = check.tick(ms: ms)
            if next, check.offersNext { events += check.next(ms: ms) }
            for case let .say(words) in events { said.append(words) }
            if check.phase == .done { break }
        }
        return (check, said)
    }

    /// Hands that take two seconds to get there and then lie as asked, read with `error` degrees at each slope.
    private func good(_ error: @escaping (SlopeCheck.Step, HandSides.Side) -> Double) -> Person {
        { step, side, s in (step.slope(side) + error(step, side) + (s < 2 ? 40 * sin(s * 9) : 0), 0) }
    }

    @Test func itGoesThroughByItselfAndPasses() {
        let (check, said) = run(good { _, _ in 0 })
        #expect(check.phase == .done && check.holds.count == 8 && !check.offersNext)
        #expect(SlopeCheck.results(check.holds).map(\.passed) == [true, true])
        #expect(said.filter { $0 == "Hold still." }.count == 4 && said.count == 9)
    }

    /// Breaks when an arm that reads wrongly passes, or takes the other arm down with it.
    @Test func eachArmPassesOrFailsByItself() {
        func passed(_ error: @escaping (SlopeCheck.Step, HandSides.Side) -> Double) -> [HandSides.Side: Bool] {
            Dictionary(uniqueKeysWithValues: SlopeCheck.results(run(good(error)).check.holds).map { ($0.side, $0.passed) })
        }
        #expect(passed { $1 == .left ? 4 * $0.slope(.left) / 60 : 0 } == [.left: true, .right: true])
        #expect(passed { $1 == .left ? -8 * $0.slope(.left) / 60 : 0 } == [.left: false, .right: true])
        #expect(passed { $0 == .flatAgain && $1 == .right ? 4 : 0 } == [.left: true, .right: false])
    }

    @Test func aMissingOrRestlessHoldDoesNotPass() {
        let holds = run(good { _, _ in 0 }).check.holds
        #expect(SlopeCheck.results(holds.filter { $0.step != .thirtyRight }).allSatisfy { !$0.passed })
        #expect(SlopeCheck.results(holds.map { var hold = $0; hold.spread = 3.5; return hold }).allSatisfy { !$0.passed })
        #expect(SlopeCheck.results([]).isEmpty)
    }

    /// Breaks when a block the wrong way round, or not turned, is taken as right.
    @Test func aBlockTheWrongWayRoundIsSaid() {
        let turned: Person = { step, side, s in ((step == .thirtyLeft && s < 8 ? SlopeCheck.Step.thirtyRight : step).slope(side), 0) }
        let (check, said) = run(turned)
        #expect(said.contains("30 goes on the left. Turn the block round.") && SlopeCheck.results(check.holds).allSatisfy(\.passed))
        let never: Person = { step, side, _ in ((step == .thirtyRight ? SlopeCheck.Step.thirtyLeft : step).slope(side), 0) }
        #expect(run(never).check.step == .thirtyRight)
    }

    @Test func aHandOutOfSightIsAskedForAndTheHoldTakenAgain() {
        let lost: Person = { step, side, s in step == .flat && side == .left && (2.5 ..< 10).contains(s) ? nil : (step.slope(side), 0) }
        let (check, said) = run(lost)
        #expect(said.contains("Can't see your left hand.") && check.phase == .done && check.holds.count == 8)
        #expect(run { _, _, _ in nil }.said == [SlopeCheck.Step.flat.words, "Can't see your hands."])
    }

    @Test func handsThatNeverRestAreAskedToAndNothingIsTaken() {
        let (check, said) = run({ step, side, s in (step.slope(side) + 12 * sin(s * 5), 0) }, seconds: 40)
        #expect(check.sights == [.left: .seen, .right: .seen])
        #expect(check.holds.isEmpty && said.contains("Hold both hands still.") && said.count == 2)
    }

    /// Breaks when fingers turned in, or knuckles that run aslant, read as another slope.
    @Test func turnedInFingersStillReadTheSlope() {
        let check = run { step, side, _ in (step.slope(side), step.usesBlock ? (side == .left ? 15 : -15) : 0) }.check
        #expect(SlopeCheck.results(check.holds).allSatisfy { $0.passed && $0.rows.allSatisfy { abs($0.read - $0.known) < 2 } })
    }

    /// Breaks when a reading far off keeps the person there for good, or Next takes the hold before the hands are back.
    @Test func nextGoesOnWhereTheReadingIsFarOff() {
        let off = good { $0.usesBlock && $1 == .left ? -28 : 0 }
        #expect(run(off).check.step == .thirtyLeft)
        let (check, _) = run(off, next: true)
        #expect(check.phase == .done && check.holds.filter(\.saidSo).allSatisfy { $0.step.usesBlock } && SlopeCheck.results(check.holds).map(\.passed) == [false, true])
    }

    /// Breaks when hands that lie right have to wait for the voice, or a hint talks over it.
    @Test func aHoldDoesNotWaitForTheVoiceAndHintsDo() {
        func first(_ slope: Double) -> SlopeCheck {
            var check = SlopeCheck()
            for tick in 0 ..< 150 {
                let ms = Double(tick) * 20
                for side in HandSides.Side.allCases { check.add(side, SlopeCheck.Look(ms: ms, points: hand(side, slope: slope))!) }
                _ = check.tick(ms: ms, speaking: true)
            }
            return check
        }
        let right = first(0), wrong = first(40)
        #expect(right.phase != .waiting && right.sights == [.left: .right, .right: .right])
        #expect(wrong.phase == .waiting && wrong.hint.isEmpty && wrong.sights == [.left: .seen, .right: .seen])
    }
}
