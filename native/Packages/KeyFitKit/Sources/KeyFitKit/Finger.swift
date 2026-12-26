/// The five fingers of MediaPipe's 21-point hand, with the one color each finger has everywhere in KeyFit: the live
/// camera overlay now, the finger lessons later.
public enum Finger: Int, CaseIterable, Sendable {
    case thumb, index, middle, ring, pinky

    /// The finger's points from its base to its tip; the thumb's chain starts at the wrist.
    public var joints: [Int] {
        switch self {
        case .thumb: [0, 1, 2, 3, 4]
        case .index: [5, 6, 7, 8]
        case .middle: [9, 10, 11, 12]
        case .ring: [13, 14, 15, 16]
        case .pinky: [17, 18, 19, 20]
        }
    }

    /// The finger's color as 0xRRGGBB. None is red: red means a mistake.
    public var rgb: UInt32 {
        switch self {
        case .thumb: 0xFFD60A
        case .index: 0xFF9500
        case .middle: 0x30D158
        case .ring: 0x0A84FF
        case .pinky: 0xBF5AF2
        }
    }

    /// The finger a point belongs to; nil for the wrist, which belongs to the palm.
    public static func of(joint: Int) -> Finger? {
        allCases.first { $0.joints.dropFirst($0 == .thumb ? 1 : 0).contains(joint) }
    }

    /// The bones along this finger, as pairs of point indices.
    public var bones: [(Int, Int)] { Array(zip(joints, joints.dropFirst())) }

    /// The palm's outline: wrist to the index and pinky knuckles, and across the knuckles.
    public static let palmBones: [(Int, Int)] = [(0, 5), (5, 9), (9, 13), (13, 17), (0, 17)]
}
