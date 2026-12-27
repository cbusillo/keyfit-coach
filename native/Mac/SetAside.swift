import Foundation
import KeyFitKit

/// "Don't count this one": puts everything a lesson changed back to where it was before it, and keeps its tries and recording, marked as
/// set aside. Offered for the last lesson, until something else begins.
extension Station {
    struct LessonBefore {
        var lesson: String
        var folder: URL
        var progress: Data?
        var record: Data?
    }

    private static let countedFiles = ["lesson-runs.jsonl", "lesson-speeds.jsonl", "finger-reviews.jsonl", "posture-lessons.jsonl"]

    /// nil when there is no such file. One that is there but cannot be read is an error, never taken for none.
    private func contents(_ name: String) throws -> Data? {
        let url = sessionsRoot.appendingPathComponent(name)
        do { return try Data(contentsOf: url) } catch CocoaError.fileReadNoSuchFile where FileManager.default.fileExists(atPath: sessionsRoot.path) { return nil }
    }

    /// Called as a lesson starts, once it has its name.
    func rememberBeforeLesson() {
        lessonBefore = nil
        guard let folder = recorder?.folder else { return }
        do {
            lessonBefore = try LessonBefore(lesson: lessonID, folder: folder, progress: contents("lesson-progress.json"), record: contents("lesson-game.json"))
        } catch { recorder?.note("cannotSetAside", ["why": "\(error)"]) }
    }

    var canSetAside: Bool { lessonBefore != nil && !busy && activityTask == nil }

    func setLessonAside() async {
        guard canSetAside, let before = lessonBefore else { return }
        settingAside = true
        defer { settingAside = false }
        // The last try is saved a little after its press, and the finger review when it is worked out.
        try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 700))
        await lessonReview?.value
        putBack(before)
        settingAside = false
        refreshNextStep()
    }

    /// Asked once: when it fails, what the lesson saved stays and says so.
    func putBack(_ before: LessonBefore) {
        stoppedEarly = false
        do {
            // Everything is read before anything is changed.
            let parts = try Self.countedFiles.compactMap { name in
                try contents(name).map { (name: name, split: Lessons.setAside(String(decoding: $0, as: UTF8.self), lesson: before.lesson)) }
            }.filter { !$0.split.aside.isEmpty }
            // Kept first, so nothing is lost if a later write fails; then it can simply be done again.
            for part in parts {
                let kept = before.folder.appendingPathComponent("set-aside-\(before.lesson)-\(part.name)")
                try part.split.aside.write(to: kept, atomically: true, encoding: .utf8)
            }
            for (name, data) in [("lesson-progress.json", before.progress), ("lesson-game.json", before.record)] {
                let url = sessionsRoot.appendingPathComponent(name)
                if let data { try data.write(to: url, options: [.atomic]) } else if try contents(name) != nil { try FileManager.default.removeItem(at: url) }
            }
            for part in parts { try part.split.kept.write(to: sessionsRoot.appendingPathComponent(part.name), atomically: true, encoding: .utf8) }
            lessonBefore = nil
            lessonResult = nil
            lessonStep = "That lesson does not count."
        } catch {
            notice = "Could not set the lesson aside. Try it again. \(error)"
        }
        refreshLessonLevel()
    }
}
