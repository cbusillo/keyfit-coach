import Foundation
@testable import KeyFitKit
import Testing

struct LessonsTests {
    struct Fixed: RandomNumberGenerator {
        var state: UInt64 = 3
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    /// A base layer where every letter, ';', ',', '.', '/' and the typing keys have a position.
    static func position(_ label: String) -> String? {
        let all = Lessons.plan.flatMap(\.keys)
        return all.firstIndex(of: label).map { "1,\($0)" }
    }

    /// Breaks when a letter is never taught, or a word asks for a key no earlier stage taught.
    @Test func everyStageUsesOnlyKeysAlreadyTaught() {
        let stages = Lessons.stages(position: Self.position)
        var taught = Set<String>()
        for stage in stages {
            taught.formUnion(stage.items.filter { $0.id.hasPrefix("key ") }.flatMap(\.keys))
            for item in stage.items { #expect(taught.isSuperset(of: item.keys), "\(item.id)") }
        }
        for letter in "abcdefghijklmnopqrstuvwxyz" { #expect(taught.contains(Self.position(String(letter))!), "\(letter)") }
        #expect(stages.flatMap(\.items).count == Set(stages.flatMap(\.items).map(\.id)).count)
    }

    /// Breaks when a slip in a word vanishes by itself, or the word can go on over it.
    @Test func aSlipInAWordStaysUntilErased() {
        let word = Lessons.Item(id: "word as", prompt: "as", keys: ["1,0", "1,1"], word: "as")
        var random = Fixed()
        var run = Lessons.Run(items: [word], progress: [:], at: 0, today: "d", eraseKey: "9,9")
        run.next(at: 0, using: &random)
        for key in ["1,0", "1,5", "1,1"] { _ = run.press(key, at: 100) }
        #expect(run.extra == ["1,5", "1,1"] && run.wantedKey == "9,9" && run.glowing(at: 100))
        _ = run.press("9,9", at: 200)
        _ = run.press("9,9", at: 300)
        #expect(run.extra.isEmpty && run.typed == 1 && run.wantedKey == "1,1")
        let done = run.press("1,1", at: 400)
        #expect(done)
        #expect(run.trials.last?.wrong == ["1,5", "1,1"] && run.trials.last?.pressed == ["1,0", "1,1"])
        #expect(run.progress["word as"]?.recent == [false])
    }

    /// Breaks when a named key is shown as a word, or a letter as a capital, which reads as Shift.
    @Test func keysAreShownAsKeys() throws {
        let items = Lessons.stages { $0 }.flatMap(\.items)
        #expect(try #require(items.first { $0.id == "key a" }).shown == "a")
        #expect(try #require(items.first { $0.id == "key Space" }).shown == "[ Space ]")
        #expect(try #require(items.first { $0.id == "word ask" }).shown == "ask␣")
    }

    /// Breaks when a slip is not shown until it is put right, or one leaves an item with no chance to be learned the same day.
    @Test func anItemMissedOnceCanStillBeLearnedToday() {
        let a = Lessons.Item(id: "key a", prompt: "A", keys: ["1,0"])
        var random = Fixed()
        var run = Lessons.Run(items: [a], progress: [:], at: 0, today: "d", eraseKey: "9,9")
        run.next(at: 0, using: &random)
        _ = run.press("1,5", at: 100)
        #expect(run.slipped == "1,5")
        _ = run.press("9,9", at: 150)
        #expect(run.slipped == nil)
        _ = run.press("1,6", at: 170)
        _ = run.press("1,0", at: 200)
        #expect(run.slipped == nil)
        #expect(run.trials.last?.wrong == ["1,5", "1,6"])
        // Every press comes half a second after the item shows, which beats a glow only once it waits that long.
        for step in 1 ... 6 {
            run.next(at: Double(step) * 1000, using: &random)
            _ = run.press("1,0", at: Double(step) * 1000 + 500)
        }
        #expect(Lessons.goingWell(run.progress["key a"]))
    }

    /// Breaks when an item comes up twice in a row, which looks like nothing happened.
    @Test func nothingIsAskedTwiceInARow() {
        let items = (0 ..< 3).map { Lessons.Item(id: "k\($0)", prompt: "\($0)", keys: ["1,\($0)"]) }
        var random = Fixed()
        var run = Lessons.Run(items: items, progress: [:], at: 0, today: "d")
        var last: String?
        for step in 0 ..< 350 {
            run.next(at: Double(step) * 1000, using: &random)
            #expect(run.current!.id != last)
            last = run.current!.id
            _ = run.press(run.wantedKey!, at: Double(step) * 1000 + 500)
        }
    }

    /// Breaks when typing a word by following the glow counts as knowing it.
    @Test func aWordIsKnownOnlyWhenEveryKeyBeatsItsGlow() {
        let word = Lessons.Item(id: "word as", prompt: "as", keys: ["1,0", "1,1"])
        for (second, known) in [(3500.0, true), (4500.0, false)] {
            var random = Fixed()
            var run = Lessons.Run(items: [word], progress: [:], at: 0, today: "d")
            run.next(at: 0, using: &random)
            _ = run.press("1,0", at: 1000)
            _ = run.press("1,1", at: second)
            #expect(run.trials.last?.beforeGlow == known)
        }
    }

    /// Breaks when the progress line moves while an item is typed, or does not reach the end with the set.
    @Test func progressMovesWithEachItem() {
        let items = ["a", "b"].map { Lessons.Item(id: "key \($0)", prompt: $0, keys: [$0]) }
        var random = Fixed()
        var run = Lessons.Run(items: items, progress: [:], at: 1000, today: "d")
        run.next(at: 1000, using: &random)
        #expect(run.share == 0)
        let half = 1000 + Lessons.setSeconds * 500
        _ = run.press("not it", at: half)
        #expect(run.share == 0)
        run.next(at: half, using: &random)
        #expect(run.share == 0.5)
        run.next(at: 1000 + Lessons.setSeconds * 999, using: &random)
        #expect(run.share > 0.99 && !run.done)
    }

    /// Breaks when a letter still being learned, a mark or a word is blanked on the picture.
    @Test func onlyLearnedLettersGoBlank() {
        var known = Lessons.Progress(), learning = Lessons.Progress()
        known.recent = Array(repeating: true, count: Lessons.learnedOf.enough)
        learning.recent = [true]
        let items = Lessons.stages { $0 }.flatMap(\.items)
        let progress = ["key a": known, "key ;": known, "key Space": known, "key s": learning, "word dad": known]
        #expect(Lessons.knownLetters(items, progress: progress) == ["a"])
    }

    /// Breaks when a key another finger is used to comes up no more often than its neighbours, or goes on doing so once learned.
    @Test func oldHabitsGetMorePractice() {
        let items = ["o", "i", "u", "y"].map { Lessons.Item(id: "key \($0)", prompt: $0, keys: [$0]) }
        var known = Lessons.Progress()
        known.recent = Array(repeating: true, count: Lessons.learnedOf.enough)
        func share(_ progress: [String: Lessons.Progress]) -> Double {
            var random = Fixed()
            return Double((0 ..< 2000).filter { _ in Lessons.Run.weighted(items, trials: [], progress: progress, habits: ["key o"], using: &random).id == "key o" }.count) / 2000
        }
        #expect(abs(share([:]) - 0.4) < 0.05)
        #expect(share(["key o": known]) < 0.2)
    }

    /// Breaks when a letter typed too early, or what is typed on after a slip, is put down to a finger.
    @Test func onlyARealSlipAsksAboutTheFinger() {
        var random = Fixed()
        var run = Lessons.Run(items: [Lessons.Item(id: "word as", prompt: "as", keys: ["a", "s", "_"], word: "as")], progress: [:], at: 0, today: "d", eraseKey: "<")
        run.next(at: 0, using: &random)
        #expect(run.missing("a") == nil && run.missing("s") == nil && run.missing("<") == nil && run.missing("q") == "a")
        _ = run.press("q", at: 100)
        #expect(run.missing("s") == nil && run.missing("w") == nil)
    }

    /// Breaks when an older build's progress is thrown away for lacking a newer field.
    @Test func olderProgressIsKept() throws {
        let saved = try JSONDecoder().decode([String: Lessons.Progress].self, from: Data(#"{"key a":{"bestMs":400,"lastDay":"d"}}"#.utf8))
        #expect(saved["key a"]?.bestMs == 400 && saved["key a"]?.recent == [])
    }

    /// Breaks when a word counts as known though its light came on, because Backspace followed.
    @Test func backspaceDoesNotHideTheLight() {
        let word = Lessons.Item(id: "word as", prompt: "as", keys: ["1,0", "1,1"], word: "as")
        var random = Fixed()
        var run = Lessons.Run(items: [word], progress: [:], at: 0, today: "d", eraseKey: "erase")
        run.next(at: 0, using: &random)
        _ = run.press("erase", at: Lessons.coldGlowMs + 500)
        _ = run.press("1,0", at: Lessons.coldGlowMs + 700)
        _ = run.press("1,1", at: Lessons.coldGlowMs + 900)
        #expect(run.trials.last?.beforeGlow == false)
    }

    /// Runs one key through tries under the light that waits by its own time: each (answer in ms, slip first). Returns each try's wait.
    private func waits(_ tries: [(ms: Double, slip: Bool)], progress: [String: Lessons.Progress] = [:], word: String? = nil) -> (waits: [Double], progress: Lessons.Progress) {
        let keys = word.map { $0.map { "\($0)" } } ?? ["a"], item = Lessons.Item(id: "it", prompt: word ?? "a", keys: keys, word: word)
        var random = Fixed(), at = 0.0, waits: [Double] = []
        var run = Lessons.Run(items: [item], progress: progress, at: 0, today: "d", light: .own)
        for one in tries {
            run.next(at: at, using: &random)
            waits.append(run.glowAt - at)
            if one.slip { _ = run.press("no", at: at + 10) }
            for key in keys { at += one.ms; _ = run.press(key, at: at) }
        }
        return (waits, run.progress["it"]!)
    }

    /// Breaks when a new key is not shown twice, a slip not once, or the wait is not the key's own.
    @Test func theLightWaitsByTheKeysOwnTime() {
        #expect(waits([(1000, false), (1000, false), (1000, false), (900, true), (1000, false), (1000, false)]).waits == [0, 0, 1500, 1500, 0, 1500])
        // A farther key gets longer without being named.
        #expect(waits([(1600, false), (1600, false), (1600, false)]).waits.last == 2400)
        // A word is read, not shown: it never lights at once.
        #expect(waits([(400, false), (400, false), (400, false)], word: "abc").waits == [Lessons.ownUnknownMs, Lessons.ownUnknownMs, 1000])
    }

    /// Breaks when waiting for the light makes the next wait longer, or the wait leaves its limits.
    @Test func waitingForTheLightDoesNotEarnALongerWait() {
        let slow = waits([(1000, false), (1000, false)] + Array(repeating: (2600, false), count: 12))
        #expect(slow.waits.dropFirst(2).allSatisfy { $0 == 1500 })
        #expect(waits([(9000, false), (9000, false), (9000, false)]).waits.last == Lessons.ownRange.upperBound)
        #expect(waits([(200, false), (200, false), (200, false)]).waits.last == Lessons.ownRange.lowerBound)
    }

    /// Breaks when a key learned under the old rule is shown as new, or tries with the light on from the start count as knowing it.
    @Test func whatWasLearnedBeforeStaysLearned() {
        var known = Lessons.Progress()
        known.lastDay = "d"
        known.recent = [true, true, true]
        let after = waits([(900, false), (900, false)], progress: ["it": known])
        #expect(after.waits == [Lessons.ownUnknownMs, Lessons.ownUnknownMs])
        #expect(waits([(900, false), (900, false)]).progress.recent.isEmpty)
        #expect(Lessons.goingWell(waits(Array(repeating: (900, false), count: 5)).progress))
    }

    /// Breaks when a try that only showed the key counts for or against knowing it, so that "learned" is not three of four real answers.
    @Test func beingShownAKeyIsNotATry() {
        // Shown twice, one with a slip: nothing is known yet either way. The slip brings one more showing.
        #expect(waits([(900, false), (900, true), (900, false)]).progress.recent.isEmpty)
        // Two showings and two answers are not enough; a third is.
        #expect(!Lessons.goingWell(waits(Array(repeating: (900, false), count: 4)).progress))
        // A slip counts, the showing after it does not, and the next answer does.
        let slipped = waits(Array(repeating: (900, false), count: 5) + [(900, true), (900, false), (900, false)])
        #expect(slipped.waits.map { $0 == 0 } == [true, true, false, false, false, false, true, false])
        #expect(slipped.progress.recent == [true, true, false, true] && Lessons.goingWell(slipped.progress))
        // What was lit is left out of the accuracy as well.
        var shown = LessonGameTests.trial("practice", beforeGlow: false, wrong: ["x"])
        (shown.pressed, shown.taught) = (["a"], true)
        #expect(Lessons.accuracy([shown]) == nil)
    }

    /// Breaks when a label the keymap does not have is not left out.
    @Test func missingKeysAreLeftOut() {
        let stages = Lessons.stages { $0 == "a" ? "1,0" : nil }
        #expect(stages.map(\.name) == ["Home row"])
    }

    /// Breaks when the glow stops coming later after clean tries, or a wrong key does not bring it back to at once.
    @Test func theGlowComesLaterAsAnItemIsLearned() {
        #expect(Lessons.nextDelay(0, wrong: false) == Lessons.delayStepMs)
        #expect(Lessons.nextDelay(Lessons.delayMaxMs, wrong: false) == Lessons.delayMaxMs)
        #expect(Lessons.nextDelay(900, wrong: true) == 0)
    }

    /// Breaks when a day's practice alone makes a key count as learned, one forgotten overnight still does, or the next stage waits for the next day.
    @Test func learnedTakesARightFirstTryOfALaterDay() {
        let item = Lessons.Item(id: "key a", prompt: "a", keys: ["a"]), other = Lessons.Item(id: "key b", prompt: "b", keys: ["b"])
        func day(_ name: String, _ tries: [Double], from progress: [String: Lessons.Progress]) -> [String: Lessons.Progress] {
            var random = Fixed(), run = Lessons.Run(items: [item, other], progress: progress, at: 0, today: name, light: .own), at = 0.0, mine = 0
            run.next(at: at, using: &random)
            while mine < tries.count, let now = run.current {
                at += now.id == "key a" ? tries[mine] : 500
                if now.id == "key a" { mine += 1 }
                _ = run.press(now.keys[0], at: at)
                run.next(at: at, using: &random)
            }
            return run.progress
        }
        let first = day("1", Array(repeating: 900, count: 7), from: [:])
        #expect(Lessons.goingWell(first["key a"]) && !Lessons.learned(first["key a"]) && first["key a"]?.kept == nil)
        #expect(Lessons.openStages([Lessons.Stage(name: "1", items: [item]), Lessons.Stage(name: "2", items: [other])], progress: ["key a": first["key a"]!]) == 2)
        let kept = day("2", [900], from: first), forgotten = day("2", [4000], from: first)
        #expect(Lessons.learned(kept["key a"]))
        #expect(!Lessons.learned(forgotten["key a"]) && forgotten["key a"]?.kept == false)
        // Right again the day after.
        #expect(Lessons.learned(day("3", [900, 900], from: day("2", [4000, 900, 900], from: first))["key a"]))
    }

    /// Breaks when the first try of a day gets a glow before the cold-recall wait, or a learned item does not keep its
    /// delay on a later try the same day.
    @Test func theFirstTryOfADayIsCold() {
        let a = Lessons.Item(id: "key a", prompt: "A", keys: ["1,0"])
        var random = Fixed()
        var run = Lessons.Run(items: [a], progress: [:], at: 0, today: "2026-12-08")
        run.next(at: 0, using: &random)
        #expect(run.cold)
        #expect(!run.glowing(at: 2999))
        let pressed1 = run.press("1,0", at: 800)
        #expect(pressed1)
        #expect(run.trials.last?.beforeGlow == true)
        run.next(at: 1000, using: &random)
        #expect(!run.cold)
        #expect(!run.glowing(at: 999 + Lessons.delayStepMs) && run.glowing(at: 1000 + Lessons.delayStepMs))
    }

    /// Breaks when a wrong key does not light the target at once, or a word does not need its keys in order.
    @Test func aWrongKeyLightsTheTargetAndWordsGoInOrder() {
        let word = Lessons.Item(id: "word as", prompt: "as", keys: ["1,0", "1,1"])
        var random = Fixed()
        var run = Lessons.Run(items: [word], progress: [:], at: 0, today: "d")
        run.next(at: 0, using: &random)
        let pressed2 = run.press("1,1", at: 100)
        #expect(!pressed2)
        #expect(run.glowing(at: 100))
        let pressed3 = run.press("1,0", at: 200)
        #expect(!pressed3)
        let pressed4 = run.press("1,1", at: 300)
        #expect(pressed4)
        #expect(run.trials.last?.wrong == ["1,1"])
        #expect(run.progress["word as"]?.delayMs == 0)
    }

    /// Breaks when a set does not go warm-up, then each measured item once, then practice, and end at six minutes.
    @Test func aSetHasWarmUpMeasureAndPractice() {
        let items = ["1,0", "1,1", "1,2"].enumerated().map { Lessons.Item(id: "k\($0.offset)", prompt: "\($0.offset)", keys: [$0.element]) }
        var random = Fixed()
        var run = Lessons.Run(items: items, progress: [:], at: 0, today: "d")
        run.next(at: 0, using: &random)
        #expect(run.block == "warm-up")
        var measured: [String] = []
        for step in 0 ..< 3 {
            run.next(at: 61_000 + Double(step) * 1000, using: &random)
            measured.append(run.current!.id)
        }
        #expect(Set(measured) == ["k0", "k1", "k2"])
        run.next(at: 70_000, using: &random)
        #expect(run.block == "practice")
        run.next(at: 361_000, using: &random)
        #expect(run.done)
    }

    /// Breaks when the next stage opens before the current one is learned, or closes again after a slip.
    @Test func stagesOpenWhenTheCurrentOneIsLearned() {
        let stages = Lessons.stages(position: Self.position)
        #expect(Lessons.openStages(stages, progress: [:]) == 1)
        var progress: [String: Lessons.Progress] = [:]
        for item in stages[0].items {
            var p = Lessons.Progress()
            p.recent = [false, true, true, true]
            progress[item.id] = p
        }
        #expect(Lessons.openStages(stages, progress: progress) == 2)
        // A slip on an old key, once the next stage is begun, does not close that stage.
        progress[stages[1].items[0].id] = Lessons.Progress()
        progress[stages[0].items[0].id]?.recent = [true, false, true, false]
        #expect(Lessons.openStages(stages, progress: progress) == 2)
    }
}
