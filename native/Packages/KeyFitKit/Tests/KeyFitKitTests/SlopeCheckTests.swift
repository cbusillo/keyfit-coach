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

    /// The person: what each hand reads once it is asked for, by how long that has lasted; nil is out of sight.
    private typealias Person = (SlopeCheck.Step, HandSides.Side, Double) -> Double?

    /// `gauge`: what the sheet's slope is each time. `typed`: what is entered, the same unless said.
    private func run(_ person: Person, gauge: [Double] = [33.7, 34.2], typed: [String]? = nil, seconds: Double = 120, next: Bool = false, strays: Bool = false) -> (check: SlopeCheck, said: [String]) {
        var check = SlopeCheck(), said: [String] = [], step = SlopeCheck.Step.flat, since = 0.0
        for tick in 0 ..< Int(seconds * 50) {
            let ms = Double(tick) * 20
            var events: [SlopeCheck.Event] = []
            if check.step != step { (step, since) = (check.step, ms) }
            if check.phase == .setting, ms - since > 3000 {
                for key in typed?[step == .right ? 0 : 1] ?? String(gauge[step == .right ? 0 : 1]) { check.press(String(key)) }
                events += check.enter(ms: ms)
                since = ms
            }
            for side in HandSides.Side.allCases where check.phase != .setting {
                let slope = step.onSheet == nil ? 0 : gauge[step == .right ? 0 : 1]
                // Off the sheet, a hand is only seen where a test puts it.
                guard step.hands.contains(side) || strays, let off = person(step, side, (ms - since) / 1000), let look = SlopeCheck.Look(ms: ms, points: hand(side, slope: slope + off + sin(ms) * 0.5)) else { continue }
                check.add(side, look)
            }
            events += check.tick(ms: ms)
            if next, check.offersNext { events += check.next(ms: ms) }
            for case let .say(words) in events { said.append(words) }
            if check.phase == .done { break }
        }
        return (check, said)
    }

    /// Hands that take two seconds to get there and then lie as asked, read with `error` degrees.
    private func good(_ error: @escaping (SlopeCheck.Step, HandSides.Side) -> Double) -> Person { { step, side, s in error(step, side) + (s < 2 ? 40 * sin(s * 9) : 0) } }

    @Test func itGoesOnByItselfOnceTheNumbersAreIn() {
        let (check, said) = run(good { _, _ in 0 })
        #expect(check.phase == .done && check.holds.count == 6 && !check.offersNext)
        #expect(SlopeCheck.results(check.holds).map(\.passed) == [true, true])
        #expect(check.holds.filter { $0.step.onSheet != nil }.map(\.known) == [33.7, 34.2])
        #expect(said.filter { $0 == "Hold still." }.count == 4)
    }

    /// Breaks when an arm that reads wrongly passes, or takes the other arm down with it.
    @Test func eachArmPassesOrFailsByItself() {
        func passed(_ error: @escaping (SlopeCheck.Step, HandSides.Side) -> Double) -> [HandSides.Side: Bool] {
            Dictionary(uniqueKeysWithValues: SlopeCheck.results(run(good(error)).check.holds).map { ($0.side, $0.passed) })
        }
        #expect(passed { step, _ in step == .left ? 4 : 0 } == [.left: true, .right: true])
        #expect(passed { step, _ in step == .left ? -7 : 0 } == [.left: false, .right: true])
        #expect(passed { step, side in step == .flatAgain && side == .right ? 4 : 0 } == [.left: true, .right: false])
    }

    @Test func aMissingOrRestlessHoldDoesNotPass() {
        let holds = run(good { _, _ in 0 }).check.holds
        #expect(SlopeCheck.results(holds.filter { $0.step != .right }).map(\.passed) == [true, false])
        #expect(SlopeCheck.results(holds.map { var hold = $0; hold.spread = 3.5; return hold }).allSatisfy { !$0.passed })
        #expect(SlopeCheck.results([]).isEmpty)
    }

    /// Breaks when a slope outside the band, or no number, lets the hold begin, or the last value has to be cleared by hand.
    @Test func theNumberIsAskedForFirst() {
        #expect(run(good { _, _ in 0 }, typed: ["12", "12"]).check.phase == .setting)
        var entry = SlopeCheck.Entry(33.7)
        #expect(entry.degrees == 33.7)
        for key in ["4", "1", ".", "6", "6"] { entry.press(key) }
        #expect(entry.text == "41.6" && entry.degrees == 41.6)
        entry.press("⌫")
        entry.press("⌫")
        #expect(entry.degrees == 41)
        entry.press("⌫")
        #expect(entry.degrees == nil && !entry.isOut)
        for key in [".", ".", "2"] { entry.press(key) }
        #expect(entry.text == "4.2" && entry.isOut)
        #expect(SlopeCheck.Entry(34).text == "34")
    }

    @Test func aPalmOnTheDeskOrTheWrongSlopeIsSaid() {
        #expect(run { step, _, _ in step == .right ? -33.7 : 0 }.said.contains("Lay your right palm on the sheet."))
        let turned = run { step, _, _ in step == .right ? -67 : 0 }
        #expect(turned.said.contains("The high side goes on your left. Turn it round and enter what the gauge shows then.") && turned.check.step == .right)
        #expect(run(good { _, _ in 0 }, gauge: [39, 39], typed: ["28", "28"]).said.contains("Does the gauge show 28°? If not, pinch Change."))
    }

    /// Breaks when a number typed wrong stays, or the one entered is lost while it is put right.
    @Test func aNumberCanBeChangedBeforeTheHold() {
        var check = SlopeCheck(), ms = 0.0
        func lie(_ slope: Double, until done: (SlopeCheck) -> Bool) {
            while !done(check), ms < 60_000 {
                ms += 20
                for side in HandSides.Side.allCases { check.add(side, SlopeCheck.Look(ms: ms, points: hand(side, slope: slope))!) }
                _ = check.tick(ms: ms)
            }
        }
        lie(0) { $0.phase == .setting }
        for key in ["4", "3"] { check.press(key) }
        #expect(check.enter(ms: ms).count == 1 && check.angle == 43 && !check.change(ms: ms).isEmpty && check.phase == .setting && check.entry.text == "43")
        for key in ["4", "4"] { check.press(key) }
        _ = check.enter(ms: ms)
        lie(44) { $0.step == .left }
        #expect(check.holds.last?.known == 44 && check.change(ms: ms).isEmpty)
    }

    /// Breaks when the wrong hand on the sheet is met with silence, or a free hand resting somewhere is taken for it.
    @Test func theWrongHandIsSaid() {
        let wrong = run({ step, side, _ in step == .right ? (side == .left ? -67.4 : nil) : 0 }, strays: true)
        #expect(wrong.said.contains("That is your left hand. Use your right.") && wrong.check.step == .right)
        let resting = run({ step, side, _ in step.hands.contains(side) ? 0 : -33.7 }, strays: true)
        #expect(resting.check.phase == .done && !resting.said.contains { $0.hasPrefix("That is") })
    }

    @Test func aHandOutOfSightIsAskedForAndTheHoldTakenAgain() {
        let (check, said) = run { step, side, s in step == .flat && side == .left && (2.5 ..< 10).contains(s) ? nil : 0 }
        #expect(said.contains("Can't see your left hand.") && check.phase == .done && check.holds.count == 6)
        #expect(run { _, _, _ in nil }.said == [SlopeCheck.Step.flat.words, "Can't see your hands."])
    }

    @Test func handsThatNeverRestAreAskedToAndNothingIsTaken() {
        let (check, said) = run({ _, _, s in 12 * sin(s * 5) }, seconds: 40)
        #expect(check.sights == [.left: .seen, .right: .seen] && check.holds.isEmpty && said.contains("Hold both hands still.") && said.count == 2)
    }

    /// Breaks when a reading far off keeps the person there for good.
    @Test func nextGoesOnWhereTheReadingIsFarOff() {
        let off = good { step, _ in step == .left ? -20 : 0 }
        #expect(run(off).check.step == .left)
        let (check, _) = run(off, next: true)
        #expect(check.phase == .done && check.holds.filter(\.saidSo).map(\.step) == [.left] && SlopeCheck.results(check.holds).map(\.passed) == [false, true])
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
