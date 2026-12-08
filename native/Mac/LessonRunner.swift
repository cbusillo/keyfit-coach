import Foundation
import KeyFitKit
import SwiftUI

/// Basic-typing lessons on the Mac (Lessons in KeyFitKit): names the item, lights its key in the finger's colour
/// once its glow is due, and reads the keyboard's presses. Progress per item is kept in `lesson-progress.json` and
/// every try in `lesson-runs.jsonl`, both in the sessions folder.
extension Station {
    /// "row,col" of each label on the base layer, a thumb key first when a label is on more than one key.
    func lessonPosition(_ label: String) -> String? {
        let keys = (drawing?.keys ?? []).sorted { ($0.angle == nil ? 1 : 0) < ($1.angle == nil ? 1 : 0) }
        return keys.first { key in
            let name = self.label(row: key.row, col: key.col, layer: 0)
            let tapped = name.components(separatedBy: " / ").first ?? name
            return tapped.caseInsensitiveCompare(label) == .orderedSame
        }?.id
    }

    var lessonStages: [Lessons.Stage] { Lessons.stages(position: lessonPosition) }

    private var lessonProgressURL: URL { sessionsRoot.appendingPathComponent("lesson-progress.json") }

    func loadLessonProgress() -> [String: Lessons.Progress] {
        (try? JSONDecoder().decode([String: Lessons.Progress].self, from: Data(contentsOf: lessonProgressURL))) ?? [:]
    }

    /// keyfit://lesson/start, lesson/stop: a set of about six minutes over the stages open now.
    func startLesson() {
        guard thumbRun == nil, lessonRun == nil else { return }
        let stages = lessonStages
        guard !stages.isEmpty, liveKeymap != nil else {
            notice = "Lessons need the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        let progress = loadLessonProgress()
        let open = Lessons.openStages(stages, progress: progress)
        let items = stages.prefix(open).flatMap(\.items)
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        lessonRun = Lessons.Run(items: items, progress: progress, at: Self.nowMs, today: day)
        lessonStageNames = stages.prefix(open).map(\.name)
        recorder?.note("lessonStart", ["stages": lessonStageNames, "items": items.count])
        nextLessonItem()
        Task { await lessonClock() }
    }

    func stopLesson() {
        guard let run = lessonRun else { return }
        recorder?.note("lessonStop", ["tries": run.trials.count])
        saveLessonProgress(run.progress)
        lessonRun = nil
        lessonStep = ""
        targetColors = [:]
        setTargets([])
    }

    private func nextLessonItem() {
        var random = SystemRandomNumberGenerator()
        lessonRun?.next(at: Self.nowMs, using: &random)
        showLessonStep()
    }

    /// A key went down while a lesson runs.
    func lessonKey(_ key: String, at: Double) {
        guard lessonRun != nil else { return }
        let before = lessonRun!.trials.count
        let finished = lessonRun!.press(key, at: at)
        if finished, let trial = lessonRun!.trials.last, lessonRun!.trials.count > before {
            saveLessonTrial(trial)
            saveLessonProgress(lessonRun!.progress)
            nextLessonItem()
        } else {
            showLessonStep()
        }
    }

    /// Lights the target when its glow is due, every few milliseconds while a lesson runs.
    private func lessonClock() async {
        while let run = lessonRun, !run.done {
            if run.glowing(at: Self.nowMs), let key = run.wantedKey, !targets.contains(key) { showLessonStep() }
            try? await Task.sleep(for: .milliseconds(5))
        }
        if lessonRun?.done == true {
            let run = lessonRun!
            let measured = run.trials.filter { $0.block == "measure" }
            let before = measured.filter(\.beforeGlow).count
            lessonStep = "Set done: \(run.trials.count) tries, \(before) of \(measured.count) measured ones before the glow."
            saveLessonProgress(run.progress)
            lessonRun = nil
            targetColors = [:]
            setTargets([])
        }
    }

    /// The screen and LEDs: the item to type, and once its glow is due, its next key lit in the finger's colour.
    func showLessonStep() {
        guard let run = lessonRun, let item = run.current else { return }
        let block = run.block == "warm-up" ? "Warm-up" : run.block == "measure" ? "Measured" : "Practice"
        lessonStep = "Rest both hands on the home row. Type: \(item.prompt)   (\(block)\(run.cold ? ", first try today: no glow for 3 s" : ""))"
        guard let key = run.wantedKey, run.glowing(at: Self.nowMs) else {
            targetColors = [:]
            setTargets([])
            return
        }
        let parts = key.split(separator: ",").compactMap { Int($0) }
        let finger = parts.count == 2 ? wiring?.finger(row: parts[0], col: parts[1]) : nil
        targetColors = finger.map { [key: $0.rgb] } ?? [:]
        setTargets([key])
    }

    private func saveLessonProgress(_ progress: [String: Lessons.Progress]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(progress).write(to: lessonProgressURL, options: [.atomic])
    }

    private func saveLessonTrial(_ trial: Lessons.Trial) {
        guard let data = try? JSONEncoder().encode(trial),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        recorder?.note("lessonTrial", fields)
        guard let line = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return }
        let url = sessionsRoot.appendingPathComponent("lesson-runs.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line + Data("\n".utf8))
            try? handle.close()
        }
    }
}

/// The lesson's controls, its line, and per item how often it was typed before the glow.
struct LessonView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Typing lesson").font(.headline)
                if station.lessonRun == nil {
                    Button("Start a set (about 6 minutes)") { station.startLesson() }.disabled(station.thumbRun != nil)
                } else {
                    Button("Stop") { station.stopLesson() }
                }
                if !station.lessonStageNames.isEmpty {
                    Text("Open: " + station.lessonStageNames.joined(separator: ", ")).foregroundStyle(.secondary)
                }
            }
            if !station.lessonStep.isEmpty { Text(station.lessonStep).font(.title3) }
        }
    }
}
