@testable import KeyFitKit
import Testing

/// Breaks when a drill can be ended by accident, when a tap of Esc stops being an answer, or when holding Esc no longer ends it.
struct HoldToStopTests {
    private func press(_ key: String, _ at: Double) -> HoldToStop.Event { .init(key: key, pressed: true, at: at) }
    private func release(_ key: String, _ at: Double) -> HoldToStop.Event { .init(key: key, pressed: false, at: at) }

    @Test func heldAloneItEndsAndIsNoAnswer() {
        var hold = HoldToStop()
        let esc = press("esc", 100)
        let got1 = hold.key(esc, isWayOut: true)
        #expect(got1.isEmpty)
        let got2 = hold.ends(esc)
        #expect(got2)
        let got3 = hold.key(release("esc", 2200), isWayOut: true)
        #expect(got3 == [release("esc", 2200)])
    }

    @Test func aTapIsAnAnswerAtTheTimeItWasPressed() {
        var hold = HoldToStop()
        let esc = press("esc", 100)
        _ = hold.key(esc, isWayOut: true)
        let got4 = hold.key(release("esc", 180), isWayOut: true)
        #expect(got4 == [esc, release("esc", 180)])
        let got5 = hold.ends(esc)
        #expect(!got5)
    }

    @Test func anotherKeyMakesItTypingInTheOrderPressed() {
        var hold = HoldToStop()
        let esc = press("esc", 100)
        _ = hold.key(esc, isWayOut: true)
        let got6 = hold.key(press("q", 150), isWayOut: false)
        #expect(got6 == [esc, press("q", 150)])
        let got7 = hold.ends(esc)
        #expect(!got7)
    }

    @Test func aHandRestingOnOtherKeysDoesNotEndIt() {
        var hold = HoldToStop()
        _ = hold.key(press("a", 0), isWayOut: false)
        let esc = press("esc", 100)
        let got8 = hold.key(esc, isWayOut: true)
        #expect(got8 == [esc])
        let got9 = hold.ends(esc)
        #expect(!got9)
    }

    @Test func anEarlierTapDoesNotShortenALaterHold() {
        var hold = HoldToStop()
        let first = press("esc", 100)
        _ = hold.key(first, isWayOut: true)
        _ = hold.key(release("esc", 180), isWayOut: true)
        let second = press("esc", 1900)
        _ = hold.key(second, isWayOut: true)
        let got10 = hold.ends(first)
        #expect(!got10)
        let got11 = hold.ends(second)
        #expect(got11)
    }
}
