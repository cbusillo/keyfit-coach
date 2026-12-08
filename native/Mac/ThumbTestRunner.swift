import CryptoKit
import Foundation
import KeyFitKit
import SwiftUI

/// Runs the thumb test on the Mac: shows the target dim, then bright for Go, and feeds keyboard events to
/// `ThumbTest.Run`. Each trial goes into the session and into `thumb-runs.jsonl` in the sessions folder, which
/// Results reads across sessions.
extension Station {
    struct ThumbRunInfo: Codable {
        var run: String
        var purpose: String
        var note: String
        /// A hash of the keymap read from the keyboard, so runs on different layouts are not mixed.
        var layout: String
    }

    /// The thumb keys under test: every right thumb key, and the left ones except the 10° key the thumb holds.
    var thumbTargets: [ThumbTest.Target] {
        (drawing?.keys ?? []).compactMap { key in
            guard let angle = key.angle, !(key.side == .left && angle == ThumbTest.leftRestAngle) else { return nil }
            return ThumbTest.Target(side: key.side, key: key.id, angle: angle)
        }
    }

    var leftRestKey: String? {
        drawing?.keys.first { $0.side == .left && $0.angle == ThumbTest.leftRestAngle }?.id
    }

    /// keyfit://thumb/start?rounds=4&purpose=measure&note=...
    func startThumbTest(rounds: Int, purpose: String, note: String) {
        guard let leftRest = leftRestKey, !thumbTargets.isEmpty else {
            notice = "The thumb test needs the keyboard drawing (start the Mac app with -firmware)."
            return
        }
        var random = SystemRandomNumberGenerator()
        let plan = ThumbTest.plan(thumbTargets, rounds: rounds, using: &random)
        let layout = liveKeymap.map { keymap in
            SHA256.hash(data: Data(keymap.flatMap { $0.flatMap { $0 } }.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] }))
                .prefix(6).map { String(format: "%02x", $0) }.joined()
        } ?? "unknown"
        thumbInfo = ThumbRunInfo(run: ISO8601DateFormatter().string(from: Date()), purpose: purpose, note: note, layout: layout)
        thumbRun = ThumbTest.Run(plan: plan, leftRest: leftRest)
        thumbWait = Double.random(in: ThumbTest.waitRange)
        recorder?.note("thumbStart", ["run": thumbInfo?.run ?? "", "purpose": purpose, "note": note, "layout": layout, "trials": plan.count])
        showThumbStep()
        Task { await thumbClock() }
    }

    func stopThumbTest() {
        recorder?.note("thumbStop", ["run": thumbInfo?.run ?? "", "done": thumbRun?.trials.count ?? 0])
        thumbRun = nil
        thumbInfo = nil
        thumbStep = ""
        dimTargets = []
        setTargets([])
    }

    /// Mac time of a keyboard event, from its board time once the board clock is known.
    func macTime(boardMs: Double, receivedMacMs: Double) -> Double {
        keyboardClock.map { boardMs + $0.offsetMs } ?? receivedMacMs
    }

    func thumbKey(_ key: String, pressed: Bool, at: Double) {
        guard thumbRun != nil else { return }
        let before = thumbRun!.trials.count
        thumbRun!.key(key, pressed: pressed, at: at, wait: thumbWait)
        afterThumbEvent(before: before)
    }

    func thumbBall(side: HandSides.Side, at: Double) {
        guard thumbRun != nil else { return }
        thumbRun!.ballMoved(side: side, at: at, wait: thumbWait)
        afterThumbEvent(before: thumbRun!.trials.count)
    }

    private func afterThumbEvent(before: Int) {
        guard let run = thumbRun, let info = thumbInfo else { return }
        if run.trials.count > before, let trial = run.trials.last {
            saveThumbTrial(trial, info: info)
            thumbWait = Double.random(in: ThumbTest.waitRange)
        }
        showThumbStep()
    }

    /// Checks for Go every few milliseconds while the test runs.
    private func thumbClock() async {
        while thumbRun != nil {
            if case .wait = thumbRun!.phase {
                thumbRun!.tick(at: Date().timeIntervalSince1970 * 1000)
                if case .go = thumbRun!.phase { showThumbStep() }
            }
            if thumbRun?.phase == .done { break }
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    /// The screen and LEDs for the current phase: the target dim while arming and waiting, bright at Go.
    func showThumbStep() {
        guard let run = thumbRun else { return }
        guard let target = run.target else {
            dimTargets = []
            setTargets([])
            thumbStep = "Done: \(run.trials.count) presses. See Results."
            return
        }
        let start = target.side == .right
            ? "Rest your right thumb on the ball, and nudge it to start."
            : "Hold the blue key with your left thumb to start."
        switch run.phase {
        case let .arm(tooSoon):
            setTargets([], others: target.side == .left ? [leftRestKey ?? ""] : [])
            dimTargets = [target.key]
            thumbStep = (tooSoon ? "Too soon: wait for the key to turn bright. " : "") + start
        case .wait:
            setTargets([], others: target.side == .left ? [leftRestKey ?? ""] : [])
            dimTargets = [target.key]
            thumbStep = "Get ready: press the orange key when it turns bright."
        case .go:
            dimTargets = []
            setTargets([target.key])
            thumbStep = "Press it now."
        case .done:
            break
        }
        thumbStep += "  (\(run.index + 1) of \(run.plan.count))"
    }

    private func saveThumbTrial(_ trial: ThumbTest.Trial, info: ThumbRunInfo) {
        guard let data = try? JSONEncoder().encode(trial),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        fields["run"] = info.run
        fields["purpose"] = info.purpose
        fields["note"] = info.note
        fields["layout"] = info.layout
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        recorder?.note("thumbTrial", fields)
        guard let line = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return }
        let url = sessionsRoot.appendingPathComponent("thumb-runs.jsonl")
        if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line + Data("\n".utf8))
            try? handle.close()
        }
    }

    /// Every measured thumb trial so far on the current layout.
    func thumbResults() -> [ThumbTest.Trial] {
        let url = sessionsRoot.appendingPathComponent("thumb-runs.jsonl")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let layout = thumbInfo?.layout
        return text.split(separator: "\n").compactMap { line in
            guard let data = line.data(using: .utf8),
                  let fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  fields["purpose"] as? String == "measure",
                  layout == nil || fields["layout"] as? String == layout
            else { return nil }
            return try? JSONDecoder().decode(ThumbTest.Trial.self, from: data)
        }
    }
}

