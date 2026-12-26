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
        }
        while !Task.isCancelled {
            if introPrompt == nil, !preparing, let jpeg = row.picture, let taken = row.pictureMacMs, taken > lastPictureMs, Self.nowMs - taken < 2000 {
                lastPictureMs = taken
                let view = await Task.detached(priority: .utility) { SideView(jpeg: jpeg, camera: role) }.value
                if let view {
                    let was = cue.leaning
                    cue.add(view, ms: taken)
                    leaning = cue.leaning
                    timesLeaned = cue.times
                    recorder?.note("posture", ["takenMs": taken, "ear": view.ear, "shoulder": view.shoulder, "upperArm": view.upperArm, "leaning": cue.leaning])
                    // Sitting back clears it at once; it comes on between tries.
                    if showsPostureCue, !cue.leaning || (!was && lessonRun == nil) { showLean() }
                }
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
