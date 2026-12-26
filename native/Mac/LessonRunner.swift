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

    /// Keys sharing a base-layer label (the thumb and pinky Shift, Tab or Enter): each counts for the others.
    func lessonSameKeys() -> [String: Set<String>] {
        var byLabel: [String: Set<String>] = [:]
        for key in drawing?.keys ?? [] {
            let name = label(row: key.row, col: key.col, layer: 0)
            let tapped = (name.components(separatedBy: " / ").first ?? name).lowercased()
            guard !tapped.isEmpty else { continue }
            byLabel[tapped, default: []].insert(key.id)
        }
        var same: [String: Set<String>] = [:]
        for keys in byLabel.values where keys.count > 1 {
            for key in keys { same[key] = keys.subtracting([key]) }
        }
        return same
    }

    private var lessonProgressURL: URL { sessionsRoot.appendingPathComponent("lesson-progress.json") }
    private var lessonRecordURL: URL { sessionsRoot.appendingPathComponent("lesson-game.json") }

    func loadLessonRecord() -> Lessons.Record {
        (try? JSONDecoder().decode(Lessons.Record.self, from: Data(contentsOf: lessonRecordURL))) ?? Lessons.Record()
    }

    private func saveLessonRecord(_ record: Lessons.Record) {
        try? JSONEncoder().encode(record).write(to: lessonRecordURL, options: [.atomic])
    }

    /// The level and streak line, from saved progress.
    func refreshLessonLevel(_ progress: [String: Lessons.Progress]? = nil) {
        let level = Lessons.level(lessonStages, progress: progress ?? loadLessonProgress())
        lessonLevel = [level?.line, loadLessonRecord().streakLine].compactMap { $0 }.joined(separator: ". ")
    }

    func loadLessonProgress() -> [String: Lessons.Progress] {
        guard let data = try? Data(contentsOf: lessonProgressURL) else { return [:] }
        if let progress = try? JSONDecoder().decode([String: Lessons.Progress].self, from: data) { return progress }
        // Kept beside the new one, which the next save writes in its place.
        try? data.write(to: lessonProgressURL.deletingPathExtension().appendingPathExtension("unreadable.json"))
        return [:]
    }

    /// keyfit://lesson/start, lesson/stop: a set of about six minutes over the stages open now.
    func startLesson() {
        guard thumbRun == nil, !busy else { return }
        typingResult = nil
        holdResult = ""
        arrowResult = ""
        let stages = lessonStages
        guard !stages.isEmpty, liveKeymap != nil else {
            notice = "Lessons need the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        rememberBeforeLesson()
        let progress = loadLessonProgress()
        lessonStartProgress = progress
        clearFingerLog()
        lessonCallout = ""
        refreshLessonLevel(progress)
        let open = Lessons.openStages(stages, progress: progress)
        let items = stages.prefix(open).flatMap(\.items)
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        lessonRun = Lessons.Run(items: items, progress: progress, at: Self.nowMs, today: day, sameAs: lessonSameKeys(),
                                eraseKey: lessonPosition("Bksp"), habits: Set(oldKeyboardHabits.map { "key \($0)" }), light: lessonLight)
        lessonStageNames = stages.prefix(open).map(\.name)
        recorder?.note("lessonStart", ["stages": lessonStageNames, "items": items.count, "light": lessonLight.rawValue])
        nextLessonItem()
        Task { await lessonClock() }
    }

    func stopLesson() {
        guard let run = lessonRun else { return }
        recorder?.note("lessonStop", ["tries": run.trials.count])
        saveLessonProgress(run.progress)
        lessonRun = nil
        lessonStep = ""
        lessonResult = endLessonSet(run)
        targetColors = [:]
        setTargets([])
    }

    private func nextLessonItem() {
        var random = SystemRandomNumberGenerator()
        lessonRun?.next(at: Self.nowMs, using: &random)
        showLean()
        showLessonStep()
    }

    /// A key went down while a lesson runs.
    func lessonKey(_ key: String, at: Double) {
        guard lessonRun != nil else { return }
        logFinger(key, at: at)
        let before = lessonRun!.trials.count
        let finished = lessonRun!.press(key, at: at)
        if finished, var trial = lessonRun!.trials.last, lessonRun!.trials.count > before {
            if let first = trial.pressed?.first ?? lessonRun!.items.first(where: { $0.id == trial.item })?.keys.first {
                let parts = first.split(separator: ",").compactMap { Int($0) }
                trial.finger = parts.count == 2 ? wiring?.finger(row: parts[0], col: parts[1]).map { "\($0)" } : nil
            }
            // The headset's call for the first key comes a little after the press; save the try once it can have.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 500))
                self?.saveWithFinger(trial)
            }
            if let best = lessonRun!.newBests.last, best.id == trial.item {
                lessonCallout = "New best!"
            } else if trial.pressed != lessonRun!.items.first(where: { $0.id == trial.item })?.keys {
                lessonCallout = "Try the thumb key for \(prompt(trial.item))."
            } else {
                lessonCallout = ""
            }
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
            // Over from here, so Stop cannot count it twice; nothing else starts until the hands at the last presses are in.
            finishing = true
            lessonRun = nil
            saveLessonProgress(run.progress)
            lessonStep = ""
            lessonResult = endLessonSet(run)
            targetColors = [:]
            setTargets([])
            try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 500))
            if let fingers = reviewFingers(spots: splitSpots, halves: true, of: "lesson"), !fingers.others.isEmpty { lessonResult?.details.append(fingers.line) }
            finishing = false
        }
    }

    /// The tries of the set before this one that got through its measured block.
    private func lastSet() -> [Lessons.Trial]? {
        struct Saved: Decodable { var session: String? }
        guard let text = try? String(contentsOf: sessionsRoot.appendingPathComponent("lesson-runs.jsonl"), encoding: .utf8) else { return nil }
        var sets: [(session: String, tries: [Lessons.Trial])] = []
        for line in text.split(separator: "\n") {
            guard let session = try? JSONDecoder().decode(Saved.self, from: Data(line.utf8)).session,
                  let tried = try? JSONDecoder().decode(Lessons.Trial.self, from: Data(line.utf8)) else { continue }
            if sets.last?.session == session { sets[sets.count - 1].tries.append(tried) } else { sets.append((session, [tried])) }
        }
        return sets.last { $0.session != recorder?.folder.lastPathComponent && $0.tries.contains { $0.block == "measure" } }?.tries
    }

    private func prompt(_ id: String) -> String {
        lessonRun?.items.first { $0.id == id }?.prompt ?? lessonStages.flatMap(\.items).first { $0.id == id }?.prompt ?? id
    }

    /// Ends the game side of a set: the streak counts the day once the measured block is through, the score is kept
    /// for the next set to beat, and the line names what improved. A stopped set loses nothing.
    private func endLessonSet(_ run: Lessons.Run) -> Lessons.Result {
        var record = loadLessonRecord()
        let score = Lessons.score(run.trials)
        let stages = lessonStages
        let wasOpen = Lessons.openStages(stages, progress: lessonStartProgress)
        let nowOpen = Lessons.openStages(stages, progress: run.progress)
        let learned = run.items.filter { !Lessons.learned(lessonStartProgress[$0.id]) && Lessons.learned(run.progress[$0.id]) }
        let result = Lessons.result(run.trials, same: lastSet().flatMap { Lessons.onTheSame(run.trials, $0) }, newBests: run.newBests, newlyLearned: learned.map(\.id),
                                    levelUp: nowOpen > wasOpen ? stages[nowOpen - 1].name : nil, prompt: prompt)
        if Lessons.measured(run), score != nil {
            let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
            record.count(day: day)
            record.finishedMs = (record.finishedMs ?? []).suffix(20) + [Self.nowMs]
            saveLessonRecord(record)
        }
        recorder?.note("lessonSet", ["score": score ?? NSNull(), "line": result.headline, "details": result.details, "streak": record.streakDays])
        lessonCallout = ""
        refreshLessonLevel(run.progress)
        return result
    }

    /// The screen and LEDs: the item to type, and once its glow is due, its next key lit in the finger's colour.
    func showLessonStep() {
        guard let run = lessonRun, let item = run.current else { return }
        let slip = run.slipped.map { key -> String in
            let parts = key.split(separator: ",").compactMap { Int($0) }
            let name = parts.count == 2 ? label(row: parts[0], col: parts[1], layer: 0).components(separatedBy: " / ")[0] : ""
            return "That was \(name.isEmpty ? "another key" : name)."
        }
        lessonStep = slip ?? lessonCallout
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

    /// Fills in the finger the headset saw press the try's first key, then saves the try. Nothing is said of it while
    /// typing: these calls were often wrong, and the review after the lesson, from all presses together, was not.
    private func saveWithFinger(_ trial: Lessons.Trial) {
        var trial = trial
        let first = trial.pressed?.first
        if let first, let seen = recentFingers.last(where: {
            $0.call.key == first && $0.macMs >= trial.shownMacMs - 50 && $0.macMs <= trial.doneMacMs + 50
        }) {
            trial.fingerSeen = "\(seen.call.finger)"
            trial.fingerConfidence = seen.call.confidence
        }
        saveLessonTrial(trial)
    }

    private func saveLessonTrial(_ trial: Lessons.Trial) {
        guard let data = try? JSONEncoder().encode(trial),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        fields["blanks"] = blanksKnown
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
    @Bindable var station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Typing lesson").font(.headline)
                if !station.lessonStageNames.isEmpty {
                    Text("Open: " + station.lessonStageNames.joined(separator: ", ")).foregroundStyle(.secondary)
                }
            }
            Toggle("Leave letters I know blank until I pause", isOn: $station.blanksKnown)
            if !station.lessonLevel.isEmpty { Text(station.lessonLevel).foregroundStyle(.secondary) }
        }
        .task(id: station.liveKeymap != nil && station.drawing != nil) { station.refreshLessonLevel() }
    }
}
