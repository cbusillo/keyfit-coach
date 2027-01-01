import Foundation
@testable import KeyFitKit
import Testing

struct RoomViewTests {
    /// A made-up room of random shelves, seen from a camera `down` rows higher.
    private func room(_ seed: Int, down: Int = 0, tilt: Double? = 5, standing: Bool? = nil, noise: Int = 0) -> RoomView {
        func edge(_ x: Int, _ y: Int, _ seed: Int) -> Int {
            var mixed = UInt64(bitPattern: Int64(x / 5 * 73_856_093 ^ (y + 40) / 4 * 19_349_663 ^ (seed + 1) * 83_492_791)) &* 0x9E37_79B9_7F4A_7C15
            mixed ^= mixed >> 29
            return Int(mixed % 251)
        }
        return RoomView(edges: Data((0 ..< RoomView.down).flatMap { y in (0 ..< RoomView.across).map { x in UInt8(min(255, edge(x, y - down, seed) * (100 - noise) / 100 + edge(x * 5, y * 4, seed + 9) * noise / 100)) } }), tilt: tilt, standing: standing)
    }

    private func told(_ looks: [RoomView], by kept: [RoomView]) -> Bool? {
        var tally = RoomView.Tally(kept: kept)
        looks.forEach { tally.add($0) }
        return tally.isStanding
    }

    /// Breaks when raising the desk goes unnoticed, or a lesson is told from too little.
    @Test func aRaisedDeskMovesTheRoomDown() {
        let kept = [room(1, standing: false)]
        #expect(told(Array(repeating: room(1, down: 10, noise: 20), count: 5), by: kept) == true)
        #expect(told(Array(repeating: room(1, down: 1, noise: 20), count: 5), by: kept) == false)
        #expect(told(Array(repeating: room(1, down: 10), count: 4), by: kept) == nil)
        #expect(told(Array(repeating: room(1), count: 5), by: [room(1, down: 10, standing: true)]) == false)
    }

    /// Breaks when another room, or a camera tipped anew, gives an answer all the same.
    @Test func whatCannotBeComparedIsNotTold() {
        let kept = [room(1, standing: false)]
        #expect(told(Array(repeating: room(2), count: 5), by: kept) == nil)
        #expect(told(Array(repeating: room(1, down: 10, tilt: 8), count: 5), by: kept) == nil)
        #expect(told(Array(repeating: room(1), count: 5), by: []) == nil)
    }

    @Test func theNewestViewsOfEachPositionAreKept() {
        var kept: [RoomView] = [room(0, standing: true)]
        for seed in 1 ... 6 { kept = RoomView.keeping(kept, room(seed, standing: false)) }
        #expect(kept.count { $0.standing == true } == 1 && kept.filter { $0.standing == false } == (3 ... 6).map { room($0, standing: false) })
    }

    private func speed(_ hours: Double, standing: Bool?, sentences: Double? = nil, wpm: Double = 30) -> Lessons.Speed {
        var speed = Lessons.Speed(session: nil, endedMs: (1_798_400_000 + hours * 3600) * 1000, wpm: wpm, accuracy: 0.9)
        (speed.standing, speed.sentences) = (standing, sentences)
        return speed
    }

    /// Breaks when single words are set beside sentences, or standing beside sitting.
    @Test func onlyLikeStandsBesideLike() {
        let speeds = [speed(0, standing: nil), speed(1, standing: true, wpm: 42), speed(2, standing: nil, sentences: 0.9), speed(3, standing: true, sentences: 0.9), speed(4, standing: false, sentences: 0.9)]
        let result = Lessons.result([], speeds: speeds, goal: nil, newBests: [], newlyLearned: [], levelUp: nil, prompt: { $0 })
        #expect(result.speeds == [speeds[2], speeds[4]])
    }

    /// Breaks when the graph joins easy sentences and ordinary ones, or begins again without a word.
    @Test func ordinarySentencesBeginANewGraph() {
        var speeds = [speed(0, standing: nil, sentences: 0.98, wpm: 40)]
        for hour in 1 ... 4 { var one = speed(Double(hour), standing: nil, sentences: 0.9, wpm: 24); one.everyday = true; speeds.append(one) }
        func result(_ count: Int) -> Lessons.Result { Lessons.result([], speeds: Array(speeds.prefix(count)), goal: nil, newBests: [], newlyLearned: [], levelUp: nil, prompt: { $0 }) }
        #expect(result(2).speeds.map(\.wpm) == [24] && result(2).newLine != nil && result(4).newLine != nil && result(5).newLine == nil && result(1).newLine == nil)
        func typed(_ text: String) -> Lessons.Trial { .init(item: "sentence \(text)", shownMacMs: 0, doneMacMs: 1, ms: 1, beforeGlow: true, wrong: [], cold: false, block: "sentences") }
        #expect(Lessons.everyday([typed(Lessons.everydaySentences[0])]) == true && Lessons.everyday([typed(Lessons.firstRowsSentences[0])]) == false && Lessons.everyday([]) == nil)
    }

    /// Breaks when it is said after every lesson, or without knowing the position.
    @Test func theOtherPositionIsSuggestedAfterThreeInARow() {
        func said(_ standing: [Bool?]) -> String? { Lessons.otherPosition(standing.enumerated().map { speed(Double($0.offset) / 2, standing: $0.element) }) }
        #expect(said([false, false]) == nil && said([false, false, false]) == "Try the next one standing" && said([false, false, false, false]) == nil)
        #expect(said([false, true, true, true]) == "Try the next one sitting" && said([false, false, nil]) == nil && said([false, nil, false, false]) == nil)
    }
}
