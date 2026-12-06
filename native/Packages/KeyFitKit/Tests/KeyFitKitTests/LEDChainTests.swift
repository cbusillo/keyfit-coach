@testable import KeyFitKit
import Testing

/// Breaks when the chain's layout is guessed from too few presses, or solved wrongly, which would light the wrong keys.
@Test func aFewPressesPinTheChainDown() throws {
    let truth = LEDChain.Layout(startRow: 6, startCol: 0, rowStep: -1, colStep: 1, serpentine: true)
    // Presses on the probe LEDs that sit under keys; index 6 here is a folded pumpkin with no key.
    var found: [Int: (row: Int, col: Int)] = [:]
    for index in LEDChain.probes where index != 6 { found[index] = truth.position(of: index) }
    let solved = try #require(LEDChain.solve(found))
    #expect(solved == truth)
    #expect(solved.position(of: 48) == truth.position(of: 48))
    // One press alone fits many layouts: refused, not guessed.
    #expect(LEDChain.solve([0: truth.position(of: 0)]) == nil)
}
