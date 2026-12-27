import Foundation
import ImageIO
import Vision

/// One look at a person from the side: where their ear and shoulder are, across the picture, and how long their upper arm is in it. All in
/// widths of the picture.
public struct SideView: Codable, Equatable, Sendable {
    public var ear: Double
    public var shoulder: Double
    public var upperArm: Double

    public init(ear: Double, shoulder: Double, upperArm: Double) {
        self.ear = ear
        self.shoulder = shoulder
        self.upperArm = upperArm
    }

    /// nil when one of the three it needs is not clearly seen.
    public init?(_ body: BodyPoints) {
        guard let ear = body.points[.ear], let shoulder = body.points[.shoulder], let elbow = body.points[.elbow] else { return nil }
        self.init(ear: ear[0], shoulder: shoulder[0], upperArm: hypot(shoulder[0] - elbow[0], (shoulder[1] - elbow[1]) * body.tall))
    }
}

/// Apple's 2D body points on the side of a person that a camera sees, as shares of the picture from its top left. Only those clearly seen.
public struct BodyPoints: Equatable, Sendable {
    public enum Joint: CaseIterable, Sendable { case ear, shoulder, elbow, wrist, hip }

    public static let bones: [(Joint, Joint)] = [(.ear, .shoulder), (.shoulder, .elbow), (.elbow, .wrist), (.shoulder, .hip)]
    static let sureEnough: Float = 0.3

    public var points: [Joint: [Double]]
    /// The picture's height over its width.
    public var tall: Double

    public init(points: [Joint: [Double]], tall: Double) {
        self.points = points
        self.tall = tall
    }

    /// `camera` is the side the camera stands on.
    public init?(jpeg: Data, camera: CameraRole) {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let request = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let found = (request.results ?? []).max(by: { $0.availableJointNames.count < $1.availableJointNames.count }) else { return nil }
        let left: [Joint: VNHumanBodyPoseObservation.JointName] = [.ear: .leftEar, .shoulder: .leftShoulder, .elbow: .leftElbow, .wrist: .leftWrist, .hip: .leftHip]
        let right: [Joint: VNHumanBodyPoseObservation.JointName] = [.ear: .rightEar, .shoulder: .rightShoulder, .elbow: .rightElbow, .wrist: .rightWrist, .hip: .rightHip]
        points = (camera == .left ? left : right).compactMapValues { name in
            (try? found.recognizedPoint(name)).flatMap { $0.confidence >= Self.sureEnough ? [Double($0.location.x), 1.0 - Double($0.location.y)] : nil }
        }
        tall = Double(image.height) / Double(image.width)
    }

    /// How far the near wrist is bent back, in degrees, negative when bent down: the forearm from this picture's elbow against `hands`, the
    /// hands found in the same picture as shares of it. Against a worn headset, over 46 degrees of bending, it was usually within 4.
    public func wristUpDegrees(hands: [[[Double]]], camera: CameraRole) -> Double? {
        guard let elbow = points[.elbow], let wrist = points[.wrist] else { return nil }
        func apart(_ a: [Double], _ b: [Double]) -> Double { hypot(a[0] - b[0], (a[1] - b[1]) * tall) }
        // The far hand can be in the picture too.
        guard let hand = hands.filter({ $0.count == 21 }).min(by: { apart($0[0], wrist) < apart($1[0], wrist) }), apart(hand[0], wrist) < Self.sameWrist else { return nil }
        let forward = camera == .left ? -1.0 : 1.0
        func slope(_ a: [Double], _ b: [Double]) -> Double { atan2((a[1] - b[1]) * tall, (b[0] - a[0]) * forward) * 180 / .pi }
        let arm = slope(elbow, hand[0])
        guard abs(arm) < 30 else { return nil }
        let bend = slope(hand[0], hand[9]) - arm
        return (bend > 180 ? bend - 360 : bend < -180 ? bend + 360 : bend) - Self.knuckleDegrees
    }

    /// In widths of the picture.
    static let sameWrist = 0.085
    /// The middle knuckle sits this much above the line of a straight wrist, seen from the side.
    static let knuckleDegrees = 8.0

    /// The bend at the elbow, in degrees: 180 is a straight arm.
    public var elbowDegrees: Double? {
        guard let a = points[.shoulder], let b = points[.elbow], let c = points[.wrist] else { return nil }
        let u = [a[0] - b[0], (a[1] - b[1]) * tall], v = [c[0] - b[0], (c[1] - b[1]) * tall]
        let lengths = hypot(u[0], u[1]) * hypot(v[0], v[1])
        return lengths > 0 ? acos(max(-1, min(1, (u[0] * v[0] + u[1] * v[1]) / lengths))) * 180 / .pi : nil
    }
}

/// Whether the person has moved in toward the desk, against how they sat as this lesson began. Leaning and a rolling chair look alike here, and
/// are put right alike. On saved pictures of one lesson it agreed with 27 of 28 labelled by eye.
public struct LeanCue: Sendable {
    /// How far in counts, and how far back clears it, in upper arms.
    public static let far = 0.084, back = 0.05
    /// How long it has to last.
    public static let lastsMs = 5000.0
    /// The start of the lesson is where they sit well.
    public static let startMs = 28_000.0
    static let enoughToStart = 5
    /// Unseen for this long, nothing is known of how they sit.
    public static let gapMs = 8000.0

    public private(set) var leaning = false
    /// How often it came on.
    public private(set) var times = 0
    /// Toward the screen, in the picture.
    private let forward: Double
    private var start: [SideView] = []
    private var firstMs: Double?
    private var home: SideView?
    private var sinceMs: Double?
    private var lastMs: Double?

    public init(camera: CameraRole) { forward = camera == .left ? -1 : 1 }

    /// They went out of sight: a lean has to last anew.
    public mutating func lost() {
        leaning = false
        sinceMs = nil
    }

    public mutating func add(_ view: SideView, ms: Double) {
        if let lastMs, ms - lastMs > Self.gapMs { lost() }
        lastMs = ms
        guard let home else {
            firstMs = firstMs ?? ms
            start.append(view)
            if start.count >= Self.enoughToStart, ms - firstMs! >= Self.startMs - 5000 {
                func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
                home = SideView(ear: middle(start.map(\.ear)), shoulder: middle(start.map(\.shoulder)), upperArm: middle(start.map(\.upperArm)))
            }
            return
        }
        let shoulder = (view.shoulder - home.shoulder) * forward / home.upperArm, ear = (view.ear - home.ear) * forward / home.upperArm
        if min(shoulder, ear) >= Self.far { sinceMs = sinceMs ?? ms } else { sinceMs = nil }
        if !leaning, let sinceMs, ms - sinceMs >= Self.lastsMs - 100 {
            leaning = true
            times += 1
        } else if leaning, shoulder < Self.back {
            leaning = false
        }
    }
}
