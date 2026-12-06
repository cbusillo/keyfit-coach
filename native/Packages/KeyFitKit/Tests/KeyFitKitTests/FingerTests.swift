import KeyFitKit
import Testing

/// Breaks when a point index is mistyped: a point drawn in the wrong finger's color, or a bone that leaves a point
/// unjoined, would show the owner a hand that is not the tracker's.
@Test func everyPointBelongsToOneFingerAndEveryBoneJoinsTheHand() {
    for joint in 1...20 {
        #expect(Finger.allCases.filter { $0.joints.contains(joint) }.count == 1)
        #expect(Finger.of(joint: joint) != nil)
    }
    #expect(Finger.of(joint: 0) == nil)
    let bones = Finger.allCases.flatMap(\.bones) + Finger.palmBones
    #expect(Set(bones.flatMap { [$0.0, $0.1] }) == Set(0...20))
}
