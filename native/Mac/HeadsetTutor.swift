import Foundation
import KeyFitKit
import Observation

/// The tutor in the headset: whatever the Mac's tutor screen shows is sent to each headset, which draws it in front
/// of the person and over the real keyboard. The Mac keeps the lessons, the keyboard feed and the recording; the
/// headset only shows, and asks for runs to start or stop through the same keyfit:// links as everything else.
extension Station {
    /// What the tutor screen shows right now.
    var screen: TutorScreen {
        var labels: [String: String] = [:]
        for key in drawing?.keys ?? [] {
            let label = targetLabels[key.id] ?? label(row: key.row, col: key.col)
            if !label.isEmpty { labels[key.id] = label }
        }
        let layers = ["Base", "Nav", "Sym", "Mouse"]
        return TutorScreen(
            instruction: [thumbStep, holdProblemDuringTest].compactMap { $0 }.joined(separator: " "),
            layer: layers.indices.contains(currentLayer) ? layers[currentLayer] + " layer" : "Layer \(currentLayer)",
            targets: targets.sorted(), dimTargets: dimTargets.sorted(), otherTargets: otherTargets.sorted(),
            pressed: pressedKeys.sorted(), labels: labels, running: thumbRun != nil, keysHeld: keysHeld
        )
    }

    /// Said in the headset's line while a test runs without the keys held, since the person cannot see the Mac's
    /// one-time prompt from inside the headset.
    var holdProblemDuringTest: String? {
        guard let run = thumbRun, run.phase != .done, !keyboardHold.held else { return nil }
        return keyboardHold.problem
    }

    var headsets: [DeviceRow] { rows.filter { $0.connected && $0.role == .headset } }

    /// Sends the screen to every headset now, and again each time anything it shows changes.
    func mirrorScreen() {
        let current = withObservationTracking { screen } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.mirrorScreen() }
        }
        guard current != mirroredScreen else { return }
        mirroredScreen = current
        for row in headsets { row.link.send(.screen(current)) }
    }

    /// A headset that has just connected gets the keyboard to draw and the current screen.
    func greet(_ row: DeviceRow) {
        guard row.role == .headset else { return }
        if let drawing { row.link.send(.keyboard(drawing)) }
        row.link.send(.screen(screen))
    }

    /// Each press on the headset's own clock, so it can match the fingertip that made it.
    func relayToHeadsets(_ key: String, macMs: Double) {
        for row in headsets {
            guard let clock = row.clock else { continue }
            row.link.send(.press(KeyPress(key: key, deviceMs: macMs + clock.offsetMs)))
        }
    }

    /// The links a headset's controls may run: starting and stopping a recorded run. Anything else is refused.
    static let headsetCommands: Set<String> = ["session/start", "session/stop", "thumb/start", "thumb/stop"]

    func runHeadsetCommand(_ text: String, from row: DeviceRow) {
        guard row.role == .headset, let url = URL(string: text), url.scheme == "keyfit",
              Self.headsetCommands.contains((url.host() ?? "") + url.path())
        else {
            notice = "Refused a command from \(row.key.name): \(text)"
            return
        }
        recorder?.note("headsetCommand", ["device": row.key.name, "url": text])
        open(url)
    }

    /// Every recorded session includes the headset's hands, so any run doubles as the worn comparison.
    func startHeadsets() {
        for row in headsets where row.camera?.running != true { start(row) }
    }
}
