import Foundation

/// Frame cadence over a sliding window of presentation times, in seconds on the capture clock.
public struct FrameStats: Sendable {
    public private(set) var times: [Double] = []
    public private(set) var dropped = 0
    public let window: Double

    public init(window: Double = 2) {
        self.window = window
    }

    public mutating func add(frameAt time: Double) {
        times.append(time)
        times.removeAll { $0 < time - window }
    }

    public mutating func addDrop() {
        dropped += 1
    }

    public var framesPerSecond: Double {
        guard let first = times.first, let last = times.last, last > first else { return 0 }
        return Double(times.count - 1) / (last - first)
    }

    /// Spread of the gaps between frames (standard deviation, seconds); 0 means perfectly even.
    public var gapJitter: Double {
        let gaps = zip(times.dropFirst(), times).map { $0 - $1 }
        guard gaps.count > 1 else { return 0 }
        let mean = gaps.reduce(0, +) / Double(gaps.count)
        let variance = gaps.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(gaps.count - 1)
        return variance.squareRoot()
    }
}
