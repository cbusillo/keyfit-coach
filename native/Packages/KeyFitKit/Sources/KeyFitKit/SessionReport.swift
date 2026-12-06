import Foundation

/// Where a camera looks from. The front camera sees the thumb tip go down to the key; the one above sees it stop.
public enum CameraRole: String, Codable, CaseIterable, Sendable {
    case front, above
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
        /// The tip at the press, in picture units (x scaled by the aspect ratio).
        public var tip: [Double]?
        /// How far each press's tip lies from that mean tip, on average.
        public var tipScatter: Double?
    }

    public struct KeyResult: Codable, Equatable, Sendable {
        public var key: Key
        public var presses: Int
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
    public var thumb: ThumbPosture?

    public init(macMs: Double, thumb: ThumbPosture?) {
        self.macMs = macMs
        self.thumb = thumb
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
    public static func read(folder: URL, roles: [String: CameraRole] = [:]) throws -> SessionReport {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        var presses: [SessionPress] = []
        var cameras: [String: [SessionFrame]] = [:]
        var recordedRoles: [String: CameraRole] = [:]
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
                case ("session", "posture"?):
                    typingPosture = object["typing"] as? Bool
                case (_, "frame"?) where name != "keyboard" && name != "session":
                    guard let macMs = object["macMs"] as? Double else { continue }
                    let thumb = (object["thumb"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                        .flatMap { try? JSONDecoder().decode(ThumbPosture.self, from: $0) }
                    cameras[name, default: []].append(SessionFrame(macMs: macMs, thumb: thumb))
                default:
                    break
                }
            }
        }
        var report = SessionReport(
            session: folder.lastPathComponent, presses: presses, cameras: cameras,
            roles: recordedRoles.merging(roles) { $1 }
        )
        report.typingPosture = typingPosture
        return report
    }

    public init(session: String, presses: [SessionPress], cameras: [String: [SessionFrame]], roles: [String: CameraRole]) {
        self.session = session
        let sortedCameras = cameras.mapValues { $0.filter { $0.thumb != nil }.sorted { $0.macMs < $1.macMs } }
        let byKey = Dictionary(grouping: presses, by: \.key)
        keys = byKey.keys.sorted().map { key in
            let times = byKey[key]!.map(\.macMs)
            let views = sortedCameras.keys.sorted().map { camera in
                Self.view(of: times, in: sortedCameras[camera]!, camera: camera, role: roles[camera])
            }
            return KeyResult(key: key, presses: times.count, views: views)
        }
        comparisons = Self.compare(keys)
    }

    private static func view(of presses: [Double], in frames: [SessionFrame], camera: String, role: CameraRole?) -> View {
        func near(_ time: Double, within: Double) -> SessionFrame? {
            frames.lazy.filter { abs($0.macMs - time) <= within }.min { abs($0.macMs - time) < abs($1.macMs - time) }
        }
        var seen = 0
        var timings: [Double] = []
        var postures: [ThumbPosture] = []
        for press in presses {
            if near(press, within: seenWithinMs) != nil { seen += 1 }
            if let frame = near(press, within: postureWithinMs), let thumb = frame.thumb { postures.append(thumb) }
            let window = frames.filter { abs($0.macMs - press) <= timingWindowMs }
            guard window.count >= 5, let role else { continue }
            switch role {
            case .front:
                if let lowest = window.max(by: { $0.thumb!.tip[1] < $1.thumb!.tip[1] }) { timings.append(lowest.macMs - press) }
            case .above:
                let speeds = zip(window, window.dropFirst()).compactMap { a, b -> (Double, Double)? in
                    let dt = b.macMs - a.macMs
                    guard dt > 0 else { return nil }
                    let ta = a.thumb!.tip, tb = b.thumb!.tip
                    return (hypot(tb[0] - ta[0], tb[1] - ta[1]) / dt, b.macMs)
                }
                if let stop = speeds.min(by: { $0.0 < $1.0 }) { timings.append(stop.1 - press) }
            }
        }
        var view = View(camera: camera, role: role, seen: seen, timingMs: Spread(timings))
        if role != nil {
            view.timingWarning = role == .above
                ? "unreliable: the slowest moment near the press is often the thumb resting before it"
                : "unreliable until checked against the switch click"
        }
        view.base = Spread(postures.map(\.flexion.base))
        view.middle = Spread(postures.map(\.flexion.middle))
        view.last = Spread(postures.map(\.flexion.last))
        view.spread = Spread(postures.map(\.spread))
        if !postures.isEmpty {
            let tips = postures.map(\.tip)
            let mean = [tips.map { $0[0] }.reduce(0, +) / Double(tips.count), tips.map { $0[1] }.reduce(0, +) / Double(tips.count)]
            view.tip = mean
            view.tipScatter = tips.map { hypot($0[0] - mean[0], $0[1] - mean[1]) }.reduce(0, +) / Double(tips.count)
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
                    let distance = hypot(tipA[0] - tipB[0], tipA[1] - tipB[1])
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
}
