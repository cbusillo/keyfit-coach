import AppKit
import KeyFitKit

/// Sets the person's good position: first led into it one joint at a time (SeatGuide in KeyFitKit), then a few seconds each of slouching, leaning
/// in and raised shoulders, to tell those from it (GoodSeat). Kept as joint positions, never pictures: `good-seat.json`, and every look in
/// `seat-examples.jsonl`.
extension Station {
    private static let seatSteps: [(words: String, seat: Seat?)] = [
        ("Good. Stay just like that.", nil), ("Now slouch.", .slouching), ("Sit tall again.", nil), ("Lean in.", .leaning), ("Sit tall again.", nil), ("Shoulders up.", .shouldersUp), ("Let them drop.", nil),
    ]
    private static let stepMs = 6000.0
    /// Clearly not sitting well, in upper arms; how many looks of it are enough, about three seconds; and when to go on without it.
    private static let seenFrom = 0.045, enoughLooks = 15, longestMs = 20_000.0
    /// Moving into it.
    private static let settleMs = 2500.0

    var sideCamera: DeviceRow? { rows.first { $0.role?.watchesHands == false && $0.role != .headset } }

    /// keyfit://posture/show
    func showSeat() {
        guard !busy, activityTask == nil, ledWatch == nil else { return }
        guard let row = sideCamera, let role = row.role else { return }
        lessonResult = nil
        lessonStep = ""
        // Asked for from inside one, it is worn, whether or not it reads the hands yet.
        seatWithHeadset = askedFromHeadset || wearsHeadset
        if seatWithHeadset { startHeadsets() }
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
            let shown = Task { await self?.showInHeadsets() }
            // It starts as it connects.
            if !row.connected { await self?.bringUp(row, byHand: false) }
            if await self?.guideSeat(row, role: role) == true { await self?.watchShowing(row, role: role) }
            pictures.cancel()
            shown.cancel()
            guard let self else { return }
            if ownsSession { stopSession() }
            seatPrompt = nil
            seatGuide = nil
            seatHand = nil
            // Stopped, nothing of it is left over the keyboard.
            if Task.isCancelled { seatStep = "" }
            setTargets([])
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
            guard check.hidesEar, !seatWithHeadset else { break }
            seatPrompt = SetupCheck.Fix.hair.words
            hairMs = hairMs ?? Self.nowMs
            if Self.nowMs - hairMs! > 15_000 { break }
        }
        seatGuide = SeatGuide(camera: role)
        seatTapped = false
        while let target = seatGuide?.target, !Task.isCancelled {
            seatPrompt = target.words
            // Lit on the keyboard too, where the hands already are.
            setTargets(target == .back || target.needsHands ? [lessonPosition("F")].compactMap { $0 } : [])
            try? await Task.sleep(for: .milliseconds(60))
            if target == .back { seatStep = seatGuide?.hint ?? "" }
            guard let taken = row.pictureMacMs, taken > lastMs, let body = row.body else {
                seatStep = Self.nowMs - lastMs > 3000 ? "Keep your side in the picture." : seatStep
                continue
            }
            lastMs = taken
            keepPicture(row, why: "clip", every: 190)
            let seatValue = SeatGuide.measure(target, body, wristUp: body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role), camera: role)
            let reached = seatGuide?.add(body, wristUp: body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role), ms: taken) == true
            seatStep = seatGuide?.target == target ? seatGuide?.hint ?? "" : ""
            if reached { keepPicture(row, why: "matched", numbers: seatValue.map { ["value": $0] } ?? [:], says: target.rawValue) }
            if reached || seatTapped {
                if reached { seatSound() }
                seatTapped = false
                seatHeld = true
                try? await Task.sleep(for: .milliseconds(900))
                seatHeld = false
            }
        }
        setTargets([])
        seatSkipped = seatGuide?.skipped ?? []
        seatGuide = nil
        return !Task.isCancelled
    }

    /// A key while a position is being set: the keyboard keeps them all from the Mac then.
    func seatKey(_ key: String) {
        guard seatGuide != nil, key == lessonPosition("F") else { return }
        let target = seatGuide?.target
        guard seatGuide?.tap(ms: Self.nowMs) == true, let target else { return }
        seatTapped = true
        // Kept here: the last tap ends the steps before another look is taken.
        guard let row = sideCamera else { return }
        if target.needsHands, let hand = row.body.flatMap(Self.hand) { seatHand = hand }
        keepPicture(row, why: "matched", says: target.rawValue)
        seatSound()
    }

    private func seatSound() {
        let sound = NSSound(named: "Tink")
        sound?.volume = 0.35
        sound?.play()
    }

    private func watchShowing(_ row: DeviceRow, role: CameraRole) async {
        let steps = Self.seatSteps, run = ISO8601DateFormatter().string(from: Date())
        var looks: [(seat: Seat?, view: SideView, hand: [Double])] = [], ears: [Double] = [], elbows: [[Double]] = [], lastMs = 0.0
        for (i, step) in steps.enumerated() {
            if Task.isCancelled { return seatStep = "" }
            seatPrompt = step.words
            seatStep = ""
            seatSound()
            let began = Self.nowMs
            // A way of sitting waits until it is seen, and is then held a moment: on a clock, "lean in" once went by with the person still upright.
            let well = SideView.middle(looks.filter { $0.seat == nil }.map(\.view))
            var seen = 0
            while !Task.isCancelled, step.seat == nil ? Self.nowMs - began < Self.stepMs : seen < Self.enoughLooks && Self.nowMs - began < Self.longestMs {
                try? await Task.sleep(for: .milliseconds(100))
                if step.seat != nil, seen == 0, Self.nowMs - began > 4000 { seatStep = "A little more, so the camera can see it." }
                guard let taken = row.pictureMacMs, taken > lastMs, taken - began > Self.settleMs, let body = row.body,
                      let view = SideView(body), let hand = Self.hand(body) else { continue }
                lastMs = taken
                keepPicture(row, why: "clip", every: 190)
                // Sitting well is only shown with the hands where they were when it was right: on the keys.
                if step.seat == nil, let at = seatHand, hypot(hand[0] - at[0], hand[1] - at[1]) / view.upperArm > 0.12 {
                    seatStep = "Rest your hands on the keys."
                    continue
                }
                if step.seat == nil { seatStep = "" }
                if let seat = step.seat, let well {
                    guard SeatOff(view, from: well, camera: role)[seat] >= Self.seenFrom else { continue }
                    seen += 1
                    seatStep = "Hold it."
                }
                looks.append((step.seat, view, hand))
                if step.seat == nil, let sure = body.earSureness { ears.append(sure) }
                if step.seat == nil, let elbow = body.points[.elbow] { elbows.append([elbow[0], elbow[1] * body.tall]) }
                if looks.count % 5 == 0 { keepPicture(row, why: "shown", says: step.seat?.rawValue ?? "sitting well") }
                append(["run": run, "step": i, "seat": step.seat?.rawValue ?? "tall", "takenMs": taken, "hand": hand, "ear": view.ear, "shoulder": view.shoulder, "upperArm": view.upperArm,
                        "earDown": view.earDown, "shoulderDown": view.shoulderDown, "elbow": body.elbowDegrees ?? NSNull(), "forearm": body.forearmDegrees(camera: role) ?? NSNull()],
                       to: "seat-examples.jsonl")
            }
        }
        if Task.isCancelled { return seatStep = "" }
        guard var (good, unclear) = GoodSeat.shown(looks, earSureness: ears.isEmpty ? nil : ears.sorted()[ears.count / 2], camera: role) else {
            seatStep = "The \(row.key.name) could not see you well enough. Nothing was saved."
            return
        }
        if !elbows.isEmpty { good.elbow = [0, 1].map { i in elbows.map { $0[i] }.sorted()[elbows.count / 2] } }
        (good.lens, good.zoom) = (row.camera?.settings.lens, row.camera?.settings.zoom)
        save(good, headset: seatWithHeadset)
        append(["run": run, "saved": true, "headset": seatWithHeadset, "skipped": seatSkipped.map(\.rawValue), "limits": good.limits, "unclear": unclear.map(\.rawValue)], to: "seat-examples.jsonl")
        let names: [Seat: String] = [.leaning: "leaning in", .slouching: "slouching", .shouldersUp: "shoulders up"]
        seatStep = unclear.isEmpty ? "Saved. This is your good position\(seatWithHeadset ? " with the headset on" : "")." : "Saved. Hard to tell from sitting well: \(unclear.compactMap { names[$0] }.joined(separator: ", "))."
    }
}

/// What is on show, the same here and in the headset.
extension Station {
    /// The hand nearest the arm that is seen, not the far one.
    func nearHand(_ row: DeviceRow) -> [[Double]]? {
        guard let wrist = row.body?.points[.wrist] else { return nil }
        return row.pictureHands.map(\.landmarks).filter { $0.count == 21 }.min { hypot($0[0][0] - wrist[0], $0[0][1] - wrist[1]) < hypot($1[0][0] - wrist[0], $1[0][1] - wrist[1]) }
    }

    var seatSetup: SeatSetup? {
        guard let words = seatPrompt, let row = sideCamera, let role = row.role else { return nil }
        return SeatSetup(words: words, hint: seatStep, chair: chairLean, guide: seatGuide, held: seatHeld, camera: role, jpeg: row.picture, body: row.body, hand: nearHand(row))
    }

    /// Ten times a second at most, and only while it changes.
    fileprivate func showInHeadsets() async {
        var last: SeatSetup?
        while !Task.isCancelled {
            if let now = seatSetup, now != last {
                last = now
                for row in headsets { row.link.send(.seat(now)) }
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        for row in headsets { row.link.send(.seat(nil)) }
    }
}
