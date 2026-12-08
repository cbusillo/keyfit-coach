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
        let all = Array(Lessons.homeRow + Lessons.topRow + Lessons.bottomRow).map(String.init) + Lessons.typingKeys
        return all.firstIndex(of: label).map { "1,\($0)" }
    }

    /// Breaks when the stages stop going home row, top row, bottom row, thumbs, then words.
    @Test func stagesGoFromTheHomeRowToWords() {
        let stages = Lessons.stages(position: Self.position)
        #expect(stages.map(\.name) == ["Home row", "Top letter row", "Bottom letter row", "Thumb keys", "Short words"])
        #expect(stages[0].items.map(\.prompt) == ["A", "S", "D", "F", "J", "K", "L", ";"])
        #expect(stages[4].items.first?.keys.count == 2)
    }

    /// Breaks when a label the keymap does not have is not left out.
    @Test func missingKeysAreLeftOut() {
        let stages = Lessons.stages { $0 == "a" ? "1,0" : nil }
        #expect(stages.map(\.name) == ["Home row"])
    }

    /// Breaks when the glow stops coming later after clean tries, or a wrong key does not bring it back to at once.
    @Test func theGlowComesLaterAsAnItemIsLearned() {
        #expect(Lessons.nextDelay(0, beforeGlow: true, wrong: false) == 150)
        #expect(Lessons.nextDelay(1450, beforeGlow: true, wrong: false) == 1500)
        #expect(Lessons.nextDelay(900, beforeGlow: false, wrong: false) == 900)
        #expect(Lessons.nextDelay(900, beforeGlow: true, wrong: true) == 0)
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
        #expect(run.glowing(at: 1150))  // 150 ms delay after one clean try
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

    /// Breaks when a set does not go warm-up, then the measured block in order, then practice, and end at six minutes.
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
        #expect(measured == ["k0", "k1", "k2"])
        run.next(at: 70_000, using: &random)
        #expect(run.block == "practice")
        run.next(at: 361_000, using: &random)
        #expect(run.done)
    }

    /// Breaks when the next stage opens before the current one is learned.
    @Test func stagesOpenWhenTheCurrentOneIsLearned() {
        let stages = Lessons.stages(position: Self.position)
        #expect(Lessons.openStages(stages, progress: [:]) == 1)
        var progress: [String: Lessons.Progress] = [:]
        for item in stages[0].items {
            var p = Lessons.Progress()
            p.tries = 4
            p.beforeGlow = 3
            progress[item.id] = p
        }
        #expect(Lessons.openStages(stages, progress: progress) == 2)
    }
}
