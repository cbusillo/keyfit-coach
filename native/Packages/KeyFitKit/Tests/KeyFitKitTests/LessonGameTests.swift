@testable import KeyFitKit
import Testing

struct LessonGameTests {
    static func trial(_ block: String, beforeGlow: Bool, wrong: [String] = []) -> Lessons.Trial {
        Lessons.Trial(item: "key a", shownMacMs: 0, doneMacMs: 500, ms: 500, beforeGlow: beforeGlow, wrong: wrong, cold: false, block: block)
    }

    /// Breaks when a wrong key scores, the warm-up counts, or more tries at the same quality raise the score.
    @Test func theScoreIsAccuracyFirstAndNotVolume() {
        #expect(Lessons.score([Self.trial("warm-up", beforeGlow: true)]) == nil)
        let few = [Self.trial("measure", beforeGlow: true), Self.trial("measure", beforeGlow: false), Self.trial("practice", beforeGlow: false, wrong: ["1,2"])]
        #expect(Lessons.score(few) == 50)
        #expect(Lessons.score(few + few) == 50)
    }

    /// Breaks when a beaten time is not called out, the first time counts as a best, or a wrong try sets a best.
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
        _ = run.press("1,0", at: 1400)
        #expect(run.newBests.map(\.id) == ["key a"])
        #expect(run.progress["key a"]?.bestMs == 400)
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

    /// Breaks when the end-of-set line misses a rise in score, a new level, a learned item or a new best.
    @Test func theEndLineNamesWhatImproved() {
        let line = Lessons.improved(score: 72, same: (80, 74), newBests: [("key f", 400), ("key f", 380)],
                                    newlyLearned: ["key j"], levelUp: "Top letter row") { $0.replacingOccurrences(of: "key ", with: "").uppercased() }
        #expect(line == "Score 72. Same keys and words as last time: 80, up from 74. Level up: Top letter row is open. Learned: J. 1 new best.")
        #expect(Lessons.improved(score: 72, same: nil, newBests: [], newlyLearned: [], levelUp: nil) { $0 } == "Score 72. A steady set.")
    }

    /// Breaks when new letters, or a hard item practised more often, make a set look worse than the one before it.
    @Test func setsAreComparedOnWhatTheyShare() {
        func tries(_ item: String, _ right: Bool, _ times: Int = 1) -> [Lessons.Trial] {
            (0 ..< times).map { _ in
                var trial = Self.trial("measure", beforeGlow: right, wrong: right ? [] : ["x"])
                trial.item = item
                return trial
            }
        }
        let known = (0 ..< 9).map { "key \($0)" }
        let before = known.flatMap { tries($0, true) } + tries("key hard", false)
        let now = known.flatMap { tries($0, true) } + tries("key hard", false, 30) + tries("key new", false, 20)
        #expect(Lessons.score(now)! < Lessons.score(before)!)
        let same = Lessons.onTheSame(now, before)
        #expect(same?.now == 90 && same?.before == 90)
        #expect(Lessons.onTheSame(tries("key a", true), before + tries("key a", false)) == nil)
    }

    /// Breaks when an unsure or matching finger call makes a note, or a sure different one does not.
    @Test func aDifferentFingerIsOnlyAGentleNote() {
        var trial = Self.trial("measure", beforeGlow: true)
        trial.finger = "index"
        trial.fingerSeen = "middle"
        trial.fingerConfidence = 0.5
        #expect(Lessons.fingerNote(trial) == nil)
        trial.fingerConfidence = 0.9
        #expect(Lessons.fingerNote(trial)?.contains("middle") == true)
        trial.fingerSeen = "index"
        #expect(Lessons.fingerNote(trial) == nil)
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
    let a = #"{"item":"key f","session":"A"}"#, b = #"{"item":"key j","session":"B"}"#, none = #"{"item":"key k"}"#, broken = #"{"item":"#
    let split = Lessons.setAside([a, b, none, broken, a].joined(separator: "\n") + "\n", session: "A")
    #expect(split.aside == a + "\n" + a + "\n")
    #expect(split.kept == [b, none, broken].joined(separator: "\n") + "\n")
}
