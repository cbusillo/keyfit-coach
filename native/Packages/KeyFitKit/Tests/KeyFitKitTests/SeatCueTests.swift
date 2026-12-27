import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the cue comes for a moment's movement, stays after the person sits back, or takes leaning back for leaning in.
struct SeatCueTests {
    /// Upright for the first 40 seconds, then `lean` upper arms toward the screen for `seconds`, then upright again. One look every two seconds.
    private func run(_ camera: CameraRole, lean: Double, seconds: Double) -> (cue: SeatCue, on: [Double]) {
        var cue = SeatCue(camera: camera), on: [Double] = []
        let arm = 0.18, way = camera == .left ? -1.0 : 1.0
        for t in stride(from: 0.0, through: 40 + seconds + 20, by: 2) {
            let x = 0.4 + (t >= 40 && t < 40 + seconds ? lean * arm * way : 0) + (Int(t) % 4 == 0 ? 0.001 : -0.001)
            cue.add(SideView(ear: x + 0.03, shoulder: x, upperArm: arm), ms: t * 1000)
            if (cue.now == .leaning) { on.append(t) }
        }
        return (cue, on)
    }

    @Test(arguments: [CameraRole.left, .right]) func aLastingLeanShowsAndSittingBackClearsIt(camera: CameraRole) throws {
        let (cue, on) = run(camera, lean: 0.2, seconds: 30)
        #expect(cue.times == [.leaning: 1] && !(cue.now == .leaning))
        #expect(try #require(on.first) >= 40 + SeatCue.usualLastsMs / 1000 && on.last! < 70)
    }

    @Test func aMomentOrLeaningBackIsNothing() {
        #expect(run(.right, lean: 0.2, seconds: 2).on.isEmpty)
        #expect(run(.right, lean: -0.3, seconds: 30).on.isEmpty)
    }

    /// Breaks when two short leans with the person out of sight between them count as one long one.
    @Test func beingOutOfSightIsNotLeaning() {
        var cue = SeatCue(camera: .right)
        func look(_ second: Double, _ x: Double) { cue.add(SideView(ear: x + 0.03, shoulder: x, upperArm: 0.18), ms: second * 1000) }
        for t in stride(from: 0.0, through: 40, by: 2) { look(t, 0.4) }
        look(42, 0.44)
        look(60, 0.44)
        #expect(!(cue.now == .leaning))
        for t in [62.0, 64, 66] { look(t, 0.44) }
        #expect((cue.now == .leaning))
        cue.lost()
        #expect(!(cue.now == .leaning))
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

    /// Breaks when one way of sitting is taken for another, or for sitting well, from either side.
    @Test(arguments: [CameraRole.left, .right]) func eachWayOfSittingIsItself(camera: CameraRole) throws {
        let way = camera == .left ? -1.0 : 1.0
        let ways: [(Seat?, SideView)] = [(nil, moved(way)), (.leaning, moved(way, inward: 0.15, ear: -0.02, shoulder: -0.02)), (.slouching, moved(way, ear: 0.15, shoulder: 0.12)),
                                         (.slouching, moved(way, ear: 0.12)), (.slouching, moved(way, inward: 0.155, ear: 0.052, shoulder: 0.1)), (.leaning, moved(way, inward: 0.337, ear: 0.051, shoulder: 0.059)), (.shouldersUp, moved(way, shoulder: -0.12)), (nil, moved(way, ear: 0.03, shoulder: 0.03))]
        for (seat, view) in ways {
            var cue = SeatCue(camera: camera, good: GoodSeat(view: moved(way), hand: [0, 0], limits: [:]))
            for t in 0 ..< 5 { cue.add(view, ms: Double(t) * 2000) }
            #expect(cue.now == seat)
        }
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

    /// Breaks when sitting taller than the shown position, or an ear only guessed at under a headset's band, is called raised shoulders: both were on
    /// December 27, to someone sitting straight.
    @Test func sittingTallerOrAHiddenEarIsNoFault() {
        func says(_ view: SideView, ear: Double, shownWith: Double? = nil) -> Seat? {
            var cue = SeatCue(camera: .right, good: GoodSeat(view: moved(1), hand: [0, 0], limits: ["shouldersUp": 0.042], earSureness: shownWith))
            for t in 0 ..< 6 { cue.add(view, ear: ear, ms: Double(t) * 2000) }
            return cue.now
        }
        let shrug = moved(1, ear: -0.01, shoulder: -0.07), taller = moved(1, ear: -0.08, shoulder: -0.13)
        #expect(says(shrug, ear: 0.85) == .shouldersUp && says(taller, ear: 0.85) == nil && says(shrug, ear: 0.7) == nil)
        // Shown with the headset on, the ear is as good as it was then.
        #expect(says(shrug, ear: 0.7, shownWith: 0.72) == .shouldersUp)
        // Moving in is seen by the shoulder all the same.
        #expect(says(moved(1, inward: 0.2), ear: 0.6) == .leaning)
    }
}
