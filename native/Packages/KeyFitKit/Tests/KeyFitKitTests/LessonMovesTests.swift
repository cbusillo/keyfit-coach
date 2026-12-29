import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when practice repeats a whole word that is missed instead of the move in it, or takes a missed key for a missed move.
struct LessonMovesTests {
    private let items = Lessons.stages(position: LessonsTests.position).prefix(4).flatMap(\.items)

    private func item(_ id: String) -> Lessons.Item { items.first { $0.id == id }! }

    private func trial(_ id: String, missedAt: Int? = nil, ms: Double = 1000) -> Lessons.Trial {
        let keys = item(id).keys
        return Lessons.Trial(item: id, shownMacMs: 0, doneMacMs: ms, ms: ms, beforeGlow: missedAt == nil, wrong: missedAt == nil ? [] : ["9,9"], cold: false, block: "practice",
                             pressed: keys, missed: missedAt.map { [keys[$0]] } ?? [], missedAt: missedAt.map { [$0] } ?? [])
    }

    private var said: [Lessons.Trial] { Array(repeating: trial("word said", missedAt: 2), count: 4) + Array(repeating: trial("word said"), count: 4) }

    @Test func aLetterRightAloneAndMissedInAWordIsAMove() {
        let focus = Lessons.focus(said + Array(repeating: trial("key i"), count: 5), items: items)
        #expect(focus == Lessons.Focus(moves: [Lessons.Move(word: "said", at: 2, missed: 4, seen: 8)]))
        #expect(focus.moves[0].pair == "ai")
        // Missed alone just as often, it is the key that is not known.
        let both = Lessons.focus(said + [trial("key i", missedAt: 0), trial("key i", missedAt: 0), trial("key i"), trial("key i")], items: items)
        #expect(both == Lessons.Focus(keys: ["key i"]))
        // Two slips may be chance.
        #expect(Lessons.focus(Array(said.dropFirst(2)), items: items).moves.isEmpty)
    }

    /// The same letter twice in a word: which of the two was missed is kept, not guessed.
    @Test func theSecondOfTwoIsTold() {
        let focus = Lessons.focus(Array(repeating: trial("word people", missedAt: 3), count: 3), items: items)
        #expect(focus.moves.map(\.pair) == ["op"])
    }

    @Test func aSlowLetterIsAskedAloneMoreOften() {
        let focus = Lessons.focus(["key u", "key e", "key r"].flatMap { id in Array(repeating: trial(id, ms: id == "key u" ? 1500 : 1000), count: 4) }, items: items)
        #expect(focus == Lessons.Focus(keys: ["key u"]))
    }

    @Test func aMoveIsAskedInPiecesThatGrow() {
        var ladder = Lessons.Ladder(Lessons.Move(word: "said", at: 2, missed: 4, seen: 8), items: items)!
        var asked: [String] = []
        while let item = ladder.current {
            asked.append(item.prompt)
            ladder.done(clean: true)
        }
        #expect(asked.prefix(6) == ["ai", "ai", "ai", "aid", "aid", "said"] && asked.count { $0 == "said" } == 2)
        let others = Set(asked).subtracting(["ai", "aid", "said"])
        #expect(others.count == 2 && others.allSatisfy { $0.contains("ai") })
        // Only a word is ended with Space.
        #expect(ladder.pieces.map { $0.keys.count - $0.prompt.count } == [0, 0, 1, 1, 1])
    }

    @Test func aSlipGoesBackAPieceAndNeverRoundAndRound() {
        var ladder = Lessons.Ladder(Lessons.Move(word: "said", at: 2, missed: 4, seen: 8), items: items)!
        for _ in 0 ..< 5 { ladder.done(clean: true) }
        #expect(ladder.current?.prompt == "said")
        ladder.done(clean: false)
        #expect(ladder.current?.prompt == "aid")
        ladder.done(clean: false)
        #expect(ladder.current?.prompt == "ai")
        var asked: [String] = []
        while let item = ladder.current, asked.count < 100 {
            asked.append(item.prompt)
            ladder.done(clean: item.prompt != "said")
        }
        #expect(asked.count < 20 && asked.count { $0 == "said" } < 3)
    }

    /// In a set: the pieces come with other things between them, the word itself only through them, and the measured block is as it was.
    @Test func practiceMixesPiecesWithTheRest() {
        var random = LessonsTests.Fixed()
        var run = Lessons.Run(items: items, progress: [:], at: 0, today: "d", focus: Lessons.Focus(moves: [Lessons.Move(word: "said", at: 2, missed: 4, seen: 8)], keys: ["key u"]))
        var at = 0.0
        run.next(at: at, using: &random)
        while let item = run.current {
            for key in item.keys { at += 400; _ = run.press(key, at: at) }
            run.next(at: at, using: &random)
        }
        let practice = run.trials.filter { $0.block == "practice" }.map(\.item)
        #expect(run.trials.filter { $0.block != "practice" }.allSatisfy { id in items.contains { $0.id == id.item } })
        #expect(practice.count { $0 == "piece ai" } == 4 && practice.count { $0 == "word said" } == 2 && practice.count { $0 == "key u" } >= Lessons.Run.singleTries)
        #expect(!zip(practice, practice.dropFirst()).contains { $0 == $1 })
        #expect(practice.allSatisfy { run.item($0) != nil })
    }

