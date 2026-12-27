import Foundation
import KeyFitKit

/// Keeps the hands at each press while a lesson or typing test runs, and reviews them together at the end
/// (FingerReview in KeyFitKit). Joint positions only, in memory; each review's counts go into `finger-reviews.jsonl` in
/// the sessions folder.
extension Station {
    func finger(of key: String) -> Finger? {
        let parts = key.split(separator: ",").compactMap { Int($0) }
        return parts.count == 2 ? wiring?.finger(row: parts[0], col: parts[1]) : nil
    }

    /// The split keyboard's finger keys, by "row,col".
    var splitSpots: [String: FingerReview.Spot] {
        Dictionary(uniqueKeysWithValues: (drawing?.keys ?? []).compactMap { key in
            guard key.angle == nil, let finger = finger(of: key.id) else { return nil }
            return (key.id, FingerReview.Spot(point: KeyboardPlacement.layoutPoint(key), side: key.side, finger: finger))
        })
    }

    /// Kept in the session only: not shown before it has been checked against known angles.
    func noteTwists() {
        for (side, twist) in headsets.first?.recent.twists ?? [:] { recorder?.note("forearmTwist", ["side": side.rawValue, "degrees": twist.degrees, "from": twist.from, "to": twist.to]) }
    }

    func clearFingerLog() {
        fingerLog = []
        fingerLogAbove = []
        fingerLogRun += 1
        for row in rows { row.recent.forget() }
    }

    /// One hand's world joints from the headset over the last seconds.
    func headsetFrames(_ side: HandSides.Side) -> [ThumbHands.Frame] { headsets.first?.recent.world(side) ?? [] }

    struct FingerPresses {
        var headset: [FingerReview.Press]
        var above: [FingerReview.Press]
        var session: String?
    }

    /// What has been logged since the last clear, leaving the log empty for whatever comes next.
    func takeFingerLog() -> FingerPresses {
        noteTwists()
        defer { clearFingerLog() }
        return FingerPresses(headset: fingerLog, above: fingerLogAbove, session: recorder?.folder.lastPathComponent)
    }

    func logFinger(_ key: String, at: Double, wanted: String? = nil) {
        let run = fingerLogRun
        Task { [weak self] in
            // The press shows in the headset's hands a little later.
            try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 400))
            // One stopped meanwhile must not put its last press in the next one's log.
            guard let self, fingerLogRun == run else { return }
            let hands = HandSides.Side.allCases.reduce(into: [HandSides.Side: [[Double]]]()) { found, side in
                found[side] = ThumbHands.frame(in: headsetFrames(side).suffix(200), at: at)?.points
            }
            fingerLog.append(FingerReview.Press(key: key, hands: hands, wanted: wanted))
            fingerLogAbove.append(FingerReview.Press(key: key, hands: rows.first { $0.role == .above }?.recent.above(at: at) ?? [:], wanted: wanted))
        }
    }

    /// Reviews a run's presses; nil when neither the headset nor the camera above saw a hand. `run` names what was reviewed.
    func reviewFingers(_ presses: FingerPresses, spots: [String: FingerReview.Spot], halves: Bool, of run: String, lesson: String? = nil) async -> FingerReview.Result? {
        // The headset's when it was worn. Else, or when it came off early, the camera's, on the split keyboard, which is what it looks down on.
        let worn = FingerReview.prefers(presses.headset, to: halves ? presses.above : []), seen = worn ? presses.headset : presses.above
        // Named by what the key types, so the result reads as letters.
        let names = Dictionary(uniqueKeysWithValues: spots.keys.map { key -> (String, String) in
            let parts = key.split(separator: ",").compactMap { Int($0) }
            return (key, halves && parts.count == 2 ? label(row: parts[0], col: parts[1], layer: 0) : key)
        })
        // Seconds of work over a whole lesson, so never on the main thread.
        let reviewed = await Task.detached(priority: .userInitiated) { () -> FingerReview.Result? in
            if worn { return FingerReview.result(seen, spots: spots, halves: halves) }
            guard halves, let flat = FingerReview.flattened(seen, spots: spots) else { return nil }
            return FingerReview.result(flat.presses, spots: flat.spots, halves: true)
        }.value
        guard var result = reviewed else { return nil }
        result.pressed = result.pressed.map { Dictionary($0.map { (names[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: +) }
        result.slips = result.slips.map { $0.map { slip in
            var slip = slip
            (slip.key, slip.hit) = (names[slip.key] ?? slip.key, slip.hit.map { names[$0] ?? $0 })
            return slip
        } }
        for i in result.others.indices { result.others[i].key = names[result.others[i].key] ?? result.others[i].key }
        if let data = try? JSONEncoder().encode(result), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            fields["run"] = run
            fields["by"] = worn ? "headset" : "camera"
            fields["at"] = ISO8601DateFormatter().string(from: Date())
            fields["session"] = presses.session ?? NSNull()
            if let lesson { fields["lesson"] = lesson }
            append(fields, to: "finger-reviews.jsonl")
        }
        return result
    }
}
