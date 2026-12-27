import ImageIO
import SwiftUI

/// Leads someone into a good position, one joint at a time, against ranges from workstation guidance; whoever does not know what good is cannot
/// show it. Where the guidance gives no number the range is KeyFit's own, and says so. All are ranges: any place in one is right.
public struct SeatGuide: Codable, Equatable, Sendable {
    public enum Target: String, Codable, CaseIterable, Sendable {
        case back, head, shoulders, upperArm, elbow, forearm, wrist

        public var words: String {
            switch self {
            case .back: "Slide your hips all the way back, and sit tall."
            case .head: "Bring your ear over your shoulder."
            case .shoulders: "Lift your shoulders, then let them drop."
            case .upperArm: "Let your upper arm hang."
            case .elbow: "Bend your elbow a little past square."
            case .forearm: "Set the height for your forearms."
            case .wrist: "Set the height for your wrists."
            }
        }

        /// OSHA's "Good Working Positions" for computer workstations, https://www.osha.gov/etools/computer-workstations/positions, read December 26,
        /// 2026. It gives a number for the elbow alone; the rest of these are what its words come to here.
        public var range: ClosedRange<Double>? {
            switch self {
            // "Back is fully supported", sitting "vertical or leaning back slightly". The hip is hidden behind an armrest, so the person says so. Hips back
            // and tall, not against the whole back: one that only leans well back would tip them away from the desk.
            case .back: nil
            // The head generally in line with the torso, no number. The ear ahead of the shoulder, in degrees from straight above it. Asked to put it in line,
            // someone had -1 to 1; typing well 4 to 9, and 0 to 11 when showing how they sit tall (December 27). RULA's 0 to 10 is the neck against the
            // back, which needs the hip, so it is not what this is.
            case .head: -5 ... 10
            // Relaxed, no number: found by lifting them and letting go.
            case .shoulders: nil
            // Hanging at the side of the body, no number. The elbow ahead of the shoulder, in degrees. Someone upright typed a lesson at -8 to 3.
            case .upperArm: -10 ... 20
            // Bent between 90 and 120 degrees: OSHA's own.
            case .elbow: 90 ... 120
            // Roughly parallel to the floor, no number. In degrees, up being positive.
            case .forearm: -10 ... 10
            // Straight and in line with the forearm, no number. In degrees, up being positive.
            case .wrist: -15 ... 15
            }
        }

        /// Judged only with the hands on the keys, which a tap on F shows: asked to straighten his wrist, someone lifted both hands off them.
        public var needsHands: Bool { self == .elbow || self == .forearm || self == .wrist }
    }

    /// How long a target is held before the next.
    public static let holdMs = 2000.0
    /// A look missing for longer than this begins the hold anew.
    static let gapMs = 1000.0
    static let lifted = 0.05

    public private(set) var done: [Target] = []
    /// Not comfortable, or out of reach: left as they are.
    public private(set) var skipped: [Target] = []
    public private(set) var value: Double?
    public private(set) var inRange = false
    private let camera: CameraRole
    private var sinceMs: Double?
    private var lastMs: Double?
    private var restNeck: [Double] = []
    private var restDown: [Double] = []
    /// The shoulders have been up.
    public private(set) var wasUp = false
    /// The neck with the shoulders let go, in upper arms; shorter than that, they have come up again.
    private var easyNeck: Double?
    public private(set) var shouldersLifted = false
    /// The last looks at everything, to see that one change has not undone another.
    private var latest: [Target: [Double]] = [:]
    private var rounds = 0

    public init(camera: CameraRole) { self.camera = camera }

    public var target: Target? { Target.allCases.first { !done.contains($0) && !skipped.contains($0) } }
    /// 0 to 1.
    public func held(ms: Double) -> Double { inRange ? min(1, max(0, (ms - (sinceMs ?? ms)) / Self.holdMs)) : 0 }

    /// The person's own word: their hips are back.
    public mutating func confirm() { if let target { finish(target) } }
    public mutating func skip() {
        guard let target else { return }
        skipped.append(target)
        reset()
    }

    /// F was tapped, so the hands are on the keys. True when that settles the target.
    public mutating func tap(ms: Double) -> Bool {
        guard let target else { return false }
        if target == .back {
            finish(target)
            return true
        }
        guard target.needsHands, inRange, let lastMs, ms - lastMs < Self.gapMs else { return false }
        finish(target)
        if self.target == nil { recheck() }
        return true
    }

