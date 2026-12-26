import Foundation
import KeyFitKit

/// Practice mode: while a thumb test runs, the keyboard itself sends the computer no key or pointer reports, so a
/// drill can use real chords (Cmd+Tab, Cmd+Q) without them reaching macOS, while the console feed carries every
/// press as usual (firmware `KEYFIT_PRACTICE`). The Mac asks for it again every half second; with no word for two
/// seconds, because KeyFit hung or quit or the cable came out, the keyboard goes back to normal typing by itself.
/// A seize from macOS was tried first and refused ("not privileged") for an ordinary app.
extension Station {
    static let practiceEveryMs = 500
    /// The one thing about practice mode that is said: the drill takes no presses until the keyboard keeps them.
    static let keysReachTheMac = "Paused. Keys are still going to the Mac."

    /// Keeps practice mode on exactly while a drill is under way; not while one started here only waits for its first tap (WayOut.swift).
    func followPracticeMode() {
        let running = withObservationTracking { drilling && !waitsFree } onChange: { [weak self] in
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
        let (wanted, askedMs, result) = await practiceLine.ask()
        switch result {
        case let .success(now):
            keysHeld = now
            // From when it was asked: the keyboard's own two seconds began no earlier.
            practiceHeardMs = askedMs
            practiceProblem = wanted && !now ? Self.keysReachTheMac : nil
        case let .failure(error):
            // One missed answer changes nothing while the keyboard still holds its keys from the last one.
            guard !practiceHolds else { return }
            keysHeld = false
            practiceProblem = wanted ? Self.keysReachTheMac : nil
            if wanted { notice = "The keyboard did not keep its keys from the Mac: \(error)" }
        }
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

    func ask() async -> (wanted: Bool, askedMs: Double, result: Result<Bool, any Error>) {
        await withCheckedContinuation { answer in
            queue.async { [self] in
                let wanted = wanted, askedMs = Date().timeIntervalSince1970 * 1000
                answer.resume(returning: (wanted, askedMs, Result { try ViaKeyboard.practice(wanted) }))
            }
        }
    }
}
