import Foundation

/// What the headset saw of the hand in each thumb-test trial, beside the keyboard's timing: the thumb's spread and
/// bends at the press and how far the wrist moved during the reach. Poses are the headset's world points (21,
/// MediaPipe order, metres, y up), taken `KeyboardPlacement.handLagMs` after Go and after the press.
///
/// How far to trust each, from the Director's 70 trials on December 7 (headset only): spread, base bend and wrist
/// movement repeat within a few degrees or millimetres and differ between keys by several times that, so they are
/// shown as numbers; the middle and last bends repeat only within 3 to 13 degrees and are shown as ranges; thumb-tip
/// travel and the other fingers' movement vary as much within a key as between keys, so they are kept in the record
/// but not shown until the cameras confirm them.
public enum ThumbHands {
    public struct Measure: Codable, Equatable, Sendable {
        public var run: String
        public var key: String
        public var pressMacMs: Double
        /// Degrees between the thumb's first bone and the wrist-to-index bone.
        public var spread: Double
        /// Bends at the base (CMC), middle (MCP) and last (IP) joints, in degrees.
        public var base: Double
        public var middle: Double
        public var last: Double
        /// Millimetres from Go to the press.
        public var wristMm: Double
        public var tipMm: Double
        public var fingersMm: Double
        /// Thumb joints the headset placed without seeing them, at the press.
        public var guessed: Int
    }

    /// One frame of one hand: when (Mac milliseconds), its world points, and which points the headset guessed.
    public struct Frame: Sendable {
        public var macMs: Double
        public var points: [[Double]]
        public var guessed: [Int]

        public init(macMs: Double, points: [[Double]], guessed: [Int]) {
            self.macMs = macMs
            self.points = points
            self.guessed = guessed
        }
    }

    /// The frame showing the hand at `macMs`: the one nearest that moment plus the headset's lag, if within 40 ms.
    public static func frame(in frames: [Frame], at macMs: Double) -> Frame? {
        let wanted = macMs + KeyboardPlacement.handLagMs
        guard let nearest = frames.min(by: { abs($0.macMs - wanted) < abs($1.macMs - wanted) }), abs(nearest.macMs - wanted) <= 40
        else { return nil }
        return nearest
    }

    public static func measure(run: String, key: String, pressMacMs: Double, atGo go: Frame, atPress press: Frame) -> Measure {
        let p = press.points.map { Point3(x: $0[0], y: $0[1], z: $0[2]) }
        let bends = thumbFlexion(world: p)
        func millimetres(_ joints: [Int]) -> Double {
            joints.map { distance(go.points[$0], press.points[$0]) }.reduce(0, +) / Double(joints.count) * 1000
        }
        return Measure(
            run: run, key: key, pressMacMs: pressMacMs,
            spread: angleBetween(p[HandJoint.thumbMiddle.rawValue] - p[HandJoint.thumbBase.rawValue], p[HandJoint.indexKnuckle.rawValue] - p[0]),
            base: bends.base, middle: bends.middle, last: bends.last,
            wristMm: millimetres([0]), tipMm: millimetres([4]), fingersMm: millimetres([8, 12, 16, 20]),
            guessed: [1, 2, 3, 4].filter(press.guessed.contains).count
        )
    }

    /// Per key: medians of the measures shown as numbers, and the middle half of the bends shown as ranges.
    public struct Summary: Equatable, Sendable {
        public var trials: Int
        public var spread: Double
        public var base: Double
        public var wristMm: Double
        public var middle: ClosedRange<Double>
        public var last: ClosedRange<Double>
    }

    public static func summaries(_ measures: [Measure]) -> [String: Summary] {
        Dictionary(grouping: measures, by: \.key).mapValues { group in
            func sorted(_ value: (Measure) -> Double) -> [Double] { group.map(value).sorted() }
            func middleHalf(_ value: (Measure) -> Double) -> ClosedRange<Double> {
                let values = sorted(value)
                return ThumbTest.quantile(values, 0.25) ... ThumbTest.quantile(values, 0.75)
            }
            return Summary(
                trials: group.count, spread: ThumbTest.quantile(sorted(\.spread), 0.5), base: ThumbTest.quantile(sorted(\.base), 0.5),
                wristMm: ThumbTest.quantile(sorted(\.wristMm), 0.5), middle: middleHalf(\.middle), last: middleHalf(\.last)
            )
        }
    }

    /// The same press counted once, whether it came from the live test or from reading a recording again.
    public static func unique(_ measures: [Measure]) -> [Measure] {
        var seen = Set<String>()
        return measures.filter { seen.insert("\($0.run) \($0.pressMacMs)").inserted }
    }

    /// The trials of one recorded session with what the headset saw: `sessionLines` are its session.jsonl lines,
    /// `headset` its headset's frame lines, both already parsed.
    public static func measures(sessionLines: [[String: Any]], headset: [[String: Any]]) -> [Measure] {
        var frames: [String: [Frame]] = [:]
        for line in headset where line["kind"] as? String == "frame" {
            guard let macMs = line["macMs"] as? Double else { continue }
            for hand in line["hands"] as? [[String: Any]] ?? [] {
                guard let side = hand["side"] as? String, let world = hand["world"] as? [[Double]] else { continue }
                frames[side, default: []].append(Frame(macMs: macMs, points: world, guessed: hand["inferred"] as? [Int] ?? []))
            }
        }
        return sessionLines.compactMap { line -> Measure? in
            guard line["kind"] as? String == "thumbTrial", let run = line["run"] as? String,
                  let target = line["target"] as? [String: Any], let side = target["side"] as? String, let key = target["key"] as? String,
                  let goMs = line["goMacMs"] as? Double, let pressMs = line["pressMacMs"] as? Double,
                  let go = frame(in: frames[side] ?? [], at: goMs), let press = frame(in: frames[side] ?? [], at: pressMs)
            else { return nil }
            return measure(run: run, key: key, pressMacMs: pressMs, atGo: go, atPress: press)
        }
    }

    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }
}
