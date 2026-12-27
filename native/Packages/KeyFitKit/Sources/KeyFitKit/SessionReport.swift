import Foundation

/// Where a camera looks from. The front camera sees the thumb tip go down to the key; the one above sees it stop.
/// The headset sees the hands in 3D and times a press by the tip's lowest height. From a side or from behind it sees how the person
/// sits, and any hand it happens to find there is never evidence about keys.
public enum CameraRole: String, Codable, CaseIterable, Sendable {
    case front, above, headset, left, right, behind

    public var title: String {
        switch self {
        case .front: "Front"
        case .above: "Above"
        case .headset: "Headset"
        case .left: "Left side"
        case .right: "Right side"
        case .behind: "Behind"
        }
    }

    public var watchesHands: Bool {
        switch self {
        case .front, .above, .headset: true
        case .left, .right, .behind: false
        }
    }
}

/// A summary of some measurements: the middle value and the middle half, or the mean and its spread.
public struct Spread: Codable, Equatable, Sendable {
    public var count: Int
    public var mean: Double
    /// Standard deviation.
    public var spread: Double
    public var median: Double
    public var lowerQuarter: Double
    public var upperQuarter: Double

    init?(_ values: [Double]) {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        count = values.count
        mean = values.reduce(0, +) / Double(values.count)
        let mean = mean
        spread = values.count > 1
            ? (values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count - 1)).squareRoot() : 0
        func quantile(_ q: Double) -> Double {
            let at = q * Double(sorted.count - 1)
            let low = Int(at.rounded(.down)), high = Int(at.rounded(.up))
            return sorted[low] + (sorted[high] - sorted[low]) * (at - Double(low))
        }
        median = quantile(0.5)
        lowerQuarter = quantile(0.25)
        upperQuarter = quantile(0.75)
    }
}

/// What one session says about each key and how well the keys separate. Built from a session folder alone.
public struct SessionReport: Codable, Equatable, Sendable {
    public struct Key: Hashable, Codable, Comparable, Sendable {
        public var row: Int
        public var col: Int
        public static func < (a: Key, b: Key) -> Bool { (a.row, a.col) < (b.row, b.col) }
    }

    /// One camera's view of one key.
    public struct View: Codable, Equatable, Sendable {
        public var camera: String
        public var role: CameraRole?
        /// Presses with a hand within 100 ms.
        public var seen: Int
        /// Milliseconds from the press to the tip's lowest point (front) or to the tip stopping (above).
        public var timingMs: Spread?
        /// Set when this view's timing cue is not to be trusted, saying why.
        public var timingWarning: String?
        public var base: Spread?
        public var middle: Spread?
        public var last: Spread?
        public var spread: Spread?
        /// Bends and spread in the frame nearest each switch click, the measured moment of actuation.
        public var atClick: Posture?
        /// This view's timing cue minus the click, per press: how far the visual guess lands from the real moment.
        public var cueMinusClickMs: Spread?
        /// The tip at the press, in picture units (x scaled by the aspect ratio).
        public var tip: [Double]?
        /// How far each press's tip lies from that mean tip, on average.
        public var tipScatter: Double?
    }

    public struct Posture: Codable, Equatable, Sendable {
        public var base: Spread?
        public var middle: Spread?
        public var last: Spread?
        public var spread: Spread?
    }

    /// What the switch's sound says about one key.
    public struct Clicks: Codable, Equatable, Sendable {
        /// Presses with a sound onset from 30 ms before to 80 ms after the electrical press.
        public var heard: Int
        /// The click's time minus the electrical press: negative when the click comes first.
        public var offsetMs: Spread?
        /// The clack (bottom-out) after the click.
        public var clackAfterClickMs: Spread?
    }

    public struct KeyResult: Codable, Equatable, Sendable {
        public var key: Key
        public var presses: Int
        public var clicks: Clicks?
        public var views: [View]
    }

    /// How clearly two keys separate in one camera: the distance between their mean tips over their scatter.
    public struct Comparison: Codable, Equatable, Sendable {
        public var first: Key
        public var second: Key
        public var camera: String
        public var tipDistance: Double
        /// Nil when neither key scattered at all.
        public var separation: Double?
    }

    public var session: String
    /// Whether both hands rested on the keyboard as if typing, as recorded for the session; nil when nobody said.
    /// Posture and tip positions are placement evidence only when this is true.
    public var typingPosture: Bool?
    public var keys: [KeyResult]
    public var comparisons: [Comparison]
    /// The firmware's debounce, read from its files when the Mac knows where they are.
    public var debounce: String?

