@testable import KeyFitKit
import Testing

struct GettingReadyTests {
    private let on = GettingReady.State(connected: true), locked = GettingReady.State(connected: false, locked: true)
    private let away = GettingReady.State(connected: false, locked: nil), behind = GettingReady.State(connected: false, locked: false)

    /// Breaks when a lesson waits for something it can do without, or does not open an app it could use.
    @Test func whatOnlyHelpsNeverBlocks() {
        #expect(GettingReady.next(.lesson, states: [.keyboard: on, .headset: away, .phone: locked], opened: []) == .init(open: [], ask: nil, ready: true))
        let step = GettingReady.next(.lesson, states: [.keyboard: on, .headset: behind, .phone: behind], opened: [])
        #expect(step.ready && step.open == [.headset, .phone])
        #expect(GettingReady.next(.logiTest, states: [.phone: behind], opened: []) == .init(open: [], ask: nil, ready: true))
    }

    /// Breaks when an app is opened again and again, or the person is not told what is left for them.
    @Test func anAppIsOpenedOnceThenAskedFor() {
        var step = GettingReady.next(.wristCheck, states: [.keyboard: on, .headset: on, .phone: behind], opened: [])
        #expect(step.open == [.phone] && !step.ready)
        step = GettingReady.next(.wristCheck, states: [.keyboard: on, .headset: on, .phone: behind], opened: [.phone])
        #expect(step.open.isEmpty && step.ask == "Open KeyFit Camera on the iPhone." && !step.ready)
    }

    /// Breaks when more than one thing is asked for at once, or the wrong one.
    @Test func oneThingIsAskedForAtATime() {
        #expect(GettingReady.next(.wristCheck, states: [.keyboard: on, .headset: away, .phone: locked], opened: []).ask == "Put on the headset.")
        #expect(GettingReady.next(.wristCheck, states: [.keyboard: on, .headset: on, .phone: locked], opened: []).ask == "Unlock the iPhone.")
        #expect(GettingReady.next(.lesson, states: [:], opened: []).ask == "Plug in the keyboard.")
        #expect(GettingReady.next(.wristCheck, states: [.keyboard: on, .headset: on, .phone: on], opened: []) == .init(open: [], ask: nil, ready: true))
    }
}
