import AppKit
import KeyFitKit

/// The person shows how they sit well, and slouched, leaning in and with their shoulders up, a few seconds each and twice over (GoodSeat in
/// KeyFitKit). Kept as joint positions, never pictures: `good-seat.json`, and every look in `seat-examples.jsonl`.
extension Station {
    private static let seatSteps: [(words: String, seat: Seat?)] = [
        ("Sit tall.", nil), ("Slouch.", .slouching), ("Sit tall.", nil), ("Lean in.", .leaning), ("Sit tall.", nil), ("Shoulders up.", .shouldersUp), ("Relax your shoulders.", nil),
    ]
    private static let stepMs = 5500.0
    /// Moving into it.
    private static let settleMs = 2200.0

    var sideCamera: DeviceRow? { rows.first { $0.role?.watchesHands == false && $0.role != .headset } }

    /// keyfit://posture/show
    func showSeat() {
        guard !busy, activityTask == nil, ledWatch == nil else { return }
        guard let row = sideCamera, row.connected, let role = row.role else {
            seatStep = "The camera at your side is not connected."
            return
        }
        lessonResult = nil
        lessonStep = ""
        seatPrompt = "Hands on the keys."
        seatStep = "Do what it says, and hold it until it changes."
        if row.camera?.running != true { turnOn(row) }
        askPictures(of: row, true)
        seatTask = Task { [weak self] in
            await self?.watchShowing(row, role: role)
            guard let self else { return }
            seatPrompt = nil
            seatTask = nil
            askPictures(of: row, false)
            cameraReported(row)
        }
    }

    private func watchShowing(_ row: DeviceRow, role: CameraRole) async {
        let steps = Self.seatSteps + Self.seatSteps, run = ISO8601DateFormatter().string(from: Date())
        var looks: [(seat: Seat?, view: SideView, hand: [Double])] = [], lastMs = 0.0
        try? await Task.sleep(for: .seconds(4))
        for (i, step) in steps.enumerated() {
            if Task.isCancelled { return seatStep = "" }
            seatPrompt = step.words
            seatStep = "\(i + 1) of \(steps.count)"
            let sound = NSSound(named: "Tink")
            sound?.volume = 0.35
            sound?.play()
            let began = Self.nowMs
            while Self.nowMs - began < Self.stepMs, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let taken = row.pictureMacMs, taken > lastMs, taken - began > Self.settleMs, let body = row.body,
                      let view = SideView(body), let hand = Self.hand(body) else { continue }
                lastMs = taken
                looks.append((step.seat, view, hand))
                append(["run": run, "step": i, "seat": step.seat?.rawValue ?? "tall", "takenMs": taken, "hand": hand, "ear": view.ear, "shoulder": view.shoulder, "upperArm": view.upperArm,
                        "earDown": view.earDown, "shoulderDown": view.shoulderDown, "elbow": body.elbowDegrees ?? NSNull(), "forearm": body.forearmDegrees(camera: role) ?? NSNull()],
                       to: "seat-examples.jsonl")
            }
        }
        if Task.isCancelled { return seatStep = "" }
        guard let (good, unclear) = GoodSeat.shown(looks, camera: role) else {
            seatStep = "The \(row.key.name) could not see you well enough. Nothing was saved."
            return
        }
        goodSeat = good
        let names: [Seat: String] = [.leaning: "leaning in", .slouching: "slouching", .shouldersUp: "shoulders up"]
        seatStep = unclear.isEmpty ? "Saved." : "Saved. Not clear enough to tell from sitting tall: \(unclear.compactMap { names[$0] }.joined(separator: ", "))."
    }
}
