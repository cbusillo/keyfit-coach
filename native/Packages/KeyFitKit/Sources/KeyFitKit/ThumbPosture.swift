import Foundation

/// A tracked point: normalized to the image for image landmarks, metres around the hand for world landmarks.
public struct Point3: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double = 0) {
        self.x = x
        self.y = y
        self.z = z
    }

    static func - (lhs: Point3, rhs: Point3) -> Point3 {
        Point3(x: lhs.x - rhs.x, y: lhs.y - rhs.y, z: lhs.z - rhs.z)
    }

    var length: Double { (x * x + y * y + z * z).squareRoot() }

    func dot(_ other: Point3) -> Double { x * other.x + y * other.y + z * other.z }
}

/// MediaPipe's 21-point hand model, the joints the thumb measurements use.
public enum HandJoint: Int, Sendable {
    case wrist = 0
    case thumbBase = 1
    case thumbMiddle = 2
    case thumbLast = 3
    case thumbTip = 4
    case indexKnuckle = 5
    case middleKnuckle = 9
}

public struct ThumbFlexion: Codable, Equatable, Sendable {
    public var base: Double
    public var middle: Double
    public var last: Double
}

public struct ThumbPosture: Codable, Equatable, Sendable {
    public var flexion: ThumbFlexion
    /// Degrees between the thumb's base bone and the index bone, in the picture.
    public var spread: Double
    /// Thumb tip in picture coordinates, x scaled by the aspect ratio so both axes share a unit. From the headset:
    /// metres in its world, the two level axes and then height.
    public var tip: [Double]
    /// Wrist to middle knuckle in the same unit, to compare positions across distances.
    public var handLength: Double
}

private let degreesPerRadian = 180 / Double.pi

public func angleBetween(_ u: Point3, _ v: Point3) -> Double {
    let cosine = u.dot(v) / (u.length * v.length)
    return acos(min(1, max(-1, cosine))) * degreesPerRadian
}

/// How far a joint bends: 0 when the bones on either side are in line.
public func flexion(before: Point3, joint: Point3, after: Point3) -> Double {
    angleBetween(joint - before, after - joint)
}

extension Array where Element == Point3 {
    subscript(joint: HandJoint) -> Point3 { self[joint.rawValue] }
}

public func thumbFlexion(world: [Point3]) -> ThumbFlexion {
    ThumbFlexion(
        base: flexion(before: world[.wrist], joint: world[.thumbBase], after: world[.thumbMiddle]),
        middle: flexion(before: world[.thumbBase], joint: world[.thumbMiddle], after: world[.thumbLast]),
        last: flexion(before: world[.thumbMiddle], joint: world[.thumbLast], after: world[.thumbTip])
    )
}

private func pictureVector(from: Point3, to: Point3, aspect: Double) -> Point3 {
    Point3(x: (to.x - from.x) * aspect, y: to.y - from.y)
}

public func thumbSpread(image: [Point3], aspect: Double) -> Double {
    angleBetween(
        pictureVector(from: image[.thumbBase], to: image[.thumbMiddle], aspect: aspect),
        pictureVector(from: image[.wrist], to: image[.indexKnuckle], aspect: aspect)
    )
}

public func thumbPosture(image: [Point3], world: [Point3], aspect: Double) -> ThumbPosture {
    let tip = image[.thumbTip]
    let knuckle = pictureVector(from: image[.wrist], to: image[.middleKnuckle], aspect: aspect)
    return ThumbPosture(
        flexion: thumbFlexion(world: world),
        spread: thumbSpread(image: image, aspect: aspect),
        tip: [tip.x * aspect, tip.y],
        handLength: knuckle.length
    )
}

/// The headset's posture from its world points alone (metres, y up): the same bends, the spread measured in 3D
/// between the thumb's base bone and the wrist-to-index bone, and the tip as level position then height.
public func thumbPosture(world: [Point3]) -> ThumbPosture {
    let tip = world[.thumbTip]
    return ThumbPosture(
        flexion: thumbFlexion(world: world),
        spread: angleBetween(world[.thumbMiddle] - world[.thumbBase], world[.indexKnuckle] - world[.wrist]),
        tip: [tip.x, tip.z, tip.y],
        handLength: (world[.middleKnuckle] - world[.wrist]).length
    )
}
