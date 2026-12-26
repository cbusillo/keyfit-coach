import Foundation
import KeyFitKit

/// Checks the headset's wrist angles against the camera above the keys. The screen shows both hands moving and an outline
/// to match, and takes a still when the hands get there (WristPoseRun in KeyFitKit). The person agrees to the stills with the
/// tap that starts it. They go to a temporary folder and are deleted when the check is stopped, or after a day; the session
/// notes when each was taken.
extension Station {
    static let wristStills = FileManager.default.temporaryDirectory.appendingPathComponent("keyfit-wrists", isDirectory: true)

    /// The camera above the keys runs for as long as the check does.
    func startWristCheck() {
        guard !busy, wristTask == nil else { return }
        guard !headsets.isEmpty else {
            notice = "The wrist check needs the headset: put it on and open KeyFit."
            return
        }
        guard let camera = rows.first(where: { $0.connected && $0.role == .above }) else {
            notice = "The wrist check needs the iPhone above the keys: unlock it and open KeyFit Camera."
            return
        }
        try? FileManager.default.removeItem(at: Self.wristStills)
        try? FileManager.default.createDirectory(at: Self.wristStills, withIntermediateDirectories: true)
        start(camera)
        camera.link.send(.pictures(true))
        wristStep = ""
        wristRun = WristPoseRun()
        wristTask = Task { [weak self] in
            await self?.followPoses(camera: camera)
            guard let self else { return }
            wristTask = nil
            wristRun = nil
            wristPrompt = nil
            wristPicture = nil
            wristStep = Task.isCancelled ? "" : "Done. Thank you."
            if Task.isCancelled { try? FileManager.default.removeItem(at: Self.wristStills) }
            camera.link.send(.pictures(showPictures))
            stop(camera)
        }
    }

    func stopWristCheck() { wristTask?.cancel() }

    /// Stills nobody came for within a day.
    static func dropOldWristStills() {
        guard let made = try? FileManager.default.attributesOfItem(atPath: wristStills.path)[.modificationDate] as? Date,
              made.timeIntervalSinceNow < -86400 else { return }
        try? FileManager.default.removeItem(at: wristStills)
    }

    /// Each hand arrives in frames of its own.
    func followWrists(_ frame: FrameRecord) {
        guard wristRun != nil else { return }
        for hand in frame.hands ?? [] {
            guard let side = hand.side, let world = hand.world, let forearm = hand.forearm,
                  let bend = WristBend(side: side, points: world, forearm: forearm) else { continue }
            wristRun?.add(side, degrees: bend.outward, ms: Self.nowMs)
        }
    }

    private func followPoses(camera: DeviceRow) async {
        while let run = wristRun, let pose = run.pose {
            guard !Task.isCancelled else { return }
            let seen = headsets.reduce(into: Set<HandSides.Side>()) { $0.formUnion($1.handsInView) }
            wristPrompt = pose.title
            // A still must show this pose, not an earlier one: wait for the camera too.
            let fresh = camera.pictureMacMs.map { Self.nowMs - $0 < 500 } ?? false
            wristStep = !fresh ? "Waiting for the camera above." : seen.count == 2 ? "Match the outline." : "Look at both hands."
            let held = fresh && wristRun?.check(ms: Self.nowMs) == true
            wristPicture = WristPicture(left: seen.contains(.left) ? run.shown(.left) : nil, right: seen.contains(.right) ? run.shown(.right) : nil,
                                        goal: pose.goal, held: held)
            if held {
                saveStill(of: pose, index: run.done + 1, from: camera)
                wristStep = "Got it."
                try? await Task.sleep(for: .seconds(1.2))
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func saveStill(of pose: WristPose, index: Int, from camera: DeviceRow) {
        guard let jpeg = camera.picture else { return }
        try? jpeg.write(to: Self.wristStills.appendingPathComponent("pose-\(index).jpg"))
        recorder?.note("wristPose", ["pose": pose.rawValue, "index": index, "takenMacMs": camera.pictureMacMs ?? Self.nowMs])
    }
}
