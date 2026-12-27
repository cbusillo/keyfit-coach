import Foundation

/// Maps and checks the keyboard's LEDs with a camera instead of key presses. Each LED is lit alone in red, green and
/// blue; the camera reports where the picture brightened and by how much in each colour. The camera's projection of
/// the layout is fitted from LEDs whose keys are already known, and the key projected nearest a spot is its key.
public enum LEDCamera {
    /// One LED lit in one colour, as the camera saw it: where the picture brightened most (0 to 1) and the rise in
    /// red, green and blue there.
    public struct Sighting: Codable, Equatable, Sendable {
        public var index: Int
        /// 0 red, 1 green, 2 blue.
        public var sent: Int
        public var x: Double
        public var y: Double
        public var rise: [Double]

        public init(index: Int, sent: Int, x: Double, y: Double, rise: [Double]) {
            self.index = index
            self.sent = sent
            self.x = x
            self.y = y
            self.rise = rise
        }

        /// An LED, not the room: one colour clearly above the others. A light in the room changing shows as an even
        /// grey rise, which this rejects.
        public var isLED: Bool {
            let sorted = rise.sorted()
            return sorted[2] >= minimumRise && sorted[2] >= 1.8 * max(sorted[1], 1)
        }

        /// The colour that rose most.
        public var seen: Int { rise.indices.max { rise[$0] < rise[$1] } ?? 0 }
    }

    /// Below this rise (0 to 255 in one colour) nothing counts as lit.
    public static let minimumRise = 15.0
    /// Sightings of one LED further apart than this (share of the picture width) are not the same spot. Red and
    /// blue from one good LED peaked up to 0.03 apart under its keycap on December 6.
    public static let samePlace = 0.035

    /// What the three sightings of one LED say.
    public struct Verdict: Equatable, Sendable {
        /// Where it lit, if it lit anywhere.
        public var x: Double?
        public var y: Double?
        /// Lit in each colour, in that colour, in one place.
        public var colorsRight: Bool
        public var problem: String?
    }

    public static func verdict(_ sightings: [Sighting]) -> Verdict {
        let lit = sightings.filter(\.isLED)
        guard !lit.isEmpty else { return Verdict(x: nil, y: nil, colorsRight: false, problem: nil) }
        // Where most colours agree, then the strongest: blue sometimes peaked a key's width from red and green.
        func group(_ anchor: Sighting) -> [Sighting] { lit.filter { hypot($0.x - anchor.x, $0.y - anchor.y) <= samePlace } }
        let anchor = lit.max { (group($0).count, $0.rise.max()!) < (group($1).count, $1.rise.max()!) }!
        let together = group(anchor)
        let x = together.map(\.x).reduce(0, +) / Double(together.count)
        let y = together.map(\.y).reduce(0, +) / Double(together.count)
        var problems: [String] = []
        if lit.count < sightings.count { problems.append("lit in \(lit.count) of \(sightings.count) colours") }
        // A colour peaking a little apart is not a fault by itself: a good LED's red peaked 0.04 from its green and
        // blue in both looks (LED 8, December 6). Real faults also show wrong colours or fail under load.
        let names = ["red", "green", "blue"]
        for sighting in lit where sighting.seen != sighting.sent {
            problems.append("\(names[sighting.sent]) showed as \(names[sighting.seen])")
        }
        return Verdict(x: x, y: y, colorsRight: problems.isEmpty, problem: problems.isEmpty ? nil : problems.joined(separator: "; "))
    }

    /// A camera's projection of the keyboard, layout millimetres in three dimensions to picture coordinates (0 to 1).
    /// The keys are curved and the thumb keys sit lower than the fingers', so a flat fit misplaces them; this fits
    /// the full pinhole camera from keys whose LEDs are already known.
    public struct Projection: Sendable {
        var p: [Double]
        var layoutShift: [Double], layoutScale: Double
        var pictureShift: [Double], pictureScale: Double

