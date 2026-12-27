import AppKit
import KeyFitKit
import SwiftUI

/// Sets the person's good position: first led into it one joint at a time (SeatGuide in KeyFitKit), then a few seconds each of slouching, leaning
/// in and raised shoulders, to tell those from it (GoodSeat). Kept as joint positions, never pictures: `good-seat.json`, and every look in
/// `seat-examples.jsonl`.
extension Station {
    private static let seatSteps: [(words: String, seat: Seat?)] = [
        ("Good. Stay like that.", nil), ("Now slouch.", .slouching), ("Sit back up.", nil), ("Lean in.", .leaning), ("Sit back again.", nil), ("Shoulders up.", .shouldersUp), ("Let them drop.", nil),
    ]
    private static let stepMs = 6000.0
    /// Moving into it.
    private static let settleMs = 2500.0

    var sideCamera: DeviceRow? { rows.first { $0.role?.watchesHands == false && $0.role != .headset } }

    /// keyfit://posture/show
    func showSeat() {
        guard !busy, activityTask == nil, ledWatch == nil else { return }
        guard let row = sideCamera, let role = row.role else { return }
        lessonResult = nil
        lessonStep = ""
        seatPrompt = "Hands on the keys."
        seatStep = ""
        seatGuide = nil
        if row.connected, row.camera?.running != true { turnOn(row) }
        askPictures(of: row, true)
        // Somewhere to keep them.
        let ownsSession = savesPictures && recorder == nil
        if ownsSession { startSession() }
        seatTask = Task { [weak self] in
            let pictures = Task { await self?.keepPictures() }
            // It starts as it connects.
            if !row.connected { await self?.bringUp(row, byHand: false) }
            if await self?.guideSeat(row, role: role) == true { await self?.watchShowing(row, role: role) }
            pictures.cancel()
            guard let self else { return }
            if ownsSession { stopSession() }
            seatPrompt = nil
            seatGuide = nil
            seatTask = nil
            askPictures(of: row, false)
            cameraReported(row)
        }
    }

