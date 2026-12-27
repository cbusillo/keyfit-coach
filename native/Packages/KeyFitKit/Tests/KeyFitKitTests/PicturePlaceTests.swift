@testable import KeyFitKit
import Foundation
import Testing

struct PicturePlaceTests {
    /// Breaks when the picture lands behind the hands or turned away, whichever way the person faces.
    @Test(arguments: [0.0, 90, 180, -60]) func itStandsPastTheHands(turn: Double) throws {
        let a = turn * .pi / 180
        // Facing -z at 0, turned about the upright.
        func turned(_ x: Double, _ z: Double) -> [Double] { [x * cos(a) + z * sin(a), 0.45, -x * sin(a) + z * cos(a)] }
        let place = try #require(PicturePlace(left: turned(-0.2, -0.3), right: turned(0.2, -0.3)))
        let expected = turned(0, -0.3 - PicturePlace.ahead)
        #expect(abs(place.center[0] - expected[0]) < 1e-9 && abs(place.center[2] - expected[2]) < 1e-9)
        #expect(place.center[1] > 0.45)
        // It faces back to the hands.
        #expect(abs(sin(place.yaw) - sin(a)) < 1e-9 && abs(cos(place.yaw) - cos(a)) < 1e-9)
    }

    /// Breaks when typing nudges the picture about, or it stays behind when the person stands up.
    @Test func itMovesOnlyWithThePerson() throws {
        let place = try #require(PicturePlace(left: [-0.2, 0.45, -0.3], right: [0.2, 0.45, -0.3]))
        #expect(place.stillFits(try #require(PicturePlace(left: [-0.17, 0.46, -0.33], right: [0.21, 0.45, -0.28]))))
        #expect(!place.stillFits(try #require(PicturePlace(left: [-0.2, 0.8, -0.3], right: [0.2, 0.8, -0.3]))))
        #expect(PicturePlace(left: [0, 0.45, -0.3], right: [0.05, 0.45, -0.3]) == nil)
    }
}
