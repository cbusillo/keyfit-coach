import Foundation

/// Which finger pressed each key, judged after a lesson or test from all of its presses together. The live call
/// (FingerCall) has to judge each press from the few before it and leaves more of them open than placing the keyboard from
/// the presses on both sides of each one.
/// Thumbs are left out: the method has not been checked on them.
public enum FingerReview {
    /// Where a key is, in metres (x right, y toward the number row, z up), and the finger it is meant for.
    public struct Spot: Equatable, Sendable {
        public var point: [Double]
        public var side: HandSides.Side
        public var finger: Finger

        public init(point: [Double], side: HandSides.Side, finger: Finger) {
            self.point = point
            self.side = side
            self.finger = finger
        }
    }

    /// One press: the key's name, and each hand's world points (21, MediaPipe order, metres) as it went down.
    public struct Press: Sendable {
        public var key: String
        public var hands: [HandSides.Side: [[Double]]]

        public init(key: String, hands: [HandSides.Side: [[Double]]]) {
            self.key = key
            self.hands = hands
        }
    }

    public struct Call: Equatable, Sendable {
        public var side: HandSides.Side
        public var finger: Finger
    }

    /// A press counts as clear when the nearest fingertip is this near the key, and the next one this much farther.
    static let nearMetres = 0.020, gapMetres = 0.007
    /// Fewer presses than this do not place a keyboard.
    static let enough = 10
    /// Each press is judged on the keyboard as placed from this many presses around it, about a minute of a lesson. A
    /// half can slide while it is typed on, and one placement for a whole lesson then leaves many presses open.
    static let around = 30

    /// The finger behind each press, nil where it is not clear. `halves`: the two sides of the keyboard move on their
    /// own, and each is only pressed by its own hand.
    public static func calls(_ presses: [Press], spots: [String: Spot], halves: Bool) -> [Call?] {
        var calls = [Call?](repeating: nil, count: presses.count)
        let known = presses.indices.filter { spots[presses[$0].key] != nil }
        let groups = halves ? HandSides.Side.allCases.map { side in known.filter { spots[presses[$0].key]!.side == side } } : [known]
        for group in groups {
            let tips = group.map { index -> [(Call, [Double])] in
                let side = spots[presses[index].key]!.side
                return presses[index].hands.filter { !halves || $0.key == side }.flatMap { hand in
                    Finger.allCases.filter { $0 != .thumb }.map { (Call(side: hand.key, finger: $0), hand.value[$0.joints.last!]) }
                }
            }
            let points = group.map { spots[presses[$0].key]!.point }
            let meant = group.map { index in
                let spot = spots[presses[index].key]!
                return Call(side: spot.side, finger: spot.finger)
            }
            for (i, index) in group.enumerated() {
                let start = max(0, min(i - around / 2, group.count - around))
                let window = start ..< min(group.count, start + around)
                guard let pose = place(Array(points[window]), tips: Array(tips[window]), meant: Array(meant[window])) else { continue }
                let near = nearest(points[i], pose: pose, tips: tips[i])
                guard near.count > 1, near[0].1 <= nearMetres, near[1].1 - near[0].1 >= gapMetres else { continue }
                calls[index] = near[0].0
            }
        }
        return calls
    }