        /// Least squares over at least six pairs that do not all lie in one plane; nil if they are degenerate.
        public init?(layout: [[Double]], picture: [[Double]]) {
            guard layout.count == picture.count, layout.count >= 6 else { return nil }
            // Centre and scale both sides so the equations are well conditioned.
            func normalise(_ points: [[Double]]) -> ([Double], Double) {
                let dims = points[0].count
                let mean = (0 ..< dims).map { d in points.map { $0[d] }.reduce(0, +) / Double(points.count) }
                let spread = points.map { p in sqrt((0 ..< dims).map { pow(p[$0] - mean[$0], 2) }.reduce(0, +)) }.reduce(0, +) / Double(points.count)
                return (mean, spread > 0 ? spread : 1)
            }
            let (layoutShift, layoutScale) = normalise(layout)
            let (pictureShift, pictureScale) = normalise(picture)
            var normal = [[Double]](repeating: [Double](repeating: 0, count: 12), count: 11)
            for (a, b) in zip(layout, picture) {
                let x = (0 ..< 3).map { (a[$0] - layoutShift[$0]) / layoutScale }
                let u = (b[0] - pictureShift[0]) / pictureScale, v = (b[1] - pictureShift[1]) / pictureScale
                // p34 = 1: u (p31 x + p32 y + p33 z + 1) = p11 x + p12 y + p13 z + p14, and the same for v.
                let rows: [([Double], Double)] = [
                    (x + [1, 0, 0, 0, 0] + x.map { -u * $0 }, u),
                    ([0, 0, 0, 0] + x + [1] + x.map { -v * $0 }, v),
                ]
                for (row, value) in rows {
                    for i in 0 ..< 11 {
                        for j in 0 ..< 11 { normal[i][j] += row[i] * row[j] }
                        normal[i][11] += row[i] * value
                    }
                }
            }
            guard let solution = LEDCamera.solve(normal) else { return nil }
            p = solution + [1]
            (self.layoutShift, self.layoutScale, self.pictureShift, self.pictureScale) = (layoutShift, layoutScale, pictureShift, pictureScale)
        }

        public func apply(_ point: [Double]) -> [Double] {
            let x = (0 ..< 3).map { (point[$0] - layoutShift[$0]) / layoutScale }
            let w = p[8] * x[0] + p[9] * x[1] + p[10] * x[2] + p[11]
            let u = (p[0] * x[0] + p[1] * x[1] + p[2] * x[2] + p[3]) / w
            let v = (p[4] * x[0] + p[5] * x[1] + p[6] * x[2] + p[7]) / w
            return [u * pictureScale + pictureShift[0], v * pictureScale + pictureShift[1]]
        }
    }

    /// Fits the projection, drops pairs more than `tolerance` (share of the picture) off, and fits again.
    public static func fit(layout: [[Double]], picture: [[Double]], tolerance: Double = 0.015) -> Projection? {
        guard let first = Projection(layout: layout, picture: picture) else { return nil }
        let kept = zip(layout, picture).filter { pair in
            let p = first.apply(pair.0)
            return hypot(p[0] - pair.1[0], p[1] - pair.1[1]) <= tolerance
        }
        return Projection(layout: kept.map(\.0), picture: kept.map(\.1)) ?? first
    }

    /// Gaussian elimination with partial pivoting on an augmented n by n+1 matrix.
    static func solve(_ matrix: [[Double]]) -> [Double]? {
        var m = matrix
        let n = m.count
        for column in 0 ..< n {
            guard let pivot = (column ..< n).max(by: { abs(m[$0][column]) < abs(m[$1][column]) }),
                  abs(m[pivot][column]) > 1e-12 else { return nil }
            m.swapAt(column, pivot)
            for row in 0 ..< n where row != column {
                let factor = m[row][column] / m[column][column]
                for k in column ... n { m[row][k] -= factor * m[column][k] }
            }
        }
        return (0 ..< n).map { m[$0][n] / m[$0][$0] }
    }

    /// Two LEDs further apart in the picture than this (share of its width) are not on the same key; neighbouring
    /// keys are about 0.045 apart from above.
    public static let sameKey = 0.02

    /// The key whose projected centre is nearest a spot, if within `sameKey`.
    public static func nearest(_ spot: [Double], keys: [String: [Double]], within: Double = sameKey) -> String? {
        let best = keys.min { hypot($0.value[0] - spot[0], $0.value[1] - spot[1]) < hypot($1.value[0] - spot[0], $1.value[1] - spot[1]) }
        guard let best, hypot(best.value[0] - spot[0], best.value[1] - spot[1]) <= within else { return nil }
        return best.key
    }

