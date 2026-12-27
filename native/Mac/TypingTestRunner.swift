import AppKit
import KeyFitKit
import SwiftUI

/// The typing test (TypingTest in KeyFitKit) on the old keyboard or the split one. The old keyboard's typing is read
/// from the key events KeyFit's own window gets, so nothing typed in another app is ever seen; the split one's from
/// its console, in practice mode, with the finger the headset saw. Results go into `typing-tests.jsonl` in the
/// sessions folder.
struct TypingTestSetup {
    enum Keyboard: String, Codable, CaseIterable {
        case logi, split

        var name: String { self == .logi ? "Logi" : "split keyboard" }
    }

    var keyboard: Keyboard
    var session: String?
    /// The test started the recording, so it ends it.
    var ownsSession: Bool
    var monitor: Any?
}

extension Station {
    /// A test from the results file, as far as the summary and the choice of sentences need it.
    private struct Earlier: Decodable {
        var keyboard: TypingTestSetup.Keyboard
        /// How the typing was shown; tests before the text box do not compare with those after.
        var view: String?
        var at: String?
        var wordsPerMinute: Double
        var sentences: [TypingTest.Sentence]
        var fingers: FingerReview.Result?

        /// A whole test of that kind: a full one stopped after eight sentences is no short one.
        func finished(short: Bool) -> Bool {
            sentences.count == (short ? TypingTest.shortScored : TypingTest.scored) && sentences.allSatisfy { TypingTest.isShort($0.number) == short }
        }
    }

    private static let typingView = "text box"

    private var earlierTests: [Earlier] {
        let url = sessionsRoot.appendingPathComponent("typing-tests.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(Earlier.self, from: Data($0.utf8)) }
    }

    /// The old keyboard's latest finished test: the speed to reach.
    var logiSpeed: Double? { earlierTests.last { $0.keyboard == .logi && $0.view == Self.typingView && $0.finished(short: false) }?.wordsPerMinute }

    /// Letters the old keyboard's tests mostly saw another finger press.
    var oldKeyboardHabits: Set<String> { FingerReview.habits(earlierTests.filter { $0.keyboard == .logi }.compactMap(\.fingers)) }

    /// When each finished test in the present view was taken.
    func typingTestDays(_ keyboard: TypingTestSetup.Keyboard) -> [Date] {
        earlierTests.filter { $0.keyboard == keyboard && $0.view == Self.typingView && $0.finished(short: false) }
            .compactMap { $0.at.flatMap { ISO8601DateFormatter().date(from: $0) } }
    }

    /// When each finished short test was taken.
    func shortTestDays(_ keyboard: TypingTestSetup.Keyboard) -> [Date] {
        earlierTests.filter { $0.keyboard == keyboard && $0.finished(short: true) }.compactMap { $0.at.flatMap { ISO8601DateFormatter().date(from: $0) } }
    }

    /// keyfit://typing/start?keyboard=logi|split, typing/stop.
    func startTypingTest(on keyboard: TypingTestSetup.Keyboard, short: Bool = false) {
        guard !busy else { return }
        if keyboard == .split, lessonPosition("a") == nil || lessonPosition("Enter") == nil {
            notice = "The typing test needs the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        if thumbRun != nil { stopThumbTest() }
        lessonStep = ""
        lessonResult = nil
        typingResult = nil
        holdResult = ""
        (arrowResult, asksComfort) = ("", nil)
        typingShifts = []
        clearFingerLog()
        let ownsSession = recorder == nil
        startSession()
        var random = SystemRandomNumberGenerator()
        let numbers = TypingTest.pick(earlier: earlierTests.flatMap { $0.sentences.map(\.number) }, short: short, using: &random)
        typingSetup = TypingTestSetup(keyboard: keyboard, session: recorder?.folder.lastPathComponent, ownsSession: ownsSession)
        typingRun = TypingTest.Run(numbers: numbers)
        recorder?.note("typingStart", ["keyboard": keyboard.rawValue, "sentences": numbers])
        if keyboard == .logi {
            NSApp.activate(ignoringOtherApps: true)
            typingSetup?.monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
                MainActor.assumeIsolated { self?.typingEvent(event) ?? true } ? event : nil
            }
        }
        Task { await typingClock() }
    }

    func stopTypingTest() { typingRun?.stop() }

    /// A key event in KeyFit's window during the old keyboard's test. Returns whether the window still gets it:
    /// only shortcuts do.
    private func typingEvent(_ event: NSEvent) -> Bool {
        guard typingRun != nil, !event.modifierFlags.contains(.command) else { return true }
        let at = Self.nowMs - (ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000
        recorder?.note("otherKey", ["keyCode": Int(event.keyCode), "event": event.type == .keyDown ? "down" : event.type == .keyUp ? "up" : "modifier",
                                    "modifiers": Int(event.modifierFlags.rawValue), "keyMacMs": at])
        guard event.type == .keyDown else { return true }
        switch event.keyCode {
        case 51: typingRun?.erase(word: event.modifierFlags.contains(.option), at: at)
        case 36, 76: if !event.isARepeat { typingRun?.enter() }
        default:
            guard !event.isARepeat, let character = event.characters?.first, character.isASCII, character >= " ", character != "\u{7F}" else { break }
            typingRun?.type(character, capsLock: event.modifierFlags.contains(.capsLock), at: at)
            logFinger(character.lowercased(), at: at)
        }
        return false
    }

    /// A split-keyboard key during its test.
    func typingKey(row: Int, col: Int, pressed: Bool, at: Double) {
        guard typingRun != nil, typingSetup?.keyboard == .split else { return }
        if pressed { logFinger("\(row),\(col)", at: at) }
        let key = "\(row),\(col)", name = label(row: row, col: col, layer: 0)
        switch name.components(separatedBy: " / ").first ?? name {
        case "Shift": if pressed { typingShifts.insert(key) } else { typingShifts.remove(key) }
        case "Bksp": if pressed { typingRun?.erase(at: at) }
        case "Enter": if pressed { typingRun?.enter() }
        case let label:
            guard pressed, let character = TypingTest.character(label: label, shift: !typingShifts.isEmpty) else { return }
            typingRun?.type(character, at: at)
        }
    }

    private func typingClock() async {
        while let run = typingRun, !run.ended {
            // Seen here so the warning shows before the first letter.
            let onLogi = typingSetup?.keyboard == .logi
            // In a headset the window cannot be clicked: it comes back by itself.
            if onLogi, startedFromHeadset, !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            typingElsewhere = onLogi && !NSApp.isActive
            typingCapsLock = onLogi && NSEvent.modifierFlags.contains(.capsLock)
            try? await Task.sleep(for: .milliseconds(100))
        }
        if let monitor = typingSetup?.monitor { NSEvent.removeMonitor(monitor) }
        // The headset's calls for the last presses are still on their way; keys stay with the tutor until then.
        try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 700))
        guard let run = typingRun, let setup = typingSetup else { return }
        finishing = true
        defer { finishing = false }
        typingRun = nil
        typingSetup = nil
        let fingers = await reviewFingers(takeFingerLog(), spots: setup.keyboard == .logi ? FingerReview.ordinaryKeyboard : splitSpots, halves: setup.keyboard == .split,
                                    of: "\(setup.keyboard.rawValue) test")
        if var result = run.result {
            result.fingers = fingers
            save(result, setup: setup)
        }
        if setup.ownsSession, recorder?.folder.lastPathComponent == setup.session { stopSession() }
    }

