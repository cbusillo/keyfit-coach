import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the cue comes for a moment's movement, stays once it is put right, or calls wrong what is inside the published ranges.
struct SeatCueTests {
    /// Someone seen from either side with these angles, their hand on the keys at 0.7, 0.4. Up to `inward` upper arms nearer to the keys.
    private func look(_ camera: CameraRole = .right, head: Double = 0.05, upperArm: Double = 8, forearm: Double = 0, inward: Double = 0, ear: Double = 0.85, neck: Double = 0.58, higher: Double = 0) -> SeatLook {
        let way = camera == .left ? -1.0 : 1.0, arm = 0.18, x = 0.5 + way * (inward - 1.1) * arm, down = 0.4 - (1 + higher) * arm
        return SeatLook(view: SideView(ear: x + way * head * arm, shoulder: x, upperArm: arm, earDown: down - neck * arm, shoulderDown: down), ear: ear,
                        elbow: 90 + upperArm - forearm, forearm: forearm, hand: [0.5, 0.4])
    }

    private func says(_ looks: [SeatLook], camera: CameraRole = .right, good: GoodSeat? = nil) -> SeatFix? {
        var cue = SeatCue(camera: camera, good: good)
        for (i, look) in looks.enumerated() { cue.add(look, ms: Double(i) * 2000) }
        return cue.now
    }

    private func own(_ camera: CameraRole = .right) -> GoodSeat { GoodSeat(view: look(camera).view, hand: [0.5, 0.4], limits: ["slouching": 0.054, "shouldersUp": 0.042]) }

