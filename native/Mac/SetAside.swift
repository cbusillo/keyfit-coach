import Foundation
import KeyFitKit

/// "Don't count this one": puts everything a lesson changed back to where it was before it, and keeps its tries and recording, marked as
/// set aside. Offered for the last lesson, until something else begins.
extension Station {
    struct LessonBefore {
        var session: String
        var progress: Data?
        var record: Data?
    }

    private static let countedFiles = ["lesson-runs.jsonl", "lesson-speeds.jsonl", "finger-reviews.jsonl"]

    /// Called as a lesson starts.
    func rememberBeforeLesson() {
        guard let session = recorder?.folder.lastPathComponent else { return }
        lessonBefore = LessonBefore(session: session, progress: try? Data(contentsOf: sessionsRoot.appendingPathComponent("lesson-progress.json")),
                                    record: try? Data(contentsOf: sessionsRoot.appendingPathComponent("lesson-game.json")))
    }

    var canSetAside: Bool { lessonBefore != nil && !busy && activityTask == nil }

    func setLessonAside() async {
        guard canSetAside, let before = lessonBefore else { return }
        lessonBefore = nil
        // The last try is saved a little after its press.
        try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 700))
        do {
            for name in Self.countedFiles {
                let url = sessionsRoot.appendingPathComponent(name)
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                let split = Lessons.setAside(text, session: before.session)
                guard !split.aside.isEmpty else { continue }
                // Kept first, so nothing is lost if the second write fails.
                try split.aside.write(to: sessionsRoot.appendingPathComponent("\(before.session)/set-aside-\(name)"), atomically: true, encoding: .utf8)
                try split.kept.write(to: url, atomically: true, encoding: .utf8)
            }
            for (name, data) in [("lesson-progress.json", before.progress), ("lesson-game.json", before.record)] {
                let url = sessionsRoot.appendingPathComponent(name)
                if let data { try data.write(to: url, options: [.atomic]) } else { try? FileManager.default.removeItem(at: url) }
            }
            lessonResult = nil
            lessonStep = "That lesson does not count."
        } catch {
            notice = "Could not set the lesson aside: \(error)"
        }
        refreshLessonLevel()
        refreshNextStep()
    }
}
