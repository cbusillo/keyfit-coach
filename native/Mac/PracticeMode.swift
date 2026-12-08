import Foundation
import KeyFitKit

/// Practice mode: while a thumb test runs, the keyboard itself sends the computer no key or pointer reports, so a
/// drill can use real chords (Cmd+Tab, Cmd+Q) without them reaching macOS, while the console feed carries every
/// press as usual (firmware `KEYFIT_PRACTICE`). The Mac asks for it again every half second; with no word for two
/// seconds, because KeyFit hung or quit or the cable came out, the keyboard goes back to normal typing by itself.
/// A seize from macOS was tried first and refused ("not privileged") for an ordinary app.
extension Station {
    static let practiceEveryMs = 500

    /// Keeps practice mode on exactly while a thumb test or a typing lesson is under way.
    func followPracticeMode() {
        let running = withObservationTracking { (thumbRun.map { $0.phase != .done } ?? false) || lessonRun != nil } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.followPracticeMode() }
        }
        if running, practiceTask == nil {
            practiceTask = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.setPractice(true)
                    try? await Task.sleep(for: .milliseconds(Self.practiceEveryMs))
                }
            }
        } else if !running, let task = practiceTask {
            task.cancel()
            practiceTask = nil
            Task { await setPractice(false) }
        }
    }

    /// Asks the keyboard for practice mode on or off, and records what it says it is now.
    func setPractice(_ on: Bool) async {
        let result = await Task.detached { Result { try ViaKeyboard.practice(on) } }.value
        switch result {
        case let .success(now):
            keysHeld = now
            practiceProblem = on && !now ? "The keyboard did not go into practice mode; keys still reach the Mac." : nil
        case let .failure(error):
            keysHeld = false
            practiceProblem = on ? "Keys still reach the Mac: \(error)" : nil
        }
        if let practiceProblem { notice = practiceProblem }
    }
}
