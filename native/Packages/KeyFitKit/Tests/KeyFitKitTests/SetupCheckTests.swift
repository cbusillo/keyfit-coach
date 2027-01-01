import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when a good setup is found fault with, or a clearly bad one gets the wrong advice.
struct SetupCheckTests {
    /// A person facing the way `camera` sees them, in a picture as wide as it is tall. Angles in degrees.
    private func fix(_ camera: CameraRole, elbow: Double, forearm: Double, head: Double = 0.15, looks: Int = SetupCheck.looks) -> SetupCheck.Fix? {
        let way = camera == .left ? -1.0 : 1.0, arm = 0.2, radians = Double.pi / 180
        let at = [0.5, 0.5], wrist = [at[0] + way * 0.2 * cos(forearm * radians), at[1] - 0.2 * sin(forearm * radians)]
        let up = (forearm + elbow) * radians, shoulder = [at[0] + way * arm * cos(up), at[1] - arm * sin(up)]
        let body = BodyPoints(points: [.elbow: at, .wrist: wrist, .shoulder: shoulder, .ear: [shoulder[0] + way * head * arm, shoulder[1] - 0.1]], tall: 1)
        var check = SetupCheck(camera: camera)
        for _ in 0 ..< looks { check.add(body) }
        return check.fix
    }

    @Test(arguments: [CameraRole.left, .right]) func theSetupsTypedInArePassed(camera: CameraRole) {
        for (elbow, forearm) in [(112.0, -8.0), (96, -3), (95, -1)] { #expect(fix(camera, elbow: elbow, forearm: forearm) == nil) }
    }

    @Test(arguments: [CameraRole.left, .right]) func eachFaultGetsItsOwnAdvice(camera: CameraRole) {
        #expect(fix(camera, elbow: 140, forearm: 0) == .closer)
        #expect(fix(camera, elbow: 70, forearm: 25) == .farther)
        #expect(fix(camera, elbow: 118, forearm: -25) == .chairDown)
        #expect(fix(camera, elbow: 76, forearm: 0) == .sitBack && fix(camera, elbow: 82, forearm: 0) == nil)
        #expect(fix(camera, elbow: 95, forearm: 25) == .chairUp)
        #expect(fix(camera, elbow: 95, forearm: 0, head: 0.6) == .headBack)
    }

    /// Breaks when a head out of the picture is met with silence, or with advice about hair.
    @Test func aHeadOutOfThePictureIsSaidFirst() {
        var check = SetupCheck(camera: .right)
        let body = BodyPoints(points: [.elbow: [0.36, 0.57], .wrist: [0.56, 0.58], .shoulder: [0.38, 0.2]], tall: 0.5625)
        for _ in 0 ..< SetupCheck.looks { check.add(body) }
        #expect(check.fix == .headOut)
        var hair = SetupCheck(camera: .right)
        for _ in 0 ..< SetupCheck.looks { hair.add(BodyPoints(points: body.points.merging([.ear: [0.4, 0.1]]) { $1 }, tall: 0.5625, earSureness: 0.65)) }
        #expect(hair.fix == .hair)
        // Tipped up again.
        for _ in 0 ..< SetupCheck.looks { check.add(BodyPoints(points: body.points.merging([.ear: [0.4, 0.1]]) { $1 }, tall: 0.5625, earSureness: 0.8)) }
        #expect(check.fix != .headOut)
    }

    @Test func oneGlanceSaysNothing() { #expect(fix(.right, elbow: 140, forearm: 0, looks: 1) == nil) }
}