    @Test(arguments: [CameraRole.left, .right]) func eachPartIsNamedAndWhichWay(camera: CameraRole) {
        let ways: [(SeatFix?, SeatLook)] = [
            (nil, look(camera)), (.headBack, look(camera, head: 0.25)), (.moveBack, look(camera, upperArm: -12)), (.upperArmBack, look(camera, upperArm: 26)),
            (.forearmDown, look(camera, upperArm: 16, forearm: 15)), (.forearmUp, look(camera, forearm: -15)),
            // Bent past square with each part just inside its own range: the one nearer to its limit.
            (.forearmDown, look(camera, upperArm: 2, forearm: 9)), (.moveBack, look(camera, upperArm: -5, forearm: 4)),
            // The body before the arms.
            (.headBack, look(camera, head: 0.2, upperArm: 30)),
            (.sitTaller, look(camera, higher: -0.12)), (.shouldersDown, look(camera, neck: 0.5, higher: 0.08)),
        ]
        for (fix, view) in ways { #expect(says(Array(repeating: view, count: 9), camera: camera, good: own(camera)) == fix) }
    }

    /// Breaks when a place in the picture, a rolled chair or a back that leans back is called wrong: all three were on December 27, to someone sitting well.
    @Test func whereSomeoneIsIsNoFault() {
        for inward in [-0.6, -0.25, 0.25, 0.6] { #expect(says(Array(repeating: look(inward: inward), count: 20), good: own()) == nil) }
        #expect(says(Array(repeating: look(head: -0.4, upperArm: 18), count: 20), good: own()) == nil)
        // From another place the person's own heights say nothing, whatever they are; without any saved, neither.
        #expect(says(Array(repeating: look(inward: 0.3, higher: -0.12), count: 20), good: own()) == nil && says(Array(repeating: look(higher: -0.12), count: 20)) == nil)
        // Scratching one's head is not typing with the forearms up.
        #expect(says(Array(repeating: look(upperArm: 60, forearm: 80), count: 20), good: own()) == nil)
        // The angles still count there.
        #expect(says(Array(repeating: look(head: 0.3, inward: 0.3), count: 20), good: own()) == .headBack)
    }

    @Test func itHasToLastAndGoesOnceItIsRight() {
        let well = look(), ahead = look(head: 0.25)
        #expect(says([well, well, ahead, ahead]) == nil && says([well, well, ahead, ahead, ahead]) == .headBack)
        // Just inside its slack it stays; inside the range it goes.
        #expect(says([ahead, ahead, ahead, look(head: 0.16)]) == .headBack && says([ahead, ahead, ahead, look(head: 0.14)]) == nil)
        // Two short ones with the person out of sight between them are not one long one.
        var cue = SeatCue(camera: .right)
        for t in [0.0, 2, 20, 22] { cue.add(ahead, ms: t * 1000) }
        #expect(cue.now == nil)
        cue.add(ahead, ms: 24_000)
        #expect(cue.now == .headBack && cue.times == [.headBack: 1])
        cue.lost()
        #expect(cue.now == nil)
    }

    /// Breaks when the elbow's bend ignores that a picture is wider than it is tall.
    @Test func theElbowsBendIsAsItLooks() throws {
        let level = BodyPoints(points: [.shoulder: [0.4, 0.2], .elbow: [0.4, 0.6], .wrist: [0.6, 0.6]], tall: 0.5)
        #expect(abs(try #require(level.elbowDegrees) - 90) < 0.01)
        let raised = BodyPoints(points: [.shoulder: [0.4, 0.2], .elbow: [0.4, 0.6], .wrist: [0.6, 0.2]], tall: 0.5)
        #expect(abs(try #require(raised.elbowDegrees) - 45) < 0.01)
        #expect(BodyPoints(points: [.elbow: [0.4, 0.6]], tall: 0.5).elbowDegrees == nil)
    }

    /// Breaks when a wrist bent up reads as down on one side, or the far hand is taken for the near one.
    @Test(arguments: [CameraRole.left, .right]) func theWristsBendIsUpFromTheForearm(camera: CameraRole) throws {
        let way = camera == .left ? -1.0 : 1.0
        func hand(_ x: Double, up: Double) -> [[Double]] {
            var points = [[Double]](repeating: [x, 0.5], count: 21)
            let at = (up + BodyPoints.knuckleDegrees) * .pi / 180
            points[9] = [x + way * 0.05 * cos(at), 0.5 - 0.05 * sin(at) / 0.5]
            return points
        }
        let body = BodyPoints(points: [.elbow: [0.5, 0.5], .wrist: [0.5 + way * 0.2, 0.5]], tall: 0.5), near = 0.5 + way * 0.2
        for up in [-10.0, 0, 25] { #expect(abs(try #require(body.wristUpDegrees(hands: [hand(near + way * 0.15, up: 60), hand(near, up: up)], camera: camera)) - up) < 0.1) }
        #expect(body.wristUpDegrees(hands: [hand(near + way * 0.15, up: 0)], camera: camera) == nil)
    }

    private static let tall = SideView(ear: 0.43, shoulder: 0.4, upperArm: 0.18, earDown: 0.1, shoulderDown: 0.21)
    /// Moved by shares of an upper arm: in, the ear down, the shoulder down.
    private func moved(_ way: Double, inward: Double = 0, ear: Double = 0, shoulder: Double = 0) -> SideView {
        SideView(ear: 0.5 + way * (Self.tall.ear - 0.5 + inward * 0.18), shoulder: 0.5 + way * (Self.tall.shoulder - 0.5 + inward * 0.18), upperArm: 0.18,
                 earDown: 0.1 + ear * 0.18, shoulderDown: 0.21 + shoulder * 0.18)
    }

    /// Breaks when a shown position is not learned, or a way that looks like sitting well gets a limit of its own.
    @Test func whatIsShownSetsTheLimits() throws {
        func looks(_ seat: Seat?, _ view: SideView) -> [(seat: Seat?, view: SideView, hand: [Double])] { (0 ..< 10).map { _ in (seat, view, [0.6, 0.4]) } }
        let shown = try #require(GoodSeat.shown(looks(nil, moved(1)) + looks(.leaning, moved(1, inward: 0.12)) + looks(.slouching, moved(1, ear: 0.5, shoulder: 0.4)) + looks(.shouldersUp, moved(1)), camera: .right))
        #expect(shown.unclear == [.shouldersUp] && shown.good.view == moved(1))
        #expect(shown.good.limit(.leaning) < GoodSeat.usual[.leaning]! && shown.good.limit(.slouching) == GoodSeat.usual[.slouching])
        #expect(shown.good.holds(hand: [0.61, 0.4]) && !shown.good.holds(hand: [0.65, 0.4]))
        #expect(GoodSeat.shown(looks(.leaning, moved(1)), camera: .right) == nil)
    }

    /// Breaks when sitting taller than the shown position, or an ear only guessed at under a headset's band, is called raised shoulders or a head ahead.
    @Test func sittingTallerOrAHiddenEarIsNoFault() {
        func says(_ look: SeatLook, shownWith: Double? = nil) -> SeatFix? {
            var good = own()
            good.earSureness = shownWith
            return self.says(Array(repeating: look, count: 9), good: good)
        }
        #expect(says(look(neck: 0.5, higher: 0.08)) == .shouldersDown && says(look(neck: 0.53, higher: 0.13)) == nil && says(look(ear: 0.7, neck: 0.5, higher: 0.08)) == nil)
        // Shown with the headset on, the ear is as good as it was then.
        #expect(says(look(ear: 0.7, neck: 0.5, higher: 0.08), shownWith: 0.72) == .shouldersDown)
        #expect(says(look(head: 0.3, ear: 0.6)) == nil && says(look(upperArm: -12, ear: 0.6)) == .moveBack)
    }

    /// Breaks when the wrist never changes color, as on December 27, flickers at the edge of its range, or one stray look bends it.
    @Test func theWristIsMarkedByItsMiddle() {
        var mark = WristMark()
        func after(_ values: [Double?]) -> WristMark.Way? {
            for value in values { mark.add(value) }
            return mark.way
        }
        #expect(after([8, 8]) == nil && after(Array(repeating: 8, count: 15)) == .straight && after([48, -30, 48]) == .straight)
        // Just outside it stays what it was, from either side.
        #expect(after(Array(repeating: 18, count: 20)) == .straight && after(Array(repeating: 22, count: 20)) == .up && after(Array(repeating: 18, count: 20)) == .up)
        #expect(after(Array(repeating: 12, count: 20)) == .straight && after(Array(repeating: -24, count: 20)) == .down)
        // The hand gone from sight, nothing is said of it.
        #expect(after(Array(repeating: nil, count: 15)) == nil)
    }

    /// Breaks when a saved position is used on a picture at another zoom.
    @Test func aPositionIsForOneLensAndZoom() {
        var good = own()
        let aimed = CaptureSettings(arguments: ["-lens", "ultraWide", "-zoom", "1.3"])
        #expect(good.fits(aimed))
        (good.lens, good.zoom) = (aimed.lens, aimed.zoom)
        #expect(good.fits(aimed) && !good.fits(CaptureSettings(arguments: ["-lens", "ultraWide", "-zoom", "1"])) && !good.fits(CaptureSettings(arguments: ["-zoom", "1.3"])))
    }
}
