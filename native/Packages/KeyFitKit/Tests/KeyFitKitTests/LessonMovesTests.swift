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
}
