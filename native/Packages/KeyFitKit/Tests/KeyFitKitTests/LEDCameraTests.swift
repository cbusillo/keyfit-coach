import Foundation
@testable import KeyFitKit
import Testing

struct LEDCameraTests {
    typealias Sighting = LEDCamera.Sighting

    @Test func aRoomLightIsNotAnLED() {
        // December 6: a light in the room rose evenly at the picture's edge while unrelated LEDs were lit.
        #expect(!Sighting(index: 36, sent: 0, x: 0.07, y: 0.38, rise: [9, 8.7, 10]).isLED)
        #expect(Sighting(index: 33, sent: 0, x: 0.37, y: 0.32, rise: [63, -6, -4]).isLED)
    }

    @Test func aGoodLEDShowsEachColourInOnePlace() {
        let verdict = LEDCamera.verdict([
            Sighting(index: 43, sent: 0, x: 0.472, y: 0.543, rise: [37, 1, 2]),
            Sighting(index: 43, sent: 1, x: 0.472, y: 0.542, rise: [-4, 34, 10]),
            Sighting(index: 43, sent: 2, x: 0.472, y: 0.544, rise: [-5, 7, 51]),
        ])
        #expect(verdict.colorsRight)
        #expect(abs(verdict.x! - 0.472) < 0.001)
    }

    @Test func aCorruptedLEDShowsTheWrongColour() {
        // Index 38 on v1: red came out red and blue on another key's spot, green as blue.
        let verdict = LEDCamera.verdict([
            Sighting(index: 38, sent: 0, x: 0.294, y: 0.692, rise: [29, 5, 31]),
            Sighting(index: 38, sent: 1, x: 0.293, y: 0.691, rise: [-1, 5, 28]),
            Sighting(index: 38, sent: 2, x: 0.66, y: 0.49, rise: [4, 4, 6]),
        ])
        #expect(!verdict.colorsRight)
        #expect(verdict.problem?.contains("green showed as blue") == true)
    }

    @Test func aDarkLEDHasNoPlace() {
        let verdict = LEDCamera.verdict([Sighting(index: 30, sent: 0, x: 0.9, y: 0.4, rise: [2, 2, 4])])
        #expect(verdict.x == nil)
    }

    @Test func theProjectionPlacesKeysAtOtherHeights() throws {
        // A camera above and in front, looking down: keys at several heights, as on a curved keyboard.
        func camera(_ p: [Double]) -> [Double] {
            let depth = 400 - p[2] + 0.3 * p[1]
            return [0.5 + 1.1 * p[0] / depth, 0.5 - 1.1 * (p[1] * 0.95 - 0.3 * p[2]) / depth]
        }
        var layout: [[Double]] = []
        for x in stride(from: -120.0, through: 120, by: 40) {
            for y in stride(from: -20.0, through: 60, by: 20) { layout.append([x, y, 10 + abs(x) / 8 + y / 10]) }
        }
        var picture = layout.map(camera)
        picture[3] = [picture[3][0] + 0.1, picture[3][1]]  // one wrong pair is dropped
        let fitted = try #require(LEDCamera.fit(layout: layout, picture: picture))
        // A thumb key, lower and nearer than any key used in the fit.
        let thumb = [30.0, -45, 2], seen = fitted.apply(thumb), expected = camera(thumb)
        #expect(hypot(seen[0] - expected[0], seen[1] - expected[1]) < 0.002)
    }

    @Test func flickerCountsLeavingTheUsualLevel() {
        let steady = [Double](repeating: 200, count: 120)
        #expect(LEDCamera.flicker(steady, seconds: 1).perSecond == 0)
        var flickering = steady
        for start in stride(from: 0, to: 120, by: 12) { flickering[start] = 80; flickering[start + 1] = 80 }
        let measured = LEDCamera.flicker(flickering, seconds: 1)
        #expect(measured.perSecond == 10)
        #expect(measured.perSecond > LEDCamera.flickerLimit)
    }
}

struct LEDClusterTests {
    @Test func aShiftedThumbClusterStillMatchesByArrangement() {
        // The v1 left thumbs on December 6: projected keys and where their LEDs lit, about a key apart.
        let keys = ["5,6": [0.315, 0.533], "6,0": [0.424, 0.446], "6,1": [0.476, 0.56], "6,2": [0.474, 0.707],
                    "6,3": [0.413, 0.774], "6,4": [0.341, 0.705]]
        let spots = [
            LEDCamera.Spot(index: 41, point: [0.278, 0.515], good: true), LEDCamera.Spot(index: 42, point: [0.416, 0.426], good: true),
            LEDCamera.Spot(index: 43, point: [0.469, 0.546], good: true), LEDCamera.Spot(index: 44, point: [0.448, 0.687], good: true),
            LEDCamera.Spot(index: 45, point: [0.37, 0.745], good: true), LEDCamera.Spot(index: 46, point: [0.293, 0.688], good: true),
            // A corrupted index lighting 44's key in the wrong colours loses to 44.
            LEDCamera.Spot(index: 39, point: [0.456, 0.697], good: false),
        ]
        let matched = LEDCamera.matchCluster(spots, keys: keys).mapValues(\.key)
        #expect(matched == [41: "5,6", 42: "6,0", 43: "6,1", 44: "6,2", 45: "6,3", 46: "6,4"])
    }

    @Test func theRightThumbsMatchDespiteAShrunkCluster() {
        // The v1 right thumbs on December 6: the cluster sat smaller and lower than projected.
        let keys = ["13,0": [0.698, 0.692], "13,1": [0.666, 0.862], "13,2": [0.596, 0.927], "13,3": [0.544, 0.85],
                    "13,4": [0.553, 0.697], "13,5": [0.608, 0.591]]
        let points = [91: [0.727, 0.67], 92: [0.702, 0.823], 93: [0.634, 0.858], 94: [0.565, 0.792], 95: [0.544, 0.654], 96: [0.598, 0.556]]
        let spots = points.map { LEDCamera.Spot(index: $0.key, point: $0.value, good: true) }
        let matched = LEDCamera.matchCluster(spots, keys: keys).mapValues(\.key)
        #expect(matched == [91: "13,0", 92: "13,1", 93: "13,2", 94: "13,3", 95: "13,4", 96: "13,5"])
    }
}

struct LEDVerdictPlaceTests {
    @Test func theLEDIsWhereMostColoursAgree() {
        // LED 16 on December 6, twice: red and green on its key, blue strongest a key's width away.
        let verdict = LEDCamera.verdict([
            LEDCamera.Sighting(index: 16, sent: 0, x: 0.179, y: 0.254, rise: [44, -33, -29]),
            LEDCamera.Sighting(index: 16, sent: 1, x: 0.179, y: 0.253, rise: [-40, 42, -6]),
            LEDCamera.Sighting(index: 16, sent: 2, x: 0.209, y: 0.285, rise: [-9, 5, 73]),
        ])
        #expect(abs(verdict.x! - 0.179) < 0.001)
    }
}

/// Breaks when a check swaps two keys of a map that was right, or no longer adds a key that had no light yet.
@Test func aCheckNeverOverrulesTheKnownMap() {
    let known = ["11,2": 65, "11,3": 71]
    let settled = LEDCamera.settle(known: known, found: ["11,2": 71, "11,3": 65, "11,4": 77, "11,5": 65])
    #expect(settled.map == ["11,2": 65, "11,3": 71, "11,4": 77])
    #expect(settled.disagreements == ["11,2", "11,3"])
    #expect(LEDCamera.settle(known: [:], found: known).map == known)
}
