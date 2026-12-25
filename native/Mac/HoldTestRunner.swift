import Foundation
import KeyFitKit
import SwiftUI

/// The hold test (HoldTest in KeyFitKit): compares two places for Shift or Command before anything is moved. Practice
/// mode keeps the keys from the Mac, so each key is tried where it is, whatever it does now. Every try and the verdict
/// go into `hold-tests.jsonl` in the sessions folder.
extension Station {
    /// Shift where it is or on the Tab thumb key, and Command on the left pinky or on the Sym thumb key.
    func holdQuestion(_ name: String) -> HoldTest.Question? {
        let pinkyCommand = drawing?.keys.first { $0.angle == nil && label(row: $0.row, col: $0.col, layer: 0) == "Cmd" }?.id
        let setup: (choices: [(String, String?)], letters: String) = name == "command"
            ? ([("Pinky Command", pinkyCommand), ("Sym key", lessonPosition("Sym"))], "cvxzaswqtf")
            : ([("Shift key", lessonPosition("Shift")), ("Tab key", lessonPosition("Tab"))], "qwertadgzv")
        let choices = setup.choices.compactMap { name, key in key.map { HoldTest.Choice(name: name, key: $0) } }
        let letters = setup.letters.compactMap { letter in lessonPosition(String(letter)).map { (letter.uppercased(), $0) } }
        guard choices.count == 2, letters.count == setup.letters.count else { return nil }
        return HoldTest.Question(name: name, choices: choices, letters: Dictionary(uniqueKeysWithValues: letters))
    }

    /// keyfit://hold/start?question=shift|command, hold/stop.
    func startHoldTest(_ name: String) {
        guard !busy else { return }
        guard let question = holdQuestion(name) else {
            notice = "The hold test needs the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        if thumbRun != nil { stopThumbTest() }
        lessonStep = ""
        typingResult = nil
        holdResult = ""
        thumbFrames = [:]
        if recorder == nil { startSession() }
        var random = SystemRandomNumberGenerator()
        holdRun = HoldTest.Run(question: question, at: Self.nowMs, using: &random)
        holdWrists = [:]
        recorder?.note("holdStart", ["question": name])
        showHoldStep()
    }

    func stopHoldTest() {
        guard holdRun != nil else { return }
        holdRun = nil
        targetColors = [:]
        setTargets([])
    }

    func holdKey(_ key: String, pressed: Bool, at: Double) {
        guard holdRun != nil else { return }
        if holdRun!.key(key, pressed: pressed, at: at), let trial = holdRun!.trials.last {
            let index = holdRun!.trials.count - 1
            Task { [weak self] in
                // The press shows in the headset's hands a little later.
                try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 400))
                self?.measureHoldWrist(trial, index: index)
            }
            if holdRun!.current == nil {
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 700))
                    self?.finishHoldTest()
                }
            }
        }
        showHoldStep()
    }

    private func measureHoldWrist(_ trial: HoldTest.Trial, index: Int) {
        guard let run = holdRun, let key = run.question.letters[trial.letter],
              let side = drawing?.keys.first(where: { $0.id == key })?.side, let frames = thumbFrames[side],
              let start = ThumbHands.frame(in: frames, at: trial.shownMacMs), let end = ThumbHands.frame(in: frames, at: trial.doneMacMs)
        else { return }
        let moved = zip(start.points[0], end.points[0]).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot() * 1000
        holdWrists[index] = moved
    }

    private func finishHoldTest() {
        guard let run = holdRun, run.current == nil else { return }
        let trials = run.trials.enumerated().map { i, trial in
            var trial = trial
            trial.wristMm = holdWrists[i]
            return trial
        }
        stopHoldTest()
        guard let verdict = HoldTest.verdict(trials) else { return }
        holdResult = verdict.line(run.question)
        struct Row: Encodable {
            var question: HoldTest.Question
            var trials: [HoldTest.Trial]
            var verdict: HoldTest.Verdict
        }
        guard let data = try? JSONEncoder().encode(Row(question: run.question, trials: trials, verdict: verdict)),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        fields["at"] = ISO8601DateFormatter().string(from: Date())
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        append(fields, to: "hold-tests.jsonl")
    }

    private func showHoldStep() {
        guard let run = holdRun else { return }
        guard let (choice, letter) = run.current, run.ready, let key = run.question.letters[letter] else {
            setTargets([])
            return
        }
        targetColors = [:]
        setTargets([choice.key], others: [key])
    }

    /// The words on screen while it runs, and the result after.
    var holdStep: String {
        guard let run = holdRun else { return holdResult }
        guard let (_, letter) = run.current else { return "Done. Working out the result." }
        guard run.ready else { return "Let go of every key." }
        return "Hold the orange key and press \(letter). \(run.trials.count + 1) of \(run.plan.count)"
    }

    var holdPrompt: [TypingTest.Piece]? {
        guard let run = holdRun, run.ready, let (_, letter) = run.current else { return nil }
        return [TypingTest.Piece(text: letter, state: .rest)]
    }
}

struct HoldTestView: View {
    let station: Station

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Compare key positions").font(.headline)
                if station.holdRun == nil {
                    Button("Shift: here or on Tab") { station.startHoldTest("shift") }.disabled(station.busy)
                    Button("Command: pinky or Sym key") { station.startHoldTest("command") }.disabled(station.busy)
                    Text("40 tries, about 2 minutes").foregroundStyle(.secondary)
                } else {
                    Button("Stop") { station.stopHoldTest() }
                }
            }
            if !station.holdStep.isEmpty { Text(station.holdStep).font(.title3).textSelection(.enabled) }
        }
    }
}
