import Foundation
import ImageIO
import Vision

/// One look at a person from the side: where their ear and shoulder are, across the picture and down it, and how long their upper arm is in it.
/// All in widths of the picture.
public struct SideView: Codable, Equatable, Sendable {
    public var ear: Double
    public var shoulder: Double
    public var upperArm: Double
    public var earDown: Double
    public var shoulderDown: Double

    public init(ear: Double, shoulder: Double, upperArm: Double, earDown: Double = 0, shoulderDown: Double = 0) {
        self.ear = ear
        self.shoulder = shoulder
        self.upperArm = upperArm
        self.earDown = earDown
        self.shoulderDown = shoulderDown
    }

    /// How far the ear is ahead of the shoulder, in degrees from straight above it; negative behind. `forward` is 1 when the desk is to the right.
    public func headDegrees(forward: Double) -> Double { atan2((ear - shoulder) * forward, shoulderDown - earDown) * 180 / .pi }

    /// The middle of several looks; nil for none.
    public static func middle(_ views: [SideView]) -> SideView? {
        guard !views.isEmpty else { return nil }
        func middle(_ part: (SideView) -> Double) -> Double { views.map(part).sorted()[views.count / 2] }
        return SideView(ear: middle(\.ear), shoulder: middle(\.shoulder), upperArm: middle(\.upperArm), earDown: middle(\.earDown), shoulderDown: middle(\.shoulderDown))
    }

    /// nil when one of the three it needs is not clearly seen.
    public init?(_ body: BodyPoints) {
        guard let ear = body.points[.ear], let shoulder = body.points[.shoulder], let elbow = body.points[.elbow] else { return nil }
        self.init(ear: ear[0], shoulder: shoulder[0], upperArm: hypot(shoulder[0] - elbow[0], (shoulder[1] - elbow[1]) * body.tall),
                  earDown: ear[1] * body.tall, shoulderDown: shoulder[1] * body.tall)
    }
}

/// Apple's 2D body points on the side of a person that a camera sees, as shares of the picture from its top left. Only those clearly seen.
public struct BodyPoints: Codable, Equatable, Sendable {
    public enum Joint: String, Codable, CaseIterable, Sendable { case ear, shoulder, elbow, wrist, hip }

    public static let bones: [(Joint, Joint)] = [(.ear, .shoulder), (.shoulder, .elbow), (.elbow, .wrist), (.shoulder, .hip)]
    static let sureEnough: Float = 0.3

    public var points: [Joint: [Double]]
    /// Every point the tracker gave, unsure ones too: across, down and how sure, 0 to 1. For checking it, not for judging by.
    public var found: [Joint: [Double]] = [:]
    /// The picture's height over its width.
    public var tall: Double
    /// How sure the ear is, 0 to 1; nil when it was not found.
    public var earSureness: Double?
    /// How far the nose is below the ear, in degrees, seen from the side: about 10 looking at a screen here and 18 to 31 looking down at the keys.
    public var headDown: Double?

    public init(points: [Joint: [Double]], tall: Double, earSureness: Double? = nil) {
        self.points = points
        self.tall = tall
        self.earSureness = earSureness
    }

    /// Under this the ear is behind hair and only guessed at: on saved pictures a covered ear had 0.61 to 0.74 and one in sight 0.77 to 0.89.
    public static let earInSight = 0.75
    /// Under this it is not to be drawn as an angle at all: hair in front of it moved it little, a headset's band more.
    public static let earGuessed = 0.6

    /// The part of the picture around a person, in widths of it from the left: a third of a width behind the shoulder, and some beyond the hand.
    static func around(_ last: BodyPoints, camera: CameraRole) -> ClosedRange<Double>? {
        guard let shoulder = last.points[.shoulder]?[0] else { return nil }
        let forward = camera == .left ? -1.0 : 1.0, behind = shoulder - forward * 0.3, ahead = (last.points[.wrist]?[0] ?? shoulder + forward * 0.2) + forward * 0.15
        let from = max(0, min(behind, ahead)), to = min(1, max(behind, ahead))
        return to - from > 0.2 ? from ... to : nil
    }

    /// `camera` is the side the camera stands on. `near`: where the person was a moment ago. Looked for only around there, all four joints were found in 98 of
    /// 100 pictures or more in every session of December 27; in the whole picture the detector at times took one person for two, a head and an arm, and
    /// half of them went missing.
    public init?(jpeg: Data, camera: CameraRole, near last: BodyPoints? = nil) {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        if let part = last.flatMap({ Self.around($0, camera: camera) }), let body = Self(image, camera: camera, part: part), body.points[.shoulder] != nil {
            self = body
            return
        }
        guard let whole = Self(image, camera: camera, part: 0 ... 1) else { return nil }
        // The first look, or they are elsewhere now: once more, around where that found them.
        self = Self.around(whole, camera: camera).flatMap { Self(image, camera: camera, part: $0) }.flatMap { $0.points.count >= whole.points.count ? $0 : nil } ?? whole
    }

