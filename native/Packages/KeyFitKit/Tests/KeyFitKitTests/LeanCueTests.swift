import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the cue comes for a moment's movement, stays after the person sits back, or takes leaning back for leaning in.
struct LeanCueTests {
    /// Upright for the first 40 seconds, then `lean` upper arms toward the screen for `seconds`, then upright again. One look every two seconds.
    private func run(_ camera: CameraRole, lean: Double, seconds: Double) -> (cue: LeanCue, on: [Double]) {
        var cue = LeanCue(camera: camera), on: [Double] = []
        let arm = 0.18, way = camera == .left ? -1.0 : 1.0
        for t in stride(from: 0.0, through: 40 + seconds + 20, by: 2) {
            let x = 0.4 + (t >= 40 && t < 40 + seconds ? lean * arm * way : 0) + (Int(t) % 4 == 0 ? 0.001 : -0.001)
            cue.add(SideView(ear: x + 0.03, shoulder: x, upperArm: arm), ms: t * 1000)
            if cue.leaning { on.append(t) }
        }
        return (cue, on)
    }

    @Test(arguments: [CameraRole.left, .right]) func aLastingLeanShowsAndSittingBackClearsIt(camera: CameraRole) throws {
        let (cue, on) = run(camera, lean: 0.2, seconds: 30)
        #expect(cue.times == 1 && !cue.leaning)
        #expect(try #require(on.first) >= 40 + LeanCue.lastsMs / 1000 && on.last! < 70)
    }

    @Test func aMomentOrLeaningBackIsNothing() {
        #expect(run(.right, lean: 0.2, seconds: 4).on.isEmpty)
        #expect(run(.right, lean: -0.3, seconds: 30).on.isEmpty)
    }

    /// Breaks when two short leans with the person out of sight between them count as one long one.
    @Test func beingOutOfSightIsNotLeaning() {
        var cue = LeanCue(camera: .right)
        func look(_ second: Double, _ x: Double) { cue.add(SideView(ear: x + 0.03, shoulder: x, upperArm: 0.18), ms: second * 1000) }
        for t in stride(from: 0.0, through: 40, by: 2) { look(t, 0.4) }
        look(42, 0.44)
        look(60, 0.44)
        #expect(!cue.leaning)
        for t in [62.0, 64, 66] { look(t, 0.44) }
        #expect(cue.leaning)
        cue.lost()
        #expect(!cue.leaning)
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
}
