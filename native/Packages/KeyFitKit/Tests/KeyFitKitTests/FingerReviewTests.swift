import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the review blames or excuses the wrong finger, or guesses where it cannot tell.
struct FingerReviewTests {
    private let spots = FingerReview.ordinaryKeyboard

    /// Both hands over a keyboard turned and moved in the world, every fingertip on its home key but the pressing one.
    private func press(_ key: String, _ side: HandSides.Side, _ finger: Finger, off: Double = 0) -> FingerReview.Press {
        let pose = KeyboardPlacement.Pose(rotation: [[0.8, 0, 0.6], [0, 1, 0], [-0.6, 0, 0.8]], translation: [0.3, 0.9, -0.4])
        let home: [HandSides.Side: [Finger: String]] = [
            .left: [.pinky: "a", .ring: "s", .middle: "d", .index: "f"], .right: [.index: "j", .middle: "k", .ring: "l", .pinky: ";"],
        ]
        var hands: [HandSides.Side: [[Double]]] = [:]
        for (hand, keys) in home {
            var points = [[Double]](repeating: pose.apply([0, -0.1, 0]), count: 21)
            for (each, rest) in keys {
                var at = spots[hand == side && each == finger ? key : rest]!.point
                if hand == side, each == finger { at[1] += off } else { at[2] += 0.015 }
                points[each.joints.last!] = pose.apply(at)
            }
            hands[hand] = points
        }
        return FingerReview.Press(key: key, hands: hands)
    }

    private var ordinary: [FingerReview.Press] {
        "qwertyuiopasdfghjkl;zxcvbnm".map { key in press(String(key), spots[String(key)]!.side, spots[String(key)]!.finger) }
    }

    @Test func theMeantFingersAreAllRight() {
        let result = FingerReview.result(ordinary, spots: spots, halves: false)
        #expect(result.presses == 27 && result.clear == 27 && result.others.isEmpty)
    }

    @Test func anotherFingerAndTheOtherHandAreFound() {
        let presses = ordinary + [press("b", .right, .index), press("b", .right, .index), press("c", .left, .index)]
        let result = FingerReview.result(presses, spots: spots, halves: false)
        #expect(result.others == [
            FingerReview.Other(key: "b", seen: "right index", meant: "left index", times: 2, of: 3),
            FingerReview.Other(key: "c", seen: "left index", meant: "left middle", times: 1, of: 2),
        ])
    }

    @Test func aPressWithNoFingerOnTheKeyIsLeftOpen() {
        let calls = FingerReview.calls(ordinary + [press("t", .left, .index, off: 0.03)], spots: spots, halves: false)
        #expect(calls.last! == nil && calls.dropLast().allSatisfy { $0 != nil })
        #expect(FingerReview.calls(Array(ordinary.prefix(5)), spots: spots, halves: false).allSatisfy { $0 == nil })
    }

    /// A half that slides a little with every press is still followed.
    @Test func aSlidingKeyboardIsFollowed() {
        var presses = ordinary + ordinary + ordinary + [press("b", .right, .index)]
        for i in presses.indices {
            presses[i].hands = presses[i].hands.mapValues { $0.map { [$0[0] + Double(i) * 0.0008, $0[1], $0[2]] } }
        }
        let result = FingerReview.result(presses, spots: spots, halves: false)
        #expect(Double(result.clear) >= 0.9 * Double(result.presses) && result.others.map(\.key) == ["b"])
    }

    /// The split halves lie anywhere: each is placed on its own.
    @Test func eachHalfIsPlacedOnItsOwn() {
        var moved = ordinary
        for i in moved.indices { moved[i].hands[.right] = moved[i].hands[.right]!.map { [$0[0] + 0.2, $0[1] - 0.1, $0[2]] } }
        #expect(FingerReview.result(moved, spots: spots, halves: true).clear == 27)
    }

    /// Breaks when a finger used now and then counts as a habit, or a real one across two tests does not.
    @Test func onlyAFingerUsedMostlyIsAHabit() {
        func result(_ key: String, _ times: Int, _ of: Int) -> FingerReview.Result {
            .init(presses: 100, clear: 100, others: [.init(key: key, seen: "right middle", meant: "right ring", times: times, of: of)])
        }
        #expect(FingerReview.habits([result("o", 3, 4), result("o", 3, 4), result("l", 4, 19), result("q", 1, 1)]) == ["o"])
        // Later presses with the right finger count, though that review names no other.
        let better = FingerReview.Result(presses: 20, clear: 20, others: [], pressed: ["o": 20])
        #expect(FingerReview.habits([result("o", 6, 8), better]).isEmpty)
    }
}
