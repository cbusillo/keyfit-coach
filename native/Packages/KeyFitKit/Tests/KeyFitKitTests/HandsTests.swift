import KeyFitKit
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
