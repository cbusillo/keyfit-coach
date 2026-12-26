import Foundation
import KeyFitKit

/// Practice mode: while a thumb test runs, the keyboard itself sends the computer no key or pointer reports, so a
/// drill can use real chords (Cmd+Tab, Cmd+Q) without them reaching macOS, while the console feed carries every
/// press as usual (firmware `KEYFIT_PRACTICE`). The Mac asks for it again every half second; with no word for two
/// seconds, because KeyFit hung or quit or the cable came out, the keyboard goes back to normal typing by itself.
/// A seize from macOS was tried first and refused ("not privileged") for an ordinary app.
extension Station {
    static let practiceEveryMs = 500

    /// Keeps practice mode on exactly while a drill is under way.
    func followPracticeMode() {
        let running = withObservationTracking { drilling } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.followPracticeMode() }
        }
        practiceLine.wanted = running
        if running, practiceTask == nil {
            practiceTask = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.askPractice()
                    try? await Task.sleep(for: .milliseconds(Self.practiceEveryMs))
                }
            }
        } else if !running, let task = practiceTask {
            task.cancel()
            practiceTask = nil
            Task { await askPractice() }
        }
    }

    /// Whether the keyboard has just said that its keys go only to the tutor. A drill takes no presses otherwise: Command and Q
    /// would have quit an app.
    var practiceHolds: Bool { keysHeld && Self.nowMs - practiceHeardMs < 1900 }

    /// Tells the keyboard what is wanted now, and records what it says it is.
    private func askPractice() async {
        let (wanted, result) = await practiceLine.ask()
        switch result {
        case let .success(now):
            keysHeld = now
            practiceHeardMs = Self.nowMs
            practiceProblem = wanted && !now ? "The keyboard did not go into practice mode, so the drill waits." : nil
        case let .failure(error):
            keysHeld = false
            practiceProblem = wanted ? "The drill waits: keys would still reach the Mac. \(error)" : nil
        }
        if let practiceProblem { notice = practiceProblem }
    }
}

/// One request at a time, each saying what is wanted when it goes out: a late "on" can no longer follow the "off" after it.
final class PracticeLine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "keyfit.practice")
    private let lock = NSLock()
    private var wish = false
    var wanted: Bool {
        get { lock.withLock { wish } }
        set { lock.withLock { wish = newValue } }
    }

    func ask() async -> (Bool, Result<Bool, any Error>) {
        await withCheckedContinuation { answer in
            queue.async { [self] in
                let wanted = wanted
                answer.resume(returning: (wanted, Result { try ViaKeyboard.practice(wanted) }))
            }
        }
    }
}
