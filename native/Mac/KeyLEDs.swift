import AppKit
import Foundation
import KeyFitKit
import Observation

/// Sends LED colors to the keyboard off the main thread. Only the latest wanted state matters: while one send runs,
/// newer wishes replace older ones, and the next send carries only what changed since the last one reached the keyboard.
final class LEDSender: @unchecked Sendable {
    typealias Color = (red: UInt8, green: UInt8, blue: UInt8)
    private let queue = DispatchQueue(label: "keyfit.leds")
    private let lock = NSLock()
    private var wanted: [Int: Color] = [:]
    private var sent: [Int: Color]?
    private var busy = false
    private var refused = false
    var onResult: (@Sendable (String) -> Void)?

    static let count = 98
    /// LEDs never lit, whoever asks: this build's faulty ones. Only the camera check (LEDBringUp) bypasses this, since
    /// it must light every LED to find which are faulty.
    var blocked: Set<Int> {
        get { lock.withLock { blockedIndices } }
        set { lock.withLock { blockedIndices = newValue } }
    }
    private var blockedIndices: Set<Int> = []

    func want(_ colors: [Int: Color]) {
        let blocked = self.blocked
        let colors = LEDBudget.capped(colors.filter { !blocked.contains($0.key) })
        let start = lock.withLock { () -> Bool in
            wanted = colors
            guard !busy, !refused else { return false }
            busy = true
            return true
        }
        if start { queue.async { [self] in drain() } }
    }

    /// After a flash, try again even if the old firmware refused.
    func reset() {
        lock.withLock {
            refused = false
            sent = nil
        }
    }

    private func drain() {
        while true {
            let (changes, first, target) = lock.withLock { () -> ([(index: Int, red: UInt8, green: UInt8, blue: UInt8)], Bool, [Int: Color]) in
                let target = wanted
                let previous = sent ?? [:]
                var changes: [(index: Int, red: UInt8, green: UInt8, blue: UInt8)] = []
                for index in 0 ..< Self.count {
                    let want = target[index] ?? (0, 0, 0), had = previous[index] ?? (0, 0, 0)
                    if sent == nil ? want != (0, 0, 0) : want != had { changes.append((index, want.0, want.1, want.2)) }
                }
                return (changes, sent == nil, target)
            }
            if changes.isEmpty, !first {
                lock.withLock { busy = false }
                return
            }
            do {
                try ViaKeyboard.setLEDs(changes, allOffFirst: first)
                lock.withLock { sent = target }
                if first { onResult?("The keyboard's LEDs follow the screen.") }
            } catch {
                lock.withLock {
                    busy = false
                    refused = true
                }
                onResult?("\(error)")
                return
            }
        }
    }
}

extension Station {
    /// Bright white for one LED being tested: 40 of 255 was too dim to see under the caps (December 6). One LED at
    /// 600 of the 1,500 budget stays well within what the USB half can power.
    static let glow: LEDSender.Color = (200, 200, 200)

    /// "36-48,91-97" as LED indexes.
    static func parseIndices(_ list: String) -> [Int] {
        list.split(separator: ",").flatMap { part -> [Int] in
            let ends = part.split(separator: "-").compactMap { Int($0) }
            if ends.count == 2, ends[0] <= ends[1] { return Array(ends[0] ... ends[1]) }
            return ends.count == 1 ? [ends[0]] : []
        }
    }

    static let ledColors: [String: LEDSender.Color] = ["target": (60, 25, 0), "dim": (12, 5, 0), "other": (0, 0, 60), "pressed": (0, 60, 0)]
    /// A soft whole-board tint per layer; none on the base layer.
    static let layerTints: [Int: LEDSender.Color] = [1: (0, 0, 10), 2: (0, 10, 0), 3: (8, 0, 8)]

    /// What the LEDs should show now: the targets orange, held keys green, the rest tinted by layer.
    /// Without a map there is nothing to mirror, so the LEDs are left as they are: clearing them here once wiped a
    /// lighting test the moment the screen changed.
    func updateLEDs() {
        guard ledWatch == nil, !ledMap.isEmpty else { return }
        guard ledsOn else {
            ledSender.want([:])
            return
        }
        var colors: [Int: LEDSender.Color] = [:]
        let tint = Self.layerTints[currentLayer]
        // In the looking check a key to find in the picture lights only there.
        let targets = lookRun?.current?.place == .picture ? [] : targets
        for (key, index) in ledMap {
            if targets.contains(key), let rgb = targetColors[key] {
                // The finger's colour, scaled to the target's brightness (its brightest channel at 60).
                let channels = [rgb >> 16 & 0xFF, rgb >> 8 & 0xFF, rgb & 0xFF].map(Double.init)
                let scale = 60 / max(channels.max() ?? 1, 1)
                colors[index] = (UInt8(channels[0] * scale), UInt8(channels[1] * scale), UInt8(channels[2] * scale))
            } else if targets.contains(key) {
                colors[index] = Self.ledColors["target"]
            } else if dimTargets.contains(key) {
                colors[index] = Self.ledColors["dim"]
            } else if otherTargets.contains(key) {
                colors[index] = Self.ledColors["other"]
            } else if pressedKeys.contains(key) {
                colors[index] = Self.ledColors["pressed"]
            } else if let tint {
                colors[index] = tint
            }
        }
        ledSender.want(colors)
    }

    private var ledMapURLs: [URL] {
        // The latest bring-up first, then the record in the repository.
        [sessionsRoot.appendingPathComponent("leds.json"), firmwareRepository?.appendingPathComponent("firmware/leds.json")].compactMap { $0 }
    }

    func loadLEDMap() {
        ledSender.onResult = { [weak self] note in Task { @MainActor in self?.ledNote = note } }
        // The build's faulty LEDs, from the bring-up pass or the record in the repository.
        let faultURLs = [sessionsRoot.appendingPathComponent("led-faults.json"), firmwareRepository?.appendingPathComponent("firmware/led-faults.json")]
        ledFaults = faultURLs.compactMap { $0 }.lazy.compactMap { try? JSONDecoder().decode(LEDFaults.self, from: Data(contentsOf: $0)) }.first
        for url in ledMapURLs {
            if let data = try? Data(contentsOf: url), let map = try? JSONDecoder().decode([String: Int].self, from: data) {
                ledMap = map
                ledNote = "\(map.count) keys have a mapped LED."
                updateLEDs()
                return
            }
        }
        ledNote = "No LED map yet: run the mapping."
    }

    func testLEDs(_ which: String) {
        ledSender.reset()
        if let index = Int(which) {
            ledSender.want([index: Station.glow])
        } else {
            ledSender.want(Dictionary(uniqueKeysWithValues: (0 ..< LEDSender.count).map { ($0, Station.glow) }))
        }
    }
}
