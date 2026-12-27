@testable import KeyFitKit
import Testing

/// Breaks when a hand passing over the lens is taken for a camera that has moved, or one that has moved is never told. The first list is from an
/// iPhone's pictures while it was being touched.
@Test func aHandOverTheLensIsNoMove() {
    let touched = [0.045, 0.109, 0.033, 0.134, 0.414, 0.0, 0.131, 0.122, 0.335, 0.315]
    #expect((1 ... touched.count).allSatisfy { CameraPlace.settled(Array(touched.prefix($0))) == nil })
    #expect(CameraPlace.settled(touched + [0.001, 0, 0.001]).map { $0 < CameraPlace.noticeable } == true)
    #expect(CameraPlace.settled([0.4, 0.081, 0.08, 0.08]).map { $0 > CameraPlace.noticeable } == true)
}
