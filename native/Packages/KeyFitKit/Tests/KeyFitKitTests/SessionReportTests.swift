@testable import KeyFitKit
import Foundation
import Testing

private func posture(tip: [Double]) -> ThumbPosture {
    ThumbPosture(flexion: ThumbFlexion(base: 20, middle: 30, last: 40), spread: 50, tip: tip, handLength: 0.3)
}

/// A session where the truth is known: presses each second on two keys 0.1 apart, a front camera whose tip is
/// lowest 40 ms after each press, and a camera above whose tip stops 20 ms after each press.
private func syntheticSession() -> SessionReport {
    var presses: [SessionPress] = []
    var front: [SessionFrame] = []
    var above: [SessionFrame] = []
    for n in 0 ..< 20 {
        let press = 10_000 + Double(n) * 1000
        let col = n < 10 ? 0 : 1
        presses.append(SessionPress(row: 13, col: col, macMs: press))
        let jitter = Double(n % 3) * 0.002
        let restX = 0.3 + Double(col) * 0.1 + jitter
        for step in stride(from: -480.0, through: 480, by: 1000.0 / 120) {
            let t = press + step
            // Front: the tip's height (picture y grows downwards) peaks 40 ms after the press.
            let depth = 0.1 - abs(step - 40) / 5000
            front.append(SessionFrame(macMs: t, thumb: posture(tip: [restX, 0.5 + depth])))
            // Above: the tip moves until 20 ms after the press, then holds.
            let travel = min(step, 20) / 2000
            above.append(SessionFrame(macMs: t, thumb: posture(tip: [restX + travel, 0.5])))
        }
    }
    return SessionReport(session: "synthetic", presses: presses, cameras: ["iPad": front, "iPhone": above], roles: ["iPad": .front, "iPhone": .above])
}

/// Breaks when timing is taken from the wrong view, or measured from the wrong moment.
@Test func timingComesFromEachCamerasOwnCue() throws {
    let report = syntheticSession()
    #expect(report.keys.count == 2)
    for key in report.keys {
        let front = try #require(key.views.first { $0.role == .front })
        let above = try #require(key.views.first { $0.role == .above })
        #expect(abs(front.timingMs!.median - 40) < 5)
        #expect(abs(above.timingMs!.median - 20) < 10)
        #expect(front.seen == 10 && above.seen == 10)
    }
}

/// Breaks when keys that sit far apart compared with their scatter are not reported as separating.
@Test func neighbouringKeysSeparateByTheirDistanceOverScatter() throws {
    let report = syntheticSession()
    let front = try #require(report.comparisons.first { $0.camera == "iPad" })
    #expect(abs(front.tipDistance - 0.1) < 0.01)
    #expect(try #require(front.separation) > 20)
}

/// Breaks when a hand found by a camera that watches how the person sits is taken as evidence about keys.
@Test(arguments: CameraRole.allCases) func onlyCamerasThatWatchHandsAreReported(role: CameraRole) {
    let report = SessionReport(
        session: "s", presses: [SessionPress(row: 1, col: 1, macMs: 1000)],
        cameras: ["iPad": [SessionFrame(macMs: 1000, thumb: posture(tip: [0, 0]))]], roles: ["iPad": role]
    )
    #expect(report.keys[0].views.isEmpty != role.watchesHands)
}

/// Breaks when a press with no hand nearby is counted as seen.
@Test func aPressWithNoHandIsNotSeen() {
    let report = SessionReport(
        session: "s", presses: [SessionPress(row: 1, col: 1, macMs: 1000)],
        cameras: ["iPad": [SessionFrame(macMs: 1300, thumb: posture(tip: [0, 0]))]], roles: [:]
    )
    #expect(report.keys[0].views[0].seen == 0)
}

/// Breaks when room noise or a click's own ringing is taken for the click, when a click before the electrical press
/// is missed, or when the posture is not taken at the click.
@Test func theClickIsTheOnsetThePressesAgreeOn() throws {
    var frames: [SessionFrame] = []
    var presses: [SessionPress] = []
    var sounds: [SessionSound] = []
    for n in 0 ..< 10 {
        let press = 1000 + Double(n) * 1000
        presses.append(SessionPress(row: 13, col: 0, macMs: press))
        // The click lands 5 ms before the electrical press, give or take 1 ms; it rings 8 ms later, and the clack
        // follows 20 ms after the click. Room noise lands somewhere new each time, sometimes louder.
        let click = press - 5 + Double(n % 3 - 1)
        sounds += [
            SessionSound(macMs: press - 25 + Double(n * 7 % 40), loudnessDb: 18),
            SessionSound(macMs: click, loudnessDb: 14),
            SessionSound(macMs: click + 8, loudnessDb: 16),
            SessionSound(macMs: click + 20, loudnessDb: 13),
        ]
        for step in stride(from: -200.0, through: 200, by: 1) {
            let t = press + step
            // The base bend is 30 degrees exactly at the click, and different everywhere else.
            frames.append(SessionFrame(macMs: t, thumb: ThumbPosture(
                flexion: ThumbFlexion(base: t == click ? 30 : 60, middle: 0, last: 0), spread: 0, tip: [0, 0], handLength: 1
            )))
        }
    }
    let report = SessionReport(session: "s", presses: presses, cameras: ["iPad": frames], roles: ["iPad": .front], sounds: sounds)
    let clicks = try #require(report.keys[0].clicks)
    #expect(clicks.heard == 10)
    #expect(clicks.offsetMs?.median == -5)
    #expect(clicks.offsetMs!.spread < 1)
    #expect(clicks.clackAfterClickMs?.median == 20)
    #expect(report.keys[0].views[0].atClick?.base?.mean == 30)
}

/// Breaks when the debounce is reported from anything but the firmware files.
@Test func debounceComesFromTheFirmwareFiles() throws {
    let repository = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let keymap = repository.appendingPathComponent("firmware/thumbfit/keymaps/a")
    try FileManager.default.createDirectory(at: keymap, withIntermediateDirectories: true)
    #expect(Firmware.debounce(repository: repository).hasPrefix("firmware sets none"))
    try "#define DEBOUNCE 8\n".write(to: keymap.appendingPathComponent("config.h"), atomically: true, encoding: .utf8)
    #expect(Firmware.debounce(repository: repository) == "#define DEBOUNCE 8 (firmware/thumbfit/keymaps/a/config.h)")
}
