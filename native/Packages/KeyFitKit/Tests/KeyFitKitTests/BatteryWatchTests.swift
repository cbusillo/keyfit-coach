@testable import KeyFitKit
import Testing

/// Breaks when a battery that will not last goes unmentioned, or one that is fine is mentioned.
struct BatteryWatchTests {
    private func watch(_ readings: [(minute: Double, percent: Double, state: String)]) -> BatteryWatch {
        var watch = BatteryWatch()
        for r in readings { watch.add(percent: r.percent, state: r.state, ms: r.minute * 60_000) }
        return watch
    }

    @Test func lowAndUnpluggedIsSaidAtOnce() {
        #expect(watch([(0, 10, "unplugged")]).warning("iPad")?.contains("10%") == true)
        #expect(watch([(0, 60, "unplugged")]).warning("iPad") == nil)
    }

    @Test func onAChargerItIsSaidOnlyWhenNothingIsGained() {
        #expect(watch([(0, 5, "charging"), (1, 5, "charging")]).warning("iPhone") == nil)
        #expect(watch([(0, 5, "charging"), (2, 5, "charging"), (4, 5, "charging")]).warning("iPhone") != nil)
        #expect(watch([(0, 5, "charging"), (2, 6, "charging"), (4, 7, "charging")]).warning("iPhone") == nil)
        #expect(watch([(0, 5, "charging"), (4, 5, "charging"), (5, 6, "charging")]).warning("iPhone") == nil)
        #expect(watch([(0, 14, "charging"), (4, 10, "charging"), (5, 11, "charging"), (6, 12, "charging")]).warning("iPhone") == nil)
    }
}
