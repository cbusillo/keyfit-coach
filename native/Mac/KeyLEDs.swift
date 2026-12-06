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
    func want(_ colors: [Int: Color]) {
        let colors = LEDBudget.capped(colors)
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

/// The mapping run: one LED at a time glows, and the key pressed under it names its position. The Mac app holds the
/// keyboard focus and swallows key events meanwhile, so the presses type nothing anywhere.
@MainActor @Observable
final class LEDMapping {
    private(set) var index = 0
    private(set) var found: [String: Int] = [:]
    private(set) var lastPress = ""
    private(set) var finished = false
    private var deadline = Date.distantFuture
    private var monitor: Any?

    static let waitSeconds = 3.0
    static let glow: LEDSender.Color = (40, 40, 40)

    func start(_ station: Station) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { _ in nil }
        NSApp.activate(ignoringOtherApps: true)
        light(station)
        Task { @MainActor [weak self, weak station] in
            while let self, let station, !self.finished {
                try? await Task.sleep(for: .milliseconds(100))
                if Date() > self.deadline { self.advance(station) }
            }
        }
    }

    func pressed(_ key: String) {
        guard !finished, index < LEDSender.count else { return }
        found[key] = index
        lastPress = key
        deadline = .distantPast // advance on the next tick
    }

    func stop(_ station: Station) {
        finished = true
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        station.finishMapping(found)
    }

    private func light(_ station: Station) {
        station.ledSender.want([index: Self.glow])
        deadline = Date().addingTimeInterval(Self.waitSeconds)
    }

    private func advance(_ station: Station) {
        index += 1
        if index >= LEDSender.count {
            stop(station)
        } else {
            light(station)
        }
    }
}

extension Station {
    static let ledColors: [String: LEDSender.Color] = ["target": (60, 25, 0), "pressed": (0, 60, 0)]
    /// A soft whole-board tint per layer; none on the base layer.
    static let layerTints: [Int: LEDSender.Color] = [1: (0, 0, 10), 2: (0, 10, 0), 3: (8, 0, 8)]

    /// What the LEDs should show now: the targets orange, held keys green, the rest tinted by layer.
    /// Without a map there is nothing to mirror, so the LEDs are left as they are: clearing them here once wiped a
    /// lighting test the moment the screen changed.
    func updateLEDs() {
        guard mapping == nil, !ledMap.isEmpty else { return }
        guard ledsOn else {
            ledSender.want([:])
            return
        }
        var colors: [Int: LEDSender.Color] = [:]
        let tint = Self.layerTints[currentLayer]
        for (key, index) in ledMap {
            if targets.contains(key) {
                colors[index] = Self.ledColors["target"]
            } else if pressedKeys.contains(key) {
                colors[index] = Self.ledColors["pressed"]
            } else if let tint {
                colors[index] = tint
            }
        }
        ledSender.want(colors)
    }

    private var ledMapURLs: [URL] {
        [firmwareRepository?.appendingPathComponent("firmware/leds.json"), sessionsRoot.appendingPathComponent("leds.json")].compactMap { $0 }
    }

    func loadLEDMap() {
        ledSender.onResult = { [weak self] note in Task { @MainActor in self?.ledNote = note } }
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

    func startMapping() {
        ledSender.reset()
        let run = LEDMapping()
        mapping = run
        run.start(self)
    }

    func finishMapping(_ found: [String: Int]) {
        mapping = nil
        guard !found.isEmpty else {
            ledNote = "The mapping run found no keys."
            return
        }
        ledMap = found
        let url = sessionsRoot.appendingPathComponent("leds.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(found).write(to: url, options: [.atomic])
        ledNote = "Mapped \(found.count) keys; saved \(url.path)."
        updateLEDs()
    }

    func testLEDs(_ which: String) {
        ledSender.reset()
        if let index = Int(which) {
            ledSender.want([index: LEDMapping.glow])
        } else {
            ledSender.want(Dictionary(uniqueKeysWithValues: (0 ..< LEDSender.count).map { ($0, LEDMapping.glow) }))
        }
    }
}
