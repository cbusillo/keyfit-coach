import KeyFitKit
import Testing

/// Breaks when the keyboard could be asked for more light than its USB half can power (the December 6 blinking), or
/// when ordinary use gets dimmed for no reason.
@Test func lightStaysWithinTheBudget() {
    let everything = Dictionary(uniqueKeysWithValues: (0 ..< 98).map { ($0, (red: UInt8(40), green: UInt8(40), blue: UInt8(40))) })
    let capped = LEDBudget.capped(everything)
    let sum = capped.values.reduce(0) { $0 + Int($1.red) + Int($1.green) + Int($1.blue) }
    #expect(sum <= LEDBudget.total)
    #expect(capped.values.allSatisfy { $0.red > 0 })

    let target: [Int: (red: UInt8, green: UInt8, blue: UInt8)] = [5: (60, 25, 0), 9: (0, 60, 0)]
    #expect(LEDBudget.capped(target).mapValues { [$0.red, $0.green, $0.blue] } == target.mapValues { [$0.red, $0.green, $0.blue] })
}
