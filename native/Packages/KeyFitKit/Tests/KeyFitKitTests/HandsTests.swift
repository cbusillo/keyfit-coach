@testable import KeyFitKit
import Testing

private func hand(wristX: Double, label: String) -> TrackedHand {
    TrackedHand(landmarks: [[wristX, 0.5]] + Array(repeating: [wristX, 0.4], count: 20), thumb: nil, trackerLabel: label, trackerScore: 0.9)
}

/// Breaks when a hand is labelled from MediaPipe's mirrored guess instead of its place in the picture, or when two
/// hands on one side are guessed between instead of refused, which would mix one hand's posture into the other's.
@Test func handsAreLabelledByWhereTheySitAndNeverGuessed() {
    let overhead = HandSides(rightHandOn: .right)
    let left = hand(wristX: 0.2, label: "Right"), right = hand(wristX: 0.8, label: "Left")
    #expect(overhead.hand(left) == .left)
    #expect(overhead.hand(right) == .right)
    #expect(overhead.pick(.right, from: [left, right]) == right)
    #expect(overhead.pick(.right, from: [right, hand(wristX: 0.7, label: "Right")]) == nil)
    // A camera facing the keyboard from the front sees the right hand on its left.
    let front = HandSides(rightHandOn: .left)
    #expect(front.pick(.right, from: [left, right]) == left)
}

/// Breaks when a press's posture is taken from the other hand, or from a frame where the hands cannot be told apart.
@Test func aPressTakesPostureOnlyFromItsOwnHand() throws {
    func thumb(_ base: Double) -> ThumbPosture {
        ThumbPosture(flexion: ThumbFlexion(base: base, middle: 0, last: 0), spread: 0, tip: [0, 0], handLength: 1)
    }
    func hand(_ wristX: Double, base: Double) -> TrackedHand {
        TrackedHand(landmarks: [[wristX, 0.5]] + Array(repeating: [wristX, 0.4], count: 20), thumb: thumb(base), trackerLabel: nil, trackerScore: nil)
    }
    var frames: [SessionFrame] = []
    for ms in stride(from: 900.0, through: 1100, by: 10) {
        // Right hand (wrist on the right) bends 30 degrees, the left hand 70; one frame has two hands on the right.
        let hands = ms == 1000 ? [hand(0.8, base: 99), hand(0.9, base: 99)] : [hand(0.2, base: 70), hand(0.8, base: 30)]
        frames.append(SessionFrame(macMs: ms, thumb: nil, hands: hands))
    }
    let report = SessionReport(
        session: "s", presses: [SessionPress(row: 13, col: 0, macMs: 1000), SessionPress(row: 6, col: 2, macMs: 1000)],
        cameras: ["iPhone": frames], roles: [:], sides: ["iPhone": HandSides(rightHandOn: .right)],
        keySide: { $0.row == 13 ? .right : .left }
    )
    let right = try #require(report.keys.first { $0.key.row == 13 }?.views.first?.base)
    let left = try #require(report.keys.first { $0.key.row == 6 }?.views.first?.base)
    #expect(right.mean == 30)
    #expect(left.mean == 70)
}