    /// Sound onsets this far either side of an electrical press count as its click.
    public static let clickWindowMs = (before: 30.0, after: 80.0)
    /// The clack follows the click by at least this (past the click's own ringing), and at most this.
    public static let clackWindowMs = (after: 12.0, within: 80.0)
    /// A press's click is the onset within this of the offset most presses of that key agree on.
    public static let clickAgreementMs = 3.0
    /// The posture at the click comes from the nearest frame within this.
    public static let atClickWithinMs = 10.0

    /// Frames within this of a press count as seeing it.
    public static let seenWithinMs = 100.0
    /// The posture at the press comes from the nearest frame within this.
    public static let postureWithinMs = 60.0
    /// The timing searches this far either side of the press.
    public static let timingWindowMs = 250.0
}

/// The parts of the session files the report reads.
public struct SessionFrame: Sendable {
    public var macMs: Double
    /// From sessions before two-hand tracking: the one hand found, whichever it was.
    public var thumb: ThumbPosture?
    /// Every hand found; which is which comes from the camera's `HandSides`.
    public var hands: [TrackedHand]

    public init(macMs: Double, thumb: ThumbPosture?, hands: [TrackedHand] = []) {
        self.macMs = macMs
        self.thumb = thumb
        self.hands = hands
    }

    /// The thumb of the hand on `side`: from `hands` when the frame has them (nil unless exactly one hand is on that
    /// side), else the single-hand `thumb` of older sessions.
    /// Hands that know their own side (the headset's) need no `HandSides`.
    func thumb(on side: HandSides.Side?, sides: HandSides?) -> ThumbPosture? {
        guard !hands.isEmpty else { return thumb }
        guard let side else { return nil }
        if hands.allSatisfy({ $0.side != nil }) {
            let matching = hands.filter { $0.side == side }
            return matching.count == 1 ? matching[0].thumb : nil
        }
        guard let sides else { return nil }
        return sides.pick(side, from: hands)?.thumb
    }
}

public struct SessionSound: Sendable {
    public var macMs: Double
    public var loudnessDb: Double

    public init(macMs: Double, loudnessDb: Double) {
        self.macMs = macMs
        self.loudnessDb = loudnessDb
    }
}

public struct SessionPress: Sendable {
    public var key: SessionReport.Key
    public var macMs: Double

    public init(row: Int, col: Int, macMs: Double) {
        key = SessionReport.Key(row: row, col: col)
        self.macMs = macMs
    }
}

