@testable import KeyFitKit
import Testing

private func thumb(base: Double, tip: [Double]) -> ThumbPosture {
    ThumbPosture(flexion: ThumbFlexion(base: base, middle: 0, last: 0), spread: 0, tip: tip, handLength: 0.1)
}

private func headsetHand(_ side: HandSides.Side, base: Double, tip: [Double]) -> TrackedHand {
    TrackedHand(landmarks: [], thumb: thumb(base: base, tip: tip), trackerLabel: nil, trackerScore: nil, side: side)
}

/// Breaks when a headset hand, which knows its own side and has no picture, is dropped for lack of `HandSides` or
/// sorted by a wrist position it does not have.
@Test func headsetHandsAreTakenByTheirOwnSide() throws {
    let frames = stride(from: 900.0, through: 1100, by: 10).map { ms in
        SessionFrame(macMs: ms, thumb: nil, hands: [headsetHand(.left, base: 70, tip: [0, 0, 0]), headsetHand(.right, base: 30, tip: [0, 0, 0])])
    }
    let report = SessionReport(
        session: "s", presses: [SessionPress(row: 13, col: 0, macMs: 1000), SessionPress(row: 6, col: 2, macMs: 1000)],
        cameras: ["Vision Pro": frames], roles: ["Vision Pro": .headset], keySide: { $0.row == 13 ? .right : .left }
    )
    #expect(try #require(report.keys.first { $0.key.row == 13 }?.views.first?.base).mean == 30)
    #expect(try #require(report.keys.first { $0.key.row == 6 }?.views.first?.base).mean == 70)
}

/// Breaks when the headset's press is timed by a picture axis instead of the tip's height, or when its separation
/// ignores height, which is where a thumb on a lower key differs most.
@Test func headsetTimesByHeightAndSeparatesInThreeDimensions() throws {
    var frames: [SessionFrame] = []
    var presses: [SessionPress] = []
    for (index, press) in stride(from: 1000.0, through: 5000, by: 1000).enumerated() {
        presses.append(SessionPress(row: 13, col: 0, macMs: press))
        presses.append(SessionPress(row: 13, col: 1, macMs: press + 500))
        for ms in stride(from: press - 200, through: press + 600, by: 10) {
            // Key A: tip lowest 30 ms after its press. Key B: 4 cm lower, lowest 30 ms after its own press.
            let jitter = Double(index % 2) * 0.001
            let keyB = ms > press + 250
            let dip = abs(ms - (keyB ? press + 530 : press + 30)) / 1000
            let tip = [0.1 + jitter, 0.2, (keyB ? 0.0 : 0.04) + dip]
            frames.append(SessionFrame(macMs: ms, thumb: nil, hands: [headsetHand(.right, base: 0, tip: tip)]))
        }
    }
    let report = SessionReport(
        session: "s", presses: presses, cameras: ["Vision Pro": frames], roles: ["Vision Pro": .headset], keySide: { _ in .right }
    )
    let timing = try #require(report.keys.first?.views.first?.timingMs)
    #expect(abs(timing.median - 30) < 0.001)
    let comparison = try #require(report.comparisons.first)
    #expect(comparison.tipDistance > 0.039)
    #expect((comparison.separation ?? 0) > 10)
}

/// Breaks when the headset's posture math drifts from the cameras': a straight thumb must read no bend, and its tip
/// must come out as level position then height.
@Test func headsetPostureUsesTheSameBends() {
    var world = Array(repeating: Point3(x: 0, y: 0, z: 0), count: 21)
    world[HandJoint.wrist.rawValue] = Point3(x: 0, y: 0, z: 0)
    world[HandJoint.thumbBase.rawValue] = Point3(x: 0.02, y: 0, z: 0)
    world[HandJoint.thumbMiddle.rawValue] = Point3(x: 0.04, y: 0, z: 0)
    world[HandJoint.thumbLast.rawValue] = Point3(x: 0.06, y: 0, z: 0)
    world[HandJoint.thumbTip.rawValue] = Point3(x: 0.08, y: 0.01, z: 0.03)
    world[HandJoint.indexKnuckle.rawValue] = Point3(x: 0, y: 0, z: 0.09)
    world[HandJoint.middleKnuckle.rawValue] = Point3(x: 0, y: 0, z: 0.1)
    let posture = thumbPosture(world: world)
    #expect(posture.flexion.base < 0.001)
    #expect(posture.flexion.middle < 0.001)
    #expect(abs(posture.spread - 90) < 0.001)
    #expect(posture.tip == [0.08, 0.03, 0.01])
    #expect(abs(posture.handLength - 0.1) < 1e-9)
}
