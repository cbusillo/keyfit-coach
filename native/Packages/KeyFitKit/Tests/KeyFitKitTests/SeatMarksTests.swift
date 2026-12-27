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

    @Test(arguments: [CameraRole.left, .right]) func eachAngleIsTheOneDrawn(camera: CameraRole) throws {
        var marks = SeatMarks()
        for _ in 0 ..< 10 { marks.add(body(camera, head: -4, upperArm: 15, forearm: 2), wristUp: 7, camera: camera) }
        for (part, degrees) in [(SeatMarks.Part.head, -4.0), (.upperArm, 15), (.elbow, 103), (.forearm, 2), (.wrist, 7)] { #expect(abs(try #require(marks.degrees[part]) - degrees) < 0.01) }
        #expect(marks.sides.values.allSatisfy { $0 == .right } && marks.sides.count == 5)
    }

    @Test func aColorNeedsAMoment() {
        var marks = SeatMarks()
        func after(_ head: Double, _ looks: Int, ear: Double = 0.85, wrist: Double? = 0) -> SeatMarks.Side? {
            for _ in 0 ..< looks { marks.add(body(.right, head: head, ear: ear), wristUp: wrist, camera: .right) }
            return marks.sides[.head]
        }
        #expect(after(5, 3) == nil && after(5, 30) == .right && after(40, 3) == .right)
        // Just past its range it stays what it was, from either side.
        #expect(after(11, 40) == .right && after(14, 40) == .over && after(11, 40) == .over && after(9, 40) == .right && after(-20, 40) == .right)
        // A hidden ear, or a hand out of sight, is grey, never green.
        #expect(after(5, 40, ear: 0.5, wrist: nil) == nil && marks.degrees[.head] == nil && marks.sides[.wrist] == nil && marks.sides[.elbow] == .right)
        _ = after(5, 40, wrist: 22)
        #expect(marks.sides[.wrist] == .over)
    }
}
