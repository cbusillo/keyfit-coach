import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when the typing test scores or shows a slip wrong.
struct TypingTestTests {
    /// Types the text a tenth of a second a key; "<" is Backspace and "\n" Enter.
    private func type(_ run: inout TypingTest.Run, _ text: String, from: Double = 0, capsLock: Bool = false) {
        for (i, character) in text.enumerated() {
            let at = from + Double(i) * 100
            switch character {
            case "<": run.erase(at: at)
            case "\n": run.enter()
            default: run.type(character, capsLock: capsLock, at: at)
            }
        }
    }

    /// A run past its warm-up, with the sentence it is on.
    private func warmRun() -> (TypingTest.Run, String) {
        var run = TypingTest.Run(numbers: Array(0 ..< TypingTest.warmUps + 2))
        for _ in 0 ..< TypingTest.warmUps { type(&run, run.target + "\n") }
        return (run, run.target)
    }

    /// What the text box shows, wrong letters in brackets.
    private func shown(_ line: TypingTest.Line) -> String {
        line.typed.map { $0.state == .wrong ? "[\($0.text)]" : $0.text }.joined()
    }

    @Test func fixingAMistakeDoesNotChangeTheTotal() throws {
        let (warm, target) = warmRun()
        var left = warm, fixed = warm
        let slip = "#" + target.dropFirst()
        type(&left, slip + "\n")
        type(&fixed, "#<" + target + "\n")
        let a = try #require(left.result), b = try #require(fixed.result)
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
        let sentence = try #require(run.result).sentences[0]
        #expect(sentence.ms == Double(target.count - 1) * 100)
        #expect(abs(sentence.wordsPerMinute - 120) < 1e-9)
    }

    @Test func capsLockIsNotAMistakeInEveryLetter() throws {
        var (run, target) = warmRun()
        let shouted = String(target.map { $0.isUppercase ? Character($0.lowercased()) : Character($0.uppercased()) })
        type(&run, shouted, capsLock: true)
        #expect(run.capsLock && !run.handLooksShifted)
        run.enter()
        let result = try #require(run.result)
        #expect(result.sentences[0].left == 0 && result.capsLock == target.filter(\.isLetter).count)
    }

    @Test func aSlipMarksOnlyItsOwnWord() {
        func shown(_ typed: String) -> String { self.shown(TypingTest.line("the bus was late", typed: Array(typed))) }
        #expect(shown("th bus wss la") == "th[␣]bus w[s]s la")
        #expect(shown("thee bus") == "the[e] bus")
        #expect(shown("the bus was late x") == "the bus was late [x]")
        #expect(shown("") == "")
    }

    /// Breaks when Backspace leaves anything of what it erased, or the sentence to copy changes.
    @Test func theBoxShowsExactlyWhatIsTyped() {
        var (run, target) = warmRun()
        type(&run, String(target.prefix(4)) + "#")
        #expect(shown(run.line!) == String(target.prefix(4)) + "[#]" && run.line!.target == target + "⏎")
        type(&run, "<<")
        #expect(shown(run.line!) == String(target.prefix(3)) && run.line!.target == target + "⏎")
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
        #expect(shown(run.line!) == "")
        type(&run, run.target + "\n")
        #expect(run.finished.count == 1 && run.finished[0].erased == 3)
        type(&run, run.target + "\n")
        #expect(run.ended && run.line == nil)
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

    /// Breaks when a short sentence needs a key that is not taught by then, Space no longer ends one, or its speed is worked out another way.
    @Test func theShortTestNeedsOnlyTheFirstTwoRows() throws {
        let taught = Set(Lessons.plan.prefix(4).flatMap(\.keys).filter { $0.count == 1 }.joined() + " ")
        #expect(TypingTest.short.allSatisfy { Set($0).isSubset(of: taught) } && Set(TypingTest.short).count == TypingTest.short.count)
        var random = LessonsTests.Fixed()
        let numbers = TypingTest.pick(earlier: [], short: true, using: &random)
        #expect(numbers.count == TypingTest.shortWarmUps + TypingTest.shortScored && numbers.allSatisfy { $0 >= TypingTest.shortFrom })
        var run = TypingTest.Run(numbers: numbers), at = 0.0
        while !run.ended {
            for character in run.target + " " { at += 100; run.type(character, at: at) }
        }
        let result = try #require(run.result)
        #expect(result.sentences.count == TypingTest.shortScored && result.erased == 0 && result.leftWrong == 0)
        #expect(abs(result.wordsPerMinute - 120) < 0.01)
    }

    /// Breaks when a doubled or missing space leaves the short test's sentence with no way to end, or ends it a word early.
    @Test func aSpaceTooManyOrTooFewStillEndsAShortSentence() throws {
        var random = SystemRandomNumberGenerator()
        for number in TypingTest.pick(earlier: [], short: true, using: &random) {
            let target = TypingTest.sentence(number), space = try #require(target.firstIndex(of: " "))
            var double = target, missing = target
            double.insert(" ", at: space)
            missing.remove(at: space)
            for text in [target, double, missing] {
                var run = TypingTest.Run(numbers: [number, number])
                type(&run, text)
                #expect(run.finished.isEmpty)
                run.type(" ", at: 99_000)
                #expect(run.finished.count == 1, "\(text)")
            }
        }
    }

    /// Breaks when a line does not show the key that ends it, or that mark counts as something to type.
    @Test(arguments: [false, true]) func aLineShowsTheKeyThatEndsIt(short: Bool) throws {
        var random = SystemRandomNumberGenerator()
        var run = TypingTest.Run(numbers: TypingTest.pick(earlier: [], short: short, using: &random))
        while let line = run.line {
            #expect(line.target == run.target + (short ? "␣" : "⏎"))
            type(&run, run.target + (short ? " " : "\n"))
        }
        let result = try #require(run.result)
        #expect(result.leftWrong == 0 && result.sentences.allSatisfy { $0.right == TypingTest.sentence($0.number).count })
    }
}
