import Foundation

/// A way of sitting that someone shows, as seen from the side, so what is theirs can be told from sitting well.
public enum Seat: String, Codable, CaseIterable, Sendable {
    /// In toward the desk. Leaning and a rolling chair look alike here, and are put right alike.
    case leaning
    /// Sunk in the chair, or the head dropped.
    case slouching
    case shouldersUp
}

/// How far each is off against a good position, in upper arms.
public struct SeatOff: Equatable, Sendable {
    public var leaning, slouching, shouldersUp: Double
    /// The shoulder alone, toward the desk.
    public var shoulderIn: Double
    /// How far the shoulder came down.
    public var shoulderDrop: Double
    /// How far the ear went up: taller than when the position was shown, which is never a fault.
    public var taller: Double
    /// Slouching brings someone forward too. Shown both ways, the shoulder dropped 0.41 to 0.75 of the way forward in a slouch and 0.16 to 0.22 in a lean.
    static let slouchDrop = 0.3

    public init(_ view: SideView, from good: SideView, camera: CameraRole) {
        let forward = camera == .left ? -1.0 : 1.0
        leaning = min(view.shoulder - good.shoulder, view.ear - good.ear) * forward / good.upperArm
        shoulderIn = (view.shoulder - good.shoulder) * forward / good.upperArm
        // The ear goes down in both, and in neither of the others: leaning in lifted it a little in the picture.
        slouching = (view.earDown - good.earDown) / good.upperArm
        // The shoulder comes up and the ear does not come with it.
        let shoulderUp = (good.shoulderDown - view.shoulderDown) / good.upperArm, earUp = (good.earDown - view.earDown) / good.upperArm
        shouldersUp = min(shoulderUp, shoulderUp - earUp)
        shoulderDrop = -shoulderUp
        taller = earUp
    }

    public subscript(_ seat: Seat) -> Double {
        switch seat {
        case .leaning: leaning
        case .slouching: slouching
        case .shouldersUp: shouldersUp
        }
    }
}

/// How the person sits well, from when they showed it, and how far off each counts.
public struct GoodSeat: Codable, Equatable, Sendable {
    public var view: SideView
    /// Where the near hand was, on the keys: across and down, in widths of the picture. It tells a moved camera or keyboard from a moved person.
    public var hand: [Double]
    public var limits: [String: Double]
    /// How sure the ear was then: a headset's band covers it.
    public var earSureness: Double?
    /// How the camera was aimed. Everything here is a place in its picture, so at another lens or zoom it says nothing.
    public var lens: CaptureSettings.Lens?
    public var zoom: Double?

    public func fits(_ settings: CaptureSettings?) -> Bool {
        guard let lens, let zoom, let settings else { return true }
        return settings.lens == lens && abs(settings.zoom - zoom) < 0.01
    }

    /// Before anyone has shown anything. Leaning is from labelled pictures of two lessons; the others lie well outside how far someone sitting
    /// well strayed in them, 3 of 100 upper arms.
    public static let usual: [Seat: Double] = [.leaning: 0.084, .slouching: 0.06, .shouldersUp: 0.05]
    /// Never tighter than this: it would answer to the picture's own unrest.
    static let tightest = 0.04

    public init(view: SideView, hand: [Double], limits: [String: Double], earSureness: Double? = nil) {
        self.earSureness = earSureness
        self.view = view
        self.hand = hand
        self.limits = limits
    }

    public func limit(_ seat: Seat) -> Double { limits[seat.rawValue] ?? Self.usual[seat]! }

    /// Whether the ear is seen well enough to be judged by: in sight, or as well as when the position was shown.
    public func trusts(ear sureness: Double) -> Bool { sureness >= min(BodyPoints.earInSight, (earSureness ?? 1) - 0.05) }

    /// Whether the keyboard is still where it was in the picture. If not, the camera or the keyboard has been moved, and the position says nothing.
    public func holds(hand now: [Double]) -> Bool { hypot(now[0] - hand[0], now[1] - hand[1]) / view.upperArm < 0.15 }

    /// Someone showing how they sit well (nil) and each other way. Which ones cannot be told from sitting well is said, and keeps its usual limit.
    public static func shown(_ looks: [(seat: Seat?, view: SideView, hand: [Double])], earSureness: Double? = nil, camera: CameraRole) -> (good: GoodSeat, unclear: [Seat])? {
        let tall = looks.filter { $0.seat == nil }
        guard tall.count >= 8, let view = SideView.middle(tall.map(\.view)) else { return nil }
        func part(_ values: [Double], _ share: Double) -> Double { values.sorted()[min(values.count - 1, Int(Double(values.count) * share))] }
        var limits: [String: Double] = [:], unclear: [Seat] = []
        for seat in Seat.allCases {
            let well = part(tall.map { SeatOff($0.view, from: view, camera: camera)[seat] }, 0.95)
            let off = looks.filter { $0.seat == seat }.map { SeatOff($0.view, from: view, camera: camera)[seat] }
            guard off.count >= 4, part(off, 0.25) > well + 0.02 else {
                unclear.append(seat)
                continue
            }
            // Nearer to sitting well than to what was shown, which is mostly more than anyone does unawares.
            limits[seat.rawValue] = min(usual[seat]!, max(tightest, well + 0.4 * (part(off, 0.25) - well)))
        }
        return (GoodSeat(view: view, hand: [part(tall.map { $0.hand[0] }, 0.5), part(tall.map { $0.hand[1] }, 0.5)], limits: limits, earSureness: earSureness), unclear)
    }
}

