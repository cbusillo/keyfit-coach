/// The angles on the live side picture, and whether each is right: over the last two seconds or so, since a single look at the head wanders by 5 degrees
/// with nobody moving. Not the wrist, which the camera does not measure well enough (SeatGuide.Target). Stricter about the head than the figure, which speaks up while someone types.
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

        /// Orange outside these, with nothing on top: the picture is for finding a better position. The figure in a lesson has its own, wider ones (SeatJudge).
        /// Which are published and which KeyFit's own is in docs/design.md.
        var limits: ClosedRange<Double> {
            switch self {
            // A head behind the shoulder is how it sits on a back that leans back.
            case .head: -.infinity ... 8
            case .upperArm: -10 ... 20
            case .elbow: 90 ... 120
            case .forearm: -8 ... 8
            }
        }

        /// Green again only this far inside, so the color does not flicker at the edge.
        static let inside = 2.0
    }

    public enum Side: Equatable, Sendable { case right, over, under }

    static let looks = 30, atLeast = 5

    public private(set) var degrees: [Part: Double] = [:]
    public private(set) var sides: [Part: Side] = [:]
    private var latest: [Part: [Double]] = [:]

    public init() {}

    public mutating func add(_ body: BodyPoints?, camera: CameraRole) {
        for part in Part.allCases {
            var value = body.flatMap { SeatGuide.measure(part.target, $0, camera: camera) }
            // Behind hair or a headset's band the ear is a guess.
            if part == .head, (body?.earSureness ?? 0) < BodyPoints.earGuessed { value = nil }
            var values = latest[part] ?? []
            // Not seen: the oldest look goes, until too few are left to say anything.
            if let value { values = (values + [value]).suffix(Self.looks) } else if !values.isEmpty { values.removeFirst() }
            latest[part] = values
            guard values.count >= Self.atLeast else {
                (degrees[part], sides[part]) = (nil, nil)
                continue
            }
            let middle = values.sorted()[values.count / 2], limits = part.limits
            degrees[part] = middle
            if middle > limits.upperBound { sides[part] = .over } else if middle < limits.lowerBound { sides[part] = .under }
            else if middle <= limits.upperBound - Part.inside, middle >= limits.lowerBound + Part.inside { sides[part] = .right } else { sides[part] = sides[part] ?? .right }
        }
    }
}
