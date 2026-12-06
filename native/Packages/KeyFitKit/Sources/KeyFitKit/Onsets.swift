import Foundation

/// A sharp rise in sound, such as a switch's click or clack. Only these leave the device, never audio.
public struct SoundOnset: Codable, Equatable, Sendable {
    /// On the capture clock, shared with the video frames.
    public var captureS: Double
    /// The same moment on the device's wall clock.
    public var wallMs: Double
    /// Energy in the millisecond of the onset over the background before it, in decibels.
    public var loudnessDb: Double

    public init(captureS: Double, wallMs: Double, loudnessDb: Double) {
        self.captureS = captureS
        self.wallMs = wallMs
        self.loudnessDb = loudnessDb
    }
}

/// Finds onsets in a stream of audio samples. Works in 1 ms blocks: an onset is a block whose energy rises well above
/// the slow background, after a quiet gap. Samples arrive in buffers of any length; state carries across them.
public struct OnsetDetector: Sendable {
    public struct Found: Equatable, Sendable {
        public var timeS: Double
        public var loudnessDb: Double
    }

    /// How far above the background a block must be, in decibels.
    public var riseDb: Double
    /// Blocks quieter than this (mean square of samples in -1...1) never count, so room hiss cannot trigger.
    public var floor: Double
    /// No second onset this soon after the first; a click rings for a few milliseconds.
    public var refractoryS: Double

    private var background: Double?
    private var block: [Float] = []
    private var blockStartS: Double?
    private var lastOnsetS = -Double.infinity

    /// 8 dB, not higher: on December 6 the switch clicks reached only 13 to 17 dB over the room at the iPad, and at
    /// 12 dB four of twenty were missed. The extra noise onsets are filtered by the presses' agreement in the report.
    public init(riseDb: Double = 8, floor: Double = 1e-6, refractoryS: Double = 0.008) {
        self.riseDb = riseDb
        self.floor = floor
        self.refractoryS = refractoryS
    }

    /// `startS` is the capture time of the first sample.
    public mutating func add(_ samples: [Float], startS: Double, sampleRate: Double) -> [Found] {
        let blockSize = max(1, Int(sampleRate / 1000))
        var found: [Found] = []
        for (index, sample) in samples.enumerated() {
            if block.isEmpty { blockStartS = startS + Double(index) / sampleRate }
            block.append(sample)
            guard block.count == blockSize, let at = blockStartS else { continue }
            let energy = block.reduce(0) { $0 + Double($1) * Double($1) } / Double(blockSize)
            block.removeAll(keepingCapacity: true)
            let base = background ?? energy
            let rise = 10 * log10(max(energy, 1e-12) / max(base, 1e-12))
            if energy > floor, rise >= riseDb, at - lastOnsetS >= refractoryS {
                found.append(Found(timeS: at, loudnessDb: rise))
                lastOnsetS = at
            }
            // The background follows quiet blocks over about 50 ms, and rises only slowly with loud ones.
            let weight = energy > base ? 0.002 : 0.02
            background = base + (energy - base) * weight
        }
        return found
    }
}
