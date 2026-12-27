import Foundation
import KeyFitKit

/// The arrow comparison (ArrowTest in KeyFitKit). Practice mode keeps the keys from the Mac, so the arrows are tried where they
/// are, whatever those keys do now. Every try and the verdict go into `arrow-tests.jsonl` in the sessions folder.
extension Station {
    func startArrowTest() {
        guard !busy else { return }
        let sets = [("H J K L", ["h", "j", "k", "l"]), ("J K L ;", ["j", "k", "l", ";"]), ("I J K L", ["j", "k", "i", "l"])]
        let choices = sets.map { name, labels in ArrowTest.Choice(name: name, keys: labels.compactMap { lessonPosition($0) }) }
        guard choices.allSatisfy({ $0.keys.count == 4 }), let home = lessonPosition("J"), let hold = lessonPosition("Space") else {
            notice = "The arrow comparison needs the keyboard's keymap and drawing: is the keyboard plugged in, and the firmware folder set?"
            return
        }
        var random = SystemRandomNumberGenerator()
        arrowResult = ""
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
        _ = arrowRun!.key(key, pressed: pressed, at: at)
        guard let run = arrowRun, run.current == nil else { return showArrowStep() }
        stopArrowTest()
        guard let verdict = ArrowTest.verdict(run.trials, choices: run.choices.count) else { return }
        arrowResult = verdict.line(run.choices)
        struct Row: Encodable {
            var choices: [ArrowTest.Choice]
            var trials: [ArrowTest.Trial]
            var verdict: ArrowTest.Verdict
        }
        guard let data = try? JSONEncoder().encode(Row(choices: run.choices, trials: run.trials, verdict: verdict)),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        fields["at"] = ISO8601DateFormatter().string(from: Date())
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        append(fields, to: "arrow-tests.jsonl")
    }

    /// The set being tried shows its arrows on its keys. While it is new the wanted key is lit too.
    private func showArrowStep() {
        guard let run = arrowRun, let now = run.current else { return }
        let choice = run.choices[now.choice]
        let labels = Dictionary(uniqueKeysWithValues: ArrowTest.Arrow.allCases.map { (choice.key($0), $0.rawValue) })
        targetColors = [:]
        guard run.ready else { return setTargets([run.home, run.hold], labels: labels) }
        setTargets([run.hold], others: now.counts ? [] : [choice.key(now.arrow)], labels: labels)
    }

    var arrowStep: String {
        guard let run = arrowRun, let now = run.current else { return arrowResult }
        return run.ready ? "Hold Space, press the arrow." : "Press both together, then let go. " + (now.counts ? "" : "Getting used to \(run.choices[now.choice].name).")
    }

    var arrowPrompt: String? { arrowRun.flatMap { run in run.current.map { run.ready ? "Space + " + $0.arrow.rawValue : "j + Space" } } }
}
