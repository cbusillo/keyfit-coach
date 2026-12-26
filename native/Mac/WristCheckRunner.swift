import Foundation
import KeyFitKit

/// Checks the headset's wrist angles against the camera above the keys: walks through a few poses on screen, one at a
/// time with a countdown, and saves one still in the middle of each, only when the headset sees both hands. The stills go
/// to a temporary folder, for whoever measures them to delete; the session notes when each was taken.
extension Station {
    private static let wristPoses = [
        "Wrists straight", "Hands toward your pinkies", "Wrists straight", "Hands toward your thumbs", "Rest on the keys, as if typing",
    ]
    /// Seconds with both hands seen before a pose counts as held, and in all.
    private static let settleSeconds = 4, holdSeconds = 9

    static let wristStills = FileManager.default.temporaryDirectory.appendingPathComponent("keyfit-wrists", isDirectory: true)

    /// The camera above the keys runs for as long as the check does.
    func startWristCheck(folder: URL) {
        guard !busy, wristTask == nil else { return }
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let camera = rows.first(where: { $0.connected && $0.role == .above }) else {
            notice = "The wrist check needs the camera above the keys: unlock the iPhone and open KeyFit Camera."
            return
        }
        start(camera)
        wristStep = ""
        wristTask = Task { [weak self] in
            await self?.walkThroughPoses(folder: folder)
            guard let self else { return }
            wristTask = nil
            wristPrompt = nil
            if Task.isCancelled { wristStep = "" }
            stop(camera)
        }
    }

    func stopWristCheck() { wristTask?.cancel() }

    private var handsSeen: Set<HandSides.Side> { headsets.reduce(into: []) { $0.formUnion($1.handsInView) } }

    /// Waits until the headset sees both hands, saying which is missing. False when the check was stopped.
    private func waitForBothHands() async -> Bool {
        while handsSeen.count < 2 {
            let missing = HandSides.Side.allCases.filter { !handsSeen.contains($0) }.map(\.rawValue)
            wristStep = "Look down at your hands. The headset cannot see your \(missing.joined(separator: " or ")) hand."
            guard await wait(0.5) else { return false }
        }
        return true
    }

    private func walkThroughPoses(folder: URL) async {
        for (index, pose) in Self.wristPoses.enumerated() {
            wristPrompt = pose
            var held = 0
            while held < Self.holdSeconds {
                guard await waitForBothHands() else { return }
                wristStep = held < Self.settleSeconds ? "Get into the pose, forearms resting. \(index + 1) of \(Self.wristPoses.count)"
                    : "Hold still: \(Self.holdSeconds - held)"
                guard await wait(1) else { return }
                // Out of sight starts the pose again: a still without both hands measures nothing.
                held = handsSeen.count == 2 ? held + 1 : 0
                if held == Self.holdSeconds - 1 { saveStill(of: pose, index: index, folder: folder) }
            }
        }
        wristStep = "Done. You can relax."
    }

    private func wait(_ seconds: Double) async -> Bool {
        try? await Task.sleep(for: .seconds(seconds))
        return !Task.isCancelled
    }

    private func saveStill(of pose: String, index: Int, folder: URL) {
        guard let row = rows.first(where: { $0.connected && $0.role == .above }), let jpeg = row.picture else { return }
        let takenMacMs = Self.nowMs - (row.pictureDelayMs ?? 0)
        try? jpeg.write(to: folder.appendingPathComponent("pose-\(index + 1).jpg"))
        recorder?.note("wristPose", ["pose": pose, "index": index + 1, "takenMacMs": takenMacMs])
    }
}