    /// `wanted` tries of a letter, of which `slips` hit another one.
    private func mixed(_ letter: String, for other: String, _ slips: Int, of wanted: Int) -> [Lessons.Trial] {
        (0 ..< wanted).map { i in
            var one = trial("key \(letter)", missedAt: i < slips ? 0 : nil)
            if i < slips { one.wrong = item("key \(other)").keys }
            return one
        }
    }

    /// Breaks when two keys taken for each other are practised as a missed move or a slow key, or a few chance slips are taken for that.
    @Test func twoKeysTakenForEachOtherAreAMixUp() {
        var slips = said
        for i in slips.indices where !slips[i].wrong.isEmpty { slips[i].wrong = item("key o").keys }
        let focus = Lessons.focus(slips + Array(repeating: trial("key i"), count: 6) + mixed("o", for: "i", 2, of: 12), items: items)
        #expect(focus.mixup == Lessons.Mixup(letters: ["i", "o"], piece: "ai", word: "said") && focus.moves.isEmpty && focus.keys.isEmpty)
        #expect(Lessons.focus(mixed("i", for: "o", 2, of: 12) + mixed("o", for: "i", 2, of: 12), items: items).mixup == nil)
        // Often, but seldom for how much it is typed.
        #expect(Lessons.focus(mixed("i", for: "o", 6, of: 60), items: items).mixup == nil)
        // Another hand's key, or one next to it: whichever was hit.
        #expect(Lessons.focus(mixed("r", for: "t", 5, of: 20), items: items).mixup?.letters == ["r", "t"])
    }

    /// Breaks when only the worst pair is practised while others are missed as often, or what is hit for them is drilled for that.
    @Test func lettersMissedTogetherArePractisedTogether() throws {
        let tries = mixed("r", for: "t", 6, of: 20) + mixed("e", for: "r", 5, of: 22) + mixed("w", for: "e", 3, of: 14) + mixed("u", for: "y", 2, of: 30)
        let mixup = try #require(Lessons.focus([], items: items, lately: tries).mixup)
        #expect(Set(mixup.letters) == ["r", "e", "w"])
        let deck = Lessons.deck(mixup, items: items)
        for letter in mixup.letters { #expect(deck.count { $0.prompt == letter } == 6) }
    }

    /// Breaks when which of the two comes next can be guessed, the same word comes over and over, or their time is held against them.
    @Test func aMixUpCannotBeGuessed() {
        var random = LessonsTests.Fixed()
        let mixup = Lessons.Mixup(letters: ["i", "o"], piece: "ai", word: "said")
        var run = Lessons.Run(items: items, progress: [:], at: 0, today: "d", light: .own, focus: Lessons.Focus(mixup: mixup)), at = 0.0
        run.next(at: at, using: &random)
        while let item = run.current {
            for key in item.keys { at += 400; _ = run.press(key, at: at) }
            run.next(at: at, using: &random)
        }
        let practice = run.trials.filter { $0.block == "practice" }, deck = practice.filter { $0.unhurried == true }, letters = deck.map(\.item).filter { $0 == "key i" || $0 == "key o" }
        #expect(letters.count == 18 && letters.count { $0 == "key i" } == 9)
        // Of the times one follows the other or itself, neither is the rule.
        let turns = zip(letters, letters.dropFirst()).count { $0 != $1 }
        #expect((4 ... 13).contains(turns), "\(turns)")
        let gaps = zip(practice.indices.filter { practice[$0].unhurried == true }, practice.indices.filter { practice[$0].unhurried == true }.dropFirst()).map { $1 - $0 }
        #expect(Set(gaps).count > 2)
        let words = Dictionary(grouping: deck.filter { $0.item.hasPrefix("word ") }, by: \.item).mapValues(\.count)
        #expect(words.count >= 16 && words["word said"] == 2 && words.filter { $0.key != "word said" }.allSatisfy { $0.value == 1 })
        #expect(practice.count { $0.item == "word said" || $0.item == "piece ai" } == 5)
        #expect(!zip(practice, practice.dropFirst()).contains { $0.item == $1.item })
        // Never lit from the start, and in no measure of speed.
        #expect(deck.allSatisfy { $0.taught == false && $0.waitMs == Lessons.coldGlowMs } && run.progress["word said"]?.bestMs == nil)
        #expect(Lessons.wordsPerMinute(deck) == nil && deck.allSatisfy { run.item($0.item) != nil })
    }
}
