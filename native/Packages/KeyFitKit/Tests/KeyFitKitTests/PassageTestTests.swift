import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the passage test marks the wrong next key, counts a slip wrong, or blames the wrong finger.
struct PassageTestTests {
    /// Keys named by their own label, so a test reads as what was pressed.
    private func run(_ text: String) -> PassageTest.Run {
        PassageTest.Run(text: text, strokes: PassageTest.strokes(for: text) { $0 }, shiftKeys: ["thumb Shift", "pinky Shift"],
                        ignoredKeys: ["Bksp"], at: 0)
    }

    private func type(_ run: inout PassageTest.Run, _ keys: [String], from: Double = 0, every: Double = 100) {
        for (i, key) in keys.enumerated() {
            let at = from + Double(i) * every
            _ = run.key(key, pressed: true, at: at)
            _ = run.key(key, pressed: false, at: at + 50)
        }
    }

    @Test func aWrongKeyWaitsForTheRightOneAndCountsOnce() {
        var run = run("at it")
        type(&run, ["a", "r", "g", "Bksp"])
        #expect(run.line == PassageTest.Line(done: "a", next: "t", rest: " it", following: ""))
        type(&run, ["t", "Space", "i", "t"], from: 400)
        let result = run.result { _ in .index }
        #expect(run.ended && result.characters == 5 && result.missed == 1)
        #expect(abs(result.accuracy - 0.8) < 1e-9)
        #expect(abs(result.minutes - 0.7 / 60) < 1e-9)
    }

    @Test func aCapitalNeedsEitherShift() {
        var run = run("AB: a")
        #expect(run.key("a", pressed: true, at: 0) == .wrong)
        #expect(run.hint(at: 1, shiftKey: "thumb Shift") == "thumb Shift")
        _ = run.key("pinky Shift", pressed: true, at: 2)
        #expect(run.hint(at: 3, shiftKey: "thumb Shift") == "a")
        #expect(run.key("a", pressed: true, at: 4) == .right)
        #expect(run.key("b", pressed: true, at: 5) == .right)
        #expect(run.key(";", pressed: true, at: 6) == .right)
        #expect(run.key("Space", pressed: true, at: 7) == .wrong)
        _ = run.key("pinky Shift", pressed: false, at: 8)
        #expect(run.key("Space", pressed: true, at: 9) == .right)
    }

    @Test func theKeyLightsOnlyAfterAWait() {
        var run = run("as")
        _ = run.key("a", pressed: true, at: 5000)
        #expect(run.hint(at: 5000 + PassageTest.hintMs - 1, shiftKey: nil) == nil)
        #expect(run.hint(at: 5000 + PassageTest.hintMs, shiftKey: nil) == "s")
    }

    @Test func theReportCountsEachWrongFingerAndLeavesThumbsOut() {
        var run = run("rr e")
        type(&run, ["r", "r", "Space", "e"])
        for at in [0.0, 100] { _ = run.saw(.middle, key: "r", macMs: at + 3) }
        _ = run.saw(.index, key: "Space", macMs: 200)
        _ = run.saw(.middle, key: "e", macMs: 300)
        #expect(run.saw(.ring, key: "e", macMs: 900) == nil)
        let result = run.result { ["r": .index, "Space": .thumb, "e": .middle][$0] }
        #expect(result.wrongFingers == [PassageTest.Mistake(key: "R", seen: "middle", meant: "index", times: 2)])
        #expect(result.fingerPresses == 3 && result.fingersSeen == 3)
    }

    @Test func timeRunsFromTheFirstKey() {
        var run = run("as")
        run.tick(at: 1e9)
        #expect(!run.ended)
        _ = run.key("a", pressed: true, at: 1e9)
        run.tick(at: 1e9 + PassageTest.minutes * 60000)
        #expect(run.ended && run.line == nil)
    }

    @Test func everyStartKeepsTheWholePassageAndTheLinesHoldAllOfIt() {
        for first in 0 ..< 30 {
            #expect(PassageTest.text(from: first).count == TypingBaseline.passage.count)
        }
        let text = PassageTest.text(from: 3)
        var run = run(text)
        let strokes = PassageTest.strokes(for: text) { $0 }
        #expect(run.text.count == text.count)
        while let line = run.line {
            #expect(line.done.count + 1 + line.rest.count <= PassageTest.lineLength)
            let stroke = strokes[run.text[run.index]]!
            _ = run.key("thumb Shift", pressed: stroke.shift, at: 0)
            guard run.key(stroke.key, pressed: true, at: 0) == .right else { Issue.record("stuck at \(line)"); return }
        }
        #expect(run.index == text.count)
    }
}