    /// Armrests rise with a chair, and a desk moves the hands: what was right before may not be now. The first that is off comes back.
    private mutating func recheck() {
        guard rounds < 3 else { return }
        rounds += 1
        if let off = done.first(where: { target in
            guard let range = target.range, let value = Self.middle(latest[target] ?? []) else { return false }
            return !range.contains(value)
        }) { done.removeAll { $0 == off } }
    }

    private mutating func finish(_ target: Target) {
        done.append(target)
        reset()
    }

    private mutating func reset() { (value, inRange, sinceMs, lastMs) = (nil, false, nil, nil) }

    private static func middle(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }

    /// Returns true when the target has just been held long enough. One that needs the hands waits for the tap instead.
    public mutating func add(_ body: BodyPoints, wristUp: Double?, ms: Double) -> Bool {
        for one in Target.allCases where one.range != nil {
            if let value = Self.measure(one, body, wristUp: wristUp, camera: camera) { latest[one] = (latest[one] ?? []).suffix(4) + [value] }
        }
        guard let target, target != .back else { return false }
        if let lastMs, ms - lastMs > Self.gapMs { sinceMs = nil }
        // The middle of five looks at the wrist: a single one jumped by 40 degrees and back with nobody moving.
        guard let now = target == .wrist ? Self.middle(latest[.wrist] ?? []) : Self.measure(target, body, wristUp: wristUp, camera: camera) else { return false }
        lastMs = ms
        value = now
        let neck = Self.measure(.shoulders, body, wristUp: nil, camera: camera)
        shouldersLifted = target.needsHands && (easyNeck.flatMap { easy in neck.map { easy - $0 >= 0.04 } } ?? false)
        inRange = target == .shoulders ? dropped(body, neck: now) : target.range!.contains(now) && !shouldersLifted
        guard inRange else {
            sinceMs = nil
            return false
        }
        sinceMs = sinceMs ?? ms
        guard !target.needsHands, ms - sinceMs! >= Self.holdMs else { return false }
        if target == .shoulders { easyNeck = neck }
        finish(target)
        return true
    }

    /// Up first, then no higher than they were.
    private mutating func dropped(_ body: BodyPoints, neck: Double) -> Bool {
        guard let view = SideView(body) else { return false }
        let down = view.shoulderDown / view.upperArm
        if restNeck.count < 5 {
            restNeck.append(neck)
            restDown.append(down)
            return false
        }
        func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }
        let shorter = middle(restNeck) - neck
        if shorter >= Self.lifted { wasUp = true }
        return wasUp && shorter <= 0.015
    }

    public static func measure(_ target: Target, _ body: BodyPoints, wristUp: Double?, camera: CameraRole) -> Double? {
        let forward = camera == .left ? -1.0 : 1.0
        guard let shoulder = body.points[.shoulder] else { return nil }
        switch target {
        case .back: return nil
        case .head: return SideView(body)?.headDegrees(forward: forward)
        case .shoulders: return SideView(body).map { ($0.shoulderDown - $0.earDown) / $0.upperArm }
        case .upperArm: return body.points[.elbow].map { atan2(($0[0] - shoulder[0]) * forward, ($0[1] - shoulder[1]) * body.tall) * 180 / .pi }
        case .elbow: return body.elbowDegrees
        case .forearm: return body.forearmDegrees(camera: camera)
        case .wrist: return wristUp
        }
    }

    /// From the wrist to the middle knuckle, and from the elbow to the wrist, in centimetres: near enough to say how far a desk has to move.
    static let handCm = 9.4, forearmCm = 26.0

    /// How far the desk has to come down for the wrist or forearm to come into range, in centimetres, negative for up. The hand reaches from a resting
    /// wrist to keys of a given height, so its slope says how much too high they are.
    public var deskCm: Double? {
        guard let target, let value, let range = target.range, !range.contains(value) else { return nil }
        let to = value > range.upperBound ? range.upperBound : range.lowerBound
        func sine(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
        switch target {
        case .forearm: return Self.forearmCm * (sine(value) - sine(to))
        case .wrist:
            let arm = Self.middle(latest[.forearm] ?? []) ?? 0
            return Self.handCm * (sine(value + arm + BodyPoints.knuckleDegrees) - sine(to + arm + BodyPoints.knuckleDegrees))
        default: return nil
        }
    }

    /// The one line to read: what is off if something is, else what to do.
    public var line: String {
        guard let target else { return "" }
        if target == .back { return "Hips all the way back, sit tall, then tap F." }
        return target == .head || hint.isEmpty ? target.words : hint
    }

    /// Which way to go, in words, while it is off. A bent wrist is put right with the furniture, never by holding the hand differently.
    public var hint: String {
        guard let target else { return "" }
        if target == .back { return "Lower back on the pad. A gap behind your shoulders is fine. Then tap F." }
        if target == .shoulders { return wasUp ? "Now let them drop." : "Up toward your ears." }
        if shouldersLifted { return "Let your shoulders drop." }
        guard let value, let range = target.range else { return target.needsHands ? "Rest your hands on the keys." : "" }
        guard !inRange else { return target.needsHands ? "Good. Rest your hands on the keys and tap F." : "" }
        let high = value > range.upperBound
        func move(_ cm: Double) -> String { "about \(max(1, Int(abs(cm).rounded()))) cm. Keep your hands on the keys." }
        switch target {
        case .head: return high ? "Your head is forward." : "Your head is behind your shoulder."
        case .upperArm: return high ? "Your elbow is far forward. Bring the keyboard closer." : "Your elbow is behind you. Move the keyboard away a little."
        case .elbow: return high ? "Your arm is too straight. Bring the keyboard closer." : "Your arm is too bent. Move the keyboard away a little."
        case .forearm, .wrist:
            // The hands already hang below the elbows: then it is the keyboard that tips them back.
            if target == .wrist, high, (Self.middle(latest[.forearm] ?? []) ?? 0) < -8 { return "The keyboard tips your hands back. Lower its stands." }
            guard let cm = deskCm else { return "" }
            return (cm > 0 ? "Lower the desk or raise your chair, " : "Raise the desk or lower your chair, ") + move(cm)
        case .back, .shoulders: return ""
        }
    }
}

