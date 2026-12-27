@testable import KeyFitKit
import Testing

/// Breaks when a camera mounted the other way round goes unnoticed, or the picture is turned for a hand in the lap or one reaching past.
struct ViewTurnTests {
    /// A hand from its wrist, its middle knuckle this far across and down.
    private func hand(_ x: Double, _ y: Double, to dx: Double, _ dy: Double) -> [[Double]] {
        var points = [[Double]](repeating: [x, y], count: 21)
        points[9] = [x + dx, y + dy]
        return points
    }

    /// How long until it is certain, over ten seconds of looks thirty a second.
    private func turns(_ hands: @escaping (Double) -> [[[Double]]]) -> Double? {
        var turn = ViewTurn()
        return stride(from: 0.0, to: 10_000, by: 33).first { turn.add(hands($0), aspect: 4.0 / 3, ms: $0) }
    }

    @Test func handsFromTheTopTurnIt() throws {
        // As in the pictures of December 27, with the phone mounted the other way round.
        let both = [hand(0.17, 0.32, to: 0.02, 0.2), hand(0.90, 0.31, to: -0.03, 0.2)]
        #expect(try #require(turns { _ in both }) < 2000)
        #expect(try #require(turns { _ in [both[0]] }) > 3900)
        #expect(turns { _ in both.map { $0.map { [1 - $0[0], 1 - $0[1]] } } } == nil)
    }

    @Test func nothingElseDoes() {
        // Hands folded in the lap, pointing at each other and a little down; one down and one up; and a hand that reaches past now and then.
        #expect(turns { _ in [hand(0.35, 0.8, to: 0.15, 0.1), hand(0.63, 0.8, to: -0.15, 0.1)] } == nil)
        #expect(turns { _ in [hand(0.2, 0.3, to: 0, 0.2), hand(0.8, 0.8, to: 0, -0.2)] } == nil)
        #expect(turns { ms in ms.truncatingRemainder(dividingBy: 3000) < 1200 ? [hand(0.5, 0.1, to: 0, 0.2)] : [] } == nil)
    }
}
