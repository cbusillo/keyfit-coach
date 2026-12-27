@testable import KeyFitKit
import Testing

struct LessonGameTests {
    static func trial(_ block: String, beforeGlow: Bool, wrong: [String] = []) -> Lessons.Trial {
        Lessons.Trial(item: "key a", shownMacMs: 0, doneMacMs: 500, ms: 500, beforeGlow: beforeGlow, wrong: wrong, cold: false, block: block)
    }

    static func word(_ letters: Int, ms: Double, wrong: Int = 0) -> Lessons.Trial {
        var trial = trial("practice", beforeGlow: true, wrong: Array(repeating: "x", count: wrong))
        trial.pressed = Array(repeating: "k", count: letters + 1)
        trial.firstMacMs = 1000
        trial.doneMacMs = 1000 + ms
        return trial
    }

    /// Breaks when a lesson's speed or accuracy stops meaning what the typing test's does: the old keyboard's stands beside it.
    @Test func speedAndAccuracyAreTheTypingTests() throws {
        let trials = (0 ..< Lessons.enoughWords).map { _ in Self.word(5, ms: 1500, wrong: 1) }
        let sentence = TypingTest.Sentence(number: 0, typed: "abcde ", ms: 1500, left: 0, erased: 1, right: 6, capsLock: 0)
        let test = TypingTest.Result(sentences: trials.map { _ in sentence })
        let speed = try #require(Lessons.wordsPerMinute(trials)), accuracy = try #require(Lessons.accuracy(trials))
        let testAccuracy = 1 - test.erased - test.leftWrong
        #expect(abs(speed - test.wordsPerMinute) < 0.01)
        #expect(abs(accuracy - testAccuracy) < 0.001)
        #expect(Lessons.wordsPerMinute(Array(trials.dropFirst())) == nil)
    }

    /// Breaks when the light changes the speed or the accuracy.
    @Test func theLightChangesNeither() {
        let quick = (0 ..< 12).map { _ in Self.word(4, ms: 1200) }
        let lit = quick.map { trial in var trial = trial; trial.beforeGlow = false; trial.waitMs = 3000; return trial }
        #expect(Lessons.wordsPerMinute(quick) == Lessons.wordsPerMinute(lit) && Lessons.accuracy(quick) == Lessons.accuracy(lit))
    }

    /// Breaks when one slip, or a few among very many presses, marks a key, an often missed one is left unmarked, or more than three are marked.
    @Test func theKeysMissedMostAreMarked() {
        func tries(_ key: String, right: Int, missed: Int) -> Lessons.Trial {
            var trial = Self.trial("practice", beforeGlow: true)
            trial.pressed = Array(repeating: key, count: right)
            trial.missed = Array(repeating: key, count: missed)
            return trial
        }
        let trials = [tries("often", right: 10, missed: 5), tries("some", right: 10, missed: 2), tries("once", right: 1, missed: 1), tries("rare", right: 90, missed: 3), tries("third", right: 20, missed: 2), tries("fourth", right: 30, missed: 2)]
        #expect(Lessons.missedMost(trials) == ["often", "fourth", "some"])
    }

    /// Breaks when a beaten time is not called out, the first time counts as a best, or a wrong try or one with its key lit from the start sets a best.
    @Test func aBeatenTimeIsANewBest() {
        let a = Lessons.Item(id: "key a", prompt: "A", keys: ["1,0"])
        var progress = Lessons.Progress()
        progress.bestMs = 600
        var random = LessonsTests.Fixed()
        var run = Lessons.Run(items: [a], progress: ["key a": progress], at: 0, today: "2026-12-08")
        run.next(at: 0, using: &random)
        _ = run.press("1,9", at: 100)
        _ = run.press("1,0", at: 200)
        #expect(run.newBests.isEmpty)
        run.next(at: 1000, using: &random)
        _ = run.press("1,0", at: 1300)
        #expect(run.trials.last?.taught == true && run.newBests.isEmpty)
        run.next(at: 2000, using: &random)
        _ = run.press("1,0", at: 2250)
        #expect(run.trials.last?.taught == false)
        #expect(run.newBests.map(\.id) == ["key a"])
        #expect(run.progress["key a"]?.bestMs == 250)
    }

    /// Breaks when the streak does not grow on the next day, counts a day twice, or a missed day does not start it over.
    @Test func theStreakCountsDaysInARow() {
        var record = Lessons.Record()
        record.count(day: "2026-12-08")
        record.count(day: "2026-12-08")
        record.count(day: "2026-12-09")
        #expect(record.streakDays == 2)
        record.count(day: "2026-12-11")
        #expect(record.streakDays == 1)
        #expect(Lessons.dayBefore("2027-01-01") == "2026-12-31")
    }

    /// Breaks when the level is not the last open stage, or does not show the next stage and how close it is.
    @Test func theLevelShowsTheNextUnlock() {
        let stages = Lessons.stages(position: LessonsTests.position)
        var learned = Lessons.Progress()
        learned.recent = [true, true, true]
        var progress = Dictionary(uniqueKeysWithValues: stages[0].items.map { ($0.id, learned) })
        progress[stages[1].items[0].id] = learned
        let level = Lessons.level(stages, progress: progress)
        #expect(level?.number == 2)
        #expect(level?.next == stages[2].name)
        #expect(level?.learned == 1)
    }

    /// Breaks when the pinky Shift is a slip where the thumb Shift is wanted, counts as knowing the thumb one, or the try does not record which one was used.
    @Test func eitherShiftCountsAndTheOneUsedIsKept() {
        let shift = Lessons.Item(id: "key Shift", prompt: "Shift", keys: ["6,3"])
        var random = LessonsTests.Fixed()
        var run = Lessons.Run(items: [shift], progress: [:], at: 0, today: "2026-12-08", sameAs: ["6,3": ["2,0"]])
        run.next(at: 0, using: &random)
        let done = run.press("2,0", at: 500)
        #expect(done)
        #expect(run.trials.last?.wrong == [])
        #expect(run.trials.last?.pressed == ["2,0"])
        #expect(run.progress["key Shift"]?.recent == [])
    }
}

/// Breaks when setting one lesson aside takes another's tries with it, or loses a line.
@Test func settingALessonAsideMovesOnlyItsOwnTries() {
    let a = #"{"item":"key f","session":"S","lesson":"1"}"#, b = #"{"item":"key j","session":"S","lesson":"2"}"#, none = #"{"item":"key k"}"#, broken = #"{"item":"#
    let split = Lessons.setAside([a, b, none, broken, a].joined(separator: "\n") + "\n", lesson: "1")
    #expect(split.aside == a + "\n" + a + "\n")
    #expect(split.kept == [b, none, broken].joined(separator: "\n") + "\n")
}