/// The thumb test's controls and its instruction.
struct ThumbTestView: View {
    @Bindable var station: Station
    @State private var note = ""
    @State private var practice = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Thumb test").font(.headline)
                if station.thumbRun == nil {
                    TextField("Setup note", text: $note).frame(maxWidth: 280)
                    Toggle("Practice only", isOn: $practice)
                    Button("Start (4 rounds)") { station.startThumbTest(rounds: 4, purpose: practice ? "practice" : "measure", note: note) }
                } else {
                    Button("Stop") { station.stopThumbTest() }
                }
            }
            if !station.thumbStep.isEmpty { Text(station.thumbStep).font(.title3) }
            if station.keysHeld {
                Label("Keys held from the Mac: presses go only to the test", systemImage: "lock.fill").foregroundStyle(.orange)
            }
            ThumbResultsView(station: station)
        }
    }
}

/// Thumb keys ranked per half by median time, with the middle half and first-try rate.
struct ThumbResultsView: View {
    let station: Station

    var body: some View {
        let trials = station.thumbResults()
        let ranks = ThumbTest.ranks(trials)
        let wrong = ThumbTest.wrongKeys(trials)
        if trials.isEmpty {
            Text("No measured thumb presses yet.").foregroundStyle(.secondary)
        } else {
            HStack(alignment: .top, spacing: 32) {
                ForEach(HandSides.Side.allCases, id: \.self) { side in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(side.rawValue.capitalized + " thumb, fastest first").font(.subheadline.bold())
                        ForEach(ranks[side] ?? [], id: \.target.key) { rank in
                            Text(line(rank, wrong: wrong[rank.target]))
                                .font(.body.monospacedDigit())
                                .foregroundStyle(rank.enough ? .primary : .secondary)
                        }
                    }
                }
            }
        }
    }

    private func line(_ rank: ThumbTest.Rank, wrong: [String: Int]?) -> String {
        let label = "\(rank.target.angle)° key"
        guard rank.enough else { return "\(label): not enough yet (\(rank.presses) of \(ThumbTest.enoughPresses) presses)" }
        var text = String(format: "%@: %.0f ms (middle half %.0f to %.0f), first try %.0f%%, %d presses",
                          label, rank.medianMs, rank.middleHalf.lowerBound, rank.middleHalf.upperBound, rank.firstTry * 100, rank.presses)
        if let wrong, !wrong.isEmpty {
            text += "; also hit " + wrong.sorted { $0.value > $1.value }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
        }
        return text
    }
}
