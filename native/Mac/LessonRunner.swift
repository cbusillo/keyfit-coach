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

    /// Every Shift on the keyboard, thumb and pinky.
    var lessonShiftKeys: Set<String> { Set((drawing?.keys ?? []).filter { label(row: $0.row, col: $0.col, layer: 0) == "Shift" }.map(\.id)) }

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
        (arrowResult, asksComfort) = ("", nil)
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
        looksDown = LooksDown()
        clearFingerLog()
        refreshLessonLevel(progress)
        let open = Lessons.openStages(stages, progress: progress), plan = Lessons.plan(stages, progress: progress, speeds: lessonSpeeds), items = plan.items
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        lessonRun = Lessons.Run(items: items, progress: progress, at: Self.nowMs, today: day, sameAs: lessonSameKeys(),
                                eraseKey: lessonPosition("Bksp"), habits: Set(oldKeyboardHabits.map { "key \($0)" }),
                                focus: Lessons.focus(latestLessonTrials(2), items: items, lately: latestLessonTrials(4)), plan: plan, shiftKeys: lessonShiftKeys)
        lessonStageNames = stages.prefix(open).map(\.name)
        recorder?.note("lessonStart", ["stages": lessonStageNames, "items": items.count, "course": plan.course.rawValue, "newKeys": plan.newKeys.map(\.prompt)])
        nextLessonItem()
        Task { await lessonClock() }
    }

    /// Said before the first tap, for the letters this lesson mixes: "C with the middle finger, V straight down."
    var lessonCue: String? {
        let progress = loadLessonProgress(), items = Lessons.plan(lessonStages, progress: progress, speeds: lessonSpeeds).items
        guard let letters = Lessons.focus([], items: items, lately: latestLessonTrials(4)).mixup?.letters else { return nil }
        let reviews = ((try? String(contentsOf: sessionsRoot.appendingPathComponent("finger-reviews.jsonl"), encoding: .utf8)) ?? "").split(separator: "\n").suffix(4)
            .compactMap { try? JSONDecoder().decode(FingerReview.Result.self, from: Data($0.utf8)) }
        let cues = FingerReview.cues(for: letters.sorted(), from: reviews)
        return cues.isEmpty ? nil : cues.joined(separator: ", ") + "."
    }

    /// The tries of the latest lessons that got somewhere, for what practice works on.
    private func latestLessonTrials(_ lessons: Int) -> [Lessons.Trial] {
        struct Line: Decodable { var lesson: String? }
        let lines = ((try? String(contentsOf: sessionsRoot.appendingPathComponent("lesson-runs.jsonl"), encoding: .utf8)) ?? "").split(separator: "\n").suffix(1500)
        let all = lines.compactMap { line -> (lesson: String, trial: Lessons.Trial)? in
            let data = Data(line.utf8)
            guard let lesson = (try? JSONDecoder().decode(Line.self, from: data))?.lesson, let trial = try? JSONDecoder().decode(Lessons.Trial.self, from: data) else { return nil }
            return (lesson, trial)
        }
        let counted = Dictionary(grouping: all, by: \.lesson).filter { $0.value.contains { $0.trial.block == "practice" } }.keys.sorted().suffix(lessons)
        return all.filter { counted.contains($0.lesson) }.map(\.trial)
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
    func lessonKey(_ key: String, shift: Bool = false, at: Double) {
        guard lessonRun != nil else { return }
        logFinger(key, at: at, wanted: lessonRun!.missing(key))
        let before = lessonRun!.trials.count
        let finished = lessonRun!.press(key, shift: shift, at: at)
        if finished, var trial = lessonRun!.trials.last, lessonRun!.trials.count > before {
            if let first = trial.pressed?.first ?? lessonRun!.item(trial.item)?.keys.first {
                let parts = first.split(separator: ",").compactMap { Int($0) }
                trial.finger = parts.count == 2 ? wiring?.finger(row: parts[0], col: parts[1]).map { "\($0)" } : nil
            }
            // The headset's call for the first key comes a little after the press; save the try once it can have.
            let recording = recorder, lesson = lessonID
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 500))
                self?.saveWithFinger(trial, lesson: lesson, in: recording)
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
                guard let self, let fingers = await reviewFingers(presses, spots: splitSpots, halves: true, of: "lesson", lesson: lesson), lessonID == lesson else { return }
                lessonResult?.wrongFinger = fingers.mostWrong?.line
                if !fingers.wrongFingers.isEmpty { lessonResult?.details.append("Other finger: " + fingers.wrongFingers.joined(separator: "; ")) }
            }
            finishing = false
        }
    }

    private func prompt(_ id: String) -> String {
        lessonRun?.item(id)?.prompt ?? lessonStages.flatMap(\.items).first { $0.id == id }?.prompt ?? id.split(separator: " ").last.map(String.init) ?? id
    }

    /// The lessons that counted, oldest first.
    var lessonSpeeds: [Lessons.Speed] {
        ((try? String(contentsOf: lessonSpeedsURL, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? JSONDecoder().decode(Lessons.Speed.self, from: Data($0.utf8)) }
            .map { var speed = $0; if !trustsRoom { speed.standing = nil }; return speed }
    }

    private var lessonSpeedsURL: URL { sessionsRoot.appendingPathComponent("lesson-speeds.jsonl") }

    /// Ends a set: once it is through its measured block it counts, for the streak, the day's plan and the graph. A stopped one loses nothing.
    private func endLessonSet(_ run: Lessons.Run) -> Lessons.Result {
        var record = loadLessonRecord()
        let stages = lessonStages
        let wasOpen = Lessons.openStages(stages, progress: lessonStartProgress)
        let nowOpen = Lessons.openStages(stages, progress: run.progress)
        let learned = run.items.filter { !Lessons.learned(lessonStartProgress[$0.id]) && Lessons.learned(run.progress[$0.id]) }
        var speeds = lessonSpeeds
        if let accuracy = Lessons.accuracy(run.trials) {
            var speed = Lessons.Speed(session: recorder?.folder.lastPathComponent, endedMs: Self.nowMs, wpm: Lessons.wordsPerMinute(run.trials), accuracy: accuracy)
            speed.sentences = Lessons.sentenceAccuracy(run.trials)
            speed.everyday = Lessons.everyday(run.trials)
            let says = endRoom()
            if trustsRoom { speed.standing = says }
            speeds.append(speed)
            if Lessons.measured(run) {
                record.count(day: ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate]))
                record.finishedMs = (record.finishedMs ?? []).suffix(20) + [Self.nowMs]
                saveLessonRecord(record)
                if let data = try? JSONEncoder().encode(speed), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    fields["lesson"] = lessonID
                    if let says { fields["roomSays"] = says ? "standing" : "sitting" }
                    append(fields, to: lessonSpeedsURL.lastPathComponent)
                }
            }
        }
        var result = Lessons.result(run.trials, speeds: Array(speeds.suffix(40)), goal: logiSpeed, newBests: run.newBests, newlyLearned: learned.map(\.id),
                                    levelUp: nowOpen > wasOpen ? stages[nowOpen - 1].name : nil, prompt: prompt)
        if let seat = endSeatLesson(counts: Lessons.measured(run)) { (result.headOver, result.headOverBefore) = (seat.now, seat.before) }
        if showsPostureCue, let seatTally, seatTally.lesson == nil {
            if seatTally.hidesEar { result.hidEar = true } else { result.postureUnseen = true }
        }
        if trustsRoom { result.position = Lessons.otherPosition(speeds) }
        result.lookedDown = looksDown.times
        // Said afterward: the keys that have a thumb key of their own, pressed with the other.
        let other = Dictionary(grouping: run.trials.filter { trial in trial.pressed != run.item(trial.item)?.keys && trial.pressed != nil }, by: \.item)
        if !other.isEmpty { result.details.append("Not the thumb key: " + other.sorted { $0.key < $1.key }.map { "\(prompt($0.key)) \($0.value.count)" }.joined(separator: ", ")) }
        recorder?.note("lessonSet", ["wpm": speeds.last?.wpm ?? NSNull(), "accuracy": speeds.last?.accuracy ?? NSNull(), "details": result.details, "lookedDown": result.lookedDown ?? NSNull(), "streak": record.streakDays])
        refreshLessonLevel(run.progress)
        return result
    }

    /// The screen and LEDs: the item to type, and once its glow is due, its next key lit in the finger's colour.
    func showLessonStep() {
        guard let run = lessonRun, let item = run.current else { return }
        // What to type is at the top and nothing else is said while typing; a slip shows in red right there.
        lessonStep = ""
        guard let key = run.wantedKey, run.glowing(at: Self.nowMs) else {
            targetColors = [:]
            setTargets([])
            return
        }
        let parts = key.split(separator: ",").compactMap { Int($0) }
        let finger = parts.count == 2 ? wiring?.finger(row: parts[0], col: parts[1]) : nil
        targetColors = finger.map { [key: $0.rgb] } ?? [:]
        // A capital is two keys: the thumb's Shift with it.
        setTargets([key] + (run.wantsShift ? [lessonPosition("Shift")].compactMap { $0 } : []))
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
