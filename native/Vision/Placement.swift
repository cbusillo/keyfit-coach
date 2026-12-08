import Foundation
import KeyFitKit
import os

/// The last second of each hand's world points, written by the hand stream and read when a press arrives.
final class HandHistory: Sendable {
    private let frames = OSAllocatedUnfairLock<[String: [(ms: Double, points: [[Double]])]]>(initialState: [:])
    private static let keepMs = 1000.0

    func add(side: String, ms: Double, points: [[Double]]) {
        frames.withLock { frames in
            frames[side, default: []].append((ms, points))
            frames[side]?.removeAll { $0.ms < ms - Self.keepMs }
        }
    }

    func recent(side: String) -> [(ms: Double, points: [[Double]])] {
        frames.withLock { $0[side] ?? [] }
    }
}

extension HandModel {
    /// The most recent presses kept per half; older ones drop out, so a half that was moved is placed again.
    static let pressesKept = 30

    /// Matches a press to the fingertip that made it and places that half again. The press arrives a few tens of
    /// milliseconds after it happened, by which time the hand's joints around it are already in the history.
    func place(_ press: KeyPress) {
        guard let key = drawing?.keys.first(where: { $0.id == press.key }),
              let tip = KeyboardPlacement.pressingTip(history: history.recent(side: key.side), at: press.deviceMs, thumbKey: key.angle != nil)
        else { return }
        var kept = pairs[key.side, default: []]
        kept.append(KeyboardPlacement.Pair(key: KeyboardPlacement.layoutPoint(key), tip: tip))
        if kept.count > Self.pressesKept { kept.removeFirst(kept.count - Self.pressesKept) }
        pairs[key.side] = kept
        if let fitted = KeyboardPlacement.robustFit(kept) {
            if poses[key.side] == nil { report("\(key.side) half placed from \(fitted.inliers) of \(kept.count) presses") }
            poses[key.side] = fitted.pose
        }
        placementNote = ["left", "right"].map { side in
            let count = pairs[side]?.count ?? 0
            return poses[side] == nil ? "\(side) half: \(count) presses, not placed yet" : "\(side) half placed"
        }.joined(separator: "; ")
    }
}
