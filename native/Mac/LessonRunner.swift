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
        closeLightTest()
        typingResult = nil
        holdResult = ""
        arrowResult = ""
        let stages = lessonStages
        guard !stages.isEmpty, liveKeymap != nil else {
            notice = "Lessons need the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        lessonID = String(Int(Self.nowMs))
        lessonReview = nil
        stoppedEarly = false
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
        // Stopped before the first try: there is nothing to show, and the last lesson's speed is not this one's.
        lessonResult = run.trials.isEmpty ? nil : endLessonSet(run)
        stoppedEarly = !run.trials.isEmpty && !Lessons.measured(run)
        lessonCallout = ""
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
            let recording = recorder, lesson = lessonID
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 500))
                self?.saveWithFinger(trial, lesson: lesson, in: recording)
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
            let presses = takeFingerLog(), lesson = lessonID
            // Beside whatever comes next; it joins the result if that is still up.
            lessonReview = Task { [weak self] in
                guard let self, let fingers = await reviewFingers(presses, spots: splitSpots, halves: true, of: "lesson", lesson: lesson), !fingers.wrongFingers.isEmpty,
                      lessonID == lesson else { return }
                lessonResult?.details.append("Other finger: " + fingers.wrongFingers.joined(separator: "; "))
            }
            finishing = false
        }
    }

    private func prompt(_ id: String) -> String {
        lessonRun?.items.first { $0.id == id }?.prompt ?? lessonStages.flatMap(\.items).first { $0.id == id }?.prompt ?? id
    }

    private var lessonSpeedsURL: URL { sessionsRoot.appendingPathComponent("lesson-speeds.jsonl") }

    /// Ends a set: once it is through its measured block it counts, for the streak, the day's plan and the graph. A stopped one loses nothing.
    private func endLessonSet(_ run: Lessons.Run) -> Lessons.Result {
        var record = loadLessonRecord()
        let stages = lessonStages
        let wasOpen = Lessons.openStages(stages, progress: lessonStartProgress)
        let nowOpen = Lessons.openStages(stages, progress: run.progress)
        let learned = run.items.filter { !Lessons.learned(lessonStartProgress[$0.id]) && Lessons.learned(run.progress[$0.id]) }
        var speeds = ((try? String(contentsOf: lessonSpeedsURL, encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONDecoder().decode(Lessons.Speed.self, from: Data($0.utf8)) }
        if let accuracy = Lessons.accuracy(run.trials) {
            let speed = Lessons.Speed(session: recorder?.folder.lastPathComponent, endedMs: Self.nowMs, wpm: Lessons.wordsPerMinute(run.trials), accuracy: accuracy)
            speeds.append(speed)
            if Lessons.measured(run) {
                record.count(day: ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate]))
                record.finishedMs = (record.finishedMs ?? []).suffix(20) + [Self.nowMs]
                saveLessonRecord(record)
                if let data = try? JSONEncoder().encode(speed), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    fields["lesson"] = lessonID
                    append(fields, to: lessonSpeedsURL.lastPathComponent)
                }
            }
        }
        var result = Lessons.result(run.trials, speeds: Array(speeds.suffix(40)), goal: logiSpeed, newBests: run.newBests, newlyLearned: learned.map(\.id),
                                    levelUp: nowOpen > wasOpen ? stages[nowOpen - 1].name : nil, prompt: prompt)
        if showsPostureCue { result.leaned = timesLeaned }
        recorder?.note("lessonSet", ["wpm": speeds.last?.wpm ?? NSNull(), "accuracy": speeds.last?.accuracy ?? NSNull(), "details": result.details, "streak": record.streakDays])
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
    private func saveWithFinger(_ trial: Lessons.Trial, lesson: String, in recording: SessionRecorder?) {
        var trial = trial
        let first = trial.pressed?.first
        if let first, let seen = recentFingers.last(where: {
            $0.call.key == first && $0.macMs >= trial.shownMacMs - 50 && $0.macMs <= trial.doneMacMs + 50
        }) {
            trial.fingerSeen = "\(seen.call.finger)"
            trial.fingerConfidence = seen.call.confidence
        }
        saveLessonTrial(trial, lesson: lesson, in: recording)
    }

    private func saveLessonTrial(_ trial: Lessons.Trial, lesson: String, in recording: SessionRecorder?) {
        guard let data = try? JSONEncoder().encode(trial),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        fields["session"] = recording?.folder.lastPathComponent ?? NSNull()
        fields["lesson"] = lesson
        fields["blanks"] = blanksKnown
        recording?.note("lessonTrial", fields)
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
