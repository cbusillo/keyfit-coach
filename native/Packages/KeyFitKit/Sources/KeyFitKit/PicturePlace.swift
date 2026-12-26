import Foundation

/// Where the keyboard picture stands in the room: low, just past the real keyboard, facing the person. In the window with the
/// words it was some 10 degrees from them, and the eyes alone could go there; down here a look takes the head with it.
public struct PicturePlace: Equatable, Sendable {
    /// Its centre, in metres in the headset's world, y up.
    public var center: [Double]
    /// Its turn about the upright, in radians: 0 faces +z.
    public var yaw: Double

    /// Past the wrists and above them, and leaning back so it faces eyes looking down at it.
    static let ahead = 0.30, above = 0.20
    public static let lean = 30.0 * .pi / 180
    /// Hands this far from where they were have gone somewhere else, such as from sitting to standing.
    static let movedBy = 0.15

    /// From both wrists on the keys; nil when they are too close together to tell which way the person faces.
    public init?(left: [Double], right: [Double]) {
        let across = [right[0] - left[0], right[2] - left[2]], wide = hypot(across[0], across[1])
        guard wide > 0.1 else { return nil }
        let x = across[0] / wide, z = across[1] / wide
        // Ahead is square to the line between the hands, level.
        center = [(left[0] + right[0]) / 2 + z * Self.ahead, (left[1] + right[1]) / 2 + Self.above, (left[2] + right[2]) / 2 - x * Self.ahead]
        yaw = atan2(-z, x)
    }

    /// It stays put while the hands only type.
    public func stillFits(_ new: PicturePlace) -> Bool {
        zip(center, new.center).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot() < Self.movedBy
    }
}