    /// Presses seen from above in a flat picture, made ready for `calls`: `hands` hold points in picture heights, x right and y down. How large
    /// the keyboard is in the picture comes from the presses themselves: keys far apart against their fingertips. On two lessons with the
    /// headset worn too, it named the same finger on all 790 presses both were clear on.
    /// nil when too few keys far enough apart were pressed to tell the size.
    public static func flattened(_ presses: [Press], spots: [String: Spot]) -> (presses: [Press], spots: [String: Spot])? {
        var ratios: [Double] = []
        for side in HandSides.Side.allCases {
            let seen = presses.compactMap { press -> (key: [Double], tip: [Double])? in
                guard let spot = spots[press.key], spot.side == side, let hand = press.hands[side] else { return nil }
                return (spot.point, hand[spot.finger.joints.last!])
            }
            for (i, a) in seen.enumerated() {
                // A half can slide over a lesson, so only presses near each other in time.
                for b in seen.dropFirst(i + 1).prefix(20) {
                    let keys = hypot(a.key[0] - b.key[0], a.key[1] - b.key[1]), tips = hypot(a.tip[0] - b.tip[0], a.tip[1] - b.tip[1])
                    if keys >= farApartMetres, tips > 0 { ratios.append(keys / tips) }
                }
            }
        }
        guard ratios.count >= enough else { return nil }
        let metres = ratios.sorted()[ratios.count / 2]
        return (presses.map { Press(key: $0.key, hands: $0.hands.mapValues { $0.map { [$0[0] * metres, -$0[1] * metres, 0] } }) },
                spots.mapValues { Spot(point: [$0.point[0], $0.point[1], 0], side: $0.side, finger: $0.finger) })
    }

    static let farApartMetres = 0.030

    /// Whether to judge by the headset's hands rather than the camera's: they are the better measured, so unless they cover clearly fewer presses.
    public static func prefers(_ headset: [Press], to camera: [Press]) -> Bool {
        func covered(_ presses: [Press]) -> Int { presses.count { !$0.hands.isEmpty } }
        return covered(headset) > 0 && covered(headset) * 5 >= covered(camera) * 4
    }

    private static func nearest(_ point: [Double], pose: KeyboardPlacement.Pose, tips: [(Call, [Double])]) -> [(Call, Double)] {
        let spot = pose.apply(point)
        return tips.map { ($0.0, KeyboardPlacement.distance($0.1, spot)) }.sorted { $0.1 < $1.1 }
    }

    /// Places the keyboard: first as if every press used the finger meant for it, dropping the presses that do not
    /// fit, then again with the finger that was nearest.
    private static func place(_ points: [[Double]], tips: [[(Call, [Double])]], meant: [Call]) -> KeyboardPlacement.Pose? {
        var pairs: [KeyboardPlacement.Pair?] = points.indices.map { i in
            tips[i].first { $0.0 == meant[i] }.map { KeyboardPlacement.Pair(key: points[i], tip: $0.1) }
        }
        var kept = pairs.compactMap { $0 }, pose: KeyboardPlacement.Pose?
        guard kept.count >= enough else { return nil }
        for round in 0 ..< 12 {
            guard let next = KeyboardPlacement.fit(kept) else { return nil }
            pose = next
            if round > 4 {
                for i in points.indices {
                    guard let best = nearest(points[i], pose: next, tips: tips[i]).first, best.1 <= nearMetres else { continue }
                    pairs[i] = tips[i].first { $0.0 == best.0 }.map { KeyboardPlacement.Pair(key: points[i], tip: $0.1) }
                }
            }
            let all = pairs.compactMap { $0 }
            let misses = all.map { KeyboardPlacement.distance(next.apply($0.key), $0.tip) }
            let limit = max(0.012, 1.8 * misses.sorted()[misses.count / 2])
            kept = zip(all, misses).filter { $0.1 < limit }.map(\.0)
        }
        return pose
    }

    /// A key often pressed by another finger than the one meant for it.
    public struct Other: Codable, Equatable, Sendable {
        public var key: String
        public var seen: String
        public var meant: String
        public var times: Int
        /// Clear presses of the key in all.
        public var of: Int
    }

    public struct Result: Codable, Equatable, Sendable {
        public var presses: Int
        public var clear: Int
        /// Most often first.
        public var others: [Other]
        /// Clear presses of each key, right finger or not; nil in reviews from before it was kept.
        public var pressed: [String: Int]?

        /// For a lesson's details: only what happened more than once, in few words.
        public var wrongFingers: [String] {
            others.filter { $0.times > 1 }.prefix(4).map { "\($0.key.uppercased()) with the \($0.seen) finger, \($0.times) of \($0.of)" }
        }