    /// A spot to place: an LED index, where it lit, and whether it showed its colours right.
    public struct Spot: Sendable {
        public var index: Int
        public var point: [Double]
        public var good: Bool

        public init(index: Int, point: [Double], good: Bool) {
            self.index = index
            self.point = point
            self.good = good
        }
    }

    /// Pairs spots with keys one to one, closest first, LEDs that showed their colours right before the rest.
    public static func pair(_ spots: [Spot], keys: [String: [Double]], within: Double) -> [Int: (key: String, distance: Double)] {
        var candidates: [(spot: Spot, key: String, distance: Double)] = []
        for spot in spots {
            for (key, point) in keys {
                let distance = hypot(point[0] - spot.point[0], point[1] - spot.point[1])
                if distance <= within { candidates.append((spot, key, distance)) }
            }
        }
        candidates.sort { ($0.spot.good ? 0 : 1, $0.distance) < ($1.spot.good ? 0 : 1, $1.distance) }
        var result: [Int: (key: String, distance: Double)] = [:], used = Set<String>()
        for candidate in candidates where result[candidate.spot.index] == nil && !used.contains(candidate.key) {
            result[candidate.spot.index] = (candidate.key, candidate.distance)
            used.insert(candidate.key)
        }
        return result
    }

    /// Matches a cluster of keys, such as one half's thumb keys, to spots by their arrangement. The camera fit can
    /// miss a whole cluster by about a key (December 6: the v1 thumb piece sat lower and nearer than designed), so
    /// every two plausible key and spot pairs are tried as anchors for a shift, turn and scale that carries the
    /// keys onto the spots, refined from all it pairs (affine once there are four); the anchors that pair the most
    /// keys, then the closest, win.
    public static func matchCluster(_ spots: [Spot], keys: [String: [Double]]) -> [Int: (key: String, distance: Double)] {
        var plausible: [(spot: Spot, key: String)] = []
        for spot in spots where spot.good {
            for (key, point) in keys where hypot(point[0] - spot.point[0], point[1] - spot.point[1]) <= 3 * sameKey {
                plausible.append((spot, key))
            }
        }
        var best = pair(spots, keys: keys, within: sameKey)
        func score(_ pairs: [Int: (key: String, distance: Double)]) -> (Int, Double) {
            (pairs.count, -pairs.values.map(\.distance).reduce(0, +))
        }
        for (i, first) in plausible.enumerated() {
            for second in plausible[(i + 1)...] where first.spot.index != second.spot.index && first.key != second.key {
                guard let carry = similarity(from: [keys[first.key]!, keys[second.key]!], to: [first.spot.point, second.spot.point])
                else { continue }
                var pairs = pair(spots, keys: keys.mapValues(carry), within: 2 * sameKey)
                // Refine from everything the anchors paired, a few times.
                for _ in 0 ..< 3 {
                    let matched = pairs.compactMap { index, match in spots.first { $0.index == index }.map { (keys[match.key]!, $0.point) } }
                    guard matched.count >= 3, let refined = matched.count >= 4
                        ? affine(from: matched.map(\.0), to: matched.map(\.1)) : similarity(from: matched.map(\.0), to: matched.map(\.1))
                    else { break }
                    pairs = pair(spots, keys: keys.mapValues(refined), within: 2 * sameKey)
                }
                if score(pairs) > score(best) { best = pairs }
            }
        }
        return best
    }

    /// The affine map that best carries one set of points onto another, by least squares; it also takes up the
    /// small shear and stretch the camera's angle puts on a cluster.
    static func affine(from source: [[Double]], to target: [[Double]]) -> (@Sendable ([Double]) -> [Double])? {
        guard source.count >= 3 else { return nil }
        var coefficients: [[Double]] = []
        for output in 0 ..< 2 {
            var normal = [[Double]](repeating: [Double](repeating: 0, count: 4), count: 3)
            for (s, t) in zip(source, target) {
                let row = [s[0], s[1], 1]
                for i in 0 ..< 3 {
                    for j in 0 ..< 3 { normal[i][j] += row[i] * row[j] }
                    normal[i][3] += row[i] * t[output]
                }
            }
            guard let solved = solve(normal) else { return nil }
            coefficients.append(solved)
        }
        let m = coefficients
        return { p in [m[0][0] * p[0] + m[0][1] * p[1] + m[0][2], m[1][0] * p[0] + m[1][1] * p[1] + m[1][2]] }
    }

