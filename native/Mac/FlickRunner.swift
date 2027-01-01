import Foundation
import KeyFitKit

/// The flick recording (BallFlicks in KeyFitKit): `keyfit://flicks/start`. Nothing is held back from the Mac, no camera is used, and the session
/// keeps the ball's movement beside what was scrolled.
extension Station {
    /// `rehearsal`: made-up flicks play the person, to see it through without one.
    func startFlicks(rehearsal: Bool = false) {
        guard !busy, activityTask == nil, recorder == nil else { return }
        guard keyboardConnected else { return activityNote = "Plug in the keyboard." }
        lessonResult = nil
        activityNote = "Left ball, at your own ease"
        flickRun = BallFlicks()
        startSession()
        flickTask = Task { [weak self] in
            while !Task.isCancelled, let self, flickRun?.asked != nil {
                try? await Task.sleep(for: .milliseconds(100))
                flickRun?.settle(ms: Self.nowMs)
            }
            self?.endFlicks()
        }
        if rehearsal {
            recorder?.note("rehearsal", [:])
            Task { [weak self] in
                while let self, let asked = flickRun?.asked {
                    try? await Task.sleep(for: .milliseconds(700))
                    for _ in 0 ..< 3 {
                        flickRun?.moved(x: 40, y: asked == .up ? -70 : 70, ms: Self.nowMs)
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
            }
        }
        writeStatus()
    }

    func stopFlicks() { flickTask?.cancel() }

    var flickPrompt: String? { flickRun?.asked.map { $0 == .up ? "Flick up" : "Flick down" } }

    private func endFlicks() {
        guard let run = flickRun else { return }
        let all = run.asked == nil
        recorder?.note("flicks", ["done": all, "flicks": run.flicks.map { ["asked": $0.asked.rawValue, "x": $0.x, "y": $0.y, "fromMs": $0.fromMs, "toMs": $0.toMs] as [String: Any] }])
        flickRun = nil
        flickTask = nil
        stopSession()
        activityNote = all ? "Done. Thank you." : ""
        writeStatus()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.activityNote == "Done. Thank you." { self?.activityNote = "" }
        }
    }
}