/// One part of the body to move, and which way.
public enum SeatFix: String, Codable, CaseIterable, Sendable {
    /// `moveBack` is the shoulders ahead of the elbows: with the hands on the keys it is the body that moves, not the arms.
    case headBack, sitTaller, shouldersDown, moveBack, upperArmBack, forearmDown, forearmUp

    /// Put right before the arms, which mostly follow from it.
    var isBody: Bool { self == .headBack || self == .sitTaller || self == .shouldersDown || self == .moveBack }
}

/// One look at how someone sits: the angles of their body, the same wherever they, the chair or the camera are, and where they are against the keys.
public struct SeatLook: Equatable, Sendable {
    public var view: SideView
    /// How sure the ear is.
    public var ear: Double
    /// Degrees: the bend at the elbow, and the slope from it to the hand, up being positive.
    public var elbow: Double?
    public var forearm: Double?
    /// Across and down in widths of the picture.
    public var hand: [Double]?

    public init(view: SideView, ear: Double = 1, elbow: Double? = nil, forearm: Double? = nil, hand: [Double]? = nil) {
        (self.view, self.ear, self.elbow, self.forearm, self.hand) = (view, ear, elbow, forearm, hand)
    }

    public init?(_ body: BodyPoints, camera: CameraRole) {
        guard let view = SideView(body) else { return nil }
        self.init(view: view, ear: body.earSureness ?? 0, elbow: body.elbowDegrees, forearm: body.forearmDegrees(camera: camera),
                  hand: body.points[.wrist].map { [$0[0], $0[1] * body.tall] })
    }

    /// The elbow ahead of the shoulder, in degrees from hanging.
    public var upperArm: Double? { elbow.flatMap { elbow in forearm.map { elbow - 90 + $0 } } }
}

/// How someone sits against the ranges in SeatGuide.Target, which are OSHA's. Where they are in the picture is never a fault. Two things have no angle
/// to be seen by, sinking in the chair and raised shoulders; those need the person's own position, and are left alone once the setup has changed.
/// The back's angle needs the hip, which is not known well enough yet: it is not judged at all.
public struct SeatJudge: Sendable {
    /// Past a range by this much before anything is said: the points themselves wander about this far.
    static let slackDegrees = 3.0, slackHead = 0.03
    /// Within this share of its limit, something judged against the person's own position is right again.
    static let back = 0.85
    /// Rising this far with the head is sitting taller, not raising the shoulders.
    static let tallerIsFine = 0.02
    /// The shoulder this much nearer to the keys or farther, up or down, in upper arms: a rolled chair or another height, not a way of sitting. Shown a
    /// slouch, it moved 0.16 at most.
    static let moved = 0.2
    static let looks = 10, settled = 6, earLooks = 5

    private let forward: Double
    private let good: GoodSeat?
    private var latest: [SeatLook] = []

    public init(camera: CameraRole, good: GoodSeat? = nil) {
        forward = camera == .left ? -1 : 1
        self.good = good
    }

    private static func middle(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.sorted()[values.count / 2] }

    /// Whether the person's own position still says anything: they sit about as far from the keys as when it was saved, and about as high.
    public var usesOwn: Bool {
        // Not until they have settled: the first looks are of someone still moving in.
        guard let good, latest.count >= Self.settled else { return false }
        let own = [(good.hand[0] - good.view.shoulder) * forward / good.view.upperArm, (good.hand[1] - good.view.shoulderDown) / good.view.upperArm]
        guard let across = Self.middle(latest.compactMap { look in look.hand.map { ($0[0] - look.view.shoulder) * forward / look.view.upperArm } }),
              let down = Self.middle(latest.compactMap { look in look.hand.map { ($0[1] - look.view.shoulderDown) / look.view.upperArm } }) else { return false }
        return abs(across - own[0]) < Self.moved && abs(down - own[1]) < Self.moved
    }

