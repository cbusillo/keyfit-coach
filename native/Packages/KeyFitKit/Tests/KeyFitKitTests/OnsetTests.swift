@testable import KeyFitKit
import Foundation
import Testing

/// Room noise with two sharp ticks 30 ms apart, like a click then a clack, delivered in uneven buffers.
private func clickAndClack(rate: Double = 48_000) -> [Float] {
    var generator = SystemRandomNumberGenerator()
    var samples = (0 ..< Int(rate * 0.3)).map { _ in Float.random(in: -0.002 ... 0.002, using: &generator) }
    for start in [0.100, 0.130] {
        let at = Int(start * rate)
        for i in 0 ..< Int(rate * 0.003) { samples[at + i] += Float(0.4 * exp(-Double(i) / (rate * 0.0008))) * (i % 2 == 0 ? 1 : -1) }
    }
    return samples
}

/// Breaks when a click is missed, placed off by more than a millisecond, or counted twice while it rings, or when
/// buffer boundaries change the answer.
@Test func findsClickAndClackToTheMillisecond() {
    let samples = clickAndClack()
    var detector = OnsetDetector()
    var found: [OnsetDetector.Found] = []
    var at = 0
    for size in [1024, 333, 4096, 1, 960] where at < samples.count {
        let end = min(at + size, samples.count)
        found += detector.add(Array(samples[at ..< end]), startS: 10 + Double(at) / 48_000, sampleRate: 48_000)
        at = end
    }
    found += detector.add(Array(samples[at...]), startS: 10 + Double(at) / 48_000, sampleRate: 48_000)
    #expect(found.count == 2)
    #expect(abs(found[0].timeS - 10.100) <= 0.001)
    #expect(abs(found[1].timeS - 10.130) <= 0.001)
    #expect(found.allSatisfy { $0.loudnessDb > 20 })
}

/// Breaks when steady room noise alone produces onsets.
@Test func quietRoomGivesNoOnsets() {
    var detector = OnsetDetector()
    let noise = (0 ..< 48_000).map { _ in Float.random(in: -0.002 ... 0.002) }
    #expect(detector.add(noise, startS: 0, sampleRate: 48_000).isEmpty)
}
