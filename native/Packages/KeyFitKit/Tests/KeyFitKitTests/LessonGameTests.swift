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

    /// Breaks when the headline passes over a new level, something learned, going better or a key that keeps slipping, in that order.
    @Test func theHeadlineIsTheOneThingMostWorthKnowing() {
        let slips = (0 ..< Lessons.slipsWorthNaming).map { _ in Self.trial("measure", beforeGlow: false, wrong: ["x"]) }
        func result(_ same: (now: Int, before: Int)?, _ learned: [String], _ level: String?, _ trials: [Lessons.Trial]) -> Lessons.Result {
            Lessons.result(trials, same: same, newBests: [("a", 400), ("a", 380)], newlyLearned: learned, levelUp: level) { "<\($0)>" }
        }
        #expect(result((80, 74), ["key j"], "Top letter row", slips).headline.contains("Top letter row"))
        #expect(result((80, 74), ["key j"], nil, slips).headline.contains("<key j>"))
        let better = result((80, 74), [], nil, slips), worse = result((74, 80), [], nil, slips), steady = result(nil, [], nil, [])
        #expect(!better.headline.contains(slips[0].item) && worse.headline.contains(slips[0].item))
        #expect(steady.headline != worse.headline && steady.score == nil)
        #expect(better.details.contains { $0.contains("80") && $0.contains("74") })
    }

    /// Breaks when lessons lit by different rules are compared: a slower light is easier to beat.
    @Test func setsWithDifferentLightsAreNotCompared() {
        func set(_ light: Lessons.LightRule?) -> [Lessons.Trial] {
            (0 ..< Lessons.enoughShared).map { n in
                var trial = Self.trial("measure", beforeGlow: true)
                trial.item = "key \(n)"
                trial.light = light
                return trial
            }
        }
        #expect(Lessons.onTheSame(set(.own), set(.own)) != nil && Lessons.onTheSame(set(.growing), set(nil)) != nil)
        #expect(Lessons.onTheSame(set(.own), set(nil)) == nil)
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
