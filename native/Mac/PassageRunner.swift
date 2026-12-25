import Foundation
import KeyFitKit
import SwiftUI

/// The passage test on the split keyboard (PassageTest in KeyFitKit): shows the text, lights the next key when it is
/// needed, takes each press's finger from the headset, and saves the result into `passage-runs.jsonl` in the sessions
/// folder.
extension Station {
    /// keyfit://passage/start, passage/stop.
    func startPassage() {
        guard !drilling, baselineStartMs == nil else { return }
        let sentence = Int.random(in: 0 ..< 1000)
        let text = PassageTest.text(from: sentence)
        let strokes = PassageTest.strokes(for: text, position: lessonPosition)
        guard Set(text).allSatisfy({ strokes[$0] != nil }) else {
            notice = "The passage test needs the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        if thumbRun != nil { stopThumbTest() }
        lessonStep = ""
        passageOwnsSession = recorder == nil
        startSession()
        passageSession = recorder?.folder.lastPathComponent
        passageResult = nil
        passageCallout = ""
        passageRun = PassageTest.Run(text: text, strokes: strokes, shiftKeys: keys(labelled: "Shift"), ignoredKeys: keys(labelled: "Bksp"), at: Self.nowMs)
        recorder?.note("passageStart", ["text": text])
        Task { await passageClock() }
    }

    func stopPassage() { passageRun?.stop() }

    private func keys(labelled label: String) -> Set<String> {
        guard let key = lessonPosition(label) else { return [] }
        return (lessonSameKeys()[key] ?? []).union([key])
    }

    func passageKey(_ key: String, pressed: Bool, at: Double) {
        guard passageRun != nil else { return }
        if passageRun!.key(key, pressed: pressed, at: at) == .right { passageCallout = "" }
        showPassageHint()
    }

    /// The headset's call for a press. Only a fairly sure one counts, as in the lessons.
    func passageFinger(_ call: FingerCall, macMs: Double) {
        guard passageRun != nil, call.confidence >= Lessons.fingerNoteConfidence,
              let press = passageRun!.saw(call.finger, key: call.key, macMs: macMs),
              let meant = finger(of: call.key), meant != .thumb, meant != call.finger else { return }
        passageCallout = "\(press.character.uppercased()) looked like your \(call.finger) finger; it's meant for your \(meant)."
    }

    func finger(of key: String) -> Finger? {
        let parts = key.split(separator: ",").compactMap { Int($0) }
        return parts.count == 2 ? wiring?.finger(row: parts[0], col: parts[1]) : nil
    }

    private func showPassageHint() {
        let key = passageRun?.hint(at: Self.nowMs, shiftKey: lessonPosition("Shift"))
        guard targets != Set([key].compactMap { $0 }) else { return }
        targetColors = key.flatMap { key in finger(of: key).map { [key: $0.rgb] } } ?? [:]
        setTargets([key].compactMap { $0 })
    }

    private func passageClock() async {
        while let run = passageRun, !run.ended {
            passageRun?.tick(at: Self.nowMs)
            showPassageHint()
            try? await Task.sleep(for: .milliseconds(20))
        }
        showPassageHint()
        // The headset's calls for the last presses are still on their way; keys stay with the tutor until then.
        try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 700))
        guard let run = passageRun else { return }
        passageRun = nil
        passageCallout = ""
        if run.index > 0 { save(run.result(meant: finger(of:))) }
        if passageOwnsSession, recorder?.folder.lastPathComponent == passageSession { stopSession() }
    }

    private func save(_ result: PassageTest.Result) {
        passageResult = result
        guard let data = try? JSONEncoder().encode(result), var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        recorder?.note("passageDone", fields)
        fields["session"] = passageSession ?? NSNull()
        fields["at"] = ISO8601DateFormatter().string(from: Date())
        append(fields, to: "passage-runs.jsonl")
    }

    /// The words above the text while it is typed, and the result after.
    var passageStep: String {
        if passageRun != nil {
            return passageCallout.isEmpty ? "Type this. After a slip, just press the right key; no need to go back." : passageCallout
        }
        return passageResult.map { $0.speedLine + " " + $0.fingerLine } ?? ""
    }
}

struct PassageView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Typing test").font(.headline)
                if station.passageRun == nil {
                    Button("Start (5 minutes, on the split keyboard)") { station.startPassage() }
                        .disabled(station.drilling || station.baselineStartMs != nil)
                } else {
                    Button("Stop") { station.stopPassage() }
                }
            }
            if !station.passageStep.isEmpty { Text(station.passageStep).font(.title3).textSelection(.enabled) }
            if let line = station.passageRun?.line { PassageLineView(line: line) }
        }
    }
}
