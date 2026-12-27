import Foundation

/// A way of sitting to put right, as seen from the side.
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
    /// Where the elbow was, across and down in widths of the picture; nil from before it was kept.
    public var elbow: [Double]?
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

/// One thing about how the person sits, once it has lasted: whichever is the most off. Against the position they showed or, without one, how
/// they sat as the lesson began. For leaning it agreed with 27 of 28 saved pictures labelled by eye.
public struct SeatCue: Sendable {
    /// Back within this share of its limit clears it.
    static let back = 0.85
    /// Rising this far with the head is sitting taller, not raising the shoulders.
    static let tallerIsFine = 0.02
    /// On a saved lesson two seconds gave the same alerts as five, only sooner; a glance down can take one or two.
    public static let usualLastsMs = 3000.0
    public static let startMs = 28_000.0
    static let enoughToStart = 5
    /// Unseen for this long, nothing is known of how they sit.
    public static let gapMs = 8000.0

    public private(set) var now: Seat?
    /// How often each came on.
    public private(set) var times: [Seat: Int] = [:]
    public private(set) var off: SeatOff?
    private let camera: CameraRole
    private let lastsMs: Double
    private var good: GoodSeat?
    private var start: [SideView] = []
    private var firstMs: Double?
    private var since: [Seat: Double] = [:]
    private var lastMs: Double?
    private var ears: [Double] = []

    public init(camera: CameraRole, good: GoodSeat? = nil, lastsMs: Double = Self.usualLastsMs) {
        self.camera = camera
        self.good = good
        self.lastsMs = lastsMs
    }

    /// They went out of sight: whatever it was has to last anew.
    public mutating func lost() {
        now = nil
        since = [:]
    }

    /// `ear`: how sure the ear is. Guessed at, as under a headset's band, it says nothing about slouching or the shoulders.
    public mutating func add(_ view: SideView, ear: Double = 1, ms: Double) {
        ears = (ears + [ear]).suffix(5)
        if let lastMs, ms - lastMs > Self.gapMs { lost() }
        lastMs = ms
        guard let good else {
            firstMs = firstMs ?? ms
            start.append(view)
            if start.count >= Self.enoughToStart, ms - firstMs! >= Self.startMs - 5000 { good = GoodSeat(view: SideView.middle(start)!, hand: [0, 0], limits: [:]) }
            return
        }
        let off = SeatOff(view, from: good.view, camera: camera)
        self.off = off
        let seesEar = good.trusts(ear: ears.sorted()[ears.count / 2])
        /// How far off, or nothing where it cannot be told.
        func counted(_ seat: Seat) -> Double {
            switch seat {
            case .leaning: seesEar ? off.leaning : off.shoulderIn
            case .slouching: seesEar ? off.slouching : 0
            case .shouldersUp: seesEar && off.taller < Self.tallerIsFine ? off.shouldersUp : 0
            }
        }
        for seat in Seat.allCases {
            if counted(seat) >= good.limit(seat) { since[seat] = since[seat] ?? ms } else { since[seat] = nil }
        }
        // Forward and down go together, so both have to be back.
        let same: [Seat] = now == .shouldersUp ? [.shouldersUp] : [.leaning, .slouching]
        if now != nil, same.allSatisfy({ counted($0) < Self.back * good.limit($0) }) { now = nil }
        guard now == nil else { return }
        let lasting = since.filter { ms - $0.value >= lastsMs - 100 }.keys
        if let worst = lasting.max(by: { counted($0) / good.limit($0) < counted($1) / good.limit($1) }) {
            let seat = worst == .shouldersUp || counted(.leaning) < good.limit(.leaning) ? worst : off.shoulderDrop >= SeatOff.slouchDrop * counted(.leaning) ? .slouching : .leaning
            now = seat
            times[seat, default: 0] += 1
        }
    }
}
