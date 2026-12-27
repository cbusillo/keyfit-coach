import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the turn of a forearm is read the wrong way round, mixes the two hands up, or takes a bend of the wrist or a slope of the arm for a turn.
struct ForearmTwistTests {
    /// A forearm pointing along `heading` (degrees from straight ahead) and `slope` up, turned by `twist`; the hand on it bent sideways by `bend`.
    private func twist(_ side: HandSides.Side, _ twist: Double, slope: Double = 0, heading: Double = 0, bend: Double = 0) -> ForearmTwist? {
        let r = Double.pi / 180, s = slope * r, h = heading * r, t = twist * r
        let arm = [sin(h) * cos(s), sin(s), -cos(h) * cos(s)], right = [cos(h), 0, sin(h)]
        let down = [arm[1] * right[2] - arm[2] * right[1], arm[2] * right[0] - arm[0] * right[2], arm[0] * right[1] - arm[1] * right[0]].map { $0 }
        let under = down[1] < 0 ? down : down.map(-), out = side == .right ? right : right.map(-)
        let across = (0 ..< 3).map { cos(t) * under[$0] + sin(t) * out[$0] }
        // A bend to the side turns the knuckles within the palm, toward and away from the elbow.
        let knuckles = (0 ..< 3).map { cos(bend * r) * across[$0] + sin(bend * r) * arm[$0] }
        var points = [[Double]](repeating: [0, 1, 0], count: 21)
        points[5] = (0 ..< 3).map { arm[$0] * 0.09 - knuckles[$0] * 0.035 }
        points[17] = (0 ..< 3).map { arm[$0] * 0.09 + knuckles[$0] * 0.035 }
        return ForearmTwist(side: side, points: points, forearm: [[0, 0, 0], arm.map { $0 * -0.25 }])
    }

    @Test(arguments: [HandSides.Side.left, .right]) func handshakeIsZeroAndPalmDownIsNinety(side: HandSides.Side) throws {
        for angle in [-20.0, 0, 30, 60, 90, 110] { #expect(abs(try #require(twist(side, angle)).degrees - angle) < 0.01, "\(angle)") }
    }

    @Test func nothingElseCountsAsATurn() throws {
        for (slope, heading, bend) in [(20.0, 0.0, 0.0), (-25, 0, 0), (0, 40, 0), (0, -35, 0), (0, 0, 25), (15, 30, -20)] {
            #expect(abs(try #require(twist(.right, 55, slope: slope, heading: heading, bend: bend)).degrees - 55) < 0.01, "\(slope) \(heading) \(bend)")
        }
        #expect(twist(.right, 55, slope: 80) == nil)
    }

    @Test func aLessonHasItsUsualTurn() {
        #expect(ForearmTwist.Usual(Array(repeating: 50, count: 99)) == nil)
        let usual = ForearmTwist.Usual((0 ..< 200).map { 50 + Double($0 % 9) })
        #expect(usual?.degrees == 54 && usual!.from < 54 && usual!.to > 54)
    }
}
