@testable import KeyFitKit
import Testing

/// Breaks when an arrow key counts without Space held, one set gets more or easier tries than another, or arrows are moved without clear evidence.
struct ArrowTestTests {
    private let choices = [ArrowTest.Choice(name: "now", keys: ["h", "j", "k", "l"]), ArrowTest.Choice(name: "slid", keys: ["j", "k", "l", ";"]),
                           ArrowTest.Choice(name: "shaped", keys: ["j", "k", "i", "l"])]

    private func start() -> ArrowTest.Run {
        var random = SystemRandomNumberGenerator()
        return ArrowTest.Run(choices: choices, home: "j", hold: "space", using: &random)
    }

    /// A whole run, Space held throughout, each key taking `ms(choice, key)`.
    private func verdict(_ ms: (Int, String) -> Double, slip: (Int) -> Bool = { _ in false }) -> ArrowTest.Verdict {
        var run = start(), at = 0.0
        _ = run.key("space", pressed: true, at: at)
        while let now = run.current {
            at += 100
            for pressed in [true, false] { _ = run.key("j", pressed: pressed, at: at) }
            for key in now.keys {
                #expect(run.lit == [key])
                if slip(now.choice) { for pressed in [true, false] { _ = run.key("other", pressed: pressed, at: at) } }
                at += ms(now.choice, key)
                let press = run.key(key, pressed: true, at: at)
                #expect(press?.key == key)
                _ = run.key(key, pressed: false, at: at)
            }
        }
        return ArrowTest.verdict(run.presses, choices: 3)!
    }

    @Test func spaceMustBeHeldAndEachRowStartsFromHome() throws {
        var run = start()
        let key = try #require(run.current).keys[0]
        #expect(Set(run.lit) == ["j", "space"])
        for pressed in [true, false] { _ = run.key("j", pressed: pressed, at: 0) }
        #expect(Set(run.lit) == ["j", "space"])
        _ = run.key("space", pressed: true, at: 1)
        #expect(run.lit == ["j"])
        for pressed in [true, false] { _ = run.key("j", pressed: pressed, at: 2) }
        #expect(run.lit == [key])
        // Space let go: it lights again, and the key is no slip without it.
        _ = run.key("space", pressed: false, at: 3)
        #expect(run.lit == [key, "space"])
        let early = run.key(key, pressed: true, at: 4)
        #expect(early == nil && run.slipped == nil)
        _ = run.key(key, pressed: false, at: 5)
        _ = run.key("space", pressed: true, at: 6)
        let wrong = run.key("wrong", pressed: true, at: 7)
        #expect(wrong == nil && run.slipped == "wrong")
        let right = run.key(key, pressed: true, at: 12)
        let press = try #require(right)
        #expect(press.ms == 10 && press.slips == 1 && press.from == "j")
    }

    @Test func everySetAndKeyGetsTheSame() {
        for _ in 0 ..< 20 {
            let plan = start().plan.filter(\.counts)
            for (i, choice) in choices.enumerated() {
                let keys = plan.filter { $0.choice == i }.flatMap(\.keys)
                #expect(keys.count == 24 && choice.keys.allSatisfy { key in keys.filter { $0 == key }.count == 6 })
            }
            #expect(start().plan.allSatisfy { row in row.keys[0] != "j" && zip(row.keys, row.keys.dropFirst()).allSatisfy { $0 != $1 } })
        }
    }

    @Test func onlyAClearWinnerMoves() {
        #expect(verdict { choice, _ in choice == 2 ? 600 : 900 }.winner == 2)
        #expect(verdict { choice, _ in choice == 0 ? 600 : 900 }.winner == nil)
        var i = 0
        #expect(verdict { _, _ in i += 1; return Double(600 + i * 37 % 90) }.winner == nil)
        // Quicker, but with more wrong keys.
        #expect(verdict({ choice, _ in choice == 2 ? 600 : 900 }, slip: { $0 == 2 }).winner == nil)
    }

    /// Breaks when the one hard key of a set disappears in its average, or the shared keys hide what sets them apart.
    @Test func theHardKeyIsNamed() {
        let found = verdict { _, key in key == ";" ? 2000 : 700 }
        #expect(found.worst[1] == ";" && found.worstMs[1] == 2000 && found.ms[1] == 700)
        #expect(found.line(choices, name: { $0 }).contains("Keys only one set has: h 0.70, ; 2.00, i 0.70"))
    }
}
