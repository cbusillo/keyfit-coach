@testable import KeyFitKit
import Testing

/// Breaks when a look at the keys is missed or counted twice, a stray point counts, or a lesson barely seen is said to have none.
struct LooksDownTests {
    private func times(_ parts: [(degrees: Double, looks: Int)]) -> Int? {
        var looks = LooksDown()
        for part in parts { for i in 0 ..< part.looks { looks.add(part.degrees + (i % 2 == 0 ? 1 : -1)) } }
        return looks.times
    }

    @Test func eachLookDownCountsOnce() {
        #expect(times([(9, 200)]) == 0)
        #expect(times([(9, 60), (20, 8), (9, 60), (28, 3), (9, 30)]) == 2)
        // Halfway up and down again is the same look.
        #expect(times([(9, 100), (20, 5), (13.5, 1), (20, 5), (9, 50)]) == 1)
        #expect(times([(9, 100), (30, 1), (9, 50)]) == 0)
        // Down for more than half of it, the screen is still the higher of the two.
        #expect(times([(9, 20), (22, 40), (9, 20), (22, 40), (9, 10)]) == 2)
        #expect(times([(9, 40), (20, 5)]) == nil)
    }
}
