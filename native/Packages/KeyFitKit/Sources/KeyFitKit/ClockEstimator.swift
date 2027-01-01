import Foundation

/// The device clock's offset from the Mac's, from timed round trips. The fastest recent round trip wins, because the
/// less time a ping spent in flight, the less room there is for the two directions to differ.
public struct ClockEstimator: Sendable {
    public struct Estimate: Equatable, Sendable {
        /// Device clock minus Mac clock, in milliseconds.
        public var offsetMs: Double
        /// The offset is right to within this many milliseconds: half the round trip it came from.
        public var errorMs: Double

        /// Good enough to say which hand was where at a key press. Far behind, an iPhone's clock was nine seconds unsure.
        public var isSure: Bool { errorMs <= Self.sureMs }
        static let sureMs = 50.0
    }

    private struct Sample {
        var offsetMs: Double
        var roundTripMs: Double
    }

    private var samples: [Sample] = []
    private let keep: Int

    public init(keep: Int = 30) {
        self.keep = keep
    }

    /// `macReceivedMs` is when the reply arrived, on the Mac's clock.
    public mutating func add(_ reply: ClockReply, macReceivedMs: Double) {
        let roundTrip = (macReceivedMs - reply.macSentMs) - (reply.deviceSentMs - reply.deviceReceivedMs)
        let offset = ((reply.deviceReceivedMs - reply.macSentMs) + (reply.deviceSentMs - macReceivedMs)) / 2
        samples.append(Sample(offsetMs: offset, roundTripMs: max(0, roundTrip)))
        if samples.count > keep { samples.removeFirst(samples.count - keep) }
    }

    public var estimate: Estimate? {
        samples.min { $0.roundTripMs < $1.roundTripMs }.map { Estimate(offsetMs: $0.offsetMs, errorMs: $0.roundTripMs / 2) }
    }

    /// A device wall-clock time on the Mac's clock.
    public func macMs(fromDevice deviceMs: Double) -> Double? {
        estimate.map { deviceMs - $0.offsetMs }
    }
}
