import Foundation

/// One hand the tracker found in a frame.
public struct TrackedHand: Codable, Equatable, Sendable {
    /// 21 points in picture coordinates (0 to 1); empty from the headset, which has no picture.
    public var landmarks: [[Double]]
    public var thumb: ThumbPosture?
    /// MediaPipe's own "Left" or "Right". Recorded, not trusted: it assumes a mirrored front-facing camera.
    public var trackerLabel: String?
    public var trackerScore: Double?
    /// Which hand this is, from a tracker that knows (the headset). Cameras leave it nil and use `HandSides`.
    public var side: HandSides.Side?
    /// The 21 points in MediaPipe's order, in metres in the headset's world (y up); nil from cameras.
    public var world: [[Double]]?
    /// Indexes of points in `world` that the headset placed without seeing them.
    public var inferred: [Int]?
    /// The forearm's wrist end and elbow end in the same world, from the headset.
    public var forearm: [[Double]]?

    public init(
        landmarks: [[Double]], thumb: ThumbPosture?, trackerLabel: String?, trackerScore: Double?,
        side: HandSides.Side? = nil, world: [[Double]]? = nil, inferred: [Int]? = nil,
        forearm: [[Double]]? = nil
    ) {
        self.forearm = forearm
        self.landmarks = landmarks
        self.thumb = thumb
        self.trackerLabel = trackerLabel
        self.trackerScore = trackerScore
        self.side = side
        self.world = world
        self.inferred = inferred
    }

    public var wristX: Double? { landmarks.first?.first }
}

/// Which of a camera's hands is which, from where each sits in its picture. Each camera's setup says which side of
/// its picture the right hand is on, once per fixture; MediaPipe's own label is not used.
public struct HandSides: Codable, Equatable, Sendable {
    public enum Side: String, Codable, CaseIterable, Sendable { case left, right }

    /// The side of the picture (left or right) that holds the right hand.
    public var rightHandOn: Side
    /// Where the two hands divide across the picture, 0 to 1.
    public var divide: Double

    public init(rightHandOn: Side, divide: Double = 0.5) {
        self.rightHandOn = rightHandOn
        self.divide = divide
    }

    /// Which hand this is, by its wrist: on the right hand's side of the divide it is the right hand.
    public func hand(_ tracked: TrackedHand) -> Side? {
        if let side = tracked.side { return side }
        guard let x = tracked.wristX else { return nil }
        let onRightHandSide = rightHandOn == .right ? x > divide : x < divide
        return onRightHandSide ? .right : .left
    }

    /// The hand on one side, or nil when there is none or more than one claims that side.
    public func pick(_ side: Side, from hands: [TrackedHand]) -> TrackedHand? {
        let matching = hands.filter { hand($0) == side }
        return matching.count == 1 ? matching[0] : nil
    }
}