extension SessionReport {
    /// Reads `keyboard.jsonl`, one file per camera, and the roles recorded in `session.jsonl`; `roles` overrides
    /// them, for sessions recorded before roles existed.
    /// `wiring` says which half each key is on, so each press's posture comes from that hand only.
    public static func read(folder: URL, roles: [String: CameraRole] = [:], wiring: KeyboardWiring? = nil) throws -> SessionReport {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        var presses: [SessionPress] = []
        var cameras: [String: [SessionFrame]] = [:]
        var sounds: [SessionSound] = []
        var recordedRoles: [String: CameraRole] = [:]
        var recordedSides: [String: HandSides] = [:]
        var typingPosture: Bool?
        for file in files where file.pathExtension == "jsonl" {
            let name = file.deletingPathExtension().lastPathComponent
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                guard let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
                switch (name, object["kind"] as? String) {
                case ("keyboard", "key"?):
                    if object["pressed"] as? Bool == true, let row = object["row"] as? Int, let col = object["col"] as? Int,
                       let macMs = object["macMs"] as? Double {
                        presses.append(SessionPress(row: row, col: col, macMs: macMs))
                    }
                case ("session", "session"?):
                    for (camera, role) in object["roles"] as? [String: String] ?? [:] {
                        recordedRoles[camera] = CameraRole(rawValue: role)
                    }
                    for (camera, setup) in object["handSides"] as? [String: [String: Any]] ?? [:] {
                        if let side = (setup["rightHandOn"] as? String).flatMap(HandSides.Side.init(rawValue:)) {
                            recordedSides[camera] = HandSides(rightHandOn: side, divide: setup["divide"] as? Double ?? 0.5)
                        }
                    }
                case ("session", "posture"?):
                    typingPosture = object["typing"] as? Bool
                case (_, "sound"?):
                    if let macMs = object["macMs"] as? Double {
                        sounds.append(SessionSound(macMs: macMs, loudnessDb: object["loudnessDb"] as? Double ?? 0))
                    }
                case (_, "frame"?) where name != "keyboard" && name != "session":
                    guard let macMs = object["macMs"] as? Double else { continue }
                    let thumb = (object["thumb"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                        .flatMap { try? JSONDecoder().decode(ThumbPosture.self, from: $0) }
                    let hands = (object["hands"] as? [Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                        .flatMap { try? JSONDecoder().decode([TrackedHand].self, from: $0) } ?? []
                    cameras[name, default: []].append(SessionFrame(macMs: macMs, thumb: thumb, hands: hands))
                default:
                    break
                }
            }
        }
        var report = SessionReport(
            session: folder.lastPathComponent, presses: presses, cameras: cameras,
            roles: recordedRoles.merging(roles) { $1 }, sounds: sounds, sides: recordedSides,
            keySide: { key in wiring?.side(row: key.row, col: key.col) }
        )
        report.typingPosture = typingPosture
        return report
    }

    /// `sounds` are switch-sound onsets in Mac time, from whichever camera listened.
    public init(
        session: String, presses: [SessionPress], cameras: [String: [SessionFrame]], roles: [String: CameraRole],
        sounds: [SessionSound] = [], sides: [String: HandSides] = [:], keySide: (Key) -> HandSides.Side? = { _ in nil }
    ) {
        self.session = session
        let sortedCameras = cameras.filter { roles[$0.key]?.watchesHands ?? true }.mapValues { $0.sorted { $0.macMs < $1.macMs } }
        let sortedSounds = sounds.sorted { $0.macMs < $1.macMs }
        let byKey = Dictionary(grouping: presses, by: \.key)
        keys = byKey.keys.sorted().map { key in
            let times = byKey[key]!.map(\.macMs)
            let heard = Self.clicks(after: times, in: sortedSounds)
            let side = keySide(key)
            let views = sortedCameras.keys.sorted().map { camera in
                // Only this key's hand: frames where it cannot be told apart give no posture.
                let frames = sortedCameras[camera]!.compactMap { frame in
                    frame.thumb(on: side, sides: sides[camera]).map { SessionFrame(macMs: frame.macMs, thumb: $0) }
                }
                return Self.view(of: times, clicks: heard.map { $0?.click }, in: frames, camera: camera, role: roles[camera])
            }
            let clicks = sortedSounds.isEmpty ? nil : Clicks(
                heard: heard.compactMap { $0 }.count,
                offsetMs: Spread(zip(times, heard).compactMap { press, found in found.map { $0.click - press } }),
                clackAfterClickMs: Spread(heard.compactMap { found in found?.clack.map { $0 - found!.click } })
            )
            return KeyResult(key: key, presses: times.count, clicks: clicks, views: views)
        }
        comparisons = Self.compare(keys)
    }

    /// Each press's click, found by agreement: one switch actuates at the same offset from its electrical press every
    /// time, while room noise (several onsets a second) and a click's own ringing land anywhere. So the key's click
    /// offset is the one most presses have an onset near, and each press's click is its onset nearest that offset.
    private static func clicks(after presses: [Double], in sounds: [SessionSound]) -> [(click: Double, clack: Double?)?] {
        let candidates = presses.map { press in
            sounds.filter { $0.macMs >= press - clickWindowMs.before && $0.macMs <= press + clickWindowMs.after }
                .map { $0.macMs - press }
        }
        let offsets = candidates.flatMap { $0 }
        func agreeing(_ offset: Double) -> Int {
            candidates.filter { $0.contains { abs($0 - offset) <= clickAgreementMs } }.count
        }
        guard let agreed = offsets.max(by: { agreeing($0) < agreeing($1) }) else { return presses.map { _ in nil } }
        return zip(presses, candidates).map { press, offsets in
            guard let offset = offsets.filter({ abs($0 - agreed) <= clickAgreementMs }).min(by: { abs($0 - agreed) < abs($1 - agreed) })
            else { return nil }
            let click = press + offset
            let clack = sounds.first { $0.macMs >= click + clackWindowMs.after && $0.macMs <= click + clackWindowMs.within }?.macMs
            return (click, clack)
        }
    }

    private static func posture(_ postures: [ThumbPosture]) -> Posture? {
        postures.isEmpty ? nil : Posture(
            base: Spread(postures.map(\.flexion.base)), middle: Spread(postures.map(\.flexion.middle)),
            last: Spread(postures.map(\.flexion.last)), spread: Spread(postures.map(\.spread))
        )
    }

    private static func view(of presses: [Double], clicks: [Double?], in frames: [SessionFrame], camera: String, role: CameraRole?) -> View {
        func near(_ time: Double, within: Double) -> SessionFrame? {
            frames.lazy.filter { abs($0.macMs - time) <= within }.min { abs($0.macMs - time) < abs($1.macMs - time) }
        }
        var seen = 0
        var timings: [Double] = []
        var cueMinusClick: [Double] = []
        var atClick: [ThumbPosture] = []
        var postures: [ThumbPosture] = []
        for (press, click) in zip(presses, clicks) {
            if near(press, within: seenWithinMs) != nil { seen += 1 }
            if let click, let frame = near(click, within: atClickWithinMs), let thumb = frame.thumb { atClick.append(thumb) }
            let before = timings.count
            defer {
                if let click, timings.count > before { cueMinusClick.append(press + timings.last! - click) }
            }
            if let frame = near(press, within: postureWithinMs), let thumb = frame.thumb { postures.append(thumb) }
            let window = frames.filter { abs($0.macMs - press) <= timingWindowMs }
            guard window.count >= 5, let role else { continue }
            switch role {
            case .front:
                if let lowest = window.max(by: { $0.thumb!.tip[1] < $1.thumb!.tip[1] }) { timings.append(lowest.macMs - press) }
            case .headset:
                // The tip's third coordinate is its height in the headset's world.
                if let lowest = window.filter({ $0.thumb!.tip.count > 2 }).min(by: { $0.thumb!.tip[2] < $1.thumb!.tip[2] }) {
                    timings.append(lowest.macMs - press)
                }
            case .above:
                let speeds = zip(window, window.dropFirst()).compactMap { a, b -> (Double, Double)? in
                    let dt = b.macMs - a.macMs
                    guard dt > 0 else { return nil }
                    let ta = a.thumb!.tip, tb = b.thumb!.tip
                    return (hypot(tb[0] - ta[0], tb[1] - ta[1]) / dt, b.macMs)
                }
                if let stop = speeds.min(by: { $0.0 < $1.0 }) { timings.append(stop.1 - press) }
            case .left, .right, .behind: break
            }
        }
        var view = View(camera: camera, role: role, seen: seen, timingMs: Spread(timings))
        view.atClick = posture(atClick)
        view.cueMinusClickMs = Spread(cueMinusClick)
        switch role {
        case .above?: view.timingWarning = "unreliable: the slowest moment near the press is often the thumb resting before it"
        case .front?, .headset?: view.timingWarning = "unreliable until checked against the switch click"
        case .left?, .right?, .behind?, nil: break
        }
        view.base = Spread(postures.map(\.flexion.base))
        view.middle = Spread(postures.map(\.flexion.middle))
        view.last = Spread(postures.map(\.flexion.last))
        view.spread = Spread(postures.map(\.spread))
        if !postures.isEmpty {
            let tips = postures.map(\.tip)
            // Split up: CI's compiler gave up type-checking this as one expression.
            let dimensions = tips.map(\.count).min() ?? 0
            let count = Double(tips.count)
            var mean: [Double] = []
            for axis in 0 ..< dimensions {
                let total: Double = tips.reduce(0) { $0 + $1[axis] }
                mean.append(total / count)
            }
            view.tip = mean
            view.tipScatter = tips.map { distance($0, mean) }.reduce(0, +) / Double(tips.count)
        }
        return view
    }

    /// Every pair of keys, in every camera that saw both at least three times.
    private static func compare(_ keys: [KeyResult]) -> [Comparison] {
        var comparisons: [Comparison] = []
        for (i, first) in keys.enumerated() {
            for second in keys.dropFirst(i + 1) {
                for a in first.views {
                    guard let b = second.views.first(where: { $0.camera == a.camera }),
                          let tipA = a.tip, let tipB = b.tip, let scatterA = a.tipScatter, let scatterB = b.tipScatter,
                          (a.base?.count ?? 0) >= 3, (b.base?.count ?? 0) >= 3
                    else { continue }
                    let distance = Self.distance(tipA, tipB)
                    let scatter = (scatterA + scatterB) / 2
                    comparisons.append(Comparison(
                        first: first.key, second: second.key, camera: a.camera, tipDistance: distance,
                        separation: scatter > 0 ? distance / scatter : nil
                    ))
                }
            }
        }
        return comparisons
    }

    /// Straight-line distance over the axes both tips have: two in a picture, three in the headset's world.
    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }
}
