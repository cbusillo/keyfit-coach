import Foundation
import KeyFitKit
import Observation

/// The tutor in the headset: whatever the Mac's tutor screen shows is sent to each headset, which draws it in front
/// of the person and over the real keyboard. The Mac keeps the lessons, the keyboard feed and the recording; the
/// headset only shows, and asks for runs to start or stop through the same keyfit:// links as everything else.
extension Station {
    /// What the tutor screen shows right now. While a test runs, keys keep their base-layer labels and the layer
    /// name stays put: the thumb keys are layer keys, and on December 7 every press turned the whole drawing's
    /// labels over to another layer and back.
    var screen: TutorScreen {
        let layer = drilling ? 0 : currentLayer
        var labels: [String: String] = [:]
        let blank = blankKeys
        for key in drawing?.keys ?? [] where !blank.contains(key.id) {
            let label = targetLabels[key.id] ?? label(row: key.row, col: key.col, layer: layer)
            if !label.isEmpty { labels[key.id] = label }
        }
        let layers = ["Nav", "Sym", "Mouse"], held = layer - 1
        let tests: Activity.Tests? = thumbRun.map { $0.phase != .done } == true ? .reach : currentActivity?.tests
        var shown = TutorScreen(
            instruction: stopping ? "Keep holding Esc to stop." : [[activityNote, seatStep, wristStep, holdStep, arrowStep, typingStep, lessonStep, thumbStep].first { !$0.isEmpty }, holdProblemDuringTest].compactMap { $0 }
                .filter { !$0.isEmpty }.joined(separator: " ").ifEmpty(keyboardConnected ? "" : "Plug in the keyboard."),
            layer: layer == 0 ? "" : layers.indices.contains(held) ? layers[held] : "Layer \(layer)",
            targets: targets.sorted(), dimTargets: dimTargets.sorted(), otherTargets: otherTargets.sorted(),
            pressed: windowPressed.sorted(), labels: labels, running: lessonResult == nil && (thumbRun != nil || busy || activityTask != nil), keysHeld: keysHeld,
            targetColors: targetColors.isEmpty ? nil : targetColors, typing: typingLine,
            wrongKey: lessonRun?.slipped ?? holdRun?.slipped, prompt: introPrompt ?? seatPrompt ?? lessonPrompt ?? arrowPrompt ?? flickPrompt, promptTyped: lessonTyped, bumps: ["F", "J"].compactMap(lessonPosition),
            next: nextStep, wrists: wristPicture, progress: flickRun?.share ?? lessonRun?.share ?? arrowRun?.share ?? holdRun?.share ?? thumbRun.map { Double($0.index) / Double(max(1, $0.plan.count)) }, result: lessonResult, leaning: leanCue, seat: seatShown, chair: chairLean, canSetAside: canSetAside, asksToCount: canSetAside && stoppedEarly, promptWrong: lessonWrong, board: arrowBoard, asksComfort: asksComfort != nil
        )
        if seatUnseen { shown.seatUnseen = true }
        return shown.following(tests, urgent: stopping ? "Keep holding Esc to stop." : holdProblemDuringTest ?? [wristRun == nil ? "" : wristStep, thumbStep].first { !$0.isEmpty })
    }

    /// The same for the headset, which is another device: without the keys typed into another app.
    private var headsetScreen: TutorScreen {
        var sent = screen
        sent.pressed = shownPressed
        return sent
    }

    /// Said in the headset's line while a test runs without practice mode, since the person cannot see the Mac's
    /// window from inside the headset.
    var holdProblemDuringTest: String? {
        guard drilling, !keysHeld else { return nil }
        return practiceProblem
    }

    var headsets: [DeviceRow] { rows.filter { $0.connected && $0.role == .headset } }

    /// Sends the screen to every headset now, and again each time anything it shows changes.
    func mirrorScreen() {
        let current = withObservationTracking { headsetScreen } onChange: { [weak self] in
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
        row.link.send(.screen(headsetScreen))
    }

    /// Each press on the headset's own clock, so it can match the fingertip that made it.
    func relayToHeadsets(_ key: String, macMs: Double) {
        for row in headsets {
            guard let clock = row.clock else { continue }
            row.link.send(.press(KeyPress(key: key, deviceMs: macMs + clock.offsetMs)))
        }
    }

    /// The links a headset's controls may run: starting and stopping a recorded run. Anything else is refused.
    static let headsetCommands: Set<String> = ["begin", "halt", "posture/show", "posture/confirm", "posture/skip", "lesson/setaside", "lesson/count", "arrows/comfort"]

    func runHeadsetCommand(_ text: String, from row: DeviceRow) {
        guard row.role == .headset, let url = URL(string: text), url.scheme == "keyfit",
              Self.headsetCommands.contains((url.host() ?? "") + url.path())
        else {
            notice = "Refused a command from \(row.key.name): \(text)"
            return
        }
        recorder?.note("headsetCommand", ["device": row.key.name, "url": text])
        askedFromHeadset = true
        open(url)
        askedFromHeadset = false
    }

    /// Every recorded session includes the headset's hands, so any run doubles as the worn comparison.
    func startHeadsets() {
        for row in headsets where row.camera?.running != true { start(row) }
    }
}

private extension String {
    func ifEmpty(_ other: String) -> String { isEmpty ? other : self }
}
