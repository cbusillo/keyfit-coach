import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the typing test scores or shows a slip wrong.
struct TypingTestTests {
    /// Types the text a tenth of a second a key; "<" is Backspace and "\n" Enter.
    private func type(_ run: inout TypingTest.Run, _ text: String, from: Double = 0, capsLock: Bool = false, keys: Bool = false) {
        for (i, character) in text.enumerated() {
            let at = from + Double(i) * 100
            switch character {
            case "<": run.erase(at: at)
            case "\n": run.enter()
            default: run.type(character, capsLock: capsLock, key: keys ? String(character) : nil, at: at)
            }
        }
    }

    /// A run past its warm-up, with the sentence it is on.
    private func warmRun() -> (TypingTest.Run, String) {
        var run = TypingTest.Run(numbers: Array(0 ..< TypingTest.warmUps + 2))
        for _ in 0 ..< TypingTest.warmUps { type(&run, run.target + "\n") }
        return (run, run.target)
    }

    private func texts(_ line: TypingTest.Line, _ state: TypingTest.Piece.State) -> String {
        line.pieces.filter { $0.state == state }.map(\.text).joined()
    }

    @Test func fixingAMistakeDoesNotChangeTheTotal() throws {
        let (warm, target) = warmRun()
        var left = warm, fixed = warm
        let slip = "#" + target.dropFirst()
        type(&left, slip + "\n")
        type(&fixed, "#<" + target + "\n")
        let a = try #require(left.result()), b = try #require(fixed.result())
        #expect(a.sentences[0].left == 1 && a.sentences[0].erased == 0)
        #expect(b.sentences[0].left == 0 && b.sentences[0].erased == 1)
        #expect(abs((a.leftWrong + a.erased) * Double(target.count) - 1) < 1e-9)
        #expect(abs((b.leftWrong + b.erased) * Double(target.count + 1) - 1) < 1e-9)
        // Fixing took two more keys, and only that costs speed.
        #expect(b.sentences[0].ms - a.sentences[0].ms == 200)
        #expect(b.wordsPerMinute < a.wordsPerMinute)
    }

    @Test func timeRunsFromTheFirstKeyToTheLast() throws {
        var (run, target) = warmRun()
        type(&run, target, from: 90000)
        run.enter()
        let sentence = try #require(run.result()).sentences[0]
        #expect(sentence.ms == Double(target.count - 1) * 100)
        #expect(abs(sentence.wordsPerMinute - 120) < 1e-9)
    }

    @Test func capsLockIsNotAMistakeInEveryLetter() throws {
        var (run, target) = warmRun()
        let shouted = String(target.map { $0.isUppercase ? Character($0.lowercased()) : Character($0.uppercased()) })
        type(&run, shouted, capsLock: true)
        #expect(run.capsLock && !run.handLooksShifted)
        run.enter()
        let result = try #require(run.result())
        #expect(result.sentences[0].left == 0 && result.capsLock == target.filter(\.isLetter).count)
    }

    @Test func aSlipMarksOnlyItsOwnWord() {
        let missing = TypingTest.marked("the bus was late", typed: Array("th bus wss")).line
        #expect(texts(missing, .skipped) == "e" && texts(missing, .wrong) == "a")
        #expect(texts(missing, .next) == "␣" && texts(missing, .rest) == "late⏎")
        #expect(missing.below == "         s       ")
        let extra = TypingTest.marked("the bus", typed: Array("thee b")).line
        #expect(texts(extra, .wrong) == "e" && texts(extra, .next) == "u")
        #expect(texts(TypingTest.marked("the bus", typed: Array("the bus")).line, .next) == "⏎")
        #expect(texts(TypingTest.marked("the bus", typed: []).line, .next) == "t")
    }

    @Test func aHandOnTheWrongKeysIsNoticed() {
        var (run, target) = warmRun()
        type(&run, String(target.prefix(1)) + "##")
        #expect(!run.handLooksShifted)
        type(&run, "##")
        #expect(run.handLooksShifted)
        for _ in 0 ..< 4 { run.erase(at: 0) }
        #expect(!run.handLooksShifted)
    }

    @Test func enterWaitsForTheLastWord() {
        var run = TypingTest.Run(numbers: [0, 1])
        type(&run, "The\n")
        #expect(run.finished.isEmpty && run.early)
        run.erase(word: true, at: 0)
        #expect(texts(run.line!, .next) == String(run.target.first!))
        type(&run, run.target + "\n")
        #expect(run.finished.count == 1 && run.finished[0].erased == 3)
        type(&run, run.target + "\n")
        #expect(run.ended && run.line == nil)
    }

    @Test func theReportCountsEachWrongFingerAndLeavesThumbsOut() throws {
        var (run, target) = warmRun()
        type(&run, target, keys: true)
        for (i, character) in target.enumerated() { run.saw(character == "e" ? .ring : .index, key: String(character), macMs: Double(i) * 100 + 3) }
        run.enter()
        let result = try #require(run.result { $0 == " " ? .thumb : .index })
        let e = target.filter { $0 == "e" }.count
        #expect(result.wrongFingers == [TypingTest.Mistake(key: "E", seen: "ring", meant: "index", times: e)])
        #expect(result.fingerPresses == target.filter { $0 != " " }.count && result.fingersSeen == result.fingerPresses)
    }

    @Test func sentencesComeBackOnlyWhenAllHaveBeenTyped() {
        var random = SystemRandomNumberGenerator()
        var earlier: [Int] = []
        let size = TypingTest.warmUps + TypingTest.scored
        for _ in 0 ..< TypingTest.sentences.count / size { earlier += TypingTest.pick(earlier: earlier, using: &random) }
        #expect(Set(earlier).count == earlier.count && earlier.count % size == 0)
    }

    @Test func everySentenceCanBeTypedOnTheSplitKeyboard() {
        var typeable = Set<Character>()
        for label in Lessons.plan.flatMap(\.keys) {
            for shift in [false, true] { TypingTest.character(label: label, shift: shift).map { _ = typeable.insert($0) } }
        }
        for sentence in TypingTest.sentences { #expect(typeable.isSuperset(of: sentence), "\(sentence)") }
        #expect(TypingTest.character(label: "Esc", shift: false) == nil)
        #expect(TypingTest.character(label: "2", shift: true) == "@")
    }
}
