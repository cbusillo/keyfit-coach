import Foundation

/// Where a keyboard half sits in the headset's world, found from ordinary presses: at each press the fingertip that
/// pressed is matched to that key's place in the layout, and the half's pose is the rigid fit of all of them. The two
/// halves move on their own, so each has its own pose.
public enum KeyboardPlacement {
    /// How far the headset's hand poses run behind the keyboard's press times, in milliseconds: a pressing fingertip
    /// is where the headset shows it this long after the press. Measured on the Director's presses on December 7
    /// (session 2026-12-08T01-54-59Z): placement agreed best from +90 to +170 ms, while the key was down, and was
    /// poor at 0 (5 of 12 presses agreeing on the left half instead of 9 to 10).
    public static let handLagMs = 110.0

    /// A rigid pose taking a point of the layout (metres: x right, y toward the number row, z up) into the world.
    public struct Pose: Codable, Equatable, Sendable {
        /// Row-major 3 by 3.
        public var rotation: [[Double]]
        public var translation: [Double]

        public func apply(_ point: [Double]) -> [Double] {
            (0..<3).map { row in
                let products = (0..<3).map { column in rotation[row][column] * point[column] }
                let rotated = products.reduce(0, +)
                return rotated + translation[row]
            }
        }
    }

    /// A press this far from where the half's pose puts its key means the half, or the world itself, has moved: the
    /// pose no longer holds. On December 7 the headset's world restarted between two runs and every plate floated
    /// about 30 cm from its key until the old presses were dropped.
    public static let movedMetres = 0.04

    /// Whether `pair` says the half has moved away from `pose`.
    public static func moved(_ pose: Pose, _ pair: Pair) -> Bool {
        distance(pose.apply(pair.key), pair.tip) > movedMetres
    }

    /// One press: the key's centre in the layout, in metres, and where the pressing fingertip was in the world.
    public struct Pair: Equatable, Sendable {
        public var key: [Double]
        public var tip: [Double]

        public init(key: [Double], tip: [Double]) {
            self.key = key
            self.tip = tip
        }
    }

    /// A key's centre from the drawing (millimetres, with its height) as a layout point in metres.
    public static func layoutPoint(_ key: KeyboardDrawing.DrawnKey) -> [Double] {
        [key.center[0] / 1000, key.center[1] / 1000, key.height / 1000]
    }

    /// The fingertip that pressed. A thumb key is pressed by the thumb, whose press slides across the key more than
    /// it drops. A finger key is pressed by whichever of the four fingers moved down most over `window` milliseconds
    /// up to the press; the thumb, resting on its own key, is left out. `history` is one hand's world points (21,
    /// MediaPipe order, y up) with their times, oldest first.
    public static func pressingTip(
        history: [(ms: Double, points: [[Double]])], at pressMs: Double, thumbKey: Bool, window: Double = 150
    ) -> [Double]? {
        guard let now = history.min(by: { abs($0.ms - pressMs) < abs($1.ms - pressMs) }), abs(now.ms - pressMs) <= 40,
              let before = history.min(by: { abs($0.ms - (pressMs - window)) < abs($1.ms - (pressMs - window)) }),
              before.ms < now.ms
        else { return nil }
        if thumbKey { return now.points[4] }
        let pressing = [8, 12, 16, 20].max { before.points[$0][1] - now.points[$0][1] < before.points[$1][1] - now.points[$1][1] }!
        return now.points[pressing]
    }

    /// The least-squares rigid pose mapping every pair's key onto its tip (Horn's quaternion method).
    public static func fit(_ pairs: [Pair]) -> Pose? {
        guard pairs.count >= 3 else { return nil }
        let keyMean = mean(pairs.map(\.key)), tipMean = mean(pairs.map(\.tip))
        var s = [[Double]](repeating: [0, 0, 0], count: 3)
        for pair in pairs {
            let a = zip(pair.key, keyMean).map(-), b = zip(pair.tip, tipMean).map(-)
            for i in 0..<3 { for j in 0..<3 { s[i][j] += a[i] * b[j] } }
        }
        let n: [[Double]] = [
            [s[0][0] + s[1][1] + s[2][2], s[1][2] - s[2][1], s[2][0] - s[0][2], s[0][1] - s[1][0]],
            [s[1][2] - s[2][1], s[0][0] - s[1][1] - s[2][2], s[0][1] + s[1][0], s[2][0] + s[0][2]],
            [s[2][0] - s[0][2], s[0][1] + s[1][0], -s[0][0] + s[1][1] - s[2][2], s[1][2] + s[2][1]],
            [s[0][1] - s[1][0], s[2][0] + s[0][2], s[1][2] + s[2][1], -s[0][0] - s[1][1] + s[2][2]],
        ]
        guard let q = largestEigenvector(n) else { return nil }
        let (w, x, y, z) = (q[0], q[1], q[2], q[3])
        let rotation = [
            [w * w + x * x - y * y - z * z, 2 * (x * y - w * z), 2 * (x * z + w * y)],
            [2 * (x * y + w * z), w * w - x * x + y * y - z * z, 2 * (y * z - w * x)],
            [2 * (x * z - w * y), 2 * (y * z + w * x), w * w - x * x - y * y + z * z],
        ]
        let turned = Pose(rotation: rotation, translation: [0, 0, 0]).apply(keyMean)
        return Pose(rotation: rotation, translation: zip(tipMean, turned).map(-))
    }

