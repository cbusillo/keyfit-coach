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

    func clearFingerLog() {
        fingerLog = []
        thumbFrames = [:]
    }

    func logFinger(_ key: String, at: Double) {
        Task { [weak self] in
            // The press shows in the headset's hands a little later.
            try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 400))
            guard let self else { return }
            let hands = thumbFrames.compactMapValues { ThumbHands.frame(in: $0, at: at)?.points }
            fingerLog.append(FingerReview.Press(key: key, hands: hands))
        }
    }

    /// Reviews the presses logged since the last clear; nil when no headset saw a hand. `run` names what was reviewed.
    func reviewFingers(spots: [String: FingerReview.Spot], halves: Bool, of run: String) -> FingerReview.Result? {
        let log = fingerLog
        clearFingerLog()
        guard log.contains(where: { !$0.hands.isEmpty }) else { return nil }
        // Named by what the key types, so the result reads as letters.
        let names = Dictionary(uniqueKeysWithValues: spots.keys.map { key -> (String, String) in
            let parts = key.split(separator: ",").compactMap { Int($0) }
            return (key, halves && parts.count == 2 ? label(row: parts[0], col: parts[1], layer: 0) : key)
        })
        var result = FingerReview.result(log, spots: spots, halves: halves)
        result.pressed = result.pressed.map { Dictionary($0.map { (names[$0.key] ?? $0.key, $0.value) }, uniquingKeysWith: +) }
        for i in result.others.indices { result.others[i].key = names[result.others[i].key] ?? result.others[i].key }
        if let data = try? JSONEncoder().encode(result), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            fields["run"] = run
            fields["at"] = ISO8601DateFormatter().string(from: Date())
            fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
            append(fields, to: "finger-reviews.jsonl")
        }
        return result
    }
}
