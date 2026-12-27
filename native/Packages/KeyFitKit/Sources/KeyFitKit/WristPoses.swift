import SwiftUI

/// The wrist check's poses, and when a person is in one: the hands decide when it moves on, not a clock.
public enum WristPose: String, Codable, CaseIterable, Sendable {
    case straight, outward, inward

    public var title: String {
        switch self {
        case .straight: "Straight"
        case .outward: "Bend out"
        case .inward: "Bend in"
        }
    }

    /// Where the outline sits, in degrees toward the little finger.
    public var goal: Double {
        switch self {
        case .straight: 0
        case .outward: 12
        case .inward: -7
        }
    }

    /// Whether a hand `degrees` from its own straight is on the outline, as near as the eye can tell: a looser rule took a
    /// hand that was plainly beside it.
    public func holds(_ degrees: Double) -> Bool { abs(degrees - goal) <= 3 }
}

/// Follows both wrists through the poses.
public struct WristPoseRun: Sendable {
    /// A pose counts once both hands have been in it, moving less than `stillDegrees`, for this long.
    public static let holdMs = 1000.0
    static let stillDegrees = 4.0

    public static let poses: [WristPose] = [.straight, .outward, .straight, .inward]
    public private(set) var done = 0
    /// Each hand's own straight, from the first pose: the headset's zero is what is being checked.
    private var straight: [HandSides.Side: Double] = [:]
    private var recent: [HandSides.Side: [(ms: Double, degrees: Double)]] = [:]

    public init() {}

    public var pose: WristPose? { done < Self.poses.count ? Self.poses[done] : nil }

    /// A hand's bend from its own straight, once that is known.
    public func shown(_ side: HandSides.Side) -> Double? {
        recent[side]?.last.map { $0.degrees - (straight[side] ?? $0.degrees) }
    }

    public mutating func add(_ side: HandSides.Side, degrees: Double, ms: Double) {
        recent[side, default: []].append((ms, degrees))
    }

    /// Forgets readings older than a hold. Returns true when the pose has just been held.
    public mutating func check(ms: Double) -> Bool {
        guard let pose else { return false }
        for side in HandSides.Side.allCases { recent[side]?.removeAll { $0.ms < ms - Self.holdMs - 100 } }
        for side in HandSides.Side.allCases {
            guard let readings = recent[side], let first = readings.first, let last = readings.last, first.ms <= ms - Self.holdMs * 0.9, ms - last.ms < 300
            else { return false }
            // Seen all the while, and on the outline all the while.
            guard zip(readings, readings.dropFirst()).allSatisfy({ $1.ms - $0.ms < 200 }) else { return false }
            let degrees = readings.map(\.degrees)
            guard degrees.max()! - degrees.min()! <= Self.stillDegrees else { return false }
            if let zero = straight[side], !degrees.allSatisfy({ pose.holds($0 - zero) }) { return false }
        }
        if straight.isEmpty {
            for (side, readings) in recent { straight[side] = readings.map(\.degrees).sorted()[readings.count / 2] }
        }
        done += 1
        recent = recent.mapValues { [$0.last!] }
        return true
    }
}

/// Both hands from above as they are now, and an outline of where they should be.
public struct WristPicture: Codable, Equatable, Sendable {
    /// Degrees toward the little finger; nil for a hand the headset cannot see.
    public var left: Double?
    public var right: Double?
    public var goal: Double
    /// The pose was just held.
    public var held: Bool

    public init(left: Double?, right: Double?, goal: Double, held: Bool) {
        self.left = left
        self.right = right
        self.goal = goal
        self.held = held
    }
}

public struct WristPictureView: View {
    let picture: WristPicture

    public init(picture: WristPicture) { self.picture = picture }

    public var body: some View {
        Canvas { context, size in
            let unit = min(size.height / 3.4, size.width / 6)
            for (side, now) in [(HandSides.Side.left, picture.left), (.right, picture.right)] {
                let out = side == .left ? -1.0 : 1.0
                let wrist = CGPoint(x: size.width / 2 + out * unit * 1.5, y: size.height * 0.66)
                let arm = Path(roundedRect: CGRect(x: wrist.x - unit * 0.28, y: wrist.y, width: unit * 0.56, height: size.height), cornerRadius: unit * 0.2)
                context.fill(arm, with: .color(.gray.opacity(now == nil ? 0.2 : 0.55)))
                let goal = hand(unit, thumb: -out).applying(turned(picture.goal * out, about: wrist))
                if let now {
                    context.fill(hand(unit, thumb: -out).applying(turned(now * out, about: wrist)), with: .color(picture.held ? .green : .gray.opacity(0.8)))
                }
                context.stroke(goal, with: .color(picture.held ? .green : .orange), style: StrokeStyle(lineWidth: 4, dash: [12, 8]))
                if now == nil { context.draw(Text("?").font(.system(size: unit, weight: .bold)), at: CGPoint(x: wrist.x, y: wrist.y - unit * 0.8)) }
            }
        }
    }

    private func turned(_ degrees: Double, about point: CGPoint) -> CGAffineTransform {
        CGAffineTransform(translationX: point.x, y: point.y).rotated(by: degrees * .pi / 180)
    }

    /// A hand pointing up from its wrist at the origin; `thumb` is the side the thumb is on.
    private func hand(_ unit: CGFloat, thumb: Double) -> Path {
        var path = Path(roundedRect: CGRect(x: -unit * 0.42, y: -unit * 0.95, width: unit * 0.84, height: unit), cornerRadius: unit * 0.2)
        for (i, length) in [0.72, 0.85, 0.8, 0.6].enumerated() {
            let x = thumb * (0.31 - Double(i) * 0.207)
            path = path.union(Path(roundedRect: CGRect(x: unit * (x - 0.09), y: -unit * (0.85 + length), width: unit * 0.18, height: unit * (length + 0.2)), cornerRadius: unit * 0.09))
        }
        let digit = Path(roundedRect: CGRect(x: -unit * 0.1, y: -unit * 0.7, width: unit * 0.2, height: unit * 0.75), cornerRadius: unit * 0.1)
            .applying(CGAffineTransform(translationX: thumb * unit * 0.34, y: -unit * 0.3).rotated(by: thumb * 0.7))
        return path.union(digit)
    }
}
