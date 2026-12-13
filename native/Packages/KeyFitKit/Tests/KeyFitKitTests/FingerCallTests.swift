@testable import KeyFitKit
import Testing

/// Breaks when the call names a finger other than the one on the key, or calls a press clear when two fingertips
/// are about as near the key.
@Test func theFingertipOnTheKeyIsCalledAndOnlyAClearLeadIsClear() {
    var points = Array(repeating: [0.0, 0.05, 0.0], count: 21)
    for (finger, x) in zip(Finger.allCases, [-0.04, -0.02, 0.0, 0.02, 0.04]) { points[finger.joints.last!] = [x, 0, 0] }
    let ring = FingerCall.call(key: "3,2", wallMs: 1, points: points, spot: [0.021, 0, 0])
    #expect(ring.finger == .ring && ring.clear)
    let between = FingerCall.call(key: "3,2", wallMs: 1, points: points, spot: [0.011, 0, 0])
    #expect(!between.clear)
}