    /// How far off each is: at 0 or less it is right, from 1 it is wrong, and between them it stays what it was. What cannot be told is left out.
    public mutating func add(_ look: SeatLook) -> [SeatFix: Double] {
        latest = (latest + [look]).suffix(Self.looks)
        var off: [SeatFix: Double] = [:]
        let ear = Self.middle(latest.suffix(Self.earLooks).map(\.ear))!, seesEar = good?.trusts(ear: ear) ?? (ear >= BodyPoints.earInSight)
        // Behind the shoulder is how a head sits on a back that leans back a little, which is as good as upright.
        if seesEar { off[.headBack] = ((look.view.ear - look.view.shoulder) * forward / look.view.upperArm - SeatGuide.Target.head.range!.upperBound) / Self.slackHead }
        // A hand lifted this far is not on the keys: at the face, it was told to come down.
        if let elbow = look.elbow, let forearm = look.forearm, let upper = look.upperArm, abs(forearm) < 30 {
            func past(_ value: Double, _ range: ClosedRange<Double>) -> (over: Double, under: Double) {
                ((value - range.upperBound) / Self.slackDegrees, (range.lowerBound - value) / Self.slackDegrees)
            }
            let arm = past(upper, SeatGuide.Target.upperArm.range!), fore = past(forearm, SeatGuide.Target.forearm.range!), bend = past(elbow, SeatGuide.Target.elbow.range!)
            (off[.upperArmBack], off[.moveBack], off[.forearmDown], off[.forearmUp]) = (arm.over, arm.under, fore.over, fore.under)
            // The bend is the two together: it is put right by whichever is nearer to its own limit.
            func add(_ fix: SeatFix, _ value: Double) { off[fix] = max(off[fix]!, value) }
            add(arm.under >= fore.over ? .moveBack : .forearmDown, bend.under)
            add(arm.over >= fore.under ? .upperArmBack : .forearmUp, bend.over)
        }
        if let good, seesEar, usesOwn {
            // By height in the picture, so not after the camera has moved (GoodSeat.fits, DeviceRow.moved). Above the keys told nothing: a typing hand goes up
            // and down by as much as the ear comes down in a slouch.
            let own = SeatOff(look.view, from: good.view, camera: forward < 0 ? .left : .right)
            func share(_ seat: Seat) -> Double { (own[seat] / good.limit(seat) - Self.back) / (1 - Self.back) }
            off[.sitTaller] = share(.slouching)
            off[.shouldersDown] = own.taller < Self.tallerIsFine ? share(.shouldersUp) : 0
        }
        return off
    }
}

/// One thing about how the person sits, once it has lasted: the body before the arms, and of those whichever is the most off.
public struct SeatCue: Sendable {
    /// On a saved lesson two seconds gave the same alerts as five, only sooner; a glance down can take one or two.
    public static let usualLastsMs = 3000.0
    /// Unseen for this long, nothing is known of how they sit.
    public static let gapMs = 8000.0

    public private(set) var now: SeatFix?
    /// How often each came on.
    public private(set) var times: [SeatFix: Int] = [:]
    public private(set) var off: [SeatFix: Double] = [:]
    public private(set) var judge: SeatJudge
    private let lastsMs: Double
    private var since: [SeatFix: Double] = [:]
    private var lastMs: Double?

    public init(camera: CameraRole, good: GoodSeat? = nil, lastsMs: Double = Self.usualLastsMs) {
        judge = SeatJudge(camera: camera, good: good)
        self.lastsMs = lastsMs
    }

    /// They went out of sight: whatever it was has to last anew.
    public mutating func lost() {
        now = nil
        since = [:]
    }

    public mutating func add(_ look: SeatLook, ms: Double) {
        if let lastMs, ms - lastMs > Self.gapMs { lost() }
        lastMs = ms
        off = judge.add(look)
        for fix in SeatFix.allCases { since[fix] = (off[fix] ?? 0) >= 1 ? since[fix] ?? ms : nil }
        // No longer to be told is not a reason to go on asking.
        if let now, (off[now] ?? 0) <= 0 { self.now = nil }
        guard now == nil else { return }
        let lasting = since.filter { ms - $0.value >= lastsMs - 100 }.keys
        if let worst = lasting.max(by: { ($0.isBody ? 1 : 0, off[$0]!) < ($1.isBody ? 1 : 0, off[$1]!) }) {
            now = worst
            times[worst, default: 0] += 1
        }
    }
}

/// Whether the near wrist is straight, for the live side picture: over a second or so, since a single look has jumped by 40 degrees with nobody moving.
/// Against a worn headset at 226 moments of one day (December 27) the camera was mostly within 7 degrees, and rather low than high.
public struct WristMark: Equatable, Sendable {
    public enum Way: Equatable, Sendable { case straight, up, down }

    static let looks = 15, atLeast = 5
    /// Past the range by this much before it is called bent; back inside it is straight again.
    static let slack = 5.0

    public private(set) var way: Way?
    private var latest: [Double] = []

    public init() {}

    public mutating func add(_ wristUp: Double?) {
        // Not seen: the oldest look goes, until too few are left to say anything.
        if let wristUp { latest = (latest + [wristUp]).suffix(Self.looks) } else if !latest.isEmpty { latest.removeFirst() }
        guard latest.count >= Self.atLeast else { return way = nil }
        let bend = latest.sorted()[latest.count / 2], range = SeatGuide.Target.wrist.range!
        if range.contains(bend) { way = .straight } else if bend > range.upperBound + Self.slack { way = .up } else if bend < range.lowerBound - Self.slack { way = .down } else { way = way ?? .straight }
    }
}