    private func save(_ result: TypingTest.Result, setup: TypingTestSetup) {
        typingResult = result
        guard let data = try? JSONEncoder().encode(result), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        fields["keyboard"] = setup.keyboard.rawValue
        fields["view"] = Self.typingView
        fields["wordsPerMinute"] = result.wordsPerMinute
        fields["session"] = setup.session ?? NSNull()
        fields["at"] = ISO8601DateFormatter().string(from: Date())
        recorder?.note("typingDone", fields)
        append(fields, to: "typing-tests.jsonl")
        refreshTypingHistory()
    }

    /// Each keyboard's finished tests: the middle speed, and the range once there are several.
    func refreshTypingHistory() {
        typingHistory = [false, true].flatMap { short in TypingTestSetup.Keyboard.allCases.map { (short, $0) } }.compactMap { short, keyboard in
            let speeds = earlierTests.filter { $0.finished(short: short) && $0.view == Self.typingView && $0.keyboard == keyboard }.map(\.wordsPerMinute).sorted()
            guard let first = speeds.first, let last = speeds.last else { return nil }
            let name = (short ? "Short, " : "") + keyboard.name
            return speeds.count == 1 ? String(format: "%@: %.0f WPM (1 test)", name, first)
                : String(format: "%@: %.0f WPM (middle of %d tests, %.0f to %.0f)", name, speeds[speeds.count / 2], speeds.count, first, last)
        }.joined(separator: ". ")
    }

    /// The words above the sentence while it is typed, and the result after.
    var typingStep: String {
        guard let run = typingRun else {
            return typingResult.map { [$0.line, $0.fingers?.line ?? ""].filter { !$0.isEmpty }.joined(separator: " ") } ?? ""
        }
        if run.ended { return "Done. Working out the result." }
        if run.finished.isEmpty { return "Type this on the \(typingSetup?.keyboard.name ?? "keyboard")." }
        return run.warmingUp ? "Warm-up \(run.finished.count + 1) of \(run.warmUps)" : "\(run.finished.count - run.warmUps + 1) of \(run.scored)"
    }

    /// The sentence on screen, with a warning in place of the instruction when one is due.
    var typingLine: TypingTest.Line? {
        guard let run = typingRun, var line = run.line else { return nil }
        line.warning = typingElsewhere ? "Your typing is going to another app. Click the KeyFit window on the Mac."
            : typingCapsLock ? "CAPS LOCK IS ON"
            : run.handLooksShifted ? "Several wrong in a row. Check that your hands are on the home keys."
            : run.early ? "Finish the sentence, then press Enter." : nil
        return line
    }
}

/// Each keyboard's tests so far.
struct TypingHistoryView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Typing tests").font(.headline)
            Text(station.typingHistory.isEmpty ? "None finished yet." : station.typingHistory).foregroundStyle(.secondary)
        }
        .task { station.refreshTypingHistory() }
    }
}
