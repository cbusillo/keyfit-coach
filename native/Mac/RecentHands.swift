import Foundation
import KeyFitKit

/// The hands a device has just seen, kept as they arrive on its link's own queue. A worn headset sends 180 updates a second: handing each one
/// to the main thread, which also draws the windows, left the picture seconds behind the hands.
final class RecentHands: @unchecked Sendable {
    private struct Contents {
        var role: CameraRole?
        var sides: HandSides?
        var hands: [TrackedHand] = []
        var seenMs: [HandSides.Side: Double] = [:]
        var joints: [HandSides.Side: [[Double]]] = [:]
        var latestMacMs: Double?
        var world: [HandSides.Side: [ThumbHands.Frame]] = [:]
        var turn = ViewTurn()
        /// Each forearm's turn while something is typed, a few times a second.
        var twists: [HandSides.Side: [Double]] = [:]
        var twistMs: [HandSides.Side: Double] = [:]
        var wrongWayUp = false
        var above: [(macMs: Double, hands: [HandSides.Side: [[Double]]])] = []
    }

    private let lock = NSLock()
    private var now = Contents()
    /// About ten seconds of one hand at the headset's rate; trimmed in halves, so most updates only append.
    private static let kept = 1000

    func set(role: CameraRole?, sides: HandSides?) {
        lock.withLock {
            now.role = role
            now.sides = sides
        }
    }

    func forget() {
        lock.withLock {
            now.world = [:]
            now.above = []
            now.twists = [:]
        }
    }

    func add(_ frame: FrameRecord, offsetMs: Double?) {
        let arrivedMs = Date().timeIntervalSince1970 * 1000
        lock.withLock {
            // A camera placed to see how the person sits gives no hand data.
            guard now.role?.watchesHands ?? true else { return }
            let hands = frame.hands ?? []
            now.hands = hands
            let macMs = offsetMs.map { frame.wallMs - $0 }
            if !hands.isEmpty { now.latestMacMs = macMs }
            for hand in hands {
                guard let side = hand.side else { continue }
                now.seenMs[side] = arrivedMs
                now.joints[side] = hand.world
                guard let macMs, let world = hand.world else { continue }
                if macMs - now.twistMs[side, default: 0] > 200, let forearm = hand.forearm, let twist = ForearmTwist(side: side, points: world, forearm: forearm) {
                    now.twistMs[side] = macMs
                    now.twists[side, default: []].append(twist.degrees)
                }
                now.world[side, default: []].append(ThumbHands.Frame(macMs: macMs, points: world, guessed: hand.inferred ?? []))
                if now.world[side]!.count > 2 * Self.kept { now.world[side]!.removeFirst(Self.kept) }
            }
            guard now.role == .above, let macMs, let sides = now.sides else { return }
            // In picture heights, as FingerReview.flattened takes them.
            let aspect = frame.aspect ?? 16 / 9
            // The wrong way up, left is right: nothing is taken for a finger until it has been turned.
            let points = hands.map(\.landmarks).filter { $0.count == 21 }
            if now.turn.add(points, aspect: aspect, ms: arrivedMs) { now.wrongWayUp = true }
            guard !points.contains(where: { ViewTurn.pointsDown($0, aspect: aspect) }) else { return }
            let flat = HandSides.Side.allCases.reduce(into: [HandSides.Side: [[Double]]]()) { found, side in
                if let hand = sides.pick(side, from: hands), hand.landmarks.count == 21 { found[side] = hand.landmarks.map { [$0[0] * aspect, $0[1]] } }
            }
            if !flat.isEmpty { now.above.append((macMs, flat)) }
            if now.above.count > 2 * Self.kept { now.above.removeFirst(Self.kept) }
        }
    }

    /// Each forearm's usual turn since the last `forget`.
    var twists: [HandSides.Side: ForearmTwist.Usual] { lock.withLock { now.twists.compactMapValues { ForearmTwist.Usual($0) } } }

    /// True once, when the picture has been seen to be the wrong way up.
    func takeWrongWayUp() -> Bool {
        lock.withLock {
            defer { now.wrongWayUp = false }
            return now.wrongWayUp
        }
    }

    var hands: [TrackedHand] { lock.withLock { now.hands } }
    /// How old the newest hand is as it is drawn.
    var behindMs: Double? { lock.withLock { now.latestMacMs }.map { Date().timeIntervalSince1970 * 1000 - $0 } }

    /// The hands seen within the last half second, by a tracker that knows which is which, with their joints in the headset's world.
    var inView: [HandSides.Side: [[Double]]] {
        let ms = Date().timeIntervalSince1970 * 1000
        return lock.withLock { now.joints.filter { ms - now.seenMs[$0.key, default: 0] < 500 } }
    }

    func world(_ side: HandSides.Side) -> [ThumbHands.Frame] { lock.withLock { now.world[side] ?? [] } }

    /// The hands in the camera above's picture as a key went down: anywhere from then to 66 ms after gave the same fingers.
    func above(at macMs: Double) -> [HandSides.Side: [[Double]]] {
        let nearest = lock.withLock { now.above.suffix(200).min { abs($0.macMs - macMs - 33) < abs($1.macMs - macMs - 33) } }
        return nearest.flatMap { abs($0.macMs - macMs - 33) <= 40 ? $0.hands : nil } ?? [:]
    }
}

/// A yes or no the links' queues can read.
final class Wanted: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var wanted: Bool {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}
