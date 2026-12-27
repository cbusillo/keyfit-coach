@testable import KeyFitKit
import Testing

/// Breaks when the wrist check moves on before the person is in the pose, or never does.
struct WristPosesTests {
    /// Both hands at these degrees for a while, read 50 times a second; returns how many poses were held.
    private func hold(_ run: inout WristPoseRun, left: Double, right: Double?, from: Double, ms: Double = 1500, shake: Double = 0) -> Int {
        var held = 0
        for step in stride(from: 0, to: ms, by: 20) {
            let wobble = Int(step / 20) % 2 == 0 ? shake : -shake
            run.add(.left, degrees: left + wobble, ms: from + step)
            if let right { run.add(.right, degrees: right + wobble, ms: from + step) }
            if run.check(ms: from + step) { held += 1 }
        }
        return held
    }

    @Test func eachPoseWaitsForTheHands() {
        var run = WristPoseRun()
        // Moving, or one hand missing, is not a pose.
        #expect(hold(&run, left: 6, right: -3, from: 0, shake: 5) == 0)
        #expect(hold(&run, left: 6, right: nil, from: 5000) == 0)
        // Whatever each hand reads when held still first is its straight.
        #expect(hold(&run, left: 6, right: -3, from: 10000) == 1 && run.pose == .outward)
        #expect(hold(&run, left: 6, right: -3, from: 20000) == 0)
        #expect(hold(&run, left: 20, right: -3, from: 30000) == 0)
        #expect(hold(&run, left: 14, right: 9, from: 35000) == 0)
        #expect(hold(&run, left: 19, right: 10, from: 40000) == 1 && run.pose == .straight)
        #expect(hold(&run, left: 7, right: -2, from: 50000) == 1 && run.pose == .inward)
        #expect(hold(&run, left: -2, right: -11, from: 60000) == 1 && run.pose == nil)
    }

    @Test func aPoseIsNotHeldTwiceByStayingInIt() {
        var run = WristPoseRun()
        #expect(hold(&run, left: 0, right: 0, from: 0, ms: 8000) == 1)
        #expect(run.shown(.left) == 0)
    }
}
