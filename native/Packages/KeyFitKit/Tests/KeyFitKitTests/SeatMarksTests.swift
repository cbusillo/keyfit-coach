import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when an angle on the live picture is not what a protractor would say, from either side, or its color flickers, sticks, or comes from one stray look.
struct SeatMarksTests {
    /// A side view drawn from its angles, in degrees.
    private func body(_ camera: CameraRole, head: Double = 0, upperArm: Double = 0, forearm: Double = 0, ear: Double = 0.85) -> BodyPoints {
        let way = camera == .left ? -1.0 : 1.0, tall = 0.5625
        func from(_ p: [Double], _ degrees: Double, _ length: Double) -> [Double] { [p[0] + way * sin(degrees * .pi / 180) * length, p[1] - cos(degrees * .pi / 180) * length / tall] }
        let shoulder = [0.5, 0.35], elbow = from(shoulder, 180 - upperArm, 0.18)
        return BodyPoints(points: [.shoulder: shoulder, .ear: from(shoulder, head, 0.1), .elbow: elbow, .wrist: from(elbow, 90 - forearm, 0.2)], tall: tall, earSureness: ear)
    }

    /// Fifteen pictures a second, as they come.
    private static let every = 1000.0 / 15

    @Test(arguments: [CameraRole.left, .right]) func eachAngleIsTheOneDrawn(camera: CameraRole) throws {
        var marks = SeatMarks()
        for i in 0 ..< 10 { marks.add(body(camera, head: -4, upperArm: 12, forearm: 2), camera: camera, ms: Double(i) * Self.every) }
        for (part, degrees) in [(SeatMarks.Part.head, -4.0), (.upperArm, 12), (.elbow, 100), (.forearm, 2)] { #expect(abs(try #require(marks.degrees[part]) - degrees) < 0.01) }
        #expect(marks.sides.values.allSatisfy { $0 == .right } && marks.sides.count == 4)
    }

    @Test func aColorNeedsAMomentAndAgreesWithItsNumber() {
        var marks = SeatMarks(), at = 0.0
        func after(_ head: Double, seconds: Double, ear: Double = 0.85) -> SeatMarks.Side? {
            for _ in 0 ..< Int(seconds * 15) {
                at += Self.every
                marks.add(body(.right, head: head, ear: ear), camera: .right, ms: at)
                // Never orange at a whole degree inside the limit, nor green at one outside.
                if let shown = marks.degrees[.head]?.rounded(), let side = marks.sides[.head] { #expect(shown == SeatMarks.Part.head.limits.upperBound || (side == .right) == (shown < SeatMarks.Part.head.limits.upperBound)) }
            }
            return marks.sides[.head]
        }
        let limit = SeatMarks.Part.head.limits.upperBound
        #expect(after(0, seconds: 0.1) == nil && after(0, seconds: 2) == .right && after(40, seconds: 0.2) == .right)
        // At the limit it stays what it was, from either side.
        #expect(after(limit + 0.3, seconds: 3) == .right && after(limit + 1, seconds: 3) == .over && after(limit - 0.3, seconds: 3) == .over && after(limit - 1, seconds: 3) == .right && after(-20, seconds: 3) == .right)
        // A hidden ear turns grey, never green, and then goes.
        #expect(after(0, seconds: 2, ear: 0.5) == nil && marks.joints[.ear] != nil && marks.held == [.ear] && marks.sides[.elbow] == .right)
        #expect(after(0, seconds: 3, ear: 0.5) == nil && marks.joints[.ear] == nil && marks.degrees[.head] == nil)
    }

    /// Breaks when a joint missed in some pictures makes the drawing come and go: at 1:56 PM on December 27 it changed several times a second.
    @Test func jointsMissedAtRandomChangeNothing() {
        var random = SystemRandomNumberGenerator(), marks = SeatMarks(), changes = 0, before: SeatMarks?, missed: [BodyPoints.Joint: Int] = [:]
        for i in 0 ..< 15 * 60 {
            var body = body(.right, head: 2 + Double.random(in: -2 ... 2, using: &random), upperArm: 7, forearm: -1)
            // Each missed in half of the pictures, and in one of ten nobody is found at all, but never for as long as a second: that would be grey, and rightly.
            let nobody = Int.random(in: 0 ..< 10, using: &random) == 0
            for joint in [BodyPoints.Joint.ear, .shoulder, .elbow, .wrist] {
                let misses = (nobody || Bool.random(using: &random)) && missed[joint, default: 0] < 12
                missed[joint] = misses ? missed[joint, default: 0] + 1 : 0
                if misses { body.points[joint] = nil }
            }
            marks.add(body.points.isEmpty ? nil : body, camera: .right, ms: Double(i) * Self.every)
            guard i > 30 else { continue }
            if let before, Set(before.joints.keys) != Set(marks.joints.keys) || before.sides != marks.sides || before.held != marks.held { changes += 1 }
            before = marks
        }
        #expect(changes == 0 && marks.joints.count == 4 && marks.sides.values.allSatisfy { $0 == .right })
    }

    /// Breaks when the wrist reads the wrong way round from one side, the far hand is taken for the near one, or it is told without a hand.
    @Test(arguments: [CameraRole.left, .right]) func theWristIsBesideTheOthers(camera: CameraRole) throws {
        let way = camera == .left ? -1.0 : 1.0, body = body(camera, forearm: 3), wrist = body.points[.wrist]!
        func hand(_ up: Double, dx: Double = 0) -> [[Double]] {
            var points = [[Double]](repeating: [wrist[0] + dx, wrist[1]], count: 21)
            let at = (up + 3 + BodyPoints.knuckleDegrees) * .pi / 180
            points[9] = [points[0][0] + way * 0.05 * cos(at), points[0][1] - 0.05 * sin(at) / body.tall]
            return points
        }
        for (up, side) in [(6.0, SeatMarks.Side.right), (30, .over), (-22, .under)] {
            var marks = SeatMarks()
            for i in 0 ..< 10 { marks.add(body, hands: [hand(80, dx: 0.06), hand(up)], camera: camera, ms: Double(i) * Self.every) }
            #expect(abs(try #require(marks.degrees[.wrist]) - up) < 0.01 && marks.sides[.wrist] == side)
        }
        var none = SeatMarks()
        for i in 0 ..< 10 { none.add(body, camera: camera, ms: Double(i) * Self.every) }
        #expect(none.degrees[.wrist] == nil && none.degrees[.forearm] != nil)
    }

    /// Breaks when the part of the picture looked at leaves out the ear, the back or the hand.
    @Test(arguments: [CameraRole.left, .right]) func thePictureIsCutAroundThePerson(camera: CameraRole) throws {
        let body = body(camera), part = try #require(BodyPoints.around(body, camera: camera))
        #expect(body.points.values.allSatisfy { part.contains($0[0]) } && part.upperBound - part.lowerBound < 0.8)
        #expect(BodyPoints.around(BodyPoints(points: [.wrist: [0.5, 0.5]], tall: 1), camera: camera) == nil)
    }
}