/// Everything on show while someone is led into their position, so the Mac and a headset show the same and either can be used alone.
public struct SeatSetup: Codable, Equatable, Sendable {
    public var words: String
    public var hint: String
    /// How far the back of their chair leans, in degrees.
    public var chair: Double
    public var guide: SeatGuide?
    /// The target was just held.
    public var held: Bool
    public var camera: CameraRole
    /// The side camera's picture with what was found in it; shown and dropped.
    public var jpeg: Data?
    public var body: BodyPoints?
    public var hand: [[Double]]?

    public init(words: String, hint: String, chair: Double, guide: SeatGuide?, held: Bool, camera: CameraRole, jpeg: Data?, body: BodyPoints?, hand: [[Double]]?) {
        self.words = words
        self.hint = hint
        self.chair = chair
        self.guide = guide
        self.held = held
        self.camera = camera
        self.jpeg = jpeg
        self.body = body
        self.hand = hand
    }
}

public struct SeatSetupView: View {
    let setup: SeatSetup
    let stop: () -> Void
    let confirm: () -> Void
    let skip: () -> Void

    public init(setup: SeatSetup, stop: @escaping () -> Void, confirm: @escaping () -> Void, skip: @escaping () -> Void) {
        self.setup = setup
        self.stop = stop
        self.confirm = confirm
        self.skip = skip
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                // One line, by the picture: what gets in the way if something does.
                Text(setup.hint.isEmpty ? setup.words : setup.hint).font(.system(size: 34, weight: .bold)).lineLimit(2).minimumScaleFactor(0.5).frame(maxHeight: .infinity, alignment: .center)
                Spacer()
                // What to aim for, in a chair like theirs. Its room is kept.
                SeatFigure(fix: nil, chair: setup.chair).opacity(setup.guide?.target == .back ? 1 : 0)
            }
            Group {
                if let jpeg = setup.jpeg, let source = CGImageSourceCreateWithData(jpeg as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    SeatGuideView(image: Image(decorative: image, scale: 1), size: CGSize(width: image.width, height: image.height), body: setup.body, hand: setup.hand, camera: setup.camera,
                                  guide: setup.guide, held: setup.held)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 16) {
                Button("Stop", action: stop).controlSize(.large)
                Spacer()
                if let target = setup.guide?.target {
                    if target == .back {
                        Button("Done", action: confirm).buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Button("Not comfortable", action: skip).controlSize(.large)
                    }
                }
            }
        }
    }
}

