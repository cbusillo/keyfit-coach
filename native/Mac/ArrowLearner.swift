import AppKit
import KeyFitKit

/// Learning I J K L as arrows (ArrowLearning in KeyFitKit): the same task on the old keyboard, read from the key events KeyFit's own window gets, and on
/// the split one in practice mode, so its keymap does not matter. Every press goes into `arrow-learning.jsonl` in the sessions folder.
extension Station {
    private static let arrowKeys: [(ArrowLearning.Way, String)] = [(.up, "i"), (.left, "j"), (.down, "k"), (.right, "l")]

    private struct Earlier: Decodable {
        var keyboard: ArrowLearning.Keyboard?
        var at: String?
        var summary: ArrowLearning.Summary?
    }

    private var earlierArrows: [Earlier] {
        ((try? String(contentsOf: sessionsRoot.appendingPathComponent("arrow-learning.jsonl"), encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { try? JSONDecoder().decode(Earlier.self, from: Data($0.utf8)) }.filter { $0.summary != nil }
    }

    func startArrows(on keyboard: ArrowLearning.Keyboard) {
        guard !busy else { return }
        arrowMap = Dictionary(uniqueKeysWithValues: Self.arrowKeys.compactMap { way, label in lessonPosition(label).map { ($0, way) } })
        arrowHold = lessonPosition("Space")
        guard keyboard == .logi || arrowMap.count == 4 && arrowHold != nil else {
            notice = "This needs the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        for row in rows { row.recent.forget() }
        var random = SystemRandomNumberGenerator()
        (arrowResult, arrowSeen, asksComfort, arrowHeld) = ("", [:], nil, false)
        arrowRunID += 1
        arrowRun = ArrowLearning.Run(keyboard: keyboard, showsKeys: keyboard == .split && !earlierArrows.contains { $0.keyboard == .split }, using: &random)
        if keyboard == .logi {
            NSApp.activate(ignoringOtherApps: true)
            arrowMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated { self?.oldArrow(event) ?? true } ? event : nil
            }
        }
        showArrows()
    }

    func stopArrows() {
        guard arrowRun != nil else { return }
        arrowRun = nil
        if let arrowMonitor { NSEvent.removeMonitor(arrowMonitor) }
        arrowMonitor = nil
        targetColors = [:]
        setTargets([])
    }

    /// Returns whether the window still gets the key. One held down is one press.
    private func oldArrow(_ event: NSEvent) -> Bool {
        let ways: [UInt16: ArrowLearning.Way] = [123: .left, 124: .right, 125: .down, 126: .up]
        guard arrowRun?.keyboard == .logi, let way = ways[event.keyCode] else { return true }
        if !event.isARepeat { arrow(way, key: nil, at: Self.nowMs - (ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000) }
        return false
    }

    /// A key on the split keyboard.
    func arrowKey(_ key: String, pressed: Bool, at: Double) {
        guard arrowRun?.keyboard == .split else { return }
        if key == arrowHold {
            arrowHeld = pressed
            return showArrows()
        }
        // Without Space it is only a letter.
        guard pressed, arrowHeld, let way = arrowMap[key] else { return }
        arrow(way, key: key, at: at)
    }

    private func arrow(_ way: ArrowLearning.Way, key: String?, at: Double) {
        guard arrowRun != nil else { return }
        let before = arrowRun!.presses.count, shown = arrowRun!.shown.count
        arrowRun!.press(way, key: key, at: at)
        if let key, arrowRun!.presses.count > before {
            let index = before, run = arrowRunID, from = before > 0 ? arrowRun!.presses[before - 1].atMacMs : at - 300
            Task { [weak self] in
                // The press shows in the headset's hands a little later.
                try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 400))
                guard let self, arrowRunID == run else { return }
                arrowSeen[index] = lookAtArrow(key, from: max(from, at - 1500), to: at)
            }
        }
        guard let run = arrowRun, run.done else { return showArrows(pressed: arrowRun!.shown.count < shown ? key : nil) }
        // Over: Stop can no longer lose it while the last hands arrive.
        finishing = true
        stopArrows()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 700))
            self?.finishArrows(run)
            self?.finishing = false
        }
    }

    /// How far the wrist moved for a press, and the finger that made it.
    private func lookAtArrow(_ key: String, from: Double, to: Double) -> (wristMm: Double?, finger: String?) {
        let finger = recentFingers.last { $0.call.key == key && abs($0.macMs - to) < 60 }.map { "\($0.call.finger)" }
        guard let side = drawing?.keys.first(where: { $0.id == key })?.side, case let frames = headsetFrames(side),
              let start = ThumbHands.frame(in: frames, at: from), let end = ThumbHands.frame(in: frames, at: to) else { return (nil, finger) }
        return (zip(start.points[0], end.points[0]).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot() * 1000, finger)
    }

    private func finishArrows(_ run: ArrowLearning.Run) {
        let presses = run.presses.enumerated().map { i, press in
            var press = press
            (press.wristMm, press.finger) = arrowSeen[i] ?? (nil, nil)
            return press
        }
        guard let summary = ArrowLearning.summary(presses) else { return }
        struct Row: Encodable {
            var keyboard: ArrowLearning.Keyboard
            var summary: ArrowLearning.Summary
            var presses: [ArrowLearning.Press]
        }
        guard let data = try? JSONEncoder().encode(Row(keyboard: run.keyboard, summary: summary, presses: presses)),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let at = ISO8601DateFormatter().string(from: Date())
        fields["at"] = at
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        fields["keys"] = run.keyboard == .logi ? "its own arrows" : "I J K L, Space held"
        append(fields, to: "arrow-learning.jsonl")
        arrowResult = String(format: "%.2f seconds a move, %.0f in 100 the wrong way.", summary.moveMs / 1000, summary.wrong)
        if run.keyboard == .split { arrowResult += " " + standingWords }
        asksComfort = at
        refreshNextStep()
    }

    /// Where the set stands against its bar: the last run of each day on the split keyboard, against every one on the old.
    private var standingWords: String {
        let days = Dictionary(grouping: earlierArrows.filter { $0.keyboard == .split }) { $0.at.flatMap { ISO8601DateFormatter().date(from: $0) }.map { Calendar.current.startOfDay(for: $0) } }
        let new = days.sorted { ($0.key ?? .distantPast) < ($1.key ?? .distantPast) }.compactMap { $0.value.last?.summary }
        return switch ArrowLearning.standing(old: earlierArrows.filter { $0.keyboard == .logi }.compactMap(\.summary), new: new) {
        case .needsBaseline: "Next, the same on the Logi."
        case let .learning(day, of): "Day \(day) of \(of)."
        case .passed: "These arrows are good enough to keep."
        case .short: "Not close enough to the Logi yet."
        }
    }

    /// keyfit://arrows/comfort?yes=0|1: how the run just done felt. Kept on this Mac, beside it.
    func answerComfort(_ yes: Bool) {
        guard let at = asksComfort else { return }
        append(["of": at, "comfortable": yes], to: "arrow-learning.jsonl")
        asksComfort = nil
    }

    /// The board says which way to go; a key lights only while the four are first shown.
    private func showArrows(pressed: String? = nil) {
        targetColors = [:]
        guard let run = arrowRun, let way = run.shown.first else { return setTargets([]) }
        let key = arrowMap.first { $0.value == way }?.key, hold = arrowHeld ? nil : arrowHold
        light([key, hold].compactMap { $0 }, pressed: pressed) { [weak self] in if self?.arrowRun != nil { self?.showArrows() } }
    }

    var arrowPrompt: String? { arrowRun?.shown.first?.sign }
    var arrowBoard: ArrowLearning.Board? { arrowRun.flatMap { $0.shown.isEmpty ? $0.board : nil } }

    var arrowStep: String {
        guard let run = arrowRun else { return asksComfort == nil ? arrowResult : arrowResult + " Was that comfortable?" }
        if run.keyboard == .split, !arrowHeld { return "Hold Space." }
        if run.keyboard == .logi, !NSApp.isActive { return "Click KeyFit's window first." }
        // Until the first press; then there is only the board to look at.
        return run.presses.isEmpty && run.shown.isEmpty ? "Move the dot to the ring." : ""
    }
}