    /// The most a cluster may be turned to match, in radians (15°).
    static let maxTurn = 0.26

    /// The shift, turn and uniform scale that best carries one set of points onto another, without mirroring; nil
    /// if that needs more than a small turn or a large change of scale.
    static func similarity(from source: [[Double]], to target: [[Double]]) -> (@Sendable ([Double]) -> [Double])? {
        let n = Double(source.count)
        guard source.count >= 2 else { return nil }
        let ms = [source.map { $0[0] }.reduce(0, +) / n, source.map { $0[1] }.reduce(0, +) / n]
        let mt = [target.map { $0[0] }.reduce(0, +) / n, target.map { $0[1] }.reduce(0, +) / n]
        var a = 0.0, b = 0.0, norm = 0.0
        for (s, t) in zip(source, target) {
            let sx = s[0] - ms[0], sy = s[1] - ms[1], tx = t[0] - mt[0], ty = t[1] - mt[1]
            a += sx * tx + sy * ty
            b += sx * ty - sy * tx
            norm += sx * sx + sy * sy
        }
        guard norm > 0 else { return nil }
        let c = a / norm, d = b / norm
        // Only a small correction to the camera fit: the thumb keys sit on an arc, so turning the cluster by one
        // key's step would also fit, wrongly.
        guard abs(atan2(d, c)) <= maxTurn, (0.8 ... 1.25).contains(hypot(c, d)) else { return nil }
        return { p in
            let x = p[0] - ms[0], y = p[1] - ms[1]
            return [c * x - d * y + mt[0], d * x + c * y + mt[1]]
        }
    }

    /// How often a lit LED's brightness leaves its usual level, per second, and the share of frames it is away.
    /// `sums` is red plus green plus blue per frame.
    public static func flicker(_ sums: [Double], seconds: Double) -> (perSecond: Double, share: Double) {
        guard !sums.isEmpty, seconds > 0 else { return (0, 0) }
        let median = sums.sorted()[sums.count / 2]
        let away = sums.map { abs($0 - median) > max(25, 0.25 * median) }
        let runs = away.indices.filter { away[$0] && ($0 == 0 || !away[$0 - 1]) }.count
        return (Double(runs) / seconds, Double(away.filter { $0 }.count) / Double(away.count))
    }

    /// More than one flicker a second while lit steadily is a fault.
    public static let flickerLimit = 1.0

    /// What a check may change in the map it began from: nothing already known. Keys it found lights for that had none are added. Where it
    /// disagrees, the known map stands and the key is named: from another angle a key can hide its own light, which then shows through at its
    /// neighbour's, and a check on December 26 swapped U and I that way.
    public static func settle(known: [String: Int], found: [String: Int]) -> (map: [String: Int], disagreements: [String]) {
        let taken = Set(known.values)
        return (known.merging(found.filter { known[$0.key] == nil && !taken.contains($0.value) }) { now, _ in now },
                found.filter { known[$0.key] != nil && known[$0.key] != $0.value }.keys.sorted())
    }
}

/// One build's LED faults, found by the camera bring-up pass. The Mac's mirroring leaves these LEDs dark.
public struct LEDFaults: Codable, Equatable, Sendable {
    public var build: String
    /// The layout the build was checked against (`KeyboardDrawing` design hashes, shortened). A different layout is
    /// a new build: the Mac checks its LEDs again by itself.
    public var design: String?
    public var checked: String
    /// LED index to what is wrong with it.
    public var faulty: [String: String]
    public var note: String?

    public init(build: String, design: String?, checked: String, faulty: [String: String], note: String? = nil) {
        self.build = build
        self.design = design
        self.checked = checked
        self.faulty = faulty
        self.note = note
    }

    public var indices: Set<Int> { Set(faulty.keys.compactMap(Int.init)) }
}
