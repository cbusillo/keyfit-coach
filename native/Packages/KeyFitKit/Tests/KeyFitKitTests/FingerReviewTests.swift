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

    /// Breaks when a key the view mostly cannot tell still has a finger blamed for it.
    @Test func aKeyMostlyLeftOpenBlamesNoFinger() {
        let unseen = [FingerReview.Press](repeating: press("t", .left, .index, off: 0.03), count: 3)
        let result = FingerReview.result(ordinary + [press("t", .right, .index)] + unseen, spots: spots, halves: false)
        #expect(result.others.isEmpty && result.pressed?["t"] == 2)
    }

    /// Breaks when a slip passes for right because the finger fits the key it hit, or a slip of the right finger is blamed on another.
    @Test func aSlipIsJudgedByTheKeyThatWasWanted() {
        func slip(_ hit: String, for wanted: String) -> FingerReview.Press {
            var one = press(hit, spots[hit]!.side, spots[hit]!.finger)
            one.wanted = wanted
            return one
        }
        let presses = ordinary + [slip("o", for: "i"), slip("o", for: "i"), slip("o", for: "i"), slip("y", for: "u"), slip("d", for: "l")]
        let result = FingerReview.result(presses, spots: spots, halves: false)
        #expect(result.others.isEmpty)
        #expect(result.slips?.map(\.kind) == [.finger, .hand, .place] && result.slips?.map(\.hit) == ["o", "d", "y"])
        #expect(result.mostWrong?.line == "I: ring finger 3 times, use the middle")
        // Twice may be chance.
        #expect(FingerReview.result(Array(presses.dropFirst(27).dropFirst()) + ordinary, spots: spots, halves: false).mostWrong == nil)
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

    /// Breaks when the camera above, whose flat picture knows no size, names other fingers than the headset would.
    @Test func aFlatPictureFromAboveNamesTheSameFingers() throws {
        let home: [HandSides.Side: [Finger: String]] = [
            .left: [.pinky: "a", .ring: "s", .middle: "d", .index: "f"], .right: [.index: "j", .middle: "k", .ring: "l", .pinky: ";"],
        ]
        func seen(_ key: String, _ side: HandSides.Side, _ finger: Finger) -> FingerReview.Press {
            var points = [[Double]](repeating: [0.5, 0.9], count: 21)
            for (each, rest) in home[side]! {
                let at = spots[each == finger ? key : rest]!.point
                // Turned a little, 3.1 picture heights to the metre, y down.
                points[each.joints.last!] = [0.9 + (at[0] * 0.98 - at[1] * 0.17) * 3.1, 0.5 - (at[0] * 0.17 + at[1] * 0.98) * 3.1]
            }
            return FingerReview.Press(key: key, hands: [side: points])
        }
        let right = "qwertyuiopasdfghjkl;zxcvbnm".map(String.init).map { seen($0, spots[$0]!.side, spots[$0]!.finger) }
        let flat = try #require(FingerReview.flattened(right + right + [seen("c", .left, .index), seen("o", .right, .middle)], spots: spots))
        let result = FingerReview.result(flat.presses, spots: flat.spots, halves: true)
        #expect(Double(result.clear) >= 0.95 * Double(result.presses))
        #expect(Set(result.others.map { "\($0.key) \($0.seen)" }) == ["c left index", "o right middle"])
        #expect(FingerReview.flattened(Array(right.prefix(2)), spots: spots) == nil)
    }

    /// Breaks when someone is told the finger where only the way was wrong, or the way where it was the finger.
    @Test func theCueNamesWhatWentWrong() {
        func review(_ slips: [FingerReview.Slip]) -> FingerReview.Result { var one = FingerReview.Result(presses: 10, clear: 10, others: []); one.slips = slips; return one }
        let reviews = [review([.init(key: "V", seen: "left index", meant: "left index", times: 5, hit: "B"), .init(key: "C", seen: "left index", meant: "left middle", times: 3, hit: "V")]),
                       review([.init(key: "V", seen: "left index", meant: "left index", times: 3, hit: "B"), .init(key: "X", seen: "left index", meant: "left ring", times: 1, hit: "V")])]
        #expect(FingerReview.cues(for: ["c", "v", "x", "p"], from: reviews) == ["C with the middle finger", "V straight down"])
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
