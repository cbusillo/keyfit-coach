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
        var wordsPerMinute: Double
        var sentences: [TypingTest.Sentence]
    }

    private static let typingView = "text box"

    private var earlierTests: [Earlier] {
        let url = sessionsRoot.appendingPathComponent("typing-tests.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONDecoder().decode(Earlier.self, from: Data($0.utf8)) }
    }

    /// keyfit://typing/start?keyboard=logi|split, typing/stop.
    func startTypingTest(on keyboard: TypingTestSetup.Keyboard) {
        guard !busy else { return }
        if keyboard == .split, lessonPosition("a") == nil || lessonPosition("Enter") == nil {
            notice = "The typing test needs the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        if thumbRun != nil { stopThumbTest() }
        lessonStep = ""
        typingResult = nil
        holdResult = ""
        typingShifts = []
        let ownsSession = recorder == nil
        startSession()
        var random = SystemRandomNumberGenerator()
        let numbers = TypingTest.pick(earlier: earlierTests.flatMap { $0.sentences.map(\.number) }, using: &random)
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
        }
        return false
    }

    /// A split-keyboard key during its test.
    func typingKey(row: Int, col: Int, pressed: Bool, at: Double) {
        guard typingRun != nil, typingSetup?.keyboard == .split else { return }
        let key = "\(row),\(col)", name = label(row: row, col: col, layer: 0)
        switch name.components(separatedBy: " / ").first ?? name {
        case "Shift": if pressed { typingShifts.insert(key) } else { typingShifts.remove(key) }
        case "Bksp": if pressed { typingRun?.erase(at: at) }
        case "Enter": if pressed { typingRun?.enter() }
        case let label:
            guard pressed, let character = TypingTest.character(label: label, shift: !typingShifts.isEmpty) else { return }
            typingRun?.type(character, key: key, at: at)
        }
    }

    /// The headset's call for a press. Only a fairly sure one counts, as in the lessons; it shows in the result, not
    /// during the test.
    func typingFinger(_ call: FingerCall, macMs: Double) {
        guard call.confidence >= Lessons.fingerNoteConfidence else { return }
        typingRun?.saw(call.finger, key: call.key, macMs: macMs)
    }

    func finger(of key: String) -> Finger? {
        let parts = key.split(separator: ",").compactMap { Int($0) }
        return parts.count == 2 ? wiring?.finger(row: parts[0], col: parts[1]) : nil
    }

    private func typingClock() async {
        while let run = typingRun, !run.ended {
            // Seen here so the warning shows before the first letter.
            let onLogi = typingSetup?.keyboard == .logi
            typingElsewhere = onLogi && !NSApp.isActive
            typingCapsLock = onLogi && NSEvent.modifierFlags.contains(.capsLock)
            try? await Task.sleep(for: .milliseconds(100))
        }
        if let monitor = typingSetup?.monitor { NSEvent.removeMonitor(monitor) }
        // The headset's calls for the last presses are still on their way; keys stay with the tutor until then.
        try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 700))
        guard let run = typingRun, let setup = typingSetup else { return }
        typingRun = nil
        typingSetup = nil
        if let result = run.result(meant: finger(of:)) { save(result, setup: setup) }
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
        let tests = earlierTests.filter { $0.sentences.count == TypingTest.scored && $0.view == Self.typingView }
        typingHistory = TypingTestSetup.Keyboard.allCases.compactMap { keyboard in
            let speeds = tests.filter { $0.keyboard == keyboard }.map(\.wordsPerMinute).sorted()
            guard let first = speeds.first, let last = speeds.last else { return nil }
            let name = keyboard.name.prefix(1).uppercased() + keyboard.name.dropFirst()
            return speeds.count == 1 ? String(format: "%@: %.0f words a minute (1 test)", name, first)
                : String(format: "%@: %.0f words a minute (middle of %d tests, %.0f to %.0f)", name, speeds[speeds.count / 2], speeds.count, first, last)
        }.joined(separator: ". ")
    }

    /// The words above the sentence while it is typed, and the result after.
    var typingStep: String {
        guard let run = typingRun else {
            return typingResult.map { [$0.line, $0.fingerLine].filter { !$0.isEmpty }.joined(separator: " ") } ?? ""
        }
        if run.ended { return "Done. Working out the result." }
        let place = run.warmingUp ? "Warm-up \(run.finished.count + 1) of \(TypingTest.warmUps)"
            : "Sentence \(run.finished.count - TypingTest.warmUps + 1) of \(TypingTest.scored)"
        return place + ". Read it, type it on the \(typingSetup?.keyboard.name ?? "keyboard"), then press Enter. Fix mistakes as you normally would."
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

struct TypingTestView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Typing test").font(.headline)
                if station.typingRun == nil {
                    Button("Start on the Logi") { station.startTypingTest(on: .logi) }.disabled(station.busy)
                    Button("Start on the split keyboard") { station.startTypingTest(on: .split) }.disabled(station.busy)
                    Text("\(TypingTest.scored) short sentences, about 3 minutes").foregroundStyle(.secondary)
                } else {
                    Button("Stop") { station.stopTypingTest() }
                }
            }
            if !station.typingHistory.isEmpty { Text(station.typingHistory).foregroundStyle(.secondary) }
            if !station.typingStep.isEmpty { Text(station.typingStep).font(.title3).textSelection(.enabled) }
            if let line = station.typingLine { TypingLineView(line: line) }
        }
        .task { station.refreshTypingHistory() }
    }
}