    /// The pose most presses agree on: every three presses spread over at least `spread` metres seed a fit, the
    /// seed with the most presses within `inlier` metres wins, and those presses are fitted again together. Nil until
    /// at least `minimum` presses agree, so a few presses by the wrong finger cannot place the keyboard.
    public static func robustFit(_ pairs: [Pair], inlier: Double = 0.015, minimum: Int = 4, spread: Double = 0.015) -> (pose: Pose, inliers: Int)? {
        guard pairs.count >= minimum else { return nil }
        var best: [Pair] = []
        for i in 0..<pairs.count {
            for j in (i + 1)..<pairs.count {
                for k in (j + 1)..<pairs.count {
                    let seed = [pairs[i], pairs[j], pairs[k]]
                    guard triangleSpan(seed.map(\.key)) >= spread, let pose = fit(seed) else { continue }
                    let agreeing = pairs.filter { distance(pose.apply($0.key), $0.tip) <= inlier }
                    if agreeing.count > best.count { best = agreeing }
                }
            }
        }
        guard best.count >= minimum, let pose = fit(best) else { return nil }
        return (pose, best.count)
    }

    // MARK: Helpers

    static func mean(_ points: [[Double]]) -> [Double] {
        (0..<3).map { axis in points.map { $0[axis] }.reduce(0, +) / Double(points.count) }
    }

    static func distance(_ a: [Double], _ b: [Double]) -> Double {
        zip(a, b).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }

    /// The shortest side of the triangle, so three presses in a row or on one key do not count as spread.
    static func triangleSpan(_ points: [[Double]]) -> Double {
        let sides = [distance(points[0], points[1]), distance(points[1], points[2]), distance(points[0], points[2])]
        let cross: [Double] = {
            let u = zip(points[1], points[0]).map(-), v = zip(points[2], points[0]).map(-)
            return [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]]
        }()
        let height = distance(cross, [0, 0, 0]) / max(sides.max()!, 1e-9)
        return min(sides.min()!, height)
    }

    /// The eigenvector of a symmetric 4 by 4 matrix with the largest eigenvalue, by Jacobi rotations, which stay exact
    /// however small the matrix's entries are (presses a few centimetres apart give entries near 0.001).
    static func largestEigenvector(_ n: [[Double]]) -> [Double]? {
        var a = n
        var vectors = (0..<4).map { row in (0..<4).map { $0 == row ? 1.0 : 0.0 } }
        for _ in 0..<50 {
            var offDiagonal = 0.0
            for row in 0..<4 {
                for column in 0..<4 where column != row {
                    let value = a[row][column]
                    offDiagonal += value * value
                }
            }
            if offDiagonal < 1e-30 { break }
            for p in 0..<3 {
                for q in (p + 1)..<4 where abs(a[p][q]) > 1e-300 {
                    let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
                    let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                    let c = 1 / (t * t + 1).squareRoot(), s = t * c
                    for k in 0..<4 {
                        let (akp, akq) = (a[k][p], a[k][q])
                        a[k][p] = c * akp - s * akq
                        a[k][q] = s * akp + c * akq
                    }
                    for k in 0..<4 {
                        let (apk, aqk) = (a[p][k], a[q][k])
                        a[p][k] = c * apk - s * aqk
                        a[q][k] = s * apk + c * aqk
                    }
                    for k in 0..<4 {
                        let (vkp, vkq) = (vectors[k][p], vectors[k][q])
                        vectors[k][p] = c * vkp - s * vkq
                        vectors[k][q] = s * vkp + c * vkq
                    }
                }
            }
        }
        guard let largest = (0..<4).max(by: { a[$0][$0] < a[$1][$1] }) else { return nil }
        let v = (0..<4).map { vectors[$0][largest] }
        let length = v.map { $0 * $0 }.reduce(0, +).squareRoot()
        return length > 0 ? v.map { $0 / length } : nil
    }
}
