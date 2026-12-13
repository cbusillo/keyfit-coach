@testable import KeyFitKit
import Foundation
import Testing

private func pose(yaw: Double, tilt: Double, at translation: [Double]) -> KeyboardPlacement.Pose {
    let (cy, sy, ct, st) = (cos(yaw), sin(yaw), cos(tilt), sin(tilt))
    // Tilt about x, then turn about the world's up axis (y): the layout's z (up) becomes the world's y.
    let toWorld = [[1.0, 0, 0], [0, 0, 1], [0, -1, 0]]
    let tiltM = [[1.0, 0, 0], [0, ct, -st], [0, st, ct]]
    let yawM = [[cy, 0, sy], [0, 1, 0], [-sy, 0, cy]]
    func times(_ a: [[Double]], _ b: [[Double]]) -> [[Double]] {
        (0..<3).map { i in (0..<3).map { j in (0..<3).map { a[i][$0] * b[$0][j] }.reduce(0, +) } }
    }
    return .init(rotation: times(yawM, times(toWorld, tiltM)), translation: translation)
}

/// Repeatable noise between -size and size, different for each index.
private func noise(_ index: Int, _ size: Double) -> Double {
    let x = sin(Double(index) * 12.9898) * 43758.5453
    return (x - x.rounded(.down) - 0.5) * 2 * size
}

/// Breaks when the keyboard is placed off its real position: from twelve presses with 2 mm of fingertip noise, the
/// fitted pose puts every key within 3 mm of where it truly is.
@Test func aHalfIsPlacedFromItsPresses() throws {
    let truth = pose(yaw: 0.5, tilt: 0.15, at: [0.1, 0.75, -0.4])
    let keys: [[Double]] = (0..<12).map { i in
        let column = Double(i % 4), row = Double(i / 4), height = Double(i % 3)
        return [column * 0.019, row * 0.019, height * 0.004]
    }
    let pairs = keys.enumerated().map { index, key in
        KeyboardPlacement.Pair(key: key, tip: truth.apply(key).enumerated().map { axis, value in value + noise(index * 3 + axis, 0.002) })
    }
    let fitted = try #require(KeyboardPlacement.robustFit(pairs))
    #expect(fitted.inliers == 12)
    for key in keys {
        #expect(KeyboardPlacement.distance(fitted.pose.apply(key), truth.apply(key)) < 0.003)
    }
}

/// Breaks when presses by the wrong finger drag the keyboard away instead of being set aside, or when too few
/// agreeing presses are trusted.
@Test func wrongFingerPressesAreSetAside() throws {
    let truth = pose(yaw: -0.3, tilt: 0.1, at: [-0.2, 0.7, -0.35])
    let keys: [[Double]] = (0..<9).map { i in
        let column = Double(i % 3), row = Double(i / 3)
        return [column * 0.02, row * 0.02, 0]
    }
    var pairs = keys.map { KeyboardPlacement.Pair(key: $0, tip: truth.apply($0)) }
    pairs[2].tip[0] += 0.04
    pairs[6].tip[2] -= 0.05
    let fitted = try #require(KeyboardPlacement.robustFit(pairs))
    #expect(fitted.inliers == 7, "inliers \(fitted.inliers)")
    #expect(KeyboardPlacement.distance(fitted.pose.apply(keys[4]), truth.apply(keys[4])) < 0.0005)
    #expect(KeyboardPlacement.robustFit(Array(pairs.prefix(3))) == nil)
    // Presses all along one row leave the tilt across it unknown, so they place nothing.
    let row = (0..<5).map { i in KeyboardPlacement.Pair(key: [Double(i) * 0.02, 0, 0], tip: truth.apply([Double(i) * 0.02, 0, 0])) }
    #expect(KeyboardPlacement.robustFit(row) == nil)
}

/// Breaks when the pressing finger is taken from the wrong tip: on a finger key, the finger that moved down most,
/// even if the thumb dropped further onto its own key; on a thumb key, the thumb, even though it barely dropped
/// (on December 7 the rule picked resting fingers for thumb presses, and the keyboard was never placed).
@Test func thePressingTipIsTheOneThatPressed() throws {
    func hand(drops: [Int: Double]) -> [[Double]] {
        (0..<21).map { joint in [Double(joint) * 0.01, 0.8 - (drops[joint] ?? 0), -0.3] }
    }
    let history = [
        (ms: 1000.0, points: hand(drops: [:])),
        (ms: 1080.0, points: hand(drops: [12: 0.006, 4: 0.01])),
        (ms: 1150.0, points: hand(drops: [12: 0.012, 4: 0.02, 16: 0.002])),
    ]
    #expect(try #require(KeyboardPlacement.pressingTip(history: history, at: 1150, thumbKey: false)) == history[2].points[12])
    #expect(try #require(KeyboardPlacement.pressingTip(history: history, at: 1150, thumbKey: true)) == history[2].points[4])
    #expect(KeyboardPlacement.pressingTip(history: history, at: 1500, thumbKey: false) == nil)
}

/// Breaks when a half that has moved (or a world that has restarted) keeps its old pose, which left every plate about
/// 30 cm from its key on December 7, or when an ordinary press on the placed half counts as moved.
@Test func aPressFarFromItsKeyMeansTheHalfMoved() {
    let pose = KeyboardPlacement.Pose(rotation: [[1, 0, 0], [0, 1, 0], [0, 0, 1]], translation: [0.1, 0.7, -0.3])
    let key = [0.02, 0.01, 0.0]
    let onTheKey = KeyboardPlacement.Pair(key: key, tip: zip(pose.apply(key), [0.006, -0.004, 0.003]).map(+))
    let thirtyCentimetresOff = KeyboardPlacement.Pair(key: key, tip: zip(pose.apply(key), [0.3, 0, 0.05]).map(+))
    #expect(!KeyboardPlacement.moved(pose, onTheKey))
    #expect(KeyboardPlacement.moved(pose, thirtyCentimetresOff))
}
