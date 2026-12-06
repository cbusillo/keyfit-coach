@testable import KeyFitKit
import Foundation
import Testing

private func posture(tip: [Double]) -> ThumbPosture {
    ThumbPosture(flexion: ThumbFlexion(base: 20, middle: 30, last: 40), spread: 50, tip: tip, handLength: 0.3)
}

/// A session where the truth is known: presses each second on two keys 0.1 apart, a front camera whose tip is
/// lowest 40 ms after each press, and a camera above whose tip stops 20 ms after each press.
private func syntheticSession() -> SessionReport {
    var presses: [SessionPress] = []
    var front: [SessionFrame] = []
    var above: [SessionFrame] = []
    for n in 0 ..< 20 {
        let press = 10_000 + Double(n) * 1000
        let col = n < 10 ? 0 : 1
        presses.append(SessionPress(row: 13, col: col, macMs: press))
        let jitter = Double(n % 3) * 0.002
        let restX = 0.3 + Double(col) * 0.1 + jitter
        for step in stride(from: -480.0, through: 480, by: 1000.0 / 120) {
            let t = press + step
            // Front: the tip's height (picture y grows downwards) peaks 40 ms after the press.
            let depth = 0.1 - abs(step - 40) / 5000
            front.append(SessionFrame(macMs: t, thumb: posture(tip: [restX, 0.5 + depth])))
            // Above: the tip moves until 20 ms after the press, then holds.
            let travel = min(step, 20) / 2000
            above.append(SessionFrame(macMs: t, thumb: posture(tip: [restX + travel, 0.5])))
        }
    }
    return SessionReport(session: "synthetic", presses: presses, cameras: ["iPad": front, "iPhone": above], roles: ["iPad": .front, "iPhone": .above])
}

/// Breaks when timing is taken from the wrong view, or measured from the wrong moment.
@Test func timingComesFromEachCamerasOwnCue() throws {
    let report = syntheticSession()
    #expect(report.keys.count == 2)
    for key in report.keys {
        let front = try #require(key.views.first { $0.role == .front })
        let above = try #require(key.views.first { $0.role == .above })
        #expect(abs(front.timingMs!.median - 40) < 5)
        #expect(abs(above.timingMs!.median - 20) < 10)
        #expect(front.seen == 10 && above.seen == 10)
    }
}

/// Breaks when keys that sit far apart compared with their scatter are not reported as separating.
@Test func neighbouringKeysSeparateByTheirDistanceOverScatter() throws {
    let report = syntheticSession()
    let front = try #require(report.comparisons.first { $0.camera == "iPad" })
    #expect(abs(front.tipDistance - 0.1) < 0.01)
    #expect(try #require(front.separation) > 20)
}

/// Breaks when a press with no hand nearby is counted as seen.
@Test func aPressWithNoHandIsNotSeen() {
    let report = SessionReport(
        session: "s", presses: [SessionPress(row: 1, col: 1, macMs: 1000)],
        cameras: ["iPad": [SessionFrame(macMs: 1300, thumb: posture(tip: [0, 0]))]], roles: [:]
    )
    #expect(report.keys[0].views[0].seen == 0)
}
