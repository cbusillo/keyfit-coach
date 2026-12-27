import Foundation
import KeyFitKit

/// The arrow comparison (ArrowTest in KeyFitKit). Practice mode keeps the keys from the Mac, so they are tried where they are, whatever they do now. Every
/// press and the verdict go into `arrow-tests.jsonl` in the sessions folder.
extension Station {
    func startArrowTest() {
        guard !busy else { return }
        let sets = [("H J K L", ["h", "j", "k", "l"]), ("J K L ;", ["j", "k", "l", ";"]), ("I J K L", ["j", "k", "i", "l"])]
        let choices = sets.map { name, labels in ArrowTest.Choice(name: name, keys: labels.compactMap { lessonPosition($0) }) }
        guard choices.allSatisfy({ $0.keys.count == 4 }), let home = lessonPosition("J"), let hold = lessonPosition("Space") else {
            notice = "The arrow comparison needs the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        for row in rows { row.recent.forget() }
        var random = SystemRandomNumberGenerator()
        arrowResult = ""
        arrowSeen = [:]
        arrowRunID += 1
        arrowRun = ArrowTest.Run(choices: choices, home: home, hold: hold, using: &random)
        showArrowStep()
    }

    func stopArrowTest() {
        guard arrowRun != nil else { return }
        arrowRun = nil
        targetColors = [:]
        setTargets([])
    }

    func arrowKey(_ key: String, pressed: Bool, at: Double) {
        guard arrowRun != nil else { return }
        if let press = arrowRun!.key(key, pressed: pressed, at: at) {
            let index = arrowRun!.presses.count - 1, run = arrowRunID
            Task { [weak self] in
                // The press shows in the headset's hands a little later.
                try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 400))
                guard let self, arrowRunID == run else { return }
                arrowSeen[index] = lookAtArrow(press)
            }
        }
        guard let run = arrowRun, run.current == nil else { return showArrowStep() }
        // Over: Stop can no longer lose it while the last hands arrive.
        finishing = true
        stopArrowTest()
        arrowResult = "Done. Working out the result."
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(KeyboardPlacement.handLagMs + 700))
            self?.finishArrowTest(run)
            self?.finishing = false
        }
    }

    /// How far the wrist moved for a press, and the finger that made it, from a headset.
    private func lookAtArrow(_ press: ArrowTest.Press) -> (wristMm: Double?, finger: String?) {
        let finger = recentFingers.last { $0.call.key == press.key && abs($0.macMs - press.doneMacMs) < 60 }.map { "\($0.call.finger)" }
        guard let side = drawing?.keys.first(where: { $0.id == press.key })?.side, case let frames = headsetFrames(side),
              let start = ThumbHands.frame(in: frames, at: press.shownMacMs), let end = ThumbHands.frame(in: frames, at: press.doneMacMs) else { return (nil, finger) }
        return (zip(start.points[0], end.points[0]).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot() * 1000, finger)
    }

    private func finishArrowTest(_ run: ArrowTest.Run) {
        let presses = run.presses.enumerated().map { i, press in
            var press = press
            (press.wristMm, press.finger) = arrowSeen[i] ?? (nil, nil)
            return press
        }
        guard let verdict = ArrowTest.verdict(presses, choices: run.choices.count) else { return }
        arrowResult = verdict.line(run.choices, name: keyName)
        struct Row: Encodable {
            var choices: [ArrowTest.Choice]
            var presses: [ArrowTest.Press]
            var verdict: ArrowTest.Verdict
        }
        guard let data = try? JSONEncoder().encode(Row(choices: run.choices, presses: presses, verdict: verdict)),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        fields["at"] = ISO8601DateFormatter().string(from: Date())
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        fields["rules"] = "every key lit; three in a row from one set, sets mixed; Space held"
        append(fields, to: "arrow-tests.jsonl")
    }

    /// The lit key is the whole instruction.
    private func showArrowStep() {
        targetColors = [:]
        setTargets(arrowRun?.lit ?? [])
    }

    var arrowStep: String {
        guard let run = arrowRun, run.current != nil else { return arrowResult }
        // Said once, for the first keys; then only how far it has come.
        return run.done == 0 ? "Press what lights up. Keep Space down." : "\(run.done + 1) of \(run.plan.count)"
    }
}
