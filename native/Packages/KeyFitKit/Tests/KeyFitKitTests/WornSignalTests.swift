import Foundation
@testable import KeyFitKit
import Testing

/// Breaks when a headset on a desk counts as worn, or a worn one is dropped while its wearer sits still.
struct WornSignalTests {
    /// Ten readings a second; `sway` in millimetres.
    private func run(_ signal: inout WornSignal, from start: Double, seconds: Double, sway: Double, drift: Double = 0) -> [Bool] {
        (0 ..< Int(seconds * 10)).map { n in
            let t = Double(n) / 10
            signal.add(ms: (start + t) * 1000, position: [sway / 1000 * sin(t * 1.3) + drift / 1000 * t, 1.2, 0], forward: [0, 0, -1])
            return signal.worn
        }
    }

    @Test func aStillHeadStaysWornAndADeskNeverStarts() {
        var head = WornSignal(), desk = WornSignal()
        #expect(run(&head, from: 0, seconds: 60, sway: 4).dropFirst(100).allSatisfy { $0 })
        #expect(!run(&desk, from: 0, seconds: 60, sway: 0.4, drift: 0.05).contains(true))
    }

    @Test func aKnockOnTheDeskDoesNotStartIt() {
        var desk = WornSignal()
        for (n, x) in [0, 0, 0.003, 0, 0, 0, 0].enumerated() { desk.add(ms: Double(n) * 100, position: [x, 1, 0], forward: [0, 0, -1]) }
        #expect(!desk.worn)
    }

    @Test func takenOffItEndsAndPutOnItStartsAgain() {
        var signal = WornSignal()
        _ = run(&signal, from: 0, seconds: 20, sway: 4)
        #expect(run(&signal, from: 20, seconds: 15, sway: 0).last == false)
        #expect(run(&signal, from: 35, seconds: 10, sway: 4).last == true)
    }

    @Test func withNoPositionItIsNotWorn() {
        var signal = WornSignal()
        _ = run(&signal, from: 0, seconds: 20, sway: 4)
        for n in 0 ..< 120 { signal.add(ms: 20_000 + Double(n) * 100, position: nil, forward: nil) }
        #expect(!signal.worn)
    }
}
