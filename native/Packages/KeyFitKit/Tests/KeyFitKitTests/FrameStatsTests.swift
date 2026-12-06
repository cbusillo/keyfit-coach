import Testing

@testable import KeyFitKit

@Test func evenFramesAtAKnownRateReadThatRateWithNoJitter() {
    var stats = FrameStats(window: 2)
    for frame in 0..<61 {
        stats.add(frameAt: Double(frame) / 60)
    }
    #expect(abs(stats.framesPerSecond - 60) < 1e-6)
    #expect(stats.gapJitter < 1e-9)
}

@Test func onlyTheRecentWindowCounts() {
    var stats = FrameStats(window: 1)
    for frame in 0..<30 {
        stats.add(frameAt: Double(frame) / 30)
    }
    for frame in 0..<121 {
        stats.add(frameAt: 1 + Double(frame) / 120)
    }
    #expect(abs(stats.framesPerSecond - 120) < 1e-6)
}

@Test func aLateFrameShowsAsJitter() {
    var stats = FrameStats(window: 2)
    for time in [0.0, 1.0 / 60, 2.0 / 60, 4.0 / 60, 5.0 / 60] {
        stats.add(frameAt: time)
    }
    #expect(stats.gapJitter > 0.005)
}
