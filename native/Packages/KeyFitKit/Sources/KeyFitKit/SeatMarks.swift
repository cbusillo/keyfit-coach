import Foundation

/// The joints and angles on the live side picture, settled over about a second: the lines, the numbers and the colors all come from the same places, so
/// they never disagree, and a joint missed in a picture or two changes nothing. Closer about the head than the figure, which speaks up while someone types.
public struct SeatMarks: Equatable, Sendable {
    public enum Part: CaseIterable, Sendable {
        /// Degrees from straight above the shoulder, from hanging, the bend itself, and from level.
        case head, upperArm, elbow, forearm

        var target: SeatGuide.Target {
            switch self {
            case .head: .head
            case .upperArm: .upperArm
            case .elbow: .elbow
            case .forearm: .forearm
            }
        }

        var joints: [BodyPoints.Joint] {
            switch self {
            case .head: [.ear, .shoulder]
            case .upperArm: [.shoulder, .elbow]
            case .elbow: [.shoulder, .elbow, .wrist]
            case .forearm: [.elbow, .wrist]
            }
        }

        /// Orange outside these, with nothing on top: the picture is for finding a better position. The figure in a lesson has its own, wider ones (SeatJudge).
        /// Which are published and which KeyFit's own is in docs/design.md.
        var limits: ClosedRange<Double> {
            switch self {
            // A head behind the shoulder is how it sits on a back that leans back.
            case .head: -.infinity ... 5
            case .upperArm: -8 ... 15
            case .elbow: 90 ... 120
            case .forearm: -8 ... 8
            }
        }

        /// Half a degree either way of its limit the color stays what it was. Whole degrees are shown, so only the limit itself is ever seen in both colors:
        /// with more, an orange 4 stood beside a limit of 5.
        static let edge = 0.5
    }

    public enum Side: Equatable, Sendable { case right, over, under }

    /// A joint not seen for this long is grey, and for the second gone.
    static let heldMs = 1000.0, goneMs = 4000.0
    static let settleMs = 1000.0, atLeast = 3

    private struct Seen: Equatable, Sendable {
        var ms: Double
        var at: [Double]
    }

    /// Where each joint is, as shares of the picture; those only just lost as well.
    public private(set) var joints: [BodyPoints.Joint: [Double]] = [:]
    /// Those held from a while ago.
    public private(set) var held: Set<BodyPoints.Joint> = []
    public private(set) var degrees: [Part: Double] = [:]
    /// nil where it cannot be told now.
    public private(set) var sides: [Part: Side] = [:]
    private var seen: [BodyPoints.Joint: [Seen]] = [:]
    private var tall = 1.0

    public init() {}

    public mutating func add(_ body: BodyPoints?, camera: CameraRole, ms: Double) {
        if let body { tall = body.tall }
        for joint in [BodyPoints.Joint.ear, .shoulder, .elbow, .wrist] {
            var looks = seen[joint] ?? []
            // Behind hair or a headset's band the ear is a guess.
            if let at = body?.points[joint], joint != .ear || (body?.earSureness ?? 0) >= BodyPoints.earGuessed { looks.append(Seen(ms: ms, at: at)) }
            // While it is missed its last looks stay.
            let last = looks.last?.ms ?? -.infinity
            // Seen seldom, its last few serve, however far apart.
            looks = Array(looks.enumerated().filter { i, look in look.ms >= last - Self.settleMs || i >= looks.count - Self.atLeast && look.ms >= last - Self.goneMs }.map(\.element))
            seen[joint] = looks
            guard looks.count >= Self.atLeast, ms - last < Self.goneMs else {
                joints[joint] = nil
                held.remove(joint)
                continue
            }
            joints[joint] = [0, 1].map { i in looks.map { $0.at[i] }.sorted()[looks.count / 2] }
            if ms - last > Self.heldMs { held.insert(joint) } else { held.remove(joint) }
        }
        let settled = BodyPoints(points: joints, tall: tall, earSureness: 1)
        for part in Part.allCases {
            let value = part.joints.allSatisfy { joints[$0] != nil } ? Self.measure(part, settled, camera: camera) : nil
            degrees[part] = value
            guard let value, part.joints.allSatisfy({ !held.contains($0) }) else {
                sides[part] = nil
                continue
            }
            let limits = part.limits
            if value > limits.upperBound + Part.edge { sides[part] = .over } else if value < limits.lowerBound - Part.edge { sides[part] = .under }
            else if value < limits.upperBound - Part.edge, value > limits.lowerBound + Part.edge { sides[part] = .right } else { sides[part] = sides[part] ?? .right }
        }
    }

    private static func measure(_ part: Part, _ body: BodyPoints, camera: CameraRole) -> Double? {
        // SeatGuide asks for the elbow with the head, to have an arm to measure by.
        guard part == .head, let ear = body.points[.ear], let shoulder = body.points[.shoulder] else { return SeatGuide.measure(part.target, body, camera: camera) }
        return SideView(ear: ear[0], shoulder: shoulder[0], upperArm: 1, earDown: ear[1] * body.tall, shoulderDown: shoulder[1] * body.tall).headDegrees(forward: camera == .left ? -1 : 1)
    }
}
