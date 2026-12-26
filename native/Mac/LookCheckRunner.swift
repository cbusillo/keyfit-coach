import Foundation
import KeyFitKit

/// The looking check (LookCheck in KeyFitKit). The headset sends where the head points only while this runs. Every try and
/// the verdict go into `look-checks.jsonl` in the sessions folder.
extension Station {
    func startLookCheck() {
        guard !busy, lookTask == nil else { return }
        guard !headsets.isEmpty else {
            notice = "The looking check needs the headset: put it on and open KeyFit."
            return
        }
        let words = ["all", "ask", "had", "has", "add", "dad"].compactMap { word -> (word: String, keys: [String])? in
            let keys = word.compactMap { lessonPosition(String($0)) }
            return keys.count == word.count ? (word, keys) : nil
        }
        // Only keys whose own light works, on the two rows no resting finger covers: on the keyboard the light is all there is
        // to go by, and the home row's was under the fingers.
        let blocked = ledSender.blocked
        let lit = "qwertyuiop1234567890".compactMap { lessonPosition(String($0)) }.filter { key in ledMap[key].map { !blocked.contains($0) } ?? false }
        var random = SystemRandomNumberGenerator()
        let tries = LookCheck.plan(words: words, lit: lit, using: &random)
        guard !tries.isEmpty, ledsOn else {
            notice = "The looking check needs the keyboard and its lights."
            return
        }
        lookHeads = []
        lookResult = ""
        lookTask = Task { [weak self] in
            await self?.runLookCheck(tries)
            guard let self else { return }
            lookRun = nil
            setTargets([])
            lookTask = nil
        }
    }

    func stopLookCheck() { lookTask?.cancel() }

    private func runLookCheck(_ tries: [LookCheck.Try]) async {
        let asked = Self.nowMs
        while lookHeads.isEmpty {
            guard !Task.isCancelled else { return }
            if Self.nowMs - asked > 8000 {
                lookResult = "The headset did not say where your head points."
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        lookRun = LookCheck.Run(tries: tries)
        showLookStep()
        while lookRun?.current != nil {
            guard !Task.isCancelled else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
        // The head at the last press is still on its way.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled, let done = lookRun?.tries else { return }
        let result = LookCheck.result(done, heads: lookHeads.map { ($0.macMs, $0.head.down) })
        lookResult = result.line
        struct Row: Encodable {
            var tries: [LookCheck.Try]
            var result: LookCheck.Result
            var works: Bool
        }
        guard let data = try? JSONEncoder().encode(Row(tries: done, result: result, works: result.works)),
              var fields = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        fields["at"] = ISO8601DateFormatter().string(from: Date())
        fields["session"] = recorder?.folder.lastPathComponent ?? NSNull()
        append(fields, to: "look-checks.jsonl")
    }

    func lookKey(_ key: String, at: Double) {
        guard lookRun != nil else { return }
        lookRun!.press(key, at: at)
        showLookStep()
    }

    private func showLookStep() {
        guard let now = lookRun?.current, now.place != .word, let key = now.wanted else { return setTargets([]) }
        setTargets([key])
    }

    /// The words on screen while it runs, and the result after.
    var lookStep: String { lookRun.map { $0.current?.place.title ?? "Done." } ?? (lookTask == nil ? lookResult : "One moment.") }
    var lookWord: String? { lookRun?.current.flatMap { $0.place == .word ? $0.word : nil } }
    var lookTyped: [TypingTest.Piece]? {
        lookRun?.current.flatMap { $0.place == .word ? [TypingTest.Piece(text: String($0.word.prefix($0.pressedMs.count)), state: .right)] : nil }
    }
}
