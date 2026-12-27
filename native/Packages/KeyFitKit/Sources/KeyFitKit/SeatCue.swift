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

/// How the person sat once led into sitting well, and in the ways shown beside it: examples to try the judge on. Nothing is judged by it.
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

    /// What is put right first: the whole body, which takes the head along; then the rest of it; then the arms, which mostly follow.
    var order: Int { self == .moveBack ? 2 : self == .headBack || self == .sitTaller || self == .shouldersDown ? 1 : 0 }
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

/// How tall someone sits, learned while they type and never asked for: no standard gives an angle for a rounded back or raised shoulders, so those are told
/// by the person's own body. Its limits come from two rounds of
/// examples; a third, which they were not made from, was told right, the slouch only just (December 27, 2026).
public struct SeatOwn: Equatable, Sendable {
    /// About thirty seconds. The tallest they have held for that long, not the average, or a long slouch would come to count as normal.
    static let window = 15
    /// In upper arms: this far under their tallest is slouching, and this much nearer the ear is raised shoulders.
    static let slouch = 0.045, raised = 0.05
    /// The neck is taken only from when they sat about this tall: it gets longer in a slouch, which then made sitting tall look like raised shoulders.
    static let near = 0.02
    /// Lower than any slouch: the chair was, or someone else sits there. It begins anew.
    static let another = 0.2

    private var recent: [SeatLook] = []
    private var held: [(height: Double, neck: Double)] = []
    private var lastMs: Double?
    public private(set) var tallest: Double?
    public private(set) var neck: Double?
    /// How sure the ear was then.
    public private(set) var ear = 0.0

    public init() {}

    public static func == (a: SeatOwn, b: SeatOwn) -> Bool { a.tallest == b.tallest && a.neck == b.neck && a.recent == b.recent }

    private static func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    /// Only from someone typing, whose hands are on the keys: standing up would be the tallest of all.
    public mutating func learn(_ look: SeatLook, ms: Double) {
        if let lastMs, ms - lastMs > SeatCue.gapMs { recent = [] }
        guard look.ear >= BodyPoints.earGuessed, let forearm = look.forearm, abs(forearm) < SeatJudge.onKeys else { return }
        lastMs = ms
        recent = (recent + [look]).suffix(Self.window)
        guard recent.count == Self.window else { return }
        let arm = Self.middle(recent.map(\.view.upperArm)), height = -Self.middle(recent.map(\.view.earDown)) / arm
        if let tallest, tallest - height > Self.another { held = [] }
        held.append((height, Self.middle(recent.map { $0.view.shoulderDown - $0.view.earDown }) / arm))
        let top = held.map(\.height).max()!
        held.removeAll { $0.height < top - Self.near }
        if top == height { ear = Self.middle(recent.map(\.ear)) }
        (tallest, neck) = (top, held.map(\.neck).max()!)
    }

    /// How far under their tallest the ear is, and how much nearer the shoulder is to it, in upper arms. nil until it has been learned.
    public func off(_ look: SeatLook) -> (down: Double, shoulders: Double)? {
        guard let tallest, let neck else { return nil }
        let arm = Self.middle((recent + [look]).map(\.view.upperArm))
        return (tallest + look.view.earDown / arm, neck - (look.view.shoulderDown - look.view.earDown) / arm)
    }
}

/// How someone sits against the ranges in SeatGuide.Target, which come from OSHA's words. Where they are in the picture is never a fault. Slouching and
/// raised shoulders have no such range and are told by SeatOwn. The back's angle needs the hip, which is not known well enough: it is not judged at all.
public struct SeatJudge: Sendable {
    /// Past a range by this much before anything is said: the points themselves wander about this far.
    static let slackDegrees = 3.0
    /// The head, in degrees ahead of the shoulder: while someone types only a clear miss is worth saying, so it is later here than on the live picture. In a
    /// lesson it is SeatSteps.headLimit. Right again a little inside it.
    public static let clearlyAhead = 18.0
    static let headInside = 2.0
    /// Within this share of its limit, something judged against the person's own body is right again.
    static let back = 0.85
    /// A forearm steeper than this is not on the keys: at the face, it was told to come down.
    static let onKeys = 30.0
    static let earLooks = 5

    private let forward: Double
    public private(set) var own = SeatOwn()
    private var ears: [Double] = []

    public let headLimit: Double

    public init(camera: CameraRole, headLimit: Double = Self.clearlyAhead) {
        forward = camera == .left ? -1 : 1
        self.headLimit = headLimit
    }

    /// The head, in degrees, where the ear is seen well enough.
    public func head(_ look: SeatLook) -> Double? { look.ear >= BodyPoints.earGuessed ? look.view.headDegrees(forward: forward) : nil }

    /// Someone typing: it learns from the look as well.
    public mutating func add(_ look: SeatLook, ms: Double) -> [SeatFix: Double] {
        ears = (ears + [look.ear]).suffix(Self.earLooks)
        own.learn(look, ms: ms)
        return off(look, ear: ears.sorted()[ears.count / 2])
    }

    /// How far off each is: at 0 or less it is right, from 1 it is wrong, and between them it stays what it was. What cannot be told is left out.
    public func off(_ look: SeatLook, ear: Double? = nil) -> [SeatFix: Double] {
        var off: [SeatFix: Double] = [:]
        // In sight, or as well as when their height was learned: hair may lie over it the whole time.
        let ear = ear ?? look.ear, seesEar = ear >= max(BodyPoints.earGuessed, min(BodyPoints.earInSight, own.ear - 0.05))
        // Behind the shoulder is how a head sits on a back that leans back a little, which is as good as upright.
        if seesEar { off[.headBack] = (look.view.headDegrees(forward: forward) - headLimit) / Self.headInside + 1 }
        if let elbow = look.elbow, let forearm = look.forearm, let upper = look.upperArm, abs(forearm) < Self.onKeys {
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
        if seesEar, let own = own.off(look) {
            func share(_ value: Double, _ limit: Double) -> Double { (value / limit - Self.back) / (1 - Self.back) }
            off[.sitTaller] = share(own.down, SeatOwn.slouch)
            // The head down as well is a slouch, or a look at the keys.
            off[.shouldersDown] = share(own.shoulders, SeatOwn.raised)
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
    public var lastsMs: Double
    /// The one part that is spoken of; nil for any.
    private let only: SeatFix?
    private var since: [SeatFix: Double] = [:]
    private var lastMs: Double?

    public init(lastsMs: Double = Self.usualLastsMs, only: SeatFix? = nil) { (self.lastsMs, self.only) = (lastsMs, only) }

    /// They went out of sight: whatever it was has to last anew.
    public mutating func lost() {
        now = nil
        since = [:]
    }

    /// `off` is what SeatJudge says of a look.
    public mutating func add(_ off: [SeatFix: Double], ms: Double) {
        if let lastMs, ms - lastMs > Self.gapMs { lost() }
        lastMs = ms
        self.off = off
        for fix in SeatFix.allCases where only == nil || fix == only { since[fix] = (off[fix] ?? 0) >= 1 ? since[fix] ?? ms : nil }
        // No longer to be told is not a reason to go on asking.
        if let now, (off[now] ?? 0) <= 0 { self.now = nil }
        guard now == nil else { return }
        let lasting = since.filter { ms - $0.value >= lastsMs - 100 }.keys
        if let worst = lasting.max(by: { ($0.order, off[$0]!) < ($1.order, off[$1]!) }) {
            now = worst
            times[worst, default: 0] += 1
        }
    }
}
