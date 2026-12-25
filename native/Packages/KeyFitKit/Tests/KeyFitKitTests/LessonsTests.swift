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

    /// Breaks when a letter is never taught, or a word or fix asks for a key no earlier stage taught.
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

    /// Breaks when a fix does not erase exactly the wrong letters and type the rest of the word.
    @Test func aFixErasesTheWrongLettersOnly() throws {
        let fix = try #require(Lessons.stages { $0 }.flatMap(\.items).first { $0.id == "fix had" })
        #expect(fix.isFix && fix.keys == ["Bksp", "Bksp", "a", "d", "Space"])
    }

    /// Breaks when a fix or word does not show the letters to erase, then the one to type next.
    @Test func aFixShowsEachStep() throws {
        let items = Lessons.stages { $0 }.flatMap(\.items)
        let fix = try #require(items.first { $0.id == "fix had" })
        func shown(_ item: Lessons.Item, _ typed: Int) -> String {
            item.pieces(typed: typed).map { $0.state == .wrong ? "-\($0.text)" : $0.state == .next ? "[\($0.text)]" : $0.text }.joined()
        }
        #expect((0 ..< fix.keys.count).map { shown(fix, $0) } == ["h-sd", "h-s", "h[a]d␣", "ha[d]␣", "had[␣]"])
        #expect(fix.step(typed: 0).contains("2 times") && fix.step(typed: 1).contains("once") && fix.step(typed: 4).contains("Space"))
        let word = try #require(items.first { $0.id == "word ask" })
        #expect((0 ..< word.keys.count).map { shown(word, $0) } == ["[a]sk␣", "a[s]k␣", "as[k]␣", "ask[␣]"])
        #expect(shown(try #require(items.first { $0.id == "key a" }), 0) == "A")
        #expect(shown(try #require(items.first { $0.id == "key Space" }), 0) == "[ Space ]")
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
        #expect(Lessons.learned(run.progress["key a"]))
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
