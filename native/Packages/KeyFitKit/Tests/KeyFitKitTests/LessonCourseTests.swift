import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when a lesson asks for a letter not taught yet, holds the next keys back, or gives a stage other shares than were agreed.
struct LessonCourseTests {
    private let stages = Lessons.stages(position: LessonsTests.position)

    private func progress(_ labels: [String], well: Bool = true, met: Int = 5) -> [String: Lessons.Progress] {
        var one = Lessons.Progress()
        one.recent = well ? [true, true, true] : [false]
        (one.lastDay, one.met) = ("1", met)
        return Dictionary(uniqueKeysWithValues: labels.map { ("key \($0)", one) })
    }

    private var rows: [String: Lessons.Progress] { progress("qwertyuiopasdfghjkl;".map(String.init) + ["Space", "Bksp", "Shift"]) }
    private var all: [String: Lessons.Progress] { rows.merging(progress(Lessons.newKeyGroups.flatMap { $0 })) { $1 } }

    /// A whole set, each key right after `ms`; what was asked in each block, and how long each took.
    private func set(_ plan: Lessons.Plan, _ progress: [String: Lessons.Progress], ms: Double = 350) -> (trials: [Lessons.Trial], seconds: [String: Double]) {
        var random = LessonsTests.Fixed(), run = Lessons.Run(items: plan.items, progress: progress, at: 0, today: "2", eraseKey: "<", plan: plan, shiftKeys: ["shift"]), at = 0.0
        run.next(at: at, using: &random)
        while let item = run.current {
            for i in item.keys.indices { at += ms; _ = run.press(item.keys[i], shift: item.capitals?.contains(i) ?? false, at: at) }
            run.next(at: at, using: &random)
        }
        return (run.trials, Dictionary(grouping: run.trials, by: \.block).mapValues { $0.map(\.ms).reduce(0, +) / 1000 })
    }

    @Test func theStagesFollowFromWhatIsKnown() {
        #expect(Lessons.course(stages, progress: [:]) == .firstRows)
        // A fifth of the letters may still go badly; words do not hold it back.
        #expect(Lessons.course(stages, progress: rows.merging(progress(["g", "u", "p"], well: false)) { $1 }) == .bottomRow)
        #expect(Lessons.course(stages, progress: rows.merging(progress(["g", "u", "p", "o", "i"], well: false)) { $1 }) == .firstRows)
        #expect(Lessons.course(stages, progress: all) == .allShown)
        func lesson(_ sentences: Double?) -> Lessons.Speed { var one = Lessons.Speed(session: nil, endedMs: 0, wpm: 40, accuracy: 0.9); one.sentences = sentences; return one }
        #expect(Lessons.course(stages, progress: all, speeds: [lesson(0.8), lesson(0.96), lesson(nil), lesson(0.95), lesson(0.97)]) == .sentences)
        #expect(Lessons.course(stages, progress: all, speeds: [lesson(0.96), lesson(0.94), lesson(0.97)]) == .allShown)
    }

    @Test func theBottomRowComesAFewKeysALesson() {
        let first = Lessons.plan(stages, progress: rows)
        #expect(first.course == .bottomRow && first.newKeys.map(\.prompt) == ["z", "x", "c", "v"])
        #expect(!first.newWords.isEmpty && first.newWords.allSatisfy { !Set($0.prompt).isDisjoint(with: "zxcv") && Set($0.prompt).isDisjoint(with: "bnm") })
        #expect(first.sentences.count == Lessons.firstRowsSentences.count && first.items.allSatisfy { Set($0.prompt).isDisjoint(with: "zxcvbnm") || $0.word == nil && $0.prompt.count > 1 })
        // Shown and never recalled: they come again, and the next ones all the same.
        let second = Lessons.plan(stages, progress: rows.merging(progress(["z", "x"])) { $1 }.merging(progress(["c", "v"], well: false)) { $1 })
        #expect(second.newKeys.map(\.prompt) == ["c", "v", "b", "n", "m"])
        #expect(second.items.contains { $0.id == "key z" } && !second.items.contains { $0.id == "key c" })
    }

