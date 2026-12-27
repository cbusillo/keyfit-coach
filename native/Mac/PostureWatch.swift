import AppKit
import KeyFitKit

/// Watches how the person sits while they type, from a camera at their side (LeanCue in KeyFitKit). Only numbers are kept, in the session. It
/// shows nothing until it is switched on: `keyfit://posture/cue?on=1`.
extension Station {
    private static let cueKey = "postureCue"
    var showsPostureCue: Bool {
        get { UserDefaults.standard.bool(forKey: Self.cueKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.cueKey) }
    }

    /// Runs beside an activity until it is cancelled.
    func watchPosture() async {
        timesLeaned = nil
        guard let row = rows.first(where: { $0.role == .right || $0.role == .left }), let role = row.role else { return }
        var cue = LeanCue(camera: role), lastPictureMs = 0.0
        timesLeaned = 0
        defer {
            leaning = false
            leanCue = nil
            setupFix = nil
            cameraMoved = nil
        }
        var setup = SetupCheck(camera: role), placeChecked = false, seenMs = 0.0
        while !Task.isCancelled {
            // While a lesson waits for its first tap: one thing to put right, gone as soon as it is.
            if introPrompt != nil {
                if let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                    lastPictureMs = taken
                    // Against where it stood at the last lesson. The picture is kept in memory only.
                    if !placeChecked, let now = row.picture {
                        placeChecked = true
                        if let before = cameraPlaces[row.id] {
                            let shift = await Task.detached { CameraPlace.shift(from: before, to: now) }.value
                            if Task.isCancelled { return }
                            cameraMoved = shift.map { $0 > CameraPlace.noticeable } == true ? row.key.name : nil
                            recorder?.note("cameraPlace", ["device": row.key.name, "shift": shift ?? NSNull()])
                        }
                        cameraPlaces[row.id] = now
                    }
                    if let body = row.body { setup.add(body, wristUp: body.wristUpDegrees(hands: row.pictureHands.map(\.landmarks), camera: role)) }
                }
                if row.body != nil, lastPictureMs > 0, Self.nowMs - lastPictureMs < 4000 { seenMs = Self.nowMs }
                // Out of its sight for a while: what it saw before says nothing of now.
                if Self.nowMs - seenMs > LeanCue.gapMs { setup = SetupCheck(camera: role) }
                if setupFix != setup.fix {
                    setupFix = setup.fix
                    recorder?.note("setup", ["fix": setupFix?.rawValue ?? NSNull()])
                }
                try? await Task.sleep(for: .milliseconds(500))
                continue
            }
            setupFix = nil
            cameraMoved = nil
            if introPrompt == nil, !preparing, let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                lastPictureMs = taken
                if let view = row.body.flatMap(SideView.init) {
                    seenMs = taken
                    let was = cue.leaning
                    cue.add(view, ms: taken)
                    leaning = cue.leaning
                    timesLeaned = cue.times
                    recorder?.note("posture", ["takenMs": taken, "ear": view.ear, "shoulder": view.shoulder, "upperArm": view.upperArm, "leaning": cue.leaning])
                    // Sitting back clears it at once; it comes on between tries.
                    if showsPostureCue, !cue.leaning || (!was && lessonRun == nil) { showLean() }
                }
            }
            if leaning, Self.nowMs - seenMs > LeanCue.gapMs {
                cue.lost()
                leaning = false
                if showsPostureCue { showLean() }
            }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    /// Between two tries, so nothing changes while a word is being typed.
    func showLean() {
        guard showsPostureCue, currentActivity != nil, rows.contains(where: { ($0.role == .right || $0.role == .left) && $0.picture != nil }) else { return leanCue = nil }
        if leaning, leanCue == false {
            let sound = NSSound(named: "Purr")
            sound?.volume = 0.35
            sound?.play()
        }
        if leanCue != leaning { leanCue = leaning }
    }
}
