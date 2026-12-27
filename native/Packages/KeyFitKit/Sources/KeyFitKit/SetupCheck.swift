import Foundation

/// How the person sits as a lesson waits to begin, from the camera at their side: one thing to put right, or none. Its limits lie outside every
/// setup typed in so far, so it speaks only when something is clearly off. It cannot see the back against the chair, since the armrest hides
/// the hip.
public struct SetupCheck: Sendable {
    public enum Fix: String, Sendable {
        case closer, farther, chairDown, chairUp, headBack, wrists

        public var words: String {
            switch self {
            case .closer: "Bring the keyboard closer."
            case .farther: "Move the keyboard back a little."
            case .chairDown: "Lower your chair a little."
            case .chairUp: "Raise your chair a little."
            case .headBack: "Bring your head back."
            case .wrists: "Straighten your wrists."
            }
        }
    }

    public static let elbowDegrees = 75.0 ... 120.0
    /// From the elbow to the hand, up being positive.
    public static let forearmDegrees = -14.0 ... 14.0
    /// How far the ear may be ahead of the shoulder, in upper arms.
    public static let headAhead = 0.35
    /// Up from straight. Typing on the split keyboard in its stands is 12 to 20.
    public static let wristDegrees = -15.0 ... 32.0
    /// Looks it is judged on: the middle of about three seconds.
    static let looks = 5

    /// Toward the screen, in the picture.
    private let forward: Double
    private var seen: [(elbow: Double, forearm: Double, head: Double)] = []
    private var wrists: [Double] = []

    public init(camera: CameraRole) { forward = camera == .left ? -1 : 1 }

    /// `wristUp` when the hand was seen as well.
    public mutating func add(_ body: BodyPoints, wristUp: Double? = nil) {
        if let wristUp { wrists = (wrists + [wristUp]).suffix(Self.looks) }
        guard let ear = body.points[.ear], let shoulder = body.points[.shoulder], let elbow = body.points[.elbow], let wrist = body.points[.wrist],
              let bend = body.elbowDegrees else { return }
        let arm = hypot(shoulder[0] - elbow[0], (shoulder[1] - elbow[1]) * body.tall)
        guard arm > 0 else { return }
        let slope = atan2((elbow[1] - wrist[1]) * body.tall, (wrist[0] - elbow[0]) * forward) * 180 / .pi
        seen.append((bend, slope, (ear[0] - shoulder[0]) * forward / arm))
        if seen.count > Self.looks { seen.removeFirst() }
    }

    /// The first of these that is off: reach, then height, then the head. nil when all is well, or too little has been seen.
    public var fix: Fix? {
        guard seen.count == Self.looks else { return nil }
        func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        let elbow = middle(seen.map(\.elbow)), forearm = middle(seen.map(\.forearm)), head = middle(seen.map(\.head))
        if elbow > Self.elbowDegrees.upperBound { return .closer }
        if elbow < Self.elbowDegrees.lowerBound { return .farther }
        if forearm < Self.forearmDegrees.lowerBound { return .chairDown }
        if forearm > Self.forearmDegrees.upperBound { return .chairUp }
        if head > Self.headAhead { return .headBack }
        return wrists.count == Self.looks && !Self.wristDegrees.contains(middle(wrists)) ? .wrists : nil
    }
}