    @Test func eachStageGetsItsShare() {
        let bottom = set(Lessons.plan(stages, progress: rows), rows)
        // New keys take what they need, two minutes at most, and the sentences get the rest of it.
        let (new, sentences) = (bottom.seconds["new keys"]!, bottom.seconds["sentences"]!)
        #expect(new > 20 && new < 125 && sentences > 45 && abs(new + sentences - 180) < 20 && bottom.seconds["practice"]! > 60)
        let shown = set(Lessons.plan(stages, progress: all), all)
        #expect(shown.seconds["new keys"] == nil && abs(shown.seconds["sentences"]! - 180) < 18 && shown.seconds["warm-up"]! < 35)
        var plan = Lessons.plan(stages, progress: all)
        plan.course = .sentences
        #expect(abs(set(plan, all).seconds["sentences"]! - 270) < 18)
        // The same measured block at every stage, and no sentence twice.
        for trials in [bottom.trials, shown.trials] { #expect(trials.count { $0.block == "measure" } == Lessons.measuredItems) }
        let asked = shown.trials.filter { $0.block == "sentences" }.map(\.item)
        #expect(Set(asked).count == asked.count && Lessons.sentenceAccuracy(shown.trials) == 1 && Lessons.wordsPerMinute(shown.trials) != nil)
    }

    @Test func aNewKeyIsShownTwiceBeforeItIsAsked() {
        let trials = set(Lessons.plan(stages, progress: rows), rows).trials.filter { $0.block == "new keys" }
        for key in ["z", "x", "c", "v"] {
            let mine = trials.filter { $0.item == "key \(key)" }
            #expect(mine.count > 4 && mine.prefix(2).allSatisfy { $0.taught == true } && mine.dropFirst(2).allSatisfy { $0.taught == false }, "\(key)")
        }
        // No word before all its new letters have been shown.
        for (i, trial) in trials.enumerated() where trial.item.hasPrefix("word ") {
            let shown = Set(trials.prefix(i).filter { $0.item.hasPrefix("key ") }.map { $0.item.last! })
            #expect(Set(trial.item.dropFirst(5)).intersection("zxcv").isSubset(of: shown), "\(trial.item)")
        }
    }

    /// Breaks when a mark is drilled by itself, as 134 times in the lesson of December 28, or a key no word holds is asked on and on.
    @Test func newKeysComeInWordsAndSeldomAlone() {
        let letters = "zxcvbnm".map(String.init), marks = rows.merging(progress(letters)) { $1 }, last = marks.merging(progress([",", ".", "/"])) { $1 }
        for (known, new) in [(marks, [",", ".", "/"]), (last, ["'", "Enter", "Tab", "Esc"])] {
            let plan = Lessons.plan(stages, progress: known), all = set(plan, known).trials, trials = all.filter { $0.block == "new keys" }
            #expect(plan.newKeys.map(\.prompt) == new)
            for key in new { #expect((3 ... Lessons.aloneAtMost).contains(trials.count { $0.item == "key \(key)" }), "\(key)") }
            #expect(trials.contains { $0.item.hasPrefix("word ") && !Set($0.item.dropFirst(5)).isDisjoint(with: new.joined()) })
        }
        let words = set(Lessons.plan(stages, progress: marks), marks).trials.filter { $0.block == "new keys" && $0.item.hasPrefix("word ") }.map(\.item)
        #expect(words.count > 15 && [",", ".", "/"].allSatisfy { mark in words.contains { $0.contains(mark) } })
    }

    /// Breaks when letters brought in lately are dropped again until every key has been shown.
    @Test func lettersOfTheLastLessonsStayInUse() {
        let known = rows.merging(progress("zxcvbnm,./".map(String.init))) { $1 }, plan = Lessons.plan(stages, progress: known), trials = set(plan, known).trials
        for block in ["sentences", "practice"] { #expect(trials.contains { $0.block == block && !Set($0.item.split(separator: " ", maxSplits: 1).last!).isDisjoint(with: "cvb") }, "\(block)") }
        #expect(plan.sentences.allSatisfy { !$0.prompt.contains("'") })
        // A word that is in two lists counts once.
        #expect(Set(plan.items.map(\.id)).count == plan.items.count)
    }

    @Test func aCapitalTakesShift() throws {
        let plan = Lessons.plan(stages, progress: all)
        let sentence = try #require(plan.sentences.first { $0.prompt.hasPrefix("The bank opens at nine, but") })
        #expect(sentence.capitals == [0] && sentence.keys.count == sentence.prompt.count)
        #expect(plan.sentences.first { $0.prompt.hasSuffix("?") }.map { $0.capitals?.contains($0.prompt.count - 1) == true && $0.keys.last == LessonsTests.position("/") } == true)
        var random = LessonsTests.Fixed(), only = plan
        (only.sentences, only.items) = ([sentence], [sentence])
        var run = Lessons.Run(items: [sentence], progress: [:], at: 0, today: "1", eraseKey: "<", shiftKeys: ["shift"])
        run.next(at: 0, using: &random)
        #expect(run.wantsShift && run.missing("shift") == nil)
        _ = run.press(sentence.keys[0], at: 100)
        #expect(run.extra.count == 1)
        _ = run.press("<", at: 200)
        _ = run.press("shift", shift: true, at: 300)
        _ = run.press(sentence.keys[0], shift: true, at: 400)
        #expect(run.typed == 1 && run.extra.isEmpty && !run.wantsShift)
        // A space with Shift still down is a space.
        for i in 1 ... 2 { _ = run.press(sentence.keys[i], at: 500) }
        _ = run.press(sentence.keys[3], shift: true, at: 600)
        #expect(run.typed == 4 && run.extra.isEmpty)
    }

    /// Breaks when a sentence of the typing test is practised, or one cannot be typed with what it is for.
    @Test func practiceSentencesAreTheirOwn() {
        func bare(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0 == " " } }
        let test = Set(TypingTest.sentences.map(bare)), mine = (Lessons.firstRowsSentences + Lessons.everydaySentences).map(bare)
        #expect(test.isDisjoint(with: mine) && Set(mine).count == mine.count)
        #expect(Lessons.plan(stages, progress: all).sentences.count == Lessons.everydaySentences.count)
    }

    @Test func aSlipInASentenceIsAMoveOfItsWord() {
        let plan = Lessons.plan(stages, progress: all), item = plan.sentences.first { $0.prompt.contains(" played ") || $0.prompt.contains(" plums") }!
        let at = Array(item.prompt).indices.first { i in String(item.prompt.dropFirst(i).prefix(2)) == "pl" }! + 1
        let trial = Lessons.Trial(item: item.id, shownMacMs: 0, doneMacMs: 9000, ms: 9000, beforeGlow: false, wrong: ["9,9"], cold: false, block: "sentences", pressed: item.keys, missed: [item.keys[at]], missedAt: [at])
        let focus = Lessons.focus(Array(repeating: trial, count: 4), items: plan.items)
        #expect(focus.moves.map(\.pair) == ["pl"] && !focus.moves[0].word.contains(" "))
    }

    @Test func realTextComesOnceADayWithEveryLetterShown() {
        func reason(_ lessons: Int, taught: Bool) -> String {
            DayPlan.next(DayPlan.Day(nowMs: 1e12, lessonEndsMs: (0 ..< lessons).map { 1e12 - 60_000 - Double($0) * 4e6 }, logiDays: 3, sinceLogi: 1, level: nil, lettersTaught: taught, sinceSplit: 1)).reason
        }
        #expect(reason(1, taught: true).contains("something real") && !reason(1, taught: false).contains("real") && !reason(2, taught: true).contains("real"))
    }
}
