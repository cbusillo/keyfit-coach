import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when a target is passed without being held, is never reached by someone sitting as the guidance says, or reads the wrong way round from
/// one side.
struct SeatGuideTests {
    /// Shoulder, an arm of 0.2 hanging `ahead` degrees, the elbow bent `bend`, the ear `head` arms ahead and the shoulder raised by `up` arms.
    private func body(_ camera: CameraRole, ahead: Double = 5, bend: Double = 100, head: Double = 0.05, up: Double = 0) -> BodyPoints {
        let way = camera == .left ? -1.0 : 1.0, a = ahead * .pi / 180, b = (ahead + 180 - bend) * .pi / 180
        let shoulder = [0.5, 0.4 - up * 0.2], elbow = [0.5 + way * 0.2 * sin(a), shoulder[1] + 0.2 * cos(a)]
        return BodyPoints(points: [.shoulder: shoulder, .elbow: elbow, .wrist: [elbow[0] + way * 0.2 * sin(b), elbow[1] + 0.2 * cos(b)], .ear: [0.5 + way * head * 0.2, 0.27]], tall: 1)
    }

    /// Looks five times a second for `seconds`; true when it moved on.
    private func hold(_ guide: inout SeatGuide, _ body: BodyPoints, wrist: Double? = 5, from: inout Double, seconds: Double = 2.4) -> Bool {
        for _ in 0 ..< Int(seconds * 5) {
            from += 200
            if guide.add(body, wristUp: wrist, ms: from) { return true }
        }
        return false
    }

    @Test(arguments: [CameraRole.left, .right]) func sittingWellPassesEveryTarget(camera: CameraRole) {
        var guide = SeatGuide(camera: camera), ms = 0.0
        #expect(!hold(&guide, body(camera), from: &ms) && guide.target == .back)
        guide.confirm()
        #expect(hold(&guide, body(camera), from: &ms) && guide.target == .shoulders)
        // Not by keeping still: they go up, then down.
        #expect(!hold(&guide, body(camera), from: &ms))
        #expect(!hold(&guide, body(camera, up: 0.12), from: &ms) && guide.wasUp)
        #expect(hold(&guide, body(camera), from: &ms) && guide.target == .upperArm)
        #expect(hold(&guide, body(camera), from: &ms) && guide.target == .elbow)
        // From here on only with the hands on the keys: held in the air it never counts.
        for next in [SeatGuide.Target.forearm, .wrist, nil] {
            #expect(!hold(&guide, body(camera), from: &ms))
            #expect(guide.tap(ms: ms) && guide.target == next)
        }
    }

    @Test(arguments: [CameraRole.left, .right]) func whatIsOffSaysWhichWay(camera: CameraRole) {
        var guide = SeatGuide(camera: camera), ms = 0.0
        guide.confirm()
        #expect(!hold(&guide, body(camera, head: 0.4), from: &ms) && guide.hint == "Your head is forward.")
        // A moment there is not holding it.
        #expect(!hold(&guide, body(camera), from: &ms, seconds: 1) && !hold(&guide, body(camera, head: 0.4), from: &ms))
        guide.skip()
        guide.skip()
        #expect(guide.skipped == [.head, .shoulders] && guide.target == .upperArm)
        guide.confirm()
        #expect(!hold(&guide, body(camera, bend: 80), from: &ms) && guide.hint.contains("too bent"))
        #expect(!hold(&guide, body(camera, bend: 140), from: &ms) && guide.hint.contains("too straight"))
    }

    /// Breaks when a covered ear is not asked about, or is asked about for ever.
    @Test func hairOverTheEarIsAskedAboutFirst() {
        var check = SetupCheck(camera: .right), covered = body(.right)
        covered.earSureness = 0.67
        for _ in 0 ..< 5 { check.add(covered) }
        #expect(check.fix == .hair)
        check.skipsHair = true
        #expect(check.fix == nil)
        covered.earSureness = 0.8
        var clear = SetupCheck(camera: .right)
        for _ in 0 ..< 5 { clear.add(covered) }
        #expect(clear.fix == nil)
    }

    /// Breaks when the headset cannot read what it is to show, or shows another step than the Mac.
    @Test func theHeadsetGetsTheSameStep() throws {
        var guide = SeatGuide(camera: .right), ms = 0.0
        guide.confirm()
        _ = hold(&guide, body(.right, head: 0.4), from: &ms)
        let setup = SeatSetup(words: guide.target!.words, hint: guide.hint, chair: 15, guide: guide, held: false, camera: .right, jpeg: Data([1, 2]), body: body(.right), hand: [[0.1, 0.2]])
        for message in [MacMessage.seat(setup), .seat(nil)] {
            #expect(try JSONDecoder().decode(MacMessage.self, from: JSONEncoder().encode(message)) == message)
        }
    }

    /// Breaks when a bent wrist is answered by asking for the hand to be held differently, a lifted shoulder passes, or a change of height goes
    /// unchecked. The first numbers are from someone whose keys were too high for his chair.
    @Test func aBentWristIsTheFurnitures() throws {
        var guide = SeatGuide(camera: .right), ms = 0.0
        guide.confirm()
        _ = hold(&guide, body(.right), from: &ms)
        _ = hold(&guide, body(.right), from: &ms)
        _ = hold(&guide, body(.right, up: 0.12), from: &ms)
        _ = hold(&guide, body(.right), from: &ms)
        _ = hold(&guide, body(.right), from: &ms)
        for _ in 0 ..< 2 {
            _ = hold(&guide, body(.right), from: &ms)
            _ = guide.tap(ms: ms)
        }
        #expect(guide.target == .wrist)
        _ = hold(&guide, body(.right), wrist: 30, from: &ms)
        #expect(!guide.tap(ms: ms) && guide.hint.hasPrefix("Lower the desk or raise your chair, about 2 cm"))
        // Straight, but with the shoulders up.
        _ = hold(&guide, body(.right, up: 0.1), wrist: 0, from: &ms)
        #expect(!guide.tap(ms: ms) && guide.hint == "Let your shoulders drop.")
        // One odd look among steady ones changes nothing.
        _ = hold(&guide, body(.right), wrist: 0, from: &ms)
        _ = guide.add(body(.right), wristUp: 45, ms: ms + 200)
        #expect(guide.inRange)
        // The chair went up and took the elbow with it: that step comes back.
        _ = hold(&guide, body(.right, bend: 80), wrist: 0, from: &ms)
        #expect(guide.tap(ms: ms) && guide.target == .elbow)
    }
}