    private init?(_ image: CGImage, camera: CameraRole, part: ClosedRange<Double>) {
        let width = Double(image.width), from = part.lowerBound, share = part.upperBound - part.lowerBound
        guard let image = share == 1 ? image : image.cropping(to: CGRect(x: from * width, y: 0, width: share * width, height: Double(image.height))) else { return nil }
        let request = VNDetectHumanBodyPoseRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let found = (request.results ?? []).max(by: { $0.availableJointNames.count < $1.availableJointNames.count }) else { return nil }
        let left: [Joint: VNHumanBodyPoseObservation.JointName] = [.ear: .leftEar, .shoulder: .leftShoulder, .elbow: .leftElbow, .wrist: .leftWrist, .hip: .leftHip]
        let right: [Joint: VNHumanBodyPoseObservation.JointName] = [.ear: .rightEar, .shoulder: .rightShoulder, .elbow: .rightElbow, .wrist: .rightWrist, .hip: .rightHip]
        var all: [Joint: [Double]] = [:]
        for (joint, name) in camera == .left ? left : right {
            guard let point = try? found.recognizedPoint(name), point.confidence > 0 else { continue }
            all[joint] = [from + Double(point.location.x) * share, 1 - Double(point.location.y), Double(point.confidence)]
        }
        self.found = all
        points = all.filter { $0.value[2] >= Double(Self.sureEnough) }.mapValues { [$0[0], $0[1]] }
        tall = Double(image.height) / width
        earSureness = self.found[.ear]?[2]
        if let ear = points[.ear], let nose = try? found.recognizedPoint(.nose), nose.confidence >= Self.sureEnough {
            headDown = atan2((1 - Double(nose.location.y) - ear[1]) * tall, (from + Double(nose.location.x) * share - ear[0]) * (camera == .left ? -1 : 1)) * 180 / .pi
        }
    }

    /// How far the near wrist is bent back, in degrees, negative when bent down: the forearm from this picture's elbow against `hands`, the
    /// hands found in the same picture as shares of it. Against a worn headset, over 46 degrees of bending, it was usually within 4.
    public func wristUpDegrees(hands: [[[Double]]], camera: CameraRole) -> Double? {
        guard let elbow = points[.elbow], let hand = nearHand(hands) else { return nil }
        return Self.wristUpDegrees(elbow: elbow, heel: hand[0], knuckle: hand[9], tall: tall, camera: camera)
    }

    /// The hand at the end of the arm that is seen: the far one can be in the picture too.
    public func nearHand(_ hands: [[[Double]]]) -> [[Double]]? {
        guard let wrist = points[.wrist] else { return nil }
        func apart(_ a: [Double], _ b: [Double]) -> Double { hypot(a[0] - b[0], (a[1] - b[1]) * tall) }
        return hands.filter { $0.count == 21 }.min { apart($0[0], wrist) < apart($1[0], wrist) }.flatMap { apart($0[0], wrist) < Self.sameWrist ? $0 : nil }
    }

    /// `heel` is the hand's own wrist point, `knuckle` its middle one.
    static func wristUpDegrees(elbow: [Double], heel: [Double], knuckle: [Double], tall: Double, camera: CameraRole) -> Double? {
        let forward = camera == .left ? -1.0 : 1.0
        func slope(_ a: [Double], _ b: [Double]) -> Double { atan2((a[1] - b[1]) * tall, (b[0] - a[0]) * forward) * 180 / .pi }
        let arm = slope(elbow, heel)
        guard abs(arm) < 30 else { return nil }
        let bend = slope(heel, knuckle) - arm
        return (bend > 180 ? bend - 360 : bend < -180 ? bend + 360 : bend) - Self.knuckleDegrees
    }

    /// In widths of the picture.
    static let sameWrist = 0.085
    /// The middle knuckle sits this much above the line of a straight wrist, seen from the side.
    static let knuckleDegrees = 8.0

    /// The slope from the elbow to the hand, in degrees, up being positive.
    public func forearmDegrees(camera: CameraRole) -> Double? {
        guard let elbow = points[.elbow], let wrist = points[.wrist] else { return nil }
        return atan2((elbow[1] - wrist[1]) * tall, (wrist[0] - elbow[0]) * (camera == .left ? -1 : 1)) * 180 / .pi
    }

    /// The bend at the elbow, in degrees: 180 is a straight arm.
    public var elbowDegrees: Double? {
        guard let a = points[.shoulder], let b = points[.elbow], let c = points[.wrist] else { return nil }
        let u = [a[0] - b[0], (a[1] - b[1]) * tall], v = [c[0] - b[0], (c[1] - b[1]) * tall]
        let lengths = hypot(u[0], u[1]) * hypot(v[0], v[1])
        return lengths > 0 ? acos(max(-1, min(1, (u[0] * v[0] + u[1] * v[1]) / lengths))) * 180 / .pi : nil
    }
}