/// The person in the side camera's picture with their joints drawn, and a dashed line to bring one of them to, as in the wrist check: orange, and
/// green once they are there.
public struct SeatGuideView: View {
    let image: Image
    let size: CGSize
    let body_: BodyPoints?
    let hand: [[Double]]?
    let camera: CameraRole
    let guide: SeatGuide?
    /// Just held.
    let held: Bool

    public init(image: Image, size: CGSize, body: BodyPoints?, hand: [[Double]]?, camera: CameraRole, guide: SeatGuide?, held: Bool) {
        self.image = image
        self.size = size
        body_ = body
        self.hand = hand
        self.camera = camera
        self.guide = guide
        self.held = held
    }

    public var body: some View {
        image.resizable().aspectRatio(size, contentMode: .fit)
            .overlay {
                Canvas { context, area in if let body_ { draw(body_, in: area, context: &context) } }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityElement().accessibilityLabel(guide?.target?.words ?? "Your side view")
    }

    private func draw(_ body: BodyPoints, in area: CGSize, context: inout GraphicsContext) {
        let at = body.points.mapValues { CGPoint(x: $0[0] * area.width, y: $0[1] * area.height) }, forward = camera == .left ? -1.0 : 1.0
        // The hip is a guess behind the armrest, so it is not drawn.
        for (a, b) in BodyPoints.bones where a != .hip && b != .hip {
            guard let from = at[a], let to = at[b] else { continue }
            context.stroke(Path { $0.addLines([from, to]) }, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 4, lineCap: .round))
        }
        for (joint, point) in at where joint != .hip { context.fill(Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)), with: .color(.white)) }
        guard let guide, let target = guide.target, let shoulder = at[.shoulder], let elbow = at[.elbow] else { return }
        let color: Color = held || guide.inRange ? .green : .orange, arm = hypot(shoulder.x - elbow.x, shoulder.y - elbow.y)
        let dashed = StrokeStyle(lineWidth: 5, lineCap: .round, dash: [12, 10])
        /// A line of the arm's length from `point`, `degrees` ahead of straight down.
        func line(from point: CGPoint, ahead degrees: Double, length: Double) {
            let angle = degrees * .pi / 180
            context.stroke(Path { $0.addLines([point, CGPoint(x: point.x + sin(angle) * length * forward, y: point.y + cos(angle) * length)]) }, with: .color(color), style: dashed)
        }
        /// The nearest place inside the range, a little way in.
        func goal(_ value: Double) -> Double {
            guard let range = target.range else { return value }
            let inside = (range.upperBound - range.lowerBound) * 0.2
            return min(range.upperBound - inside, max(range.lowerBound + inside, value))
        }
        let slope = atan2((elbow.x - shoulder.x) * forward, elbow.y - shoulder.y) * 180 / .pi
        switch target {
        case .back: break
        case .head:
            guard let ear = at[.ear] else { return }
            let x = shoulder.x + goal(guide.value ?? 0) * arm * forward
            context.stroke(Path(ellipseIn: CGRect(x: x - arm * 0.17, y: ear.y - arm * 0.17, width: arm * 0.34, height: arm * 0.34)), with: .color(color), style: dashed)
        case .shoulders:
            // Up first, then down.
            let y = shoulder.y - (guide.wasUp ? 0 : arm * 0.16)
            context.stroke(Path { $0.addLines([CGPoint(x: shoulder.x - arm * 0.3, y: y), CGPoint(x: shoulder.x + arm * 0.3, y: y)]) }, with: .color(color), style: dashed)
        case .upperArm: line(from: shoulder, ahead: goal(guide.value ?? slope), length: arm)
        case .elbow: line(from: elbow, ahead: slope + 180 - goal(guide.value ?? 100), length: arm * 0.95)
        case .forearm: line(from: elbow, ahead: 90 + goal(guide.value ?? 0), length: arm * 0.95)
        case .wrist:
            guard let wrist = at[.wrist] else { return }
            let from = hand.map { CGPoint(x: $0[0][0] * area.width, y: $0[0][1] * area.height) } ?? wrist
            line(from: from, ahead: 90 + atan2(elbow.y - from.y, (from.x - elbow.x) * forward) * 180 / .pi, length: arm * 0.5)
        }
    }
}