    /// Each target waits for the person, however long it takes. False when stopped.
    private func guideSeat(_ row: DeviceRow, role: CameraRole) async -> Bool {
        var lastMs = 0.0, check = SetupCheck(camera: role), hairMs: Double?
        // The ear first: everything about the head is measured from it.
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
            guard let taken = row.pictureMacMs, taken > lastMs, let body = row.body else {
                seatStep = row.asks ?? (row.connected || row.opening ? "Waiting for the \(row.key.name)." : "KeyFit does not answer on the \(row.key.name).")
                continue
            }
            lastMs = taken
            check.add(body)
            guard check.sawEnough else { continue }
            guard check.hidesEar, !wearsHeadset else { break }
            seatPrompt = SetupCheck.Fix.hair.words
            hairMs = hairMs ?? Self.nowMs
            if Self.nowMs - hairMs! > 15_000 { break }
        }
        seatGuide = SeatGuide(camera: role)
        while let target = seatGuide?.target, !Task.isCancelled {
            seatPrompt = target.words
            try? await Task.sleep(for: .milliseconds(60))
            if target == .back { seatStep = seatGuide?.hint ?? "" }
            guard let taken = row.pictureMacMs, taken > lastMs, let body = row.body else {
                seatStep = Self.nowMs - lastMs > 3000 ? "Keep your side in the picture." : seatStep
                continue
            }
            lastMs = taken
            let seatValue = SeatGuide.measure(target, body, wristUp: body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role), camera: role)
            let reached = seatGuide?.add(body, wristUp: body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role), ms: taken) == true
            seatStep = seatGuide?.target == target ? seatGuide?.hint ?? "" : ""
            if reached {
                keepPicture(row, why: "matched", numbers: seatValue.map { ["value": $0] } ?? [:], says: target.rawValue)
                seatHeld = true
                seatSound()
                try? await Task.sleep(for: .milliseconds(900))
                seatHeld = false
            }
        }
        seatSkipped = seatGuide?.skipped ?? []
        seatGuide = nil
        return !Task.isCancelled
    }

    private func seatSound() {
        let sound = NSSound(named: "Tink")
        sound?.volume = 0.35
        sound?.play()
    }

    private func watchShowing(_ row: DeviceRow, role: CameraRole) async {
        let steps = Self.seatSteps, run = ISO8601DateFormatter().string(from: Date())
        var looks: [(seat: Seat?, view: SideView, hand: [Double])] = [], ears: [Double] = [], lastMs = 0.0
        for (i, step) in steps.enumerated() {
            if Task.isCancelled { return seatStep = "" }
            seatPrompt = step.words
            seatStep = ""
            seatSound()
            let began = Self.nowMs
            while Self.nowMs - began < Self.stepMs, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let taken = row.pictureMacMs, taken > lastMs, taken - began > Self.settleMs, let body = row.body,
                      let view = SideView(body), let hand = Self.hand(body) else { continue }
                lastMs = taken
                looks.append((step.seat, view, hand))
                if step.seat == nil, let sure = body.earSureness { ears.append(sure) }
                keepPicture(row, why: "shown", every: 900, says: step.seat?.rawValue ?? "sitting well")
                append(["run": run, "step": i, "seat": step.seat?.rawValue ?? "tall", "takenMs": taken, "hand": hand, "ear": view.ear, "shoulder": view.shoulder, "upperArm": view.upperArm,
                        "earDown": view.earDown, "shoulderDown": view.shoulderDown, "elbow": body.elbowDegrees ?? NSNull(), "forearm": body.forearmDegrees(camera: role) ?? NSNull()],
                       to: "seat-examples.jsonl")
            }
        }
        if Task.isCancelled { return seatStep = "" }
        guard let (good, unclear) = GoodSeat.shown(looks, earSureness: ears.isEmpty ? nil : ears.sorted()[ears.count / 2], camera: role) else {
            seatStep = "The \(row.key.name) could not see you well enough. Nothing was saved."
            return
        }
        goodSeat = good
        append(["run": run, "saved": true, "headset": wearsHeadset, "skipped": seatSkipped.map(\.rawValue), "limits": good.limits, "unclear": unclear.map(\.rawValue)], to: "seat-examples.jsonl")
        let names: [Seat: String] = [.leaning: "leaning in", .slouching: "slouching", .shouldersUp: "shoulders up"]
        seatStep = unclear.isEmpty ? "Saved. This is your good position\(wearsHeadset ? " with the headset on" : "")." : "Saved. Hard to tell from sitting well: \(unclear.compactMap { names[$0] }.joined(separator: ", "))."
    }
}

/// In place of the keyboard while the person is led into their position.
struct SeatSetupView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(station.seatPrompt ?? "").font(.system(size: 38, weight: .bold)).lineLimit(1).minimumScaleFactor(0.5)
                    // Its room is kept, so the picture never moves.
                    Text(station.seatStep.isEmpty ? " " : station.seatStep).font(.title2).lineLimit(1).minimumScaleFactor(0.6)
                }
                Spacer()
                // What to aim for, in a chair like theirs. Its room is kept.
                SeatFigure(seat: nil, chair: station.chairLean).opacity(station.seatGuide?.target == .back ? 1 : 0)
            }
            Group {
                if let row = station.sideCamera, let role = row.role, let jpeg = row.picture, let image = NSImage(data: jpeg) {
                    SeatGuideView(image: Image(nsImage: image), size: image.size, body: row.body, hand: nearHand(row), camera: role, guide: station.seatGuide, held: station.seatHeld)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 16) {
                Button("Stop") { station.halt() }.controlSize(.large)
                Spacer()
                if let target = station.seatGuide?.target {
                    if target == .back {
                        Button("Done") { station.seatGuide?.confirm() }.buttonStyle(.borderedProminent).controlSize(.large)
                    } else {
                        Button("Not comfortable") { station.seatGuide?.skip() }.controlSize(.large)
                    }
                }
            }
        }
    }

    private func nearHand(_ row: DeviceRow) -> [[Double]]? {
        guard let wrist = row.body?.points[.wrist] else { return nil }
        return row.pictureHands.map(\.landmarks).filter { $0.count == 21 }.min { hypot($0[0][0] - wrist[0], $0[0][1] - wrist[1]) < hypot($1[0][0] - wrist[0], $1[0][1] - wrist[1]) }
    }
}