        public var line: String {
            guard presses > 0 else { return "" }
            guard clear > 0 else { return "Fingers were not checked: too few presses were seen clearly." }
            let checked = "Fingers: checked \(clear) of \(presses) presses"
            guard !others.isEmpty else { return checked + ", all with the finger meant for the key." }
            let shown = others.prefix(5).map { "\($0.key.uppercased()) with your \($0.seen), \($0.times) of \($0.of) (meant for \($0.meant))" }
            return checked + ". Other fingers: " + shown.joined(separator: "; ") + (others.count > 5 ? "; and \(others.count - 5) more" : "") + "."
        }
    }

    /// Keys mostly pressed with another finger than the one meant for them, over several reviews: on the old keyboard these are
    /// the habits a new one has to undo.
    public static func habits(_ results: [Result]) -> Set<String> {
        var times: [String: Int] = [:], of: [String: Int] = [:]
        for result in results {
            let others = Dictionary(grouping: result.others, by: \.key)
            for (key, seen) in others { times[key, default: 0] += seen.map(\.times).reduce(0, +) }
            // A review without one slip on a key still counts its right presses.
            for (key, count) in result.pressed ?? others.mapValues({ $0[0].of }) { of[key, default: 0] += count }
        }
        return Set(times.filter { of[$0.key]! >= 5 && $0.value * 2 > of[$0.key]! }.keys)
    }

    public static func result(_ presses: [Press], spots: [String: Spot], halves: Bool) -> Result {
        let known = presses.filter { spots[$0.key] != nil }
        var clear: [String: Int] = [:], times: [String: [String: Int]] = [:]
        for (press, call) in zip(known, calls(known, spots: spots, halves: halves)) {
            guard let call, let spot = spots[press.key] else { continue }
            clear[press.key, default: 0] += 1
            if call != Call(side: spot.side, finger: spot.finger) { times[press.key, default: [:]]["\(call.side.rawValue) \(call.finger)", default: 0] += 1 }
        }
        // A key left open more often than not is one the view tells poorly: nothing is said of its finger.
        let made = Dictionary(grouping: known, by: \.key).mapValues(\.count)
        let others = times.filter { clear[$0.key]! * 2 >= made[$0.key]! }.flatMap { key, seen in
            seen.map { Other(key: key, seen: $0.key, meant: "\(spots[key]!.side.rawValue) \(spots[key]!.finger)", times: $0.value, of: clear[key]!) }
        }
        return Result(presses: known.count, clear: clear.values.reduce(0, +), others: others.sorted { ($1.times, $0.key, $0.seen) < ($0.times, $1.key, $1.seen) },
                      pressed: clear)
    }

    /// The letters of an ordinary keyboard (19.05 mm keys, the usual row offsets), with the fingers touch typing
    /// gives them.
    public static let ordinaryKeyboard: [String: Spot] = {
        let pitch = 0.01905
        let rows: [(keys: String, offset: Double)] = [("qwertyuiop", 0), ("asdfghjkl;'", 0.25), ("zxcvbnm,./", 0.75)]
        let fingers: [(HandSides.Side, Finger, String)] = [
            (.left, .pinky, "qaz"), (.left, .ring, "wsx"), (.left, .middle, "edc"), (.left, .index, "rfvtgb"),
            (.right, .index, "yhnujm"), (.right, .middle, "ik,"), (.right, .ring, "ol."), (.right, .pinky, "p;/'"),
        ]
        var spots: [String: Spot] = [:]
        for (row, line) in rows.enumerated() {
            for (column, key) in line.keys.enumerated() {
                let owner = fingers.first { $0.2.contains(key) }!
                spots[String(key)] = Spot(point: [(line.offset + Double(column)) * pitch, -Double(row) * pitch, 0], side: owner.0, finger: owner.1)
            }
        }
        return spots
    }()
}
