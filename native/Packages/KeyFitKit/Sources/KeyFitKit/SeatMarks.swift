/// The angles on the live side picture, and whether each is right: over the last two seconds or so, since a single look at the head wanders by 5 degrees
/// and one at the wrist has jumped by 40 with nobody moving. Stricter about the head than the figure, which speaks up while someone types.
public struct SeatMarks: Equatable, Sendable {
    public enum Part: CaseIterable, Sendable {
        /// Degrees from straight above the shoulder, from hanging, the bend itself, from level, and from straight.
        case head, upperArm, elbow, forearm, wrist

        var target: SeatGuide.Target {
            switch self {
            case .head: .head
            case .upperArm: .upperArm
            case .elbow: .elbow
            case .forearm: .forearm
            case .wrist: .wrist
            }
        }

        /// Past its range by this much before it is called wrong; back inside the range it is right again. The camera was mostly within 7 degrees of a
        /// worn headset at the wrist, at 226 moments of one day (December 27).
        var slack: Double { self == .wrist ? 5 : self == .head ? 2 : 3 }
    }

    public enum Side: Equatable, Sendable { case right, over, under }

    static let looks = 30, atLeast = 5

    public private(set) var degrees: [Part: Double] = [:]
    public private(set) var sides: [Part: Side] = [:]
    private var latest: [Part: [Double]] = [:]

    public init() {}

    public mutating func add(_ body: BodyPoints?, wristUp: Double?, camera: CameraRole) {
        for part in Part.allCases {
            var value = body.flatMap { SeatGuide.measure(part.target, $0, wristUp: wristUp, camera: camera) }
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
            let middle = values.sorted()[values.count / 2], range = part.target.range!
            degrees[part] = middle
            // A head behind the shoulder is how it sits on a back that leans back.
            if range.contains(middle) || part == .head && middle < range.lowerBound { sides[part] = .right }
            else if middle > range.upperBound + part.slack { sides[part] = .over }
            else if middle < range.lowerBound - part.slack { sides[part] = .under }
            else { sides[part] = sides[part] ?? .right }
        }
    }
}
