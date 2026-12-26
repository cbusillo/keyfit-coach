import Foundation
import KeyFitKit

/// Checks the headset's wrist angles against the camera above the keys: walks through a few poses on screen, one at a
/// time with a countdown, and saves one still in the middle of each. The stills go to the folder the caller names, who
/// deletes them after measuring; the session notes when each was taken.
extension Station {
    private static let wristPoses = [
        "Wrists straight", "Hands toward your pinkies", "Wrists straight", "Hands toward your thumbs", "Rest on the keys, as if typing",
    ]
    private static let readySeconds = 5, holdSeconds = 6

    /// keyfit://wrists/check?folder=..., wrists/stop. Starts once the headset sees both hands, or after 20 seconds with
    /// what it sees.
    func startWristCheck(folder: URL) {
        guard !busy, wristTask == nil else { return }
        let ownsSession = recorder == nil
        startSession()
        lessonStep = ""
        typingResult = nil
        wristTask = Task { [weak self] in
            await self?.walkThroughPoses(folder: folder)
            guard let self else { return }
            wristTask = nil
            wristPrompt = nil
            if ownsSession { stopSession() }
        }
    }

    func stopWristCheck() { wristTask?.cancel() }

    private func walkThroughPoses(folder: URL) async {
        for second in 0 ..< 20 {
            let seen = Set(headsets.flatMap(\.hands).compactMap(\.side))
            if seen.count == 2, second > 2 { break }
            let missing = HandSides.Side.allCases.filter { !seen.contains($0) }.map(\.rawValue)
            wristPrompt = "Look down at your hands"
            wristStep = missing.isEmpty ? "Both hands seen." : "The headset cannot see your \(missing.joined(separator: " or ")) hand yet."
            guard await wait(1) else { return }
        }
        for (index, pose) in Self.wristPoses.enumerated() {
            wristPrompt = pose
            for left in (1 ... Self.readySeconds).reversed() {
                wristStep = "Pose \(index + 1) of \(Self.wristPoses.count). Get ready: \(left)"
                guard await wait(1) else { return }
            }
            for left in (1 ... Self.holdSeconds).reversed() {
                wristStep = "Hold still: \(left)"
                if left == Self.holdSeconds / 2 { saveStill(of: pose, index: index, folder: folder) }
                guard await wait(1) else { return }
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
