import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when a bend is read as the wrong size, the wrong way, or differently for the two hands.
struct WristBendTests {
    /// A flat hand pointing away from the person (y up, z toward them), and a forearm bent from it by these degrees.
    private func bend(_ side: HandSides.Side, outward: Double, up: Double) throws -> WristBend {
        let out = side == .right ? 1.0 : -1.0
        var points = [[Double]](repeating: [0, 0, 0], count: 21)
        points[5] = [-0.03 * out, 0, -0.09]
        points[9] = [0, 0, -0.095]
        points[17] = [0.04 * out, 0, -0.08]
        // The hand is turned toward the little finger when the elbow lies toward the little finger's side.
        let a = outward * .pi / 180, b = up * .pi / 180
        let elbow = [0.25 * sin(a) * out, 0.25 * sin(b), 0.25 * cos(a) * cos(b)]
        return try #require(WristBend(side: side, points: points, forearm: [[0, 0, 0], elbow]))
    }

    @Test(arguments: HandSides.Side.allCases) func eachBendIsReadOnItsOwnAxis(_ side: HandSides.Side) throws {
        let straight = try bend(side, outward: 0, up: 0)
        #expect(abs(straight.outward) < 1e-6 && abs(straight.up) < 1e-6)
        let out = try bend(side, outward: 15, up: 0)
        #expect(abs(out.outward - 15) < 0.1 && abs(out.up) < 0.1)
        let raised = try bend(side, outward: 0, up: 20)
        #expect(abs(raised.up - 20) < 0.1 && abs(raised.outward) < 0.1)
        let both = try bend(side, outward: -10, up: -12)
        #expect(both.outward < -9 && both.up < -11)
    }

    @Test func theMiddleReadingIgnoresAFlicker() {
        let bends = [WristBend(outward: 10, up: 5), WristBend(outward: 80, up: -60), WristBend(outward: 12, up: 6)]
        #expect(WristBend.middle(bends) == WristBend(outward: 12, up: 5))
        #expect(WristBend.middle([]) == nil)
    }
}
