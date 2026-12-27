import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the figure fades before the part holds, stays gone after a slip, or teaches more than one thing at a time.
struct SeatStepsTests {
    private func lesson(_ off: Double, others: [String: Double] = [:], back: Bool = false) -> SeatLesson {
        SeatLesson(off: others.merging(["headBack": off]) { $1 }, headOver: 1 - off, wentBack: back, looks: 180)
    }

    private func steps(_ offs: Double...) -> SeatSteps { SeatSteps(offs.map { lesson($0) }) }

    @Test func threeGoodLessonsRunningAreAStep() {
        #expect(steps().step == 0 && steps().waitMs == 3000)
        #expect(steps(0.05, 0.05).step == 0 && steps(0.05, 0.05, 0.2, 0.05).step == 0)
        #expect(steps(0.05, 0.1, 0).waitMs == 10_000 && steps(0, 0, 0, 0, 0, 0).waitMs == 30_000)
    }

    @Test func aSlipIsAStepBack() {
        #expect(steps(0, 0, 0, 0.3).step == 0 && steps(0, 0, 0, 0, 0, 0, 0.3).step == 1 && steps(0.9, 0.9, 0.9).step == 0)
        #expect(SeatSteps([lesson(0), lesson(0), lesson(0), lesson(0.1, back: true)]).step == 0)
    }

    @Test func theNextPartComesOnceOneHolds() {
        let held = Array(repeating: lesson(0, others: ["moveBack": 0.3, "forearmUp": 0.2]), count: 9)
        #expect(SeatSteps(Array(held.dropLast())).part == .headBack && SeatSteps(held).part == .moveBack && SeatSteps(held).waitMs == 3000)
        // Nothing else is off enough: it stays, silent.
        #expect(SeatSteps(Array(repeating: lesson(0, others: ["moveBack": 0.05]), count: 12)).part == .headBack)
    }

    @Test func aSlipThatLastsIsSeenWithinTheLesson() throws {
        let steps = steps(0, 0, 0, 0, 0, 0)
        var tally = SeatSteps.Tally(), back = 0
        for i in 0 ..< 180 { back += tally.add(head: i < 100 ? 2 : 11, off: [.moveBack: i % 2 == 0 ? 1 : -1], steps: steps) ? 1 : 0 }
        let lesson = try #require(tally.lesson)
        #expect(back == 1 && lesson.wentBack && lesson.off["moveBack"] == 0.5 && abs(lesson.headOver - 100.0 / 180) < 0.001 && abs(lesson.off["headBack"]! - 80.0 / 180) < 0.001)
        var short = SeatSteps.Tally()
        for _ in 0 ..< 20 { _ = short.add(head: 0, off: [:], steps: steps) }
        #expect(short.lesson == nil)
    }

    /// Breaks when a part that has gone quiet is never looked at again, or comes back too soon or for nothing.
    @Test func aQuietPartIsLookedAtAgainAfterAWeek() {
        func at(_ day: Int, _ off: Double) -> SeatLesson {
            SeatLesson(off: ["headBack": off, "moveBack": 0.3], headOver: 1 - off, wentBack: false, looks: 180, at: Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86400).ISO8601Format())
        }
        // Three days of three lessons, and the head holds: on to the next part.
        let held = (0 ..< 9).map { at($0 / 3, 0.05) }
        #expect(SeatSteps(held).part == .moveBack)
        #expect(SeatSteps(held + [at(5, 0.4), at(5, 0.4), at(6, 0.4)]).part == .moveBack)
        #expect(SeatSteps(held + [at(9, 0.4), at(10, 0.4)]).part == .moveBack)
        let back = SeatSteps(held + [at(9, 0.4), at(10, 0.4), at(10, 0.4)])
        #expect(back.part == .headBack && back.step == 0)
        #expect(SeatSteps(held + [at(9, 0.1), at(10, 0.4), at(10, 0.1)]).part == .moveBack)
    }

    /// Breaks when a lesson with hair over the ear gives a number for the head, moves the steps, or passes without a word: a guessed ear once
    /// made the head's share go from a tenth to most of a lesson.
    @Test func aHiddenEarSaysNothingOfTheHead() {
        let judge = SeatJudge(camera: .right, headLimit: SeatSteps.headLimit), steps = SeatSteps()
        func look(_ ear: Double) -> SeatLook { SeatLook(view: SideView(ear: 0.5, shoulder: 0.5, upperArm: 0.18, earDown: 0.1, shoulderDown: 0.2), ear: ear, elbow: 95, forearm: 0) }
        func tally(_ ears: [Double]) -> SeatSteps.Tally {
            var tally = SeatSteps.Tally()
            for ear in ears { _ = tally.add(head: judge.head(look(ear)), off: [:], steps: steps) }
            return tally
        }
        let hidden = tally(Array(repeating: 0.63, count: 170) + Array(repeating: 0.8, count: 10))
        #expect(hidden.lesson == nil && hidden.hidesEar)
        let seen = tally(Array(repeating: 0.8, count: 80) + Array(repeating: 0.63, count: 100))
        #expect(seen.lesson?.looks == 80 && !seen.hidesEar)
        // Over before it could tell: not hair.
        #expect(!tally(Array(repeating: 0.63, count: 20)).hidesEar)
    }

    /// Breaks when a part not being learned is pointed at, or the head waits for the wider limit.
    @Test func onlyThePartBeingLearnedIsShown() {
        var cue = SeatCue(only: .headBack), judge = SeatJudge(camera: .right, headLimit: SeatSteps.headLimit)
        func look(_ head: Double) -> SeatLook { SeatLook(view: SideView(ear: 0.5 + head / 100, shoulder: 0.5, upperArm: 0.18, earDown: 0.1, shoulderDown: 0.2), elbow: 70, forearm: 0) }
        // 9 hundredths over 10 down is some 42 degrees; 1.5 is 8.5, 1.2 is 6.8.
        for (i, head) in [1.5, 1.5, 1.5].enumerated() { cue.add(judge.add(look(head), ms: Double(i) * 2000), ms: Double(i) * 2000) }
        #expect(cue.now == .headBack)
        cue.add(judge.add(look(1.0), ms: 6000), ms: 6000)
        #expect(cue.now == nil && judge.off(look(1.0))[.moveBack]! >= 1)
    }
}
