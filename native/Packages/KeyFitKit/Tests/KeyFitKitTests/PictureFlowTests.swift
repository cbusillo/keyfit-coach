@testable import KeyFitKit
import Testing

struct PictureFlowTests {
    /// A link that carries `kBytesPerMs`, given a 60 KB picture at full size fifteen times a second for a while. The longest any one took, and the size it came to.
    private func run(_ flow: inout PictureFlow, kBytesPerMs: Double, seconds: Double, lateEvery: Int = .max, from: inout Double) -> (longest: Double, sent: Int) {
        var longest = 0.0, sent = 0, arrives: (ms: Double, captureS: Double)?
        let end = from + seconds * 1000
        while from < end {
            from += 1
            if let now = arrives, from >= now.ms {
                flow.arrived(captureS: now.captureS, ms: from)
                arrives = nil
            }
            guard Int(from) % 66 == 0, flow.isFree(ms: from) else { continue }
            let took = (sent + 1) % lateEvery == 0 ? 110 : 5 + 60 * flow.scale * flow.scale / kBytesPerMs
            flow.sent(captureS: from, ms: from)
            arrives = (from + took, from)
            longest = max(longest, took)
            sent += 1
        }
        return (longest, sent)
    }

    @Test func aGoodLinkKeepsItsSizeAndEveryPicture() {
        var flow = PictureFlow(), ms = 0.0
        #expect(run(&flow, kBytesPerMs: 6, seconds: 30, from: &ms).sent > 440 && flow.scale == 1)
    }

    /// Breaks when pictures pile up on a slow link, stay large on it, or stay small once it is well.
    @Test func aSlowLinkGetsSmallerPicturesAndTheyGrowBack() {
        var flow = PictureFlow(), ms = 0.0
        #expect(run(&flow, kBytesPerMs: 0.2, seconds: 20, from: &ms).longest < 400 && flow.scale < 0.8)
        #expect(run(&flow, kBytesPerMs: 0.2, seconds: 20, from: &ms).longest <= PictureFlow.slowMs + 20)
        // Well again, on a busy Mac.
        _ = run(&flow, kBytesPerMs: 6, seconds: 60, lateEvery: 10, from: &ms)
        #expect(flow.scale == 1)
    }

    /// Breaks when a link so slow that no picture comes through in time keeps getting them at full size.
    @Test func aLinkTooSlowForAnyGetsTheSmallest() {
        var flow = PictureFlow(), ms = 0.0
        #expect(run(&flow, kBytesPerMs: 0.02, seconds: 20, from: &ms).longest > PictureFlow.lostMs && 5 + 60 * flow.scale * flow.scale / 0.02 < PictureFlow.lostMs)
    }

    /// Breaks when the next picture is made while one is still under way, or an older Mac that gives no word stops them for good.
    @Test func onlyOneIsEverUnderWay() {
        var flow = PictureFlow()
        flow.sent(captureS: 1, ms: 0)
        #expect(!flow.isFree(ms: 500))
        flow.arrived(captureS: 0.5, ms: 600)
        #expect(!flow.isFree(ms: 700) && flow.isFree(ms: PictureFlow.lostMs + 1))
        flow.arrived(captureS: 1, ms: 800)
        #expect(flow.isFree(ms: 801))
        flow.sent(captureS: 2, ms: 900)
        flow.forget()
        #expect(flow.isFree(ms: 901))
    }

    /// Breaks when a device far behind stays so, one slow answer cuts a good connection, or a link that stays slow is cut again and again.
    @Test func aDeviceFarBehindStartsAfresh() {
        func cuts(seconds: Int, _ roundTrip: (Int) -> Double) -> Int {
            var lag = LinkLag()
            return (0 ..< seconds * 2).count { lag.add(roundTripMs: roundTrip($0), ms: Double($0) * 500) }
        }
        #expect(cuts(seconds: 60) { $0 % 10 == 0 ? 900 : 8 } == 0)
        #expect(cuts(seconds: 60) { $0 < 10 ? 3000 : 8 } == 1)
        #expect(cuts(seconds: 120) { _ in 3000 } == 2)
    }
}
