import Testing

@testable import KeyFitKit

private func hand(_ points: [Int: Point3]) -> [Point3] {
    (0..<21).map { points[$0] ?? Point3(x: 0, y: 0) }
}

@Test func aStraightJointHasNoFlexionAndARightAngleHas90Degrees() {
    let origin = Point3(x: 0, y: 0)
    #expect(abs(flexion(before: Point3(x: -1, y: 0), joint: origin, after: Point3(x: 1, y: 0))) < 1e-9)
    #expect(abs(flexion(before: Point3(x: -1, y: 0), joint: origin, after: Point3(x: 0, y: 1)) - 90) < 1e-9)
}

@Test func thumbFlexionIsReadAtTheBaseMiddleAndLastJoints() {
    let world = hand([
        0: Point3(x: 0, y: 0),
        1: Point3(x: 1, y: 0),
        2: Point3(x: 2, y: 0),
        3: Point3(x: 2, y: 1),
        4: Point3(x: 2, y: 2),
    ])
    let thumb = thumbFlexion(world: world)
    #expect(abs(thumb.base) < 1e-9)
    #expect(abs(thumb.middle - 90) < 1e-9)
    #expect(abs(thumb.last) < 1e-9)
}

@Test func fromAboveTheSpreadIsTheAngleBetweenTheThumbBaseBoneAndTheIndexBone() {
    let image = hand([
        0: Point3(x: 0.5, y: 0.5),
        1: Point3(x: 0.5, y: 0.5),
        2: Point3(x: 0.6, y: 0.5),
        5: Point3(x: 0.5, y: 0.4),
    ])
    #expect(abs(thumbSpread(image: image, aspect: 1) - 90) < 1e-9)
}

@Test func theSpreadIsMeasuredInRealPictureProportionsNotSquarePixels() {
    let image = hand([
        0: Point3(x: 0.5, y: 0.5),
        1: Point3(x: 0.5, y: 0.5),
        2: Point3(x: 0.6, y: 0.6),
        5: Point3(x: 0.6, y: 0.5),
    ])
    #expect(abs(thumbSpread(image: image, aspect: 1) - 45) < 1e-9)
    #expect(thumbSpread(image: image, aspect: 16.0 / 9.0) < 45)
}

@Test func theTipIsPlacedInTheSameUnitOnBothAxes() {
    let image = hand([0: Point3(x: 0.1, y: 0.2), 4: Point3(x: 0.5, y: 0.25), 9: Point3(x: 0.1, y: 0.5)])
    let posture = thumbPosture(image: image, world: hand([:]), aspect: 2)
    #expect(posture.tip == [1.0, 0.25])
    #expect(abs(posture.handLength - 0.3) < 1e-9)
}
