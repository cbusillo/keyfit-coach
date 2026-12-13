@testable import KeyFitKit
import Testing

struct TapHoldTests {
    /// The left 10° thumb key: Space on tap, Nav (layer 1) on hold.
    let layers = ["5,6": 1]

    func lines(_ text: String) -> [KeyboardLine] { text.split(separator: "\n").compactMap { KeyboardLine(String($0)) } }

    @Test func aQuickTapIsATap() {
        let presses = TapHold.presses(lines("KEY 5 6 1 1000\nKEY 5 6 0 1080"), layers: layers)
        #expect(presses.map(\.outcome) == [.tap])
    }

    @Test func aHeldLayerWithAKeyInsideIsAHold() {
        let presses = TapHold.presses(lines("""
        KEY 5 6 1 1000
        LAYER 1 3 1200
        KEY 2 3 1 1300
        KEY 2 3 0 1380
        KEY 5 6 0 1500
        LAYER 0 1 1500
        """), layers: layers)
        #expect(presses.map(\.outcome) == [.hold])
    }

    @Test func holdingPastTheTermAloneLosesTheTap() {
        let presses = TapHold.presses(lines("KEY 5 6 1 1000\nLAYER 1 3 1200\nKEY 5 6 0 1350\nLAYER 0 1 1350"), layers: layers)
        #expect(presses.map(\.outcome) == [.heldTooLong])
        #expect(TapHold.counts(presses)["5,6"]?.misfires == 1)
    }

    @Test func aSlowRollIntoTheNextKeyIsReadAsAHold() {
        // Space held a little long while the next letter goes down; Space comes up first.
        let presses = TapHold.presses(lines("""
        KEY 5 6 1 1000
        KEY 2 3 1 1150
        LAYER 1 3 1200
        KEY 5 6 0 1230
        LAYER 0 1 1230
        KEY 2 3 0 1260
        """), layers: layers)
        #expect(presses.map(\.outcome) == [.rollReadAsHold])
    }

    @Test func aWholePressInsideAQuickTapIsAQuickHoldReadAsTap() {
        let presses = TapHold.presses(lines("""
        KEY 5 6 1 1000
        KEY 2 3 1 1060
        KEY 2 3 0 1120
        KEY 5 6 0 1150
        """), layers: layers)
        #expect(presses.map(\.outcome) == [.quickHoldReadAsTap])
    }

    @Test func countsGatherOutcomesPerKey() {
        let presses = TapHold.presses(lines("KEY 5 6 1 0\nKEY 5 6 0 50\nKEY 5 6 1 1000\nLAYER 1 3 1200\nKEY 5 6 0 1300\nLAYER 0 1 1300"), layers: layers)
        let count = TapHold.counts(presses)["5,6"]
        #expect(count?.presses == 2)
        #expect(count?.misfireRate == 0.5)
    }
}

struct BallBrushTests {
    func lines(_ text: String) -> [KeyboardLine] { text.split(separator: "\n").compactMap { KeyboardLine(String($0)) } }

    @Test func aSmallBurstWhileTypingIsABrush() {
        let brushes = BallBrush.brushes(lines("""
        KEY 2 3 1 1000
        KEY 2 3 0 1060
        MOVE R 2 -1 1100
        MOVE R 1 0 1150
        KEY 2 4 1 1300
        """), pointerKeys: [])
        #expect(brushes.count == 1)
        #expect(brushes.first?.counts == 4)
    }

    @Test func pointingIsNotABrush() {
        // A long, large movement is pointing.
        var text = "KEY 2 3 1 1000\n"
        for step in 0 ..< 10 { text += "MOVE R 20 5 \(1100 + step * 50)\n" }
        #expect(BallBrush.brushes(lines(text), pointerKeys: []).isEmpty)
        // A small nudge next to a mouse button press is a deliberate small move.
        let nudge = lines("KEY 2 3 1 1000\nMOVE R 3 0 1100\nKEY 11 2 1 1200")
        #expect(BallBrush.brushes(nudge, pointerKeys: ["11,2"]).isEmpty)
    }

    @Test func motionWithNoTypingNearIsNotABrush() {
        #expect(BallBrush.brushes(lines("MOVE L 2 0 5000\nKEY 2 3 1 9000"), pointerKeys: []).isEmpty)
    }

    @Test func burstsSplitOnAGap() {
        let bursts = BallBrush.bursts(lines("MOVE R 1 0 0\nMOVE R 1 0 50\nMOVE R 1 0 400\nMOVE L 1 1 60"))
        #expect(bursts.map(\.side) == [.right, .left, .right])
        #expect(bursts.map(\.counts) == [2, 2, 1])
    }
}
