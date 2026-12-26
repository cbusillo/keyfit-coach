import Foundation
import KeyFitKit
import os

/// The last second of each hand's world points and wrist bend, written by the hand stream and read when a press
/// arrives or the wrists are shown.
final class HandHistory: Sendable {
    private struct Kept {
        var ms: Double
        var points: [[Double]]
        var bend: WristBend?
    }

    private let frames = OSAllocatedUnfairLock<[HandSides.Side: [Kept]]>(initialState: [:])
    private static let keepMs = 1000.0

    func add(side: HandSides.Side, ms: Double, points: [[Double]], bend: WristBend?) {
        frames.withLock { frames in
            frames[side, default: []].append(Kept(ms: ms, points: points, bend: bend))
            frames[side]?.removeAll { $0.ms < ms - Self.keepMs }
        }
    }

    func recent(side: HandSides.Side) -> [(ms: Double, points: [[Double]])] {
        frames.withLock { ($0[side] ?? []).map { ($0.ms, $0.points) } }
    }

    /// Empty once the hand has been out of sight for a second.
    func recentBends(side: HandSides.Side) -> [WristBend] {
        let now = Date().timeIntervalSince1970 * 1000
        return frames.withLock { ($0[side] ?? []).filter { $0.ms > now - Self.keepMs }.compactMap(\.bend) }
    }
}

extension HandModel {
    /// The most recent presses kept per half; older ones drop out, so a half that was moved is placed again.
    static let pressesKept = 30

    /// Matches a press to the fingertip that made it and places that half again. The headset's hand poses run
    /// behind the keyboard (`KeyboardPlacement.handLagMs`), so the press is matched to the pose that long after it,
    /// once those poses have arrived.
    func place(_ press: KeyPress) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 250))
            self?.placeNow(press)
            self?.placePicture()
        }
    }

    /// The hands are on the keys at a press: the picture goes just past them, and stays until they go elsewhere.
    private func placePicture() {
        guard let left = history.recent(side: .left).last?.points[0], let right = history.recent(side: .right).last?.points[0],
              let place = PicturePlace(left: left, right: right), picturePlace?.stillFits(place) != true else { return }
        picturePlace = place
        report("keyboard picture placed")
    }

    private func placeNow(_ press: KeyPress) {
        guard let key = drawing?.keys.first(where: { $0.id == press.key }),
              let tip = KeyboardPlacement.pressingTip(
                  history: history.recent(side: key.side), at: press.deviceMs + KeyboardPlacement.handLagMs, thumbKey: key.angle != nil
              )
        else { return }
        let pair = KeyboardPlacement.Pair(key: KeyboardPlacement.layoutPoint(key), tip: tip)
        // Which finger pressed it, judged on the placement from earlier presses, before this one moves it.
        let at = press.deviceMs + KeyboardPlacement.handLagMs
        if let pose = poses[key.side],
           let now = history.recent(side: key.side).min(by: { abs($0.ms - at) < abs($1.ms - at) }), abs(now.ms - at) <= 40 {
            outbox.send(.finger(FingerCall.call(key: key.id, wallMs: press.deviceMs, points: now.points, spot: pose.apply(pair.key))))
        }
        // Two presses in a row far from their keys: the half was moved, so it is placed again from here on. One such
        // press may just be a wrong finger.
        if let pose = poses[key.side], KeyboardPlacement.moved(pose, pair) {
            missesInARow[key.side, default: 0] += 1
            if missesInARow[key.side]! >= 2 {
                forgetPlacement(of: key.side)
                report("\(key.side.rawValue) half moved: placing it again")
            }
        } else {
            missesInARow[key.side] = 0
        }
        var kept = pairs[key.side, default: []]
        kept.append(pair)
        if kept.count > Self.pressesKept { kept.removeFirst(kept.count - Self.pressesKept) }
        pairs[key.side] = kept
        if let fitted = KeyboardPlacement.robustFit(kept) {
            if poses[key.side] == nil { report("\(key.side) half placed from \(fitted.inliers) of \(kept.count) presses") }
            poses[key.side] = fitted.pose
        }
        updatePlacementNote()
    }

    /// Drops a half's presses and pose, so it is placed again from new presses.
    func forgetPlacement(of side: HandSides.Side) {
        pairs[side] = nil
        poses[side] = nil
        missesInARow[side] = 0
        updatePlacementNote()
    }

    func updatePlacementNote() {
        placementNote = HandSides.Side.allCases.map { side in
            let count = pairs[side]?.count ?? 0
            return poses[side] == nil ? "\(side) half: \(count) presses, not placed yet" : "\(side) half placed"
        }.joined(separator: "; ")
    }
}
