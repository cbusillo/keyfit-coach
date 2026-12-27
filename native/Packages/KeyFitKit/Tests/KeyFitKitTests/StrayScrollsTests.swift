import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when a meant scroll counts against the left ball, or one in the middle of typing does not.
struct StrayScrollsTests {
    @Test func onlyAScrollBetweenTwoCloseKeysIsStray() {
        var typing = StrayScrolls()
        typing.pressed(ms: 0); typing.scrolled(ms: 300); typing.scrolled(ms: 400); typing.pressed(ms: 700)
        #expect(typing.rolls == 1 && typing.strays == 1)
        var reading = StrayScrolls()
        reading.pressed(ms: 0); reading.scrolled(ms: 5000); reading.scrolled(ms: 5200); reading.pressed(ms: 5400)
        reading.scrolled(ms: 5900); reading.pressed(ms: 60_000)
        #expect(reading.rolls == 2 && reading.strays == 0)
    }

    @Test func countsAreKeptWithoutWhatWasGoingOn() throws {
        var counts = StrayScrolls()
        counts.pressed(ms: 0); counts.scrolled(ms: 300); counts.pressed(ms: 700)
        #expect(try JSONDecoder().decode(StrayScrolls.self, from: JSONEncoder().encode(counts)) == counts)
    }
}
